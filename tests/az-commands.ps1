# Checks the Azure PowerShell files of the Azure layers against the real Az
# modules, without signing in and without running them:
#   1. every Az command in the files exists in an installed module
#   2. every parameter name given to it is a parameter of that command
#   3. where the module lists the values a parameter takes, a literal value in
#      the file is one of them
# What it cannot tell: whether Azure accepts the request. That needs a sign-in.
#
# Needs the modules Az.DesktopVirtualization, Az.Compute and Az.Resources.
# Set AZ_MODULE_PATH to a folder that holds them if they are not installed:
#   Save-Module Az.DesktopVirtualization,Az.Compute,Az.Resources -Path <folder>
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:AZ_MODULE_PATH) { $env:PSModulePath = $env:AZ_MODULE_PATH + [IO.Path]::PathSeparator + $env:PSModulePath }

$root = Split-Path -Parent $PSScriptRoot
$files = Get-ChildItem -Path (Join-Path $root 'terraform/environments') -Recurse -Filter *.ps1 |
    Where-Object { $_.FullName -match '[\\/]azure[^\\/]*[\\/]powershell[\\/]' }
if (-not $files) { 'az-commands: FAIL (no PowerShell files found under terraform/environments/azure*/powershell)'; exit 1 }

$needed = 'Az.DesktopVirtualization', 'Az.Compute', 'Az.Resources'
$missing = $needed | Where-Object { -not (Get-Module -ListAvailable -Name $_) }
if ($missing) {
    "az-commands: FAIL (module not found: $($missing -join ', ')). Install them, or set AZ_MODULE_PATH."
    exit 1
}
Import-Module $needed

$common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
$problems = @()
$checked = 0
foreach ($file in $files) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    $rel = $file.FullName.Substring($root.Length + 1)
    foreach ($e in $errors) { $problems += "${rel}: $($e.Message)" }
    $commands = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $commands) {
        $name = $c.GetCommandName()
        if ($name -notmatch '^[A-Za-z]+-Az[A-Za-z]+$') { continue }
        $checked++
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if (-not $cmd) { $problems += "${rel}: no command named $name in the installed modules"; continue }
        $elements = $c.CommandElements
        for ($i = 1; $i -lt $elements.Count; $i++) {
            $el = $elements[$i]
            if ($el -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
            $pname = $el.ParameterName
            if ($common -contains $pname) { continue }
            if (-not $cmd.Parameters.ContainsKey($pname)) {
                $problems += "${rel}: $name has no parameter -$pname"
                continue
            }
            # A literal value right after the parameter, and a list of values in the module?
            $next = if ($i + 1 -lt $elements.Count) { $elements[$i + 1] } else { $null }
            if ($next -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $completer = $cmd.Parameters[$pname].Attributes | Where-Object { $_.GetType().Name -eq 'PSArgumentCompleterAttribute' } | Select-Object -First 1
                $allowed = @()
                if ($completer -and "$($completer.ScriptBlock)" -match '\$values\s*=\s*(.+)') {
                    $allowed = [regex]::Matches($Matches[1], "'([^']+)'") | ForEach-Object { $_.Groups[1].Value }
                }
                $set = $cmd.Parameters[$pname].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } | Select-Object -First 1
                if ($set) { $allowed = $set.ValidValues }
                if ($allowed -and ($allowed -notcontains $next.Value)) {
                    $problems += "${rel}: $name -$pname '$($next.Value)' is not one of: $($allowed -join ', ')"
                }
            }
        }
    }
}

if ($problems) {
    $problems | ForEach-Object { "  $_" }
    "az-commands: FAIL ($($problems.Count) problems)"
    exit 1
}
$versions = ($needed | ForEach-Object { "$_ $((Get-Module $_).Version)" }) -join ', '
"az-commands: PASS ($checked Az commands in $($files.Count) files; $versions)"
