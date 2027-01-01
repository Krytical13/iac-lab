#!/usr/bin/env bash
# Wrapper: checks the Azure PowerShell files against the real Az modules.
# Needs pwsh and the modules (see tests/az-commands.ps1). No sign-in, no Azure.
cd "$(dirname "$0")/.." && exec pwsh -NoProfile -NonInteractive -File tests/az-commands.ps1
