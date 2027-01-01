#!/usr/bin/env bash
# End-to-end check of the App guide's container module against the running lab.
# Needs: the lab up, Docker on the hosts of the docker_servers group
# (playbooks/docker.yml), ansible/.vault_pass, jq, curl.
# Checks, stopping at the first failure:
#   1. playbooks/compose.yml twice; the second recap shows changed=0 failed=0
#   2. both containers report "healthy"; the page answers on the published port,
#      names the container as its server, and the count rises by one per request
#   3. the two files with the database password are root's alone
#   4. the database is not published: its port does not answer from outside the host
#   5. the project taken away (compose_state=absent) stops the page; brought back,
#      the count goes on where it was: the data is in the volume
#   6. ufw has no rule for the published port, and the port answers anyway; the
#      role's rule is what decides: with a network the control node is not in
#      (compose_allowed_from=192.0.2.0/24) the port stops answering, with the lab
#      network it answers again, and the chain holds one rule, not two
#   7. after a reboot the containers, the count and the rule are back by themselves
#   8. release 2 replaces the container and the page says so; release 3 cannot read
#      the table, so the play fails at the wait; the release from before is put back
#
# tests/compose-lab.sh --no-reboot   skips check 7.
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

# 1. the project, twice
play "$tmp/c1.log" playbooks/compose.yml || { tail -30 "$tmp/c1.log"; die "compose.yml run 1"; }
play "$tmp/c2.log" playbooks/compose.yml || { tail -30 "$tmp/c2.log"; die "compose.yml run 2"; }
recap_ok "$tmp/c2.log" || die "second compose.yml run is not idempotent or had failures"
ok "playbooks/compose.yml second run: changed=0 failed=0"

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
ok "the two files with the database password are root's alone"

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

# 7. a reboot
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

# 8. a release replaces the container; a bad one fails at the wait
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
