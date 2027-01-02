# Azure: a virtual machine, planned and not built

One small Linux machine in the app subnet of the lab network: a network card
with a private address, Ubuntu 24.04, sign-in by SSH key, a first-boot file.

**The lab has never applied this layer.** A machine and its disk bill by the
hour, and the lab runs on free tiers. The type policy of `../azure` refuses both
types on purpose, so "no charges" is enforced by Azure and not by care.

## What it would cost

Read from Azure's public price list (`prices.azure.com`) on 2027-01-01, region
East US, pay-as-you-go, US dollars:

| What | Price | A month, left on |
|------|-------|------------------|
| Machine, `Standard_B2ats_v2`, Linux | 0.0094 an hour | about 6.86 (730 hours) |
| Disk, standard HDD, price step S4 (up to 32 GiB) | 1.536 a month | 1.54, also while the machine is stopped |

The network card has no charge. A way out to the internet (a NAT gateway) is not
in this code and would bill as well.

## How far it was checked

| Check | Needs | State |
|-------|-------|-------|
| `terraform validate` and the tests in `tests/` (mocked provider) | nothing | run on every push |
| The provider's own input checks (they run under the mock too) | nothing | run with the tests |
| `first-boot.yml` against cloud-init's schema (`tests/first-boot.sh`) | cloud-init | run on every push |
| The PowerShell lookups against the real Az modules (`tests/az-commands.sh`) | the Az modules | run on every push |
| A real `terraform plan` | an Azure sign-in that can read the group | not run yet |
| Image, size and quota lookups (`powershell/ask-azure.ps1`) | an Azure sign-in | not run yet |
| The policy's answer (`probes/`) | an Azure sign-in | not run yet |
| `terraform apply` | paying for it | never run |

**Not proven:** that the image name and the size exist for this subscription,
that the machine boots, that `first-boot.yml` runs on it, and that Ansible
reaches it. A mocked provider accepts an image that does not exist.

## If you decide to pay for it

Four things, in this order. None of them was run by the lab.

1. Register the resource provider once: `az provider register --namespace Microsoft.Compute --wait`
2. In the guardrails layer, name the billed types (`../azure/terraform.tfvars`) and apply it:

       billed_resource_types = [
         "Microsoft.Compute/virtualMachines",
         "Microsoft.Compute/disks",
         "Microsoft.Network/networkInterfaces",
       ]

3. Apply this layer. The budget alert of the guardrails layer mails on the first cent.
4. When you are done: `terraform destroy` here, then take the three types out again.

The machine has no public address and the subnet has no way out. You reach it
from inside the virtual network only, and it cannot download packages.
