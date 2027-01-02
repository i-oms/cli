#!/usr/bin/env bash
# ============================================================================
#  APP MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Apps kept alive by pm2 or supervisord, and gunicorn / uwsgi / puma masters.
#  Sheets 01 apps   02 logs   03 config   04 startup (boot hook, saved list)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: logs · open · edit · save the list / boot hook
#         t start / stop      R restart, or reload one by one (pm2 cluster)
#         i new app   d delete   x scale (pm2 cluster)   c flush logs
#         L logs   v view   e edit the config   T check it   U restore a backup
#         A start at boot on/off   S ask as root   O open the related tool
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list   plain table (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    PM2_HOME, PM2_BIN, SUPERVISORCTL_BIN, SUPERVISOR_CONF, APPS_RESTARTS
#         (default 5: restarts by pm2 itself that make a loop)
#  Needs  nothing by itself; what pm2 and supervisorctl can do when they exist.
#         It never starts a pm2 daemon to look, and never shows env values.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "App Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists (see tools/nginx/run.sh).
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared libraries, resolved from this script (never $PWD). A lone copy of this
# folder still prints its table with --list; only the TUI needs lib/tui.sh.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/check.sh
[[ -r ${SCRIPT_DIR}/../../lib/check.sh ]] && . "${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/ports.sh
[[ -r ${SCRIPT_DIR}/../../lib/ports.sh ]] && . "${SCRIPT_DIR}/../../lib/ports.sh"
# shellcheck source=../../lib/files.sh
[[ -r ${SCRIPT_DIR}/../../lib/files.sh ]] && . "${SCRIPT_DIR}/../../lib/files.sh"
WF_DIR=${APPS_BACKUPS:-"${SCRIPT_DIR}/backups"} # lib/files.sh
# Inside a pm2 app these name a pipe that is not ours: every node started here would abort.
unset NODE_CHANNEL_FD NODE_CHANNEL_SERIALIZATION_MODE NODE_UNIQUE_ID

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
# Without the library nothing can mask a secret, so nothing that may hold one is shown.
[[ -n ${_TUI_LIB_LOADED:-} ]] || act_mask() { ACT_AM="${1:+(hidden)}"; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() { shift && "$@"; }
[[ -n ${_PT_LIB_LOADED:-} ]] || pt_collect() { return 1; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 apps  1 logs  2 config  3 startup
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
TUI_NAME="App Manager"
SUBTITLE="apps kept alive by pm2 and supervisord"
SHEET_FULL=(APPS LOGS CONFIG STARTUP)
SHEET_ABBR=(APPS LOGS CONF BOOT)
SHEET_COUNTED=(1 1 1 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="logs"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0)
SUDO_SCAN=0 # S: the scan asks as root (sudo -n)
SUDO=${SUDO:-}
FX=${APPS_FIXTURES:-} # recorded output instead of the programs (tools/apps/AGENTS.md)
FXR=${FX:+$FX/root}   # and the root folder its files are under
LOOP_N=${APPS_RESTARTS:-5}
[[ $LOOP_N =~ ^[1-9][0-9]{0,5}$ ]] || LOOP_N=5
LOOP_SECS=600 # a restart longer ago than this is no loop

ME="" MYUID=${EUID:-1} INITSYS="" NOTE=""
M_KIND=() M_USER=() M_HOME=() M_VER=() M_PID=() M_ST=() M_BIN=() M_AS=() M_NOTE=() M_PORTS=() M_SECS=()
A_M=() A_NAME=() A_ST=() A_WHY=() A_RST=() A_SECS=() A_CPU=() A_MEM=() A_N=() A_UP=() A_MODE=()
A_USER=() A_CWD=() A_PORT=() A_FLAG=() A_CONF=() A_AUTO=() A_SRV=() A_CMD=() A_ORD=()
I_APP=() I_ID=() I_PID=() I_ST=() I_SECS=() I_RST=() I_CPU=() I_MEM=()
G_APP=() G_M=() G_KIND=() G_PATH=() G_KB=()
C_M=() C_KIND=() C_PATH=() C_SUM=() C_APPS=()
B_M=() B_KIND=() B_NAME=() B_ST=() B_CODE=() B_TEXT=() B_ARG=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

ap_on_win() {
	[[ -n $FX ]] && return 1
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

# --- Running a manager's own program ------------------------------------------
# A pm2 daemon and a supervisord belong to a user. Whatever talks to one runs as
# that user, never as root: its folder may hold a program, a plugin or a config
# that this user chose.
# Another user's program must not hold our terminal: it could read root's keys
# from it, or type into it. It gets a new session (so no /dev/tty) and no input.
# The job is no group leader there, so setsid keeps its pid and can be waited for.
# shellcheck disable=SC2016
SESS_SH='"$@" </dev/null & p=$!; s=0; trap "s=1; kill -TERM -$p 2>/dev/null || kill -TERM $p 2>/dev/null" INT TERM HUP; while :; do wait $p; r=$?; [ $s = 1 ] || exit $r; s=0; done'
UA=()     # the command prefix that becomes the user ("" = we are that user)
UA_WHY="" # why it cannot be done
SUDO_ASK=1
ap_user_ok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*[$]?$ ]]; }
user_argv() { # user home : -> UA ; 1 when we may not (UA_WHY)
	local -a e su=() ses=()
	UA=() UA_WHY=""
	[[ -z $1 || $1 == "$ME" ]] && return 0
	ap_user_ok "$1" || {
		UA_WHY="its user has a name this tool does not pass on"
		return 1
	}
	# Without a question when nobody can answer it.
	if ((MYUID != 0)); then
		su=(sudo)
		if ((SUDO_ASK == 0)) || ((${CLI_ON:-0} && ! ${CLI_TTY:-0})); then su=(sudo -n); fi
	fi
	# Nothing of this shell's environment goes along.
	e=(env -i "HOME=$2" "USER=$1" "LOGNAME=$1" "PATH=$PATH" "LANG=${LANG:-C}")
	if [[ $1 == root ]]; then
		UA=("${su[@]+"${su[@]}"}" "${e[@]}")
		return 0
	fi
	if command -v setsid >/dev/null 2>&1; then
		ses=(setsid)
	elif [[ -x /usr/bin/perl ]]; then # macOS
		ses=(/usr/bin/perl -MPOSIX=setsid -e 'setsid() > 0 or exit 126; exec { $ARGV[0] } @ARGV; exit 127')
	else
		UA_WHY="neither setsid nor perl is here to keep a program of $1 away from this terminal: ask as $1"
		return 1
	fi
	# Root starts the session, then becomes the user: never the other way round.
	UA=("${su[@]+"${su[@]}"}" sh -c "$SESS_SH" sh "${ses[@]}")
	if command -v runuser >/dev/null 2>&1; then
		UA+=(runuser -u "$1" -- "${e[@]}")
	elif command -v sudo >/dev/null 2>&1; then
		UA+=(sudo -n -u "$1" "${e[@]}")
	else UA+=(su -s /bin/sh -c 'exec "$0" "$@"' -- "$1" "${e[@]}"); fi
}

p2_home_of() { # pm2-home -> P2U, the user's own home folder
	P2U=${1%/}
	P2U=${P2U%/.pm2}
}

p2_run() { # manager index, pm2 arguments… (only while its daemon lives, or on request)
	local i=$1 b=${M_BIN[$1]}
	shift
	p2_home_of "${M_HOME[$i]}"
	user_argv "${M_AS[$i]}" "$P2U" || return 1
	# The toolbox's own variables must not end up in an app's environment, and
	# "env node" has to find the node beside this pm2.
	(
		unset "${!TOOLBOX_@}" ACT_LOGF CLI_ON GATE
		cd / 2>/dev/null
		[[ -n ${P2_CWD:-} ]] && { cd -- "$P2_CWD" || exit 1; }
		PATH="$PATH:${b%/*}"
		${UA[@]+"${UA[@]}"} env "PM2_HOME=${M_HOME[$i]}" "PATH=$PATH" NO_COLOR=1 "$b" --no-color "$@"
	)
}

sc_run() { # manager index, supervisorctl arguments…
	local i=$1
	shift
	user_argv "${M_AS[$i]}" / || return 1
	(
		cd / 2>/dev/null
		${UA[@]+"${UA[@]}"} "${M_BIN[$i]}" -c "${M_HOME[$i]}" "$@" </dev/null
	)
}

# Only a regular file, at most 16 MB of it, and not for ever: a pipe or a device
# under that name must not hold the scan.
# shellcheck disable=SC2016
CAT_SH='[ -f "$1" ] && [ -r "$1" ] || exit 1; exec dd if="$1" bs=65536 count=256 2>/dev/null'
ap_cat() { # manager-user file : its text, read as that user when we ask for others
	UA=()
	if [[ -z $FX && -n $1 && $1 != "$ME" ]] && ((MYUID == 0 || SUDO_SCAN)); then user_argv "$1" / || return 1; fi
	ut_tmo 10 ${UA[@]+"${UA[@]}"} sh -c "$CAT_SH" sh "$FXR$2" </dev/null 2>/dev/null
}

path_plain() { # path : no control characters in it, C1 ones neither
	local LC_ALL=C
	[[ $1 != *[[:cntrl:]]* && $1 != *$'\302'[$'\200'-$'\237']* ]]
}

# --- Parsers (stdin -> lines; tested on recorded output) -------------------------
# Fields are separated by "|"; one inside a value becomes "!", a control
# character "?", so nothing a program is called can add a line or an escape.

# The processes: "pid ppid user cpu rss etime args". Out:
#   P|pid|ppid|user|cpu|rss|secs   every process, without its arguments
#   D|pid|user|version|home        a pm2 daemon (it names its folder in its title)
#   V|pid|user|program|config      a supervisord
#   W|pid|kind|args                gunicorn, uwsgi or puma, masters and workers
PS_AWK='
function secs(t,   d, n, a) {
	d = 0
	if (t !~ /^[0-9]+(-[0-9]+)?(:[0-9]+)*$/) {
		if (match(t, /^[0-9]+d/)) return substr(t, 1, RLENGTH - 1) * 86400 + substr(t, RLENGTH + 1) * 3600 # busybox
		if (match(t, /^[0-9]+h/)) return substr(t, 1, RLENGTH - 1) * 3600 + substr(t, RLENGTH + 1) * 60
		return ""
	}
	if ((n = index(t, "-"))) { d = substr(t, 1, n - 1); t = substr(t, n + 1) }
	n = split(t, a, ":")
	return d * 86400 + (n == 3 ? a[1] * 3600 + a[2] * 60 + a[3] : n == 2 ? a[1] * 60 + a[2] : a[1])
}
function kb(v) {
	if (v ~ /m$/) return (v + 0) * 1024
	if (v ~ /g$/) return (v + 0) * 1048576
	return v + 0
}
function base(p) { sub(/^.*\//, "", p); return p }
{
	gsub(/[\001-\010\013-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?"); gsub(/\|/, "!")
	if ($1 !~ /^[0-9]+$/) next
	print "P|" $1 "|" $2 "|" $3 "|" $4 "|" kb($5) "|" secs($6)
	a = $0
	for (i = 1; i <= 6; i++) sub(/^[ \t]*[^ \t]+/, "", a)
	sub(/^[ \t]+/, "", a)
	if (substr(a, 1, 1) == "{" && (i = index(a, "} "))) a = substr(a, i + 2) # busybox: "{name} command"
	if (a ~ /^PM2 v[^ ]*: God Daemon \(/) {
		v = a; sub(/^PM2 v/, "", v); sub(/:.*/, "", v)
		h = a; sub(/^[^(]*\(/, "", h)
		if (h !~ /\)[ ]*$/) h = ""; else sub(/\)[ ]*$/, "", h)
		print "D|" $1 "|" $3 "|" v "|" h
		next
	}
	n = split(a, w, " ")
	b1 = base(w[1]); b2 = n > 1 ? base(w[2]) : ""
	k = b1 ~ /^(python|pypy|ruby)[0-9.]*$/ ? 2 : 1
	b = k == 2 ? b2 : b1
	if (b == "supervisord") {
		c = ""
		for (i = k + 1; i <= n; i++) {
			if (w[i] == "-c" || w[i] == "--configuration") c = w[i + 1]
			else if (w[i] ~ /^--configuration=/) { c = w[i]; sub(/^[^=]*=/, "", c) }
			else if (w[i] ~ /^-c./) c = substr(w[i], 3)
		}
		print "V|" $1 "|" $3 "|" w[k] "|" c
	} else if (b == "gunicorn" || a ~ /^gunicorn: (master|worker)/) print "W|" $1 "|gunicorn|" a
	else if (b ~ /^uwsgi(-core)?$/) print "W|" $1 "|uwsgi|" a
	else if (a ~ /^puma [0-9]/ || a ~ /^puma: cluster worker/) print "W|" $1 "|puma|" a
}'

# pm2 jlist, or its dump file with -v dump=1, without ever holding the rest: the
# text is split at the quotes, a value is kept only when its key is asked for.
# Every environment value passes by here and goes nowhere. Out, per process:
#   N|mgr|name|id|pid|status|restarts|secs up|mem KB|cpu|mode|script|cwd|out|err|
#     namespace|args|interpreter|module|self restarted|exit code|autorestart|user
JL_AWK='
function put(v,   k) {
	if (d == D + 1 && typ[d] == "a" && (key[D] == "args" || key[D] == "node_args") && where()) {
		k = key[D]; sep = ((k, "x") in got) ? " " : ""; got[k, "x"] = 1
		# One argument NAME=a value: its blanks end here. After -c it is a command line.
		if (v ~ /^[A-Za-z_][A-Za-z0-9_]*=/ && last !~ /^-[a-z]*c$/) sub(/=.*/, "=***", v)
		last = v; f[k] = f[k] sep v
		return
	}
	if (d == 2 && (key[2] == "name" || key[2] == "pid" || key[2] == "pm_id")) f[key[2]] = v
	else if (!dump && d == 3 && key[2] == "monit" && key[3] ~ /^(memory|cpu)$/) f[key[3]] = v
	else if (d == D && where() && key[d] ~ /^(status|restart_time|pm_uptime|created_at|exec_mode|pm_exec_path|pm_cwd|pm_out_log_path|pm_err_log_path|namespace|args|exec_interpreter|pmx_module|exit_code|autorestart|name)$/) f[key[d]] = v
}
function where() { return dump || key[2] == "pm2_env" }
function wanted() {
	if (typ[d] == "o" && want[d]) return 1 # a key
	if (dump ? d >= 2 && d <= 3 : d == 2 || (d == 3 && (key[2] == "monit" || key[2] == "pm2_env")) || (d == 4 && key[2] == "pm2_env" && (key[3] == "args" || key[3] == "node_args"))) return d < 3 + !dump || typ[d] == "a"
	return 0
}
function clean(s) {
	gsub(/\\u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]|\\[bfnrt]/, "?", s)
	gsub(/\\"/, "\"", s); gsub(/\\\//, "/", s); gsub(/\\\\/, "\\", s)
	gsub(/[\001-\037\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); gsub(/\|/, "!", s)
	return s
}
function num(v) { return v ~ /^-?[0-9]+(\.[0-9]+)?$/ ? v + 0 : "" }
function flush(   up, gap) {
	up = num(f["pm_uptime"]) == "" ? "" : now - f["pm_uptime"] / 1000
	if (up != "" && up < 0) up = 0
	gap = num(f["created_at"]) == "" || up == "" ? 0 : (f["pm_uptime"] - f["created_at"] > 1000)
	if (f["name"] == "" && f["pm_exec_path"] == "") return
	printf "N|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n", mgr, f["name"], f["pm_id"], f["pid"] + 0 ? f["pid"] : "", f["status"], num(f["restart_time"]), up == "" ? "" : sprintf("%.0f", up), num(f["memory"]) == "" ? "" : sprintf("%.0f", f["memory"] / 1024), num(f["cpu"]), f["exec_mode"] ~ /cluster/ ? "cluster" : "fork", f["pm_exec_path"], f["pm_cwd"], f["pm_out_log_path"], f["pm_err_log_path"], f["namespace"], (f["node_args"] == "" ? "" : f["node_args"] " ") f["args"], f["exec_interpreter"], f["pmx_module"] == "true", gap, num(f["exit_code"]), f["autorestart"] != "false", ""
}
function lit() { if (tok != "") { put(clean(tok)); tok = "" } }
function outside(s,   i, n, c) {
	n = length(s)
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c == "{" || c == "[") {
			lit(); d++; typ[d] = c == "{" ? "o" : "a"; key[d] = ""; want[d] = c == "{"
			if (d == 1) ok = 1
			if (d == 2) { split("", f); split("", got); last = "" }
		} else if (c == "}" || c == "]") { lit(); if (d == 2 && c == "}") flush(); d-- }
		else if (c == ",") { lit(); want[d] = typ[d] == "o" }
		else if (c == ":") want[d] = 0
		else if (c !~ /[ \t\r\n]/) tok = tok c
	}
}
BEGIN { RS = "\""; D = dump ? 2 : 3 }
!in_s { outside($0); in_s = 1; str = ""; keep = wanted(); next }
{
	n = 0
	for (i = length($0); i > 0 && substr($0, i, 1) == "\\"; i--) n++
	if (n % 2) { if (keep) str = str $0 "\""; next } # that quote belongs to the text
	if (keep) {
		str = clean(str $0)
		if (typ[d] == "o" && want[d]) key[d] = str; else put(str)
	}
	in_s = 0; str = ""
}
END { if (ok && d == 0) print "K|" mgr }'

# supervisorctl status -> U|mgr|name|state|pid|secs|text
SS_AWK='
{
	gsub(/[\001-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?"); gsub(/\|/, "!")
	if (!match($0, /[ ]+(STOPPED|STARTING|RUNNING|BACKOFF|STOPPING|EXITED|FATAL|UNKNOWN)([ ]|$)/)) next
	n = substr($0, 1, RSTART - 1); t = substr($0, RSTART); sub(/^[ ]+/, "", t)
	s = t; sub(/[ ].*/, "", s); sub(/^[A-Z]+[ ]*/, "", t)
	p = u = ""
	if (match(t, /^pid [0-9]+/)) p = substr(t, 5, RLENGTH - 4)
	if (match(t, /uptime .*/)) {
		u = substr(t, RSTART + 7); d = 0
		if (match(u, /^[0-9]+ days?, /)) { d = u + 0; u = substr(u, RLENGTH + 1) }
		split(u, a, ":"); u = d * 86400 + a[1] * 3600 + a[2] * 60 + a[3]; t = ""
	}
	print "U|" mgr "|" n "|" tolower(s) "|" p "|" u "|" t
}'

# The config files of one supervisord, each after a line "\001path". Only names,
# paths and commands leave: environment= and password= are never copied. Out:
#   R|mgr|process name|program|group|file|command|folder|user|autostart|stdout|stderr
#   C|file|the programs in it      Z|child log folder|log file|identifier
#   J|include pattern
SC_AWK='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
function expand(s, prog, grp, n,   o, i, k, w) {
	o = ""
	while ((i = index(s, "%"))) {
		o = o substr(s, 1, i - 1); s = substr(s, i)
		if (substr(s, 2, 1) == "%") { o = o "%"; s = substr(s, 3); continue }
		if (!match(s, /^%\([A-Za-z_0-9]+\)[0-9]*[sd]/)) { o = o "%"; s = substr(s, 2); continue }
		w = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
		k = w; sub(/^%\(/, "", k); sub(/\).*/, "", k); sub(/^.*\)/, "", w)
		if (k == "program_name") o = o prog
		else if (k == "group_name") o = o grp
		else if (k == "here") o = o here[file_of[prog]]
		else if (k == "process_num") o = o sprintf("%" w, n)
		else if (k == "host_node_name") o = o host
		else o = o "%(" k ")s"
	}
	return o s
}
substr($0, 1, 1) == "\001" { file = substr($0, 2); h = file; sub(/\/[^\/]*$/, "", h); here[file] = h; nf++; files[nf] = file; sec = ""; k = ""; next }
{ gsub(/\|/, "!"); gsub(/[\002-\010\013-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?") }
/^[ \t]*[;#]/ || /^[ \t]*$/ { next }
/^\[/ {
	sec = $0; sub(/\].*/, "", sec); sec = trim(substr(sec, 2)); k = ""
	if (sec ~ /^program:/) { p = trim(substr(sec, 9)); if (!(p in file_of)) order[++np] = p; file_of[p] = file; names[file] = names[file] (names[file] == "" ? "" : ", ") p }
	else if (sec ~ /^(group|eventlistener|fcgi-program):/) { names[file] = names[file] (names[file] == "" ? "" : ", ") sec }
	next
}
{
	l = $0; sub(/[ \t];.*$/, "", l)
	if (l ~ /^[ \t]/ && k != "") { v = trim(l); if (k == "files" || k == "command" || k == "programs") val[sec, k] = val[sec, k] " " v; next }
	i = match(l, /[=:]/)
	if (!i) { k = ""; next }
	k = tolower(trim(substr(l, 1, i - 1))); v = trim(substr(l, i + 1))
	if (k ~ /^(environment|password|username)$/) next
	val[sec, k] = v
	if (sec ~ /^group:/ && k == "programs") { g = trim(substr(sec, 7)); n = split(v, a, ","); for (i = 1; i <= n; i++) grp[trim(a[i])] = g }
}
END {
	n = split(val["include", "files"], a, /[ \t]+/)
	for (i = 1; i <= n; i++) if (a[i] != "") print "J|" expand(a[i], "", "", 0)
	z = "supervisord"
	print "Z|" expand(val[z, "childlogdir"], "", "", 0) "|" expand(val[z, "logfile"], "", "", 0) "|" (val[z, "identifier"] == "" ? "supervisor" : val[z, "identifier"])
	for (i = 1; i <= nf; i++) print "C|" files[i] "|" names[files[i]]
	for (i = 1; i <= np; i++) {
		p = order[i]; s = "program:" p
		g = (p in grp) ? grp[p] : p
		c = val[s, "numprocs"] + 0; if (c < 1) c = 1; if (c > 200) c = 200
		b = val[s, "numprocs_start"] + 0
		pn = val[s, "process_name"] == "" ? "%(program_name)s" : val[s, "process_name"]
		for (j = b; j < b + c; j++) {
			x = expand(pn, p, g, j)
			o = expand(val[s, "stdout_logfile"], p, g, j); e = expand(val[s, "stderr_logfile"], p, g, j)
			if (val[s, "redirect_stderr"] ~ /^(true|yes|on|1)$/) e = "NONE"
			print "R|" mgr "|" (g == x ? x : g ":" x) "|" p "|" g "|" file_of[p] "|" expand(val[s, "command"], p, g, j) "|" expand(val[s, "directory"], p, g, j) "|" val[s, "user"] "|" (val[s, "autostart"] !~ /^(false|no|off|0)$/) "|" o "|" e
		}
	}
}'

# Everything above plus L lines (lib/ports.sh), "M|mgr|kind|user|state|pid" and
# "F|mgr|path" (files of the child log folder) -> the rows of the sheets:
#   A|mgr|name|state|why|restarts|secs|cpu|mem|n|up|mode|user|cwd|ports|flags|config|auto|server
#   Y|command and arguments        of the A line before it; masked before it goes on
#   I|app|id|pid|state|secs|restarts|cpu|mem        G|app|mgr|kind|path
#   H|mgr|ports|secs               what the pm2 daemon itself listens on (cluster mode)
# hide(): a command line without NAME=value and -pPASSWORD (a port may stay);
# act_mask knows the rest.
ARGS_AWK='
function hide(s,   n, a, i, w, q, o, c, e) {
	n = split(s, a, " "); o = q = ""
	for (i = 1; i <= n; i++) {
		w = a[i]
		if (q != "") { # the rest of a value with blanks
			if (q == "\\") { if (w !~ /\\$/) q = "" } else if (index(w, q)) q = ""
			continue
		}
		if (match(w, /^["\047]?[A-Za-z_][A-Za-z0-9_]*=/) && RLENGTH < length(w)) {
			e = RLENGTH; c = substr(w, e + 1, 1)
			if (c == "\"" || c == "\047") { if (!index(substr(w, e + 2), c)) q = c }
			else if (w ~ /\\$/) q = "\\"
			c = substr(w, 1, 1) # "NAME=a value", unless it is the command line after -c
			if ((c == "\"" || c == "\047") && a[i - 1] !~ /^-[a-z]*c$/ && !index(substr(w, 2), c)) q = c
			w = substr(w, 1, e) "***"
		} else if (w ~ /^-p./ && w !~ /^-p[0-9][0-9]?[0-9]?[0-9]?[0-9]?$/) w = "-p***"
		o = o (o == "" ? "" : " ") w
	}
	return o
}'
JOIN_AWK="$ARGS_AWK"'
function app(m, name,   k) {
	k = m SUBSEP name
	if (!(k in id)) { id[k] = na++; am[id[k]] = m; an[id[k]] = name }
	return id[k]
}
function inst(a, i, p, s, u, r) {
	ia[ni] = a; ii[ni] = i; ip[ni] = p; is[ni] = s; iu[ni] = u; ir[ni] = r
	if (p != "") own[p] = a
	cnt[a]++
	return ni++
}
function above(p,   n) { # the managed app a process belongs to, "" = none
	for (n = 0; n < 60 && p > 1; n++) { if (p in own) return own[p]; if (!(p in par)) return ""; p = par[p] }
	return ""
}
function where(addr, port) { return addr ~ /^(\*|0\.0\.0\.0|::|\[::\])$/ ? port : (addr ~ /:/ ? "[" addr "]" : addr) ":" port }
function addp(list, w) { return index(" " list " ", " " w " ") ? list : list (list == "" ? "" : " ") w }
function rank(s) { return s ~ /^(errored|fatal|backoff)$/ ? 9 : s == "looping" ? 8 : s == "waiting" ? 7 : s == "exited" ? 6 : s == "stopped" ? 5 : s == "stopping" ? 4 : s == "starting" ? 3 : s == "online" ? 1 : 2 }
function logf(a, m, k, p) { if (p != "" && p !~ /^(NONE|\/dev\/)/ && !((p) in lg)) { lg[p] = 1; out = out "G|" a "|" m "|" k "|" p "\n" } }
function auto_log(a, m, x, k,   i, b) {
	for (i = 1; i <= nfl[m]; i++) { b = fl[m, i]; sub(/^.*\//, "", b); if (index(b, x "-" k "---") == 1) { logf(a, m, k == "stdout" ? "out" : "error", fl[m, i]); return } }
}
BEGIN { FS = "|"; na = ni = 0 }
$1 == "P" { par[$2] = $3; pu[$2] = $4; pc[$2] = $5; pr[$2] = $6; pt[$2] = $7; pid[++np] = $2; next }
$1 == "W" { wk[$2] = $3; wa[$2] = $4; wo[++nw] = $2; next }
$1 == "M" { mk[$2] = $3; mu[$2] = $4; ms[$2] = $5; mp[$2] = $6; if ($3 == "pm2" && $6 != "") god[$6] = $2; if ($5 == "denied" && $6 != "") shut[$6] = 1; next }
$1 == "F" { fl[$2, ++nfl[$2]] = $3; next }
$1 == "L" { if ($2 == "tcp" && $6 != "") { ln++; lp[ln] = $6; lw[ln] = where($4, $5) } next }
$1 == "N" {
	a = app($2, $3); s = $6
	if (s == "waiting restart") s = "waiting"; else if (s == "launching" || s == "one-launch-status") s = "starting"
	if (ms[$2] != "up") s = "saved"
	if ($20 && $7 >= loopn && $8 < loops && s ~ /^(online|starting|waiting)$/) s = "looping"
	i = inst(a, $4, s == "saved" ? "" : $5, s, $5 == "" || s == "saved" ? "" : $8, $7)
	im[i] = $9; ic[i] = $10
	mode[a] = $11; cmd[a] = $12; cwd[a] = $13; args[a] = $17; user[a] = mu[$2]; auto[a] = $22
	if ($19) flag[a] = addp(flag[a], "module")
	if (s == "errored" && $21 != "") why[a] = "exit code " $21
	if ($11 == "cluster" && s == "online" && !((a) in clu)) { clu[a] = 1; nclu[$2]++; lclu[$2] = a }
	if (ms[$2] == "up") { logf(a, $2, "out", $14); logf(a, $2, "error", $15) }
	next
}
$1 == "R" { rk[++nr] = $2 SUBSEP $3; rp[nr] = $4; rg[nr] = $5; rl[nr] = $0; ri[$2, $3] = nr; next }
$1 == "U" { un[++nu] = $0; next }
function conf_of(a, r,   v) {
	split(rl[r], v, "|")
	conf[a] = v[6]; cmd[a] = v[7]; cwd[a] = v[8]; if (v[9] != "") user[a] = v[9]; auto[a] = v[10]
	if (v[11] == "" || v[11] == "AUTO") auto_log(a, v[2], v[3] ~ /:/ ? substr(v[3], index(v[3], ":") + 1) : v[3], "stdout"); else logf(a, v[2], "out", v[11])
	if (v[12] == "" || v[12] == "AUTO") auto_log(a, v[2], v[3] ~ /:/ ? substr(v[3], index(v[3], ":") + 1) : v[3], "stderr"); else logf(a, v[2], "error", v[12])
}
function disp(r) { return rg[r] == rp[r] ? rp[r] : rg[r] ":" rp[r] }
END {
	for (x = 1; x <= nu; x++) {
		split(un[x], v, "|")
		r = ((v[2], v[3]) in ri) ? ri[v[2], v[3]] : 0
		a = app(v[2], r ? disp(r) : v[3])
		if (r) { seen[r] = 1; conf_of(a, r) }
		if (user[a] == "") user[a] = mu[v[2]]
		mode[a] = "-"
		s = v[4]; if (s == "running") s = "online"
		inst(a, v[3], v[5], s, v[6], "")
		if (v[7] != "" && s != "online" && rank(s) >= rank(wst[a])) { why[a] = v[7]; wst[a] = s }
	}
	for (r = 1; r <= nr; r++) {
		if (r in seen) continue
		split(rk[r], v, SUBSEP)
		a = app(v[1], disp(r)); conf_of(a, r); mode[a] = "-"
		if (user[a] == "") user[a] = mu[v[1]]
		inst(a, v[2], "", ms[v[1]] == "up" ? "not loaded" : ms[v[1]] == "down" ? "offline" : "unknown", "", "")
	}
	# Masters of an app server: a process whose parent is not one of the same kind.
	for (x = 1; x <= nw; x++) {
		p = wo[x]
		if (wk[par[p]] == wk[p]) { nwk[par[p]]++; continue }
		mast[++nm] = p
	}
	for (x = 1; x <= nm; x++) {
		p = mast[x]; k = wk[p]; t = wa[p]
		lbl = k (nwk[p] ? ", " nwk[p] " worker" (nwk[p] > 1 ? "s" : "") : "")
		if ((a = above(p)) != "") { srv[a] = lbl; continue }
		for (y = p; y > 1 && !(y in shut) && (y in par); y = par[y]);
		if (y in shut) continue # it belongs to a manager that would not answer
		n = split(t, v, " "); nam = ""
		if (k == "puma") { if (match(t, /\[[^]]*\]/)) nam = substr(t, RSTART + 1, RLENGTH - 2) }
		else for (i = 2; i <= n; i++) {
			if (k == "gunicorn" && v[i] ~ /^[^-\/=]+:[A-Za-z_][A-Za-z_0-9.()]*\]?$/ && v[i] !~ /^(\[|[0-9.]+:)/ && v[i] !~ /:[0-9]+$/) nam = v[i]
			if (k == "uwsgi" && v[i] ~ /^(-w|--module|--wsgi-file|--ini|--yaml|--file)$/ && i < n) nam = v[i + 1]
			if (k == "uwsgi" && v[i] ~ /\.(ini|yaml|yml|xml|json)$/) nam = v[i]
		}
		gsub(/[][]/, "", nam); sub(/^.*\//, "", nam)
		nam = k (nam == "" ? "" : " " nam)
		if (((srvm, nam) in id)) nam = nam " (" p ")"
		a = app(srvm, nam); mode[a] = "-"; cmd[a] = t; user[a] = pu[p]; srv[a] = lbl; auto[a] = ""
		inst(a, p, p, "online", pt[p], "")
	}
	for (p = self; p > 1 && z++ < 60; p = par[p]) { if (p in own) flag[own[p]] = addp(flag[own[p]], "own"); if (!(p in par)) break }
	for (x = 1; x <= ln; x++) {
		if (lp[x] in god) {
			m = god[lp[x]]
			if (nclu[m] == 1) port[lclu[m]] = addp(port[lclu[m]], lw[x]); else hp[m] = addp(hp[m], lw[x])
		} else if ((a = above(lp[x])) != "") port[a] = addp(port[a], lw[x])
	}
	for (x = 1; x <= np; x++) if ((a = above(pid[x])) != "" && mk[am[a]] != "pm2") { tm[a] += pr[pid[x]]; if (pc[pid[x]] != "") tc[a] += pc[pid[x]] }
	for (i = 0; i < ni; i++) {
		a = ia[i]; s = is[i]
		if (s == "online" || s == "looping" || s == "starting") up[a]++
		if (st[a] == "") st[a] = s
		else if (st[a] != s) { mixed[a] = 1; if (rank(s) > rank(st[a])) st[a] = s }
		if (iu[i] != "" && (us[a] == "" || iu[i] + 0 < us[a])) us[a] = iu[i]
		rs[a] += ir[i]; if (ir[i] != "") hasr[a] = 1
		if (im[i] != "") { tm[a] += im[i] } if (ic[i] != "") tc[a] += ic[i]
	}
	for (a = 0; a < na; a++) {
		if (mixed[a] && up[a] && rank(st[a]) < 7) { why[a] = up[a] " of " cnt[a] " run"; st[a] = "partial" }
		print "A|" am[a] "|" an[a] "|" st[a] "|" why[a] "|" (hasr[a] ? rs[a] : "") "|" us[a] "|" (a in tc ? sprintf("%.1f", tc[a]) : "") "|" (a in tm ? sprintf("%.0f", tm[a]) : "") "|" cnt[a] "|" up[a] + 0 "|" mode[a] "|" user[a] "|" cwd[a] "|" port[a] "|" flag[a] "|" conf[a] "|" auto[a] "|" srv[a]
		print "Y|" hide(cmd[a] (args[a] == "" ? "" : " " args[a]))
	}
	for (i = 0; i < ni; i++) print "I|" ia[i] "|" ii[i] "|" ip[i] "|" is[i] "|" iu[i] "|" ir[i] "|" (ic[i] != "" ? ic[i] : pc[ip[i]]) "|" (im[i] != "" ? im[i] : pr[ip[i]])
	printf "%s", out
	for (m in mk) print "H|" m "|" hp[m] "|" pt[mp[m]]
}'

# The live pm2 list against the saved one -> what a "pm2 save" would change.
SAVED_AWK='
BEGIN { FS = "|" }
$1 != "N" || $19 == 1 { next }
{ sig = $3 FS $11 FS $12 FS $13 FS $17; if (!($3 in seen)) { seen[$3] = 1; o[++n] = $3 } }
$2 == "saved" { s[$3]++; b[sig]++; next }
{ l[$3]++; b[sig]-- }
END {
	for (g in b) if (b[g]) { split(g, v, FS); ch[v[1]] = 1 }
	for (i = 1; i <= n; i++) {
		x = o[i]; t = ""
		if (!s[x]) t = x " is not saved"
		else if (!l[x]) t = x " is saved, but gone"
		else if (l[x] != s[x]) t = x " runs " l[x] ", " s[x] " saved"
		else if (x in ch) t = x " has other settings"
		if (t != "") r = r (r == "" ? "" : "; ") t
	}
	print r
}'

# --- Background scan ----------------------------------------------------------
# Read-only. Output for scan_apply, "|"-separated:
#   X|me|init system|note
#   M|kind|user|home or config|version|pid|state|program|run as|note
#   A|… and I|… and G|… and H|… as JOIN_AWK prints them, the command masked
#   C|mgr|kind|path|cksum|apps             B|mgr|kind|name|state|code|text|argument
#   K|path|KB                              size of a log
fx() { # name cmd… : the recorded output instead of the command
	if [[ -n $FX ]]; then
		[[ -r $FX/$1 ]] && cat -- "$FX/$1"
	else
		shift
		"$@"
	fi
}

ps_read() { # "pid ppid user cpu rss etime args" of every process
	if ap_on_win; then
		# No parents, users or arguments here: enough to see that a pid lives.
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' tasklist.exe /FO CSV /NH 2>/dev/null |
			LC_ALL=C awk -F '","' '{ sub(/^"/, "", $1); k = $5; gsub(/[^0-9]/, "", k); if ($2 ~ /^[0-9]+$/) print $2, 0, "-", "-", k, "-", $1 }'
		return
	fi
	ps -Ao pid=,ppid=,user=,pcpu=,rss=,etime=,args= 2>/dev/null && return
	ps -Ao pid=,ppid=,user=,rss=,etime=,args= 2>/dev/null | awk '{ $3 = $3 " -"; print }' # busybox
}

full_user() { # user pid -> FU ; procps cuts a long name to "abcdefg+"
	FU=$1
	[[ $1 == *+ ]] && FU=$(id -nu "$(ps -o uid= -p "$2" 2>/dev/null | tr -d ' ')" 2>/dev/null)
	[[ -n $FU ]] || FU=$1
}

add_mgr() { # kind user home version pid state bin as note -> MI
	MI=${#M_KIND[@]}
	M_KIND+=("$1") M_USER+=("$2") M_HOME+=("$3") M_VER+=("$4") M_PID+=("$5") M_ST+=("$6") M_BIN+=("$7") M_AS+=("$8") M_NOTE+=("$9")
}

p2_find() { # user's home -> PB, the pm2 program
	local c
	PB=${PM2_BIN:-}
	[[ -n $PB ]] && return 0
	PB=$(command -v pm2 2>/dev/null)
	[[ -n $PB ]] && return 0
	for c in "$1"/.nvm/versions/node/*/bin/pm2 /usr/local/bin/pm2 /opt/homebrew/bin/pm2 "$1"/.local/share/pnpm/pm2 "$1"/.bun/bin/pm2; do
		[[ -x $c ]] && PB=$c
	done
	[[ -n $PB ]]
}

p2_folder_of() { # user folder : 0 when that folder is really this user's
	local l own
	[[ -n $FX ]] && return 0
	l=$(LC_ALL=C ls -ldn -- "$2/." 2>/dev/null)
	if [[ -n $l ]]; then
		read -r _ _ own _ < <(printf '%s\n' "$l")
		[[ $own == "$(id -u "$1" 2>/dev/null)" ]]
		return
	fi
	# Not ours to look into: then at least below this user's home.
	ap_user_ok "$1" || return 1
	eval "l=~$1"
	[[ $l == /?* && $2 == "$l"/* ]]
}

scan_pm2() { # -> the pm2 managers, their N lines on RAW
	local tag pid user ver home my="" dir n o d list live up note as i seen="|"
	[[ -n ${PM2_HOME:-} ]] && my=${PM2_HOME%/}
	[[ -n $my || -z ${HOME:-} ]] || my=${HOME%/}/.pm2
	[[ -n $FX ]] && my=/root/.pm2
	local -a du=() dh=() dv=() dp=()
	while IFS='|' read -r tag pid user ver home; do
		[[ $tag == D ]] || continue
		full_user "$user" "$pid"
		# A title is only text: any process may claim to be the daemon of somebody else.
		home=${home%/}
		if [[ -n $home ]] && ! p2_folder_of "$FU" "$home"; then continue; fi
		dp+=("$pid") du+=("$FU") dv+=("$ver") dh+=("$home")
	done < <(printf '%s\n' "$PST")
	# Our own folder first: its daemon may have a cut title, or (Windows) none.
	pid="" ver=""
	for ((i = 0; i < ${#dp[@]}; i++)); do [[ -n $my && ${dh[$i]} == "$my" && ${du[$i]} == "$ME" ]] && pid=${dp[$i]} ver=${dv[$i]} seen+="$i|"; done
	if [[ -z $pid && -n $my && -f $FXR$my/pm2.pid && -r $FXR$my/pm2.pid ]]; then
		read -r n <"$FXR$my/pm2.pid" || true
		n=${n%$'\r'}
		if [[ $n =~ ^[0-9]+$ ]]; then
			for ((i = 0; i < ${#dp[@]}; i++)); do [[ ${dp[$i]} == "$n" && ${du[$i]} == "$ME" ]] && pid=$n ver=${dv[$i]} seen+="$i|"; done
			if ap_on_win && [[ -z $pid ]]; then pid=$(LC_ALL=C awk -v p="$n" '$1 == p && tolower($7) ~ /^(node|bun)(\.exe)?$/ { print p; exit }' <<<"$PSW"); fi
		fi
	fi
	p2_find "${HOME:-}"
	if [[ -n $my && (-n $PB || -n $pid || -d $FXR$my) ]]; then
		if [[ -n $pid ]]; then add_mgr pm2 "$ME" "$my" "$ver" "$pid" up "$PB" "" ""; else add_mgr pm2 "$ME" "$my" "" "" down "$PB" "" ""; fi
	fi
	for ((i = 0; i < ${#dp[@]}; i++)); do
		[[ $seen == *"|$i|"* || -z ${dh[$i]} ]] && continue
		p2_home_of "${dh[$i]}"
		PB=""
		n=up note="" as=${du[$i]}
		if [[ ${du[$i]} == "$ME" ]]; then
			p2_find "$P2U"
			as=""
		elif ((MYUID == 0 || SUDO_SCAN)) || [[ -n $FX ]]; then
			p2_find "$P2U"
		else
			n=denied note="only ${du[$i]} may ask it (S asks as root)"
		fi
		add_mgr pm2 "${du[$i]}" "${dh[$i]}" "${dv[$i]}" "${dp[$i]}" "$n" "$PB" "$as" "$note"
	done
	# A saved list without its daemon is an app that is down; root can see everybody's.
	if ((MYUID == 0)) && [[ -z $FX && -r /etc/passwd ]]; then
		while IFS=: read -r user _ _ _ _ home _; do
			[[ $home == /?* && -f $home/.pm2/dump.pm2 ]] || continue
			for ((i = 0; i < ${#M_KIND[@]}; i++)); do [[ ${M_HOME[$i]} == "$home/.pm2" ]] && continue 2; done
			p2_find "$home"
			add_mgr pm2 "$user" "$home/.pm2" "" "" down "$PB" "$user" ""
		done </etc/passwd
	fi
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ ${M_KIND[$i]} == pm2 ]] || continue
		live="" up=${M_ST[$i]}
		if [[ $up == up && -z ${M_BIN[$i]} && -z $FX ]]; then
			M_ST[i]=denied M_NOTE[i]="its daemon runs, but the pm2 program was not found (PM2_BIN)"
		elif [[ -z $FX ]] && ! user_argv "${M_AS[$i]}" /; then
			M_ST[i]=denied M_NOTE[i]="not asked: $UA_WHY"
		elif [[ -z $FX && ! -S ${M_HOME[$i]}/rpc.sock ]] && ! ap_on_win && { ((MYUID == 0)) || [[ -x ${M_HOME[$i]} || ${M_USER[$i]} == "$ME" ]]; }; then
			# pm2 would not find its daemon there, and start one. One that ends needs a moment.
			sleep 1
			if kill -0 "${M_PID[$i]}" 2>/dev/null || ps -p "${M_PID[$i]}" >/dev/null 2>&1; then
				M_ST[i]=denied M_NOTE[i]="its daemon has no socket in ${M_HOME[$i]}"
			else M_ST[i]=down M_PID[i]="" M_VER[i]="" up=down; fi
		elif [[ $up == up ]]; then
			# "pm2 jlist" starts a daemon when it finds none: only while this one lives.
			if [[ -n $FX ]] || ap_on_win || [[ -d /proc/${M_PID[$i]} ]] || ps -p "${M_PID[$i]}" >/dev/null 2>&1; then
				live=$(fx "jlist.${M_USER[$i]}" ut_tmo 20 p2_run "$i" jlist 2>/dev/null </dev/null |
					sed -n '/^\[[]{]/p' | LC_ALL=C awk -v mgr="$i" -v now="$NOW" "$JL_AWK")
			fi
			[[ $'\n'$live == *$'\n'"K|$i"* ]] || M_ST[i]=denied M_NOTE[i]="its daemon did not answer pm2 jlist"
		fi
		list=$(ap_cat "${M_USER[$i]}" "${M_HOME[$i]}/dump.pm2" 2>/dev/null | LC_ALL=C awk -v mgr=saved -v now="$NOW" -v dump=1 "$JL_AWK")
		case ${M_ST[$i]} in
		up) RAW+=$live$'\n' ;;
		down) RAW+=${list//N|saved|/N|$i|}$'\n' ;;
		esac
		scan_boot_pm2 "$i" "$live" "$list"
	done
}

boot_row() { # mgr kind name state code text argument
	OUT+="B|$1|$2|${3//|/!}|$4|$5|${6//|/!}|${7//|/!}"$'\n'
}

rc_pm2_user() { # -> RCU, whom the OpenRC script of pm2 starts ; 1 = there is none
	RCU=""
	[[ -f $FXR/etc/init.d/pm2 ]] || return 1
	RCU=$(sed -n 's/^[[:space:]]*\(export \)*PM2_USER=["'\'']*\([A-Za-z0-9_.$-]*\).*/\2/p' "$FXR/etc/conf.d/pm2" 2>/dev/null | tail -n 1)
	[[ -n $RCU ]] || RCU=$(sed -n 's/^user=\${PM2_USER:-\([^}]*\)}.*/\1/p' "$FXR/etc/init.d/pm2" 2>/dev/null | head -n 1)
}

p2_is_home() { # user folder : is it ~user/.pm2
	local l
	ap_user_ok "$1" || return 1
	eval "l=~$1"
	[[ $2 == "${l%/}/.pm2" ]]
}

scan_boot_pm2() { # index live saved
	local i=$1 u=${M_USER[$1]} h=${M_HOME[$1]} f="" st="" n t x
	local -a w
	t="starts the apps it has saved with ${M_KIND[$i]} save, after a restart of the machine"
	case ${M_ST[$i]} in
	up) boot_row "$i" daemon "pm2 daemon of $u" running g "pid ${M_PID[$i]}, pm2 ${M_VER[$i]:-?}, folder $h" "" ;;
	down) boot_row "$i" daemon "pm2 daemon of $u" "not running" d "It starts with the first app, or with t on a saved one. This tool does not start it to look." "" ;;
	*) boot_row "$i" daemon "pm2 daemon of $u" "not read" y "${M_NOTE[$i]}" "" ;;
	esac
	# The hook is known by the folder it starts from, whatever the unit is called.
	case $INITSYS in
	systemd)
		f=$(grep -lxF "Environment=PM2_HOME=$h" "$FXR"/etc/systemd/system/*.service 2>/dev/null)
		f=${f%%$'\n'*}
		if [[ -n $f ]]; then
			st=off
			x=${f##*/}
			for n in "$FXR"/etc/systemd/system/*.wants/"$x"; do [[ -L $n ]] && st=on; done
		else st=none; fi
		;;
	openrc)
		st=none
		# One script for the machine; it works out the folder from its user.
		if rc_pm2_user && [[ $RCU == "$u" ]] && p2_is_home "$u" "$h"; then f=$FXR/etc/init.d/pm2 st=off; fi
		for n in "$FXR"/etc/runlevels/*/pm2; do [[ -n $f && -e $n ]] && st=on; done
		;;
	launchd)
		p2_home_of "$h"
		f=$P2U/Library/LaunchAgents/pm2.$u.plist st=on
		[[ -e $f ]] || f="" st=none
		;;
	sysv)
		f=$FXR/etc/init.d/pm2-$u st=off
		[[ -e $f ]] || f="" st=none
		for n in "$FXR"/etc/rc[35].d/S*pm2-"$u"; do [[ -n $f && -e $n ]] && st=on; done
		;;
	*) st="no init" ;;
	esac
	case $st in
	on) boot_row "$i" hook "boot hook of $u" on g "${f##*/} $t." "$f" ;;
	off) boot_row "$i" hook "boot hook of $u" off y "${f##*/} is there, but switched off: nothing starts after a restart." "$f" ;;
	none) boot_row "$i" hook "boot hook of $u" none y "Nothing starts these apps after a restart of the machine. A sets it up (pm2 startup)." "" ;;
	*) if ap_on_win; then
		boot_row "$i" hook "boot hook of $u" "not here" d "pm2 startup does not work on Windows. A task at logon that runs \"pm2 resurrect\" does the same (cron tool)." ""
	else boot_row "$i" hook "boot hook of $u" "not here" d "No init system answers here (a container?): pm2 startup has nothing to register with." ""; fi ;;
	esac
	n=$(printf '%s\n' "$3" | grep -c '^N|')
	if [[ $'\n'$3 != *$'\n'"K|saved"* ]]; then
		if [[ ${M_ST[$i]} == denied && ! -r $FXR$h ]]; then
			boot_row "$i" saved "saved list of $u" "not read" d "${M_NOTE[$i]}" ""
		else boot_row "$i" saved "saved list of $u" none "$([[ $2 == *N\|* ]] && printf y || printf d)" "pm2 save was never run: a restart, or pm2 update after a crash, brings nothing back." ""; fi
	elif [[ ${M_ST[$i]} != up ]]; then
		boot_row "$i" saved "saved list of $u" "$n saved" d "$([[ ${M_ST[$i]} == down ]] && printf 'None of them runs: t on the apps sheet brings them all back (pm2 resurrect).')" ""
	else
		x=$(printf '%s\n%s\n' "$2" "$3" | LC_ALL=C awk "$SAVED_AWK")
		if [[ -z $x ]]; then boot_row "$i" saved "saved list of $u" "up to date" g "What runs now is what comes back after a restart ($n in dump.pm2)." ""; else
			boot_row "$i" saved "saved list of $u" "out of date" y "$x. After a restart the saved list counts, not this one." ""
		fi
	fi
	# Its values are every app's environment, in plain text.
	x=$(ls -ld -- "$FXR$h/dump.pm2" 2>/dev/null)
	[[ ${x:0:10} == -??????r?? ]] && B_OPEN+="$i|"
	return 0
}

sc_find() { # directory of supervisord ("" = unknown) , 0/1 may use it -> SB
	SB=${SUPERVISORCTL_BIN:-}
	[[ -n $SB ]] && return 0
	(($2)) && [[ $1 == /* && -x $1/supervisorctl ]] && SB=$1/supervisorctl && return 0
	SB=$(command -v supervisorctl 2>/dev/null)
	[[ -n $SB ]] && return 0
	for SB in /usr/bin/supervisorctl /usr/local/bin/supervisorctl /opt/homebrew/bin/supervisorctl; do [[ -x $SB ]] && return 0; done
	SB=""
	return 1
}

scan_sup() { # -> the supervisord managers, their U, R and F lines on RAW
	local tag pid user prog conf i st out rc n f p dir txt pats childlog="" mlog="" ident="" as own
	local -a files vu=() vp=() vc=() vb=()
	while IFS='|' read -r tag pid user prog conf; do
		[[ $tag == V ]] || continue
		full_user "$user" "$pid"
		if [[ -z $conf ]]; then
			for f in /etc/supervisord.conf /etc/supervisor/supervisord.conf /opt/homebrew/etc/supervisord.conf /usr/local/etc/supervisord.conf; do [[ -e $FXR$f ]] && conf=$f && break; done
		elif [[ $conf != /* ]]; then
			dir=$(readlink "/proc/$pid/cwd" 2>/dev/null)
			[[ -n $dir ]] && conf=${dir%/}/$conf
		fi
		vp+=("$pid") vu+=("$FU") vb+=("${prog%/*}") vc+=("$conf")
	done < <(printf '%s\n' "$PST")
	if ((${#vp[@]} == 0)); then
		conf=${SUPERVISOR_CONF:-}
		[[ -n $conf ]] || for f in /etc/supervisord.conf /etc/supervisor/supervisord.conf /opt/homebrew/etc/supervisord.conf /usr/local/etc/supervisord.conf; do [[ -e $FXR$f ]] && conf=$f && break; done
		[[ -n $conf && -e $FXR$conf ]] || return 0
		sc_find "" 0
		vp+=("") vu+=("$([[ -O $conf ]] && printf '%s' "$ME" || printf root)") vb+=("") vc+=("$conf")
	fi
	for ((i = 0; i < ${#vp[@]}; i++)); do
		own=0 as=${vu[$i]}
		[[ $as == "$ME" ]] && own=1 as=""
		((MYUID == 0 || SUDO_SCAN)) && own=1
		[[ $as == root ]] && own=1
		sc_find "${vb[$i]}" "$own"
		add_mgr sup "${vu[$i]}" "${vc[$i]}" "" "${vp[$i]}" down "$SB" "$as" ""
		if [[ -n ${vp[$i]} ]]; then
			M_ST[MI]=denied
			if [[ -z ${vc[$i]} ]]; then
				M_NOTE[MI]="which config it runs with is not known (SUPERVISOR_CONF)"
			elif [[ -z $SB && -z $FX ]]; then
				M_NOTE[MI]="supervisorctl was not found (SUPERVISORCTL_BIN)"
			elif ((own == 0)); then
				M_NOTE[MI]="only ${vu[$i]} may ask it (S asks as root)"
			else
				# Root's supervisord may let our group in: ask as ourselves first.
				if [[ $as == root ]] && ((SUDO_SCAN == 0)); then M_AS[MI]=""; fi
				out=$(fx "sup.${vu[$i]}" ut_tmo 15 sc_run "$MI" status 2>&1)
				rc=$?
				txt=$(printf '%s\n' "$out" | LC_ALL=C awk -v mgr="$MI" "$SS_AWK")
				# Exit 3 means "one of them is not running", so the text decides.
				if [[ -n $txt || (-z $out && $rc == 0) ]]; then M_ST[MI]=up; else
					M_AS[MI]=$as
					txt=$(printf '%s\n' "${out%%$'\n'*}" | mask_lines)
					case $out in
					*ermission* | *EACCES*) M_NOTE[MI]="only root may use its socket (S asks as root)" txt="" ;;
					*) M_NOTE[MI]="supervisorctl: ${txt:-no answer}" txt="" ;;
					esac
				fi
				RAW+=$txt$'\n'
			fi
		else M_NOTE[MI]="supervisord is not running"; fi
		# The config: the main file, then what [include] names, once.
		conf=${vc[$i]}
		if [[ -n $conf ]] && txt=$(ap_cat "${vu[$i]}" "$conf"); then
			files=("$conf")
			pats=$({
				printf '\001%s\n' "$conf"
				printf '%s\n' "$txt"
			} | LC_ALL=C awk -v host="${HOSTNAME:-}" "$SC_AWK" | sed -n 's/^J|//p')
			while IFS= read -r p; do
				[[ -n $p ]] && path_plain "$p" || continue
				[[ $p == /* ]] || p=${conf%/*}/$p
				# A pattern, but no word splitting: one glob, matched by compgen.
				while IFS= read -r f; do [[ -f $f ]] && path_plain "$f" && files+=("${f#"$FXR"}"); done < <(ut_tmo 10 compgen -G "$FXR$p" 2>/dev/null | LC_ALL=C sort | head -n 500)
			done < <(printf '%s\n' "$pats")
			txt=$(for f in "${files[@]}"; do
				printf '\001%s\n' "$f"
				ap_cat "${vu[$i]}" "$f"
				printf '\n'
			done | LC_ALL=C awk -v mgr="$MI" -v host="${HOSTNAME:-}" "$SC_AWK")
			RAW+=$txt$'\n'
			while IFS='|' read -r tag f n p; do
				case $tag in
				Z) childlog=$f mlog=$n ident=$p ;;
				C) CFG+=("$MI|$([[ $f == "$conf" ]] && printf main || printf include)|$f|$n") ;;
				esac
			done < <(printf '%s\n' "$txt")
			[[ -n $childlog && ${vp[$i]} ]] && RAW+=$({ ls -1 -- "$FXR$childlog" 2>/dev/null || { ((SUDO_SCAN)) && sudo -n ls -1 -- "$childlog" 2>/dev/null; }; } |
				LC_ALL=C awk -v m="$MI" -v d="$childlog" -v id="---$ident-" 'index($0, id) && !/[|]/ && !/\.[0-9]+$/ { print "F|" m "|" d "/" $0 }')$'\n'
			[[ $mlog == /* ]] && MLOG+=("$MI|$mlog")
		elif [[ -n $conf && -z ${M_NOTE[$MI]} ]]; then M_NOTE[MI]="$conf cannot be read (S reads it as root)"; fi
		scan_boot_sup "$MI"
	done
}

scan_boot_sup() { # index
	local i=$1 f n st="" unit=""
	case ${M_ST[$i]} in
	up) boot_row "$i" daemon supervisord running g "pid ${M_PID[$i]} of ${M_USER[$i]}, config ${M_HOME[$i]}" "" ;;
	down) boot_row "$i" daemon supervisord "not running" r "Its programs are down. Start the service (O opens the services tool)." "" ;;
	*) boot_row "$i" daemon supervisord "not read" y "${M_NOTE[$i]}" "" ;;
	esac
	case $INITSYS in
	systemd)
		st=off
		for f in "$FXR"/etc/systemd/system/*.wants/supervisor{,d}.service; do [[ -L $f || -e $f ]] && st=on unit=${f##*/}; done
		if [[ $st == off ]]; then
			for f in "$FXR"/{etc,lib,usr/lib}/systemd/system/supervisor{,d}.service; do [[ -e $f ]] && unit=${f##*/}; done
			[[ -n $unit ]] || st=none
		fi
		;;
	openrc)
		st=none
		for f in "$FXR"/etc/init.d/supervisor{,d}; do [[ -e $f ]] && unit=${f##*/} st=off; done
		for f in "$FXR"/etc/runlevels/*/supervisor{,d}; do [[ -e $f ]] && st=on; done
		;;
	sysv)
		st=none
		for f in "$FXR"/etc/init.d/supervisor{,d}; do [[ -e $f ]] && unit=${f##*/} st=off; done
		for f in "$FXR"/etc/rc[35].d/S*supervisor*; do [[ -e $f ]] && st=on; done
		;;
	launchd)
		st=none
		for f in "${HOME:-}/Library/LaunchAgents/homebrew.mxcl.supervisor.plist" /Library/LaunchDaemons/homebrew.mxcl.supervisor.plist; do [[ -e $f ]] && st=on unit=${f##*/}; done
		;;
	esac
	case $st in
	on) boot_row "$i" hook "supervisord at boot" on g "$unit starts it, and it starts every program with autostart=true." "$unit" ;;
	off) boot_row "$i" hook "supervisord at boot" off y "$unit is there, but does not start with the machine." "$unit" ;;
	none) boot_row "$i" hook "supervisord at boot" none y "No service starts it after a restart of the machine." "" ;;
	*) boot_row "$i" hook "supervisord at boot" "not here" d "No init system answers here (a container?)." "" ;;
	esac
}

scan_job() { # what scan_all found; no control character leaves it, whoever wrote it
	scan_all | LC_ALL=C awk '{ gsub(/[\001-\010\013-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?"); print }'
}

scan_all() {
	local PST PSW="" RAW="" OUT="" NOW FU MI PB SB i line a f names seen v B_OPEN="|" joined mode=0
	local -a CFG=() MLOG=() logs=() sums=()
	SUDO_ASK=0
	prog_total 4
	M_KIND=() M_USER=() M_HOME=() M_VER=() M_PID=() M_ST=() M_BIN=() M_AS=() M_NOTE=()
	NOW=${EPOCHSECONDS:-$(date +%s)}
	ME=$(id -un 2>/dev/null)
	if [[ -n $FX ]]; then
		ME=root MYUID=0 INITSYS=systemd
		[[ -r $FX/now ]] && NOW=$(<"$FX/now")
	elif [[ -d /run/systemd/system ]]; then
		INITSYS=systemd
	elif [[ ${OSTYPE:-} == darwin* ]]; then
		INITSYS=launchd
	elif command -v rc-update >/dev/null 2>&1; then
		INITSYS=openrc
	elif [[ -d /etc/init.d && -e /etc/inittab ]]; then
		INITSYS=sysv
	else INITSYS=""; fi
	if ap_on_win; then
		PSW=$(ps_read)
		PST=$(printf '%s\n' "$PSW" | LC_ALL=C awk "$PS_AWK")
	else PST=$(fx ps ps_read | LC_ALL=C awk "$PS_AWK"); fi
	prog_step
	scan_pm2
	prog_step
	ap_on_win || scan_sup
	prog_step
	# Who listens: only asked when there is something it can belong to.
	line=""
	if [[ $PST == *$'\n'W\|* ]] || ((${#M_KIND[@]})); then
		if [[ -n $FX ]]; then line=$(fx ports); elif ((SUDO_SCAN)); then line=$(pt_collect sudo -n 2>/dev/null); else line=$(pt_collect 2>/dev/null); fi
		line=$(printf '%s\n' "$line" | grep '^L|') # its other rows carry letters that mean something else here
	fi
	joined=$({
		printf '%s\n%s\n' "$PST" "$line"
		for ((i = 0; i < ${#M_KIND[@]}; i++)); do printf 'M|%s|%s|%s|%s|%s\n' "$i" "${M_KIND[$i]}" "${M_USER[$i]}" "${M_ST[$i]}" "${M_PID[$i]}"; done
		printf '%s\n' "$RAW"
	} | LC_ALL=C awk -v self="${APPS_SELF:-$$}" -v loopn="$LOOP_N" -v loops="$LOOP_SECS" -v srvm="${#M_KIND[@]}" "$JOIN_AWK")
	RAW=""
	case $joined in *"A|${#M_KIND[@]}|"*) add_mgr srv "" "" "" "" up "" "" "app servers nobody restarts: seen by their processes, read-only" ;; esac
	NOTE=""
	if ap_on_win; then NOTE="On Windows only your own pm2 is seen: supervisord, gunicorn and uwsgi do not run here, other users' daemons and pm2's boot hook are out of reach."; fi
	printf 'X|%s|%s|%s|%s\n' "$ME" "$INITSYS" "$NOTE" "$B_OPEN"
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		printf 'M|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${M_KIND[$i]}" "${M_USER[$i]}" "${M_HOME[$i]//|/!}" "${M_VER[$i]}" "${M_PID[$i]}" "${M_ST[$i]}" "${M_BIN[$i]//|/!}" "${M_AS[$i]}" "${M_NOTE[$i]//|/!}"
	done
	# A pipe, never a here-string: before bash 5.1 that is a file on disk, and
	# these lines still hold what stands on a command line.
	printf '%s\n' "$joined" | while IFS= read -r line; do
		case $line in
		A\|*) a=$line ;;
		Y\|*)
			act_mask "${line#Y|}"
			printf '%s|%s\n' "$a" "${ACT_AM//|/!}"
			;;
		[IGH]\|*) printf '%s\n' "$line" ;;
		esac
	done
	printf '%s' "$OUT"
	# The logs of the managers themselves.
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ ${M_KIND[$i]} == pm2 && ${M_ST[$i]} != denied ]] && MLOG+=("$i|${M_HOME[$i]}/pm2.log")
	done
	for v in ${MLOG[@]+"${MLOG[@]}"}; do printf 'G||%s|daemon|%s\n' "${v%%|*}" "${v#*|}"; done
	# Ecosystem files: pm2 does not remember them, so they are looked for where its apps live.
	names=$(printf '%s\n' "$joined" | LC_ALL=C awk -F '|' '$1 == "A" && $14 != "" { print $2 "|" $14 "|" $3 }')
	seen="|"
	while IFS='|' read -r i v a; do
		[[ -n $v && ${M_KIND[$i]:-} == pm2 && $seen != *"|$i:$v|"* ]] || continue
		seen+="$i:$v|"
		for f in "$v"/ecosystem.config.{js,cjs,mjs,json} "$v"/ecosystem.json "$v"/pm2.config.{js,cjs,mjs} "$v"/pm2.json "$v"/process.{json,yml,yaml}; do
			[[ -f $FXR$f ]] && path_plain "$f" || continue
			CFG+=("$i|ecosystem|$f|$(printf '%s\n' "$names" | LC_ALL=C awk -F '|' -v i="$i" -v d="$v" '$1 == i && $2 == d { r = r (r == "" ? "" : ", ") $3 } END { print r }')")
		done
	done < <(printf '%s\n' "$names")
	if ((${#CFG[@]})); then
		for v in "${CFG[@]}"; do
			f=${v#*|} f=${f#*|} f=${f%|*}
			if [[ -r $FXR$f ]]; then sums+=("$FXR$f"); fi
		done
		line=""
		((${#sums[@]})) && line=$'\n'$(ut_tmo 20 cksum -- "${sums[@]}" 2>/dev/null)$'\n'
		for v in "${CFG[@]}"; do
			i=${v%%|*} f=${v#*|} a=${f%%|*} f=${f#*|} names=${f##*|} f=${f%|*}
			if [[ $line == *" $FXR$f"$'\n'* ]]; then
				v=${line%%" $FXR$f"$'\n'*}
				v=${v##*$'\n'}
			elif ((SUDO_SCAN)) && v=$(ap_cat "${M_USER[$i]}" "$f" | cksum && exit "${PIPESTATUS[0]}"); then :; else v=""; fi
			printf 'C|%s|%s|%s|%s|%s\n' "$i" "$a" "${f//|/!}" "$v" "$names"
		done
	fi
	# One du for every log.
	while IFS='|' read -r a v f line; do [[ $a == G && $line == */* ]] && logs+=("$FXR${line#*|}"); done < <(printf '%s\n' "$joined")
	for v in ${MLOG[@]+"${MLOG[@]}"}; do logs+=("$FXR${v#*|}"); done
	((${#logs[@]})) && { if ((SUDO_SCAN)); then sudo -n du -k "${logs[@]}" 2>/dev/null; else du -k "${logs[@]}" 2>/dev/null; fi; } |
		while IFS=$'\t' read -r v f; do printf 'K|%s|%s\n' "${f#"$FXR"}" "$v"; done
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p q r s t got=0 x y open="|"
	M_KIND=() M_USER=() M_HOME=() M_VER=() M_PID=() M_ST=() M_BIN=() M_AS=() M_NOTE=() M_PORTS=() M_SECS=()
	A_M=() A_NAME=() A_ST=() A_WHY=() A_RST=() A_SECS=() A_CPU=() A_MEM=() A_N=() A_UP=() A_MODE=()
	A_USER=() A_CWD=() A_PORT=() A_FLAG=() A_CONF=() A_AUTO=() A_SRV=() A_CMD=() A_ORD=()
	I_APP=() I_ID=() I_PID=() I_ST=() I_SECS=() I_RST=() I_CPU=() I_MEM=()
	G_APP=() G_M=() G_KIND=() G_PATH=() G_KB=()
	C_M=() C_KIND=() C_PATH=() C_SUM=() C_APPS=()
	B_M=() B_KIND=() B_NAME=() B_ST=() B_CODE=() B_TEXT=() B_ARG=()
	NOTE=""
	while IFS='|' read -r tag a b c d e f g h i j k l m n o p q r s t; do
		case $tag in
		X) ME=$a INITSYS=$b NOTE=$c open="|${d#|}" got=1 ;;
		M)
			M_KIND+=("$a") M_USER+=("$b") M_HOME+=("$c") M_VER+=("$d") M_PID+=("$e")
			M_ST+=("$f") M_BIN+=("$g") M_AS+=("$h") M_NOTE+=("$i") M_PORTS+=("") M_SECS+=("")
			;;
		A)
			A_M+=("$a") A_NAME+=("$b") A_ST+=("$c") A_WHY+=("$d") A_RST+=("$e") A_SECS+=("$f") A_CPU+=("$g")
			A_MEM+=("$h") A_N+=("${i:-0}") A_UP+=("${j:-0}") A_MODE+=("$k") A_USER+=("$l") A_CWD+=("$m") A_PORT+=("$n")
			A_FLAG+=(" $o ") A_CONF+=("$p") A_AUTO+=("$q") A_SRV+=("$r") A_CMD+=("$s")
			;;
		I)
			I_APP+=("$a") I_ID+=("$b") I_PID+=("$c") I_ST+=("$d") I_SECS+=("$e") I_RST+=("$f") I_CPU+=("$g") I_MEM+=("$h")
			;;
		G) G_APP+=("$a") G_M+=("$b") G_KIND+=("$c") G_PATH+=("$d") G_KB+=("-1") ;;
		H) [[ $a =~ ^[0-9]+$ ]] && M_PORTS[a]=$b M_SECS[a]=$c ;;
		C) C_M+=("$a") C_KIND+=("$b") C_PATH+=("$c") C_SUM+=("$d") C_APPS+=("$e") ;;
		B)
			[[ $b == saved && $open == *"|$a|"* ]] && f+=" Everybody on this machine can read dump.pm2, which holds the environment of every app: chmod 600."
			B_M+=("$a") B_KIND+=("$b") B_NAME+=("$c") B_ST+=("$d") B_CODE+=("$e") B_TEXT+=("$f") B_ARG+=("$g")
			;;
		K) for ((x = 0; x < ${#G_PATH[@]}; x++)); do [[ ${G_PATH[$x]} == "$a" ]] && G_KB[x]=$b; done ;;
		esac
	done
	((got)) || return 1
	# Order: what is broken, then what is up, then the rest.
	for y in r y g d; do
		for ((x = 0; x < ${#A_NAME[@]}; x++)); do
			app_code "${A_ST[$x]}"
			[[ $AC == "$y" ]] && A_ORD+=("$x")
		done
	done
	return 0
}

app_code() { # state -> AC, its dot
	case $1 in
	errored | fatal | backoff) AC=r ;;
	looping | waiting | exited | partial | starting | stopping | "not loaded" | unknown) AC=y ;;
	online) AC=g ;;
	*) AC=d ;; # stopped, saved, offline
	esac
}

kind_name() { # manager index -> KN
	case ${M_KIND[$1]} in pm2) KN=pm2 ;; sup) KN=supervisor ;; *) KN=server ;; esac
}

dur() { # seconds -> DUR ("3d 4h")
	local s=$1
	DUR=""
	[[ $s =~ ^[0-9]{1,12}$ ]] || return 0
	if ((s < 60)); then DUR="${s}s"; elif ((s < 3600)); then DUR="$((s / 60))m"; elif ((s < 86400)); then DUR="$((s / 3600))h $((s % 3600 / 60))m"; else DUR="$((s / 86400))d $((s % 86400 / 3600))h"; fi
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="asking pm2 and supervisord…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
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
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	prog_end
	LOADED=1
	if ((rc == 0)) && scan_apply <"$BG_OUT"; then
		build_list
		[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
	else
		build_list
		toast "could not read the apps — press r to retry" "$RE"
	fi
	return 0
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(APP STATE UPTIME "MEM:7:r" "CPU:6:r" "RST:5:r" "UP:7" "PORTS:22" "USER:14" "COMMAND:44") ;;
	1) COLH=(LOG SIZE KIND "APP:24" "FILE:60") ;;
	2) COLH=(FILE KIND "" "APPS:40" "FOLDER:48") ;;
	3) COLH=(ITEM STATE "") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 m="" c=""
	case $SHEET in
	0)
		[[ -n ${A_MEM[i]} ]] && kb_human "${A_MEM[i]}" && m=$KBH
		[[ -n ${A_CPU[i]} ]] && c="${A_CPU[i]}%"
		ROWC=("$m" "$c" "${A_RST[i]}" "${A_UP[i]}/${A_N[i]}" "${A_PORT[i]}" "${A_USER[i]}" "${A_CMD[i]}")
		;;
	1)
		if [[ -n ${G_APP[i]} ]]; then c=${A_NAME[${G_APP[i]}]}; else
			kind_name "${G_M[i]}"
			c="$KN of ${M_USER[${G_M[i]}]}"
		fi
		ROWC=("$c" "${G_PATH[i]}")
		;;
	2) ROWC=("${C_APPS[i]}" "${C_PATH[i]%/*}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0 NHEAD=0
	local i m st code nocase=0
	CNT=("${#A_NAME[@]}" "${#G_PATH[@]}" "${#C_PATH[@]}" "")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0) for ((m = 0; m < ${#M_KIND[@]}; m++)); do
		kind_name "$m"
		if [[ ${M_KIND[$m]} == srv ]]; then
			add_head "APP SERVERS"
		elif [[ ${M_USER[$m]} == "$ME" ]]; then
			add_head "$KN"
		else add_head "$KN of ${M_USER[$m]}"; fi
		for i in ${A_ORD[@]+"${A_ORD[@]}"}; do
			[[ ${A_M[$i]} == "$m" ]] || continue
			app_code "${A_ST[$i]}"
			dur "${A_SECS[$i]}"
			add_row "$i" "${A_NAME[$i]}" "${A_ST[$i]}" "$AC" "${DUR:--}" \
				"${A_NAME[$i]} ${A_ST[$i]} $KN ${A_USER[$i]} ${A_PORT[$i]} ${A_CMD[$i]} ${A_SRV[$i]}"
		done
		add_head_end
	done ;;
	1) for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		if [[ ${G_KB[$i]} == -1 ]]; then st=missing code=d; else
			kb_human "${G_KB[$i]}"
			st=$KBH code=g
			((G_KB[i] >= 102400)) && code=y
		fi
		m=""
		[[ -n ${G_APP[$i]} ]] && m=${A_NAME[${G_APP[$i]}]}
		add_row "$i" "${G_PATH[$i]##*/}" "$st" "$code" "${G_KIND[$i]}" "${G_PATH[$i]} ${G_KIND[$i]} $m"
	done ;;
	2) for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		code=d
		[[ ${C_KIND[$i]} == include ]] || code=g
		[[ -n ${C_SUM[$i]} ]] || code=y
		add_row "$i" "${C_PATH[$i]##*/}" "${C_KIND[$i]}" "$code" "" "${C_PATH[$i]} ${C_KIND[$i]} ${C_APPS[$i]}"
	done ;;
	3) for ((i = 0; i < ${#B_NAME[@]}; i++)); do
		add_row "$i" "${B_NAME[$i]}" "${B_ST[$i]}" "${B_CODE[$i]}" "" "${B_NAME[$i]} ${B_ST[$i]} ${B_TEXT[$i]}"
	done ;;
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
	sel_skip 1
	return 0
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	sel_gi || return 0
	case $SHEET in
	0)
		PRIM=logs
		[[ ${A_ST[$GI]} == saved ]] && PRIM="bring them back"
		[[ ${M_KIND[${A_M[$GI]}]} == srv ]] && PRIM=view
		;;
	1) PRIM=open ;;
	2) PRIM=edit ;;
	3)
		case ${B_KIND[$GI]} in
		saved) PRIM="save the list" ;;
		hook) PRIM="switch it" ;;
		*) PRIM=view ;;
		esac
		;;
	esac
}

det_nothing() {
	if ((!LOADED)); then
		det_head "apps"
		DL+=("${TX}Asking pm2 and supervisord…${R}")
		return
	fi
	det_head "no app manager here"
	dl_wrap "$TX" "Neither pm2 nor supervisord was found, and no gunicorn, uwsgi or puma runs. Install one, or name its program (PM2_BIN, SUPERVISORCTL_BIN), then press r."
	DL+=("")
	DL+=("${DI}pm2            npm install -g pm2${R}")
	ap_on_win || {
		DL+=("${DI}Debian/Ubuntu  sudo apt install supervisor${R}")
		DL+=("${DI}Alpine         sudo apk add supervisor${R}")
		DL+=("${DI}macOS          brew install supervisor${R}")
	}
	[[ -z $NOTE ]] || {
		DL+=("")
		dl_wrap "$DI" "$NOTE"
	}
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
		DL+=("${DI}no apps${R}" "")
		dl_wrap "$TX" "A manager is here, but it has nothing to run."
		DL+=("")
		dl_keys "i|new app"
		;;
	1) DL+=("${DI}no log files known${R}") ;;
	2)
		DL+=("${DI}no config files${R}" "")
		dl_wrap "$TX" "supervisord.conf with its includes, and the ecosystem files in the folders of pm2's apps, appear here."
		;;
	3) DL+=("${DI}nothing to start${R}") ;;
	esac
}

jump_to() { # item index -> JT, the tool that knows more
	JT=""
	case $SHEET in
	0) if [[ -n ${A_PORT[$1]} ]]; then JT=ports; elif [[ ${M_KIND[${A_M[$1]}]} == srv ]]; then JT=proc; fi ;;
	1) JT=logs ;;
	3) [[ -n $INITSYS && ${B_KIND[$1]} != saved ]] && JT=services ;;
	esac
	return 0
}

det_app() {
	local i=$1 m=${A_M[$1]} k n=0 c t
	local -a w bars=()
	kind_name "$m"
	app_code "${A_ST[$i]}"
	ctl_clean t "${A_NAME[$i]}"
	det_head "$t"
	det_state "$AC" "${A_ST[$i]}"
	[[ -z ${A_WHY[$i]} ]] || dl_wrap "$TX" "${A_WHY[$i]}"
	case ${A_ST[$i]} in
	looping) dl_wrap "$YE" "pm2 restarted it by itself, and it was up for less than $((LOOP_SECS / 60)) minutes again. L shows why it ends." ;;
	errored) dl_wrap "$DI" "pm2 gave up after too many quick restarts. R tries again." ;;
	saved) dl_wrap "$DI" "In the saved list, but the pm2 daemon does not run. t brings back every saved app." ;;
	"not loaded") dl_wrap "$DI" "In the config, but supervisord does not know it yet. t loads it (supervisorctl update)." ;;
	offline) dl_wrap "$DI" "supervisord does not run." ;;
	esac
	[[ ${A_FLAG[$i]} == *" own "* ]] && dl_wrap "$YE" "This toolbox runs inside this app: stopping it ends your session."
	det_field manager "$KN of ${M_USER[$m]:-nobody}${A_MODE[$i]:+ · ${A_MODE[$i]}}"
	[[ -n ${A_SRV[$i]} ]] && det_field server "${A_SRV[$i]}"
	[[ ${A_FLAG[$i]} == *" module "* ]] && det_field kind "a pm2 module"
	det_field user "${A_USER[$i]}"
	dur "${A_SECS[$i]}"
	[[ -n $DUR ]] && det_field uptime "$DUR"
	[[ -n ${A_RST[$i]} ]] && det_field restarts "${A_RST[$i]}"
	if [[ -n ${A_PORT[$i]} ]]; then
		det_list listens "${A_PORT[$i]}" " "
	elif [[ -n ${M_PORTS[$m]} && ${A_MODE[$i]} == cluster ]]; then
		det_field listens "one of: ${M_PORTS[$m]}"
	fi
	[[ -n ${A_CPU[$i]} ]] && det_field cpu "${A_CPU[$i]} %"
	[[ -n ${A_MEM[$i]} ]] && kb_human "${A_MEM[$i]}" && det_field memory "$KBH"
	if ((A_N[i] > 1)); then
		det_sub "instances"
		for ((k = 0; k < ${#I_APP[@]}; k++)); do
			[[ ${I_APP[$k]} == "$i" ]] || continue
			((n++ < 40)) || break
			app_code "${I_ST[$k]}"
			c=$AC
			dur "${I_SECS[$k]}"
			if [[ -n ${I_MEM[$k]} ]]; then
				kb_human "${I_MEM[$k]}"
				[[ $c == g ]] && c=c
				bars+=("${I_ID[$k]##*:} ${I_PID[$k]}|${I_MEM[$k]}|$KBH $DUR|$c")
			else bars+=("${I_ID[$k]##*:}|0|${I_ST[$k]}|$c"); fi
		done
		det_bars 0 "${bars[@]}"
	fi
	det_sub "runs"
	det_long command "${A_CMD[$i]}" 4
	[[ -n ${A_CWD[$i]} ]] && det_field folder "${A_CWD[$i]}"
	[[ -n ${A_CONF[$i]} ]] && det_field config "${A_CONF[$i]}"
	if [[ ${M_KIND[$m]} == sup ]]; then
		t=yes
		[[ ${A_AUTO[$i]} == 0 ]] && t=no
		det_field autostart "$t"
	fi
	cta_mark
	prim_label
	app_code "${A_ST[$i]}"
	dl_cta "$AC" "${A_ST[$i]}" "$PRIM"
	jump_to "$i"
	if [[ ${M_KIND[$m]} == srv ]]; then
		dl_keys "v|view" ${JT:+"O|open $JT"}
		return
	fi
	t=start
	((A_UP[i])) && t=stop
	w=("t|$t" "R|restart")
	[[ ${A_MODE[$i]} == cluster ]] && w=("t|$t" "R|reload" "x|scale")
	dl_keys "${w[@]}" "v|view" "e|config" "c|flush logs" "d|delete" ${JT:+"O|open $JT"}
}

det_log() {
	local i=$1 code=g st k n n2
	local -a items=()
	det_head "${G_PATH[$i]##*/}"
	det_field file "${G_PATH[$i]}"
	if [[ -n ${G_APP[$i]} ]]; then det_field app "${A_NAME[${G_APP[$i]}]}"; else det_field app "the manager itself"; fi
	det_field kind "${G_KIND[$i]}"
	if [[ ${G_KB[$i]} == -1 ]]; then
		code=d st=missing
		det_state d "missing, or not readable"
	else
		kb_human "${G_KB[$i]}"
		st=$KBH
		((G_KB[i] >= 102400)) && code=y
		det_state "$code" "$st"
		((G_KB[i] >= 102400)) && dl_wrap "$DI" "Large. c empties it; pm2 only rotates with the module pm2-logrotate, supervisord by itself at 50 MB."
	fi
	n=0
	for ((k = 0; k < ${#G_PATH[@]} && n < 6; k++)); do
		((G_KB[k] > 0)) || continue
		n=$((n + 1))
		kb_human "${G_KB[$k]}"
		n2=c
		((k == i)) && n2=a
		items+=("${G_PATH[$k]##*/}|${G_KB[$k]}|$KBH|$n2")
	done
	((n > 1)) && det_sub "logs with content" && det_bars 0 "${items[@]}"
	cta_mark
	dl_cta "$code" "$st" "open it, newest lines first"
	dl_keys "c|empty it" "O|open logs tool"
}

det_config() {
	local i=$1 code=d
	det_head "${C_PATH[$i]##*/}"
	[[ ${C_KIND[$i]} == include ]] || code=g
	det_state "$code" "${C_KIND[$i]}"
	det_field file "${C_PATH[$i]}"
	[[ -n ${C_APPS[$i]} ]] && det_list apps "${C_APPS[$i]}" ", "
	case ${C_KIND[$i]} in
	ecosystem) dl_wrap "$DI" "A program for pm2, not data: it is shown as text and only pm2 runs it, when you say so. pm2 does not remember which file an app came from, so files in the folders of its apps are listed." ;;
	*) dl_wrap "$DI" "A change is backed up, read by supervisord first (reread), and only then applied. A file it does not accept is put back." ;;
	esac
	dl_wrap "$DI" "v hides environment values and passwords; e shows the file as it is."
	[[ -n ${C_SUM[$i]} ]] || dl_wrap "$YE" "not readable for you: S asks as root"
	cta_mark
	dl_cta "$code" "${C_KIND[$i]}" "edit"
	dl_keys "v|view" "T|check" "U|restore"
}

det_boot() {
	local i=$1 m=${B_M[$1]}
	det_head "${B_NAME[$i]}"
	det_state "${B_CODE[$i]}" "${B_ST[$i]}"
	dl_wrap "$TX" "${B_TEXT[$i]}"
	if [[ ${B_KIND[$i]} == daemon ]]; then
		dur "${M_SECS[$m]}"
		[[ -n $DUR ]] && det_field uptime "$DUR"
		[[ -n ${M_BIN[$m]} ]] && det_field program "${M_BIN[$m]}"
		[[ -n ${M_PORTS[$m]} ]] && det_list listens "${M_PORTS[$m]}" " "
	fi
	[[ -n ${B_ARG[$i]} ]] && det_field unit "${B_ARG[$i]}"
	cta_mark
	prim_label
	dl_cta "${B_CODE[$i]}" "${B_ST[$i]}" "$PRIM"
	jump_to "$i"
	dl_keys "A|boot on/off" ${JT:+"O|open $JT"}
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ((${#M_KIND[@]} == 0)); then
		det_nothing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_app "$GI" ;;
	1) det_log "$GI" ;;
	2) det_config "$GI" ;;
	3) det_boot "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|start/stop" "R|restart" "i|new" "L|logs" "x|scale" "e|config" "v|view" "c|flush" "d|delete" "A|boot") ;;
	1) KK=("c|empty" "O|logs tool") ;;
	2) KK=("v|view" "T|check" "U|restore") ;;
	3) KK=("A|boot on/off" "S|as root") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} online  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} broken  ${R}${DI}○ stopped${R}"
		ST_P="  ● online  ● attention  ● broken  ○ stopped"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} log  ${R}${YE}●${R}${DI} over 100M  ${R}${DI}○ missing${R}"
		ST_P="  ● log  ● over 100M  ○ missing"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} main file  ${R}${DI}○ included${R}"
		ST_P="  ● main file  ○ included"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${DI}○ nothing to do${R}"
		ST_P="  ● ok  ● attention  ○ nothing to do"
		;;
	esac
}

app_totals() { # -> TUP, TBAD
	local i
	TUP=0 TBAD=0
	for ((i = 0; i < ${#A_ST[@]}; i++)); do
		app_code "${A_ST[$i]}"
		[[ $AC == g ]] && TUP=$((TUP + 1))
		[[ $AC == r || ${A_ST[$i]} == looping ]] && TBAD=$((TBAD + 1))
	done
	return 0
}

sheet_counts() {
	app_totals
	CNP="$((COUNT - NHEAD)) shown  ·  ${TUP} online"
}

header_right2() { # cols -> H2 / H2P
	local i s=""
	if ((!LOADED)); then
		H2P="apps …"
		H2="${DI}${H2P}${R}"
		return
	fi
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ ${M_KIND[$i]} == srv ]] && continue
		kind_name "$i"
		[[ $s == *"$KN"* ]] || s+="${s:+ + }$KN"
	done
	app_totals
	if [[ -z $s ]] && ((${#M_KIND[@]} == 0)); then
		H2P="no app manager"
		H2="${DI}${H2P}${R}"
	elif ((TBAD)); then
		H2P="${s:-app servers}  ·  $TBAD broken"
		H2="${DI}${s:-app servers}  ·  ${R}${RE}$TBAD broken${R}"
	else
		H2P="${s:-app servers}  ·  $TUP online"
		H2="${DI}${s:-app servers}  ·  ${R}${GR}$TUP online${R}"
	fi
}

empty_msg() {
	if ((!LOADED)); then
		EMSG="asking pm2 and supervisord…"
	elif ((${#M_KIND[@]} == 0)); then
		EMSG="pm2 and supervisord are not installed"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	else EMSG="nothing here"; fi
}

on_return() { start_scan; }

cmd_label() { # cmd… -> SHOWN, as the user would type it, secrets masked
	local w pre=""
	local -a c
	case $1 in
	p2_run | sc_run | p2_do | sc_do)
		[[ -n ${M_AS[$2]} && ${M_AS[$2]} != "$ME" ]] && pre="sudo -u ${M_AS[$2]} "
		if [[ $1 == p2_* ]]; then
			[[ ${M_HOME[$2]} == */.pm2 ]] || pre+="PM2_HOME=${M_HOME[$2]} "
			c=(pm2 "${@:3}")
		else c=(supervisorctl -c "${M_HOME[$2]}" "${@:3}"); fi
		;;
	as_root)
		[[ -n $SUDO ]] && pre="sudo "
		c=("${@:2}")
		;;
	w_root | r_root)
		c=("${@:3}")
		;;
	js_check) c=(node --check "$2") ;;
	*) c=("$@") ;;
	esac
	SHOWN=$pre
	for w in "${c[@]}"; do
		if [[ $1 == p2_* && $w =~ ^[A-Za-z_][A-Za-z0-9_]*=. ]]; then
			w=${w%%=*}=***
		elif [[ $1 == p2_* && $w == -p?* && ! $w =~ ^-p[0-9]{1,5}$ ]]; then w="-p***"; fi
		case $w in
		"" | *[[:space:]\"\'\$\>\<\|\;\&\*]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	act_mask "${SHOWN% }"
	SHOWN=$ACT_AM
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
		"${B}r${R}              refresh ${DI}·${R} ${B}S${R} ask as root"
		""
		"${A}apps${R}           ${B}t${R} start/stop ${DI}·${R} ${B}R${R} restart or reload ${DI}·${R} ${B}L${R} logs"
		"               ${B}i${R} new app ${DI}·${R} ${B}x${R} scale (pm2 cluster) ${DI}·${R} ${B}d${R} delete"
		"               ${B}v${R} view ${DI}·${R} ${B}e${R} its config ${DI}·${R} ${B}c${R} flush its logs"
		"${A}logs${R}           ${B}Enter${R} open ${DI}·${R} ${B}c${R} empty the file"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}T${R} check ${DI}·${R} ${B}U${R} restore"
		"${A}startup${R}        ${B}Enter${R} save pm2's list ${DI}·${R} ${B}A${R} start at boot"
		"${A}any sheet${R}      ${B}O${R} open the related tool"
		"${A}secrets${R}        environment values are never read or shown"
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

# --- What an action works on ----------------------------------------------------
sel_app() { # key : -> AI, AM of the selected app; 1 (with a toast) when it cannot be changed
	((SHEET == 0)) || {
		not_here "$1" "it works on an app"
		return 1
	}
	action_busy && return 1
	sel_gi || return 1
	AI=$GI AM=${A_M[$GI]}
	case ${M_KIND[$AM]}:${M_ST[$AM]} in
	srv:*)
		toast "no manager keeps this one: use the services or proc tool" "$YE"
		return 1
		;;
	*:denied)
		toast "${M_NOTE[$AM]}" "$YE"
		return 1
		;;
	sup:down)
		toast "supervisord does not run: start its service first (O on the startup sheet)" "$YE"
		return 1
		;;
	esac
	[[ -n ${M_BIN[$AM]} ]] || {
		if [[ ${M_KIND[$AM]} == pm2 ]]; then toast "the pm2 program was not found (PM2_BIN)" "$RE"; else toast "supervisorctl was not found (SUPERVISORCTL_BIN)" "$RE"; fi
		return 1
	}
	if [[ ${M_KIND[$AM]} == pm2 ]]; then p2_safe "${A_NAME[$AI]}"; else sc_safe "$AI"; fi
}

p2_safe() { # name : 0 when pm2 reads it as this one app
	# To pm2 "all", a pattern, "-", a path and a config file's name (anywhere in
	# it) mean something else, and what JavaScript reads as a number is an id.
	# "?" and "!" stand for what this tool did not print.
	case $1 in
	"" | all | -* | */* | *[?!]* | [[:space:]]* | *[[:space:]] | *.json* | *.yml* | *.yaml* | *.config.js* | *.config.cjs* | *.config.mjs* | *.config.ts*) ;;
	*[!0-9]*) [[ $1 =~ ^[+-]?(Infinity|0[xXbBoO][0-9a-fA-F]+|[0-9]*\.?[0-9]*([eE][+-]?[0-9]+)?)$ ]] || return 0 ;;
	esac
	toast "pm2 would not take \"$1\" for the name of one app: use pm2 itself here" "$YE"
	return 1
}

sc_safe() { # app index : 0 when supervisorctl reads its processes as these only
	local k
	for ((k = 0; k < ${#I_APP[@]}; k++)); do
		[[ ${I_APP[$k]} == "$1" && ${I_ID[$k]} == *[[:space:]*?!]* ]] || continue
		toast "supervisorctl would not take \"${I_ID[$k]}\" for one program: use it yourself here" "$YE"
		return 1
	done
	return 0
}

app_ids() { # app index -> IDS, its supervisor process names (group:name)
	local k
	IDS=()
	for ((k = 0; k < ${#I_APP[@]}; k++)); do [[ ${I_APP[$k]} == "$1" ]] && IDS+=("${I_ID[$k]}"); done
	# "all" alone means every program; with its group before it, only this one.
	for ((k = 0; k < ${#IDS[@]}; k++)); do [[ ${IDS[$k]} == all ]] && IDS[k]=all:all; done
	return 0
}

procs() { # n -> PL
	PL="$1 processes"
	(($1 == 1)) && PL="1 process"
	return 0
}

mask_lines() { # stdin -> stdout, secrets as ***, pm2's table and quoted source lines left out
	local l skip=0 LC_ALL=C # bytes: a C1 control is two of them
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'} l=${l//$'\302'[$'\200'-$'\237']/?}
		if ((skip)); then
			skip=0
			printf '(the line itself is not shown)\n'
			continue
		fi
		case $l in
		│* | ┌* | ├* | └* | ╔* | ║* | ╚* | "host metrics"*) continue ;;
		/*:[0-9]*) [[ ${l##*:} =~ ^[0-9]+$ ]] && skip=1 ;; # node: "file.js:12", then that line
		"SyntaxError: "*) l="SyntaxError: ${l#*: }" l="${l%%[\'\"\`]*}" ;;
		# supervisord quotes what it cannot read, an environment= value too.
		*" in value '"*" in section '"*) l="${l%%" in value '"*} in section '${l##*" in section '"}" ;;
		*"Format string '"*"' for '"*) l="${l%%"Format string '"*}'${l#*"' for '"}" l="${l%% Available names: *}" ;;
		*"[line "*"]: '"*) l="${l%%"]: '"*}] (not shown)" ;;
		\'*) l="(not shown)" ;;
		esac
		act_mask "$l"
		printf '%s\n' "$ACT_AM"
	done
}

p2_do() { # like p2_run, its output masked
	p2_run "$@" 2>&1 </dev/null | mask_lines
	return "${PIPESTATUS[0]}"
}

sc_do() {
	sc_run "$@" 2>&1 | mask_lines
	return "${PIPESTATUS[0]}"
}

app_state() { # app index : asks again -> NS (state), NU (instances up) ; 1 = it is broken
	local t
	NS="" NU=0
	if [[ ${M_KIND[${A_M[$1]}]} == pm2 ]]; then
		t=$(ut_tmo 20 p2_run "${A_M[$1]}" jlist 2>/dev/null </dev/null | sed -n '/^\[[]{]/p' |
			LC_ALL=C awk -v mgr=0 -v now="$(date +%s)" "$JL_AWK" | N=${A_NAME[$1]} LC_ALL=C awk -F '|' '$1 == "N" && $3 == ENVIRON["N"] { print $6 }')
	else
		app_ids "$1"
		t=$(ut_tmo 15 sc_run "${A_M[$1]}" status "${IDS[@]}" 2>/dev/null | LC_ALL=C awk -v mgr=0 "$SS_AWK" | LC_ALL=C awk -F '|' '{ print $4 }')
	fi
	while IFS= read -r NS; do
		case $NS in online | running) NU=$((NU + 1)) ;; esac
	done < <(printf '%s\n' "$t")
	NS=${t//$'\n'/ }
	case " $NS " in *errored* | *fatal* | *backoff* | *waiting*) return 1 ;; esac
	((NU > 0))
}

started_ok() { # app index : 0 when it still runs a moment later (exit codes say less)
	local k rc=1
	[[ -n $GATE ]] && return 0
	((ACT_ON)) && act_status "looking whether it stays up…"
	# supervisor calls it running only after startsecs.
	for k in 1 2 3 4 5 6; do
		sleep 2
		app_state "$1" && rc=0
		[[ " $NS " == *" starting "* ]] || break
		rc=1
	done
	((rc)) || return 0
	if [[ " $NS " == *" starting "* && " $NS " != *" fatal "* && " $NS " != *" backoff "* && " $NS " != *" errored "* ]]; then
		printf '\n  %s%s is still starting (startsecs in its config is longer than this waits).%s\n' "$DI" "${A_NAME[$1]}" "$R"
		return 0
	fi
	printf '\n  %s✖ %s is not up: %s%s\n' "$RE" "${A_NAME[$1]}" "${NS:-gone}" "$R"
	cli_done 1
	return 1
}

ask_down() { # app index, question : a plain yes, or the typed name when we live in it
	local typed=""
	if [[ ${A_FLAG[$1]} == *" own "* ]]; then
		printf '  %sThis toolbox runs inside %s. Your session ends with it.%s\n\n' "$YE" "${A_NAME[$1]}" "$R"
		ask_name typed "  Type the app's name to go on: " "${A_NAME[$1]}"
		[[ $typed == "${A_NAME[$1]}" ]]
		return
	fi
	confirm_yes "  $2 [y/N] "
}

ask_own() { # manager index, question : a yes, or the name of the app we live in when a file of pm2 may restart it
	local i typed=""
	for ((i = 0; i < ${#A_M[@]}; i++)); do
		[[ ${A_M[$i]} == "$1" && ${A_FLAG[$i]} == *" own "* ]] || continue
		printf '  %sThis toolbox runs inside %s. If the file names it, your session ends with it.%s\n\n' "$YE" "${A_NAME[$i]}" "$R"
		ask_name typed "  Type the app's name to go on: " "${A_NAME[$i]}"
		[[ $typed == "${A_NAME[$i]}" ]]
		return
	done
	confirm_yes "  $2 [y/N] "
}

others_note() { # manager index : whose it is, when it is not ours
	[[ -z ${M_AS[$1]} || ${M_AS[$1]} == "$ME" ]] || printf '  %sIt belongs to %s and is asked as that user.%s\n\n' "$DI" "${M_AS[$1]}" "$R"
}

offer_save() { # manager index : pm2 only
	[[ ${M_KIND[$1]} == pm2 && -z $GATE ]] || return 0
	printf '\n  %sWhat pm2 brings back after a restart of the machine is its saved list.%s\n' "$DI" "$R"
	confirm_extra "  Save the list as it is now? [y/N] " && run_shown p2_do "$1" save
	return 0
}

# --- Actions on apps ------------------------------------------------------------
do_toggle() { # t
	sel_app t || return
	if ((A_UP[AI] > 0)); then do_stop; else do_start; fi
}

do_start() { # on AI
	local n=${A_NAME[$AI]} rc=0 k
	local -a w
	if [[ ${A_ST[$AI]} == saved ]]; then
		do_resurrect "$AM"
		return
	fi
	app_ids "$AI"
	w=("$n")
	if [[ ${M_KIND[$AM]} == pm2 && $n == *.* ]]; then
		# "pm2 start a.b" looks for a file of that name: say its numbers instead.
		w=()
		for k in "${IDS[@]}"; do [[ $k =~ ^[0-9]+$ ]] && w+=("$k"); done
		((${#w[@]})) || w=("$n")
	fi
	if [[ ${A_ST[$AI]} == "not loaded" ]]; then
		if [[ ${IDS[0]%%:*} == all ]]; then
			toast "supervisorctl update takes \"all\" for every group: rename it, or run update yourself" "$YE"
			return
		fi
		term_open "Load $n"
		others_note "$AM"
		OWN=" ${IDS[0]%%:*} " PRE="" PRE_BAD=1 # nothing else that waits
		sup_apply "$AM" "" ""
		rc=$?
		case $rc in
		0 | 4) rc=0 ;;
		2)
			term_close "not started" "$YE"
			return
			;;
		*) rc=1 ;;
		esac
		if ((rc == 0)) && [[ ${A_AUTO[$AI]} == 0 ]]; then run_shown sc_do "$AM" start "${IDS[@]}" || rc=1; fi
	else
		term_open "Start $n"
		others_note "$AM"
		if [[ ${M_KIND[$AM]} == pm2 ]]; then run_shown p2_do "$AM" start "${w[@]}" || rc=1; else run_shown sc_do "$AM" start "${IDS[@]}" || rc=1; fi
	fi
	if ((rc == 0)) && started_ok "$AI"; then
		term_close "$n started" "$GR"
	else term_close "$n did not start — L shows its logs" "$RE"; fi
}

do_stop() { # on AI
	local n=${A_NAME[$AI]} rc=0
	if [[ ${A_FLAG[$AI]} == *" module "* ]]; then
		toast "$n is a pm2 module: it can only be restarted" "$YE"
		return
	fi
	app_ids "$AI"
	term_open "Stop $n"
	others_note "$AM"
	[[ -n ${A_PORT[$AI]} ]] && printf '  It listens on: %s\n\n' "${A_PORT[$AI]}"
	if ! ask_down "$AI" "Stop $n (${A_UP[$AI]} running)?"; then
		term_close "unchanged"
		return
	fi
	if [[ ${M_KIND[$AM]} == pm2 ]]; then run_shown p2_do "$AM" stop "$n" || rc=1; else run_shown sc_do "$AM" stop "${IDS[@]}" || rc=1; fi
	if [[ -z $GATE ]] && ((rc == 0)); then
		app_state "$AI"
		((NU)) && rc=1
	fi
	((rc)) && cli_done 1
	if ((rc)); then term_close "$n was not stopped" "$RE"; else term_close "$n stopped" "$GR"; fi
}

do_restart() { # [reload|restart] ; R
	local n rc=0 how=${1:-}
	sel_app R || return
	n=${A_NAME[$AI]}
	[[ ${A_ST[$AI]} == saved || ${A_ST[$AI]} == "not loaded" ]] && {
		do_start
		return
	}
	app_ids "$AI"
	term_open "Restart $n"
	others_note "$AM"
	if [[ -z $how && ${A_MODE[$AI]} == cluster ]] && ((A_UP[AI] > 0)); then
		form_new
		form_add how "how" pick "" "one by one keeps the port answering; all at once is a clean start" "reload one by one|restart at once"
		form_run Continue || {
			term_close "unchanged"
			return
		}
	fi
	how=${how%% *}
	[[ $how == reload ]] || how=restart
	[[ ${M_KIND[$AM]} == pm2 ]] && printf '  Its environment stays as it is: this never passes on the one of this shell.\n\n'
	procs "${A_N[$AI]}"
	if ! ask_down "$AI" "$([[ $how == reload ]] && printf 'Reload' || printf 'Restart') $n ($PL)?"; then
		term_close "unchanged"
		return
	fi
	if [[ ${M_KIND[$AM]} == pm2 ]]; then run_shown p2_do "$AM" "$how" "$n" || rc=1; else run_shown sc_do "$AM" restart "${IDS[@]}" || rc=1; fi
	if ((rc == 0)) && started_ok "$AI"; then
		term_close "$n ${how}ed" "$GR"
	else term_close "$n is not up again — L shows its logs" "$RE"; fi
}

do_resurrect() { # manager index
	local n=0 i
	for ((i = 0; i < ${#A_M[@]}; i++)); do [[ ${A_M[$i]} == "$1" && ${A_ST[$i]} == saved ]] && n=$((n + 1)); done
	if ((n > 1 && CLI_ON)) && ((CLI_YES || ! CLI_TTY)); then
		cli_bad "pm2 of ${M_USER[$1]} does not run, and would start all $n saved apps, not one: pm2 resurrect does that"
		return
	fi
	term_open "Bring back the saved apps"
	printf '  pm2 of %s does not run. pm2 resurrect starts its daemon and all %s saved apps.\n\n' "${M_USER[$1]}" "$n"
	if ! confirm_yes "  Start them all? [y/N] "; then
		term_close "unchanged"
	elif run_shown p2_do "$1" resurrect; then
		term_close "saved apps brought back" "$GR"
	else term_close "pm2 resurrect failed" "$RE"; fi
}

f_scale() {
	[[ $num =~ ^[1-9][0-9]?$ ]] && ((num <= 64)) && return 0
	form_bad num "1 to 64"
	return 1
}

do_scale() { # [number] ; x
	local n num="" was
	sel_app x || return
	n=${A_NAME[$AI]} was=${A_N[$AI]}
	if [[ ${M_KIND[$AM]} != pm2 ]]; then
		toast "supervisor counts processes in its config: e, then numprocs= and process_name=" "$YE"
		return
	elif [[ ${A_MODE[$AI]} != cluster ]]; then
		toast "$n runs in fork mode: more of them would fight for the same port" "$YE"
		return
	elif [[ ${A_ST[$AI]} == saved ]]; then
		toast "bring the saved apps back first (t)" "$YE"
		return
	fi
	if [[ -n ${1:-} ]]; then
		num=$1
		[[ $num =~ ^[1-9][0-9]?$ ]] && ((num <= 64)) || {
			cli_bad "scale takes a number from 1 to 64"
			return
		}
	fi
	term_open "Scale $n"
	others_note "$AM"
	if [[ -z $num ]]; then
		form_new
		form_add num "processes" text "$was" "now $was; 1 to 64, one per CPU is common"
		form_run Continue f_scale || {
			term_close "unchanged"
			return
		}
	fi
	if ((num == was)); then
		procs "$was"
		cli_same "$n has $PL already"
		term_close "$n has $PL already"
		return
	fi
	((num < was)) && procs "$((was - num))" && printf '  The oldest end first (%s), whatever they are working on.\n\n' "$PL"
	if ! ask_down "$AI" "Run $num instead of $was?"; then
		term_close "unchanged"
	elif run_shown p2_do "$AM" scale "$n" "$num" && started_ok "$AI"; then
		offer_save "$AM"
		procs "$num"
		term_close "$n: $PL" "$GR"
	else term_close "$n was not scaled" "$RE"; fi
}

do_delete() { # d
	local n typed="" f
	sel_app d || return
	n=${A_NAME[$AI]}
	if [[ ${M_KIND[$AM]} == sup ]]; then
		sup_delete
		return
	fi
	if [[ ${A_ST[$AI]} == saved ]]; then
		toast "it is only in the saved list: bring it back (t), delete it, save the list" "$YE"
		return
	elif [[ ${A_FLAG[$AI]} == *" module "* ]]; then
		toast "a pm2 module is removed with: pm2 uninstall $n" "$YE"
		return
	fi
	term_open "Delete $n"
	others_note "$AM"
	printf '  pm2 stops it and forgets it. Its files and logs stay:\n    %s\n\n' "${A_CMD[$AI]}"
	[[ ${A_FLAG[$AI]} == *" own "* ]] && printf '  %sThis toolbox runs inside it: your session ends.%s\n\n' "$YE" "$R"
	ask_name typed "  Type $n to delete it: " "$n"
	if [[ $typed != "$n" ]]; then
		term_close "unchanged"
	elif run_shown p2_do "$AM" delete "$n"; then
		offer_save "$AM"
		term_close "$n deleted" "$GR"
	else term_close "$n was not deleted" "$RE"; fi
}

do_flush() { # c ; on apps the app's logs, on logs those of the selected file's app
	local i m n rc=0 kb=0 k f
	if ((SHEET == 1)); then
		action_busy && return
		sel_gi || return
		if [[ -z ${G_APP[$GI]} ]]; then
			do_empty "$GI"
			return
		fi
		i=${G_APP[$GI]} m=${G_M[$GI]}
		[[ ${M_ST[$m]} == up && -n ${M_BIN[$m]} ]] || {
			toast "${M_NOTE[$m]:-its manager does not run}" "$YE"
			return
		}
		if [[ ${M_KIND[$m]} == pm2 ]]; then p2_safe "${A_NAME[$i]}" || return; else sc_safe "$i" || return; fi
	else
		sel_app c || return
		i=$AI m=$AM
	fi
	n=${A_NAME[$i]}
	term_open "Empty the logs of $n"
	others_note "$m"
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_APP[$k]} == "$i" ]] || continue
		((G_KB[k] > 0)) || continue
		kb=$((kb + G_KB[k]))
		kb_human "${G_KB[$k]}"
		printf '    %8s  %s\n' "$KBH" "${G_PATH[$k]}"
	done
	((kb)) || printf '    %snothing in them%s\n' "$DI" "$R"
	printf '\n'
	if ! confirm_yes "  What is in them is gone. Empty them? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if [[ ${M_KIND[$m]} == pm2 ]]; then
		run_shown p2_do "$m" flush "$n" || rc=1
	else
		app_ids "$i"
		run_shown sc_do "$m" clear "${IDS[@]}" || rc=1
	fi
	if ((rc)); then term_close "the logs were not emptied" "$RE"; else term_close "logs of $n emptied" "$GR"; fi
}

empty_as() { # manager index, file : as the manager's user, so a planted link leads nowhere new
	user_argv "${M_AS[$1]}" / || return 1
	# shellcheck disable=SC2016
	${UA[@]+"${UA[@]}"} sh -c '[ -f "$1" ] && : >"$1"' sh "$2" </dev/null 2>&1 | mask_lines
	return "${PIPESTATUS[0]}"
}

do_empty() { # log index : the manager's own log
	term_open "Empty ${G_PATH[$1]##*/}"
	others_note "${G_M[$1]}"
	kb_human "${G_KB[$1]#-}"
	printf '  %s, %s\n\n' "${G_PATH[$1]}" "$KBH"
	if ! confirm_yes "  Empty it? [y/N] "; then
		term_close "unchanged"
	elif run_shown empty_as "${G_M[$1]}" "${G_PATH[$1]}"; then
		term_close "${G_PATH[$1]##*/} emptied" "$GR"
	else term_close "not emptied" "$RE"; fi
}

show_log() { # file, on an open screen
	[[ -f $1 ]] || r_root "$1" test -f "$1" || {
		term_close "this is no regular file" "$YE"
		return
	}
	PB_FOLLOW=(r_root "$1" tail -n 50 -f "$1")
	page_file "$1" end
	term_close ""
}

do_logs() { # L, Enter on apps and logs
	local i k list="" pick="" first="" bad=0
	if ((SHEET == 1)); then
		sel_gi || return
		[[ ${G_KB[$GI]} != -1 ]] || {
			toast "missing, or not readable (S asks as root)" "$YE"
			return
		}
		term_open "${G_PATH[$GI]##*/}"
		show_log "${G_PATH[$GI]}"
		return
	fi
	((SHEET == 0)) || {
		not_here L "it shows the logs of an app"
		return
	}
	action_busy && return
	sel_gi || return
	i=$GI
	app_code "${A_ST[$i]}"
	[[ $AC == g || $AC == d ]] || bad=1
	# With content first; of a broken app the error log before the others.
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_APP[$k]} == "$i" ]] && ((G_KB[k] > 0)) || continue
		if ((bad)) && [[ ${G_KIND[$k]} == error ]]; then list="${G_PATH[$k]}${list:+|}$list"; else list+="${list:+|}${G_PATH[$k]}"; fi
	done
	if [[ -z $list ]]; then
		if [[ ${M_KIND[${A_M[$i]}]} == srv ]]; then
			toast "nobody collects its output here: see the logs tool, or its --access-logfile" "$YE"
		else toast "its logs are empty, missing or not readable" "$YE"; fi
		return
	fi
	term_open "Logs of ${A_NAME[$i]}"
	pick=$list
	if [[ $list == *\|* ]]; then
		form_new
		form_add pick "file" pick "" "←→ changes it" "$list"
		form_run Open || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
	fi
	show_log "$pick"
}

app_text() { # app index : everything that is known, nothing that is secret
	local i=$1 m=${A_M[$1]} k
	kind_name "$m"
	dur "${A_SECS[$i]}"
	printf 'name       %s\nmanager    %s of %s (%s)\nstate      %s%s\n' "${A_NAME[$i]}" "$KN" "${M_USER[$m]:--}" "${M_HOME[$m]:--}" "${A_ST[$i]}" "${A_WHY[$i]:+, ${A_WHY[$i]}}"
	printf 'uptime     %s\nrestarts   %s\nmode       %s\nuser       %s\n' "${DUR:--}" "${A_RST[$i]:--}" "${A_MODE[$i]}" "${A_USER[$i]}"
	printf 'command    %s\nfolder     %s\nlistens    %s\nconfig     %s\n' "${A_CMD[$i]}" "${A_CWD[$i]:--}" "${A_PORT[$i]:--}" "${A_CONF[$i]:--}"
	[[ -n ${A_SRV[$i]} ]] && printf 'server     %s\n' "${A_SRV[$i]}"
	printf '\nprocesses\n'
	for ((k = 0; k < ${#I_APP[@]}; k++)); do
		[[ ${I_APP[$k]} == "$i" ]] || continue
		dur "${I_SECS[$k]}"
		KBH=-
		[[ -n ${I_MEM[$k]} ]] && kb_human "${I_MEM[$k]}"
		printf '  %-24s pid %-8s %-10s up %-8s %s\n' "${I_ID[$k]}" "${I_PID[$k]:--}" "${I_ST[$k]}" "${DUR:--}" "$KBH"
	done
	printf '\nlogs\n'
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do [[ ${G_APP[$k]} == "$i" ]] && printf '  %-6s %s\n' "${G_KIND[$k]}" "${G_PATH[$k]}"; done
	[[ ${M_KIND[$m]} == srv ]] || printf '\nIts environment is not shown: values in it are often passwords.\n'
}

do_view() { # v
	sel_gi || return
	case $SHEET in
	0)
		term_open "${A_NAME[$GI]}"
		page app_text "$GI"
		;;
	2)
		term_open "${C_PATH[$GI]##*/} (secrets hidden)"
		page conf_text "${C_PATH[$GI]}" "${C_KIND[$GI]}"
		;;
	3)
		term_open "${B_NAME[$GI]}"
		printf '  %s\n\n  %s\n' "${B_ST[$GI]}" "${B_TEXT[$GI]}"
		;;
	*)
		not_here v "it shows an app or a config file"
		return
		;;
	esac
	term_close ""
}

# --- Config files -----------------------------------------------------------------
# What an "env" or "args" key or environment= holds is replaced before anything is
# shown, and so is a comment that may hold an old one. In an ecosystem file a secret
# may as well stand in a variable or a YAML anchor: there only the values of the
# keys in OKK are shown, every other text and number is not.
# An ecosystem file is JavaScript: it is only read here, by brackets and quotes.
HIDE_AWK="$ARGS_AWK"'
BEGIN {
	QT = "\"\047`"
	n = split("name script cwd instances exec_mode exec_interpreter interpreter namespace version watch ignore_watch watch_delay autorestart autostart max_restarts min_uptime restart_delay max_memory_restart exp_backoff_restart_delay out_file output error_file error log_file log pid_file log_date_format log_type merge_logs combine_logs time cron_restart cron kill_timeout listen_timeout wait_ready shutdown_with_message treekill source_map_support disable_source_map_support instance_var increment_var filter_env vizion user uid gid node_version force host ref repo path", a, " ")
	for (i = 1; i <= n; i++) OKK[a[i]] = 1
}
function lead(s) { match(s, /^[ \t]*/); return RLENGTH }
mode == "sup" {
	if ($0 ~ /^[ \t]*[;#]/) { # an old value may stand in a comment
		if (tolower($0) ~ /environment|password/) hidc = 1
		else if ($0 !~ /=/) hidc = 0
		print hidc ? "; (hidden)" : $0; next
	}
	hidc = 0
	if ($0 ~ /^\[/ || $0 ~ /^[ \t]*$/) { hid = cm = 0; print; next }
	if ($0 ~ /^[ \t]/ && hid) { print "  (hidden)"; next }
	if ($0 ~ /^[ \t]/ && cm) { print substr($0, 1, lead($0)) hide($0); next }
	hid = cm = 0
	if (tolower($0) ~ /^[ \t]*(environment|password)[ \t]*[=:]/) { sub(/[=:].*/, "=(hidden)"); hid = 1 }
	else if (tolower($0) ~ /^[ \t]*command[ \t]*[=:]/) { match($0, /[=:][ \t]*/); print substr($0, 1, RSTART + RLENGTH - 1) hide(substr($0, RSTART + RLENGTH)); cm = 1; next }
	print; next
}
mode == "yaml" {
	if (hid && ($0 ~ /^[ \t]*$/ || lead($0) > hid - 1)) next
	hid = 0
	sub(/^[ \t]*#.*/, "# …"); sub(/[ \t]#.*/, " # …")
	if ($0 ~ /^[ \t]*(# …|---|\.\.\.)?[ \t]*$/) { print; next }
	match($0, /^[ \t-]*/); in_ = RLENGTH; x = substr($0, 1, in_); v = substr($0, in_ + 1)
	if (match(v, /^["\047]?[A-Za-z0-9_.-]+["\047]?[ \t]*:([ \t]|$)/)) {
		k = substr(v, 1, RLENGTH); v = substr(v, RLENGTH + 1); w = k; gsub(/["\047 \t:]/, "", w); sub(/^[ \t]+/, "", v)
		sub(/[ \t]+$/, "", k); ok = -1
		if (w ~ /^(env[A-Za-z0-9_]*|[a-z_]*args)$/) { print x k " (hidden)"; hid = in_ + 1; next }
		if (w in OKK) { ok = in_; print; next }
		if (v == "" || v ~ /^[&*][A-Za-z0-9_-]+$/) { print; next }
		print x k " (hidden)"; next
	}
	if (ok >= 0 && in_ > ok && x ~ /-/) { print; next }
	print x "(hidden)"; next
}
{ t = t $0 "\n" }
function put(s) { o = o s }
END {
	if (mode != "js") exit
	n = length(t); o = w = ""; d = 0; hd = ov = -1; q = prev = ""; gap = 0
	for (i = 1; i <= n; i++) {
		c = substr(t, i, 1); c2 = substr(t, i, 2)
		if (q != "") { # in a text
			if (c == "\\") { b = b c2; i++; continue }
			if (c != q && (c != "\n" || q == "`")) { b = b c; continue }
			if (hd < 0) {
				# A key, or the value of a key that may be seen.
				key = 0
				if (prev ~ /^[{,]$/) { j = i + 1; while (substr(t, j, 1) ~ /[ \t\r\n]/) j++; key = substr(t, j, 1) == ":" }
				put(q (key || ov >= 0 ? b : "(hidden)") c); w = key ? b : ""
			}
			prev = "s"; q = ""
			continue
		}
		if (c2 == "//" || c2 == "/*") { # a comment goes: it may hold an old value
			if (c2 == "//") { j = index(substr(t, i), "\n"); i += (j ? j : n) - 2 }
			else { j = index(substr(t, i + 2), "*/"); i += j ? j + 2 : n }
			if (hd < 0) put("/* … */")
			continue
		}
		if (c == "/" && (prev == "" || prev ~ /^[(,=:\[!&|?{};>]$/)) { # a pattern: a quote in it opens nothing
			for (e = 0; ++i <= n; ) {
				c = substr(t, i, 1)
				if (c == "\\") i++
				else if (c == "[") e = 1
				else if (c == "]") e = 0
				else if ((c == "/" && !e) || c == "\n") break
			}
			if (hd < 0) put("/(hidden)/")
			prev = "s"; w = ""
			continue
		}
		if (hd >= 0) {
			if (index(QT, c)) { q = c; b = "" }
			else if (index("[{(", c)) d++
			else if (index("]})", c)) { if (d == hd) { hd = -1; put(" " c); d-- } else d-- }
			else if ((c == "," || c == ";") && d == hd) { hd = -1; put(c) }
			else if (c == "\n" && d == hd && seen) { hd = -1; put(c) }
			if (hd >= 0 && c !~ /[ \t\n]/) seen = 1
			w = ""; if (c !~ /[ \t\r\n]/) prev = c
			continue
		}
		if (index(QT, c)) { q = c; b = ""; w = ""; continue }
		if (c ~ /[0-9]/ && (w == "" || gap)) { # a number
			for (j = i; substr(t, j, 1) ~ /[0-9A-Za-z_.]/; j++);
			put(ov >= 0 ? substr(t, i, j - i) : "(hidden)")
			i = j - 1; prev = "s"; w = ""; gap = 0
			continue
		}
		if (c ~ /[A-Za-z0-9_$.]/) { if (gap) w = ""; w = w c; gap = 0; put(c); prev = "w"; continue }
		if (c ~ /[ \t\r\n]/) { gap = 1; put(c); continue }
		if ((c == ":" || c == "=") && w ~ /^(env[A-Za-z0-9_$]*|[a-z_]*args)$/) { put(c " (hidden)"); hd = d; seen = 0; w = ""; gap = 0; prev = c; continue }
		if (c == ":" && w in OKK) ov = d
		else if (c == ";" || c == "=" || ((c == ":" || c == ",") && d <= ov)) ov = -1
		if (index("[{(", c)) d++; else if (index("]})", c)) { d--; if (d < ov) ov = -1 }
		w = ""; gap = 0; put(c); prev = c
	}
	printf "%s", o
}'

conf_text() { # file kind : its text without secrets
	local m=js LC_ALL=C
	[[ $2 == ecosystem ]] || m=sup
	[[ $1 == *.y*ml ]] && m=yaml
	conf_raw "$1" | LC_ALL=C awk -v mode="$m" "$HIDE_AWK" | while IFS= read -r m || [[ -n $m ]]; do
		m=${m//$'\302'[$'\200'-$'\237']/?}
		act_mask "$m"
		# act_mask joins blanks at the front: the indent is put back.
		printf '%s%s\n' "${m%%[![:space:]]*}" "${ACT_AM#"${ACT_AM%%[![:space:]]*}"}"
	done
}

conf_raw() { # file
	[[ -e $1 && ! -f $1 ]] && return 1 # a pipe would never end
	if [[ -r $1 ]]; then cat -- "$1"; else as_root cat -- "$1"; fi
}

conf_diff() { # old new kind : as - and + lines, secrets hidden
	local d
	bg_dir || return # it goes with the process, whatever ends that
	d=$(mktemp -d "$BG_DIR/diff.XXXXXX") || return
	conf_text "$1" "$3" >"$d/a"
	conf_text "$2" "$3" >"$d/b"
	if cmp -s "$d/a" "$d/b"; then printf '\n  %sonly hidden values or comments change%s\n\n' "$DI" "$R"; else
		wf_diff "$d/a" "$d/b"
		[[ $(diff <(conf_raw "$1") <(conf_raw "$2") | grep -c '^[<>]') == $(diff "$d/a" "$d/b" | grep -c '^[<>]') ]] ||
			printf '  %shidden values or comments change too%s\n\n' "$DI" "$R"
	fi
	rm -rf -- "${d:?}"
}

BK_ROOT=$WF_DIR
OWN="" PRE="" PRE_BAD=0
CH_F="" CH_B="" CH_NEW=0 CH_M="" CH_UPD=""

conf_put() { # new target : wf_put, a backup folder per folder ("/" as "%")
	local d=${2%/*}
	WF_DIR=$BK_ROOT/${d//\//%}
	wf_put "$1" "$2"
}

# While a change is written, checked and applied, a TERM or HUP undoes it.
conf_change() { # new target manager : conf_put as the start of such a change
	CH_F=$2 CH_M=$3 CH_B="" CH_UPD="" CH_NEW=0 WF_MADE=""
	wf_there "$2" || CH_NEW=1
	[[ -n $GATE ]] || {
		trap 'conf_abort 15' TERM
		trap 'conf_abort 1' HUP
	}
	if conf_put "$1" "$2"; then
		CH_B=$WF_MADE
		return 0
	fi
	conf_settle
	return 1
}

conf_settle() { # the change stands, or is undone
	CH_F="" CH_B="" CH_UPD=""
	if ((CLI_ON)); then trap - TERM HUP; else trap on_signal TERM HUP; fi
}

conf_undo() { # the old file again
	local b=${CH_B:-$WF_MADE}
	if [[ -n $b && $CH_NEW == 0 ]]; then
		conf_put "$b" "$CH_F"
	elif ((CH_NEW)); then wf_rm "$CH_F"; fi
}

conf_abort() { # signal-number : TERM or HUP in the middle of a change
	local on=$ACT_ON f=$CH_F ok="" IFS=$' \t\n' # a question reads with an empty one
	local -a w
	trap '' TERM HUP INT PIPE
	# The terminal may be gone: what is undone here is not printed.
	exec 8>&1 9>&2 >/dev/null 2>&1
	ACT_ON=0
	if [[ -n $f ]]; then
		conf_undo && ok=1
		if [[ -n $CH_M && ${M_KIND[$CH_M]:-} == sup && ${M_ST[$CH_M]} == up ]]; then
			ut_tmo 20 sc_run "$CH_M" reread
			read -r -a w < <(printf '%s\n' "$CH_UPD")
			((${#w[@]})) && ut_tmo 30 sc_run "$CH_M" update "${w[@]}"
		fi
	fi
	ACT_ON=$on
	exec >&8 2>&9 8>&- 9>&-
	bg_cleanup
	restore_term
	[[ -n $ok ]] && printf '\n  stopped in the middle of a change: %s is as it was before\n' "$f" 2>/dev/null
	((CLI_ON)) && exit $((128 + $1))
	exit 130
}

conf_sum() { conf_raw "$1" 2>/dev/null | cksum; }

sel_conf() { # key : -> CI, the config file behind the selection
	local k d
	CI=""
	sel_gi || return 1
	case $SHEET in
	2) CI=$GI ;;
	0)
		if [[ ${M_KIND[${A_M[$GI]}]} == srv ]]; then
			toast "nobody manages this one: its unit is in the services tool" "$YE"
			return 1
		fi
		for ((k = 0; k < ${#C_PATH[@]}; k++)); do
			d=${C_PATH[$k]}
			if [[ -n ${A_CONF[$GI]} ]]; then
				[[ $d == "${A_CONF[$GI]}" ]] && CI=$k
			elif [[ ${C_KIND[$k]} == ecosystem && ${C_M[$k]} == "${A_M[$GI]}" && ${d%/*} == "${A_CWD[$GI]}" ]]; then CI=${CI:-$k}; fi
		done
		[[ -n $CI ]] || {
			toast "no ecosystem file in its folder: pm2 keeps this app's settings itself" "$YE"
			return 1
		}
		;;
	*)
		not_here "$1" "it works on a config file"
		return 1
		;;
	esac
}

conf_ours() { # manager index ("" = none known), file : may we write it
	if [[ -n $1 && ${M_USER[$1]} != "$ME" && ${M_USER[$1]} != root ]]; then
		toast "this belongs to ${M_USER[$1]}: edit it as that user" "$YE"
		return 1
	fi
	wf_may "$2" && return 0
	toast "$WF_WHY" "$YE"
	return 1
}

js_check() { # file : does node read it; nothing in it runs
	case $1 in
	*.json) node -e 'try { JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")) } catch (e) { console.error("not valid JSON"); process.exit(1) }' "$1" ;;
	*.js | *.cjs | *.mjs) node --check "$1" ;;
	*) return 0 ;;
	esac 2>&1 | mask_lines
	return "${PIPESTATUS[0]}"
}

do_check() { # T
	local f m
	((SHEET == 2)) || {
		not_here T "it checks a config file"
		return
	}
	sel_conf T || return
	f=${C_PATH[$CI]} m=${C_M[$CI]}
	term_open "Check ${f##*/}"
	if [[ ${C_KIND[$CI]} == ecosystem ]]; then
		if ! command -v node >/dev/null 2>&1; then
			term_close "node is not on this PATH" "$YE"
		elif run_read js_check "$f"; then
			term_close "${f##*/}: the syntax is fine (nothing in it ran)" "$GR"
		else term_close "${f##*/} has a syntax error" "$RE"; fi
		return
	fi
	if [[ ${M_ST[$m]} != up || -z ${M_BIN[$m]} ]]; then
		term_close "${M_NOTE[$m]:-supervisord does not answer}" "$YE"
		return
	fi
	printf '  %ssupervisord reads the files again and applies nothing.%s\n\n' "$DI" "$R"
	GATE_READ=1 sc_reread "$m"
	if [[ -z $RR_ERR ]]; then
		term_close "supervisord accepts its config${RR:+; not applied yet: $RR}" "$GR"
	else term_close "supervisord does not accept it" "$RE"; fi
}

sc_reread() { # manager index -> RR ("name: changed" lines as "name name"), RR_ERR
	local l out rd=$GATE_READ
	GATE_READ=0
	RR="" RR_ERR="" RR_KIND=""
	if [[ -n $GATE ]] && ((!rd)); then
		run_shown sc_do "$1" reread
		return 0
	fi
	out=$(ut_tmo 20 sc_run "$1" reread 2>&1) || RR_ERR=1
	cmd_label sc_run "$1" reread
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	printf '%s\n\n' "$out" | mask_lines
	case $out in *ERROR* | *error:*) RR_ERR=1 ;; esac
	[[ -n $RR_ERR ]] && return 1
	while IFS= read -r l; do
		case $l in
		*": available" | *": changed" | *": disappeared")
			[[ ${l%%:*} =~ ^[^[:space:]/]+$ ]] || continue
			RR+="${RR:+ }${l%%:*}" RR_KIND+="${l%%:*}|${l##*: }"$'\n'
			;;
		esac
	done < <(printf '%s\n' "$out")
	return 0
}

conf_back() { # manager, target : the old file again, then let supervisord read it
	local rc=0
	printf '\n  %sPutting it back.%s\n\n' "$YE" "$R"
	conf_undo || rc=1
	sc_reread "$1"
	cli_done 1
	((rc == 0)) || printf '  %s✖ it could not be put back. The old one is %s%s\n' "$RE" "${CH_B:-gone}" "$R"
	return $rc
}

sup_own() { # manager file new-content : the groups this file decides, before and after -> OWN
	local i n
	OWN=" "
	for ((i = 0; i < ${#I_APP[@]}; i++)); do
		n=${I_APP[$i]}
		[[ ${A_M[$n]} == "$1" && ${A_CONF[$n]} == "$2" ]] || continue
		n=${I_ID[$i]%%:*}
		[[ $OWN == *" $n "* ]] || OWN+="$n "
	done
	while IFS= read -r n; do [[ $OWN == *" $n "* ]] || OWN+="$n "; done < <({
		wf_there "$2" && conf_raw "$2" 2>/dev/null
		printf '\n'
		cat -- "$3"
	} | LC_ALL=C awk '/^\[(program|group|eventlistener|fcgi-program):/ { sub(/\].*/, ""); sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); if ($0 !~ /[ \t]/) print }')
}

sup_states() { # manager : "name|state|text" of every process
	ut_tmo 15 sc_run "$1" status 2>/dev/null | LC_ALL=C awk -v mgr=0 "$SS_AWK" | LC_ALL=C awk -F '|' '{ print $3 "|" $4 "|" $7 }'
}

sup_settled() { # manager, " groups " -> NOW, their states once none is starting any more
	local k n s
	for k in 1 2 3 4 5 6; do
		sleep 2
		NOW=$(sup_states "$1")
		while IFS='|' read -r n s _; do [[ $2 == *" ${n%%:*} "* && $s == starting ]] && continue 2; done < <(printf '%s\n' "$NOW")
		break
	done
	return 0
}


# What a changed config makes supervisord do, and doing it. OWN: the groups of the
# file in hand, always applied; PRE: what waited before, left alone; PRE_BAD: that
# is not known. Each process is compared with what it did before.
sup_apply() { # manager, file ("" = none was written) , "NAME" already typed : -> 0 applied and up
	# 1 put back   2 saved only   3 applied, something new or changed is down
	# 4 applied, what was down before still is   5 could not be put back
	local m=$1 f=$2 g k i t a names="" own="" bad="" skip="" old="" typed=""
	local -a w
	sc_reread "$m"
	if [[ -n $GATE ]]; then
		read -r -a w < <(printf '%s\n' "$OWN")
		((${#w[@]})) && run_shown sc_do "$m" update "${w[@]}"
		return 0
	fi
	if [[ -n $RR_ERR ]]; then
		printf '  %s✖ supervisord does not accept this.%s\n' "$RE" "$R"
		[[ -n $f ]] || return 5
		conf_back "$m" "$f" || return 5
		return 1
	fi
	while IFS='|' read -r g k; do
		[[ -n $g ]] || continue
		if [[ $OWN != *" $g "* ]] && { ((PRE_BAD)) || [[ " $PRE " == *" $g "* ]]; }; then
			printf '    %-24s %swaited before this: left alone%s\n' "$g" "$DI" "$R"
			continue
		elif [[ $g == all ]]; then
			printf '    %-24s %ssupervisorctl update takes this name for every group: run it yourself%s\n' "$g" "$YE" "$R"
			skip=1
			continue
		fi
		names+="${names:+ }$g"
		a=0
		for ((i = 0; i < ${#I_ID[@]}; i++)); do
			t=${I_APP[$i]}
			[[ ${I_ID[$i]%%:*} == "$g" && ${A_M[$t]} == "$m" ]] || continue
			[[ ${I_ST[$i]} == online ]] && a=$((a + 1))
			[[ ${A_FLAG[$t]} == *" own "* && $k != available ]] && own=${A_NAME[$t]}
		done
		case $k in
		available) k="is new: starts, unless autostart=false" ;;
		changed) k="restarts ($a running)" ;;
		*) k="stops and goes ($a running)" ;;
		esac
		printf '    %-24s %s\n' "$g" "$k"
	done < <(printf '%s' "$RR_KIND")
	if [[ -z $names ]]; then
		[[ -z $skip ]] || return 2
		printf '\n  Nothing to restart. (A change in [supervisord] counts after its service restarts.)\n'
		return 0
	fi
	printf '\n'
	if [[ -n $own ]]; then
		if [[ ${3:-} != "$own" ]]; then
			printf '  %sThis toolbox runs inside %s. Your session ends with it.%s\n\n' "$YE" "$own" "$R"
			ask_name typed "  Type the app's name to apply this now: " "$own"
			[[ $typed == "$own" ]] || return 2
		fi
		conf_settle # the hangup that follows must not undo it
	elif [[ -z ${3:-} ]]; then
		confirm_yes "  Apply this now? [y/N] " || return 2
	fi
	old=$'\n'$(sup_states "$m")$'\n'
	read -r -a w < <(printf '%s\n' "$names")
	[[ -n $CH_F ]] && CH_UPD=$names
	run_shown sc_do "$m" update "${w[@]}"
	((ACT_ON)) && act_status "looking whether they stay up…"
	sup_settled "$m" " $names "
	while IFS='|' read -r g k i; do
		[[ " $names " == *" ${g%%:*} "* ]] || continue
		case $k in
		fatal | backoff | exited)
			t=${old#*$'\n'"$g|"} t=${t%%|*}
			[[ $old == *$'\n'"$g|"* ]] || t=""
			if [[ $k == exited ]]; then
				a="" # a program may end by itself
			elif [[ $t == running || $t == starting ]]; then
				bad=1 a="ran before this change"
			elif [[ $t == fatal || $t == backoff ]]; then
				a="was down before too"
				bad=${bad:-4}
			else
				a=""
				[[ $bad == 1 ]] || bad=3
			fi
			printf '  %s%s: %s %s%s%s\n' "$RE" "$g" "$k" "$i" "${a:+ ($a)}" "$R"
			;;
		*) printf '  %s: %s\n' "$g" "$k" ;;
		esac
	done < <(printf '%s\n' "$NOW")
	if [[ $bad == 1 && -n $f && -n $CH_F ]]; then
		conf_back "$m" "$f" || return 5
		run_shown sc_do "$m" update "${w[@]}"
		sup_settled "$m" " $names "
		while IFS='|' read -r g k i; do [[ " $names " == *" ${g%%:*} "* ]] && printf '  %s: %s %s\n' "$g" "$k" "$i"; done < <(printf '%s\n' "$NOW")
		return 1
	fi
	# Its own word for it, not the exit code: what still waits was not applied.
	sc_reread "$m" >/dev/null
	for g in "${w[@]}"; do
		[[ " $RR " == *" $g "* ]] || continue
		printf '  %s%s still waits for its update%s\n' "$YE" "$g" "$R"
		cli_done 1
		return 2
	done
	[[ -z $skip ]] || return 2
	case $bad in
	1 | 3)
		cli_done 1
		return 3
		;;
	4) return 4 ;;
	esac
	return 0
}

sup_result() { # code of sup_apply, what : closes the screen
	conf_settle
	case $1 in
	0) term_close "$2" "$GR" ;;
	1) term_close "put back as it was" "$RE" ;;
	2) term_close "saved, not applied: supervisorctl update does it" "$YE" ;;
	3) term_close "saved and applied, but it does not stay up — see its logs" "$RE" ;;
	4) term_close "$2; what was down before still is" "$YE" ;;
	*) term_close "supervisord refused it, and the old file could not be put back" "$RE" ;;
	esac
}

sup_pre() { # manager : the names that already wait for an update -> PRE ; 1 = the config is broken already (PRE_BAD)
	PRE="" PRE_BAD=0
	[[ -n $GATE ]] && return 0
	sc_reread "$1" >/dev/null
	PRE=$RR
	[[ -z $RR_ERR ]] && return 0
	PRE_BAD=1
	return 1
}

do_edit() { # e, Enter on config
	local f m k tmp d rc=""
	action_busy && return
	sel_conf e || return
	f=${C_PATH[$CI]} m=${C_M[$CI]} k=${C_KIND[$CI]}
	conf_ours "$m" "$f" || return
	[[ -n ${C_SUM[$CI]} ]] || {
		toast "not readable for you (S asks as root)" "$YE"
		return
	}
	term_open "Edit ${f##*/}"
	if [[ $(conf_sum "$f") != "${C_SUM[$CI]}" ]]; then
		term_close "it changed since it was listed: look at it again" "$YE"
		return
	fi
	# In the folder that goes with this process, whatever ends it.
	bg_dir && d=$(mktemp -d "$BG_DIR/edit.XXXXXX") || {
		term_close "no temporary folder" "$RE"
		return
	}
	tmp=$d/${f##*/}
	wf_get "$f" && (umask 077 && printf '%s' "$WF_OLD" >"$tmp") || {
		rm -rf -- "${d:?}"
		term_close "$f could not be copied" "$RE"
		return
	}
	TMPDIR=$BG_DIR GATE_READ=1 edit_file "$tmp"
	if cmp -s "$tmp" <(printf '%s' "$WF_OLD"); then
		rm -rf -- "${d:?}"
		term_close "${f##*/} unchanged"
		return
	fi
	printf '  %s\n' "$f"
	conf_diff "$f" "$tmp" "$k"
	if [[ $(conf_sum "$f") != "${C_SUM[$CI]}" ]]; then
		conf_keep "$tmp" "$f"
		rm -rf -- "${d:?}"
		term_close "somebody else changed it meanwhile: nothing was written${KEPT:+; your text is kept as $KEPT, U shows it}" "$RE"
		return
	fi
	if ! confirm_yes "  Save it? [y/N] "; then
		rm -rf -- "${d:?}"
		term_close "unchanged"
		return
	fi
	if [[ $k == ecosystem ]]; then
		eco_save "$f" "$tmp" "$m"
	elif [[ ${M_ST[$m]} != up ]]; then
		if conf_change "$tmp" "$f" ""; then rc=6; else rc=7; fi
	elif ! sup_pre "$m" && ! confirm_yes "  supervisord does not accept its config even now. Save anyway? [y/N] "; then
		rc=8
	elif sup_own "$m" "$f" "$tmp" && conf_change "$tmp" "$f" "$m"; then
		rm -rf -- "${d:?}"
		sup_apply "$m" "$f"
		rc=$?
	else rc=7; fi
	rm -rf -- "${d:?}" # before the screen waits for a key
	case $rc in
	"") eco_run "$f" "$m" ;;
	6)
		conf_settle
		term_close "saved, unchecked: supervisord does not answer" "$YE"
		;;
	7) term_close "not written" "$RE" ;;
	8) term_close "unchanged" ;;
	9) term_close "a syntax error: put back as it was" "$RE" ;;
	*) sup_result "$rc" "${f##*/} saved and applied" ;;
	esac
}

conf_keep() { # text target : beside the backups, under a backup's name -> KEPT
	local d=${2%/*} KEEP
	KEPT=""
	[[ -z $GATE ]] || return
	KEEP=$BK_ROOT/${d//\//%}
	(umask 077 && mkdir -p "$KEEP") 2>/dev/null || return
	wf_stamp
	KEEP=$KEEP/${2##*/}.$STAMP
	[[ ! -e $KEEP ]] && (umask 077 && cat -- "$1" >"$KEEP") 2>/dev/null && KEPT=${KEEP##*/}
}

eco_save() { # file new manager -> rc (do_edit's): "" saved, 7 not written, 9 put back
	conf_change "$2" "$1" "$3" || {
		rc=7
		return
	}
	if [[ -z $GATE ]] && command -v node >/dev/null 2>&1 && ! run_read js_check "$1"; then
		printf '\n  %sPutting it back.%s\n\n' "$YE" "$R"
		rc=9
		conf_undo || rc=7
		cli_done 1
	fi
	conf_settle
}

eco_run() { # file manager : the saved file, offered to pm2
	if [[ -z ${M_BIN[$2]} ]] || [[ ${M_ST[$2]} == denied ]]; then
		term_close "${1##*/} saved" "$GR"
		return
	fi
	printf '\n  pm2 can run it now: that starts or reloads every app the file names.\n  How many processes a running app has stays as it is: x changes that.\n\n'
	if ! ask_own "$2" "Run pm2 startOrReload on it?"; then
		term_close "${1##*/} saved; pm2 uses it at the next start of the file" "$GR"
	elif P2_CWD=${1%/*} run_shown p2_do "$2" startOrReload "$1" --update-env; then
		offer_save "$2"
		term_close "${1##*/} saved and run" "$GR"
	else term_close "saved, but pm2 failed on it (U puts the old one back)" "$RE"; fi
}

do_restore() { # U
	local d n t list="" pick="" i m="" rc=9
	((SHEET == 2)) || {
		not_here U "it puts a backup of a config file back"
		return
	}
	action_busy && return
	for d in "$BK_ROOT"/%*/; do
		[[ -d $d ]] || continue
		WF_DIR=${d%/}
		wf_backups '*'
		d=${WF_DIR##*/}
		while IFS= read -r n; do [[ -n $n && $n != *\|* ]] && list+="${list:+|}${d//%//}/$n"; done < <(printf '%s\n' "${WF_LIST//|/$'\n'}")
	done
	if [[ -z $list ]]; then
		toast "no backups yet: one is made before every change of a file" "$TX"
		return
	fi
	term_open "Restore a backup"
	form_new
	form_add pick "backup" pick "" "file, date and time" "$list"
	form_run Show || {
		term_close "unchanged"
		return
	}
	n=${pick##*/} d=${pick%/*}
	[[ $n =~ ^(.+)\.[0-9]{8}-[0-9]{6}-[0-9]+(-2)*$ ]] || {
		term_close "this is no backup of ours" "$RE"
		return
	}
	t=$d/${BASH_REMATCH[1]}
	n=$BK_ROOT/${d//\//%}/$n
	# Whose file it is: a manager must still use its folder.
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do [[ ${M_KIND[$i]} == sup && $t == *.conf || $t == "${M_HOME[$i]}" ]] && m=$i; done
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do [[ ${C_PATH[$i]} == "$t" ]] && m=${C_M[$i]}; done
	conf_ours "$m" "$t" || {
		term_close "$TOAST" "$YE"
		return
	}
	i=ecosystem
	[[ -n $m && ${M_KIND[$m]} == sup ]] && i=include
	bg_dir && TMPDIR=$BG_DIR wf_open "$n" || {
		term_close "not restored" "$RE"
		return
	}
	n=$TMPF
	printf '  %s\n' "$t"
	if wf_there "$t"; then
		if [[ $(conf_sum "$t") == "$(conf_sum "$n")" ]]; then
			rm -f -- "$TMPF"
			term_close "$t is the same already"
			return
		fi
		conf_diff "$t" "$n" "$i"
	else printf '  %sthe file is gone: it is made again%s\n\n' "$DI" "$R"; fi
	if ! confirm_yes "  Put it back? [y/N] "; then
		:
	elif [[ $i == include && ${M_ST[$m]} == up ]]; then
		sup_pre "$m" || true
		sup_own "$m" "$t" "$n"
		rc=7
		if conf_change "$n" "$t" "$m"; then
			sup_apply "$m" "$t"
			rc=$?
		fi
	elif conf_change "$n" "$t" ""; then rc=6; else rc=7; fi
	rm -f -- "$TMPF" # before the screen waits for a key
	case $rc in
	6)
		conf_settle
		term_close "$t restored" "$GR"
		;;
	7) term_close "not restored" "$RE" ;;
	9) term_close "unchanged" ;;
	*) sup_result "$rc" "$t restored and applied" ;;
	esac
}

sup_delete() { # AI : its section goes, the file too when nothing is left in it
	local n=${A_NAME[$AI]} f=${A_CONF[$AI]} typed="" l left=0 rc k="" new
	case $n in *:*)
		toast "${n#*:} is a member of the group ${n%%:*}: edit the file (e)" "$YE"
		return
		;;
	esac
	[[ -n $f ]] || {
		toast "supervisord runs it, but it is in no config file any more: r, then update" "$YE"
		return
	}
	[[ $n != all ]] || {
		toast "supervisorctl update takes \"all\" for every group: rename the program first (e)" "$YE"
		return
	}
	conf_ours "$AM" "$f" || return
	for ((l = 0; l < ${#C_PATH[@]}; l++)); do [[ ${C_PATH[$l]} == "$f" ]] && k=$l; done
	term_open "Delete $n"
	if [[ -z $k || $(conf_sum "$f") != "${C_SUM[$k]}" ]]; then
		term_close "$f changed since it was listed: look at it again" "$YE"
		return
	fi
	bg_dir && wf_get "$f" && TMPDIR=$BG_DIR wf_new < <(printf '%s' "$WF_OLD" | sup_cut "$n") || {
		term_close "nothing changed" "$RE"
		return
	}
	new=$TMPF
	if [[ $(printf '%s' "$WF_OLD" | sup_cut "$n" n) != 1 ]]; then
		rm -f -- "$new"
		cli_done 1
		term_close "no section [program:$n] of its own in $f: edit the file (e)" "$RE"
		return
	fi
	while IFS= read -r l; do [[ $l == \[* ]] && left=1; done <"$new"
	printf '  supervisord stops it, and its section leaves %s (a backup is kept).\n' "$f"
	((left)) || printf '  Nothing else is in that file, so the file goes too.\n'
	conf_diff "$f" "$new" include
	[[ ${A_FLAG[$AI]} == *" own "* ]] && printf '  %sThis toolbox runs inside it: your session ends.%s\n\n' "$YE" "$R"
	ask_name typed "  Type $n to delete it: " "$n"
	if [[ $typed != "$n" ]]; then
		rc=9
	elif { sup_pre "$AM" || true; } && sup_own "$AM" "$f" "$new" && conf_change "$new" "$f" "$AM"; then
		rm -f -- "$new"
		sup_apply "$AM" "$f" "$n" # the typed name was the yes
		rc=$?
		if [[ -z $GATE ]] && ((rc == 0 || rc == 4)); then
			# Its config only goes when supervisord has let go of it.
			while IFS='|' read -r l _; do [[ ${l%%:*} == "$n" ]] && rc=2; done < <(sup_states "$AM")
		fi
		((rc == 0 && ! left)) && [[ $f != "${M_HOME[$AM]}" ]] && wf_rm "$f"
	else rc=8; fi
	rm -f -- "$new"
	case $rc in
	8) term_close "not written" "$RE" ;;
	9) term_close "unchanged" ;;
	2)
		cli_done 1
		conf_settle
		term_close "its section is gone from $f, but supervisord still has $n: supervisorctl update" "$YE"
		;;
	*) sup_result "$rc" "$n deleted" ;;
	esac
}

sup_cut() { # name [n] ; stdin: a config : the config without that program, from its header to the next one ; n: how many sections that takes
	N=$1 LC_ALL=C awk -v count="${2:+1}" '
		/^\[/ {
			l = $0; sub(/\].*/, "", l); l = substr(l, 2); cut = 0
			if (l ~ /^[ \t]*program:/) { sub(/^[^:]*:/, "", l); gsub(/^[ \t]+|[ \t]+$/, "", l); cut = (l == ENVIRON["N"]); n += cut }
		}
		!cut && !count
		END { if (count) print n + 0 }'
}

# --- A new app --------------------------------------------------------------------
no_ctl() { [[ $1 != *[[:cntrl:]]* ]]; }

f_new() {
	local n
	if [[ $by == pm2* && $what == ecosystem* ]]; then
		[[ $script == /* && -f $script ]] && no_ctl "$script" || {
			form_bad script "a file with its full path"
			return 1
		}
		case $script in *.config.js | *.config.cjs | *.config.mjs | *.json | *.yml | *.yaml) return 0 ;; esac
		form_bad script "pm2 knows them as NAME.config.js, .json or .yml"
		return 1
	fi
	if ! [[ $name =~ ^[A-Za-z][A-Za-z0-9_.-]{0,63}$ ]] || [[ $name == all || $name =~ \.(json5?|ya?ml|config\.[cm]?[jt]s)$ ]]; then
		form_bad name "a letter, then letters, digits, _ . -"
		return 1
	fi
	for n in "${A_NAME[@]+"${A_NAME[@]}"}"; do
		[[ $n == "$name" || $n == "$name":* ]] || continue
		form_bad name "there is one with this name already"
		return 1
	done
	[[ -z $dir || ($dir == /* && -d $dir) ]] && no_ctl "$dir" || {
		form_bad dir "a folder that exists, with its full path"
		return 1
	}
	if [[ $by == pm2* ]]; then
		[[ $script == /* && -f $script ]] && no_ctl "$script" || {
			form_bad script "a file with its full path"
			return 1
		}
		# pm2 looks for these anywhere in the path, and then runs the file as a list of apps.
		case $script in *.json* | *.yml* | *.yaml* | *.config.js* | *.config.cjs* | *.config.mjs* | *.config.ts*)
			form_bad script "pm2 takes this for an ecosystem file: choose that above"
			return 1
			;;
		esac
		[[ $script != *[[:space:]]* ]] || {
			form_bad script "pm2 hands a path with a blank to a shell: rename it"
			return 1
		}
		no_ctl "$args" || {
			form_bad args "no control characters"
			return 1
		}
		[[ $count =~ ^[1-9][0-9]?$ ]] && ((count <= 64)) || {
			form_bad count "1 to 64"
			return 1
		}
		[[ -z $mem || $mem =~ ^[1-9][0-9]{0,5}[KMG]$ ]] || {
			form_bad mem "like 300M or 1G"
			return 1
		}
		return 0
	fi
	n=${command%%[[:space:]]*}
	if [[ -z $n ]] || ! no_ctl "$command"; then
		form_bad command "the program and its arguments, on one line"
		return 1
	elif [[ $command =~ [[:space:]]\; ]]; then
		form_bad command "a blank and ; starts a comment for supervisor"
		return 1
	elif [[ $n == /* && ! -x $n ]] || { [[ $n != /* ]] && ! command -v "$n" >/dev/null 2>&1; }; then
		form_bad command "$n was not found, or cannot be run"
		return 1
	fi
	if [[ -n $user ]] && { ! ap_user_ok "$user" || ! id "$user" >/dev/null 2>&1; }; then
		form_bad user "no such user"
		return 1
	fi
	[[ $count =~ ^[1-9][0-9]?$ ]] && ((count <= 64)) && return 0
	form_bad count "1 to 64"
	return 1
}

f_new_live() {
	local p=0 e=0
	[[ $by == pm2* ]] && p=1
	[[ $what == ecosystem* ]] && e=1
	form_off what "$((!p))"
	form_off script "$((!p))"
	form_off args "$((!p || e))"
	form_off mem "$((!p || e))"
	form_off name "$((p && e))"
	form_off dir "$((p && e))"
	form_off count "$((p && e))"
	form_off command "$p"
	form_off user "$p"
	form_off boot "$p"
	FORM_NOTES=()
	if ((p && e)); then
		form_note "The file is a program: pm2 runs it, and starts or reloads every app it names."
	elif ((p)); then
		form_note "It gets the environment of this shell, as with pm2 start. More than one process runs in cluster mode (node only)."
	else form_note "A new file in the folder supervisord includes. Set secrets with environment= in the file later (e)."; fi
}

do_new() { # i
	local by="" what="" name="" script="" dir="" args="" count="" mem="" command="" user="" boot="" i list="" m=""
	local -a w=()
	((SHEET == 0)) || {
		not_here i "it adds an app"
		return
	}
	action_busy && return
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ -n ${M_BIN[$i]} && ${M_ST[$i]} != denied ]] || continue
		case ${M_KIND[$i]}:${M_ST[$i]} in
		pm2:*) [[ ${M_USER[$i]} == "$ME" ]] && list+="${list:+|}pm2 of $ME (${M_HOME[$i]})" ;;
		sup:up) [[ ${M_USER[$i]} == "$ME" || ${M_USER[$i]} == root ]] && list+="${list:+|}supervisor (${M_HOME[$i]})" ;;
		esac
	done
	[[ -n $list ]] || {
		toast "no pm2 or running supervisord that you may add to" "$YE"
		return
	}
	term_open "New app"
	form_new
	# The manager of the selected app is the likely one.
	if sel_gi; then
		m="(${M_HOME[${A_M[$GI]}]})"
		while IFS= read -r i; do [[ $i == *"$m" ]] && by=$i; done < <(printf '%s\n' "${list//|/$'\n'}")
		m=""
	fi
	form_add by "kept alive by" pick "$by" "" "$list"
	form_add what "from" pick "" "" "a script|ecosystem file"
	form_add script "file" text "" "full path: /srv/app/server.js"
	form_add command "command" text "" "/srv/app/venv/bin/gunicorn -w 2 wsgi:app"
	form_add name "name" text "" "letters, digits, _ . -"
	form_add dir "folder" text "" "where it runs; empty: the file's, or supervisord's own"
	form_add args "arguments" text "" "split at blanks; no secrets, everybody sees them in ps"
	form_add user "user" text "$([[ $ME == root ]] || printf '%s' "$ME")" "empty: the user of supervisord"
	form_add count "processes" text 1 "1 to 64"
	form_add mem "memory limit" text "" "empty, or 300M: pm2 restarts it above that"
	form_add boot "starts with supervisord" yn y
	form_run Create f_new f_new_live || {
		term_close "unchanged"
		return
	}
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do [[ $by == *"(${M_HOME[$i]})" ]] && m=$i; done
	[[ -n $m ]] || {
		term_close "unchanged"
		return
	}
	if [[ $by == supervisor* ]]; then
		sup_new "$m"
		return
	fi
	if [[ $what == ecosystem* ]]; then
		if ! ask_own "$m" "Let pm2 run ${script##*/}?"; then
			term_close "unchanged"
		elif P2_CWD=${script%/*} run_shown p2_do "$m" startOrReload "$script"; then
			offer_save "$m"
			term_close "${script##*/} run by pm2" "$GR"
		else term_close "pm2 failed on ${script##*/}" "$RE"; fi
		return
	fi
	w=(start "$script" --name "$name" --cwd "${dir:-${script%/*}}")
	((count > 1)) && w+=(-i "$count")
	[[ -n $mem ]] && w+=(--max-memory-restart "$mem")
	if [[ -n $args ]]; then
		w+=(--)
		while IFS= read -r i; do [[ -n $i ]] && w+=("$i"); done < <(printf '%s' "$args" | tr -s ' ' '\n' && printf '\n')
	fi
	if run_shown p2_do "$m" "${w[@]}" && new_up "$m" "$name"; then
		offer_save "$m"
		term_close "$name runs" "$GR"
	else term_close "$name does not stay up — L shows its logs" "$RE"; fi
}

new_up() { # manager name : like started_ok, for an app the lists do not know yet
	[[ -n $GATE ]] && return 0
	A_M+=("$1") A_NAME+=("$2")
	started_ok "$((${#A_NAME[@]} - 1))"
}

sup_new() { # manager ; do_new's locals hold the answers
	local m=$1 d="" i f="" v new
	# The folder of an included file that ends in .conf, else what [include] says.
	d=$({
		printf '\001%s\n' "${M_HOME[$m]}"
		conf_raw "${M_HOME[$m]}"
	} | LC_ALL=C awk -v host="${HOSTNAME:-}" "$SC_AWK" | sed -n 's/^J|//p')
	while IFS= read -r i; do
		[[ $i == /* ]] || i=${M_HOME[$m]%/*}/$i
		case ${i##*/} in '*.conf' | '*.ini' | '*') [[ -d ${i%/*} ]] && f=${i%/*}/$name.${i##*.} && break ;; esac
	done < <(printf '%s\n' "$d")
	f=${f%.\*}
	[[ -n $f ]] || {
		term_close "its config includes no folder (files = …/*.conf): add the section with e" "$YE"
		return
	}
	if wf_there "$f"; then
		term_close "$f exists already" "$RE"
		return
	fi
	conf_ours "$m" "$f" || {
		term_close "$TOAST" "$YE"
		return
	}
	v=${command//%/%%}
	bg_dir && TMPDIR=$BG_DIR wf_new < <(
		printf '[program:%s]\ncommand=%s\n' "$name" "$v"
		[[ -n $dir ]] && printf 'directory=%s\n' "${dir//%/%%}"
		[[ -n $user ]] && printf 'user=%s\n' "$user"
		if ((count > 1)); then printf 'numprocs=%s\nprocess_name=%%(program_name)s_%%(process_num)02d\n' "$count"; fi
		if [[ $boot == y ]]; then printf 'autostart=true\n'; else printf 'autostart=false\n'; fi
		printf 'autorestart=true\n; the command and what it started end together\nstopasgroup=true\nkillasgroup=true\n'
	) || {
		term_close "nothing changed" "$RE"
		return
	}
	printf '  %s\n\n' "$f"
	new=$TMPF i=9
	conf_text "$new" include | sed 's/^/    /'
	printf '\n'
	if confirm_yes "  Write it$([[ $boot == y ]] && printf ' and start it')? [y/N] "; then
		sup_pre "$m" || true
		i=8
		if sup_own "$m" "$f" "$new" && conf_change "$new" "$f" "$m"; then
			sup_apply "$m" "$f" "$name"
			i=$?
		fi
	fi
	rm -f -- "$TMPF"
	case $i in
	8) term_close "not written" "$RE" ;;
	9) term_close "unchanged" ;;
	*) sup_result "$i" "$name added" ;;
	esac
}

# --- Startup ------------------------------------------------------------------------
do_save() { # manager index
	local n=0 i
	[[ ${M_ST[$1]} == up && -n ${M_BIN[$1]} ]] || {
		toast "${M_NOTE[$1]:-the pm2 daemon does not run: there is nothing to save}" "$YE"
		return
	}
	for ((i = 0; i < ${#A_M[@]}; i++)); do [[ ${A_M[$i]} == "$1" ]] && n=$((n + 1)); done
	term_open "Save the list of pm2"
	others_note "$1"
	for ((i = 0; i < ${#B_M[@]}; i++)); do [[ ${B_M[$i]} == "$1" && ${B_KIND[$i]} == saved ]] && printf '  %s: %s\n\n' "${B_ST[$i]}" "${B_TEXT[$i]}"; done
	if ((n == 0)); then
		if ! confirm_extra "  pm2 runs nothing now. Save an empty list over the old one? [y/N] "; then
			term_close "unchanged"
		elif run_shown p2_do "$1" save --force; then
			term_close "an empty list is saved" "$GR"
		else term_close "not saved" "$RE"; fi
	elif ! confirm_yes "  Save the list as it is now ($n)? [y/N] "; then
		term_close "unchanged"
	elif run_shown p2_do "$1" save; then
		term_close "the list is saved" "$GR"
	else term_close "not saved" "$RE"; fi
}

do_boot() { # A : on the selected row's manager
	local i m k=-1 on=0 name="" u h b sys
	local -a cmd=()
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) m=${A_M[$GI]} ;;
	3) m=${B_M[$GI]} ;;
	*)
		not_here A "it works on apps and startup"
		return
		;;
	esac
	for ((i = 0; i < ${#B_M[@]}; i++)); do [[ ${B_M[$i]} == "$m" && ${B_KIND[$i]} == hook ]] && k=$i; done
	((k >= 0)) || {
		toast "no manager starts this one" "$YE"
		return
	}
	case ${B_ST[$k]} in
	on) on=1 ;;
	off | none) ;;
	*)
		toast "${B_TEXT[$k]}" "$YE"
		return
		;;
	esac
	name=${B_ARG[$k]##*/} u=${M_USER[$m]} h=${M_HOME[$m]}
	case ${B_ST[$k]}:$INITSYS:${M_KIND[$m]} in
	on:systemd:*) cmd=(as_root systemctl disable "$name") ;;
	off:systemd:*) cmd=(as_root systemctl enable "$name") ;;
	on:openrc:*) cmd=(as_root rc-update del "$name") ;;
	off:openrc:*) cmd=(as_root rc-update add "$name" default) ;;
	none:*:pm2)
		p2_home_of "$h"
		if [[ $h != "$P2U/.pm2" ]]; then
			toast "PM2_HOME is not ~/.pm2: run pm2 startup yourself, it would write the wrong folder" "$YE"
			return
		fi
		case $INITSYS in systemd | openrc) sys=$INITSYS ;; sysv) sys=systemv ;; *) sys=launchd ;; esac
		b=${M_BIN[$m]}
		[[ -n $b ]] && ap_user_ok "$u" || {
			toast "the pm2 program was not found (PM2_BIN)" "$RE"
			return
		}
		# Both end up in a script root runs at boot, unquoted.
		if ! [[ $h =~ ^[A-Za-z0-9_./@+-]+$ && $b =~ ^[A-Za-z0-9_./@+-]+$ ]]; then
			toast "a path here has characters the boot script would run: use pm2 startup yourself" "$YE"
			return
		fi
		if [[ $sys == openrc ]]; then
			if ! p2_is_home "$u" "$h"; then
				toast "the OpenRC script of pm2 always uses ~$u/.pm2, not $h" "$YE"
				return
			elif rc_pm2_user && [[ $RCU != "$u" ]]; then
				toast "OpenRC has one pm2 script, and it starts the apps of ${RCU:-somebody else}: this would replace it" "$YE"
				return
			fi
		fi
		if [[ $u != "$ME" && $b == "$P2U"/* ]]; then
			toast "this pm2 is in the home of $u: let $u run \"pm2 startup\", it prints the command for root" "$YE"
			return
		fi
		# pm2's own way: it writes the unit for this user, enables it, starts no daemon.
		cmd=(as_root env "PATH=$PATH:${b%/*}" "$b" startup "$sys" -u "$u" --hp "$P2U")
		;;
	*)
		if [[ ${M_KIND[$m]} == sup ]]; then
			toast "enable its service with the services tool (O)" "$YE"
		else toast "switch it off with: pm2 unstartup (that also ends pm2 here)" "$YE"; fi
		return
		;;
	esac
	kind_name "$m"
	sys=on
	((on)) && sys=off
	term_open "$KN at boot"
	if ((on)); then
		printf '  Nothing stops now. After the next restart of the machine these apps stay down.\n\n'
	else printf '  After a restart of the machine %s starts by itself%s.\n\n' "$KN" "$([[ ${M_KIND[$m]} == pm2 ]] && printf ', with the apps in its saved list')"; fi
	if ! confirm_yes "  Switch it $sys? [y/N] "; then
		term_close "unchanged"
	elif run_shown "${cmd[@]}"; then
		((on)) || offer_save "$m"
		term_close "$KN at boot: $sys" "$GR"
	else term_close "it did not change" "$RE"; fi
}

do_sudo() { # S : rescan through sudo
	action_busy && return
	if ap_on_win; then
		toast "not on Windows: only your own pm2 is seen here" "$DI"
		return
	fi
	if ((MYUID == 0)); then
		toast "already root" "$DI"
		return
	fi
	if ((SUDO_SCAN)); then
		SUDO_SCAN=0
		start_scan "back to your own view"
		return
	fi
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	term_open "Ask as root"
	printf '  %sEach manager is asked as the user it belongs to, through sudo -n.%s\n\n' "$DI" "$R"
	if run_read sudo -v; then
		SUDO_SCAN=1
		term_close "asking as root — S again goes back" "$GR"
	else term_close "sudo failed — still your own view" "$RE"; fi
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		if ((SHEET == 0 && ${#M_KIND[@]})) && [[ -z $QUERY ]]; then do_new; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0)
		if [[ ${A_ST[$GI]} == saved ]]; then
			do_toggle
		elif [[ ${M_KIND[${A_M[$GI]}]} == srv ]]; then
			do_view
		else do_logs; fi
		;;
	1) do_logs ;;
	2) do_edit ;;
	3)
		case ${B_KIND[$GI]} in
		saved) do_save "${B_M[$GI]}" ;;
		hook) do_boot ;;
		*) do_view ;;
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
	KEY:R) do_restart ;;
	KEY:i) do_new ;;
	KEY:d) do_delete ;;
	KEY:x) do_scale ;;
	KEY:c) if ((SHEET <= 1)); then do_flush; else not_here c "it empties logs"; fi ;;
	KEY:L) do_logs ;;
	KEY:v) do_view ;;
	KEY:e) do_edit ;;
	KEY:T) do_check ;;
	KEY:U) do_restore ;;
	KEY:A) do_boot ;;
	KEY:S) do_sudo ;;
	KEY:O) sheet_jump "opens ports for an app that listens, logs for a log, services for a boot hook" ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
app_named() { # name : "web", "pm2:web", "pm2@bob:web", "supervisor:web" -> GI, HITS
	local n=$1 k="" u="" i
	case $n in
	pm2:* | supervisor:*) k=${n%%:*} n=${n#*:} ;;
	pm2@*:* | supervisor@*:*) k=${n%%@*} u=${n#*@} u=${u%%:*} n=${n#*:} ;;
	esac
	HITS=0
	for ((i = 0; i < ${#A_NAME[@]}; i++)); do
		[[ ${A_NAME[$i]} == "$n" ]] || continue
		kind_name "${A_M[$i]}"
		[[ $KN != server && (-z $k || $k == "$KN") && (-z $u || $u == "${M_USER[${A_M[$i]}]}") ]] || continue
		GI=$i HITS=$((HITS + 1))
	done
	return 0
}

cli_verb() { # verb app [number] : (act_cli, lib/tui.sh)
	local v=$1 n=${2:-} i
	scan_apply <<EOF
$(scan_job)
EOF
	SHEET=0
	build_list
	if [[ $v == save ]]; then
		for ((i = 0; i < ${#M_KIND[@]}; i++)); do
			[[ ${M_KIND[$i]} == pm2 && ${M_USER[$i]} == "${n:-$ME}" ]] || continue
			do_save "$i"
			return
		done
		cli_bad "no pm2 of ${n:-$ME} here"
		return
	fi
	app_named "$n"
	if ((HITS == 0)); then
		cli_bad "no app named \"$n\" that pm2 or supervisor keeps (see --list)"
		return
	elif ((HITS > 1)); then
		cli_bad "$HITS apps are named $n: say pm2:$n, supervisor:$n or pm2@USER:$n"
		return
	fi
	i=$GI
	cli_sel "$i" || {
		cli_bad "no app named \"$n\""
		return
	}
	case $v in
	start)
		if ((A_UP[i] > 0 && A_UP[i] == A_N[i])); then cli_same "$n already runs"; elif sel_app t; then do_start; else cli_done 1; fi
		;;
	stop)
		if ((A_UP[i] == 0)); then cli_same "$n does not run"; elif sel_app t; then do_stop; else cli_done 1; fi
		;;
	restart) do_restart restart ;;
	reload)
		if [[ ${A_MODE[$i]} != cluster ]]; then
			cli_bad "$n does not run in cluster mode: only restart works"
		else do_restart reload; fi
		;;
	scale) do_scale "${3:-}" ;;
	delete) do_delete ;;
	flush) do_flush ;;
	esac
	((CLI_RAN || CLI_REF)) || {
		cli_done 1 # a guard said no: its text is the toast
		TOASTC=${RE:-}
	}
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i m n t lv
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'apps: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin apps "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	if ((${#M_KIND[@]} == 0)); then
		ck_add unknown - "neither pm2 nor supervisord was found"
		ck_end
		return
	fi
	for ((m = 0; m < ${#M_KIND[@]}; m++)); do
		kind_name "$m"
		n=0
		for ((i = 0; i < ${#A_M[@]}; i++)); do [[ ${A_M[$i]} == "$m" ]] && n=$((n + 1)); done
		case ${M_KIND[$m]}:${M_ST[$m]} in
		srv:*) ;;
		*:up) ck_add ok "$KN" "$KN of ${M_USER[$m]} runs, apps: $n" ;;
		pm2:down) if ((n)); then ck_add crit pm2 "the pm2 daemon of ${M_USER[$m]} does not run: saved apps are down: $n"; else ck_add na pm2 "no pm2 daemon runs"; fi ;;
		sup:down) if ((n)); then ck_add crit supervisor "supervisord does not run: programs are down: $n"; else ck_add na supervisor "supervisord does not run"; fi ;;
		*) ck_add unknown "$KN" "$KN of ${M_USER[$m]}: ${M_NOTE[$m]}" ;;
		esac
	done
	for ((i = 0; i < ${#A_M[@]}; i++)); do
		n=${A_NAME[$i]} t=${A_ST[$i]}${A_WHY[$i]:+, ${A_WHY[$i]}} lv=warn
		case ${A_ST[$i]} in
		online) lv=ok ;;
		errored | fatal | backoff) lv=crit ;;
		looping) t="restarts again and again (${A_RST[$i]} times)" ;;
		waiting) t="pm2 waits before the next try" ;;
		starting | stopping) lv=ok ;;
		saved | offline | unknown) continue ;; # its manager says it
		stopped)
			# Asked for by name, "stopped" is no answer; autostart=false is a choice.
			lv=warn
			((${#CK_ONLY[@]})) && lv=crit
			[[ ${A_AUTO[$i]} == 0 && $lv == warn ]] && lv=ok
			;;
		esac
		ck_add "$lv" "$n" "$t"
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i m
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'apps: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open apps
	js_val note "$NOTE"
	js_table managers
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ ${M_KIND[$i]} == srv ]] && continue
		kind_name "$i"
		js_row kind "$KN" user "${M_USER[$i]}" state "${M_ST[$i]}" pid# "${M_PID[$i]}" version "${M_VER[$i]}" home "${M_HOME[$i]}" note "${M_NOTE[$i]}"
	done
	js_table apps
	for i in ${A_ORD[@]+"${A_ORD[@]}"}; do
		m=${A_M[$i]}
		kind_name "$m"
		js_row name "${A_NAME[$i]}" manager "$KN" manager_user "${M_USER[$m]}" state "${A_ST[$i]}" detail "${A_WHY[$i]}" \
			up# "${A_UP[$i]}" processes# "${A_N[$i]}" restarts# "${A_RST[$i]}" uptime_s# "${A_SECS[$i]}" cpu_percent# "${A_CPU[$i]}" memory_kb# "${A_MEM[$i]}" \
			mode "${A_MODE[$i]#-}" user "${A_USER[$i]}" listens "${A_PORT[$i]}" command "${A_CMD[$i]}" folder "${A_CWD[$i]}" config "${A_CONF[$i]}" server "${A_SRV[$i]}"
	done
	js_table logs
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		js_row app "$([[ -n ${G_APP[$i]} ]] && printf '%s' "${A_NAME[${G_APP[$i]}]}")" kind "${G_KIND[$i]}" size_kb# "${G_KB[$i]#-1}" file "${G_PATH[$i]}"
	done
	js_table config
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do js_row kind "${C_KIND[$i]}" file "${C_PATH[$i]}" apps "${C_APPS[$i]}"; done
	js_table startup
	for ((i = 0; i < ${#B_NAME[@]}; i++)); do js_row name "${B_NAME[$i]}" kind "${B_KIND[$i]}" state "${B_ST[$i]}" detail "${B_TEXT[$i]}"; done
	js_close
}

print_plain() {
	local i n kb
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  APP MANAGER %s\n' "$TOOLBOX_VERSION"
	for ((i = 0; i < ${#M_KIND[@]}; i++)); do
		[[ ${M_KIND[$i]} == srv ]] && continue
		kind_name "$i"
		printf '  %s%s of %s · %s · %s%s\n' "$KN" "${M_VER[$i]:+ ${M_VER[$i]}}" "${M_USER[$i]}" "${M_ST[$i]/denied/not read}" "${M_HOME[$i]:-?}" "${M_NOTE[$i]:+ · ${M_NOTE[$i]}}"
	done
	if ((${#M_KIND[@]} == 0)); then printf '  pm2 and supervisord: not installed (npm install -g pm2, or your package manager: supervisor)\n'; fi
	[[ -n $NOTE ]] && printf '  %s\n' "$NOTE"
	printf '\n  APPS (%s)\n' "${#A_NAME[@]}"
	printf '  %-26s %-11s %-11s %-7s %-8s %-8s %-5s %-10s %s\n' NAME MANAGER STATE UP UPTIME MEM RST USER PORTS
	for i in ${A_ORD[@]+"${A_ORD[@]}"}; do
		n=${A_NAME[$i]}
		((${#n} > 26)) && n="${n:0:25}~"
		kind_name "${A_M[$i]}"
		dur "${A_SECS[$i]}"
		KBH=-
		[[ -n ${A_MEM[$i]} ]] && kb_size "${A_MEM[$i]}"
		printf '  %-26s %-11s %-11s %-7s %-8s %-8s %-5s %-10s %s\n' "$n" "$KN" "${A_ST[$i]}" "${A_UP[$i]}/${A_N[$i]}" "${DUR:--}" "$KBH" "${A_RST[$i]:--}" "${A_USER[$i]:--}" "${A_PORT[$i]:--}"
	done
	printf '\n  LOGS (%s)\n  %-7s %-9s %s\n' "${#G_PATH[@]}" KIND SIZE_KB FILE
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		kb=${G_KB[$i]}
		[[ $kb == -1 ]] && kb=missing
		printf '  %-7s %-9s %s\n' "${G_KIND[$i]}" "$kb" "${G_PATH[$i]}"
	done
	printf '\n  CONFIG (%s)\n  %-10s %s\n' "${#C_PATH[@]}" KIND FILE
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do printf '  %-10s %s\n' "${C_KIND[$i]}" "${C_PATH[$i]}"; done
	printf '\n  STARTUP\n'
	for ((i = 0; i < ${#B_NAME[@]}; i++)); do printf '  %-26s %-12s %s\n' "${B_NAME[$i]}" "${B_ST[$i]}" "${B_TEXT[$i]}"; done
	printf '\n  Run ./cli.sh apps in a terminal for the interactive UI.\n\n'
	return 0
}

kb_size() { # KB -> KBH, also in a lone folder without lib/tui.sh
	if [[ -n ${_TUI_LIB_LOADED:-} ]]; then kb_human "$1"; else KBH="$(($1 / 1024))M"; fi
}

usage() { # the header comment of this file
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 3)) && continue
		[[ $l == "# ===="* ]] && break
		l=${l#\#}
		printf '%s\n' "${l#  }"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'apps: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'apps: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'apps: ./run.sh --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="APP MANAGER"
	TUI_DWG="APP-030"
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
			act_cli apps "$@"
			exit $?
		fi
		printf 'apps: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
