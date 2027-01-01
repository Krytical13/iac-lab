# main.tf: provider configuration for the virtual machine layer of the Azure lab
#
# A fourth root module with its own state. It reads the resource group from
# ../azure and the app subnet from ../azure-network, and declares one small
# Linux machine inside them.
#
# THE LAB HAS NEVER APPLIED THIS LAYER. A virtual machine and its disk bill by
# the hour, and the type policy of ../azure refuses both on purpose. The code is
# checked as far as free checks go: the tests in tests/, a plan, and the probe
# in probes/. README.md in this folder lists what that leaves unproven.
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
  # itself. A real apply of this layer needs Microsoft.Compute registered:
  #   az provider register --namespace Microsoft.Compute --wait
  resource_provider_registrations = "none"
}

# Both belong to other layers. This layer only reads them.
data "azurerm_resource_group" "lab" {
  name = var.resource_group_name
}

data "azurerm_subnet" "app" {
  name                 = var.subnet_name
  virtual_network_name = var.vnet_name
  resource_group_name  = data.azurerm_resource_group.lab.name
}
