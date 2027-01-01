# intranet.tf: the hand-built server, as Hyper-V holds it today.
#
# This is not how you would build it. It is what is there: dynamic memory,
# files in a folder of their own, an adapter with the default name. Each line
# states something this server depends on. What Hyper-V fills in by itself
# (over a hundred settings in Terraform's first draft) is left out.

resource "hyperv_vhd" "intranet" {
  path = "${var.old_path}\\intranet-01\\intranet-01.vhdx"

  lifecycle {
    prevent_destroy = true # the disk holds data nobody can rebuild from code
  }
}

resource "hyperv_machine_instance" "intranet" {
  name                   = "intranet-01"
  notes                  = "Intranet web server. Built by hand. Ask before you change anything."
  path                   = "${var.old_path}\\intranet-01\\intranet-01"
  smart_paging_file_path = "${var.old_path}\\intranet-01\\intranet-01"
  snapshot_file_location = "${var.old_path}\\intranet-01\\intranet-01"
  generation             = 2
  processor_count        = 2
  state                  = "Running"

  dynamic_memory       = true
  memory_startup_bytes = 1024 * 1024 * 1024
  memory_minimum_bytes = 512 * 1024 * 1024
  memory_maximum_bytes = 2048 * 1024 * 1024

  checkpoint_type        = "Disabled"
  automatic_start_action = "Start"
  automatic_stop_action  = "ShutDown"

  vm_processor {}

  vm_firmware {
    enable_secure_boot = "Off"

    boot_order {
      boot_type           = "HardDiskDrive"
      controller_number   = 0
      controller_location = 0
    }
    boot_order {
      boot_type = "NetworkAdapter"
    }
    boot_order {
      boot_type           = "DvdDrive"
      controller_number   = 0
      controller_location = 1
    }
  }

  hard_disk_drives {
    path                = hyperv_vhd.intranet.path
    controller_type     = "Scsi"
    controller_number   = 0
    controller_location = 0
  }

  dvd_drives {
    path                = "${var.seed_path}\\intranet-01-seed.iso"
    controller_number   = 0
    controller_location = 1
    resource_pool_name  = "Primordial"
  }

  # The adapter Hyper-V Manager made. The next five values are what it holds
  # today. Left out, the provider would plan its own defaults for them, and for
  # this provider any change inside network_adaptors means: shut the server
  # down, change it, start it again.
  network_adaptors {
    name                              = "Network Adapter"
    switch_name                       = var.switch_name
    allow_teaming                     = "Off"
    iov_interrupt_moderation          = "Default"
    iov_weight                        = 0
    packet_direct_moderation_count    = 64
    packet_direct_moderation_interval = 1000000
    vmmq_enabled                      = true

    # Terraform's own waiting rule, not a setting of the server. It counts as a
    # change inside this block all the same, so it stays as the import read it.
    wait_for_ips = false
  }

  lifecycle {
    prevent_destroy = true
  }
}
