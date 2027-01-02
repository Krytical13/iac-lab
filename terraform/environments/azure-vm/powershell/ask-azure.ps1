# ask-azure.ps1: three questions a plan cannot answer, asked of Azure itself.
# Read-only: it creates nothing and costs nothing.
#
# `terraform plan` accepts any image name and any size. Azure refuses them only
# at apply time. These lookups ask before that:
#
#   1. Does the image exist in this region?
#   2. Is the size sold in this region, and may this subscription buy it?
#   3. Is there quota left for its CPU family?
#
#   Needs: the Az.Compute module, and a session signed in with Connect-AzAccount
[CmdletBinding()]
param(
    [string] $Location = 'eastus',
    [string] $Size = 'Standard_B2ats_v2',
    [string] $Publisher = 'Canonical',
    [string] $Offer = 'ubuntu-24_04-lts',
    [string] $Sku = 'server'
)

$ErrorActionPreference = 'Stop'

'--- 1. the newest three versions of the image'
Get-AzVMImage -Location $Location -PublisherName $Publisher -Offer $Offer -Skus $Sku |
    Sort-Object Version -Descending | Select-Object -First 3 | Format-Table Version, Skus, Offer, Location

'--- 2. the size: an empty Restrictions column means this subscription may buy it'
Get-AzComputeResourceSku -Location $Location |
    Where-Object { $_.ResourceType -eq 'virtualMachines' -and $_.Name -eq $Size } |
    Format-Table Name, Family, @{ n = 'Restrictions'; e = { ($_.Restrictions | ForEach-Object ReasonCode) -join ',' } }

'--- 3. quota: the regional total, and every family with cores in use or a small limit'
Get-AzVMUsage -Location $Location |
    Where-Object { $_.Name.Value -eq 'cores' -or $_.CurrentValue -gt 0 } |
    Format-Table @{ n = 'Name'; e = { $_.Name.LocalizedValue } }, CurrentValue, Limit
