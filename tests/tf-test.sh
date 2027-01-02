#!/usr/bin/env bash
# Unit tests for the Terraform code: terraform test in one root module.
#   tests/tf-test.sh                  the Hyper-V environment (the default)
#   tests/tf-test.sh azure            the Azure guardrails
#   tests/tf-test.sh azure-network    the Azure network layer
#   tests/tf-test.sh azure-identity   the Azure identity layer
#   tests/tf-test.sh azure-vm         the Azure virtual machine (never applied)
#   tests/tf-test.sh azure-desktop    the Azure virtual desktop pool
#   tests/tf-test.sh adopt            the Adopt guide (a hand-built server, taken over)
# Every provider is mocked in the test files, so this needs no Hyper-V host,
# no Azure account, no credentials and no state, and it creates nothing.
set -u
env="${1:-hyperv}"
cd "$(dirname "$0")/../terraform/environments/$env" 2>/dev/null || { echo "tf-test: no environment named '$env'"; exit 1; }
log=$(mktemp)
on=""
trap 'rm -f "$log" $on' EXIT
# The Adopt folder ships its description switched off (intranet.tf.example), so
# that Terraform can write a first draft of its own. Test it switched on, and
# leave the folder as it was.
if [ -f intranet.tf.example ] && [ ! -f intranet.tf ]; then cp intranet.tf.example intranet.tf && on=intranet.tf; fi
# init also installs the module copies that the test files load directly.
terraform init -backend=false -input=false -no-color >"$log" 2>&1 || { tail -n 8 "$log"; echo "tf-test: init FAIL"; exit 1; }
terraform test -no-color || { echo "tf-test: FAIL"; exit 1; }
echo "tf-test: PASS"
