# frames.sh — the fleet tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the host list
# and the results (H| and F| lines, as check_job prints them) are fed to the
# real parsers; nothing here runs ssh or reads the user's hosts.conf.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="FLEET MANAGER"
	TUI_DWG="FLT-039"
	HOSTS_CONF="$SCRATCH/fleet-hosts.conf"
	STATE_FILE="$SCRATCH/fleet-state.conf"
	SSH_CONF="$SCRATCH/fleet-ssh-config"
	return 0
}

fr_fleet_hosts() {
	local n=$((NOW0 + SECONDS))
	cat >"$HOSTS_CONF" <<'EOF'
# name|tags|note
web1|web prod|front, behind the load balancer
web2|web, prod|
database-primary-01.eu-central.example.com|db prod critical-data|the one with a very long name and a long note that has to be cut in the list
backup|storage|日本語のメモ off-site
old-vm||switched off at night
new-box|lab|
not a|name|because of the space
bad@host||
EOF
	cat >"$SSH_CONF" <<'EOF'
# tags: web edge
Host edge-proxy-with-a-rather-long-name.example.com edge
# tags: web prod spare
Host web1
# tags: web
Host *.web
EOF
	cat >"$STATE_FILE" <<EOF
H|web1|ok|$((n - 20))|$((n - 20))|0|0|0|14|Debian GNU/Linux 12 (bookworm)|
H|web2|warn|$((n - 200))|$((n - 200))|0|2|0|12|Alpine Linux v3.22|disk /: 88%, updates: 14
F|web2|warn|disk /: 88% (2.1G free of 20G (ext4))
F|web2|warn|updates: 14
H|database-primary-01.eu-central.example.com|crit|$((n - 9000))|$((n - 9000))|2|1|1|9|Ubuntu 24.04.3 LTS|services: 2, disk /var/lib/postgresql: 97%, load: 9.1 (+1)
F|database-primary-01.eu-central.example.com|crit|services: 2 (postgresql@17-main.service, a-unit-with-a-name-that-is-longer-than-the-pane.service)
F|database-primary-01.eu-central.example.com|crit|disk /var/lib/postgresql: 97%
F|database-primary-01.eu-central.example.com|warn|load: 9.1 (4 cores)
F|database-primary-01.eu-central.example.com|unknown|timesync: no source found
H|backup|unknown|$((n - 500))||0|0|0|0||bash is not installed there
H|old-vm|down|$((n - 60))|$((n - 400000))|0|0|0|0|Debian 11|ssh: connect to host 10.0.0.9 port 22: Connection timed out
EOF
	load_hosts
}

frames_states() {
	printf '%s\n' hosts sshtag sshonly problems down search noresults help settings empty toast busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' noanswer notasked end
}

frames_deep() { printf '%s\n' problems help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_fleet_hosts
	case $st in
	search) SEARCHING=1 QUERY="tag:web" ;;
	sshtag) QUERY="tag:edge" ;;
	sshonly)
		: >"$HOSTS_CONF"
		load_hosts
		;;
	noresults) SEARCHING=1 QUERY="zzzz-no-host" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty)
		: >"$HOSTS_CONF"
		: >"$SSH_CONF"
		load_hosts
		;;
	toast) TOAST="checked: 4 hosts with problems" TOASTC=$YE ;;
	busy) BG_PID=$$ JOB=check BUSY_MSG="asking 6 hosts…" BUSY_PCT=33 ;;
	compact) DENSITY=compact ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	case $st in
	problems) sel_restore database-primary-01.eu-central.example.com ;;
	down) sel_restore old-vm ;;
	noanswer) sel_restore backup ;;
	notasked) sel_restore new-box ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	return 0
}
