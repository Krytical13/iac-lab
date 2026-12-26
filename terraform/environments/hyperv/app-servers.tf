# app-servers.tf — the app servers: ONE module block, one VM per name
#
# for_each turns this block into one module instance for each name in
# var.app_servers. Each instance has its own address in the state:
#   module.app_servers["app-lab-01"], module.app_servers["app-lab-02"], ...
# Add a name to the set and the next apply builds that server, and nothing else.
# Each server needs its own seed ISO on the host first (the seed carries the
# hostname): scripts/make-seed.sh <name> ubuntu ~/.ssh/lab_key.pub, then
# scripts/push-images.sh.
module "app_servers" {
  source   = "../../modules/hyperv-vm"
  for_each = var.app_servers

  vm_name     = each.key
  source_vhdx = "${var.vhdx_source_path}\\ubuntu-24.04-cloudimg-amd64.vhdx"
  seed_iso    = "${var.seed_path}\\${each.key}-seed.iso"
  memory_mb   = var.app_server_memory_mb
  cpu_count   = 2
  switch_name = hyperv_network_switch.lab_switch.name
  vhd_path    = var.vhd_path
  vm_path     = var.vm_path
}
