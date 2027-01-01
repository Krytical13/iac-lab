# tests/inputs.tftest.hcl: the input rules refuse bad values before a plan is made
#
# expect_failures turns a refusal into a pass: the run fails only if the bad
# value gets through.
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
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
}

run "rejects_a_subscription_name" {
  command = plan

  variables {
    subscription_id = "Pay-As-You-Go"
  }

  expect_failures = [var.subscription_id]
}

run "rejects_three_session_hosts" {
  command = plan

  variables {
    session_host_count = 3
  }

  expect_failures = [var.session_host_count]
}

run "rejects_a_big_session_host" {
  command = plan

  variables {
    session_host_size = "Standard_D32as_v5"
  }

  expect_failures = [var.session_host_size]
}

run "rejects_a_single_user_image" {
  command = plan

  variables {
    session_host_image_sku = "win11-24h2-pro"
  }

  expect_failures = [var.session_host_image_sku]
}

run "rejects_a_user_name_where_an_object_id_belongs" {
  command = plan

  variables {
    desktop_user_object_ids = ["someone@example.com"]
  }

  expect_failures = [var.desktop_user_object_ids]
}

run "rejects_a_setup_package_from_somewhere_else" {
  command = plan

  variables {
    agent_package_url = "https://example.com/Configuration_1.0.zip"
  }

  expect_failures = [var.agent_package_url]
}

run "rejects_a_date_that_is_not_a_timestamp" {
  command = plan

  variables {
    registration_expires = "next friday"
  }

  expect_failures = [var.registration_expires]
}

# Hosts without the two values they need must stop at the plan, with a message
# that says which value is missing.
run "session_hosts_need_a_password" {
  command = plan

  variables {
    session_host_count   = 1
    registration_expires = "2027-01-31T12:00:00Z"
  }

  expect_failures = [azurerm_windows_virtual_machine.host]
}

run "session_hosts_need_an_end_date_for_the_token" {
  command = plan

  variables {
    session_host_count          = 1
    session_host_admin_password = "Not-a-real-password-1"
  }

  expect_failures = [azurerm_virtual_desktop_host_pool_registration_info.hosts]
}
