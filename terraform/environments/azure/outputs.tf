# outputs.tf: what later code and the checks need to find the guardrails

output "resource_group_name" {
  description = "Name of the lab resource group."
  value       = azurerm_resource_group.lab.name
}

output "resource_group_id" {
  description = "Full ID of the lab resource group."
  value       = azurerm_resource_group.lab.id
}

output "allowed_locations" {
  description = "Regions the location policy lets in."
  value       = local.allowed_locations
}

output "billed_resource_types" {
  description = "Billed resource types the policy lets in. Empty unless somebody named one: read this line in every plan."
  value       = var.billed_resource_types
}
