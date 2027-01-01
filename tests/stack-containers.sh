#!/usr/bin/env bash
# The App guide's stack on four containers instead of four VMs: the same
# playbooks (stack.yml, release.yml), the same roles, another inventory
# (tests/stack-containers/hosts.yml). No lab VM and no Hyper-V host.
# Needs: Docker 28 or later and a user who may run it, ansible-core, the
# collections of ansible/requirements-git.yml, jq, curl.
# Checks, stopping at the first failure:
#   1. the two images build, and each of the four containers runs systemd
#   2. playbooks/stack.yml ends with failed=0 on all four
#   3. the site answers over HTTPS with the web role's own certificate, through
#      web -> app -> database: both app servers answer and the count rises
#   4. a second stack.yml run changes nothing
#   5. playbooks/release.yml -e app_release=2: the page says release 2
#   6. release 3 is broken on purpose: the play fails with exit code 2, the
#      first app server is back on release 2 and the second never left it
# Afterwards the containers and their network are removed.
#
#   tests/stack-containers.sh --keep     leave them running, to look around:
#                                        docker exec -it web-test-01 bash
#   tests/stack-containers.sh --remove   take them away and do nothing else
#
# Not tested here, because a container cannot: the firewall rules (the tasks
# tagged "firewall" are skipped; a container has no firewall of its own that is
# worth testing), the baseline, a restart of a server, and anything else that
# belongs to the kernel. tests/app-lab.sh tests those on the real VMs.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../ansible" || exit 2
mode=${1:-}
case "$mode" in ''|--keep|--remove) ;; *) echo "usage: tests/stack-containers.sh [--keep|--remove]" >&2; exit 2 ;; esac

inv=$here/stack-containers/hosts.yml
net=stack-test
# The images the two test images are built from, each by tag AND digest.
# To raise one:  docker buildx imagetools inspect ubuntu:24.04
ubuntu_base="ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09"
rocky_base="rockylinux/rockylinux:9.9@sha256:bb5755f96bec05ff26165e779ec843d7167544be9e50770508f307019a6d05c4"

tmp=$(mktemp -d)
die() { echo "FAIL: $*"; echo "stack-containers: FAIL"; exit 1; }
ok() { echo "ok   $*"; }
hosts_of() { ansible-inventory -i "$inv" --list | jq -r --arg g "$1" '.[$g].hosts // [] | .[]' | xargs; }
ip_of() { ansible-inventory -i "$inv" --host "$1" | jq -r .ansible_host; }
play() { # play LOG ARGS...: run ansible-playbook against the containers, keep its output in LOG
  local log=$1; shift
  ansible-playbook -i "$inv" "$@" >"$log" 2>&1
}
recap() { sed -n '/PLAY RECAP/,/^$/p' "$1"; }

command -v docker >/dev/null || die "docker is not installed on this machine"
docker info >/dev/null 2>&1 || die "this user may not talk to Docker (docker info failed)"
# ansible.cfg names .vault_pass. The lab password is public, so a stand-in is harmless.
[ -f .vault_pass ] || { echo labpassword > .vault_pass; echo "(created .vault_pass with the lab password)"; }

web=$(hosts_of web_servers); apps=$(hosts_of app_servers); db=$(hosts_of db_servers)
all="$db $apps $web"
[ -n "$web" ] && [ -n "$apps" ] && [ -n "$db" ] || die "$inv does not give all three groups a host"
subnet=$(ansible-inventory -i "$inv" --host "$web" | jq -r .lab_network)

remove() {
  # shellcheck disable=SC2086  # $all is a list of names
  docker rm -f $all >/dev/null 2>&1
  docker network rm "$net" >/dev/null 2>&1
  return 0
}
if [ "$mode" = --remove ]; then remove; echo "removed: $all, network $net"; rm -rf "$tmp"; exit 0; fi
finish() { [ "$mode" = --keep ] || remove; rm -rf "$tmp"; }
trap finish EXIT

# 1. images and containers
remove
docker build -q -t stack-test-ubuntu --build-arg "BASE=$ubuntu_base" -f "$here/stack-containers/ubuntu.Dockerfile" "$here/stack-containers" >"$tmp/build.log" 2>&1 \
  || { cat "$tmp/build.log"; die "the Ubuntu test image did not build"; }
docker build -q -t stack-test-rocky --build-arg "BASE=$rocky_base" -f "$here/stack-containers/rocky.Dockerfile" "$here/stack-containers" >"$tmp/build.log" 2>&1 \
  || { cat "$tmp/build.log"; die "the Rocky test image did not build"; }
docker network create --subnet "$subnet" "$net" >/dev/null || die "could not create the network $net ($subnet)"
for h in $all; do
  image=stack-test-ubuntu; [ "$h" = "$db" ] && image=stack-test-rocky
  # No --privileged and no added capability. systemd needs three things a
  # container does not have by default: its own cgroups to write to, and /run
  # and /tmp as memory file systems.
  docker run -d --name "$h" --hostname "$h" --network "$net" --ip "$(ip_of "$h")" \
    --security-opt writable-cgroups=true --tmpfs /run --tmpfs /run/lock --tmpfs /tmp \
    "$image" >/dev/null || die "could not start the container $h"
done
for h in $all; do
  state=""
  for _ in $(seq 1 30); do
    state=$(docker exec "$h" systemctl is-system-running 2>/dev/null)
    case "$state" in running|degraded) break ;; esac
    sleep 1
  done
  case "$state" in running|degraded) ;; *) die "systemd in $h did not come up (state '$state')" ;; esac
done
ok "two images built; $(echo "$all" | wc -w) containers run systemd, none of them privileged"

# 2. the stack
play "$tmp/s1.log" playbooks/stack.yml --skip-tags firewall || { tail -40 "$tmp/s1.log"; die "stack.yml against the containers"; }
recap "$tmp/s1.log"
ok "playbooks/stack.yml ran on the containers: failed=0"

# 3. the site, with the certificate the web role made as the only trusted one
web_ip=$(ip_of "$web")
docker exec "$web" cat /etc/nginx/tls/lab.example.crt >"$tmp/site.crt" || die "no certificate in $web"
ask() { # sets code and body
  body=$(curl -s -m 5 -w '\n%{http_code}' --cacert "$tmp/site.crt" --resolve "lab.example:443:$web_ip" https://lab.example/)
  code=${body##*$'\n'}; body=${body%$'\n'*}
}
# The number on the page's "visits:" line. It is checked to be digits and
# nothing else before anything counts with it: text from a page must never
# reach shell arithmetic unchecked. Sets n; call it in this shell, not in $( ).
count() {
  n=$(echo "$body" | sed -n 's/^visits: //p')
  case "$n" in ''|*[!0-9]*) die "the page's 'visits:' line is not a number: '$n'" ;; esac
}
ask; [ "$code" = 200 ] || die "the site answered '$code', not 200: $body"
count; first=$n; seen=""; asked=0
# nginx takes turns between the app servers, but each of its worker processes
# takes turns by itself, and it starts one worker per CPU. A container sees
# every CPU of the machine it runs on, so on a large machine the first requests
# can all land on workers whose turn it is to use the first server. Ask until
# both have answered; twice the number of workers is always enough.
workers=$(docker exec "$web" sh -c 'ps -C nginx --no-headers | wc -l')
all_seen() { local a; for a in $apps; do echo "$seen" | grep -qw "$a" || return 1; done; }
while [ "$asked" -lt $((2 * workers)) ] && ! all_seen; do
  ask; asked=$((asked + 1)); seen="$seen $(echo "$body" | sed -n 's/^server: //p')"
done
count; last=$n
all_seen || die "not every app server answered: $asked requests, answered by: $(echo "$seen" | xargs -n1 | sort | uniq -c | awk '{printf "%s%s (%s)", sep, $2, $1; sep=", "}')"
[ "$last" -eq $((first + asked)) ] || die "$asked more requests took the count from $first to $last, not to $((first + asked))"
ok "https://lab.example answers through $web; both app servers answer; $asked requests took the count from $first to $last"

# 4. the second run
play "$tmp/s2.log" playbooks/stack.yml --skip-tags firewall || { tail -40 "$tmp/s2.log"; die "stack.yml, second run"; }
recap "$tmp/s2.log"
recap "$tmp/s2.log" | grep -E 'changed=[1-9]' && die "the second stack.yml run changed something"
ok "second stack.yml run: changed=0 on every container"

# 5. a release
play "$tmp/r2.log" playbooks/release.yml -e app_release=2 || { tail -40 "$tmp/r2.log"; die "release.yml -e app_release=2"; }
ask; echo "$body" | grep -q 'release 2' || die "after release 2 the page does not say so: $body"
ok "release 2 went out, one container at a time, and the page says so"

# 6. the broken release
play "$tmp/r3.log" playbooks/release.yml -e app_release=3; rc=$?
[ "$rc" = 2 ] || { tail -40 "$tmp/r3.log"; die "release 3 should fail the play with exit code 2, got $rc"; }
for a in $apps; do
  now=$(docker exec "$a" readlink /opt/visits/current)
  [ "$now" = releases/2 ] || die "$a is on '$now' after the failed release, not on releases/2"
done
ask; [ "$code" = 200 ] || die "the site answered '$code' after the failed release"
ok "release 3 failed the play (exit code 2); both app servers are on release 2 and the site answers"

[ "$mode" = --keep ] && echo "     the containers stay: docker exec -it $web bash   (tests/stack-containers.sh --remove takes them away)"
echo "stack-containers: PASS"
