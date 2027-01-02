# Azure: a virtual desktop pool

An Azure Virtual Desktop pool in the lab resource group.

| File | What it declares | Bills? |
|------|------------------|--------|
| `pool.tf` | the host pool, the desktop application group, the workspace | no charge listed by Microsoft |
| `access.tf` | who may open the desktop: nobody, unless you name an object ID | no |
| `session-hosts.tf` | the Windows machines that serve the desktops, behind `session_host_count` (0 by default) | yes, by the hour |

With the defaults this layer holds three service objects and no machine.
**Nobody can sign in to such a pool: it is empty.**

`powershell/pool.ps1` makes the same three objects with Azure PowerShell, to
read next to the Terraform code. `powershell/read-back.ps1` asks Azure what the
pool looks like.

## What it would cost

Microsoft's page "Understand and estimate costs for Azure Virtual Desktop"
lists two sources of cost: the Azure resources (session host machines, their
disks, network traffic, storage for profiles and logs) and user licences. It
lists no charge for a host pool, an application group or a workspace.

For the session hosts, read from Azure's public price list (`prices.azure.com`)
on 2027-01-01, region East US, pay-as-you-go, US dollars:

| What | Price | A month, left on |
|------|-------|------------------|
| One host, `Standard_D2as_v5`, with `license_type = "Windows_Client"` | 0.086 an hour | about 62.78 (730 hours) |
| The same host without that line (Azure adds the Windows price) | 0.178 an hour | about 129.94 |
| Its disk, standard SSD, price step E10 (up to 128 GiB) | 9.60 a month | 9.60, also while the host is stopped |

`Windows_Client` is only right if every person who uses the desktop holds a
licence that covers Azure Virtual Desktop. A working host also needs a way out
of the subnet to reach Microsoft's desktop service, and that bills too.

## How far it was checked

| Check | Needs | State |
|-------|-------|-------|
| `terraform validate` and the tests in `tests/` (mocked provider) | nothing | run on every push |
| The PowerShell files against the real Az modules (`tests/az-commands.sh`) | the Az modules | run on every push |
| The setup package address in `agent_package_url` answers | nothing | answered on 2027-01-01 |
| Extension names and settings against Microsoft's own template | nothing | read on 2027-01-01 (`Azure/RDS-Templates`, `ARM-wvd-templates`) |
| A real `terraform plan` | an Azure sign-in that can read the group | not run yet |
| The policy's answer (`probes/`) | an Azure sign-in | not run yet |
| `terraform apply` of the three free objects | an Azure sign-in, the resource provider registered, three types on the allowed list | not run yet |
| `terraform apply` with session hosts | paying for it | never run |

**Not proven:** that Azure accepts the three objects as written, that a session
host built from this code joins the pool, and that a person can open a desktop.

## To apply the three free objects

1. Register the resource provider once: `az provider register --namespace Microsoft.DesktopVirtualization --wait`
2. Put the three types from `probes/README.md` on `allowed_resource_types` in the guardrails layer, and apply that layer.
3. `terraform plan` here. It must say `4 to add` and name no machine.
4. `terraform apply`.
