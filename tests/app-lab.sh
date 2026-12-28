#!/usr/bin/env bash
# End-to-end check of the App guide against the running lab, in the guide's order.
# Needs: the lab up with the app servers (app-servers.tf switched on, terraform apply),
# the baseline applied (playbooks/base.yml), the groups web_servers and db_servers in
# inventories/hyperv-lab/groups.yml (the App guide appends groups-app.yml.example), ansible/.vault_pass,
# jq, curl, openssl.
# Checks, stopping at the first failure:
#   1. playbooks/web.yml twice; the second recap shows changed=0 failed=0
#   2. https answers 200 with a page that names the server; http answers 301 to https
#   3. the certificate is for lab.example and signed by itself; curl accepts the site
#      once it is told to trust that one certificate; a certificate that is about to
#      expire is replaced by the next run, and the run after that changes nothing
#   4. a web.yml run with a setting nginx rejects fails, and the site still answers
#   5. playbooks/db.yml twice; the second recap shows changed=0 failed=0
#   6. pg_hba.conf holds one scram-sha-256 line for the visits database per app server and
#      no other; the login's password is stored as a SCRAM verifier; port 5432 answers an
#      app server and does not answer the web server
#   7. the nightly dump timer is enabled; running the dump once leaves a new file
#   8. playbooks/db-restore-drill.yml restores a dump into a scratch database, the row
#      counts agree, and the scratch database is gone afterwards
#   9. playbooks/stack.yml twice; the second recap shows changed=0 failed=0 on every host;
#      the file with the database password is root's alone and the app's account cannot read it
#  10. ten requests through the web server: all 200, both app servers answer, the count
#      rises by one each time; the restore drill then restores those rows
#  11. with the database stopped the page says so in plain words and /healthz is not 200;
#      started again, /healthz is 200 within 30 s
#  12. an app server's address changed in a COPY of the inventory: stack.yml --check --diff
#      shows the new address replacing the old one in nginx.conf and in pg_hba.conf; with the
#      app servers out of that copy, web.yml --check --diff goes back to the static page and
#      db.yml closes the port and the pg_hba.conf lines; nothing on a server has changed
#  13. a firewall rule for an address that is no longer in the list is removed by the next
#      real run, and the wanted rules stay
#  14. playbooks/release.yml -e app_release=2 with scripts/ask.sh asking the whole time:
#      one server at a time, no visitor gets an error, both servers end on release 2
#  15. release 3 cannot read the table: the play fails on the first server, puts that server
#      back on release 2 and never reaches the second; still no visitor got an error
#  16. release 1 again (rolling back is a release like any other): both servers on release 1
#
# tests/app-lab.sh --stack-first   is for servers that have only the baseline (a lab rebuilt
# from its images): it runs stack.yml before web.yml and db.yml ever have, checks that the
# site answers from every app server, and then goes through the list above.
set -uo pipefail
cd "$(dirname "$0")/../ansible" || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mode=${1:-}
case "$mode" in ''|--stack-first) ;; *) echo "usage: tests/app-lab.sh [--stack-first]" >&2; exit 2 ;; esac
die() { echo "FAIL: $*"; echo "app-lab: FAIL"; exit 1; }
ok() { echo "ok   $*"; }
ip_of() { ansible-inventory --host "$1" | jq -r .ansible_host; }
hosts_of() { ansible-inventory --list | jq -r --arg g "$1" '.[$g].hosts // [] | .[]' | xargs; }
# Lab VMs are rebuilt and their addresses reused: ssh must not consult known_hosts.
sshq() { ssh -i ~/.ssh/lab_key -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 "sysadmin@$(ip_of "$1")" "${@:2}"; }
play() { # play LOG ARGS...: run ansible-playbook, keep its output in LOG
  local log=$1; shift
  ansible-playbook "$@" >"$log" 2>&1
}
recap_ok() { # recap_ok LOG HOSTS: every host line shows changed=0 and failed=0
  local recap; recap=$(sed -n '/PLAY RECAP/,/^$/p' "$1"); echo "$recap"
  [ "$(echo "$recap" | grep -c 'changed=0 ')" -eq "$2" ] || return 1
  [ "$(echo "$recap" | grep -c 'failed=0 ')" -eq "$2" ] || return 1
}
twice() { # twice NAME PLAYBOOK HOSTS: run it twice; the second run changes nothing
  [ -f "$2" ] || die "$2 does not exist"
  play "$tmp/$1-1.log" "$2" || { tail -25 "$tmp/$1-1.log"; die "$2 run 1"; }
  play "$tmp/$1-2.log" "$2" || { tail -25 "$tmp/$1-2.log"; die "$2 run 2"; }
  recap_ok "$tmp/$1-2.log" "$3" || die "second $2 run is not idempotent or had failures"
  ok "$2 second run: changed=0 failed=0"
}

web=$(hosts_of web_servers); db=$(hosts_of db_servers); apps=$(hosts_of app_servers)
[ "$(echo "$web" | wc -w)" -eq 1 ] || die "the inventory needs exactly one host in web_servers (found: '$web'). The App guide appends groups-app.yml.example to groups.yml."
[ "$(echo "$db" | wc -w)" -eq 1 ] || die "the inventory needs exactly one host in db_servers (found: '$db'). The App guide appends groups-app.yml.example to groups.yml."
[ "$(echo "$apps" | wc -w)" -ge 2 ] || die "the inventory needs at least two hosts in app_servers (found: '$apps'). Terraform writes that group once app-servers.tf is switched on."
web_ip=$(ip_of "$web"); db_ip=$(ip_of "$db"); app1=${apps%% *}

site_ok() { # https answers 200 and the page names the web server
  local code body
  code=$(curl -sk -m 5 -o /dev/null -w '%{http_code}' "https://$web_ip/")
  body=$(curl -sk -m 5 "https://$web_ip/")
  [ "$code" = 200 ] || { echo "https://$web answered '$code'"; return 1; }
  case "$body" in *"$web"*) return 0 ;; *) echo "the page does not name $web"; return 1 ;; esac
}

ask() { # ask PATH: sets code and body
  body=$(curl -sk -m 5 -w '\n%{http_code}' "https://$web_ip$1"); code=${body##*$'\n'}; body=${body%$'\n'*}
}
ten_visits() { # ten requests through the web server: all 200, every app server answers, the count rises by one
  local i server count seen="" h; last=""
  for i in 1 2 3 4 5 6 7 8 9 10; do
    ask /
    [ "$code" = 200 ] || die "request $i to https://$web/ answered '$code': $body"
    server=$(echo "$body" | sed -n 's/^server: //p'); count=$(echo "$body" | sed -n 's/^visits: //p')
    [ -n "$server" ] && [ -n "$count" ] || die "request $i: the page has no 'server:' or no 'visits:' line: $body"
    # The count comes from a web page, and bash does arithmetic on the CONTENT of a
    # variable: anything but digits stops here, before it is added to.
    case "$count" in *[!0-9]*) die "request $i: the 'visits:' line is not a number: $count" ;; esac
    [ -z "$last" ] || [ "$count" -eq $((last + 1)) ] || die "request $i: the count went from $last to $count (expected $((last + 1)))"
    last=$count; seen="$seen $server"
  done
  for h in $apps; do
    case " $seen " in *" $h "*) ;; *) die "ten requests and $h never answered (answers came from:$seen)" ;; esac
  done
}

# Only with --stack-first: the whole stack from one playbook, on servers that had only the baseline.
if [ "$mode" = "--stack-first" ]; then
  if sshq "$web" 'command -v nginx' >/dev/null 2>&1; then die "--stack-first is for servers that have only the baseline, and $web already has nginx"; fi
  if sshq "$db" 'command -v psql' >/dev/null 2>&1; then die "--stack-first is for servers that have only the baseline, and $db already has PostgreSQL"; fi
  play "$tmp/first.log" playbooks/stack.yml || { tail -25 "$tmp/first.log"; die "stack.yml on servers that had only the baseline"; }
  ten_visits
  ok "stack.yml alone, on servers that had only the baseline: ten requests, all 200, every app server answered"
fi

# 1. the web server, twice
twice web playbooks/web.yml 1

# 2. the page over https, and http only redirects
site_ok || die "the static page"
ok "https://$web answers 200 and the page names $web"
redirect=$(curl -s -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' "http://$web_ip/some/page")
[ "$redirect" = "301 https://$web_ip/some/page" ] || die "http://$web/some/page answered '$redirect' (expected 301 to the same page on https)"
ok "http://$web answers 301 to https"

# 3. the certificate
openssl s_client -connect "$web_ip:443" -servername lab.example </dev/null 2>/dev/null | openssl x509 -out "$tmp/site.crt" 2>/dev/null
[ -s "$tmp/site.crt" ] || die "could not read the certificate from $web:443"
subject=$(openssl x509 -in "$tmp/site.crt" -noout -subject -nameopt RFC2253); issuer=$(openssl x509 -in "$tmp/site.crt" -noout -issuer -nameopt RFC2253)
[ "$subject" = "subject=CN=lab.example" ] || die "certificate subject is '$subject' (expected CN=lab.example)"
[ "${issuer#issuer=}" = "${subject#subject=}" ] || die "certificate issuer '$issuer' differs from its subject: not self-signed"
code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' --cacert "$tmp/site.crt" --resolve "lab.example:443:$web_ip" https://lab.example/)
[ "$code" = 200 ] || die "curl did not accept the site with its own certificate as the trusted one (answer '$code')"
ok "certificate: CN=lab.example, self-signed, and curl accepts https://lab.example once told to trust it"
# The role must renew a certificate before it runs out. Let the role itself make one
# that lasts two days (so it is the role's own kind of certificate, only short), then
# run the role as usual: it has to replace it, and the run after that has to change nothing.
days_left() { # is the certificate the site presents still valid in $1 days?
  openssl s_client -connect "$web_ip:443" -servername lab.example </dev/null 2>/dev/null | openssl x509 -noout -checkend $(( $1 * 86400 )) >/dev/null
}
sshq "$web" sudo rm -f /etc/nginx/tls/lab.example.crt || die "could not remove the certificate on $web"
play "$tmp/cert-short.log" playbooks/web.yml -e web_cert_days=2 -e web_cert_renew_days=1 || { tail -25 "$tmp/cert-short.log"; die "web.yml with a two-day certificate"; }
if days_left 3; then die "the two-day certificate was not made: the one on $web is still valid in three days"; fi
play "$tmp/cert-renew.log" playbooks/web.yml || { tail -25 "$tmp/cert-renew.log"; die "web.yml on a certificate that is about to expire"; }
days_left 700 || die "the certificate on $web expires within two days and the role did not replace it"
play "$tmp/cert-again.log" playbooks/web.yml || { tail -25 "$tmp/cert-again.log"; die "web.yml after the certificate was renewed"; }
recap_ok "$tmp/cert-again.log" 1 >/dev/null || die "the run after the renewal changed something again"
site_ok || die "the site after the certificate was renewed"
ok "a certificate about to expire is replaced by the next run; the run after that changes nothing"

# 4. a setting nginx rejects must not take the site down
if play "$tmp/web-bad.log" playbooks/web.yml -e web_worker_connections=many; then die "web.yml with worker_connections=many did not fail"; fi
grep -q 'failed=1' "$tmp/web-bad.log" || { tail -15 "$tmp/web-bad.log"; die "web.yml with a bad setting failed, but not on the web server's own task"; }
site_ok || die "the site is down after a refused configuration"
ok "a configuration nginx rejects fails the play and the site keeps answering"

# 5. the database server, twice
twice db playbooks/db.yml 1

# 6. who may log in, and who can reach the port
hba=$(sshq "$db" sudo cat /var/lib/pgsql/data/pg_hba.conf) || die "could not read pg_hba.conf on $db"
for h in $apps; do
  echo "$hba" | grep -Eq "^host[[:space:]]+visits[[:space:]]+visits[[:space:]]+$(ip_of "$h" | sed 's/\./\\./g')/32[[:space:]]+scram-sha-256" || die "pg_hba.conf has no scram-sha-256 line for $h"
done
lines=$(echo "$hba" | awk '$1 !~ /^#/ && $2 == "visits"' | wc -l)
[ "$lines" -eq "$(echo "$apps" | wc -w)" ] || die "pg_hba.conf has $lines line(s) for the visits database, expected one per app server"
ok "pg_hba.conf: one scram-sha-256 line for the visits database per app server, no other"
# pg_hba.conf asks for SCRAM; a password that was stored as md5 could never answer it.
stored=$(sshq "$db" "sudo -u postgres psql -Atc \"select left(rolpassword, 13) from pg_authid where rolname = 'visits'\"")
[ "$stored" = "SCRAM-SHA-256" ] || die "the visits login's password is stored as '$stored...', not as a SCRAM-SHA-256 verifier"
ok "the visits login's password is stored as a SCRAM-SHA-256 verifier"
sshq "$app1" "timeout 3 bash -c '</dev/tcp/$db_ip/5432'" 2>/dev/null || die "port 5432 on $db does not answer $app1"
if sshq "$web" "timeout 3 bash -c '</dev/tcp/$db_ip/5432'" 2>/dev/null; then die "port 5432 on $db answers $web, which is not an app server"; fi
ok "port 5432 on $db answers $app1 and does not answer $web"

# 7. the nightly dump
[ "$(sshq "$db" systemctl is-enabled visits-dump.timer 2>/dev/null)" = enabled ] || die "visits-dump.timer is not enabled on $db"
before=$(sshq "$db" 'sudo sh -c "ls -1t /var/backups/visits/*.dump 2>/dev/null | head -1"')
sleep 1   # the file name carries the time to the second
sshq "$db" sudo systemctl start visits-dump.service || die "visits-dump.service failed on $db"
after=$(sshq "$db" 'sudo sh -c "ls -1t /var/backups/visits/*.dump 2>/dev/null | head -1"')
[ -n "$after" ] && [ "$after" != "$before" ] || die "running the dump left no new file in /var/backups/visits (newest: '$after')"
ok "visits-dump.timer is enabled; one run wrote $(basename "$after")"

# 8. a dump counts once it has been restored
[ -f playbooks/db-restore-drill.yml ] || die "playbooks/db-restore-drill.yml does not exist"
play "$tmp/drill.log" playbooks/db-restore-drill.yml || { tail -25 "$tmp/drill.log"; die "db-restore-drill.yml"; }
grep -q 'The restored copy holds' "$tmp/drill.log" || { tail -25 "$tmp/drill.log"; die "the drill did not report what it compared"; }
left=$(sshq "$db" "sudo -u postgres psql -Atc \"select count(*) from pg_database where datname = 'visits_restore'\"")
[ "$left" = 0 ] || die "the scratch database visits_restore is still there after the drill"
ok "restore drill: $(grep -o 'The restored copy holds[^"]*' "$tmp/drill.log" | head -1), scratch database dropped"

# 9. the whole stack, twice
stack_hosts=$(( 2 + $(echo "$apps" | wc -w) ))
twice stack playbooks/stack.yml "$stack_hosts"

for h in $apps; do
  perms=$(sshq "$h" "sudo stat -c '%U:%G %a' /etc/visits/visits.env")
  [ "$perms" = "root:root 600" ] || die "/etc/visits/visits.env on $h is '$perms' (expected root:root 600): it holds the database password"
  if sshq "$h" sudo -u visits cat /etc/visits/visits.env >/dev/null 2>&1; then die "the app's own account can read /etc/visits/visits.env on $h"; fi
done
ok "the file with the database password is root's alone; the app's account cannot read it"

# 10. through the web server to both app servers and one database
ten_visits
ok "ten requests: all 200, every app server answered, the count rose by one each time (now $last)"
play "$tmp/drill2.log" playbooks/db-restore-drill.yml || { tail -25 "$tmp/drill2.log"; die "db-restore-drill.yml with rows in the table"; }
restored=$(grep -o 'The restored copy holds [0-9]*' "$tmp/drill2.log" | head -1 | grep -o '[0-9]*$')
[ "${restored:-0}" -ge 10 ] || die "the drill restored '${restored:-nothing}' rows; the table holds at least 10"
ok "restore drill with visits in the table: $restored rows restored"

# 11. the database is down
db_stopped=1; trap 'sshq "$db" sudo systemctl start postgresql >/dev/null 2>&1; rm -rf "$tmp"' EXIT
sshq "$db" sudo systemctl stop postgresql || die "could not stop postgresql on $db"
ask /healthz
[ "$code" != 200 ] || die "/healthz answered 200 with the database stopped"
down_code=$code
ask /
case "$body" in *"database is not answering"*) ;; *) die "with the database stopped the page answered '$code' and did not say that the database is not answering: $body" ;; esac
ok "database stopped: /healthz answers $down_code and the page says the database is not answering"
sshq "$db" sudo systemctl start postgresql || die "could not start postgresql on $db"
for i in $(seq 1 15); do ask /healthz; [ "$code" = 200 ] && break; sleep 2; done
[ "$code" = 200 ] || die "/healthz still answers '$code' 30 s after the database came back"
trap 'rm -rf "$tmp"' EXIT
ok "database started again: /healthz answers 200"

# 12. an address changes: the files follow the inventory, and a dry run shows it
moved=${apps##* }; old_ip=$(ip_of "$moved"); new_ip=192.0.2.55   # 192.0.2.0/24 is reserved for documentation
cp -r inventories/hyperv-lab "$tmp/inv"
# The app servers' addresses are in app-hosts.yml, the file app-servers.tf writes.
sed -i "s/ansible_host: $(echo "$old_ip" | sed 's/\./\\./g')\$/ansible_host: $new_ip/" "$tmp/inv/app-hosts.yml"
grep -q "ansible_host: $new_ip" "$tmp/inv/app-hosts.yml" || die "could not change $moved's address in the copy of the inventory"
play "$tmp/moved.log" playbooks/stack.yml -i "$tmp/inv" --check --diff --limit 'db_servers:web_servers' || { tail -25 "$tmp/moved.log"; die "stack.yml --check --diff with a changed address"; }
grep -Eq "^\+[[:space:]]*server $new_ip:8000" "$tmp/moved.log" || die "the dry run does not add $new_ip to nginx.conf"
grep -Eq "^-[[:space:]]*server $(echo "$old_ip" | sed 's/\./\\./g'):8000" "$tmp/moved.log" || die "the dry run does not remove the old address from nginx.conf"
grep -Eq "^\+host[[:space:]]+visits[[:space:]]+visits[[:space:]]+$new_ip/32" "$tmp/moved.log" || die "the dry run does not add $new_ip to pg_hba.conf"
grep -Eq "^-host[[:space:]]+visits[[:space:]]+visits[[:space:]]+$(echo "$old_ip" | sed 's/\./\\./g')/32" "$tmp/moved.log" || die "the dry run does not remove the old address from pg_hba.conf"
ok "address changed in a copy of the inventory: the dry run replaces it in nginx.conf and in pg_hba.conf"
# The app servers leave the inventory altogether, which is what deleting app-servers.tf and
# applying does: web.yml goes back to the static page, db.yml closes the port and the lines.
rm "$tmp/inv/app-hosts.yml"
play "$tmp/gone.log" playbooks/web.yml playbooks/db.yml -i "$tmp/inv" --check --diff || { tail -25 "$tmp/gone.log"; die "web.yml and db.yml --check --diff with no app servers in the inventory"; }
grep -Eq "^-[[:space:]]*proxy_pass " "$tmp/gone.log" || die "with no app servers, the dry run of web.yml leaves proxy_pass in nginx.conf"
grep -Eq "^\+[[:space:]]*root /var/www/lab;" "$tmp/gone.log" || die "with no app servers, the dry run of web.yml does not go back to the static page"
for h in $apps; do
  gone_ip=$(ip_of "$h" | sed 's/\./\\./g')
  grep -Eq "^-host[[:space:]]+visits[[:space:]]+visits[[:space:]]+$gone_ip/32" "$tmp/gone.log" || die "with no app servers, the dry run of db.yml keeps the pg_hba.conf line of $h"
  grep -Eq "^changed: .*source address=\"$gone_ip\" port port=\"5432\"" "$tmp/gone.log" || die "with no app servers, the dry run of db.yml keeps port 5432 open to $h"
done
if grep -Eq "^\+host[[:space:]]+visits" "$tmp/gone.log"; then die "with no app servers, the dry run of db.yml still writes a pg_hba.conf line"; fi
ok "app servers out of a copy of the inventory: the dry run puts the static page back and closes the database to them"
if sshq "$web" "grep -q '$new_ip' /etc/nginx/nginx.conf" || sshq "$db" "sudo grep -q '$new_ip' /var/lib/pgsql/data/pg_hba.conf"; then die "the dry run changed a file on a server"; fi
ask /
[ "$code" = 200 ] || die "the site answers '$code' after the dry run"
ok "the dry run changed nothing on a server; the site still answers"

# 13. a firewall rule nobody wants any more is taken back by a real run. The base
# role's firewall tasks only add rules, so each role removes what it no longer asks for.
stale=192.0.2.77
sshq "$db" "sudo firewall-cmd -q --permanent --add-rich-rule='rule family=\"ipv4\" source address=\"$stale\" port port=\"5432\" protocol=\"tcp\" accept' && sudo firewall-cmd -q --reload" || die "could not plant a stale firewall rule on $db"
sshq "$app1" "sudo ufw allow from $stale to any port 8000 proto tcp >/dev/null" || die "could not plant a stale firewall rule on $app1"
play "$tmp/stale.log" playbooks/stack.yml || { tail -25 "$tmp/stale.log"; die "stack.yml with stale firewall rules planted"; }
rules=$(sshq "$db" "sudo firewall-cmd --list-rich-rules; sudo firewall-cmd --permanent --list-rich-rules")
case "$rules" in *"$stale"*) die "the firewall on $db still lets $stale reach port 5432" ;; esac
for h in $apps; do
  case "$rules" in *"source address=\"$(ip_of "$h")\" port port=\"5432\""*) ;; *) die "the firewall on $db lost the rule for $h" ;; esac
done
rules=$(sshq "$app1" sudo ufw status)
case "$rules" in *"$stale"*) die "the firewall on $app1 still lets $stale reach port 8000" ;; esac
echo "$rules" | grep -Eq "^8000/tcp +ALLOW +$(echo "$web_ip" | sed 's/\./\\./g') " || die "the firewall on $app1 lost the web server's rule for port 8000"
ok "firewall rules for an address that left the list are taken back; the wanted rules stay"

# 14 to 16: releases, with visitors on the site the whole time
[ -f playbooks/release.yml ] || die "playbooks/release.yml does not exist"
ask_pid=""
asking_start() { # scripts/ask.sh in the background, until asking_stop
  ../scripts/ask.sh "https://$web_ip/" 1800 >"$tmp/tally" 2>&1 & ask_pid=$!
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
all_on() { # all_on N: every app server runs release N, and the site says so
  local h r i
  for h in $apps; do
    r=$(sshq "$h" 'basename "$(readlink /opt/visits/current)"')
    [ "$r" = "$1" ] || { echo "$h runs release '$r', not release $1"; return 1; }
  done
  for i in 1 2 3 4 5 6; do
    ask /
    [ "$code" = 200 ] || { echo "the site answered '$code'"; return 1; }
    case "$body" in "visits, release $1"*) ;; *) echo "the page does not say release $1: $body"; return 1 ;; esac
  done
}

# 14. a good release
asking_start
play "$tmp/rel2.log" playbooks/release.yml -e app_release=2 || { asking_stop; tail -25 "$tmp/rel2.log"; die "release.yml -e app_release=2"; }
asking_stop
batches=$(grep -c '^PLAY \[' "$tmp/rel2.log")
[ "$batches" -eq "$(echo "$apps" | wc -w)" ] || die "release.yml ran $batches batch(es); one server at a time means one for each app server"
all_on 2 || die "after releasing 2"
no_errors || die "visitors got errors while release 2 went out: $tally"
ok "release 2, one server at a time, with visitors on the site: $tally"

# 15. a release that cannot work
asking_start
if play "$tmp/rel3.log" playbooks/release.yml -e app_release=3; then asking_stop; die "release 3 cannot read the table, and release.yml reported success"; fi
asking_stop
grep -q "Release 3 did not pass its health check on $app1" "$tmp/rel3.log" || { tail -25 "$tmp/rel3.log"; die "release.yml failed, but not with the health check's message for $app1"; }
recap=$(sed -n '/PLAY RECAP/,/^$/p' "$tmp/rel3.log")
echo "$recap" | grep -Eq "^$app1 .*failed=[1-9]" || die "the recap does not show $app1 as failed"
for h in ${apps#* }; do
  if echo "$recap" | grep -q "^$h "; then die "the play went on to $h after $app1 had failed"; fi
done
all_on 2 || die "after the failed release 3"
no_errors || die "visitors got errors while release 3 failed: $tally"
ok "release 3 failed its health check on $app1, which is back on release 2; the play never reached the next server: $tally"

# 16. back to release 1
asking_start
play "$tmp/rel1.log" playbooks/release.yml -e app_release=1 || { asking_stop; tail -25 "$tmp/rel1.log"; die "release.yml -e app_release=1"; }
asking_stop
all_on 1 || die "after going back to release 1"
no_errors || die "visitors got errors while going back to release 1: $tally"
ok "release 1 again, the same way: $tally"

echo "app-lab: PASS"
