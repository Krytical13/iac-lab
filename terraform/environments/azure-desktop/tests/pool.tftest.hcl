# tests/pool.tftest.hcl: what the virtual desktop layer is made of
#
# The azurerm provider is mocked, so this needs no Azure account and no sign-in,
# and it creates nothing. The IDs get a real shape because the provider checks
# them even when it is mocked.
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

  mock_resource "azurerm_virtual_desktop_host_pool" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.DesktopVirtualization/hostPools/hp-iac-lab"
    }
  }

  mock_resource "azurerm_virtual_desktop_application_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.DesktopVirtualization/applicationGroups/dag-iac-lab"
    }
  }

  mock_resource "azurerm_virtual_desktop_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.DesktopVirtualization/workspaces/ws-iac-lab"
    }
  }

  mock_resource "azurerm_network_interface" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.Network/networkInterfaces/nic-avd-lab-0"
    }
  }

  mock_resource "azurerm_windows_virtual_machine" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-iac-lab/providers/Microsoft.Compute/virtualMachines/avd-lab-0"
    }
  }

  mock_resource "azurerm_virtual_desktop_host_pool_registration_info" {
    defaults = {
      token = "mock-token-not-a-real-one"
    }
  }
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
}

run "pool_is_shared_and_spreads_people_out" {
  command = apply

  assert {
    condition     = azurerm_virtual_desktop_host_pool.lab.type == "Pooled"
    error_message = "The pool must be a pooled one: people share the hosts."
  }

  assert {
    condition     = azurerm_virtual_desktop_host_pool.lab.load_balancer_type == "BreadthFirst"
    error_message = "New sessions must go to the host with the fewest people."
  }

  assert {
    condition     = azurerm_virtual_desktop_host_pool.lab.maximum_sessions_allowed == 4
    error_message = "The session limit must come from var.max_sessions."
  }

  assert {
    condition     = azurerm_virtual_desktop_host_pool.lab.location == "eastus" && azurerm_virtual_desktop_host_pool.lab.resource_group_name == "rg-iac-lab"
    error_message = "The pool must go into the resource group it reads, in that group's region."
  }

  assert {
    condition     = azurerm_virtual_desktop_host_pool.lab.tags["managed_by"] == "terraform"
    error_message = "The pool must carry the managed_by tag, so nobody edits it by hand."
  }
}

run "desktop_group_belongs_to_the_pool_and_the_workspace_shows_it" {
  command = apply

  assert {
    condition     = azurerm_virtual_desktop_application_group.desktop.type == "Desktop"
    error_message = "The application group must publish the whole desktop."
  }

  assert {
    condition     = azurerm_virtual_desktop_application_group.desktop.host_pool_id == azurerm_virtual_desktop_host_pool.lab.id
    error_message = "The application group must point at this layer's pool."
  }

  assert {
    condition = (
      azurerm_virtual_desktop_workspace_application_group_association.desktop.workspace_id == azurerm_virtual_desktop_workspace.lab.id &&
      azurerm_virtual_desktop_workspace_application_group_association.desktop.application_group_id == azurerm_virtual_desktop_application_group.desktop.id
    )
    error_message = "The workspace must show this layer's desktop group."
  }
}

run "defaults_build_nothing_that_bills_and_let_nobody_in" {
  command = apply

  assert {
    condition     = length(azurerm_windows_virtual_machine.host) == 0 && length(azurerm_network_interface.host) == 0
    error_message = "With the defaults there must be no session host and no network card."
  }

  assert {
    condition     = length(azurerm_virtual_desktop_host_pool_registration_info.hosts) == 0
    error_message = "With no session hosts there must be no registration token: a token is a secret in the state file."
  }

  assert {
    condition     = length(azurerm_role_assignment.desktop_user) == 0
    error_message = "With the defaults nobody may be given the desktop."
  }

  assert {
    condition     = length(output.session_host_names) == 0
    error_message = "The output must list no session hosts."
  }
}

run "a_named_person_gets_the_desktop_and_nothing_wider" {
  command = apply

  variables {
    desktop_user_object_ids = ["11111111-1111-1111-1111-111111111111"]
  }

  assert {
    condition     = azurerm_role_assignment.desktop_user["11111111-1111-1111-1111-111111111111"].role_definition_name == "Desktop Virtualization User"
    error_message = "A person must get the role that opens the desktop, and no other."
  }

  assert {
    condition     = azurerm_role_assignment.desktop_user["11111111-1111-1111-1111-111111111111"].scope == azurerm_virtual_desktop_application_group.desktop.id
    error_message = "The role must be given on the desktop group only, not on the resource group or the subscription."
  }
}

# The checks on the machines name one value at a time (host[0].identity[0].type)
# and use no loop over the machines. A machine holds a password, and Terraform
# 1.16 crashes when a FAILING check has to print an object with a secret in it.
# Written this way, a failure prints its message.
run "two_session_hosts_when_asked_for" {
  command = apply

  variables {
    session_host_count          = 2
    session_host_admin_password = "Not-a-real-password-1"
    registration_expires        = "2027-01-31T12:00:00Z"
  }

  assert {
    condition     = join(",", azurerm_windows_virtual_machine.host[*].name) == "avd-lab-0,avd-lab-1"
    error_message = "The hosts must be named from the prefix and a number."
  }

  assert {
    condition = (
      azurerm_windows_virtual_machine.host[0].source_image_reference[0].publisher == "MicrosoftWindowsDesktop" &&
      azurerm_windows_virtual_machine.host[0].source_image_reference[0].offer == "windows-11" &&
      azurerm_windows_virtual_machine.host[0].source_image_reference[0].sku == "win11-24h2-avd" &&
      azurerm_windows_virtual_machine.host[1].source_image_reference[0].sku == "win11-24h2-avd"
    )
    error_message = "Every host must run the Windows 11 multi-session image."
  }

  assert {
    condition     = join(",", azurerm_windows_virtual_machine.host[*].license_type) == "Windows_Client,Windows_Client"
    error_message = "Every host must say it is licensed through the user's Windows licence, or Azure adds the Windows price per hour."
  }

  assert {
    condition     = azurerm_windows_virtual_machine.host[0].identity[0].type == "SystemAssigned" && azurerm_windows_virtual_machine.host[1].identity[0].type == "SystemAssigned"
    error_message = "Every host needs its own identity: joining Microsoft Entra ID uses it."
  }

  assert {
    condition     = alltrue([for n in azurerm_network_interface.host : n.ip_configuration[0].public_ip_address_id == null])
    error_message = "No host may have a public address: people reach the desktop through Microsoft's gateway."
  }

  assert {
    condition     = length(azurerm_virtual_desktop_host_pool_registration_info.hosts) == 1 && azurerm_virtual_desktop_host_pool_registration_info.hosts[0].expiration_date == "2027-01-31T12:00:00Z"
    error_message = "With session hosts there must be one registration token that ends when var.registration_expires says."
  }

  assert {
    condition = alltrue([
      for e in azurerm_virtual_machine_extension.pool_join :
      jsondecode(e.settings).properties.hostPoolName == "hp-iac-lab" && jsondecode(e.settings).properties.aadJoin == true
    ])
    error_message = "Every host must be told which pool to join, and to join Microsoft Entra ID."
  }

  assert {
    condition = alltrue([
      for e in azurerm_virtual_machine_extension.pool_join :
      !strcontains(e.settings, "mock-token-not-a-real-one") && jsondecode(nonsensitive(e.protected_settings)).properties.registrationInfoToken == "mock-token-not-a-real-one"
    ])
    error_message = "The token must travel in the protected settings only, never in the readable ones."
  }

  assert {
    condition     = join(",", output.session_host_names) == "avd-lab-0,avd-lab-1"
    error_message = "The output must list the session hosts."
  }
}
