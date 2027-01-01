# vm.tf: one small Linux machine in the app subnet. Never applied by the lab.
#
#   1. a network card with a private address only
#   2. the machine: Ubuntu 24.04, sign-in by SSH key, the cheapest disk
#
# What each line would cost is in README.md. Nothing here can reach the
# internet: the subnet has no way out (../azure-network turns Azure's default
# one off), and a way out, a NAT gateway, is one more thing that bills.

resource "azurerm_network_interface" "vm" {
  name                = "nic-${var.vm_name}"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  tags                = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = data.azurerm_subnet.app.id
    private_ip_address_allocation = "Dynamic"
    # No public_ip_address_id: the machine is reached from inside the network.
  }
}

resource "azurerm_linux_virtual_machine" "vm" {
  name                = var.vm_name
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  size                = var.vm_size
  tags                = var.tags

  network_interface_ids = [azurerm_network_interface.vm.id]

  # Sign-in: the key, and nothing else. Azure creates the user and installs the
  # key on first boot. Both lines are the provider's defaults today. They are
  # written out because the layer depends on them, and a default can change.
  admin_username                  = var.admin_username
  disable_password_authentication = true

  admin_ssh_key {
    username   = var.admin_username
    public_key = trimspace(var.admin_ssh_public_key)
  }

  os_disk {
    name                 = "osdisk-${var.vm_name}"
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS" # standard HDD, the cheapest kind
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = var.image_version
  }

  # Azure's name for this pair is Trusted Launch. The portal turns it on by
  # itself for an image like this one; the API does not, so it is written here.
  secure_boot_enabled = true
  vtpm_enabled        = true

  # What cloud-init runs on first boot, and only then. Terraform sees a change
  # to this file as a reason to replace the machine.
  custom_data = base64encode(file("${path.module}/first-boot.yml"))
}
