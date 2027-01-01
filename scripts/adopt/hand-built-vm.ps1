<#
.SYNOPSIS
  Builds the "server nobody wrote down" for the Adopt guide: one VM made with
  plain Hyper-V commands, outside Terraform.

.DESCRIPTION
  It stands in for a machine a colleague clicked together in Hyper-V Manager
  some years ago. So it does things the lab's own VMs do not: its files live
  in a folder of their own, its memory is dynamic, its network adapter has the
  default name, and it carries a note. Terraform knows nothing about it. That
  is the point: the guide takes it over without rebuilding it.

  Run on the Hyper-V host, as Administrator, after the seed ISO is on the host:

    powershell -ExecutionPolicy Bypass -File .\hand-built-vm.ps1 -ImageRoot 'C:\HyperV'

.PARAMETER ImageRoot
  The folder you gave setup-winrm.ps1. The golden image is read from
  <ImageRoot>\Images and the seed from <ImageRoot>\Images\seeds.

.PARAMETER Name
  Name of the VM.

.PARAMETER Switch
  The virtual switch the lab VMs use.

.PARAMETER Remove
  Remove the VM and its folder again, at the end of the guide. It only removes
  a VM whose files are under <ImageRoot>\Old, so a wrong -Name cannot reach one
  of the lab's own VMs.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ImageRoot,
    [string]$Name = 'intranet-01',
    [string]$Switch = 'Lab-External',
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'

if ($Remove) {
    $old = Join-Path $ImageRoot 'Old'
    $vm = Get-VM -Name $Name -ErrorAction SilentlyContinue
    if (-not $vm) { "$Name does not exist. Nothing to remove."; return }
    if (-not $vm.Path.StartsWith($old, [StringComparison]::OrdinalIgnoreCase)) {
        throw "$Name keeps its files in $($vm.Path), not under $old. This script only removes the VM it built."
    }
    if ($vm.State -ne 'Off') { Stop-VM -Name $Name -TurnOff -Force }
    Remove-VM -Name $Name -Force
    Remove-Item -Path (Join-Path $old $Name) -Recurse -Force
    "$Name and its folder are removed."
    return
}

if (Get-VM -Name $Name -ErrorAction SilentlyContinue) { throw "A VM named $Name exists already. This script only builds it once." }
$image = Join-Path $ImageRoot 'Images\ubuntu-24.04-cloudimg-amd64.vhdx'
$seed = Join-Path $ImageRoot "Images\seeds\$Name-seed.iso"
foreach ($f in $image, $seed) { if (-not (Test-Path $f)) { throw "Missing on the host: $f" } }

# A folder of its own, not where the lab keeps its disks and VMs.
$dir = Join-Path $ImageRoot "Old\$Name"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$disk = Join-Path $dir "$Name.vhdx"
Copy-Item -Path $image -Destination $disk

New-VM -Name $Name -Generation 2 -MemoryStartupBytes 1GB -VHDPath $disk -SwitchName $Switch -Path $dir | Out-Null
Set-VMMemory -VMName $Name -DynamicMemoryEnabled $true -MinimumBytes 512MB -StartupBytes 1GB -MaximumBytes 2GB
Set-VM -Name $Name -ProcessorCount 2 -CheckpointType Disabled -AutomaticStartAction Start -AutomaticStopAction ShutDown `
    -Notes 'Intranet web server. Built by hand. Ask before you change anything.'
Set-VMFirmware -VMName $Name -EnableSecureBoot Off
Add-VMDvdDrive -VMName $Name -Path $seed
Start-VM -Name $Name

# First boot installs the Hyper-V guest tools, and only then can the host read
# the address. That takes a few minutes.
$deadline = (Get-Date).AddMinutes(12)
do {
    Start-Sleep -Seconds 10
    $ip = (Get-VMNetworkAdapter -VMName $Name).IPAddresses | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1
} until ($ip -or (Get-Date) -gt $deadline)
if (-not $ip) { throw "$Name is running but has reported no address after 12 minutes." }
"$Name is up at $ip"
