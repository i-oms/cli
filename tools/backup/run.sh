#!/usr/bin/env bash
# ============================================================================
#  BACKUP MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Backup jobs for folders and databases: run, schedule, verify, restore.
#  Sheets 01 jobs   02 snapshots (of the selected job)   03 log
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet     1–3  a sheet
#         Enter  run now · list a snapshot's contents · read a log entry
#         i new job  e edit  E edit jobs.conf  C duplicate  d delete
#         t schedule on/off  R run in the open  V verify  U restore
#         c apply retention  T confirm imported hooks  v view  L log  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list [--json] jobs and snapshots; --check: problems only
#         --run ID [-v]        run one job now (what the scheduler calls)
#         --verify ID [FILE]   check a job's newest (or FILE) snapshot
#         --trust              let hooks run that came with toolbox import
#         --jobs FILE  --state DIR   another jobs file / state folder
#                              (also env BACKUP_JOBS, BACKUP_STATE)
#  Needs  tar + gzip; rsync for snapshot mode; pg_dump, mysqldump, sqlite3,
#         redis-cli or docker for database jobs. jobs.conf / settings.conf here
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Backup Manager needs bash."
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
SELF_ABS="${SCRIPT_DIR}/${SELF##*/}"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime, resolved from this script (never $PWD). --list, --run
# and --verify work without it (a lone copy of this folder, the scheduler).
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# Scheduler helpers (crontab line / Task Scheduler task), dependency-free.
SC_LIB="${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/sched.sh
[[ -r $SC_LIB ]] && . "$SC_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- Where things live ----------------------------------------------------------
BK_JOBS=${BACKUP_JOBS:-$SCRIPT_DIR/jobs.conf}
BK_STATE=${BACKUP_STATE:-$SCRIPT_DIR/state}
BK_TAG=cli-toolbox-backup # scheduler tag prefix: cli-toolbox-backup-<id>
BK_MINFREE_MB=${BACKUP_MIN_FREE_MB:-10}
BK_LOG_ROWS=300
BK_VERB=0
# Left by `toolbox import` (lib/export.sh) beside the jobs.conf it writes, wherever
# --state points: until --trust or T only the hooks listed in it may run.
BK_UNC=$SCRIPT_DIR/state/hooks.unconfirmed

# --- State ------------------------------------------------------------------
SHEETS=3 # 0 jobs  1 snapshots  2 log
SHEET=0
SEL_MEM=(0 0 0)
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
TUI_NAME="Backup Manager"
SUBTITLE="folders and databases: run, schedule, verify, restore"
SHEET_FULL=(JOBS SNAPSHOTS LOG)
SHEET_ABBR=(JOBS SNAP LOG)
SHEET_COUNTED=(1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="run now"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0)
SJ=0        # the job whose snapshots sheet 02 shows
LAST_SCAN=0 # $SECONDS of the last finished scan (auto-refresh while running)

# What the scan found (scan_apply)
NOW_HUMAN=""
SCHED_BE="" # crontab | schtasks | none
JOBS_ERR="" # the jobs file could not be read
J_LINE=() J_RAW=() J_ID=() J_TYPE=() J_SRC=() J_DEST=() J_SCHED=() J_KEEP=() J_EXCL=() J_OPT=() J_BAD=()
J_FREE=() J_RC=() J_WHEN=() J_AGO=() J_DUR=() J_LKB=() J_LARCH=() J_LMSG=() J_PID=()
J_WORDS=() J_NEXT=() J_INST=() J_ISCHED=() J_NSNAP=() J_TOT=()
J_STRIP=() J_HIST=() # per job: run results oldest first (g y r d), snapshot sizes in KB
BK_HV=""             # the size history det_spark_row reads
P_JOB=() P_PATH=() P_KB=() P_FILES=() P_VER=() P_VMSG=()
G_WHEN=() G_ID=() G_ST=() G_MSG=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# ============================================================================
#  Library-free part: jobs file, schedule evaluator, runner, verify, scan.
#  Nothing here may call a lib/tui.sh function (--run runs from cron).
# ============================================================================
bk_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

bk_dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }

bk_path_fix() { # the scheduler starts us with a bare PATH: add the usual dirs
	local d
	for d in /usr/local/bin /opt/homebrew/bin /usr/bin /bin /mingw64/bin; do
		[[ -d $d ]] || continue
		case ":$PATH:" in *":$d:"*) ;; *) PATH="$PATH:$d" ;; esac
	done
	export PATH
}

bk_kbh() { # KB -> BKH ("1.4M"), "-" when empty
	local kb=${1:-}
	if [[ -z $kb || ! $kb =~ ^[0-9]+$ ]]; then
		BKH="-"
	elif ((kb < 1024)); then
		BKH="${kb}K"
	elif ((kb < 1048576)); then
		BKH="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		BKH="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
}

bk_abs() { # path -> BA, absolute, ~ expanded, Windows C:\ forms converted
	local p=$1
	p=${p#[\"\']}
	p=${p%[\"\']}
	[[ $p == "~" ]] && p=$HOME
	[[ $p == "~/"* ]] && p="$HOME/${p#\~/}"
	if bk_win && [[ $p == *\\* || $p == [A-Za-z]:* ]] && command -v cygpath >/dev/null 2>&1; then
		p=$(cygpath -u "$p")
	fi
	[[ -n $p && $p != /* ]] && p="$PWD/$p"
	while [[ $p == */ && $p != / ]]; do p=${p%/}; done
	BA=$p
}

bk_real() { # path -> BRL, its physical path: links and .. resolved (a part that does not exist yet stays as written)
	local p=$1 tail="" d
	BRL=$p
	[[ $p == /* ]] || return 0
	while [[ ! -d $p && -n ${p%/*} ]]; do
		tail="/${p##*/}$tail"
		p=${p%/*}
	done
	if [[ ! -d $p ]]; then
		tail="/${p##*/}$tail"
		p=/
	fi
	d=$(cd -P -- "$p" 2>/dev/null && pwd -P) || return 0
	[[ $d == / ]] && d=""
	BRL="$d$tail"
	[[ -n $BRL ]] || BRL=/
}

bk_inside() { # a b : 0 when a is b or lies inside b
	# Compared on resolved paths, so a symlink or a/../a spelling cannot hide
	# it; Windows and macOS ignore case in names, so the comparison does too.
	local a b nc=0 rc=1
	bk_real "$1"
	a=$BRL
	bk_real "$2"
	b=$BRL
	case ${OSTYPE:-} in
	msys* | cygwin* | win32* | darwin*)
		shopt -q nocasematch || nc=1
		shopt -s nocasematch
		;;
	esac
	[[ $a == "$b" || $a == "${b%/}"/* ]] && rc=0
	((nc)) && shopt -u nocasematch
	return $rc
}

bk_unwin() { # path -> BU ; C:\x or C:/x as /c/x on Windows (lib/sched.sh sc_unwin)
	BU=$1
	declare -F sc_unwin >/dev/null || return 0 # a lone copy: paths as written
	sc_unwin "$1"
	BU=$SC_UW
}

bk_ok_id() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && ${#1} -le 40 ]]; }

bk_opt() { # options key -> BO (value, "" when unset)
	local o rest=";$1;"
	BO=""
	[[ $rest == *";$2="* ]] || return 1
	o=${rest#*";$2="}
	BO=${o%%;*}
	return 0
}

# --- jobs.conf ------------------------------------------------------------------
# id | type | source | destination | schedule | keep | excludes | options
# (schema in the header the tool writes, and in AGENTS.md §5p)
bk_parse_line() { # raw -> BJ_* ; 1 + BJ_BAD when not a valid job
	local raw=$1 n
	local -a f=()
	BJ_BAD=""
	raw=${raw%$'\r'}
	IFS='|' read -r -a f <<<"$raw|"
	n=${#f[@]}
	local i
	for ((i = 0; i < n; i++)); do
		f[i]=${f[i]#"${f[i]%%[![:space:]]*}"}
		f[i]=${f[i]%"${f[i]##*[![:space:]]}"}
	done
	BJ_ID=${f[0]:-} BJ_TYPE=${f[1]:-} BJ_SRC=${f[2]:-} BJ_DEST=${f[3]:-}
	BJ_SCHED=${f[4]:-manual} BJ_KEEP=${f[5]:-7} BJ_EXCL=${f[6]:-} BJ_OPT=${f[7]:-}
	bk_unwin "$BJ_DEST"
	BJ_DEST=$BU
	if [[ $BJ_TYPE == folder || $BJ_TYPE == sqlite ]]; then
		bk_unwin "$BJ_SRC"
		BJ_SRC=$BU
	fi
	[[ -z $BJ_SCHED ]] && BJ_SCHED=manual
	[[ -z $BJ_KEEP ]] && BJ_KEEP=7
	if ((n < 5)); then
		BJ_BAD="needs at least 5 fields (id|type|source|dest|schedule)"
	elif ! bk_ok_id "$BJ_ID"; then
		BJ_BAD="bad id \"$BJ_ID\" (letters, digits, . _ -)"
	elif [[ $BJ_TYPE != folder && $BJ_TYPE != postgres && $BJ_TYPE != mysql && $BJ_TYPE != sqlite && $BJ_TYPE != redis ]]; then
		BJ_BAD="unknown type \"$BJ_TYPE\""
	elif [[ -z $BJ_SRC ]]; then
		BJ_BAD="no source"
	elif [[ $BJ_DEST != /* ]]; then
		BJ_BAD="destination must be an absolute path"
	elif [[ ! $BJ_KEEP =~ ^[0-9]+$ ]]; then
		BJ_BAD="keep must be a number (0 = all)"
	elif ! bk_cparse "$BJ_SCHED"; then
		BJ_BAD="schedule: $BC_ERR"
	fi
	[[ -z $BJ_BAD ]]
}

bk_load() { # -> J_* arrays from the jobs file (bad lines kept with J_BAD)
	local raw no=0
	J_LINE=() J_RAW=() J_ID=() J_TYPE=() J_SRC=() J_DEST=() J_SCHED=() J_KEEP=() J_EXCL=() J_OPT=() J_BAD=()
	[[ -e $BK_JOBS ]] || return 0
	[[ -r $BK_JOBS ]] || return 1
	while IFS= read -r raw || [[ -n $raw ]]; do
		no=$((no + 1))
		case ${raw#"${raw%%[![:space:]]*}"} in "" | "#"* | $'\r') continue ;; esac
		bk_parse_line "$raw"
		J_LINE+=("$no")
		J_RAW+=("$raw")
		J_ID+=("$BJ_ID")
		J_TYPE+=("$BJ_TYPE")
		J_SRC+=("$BJ_SRC")
		J_DEST+=("$BJ_DEST")
		J_SCHED+=("$BJ_SCHED")
		J_KEEP+=("$BJ_KEEP")
		J_EXCL+=("$BJ_EXCL")
		J_OPT+=("$BJ_OPT")
		J_BAD+=("$BJ_BAD")
	done <"$BK_JOBS"
	# A duplicate id is an error on the later line (snapshots are named by id).
	local i k
	for ((i = 1; i < ${#J_ID[@]}; i++)); do
		[[ -n ${J_BAD[i]} ]] && continue
		for ((k = 0; k < i; k++)); do
			[[ ${J_ID[k]} == "${J_ID[i]}" ]] && J_BAD[i]="duplicate id (also on line ${J_LINE[k]})" && break
		done
	done
	return 0
}

bk_find() { # id -> BI (index) ; 1 when unknown
	local i
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		[[ ${J_ID[i]} == "$1" ]] && BI=$i && return 0
	done
	return 1
}

BK_HEADER='# Backup jobs for the CLI Toolbox backup tool (tools/backup/run.sh).
# One job per line, 8 fields separated by |  (spaces around | are ignored):
#   id | type | source | destination | schedule | keep | excludes | options
# id           letters, digits, . _ -   (snapshots are named <id>-YYYYmmdd-HHMMSS.*)
# type         folder | postgres | mysql | sqlite | redis
# source       folder: a path · sqlite: the database file
#              postgres/mysql: dbname, [user@]host[:port]/dbname, or docker:CONTAINER/dbname
#              redis: host[:port] or docker:CONTAINER
# destination  an absolute folder; snapshots and their .manifest files go there
# schedule     manual, 5 cron fields (m h dom mon dow) or @hourly/@daily/@weekly/@monthly
# keep         snapshots to keep (0 = all); older ones go after a successful run
# excludes     folder jobs: ;-separated patterns (node_modules;.cache;*.tmp)
# options      ;-separated key=value: mode=tar|rsync  level=1-9  min_free=MB
#              user=NAME (database user)  pre=/path/script  post=/path/script
# No passwords here: use ~/.pgpass, ~/.my.cnf, REDISCLI_AUTH, or the
# container'"'"'s own environment for docker: sources.'

bk_write_jobs() { # op line-no new-raw expected-raw : set | del | add -> rewrites the jobs file
	local op=$1 no=$2 new=$3 want=$4 raw n=0 tmp hit=0
	BW_ERR=""
	gate "write $BK_JOBS" || return 1
	tmp="${BK_JOBS}.tmp.$$"
	{
		if [[ ! -s $BK_JOBS ]]; then
			printf '%s\n' "$BK_HEADER"
		else
			while IFS= read -r raw || [[ -n $raw ]]; do
				n=$((n + 1))
				if ((n == no)) && [[ $op != add ]]; then
					[[ $raw == "$want" ]] || {
						hit=2
						printf '%s\n' "$raw"
						continue
					}
					hit=1
					[[ $op == set ]] && printf '%s\n' "$new"
					continue
				fi
				printf '%s\n' "$raw"
			done <"$BK_JOBS"
		fi
		if [[ $op == add ]]; then printf '%s\n' "$new"; fi
	} >"$tmp" || {
		rm -f -- "$tmp"
		return 1
	}
	if [[ $op != add ]] && ((hit != 1)); then
		rm -f -- "$tmp"
		BW_ERR="jobs.conf changed since it was read — press r and try again"
		return 2
	fi
	mv -f -- "$tmp" "$BK_JOBS"
}

bk_line_of() { # id type src dest sched keep excl opt -> BL
	BL="$1 | $2 | $3 | $4 | $5 | $6 | $7 | $8"
	BL=${BL%" | "}
	BL=${BL%" | "}
}

# --- Schedules: lib/sched.sh's cron evaluator (ce_*, shared with cron) ---------
# bk_cparse / bk_cnext keep this tool's names, messages and outputs (BC_EXPR,
# BC_NEXT, BC_NMIN). Without lib/sched.sh (a lone copy) a schedule is only
# checked for its shape and has no next run; --run does not need either.
bk_cparse() { # expr -> BC_EXPR (5 fields, keywords expanded) ; 1 + BC_ERR
	local e=$1
	local -a f=()
	BC_ERR="" BC_EXPR=""
	case $e in
	manual) BC_EXPR=manual && return 0 ;;
	@hourly) e="0 * * * *" ;;
	@daily | @midnight) e="0 0 * * *" ;;
	@weekly) e="0 0 * * 0" ;;
	@monthly) e="0 0 1 * *" ;;
	@yearly | @annually) e="0 0 1 1 *" ;;
	@reboot) BC_ERR="@reboot is not a backup schedule" && return 1 ;;
	@*) BC_ERR="unknown keyword $e" && return 1 ;;
	esac
	read -r -a f <<<"$e"
	((${#f[@]} == 5)) || {
		BC_ERR="needs 5 fields (m h dom mon dow), or manual / @daily"
		return 1
	}
	if declare -F ce_parse >/dev/null && ! ce_parse "${f[*]}"; then
		# This tool's wording: which field, as written.
		case $CE_ERR in
		*"dom field"* | *"dom value"*) BC_ERR="bad day of month \"${f[2]}\"" ;;
		*"dow field"* | *"dow value"*) BC_ERR="bad weekday \"${f[4]}\"" ;;
		*"mon field"* | *"mon value"*) BC_ERR="bad month \"${f[3]}\"" ;;
		*"hour field"* | *"hour value"*) BC_ERR="bad hour \"${f[1]}\"" ;;
		*) BC_ERR="bad minute \"${f[0]}\"" ;;
		esac
		return 1
	fi
	BC_EXPR="${f[*]}"
	return 0
}

bk_cnext() { # "Y M D h m" (now) -> BC_NEXT "YYYY-MM-DD HH:MM", BC_NMIN ; after bk_cparse ; 1 = none
	local y mo d h mi
	declare -F ce_next >/dev/null || return 1
	read -r y mo d h mi <<<"$1"
	ce_next "$((10#$y))" "$mo" "$d" "$h" "$mi" || return 1
	printf -v BC_NEXT '%04d-%02d-%02d %02d:%02d' "$CE_Y" "$CE_MO" "$CE_D" "$CE_H" "$CE_MI"
	ce_days "$CE_Y" "$CE_MO" "$CE_D"
	BC_NMIN=$((CE_DAYS * 1440 + CE_H * 60 + CE_MI))
}

bk_dayname() { # 0-6 -> BDN
	local -a n=(Sun Mon Tue Wed Thu Fri Sat Sun)
	BDN=${n[$1]:-$1}
}

bk_cwords() { # expr -> BCW, the schedule in words
	local e=$1 m h dom mon dow t x
	BCW=$e
	case $e in
	manual) BCW="manual (no schedule)" && return ;;
	@hourly) BCW="every hour" && return ;;
	@daily | @midnight) BCW="daily at 00:00" && return ;;
	@weekly) BCW="weekly, Sun 00:00" && return ;;
	@monthly) BCW="monthly, day 1 at 00:00" && return ;;
	@yearly | @annually) BCW="yearly, 1 Jan 00:00" && return ;;
	esac
	read -r m h dom mon dow <<<"$e"
	if [[ $h == "*" && $dom == "*" && $mon == "*" && $dow == "*" ]]; then
		if [[ $m =~ ^\*/([0-9]+)$ ]]; then
			BCW="every ${BASH_REMATCH[1]} minutes"
		elif [[ $m =~ ^[0-9]+$ ]]; then
			printf -v BCW 'hourly at :%02d' "$((10#$m))"
		fi
		return
	fi
	[[ $m =~ ^[0-9]+$ && $h =~ ^[0-9]+$ && $mon == "*" ]] || return
	printf -v t '%02d:%02d' "$((10#$h))" "$((10#$m))"
	if [[ $dom == "*" && $dow == "*" ]]; then
		BCW="daily at $t"
	elif [[ $dom == "*" && ($dow == 1-5 || $dow == mon-fri || $dow == MON-FRI) ]]; then
		BCW="weekdays at $t"
	elif [[ $dom == "*" ]]; then
		local -a ds=()
		local out=""
		IFS=, read -r -a ds <<<"$dow"
		for x in "${ds[@]}"; do
			if [[ $x =~ ^[0-7]$ ]]; then
				bk_dayname "$x"
				out+="${out:+,}$BDN"
			else out+="${out:+,}$x"; fi
		done
		BCW="weekly, $out at $t"
	elif [[ $dow == "*" && $dom =~ ^[0-9]+$ ]]; then
		BCW="monthly, day $((10#$dom)) at $t"
	fi
}

bk_rel() { # minutes-from-now -> BREL ("in 3h 12m")
	local n=$1
	if ((n < 60)); then
		BREL="in ${n}m"
	elif ((n < 1440)); then
		BREL="in $((n / 60))h $((n % 60))m"
	else
		BREL="in $((n / 1440))d $((n % 1440 / 60))h"
	fi
}

bk_ago() { # seconds -> BAGO ("3h ago")
	local s=$1
	if ((s < 90)); then
		BAGO="just now"
	elif ((s < 3600)); then
		BAGO="$((s / 60))m ago"
	elif ((s < 172800)); then
		BAGO="$((s / 3600))h ago"
	else
		BAGO="$((s / 86400))d ago"
	fi
}

# --- Snapshots --------------------------------------------------------------------
bk_ext() { # type options -> BX (archive suffix; "" = an rsync snapshot folder)
	case $1 in
	folder)
		bk_opt "$2" mode
		if [[ $BO == rsync ]]; then BX=""; else BX=".tar.gz"; fi
		;;
	postgres) BX=".dump" ;;
	mysql) BX=".sql.gz" ;;
	sqlite) BX=".sqlite.gz" ;;
	redis) BX=".rdb.gz" ;;
	esac
}

bk_is_snap() { # basename id -> 0 when it is one of that job's snapshots
	local rest
	[[ $1 == "$2-"* ]] || return 1
	rest=${1#"$2-"}
	case $rest in *.manifest | *.part | *.part.*) return 1 ;; esac
	local re='^[0-9]{8}-[0-9]{6}(\.tar\.gz|\.dump|\.sql\.gz|\.sqlite\.gz|\.rdb\.gz)?$'
	[[ $rest =~ $re ]]
}

bk_snaps() { # id dest -> BS (array of snapshot paths, oldest first)
	local f b
	BS=()
	[[ -d $2 ]] || return 0
	for f in "$2/$1-"[0-9]*; do
		[[ -e $f ]] || continue
		b=${f##*/}
		bk_is_snap "$b" "$1" && BS+=("$f")
	done
	return 0
}

bk_snap_time() { # basename id -> BST "YYYY-MM-DD HH:MM:SS"
	local r=${1#"$2-"}
	BST="${r:0:4}-${r:4:2}-${r:6:2} ${r:9:2}:${r:11:2}:${r:13:2}"
}

# --- Database sources --------------------------------------------------------------
bk_dbsrc() { # source type -> BD_DOCKER BD_USER BD_HOST BD_PORT BD_DB
	local s=$1
	BD_DOCKER="" BD_USER="" BD_HOST="" BD_PORT="" BD_DB=""
	if [[ $s == docker:* ]]; then
		s=${s#docker:}
		BD_DOCKER=${s%%/*}
		[[ $s == */* ]] && BD_DB=${s#*/}
		return 0
	fi
	if [[ $2 == redis ]]; then
		[[ $s == local ]] && return 0
		BD_HOST=${s%%:*}
		[[ $s == *:* ]] && BD_PORT=${s#*:}
		return 0
	fi
	if [[ $s == */* ]]; then
		BD_DB=${s##*/}
		s=${s%/*}
		if [[ $s == *@* ]]; then
			BD_USER=${s%%@*}
			s=${s#*@}
		fi
		BD_HOST=${s%%:*}
		[[ $s == *:* ]] && BD_PORT=${s#*:}
	else
		BD_DB=$s
	fi
}

# --- The runner (--run) -----------------------------------------------------------
bk_say() {
	((BK_VERB)) && printf '  %s\n' "$*"
	return 0
}

bk_stamp() { # -> BK_TS (YYYYmmdd-HHMMSS), BK_HUMAN, BK_EPOCH (one fork)
	local out
	out=$(date '+%Y%m%d-%H%M%S|%Y-%m-%d %H:%M:%S|%s')
	BK_TS=${out%%|*}
	out=${out#*|}
	BK_HUMAN=${out%%|*}
	BK_EPOCH=${out#*|}
}

bk_log() { # id status message : one line in state/backup.log
	local msg=${3//|/!}
	msg=${msg//$'\n'/ }
	mkdir -p -- "$BK_STATE" 2>/dev/null
	printf '%s|%s|%s|%s\n' "${BK_HUMAN:-?}" "$1" "$2" "$msg" >>"$BK_STATE/backup.log"
}

bk_running() { # id -> 0 + BK_LOCKPID when a runner holds the job (legacy pid or active log)
	local d="$BK_STATE/locks/$1.lock" pid tok
	BK_LOCKPID=""
	[[ -r $d/pid ]] && read -r pid <"$d/pid" 2>/dev/null
	if [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
		BK_LOCKPID=$pid
		return 0
	fi
	[[ -r $d/active ]] || return 1
	while read -r pid tok; do
		[[ $pid =~ ^[0-9]+$ ]] || continue
		if kill -0 "$pid" 2>/dev/null; then
			BK_LOCKPID=$pid
			return 0
		fi
	done <"$d/active" 2>/dev/null
	return 1
}

bk_lock() { # id -> 0 locked by us ; 1 + BK_LOCKPID when another run holds it
	local d="$BK_STATE/locks/$1.lock" f="$BK_STATE/locks/$1.lock/active" pid tok t try
	mkdir -p -- "$d" 2>/dev/null
	bk_running "$1" && return 1
	t="$$.$RANDOM.$RANDOM"
	for try in 1 2 3 4 5 6 7 8; do
		# O_APPEND orders concurrent claims: the earliest live line owns the
		# job. Unlock clears the log; a cleared line is retried.
		printf '%s %s\n' "$$" "$t" >>"$f" 2>/dev/null || continue
		[[ -r $f ]] || continue
		while read -r pid tok; do
			[[ $pid =~ ^[0-9]+$ ]] || continue
			if [[ $pid == "$$" && $tok == "$t" ]]; then
				# Drop a dead legacy pid file so pid reuse cannot block later runs.
				[[ -e $d/pid ]] && rm -f -- "$d/pid" 2>/dev/null
				BK_LOCKED=$f
				return 0
			fi
			if kill -0 "$pid" 2>/dev/null; then
				BK_LOCKPID=$pid
				return 1
			fi
		done <"$f" 2>/dev/null
	done
	BK_LOCKPID=?
	return 1
}

bk_unlock() {
	[[ -n ${BK_LOCKED:-} ]] && : >"$BK_LOCKED" 2>/dev/null
	BK_LOCKED=""
}

bk_free() { # path -> BFREE (KB available on the nearest existing folder), "" when unknown
	local p=$1 line a b c d
	BFREE=""
	while [[ ! -d $p && $p == /?* ]]; do
		p=${p%/*}
		[[ -z $p ]] && p=/
	done
	while IFS= read -r line; do
		read -r a b c d _ <<<"$line"
		[[ $d =~ ^[0-9]+$ ]] && BFREE=$d
	done <<EOF
$(df -kP "$p" 2>/dev/null)
EOF
}

bk_cksum() { # file -> BCK ("crc size")
	local a b
	read -r a b _ <<<"$(cksum <"$1" 2>/dev/null)"
	BCK="$a $b"
}

bk_manifest() { # snapshot type mode source names-file -> writes snapshot.manifest
	local snap=$1 n=0 line
	{
		printf '# cli-toolbox backup manifest v1\n'
		printf 'id=%s\ntype=%s\nmode=%s\nsource=%s\ncreated=%s\n' "$BK_ID" "$2" "$3" "$4" "$BK_HUMAN"
		if [[ -f $snap ]]; then
			bk_cksum "$snap"
			printf 'cksum=%s\n' "$BCK"
		fi
		if [[ -n ${5:-} && -f $5 ]]; then
			while IFS= read -r line; do [[ -n $line ]] && n=$((n + 1)); done <"$5"
		fi
		printf 'files=%s\n--\n' "$n"
		[[ -n ${5:-} && -f $5 ]] && cat -- "$5"
	} >"$snap.manifest"
}

bk_last_kb() { # id -> BLKB (size of the last good snapshot, "" when none)
	local f="$BK_STATE/$1.last" l rc
	BLKB=""
	[[ -r $f ]] || return 0
	IFS= read -r l <"$f" || true
	rc=${l%%|*}
	[[ $rc == 0 || $rc == 10 ]] || return 0
	IFS='|' read -r _ _ _ _ BLKB _ <<<"$l"
}

bk_retain() { # id dest keep -> BRM (snapshots past the keep count, oldest first)
	BRM=()
	local n i
	(($3 > 0)) || return 0
	bk_snaps "$1" "$2"
	n=${#BS[@]}
	for ((i = 0; i < n - $3; i++)); do BRM+=("${BS[$i]}"); done
	return 0
}

bk_unc_load() { # -> UNC (1 = imported hooks wait for a yes), UNC_OK (those that ran here before)
	local l
	UNC=0 UNC_OK=()
	[[ -e $BK_UNC || -L $BK_UNC ]] || return 0
	UNC=1
	[[ -r $BK_UNC ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do [[ $l == /* ]] && UNC_OK+=("$l"); done <"$BK_UNC"
	return 0
}

bk_blocked() { # options : after bk_unc_load -> UNC_BAD ("pre /x, post /y") ; 1 = every hook may run
	local w o
	UNC_BAD=""
	((UNC)) || return 1
	for w in pre post; do
		bk_opt "$1" "$w" && [[ -n $BO ]] || continue
		for o in ${UNC_OK[@]+"${UNC_OK[@]}"}; do [[ $o == "$BO" ]] && continue 2; done
		UNC_BAD+="${UNC_BAD:+, }$w $BO"
	done
	[[ -n $UNC_BAD ]]
}

bk_hook() { # which path args... : run a pre/post hook script
	local w=$1 p=$2
	shift 2
	[[ -n $p ]] || return 0
	if [[ ! -f $p ]]; then
		BR_MSG="$w hook not found: $p"
		return 1
	fi
	bk_say "$w hook: $p"
	if [[ -x $p ]]; then "$p" "$@"; else sh "$p" "$@"; fi || {
		BR_MSG="$w hook failed: $p"
		return 1
	}
}

bk_gate() {                                           # text : 1 in a dry run or read-only mode (lib/tui.sh "The gate")
	declare -F load_settings >/dev/null && load_settings # readonly= counts for a scheduled run too
	if declare -F gate >/dev/null; then
		gate "$1"
		return
	fi
	local v on=0
	for v in "${TOOLBOX_DRY:-}" "${TOOLBOX_READONLY:-}"; do
		case $v in "" | 0 | no | off | false) ;; *) on=1 ;; esac
	done
	((on)) || return 0
	printf 'dry run or read-only mode, not done: %s\n' "$1"
	return 1
}

bk_run() { # id -> exit code (0 ok/warnings, 1 failed, 2 unknown, 3 locked, 4 no space)
	BK_ID=$1
	BR_MSG=""
	bk_path_fix
	bk_load || {
		printf '%s: cannot read %s\n' "$1" "$BK_JOBS"
		return 2
	}
	bk_find "$1" || {
		printf '%s: no such job in %s\n' "$1" "$BK_JOBS"
		return 2
	}
	local i=$BI type=${J_TYPE[$BI]} src=${J_SRC[$BI]} dest=${J_DEST[$BI]} opts=${J_OPT[$BI]}
	local keep=${J_KEEP[$BI]} lvl=6 mode=dump part snap err names rc=0 warn="" kb t0 msg
	bk_stamp
	if [[ -n ${J_BAD[$i]} ]]; then
		printf '%s: bad job line: %s\n' "$1" "${J_BAD[$i]}"
		bk_log "$1" failed "bad job line: ${J_BAD[$i]}"
		return 2
	fi
	bk_unc_load
	if bk_blocked "$opts"; then
		# Not a run without the hook: a dump without its "pre" may be useless.
		printf '%s: not run, imported and not confirmed: %s (toolbox backup --trust)\n' "$1" "$UNC_BAD"
		bk_log "$1" failed "not run, imported and not confirmed: $UNC_BAD (--trust)"
		return 1
	fi
	bk_gate "back up $src to $dest" || {
		bk_log "$1" skipped "dry run or read-only mode"
		return 1
	}
	mkdir -p -- "$BK_STATE" "$dest" 2>/dev/null
	[[ -d $dest && -w $dest ]] || {
		printf '%s: destination %s is not a writable folder\n' "$1" "$dest"
		bk_log "$1" failed "destination not writable: $dest"
		return 1
	}
	if ! bk_lock "$1"; then
		printf '%s: already running (pid %s) — not started twice\n' "$1" "$BK_LOCKPID"
		bk_log "$1" skipped "already running (pid $BK_LOCKPID)"
		return 3
	fi
	trap 'bk_unlock' EXIT
	# A run that is interrupted takes its unfinished files with it.
	BK_PART="" BK_RAW=""
	trap 'rm -rf -- ${BK_PART:+"$BK_PART"} ${BK_RAW:+"$BK_RAW"} 2>/dev/null; bk_unlock; exit 130' INT TERM HUP
	t0=$BK_EPOCH
	bk_opt "$opts" level && [[ $BO =~ ^[1-9]$ ]] && lvl=$BO
	if [[ $type == folder ]]; then
		mode=tar
		bk_opt "$opts" mode && [[ $BO == rsync ]] && mode=rsync
	fi
	bk_ext "$type" "$opts"
	# Snapshot names have one-second resolution: never reuse one.
	local tries=0
	while [[ -e $dest/$1-$BK_TS$BX ]] && ((tries < 3)); do
		sleep 1
		bk_stamp
		tries=$((tries + 1))
	done
	snap="$dest/$1-$BK_TS$BX"
	part="$dest/.$1-$BK_TS$BX.part"
	BK_PART=$part
	err="$BK_STATE/.err.$1.$$"
	names="$BK_STATE/.names.$1.$$"
	: >"$err"
	: >"$names"
	bk_say "job      $1 ($type${mode:+, $mode})"
	bk_say "source   $src"
	bk_say "snapshot $snap"

	# Source checks.
	if [[ $type == folder || $type == sqlite ]]; then
		[[ -e $src ]] || {
			BR_MSG="source not found: $src"
			bk_fail "$1" "$err" "$names"
			return 1
		}
	fi
	if [[ $type == folder ]] && bk_inside "$dest" "$src"; then
		BR_MSG="destination is inside the source — the backup would contain itself"
		bk_fail "$1" "$err" "$names"
		return 1
	fi

	# Free space: the last snapshot's size + 25 % (or half the source's
	# size the first time), plus min_free MB.
	local need=0 mf=$BK_MINFREE_MB
	bk_opt "$opts" min_free && [[ $BO =~ ^[0-9]+$ ]] && mf=$BO
	bk_last_kb "$1"
	if [[ -n $BLKB ]]; then
		need=$((BLKB + BLKB / 4))
	elif [[ $type == folder || $type == sqlite ]]; then
		read -r kb _ <<<"$(du -sk "$src" 2>/dev/null)"
		[[ $kb =~ ^[0-9]+$ ]] && need=$((kb / 2))
		[[ $mode == rsync ]] && need=$kb
	fi
	need=$((need + mf * 1024))
	bk_free "$dest"
	if [[ -n $BFREE ]] && ((BFREE < need)); then
		bk_kbh "$BFREE"
		msg="not enough space in $dest: $BKH free"
		bk_kbh "$need"
		BR_MSG="$msg, about $BKH needed"
		bk_fail "$1" "$err" "$names"
		return 4
	fi

	bk_opt "$opts" pre && { bk_hook pre "$BO" "$1" "$snap" || {
		bk_fail "$1" "$err" "$names"
		return 1
	}; }

	local -a ex=() cmd=() rcs=()
	local e
	if [[ -n ${J_EXCL[$i]} ]]; then
		IFS=';' read -r -a ex <<<"${J_EXCL[$i]}"
	fi
	case $type:$mode in
	folder:tar)
		local parent base
		parent=${src%/*}
		base=${src##*/}
		[[ -z $parent ]] && parent=/
		[[ -z $base ]] && base=.
		[[ $base == -* ]] && base="./$base"
		cmd=(tar -C "$parent" -cf -)
		for e in ${ex[@]+"${ex[@]}"}; do [[ -n $e ]] && cmd+=("--exclude=$e"); done
		cmd+=("$base")
		bk_say "writing  tar | gzip -$lvl …"
		"${cmd[@]}" 2>"$err" | gzip -"$lvl" >"$part"
		rcs=("${PIPESTATUS[@]}")
		if ((rcs[1] != 0)); then
			BR_MSG="gzip failed (code ${rcs[1]})"
		elif ((rcs[0] == 1)); then
			warn="tar: some files changed or could not be read"
		elif ((rcs[0] != 0)); then
			BR_MSG="tar failed (code ${rcs[0]})"
		fi
		if [[ -z ${BR_MSG:-} ]]; then
			gzip -dc "$part" 2>>"$err" | tar -tf - >"$names" 2>>"$err" || BR_MSG="the new archive does not read back"
		fi
		;;
	folder:rsync)
		command -v rsync >/dev/null 2>&1 || {
			BR_MSG="rsync is not installed (mode=rsync)"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		bk_snaps "$1" "$dest"
		cmd=(rsync -a --delete)
		local prev=""
		for e in ${BS[@]+"${BS[@]}"}; do [[ -d $e ]] && prev=$e; done
		[[ -n $prev ]] && cmd+=("--link-dest=$prev")
		for e in ${ex[@]+"${ex[@]}"}; do [[ -n $e ]] && cmd+=("--exclude=$e"); done
		if [[ -d $src ]]; then cmd+=("$src/" "$part/"); else cmd+=("$src" "$part/"); fi
		bk_say "writing  rsync${prev:+ (unchanged files hard-linked to ${prev##*/})} …"
		"${cmd[@]}" 2>"$err"
		rc=$?
		case $rc in
		0) ;;
		23 | 24) warn="rsync: some files vanished or could not be read (code $rc)" ;;
		*) BR_MSG="rsync failed (code $rc)" ;;
		esac
		[[ -z ${BR_MSG:-} ]] && (cd -- "$part" && find . -type f) 2>/dev/null | while IFS= read -r e; do printf '%s\n' "${e#./}"; done >"$names"
		;;
	postgres:*)
		bk_dbsrc "$src" postgres
		bk_opt "$opts" user && BD_USER=$BO
		if [[ -n $BD_DOCKER ]]; then
			cmd=(bk_dk exec "$BD_DOCKER" pg_dump -U "${BD_USER:-postgres}" -Fc "$BD_DB")
		else
			command -v pg_dump >/dev/null 2>&1 || {
				BR_MSG="pg_dump is not installed (or use a docker: source)"
				bk_fail "$1" "$err" "$names"
				return 1
			}
			cmd=(pg_dump -Fc)
			[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && cmd+=(-p "$BD_PORT")
			[[ -n $BD_USER ]] && cmd+=(-U "$BD_USER")
			cmd+=(-w "$BD_DB")
		fi
		bk_say "writing  pg_dump -Fc $BD_DB …"
		"${cmd[@]}" >"$part" 2>"$err" || BR_MSG="pg_dump failed"
		;;
	mysql:*)
		bk_dbsrc "$src" mysql
		bk_opt "$opts" user && BD_USER=$BO
		if [[ -n $BD_DOCKER ]]; then
			# The password comes from the container's own environment, never argv.
			cmd=(bk_dk exec "$BD_DOCKER" sh -c 'D=$(command -v mysqldump || command -v mariadb-dump); [ -n "$D" ] || { echo "no mysqldump in the container" >&2; exit 127; }; if [ "$1" = root ]; then P="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}"; else P="${MYSQL_PASSWORD:-$MARIADB_PASSWORD}"; fi; MYSQL_PWD="$P" exec "$D" --single-transaction --routines --triggers -u"$1" "$2"' sh "${BD_USER:-root}" "$BD_DB")
		else
			e=$(command -v mysqldump 2>/dev/null || command -v mariadb-dump 2>/dev/null)
			[[ -n $e ]] || {
				BR_MSG="mysqldump is not installed (or use a docker: source)"
				bk_fail "$1" "$err" "$names"
				return 1
			}
			cmd=("$e" --single-transaction --routines --triggers)
			[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && cmd+=(-P "$BD_PORT")
			[[ -n $BD_USER ]] && cmd+=(-u "$BD_USER")
			cmd+=("$BD_DB")
		fi
		bk_say "writing  mysqldump $BD_DB | gzip -$lvl …"
		"${cmd[@]}" 2>"$err" | gzip -"$lvl" >"$part"
		rcs=("${PIPESTATUS[@]}")
		((rcs[0] == 0 && rcs[1] == 0)) || BR_MSG="mysqldump failed (code ${rcs[0]})"
		;;
	sqlite:*)
		command -v sqlite3 >/dev/null 2>&1 || {
			BR_MSG="sqlite3 is not installed (a live database is never copied with cp)"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		local raw="$dest/.$1-$BK_TS.sqlite.tmp"
		BK_RAW=$raw
		bk_say "writing  sqlite3 .backup | gzip -$lvl …"
		if (cd -- "$dest" && sqlite3 "$src" ".backup '${raw##*/}'") 2>"$err"; then
			gzip -"$lvl" -c "$raw" >"$part" 2>>"$err" || BR_MSG="gzip failed"
		else
			BR_MSG="sqlite3 .backup failed"
		fi
		rm -f -- "$raw"
		;;
	redis:*)
		bk_dbsrc "$src" redis
		if [[ -n $BD_DOCKER ]]; then
			bk_say "writing  redis-cli --rdb (in $BD_DOCKER) | gzip -$lvl …"
			bk_dk exec "$BD_DOCKER" sh -c 'f=$(mktemp /tmp/.cli-toolbox-backup.XXXXXX 2>/dev/null) || f=/tmp/.cli-toolbox-backup.rdb; redis-cli --rdb "$f" >/dev/null || exit $?; cat "$f"; rc=$?; rm -f "$f"; exit $rc' 2>"$err" | gzip -"$lvl" >"$part"
			rcs=("${PIPESTATUS[@]}")
			((rcs[0] == 0 && rcs[1] == 0)) || BR_MSG="redis-cli --rdb failed (code ${rcs[0]})"
		else
			command -v redis-cli >/dev/null 2>&1 || {
				BR_MSG="redis-cli is not installed (or use a docker: source)"
				bk_fail "$1" "$err" "$names"
				return 1
			}
			local raw="$dest/.$1-$BK_TS.rdb.tmp"
			BK_RAW=$raw
			cmd=(redis-cli)
			[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && cmd+=(-p "$BD_PORT")
			bk_say "writing  redis-cli --rdb | gzip -$lvl …"
			if "${cmd[@]}" --rdb "$raw" >/dev/null 2>"$err"; then
				gzip -"$lvl" -c "$raw" >"$part" 2>>"$err" || BR_MSG="gzip failed"
			else
				BR_MSG="redis-cli --rdb failed"
			fi
			rm -f -- "$raw"
		fi
		;;
	esac

	if [[ -n ${BR_MSG:-} ]]; then
		bk_fail "$1" "$err" "$names"
		return 1
	fi
	mv -f -- "$part" "$snap" || {
		BR_MSG="could not rename the finished snapshot"
		bk_fail "$1" "$err" "$names"
		return 1
	}
	bk_manifest "$snap" "$type" "$mode" "$src" "$names"
	rm -f -- "$names"
	read -r kb _ <<<"$(du -sk "$snap" 2>/dev/null)"

	# Retention only after a good run.
	local gone=0
	bk_retain "$1" "$dest" "$keep"
	for e in ${BRM[@]+"${BRM[@]}"}; do
		rm -rf -- "$e" "$e.manifest" && gone=$((gone + 1))
	done
	((gone)) && bk_say "retention: removed $gone old snapshot(s) (keep $keep)"

	bk_opt "$opts" post && { bk_hook post "$BO" "$1" "$snap" || warn="${warn:+$warn; }$BR_MSG"; }

	local end dur
	end=${EPOCHSECONDS:-$(date +%s)}
	dur=$((end - t0))
	bk_kbh "$kb"
	rc=0
	[[ -n $warn ]] && rc=10
	msg="${BKH} in ${dur}s${warn:+ — $warn}"
	printf '%s|%s|%s|%s|%s|%s|%s\n' "$rc" "$t0" "$BK_HUMAN" "$dur" "${kb:-}" "$snap" "${msg//|/!}" >"$BK_STATE/$1.last"
	if [[ -n $warn ]]; then bk_log "$1" warn "$msg → ${snap##*/}"; else bk_log "$1" ok "$msg → ${snap##*/}"; fi
	((gone)) && bk_log "$1" retain "removed $gone old snapshot(s), keep $keep"
	[[ -s $err ]] && ((BK_VERB)) && sed 's/^/  ! /' "$err" | tail -n 5
	rm -f -- "$err"
	printf 'backed up %s: %s → %s\n' "$1" "$msg" "${snap##*/}"
	return 0
}

bk_trust_show() { # the hooks that wait, after bk_unc_load -> UNC_SEEN, the marker they were read from
	local i n=0 a
	UNC_SEEN=$(cat -- "$BK_UNC" 2>/dev/null)
	printf '\n  %s has scripts that came with an import. They run as you:\n\n' "$BK_JOBS"
	bk_load
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		bk_blocked "${J_OPT[$i]}" || continue
		n=$((n + 1))
		a="${J_ID[$i]}: $UNC_BAD"
		printf '    %s\n' "${a//[[:cntrl:]]/?}"
	done
	((n)) || printf '    (none is left in it)\n'
	JOBS_SEEN=$(cat -- "$BK_JOBS" 2>/dev/null)
	printf '\n'
}

bk_trust_save() { # 1 + BR_MSG when not written, or when there is something the user did not see
	BR_MSG="the jobs changed meanwhile, look again"
	[[ $(cat -- "$BK_UNC" 2>/dev/null) == "$UNC_SEEN" && $(cat -- "$BK_JOBS" 2>/dev/null) == "$JOBS_SEEN" ]] || return 1
	BR_MSG="cannot remove $BK_UNC"
	bk_gate "confirm the imported hooks" && rm -f -- "$BK_UNC"
}

bk_trust() { # --trust
	local a=""
	bk_unc_load
	if ((!UNC)); then
		printf 'backup: no imported hooks wait for a yes\n'
		return 0
	fi
	bk_trust_show
	if [[ ! -t 0 ]]; then
		printf 'backup: --trust asks on a terminal; nothing was confirmed\n' >&2
		return 1
	fi
	printf '  Let these scripts run with their jobs from now on? [y/N] '
	IFS= read -r a
	case $a in y | Y | yes | YES) ;; *)
		printf '  not confirmed.\n'
		return 1
		;;
	esac
	bk_trust_save || {
		printf '  %s\n' "$BR_MSG" >&2
		return 1
	}
	printf '  confirmed.\n'
}

bk_fail() { # id err-file names-file : record a failed run
	local last="" line
	if [[ -s $2 ]]; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line ]] && last=$line
		done <"$2"
	fi
	[[ -n ${part:-} ]] && rm -rf -- "$part"
	rm -f -- "$2" "$3"
	local m=${BR_MSG:-failed}
	[[ -n $last ]] && m="$m: $last"
	printf '%s|%s|%s|%s|%s|%s|%s\n' 1 "${BK_EPOCH:-0}" "${BK_HUMAN:-?}" 0 "" "" "${m//|/!}" >"$BK_STATE/$1.last"
	bk_log "$1" failed "$m"
	printf '%s: %s\n' "$1" "$m"
}

# --- Verify (--verify, V) -----------------------------------------------------------
bk_mf_read() { # manifest -> BMF_CK BMF_FILES BMF_SRC (header only)
	local line
	BMF_CK="" BMF_FILES="" BMF_SRC="" BMF_TYPE=""
	[[ -r $1 ]] || return 1
	while IFS= read -r line; do
		case $line in
		--) break ;;
		cksum=*) BMF_CK=${line#cksum=} ;;
		files=*) BMF_FILES=${line#files=} ;;
		source=*) BMF_SRC=${line#source=} ;;
		type=*) BMF_TYPE=${line#type=} ;;
		esac
	done <"$1"
	return 0
}

bk_verify_file() { # snapshot type source -> 0 ok / 1 bad ; BV_MSG
	local f=$1 type=$2 n=0 line h
	BV_MSG=""
	[[ -e $f ]] || {
		BV_MSG="snapshot not found"
		return 1
	}
	bk_mf_read "$f.manifest" || BV_MSG="no manifest (written by an older or interrupted run)"
	if [[ -f $f && -n $BMF_CK ]]; then
		bk_cksum "$f"
		[[ $BCK == "$BMF_CK" ]] || {
			BV_MSG="checksum differs from the manifest — the file changed or is damaged"
			return 1
		}
	fi
	case $f in
	*.tar.gz)
		gzip -t "$f" 2>/dev/null || {
			BV_MSG="gzip: the archive is damaged"
			return 1
		}
		local list
		list=$(gzip -dc "$f" 2>/dev/null | tar -tf - 2>/dev/null) || {
			BV_MSG="tar cannot read the archive to its end"
			return 1
		}
		n=0
		while IFS= read -r line; do [[ -n $line ]] && n=$((n + 1)); done <<<"$list"
		if [[ -n $BMF_FILES && $n != "$BMF_FILES" ]]; then
			BV_MSG="tar lists $n entries, the manifest $BMF_FILES"
			return 1
		fi
		BV_MSG="ok — $n entries, gzip and tar read the whole archive"
		;;
	*.dump)
		if command -v pg_restore >/dev/null 2>&1; then
			n=$(pg_restore -l "$f" 2>/dev/null | grep -vc '^;') || {
				BV_MSG="pg_restore cannot read the dump"
				return 1
			}
			BV_MSG="ok — pg_restore lists $n objects"
		else
			bk_dbsrc "${3:-$BMF_SRC}" postgres
			if [[ -n $BD_DOCKER ]] && command -v docker >/dev/null 2>&1; then
				n=$(bk_dk exec -i "$BD_DOCKER" pg_restore -l <"$f" 2>/dev/null | grep -vc '^;')
				((n > 0)) || {
					BV_MSG="pg_restore (in $BD_DOCKER) cannot read the dump"
					return 1
				}
				BV_MSG="ok — pg_restore (in $BD_DOCKER) lists $n objects"
			else
				h=$(head -c 5 "$f" 2>/dev/null)
				[[ $h == PGDMP ]] || {
					BV_MSG="not a pg_dump custom-format file"
					return 1
				}
				BV_MSG="ok — checksum and PGDMP header (no pg_restore here for a full check)"
			fi
		fi
		;;
	*.sql.gz)
		gzip -t "$f" 2>/dev/null || {
			BV_MSG="gzip: the dump is damaged"
			return 1
		}
		h=$(gzip -dc "$f" 2>/dev/null | tail -n 3)
		[[ $h == *"Dump completed"* ]] || {
			BV_MSG="the dump has no \"Dump completed\" line — it was cut short"
			return 1
		}
		BV_MSG="ok — gzip intact, dump completed"
		;;
	*.sqlite.gz)
		gzip -t "$f" 2>/dev/null || {
			BV_MSG="gzip: the copy is damaged"
			return 1
		}
		if command -v sqlite3 >/dev/null 2>&1; then
			local t="$BK_STATE/.verify.$$.sqlite"
			mkdir -p -- "$BK_STATE"
			gzip -dc "$f" >"$t" 2>/dev/null
			h=$(cd -- "$BK_STATE" && sqlite3 "${t##*/}" 'PRAGMA integrity_check;' 2>&1)
			rm -f -- "$t"
			[[ $h == ok ]] || {
				BV_MSG="integrity_check: ${h%%$'\n'*}"
				return 1
			}
			BV_MSG="ok — sqlite integrity_check passed"
		else
			BV_MSG="ok — gzip intact (no sqlite3 here for integrity_check)"
		fi
		;;
	*.rdb.gz)
		gzip -t "$f" 2>/dev/null || {
			BV_MSG="gzip: the dump is damaged"
			return 1
		}
		h=$(gzip -dc "$f" 2>/dev/null | head -c 5)
		[[ $h == REDIS ]] || {
			BV_MSG="not a Redis RDB file"
			return 1
		}
		BV_MSG="ok — gzip intact, RDB header"
		;;
	*)
		[[ -d $f ]] || {
			BV_MSG="unknown snapshot kind"
			return 1
		}
		local miss=0
		n=0
		if [[ -r $f.manifest ]]; then
			local body=0
			while IFS= read -r line; do
				if ((! body)); then
					[[ $line == -- ]] && body=1
					continue
				fi
				[[ -n $line ]] || continue
				n=$((n + 1))
				[[ -e $f/$line ]] || miss=$((miss + 1))
			done <"$f.manifest"
		fi
		((miss == 0)) || {
			BV_MSG="$miss of $n files in the manifest are missing"
			return 1
		}
		BV_MSG="ok — all $n files present"
		;;
	esac
	return 0
}

bk_verify() { # id [file] -> exit code ; records the result in state/verify.list
	bk_path_fix
	bk_load || return 2
	bk_find "$1" || {
		printf '%s: no such job\n' "$1"
		return 2
	}
	local f=${2:-} rc st
	if [[ -z $f ]]; then
		bk_snaps "$1" "${J_DEST[$BI]}"
		((${#BS[@]})) || {
			printf '%s: no snapshots yet\n' "$1"
			return 1
		}
		f=${BS[${#BS[@]} - 1]}
	else
		[[ $f == */* ]] || f="${J_DEST[$BI]%/}/$f" # the name --list shows
		[[ -e $f ]] || { # a wrong name says nothing about the snapshot: not recorded
			printf '%s: no snapshot named %s\n' "$1" "$2"
			return 2
		}
	fi
	bk_stamp
	bk_verify_file "$f" "${J_TYPE[$BI]}" "${J_SRC[$BI]}"
	rc=$?
	st=ok
	((rc)) && st=bad
	mkdir -p -- "$BK_STATE"
	printf '%s|%s|%s|%s\n' "${f##*/}" "$st" "$BK_EPOCH" "${BV_MSG//|/!}" >>"$BK_STATE/verify.list"
	bk_log "$1" verify "${f##*/}: $BV_MSG"
	printf '%s %s: %s\n' "${f##*/}" "$st" "$BV_MSG"
	return "$rc"
}

# --- Scan (background; also --list) -------------------------------------------
scan_job() {
	local i n y mo d h mi ep now_min line id t snaps tags=" " be=none p kb want
	local a1 a2 a3 a4 a5
	local -a all=()
	bk_load || {
		printf 'E|cannot read %s\n' "$BK_JOBS"
		return 0
	}
	read -r y mo d h mi ep <<<"$(date '+%Y %m %d %H %M %s')"
	printf 'N|%s-%s-%s %s:%s\n' "$y" "$mo" "$d" "$h" "$mi"
	now_min=0
	if declare -F ce_days >/dev/null; then
		ce_days "$((10#$y))" "$((10#$mo))" "$((10#$d))"
		now_min=$((CE_DAYS * 1440 + 10#$h * 60 + 10#$mi))
	fi

	# Which jobs have a scheduler entry (one crontab -l / one schtasks query).
	if bk_win; then
		if command -v schtasks.exe >/dev/null 2>&1; then
			be=schtasks
			while IFS= read -r line; do
				line=${line#\"\\}
				t=${line%%\"*}
				[[ $t == "$BK_TAG-"* ]] && tags+="${t#"$BK_TAG-"}= "
			done <<EOF
$(MSYS_NO_PATHCONV=1 schtasks.exe /Query /FO CSV /NH 2>/dev/null)
EOF
		fi
	elif command -v crontab >/dev/null 2>&1; then
		be=crontab
		while IFS= read -r line; do
			[[ $line == *" # $BK_TAG-"* ]] || continue
			t=${line##*" # $BK_TAG-"}
			read -r a1 a2 a3 a4 a5 _ <<<"$line"
			[[ $a1 == @* ]] && tags+="$t=$a1 " || tags+="$t=$a1~$a2~$a3~$a4~$a5 "
		done <<EOF
$(crontab -l 2>/dev/null)
EOF
	fi
	printf 'S|%s\n' "$be"
	bk_unc_load

	local -a dests=() dfree=()
	n=${#J_ID[@]}
	prog_total "$n"
	for ((i = 0; i < n; i++)); do
		id=${J_ID[$i]}
		printf 'J|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${J_LINE[$i]}" "$id" "${J_TYPE[$i]}" "${J_SRC[$i]}" \
			"${J_DEST[$i]}" "${J_SCHED[$i]}" "${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}" "${J_BAD[$i]//|/!}" "${J_RAW[$i]//|/¦}"
		bk_blocked "${J_OPT[$i]}" && printf 'H|%s|%s\n' "$i" "$UNC_BAD"
		# Schedule in words and the next run.
		if [[ -z ${J_BAD[$i]} ]]; then
			bk_cwords "${J_SCHED[$i]}"
			if [[ ${J_SCHED[$i]} != manual ]] && bk_cparse "${J_SCHED[$i]}" && bk_cnext "$y $mo $d $h $mi"; then
				bk_rel $((BC_NMIN - now_min))
				printf 'X|%s|%s|%s · %s\n' "$i" "$BCW" "$BC_NEXT" "$BREL"
			else
				printf 'X|%s|%s|\n' "$i" "$BCW"
			fi
		fi
		# Scheduler entry: on / stale (crontab schedule differs) / off / na.
		if [[ $be == none ]]; then
			printf 'I|%s|na|\n' "$i"
		elif [[ $tags == *" $id="* ]]; then
			t=${tags#*" $id="}
			t=${t%% *}
			t=${t//\~/ }
			want=${J_SCHED[$i]}
			[[ $want != @* ]] && bk_cparse "$want" && want=$BC_EXPR
			if [[ $be == crontab && -n $t && $t != "$want" ]]; then
				printf 'I|%s|stale|%s\n' "$i" "$t"
			else
				printf 'I|%s|on|%s\n' "$i" "$t"
			fi
		else
			printf 'I|%s|off|\n' "$i"
		fi
		# Last run.
		if [[ -r $BK_STATE/$id.last ]]; then
			IFS= read -r line <"$BK_STATE/$id.last" || true
			local lrc le lh ld lk la lm
			IFS='|' read -r lrc le lh ld lk la lm <<<"$line"
			t=""
			[[ $le =~ ^[0-9]+$ ]] && ((le > 0)) && {
				bk_ago $((ep - le))
				t=$BAGO
			}
			printf 'T|%s|%s|%s|%s|%s|%s|%s|%s\n' "$i" "$lrc" "$lh" "$t" "$ld" "$lk" "$la" "$lm"
		fi
		# Running now?
		bk_running "$id" && printf 'K|%s|%s\n' "$i" "$BK_LOCKPID"
		prog_step
		# Snapshots.
		[[ -z ${J_BAD[$i]} ]] || continue
		bk_snaps "$id" "${J_DEST[$i]}"
		for snaps in ${BS[@]+"${BS[@]}"}; do all+=("$i|$snaps"); done
		dests+=("${J_DEST[$i]}")
	done

	# Free space per destination (one df), sizes of every snapshot (one du).
	local q
	for ((i = 0; i < n; i++)); do
		[[ -z ${J_BAD[$i]} ]] || continue
		q=${J_DEST[$i]}
		while [[ ! -d $q && $q == /?* ]]; do
			q=${q%/*}
			[[ -z $q ]] && q=/
		done
		bk_free "$q"
		printf 'D|%s|%s\n' "$i" "$BFREE"
	done
	local du_out="" e
	local -a paths=()
	for e in ${all[@]+"${all[@]}"}; do paths+=("${e#*|}"); done
	((${#paths[@]})) && du_out=$(du -sk "${paths[@]}" 2>/dev/null)
	# Verify results: the last line per snapshot name wins.
	local vlist=""
	[[ -r $BK_STATE/verify.list ]] && vlist=$(tail -n 2000 "$BK_STATE/verify.list" 2>/dev/null)
	local ji path base vs vm files kbv
	for e in ${all[@]+"${all[@]}"}; do
		ji=${e%%|*}
		path=${e#*|}
		base=${path##*/}
		kbv=""
		while IFS=$'\t' read -r kb p; do [[ $p == "$path" ]] && kbv=$kb && break; done <<<"$du_out"
		vs="" vm=""
		while IFS= read -r line; do
			[[ $line == "$base|"* ]] || continue
			t=${line#*|}
			vs=${t%%|*}
			vm=${line##*|}
		done <<<"$vlist"
		files=""
		if [[ -r $path.manifest ]]; then
			while IFS= read -r line; do
				[[ $line == -- ]] && break
				[[ $line == files=* ]] && files=${line#files=}
			done <"$path.manifest"
		else
			vs=${vs:-nomanifest}
		fi
		printf 'P|%s|%s|%s|%s|%s|%s\n' "$ji" "$path" "$kbv" "$files" "$vs" "$vm"
	done

	# The log, newest first.
	if [[ -r $BK_STATE/backup.log ]]; then
		local -a lg=()
		while IFS= read -r line; do lg+=("$line"); done <<EOF
$(tail -n "$BK_LOG_ROWS" "$BK_STATE/backup.log" 2>/dev/null)
EOF
		for ((i = ${#lg[@]} - 1; i >= 0; i--)); do
			[[ -n ${lg[$i]} ]] && printf 'G|%s\n' "${lg[$i]}"
		done
	fi
	return 0
}

scan_apply() { # stdin: scan_job output (fork-free)
	local tag a b c d e f g h i j k got=0 rest
	J_LINE=() J_RAW=() J_ID=() J_TYPE=() J_SRC=() J_DEST=() J_SCHED=() J_KEEP=() J_EXCL=() J_OPT=() J_BAD=()
	J_FREE=() J_RC=() J_WHEN=() J_AGO=() J_DUR=() J_LKB=() J_LARCH=() J_LMSG=() J_PID=()
	J_WORDS=() J_NEXT=() J_INST=() J_ISCHED=() J_NSNAP=() J_TOT=() J_STRIP=() J_HIST=() J_UNC=()
	P_JOB=() P_PATH=() P_KB=() P_FILES=() P_VER=() P_VMSG=()
	G_WHEN=() G_ID=() G_ST=() G_MSG=()
	JOBS_ERR=""
	while IFS= read -r rest; do
		tag=${rest%%|*}
		rest=${rest#*|}
		case $tag in
		E) JOBS_ERR=$rest got=1 ;;
		N) NOW_HUMAN=$rest got=1 ;;
		S) SCHED_BE=$rest ;;
		J)
			IFS='|' read -r a b c d e f g h i j k <<<"$rest"
			J_LINE+=("$a") J_ID+=("$b") J_TYPE+=("$c") J_SRC+=("$d") J_DEST+=("$e") J_SCHED+=("$f")
			J_KEEP+=("$g") J_EXCL+=("$h") J_OPT+=("$i") J_BAD+=("$j") J_RAW+=("${k//¦/|}")
			J_FREE+=("") J_RC+=("") J_WHEN+=("") J_AGO+=("") J_DUR+=("") J_LKB+=("") J_LARCH+=("") J_LMSG+=("")
			J_PID+=("") J_WORDS+=("") J_NEXT+=("") J_INST+=("na") J_ISCHED+=("") J_NSNAP+=(0) J_TOT+=(0)
			J_STRIP+=("") J_HIST+=("") J_UNC+=("")
			;;
		H) J_UNC[${rest%%|*}]=${rest#*|} ;;
		X)
			IFS='|' read -r a b c <<<"$rest"
			J_WORDS[a]=$b J_NEXT[a]=$c
			;;
		I)
			IFS='|' read -r a b c <<<"$rest"
			J_INST[a]=$b J_ISCHED[a]=$c
			;;
		T)
			IFS='|' read -r a b c d e f g h <<<"$rest"
			J_RC[a]=$b J_WHEN[a]=$c J_AGO[a]=$d J_DUR[a]=$e J_LKB[a]=$f J_LARCH[a]=$g J_LMSG[a]=$h
			;;
		K)
			IFS='|' read -r a b <<<"$rest"
			J_PID[a]=$b
			;;
		D)
			IFS='|' read -r a b <<<"$rest"
			J_FREE[a]=$b
			;;
		P)
			IFS='|' read -r a b c d e f <<<"$rest"
			P_JOB+=("$a") P_PATH+=("$b") P_KB+=("$c") P_FILES+=("$d") P_VER+=("$e") P_VMSG+=("$f")
			J_NSNAP[a]=$((J_NSNAP[a] + 1))
			[[ $c =~ ^[0-9]+$ ]] && J_TOT[a]=$((J_TOT[a] + c)) && J_HIST[a]+="$c "
			;;
		G)
			IFS='|' read -r a b c d <<<"$rest"
			G_WHEN+=("$a") G_ID+=("$b") G_ST+=("$c") G_MSG+=("$d")
			;;
		esac
	done
	((got)) || return 1
	# Run history per job for the detail strip: the log is newest first, so
	# prepending leaves it oldest first. Only run results count.
	local r cd
	for ((r = 0; r < ${#G_ID[@]}; r++)); do
		case ${G_ST[$r]} in ok) cd=g ;; warn) cd=y ;; failed) cd=r ;; skipped) cd=d ;; *) continue ;; esac
		for ((i = 0; i < ${#J_ID[@]}; i++)); do
			[[ ${J_ID[$i]} == "${G_ID[$r]}" ]] && J_STRIP[i]="$cd${J_STRIP[$i]}" && break
		done
	done
	((SJ >= ${#J_ID[@]})) && SJ=0
	return 0
}

job_code() { # job index -> JC (dot code) / JS (status word)
	local i=$1
	if [[ -n ${J_BAD[$i]} ]]; then
		JC=r JS="bad line"
	elif [[ -n ${J_PID[$i]} ]]; then
		JC=y JS=running
	else
		case ${J_RC[$i]} in
		"") JC=d JS=never ;;
		0) JC=g JS=ok ;;
		10) JC=y JS=warnings ;;
		*) JC=r JS=failed ;;
		esac
	fi
}

ver_code() { # verify state -> VC / VS
	case $1 in
	ok) VC=g VS=verified ;;
	bad) VC=r VS=damaged ;;
	nomanifest) VC=y VS="no manifest" ;;
	*) VC=d VS=unchecked ;;
	esac
}

# --- Non-interactive tables (no lib/tui.sh) ---------------------------------------
cli_verb() { # run|verify job [snapshot] : (act_cli, lib/tui.sh)
	local rc
	BK_VERB=1
	if [[ $1 == run ]]; then bk_run "$2"; else bk_verify "$2" "${3:-}"; fi
	rc=$?
	((GATE_HIT)) && rc=0
	cli_done "$rc"
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i k n late now due vs newest
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'backup: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin backup "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	ck_num BACKUP_LATE 60
	late=$CK_N
	if [[ -n $JOBS_ERR ]]; then
		ck_add unknown - "$JOBS_ERR"
		ck_end
		return
	fi
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		n=${J_ID[$i]}
		job_code "$i"
		case $JS in
		"bad line")
			ck_add crit "$n" "its line in jobs.conf is not usable: ${J_BAD[$i]}"
			continue
			;;
		esac
		if [[ -n ${J_UNC[$i]} ]]; then
			ck_add crit "$n" "does not run: imported and not confirmed: ${J_UNC[$i]} (backup --trust)"
			continue
		fi
		case $JS in
		failed)
			ck_add crit "$n" "the last run failed (${J_WHEN[$i]}): ${J_LMSG[$i]}"
			continue
			;;
		esac
		newest=""
		for ((k = 0; k < ${#P_PATH[@]}; k++)); do [[ ${P_JOB[$k]} == "$i" ]] && newest=$k; done
		if [[ -n $newest ]]; then
			ver_code "${P_VER[$newest]}"
			if [[ $VS == damaged ]]; then
				ck_add crit "$n" "the newest snapshot is damaged: ${P_PATH[$newest]##*/}"
				continue
			fi
		fi
		if [[ ${J_SCHED[$i]} != manual ]]; then
			if [[ ${J_INST[$i]} == off ]]; then
				ck_add warn "$n" "has a schedule, but no timer is installed"
				continue
			fi
			# Late: a run was due after the last one, more than the margin ago.
			if [[ ${J_WHEN[$i]} =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2} && $JS != running ]] && bk_cparse "${J_SCHED[$i]}"; then
				due=${J_WHEN[$i]}
				if bk_cnext "${due:0:4} ${due:5:2} ${due:8:2} ${due:11:2} ${due:14:2}"; then
					ce_mins "$NOW_HUMAN"
					now=$CE_N
					if ((now > BC_NMIN + late)); then
						ck_add crit "$n" "late: a run was due $BC_NEXT, the last one was ${due:0:16}"
						continue
					fi
				fi
			fi
		fi
		if [[ $JS == warnings ]]; then
			ck_add warn "$n" "the last run had warnings: ${J_LMSG[$i]}"
		elif [[ $JS == never && ${J_SCHED[$i]} != manual ]]; then
			ck_add ok "$n" "waiting for its first run"
		else
			ck_add ok "$n" "$JS"
		fi
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i k f
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'backup: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open backup
	js_val jobs_file "$BK_JOBS" state_folder "$BK_STATE" scheduler "$SCHED_BE" error "$JOBS_ERR"
	if [[ -n $JOBS_ERR ]]; then
		js_close
		return 1
	fi
	js_table jobs
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		job_code "$i"
		js_row id "${J_ID[$i]}" type "${J_TYPE[$i]}" source "${J_SRC[$i]}" destination "${J_DEST[$i]}" \
			schedule "${J_SCHED[$i]}" keep# "${J_KEEP[$i]}" last_result "$JS" last_run "${J_WHEN[$i]}" \
			last_message "${J_LMSG[$i]}" next_run "${J_NEXT[$i]}" snapshots# "${J_NSNAP[$i]}" total_kb# "${J_TOT[$i]}" \
			problem "${J_BAD[$i]:-${J_UNC[$i]:+not confirmed: ${J_UNC[$i]}}}"
	done
	js_table snapshots
	for ((k = ${#P_PATH[@]} - 1; k >= 0; k--)); do
		i=${P_JOB[$k]}
		f=${P_PATH[$k]##*/}
		bk_snap_time "$f" "${J_ID[$i]}"
		ver_code "${P_VER[$k]}"
		js_row job "${J_ID[$i]}" created "$BST" size_kb# "${P_KB[$k]}" check "$VS" file "${P_PATH[$k]}"
	done
	js_close
}

print_plain() {
	local i k n st b
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "BACKUP MANAGER" "$TOOLBOX_VERSION"
	if [[ -n $JOBS_ERR ]]; then
		printf '  %s\n\n' "$JOBS_ERR"
		return 1
	fi
	printf '  jobs %s · state %s · scheduler %s\n' "$BK_JOBS" "$BK_STATE" "${SCHED_BE:-none}"
	n=${#J_ID[@]}
	printf '\n  JOBS (%s)\n' "$n"
	if ((n == 0)); then
		printf '  none yet — run ./cli.sh backup and press i, or add a line to %s\n' "$BK_JOBS"
	else
		printf '  %-18s %-8s %-9s %-24s %-6s %-7s %s\n' ID TYPE LAST SCHEDULE SNAPS SIZE DEST
		for ((i = 0; i < n; i++)); do
			job_code "$i"
			b=${J_WORDS[$i]:-${J_SCHED[$i]}}
			((${#b} > 24)) && b="${b:0:23}~"
			bk_kbh "${J_TOT[$i]}"
			[[ ${J_NSNAP[$i]} == 0 ]] && BKH="-"
			printf '  %-18s %-8s %-9s %-24s %-6s %-7s %s\n' "${J_ID[$i]:0:18}" "${J_TYPE[$i]}" "$JS" "$b" "${J_NSNAP[$i]}" "$BKH" "${J_DEST[$i]}"
			[[ -n ${J_UNC[$i]} ]] && printf '  %-18s does not run, imported and not confirmed: %s (--trust)\n' "" "${J_UNC[$i]}"
			[[ -n ${J_BAD[$i]} ]] && printf '  %-18s line %s: %s\n' "" "${J_LINE[$i]}" "${J_BAD[$i]}"
		done
		printf '\n  SNAPSHOTS (%s)\n' "${#P_PATH[@]}"
		printf '  %-18s %-20s %-7s %-10s %s\n' JOB CREATED SIZE CHECK FILE
		for ((k = ${#P_PATH[@]} - 1; k >= 0; k--)); do
			i=${P_JOB[$k]}
			b=${P_PATH[$k]##*/}
			bk_snap_time "$b" "${J_ID[$i]}"
			bk_kbh "${P_KB[$k]}"
			ver_code "${P_VER[$k]}"
			printf '  %-18s %-20s %-7s %-10s %s\n' "${J_ID[$i]:0:18}" "$BST" "$BKH" "$VS" "$b"
		done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh backup in a terminal for the interactive UI."
	return 0
}

usage() { # header lines 5-21 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 21)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# ============================================================================
#  The TUI (needs lib/tui.sh)
# ============================================================================
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading backup jobs…"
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
	LAST_SCAN=$SECONDS
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	case $j in
	scan)
		prog_end
		LOADED=1
		LAST_SCAN=$SECONDS
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the backup jobs — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

sheet_idle() { # while a job runs (lock seen), rescan every 5 s to catch its end
	[[ -z $JOB ]] || return 1
	local i
	for ((i = 0; i < ${#J_PID[@]}; i++)); do
		if [[ -n ${J_PID[$i]} ]]; then
			((SECONDS - LAST_SCAN >= 5)) || return 1
			start_scan
			return 0
		fi
	done
	return 1
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(JOB STATE SIZE "LAST RUN:16" "NEXT RUN:16" KEPT:7:r TYPE:8 TOOK:8:r SOURCE:36 DESTINATION:36) ;;
	1) COLH=("TAKEN AT" STATE SIZE FILES:7:r FILE:48) ;;
	2) COLH=("WHEN / JOB" RESULT "" MESSAGE:80) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 k
	case $SHEET in
	0)
		k=${J_NSNAP[i]}
		[[ ${J_KEEP[i]} =~ ^[1-9][0-9]*$ ]] && k+="/${J_KEEP[i]}"
		ROWC=("${J_WHEN[i]:0:16}" "${J_NEXT[i]:0:16}" "$k" "${J_TYPE[i]}" "${J_DUR[i]}" "${J_SRC[i]}" "${J_DEST[i]}")
		;;
	1) ROWC=("${P_FILES[i]}" "${P_PATH[i]##*/}") ;;
	2) ROWC=("${G_MSG[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i k st code aux nocase=0 b
	CNT=("${#J_ID[@]}" 0 "${#G_WHEN[@]}")
	for ((k = 0; k < ${#P_JOB[@]}; k++)); do [[ ${P_JOB[$k]} == "$SJ" ]] && CNT[1]=$((CNT[1] + 1)); done
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		for ((i = 0; i < ${#J_ID[@]}; i++)); do
			job_code "$i"
			[[ -n ${J_UNC[$i]} ]] && JC=y JS="not confirmed"
			aux="-"
			if [[ ${J_NSNAP[$i]} != 0 ]]; then
				kb_human "${J_TOT[$i]}"
				aux=$KBH
			fi
			add_row "$i" "${J_ID[$i]}" "$JS" "$JC" "$aux" \
				"${J_ID[$i]} ${J_TYPE[$i]} ${J_SRC[$i]} ${J_DEST[$i]} $JS ${J_WORDS[$i]}"
		done
		;;
	1)
		for ((k = ${#P_PATH[@]} - 1; k >= 0; k--)); do
			[[ ${P_JOB[$k]} == "$SJ" ]] || continue
			b=${P_PATH[$k]##*/}
			bk_snap_time "$b" "${J_ID[$SJ]}"
			ver_code "${P_VER[$k]}"
			kb_human "${P_KB[$k]:--1}"
			add_row "$k" "$BST" "$VS" "$VC" "$KBH" "$BST $b $VS"
		done
		;;
	2)
		for ((i = 0; i < ${#G_WHEN[@]}; i++)); do
			case ${G_ST[$i]} in ok) code=g ;; warn | skipped) code=y ;; failed) code=r ;; *) code=d ;; esac
			b=${G_WHEN[$i]}
			add_row "$i" "${b:5:11}  ${G_ID[$i]}" "${G_ST[$i]}" "$code" "" "${G_WHEN[$i]} ${G_ID[$i]} ${G_ST[$i]} ${G_MSG[$i]}"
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

prim_label() { # -> PRIM, what Enter does for the selection
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="new job"
		return
	fi
	case $SHEET in
	0) if [[ -n ${J_BAD[$GI]} ]]; then PRIM="fix the line"; else PRIM="run now"; fi ;;
	1) PRIM=contents ;;
	2) PRIM=read ;;
	esac
}

# --- Details ------------------------------------------------------------------
type_text() { # job index -> TT
	local i=$1 lv=6
	bk_opt "${J_OPT[$i]}" level && lv=$BO
	case ${J_TYPE[$i]} in
	folder)
		bk_opt "${J_OPT[$i]}" mode
		if [[ $BO == rsync ]]; then TT="folder · rsync snapshots (hard links)"; else TT="folder · tar.gz (gzip -$lv)"; fi
		;;
	postgres) TT="postgres · pg_dump -Fc" ;;
	mysql) TT="mysql · mysqldump | gzip -$lv" ;;
	sqlite) TT="sqlite · .backup | gzip -$lv" ;;
	redis) TT="redis · RDB | gzip -$lv" ;;
	*) TT=${J_TYPE[$i]:--} ;;
	esac
}

det_job() {
	local i=$1 v k newest=""
	det_head "${J_ID[$i]}"
	job_code "$i"
	det_state "$JC" "$JS${J_AGO[$i]:+ · ${J_AGO[$i]}}"
	if [[ -n ${J_BAD[$i]} ]]; then
		det_field line "${J_LINE[$i]} of ${BK_JOBS##*/}"
		DL+=("")
		dl_wrap "$RE" "${J_BAD[$i]}"
		DL+=("")
		dl_wrap "$DI" "${J_RAW[$i]}"
		cta_mark
		dl_cta r "bad line" "fix the line"
		dl_keys "E|edit jobs.conf" "d|delete line"
		return
	fi
	if [[ -n ${J_UNC[$i]} ]]; then
		dl_wrap "$YE" "It does not run: its hooks came with an import and nobody confirmed them (T): ${J_UNC[$i]}"
		DL+=("")
	fi
	type_text "$i"
	det_field type "$TT"
	det_field source "${J_SRC[$i]}"
	v=${J_DEST[$i]}
	if [[ -n ${J_FREE[$i]} ]]; then
		kb_human "${J_FREE[$i]}"
		v+=" · $KBH free"
	fi
	det_field dest "$v"
	# How many more snapshots of the last size the destination still holds.
	if [[ ${J_FREE[$i]} =~ ^[0-9]+$ && ${J_LKB[$i]} =~ ^[0-9]+$ ]] && ((J_LKB[i] > 0)); then
		k=$((J_FREE[i] / J_LKB[i]))
		if ((k < 3)); then
			det_field room "$k more of the last size" # tight: the runner refuses below 1.25x
		else
			det_field room "~$k more of the last size"
		fi
	fi
	det_sub "schedule"
	det_field schedule "${J_WORDS[$i]:-${J_SCHED[$i]}}"
	[[ -n ${J_NEXT[$i]} ]] && det_field next "${J_NEXT[$i]}"
	case ${J_INST[$i]} in
	on) det_field timer "installed (${SCHED_BE})" ;;
	stale) det_field timer "out of date: ${J_ISCHED[$i]} (t fixes)" ;;
	off) if [[ ${J_SCHED[$i]} == manual ]]; then det_field timer "-"; else det_field timer "not installed (t)"; fi ;;
	*) det_field timer "no scheduler here" ;;
	esac
	det_sub "runs"
	if [[ -n ${J_PID[$i]} ]]; then
		det_field running "pid ${J_PID[$i]}"
	fi
	if [[ -n ${J_STRIP[$i]} ]]; then
		v=${J_STRIP[$i]//[!g]/}
		det_strip history "${J_STRIP[$i]}" "${#v}/${#J_STRIP[$i]} ok"
	fi
	if [[ -n ${J_RC[$i]} ]]; then
		det_field last "${J_WHEN[$i]}"
		if [[ ${J_RC[$i]} == 0 || ${J_RC[$i]} == 10 ]]; then
			det_field result "${J_LMSG[$i]}"
		else
			DL+=("")
			dl_wrap "$RE" "${J_LMSG[$i]}"
			DL+=("")
		fi
	elif [[ -z ${J_PID[$i]} ]]; then
		det_field last "never ran"
	fi
	det_sub "snapshots"
	v=""
	if [[ ${J_NSNAP[$i]} != 0 ]]; then
		kb_human "${J_TOT[$i]}"
		v=" · $KBH"
	fi
	if [[ ${J_KEEP[$i]} == 0 ]]; then
		det_field snaps "${J_NSNAP[$i]}$v · keep all"
	elif [[ ${J_KEEP[$i]} =~ ^[0-9]+$ ]]; then
		# Retention as a meter: full means the next run removes the oldest;
		# amber when more are on disk than the job keeps (c prunes).
		k=$((J_NSNAP[i] * 100 / J_KEEP[i]))
		local mc=c
		((J_NSNAP[i] > J_KEEP[i])) && mc=y
		det_meter_row snaps "$k" "${J_NSNAP[$i]}/${J_KEEP[$i]}$v" "$mc"
	else
		det_field snaps "${J_NSNAP[$i]}$v"
	fi
	if ((J_NSNAP[i] > 1)); then
		local nk=${J_HIST[$i]% }
		nk=${nk##* }
		kb_human "${nk:-0}"
		BK_HV=${J_HIST[$i]}
		det_spark_row sizes BK_HV "$KBH" 0
	fi
	for ((k = ${#P_JOB[@]} - 1; k >= 0; k--)); do
		[[ ${P_JOB[$k]} == "$i" ]] && newest=$k && break
	done
	if [[ -n $newest ]]; then
		ver_code "${P_VER[$newest]}"
		det_field newest "${P_PATH[$newest]##*/} · $VS"
	fi
	[[ -n ${J_EXCL[$i]} ]] && det_list exclude "${J_EXCL[$i]}" ";"
	bk_opt "${J_OPT[$i]}" pre && det_field pre "$BO"
	bk_opt "${J_OPT[$i]}" post && det_field post "$BO"
	cta_mark
	dl_cta "$JC" "$JS" "run now"
	dl_keys "R|run (output)" "V|verify" "U|restore" "t|schedule" "e|edit" "C|copy" "c|prune" "d|delete"
}

det_snap() {
	local k=$1 j=${P_JOB[$1]} b
	b=${P_PATH[$k]##*/}
	bk_snap_time "$b" "${J_ID[$j]}"
	det_head "$BST"
	ver_code "${P_VER[$k]}"
	det_state "$VC" "$VS"
	det_field job "${J_ID[$j]}"
	det_field file "$b"
	kb_human "${P_KB[$k]:--1}"
	det_field size "$KBH"
	[[ -n ${P_FILES[$k]} && ${J_TYPE[$j]} == folder ]] && det_field files "${P_FILES[$k]}"
	det_field folder "${P_PATH[$k]%/*}"
	if [[ -n ${P_VMSG[$k]} ]]; then
		DL+=("")
		if [[ ${P_VER[$k]} == bad ]]; then dl_wrap "$RE" "${P_VMSG[$k]}"; else dl_wrap "$MU" "${P_VMSG[$k]}"; fi
	fi
	det_snap_sizes "$k"
	cta_mark
	dl_cta "$VC" "$VS" "contents"
	dl_keys "V|verify" "U|restore" "d|delete" "v|manifest"
}

det_snap_sizes() { # snapshot index : its size among the job's snapshots (7 around it)
	local k=$1 j=${P_JOB[$1]} m n=0 pos=-1 a b c t prev=""
	local -a ix=() bars=()
	for ((m = 0; m < ${#P_JOB[@]}; m++)); do
		[[ ${P_JOB[$m]} == "$j" ]] || continue
		((m == k)) && pos=$n
		ix+=("$m")
		n=$((n + 1))
	done
	((n > 1 && pos >= 0)) || return 0
	# The change against the snapshot before it (oldest first).
	if ((pos > 0)); then
		prev=${P_KB[${ix[pos - 1]}]}
		if [[ $prev =~ ^[0-9]+$ && ${P_KB[$k]} =~ ^[0-9]+$ ]] && ((prev > 0)); then
			a=$(((P_KB[k] - prev) * 1000 / prev))
			t="+"
			((a < 0)) && t="-" a=$((-a))
			det_field change "$t$((a / 10)).$((a % 10))% vs the one before"
		fi
	fi
	a=$((pos - 3))
	((a + 7 > n)) && a=$((n - 7))
	((a < 0)) && a=0
	b=$((a + 7))
	((b > n)) && b=$n
	for ((m = a; m < b; m++)); do
		c=""
		((ix[m] == k)) && c=a
		bk_snap_time "${P_PATH[${ix[m]}]##*/}" "${J_ID[$j]}"
		t=${BST:5:11} # MM-DD HH:MM
		kb_human "${P_KB[${ix[m]}]:--1}"
		bars+=("$t|${P_KB[${ix[m]}]:-0}|$KBH|$c")
	done
	det_sub "$((pos + 1)) of $n snapshots"
	det_bars 0 "${bars[@]}"
}

det_log() {
	local i=$1 code
	det_head "${G_ID[$i]}"
	case ${G_ST[$i]} in ok) code=g ;; warn | skipped) code=y ;; failed) code=r ;; *) code=d ;; esac
	det_state "$code" "${G_ST[$i]}"
	det_field when "${G_WHEN[$i]}"
	det_field job "${G_ID[$i]}"
	DL+=("")
	dl_wrap "$TX" "${G_MSG[$i]}"
	local k v
	for ((k = 0; k < ${#J_ID[@]}; k++)); do
		[[ ${J_ID[$k]} == "${G_ID[$i]}" && -n ${J_STRIP[$k]} ]] || continue
		DL+=("")
		v=${J_STRIP[$k]//[!g]/}
		det_strip "job runs" "${J_STRIP[$k]}" "${#v}/${#J_STRIP[$k]} ok"
		break
	done
	cta_mark
	dl_cta "$code" "${G_ST[$i]}" "read"
	dl_keys "v|whole log" "L|this job's log"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if [[ -n $JOBS_ERR ]]; then
		dl_wrap "$RE" "$JOBS_ERR"
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no backup jobs yet${R}")
		DL+=("")
		dl_wrap "$TX" "A job backs up a folder (tar.gz archives or rsync snapshots) or a database (postgres, mysql, sqlite, redis — also inside a docker container) into a folder, by hand or on a schedule, and keeps the newest few."
		DL+=("")
		dl_keys "i|new job" "E|edit jobs.conf"
		;;
	1)
		if ((${#J_ID[@]})); then
			DL+=("${DI}no snapshots of ${J_ID[$SJ]} yet${R}")
			DL+=("")
			dl_wrap "$TX" "Select a job on sheet 01 to see its snapshots here; Enter there runs it."
		else
			DL+=("${DI}no jobs yet${R}")
		fi
		;;
	2)
		DL+=("${DI}the log is empty${R}")
		DL+=("")
		dl_wrap "$TX" "Every run, verify and retention step is logged in ${BK_STATE##*/}/backup.log."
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
		if ((SJ != GI)); then
			SJ=$GI
			local k
			CNT[1]=0
			for ((k = 0; k < ${#P_JOB[@]}; k++)); do [[ ${P_JOB[$k]} == "$SJ" ]] && CNT[1]=$((CNT[1] + 1)); done
		fi
		det_job "$GI"
		;;
	1) det_snap "$GI" ;;
	2) det_log "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("i|new" "R|run+show" "t|schedule" "V|verify" "U|restore" "e|edit" "d|delete" "C|copy" "c|prune" "L|log" "v|view") ;;
	1) KK=("V|verify" "U|restore" "d|delete" "v|manifest" "c|prune") ;;
	2) KK=("v|whole log" "L|job log") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} running / warnings  ${R}${RE}●${R}${DI} failed  ○ never run${R}"
		ST_P="  ● ok  ● running / warnings  ● failed  ○ never run"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} verified  ${R}${RE}●${R}${DI} damaged  ○ unchecked${R}"
		ST_P="  ● verified  ● damaged  ○ unchecked"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} warning  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● ok  ● warning  ● failed"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	case $SHEET in
	0)
		for ((i = 0; i < ${#J_INST[@]}; i++)); do [[ ${J_INST[$i]} == on || ${J_INST[$i]} == stale ]] && n=$((n + 1)); done
		CNP="${COUNT} jobs  ·  ${n} scheduled"
		;;
	1) CNP="${J_ID[$SJ]:-no job}  ·  ${COUNT} snapshots" ;;
	*) CNP="${COUNT} entries" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	if ((! LOADED)); then
		H2P="reading…"
		H2="${DI}${H2P}${R}"
		return
	fi
	H2P="${#J_ID[@]} jobs"
	((${#J_ID[@]} == 1)) && H2P="1 job"
	case $SCHED_BE in
	crontab) H2P+="  ·  crontab" ;;
	schtasks) H2P+="  ·  Task Scheduler" ;;
	*) H2P+="  ·  no scheduler" ;;
	esac
	H2="${DI}${H2P}${R}"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading backup jobs…"
	else
		case $SHEET in
		0) EMSG="no jobs yet — i creates one" ;;
		1) EMSG="no snapshots of ${J_ID[$SJ]:-this job} yet" ;;
		*) EMSG="the log is empty" ;;
		esac
	fi
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local w tag tr
	SHOWN=""
	case $1 in
	bk_dk)
		shift
		SHOWN="docker "
		;;
	sc_cron_put) # tag schedule command
		SHOWN="crontab: add the line  $3 $4 # $2"
		return
		;;
	sc_win_put) # tag tr args...
		tag=$2
		tr=$3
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
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}3${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} refresh"
		""
		"${A}jobs${R}           ${B}Enter${R} run now ${DI}·${R} ${B}R${R} run with output ${DI}·${R} ${B}i${R} new"
		"               ${B}e${R} edit ${DI}·${R} ${B}E${R} edit jobs.conf ${DI}·${R} ${B}C${R} duplicate ${DI}·${R} ${B}d${R} delete"
		"               ${B}t${R} schedule on/off ${DI}·${R} ${B}T${R} confirm imported hooks"
		"               ${B}c${R} apply retention ${DI}·${R} ${B}L${R} log"
		"${A}snapshots${R}      ${B}Enter${R} contents ${DI}·${R} ${B}V${R} verify ${DI}·${R} ${B}U${R} restore ${DI}·${R} ${B}d${R} delete"
		"${A}log${R}            ${B}Enter${R} read ${DI}·${R} ${B}v${R} whole log"
		"${A}restores${R}       never write over the source without its path typed"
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
sel_job() { # -> JI (the job behind the selection: sheet 0 row, or SJ) ; 1 when none
	if ((SHEET == 0)); then
		sel_gi || return 1
		JI=$GI
	else
		((${#J_ID[@]})) || return 1
		JI=$SJ
	fi
	return 0
}

good_job() { # 0 when job JI is a valid line (toast otherwise)
	if [[ -n ${J_BAD[$JI]} ]]; then
		toast "${J_ID[$JI]:-line ${J_LINE[$JI]}}: ${J_BAD[$JI]} — E edits jobs.conf" "$YE"
		return 1
	fi
	return 0
}

hooks_ok() { # 0 when the hooks of job JI may run (toast otherwise)
	[[ -z ${J_UNC[$JI]} ]] && return 0
	toast "${J_ID[$JI]}: its imported hooks are not confirmed: T shows them" "$YE"
	return 1
}

run_args() { # -> RA (the flags every child run gets)
	RA=(--jobs "$BK_JOBS" --state "$BK_STATE")
}

do_run_bg() { # Enter on a job : run it behind the spinner
	action_busy && return
	sel_job || return
	good_job && hooks_ok || return
	if [[ -n ${J_PID[$JI]} ]]; then
		toast "${J_ID[$JI]} is already running (pid ${J_PID[$JI]})" "$YE"
		return
	fi
	run_args
	quick "backing up ${J_ID[$JI]}…" "${J_ID[$JI]} backed up" bash "$SELF_ABS" --run "${J_ID[$JI]}" "${RA[@]}"
}

do_run_open() { # R : run in the open terminal, with progress
	action_busy && return
	sel_job || return
	good_job && hooks_ok || return
	run_args
	term_open "Run — ${J_ID[$JI]}"
	if run_shown bash "$SELF_ABS" --run "${J_ID[$JI]}" -v "${RA[@]}"; then
		term_close "${J_ID[$JI]} backed up" "$GR"
	elif ((RC == 3)); then
		term_close "${J_ID[$JI]} is already running" "$YE"
	else
		term_close "${J_ID[$JI]}: backup failed (code $RC)" "$RE"
	fi
}

snap_sel() { # -> SP (snapshot path) and JI ; sheet 1 row or the job's newest
	local k
	SP=""
	if ((SHEET == 1)); then
		sel_gi || return 1
		SP=${P_PATH[$GI]}
		JI=${P_JOB[$GI]}
		return 0
	fi
	sel_job || return 1
	for ((k = ${#P_JOB[@]} - 1; k >= 0; k--)); do
		[[ ${P_JOB[$k]} == "$JI" ]] && SP=${P_PATH[$k]} && return 0
	done
	toast "${J_ID[$JI]} has no snapshots yet — Enter runs it" "$YE"
	return 1
}

do_verify() { # V
	action_busy && return
	((SHEET <= 1)) || {
		not_here V "verify works on jobs and snapshots"
		return
	}
	snap_sel || return
	good_job || return
	run_args
	GATE_READ=1 quick "verifying ${SP##*/}…" "${SP##*/} verified" bash "$SELF_ABS" --verify "${J_ID[$JI]}" "$SP" "${RA[@]}"
}

do_contents() { # Enter on a snapshot / v : the manifest (or the dump's table of contents)
	snap_sel || return
	if [[ ! -e $SP ]]; then
		toast "${SP##*/} is gone — r refreshes" "$YE"
		return
	fi
	term_open "Contents — ${SP##*/}"
	case $SP in
	*.dump)
		if command -v pg_restore >/dev/null 2>&1; then
			page pg_restore -l "$SP"
		else
			bk_dbsrc "${J_SRC[$JI]}" postgres
			if [[ -n $BD_DOCKER ]]; then page bk_dk exec -i "$BD_DOCKER" pg_restore -l <"$SP"; else page cat -- "$SP.manifest"; fi
		fi
		;;
	*) if [[ -r $SP.manifest ]]; then page cat -- "$SP.manifest"; else page ls -la -- "$SP"; fi ;;
	esac
	term_close
}

do_view() { # v
	case $SHEET in
	0)
		sel_job || return
		term_open "Job — ${J_ID[$JI]}"
		{
			printf '%s line %s:\n  %s\n\n' "${BK_JOBS##*/}" "${J_LINE[$JI]}" "${J_RAW[$JI]}"
			printf 'Log lines:\n'
			[[ -r $BK_STATE/backup.log ]] && grep -F "|${J_ID[$JI]}|" "$BK_STATE/backup.log"
		} >"${TMPDIR:-/tmp}/bk-view.$$"
		page cat -- "${TMPDIR:-/tmp}/bk-view.$$"
		rm -f -- "${TMPDIR:-/tmp}/bk-view.$$"
		term_close
		;;
	1) do_contents ;;
	2)
		[[ -r $BK_STATE/backup.log ]] || {
			toast "no log yet" "$YE"
			return
		}
		term_open "Log — $BK_STATE/backup.log"
		page_file "$BK_STATE/backup.log" end
		term_close
		;;
	esac
}

do_log() { # L : the selected job's log lines
	local id
	if ((SHEET == 2)); then
		sel_gi || return
		id=${G_ID[$GI]}
	else
		sel_job || return
		id=${J_ID[$JI]}
	fi
	[[ -r $BK_STATE/backup.log ]] || {
		toast "no log yet" "$YE"
		return
	}
	term_open "Log — $id"
	page grep -F "|$id|" "$BK_STATE/backup.log"
	term_close
}

do_trust() { # T : let the hooks run that came with an import
	action_busy && return
	((SHEET == 0)) || {
		not_here T "confirms imported hooks (jobs sheet)"
		return
	}
	bk_unc_load
	((UNC)) || {
		toast "no imported hooks wait for a yes" "$MU"
		return
	}
	term_open "Confirm imported hooks"
	bk_trust_show
	if ! confirm_yes "  Let these scripts run with their jobs from now on? [y/N] "; then
		term_close "not confirmed: these jobs do not run" "$YE"
	elif bk_trust_save; then
		start_scan
		term_close "hooks confirmed" "$GR"
	else term_close "$BR_MSG" "$YE"; fi
}

do_delete() { # d : a job (and maybe its snapshots) / a snapshot
	action_busy && return
	local a id n tot
	case $SHEET in
	0)
		sel_job || return
		id=${J_ID[$JI]}
		[[ -n ${J_PID[$JI]} ]] && {
			toast "$id is running — wait for it to finish" "$YE"
			return
		}
		term_open "Delete job — ${id:-line ${J_LINE[$JI]}}"
		printf '  %s\n\n' "${J_RAW[$JI]}"
		if ! { confirm_yes "  Remove this job from ${BK_JOBS##*/}? [y/N] " && gate "remove job ${id:-line ${J_LINE[$JI]}} from $BK_JOBS"; }; then
			term_close "delete cancelled"
			return
		fi
		if ! bk_write_jobs del "${J_LINE[$JI]}" "" "${J_RAW[$JI]}"; then
			printf '  %s%s%s\n' "$RE" "${BW_ERR:-could not write ${BK_JOBS}}" "$R"
			term_close "nothing deleted" "$RE"
			return
		fi
		printf '  %s✔ removed from %s%s\n' "$GR" "$BK_JOBS" "$R"
		if [[ ${J_INST[$JI]} == on || ${J_INST[$JI]} == stale ]] && declare -F sc_remove >/dev/null; then
			run_shown sc_remove "$BK_TAG-$id"
			rm -f -- "$BK_STATE/sched-$id.sh"
		fi
		if [[ -z ${J_BAD[$JI]} ]]; then
			bk_snaps "$id" "${J_DEST[$JI]}"
			n=${#BS[@]}
			if ((n > 0)); then
				kb_human "${J_TOT[$JI]}"
				printf '\n  It has %s snapshot(s) (%s) in %s.\n' "$n" "$KBH" "${J_DEST[$JI]}"
				ask a "  Type the job id to delete them too (empty keeps them): "
				if [[ $a == "$id" ]]; then
					for a in "${BS[@]}"; do rm -rf -- "$a" "$a.manifest"; done
					printf '  %s✔ %s snapshot(s) deleted%s\n' "$GR" "$n" "$R"
					bk_stamp
					bk_log "$id" deleted "job and $n snapshot(s) deleted"
				else
					printf '  snapshots kept.\n'
				fi
			fi
		fi
		rm -f -- "$BK_STATE/$id.last"
		term_close "$id deleted" "$GR"
		;;
	1)
		snap_sel || return
		term_open "Delete snapshot — ${SP##*/}"
		printf '  %s\n  %s.manifest\n\n' "$SP" "$SP"
		if ! { confirm_yes "  Delete this snapshot? [y/N] " && gate "rm -rf $SP"; }; then
			term_close "delete cancelled"
			return
		fi
		if rm -rf -- "$SP" "$SP.manifest"; then
			act_log 0 "rm -rf $SP"
			bk_stamp
			bk_log "${J_ID[$JI]}" deleted "${SP##*/} deleted by hand"
			term_close "${SP##*/} deleted" "$GR"
		else
			act_log 1 "rm -rf $SP"
			term_close "could not delete ${SP##*/}" "$RE"
		fi
		;;
	*) not_here d "delete works on jobs and snapshots" ;;
	esac
}

do_prune() { # c : apply retention now
	action_busy && return
	((SHEET <= 1)) || {
		not_here c "retention works on jobs and snapshots"
		return
	}
	sel_job || return
	good_job || return
	local id=${J_ID[$JI]} e
	bk_retain "$id" "${J_DEST[$JI]}" "${J_KEEP[$JI]}"
	if ((${#BRM[@]} == 0)); then
		if [[ ${J_KEEP[$JI]} == 0 ]]; then toast "$id keeps every snapshot (keep 0)"; else toast "$id has ${J_NSNAP[$JI]} snapshot(s), keep ${J_KEEP[$JI]} — nothing to remove" "$GR"; fi
		return
	fi
	term_open "Retention — $id (keep ${J_KEEP[$JI]})"
	printf '  These %s snapshot(s) are older than the newest %s:\n\n' "${#BRM[@]}" "${J_KEEP[$JI]}"
	for e in "${BRM[@]}"; do printf '    %s\n' "${e##*/}"; done | act_list
	printf '\n'
	if ! { confirm_yes "  Delete them? [y/N] " && gate "delete ${#BRM[@]} old snapshot(s) of $id"; }; then
		term_close "nothing removed"
		return
	fi
	for e in "${BRM[@]}"; do rm -rf -- "$e" "$e.manifest"; done
	bk_stamp
	bk_log "$id" retain "removed ${#BRM[@]} old snapshot(s), keep ${J_KEEP[$JI]}"
	term_close "removed ${#BRM[@]} old snapshot(s)" "$GR"
}

# --- Scheduling ---------------------------------------------------------------
sched_install() { # job index -> 0 installed ; prints what it does
	local i=$1 id=${J_ID[$1]} expr=${J_SCHED[$1]} a
	if ! declare -F sc_cmd >/dev/null; then
		printf '  %slib/sched.sh is missing — cannot schedule from a lone copy.%s\n' "$RE" "$R"
		return 1
	fi
	gate "schedule $id ($expr)" || return 1
	sc_backend
	local -a extra=()
	[[ $BK_JOBS != "$SCRIPT_DIR/jobs.conf" ]] && extra+=(--jobs "$BK_JOBS")
	[[ $BK_STATE != "$SCRIPT_DIR/state" ]] && extra+=(--state "$BK_STATE")
	sc_cmd "$SELF_ABS" --run "$id" ${extra[@]+"${extra[@]}"}
	case $SC_BE in
	crontab)
		bk_cparse "$expr" || return 1
		[[ $expr == @* ]] || expr=$BC_EXPR
		run_shown sc_cron_put "$BK_TAG-$id" "$expr" "$SC_CRON >/dev/null 2>&1"
		;;
	schtasks)
		if ! sc_win_sched "$expr"; then
			printf '  %s%s%s\n' "$YE" "$SC_WERR" "$R"
			return 1
		fi
		# Task Scheduler refuses a /TR longer than 261 characters: long
		# --jobs / --state paths go into a launcher script in the state dir.
		if ! sc_win_tr "$BK_STATE/sched-$id.sh" "written by the backup tool for its Task Scheduler entry" \
			"$SELF_ABS" --run "$id" ${extra[@]+"${extra[@]}"}; then
			if [[ -n $SC_LAUNCHER ]]; then
				printf '  %sthe state folder path is too long for Task Scheduler (261 characters)%s\n' "$RE" "$R"
			else
				printf '  %scould not write the launcher in %s%s\n' "$RE" "$BK_STATE" "$R"
			fi
			return 1
		fi
		[[ -n $SC_LAUNCHER ]] &&
			printf '  %s(command too long for Task Scheduler — using %s)%s\n' "$DI" "$SC_LAUNCHER" "$R"
		run_shown sc_win_put "$BK_TAG-$id" "$SC_WIN" "${SC_WARGS[@]}"
		;;
	*)
		printf '  %sno scheduler on this host (no crontab, no schtasks).%s\n' "$RE" "$R"
		return 1
		;;
	esac
}

preview_sched() { # expr : words + next 3 runs
	local now k y mo d h mi
	bk_cwords "$1"
	printf '  %s%s%s\n' "$B" "$BCW" "$R"
	[[ $1 == manual ]] && return 0
	bk_cparse "$1" || return 1
	now=$(date '+%Y %m %d %H %M')
	read -r y mo d h mi <<<"$now"
	for ((k = 0; k < 3; k++)); do
		bk_cnext "$y $mo $d $h $mi" || break
		printf '    next: %s\n' "$BC_NEXT"
		read -r y mo d h mi <<<"${BC_NEXT//[-:]/ }"
	done
	if bk_win && ! sc_win_sched "$1"; then
		printf '  %sTask Scheduler cannot run this: %s%s\n' "$YE" "$SC_WERR" "$R"
		return 1
	fi
	return 0
}

# The schedule fields of a form, shared by the job form and t on a manual job.
# The caller owns sk sn sf sd sm st sx and NOWP ("Y M D h m").
sched_fields() { # current schedule
	local a="manual|every N hours|daily|weekdays|weekly|monthly|cron expression" k="cron expression"
	[[ $1 == manual ]] && k=manual
	SF_LAST="-"
	form_add sk schedule pick "$k" "" "$a"
	form_add sn "every (hours)" text 6 "1-23"
	form_add sf "first run at" text 00:00 "HH:MM"
	form_add sd day pick sun "" "mon|tue|wed|thu|fri|sat|sun"
	form_add sm "day of month" text 1 "1-31; months without that day are skipped"
	form_add st at text 02:30 "HH:MM"
	form_add sx expression text "${1/manual/30 2 * * *}" "minute hour day-of-month month day-of-week, or @daily / @weekly"
}

sched_hm() { # var text : HH:MM -> "M H" ; 1 when invalid
	local re='^([01]?[0-9]|2[0-3]):([0-5][0-9])$'
	[[ $2 =~ $re ]] && printf -v "$1" '%s %s' "$((10#${BASH_REMATCH[2]}))" "$((10#${BASH_REMATCH[1]}))"
}

sched_read() { # the fields -> SCHED ; 1 + SF_BAD / SF_WHY, the field to blame
	local mh m h
	SCHED="" SF_BAD="" SF_WHY=""
	case $sk in
	manual)
		SCHED=manual
		return 0
		;;
	"every N hours")
		if [[ ! $sn =~ ^[0-9]{1,2}$ ]] || ((10#$sn < 1 || 10#$sn > 23)); then
			SF_BAD=sn SF_WHY="a number of hours from 1 to 23"
		elif ! sched_hm mh "$sf"; then
			SF_BAD=sf SF_WHY="\"$sf\" is not a time (HH:MM)"
		else
			m=${mh% *} h=${mh#* }
			SCHED="$m $h-23/$((10#$sn)) * * *"
			((10#$sn == 1)) && SCHED="$m * * * *"
		fi
		;;
	"cron expression") SCHED=$sx ;;
	*)
		if ! sched_hm mh "$st"; then
			SF_BAD=st SF_WHY="\"$st\" is not a time (HH:MM)"
		else
			case $sk in
			daily) SCHED="$mh * * *" ;;
			weekdays) SCHED="$mh * * 1-5" ;;
			weekly) ce_num "$sd" dow && SCHED="$mh * * $((CE_N % 7))" ;;
			monthly)
				if [[ $sm =~ ^[0-9]{1,2}$ ]] && ((10#$sm >= 1 && 10#$sm <= 31)); then
					SCHED="$mh $((10#$sm)) * *"
				else
					SF_BAD=sm SF_WHY="a day from 1 to 31"
				fi
				;;
			esac
		fi
		;;
	esac
	[[ -z $SF_BAD ]] || return 1
	if ! bk_cparse "$SCHED"; then
		SF_BAD=sx SF_WHY=$BC_ERR
	elif bk_win && ! sc_win_sched "$SCHED"; then
		SF_BAD=sx SF_WHY=$SC_WERR
		[[ $sk == "cron expression" ]] || SF_BAD=sk
	fi
	[[ -z $SF_BAD ]]
}

SF_LAST="" SF_BAD="" SF_WHY=""
sched_live() { # form hook: only the fields in use, and the next runs
	local f k y mo d h mi
	for f in sn sf sd sm st sx; do form_off "$f" 1; done
	case $sk in
	"every N hours") form_off sn 0 && form_off sf 0 ;;
	daily | weekdays) form_off st 0 ;;
	weekly) form_off sd 0 && form_off st 0 ;;
	monthly) form_off sm 0 && form_off st 0 ;;
	"cron expression") form_off sx 0 ;;
	esac
	sched_read
	[[ $SCHED$SF_WHY == "$SF_LAST" ]] && return 0
	SF_LAST=$SCHED$SF_WHY
	FORM_NOTES=()
	if [[ -n $SF_BAD ]]; then
		form_note "$SF_WHY"
		return 0
	fi
	bk_cwords "$SCHED"
	form_note "$BCW"
	[[ $SCHED == manual ]] && return 0
	read -r y mo d h mi <<<"$NOWP"
	for ((k = 0; k < 3; k++)); do
		bk_cnext "$y $mo $d $h $mi" || break
		form_note "next: $BC_NEXT"
		read -r y mo d h mi <<<"${BC_NEXT//[-:]/ }"
	done
}

sched_check() { # form check
	sched_read && return 0
	form_bad "$SF_BAD" "$SF_WHY"
	return 1
}

pick_sched() { # -> SCHED ; 1 when cancelled or left on manual
	local sk sn sf sd sm st sx NOWP
	NOWP=$(date '+%Y %m %d %H %M')
	form_new
	sched_fields manual
	form_run Schedule sched_check sched_live && [[ $SCHED != manual ]]
}

do_schedule() { # t : scheduler entry on/off
	action_busy && return
	((SHEET == 0)) || {
		not_here t "schedule works on jobs"
		return
	}
	sel_job || return
	good_job || return
	local id=${J_ID[$JI]}
	if ! declare -F sc_remove >/dev/null; then
		toast "lib/sched.sh is missing — cannot schedule from a lone copy" "$RE"
		return
	fi
	case ${J_INST[$JI]} in
	on)
		term_open "Unschedule — $id"
		if run_shown sc_remove "$BK_TAG-$id" && [[ -z $GATE ]]; then
			rm -f -- "$BK_STATE/sched-$id.sh"
			term_close "$id: schedule removed (the job stays)" "$GR"
		else
			term_close "could not remove the schedule" "$RE"
		fi
		return
		;;
	na)
		toast "no scheduler on this host (no crontab, no schtasks)" "$YE"
		return
		;;
	esac
	term_open "Schedule — $id"
	if [[ ${J_INST[$JI]} == stale ]]; then
		printf '  The installed entry runs "%s", the job says "%s" — reinstalling.\n\n' "${J_ISCHED[$JI]}" "${J_SCHED[$JI]}"
	fi
	if [[ ${J_SCHED[$JI]} == manual ]]; then
		pick_sched || {
			term_close "nothing scheduled"
			return
		}
		bk_line_of "$id" "${J_TYPE[$JI]}" "${J_SRC[$JI]}" "${J_DEST[$JI]}" "$SCHED" "${J_KEEP[$JI]}" "${J_EXCL[$JI]}" "${J_OPT[$JI]}"
		if ! bk_write_jobs set "${J_LINE[$JI]}" "$BL" "${J_RAW[$JI]}"; then
			printf '  %s%s%s\n' "$RE" "${BW_ERR:-could not write $BK_JOBS}" "$R"
			term_close "nothing scheduled" "$RE"
			return
		fi
		J_SCHED[JI]=$SCHED
		J_RAW[JI]=$BL
	else
		preview_sched "${J_SCHED[$JI]}"
		printf '\n'
	fi
	if sched_install "$JI"; then
		sc_where "$BK_TAG-$id"
		printf '  %sinstalled: %s%s\n' "$GR" "$SC_WHERE" "$R"
		bk_win || printf '  %scron runs it with a minimal PATH; the runner adds the usual folders itself.%s\n' "$DI" "$R"
		term_close "$id scheduled" "$GR"
	else
		term_close "$id: not scheduled" "$RE"
	fi
}

# --- New / edit / duplicate -------------------------------------------------------
docker_dbs() { # type -> DKDB, running containers that look like that database (docker is asked once)
	local line n img pat
	DKDB=""
	case $1 in postgres) pat='postgres|postgis|timescale' ;; mysql) pat='mysql|mariadb|percona' ;; redis) pat='redis|valkey|keydb' ;; *) return 0 ;; esac
	if [[ $DKPS == "?" ]]; then
		DKPS=""
		command -v docker >/dev/null 2>&1 && DKPS=$(bk_dk ps --format '{{.Names}}|{{.Image}}' 2>/dev/null)
	fi
	while IFS='|' read -r n img; do
		[[ -n $n && $img =~ $pat ]] && DKDB+="${DKDB:+, }docker:$n"
	done <<<"$DKPS"
}

job_live() { # form hook: the fields of this type and schedule
	local f
	for f in w_dir w_file w_db w_redis excl mode lvl user mf pre post; do form_off "$f" 1; done
	case $type in
	folder)
		form_off w_dir 0
		form_off excl 0
		form_off mode 0
		;;
	sqlite) form_off w_file 0 ;;
	redis) form_off w_redis 0 ;;
	*) form_off w_db 0 ;;
	esac
	if [[ $adv == y ]]; then
		for f in mf pre post; do form_off "$f" 0; done
		[[ $type != postgres && ($type != folder || $mode != rsync) ]] && form_off lvl 0
		case $type in postgres | mysql) form_off user 0 ;; esac
	fi
	[[ $type == "$JT_LAST" ]] || SF_LAST="-"
	JT_LAST=$type
	f=$SF_LAST
	sched_live
	[[ $SF_LAST == "$f" ]] && return 0
	docker_dbs "$type"
	[[ -z $DKDB ]] || form_note "running here: $DKDB"
}

job_check() { # form check -> src, dst (absolute), SCHED, pre, post
	local v
	if [[ -z $jid ]]; then
		bk_ok_id "$id" || {
			form_bad id "letters, digits, . _ - (40 at most), starting with a letter or digit"
			return 1
		}
		bk_find "$id" && {
			form_bad id "$id exists already"
			return 1
		}
	fi
	case $type in
	folder)
		v=w_dir
		bk_abs "$w_dir"
		src=$BA
		[[ -n $src && -e $src ]] || {
			form_bad "$v" "${src:-the folder} does not exist"
			return 1
		}
		[[ $src == / ]] && {
			form_bad "$v" "the whole filesystem is not a job for tar — pick a folder"
			return 1
		}
		;;
	sqlite)
		v=w_file
		bk_abs "$w_file"
		src=$BA
		[[ -f $src ]] || {
			form_bad "$v" "${src:-the path} is not a file"
			return 1
		}
		;;
	redis) v=w_redis src=${w_redis:-127.0.0.1:6379} ;;
	*)
		v=w_db src=$w_db
		bk_dbsrc "$src" "$type"
		[[ $BD_DB =~ ^[A-Za-z0-9_.$-]+$ ]] || {
			form_bad "$v" "name the database (…/dbname)"
			return 1
		}
		;;
	esac
	[[ $src == *"|"* || $src == *";"* ]] && {
		form_bad "$v" "| and ; cannot appear in a source"
		return 1
	}
	bk_abs "${dest:-$HOME/backups/$id}"
	dst=$BA
	[[ $dst == *"|"* || $dst == *"'"* ]] && {
		form_bad dest "| and quotes cannot appear in the destination"
		return 1
	}
	if [[ $type == folder && -d $src && ($dst == "$src" || $dst == "$src"/*) ]]; then
		form_bad dest "inside the folder being backed up — every run would copy the old snapshots"
		return 1
	fi
	sched_check || return 1
	[[ $keep =~ ^[0-9]+$ ]] || {
		form_bad keep "a number, please"
		return 1
	}
	# What a hidden field holds is not the user's answer: closed options keep
	# the values the job came with, and a type drops what it has no use for.
	[[ $adv == y ]] || lvl=$o_lvl user=$o_user mf=$o_mf pre=$o_pre post=$o_post
	case $type in postgres | mysql) ;; *) user="" ;; esac
	[[ $type == postgres || ($type == folder && $mode == rsync) ]] && lvl=""
	[[ $adv == y ]] || return 0
	[[ -z $lvl || $lvl =~ ^[1-9]$ ]] || {
		form_bad lvl "a level from 1 to 9"
		return 1
	}
	[[ -z $mf || $mf =~ ^[0-9]+$ ]] || {
		form_bad mf "a number of MB"
		return 1
	}
	for v in user pre post; do
		[[ ${!v} == *"|"* || ${!v} == *";"* ]] && {
			form_bad "$v" "| and ; cannot appear here"
			return 1
		}
	done
	return 0
}

job_wizard() { # new|edit|dup id type src dest sched keep excl opt -> WL (the new line) ; 1 = cancelled
	local jid=$2 id=$2 type=${3:-folder} src=$4 dest=$5 keep=${7:-7} excl=$8 opt=$9 dst=""
	local w_dir=$HOME/Documents w_file="" w_db="" w_redis=127.0.0.1:6379 mode="" mch="tar.gz" lvl="" pre="" post="" user="" mf="" adv
	local sk sn sf sd sm st sx NOWP JT_LAST="-" DKPS="?" DKDB=""
	NOWP=$(date '+%Y %m %d %H %M')
	if [[ -n $src ]]; then
		case $type in folder) w_dir=$src ;; sqlite) w_file=$src ;; redis) w_redis=$src ;; *) w_db=$src ;; esac
	fi
	[[ $1 == new ]] && excl="node_modules;.cache;__pycache__;*.tmp"
	bk_opt "$opt" mode && mode=$BO
	bk_opt "$opt" level && lvl=$BO
	bk_opt "$opt" pre && pre=$BO
	bk_opt "$opt" post && post=$BO
	bk_opt "$opt" user && user=$BO
	bk_opt "$opt" min_free && mf=$BO
	[[ $mode == rsync ]] || command -v rsync >/dev/null 2>&1 && mch="tar.gz|rsync"
	local o_lvl=$lvl o_user=$user o_mf=$mf o_pre=$pre o_post=$post
	form_new
	[[ -n $jid ]] || form_add id "job id" text "" "e.g. home-docs, shop-db"
	form_add type type pick "$type" "" "folder|postgres|mysql|sqlite|redis"
	form_add w_dir folder text "$w_dir" "the folder to back up"
	form_add w_file "database file" text "$w_file"
	form_add w_db database text "$w_db" "dbname, [user@]host[:port]/dbname or docker:CONTAINER/dbname"
	form_add w_redis server text "$w_redis" "host[:port] or docker:CONTAINER"
	form_add dest "save to" text "$dest" "empty = ~/backups/<job id>"
	form_add excl exclude text "$excl" "names or patterns separated by ; — empty = nothing"
	form_add mode "save as" pick "${mode:-tar.gz}" "tar.gz archives, or rsync snapshots with hard links" "$mch"
	form_add keep keep text "$keep" "how many snapshots; 0 = all"
	sched_fields "${6:-manual}"
	form_add adv "more options" yn n "compression, hooks, database user, free-space margin"
	form_add lvl "gzip level" text "${lvl:-6}" "1-9"
	form_add user "database user" text "$user" "empty = the default"
	form_add mf "keep free (MB)" text "${mf:-$BK_MINFREE_MB}" "a run stops when less would stay free"
	form_add pre "run before" text "$pre" "a script; empty = none"
	form_add post "run after" text "$post" "a script, gets: id snapshot; empty = none"
	form_run Continue job_check job_live || return 1
	if [[ $type == folder ]]; then
		excl=${excl//|/}
		[[ $mode == rsync ]] || mode=""
		[[ $mode == rsync ]] && ! command -v rsync >/dev/null 2>&1 &&
			printf '  %srsync is not installed here: mode=rsync runs will fail%s\n' "$YE" "$R"
	else
		excl="" mode=""
	fi
	if [[ $adv == y && -n $pre ]]; then
		bk_abs "$pre"
		pre=$BA
	fi
	if [[ $adv == y && -n $post ]]; then
		bk_abs "$post"
		post=$BA
	fi
	bk_free "$dst"
	if [[ -n $BFREE ]]; then
		bk_kbh "$BFREE"
		printf '  %s%s free in %s%s\n' "$DI" "$BKH" "$dst" "$R"
	fi
	opt=""
	[[ -n $mode ]] && opt+=";mode=$mode"
	[[ -n $lvl && $lvl != 6 ]] && opt+=";level=$lvl"
	[[ -n $user ]] && opt+=";user=$user"
	[[ -n $mf && $mf != "$BK_MINFREE_MB" ]] && opt+=";min_free=$mf"
	[[ -n $pre ]] && opt+=";pre=$pre"
	[[ -n $post ]] && opt+=";post=$post"
	opt=${opt#;}
	opt=${opt//|/}
	bk_line_of "$id" "$type" "$src" "$dst" "$SCHED" "$keep" "$excl" "$opt"
	bk_parse_line "$BL" || {
		printf '\n  %s%s%s\n' "$RE" "$BJ_BAD" "$R"
		return 1
	}
	WL=$BL
	WID=$id
	printf '\n  %s%s%s\n\n' "$B" "$WL" "$R"
	return 0
}

do_new() { # i
	action_busy && return
	term_open "New backup job"
	if ! job_wizard new "" folder "" "" manual 7 "" ""; then
		term_close "new job cancelled"
		return
	fi
	local inst=off
	[[ $SCHED_BE == none ]] && inst=na
	after_save add "" "" "" "$inst"
}

do_edit() { # e
	action_busy && return
	((SHEET == 0)) || {
		not_here e "edit works on jobs (E edits jobs.conf)"
		return
	}
	sel_job || return
	if [[ -n ${J_BAD[$JI]} ]]; then
		do_raw
		return
	fi
	local i=$JI
	term_open "Edit job — ${J_ID[$i]}"
	if ! job_wizard edit "${J_ID[$i]}" "${J_TYPE[$i]}" "${J_SRC[$i]}" "${J_DEST[$i]}" "${J_SCHED[$i]}" \
		"${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}"; then
		term_close "edit cancelled"
		return
	fi
	if [[ $WL == "${J_RAW[$i]}" ]]; then
		term_close "${J_ID[$i]} unchanged"
		return
	fi
	after_save set "${J_LINE[$i]}" "${J_RAW[$i]}" "${J_SCHED[$i]}" "${J_INST[$i]}"
}

do_dup() { # C
	action_busy && return
	((SHEET == 0)) || {
		not_here C "duplicate works on jobs"
		return
	}
	sel_job || return
	good_job || return
	local i=$JI
	term_open "Duplicate job — ${J_ID[$i]}"
	if ! job_wizard dup "" "${J_TYPE[$i]}" "${J_SRC[$i]}" "" "${J_SCHED[$i]}" \
		"${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}"; then
		term_close "duplicate cancelled"
		return
	fi
	local inst=off
	[[ $SCHED_BE == none ]] && inst=na
	after_save add "" "" "" "$inst"
}

after_save() { # op line old-raw old-sched old-inst : write WL, then schedule / run offers
	local op=$1 a sched
	if ! confirm_yes "  Save this job? [y/N] "; then
		printf '  cancelled — nothing written.\n'
		term_close "nothing saved"
		return
	fi
	if ! bk_write_jobs "$op" "$2" "$WL" "$3"; then
		printf '  %s%s%s\n' "$RE" "${BW_ERR:-could not write $BK_JOBS}" "$R"
		term_close "nothing saved" "$RE"
		return
	fi
	printf '  %s✔ saved to %s%s\n' "$GR" "$BK_JOBS" "$R"
	bk_load
	bk_find "$WID" || {
		term_close "$WID saved" "$GR"
		return
	}
	sched=${J_SCHED[$BI]}
	J_INST[BI]=$5
	if [[ $5 == on || $5 == stale ]]; then
		if [[ $sched == manual ]]; then
			run_shown sc_remove "$BK_TAG-$WID"
		elif [[ $sched != "$4" || $5 == stale ]]; then
			printf '  The schedule changed — updating the installed entry.\n'
			sched_install "$BI"
		fi
	elif [[ $sched != manual && $5 != na ]]; then
		ask a "  Install the schedule now? [Y/n] "
		[[ $a == [nN]* ]] || sched_install "$BI"
	fi
	if [[ $op == add ]]; then
		ask a "  Run it once now? [y/N] "
		if [[ $a == [yY]* ]]; then
			run_args
			run_shown bash "$SELF_ABS" --run "$WID" -v "${RA[@]}"
		fi
	fi
	term_close "$WID saved" "$GR"
}

do_raw() { # E : jobs.conf in the editor
	action_busy && return
	term_open "Edit — $BK_JOBS"
	gate "edit $BK_JOBS" || {
		term_close
		return
	}
	if [[ ! -e $BK_JOBS ]]; then
		printf '%s\n' "$BK_HEADER" >"$BK_JOBS" || {
			term_close "cannot create $BK_JOBS" "$RE"
			return
		}
	fi
	edit_file "$BK_JOBS"
	case $? in
	1)
		term_close "jobs.conf unchanged"
		return
		;;
	2)
		term_close "jobs.conf is not writable" "$RE"
		return
		;;
	esac
	local i bad=0
	bk_load
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		if [[ -n ${J_BAD[$i]} ]]; then
			printf '  %sline %s: %s%s\n' "$YE" "${J_LINE[$i]}" "${J_BAD[$i]}" "$R"
			bad=$((bad + 1))
		fi
	done
	if ((bad)); then
		term_close "jobs.conf saved — $bad bad line(s) (shown in coral)" "$YE"
	else
		term_close "jobs.conf saved — ${#J_ID[@]} job(s), all valid" "$GR"
	fi
}

# --- Restore ------------------------------------------------------------------------
inside() { # a b : 0 when a is b or inside b
	bk_inside "$1" "$2"
}

guard_source() { # target source : 0 when allowed (the user typed the source path when needed)
	local a
	if inside "$1" "$2" || inside "$2" "$1"; then
		printf '\n  %sThis writes into the original %s.%s\n' "$YE" "$2" "$R"
		ask a "  Type that path exactly to restore over it (empty cancels): "
		[[ $a == "$2" ]] && return 0
		return 1
	fi
	return 0
}

restore_folder() { # snapshot job-index
	local sp=$1 i=$2 what pat tgt a n=0 list member
	bk_snap_time "${sp##*/}" "${J_ID[$i]}"
	local def="${J_DEST[$i]}/restore-${J_ID[$i]}-${sp##*"${J_ID[$i]}-"}"
	def=${def%.tar.gz}
	ask what "  restore (a)ll, or (f)iles matching a pattern " a
	list="${TMPDIR:-/tmp}/bk-restore.$$"
	: >"$list"
	if [[ $what == [fF]* ]]; then
		ask pat "  pattern (glob on the stored path, e.g. */config/*.yml or *report*) "
		[[ -n $pat ]] || return 1
		if [[ -r $sp.manifest ]]; then
			local body=0
			while IFS= read -r member; do
				if ((! body)); then
					[[ $member == -- ]] && body=1
					continue
				fi
				[[ -n $member && $member != */ ]] || continue
				# shellcheck disable=SC2053
				[[ $member == $pat || ${member##*/} == $pat ]] && printf '%s\n' "$member" >>"$list" && n=$((n + 1))
			done <"$sp.manifest"
		fi
		if ((n == 0)); then
			printf '  %snothing in the snapshot matches %s%s\n' "$YE" "$pat" "$R"
			rm -f -- "$list"
			return 1
		fi
		printf '\n  %s match(es):\n' "$n"
		head -n 15 "$list" | sed 's/^/    /'
		((n > 15)) && printf '    … and %s more\n' $((n - 15))
		printf '\n'
	fi
	ask tgt "  restore into " "$def"
	bk_abs "$tgt"
	tgt=$BA
	guard_source "$tgt" "${J_SRC[$i]}" || {
		rm -f -- "$list"
		return 1
	}
	if [[ -d $tgt ]] && [[ -n $(ls -A -- "$tgt" 2>/dev/null) ]]; then
		if ! confirm_yes "  $tgt is not empty — files with the same names are overwritten. Go on? [y/N] "; then
			rm -f -- "$list"
			return 1
		fi
	fi
	gate "restore ${sp##*/} into $tgt" || {
		rm -f -- "$list"
		return 1
	}
	mkdir -p -- "$tgt" || {
		rm -f -- "$list"
		return 1
	}
	if [[ -d $sp ]]; then
		if [[ $what == [fF]* ]]; then
			local ok=0
			while IFS= read -r member; do
				mkdir -p -- "$tgt/$(dirname -- "$member")" && cp -p -- "$sp/$member" "$tgt/$member" && ok=$((ok + 1))
			done <"$list"
			printf '  %s✔ %s file(s) copied to %s%s\n' "$GR" "$ok" "$tgt" "$R"
		else
			run_shown cp -Rp -- "$sp/." "$tgt/" || {
				rm -f -- "$list"
				return 2
			}
		fi
	else
		printf '  %s$ gzip -dc %s | tar -xf - -C %s%s\n\n' "$DI" "$sp" "$tgt" "$R"
		if [[ $what == [fF]* ]]; then
			gzip -dc "$sp" | tar -xf - -C "$tgt" -T "$list"
		else
			gzip -dc "$sp" | tar -xf - -C "$tgt"
		fi
		local rc=$?
		if ((rc)); then
			printf '  %s✖ tar exited with %s%s\n' "$RE" "$rc" "$R"
			rm -f -- "$list"
			return 2
		fi
		printf '  %s✔ restored into %s%s\n' "$GR" "$tgt" "$R"
	fi
	rm -f -- "$list"
	RESTORED=$tgt
	return 0
}

restore_db() { # snapshot job-index
	local sp=$1 i=$2 type=${J_TYPE[$2]} tgt a rc user
	case $type in
	sqlite | redis)
		local ext=sqlite
		[[ $type == redis ]] && ext=rdb
		ask tgt "  write the $ext file to " "${J_DEST[$i]}/restore-${J_ID[$i]}.$ext"
		bk_abs "$tgt"
		tgt=$BA
		if [[ -e $tgt ]]; then
			printf '\n  %s%s exists.%s\n' "$YE" "$tgt" "$R"
			ask a "  Type the path to overwrite it (empty cancels): "
			[[ $a == "$tgt" ]] || return 1
		fi
		[[ $type == sqlite ]] && { guard_source "$tgt" "${J_SRC[$i]}" || return 1; }
		gate "write $tgt from ${sp##*/}" || return 1
		gzip -dc "$sp" >"$tgt" || return 2
		printf '  %s✔ %s written%s\n' "$GR" "$tgt" "$R"
		[[ $type == redis ]] && printf '  %sTo load it: stop redis, replace its dump.rdb (CONFIG GET dir) with this file, start redis.%s\n' "$DI" "$R"
		RESTORED=$tgt
		return 0
		;;
	esac
	bk_dbsrc "${J_SRC[$i]}" "$type"
	bk_opt "${J_OPT[$i]}" user && BD_USER=$BO
	ask tgt "  restore into database " "${BD_DB}_restore"
	[[ $tgt =~ ^[A-Za-z0-9_]+$ ]] || {
		printf '  %sdatabase names here: letters, digits, _%s\n' "$YE" "$R"
		return 1
	}
	if [[ $tgt == "$BD_DB" ]]; then
		printf '\n  %sThis replaces objects in the live database %s.%s\n' "$YE" "$BD_DB" "$R"
		ask a "  Type the database name to confirm (empty cancels): "
		[[ $a == "$BD_DB" ]] || return 1
	fi
	gate "restore ${sp##*/} into database $tgt" || return 1
	if [[ $type == postgres ]]; then
		user=${BD_USER:-postgres}
		if [[ -n $BD_DOCKER ]]; then
			run_shown bk_dk exec "$BD_DOCKER" createdb -U "$user" "$tgt" ||
				printf '  %s(createdb failed — the database may exist; restoring into it)%s\n' "$DI" "$R"
			printf '  %s$ docker exec -i %s pg_restore -U %s -d %s --no-owner --clean --if-exists < %s%s\n\n' "$DI" "$BD_DOCKER" "$user" "$tgt" "${sp##*/}" "$R"
			bk_dk exec -i "$BD_DOCKER" pg_restore -U "$user" -d "$tgt" --no-owner --clean --if-exists <"$sp"
			rc=$?
		else
			local -a c=()
			[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && c+=(-p "$BD_PORT")
			[[ -n $BD_USER ]] && c+=(-U "$BD_USER")
			run_shown createdb ${c[@]+"${c[@]}"} "$tgt" || printf '  %s(createdb failed — restoring into the existing database)%s\n' "$DI" "$R"
			run_shown pg_restore ${c[@]+"${c[@]}"} -d "$tgt" --no-owner --clean --if-exists "$sp"
			rc=$?
		fi
	else
		user=${BD_USER:-root}
		if [[ -n $BD_DOCKER ]]; then
			local sh='U=$1; shift; if [ "$U" = root ]; then P="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}"; else P="${MYSQL_PASSWORD:-$MARIADB_PASSWORD}"; fi; C=$(command -v mysql || command -v mariadb); MYSQL_PWD="$P" exec "$C" -u"$U" "$@"'
			printf '  %s$ docker exec %s mysql -e "CREATE DATABASE IF NOT EXISTS `%s`"%s\n' "$DI" "$BD_DOCKER" "$tgt" "$R"
			bk_dk exec "$BD_DOCKER" sh -c "$sh" sh "$user" -e "CREATE DATABASE IF NOT EXISTS \`$tgt\`" || return 2
			printf '  %s$ gzip -dc %s | docker exec -i %s mysql %s%s\n\n' "$DI" "${sp##*/}" "$BD_DOCKER" "$tgt" "$R"
			gzip -dc "$sp" | bk_dk exec -i "$BD_DOCKER" sh -c "$sh" sh "$user" "$tgt"
			rc=$?
		else
			local m
			m=$(command -v mysql 2>/dev/null || command -v mariadb 2>/dev/null)
			[[ -n $m ]] || {
				printf '  %smysql client not installed%s\n' "$RE" "$R"
				return 2
			}
			local -a c=()
			[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && c+=(-P "$BD_PORT")
			[[ -n $BD_USER ]] && c+=(-u "$BD_USER")
			run_shown "$m" ${c[@]+"${c[@]}"} -e "CREATE DATABASE IF NOT EXISTS \`$tgt\`" || return 2
			printf '  %s$ gzip -dc %s | mysql %s%s\n\n' "$DI" "${sp##*/}" "$tgt" "$R"
			gzip -dc "$sp" | "$m" ${c[@]+"${c[@]}"} "$tgt"
			rc=$?
		fi
	fi
	if ((rc == 0)); then
		printf '  %s✔ restored into %s%s\n' "$GR" "$tgt" "$R"
		RESTORED=$tgt
		return 0
	fi
	printf '  %s✖ restore exited with %s%s\n' "$RE" "$rc" "$R"
	return 2
}

do_restore() { # U
	action_busy && return
	((SHEET <= 1)) || {
		not_here U "restore works on jobs and snapshots"
		return
	}
	snap_sel || return
	good_job || return
	local rc
	term_open "Restore — ${SP##*/}"
	printf '  job      %s (%s)\n  source   %s\n  snapshot %s\n\n' "${J_ID[$JI]}" "${J_TYPE[$JI]}" "${J_SRC[$JI]}" "$SP"
	printf '  %sChecking the snapshot first…%s\n' "$DI" "$R"
	if bk_verify_file "$SP" "${J_TYPE[$JI]}" "${J_SRC[$JI]}"; then
		printf '  %s✔ %s%s\n\n' "$GR" "$BV_MSG" "$R"
	else
		printf '  %s✖ %s%s\n' "$RE" "$BV_MSG" "$R"
		confirm_yes "  Restore anyway? [y/N] " || {
			term_close "restore cancelled" "$YE"
			return
		}
	fi
	RESTORED=""
	if [[ ${J_TYPE[$JI]} == folder ]]; then restore_folder "$SP" "$JI"; else restore_db "$SP" "$JI"; fi
	rc=$?
	bk_stamp
	case $rc in
	0)
		bk_log "${J_ID[$JI]}" restore "${SP##*/} → $RESTORED"
		term_close "restored to $RESTORED" "$GR"
		;;
	1) term_close "restore cancelled" ;;
	*)
		bk_log "${J_ID[$JI]}" failed "restore of ${SP##*/} failed"
		term_close "restore failed" "$RE"
		;;
	esac
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		if ((SHEET == 0)); then do_new; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0) if [[ -n ${J_BAD[$GI]} ]]; then do_raw; else do_run_bg; fi ;;
	1) do_contents ;;
	2)
		term_open "Log entry — ${G_ID[$GI]}"
		printf '  %s  %s  %s\n\n  %s\n' "${G_WHEN[$GI]}" "${G_ID[$GI]}" "${G_ST[$GI]}" "${G_MSG[$GI]}"
		term_close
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
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:E) do_raw ;;
	KEY:C) do_dup ;;
	KEY:d) do_delete ;;
	KEY:t) do_schedule ;;
	KEY:T) do_trust ;;
	KEY:R) do_run_open ;;
	KEY:V) do_verify ;;
	KEY:U) do_restore ;;
	KEY:c) do_prune ;;
	KEY:v) do_view ;;
	KEY:L) do_log ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'backup: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'backup: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'backup: --list, --run and --verify still work without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="BACKUP MANAGER"
	TUI_DWG="BAK-016"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	IDLE_EVERY=1 # ticks: rescan while a job runs (sheet_idle)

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
	BK_VERB=0
	ACT="" A_ID="" A_FILE="" A_JSON=0
	while (($#)); do
		case $1 in
		-h | --help)
			usage
			exit 0
			;;
		-l | --list) ACT=list ;;
		--trust) ACT=trust ;;
		--json) ACT=list A_JSON=1 ;;
		--check)
			shift
			tool_check "$@"
			exit $?
			;;
		--run)
			ACT=run
			A_ID=${2:-}
			(($# > 1)) && shift
			;;
		--verify)
			ACT=verify
			A_ID=${2:-}
			(($# > 1)) && shift
			if [[ -n ${2:-} && ${2:-} != -* ]]; then
				A_FILE=$2
				shift
			fi
			;;
		--jobs)
			BK_JOBS=${2:-$BK_JOBS}
			(($# > 1)) && shift
			;;
		--state)
			BK_STATE=${2:-$BK_STATE}
			(($# > 1)) && shift
			;;
		-v | --verbose) BK_VERB=1 ;;
		run | verify)
			if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
				act_cli backup "$@"
				exit $?
			fi
			printf 'backup: %s needs lib/tui.sh from the toolbox (--%s works without it)\n' "$1" "$1" >&2
			exit 2
			;;
		*)
			printf 'backup: unknown argument "%s" (see --help)\n' "$1" >&2
			exit 2
			;;
		esac
		shift
	done
	case $ACT in
	trust)
		bk_trust
		exit $?
		;;
	run)
		[[ -n $A_ID && $A_ID != -* ]] || {
			printf 'usage: run.sh --run ID [-v] [--jobs FILE] [--state DIR]\n' >&2
			exit 2
		}
		bk_run "$A_ID"
		exit $?
		;;
	verify)
		[[ -n $A_ID && $A_ID != -* ]] || {
			printf 'usage: run.sh --verify ID [FILE] [--jobs FILE] [--state DIR]\n' >&2
			exit 2
		}
		bk_verify "$A_ID" "$A_FILE"
		exit $?
		;;
	list)
		if ((A_JSON)); then print_json; else print_plain; fi
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
