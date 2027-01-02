# imports.tf: "these two things exist already. Bring them under this state."
# The id is whatever the provider uses to find the thing: for a VM its name,
# for a disk its path on the host.
import {
  to = hyperv_machine_instance.intranet
  id = "intranet-01"
}

import {
  to = hyperv_vhd.intranet
  id = "${var.old_path}\\intranet-01\\intranet-01.vhdx"
}
