# outputs.tf: what Ansible needs to reach the machine

output "vm_name" {
  description = "Name of the virtual machine."
  value       = azurerm_linux_virtual_machine.vm.name
}

output "private_ip_address" {
  description = "The machine's address inside the virtual network. It has no other."
  value       = azurerm_network_interface.vm.private_ip_address
}

output "admin_username" {
  description = "The user Ansible connects as."
  value       = azurerm_linux_virtual_machine.vm.admin_username
}
