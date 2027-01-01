# variables.tf: inputs for the virtual desktop layer. Real values go in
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

variable "host_pool_name" {
  description = "Name of the host pool."
  type        = string
  default     = "hp-iac-lab"
}

variable "application_group_name" {
  description = "Name of the desktop application group."
  type        = string
  default     = "dag-iac-lab"
}

variable "workspace_name" {
  description = "Name of the workspace, the thing a person sees in the Windows App."
  type        = string
  default     = "ws-iac-lab"
}

variable "max_sessions" {
  description = "How many people may share one session host at the same time."
  type        = number
  default     = 4

  validation {
    condition     = var.max_sessions >= 1 && var.max_sessions <= 50 && floor(var.max_sessions) == var.max_sessions
    error_message = "max_sessions must be a whole number from 1 to 50."
  }
}

variable "desktop_user_object_ids" {
  description = "Object IDs of the people or groups that may open the desktop. Empty by default: nobody. The lab creates no user and no group; it only points at ones that already exist."
  type        = set(string)
  default     = []

  validation {
    condition = alltrue([
      for id in var.desktop_user_object_ids :
      can(regex("^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$", id))
    ])
    error_message = "desktop_user_object_ids takes object IDs (GUIDs), as printed by: az ad user show --id <name> --query id"
  }
}

variable "tags" {
  description = "Tags on every object of this layer."
  type        = map(string)
  default = {
    project    = "iac-lab"
    managed_by = "terraform"
  }
}

# ── Session hosts: everything below bills once session_host_count is above 0 ──

variable "session_host_count" {
  description = "How many session hosts to build. 0 builds none, and then this layer holds only the free service objects. Every host is a Windows virtual machine that bills by the hour."
  type        = number
  default     = 0

  # A seat belt: a lab needs at most two hosts to show load balancing.
  validation {
    condition     = contains([0, 1, 2], var.session_host_count)
    error_message = "session_host_count must be 0, 1 or 2."
  }
}

variable "session_host_prefix" {
  description = "Name prefix of the session hosts. A dash and a number are added: avd-lab-0, avd-lab-1."
  type        = string
  default     = "avd-lab"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,11}[a-z0-9]$", var.session_host_prefix))
    error_message = "session_host_prefix must be 2 to 13 lowercase letters, digits and dashes: a Windows computer name holds 15 characters, and two are for the number."
  }
}

variable "session_host_size" {
  description = "Size of each session host. Windows 11 for several users at once wants two virtual CPUs and 8 GB or more."
  type        = string
  default     = "Standard_D2as_v5"

  # A seat belt: two or four virtual CPUs, from the D and B families.
  validation {
    condition     = can(regex("^Standard_[BD][24][a-z]*(_v[0-9]+)?$", var.session_host_size))
    error_message = "session_host_size must be a D- or B-series size with 2 or 4 virtual CPUs, for example Standard_D2as_v5."
  }
}

variable "session_host_image_sku" {
  description = "Which Windows 11 multi-session image. List the ones on offer with: Get-AzVMImageSku -Location <region> -PublisherName MicrosoftWindowsDesktop -Offer windows-11"
  type        = string
  default     = "win11-24h2-avd"

  validation {
    condition     = endswith(var.session_host_image_sku, "-avd")
    error_message = "session_host_image_sku must be a multi-session image: its name ends in -avd."
  }
}

variable "vnet_name" {
  description = "The virtual network the network layer created. Read only when session hosts are built."
  type        = string
  default     = "vnet-iac-lab"
}

variable "subnet_name" {
  description = "The subnet the session hosts' network cards go into."
  type        = string
  default     = "snet-app"
}

variable "session_host_admin_username" {
  description = "Local administrator of each session host."
  type        = string
  default     = "labadmin"
}

variable "session_host_admin_password" {
  description = "Password of that local administrator. A SECRET: never put it in a file git tracks. Pass it as the environment variable TF_VAR_session_host_admin_password. Terraform writes it into the state file in plain text, so the state file is a secret from then on."
  type        = string
  default     = null
  sensitive   = true
}

variable "registration_expires" {
  description = "When the token that lets hosts join the pool stops working, as a UTC timestamp like 2027-01-31T12:00:00Z. At most 27 days ahead. Needed only when session hosts are built."
  type        = string
  default     = null

  validation {
    condition     = var.registration_expires == null || can(formatdate("YYYY-MM-DD", var.registration_expires))
    error_message = "registration_expires must be a timestamp like 2027-01-31T12:00:00Z."
  }
}

variable "agent_package_url" {
  description = "Where the session host downloads Microsoft's setup package that installs the desktop agent. The Azure portal fills in the current one for you; code has to name one. The default answered on 2027-01-01 and is dated 2025-10-17. Newer ones may exist."
  type        = string
  default     = "https://wvdportalstorageblob.blob.core.windows.net/galleryartifacts/Configuration_1.0.03211.1002.zip"

  validation {
    condition     = can(regex("^https://wvdportalstorageblob\\.blob\\.core\\.windows\\.net/galleryartifacts/Configuration_[0-9A-Za-z.-]+\\.zip$", var.agent_package_url))
    error_message = "agent_package_url must point at Microsoft's own store: https://wvdportalstorageblob.blob.core.windows.net/galleryartifacts/Configuration_<version>.zip"
  }
}
