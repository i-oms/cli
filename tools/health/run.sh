#!/usr/bin/env bash
# ============================================================================
#  HEALTH  (part of CLI TOOLBOX; shows the toolbox release version)
#  One status sheet for this machine; each finding names the tool that owns it.
#  Sheets 01 overview  02 checks  03 custom  04 history  05 schedule
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  sheet   Enter  open the owning tool
#         r rescan  R re-run one check  v view  m mute  t on/off  e edit
#         i new (override / custom check)  d remove  E edit the conf file
#         T trust custom.conf · test the hook (05)  N network checks  A auto-refresh  p hidden rows
#         M maintenance window  B runbook of a check  O open its tool  c clear
#         f security only  / find  ? help  s settings  q quit (b, Q: the toolbox)
#  Flags  -l / --list      plain report of every check (also without a TTY)
#         --check [NAME…]  one line per finding; exit 0 ok, 1 warn, 2 critical
#           --quiet        only problems     --trust  confirm custom.conf
#         --report [--md | --html | --prom]  the last run     --json  any of these
#         --conf FILE  --custom FILE  --state DIR  (or HEALTH_CONF, …)
#         -h / --help      this text
#  Env    HEALTH_OS=linux|macos|windows + HEALTH_FIXTURES=DIR replay captured
#         command output (tests); HEALTH_TMO seconds per probe (default 12)
#  Needs  bash; reads df, ps, systemctl, openssl, docker … when present.
# ============================================================================
#  Read-only: nothing here changes the system. Network checks (DNS, outbound,
#  HTTP / TCP / TLS probes) are off until you turn them on (N). Config:
#  checks.conf, custom.conf, state/ and settings.conf next to this script,
#  all git-ignored. Everything above the "The TUI" banner is library-free, so
#  --list, --check, --report and --help work from a lone copy of this folder.

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Health needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (see tools/nginx/run.sh).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SELF_ABS="$SCRIPT_DIR/${SELF##*/}"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
HL_ROOT="${SCRIPT_DIR}/../.."

# Shared TUI runtime and data libraries, resolved from this script (never
# $PWD). A lone copy of this folder has none of them: the non-interactive
# paths then use the one-line stand-ins below and say what they left out.
TUI_LIB="${HL_ROOT}/lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
for HL_L in util dates ports sched docker sshkeys pkgs told; do
	# shellcheck disable=SC1090
	[[ -r ${HL_ROOT}/lib/${HL_L}.sh ]] && . "${HL_ROOT}/lib/${HL_L}.sh"
done
unset HL_L
# The dry-run / read-only gate, which a lone copy has to read itself.
[[ -n ${_TUI_LIB_LOADED:-} ]] || GATE=${TOOLBOX_DRY:+dry}
[[ -n ${_TUI_LIB_LOADED:-} || -n $GATE ]] || GATE=${TOOLBOX_READONLY:+ro}
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() {
	shift
	"$@"
}
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_trust_ok() { [[ -r $1 && -r $2 && $(cksum <"$1") == "$(<"$2")" ]]; }
[[ -n ${_DK_LIB_LOADED:-} ]] || dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_civil() {
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3))
	((m <= 2)) && y=$((y - 1))
	local e=$(((y >= 0 ? y : y - 399) / 400))
	local o=$((y - e * 400))
	CIV=$((e * 146097 + o * 365 + o / 4 - o / 100 + (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1 - 719468))
}
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_to_iso() { DT=$(date -u -d "@$(($1 * 86400))" +%Y-%m-%d 2>/dev/null || date -u -r "$(($1 * 86400))" +%Y-%m-%d 2>/dev/null); }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$HL_ROOT"

# --- Files and options --------------------------------------------------------
HL_CONF=${HEALTH_CONF:-$SCRIPT_DIR/checks.conf}
HL_CUSTOM=${HEALTH_CUSTOM:-$SCRIPT_DIR/custom.conf}
HL_STATE=${HEALTH_STATE:-$SCRIPT_DIR/state}
HL_TMO=${HEALTH_TMO:-12}
HL_TAG=${HEALTH_TAG:-cli-toolbox-health-check}
HL_FX=${HEALTH_FIXTURES:-}
HL_BACKUP_STATE=${HEALTH_BACKUP_STATE:-$HL_ROOT/tools/backup/state}
HL_REPORTS=${REPORT_DIR:-$HL_ROOT/state/snapshots} # `toolbox report`: "accepted" names the baseline
HL_OS=""
HL_NOW=0
HL_TODAY=0
HL_ISO=""
TD="" # unique prefix of this run's probe files (no mkdir fork)

hl_os() { # -> HL_OS: linux | macos | windows (HEALTH_OS forces one, for fixtures)
	case ${HEALTH_OS:-} in
	linux | macos | windows)
		HL_OS=$HEALTH_OS
		return
		;;
	esac
	case ${OSTYPE:-} in
	msys* | cygwin* | win32*)
		HL_OS=windows
		[[ -n ${HEALTH_TMO:-} ]] || HL_TMO=60 # one PowerShell start alone takes 15-40 s on a busy host
		;;
	darwin*) HL_OS=macos ;;
	*) HL_OS=linux ;;
	esac
}

hl_now() { # -> HL_NOW (epoch), HL_TODAY (epoch days), HL_ISO (HEALTH_NOW for tests)
	HL_NOW=${HEALTH_NOW:-${EPOCHSECONDS:-$(date +%s)}}
	HL_TODAY=$((HL_NOW / 86400))
	dt_to_iso "$HL_TODAY"
	HL_ISO=$DT
}

hl_kb() { # KB -> HKB ("1.4M"; lib-free twin of the TUI's kb_human, for --list)
	local kb=$1
	if ((kb < 1024)); then
		HKB="${kb}K"
	elif ((kb < 1048576)); then
		HKB="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		HKB="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
}

hl_ago() { # seconds -> HA ("5m", "3h", "2d")
	local s=$1
	((s < 0)) && s=0
	if ((s < 90)); then
		HA="${s}s"
	elif ((s < 5400)); then
		HA="$((s / 60))m"
	elif ((s < 172800)); then
		HA="$((s / 3600))h"
	else
		HA="$((s / 86400))d"
	fi
}

hl_trim() { # var text : without leading / trailing blanks
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

# --- Check catalog ------------------------------------------------------------
# id | title | owner tool | dir | warn | crit | unit | os | net | multi | what | advice
#   dir   hi = bad when value >= threshold, lo = bad when value <= threshold
#   unit  % percent, n count, f flag (0 good, 1 bad), d days, h hours
#   os    l m w: where the check exists (Linux, macOS, Windows)
#   net   1 = contacts another host, runs only with network checks on
#   multi 1 = one row per instance (volume, certificate, job)
# A threshold of "-" means "never". checks.conf overrides warn / crit per
# check and per instance; nothing else of this table can be changed there.
K_ID=() K_TITLE=() K_OWNER=() K_DIR=() K_WARN=() K_CRIT=() K_UNIT=() K_OS=() K_NET=() K_MULTI=() K_WHAT=() K_ADV=()
hl_catalog() {
	local id title owner dir warn crit unit os net multi what adv n=0
	while IFS='|' read -r id title owner dir warn crit unit os net multi what adv; do
		[[ -n $id ]] || continue
		K_ID+=("$id") K_TITLE+=("$title") K_OWNER+=("$owner") K_DIR+=("$dir") K_WARN+=("$warn") K_CRIT+=("$crit")
		K_UNIT+=("$unit") K_OS+=("$os") K_NET+=("$net") K_MULTI+=("$multi") K_WHAT+=("$what") K_ADV+=("$adv")
		printf -v "_HC_$id" '%s' "$n"
		n=$((n + 1))
	done <<'EOF'
load|CPU load|proc|hi|100|200|%|lmw|0|0|5-minute load average as a share of the CPU cores (Windows: CPU busy now).|Find what is busy on the proc tool's TOP sheet.
memory|Memory|proc|hi|85|95|%|lmw|0|0|Memory in use, not counting what the kernel can give back (cache).|See the biggest processes in proc; add memory or stop a service.
swap|Swap|proc|hi|60|90|%|lmw|0|0|Swap (page file) in use. Heavy swap use means memory is short.|Find the process that grew (proc, sorted by memory).
disk|Disk space|disk|hi|85|95|%|lmw|0|1|How full each real volume is.|Free space with the disk tool: caches, large files, duplicates.
inodes|Inodes|disk|hi|85|95|%|lm|0|1|Inode use per volume: a volume can be "full" with free space left when it holds too many small files.|Look for folders with huge numbers of files (sessions, caches, mail queues).
mounts|Mounts|storage|hi|1|-|n|l|0|0|Volumes that fstab mounts read-write but are read-only now (the kernel remounts a failing disk read-only), and fstab entries that are not mounted.|Check dmesg for I/O errors; fsck the volume; mount -a for missing ones.
services|Failed services|services|hi|1|5|n|lmw|0|0|Services that failed, crashed or exited with an error.|Read the journal and restart them in the services tool.
zombies|Zombie processes|proc|hi|5|50|n|lm|0|0|Ended processes whose parent never collected them.|A few are harmless; many point at a broken parent process.
hog_mem|Top memory process|proc|hi|50|80|%|lmw|0|0|The one process holding the most memory, as a share of all memory.|Restart or limit it when it keeps growing.
hog_cpu|Top CPU process|proc|hi|90|-|%|lm|0|0|The one process using the most CPU, in percent of one core.|Check whether it is supposed to be that busy.
files|Open files|system|hi|80|95|%|l|0|0|File handles in use, as a share of what the kernel allows for the whole system (fs.file-max).|Find the program that leaks them: proc shows the open files of a process.
conntrack|Connection table|net|hi|80|95|%|l|0|0|Entries in the firewall's table of connections. When it is full, new connections are dropped.|Raise net.netfilter.nf_conntrack_max in the system tool, or find who opens so many (net, ports).
smart|Disk health|storage|hi|1|-|n|lm|0|0|What the disks say about themselves (SMART): the verdict, unreadable sectors, error counters that rise.|Back up now, then look at the disk on the storage tool's SMART sheet.
raid|RAID and pools|storage|hi|1|-|n|l|0|0|Arrays, ZFS pools and btrfs volumes that miss a disk or count errors.|The storage tool's RAID sheet names the disk to replace.
temp|Temperature|system|hi|1|-|n|l|0|0|Sensors above the limit their own chip gives.|Check the fans, the air flow and what keeps the processor busy.
trend|Filling up|metrics|lo|14|3|d|lmw|0|1|Days until a volume is full if it goes on like this: from the metrics tool's recorder, or else from the runs recorded here.|See what grows with the disk tool before it is full.
timesync|Time sync|system|hi|1|-|f|lmw|0|0|Whether the clock is kept in step by NTP, and (Linux) how far off it is. A drifting clock breaks TLS, logins and logs.|Linux: timedatectl set-ntp true (or chrony). Windows: w32tm /resync.
updates|Pending updates|updates|hi|50|-|n|lmw|0|0|Packages with a newer version in the package index already on this machine (no download).|Install them with the package manager.
updates_sec|Security updates|updates|hi|1|20|n|l|0|0|Pending updates that come from a security repository.|Install them soon; then check "Reboot required".
reboot|Reboot required|system|hi|1|-|f|lw|0|0|An installed update needs a restart to take effect.|Plan a restart.
eol|End of support|updates|lo|90|0|d|l|0|0|Days until this release of the system gets no more free security updates: its own SUPPORT_END, or the dated table eol.conf.|Plan the upgrade to the next release.
uptime|Uptime and kernel|system|hi|180|-|d|lmw|0|0|Days since boot. A very long uptime usually means kernel updates were never activated.|Restart during a maintenance window.
certs|TLS certificates|ssl|lo|21|7|d|lmw|0|1|Days left on each Let's Encrypt certificate (certbot, acme.sh), and whether something renews it.|Renew in the ssl tool; check why auto-renew did not run.
firewall|Firewall|firewall|hi|1|-|f|lmw|0|0|Whether a host firewall is on.|Turn it on in the firewall tool (it guards the SSH session).
sshd|sshd hardening|security|hi|1|-|n|lmw|0|0|Weak sshd settings: root login with a password, password logins at all.|On Linux fix it on the security tool's SSHD sheet (x): it checks that your key works first and undoes itself unless kept.
ports|Risky public ports|ports|hi|1|-|n|lmw|0|0|Listeners on every interface for services that are usually local-only (databases, Redis, Docker API, RDP, SMB).|Bind them to 127.0.0.1 or block them in the firewall.
docker|Docker containers|docker|hi|1|5|n|lmw|0|0|Containers that are restarting, unhealthy or exited with an error.|Read their logs in the docker tool.
backup|Backups|backup|hi|-|-|h|lmw|0|1|Each backup job, judged by the backup tool: failed, late for its schedule, a damaged snapshot, no timer. The number is the hours since its last run.|Open the backup tool: read the log, run the job.
tasks|Scheduled jobs|cron|hi|1|-|n|lw|0|0|Cron jobs, timers (systemd) and tasks (Task Scheduler) whose last run failed or whose line has a mistake, and a stopped cron service.|Open the cron tool and read the job's log.
logins|Failed logins|users|hi|20|200|n|l|0|0|Failed SSH logins in the last hour (journal) or the last 5000 lines of the auth log.|Normal on a public server; a burst is worth a look. Keys only + fail2ban help.
accounts|Expiring accounts|users|lo|14|3|d|lw|0|0|Days until the next password or account expiry.|Change the password or extend the account in the users tool.
authkeys|Weak login keys|users|hi|1|-|n|lmw|0|0|Keys in the accounts' authorized_keys that are obsolete or too short: DSA and RSA under 2048 bits are critical, RSA under 3072 a warning.|Add an ed25519 key, test it, then remove the old one in the users tool.
sudoers|Sudo rules|users|hi|1|-|n|lm|0|0|Rules that need no password (NOPASSWD, !authenticate) and full sudo for anyone but root and the sudo / wheel / admin group.|Remove or narrow them on the users tool's SUDO sheet.
nopass|Empty passwords|users|hi|1|1|n|l|0|0|Accounts that can log in with no password at all.|Set a password or lock the account in the users tool.
sshperms|SSH file modes|ssh|hi|1|-|n|lm|0|0|Your ~/.ssh folder and private keys open to other accounts, and authorized_keys or config others can write.|Fix them in the ssh tool (x on the KEYS sheet).
fail2ban|fail2ban|security|hi|1|-|f|l|0|0|fail2ban is installed but not running, so nothing blocks repeated failed logins.|The security tool's BANS sheet tests its settings (T) and shows its log (L); O opens the services tool to start it.
dns|DNS resolution|net|hi|1|-|f|lmw|1|0|Whether a public name resolves (asks your resolver).|Check the resolvers on the net tool's DNS sheet.
outbound|Outbound reachability|net|hi|1|-|f|lmw|1|0|Whether a TCP connection to the outside opens.|Check the route and the firewall (net tool).
drift|Drift from baseline|-|hi|1|-|n|lmw|0|0|What was added, removed or changed on this machine since the report you accepted: ports, firewall rules, services, jobs, accounts, sites, containers.|Enter shows the changes. Undo what should not be there, or accept them with a.
custom|Custom check|-|hi|1|-|f|lmw|0|1|Your own check from custom.conf.|See sheet 03 CUSTOM.
EOF
}
hl_catalog

hl_kidx() { # id -> KI (catalog index); 1 when unknown
	local v="_HC_$1"
	[[ $1 =~ ^[a-z_][a-z0-9_]*$ ]] || return 1
	KI=${!v:-}
	[[ -n $KI ]]
}

# --- checks.conf ----------------------------------------------------------------
# Parsed, never sourced. One record per line, '|'-separated, '#' comments:
#   set|KEY|VALUE                     network (on|off), auto (0|10|30|60|300),
#                                     history (lines kept, 100-20000),
#                                     every (minutes between scheduled runs),
#                                     dns_name (HOST), outbound (HOST:PORT),
#                                     hold (1-20 runs a state must last before it
#                                     is told), recover (on|off: tell when it is
#                                     fine again), remind (hours, 0-720: tell a
#                                     standing problem again), digest (daily|mon…sun
#                                     HH:MM), prom (FILE.prom after every full run)
#   check|ID|on|WARN|CRIT             off disables the check; empty WARN/CRIT
#                                     keep the built-in value, "-" = never
#   over|ID|INSTANCE|WARN|CRIT        thresholds for one instance (a volume,
#                                     a certificate, a job); WARN "off" hides it
#   mute|ID|INSTANCE|UNTIL|NOTE       INSTANCE "*" = every instance; UNTIL is
#                                     YYYY-MM-DD (muted up to and including
#                                     that day) or "forever"
#   window|WHAT|FROM|UNTIL|NOTE       a maintenance window: nothing is sent between
#                                     FROM and UNTIL (seconds since 1970, at most
#                                     31 days) about WHAT: "*", or a comma list of
#                                     check ids and "security". States, counts and
#                                     exit codes stay as they are
#   runbook|ID|INSTANCE or *|NAME     runbooks/NAME.md is offered on Enter
# A line that does not parse is listed (sheet 02, --list) and never applied.
C_ON=() C_WARN=() C_CRIT=()
O_ID=() O_INST=() O_WARN=() O_CRIT=()
MU_ID=() MU_INST=() MU_UNTIL=() MU_NOTE=()
WN_WHAT=() WN_FROM=() WN_TO=() WN_NOTE=()
BK_ID=() BK_INST=() BK_NAME=()
BAD_LINE=() BAD_WHY=()
HL_HOLD=1 HL_RECOVER=0 HL_REMIND=0 HL_DIGEST="" HL_PROM=""
HL_NET=0
HL_AUTO=60
HL_HCAP=2000
HL_EVERY=15
HL_DNS_NAME=example.com
HL_OUT=1.1.1.1:443
CONF_RAW=""

hl_tool_ok() { # tool : 0 when its --check can be asked (not from a lone copy)
	if [[ -n $HL_FX ]]; then
		[[ -e $HL_FX/tool_$1 ]]
		return
	fi
	[[ -n ${_UT_LIB_LOADED:-} && -r $HL_ROOT/lib/check.sh && -r $HL_ROOT/tools/$1/run.sh ]]
}

hl_defaults() {
	local i
	C_ON=() C_WARN=() C_CRIT=()
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		C_ON+=(1)
		C_WARN+=("${K_WARN[$i]}")
		C_CRIT+=("${K_CRIT[$i]}")
	done
	# Windows has no load average: the value is "CPU busy now", which only
	# means trouble when it is pegged.
	if [[ $HL_OS == windows ]] && hl_kidx load; then
		C_WARN[KI]=95
		C_CRIT[KI]=-
	fi
	# Without the backup tool nobody knows the schedules: judge by age.
	if ! hl_tool_ok backup && hl_kidx backup; then
		K_WARN[KI]=48 K_CRIT[KI]=168
		C_WARN[KI]=48 C_CRIT[KI]=168
	fi
	O_ID=() O_INST=() O_WARN=() O_CRIT=()
	MU_ID=() MU_INST=() MU_UNTIL=() MU_NOTE=()
	WN_WHAT=() WN_FROM=() WN_TO=() WN_NOTE=()
	BK_ID=() BK_INST=() BK_NAME=()
	BAD_LINE=() BAD_WHY=()
	HL_HOLD=1 HL_RECOVER=0 HL_REMIND=0 HL_DIGEST="" HL_PROM=""
	HL_NET=0 HL_AUTO=60 HL_HCAP=2000 HL_EVERY=15 HL_DNS_NAME=example.com HL_OUT=1.1.1.1:443
	# A scan takes about a minute on Windows (one PowerShell start): refresh less often.
	[[ $HL_OS == windows ]] && HL_AUTO=300
	return 0
}

hl_num() { # text unit -> HN (a threshold: "-", or a whole number; 14d / 2w / 36h for d and h); 1 when invalid
	local t=$1 u=${2:-n} n
	HN=""
	[[ $t == - ]] && HN=- && return 0
	case $u in
	d | h)
		if [[ $t =~ ^([0-9]{1,6})([hdw]?)$ ]]; then
			n=$((10#${BASH_REMATCH[1]}))
			case ${BASH_REMATCH[2]}$u in
			hd) n=$((n / 24)) ;;
			wd) n=$((n * 7)) ;;
			dh) n=$((n * 24)) ;;
			wh) n=$((n * 168)) ;;
			esac
			HN=$n
			return 0
		fi
		return 1
		;;
	%)
		t=${t%\%}
		[[ $t =~ ^[0-9]{1,4}$ ]] || return 1
		HN=$((10#$t))
		((HN <= 1000)) || return 1
		;;
	f)
		[[ $t == 1 ]] || return 1
		HN=1
		;;
	*)
		[[ $t =~ ^[0-9]{1,9}$ ]] || return 1
		HN=$((10#$t))
		;;
	esac
	return 0
}

hl_date_ok() { # YYYY-MM-DD : 0 when it is a calendar-shaped date
	[[ $1 =~ ^[0-9]{4}-([0-9]{2})-([0-9]{2})$ ]] || return 1
	local m=$((10#${BASH_REMATCH[1]})) d=$((10#${BASH_REMATCH[2]}))
	((m >= 1 && m <= 12 && d >= 1 && d <= 31))
}

hl_what_ok() { # a window's WHAT : "*", or check ids and "security" with commas
	local w IFS=,
	[[ $1 == "*" ]] && return 0
	[[ $1 =~ ^[a-z0-9_]+(,[a-z0-9_]+)*$ ]] || return 1
	for w in $1; do [[ $w == security ]] || hl_kidx "$w" || return 1; done
}

hl_prom_ok() { [[ $1 == /*.prom || $1 == [A-Za-z]:/*.prom ]] && [[ $1 != *[[:cntrl:]\|]* ]]; } # file

hl_conf_line() { # one checks.conf line -> applied, or HB = why not
	local line=$1 tag a b c d w cr
	HB=""
	IFS='|' read -r tag a b c d <<<"$line"
	hl_trim tag "$tag"
	hl_trim a "$a"
	hl_trim b "$b"
	hl_trim c "$c"
	case $tag in
	set)
		case $a in
		network)
			case $b in on) HL_NET=1 ;; off) HL_NET=0 ;; *) HB="network is on or off" ;; esac
			;;
		auto)
			case $b in 0 | 10 | 30 | 60 | 300) HL_AUTO=$b ;; *) HB="auto is 0, 10, 30, 60 or 300" ;; esac
			;;
		every)
			if [[ $b =~ ^[0-9]{1,4}$ ]] && ((10#$b >= 1 && 10#$b <= 1440)) && ((10#$b < 60 || (10#$b % 60 == 0 && 1440 % 10#$b == 0))); then HL_EVERY=$((10#$b)); else HB="every is 1-59 minutes, or 60, 120, 180, 240, 360, 480, 720 or 1440"; fi
			;;
		history)
			if [[ $b =~ ^[0-9]{3,5}$ ]] && ((10#$b >= 100 && 10#$b <= 20000)); then HL_HCAP=$((10#$b)); else HB="history is 100-20000"; fi
			;;
		dns_name)
			if [[ $b =~ ^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$ ]]; then HL_DNS_NAME=$b; else HB="dns_name is a host name"; fi
			;;
		outbound)
			if [[ $b =~ ^[A-Za-z0-9.-]{1,253}:[0-9]{1,5}$ ]]; then HL_OUT=$b; else HB="outbound is HOST:PORT"; fi
			;;
		hold)
			if [[ $b =~ ^[0-9]{1,2}$ ]] && ((10#$b >= 1 && 10#$b <= 20)); then HL_HOLD=$((10#$b)); else HB="hold is 1-20 runs"; fi
			;;
		recover)
			case $b in on) HL_RECOVER=1 ;; off) HL_RECOVER=0 ;; *) HB="recover is on or off" ;; esac
			;;
		remind)
			if [[ $b =~ ^[0-9]{1,3}$ ]] && ((10#$b <= 720)); then HL_REMIND=$((10#$b)); else HB="remind is 0-720 hours"; fi
			;;
		digest)
			if [[ $b == off ]]; then HL_DIGEST=""; elif [[ $b =~ ^(daily|mon|tue|wed|thu|fri|sat|sun)\ ([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then HL_DIGEST=$b; else HB="digest is \"daily HH:MM\", \"mon HH:MM\" (or another day) or off"; fi
			;;
		prom)
			if hl_prom_ok "$b"; then HL_PROM=$b; else HB="prom is the full path of a .prom file"; fi
			;;
		*) HB="unknown setting \"$a\"" ;;
		esac
		;;
	check)
		hl_trim d "$d"
		if ! hl_kidx "$a" || [[ $a == custom ]]; then
			HB="unknown check \"$a\""
		elif [[ $b != on && $b != off ]]; then
			HB="the third field is on or off"
		else
			w="" cr=""
			if [[ -n $c ]]; then hl_num "$c" "${K_UNIT[$KI]}" && w=$HN || HB="bad warn value \"$c\""; fi
			if [[ -z $HB && -n $d ]]; then hl_num "$d" "${K_UNIT[$KI]}" && cr=$HN || HB="bad crit value \"$d\""; fi
			if [[ -z $HB ]]; then
				[[ $b == on ]] && C_ON[KI]=1 || C_ON[KI]=0
				[[ -n $w ]] && C_WARN[KI]=$w
				[[ -n $cr ]] && C_CRIT[KI]=$cr
			fi
		fi
		;;
	over)
		hl_trim d "$d"
		if ! hl_kidx "$a"; then
			HB="unknown check \"$a\""
		elif [[ -z $b ]]; then
			HB="no instance"
		else
			w="" cr=""
			if [[ $c == off ]]; then
				w=off
			elif [[ -n $c ]]; then
				hl_num "$c" "${K_UNIT[$KI]}" && w=$HN || HB="bad warn value \"$c\""
			fi
			if [[ -z $HB && -n $d ]]; then hl_num "$d" "${K_UNIT[$KI]}" && cr=$HN || HB="bad crit value \"$d\""; fi
			[[ -z $HB && -z $w && -z $cr ]] && HB="no thresholds"
			if [[ -z $HB ]]; then
				O_ID+=("$a") O_INST+=("$b") O_WARN+=("$w") O_CRIT+=("$cr")
			fi
		fi
		;;
	mute)
		if ! hl_kidx "$a"; then
			HB="unknown check \"$a\""
		elif [[ -z $b ]]; then
			HB="no instance (use * for all)"
		elif [[ $c != forever ]] && ! hl_date_ok "$c"; then
			HB="until is YYYY-MM-DD or forever"
		else
			MU_ID+=("$a") MU_INST+=("$b") MU_UNTIL+=("$c") MU_NOTE+=("$d")
		fi
		;;
	window)
		if ! hl_what_ok "$a"; then
			HB="a window is for *, security or check ids with commas"
		elif [[ ! $b =~ ^[0-9]{1,11}$ || ! $c =~ ^[0-9]{1,11}$ ]] || ((10#$c <= 10#$b || 10#$c - 10#$b > 2678400)); then
			HB="from and until are seconds since 1970, at most 31 days apart"
		else
			WN_WHAT+=("$a") WN_FROM+=("$((10#$b))") WN_TO+=("$((10#$c))") WN_NOTE+=("$d")
		fi
		;;
	runbook)
		if ! hl_kidx "$a"; then
			HB="unknown check \"$a\""
		elif [[ -z $b ]]; then
			HB="no instance (use * for all)"
		elif ! hl_book_ok "$c"; then
			HB="not the name of a runbook"
		else
			BK_ID+=("$a") BK_INST+=("$b") BK_NAME+=("$c")
		fi
		;;
	*) HB="unknown record \"$tag\"" ;;
	esac
	[[ -z $HB ]]
}

hl_book_ok() { # name : what lib/runbooks.sh takes as one
	local re='^(examples/)?[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
	[[ $1 =~ $re ]]
}

hl_book() { # id inst -> BOOK, the runbook linked to it (one for the instance wins) ; 1 = none
	local i
	BOOK=""
	for ((i = 0; i < ${#BK_ID[@]}; i++)); do
		[[ ${BK_ID[i]} == "$1" ]] || continue
		[[ ${BK_INST[i]} == "$2" ]] && BOOK=${BK_NAME[i]} && return 0
		[[ ${BK_INST[i]} == "*" ]] && BOOK=${BK_NAME[i]}
	done
	[[ -n $BOOK ]]
}

sec_id() { # check id : 0 when it is a security check (the f filter, a window for "security")
	case $1 in
	updates_sec | certs | firewall | sshd | ports | logins | accounts | authkeys | sudoers | nopass | sshperms | fail2ban | eol) return 0 ;;
	esac
	return 1
}

hl_window() { # [id] -> WI, a window that is on now and covers the check ("" = covers everything) ; 1 = none
	local i w=",${1:-}," best=-1 end=0
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		((WN_FROM[i] <= HL_NOW && HL_NOW < WN_TO[i])) || continue
		[[ ${WN_WHAT[i]} == "*" || (-n ${1:-} && ",${WN_WHAT[i]}," == *"$w"*) ]] ||
			{ [[ -n ${1:-} && ",${WN_WHAT[i]}," == *,security,* ]] && sec_id "$1"; } || continue
		((WN_TO[i] > end)) && best=$i end=${WN_TO[i]}
	done
	WI=$best
	((best >= 0))
}

hl_load_conf() { # checks.conf -> C_*, O_*, MU_*, WN_*, BK_*, HL_*; bad lines -> BAD_*
	local line
	hl_defaults
	CONF_RAW=""
	[[ -r $HL_CONF ]] || return 0
	CONF_RAW=$(<"$HL_CONF")
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		hl_trim line "$line"
		[[ -z $line || $line == \#* ]] && continue
		hl_conf_line "$line" || {
			BAD_LINE+=("$line")
			BAD_WHY+=("$HB")
		}
	done <<<"$CONF_RAW"
	return 0
}

hl_conf_text() { # the file as the tool writes it (stdout)
	local i
	printf '%s\n' "# cli-toolbox health — checks.conf (v1). Parsed, never executed." \
		"# set|KEY|VALUE            network on|off, auto 0|10|30|60|300 (seconds)," \
		"#                          history 100-20000 (lines), every MINUTES (the schedule)," \
		"#                          dns_name HOST, outbound HOST:PORT" \
		"# check|ID|on|WARN|CRIT    off disables; empty WARN/CRIT = built-in; - = never" \
		"# over|ID|INSTANCE|WARN|CRIT   one volume / certificate / job; WARN \"off\" hides it" \
		"# mute|ID|INSTANCE|UNTIL|NOTE  INSTANCE * = all; UNTIL YYYY-MM-DD or forever" \
		"# window|WHAT|FROM|UNTIL|NOTE  no message from FROM to UNTIL (epoch seconds);" \
		"#                          WHAT * or check ids and security, with commas" \
		"# runbook|ID|INSTANCE|NAME  runbooks/NAME.md, offered on Enter" \
		"# Messages: set|hold|RUNS, set|recover|on, set|remind|HOURS," \
		"#           set|digest|daily HH:MM (or mon HH:MM), set|prom|/dir/FILE.prom" \
		"# Durations (certs, accounts, uptime: days; backup: hours) also take 14d, 2w, 36h." \
		""
	if ((HL_NET)); then printf 'set|network|on\n'; else printf 'set|network|off\n'; fi
	printf 'set|auto|%s\nset|history|%s\nset|every|%s\nset|dns_name|%s\nset|outbound|%s\n' "$HL_AUTO" "$HL_HCAP" "$HL_EVERY" "$HL_DNS_NAME" "$HL_OUT"
	((HL_HOLD == 1)) || printf 'set|hold|%s\n' "$HL_HOLD"
	((HL_RECOVER)) && printf 'set|recover|on\n'
	((HL_REMIND)) && printf 'set|remind|%s\n' "$HL_REMIND"
	[[ -n $HL_DIGEST ]] && printf 'set|digest|%s\n' "$HL_DIGEST"
	[[ -n $HL_PROM ]] && printf 'set|prom|%s\n' "$HL_PROM"
	local on w c dw dc
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		[[ ${K_ID[$i]} == custom ]] && continue
		on=on
		((C_ON[i])) || on=off
		dw=${K_WARN[$i]} dc=${K_CRIT[$i]}
		[[ $HL_OS == windows && ${K_ID[$i]} == load ]] && dw=95 dc=-
		w=${C_WARN[$i]} c=${C_CRIT[$i]}
		[[ $w == "$dw" ]] && w=""
		[[ $c == "$dc" ]] && c=""
		[[ $on == on && -z $w && -z $c ]] && continue
		printf 'check|%s|%s|%s|%s\n' "${K_ID[$i]}" "$on" "$w" "$c"
	done
	for ((i = 0; i < ${#O_ID[@]}; i++)); do
		printf 'over|%s|%s|%s|%s\n' "${O_ID[$i]}" "${O_INST[$i]}" "${O_WARN[$i]}" "${O_CRIT[$i]}"
	done
	for ((i = 0; i < ${#MU_ID[@]}; i++)); do
		printf 'mute|%s|%s|%s|%s\n' "${MU_ID[$i]}" "${MU_INST[$i]}" "${MU_UNTIL[$i]}" "${MU_NOTE[$i]}"
	done
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		printf 'window|%s|%s|%s|%s\n' "${WN_WHAT[i]}" "${WN_FROM[i]}" "${WN_TO[i]}" "${WN_NOTE[i]}"
	done
	for ((i = 0; i < ${#BK_ID[@]}; i++)); do
		printf 'runbook|%s|%s|%s\n' "${BK_ID[i]}" "${BK_INST[i]}" "${BK_NAME[i]}"
	done
	if ((${#BAD_LINE[@]})); then
		printf '# lines the tool could not read (fix or delete them):\n'
		for ((i = 0; i < ${#BAD_LINE[@]}; i++)); do printf '%s\n' "${BAD_LINE[$i]}"; done
	fi
}

hl_save_conf() { # write checks.conf through a temp file; HB = why not
	local now="" tmp="$HL_CONF.tmp.$$"
	HB=""
	gate "write $HL_CONF" || return 1
	[[ -r $HL_CONF ]] && now=$(<"$HL_CONF")
	if [[ $now != "$CONF_RAW" ]]; then
		HB="checks.conf changed on disk — press r, then try again"
		return 1
	fi
	if ! hl_conf_text >"$tmp" 2>/dev/null; then
		rm -f -- "$tmp" 2>/dev/null
		HB="cannot write ${HL_CONF%/*}"
		return 1
	fi
	if ! mv -f -- "$tmp" "$HL_CONF" 2>/dev/null; then
		rm -f -- "$tmp" 2>/dev/null
		HB="cannot replace $HL_CONF"
		return 1
	fi
	CONF_RAW=$(<"$HL_CONF")
	return 0
}

# --- custom.conf ------------------------------------------------------------------
# Your own checks, one per line (the command comes last, so it may hold '|'):
#   NAME | KIND | EXPECT | TIMEOUT | SEVERITY | TARGET
#   NAME      [A-Za-z0-9][A-Za-z0-9._-]{0,31}, unique
#   KIND      cmd (a shell command line), http (a URL), tcp (HOST:PORT),
#             tls (HOST:PORT, certificate days left), notify (the hook that
#             gets the report on stdin when a scheduled run finds new problems)
#   EXPECT    cmd: exit=N (default exit=0), out=TEXT (stdout contains TEXT),
#             re=REGEX (stdout matches); http: status=N (default: any 2xx/3xx),
#             out=TEXT; tcp: open (default) or closed; tls: days=N (default 14)
#   TIMEOUT   seconds, 1-300 (default 10)
#   SEVERITY  warn or crit: the state when the check fails
# A line starting with "#~ " is a check that is switched off. The tool runs
# nothing from a custom.conf it did not write until you confirm the file once
# (sheet 03 T, or --trust): its cksum is kept in state/custom.trust, and a
# changed file asks again. http / tcp / tls need network checks on.
U_NAME=() U_KIND=() U_EXP=() U_TMO=() U_SEV=() U_TGT=() U_ON=()
UBAD_LINE=() UBAD_WHY=()
HL_HOOK=""    # the notify command ("" = none)
HL_TRUST=none # none (no file) | ok | changed
CUSTOM_RAW=""

hl_custom_line() { # line on(0/1) -> appended to U_*, or HB
	local name kind exp tmo sev tgt i
	HB=""
	IFS='|' read -r name kind exp tmo sev tgt <<<"$1"
	hl_trim name "$name"
	hl_trim kind "$kind"
	hl_trim exp "$exp"
	hl_trim tmo "$tmo"
	hl_trim sev "$sev"
	hl_trim tgt "$tgt"
	[[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$ ]] || {
		HB="bad name \"$name\""
		return 1
	}
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_NAME[$i]} == "$name" ]] && HB="name \"$name\" is used twice" && return 1
	done
	[[ -n $tmo ]] || tmo=10
	[[ $tmo =~ ^[0-9]{1,3}$ ]] && ((10#$tmo >= 1 && 10#$tmo <= 300)) || {
		HB="timeout is 1-300 seconds"
		return 1
	}
	tmo=$((10#$tmo))
	[[ -n $sev ]] || sev=warn
	[[ $sev == warn || $sev == crit ]] || {
		HB="severity is warn or crit"
		return 1
	}
	[[ -n $tgt ]] || {
		HB="no command / target"
		return 1
	}
	case $kind in
	cmd)
		[[ -n $exp ]] || exp="exit=0"
		case $exp in
		exit=*) [[ ${exp#exit=} =~ ^[0-9]{1,3}$ ]] || HB="exit=N needs a number" ;;
		out=?*) ;;
		re=?*) [[ x =~ ${exp#re=} ]] || (($? == 1)) || HB="bad regular expression" ;;
		*) HB="expect is exit=N, out=TEXT or re=REGEX" ;;
		esac
		;;
	http)
		[[ -n $exp ]] || exp="status=ok"
		[[ $tgt =~ ^https?://[^[:space:]]+$ ]] || HB="target is an http(s) URL"
		case $exp in
		status=ok | out=?*) ;;
		status=*) [[ ${exp#status=} =~ ^[1-5][0-9][0-9]$ ]] || HB="status=N needs an HTTP status" ;;
		*) HB="expect is status=N or out=TEXT" ;;
		esac
		;;
	tcp)
		[[ -n $exp ]] || exp=open
		[[ $tgt =~ ^[A-Za-z0-9.-]{1,253}:[0-9]{1,5}$ ]] || HB="target is HOST:PORT"
		[[ $exp == open || $exp == closed ]] || HB="expect is open or closed"
		;;
	tls)
		[[ -n $exp ]] || exp="days=14"
		[[ $tgt =~ ^[A-Za-z0-9.-]{1,253}:[0-9]{1,5}$ ]] || HB="target is HOST:PORT"
		[[ $exp =~ ^days=[0-9]{1,4}$ ]] || HB="expect is days=N"
		;;
	notify)
		exp=""
		;;
	*) HB="kind is cmd, http, tcp, tls or notify" ;;
	esac
	[[ -z $HB ]] || return 1
	U_NAME+=("$name") U_KIND+=("$kind") U_EXP+=("$exp") U_TMO+=("$tmo") U_SEV+=("$sev") U_TGT+=("$tgt") U_ON+=("$2")
	return 0
}

hl_load_custom() { # custom.conf -> U_*, HL_HOOK; bad lines -> UBAD_*
	local line on i
	U_NAME=() U_KIND=() U_EXP=() U_TMO=() U_SEV=() U_TGT=() U_ON=()
	UBAD_LINE=() UBAD_WHY=()
	HL_HOOK="" CUSTOM_RAW=""
	[[ -r $HL_CUSTOM ]] || return 0
	CUSTOM_RAW=$(<"$HL_CUSTOM")
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		hl_trim line "$line"
		on=1
		if [[ $line == "#~ "* ]]; then
			on=0
			line=${line#"#~ "}
		fi
		[[ -z $line || $line == \#* ]] && continue
		hl_custom_line "$line" "$on" || {
			UBAD_LINE+=("$line")
			UBAD_WHY+=("$HB")
		}
	done <<<"$CUSTOM_RAW"
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_KIND[$i]} == notify && ${U_ON[$i]} == 1 ]] && HL_HOOK=${U_TGT[$i]}
	done
	return 0
}

hl_custom_text() {
	local i
	printf '%s\n' "# cli-toolbox health — custom.conf (v1). Your own checks." \
		"# NAME | KIND | EXPECT | TIMEOUT | SEVERITY | TARGET   (the command comes last)" \
		"#   KIND    cmd | http | tcp | tls | notify" \
		"#   EXPECT  cmd: exit=N, out=TEXT, re=REGEX · http: status=N, out=TEXT ·" \
		"#           tcp: open | closed · tls: days=N" \
		"#   \"#~ \" in front switches a check off. The tool asks before it runs a" \
		"#   file it did not write (sheet 03 T, or --trust)." \
		""
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_ON[i])) || printf '#~ '
		printf '%s|%s|%s|%s|%s|%s\n' "${U_NAME[$i]}" "${U_KIND[$i]}" "${U_EXP[$i]}" "${U_TMO[$i]}" "${U_SEV[$i]}" "${U_TGT[$i]}"
	done
	if ((${#UBAD_LINE[@]})); then
		printf '# lines the tool could not read (fix or delete them):\n'
		for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do printf '%s\n' "${UBAD_LINE[$i]}"; done
	fi
}

hl_trust_read() { # -> HL_TRUST for the custom.conf on disk
	HL_TRUST=none
	[[ -e $HL_CUSTOM ]] || return 0
	HL_TRUST=changed
	ut_trust_ok "$HL_CUSTOM" "$HL_STATE/custom.trust" && HL_TRUST=ok
	return 0
}

hl_trust_write() { # remember the file as it is now
	gate "confirm $HL_CUSTOM" || return 1
	ut_trust_save "$HL_CUSTOM" "$HL_STATE/custom.trust" || return 1
	HL_TRUST=ok
}

hl_save_custom() { # write custom.conf (temp file, then the trust record); HB = why not
	local now="" tmp="$HL_CUSTOM.tmp.$$"
	HB=""
	gate "write $HL_CUSTOM" || return 1
	[[ -r $HL_CUSTOM ]] && now=$(<"$HL_CUSTOM")
	if [[ $now != "$CUSTOM_RAW" ]]; then
		HB="custom.conf changed on disk — press r, then try again"
		return 1
	fi
	if [[ -e $HL_CUSTOM && $HL_TRUST != ok ]]; then
		HB="custom.conf is not confirmed yet — press T first"
		return 1
	fi
	if ! hl_custom_text >"$tmp" 2>/dev/null || ! mv -f -- "$tmp" "$HL_CUSTOM" 2>/dev/null; then
		rm -f -- "$tmp" 2>/dev/null
		HB="cannot write $HL_CUSTOM"
		return 1
	fi
	CUSTOM_RAW=$(<"$HL_CUSTOM")
	hl_trust_write || HB="saved, but state/ is not writable: the file will ask for confirmation"
	hl_load_custom
	return 0
}

# ============================================================================
#  Probes — one collector run starts every command at once, waits, then the
#  pure-bash parsers print one metric per line:
#     M|id|instance|value|text|note|floor
#  value is a whole number ("" = not known), floor forces a state whatever
#  the thresholds say: w / c at least warn / crit, u unknown, n not
#  applicable here. Thresholds are applied later (hl_eval), in the caller,
#  so editing one needs no new run. Other lines: B begin, Y system, X trust,
#  S schedule, HN / HS / HE history digest, Z done.
#  HEALTH_FIXTURES=DIR replays captures: every hl_cap NAME reads DIR/NAME
#  (status in DIR/NAME.rc), every hl_path NAME reads DIR/NAME, and a command
#  "exists" when its capture does — so each OS family is testable anywhere.
# ============================================================================
HL_ONLY=""  # " id id " = probe only these checks ("" = all that are on)
HL_ONLYC="" # " name name " = only these custom checks
HL_EUID=${HEALTH_EUID:-${EUID:-1000}}
HL_SSH_EXPO=""
HL_MT=0

hl_want() { # id : 0 when this run probes the check
	hl_kidx "$1" || return 1
	((C_ON[KI])) || return 1
	[[ ${K_OS[$KI]} == *"${HL_OS:0:1}"* ]] || return 1
	((K_NET[KI] && ! HL_NET)) && return 1
	[[ -z $HL_ONLY || $HL_ONLY == *" $1 "* ]]
}

HL_PROG_N=0
hl_prog_add() { # one more probe started: rewrite the prog file (TD + count)
	# for the TUI's busy tick. Collector child only, one builtin printf per
	# probe; $HL_PROG is set by start_scan and inherited through bg_start,
	# never set on the foreground --check/--list paths (then this is a no-op).
	[[ -n ${HL_PROG:-} && -n ${TD:-} && -z $HL_FX ]] || return 0
	HL_PROG_N=$((HL_PROG_N + 1))
	printf '%s\n%s\n' "$TD" "$HL_PROG_N" >"$HL_PROG" 2>/dev/null
}

HL_CAP_N=() HL_CAP_P=() # capture name -> pid of the probe writing it
hl_cap_pid() {          # name pid : remember it, so hl_out can wait just that probe
	[[ -n ${2:-} ]] || return 0
	HL_CAP_N+=("$1") HL_CAP_P+=("$2")
}

hl_cap_wait() { # name : wait for that capture's probe only (once)
	local i
	for ((i = 0; i < ${#HL_CAP_N[@]}; i++)); do
		if [[ ${HL_CAP_N[$i]} == "$1" ]]; then
			wait "${HL_CAP_P[$i]}" 2>/dev/null
			HL_CAP_N[$i]="" HL_CAP_P[$i]=0
			return 0
		fi
	done
	return 0
}

hl_cap() { # name cmd... : start it in the background; output -> ${TD}name, status -> .rc
	local n=$1
	shift
	[[ -n $HL_FX ]] && return 0
	hl_prog_add "$n"
	(
		ut_tmo "$HL_TMO" "$@" >"${TD}$n" 2>/dev/null
		printf '%s\n' "$?" >"${TD}$n.rc"
	) 2>/dev/null &
	hl_cap_pid "$n" "$!"
}

# --- The tools' own checks ------------------------------------------------------
# `<tool> --check --json` is one more probe. The tool decides the state (the
# floor of the row); numbers, thresholds and mutes stay health's.
hl_tool_run() { # tool [check…] -> stdout: "level|name|text" per finding, then "Z"
	local out rc t=$1
	shift
	# No check here calls sudo: storage and system would try it on every run.
	case $t in storage | system)
		sudo() { return 1; }
		export -f sudo
		;;
	esac
	# 0 0: the days left are judged by health's own thresholds.
	out=$(SSL_WARN=0 SSL_CRIT=0 BACKUP_STATE=$HL_BACKUP_STATE "$BASH" "$HL_ROOT/tools/$t/run.sh" --check "$@" --json 2>/dev/null </dev/null)
	rc=$?
	((rc < 4)) && [[ $out == "{"*"}" ]] || return 1
	printf '%s\n' "$out" | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -F '\t' '
		{
			v = $2
			gsub(/\\\\/, "\001", v); gsub(/\\"/, "\"", v); gsub(/\001/, "\\", v)
		}
		$1 ~ /^findings\.[0-9]+\.level$/ { l = v }
		$1 ~ /^findings\.[0-9]+\.name$/ { n = v; gsub(/[|]/, "/", n) }
		$1 ~ /^findings\.[0-9]+\.text$/ { print l "|" n "|" v }
		END { print "Z" }'
}

hl_drift_ok() { # 0 when there is an accepted report to compare with
	if [[ -n $HL_FX ]]; then
		[[ -e $HL_FX/drift ]]
		return
	fi
	[[ -n ${_UT_LIB_LOADED:-} && -r $HL_ROOT/cli.sh && -s $HL_REPORTS/accepted ]]
}

hl_drift_run() { # -> stdout: "C|change|title|name" and "N|title|why" lines, then "Z"
	local out
	out=$(REPORT_TIMEOUT=${REPORT_TIMEOUT:-$((HL_TMO / 3))} REPORT_DIR=$HL_REPORTS "$BASH" "$HL_ROOT/cli.sh" report --diff --json 2>/dev/null </dev/null)
	case $? in 0 | 1 | 3) ;; *) return 1 ;; esac
	[[ $out == "{"*"}" ]] || return 1
	printf '%s\n' "$out" | LC_ALL=C awk "$UT_ROWS_AWK"'
		function p(s) { gsub(/[|]/, "/", s); return s }
		{ r = ut_row($0) }
		r == 1 && UTB == "changes" { print "C|" J["change"] "|" p(J["title"]) "|" p(J["name"]) }
		r == 1 && UTB == "not_compared" && J["new"] == "true" { print "N|" p(J["title"]) "|" p(J["why"]) }
		END { print "Z" }'
}

hl_tool() { # tool -> TF_L TF_N TF_T, TF_MISS (a note when the tool gave no answer) ; 1 = health judges itself
	local l n t end=0
	TF_L=() TF_N=() TF_T=() TF_MISS=""
	hl_tool_ok "$1" || return 1
	if hl_out "tool_$1"; then
		while IFS='|' read -r l n t; do
			l=${l%$'\r'}
			[[ $l == Z ]] && end=1 && break
			# The scheduled health check ends with 1 or 2 when it finds something:
			# its own exit code is not a failed job.
			[[ $1 == cron && $n == *"$HL_TAG"* ]] && continue
			case $l in ok) l=o ;; warn) l=w ;; crit) l=c ;; *) l=u ;; esac
			TF_L+=("$l") TF_N+=("$n") TF_T+=("${t%$'\r'}")
		done <"$HO"
	fi
	((end)) && return 0
	TF_L=() TF_N=() TF_T=() TF_MISS=" (the $1 tool gave no answer: judged by health alone)"
	return 1
}

hl_tool_sum() { # TF_* -> TS_N problems, TS_FL the worst state, TS_TXT the first six
	local i p k=0
	TS_N=0 TS_FL="" TS_TXT=""
	for p in c w u; do
		for ((i = 0; i < ${#TF_L[@]}; i++)); do
			[[ ${TF_L[$i]} == "$p" ]] || continue
			[[ -n $TS_FL ]] || TS_FL=$p
			[[ $p == u ]] || TS_N=$((TS_N + 1))
			k=$((k + 1))
			((k <= 6)) || continue
			TS_TXT+="${TS_TXT:+, }"
			[[ ${TF_N[$i]} == - ]] || TS_TXT+="${TF_N[$i]}: "
			TS_TXT+=${TF_T[$i]}
		done
	done
	((k <= 6)) || TS_TXT+=", +$((k - 6)) more"
}

hl_out() { # name -> HO (the capture; /dev/null and status 1 when none), HRC (its exit status)
	# Wait only for this capture: parsers then stream out as their probe
	# finishes instead of after the slowest probe of the whole scan.
	[[ -z $HL_FX ]] && hl_cap_wait "$1"
	local f="${TD}$1"
	[[ -n $HL_FX ]] && f="$HL_FX/$1"
	HRC=""
	[[ -r $f.rc ]] && read -r HRC <"$f.rc"
	HRC=${HRC%$'\r'}
	if [[ -r $f && ! -d $f ]]; then
		HO=$f
		[[ -z $HRC && -n $HL_FX ]] && HRC=0
		return 0
	fi
	HO=/dev/null
	return 1
}

hl_have() { # command [capture name] : is it there (fixtures: is its capture there)
	if [[ -n $HL_FX ]]; then
		[[ -e $HL_FX/${2:-$1} ]]
		return
	fi
	command -v "$1" >/dev/null 2>&1
}

hl_path() { # name real-path -> HP
	if [[ -n $HL_FX ]]; then HP="$HL_FX/$1"; else HP=$2; fi
}

hl_m() { # id inst value text note [floor] : one metric line
	local i=${2//|//} t=${4//|//} n=${5//|//}
	t=${t//$'\n'/ }
	n=${n//$'\n'/ }
	n=${n//$'\r'/}
	n=${n//$'\t'/ }
	# Names from files and logs: no control character reaches a terminal.
	i=${i//[[:cntrl:]]/?}
	t=${t//[[:cntrl:]]/?}
	n=${n//[[:cntrl:]]/?}
	printf 'M|%s|%s|%s|%s|%s|%s\n' "$1" "$i" "$3" "$t" "$n" "${6:-}"
}

hl_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

hl_sd() { # 0 when systemd runs this machine
	if [[ -n $HL_FX ]]; then
		[[ -e $HL_FX/sd_failed ]]
		return
	fi
	[[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1
}

hl_tcp() { # host port seconds -> stdout: "open MS" | "closed" | "timeout"
	if [[ -n ${_PT_LIB_LOADED:-} ]]; then
		pt_tcp_probe "$1" "$2" "$3"
		printf '%s %s\n' "$PT_PR" "$PT_MS"
		return 0
	fi
	if (exec 3<>"/dev/tcp/$1/$2") 2>/dev/null; then echo open; else echo closed; fi
}

hl_certdays() { # "Dec 11 12:00:00 2027 GMT" -> CD (days left), CI (ISO date); 1 when not a date
	local mon d t y m
	read -r mon d t y _ <<<"$1"
	case $mon in
	Jan) m=1 ;; Feb) m=2 ;; Mar) m=3 ;; Apr) m=4 ;; May) m=5 ;; Jun) m=6 ;;
	Jul) m=7 ;; Aug) m=8 ;; Sep) m=9 ;; Oct) m=10 ;; Nov) m=11 ;; Dec) m=12 ;;
	*) return 1 ;;
	esac
	[[ $d =~ ^[0-9]{1,2}$ && $y =~ ^[0-9]{4}$ ]] || return 1
	dt_civil "$y" "$m" "$d"
	CD=$((CIV - HL_TODAY))
	printf -v CI '%04d-%02d-%02d' "$y" "$m" "$((10#$d))"
}

# --- Start phase ------------------------------------------------------------------
hl_start_linux() {
	local f
	if hl_want smart || hl_want raid; then hl_tool_ok storage && hl_cap tool_storage hl_tool_run storage smart raid; fi
	if hl_want temp || hl_want timesync; then hl_tool_ok system && hl_cap tool_system hl_tool_run system temperature offset; fi
	hl_want disk && hl_cap df_k df -kP
	hl_want inodes && hl_cap df_i df -iP
	if hl_want zombies || hl_want hog_mem || hl_want hog_cpu; then
		# Two samples one second apart: the second gives the CPU use now.
		hl_cap procstat sh -c 'cat /proc/[0-9]*/stat 2>/dev/null; echo ---; sleep 1; cat /proc/[0-9]*/stat 2>/dev/null'
	fi
	if hl_want services || hl_want tasks; then
		if hl_sd; then
			hl_cap sd_failed systemctl list-units --state=failed --no-legend --plain --no-pager
		elif hl_have rc-status rc_status; then
			hl_cap rc_status rc-status -a -C
		fi
	fi
	if hl_want timesync; then
		hl_have timedatectl && hl_cap timedatectl env LC_ALL=C timedatectl status
		hl_have chronyc chrony && hl_cap chrony chronyc -n tracking
	fi
	if hl_want updates || hl_want updates_sec; then
		# lib/pkgs.sh has the commands and the parsers.
		local bk id
		for bk in apt:apt-get:apt_sim dnf:dnf:dnf_check yum:yum:dnf_check apk:apk:apk_upg pacman:pacman:pacman_qu zypper:zypper:zypper_lu; do
			[[ -n ${_PKGS_LIB_LOADED:-} ]] || break
			id=${bk#*:}
			hl_have "${id%:*}" "${id#*:}" || continue
			bk=${bk%%:*}
			pk_cmd "$bk" && hl_cap "${id#*:}" "${PK_C[@]}"
			hl_want updates_sec && pk_sec_cmd "$bk" && hl_cap pkg_sec "${PK_C[@]}"
			break
		done
	fi
	hl_want reboot && hl_have needs-restarting needs_restarting && hl_cap needs_restarting needs-restarting -r
	if hl_want firewall; then
		hl_sd && hl_cap fw_active systemctl is-active firewalld ufw nftables
		if ((HL_EUID == 0)); then
			hl_have nft nft_rules && hl_cap nft_rules nft list ruleset
			hl_have iptables ipt_rules && hl_cap ipt_rules iptables -S
		fi
	fi
	if hl_want fail2ban && hl_have fail2ban-server f2b; then
		if hl_sd; then
			hl_cap f2b systemctl is-active fail2ban
		elif hl_have rc-service; then
			hl_cap f2b rc-service fail2ban status
		fi
	fi
	if hl_want logins && [[ -z $HL_FX ]]; then
		for f in /var/log/auth.log /var/log/secure; do
			[[ -r $f ]] || continue
			hl_cap authlog tail -n 5000 "$f"
			printf 'the last 5000 lines of %s\n' "$f" >"${TD}authlog.src"
			return 0
		done
		if hl_have journalctl; then
			hl_cap authlog journalctl -q --no-pager --since -1h -t sshd
			printf 'the last hour of the journal\n' >"${TD}authlog.src"
		fi
	fi
	return 0
}

hl_start_macos() {
	hl_want smart && hl_tool_ok storage && hl_cap tool_storage hl_tool_run storage smart
	if hl_want load || hl_want memory || hl_want swap || hl_want uptime || hl_want hog_mem; then
		hl_cap sysctl sysctl -n hw.ncpu vm.loadavg hw.memsize kern.boottime vm.swapusage kern.osrelease
	fi
	hl_want memory && hl_cap vm_stat vm_stat
	hl_want disk && hl_cap df_k df -kP
	hl_want inodes && hl_cap df_i df -ki
	if hl_want zombies || hl_want hog_mem || hl_want hog_cpu; then
		hl_cap ps_bsd ps -axo stat=,pcpu=,rss=,pid=,comm=
	fi
	hl_want services && hl_cap launchctl launchctl list
	hl_want updates && hl_have brew brew_out && hl_cap brew_out env HOMEBREW_NO_AUTO_UPDATE=1 brew outdated --quiet
	hl_want firewall && hl_cap alf /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
	hl_want timesync && ((HL_NET)) && hl_have sntp && hl_cap sntp sntp -t 3 time.apple.com
	return 0
}

# One PowerShell start for everything Windows keeps in WMI and the registry
# (a process start costs about a second there). Fed on stdin, one statement
# per line, Windows PowerShell 5.1 syntax.
IFS= read -r -d "" HL_PS <<'EOF' || true
$ErrorActionPreference='SilentlyContinue'
$o=Get-CimInstance Win32_OperatingSystem
'mem_total='+$o.TotalVisibleMemorySize
'mem_free='+$o.FreePhysicalMemory
'swap_total='+$o.SizeStoredInPagingFiles
'swap_free='+$o.FreeSpaceInPagingFiles
'up='+[int64]((Get-Date)-$o.LastBootUpTime).TotalSeconds
'os='+$o.Caption+' '+$o.Version
$c=@(Get-CimInstance Win32_Processor)
'cpu='+[int](($c|Measure-Object LoadPercentage -Average).Average)
'cores='+[int](($c|Measure-Object NumberOfLogicalProcessors -Sum).Sum)
Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3'|ForEach-Object{'disk='+$_.DeviceID+'|'+$_.Size+'|'+$_.FreeSpace+'|'+$_.FileSystem}
Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'"|Where-Object{$_.ExitCode -ne 0 -and $_.ExitCode -ne 1077}|ForEach-Object{'svcfail='+$_.Name+'|'+$_.ExitCode}
'reboot_cbs='+(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
'reboot_wu='+(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
Get-Process|Sort-Object WorkingSet64 -Descending|Select-Object -First 1|ForEach-Object{'hog='+$_.ProcessName+'|'+$_.Id+'|'+[int64]($_.WorkingSet64/1024)}
$e=[datetime]'1970-01-01'
Get-LocalUser|Where-Object{$_.Enabled}|ForEach-Object{'user='+$_.Name+'|'+$(if($_.PasswordExpires){[int](($_.PasswordExpires.ToUniversalTime()-$e).TotalDays)})+'|'+$(if($_.AccountExpires){[int](($_.AccountExpires.ToUniversalTime()-$e).TotalDays)})}
'end=1'
EOF

hl_ps_run() { printf '%s\n' "$HL_PS" | hl_nopc powershell.exe -NoProfile -NonInteractive -Command -; }

hl_start_windows() {
	local id
	for id in load memory swap disk services hog_mem reboot uptime accounts; do
		hl_want "$id" || continue
		hl_have powershell.exe win_ps && hl_cap win_ps hl_ps_run
		break
	done
	hl_want timesync && hl_cap w32tm hl_nopc w32tm.exe /query /status
	hl_want firewall && hl_cap netsh_fw hl_nopc netsh.exe advfirewall show allprofiles state
	hl_want tasks && hl_cap schtasks hl_nopc schtasks.exe /Query /FO CSV /V /NH
	return 0
}

CRT_F=() CRT_N=()
HL_CERT_NOTE=""
hl_certs_start() { # every certbot / acme.sh certificate through two openssl starts
	local d f n base
	local -a args=()
	CRT_F=() CRT_N=() HL_CERT_NOTE=""
	[[ -n $HL_FX ]] && return 0
	d=${CERTBOT_DIR:-/etc/letsencrypt}
	[[ -d $d/live && ! -r $d/live ]] && HL_CERT_NOTE="certbot's live/ folder is readable by root only"
	for f in "$d"/live/*/cert.pem; do
		[[ -r $f ]] || continue
		n=${f%/cert.pem}
		CRT_F+=("$f") CRT_N+=("${n##*/}")
	done
	d=${ACME_HOME:-${LE_WORKING_DIR:-$HOME/.acme.sh}}
	for f in "$d"/*/*.cer; do
		[[ -r $f ]] || continue
		base=${f##*/}
		base=${base%.cer}
		n=${f%/*}
		n=${n##*/}
		[[ ${n%_ecc} == "$base" ]] || continue # ca.cer and fullchain.cer are not the certificate
		CRT_F+=("$f") CRT_N+=("$n")
	done
	((${#CRT_F[@]})) || return 0
	command -v openssl >/dev/null 2>&1 || {
		HL_CERT_NOTE="openssl is not installed"
		return 0
	}
	printf '%s\n' "${CRT_N[@]}" >"${TD}certs_names"
	for f in "${CRT_F[@]}"; do args+=(-certfile "$f"); done
	hl_cap certs_text sh -c 'openssl crl2pkcs7 -nocrl "$@" | openssl pkcs7 -print_certs -text -noout' sh "${args[@]}"
}

hl_custom_start() {
	local i n t h
	[[ -n $HL_FX || $HL_TRUST != ok ]] && return 0
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_ON[i])) || continue
		n=${U_NAME[$i]} t=${U_TMO[$i]}
		[[ -z $HL_ONLYC || $HL_ONLYC == *" $n "* ]] || continue
		case ${U_KIND[$i]} in
		cmd)
			hl_prog_add "cu.$n"
			(
				ut_tmo "$t" bash -c "${U_TGT[$i]}" >"${TD}cu.$n" 2>&1 </dev/null
				printf '%s\n' "$?" >"${TD}cu.$n.rc"
			) 2>/dev/null &
			hl_cap_pid "cu.$n" "$!"
			;;
		http)
			((HL_NET)) || continue
			command -v curl >/dev/null 2>&1 || continue
			hl_prog_add "cu.$n"
			(
				# Bare file names from inside the temp folder: a native curl.exe
				# cannot open /tmp/… (same rule as the net tool).
				cd "${TD%/*}" 2>/dev/null || exit 1
				ut_tmo "$((t + 2))" curl -s -o "${TD##*/}cu.$n.body" -w '%{http_code} %{time_total}' -m "$t" "${U_TGT[$i]}" >"${TD##*/}cu.$n" 2>/dev/null
				printf '%s\n' "$?" >"${TD##*/}cu.$n.rc"
			) 2>/dev/null &
			hl_cap_pid "cu.$n" "$!"
			;;
		tcp)
			((HL_NET)) || continue
			hl_prog_add "cu.$n"
			h=${U_TGT[$i]}
			(
				hl_tcp "${h%:*}" "${h##*:}" "$t" >"${TD}cu.$n"
				printf '0\n' >"${TD}cu.$n.rc"
			) 2>/dev/null &
			hl_cap_pid "cu.$n" "$!"
			;;
		tls)
			((HL_NET)) || continue
			command -v openssl >/dev/null 2>&1 || continue
			hl_prog_add "cu.$n"
			h=${U_TGT[$i]}
			(
				ut_tmo "$t" sh -c 'openssl s_client -connect "$1" -servername "$2" </dev/null 2>/dev/null | openssl x509 -noout -enddate' sh "$h" "${h%:*}" >"${TD}cu.$n" 2>/dev/null
				printf '%s\n' "$?" >"${TD}cu.$n.rc"
			) 2>/dev/null &
			hl_cap_pid "cu.$n" "$!"
			;;
		esac
	done
}

hl_sched_state() { # -> stdout: on | off | na | nolib
	if declare -F sc_state >/dev/null; then
		sc_state "$HL_TAG"
		printf '%s\n' "$SC_ST"
	else
		printf 'nolib\n'
	fi
}

hl_hist_trim() { # keep the newest HL_HCAP lines once the file is 10 % over
	local f="$HL_STATE/history" n
	[[ -w $f ]] || return 0
	n=$(wc -l <"$f" 2>/dev/null) || return 0
	n=${n//[!0-9]/}
	((${n:-0} > HL_HCAP + HL_HCAP / 10)) || return 0
	tail -n "$HL_HCAP" "$f" >"$f.tmp.$$" 2>/dev/null && mv -f -- "$f.tmp.$$" "$f" 2>/dev/null
	rm -f -- "$f.tmp.$$" 2>/dev/null
	return 0
}

# History file: one line per run, "epoch|source|worst|key=s:value;key=s:value…"
# (key = id or id:instance, s = o w c u). The digest is one awk over it:
#   HN|lines|first epoch   HE|epoch|key|from|to|value
#   HS|key|since|state|v1 v2 …(last 30)|codes|numbers
#   HW|codes   (codes: one strip cell per run, g ok y warn r crit d unknown,
#   oldest first, the last HL_SKEEP; HS per finding, HW the run's worst)
#   numbers: runs ok and runs known in 7 days, the same in 30 days, then a
#   straight line through the last 14 days: change per day x 1000, its fit
#   (r2, %), the hours it covers, the last value. A drop of more than a tenth
#   starts the line again: somebody cleaned up, or the disk got bigger.
HL_ITEM_AWK='
function item(p,   j, e) { # "key=s:value" -> K S V ; 0 when it is none
	e = 0
	for (j = length(p); j > 0; j--) if (substr(p, j, 1) == "=") { e = j; break }
	if (!e) return 0
	K = substr(p, 1, e - 1); S = substr(p, e + 1, 1); V = substr(p, e + 3)
	return 1
}'
hl_hist_digest() {
	[[ -r $HL_STATE/history ]] || return 0
	hl_hist_trim
	LC_ALL=C awk -F'|' -v keep="$HL_SKEEP" -v now="$HL_NOW" "$HL_ITEM_AWK"'
	function cd(s) { return s == "o" ? "g" : s == "w" ? "y" : s == "c" ? "r" : "d" }
	$1 !~ /^[0-9]+$/ { next }
	{
		t = $1; n = split($4, it, ";"); lines++
		if (!first || t < first) first = t
		wr = wr cd($3); if (length(wr) > keep) wr = substr(wr, 2)
		for (i = 1; i <= n; i++) {
			if (!item(it[i])) continue
			k = K; s = S; v = V
			if (!(k in st)) { since[k] = t; order[++nk] = k }
			else if (st[k] != s) { ne++; ev[ne] = t "|" k "|" st[k] "|" s "|" v; since[k] = t }
			st[k] = s
			cs[k] = cs[k] cd(s); if (length(cs[k]) > keep) cs[k] = substr(cs[k], 2)
			if (s != "u" && t <= now) {
				if (now - t < 604800) { n7[k]++; if (s == "o") o7[k]++ }
				if (now - t < 2592000) { n30[k]++; if (s == "o") o30[k]++ }
			}
			if (v != "") {
				c[k]++; vals[k] = vals[k] " " v
				if (c[k] > 30) { sub(/^ [^ ]+/, "", vals[k]); c[k]-- }
				if (now - t < 1209600 && t <= now) {
					d = lv[k] - v
					if (!(k in x0) || (d > 10 && d * 10 > lv[k])) { x0[k] = t; sn[k] = sx[k] = sy[k] = sxx[k] = sxy[k] = syy[k] = 0 }
					x = (t - x0[k]) / 86400
					sn[k]++; sx[k] += x; sy[k] += v; sxx[k] += x * x; sxy[k] += x * v; syy[k] += v * v
					x1[k] = t; lv[k] = v
				}
			}
		}
	}
	END {
		printf "HN|%d|%d\n", lines, first
		printf "HW|%s\n", wr
		for (i = 1; i <= nk; i++) {
			k = order[i]; a = r2 = 0
			if (sn[k] >= 24) {
				dx = sn[k] * sxx[k] - sx[k] * sx[k]; dy = sn[k] * syy[k] - sy[k] * sy[k]; q = sn[k] * sxy[k] - sx[k] * sy[k]
				if (dx > 0) a = q / dx
				if (dx > 0 && dy > 0) r2 = 100 * q * q / dx / dy
			}
			printf "HS|%s|%s|%s|%s|%s|%d %d %d %d %d %d %d %s\n", k, since[k], st[k], substr(vals[k], 2), cs[k], \
				o7[k], n7[k], o30[k], n30[k], a * 1000, r2, (x1[k] - x0[k]) / 3600, (k in lv) ? lv[k] : "-"
		}
		lo = ne - 299; if (lo < 1) lo = 1
		for (i = ne; i >= lo; i--) print "HE|" ev[i]
	}' "$HL_STATE/history" 2>/dev/null
}

hl_authkeys_scan() { # -> K|account|type|bits (one per key), X|path (not readable), C|what was not checked, E|why
	local u h id a f d i line pats seen=" " pct=$'\002'
	local -a au=() ah=() ai=() ku=() rsa=()
	[[ -n ${_SK_LIB_LOADED:-} ]] || {
		echo "E|needs lib/sshkeys.sh from the toolbox"
		return 0
	}
	SD_AKF="" SD_AKC="" SD_MAK=0
	case $HL_OS in
	windows)
		d=${PROGRAMDATA:-C:/ProgramData}/ssh
		au+=(Administrators) ah+=("$d/administrators_authorized_keys") ai+=("")
		for f in "${SYSTEMDRIVE:-C:}"/Users/*; do
			case ${f##*/} in Public | Default | "Default User" | "All Users") continue ;; esac
			[[ -d $f ]] && au+=("${f##*/}") ah+=("$f") ai+=("")
		done
		;;
	macos)
		d=/etc/ssh
		au+=(root) ah+=(/var/root) ai+=(0)
		for f in /Users/*; do [[ -d $f && ${f##*/} != Shared ]] && au+=("${f##*/}") ah+=("$f") ai+=(""); done
		;;
	*)
		d=/etc/ssh
		# getent also lists the accounts of a directory service (LDAP, sssd)
		# where it is allowed to enumerate them.
		while IFS=: read -r u _ id _ _ h _ || [[ -n $u ]]; do
			[[ -n $u && $h == /* ]] && au+=("$u") ah+=("$h") ai+=("$id")
		done < <(if command -v getent >/dev/null 2>&1; then getent passwd; else cat /etc/passwd; fi 2>/dev/null)
		;;
	esac
	# The account running this may come from a directory service.
	[[ -n ${HOME:-} ]] && au+=("${USER:-${USERNAME:-you}}") ah+=("$HOME") ai+=("$HL_EUID")
	# sshd_config may name other files (AuthorizedKeysFile) or other sources.
	[[ -e $d/sshd_config ]] && { hl_sshd_file "$d/sshd_config" 0 || printf 'X|%s\n' "$d/sshd_config"; }
	[[ -n $SD_AKC && $SD_AKC != none ]] && echo "C|AuthorizedKeysCommand"
	((SD_MAK)) && echo "C|a Match block in sshd_config sets where keys come from"
	pats=${SD_AKF:-.ssh/authorized_keys .ssh/authorized_keys2}
	[[ $pats == none ]] && return 0
	set -f
	# shellcheck disable=SC2206
	local -a pl=($pats)
	set +f
	for ((i = 0; i < ${#au[@]}; i++)); do
		u=${au[$i]} h=${ah[$i]%/} id=${ai[$i]}
		for a in "${pl[@]}"; do
			a=${a//%%/$pct}
			a=${a//\%h/$h}
			a=${a//\%u/$u}
			if [[ $a == *%U* ]]; then
				[[ -n $id ]] || {
					[[ $seen == *" %U "* ]] || echo "C|%U in AuthorizedKeysFile (no uid known here)"
					seen+="%U "
					continue
				}
				a=${a//\%U/$id}
			fi
			a=${a//$pct/%}
			f=$a
			[[ $f == /* ]] || f="$h/$f"
			[[ $h == */administrators_authorized_keys ]] && f=$h
			[[ $seen == *" $f "* ]] && continue
			seen+="$f "
			if [[ ! -e $f ]]; then
				# Missing, or hidden behind a folder this account cannot enter?
				d=${f%/*}
				while [[ -n $d && ! -e $d ]]; do
					[[ $d == */* ]] || break
					d=${d%/*}
				done
				[[ -d $d && ! -x $d && $seen != *" $d "* ]] && {
					seen+="$d "
					printf 'X|%s\n' "$d"
				}
				continue
			fi
			[[ -f $f && -r $f ]] || {
				printf 'X|%s\n' "$f"
				continue
			}
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				hl_trim line "$line"
				[[ -z $line || $line == \#* ]] && continue
				sk_ksplit "$line"
				sk_ktype "$KT" || continue
				if [[ $KT == ssh-rsa ]]; then
					ku+=("$u") rsa+=("$KT $KB")
				else
					printf 'K|%s|%s|\n' "${u//|/}" "$KT"
				fi
			done <"$f"
		done
	done
	# Only RSA has a size to ask for; one ssh-keygen for all of them.
	((${#rsa[@]})) || return 0
	printf '%s\n' "${rsa[@]}" >"${TD}authkeys.rsa"
	sk_fp_batch "${TD}authkeys.rsa" "${#rsa[@]}"
	for ((i = 0; i < ${#rsa[@]}; i++)); do printf 'K|%s|ssh-rsa|%s\n' "${ku[$i]//|/}" "${SK_BITS[$i]:-}"; done
}

hl_sshperms_scan() { # -> F|kind|mode|uid|name for ~/.ssh: dir, key (private), file (others must not write); X|name
	local d=${HOME:-}/.ssh f r mode uid nm first n keys="/"
	local -a files=()
	[[ -d $d ]] || return 0
	[[ -r $d && -x $d ]] || {
		printf 'X|%s\n' "~/.ssh"
		return 0
	}
	for f in "$d"/* "$d"/.[!.]* "$d"/*/* "$d"/*/.[!.]*; do
		[[ -f $f ]] || continue
		r=${f#"$d"/}
		if [[ ! -r $f ]]; then
			printf 'X|%s\n' "$r"
			continue
		fi
		files+=("$f")
		# The marker may follow a blank line or a comment.
		n=0
		while ((n < 5)) && IFS= read -r -n 128 first; do
			n=$((n + 1))
			if [[ $first == *"-----BEGIN"*"PRIVATE KEY-----"* ]]; then
				keys+="$r/"
				break
			fi
		done <"$f" 2>/dev/null
	done
	# ls, not stat: its flags differ between GNU and BSD.
	LC_ALL=C ls -ldnL -- "$d" ${files[@]+"${files[@]}"} 2>/dev/null | while read -r mode _ uid _ _ _ _ _ nm; do
		if [[ $nm == "$d" ]]; then
			printf 'F|dir|%s|%s|%s\n' "$mode" "$uid" "~/.ssh"
			continue
		fi
		nm=${nm#"$d"/}
		if [[ $keys == *"/$nm/"* ]]; then
			printf 'F|key|%s|%s|%s\n' "$mode" "$uid" "$nm"
		elif [[ $nm == authorized_keys* || $nm == config ]]; then
			printf 'F|file|%s|%s|%s\n' "$mode" "$uid" "$nm"
		fi
	done
}

hl_start_common() {
	local h
	hl_want certs && hl_certs_start
	hl_want certs && ((${#CRT_F[@]})) && hl_tool_ok ssl && hl_cap tool_ssl hl_tool_run ssl
	hl_want backup && hl_tool_ok backup && hl_cap tool_backup hl_tool_run backup
	hl_want docker && hl_have docker docker_ps && hl_tool_ok docker && hl_cap tool_docker hl_tool_run docker
	hl_want tasks && hl_tool_ok cron && hl_cap tool_cron hl_tool_run cron
	# It asks a dozen tools, so it gets more time than one probe.
	hl_want drift && hl_drift_ok && HL_TMO=$((HL_TMO * 3)) hl_cap drift hl_drift_run
	if [[ -n ${_PT_LIB_LOADED:-} ]] && { hl_want ports || hl_want sshd; }; then
		hl_cap ports pt_collect
	fi
	hl_want authkeys && hl_cap authkeys hl_authkeys_scan
	hl_want sshperms && hl_cap sshperms hl_sshperms_scan
	hl_want docker && hl_have docker docker_ps && hl_cap docker_ps dk ps -a --format '{{.Names}}|{{.State}}|{{.Status}}'
	if hl_want dns; then
		if hl_have getent dns; then
			hl_cap dns getent hosts "$HL_DNS_NAME"
		elif hl_have nslookup dns; then
			hl_cap dns nslookup "$HL_DNS_NAME"
		fi
	fi
	if hl_want outbound; then
		h=$HL_OUT
		hl_cap outbound hl_tcp "${h%:*}" "${h##*:}" 5
	fi
	hl_want custom && hl_custom_start
	if [[ -z $HL_FX ]]; then
		[[ -z $HL_ONLY ]] && hl_cap sched hl_sched_state
		if [[ -z $HL_ONLY ]] || hl_want trend; then hl_cap histdig hl_hist_digest; fi
	fi
	return 0
}

# --- Parse phase: Linux -----------------------------------------------------------
hl_memtotal() { # -> HL_MT (KB), 0 when unknown
	local k v
	HL_MT=0
	hl_path meminfo /proc/meminfo
	[[ -r $HP ]] || return 1
	while read -r k v _; do
		[[ $k == MemTotal: ]] && HL_MT=$v && break
	done <"$HP"
	[[ $HL_MT =~ ^[0-9]+$ ]] || HL_MT=0
}

hl_p_sys_linux() { # load, memory, swap, uptime
	local a b c cores=0 x k v mt="" ma="" mf=0 bu=0 ca=0 st=0 sf=0 p up kern="" pretty="" line
	if hl_want load; then
		hl_path loadavg /proc/loadavg
		hl_path stat /proc/stat
		if [[ -r $HP ]]; then
			while read -r a _; do
				case $a in cpu[0-9]*) cores=$((cores + 1)) ;; cpu) ;; *) break ;; esac
			done <"$HP"
		fi
		((cores > 0)) || cores=1
		hl_path loadavg /proc/loadavg
		if [[ -r $HP ]] && read -r a b c _ <"$HP" && [[ $b =~ ^[0-9]+\.[0-9][0-9]$ ]]; then
			x=${b/./}
			x=$((10#$x / cores))
			hl_m load "" "$x" "${x}%" "load $a $b $c (1, 5, 15 min) on $cores cores"
		else
			hl_m load "" "" "" "cannot read /proc/loadavg" u
		fi
	fi
	if hl_want memory || hl_want swap; then
		hl_path meminfo /proc/meminfo
		if [[ -r $HP ]]; then
			while read -r k v _; do
				case $k in
				MemTotal:) mt=$v ;; MemAvailable:) ma=$v ;; MemFree:) mf=$v ;; Buffers:) bu=$v ;;
				Cached:) ca=$v ;; SwapTotal:) st=$v ;; SwapFree:) sf=$v ;;
				esac
			done <"$HP"
		fi
		if [[ $mt =~ ^[0-9]+$ ]] && ((mt > 0)); then
			[[ -n $ma ]] || ma=$((mf + bu + ca))
			p=$(((mt - ma) * 100 / mt))
			hl_kb "$ma"
			a=$HKB
			hl_kb "$mt"
			hl_want memory && hl_m memory "" "$p" "${p}%" "$a available of $HKB"
			if hl_want swap; then
				if ((st > 0)); then
					p=$(((st - sf) * 100 / st))
					hl_kb $((st - sf))
					a=$HKB
					hl_kb "$st"
					hl_m swap "" "$p" "${p}%" "$a used of $HKB"
				else
					hl_m swap "" "" "none" "no swap is configured" n
				fi
			fi
		else
			hl_want memory && hl_m memory "" "" "" "cannot read /proc/meminfo" u
			hl_want swap && hl_m swap "" "" "" "cannot read /proc/meminfo" u
		fi
	fi
	hl_path osrelease /proc/sys/kernel/osrelease
	[[ -r $HP ]] && read -r kern <"$HP"
	hl_path os_release /etc/os-release
	if [[ -r $HP ]]; then
		while IFS= read -r line; do
			[[ $line == PRETTY_NAME=* ]] || continue
			pretty=${line#PRETTY_NAME=}
			pretty=${pretty#\"}
			pretty=${pretty%\"}
		done <"$HP"
	fi
	printf 'Y|%s|%s\n' "${pretty:-Linux}" "$kern"
	if hl_want uptime; then
		hl_path uptime /proc/uptime
		if [[ -r $HP ]] && read -r up _ <"$HP" && [[ ${up%.*} =~ ^[0-9]+$ ]]; then
			up=${up%.*}
			hl_m uptime "" "$((up / 86400))" "$((up / 86400))d" "up $((up / 86400)) days $(((up % 86400) / 3600)) h, kernel ${kern:-?}"
		else
			hl_m uptime "" "" "" "cannot read /proc/uptime" u
		fi
	fi
}

hl_skip_fs() { # filesystem mount-point : 0 when it is not a real volume
	case $1 in
	tmpfs | devtmpfs | udev | none | shm | devfs | efivarfs | ramfs | rootfs | squashfs | /dev/loop* | /dev/sr* | cgroup*) return 0 ;;
	esac
	case $2 in
	/proc | /proc/* | /sys | /sys/* | /dev | /dev/* | /run | /run/* | /snap/* | /var/lib/docker/* | /var/lib/containers/* | /boot/efi) return 0 ;;
	/etc/resolv.conf | /etc/hostname | /etc/hosts) return 0 ;;
	/System/Volumes/VM | /System/Volumes/Preboot | /System/Volumes/Update* | /System/Volumes/xarts | /System/Volumes/iSCPreboot | /System/Volumes/Hardware | /private/var/vm | /Library/Developer/CoreSimulator/*) return 0 ;;
	esac
	[[ -z $HL_FX && -f $2 ]] && return 0 # a bind-mounted file (containers)
	return 1
}

hl_fit() { # mountpoint -> FIT " · full in N days", when the metrics tool recorded enough to tell
	local f="$HL_ROOT/tools/metrics/state/forecast" m p r t _
	FIT=""
	[[ -n $HL_FX ]] && f="$HL_FX/forecast"
	[[ -r $f ]] || return 0
	[[ -n $HL_FX || -n $(find "$f" -mmin -180 2>/dev/null) ]] || return 0 # the recorder stopped
	# macOS: "/" is the sealed system, the volume that fills is Data (metrics calls it "/").
	if [[ $HL_OS == macos ]]; then case $1 in / | /System/Volumes/*) [[ $1 == /System/Volumes/Data ]] || return 0; set -- / ;; esac; fi
	while IFS=$'\t' read -r m _ p t r _; do
		[[ $m == "$1" && $t =~ ^[0-9]+$ && $r =~ ^[0-9]+$ ]] && ((t <= 90 && r >= 50)) || continue
		case $t in 0) FIT=" · full today at this rate" ;; 1) FIT=" · full in a day at this rate" ;; *) FIT=" · full in $t days at this rate" ;; esac
	done <"$f"
}

hl_p_disk() { # df -kP (Linux, macOS)
	local fs blocks used avail cap mp seen=" " n=0 p a
	hl_out df_k || {
		hl_m disk "" "" "" "df gave nothing" u
		return
	}
	while read -r fs blocks used avail cap mp; do
		[[ $blocks =~ ^[0-9]+$ ]] && ((blocks > 0)) || continue
		hl_skip_fs "$fs" "$mp" && continue
		[[ $seen == *" $fs "* ]] && continue # one row per device
		seen+="$fs "
		p=${cap%\%}
		[[ $p =~ ^[0-9]+$ ]] || continue
		hl_kb "$avail"
		a=$HKB
		hl_kb "$blocks"
		hl_fit "$mp"
		hl_m disk "$mp" "$p" "${p}%" "$a free of $HKB on $fs$FIT"
		n=$((n + 1))
	done <"$HO"
	((n)) || hl_m disk "" "" "" "no real volume in the df output" u
}

hl_p_inodes() { # df -iP (Linux) / df -ki (macOS: nine columns)
	local fs a b c d e f g mp seen=" " n=0 p tot
	hl_out df_i || {
		hl_m inodes "" "" "" "df gave nothing" u
		return
	}
	while read -r fs a b c d e f g mp; do
		if [[ $HL_OS == macos ]]; then
			p=${g%\%}
			tot=$((${e//[!0-9]/} + ${f//[!0-9]/} + 0))
		else
			# Filesystem Inodes IUsed IFree IUse% Mounted on
			p=${d%\%}
			tot=${a//[!0-9]/}
			mp="$e${f:+ $f}${g:+ $g}${mp:+ $mp}"
		fi
		[[ $p =~ ^[0-9]+$ && $tot =~ ^[0-9]+$ ]] && ((tot > 0 && p <= 100)) || continue # over 100 %: a network / 9p mount that does not count inodes
		hl_skip_fs "$fs" "$mp" && continue
		[[ $seen == *" $fs "* ]] && continue
		seen+="$fs "
		hl_m inodes "$mp" "$p" "${p}%" "$tot inodes on $fs"
		n=$((n + 1))
	done <"$HO"
	((n)) || hl_m inodes "" "" "none" "no volume here counts inodes" n
}

hl_p_mounts() { # fstab says read-write but it is read-only now; fstab entries not mounted
	local dev mp type opts ro=" " mnt=" " n=0 bad=0 names="" floor=""
	hl_path mounts /proc/mounts
	[[ -r $HP ]] || {
		hl_m mounts "" "" "" "cannot read /proc/mounts" u
		return
	}
	while read -r dev mp type opts _; do
		mnt+="$mp "
		ro=${ro// $mp / }
		[[ ,$opts, == *,ro,* ]] && ro+="$mp "
	done <"$HP"
	hl_path fstab /etc/fstab
	if [[ -r $HP ]]; then
		while read -r dev mp type opts _; do
			[[ -z $dev || $dev == \#* || $type == swap || $mp == none || -z $mp ]] && continue
			[[ ,$opts, == *,noauto,* ]] && continue
			n=$((n + 1))
			if [[ $mnt != *" $mp "* ]]; then
				bad=$((bad + 1))
				names+="${names:+, }$mp not mounted"
			elif [[ $ro == *" $mp "* && ,$opts, != *,ro,* ]]; then
				bad=$((bad + 1))
				names+="${names:+, }$mp is read-only"
				[[ $mp == / ]] && floor=c
			fi
		done <"$HP"
	fi
	if ((n == 0)); then
		hl_m mounts "" 0 "ok" "fstab lists no volume to compare"
	else
		names=${names//'\040'/ } # fstab writes a space in a path as \040
		hl_m mounts "" "$bad" "$bad of $n" "${names:-every fstab volume is mounted as written}" "$floor"
	fi
}

hl_p_procs_linux() { # /proc/*/stat, two samples: zombies, biggest, busiest
	local line pid comm rest phase=0 z=0 zn="" top=0 topn="" t v d best=-1 bestn="" p
	hl_out procstat || {
		hl_want zombies && hl_m zombies "" "" "" "cannot read /proc" u
		hl_want hog_mem && hl_m hog_mem "" "" "" "cannot read /proc" u
		hl_want hog_cpu && hl_m hog_cpu "" "" "" "cannot read /proc" u
		return
	}
	set -f
	while IFS= read -r line; do
		if [[ $line == --- ]]; then
			phase=1
			continue
		fi
		pid=${line%% *}
		comm=${line#*(}
		comm=${comm%)*}
		rest=${line##*) }
		# shellcheck disable=SC2086
		set -- $rest
		[[ $pid =~ ^[0-9]+$ && $# -ge 22 ]] || continue
		t=$((${12} + ${13}))
		if ((phase == 0)); then
			printf -v "_HT_$pid" '%s' "$t"
			if [[ $1 == Z ]]; then
				z=$((z + 1))
				((z <= 5)) && zn+="${zn:+, }$comm"
			fi
			((${22} > top)) && top=${22} topn="$comm (pid $pid)"
		else
			v="_HT_$pid"
			[[ -n ${!v:-} ]] || continue
			d=$((t - ${!v}))
			((d > best)) && best=$d bestn="$comm (pid $pid)"
		fi
	done <"$HO"
	set +f
	hl_want zombies && hl_m zombies "" "$z" "$z" "${zn:-no zombie processes}"
	if hl_want hog_mem; then
		hl_memtotal
		if ((HL_MT > 0 && top > 0)); then
			p=$((top * 4 * 100 / HL_MT))
			hl_kb $((top * 4))
			hl_m hog_mem "" "$p" "${p}%" "$topn holds $HKB"
		else
			hl_m hog_mem "" "" "" "no process sizes in /proc" u
		fi
	fi
	if hl_want hog_cpu; then
		if ((best >= 0)); then
			hl_m hog_cpu "" "$best" "${best}%" "$bestn used ${best}% of one core in the last second"
		else
			hl_m hog_cpu "" "" "" "no second sample of /proc" u
		fi
	fi
}

hl_p_services_linux() { # also the failed timers (tasks)
	local unit rest n=0 names="" tn=0 tnames="" line
	if hl_out sd_failed && [[ ${HRC:-0} == 0 ]]; then
		while read -r unit rest; do
			[[ $unit == *.* ]] || continue
			n=$((n + 1))
			((n <= 6)) && names+="${names:+, }$unit"
			if [[ $unit == *.timer ]]; then
				tn=$((tn + 1))
				tnames+="${tnames:+, }$unit"
			fi
		done <"$HO"
		((n > 6)) && names+=", +$((n - 6)) more"
		hl_want services && hl_m services "" "$n" "$n" "${names:-no failed units}"
		HL_TASKS=("$tn" "$tn" "${tnames:-no failed timers (a failed job is a failed service: see Failed services)}" "")
	elif hl_out rc_status; then
		while IFS= read -r line; do
			[[ $line == *crashed* ]] || continue
			read -r unit rest <<<"$line"
			n=$((n + 1))
			((n <= 6)) && names+="${names:+, }$unit"
		done <"$HO"
		hl_want services && hl_m services "" "$n" "$n" "${names:-no crashed services (OpenRC)}"
		HL_TASKS=("" "none" "no timers on OpenRC; cron failures are in its mail / log" n)
	else
		hl_want services && hl_m services "" "" "" "no running systemd or OpenRC found" u
		HL_TASKS=("" "none" "no systemd timers here" n)
	fi
}

hl_p_timesync_linux() {
	local line sync="" svc="" off="" i
	if hl_out timedatectl && [[ ${HRC:-0} == 0 ]]; then
		while IFS= read -r line; do
			case $line in
			*"synchronized: yes"*) sync=yes ;;
			*"synchronized: no"*) sync=no ;;
			*"NTP service:"*) svc=${line#*: } ;;
			esac
		done <"$HO"
	fi
	if [[ $sync != yes ]] && hl_out chrony && [[ ${HRC:-0} == 0 ]]; then
		while IFS= read -r line; do
			case $line in
			"Leap status"*) if [[ $line == *Normal* ]]; then sync=yes; else sync=no; fi ;;
			"System time"*) off=${line#*: } ;;
			esac
		done <"$HO"
		svc=chrony
	fi
	if [[ $sync == yes ]] && hl_tool system; then # how far off, by the system tool's limit
		for ((i = 0; i < ${#TF_N[@]}; i++)); do
			[[ ${TF_N[i]} == offset && ${TF_L[i]} == w ]] || continue
			hl_m timesync "" 1 "off" "${TF_T[i]}${svc:+ (NTP service: $svc)}"
			return
		done
	fi
	case $sync in
	yes) hl_m timesync "" 0 "in sync" "the clock is synchronized${svc:+ (NTP service: $svc)}${off:+, $off}" ;;
	no) hl_m timesync "" 1 "not synced" "the clock is not synchronized${svc:+ (NTP service: $svc)}" ;;
	*) hl_m timesync "" "" "" "timedatectl / chronyc gave no answer (containers share the host's clock)" u ;;
	esac
}

hl_p_updates_linux() {
	local bk="" c n=0 sec="" i via=""
	if [[ -n ${_PKGS_LIB_LOADED:-} ]]; then
		for c in apt:apt_sim dnf:dnf_check apk:apk_upg pacman:pacman_qu zypper:zypper_lu; do
			hl_out "${c#*:}" || continue
			bk=${c%%:*}
			pk_reset
			pk_read "$bk" "${HRC:-0}" <"$HO" || bk=""
			break
		done
	fi
	if [[ -z $bk ]]; then
		hl_want updates && hl_m updates "" "" "" "no answer from apt, dnf, yum, apk, pacman or zypper" u
		hl_want updates_sec && hl_m updates_sec "" "" "" "no answer from apt, dnf, yum, apk, pacman or zypper" u
		return
	fi
	# Packages that are held back do not count: an upgrade would leave them.
	for ((i = 0; i < ${#PK_NAME[@]}; i++)); do
		[[ ${PK_FLAG[$i]} == kept ]] && continue
		n=$((n + 1))
		[[ ${PK_SEC[$i]} == 1 ]] && sec=$((${sec:-0} + 1))
	done
	case $bk in
	apt) via="apt, from the lists already downloaded" sec=${sec:-0} ;;
	dnf) via="dnf / yum, cached metadata" ;;
	apk) via="apk, cached index" ;;
	pacman) via="pacman, local database" ;;
	zypper) via="zypper, cached metadata" ;;
	esac
	hl_want updates && hl_m updates "" "$n" "$n" "$n packages can be upgraded ($via)"
	hl_want updates_sec || return 0
	case $bk in
	apk | pacman)
		hl_m updates_sec "" "" "" "$bk does not mark security updates" u
		return
		;;
	dnf | zypper)
		if hl_out pkg_sec && [[ ${HRC:-0} == 0 || $bk$HRC == zypper100 || $n$HRC == 05 ]]; then
			pk_read_sec "$bk" <"$HO"
			sec=$PK_NSEC
		else
			hl_m updates_sec "" "" "" "no cached advisory data ($bk)" u
			return
		fi
		;;
	esac
	hl_m updates_sec "" "$sec" "$sec" "$sec of them are security updates"
}

hl_p_reboot_linux() {
	local f p rc="" kern="" a=0
	if [[ -z ${_PKGS_LIB_LOADED:-} ]]; then
		hl_m reboot "" "" "" "needs lib/pkgs.sh from the toolbox" u
		return
	fi
	hl_path reboot_required /var/run/reboot-required
	f=$HP
	hl_path reboot_required.pkgs /var/run/reboot-required.pkgs
	p=$HP
	hl_out needs_restarting && rc=$HRC
	hl_path osrelease /proc/sys/kernel/osrelease
	[[ -z $HL_FX && -r $HP ]] && read -r kern <"$HP"
	hl_have apt-get apt_sim && a=1
	pk_reboot "$f" "$p" "$rc" "$kern" /lib/modules $a
	case $PK_RB in
	1) hl_m reboot "" 1 "required" "$PK_RBT" ;;
	0) hl_m reboot "" 0 "no" "$PK_RBT" ;;
	*) hl_m reboot "" "" "" "$PK_RBT" u ;;
	esac
}

hl_p_fw_linux() {
	local a="" b="" c="" ufw="" line txt
	if hl_out fw_active; then
		{
			read -r a
			read -r b
			read -r c
		} <"$HO"
	fi
	hl_path ufw_conf /etc/ufw/ufw.conf
	if [[ -r $HP ]]; then
		while IFS= read -r line; do
			case $line in ENABLED=yes*) ufw=on ;; ENABLED=no*) ufw=off ;; esac
		done <"$HP"
	fi
	if [[ $a == active ]]; then
		hl_m firewall "" 0 "on" "firewalld is running"
	elif [[ $ufw == on ]]; then
		hl_m firewall "" 0 "on" "ufw is enabled"
	elif hl_out nft_rules && txt=$(<"$HO") && [[ $txt == *"hook input"* ]]; then
		hl_m firewall "" 0 "on" "nftables has an input chain"
	elif hl_out ipt_rules && txt=$(<"$HO") && [[ $txt == *"-A INPUT"* || $txt == *"-P INPUT DROP"* ]]; then
		hl_m firewall "" 0 "on" "iptables has input rules"
	elif [[ $c == active ]]; then
		hl_m firewall "" 0 "on" "the nftables service is active"
	elif [[ $ufw == off ]]; then
		hl_m firewall "" 1 "off" "ufw is installed but disabled"
	elif ((HL_EUID == 0)) && { hl_out nft_rules || hl_out ipt_rules; }; then
		hl_m firewall "" 1 "off" "no input rules are loaded (nftables / iptables)"
	elif [[ -z $a$ufw ]] && ! hl_have nft nft_rules && ! hl_have iptables ipt_rules; then
		hl_m firewall "" "" "" "no firewall tool found (no firewalld, ufw, nft or iptables)" u
	else
		hl_m firewall "" "" "" "the rules are readable by root only (run as root, or open the firewall tool)" u
	fi
}

hl_p_logins_linux() {
	local line n=0 src="the auth log"
	hl_out authlog || {
		hl_m logins "" "" "" "the auth log is not readable (root or the adm group) and no journal answered" u
		return
	}
	hl_out authlog.src && read -r src <"$HO"
	hl_out authlog
	while IFS= read -r line; do
		case $line in *"Failed password"* | *"authenticating user"* | *"authentication failure"*) n=$((n + 1)) ;; esac
	done <"$HO"
	hl_m logins "" "$n" "$n" "$n failed logins in $src"
}

hl_p_accounts_linux() {
	local name pw last min max warn inact exp left l2 what n=0 best="" bwhat=""
	hl_path shadow /etc/shadow
	[[ -r $HP ]] || {
		hl_m accounts "" "" "" "/etc/shadow is readable by root only" u
		return
	}
	while IFS=: read -r name pw last min max warn inact exp _; do
		[[ -n $name ]] || continue
		left="" what=""
		if [[ $exp =~ ^[0-9]+$ ]] && ((exp > 0)); then
			left=$((exp - HL_TODAY))
			what="the account $name expires"
		fi
		if [[ $pw == \$* && $last =~ ^[0-9]+$ && $max =~ ^[0-9]+$ ]] && ((last > 0 && max < 99999)); then
			l2=$((last + max - HL_TODAY))
			if [[ -z $left ]] || ((l2 < left)); then
				left=$l2
				what="the password of $name expires"
			fi
		fi
		[[ -n $left ]] || continue
		n=$((n + 1))
		if [[ -z $best ]] || ((left < best)); then
			best=$left
			bwhat=$what
		fi
	done <"$HP"
	if ((n == 0)); then
		hl_m accounts "" 99999 "none" "no password or account has an expiry date"
	elif ((best < 0)); then
		hl_m accounts "" "$best" "expired" "$bwhat: $((-best)) days ago ($n with an expiry date)"
	else
		hl_m accounts "" "$best" "${best}d" "$bwhat in $best days ($n with an expiry date)"
	fi
}

hl_p_nopass_linux() {
	local name pw n=0 names="" blind=0 seen=" " f
	for f in passwd shadow; do
		hl_path "$f" "/etc/$f"
		[[ -r $HP ]] || {
			blind=1
			continue
		}
		while IFS=: read -r name pw _ || [[ -n $name ]]; do
			[[ -n $name && $name != [+-]* && -z $pw && $seen != *" $name "* ]] || continue
			seen+="$name "
			n=$((n + 1))
			((n <= 6)) && names+="${names:+, }$name"
		done <"$HP"
	done
	((n > 6)) && names+=", +$((n - 6)) more"
	if ((n)); then
		((blind)) && names+="; /etc/shadow is readable by root only, there may be more"
		hl_m nopass "" "$n" "$n" "$names"
	elif ((blind)); then
		hl_m nopass "" "" "" "/etc/shadow is readable by root only" u
	else
		hl_m nopass "" 0 "none" "no account has an empty password"
	fi
}

hl_p_fail2ban_linux() {
	local line="" st
	if ! hl_have fail2ban-server f2b; then
		hl_m fail2ban "" "" "none" "fail2ban is not installed" n
	elif hl_out f2b && [[ $HRC == 0 ]]; then
		hl_m fail2ban "" 0 "running" "fail2ban is running"
	else
		IFS= read -r line <"$HO"
		hl_trim st "${line##*:}"
		case $st in
		inactive | failed | deactivating | stopped | crashed | stopping)
			hl_m fail2ban "" 1 "$st" "fail2ban is installed but not running ($st)"
			;;
		activating | reloading | starting) hl_m fail2ban "" "" "$st" "fail2ban is $st; run the check again in a moment" u ;;
		*) hl_m fail2ban "" "" "" "fail2ban is installed, but no systemd or OpenRC answered for it" u ;;
		esac
	fi
}

hl_p_proc_linux() { # file handles, the connection table
	local a b _
	if hl_want files; then
		hl_path file_nr /proc/sys/fs/file-nr
		a="" b=""
		[[ -r $HP ]] && read -r a _ b <"$HP"
		if [[ ! $a =~ ^[0-9]+$ || ! $b =~ ^[1-9][0-9]*$ ]]; then
			hl_m files "" "" "" "cannot read /proc/sys/fs/file-nr" u
		elif ((${#b} > 15)); then # newer kernels: as good as no limit
			hl_m files "" 0 "0%" "$a open, the kernel sets no real limit"
		else hl_m files "" "$((a * 100 / b))" "$((a * 100 / b))%" "$a open of $b"; fi
	fi
	hl_want conntrack || return 0
	a="" b=""
	hl_path ct_count /proc/sys/net/netfilter/nf_conntrack_count
	[[ -r $HP ]] && read -r a <"$HP"
	hl_path ct_max /proc/sys/net/netfilter/nf_conntrack_max
	[[ -r $HP ]] && read -r b <"$HP"
	if [[ $a =~ ^[0-9]+$ && $b =~ ^[1-9][0-9]*$ ]]; then
		hl_m conntrack "" "$((a * 100 / b))" "$((a * 100 / b))%" "$a of $b connections"
	else hl_m conntrack "" "" "none" "the firewall tracks no connections here" n; fi
}

hl_p_eol_linux() { # when free security updates end for this release
	local line k v id="" ver="" end="" roll="" f=$SCRIPT_DIR/eol.conf a b c d e src="" note=""
	hl_path os_release /etc/os-release
	[[ -r $HP ]] && while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		k=${line%%=*} v=${line#*=}
		v=${v#[\"\']} v=${v%[\"\']}
		case $k in ID) id=$v ;; VERSION_ID) ver=$v ;; SUPPORT_END) end=$v ;; BUILD_ID) roll=$v ;; esac
	done <"$HP"
	if [[ $roll == rolling ]]; then
		hl_m eol "" 99999 "rolling" "$id has no releases: it is supported as long as it is updated"
		return
	fi
	if hl_date_ok "$end"; then
		src="by its own os-release"
	else
		end=""
		[[ -r $f ]] && while IFS='|' read -r a b c d e; do
			[[ -n $ver && $a == "$id" && $b == "$ver" ]] && hl_date_ok "$c" || continue
			end=$c src="eol.conf"
			e=${e%$'\r'}
			[[ $d != "$c" && ! $HL_ISO < $d ]] && note="; regular support ended on $d, what follows is long-term support"
			[[ -n $e ]] && note+="; paid or extended support until $e"
		done <"$f"
	fi
	if [[ -z $end ]]; then
		hl_m eol "" "" "" "no end date known for ${id:-this system}${ver:+ $ver}: it names none itself, and eol.conf does not list it" u
		return
	fi
	dt_civil "${end%%-*}" "${end:5:2}" "${end:8:2}"
	k=$((CIV - HL_TODAY))
	if ((k < 0)); then
		hl_m eol "" "$k" "ended" "no free security updates since $end ($src)$note"
	else hl_m eol "" "$k" "${k}d" "free security updates until $end ($src)$note"; fi
}

hl_p_hw() { # id tool finding-name : what the storage or system tool says about it
	local i why=""
	local -a l=() t=() n=()
	hl_want "$1" || return 0
	if ! hl_tool_ok "$2"; then
		hl_m "$1" "" "" "none" "needs the $2 tool of the toolbox" n
		return
	elif ! hl_tool "$2"; then
		hl_m "$1" "" "" "" "the $2 tool gave no answer" u
		return
	fi
	for ((i = 0; i < ${#TF_N[@]}; i++)); do
		[[ ${TF_N[i]} == "$3" ]] || continue
		# lib/check.sh answers "unknown" when asked by name for what is not there.
		case ${TF_T[i]} in "nothing of this kind here"* | "no sensor here"*) why=${TF_T[i]} && continue ;; esac
		l+=("${TF_L[i]}") t+=("${TF_T[i]}") n+=(-)
	done
	if ((${#l[@]} == 0)); then
		hl_m "$1" "" "" "none" "${why:-the $2 tool did not look at it}" n
		return
	fi
	TF_L=("${l[@]}") TF_T=("${t[@]}") TF_N=("${n[@]}")
	hl_tool_sum
	if [[ $TS_FL == u ]]; then
		hl_m "$1" "" "" "" "$TS_TXT" u
	elif ((TS_N)); then
		hl_m "$1" "" "$TS_N" "$TS_N of ${#TF_L[@]}" "$TS_TXT" "$TS_FL"
	else
		for ((i = 0; i < ${#TF_T[@]} && i < 6; i++)); do why+="${why:+, }${TF_T[i]}"; done
		hl_m "$1" "" 0 "ok" "$why"
	fi
}

# --- Parse phase: macOS -----------------------------------------------------------
hl_p_sys_macos() {
	local cores="" lavg="" mem="" boot="" swap="" kern="" a b c x p ps=4096 k v free=0 line st su up
	if hl_out sysctl; then
		{
			read -r cores
			read -r lavg
			read -r mem
			read -r boot
			read -r swap
			read -r kern
		} <"$HO"
	fi
	printf 'Y|%s|%s\n' "macOS" "$kern"
	[[ $cores =~ ^[0-9]+$ ]] && ((cores > 0)) || cores=1
	if hl_want load; then
		read -r _ a b c _ <<<"$lavg"
		if [[ $b =~ ^[0-9]+\.[0-9][0-9]$ ]]; then
			x=${b/./}
			x=$((10#$x / cores))
			hl_m load "" "$x" "${x}%" "load $a $b $c (1, 5, 15 min) on $cores cores"
		else
			hl_m load "" "" "" "sysctl vm.loadavg gave nothing" u
		fi
	fi
	HL_MT=0
	[[ $mem =~ ^[0-9]+$ ]] && HL_MT=$((mem / 1024))
	if hl_want memory; then
		if hl_out vm_stat && ((HL_MT > 0)); then
			while IFS= read -r line; do
				case $line in
				*"page size of "*)
					ps=${line#*page size of }
					ps=${ps%% *}
					;;
				"Pages free:"* | "Pages inactive:"* | "Pages speculative:"* | "Pages purgeable:"*)
					v=${line##*:}
					v=${v//[!0-9]/}
					free=$((free + ${v:-0}))
					;;
				esac
			done <"$HO"
			free=$((free * ps / 1024))
			((free > HL_MT)) && free=$HL_MT
			p=$(((HL_MT - free) * 100 / HL_MT))
			hl_kb "$free"
			a=$HKB
			hl_kb "$HL_MT"
			hl_m memory "" "$p" "${p}%" "$a available of $HKB"
		else
			hl_m memory "" "" "" "vm_stat gave nothing" u
		fi
	fi
	if hl_want swap; then
		# total = 2048.00M  used = 1024.50M  free = 1023.50M
		st=${swap#*total = }
		st=${st%%.*}
		su=${swap#*used = }
		su=${su%%.*}
		if [[ $st =~ ^[0-9]+$ && $su =~ ^[0-9]+$ ]]; then
			if ((st > 0)); then
				p=$((su * 100 / st))
				hl_m swap "" "$p" "${p}%" "${su}M used of ${st}M"
			else
				hl_m swap "" 0 "0%" "no swap file in use"
			fi
		else
			hl_m swap "" "" "" "sysctl vm.swapusage gave nothing" u
		fi
	fi
	if hl_want uptime; then
		up=${boot#*sec = }
		up=${up%%,*}
		if [[ $up =~ ^[0-9]+$ ]]; then
			up=$((HL_NOW - up))
			hl_m uptime "" "$((up / 86400))" "$((up / 86400))d" "up $((up / 86400)) days $(((up % 86400) / 3600)) h, kernel ${kern:-?}"
		else
			hl_m uptime "" "" "" "sysctl kern.boottime gave nothing" u
		fi
	fi
}

hl_p_procs_macos() { # ps -axo stat=,pcpu=,rss=,pid=,comm=
	local st cpu rss pid comm z=0 zn="" top=0 topn="" best=-1 bestn="" c p
	hl_out ps_bsd || {
		hl_want zombies && hl_m zombies "" "" "" "ps gave nothing" u
		hl_want hog_mem && hl_m hog_mem "" "" "" "ps gave nothing" u
		hl_want hog_cpu && hl_m hog_cpu "" "" "" "ps gave nothing" u
		return
	}
	while read -r st cpu rss pid comm; do
		[[ $pid =~ ^[0-9]+$ && $rss =~ ^[0-9]+$ ]] || continue
		comm=${comm##*/}
		if [[ $st == Z* ]]; then
			z=$((z + 1))
			((z <= 5)) && zn+="${zn:+, }$comm"
		fi
		((rss > top)) && top=$rss topn="$comm (pid $pid)"
		c=${cpu%%[.,]*}
		[[ $c =~ ^[0-9]+$ ]] || c=0
		((c > best)) && best=$c bestn="$comm (pid $pid)"
	done <"$HO"
	hl_want zombies && hl_m zombies "" "$z" "$z" "${zn:-no zombie processes}"
	if hl_want hog_mem; then
		if ((HL_MT > 0 && top > 0)); then
			p=$((top * 100 / HL_MT))
			hl_kb "$top"
			hl_m hog_mem "" "$p" "${p}%" "$topn holds $HKB"
		else
			hl_m hog_mem "" "" "" "no process sizes from ps" u
		fi
	fi
	hl_want hog_cpu && hl_m hog_cpu "" "$best" "${best}%" "$bestn uses ${best}% of one core"
}

hl_p_services_macos() {
	local pid st label n=0 names=""
	hl_out launchctl || {
		hl_m services "" "" "" "launchctl gave nothing" u
		return
	}
	while read -r pid st label; do
		[[ $pid == - && $st =~ ^-?[0-9]+$ && $st != 0 ]] || continue
		[[ $label == com.apple.* ]] && continue
		n=$((n + 1))
		((n <= 6)) && names+="${names:+, }$label ($st)"
	done <"$HO"
	((n > 6)) && names+=", +$((n - 6)) more"
	hl_m services "" "$n" "$n" "${names:-no launchd job of yours exited with an error}"
}

hl_p_misc_macos() { # updates, firewall, time sync
	local line n=0 txt off
	if hl_want updates; then
		if hl_out brew_out; then
			while IFS= read -r line; do [[ -n $line ]] && n=$((n + 1)); done <"$HO"
			hl_m updates "" "$n" "$n" "$n Homebrew packages are outdated (macOS updates: System Settings)"
		else
			hl_m updates "" "" "" "no Homebrew; macOS updates are in System Settings › Software Update" u
		fi
	fi
	if hl_want firewall; then
		txt=""
		hl_out alf && txt=$(<"$HO")
		case $txt in
		*enabled* | *"State = 1"* | *"State = 2"*) hl_m firewall "" 0 "on" "the application firewall is on" ;;
		*disabled* | *"State = 0"*) hl_m firewall "" 1 "off" "the application firewall is off" ;;
		*) hl_m firewall "" "" "" "socketfilterfw gave no answer" u ;;
		esac
	fi
	if hl_want timesync; then
		if hl_out sntp && read -r off _ <"$HO" && [[ $off =~ ^[+-]?([0-9]+)\.[0-9]+$ ]]; then
			if ((10#${BASH_REMATCH[1]} < 5)); then
				hl_m timesync "" 0 "in sync" "offset $off s against time.apple.com"
			else
				hl_m timesync "" 1 "off by ${BASH_REMATCH[1]}s" "offset $off s against time.apple.com"
			fi
		else
			hl_m timesync "" "" "" "macOS only tells by asking a time server: turn network checks on (N)" u
		fi
	fi
}

# --- Parse phase: Windows ---------------------------------------------------------
hl_p_windows() {
	local line k v mt="" mf="" st="" sf="" up="" os="" cpu="" cores="" cbs="" wu="" hog="" end=0 p a b c d
	local -a disks=() svc=() users=()
	local id n names best bwhat left
	if hl_out win_ps; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			k=${line%%=*}
			v=${line#*=}
			case $k in
			mem_total) mt=$v ;; mem_free) mf=$v ;; swap_total) st=$v ;; swap_free) sf=$v ;;
			up) up=$v ;; os) os=$v ;; cpu) cpu=$v ;; cores) cores=$v ;;
			disk) disks+=("$v") ;; svcfail) svc+=("$v") ;; user) users+=("$v") ;;
			reboot_cbs) cbs=$v ;; reboot_wu) wu=$v ;; hog) hog=$v ;; end) end=1 ;;
			esac
		done <"$HO"
	fi
	printf 'Y|%s|%s\n' "${os:-Windows}" ""
	if ((! end)); then
		for id in load memory swap disk services hog_mem reboot uptime accounts; do
			hl_want "$id" && hl_m "$id" "" "" "" "PowerShell gave no answer (powershell.exe is needed for this check)" u
		done
		return
	fi
	if hl_want load; then
		if [[ $cpu =~ ^[0-9]+$ ]]; then
			hl_m load "" "$cpu" "${cpu}%" "CPU busy ${cpu}% now on ${cores:-?} logical cores (Windows has no load average)"
		else
			hl_m load "" "" "" "no CPU load from WMI" u
		fi
	fi
	if [[ $mt =~ ^[0-9]+$ && $mf =~ ^[0-9]+$ ]] && ((mt > 0)); then
		HL_MT=$mt
		p=$(((mt - mf) * 100 / mt))
		hl_kb "$mf"
		a=$HKB
		hl_kb "$mt"
		hl_want memory && hl_m memory "" "$p" "${p}%" "$a free of $HKB"
	else
		HL_MT=0
		hl_want memory && hl_m memory "" "" "" "no memory figures from WMI" u
	fi
	if hl_want swap; then
		if [[ $st =~ ^[0-9]+$ && $sf =~ ^[0-9]+$ ]] && ((st > 0)); then
			p=$(((st - sf) * 100 / st))
			hl_kb $((st - sf))
			a=$HKB
			hl_kb "$st"
			hl_m swap "" "$p" "${p}%" "$a of the $HKB page file in use"
		else
			hl_m swap "" "" "none" "no page file" n
		fi
	fi
	if hl_want disk; then
		n=0
		for v in ${disks[@]+"${disks[@]}"}; do
			IFS='|' read -r a b c d <<<"$v"
			[[ $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ ]] && ((b > 0)) || continue
			p=$(((b - c) * 100 / b))
			hl_kb $((c / 1024))
			k=$HKB
			hl_kb $((b / 1024))
			hl_fit "$a"
			hl_m disk "$a" "$p" "${p}%" "$k free of $HKB ($d)$FIT"
			n=$((n + 1))
		done
		((n)) || hl_m disk "" "" "" "no fixed disk from WMI" u
	fi
	if hl_want services; then
		n=0 names=""
		for v in ${svc[@]+"${svc[@]}"}; do
			n=$((n + 1))
			((n <= 6)) && names+="${names:+, }${v%%|*} (exit ${v##*|})"
		done
		((n > 6)) && names+=", +$((n - 6)) more"
		hl_m services "" "$n" "$n" "${names:-every automatic service runs or stopped cleanly}"
	fi
	if hl_want hog_mem; then
		IFS='|' read -r a b c <<<"$hog"
		if [[ $c =~ ^[0-9]+$ ]] && ((HL_MT > 0)); then
			p=$((c * 100 / HL_MT))
			hl_kb "$c"
			hl_m hog_mem "" "$p" "${p}%" "$a (pid $b) holds $HKB"
		else
			hl_m hog_mem "" "" "" "no process list from PowerShell" u
		fi
	fi
	if hl_want reboot; then
		if [[ $cbs == True || $wu == True ]]; then
			names=""
			[[ $cbs == True ]] && names="component servicing"
			[[ $wu == True ]] && names+="${names:+ and }Windows Update"
			hl_m reboot "" 1 "required" "a restart is pending for $names"
		else
			hl_m reboot "" 0 "no" "no pending restart (servicing, Windows Update)"
		fi
	fi
	if hl_want uptime; then
		if [[ $up =~ ^[0-9]+$ ]]; then
			hl_m uptime "" "$((up / 86400))" "$((up / 86400))d" "up $((up / 86400)) days $(((up % 86400) / 3600)) h, ${os:-Windows}"
		else
			hl_m uptime "" "" "" "no boot time from WMI" u
		fi
	fi
	if hl_want accounts; then
		n=0 best="" bwhat=""
		for v in ${users[@]+"${users[@]}"}; do
			IFS='|' read -r a b c <<<"$v"
			for k in "password:$b" "account:$c"; do
				[[ ${k#*:} =~ ^[0-9]+$ ]] || continue
				left=$((${k#*:} - HL_TODAY))
				n=$((n + 1))
				if [[ -z $best ]] || ((left < best)); then
					best=$left
					bwhat="the ${k%%:*} of $a expires"
				fi
			done
		done
		if ((n == 0)); then
			hl_m accounts "" 99999 "none" "no local password or account has an expiry date"
		elif ((best < 0)); then
			hl_m accounts "" "$best" "expired" "$bwhat: $((-best)) days ago"
		else
			hl_m accounts "" "$best" "${best}d" "$bwhat in $best days"
		fi
	fi
}

hl_p_misc_windows() { # time sync, firewall profiles, scheduled tasks
	local line txt src="" leap="" off=0 on=0 names="" i=0 w n=0 seen=" " rest name status res
	local -a prof=(domain private public) f=()
	if hl_want timesync; then
		txt=""
		hl_out w32tm && txt=$(<"$HO")
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in "Source:"*) src=${line#Source: } ;; "Leap Indicator:"*) leap=${line#Leap Indicator: } ;; esac
		done <<<"$txt"
		if [[ -z $src ]]; then
			hl_m timesync "" "" "" "w32tm gave no status (the Windows Time service is stopped, or a non-English Windows)" u
		elif [[ $leap == *"not synchronized"* || $src == *"Local CMOS"* || $src == *"Free-running"* ]]; then
			hl_m timesync "" 1 "not synced" "time source: $src"
		else
			hl_m timesync "" 0 "in sync" "time source: $src"
		fi
	fi
	if hl_want firewall; then
		if hl_out netsh_fw; then
			while IFS= read -r line; do
				line=${line%$'\r'}
				w=${line##* }
				[[ $line == State* || $line == *[[:space:]]ON || $line == *[[:space:]]OFF ]] || continue
				[[ $w == ON || $w == OFF ]] || continue
				((i < 3)) || continue
				names+="${names:+, }${prof[$i]} $w"
				if [[ $w == ON ]]; then on=$((on + 1)); else off=$((off + 1)); fi
				i=$((i + 1))
			done <"$HO"
		fi
		if ((i == 3)); then
			if ((off)); then
				hl_m firewall "" "$off" "$off off" "Windows Firewall profiles: $names"
			else
				hl_m firewall "" 0 "on" "Windows Firewall profiles: $names"
			fi
		else
			hl_m firewall "" "" "" "netsh gave no profile states (a non-English Windows?)" u
		fi
	fi
	if hl_want tasks; then
		if hl_out schtasks && [[ -s $HO ]]; then
			names=""
			while IFS= read -r line; do
				line=${line%$'\r'}
				[[ $line == \"* ]] || continue
				rest=${line#\"}
				rest=${rest%\"}
				rest=${rest//\",\"/$'\037'}
				IFS=$'\037' read -r -a f <<<"$rest"
				name=${f[1]:-} status=${f[3]:-} res=${f[6]:-}
				[[ $name == \\Microsoft\\* || -z $name || $name == *"$HL_TAG"* ]] && continue # HL_TAG: see hl_tool
				[[ $seen == *" $name "* ]] && continue
				seen+="$name "
				[[ $status == Disabled ]] && continue
				[[ $res =~ ^-?[0-9]+$ ]] || continue
				case $res in 0 | 267008 | 267009 | 267010 | 267011 | 267012 | 267014 | 267045) continue ;; esac
				n=$((n + 1))
				((n <= 5)) && names+="${names:+, }${name#\\} ($res)"
			done <"$HO"
			((n > 5)) && names+=", +$((n - 5)) more"
			HL_TASKS=("$n" "$n" "${names:-no task of yours ended with an error}" "")
		else
			HL_TASKS=("" "" "schtasks gave nothing" u)
		fi
	fi
}

hl_trend() { # "… slope r2 hours last" limit -> TR_D days until the limit ("" = no steady rise), TR_S "+1.2"
	local a b c d s r h v
	TR_D="" TR_S=""
	read -r a b c d s r h v <<<"$1"
	[[ $s$r$h =~ ^-?[0-9]+$ && $v =~ ^[0-9]+$ ]] && ((h >= 72 && r >= 50 && s >= 5)) || return 1
	printf -v TR_S '+%d.%02d' "$((s / 1000))" "$((s % 1000 / 10))"
	((v >= $2)) && TR_D=0 && return 0
	TR_D=$((($2 - v) * 1000 / s))
}

hl_p_trend() { # volumes that will be full soon
	local f="$HL_ROOT/tools/metrics/state/forecast" m p a t r _ n=0 seen=0 tag k b c d e nums have=$'\n' src
	[[ -n $HL_FX ]] && f="$HL_FX/forecast"
	# The metrics tool samples every few minutes: it knows better, as long as it records.
	if [[ -r $f ]] && [[ -n $HL_FX || -n $(find "$f" -mmin -180 2>/dev/null) ]]; then
		while IFS=$'\t' read -r m p a t r _; do
			[[ -n $m && $t =~ ^-?[0-9]+$ && $r =~ ^[0-9]+$ ]] || continue
			seen=$((seen + 1))
			have+="$m"$'\n'
			((t >= 0 && t <= 90 && r >= 50)) || continue
			hl_m trend "space $m" "$t" "${t}d" "$m is ${p%.*}% full and grows $a points a day (the metrics recorder)"
			n=$((n + 1))
		done <"$f"
	fi
	if [[ -n $HL_FX ]]; then src=$HL_FX/histdig; else
		hl_out histdig
		src=$HO
	fi
	[[ -r $src ]] && while IFS='|' read -r tag k a b c d e; do
		[[ $tag == HS ]] || continue
		nums=$e
		case $k in disk:?*) m="space ${k#*:}" ;; inodes:?*) m="inodes ${k#*:}" ;; *) continue ;; esac
		[[ $m == space\ * && $have == *$'\n'"${k#*:}"$'\n'* ]] && continue
		[[ $HL_OS == macos && $m == "space /System/"* && $have == *$'\n/\n'* ]] && continue # metrics calls it "/"
		read -r _ _ _ _ _ _ t p <<<"$nums"
		[[ $t =~ ^[0-9]+$ ]] && ((t >= 72)) && seen=$((seen + 1))
		hl_trend "$nums" 100 && ((TR_D <= 90)) || continue
		hl_m trend "$m" "$TR_D" "${TR_D}d" "${k#*:} is $p% full and grows ${TR_S#+} points a day (from the runs recorded here)"
		n=$((n + 1))
	done <"$src"
	((n)) && return 0
	if ((seen)); then
		hl_m trend "" 99999 "none" "no volume fills up within 90 days"
	else hl_m trend "" "" "none" "needs three days of recorded runs, or the metrics recorder" n; fi
}

# --- Parse phase: every system ----------------------------------------------------
HL_TASKS=() # value text note floor: what health found itself
hl_p_tasks() {
	if hl_tool cron && ((${#TF_L[@]})); then
		hl_tool_sum
		if [[ $TS_FL == u ]]; then
			hl_m tasks "" "" "" "$TS_TXT" u
		else
			hl_m tasks "" "$TS_N" "$TS_N of ${#TF_L[@]}" "${TS_TXT:-no job failed}" "$TS_FL"
		fi
		return
	fi
	((${#HL_TASKS[@]})) && hl_m tasks "" "${HL_TASKS[0]}" "${HL_TASKS[1]}" "${HL_TASKS[2]}$TF_MISS" "${HL_TASKS[3]}"
}

hl_p_certs() {
	local -a names=() na=()
	local line i k d f fl why
	if hl_out certs_names; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line ]] && names+=("$line")
		done <"$HO"
	fi
	if ((${#names[@]} == 0)); then
		if [[ -n $HL_CERT_NOTE ]]; then
			hl_m certs "" "" "" "$HL_CERT_NOTE" u
		else
			hl_m certs "" "" "none" "no certbot or acme.sh certificate found" n
		fi
		return
	fi
	if hl_out certs_text; then
		while IFS= read -r line; do
			[[ $line == *"Not After"* ]] && na+=("${line#*: }")
		done <"$HO"
	fi
	if ((${#na[@]} != ${#names[@]})) && [[ -z $HL_FX ]]; then
		# One file openssl could not read hides the rest: ask per file (rare).
		na=()
		for f in "${CRT_F[@]}"; do
			line=$(openssl x509 -noout -enddate -in "$f" 2>/dev/null)
			na+=("${line#notAfter=}")
		done
	fi
	hl_tool ssl
	for ((i = 0; i < ${#names[@]}; i++)); do
		d=${na[$i]:-}
		d=${d%$'\r'}
		fl="" why=$TF_MISS
		for ((k = 0; k < ${#TF_L[@]}; k++)); do # acme.sh keeps ECC ones in NAME_ecc
			[[ ${TF_N[$k]} == "${names[$i]%_ecc}" && ${TF_L[$k]} == [wc] && $fl != c ]] || continue
			fl=${TF_L[$k]} why="; ${TF_T[$k]}"
		done
		if hl_certdays "$d"; then
			if ((CD < 0)); then
				hl_m certs "${names[$i]}" "$CD" "expired" "expired on $CI ($((-CD)) days ago)" "$fl"
			else
				hl_m certs "${names[$i]}" "$CD" "${CD}d" "expires on $CI$why" "$fl"
			fi
		else
			hl_m certs "${names[$i]}" "" "" "openssl could not read this certificate" u
		fi
	done
}

hl_p_ports() { # risky public listeners; also where sshd listens (HL_SSH_EXPO)
	local tag proto fam addr port pid name user svc n=0 names="" seen=" " floor="" skip=""
	HL_SSH_EXPO=""
	if [[ -z ${_PT_LIB_LOADED:-} ]]; then
		hl_want ports && hl_m ports "" "" "" "needs lib/ports.sh from the toolbox" u
		return
	fi
	if ! hl_out ports || [[ ${HRC:-0} != 0 ]]; then
		hl_want ports && hl_m ports "" "" "" "could not read the socket table" u
		return
	fi
	while IFS='|' read -r tag proto fam addr port pid name user svc; do
		[[ $tag == L && $proto == tcp ]] || continue
		pt_scope "$addr"
		if [[ $name == sshd* || $port == 22 ]]; then
			[[ $HL_SSH_EXPO == *"$PT_SC"* ]] || HL_SSH_EXPO+="${HL_SSH_EXPO:+, }port $port on $PT_SC"
		fi
		[[ $PT_SC == loopback ]] && continue
		pt_risk "$port"
		((PT_RK)) || continue
		[[ $seen == *" $port "* ]] && continue
		seen+="$port "
		pt_wellknown "$port"
		# Windows always listens on its own RPC / SMB ports; its firewall is what
		# guards them, so they are named but not counted.
		if [[ $HL_OS == windows ]] && [[ $port == 135 || $port == 139 || $port == 445 ]]; then
			skip+="${skip:+ }$port"
			continue
		fi
		n=$((n + 1))
		((PT_RK == 2)) && floor=c
		names+="${names:+, }$port ${PT_WK:-?}${name:+ ($name)}"
	done <"$HO"
	[[ -n $skip ]] && names+="${names:+; }built-in Windows ports not counted: $skip"
	hl_want ports && hl_m ports "" "$n" "$n" "${names:-no usually-local service listens on a public interface}" "$floor"
}

SD_ROOT="" SD_PASS="" SD_AKF="" SD_AKC="" SD_MAK=0 SD_INM=0 SD_MC="" SD_MWEAK="" SD_MWN=0
SD_AROOT="" SD_APASS="" SD_AAKF="" SD_AAKC=""
hl_sshd_file() { # file depth : first value wins -> SD_ROOT, SD_PASS, SD_AKF, SD_AKC; SD_MAK = a Match block sets the keys file
	local line k v all f dir=${1%/*} nc=0
	[[ -r $1 ]] || return 1
	(($2)) || {
		SD_INM=0 SD_MC="" SD_MWEAK="" SD_MWN=0 SD_MAK=0
		SD_AROOT="" SD_APASS="" SD_AAKF="" SD_AAKC=""
	}
	shopt -q nocasematch && nc=1
	shopt -s nocasematch
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		hl_trim line "$line"
		[[ -z $line || $line == \#* ]] && continue
		k=${line%%[[:space:]=]*}
		v=${line#"$k"}
		v=${v#[[:space:]=]}
		hl_trim v "$v"
		all=${v//\"/}
		v=${v%%[[:space:]]*}
		v=${v//\"/}
		if [[ $k == match ]]; then
			# "Match all" applies to everyone and overrides the global values;
			# any other block applies to some connections only.
			hl_trim SD_MC "$all"
			if [[ $SD_MC == all ]]; then SD_INM=1; else SD_INM=2; fi
			continue
		fi
		if ((SD_INM == 1)); then
			case $k in
			permitrootlogin) [[ -z $SD_AROOT ]] && SD_AROOT=$v ;;
			passwordauthentication) [[ -z $SD_APASS ]] && SD_APASS=$v ;;
			authorizedkeysfile) [[ -z $SD_AAKF ]] && SD_AAKF=$all ;;
			authorizedkeyscommand) [[ -z $SD_AAKC ]] && SD_AAKC=$v ;;
			esac
		elif ((SD_INM == 2)); then
			case $k in
			authorizedkeysfile | authorizedkeyscommand) SD_MAK=1 ;;
			permitrootlogin | passwordauthentication)
				if [[ $v == yes ]]; then
					SD_MWN=$((SD_MWN + 1))
					SD_MWEAK+="${SD_MWEAK:+, }Match $SD_MC: $k yes"
				fi
				;;
			esac
		fi
		[[ $k != include ]] && ((SD_INM)) && continue
		case $k in
		include)
			(($2 < 3)) || continue
			if [[ -n $HL_FX ]]; then
				for f in "$HL_FX"/sshd_config.d/*.conf; do hl_sshd_file "$f" $(($2 + 1)); done
			else
				[[ $v == /* ]] || v="$dir/$v"
				# shellcheck disable=SC2086
				for f in $v; do hl_sshd_file "$f" $(($2 + 1)); done
			fi
			shopt -s nocasematch
			;;
		permitrootlogin) [[ -z $SD_ROOT ]] && SD_ROOT=$v ;;
		passwordauthentication) [[ -z $SD_PASS ]] && SD_PASS=$v ;;
		authorizedkeysfile) [[ -z $SD_AKF ]] && SD_AKF=$all ;;
		authorizedkeyscommand) [[ -z $SD_AKC ]] && SD_AKC=$v ;;
		esac
	done <"$1"
	((nc)) || shopt -u nocasematch
	if (($2 == 0)); then
		[[ -n $SD_AROOT ]] && SD_ROOT=$SD_AROOT
		[[ -n $SD_APASS ]] && SD_PASS=$SD_APASS
		[[ -n $SD_AAKF ]] && SD_AKF=$SD_AAKF
		[[ -n $SD_AAKC ]] && SD_AKC=$SD_AAKC
	fi
	return 0
}

hl_p_sshd() {
	local weak=0 note
	SD_ROOT="" SD_PASS=""
	if [[ $HL_OS == windows ]]; then
		hl_path sshd_config "${PROGRAMDATA:-C:/ProgramData}/ssh/sshd_config"
	else
		hl_path sshd_config /etc/ssh/sshd_config
	fi
	if [[ ! -e $HP ]]; then
		hl_m sshd "" "" "none" "no sshd_config: no SSH server is installed" n
		return
	fi
	hl_sshd_file "$HP" 0 || {
		hl_m sshd "" "" "" "sshd_config is not readable (root only)" u
		return
	}
	SD_ROOT=${SD_ROOT:-prohibit-password}
	SD_PASS=${SD_PASS:-yes}
	[[ $SD_ROOT == yes ]] && weak=$((weak + 1))
	[[ $SD_PASS == yes ]] && weak=$((weak + 1))
	weak=$((weak + SD_MWN))
	note="PermitRootLogin $SD_ROOT, PasswordAuthentication $SD_PASS"
	[[ -n $SD_MWEAK ]] && note+="; $SD_MWEAK"
	[[ -n $HL_SSH_EXPO ]] && note+="; listening: $HL_SSH_EXPO"
	if ((weak)); then
		hl_m sshd "" "$weak" "$weak weak" "$note"
	else
		hl_m sshd "" 0 "ok" "$note"
	fi
}

hl_p_authkeys() {
	local tag u t b n=0 weak=0 unk=0 blind=0 floor="" names="" why="" miss="" cant=""
	hl_out authkeys && [[ ${HRC:-0} == 0 ]] || why="the authorized_keys files could not be read"
	while IFS='|' read -r tag u t b; do
		case $tag in
		E) why=$u ;;
		C) cant+="${cant:+, }$u" ;;
		X)
			blind=$((blind + 1))
			((blind <= 3)) && miss+="${miss:+, }$u"
			;;
		K)
			n=$((n + 1))
			if [[ $t == ssh-rsa && ! $b =~ ^[0-9]+$ ]]; then
				unk=$((unk + 1))
				continue
			fi
			sk_kweak "$t" "$b"
			case $? in
			0) floor=c ;;
			2) continue ;;
			esac
			weak=$((weak + 1))
			sk_kshort "$t" "$b"
			((weak <= 6)) && names+="${names:+, }$u ($KS)"
			;;
		esac
	done <"$HO"
	((weak > 6)) && names+=", +$((weak - 6)) more"
	((blind > 3)) && miss+=", +$((blind - 3)) more"
	((blind)) && miss="not readable by this account: $miss"
	[[ -n $cant ]] && miss+="${miss:+; }not checked: $cant"
	((unk)) && miss+="${miss:+; }RSA keys whose size ssh-keygen could not tell: $unk"
	if [[ -n $why ]]; then
		hl_m authkeys "" "" "" "$why" u
	elif ((weak)); then
		hl_m authkeys "" "$weak" "$weak weak" "$names${miss:+; $miss}" "$floor"
	elif [[ -n $miss ]]; then
		hl_m authkeys "" "" "" "$miss" u
	elif ((n == 0)); then
		hl_m authkeys "" 0 "ok" "no authorized_keys entries"
	else
		hl_m authkeys "" 0 "ok" "none of them is weak (keys: $n)"
	fi
}

# --- sudoers (sudoers(5)): what needs no password, what grants everything ---
SU_N=0 SU_NAMES="" SU_OK="" SU_BLIND="" SU_EXT="" SU_RA=" " SU_CA=" " SU_UA=$'\n' SU_HA=$'\n' SU_SHORT="" SU_FQDN=""
SU_RE_RUN='^\(([^)]*)\)[[:space:]]*'
SU_RE_OPT='^(CWD|CHROOT|TIMEOUT|NOTBEFORE|NOTAFTER|ROLE|TYPE|APPARMOR_PROFILE|PRIVS|LIMITPRIVS)[[:space:]]*=[[:space:]]*("[^"]*"|[^[:space:],]+)[[:space:]]*'
SU_RE_TAG='^(NOPASSWD|PASSWD|NOEXEC|EXEC|SETENV|NOSETENV|LOG_INPUT|NOLOG_INPUT|LOG_OUTPUT|NOLOG_OUTPUT|MAIL|NOMAIL|INTERCEPT|NOINTERCEPT|FOLLOW|NOFOLLOW)[[:space:]]*:[[:space:]]*'
SU_RE_DIG='^sha(224|256|384|512)[[:space:]]*:[[:space:]]*[^[:space:],]+[[:space:]]*'
SU_RE_NA='(^|[[:space:],])((![[:space:]]*)+)authenticate([[:space:],]|$)'
SU_RE_EX='(^|[[:space:],])exempt_group[[:space:]]*[+]?='

hl_sudoers_hit() { # who what : one rule worth a look
	SU_N=$((SU_N + 1))
	((SU_N <= 6)) && SU_NAMES+="${SU_NAMES:+, }$1 ($2)"
	return 0
}

hl_su_strip() { # line -> SUC without its comment: a '#' not followed by a digit, outside quotes
	local l=$1 i n c q=0
	SUC=$l
	[[ $l == *\#* ]] || return 0
	n=${#l}
	for ((i = 0; i < n; i++)); do
		c=${l:i:1}
		case $c in
		\\) i=$((i + 1)) ;;
		\") q=$((1 - q)) ;;
		\#)
			((q)) && continue
			[[ ${l:i+1:1} == [0-9] ]] && continue
			SUC=${l:0:i}
			return 0
			;;
		esac
	done
}

hl_su_cut() { # text -> SUW (up to an unescaped , or : outside quotes), SUS (that separator), SUR (the rest)
	local s=$1 i n c q=0
	n=${#s}
	for ((i = 0; i < n; i++)); do
		c=${s:i:1}
		case $c in
		\\) i=$((i + 1)) ;;
		\") q=$((1 - q)) ;;
		, | :)
			((q)) && continue
			SUW=${s:0:i} SUS=$c SUR=${s:i+1}
			return 0
			;;
		esac
	done
	SUW=$s SUS="" SUR=""
}

hl_su_amem() { # alias map, name -> AM (its members); 1 when it is not an alias there
	local m=$1 x
	x=${m#*$'\n'"$2"=}
	[[ $x != "$m" ]] || return 1
	AM=${x%%$'\n'*}
}

hl_su_users() { # user list, depth -> SU_OTHER=1 when it names anyone but root and the admin groups, SU_ADM=1 for an admin group
	local x
	local -a xs=()
	IFS=, read -r -a xs <<<"$1"
	for x in ${xs[@]+"${xs[@]}"}; do
		hl_trim x "$x"
		x=${x//\"/}
		[[ $x == '!'* ]] && continue # an exception grants nothing
		case $x in
		root | '#0') ;;
		%sudo | %wheel | %admin) SU_ADM=1 ;;
		*)
			if (($2 < 8)) && hl_su_amem "$SU_UA" "$x"; then
				hl_su_users "$AM" $(($2 + 1))
			else
				SU_OTHER=1
			fi
			;;
		esac
	done
}

hl_su_esc() { # command, its arguments, NOEXEC(0/1) : 0 when it gives a root shell anyway; SUV = its name
	# Only with free arguments: an exact argument list (or "") pins what runs.
	local b=${1##*/} a=$2
	[[ -z $a || $a == *'*'* ]] || return 1
	case $b in
	# A shell, or a program that runs another one.
	sh | bash | dash | zsh | ksh | ksh93 | mksh | csh | tcsh | fish | ash | busybox | su | sudo | doas | env | xargs | \
		nohup | nice | timeout | stdbuf | setsid | chroot | unshare | nsenter | script | expect | gdb | strace | \
		python* | perl* | ruby* | node | nodejs | php* | lua* | tclsh* | wish* | irb) ;;
	# A program that can rewrite any file, /etc/sudoers included.
	cp | mv | tee | dd | install | chmod | chown | chgrp | ln | rsync | tar | unzip | crontab | systemctl | visudo) ;;
	# Editors, pagers and tools with a shell escape: NOEXEC stops those.
	vi | vim* | nvim | view | ex | ed | emacs* | nano | pico | less | more | man | find | awk | gawk | mawk | nawk | git | ftp | sftp | ssh | scp | zip | make | mail)
		(($3)) && return 1
		;;
	*) return 1 ;;
	esac
	SUV=$b
}

hl_su_cmdall() { # command list, depth : 0 when it allows every command (ALL, or an alias that does)
	local x n
	local -a xs=()
	IFS=, read -r -a xs <<<"$1"
	for x in ${xs[@]+"${xs[@]}"}; do
		hl_trim x "$x"
		n=0
		while [[ $x == '!'* ]]; do
			x=${x#!}
			hl_trim x "$x"
			n=$((n + 1))
		done
		((n % 2)) && continue
		[[ $x =~ $SU_RE_DIG ]] && x=${x:${#BASH_REMATCH[0]}}
		n=${x#"${x%%[[:space:]]*}"}
		hl_trim n "$n"
		x=${x%%[[:space:]]*}
		[[ $x == ALL || $SU_CA == *" $x "* ]] && return 0
		hl_su_esc "$x" "$n" 0 && return 0
	done
	return 1
}

hl_su_host() { # host list, depth : 0 when the rule can apply to this machine (the last match wins, as in sudo)
	local x neg m r=1 nc=0
	local -a xs=()
	IFS=, read -r -a xs <<<"$1"
	shopt -q nocasematch && nc=1
	shopt -s nocasematch
	for x in ${xs[@]+"${xs[@]}"}; do
		hl_trim x "$x"
		neg=0
		while [[ $x == '!'* ]]; do
			x=${x#!}
			hl_trim x "$x"
			neg=$((1 - neg))
		done
		m=1 # 0 it matches, 1 it does not, 2 cannot tell (then it counts unless negated)
		if [[ $x == ALL ]]; then
			m=0
		elif (($2 < 8)) && hl_su_amem "$SU_HA" "$x"; then
			if hl_su_host "$AM" $(($2 + 1)); then m=0; fi
		elif [[ -z $SU_SHORT || $x == +* || $x == *:* || $x =~ ^[0-9]+(\.[0-9]+){3}(/[0-9.]+)?$ ]]; then
			m=2 # no host name, a netgroup or an address
		elif [[ $x == *.* ]]; then
			# shellcheck disable=SC2053
			if [[ -n $SU_FQDN ]]; then
				[[ $SU_FQDN == $x ]] && m=0
			elif [[ $SU_SHORT == ${x%%.*} ]]; then
				m=2
			fi
		else
			# shellcheck disable=SC2053
			[[ $SU_SHORT == $x ]] && m=0
		fi
		if ((m == 0)); then
			r=$neg
		elif ((m == 2 && ! neg)); then
			r=0
		fi
	done
	((nc)) || shopt -u nocasematch
	return $r
}

hl_su_root() { # runas text, without its parentheses : 0 when it can run commands as root
	local u=${1%%:*} x
	[[ -z $u && $1 == *:* ]] && return 1 # (:group) runs as the invoking user
	[[ -z ${u//[[:space:]]/} ]] && return 0
	local -a xs=()
	IFS=, read -r -a xs <<<"$u"
	for x in ${xs[@]+"${xs[@]}"}; do
		hl_trim x "$x"
		x=${x//\"/}
		[[ $x == ALL || $x == root || $x == '#0' || $SU_RA == *" $x "* ]] && return 0
	done
	return 1
}

hl_sudoers_rule() { # one rule: "users hosts = spec [, spec]… [: hosts = spec…]"
	local t=${1//$'\t'/ } who x c a rest rr=1 np=0 ne=0 hm=1 full anynp=0 anyfull=0 fullnp=0 via=""
	while [[ $t == *" ,"* || $t == *", "* ]]; do
		t=${t// ,/,}
		t=${t//, /,}
	done
	who=${t%%[[:space:]]*}
	rest=${t#"$who"}
	who=${who//\"/}
	SU_OTHER=0 SU_ADM=0
	hl_su_users "$who" 0
	((SU_OTHER || SU_ADM)) || return 0 # root may do everything anyway
	[[ $rest == *=* ]] || return 0
	hl_su_host "${rest%%=*}" 0 || hm=0
	rest=${rest#*=}
	while :; do
		hl_trim rest "$rest"
		if [[ $rest =~ $SU_RE_RUN ]]; then
			if hl_su_root "${BASH_REMATCH[1]}"; then rr=1; else rr=0; fi
			rest=${rest:${#BASH_REMATCH[0]}}
		fi
		while [[ $rest =~ $SU_RE_OPT ]]; do rest=${rest:${#BASH_REMATCH[0]}}; done
		while [[ $rest =~ $SU_RE_TAG ]]; do
			case ${BASH_REMATCH[1]} in NOPASSWD) np=1 ;; PASSWD) np=0 ;; NOEXEC) ne=1 ;; EXEC) ne=0 ;; esac
			rest=${rest:${#BASH_REMATCH[0]}}
		done
		[[ $rest =~ $SU_RE_DIG ]] && rest=${rest:${#BASH_REMATCH[0]}}
		hl_su_cut "$rest"
		hl_trim c "$SUW"
		x=0
		while [[ $c == '!'* ]]; do
			c=${c#!}
			hl_trim c "$c"
			x=$((x + 1))
		done
		a=${c#"${c%%[[:space:]]*}"}
		hl_trim a "$a"
		c=${c%%[[:space:]]*}
		full=0
		if ((x % 2 == 0 && rr && hm)); then
			if [[ $c == ALL || $SU_CA == *" $c "* ]]; then
				full=1
			elif hl_su_esc "$c" "$a" "$ne"; then
				full=1
				[[ -n $via ]] || via=$SUV
			fi
		fi
		if ((np && hm)); then
			anynp=1
			((full)) && fullnp=1
		fi
		((full)) && anyfull=1
		case $SUS in
		,) rest=$SUR ;;
		:)
			# The next host spec: its runas and tags start over.
			rest=$SUR
			[[ $rest == *=* ]] || break
			hm=1
			hl_su_host "${rest%%=*}" 0 || hm=0
			rest=${rest#*=}
			rr=1 np=0 ne=0
			;;
		*) break ;;
		esac
	done
	via=${via:+ via $via}
	if ((fullnp)); then
		hl_sudoers_hit "$who" "everything$via, no password"
	elif ((anynp)); then
		hl_sudoers_hit "$who" "no password"
	elif ((anyfull)); then
		if ((! SU_OTHER)); then SU_OK+="${SU_OK:+, }$who"; else hl_sudoers_hit "$who" "full sudo$via"; fi
	fi
	return 0
}

hl_sudoers_line() { # one logical line, comments gone
	local t=$1 x n m kw spec
	case $t in
	Defaults*)
		if [[ $t == Defaults@* ]]; then
			x=${t#Defaults@}
			hl_su_host "${x%%[[:space:]]*}" 0 || return 0
		fi
		if [[ $t =~ $SU_RE_NA ]]; then
			x=${BASH_REMATCH[2]//[[:space:]]/}
			((${#x} % 2)) && hl_sudoers_hit "${t%%[[:space:]]*}" "!authenticate"
		fi
		[[ $t =~ $SU_RE_EX ]] && hl_sudoers_hit "${t%%[[:space:]]*}" "exempt_group"
		;;
	User_Alias[[:space:]]* | Runas_Alias[[:space:]]* | Host_Alias[[:space:]]* | Cmnd_Alias[[:space:]]* | Cmd_Alias[[:space:]]*)
		# Remember what each alias means for the rules that follow it.
		kw=${t%%[[:space:]]*}
		t=${t#"$kw"}
		while [[ -n $t ]]; do
			hl_su_cut "$t"
			spec=$SUW
			t=$SUR
			while [[ $SUS == , ]]; do # a member list goes on until the next ':'
				hl_su_cut "$t"
				spec+=",$SUW"
				t=$SUR
			done
			[[ $spec == *=* ]] || continue
			hl_trim n "${spec%%=*}"
			m=${spec#*=}
			case $kw in
			Runas_Alias) hl_su_root "$m" && SU_RA+="$n " ;;
			User_Alias) SU_UA+="$n=$m"$'\n' ;;
			Host_Alias) SU_HA+="$n=$m"$'\n' ;;
			*) hl_su_cmdall "$m" 0 && SU_CA+="$n " ;;
			esac
		done
		;;
	*) hl_sudoers_rule "$t" ;;
	esac
	return 0
}

hl_sudoers_inc() { # "include[dir] path…", the including file, depth
	local kw=${1%%[[:space:]\"]*} p f
	p=${1#"$kw"}
	hl_su_strip "$p"
	hl_trim p "$SUC"
	if [[ $p == \"* ]]; then
		p=${p#\"}
		p=${p%%\"*}
	else
		p=${p//\\ /$'\001'}
		p=${p%%[[:space:]]*}
		p=${p//$'\001'/ }
	fi
	p=${p//%%/$'\002'}
	p=${p//\%h/${HOSTNAME%%.*}}
	p=${p//$'\002'/%}
	[[ $p == /* ]] || p="${2%/*}/$p"
	[[ -n $HL_FX ]] && p="$HL_FX/${p##*/}"
	if [[ $kw != includedir ]]; then
		hl_sudoers_file "$p" $(($3 + 1))
	elif [[ -d $p ]]; then # a missing folder is skipped by sudo too
		if [[ -r $p && -x $p ]]; then
			for f in "$p"/*; do
				# sudo skips names with a dot or ending in ~ (sudoers(5)).
				case ${f##*/} in *.* | *~) continue ;; esac
				[[ -f $f ]] && hl_sudoers_file "$f" $(($3 + 1))
			done
		else
			SU_BLIND+="${SU_BLIND:+, }$p"
		fi
	fi
}

hl_sudoers_file() { # file depth : every rule of it and of its includes
	local raw line text=""
	if (($2 > 32)) || [[ ! -f $1 || ! -r $1 ]]; then
		SU_BLIND+="${SU_BLIND:+, }$1"
		return 0
	fi
	while IFS= read -r raw || [[ -n $raw ]]; do
		raw=${raw%$'\r'}
		if [[ -z $text ]]; then
			# "#include" counts only at the start of a line; "@include" may be indented.
			case $raw in
			'#include'[[:space:]]* | '#include"'* | '#includedir'[[:space:]]* | '#includedir"'*)
				hl_sudoers_inc "${raw#\#}" "$1" "$2"
				continue
				;;
			esac
			line=${raw#"${raw%%[![:space:]]*}"}
			case $line in
			'@include'[[:space:]]* | '@include"'* | '@includedir'[[:space:]]* | '@includedir"'*)
				hl_sudoers_inc "${line#@}" "$1" "$2"
				continue
				;;
			esac
		fi
		# The comment goes first: a backslash inside it continues nothing.
		hl_su_strip "$raw"
		text+=$SUC
		if [[ $text == *\\ ]]; then
			text="${text%\\} "
			continue
		fi
		hl_trim text "$text"
		[[ -n $text ]] && hl_sudoers_line "$text"
		text=""
	done <"$1"
}

hl_p_sudoers() {
	local line
	SU_N=0 SU_NAMES="" SU_OK="" SU_BLIND="" SU_EXT="" SU_RA=" " SU_CA=" " SU_UA=$'\n' SU_HA=$'\n'
	SU_SHORT=${HOSTNAME%%.*} SU_FQDN=""
	[[ ${HOSTNAME:-} == *.* ]] && SU_FQDN=$HOSTNAME
	# Rules from a directory service cannot be read here: say so.
	hl_path nsswitch /etc/nsswitch.conf
	if [[ -r $HP ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			case $line in sudoers:*ldap* | sudoers:*sss*) SU_EXT="sudo rules from LDAP / sssd (nsswitch.conf)" ;; esac
		done <"$HP"
	fi
	hl_path sudoers /etc/sudoers
	# openSUSE keeps the vendor file in /usr/etc when /etc has none.
	[[ -e $HP || -n $HL_FX || ! -e /usr/etc/sudoers ]] || HP=/usr/etc/sudoers
	if [[ ! -e $HP ]]; then
		hl_m sudoers "" "" "none" "no /etc/sudoers: sudo is not installed" n
		return
	fi
	hl_sudoers_file "$HP" 0
	((SU_N > 6)) && SU_NAMES+=", +$((SU_N - 6)) more"
	local miss=${SU_BLIND:+not readable: $SU_BLIND}
	[[ -n $SU_EXT ]] && miss+="${miss:+; }not checked: $SU_EXT"
	if ((SU_N)); then
		hl_m sudoers "" "$SU_N" "$SU_N" "$SU_NAMES${miss:+; $miss}"
	elif [[ -n $miss ]]; then
		hl_m sudoers "" "" "" "$miss" u
	else
		hl_m sudoers "" 0 "ok" "every rule asks for a password${SU_OK:+; full sudo: $SU_OK}"
	fi
}

hl_p_sshperms() {
	local tag kind mode uid nm n=0 seen=0 names="" miss="" bad
	if ! hl_out sshperms || [[ ${HRC:-0} != 0 ]]; then
		hl_m sshperms "" "" "" "the modes in ~/.ssh could not be read" u
		return
	fi
	while IFS='|' read -r tag kind mode uid nm; do
		if [[ $tag == X ]]; then
			miss+="${miss:+, }$kind"
			continue
		fi
		[[ $tag == F ]] || continue
		seen=1 bad=""
		if [[ $kind == file ]]; then
			[[ ${mode:5:1} == w || ${mode:8:1} == w ]] && bad=${mode:0:10}
		else
			[[ ${mode:4:6} == ------ ]] || bad=${mode:0:10}
		fi
		# ssh accepts files of its user or of root; anyone else could change them.
		[[ $uid =~ ^[0-9]+$ ]] && ((uid != HL_EUID && uid != 0)) && bad+="${bad:+, }owner uid $uid"
		[[ -n $bad ]] || continue
		n=$((n + 1))
		((n <= 6)) && names+="${names:+, }$nm ($bad)"
	done <"$HO"
	((n > 6)) && names+=", +$((n - 6)) more"
	if ((n)); then
		hl_m sshperms "" "$n" "$n loose" "$names${miss:+; not readable: $miss}"
	elif [[ -n $miss ]]; then
		hl_m sshperms "" "" "" "not readable by this account: $miss" u
	elif ((seen)); then
		hl_m sshperms "" 0 "ok" "~/.ssh and its private keys are yours alone"
	else
		hl_m sshperms "" "" "none" "there is no ~/.ssh folder" n
	fi
}

hl_p_docker() {
	local name state status n=0 total=0 names="" floor="" code
	if ! hl_have docker docker_ps; then
		hl_m docker "" "" "none" "docker is not installed" n
		return
	fi
	if hl_tool docker; then
		hl_tool_sum
		if [[ ${#TF_L[@]} == 1 && ${TF_N[0]} == - ]]; then # the engine itself
			hl_m docker "" 1 "down" "$TS_TXT" "$TS_FL"
		else
			hl_m docker "" "$TS_N" "$TS_N of ${#TF_L[@]}" "${TS_TXT:-${#TF_L[@]} containers, none restarting, unhealthy or exited with an error}" "$TS_FL"
		fi
		return
	fi
	if ! hl_out docker_ps || [[ ${HRC:-0} != 0 ]]; then
		hl_m docker "" "" "down" "docker is installed but the engine does not answer$TF_MISS" u
		return
	fi
	while IFS='|' read -r name state status; do
		status=${status%$'\r'}
		[[ -n $name ]] || continue
		total=$((total + 1))
		if [[ $state == restarting ]]; then
			n=$((n + 1)) floor=w
			names+="${names:+, }$name restarting"
		elif [[ $status == *"(unhealthy)"* ]]; then
			n=$((n + 1))
			names+="${names:+, }$name unhealthy"
		elif [[ $state == exited && $status =~ ^Exited\ \(([0-9]+)\) ]]; then
			code=${BASH_REMATCH[1]}
			case $code in 0 | 130 | 137 | 143) continue ;; esac
			n=$((n + 1))
			names+="${names:+, }$name exited $code"
		fi
	done <"$HO"
	hl_m docker "" "$n" "$n of $total" "${names:-$total containers, none restarting, unhealthy or exited with an error}$TF_MISS" "$floor"
}

hl_p_backup() { # the backup tool's findings + state/*.last: rc|epoch|when|secs|kb|path|msg
	local d=$HL_BACKUP_STATE f id rc ep when secs kb path msg h n=0 w floor i
	[[ -n $HL_FX ]] && d="$HL_FX/backup"
	if hl_tool backup; then
		for ((i = 0; i < ${#TF_L[@]}; i++)); do
			id=${TF_N[$i]} floor=${TF_L[$i]} ep="" when="" h=0
			[[ $id == - ]] && hl_m backup "" "" "" "${TF_T[$i]}" u && continue
			case $floor in o) w=ok floor="" ;; w) w=warning ;; c) w=critical ;; *) w=unknown ;; esac
			[[ -r $d/$id.last ]] && IFS='|' read -r rc ep when secs kb path msg <"$d/$id.last"
			if [[ $ep =~ ^[0-9]+$ ]]; then
				h=$(((HL_NOW - ep) / 3600))
				hl_ago $((HL_NOW - ep))
				w+=" $HA ago"
			fi
			hl_m backup "$id" "$h" "$w" "${TF_T[$i]}${when:+; last run $when}" "$floor"
		done
		((${#TF_L[@]})) || hl_m backup "" "" "none" "no backup job" n
		return
	fi
	if [[ ! -d $d ]]; then
		hl_m backup "" "" "none" "the backup tool has not run here" n
		return
	fi
	for f in "$d"/*.last; do
		[[ -r $f ]] || continue
		IFS='|' read -r rc ep when secs kb path msg <"$f"
		[[ $ep =~ ^[0-9]+$ ]] || continue
		id=${f##*/}
		id=${id%.last}
		h=$(((HL_NOW - ep) / 3600))
		hl_ago $((HL_NOW - ep))
		case $rc in
		0)
			w=ok floor=""
			[[ -n $TF_MISS ]] && floor=u # its schedule is not known here
			;;
		10) w=warnings floor=w ;;
		*) w=failed floor=c ;;
		esac
		hl_m backup "$id" "$h" "$w $HA ago" "last run $when: ${msg:-$w}$TF_MISS" "$floor"
		n=$((n + 1))
	done
	((n)) || hl_m backup "" "" "none" "no backup job has run yet" n
}

hl_p_drift() { # what `toolbox report --diff` found
	local k a b c n=0 end=0 txt="" miss=""
	hl_drift_ok || {
		hl_m drift "" "" "no baseline" "toolbox report --accept keeps the state of now as the baseline" n
		return
	}
	if hl_out drift; then
		while IFS='|' read -r k a b c; do
			case ${k%$'\r'} in
			C)
				n=$((n + 1))
				((n > 6)) || txt+="${txt:+, }$b: $c $a"
				;;
			N) miss+="${miss:+, }$a ($b)" ;;
			Z) end=1 ;;
			esac
		done <"$HO"
	fi
	if ((!end)); then
		hl_m drift "" "" "" "toolbox report --diff gave no answer (run it to see why)" u
		return
	fi
	((n > 6)) && txt+=", +$((n - 6)) more"
	miss=${miss:+could not be read now: $miss}
	if ((n)); then
		hl_m drift "" "$n" "$n changed" "$txt${miss:+; $miss}"
	elif [[ -n $miss ]]; then
		hl_m drift "" 0 "not complete" "$miss" u
	else hl_m drift "" 0 "no change" "as in the report you accepted"; fi
}

hl_near() { # host : 0 when reaching it does not need the way out (this machine, private addresses, local names)
	case $1 in
	localhost | 127.* | 10.* | 192.168.* | 169.254.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) return 0 ;;
	*.local | *.lan | *.internal | *.home.arpa) return 0 ;;
	*.* | *:*) return 1 ;;
	esac
	return 0 # a name without a dot
}

HL_DOWN=0
hl_net_down() { # -> HL_DOWN=1 when nothing outside answers: the outbound probe failed, and every custom check that goes out
	local i n out h
	HL_DOWN=0
	hl_want outbound && hl_out outbound && read -r out _ <"$HO" || return 0
	[[ $out == closed || $out == timeout ]] || return 0
	if [[ $HL_TRUST == ok ]] && hl_want custom; then
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			n=${U_NAME[i]} h=${U_TGT[i]#*://}
			h=${h%%[/?#]*}
			h=${h##*@}
			h=${h%%:*}
			((U_ON[i])) && ! hl_near "$h" && hl_out "cu.$n" || continue
			out=$(<"$HO")
			case ${U_KIND[i]} in # any answer at all, the wrong one too
			http) [[ $out == [1-5][0-9][0-9]* ]] && return 0 ;;
			tcp) [[ $out == open* ]] && return 0 ;;
			tls) [[ $out == *notAfter=* ]] && return 0 ;;
			esac
		done
	fi
	HL_DOWN=1
}

hl_p_net() {
	local txt st ms
	if hl_want dns; then
		txt=""
		if hl_out dns; then txt=$(<"$HO"); fi
		if [[ -n $txt && ${HRC:-0} == 0 && $txt != *"can't find"* && $txt != *NXDOMAIN* ]] && [[ $txt != *Server:* || $txt == *Name:* ]] && [[ $txt == *[0-9a-f][.:][0-9a-f]* ]]; then
			hl_m dns "" 0 "resolves" "$HL_DNS_NAME resolves"
		elif ((HL_DOWN)); then
			hl_m dns "" "" "skipped" "the network is down (see Outbound reachability): $HL_DNS_NAME does not resolve" u
		else
			hl_m dns "" 1 "fails" "$HL_DNS_NAME does not resolve"
		fi
	fi
	if hl_want outbound; then
		st="" ms=""
		hl_out outbound && read -r st ms <"$HO"
		case $st in
		open) hl_m outbound "" 0 "open${ms:+ ${ms}ms}" "a TCP connection to $HL_OUT opens${ms:+ in $ms ms}" ;;
		closed | timeout) hl_m outbound "" 1 "$st" "no TCP connection to $HL_OUT ($st)" ;;
		*) hl_m outbound "" "" "" "the probe gave no answer" u ;;
		esac
	fi
}

hl_p_custom() {
	local i n kind exp sev out rc ok why floor code secs st ms body d
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_ON[i])) || continue
		n=${U_NAME[$i]} kind=${U_KIND[$i]} exp=${U_EXP[$i]} sev=${U_SEV[$i]}
		[[ $kind == notify ]] && continue
		[[ -z $HL_ONLYC || $HL_ONLYC == *" $n "* ]] || continue
		if [[ $HL_TRUST != ok ]]; then
			hl_m custom "$n" "" "not run" "custom.conf is not confirmed: press T on sheet 03 (or run --trust)" u
			continue
		fi
		if [[ $kind != cmd ]] && ((! HL_NET)); then
			hl_m custom "$n" "" "net off" "network checks are off (N turns them on)" n
			continue
		fi
		if ! hl_out "cu.$n"; then
			case $kind in
			http) why="curl is not installed" ;;
			tls) why="openssl is not installed" ;;
			*) why="the check gave no result" ;;
			esac
			hl_m custom "$n" "" "" "$why" u
			continue
		fi
		rc=${HRC:-0}
		out=$(<"$HO")
		out=${out//$'\r'/}
		ok=0 why=""
		case $kind in
		cmd)
			if [[ $rc == 124 ]]; then
				why="timed out after ${U_TMO[$i]} s"
			else
				case $exp in
				exit=*)
					[[ $rc == "${exp#exit=}" ]] && ok=1
					why="exit $rc (expected ${exp#exit=})"
					;;
				out=*)
					[[ $out == *"${exp#out=}"* ]] && ok=1
					why="output ${out:+\"${out%%$'\n'*}\" }does not contain \"${exp#out=}\""
					((ok)) && why="output contains \"${exp#out=}\""
					;;
				re=*)
					[[ $out =~ ${exp#re=} ]] && ok=1
					why="output does not match ${exp#re=}"
					((ok)) && why="output matches ${exp#re=}"
					;;
				esac
				[[ $exp == exit=* && -n $out ]] && why+=": ${out%%$'\n'*}"
			fi
			;;
		http)
			read -r code secs <<<"$out"
			if [[ ! $code =~ ^[0-9]{3}$ || $code == 000 ]]; then
				why="no HTTP answer from ${U_TGT[$i]}"
			else
				why="HTTP $code in ${secs:-?} s"
				case $exp in
				status=ok) [[ $code == [23]* ]] && ok=1 ;;
				status=*) [[ $code == "${exp#status=}" ]] && ok=1 || why+=" (expected ${exp#status=})" ;;
				out=*)
					body=""
					hl_out "cu.$n.body" && body=$(<"$HO")
					if [[ $body == *"${exp#out=}"* ]]; then ok=1; else why+=", the page does not contain \"${exp#out=}\""; fi
					;;
				esac
			fi
			;;
		tcp)
			read -r st ms <<<"$out"
			[[ $st == open && $exp == open ]] && ok=1
			[[ $st != open && $exp == closed ]] && ok=1
			why="${U_TGT[$i]} is ${st:-unknown}${ms:+ (${ms} ms)}, expected $exp"
			;;
		tls)
			d=${out#*notAfter=}
			if [[ $out == *notAfter=* ]] && hl_certdays "${d%%$'\n'*}"; then
				((CD > ${exp#days=})) && ok=1
				why="the certificate of ${U_TGT[$i]} expires on $CI ($CD days; limit ${exp#days=})"
			else
				why="no certificate from ${U_TGT[$i]}"
			fi
			;;
		esac
		if ((ok)); then
			hl_m custom "$n" 0 "ok" "$why"
		elif ((HL_DOWN)) && [[ $kind != cmd && $exp != closed ]] && d=${U_TGT[$i]#*://} && d=${d%%[/?#]*} && d=${d##*@} && ! hl_near "${d%%:*}"; then
			hl_m custom "$n" "" "skipped" "the network is down (see Outbound reachability): $why" u
		else
			floor=""
			[[ $sev == crit ]] && floor=c
			hl_m custom "$n" 1 "failed" "$why" "$floor"
		fi
	done
}

# --- The collector ------------------------------------------------------------------
hl_collect() { # [ids] [custom names] -> lines on stdout (the background job; --check)
	local line
	HL_ONLY=${1:+ $1 }
	HL_ONLYC=${2:+ $2 }
	hl_now
	TD="${TMPDIR:-/tmp}/hl.$$.$RANDOM."
	HL_PROG_N=0
	HL_CAP_N=() HL_CAP_P=()
	[[ -n ${HL_PROG:-} && -z $HL_FX ]] && printf '%s\n0\n' "$TD" >"$HL_PROG" 2>/dev/null
	[[ -z $HL_ONLY ]] && hl_trust_read
	printf 'B|%s|%s|%s|%s\n' "$HL_NOW" "$HL_OS" "${1:-}" "${2:-}"
	[[ -z $HL_ONLY ]] && printf 'X|%s\n' "$HL_TRUST"
	case $HL_OS in
	linux) hl_start_linux ;;
	macos) hl_start_macos ;;
	windows) hl_start_windows ;;
	esac
	hl_start_common
	# No global wait any more: every hl_out waits only for its own probe, so
	# a parser prints as soon as its capture is ready and the TUI shows the
	# finding while a slow probe (Windows win_ps) is still running.
	case $HL_OS in
	linux)
		hl_p_sys_linux
		hl_want disk && hl_p_disk
		hl_want inodes && hl_p_inodes
		hl_want mounts && hl_p_mounts
		if hl_want zombies || hl_want hog_mem || hl_want hog_cpu; then hl_p_procs_linux; fi
		if hl_want services || hl_want tasks; then hl_p_services_linux; fi
		if hl_want files || hl_want conntrack; then hl_p_proc_linux; fi
		hl_want eol && hl_p_eol_linux
		hl_want timesync && hl_p_timesync_linux
		if hl_want updates || hl_want updates_sec; then hl_p_updates_linux; fi
		hl_want reboot && hl_p_reboot_linux
		hl_want firewall && hl_p_fw_linux
		hl_want logins && hl_p_logins_linux
		hl_want accounts && hl_p_accounts_linux
		hl_want nopass && hl_p_nopass_linux
		hl_want fail2ban && hl_p_fail2ban_linux
		hl_p_hw temp system temperature
		hl_p_hw smart storage smart
		hl_p_hw raid storage raid
		;;
	macos)
		hl_p_sys_macos
		hl_want disk && hl_p_disk
		hl_want inodes && hl_p_inodes
		if hl_want zombies || hl_want hog_mem || hl_want hog_cpu; then hl_p_procs_macos; fi
		hl_want services && hl_p_services_macos
		hl_p_hw smart storage smart
		hl_p_misc_macos
		;;
	windows)
		hl_p_misc_windows
		hl_p_windows
		;;
	esac
	hl_want tasks && hl_p_tasks
	hl_want certs && hl_p_certs
	if hl_want ports || hl_want sshd; then hl_p_ports; fi
	hl_want sshd && hl_p_sshd
	hl_want authkeys && hl_p_authkeys
	hl_want sudoers && hl_p_sudoers
	hl_want sshperms && hl_p_sshperms
	hl_want docker && hl_p_docker
	hl_want backup && hl_p_backup
	hl_want drift && hl_p_drift
	hl_want trend && hl_p_trend
	hl_net_down
	hl_p_net
	hl_want custom && hl_p_custom
	if [[ -z $HL_ONLY ]]; then
		line=nolib
		hl_out sched && read -r line <"$HO"
		printf 'S|%s\n' "${line%$'\r'}"
		if [[ -n $HL_FX ]]; then
			hl_hist_digest
		elif hl_out histdig; then
			while IFS= read -r line; do printf '%s\n' "$line"; done <"$HO"
		fi
	fi
	# Probes no parser read (a skipped check) still finish before the
	# capture folder is deleted below; the results are already printed.
	wait 2>/dev/null
	[[ -n ${HL_PROG:-} && -z $HL_FX ]] && rm -f -- "$HL_PROG" 2>/dev/null
	[[ -z $HL_FX && -n $TD ]] && rm -f -- "$TD"* 2>/dev/null
	printf 'Z|done\n'
}

# ============================================================================
#  Results: apply a collector run, evaluate thresholds and mutes, record
# ============================================================================
M_ID=() M_INST=() M_VAL=() M_TXT=() M_NOTE=() M_FLOOR=()
R_ST=() R_MUTE=() R_W=() R_C=() # state o w c u n x(hidden) · muted 0/1 · thresholds used
ORD=()                          # metric indexes, worst first
N_OK=0 N_WARN=0 N_CRIT=0 N_UNK=0 N_MUTED=0
HL_WORST=o
HL_RUN_AT=0
HL_OSNAME="" HL_KERNEL=""
SCHED_ST=""
H_N=0
H_KEY=() H_SINCE=() H_ST=() H_VALS=() H_STR=() H_NUM=() H_FIRST=0
HL_WSTR=""  # the worst state of each recorded run, as strip codes (HW)
HL_SKEEP=60 # strip cells kept per finding and for the runs
E_T=() E_KEY=() E_FROM=() E_TO=() E_VAL=()

HL_APPLY_ONLY="" HL_APPLY_ONLYC="" HL_APPLY_OK=0 # the B line's ids, and Z seen
hl_apply_line() {                                # one collector line -> M_* (shared by hl_apply and the TUI's live reader)
	local tag a b c d e f i
	local -a ki=() kn=() kv=() kt=() ko=() kf=()
	IFS='|' read -r tag a b c d e f <<<"$1"
	case $tag in
	B)
		HL_APPLY_ONLY=${c:+ $c } HL_APPLY_ONLYC=${d:+ $d }
		if [[ -z $HL_APPLY_ONLY ]]; then
			HL_RUN_AT=$a
			M_ID=() M_INST=() M_VAL=() M_TXT=() M_NOTE=() M_FLOOR=()
		else
			for ((i = 0; i < ${#M_ID[@]}; i++)); do
				if [[ $HL_APPLY_ONLY == *" ${M_ID[$i]} "* ]]; then
					[[ ${M_ID[$i]} != custom || -z $HL_APPLY_ONLYC || $HL_APPLY_ONLYC == *" ${M_INST[$i]} "* ]] && continue
				fi
				ki+=("${M_ID[$i]}") kn+=("${M_INST[$i]}") kv+=("${M_VAL[$i]}")
				kt+=("${M_TXT[$i]}") ko+=("${M_NOTE[$i]}") kf+=("${M_FLOOR[$i]}")
			done
			M_ID=(${ki[@]+"${ki[@]}"}) M_INST=(${kn[@]+"${kn[@]}"}) M_VAL=(${kv[@]+"${kv[@]}"})
			M_TXT=(${kt[@]+"${kt[@]}"}) M_NOTE=(${ko[@]+"${ko[@]}"}) M_FLOOR=(${kf[@]+"${kf[@]}"})
		fi
		;;
	M)
		[[ $c =~ ^-?[0-9]+$ ]] || c=""
		M_ID+=("$a") M_INST+=("$b") M_VAL+=("$c") M_TXT+=("$d") M_NOTE+=("$e") M_FLOOR+=("$f")
		;;
	Y) HL_OSNAME=$a HL_KERNEL=$b ;;
	X) HL_TRUST=$a ;;
	S) SCHED_ST=$a ;;
	HN)
		H_N=$a HL_WSTR="" H_FIRST=${b:-0}
		H_KEY=() H_SINCE=() H_ST=() H_VALS=() H_STR=() H_NUM=()
		E_T=() E_KEY=() E_FROM=() E_TO=() E_VAL=()
		;;
	HS) H_KEY+=("$a") H_SINCE+=("$b") H_ST+=("$c") H_VALS+=("$d") H_STR+=("$e") H_NUM+=("$f") ;;
	HW) HL_WSTR=$a ;;
	HE) E_T+=("$a") E_KEY+=("$b") E_FROM+=("$c") E_TO+=("$d") E_VAL+=("$e") ;;
	Z) HL_APPLY_OK=1 ;;
	esac
	return 0
}

hl_apply() { # collector output on stdin -> M_* (a partial run replaces only its checks); 1 when cut short
	local line
	HL_APPLY_OK=0
	while IFS= read -r line; do
		hl_apply_line "$line"
	done
	((HL_APPLY_OK))
}

hl_key() { # id inst -> HKEY (the history key: no '|' or ';')
	HKEY=$1
	[[ -n $2 ]] && HKEY="$1:$2"
	HKEY=${HKEY//[|;]/_}
}

hl_label() { # id inst -> HLB (what the row is called)
	if [[ $1 == custom ]]; then
		HLB=$2
	elif hl_kidx "$1"; then
		HLB=${K_TITLE[$KI]}
		[[ -n $2 ]] && HLB+=" $2"
	else
		HLB="$1 $2"
	fi
}

hl_thresh() { # catalog index, inst -> THW THC (THW "off" = this instance is hidden)
	local i
	THW=${C_WARN[$1]} THC=${C_CRIT[$1]}
	for ((i = 0; i < ${#O_ID[@]}; i++)); do
		[[ ${O_ID[$i]} == "${K_ID[$1]}" && ${O_INST[$i]} == "$2" ]] || continue
		[[ -n ${O_WARN[$i]} ]] && THW=${O_WARN[$i]}
		[[ -n ${O_CRIT[$i]} ]] && THC=${O_CRIT[$i]}
	done
}

hl_muted() { # id inst -> 0 when a mute covers it today; MN = its index
	local i
	for ((i = 0; i < ${#MU_ID[@]}; i++)); do
		[[ ${MU_ID[$i]} == "$1" ]] || continue
		[[ ${MU_INST[$i]} == "*" || ${MU_INST[$i]} == "$2" ]] || continue
		if [[ ${MU_UNTIL[$i]} == forever || ! ${MU_UNTIL[$i]} < $HL_ISO ]]; then
			MN=$i
			return 0
		fi
	done
	return 1
}

hl_eval() { # M_* + thresholds + mutes -> R_*, counters, HL_WORST, ORD
	local i st v fl pass
	R_ST=() R_MUTE=() R_W=() R_C=() ORD=()
	N_OK=0 N_WARN=0 N_CRIT=0 N_UNK=0 N_MUTED=0 HL_WORST=o
	[[ -n $HL_ISO ]] || hl_now
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		st=o v=${M_VAL[$i]} fl=${M_FLOOR[$i]}
		THW=- THC=-
		hl_kidx "${M_ID[$i]}" && hl_thresh "$KI" "${M_INST[$i]}"
		if [[ $THW == off ]]; then
			st=x
		elif [[ $fl == n ]]; then
			st=n
		elif [[ $fl == u || -z $v ]]; then
			st=u
		else
			if [[ ${K_DIR[$KI]} == lo ]]; then
				[[ $THW != - ]] && ((v <= THW)) && st=w
				[[ $THC != - ]] && ((v <= THC)) && st=c
			else
				[[ $THW != - ]] && ((v >= THW)) && st=w
				[[ $THC != - ]] && ((v >= THC)) && st=c
			fi
			[[ $fl == w && $st == o ]] && st=w
			[[ $fl == c ]] && st=c
		fi
		R_ST+=("$st") R_W+=("$THW") R_C+=("$THC")
		if [[ $st == [wcu] ]] && hl_muted "${M_ID[$i]}" "${M_INST[$i]}"; then
			R_MUTE+=(1)
			N_MUTED=$((N_MUTED + 1))
			continue
		fi
		R_MUTE+=(0)
		case $st in
		o) N_OK=$((N_OK + 1)) ;;
		w)
			N_WARN=$((N_WARN + 1))
			[[ $HL_WORST == o ]] && HL_WORST=w
			;;
		c)
			N_CRIT=$((N_CRIT + 1))
			HL_WORST=c
			;;
		u) N_UNK=$((N_UNK + 1)) ;;
		esac
	done
	for pass in c w u o m n; do
		for ((i = 0; i < ${#M_ID[@]}; i++)); do
			st=${R_ST[$i]}
			((R_MUTE[i])) && st=m
			[[ $st == "$pass" ]] && ORD+=("$i")
		done
	done
	return 0
}

hl_word() { # state muted -> SW
	if (($2)); then
		SW=muted
		return
	fi
	case $1 in
	o) SW=ok ;; w) SW=warn ;; c) SW=critical ;; u) SW=unknown ;; n) SW=n/a ;; *) SW=hidden ;;
	esac
}

hl_lim_text() { # warn crit unit dir -> HLM ("warn >= 85%, crit >= 95%")
	local u="" w=$1 c=$2 op=">="
	case $3 in %) u="%" ;; d) u=" days" ;; h) u=" h" ;; esac
	[[ $4 == lo ]] && op="<="
	if [[ $3 == f ]]; then
		HLM="warn" # a yes/no check: its level is what a "bad" answer means
		[[ $c != - ]] && HLM="critical"
		[[ $w == - && $c == - ]] && HLM="never (thresholds are -)"
		return
	fi
	HLM=""
	[[ $w != - ]] && HLM="warn $op $w$u"
	[[ $c != - ]] && HLM+="${HLM:+, }crit $op $c$u"
	[[ -n $HLM ]] || HLM="none (thresholds are -)"
}

hl_limits() { # metric index -> HLM ("warn 85 · crit 95", in the check's unit)
	local w=${R_W[$1]:--} c=${R_C[$1]:--}
	hl_kidx "${M_ID[$1]}" || {
		HLM=""
		return
	}
	hl_lim_text "$w" "$c" "${K_UNIT[$KI]}" "${K_DIR[$KI]}"
}

hl_ruler_max() { # value warn crit -> RM (the ruler's right end, with headroom)
	local v=$1 w=$2 c=$3 m=0
	[[ $v =~ ^[0-9]+$ ]] && ((v > m)) && m=$v
	[[ $w =~ ^[0-9]+$ ]] && ((w > m)) && m=$w
	[[ $c =~ ^[0-9]+$ ]] && ((c > m)) && m=$c
	((m > 0)) || m=1
	RM=$((m + m / 4 + 1))
}

# --- state/: history and the last run -----------------------------------------------
hl_state_dir() { [[ -d $HL_STATE ]] || mkdir -p -- "$HL_STATE" 2>/dev/null; }

hl_hist_append() { # source : one line for this run
	local i line="" st
	hl_state_dir || return 1
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		st=${R_ST[$i]}
		[[ $st == [owcu] ]] || continue
		hl_key "${M_ID[$i]}" "${M_INST[$i]}"
		line+="${line:+;}$HKEY=$st:${M_VAL[$i]}"
	done
	printf '%s|%s|%s|%s\n' "$HL_RUN_AT" "$1" "$HL_WORST" "$line" >>"$HL_STATE/history" 2>/dev/null
}

hl_write_last() { # source : the whole result, for --report and "what is new"
	local i
	hl_state_dir || return 1
	{
		printf 'H|%s|%s|%s|%s|%s|%s\n' "$HL_RUN_AT" "$1" "$HL_WORST" "${HL_OSNAME//|//}" "${HL_KERNEL//|//}" "${HOSTNAME:-}"
		for ((i = 0; i < ${#M_ID[@]}; i++)); do
			printf 'R|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${R_ST[$i]}" "${R_MUTE[$i]}" "${M_ID[$i]}" "${M_INST[$i]}" \
				"${M_VAL[$i]}" "${R_W[$i]}" "${R_C[$i]}" "${M_TXT[$i]}" "${M_NOTE[$i]}"
		done
	} >"$HL_STATE/last.tmp.$$" 2>/dev/null && mv -f -- "$HL_STATE/last.tmp.$$" "$HL_STATE/last" 2>/dev/null
}

HL_LAST_SRC="" HL_LAST_HOST=""
hl_read_last() { # state/last -> M_*, R_*, counters, ORD; 1 when there is none
	local tag a b c d e f g h i st pass
	[[ -r $HL_STATE/last ]] || return 1
	M_ID=() M_INST=() M_VAL=() M_TXT=() M_NOTE=() M_FLOOR=()
	R_ST=() R_MUTE=() R_W=() R_C=() ORD=()
	N_OK=0 N_WARN=0 N_CRIT=0 N_UNK=0 N_MUTED=0 HL_WORST=o
	while IFS='|' read -r tag a b c d e f g h i; do
		case $tag in
		H) HL_RUN_AT=$a HL_LAST_SRC=$b HL_WORST=$c HL_OSNAME=$d HL_KERNEL=$e HL_LAST_HOST=$f ;;
		R)
			R_ST+=("$a") R_MUTE+=("$b") M_ID+=("$c") M_INST+=("$d") M_VAL+=("$e") R_W+=("$f") R_C+=("$g")
			M_TXT+=("$h") M_NOTE+=("$i") M_FLOOR+=("")
			if [[ $b == 1 ]]; then
				N_MUTED=$((N_MUTED + 1))
			else
				case $a in
				o) N_OK=$((N_OK + 1)) ;; w) N_WARN=$((N_WARN + 1)) ;;
				c) N_CRIT=$((N_CRIT + 1)) ;; u) N_UNK=$((N_UNK + 1)) ;;
				esac
			fi
			;;
		esac
	done <"$HL_STATE/last"
	for pass in c w u o m n; do
		for ((i = 0; i < ${#M_ID[@]}; i++)); do
			st=${R_ST[$i]}
			[[ ${R_MUTE[$i]} == 1 ]] && st=m
			[[ $st == "$pass" ]] && ORD+=("$i")
		done
	done
	return 0
}

HL_PREV=""
hl_prev_states() { # the last run's states -> HL_PREV ("\nkey=s\n…"), before it is replaced
	local tag a b c d _
	HL_PREV=$'\n'
	[[ -r $HL_STATE/last ]] || return 0
	while IFS='|' read -r tag a b c d _; do
		[[ $tag == R ]] || continue
		[[ $b == 1 ]] && a=o # a muted finding was no problem then
		hl_key "$c" "$d"
		HL_PREV+="$HKEY=$a"$'\n'
	done <"$HL_STATE/last"
}

HL_NEW=0
HL_NEW_NAMES=""
hl_new_problems() { # -> HL_NEW: findings that got worse since the last run
	local i st
	HL_NEW=0 HL_NEW_NAMES=""
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		st=${R_ST[$i]}
		[[ $st == [wc] ]] && ((! R_MUTE[i])) || continue
		hl_key "${M_ID[$i]}" "${M_INST[$i]}"
		[[ $HL_PREV == *$'\n'"$HKEY=c"$'\n'* ]] && continue
		[[ $st == w && $HL_PREV == *$'\n'"$HKEY=w"$'\n'* ]] && continue
		HL_NEW=$((HL_NEW + 1))
		hl_label "${M_ID[$i]}" "${M_INST[$i]}"
		HL_NEW_NAMES+="${HL_NEW_NAMES:+, }$HLB"
	done
}

# --- Plain output ---------------------------------------------------------------------
HL_TZ=""
hl_when() { # epoch -> HW ("2026-12-11 14:05", local time)
	HW=""
	[[ $1 =~ ^[0-9]+$ ]] && (($1 > 0)) || return 0
	if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2))); then
		printf -v HW '%(%Y-%m-%d %H:%M)T' "$1"
	else # bash 3.2: by the offset of now, so an hour off beyond a change to or from summer time
		if [[ -z $HL_TZ ]]; then
			HL_TZ=$(date +%z)
			[[ $HL_TZ =~ ^([+-])([0-9][0-9])([0-9][0-9])$ ]] && HL_TZ=$((${BASH_REMATCH[1]}(10#${BASH_REMATCH[2]} * 3600 + 10#${BASH_REMATCH[3]} * 60))) || HL_TZ=0
		fi
		dt_to_iso $((($1 + HL_TZ) / 86400))
		printf -v HW '%s %02d:%02d' "$DT" $((($1 + HL_TZ) % 86400 / 3600)) $((($1 + HL_TZ) % 3600 / 60))
	fi
}

hl_summary() { # -> HSUM ("1 critical, 2 warnings, 17 ok, 3 unknown, 1 muted")
	HSUM=""
	((N_CRIT)) && HSUM+="$N_CRIT critical, "
	((N_WARN)) && HSUM+="$N_WARN warning"
	((N_WARN > 1)) && HSUM+="s"
	((N_WARN)) && HSUM+=", "
	HSUM+="$N_OK ok"
	((N_UNK)) && HSUM+=", $N_UNK unknown"
	((N_MUTED)) && HSUM+=", $N_MUTED muted"
	return 0
}

hl_worst_word() { case $HL_WORST in c) WW=CRITICAL ;; w) WW=WARNING ;; *) WW=OK ;; esac }

hl_print_rows() { # quiet(0/1) : one line per finding, worst first
	local i k up
	for k in ${ORD[@]+"${ORD[@]}"}; do
		hl_word "${R_ST[$k]}" "${R_MUTE[$k]}"
		if (($1)); then
			[[ ${R_ST[$k]} == [wc] && ${R_MUTE[$k]} != 1 ]] || continue
		fi
		case $SW in ok) up=OK ;; warn) up=WARN ;; critical) up=CRIT ;; unknown) up=UNKNOWN ;; muted) up=MUTED ;; *) up=N/A ;; esac
		hl_label "${M_ID[$k]}" "${M_INST[$k]}"
		printf '%-8s %-30s %-14s %s\n' "$up" "$HLB" "${M_TXT[$k]:--}" "${M_NOTE[$k]}"
	done
}

hl_side_notes() { # what was left out, and why (plain lines)
	local i off="" na="" net="" x
	hl_now
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		x=${K_ID[$i]}
		[[ $x == custom ]] && continue
		if ((! C_ON[i])); then
			off+="${off:+, }$x"
		elif [[ ${K_OS[$i]} != *"${HL_OS:0:1}"* ]]; then
			na+="${na:+, }$x"
		elif ((K_NET[i] && ! HL_NET)); then
			net+="${net:+, }$x"
		fi
	done
	[[ -n $off ]] && printf '  switched off: %s\n' "$off"
	[[ -n $na ]] && printf '  not on %s: %s\n' "$HL_OS" "$na"
	[[ -n $net ]] && printf '  network checks are off (set|network|on in checks.conf, or N in the TUI): %s\n' "$net"
	for ((i = 0; i < ${#BAD_LINE[@]}; i++)); do
		printf '  checks.conf, not applied: %s  (%s)\n' "${BAD_LINE[$i]}" "${BAD_WHY[$i]}"
	done
	for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do
		printf '  custom.conf, not applied: %s  (%s)\n' "${UBAD_LINE[$i]}" "${UBAD_WHY[$i]}"
	done
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		((WN_FROM[i] <= HL_NOW && HL_NOW < WN_TO[i])) || continue
		hl_when "${WN_TO[i]}"
		printf '  maintenance until %s (%s)%s: no message is sent\n' "$HW" "${WN_WHAT[i]/#\*/everything}" "${WN_NOTE[i]:+, ${WN_NOTE[i]}}"
	done
	if [[ -n $HL_HOOK && -n ${_TOLD_LIB_LOADED:-} ]]; then
		td_load "$HL_STATE/told"
		for ((i = 0; i < ${#TD_KEY[@]}; i++)); do
			[[ -n ${TD_WAIT[i]} ]] && printf '  message not sent, %s: %s\n' "${TD_KEY[i]}" "${TD_WAIT[i]}"
		done
	fi
	[[ $HL_TRUST == changed ]] && printf '  custom.conf is not confirmed: its checks did not run (--trust, or T on sheet 03)\n'
	[[ -n ${_PT_LIB_LOADED:-} ]] || printf '  lone copy: no lib/ports.sh, so the risky-ports check is skipped\n'
	return 0
}

hl_report() { # plain | md : the results in M_* / R_* as a report
	local md=0 k last="" sec st
	[[ ${1:-plain} == md ]] && md=1
	hl_when "$HL_RUN_AT"
	hl_summary
	hl_worst_word
	if ((md)); then
		printf '# Health report: %s\n\n' "$WW"
		printf -- '- host: %s\n- system: %s%s\n- run: %s\n- result: %s\n' "${HL_LAST_HOST:-${HOSTNAME:-?}}" "${HL_OSNAME:-?}" \
			"${HL_KERNEL:+ (kernel $HL_KERNEL)}" "${HW:-?}" "$HSUM"
	else
		printf 'Health report: %s\n' "$WW"
		printf '  host    %s\n  system  %s%s\n  run     %s\n  result  %s\n' "${HL_LAST_HOST:-${HOSTNAME:-?}}" "${HL_OSNAME:-?}" \
			"${HL_KERNEL:+ (kernel $HL_KERNEL)}" "${HW:-?}" "$HSUM"
	fi
	for k in ${ORD[@]+"${ORD[@]}"}; do
		st=${R_ST[$k]}
		[[ ${R_MUTE[$k]} == 1 ]] && st=m
		case $st in
		c) sec=CRITICAL ;; w) sec=WARNING ;; u) sec=UNKNOWN ;; o) sec=OK ;; m) sec=MUTED ;; *) sec="NOT APPLICABLE" ;;
		esac
		if [[ $sec != "$last" ]]; then
			if ((md)); then
				printf '\n## %s\n\n| check | value | note |\n| --- | --- | --- |\n' "$sec"
			else
				printf '\n%s\n' "$sec"
			fi
			last=$sec
		fi
		hl_label "${M_ID[$k]}" "${M_INST[$k]}"
		[[ $st == [wc] ]] && hl_book "${M_ID[$k]}" "${M_INST[$k]}" && BOOK=" (runbook: $BOOK)" || BOOK=""
		if ((md)); then
			printf '| %s | %s | %s |\n' "$HLB" "${M_TXT[$k]:--}" "${M_NOTE[$k]}$BOOK"
		else
			printf '  %-30s %-14s %s\n' "$HLB" "${M_TXT[$k]:--}" "${M_NOTE[$k]}$BOOK"
		fi
	done
	printf '\n'
}

hl_run() { # [ids] [custom names] : one collector run in this shell -> M_*, R_*; 1 when it was cut short
	local out
	out=$(hl_collect "${1:-}" "${2:-}")
	hl_apply <<<"$out" || return 1
	hl_now
	hl_eval
}

hl_print_json() { # quiet(0/1) : the run as JSON (--list / --check / --report --json)
	local k mut until=""
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'health: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	hl_worst_word
	js_open health
	js_val host "${HL_LAST_HOST:-${HOSTNAME:-}}" system "${HL_OSNAME:-$HL_OS}" kernel "$HL_KERNEL" run_at# "$HL_RUN_AT" \
		result "$WW" critical# "$N_CRIT" warnings# "$N_WARN" ok# "$N_OK" unknown# "$N_UNK" muted# "$N_MUTED"
	hl_window && until=${WN_TO[WI]}
	js_val messages_stop_until# "$until"
	js_table findings
	for k in ${ORD[@]+"${ORD[@]}"}; do
		mut=0
		[[ ${R_MUTE[$k]} == 1 ]] && mut=1
		if (($1)); then
			[[ ${R_ST[$k]} == [wc] ]] && ((! mut)) || continue
		fi
		hl_word "${R_ST[$k]}" 0
		hl_book "${M_ID[$k]}" "${M_INST[$k]}"
		hl_key "${M_ID[$k]}" "${M_INST[$k]}"
		hl_pct "$HKEY"
		js_row check "${M_ID[$k]}" instance "${M_INST[$k]}" state "$SW" muted? "$mut" value "${M_VAL[$k]}" \
			text "${M_TXT[$k]}" note "${M_NOTE[$k]}" warning_at "${R_W[$k]#-}" critical_at "${R_C[$k]#-}" \
			ok_7_days "$P7" ok_30_days "$P30" runbook "$BOOK"
	done
	js_close
}

hl_cli_list() { # --list
	hl_os
	hl_load_conf
	hl_load_custom
	hl_run || {
		printf 'health: the checks did not finish\n' >&2
		return 1
	}
	if ((HL_JSON)); then
		hl_print_json 0
		return
	fi
	hl_when "$HL_RUN_AT"
	hl_summary
	printf '\n  HEALTH %s  ·  %s%s  ·  %s\n' "$TOOLBOX_VERSION" "${HL_OSNAME:-$HL_OS}" "${HL_KERNEL:+ · kernel $HL_KERNEL}" "${HW:-}"
	printf '  %s\n\n' "$HSUM"
	printf '  %-8s %-30s %-14s %s\n' STATE CHECK VALUE NOTE
	hl_print_rows 0 | while IFS= read -r l; do printf '  %s\n' "$l"; done
	printf '\n'
	hl_side_notes
	printf '\n  %s\n\n' "Run ./cli.sh health in a terminal for the interactive UI; --check for cron."
	return 0
}

HL_WHY=""
hl_notify() { # kind (new | again | up | digest) title-part names count body : 0 = told, 1 = due again next time (HL_WHY)
	local lv=warn title="${HOSTNAME:-host}: health $2"
	HL_WHY=""
	hl_worst_word
	case $1$WW in up*) lv=ok ;; *CRITICAL) lv=crit ;; digestOK) lv=info ;; *OK) lv=ok ;; esac
	if [[ $HL_HOOK == @* ]]; then
		hl_channels || {
			HL_WHY=$NT_ERR
			return 1
		}
		td_send "${HL_HOOK#@}" "$title" "$5" "$lv" >/dev/null 2>&1 && return 0
		HL_WHY=${NT_ERR:-the channel said the same just now (its quiet=)}
		return 1
	fi
	# A command of the user's may change anything. stderr: stdout is the report.
	if [[ -n $GATE ]]; then
		printf 'health: the notify hook was not run (dry run or read-only mode)\n' >&2
		HL_WHY="read-only mode"
		return 1
	fi
	printf '%s\n' "$5" | HEALTH_KIND=$1 HEALTH_WORST=$WW HEALTH_NEW=$4 HEALTH_NEW_NAMES=$3 ut_tmo 60 bash -c "$HL_HOOK" >/dev/null 2>&1
	return 0
}

hl_channels() { # -> NT_NAME, the channels of ./cli.sh notify ; 1 + NT_ERR
	NT_ERR="needs lib/notify.sh from the toolbox"
	# shellcheck source=../../lib/notify.sh
	[[ -r ${HL_ROOT}/lib/notify.sh ]] && . "${HL_ROOT}/lib/notify.sh"
	[[ -n ${_NOTIFY_LIB_LOADED:-} ]] || return 1
	nt_init "$HL_ROOT"
	nt_load
}

hl_channel() { # report new-names [force] : "@NAME" hooks, a channel of ./cli.sh notify
	local lv=warn
	hl_channels || return 1
	case $WW in CRITICAL) lv=crit ;; OK) lv=ok ;; esac
	nt_send "${HL_HOOK#@}" "${HOSTNAME:-host}: health $WW${2:+ ($2)}" "$1" "$lv" "${3:-}"
}

# What the hook was told is kept in state/told (lib/told.sh): a state is told when
# it has lasted "hold" runs, once; "recover" and "remind" add the way back and a
# repeat. In a maintenance window nothing is told, but every look still counts, so
# what is still wrong when the window ends is told then.
hl_told_seed() { # no file yet: what the last run already showed is not news
	local l
	while IFS= read -r l; do
		[[ $l == *=[wc] ]] && td_step "${l%=*}" "${l##*=}" "$HL_NOW" && td_done "$TD_I" "${l##*=}" "$HL_NOW"
	done <<<"$HL_PREV"
}

hl_tell() { # after a full --check
	local i k st act names n body seen=$'\n' held="" quiet=1
	local -a ix=() at=() ti=() tw=()
	[[ $GATE == dry ]] && return 0
	if [[ -z $HL_HOOK ]]; then
		rm -f -- "$HL_STATE/told" 2>/dev/null
		return 0
	fi
	[[ $HL_TRUST == ok ]] || return 0
	td_load "$HL_STATE/told" || hl_told_seed
	# With the built-in rules "unknown" ends a problem, as it always did; with any
	# of the others it says nothing, so a slow probe is no recovery.
	((HL_HOLD > 1 || HL_RECOVER || HL_REMIND)) && quiet=0
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		hl_key "${M_ID[i]}" "${M_INST[i]}"
		k=$HKEY st=${R_ST[i]}
		if [[ $st == x ]] || ((R_MUTE[i])); then
			td_drop "$k"
			continue
		fi
		seen+="$k"$'\n'
		[[ $st == [owc] || ${M_TXT[i]} == skipped ]] || { ((quiet)) && st=o; }
		td_step "$k" "$st" "$HL_NOW" "$HL_HOLD" $((HL_REMIND * 3600))
		[[ -n $TD_ACT ]] || continue
		if [[ $TD_ACT == up ]] && ((! HL_RECOVER)); then
			td_done "$TD_I" o "$HL_NOW"
		elif hl_window "${M_ID[i]}"; then
			hl_when "${WN_TO[WI]}"
			td_wait "$TD_I" "held back, maintenance until $HW"
		else
			ix+=("$i") at+=("$TD_ACT") ti+=("$TD_I") tw+=("$TD_WANT")
		fi
	done
	for ((i = 0; i < ${#TD_KEY[@]}; i++)); do
		[[ $seen == *$'\n'"${TD_KEY[i]}"$'\n'* ]] || TD_KEY[i]="" # gone: unplugged, switched off, renamed
	done
	hl_worst_word
	for act in new again up; do
		names="" n=0 body=""
		for ((i = 0; i < ${#ix[@]}; i++)); do
			[[ ${at[i]} == "$act" ]] || continue
			k=${ix[i]}
			n=$((n + 1))
			hl_label "${M_ID[k]}" "${M_INST[k]}"
			names+="${names:+, }$HLB"
			hl_word "${R_ST[k]}" 0
			hl_ago $((HL_NOW - TD_AT[ti[i]]))
			printf -v body '%s%-9s %-30s %-14s %s\n' "$body" "$SW" "$HLB" "${M_TXT[k]:--}" "${M_NOTE[k]}"
			[[ $act == new ]] || body+="          told $HA ago"$'\n'
		done
		((n)) || continue
		case $act in
		new) hl_notify new "$WW ($names)" "$names" "$n" "$(hl_report plain)" ;;
		again) hl_notify again "still not fine ($names)" "$names" 0 "$body" ;;
		up) hl_notify up "fine again ($names)" "$names" 0 "$body" ;;
		esac
		k=$?
		for ((i = 0; i < ${#ix[@]}; i++)); do
			[[ ${at[i]} == "$act" ]] || continue
			if ((k)); then td_wait "${ti[i]}" "not sent: $HL_WHY"; else td_done "${ti[i]}" "${tw[i]}" "$HL_NOW"; fi
		done
	done
	td_save || printf 'health: cannot write %s: a change may be told twice\n' "$HL_STATE/told" >&2
	return 0
}

# --- The digest -------------------------------------------------------------------
hl_clock() { # epoch -> LC_D "2027-01-02" LC_T "08:30" LC_W 1-7 (Monday 1), local time
	local x
	if ((BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2))); then
		printf -v x '%(%Y-%m-%d %H:%M %u)T' "$1"
	else x=$(date -r "$1" '+%Y-%m-%d %H:%M %u' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M %u' 2>/dev/null); fi
	read -r LC_D LC_T LC_W <<<"$x"
}

hl_digest_day() { # -> DG_DAY, the day of the last time the digest was due ; 1 = none is set
	local w=${HL_DIGEST%% *} at=${HL_DIGEST##* } back=0
	[[ -n $HL_DIGEST ]] || return 1
	hl_clock "$HL_NOW"
	[[ -n ${LC_W:-} ]] || return 1
	if [[ $w == daily ]]; then
		[[ $LC_T < $at ]] && back=1
	else
		case $w in mon) w=1 ;; tue) w=2 ;; wed) w=3 ;; thu) w=4 ;; fri) w=5 ;; sat) w=6 ;; sun) w=7 ;; esac
		back=$(((LC_W - w + 7) % 7))
		((back == 0)) && [[ $LC_T < $at ]] && back=7
	fi
	dt_civil "${LC_D%%-*}" "${LC_D:5:2}" "${LC_D:8:2}"
	dt_to_iso $((CIV - back))
	DG_DAY=$DT
}

hl_digest_text() { # epoch : what happened since then, as plain text
	local l ok bad ch st k k2 n=0 runs=0 rest=0
	hl_worst_word
	hl_summary
	hl_when "$1"
	printf 'Since %s\n\nNow: %s (%s)\n' "$HW" "$WW" "$HSUM"
	hl_print_rows 1
	LC_ALL=C awk -F'|' -v from="$1" -v now="$HL_NOW" "$HL_ITEM_AWK"'
		$1 >= from && $1 <= now {
			runs++; n = split($4, it, ";")
			for (i = 1; i <= n; i++) {
				if (!item(it[i]) || S == "u") continue
				t[K]++
				if (S == "o") ok[K]++; else if (bad[K] != "c") bad[K] = S
				if ((K in st) && st[K] != S) ch[K]++
				st[K] = S
			}
		}
		END {
			printf "0|%d||||\n", runs
			for (k in t) printf "1|%d|%s|%d|%s|%s\n", 1000 * ok[k] / t[k], bad[k], ch[k], st[k], k
		}' "$HL_STATE/history" 2>/dev/null | LC_ALL=C sort -t '|' -k1,1n -k2,2n -k6,6 | {
		while IFS='|' read -r l ok bad ch st k; do
			if [[ $l == 0 ]]; then
				runs=$ok
				continue
			fi
			if ((ok == 1000)); then
				rest=$((rest + 1))
				continue
			fi
			((n)) || printf '\nNot always fine (share of %s runs that were ok)\n' "$runs"
			n=$((n + 1))
			((n <= 20)) || continue
			k2=""
			[[ $k == *:* ]] && k2=${k#*:}
			hl_label "${k%%:*}" "$k2"
			hl_word "$bad" 0
			l=$SW
			hl_word "$st" 0
			printf '  %3d.%d%%  %-30s worst: %s, changed %s times, last: %s\n' "$((ok / 10))" "$((ok % 10))" "$HLB" "$l" "$ch" "$SW"
		done
		((n > 20)) && printf '  … and %s more\n' "$((n - 20))"
		printf '\nAlways fine: %s (over %s runs)\n' "$rest" "$runs"
	}
}

hl_digest() { # after a full --check: send the digest when its time has passed since the last one
	local day="" at=""
	hl_digest_day || return 0
	[[ -n $HL_HOOK && $HL_TRUST == ok && $GATE != dry ]] || return 0
	[[ -r $HL_STATE/digest ]] && IFS='|' read -r day at <"$HL_STATE/digest"
	if [[ ! $at =~ ^[0-9]{1,12}$ || $day > $DG_DAY ]] || ((at > HL_NOW)); then # just switched on, or the clock went back
		printf '%s|%s\n' "$DG_DAY" "$HL_NOW" >"$HL_STATE/digest" 2>/dev/null
		return 0
	fi
	[[ $day < $DG_DAY ]] || return 0
	hl_window && return 0 # due again when the window is over
	((HL_NOW - at > 691200)) && at=$((HL_NOW - 691200))
	hl_worst_word
	hl_notify digest "digest, $DG_DAY: $WW" "" 0 "$(hl_digest_text "$at")" || return 0
	printf '%s|%s\n' "$DG_DAY" "$HL_NOW" >"$HL_STATE/digest" 2>/dev/null
	return 0
}

# --- For other programs: Prometheus, a monitor elsewhere, one HTML page -----------------
hl_prom() { # the run in M_* / R_* as the text format of Prometheus
	local i u
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		[[ ${R_ST[i]} == [owcu] ]] || continue
		u=""
		hl_kidx "${M_ID[i]}" && u=${K_UNIT[KI]}
		printf '%s|%s|%s|%s|%s|%s\n' "${M_ID[i]}" "$u" "${R_ST[i]}" "${R_MUTE[i]}" "${M_VAL[i]}" "${M_INST[i]}"
	done | LC_ALL=C awk -F'|' -v at="$HL_RUN_AT" '
		function put(s, c,   o, i) { # a backslash before every c ; gsub() replacements differ between awks
			o = ""
			while ((i = index(s, c))) { o = o substr(s, 1, i - 1) "\\" c; s = substr(s, i + 1) }
			return o s
		}
		function esc(s) {
			# One byte that is not UTF-8 makes the collector refuse the whole file.
			if (s !~ /^([\001-\177]|[\302-\337][\200-\277]|[\340-\357][\200-\277][\200-\277]|[\360-\364][\200-\277][\200-\277][\200-\277])*$/) gsub(/[\200-\377]/, "?", s)
			gsub(/[\001-\037\177]/, " ", s)
			return put(put(s, "\\"), "\"")
		}
		{
			l = "{check=\"" esc($1) "\",instance=\"" esc($6) "\""
			if (l in dup) next
			dup[l] = 1
			n++
			s[n] = l "} " ($3 == "o" ? 0 : $3 == "w" ? 1 : $3 == "c" ? 2 : 3)
			m[n] = l "} " ($4 == 1 ? 1 : 0)
			if ($5 ~ /^-?[0-9]+$/) v[++k] = l ",unit=\"" ($2 == "%" ? "percent" : $2 == "d" ? "days" : $2 == "h" ? "hours" : $2 == "f" ? "flag" : "count") "\"} " $5
		}
		END {
			print "# HELP toolbox_health_state State of a check: 0 ok, 1 warning, 2 critical, 3 unknown.\n# TYPE toolbox_health_state gauge"
			for (i = 1; i <= n; i++) print "toolbox_health_state" s[i]
			print "# HELP toolbox_health_muted Whether the check is muted.\n# TYPE toolbox_health_muted gauge"
			for (i = 1; i <= n; i++) print "toolbox_health_muted" m[i]
			print "# HELP toolbox_health_value The number a check judges, in its unit.\n# TYPE toolbox_health_value gauge"
			for (i = 1; i <= k; i++) print "toolbox_health_value" v[i]
			print "# HELP toolbox_health_last_run_timestamp_seconds When the checks ran last.\n# TYPE toolbox_health_last_run_timestamp_seconds gauge"
			print "toolbox_health_last_run_timestamp_seconds " at + 0
		}'
}

hl_prom_file() { # after a full --check: the collector must never read half a file
	local tmp="$HL_PROM.$$"
	[[ -n $HL_PROM && $GATE != dry ]] || return 0
	(set -C && hl_prom >"$tmp") 2>/dev/null && chmod 644 "$tmp" && mv -f -- "$tmp" "$HL_PROM" 2>/dev/null && return 0
	rm -f -- "$tmp" 2>/dev/null
	printf 'health: cannot write %s\n' "$HL_PROM" >&2
	return 1
}

hl_ping() { # after a full --check that is on disk: tell the monitor elsewhere that this machine is alive
	[[ -n ${_TOLD_LIB_LOADED:-} && -r $HL_STATE/heartbeat && $GATE != dry ]] || return 0
	td_ping "$HL_STATE/heartbeat"
	printf '%s|%s\n' "$HL_NOW" "$TD_RC" >"$HL_STATE/heartbeat.last" 2>/dev/null
	return 0
}

hl_pct() { # key -> P7 P30 ("99.2%"), the share of its runs that were ok ("" = none known), N7 N30
	local j a b c d _
	P7="" P30="" N7=0 N30=0 NUMS=""
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		[[ ${H_KEY[j]} == "$1" ]] || continue
		NUMS=${H_NUM[j]:-}
		read -r a b c d _ <<<"$NUMS"
		[[ $d =~ ^[0-9]+$ ]] || return 0
		N7=$b N30=$d
		((b)) && P7="$((a * 1000 / b / 10)).$((a * 1000 / b % 10))%"
		((d)) && P30="$((c * 1000 / d / 10)).$((c * 1000 / d % 10))%"
		return 0
	done
}

# One static page through the writer of `toolbox report`, fed with another table.
HL_HTML_SPEC='health|result|result|Result|name* value
health|critical|critical|Critical|check* value note since ok_7_days ok_30_days runbook
health|warning|warning|Warnings|check* value note since ok_7_days ok_30_days runbook
health|unknown|unknown|Unknown|check* value note since ok_7_days ok_30_days
health|ok|ok|Fine|check* value note since ok_7_days ok_30_days
health|muted|muted|Muted|check* value note until reason
health|windows|windows|Maintenance windows|what* from until reason
health|changes|changes|Changes|when* check was now value'
hl_html() { # the recorded run in M_* / R_*
	local i k st tab last="" d="" since x
	# shellcheck source=../../lib/report.sh
	[[ -r $HL_ROOT/lib/report.sh ]] && . "$HL_ROOT/lib/report.sh"
	if [[ -z ${_RP_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'health: --html needs lib/report.sh from the toolbox\n' >&2
		return 1
	fi
	hl_worst_word
	hl_summary
	hl_when "$HL_RUN_AT"
	{
		js_open report
		js_val host "${HL_LAST_HOST:-${HOSTNAME:-}}: health $WW" taken "$HW" user "${USER:-${USERNAME:-unknown}}" toolbox "$TOOLBOX_VERSION"
		js_table result
		js_row name Checks value "$HSUM"
		js_row name System value "${HL_OSNAME}${HL_KERNEL:+, kernel $HL_KERNEL}"
		((H_FIRST)) && hl_when "$H_FIRST" && js_row name "Recorded runs" value "$H_N, the first on $HW"
		for k in ${ORD[@]+"${ORD[@]}"}; do
			st=${R_ST[k]}
			[[ ${R_MUTE[k]} == 1 ]] && st=m
			case $st in c) tab=critical ;; w) tab=warning ;; u) tab=unknown ;; o) tab=ok ;; m) tab=muted ;; *) continue ;; esac
			[[ $tab == "$last" ]] || js_table "$tab"
			last=$tab
			hl_label "${M_ID[k]}" "${M_INST[k]}"
			if [[ $tab == muted ]]; then
				hl_muted "${M_ID[k]}" "${M_INST[k]}" || MN=-1
				x="" d=""
				((MN >= 0)) && x=${MU_UNTIL[MN]} d=${MU_NOTE[MN]}
				js_row check "$HLB" value "${M_TXT[k]}" note "${M_NOTE[k]}" until "$x" reason "$d"
				continue
			fi
			hl_key "${M_ID[k]}" "${M_INST[k]}"
			since=""
			for ((i = 0; i < ${#H_KEY[@]}; i++)); do
				[[ ${H_KEY[i]} == "$HKEY" ]] && hl_when "${H_SINCE[i]}" && since=$HW && break
			done
			hl_pct "$HKEY"
			hl_book "${M_ID[k]}" "${M_INST[k]}"
			js_row check "$HLB" value "${M_TXT[k]}" note "${M_NOTE[k]}" since "$since" ok_7_days "$P7" ok_30_days "$P30" runbook "$BOOK"
		done
		if ((${#WN_WHAT[@]})); then
			js_table windows
			for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
				hl_when "${WN_FROM[i]}"
				x=$HW
				hl_when "${WN_TO[i]}"
				js_row what "${WN_WHAT[i]/#\*/everything}" from "$x" until "$HW" reason "${WN_NOTE[i]}"
			done
		fi
		if ((${#E_T[@]})); then
			js_table changes
			for ((i = 0; i < ${#E_T[@]} && i < 100; i++)); do
				k=${E_KEY[i]} x=""
				[[ $k == *:* ]] && x=${k#*:}
				hl_label "${k%%:*}" "$x"
				hl_when "${E_T[i]}"
				hl_word "${E_FROM[i]}" 0
				st=$SW
				hl_word "${E_TO[i]}" 0
				js_row when "$HW" check "$HLB" was "$st" now "$SW" value "${E_VAL[i]}"
			done
		fi
		js_close
	} | RP_SPEC=$HL_HTML_SPEC rp_page html -
}

hl_msg_state() { # key id -> MSG_T: what the notify hook knows about this finding ("" = no hook)
	MSG_T=""
	[[ -n $HL_HOOK && -n ${_TOLD_LIB_LOADED:-} ]] || return 0
	if td_find "$1"; then
		if [[ -n ${TD_WAIT[TD_I]} ]]; then
			MSG_T=${TD_WAIT[TD_I]}
		elif [[ ${TD_SAID[TD_I]} != o ]]; then
			hl_ago $((HL_NOW - TD_AT[TD_I]))
			MSG_T="told $HA ago"
		fi
	fi
	[[ -z $MSG_T ]] && hl_window "$2" && hl_when "${WN_TO[WI]}" && MSG_T="maintenance until $HW: nothing is sent"
	return 0
}

hl_cli_check() { # quiet names... : --check ; exit 0 ok / 1 warn / 2 critical / 3 usage
	local quiet=$1 n ids="" cus="" i hit=""
	shift
	hl_os
	hl_load_conf
	hl_load_custom
	for n in "$@"; do
		n=${n#custom:}
		hit=0
		if hl_kidx "$n" && [[ $n != custom ]]; then
			ids+="${ids:+ }$n"
			continue
		fi
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			[[ ${U_NAME[$i]} == "$n" && ${U_KIND[$i]} != notify ]] && hit=1
		done
		if ((hit)); then
			cus+="${cus:+ }$n"
			[[ " $ids " == *" custom "* ]] || ids+="${ids:+ }custom"
		else
			printf 'health: no check named "%s" (see --list)\n' "$n" >&2
			return 3
		fi
	done
	if [[ -n $ids ]]; then
		# A partial run: custom.conf's trust is not part of the collector then.
		hl_trust_read
	else
		hl_prev_states
	fi
	hl_run "$ids" "$cus" || {
		printf 'health: the checks did not finish\n' >&2
		return 3
	}
	if [[ -z $ids ]]; then
		hl_hist_append check
		hl_hist_trim
		hl_write_last check && hit=ok
		hl_prom_file
	fi
	if ((HL_JSON)); then
		hl_print_json "$quiet" || return 3
	else
		hl_print_rows "$quiet"
	fi
	if ((! quiet && ! HL_JSON)); then
		hl_summary
		hl_worst_word
		printf 'health: %s (%s)\n' "$WW" "$HSUM"
	fi
	if [[ -z $ids ]]; then
		if [[ -n ${_TOLD_LIB_LOADED:-} ]]; then
			hl_tell
			hl_digest
		else # a lone copy: what is worse than in the last run
			hl_new_problems
			hl_worst_word
			[[ -n $HL_HOOK && $HL_TRUST == ok ]] && ((HL_NEW > 0)) && hl_notify new "$WW" "$HL_NEW_NAMES" "$HL_NEW" "$(hl_report plain)"
		fi
		[[ $hit == ok ]] && hl_ping # last: it says that all of the above is done
	fi
	case $HL_WORST in c) return 2 ;; w) return 1 ;; esac
	return 0
}

hl_cli_report() { # plain | md | html | prom : --report, the last recorded run
	local l
	hl_os
	hl_load_conf
	hl_now
	if ! hl_read_last; then
		printf 'health: no run recorded yet in %s (run --check first)\n' "$HL_STATE" >&2
		return 1
	fi
	if ((HL_JSON)) || [[ $1 == html ]]; then
		while IFS= read -r l; do hl_apply_line "$l"; done < <(hl_hist_digest)
	fi
	if ((HL_JSON)); then
		hl_print_json 0
		return
	fi
	case $1 in html) hl_html ;; prom) hl_prom ;; *) hl_report "$1" ;; esac
}

hl_cli_trust() { # --trust : show what custom.conf would run, then remember the file
	local i ans n=0
	hl_os
	hl_load_custom
	hl_trust_read
	case $HL_TRUST in
	none)
		printf 'health: there is no %s\n' "$HL_CUSTOM" >&2
		return 1
		;;
	ok)
		printf 'health: %s is already confirmed\n' "$HL_CUSTOM"
		return 0
		;;
	esac
	printf '\n  %s would run these as you (%s):\n\n' "$HL_CUSTOM" "${USER:-${USERNAME:-?}}"
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_ON[i])) || continue
		printf '  %-8s %-16s %s\n' "${U_KIND[$i]}" "${U_NAME[$i]//[[:cntrl:]]/?}" "${U_TGT[$i]//[[:cntrl:]]/?}"
		n=$((n + 1))
	done
	((n)) || printf '  (no active line)\n'
	for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do
		printf '  not applied: %s  (%s)\n' "${UBAD_LINE[$i]//[[:cntrl:]]/?}" "${UBAD_WHY[$i]//[[:cntrl:]]/?}"
	done
	if [[ -n $GATE ]]; then
		printf '\n  health: nothing was confirmed (dry run or read-only mode)\n' >&2
		return 1
	fi
	if [[ ! -t 0 ]]; then
		printf '\n  health: --trust asks on a terminal; nothing was confirmed\n' >&2
		return 1
	fi
	printf '\n  Run them from now on (until the file changes)? [y/N] '
	IFS= read -r ans || ans=""
	case $ans in
	y | Y | yes | YES)
		hl_trust_write || {
			printf '  health: cannot write %s\n' "$HL_STATE/custom.trust" >&2
			return 1
		}
		printf '  confirmed.\n'
		;;
	*)
		printf '  not confirmed.\n'
		return 1
		;;
	esac
}

# ============================================================================
#  The TUI — everything below needs lib/tui.sh (the sheet layer, DESIGN.md §5)
# ============================================================================
SHEETS=5 # 0 overview  1 checks  2 custom  3 history  4 schedule
SHEET=0
SEL_MEM=(0 0 0 0 0)
SEL=0
OFF=0
QUERY=""
SEARCHING=0
HELP=0
SETTINGS=0
SET_ROW=0
TOAST=""
TOASTC=""
TOAST_ACK=""
TUI_NAME="Health"
SUBTITLE="checks, thresholds, history, schedule"
SHEET_FULL=(OVERVIEW CHECKS CUSTOM HISTORY SCHEDULE)
SHEET_ABBR=(OVER CHKS CUST HIST SCHD)
SHEET_COUNTED=(1 1 1 1 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
HL_PROG=""      # determinate scan progress: prog file shared with the collector job
HL_PROG_TD=""   # the collector's capture prefix (line 1 of the prog file)
HL_PROG_LAST=-1 # last percent shown (never goes backwards within one scan)
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)
F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

SEC_ONLY=0  # f: only the security checks on the overview
SHOW_HID=0  # p: also rows that are off, not applicable or hidden
LAST_SCAN=0 # $SECONDS of the last scan start (auto-refresh)
LAST_REC=0  # epoch of the last history line this session wrote
REC_FORCE=0 # the next evaluation is recorded whatever the 5-minute rule says
WAS_SCAN=0  # a scan was running when the TUI was left (term_open stops it)
RET_SCAN="" # what on_return rescans: "" nothing, "full", or check ids
RET_CUS=""
SELK=""
SPARK_VALS=""
V_ROWS=("Scheduled check" "Interval" "Notify hook" "Last recorded run" "Run the check now" "Last report" "Message rules" "Digest" "Heartbeat" "Prometheus file")
IX_WIN=100 # the maintenance windows, below them
HB_SHOW="" HB_LAST="" # the heartbeat address (masked), "epoch|curl code" of the last one
# Row index ranges on the CHECKS and CUSTOM sheets (one list, several kinds).
IX_OVER=1000
IX_MUTE=2000
IX_BAD=3000
IX_CAT=10000

# --- Job control ----------------------------------------------------------------
HL_SCAN_FD=0 HL_SCAN_FILE="" HL_SCAN_PART=""
HL_SCAN_N=0 HL_SCAN_APPLIED=0 # the live reader's fd 9 position over $BG_OUT.part

hl_scan_close() { # close the live reader of the running collector's output
	((HL_SCAN_FD)) && exec 9<&-
	HL_SCAN_FD=0 HL_SCAN_PART=""
	return 0
}

hl_scan_feed() { # apply the complete lines appended since the last tick; 0 when new ones came
	# One pass over only the new bytes: the fd keeps its position, and a
	# last line without its newline is carried to the next tick (disk's
	# progress() pattern). A read at EOF of a regular file returns at once.
	local line ch=1
	while IFS= read -r -u 9 line; do
		[[ -n $HL_SCAN_PART ]] && line="$HL_SCAN_PART$line" && HL_SCAN_PART=""
		HL_SCAN_N=$((HL_SCAN_N + 1))
		HL_SCAN_APPLIED=1
		hl_apply_line "$line"
		ch=0
	done
	[[ -n $line ]] && HL_SCAN_PART="$HL_SCAN_PART$line"
	return $ch
}

hl_scan_progress() { # a scan is running: show each finding as its parser prints it
	local f="$BG_OUT.part"
	[[ $JOB == scan && -n $BG_OUT && -r $f ]] || return 1
	if ((! HL_SCAN_FD)) || [[ $HL_SCAN_FILE != "$f" ]]; then
		((HL_SCAN_FD)) && exec 9<&-
		exec 9<"$f" || {
			HL_SCAN_FD=0
			return 1
		}
		HL_SCAN_FD=1 HL_SCAN_FILE=$f HL_SCAN_PART="" HL_SCAN_N=0
		HL_SCAN_APPLIED=0 HL_APPLY_OK=0 HL_APPLY_ONLY="" HL_APPLY_ONLYC=""
	fi
	hl_scan_feed || return 1
	# Evaluate for display only: tui_record (history) waits for the final
	# result in job_collect, so a half-arrived scan writes no history.
	hl_now
	hl_eval
	sel_key
	build_list
	sel_restore
	LOADED=1
	return 0
}

hl_scan_finish() { # the scan job ended: drain the live reader, or apply the file whole
	if ((HL_SCAN_APPLIED)); then
		((HL_SCAN_FD)) && hl_scan_feed
		hl_scan_close
		((HL_APPLY_OK))
		return
	fi
	hl_scan_close
	hl_apply <"$BG_OUT"
}

start_scan() { # [toast when finished] [check ids] [custom names] [busy label]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG=${4:-running the checks…}
	JOB=scan
	LAST_SCAN=$SECONDS
	# The collector child inherits HL_PROG's path and reports its capture
	# prefix + probe count there (hl_prog_add); the busy tick counts the
	# finished .rc files below it. Predetermined path: the child's own TD
	# is created inside hl_collect, so the parent cannot know it up front.
	HL_PROG="${TMPDIR:-/tmp}/cli-toolbox-health.$$.prog"
	HL_PROG_TD=""
	HL_PROG_LAST=-1
	BUSY_PCT=-1
	hl_scan_close
	HL_SCAN_FILE="" HL_SCAN_APPLIED=0
	: >"$HL_PROG" 2>/dev/null
	((UI_ACTIVE)) && render # paint before forking
	bg_start hl_collect "${2:-}" "${3:-}" && return 0
	JOB=""
	HL_PROG=""
	toast "cannot start a background job" "$RE"
}

side_load() { # what the scheduled runs left in state/ (builtins only)
	HB_SHOW="" HB_LAST=""
	td_load "$HL_STATE/told"
	[[ -r $HL_STATE/heartbeat ]] && td_ping_show "$HL_STATE/heartbeat" && HB_SHOW=$TD_SH
	[[ -n $HB_SHOW && -r $HL_STATE/heartbeat.last ]] && IFS= read -r HB_LAST <"$HL_STATE/heartbeat.last"
	return 0
}

live_scan() { # the quiet auto-refresh: never a check that contacts another host
	local i ids="" cus=""
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		((K_NET[i])) || [[ ${K_ID[$i]} == custom || ${K_ID[$i]} == smart || ${K_ID[$i]} == raid || ${K_ID[$i]} == trend ]] || ids+="${ids:+ }${K_ID[$i]}"
	done
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_KIND[$i]} == cmd ]] && ((U_ON[i])) && cus+="${cus:+ }${U_NAME[$i]}"
	done
	[[ -n $cus ]] && ids+=" custom"
	start_scan "" "$ids" "$cus" "live"
}

sheet_idle() { # lib idle tick: a quiet rescan every HL_AUTO seconds
	((HL_AUTO > 0 && LOADED)) || return 1
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB ]] || return 1
	((SECONDS - LAST_SCAN >= HL_AUTO)) || return 1
	live_scan
	return 0
}

hl_prog_update() { # busy tick: percent of this scan's probes that have finished
	# Builtins only (file read + glob + arithmetic): the collector writes
	# "TD\nprobes-started\n" to HL_PROG as it launches each probe, and every
	# probe leaves a .rc file when done. Monotonic within one scan (a fast
	# probe can finish before a later one is even started) and capped at 99
	# until the job itself finishes, so parsing never shows a full bar.
	local l1 l2 f done=0 tot pct
	[[ -n $HL_PROG && $JOB == scan && -r $HL_PROG ]] || return 0
	{
		IFS= read -r l1
		IFS= read -r l2
	} <"$HL_PROG" 2>/dev/null || return 0
	[[ -n $l1 && $l2 == *[0-9]* ]] || return 0
	l2=${l2//[!0-9]/}
	((l2 > 0)) || return 0
	[[ $l1 == "$HL_PROG_TD" ]] || HL_PROG_TD=$l1
	for f in "$HL_PROG_TD"*.rc; do [[ -e $f ]] && done=$((done + 1)); done
	pct=$((done * 100 / l2))
	((pct > 99)) && pct=99
	((pct < HL_PROG_LAST)) && pct=$HL_PROG_LAST
	HL_PROG_LAST=$pct
	BUSY_PCT=$pct
}

sheet_busy_tick() { # lib busy tick: refresh the determinate footer progress
	[[ $JOB == scan ]] && hl_prog_update
}

sel_key() { # remember the selected finding by identity (rows reorder by state)
	SELK=""
	((SHEET == 0)) && sel_gi && ((GI < IX_CAT)) || return 0
	hl_key "${M_ID[$GI]}" "${M_INST[$GI]}"
	SELK=$HKEY
}

sel_restore() {
	local i k
	[[ -n $SELK ]] && ((SHEET == 0)) || return 0
	for ((i = 0; i < COUNT; i++)); do
		k=${F_IDX[$i]}
		((k >= 0 && k < IX_CAT)) || continue
		hl_key "${M_ID[$k]}" "${M_INST[$k]}"
		[[ $HKEY == "$SELK" ]] && SEL=$i && return 0
	done
	return 0
}

tui_record() { # after an evaluation: state changes become events, values join the series
	local i j st found changed=0 v sc
	local -a hit=() hcode=() # history slot and strip code of each recorded finding
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		st=${R_ST[$i]}
		[[ $st == [owcu] ]] || continue
		hl_key "${M_ID[$i]}" "${M_INST[$i]}"
		found=-1
		for ((j = 0; j < ${#H_KEY[@]}; j++)); do
			[[ ${H_KEY[$j]} == "$HKEY" ]] && found=$j && break
		done
		case $st in o) sc=g ;; w) sc=y ;; c) sc=r ;; *) sc=d ;; esac
		if ((found < 0)); then
			hit+=("${#H_KEY[@]}") hcode+=("$sc")
			H_KEY+=("$HKEY") H_SINCE+=("$HL_NOW") H_ST+=("$st") H_VALS+=("${M_VAL[$i]}") H_STR+=("") H_NUM+=("")
			changed=1
			continue
		fi
		hit+=("$found") hcode+=("$sc")
		if [[ ${H_ST[$found]} != "$st" ]]; then
			E_T=("$HL_NOW" ${E_T[@]+"${E_T[@]}"})
			E_KEY=("$HKEY" ${E_KEY[@]+"${E_KEY[@]}"})
			E_FROM=("${H_ST[$found]}" ${E_FROM[@]+"${E_FROM[@]}"})
			E_TO=("$st" ${E_TO[@]+"${E_TO[@]}"})
			E_VAL=("${M_VAL[$i]}" ${E_VAL[@]+"${E_VAL[@]}"})
			H_ST[found]=$st
			H_SINCE[found]=$HL_NOW
			changed=1
		fi
		if [[ -n ${M_VAL[$i]} ]]; then
			# shellcheck disable=SC2086
			set -- ${H_VALS[$found]} ${M_VAL[$i]}
			while (($# > 30)); do shift; done
			H_VALS[found]="$*"
		fi
	done
	# One history line per manual run and per change; a quiet refresh that
	# found nothing new writes at most one every five minutes.
	if ((changed || REC_FORCE || HL_NOW - LAST_REC >= 300)); then
		HL_RUN_AT=$HL_NOW
		if hl_hist_append tui; then
			hl_write_last tui direct
			H_N=$((H_N + 1))
			# The strips grow by one cell per recorded run, as the digest builds them.
			case $HL_WORST in o) sc=g ;; w) sc=y ;; c) sc=r ;; *) sc=d ;; esac
			HL_WSTR+=$sc
			((${#HL_WSTR} > HL_SKEEP)) && HL_WSTR=${HL_WSTR:${#HL_WSTR}-HL_SKEEP}
			for ((i = 0; i < ${#hit[@]}; i++)); do
				j=${hit[$i]}
				v=${H_STR[$j]:-}${hcode[$i]}
				((${#v} > HL_SKEEP)) && v=${v:${#v}-HL_SKEEP}
				H_STR[j]=$v
			done
		fi
		LAST_REC=$HL_NOW
	fi
	REC_FORCE=0
}
job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	if ((rc == 1)); then
		# Still running: show each finding as its parser prints it, so a
		# slow probe no longer leaves the sheet frozen at the first frame.
		[[ $JOB == scan ]] && hl_scan_progress && return 0
		return 1
	fi
	j=$JOB
	JOB=""
	case $j in
	scan)
		HL_PROG=""
		HL_PROG_TD=""
		BUSY_PCT=-1
		sel_key
		LOADED=1
		if ((rc == 0)) && hl_scan_finish; then
			hl_now
			hl_eval
			tui_record
			side_load
			build_list
			sel_restore
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			hl_scan_close
			hl_now
			hl_eval
			build_list
			toast "the checks did not finish — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
st_code() { # state muted -> SC2 (dot code g y r d)
	SC2=d
	(($2)) && return 0
	case $1 in o) SC2=g ;; w) SC2=y ;; c) SC2=r ;; esac
	return 0
}

row_aux() { # metric index -> RA, the value in at most 7 cells
	local v=${M_VAL[$1]} u=n
	RA="?"
	[[ ${R_ST[$1]} == n ]] && RA="-"
	[[ -n $v ]] || return 0
	hl_kidx "${M_ID[$1]}" && u=${K_UNIT[$KI]}
	case $u in
	%) RA="${v}%" ;;
	d)
		RA="${v}d"
		((v >= 99999)) && RA="never"
		;;
	h) RA="${v}h" ;;
	f) if ((v)); then RA="!"; else RA="ok"; fi ;;
	*) RA=$v ;;
	esac
}

lim_short() { # warn crit -> LS ("85/95")
	LS="${1:--}/${2:--}"
}

cat_state() { # catalog index -> CS (on | off | n/a here | net off), CS2 (dot code)
	if [[ ${K_OS[$1]} != *"${HL_OS:0:1}"* ]]; then
		CS="n/a here" CS2=d
	elif ((! C_ON[$1])); then
		CS=off CS2=d
	elif ((K_NET[$1] && ! HL_NET)); then
		CS="net off" CS2=y
	else
		CS=on CS2=g
	fi
}

mute_live() { # mute index -> 0 when it still applies today
	[[ ${MU_UNTIL[$1]} == forever || ! ${MU_UNTIL[$1]} < $HL_ISO ]]
}

custom_metric() { # custom index -> CM (its metric index, -1 when none)
	local i
	CM=-1
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		[[ ${M_ID[$i]} == custom && ${M_INST[$i]} == "${U_NAME[$1]}" ]] && CM=$i && return 0
	done
	return 1
}

sched_row() { # schedule row -> SR_ST / SR_C
	SR_ST="" SR_C=d
	case $1 in
	0)
		case $SCHED_ST in
		on) SR_ST=on SR_C=g ;;
		off) SR_ST=off ;;
		na) SR_ST="no cron" SR_C=y ;;
		nolib) SR_ST="no lib" SR_C=y ;;
		*) SR_ST="…" ;;
		esac
		;;
	1) SR_ST="${HL_EVERY} min" ;;
	2)
		if [[ -z $HL_HOOK ]]; then
			SR_ST=none
		elif [[ $HL_TRUST == ok ]]; then
			SR_ST=set SR_C=g
		else
			SR_ST="unconfirmed" SR_C=y
		fi
		;;
	3)
		if ((HL_RUN_AT > 0)); then
			hl_ago $((HL_NOW - HL_RUN_AT))
			SR_ST="$HA ago"
			st_code "$HL_WORST" 0
			SR_C=$SC2
		else
			SR_ST=never
		fi
		;;
	4) SR_ST="--check" ;;
	5) SR_ST=view ;;
	6) if ((HL_HOLD > 1 || HL_RECOVER || HL_REMIND)); then SR_ST=own; else SR_ST=built-in; fi ;;
	7) if [[ -n $HL_DIGEST ]]; then
		SR_ST=$HL_DIGEST SR_C=g
		[[ -n $HL_HOOK && $HL_TRUST == ok ]] || SR_C=y
	else SR_ST=off; fi ;;
	8) if [[ -z $HB_SHOW ]]; then SR_ST=off; elif [[ -z $HB_LAST ]]; then
		SR_ST=set
	elif [[ ${HB_LAST#*|} == 0 ]]; then
		hl_ago $((HL_NOW - ${HB_LAST%%|*}))
		SR_ST="$HA ago" SR_C=g
	else SR_ST=failed SR_C=r; fi ;;
	9) if [[ -n $HL_PROM ]]; then SR_ST=on SR_C=g; else SR_ST=off; fi ;;
	*) win_state $(($1 - IX_WIN)) ;;
	esac
}

win_state() { # window index -> SR_ST SR_C
	if ((HL_NOW >= WN_TO[$1])); then
		SR_ST=ended SR_C=d
	elif ((HL_NOW < WN_FROM[$1])); then
		SR_ST=planned SR_C=y
	else SR_ST=on SR_C=y; fi
}

win_name() { # window index -> WNM
	WNM="Maintenance: ${WN_WHAT[$1]/#\*/everything}${WN_NOTE[$1]:+ (${WN_NOTE[$1]})}"
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(CHECK STATE VALUE LIMITS:32 SINCE:6:r NOTE:70) ;;
	1) COLH=(CHECK STATE LIMITS "BAD WHEN:26" "CHECKS:70") ;;
	2) COLH=(CHECK STATE KIND EXPECT:16 TIMEOUT:7:r SEVERITY:8 TARGET:60) ;;
	3) COLH=(CHANGE AGO VALUE WHEN:16) ;;
	4) COLH=(ITEM STATE "" "ABOUT:60") ;;
	esac
}

sort_child() { # an override or a mute stays under its check (list_sort)
	((SHEET == 1 && ($1 >= IX_OVER && $1 < IX_BAD)))
}

row_cols() { # item index -> ROWC
	local i=$1 j a="" u=""
	case $SHEET in
	0)
		((i < IX_CAT)) || return 0
		HLM="" HKEY=""
		[[ ${R_ST[i]} == [owc] ]] && hl_limits "$i"
		hl_key "${M_ID[i]}" "${M_INST[i]}"
		for ((j = 0; j < ${#H_KEY[@]}; j++)); do
			[[ ${H_KEY[j]} == "$HKEY" ]] || continue
			hl_ago $((HL_NOW - ${H_SINCE[j]:-$HL_NOW}))
			a=$HA
			break
		done
		ROWC=("$HLM" "$a" "${M_NOTE[i]}")
		;;
	1)
		((i < ${#K_ID[@]})) || return 0
		case ${K_UNIT[i]} in %) u=percent ;; d) u=days ;; h) u=hours ;; f) u="yes / no" ;; *) u=count ;; esac
		a=high
		[[ ${K_DIR[i]} == lo ]] && a=low
		[[ ${K_UNIT[i]} == f ]] && a="the answer is bad" u=""
		ROWC=("$a${u:+ ($u)}" "${K_WHAT[i]}")
		;;
	2)
		((i < ${#U_NAME[@]})) || return 0
		ROWC=("${U_EXP[i]}" "${U_TMO[i]:+${U_TMO[i]}s}" "${U_SEV[i]}" "${U_TGT[i]}")
		;;
	3)
		hl_when "${E_T[i]}"
		ROWC=("$HW")
		;;
	4)
		case $i in
		2) a=$HL_HOOK ;;
		6) rules_text && a=$RULES ;;
		8) a=$HB_SHOW ;;
		9) a=$HL_PROM ;;
		*) ((i >= IX_WIN)) && hl_when "${WN_FROM[i - IX_WIN]}" && a=$HW && hl_when "${WN_TO[i - IX_WIN]}" && a+=" to $HW" ;;
		esac
		ROWC=("$a")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	NHEAD=0
	local i k st nocase=0 shown=0 have=" " w f t key
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	for k in ${ORD[@]+"${ORD[@]}"}; do
		have+="${M_ID[$k]} "
		[[ ${R_ST[$k]} == [nx] ]] || shown=$((shown + 1))
	done
	CNT=("$shown" "$((${#K_ID[@]} - 1))" "${#U_NAME[@]}" "${#E_T[@]}" "")
	case $SHEET in
	0)
		for k in ${ORD[@]+"${ORD[@]}"}; do
			st=${R_ST[$k]}
			[[ $st == [nx] ]] && ((! SHOW_HID)) && continue
			((SEC_ONLY)) && ! sec_id "${M_ID[$k]}" && continue
			hl_label "${M_ID[$k]}" "${M_INST[$k]}"
			hl_word "$st" "${R_MUTE[$k]}"
			st_code "$st" "${R_MUTE[$k]}"
			row_aux "$k"
			add_row "$k" "$HLB" "$SW" "$SC2" "$RA" "$HLB ${M_ID[$k]} $SW ${M_NOTE[$k]}"
		done
		if ((SHOW_HID && LOADED)); then
			for ((i = 0; i < ${#K_ID[@]}; i++)); do
				[[ ${K_ID[$i]} == custom || $have == *" ${K_ID[$i]} "* ]] && continue
				cat_state "$i"
				[[ $CS == on ]] && continue
				((SEC_ONLY)) && ! sec_id "${K_ID[$i]}" && continue
				add_row $((IX_CAT + i)) "${K_TITLE[$i]}" "$CS" d "-" "${K_TITLE[$i]} ${K_ID[$i]} $CS"
			done
		fi
		;;
	1)
		for ((i = 0; i < ${#K_ID[@]}; i++)); do
			if [[ ${K_ID[$i]} != custom ]]; then
				cat_state "$i"
				lim_short "${C_WARN[$i]}" "${C_CRIT[$i]}"
				add_row "$i" "${K_TITLE[$i]}" "$CS" "$CS2" "$LS" "${K_TITLE[$i]} ${K_ID[$i]} $CS"
			fi
			for ((k = 0; k < ${#O_ID[@]}; k++)); do
				[[ ${O_ID[$k]} == "${K_ID[$i]}" ]] || continue
				lim_short "${O_WARN[$k]}" "${O_CRIT[$k]}"
				st=override
				[[ ${O_WARN[$k]} == off ]] && st=hidden LS="-"
				add_row $((IX_OVER + k)) "  > ${O_INST[$k]}" "$st" g "$LS" "${K_TITLE[$i]} ${O_INST[$k]} override"
			done
			for ((k = 0; k < ${#MU_ID[@]}; k++)); do
				[[ ${MU_ID[$k]} == "${K_ID[$i]}" ]] || continue
				t=${MU_INST[$k]}
				[[ $t == "*" ]] && t=all
				if mute_live "$k"; then st=muted f=y; else st=expired f=d; fi
				w=${MU_UNTIL[$k]}
				[[ $w == forever ]] || w=${w:5}
				add_row $((IX_MUTE + k)) "  x $t${MU_NOTE[$k]:+ (${MU_NOTE[$k]})}" "$st" "$f" "$w" "${K_TITLE[$i]} ${MU_INST[$k]} mute ${MU_NOTE[$k]}"
			done
		done
		for ((i = 0; i < ${#BAD_LINE[@]}; i++)); do
			add_row $((IX_BAD + i)) "${BAD_LINE[$i]}" "bad line" r "" "${BAD_LINE[$i]} bad"
		done
		;;
	2)
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			if ((! U_ON[i])); then
				st=off f=d
			elif [[ ${U_KIND[$i]} == notify ]]; then
				st=hook f=g
				[[ $HL_TRUST == ok ]] || f=y
			elif custom_metric "$i"; then
				hl_word "${R_ST[$CM]}" "${R_MUTE[$CM]}"
				st=$SW
				[[ ${R_ST[$CM]} == [wc] ]] && ((! R_MUTE[CM])) && st=failed
				st_code "${R_ST[$CM]}" "${R_MUTE[$CM]}"
				f=$SC2
			else
				st="not run" f=d
			fi
			add_row "$i" "${U_NAME[$i]}" "$st" "$f" "${U_KIND[$i]}" "${U_NAME[$i]} ${U_KIND[$i]} ${U_TGT[$i]} $st"
		done
		for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do
			add_row $((IX_BAD + i)) "${UBAD_LINE[$i]}" "bad line" r "" "${UBAD_LINE[$i]} bad"
		done
		;;
	3)
		for ((i = 0; i < ${#E_T[@]}; i++)); do
			key=${E_KEY[$i]}
			if [[ $key == *:* ]]; then hl_label "${key%%:*}" "${key#*:}"; else hl_label "$key" ""; fi
			hl_word "${E_TO[$i]}" 0
			w=$SW
			hl_word "${E_FROM[$i]}" 0
			st_code "${E_TO[$i]}" 0
			hl_ago $((HL_NOW - ${E_T[$i]:-0}))
			add_row "$i" "$HLB: $SW > $w" "$HA ago" "$SC2" "${E_VAL[$i]}" "$HLB $key $SW $w"
		done
		;;
	4)
		for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
			sched_row "$i"
			add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]}"
		done
		for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
			sched_row $((IX_WIN + i))
			win_name "$i"
			add_row $((IX_WIN + i)) "$WNM" "$SR_ST" "$SR_C" "" "$WNM window"
		done
		;;
	esac
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

# --- Details (fork-free) ------------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=rescan
	sel_gi || return 0
	case $SHEET in
	0)
		PRIM=view
		if ((GI >= IX_CAT)); then
			PRIM="switch on"
		elif [[ ${M_ID[$GI]} == drift ]]; then
			PRIM="show the changes"
		elif hl_book "${M_ID[$GI]}" "${M_INST[$GI]}"; then
			PRIM="runbook or tool"
		elif hl_kidx "${M_ID[$GI]}" && [[ ${K_OWNER[$KI]} != - ]]; then
			PRIM="open ${K_OWNER[$KI]}"
		fi
		;;
	1)
		PRIM=edit
		((GI >= IX_BAD)) && PRIM="edit the file"
		;;
	2)
		PRIM="run now"
		((GI >= IX_BAD)) && PRIM="edit the file"
		((GI < IX_BAD)) && [[ ${U_KIND[$GI]} == notify ]] && PRIM="test"
		;;
	3) PRIM=timeline ;;
	4)
		case $GI in
		0) if [[ $SCHED_ST == on ]]; then PRIM=remove; else PRIM=install; fi ;;
		1 | 2) PRIM=edit ;;
		3 | 5) PRIM="view the report" ;;
		4) PRIM=run ;;
		6 | 7 | 8 | 9) PRIM=edit ;;
		*) PRIM="end it" && win_state $((GI - IX_WIN)) && [[ $SR_ST == ended ]] && PRIM=remove ;;
		esac
		;;
	esac
}

rules_text() { # -> RULES, the message rules in words
	RULES="told at once"
	((HL_HOLD > 1)) && RULES="told after $HL_HOLD runs in a row"
	((HL_RECOVER)) && RULES+=", and when it is fine again"
	((HL_REMIND)) && RULES+=", again every $HL_REMIND h"
	return 0
}

det_rate() { # history key, unit, warn, crit : how often it was ok, and where its number goes
	local days=30 lim=100 w=${3:--} c=${4:--} u=""
	hl_pct "$1"
	((H_FIRST > 0 && HL_NOW - H_FIRST < 30 * 86400)) && days=$(((HL_NOW - H_FIRST) / 86400 + 1))
	if ((days > 7)) && [[ -n $P30 && -n $P7 ]]; then
		det_field ok "$P7 in 7d · $P30 in ${days}d ($N30 runs)"
	elif [[ -n $P30 ]]; then det_field ok "$P30 in ${days}d ($N30 runs)"; fi
	case $2 in %) u="%" ;; n) lim="" ;; *) return 0 ;; esac
	if [[ $c =~ ^[0-9]+$ ]]; then lim=$c; elif [[ $w =~ ^[0-9]+$ ]]; then lim=$w; fi
	[[ -n $lim ]] && hl_trend "$NUMS" "$lim" || return 0
	if ((TR_D)); then det_field trend "$TR_S$u a day · $lim$u in ${TR_D}d"; else det_field trend "$TR_S$u a day"; fi
}

det_since() { # history key -> a "since" row, the series for the sparkline and the state strip (HSTR)
	local j
	SPARK_VALS="" HSTR=""
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		[[ ${H_KEY[$j]} == "$1" ]] || continue
		SPARK_VALS=${H_VALS[$j]} HSTR=${H_STR[$j]:-}
		hl_ago $((HL_NOW - ${H_SINCE[$j]:-$HL_NOW}))
		det_field since "$HA in this state"
		return 0
	done
	return 1
}

det_hstrip() { # label codes : a state strip with "b/n not ok" beside it (nothing for an empty strip)
	local c=$2 b=0 i
	[[ -n $c ]] || return 0
	for ((i = 0; i < ${#c}; i++)); do
		[[ ${c:i:1} == [yr] ]] && b=$((b + 1))
	done
	det_strip "$1" "$c" "$b/${#c} not ok"
}

det_inst_bars() { # check id, selected metric index (-1: none) : every instance on one scale
	# The selected instance is drawn in the accent, the others in their state's
	# color; %-checks share a 0-100 scale, the rest the largest value.
	# RA and SC2 are the caller's (det_finding draws its hints with them): kept.
	local id=$1 sel=$2 j mx=0 c v ora=${RA:-} osc=${SC2:-}
	local -a it=()
	hl_kidx "$id" || return 0
	((K_MULTI[KI])) && [[ ${K_UNIT[$KI]} != f ]] || return 0 # a flag (custom) has no scale
	[[ ${K_UNIT[$KI]} == % ]] && mx=100
	for ((j = 0; j < ${#M_ID[@]}; j++)); do
		[[ ${M_ID[$j]} == "$id" && ${R_ST[$j]} != [nx] ]] || continue
		v=${M_VAL[$j]}
		[[ $v =~ ^[0-9]+$ ]] || v=0
		row_aux "$j"
		st_code "${R_ST[$j]}" "${R_MUTE[$j]}"
		c=$SC2
		((j == sel)) && c=a
		it+=("${M_INST[$j]:-$id}|$v|$RA|$c")
	done
	RA=$ora SC2=$osc
	((${#it[@]} > 1)) || return 0
	det_sub "instances"
	det_bars "$mx" "${it[@]}"
}

det_finding() { # metric index
	local k=$1 id=${M_ID[$1]} max=0 u=""
	hl_label "$id" "${M_INST[$k]}"
	det_head "$HLB"
	hl_word "${R_ST[$k]}" "${R_MUTE[$k]}"
	st_code "${R_ST[$k]}" "${R_MUTE[$k]}"
	det_state "$SC2" "$SW${M_TXT[$k]:+ · ${M_TXT[$k]}}"
	hl_kidx "$id" && u=${K_UNIT[$KI]}
	row_aux "$k"
	if [[ -n $u && -n ${M_VAL[$k]} && ${R_ST[$k]} != n ]]; then
		case $u in
		%) det_meter_row usage "${M_VAL[$k]}" "$RA" "$SC2" ;;
		d | h | n)
			if [[ ${R_W[$k]:--} != - || ${R_C[$k]:--} != - ]]; then
				hl_ruler_max "${M_VAL[$k]}" "${R_W[$k]:--}" "${R_C[$k]:--}"
				det_ruler_row scale "${M_VAL[$k]}" "${R_W[$k]:--}" "${R_C[$k]:--}" "$RM" "$RA" "$SC2"
			fi
			;;
		esac
	fi
	if [[ -n $u && ${R_ST[$k]} == [owc] ]]; then
		hl_limits "$k"
		det_field limits "$HLM"
	fi
	hl_key "$id" "${M_INST[$k]}"
	det_since "$HKEY"
	if [[ -n $SPARK_VALS && $u != f ]]; then
		[[ $u == % ]] && max=100
		[[ $SPARK_VALS == *-* ]] || det_spark_row history SPARK_VALS "$RA" "$max"
	fi
	det_hstrip states "$HSTR"
	det_rate "$HKEY" "$u" "${R_W[$k]:-}" "${R_C[$k]:-}"
	hl_msg_state "$HKEY" "$id"
	[[ -n $MSG_T ]] && det_field message "$MSG_T"
	hl_book "$id" "${M_INST[$k]}" && det_field runbook "$BOOK"
	if ((R_MUTE[k])) && hl_muted "$id" "${M_INST[$k]}"; then
		hl_word "${R_ST[$k]}" 0
		det_field muted "until ${MU_UNTIL[$MN]} (is: $SW)${MU_NOTE[$MN]:+ — ${MU_NOTE[$MN]}}"
	fi
	det_inst_bars "$id" "$k"
	DL+=("")
	dl_wrap "$TX" "${M_NOTE[$k]}"
	if [[ $id == custom ]]; then
		custom_idx "${M_INST[$k]}" && det_long "${U_KIND[$CI2]}" "${U_TGT[$CI2]}" 2
	else
		DL+=("")
		if [[ -n $u ]]; then
			dl_wrap "$DI" "${K_WHAT[$KI]}"
			[[ ${R_ST[$k]} == [wcu] ]] && dl_wrap "$MU" "${K_ADV[$KI]}"
		fi
	fi
	cta_mark
	prim_label
	dl_cta "$SC2" "$SW" "$PRIM"
	if ((R_MUTE[k])); then
		dl_keys "R|re-run" "m|unmute" "e|limits" "t|off" "v|view" "B|runbook"
	else
		dl_keys "R|re-run" "m|mute" "e|limits" "t|off" "v|view" "B|runbook"
	fi
}

custom_idx() { # name -> CI2 (index in U_*); 1 when gone
	local i
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_NAME[$i]} == "$1" ]] && CI2=$i && return 0
	done
	return 1
}

det_check2() { # catalog index (fork-free)
	local i=$1 k n=0 u="" dir=high dw=${K_WARN[$1]} dc=${K_CRIT[$1]}
	local w c v m=0 mx="" dt
	det_head "${K_TITLE[$i]}"
	cat_state "$i"
	det_state "$CS2" "$CS"
	det_field id "${K_ID[$i]}"
	case ${K_UNIT[$i]} in %) u="percent" ;; d) u="days" ;; h) u="hours" ;; f) u="yes / no" ;; *) u="count" ;; esac
	[[ ${K_DIR[$i]} == lo ]] && dir=low
	det_field unit "$u, bad when $dir"
	[[ $HL_OS == windows && ${K_ID[$i]} == load ]] && dw=95 dc=-
	det_field warn "${C_WARN[$i]}  (built-in $dw)"
	det_field crit "${C_CRIT[$i]}  (built-in $dc)"
	if [[ ${K_UNIT[$i]} != f ]]; then
		w=${C_WARN[$i]} c=${C_CRIT[$i]}
		if [[ $w != - || $c != - ]]; then
			v=""
			for ((k = 0; k < ${#M_ID[@]}; k++)); do
				[[ ${M_ID[$k]} == "${K_ID[$i]}" ]] && {
					v=${M_VAL[$k]}
					m=$((m + 1))
				}
			done
			((m == 1)) || v=""
			if [[ ${K_UNIT[$i]} == % ]]; then mx=100; else
				hl_ruler_max "$v" "$w" "$c"
				mx=$RM
			fi
			if [[ -n $v ]]; then
				case ${K_UNIT[$i]} in
				%) dt="$v%" ;;
				d) dt="${v}d" ;;
				h) dt="${v}h" ;;
				*) dt="$v" ;;
				esac
			else
				dt="$w / $c"
			fi
			det_ruler_row scale "$v" "$w" "$c" "$mx" "$dt" d
		fi
	fi
	[[ ${K_OWNER[$i]} != - ]] && det_field owner "the ${K_OWNER[$i]} tool"
	for ((k = 0; k < ${#O_ID[@]}; k++)); do [[ ${O_ID[$k]} == "${K_ID[$i]}" ]] && n=$((n + 1)); done
	((n)) && det_field overrides "$n"
	det_inst_bars "${K_ID[$i]}" -1
	DL+=("")
	dl_wrap "$TX" "${K_WHAT[$i]}"
	dl_wrap "$DI" "${K_ADV[$i]}"
	cta_mark
	dl_cta "$CS2" "$CS" "edit the thresholds"
	if ((K_MULTI[i])); then
		dl_keys "t|on/off" "e|edit" "i|override one" "m|mute" "d|reset"
	else
		dl_keys "t|on/off" "e|edit" "m|mute" "d|reset"
	fi
}

det_override() { # override index
	local k=$1
	hl_kidx "${O_ID[$k]}"
	det_head "${K_TITLE[$KI]} ${O_INST[$k]}"
	if [[ ${O_WARN[$k]} == off ]]; then
		det_state d "hidden"
		dl_wrap "$TX" "This instance is left out of the overview and of --check."
	else
		det_state g "override"
		det_field warn "${O_WARN[$k]:-(as the check: ${C_WARN[$KI]})}"
		det_field crit "${O_CRIT[$k]:-(as the check: ${C_CRIT[$KI]})}"
	fi
	det_field check "${K_ID[$KI]}"
	cta_mark
	dl_cta g "override" "edit"
	dl_keys "e|edit" "d|remove"
}

det_mute() { # mute index
	local k=$1 t
	hl_kidx "${MU_ID[$k]}"
	t=${MU_INST[$k]}
	[[ $t == "*" ]] && t="(every instance)"
	det_head "${K_TITLE[$KI]} $t"
	if mute_live "$k"; then det_state y "muted"; else det_state d "expired"; fi
	det_field until "${MU_UNTIL[$k]}"
	det_field note "${MU_NOTE[$k]:--}"
	DL+=("")
	dl_wrap "$TX" "A muted finding stays on the overview, dimmed, and does not count for the exit code of --check."
	cta_mark
	dl_cta y "muted" "edit"
	dl_keys "e|edit" "d|remove"
}

det_bad() { # line why file
	det_head "line not applied"
	det_state r "$2"
	DL+=("")
	dl_wrap "$TX" "$1"
	DL+=("")
	dl_wrap "$DI" "The tool keeps the line in $3 but never applies it. Fix it in the editor (E) or remove it (d)."
	cta_mark
	dl_cta r "bad line" "edit the file"
	dl_keys "E|edit the file" "d|remove the line"
}

det_custom() { # custom index
	local i=$1 st=off c=d
	det_head "${U_NAME[$i]}"
	if ((! U_ON[i])); then
		det_state d "off"
	elif [[ ${U_KIND[$i]} == notify ]]; then
		if [[ $HL_TRUST == ok ]]; then det_state g "notify hook"; else det_state y "notify hook · not confirmed"; fi
	elif custom_metric "$i"; then
		hl_word "${R_ST[$CM]}" "${R_MUTE[$CM]}"
		st_code "${R_ST[$CM]}" "${R_MUTE[$CM]}"
		det_state "$SC2" "$SW${M_TXT[$CM]:+ · ${M_TXT[$CM]}}"
		st=$SW c=$SC2
	else
		det_state d "not run yet"
	fi
	if custom_metric "$i" && hl_key custom "${U_NAME[$i]}" && det_since "$HKEY" >/dev/null; then
		# The state strip says pass / fail per run; the 0/1 sparkline only stands in without one.
		if [[ -n $HSTR ]]; then
			det_hstrip states "$HSTR"
		elif [[ -n $SPARK_VALS && $SPARK_VALS != *-* ]]; then
			det_spark_row history SPARK_VALS "${SPARK_VALS##* }" 1
		fi
	fi
	det_field kind "${U_KIND[$i]}"
	det_long target "${U_TGT[$i]}" 3
	if [[ ${U_KIND[$i]} != notify ]]; then
		det_field expect "${U_EXP[$i]}"
		det_field timeout "${U_TMO[$i]} s"
		det_field severity "${U_SEV[$i]}"
	fi
	if ((U_ON[i])) && [[ ${U_KIND[$i]} != notify ]] && custom_metric "$i"; then
		DL+=("")
		dl_wrap "$TX" "${M_NOTE[$CM]}"
	fi
	if [[ ${U_KIND[$i]} == notify ]]; then
		DL+=("")
		dl_wrap "$DI" "Gets the report on stdin when a scheduled --check finds a new problem. HEALTH_WORST, HEALTH_NEW and HEALTH_NEW_NAMES are set."
	fi
	if [[ $HL_TRUST == changed ]]; then
		DL+=("")
		dl_wrap "$YE" "custom.conf changed outside this tool: nothing in it runs until you confirm it (T)."
	fi
	cta_mark
	prim_label
	dl_cta "$c" "$st" "$PRIM"
	dl_keys "i|new" "e|edit" "t|on/off" "d|remove" "T|confirm the file" "E|edit the file"
}

det_event() { # event index
	local i=$1 key=${E_KEY[$1]} id=${E_KEY[$1]%%:*} inst="" j w c u="" mx="" ev et sw dir=hi okr=0
	[[ $key == *:* ]] && inst=${key#*:}
	if [[ $key == *:* ]]; then hl_label "${key%%:*}" "${key#*:}"; else hl_label "$key" ""; fi
	det_head "$HLB"
	hl_word "${E_TO[$i]}" 0
	sw=$SW
	st_code "${E_TO[$i]}" 0
	det_state "$SC2" "$sw"
	hl_word "${E_FROM[$i]}" 0
	det_field was "$SW"
	hl_when "${E_T[$i]}"
	hl_ago $((HL_NOW - ${E_T[$i]:-0}))
	det_field when "${HW:-?} ($HA ago)"
	ev=${E_VAL[$i]}
	et=$ev
	if hl_kidx "$id"; then
		u=${K_UNIT[$KI]} dir=${K_DIR[$KI]}
		w=${C_WARN[$KI]} c=${C_CRIT[$KI]}
		for ((j = 0; j < ${#M_ID[@]}; j++)); do
			[[ ${M_ID[$j]} == "$id" && (-z $inst || ${M_INST[$j]} == "$inst") ]] && {
				w=${R_W[$j]:--}
				c=${R_C[$j]:--}
				break
			}
		done
		if [[ -n $ev ]]; then
			case $u in %) et+="%" ;; d) et+="d" ;; h) et+="h" ;; esac
		fi
		[[ $u != f && ($w != - || $c != -) ]] && okr=1
	fi
	if ((okr)) && [[ -n $ev ]]; then
		hl_lim_text "$w" "$c" "$u" "$dir"
		det_field limits "today: $HLM"
		if [[ $u == % ]]; then mx=100; else
			hl_ruler_max "$ev" "$w" "$c"
			mx=$RM
		fi
		det_ruler_row value "$ev" "$w" "$c" "$mx" "$et" "$SC2"
	else
		det_field value "${et:--}"
	fi
	det_since "$key" >/dev/null
	[[ -n $SPARK_VALS && $SPARK_VALS != *-* ]] && det_spark_row history SPARK_VALS "${SPARK_VALS##* }" 0
	det_hstrip states "$HSTR"
	det_rate "$key" "$u" "${w:-}" "${c:-}"
	cta_mark
	dl_cta "$SC2" "$sw" "show this check's timeline"
	dl_keys "v|the last report" "c|clear the history"
}

det_sched() { # schedule row
	local i=$1 el per pct
	if ((i >= IX_WIN)); then
		det_win $((i - IX_WIN))
		return
	fi
	det_head "${V_ROWS[$i]}"
	sched_row "$i"
	det_state "$SR_C" "${SR_ST:--}"
	case $i in
	0)
		det_field tag "$HL_TAG"
		det_field every "$HL_EVERY min"
		if [[ $SCHED_ST == on && ${HL_RUN_AT:-0} -gt 0 && ${HL_EVERY:-0} -gt 0 ]]; then
			el=$((HL_NOW - HL_RUN_AT))
			((el < 0)) && el=0
			per=$((HL_EVERY * 60))
			pct=$((el * 100 / per))
			hl_ago "$el"
			det_meter_row since "$pct" "$HA of every $HL_EVERY min"
		elif [[ $SCHED_ST == on ]]; then
			det_field since "no run recorded yet"
		fi
		DL+=("")
		case $SCHED_ST in
		nolib) dl_wrap "$YE" "Scheduling needs lib/sched.sh: run Health from the toolbox, not from a copy of this folder. You can still put \"run.sh --check --quiet\" into cron yourself." ;;
		na) dl_wrap "$YE" "No crontab (or schtasks) on this machine." ;;
		*) dl_wrap "$TX" "A cron line (Windows: a Task Scheduler task) that runs --check --quiet. Each run is recorded for sheet 04 and --report; the notify hook gets the report when a new problem shows up." ;;
		esac
		;;
	1) dl_wrap "$TX" "Minutes between scheduled runs: 1-59, or 60, 120, 180, 240, 360, 480, 720 or 1440 (a day). Reinstall the schedule after changing it." ;;
	2)
		if [[ -n $HL_HOOK ]]; then det_long command "$HL_HOOK" 3; else dl_wrap "$TX" "No hook: scheduled runs only record their result."; fi
		DL+=("")
		dl_wrap "$DI" "Your own command, kept in custom.conf (kind notify). It gets the plain report on stdin, e.g.  mail -s health you@example.com"
		;;
	3)
		hl_summary
		det_field result "$HSUM"
		hl_when "$HL_RUN_AT"
		det_field when "${HW:--}"
		if [[ ${HL_RUN_AT:-0} -gt 0 && ${HL_EVERY:-0} -gt 0 ]]; then
			el=$((HL_NOW - HL_RUN_AT))
			((el < 0)) && el=0
			per=$((HL_EVERY * 60))
			pct=$((el * 100 / per))
			hl_ago "$el"
			det_meter_row since "$pct" "$HA of every $HL_EVERY min"
		fi
		det_field runs "$H_N recorded (keeps $HL_HCAP)"
		det_hstrip worst "$HL_WSTR"
		det_sub "last run"
		det_stack checks "ok|$N_OK|g" "warning|$N_WARN|y" "critical|$N_CRIT|r" "unknown|$N_UNK|d" "muted|$N_MUTED|c"
		;;
	4) dl_wrap "$TX" "Runs --check in the open terminal, exactly as the scheduler would (exit 0 ok, 1 warning, 2 critical)." ;;
	5) dl_wrap "$TX" "The report of the last recorded run, as --report prints it (--md Markdown, --html one page, --prom Prometheus)." ;;
	6)
		rules_text
		det_long problem "$RULES" 3
		DL+=("")
		dl_wrap "$TX" "When the notify hook hears of a problem: only after it has lasted some scheduled runs, when it is fine again, and again while it lasts. In a maintenance window (M) nothing is sent; what is still wrong when it ends is told then."
		;;
	7)
		dl_wrap "$TX" "A summary for the notify hook, once a day or a week: what is wrong now, what was not always fine since the last one. The first scheduled run after that time sends it."
		[[ -n $HL_HOOK ]] || dl_wrap "$YE" "It needs a notify hook."
		;;
	8)
		[[ -n $HB_SHOW ]] && det_field address "$HB_SHOW"
		[[ -n $HB_LAST && ${HB_LAST#*|} != 0 ]] && det_field last "failed (curl error ${HB_LAST#*|})"
		DL+=("")
		dl_wrap "$TX" "An address of a monitor elsewhere, asked after every scheduled run that finished, whatever it found. When the calls stop, this machine or its schedule is down, and the monitor says so."
		;;
	9)
		[[ -n $HL_PROM ]] && det_long file "$HL_PROM" 3
		dl_wrap "$TX" "Every state and value for the textfile collector of node_exporter, written after each full run."
		;;
	esac
	cta_mark
	prim_label
	dl_cta "$SR_C" "${SR_ST:-ready}" "$PRIM"
	dl_keys "t|install/remove" "e|edit" "T|test the hook" "v|report" "M|maintenance"
}

det_win() { # window index
	win_name "$1"
	det_head "${WNM%% (*}"
	win_state "$1"
	det_state "$SR_C" "$SR_ST"
	hl_when "${WN_FROM[$1]}"
	det_field from "$HW"
	hl_when "${WN_TO[$1]}"
	det_field until "$HW"
	det_field note "${WN_NOTE[$1]:--}"
	DL+=("")
	dl_wrap "$TX" "No message about it is sent in this time. The sheets, the history and the exit code of --check stay as they are."
	cta_mark
	prim_label
	dl_cta "$SR_C" "$SR_ST" "$PRIM"
	dl_keys "M|new window" "d|remove"
}

det_empty() {
	case $SHEET in
	0)
		if ((! LOADED)); then
			det_head "checking"
			dl_wrap "$TX" "The checks run in the background; rows fill in as soon as they answer."
		else
			det_head "nothing to show"
			dl_wrap "$TX" "No finding matches. Esc clears the search; f switches the security filter; p shows rows that are off or not applicable."
		fi
		;;
	2)
		det_head "your own checks"
		dl_wrap "$TX" "Add a command, an HTTP, TCP or TLS probe with i. Commands are shown in full before they are saved; a custom.conf edited elsewhere asks before it runs."
		cta_mark
		dl_keys "i|new check" "E|edit custom.conf"
		;;
	3)
		det_head "no changes yet"
		dl_wrap "$TX" "Every run is recorded; when a check changes state (ok to warn, warn to ok, …) it shows up here with the time."
		;;
	*)
		det_head "nothing here"
		[[ -n $QUERY ]] && dl_wrap "$TX" "Nothing matches the search — Esc clears it."
		;;
	esac
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0)
		if ((GI >= IX_CAT)); then det_check2 $((GI - IX_CAT)); else det_finding "$GI"; fi
		;;
	1)
		if ((GI >= IX_BAD)); then
			det_bad "${BAD_LINE[$((GI - IX_BAD))]}" "${BAD_WHY[$((GI - IX_BAD))]}" checks.conf
		elif ((GI >= IX_MUTE)); then
			det_mute $((GI - IX_MUTE))
		elif ((GI >= IX_OVER)); then
			det_override $((GI - IX_OVER))
		else
			det_check2 "$GI"
		fi
		;;
	2)
		if ((GI >= IX_BAD)); then
			det_bad "${UBAD_LINE[$((GI - IX_BAD))]}" "${UBAD_WHY[$((GI - IX_BAD))]}" custom.conf
		else
			det_custom "$GI"
		fi
		;;
	3) det_event "$GI" ;;
	4) det_sched "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0)
		KK=("R|re-run" "m|mute" "e|limits" "t|on/off" "v|view" "M|maintenance" "B|runbook" "O|tool" "N|network" "A|auto" "f|security" "p|hidden")
		sel_gi && ((GI < IX_CAT)) && [[ ${M_ID[$GI]} == drift ]] && KK=("a|accept" "${KK[@]}")
		;;
	1) KK=("t|on/off" "e|edit" "i|override" "m|mute" "d|remove" "B|runbook" "E|file") ;;
	2) KK=("i|new" "e|edit" "t|on/off" "d|remove" "T|confirm" "E|file" "v|view") ;;
	3) KK=("v|report" "c|clear") ;;
	4) KK=("t|install/remove" "e|edit" "M|maintenance" "d|remove" "T|test hook" "v|report") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 2 | 3)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} warn  ${R}${RE}●${R}${DI} critical  ${R}${DI}○ unknown / muted${R}"
		ST_P="  ● ok  ● warn  ● critical  ○ unknown / muted"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} on  ${R}${YE}●${R}${DI} muted / net off  ${R}${RE}●${R}${DI} bad line  ${R}${DI}○ off${R}"
		ST_P="  ● on  ● muted / net off  ● bad line  ○ off"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} on  ${R}${YE}●${R}${DI} attention  ${R}${DI}○ off${R}"
		ST_P="  ● on  ● attention  ○ off"
		;;
	esac
}

sheet_counts() {
	local w=shown
	((SHEET == 0 && SEC_ONLY)) && w="security"
	CNP="$((COUNT - NHEAD)) $w  ·  $((N_CRIT + N_WARN)) problems"
}

hl_maint() { # -> HW, the end of the longest window that is on ; 1 = none
	local i e=0
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		((WN_FROM[i] <= HL_NOW && HL_NOW < WN_TO[i] && WN_TO[i] > e)) && e=${WN_TO[i]}
	done
	((e)) || return 1
	hl_when "$e"
	((e - HL_NOW < 72000)) && HW=${HW#* }
	return 0
}

header_right2() { # cols -> H2 / H2P
	local w c tail
	tail="auto ${HL_AUTO}s"
	((HL_AUTO)) || tail="auto off"
	if ((HL_NET)); then tail+="  ·  net on"; else tail+="  ·  net off"; fi
	hl_maint && tail="maintenance until $HW  ·  $tail"
	if ((! LOADED)); then
		H2P="checking …  ·  $tail"
		H2="${DI}${H2P}${R}"
		return
	fi
	case $HL_WORST in
	c) w="$N_CRIT critical" c=$RE ;;
	w) w="$N_WARN warning" c=$YE ;;
	*) w="all ok" c=$GR ;;
	esac
	H2P="$w  ·  $tail"
	H2="${c}${w}${R}${DI}  ·  ${tail}${R}"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="running the checks…"
	else
		case $SHEET in
		0) if ((SEC_ONLY)); then EMSG="no security finding — f shows every check"; else EMSG="nothing here"; fi ;;
		2) EMSG="no custom checks — i adds one" ;;
		3) EMSG="no state change recorded yet" ;;
		*) EMSG="nothing here" ;;
		esac
	fi
}

on_return() {
	local r=$RET_SCAN c=$RET_CUS
	RET_SCAN="" RET_CUS=""
	hl_now
	hl_eval
	build_list
	if [[ $r == full ]] || ((WAS_SCAN)); then
		WAS_SCAN=0
		REC_FORCE=1
		start_scan
	elif [[ -n $r ]]; then
		start_scan "" "$r" "$c" "re-running…"
	fi
}

cmd_label() { # cmd... -> SHOWN, as the user would read it
	local w tag tr
	SHOWN=""
	case $1 in
	sc_cron_put) # tag schedule command
		SHOWN="crontab: add the line  $3 $4 # $2"
		return
		;;
	sc_win_put) # tag tr args...
		tag=$2 tr=$3
		shift 3
		SHOWN="schtasks /Create /F $* /TN $tag /TR $tr"
		return
		;;
	sc_remove)
		sc_backend
		if [[ $SC_BE == schtasks ]]; then SHOWN="schtasks /Delete /F /TN $2"; else SHOWN="crontab: remove the line ending in  # $2"; fi
		return
		;;
	esac
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}

render() { sheet_render; }

draw_help() {
	local -a leave
	if ((HOSTED)); then
		leave=("${B}q${R} / ${B}b${R}          back to the toolbox list"
			"${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else
		leave=("${B}q${R}              quit")
	fi
	BOX=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              run every check again"
		""
		"${A}overview${R}       ${B}Enter${R} open the tool that owns the finding"
		"               ${B}R${R} re-run one check ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}m${R} mute / unmute"
		"               ${B}e${R} thresholds ${DI}·${R} ${B}t${R} check on/off ${DI}·${R} ${B}p${R} hidden rows"
		"               ${B}N${R} network checks ${DI}·${R} ${B}A${R} auto-refresh ${DI}·${R} ${B}f${R} security"
		"               ${B}a${R} accept the changes since the baseline"
		"               ${B}B${R} link a runbook ${DI}·${R} ${B}O${R} open the tool"
		"${A}checks${R}         ${B}t${R} on/off ${DI}·${R} ${B}e${R} thresholds ${DI}·${R} ${B}i${R} override one"
		"               volume / job ${DI}·${R} ${B}m${R} mute ${DI}·${R} ${B}d${R} remove / reset"
		"${A}custom${R}         ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}d${R} remove"
		"               ${B}Enter${R} run now ${DI}·${R} ${B}T${R} confirm custom.conf"
		"${A}history${R}        ${B}Enter${R} timeline ${DI}·${R} ${B}v${R} last report ${DI}·${R} ${B}c${R} clear"
		"${A}schedule${R}       ${B}t${R} install / remove ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}T${R} test the hook"
		"${A}every sheet${R}    ${B}M${R} maintenance window: no message until it ends"
		"${A}files${R}          ${B}E${R} checks.conf / custom.conf in your editor"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch"
		""
	)
	help_box
}

# --- Actions ----------------------------------------------------------------
# Everything that asks a question or runs a program leaves the TUI
# (term_open … term_close). The tool only ever writes its own files
# (checks.conf, custom.conf, state/) and its own cron line / task.
t_open() { # title : term_open, remembering a scan it interrupts
	[[ $JOB == scan ]] && WAS_SCAN=1
	term_open "$1"
}

save_conf_toast() { # ok-message : write checks.conf, toast the result; 1 when it failed
	if hl_save_conf; then
		toast "✔ $1" "$GR"
		return 0
	fi
	toast "✖ $HB" "$RE"
	hl_load_conf
	return 1
}

sel_metric() { # -> MI: the finding behind the selection (overview, custom); 1 when none
	sel_gi || return 1
	case $SHEET in
	0) ((GI < IX_CAT)) && MI=$GI && return 0 ;;
	2) ((GI < IX_BAD)) && custom_metric "$GI" && MI=$CM && return 0 ;;
	esac
	return 1
}

sel_check() { # -> SKI (catalog index) and SIN (instance, "" = the whole check); 1 when none
	SIN=""
	sel_gi || return 1
	case $SHEET in
	0)
		if ((GI >= IX_CAT)); then
			SKI=$((GI - IX_CAT))
		else
			hl_kidx "${M_ID[$GI]}" || return 1
			SKI=$KI SIN=${M_INST[$GI]}
		fi
		;;
	1)
		if ((GI >= IX_BAD)); then
			return 1
		elif ((GI >= IX_MUTE)); then
			hl_kidx "${MU_ID[$((GI - IX_MUTE))]}" || return 1
			SKI=$KI SIN=${MU_INST[$((GI - IX_MUTE))]}
		elif ((GI >= IX_OVER)); then
			hl_kidx "${O_ID[$((GI - IX_OVER))]}" || return 1
			SKI=$KI SIN=${O_INST[$((GI - IX_OVER))]}
		else
			SKI=$GI
		fi
		;;
	2)
		((GI < IX_BAD)) || return 1
		hl_kidx custom
		SKI=$KI SIN=${U_NAME[$GI]}
		;;
	*) return 1 ;;
	esac
	return 0
}

drop_metrics() { # id : forget a check's findings (it was switched off)
	local i
	local -a ki=() kn=() kv=() kt=() ko=() kf=()
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		[[ ${M_ID[$i]} == "$1" ]] && continue
		ki+=("${M_ID[$i]}") kn+=("${M_INST[$i]}") kv+=("${M_VAL[$i]}")
		kt+=("${M_TXT[$i]}") ko+=("${M_NOTE[$i]}") kf+=("${M_FLOOR[$i]}")
	done
	M_ID=(${ki[@]+"${ki[@]}"}) M_INST=(${kn[@]+"${kn[@]}"}) M_VAL=(${kv[@]+"${kv[@]}"})
	M_TXT=(${kt[@]+"${kt[@]}"}) M_NOTE=(${ko[@]+"${ko[@]}"}) M_FLOOR=(${kf[@]+"${kf[@]}"})
}

do_rescan() { # r
	action_busy && return 0
	[[ $JOB == scan ]] && {
		toast "the checks are already running" "$YE"
		return 0
	}
	toast "" ""
	hl_load_conf
	hl_load_custom
	REC_FORCE=1
	start_scan "checked"
}

do_rerun() { # R : one check again
	local id cus=""
	action_busy && return 0
	[[ -z $JOB ]] || {
		toast "wait — the checks are running" "$YE"
		return 0
	}
	sel_check || {
		not_here R "re-runs the selected check"
		return 0
	}
	id=${K_ID[$SKI]}
	if ((! C_ON[SKI])); then
		toast "$id is switched off — t turns it on" "$YE"
		return 0
	fi
	[[ $id == custom ]] && cus=$SIN
	start_scan "re-ran ${cus:-$id}" "$id" "$cus" "re-running ${cus:-$id}…"
}

open_tool() { # tool : the owner of a finding; everything is checked again after it
	RET_SCAN=full
	sheet_open_tool "$1" || RET_SCAN=""
}

print_finding() { # metric index : the whole finding, plain
	local k=$1 j n=0 key
	hl_label "${M_ID[$k]}" "${M_INST[$k]}"
	hl_word "${R_ST[$k]}" "${R_MUTE[$k]}"
	hl_kidx "${M_ID[$k]}"
	say "state    $SW"
	say "value    ${M_TXT[$k]:--}"
	if [[ ${R_ST[$k]} == [owc] ]]; then
		hl_limits "$k"
		say "limits   $HLM"
	fi
	say "note     ${M_NOTE[$k]}"
	hl_book "${M_ID[$k]}" "${M_INST[$k]}" && say "runbook  $BOOK  (Enter on the row offers it)"
	if [[ ${M_ID[$k]} == custom ]]; then
		custom_idx "${M_INST[$k]}" && say "${U_KIND[$CI2]}      ${U_TGT[$CI2]}"
	else
		say "what     ${K_WHAT[$KI]}"
		say "do       ${K_ADV[$KI]}"
		[[ ${K_OWNER[$KI]} != - ]] && say "tool     ${K_OWNER[$KI]}  (Enter on the row opens it)"
	fi
	hl_key "${M_ID[$k]}" "${M_INST[$k]}"
	key=$HKEY
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		[[ ${H_KEY[$j]} == "$key" ]] || continue
		hl_when "${H_SINCE[$j]}"
		say "since    ${HW:-?}"
		[[ -n ${H_VALS[$j]} ]] && say "values   ${H_VALS[$j]}"
	done
	print_timeline "$key"
}

print_timeline() { # history key : its state changes, newest first
	local j n=0 a b
	printf '\n'
	for ((j = 0; j < ${#E_T[@]}; j++)); do
		[[ ${E_KEY[$j]} == "$1" ]] || continue
		((n == 0)) && say "state changes (newest first)"
		hl_when "${E_T[$j]}"
		hl_word "${E_FROM[$j]}" 0
		a=$SW
		hl_word "${E_TO[$j]}" 0
		printf '    %-17s %-9s -> %-9s %s\n' "${HW:-?}" "$a" "$SW" "${E_VAL[$j]}"
		n=$((n + 1))
		((n >= 40)) && break
	done
	((n)) || say "no state change recorded for it"
}

do_view() { # v
	local key
	case $SHEET in
	0 | 2)
		if sel_metric; then
			hl_label "${M_ID[$MI]}" "${M_INST[$MI]}"
			t_open "$HLB"
			print_finding "$MI"
			case ${M_ID[$MI]} in updates | updates_sec) cve_list ;; esac
			term_close
		elif ((SHEET == 2)) && sel_gi && ((GI < IX_BAD)); then
			t_open "${U_NAME[$GI]}"
			say "${U_KIND[$GI]}  ${U_TGT[$GI]}"
			say "no result yet — Enter runs it"
			term_close
		else
			not_here v "shows a finding"
		fi
		;;
	3 | 4) do_report ;;
	*) not_here v "shows a finding (sheet 01)" ;;
	esac
}

do_report() { # the last recorded run, as --report prints it
	t_open "Health report (the last recorded run)"
	page hl_cli_report plain
	# hl_cli_report loaded the recorded run into the result arrays: take the
	# live results back with a rescan when they differ in time.
	RET_SCAN=full
	term_close
}

hl_mreport() { REPORT_DIR=$HL_REPORTS "$BASH" "$HL_ROOT/cli.sh" report "$@" </dev/null; }

do_drift() { # Enter on the drift row
	t_open "Changes since the baseline"
	if hl_drift_ok; then page hl_mreport --diff; else say "no baseline yet: a keeps the state of now"; fi
	term_close
}

do_accept() { # a : what is accepted is exactly the state that was shown
	local new old
	if ! { ((SHEET == 0)) && sel_gi && ((GI < IX_CAT)) && [[ ${M_ID[$GI]} == drift ]]; }; then
		not_here a "accepts the changes since the baseline (its row on sheet 01)"
		return 0
	fi
	t_open "Accept this state as the baseline"
	if ! gate "accept the state of now as the baseline"; then
		term_close
		return 0
	fi
	say "reading this machine…"
	new=$(hl_mreport --snapshot 2>/dev/null)
	if [[ ! $new =~ ^[0-9]+-[0-9]+$ ]]; then
		term_close "the report could not be made: toolbox report --snapshot says why" "$RE"
		return 0
	fi
	old=""
	[[ -r $HL_REPORTS/accepted ]] && old=$(<"$HL_REPORTS/accepted")
	if [[ -n $old && -f $HL_REPORTS/$old.json ]]; then
		page hl_mreport --diff "$old" "$new"
	else say "there is no baseline to compare with: toolbox report shows what you accept"; fi
	printf '\n'
	if confirm_yes "  Is this right? Later comparisons start from here. [y/N] "; then
		if hl_mreport --accept "$new" >/dev/null; then
			RET_SCAN=drift
			term_close "baseline accepted" "$GR"
		else term_close "could not save it in $HL_REPORTS" "$RE"; fi
	else
		term_close "kept the old baseline"
	fi
}

do_timeline() { # Enter on a history row
	local key
	sel_gi || return 0
	key=${E_KEY[$GI]}
	if [[ $key == *:* ]]; then hl_label "${key%%:*}" "${key#*:}"; else hl_label "$key" ""; fi
	t_open "Timeline — $HLB"
	print_timeline "$key"
	term_close
}

ask_until() { # var : a mute's end date (YYYY-MM-DD, Nd / Nw from today, forever); 1 = cancelled
	local a n
	while :; do
		ask a "  Until (YYYY-MM-DD, 7d, 2w, forever; empty cancels): "
		case $a in
		"") return 1 ;;
		forever) ;;
		*)
			if [[ $a =~ ^([0-9]{1,4})([dw])$ ]]; then
				n=$((10#${BASH_REMATCH[1]}))
				[[ ${BASH_REMATCH[2]} == w ]] && n=$((n * 7))
				dt_to_iso $((HL_TODAY + n))
				a=$DT
			fi
			if ! hl_date_ok "$a"; then
				say "${YE}not a date${R}"
				continue
			fi
			if [[ $a < $HL_ISO ]]; then
				say "${YE}that day is over${R}"
				continue
			fi
			;;
		esac
		printf -v "$1" '%s' "$a"
		return 0
	done
}

do_mute() { # m : mute a finding (or remove its mute)
	local id inst until note i all=n
	local -a keep=()
	if ((SHEET == 1)) && sel_gi && ((GI >= IX_MUTE && GI < IX_BAD)); then
		do_remove
		return 0
	fi
	sel_check || {
		not_here m "mutes the selected finding"
		return 0
	}
	id=${K_ID[$SKI]} inst=$SIN
	hl_label "$id" "$inst"
	hl_now
	if [[ -n $inst || ${K_MULTI[$SKI]} == 0 ]] && hl_muted "$id" "$inst"; then
		t_open "Unmute — $HLB"
		say "muted until ${MU_UNTIL[$MN]}${MU_NOTE[$MN]:+ — ${MU_NOTE[$MN]}}"
		[[ ${MU_INST[$MN]} == "*" ]] && say "(this mute covers every instance of the check)"
		printf '\n'
		if confirm_yes "  Remove the mute? [y/N] "; then
			mute_del "$MN"
			if hl_save_conf; then term_close "unmuted $HLB" "$GR"; else term_close "$HB" "$RE"; fi
		else
			term_close "kept the mute"
		fi
		return 0
	fi
	t_open "Mute — $HLB"
	say "A muted finding stays visible (dimmed) but does not count: not for the"
	say "worst state, not for the exit code of --check, not for the notify hook."
	printf '\n'
	if ((K_MULTI[SKI])); then
		if [[ -z $inst ]]; then
			all=y
		else
			confirm_yes "  Mute every instance of \"${K_TITLE[$SKI]}\", not only $inst? [y/N] " && all=y
		fi
	fi
	if ! ask_until until; then
		term_close "nothing muted"
		return 0
	fi
	ask note "  Note (why; optional): "
	note=${note//|//}
	[[ $all == y ]] && inst="*"
	[[ -n $inst ]] || inst="*"
	MU_ID+=("$id") MU_INST+=("$inst") MU_UNTIL+=("$until") MU_NOTE+=("$note")
	if hl_save_conf; then
		term_close "muted $HLB until $until" "$GR"
	else
		hl_load_conf
		term_close "$HB" "$RE"
	fi
}

mute_del() { # mute index
	local i
	local -a a=() b=() c=() d=()
	for ((i = 0; i < ${#MU_ID[@]}; i++)); do
		((i == $1)) && continue
		a+=("${MU_ID[$i]}") b+=("${MU_INST[$i]}") c+=("${MU_UNTIL[$i]}") d+=("${MU_NOTE[$i]}")
	done
	MU_ID=(${a[@]+"${a[@]}"}) MU_INST=(${b[@]+"${b[@]}"}) MU_UNTIL=(${c[@]+"${c[@]}"}) MU_NOTE=(${d[@]+"${d[@]}"})
}

over_del() { # override index
	local i
	local -a a=() b=() c=() d=()
	for ((i = 0; i < ${#O_ID[@]}; i++)); do
		((i == $1)) && continue
		a+=("${O_ID[$i]}") b+=("${O_INST[$i]}") c+=("${O_WARN[$i]}") d+=("${O_CRIT[$i]}")
	done
	O_ID=(${a[@]+"${a[@]}"}) O_INST=(${b[@]+"${b[@]}"}) O_WARN=(${c[@]+"${c[@]}"}) O_CRIT=(${d[@]+"${d[@]}"})
}

over_find() { # id inst -> OI (index), 1 when none
	local i
	for ((i = 0; i < ${#O_ID[@]}; i++)); do
		[[ ${O_ID[$i]} == "$1" && ${O_INST[$i]} == "$2" ]] && OI=$i && return 0
	done
	return 1
}

ask_limit() { # var label unit current : a threshold; Enter keeps the current one; 1 = cancelled (three bad answers)
	local a n=0
	while ((n < 3)); do
		ask a "  $2 " "$4"
		if hl_num "$a" "$3"; then
			printf -v "$1" '%s' "$HN"
			return 0
		fi
		case $3 in
		%) say "${YE}a percentage (0-1000), or - for never${R}" ;;
		d) say "${YE}days: 14, 14d, 2w — or - for never${R}" ;;
		h) say "${YE}hours: 48, 36h, 2d, 1w — or - for never${R}" ;;
		*) say "${YE}a whole number, or - for never${R}" ;;
		esac
		n=$((n + 1))
	done
	return 1
}

ask_thresholds() { # catalog index, current warn, current crit -> AW AC; 1 = cancelled
	local ki=$1 a u=${K_UNIT[$1]} op=">="
	AW=$2 AC=$3
	[[ ${K_DIR[$ki]} == lo ]] && op="<="
	if [[ $u == f ]]; then
		# A yes/no check: the only choice is what a "bad" answer is worth.
		a=warn
		[[ $3 != - ]] && a=crit
		[[ $2 == - && $3 == - ]] && a=never
		ask a "  A bad answer is (warn / crit / never) " "$a"
		case $a in
		warn) AW=1 AC=- ;;
		crit) AW=1 AC=1 ;;
		never) AW=- AC=- ;;
		*)
			say "${YE}warn, crit or never${R}"
			return 1
			;;
		esac
		return 0
	fi
	say "${DI}bad when the value is $op the threshold; - means never${R}"
	ask_limit AW "warn at" "$u" "$2" || return 1
	ask_limit AC "crit at" "$u" "$3" || return 1
	if [[ $AW != - && $AC != - ]]; then
		if [[ $op == ">=" ]] && ((AC < AW)); then
			say "${YE}crit ($AC) is below warn ($AW): every warning would already be critical${R}"
			confirm_yes "  Keep it like that? [y/N] " || return 1
		elif [[ $op == "<=" ]] && ((AC > AW)); then
			say "${YE}crit ($AC) is above warn ($AW): every warning would already be critical${R}"
			confirm_yes "  Keep it like that? [y/N] " || return 1
		fi
	fi
	return 0
}

do_edit() { # e / Enter : thresholds (sheets 01, 02), a custom check, a schedule row
	local id inst one=n i
	case $SHEET in
	2)
		custom_form edit
		return 0
		;;
	4)
		sched_edit
		return 0
		;;
	3)
		not_here e "edits thresholds (sheets 01 and 02)"
		return 0
		;;
	esac
	if ((SHEET == 1)) && sel_gi && ((GI >= IX_BAD)); then
		do_editfile
		return 0
	fi
	if ((SHEET == 1)) && sel_gi && ((GI >= IX_MUTE)); then
		i=$((GI - IX_MUTE))
		t_open "Mute — ${MU_ID[$i]} ${MU_INST[$i]}"
		say "until ${MU_UNTIL[$i]}${MU_NOTE[$i]:+ — ${MU_NOTE[$i]}}"
		hl_now
		if ask_until inst; then
			MU_UNTIL[i]=$inst
			ask id "  Note " "${MU_NOTE[$i]}"
			MU_NOTE[i]=${id//|//}
			if hl_save_conf; then term_close "mute changed" "$GR"; else term_close "$HB" "$RE"; fi
		else
			term_close "unchanged"
		fi
		return 0
	fi
	sel_check || {
		not_here e "edits the selected check's thresholds"
		return 0
	}
	id=${K_ID[$SKI]} inst=$SIN
	if [[ $id == custom ]]; then
		toast "a custom check has a severity, not thresholds — edit it on sheet 03" "$YE"
		return 0
	fi
	hl_label "$id" "$inst"
	t_open "Thresholds — $HLB"
	say "${K_WHAT[$SKI]}"
	printf '\n'
	if [[ -n $inst ]]; then
		if over_find "$id" "$inst"; then
			one=y
		elif confirm_yes "  Only for $inst (an override)? No = for the whole check. [y/N] "; then
			one=y
		fi
	fi
	if [[ $one == y ]]; then
		hl_thresh "$SKI" "$inst"
		[[ $THW == off ]] && THW=${C_WARN[$SKI]}
		if ask_thresholds "$SKI" "$THW" "$THC"; then
			over_find "$id" "$inst" && over_del "$OI"
			O_ID+=("$id") O_INST+=("$inst") O_WARN+=("$AW") O_CRIT+=("$AC")
			if hl_save_conf; then term_close "override saved for $HLB" "$GR"; else
				hl_load_conf
				term_close "$HB" "$RE"
			fi
		else
			term_close "unchanged"
		fi
		return 0
	fi
	if ask_thresholds "$SKI" "${C_WARN[$SKI]}" "${C_CRIT[$SKI]}"; then
		C_WARN[SKI]=$AW
		C_CRIT[SKI]=$AC
		if hl_save_conf; then term_close "thresholds saved for ${K_TITLE[$SKI]}" "$GR"; else
			hl_load_conf
			term_close "$HB" "$RE"
		fi
	else
		term_close "unchanged"
	fi
}

do_toggle() { # t : a check on/off, a custom check on/off, the schedule
	local id
	case $SHEET in
	4)
		sched_toggle
		return 0
		;;
	3)
		not_here t "switches a check on or off"
		return 0
		;;
	2)
		sel_gi && ((GI < IX_BAD)) || {
			not_here t "switches the selected check on or off"
			return 0
		}
		U_ON[GI]=$((1 - U_ON[GI]))
		local onoff=off
		((U_ON[GI])) && onoff=on
		busy_note "saving custom.conf…" # mv + cksum: forks
		if hl_save_custom; then
			toast "✔ ${U_NAME[$GI]} is $onoff" "$GR"
		else
			toast "✖ $HB" "$RE"
			hl_load_custom
		fi
		((U_ON[GI])) || {
			hl_now
			hl_eval
		}
		build_list
		return 0
		;;
	esac
	sel_check || {
		not_here t "switches the selected check on or off"
		return 0
	}
	id=${K_ID[$SKI]}
	if [[ $id == custom ]]; then
		toast "switch a custom check on or off on sheet 03" "$YE"
		return 0
	fi
	C_ON[SKI]=$((1 - C_ON[SKI]))
	if ((C_ON[SKI])); then
		save_conf_toast "$id is on" || return 0
		build_list
		[[ -z $JOB ]] && start_scan "" "$id" "" "running ${id}…"
	else
		save_conf_toast "$id is off" || return 0
		drop_metrics "$id"
		hl_now
		hl_eval
		build_list
	fi
}

do_new() { # i : an override (sheets 01, 02) or a custom check (03)
	local id inst i n=0 a
	local -a insts=()
	case $SHEET in
	2)
		custom_form new
		return 0
		;;
	3 | 4)
		not_here i "adds an override (02) or a custom check (03)"
		return 0
		;;
	esac
	sel_check || {
		not_here i "adds an override for one instance of the selected check"
		return 0
	}
	id=${K_ID[$SKI]}
	if ((! K_MULTI[SKI])) || [[ $id == custom ]]; then
		toast "${K_TITLE[$SKI]} has one value — e edits its thresholds" "$YE"
		return 0
	fi
	t_open "Override — ${K_TITLE[$SKI]}"
	say "Thresholds for one instance (a volume, a certificate, a backup job),"
	say "or \"off\" to leave it out altogether."
	printf '\n'
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		[[ ${M_ID[$i]} == "$id" && -n ${M_INST[$i]} ]] || continue
		insts+=("${M_INST[$i]}")
		n=$((n + 1))
		printf '  %s%3s%s  %s  %s\n' "$DI" "$n" "$R" "${M_INST[$i]}" "${M_TXT[$i]}"
	done
	ask a "  Number, or the instance's name (empty cancels): "
	if [[ -z $a ]]; then
		term_close "nothing added"
		return 0
	fi
	if [[ $a =~ ^[0-9]+$ ]] && ((10#$a >= 1 && 10#$a <= n)); then inst=${insts[$((10#$a - 1))]}; else inst=${a//|//}; fi
	if confirm_yes "  Leave $inst out of the checks altogether? [y/N] "; then
		AW=off AC=""
	else
		hl_thresh "$SKI" "$inst"
		[[ $THW == off ]] && THW=${C_WARN[$SKI]}
		ask_thresholds "$SKI" "$THW" "$THC" || {
			term_close "nothing added"
			return 0
		}
	fi
	over_find "$id" "$inst" && over_del "$OI"
	O_ID+=("$id") O_INST+=("$inst") O_WARN+=("$AW") O_CRIT+=("$AC")
	if hl_save_conf; then term_close "override saved for $inst" "$GR"; else
		hl_load_conf
		term_close "$HB" "$RE"
	fi
}

do_remove() { # d : an override, a mute, a bad line, a custom check; on a check row: back to built-in
	local i k
	local -a a=() b=()
	sel_gi || {
		not_here d "removes the selected row"
		return 0
	}
	case $SHEET in
	1)
		if ((GI >= IX_BAD)); then
			k=$((GI - IX_BAD))
			t_open "Remove a line of checks.conf"
			say "${BAD_LINE[$k]}"
			say "${DI}(${BAD_WHY[$k]})${R}"
			printf '\n'
			if confirm_yes "  Remove this line from the file? [y/N] "; then
				for ((i = 0; i < ${#BAD_LINE[@]}; i++)); do
					((i == k)) && continue
					a+=("${BAD_LINE[$i]}") b+=("${BAD_WHY[$i]}")
				done
				BAD_LINE=(${a[@]+"${a[@]}"}) BAD_WHY=(${b[@]+"${b[@]}"})
				if hl_save_conf; then term_close "line removed" "$GR"; else
					hl_load_conf
					term_close "$HB" "$RE"
				fi
			else
				term_close "kept"
			fi
		elif ((GI >= IX_MUTE)); then
			k=$((GI - IX_MUTE))
			t_open "Remove a mute"
			say "${MU_ID[$k]} ${MU_INST[$k]} until ${MU_UNTIL[$k]}${MU_NOTE[$k]:+ — ${MU_NOTE[$k]}}"
			printf '\n'
			if confirm_yes "  Remove it? [y/N] "; then
				mute_del "$k"
				if hl_save_conf; then term_close "mute removed" "$GR"; else
					hl_load_conf
					term_close "$HB" "$RE"
				fi
			else
				term_close "kept"
			fi
		elif ((GI >= IX_OVER)); then
			k=$((GI - IX_OVER))
			t_open "Remove an override"
			say "${O_ID[$k]} ${O_INST[$k]}: warn ${O_WARN[$k]:--} crit ${O_CRIT[$k]:--}"
			printf '\n'
			if confirm_yes "  Remove it (the check's own thresholds apply again)? [y/N] "; then
				over_del "$k"
				if hl_save_conf; then term_close "override removed" "$GR"; else
					hl_load_conf
					term_close "$HB" "$RE"
				fi
			else
				term_close "kept"
			fi
		else
			t_open "Reset — ${K_TITLE[$GI]}"
			say "Back to the built-in settings: on, warn ${K_WARN[$GI]}, crit ${K_CRIT[$GI]}."
			say "Overrides and mutes of this check stay."
			printf '\n'
			if confirm_yes "  Reset it? [y/N] "; then
				C_ON[GI]=1
				C_WARN[GI]=${K_WARN[$GI]}
				C_CRIT[GI]=${K_CRIT[$GI]}
				[[ $HL_OS == windows && ${K_ID[$GI]} == load ]] && C_WARN[GI]=95 && C_CRIT[GI]=-
				if hl_save_conf; then term_close "${K_TITLE[$GI]} reset" "$GR"; else
					hl_load_conf
					term_close "$HB" "$RE"
				fi
			else
				term_close "kept"
			fi
		fi
		;;
	2) custom_remove ;;
	4) if ((GI >= IX_WIN)); then win_end $((GI - IX_WIN)); else not_here d "removes a maintenance window here"; fi ;;
	*) not_here d "removes rows on sheets 02, 03 and 05" ;;
	esac
}

# --- Custom checks ---------------------------------------------------------------
custom_gate() { # 0 when custom.conf may be written (it is ours, or there is none)
	[[ $HL_TRUST != changed ]] && return 0
	toast "custom.conf changed outside this tool — confirm it first (T)" "$YE"
	return 1
}

custom_live() { # form hook: what this kind needs
	local f off=0
	[[ $kind == notify ]] && off=1
	for f in exp tmo sev; do form_off "$f" "$off"; done
	FORM_NOTES=()
	case $kind in
	cmd)
		form_note "Your command, run as you."
		form_note "expect: exit=N (default exit=0) · out=TEXT (stdout contains) · re=REGEX"
		;;
	http)
		form_note "Target: a URL. It only runs while network checks are on (N)."
		form_note "expect: status=ok (the default: 2xx/3xx) · status=N · out=TEXT (page contains)"
		;;
	tcp)
		form_note "Target: HOST:PORT. It only runs while network checks are on (N)."
		form_note "expect: open (the default) · closed"
		;;
	tls)
		form_note "Target: HOST:PORT. It only runs while network checks are on (N)."
		form_note "expect: days=N (default days=14), fails when N days or fewer are left"
		;;
	*) form_note "The report hook: your command gets the report on stdin." ;;
	esac
}

custom_check() { # form check: the one parser, on copies of the list without the edited row
	local -a names=(${U_NAME[@]+"${U_NAME[@]}"}) kinds=(${U_KIND[@]+"${U_KIND[@]}"})
	local -a tmos=(${U_TMO[@]+"${U_TMO[@]}"}) sevs=(${U_SEV[@]+"${U_SEV[@]}"})
	local -a U_NAME U_KIND U_EXP U_TMO U_SEV U_TGT U_ON
	U_NAME=(${names[@]+"${names[@]}"}) U_KIND=() U_EXP=() U_TMO=() U_SEV=() U_TGT=() U_ON=()
	((i >= 0)) && U_NAME[i]=""
	[[ $name != *"|"* && $exp != *"|"* ]] || {
		form_bad "$([[ $name == *"|"* ]] && printf name || printf exp)" "no | here"
		return 1
	}
	if [[ $kind == notify ]]; then # its hidden fields: the defaults, or what the hook already had
		exp="" tmo=10 sev=warn
		((i >= 0)) && [[ ${kinds[$i]} == notify ]] && tmo=${tmos[$i]} sev=${sevs[$i]}
	fi
	hl_custom_line "$name|$kind|$exp|$tmo|$sev|$tgt" 1 && return 0
	case $HB in
	*name*) form_bad name "$HB" ;;
	timeout*) form_bad tmo "$HB" ;;
	expect* | exit* | status* | "bad regular"*) form_bad exp "$HB" ;;
	*) form_bad tgt "$HB" ;;
	esac
	return 1
}

custom_form() { # new | edit
	local mode=$1 i=-1 name kind exp tmo sev tgt line
	custom_gate || return 0
	if [[ $mode == edit ]]; then
		sel_gi && ((GI < IX_BAD)) || {
			if sel_gi; then do_editfile; else not_here e "edits the selected check"; fi
			return 0
		}
		i=$GI
		name=${U_NAME[$i]} kind=${U_KIND[$i]} exp=${U_EXP[$i]} tmo=${U_TMO[$i]} sev=${U_SEV[$i]} tgt=${U_TGT[$i]}
		t_open "Edit the custom check $name"
	else
		name="" kind=cmd exp="" tmo=10 sev=warn tgt=""
		t_open "New custom check"
	fi
	form_new
	form_add name name text "$name" "letters, digits, . _ -"
	form_add kind kind pick "$kind" "" "cmd|http|tcp|tls|notify"
	form_add tgt "command / target" text "$tgt"
	form_add exp expect text "$exp" "empty = the kind's default"
	form_add tmo "timeout (s)" text "$tmo" "1-300"
	form_add sev "when it fails" pick "$sev" "" "warn|crit"
	form_run Continue custom_check custom_live || {
		term_close "nothing saved"
		return 0
	}
	line="$name|$kind|$exp|$tmo|$sev|$tgt"
	# Validate through the one parser, against the list without the edited row.
	local -a sn=("${U_NAME[@]+"${U_NAME[@]}"}") sk=("${U_KIND[@]+"${U_KIND[@]}"}") se=("${U_EXP[@]+"${U_EXP[@]}"}")
	local -a st=("${U_TMO[@]+"${U_TMO[@]}"}") ss=("${U_SEV[@]+"${U_SEV[@]}"}") sg=("${U_TGT[@]+"${U_TGT[@]}"}") so=("${U_ON[@]+"${U_ON[@]}"}")
	local on=1
	((i >= 0)) && on=${U_ON[$i]} && U_NAME[i]=""
	if ! hl_custom_line "$line" "$on"; then
		U_NAME=("${sn[@]+"${sn[@]}"}")
		term_close "not saved: $HB" "$RE"
		return 0
	fi
	if ((i >= 0)); then
		# The parser appended the new row: move it into the edited slot.
		local last=$((${#U_NAME[@]} - 1))
		U_NAME[i]=${U_NAME[$last]} U_KIND[i]=${U_KIND[$last]} U_EXP[i]=${U_EXP[$last]} U_TMO[i]=${U_TMO[$last]}
		U_SEV[i]=${U_SEV[$last]} U_TGT[i]=${U_TGT[$last]}
		unset "U_NAME[$last]" "U_KIND[$last]" "U_EXP[$last]" "U_TMO[$last]" "U_SEV[$last]" "U_TGT[$last]" "U_ON[$last]"
	fi
	say "This will be saved and, for cmd and notify, run as you (${USER:-${USERNAME:-?}}):"
	printf '\n    %s%s%s\n\n' "$B" "$line" "$R"
	if confirm_yes "  Save it? [y/N] "; then
		if hl_save_custom; then
			RET_SCAN=custom RET_CUS=$name
			[[ $kind == notify ]] && RET_SCAN="" RET_CUS=""
			term_close "saved $name" "$GR"
		else
			hl_load_custom
			term_close "$HB" "$RE"
		fi
	else
		hl_load_custom
		term_close "nothing saved"
	fi
}

custom_remove() {
	local i k
	custom_gate || return 0
	sel_gi || return 0
	t_open "Remove from custom.conf"
	if ((GI >= IX_BAD)); then
		k=$((GI - IX_BAD))
		say "${UBAD_LINE[$k]}"
		say "${DI}(${UBAD_WHY[$k]})${R}"
	else
		say "${U_NAME[$GI]}  ${U_KIND[$GI]}  ${U_TGT[$GI]}"
	fi
	printf '\n'
	if ! confirm_yes "  Remove it? [y/N] "; then
		term_close "kept"
		return 0
	fi
	local -a a=() b=() c=() d=() e=() f=() g=()
	if ((GI >= IX_BAD)); then
		for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do
			((i == k)) && continue
			a+=("${UBAD_LINE[$i]}") b+=("${UBAD_WHY[$i]}")
		done
		UBAD_LINE=(${a[@]+"${a[@]}"}) UBAD_WHY=(${b[@]+"${b[@]}"})
	else
		drop_custom_metric "${U_NAME[$GI]}"
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			((i == GI)) && continue
			a+=("${U_NAME[$i]}") b+=("${U_KIND[$i]}") c+=("${U_EXP[$i]}") d+=("${U_TMO[$i]}")
			e+=("${U_SEV[$i]}") f+=("${U_TGT[$i]}") g+=("${U_ON[$i]}")
		done
		U_NAME=(${a[@]+"${a[@]}"}) U_KIND=(${b[@]+"${b[@]}"}) U_EXP=(${c[@]+"${c[@]}"}) U_TMO=(${d[@]+"${d[@]}"})
		U_SEV=(${e[@]+"${e[@]}"}) U_TGT=(${f[@]+"${f[@]}"}) U_ON=(${g[@]+"${g[@]}"})
	fi
	if hl_save_custom; then term_close "removed" "$GR"; else
		hl_load_custom
		term_close "$HB" "$RE"
	fi
}

drop_custom_metric() { # name
	local i
	for ((i = 0; i < ${#M_ID[@]}; i++)); do
		[[ ${M_ID[$i]} == custom && ${M_INST[$i]} == "$1" ]] && M_ID[i]="gone"
	done
	drop_metrics gone
}

do_trust() { # T : confirm a custom.conf this tool did not write
	local i n=0
	((SHEET == 2)) || {
		not_here T "confirms custom.conf (sheet 03), tests the notify hook (sheet 05)"
		return 0
	}
	busy_note "reading custom.conf…" # hl_trust_read runs cksum: a fork
	hl_load_custom
	hl_trust_read
	toast "" ""
	case $HL_TRUST in
	none)
		toast "there is no custom.conf yet — i adds a check" "$YE"
		build_list
		return 0
		;;
	ok)
		toast "custom.conf is confirmed as it is" "$GR"
		build_list
		return 0
		;;
	esac
	t_open "Confirm custom.conf"
	say "$HL_CUSTOM"
	say "changed outside this tool. It would run these as you (${USER:-${USERNAME:-?}}):"
	printf '\n'
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_ON[i])) || continue
		printf '  %-7s %-16s %s\n' "${U_KIND[$i]}" "${U_NAME[$i]//[[:cntrl:]]/?}" "${U_TGT[$i]//[[:cntrl:]]/?}"
		n=$((n + 1))
	done
	((n)) || say "(no active line)"
	for ((i = 0; i < ${#UBAD_LINE[@]}; i++)); do
		say "${YE}not applied:${R} ${UBAD_LINE[$i]//[[:cntrl:]]/?}  ${DI}(${UBAD_WHY[$i]//[[:cntrl:]]/?})${R}"
	done
	printf '\n'
	if confirm_yes "  Run them from now on (until the file changes again)? [y/N] "; then
		if hl_trust_write; then
			RET_SCAN=custom
			term_close "custom.conf confirmed" "$GR"
		else
			term_close "cannot write $HL_STATE/custom.trust" "$RE"
		fi
	else
		term_close "not confirmed: its checks stay off"
	fi
}

custom_run() { # Enter on a custom check: run it now, output shown
	local i=$GI n
	n=${U_NAME[$i]}
	if [[ ${U_KIND[$i]} == notify ]]; then
		hook_test
		return 0
	fi
	if [[ $HL_TRUST != ok ]]; then
		toast "custom.conf is not confirmed — press T first" "$YE"
		return 0
	fi
	((U_ON[i])) || {
		toast "$n is off — t turns it on" "$YE"
		return 0
	}
	if [[ ${U_KIND[$i]} != cmd ]] && ((! HL_NET)); then
		toast "network checks are off — N turns them on" "$YE"
		return 0
	fi
	t_open "Run $n now"
	say "${U_KIND[$i]}  ${U_TGT[$i]}"
	say "${DI}expect ${U_EXP[$i]} · timeout ${U_TMO[$i]} s · ${U_SEV[$i]} when it fails${R}"
	printf '\n'
	if [[ ${U_KIND[$i]} == cmd ]]; then
		run_read ut_tmo "${U_TMO[$i]}" bash -c "${U_TGT[$i]}"
	fi
	say "${DI}(the result is evaluated by a re-run of the check)${R}"
	RET_SCAN=custom RET_CUS=$n
	term_close
}

do_editfile() { # E : checks.conf or custom.conf in the editor
	local f=$HL_CONF rc
	((SHEET == 2)) && f=$HL_CUSTOM
	t_open "Edit ${f##*/}"
	gate "edit $f" || {
		term_close
		return
	}
	if [[ ! -e $f ]]; then
		# Start from the documented template rather than an empty file.
		if ((SHEET == 2)); then hl_custom_text >"$f" 2>/dev/null; else hl_conf_text >"$f" 2>/dev/null; fi
		((SHEET == 2)) && hl_trust_write
	fi
	edit_file "$f"
	rc=$?
	hl_load_conf
	hl_load_custom
	hl_trust_read
	case $rc in
	0)
		if ((SHEET == 2)); then
			say "${YE}custom.conf changed: nothing in it runs until you confirm it (T).${R}"
			((${#UBAD_LINE[@]})) && say "${YE}${#UBAD_LINE[@]} line(s) could not be read (shown in coral on the sheet).${R}"
			term_close "custom.conf changed — press T to confirm it" "$YE"
		else
			((${#BAD_LINE[@]})) && say "${YE}${#BAD_LINE[@]} line(s) could not be read and are not applied.${R}"
			RET_SCAN=full
			term_close "checks.conf reloaded" "$GR"
		fi
		;;
	1) term_close "unchanged" ;;
	*) term_close "could not open the editor" "$RE" ;;
	esac
}

do_net() { # N : network checks on / off
	if ((HL_NET)); then
		HL_NET=0
		save_conf_toast "network checks are off" || return 0
		drop_metrics dns
		drop_metrics outbound
		hl_now
		hl_eval
		build_list
		[[ -z $JOB ]] && ((${#U_NAME[@]})) && start_scan "" custom "" "re-running…"
		return 0
	fi
	t_open "Network checks"
	say "Off by default: nothing here contacts another host until you say so."
	say "On, a run (r, --check, the schedule) will:"
	say "  · ask your resolver for $HL_DNS_NAME"
	say "  · open a TCP connection to $HL_OUT"
	say "  · run your http / tcp / tls custom checks"
	[[ $HL_OS == macos ]] && say "  · ask time.apple.com for the clock offset"
	say "${DI}The quiet auto-refresh never runs them.${R}"
	printf '\n'
	if confirm_yes "  Turn network checks on? [y/N] "; then
		HL_NET=1
		if hl_save_conf; then
			RET_SCAN=full
			term_close "network checks are on" "$GR"
		else
			hl_load_conf
			term_close "$HB" "$RE"
		fi
	else
		term_close "network checks stay off"
	fi
}

do_auto() { # A : auto-refresh interval
	case $HL_AUTO in
	0) HL_AUTO=30 ;; 30) HL_AUTO=60 ;; 60) HL_AUTO=300 ;; *) HL_AUTO=0 ;;
	esac
	if ((HL_AUTO)); then save_conf_toast "auto-refresh every ${HL_AUTO}s"; else save_conf_toast "auto-refresh off"; fi
	return 0
}

do_clear() { # c : forget the history
	((SHEET == 3)) || {
		not_here c "clears the history (sheet 04)"
		return 0
	}
	t_open "Clear the history"
	say "$HL_STATE/history  ($H_N runs recorded)"
	say "Sparklines and the \"since\" times start over. The last report stays."
	printf '\n'
	if confirm_yes "  Clear it? [y/N] " && gate "clear $HL_STATE/history"; then
		: >"$HL_STATE/history" 2>/dev/null
		H_N=0 HL_WSTR=""
		H_KEY=() H_SINCE=() H_ST=() H_VALS=() H_STR=()
		E_T=() E_KEY=() E_FROM=() E_TO=() E_VAL=()
		term_close "history cleared" "$GR"
	else
		term_close "kept"
	fi
}

# --- Maintenance windows, what the hook is told, runbooks ------------------------------
conf_close() { # text : save checks.conf and leave the action screen
	local rc=0
	if hl_save_conf; then term_close "$1" "$GR"; else
		[[ $GATE == dry ]] || rc=1
		hl_load_conf
		term_close "${HB:-nothing was changed}" "${HB:+$RE}"
	fi
	cli_done "$rc"
}

to_epoch() { # "YYYY-MM-DD" "HH:MM", local time -> EPO ; 1 = no such time
	EPO=$(date -d "$1 $2:00" +%s 2>/dev/null || date -j -f '%Y-%m-%d %H:%M:%S' "$1 $2:00" +%s 2>/dev/null)
	[[ $EPO =~ ^[0-9]+$ ]]
}

ask_time() { # text base-epoch -> EPO ; 1 = not a time. 2h, now, 22:00 (the next one after base), 2027-01-02 22:00
	local hm='([01]?[0-9]|2[0-3]):([0-5][0-9])' d
	if [[ $1 == now ]]; then
		EPO=$HL_NOW
	elif [[ $1 =~ ^([0-9]{1,4})([mhd])$ ]]; then
		EPO=$((10#${BASH_REMATCH[1]}))
		case ${BASH_REMATCH[2]} in m) EPO=$((EPO * 60)) ;; h) EPO=$((EPO * 3600)) ;; d) EPO=$((EPO * 86400)) ;; esac
		EPO=$((EPO + $2))
	elif [[ $1 =~ ^$hm$ ]]; then
		hl_clock "$2"
		d=$LC_D
		to_epoch "$d" "$1" || return 1
		((EPO > $2)) && return 0
		dt_from_iso "$d" && dt_to_iso $((CIV + 1)) && to_epoch "$DT" "$1"
	elif [[ $1 =~ ^([0-9-]{10})\ $hm$ ]] && hl_date_ok "${BASH_REMATCH[1]}"; then
		to_epoch "${BASH_REMATCH[1]}" "${1#* }"
	else return 1; fi
}

win_check() { # what from until -> WF WT ; 1 = FORM_BAD and FORM_ERR say why
	hl_now
	if ! hl_what_ok "$1"; then
		form_bad what "* for everything, or security and check ids (sheet 02) with commas"
	elif ! ask_time "$2" "$HL_NOW"; then
		form_bad from "now, 2h, 22:00 or 2027-01-02 22:00"
	elif WF=$EPO && ! ask_time "$3" "$WF"; then
		form_bad till "2h, 1d, 06:00 or 2027-01-03 06:00"
	elif WT=$EPO && ((WT <= WF || WT <= HL_NOW)); then
		form_bad till "that is over already"
	elif ((WT - WF > 2678400)); then
		form_bad till "at most 31 days: a forgotten window would hide real trouble"
	else return 0; fi
	return 1
}
win_form() { win_check "${what/#everything/*}" "$from" "$till"; }

win_add() { # what from until note : WF and WT are set ; those that are over go
	local i note=${4//|//}
	local -a a=() b=() c=() d=()
	note=${note//[[:cntrl:]]/ }
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		((WN_TO[i] > HL_NOW)) || continue
		a+=("${WN_WHAT[i]}") b+=("${WN_FROM[i]}") c+=("${WN_TO[i]}") d+=("${WN_NOTE[i]}")
	done
	WN_WHAT=(${a[@]+"${a[@]}"} "$1") WN_FROM=(${b[@]+"${b[@]}"} "$WF") WN_TO=(${c[@]+"${c[@]}"} "$WT") WN_NOTE=(${d[@]+"${d[@]}"} "$note")
	hl_when "$WT"
}

do_window() { # M : a maintenance window
	local what=everything from=now till=2h note=""
	((SHEET < 2)) && sel_check && [[ ${K_ID[SKI]} != custom ]] && what=${K_ID[SKI]}
	t_open "Maintenance window"
	form_new
	form_add what "about" pick everything "" "everything|security$([[ $what == everything ]] || printf '|%s' "$what")"
	form_add from "from" text now "now, 22:00 or 2027-01-02 22:00"
	form_add till "until" text 2h "30m, 2h, 1d after its start; 06:00; 2027-01-03 06:00"
	form_add note "note" text "" "why; optional"
	form_note "No message is sent in this time. The states stay on the screen, in the history and in the exit code of --check. What is still wrong at the end is told then. It ends by itself."
	form_run Start win_form || {
		term_close "no window"
		return 0
	}
	win_add "${what/#everything/*}" "$WF" "$WT" "$note" # WF and WT are from the check of the form
	conf_close "maintenance until $HW"
}

win_del() { # index
	local i
	local -a a=() b=() c=() d=()
	for ((i = 0; i < ${#WN_WHAT[@]}; i++)); do
		((i == $1)) && continue
		a+=("${WN_WHAT[i]}") b+=("${WN_FROM[i]}") c+=("${WN_TO[i]}") d+=("${WN_NOTE[i]}")
	done
	WN_WHAT=(${a[@]+"${a[@]}"}) WN_FROM=(${b[@]+"${b[@]}"}) WN_TO=(${c[@]+"${c[@]}"}) WN_NOTE=(${d[@]+"${d[@]}"})
}

win_end() { # index : d / Enter on a window
	win_name "$1"
	win_state "$1"
	t_open "$WNM"
	hl_when "${WN_TO[$1]}"
	say "$SR_ST, until $HW"
	printf '\n'
	if confirm_yes "  Remove it? Messages go out again. [y/N] "; then
		win_del "$1"
		conf_close "window removed"
	else term_close "kept"; fi
}

rules_edit() { # when the hook hears of something
	local hold rec remind
	t_open "What the notify hook is told"
	form_new
	form_add hold "runs in a row" text "$HL_HOLD" "1-20: a state must last this long before it is told"
	form_add rec "tell when fine again" yn "$( ((HL_RECOVER)) && echo y || echo n)"
	form_add remind "remind after (hours)" text "$HL_REMIND" "0-720; 0 = a standing problem is told once"
	form_note "A run is one scheduled check (now every $HL_EVERY min). 1, no and 0 are the built-in rules."
	form_run Save rules_check || {
		term_close "unchanged"
		return 0
	}
	HL_HOLD=$((10#$hold)) HL_REMIND=$((10#$remind)) HL_RECOVER=0
	[[ $rec == y ]] && HL_RECOVER=1
	rules_text
	conf_close "a problem is $RULES"
}
rules_check() {
	[[ $hold =~ ^[0-9]{1,2}$ ]] && ((10#$hold >= 1 && 10#$hold <= 20)) || { form_bad hold "1 to 20" && return 1; }
	[[ $remind =~ ^[0-9]{1,3}$ ]] && ((10#$remind <= 720)) || { form_bad remind "0 to 720" && return 1; }
}

digest_edit() {
	local day at cur=off
	[[ -n $HL_DIGEST ]] && cur=${HL_DIGEST%% *}
	at=${HL_DIGEST##* }
	t_open "Digest"
	form_new
	form_add day "send it" pick "$cur" "" "off|daily|mon|tue|wed|thu|fri|sat|sun"
	form_add at "at" text "${at:-08:00}" "HH:MM; the first scheduled run after it sends the digest"
	form_note "It goes to the notify hook. A channel with min=warn gets it only when something is wrong."
	form_run Save digest_check || {
		term_close "unchanged"
		return 0
	}
	HL_DIGEST=""
	[[ $day == off ]] || HL_DIGEST="$day $at"
	conf_close "digest: ${HL_DIGEST:-off}"
}
digest_check() {
	[[ $day == off || $at =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && return 0
	form_bad at "HH:MM, like 08:00"
	return 1
}

ping_edit() { # the address is a secret: never shown, kept in its own closed file
	local url="" host
	t_open "Heartbeat"
	say "An https address of a monitor elsewhere (healthchecks, Uptime Kuma, …). It is"
	say "asked after every full --check that finished; the monitor alarms when that stops."
	[[ -n $HB_SHOW ]] && say "now: $HB_SHOW"
	say "${DI}It is kept in state/heartbeat, readable by you only, and never shown again.${R}"
	printf '\n'
	ask_secret url "  Address (empty$([[ -n $HB_SHOW ]] && printf ' = choose whether to remove it' || printf ' cancels')): "
	if [[ -z $url ]]; then
		if [[ -n $HB_SHOW ]] && confirm_yes "  Remove the heartbeat? [y/N] "; then
			rm -f -- "$HL_STATE/heartbeat" "$HL_STATE/heartbeat.last"
			side_load
			term_close "heartbeat removed" "$GR"
		else term_close "unchanged"; fi
		return 0
	fi
	host=${url#https://}
	host=${host%%/*}
	if ! td_ping_ok "$url"; then
		term_close "not saved: it must be an https:// address without blanks or quotes" "$RE"
	elif ! confirm_yes "  Ask https://$host/… after every full check? [y/N] "; then
		term_close "unchanged"
	elif gate "save the heartbeat address" && hl_state_dir && td_ping_set "$url" "$HL_STATE/heartbeat"; then
		rm -f -- "$HL_STATE/heartbeat.last"
		side_load
		term_close "heartbeat saved" "$GR"
	else term_close "cannot write $HL_STATE/heartbeat" "$RE"; fi
}

prom_edit() {
	local file
	t_open "Prometheus file"
	form_new
	form_add file "file" text "$HL_PROM" "full path ending in .prom; empty = none"
	form_note "node_exporter reads it with --collector.textfile.directory. /var/lib/prometheus/node-exporter is a common folder; the account of the scheduled check must be able to write there."
	form_run Save prom_check || {
		term_close "unchanged"
		return 0
	}
	HL_PROM=$file
	conf_close "${HL_PROM:+written after every full run: }${HL_PROM:-no Prometheus file}"
}
prom_check() {
	if [[ -z $file ]]; then return 0; fi
	if ! hl_prom_ok "$file"; then
		form_bad file "a full path that ends in .prom"
	elif [[ ! -d ${file%/*} ]]; then
		form_bad file "there is no folder ${file%/*}"
	else return 0; fi
	return 1
}

books() { # -> BOOKS, the names of the runbooks, "|" between them
	local f d=${RUNBOOKS_DIR:-$HL_ROOT/runbooks}
	BOOKS=""
	for f in "$d"/*.md "$d"/examples/*.md; do
		[[ -f $f ]] || continue
		f=${f#"$d/"}
		hl_book_ok "${f%.md}" && BOOKS+="|${f%.md}"
	done
}

do_book() { # B : link a runbook to the selected check
	local id inst name one=n i
	sel_check || {
		not_here B "links a runbook to the selected check"
		return 0
	}
	id=${K_ID[SKI]} inst=$SIN
	[[ $inst == "*" ]] && inst=""
	hl_book "$id" "$inst"
	name=${BOOK:-none}
	hl_label "$id" "$inst"
	t_open "Runbook — $HLB"
	books
	if [[ -z $BOOKS ]]; then
		say "There is no runbook yet: R in the toolbox, or ./cli.sh runbook, makes one."
		term_close "no runbook"
		return 0
	fi
	form_new
	form_add name "runbook" pick "$name" "" "none$BOOKS"
	[[ -n $inst ]] && form_add one "only for $inst" yn y
	form_note "Enter on the finding then offers it. A runbook asks for its own confirmation before it runs anything."
	form_run Save || {
		term_close "unchanged"
		return 0
	}
	[[ $one == y ]] || inst="*"
	local -a a=() b=() c=()
	for ((i = 0; i < ${#BK_ID[@]}; i++)); do
		[[ ${BK_ID[i]} == "$id" && ${BK_INST[i]} == "$inst" ]] && continue
		a+=("${BK_ID[i]}") b+=("${BK_INST[i]}") c+=("${BK_NAME[i]}")
	done
	BK_ID=(${a[@]+"${a[@]}"}) BK_INST=(${b[@]+"${b[@]}"}) BK_NAME=(${c[@]+"${c[@]}"})
	if [[ $name == none ]]; then conf_close "no runbook for $HLB"; else
		BK_ID+=("$id") BK_INST+=("$inst") BK_NAME+=("$name")
		conf_close "runbook $name linked"
	fi
}

do_walk() { # Enter on a finding with a runbook : it is offered, never just run
	local how id=${M_ID[$GI]} name=$BOOK tool="" opts
	hl_kidx "$id" && [[ ${K_OWNER[KI]} != - ]] && tool=${K_OWNER[KI]}
	hl_label "$id" "${M_INST[$GI]}"
	opts="walk the runbook $name|read the runbook${tool:+|open the $tool tool}"
	t_open "$HLB"
	form_new
	form_add how "what now" pick "" "" "$opts"
	form_note "${M_NOTE[$GI]}"
	form_run Continue || {
		term_close
		return 0
	}
	case $how in
	walk*)
		RET_SCAN=$id
		[[ $id == custom ]] && RET_CUS=${M_INST[$GI]}
		run_tty "$BASH" "$HL_ROOT/cli.sh" runbook run "$name"
		term_close
		;;
	read*)
		page "$BASH" "$HL_ROOT/cli.sh" runbook show "$name"
		term_close
		;;
	*)
		TERM_NOWAIT=1
		term_close
		open_tool "$tool"
		;;
	esac
}

cve_list() { # v on the update rows : which holes the pending updates close, from a program that knows
	local cmd="" site="" code="" os=""
	local -a c=()
	[[ $HL_OS == linux && -r /etc/os-release ]] || return 0
	read -r os code <<<"$(. /etc/os-release && printf '%s' "${ID:-} ${VERSION_CODENAME:-}")"
	if [[ $os == debian ]] && command -v debsecan >/dev/null 2>&1; then # its data is Debian's: wrong for Ubuntu
		[[ $code =~ ^[a-z]+$ ]] || code=""
		c=(debsecan --only-fixed --format detail ${code:+--suite "$code"}) site=security-tracker.debian.org
	elif command -v dnf >/dev/null 2>&1; then
		c=(dnf -C -q updateinfo list --with-cve) # from the cache: nothing is downloaded
		[[ $(readlink -f "$(command -v dnf)" 2>/dev/null) == *dnf5* ]] && c=(dnf5 -C -q advisory list --security) # few of Fedora's name a CVE
	elif command -v arch-audit >/dev/null 2>&1; then
		c=(arch-audit --upgradable) site=security.archlinux.org
	else
		[[ $os == debian ]] && say "${DI}debsecan would list the CVEs behind them${R}"
		command -v pacman >/dev/null 2>&1 && say "${DI}arch-audit would list the CVEs behind them${R}"
		return 0
	fi
	cmd_label "${c[@]}"
	printf '\n'
	if [[ -n $site ]]; then
		GATE_READ=1
		confirm_yes "  List the CVEs? $SHOWN downloads them from $site. [y/N] "
		cmd=$?
		GATE_READ=0
		((cmd == 0)) || return 0
	fi
	say "${DI}$SHOWN${R}"
	page cve_run "${c[@]}"
}
cve_run() { # cmd… : in the viewer, at most a minute
	local rc
	ut_tmo 60 "$@" 2>&1
	rc=$?
	((rc == 0)) || printf '\n(exit code %s%s)\n' "$rc" "$([[ $rc == 124 ]] && printf ', no answer within a minute')"
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh) ; no check runs for them
	local i n=0
	hl_os
	hl_now
	hl_load_conf
	FORM_ERR=""
	case $1 in
	window-start) # TIME [WHAT] [NOTE]
		win_check "${3:-*}" now "$2" || {
			cli_bad "$FORM_ERR"
			return 0
		}
		t_open "Maintenance window"
		hl_when "$WT"
		say "about ${3:-*} until $HW${4:+: $4}"
		say "No message is sent in this time; states and exit codes stay as they are."
		if confirm_yes "  Start it? [y/N] "; then
			win_add "${3:-*}" "$WF" "$WT" "${4:-}"
			conf_close "maintenance until $HW"
		else term_close "no window"; fi
		;;
	window-end) # [WHAT]
		for ((i = ${#WN_WHAT[@]} - 1; i >= 0; i--)); do
			[[ -z ${2:-} || ${WN_WHAT[i]} == "$2" ]] && ((WN_FROM[i] <= HL_NOW && HL_NOW < WN_TO[i])) && n=$((n + 1))
		done
		if ((n == 0)); then
			cli_same "no maintenance window${2:+ for $2} is on"
			return 0
		fi
		t_open "End the maintenance"
		if confirm_yes "  End $n window$( ((n > 1)) && printf s)? Messages go out again. [y/N] "; then
			for ((i = ${#WN_WHAT[@]} - 1; i >= 0; i--)); do
				[[ -z ${2:-} || ${WN_WHAT[i]} == "$2" ]] && ((WN_FROM[i] <= HL_NOW && HL_NOW < WN_TO[i])) && win_del "$i"
			done
			conf_close "maintenance ended"
		else term_close "kept"; fi
		;;
	esac
}

# --- Schedule ---------------------------------------------------------------------
sched_expr() { # minutes -> SXP (cron), SXW (schtasks arguments); 1 when not expressible
	local n=$1
	SXP="" SXW=()
	[[ $n =~ ^[0-9]{1,4}$ ]] || return 1
	n=$((10#$n))
	if ((n >= 1 && n < 60)); then
		SXP="*/$n * * * *"
		((n == 1)) && SXP="* * * * *"
		SXW=(/SC MINUTE /MO "$n")
	elif ((n == 60)); then
		SXP="0 * * * *"
		SXW=(/SC HOURLY /MO 1)
	elif ((n > 60 && n < 1440 && n % 60 == 0 && 1440 % n == 0)); then # 2, 3, 4, 6, 8, 12 h: even steps in a day
		SXP="0 */$((n / 60)) * * *"
		SXW=(/SC HOURLY /MO "$((n / 60))")
	elif ((n == 1440)); then
		SXP="0 0 * * *"
		SXW=(/SC DAILY /ST 00:00)
	else
		return 1
	fi
}

sched_put() { # install (or replace) the scheduled --check ; 1 + a printed reason when it cannot
	local -a extra=()
	if ! declare -F sc_cmd >/dev/null; then
		say "${RE}lib/sched.sh is missing — scheduling needs the toolbox.${R}"
		return 1
	fi
	sched_expr "$HL_EVERY" || {
		say "${RE}an interval of $HL_EVERY minutes cannot be scheduled (1-59, or 60, 120, 180, 240, 360, 480, 720 or 1440).${R}"
		return 1
	}
	[[ $HL_CONF != "$SCRIPT_DIR/checks.conf" ]] && extra+=(--conf "$HL_CONF")
	[[ $HL_CUSTOM != "$SCRIPT_DIR/custom.conf" ]] && extra+=(--custom "$HL_CUSTOM")
	[[ $HL_STATE != "$SCRIPT_DIR/state" ]] && extra+=(--state "$HL_STATE")
	gate "schedule the health check every $HL_EVERY min" || return 1
	sc_backend
	case $SC_BE in
	crontab)
		sc_cmd "$SELF_ABS" --check --quiet ${extra[@]+"${extra[@]}"}
		run_shown sc_cron_put "$HL_TAG" "$SXP" "$SC_CRON >/dev/null 2>&1"
		;;
	schtasks)
		hl_state_dir
		if ! sc_win_tr "$HL_STATE/sched-check.sh" "written by the health tool for its Task Scheduler entry" \
			"$SELF_ABS" --check --quiet ${extra[@]+"${extra[@]}"}; then
			say "${RE}the command is too long for Task Scheduler (261 characters) even through a launcher.${R}"
			return 1
		fi
		[[ -n $SC_LAUNCHER ]] && say "${DI}(command too long for Task Scheduler — using $SC_LAUNCHER)${R}"
		run_shown sc_win_put "$HL_TAG" "$SC_WIN" "${SXW[@]}"
		;;
	*)
		say "${RE}no scheduler on this machine (no crontab, no schtasks).${R}"
		return 1
		;;
	esac
}

sched_del() {
	declare -F sc_remove >/dev/null || {
		say "${RE}lib/sched.sh is missing.${R}"
		return 1
	}
	run_shown sc_remove "$HL_TAG"
}

sched_toggle() { # t / Enter on row 0
	if [[ $SCHED_ST == nolib ]] || ! declare -F sc_cmd >/dev/null; then
		toast "scheduling needs lib/sched.sh — run Health from the toolbox" "$YE"
		return 0
	fi
	if [[ $SCHED_ST == on ]]; then
		t_open "Remove the scheduled check"
		sc_where "$HL_TAG"
		say "It lives in $SC_WHERE."
		printf '\n'
		if confirm_yes "  Remove it? [y/N] "; then
			if sched_del; then
				SCHED_ST=off
				term_close "schedule removed" "$GR"
			else
				term_close "could not remove the schedule" "$RE"
			fi
		else
			term_close "kept"
		fi
		return 0
	fi
	t_open "Schedule the health check"
	sc_where "$HL_TAG"
	say "Every $HL_EVERY minutes, in $SC_WHERE:"
	say "  bash ${SELF_ABS} --check --quiet"
	say "Each run is recorded (sheet 04, --report)${HL_HOOK:+; the notify hook gets the report on a new problem}."
	((HL_NET)) && say "${YE}Network checks are on: every scheduled run contacts $HL_DNS_NAME's resolver and $HL_OUT.${R}"
	printf '\n'
	if confirm_yes "  Install it? [y/N] "; then
		if sched_put; then
			SCHED_ST=on
			term_close "scheduled every $HL_EVERY min" "$GR"
		else
			term_close "not scheduled" "$RE"
		fi
	else
		term_close "nothing installed"
	fi
}

sched_edit() { # e / Enter on rows 1, 2 and 6 to 9
	local a i
	sel_gi || return 0
	case $GI in
	1)
		t_open "Interval of the scheduled check"
		ask a "  Minutes between runs (1-59, or 60, 120 … 1440) " "$HL_EVERY"
		if sched_expr "$a"; then
			HL_EVERY=$((10#$a))
			if hl_save_conf; then
				[[ $SCHED_ST == on ]] && say "${YE}The installed schedule still has the old interval: t removes it, t again installs the new one.${R}"
				term_close "interval: $HL_EVERY min" "$GR"
			else
				hl_load_conf
				term_close "$HB" "$RE"
			fi
		else
			term_close "not a usable interval: 1-59, or 60, 120, 180, 240, 360, 480, 720 or 1440" "$YE"
		fi
		;;
	2)
		custom_gate || return 0
		t_open "Notify hook"
		say "Gets the report when a scheduled run finds a new problem."
		local how=command opts="nothing|command"
		if hl_channels; then
			for ((i = 0; i < ${#NT_NAME[@]}; i++)); do opts+="|@${NT_NAME[$i]}"; done
			((${#NT_NAME[@]})) || say "${DI}No channels yet:  ./cli.sh notify add NAME KIND  (ntfy, Slack, ...)${R}"
		else
			say "${YE}channels: $NT_ERR${R}"
		fi
		[[ $HL_HOOK == @* && "|$opts|" == *"|$HL_HOOK|"* ]] && how=$HL_HOOK
		form_new
		form_add how "send it to" pick "$how" "a channel, or a command of yours" "$opts"
		form_run Continue || {
			term_close "unchanged"
			return 0
		}
		case $how in
		nothing) a="" ;;
		@*) a=$how ;;
		*)
			say "The command gets the plain report on stdin; HEALTH_WORST, HEALTH_NEW and"
			say "HEALTH_NEW_NAMES are set.  ${DI}mail -s \"health: \$HEALTH_WORST\" you@example.com${R}"
			printf '\n'
			a=$HL_HOOK
			[[ $a == @* ]] && a=""
			ask a "  Command: " "$a"
			;;
		esac
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			[[ ${U_KIND[$i]} == notify ]] && U_NAME[i]="" # replaced below
		done
		hook_strip
		if [[ -n $a ]]; then
			printf '\n'
			say "This will be saved and run as you (${USER:-${USERNAME:-?}}):"
			printf '\n    %s%s%s\n\n' "$B" "$a" "$R"
			if ! confirm_yes "  Save it? [y/N] "; then
				hl_load_custom
				term_close "unchanged"
				return 0
			fi
			U_NAME+=(notify) U_KIND+=(notify) U_EXP+=("") U_TMO+=(60) U_SEV+=(warn) U_TGT+=("$a") U_ON+=(1)
		fi
		if hl_save_custom; then
			term_close "$([[ -n $a ]] && printf 'notify hook saved' || printf 'notify hook removed')" "$GR"
		else
			hl_load_custom
			term_close "$HB" "$RE"
		fi
		;;
	6) rules_edit ;;
	7) digest_edit ;;
	8) ping_edit ;;
	9) prom_edit ;;
	*) if ((GI >= IX_WIN)); then win_end $((GI - IX_WIN)); else not_here e "edits the interval, the hook or what it is told"; fi ;;
	esac
}

hook_strip() { # drop the rows whose name was blanked
	local i
	local -a a=() b=() c=() d=() e=() f=() g=()
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ -n ${U_NAME[$i]} ]] || continue
		a+=("${U_NAME[$i]}") b+=("${U_KIND[$i]}") c+=("${U_EXP[$i]}") d+=("${U_TMO[$i]}")
		e+=("${U_SEV[$i]}") f+=("${U_TGT[$i]}") g+=("${U_ON[$i]}")
	done
	U_NAME=(${a[@]+"${a[@]}"}) U_KIND=(${b[@]+"${b[@]}"}) U_EXP=(${c[@]+"${c[@]}"}) U_TMO=(${d[@]+"${d[@]}"})
	U_SEV=(${e[@]+"${e[@]}"}) U_TGT=(${f[@]+"${f[@]}"}) U_ON=(${g[@]+"${g[@]}"})
}

hook_test() { # T on 05 : feed the current report to the notify hook, output shown
	if [[ -z $HL_HOOK ]]; then
		toast "no notify hook — set one on sheet 05 (Notify hook, e)" "$YE"
		return 0
	fi
	if [[ $HL_TRUST != ok ]]; then
		toast "custom.conf is not confirmed — press T on sheet 03 first" "$YE"
		return 0
	fi
	t_open "Test the notify hook"
	if [[ $HL_HOOK == @* ]]; then say "The current report goes to the notify channel:"; else say "The current report goes to the stdin of:"; fi
	printf '\n    %s%s%s\n\n' "$B" "$HL_HOOK" "$R"
	if confirm_yes "  Run it now? [y/N] " && gate "run the notify hook"; then
		hl_worst_word
		if [[ $HL_HOOK == @* ]]; then
			if hl_channel "$(hl_report plain)" "" force; then say "${GR}sent${R}"; else say "${RE}not sent: $NT_ERR${R}"; fi
			term_close "hook tested"
			return 0
		fi
		hl_report plain | HEALTH_WORST=$WW HEALTH_NEW=0 HEALTH_NEW_NAMES="" ut_tmo 60 bash -c "$HL_HOOK"
		say "${DI}the hook exited with code ${PIPESTATUS[1]}${R}"
		term_close "hook tested"
	else
		term_close "not run"
	fi
}

sched_run_now() {
	t_open "Run the check now"
	run_read bash "$SELF_ABS" --check --conf "$HL_CONF" --custom "$HL_CUSTOM" --state "$HL_STATE"
	say "${DI}exit code $RC: 0 ok, 1 warning, 2 critical${R}"
	RET_SCAN=full
	term_close
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		case $SHEET in
		2) custom_form new ;;
		*) do_rescan ;;
		esac
		return 0
	fi
	case $SHEET in
	0)
		if ((GI >= IX_CAT)); then
			do_toggle
		elif [[ ${M_ID[$GI]} == drift ]]; then
			do_drift
		elif hl_book "${M_ID[$GI]}" "${M_INST[$GI]}"; then
			do_walk
		elif hl_kidx "${M_ID[$GI]}" && [[ ${K_OWNER[$KI]} != - ]]; then
			open_tool "${K_OWNER[$KI]}"
		else
			do_view
		fi
		;;
	1) do_edit ;;
	2) if ((GI >= IX_BAD)); then do_editfile; else custom_run; fi ;;
	3) do_timeline ;;
	4)
		case $GI in
		0) sched_toggle ;;
		1 | 2) sched_edit ;;
		3 | 5) do_report ;;
		4) sched_run_now ;;
		*) sched_edit ;;
		esac
		;;
	esac
	return 0
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:r) do_rescan ;;
	KEY:R) do_rerun ;;
	KEY:v) do_view ;;
	KEY:m) do_mute ;;
	KEY:t) do_toggle ;;
	KEY:e) do_edit ;;
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
	KEY:E)
		if ((SHEET <= 2)); then do_editfile; else not_here E "edits checks.conf (01, 02) or custom.conf (03)"; fi
		;;
	KEY:T) if ((SHEET == 4)); then hook_test; else do_trust; fi ;;
	KEY:N) do_net ;;
	KEY:A) do_auto ;;
	KEY:M) do_window ;;
	KEY:B) do_book ;;
	KEY:O)
		if sel_check && [[ ${K_OWNER[SKI]} != - ]]; then open_tool "${K_OWNER[SKI]}"; else not_here O "opens the tool of a check"; fi
		;;
	KEY:a) do_accept ;;
	KEY:c) do_clear ;;
	KEY:f)
		if ((SHEET)); then
			not_here f "shows only the security checks (sheet 01)"
			return 0
		fi
		SEC_ONLY=$((1 - SEC_ONLY))
		sel_key
		build_list
		sel_restore
		if ((SEC_ONLY)); then toast "only the security checks — f shows all" "$MU"; else toast "" ""; fi
		;;
	KEY:p)
		SHOW_HID=$((1 - SHOW_HID))
		build_list
		if ((SHOW_HID)); then toast "showing rows that are off or not applicable" "$MU"; else toast "" ""; fi
		;;
	esac
	return 0
}

usage() { # header lines 5-20 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 20)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'health: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'health: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'health: --list, --check and --report still work without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="HEALTH"
	TUI_DWG="HLT-020"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	hl_os
	hl_now
	hl_load_conf
	hl_load_custom
	side_load
	IDLE_EVERY=1

	init_term
	refresh_size
	trap 'bg_cleanup; [[ -n ${HL_PROG:-} ]] && rm -f -- "$HL_PROG" 2>/dev/null; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	hl_eval
	build_list
	REC_FORCE=1
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	HL_MODE=""
	HL_QUIET=0
	HL_MD=plain
	HL_JSON=0
	HL_NAMES=()
	while (($#)); do
		case $1 in
		-h | --help) HL_MODE=help ;;
		-l | --list) HL_MODE=list ;;
		--check) HL_MODE=check ;;
		--report) HL_MODE=report ;;
		--trust) HL_MODE=trust ;;
		--quiet | -q) HL_QUIET=1 ;;
		--md | --html | --prom) HL_MD=${1#--} ;;
		--json) HL_JSON=1 ;;
		--conf | --custom | --state)
			if [[ -z ${2:-} ]]; then
				printf 'health: %s needs a value\n' "$1" >&2
				exit 3
			fi
			case $1 in
			--conf) HL_CONF=$2 ;;
			--custom) HL_CUSTOM=$2 ;;
			--state) HL_STATE=$2 ;;
			esac
			shift
			;;
		-*)
			printf 'health: unknown option %s (see --help)\n' "$1" >&2
			[[ $HL_MODE == check ]] && exit 3 # --check's "unknown"
			exit 2
			;;
		*)
			if [[ -z $HL_MODE && -n ${_TUI_LIB_LOADED:-} ]]; then # an action (tool.conf verbs=)
				act_cli health "$@"
				exit $?
			fi
			HL_NAMES+=("$1")
			;;
		esac
		shift
	done
	((HL_JSON)) && [[ -z $HL_MODE ]] && HL_MODE=list
	if ((${#HL_NAMES[@]})) && [[ $HL_MODE != check && $HL_MODE != help ]]; then
		printf 'health: unknown argument "%s" (see --help)\n' "${HL_NAMES[0]}" >&2
		exit 2
	fi
	[[ -n ${_TUI_LIB_LOADED:-} ]] && load_settings # readonly= counts without the TUI too
	case $HL_MODE in
	help)
		usage
		exit 0
		;;
	list)
		hl_cli_list
		exit $?
		;;
	check)
		hl_cli_check "$HL_QUIET" ${HL_NAMES[@]+"${HL_NAMES[@]}"}
		exit $?
		;;
	report)
		hl_cli_report "$HL_MD"
		exit $?
		;;
	trust)
		hl_cli_trust
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		hl_cli_list
		exit $?
	fi
	main
fi
