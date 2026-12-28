# tests-app/app-servers.tftest.hcl — the app servers: one module block, one VM per name
#
# These tests are for app-servers.tf, the file you get by copying
# app-servers.tf.example. They live in their own directory because that file is
# optional: plain "terraform test" runs tests/ and must pass without it. Run
# these with:   terraform test -test-directory=tests-app
#
# module.app_servers is ONE block with for_each, so it has one instance for each
# name in var.app_servers. An override can name a single instance by its key,
# which is how each server gets its own address here. Both providers are mocked:
# nothing is created on a host and no inventory file is written.
mock_provider "hyperv" {}
mock_provider "local" {}

variables {
  # 192.0.2.0/24 is reserved for documentation (RFC 5737).
  hyperv_host     = "192.0.2.10"
  hyperv_user     = "nobody"
  hyperv_password = "not-a-real-password"
  host_nic        = "Ethernet"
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
    condition     = length(output.app_ips) == 2 && output.app_ips["app-lab-01"] == "192.168.1.104" && output.app_ips["app-lab-02"] == "192.168.1.105"
    error_message = "app_ips must hold every app server under its own name with its own address."
  }

  assert {
    condition     = strcontains(local_file.app_inventory.content, "    linux:\n      hosts:\n        app-lab-01:\n          ansible_host: 192.168.1.104\n        app-lab-02:\n          ansible_host: 192.168.1.105\n")
    error_message = "An app server is a Linux host like the others: it must be in the linux group with its address."
  }

  assert {
    condition     = strcontains(local_file.app_inventory.content, "    app_servers:\n      hosts:\n        app-lab-01:\n        app-lab-02:\n")
    error_message = "The inventory file must put the app servers in a group of their own, app_servers."
  }

  assert {
    condition     = endswith(local_file.app_inventory.filename, "/ansible/inventories/hyperv-lab/app-hosts.yml")
    error_message = "The app servers go into their own inventory file, app-hosts.yml, next to hosts.yml."
  }
}

# A server that is still booting has no address yet. Ansible could not reach it,
# so it is in neither group until the next apply.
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
    condition     = length(output.app_ips) == 1 && contains(keys(output.app_ips), "app-lab-01")
    error_message = "A server with no address yet must not be in app_ips."
  }

  assert {
    condition     = strcontains(local_file.app_inventory.content, "    app_servers:\n      hosts:\n        app-lab-01:\n") && !strcontains(local_file.app_inventory.content, "app-lab-02")
    error_message = "The app_servers group must list only the servers that have an address."
  }
}

# The set can be empty: the file is still a valid inventory, with two empty groups.
run "no_app_servers_is_still_a_valid_inventory" {
  command = apply

  variables {
    app_servers = []
  }

  assert {
    condition     = can(yamldecode(local_file.app_inventory.content).all.children.app_servers)
    error_message = "With no app servers the file must still parse as YAML and define the app_servers group."
  }

  assert {
    condition     = length(coalesce(yamldecode(local_file.app_inventory.content).all.children.app_servers.hosts, {})) == 0
    error_message = "With no app servers the app_servers group must be empty."
  }
}

# The three fixed VMs must not notice this file: their inventory and their
# output are what they were without it.
run "the_fixed_vms_are_unchanged" {
  command = apply

  assert {
    condition     = !strcontains(local_file.ansible_inventory.content, "app-lab")
    error_message = "hosts.yml belongs to the three fixed VMs; the app servers have their own file."
  }

  assert {
    condition     = length([for name in keys(output.vm_ips) : name if startswith(name, "app-")]) == 0
    error_message = "vm_ips is the three fixed VMs' output; the app servers have app_ips."
  }
}
