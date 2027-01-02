#!/usr/bin/env bash
# End-to-end check of the Adopt guide against the running lab.
# Needs: the hand-built server up and taken over (the guide up to its fifth
# module: scripts/adopt/hand-built-vm.ps1, hand-built.sh, terraform apply in
# terraform/environments/adopt, playbooks/intranet.yml run once), tests/host.env,
# ansible/.vault_pass, curl, jq.
# Checks, stopping at the first failure:
#   1. terraform plan in environments/adopt reports no changes
#   2. a plan to destroy the server is refused (prevent_destroy); nothing is destroyed
#   3. playbooks/intranet.yml --check reports changed=0 failed=0 for intranet-01
#   4. the site answers 200, /docs/ answers 401 without and 200 with the password,
#      and no answer names the nginx version
#   5. the nightly job is in /etc/cron.d and no longer in root's own crontab;
#      vm.swappiness is 10 and a file says so
#   6. a note changed on the VM by hand: drift-check.sh exits 1 and shows the note;
#      changed back by hand: it exits 0. The server was not restarted by any of it
#   7. a line changed in the site's configuration by hand: drift-check.sh exits 1 and
#      shows the line; the playbook puts it back; drift-check.sh exits 0
# And with the copy built (copy.tf in place, the guide's sixth module):
#   8. playbooks/intranet.yml on both servers, twice: the second run changes nothing
#   9. the restore drill brings the documents to the copy
#  10. the two --compare reports differ in one line: the tool somebody left on the
#      old server
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
# shellcheck disable=SC1091
. tests/host-lib.sh   # psrun, and it changes to the repository's top directory
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tf=terraform/environments/adopt
n=0
pass() { n=$((n + 1)); printf 'ok   %2d. %s\n' "$n" "$*"; }
die()  { printf 'FAIL %2d. %s\n' "$((n + 1))" "$*"; echo "adopt-lab: FAIL"; exit 1; }
play() { (cd ansible && ANSIBLE_FORCE_COLOR=0 ansible-playbook "$@" 2>&1); }
recap() { sed -n '/^PLAY RECAP/,/^$/p' | grep -E "^$1 "; }
on()   { (cd ansible && ansible "$1" -b -m shell -a "$2" 2>/dev/null | tail -n +2); }
booted() { on intranet-01 'uptime -s'; }

ip=$(cd ansible && ansible-inventory --host intranet-01 2>/dev/null | jq -r '.ansible_host // empty')
[ -n "$ip" ] || die "intranet-01 is not in the inventory (terraform apply in $tf writes adopt-hosts.yml)"
boot0=$(booted)

(cd "$tf" && terraform plan -input=false -no-color -lock=false -detailed-exitcode >"$tmp/plan" 2>&1)
[ $? -eq 0 ] || die "terraform plan reports changes or an error: $(grep -E '^Plan:|Error' "$tmp/plan" | head -2 | tr '\n' ' ')"
pass "terraform plan: no changes"

(cd "$tf" && terraform plan -destroy -input=false -no-color -lock=false -target=hyperv_machine_instance.intranet >"$tmp/destroy" 2>&1)
rc=$?
{ [ $rc -ne 0 ] && grep -q 'Instance cannot be destroyed' "$tmp/destroy"; } || die "a plan to destroy the server was not refused (exit $rc)"
pass "a plan to destroy the server is refused"

play playbooks/intranet.yml --limit intranet-01 --check >"$tmp/check"
recap intranet-01 <"$tmp/check" | grep -q 'changed=0 .*failed=0' || die "--check on intranet-01: $(recap intranet-01 <"$tmp/check")"
pass "playbooks/intranet.yml --check: changed=0"

code() { curl -s -o /dev/null -m 10 -w '%{http_code}' "$@"; }
[ "$(code "http://$ip/")" = 200 ] || die "the site does not answer 200"
[ "$(code "http://$ip/docs/")" = 401 ] || die "/docs/ without a password is not 401"
# LAB VALUE: the account and its password are printed in scripts/adopt/hand-built.sh.
docs_login="staff:intranet-lab-only"
[ "$(code -u "$docs_login" "http://$ip/docs/")" = 200 ] || die "/docs/ with the password is not 200"
curl -s -m 10 -D - -o /dev/null "http://$ip/nothing-here" | grep -i '^server:' | grep -q '[0-9]' && die "an answer names the nginx version"
pass "the site answers, /docs/ wants the password, no version number"

on intranet-01 'cat /etc/cron.d/intranet-backup' | grep -q 'intranet-docs.tgz' || die "the nightly job is not in /etc/cron.d"
[ "$(on intranet-01 'crontab -l 2>/dev/null | grep -c intranet-docs || true')" = 0 ] || die "the job is still in root's own crontab"
[ "$(on intranet-01 'sysctl -n vm.swappiness')" = 10 ] || die "vm.swappiness is not 10"
on intranet-01 'cat /etc/sysctl.d/60-intranet.conf' | grep -q 'vm.swappiness' || die "no file holds vm.swappiness"
pass "the nightly job is in a file, and so is the kernel setting"

note=$(psrun "(Get-VM -Name intranet-01).Notes")
[ -n "$note" ] || die "could not read the VM's note from the host"
psrun "Set-VM -Name intranet-01 -Notes 'changed by tests/adopt-lab.sh'" >/dev/null
scripts/adopt/drift-check.sh >"$tmp/drift" 2>&1; rc=$?
psrun "Set-VM -Name intranet-01 -Notes '$note'" >/dev/null
{ [ $rc -eq 1 ] && grep -q 'changed by tests/adopt-lab.sh' "$tmp/drift"; } || die "a changed note: drift-check exit $rc"
scripts/adopt/drift-check.sh >"$tmp/drift" 2>&1 || die "the note is back, but drift-check exits $?"
[ "$(booted)" = "$boot0" ] || die "the server was restarted"
pass "a note changed by hand is found, put back by hand, and the server kept running"

on intranet-01 "sed -i 's/autoindex on;/autoindex off;/' /etc/nginx/sites-available/intranet && systemctl reload nginx" >/dev/null
scripts/adopt/drift-check.sh >"$tmp/drift" 2>&1; rc=$?
{ [ $rc -eq 1 ] && grep -q -- '-        autoindex off;' "$tmp/drift"; } || { play playbooks/intranet.yml --limit intranet-01 >/dev/null; die "a changed line: drift-check exit $rc"; }
play playbooks/intranet.yml --limit intranet-01 >"$tmp/fix"
recap intranet-01 <"$tmp/fix" | grep -q 'failed=0' || die "the playbook could not put the line back"
scripts/adopt/drift-check.sh >"$tmp/drift" 2>&1 || die "the line is back, but drift-check exits $?"
pass "a line changed by hand is found and put back by the playbook"

if ! (cd ansible && ansible-inventory --host intranet-02 >/dev/null 2>&1); then
  echo "adopt-lab: PASS ($n checks; the copy is not built, so the last three were not run)"
  exit 0
fi

play playbooks/intranet.yml >/dev/null
play playbooks/intranet.yml >"$tmp/second"
for h in intranet-01 intranet-02; do
  recap "$h" <"$tmp/second" | grep -q 'changed=0 .*failed=0' || die "second run on $h: $(recap "$h" <"$tmp/second")"
done
pass "the playbook on both servers: a second run changes nothing"

play playbooks/intranet-restore-drill.yml --limit intranet-02 -e intranet_restore_from=intranet-01 >"$tmp/restore"
grep -q 'documents restored from intranet-01' "$tmp/restore" || die "the restore drill did not finish: $(tail -3 "$tmp/restore" | tr '\n' ' ')"
pass "the restore drill brings the documents to the copy"

for h in intranet-01 intranet-02; do
  (cd ansible && ansible "$h" -b -m script -a '../scripts/adopt/server-report.sh --compare' 2>/dev/null) | jq -Rrs 'sub("^[^{]*"; "") | fromjson | .stdout' | tr -d '\r' >"$tmp/$h.txt"
  [ "$(wc -l <"$tmp/$h.txt")" -gt 500 ] || die "the --compare report of $h is too short to be one"
done
d=$(diff "$tmp/intranet-01.txt" "$tmp/intranet-02.txt" | grep '^[<>]')
[ "$d" = "< traceroute" ] || die "the two reports differ in more than the one tool: $(printf '%s' "$d" | head -5 | tr '\n' '|')"
pass "the two servers differ in one line: the tool somebody left on the old one"

echo "adopt-lab: PASS ($n checks)"
