# environments/adopt/main.tf: the Adopt guide's own root module.
#
# It has its own state file on purpose. The lab's VMs live in the state of
# environments/hyperv; nothing in this folder can plan a change to them, and an
# import that goes wrong here cannot reach them. State is split by who changes
# a thing and how often: a server you are still taking over is its own case.
terraform {
  required_version = ">= 1.5.0" # import blocks and -generate-config-out need 1.5

  required_providers {
    hyperv = {
      source  = "taliesins/hyperv"
      version = "~> 1.2.0" # patch releases only
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "hyperv" {
  host     = var.hyperv_host
  port     = var.hyperv_port
  user     = var.hyperv_user
  password = var.hyperv_password
  https    = true
  insecure = var.hyperv_insecure # self-signed certificate from setup-winrm.ps1
  use_ntlm = true                # local account; Basic auth stays off on the host
  timeout  = "60s"
}
