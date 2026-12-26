#!/usr/bin/env bash
# The lab is up: every VM the environment declares (terraform output vm_names) reports an
# address on the LAN and answers SSH as sysadmin with its own name, Ansible pings them all
# through the inventory Terraform wrote, and a second plan is a no-op.
. "$(dirname "$0")/host-lib.sh"   # LAN_PREFIX; also cd to the repo root
ENV=terraform/environments/hyperv
INV=ansible/inventories/hyperv-lab/hosts.yml
SSH_OPTS=(-i "$HOME/.ssh/lab_key" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
rc=0
ok()   { echo "ok   $*"; }
fail() { echo "FAIL $*"; rc=1; }

ips_json=$(terraform -chdir="$ENV" output -json vm_ips 2>/dev/null) || ips_json='{}'
pairs=$(printf '%s' "$ips_json" | python3 -c 'import json,sys
d=json.load(sys.stdin); print(" ".join(f"{k}={v}" for k,v in sorted(d.items()) if v))')
count=$(echo "$pairs" | wc -w)
# How many VMs there should be: the names the code declares, with or without an address.
want=$(terraform -chdir="$ENV" output -json vm_names 2>/dev/null | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null) || want=0
[ "${want:-0}" -gt 0 ] || fail "terraform output vm_names is empty (has terraform apply run?)"
[ "$count" = "$want" ] && ok "vm_ips reports $count addresses, one for each of the $want declared VMs" || fail "vm_ips reports $count address(es) for $want declared VMs: $ips_json"
for pair in $pairs; do
  name=${pair%%=*}; ip=${pair#*=}
  case "$ip" in "$LAN_PREFIX"*) ok "$name is at $ip (on the LAN)" ;; *) fail "$name is at $ip (expected $LAN_PREFIX*)" ;; esac
  got=$(ssh "${SSH_OPTS[@]}" "sysadmin@$ip" hostname 2>/dev/null)
  [ "$got" = "$name" ] && ok "ssh sysadmin@$ip hostname → $got" || fail "ssh sysadmin@$ip hostname → '$got'"
done
if [ -r "$INV" ]; then
  pong=$(ANSIBLE_HOST_KEY_CHECKING=False ansible -i "$INV" linux -m ping 2>/dev/null | grep -c '"ping": "pong"')
  [ "$pong" = "$want" ] && ok "ansible -m ping: $pong pong" || fail "ansible -m ping: $pong pong (expected $want)"
else
  fail "$INV missing (Terraform writes it on apply)"
fi
# The plan runs from inside the folder, the way the guide runs it. Terraform keeps the
# inventory file's full path in its state, and -chdir can spell that path differently
# (it follows a symlinked checkout to its target), which shows up as a change that is not one.
(cd "$ENV" && terraform plan -no-color -input=false -detailed-exitcode >/dev/null 2>&1); code=$?
[ "$code" = 0 ] && ok "second terraform plan: No changes" || fail "second terraform plan exit $code (2 = changes pending, 1 = error)"
[ "$rc" -eq 0 ] && echo "lab-up: PASS" || echo "lab-up: FAIL"
exit "$rc"
