#!/usr/bin/env bash
# End-to-end check of the App guide's container module against the running lab.
# Needs: the lab up, Docker on the hosts of the docker_servers group
# (playbooks/docker.yml), ansible/.vault_pass, jq, curl.
# Checks, stopping at the first failure:
#   1. a dry run (--check) ends without a failure whatever is on the host, also on
#      one that has never run the play; then playbooks/compose.yml twice: the
#      second recap shows changed=0 failed=0, and so does a dry run after it
#   2. both containers report "healthy"; the page answers on the published port,
#      names the container as its server, and the count rises by one per request
#   3. the two files with the database passwords are root's alone; the app's login
#      is not the database's administrator, and the app's file does not hold the
#      administrator's password
#   4. the database is not published: its port does not answer from outside the host
#   5. the project taken away (compose_state=absent) stops the page; brought back,
#      the count goes on where it was: the data is in the volume
#   6. ufw has no rule for the published port, and the port answers anyway; the
#      role's rule is what decides: with a network the control node is not in
#      (compose_allowed_from=192.0.2.0/24) the port stops answering, with the lab
#      network it answers again, and the chain holds one rule, not two
#   7. the rule fails safe: a value that is not a network is refused by the role,
#      a rule that iptables refuses leaves the rule from before in place, a live
#      rule that differs from the script is put right by the next run, and
#      Docker does not start unless the unit that writes the rule succeeded
#   8. after a reboot the containers, the count and the rule are back by themselves
#   9. release 2 replaces the container and the page says so; release 3 cannot read
#      the table, so the play fails at the wait; the release from before is put back
#
# tests/compose-lab.sh --no-reboot   skips check 8.
# The project is left running, on the release it had at the start.
set -uo pipefail
cd "$(dirname "$0")/../ansible" || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mode=${1:-}
case "$mode" in ''|--no-reboot) ;; *) echo "usage: tests/compose-lab.sh [--no-reboot]" >&2; exit 2 ;; esac
die() { echo "FAIL: $*"; echo "compose-lab: FAIL"; exit 1; }
ok() { echo "ok   $*"; }
ip_of() { ansible-inventory --host "$1" | jq -r .ansible_host; }
hosts_of() { ansible-inventory --list | jq -r --arg g "$1" '.[$g].hosts // [] | .[]' | xargs; }
# Lab VMs are rebuilt and their addresses reused: ssh must not consult known_hosts.
sshq() { ssh -i ~/.ssh/lab_key -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 "sysadmin@$(ip_of "$1")" "${@:2}"; }
play() { # play LOG ARGS...: run ansible-playbook, keep its output in LOG
  local log=$1; shift
  ansible-playbook "$@" >"$log" 2>&1
}
recap_ok() { # recap_ok LOG: the host's line shows changed=0 and failed=0
  local recap; recap=$(sed -n '/PLAY RECAP/,/^$/p' "$1"); echo "$recap"
  echo "$recap" | grep -q 'changed=0 ' && echo "$recap" | grep -q 'failed=0 '
}

[ -f playbooks/compose.yml ] || die "playbooks/compose.yml does not exist"
host=$(hosts_of docker_servers)
[ "$(echo "$host" | wc -w)" -eq 1 ] || die "this test expects exactly one host in docker_servers (found: '$host')"
ip=$(ip_of "$host")
var() { ansible "$host" -m ansible.builtin.debug -a "var=$1" 2>/dev/null | sed -n "s/.*\"$1\": \"\{0,1\}\([^\",]*\)\"\{0,1\}.*/\1/p"; }
port=8080
url="http://$ip:$port"

ask() { # ask PATH: sets code and body
  body=$(curl -s -m 5 -w '\n%{http_code}' "$url$1"); code=${body##*$'\n'}; body=${body%$'\n'*}
}
count() { # the number on the page's "visits:" line, digits only
  local n; n=$(echo "$body" | sed -n 's/^visits: //p')
  case "$n" in ''|*[!0-9]*) die "the 'visits:' line is not a number: '$n'" ;; esac
  echo "$n"
}
wait_page() { # wait_page SECONDS: the page answers 200 within that time
  local i
  for i in $(seq 1 "$1"); do ask /; [ "$code" = 200 ] && return 0; sleep 1; done
  return 1
}

# The baseline's daily update job (unattended-upgrades) starts by itself a few
# minutes after a VM that was switched off comes up. While it replaces systemd,
# a systemctl call can fail for a moment, and this test would fail with it.
for i in $(seq 1 90); do
  # A oneshot job that is running reports "activating", which is-active counts as not active.
  sshq "$host" 'systemctl is-active apt-daily-upgrade.service apt-daily.service' | grep -qE '^(active|activating)$' || break
  [ "$i" = 1 ] && echo "     waiting for the daily update job on $host to finish"
  sleep 10
done
[ "$i" -lt 90 ] || die "the daily update job on $host is still running after 15 minutes"

# 1. a dry run first, then the project, twice
# On a host that has never run the play the dry run cannot start a unit or a
# project whose files it only pretended to write. It must still reach the end.
fresh=$(sshq "$host" "[ -e /etc/systemd/system/published-ports.service ] && echo no || echo yes")
play "$tmp/c0.log" playbooks/compose.yml --check || { tail -30 "$tmp/c0.log"; die "a dry run (--check) failed; the host had $([ "$fresh" = yes ] && echo "never run the play" || echo "the project already")"; }
play "$tmp/c1.log" playbooks/compose.yml || { tail -30 "$tmp/c1.log"; die "compose.yml run 1"; }
play "$tmp/c2.log" playbooks/compose.yml || { tail -30 "$tmp/c2.log"; die "compose.yml run 2"; }
recap_ok "$tmp/c2.log" || die "second compose.yml run is not idempotent or had failures"
play "$tmp/c3.log" playbooks/compose.yml --check && recap_ok "$tmp/c3.log" >/dev/null || { tail -30 "$tmp/c3.log"; die "a dry run after two runs failed or reported a change"; }
ok "a dry run ends without a failure (host had $([ "$fresh" = yes ] && echo "never run the play" || echo "the project already")); playbooks/compose.yml second run: changed=0 failed=0, and a dry run after it too"

# 2. healthy, and the page counts
health=$(sshq "$host" "sudo docker inspect -f '{{.Name}} {{.State.Health.Status}}' visits-app-1 visits-db-1" | xargs)
[ "$health" = "/visits-app-1 healthy /visits-db-1 healthy" ] || die "the containers are not both healthy: $health"
ask /
[ "$code" = 200 ] || die "$url/ answered '$code': $body"
start_release=$(echo "$body" | sed -n 's/^visits, release //p')
case "$start_release" in ''|*[!0-9]*) die "the page does not say which release it is: $body" ;; esac
case "$body" in *"server: container-on-$host"*) ;; *) die "the page does not name the container as its server: $body" ;; esac
first=$(count)
ask /; [ "$(count)" -eq $((first + 1)) ] || die "a second request did not raise the count by one ($first, then $(count))"
ask /healthz; [ "$code" = 200 ] || die "/healthz answered '$code'"
ok "both containers are healthy; $url answers as container-on-$host and counts (release $start_release)"

# 3. the password files
for f in app.env db.env; do
  perms=$(sshq "$host" "sudo stat -c '%U:%G %a' /opt/visits-compose/$f")
  [ "$perms" = "root:root 600" ] || die "/opt/visits-compose/$f is '$perms' (expected root:root 600): it holds the database password"
done
# The app logs in as "visits". The database's administrator is another login
# with another password, and that password is in the database's file only.
super=$(sshq "$host" "sudo docker exec visits-db-1 psql -U postgres -d visits -Atc \"select rolsuper from pg_roles where rolname = 'visits'\"" 2>&1)
[ "$super" = f ] || die "the app's login 'visits' must exist and must not be the administrator (asked as postgres for rolsuper, got: '$super')"
shared=$(sshq "$host" "sudo sh -c 'p=\$(sed -n s/^POSTGRES_PASSWORD=//p /opt/visits-compose/db.env); [ -n \"\$p\" ] && grep -cF -- \"\$p\" /opt/visits-compose/app.env'")
[ "$shared" = 0 ] || die "app.env holds the administrator's password (or db.env has no POSTGRES_PASSWORD line): '$shared'"
ok "the two files with the database passwords are root's alone; the app's login is not the administrator and does not know its password"

# 4. the database is not published
if timeout 3 bash -c "</dev/tcp/$ip/5432" 2>/dev/null; then die "port 5432 on $host answers from the control node: the database container is published"; fi
ok "the database container is not published: port 5432 on $host does not answer"

# 5. the data is in the volume
ask /; before=$(count)
play "$tmp/down.log" playbooks/compose.yml -e compose_state=absent || { tail -30 "$tmp/down.log"; die "compose.yml -e compose_state=absent"; }
ask /; [ "$code" = 000 ] || die "with the project taken away, $url still answered '$code'"
left=$(sshq "$host" "sudo docker ps -aq --filter label=com.docker.compose.project=visits | wc -l")
[ "$left" = 0 ] || die "compose_state=absent left $left container(s) of the project"
sshq "$host" "sudo docker volume inspect visits_db-data >/dev/null" || die "compose_state=absent removed the volume: the data is gone"
play "$tmp/up.log" playbooks/compose.yml || { tail -30 "$tmp/up.log"; die "compose.yml after compose_state=absent"; }
ask /; [ "$code" = 200 ] || die "after bringing the project back, $url answered '$code'"
[ "$(count)" -eq $((before + 1)) ] || die "the count did not go on after the containers were replaced ($before before, $(count) after)"
ok "project taken away and brought back: new containers, and the count went on from $before"

# 6. the published port and the firewall
if sshq "$host" "sudo ufw status" | grep -q "$port"; then die "ufw has a rule for port $port; this check expects none"; fi
ask /; [ "$code" = 200 ] || die "$url answered '$code' before the firewall check"
play "$tmp/fw-out.log" playbooks/compose.yml -e compose_allowed_from=192.0.2.0/24 || { tail -30 "$tmp/fw-out.log"; die "compose.yml -e compose_allowed_from=192.0.2.0/24"; }
ask /; [ "$code" = 000 ] || die "with only 192.0.2.0/24 allowed, $url still answered '$code' to the control node"
play "$tmp/fw-in.log" playbooks/compose.yml || { tail -30 "$tmp/fw-in.log"; die "compose.yml after the firewall check"; }
ask /; [ "$code" = 200 ] || die "with the lab network allowed again, $url answered '$code'"
rules=$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS" | grep -c -- '-j DROP')
[ "$rules" -eq 1 ] || die "the PUBLISHED-PORTS chain holds $rules DROP rule(s) after two changes; it must hold exactly one"
sshq "$host" "sudo iptables -C DOCKER-USER -j PUBLISHED-PORTS" 2>/dev/null || die "DOCKER-USER does not send packets through PUBLISHED-PORTS"
ok "ufw has no rule for $port; the role's rule decides who gets an answer, and a change leaves one rule, not two"

# 7. the rule fails safe
rule_before=$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS")
if play "$tmp/fw-bad.log" playbooks/compose.yml --tags firewall -e compose_allowed_from=not-a-network; then die "compose_allowed_from=not-a-network was accepted"; fi
[ "$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS")" = "$rule_before" ] || die "a refused value changed the rule: $(sshq "$host" "sudo iptables -S PUBLISHED-PORTS" | xargs)"
# A network with a line break after it, which is what "compose_allowed_from: |"
# in a YAML file gives: the line break would split a line of the script.
script_before=$(sshq "$host" "sudo sha256sum /usr/local/sbin/published-ports")
if play "$tmp/fw-bad2.log" playbooks/compose.yml --tags firewall -e '{"compose_allowed_from": "192.168.1.0/24\n"}'; then die "a network followed by a line break was accepted"; fi
[ "$(sshq "$host" "sudo sha256sum /usr/local/sbin/published-ports")" = "$script_before" ] || die "a refused value was written into the script"
# The script itself, with a rule iptables cannot accept (no network has a /99):
# it has to end with an error and leave the chain as it was. Not a made-up
# name here: iptables looks a name up in DNS, and a resolver that answers for
# every name turns it into a rule for some other address.
rc=$(sshq "$host" "sudo sh -c 'sed \"s|! -s [^ ]*|! -s 192.0.2.0/99|\" /usr/local/sbin/published-ports > /root/published-ports.broken; sh /root/published-ports.broken >/dev/null 2>&1; echo \$?; rm -f /root/published-ports.broken'")
[ "$rc" != 0 ] || die "the script with a rule iptables cannot accept ended without an error"
[ "$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS")" = "$rule_before" ] || die "a rule that iptables refused emptied the chain: $(sshq "$host" "sudo iptables -S PUBLISHED-PORTS" | xargs)"
# The live rule and the script can differ: a run that wrote the script and then
# failed leaves the new rule on disk and the old one live, and so does anybody
# who changes the rules by hand. The next run has to put that right, although
# no file changes. (The chain is empty for a moment here: this is the lab.)
sshq "$host" "sudo iptables -F PUBLISHED-PORTS"
play "$tmp/fw-drift.log" playbooks/compose.yml --tags firewall || { tail -20 "$tmp/fw-drift.log"; die "the run that should put the live rule back failed"; }
[ "$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS")" = "$rule_before" ] || die "the live rule differed from the script, and a run of the role left it so: $(sshq "$host" "sudo iptables -S PUBLISHED-PORTS" | xargs)"
grep -Eq "^$host .* changed=[1-9]" "$tmp/fw-drift.log" || die "the run put the live rule back and reported no change"
play "$tmp/fw-same.log" playbooks/compose.yml --tags firewall && recap_ok "$tmp/fw-same.log" >/dev/null || die "a run with nothing to put right reported a change: $(grep -E "^$host " "$tmp/fw-same.log")"
sshq "$host" "systemctl show docker.service -p Requires" | grep -qw published-ports.service || die "docker.service does not require published-ports.service: Docker would start, and publish the port, without the rule"
ask /; [ "$code" = 200 ] || die "$url answered '$code' after the fail-safe checks"
ok "a value that is not a network is refused; a rule iptables refuses leaves the old rule in place; a live rule that differs from the script is put right; Docker requires the unit that writes the rule"

# 8. a reboot
if [ "$mode" != "--no-reboot" ]; then
  ask /; before=$(count)
  ansible "$host" -b -m ansible.builtin.reboot >"$tmp/reboot.log" 2>&1 || { tail -15 "$tmp/reboot.log"; die "could not reboot $host"; }
  wait_page 120 || die "$url did not answer within two minutes of the reboot (last answer '$code')"
  [ "$(count)" -eq $((before + 1)) ] || die "the count did not go on after the reboot ($before before, $(count) after)"
  sshq "$host" "sudo iptables -C DOCKER-USER -j PUBLISHED-PORTS" 2>/dev/null || die "after the reboot DOCKER-USER does not send packets through PUBLISHED-PORTS"
  rules=$(sshq "$host" "sudo iptables -S PUBLISHED-PORTS" | grep -c -- '-j DROP')
  [ "$rules" -eq 1 ] || die "after the reboot the PUBLISHED-PORTS chain holds $rules DROP rule(s), expected one"
  ok "after a reboot: the containers, the count ($((before + 1))) and the firewall rule came back by themselves"
fi

# 9. a release replaces the container; a bad one fails at the wait
other=$(( start_release == 2 ? 1 : 2 ))
play "$tmp/rel.log" playbooks/compose.yml -e "compose_release=$other" || { tail -30 "$tmp/rel.log"; die "compose.yml -e compose_release=$other"; }
ask /
case "$body" in "visits, release $other"*) ;; *) die "after releasing $other the page says: $body" ;; esac
ok "release $other: the page says so"
if play "$tmp/rel3.log" playbooks/compose.yml -e compose_release=3; then die "release 3 cannot read the table, and compose.yml reported success"; fi
grep -Eq 'unhealthy|did not become healthy' "$tmp/rel3.log" || { tail -30 "$tmp/rel3.log"; die "compose.yml with release 3 failed, but not because the container stayed unhealthy"; }
ok "release 3 never became healthy and the play failed"
play "$tmp/back.log" playbooks/compose.yml -e "compose_release=$start_release" || { tail -30 "$tmp/back.log"; die "compose.yml -e compose_release=$start_release"; }
ask /
case "$body" in "visits, release $start_release"*) ;; *) die "after going back to release $start_release the page says: $body" ;; esac
ok "back on release $start_release"

echo "compose-lab: PASS"
