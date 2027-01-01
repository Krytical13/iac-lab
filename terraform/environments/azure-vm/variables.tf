# variables.tf: inputs for the virtual machine layer. Real values go in
# terraform.tfvars, which git ignores. Copy terraform.tfvars.example to start.

variable "subscription_id" {
  description = "The subscription the lab resource group lives in."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$", var.subscription_id))
    error_message = "subscription_id must be a GUID, as printed by: az account show --query id"
  }
}

variable "resource_group_name" {
  description = "The resource group the guardrails layer created."
  type        = string
  default     = "rg-iac-lab"
}

variable "vnet_name" {
  description = "The virtual network the network layer created."
  type        = string
  default     = "vnet-iac-lab"
}

variable "subnet_name" {
  description = "The subnet the machine's network card goes into."
  type        = string
  default     = "snet-app"
}

variable "vm_name" {
  description = "Name of the virtual machine. It is also the hostname."
  type        = string
  default     = "vm-iac-lab-01"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,62}[a-z0-9]$", var.vm_name))
    error_message = "vm_name must be a lowercase hostname: letters, digits and dashes, 2 to 64 characters, starting with a letter."
  }
}

variable "vm_size" {
  description = "Size of the machine. The default was the cheapest Linux size in the lab region when the price list was read for this layer (see README.md)."
  type        = string
  default     = "Standard_B2ats_v2"

  # A seat belt: only the small burstable sizes, one to four virtual CPUs. A
  # typo or a hurried edit cannot plan a machine that costs a hundred times more.
  validation {
    condition     = can(regex("^Standard_B[1-4][a-z]*(_v[0-9]+)?$", var.vm_size))
    error_message = "vm_size must be a burstable B-series size with 1 to 4 virtual CPUs, for example Standard_B2ats_v2."
  }
}

variable "admin_username" {
  description = "The account Azure creates on first boot. Ansible connects as this user."
  type        = string
  default     = "sysadmin"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_-]{0,31}$", var.admin_username)) && !contains(["root", "admin", "administrator"], var.admin_username)
    error_message = "admin_username must be a lowercase Linux user name, and not root, admin or administrator (Azure refuses those)."
  }
}

variable "admin_ssh_public_key" {
  description = "The PUBLIC half of the SSH key that may sign in, as one line: the content of ~/.ssh/lab_key.pub. A public key is not a secret."
  type        = string

  validation {
    condition     = can(regex("^ssh-(ed25519|rsa) [A-Za-z0-9+/=]+( .*)?$", trimspace(var.admin_ssh_public_key)))
    error_message = "admin_ssh_public_key must be one line that starts with ssh-ed25519 or ssh-rsa: the .pub file, never the private key."
  }
}

variable "image_version" {
  description = "Version of the Ubuntu 24.04 image. \"latest\" takes whatever Azure offers on the day of the apply, so two builds a month apart are not the same machine. Name a version to pin it."
  type        = string
  default     = "latest"
}

variable "tags" {
  description = "Tags on the network card and the machine."
  type        = map(string)
  default = {
    project    = "iac-lab"
    managed_by = "terraform"
  }
}
