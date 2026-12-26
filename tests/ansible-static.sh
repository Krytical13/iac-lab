#!/usr/bin/env bash
# Static checks on the Ansible project, run from anywhere:
#   1. collections and Galaxy roles from requirements.yml install (idempotent)
#   2. the lab inventory directory parses with no warning (a stray file in an
#      inventory directory is read as a second inventory source)
#   3. site.yml and every playbook in playbooks/ pass --syntax-check
#   4. the App guide's two groups (groups-app.yml.example), appended to a copy of
#      the inventory, parse and give the web server its ports
#   5. the app's releases (roles/app/files/releases/) compile as Python
#   6. ansible-lint is clean (profile from ansible/.ansible-lint)
# Needs ansible-core and ansible-lint (pipx install ansible-lint). When the
# Terraform-written hosts.yml is absent (CI, a fresh fork) the example file
# stands in for it.
set -uo pipefail
cd "$(dirname "$0")/../ansible" || exit 2
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

step() { printf '\n== %s\n' "$*"; }

# ansible.cfg names .vault_pass; ansible-core 2.20+ refuses to run anything when
# that file is missing. The lab password is public, so a stand-in is harmless.
[ -f .vault_pass ] || { echo labpassword > .vault_pass; echo "(created .vault_pass with the lab password)"; }

step "ansible-galaxy install -r requirements.yml"
if ! ansible-galaxy install -r requirements.yml >"$tmp/galaxy.log" 2>&1; then
  cat "$tmp/galaxy.log"; echo "FAIL: requirements did not install"; fail=1
else
  grep -E 'was installed successfully|Nothing to do|already installed|Skipping' "$tmp/galaxy.log" | head -5
fi

inv=inventories/hyperv-lab
if [ ! -f "$inv/hosts.yml" ]; then
  cp -r "$inv/." "$tmp/inv" && cp "$tmp/inv/hosts.yml.example" "$tmp/inv/hosts.yml"
  inv="$tmp/inv"
  echo "(no hosts.yml: using hosts.yml.example as the inventory)"
fi

step "ansible-inventory --graph"
ansible-inventory -i "$inv" --graph >"$tmp/graph.txt" 2>&1
cat "$tmp/graph.txt"
grep -q '@linux:' "$tmp/graph.txt" || { echo "FAIL: no linux group in the inventory"; fail=1; }
grep -q 'WARNING' "$tmp/graph.txt" && { echo "FAIL: the inventory directory produced a warning"; fail=1; }

step "vault: group_vars/linux/vault.yml decrypts with .vault_pass"
# debug runs locally, so this works with the VMs off; ansible-inventory would
# print the still-encrypted value.
# Any value is fine: Module 06 of the Ansible guide has you rotate it and commit the new block.
got=$(ansible -i "$inv" ubuntu-lab-01 -m ansible.builtin.debug -a var=vault_snmpd_community 2>/dev/null | grep -o '"vault_snmpd_community": "[^"]*"' | cut -d'"' -f4)
echo "vault_snmpd_community = ${got:+(decrypted, ${#got} characters)}${got:-<none>}"
[ -n "$got" ] && [ "$got" != "VARIABLE IS NOT DEFINED!" ] || { echo "FAIL: vault_snmpd_community did not decrypt"; fail=1; }
echo wrong > "$tmp/wrong_pass"
err=$(ANSIBLE_VAULT_PASSWORD_FILE="$tmp/wrong_pass" ansible -i "$inv" ubuntu-lab-01 -m ansible.builtin.debug -a var=vault_snmpd_community 2>&1 || true)
if echo "$err" | grep -qE 'Decryption failed|no vault secrets|Invalid vault password'; then
  echo "wrong password -> $(echo "$err" | grep -oE 'Decryption failed[^.]*' | head -1)"
else
  echo "FAIL: a wrong vault password did not fail loudly"; fail=1
fi

step "ansible-playbook --syntax-check: site.yml and every playbook in playbooks/"
# site.yml imports only some of them; a playbook that is run on its own (the
# restore drill, a release) would otherwise never be parsed here.
for pb in site.yml playbooks/*.yml; do
  if ansible-playbook -i "$inv" "$pb" --syntax-check >"$tmp/syntax.log" 2>&1; then
    echo "ok   $pb"
  else
    tail -5 "$tmp/syntax.log"; echo "FAIL: syntax-check $pb"; fail=1
  fi
done

step "the App guide's groups, appended to a copy of the inventory"
# The App guide has you append groups-app.yml.example to groups.yml. Here that is
# done in a copy: the example hosts, groups.yml without those lines (in case you
# have added them already), then the lines. They must parse, put one server in
# each group, and give the web server its two ports although it is also a Docker
# host, whose group sets the same list to nothing.
src=inventories/hyperv-lab
mkdir "$tmp/appinv" && cp -r "$src/group_vars" "$tmp/appinv/" && cp "$src/hosts.yml.example" "$tmp/appinv/hosts.yml"
sed '/^# The App guide: /,$d' "$src/groups.yml" >"$tmp/appinv/groups.yml"
if [ ! -f "$src/groups-app.yml.example" ]; then
  echo "FAIL: $src/groups-app.yml.example does not exist"; fail=1
else
  cat "$src/groups-app.yml.example" >>"$tmp/appinv/groups.yml"
  ansible-inventory -i "$tmp/appinv" --list >"$tmp/appinv.json" 2>"$tmp/appinv.err"
  groups=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(",".join(d.get("web_servers",{}).get("hosts",[])), ",".join(d.get("db_servers",{}).get("hosts",[])))' "$tmp/appinv.json" 2>/dev/null)
  echo "web_servers and db_servers: ${groups:-<none>}"
  [ "$groups" = "ubuntu-lab-01 rocky-lab-01" ] || { cat "$tmp/appinv.err"; echo "FAIL: the two groups do not hold ubuntu-lab-01 and rocky-lab-01"; fail=1; }
  grep -q 'WARNING' "$tmp/appinv.err" && { cat "$tmp/appinv.err"; echo "FAIL: the inventory with the two groups produced a warning"; fail=1; }
  ports=$(ansible -i "$tmp/appinv" ubuntu-lab-01 -m ansible.builtin.debug -a "msg={{ extra_firewall_rules | map(attribute='port') | join(',') }}" 2>/dev/null | grep -o '"msg": "[^"]*"' | cut -d'"' -f4)
  echo "ports the web server opens beyond the baseline: ${ports:-<none>}"
  [ "$ports" = "80,443" ] || { echo "FAIL: ubuntu-lab-01 is in web_servers and docker_servers; the web server's list (80,443) must be the one that applies"; fail=1; }
fi

step "the app's releases are valid Python"
# Compiled only, not run: the app needs a database to do anything. The compiled
# files go to the temporary directory, not next to the sources.
for rel in roles/app/files/releases/*/visits.py; do
  if PYTHONPYCACHEPREFIX="$tmp/pyc" python3 -m py_compile "$rel" 2>"$tmp/py.log"; then
    echo "ok   $rel"
  else
    cat "$tmp/py.log"; echo "FAIL: $rel does not compile"; fail=1
  fi
done

step "ansible-lint"
if ! command -v ansible-lint >/dev/null; then
  echo "FAIL: ansible-lint not installed (pipx install ansible-lint)"; fail=1
elif ! ansible-lint >"$tmp/lint.log" 2>&1; then
  tail -25 "$tmp/lint.log"; echo "FAIL: ansible-lint"; fail=1
else
  tail -2 "$tmp/lint.log"
fi

[ "$fail" -eq 0 ] && echo "PASS: ansible static checks" || echo "FAIL: ansible static checks"
exit $fail
