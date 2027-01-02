# access.tf: who may open the desktop.
#
# Nobody, by default. Each object ID in var.desktop_user_object_ids gets one
# role, on the desktop group and nowhere wider. The IDs point at people or
# groups that already exist: this layer creates nothing in the directory.
#
# To sign in to a session host that joined Microsoft Entra ID, a person needs a
# second role as well, "Virtual Machine User Login", on the hosts. It is not
# declared here: it only means something once hosts exist.

resource "azurerm_role_assignment" "desktop_user" {
  for_each = var.desktop_user_object_ids

  scope                = azurerm_virtual_desktop_application_group.desktop.id
  role_definition_name = "Desktop Virtualization User"
  principal_id         = each.value
}
