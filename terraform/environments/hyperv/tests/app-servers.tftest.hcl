# tests/app-servers.tftest.hcl — the app servers: one module block, one VM per name
#
# module.app_servers is ONE block with for_each, so it has one instance for each
# name in var.app_servers. An override can name a single instance by its key,
# which is how each server gets its own address here. Both providers are mocked:
# nothing is created on a host and no hosts.yml is written.
#
# These runs live in their own file because run blocks in one file share state,
# and inventory.tftest.hcl compares the whole vm_ips map for the three fixed VMs.
mock_provider "hyperv" {}
mock_provider "local" {}

variables {
  # 192.0.2.0/24 is reserved for documentation (RFC 5737).
  hyperv_host     = "192.0.2.10"
  hyperv_user     = "nobody"
  hyperv_password = "not-a-real-password"
  host_nic        = "Ethernet"
}

override_module {
  target = module.ubuntu_lab_01
  outputs = {
    name = "ubuntu-lab-01"
    ip   = "192.168.1.101"
  }
}

override_module {
  target = module.rocky_lab_01
  outputs = {
    name = "rocky-lab-01"
    ip   = "192.168.1.102"
  }
}

override_module {
  target = module.vault_lab_01
  outputs = {
    name = "vault-lab-01"
    ip   = "192.168.1.103"
  }
}

# One instance of the for_each block, named by its key.
override_module {
  target = module.app_servers["app-lab-01"]
  outputs = {
    name = "app-lab-01"
    ip   = "192.168.1.104"
  }
}

override_module {
  target = module.app_servers["app-lab-02"]
  outputs = {
    name = "app-lab-02"
    ip   = "192.168.1.105"
  }
}

run "app_servers_are_listed_and_grouped" {
  command = apply

  assert {
    condition     = output.vm_ips["app-lab-01"] == "192.168.1.104" && output.vm_ips["app-lab-02"] == "192.168.1.105"
    error_message = "vm_ips must hold every app server under its own name with its own address."
  }

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "        app-lab-01:\n          ansible_host: 192.168.1.104")
    error_message = "An app server is a Linux host like the others: it must be in the linux group with its address."
  }

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "    app_servers:\n      hosts:\n        app-lab-01:\n        app-lab-02:\n")
    error_message = "The inventory must put the app servers in a group of their own, app_servers."
  }

  # A bracket literal is a tuple and the output is a list: == is false between the
  # two types even when the values match, so the literal is converted with tolist().
  assert {
    condition     = output.vm_names == tolist(["app-lab-01", "app-lab-02", "rocky-lab-01", "ubuntu-lab-01", "vault-lab-01"])
    error_message = "vm_names must list every VM this environment declares."
  }
}

# A server that is still booting has no address yet. It is declared, so it is in
# vm_names, but Ansible could not reach it, so it is in neither inventory group.
run "an_app_server_with_no_address_yet_is_left_out" {
  command = apply

  override_module {
    target = module.app_servers["app-lab-02"]
    outputs = {
      name = "app-lab-02"
      ip   = null
    }
  }

  assert {
    condition     = !contains(keys(output.vm_ips), "app-lab-02")
    error_message = "A server with no address yet must not be in vm_ips."
  }

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "    app_servers:\n      hosts:\n        app-lab-01:\n") && !strcontains(local_file.ansible_inventory.content, "app-lab-02")
    error_message = "The app_servers group must list only the servers that have an address."
  }

  assert {
    condition     = contains(output.vm_names, "app-lab-02")
    error_message = "vm_names lists what is declared, with or without an address."
  }
}

# The set can be empty: then there is no group, and the three fixed VMs are unchanged.
run "no_app_servers_means_no_group" {
  command = apply

  variables {
    app_servers = []
  }

  assert {
    condition     = !strcontains(local_file.ansible_inventory.content, "app_servers")
    error_message = "With no app servers the inventory must not have an app_servers group."
  }

  assert {
    condition     = output.vm_names == tolist(["rocky-lab-01", "ubuntu-lab-01", "vault-lab-01"])
    error_message = "With no app servers, vm_names is the three fixed VMs."
  }
}
