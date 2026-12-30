#!/usr/bin/env bash
# ============================================================================
#  NGINX MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Sites, config files, logs and the nginx service from one screen.
#  Sheets 01 sites   02 config   03 logs   04 server (service, test, reload)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: edit · open log · run the server row
#         t enable/disable a site · start/stop the service
#         e edit  v view  L logs  x empty a log file
#         i new site  I import your config file  C copy  n rename  d remove
#         R test + reload  T config test  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    NGINX_BIN, NGINX_CONF override the detected binary and nginx.conf
#  Needs  nginx; sudo for system installs. Every config change is tested
#         (nginx -t) and reloaded only when the test passes.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Nginx Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (a `$(cd "$(dirname …)" && pwd)` costs
# two forks on every start, about a second each on a busy Windows host).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists: from a deleted or closed starting folder the
# shell could not return, so the path is then used as written.
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 sites  1 config  2 logs  3 server
SHEET=0
SEL_MEM=(0 0 0 0)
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
TUI_NAME="Nginx Manager"
SUBTITLE="sites, config, logs, service"
SHEET_FULL=(SITES CONFIG LOGS SERVER)
SHEET_ABBR=(SITE CONF LOGS SRV)
SHEET_COUNTED=(1 1 1 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="edit"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

NGX=pending # pending | ok | missing
NGX_ERR=""
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0)

# What the scan found (scan_apply)
NGINX_BIN=${NGINX_BIN:-}
NVER=""    # 1.27.3
CONF=""    # /etc/nginx/nginx.conf
CD=""      # /etc/nginx
PREFIX=""  # --prefix
PIDF=""    # pid file
SVC=direct # systemd | openrc | brew | windows | direct
RUNNING="" # running | stopped | ""(unknown)
NPID=""
TEST="" # ok | failed | no access | "" (not run)
TEST_MSG=""
LAYOUT=""   # sites-available | conf.d | http.d | servers | main
SITE_DIR="" # where `i` writes a new site

S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
C_KIND=() C_PATH=() C_NAME=() C_KB=()
G_KIND=() G_PATH=() G_KB=()
V_ROWS=("Service" "Reload" "Config test" "Full config" "Version & modules")

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Root ---------------------------------------------------------------------
# System installs (/etc/nginx, /var/log/nginx, the service) need root.
# SUDO is "sudo" only when we are not root and sudo exists; on Windows and
# for Homebrew everything belongs to the user.
# pick_sudo, as_root, writable, w_root and r_root come from lib/tui.sh
# ("Privilege helpers").

svc_needs_root() { # 0 when service commands need root (so they run in the open)
	[[ -n $SUDO ]] || return 1
	case $SVC in brew | windows) return 1 ;; esac
	return 0
}

NC=() # the nginx command line: binary, -c conf (and -p prefix on Windows)
ngx_cmd() {
	NC=("$NGINX_BIN")
	[[ $SVC == windows && -n $PREFIX ]] && NC+=(-p "$PREFIX/")
	[[ -n $CONF ]] && NC+=(-c "$CONF")
}

# --- Background scan ----------------------------------------------------------
# Everything that touches the disk or starts nginx runs here, behind the busy
# spinner (DESIGN.md §5). Output lines for scan_apply (`|`-separated; a `|`
# inside a value is replaced, values never carry one):
#   E|missing|message                  nothing found
#   B|bin|version|conf|prefix|pidfile|svc|layout|sitedir
#   T|ok/failed/no access|message      S|running/stopped/|pid
#   F|kind|state|path|name|names|listen|ssl|roots|proxies|cert|alog|elog|blocks|link|locs|return
#   C|kind|path|name|kb               G|kind|path|kb
P_NAMES="" P_LISTEN="" P_SSL=0 P_ROOT="" P_PROXY="" P_CERT="" P_ALOG="" P_ELOG="" P_BLOCKS=0 P_PID="" P_LOCS=0 P_RET=""

add_word() { # var word : append word to the space-separated list var once
	local cur
	eval "cur=\${$1}"
	case " $cur " in *" $2 "*) return 0 ;; esac
	printf -v "$1" '%s' "${cur:+$cur }$2"
}

first_word() { # text -> FW, its first whitespace-separated word
	FW=${1#"${1%%[![:space:]]*}"}
	FW=${FW%%[[:space:]]*}
}

parse_conf() { # file -> P_* (server names, ports, ssl, roots, proxies, cert, logs, locations)
	local line st
	P_NAMES="" P_LISTEN="" P_SSL=0 P_ROOT="" P_PROXY="" P_CERT="" P_ALOG="" P_ELOG="" P_BLOCKS=0 P_PID="" P_LOCS=0 P_RET=""
	[[ -r $1 ]] || return 1
	set -f # server_name *.example.com must not glob
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%%#*}
		line=${line//|/!}
		# One statement per `;`, and braces end statements too, so a one-line
		# `server { listen 443 ssl; … }` parses like the usual long form.
		line=${line//\{/\{;}
		line=${line//\}/;}
		while [[ -n $line ]]; do
			st=${line%%;*}
			if [[ $st == "$line" ]]; then line=""; else line=${line#*;}; fi
			st=${st#"${st%%[![:space:]]*}"}
			[[ -n $st ]] && parse_stmt "$st"
		done
	done <"$1"
	set +f
	return 0
}

parse_stmt() { # one statement without its `;` -> updates P_*
	local v w
	case $1 in
	server | server[[:space:]{]*)
		[[ $1 =~ ^server[[:space:]]*\{ || $1 == server ]] && P_BLOCKS=$((P_BLOCKS + 1))
		;;
	server_name[[:space:]]*)
		for w in ${1#server_name}; do add_word P_NAMES "$w"; done
		;;
	listen[[:space:]]*)
		v=${1#listen}
		first_word "$v"
		w=${FW##*:}
		[[ -n $w ]] && add_word P_LISTEN "$w"
		case " $v " in *[[:space:]]ssl[[:space:]]* | *[[:space:]]quic[[:space:]]*) P_SSL=1 ;; esac
		[[ $w == 443 ]] && P_SSL=1
		;;
	root[[:space:]]*)
		first_word "${1#root}"
		[[ -n $FW ]] && add_word P_ROOT "$FW"
		;;
	proxy_pass[[:space:]]*)
		first_word "${1#proxy_pass}"
		[[ -n $FW ]] && add_word P_PROXY "$FW"
		;;
	location[[:space:]]*) P_LOCS=$((P_LOCS + 1)) ;;
	return[[:space:]]*)
		# The first redirect target (return 301 https://…), for the pane.
		v=${1#return}
		first_word "$v"
		case $FW in 30[1278])
			v=${v#*"$FW"}
			first_word "$v"
			[[ -z $P_RET && -n $FW ]] && P_RET="$FW"
			;;
		esac
		;;
	ssl_certificate[[:space:]]*)
		first_word "${1#ssl_certificate}"
		[[ -z $P_CERT ]] && P_CERT=$FW
		P_SSL=1
		;;
	access_log[[:space:]]*)
		first_word "${1#access_log}"
		[[ -z $P_ALOG ]] && P_ALOG=$FW
		;;
	error_log[[:space:]]*)
		first_word "${1#error_log}"
		[[ -z $P_ELOG ]] && P_ELOG=$FW
		;;
	pid[[:space:]]*)
		first_word "${1#pid}"
		P_PID=$FW
		;;
	esac
}

# A log path from a directive or -V: absolute, or relative to the prefix.
# Variables, syslog, stderr and "off" are not files.

log_path() { # path -> LP ("" = not a file)
	LP=$1
	case $LP in "" | off | stderr | syslog:* | memory:* | *'$'*)
		LP=""
		return
		;;
	esac
	[[ $LP == /* || $LP == [A-Za-z]:* ]] || LP="${PREFIX%/}/$LP"
}

find_bin() { # -> NB
	local c
	NB=${NGINX_BIN:-}
	[[ -n $NB && -x $NB ]] && return 0
	NB=$(command -v nginx 2>/dev/null)
	[[ -n $NB ]] && return 0
	for c in /usr/sbin/nginx /usr/local/sbin/nginx /usr/local/nginx/sbin/nginx \
		/opt/homebrew/bin/nginx /usr/local/bin/nginx; do
		[[ -x $c ]] && NB=$c && return 0
	done
	NB=""
	return 1
}

on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

scan_job() {
	prog_total 3
	local nb v line opt ver="" prefix="" conf="" elog="" alog="" pidp="" cd svc=direct
	local layout="" sitedir="" f n st kind
	find_bin
	nb=$NB
	if [[ -n $nb ]]; then
		v=$("$nb" -V 2>&1)
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in
			*"nginx version:"*)
				ver=${line##*/}
				ver=${ver%% *}
				;;
			*"configure arguments:"*)
				for opt in $line; do
					case $opt in
					--prefix=*) prefix=${opt#*=} ;;
					--conf-path=*) conf=${opt#*=} ;;
					--error-log-path=*) elog=${opt#*=} ;;
					--http-log-path=*) alog=${opt#*=} ;;
					--pid-path=*) pidp=${opt#*=} ;;
					esac
				done
				;;
			esac
		done <<<"$v"
	fi
	if on_win; then
		svc=windows
		[[ -n $nb ]] && prefix=${nb%/*}
	elif [[ -n $nb && $nb == */homebrew/* || $nb == /usr/local/bin/nginx || $nb == /usr/local/Cellar/* ]] &&
		command -v brew >/dev/null 2>&1; then
		svc=brew
	elif command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		svc=systemd
	elif command -v rc-service >/dev/null 2>&1; then
		svc=openrc
	fi
	[[ -z $prefix && -n $nb ]] && prefix=/etc/nginx
	PREFIX=$prefix
	# The config file: override, -V (relative to the prefix), usual places.
	if [[ -n ${NGINX_CONF:-} ]]; then
		conf=$NGINX_CONF
	elif [[ -n $conf ]]; then
		[[ $conf == /* || $conf == [A-Za-z]:* ]] || conf="${prefix%/}/$conf"
	fi
	if [[ -z $conf || ! -e $conf ]]; then
		for f in /etc/nginx/nginx.conf /usr/local/etc/nginx/nginx.conf \
			/opt/homebrew/etc/nginx/nginx.conf /usr/local/nginx/conf/nginx.conf \
			"${prefix%/}/conf/nginx.conf"; do
			[[ -e $f ]] && conf=$f && break
		done
	fi
	if [[ -z $nb && (-z $conf || ! -e $conf) ]]; then
		printf 'E|missing|nginx not found (no binary on PATH, no nginx.conf)\n'
		return 0
	fi
	cd=${conf%/*}
	parse_conf "$conf"
	local mainpid=$P_PID mainblocks=$P_BLOCKS
	local -a mainrow=("$P_NAMES" "$P_LISTEN" "$P_SSL" "$P_ROOT" "$P_PROXY" "$P_CERT" "$P_ALOG" "$P_ELOG" "$P_BLOCKS" "" "$P_LOCS" "$P_RET")
	[[ -n $mainpid ]] && pidp=$mainpid
	[[ -z $pidp ]] && pidp=/run/nginx.pid
	[[ $pidp == /* || $pidp == [A-Za-z]:* ]] || pidp="${prefix%/}/$pidp"

	if [[ -d $cd/sites-available ]]; then
		layout=sites-available sitedir=$cd/sites-available
	elif [[ -d $cd/conf.d ]]; then
		layout=conf.d sitedir=$cd/conf.d
	elif [[ -d $cd/http.d ]]; then
		layout=http.d sitedir=$cd/http.d
	elif [[ -d $cd/servers ]]; then
		layout=servers sitedir=$cd/servers
	else
		layout=main
	fi
	printf 'B|%s|%s|%s|%s|%s|%s|%s|%s\n' "$nb" "$ver" "$conf" "$prefix" "$pidp" "$svc" "$layout" "$sitedir"

	# Running?
	local run="" pid=""
	[[ -r $pidp ]] && { read -r pid <"$pidp" || true; }
	pid=${pid%$'\r'}
	[[ $pid =~ ^[0-9]+$ ]] || pid=""
	case $svc in
	systemd)
		v=$(systemctl is-active nginx 2>/dev/null)
		case $v in active | reloading) run=running ;; inactive | failed) run=stopped ;; esac
		;;
	windows)
		v=$(MSYS_NO_PATHCONV=1 tasklist.exe /NH /FI "IMAGENAME eq nginx.exe" 2>/dev/null)
		case $v in *nginx.exe*) run=running ;; *) run=stopped ;; esac
		;;
	esac
	if [[ -z $run ]]; then
		if [[ -n $pid ]] && { [[ -d /proc/$pid ]] || ps -p "$pid" >/dev/null 2>&1; }; then
			run=running
		elif [[ -n $nb ]]; then
			run=stopped
		fi
	fi
	printf 'S|%s|%s\n' "$run" "$pid"

	# Config test without sudo: permission errors are "no access", not "failed".
	if [[ -n $nb ]]; then
		local -a nc=("$nb")
		[[ $svc == windows ]] && nc+=(-p "$prefix/")
		nc+=(-c "$conf" -t)
		local tout trc msg="" st2
		tout=$("${nc[@]}" 2>&1)
		trc=$?
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in "" | *"syntax is ok"* | *"test is successful"* | *"test failed"*) continue ;; esac
			msg=${line#nginx: }
			break
		done <<<"$tout"
		if ((trc == 0)); then
			st2=ok msg=""
		elif [[ $tout == *"Permission denied"* || $tout == *"Operation not permitted"* ]]; then
			st2="no access"
		else
			st2=failed
		fi
		printf 'T|%s|%s\n' "$st2" "${msg//|/!}"
	fi

	prog_step
	# Sites: name, state and what the file says.
	local -a logs=()
	emit_site() { # kind state path name
		local lt=""
		parse_conf "$3"
		# A symlinked site (an imported file kept where it was): show its target.
		[[ -L $3 ]] && lt=$(readlink "$3" 2>/dev/null)
		printf 'F|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" \
			"$P_NAMES" "$P_LISTEN" "$P_SSL" "$P_ROOT" "$P_PROXY" "$P_CERT" "$P_ALOG" "$P_ELOG" "$P_BLOCKS" "${lt//|/!}" \
			"$P_LOCS" "$P_RET"
		[[ -n $P_ALOG ]] && logs+=("access|$P_ALOG")
		[[ -n $P_ELOG ]] && logs+=("error|$P_ELOG")
	}
	if ((mainblocks > 0)); then
		printf 'F|main|enabled|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$conf" "${conf##*/}" "${mainrow[@]}"
	fi
	[[ -n ${mainrow[6]} ]] && logs+=("access|${mainrow[6]}")
	[[ -n ${mainrow[7]} ]] && logs+=("error|${mainrow[7]}")
	if [[ -d $cd/sites-available ]]; then
		for f in "$cd"/sites-available/*; do
			[[ -f $f || -L $f ]] || continue
			n=${f##*/}
			st=disabled
			[[ -e $cd/sites-enabled/$n || -L $cd/sites-enabled/$n ]] && st=enabled
			[[ -e $f ]] || st=broken # a link whose file is gone: nginx -t fails
			emit_site avail "$st" "$f" "$n"
		done
	fi
	if [[ -d $cd/sites-enabled ]]; then
		for f in "$cd"/sites-enabled/*; do
			[[ -e $f || -L $f ]] || continue
			n=${f##*/}
			[[ -e $cd/sites-available/$n || -L $cd/sites-available/$n ]] && continue
			if [[ -L $f && -e $f ]]; then
				emit_site linked enabled "$f" "$n" # a link to a file elsewhere
			elif [[ -L $f ]]; then
				emit_site linked broken "$f" "$n"
			else
				emit_site enabled-only enabled "$f" "$n"
			fi
		done
	fi
	for kind in conf.d http.d servers; do
		[[ -d $cd/$kind ]] || continue
		for f in "$cd/$kind"/*; do
			[[ -f $f || -L $f ]] || continue
			n=${f##*/}
			st=enabled
			[[ -e $f ]] || st=broken
			case $n in
			*.disabled)
				[[ $st == enabled ]] && st=disabled
				emit_site "$kind" "$st" "$f" "${n%.disabled}"
				;;
			*.conf) emit_site "$kind" "$st" "$f" "$n" ;;
			*) [[ $kind == servers ]] && emit_site "$kind" enabled "$f" "$n" ;;
			esac
		done
	done

	prog_step
	# Config files: the top level of the config dir, snippets, modules.
	local -a cfiles=() ckind=()
	for f in "$cd"/*; do
		[[ -f $f ]] || continue
		cfiles+=("$f")
		if [[ $f == "$conf" ]]; then ckind+=(main); else ckind+=(include); fi
	done
	for f in "$cd"/snippets/* "$cd"/modules-enabled/*; do
		[[ -f $f ]] || continue
		cfiles+=("$f")
		case $f in */snippets/*) ckind+=(snippet) ;; *) ckind+=(module) ;; esac
	done

	# Logs: directives, -V defaults, the usual folders. Deduplicated by path.
	[[ -n $alog ]] && logs+=("access|$alog")
	[[ -n $elog ]] && logs+=("error|$elog")
	for f in /var/log/nginx/* "${prefix%/}/logs/"* /usr/local/var/log/nginx/* /opt/homebrew/var/log/nginx/*; do
		[[ -f $f ]] || continue
		case $f in *.gz | *.bz2 | *.xz | *.zst) continue ;; esac
		case ${f##*/} in *error*) logs+=("error|$f") ;; *) logs+=("access|$f") ;; esac
	done
	local -a lpath=() lkind=()
	local e seen=" "
	for e in ${logs[@]+"${logs[@]}"}; do
		log_path "${e#*|}"
		[[ -n $LP ]] || continue
		# Docker images link access.log to /dev/stdout: not a file to manage.
		[[ -e $LP && ! -f $LP ]] && continue
		case $seen in *" $LP "*) continue ;; esac
		seen+="$LP "
		lpath+=("$LP")
		lkind+=("${e%%|*}")
	done

	prog_step
	# One du for every config file and log that exists.
	local -a ex=()
	for f in ${cfiles[@]+"${cfiles[@]}"} ${lpath[@]+"${lpath[@]}"}; do [[ -e $f ]] && ex+=("$f"); done
	local du_out="" kb p
	((${#ex[@]})) && du_out=$(du -k "${ex[@]}" 2>/dev/null)
	size_of() { # path -> KB from du_out ("" when unknown)
		KB=""
		while IFS=$'\t' read -r kb p; do
			[[ $p == "$1" ]] && KB=$kb && return 0
		done <<<"$du_out"
	}
	local i
	for ((i = 0; i < ${#cfiles[@]}; i++)); do
		size_of "${cfiles[$i]}"
		printf 'C|%s|%s|%s|%s\n' "${ckind[$i]}" "${cfiles[$i]}" "${cfiles[$i]#"$cd"/}" "$KB"
	done
	for ((i = 0; i < ${#lpath[@]}; i++)); do
		size_of "${lpath[$i]}"
		[[ -e ${lpath[$i]} ]] || KB=-1
		printf 'G|%s|%s|%s\n' "${lkind[$i]}" "${lpath[$i]}" "$KB"
	done
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p got=0
	S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
	S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
	C_KIND=() C_PATH=() C_NAME=() C_KB=()
	G_KIND=() G_PATH=() G_KB=()
	TEST="" TEST_MSG="" RUNNING="" NPID=""
	NGX=ok NGX_ERR=""
	while IFS="|" read -r tag a b c d e f g h i j k l m n o p; do
		case $tag in
		E) NGX=$a NGX_ERR=$b got=1 ;;
		B)
			NGINX_BIN=$a NVER=$b CONF=$c PREFIX=$d PIDF=$e SVC=$f LAYOUT=$g SITE_DIR=$h
			CD=${CONF%/*}
			got=1
			;;
		S) RUNNING=$a NPID=$b ;;
		T) TEST=$a TEST_MSG=$b ;;
		F)
			S_KIND+=("$a")
			S_STATE+=("$b")
			S_PATH+=("$c")
			S_NAME+=("$d")
			S_NAMES+=("$e")
			S_LISTEN+=("$f")
			S_SSL+=("${g:-0}")
			S_ROOT+=("$h")
			S_PROXY+=("$i")
			S_CERT+=("$j")
			S_ALOG+=("$k")
			S_ELOG+=("$l")
			S_BLOCKS+=("${m:-0}")
			S_LINK+=("$n")
			S_LOCS+=("${o:-0}")
			S_RET+=("$p")
			;;
		C)
			C_KIND+=("$a")
			C_PATH+=("$b")
			C_NAME+=("$c")
			C_KB+=("$d")
			;;
		G)
			G_KIND+=("$a")
			G_PATH+=("$b")
			G_KB+=("$c")
			;;
		esac
	done
	((got)) || return 1
	return 0
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading nginx config…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the nginx setup — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(SITE STATE SCHEME LISTEN:14 "SERVES:36" "SERVER NAMES:36" FILE:36) ;;
	1) COLH=(FILE KIND SIZE PATH:60) ;;
	2) COLH=(LOG SIZE KIND "WRITTEN BY:28" PATH:48) ;;
	3) COLH=(ITEM STATE "") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a k
	case $SHEET in
	0)
		a=${S_PROXY[i]:+→ ${S_PROXY[i]}}
		[[ -n $a ]] || a=${S_ROOT[i]}
		[[ -n $a ]] || a=${S_RET[i]:+redirect ${S_RET[i]}}
		ROWC=("${S_LISTEN[i]}" "$a" "${S_NAMES[i]}" "${S_PATH[i]}")
		;;
	1) ROWC=("${C_PATH[i]}") ;;
	2)
		a=""
		for ((k = 0; k < ${#S_NAME[@]}; k++)); do
			log_path "${S_ALOG[k]}"
			if [[ -z $LP || $LP != "${G_PATH[i]}" ]]; then
				log_path "${S_ELOG[k]}"
				[[ -n $LP && $LP == "${G_PATH[i]}" ]] || continue
			fi
			a+="${a:+, }${S_NAME[k]}"
		done
		ROWC=("$a" "${G_PATH[i]}")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code aux nocase=0
	CNT=("${#S_NAME[@]}" "${#C_PATH[@]}" "${#G_PATH[@]}" "")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $NGX == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#S_NAME[@]}; i++)); do
				code=d
				[[ ${S_STATE[$i]} == enabled ]] && code=g
				[[ ${S_STATE[$i]} == broken ]] && code=r
				aux=http
				((S_SSL[i])) && aux=https
				add_row "$i" "${S_NAME[$i]}" "${S_STATE[$i]}" "$code" "$aux" \
					"${S_NAME[$i]} ${S_NAMES[$i]} ${S_LISTEN[$i]} ${S_STATE[$i]} ${S_PROXY[$i]} ${S_ROOT[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#C_PATH[@]}; i++)); do
				code=d
				[[ ${C_KIND[$i]} == main ]] && code=g
				aux="-"
				if [[ -n ${C_KB[$i]} ]]; then
					kb_human "${C_KB[$i]}"
					aux=$KBH
				fi
				add_row "$i" "${C_NAME[$i]}" "${C_KIND[$i]}" "$code" "$aux" "${C_NAME[$i]} ${C_KIND[$i]}"
			done
			;;
		2)
			for ((i = 0; i < ${#G_PATH[@]}; i++)); do
				if [[ ${G_KB[$i]} == -1 ]]; then
					st=missing code=d
				elif [[ -z ${G_KB[$i]} ]]; then
					st="?" code=d
				else
					kb_human "${G_KB[$i]}"
					st=$KBH code=g
					((G_KB[i] >= 102400)) && code=y
				fi
				add_row "$i" "${G_PATH[$i]##*/}" "$st" "$code" "${G_KIND[$i]}" "${G_PATH[$i]} ${G_KIND[$i]}"
			done
			;;
		3)
			for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
				srv_row "$i"
				add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]}"
			done
			;;
		esac
	fi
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

srv_row() { # server row -> SR_ST / SR_C, its status word and dot
	SR_ST="" SR_C=d
	case $1 in
	0)
		case $RUNNING in
		running) SR_ST=running SR_C=g ;;
		stopped) SR_ST=stopped ;;
		*) SR_ST=unknown ;;
		esac
		;;
	1)
		SR_ST=reload SR_C=y
		[[ $RUNNING == running ]] || SR_ST="-" SR_C=d
		;;
	2)
		case $TEST in
		ok) SR_ST=ok SR_C=g ;;
		failed) SR_ST=failed SR_C=r ;;
		"no access") SR_ST="no access" SR_C=y ;;
		*) SR_ST="-" ;;
		esac
		;;
	3) SR_ST="nginx -T" ;;
	4) SR_ST=${NVER:--} ;;
	esac
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=edit
	if [[ $NGX != ok ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="new site"
		return
	fi
	case $SHEET in
	0) [[ ${S_STATE[$GI]} == broken ]] && PRIM="remove the link" ;;
	2) PRIM=open ;;
	3)
		case $GI in
		0) if [[ $RUNNING == running ]]; then PRIM=stop; else PRIM=start; fi ;;
		1) PRIM="test + reload" ;;
		2) PRIM=test ;;
		*) PRIM=view ;;
		esac
		;;
	esac
}

det_missing() {
	if [[ $NGX == pending ]]; then
		det_head "nginx"
		DL+=("${TX}Reading the nginx setup…${R}")
		return
	fi
	det_head "nginx not found"
	dl_wrap "$TX" "No nginx binary on PATH (or in /usr/sbin) and no nginx.conf in the usual places. Install it, or point NGINX_BIN / NGINX_CONF at it, then press r."
	DL+=("")
	DL+=("${DI}Debian/Ubuntu  sudo apt install nginx${R}")
	DL+=("${DI}Fedora/RHEL    sudo dnf install nginx${R}")
	DL+=("${DI}Alpine         sudo apk add nginx${R}")
	DL+=("${DI}macOS          brew install nginx${R}")
	DL+=("${DI}Windows        nginx.org/en/download.html${R}")
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no sites${R}")
		DL+=("")
		if [[ -n $SITE_DIR ]]; then
			dl_wrap "$TX" "New sites go to ${SITE_DIR}."
			DL+=("")
			dl_keys "i|new site" "I|import a file"
		else
			dl_wrap "$TX" "This setup keeps its servers in ${CONF##*/} itself (no sites-available or conf.d folder). Edit it on the CONFIG sheet."
		fi
		;;
	1) DL+=("${DI}no config files${R}") ;;
	2)
		DL+=("${DI}no log files found${R}")
		DL+=("")
		dl_wrap "$TX" "Logs listed in access_log / error_log and the usual log folders appear here."
		;;
	esac
}

jump_to() { # site index -> JT : ssl when the site has a certificate
	JT=""
	((SHEET == 0 && S_SSL[$1])) && [[ ${S_STATE[$1]} != broken ]] && JT=ssl
	return 0
}

det_site() {
	local i=$1 code=d st=${S_STATE[$1]} act=edit
	det_head "${S_NAME[$i]}"
	[[ $st == enabled ]] && code=g
	[[ $st == broken ]] && code=r
	det_state "$code" "$st"
	if [[ $st == broken ]]; then
		det_field link "${S_LINK[$i]:--}"
		det_field file "${S_PATH[$i]}"
		DL+=("${RE}the linked file is gone — nginx -t fails while it is listed${R}")
		cta_mark
		dl_cta "$code" "$st" "remove the link"
		dl_keys "d|remove link" "I|import" "R|reload"
		return
	fi
	det_sub "server"
	det_list names "${S_NAMES[$i]}" " "
	det_list listen "${S_LISTEN[$i]}" " "
	if ((S_SSL[i])); then
		det_field tls "yes"
		[[ -n ${S_CERT[$i]} ]] && det_field cert "${S_CERT[$i]}"
	else
		det_field tls "no"
	fi
	((S_BLOCKS[i] > 1)) && det_field servers "${S_BLOCKS[$i]} server blocks"
	((${S_LOCS[i]:-0})) && det_field location "${S_LOCS[$i]} block(s)"
	# Every root and proxy target in the file, not only the first.
	if [[ -n ${S_PROXY[$i]}${S_ROOT[$i]}${S_RET[$i]:-} ]]; then
		det_sub "serves"
		[[ -n ${S_PROXY[$i]} ]] && det_list proxy "${S_PROXY[$i]}" " "
		[[ -n ${S_ROOT[$i]} ]] && det_list root "${S_ROOT[$i]}" " "
		[[ -n ${S_RET[$i]:-} ]] && det_field redirect "${S_RET[$i]}"
	fi
	det_sub "files"
	det_field file "${S_PATH[$i]}"
	[[ -n ${S_LINK[$i]} ]] && det_field link "${S_LINK[$i]}"
	local lk
	if [[ -n ${S_ALOG[$i]} ]]; then
		det_field access "${S_ALOG[$i]}"
		log_kb "${S_ALOG[$i]}" && lk=$LKB && kb_human "$lk" && det_field "" "$KBH on disk"
	fi
	if [[ -n ${S_ELOG[$i]} ]]; then
		det_field errors "${S_ELOG[$i]}"
		log_kb "${S_ELOG[$i]}" && lk=$LKB && kb_human "$lk" && det_field "" "$KBH on disk"
	fi
	[[ -r ${S_PATH[$i]} ]] || DL+=("${YE}not readable — values need root${R}")
	cta_mark
	dl_cta "$code" "$st" "$act"
	jump_to "$i"
	case ${S_KIND[$i]} in
	main | enabled-only) dl_keys "v|view" "L|logs" "R|reload" "T|test" ${JT:+"O|open $JT"} ;;
	linked) dl_keys "v|view" "L|logs" "d|remove link" "C|copy" "R|reload" ${JT:+"O|open $JT"} ;;
	*)
		if [[ $st == enabled ]]; then
			dl_keys "t|disable" "v|view" "L|logs" "C|copy" "n|rename" "d|remove" "R|reload" ${JT:+"O|open $JT"}
		else
			dl_keys "t|enable" "v|view" "C|copy" "n|rename" "d|remove" "R|reload" ${JT:+"O|open $JT"}
		fi
		;;
	esac
}

det_config() {
	local i=$1 code=d
	det_head "${C_NAME[$i]}"
	[[ ${C_KIND[$i]} == main ]] && code=g
	det_state "$code" "${C_KIND[$i]}"
	det_field file "${C_PATH[$i]}"
	if [[ -n ${C_KB[$i]} ]]; then
		kb_human "${C_KB[$i]}"
		det_field size "$KBH"
	fi
	[[ ${C_KIND[$i]} == main ]] && dl_wrap "$TX" "The main config. Sites and the files on this sheet are pulled in by its include lines."
	[[ -r ${C_PATH[$i]} ]] || DL+=("${YE}not readable — v asks for sudo${R}")
	cta_mark
	dl_cta "$code" "${C_KIND[$i]}" "edit"
	dl_keys "v|view" "T|test" "R|reload"
}

log_kb() { # directive path -> LKB, the size of that log on the LOGS sheet; 1 when unknown
	local k
	LKB=""
	log_path "$1"
	[[ -n $LP ]] || return 1
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_PATH[$k]} == "$LP" ]] || continue
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || return 1
		LKB=${G_KB[$k]}
		return 0
	done
	return 1
}

det_log_users() { # log index : the sites whose access_log / error_log is this file
	local i=$1 k list="" NL=$'\n'
	for ((k = 0; k < ${#S_NAME[@]}; k++)); do
		log_path "${S_ALOG[$k]}"
		if [[ -n $LP && $LP == "${G_PATH[$i]}" ]]; then
			list+="${list:+$NL}${S_NAME[$k]}"
			continue
		fi
		log_path "${S_ELOG[$k]}"
		[[ -n $LP && $LP == "${G_PATH[$i]}" ]] && list+="${list:+$NL}${S_NAME[$k]}"
	done
	[[ -n $list ]] && det_list "written by" "$list" "$NL"
	return 0
}

det_log_sizes() { # log index : this log among the largest logs (one scale, selection in accent)
	# Logs are a short list (tens), so the ranking is cheap per frame.
	local i=$1 k j top n=${#G_PATH[@]} have=0 code
	local -a order=() items=()
	for ((k = 0; k < n; k++)); do
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] && have=$((have + 1))
	done
	((have > 1)) || return 0
	for ((j = 0; j < 6 && j < have; j++)); do
		top=-1
		for ((k = 0; k < n; k++)); do
			[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || continue
			[[ " ${order[*]-} " == *" $k "* ]] && continue
			if ((top < 0)); then top=$k; elif ((G_KB[k] > G_KB[top])); then top=$k; fi
		done
		order+=("$top")
	done
	if [[ ${G_KB[$i]} =~ ^[0-9]+$ && " ${order[*]} " != *" $i "* ]]; then
		order[${#order[@]} - 1]=$i
	fi
	det_sub "largest logs"
	for k in "${order[@]}"; do
		kb_human "${G_KB[$k]}"
		code=c
		((G_KB[k] >= 102400)) && code=y
		((k == i)) && code=a
		items+=("${G_PATH[$k]##*/}|${G_KB[$k]}|$KBH|$code")
	done
	det_bars 0 "${items[@]}"
}

det_log() {
	local i=$1 code=g st
	det_head "${G_PATH[$i]##*/}"
	det_field file "${G_PATH[$i]}"
	det_field kind "${G_KIND[$i]} log"
	if [[ ${G_KB[$i]} == -1 ]]; then
		code=d st=missing
		det_state d "missing — nginx creates it on first write"
	else
		if [[ -n ${G_KB[$i]} ]]; then
			kb_human "${G_KB[$i]}"
			st=$KBH
		else
			st="?"
		fi
		((${G_KB[i]:-0} >= 102400)) && code=y
		det_state "$code" "$st"
		((${G_KB[i]:-0} >= 102400)) && dl_wrap "$DI" "Large: x empties it (nginx keeps writing to the same file)."
	fi
	det_log_users "$i"
	det_log_sizes "$i"
	cta_mark
	dl_cta "$code" "${G_KIND[$i]}" "open it, newest lines first"
	dl_keys "v|view" "x|empty file"
}

det_overview() { # the whole setup at a glance: site states, TLS share, log space
	local k ne=0 nd=0 nb=0 nt=0 lt=0 ln=0
	((${#S_NAME[@]})) || return 0
	for ((k = 0; k < ${#S_NAME[@]}; k++)); do
		case ${S_STATE[$k]} in
		broken) nb=$((nb + 1)) ;;
		disabled) nd=$((nd + 1)) ;;
		*) ne=$((ne + 1)) ;;
		esac
		((S_SSL[k])) && nt=$((nt + 1))
	done
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || continue
		lt=$((lt + G_KB[k]))
		ln=$((ln + 1))
	done
	det_sub "setup"
	det_stack sites "enabled|$ne|g|$ne" "disabled|$nd|d|$nd" "broken|$nb|r|$nb"
	det_stack tls "https|$nt|c|$nt" "http|$((${#S_NAME[@]} - nt))|d|$((${#S_NAME[@]} - nt))"
	if ((ln)); then
		kb_human "$lt"
		det_field logs "$KBH in $ln file(s)"
	fi
}

det_server() {
	local i=$1
	det_head "${V_ROWS[$i]}"
	srv_row "$i"
	case $i in
	0)
		det_state "$SR_C" "$SR_ST${NPID:+ · pid $NPID}"
		det_field manager "$SVC"
		det_overview
		;;
	1) dl_wrap "$TX" "Tests the config first and reloads only when the test passes: workers pick up the new config, open connections finish on the old one." ;;
	2)
		det_state "$SR_C" "$SR_ST"
		[[ -n $TEST_MSG ]] && dl_wrap "$DI" "$TEST_MSG"
		[[ $TEST == "no access" ]] && dl_wrap "$TX" "The test needs root here; Enter runs it with sudo."
		;;
	3) dl_wrap "$TX" "nginx -T: the whole config with every include expanded, in a pager." ;;
	4) dl_wrap "$TX" "nginx -V: version, build options and compiled-in modules." ;;
	esac
	DL+=("")
	det_field version "${NVER:--}"
	det_field binary "${NGINX_BIN:--}"
	det_field config "${CONF:--}"
	det_field layout "$LAYOUT"
	[[ -n $SUDO ]] && det_field root "sudo (asks when needed)"
	cta_mark
	prim_label
	dl_cta "$SR_C" "${SR_ST:-ready}" "$PRIM"
	dl_keys "t|start/stop" "R|reload" "T|test"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $NGX != ok ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_site "$GI" ;;
	1) det_config "$GI" ;;
	2) det_log "$GI" ;;
	3) det_server "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|on/off" "i|new" "I|import" "d|remove" "R|reload" "C|copy" "n|rename" "L|logs" "v|view" "T|test") ;;
	1) KK=("v|view" "R|reload" "T|test") ;;
	2) KK=("x|empty" "v|view" "R|reload") ;;
	3) KK=("t|start/stop" "R|reload" "T|test") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} enabled  ${R}${DI}○ disabled  ${R}${RE}●${R}${DI} broken link${R}"
		ST_P="  ● enabled  ○ disabled  ● broken link"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} main config  ${R}${DI}○ included file${R}"
		ST_P="  ● main config  ○ included file"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} log  ${R}${YE}●${R}${DI} over 100M  ${R}${DI}○ missing${R}"
		ST_P="  ● log  ● over 100M  ○ missing"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● ok  ● attention  ● failed"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	for ((i = 0; i < ${#S_STATE[@]}; i++)); do [[ ${S_STATE[$i]} == enabled ]] && n=$((n + 1)); done
	CNP="${COUNT} shown  ·  ${n} enabled"
}

header_right2() { # cols -> H2 / H2P
	case $NGX in
	ok)
		H2P="nginx ${NVER:-?}  ·  ${RUNNING:-unknown}"
		if [[ $RUNNING == running ]]; then
			H2="${DI}nginx ${NVER:-?}  ·  ${R}${GR}running${R}"
		else
			H2="${DI}nginx ${NVER:-?}  ·  ${R}${YE}${RUNNING:-unknown}${R}"
		fi
		;;
	pending)
		H2P="nginx …"
		H2="${DI}${H2P}${R}"
		;;
	*)
		H2P="nginx not found"
		H2="${RE}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	case $NGX in
	ok) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
	pending) EMSG="reading the nginx setup…" ;;
	*) EMSG="nginx not found — install it, then press r" ;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	w_root | r_root)
		if [[ $1 == w_root ]] && writable "$2"; then
			:
		elif [[ $1 == r_root && -r $2 ]]; then
			:
		else
			pre=${SUDO:+sudo }
		fi
		shift 2
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}sites${R}          ${B}t${R} enable/disable ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
		"               ${B}i${R} new site ${DI}·${R} ${B}I${R} import a file you have"
		"               ${B}C${R} copy ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}L${R} logs"
		"               ${B}O${R} open the ssl tool (a site with a certificate)"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
		"${A}logs${R}           ${B}Enter${R} open ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}x${R} empty the file"
		"${A}server${R}         ${B}t${R} start/stop ${DI}·${R} ${B}Enter${R} run the row"
		"${A}any sheet${R}      ${B}R${R} test + reload ${DI}·${R} ${B}T${R} config test"
		"${A}changes${R}        are tested; reload only when the test passes"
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
need_ngx() { # 0 when nginx was found, else a toast
	[[ $NGX == ok ]] && return 0
	if [[ $NGX == pending ]]; then toast "still reading the nginx setup…" "$YE"; else toast "nginx not found — install it, then press r" "$RE"; fi
	return 1
}

need_bin() {
	need_ngx || return 1
	[[ -n $NGINX_BIN ]] && return 0
	toast "no nginx binary found — only files can be edited" "$RE"
	return 1
}

# The test that guards every change. Runs with sudo when the plain test could
# not read everything (pid file, logs, certificates).
test_cmd() { # -> TC (array): the nginx -t command line
	ngx_cmd
	TC=("${NC[@]}" -t)
	if [[ -n $SUDO && $TEST != ok && $SVC != brew ]]; then TC=(as_root "${TC[@]}"); fi
}

svc_cmd() { # verb -> SC (array): start | stop | reload | restart
	ngx_cmd
	case $SVC in
	systemd) SC=(as_root systemctl "$1" nginx) ;;
	openrc) SC=(as_root rc-service nginx "$1") ;;
	brew)
		if [[ $1 == reload ]]; then SC=("${NC[@]}" -s reload); else SC=(brew services "$1" nginx); fi
		;;
	windows)
		case $1 in
		start) SC=(win_start) ;;
		stop) SC=("${NC[@]}" -s quit) ;;
		reload) SC=("${NC[@]}" -s reload) ;;
		*) SC=(win_restart) ;;
		esac
		;;
	*)
		case $1 in
		start) SC=(as_root "${NC[@]}") ;;
		stop) SC=(as_root "${NC[@]}" -s quit) ;;
		reload) SC=(as_root "${NC[@]}" -s reload) ;;
		*) SC=(direct_restart) ;;
		esac
		;;
	esac
}

# nginx for Windows runs in the foreground of its console: start it detached
# from its own folder, so relative paths in nginx.conf resolve.
win_start() {
	(cd -- "$PREFIX" && MSYS_NO_PATHCONV=1 cmd.exe /c start "" /min nginx.exe)
}
win_restart() {
	ngx_cmd
	"${NC[@]}" -s quit
	sleep 1
	win_start
}
direct_restart() {
	ngx_cmd
	as_root "${NC[@]}" -s quit
	sleep 1
	as_root "${NC[@]}"
}

test_reload() { # the body of R: test, then reload only when it passed
	test_cmd
	"${TC[@]}" || return 1
	svc_cmd reload
	"${SC[@]}"
}

# After a config change, on the action screen: test, then offer the reload.
apply_flow() {
	local a
	[[ -n $NGINX_BIN ]] || {
		printf '\n  %sno nginx binary — skipping the config test.%s\n' "$DI" "$R"
		return 0
	}
	printf '\n  %sTesting the config…%s\n' "$DI" "$R"
	test_cmd
	if ! run_read "${TC[@]}"; then
		printf '  %sThe config test failed — nothing was reloaded. Fix it (e edit) and press R.%s\n' "$YE" "$R"
		APPLIED="test failed — not reloaded"
		cli_done 1 # the change is made, but it does not work yet
		return 1
	fi
	if [[ $RUNNING != running ]]; then
		printf '  %snginx is not running — start it on the SERVER sheet (t).%s\n' "$DI" "$R"
		APPLIED="config ok"
		return 0
	fi
	ask a "  Reload nginx now? [Y/n] "
	if [[ $a == [nN]* ]]; then
		APPLIED="config ok — not reloaded"
		return 0
	fi
	svc_cmd reload
	if run_shown "${SC[@]}"; then APPLIED="config ok — reloaded"; else APPLIED="reload failed"; fi
}

# Toast color for apply_flow's outcome.
applied_close() { # prefix
	case $APPLIED in
	*failed*) term_close "$1 — $APPLIED" "$RE" ;;
	*) term_close "$1 — $APPLIED" "$GR" ;;
	esac
}

sel_file() { # -> SF, the file behind the selection; 1 when none
	sel_gi || return 1
	case $SHEET in
	0) SF=${S_PATH[$GI]} ;;
	1) SF=${C_PATH[$GI]} ;;
	2) SF=${G_PATH[$GI]} ;;
	*) return 1 ;;
	esac
}

do_edit() { # e / Enter on sites and config
	need_ngx || return
	action_busy && return
	((SHEET <= 1)) || {
		not_here e "edit works on sites and config files"
		return
	}
	sel_file || return
	if [[ -L $SF && ! -e $SF ]]; then
		toast "${SF##*/} links to a file that is gone — d removes the link" "$YE"
		return
	fi
	term_open "Edit — ${SF##*/}"
	edit_file "$SF"
	case $? in
	1)
		printf '
  unchanged — nothing to test.
'
		term_close "${SF##*/} unchanged"
		return
		;;
	2)
		term_close "not writable: ${SF##*/}" "$RE"
		return
		;;
	esac
	apply_flow
	applied_close "${SF##*/} saved"
}

do_view() { # v
	need_ngx || return
	action_busy && return
	if ((SHEET == 3)); then
		activate
		return
	fi
	sel_file || return
	if [[ ! -e $SF ]]; then
		toast "${SF##*/} does not exist yet" "$YE"
		return
	fi
	term_open "View — $SF"
	page r_root "$SF" cat -- "$SF"
	term_close
}

do_follow() { # L on sites (their logs) / Enter on logs
	need_ngx || return
	action_busy && return
	local -a files=()
	local f a
	sel_gi || return
	case $SHEET in
	0)
		for f in "${S_ALOG[$GI]}" "${S_ELOG[$GI]}"; do
			log_path "$f"
			[[ -n $LP && -e $LP ]] && files+=("$LP")
		done
		if ((${#files[@]} == 0)); then
			toast "${S_NAME[$GI]} has no log files of its own — see the LOGS sheet" "$YE"
			return
		fi
		;;
	2)
		[[ -e ${G_PATH[$GI]} ]] || {
			toast "${G_PATH[$GI]##*/} does not exist yet" "$YE"
			return
		}
		files=("${G_PATH[$GI]}")
		;;
	*)
		not_here L "logs work on sites and the LOGS sheet"
		return
		;;
	esac
	term_open "Logs — ${files[*]##*/}"
	f=${files[0]}
	if ((${#files[@]} > 1)) && [[ ${files[1]} != "$f" ]]; then
		ask a "  (a)ccess or (e)rror log? " a
		[[ $a == [eE]* ]] && f=${files[1]}
	fi
	PB_FOLLOW=(r_root "$f" tail -n 50 -f "$f")
	page_file "$f" end
	term_close
}

do_clear_log() { # x : empty one log file (nginx keeps its file handle)
	need_ngx || return
	action_busy && return
	((SHEET == 2)) || {
		not_here x "emptying works on the LOGS sheet"
		return
	}
	sel_gi || return
	local f=${G_PATH[$GI]}
	[[ -e $f ]] || {
		toast "${f##*/} does not exist" "$YE"
		return
	}
	kb_human "${G_KB[$GI]:-0}"
	term_open "Empty log — $f"
	printf '  size : %s\n\n  The file is truncated in place: nginx keeps writing to it, the old lines\n  are gone for good.\n\n' "$KBH"
	if confirm_yes "  Empty ${f##*/}? [y/N] "; then
		printf '\n'
		if run_shown w_root "$f" sh -c ': > "$1"' sh "$f"; then
			term_close "${f##*/} emptied — $KBH freed" "$GR"
		else
			term_close "could not empty ${f##*/}" "$RE"
		fi
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
	fi
}

do_toggle() { # t : enable/disable a site, start/stop the service
	need_ngx || return
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) site_toggle "$GI" ;;
	3) service_toggle ;;
	*) not_here t "on/off works on sites and the service" ;;
	esac
}

site_toggle() { # site index
	local i=$1 n=${S_NAME[$1]} f=${S_PATH[$1]} st=${S_STATE[$1]} link
	local -a cmd=()
	if [[ $st == broken ]]; then
		toast "$n links to a file that is gone — d removes the link" "$YE"
		return
	fi
	case ${S_KIND[$i]} in
	linked)
		toast "$n links to a file elsewhere — d removes the link, I imports it again" "$YE"
		return
		;;
	main)
		toast "$n is the main config — edit its server blocks instead" "$YE"
		return
		;;
	enabled-only)
		toast "sites-enabled/$n is a file, not a link — move it to sites-available first" "$YE"
		return
		;;
	avail)
		link="$CD/sites-enabled/$n"
		if [[ $st == enabled ]]; then
			if [[ ! -L $link ]]; then
				toast "sites-enabled/$n is a copy, not a link — remove it by hand" "$YE"
				return
			fi
			cmd=(w_root "$link" rm -f -- "$link")
		else
			cmd=(w_root "$link" ln -s "$f" "$link")
		fi
		;;
	*)
		# mv would silently replace a file that already has the other name.
		local to="$f.disabled"
		[[ $st == enabled ]] || to=${f%.disabled}
		if [[ -e $to || -L $to ]]; then
			toast "${to##*/} already exists — rename or remove one of the two first" "$YE"
			return
		fi
		cmd=(w_root "$f" mv -- "$f" "$to")
		;;
	esac
	local verb=enable
	[[ $st == enabled ]] && verb=disable
	if [[ $verb == enable ]]; then term_open "Enable — $n"; else term_open "Disable — $n"; fi
	printf '\n'
	if ! run_shown "${cmd[@]}"; then
		term_close "could not $verb $n" "$RE"
		return
	fi
	apply_flow
	applied_close "$n ${verb}d"
}

service_toggle() {
	need_bin || return
	local verb=start
	[[ $RUNNING == running ]] && verb=stop
	svc_cmd "$verb"
	if svc_needs_root; then
		term_open "nginx — $verb"
		if [[ $verb == start ]]; then
			test_cmd
			run_read "${TC[@]}" || {
				printf '  %sThe config test failed — not starting.%s\n' "$YE" "$R"
				cli_done 1
				term_close "config test failed — not started" "$RE"
				return
			}
		fi
		if run_shown "${SC[@]}"; then term_close "nginx ${verb/stop/stopp}ed" "$GR"; else term_close "could not $verb nginx" "$RE"; fi
	else
		quick "nginx: ${verb}…" "nginx ${verb/stop/stopp}ed" "${SC[@]}"
	fi
}

do_reload() { # R : test, then reload only when it passed
	need_bin || return
	action_busy && return
	[[ $RUNNING == running ]] || {
		toast "nginx is not running — start it on the SERVER sheet (t)" "$YE"
		return
	}
	if svc_needs_root || [[ -n $SUDO && $TEST != ok ]]; then
		term_open "Test + reload"
		test_cmd
		if ! run_read "${TC[@]}"; then
			printf '  %sThe config test failed — nothing was reloaded.%s\n' "$YE" "$R"
			cli_done 1
			term_close "config test failed — not reloaded" "$RE"
			return
		fi
		svc_cmd reload
		if run_shown "${SC[@]}"; then term_close "nginx reloaded" "$GR"; else term_close "reload failed" "$RE"; fi
	else
		quick "testing + reloading…" "config ok — nginx reloaded" test_reload
	fi
}

do_test() { # T : the config test, output shown
	need_bin || return
	action_busy && return
	term_open "Config test"
	test_cmd
	if run_read "${TC[@]}"; then term_close "config test passed" "$GR"; else term_close "config test failed — see the output" "$RE"; fi
}

do_dump() { # nginx -T in a pager
	need_bin || return
	action_busy && return
	test_cmd
	term_open "Full config (nginx -T)"
	local -a dump=("${TC[@]}")
	dump[${#dump[@]} - 1]=-T
	page "${dump[@]}"
	term_close
}

do_version() { # nginx -V, one build option per line
	need_bin || return
	action_busy && return
	term_open "nginx -V"
	local line w
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == *"configure arguments:"* ]]; then
			printf '  configure arguments:\n'
			for w in ${line#*:}; do printf '    %s\n' "$w"; done
		else
			printf '  %s\n' "$line"
		fi
	done < <("$NGINX_BIN" -V 2>&1)
	term_close
}

site_template() { # kind names port target -> the server block on stdout
	local kind=$1 names=$2 port=$3 target=$4
	printf 'server {\n    listen %s;\n    listen [::]:%s;\n    server_name %s;\n\n' "$port" "$port" "$names"
	case $kind in
	proxy)
		printf '    location / {\n'
		printf '        proxy_pass %s;\n' "$target"
		printf '        proxy_http_version 1.1;\n'
		printf '        proxy_set_header Host $host;\n'
		printf '        proxy_set_header X-Real-IP $remote_addr;\n'
		printf '        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n'
		printf '        proxy_set_header X-Forwarded-Proto $scheme;\n'
		printf '        proxy_set_header Upgrade $http_upgrade;\n'
		printf '        proxy_set_header Connection "upgrade";\n'
		printf '    }\n'
		;;
	redirect)
		printf '    return 301 %s$request_uri;\n' "${target%/}"
		;;
	*)
		printf '    root %s;\n    index index.html index.htm;\n\n' "$target"
		printf '    location / {\n        try_files $uri $uri/ =404;\n    }\n'
		;;
	esac
	printf '}\n'
}

site_live() { # form hook of do_new
	form_off root 1
	form_off up 1
	form_off red 1
	case $kind in proxy) form_off up 0 ;; redirect) form_off red 0 ;; *) form_off root 0 ;; esac
}

site_check() { # form check of do_new -> file
	ok_name "$name" || {
		form_bad name "a plain file name"
		return 1
	}
	file="$SITE_DIR/$name"
	[[ $LAYOUT == sites-available || $name == *.conf ]] || file="$file.conf"
	if [[ -e $file || -e $file.disabled ]]; then
		form_bad name "$file already exists"
		return 1
	fi
	if [[ $kind == proxy && ! $up =~ ^https?://[^[:space:]]+$ ]]; then
		form_bad up "an http:// or https:// address"
		return 1
	fi
	[[ $port =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || {
		form_bad port "\"$port\" is not a port"
		return 1
	}
}

import_check() { # form check of do_import -> SFN
	ok_name "$name" || {
		form_bad name "a plain file name"
		return 1
	}
	site_file "$name" || {
		form_bad name "$SFN is taken"
		return 1
	}
}

do_new() { # i : a new site from a template
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here i "new site works on the SITES sheet"
		return
	}
	if [[ -z $SITE_DIR ]]; then
		toast "no sites folder (sites-available, conf.d, http.d, servers) — edit ${CONF##*/}" "$YE"
		return
	fi
	local name names kind root up red port target file="" a tmp
	term_open "New site"
	form_new
	form_note "Written to $SITE_DIR."
	form_add name "file name" text "" "e.g. example.com"
	form_add names "server names" text "" "space separated; empty = the file name"
	form_add kind type pick static "" "static|proxy|redirect"
	form_add root "web root" text "" "empty = /var/www/<first server name>"
	form_add up "upstream URL" text http://127.0.0.1:3000
	form_add red "redirect to" text "" "scheme://host; empty = https://<first server name>"
	form_add port "listen port" text 80
	form_run Continue site_check site_live || {
		term_close "new site cancelled"
		return
	}
	names=${names:-${name%.conf}}
	case $kind in
	proxy) target=$up ;;
	redirect) target=${red:-https://${names%% *}} ;;
	*) target=${root:-/var/www/${names%% *}} ;;
	esac
	site_template "$kind" "$names" "$port" "$target" | sed 's/^/    /'
	printf '\n'
	if ! confirm_yes "  Write $file? [y/N] "; then
		printf '  cancelled — nothing written.\n'
		term_close "new site cancelled"
		return
	fi
	tmp="${TMPDIR:-/tmp}/ngx-site.$$"
	site_template "$kind" "$names" "$port" "$target" >"$tmp"
	if ! run_shown w_root "$file" cp -- "$tmp" "$file"; then
		rm -f -- "$tmp"
		term_close "could not write $file" "$RE"
		return
	fi
	rm -f -- "$tmp"
	ask a "  Edit it before it is tested? [y/N] "
	if [[ $a == [yY]* ]]; then
		edit_file "$file"
		printf '\n'
	fi
	if [[ $LAYOUT == sites-available ]]; then
		ask a "  Enable it now (link into sites-enabled)? [Y/n] "
		if [[ $a == [nN]* ]]; then
			term_close "$name written (disabled)" "$GR"
			return
		fi
		run_shown w_root "$CD/sites-enabled/$name" ln -s "$file" "$CD/sites-enabled/$name" || {
			term_close "written, but the link failed" "$RE"
			return
		}
	fi
	[[ $kind == static ]] && printf '  %sCreate %s and put an index.html there.%s\n' "$DI" "$target" "$R"
	apply_flow
	applied_close "$name created"
}

do_remove() { # d : remove a site's file (and its sites-enabled link)
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here d "remove works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} link
	case ${S_KIND[$i]} in main)
		toast "$n is the main config — it cannot be removed here" "$YE"
		return
		;;
	esac
	term_open "Remove site — $n"
	printf '  file : %s\n  names: %s\n\n' "$f" "${S_NAMES[$i]:--}"
	if [[ -L $f ]]; then
		printf '  %sOnly the link is removed — %s itself is kept.%s\n\n' "$DI" "${S_LINK[$i]:-its target}" "$R"
	else
		printf '  %sThe file is deleted. Keep a copy first if you may want it back.%s\n\n' "$YE" "$R"
	fi
	if ! confirm_yes "  Remove $n? [y/N] "; then
		printf '  cancelled — nothing removed.\n'
		term_close "remove cancelled"
		return
	fi
	printf '\n'
	if [[ ${S_KIND[$i]} == avail ]]; then
		link="$CD/sites-enabled/$n"
		if [[ -L $link ]]; then
			run_shown w_root "$link" rm -f -- "$link" || {
				term_close "could not remove the link" "$RE"
				return
			}
		fi
	fi
	run_shown w_root "$f" rm -f -- "$f" || {
		term_close "could not remove $n" "$RE"
		return
	}
	[[ ${S_STATE[$i]} == disabled ]] && {
		term_close "$n removed" "$GR"
		return
	}
	apply_flow
	applied_close "$n removed"
}

# --- Site management: import, copy, rename ---------------------------------
ok_name() { # name : 0 when it is a plain file name
	[[ -n $1 && $1 != */* && $1 != .* && $1 != *[[:space:]]* && $1 != *\\* ]]
}

site_file() { # name -> SFN, that site's file in SITE_DIR; 1 when the name is taken
	SFN="$SITE_DIR/$1"
	[[ $LAYOUT == sites-available || $1 == *.conf ]] || SFN="$SFN.conf"
	[[ -e $SFN || -L $SFN || -e $SFN.disabled || -L $SFN.disabled ]] && return 1
	if [[ $LAYOUT == sites-available ]]; then
		[[ -e $CD/sites-enabled/$1 || -L $CD/sites-enabled/$1 ]] && return 1
	fi
	return 0
}

opens_block() { # line word : 0 when the line starts a `word {` block
	local r
	[[ $1 == "$2" || $1 == "$2"[[:space:]{]* ]] || return 1
	r=${1#"$2"}
	r=${r#"${r%%[![:space:]]*}"}
	[[ -z $r || $r == \{* ]]
}

conf_kind() { # file -> CK: whole (an nginx.conf), server (has server blocks), none
	local line t
	CK=none
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%%#*}
		t=${line#"${line%%[![:space:]]*}"}
		if opens_block "$t" http || opens_block "$t" events; then
			CK=whole
			return 0
		fi
		opens_block "$t" server && CK=server
	done <"$1"
	return 0
}

enable_link() { # file : link a sites-available file into sites-enabled
	local l="$CD/sites-enabled/${1##*/}"
	run_shown w_root "$l" ln -s "$1" "$l"
}

undo_added() { # file... : remove what an import added (links first)
	local f
	for f in "$@"; do
		[[ -n $f ]] && [[ -e $f || -L $f ]] || continue
		run_shown w_root "$f" rm -f -- "$f"
	done
}

do_import() { # I : add a config file you already have as a site
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here I "import works on the SITES sheet"
		return
	}
	if [[ -z $SITE_DIR ]]; then
		toast "no sites folder — add an include line for your file to ${CONF##*/}" "$YE"
		return
	fi
	local src name how a en=1 dest link=""
	term_open "Import a config file"
	printf '  %sAdds a server config you already have to nginx (%s).%s\n' "$DI" "$SITE_DIR" "$R"
	printf '  %scopy: nginx gets its own copy.  link: nginx reads your file in place,%s\n' "$DI" "$R"
	printf '  %sso later edits to it go live on the next reload.%s\n' "$DI" "$R"
	printf '  %sPick the file below (*.conf first), starting where the toolbox was opened.%s\n' "$DI" "$R"
	# The shared picker lists $PWD (the caller's folder: the scripts return to
	# it after finding their own) and also takes a typed or pasted path.
	if ! pick_file src "$PWD" '*.conf'; then
		printf '\n  cancelled.\n'
		term_close "import cancelled"
		return
	fi
	printf '\n  %sconfig file%s  %s\n' "$DI" "$R" "$src"
	if [[ ! -f $src || ! -r $src ]]; then
		printf '\n  %s%s is not a readable file — nothing imported.%s\n' "$YE" "$src" "$R"
		term_close "not a readable file: ${src##*/}" "$YE"
		return
	fi
	case $src in "$SITE_DIR"/* | "$CD/sites-enabled"/*)
		printf '\n  %sThat file is already a site here — select it and press t.%s\n' "$YE" "$R"
		term_close "${src##*/} is already a site" "$YE"
		return
		;;
	esac
	conf_kind "$src"
	case $CK in
	whole)
		printf '\n  %sThis is a whole nginx.conf (it has an http or events block).%s\n' "$YE" "$R"
		printf '  Files in %s are included inside http { }, so it would break nginx.\n' "$SITE_DIR"
		printf '  Put its server { } blocks in a file of their own and import that.\n'
		term_close "not imported — a whole nginx.conf" "$YE"
		return
		;;
	none)
		printf '\n  %sNo server { } block found in it.%s\n' "$YE" "$R"
		if ! confirm_yes "  Import it anyway (e.g. upstream or map blocks)? [y/N] "; then
			term_close "import cancelled"
			return
		fi
		;;
	esac
	name=${src##*/}
	[[ $LAYOUT == sites-available ]] && name=${name%.conf}
	form_new
	form_note "Config file: $src"
	form_add name "site name" text "$name"
	how=copy
	if on_win; then
		form_note "It is copied: links need extra rights on Windows."
	else
		form_add how "add by" pick copy "copy: nginx gets its own; link: it reads your file, later edits go live on a reload" "copy|link"
	fi
	form_add en "enable now" yn y
	form_run Import import_check || {
		term_close "import cancelled"
		return
	}
	if [[ $en == y ]]; then en=1; else en=0; fi
	dest=$SFN
	[[ $LAYOUT != sites-available ]] && ((! en)) && dest="$SFN.disabled"
	[[ $LAYOUT == sites-available ]] && ((en)) && link="$CD/sites-enabled/${SFN##*/}"
	printf '\n'
	if [[ $how == link ]]; then
		run_shown w_root "$dest" ln -s "$src" "$dest" || {
			term_close "could not link $dest" "$RE"
			return
		}
		printf '  %snginx must be able to read %s (and its folders).%s\n' "$DI" "$src" "$R"
	else
		run_shown w_root "$dest" cp -- "$src" "$dest" || {
			term_close "could not write $dest" "$RE"
			return
		}
	fi
	if [[ -n $link ]]; then
		enable_link "$dest" || {
			term_close "imported, but the link failed" "$RE"
			return
		}
	fi
	if ((! en)); then
		term_close "$name imported (disabled — t enables it)" "$GR"
		return
	fi
	if apply_flow; then
		applied_close "$name imported"
		return
	fi
	if confirm_yes "  Keep it anyway (No removes what was added)? [y/N] "; then
		term_close "$name imported — config test failed" "$RE"
		return
	fi
	undo_added "$link" "$dest"
	term_close "import undone — the config test failed" "$YE"
}

do_copy() { # C : a site under a new name, written disabled
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here C "copy works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} name dest a
	case ${S_KIND[$i]} in main)
		toast "$n is the main config — copy its server blocks by hand" "$YE"
		return
		;;
	esac
	if [[ ${S_STATE[$i]} == broken ]]; then
		toast "$n links to a file that is gone" "$YE"
		return
	fi
	[[ -n $SITE_DIR ]] || return
	term_open "Copy site — $n"
	printf '  %sThe copy is written disabled: it still answers to %s.%s\n\n' "$DI" "${S_NAMES[$i]:-the same names}" "$R"
	name=${n%.conf}-copy
	[[ $n == *.conf ]] && name+=.conf
	ask name "  new name     " "$name"
	if ! ok_name "$name"; then
		printf '\n  %s"%s" is not a plain file name — cancelled.%s\n' "$YE" "$name" "$R"
		term_close "copy cancelled"
		return
	fi
	if ! site_file "$name"; then
		printf '\n  %s%s is taken — nothing copied.%s\n' "$YE" "$SFN" "$R"
		term_close "${SFN##*/} exists" "$YE"
		return
	fi
	dest=$SFN
	[[ $LAYOUT != sites-available ]] && dest="$SFN.disabled"
	printf '\n'
	if [[ -r $f ]]; then
		run_shown w_root "$dest" cp -- "$f" "$dest"
	else
		run_shown as_root cp -- "$f" "$dest"
	fi || {
		term_close "could not write $dest" "$RE"
		return
	}
	ask a "  Edit it now (server_name, ports)? [Y/n] "
	if [[ $a != [nN]* ]]; then
		edit_file "$dest"
		printf '\n'
	fi
	ask a "  Enable it now? [y/N] "
	if [[ $a != [yY]* ]]; then
		term_close "${dest##*/} created (disabled)" "$GR"
		return
	fi
	if [[ $LAYOUT == sites-available ]]; then
		enable_link "$dest" || {
			term_close "copied, but the link failed" "$RE"
			return
		}
	else
		run_shown w_root "$dest" mv -- "$dest" "$SFN" || {
			term_close "copied, but enabling failed" "$RE"
			return
		}
	fi
	apply_flow
	applied_close "$name created"
}

do_rename() { # n : rename a site's file (its sites-enabled link follows)
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here n "rename works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} st=${S_STATE[$GI]} name dest old new
	case ${S_KIND[$i]} in
	main | enabled-only | linked)
		toast "$n is not in ${SITE_DIR##*/} — rename it by hand" "$YE"
		return
		;;
	esac
	if [[ $st == broken ]]; then
		toast "$n links to a file that is gone — d removes it" "$YE"
		return
	fi
	old="$CD/sites-enabled/$n"
	if [[ ${S_KIND[$i]} == avail && $st == enabled && ! -L $old ]]; then
		toast "sites-enabled/$n is a copy, not a link — rename it by hand" "$YE"
		return
	fi
	term_open "Rename site — $n"
	ask name "  new name     " "$n"
	if [[ $name == "$n" || -z $name ]]; then
		printf '\n  unchanged.\n'
		term_close "rename cancelled"
		return
	fi
	if ! ok_name "$name"; then
		printf '\n  %s"%s" is not a plain file name — cancelled.%s\n' "$YE" "$name" "$R"
		term_close "rename cancelled"
		return
	fi
	if ! site_file "$name"; then
		printf '\n  %s%s is taken — nothing renamed.%s\n' "$YE" "$SFN" "$R"
		term_close "${SFN##*/} exists" "$YE"
		return
	fi
	dest=$SFN
	[[ $LAYOUT != sites-available && $st == disabled ]] && dest="$SFN.disabled"
	printf '\n'
	run_shown w_root "$f" mv -- "$f" "$dest" || {
		term_close "could not rename $n" "$RE"
		return
	}
	if [[ ${S_KIND[$i]} == avail && $st == enabled ]]; then
		new="$CD/sites-enabled/${dest##*/}"
		if ! run_shown w_root "$old" rm -f -- "$old" || ! run_shown w_root "$new" ln -s "$dest" "$new"; then
			term_close "renamed, but relinking failed — check sites-enabled" "$RE"
			return
		fi
	fi
	if [[ $st != enabled ]]; then
		term_close "$n renamed to ${dest##*/}" "$GR"
		return
	fi
	apply_flow
	applied_close "$n renamed to ${dest##*/}"
}

activate() { # Enter / o / second click
	if [[ $NGX != ok ]]; then
		start_scan
		return
	fi
	if ! sel_gi; then
		if ((SHEET == 0)) && [[ -n $SITE_DIR ]]; then do_new; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0) if [[ ${S_STATE[$GI]} == broken ]]; then do_remove; else do_edit; fi ;;
	1) do_edit ;;
	2) do_follow ;;
	3)
		case $GI in
		0) do_toggle ;;
		1) do_reload ;;
		2) do_test ;;
		3) do_dump ;;
		4) do_version ;;
		esac
		;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:t) do_toggle ;;
	KEY:e) do_edit ;;
	KEY:v) do_view ;;
	KEY:L) do_follow ;;
	KEY:x) do_clear_log ;;
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
	KEY:I) do_import ;;
	KEY:C) do_copy ;;
	KEY:n) do_rename ;;
	KEY:R) do_reload ;;
	KEY:T) do_test ;;
	KEY:O) sheet_jump "opens ssl for a site with a certificate" ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
cli_verb() { # verb [site] : (act_cli, lib/tui.sh)
	local v=$1 n=${2:-} i gi=-1 hits=0
	scan_apply <<EOF
$(scan_job)
EOF
	SHEET=3
	case $v in
	test)
		need_bin || return
		do_test
		cli_done "$RC"
		return
		;;
	reload) do_reload ;;
	start | stop)
		case $v:$RUNNING in
		start:running) cli_same "nginx is already running" ;;
		stop:stopped) cli_same "nginx is not running" ;;
		start:stopped | stop:running) service_toggle ;;
		*) cli_bad "cannot tell whether nginx runs" ;;
		esac
		;;
	esac
	[[ $v == *able ]] || return 0
	need_ngx || return
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do [[ $n == "${S_NAME[$i]}" ]] && gi=$i hits=$((hits + 1)); done
	if ((hits > 1)); then
		cli_bad "$hits site files are named $n: use the tool"
	elif ((gi < 0)); then
		cli_bad "no site named \"$n\" (see --list)"
	elif [[ ${S_STATE[$gi]} == "${v}d" ]]; then
		cli_same "$n is already ${v}d"
	else
		cli_ok "$v $n, and reload nginx when its config test passes?" && site_toggle "$gi"
	fi
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'nginx: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin nginx "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $NGX != ok ]]; then
		ck_add unknown - "$NGX_ERR"
		ck_end
		return
	fi
	case $RUNNING in
	running) ck_add ok service "running" ;;
	stopped) ck_add crit service "nginx is not running" ;;
	*) ck_add unknown service "cannot tell whether nginx runs" ;;
	esac
	case $TEST in
	ok) ck_add ok config "nginx -t passes" ;;
	failed) ck_add crit config "nginx -t fails: $TEST_MSG" ;;
	*) ck_add unknown config "nginx -t could not run${TEST_MSG:+: $TEST_MSG}" ;;
	esac
	ck_end
}

# Every server block and upstream of the files on stdin ("state<TAB>path", the
# main file first), for print_json: the sheets show files, but one file can hold
# several servers. Fields are split by \034, since a name may hold a "|":
#   V state file names listen tls targets roots certificates redirect addresses
#   U state name servers      X path = could not be read
BLOCKS_AWK='
function word(s) { sub(/^[ \t]+/, "", s); sub(/[ \t].*/, "", s); return s }
function rest(s) { sub(/^[ \t]*[^ \t]+[ \t]*/, "", s); gsub(/[ \t]+/, " ", s); sub(/ $/, "", s); return s }
function add(list, w) { return index(" " list " ", " " w " ") ? list : list (list == "" ? "" : " ") w }
function stmt(s,   w, v, f, n, a, i) {
	sub(/^[ \t]+/, "", s)
	w = word(s); v = rest(s)
	if (w == "include") { include(word(v)); return }
	# A server marked "down" gets no requests: nobody has to listen there.
	if (upstream != "" && st[d] == "upstream") { if (w == "server" && (" " v " ") !~ / down /) ups[on, upstream] = add(ups[on, upstream], word(v)); return }
	if (!srv) return
	if (w == "server_name") { n = split(v, a, " "); for (i = 1; i <= n; i++) names = add(names, a[i]) }
	else if (w == "listen") {
		f = word(v)
		if (f !~ /^unix:/) {
			if (f ~ /^[0-9]+(-[0-9]+)?$/) f = "*:" f
			else if (f !~ /:[0-9]+(-[0-9]+)?$/) f = f ":80"
			addrs = add(addrs, f)
			sub(/^.*:/, "", f)
		}
		ports = add(ports, f)
		if ((" " v " ") ~ / (ssl|quic) / || f == 443) tls = 1
	} else if (w ~ /^(proxy|fastcgi|grpc|uwsgi|scgi)_pass$/) targets = add(targets, word(v))
	else if (w == "root") roots = add(roots, word(v))
	else if (w == "ssl_certificate") { cert = add(cert, word(v)); tls = 1 }
	else if (w == "return" && ret == "" && v ~ /^30[12378] /) ret = rest(v)
}
function lost(f) { if (on && !(f in gone)) { gone[f] = 1; print "X" S f } }
function include(f,   cmd, l, all, n, a, i, keep, g) { # a path or a pattern
	if (f !~ /^(\/|[A-Za-z]:)/) f = dir "/" f
	gsub(/\/\/+/, "/", f)
	all = f
	if (f ~ /[*?[]/) {
		if (f !~ /^[]A-Za-z0-9_.:\/*?[+-]+$/) { lost(f); return } # it goes to a shell
		g = f; sub(/\/[^\/]*$/, "", g)
		cmd = "for f in " f "; do [ ! -f \"$f\" ] || echo \"$f\"; done; d=" g "; [ ! -d \"$d\" ] || { [ -r \"$d\" ] && [ -x \"$d\" ]; } || echo \"!\""
		all = ""
		while ((cmd | getline l) > 0) { if (l == "!") lost(g); else all = all (all == "" ? "" : "\n") l }
		close(cmd)
	}
	n = split(all, a, "\n")
	for (i = 1; i <= n; i++) {
		if (srv || upstream != "") { parse(a[i]); continue }
		# Outside a server: the sites come on stdin, under sites-available.
		g = a[i]; sub(/\/sites-enabled\//, "/sites-available/", g)
		if ((a[i] in seen) || (g in seen)) continue
		seen[a[i]] = 1
		keep = file; file = a[i]; parse(file); file = keep
	}
}
function open_block(s) {
	st[++d] = word(s)
	if (st[d] == "server" && !srv) { srv = d; names = ports = addrs = targets = roots = cert = ret = ""; tls = 0 }
	else if (st[d] == "upstream") { upstream = rest(s); if (!((on, upstream) in ups)) { ups[on, upstream] = ""; uo[++un] = upstream; us[un] = on } }
}
function shut() {
	if (srv && d == srv) {
		print "V" S state S file S names S (ports == "" ? 80 : ports) S tls S targets S roots S cert S ret S (addrs ports == "" ? "*:80" : addrs)
		srv = 0
	}
	if (d > 0 && st[d] == "upstream") upstream = ""
	if (d > 0) d--
}
function parse(path,   line, c, k, q, buf, p, r) { # the characters that end a statement, outside quotes
	if (deep >= 5) return
	deep++
	while ((r = (getline line < path)) > 0) {
		sub(/\r$/, "", line); gsub(/\034/, " ", line)
		k = length(line); p = " "
		for (j[deep] = 1; j[deep] <= k; j[deep]++) {
			c = substr(line, j[deep], 1)
			if (c == "\\" && j[deep] < k) { # the next character means nothing here
				c = substr(line, ++j[deep], 1)
				buf = buf (c == "\"" || c == "\047" || c == "\\" ? "" : "\\") c; c = "\\"
			}
			else if (q != "") { if (c == q) q = ""; else buf = buf c }
			else if ((c == "\"" || c == "\047") && p ~ /[ \t;{}]/) q = c # only where a word starts
			else if (c == "#" && p ~ /[ \t;{}]/) break
			else if (c == ";") { stmt(buf); buf = "" }
			else if (c == "{" && p != "$") { open_block(buf); buf = "" }
			else if (c == "}" && buf !~ /\$\{[^}]*$/) { shut(); buf = "" }
			else buf = buf c
			p = c
		}
		if (q == "") buf = buf " "
	}
	close(path)
	if (r < 0) lost(path)
	deep--
}
BEGIN { FS = "\t"; S = "\034" }
{ ls[++nl] = $1; lf[nl] = $2; seen[$2] = 1 }
END {
	for (x = 1; x <= nl; x++) {
		state = ls[x]; file = lf[x]; on = state != "disabled"; d = srv = 0; upstream = ""
		if (state == "closed") lost(file); else parse(file)
	}
	for (i = 1; i <= un; i++) print "U" S (us[i] ? "enabled" : "disabled") S uo[i] S ups[us[i], uo[i]]
}
'
blocks() { # every server block of the sites, every upstream
	local i k seen=$'\n'"$CONF"$'\n'
	{
		printf 'enabled\t%s\n' "$CONF"
		for ((i = 0; i < ${#S_PATH[@]}; i++)); do
			[[ ${S_STATE[$i]} == broken || $seen == *$'\n'"${S_PATH[$i]}"$'\n'* ]] && continue
			seen+="${S_PATH[$i]}"$'\n'
			printf '%s\t%s\n' "${S_STATE[$i]}" "${S_PATH[$i]}"
		done
		for k in sites-available sites-enabled conf.d http.d servers; do # a folder that hides its sites
			[[ -d $CD/$k ]] && ! [[ -r $CD/$k && -x $CD/$k ]] && printf 'closed\t%s\n' "$CD/$k"
		done
	} | LC_ALL=C awk -v dir="$CD" "$BLOCKS_AWK"
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i a b c d e f g h k l m bl lost="" fs=$'\034'
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'nginx: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open nginx
	js_val state "$NGX" error "$NGX_ERR"
	if [[ $NGX != ok ]]; then
		js_close
		return 1
	fi
	js_val nginx_version "$NVER" running "$RUNNING" config_file "$CONF" service "$SVC" test "$TEST" \
		test_message "$TEST_MSG" layout "$LAYOUT"
	bl=$(blocks)
	while IFS=$fs read -r a b; do [[ $a == X ]] && lost+="${lost:+ }$b"; done <<<"$bl"
	js_val not_read "$lost"
	js_table sites
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do
		js_row name "${S_NAME[$i]}" state "${S_STATE[$i]}" tls? "$((S_SSL[i] ? 1 : 0))" listen "${S_LISTEN[$i]}" \
			server_names "${S_NAMES[$i]}" proxy "${S_PROXY[$i]}" root "${S_ROOT[$i]}" certificate "${S_CERT[$i]}" \
			file "${S_PATH[$i]}"
	done
	js_table servers # one per server block; "sites" is one per file
	while IFS=$fs read -r a b c d e f g h k l m; do
		[[ $a == V ]] && js_row names "$d" listen "$e" listen_on "$m" tls? "$f" targets "$g" root "$h" certificate "$k" redirect "$l" state "$b" file "$c"
	done <<<"$bl"
	js_table upstreams
	while IFS=$fs read -r a b c d; do [[ $a == U ]] && js_row name "$c" servers "$d" state "$b"; done <<<"$bl"
	js_table config
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		js_row kind "${C_KIND[$i]}" size_kb# "${C_KB[$i]}" file "${C_PATH[$i]}"
	done
	js_table logs
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		js_row kind "${G_KIND[$i]}" size_kb# "${G_KB[$i]#-1}" file "${G_PATH[$i]}"
	done
	js_close
}

print_plain() {
	local i n st ssl kb
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "NGINX MANAGER" "$TOOLBOX_VERSION"
	if [[ $NGX != ok ]]; then
		printf '  %s\n\n' "$NGX_ERR"
		return 1
	fi
	printf '  nginx %s · %s · config %s · %s · test %s\n' "${NVER:-?}" "${RUNNING:-unknown}" \
		"$CONF" "$SVC" "${TEST:-not run}"
	[[ -n $TEST_MSG ]] && printf '  %s\n' "$TEST_MSG"

	printf '\n  SITES (%s, layout %s)\n' "${#S_NAME[@]}" "$LAYOUT"
	printf '  %-28s %-9s %-6s %-14s %s\n' NAME STATE TLS LISTEN SERVER_NAMES
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do
		n=${S_NAME[$i]}
		((${#n} > 28)) && n="${n:0:27}~"
		ssl=no
		((S_SSL[i])) && ssl=yes
		printf '  %-28s %-9s %-6s %-14s %s\n' "$n" "${S_STATE[$i]}" "$ssl" "${S_LISTEN[$i]:--}" "${S_NAMES[$i]:--}"
	done

	printf '\n  CONFIG (%s)\n' "${#C_PATH[@]}"
	printf '  %-9s %-9s %s\n' KIND SIZE_KB FILE
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		printf '  %-9s %-9s %s\n' "${C_KIND[$i]}" "${C_KB[$i]:--}" "${C_PATH[$i]}"
	done

	printf '\n  LOGS (%s)\n' "${#G_PATH[@]}"
	printf '  %-7s %-9s %s\n' KIND SIZE_KB FILE
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		kb=${G_KB[$i]:-?}
		[[ $kb == -1 ]] && kb=missing
		printf '  %-7s %-9s %s\n' "${G_KIND[$i]}" "$kb" "${G_PATH[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh nginx in a terminal for the interactive UI."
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
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'nginx: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'nginx: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'nginx: ./cli.sh nginx --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="NGINX MANAGER"
	TUI_DWG="NGX-003"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	--check)
		shift
		tool_check "$@"
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli nginx "$@"
			exit $?
		fi
		printf 'nginx: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
