# Guardrail probe for the virtual machine layer

One small ARM template that asks Azure, without creating anything, what the
guardrails say to the machine this layer declares. `az deployment group validate`
sends the request as far as the policy check and stops there.

Run it from `terraform/environments/azure-vm`, signed in with `az login`.

| Command | Expected |
|---------|----------|
| `az deployment group validate -g rg-iac-lab --template-file probes/virtual-machine.json --parameters adminPublicKey="$(cat ~/.ssh/lab_key.pub)"` | refused by `lab-allowed-resource-types` |

A refusal is an error that carries the code `RequestDisallowedByPolicy` and names
the policy assignment that refused the request. The template holds a network
card and a machine, and the policy allows neither type.

The same question in Azure PowerShell:

    Test-AzResourceGroupDeployment -ResourceGroupName rg-iac-lab -TemplateFile probes/virtual-machine.json -TemplateParameterObject @{ adminPublicKey = (Get-Content ~/.ssh/lab_key.pub) }
