<#
.SYNOPSIS
  Prints what Hyper-V knows about one VM: the settings a Terraform resource
  block has to state. Read-only.

.DESCRIPTION
  Run on the Hyper-V host, as Administrator:

    powershell -ExecutionPolicy Bypass -File .\vm-report.ps1 -Name intranet-01

  The output is the platform half of the write-up of a server that was built by
  hand. scripts/adopt/server-report.sh prints the other half, from inside it.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Name)
$ErrorActionPreference = 'Stop'
$vm = Get-VM -Name $Name
$mb = { param($b) '{0} MB' -f [int]($b / 1MB) }

'## machine'
# Windows PowerShell 5.1 wants an ordered table in a variable before it is walked.
$machine = [ordered]@{
    name           = $vm.Name
    generation     = $vm.Generation
    state          = $vm.State
    processors     = $vm.ProcessorCount
    dynamic_memory = $vm.DynamicMemoryEnabled
    memory_startup = & $mb $vm.MemoryStartup
    memory_minimum = & $mb $vm.MemoryMinimum
    memory_maximum = & $mb $vm.MemoryMaximum
    checkpoints    = $vm.CheckpointType
    on_host_start  = $vm.AutomaticStartAction
    on_host_stop   = $vm.AutomaticStopAction
    config_path    = $vm.Path
    notes          = $vm.Notes
}
$machine.GetEnumerator() | ForEach-Object { '{0,-15} {1}' -f $_.Key, $_.Value }

''
'## firmware'
$fw = Get-VMFirmware -VMName $Name
'secure_boot     {0}' -f $fw.SecureBoot
'boot_order      {0}' -f (($fw.BootOrder | ForEach-Object { $_.BootType }) -join ', ')

''
'## disks'
Get-VMHardDiskDrive -VMName $Name | ForEach-Object { '{0} {1}:{2}  {3}' -f $_.ControllerType, $_.ControllerNumber, $_.ControllerLocation, $_.Path }

''
'## dvd drives'
Get-VMDvdDrive -VMName $Name | ForEach-Object { '{0}:{1}  {2}' -f $_.ControllerNumber, $_.ControllerLocation, $_.Path }

''
'## network adapters'
Get-VMNetworkAdapter -VMName $Name | ForEach-Object {
    '{0,-18} switch {1}  addresses {2}' -f $_.Name, $_.SwitchName, (($_.IPAddresses | Where-Object { $_ -match '^\d+\.' }) -join ', ')
}

''
'## checkpoints'
$cp = @(Get-VMSnapshot -VMName $Name)
if ($cp.Count) { $cp | ForEach-Object { '{0}  {1}' -f $_.CreationTime.ToString('yyyy-MM-dd'), $_.Name } } else { 'none' }
