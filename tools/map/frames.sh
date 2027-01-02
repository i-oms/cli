# frames.sh — the map tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; no other tool is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="MAP"
	TUI_DWG="MAP-038"
	return 0
}

fr_rows() { # [tools not read]
	local shop long
	shop="0gshop.example.com¦1gresolves to 203.0.113.7, this machine¦1gnginx, /etc/nginx/sites-enabled/shop¦2dport 443: open, allowed by a rule¦1gcertificate shop, 60 days left¦1g→ app → 127.0.0.1:3000¦2gtcp 3000 on 127.0.0.1¦3dreached from: this machine, listens on loopback only¦3gcontainer shop-app (registry.example.com/shop/app:2026.12), PID 812¦4dcompose project shop¦4dcan reach, over a Docker network:¦5gdatabase docker:shop-db · postgres 18.1 · ok¦6yno backup job"
	long="0ga-rather-long-name-of-a-site.日本語.example.com¦1ydoes not resolve¦1r→ [2001:db8:85a3::8a2e:370:7334]:48080, nobody listens there (only on 127.0.0.1)"
	{
		printf 'F|found|5\nF|unread|%s\n' "${1:-0}"
		cat <<EOF
Y|0|site|shop.example.com|nginx|ok|g|127.0.0.1:3000¦container shop-app → postgres¦$shop|
Y|0|site|a-rather-long-name-of-a-site.日本語.example.com|nginx|broken|r|[2001:db8:85a3::8a2e:370:7334]:48080¦¦$long|does not resolve
Y|0|site|static.example.com|nginx|files|g|/srv/www/static/a/deep/folder/with/a/long/path¦¦0gstatic.example.com¦1gfiles in /srv/www/static|
Y|0|site|old.example.com|nginx|disabled|d|127.0.0.1:9999¦¦0dold.example.com (disabled)|
Y|0|site|a-frontend-with-a-long-name (haproxy)|proxy:haproxy|1 of 3 up|r|127.0.0.1:3000, 127.0.0.1:3996, 10.1.2.3:80¦container shop-app¦0ga-frontend-with-a-long-name (haproxy)¦1gshop.example.org: resolves to 203.0.113.7, this machine¦1yblog.example.org: resolves to 198.51.100.9, not this machine¦1ghaproxy, /etc/haproxy/haproxy.cfg¦1g→ haproxy:app → 127.0.0.1:3000¦1r→ haproxy:app → 127.0.0.1:3996, nobody listens there|blog.example.org: resolves to 198.51.100.9, not this machine
Y|1|port|22/tcp|services|network|g|unit ssh.service¦¦0gtcp 22 on 0.0.0.0 ::¦1greached from: network, allowed by a rule¦1gunit ssh.service (sshd), PID 10|
Y|1|port|3000/tcp|docker|network|y|container shop-app¦shop.example.com, 日本語.example.com, a-third-name.example.com · postgres¦0gtcp 3000 on 0.0.0.0¦1yalso reached without the proxy|also reached without the proxy
Y|1|port|48999/udp|ports|not known|d|a-program-with-a-rather-long-name-indeed¦¦0gudp 48999 on 0.0.0.0|
Y|2|group|NOBODY LISTENS BEHIND THE SITE|||h||
Y|2|up|a-rather-long-name-of-a-site.日本語.example.com|nginx|[2001:db8:85a3::8a2e:370:7334]:48080|r|¦¦$long|nobody listens on [2001:db8:85a3::8a2e:370:7334]:48080, only on 127.0.0.1
Y|2|group|REACHED FROM THE NETWORK, NOTHING IN FRONT|||h||
Y|2|expo|5432/tcp|firewall|container shop-db|r|¦¦0gtcp 5432 on 0.0.0.0¦1ydatabase postgres 18.1|a database, reached from the network with nothing in front
Y|2|group|CERTIFICATE NO SITE USES|||h||
Y|2|cert|left|ssl|5 days left|y|¦¦0ycertificate left¦1dfor gone.org www.gone.org|no nginx site uses it
Y|2|group|DATABASE WITHOUT A BACKUP JOB|||h||
Y|2|backup|docker:shop-db|backup|postgres 18.1|y|¦¦0gdatabase docker:shop-db¦1yno backup job|no job of the backup tool saves it
Y|3|src|nginx|nginx|read|g||server blocks and files: 13
Y|3|src|docker|docker|not here|d||docker is not installed
Y|3|src|db|db|timed out|r||it took too long (MAP_TIMEOUT)
Y|3|src|firewall|firewall|needs root|y||the rules can only be read as root, so nothing is said about who reaches a port
EOF
	} >"${TMPDIR:-/tmp}/map-frames.$$"
	scan_apply <"${TMPDIR:-/tmp}/map-frames.$$"
	rm -f -- "${TMPDIR:-/tmp}/map-frames.$$"
}

frames_states() {
	printf '%s\n' sites broken ports orphans sources search noresults help settings empty loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' disabled haproxy portlong exposed unread nosites toast
}

frames_deep() { printf '%s\n' sites orphans help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	case $st in unread) fr_rows 2 ;; *) fr_rows ;; esac
	case $st in
	broken) SEL=1 ;;
	disabled) SEL=3 ;;
	haproxy) SEL=4 ;;
	ports) SHEET=1 SEL=1 ;;
	portlong) SHEET=1 SEL=2 ;;
	orphans) SHEET=2 SEL=1 ;;
	exposed) SHEET=2 SEL=3 ;;
	sources) SHEET=3 SEL=2 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	search) SHEET=1 SEARCHING=1 QUERY="ssh" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) scan_apply </dev/null ;;
	nosites) scan_apply <<<"Y|1|port|22/tcp|ports|network|g|sshd¦¦0gtcp 22|" ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="asking the other tools…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="asking the other tools…" ;;
	toast) TOAST="the firewall tool is not installed beside this one, so nothing was opened" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
