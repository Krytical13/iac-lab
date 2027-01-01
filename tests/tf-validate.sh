#!/usr/bin/env bash
# Format check for the whole repo, then init (no backend) + validate one root module.
#   tests/tf-validate.sh                  the Hyper-V environment (the default)
#   tests/tf-validate.sh azure            the Azure guardrails
#   tests/tf-validate.sh azure-network    the Azure network layer
#   tests/tf-validate.sh azure-identity   the Azure identity layer
#   tests/tf-validate.sh azure-vm         the Azure virtual machine (never applied)
#   tests/tf-validate.sh azure-desktop    the Azure virtual desktop pool
#   tests/tf-validate.sh adopt            the Adopt guide (a hand-built server, taken over)
set -u
env="${1:-hyperv}"
cd "$(dirname "$0")/.."
[ -d "terraform/environments/$env" ] || { echo "tf-validate: no environment named '$env'"; exit 1; }
rc=0
# The Adopt folder ships its description switched off (intranet.tf.example).
# Check it switched on (format included), and leave the folder as it was.
on=""
trap 'rm -f $on' EXIT
ex="terraform/environments/$env/intranet.tf"
if [ -f "$ex.example" ] && [ ! -f "$ex" ]; then cp "$ex.example" "$ex" && on="$PWD/$ex"; fi
terraform fmt -check -recursive . || { echo "tf-validate: fmt FAIL"; rc=1; }
cd "terraform/environments/$env"
terraform init -backend=false -input=false -no-color >/tmp/tf-init.$$ 2>&1 || { tail -n 8 /tmp/tf-init.$$; echo "tf-validate: init FAIL"; rc=1; }
rm -f /tmp/tf-init.$$
if [ "$rc" -eq 0 ]; then
  terraform validate -no-color || { echo "tf-validate: validate FAIL"; rc=1; }
fi
[ "$rc" -eq 0 ] && echo "tf-validate: PASS"
exit "$rc"
