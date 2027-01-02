# outputs.tf: what a person or later code needs to find the pool

output "host_pool_id" {
  description = "Full ID of the host pool."
  value       = azurerm_virtual_desktop_host_pool.lab.id
}

output "application_group_id" {
  description = "Full ID of the desktop application group. Access is given on this object."
  value       = azurerm_virtual_desktop_application_group.desktop.id
}

output "workspace_id" {
  description = "Full ID of the workspace."
  value       = azurerm_virtual_desktop_workspace.lab.id
}

output "session_host_names" {
  description = "Names of the session hosts. Empty while session_host_count is 0."
  value       = local.session_hosts
}
