# outputs.tf — what the Ansible guide needs from this environment
output "vm_ips" {
  description = "VM name → IPv4 address reported by the guest"
  value       = local.vm_ips
}

output "vm_names" {
  description = "Every VM this environment declares, whether or not it has reported an address yet"
  value       = sort(concat([for vm in local.lab_vms : vm.name], keys(module.app_servers)))
}

output "ansible_inventory_path" {
  description = "Inventory file Terraform wrote from those addresses"
  value       = local_file.ansible_inventory.filename
}
