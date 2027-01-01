# tests/adopt-ps.ps1: parse the Adopt guide's two PowerShell files (nothing is
# run) and check what the guide promises about them. tests/adopt-static.sh calls it.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$script:rc = 0
function Check([bool]$ok, [string]$msg) { if ($ok) { "ok   $msg" } else { "FAIL $msg"; $script:rc = 1 } }
# Returns the syntax tree only. A function returns everything it writes, so the
# "parses" line is written by the caller.
function Parse([string]$file) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $file), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { return $null }
    $ast
}
function Commands($ast) {
    $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) |
        ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique
}

# vm-report.ps1 promises to be read-only: every command that touches Hyper-V is a Get-.
$report = Parse 'scripts/adopt/vm-report.ps1'
$build = Parse 'scripts/adopt/hand-built-vm.ps1'
Check ($null -ne $report) 'scripts/adopt/vm-report.ps1 parses'
Check ($null -ne $build) 'scripts/adopt/hand-built-vm.ps1 parses'
if ($script:rc) { exit 1 }
$changing = Commands $report | Where-Object { $_ -match '-' -and $_ -notmatch '^(Get|ForEach|Where|Select|Sort)-' }
Check (-not $changing) "vm-report.ps1 only reads (commands that are not Get-: $($changing -join ', '))"
# Windows PowerShell 5.1 (what a Hyper-V host runs) does not walk [ordered]@{...} directly.
Check ($report.Extent.Text -notmatch '\}\s*\.GetEnumerator\(\)') 'vm-report.ps1 keeps its ordered table in a variable (Windows PowerShell 5.1)'

$text = $build.Extent.Text
$params = $build.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }
Check ($params -contains 'ImageRoot') 'hand-built-vm.ps1 has -ImageRoot'
Check ($params -contains 'Remove') 'hand-built-vm.ps1 has -Remove'
Check ($text -match 'exists already') 'it refuses to build a VM that exists'
Check ($text -match "Join-Path \`$ImageRoot 'Old'") 'it keeps the VM under <ImageRoot>\Old'
# The removal must check where the VM lives BEFORE it stops or removes anything.
$guard = $text.IndexOf('only removes the VM it built')
$stop = $text.IndexOf('Stop-VM')
$remove = $text.IndexOf('Remove-VM')
Check ($guard -gt 0 -and $guard -lt $stop -and $guard -lt $remove) '-Remove checks the folder before it stops or removes the VM'
exit $script:rc
