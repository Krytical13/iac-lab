# main.tf: provider configuration for the virtual desktop layer of the Azure lab
#
# A fifth root module with its own state. It reads the resource group from
# ../azure and declares an Azure Virtual Desktop pool inside it:
#
#   pool.tf           the host pool, the desktop application group, the workspace
#   access.tf         who may open the desktop (nobody, unless you name someone)
#   session-hosts.tf  the Windows machines that would serve the desktops
#
# The three objects in pool.tf are service objects. Microsoft's cost page for
# Azure Virtual Desktop lists no charge for them. The session hosts are virtual
# machines and bill by the hour, so they sit behind session_host_count, which
# is 0. README.md in this folder says what was checked and what was not.
terraform {
  required_version = ">= 1.7.0" # the tests use mock_provider

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}

  subscription_id = var.subscription_id

  # Same choice as in the other layers: the provider registers nothing by
  # itself. This layer needs one resource provider, registered once by hand:
  #   az provider register --namespace Microsoft.DesktopVirtualization --wait
  resource_provider_registrations = "none"
}

# The resource group belongs to the guardrails layer. This layer only reads it.
data "azurerm_resource_group" "lab" {
  name = var.resource_group_name
}
