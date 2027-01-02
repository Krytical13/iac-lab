# iac-lab

A self-paced Infrastructure as Code lab: Terraform builds Linux VMs on a Hyper-V host, Ansible configures them, HashiCorp Vault issues their secrets, and a small web application runs on them behind a web server and in front of a database. This repo holds the runnable code; the guides that walk you through it live at <https://k13.io/lab/>. Start by forking this repo and cloning your fork onto a Linux control node, then follow the Terraform guide from its first module. It was written by a sysadmin learning these tools in a homelab, so treat it as a learning lab, not a production reference.

## Layout

| Path | What it holds |
|------|---------------|
| `terraform/environments/hyperv/` | Root module: provider, External switch, one file per lab VM, Ansible inventory output |
| `terraform/modules/hyperv-vm/` | Reusable module: copies a golden VHDX, attaches a cloud-init seed, waits for the IP |
| `cloud-init/` | NoCloud user-data and meta-data templates for the seed ISOs |
| `scripts/` | Host and control-node helpers (`setup-winrm.ps1`, image preparation, pushing images) |
| `ansible/` | Roles, playbooks, inventories and examples for the Ansible guide (and the `vault_server` role) |
| `vault/` | Policies, SSH role definitions, Vault Agent config and helper scripts for the Vault guide |
| `terraform/environments/hyperv/tests/` | Unit tests for the module and the environment (`terraform test`, every provider mocked) |
| `terraform/environments/hyperv/app-servers.tf.example` | The App guide's servers: one module block with `for_each`, one VM for each name. Copy it to `app-servers.tf` to switch it on. Its inventory template is `app-hosts.yml.tftpl` and its unit tests are in `tests-app/` |
| `terraform/environments/azure/` | Root module for an Azure subscription: one lab resource group with cost guardrails (two policy assignments and a budget), its own unit tests in `tests/`, and no-create probes in `probes/` |
| `terraform/environments/azure-network/` | A second root module with its own state, inside that resource group: one virtual network, two private subnets and a network security group, with unit tests in `tests/` and no-create probes in `probes/` |
| `terraform/environments/azure-identity/` | A third root module with its own state, inside the same resource group: one managed identity for a pipeline, the Reader role on the resource group, and a federated credential that trusts one GitHub repository in one environment, with unit tests in `tests/` and a no-create probe in `probes/`. The repository is named the way GitHub starts the subject of its tokens (`github_subject_prefix`); the example file has the command that prints it |
| `terraform/environments/azure-vm/` | A root module for one small Linux machine in the app subnet, with a first-boot file. **Never applied by the lab: a machine bills.** Checked with unit tests, a no-create probe, a check of the first-boot file and prices read from Azure's public price list. Its README says what was checked and what was not |
| `terraform/environments/azure-desktop/` | A root module for a virtual desktop pool: a host pool, a desktop application group and a workspace, access for nobody by default, and session hosts behind `session_host_count = 0`. **The session hosts have never been built: they bill.** Its README says what was checked and what was not |
| `terraform/environments/adopt/` | The Adopt guide's root module, with a state of its own: import blocks, a description of a VM that was built by hand (`intranet.tf.example`, switched on in the guide), and (in `copy.tf.example`) a second server built from code to compare it with |
| `scripts/adopt/` | The Adopt guide's helpers: `hand-built-vm.ps1` and `hand-built.sh` make a server nobody wrote down, `vm-report.ps1` and `server-report.sh` write down what is on it, `drift-check.sh` asks whether it still is as the code says |
| `terraform/environments/azure-network/pipeline/` | Import blocks for the `azure-plan` workflow, kept outside the root module so the unit tests still run. `tests/tf-imports.sh` checks them |
| `.github/workflows/` | `validate.yml` checks the code on every push and pull request. `stack.yml` does the same for what the App guide adds. `azure-plan.yml` signs in to Azure as the managed identity and plans the network layer; it starts only by hand and never applies |
| `terraform/examples/vault-secrets/` | A small root module showing a Vault data source next to an ephemeral resource |
| `tests/` | Small shell and PowerShell checks the lab was verified with |

## Terraform tests

`tests/tf-test.sh` runs `terraform test` in the Hyper-V root module. The test files mock every provider, so the tests need no Hyper-V host, no credentials and no state, and they create nothing: they run on any machine that has Terraform. The CI workflow runs them on every push and pull request, after `fmt` and `validate`.

`tests/tf-test.sh azure`, `tests/tf-test.sh azure-network`, `tests/tf-test.sh azure-identity`, `tests/tf-test.sh azure-vm` and `tests/tf-test.sh azure-desktop` do the same for the five Azure root modules. Those tests mock the `azurerm` provider, so they need no Azure account and no sign-in. A mocked test says what the code asks for. It does not say that Azure accepts it: for the two newest modules that has not been checked yet, and each README lists what has.

`tests/az-commands.sh` checks the Azure PowerShell files under `terraform/environments/azure*/powershell/` against the real Az modules without signing in: every command exists, every parameter exists, and every fixed value is one the module accepts. `tests/first-boot.sh` checks the virtual machine's first-boot file against cloud-init's own schema.

`tests/tf-test.sh adopt` covers the Adopt guide's root module. It switches `intranet.tf.example` on for the length of the test. The import blocks need a real host, so the tests stand in for the two imported resources and check what the code says about them: above all the adapter values that keep an apply from restarting the server.

## The Azure plan job

`.github/workflows/azure-plan.yml` runs only when you start it (Actions > azure-plan > Run workflow, or `gh workflow run azure-plan.yml`). It signs in with a token from GitHub as the identity of `azure-identity`, lists the lab resource group, checks that a change is refused, and plans `azure-network` from an empty state with the import blocks in `pipeline/`. A clean run ends with `Plan: 8 to import, 0 to add, 0 to change, 0 to destroy.` It needs the three Azure layers applied, an environment named `azure-lab` in your fork with yourself as required reviewer, and three secrets in that environment; the comment at the top of the workflow file lists them. The log of a public repository is public, so the job prints names and a summary and keeps IDs and error texts on the runner.

Every workflow names every action by commit, with its version in a comment, because a tag such as `v4` can be moved to other code and a commit cannot. `tests/actions-pinned.sh` fails when one of them goes back to a tag. To update an action, read its release notes and put in the commit its new version tag points at.

## Ansible

Run every Ansible command from `ansible/`, where `ansible.cfg` lives. Install what the roles need once: `ansible-galaxy install -r requirements-git.yml --no-deps` takes the role and the collections from their authors' GitHub repositories, each at one named commit. (`requirements.yml` is the same list in Ansible Galaxy's form, and `ansible-galaxy install -r requirements.yml` works too. galaxy.ansible.com was offline from 26 to 30 December 2026 after a break-in; the project has installed from GitHub since then, because that list does not need Galaxy to answer and names exactly what gets installed.) Then create `.vault_pass` (the lab password is `labpassword`; the file is gitignored), then `ansible-playbook playbooks/base.yml` configures the VMs Terraform built. `tests/ansible-static.sh` is the lint and syntax gate the CI workflow runs. It installs from the GitHub list and asks each repository whether its release tag still names the commit in the list.

## The app stack

The App guide puts one small application on the lab in three tiers: nginx with HTTPS on `ubuntu-lab-01`, two app servers behind it, and PostgreSQL on `rocky-lab-01`. None of it is switched on until you ask for it, so the lab stays three VMs for the earlier guides.

To switch it on: copy `terraform/environments/hyperv/app-servers.tf.example` to `app-servers.tf`, make and push a seed for each app server (`scripts/make-seed.sh`, `scripts/push-images.sh`), and run `terraform apply` twice. Terraform builds `app-lab-01` and `app-lab-02` and writes them into a second inventory file, `app-hosts.yml`, as the group `app_servers`. Then add the groups `web_servers` and `db_servers` to the inventory, from `ansible/`: `cat inventories/hyperv-lab/groups-app.yml.example >> inventories/hyperv-lab/groups.yml`.

| Playbook | What it does |
|----------|--------------|
| `playbooks/web.yml` | The web server on its own: nginx, a certificate it signs itself, one static page, port 80 redirecting to 443 |
| `playbooks/db.yml` | The database server on its own: PostgreSQL, one database and login, access for the app servers only, a nightly dump |
| `playbooks/db-restore-drill.yml` | Restores the newest dump into a scratch database, compares the row counts and drops it again |
| `playbooks/stack.yml` | All three tiers in order: database, app servers, then the web server passing requests to the app servers |
| `playbooks/release.yml` | Puts a release of the app on the app servers one at a time, checks each one, and puts the old release back on a server that fails the check |
| `playbooks/compose.yml` | The same app a second time, as a Compose project on the Docker host: two containers, a volume for the data, and a firewall rule for the one published port |
| `playbooks/patch.yml` | Installs every waiting update on the four servers and restarts the ones that need it: the app servers one at a time, then the web server, the database last, each checked before the next |

Which release runs is the line `app_release` in `group_vars/app_servers.yml`. `scripts/ask.sh <url> <seconds>` asks the site again and again and counts the answers by status and by server, which is how you see that a release drops no visitor. Stop it early with Ctrl-C, or with `kill $!` when it runs in the background: the request that was cut off is not counted. With `--slowest` in front of the address it adds a second line, the longest time one request took: a visitor who waited a second for the page was served, and only that line shows them. `tests/ask.sh` checks the script against a stand-in site on `127.0.0.1`.

To switch it off again: delete `app-servers.tf` and run `terraform apply` (not `terraform destroy`, which would plan to remove the whole lab). The plan shows the two servers, their disks and the second inventory file "to destroy" and nothing else. Then `playbooks/web.yml` puts the web server's own page back and `playbooks/db.yml` closes the database to the two addresses. nginx and PostgreSQL stay installed, and the data stays in the database.

The database password is in `group_vars/linux/vault_app.yml`. It is a lab value encrypted with the same public lab password as the rest, so it shows the mechanism and protects nothing: replace it before you use these roles anywhere else. Access to the database and to the app's port is limited by address, in `pg_hba.conf` and in each server's firewall, and the roles remove a rule again when its address leaves the inventory.

The VMs get their addresses from DHCP, and every rule between the tiers is built from those addresses. After the lab has been switched off for a while the addresses can be different. `terraform apply` (twice) writes the new ones into the inventory, and one run of `playbooks/stack.yml` then puts them into `nginx.conf`, `pg_hba.conf` and the firewalls and takes the old ones out. Until that run the site answers 504.

`tests/app-lab.sh` checks all of this against the running lab, in the guide's order (16 checks). `tests/app-lab.sh --stack-first` is for a lab rebuilt from its images: it runs `stack.yml` before anything else. `tests/tf-test-app.sh` runs the app servers' Terraform tests with every provider mocked. `tests/app-lab-page.sh` checks, without a lab, how `app-lab.sh` reads the app's page: a visit count that is not a number stops the test.

**In containers.** `playbooks/compose.yml` runs the app and a PostgreSQL of its own as two containers on the hosts of `docker_servers` (run `playbooks/docker.yml` first), on port 8080, beside the stack on 443. The app's image is built on the host from the release files in `roles/app/files/releases/`, and both base images are named by tag and digest in the role's defaults. The app logs in to its database as `visits`, a login that owns the one table; the database's administrator is another login with another password, and both passwords are the project's own (`group_vars/linux/vault_compose.yml`, lab values like the rest). Docker opens a published port ahead of ufw, so the role writes the one rule that decides who may reach it: into a chain of its own, which `DOCKER-USER` jumps to. The chain is replaced in one step, so a rule that iptables refuses leaves the old one in place, and the role checks that `compose_allowed_from` is a network before it writes anything. Every run writes the rule again and reports a change only when the rules in force differ afterwards, so a run that failed halfway, or a change made by hand, is put right by the next run. A systemd unit puts the rule back at every boot before Docker starts, and Docker requires that unit: if the rule cannot be written, Docker does not start and the port is not published at all. (`systemctl reload published-ports` runs the script again; a restart of the unit restarts Docker with it.) `-e compose_release=2` builds and starts another release, `-e compose_state=absent` removes the containers and keeps the volume, and `-e compose_remove_data=true` with it removes the volume too. `tests/compose-lab.sh` checks all of it against the running lab (9 checks, one of them a restart of the host).

**Patching.** `playbooks/patch.yml` installs every update the system offers (`apt` with `upgrade: dist`, `dnf` with `state: latest`) and restarts a server only when the system says a restart is waiting. `-e patch_reboot=always` restarts every server it reaches and `-e patch_reboot=never` none. Each play handles one server at a time and asks whether it is well before it goes on; a server that is not ends the whole run. The Vault server is in none of the three groups on purpose: this play installs the latest of everything, and Vault is installed at one named version. `tests/patch-lab.sh` checks it against the running lab (5 checks; it restarts every server several times and takes about four minutes when no updates are waiting).

**Without the lab.** `tests/stack-containers.sh` runs `stack.yml` and `release.yml` against four containers on the machine you are on: it needs Docker 28 or later and no VM. The containers run systemd, unprivileged, and get the lab's own `group_vars` through a link, so the roles run as they are. Only the firewall tasks are left out (`--skip-tags firewall`): a container has no firewall of its own worth testing, and the lab tests cover those. CI runs this test on every push, in the job `containers` of the workflow `stack`.

## Taking over a server that exists

The Adopt guide starts from a server nobody wrote down and ends with one that Terraform and Ansible both describe, without rebuilding it and without restarting it.

`scripts/adopt/hand-built-vm.ps1` (on the Hyper-V host) makes a VM with plain Hyper-V commands, outside Terraform, and `scripts/adopt/hand-built.sh` gives it a history: a web server, an edited package file, a password file, an account, a job in root's own crontab, a firewall, and one kernel setting typed at a prompt that no file holds. `scripts/adopt/vm-report.ps1` and `scripts/adopt/server-report.sh` then write down what is there, from the platform's side and from the inside. Both only read.

`terraform/environments/adopt/` has its own state, so nothing in it can plan a change to the lab's other VMs. `imports.tf` names the VM and its disk. The description of the two ships switched off, as `intranet.tf.example`: with only the import blocks in place, `terraform plan -generate-config-out=generated.tf` lets Terraform write a first draft of its own (161 lines, and it does not pass Terraform's own check), which is worth reading once. `cp intranet.tf.example intranet.tf` then switches the finished description on, and `terraform plan` shows what an apply would change before anything is changed. With this provider a change inside `network_adaptors` shuts the server down and starts it again, even though the plan calls it "update in-place": the description states the adapter's values as Hyper-V holds them for that reason, and the unit tests fail if one of those lines goes. `prevent_destroy` guards the VM and the disk.

`ansible/roles/intranet/` states what the report found, task by task, so that `ansible-playbook playbooks/intranet.yml --check --diff` reports no change for what is there already. Two tasks are tagged `decided-change` (the nightly job moves from root's crontab to a file, because Ansible's cron module only manages entries it marked itself). Two are tagged `found-later`: no report of files showed them, and a copy built from the role did. `copy.tf.example` builds that copy; `playbooks/server-report.yml` runs the report on every server of a group and keeps each one in `reports/` (`-e report_compare=true` for the form made for `diff`), and `playbooks/intranet-restore-drill.yml` brings the documents to the copy from the old server's own nightly backup, because data comes from a backup and not from code.

`scripts/adopt/drift-check.sh` runs `terraform plan -detailed-exitcode` and `ansible-playbook --check --diff` and exits 0 (as the code says), 1 (something differs) or 2 (a check could not run).

`tests/adopt-static.sh` checks the scripts without a host; CI runs it. `tests/adopt-lab.sh` checks all of it against the running lab (10 checks, about seven minutes). The inventory group `intranet` is not part of `linux`: the lab's other playbooks do not reach a server that was only just taken over.

## Vault

`ansible-playbook playbooks/vault.yml` installs Vault on the `vault_servers` host (open its API port first: `playbooks/base.yml --tags firewall --limit vault_servers`). Every policy, role definition and config the guide applies is under `vault/`; run the `vault` CLI from that directory on the control node with `VAULT_ADDR` pointing at the server. Generated material (CA certificates, agent credentials, `init.txt`, snapshots) goes to the gitignored `vault/local/`. `tests/vault-static.sh` smoke-tests all of it against a throwaway dev server; `tests/vault-lab.sh` checks the running lab. The role installs the Vault version named in `vault_server_version` (`ansible/roles/vault_server/defaults/main.yml`), the one the guide was recorded with, so a new release does not arrive unasked.

Example values in this repo use documentation addresses (`192.168.1.x`) and the hostname `hyperv-host`. Your own host, account and paths go in `terraform/environments/hyperv/terraform.tfvars` (gitignored); copy them from `terraform.tfvars.example`.

## License

MIT, see [LICENSE](LICENSE).
