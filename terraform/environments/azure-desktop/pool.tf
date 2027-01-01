# pool.tf: an Azure Virtual Desktop pool with nothing in it yet.
#
#   1. the host pool: the set of machines that serve desktops, and how people
#      are spread over them
#   2. the desktop application group: what the pool offers (the whole desktop)
#   3. the workspace: what a person sees in the Windows App, with the group in it
#
# None of the three is a machine. Microsoft's cost page for Azure Virtual
# Desktop lists charges for session hosts, storage, network traffic and user
# licences, and none for these objects.

resource "azurerm_virtual_desktop_host_pool" "lab" {
  name                = var.host_pool_name
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  friendly_name       = "IaC lab pool"
  tags                = var.tags

  type                     = "Pooled"       # people share the hosts; "Personal" gives each person a host of their own
  load_balancer_type       = "BreadthFirst" # a new session goes to the host with the fewest people
  maximum_sessions_allowed = var.max_sessions
  preferred_app_group_type = "Desktop"

  # The session hosts join Microsoft Entra ID, not a Windows domain. These two
  # settings tell the client so, and let it sign the person in with the Entra
  # account they already used.
  custom_rdp_properties = "targetisaadjoined:i:1;enablerdsaadauth:i:1;"

  start_vm_on_connect  = false
  validate_environment = false
}

resource "azurerm_virtual_desktop_application_group" "desktop" {
  name                = var.application_group_name
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  friendly_name       = "IaC lab desktop"
  tags                = var.tags

  type                         = "Desktop"
  host_pool_id                 = azurerm_virtual_desktop_host_pool.lab.id
  default_desktop_display_name = "Lab desktop"
}

resource "azurerm_virtual_desktop_workspace" "lab" {
  name                = var.workspace_name
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_resource_group.lab.location
  friendly_name       = "IaC lab"
  tags                = var.tags
}

# A workspace shows nothing until a group is put into it.
resource "azurerm_virtual_desktop_workspace_application_group_association" "desktop" {
  workspace_id         = azurerm_virtual_desktop_workspace.lab.id
  application_group_id = azurerm_virtual_desktop_application_group.desktop.id
}
