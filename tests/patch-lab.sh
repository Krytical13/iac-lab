#!/usr/bin/env bash
# End-to-end check of the App guide's patching module against the running lab.
# Needs: the working stack (playbooks/stack.yml), ansible/.vault_pass, jq, curl.
#
# It restarts every server of the stack, more than once, and takes about ten
# minutes. Whatever updates are waiting on the servers get installed by check 2.
#
# Checks, stopping at the first failure:
#   1. playbooks/patch.yml --check fails nowhere and restarts nothing
#   2. playbooks/patch.yml -e patch_reboot=always, with scripts/ask.sh asking the
#      whole time: the plays run in the order app servers, web server, database;
#      the app servers go one at a time; every server was restarted; afterwards the
#      site answers from every app server
#   3. the same for the app servers alone (--limit app_servers): both restart, and
#      no visitor gets an error, because the web server passes each request to the
#      app server that is up
#   4. an app server that does not come back well (its app is switched off at
#      boot) fails the run there: the next app server, the web server and the
#      database are never touched, and the site keeps answering
#   5. playbooks/patch.yml once more, plain: nothing to install, nobody restarts,
#      changed=0 on every server
set -uo pipefail
cd "$(dirname "$0")/../ansible" || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
die() { echo "FAIL: $*"; echo "patch-lab: FAIL"; exit 1; }
ok() { echo "ok   $*"; }
ip_of() { ansible-inventory --host "$1" | jq -r .ansible_host; }
hosts_of() { ansible-inventory --list | jq -r --arg g "$1" '.[$g].hosts // [] | .[]' | xargs; }
# Lab VMs are rebuilt and their addresses reused: ssh must not consult known_hosts.
sshq() { ssh -i ~/.ssh/lab_key -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 "sysadmin@$(ip_of "$1")" "${@:2}"; }
play() { # play LOG ARGS...: run ansible-playbook, keep its output in LOG
  local log=$1; shift
  ansible-playbook "$@" >"$log" 2>&1
}
# A number the kernel makes up at every start: a different one means a restart.
boot_id() { sshq "$1" cat /proc/sys/kernel/random/boot_id; }
boots() { local h; for h in "$@"; do echo "$h=$(boot_id "$h")"; done | xargs; }

[ -f playbooks/patch.yml ] || die "playbooks/patch.yml does not exist"
web=$(hosts_of web_servers); db=$(hosts_of db_servers); apps=$(hosts_of app_servers)
[ "$(echo "$web" | wc -w)" -eq 1 ] && [ "$(echo "$db" | wc -w)" -eq 1 ] && [ "$(echo "$apps" | wc -w)" -ge 2 ] \
  || die "this test needs one web server, one database server and at least two app servers (found: web '$web', db '$db', app '$apps')"
all="$apps $web $db"
# shellcheck disable=SC2086  # one argument per host name
n_all=$(echo $all | wc -w)
web_ip=$(ip_of "$web"); app1=${apps%% *}

ask_pid=""
asking_start() { # scripts/ask.sh in the background, until asking_stop
  ../scripts/ask.sh "https://$web_ip/" 3600 >"$tmp/tally" 2>&1 & ask_pid=$!
  trap 'kill "$ask_pid" 2>/dev/null; rm -rf "$tmp"' EXIT
  sleep 2
}
asking_stop() { # stop it and read its one line into tally
  kill -TERM "$ask_pid" 2>/dev/null; wait "$ask_pid" 2>/dev/null; ask_pid=""
  trap 'rm -rf "$tmp"' EXIT
  tally=$(cat "$tmp/tally")
}
no_errors() { # the tally shows answers, and none of them was an error
  local good; good=$(echo "$tally" | sed -n 's/^200: \([0-9]*\) .*/\1/p')
  [ "${good:-0}" -ge 10 ] || return 1
  case "$tally" in *"other: 0 "*) return 0 ;; *) return 1 ;; esac
}
site_from_all() { # twelve requests: all 200, and every app server answered
  local i body code seen="" h
  for i in $(seq 1 12); do
    body=$(curl -sk -m 5 -w '\n%{http_code}' "https://$web_ip/"); code=${body##*$'\n'}
    [ "$code" = 200 ] || { echo "request $i answered '$code'"; return 1; }
    seen="$seen $(echo "$body" | sed -n 's/^server: //p')"
  done
  for h in $apps; do case " $seen " in *" $h "*) ;; *) echo "$h never answered"; return 1 ;; esac; done
}
changed_ids() { # changed_ids "BEFORE" "AFTER" HOST...: every named host has another boot id
  local before=$1 after=$2 h; shift 2
  for h in "$@"; do
    [ "$(echo "$before" | tr ' ' '\n' | grep "^$h=")" != "$(echo "$after" | tr ' ' '\n' | grep "^$h=")" ] || { echo "$h was not restarted"; return 1; }
  done
}
same_ids() { # same_ids "BEFORE" "AFTER" HOST...: every named host has the boot id it had
  local before=$1 after=$2 h; shift 2
  for h in "$@"; do
    [ "$(echo "$before" | tr ' ' '\n' | grep "^$h=")" = "$(echo "$after" | tr ' ' '\n' | grep "^$h=")" ] || { echo "$h was restarted"; return 1; }
  done
}

site_from_all || die "the site must be working before this test starts"

# 1. a dry run
# shellcheck disable=SC2086
b0=$(boots $all)
play "$tmp/check.log" playbooks/patch.yml --check || { tail -30 "$tmp/check.log"; die "patch.yml --check"; }
# shellcheck disable=SC2086
same_ids "$b0" "$(boots $all)" $all || die "patch.yml --check restarted a server"
ok "patch.yml --check: no failure, no server restarted"

# 2. everything, in order, with a restart of every server
asking_start
play "$tmp/all.log" playbooks/patch.yml -e patch_reboot=always || { asking_stop; tail -40 "$tmp/all.log"; die "patch.yml -e patch_reboot=always"; }
asking_stop
order=$(grep '^PLAY \[' "$tmp/all.log" | sed 's/^PLAY \[\(.*\)\] \**$/\1/' | awk '!seen[$0]++' | paste -sd'|')
case "$order" in *app\ server*"|"*web\ server*"|"*database*) ;; *) die "the plays did not run in the order app servers, web server, database: $order" ;; esac
batches=$(grep -c '^PLAY \[.*app server' "$tmp/all.log")
[ "$batches" -eq "$(echo "$apps" | wc -w)" ] || die "the app servers' play ran $batches batch(es); one server at a time means one for each app server"
# shellcheck disable=SC2086
b1=$(boots $all)
# shellcheck disable=SC2086
changed_ids "$b0" "$b1" $all || die "after patch.yml -e patch_reboot=always"
recap=$(sed -n '/PLAY RECAP/,/^$/p' "$tmp/all.log")
[ "$(echo "$recap" | grep -c 'failed=0 ')" -eq "$n_all" ] || { echo "$recap"; die "the recap does not show $n_all servers without a failure"; }
site_from_all || die "the site after every server was patched and restarted"
ok "every server patched and restarted, in the order app servers, web server, database; the site answers from every app server ($tally)"

# 3. the app servers alone: no visitor notices
asking_start
play "$tmp/apps.log" playbooks/patch.yml --limit app_servers -e patch_reboot=always || { asking_stop; tail -40 "$tmp/apps.log"; die "patch.yml --limit app_servers -e patch_reboot=always"; }
asking_stop
# shellcheck disable=SC2086
b2=$(boots $all)
# shellcheck disable=SC2086
changed_ids "$b1" "$b2" $apps || die "after patching the app servers alone"
same_ids "$b1" "$b2" "$web" "$db" || die "--limit app_servers"
no_errors || die "visitors got errors while the app servers restarted one at a time: $tally"
ok "the app servers restarted one at a time and no visitor got an error: $tally"

# 4. a server that does not come back well stops the run
trap 'sshq "$app1" sudo systemctl enable --now visits >/dev/null 2>&1; rm -rf "$tmp"' EXIT
sshq "$app1" sudo systemctl disable visits >/dev/null 2>&1 || die "could not switch the app off at boot on $app1"
asking_start
if play "$tmp/bad.log" playbooks/patch.yml -e patch_reboot=always; then asking_stop; die "the app on $app1 does not start at boot, and patch.yml reported success"; fi
asking_stop
trap 'sshq "$app1" sudo systemctl enable --now visits >/dev/null 2>&1; rm -rf "$tmp"' EXIT
recap=$(sed -n '/PLAY RECAP/,/^$/p' "$tmp/bad.log")
echo "$recap" | grep -Eq "^$app1 .*failed=[1-9]" || { tail -30 "$tmp/bad.log"; die "the recap does not show $app1 as failed"; }
# shellcheck disable=SC2086
b3=$(boots $all)
changed_ids "$b2" "$b3" "$app1" || die "the failed run"
# shellcheck disable=SC2086
same_ids "$b2" "$b3" ${apps#* } "$web" "$db" || die "the run went on after $app1 had failed"
no_errors || die "visitors got errors although only $app1 was down: $tally"
ok "$app1 did not come back well: the run stopped there, no other server was touched, and no visitor got an error: $tally"
sshq "$app1" sudo systemctl enable --now visits >/dev/null 2>&1 || die "could not switch the app on again on $app1"
trap 'rm -rf "$tmp"' EXIT
for i in $(seq 1 15); do site_from_all >/dev/null && break; sleep 2; done
site_from_all || die "the site after $app1 was repaired"

# 5. once more, plain
play "$tmp/again.log" playbooks/patch.yml || { tail -30 "$tmp/again.log"; die "patch.yml, second plain run"; }
recap=$(sed -n '/PLAY RECAP/,/^$/p' "$tmp/again.log"); echo "$recap"
[ "$(echo "$recap" | grep -c 'changed=0 ')" -eq "$n_all" ] || die "a second plain run still changed something"
# shellcheck disable=SC2086
same_ids "$b3" "$(boots $all)" $all || die "a plain run with nothing to install restarted a server"
ok "patch.yml again: nothing to install, changed=0 everywhere, nobody restarted"

echo "patch-lab: PASS"
