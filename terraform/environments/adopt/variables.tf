# variables.tf: the same inputs as environments/hyperv, so one terraform.tfvars
# serves both folders (copy it: cp ../hyperv/terraform.tfvars .), plus where the
# hand-built server lives.
variable "hyperv_host" {
  description = "IPv4 address or DNS name of the Windows machine running Hyper-V"
  type        = string
}

variable "hyperv_user" {
  description = "Local administrator created for Terraform"
  type        = string
}

variable "hyperv_password" {
  description = "That account's password"
  type        = string
  sensitive   = true
}

variable "hyperv_port" {
  description = "WinRM HTTPS port"
  type        = number
  default     = 5986
}

variable "hyperv_insecure" {
  description = "Accept the host's self-signed certificate"
  type        = bool
  default     = true
}

variable "host_nic" {
  description = "Not used in this folder. Declared so that the terraform.tfvars copied from environments/hyperv loads without a warning."
  type        = string
  default     = ""
}

variable "switch_name" {
  description = "The virtual switch the lab VMs use"
  type        = string
  default     = "Lab-External"
}

variable "vhdx_source_path" {
  description = "Folder on the host that holds the golden images"
  type        = string
  default     = "C:\\HyperV\\Images"
}

variable "seed_path" {
  description = "Folder on the host that holds the seed ISOs"
  type        = string
  default     = "C:\\HyperV\\Images\\seeds"
}

variable "vhd_path" {
  description = "Folder on the host for the disks of VMs that Terraform builds"
  type        = string
  default     = "C:\\HyperV\\VHDs"
}

variable "vm_path" {
  description = "Folder on the host for the configuration of VMs that Terraform builds"
  type        = string
  default     = "C:\\HyperV\\VMs"
}

variable "old_path" {
  description = "Folder on the host where the hand-built server's files live (hand-built-vm.ps1 made <ImageRoot>\\Old)"
  type        = string
  default     = "C:\\HyperV\\Old"
}
