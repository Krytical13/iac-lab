# tests/inputs.tftest.hcl: the input rules refuse bad values before a plan is made
#
# expect_failures turns a refusal into a pass: the run fails only if the bad
# value gets through.
# The IDs get a real shape because the provider checks them even when it is
# mocked: a made-up string would fail the run for the wrong reason.
mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab"
      location = "eastus"
    }
  }

  mock_data "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.Network/virtualNetworks/vnet-iac-lab/subnets/snet-app"
    }
  }

  mock_resource "azurerm_network_interface" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.Network/networkInterfaces/nic-vm-iac-lab-01"
    }
  }
}

variables {
  subscription_id      = "00000000-0000-0000-0000-000000000000"
  admin_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKCqCfjhopl4a+mmvzwHNaNQ/WcqgVTQUEWfZ736mEyW throwaway-test-key"
}

run "rejects_a_subscription_name" {
  command = plan

  variables {
    subscription_id = "Pay-As-You-Go"
  }

  expect_failures = [var.subscription_id]
}

run "rejects_a_big_machine" {
  command = plan

  variables {
    vm_size = "Standard_D64s_v5"
  }

  expect_failures = [var.vm_size]
}

run "rejects_a_burstable_size_with_many_cpus" {
  command = plan

  variables {
    vm_size = "Standard_B32as_v2"
  }

  expect_failures = [var.vm_size]
}

run "accepts_the_other_small_sizes" {
  command = plan

  variables {
    vm_size = "Standard_B1s"
  }
}

run "rejects_a_private_key" {
  command = plan

  variables {
    admin_ssh_public_key = "-----BEGIN OPENSSH PRIVATE KEY-----"
  }

  expect_failures = [var.admin_ssh_public_key]
}

run "rejects_root_as_admin" {
  command = plan

  variables {
    admin_username = "root"
  }

  expect_failures = [var.admin_username]
}

run "rejects_a_name_azure_would_refuse" {
  command = plan

  variables {
    vm_name = "VM_Lab_01"
  }

  expect_failures = [var.vm_name]
}
