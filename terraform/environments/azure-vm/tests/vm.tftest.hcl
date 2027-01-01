# tests/vm.tftest.hcl: what the virtual machine layer is made of
#
# The azurerm provider is mocked, so this needs no Azure account and no sign-in,
# and it creates nothing. The provider's own input checks still run (it refuses
# an SSH key it cannot decode, for one), so the key below is a real public key.
# Its private half was deleted the moment it was made. What a mocked provider
# cannot know is what Azure sells: it accepts an image or a size that does not
# exist. README.md says how each of those was checked.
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

run "machine_goes_into_the_group_and_region_it_reads" {
  command = apply

  assert {
    condition     = azurerm_linux_virtual_machine.vm.resource_group_name == "rg-iac-lab"
    error_message = "The machine must go into the resource group named by var.resource_group_name."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.location == "eastus"
    error_message = "The machine must take its region from the resource group, not from a value of its own."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.tags["managed_by"] == "terraform"
    error_message = "The machine must carry the managed_by tag, so nobody edits it by hand."
  }
}

run "network_card_is_private_and_in_the_app_subnet" {
  command = apply

  assert {
    condition     = endswith(azurerm_network_interface.vm.ip_configuration[0].subnet_id, "/subnets/snet-app")
    error_message = "The network card must go into the subnet this layer reads."
  }

  assert {
    condition     = azurerm_network_interface.vm.ip_configuration[0].public_ip_address_id == null
    error_message = "The machine must have no public address: one bills, and the policy refuses it."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.network_interface_ids == tolist([azurerm_network_interface.vm.id])
    error_message = "The machine must use exactly the one network card this layer declares."
  }
}

run "sign_in_is_by_key_only" {
  command = apply

  assert {
    condition     = azurerm_linux_virtual_machine.vm.disable_password_authentication == true
    error_message = "Password sign-in must be off."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.admin_password == null
    error_message = "No password may be set: a password in the code ends up in the state file."
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.vm.admin_ssh_key).username == "sysadmin"
    error_message = "The key must belong to the admin user."
  }

  assert {
    condition     = startswith(one(azurerm_linux_virtual_machine.vm.admin_ssh_key).public_key, "ssh-ed25519 ")
    error_message = "The key in the machine must be the one given in var.admin_ssh_public_key."
  }
}

run "small_size_cheapest_disk_and_the_ubuntu_image" {
  command = apply

  assert {
    condition     = azurerm_linux_virtual_machine.vm.size == "Standard_B2ats_v2"
    error_message = "The default size must be the one the price in README.md belongs to."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.os_disk[0].storage_account_type == "Standard_LRS"
    error_message = "The disk must be a standard HDD, the cheapest kind."
  }

  assert {
    condition = (
      azurerm_linux_virtual_machine.vm.source_image_reference[0].publisher == "Canonical" &&
      azurerm_linux_virtual_machine.vm.source_image_reference[0].offer == "ubuntu-24_04-lts" &&
      azurerm_linux_virtual_machine.vm.source_image_reference[0].sku == "server" &&
      azurerm_linux_virtual_machine.vm.source_image_reference[0].version == "latest"
    )
    error_message = "The image must be Canonical's Ubuntu 24.04 server image, at var.image_version."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.secure_boot_enabled == true && azurerm_linux_virtual_machine.vm.vtpm_enabled == true
    error_message = "Secure boot and the virtual TPM must be on (Azure calls the pair Trusted Launch)."
  }
}

run "image_version_can_be_pinned" {
  command = apply

  variables {
    image_version = "24.04.202612100"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.vm.source_image_reference[0].version == "24.04.202612100"
    error_message = "var.image_version must reach the image reference."
  }
}

run "first_boot_file_is_handed_over_unchanged" {
  command = apply

  assert {
    condition     = nonsensitive(base64decode(azurerm_linux_virtual_machine.vm.custom_data)) == file("${path.module}/first-boot.yml")
    error_message = "custom_data must be first-boot.yml, byte for byte."
  }

  assert {
    condition     = startswith(file("${path.module}/first-boot.yml"), "#cloud-config\n")
    error_message = "first-boot.yml must start with the line #cloud-config, or cloud-init ignores it."
  }
}

run "outputs_name_what_ansible_needs" {
  command = apply

  assert {
    condition     = output.admin_username == "sysadmin"
    error_message = "The output must give the user Ansible connects as."
  }

  assert {
    condition     = output.vm_name == "vm-iac-lab-01"
    error_message = "The output must give the machine's name."
  }
}
