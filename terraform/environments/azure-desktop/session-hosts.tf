# session-hosts.tf: the machines that would serve the desktops. NEVER APPLIED
# BY THE LAB: every host is a Windows virtual machine that bills by the hour.
#
# With session_host_count = 0, the default, this file declares nothing.
#
# What would still be missing for a host that works, and is not in this code:
#   - a way out of the subnet. A session host must reach Microsoft's desktop
#     service over the internet, and ../azure-network gives the subnet none.
#     A NAT gateway is the usual answer, and it bills too.
#   - the two Compute types and the network card type in the type policy of
#     ../azure (billed_resource_types), and Microsoft.Compute registered.
#   - a Windows licence that covers Azure Virtual Desktop for every person.

locals {
  session_hosts = [for i in range(var.session_host_count) : "${var.session_host_prefix}-${i}"]
}

data "azurerm_subnet" "hosts" {
  count = var.session_host_count > 0 ? 1 : 0

  name                 = var.subnet_name
  virtual_network_name = var.vnet_name
  resource_group_name  = data.azurerm_resource_group.lab.name
}

# The token a new host shows to be let into the pool. It is a secret, and
# Terraform keeps it in the state file, so it exists only while hosts do.
resource "azurerm_virtual_desktop_host_pool_registration_info" "hosts" {
  count = var.session_host_count > 0 ? 1 : 0

  hostpool_id     = azurerm_virtual_desktop_host_pool.lab.id
  expiration_date = var.registration_expires

  lifecycle {
    precondition {
      condition     = var.registration_expires != null
      error_message = "Session hosts need registration_expires: when the token that lets them join the pool stops working."
    }
  }
}

resource "azurerm_network_interface" "host" {
  count = var.session_host_count

  name                = "nic-${local.session_hosts[count.index]}"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  tags                = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = data.azurerm_subnet.hosts[0].id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_windows_virtual_machine" "host" {
  count = var.session_host_count

  name                = local.session_hosts[count.index]
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  size                = var.session_host_size
  tags                = var.tags

  network_interface_ids = [azurerm_network_interface.host[count.index].id]

  admin_username = var.session_host_admin_username
  admin_password = var.session_host_admin_password

  # Windows 11 multi-session comes with no Windows price of its own: each
  # person's licence covers it. This line says so. Without it Azure adds the
  # Windows price to every hour.
  license_type = "Windows_Client"

  # The machine's own identity. Joining Microsoft Entra ID uses it.
  identity {
    type = "SystemAssigned"
  }

  os_disk {
    name                 = "osdisk-${local.session_hosts[count.index]}"
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "MicrosoftWindowsDesktop"
    offer     = "windows-11"
    sku       = var.session_host_image_sku
    version   = "latest"
  }

  secure_boot_enabled = true
  vtpm_enabled        = true

  lifecycle {
    precondition {
      condition     = var.session_host_admin_password != null
      error_message = "Session hosts need session_host_admin_password. Pass it as the environment variable TF_VAR_session_host_admin_password, never in a file git tracks."
    }
  }
}

# Joins the host to the pool. Microsoft's own setup package does the work: it
# installs the desktop agent and hands it the token. The extension, its version
# and the setting names are the ones in Microsoft's template for session hosts
# (github.com/Azure/RDS-Templates, ARM-wvd-templates).
resource "azurerm_virtual_machine_extension" "pool_join" {
  count = var.session_host_count

  name                       = "join-pool"
  virtual_machine_id         = azurerm_windows_virtual_machine.host[count.index].id
  publisher                  = "Microsoft.Powershell"
  type                       = "DSC"
  type_handler_version       = "2.73"
  auto_upgrade_minor_version = true

  settings = jsonencode({
    modulesUrl            = var.agent_package_url
    configurationFunction = "Configuration.ps1\\AddSessionHost"
    properties = {
      hostPoolName             = azurerm_virtual_desktop_host_pool.lab.name
      aadJoin                  = true
      UseAgentDownloadEndpoint = true
    }
  })

  # The token goes here and nowhere else: Azure encrypts protected settings and
  # never shows them again.
  protected_settings = jsonencode({
    properties = {
      registrationInfoToken = azurerm_virtual_desktop_host_pool_registration_info.hosts[0].token
    }
  })
}

# Joins the host to Microsoft Entra ID, after the pool join, in the order
# Microsoft's template uses.
resource "azurerm_virtual_machine_extension" "entra_join" {
  count = var.session_host_count

  name                       = "join-entra"
  virtual_machine_id         = azurerm_windows_virtual_machine.host[count.index].id
  publisher                  = "Microsoft.Azure.ActiveDirectory"
  type                       = "AADLoginForWindows"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true

  depends_on = [azurerm_virtual_machine_extension.pool_join]
}
