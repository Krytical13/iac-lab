# read-back.ps1: ask Azure what the pool looks like now. Read-only.
#
# Works the same whether Terraform or pool.ps1 made the pool. Use it to compare
# what Azure holds with what the code says.
#
#   Needs: the Az.DesktopVirtualization module, and a session signed in with
#          Connect-AzAccount
[CmdletBinding()]
param(
    [string] $ResourceGroupName = 'rg-iac-lab',
    [string] $HostPoolName = 'hp-iac-lab',
    [string] $ApplicationGroupName = 'dag-iac-lab',
    [string] $WorkspaceName = 'ws-iac-lab'
)

$ErrorActionPreference = 'Stop'

Get-AzWvdHostPool -Name $HostPoolName -ResourceGroupName $ResourceGroupName |
    Format-List Name, Location, HostPoolType, LoadBalancerType, MaxSessionLimit, PreferredAppGroupType, CustomRdpProperty

Get-AzWvdApplicationGroup -Name $ApplicationGroupName -ResourceGroupName $ResourceGroupName |
    Format-List Name, ApplicationGroupType, HostPoolArmPath, WorkspaceArmPath

Get-AzWvdWorkspace -Name $WorkspaceName -ResourceGroupName $ResourceGroupName |
    Format-List Name, Location, ApplicationGroupReference

# An empty pool prints nothing here.
Get-AzWvdSessionHost -HostPoolName $HostPoolName -ResourceGroupName $ResourceGroupName |
    Format-Table Name, Status, AllowNewSession, Session
