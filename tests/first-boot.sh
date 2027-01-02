#!/usr/bin/env bash
# Checks the first-boot file of the Azure machine with cloud-init's own schema
# check: the keys exist and their values have the right type. Needs no Azure
# account and no machine. It does not run the file.
set -u
cd "$(dirname "$0")/.."
f=terraform/environments/azure-vm/first-boot.yml
if ! command -v cloud-init >/dev/null; then
  echo "first-boot: SKIP (cloud-init is not installed here; the pipeline runs this check)"
  exit 0
fi
[ "$(head -n1 "$f")" = "#cloud-config" ] || { echo "first-boot: FAIL ($f must start with the line #cloud-config)"; exit 1; }
out=$(cloud-init schema --config-file "$f" 2>&1)
if echo "$out" | grep -q "^Valid schema"; then
  echo "first-boot: PASS (cloud-init $(cloud-init --version 2>&1 | awk '{print $2}') accepts $f)"
else
  echo "$out" | tail -n 12
  echo "first-boot: FAIL"
  exit 1
fi
