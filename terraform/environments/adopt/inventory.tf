# inventory.tf: write the Ansible inventory for the server this folder took
# over, from the address Hyper-V reports for it. It replaces the file you typed
# by hand in the guide's second module: same name, same group.
locals {
  intranet_ips = [
    for a in hyperv_machine_instance.intranet.network_adaptors[0].ip_addresses : a
    if can(regex("^\\d+\\.\\d+\\.\\d+\\.\\d+$", a))
  ]
}

resource "local_file" "adopt_inventory" {
  content = templatefile("${path.module}/adopt-hosts.yml.tftpl", {
    group = "intranet"
    hosts = length(local.intranet_ips) > 0 ? { "intranet-01" = local.intranet_ips[0] } : {}
    note  = "the server this folder took over"
  })
  # A path relative to this folder: the state then holds the same value whichever
  # way you reached the folder (a link, another checkout), and a plan stays quiet.
  filename        = "${path.module}/../../../ansible/inventories/hyperv-lab/adopt-hosts.yml"
  file_permission = "0644"
}
