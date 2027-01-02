#!/usr/bin/env bash
# drift-check.sh: has anything changed that the code does not say?
#
#   scripts/adopt/drift-check.sh
#
# Two questions, two tools, and neither changes anything:
#   terraform plan -detailed-exitcode     the machine, as the platform holds it
#   ansible-playbook --check --diff       the inside of the server
#
# Exit 0: both are as the code says. Exit 1: something differs, and the output
# above says what. Exit 2: a check could not run (no connection, a broken file),
# which is not the same as "no drift".
#
# Made to be run by a timer, and only worth it if somebody reads the result:
# have the timer mail or post the output when the exit code is not 0.
#
# TF_DIR and PLAYBOOK name what to check; the defaults are the Adopt guide's.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
TF_DIR=${TF_DIR:-$repo/terraform/environments/adopt}
PLAYBOOK=${PLAYBOOK:-playbooks/intranet.yml}
drift=0; broken=0

echo "== the machine: terraform plan in ${TF_DIR#"$repo"/}"
plan=$(cd "$TF_DIR" && terraform plan -input=false -no-color -lock=false -detailed-exitcode 2>&1)
case $? in
  0) echo "as the code says" ;;
  2) drift=1
     printf '%s\n' "$plan" | grep -E '^\s+[~+-] |^\s+# |^Plan:' ;;
  *) broken=1
     printf '%s\n' "$plan" | tail -15 ;;
esac

echo
echo "== the inside: ansible-playbook $PLAYBOOK --check --diff"
run=$(cd "$repo/ansible" && ANSIBLE_FORCE_COLOR=0 ansible-playbook "$PLAYBOOK" --check --diff 2>&1)
rc=$?
recap=$(printf '%s\n' "$run" | sed -n '/^PLAY RECAP/,/^$/p' | grep -E 'ok=[0-9]+')
if [ $rc -ne 0 ] || [ -z "$recap" ] || printf '%s\n' "$recap" | grep -qE 'unreachable=[1-9]|failed=[1-9]'; then
  broken=1
  printf '%s\n' "$run" | tail -15
elif printf '%s\n' "$recap" | grep -qE 'changed=[1-9]'; then
  drift=1
  # every changed task with the diff Ansible printed for it
  printf '%s\n' "$run" | awk '/^(TASK|RUNNING HANDLER) \[/ {task=$0; buf=""; next} /^changed: / {print task; printf "%s", buf; print; next} /^(ok|skipping): / {buf=""; next} {buf = buf $0 "\n"}' | grep -v -E '^[A-Z][a-z]+ [0-9]{2} [A-Z][a-z]+ [0-9]{4} ' | grep -v '^$'
  printf '%s\n' "$recap"
else
  echo "as the code says"
fi

echo
if [ $broken -eq 1 ]; then echo "drift-check: COULD NOT CHECK (see above)"; exit 2; fi
if [ $drift -eq 1 ]; then echo "drift-check: DRIFT"; exit 1; fi
echo "drift-check: no drift"
