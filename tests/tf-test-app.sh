#!/usr/bin/env bash
# Unit tests for the App guide's servers (terraform/environments/hyperv/app-servers.tf).
# That file is optional: you get it by copying app-servers.tf.example. If it is
# not there, this script switches the example on for the length of the test and
# removes the copy again. Every provider is mocked in the test files, so this
# needs no Hyper-V host, no credentials and no state, and it creates nothing.
#   1. terraform test -test-directory=tests-app   the app servers' own tests
#   2. terraform test                             the three fixed VMs' tests still pass
#                                                 with the file switched on
set -u
cd "$(dirname "$0")/../terraform/environments/hyperv" || exit 1
log=$(mktemp); made=0
cleanup() { rm -f "$log"; [ "$made" -eq 0 ] || rm -f app-servers.tf; }
trap cleanup EXIT
if [ ! -f app-servers.tf ]; then
  cp app-servers.tf.example app-servers.tf; made=1
  echo "(app-servers.tf was not there: switched on for this test only)"
fi
# init also installs the module copies that the test files load directly.
terraform init -backend=false -input=false -no-color >"$log" 2>&1 || { tail -n 8 "$log"; echo "tf-test-app: init FAIL"; exit 1; }
terraform test -no-color -test-directory=tests-app || { echo "tf-test-app: FAIL"; exit 1; }
terraform test -no-color >"$log" 2>&1 || { tail -n 12 "$log"; echo "tf-test-app: the tests in tests/ FAIL with app-servers.tf switched on"; exit 1; }
echo "tests/ with app-servers.tf switched on: $(tail -n 1 "$log")"
echo "tf-test-app: PASS"
