#!/usr/bin/env bash
# ============================================================================
#  CLI TOOLBOX  (version = the vX.Y.Z release tag, see resolve_version)
#  One entry point for every tool under tools/.
#
#  Adding a tool:
#    tools/<name>/tool.conf   name=…  desc=…  entry=run.sh  [group=…]
#    tools/<name>/<entry>     executable (any language)
#  It then shows up in `./cli.sh list` and runs as `./cli.sh <name> [args…]`.
#
#  Keys   ↑↓ / j k  move      Enter / o  run      /  search
#         f find a text in every tool
#         s settings   L action log   R runbooks   U check updates   ? help   q  quit
#         @ open the toolbox on another machine (ssh)
#  Mouse  click row = select · click again = run · wheel = scroll
#  Config tools/<name>/tool.conf · settings.conf (UI prefs, saved by s)
#
#  Install  cli.sh install [--name N] [--bin DIR]   add a `toolbox` command
#  Remove   cli.sh uninstall [--name N] [--bin DIR]  and take it away again
#  Update   cli.sh update [TAG] [--check]           from the git remote
#
#  The TUI follows DESIGN.md (shared theme: palette, glyphs, geometry).
# ============================================================================
set -u

# Real directory of this script, following symlinks. `install` writes a shim
# rather than a link, but a hand-made symlink must still work: dirname of the
# link's path would point at the link's folder and find no tools/. macOS has no
# `readlink -f`, so walk the chain by hand and normalise with `cd -P`.
# Fork-free unless the path is a symlink (only `readlink` forks): every start
# paid three forks here before, about a second each on a busy Windows host.
self_dir() { # path -> SELF_DIR; 1 when its folder cannot be entered
	local p=$1 d t here=$PWD
	while [[ -L $p ]]; do
		t=$(readlink -- "$p" 2>/dev/null) || break
		if [[ $t != /* ]]; then
			d=${p%/*}
			[[ $d == "$p" ]] && d=.
			t=$d/$t
		fi
		p=$t
	done
	d=${p%/*}
	[[ $d == "$p" ]] && d=.
	[[ -n $d ]] || d=/
	# No way back into a deleted or closed starting folder: let the caller's
	# subshell fallback resolve it instead of leaving that folder for good.
	[[ -d $here && -x $here ]] || return 1
	CDPATH='' cd -P -- "$d" 2>/dev/null || return 1
	SELF_DIR=$PWD
	CDPATH='' cd -- "$here" 2>/dev/null
	return 0
}
SELF_DIR=""
if self_dir "${BASH_SOURCE[0]}"; then ROOT=$SELF_DIR; else ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd); fi
TOOLS_DIR="$ROOT/tools"
SETTINGS_FILE="$ROOT/settings.conf"

# Shared TUI runtime: palette, text helpers, settings, overlay box, key
# decoder and terminal lifecycle. Resolved from this script, never $PWD.
# See lib/tui.sh and DESIGN.md; nothing here may redefine its functions.
TUI_LIB="$ROOT/lib/tui.sh"
# shellcheck source=lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"

# One project version for the toolbox and every tool: the release tag, read
# from the `.toolbox-release` stamp without forking (resolve_version).
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT"

# The list/help commands work without the TUI; opening it needs the library.
require_lib() {
	[[ -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'cli: missing shared UI library: %s\n' "$TUI_LIB" >&2
	printf 'cli: the TUI needs the whole toolbox folder (lib/ next to cli.sh).\n' >&2
	exit 1
}

# The gate (lib/tui.sh) for what this script changes itself. 1 = a dry run or
# read-only mode stopped it; the caller then returns `cli_gate_rc`: 0 after a
# dry run (it did what was asked), 1 when read-only mode refused.
cli_gate() { # text
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		# `update` must still repair a copy without lib/. A mode that was asked
		# for, or a settings file that names one, stops it: nothing here reads them.
		[[ -z ${TOOLBOX_DRY:-}${TOOLBOX_READONLY:-} ]] || require_lib
		[[ ! -e $SETTINGS_FILE ]] || { [[ -r $SETTINGS_FILE ]] && ! grep -q readonly "$SETTINGS_FILE"; } || require_lib
		return 0
	fi
	load_settings
	gate "$1"
}
cli_gate_rc() { [[ ${GATE:-} == dry ]]; }

# --- Module metadata --------------------------------------------------------
# Read a tool.conf without executing it: name, desc, entry and group in one
# pass, into CF_NAME / CF_DESC / CF_ENTRY / CF_GROUP / CF_NEEDS (the first line of each
# key wins). group is normalized to the fixed set (system, network, dev,
# data) or `other` when missing or unknown. No subshells: the list is
# loaded on every start, also before `./cli.sh <tool>` dispatches, and a
# `$(…)` per key per tool was ~70 forks there.
conf_read() { # file
	local f=$1 k v
	CF_NAME="" CF_DESC="" CF_ENTRY="" CF_GROUP=other CF_NEEDS=""
	local hn=0 hd=0 he=0 hg=0 hs=0
	[[ -r $f ]] || return 0
	while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
		k=${k%$'\r'}
		v=${v%$'\r'}
		case $k in
		name) ((hn)) || CF_NAME=$v hn=1 ;;
		desc) ((hd)) || CF_DESC=$v hd=1 ;;
		entry) ((he)) || CF_ENTRY=$v he=1 ;;
		needs) ((hs)) || CF_NEEDS=$v hs=1 ;;
		group)
			((hg)) || {
				hg=1
				case $v in
				system | network | dev | data) CF_GROUP=$v ;;
				*) CF_GROUP=other ;;
				esac
			}
			;;
		esac
	done <"$f"
	return 0
}

load_tools() {
	T_NAMES=()
	T_LABELS=()
	T_DESCS=()
	T_DIRS=()
	T_ENTRIES=()
	T_GROUPS=()
	T_NEEDS=()
	T_OK=()
	local d n entry
	for d in "$TOOLS_DIR"/*/; do
		[[ -f ${d}tool.conf ]] || continue
		d=${d%/}
		n=${d##*/}
		conf_read "$d/tool.conf"
		entry=${CF_ENTRY:-run.sh}
		T_NAMES+=("$n")
		T_DIRS+=("$d")
		T_LABELS+=("$CF_NAME")
		T_DESCS+=("$CF_DESC")
		T_ENTRIES+=("$entry")
		T_GROUPS+=("${CF_GROUP:-other}")
		T_NEEDS+=("$CF_NEEDS")
		if [[ -f $d/$entry ]]; then T_OK+=(1); else T_OK+=(0); fi
	done
	TOTAL=${#T_NAMES[@]}
}
load_tools

build_list() {
	F_IDX=()
	F_NAMES=()
	F_LABELS=()
	F_DESCS=()
	F_OK=()
	local i hay q=$QUERY nocase=0
	# Bash 3.2 treats "${arr[@]}" on an empty array as unbound under set -u.
	if ((TOTAL == 0)); then
		COUNT=0
		SEL=0
		OFF=0
		return 0
	fi
	# Bash 3.2 has no lowercase expansion; nocasematch gives the same
	# case-insensitive search and is restored right after the loop.
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	for i in "${!T_NAMES[@]}"; do
		hay="${T_NAMES[$i]} ${T_LABELS[$i]} ${T_DESCS[$i]}"
		[[ -n $q && $hay != *"$q"* ]] && continue
		if [[ -z $q && $GTAB != all && ${T_GROUPS[$i]:-other} != "$GTAB" ]]; then continue; fi
		F_IDX+=("$i")
		F_NAMES+=("${T_NAMES[$i]}")
		F_LABELS+=("${T_LABELS[$i]}")
		F_DESCS+=("${T_DESCS[$i]}")
		F_OK+=("${T_OK[$i]}")
	done
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_NAMES[@]}
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

usage() {
	cat <<'EOF'
Usage: ./cli.sh <command> [args...]

  list [--json]     list the available tools
  <tool> [args...]  run a tool, passing all arguments through
  @HOST [tool] ...  the same on a machine you can ssh to (@a,b: several hosts,
                    with --list or --check); @HOST --clean removes the copy
  install           add a `toolbox` command to a directory on PATH
  uninstall         remove that command
  update [REF]      fast-forward to the latest version tag (--check: dry run)
  doctor [TOOL]     which programs each tool needs, found or missing
  notify            channels for alerts (chat, phone, mail): list, add, test
  find TEXT [TOOL]  search the lists of every tool (a port, a name, an address)
  report            describe this machine (--md, --html), or --diff: what changed
  export FILE       write your own settings to one archive (.tar.gz)
  import FILE       take such an archive in: shows each change and asks
  log [N]           the last N commands the toolbox ran for you (default 30)
  runbook           lists of steps walked one by one: list, show, run, trust
  completion SHELL  print the Tab completion line for bash or zsh
  version           print the version
  help              show this help

Options for every command and tool:
  --dry-run         show and log each change without making it
  --read-only       refuse every change (always: readonly=1 in settings.conf)

With no arguments in a terminal, the interactive toolbox opens.
Tools live in tools/<name>/ and are described by tool.conf.
EOF
}

cmd_list() {
	local i nw=4 lw=4 gw=5 g
	if ((${#T_NAMES[@]} == 0)); then
		printf '\n  No tools yet.\n'
		printf '  Create tools/<name>/tool.conf (name, desc, entry[, group]) and its entry script.\n\n'
		return 0
	fi
	for i in "${!T_NAMES[@]}"; do
		((${#T_NAMES[$i]} > nw)) && nw=${#T_NAMES[$i]}
		((${#T_LABELS[$i]} > lw)) && lw=${#T_LABELS[$i]}
		g=${T_GROUPS[$i]:-other}
		((${#g} > gw)) && gw=${#g}
	done
	printf '\n  CLI TOOLBOX   %s\n\n' "$ROOT"
	printf '  %-*s  %-*s  %-*s  %s\n' "$nw" "TOOL" "$lw" "NAME" "$gw" "GROUP" "DESCRIPTION"
	printf '  %-*s  %-*s  %-*s  %s\n' "$nw" "----" "$lw" "----" "$gw" "-----" "-----------"
	for i in "${!T_NAMES[@]}"; do
		printf '  %-*s  %-*s  %-*s  %s\n' "$nw" "${T_NAMES[$i]}" "$lw" "${T_LABELS[$i]}" "$gw" "${T_GROUPS[$i]:-other}" "${T_DESCS[$i]}"
	done
	printf '\n  Run one with: ./cli.sh <tool> [args...]\n\n'
}

need_util() { # lib/util.sh for the JSON writer
	[[ -n ${_UT_LIB_LOADED:-} ]] && return 0
	# shellcheck source=lib/util.sh
	[[ -r $ROOT/lib/util.sh ]] && . "$ROOT/lib/util.sh"
	[[ -n ${_UT_LIB_LOADED:-} ]] && return 0
	printf 'cli: missing shared library: %s\n' "$ROOT/lib/util.sh" >&2
	return 1
}

cmd_list_json() { # list --json
	local i
	need_util || return 1
	js_open toolbox
	js_val toolbox_version "$TOOLBOX_VERSION" folder "$ROOT"
	js_table tools
	for ((i = 0; i < ${#T_NAMES[@]}; i++)); do
		js_row command "${T_NAMES[$i]}" name "${T_LABELS[$i]}" group "${T_GROUPS[$i]:-other}" \
			description "${T_DESCS[$i]}" entry_found? "${T_OK[$i]}"
	done
	js_close
}

# --- doctor -----------------------------------------------------------------
# A tool's `needs=` is a list of words. "a|b" = one of them is enough; a leading
# "?" = optional; a trailing "@linux", "@macos" or "@windows" = only there.
need_check() { # word OS -> ND_ST (ok / missing / optional / skip), ND_TXT
	local w=$1 os=$2 opt=0 a IFS='|'
	[[ $w == \?* ]] && opt=1 w=${w#\?}
	if [[ $w == *@* ]]; then
		if [[ ${w##*@} != "$os" ]]; then
			ND_ST=skip ND_TXT=""
			return 0
		fi
		w=${w%@*}
	fi
	for a in $w; do
		if command -v "$a" >/dev/null 2>&1; then
			ND_ST=ok ND_TXT=$a
			return 0
		fi
	done
	ND_ST=missing ND_TXT=${w//|/ or }
	((opt)) && ND_ST=optional
	return 0
}

doctor_box() { # the toolbox itself; 1 when something is wrong
	local rc=0 sz=""
	detect_os
	detect_colors
	printf '\n  CLI TOOLBOX %s   %s\n\n' "$TOOLBOX_VERSION" "$ROOT"
	printf '  %-10s %s (%s)\n' system "$OS_NAME" "$SHELL_NAME"
	printf '  %-10s %s\n' bash "$BASH_VERSION"
	[[ -t 0 ]] && sz=$(stty size 2>/dev/null)
	if [[ $sz == *" "* ]]; then
		printf '  %-10s %s x %s%s\n' terminal "${sz#* }" "${sz% *}" \
			"$( ((${sz#* } < 40 || ${sz% *} < 8)) && printf '  too small: the interface needs 40 x 8')"
	else
		printf '  %-10s none (no interactive interface here)\n' terminal
	fi
	printf '  %-10s %s\n' colours "$(if ((TC)); then echo 24-bit; elif ((C256)); then echo 256; else echo 16; fi)"
	if [[ -w $ROOT ]]; then
		printf '  %-10s can be saved\n' settings
	else
		printf '  %-10s cannot be saved: no write access to %s\n' settings "$ROOT"
		rc=1
	fi
	doctor_state || rc=1
	return $rc
}

doctor_state() { # really write in state/ and the tools' state folders; 1 = one of them refuses
	local d f n=0 bad=""
	local -a made=()
	# A folder that is not there yet is made by the first tool that needs it.
	for d in "$ROOT/state" "$TOOLS_DIR"/*/state; do
		[[ -d $d ]] || continue
		n=$((n + 1)) f=$d/.doctor.$$
		if (printf x >"$f") 2>/dev/null; then made+=("$f"); else
			bad+="${bad:+, }${d#"$ROOT/"}"
			[[ -e $f ]] && made+=("$f") # a full disk leaves an empty file
		fi
	done
	((${#made[@]})) && rm -f -- "${made[@]}"
	if [[ -n $bad ]]; then
		printf '  %-10s cannot be written: %s (read-only, a full disk, or made by another account)\n' state "$bad"
		return 1
	elif ((n)); then
		printf '  %-10s can be written (%s folder%s)\n' state "$n" "$( ((n == 1)) || echo s)"
	elif [[ -w $ROOT ]]; then printf '  %-10s no folder yet\n' state; fi
	return 0
}

# Package names that differ from the command, one row per command:
# command|apt|dnf|apk|pacman|zypper|brew|winget ("-" = look it up yourself: apt
# names must exist in Debian stable, oldstable and Ubuntu LTS, since one unknown
# name stops the whole line). What comes with a system has no row.
DOCTOR_PKGS='
npm|npm|npm|npm|npm|-|node|OpenJS.NodeJS.LTS
node|nodejs|nodejs|nodejs|nodejs|-|node|OpenJS.NodeJS.LTS
rsync|rsync|rsync|rsync|rsync|rsync|rsync|-
docker|docker.io|-|docker|docker|docker|-|Docker.DockerDesktop
psql|postgresql-client|postgresql|postgresql-client|postgresql-libs|postgresql|-|-
pg_dump|postgresql-client|postgresql|postgresql-client|postgresql-libs|postgresql|-|-
pg_dumpall|postgresql-client|postgresql|postgresql-client|postgresql-libs|postgresql|-|-
mongosh|-|-|-|-|-|mongosh|MongoDB.Shell
mongodump|-|-|mongodb-tools|-|-|-|MongoDB.DatabaseTools
mongorestore|-|-|mongodb-tools|-|-|-|MongoDB.DatabaseTools
sqlcmd|-|-|-|-|-|sqlcmd|Microsoft.Sqlcmd
mysqldump|mariadb-client|mariadb|mariadb-client|mariadb-clients|mariadb-client|mariadb|-
sqlite3|sqlite3|sqlite|sqlite|sqlite|sqlite3|sqlite|SQLite.SQLite
redis-cli|redis-tools|-|redis|-|redis|redis|-
crontab|cron|cronie|-|cronie|cronie|-|-
zip|zip|zip|zip|zip|zip|zip|-
unzip|unzip|unzip|unzip|unzip|unzip|unzip|-
ufw|ufw|-|ufw|ufw|-|-|-
firewall-cmd|firewalld|firewalld|-|firewalld|firewalld|-|-
git|git|git|git|git|git|git|Git.Git
curl|curl|curl|curl|curl|curl|curl|cURL.cURL
openssl|openssl|openssl|openssl|openssl|openssl|-|-
tar|tar|tar|tar|tar|tar|-|-
gzip|gzip|gzip|gzip|gzip|gzip|-|-
ping|iputils-ping|iputils|iputils|iputils|iputils|-|-
ip|iproute2|iproute|iproute2|iproute2|iproute2|-|-
ss|iproute2|iproute|iproute2|iproute2|iproute2|-|-
nslookup|bind9-dnsutils|bind-utils|bind-tools|bind|bind-utils|-|-
traceroute|traceroute|traceroute|-|traceroute|traceroute|-|-
nginx|nginx|nginx|nginx|nginx|nginx|nginx|nginxinc.nginx
ps|procps|procps-ng|procps|procps-ng|procps|-|-
gh|gh|gh|github-cli|github-cli|gh|gh|GitHub.cli
ssh|openssh-client|openssh-clients|openssh|openssh|openssh-clients|-|-
ssh-keygen|openssh-client|openssh-clients|openssh|openssh|openssh-clients|-|-
ssh-add|openssh-client|openssh-clients|openssh|openssh|openssh-clients|-|-
certbot|certbot|certbot|certbot|certbot|-|certbot|EFF.Certbot
visudo|sudo|sudo|sudo|sudo|sudo|-|-
useradd|passwd|shadow-utils|shadow|shadow|shadow|-|-
wg|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|WireGuard.WireGuard
wg-quick|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|wireguard-tools|WireGuard.WireGuard
awk|mawk|gawk|gawk|gawk|gawk|gawk|-
acme.sh|-|-|acme.sh|acme.sh|-|acme.sh|-
apachectl|apache2|httpd|apache2|apache|apache2|httpd|-
caddy|caddy|caddy|caddy|caddy|caddy|caddy|CaddyServer.Caddy
haproxy|haproxy|haproxy|haproxy|haproxy|haproxy|haproxy|-
traefik|-|-|traefik|traefik|traefik|traefik|-
socat|socat|socat|socat|socat|socat|socat|-
nc|netcat-openbsd|nmap-ncat|netcat-openbsd|openbsd-netcat|netcat-openbsd|netcat|-
mysql|default-mysql-client|mysql|mysql-client|mariadb-clients|mariadb-client|mysql-client|-
mariadb|mariadb-client|mariadb|mariadb-client|mariadb-clients|mariadb-client|mariadb|-
mariadb-dump|mariadb-client|mariadb|mariadb-client|mariadb-clients|mariadb-client|mariadb|-
lsof|lsof|lsof|lsof|lsof|lsof|-|-
netstat|net-tools|net-tools|net-tools|net-tools|net-tools-deprecated|-|-
ifconfig|net-tools|net-tools|net-tools|net-tools|net-tools-deprecated|-|-
dig|bind9-dnsutils|bind-utils|bind-tools|bind|bind-utils|bind|-
wget|wget|wget2-wget|wget|wget|wget|wget|JernejSimoncic.Wget
tcpdump|tcpdump|tcpdump|tcpdump|tcpdump|tcpdump|-|-
iperf3|iperf3|iperf3|iperf3|iperf3|iperf|iperf3|ar51an.iPerf3
iptables|iptables|iptables-nft|iptables|iptables|iptables|-|-
nft|nftables|nftables|nftables|nftables|nftables|-|-
gpg|gnupg|gnupg2|gnupg|gnupg|gpg2|gnupg|GnuPG.GnuPG
age|age|age|age|age|age|age|FiloSottile.age
rclone|rclone|rclone|rclone|rclone|rclone|rclone|Rclone.Rclone
restic|restic|restic|restic|restic|restic|restic|restic.restic
borg|borgbackup|borgbackup|borgbackup|borg|borgbackup|borgbackup|-
bsdtar|libarchive-tools|bsdtar|libarchive-tools|libarchive|bsdtar|-|-
git-lfs|git-lfs|git-lfs|git-lfs|git-lfs|git-lfs|git-lfs|GitHub.GitLFS
glab|-|glab|glab|glab|glab|glab|GLab.GLab
trivy|-|trivy|-|trivy|trivy|trivy|AquaSecurity.Trivy
grype|-|grype|grype|-|grype|grype|Anchore.Grype
gitleaks|-|gitleaks|-|gitleaks|gitleaks|gitleaks|Gitleaks.Gitleaks
trufflehog|-|-|-|-|trufflehog|trufflehog|-
sops|-|-|sops|sops|sops|sops|SecretsOPerationS.SOPS
pass|pass|pass|pass|pass|password-store|pass|-
vault|-|-|-|vault|-|-|Hashicorp.Vault
podman|podman|podman|podman|podman|podman|podman|RedHat.Podman
kubectl|-|-|kubectl|kubectl|kubernetes-client|kubernetes-cli|Kubernetes.kubectl
virsh|libvirt-clients|libvirt-client|libvirt-client|libvirt|libvirt-client|libvirt|-
virt-clone|virtinst|virt-install|virt-install|virt-install|virt-install|virt-manager|-
incus|-|incus|incus|incus|incus-cli|incus|-
lxc|-|-|-|lxd|-|lxc|-
multipass|-|-|-|-|-|multipass|Canonical.Multipass
openvpn|openvpn|openvpn|openvpn|openvpn|openvpn|openvpn|OpenVPNTechnologies.OpenVPN
swanctl|strongswan-swanctl|strongswan|strongswan|strongswan|strongswan|strongswan|-
tailscale|-|tailscale|tailscale|tailscale|tailscale|tailscale|Tailscale.Tailscale
qrencode|qrencode|qrencode|libqrencode-tools|qrencode|qrencode|qrencode|-
rabbitmqctl|rabbitmq-server|rabbitmq-server|rabbitmq-server|rabbitmq|rabbitmq-server|rabbitmq|-
nats|-|-|-|-|-|nats-io/nats-tools/nats|-
postfix|postfix|postfix|postfix|postfix|postfix|-|-
exim|exim4|exim|exim|exim|exim|exim|-
opendkim|opendkim|opendkim|opendkim|opendkim|opendkim|-|-
supervisorctl|supervisor|supervisor|supervisor|supervisor|supervisor|supervisor|-
logrotate|logrotate|logrotate|logrotate|logrotate|logrotate|logrotate|-
aws|-|awscli2|aws-cli|aws-cli|aws-cli|awscli|Amazon.AWSCLI
gcloud|-|-|-|google-cloud-cli|-|gcloud-cli|Google.CloudSDK
az|-|azure-cli|-|azure-cli|azure-cli|-|Microsoft.AzureCLI
doctl|-|doctl|doctl|doctl|-|doctl|DigitalOcean.Doctl
hcloud|hcloud-cli|hcloud|hcloud|hcloud|hcloud-cli|hcloud|HetznerCloud.CLI
oci|-|oci-cli|oci-cli|-|oci-cli|oci-cli|Oracle.OCI-CLI
linode-cli|-|-|-|-|-|linode-cli|-
vultr-cli|-|vultr-cli|-|vultr-cli|-|vultr-cli|Vultr.CLI
scw|-|-|scaleway-cli|scaleway-cli|-|scw|Scaleway.cli
openstack|python3-openstackclient|python3-openstackclient|-|python-openstackclient|-|openstackclient|-
chronyc|chrony|chrony|chrony|chrony|chrony|-|-
sysctl|procps|procps-ng|procps|procps-ng|procps|-|-
dmidecode|dmidecode|dmidecode|dmidecode|dmidecode|dmidecode|-|-
sensors|lm-sensors|lm_sensors|lm-sensors|lm_sensors|sensors|-|-
lsblk|util-linux|util-linux|lsblk|util-linux|util-linux|-|-
findmnt|util-linux|util-linux|findmnt|util-linux|util-linux|-|-
fstrim|util-linux|util-linux|fstrim|util-linux|util-linux|-|-
smartctl|smartmontools|smartmontools|smartmontools|smartmontools|smartmontools|smartmontools|smartmontools.smartmontools
lvs|lvm2|lvm2|lvm2|lvm2|lvm2|-|-
zpool|-|-|zfs|-|-|-|-
btrfs|btrfs-progs|btrfs-progs|btrfs-progs|btrfs-progs|btrfsprogs|-|-
growpart|cloud-guest-utils|cloud-utils-growpart|cloud-utils-growpart|cloud-guest-utils|growpart|-|-
mount.nfs|nfs-common|nfs-utils|nfs-utils|nfs-utils|nfs-client|-|-
sshd|openssh-server|openssh-server|openssh-server|openssh|openssh-server|-|-
fail2ban-client|fail2ban|fail2ban|fail2ban|fail2ban|fail2ban|fail2ban|-
cscli|crowdsec|-|-|-|-|-|-
aa-enforce|apparmor-utils|-|apparmor-utils|apparmor|apparmor-utils|-|-
auditctl|auditd|audit|audit|audit|audit-rules|-|-
aide|aide|aide|-|-|aide|aide|-
rkhunter|rkhunter|rkhunter|-|rkhunter|-|rkhunter|-
chkrootkit|chkrootkit|chkrootkit|-|-|-|-|-
'
doctor_mgr() { # -> DM_N (column in DOCTOR_PKGS, 0 = no known package manager), DM_CMD
	local r k=0 su=""
	DM_N=0 DM_CMD=""
	((EUID)) && command -v sudo >/dev/null 2>&1 && su="sudo "
	for r in "apt-get|${su}apt-get install" "dnf|${su}dnf install" "apk|${su}apk add" "pacman|${su}pacman -S" \
		"zypper|${su}zypper install" "brew|brew install" "winget|winget install -e --id"; do
		k=$((k + 1))
		command -v "${r%%|*}" >/dev/null 2>&1 || continue
		DM_N=$k DM_CMD=${r#*|}
		return 0
	done
}
doctor_mgr_line() { # label packages : the command to type; winget takes one package at a time
	local w
	[[ $2 == " " ]] && return 0
	if ((DM_N != 7)); then
		printf '  %-10s %s%s\n' "$1" "$DM_CMD" "${2% }"
		return 0
	fi
	for w in $2; do printf '  %-10s %s %s\n' "$1" "$DM_CMD" "$w"; done
}
doctor_pkg() { # needs word ("?a|b@os") -> DP, the package of its first known command ("" = none)
	local a line w=${1#\?} IFS='|'
	local -a f
	DP=""
	((DM_N)) || return 0
	for a in ${w%@*}; do
		while read -r line; do
			[[ $line == "$a|"* ]] || continue
			read -r -a f <<<"$line"
			[[ ${f[$DM_N]} == - ]] || DP=${f[$DM_N]}
			break
		done <<<"$DOCTOR_PKGS"
		[[ -n $DP ]] && return 0
	done
	return 0
}
cmd_doctor() { # [TOOL]
	local only=${1:-} i w os rc=0 seen=0 have miss opt st p_miss=" " p_opt=" "
	if [[ $only == -* ]] || (($# > 1)); then
		printf 'Usage: ./cli.sh doctor [TOOL]\n' >&2
		return 2
	fi
	if [[ -n $only && ! -f $TOOLS_DIR/$only/tool.conf ]]; then
		printf 'cli: unknown tool: %s\n' "$only" >&2
		return 2
	fi
	require_lib
	doctor_box || rc=1
	doctor_mgr
	case $OS_NAME in macOS) os=macos ;; Windows) os=windows ;; *) os=linux ;; esac
	printf '\n  %-10s %-8s %-46s %s\n' TOOL STATE 'FOUND ON PATH' MISSING
	printf '  %-10s %-8s %-46s %s\n' ---- ----- ------------- -------
	set -f # "?curl" is a word here, not a file name pattern
	for ((i = 0; i < ${#T_NAMES[@]}; i++)); do
		[[ -n $only && ${T_NAMES[$i]} != "$only" ]] && continue
		have="" miss="" opt="" seen=0
		for w in ${T_NEEDS[$i]}; do
			need_check "$w" "$os"
			[[ $ND_ST == skip ]] && continue
			seen=1
			case $ND_ST in
			ok) have+="${have:+, }$ND_TXT" ;;
			missing) miss+="${miss:+, }$ND_TXT" ;;
			*) opt+="${opt:+, }$ND_TXT (optional)" ;;
			esac
			[[ $ND_ST == ok ]] && continue
			doctor_pkg "$w"
			[[ -z $DP || $p_miss == *" $DP "* ]] && continue
			if [[ $ND_ST == missing ]]; then p_miss+="$DP " p_opt=${p_opt/ $DP / }; elif [[ $p_opt != *" $DP "* ]]; then p_opt+="$DP "; fi
		done
		st=ok
		[[ -n $miss ]] && st=missing
		# Words, but none for this system: the tool belongs to another one.
		((seen)) || [[ -z ${T_NEEDS[$i]} ]] || st=n/a
		((T_OK[i])) || st=broken miss="its entry script${miss:+, $miss}" rc=1
		[[ -n $opt ]] && miss+="${miss:+, }$opt"
		printf '  %-10s %-8s %-46s %s\n' "${T_NAMES[$i]}" "$st" "${have:--}" "${miss:--}"
	done
	set +f
	printf '\n'
	doctor_mgr_line "to install" "$p_miss"
	doctor_mgr_line optional "$p_opt"
	[[ -n $only || $p_miss$p_opt == "  " ]] || printf '  %-10s %s\n' "" "take what you use; ./cli.sh doctor TOOL names the packages of one tool"
	printf '  Everything else: docs/tools.md, "What each tool needs".\n\n'
	return $rc
}

# --- notify -----------------------------------------------------------------
notify_usage() {
	cat <<'EOF'
Usage: ./cli.sh notify [list]
       ./cli.sh notify add NAME KIND [OPTION...]     asks for the target
       ./cli.sh notify test NAME
       ./cli.sh notify send NAME TITLE [LEVEL]       the message on stdin
       ./cli.sh notify remove NAME [--yes]

  KIND    ntfy slack discord teams webhook mail command
  LEVEL   ok info warn crit
  OPTION  min=warn     send only this level and above
          quiet=15     minutes before the same title is sent again (0: always)
          token=ask    ntfy, webhook: ask for an access token too
  The target (a web address, a mail address or a command) is a secret, so it
  is never an argument: it is asked for, or read from stdin.
EOF
}

notify_secret() { # var prompt : hidden from a terminal, else a line of stdin
	local v=""
	if [[ -t 0 ]]; then
		ask_secret v "$2"
	else IFS= read -r v || [[ -n $v ]] || v=""; fi
	printf -v "$1" '%s' "${v%$'\r'}"
}

notify_open() { # the libraries and the channels -> NT_* ; 1 = said why not
	need_util || return 1
	# shellcheck source=lib/notify.sh
	. "$ROOT/lib/notify.sh" || return 1
	nt_init "$ROOT"
	nt_load && return 0
	printf 'notify: %s\n' "$NT_ERR" >&2
	return 1
}

notify_name_ok() { # name : free and well formed, else NT_ERR ; 2 = malformed
	NT_ERR="a name is letters, digits, dot, dash and underscore"
	[[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 2
	NT_ERR="$1 exists already; remove it first"
	! nt_find "$1"
}

notify_put() { # name kind options target : add a checked channel to notify.conf
	NT_NAME+=("$1") NT_KIND+=("$2") NT_OPT+=("$3") NT_TGT+=("$4")
	if ! nt_save; then
		printf 'notify: %s\n' "$NT_ERR" >&2
		return 1
	fi
	act_log 0 "notify add $1 $2"
	printf 'Saved. Try it with: ./cli.sh notify test %s\n' "$1"
}

cmd_notify() { # [list | add | test | send | remove] ...
	local sub=${1:-list} name=${2:-} i rc opt="" w tgt tok body
	case $sub in
	-h | --help | help)
		notify_usage
		return 0
		;;
	list) (($# < 2)) || sub="" ;;
	add) (($# > 2)) || sub="" ;;
	test) (($# == 2)) || sub="" ;;
	remove) (($# == 2)) || [[ $# == 3 && $3 == --yes ]] || sub="" ;;
	send) (($# == 3 || $# == 4)) || sub="" ;;
	*) sub="" ;;
	esac
	if [[ -z $sub ]]; then
		notify_usage >&2
		return 2
	fi
	require_lib
	notify_open || return 1
	if [[ $sub != list && $sub != add ]] && ! nt_find "$name"; then
		printf 'notify: no channel named %s\n' "$name" >&2
		return 2
	fi
	case $sub in
	list)
		if ((${#NT_NAME[@]} == 0)); then
			printf '\n  No channels yet. Add one with: ./cli.sh notify add NAME KIND\n\n'
			return 0
		fi
		printf '\n  %-16s %-8s %-22s %s\n' NAME KIND OPTIONS TARGET
		for ((i = 0; i < ${#NT_NAME[@]}; i++)); do
			nt_show "$i"
			opt=""
			for w in ${NT_OPT[$i]}; do
				[[ $w == token=* ]] && w="token=***"
				opt+="${opt:+ }$w"
			done
			printf '  %-16s %-8s %-22s %s\n' "${NT_NAME[$i]}" "${NT_KIND[$i]}" "${opt:--}" "$NT_SH"
		done
		printf '\n'
		;;
	add)
		notify_name_ok "$name" || {
			rc=$?
			printf 'notify: %s\n' "$NT_ERR" >&2
			return $rc
		}
		case " $NT_KINDS " in *" $3 "*) ;; *)
			printf 'notify: unknown kind; one of: %s\n' "$NT_KINDS" >&2
			return 2
			;;
		esac
		tok=0
		for w in "${@:4}"; do
			case $w in
			token=ask)
				tok=1
				continue
				;;
			token=*)
				printf 'notify: a token is not an argument; use token=ask\n' >&2
				return 2
				;;
			esac
			opt+="${opt:+ }$w"
		done
		case $3 in
		mail) w="Mail address" ;;
		command) w="Command (gets the message on stdin)" ;;
		*) w="Web address" ;;
		esac
		cli_gate "add the channel $name to notify.conf" || {
			cli_gate_rc
			return
		}
		notify_secret tgt "  $w: "
		if ((tok)); then
			notify_secret w "  Access token: "
			opt+="${opt:+ }token=$w"
		fi
		if ! nt_check "$3" "$tgt" "$opt"; then
			printf 'notify: %s\n' "$NT_ERR" >&2
			return 2
		fi
		notify_put "$name" "$3" "$opt" "$tgt" || return
		;;
	remove)
		cli_gate "remove the channel $name" || {
			cli_gate_rc
			return
		}
		if [[ ${3:-} != --yes ]]; then
			if [[ ! -t 0 ]]; then
				printf 'notify: add --yes to remove %s without a terminal\n' "$name" >&2
				return 1
			fi
			confirm_yes "  Remove the channel $name? [y/N] " || return 1
		fi
		i=$NT_I
		NT_NAME[i]="" # nt_save skips it
		if ! nt_save; then
			printf 'notify: %s\n' "$NT_ERR" >&2
			return 1
		fi
		act_log 0 "notify remove $name"
		printf 'Removed %s.\n' "$name"
		;;
	test | send)
		# Read-only mode still sends: an alert changes nothing on this machine.
		load_settings
		[[ $GATE != dry ]] || gate "send a message to $name" || return 0
		if [[ $sub == test ]]; then
			nt_send "$name" "Test from ${HOSTNAME:-the toolbox}" "The channel $name works." info force
		else
			case ${4:-info} in ok | info | warn | crit) ;; *)
				notify_usage >&2
				return 2
				;;
			esac
			body=""
			[[ -t 0 ]] || body=$(cat)
			nt_send "$name" "$3" "$body" "${4:-info}"
		fi
		rc=$?
		case $rc in
		0) printf 'Sent to %s.\n' "$name" ;;
		3)
			printf 'Held back: below min=, or the same title was sent a moment ago.\n'
			rc=0
			;;
		*) printf 'notify: %s\n' "$NT_ERR" >&2 ;;
		esac
		return $rc
		;;
	esac
}

# The Notify row of the toolbox settings: the same work on an action screen.
notify_row() { # -> SET_XVAL, what the settings row says
	SET_XVAL=("not readable")
	notify_open 2>/dev/null || return 0
	case ${#NT_NAME[@]} in
	0) SET_XVAL=(none) ;;
	1) SET_XVAL=("1 channel") ;;
	*) SET_XVAL=("${#NT_NAME[@]} channels") ;;
	esac
}

nf_live() { # the fields that do not apply are hidden
	local add=0 v
	[[ $act == add ]] && add=1
	form_off ch $add
	for v in name kind tgt min quiet; do form_off "$v" $((1 - add)); done
	[[ $kind == ntfy || $kind == webhook ]] || add=0
	form_off tok $((1 - add))
}

nf_check() { # -> opt, the options of the new channel
	[[ $act == add ]] || return 0
	notify_name_ok "$name" || {
		form_bad name "$NT_ERR"
		return 1
	}
	nt_check "$kind" "$tgt" "" || {
		form_bad tgt "$NT_ERR"
		return 1
	}
	[[ $quiet =~ ^[0-9]{1,5}$ ]] || {
		form_bad quiet "minutes, 0 to 99999"
		return 1
	}
	opt="min=$min quiet=$quiet"
	[[ $kind == ntfy || $kind == webhook ]] || return 0
	[[ -z $tok ]] && return 0
	[[ $tok != *[[:space:]]* ]] && nt_check "$kind" "$tgt" "token=$tok" || {
		form_bad tok "a character a token cannot have"
		return 1
	}
	opt+=" token=$tok"
}

notify_screen() { # Enter on the Notify row
	local act=add ch="" name="" kind="" tgt="" min="" quiet="" tok="" opt="" names i rc
	stamping=0 # term_open stops run_tui's background jobs
	UPD_CHECKING=0
	UPD_MANUAL=0
	term_open "Notify channels"
	if ! notify_open; then
		term_close "channels not readable" "$RE"
		return
	fi
	names=""
	for ((i = 0; i < ${#NT_NAME[@]}; i++)); do names+="${names:+|}${NT_NAME[$i]}"; done
	cmd_notify list
	form_new
	form_add act "do" pick "" "" "add${names:+|test|remove}"
	form_add ch "channel" pick "" "" "$names"
	form_add name "name" text "" "letters, digits, dot, dash, underscore"
	form_add kind "kind" pick "" "" "${NT_KINDS// /|}"
	form_add tgt "target" secret "" "web address, mail address or command; hidden, it is a secret"
	form_add min "from level" pick ok "send this level and above" "ok|info|warn|crit"
	form_add quiet "quiet" text 15 "minutes before the same title is sent again, 0 = always"
	form_add tok "token" secret "" "access token, when the server wants one; hidden"
	form_run Continue nf_check nf_live || {
		term_close "unchanged"
		return
	}
	case $act in
	add)
		cli_gate "add the channel $name to notify.conf" && notify_put "$name" "$kind" "$opt" "$tgt"
		;;
	*) cmd_notify "$act" "$ch" ;;
	esac
	rc=$?
	case $act:$rc in
	add:0) term_close "$name added" "$GR" ;;
	test:0) term_close "sent to $ch" "$GR" ;;
	remove:0) term_close "$ch removed" "$GR" ;;
	remove:*) term_close "$ch not removed" "$YE" ;;
	*) term_close "$act failed" "$RE" ;;
	esac
	notify_row
}

cmd_log() { # [N] : the newest N lines of the action log (lib/tui.sh act_log)
	local n=${1:-30} f d tool rc text
	if [[ ! $n =~ ^[1-9][0-9]{0,5}$ ]]; then
		printf 'Usage: ./cli.sh log [N]\n' >&2
		return 2
	fi
	require_lib
	f=$ACT_LOGF
	if [[ ! -s $f ]]; then
		printf '\n  No actions recorded yet.\n\n'
		return 0
	fi
	printf '\n  %-19s  %-9s  %4s  %s\n' "WHEN" "TOOL" "EXIT" "COMMAND"
	printf '  %-19s  %-9s  %4s  %s\n' "----" "----" "----" "-------"
	tail -n "$n" "$f" 2>/dev/null | while IFS='|' read -r d tool rc text; do
		ctl_clean text "$d|$tool|$rc|$text" # the file can be edited by hand
		IFS='|' read -r d tool rc text <<<"$text"
		printf '  %-19s  %-9s  %4s  %s\n' "$d" "$tool" "$rc" "$text"
	done
	printf '\n'
}

show_log() { # TUI `L`
	stamping=0  # term_open stops run_tui's background jobs
	UPD_CHECKING=0
	UPD_MANUAL=0
	term_open "Action log"
	PAGE_END=1 page cmd_log 2000
	term_close
}

# --- Runbooks (lib/runbooks.sh, docs/dev/dispatcher.md "Runbooks") --------------
need_runbooks() {
	require_lib
	need_util || return 1
	# shellcheck source=lib/runbooks.sh
	. "$ROOT/lib/runbooks.sh"
}

cmd_label() { # what run_shown prints and logs: of a runbook step only its command line
	if [[ ${1:-} == "$BASH" && ${2:-} == -c ]]; then SHOWN=${3:-}; else SHOWN="$*"; fi
}

runbook_screen() { # TUI `R`
	need_runbooks || return 0
	stamping=0 # term_open stops run_tui's background jobs
	UPD_CHECKING=0
	UPD_MANUAL=0
	rb_screen
}

# --- Search in every tool (docs/dev/dispatcher.md "Search") --------------------
# `toolbox find TEXT` asks the tools for `--list --json`, eight at a time, and
# keeps the rows that hold TEXT. Only what --list shows is searched, so what a
# tool masks there stays hidden here too.
FIND_SLOW=" logs disk db env health " # started first, so the others fill the waiting time
FIND_SKIP=" map "                     # repeats the rows of ten others: searched only when named

FD_TMO=${FIND_TIMEOUT:-}
if [[ ! $FD_TMO =~ ^[1-9][0-9]{0,3}$ ]]; then
	FD_TMO=20
	case $OSTYPE in msys* | cygwin*) FD_TMO=45 ;; esac # forks are slow there
fi

find_usage() {
	cat <<'EOF'
Usage: ./cli.sh find [--json] TEXT [TOOL...]

Runs `--list --json` of every tool, or of the tools named, and looks for TEXT
(upper or lower case) in the rows. A row matches as it is printed: "port 5432"
finds that port number.

  --json    the matches as JSON, with the tools that did not answer

Exit code: 0 found, 1 not found, 2 wrong use, 3 not found but a tool did not answer.
FIND_TIMEOUT=20 is the time one tool gets, in seconds (Windows: 45).
"map" repeats what other tools show and is searched only when it is named.
EOF
}

# Lines "M tool sheet row", tab-separated; long values are cut around the match.
FIND_AWK='
function cut(v,   p, s) {
	if (full || length(v) <= 120) return v
	p = index(tolower(v), want) - 40
	if (p < 1) p = 1
	s = substr(v, p, 120)
	if (p > 1) sub(/^[\200-\277]+/, "", s) # not inside a character
	sub(/[\300-\377][\200-\277]*$/, "", s)
	return (p > 1 ? "…" : "") s (p + 120 <= length(v) ? "…" : "")
}
BEGIN { want = tolower(ENVIRON["FIND_TEXT"]); full = ENVIRON["FIND_FULL"] }
ut_row($0) == 1 {
	all = ""; row = ""
	for (i = 1; i <= UTN; i++) {
		k = UTK[i]; v = J[k]
		if (v == "" || (!UTS[k] && v == "false")) continue
		gsub(/_/, " ", k)
		if (UTS[UTK[i]]) p = v
		else if (v == "true") p = k
		else p = k " " v
		all = all (all == "" ? "" : " · ") p
		row = row (row == "" ? "" : " · ") cut(p)
	}
	if (!index(tolower(all), want)) next
	if (UTT == "proc" && all ~ /(cli\.sh|toolbox).* find /) next # this very search
	gsub(/_/, " ", UTB)
	printf "%s\t%s\t%s\n", ENVIRON["FIND_TOOL"], UTB, row
}'

find_worker() { # dir : take the next tool nobody has, until none is left
	local d=$1 i n f
	local -a cmd
	set -C # the claim is a file that must not exist yet
	for i in "${FD_I[@]}"; do
		n=${T_NAMES[$i]}
		{ : >"$d/$n.claim"; } 2>/dev/null || continue
		f="${T_DIRS[$i]}/${T_ENTRIES[$i]}"
		if [[ -x $f ]]; then cmd=("$f"); else cmd=(bash "$f"); fi
		ut_cap "$d" "$n" "$FD_TMO" env TMPDIR="$d/tmp" DISK_TMO="${DISK_TMO:-5}" "${cmd[@]}" --list --json
		wait
		[[ -t 2 ]] && printf '.' >&2
	done
	return 0
}

ask_tools() { # FD_I, FD_TMO : `--list --json` of these tools, into BG_DIR
	local i
	mkdir -p "$BG_DIR/tmp" # what a tool leaves when its time is up goes with BG_DIR
	[[ -t 2 ]] && printf '  asking %s tools ' "${#FD_I[@]}" >&2
	# Ctrl-C is for the parent: it ends the tools (ut_kids) while they still have one.
	for ((i = 0; i < 8 && i < ${#FD_I[@]}; i++)); do (trap '' INT && find_worker "$BG_DIR" </dev/null) & done
	wait
	[[ -t 2 ]] && printf '\r\e[K' >&2
	return 0
}

tool_said() { # tool : 0 when ask_tools has its list, else WHY
	local r=""
	ut_rc "$BG_DIR" "$1"
	{ IFS= read -r r || true; } <"$BG_DIR/$1"
	if ((RCN == 124)); then WHY="no answer in ${FD_TMO}s"; elif [[ $r != '{"tool":'* ]]; then WHY="gave no list"; elif [[ $(tail -n 1 "$BG_DIR/$1") != *"}" ]]; then WHY="its list is cut short"; else return 0; fi
	return 1
}

cmd_find() { # [--json] TEXT [TOOL…]
	local json=0 text="" have=0 i n w1=4 w2=5 rows=0 t s r IFS=$' \t\n'
	local -a only=() miss=() why=()
	while (($#)); do
		case $1 in
		-h | --help)
			find_usage
			return 0
			;;
		--json) json=1 ;;
		--)
			shift
			break
			;;
		-*)
			printf 'cli: find does not know "%s" (a text that starts with "-" goes after "--")\n' "$1" >&2
			return 2
			;;
		*) if ((have)); then only+=("$1"); else text=$1 have=1; fi ;;
		esac
		shift
	done
	for n; do if ((have)); then only+=("$n"); else text=$n have=1; fi; done
	if [[ -z ${text//[[:space:]]/} ]]; then
		find_usage >&2
		return 2
	fi
	need_util || return 1
	require_lib
	for n in ${only[@]+"${only[@]}"}; do
		[[ " ${T_NAMES[*]:-} " == *" $n "* ]] && continue
		printf 'cli: unknown tool "%s"\n' "$n" >&2
		return 2
	done
	FD_I=()
	for s in 1 0; do # the slow ones, then the rest
		for ((i = 0; i < TOTAL; i++)); do
			n=${T_NAMES[$i]}
			[[ $FIND_SLOW == *" $n "* ]] && r=1 || r=0
			((r == s && T_OK[i])) || continue
			if ((${#only[@]})); then [[ " ${only[*]} " == *" $n "* ]] || continue; else [[ $FIND_SKIP == *" $n "* ]] && continue; fi
			FD_I+=("$i")
		done
	done
	if ((${#FD_I[@]} == 0)); then
		printf 'cli: no tool to search\n' >&2
		return 2
	fi
	trap bg_cleanup EXIT
	trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
	bg_dir || {
		printf 'cli: cannot make a temporary folder\n' >&2
		return 1
	}
	ask_tools
	: >"$BG_DIR/found"
	for ((i = 0; i < TOTAL; i++)); do
		n=${T_NAMES[$i]}
		[[ -e $BG_DIR/$n.rc ]] || continue
		if ! tool_said "$n"; then
			miss+=("$n") why+=("$WHY")
		elif ! FIND_TOOL=$n FIND_TEXT=$text FIND_FULL=$json LC_ALL=C awk "$UT_ROWS_AWK$FIND_AWK" "$BG_DIR/$n" >>"$BG_DIR/found"; then
			miss+=("$n") why+=("its list could not be read")
		fi
	done
	while IFS=$'\t' read -r t s r; do
		rows=$((rows + 1))
		((${#t} > w1)) && w1=${#t}
		((${#s} > w2)) && w2=${#s}
	done <"$BG_DIR/found"
	if ((json)); then
		js_open toolbox
		js_val text "$text"
		js_table found
		while IFS=$'\t' read -r t s r; do js_row tool "$t" sheet "$s" row "$r"; done <"$BG_DIR/found"
		js_table not_searched
		for ((i = 0; i < ${#miss[@]}; i++)); do js_row tool "${miss[$i]}" why "${why[$i]}"; done
		js_close
	elif [[ -n ${TOOLBOX_FIND_OUT:-} ]]; then # the screen behind `f`
		cat "$BG_DIR/found" >"$TOOLBOX_FIND_OUT" || return 1
		for ((i = 0; i < ${#miss[@]}; i++)); do printf '!\t%s\t%s\n' "${miss[$i]}" "${why[$i]}"; done >>"$TOOLBOX_FIND_OUT"
	else
		ctl_clean text "$text"
		if ((rows)); then
			printf '\n  %-*s  %-*s  %s\n' "$w1" TOOL "$w2" SHEET ROW
			printf '  %-*s  %-*s  %s\n' "$w1" ---- "$w2" ----- ---
			while IFS=$'\t' read -r t s r; do
				ctl_clean s "$s"
				ctl_clean r "$r"
				printf '  %-*s  %-*s  %s\n' "$w1" "$t" "$w2" "$s" "$r"
			done <"$BG_DIR/found"
			printf '\n'
		else printf '\n  Nothing found for "%s" in %s tools.\n\n' "$text" $((${#FD_I[@]} - ${#miss[@]})); fi
		for ((i = 0; i < ${#miss[@]}; i++)); do printf 'cli: not searched: %s (%s)\n' "${miss[$i]}" "${why[$i]}" >&2; done
	fi
	((rows)) && return 0
	((${#miss[@]})) && return 3
	return 1
}

# The screen behind `f`: type a text, pick a row, Enter opens its tool with the
# text in the search bar (TOOLBOX_SEARCH, lib/tui.sh) and comes back to the list.
FN_T=() FN_S=() FN_R=()
FN_MAX=1000 # rows kept on screen
FN_NOTE="" FN_TEXT="" FN_SEL=0

find_ask() { # -> the results of a new text in FN_*; 1 when left without one
	local def=${FN_TEXT:-$QUERY} f t s r
	act_raw
	act_chrome
	act_edit 0 "Find in every tool: a port, a name, an address" "$def" || return 1
	t=${AE_VAL:-$def}
	[[ -n ${t//[[:space:]]/} ]] || return 1
	FN_TEXT=$t FN_T=() FN_S=() FN_R=() FN_NOTE="" FN_SEL=0
	f="$BG_DIR/find.$((ACT_SEQ += 1))"
	printf '\e[%s;1H\e[J' "$ACT_TOP"
	act_status "asking every tool for \"$t\", at most $FD_TMO seconds each…"
	act_cooked
	printf '\e[%s;1H' "$((ACT_TOP + 1))"
	TOOLBOX_FIND_OUT=$f bash "$ROOT/cli.sh" find -- "$t"
	if [[ ! -r $f ]]; then
		FN_NOTE="stopped before the tools had answered"
		return 0
	fi
	while IFS=$'\t' read -r t s r; do
		if [[ $t == '!' ]]; then
			FN_NOTE+="${FN_NOTE:+ · }$s not searched: $r"
		elif ((${#FN_T[@]} < FN_MAX)); then
			ctl_clean r "$r"
			ctl_clean s "$s"
			FN_T+=("$t") FN_S+=("$s") FN_R+=("$r")
		else FN_NOTE="only the first $FN_MAX rows"; fi
	done <"$f"
	return 0
}

find_pick() { # -> FN_SEL ; 1 = back, 2 = another text
	local top=0 n=${#FN_T[@]} h w i y b t l EV_TICK=0
	act_raw
	act_chrome
	while :; do
		h=$((ACT_BOT - ACT_TOP + 1)) w=$((COLS - 32))
		((w < 8)) && w=8
		((FN_SEL >= n)) && FN_SEL=$((n - 1))
		((FN_SEL < 0)) && FN_SEL=0
		((FN_SEL < top)) && top=$FN_SEL
		((FN_SEL >= top + h)) && top=$((FN_SEL - h + 1))
		if ((BASH_VERSINFO[0] < 4)) || ! read -t 0; then
			b=$'\e[?7l'
			for ((i = 0; i < h; i++)); do
				b+=$'\e['"$((ACT_TOP + i));1H"
				if ((top + i < n)); then
					printf -v t '%-10s %-14s' "${FN_T[top + i]:0:10}" "${FN_S[top + i]:0:14}"
					l="$TX${t:0:10}$R$DI${t:10}$R ${FN_R[top + i]:0:w}"
					if ((top + i == FN_SEL)); then b+=" $A▌$R $l"; else b+="   $l"; fi
				elif ((n == 0 && i == 0)); then
					act_fit l "nothing found for \"$FN_TEXT\""
					ctl_clean l "$l"
					b+="   $DI$l$R"
				fi
				b+=$'\e[K'
			done
			printf '%s\e[?7h' "$b"
			act_fit t "$n found for \"$FN_TEXT\"${FN_NOTE:+  ·  $FN_NOTE}"
			ctl_clean t "$t"
			act_fit l "↑↓ move · Enter open the tool there · / another text · Esc back"
			act_dock "${B}Find in every tool$R" "$DI$t$R" "$DI$l$R"
		fi
		read_ev || return 1
		case $EV in
		UP | KEY:k) FN_SEL=$((FN_SEL - 1)) ;;
		DOWN | KEY:j) FN_SEL=$((FN_SEL + 1)) ;;
		MOUSE:64*) FN_SEL=$((FN_SEL - 3)) ;;
		MOUSE:65*) FN_SEL=$((FN_SEL + 3)) ;;
		MOUSE:0\;*M)
			y=${EV%M}
			y=${y##*;}
			i=$((top + y - ACT_TOP))
			if ((y >= ACT_TOP && y <= ACT_BOT && i < n)); then
				((i == FN_SEL)) && return 0
				FN_SEL=$i
			fi
			;;
		PGUP) FN_SEL=$((FN_SEL - h)) ;;
		PGDN) FN_SEL=$((FN_SEL + h)) ;;
		HOME | KEY:g) FN_SEL=0 ;;
		END | KEY:G) FN_SEL=$((n - 1)) ;;
		ENTER | KEY:o) ((n)) && return 0 ;;
		KEY:/ | KEY:f) return 2 ;;
		RESIZE) act_resized ;;
		ESC | CTRLC | KEY:q) return 1 ;;
		esac
	done
}

find_screen() { # `f`
	local rc=2 name i path
	stamping=0 # term_open stops run_tui's background jobs
	UPD_CHECKING=0
	UPD_MANUAL=0
	while :; do
		term_open "Find"
		while ((rc >= 2)); do # 3 = back from a tool: the same list again
			if ((rc == 2)) && ! find_ask; then
				rc=1
				break
			fi
			rc=0
			find_pick || rc=$?
		done
		TERM_NOWAIT=1
		term_close
		((rc == 0)) || return 0
		name=${FN_T[FN_SEL]}
		for ((i = 0; i < TOTAL; i++)); do [[ ${T_NAMES[$i]} == "$name" ]] && break; done
		((i < TOTAL)) || return 0
		path="${T_DIRS[$i]}/${T_ENTRIES[$i]}"
		if [[ -x $path ]]; then set -- "$path"; else set -- bash "$path"; fi
		host_tool "$name" env TOOLBOX_SEARCH="$FN_TEXT" "$@"
		if ((HOST_TOOL_RC == HOST_RC_QUIT)); then
			QUIT_ALL=1
			return 0
		fi
		rc=3
	done
}

# --- Report (lib/report.sh, docs/dev/dispatcher.md "Report") --------------------
# `toolbox report` describes the machine from what the tools list, --snapshot keeps
# such a description and --diff says what changed since. Only the toolbox's own
# files are written: nothing on the machine changes.
RP_DIR=${REPORT_DIR:-$ROOT/state/snapshots}
RP_KEEP=30

report_usage() {
	cat <<'EOF'
Usage: ./cli.sh report [--md | --html | --json] [--out FILE]
       ./cli.sh report --snapshot | --snapshots | --accept [NAME]
       ./cli.sh report --diff [--json] [OLD [NEW]]

Describes this machine: volumes, open ports, firewall, services, scheduled jobs,
accounts and sudo, web sites, certificates, containers, databases, backup jobs,
VPN. Changes nothing. Secrets in commands are masked in the usual forms
(--password X, KEY=X, user:X@host, ...); one in a form of its own is not known.

  --md             Markdown (the default)
  --html           one static page, no scripts
  --json           for programs; also what a snapshot is
  --out FILE       write to FILE (readable by you only) and not to the screen

  --snapshot       keep the state of now (the newest 30 stay)
  --snapshots      list what is kept
  --accept [NAME]  this state is right: later comparisons start from it
                   (without NAME: the state of now)
  --diff           what was added, removed or changed since the accepted snapshot
                   (none accepted: the newest). OLD and NEW are names or files.

Exit code of --diff: 0 no change, 1 changes, 2 wrong use, 3 no change found, but
something could not be read now.
REPORT_TIMEOUT=60 is the time one tool gets, in seconds.
EOF
}

rp_build() { # file : the report of now
	local f=$1 i n out="$BG_DIR/pick" id="" k line t who IFS=$' \t\n'
	local -a files=() c a
	FD_I=() FD_TMO=${REPORT_TIMEOUT:-60}
	[[ $FD_TMO =~ ^[1-9][0-9]{0,3}$ ]] || FD_TMO=60
	for ((i = 0; i < TOTAL; i++)); do [[ $RP_TOOLS == *" ${T_NAMES[$i]} "* && ${T_OK[$i]} == 1 ]] && FD_I+=("$i"); done
	# ports before the others: nginx -t opens the ports of its sites for a moment.
	files=(${FD_I[@]+"${FD_I[@]}"})
	for i in ${files[@]+"${files[@]}"}; do [[ ${T_NAMES[$i]} != ports ]] || { FD_I=("$i") && ask_tools; }; done
	FD_I=(${files[@]+"${files[@]}"}) files=()
	ask_tools
	for i in ${FD_I[@]+"${FD_I[@]}"}; do
		n=${T_NAMES[$i]}
		tool_said "$n" && files+=("$BG_DIR/$n") && continue
		while IFS='|' read -r t _ id _; do [[ $t == "$n" ]] && printf '!%s%s%s%s%s%s\n' "$RP_FS" "$id" "$RP_FS" "$n" "$RP_FS" "$WHY"; done <<<"$RP_SPEC"
	done >"$BG_DIR/lost"
	((${#files[@]})) || files=(/dev/null)
	rp_pick "${files[@]}" >"$out" || return 1
	cat "$BG_DIR/lost" >>"$out"
	who=$(id -un 2>/dev/null)
	n=${HOSTNAME:-$(uname -n)}
	{
		js_open report
		js_val host "$n" taken "$(date '+%Y-%m-%d %H:%M')" user "${who:-${USER:-unknown}}" toolbox "$TOOLBOX_VERSION" tables "$RP_IDS"
		id=""
		while IFS=$RP_FS read -r -a c; do
			if [[ ${c[0]} != "$id" ]]; then
				id=${c[0]}
				if [[ $id == '!' ]]; then js_table not_read; else
					js_table "$id"
					rp_cols "$id"
				fi
			fi
			if [[ $id == '!' ]]; then
				js_row id "${c[1]}" tool "${c[2]}" why "${c[3]:-}"
				continue
			fi
			a=()
			for ((k = 0; k < ${#RP_C[@]}; k++)); do
				line=${c[k + 1]:-}
				# A secret needs something in front of it: "-p x", "KEY=x", "user:x@host".
				if [[ $line == *[\ =:@]* ]]; then
					act_mask "$line"
					line=$ACT_AM
				fi
				a+=("${RP_C[k]}" "$line")
			done
			js_row "${a[@]}"
		done <"$out"
		[[ $id == '!' ]] || js_table not_read
		js_close
	} >"$f"
}

rp_put() { # text-file target : readable by this account only, and never half written
	if [[ -L $2 || (-e $2 && ! -f $2) ]]; then # /dev/stdout, a link: written to, not replaced
		(umask 077 && cat "$1" >"$2") && return 0
		return 1
	fi
	(umask 077 && cat "$1" >"$2.$$") 2>/dev/null && mv -f -- "$2.$$" "$2" && return 0
	rm -f -- "$2.$$" 2>/dev/null
	printf 'cli: cannot write %s\n' "$2" >&2
	return 1
}

rp_names() { # -> RP_N, the snapshots from old to new ; RP_ACC, the accepted one
	local f
	RP_N=() RP_ACC=""
	for f in "$RP_DIR"/[0-9]*.json; do
		[[ -f $f ]] || continue
		f=${f##*/}
		RP_N+=("${f%.json}")
	done
	[[ -r $RP_DIR/accepted ]] && { IFS= read -r RP_ACC <"$RP_DIR/accepted" || true; }
}

rp_keep() { # -> RP_NEW, the name of a new snapshot of now
	local i n
	[[ $RP_DIR != "$ROOT/state/"* ]] || state_dir
	(umask 077 && mkdir -p -- "$RP_DIR") 2>/dev/null
	if [[ ! -d $RP_DIR || ! -w $RP_DIR ]]; then
		printf 'cli: cannot write in %s\n' "$RP_DIR" >&2
		return 1
	fi
	rp_build "$BG_DIR/now" || return 1
	RP_NEW=$(date '+%Y%m%d-%H%M%S')
	rp_put "$BG_DIR/now" "$RP_DIR/$RP_NEW.json" || return 1
	rp_names
	n=$((${#RP_N[@]} - RP_KEEP))
	for ((i = 0; i < n; i++)); do [[ ${RP_N[$i]} == "$RP_ACC" || ${RP_N[$i]} == "$RP_NEW" ]] || rm -f -- "${RP_DIR:?}/${RP_N[$i]:?}.json"; done
}

rp_file() { # name or file -> RP_F
	RP_F=$1
	[[ $1 =~ ^[0-9]+-[0-9]+$ && -f $RP_DIR/$1.json ]] && RP_F=$RP_DIR/$1.json
	[[ -f $RP_F && -r $RP_F ]] && return 0
	printf 'cli: no snapshot or file "%s" (toolbox report --snapshots)\n' "$1" >&2
	return 1
}

rp_compare() { # json old new
	local json=$1 a b="$BG_DIR/now" c id title name det n=0 new=0 last=""
	rp_file "$2" || return 2
	a=$RP_F
	if [[ -n $3 ]]; then
		rp_file "$3" || return 2
		b=$RP_F
	else rp_build "$b" || return 3; fi
	if ! rp_diff "$a" "$b" >"$BG_DIR/diff"; then
		printf 'cli: that is not a report file of this toolbox\n' >&2
		return 2
	fi
	if ((json)); then
		js_open report-diff
		js_val old "${a##*/}" new "$([[ -n $3 ]] && printf '%s' "${b##*/}")"
		js_table changes
		while IFS=$RP_FS read -r c id title name det; do
			[[ $c == '!' ]] && continue
			case $c in +) c=added ;; -) c=removed ;; *) c=changed ;; esac
			js_row change "$c" table "$id" title "$title" name "$name" detail "$det"
		done <"$BG_DIR/diff"
		js_table not_compared
	fi
	while IFS=$RP_FS read -r c id title name det; do
		if [[ $c == '!' ]]; then # name = why, det = "new" when it could be read before
			[[ $det == new ]] && new=1
			((json)) && js_row table "$id" title "$title" why "$name" new? "$([[ $det == new ]] && echo 1 || echo 0)"
			ctl_clean name "$name"
			((json)) || printf 'cli: not compared: %s (%s)\n' "$title" "$name" >&2
			continue
		fi
		n=$((n + 1))
		((json)) && continue
		if [[ $title != "$last" ]]; then
			printf '\n  %s\n' "$title"
			last=$title
		fi
		ctl_clean name "$name${det:+   $det}"
		printf '  %s %s\n' "$c" "$name"
	done <"$BG_DIR/diff"
	if ((json)); then js_close; elif ((n)); then printf '\n  %s change(s). Is this right? toolbox report --accept\n\n' "$n"; else printf '  No changes.\n'; fi
	((n)) && return 1
	((new)) && return 3
	return 0
}

cmd_report() {
	local fmt="" out="" mode="" i a="" b=""
	while (($#)); do
		case $1 in
		-h | --help)
			report_usage
			return 0
			;;
		--md | --html | --json) fmt=${1#--} ;;
		--out)
			[[ -n ${2:-} ]] || {
				report_usage >&2
				return 2
			}
			out=$2
			shift
			;;
		--snapshot | --snapshots | --accept | --diff)
			[[ -z $mode ]] || {
				report_usage >&2
				return 2
			}
			mode=${1#--}
			;;
		-*)
			printf 'cli: report does not know "%s"\n' "$1" >&2
			return 2
			;;
		*)
			[[ -n $1 && -z $b ]] || {
				report_usage >&2
				return 2
			}
			if [[ -z $a ]]; then a=$1; else b=$1; fi
			;;
		esac
		shift
	done
	if [[ -n $a && $mode != diff && $mode != accept ]] || [[ -n $b && $mode != diff ]] ||
		[[ -n $out && -n $mode ]] || [[ $mode == diff && ($fmt == md || $fmt == html) ]] || [[ -n $fmt && -n $mode && $mode != diff ]]; then
		report_usage >&2
		return 2
	fi
	need_util && require_lib || return 1
	# shellcheck source=lib/report.sh
	. "$ROOT/lib/report.sh" || return 1
	trap bg_cleanup EXIT
	trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
	bg_dir || {
		printf 'cli: cannot make a temporary folder\n' >&2
		return 3
	}
	if [[ -n $mode && -d $RP_DIR && ! (-r $RP_DIR && -x $RP_DIR) ]]; then
		printf 'cli: cannot read %s\n' "$RP_DIR" >&2
		return 3
	fi
	rp_names
	case $mode in
	"")
		if [[ -n $out && (-d $out || ! -d $(dirname -- "$out")) ]]; then
			printf 'cli: cannot write %s\n' "$out" >&2
			return 1
		fi
		rp_build "$BG_DIR/now" || return 1
		if [[ $fmt == json ]]; then cat "$BG_DIR/now"; else rp_page "${fmt:-md}" "$BG_DIR/now"; fi >"$BG_DIR/page" || return 1
		if [[ -z $out ]]; then
			cat "$BG_DIR/page"
			return
		fi
		rp_put "$BG_DIR/page" "$out" && printf 'cli: written to %s\n' "$out" >&2
		;;
	snapshot) rp_keep && printf '%s\n' "$RP_NEW" ;;
	snapshots)
		if ((${#RP_N[@]} == 0)); then
			printf '\n  No snapshots yet: toolbox report --snapshot\n\n'
			return 0
		fi
		printf '\n'
		for i in "${RP_N[@]}"; do printf '  %s%s\n' "$i" "$([[ $i == "$RP_ACC" ]] && printf '  accepted')"; done
		printf '\n  %s\n\n' "$RP_DIR"
		;;
	accept)
		cli_gate "accept ${a:-the state of now} as the baseline" || return 0
		if [[ -z $a ]]; then
			rp_keep || return 1
			a=$RP_NEW
		elif [[ " ${RP_N[*]:-} " != *" $a "* ]]; then
			printf 'cli: no snapshot "%s" (toolbox report --snapshots)\n' "$a" >&2
			return 2
		fi
		printf '%s\n' "$a" >"$BG_DIR/acc"
		rp_put "$BG_DIR/acc" "$RP_DIR/accepted" && printf 'accepted: %s\n' "$a"
		;;
	diff)
		if [[ -z $a ]]; then
			a=$RP_ACC
			((${#RP_N[@]})) && a=${a:-${RP_N[${#RP_N[@]} - 1]}}
			[[ -n $a ]] || {
				printf 'cli: nothing to compare with: run toolbox report --accept first\n' >&2
				return 2
			}
		fi
		rp_compare "$([[ $fmt == json ]] && echo 1 || echo 0)" "$a" "$b"
		;;
	esac
}

cmd_settings() { # export|import ARG… : the user's settings as an archive
	local f=ex_$1
	shift
	require_lib
	# shellcheck source=lib/export.sh
	. "$ROOT/lib/export.sh" || return 1
	"$f" "$@"
}

run_tool() {
	local want=$1 i entry path
	shift
	# Same empty-array guard: bash 3.2 errors on "${arr[@]}" under set -u.
	if ((TOTAL == 0)); then
		printf 'cli: unknown tool "%s"\n' "$want" >&2
		cmd_list >&2
		return 2
	fi
	for i in "${!T_NAMES[@]}"; do
		[[ ${T_NAMES[$i]} == "$want" ]] || continue
		entry=${T_ENTRIES[$i]:-run.sh}
		path="${T_DIRS[$i]}/$entry"
		if [[ ! -f $path ]]; then
			printf 'cli: tool "%s" has no entry file: %s\n' "$want" "$entry" >&2
			return 1
		fi
		# Opened by another tool (sheet_open_tool): the library dropped the mark when
		# this script sourced it, and the tool needs it for back / quit all.
		((${HOSTED:-0})) && export TOOLBOX_HOST=1
		[[ -n ${START_QUERY:-} ]] && export TOOLBOX_SEARCH=$START_QUERY # the same
		if [[ -x $path ]]; then
			exec "$path" "$@"
		fi
		case $path in
		*.sh) exec bash "$path" "$@" ;;
		*)
			printf 'cli: %s is not executable: %s\n' "$want" "$path" >&2
			return 1
			;;
		esac
	done
	printf 'cli: unknown tool "%s"\n' "$want" >&2
	cmd_list >&2
	return 2
}

# --- Remote mode (docs/dev/dispatcher.md "Remote") ---------------------------
# `toolbox @host[,host2…] [tool] [args…]`: the same command on a machine we can
# ssh to. The program files (never settings, data or anything git-ignored) are
# copied to ~/.cache/cli-toolbox/app there when its stamp differs.
RT_STALE=113 # the run script: no copy, or another version. Nothing was started (a command's own 113 comes back as 1).
RT_SAME=91   # the ship script: the copy was right already
RT_BAD=92    # the ship script: said why it cannot be used
RT_TMO=()    # ssh options when nobody can answer (several hosts)

rt_q() { # text -> Q quoted for any login shell (printf %q writes $'…', which plain sh cannot read)
	# Backslashes stand outside the quotes too: fish reads \\ and \' inside them.
	local s=$1 p
	Q=""
	while [[ $s == *[\'\\]* ]]; do
		p=${s%%[\'\\]*}
		s=${s#"$p"}
		Q+="$p'\\${s:0:1}'"
		s=${s:1}
	done
	Q="'$Q$s'"
}

rt_ssh() { # ssh args… ; Git Bash must not rewrite the paths in the command
	MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' ssh ${RT_TMO[@]+"${RT_TMO[@]}"} "$@"
}

rt_files() { # -> RT_F: what is copied, relative to ROOT. An allow-list: a new file a tool reads at run time goes here
	local i f d
	RT_F=(cli.sh)
	for f in "$ROOT"/lib/*.sh; do RT_F+=("lib/${f##*/}"); done
	for ((i = 0; i < TOTAL; i++)); do
		((T_OK[i])) || continue
		[[ /${T_ENTRIES[$i]}/ == */../* ]] && continue
		d=tools/${T_NAMES[$i]}
		RT_F+=("$d/tool.conf" "$d/${T_ENTRIES[$i]}")
	done
	for f in "$ROOT"/tools/agents/agents.conf "$ROOT"/tools/db/search.sh "$ROOT"/tools/db/{insight,advice,change,mongo,mssql,pooler}.sh "$ROOT"/tools/cron/runner.sh "$ROOT"/tools/backup/{store,engine,types}.sh "$ROOT"/tools/runners/{clean,hub,gitlab,upgrade}.sh "$ROOT"/tools/wsl/watch.sh "$ROOT"/tools/env/runtimes.conf "$ROOT"/tools/health/eol.conf "$ROOT"/tools/cloud/providers/*.sh; do
		[[ -f $f ]] && RT_F+=("${f#"$ROOT"/}")
	done
}

rt_stamp() { # -> RT_ST: version and content, so an edited checkout is sent again too
	RT_ST=$(cd "$ROOT" && cksum "${RT_F[@]}" | cksum) || return 1
	RT_ST="$TOOLBOX_VERSION ${RT_ST// /-}"
}

rt_pack() { # the tar stream on stdout; COPYFILE_DISABLE: no ._ files from macOS
	cd "$ROOT" && COPYFILE_DISABLE=1 tar -czf - "${RT_F[@]}" 2>/dev/null
}

# Runs on the remote: sh SCRIPT STAMP FILES, the tar stream on stdin. Files are
# moved into place one by one, so a copy that is running keeps its own; the
# stamp comes last, so an interrupted copy is sent again. app.lock (it holds
# the owner's pid) keeps two senders apart. A program file that was edited
# there is kept as FILE.edited. No owner and no group or other bits are taken
# over from the stream.
# shellcheck disable=SC2016 # expands on the remote
RT_SHIP='d=$HOME/.cache/cli-toolbox/app
same() { [ "$(cat "$d/.remote-stamp" 2>/dev/null)" = "$1" ]; }
same "$1" && exit 91
for c in bash tar gzip mktemp; do
	command -v "$c" >/dev/null 2>&1 || { echo "$c is not installed there" >&2; exit 92; }
done
umask 077
LC_ALL=C; export LC_ALL
mkdir -p "$d" && chmod 700 "$d" || exit 92
t=$(mktemp -d "$d.XXXXXX") || exit 92
own=
trap "rm -rf \"$t\"; [ -z \"\$own\" ] || rm -f \"$d.lock\"" EXIT
trap "exit 92" HUP INT TERM
tar -xzof - -C "$t" || exit 92
cd "$t" || exit 92
find . -type f | sed "s|^\./||" >"$t.list" && mv -f "$t.list" "$t/.remote-files" || exit 92
[ "$(grep -c "" .remote-files)" -eq "$2" ] || { echo "the copy did not arrive complete" >&2; exit 92; }
chmod -R u=rwX,go= . || exit 92
sums() { (IFS="
"; set -f; cksum $(cat .remote-files) 2>/dev/null); }
sums >.remote-sums
n=0
until (set -C; echo "$$" >"$d.lock") 2>/dev/null; do
	p=$(cat "$d.lock" 2>/dev/null)
	if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; then
		# Its owner is gone. Take it by renaming: only one sender can.
		mv -f "$d.lock" "$t.lock" 2>/dev/null
		[ "$(cat "$t.lock" 2>/dev/null)" = "$p" ] || mv -n "$t.lock" "$d.lock" 2>/dev/null
		rm -f "$t.lock"
	fi
	n=$((n + 1))
	[ "$n" -le 60 ] || { echo "another copy is being sent there; if not, remove $d.lock" >&2; exit 92; }
	sleep 1
done
own=1
same "$1" && exit 91
if [ -f "$d/.remote-sums" ]; then
	(cd "$d" && sums) | grep -vxF -f "$d/.remote-sums" | grep -vxF -f .remote-sums | sed "s/^[0-9]* [0-9]* //" |
		while IFS= read -r f; do
			e=$f.edited; i=1
			while [ -e "$d/$e" ]; do i=$((i + 1)); e=$f.edited.$i; done
			cp -p "$d/$f" "$d/$e" || { rm -f "$d/$e"; exit 92; }
			echo "$f was changed there: kept as $e" >&2
		done || exit 92
	# Until the end both versions count as ours, also if this is cut off.
	cat .remote-sums >>"$d/.remote-sums" || exit 92
else cp .remote-sums "$d/.remote-sums" || exit 92; fi
rm -f "$d/.remote-stamp"
if [ -f "$d/.remote-files" ]; then
	while IFS= read -r f; do [ -e "$f" ] || rm -f "$d/$f"; done <"$d/.remote-files"
fi
while IFS= read -r f; do
	case $f in */*) mkdir -p "$d/${f%/*}" || exit 92 ;; esac
	mv -f "$f" "$d/$f" || exit 92
done <.remote-files
mv -f .remote-files "$d/" || exit 92
[ "$(cd "$d" && sums)" = "$(cat .remote-sums)" ] || { echo "the copy there is not what was sent" >&2; exit 92; }
mv -f .remote-sums "$d/" || exit 92
printf "%s\n" "${1%% *}" >"$d/.toolbox-release" && printf "%s\n" "$1" >"$d/.remote-stamp" || exit 92'

# INT is caught (and so reset in the child) so that sh outlives a Ctrl-C and
# passes on the exit code.
# shellcheck disable=SC2016
RT_RUN='d=$HOME/.cache/cli-toolbox/app
[ "$(cat "$d/.remote-stamp" 2>/dev/null)" = "$1" ] || exit 113
shift
trap : INT
bash "$d/cli.sh" "$@"
r=$?
[ "$r" -ne 113 ] || r=1
exit "$r"'

# What only the server has: "host NAME", "file F" (data the tools made, and
# program files edited there), "cron LINE" (jobs that start the copy), "end" when
# the list is complete. Exit 3 = there is no copy.
# shellcheck disable=SC2016
RT_DATA='[ -d "$HOME/.cache/cli-toolbox/app" ] || exit 3
LC_ALL=C; export LC_ALL
cd -P "$HOME/.cache/cli-toolbox" || exit 4
[ ! -L app ] || { echo "$PWD/app is a link: remove it by hand" >&2; exit 4; }
all=$(find app ! -type d) || exit 4
own=$(sed "s|^|app/|" app/.remote-files 2>/dev/null)
echo "host $(uname -n)"
left=$(printf "%s\n" "$all" | grep -vxF -e "$own
app/.remote-files
app/.remote-stamp
app/.remote-sums
app/.toolbox-release")
[ $? -le 1 ] || exit 4
[ -z "$left" ] || printf "%s\n" "$left" | sed "s/^/file /"
if [ -f app/.remote-sums ]; then
	(cd app && IFS="
" && set -f && cksum $(cat .remote-files) 2>/dev/null) | grep -vxF -f app/.remote-sums | sed "s/^[0-9]* [0-9]* \(.*\)/file app\/\1 (edited there)/"
fi
crontab -l 2>/dev/null | grep -F -e "cli-toolbox/app" -e "$PWD/app/" | sed "s/^/cron /"
echo end'

rt_script() { # script args… -> RC_CMD: the command line for the remote login shell
	# The script goes as one line for printf %b: csh takes no newline in quotes.
	local a s=$1 e=""
	while [[ $s == *[\\$'\n']* ]]; do
		a=${s%%[\\$'\n']*}
		s=${s#"$a"}
		if [[ ${s:0:1} == $'\n' ]]; then e+="$a\\n"; else e+="$a\\\\"; fi
		s=${s:1}
	done
	RC_CMD="sh -c"
	rt_q "$e$s"
	RC_CMD+=" 'eval \"\$(printf %b \"\$0\")\"' $Q"
	shift
	for a; do
		rt_q "$a"
		RC_CMD+=" $Q"
	done
}

rt_ship() { # host -> 0 sent, RT_SAME already there, else failed (said why)
	local rc
	rt_script "$RT_SHIP" "$RT_ST" "${#RT_F[@]}"
	rt_pack | rt_ssh "$1" "$RC_CMD"
	rc=$?
	((rc == 0 || rc == RT_SAME || rc == 255)) && return $rc
	printf 'cli: @%s: cannot run the toolbox there\n' "$1" >&2
	return $RT_BAD
}

rt_call() { # tty(0/1) host args… : one run; RT_STALE when the copy there is not ours
	local t=$1 h=$2 env="env TOOLBOX_NO_UPDATE_CHECK=1"
	shift 2
	rt_q "$h"
	env+=" TOOLBOX_REMOTE=$Q"
	# This machine's modes and its list of production hosts hold there too.
	[[ $GATE == dry ]] && env+=" TOOLBOX_DRY=1"
	[[ $GATE == ro ]] && env+=" TOOLBOX_READONLY=1"
	[[ ${TOOLBOX_PROD:-} == 1 ]] && env+=" TOOLBOX_PROD=1"
	rt_q "$PROD_PAT"
	[[ -n $PROD_PAT ]] && env+=" TOOLBOX_PROD_NAMES=$Q"
	case ${COLORTERM:-} in truecolor | 24bit) env+=" COLORTERM=$COLORTERM" ;; esac
	((HOSTED)) && env+=" TOOLBOX_HOST=1"
	rt_script "$RT_RUN" "$RT_ST" "$@"
	# LogLevel: no "Connection closed" over the screen we come back to.
	((t)) || {
		rt_ssh "$h" "$env $RC_CMD"
		return
	}
	rt_ssh -t -o LogLevel=ERROR "$h" "$env $RC_CMD"
	t=$?
	# A lost connection leaves the remote screen up: mouse, cursor and the
	# alternate screen back (host_tool does it under a toolbox). \e7: without an
	# alternate screen, 1049l must not move the cursor.
	((t != 255 || HOSTED)) || printf '\e[r\e[?1006l\e[?1000l\e[?25h\e[0m\e7\e[?1049l'
	return $t
}

rt_run() { # tty host args… -> exit code of the remote command, 255 = no connection
	local t=$1 h=$2 rc=0 n probe=0
	shift 2
	# Try first and send only when needed: a copy that fits costs one connection.
	# Input that is not a terminal would be eaten by the first try, and --check
	# must know that the toolbox did run there (a login shell like nologin ends
	# with 1 too, "warning"): both ask for the help before.
	[[ -t 0 ]] && ((! RT_CHECK)) || probe=1
	for n in 1 2 3; do
		if ((probe)); then
			rt_call 0 "$h" help </dev/null >/dev/null
			rc=$?
			if ((rc == 0)); then
				rt_call "$t" "$h" "$@"
				rc=$?
				((rc == RT_STALE)) && break # replaced in between, and the input may be gone
				return $rc
			fi
			if ((rc != RT_STALE && rc != 255)); then
				printf 'cli: @%s: the login shell there does not run the toolbox (code %s)\n' "$h" "$rc" >&2
				return $RT_BAD
			fi
		else
			rt_call "$t" "$h" "$@"
			rc=$?
		fi
		((rc == RT_STALE)) || return $rc
		printf 'sending the toolbox to @%s …\n' "$h" >&2
		rt_ship "$h"
		rc=$?
		((rc == 0 || rc == RT_SAME)) || return $rc
	done
	printf 'cli: @%s: another version of the toolbox is being sent there at the same time; try again\n' "$h" >&2
	return $RT_BAD
}

rt_clean() { # host [--yes] [--confirm HOST] : remove the copy
	local h=$1 out line rc host="" files="" cron=""
	shift
	# Questions work as for an action (lib/tui.sh "Actions without the TUI").
	# As in the tools, colours that are not set are empty.
	set +u
	[[ -t 1 ]] && detect_colors
	CLI_ON=1 CLI_TOOL=cli
	while (($#)); do
		case $1 in
		--yes | -y) CLI_YES=1 ;;
		--confirm) CLI_NAMES+=("${2:-}") && [[ -n ${2:-} ]] && shift ;;
		*)
			printf 'Usage: ./cli.sh @host --clean [--yes] [--confirm HOST]\n' >&2
			return 2
			;;
		esac
		shift
	done
	[[ -t 0 && -t 1 ]] && CLI_TTY=1
	rt_script "$RT_DATA"
	out=$(rt_ssh "$h" "$RC_CMD" </dev/null)
	rc=$?
	if ((rc == 3)); then
		printf 'cli: no copy of the toolbox on @%s\n' "$h"
		return 0
	fi
	((rc == 255)) && return $rc
	if ((rc)) || [[ ${out##*$'\n'} != end ]]; then
		printf 'cli: @%s: could not list what is there; nothing removed\n' "$h" >&2
		return 1
	fi
	while IFS= read -r line; do
		ctl_clean line "$line"
		case $line in
		host\ *) host=${line#* } ;;
		file\ *) files+="    ${line#* }"$'\n' ;;
		cron\ *) cron+="    ${line#* }"$'\n' ;;
		esac
	done <<<"$out"
	if [[ -n $files$cron ]]; then
		[[ -z $files ]] || printf '\n  Made on @%s and removed with the copy:\n\n%s' "$h" "$files"
		[[ -z $cron ]] || printf '\n  Cron lines that start the copy. They stay and will fail (crontab -e there):\n\n%s' "$cron"
		printf '\n'
		# The name of the server decides, not the one of this machine.
		HOSTNAME=$host TOOLBOX_REMOTE=$h prod_set
		((PROD_ON)) && PROD_HOST=${h##*@}
		if ! confirm_yes "  Remove it all? [y/N] "; then
			printf '  cancelled: nothing removed\n'
			return 2
		fi
	fi
	# Only what is ours; ~/.cache/cli-toolbox itself may be a link.
	# shellcheck disable=SC2016
	run_shown ssh "$h" 'sh -c '\''cd "$HOME/.cache/cli-toolbox" && rm -rf app app.* && { cd /; rmdir "$HOME/.cache/cli-toolbox" 2>/dev/null; :; }'\'''
	((RC == 0)) || return "$RC"
	[[ $GATE != ro ]] || return 2
}

rt_rank() { # exit code -> RK, how bad it is; --check ranks unknown (3) below a warning
	RK=$1
	((RT_CHECK)) || return 0
	case $1 in 3) RK=1 ;; 1) RK=2 ;; 2) RK=3 ;; esac
}

cmd_remote() { # @hosts args…
	local spec=${1#@} h rc worst=0 found=0 i wr n many=0 plain=0 IFS=$' \t\n'
	local -a hosts=()
	RT_CHECK=0
	shift
	require_lib
	load_settings
	while [[ -n $spec ]]; do
		h=${spec%%,*}
		if [[ $h == tag:* ]]; then # lib/fleet.sh: the machines with that tag
			# shellcheck source=lib/fleet.sh
			. "$ROOT/lib/fleet.sh" && . "$ROOT/lib/sshkeys.sh" || return 1
			fl_load "${TOOLBOX_HOSTS:-$ROOT/hosts.conf}"
			fl_ssh "$HOME/.ssh/config"
			fl_tag "${h#tag:}" || {
				printf 'cli: no host has the tag "%s" (%s, or "# tags:" in ~/.ssh/config; toolbox fleet)\n' "${h#tag:}" "${TOOLBOX_HOSTS:-$ROOT/hosts.conf}" >&2
				return 2
			}
			if [[ -t 2 ]]; then
				n=""
				for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
					[[ -n ${FL_SRC[$i]} && " ${FL_HIT[*]} " == *" ${FL_NAME[$i]} "* ]] && n+=" ${FL_NAME[$i]}"
				done
				[[ -z $n ]] || printf 'cli: %s from ~/.ssh/config:%s\n' "$h" "$n" >&2
			fi
			for h in "${FL_HIT[@]}"; do [[ " ${hosts[*]:-} " == *" $h "* ]] || hosts+=("$h"); done
		else [[ -n $h && " ${hosts[*]:-} " == *" $h "* ]] || hosts+=("$h"); fi
		[[ $spec == *,* ]] || break
		spec=${spec#*,}
		[[ -n $spec ]] || hosts+=("")
	done
	((${#hosts[@]})) || hosts=("")
	for h in "${hosts[@]}"; do
		# As ssh reads it: user@host, or a Host of ~/.ssh/config.
		[[ $h =~ ^([A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9_:][A-Za-z0-9_.:-]*$ ]] && continue
		printf 'cli: "@%s" is not a host name (toolbox @host <tool>, user@host, or several: @a,b)\n' "$h" >&2
		return 2
	done
	if [[ ${1:-} == report ]]; then # --out names a file here, not over there
		local out="" next=0
		local -a rest=()
		for i; do
			if ((next)); then out=$i next=0; elif [[ $i == --out ]]; then next=1; else rest+=("$i"); fi
		done
		[[ " $* " != *" --out "* || -n $out ]] || next=1
		if ((next)) || [[ -n $out && (${#hosts[@]} -gt 1 || " $* " == *" --snapshot"* || " $* " == *" --accept "* || " $* " == *" --diff "*) ]]; then
			printf 'cli: report --out FILE takes one host and one file, and no --diff or snapshot\n' >&2
			return 2
		fi
		if [[ -n $out ]]; then
			trap bg_cleanup EXIT
			bg_dir || return 1
			spec=$BG_DIR/report
			(BG_DIR="" && cmd_remote "@${hosts[0]}" "${rest[@]}") >"$spec" || return
			rp_put "$spec" "$out" && printf 'cli: written to %s\n' "$out" >&2
			return
		fi
	fi
	case ${1:-} in
	install | uninstall | update | completion | export | import)
		printf 'cli: "%s" works on this machine only; the copy on a remote follows this one\n' "$1" >&2
		return 2
		;;
	esac
	for i in ssh tar gzip; do
		command -v "$i" >/dev/null 2>&1 && continue
		printf 'cli: remote mode needs %s\n' "$i" >&2
		return 1
	done
	case ${1:-} in list | ls | doctor | version | find) plain=1 ;; esac
	for i; do
		case $i in
		--check) RT_CHECK=1 plain=1 ;;
		--diff | --snapshot | --snapshots | --accept) [[ $1 == report ]] && plain=1 ;;
		--list | -l) plain=1 ;;
		--json) many=1 ;;
		esac
	done
	n=${#hosts[@]}
	if ((n > 1)); then
		if ((!plain || many)); then
			printf 'cli: several hosts at once work with --list, --check and find only (without --json)\n' >&2
			return 2
		fi
	fi
	# TOOLBOX_RT_BATCH: the fleet tool, which asks many hosts by itself.
	if ((n > 1)) || [[ -n ${TOOLBOX_RT_BATCH:-} ]]; then
		RT_TMO=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15)
	fi
	trap bg_cleanup EXIT
	if [[ ${1:-} == --clean ]]; then
		shift
		rt_clean "${hosts[0]}" "$@"
		return
	fi
	rt_files
	rt_stamp || return 1
	if ((n == 1)); then
		i=0
		[[ -t 0 && -t 1 ]] && i=1
		if ((i)); then
			rt_run 1 "${hosts[0]}" "$@"
			rc=$?
		else # from cron or a pipe: a dead connection ends, and a signal takes ssh along
			need_util || return 1
			((${#RT_TMO[@]})) || RT_TMO=(-o ConnectTimeout=10 -o ServerAliveInterval=15)
			trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 143' INT TERM HUP
			rt_run 0 "${hosts[0]}" "$@" <&0 &
			wait $!
			rc=$?
		fi
		# "Could not look" is unknown, as in lib/check.sh; fleet wants to know why.
		[[ -z ${TOOLBOX_RT_BATCH:-} ]] && ((RT_CHECK && (rc == 255 || rc == RT_BAD))) && rc=3
		return $rc
	fi
	bg_dir || return 1
	need_util || return 1
	# The ssh processes too; what they started on the hosts may still finish.
	trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
	for ((i = 0; i < n; i++)); do
		{
			rt_run 0 "${hosts[$i]}" "$@" </dev/null >"$BG_DIR/rt.$i" 2>&1
			printf '%s\n' "$?" >"$BG_DIR/rc.$i"
		} &
		(((i + 1) % 8)) || wait
	done
	wait
	for ((i = 0; i < n; i++)); do
		printf '== %s ==\n' "${hosts[$i]}"
		cat "$BG_DIR/rt.$i"
		rc=255
		read -r rc <"$BG_DIR/rc.$i"
		((RT_CHECK && (rc == 255 || rc == RT_BAD))) && rc=3
		rt_rank "$worst"
		wr=$RK
		rt_rank "$rc"
		((RK > wr)) && worst=$rc
		((rc)) || found=1
	done
	# Found on one machine is found; a machine that failed (2, 255) still counts.
	[[ ${1:-} == find ]] && ((found && (worst == 1 || worst == 3))) && worst=0
	return "$worst"
}

remote_screen() { # `@`: the toolbox of another machine, over this one
	local host="" other="" h names=""
	# shellcheck source=lib/sshkeys.sh
	. "$ROOT/lib/sshkeys.sh" || return
	sk_hosts "$HOME/.ssh/config"
	for h in ${SK_HOSTS[@]+"${SK_HOSTS[@]}"}; do names+="$h|"; done
	stamping=0 # term_open stops run_tui's background jobs
	UPD_CHECKING=0
	UPD_MANUAL=0
	term_open "Open the toolbox on another machine"
	form_new
	form_add host "host" pick "" "from ~/.ssh/config" "${names}another"
	form_add other "address" text "" "host or user@host, as you would give it to ssh"
	FORM_NOTES=("The program files are copied to ~/.cache/cli-toolbox there; your settings and data are not.")
	if ! form_run Open rt_form_check rt_form_live; then
		term_close "unchanged"
		return
	fi
	[[ $host == another ]] && host=$other
	TERM_NOWAIT=1
	term_close
	host_tool "@$host" bash "$ROOT/cli.sh" "@$host"
	if ((HOST_TOOL_RC == HOST_RC_QUIT)); then
		QUIT_ALL=1
	elif ((HOST_TOOL_RC == HOST_RC_BACK || HOST_TOOL_RC == 0)); then
		toast "back from @$host" "$MU"
	else toast "@$host failed (code $HOST_TOOL_RC)" "$RE"; fi
}
rt_form_live() { if [[ $host == another ]]; then form_off other 0; else form_off other 1; fi; }
rt_form_check() {
	[[ $host != another || -n $other ]] && return 0
	form_bad other "type a host"
	return 1
}

# --- Install / uninstall / update -------------------------------------------
# The installer writes a tiny `exec` shim, not a symlink: symlinks need extra
# privileges on Windows and a link can point across drives. The shim carries a
# marker line so `uninstall` never deletes a file this script did not write.
SHIM_MARK="# toolbox-launcher"
COMMAND_NAME="toolbox"

path_includes() {
	case ":${PATH:-}:" in *":$1:"*) return 0 ;; esac
	return 1
}

# First writable directory that is already on PATH, else a sane default.
pick_bindir() {
	local d
	for d in "${HOME:-}/.local/bin" "${HOME:-}/bin" /usr/local/bin; do
		[[ -n ${HOME:-} && -d $d && -w $d ]] || continue
		path_includes "$d" && {
			printf '%s' "$d"
			return 0
		}
	done
	printf '%s' "${HOME:-/tmp}/.local/bin"
}

shim_owned() { # file -> 0 when it carries our marker
	[[ -r $1 ]] || return 1
	local l n=0
	while IFS= read -r l; do
		[[ $l == *"$SHIM_MARK"* ]] && return 0
		((n++ >= 5)) && break
	done <"$1"
	return 1
}

shim_runs_here() { # shim file -> 0 when it starts this folder's cli.sh
	local l q
	q=$(printf '%q' "$ROOT/cli.sh")
	while IFS= read -r l || [[ -n $l ]]; do
		[[ $l == *" exec $q "* ]] && return 0
	done <"$1"
	return 1
}

# The shim already on PATH is the authoritative location: `toolbox uninstall`
# must remove the very file it was started from, not re-guess with pick_bindir
# (which picks ~/.local/bin even when the command lives elsewhere).
# Path of the shim this process was started from, else the default command on
# PATH. `u` and a bare `uninstall` must act on the shim the user actually ran.
current_shim() { # -> shim path; 1 when this is not a launcher session
	if [[ -n ${TOOLBOX_SHIM:-} ]] && shim_owned "$TOOLBOX_SHIM"; then
		printf '%s' "$TOOLBOX_SHIM"
		return 0
	fi
	local d
	d=$(installed_bindir "$COMMAND_NAME") || return 1
	printf '%s/%s' "$d" "$COMMAND_NAME"
}

installed_bindir() { # name -> dir of an owned shim on PATH; 1 when none
	local p d
	p=$(command -v "$1" 2>/dev/null) || return 1
	[[ -n $p && -f $p ]] || return 1
	shim_owned "$p" || return 1
	d=${p%/*}
	[[ $d == "$p" ]] && return 1
	printf '%s' "$d"
}

parse_install_args() { # sets NAME and BIN; 0 ok, 1 error
	NAME=$COMMAND_NAME
	BIN=""
	local nset=0 bset=0
	while (($#)); do
		case $1 in
		--name | -n)
			nset=1
			shift
			NAME=${1:-}
			[[ -n $NAME ]] || {
				printf 'cli: %s needs a value\n' "--name" >&2
				return 1
			}
			;;
		--bin | -b)
			bset=1
			shift
			BIN=${1:-}
			[[ -n $BIN ]] || {
				printf 'cli: %s needs a value\n' "--bin" >&2
				return 1
			}
			;;
		*)
			printf 'cli: unknown option "%s"\n' "$1" >&2
			return 1
			;;
		esac
		shift
	done
	# Started through a shim? Then that shim supplies the defaults, so a bare
	# `toolbox uninstall` (or any custom --name) targets the real command.
	if [[ -n ${TOOLBOX_SHIM:-} ]] && shim_owned "$TOOLBOX_SHIM"; then
		local cur=${TOOLBOX_SHIM##*/} curd=.
		case $TOOLBOX_SHIM in */*) curd=${TOOLBOX_SHIM%/*} ;; esac
		if ((! nset)); then
			NAME=$cur
			((bset)) || BIN=$curd
		fi
	fi
	case $NAME in
	*/* | '')
		printf 'cli: the command name must be a bare name\n' >&2
		return 1
		;;
	esac
	return 0
}

# A release is mandatory: install must refuse when nothing is tagged. A git
# checkout proves it with a local vX.Y.Z tag; a copied/tarball folder carries a
# `.toolbox-release` marker written by bootstrap's no-git path (it fetched a tag).
# Prints the tag and returns 0, or returns 1 when this is not a released copy.
require_release() {
	local t m="$ROOT/.toolbox-release"
	if command -v git >/dev/null 2>&1 && git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
		t=$(latest_tag) || return 1
		printf '%s' "$t"
		return 0
	fi
	[[ -r $m ]] || return 1
	t=""
	{ IFS= read -r t || true; } <"$m"
	t=${t%$'\r'}
	[[ $t =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || return 1
	printf '%s' "$t"
}

# --- PATH setup -------------------------------------------------------------
# The install writes the shim, then makes sure its directory is on PATH so the
# command works in a new shell without the user editing a profile by hand. The
# block is marked, so a re-install never appends the line twice.
PATH_MARK_BEGIN="# >>> cli-toolbox PATH >>>"
PATH_MARK_END="# <<< cli-toolbox PATH <<<"

profile_has_block() { # file [begin mark] -> 0 when our marked block is already present
	[[ -r $1 ]] || return 1
	local l m=${2:-$PATH_MARK_BEGIN}
	while IFS= read -r l; do
		[[ $l == "$m" ]] && return 0
	done <"$1"
	return 1
}

append_path_block() { # file bindir -> 0 when written or already present
	local f=$1 bin=$2
	profile_has_block "$f" && return 0
	{
		printf '\n%s\n' "$PATH_MARK_BEGIN"
		printf 'export PATH="%s:$PATH"\n' "$bin"
		printf '%s\n' "$PATH_MARK_END"
	} >>"$f" 2>/dev/null || return 1
	return 0
}

# Add BIN to the user's shell profile (idempotent). Prints what it did, or the
# manual line when it cannot edit a profile. Always returns 0.
ensure_on_path() { # bindir
	local bin=$1 prof="" sh_name="" updated=0
	if path_includes "$bin"; then
		printf '\n  %s is already on PATH.\n\n' "$bin"
		return 0
	fi
	if [[ -z ${HOME:-} ]]; then
		printf '\n  %s is not on PATH. Add this to your shell profile:\n' "$bin"
		printf '    export PATH="%s:$PATH"\n\n' "$bin"
		return 0
	fi
	sh_name=${SHELL:-}
	sh_name=${sh_name##*/}
	case $sh_name in
	zsh) prof="$HOME/.zshrc" ;;
	fish)
		printf '\n  %s is not on PATH. Add it with: fish_add_path %s\n\n' "$bin" "$bin"
		return 0
		;;
	*) prof="$HOME/.bashrc" ;;
	esac
	append_path_block "$prof" "$bin" && updated=1
	# A bash login shell reads .bash_profile, not .bashrc; cover it when present.
	if [[ $sh_name != zsh && -f $HOME/.bash_profile ]]; then
		append_path_block "$HOME/.bash_profile" "$bin" && updated=1
	fi
	if ((updated)); then
		printf '\n  Configured PATH in %s\n' "$prof"
		printf '  Open a new shell, or run: source %s\n\n' "$prof"
	else
		printf '\n  Could not edit %s. Add this to your shell profile:\n' "$prof"
		printf '    export PATH="%s:$PATH"\n\n' "$bin"
	fi
	return 0
}

# Strip our marked block (PATH, or the one whose marks are given) from a profile
# (pure bash, no temp awk). Returns 0 whether it removed it or the file had none.
remove_path_block() { # file [begin mark] [end mark]
	local f=$1 tmp l skip=0 found=0 mb=${2:-$PATH_MARK_BEGIN} me=${3:-$PATH_MARK_END}
	[[ -r $f ]] || return 0
	profile_has_block "$f" "$mb" || return 0
	tmp="$f.cli-toolbox.$$"
	: >"$tmp" 2>/dev/null || return 1
	while IFS= read -r l || [[ -n $l ]]; do
		if [[ $l == "$mb" ]]; then
			skip=1
			found=1
			continue
		fi
		if [[ $l == "$me" ]]; then
			skip=0
			continue
		fi
		((skip)) || printf '%s\n' "$l" >>"$tmp"
	done <"$f"
	# A block whose end marker is gone (hand-edited) would take the rest of
	# the profile with it: leave such a file alone.
	if ((skip)); then
		rm -f "$tmp"
		printf '  %s: the cli-toolbox block has no end marker — left as it is.\n' "$f" >&2
		return 1
	fi
	if ((found)); then
		# Written in place (not moved over): a symlinked profile stays a link
		# and the file keeps its mode.
		cat "$tmp" >"$f" 2>/dev/null || {
			rm -f "$tmp"
			return 1
		}
	fi
	rm -f "$tmp"
	return 0
}

# Remove our PATH block from the profiles `ensure_on_path` may have written.
remove_on_path() {
	local sh_name=""
	[[ -n ${HOME:-} ]] || return 0
	sh_name=${SHELL:-}
	sh_name=${sh_name##*/}
	if [[ $sh_name == zsh ]]; then
		remove_path_block "$HOME/.zshrc"
		return 0
	fi
	remove_path_block "$HOME/.bashrc"
	[[ -f $HOME/.bash_profile ]] && remove_path_block "$HOME/.bash_profile"
	return 0
}

# Tab completion: a marked block of its own, one per command name (the PATH
# block is not written when the folder is on PATH already), that sources
# completions/toolbox.bash from this folder, so an update brings the new one.
comp_line() { # name -> CL: the line that loads the completion
	local f
	printf -v f '%q' "$ROOT/completions/toolbox.bash"
	printf -v CL '[ -r %s ] && . %s %q %q' "$f" "$f" "$1" "$ROOT"
}

comp_marks() { # name -> CM_B, CM_E
	CM_B="# >>> cli-toolbox completion $1 >>>"
	CM_E="# <<< cli-toolbox completion $1 <<<"
}

comp_profiles() { # -> CPF: the profiles the completion block goes to; 1 = none
	local sh_name=${SHELL:-}
	CPF=()
	[[ -n ${HOME:-} ]] || return 1
	case ${sh_name##*/} in
	zsh) CPF=("$HOME/.zshrc") ;;
	fish) return 1 ;;
	*)
		CPF=("$HOME/.bashrc")
		[[ -f $HOME/.bash_profile ]] && CPF+=("$HOME/.bash_profile")
		;;
	esac
	return 0
}

install_completion() { # name : always 0, completion is a convenience
	local f l has nl
	[[ -r $ROOT/completions/toolbox.bash ]] && comp_profiles || return 0
	comp_line "$1"
	comp_marks "$1"
	for f in "${CPF[@]}"; do
		has=0
		if [[ -r $f ]]; then
			while IFS= read -r l; do [[ $l == "$CL" ]] && has=1; done <"$f"
		fi
		((has)) && continue
		remove_path_block "$f" "$CM_B" "$CM_E" || continue # one of an older folder
		nl=""
		[[ -s $f && -n $(tail -c 1 "$f" 2>/dev/null) ]] && nl=$'\n'
		{ printf '%s%s\n%s\n%s\n' "$nl" "$CM_B" "$CL" "$CM_E" >>"$f"; } 2>/dev/null &&
			printf '  Tab completion added to %s (new shells)\n' "$f"
	done
	return 0
}

remove_completion() { # name
	local f
	comp_profiles || return 0
	comp_marks "$1"
	for f in "${CPF[@]}"; do remove_path_block "$f" "$CM_B" "$CM_E"; done
	return 0
}

cmd_completion() { # bash|zsh [name] : the line for a shell profile
	case ${1:-} in
	bash | zsh) ;;
	*)
		printf 'Usage: ./cli.sh completion bash|zsh [NAME]\n' >&2
		printf '  Prints the line that loads Tab completion for the command NAME\n' >&2
		printf '  (default %s). `install` adds it to your profile for you.\n' "$COMMAND_NAME" >&2
		return 2
		;;
	esac
	local n=${2:-}
	[[ -z $n && -n ${TOOLBOX_SHIM:-} ]] && n=${TOOLBOX_SHIM##*/}
	comp_line "${n:-$COMMAND_NAME}"
	printf '%s\n' "$CL"
}

cmd_install() {
	local NAME BIN
	if [[ ${1:-} == help || ${1:-} == -h || ${1:-} == --help ]]; then
		printf 'Usage: ./cli.sh install [--name NAME] [--bin DIR]\n'
		return 0
	fi
	if ! require_release >/dev/null; then
		printf 'cli: no release found — this copy has no version tag (vX.Y.Z)\n' >&2
		printf 'cli: tag a release (git tag vX.Y.Z) and push it, then install from it.\n' >&2
		return 1
	fi
	parse_install_args "$@" || return 2
	BIN=${BIN:-$(installed_bindir "$NAME" || pick_bindir)}
	cli_gate "write $BIN/$NAME, its Tab completion and a PATH line" || {
		cli_gate_rc
		return
	}
	mkdir -p "$BIN" 2>/dev/null || {
		printf 'cli: cannot create %s\n' "$BIN" >&2
		return 1
	}
	local target="$BIN/$NAME" q
	if [[ -e $target ]] && ! shim_owned "$target"; then
		printf 'cli: %s already exists and was not written by this toolbox\n' "$target" >&2
		printf 'cli: pick another name (--name) or remove that file yourself\n' >&2
		return 1
	fi
	q=$(printf '%q' "$ROOT/cli.sh")
	{
		printf '#!/usr/bin/env bash\n'
		printf '%s - written by `cli.sh install`; remove with `cli.sh uninstall`.\n' "$SHIM_MARK"
		# Line 3 is both the exec and the shim's own identity: `toolbox uninstall`
		# (or the TUI's `u`) then removes the very command it was started from,
		# even when it was installed under a custom --name.
		printf 'TOOLBOX_SHIM="$0" exec %s "$@"\n' "$q"
	} >"$target" 2>/dev/null || {
		printf 'cli: cannot write %s\n' "$target" >&2
		return 1
	}
	chmod +x "$target" 2>/dev/null
	printf '\n  Installed %s\n' "$target"
	printf '  Runs: %s\n' "$ROOT/cli.sh"
	ensure_on_path "$BIN"
	install_completion "$NAME"
	if path_includes "$BIN"; then printf '  Try: %s list\n\n' "$NAME"; fi
	return 0
}

cmd_uninstall() {
	local NAME BIN yes=0 a
	local -a rest=()
	if [[ ${1:-} == help || ${1:-} == -h || ${1:-} == --help ]]; then
		printf 'Usage: ./cli.sh uninstall [--name NAME] [--bin DIR] [--yes]\n'
		printf '  Removes the command, its install folder and its PATH line.\n'
		printf '  The folder is only deleted via the installed command, never a\n'
		printf '  source checkout (run ./cli.sh uninstall from one), and only\n'
		printf '  after you confirm it (--yes answers for a script).\n'
		return 0
	fi
	for a in "$@"; do
		if [[ $a == --yes || $a == -y ]]; then yes=1; else rest+=("$a"); fi
	done
	parse_install_args ${rest[@]+"${rest[@]}"} || return 2
	BIN=${BIN:-$(installed_bindir "$NAME" || pick_bindir)}
	local target="$BIN/$NAME"
	if [[ ! -e $target ]]; then
		printf '  Nothing to remove: %s does not exist.\n' "$target"
		return 0
	fi
	if ! shim_owned "$target"; then
		printf 'cli: %s was not written by this toolbox; leaving it alone\n' "$target" >&2
		return 1
	fi
	# Capture "started through the installed shim" before the shim file is gone,
	# so the folder is only deleted for the installed command, never a checkout.
	# TOOLBOX_SHIM is inherited by every shell opened from a toolbox session, so
	# the shim must also be the one that starts *this* folder's cli.sh.
	local via_shim=0 ans=""
	if [[ -n ${TOOLBOX_SHIM:-} ]] && shim_owned "$TOOLBOX_SHIM" && shim_runs_here "$TOOLBOX_SHIM"; then via_shim=1; fi
	((via_shim)) && ans=", its PATH line and (once confirmed) $ROOT"
	cli_gate "remove $target$ans" || {
		cli_gate_rc
		return
	}
	ans=""
	rm -f "$target" || return 1
	printf '\n  Removed %s\n' "$target"
	remove_completion "$NAME"
	if ((via_shim)); then
		remove_on_path
		# The folder may hold more than the install: settings, your own tools,
		# or — after `./cli.sh install` from a clone you work in — the work
		# itself. So it is named and asked for; without a terminal it stays
		# unless --yes was given.
		# A certificate authority made by the ssl tool: nobody can make its key again.
		for a in "$ROOT"/tools/ssl/certs/ca/*/ca.key; do
			[[ -f $a ]] || continue
			printf '  The key of a certificate authority is in it: %s\n' "$a"
			((yes)) && printf '  So --yes does not delete the folder: copy the key away first.\n'
			yes=$((yes ? 2 : 0))
		done
		if ((yes == 2)); then
			yes=0
		elif ((! yes)); then
			if [[ -t 0 ]]; then
				printf '  Install folder: %s\n' "$ROOT"
				[[ -e $ROOT/.git ]] && printf '  It is a git checkout: local commits and changes in it go too.\n'
				printf '  Delete this folder and everything in it? [y/N] '
				read -r ans || ans=""
				[[ $ans == y || $ans == Y || $ans == yes ]] && yes=1
			else
				printf '  No terminal to ask on: the install folder is kept.\n'
			fi
		fi
		if ((yes)); then
			printf '  Removing install folder %s\n' "$ROOT"
			# Delete on exit, not now: the running bash still has to read the rest of
			# this script, and the EXIT trap is already held in memory.
			trap 'rm -rf "$ROOT"' EXIT
		else
			printf '  Kept %s — delete it yourself, or run uninstall --yes next time.\n' "$ROOT"
		fi
	else
		printf '  Not deleting %s (not started through the installed command).\n' "$ROOT"
		printf '  Remove it yourself if it is a throwaway install.\n'
	fi
	printf '\n'
	return 0
}

# Record which release this checkout is built on, for resolve_version: line 1
# the nearest vX.Y.Z tag reachable from HEAD, line 2 the commit it points at.
# Runs after install / update / version, where git is already being used, so
# the TUIs never have to call git (≈1 s on Windows). A copy without .git keeps
# the stamp bootstrap wrote; no git or no tag leaves the file untouched.
stamp_release() {
	command -v git >/dev/null 2>&1 || return 0
	[[ -e $ROOT/.git ]] || return 0
	local t c
	t=$(git -C "$ROOT" describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null) || return 0
	[[ $t =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || return 0
	c=$(git -C "$ROOT" rev-parse --verify --quiet "$t^{commit}" 2>/dev/null) || return 0
	printf '%s\n%s\n' "$t" "$c" >"$ROOT/.toolbox-release" 2>/dev/null || return 0
	[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT"
	return 0
}

cmd_version() {
	stamp_release
	local d=""
	if command -v git >/dev/null 2>&1 && [[ -e $ROOT/.git ]]; then
		d=$(git -C "$ROOT" describe --tags --always 2>/dev/null)
	fi
	# The describe string adds detail (commits past the tag, hash) only when
	# it says more than the version itself.
	if [[ -n $d && $d != "$TOOLBOX_VERSION" ]]; then
		printf 'CLI TOOLBOX %s (%s)\n' "$TOOLBOX_VERSION" "$d"
	else printf 'CLI TOOLBOX %s\n' "$TOOLBOX_VERSION"; fi
}

# Version tags are vN.N.N — numeric components compared one by one so this
# works on bash 3.2 and BSD userland (no `sort -V`, no git ls-remote --sort).
version_gt() { # a b -> 0 when a is newer than b
	local a=${1#v} b=${2#v} i x y lim
	local IFS=.
	local -a av bv
	av=($a)
	bv=($b)
	lim=${#av[@]}
	((${#bv[@]} > lim)) && lim=${#bv[@]}
	for ((i = 0; i < lim; i++)); do
		x=${av[$i]:-0}
		y=${bv[$i]:-0}
		((10#$x > 10#$y)) && return 0
		((10#$x < 10#$y)) && return 1
	done
	return 1
}

latest_tag() { # newest version tag in this checkout; 1 when there is none
	local t best=""
	while IFS= read -r t; do
		t=${t%$'\r'}
		[[ $t =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || continue
		if [[ -z $best ]] || version_gt "$t" "$best"; then best=$t; fi
	done <<EOF
$(git -C "$ROOT" tag --list)
EOF
	[[ -n $best ]] || return 1
	printf '%s' "$best"
}

# --- Quiet update runner ----------------------------------------------------
# upd_run runs one git step (fetch / merge / reset) in the background with its
# stdout+stderr captured to $UPD_OUT, so a successful update prints no git
# chatter at all. On a TTY it redraws the shared spinner (SPIN_FRAMES /
# spin_next from lib/tui.sh — reused, never copied) with $UPD_LABEL on the
# step's line until the step ends; without a TTY it just waits, and the
# caller prints its plain progress line as before. The captured output lands
# in $UPD_FERR either way, so a failure still shows git's own message. When
# no temp file can be made it falls back to running synchronously with the
# old $(...) capture. The EXIT trap in cmd_update removes $UPD_OUT.
UPD_OUT=""
UPD_LABEL=""
UPD_FERR=""

upd_run() { # cmd... -> cmd's status (0 or 1); captured output in $UPD_FERR
	if [[ -z $UPD_OUT ]]; then
		UPD_FERR=$("$@" 2>&1) && return 0
		return 1
	fi
	"$@" >"$UPD_OUT" 2>&1 &
	local pid=$!
	if [[ -t 1 ]]; then
		while kill -0 "$pid" 2>/dev/null; do
			spin_next
			printf '\r  %s %s' "$SPIN" "$UPD_LABEL"
			sleep 1
		done
		printf '\r\033[K'
	fi
	wait "$pid"
	local rc=$?
	UPD_FERR=$(<"$UPD_OUT")
	return "$rc"
}

cmd_update() {
	local check=0 force=0 want="" have_want=0
	while (($#)); do
		case $1 in
		--check | -n) check=1 ;;
		--force | -f) force=1 ;;
		--help | -h)
			printf 'Usage: ./cli.sh update [REF] [--check] [--force]\n\n'
			printf '  Fast-forwards this checkout to the latest version tag (or REF).\n'
			printf '  With no version tag it stops and says so.\n'
			printf '  --check fetches, then reports only: exit 0 up to date, 1 update\n'
			printf '  available. Nothing is changed with --check.\n'
			printf '  --force discards local tracked changes and resets hard to REF,\n'
			printf '  ignoring divergence (used when a normal update hits a git error).\n'
			return 0
			;;
		-*)
			printf 'cli: unknown option "%s"\n' "$1" >&2
			return 2
			;;
		*)
			want=$1
			have_want=1
			;;
		esac
		shift
	done
	if ((check && force)); then
		printf 'cli: --check and --force cannot be combined\n' >&2
		return 2
	fi

	command -v git >/dev/null 2>&1 || {
		printf 'cli: update needs git\n' >&2
		return 1
	}
	if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
		printf 'cli: %s is not a git checkout, so it cannot update itself\n' "$ROOT" >&2
		printf 'cli: clone the repository instead of copying the folder.\n' >&2
		return 1
	fi

	if ((! check)) && ! cli_gate "update this checkout to ${want:-the latest version tag}"; then
		printf '  ./cli.sh update --check shows what is new.\n'
		cli_gate_rc
		return
	fi

	local ref refname old behind ahead dirty
	old=$(git -C "$ROOT" describe --tags --always 2>/dev/null || printf '%s' "$TOOLBOX_VERSION")

	UPD_OUT=$(mktemp "${TMPDIR:-/tmp}/toolbox-update.XXXXXX" 2>/dev/null) || UPD_OUT=""
	trap '[[ -n $UPD_OUT ]] && rm -f "$UPD_OUT"' EXIT

	if [[ -t 1 ]]; then
		UPD_LABEL="Fetching origin…"
	else
		printf '  %s\t%s\n' "fetching" "origin…"
	fi
	if ! upd_run git -C "$ROOT" fetch --tags --force --prune origin; then
		printf 'cli: fetch failed\n%s\n' "$UPD_FERR" >&2
		return 1
	fi

	if ((have_want)); then
		ref=$want
	else
		ref=$(latest_tag) || {
			printf 'cli: no version tag found on origin\n' >&2
			printf 'cli: tag a release (git tag vX.Y.Z) and push it, or pass a REF\n' >&2
			return 1
		}
	fi
	refname=$ref
	if ! git -C "$ROOT" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1; then
		# A tag clone has no local branch; try the fetched remote branch instead.
		if [[ $ref != origin/* ]] &&
			git -C "$ROOT" rev-parse --verify --quiet "origin/$ref^{commit}" >/dev/null 2>&1; then
			ref="origin/$ref"
		else
			printf 'cli: unknown ref "%s" (no such branch or tag)\n' "$refname" >&2
			return 1
		fi
	fi

	behind=$(git -C "$ROOT" rev-list --count "HEAD..$ref" 2>/dev/null || printf 0)
	ahead=$(git -C "$ROOT" rev-list --count "$ref..HEAD" 2>/dev/null || printf 0)

	# Forced update: compare HEAD to the target commit directly (rev-list is
	# unreliable on the --depth 1 tag clone bootstrap writes) and hard-reset when
	# they differ. This discards local tracked changes and ignores divergence;
	# git-ignored state such as settings.conf is untouched by reset --hard.
	if ((force)); then
		local target have
		target=$(git -C "$ROOT" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null) || {
			printf 'cli: cannot resolve "%s" to a commit\n' "$refname" >&2
			return 1
		}
		have=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)
		local newf
		newf=$(git -C "$ROOT" describe --tags --always "$ref" 2>/dev/null || printf '%s' "$refname")
		if [[ "$target" == "$have" ]]; then
			printf '  up to date  %s\n' "$old"
			return 0
		fi
		if [[ -t 1 ]]; then
			UPD_LABEL="Updating $old -> $newf (forced)…"
		else
			printf '  %s\t%s -> %s (forced)\n' "updating" "$old" "$newf"
		fi
		if ! upd_run git -C "$ROOT" reset --hard "$target"; then
			printf 'cli: forced update failed\n%s\n' "$UPD_FERR" >&2
			return 1
		fi
		printf '\n  Updated to %s. Restart the toolbox to use it.\n\n' \
			"$(git -C "$ROOT" describe --tags --always 2>/dev/null || printf '%s' "$newf")"
		return 0
	fi

	if ((behind == 0)); then
		printf '  up to date  %s\n' "$old"
		((ahead > 0)) && printf '  %s local commit(s) not on %s\n' "$ahead" "$refname"
		return 0
	fi

	local new
	new=$(git -C "$ROOT" describe --tags --always "$ref" 2>/dev/null || printf '%s' "$refname")
	if ((check)); then
		printf '\n  update available  %s -> %s  (%s commit(s) behind %s)\n\n' \
			"$old" "$new" "$behind" "$refname"
		git -C "$ROOT" log --oneline -n 10 "HEAD..$ref" 2>/dev/null
		printf '\n  Run: ./cli.sh update\n\n'
		return 1
	fi

	dirty=$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null)
	if [[ -n $dirty ]]; then
		printf 'cli: local changes would be at risk; commit or stash them first:\n%s\n' "$dirty" >&2
		printf 'cli: or run `toolbox update --force` to discard them and reset to %s\n' "$refname" >&2
		return 1
	fi
	if ((ahead > 0)); then
		printf 'cli: %s local commit(s) diverge from %s; not fast-forwarding\n' "$ahead" "$refname" >&2
		printf 'cli: or run `toolbox update --force` to reset to %s\n' "$refname" >&2
		return 1
	fi

	if [[ -t 1 ]]; then
		UPD_LABEL="Updating $old -> $new"
	else
		printf '  %s\t%s -> %s\n' "updating" "$old" "$new"
	fi
	if ! upd_run git -C "$ROOT" merge --ff-only "$ref"; then
		printf 'cli: fast-forward failed\n%s\n' "$UPD_FERR" >&2
		return 1
	fi
	printf '\n  Updated to %s. Restart the toolbox to use it.\n\n' \
		"$(git -C "$ROOT" describe --tags --always 2>/dev/null || printf '%s' "$new")"
	return 0
}

# --- Update-available check ---------------------------------------------------
# Once a day the toolbox TUI asks the origin remote for its newest vX.Y.Z tag
# (git ls-remote, in a background job after the first frame) and, when that tag
# is newer than this checkout's version, puts up the shared update box
# (lib/tui.sh draw_update_box). The result is cached in `.update-check` next
# to cli.sh — checked epoch, newest tag seen, the tag the user dismissed and
# the build that dismissed it (that version then stays quiet on that build
# until an even newer one appears). A cache written before this field existed
# has no build to attribute the snooze to, so it does not suppress a popup.
# Failed attempts cache the try time too, so an offline machine is not asked
# every launch. TOOLBOX_NO_UPDATE_CHECK=1 turns the automatic check off; the U
# key in the TUI always checks on demand. Git checkouts with an origin remote
# only: a tarball copy has no remote to ask and `update` cannot run there.
UPD_TTL=86400
UPD_C_CHECKED=0
UPD_C_LATEST=""
UPD_C_DISMISSED=""
UPD_LATEST=""
UPD_DISMISSED=""
UPD_C_SNOOZE_BASE=""
UPD_CHECKING=0
UPD_MANUAL=0

upd_now() { # -> UPD_NOW: epoch seconds (EPOCHSECONDS is a builtin on bash 5)
	UPD_NOW=${EPOCHSECONDS:-}
	[[ $UPD_NOW =~ ^[0-9]+$ ]] || UPD_NOW=$(date +%s 2>/dev/null)
	[[ $UPD_NOW =~ ^[0-9]+$ ]] || UPD_NOW=0
}

upd_cache_read() { # .update-check -> UPD_C_CHECKED / UPD_C_LATEST / UPD_C_DISMISSED / UPD_C_SNOOZE_BASE
	UPD_C_CHECKED=0
	UPD_C_LATEST=""
	UPD_C_DISMISSED=""
	UPD_C_SNOOZE_BASE=""
	local f="$ROOT/.update-check" k v
	[[ -r $f ]] || return 0
	while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
		k=${k%$'\r'}
		v=${v%$'\r'}
		case $k in
		checked) [[ $v =~ ^[0-9]+$ ]] && UPD_C_CHECKED=$v ;;
		latest) [[ $v =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] && UPD_C_LATEST=$v ;;
		dismissed) [[ $v =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] && UPD_C_DISMISSED=$v ;;
		snooze_base)
			[[ $v =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] &&
				UPD_C_SNOOZE_BASE=$v
			;;
		esac
	done <"$f"
	return 0
}

upd_cache_write() { # latest [checked epoch] -> rewrite the cache, keeping the snooze
	local latest=$1 checked=${2:-} f="$ROOT/.update-check" tmp snooze_base
	[[ $latest =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || latest=""
	[[ $checked =~ ^[0-9]+$ ]] || {
		upd_now
		checked=$UPD_NOW
	}
	snooze_base=${UPD_C_SNOOZE_BASE:-}
	[[ $snooze_base =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || snooze_base=""
	tmp="$f.tmp.$$"
	{
		printf 'checked=%s\n' "$checked"
		printf 'latest=%s\n' "$latest"
		printf 'dismissed=%s\n' "$UPD_C_DISMISSED"
		printf 'snooze_base=%s\n' "$snooze_base"
	} >"$tmp" 2>/dev/null || return 1
	mv "$tmp" "$f" 2>/dev/null || {
		rm -f "$tmp"
		return 1
	}
	UPD_C_CHECKED=$checked
	UPD_C_LATEST=$latest
	UPD_C_SNOOZE_BASE=$snooze_base
	return 0
}

upd_due() { # 0 when the automatic check is due (no cache, or a day old)
	upd_cache_read
	upd_now
	((UPD_NOW - UPD_C_CHECKED >= UPD_TTL))
}

upd_base_tag() { # -> UPD_BASE: this build's release tag, '' for a dev build
	UPD_BASE=${TOOLBOX_VERSION%%+dev}
	[[ $UPD_BASE =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || UPD_BASE=""
}

upd_latest_remote() { # newest vX.Y.Z tag on origin; prints it, or nothing
	command -v git >/dev/null 2>&1 || return 0
	local out line tag best=""
	out=$(git -C "$ROOT" ls-remote --tags --refs origin 2>/dev/null) || return 0
	while IFS= read -r line; do
		case $line in
		*"refs/tags/"*) tag=${line##*refs/tags/} ;;
		*) continue ;;
		esac
		tag=${tag%$'\r'}
		[[ $tag =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || continue
		if [[ -z $best ]] || version_gt "$tag" "$best"; then best=$tag; fi
	done <<EOF
$out
EOF
	printf '%s' "$best"
}

upd_check_job() { # background worker: refresh the cache from origin
	upd_cache_read
	local latest=""
	if command -v git >/dev/null 2>&1 && [[ -e $ROOT/.git ]]; then
		latest=$(upd_latest_remote)
	fi
	# An unreachable remote keeps the last tag seen (and the try time), so a
	# known-newer release does not go quiet just because we are offline now.
	[[ -n $latest ]] || latest=$UPD_C_LATEST
	upd_cache_write "$latest"
}

upd_maybe_popup() { # manual: cache values -> popup, or a toast when asked by hand
	local manual=${1:-0}
	upd_base_tag
	if [[ -z $UPD_BASE ]]; then
		((manual)) && toast "no released version to compare (this build is $TOOLBOX_VERSION)" "$YE"
		return 0
	fi
	if [[ -z $UPD_LATEST ]]; then
		((manual)) && toast "update check failed — no remote tags seen" "$YE"
		return 0
	fi
	if version_gt "$UPD_LATEST" "$UPD_BASE"; then
		# Snoozed: this exact version was dismissed on this same build and
		# nobody asked now. A snooze from another build (or a cache written
		# before the build was recorded) must not silence this one.
		if [[ $UPD_LATEST == "$UPD_DISMISSED" && -n $UPD_C_SNOOZE_BASE &&
			$UPD_C_SNOOZE_BASE == "$UPD_BASE" ]] && ! ((manual)); then
			return 0
		fi
		UPD_FROM=$UPD_BASE
		UPD_TO=$UPD_LATEST
		UPD_CMD="toolbox update"
		UPD_POPUP=1
	elif ((manual)); then
		toast "up to date ($UPD_BASE)" "$GR"
	fi
	return 0
}

upd_apply() { # a check job finished: cache -> popup/toast decision
	upd_cache_read
	UPD_LATEST=$UPD_C_LATEST
	UPD_DISMISSED=$UPD_C_DISMISSED
	upd_badge_set "$UPD_LATEST" # the header badge (lib/tui.sh), not snoozed
	upd_maybe_popup "$UPD_MANUAL"
	UPD_MANUAL=0
	UPD_CHECKING=0
}

upd_seed_popup() { # startup: popup straight from the cache, no job needed
	upd_cache_read
	UPD_LATEST=$UPD_C_LATEST
	UPD_DISMISSED=$UPD_C_DISMISSED
	upd_maybe_popup 0
}

upd_start_check() { # manual -> 0 when the background check is running
	local manual=${1:-0}
	if ((UPD_CHECKING)); then
		# Asking again mid-check only upgrades that check to a manual one.
		if ((manual)); then
			UPD_MANUAL=1
			toast "checking for updates…" "$YE"
		fi
		return 1
	fi
	# The stamp job (run_tui) owns the one background slot first; bash's
	# dynamic scope lets this see its local `stamping` (unset elsewhere).
	if ((manual && ${stamping:-0})); then
		toast "startup check still running — try again in a moment" "$YE"
		return 1
	fi
	((manual)) && UPD_MANUAL=1
	if bg_start upd_check_job; then
		UPD_CHECKING=1
		return 0
	fi
	UPD_MANUAL=0
	((manual)) && toast "could not start the update check" "$YE"
	return 1
}

upd_dismiss() { # popup answered: snooze this version in the cache
	UPD_POPUP=0
	[[ -n $UPD_TO ]] || return 0
	upd_cache_read
	UPD_C_DISMISSED=$UPD_TO
	[[ -n $UPD_BASE ]] && UPD_C_SNOOZE_BASE=$UPD_BASE
	# Keep the original try time: dismissing must not restart the daily clock.
	upd_cache_write "$UPD_C_LATEST" "$UPD_C_CHECKED"
	UPD_DISMISSED=$UPD_TO
}

# --- State ------------------------------------------------------------------
SEL=0
OFF=0
GTAB=all
GTAB_LIST=()
QUERY=""
SEARCHING=0
HELP=0
SETTINGS=0
SET_ROW=0
SET_XLAB=(Notify)
TOAST=""
TOASTC=""
COUNT=0
COLS=80
ROWS=24
NAMEW=18
DET_W=30
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
L=()
TB=""
TBP=""
TAB_HITS=()
S_BAR=""
DL=()

# --- Render pieces ----------------------------------------------------------
list_row() { # filtered index -> LR is exactly NAMEW+15 cells
	local i=$1 nm st sc dotc
	fit_to nm "${F_NAMES[$i]}" "$NAMEW"
	if ((F_OK[$i])); then
		st="ready"
		sc=$GR
		dotc=$CY
	else
		st="missing"
		sc=$RE
		dotc=$RE
	fi
	printf -v st '%*s' 10 "$st"
	if ((i == SEL)); then
		LR="${SB}${A}▌${R}${SB} ${dotc}●${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
	else
		LR="  ${dotc}●${R} ${TX}${nm}${R} ${sc}${st}${R}"
	fi
}

build_details() {
	DL=()
	if ((COUNT == 0)); then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R} ${B}f${R}${TX} then looks${R}")
		DL+=("${TX}inside every tool.${R}")
		return
	fi
	local i=${F_IDX[$SEL]} desc line word _r
	det_head "${F_LABELS[$SEL]}"
	desc=${F_DESCS[$SEL]}
	line=""
	for word in $desc; do
		if ((${#line} == 0)); then
			line="$word"
		elif ((${#line} + 1 + ${#word} <= DET_W)); then
			line+=" $word"
		else
			DL+=("${TX}${line}${R}")
			line="$word"
		fi
	done
	[[ -n $line ]] && DL+=("${TX}${line}${R}")
	DL+=("")
	det_field command "./cli.sh ${F_NAMES[$SEL]}"
	det_field folder "tools/${F_NAMES[$SEL]}"
	det_field entry "${T_ENTRIES[$i]}"
	det_field group "${T_GROUPS[$i]:-other}"
	if ((F_OK[$SEL])); then det_field state "ready"; else det_field state "missing entry"; fi
	DL+=("")
	if ((F_OK[$SEL])); then
		DL+=("${GR}●${R}${TX} ready${R}  ${DI}·${R}  ${B}Enter${R}${DI} to run${R}")
	else
		DL+=("${RE}○${R}${TX} missing entry${R}  ${DI}·${R}  ${TX}check ${B}tool.conf${R}")
	fi
}

build_tabs() {
	# Group tabs: ALL plus each non-empty group (fixed order, `other` only
	# when a tool has no valid group). Fills the sheet-tab arrays and calls
	# the lib's sheet_tabs for the DESIGN.md §5 degrade order, so the
	# dispatcher keeps no second copy of the tab-row logic. GTAB_LIST maps
	# a TAB_HITS index back to its group name; an active group that no
	# longer exists falls back to ALL.
	local -a gnames=(system network dev data other)
	local -a gfull=(SYSTEM NETWORK DEV DATA OTHER)
	local -a gabbr=(SYS NET DEV DATA OTHER)
	local gi i cnt
	GTAB_LIST=(all)
	SHEET_FULL=(ALL)
	SHEET_ABBR=(ALL)
	SHEET_COUNTED=(1)
	CNT=("$TOTAL")
	for ((gi = 0; gi < 5; gi++)); do
		cnt=0
		for ((i = 0; i < TOTAL; i++)); do
			[[ ${T_GROUPS[$i]:-other} == "${gnames[$gi]}" ]] && cnt=$((cnt + 1))
		done
		if ((cnt > 0)); then
			GTAB_LIST+=("${gnames[$gi]}")
			SHEET_FULL+=("${gfull[$gi]}")
			SHEET_ABBR+=("${gabbr[$gi]}")
			SHEET_COUNTED+=(1)
			CNT+=("$cnt")
		fi
	done
	SHEETS=${#GTAB_LIST[@]}
	SHEET=0
	for ((i = 0; i < SHEETS; i++)); do
		[[ ${GTAB_LIST[$i]} == "$GTAB" ]] && SHEET=$i
	done
	((SHEET == 0)) && GTAB=all
	LOADED=1
	sheet_tabs
}

cycle_tab() { # +1 / -1: next/previous group tab (wraps)
	build_tabs
	local n=${#GTAB_LIST[@]} i di=0
	((n < 2)) && return 0
	for ((i = 0; i < n; i++)); do
		[[ ${GTAB_LIST[$i]} == "$GTAB" ]] && di=$i
	done
	di=$((di + $1))
	((di < 0)) && di=$((n - 1))
	((di >= n)) && di=0
	GTAB=${GTAB_LIST[$di]}
	QUERY=""
	SEL=0
	OFF=0
	build_list
}

set_tab_idx() { # mouse: TAB_HITS sheet index -> that group tab
	local i=$1
	((i < 0 || i >= ${#GTAB_LIST[@]})) && return 0
	GTAB=${GTAB_LIST[$i]}
	QUERY=""
	SEL=0
	OFF=0
	build_list
}

render_full() {
	local cols=$COLS rows=$ROWS
	local lw=$((cols * 46 / 100))
	((lw < 36)) && lw=36
	((lw > cols - 26)) && lw=$((cols - 26))
	local rw=$((cols - lw - 1))
	NAMEW=$((lw - 15))
	((NAMEW < 10)) && NAMEW=10
	DET_W=$((rw - 1))

	local _r _s
	dwg_tag
	hdr_ver "$cols" "CLI TOOLBOX" "${DWP}${OS_NAME} · ${SHELL_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  CLI TOOLBOX  ${HVP}" \
		"${DW}${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${DWP}${OS_NAME} · ${SHELL_NAME}" "$cols"
	L+=("$_s")
	local sub="one entry point for every terminal tool"
	local rp2="${TOTAL} tools"
	spread_to _s "  ${DI}${sub}${R}" "  ${sub}" "${DI}${rp2}${R}" "$rp2" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	local content_end=$((rows - 3))
	TAB_Y=4
	LIST_TOP=6
	LIST_BOTTOM=$content_end
	local vis=$((content_end - 6 + 1))
	((vis < 1)) && vis=1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0

	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		local first last tailc tailp
		if ((COUNT == 0)); then
			first=0
			last=0
		else
			first=$((OFF + 1))
			last=$((OFF + vis))
			((last > COUNT)) && last=$COUNT
		fi
		tailp=" ${first}-${last} / ${COUNT} "
		tailc="${DI}${tailp}${R}"
		spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
		L+=("$_s")
	fi
	joint_rule_to _r "$cols" "$lw" "┬"
	L+=("${RU}${_r}${R}")

	build_details
	local k fi right
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then list_row "$fi"; else spaces_to LR "$lw"; fi
		right="${DL[$k]:-}"
		((${#right} > DET_W)) && clip_to right "$right" "$DET_W"
		L+=("${LR}${RU}│${R}${right}")
	done

	joint_rule_to _r "$cols" "$lw" "┴"
	L+=("${RU}${_r}${R}")
	local keys updseg=""
	if ((cols >= 108)); then
		# U joins the legend only where the plain row still fits the width.
		((cols >= 124)) && updseg="${B}U${R}${DI} updates   ${R}"
		keys="  ${B}↑↓${R}${DI} move   ${R}${B}Enter${R}${DI} run   ${R}${B}←→${R}${DI} tabs   ${R}${B}/${R}${DI} search   ${R}${B}r${R}${DI} rescan   ${R}${updseg}${B}s${R}${DI} settings   ${R}${B}?${R}${DI} help   ${R}${B}q${R}${DI} quit${R}"
	else
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
	fi
	L+=("$keys")
	local status statusp
	if [[ -n $TOAST ]]; then
		status="${TOASTC}  ${TOAST}${R}"
		statusp="  ${TOAST}"
	elif ((cols >= 106)); then
		status="  ${CY}●${R}${DI} ready  ·  click a row to select, click again to run${R}"
		statusp="  ● ready  ·  click a row to select, click again to run"
	else
		status="  ${CY}●${R}${DI} ready  ·  Enter runs the selected tool${R}"
		statusp="  ● ready  ·  Enter runs the selected tool"
	fi
	sheet_tag 1 1
	local rinf="${DI}${COUNT} shown  ·  ${TOTAL} tools${R}  ${RU}│${R}  ${SH}"
	local rinfp="${COUNT} shown  ·  ${TOTAL} tools  │  ${SHP}"
	if ((cols - ${#statusp} - ${#rinfp} < 4)); then
		rinf="${DI}${COUNT} shown  ·  ${TOTAL} tools${R}"
		rinfp="${COUNT} shown  ·  ${TOTAL} tools"
	fi
	if ((cols - ${#statusp} - ${#rinfp} < 4)); then
		rinf=""
		rinfp=""
	fi
	spread_to _s "$status" "$statusp" "$rinf" "$rinfp" "$cols"
	L+=("$_s")

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

render_compact() {
	local cols=$COLS rows=$ROWS
	if ((cols < 40 || rows < 8)); then
		small_notice "the toolbox needs at least 40×8 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi

	local _r _s
	hdr_ver "$cols" "CLI TOOLBOX" "${OS_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  CLI TOOLBOX  ${HVP}" \
		"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	TAB_Y=3
	local vis=$((rows - 6))
	((vis < 1)) && vis=1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0

	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		local first last tailc tailp
		if ((COUNT == 0)); then
			first=0
			last=0
		else
			first=$((OFF + 1))
			last=$((OFF + vis))
			((last > COUNT)) && last=$COUNT
		fi
		tailp=" ${first}-${last} / ${COUNT} "
		tailc="${DI}${tailp}${R}"
		spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
		L+=("$_s")
	fi
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	LIST_TOP=5
	LIST_BOTTOM=$((rows - 2))
	local k fi namew name label labelw dotc
	namew=$((cols / 3))
	((namew < 8)) && namew=8
	((namew > 20)) && namew=20
	labelw=$((cols - namew - 6))
	((labelw < 6)) && labelw=6
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi >= COUNT)); then
			spaces_to _s "$cols"
			L+=("$_s")
			continue
		fi
		fit_to name "${F_NAMES[$fi]}" "$namew"
		fit_to label "${F_LABELS[$fi]}" "$labelw"
		if ((F_OK[$fi])); then dotc=$CY; else dotc=$RE; fi
		if ((fi == SEL)); then
			L+=("${SB}${A}▌${R}${SB} ${dotc}●${R}${SB} ${B}${TX}${name}${R}${SB} ${DI}${label}${R}")
		else
			L+=("  ${dotc}●${R} ${TX}${name}${R} ${DI}${label}${R}")
		fi
	done

	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")
	local keys kp rinf="" rinfp=""
	if ((cols >= 72)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}←→${R}${DI} tabs  ${R}${B}/${R}${DI} find  ${R}${B}s${R}${DI} settings  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
		kp="  ↑↓ move  ⏎ run  ←→ tabs  / find  s settings  ? help  q quit"
	elif ((cols >= 56)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}←→${R}${DI} tabs  ${R}${B}?${R}${DI} help${R}"
		kp="  ↑↓ move  ⏎ run  ←→ tabs  ? help"
	else
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help${R}"
		kp="  ↑↓ move  ⏎ run  / find  ? help"
	fi
	if ((cols - ${#kp} >= 26)); then
		rinfp="${COUNT} shown"
		rinf="${DI}${rinfp}${R}"
	fi
	spread_to _s "$keys" "$kp" "$rinf" "$rinfp" "$cols"
	L+=("$_s")

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

render() {
	get_size
	L=()
	local compact=0
	[[ $DENSITY == compact ]] && compact=1
	[[ $DENSITY == auto ]] && ((COLS < 64 || ROWS < 16)) && compact=1
	if ((compact)); then
		render_compact
		return
	fi
	if ((COLS < 64 || ROWS < 16)); then
		small_notice "this UI needs at least 64×16 (now ${COLS}×${ROWS})."
		while ((${#L[@]} < ROWS)); do L+=(""); done
		draw_frame
		return
	fi
	render_full
}

draw_help() {
	local -a hl=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last tool"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      run the selected tool"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}    switch tool group"
		"${B}/${R}              search tools"
		"${B}f${R}              find a text in the lists of every tool"
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}r${R}              rescan tools/"
		"${B}@${R}              open the toolbox on another machine (ssh)"
		"${B}L${R}              action log: what the tools ran for you"
		"${B}R${R}              runbooks: lists of steps, walked one by one"
		"${B}U${R}              check for updates"
		"${B}u${R}              remove the ${COMMAND_NAME} command"
		"${B}?${R}              toggle this help"
		"${B}q${R}              quit"
		""
		"${DI}mouse${R}          click to select · click again to run"
		"${DI}               wheel to scroll"
		""
	)
	# help_box (lib/tui.sh) fits the list to short terminals; draw_settings is
	# shared as is.
	BOX=("${hl[@]}")
	help_box
}

# --- Actions and input ------------------------------------------------------
launch_selected() {
	((COUNT == 0)) && {
		toast "nothing selected" "$YE"
		return
	}
	if ((! F_OK[$SEL])); then
		toast "${F_NAMES[$SEL]}: entry file is missing" "$RE"
		return
	fi
	local i=${F_IDX[$SEL]}
	local name=${F_NAMES[$SEL]}
	local path="${T_DIRS[$i]}/${T_ENTRIES[$i]}"
	if [[ ! -x $path && $path != *.sh ]]; then
		toast "${F_NAMES[$SEL]}: not executable" "$RE"
		return
	fi

	if [[ -x $path ]]; then host_tool "$name" "$path"; else host_tool "$name" bash "$path"; fi
	local rc=$HOST_TOOL_RC
	if ((rc == HOST_RC_QUIT)); then
		QUIT_ALL=1
		return
	fi
	build_list # the tool may have changed something on disk
	if ((rc == HOST_RC_BACK)); then
		toast "back from $name" "$MU"
	elif ((rc == 0)); then
		toast "$name closed" "$MU"
	else
		toast "$name failed (code $rc)" "$RE"
	fi
}

# TUI `u`: remove the launcher command, in the same confirmed-outside-the-TUI
# style as the agents tool's uninstall (DESIGN.md §6).
remove_command() {
	local shim
	if ! shim=$(current_shim); then
		toast "no ${COMMAND_NAME} command on PATH to remove" "$YE"
		return
	fi
	local name=${shim##*/} dir=.
	case $shim in */*) dir=${shim%/*} ;; esac

	stamping=0 # term_open stops run_tui's background stamp job
	UPD_CHECKING=0
	UPD_MANUAL=0
	term_open "Remove the $name command"
	printf '  command : %s\n' "$shim"
	printf '  keeps   : this folder, your settings and every tool\n\n'

	local rc=2
	if confirm_yes "  Remove it? [y/N] "; then
		# Keep the folder: the running toolbox lives in it. Hiding TOOLBOX_SHIM
		# makes cmd_uninstall remove only the command (via_shim=0), not the dir.
		local _saved_shim=${TOOLBOX_SHIM:-}
		unset TOOLBOX_SHIM
		cmd_uninstall --name "$name" --bin "$dir"
		rc=$?
		[[ -n $_saved_shim ]] && TOOLBOX_SHIM=$_saved_shim
	else
		printf '  cancelled — nothing removed.\n'
	fi
	case $rc in
	0) ACT_RES="$GR✔ removed$R" ;;
	2) ACT_RES="${DI}nothing removed$R" ;;
	*) ACT_RES="$RE✖ could not remove it$R" ;;
	esac
	term_close
	if ((rc == 0)); then
		toast "$name command removed" "$GR"
	elif ((rc == 2)); then
		toast "uninstall cancelled" "$MU"
	else toast "could not remove $name" "$RE"; fi
}

handle_mouse() {
	((SETTINGS)) && return
	local b x y act s="$1"
	act="${s: -1}"
	s="${s%?}"
	IFS=';' read -r b x y <<<"$s"
	[[ $b =~ ^[0-9]+$ ]] || return
	if ((b >= 64)); then
		if ((b == 64)); then move_sel -3; elif ((b == 65)); then move_sel 3; fi
		return
	fi
	((b & 32)) && return
	(((b & 3) != 0)) && return
	[[ $act == "M" ]] || return
	local h hs rest he hm
	for h in ${TAB_HITS[@]+"${TAB_HITS[@]}"}; do
		rest=${h#*:}
		hs=${h%%:*}
		he=${rest%%:*}
		hm=${rest#*:}
		if ((y == TAB_Y && x >= hs && x <= he)); then
			set_tab_idx "$hm"
			return
		fi
	done
	if ((y >= LIST_TOP && y <= LIST_BOTTOM)); then
		local idx=$((OFF + y - LIST_TOP))
		if ((idx < COUNT)); then
			if ((idx == SEL)); then launch_selected; else SEL=$idx; fi
		fi
	fi
}

handle_ev() {
	EV="${1:-${EV:-}}"
	local k
	if ((SEARCHING)); then
		case "$EV" in
		ENTER) SEARCHING=0 ;;
		ESC | CTRLC)
			SEARCHING=0
			QUERY=""
			SEL=0
			OFF=0
			build_list
			;;
		BACKSPACE)
			QUERY="${QUERY%?}"
			SEL=0
			OFF=0
			build_list
			;;
		UP) move_sel -1 ;;
		DOWN) move_sel 1 ;;
		KEY:*)
			k="${EV#KEY:}"
			QUERY+="$k"
			SEL=0
			OFF=0
			build_list
			;;
		esac
		# Explicit 0: a bare return would pass on build_list's last status
		# (1 when its final ((SEL < 0)) test is false) and the loop would quit.
		return 0
	fi

	if ((SETTINGS)); then
		case "$EV" in
		UP | KEY:k) ((SET_ROW > 0)) && SET_ROW=$((SET_ROW - 1)) || SET_ROW=3 ;;
		DOWN | KEY:j) ((SET_ROW < 3)) && SET_ROW=$((SET_ROW + 1)) || SET_ROW=0 ;;
		LEFT | KEY:h) ((SET_ROW > 2)) || change_setting -1 ;;
		ENTER) if ((SET_ROW > 2)); then notify_screen; else change_setting 1; fi ;;
		RIGHT | KEY:l | TAB) ((SET_ROW > 2)) || change_setting 1 ;;
		KEY:s | ESC) SETTINGS=0 ;;
		EOF) return 1 ;;
		KEY:Q | CTRLC)
			QUIT_ALL=1
			return 1
			;;
		esac
		return 0
	fi

	# The update-available box is modal: the first key or click only puts it
	# away (and snoozes that version); it does not also act as that key.
	# Search and settings already returned above, and draw_frame keeps the
	# box under HELP, so while HELP is open it simply waits.
	if ((UPD_POPUP && ! HELP)); then
		case "$EV" in
		RESIZE | NONE | TICK) ;;
		*) upd_dismiss ;;
		esac
		return 0
	fi

	case "$EV" in
	RESIZE) return 0 ;; # read_ev already measured the new size (size_changed)
	NONE) return 0 ;;
	EOF | KEY:q) return 1 ;;
	ESC)
		((HELP)) || search_drop
		HELP=0
		SETTINGS=0
		;;
	UP | KEY:k) move_sel -1 ;;
	DOWN | KEY:j) move_sel 1 ;;
	LEFT | KEY:h | SHIFTTAB) cycle_tab -1 ;;
	RIGHT | KEY:l | TAB) cycle_tab 1 ;;
	PGUP) move_sel -8 ;;
	PGDN) move_sel 8 ;;
	HOME | KEY:g) SEL=0 ;;
	END | KEY:G) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
	ENTER | KEY:o) launch_selected ;;
	KEY:/) SEARCHING=1 ;;
	KEY:f) find_screen ;;
	KEY:L) show_log ;;
	KEY:R) runbook_screen ;;
	KEY:U) upd_start_check 1 ;;
	KEY:u) remove_command ;;
	KEY:s)
		SETTINGS=1
		HELP=0
		notify_row
		;;
	KEY:\?)
		HELP=$((! HELP))
		((HELP)) && SETTINGS=0
		;;
	KEY:r)
		toast "rescanning tools…" "$YE"
		render
		load_tools
		build_list
		toast "tools rescanned" "$GR"
		;;
	KEY:Q | CTRLC)
		QUIT_ALL=1
		return 1
		;;
	KEY:@) remote_screen ;;
	MOUSE:*) handle_mouse "${EV#MOUSE:}" ;;
	esac
	return 0
}

# --- Interactive loop -------------------------------------------------------
run_tui() {
	require_lib
	TUI_TITLE="CLI TOOLBOX"
	TUI_NAME="the toolbox"
	TUI_DWG="TBX-000"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	refresh_size
	build_list

	detect_os # OS_NAME, SHELL_NAME (lib/tui.sh)

	QUIT_ALL=0
	init_term
	trap 'bg_cleanup; restore_term' EXIT
	trap 'bg_cleanup; restore_term; ((HOSTED)) && exit "$HOST_RC_QUIT"; exit 130' INT TERM HUP
	printf '\e[2J\e[H'

	# No stamp yet (an install from before stamping, a fresh clone) or HEAD has
	# moved past it: re-stamp in the background, git never runs in front of the
	# UI. The header picks the new version up when the job ends.
	local stamping=0 want_stamp=0 draw=1
	if [[ $TOOLBOX_VERSION == dev || $TOOLBOX_VERSION == *+dev ]] && [[ -e $ROOT/.git ]] &&
		command -v git >/dev/null 2>&1; then
		want_stamp=1
	fi

	# Update check (see upd_check_job): seed the popup from the cache at
	# once, and queue one background check when the cache is a day old.
	# It runs after the stamp job, which owns the same bg slot first.
	local upd_want=0
	if [[ -z ${TOOLBOX_NO_UPDATE_CHECK:-} ]]; then
		upd_seed_popup
		upd_due && upd_want=1
	fi

	while :; do
		if ((stamping)); then
			bg_poll
			if (($? != 1)); then # finished (0) or died (2): read whatever is on disk
				stamping=0
				draw=1
				resolve_version "$ROOT"
				# A version stamped just now is the one to compare against.
				[[ -z ${TOOLBOX_NO_UPDATE_CHECK:-} ]] && upd_seed_popup
			fi
		fi
		if ((UPD_CHECKING)); then
			bg_poll
			if (($? != 1)); then # finished or died: the cache says what happened
				draw=1
				upd_apply
			fi
		fi
		((draw || FR_DIRTY)) && draw_due
		draw=1
		# Fork only after the first frame is up (forks cost ~250 ms here).
		if ((want_stamp)); then
			want_stamp=0
			bg_start stamp_release && stamping=1
		elif ((upd_want && ! stamping && ! UPD_CHECKING)); then
			upd_want=0
			upd_start_check 0
		fi
		if ((stamping || UPD_CHECKING)); then EV_TICK=$TICK_TMO; else EV_TICK=0; fi
		read_ev || break
		if [[ $EV == TICK ]]; then
			draw=0 # the stamp job has no spinner: nothing on screen changes
			continue
		fi
		ev_settle
		handle_ev || break
		((QUIT_ALL)) && break # a hosted tool chose "quit all" (Q)
	done

	bg_cleanup
	if ((HOSTED)); then # opened over ssh by another toolbox (`@`)
		if ((QUIT_ALL)); then host_exit quit; else host_exit back; fi
		leave_term
		return 0
	fi
	restore_term
	printf '\n  %sBye — happy building.%s\n\n' "$A" "$R"
}

# --- Entry ------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	# --dry-run / --read-only: before or after any command, for every tool.
	args=()
	while (($#)); do
		case $1 in
		--dry-run) export TOOLBOX_DRY=1 ;;
		--read-only) export TOOLBOX_READONLY=1 ;;
		*) args+=("$1") ;;
		esac
		shift
	done
	set -- ${args[@]+"${args[@]}"}
	[[ -n ${_TUI_LIB_LOADED:-} ]] && gate_set
	case "${1:-}" in
	@*)
		cmd_remote "$@"
		exit $?
		;;
	list | ls)
		if [[ ${2:-} == --json ]]; then
			cmd_list_json
			exit $?
		fi
		cmd_list
		exit 0
		;;
	help | -h | --help)
		usage
		exit 0
		;;
	doctor)
		shift
		cmd_doctor "$@"
		exit $?
		;;
	notify)
		shift
		cmd_notify "$@"
		exit $?
		;;
	report)
		shift
		cmd_report "$@"
		exit $?
		;;
	export | import)
		cmd_settings "$@"
		exit $?
		;;
	find)
		shift
		cmd_find "$@"
		exit $?
		;;
	log)
		shift
		cmd_log "$@"
		exit $?
		;;
	runbook)
		shift
		need_runbooks || exit 1
		rb_cli "$@"
		exit $?
		;;
	version | -v | --version)
		cmd_version
		exit 0
		;;
	completion)
		shift
		cmd_completion "$@"
		exit $?
		;;
	install)
		shift
		cmd_install "$@"
		rc=$?
		((rc == 0)) && [[ -z ${GATE:-} ]] && stamp_release
		exit $rc
		;;
	uninstall)
		shift
		cmd_uninstall "$@"
		exit $?
		;;
	update)
		shift
		cmd_update "$@"
		rc=$?
		# HEAD may have moved to a new release: re-stamp the version.
		[[ -n ${GATE:-} ]] || stamp_release
		exit $rc
		;;
	"")
		if [[ -t 0 && -t 1 ]]; then
			run_tui
			exit "$EXIT_RC"
		fi
		usage
		cmd_list
		exit 0
		;;
	esac
	run_tool "$@"
	exit $?
fi
