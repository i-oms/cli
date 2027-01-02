## 5zm. The cloud tool (`tools/cloud/`)

Instances, firewall rules, storage, cost and identity at eleven providers, through the provider's own
program and its saved login. A sheet tool on `lib/rows.sh` (PROVIDERS, INSTANCES, NETWORK, STORAGE, COST,
IDENTITY). DNS belongs to `dns`; `O` opens it.

**A target is `PROVIDER[:PROFILE][@REGION|@all]`.** Without a profile it is the one the provider's
program uses now; with several and no current one the tool asks for the name. Every command names
profile, project or subscription, and region itself (`ID_args`), and variables that would override them
are unset (`PV_ENV`), so a switch in another terminal changes nothing here. Credentials that only stand
in variables are the profile `(environment)`. The target is always in the header; `prod_tgt` asks
`prod_set` with the names of profile and project (`prod=` patterns and `*prod*`), and then the target has
to be typed before a change.

**Who is contacted.** Opening the tool, `--list`, `--help` and `--check` without a target read local files
only: names of profiles, regions and projects; of a secret only that it is there. A sheet asks its
provider when it is opened. `--check` without a target exits 3; `CLOUD_TARGETS` names some for cron.
Cost is asked after a yes where the request is billed (AWS Cost Explorer); `CLOUD_PAID=1` is the yes
without a screen, and `--check` never asks for it.

**One file per provider** in `providers/`, sourced by `run.sh`, with the same hooks (the list is above
`PVS`). A provider file is mostly tables: `cl_cap` starts a command in the background (eight at a time,
75 seconds each), `cl_map` reads its JSON with `UT_FLAT_AWK` and picks fields by path. A new provider is
a file, its id in `PVS`, its program in `needs=`, and the copy list of `cli.sh` (`rt_files`) already has
`providers/*.sh`.

**What is not known is said.** An error, an answer that is cut short and a list with more pages than
the program hands over become a row (`not allowed`, `login refused`, `no answer`, `partly read`), the count
of the sheet becomes `?`, and `--check` reports unknown. A provider that cannot answer at all says
`not offered`. One region is read by default and the lists say so; `A` or `@all` reads every region.
`cl_map` wants the word `END` from awk: a parser that stops early is not an empty list.

**Rules open to everyone** (`0.0.0.0/0`, `::/0`, `*`, `Internet`) on a database or admin port are red, SSH
yellow. That the machine's own firewall lets it in too is said only when this machine is that
instance (cloud-init's instance id, compared with the provider's) and `firewall --list --json` says so.

**Changes: start, stop, reboot. Nothing else.** The instance is read again by its id before the
question and after it; another state stops it. The name has to be typed when something is lost (the
address, a local disk), and when the instance is this machine or the other end of the SSH session.

| Provider     | Stop is                 | What is said before                                                     |
| ------------ | ----------------------- | ----------------------------------------------------------------------- |
| AWS          | `stop-instances`        | address changes unless Elastic, instance store lost, auto scaling group |
| Google Cloud | `stop`                  | address changes unless reserved; with a local SSD it is refused         |
| Azure        | `vm deallocate`         | temporary disk lost, a dynamic address changes; `VM stopped` is billed  |
| DigitalOcean | `shutdown`              | still billed in full                                                    |
| Hetzner      | `shutdown`              | still billed in full                                                    |
| Oracle       | `SOFTSTOP`              | which shapes go on being billed                                         |
| Linode       | `shutdown`              | still billed in full                                                    |
| Vultr        | `stop`                  | still billed in full                                                    |
| Scaleway     | `stop` (power off)      | machine given back, a dynamic address changes                           |
| OpenStack    | `stop`                  | billing is up to the operator                                           |
| Alibaba      | `StopInstance` `KeepCharging` | still billed; economical mode is not used                         |

A reboot is soft where the provider has one. Google's is `reset`: the power is cut, and it says so.

**Traps.** The id of an Azure VM starts with `/`, and Git Bash would turn it into a path
(`MSYS2_ARG_CONV_EXCL`). `az disk list` wants a resource group since 2.94, so disks are read with
`az rest`. `openstack server list --long -c Properties` of client 10.8 shifts the columns: no `--long`.
`openstack` looks for `clouds.yaml` in the current folder first: `OS_CLIENT_CONFIG_FILE` is set. `oci`
prints nothing for an empty list (`PV_EMPTY`). `aliyun` writes colors into errors. `gcloud` may offer to
switch an API on: that question is turned off. Bash 3.2 cannot parse `case … )` inside `$( )`.

**How it was checked (2027-01-01). No real account was used.** Every CLI below was the real one, in a
container without a way out.

| Provider     | Program          | Answered by                                                          | Source of the answers and of the texts |
| ------------ | ---------------- | -------------------------------------------------------------------- | -------------------------------------- |
| AWS          | aws 2.44.11      | moto: instances, network, storage, month to date, start, stop, reboot. Stand-in `aws`: own / SSH instance, address, local disk, errors | docs.aws.amazon.com/cli/latest/reference |
| Google Cloud | gcloud 596.0.2   | mock server, all hooks                                               | docs.cloud.google.com/compute/docs/reference/rest/v1, …/compute/docs/instances/stop-start-instance |
| Azure        | az 2.94.1        | mock server, all hooks but the secrets of a service principal        | learn.microsoft.com/rest/api, …/azure/virtual-machines/states-billing |
| DigitalOcean | doctl 2.20.0     | mock server, all hooks                                               | docs.digitalocean.com/reference/api    |
| Hetzner      | hcloud 1.72.1    | mock server, all hooks                                               | docs.hetzner.cloud                     |
| Oracle       | oci 3.99.1       | mock server, all hooks with an API key; not a session token          | docs.oracle.com/iaas/api, …/Compute/Tasks/resource-billing-stopped-instances.htm |
| Linode       | linode-cli 5.72.0 | mock server, all hooks                                              | techdocs.akamai.com/linode-api, …/cloud-computing (billing) |
| Vultr        | vultr-cli 3.12.0 | mock server, all hooks                                               | www.vultr.com/api, docs.vultr.com/support/platform/billing |
| Scaleway     | scw 2.70.0       | mock server, all hooks; the list of buckets by moto                  | www.scaleway.com/en/developers/api; security groups after what the program itself accepts |
| OpenStack    | openstack 10.8.0 | mock server, all hooks                                               | docs.openstack.org/api-ref             |
| Alibaba      | aliyun 3.7.8     | mock server, all hooks                                               | www.alibabacloud.com/help/en/ecs       |

Never seen: a real account of any provider, the forecast, access keys and MFA of AWS (moto
refuses them), a second page except at DigitalOcean. The recorded answers give the same lists with
bash 3.2 + busybox awk and bash 5 + mawk. The screen was driven with tmux (cost, region, stop, reboot).

**Limits.** An instance without any firewall is not pointed out. Oracle: security lists are not joined
with instances, boot volumes are not read, 50 compartments at most. Who may read a Scaleway bucket is not
looked at; the buckets of Linode, Vultr, DigitalOcean, Hetzner and Alibaba are not listed, since their
program does not or needs more set up. At Google and Azure `public` looks at the bucket or account,
not at single objects. `CLOUD_BUCKETS` (25) buckets are looked at, the others say so. At most 100 (Oracle,
Vultr) or 200 (Alibaba) firewall groups are opened, with a line that says so. Vultr hands over 500 rows
at most and the tool says when there are more. The backups of a Linode need one call each: the
first 25 with the backup service are asked, and how many are left out or have it switched off is said. Hetzner, Google Cloud and OpenStack have no command for the
cost; Google, Azure, DigitalOcean, Hetzner, Vultr and OpenStack do not tell about MFA. Paused or shelved
OpenStack servers are not woken. An instance whose name starts with `-` is refused.
