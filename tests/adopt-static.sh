#!/usr/bin/env bash
# Checks on the Adopt guide's scripts that need no Hyper-V host and no VM:
#   1. the shell scripts parse
#   2. server-report.sh runs without root and prints every section
#   3. its --compare form prints the same text twice in a row (nothing in it
#      changes by itself) and leaves out what names the machine
#   4. drift-check.sh keeps its promise about exit codes: 0 no drift, 1 drift,
#      2 a check could not run (terraform and ansible-playbook are stand-ins)
#   5. the two PowerShell files parse, vm-report.ps1 only reads, and
#      hand-built-vm.ps1 refuses to remove a VM it did not build
#   6. the role has the two tags the guide names, on the tasks it says
#   7. the Terraform folder starts the way the guide says: import blocks, and
#      the description of the server as an example that is not switched on
# Needs bash, dpkg (any Debian or Ubuntu), ansible-core; pwsh for step 5 (the
# step says SKIP without it).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ok()   { printf 'ok   %s\n' "$*"; }
bad()  { printf 'FAIL %s\n' "$*"; fail=1; }
step() { printf '\n== %s\n' "$*"; }

step "1. the shell scripts parse"
for f in scripts/adopt/*.sh; do
  if bash -n "$f" 2>"$tmp/err"; then ok "$f"; else bad "$f: $(head -1 "$tmp/err")"; fi
done

step "2. server-report.sh prints every section without root"
# One small directory instead of the server-wide defaults: the test is about
# the report's shape, and a build machine's home directory is large.
export REPORT_DIRS=/etc/cron.d REPORT_DATA_DIRS=/srv
if scripts/adopt/server-report.sh >"$tmp/report" 2>"$tmp/err"; then ok "exit 0"; else bad "exit $? ($(head -1 "$tmp/err"))"; fi
for s in identity "operating system" "packages: what people typed" "packaged configuration files that were edited" \
         "files no package owns, made or changed since first boot" "accounts people added" "scheduled jobs" services firewall data; do
  if grep -qxF "## $s" "$tmp/report"; then ok "section: $s"; else bad "no section '$s'"; fi
done

step "3. the --compare form holds still and does not name the machine"
scripts/adopt/server-report.sh --compare >"$tmp/a" 2>/dev/null
sleep 2
scripts/adopt/server-report.sh --compare >"$tmp/b" 2>/dev/null
if [ -s "$tmp/a" ] && cmp -s "$tmp/a" "$tmp/b"; then ok "two reports, 2 s apart, are the same ($(wc -l <"$tmp/a") lines)"; else bad "two reports differ: $(diff "$tmp/a" "$tmp/b" | head -3 | tr '\n' ' ')"; fi
if grep -q '^## identity' "$tmp/a"; then bad "the identity section is in the --compare form"; else ok "no identity section"; fi
if grep -q '^## packages: what people typed' "$tmp/a"; then bad "history is in the --compare form"; else ok "no history"; fi
for s in "every package, by name" "every enabled unit" "every kernel setting that holds still"; do
  if grep -qxF "## $s" "$tmp/a"; then ok "section: $s"; else bad "no section '$s'"; fi
done
if grep -qE '^kernel\.hostname|^kernel\.random\.' "$tmp/a"; then bad "a kernel setting that names the machine or changes by itself is listed"; else ok "no machine name or random value among the kernel settings"; fi
# Sizes the kernel works out from the machine's memory at boot differ between two machines that were
# set up the same way. They say something about the machine, not about what anybody configured.
if grep -qE '^fs\.epoll\.max_user_watches|^kernel\.threads-max|^vm\.min_free_kbytes|^net\.ipv4\.tcp_mem' "$tmp/a"; then bad "a size the kernel computes from the machine's memory is listed: $(grep -E '^fs\.epoll\.max_user_watches|^kernel\.threads-max|^vm\.min_free_kbytes|^net\.ipv4\.tcp_mem' "$tmp/a" | head -2 | tr '\n' ' ')"; else ok "no size computed from the machine's memory among the kernel settings"; fi
unset REPORT_DIRS REPORT_DATA_DIRS

step "4. drift-check.sh: exit codes"
# Stand-ins for the two tools. Each does what its FAKE_ variable says.
mkdir -p "$tmp/bin" "$tmp/tf"
cat >"$tmp/bin/terraform" <<'FAKE'
#!/bin/sh
case "${FAKE_TF:-clean}" in
  clean) echo "No changes. Your infrastructure matches the configuration."; exit 0 ;;
  drift) printf '  # thing.one will be updated in-place\n      ~ notes = "a" -> "b"\nPlan: 0 to add, 1 to change, 0 to destroy.\n'; exit 2 ;;
  error) echo "Error: could not connect" >&2; exit 1 ;;
esac
FAKE
cat >"$tmp/bin/ansible-playbook" <<'FAKE'
#!/bin/sh
recap() { printf '\nPLAY RECAP *****\nserver-01 : ok=5 changed=%s unreachable=%s failed=0 skipped=0\n\n' "$1" "$2"; }
case "${FAKE_AP:-clean}" in
  clean)   printf 'TASK [role : one] ***\nok: [server-01]\n'; recap 0 0; exit 0 ;;
  drift)   printf 'TASK [role : one] ***\n--- before\n+++ after\n-old\n+new\nchanged: [server-01]\n'; recap 1 0; exit 0 ;;
  down)    printf 'fatal: [server-01]: UNREACHABLE!\n'; recap 0 1; exit 4 ;;
  nohosts) printf 'skipping: no hosts matched\n'; exit 0 ;;
esac
FAKE
chmod +x "$tmp/bin/terraform" "$tmp/bin/ansible-playbook"
want() { # want <exit code> <last line> <FAKE_TF> <FAKE_AP> <label>
  out=$(PATH="$tmp/bin:$PATH" TF_DIR="$tmp/tf" FAKE_TF="$3" FAKE_AP="$4" scripts/adopt/drift-check.sh 2>&1); rc=$?
  last=$(printf '%s\n' "$out" | tail -1)
  if [ "$rc" = "$1" ] && [ "$last" = "$2" ]; then ok "$5: exit $rc, \"$last\""; else bad "$5: exit $rc, \"$last\" (wanted $1, \"$2\")"; fi
}
want 0 "drift-check: no drift"                    clean clean   "nothing differs"
want 1 "drift-check: DRIFT"                       drift clean   "the machine differs"
want 1 "drift-check: DRIFT"                       clean drift   "the inside differs"
want 2 "drift-check: COULD NOT CHECK (see above)" error clean   "terraform cannot plan"
want 2 "drift-check: COULD NOT CHECK (see above)" clean down    "the server does not answer"
want 2 "drift-check: COULD NOT CHECK (see above)" clean nohosts "the playbook matched no server"
want 2 "drift-check: COULD NOT CHECK (see above)" drift down    "drift and a failed check together"
out=$(PATH="$tmp/bin:$PATH" TF_DIR="$tmp/tf" FAKE_TF=clean FAKE_AP=drift scripts/adopt/drift-check.sh 2>&1)
if printf '%s\n' "$out" | grep -qxF -- '+new'; then ok "the output shows what would change"; else bad "the diff is missing from the output"; fi

step "5. the PowerShell files"
if command -v pwsh >/dev/null; then
  pwsh -NoProfile -NonInteractive -File tests/adopt-ps.ps1 || fail=1
else
  echo "SKIP pwsh is not installed"
fi

step "6. the role's tags"
tasks() { (cd ansible && ansible-playbook -i 'nobody,' playbooks/intranet.yml --list-tasks --tags "$1" 2>/dev/null) | grep -c "TAGS: \[$1\]"; }
n=$(tasks found-later); if [ "$n" = 2 ]; then ok "found-later: 2 tasks"; else bad "found-later: $n tasks (the guide says 2)"; fi
n=$(tasks decided-change); if [ "$n" = 2 ]; then ok "decided-change: 2 tasks"; else bad "decided-change: $n tasks (the guide says 2)"; fi

step "7. the Terraform folder starts with import blocks and an example"
# The guide lets Terraform write its own first draft (plan -generate-config-out).
# Terraform only does that for an import target that has no resource block yet,
# so the description must not be switched on in a fresh clone.
d=terraform/environments/adopt
tracked=$(git ls-files "$d" | sed "s|^$d/||")
for f in imports.tf intranet.tf.example copy.tf.example; do
  if printf '%s\n' "$tracked" | grep -qxF "$f"; then ok "$f is in the repo"; else bad "$f is not in the repo"; fi
done
on=$(grep -l '^resource ' $(git ls-files "$d/*.tf") 2>/dev/null | tr '\n' ' ')
if [ -z "$on" ]; then ok "no .tf file in the repo holds a resource block"; else bad "a resource block is switched on in: $on"; fi
for r in 'resource "hyperv_machine_instance" "intranet"' 'resource "hyperv_vhd" "intranet"' 'resource "local_file" "adopt_inventory"' 'output "intranet_ip"'; do
  if grep -qF "$r" "$d/intranet.tf.example" 2>/dev/null; then ok "the example holds: $r"; else bad "the example lacks: $r"; fi
done
for f in intranet.tf generated.tf; do
  if git check-ignore -q "$d/$f"; then ok "git ignores $f"; else bad "git does not ignore $d/$f"; fi
done
if command -v terraform >/dev/null; then
  for f in intranet copy; do
    cp "$d/$f.tf.example" "$tmp/$f.tf" 2>/dev/null
    if terraform fmt -check "$tmp/$f.tf" >/dev/null 2>&1; then ok "$f.tf.example is formatted"; else bad "$f.tf.example is not formatted (terraform fmt)"; fi
  done
else
  echo "SKIP terraform is not installed (format of the two examples)"
fi

echo
if [ $fail -eq 0 ]; then echo "adopt-static: PASS"; else echo "adopt-static: FAIL"; exit 1; fi
