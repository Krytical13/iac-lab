# tests/adopt.tftest.hcl: what this folder must keep true, checked with both
# providers mocked. Nothing is read from a host and no file is written.
#
# The import blocks are part of the configuration, and Terraform does not
# import from a mocked provider. The two override_resource blocks stand in for
# the server and its disk: these tests are about what the CODE says, and the
# guide checks the real import on a real host.
mock_provider "hyperv" {}
mock_provider "local" {}

override_resource {
  target = hyperv_machine_instance.intranet
}

override_resource {
  target = hyperv_vhd.intranet
}

variables {
  # 192.0.2.0/24 is reserved for documentation (RFC 5737): if a mock were ever
  # removed by mistake, this address still could not reach a real machine.
  hyperv_host     = "192.0.2.10"
  hyperv_user     = "nobody"
  hyperv_password = "not-a-real-password"
  old_path        = "C:\\HyperV\\Old"
}

# For this provider a change inside network_adaptors means: shut the server
# down, change it, start it again. Each value below is what Hyper-V holds for
# the hand-built adapter. Somebody who "tidies" one of these lines away would
# plan the provider's default for it, and the next apply would stop the server.
run "the_adapter_is_described_as_hyperv_holds_it" {
  command = plan

  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].name == "Network Adapter"
    error_message = "The hand-built server's adapter has Hyper-V's default name, not eth0."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].wait_for_ips == false
    error_message = "wait_for_ips must stay false: the import read it so, and changing it restarts the server."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].allow_teaming == "Off"
    error_message = "allow_teaming must be stated as Off: the provider's default is On."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].iov_weight == 0
    error_message = "iov_weight must be stated as 0: the provider's default is 100."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].vmmq_enabled == true
    error_message = "vmmq_enabled must be stated as true: the provider's default is false."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].packet_direct_moderation_count == 64
    error_message = "packet_direct_moderation_count must be stated as 64: the provider's default is 0."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].packet_direct_moderation_interval == 1000000
    error_message = "packet_direct_moderation_interval must be stated as 1000000: the provider's default is 0."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.network_adaptors[0].iov_interrupt_moderation == "Default"
    error_message = "iov_interrupt_moderation must be stated as Default: the provider's default is Off."
  }
}

run "the_machine_is_described_as_it_was_found" {
  command = plan

  assert {
    condition     = hyperv_machine_instance.intranet.dynamic_memory == true && hyperv_machine_instance.intranet.memory_maximum_bytes == 2147483648
    error_message = "The hand-built server has dynamic memory up to 2 GB. This folder states what is there, not what the lab would build."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.path == "C:\\HyperV\\Old\\intranet-01\\intranet-01"
    error_message = "The server's files live under old_path, not in the lab's VM folder."
  }
  assert {
    condition     = hyperv_machine_instance.intranet.hard_disk_drives[0].path == hyperv_vhd.intranet.path
    error_message = "The VM must name the disk through the disk resource, so Terraform knows the two belong together."
  }
  assert {
    condition     = hyperv_vhd.intranet.source == null
    error_message = "The disk must not name a source image: for a disk that exists, a source plans a replacement."
  }
}

# The inventory Ansible reads. The group is "intranet" and is not a child of
# "linux": the lab's other playbooks must not reach a server that was only
# just taken over.
#
# command = apply, against the mocks: at plan time the server's address is
# "known after apply", and so is the file's content.
run "the_inventory_keeps_the_server_out_of_the_labs_own_groups" {
  command = apply

  assert {
    condition     = can(yamldecode(local_file.adopt_inventory.content).all.children.intranet.vars.ansible_user)
    error_message = "The inventory must define the group intranet with its own connection settings."
  }
  assert {
    condition     = !can(yamldecode(local_file.adopt_inventory.content).all.children.linux)
    error_message = "The inventory must not put the server into the linux group."
  }
  assert {
    condition     = !startswith(local_file.adopt_inventory.filename, "/")
    error_message = "The inventory's file name must be relative to this folder, or a plan from another path reports a change."
  }
}
