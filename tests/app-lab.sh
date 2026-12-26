#!/usr/bin/env bash
# End-to-end check of the App guide against the running lab, in the guide's order.
# Needs: the lab up with the app servers (terraform apply), the baseline applied
# (playbooks/base.yml), ansible/.vault_pass, jq, curl, openssl.
# Checks, stopping at the first failure:
#   1. playbooks/web.yml twice; the second recap shows changed=0 failed=0
#   2. https answers 200 with a page that names the server; http answers 301 to https
#   3. the certificate is for lab.example and signed by itself; curl accepts the site
#      once it is told to trust that one certificate
#   4. a web.yml run with a setting nginx rejects fails, and the site still answers
#   5. playbooks/db.yml twice; the second recap shows changed=0 failed=0
#   6. pg_hba.conf holds one scram-sha-256 line for the visits database per app server and
#      no other; the login's password is stored as a SCRAM verifier; port 5432 answers an
#      app server and does not answer the web server
#   7. the nightly dump timer is enabled; running the dump once leaves a new file
#   8. playbooks/db-restore-drill.yml restores a dump into a scratch database, the row
#      counts agree, and the scratch database is gone afterwards
set -uo pipefail
cd "$(dirname "$0")/../ansible" || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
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
[ "$(echo "$web" | wc -w)" -eq 1 ] || die "the inventory needs exactly one host in web_servers (found: '$web')"
[ "$(echo "$db" | wc -w)" -eq 1 ] || die "the inventory needs exactly one host in db_servers (found: '$db')"
[ "$(echo "$apps" | wc -w)" -ge 2 ] || die "the inventory needs at least two hosts in app_servers (found: '$apps')"
web_ip=$(ip_of "$web"); db_ip=$(ip_of "$db"); app1=${apps%% *}

site_ok() { # https answers 200 and the page names the web server
  local code body
  code=$(curl -sk -m 5 -o /dev/null -w '%{http_code}' "https://$web_ip/")
  body=$(curl -sk -m 5 "https://$web_ip/")
  [ "$code" = 200 ] || { echo "https://$web answered '$code'"; return 1; }
  case "$body" in *"$web"*) return 0 ;; *) echo "the page does not name $web"; return 1 ;; esac
}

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

echo "app-lab: PASS"
