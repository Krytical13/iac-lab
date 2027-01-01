# pool.ps1: the same pool as ../pool.tf, made with Azure PowerShell.
#
# It is here to be read next to the Terraform code: the same three objects, the
# same settings, as commands that run once from top to bottom. Run it OR apply
# the Terraform code, never both: the second one fails on names that exist.
#
#   Needs:   the Az.DesktopVirtualization module, and a session signed in with
#            Connect-AzAccount
#   Creates: a host pool, a desktop application group and a workspace.
#            No machine. Microsoft's cost page lists no charge for the three.
#
# tests/az-commands.sh checks every command, parameter name and fixed value in
# this file against the real module. It does not run the file.
[CmdletBinding()]
param(
    [string] $ResourceGroupName = 'rg-iac-lab',
    [string] $Location = 'eastus',
    [string] $HostPoolName = 'hp-iac-lab',
    [string] $ApplicationGroupName = 'dag-iac-lab',
    [string] $WorkspaceName = 'ws-iac-lab',
    [int]    $MaxSessions = 4
)

$ErrorActionPreference = 'Stop'
$tags = @{ project = 'iac-lab'; managed_by = 'powershell' }

# 1. The host pool (pool.tf: azurerm_virtual_desktop_host_pool.lab)
$pool = New-AzWvdHostPool -Name $HostPoolName -ResourceGroupName $ResourceGroupName -Location $Location `
    -HostPoolType Pooled -LoadBalancerType BreadthFirst -PreferredAppGroupType Desktop `
    -MaxSessionLimit $MaxSessions -CustomRdpProperty 'targetisaadjoined:i:1;enablerdsaadauth:i:1;' `
    -FriendlyName 'IaC lab pool' -Tag $tags

# 2. The desktop application group (azurerm_virtual_desktop_application_group.desktop)
$group = New-AzWvdApplicationGroup -Name $ApplicationGroupName -ResourceGroupName $ResourceGroupName -Location $Location `
    -ApplicationGroupType Desktop -HostPoolArmPath $pool.Id -FriendlyName 'IaC lab desktop' -Tag $tags

# 3. The workspace (azurerm_virtual_desktop_workspace.lab)
$null = New-AzWvdWorkspace -Name $WorkspaceName -ResourceGroupName $ResourceGroupName -Location $Location `
    -FriendlyName 'IaC lab' -Tag $tags

# 4. Put the group into the workspace
#    (azurerm_virtual_desktop_workspace_application_group_association.desktop)
Register-AzWvdApplicationGroup -ResourceGroupName $ResourceGroupName -WorkspaceName $WorkspaceName `
    -ApplicationGroupPath $group.Id

'Made: {0}, {1}, {2}' -f $HostPoolName, $ApplicationGroupName, $WorkspaceName
