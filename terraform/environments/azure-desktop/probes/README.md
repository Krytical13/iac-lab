# Guardrail probe for the virtual desktop layer

One small ARM template that asks Azure, without creating anything, whether the
guardrails let a host pool in. `az deployment group validate` sends the request
as far as the policy check and stops there.

Run it from `terraform/environments/azure-desktop`, signed in with `az login`.

| When | Command | Expected |
|------|---------|----------|
| Before the three desktop types are on the allowed list | `az deployment group validate -g rg-iac-lab --template-file probes/host-pool.json` | refused by `lab-allowed-resource-types` |
| After | the same command | passes |

A refusal is an error that carries the code `RequestDisallowedByPolicy` and names
the policy assignment that refused the request.

The three types, for `allowed_resource_types` in the guardrails layer's
`terraform.tfvars`:

    Microsoft.DesktopVirtualization/hostPools
    Microsoft.DesktopVirtualization/applicationGroups
    Microsoft.DesktopVirtualization/workspaces

The session hosts are virtual machines. The probe for those is
`../azure-vm/probes/virtual-machine.json`.
