#!/usr/bin/env bash
# ============================================================================
#  BACKUP MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Backup jobs for folders and databases: run, schedule, verify, restore.
#  Sheets 01 jobs   02 snapshots (of the selected job)   03 log
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet     1–3  a sheet
#         Enter  run now · list a snapshot's contents · read a log entry
#         i new job  e edit  E edit jobs.conf  C duplicate  d delete
#         t schedule on/off  R run in the open  V verify  D drill  U restore
#         c apply retention  T confirm imported hooks  v view  L log  r refresh  / find  ? help  s set
#         F copies on the other machine  W 3-2-1 report  P ping address  H point in time
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list [--json] jobs and snapshots; --check: problems only
#         --run ID [-v]        run one job now (what the scheduler calls); --now ignores window=
#         --verify ID [FILE]   check a job's newest (or FILE) snapshot
#         --drill ID           restore its newest snapshot into a scratch copy
#         --trust              let hooks run that came with toolbox import
#         --copy ID [NAME]  --fetch ID [NAME]   a snapshot to / from the job's copy=
#         --ping ID            set the secret address called after a good run
#         --report [--json]    3-2-1: copies, places, off-site;  --pitr ID  (key H)
#         --jobs FILE  --state DIR   another jobs file / state folder
#                              (also env BACKUP_JOBS, BACKUP_STATE)
#  Needs  tar + gzip; rsync for snapshot mode; pg_dump, mysqldump, sqlite3, redis-cli,
#         mongodump, curl or docker for databases; wsl.exe; age or gpg, rclone, restic
#         or borg when a job asks for them. jobs.conf / settings.conf here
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
# shellcheck source=store.sh
. "${SCRIPT_DIR}/store.sh" || exit 1
# shellcheck source=engine.sh
. "${SCRIPT_DIR}/engine.sh" || exit 1
# shellcheck source=types.sh
. "${SCRIPT_DIR}/types.sh" || exit 1

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
# A lone copy of this folder does not know the free space.
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_free() { BFREE="" BMNT=""; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_df_read() { BFREE="" BMNT=""; }

# --- Where things live ----------------------------------------------------------
BK_JOBS=${BACKUP_JOBS:-$SCRIPT_DIR/jobs.conf}
BK_STATE=${BACKUP_STATE:-$SCRIPT_DIR/state}
BK_TAG=cli-toolbox-backup # scheduler tag prefix: cli-toolbox-backup-<id>
BK_MINFREE_MB=${BACKUP_MIN_FREE_MB:-10}
BK_LOG_ROWS=300
BK_VERB=0
BK_NOW=0 # --now: a run by hand does not wait for its window=
BK_MINUTE=${BACKUP_MINUTE_SECS:-60} # timeout= counts in these (tests shorten it)
[[ $BK_MINUTE =~ ^[1-9][0-9]?$ ]] || BK_MINUTE=60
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
J_QC=() J_QN=() J_QW=() J_QT=() # the restore drill: dot code, days between, two words, a sentence
J_MNT=() J_MPRE=()              # the mount point that is gone ; "pre" when a hook may mount it
J_TR=() J_UKB=() J_USEC=() J_DHIST=() J_FULL=() J_FC=() J_CRC=() J_CN=() J_CAGO=() J_CMSG=() J_WARN=() # the last copy=, how many, what is left undone ; size trend, usual size and seconds, run times, days until full, 1 = there is a forecast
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
# id | type | source | destination | schedule | keep | excludes | options [| key=value]…
# (schema in the header the tool writes, and in AGENTS.md §5p; the last part: store.sh)
BK_TYPES=" folder postgres mysql sqlite redis mongodb postgres-all mysql-all elastic volume config wsl "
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
	if [[ $BJ_TYPE == folder || $BJ_TYPE == sqlite || $BJ_TYPE == config ]]; then
		bk_unwin "$BJ_SRC"
		BJ_SRC=$BU
	fi
	[[ -z $BJ_SCHED ]] && BJ_SCHED=manual
	[[ -z $BJ_KEEP ]] && BJ_KEEP=7
	if ((n < 5)); then
		BJ_BAD="needs at least 5 fields (id|type|source|dest|schedule)"
	elif ! bk_ok_id "$BJ_ID"; then
		BJ_BAD="bad id \"$BJ_ID\" (letters, digits, . _ -)"
	elif [[ -z $BJ_TYPE || $BJ_TYPE == *" "* || $BK_TYPES != *" $BJ_TYPE "* ]]; then
		BJ_BAD="unknown type \"$BJ_TYPE\""
	elif [[ -z $BJ_SRC ]]; then
		BJ_BAD="no source"
	elif [[ $BJ_TYPE == volume && ! $BJ_SRC =~ ^[A-Za-z0-9][A-Za-z0-9_.-]+$ ]]; then
		BJ_BAD="\"$BJ_SRC\" is not the name of a docker volume"
	elif [[ $BJ_TYPE == config && $BJ_SRC != /?* ]]; then
		BJ_BAD="a config job needs a folder like /etc"
	elif ! ty_check "$BJ_TYPE" "$BJ_SRC" "$BJ_ID" "$BJ_DEST"; then
		: # it set BJ_BAD
	elif [[ $BJ_DEST != /* && $BJ_TYPE != elastic ]]; then
		BJ_BAD="destination must be an absolute path"
	elif [[ ! $BJ_KEEP =~ ^[0-9]+$ ]]; then
		BJ_BAD="keep must be a number (0 = all)"
	elif ! bk_cparse "$BJ_SCHED"; then
		BJ_BAD="schedule: $BC_ERR"
	else bk_xcheck "$raw"; fi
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
# type         folder | postgres | mysql | sqlite | redis | volume | config | mongodb
#              postgres-all | mysql-all (every database of a server, and its accounts)
#              elastic (Elasticsearch, OpenSearch) | wsl (a distro, on Windows)
# source       folder: a path · sqlite: the database file · volume: a docker volume
#              config: /etc (with the package list, crontabs and toolbox settings)
#              postgres/mysql: dbname, [user@]host[:port]/dbname, or docker:CONTAINER/dbname
#              redis: host[:port] or docker:CONTAINER
#              postgres-all/mysql-all: local, [user@]host[:port] or docker:CONTAINER
#              mongodb: docker:CONTAINER, host[:port] or mongodb://host/?tls=true, each with
#              /database for one only · wsl: the distro (wsl -l)
#              elastic: https://host:9200/REPOSITORY, a snapshot repository registered there
# destination  an absolute folder; snapshots and their .manifest files go there
#              (elastic: - , the server writes into its repository)
# schedule     manual, 5 cron fields (m h dom mon dow) or @hourly/@daily/@weekly/@monthly
# keep         snapshots to keep (0 = all); older ones go after a successful run
# excludes     folder jobs: ;-separated patterns (node_modules;.cache;*.tmp)
#              postgres-all/mysql-all: databases, elastic: indices to leave out
# options      ;-separated key=value: mode=tar|rsync  level=1-9  min_free=MB
#              user=NAME (database user)  pre=/path/script  post=/path/script
#              drill=daily|weekly|monthly|DAYS  restore the newest snapshot into a
#              scratch copy after the first run that is due, check it, remove it
#              drill_query=SELECT count(*) FROM orders  must give a number above 0
#              drill_space=unchecked  when free space or memory cannot be seen
#              mount=/mnt/disk  refuse to run unless that is mounted (mount=no: never
#              refuse; without it, what the last good run was written to counts)
# After these, each in a field of its own ( | key=value | key=value ), in any order.
# A job with one that is unknown or not usable does not run:
#   encrypt=age:FILE | age:age1… | gpg:FINGERPRINT | gpg:FILE   public keys; or pass:FILE
#                      (a passphrase, mode 600). Without the private key all is lost.
#   identity=FILE      age private key (600), only to check and restore here
#   copy=rsync:[user@]host:/folder | rclone:remote:folder   a second copy of each snapshot
#   copy_keep=N        copies to keep there (default: as here)   bwlimit=KB per second
#   keep_daily=N  keep_weekly=N  keep_monthly=N  keep_yearly=N   beside "keep"; only
#                      snapshots that passed a check count
#   engine=restic|borg  password=FILE   folder jobs: a repository in the destination
#   password=FILE      (600) elastic: the password of user=, without user= an API key;
#                      mongodb with user=: a mongodump --config file (password: "…")
#   ca=FILE            elastic: the certificate that signed the server'"'"'s
#   notify=CHANNEL  notify_when=problem|always   (toolbox notify)
#   ping=yes           call a secret address after a good run (toolbox backup --ping ID)
#   timeout=MINUTES  window=HH:MM-HH:MM  outside=skip|wait  nice=0-19  ionice=idle|low
#   image=NAME@sha256:…   the helper image of volume jobs
# No passwords here: use ~/.pgpass, ~/.my.cnf, REDISCLI_AUTH, or the
# container'"'"'s own environment for docker: sources.'

bk_jobs_backup() { # a copy of the jobs file before it is changed: state/jobs-YYYYmmdd-HHMMSS.bak, the newest 10
	local f n=0
	local -a old=()
	mkdir -p -- "$BK_STATE" 2>/dev/null
	bk_stamp
	f="$BK_STATE/jobs-$BK_TS.bak"
	[[ -e $f ]] || (umask 077 && cat -- "$BK_JOBS" >"$f") || return 1
	for f in "$BK_STATE"/jobs-[0-9]*.bak; do [[ -f $f ]] && old+=("$f"); done
	for ((n = 0; n < ${#old[@]} - 10; n++)); do rm -f -- "${old[n]:?}"; done
	return 0
}

bk_write_jobs() { # op line-no new-raw expected-raw : set | del | add -> rewrites the jobs file
	local op=$1 no=$2 new=$3 want=$4 raw n=0 tmp hit=0
	BW_ERR=""
	gate "write $BK_JOBS" || return 1
	tmp="${BK_JOBS}.tmp.$$"
	if [[ -s $BK_JOBS ]]; then
		bk_jobs_backup || {
			BW_ERR="cannot keep a copy of $BK_JOBS in $BK_STATE: nothing was written"
			return 1
		}
		cp -p -- "$BK_JOBS" "$tmp" || return 1 # its mode stays
	fi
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

bk_line_of() { # id type src dest sched keep excl opt [" | key=value"…] -> BL
	BL="$1 | $2 | $3 | $4 | $5 | $6 | $7 | $8"
	[[ -z ${9:-} ]] || { BL+=$9 && return 0; }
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
	volume | config | *-all | wsl) BX=".tar.gz" ;;
	mongodb) BX=".archive.gz" ;;
	elastic) BX="" ;;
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
	local re='^[0-9]{8}-[0-9]{6}((\.tar\.gz|\.dump|\.sql\.gz|\.sqlite\.gz|\.rdb\.gz|\.archive\.gz)(\.age|\.gpg)?)?$'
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
bk_dbsrc() { # source type -> BD_DOCKER BD_USER BD_HOST BD_PORT BD_DB BD_URI
	local s=$1
	BD_DOCKER="" BD_USER="" BD_HOST="" BD_PORT="" BD_DB="" BD_URI=""
	case $2 in
	*-all) ty_server "$s" && return 0 ;;
	mongodb) ty_mongo "$s" && return 0 ;;
	esac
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

bk_cksum() { # file -> BCK ("crc size")
	local a b
	read -r a b _ <<<"$(cksum <"$1" 2>/dev/null)"
	BCK="$a $b"
}

bk_manifest() { # snapshot type mode source names-file -> writes snapshot.manifest ; BMAN = its entries
	local snap=$1 n=0 line
	{
		printf '# cli-toolbox backup manifest v1\n'
		if [[ -n $CR_KIND ]]; then # names and paths are content too
			printf 'id=%s\ntype=%s\nmode=%s\nsource=-\ncreated=%s\nencrypted=%s\n' "$BK_ID" "$2" "$3" "$BK_HUMAN" "$CR_KIND"
			printf '# The file names are in the encrypted file only.\n'
		else printf 'id=%s\ntype=%s\nmode=%s\nsource=%s\ncreated=%s\n' "$BK_ID" "$2" "$3" "$4" "$BK_HUMAN"; fi
		if [[ -f $snap ]]; then
			bk_cksum "$snap"
			printf 'cksum=%s\n' "$BCK"
		fi
		if [[ -n ${5:-} && -f $5 ]]; then
			while IFS= read -r line; do [[ -n $line ]] && n=$((n + 1)); done <"$5"
		fi
		printf 'files=%s\n--\n' "$n"
		BMAN=$n
		[[ -n ${5:-} && -f $5 && -z $CR_KIND ]] && cat -- "$5"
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

bk_retain() { # id dest keep raw-line -> BRM (snapshots to remove, oldest first) ; PLAN with age classes
	BRM=()
	PLAN=""
	local n i e good
	(($3 > 0)) || return 0
	bk_snaps "$1" "$2"
	n=${#BS[@]}
	((n)) || return 0
	if bk_classes "${4:-}"; then
		good=$(bk_good "$1")
		bk_plan_of "$1" "$3" "$good" "${BS[@]}"
		bk_plan_gone
		for e in ${PG[@]+"${PG[@]}"}; do BRM+=("$2/$e"); done
		return 0
	fi
	for ((i = 0; i < n - $3; i++)); do BRM+=("${BS[$i]}"); done
	((${#BRM[@]})) && [[ -r $BK_STATE/verify.list ]] || return 0
	# When every one that stays was found damaged, the newest that passed a check stays too.
	good=$(LC_ALL=C awk -F '|' '{ v[$1] = $2 } END { for (n in v) print (v[n] == "sum" ? "ok" : v[n]) "|" n }' "$BK_STATE/verify.list")
	for ((i = n - $3; i < n; i++)); do [[ $'\n'$good$'\n' == *$'\n'"bad|${BS[i]##*/}"$'\n'* ]] || return 0; done
	for ((i = ${#BRM[@]} - 1; i >= 0; i--)); do
		[[ $'\n'$good$'\n' == *$'\n'"ok|${BRM[i]##*/}"$'\n'* ]] || continue
		unset "BRM[i]"
		BRM=(${BRM[@]+"${BRM[@]}"})
		break
	done
	return 0
}

bk_unc_load() { # -> UNC (1 = imported hooks wait for a yes), UNC_OK (those that ran here before)
	local l
	UNC=0 UNC_OK=()
	[[ -e $BK_UNC || -L $BK_UNC ]] || return 0
	UNC=1
	[[ -r $BK_UNC ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do [[ $l == /* || $l == drill_query=* || $l == copy=* || $l == encrypt=* || $l == login=* ]] && UNC_OK+=("$l"); done <"$BK_UNC"
	return 0
}

bk_blocked() { # options raw-line : after bk_unc_load -> UNC_BAD ("pre /x, post /y") ; 1 = every hook may run
	local w o
	UNC_BAD=""
	((UNC)) || return 1
	for w in pre post; do
		bk_opt "$1" "$w" && [[ -n $BO ]] || continue
		for o in ${UNC_OK[@]+"${UNC_OK[@]}"}; do [[ $o == "$BO" ]] && continue 2; done
		UNC_BAD+="${UNC_BAD:+, }$w $BO"
	done
	# Where the data goes and who can read it is a matter of trust as well.
	for w in copy encrypt; do
		bk_x "${2:-}" "$w" || continue
		for o in ${UNC_OK[@]+"${UNC_OK[@]}"}; do [[ $o == "$w=$XO" ]] && continue 2; done
		UNC_BAD+="${UNC_BAD:+, }$w=$XO"
	done
	# A password file that is sent to a server: both count together, with the CA that vouches for it.
	if bk_x "${2:-}" password && ! bk_x "$2" engine; then
		IFS='|' read -r _ _ o _ <<<"$2"
		bk_trim w "$o"
		bk_x "$2" password
		w="login=$w $XO"
		bk_x "$2" ca && w+=" ca=$XO"
		for o in ${UNC_OK[@]+"${UNC_OK[@]}"}; do [[ $o == "$w" ]] && w="" && break; done
		[[ -z $w ]] || UNC_BAD+="${UNC_BAD:+, }$w"
	fi
	[[ -n $UNC_BAD ]]
}

bk_blocked_sql() { # query : after bk_unc_load -> 0 when it came with an import and nobody confirmed it
	local o
	((UNC)) && [[ -n $1 ]] || return 1
	for o in ${UNC_OK[@]+"${UNC_OK[@]}"}; do [[ $o == "drill_query=$1" ]] && return 1; done
	return 0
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

bk_dest_ready() { # id source dest type:mode options -> 0 ; 1 / 4 (no space) + BR_MSG
	local need=0 mf=$BK_MINFREE_MB kb
	[[ $3 != - ]] || return 0 # nothing is written here
	# Before the folder is made: under a mount point that lost its disk it would
	# be made, and filled, on the system disk.
	if bk_mount_gone "$1" "$3" "$5"; then
		BR_MSG="destination not mounted: $BMG is no mount point now, nothing was written (mount it; if it is gone for good, set mount=no in the options)"
		return 1
	fi
	mkdir -p -- "$3" 2>/dev/null
	[[ -d $3 && -w $3 ]] || {
		BR_MSG="destination is not a writable folder: $3"
		return 1
	}
	# Free space: the last snapshot's size + 25 % (or half the source's
	# size the first time), plus min_free MB.
	bk_opt "$5" min_free && [[ $BO =~ ^[0-9]+$ ]] && mf=$BO
	bk_last_kb "$1"
	if [[ -n $BLKB ]]; then
		need=$((BLKB + BLKB / 4))
		[[ $4 != *-all:* ]] || need=$((need + BLKB)) # the single dumps lie beside it for a while
	elif [[ $4 == folder:* || $4 == sqlite:* || $4 == config:* ]]; then
		read -r kb _ <<<"$(du -sk "$2" 2>/dev/null)"
		[[ $kb =~ ^[0-9]+$ ]] && need=$((kb / 2))
		[[ $4 == *:rsync ]] && need=$kb
	fi
	need=$((need + mf * 1024))
	ut_free "$3"
	if [[ -n $BFREE ]] && ((BFREE < need)); then
		bk_kbh "$BFREE"
		BR_MSG="not enough space in $3: $BKH free"
		bk_kbh "$need"
		BR_MSG+=", about $BKH needed"
		return 4
	fi
	return 0
}

bk_clear() { # what an unfinished run left: its .part, its manifest, the work folder, the helper container
	[[ -z ${BK_PART:-} ]] || rm -rf -- "${BK_PART:?}" "${BK_PART:?}.manifest" 2>/dev/null
	[[ -z ${BK_RAW:-} ]] || rm -rf -- "${BK_RAW:?}" 2>/dev/null
	[[ -z ${BK_WORK:-} ]] || rm -rf -- "${BK_WORK:?}" 2>/dev/null
	BK_PART="" BK_RAW="" BK_WORK=""
	[[ -z $BK_VCT ]] || vol_drop
	[[ -z $EL_NOW ]] || el_drop
}

bk_sweep() { # id dest : what killed runs left, with the lock held. At the destination only after
	# a day: another machine may write there under the same name right now.
	local f n
	for f in "${BK_STATE:?}"/.err."$1".* "$BK_STATE"/.names."$1".* "$BK_STATE"/.copy."$1".* "$BK_STATE"/.eng."$1".*; do
		n=${f##*.}
		[[ -f $f && $n =~ ^[0-9]+$ && $n != "$$" && $f == "$BK_STATE"/.[a-z]*."$1.$n" ]] && rm -f -- "${f:?}"
	done
	for f in "$2/.$1-"[0-9]*.part; do
		n=${f##*/.}
		n=${n%.part}
		[[ -e $f ]] && bk_is_snap "$n" "$1" && [[ -n $(find "$f" -prune -mtime +1 2>/dev/null) ]] && rm -rf -- "${f:?}" "${f:?}.manifest"
	done
	return 0
}

bk_stop() { # a signal or the time limit: no half snapshot stays, and the end is written down
	# bk_tell runs in ( ): in a trap of bash 5.2 a plain "return" gives the status of what
	# ran before the signal, and the checks of lib/notify.sh end with one.
	local late=0 m=interrupted kbh
	trap '' INT TERM HUP
	bk_limit_off
	[[ -n ${BK_LATE:-} && -e $BK_LATE ]] && late=1 m="stopped at its time limit (timeout=)" && rm -f -- "${BK_LATE:?}"
	bk_clear
	rm -f -- "${BK_STATE:?}/.err.$BK_ID.$$" "${BK_STATE:?}/.names.$BK_ID.$$" "${BK_STATE:?}/.copy.$BK_ID.$$"
	if [[ -n $BK_WHOLE ]]; then
		# The snapshot is complete and in its place; what came after it was cut short.
		m="the snapshot is complete, but the run was $m before the copy and the clean-up were done"
		bk_kbh "$BK_WHOLE_KB"
		kbh=$BKH
		printf '10|%s|%s|%s|%s|%s|%s\n' "$BK_EPOCH" "$BK_HUMAN" 0 "$BK_WHOLE_KB" "$BK_WHOLE" "$kbh — $m" >"$BK_STATE/$BK_ID.last"
		bk_log "$BK_ID" warn "$m → ${BK_WHOLE##*/}"
		BK_NOPING=1
		(bk_tell "$BK_ID" warn "$m")
	elif ((late)); then
		printf '1|%s|%s|0|||%s\n' "$BK_EPOCH" "$BK_HUMAN" "$m" >"$BK_STATE/$BK_ID.last"
		bk_log "$BK_ID" failed "$m"
		(bk_tell "$BK_ID" crit "$m")
	else
		bk_log "$BK_ID" failed "$m"
		(bk_tell "$BK_ID" crit "$m")
	fi
	printf '%s: %s\n' "$BK_ID" "$m"
	bk_unlock
	((late)) || exit 130
	[[ -n $BK_WHOLE ]] && exit 0
	exit 1
}

bk_pack() { # level : stdin compressed, and encrypted when the job asks ; fails when either step does
	local -a p
	gzip -"$1" | bk_enc
	p=("${PIPESTATUS[@]}")
	((p[0] == 0 && p[1] == 0))
}

bk_run() { # id -> exit code (0 ok/warnings, 1 failed, 2 unknown, 3 locked, 4 no space, 5 outside its window)
	local rc
	BK_RAWL="" BK_TOLD="" BK_NOPING="" BK_END="" BK_WHOLE="" BK_WHOLE_KB="" BK_LATE="" BK_DOG="" BK_PART="" BK_RAW="" BK_WORK=""
	bk_run_do "$1"
	rc=$?
	bk_limit_off
	case $rc in 1 | 2 | 4) bk_tell "$1" crit "${BK_END:-it did not run}" ;; esac
	return "$rc"
}

bk_run_do() {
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
	local i=$BI type=${J_TYPE[$BI]} src=${J_SRC[$BI]} dest=${J_DEST[$BI]} opts=${J_OPT[$BI]} raw=${J_RAW[$BI]}
	local keep=${J_KEEP[$BI]} lvl=6 mode=dump part snap err names rc=0 warn="" info="" kb t0 msg win=""
	BK_RAWL=$raw
	bk_stamp
	if [[ -n ${J_BAD[$i]} ]]; then
		BK_END="bad job line: ${J_BAD[$i]}"
		printf '%s: %s\n' "$1" "$BK_END"
		bk_log "$1" failed "$BK_END"
		return 2
	fi
	bk_unc_load
	if bk_blocked "$opts" "$raw"; then
		# Not a run without the hook: a dump without its "pre" may be useless.
		BK_END="not run, imported and not confirmed: $UNC_BAD"
		printf '%s: %s (toolbox backup --trust)\n' "$1" "$BK_END"
		bk_log "$1" failed "$BK_END (--trust)"
		return 1
	fi
	bk_gate "back up $src to ${dest/#-/its repository}" || {
		bk_log "$1" skipped "dry run or read-only mode"
		BK_TOLD=1 # nothing to report
		return 1
	}
	if ((!BK_NOW)) && bk_x "$raw" window; then
		win=$XO
		bk_x "$raw" outside || XO=skip
		if ! bk_in_window "$win" "${BK_HUMAN:11:5}"; then
			if [[ $XO == skip ]]; then
				printf '%s: not now, it runs between %s and %s (--now runs it anyway)\n' "$1" "${win%-*}" "${win#*-}"
				bk_log "$1" skipped "outside its window $win"
				return 5
			fi
		else win=""; fi
	fi
	mkdir -p -- "$BK_STATE" 2>/dev/null
	if ! bk_lock "$1"; then
		printf '%s: already running (pid %s) — not started twice\n' "$1" "$BK_LOCKPID"
		bk_log "$1" skipped "already running (pid $BK_LOCKPID)"
		return 3
	fi
	trap 'bk_unlock' EXIT
	trap 'bk_stop' INT TERM HUP
	if [[ -n $win ]]; then
		bk_log "$1" waiting "for its window $win"
		bk_say "waiting  for $win …"
		while ! bk_in_window "$win" "${BK_HUMAN:11:5}"; do
			sleep 20
			bk_stamp
		done
	fi
	t0=$BK_EPOCH
	if bk_x "$raw" timeout; then
		if ! declare -F ut_kids >/dev/null; then
			BK_END="timeout= needs lib/util.sh from the toolbox"
			printf '%s: %s\n' "$1" "$BK_END"
			bk_log "$1" failed "$BK_END"
			return 1
		fi
		bk_limit_on $((10#$XO * BK_MINUTE))
	fi
	bk_be_nice "$raw"
	if [[ -n $BN_MSG ]]; then # a slower disk is no reason to have no backup, but it is said
		printf '%s: %s\n' "$1" "$BN_MSG"
		bk_log "$1" note "$BN_MSG"
	fi
	bk_opt "$opts" level && [[ $BO =~ ^[1-9]$ ]] && lvl=$BO
	case $type in
	folder)
		mode=tar
		bk_opt "$opts" mode && [[ $BO == rsync ]] && mode=rsync
		;;
	volume | config | *-all | wsl) mode=tar ;;
	esac
	en_conf "$raw" "$1" "$dest" && mode=$EN_KIND
	bk_crypt_conf "$raw"
	bk_ext "$type" "$opts"
	BX+=$CR_X
	# Snapshot names have one-second resolution: never reuse one.
	local tries=0
	while [[ -e $dest/$1-$BK_TS$BX ]] && ((tries < 3)); do
		sleep 1
		bk_stamp
		tries=$((tries + 1))
	done
	snap="$dest/$1-$BK_TS$BX"
	part="$dest/.$1-$BK_TS$BX.part"
	[[ -n $EN_KIND ]] || BK_PART=$part
	err="${BK_STATE:?}/.err.$1.$$"
	names="${BK_STATE:?}/.names.$1.$$"
	: >"$err"
	: >"$names"
	bk_say "job      $1 ($type${mode:+, $mode}${CR_KIND:+, encrypted with ${CR_KIND/pass/gpg}})"
	bk_say "source   $src"
	[[ -n $EN_KIND ]] || bk_say "snapshot $snap"

	# Source checks.
	if [[ $type == folder || $type == sqlite || $type == config ]]; then
		[[ -e $src ]] || {
			BR_MSG="source not found: $src"
			bk_fail "$1" "$err" "$names"
			return 1
		}
	fi
	if [[ $type == folder || $type == config ]] && bk_inside "$dest" "$src"; then
		BR_MSG="destination is inside the source — the backup would contain itself"
		bk_fail "$1" "$err" "$names"
		return 1
	fi
	# What the job asks for and this machine cannot do: before anything is made.
	if ! bk_enc_ready || { [[ -n $EN_KIND ]] && ! en_ready; }; then
		bk_fail "$1" "$err" "$names"
		return 1
	fi
	[[ $type != wsl ]] || wsl_there "$src" || {
		bk_fail "$1" "$err" "$names"
		return 1
	}
	if [[ -n $CR_KIND || $type == config ]]; then
		# Plain data that has to touch a disk lies here, never at the destination. What a
		# killed run left goes first: the lock is ours, nobody works in it.
		BK_WORK="${BK_STATE:?}/.work.${1:?}"
		rm -rf -- "${BK_WORK:?}"
		(umask 077 && mkdir -- "$BK_WORK") || {
			BR_MSG="cannot make $BK_WORK"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		rm -f -- "${names:?}"
		names="$BK_WORK/names" # file names are content too
		: >"$names"
	fi
	bk_sweep "$1" "$dest"

	# A "pre" hook may be what mounts the destination: then it runs first.
	local late=0 rc2
	bk_opt "$opts" pre && [[ -n $BO ]] && bk_mount_gone "$1" "$dest" "$opts" && late=1
	if ((!late)); then
		bk_dest_ready "$1" "$src" "$dest" "$type:$mode" "$opts" || {
			rc2=$?
			bk_fail "$1" "$err" "$names"
			return "$rc2"
		}
	fi
	bk_opt "$opts" pre && { bk_hook pre "$BO" "$1" "$snap" || {
		bk_fail "$1" "$err" "$names"
		return 1
	}; }
	[[ -d $dest || $dest == - ]] || ((late)) || mkdir -p -- "$dest" 2>/dev/null # the hook mounted a new disk
	if ((late)); then
		bk_dest_ready "$1" "$src" "$dest" "$type:$mode" "$opts" || {
			rc2=$?
			bk_fail "$1" "$err" "$names"
			return "$rc2"
		}
	fi

	local -a ex=() cmd=() rcs=()
	local e prev="" um rawd=$dest lp
	um=$(umask)
	case $type in config | volume | mongodb | *-all | wsl) umask 077 ;; *) [[ -z $CR_KIND ]] || umask 077 ;; esac
	[[ -z $CR_KIND ]] || rawd=$BK_WORK
	if [[ -n ${J_EXCL[$i]} ]]; then
		IFS=';' read -r -a ex <<<"${J_EXCL[$i]}"
	fi
	case $type:$mode in
	folder:tar | config:tar | volume:tar | *-all:tar | wsl:tar)
		local parent base
		parent=${src%/*}
		base=${src##*/}
		[[ -z $parent ]] && parent=/
		[[ -z $base ]] && base=.
		[[ $base == -* ]] && base="./$base"
		cmd=(tar -C "$parent" -cf -)
		for e in ${ex[@]+"${ex[@]}"}; do [[ -n $e ]] && cmd+=("--exclude=$e"); done
		cmd+=("$base")
		if [[ $type == config ]]; then
			cfg_stage "$BK_WORK" || BR_MSG="cannot put the package list together"
			cmd+=(-C "$BK_WORK" toolbox-config)
		elif [[ $type == volume ]]; then
			vol_image "$raw"
			if ! command -v docker >/dev/null 2>&1; then
				BR_MSG="docker is not installed"
			elif ! vol_there "$src"; then
				BR_MSG="docker has no volume $src (or does not answer)"
			else vol_name || BR_MSG="no random name for the helper container"; fi
			cmd=(vol_tar "$src" "$VI")
		elif [[ $type == *-all ]]; then
			# Each dump in a file of its own first: where the snapshot goes, or in the closed
			# work folder when the job encrypts.
			if [[ -n $CR_KIND ]]; then e=$BK_WORK; else BK_RAW="$dest/.$1-$BK_TS.part" e="$dest/.$1-$BK_TS.part"; fi
			ty_sql "$type"
			bk_dbsrc "$src" "$type"
			bk_opt "$opts" user && BD_USER=$BO
			bk_last_kb "$1"
			al_stage "$KIND" "$e" "$lvl" "${J_EXCL[$i]}" "$err" || {
				rc2=$?
				bk_fail "$1" "$err" "$names"
				return "$rc2"
			}
			cmd=(tar -C "$e" -cf - toolbox-databases)
			lvl=1 # the dumps in it are packed already
		elif [[ $type == wsl ]]; then cmd=(wsl_tar "$src"); fi
		if [[ -n $BR_MSG ]]; then
			:
		elif [[ -z $CR_KIND ]]; then
			bk_say "writing  tar | gzip -$lvl …"
			"${cmd[@]}" 2>"$err" | gzip -"$lvl" >"$part"
			rcs=("${PIPESTATUS[@]}")
		else
			# The file cannot be read back without the private key, so a second tar reads the
			# stream on its way: it proves the archive is whole and gives the names.
			bk_say "writing  tar | gzip -$lvl | ${CR_KIND/pass/gpg} …"
			mkfifo "$BK_WORK/list" 2>"$err" || BR_MSG="cannot make a pipe in $BK_WORK"
			if [[ -z $BR_MSG ]]; then
				(
					tar -tf -
					e=$?
					cat >/dev/null
					exit $e
				) <"$BK_WORK/list" >"$names" 2>/dev/null &
				lp=$!
				"${cmd[@]}" 2>"$err" | tee "$BK_WORK/list" | bk_pack "$lvl" 2>>"$err" >"$part"
				rcs=("${PIPESTATUS[@]}")
				wait "$lp" || BR_MSG="the archive does not read back"
				((rcs[1] == 0 || rcs[2] != 0)) || BR_MSG="tar could not be read (code ${rcs[1]})"
				((rcs[2] == 0)) || BR_MSG="gzip or ${CR_KIND/pass/gpg} failed"
				rcs=("${rcs[0]}" "${rcs[2]}")
			fi
		fi
		if [[ $type == volume && -s $err ]]; then # the line that says why, not the one about --help
			grep -v "^Run 'docker run" "$err" >"$err.$$"
			mv -f -- "$err.$$" "$err"
		fi
		if [[ -n $BR_MSG ]]; then
			:
		elif ((rcs[1] != 0)); then
			BR_MSG="gzip failed (code ${rcs[1]})"
			[[ -z $CR_KIND ]] || BR_MSG="gzip or ${CR_KIND/pass/gpg} failed"
		elif ((rcs[0] != 0)) && [[ $type == wsl ]]; then
			BR_MSG="wsl --export failed (code ${rcs[0]})"
			# wsl.exe writes its reason where the archive should be.
			[[ -s $err || -n $CR_KIND ]] || e=$(gzip -dc "$part" 2>/dev/null | head -c 300 | tr -d '\000\r' | tr '\n' ' ')
			[[ -s $err || -n $CR_KIND || -z ${e//[[:space:]]/} || $e == *[[:cntrl:]]* ]] || printf '%s\n' "$e" >"$err"
		elif ((rcs[0] == 1)) && [[ $type != volume && $type != *-all ]]; then # the dumps of an -all job are ours: nobody changes them
			warn="tar: some files changed or could not be read"
		elif ((rcs[0] != 0)); then
			BR_MSG="tar failed (code ${rcs[0]})"
			[[ $type != config || ${EUID:-0} == 0 ]] || BR_MSG+=", a config job usually has to run as root"
		fi
		if [[ -z ${BR_MSG:-} && -z $CR_KIND ]]; then
			gzip -dc "$part" 2>>"$err" | tar -tf - >"$names" 2>>"$err" || BR_MSG="the new archive does not read back"
		fi
		if [[ -z $BR_MSG && $type == config ]] && ! { grep -q '^toolbox-config/packages.txt' "$names" && grep -q "^$base/" "$names"; }; then
			BR_MSG="this tar cannot put two folders into one archive (busybox): install GNU tar"
		fi
		BK_VCT=""
		[[ -z $BK_RAW ]] || rm -rf -- "${BK_RAW:?}"
		;;
	folder:restic | folder:borg | elastic:elastic)
		en_repo "$err" "$1" && en_run "$1" "$src" "${J_EXCL[$i]}" "$err" || {
			bk_fail "$1" "$err" "$names"
			return 1
		}
		;;
	folder:rsync)
		command -v rsync >/dev/null 2>&1 || {
			BR_MSG="rsync is not installed (mode=rsync)"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		bk_snaps "$1" "$dest"
		cmd=(rsync -a --delete)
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
		bk_dump_cmd "$type" || {
			bk_fail "$1" "$err" "$names"
			return 1
		}
		bk_say "writing  pg_dump -Fc $BD_DB …"
		"${cmd[@]}" 2>"$err" | bk_enc 2>>"$err" >"$part"
		rcs=("${PIPESTATUS[@]}")
		((rcs[0] == 0)) || BR_MSG="pg_dump failed"
		[[ -n $BR_MSG ]] || ((rcs[1] == 0)) || BR_MSG="the dump could not be written"
		;;
	mysql:*)
		bk_dbsrc "$src" mysql
		bk_opt "$opts" user && BD_USER=$BO
		bk_dump_cmd "$type" || {
			bk_fail "$1" "$err" "$names"
			return 1
		}
		bk_say "writing  mysqldump $BD_DB | gzip -$lvl …"
		"${cmd[@]}" 2>"$err" | bk_pack "$lvl" 2>>"$err" >"$part"
		rcs=("${PIPESTATUS[@]}")
		((rcs[0] == 0 && rcs[1] == 0)) || BR_MSG="mysqldump failed (code ${rcs[0]})"
		;;
	mongodb:*)
		bk_dbsrc "$src" mongodb
		bk_opt "$opts" user && BD_USER=$BO
		mg_cmd "$raw" mongodump --archive --gzip ${BD_DB:+--db "$BD_DB"} || {
			bk_fail "$1" "$err" "$names"
			return 1
		}
		bk_say "writing  mongodump --archive --gzip ${BD_DB:-(every database)} …"
		"${cmd[@]}" </dev/null 2>"$err" | bk_enc 2>>"$err" >"$part"
		rcs=("${PIPESTATUS[@]}")
		mg_names "$err" >"$names"
		if ((rcs[0] != 0)); then
			BR_MSG="mongodump failed (code ${rcs[0]})"
		elif ((rcs[1] != 0)); then
			BR_MSG="the dump could not be written"
		elif [[ ! -s $part ]]; then
			BR_MSG="mongodump wrote nothing"
		elif [[ ! -s $names ]]; then # it ends well for a database that is not there
			BR_MSG="nothing was dumped: ${BD_DB:-the server} holds no collection, or this login may not read it"
		else
			: >"$err" # it told its progress there
			# Every server has admin.system.version, and who may read it all gets it.
			[[ -n $BD_DB ]] || grep -q '^admin\.' "$names" ||
				warn="the accounts (admin) are not in it, so this login may not see every database; it holds: $(sed 's/\..*$//' "$names" | sort -u | head -n 20 | tr '\n' ' ' | sed 's/ *$//')"
		fi
		;;
	sqlite:*)
		command -v sqlite3 >/dev/null 2>&1 || {
			BR_MSG="sqlite3 is not installed (a live database is never copied with cp)"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		if [[ -n $CR_KIND ]]; then # the plain copy lies in the state folder: is there room
			ut_free "$BK_WORK"
			read -r e _ <<<"$(du -sk "$src" 2>/dev/null)"
			[[ -z $BFREE || ! $e =~ ^[0-9]+$ ]] || ((BFREE > e + 1024)) || {
				BR_MSG="not enough space in $BK_STATE for a copy before it is encrypted"
				bk_fail "$1" "$err" "$names"
				return 4
			}
		fi
		local tmpf="$rawd/.$1-$BK_TS.sqlite.tmp"
		BK_RAW=$tmpf
		bk_say "writing  sqlite3 .backup | gzip -$lvl …"
		if (cd -- "$rawd" && sqlite3 "$src" ".backup '${tmpf##*/}'") 2>"$err"; then
			(bk_pack "$lvl") <"$tmpf" >"$part" 2>>"$err" || BR_MSG="gzip failed"
		else
			BR_MSG="sqlite3 .backup failed"
		fi
		rm -f -- "${tmpf:?}"
		;;
	redis:*)
		bk_dbsrc "$src" redis
		if [[ -n $BD_DOCKER ]]; then
			bk_say "writing  redis-cli --rdb (in $BD_DOCKER) | gzip -$lvl …"
			bk_dk exec "$BD_DOCKER" sh -c 'f=$(mktemp /tmp/.cli-toolbox-backup.XXXXXX 2>/dev/null) || f=/tmp/.cli-toolbox-backup.rdb; redis-cli --rdb "$f" >/dev/null || exit $?; cat "$f"; rc=$?; rm -f "$f"; exit $rc' 2>"$err" | bk_pack "$lvl" 2>>"$err" >"$part"
			rcs=("${PIPESTATUS[@]}")
			((rcs[0] == 0 && rcs[1] == 0)) || BR_MSG="redis-cli --rdb failed (code ${rcs[0]})"
		else
			command -v redis-cli >/dev/null 2>&1 || {
				BR_MSG="redis-cli is not installed (or use a docker: source)"
				bk_fail "$1" "$err" "$names"
				return 1
			}
			local tmpf="$rawd/.$1-$BK_TS.rdb.tmp"
			BK_RAW=$tmpf
			cmd=(redis-cli)
			[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && cmd+=(-p "$BD_PORT")
			bk_say "writing  redis-cli --rdb | gzip -$lvl …"
			if "${cmd[@]}" --rdb "$tmpf" >/dev/null 2>"$err"; then
				(bk_pack "$lvl") <"$tmpf" >"$part" 2>>"$err" || BR_MSG="gzip failed"
			else
				BR_MSG="redis-cli --rdb failed"
			fi
			rm -f -- "${tmpf:?}"
		fi
		;;
	esac
	if [[ -z $BR_MSG && -n $CR_KIND ]] && bk_key_ok "$part"; then
		bk_dec "$part" >/dev/null 2>>"$err" || BR_MSG="the encrypted file does not read back"
	fi
	if [[ -n ${BR_MSG:-} ]]; then
		bk_fail "$1" "$err" "$names"
		return 1
	fi
	if [[ -z $EN_KIND ]]; then
		# The manifest gets its name first: a snapshot is never there without it.
		bk_manifest "$part" "$type" "$mode" "$src" "$names"
		mv -f -- "$part.manifest" "$snap.manifest" && mv -f -- "$part" "$snap" || {
			rm -f -- "${snap:?}.manifest"
			BR_MSG="could not rename the finished snapshot"
			bk_fail "$1" "$err" "$names"
			return 1
		}
		read -r kb _ <<<"$(du -sk "$snap" 2>/dev/null)"
	else
		kb=$ER_KB
		BMAN=$ER_FILES
	fi
	BK_WHOLE=$snap BK_WHOLE_KB=$kb BK_PART=""
	bk_clear
	umask "$um"
	rm -f -- "${names:?}"

	# The destination's mount point, for the next run (bk_mount_gone), and the size
	# against the runs before.
	local end dur cfg bytes add=$kb gone=0 prevs="" ran="" good=1
	if [[ $dest == - ]]; then BMNT=""; else ut_free "$dest"; fi
	[[ -n $BMNT ]] && printf '%s|%s\n' "$dest" "$BMNT" >"$BK_STATE/$1.mount"
	read -r cfg _ <<<"$(printf '%s|%s|%s|%s|%s' "$type" "$src" "${J_EXCL[$i]}" "$mode" "$lvl" | cksum)"
	if [[ -n $EN_KIND ]]; then
		bytes=$ER_BYTES
	else bytes=${BCK#* }; fi
	if [[ -d $snap ]]; then
		bytes=$((${kb:-0} * 1024))
		if [[ -n $prev ]]; then # unchanged files are hard links: what this one added
			while read -r e _; do prevs=$e; done <<<"$(du -sk "$prev" "$snap" 2>/dev/null)"
			[[ $prevs =~ ^[0-9]+$ ]] && add=$prevs
		fi
	fi
	[[ $bytes =~ ^[0-9]+$ ]] || bytes=$((${kb:-0} * 1024))
	bk_shrunk "$1" "$cfg" "$bytes" "${BMAN:-0}"
	if [[ $BSH == 1 ]]; then
		warn="${warn:+$warn; }far smaller than the runs before: $BSH_MSG"
		BK_NOPING=1
		printf '%s\n' "${snap##*/}" >>"$BK_STATE/$1.small"
	fi

	# With age classes only a checked snapshot counts, so this one is checked now.
	if [[ -z $EN_KIND ]] && bk_classes "$raw"; then
		bk_say "checking ${snap##*/} …"
		bk_verify_file "$snap" "$type" "$src" || good=0
		bk_verdict "$1" "$snap" $((1 - good))
		((good)) || {
			warn="${warn:+$warn; }it did not pass its check: $BV_MSG"
			BK_NOPING=1
		}
	fi
	e=$BSH
	((good)) || e=1
	if ! bk_copy "$1" "$snap" "$keep" "$raw" "$e"; then
		warn="${warn:+$warn; }not copied to $CO_TO: $CO_ERR"
		BK_NOPING=1
	fi

	# Retention only after a good run. One that is far smaller may be half a backup:
	# it must not push out the last whole one, so the old ones stay this time.
	BRM=()
	if [[ $e == 1 || -n $EN_KIND ]]; then
		if [[ $e != 1 && $EN_BAD == 0 ]] && ((keep > 0)); then
			bk_list "$i"
			gone=${#BS[@]}
			# Never thrown away from a repository that is not sound.
			if en_check >/dev/null 2>&1 && en_keep "$keep" "$raw" >/dev/null 2>"$err" && en_list "$1"; then
				bk_list "$i"
				gone=$((gone - ${#BS[@]}))
			else
				gone=0
				warn="${warn:+$warn; }the repository did not pass its check, or the clean-up failed: nothing more was removed"
				BK_NOPING=1
			fi
		fi
	else bk_retain "$1" "$dest" "$keep" "$raw"; fi
	for e in ${BRM[@]+"${BRM[@]}"}; do
		bk_is_snap "${e##*/}" "$1" && [[ $e != "$snap" ]] || continue
		rm -rf -- "${e:?}" "${e:?}.manifest" && gone=$((gone + 1))
	done
	ran="keep $keep"
	bk_classes "$raw" && ran+=" and ${GC//|//} by day/week/month/year"
	((gone > 0)) && bk_say "retention: removed $gone old snapshot(s) ($ran)"

	bk_opt "$opts" post && { bk_hook post "$BO" "$1" "$snap" || {
		warn="${warn:+$warn; }$BR_MSG"
		BK_NOPING=1
	}; }

	end=${EPOCHSECONDS:-$(date +%s)}
	dur=$((end - t0))
	bk_kbh "$kb"
	rc=0
	[[ -n $warn ]] && rc=10
	msg="${BKH} in ${dur}s${info:+ ($info)}${warn:+ — $warn}"
	printf '%s|%s|%s|%s|%s|%s|%s\n' "$rc" "$t0" "$BK_HUMAN" "$dur" "${kb:-}" "$snap" "${msg//|/!}" >"$BK_STATE/$1.last"
	if [[ -n $warn ]]; then bk_log "$1" warn "$msg → ${snap##*/}"; else bk_log "$1" ok "$msg → ${snap##*/}"; fi
	bk_hist_add "$1" "$t0|$cfg|$bytes|${add:-0}|$dur|${BMAN:-0}|$BSH"
	((gone > 0)) && bk_log "$1" retain "removed $gone old snapshot(s), $ran"
	[[ -s $err ]] && ((BK_VERB)) && sed 's/^/  ! /' "$err" | tail -n 5
	rm -f -- "${err:?}"
	BK_WHOLE="" # from here on a signal has nothing to tell about this run
	bk_limit_off
	printf 'backed up %s: %s → %s\n' "$1" "$msg" "${snap##*/}"
	if [[ -n $warn ]]; then e=warn; else e=ok; fi
	bk_tell "$1" "$e" "$msg → ${snap##*/}"
	# A due drill, after the lock is gone: the next backup does not wait for it, and
	# its result does not change this one's.
	bk_drill_conf "$opts" "$type"
	bk_drill_read "$1"
	if [[ -z $DC_ERR ]] && bk_drill_due "${EPOCHSECONDS:-$(date +%s)}"; then
		bk_unlock
		bk_drill "$1"
	fi
	return 0
}

bk_trust_show() { # the hooks that wait, after bk_unc_load -> UNC_SEEN, the marker they were read from
	local i n=0 a
	UNC_SEEN=$(cat -- "$BK_UNC" 2>/dev/null)
	printf '\n  %s has commands that came with an import. They run as you:\n\n' "$BK_JOBS"
	bk_load
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		bk_blocked "${J_OPT[$i]}" "${J_RAW[$i]}" || UNC_BAD=""
		bk_seg "${J_OPT[$i]}" drill_query && bk_blocked_sql "$BO" && UNC_BAD+="${UNC_BAD:+, }drill_query $BO"
		[[ -n $UNC_BAD ]] || continue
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
	bk_clear
	rm -f -- "${2:?}" "${3:?}"
	local m=${BR_MSG:-failed}
	[[ -n $last ]] && m="$m: $last"
	printf '%s|%s|%s|%s|%s|%s|%s\n' 1 "${BK_EPOCH:-0}" "${BK_HUMAN:-?}" 0 "" "" "${m//|/!}" >"$BK_STATE/$1.last"
	bk_log "$1" failed "$m"
	printf '%s: %s\n' "$1" "$m"
	BK_END=$m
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

bk_verify_file() { # snapshot type source -> 0 ok / 1 bad ; BV_MSG ; the keys: after bk_crypt_conf
	local f=$1 type=$2 n=0 line h
	BV_MSG="" BV_ST=ok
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
	if ! bk_key_ok "$f"; then
		[[ $BMF_CK == *" "* ]] || {
			BV_MSG="encrypted, without a manifest, and it cannot be opened here: $KEY_WHY"
			return 1
		}
		BV_ST=sum
		BV_MSG="ok — the checksum fits; the content was not looked at: $KEY_WHY"
		return 0
	fi
	case ${f%.age} in *.gpg) h=${f%.gpg} ;; *) h=${f%.age} ;; esac
	if [[ $h != "$f" ]] && ! bk_dec "$f" >/dev/null 2>&1; then
		BV_MSG="it does not decrypt to its end: damaged"
		return 1
	fi
	case $h in
	*.tar.gz)
		bk_unz "$f" >/dev/null 2>&1 || {
			BV_MSG="gzip: the archive is damaged"
			return 1
		}
		local list
		list=$(bk_unz "$f" 2>/dev/null | tar -tf - 2>/dev/null) || {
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
			n=$(bk_toc "$f" 2>/dev/null | grep -vc '^;') || {
				BV_MSG="pg_restore cannot read the dump"
				return 1
			}
			BV_MSG="ok — pg_restore lists $n objects"
		else
			bk_dbsrc "${3:-$BMF_SRC}" postgres
			if [[ -n $BD_DOCKER ]] && command -v docker >/dev/null 2>&1; then
				n=$(bk_dec "$f" 2>/dev/null | bk_dk exec -i "$BD_DOCKER" sh -c "$BK_DRAIN" sh pg_restore -l 2>/dev/null | grep -vc '^;')
				((n > 0)) || {
					BV_MSG="pg_restore (in $BD_DOCKER) cannot read the dump"
					return 1
				}
				BV_MSG="ok — pg_restore (in $BD_DOCKER) lists $n objects"
			else
				h=$(bk_dec "$f" 2>/dev/null | head -c 5)
				[[ $h == PGDMP ]] || {
					BV_MSG="not a pg_dump custom-format file"
					return 1
				}
				BV_MSG="ok — checksum and PGDMP header (no pg_restore here for a full check)"
			fi
		fi
		;;
	*.sql.gz)
		bk_unz "$f" >/dev/null 2>&1 || {
			BV_MSG="gzip: the dump is damaged"
			return 1
		}
		h=$(bk_unz "$f" 2>/dev/null | tail -n 3)
		[[ $h == *"Dump completed"* ]] || {
			BV_MSG="the dump has no \"Dump completed\" line — it was cut short"
			return 1
		}
		BV_MSG="ok — gzip intact, dump completed"
		;;
	*.sqlite.gz)
		bk_unz "$f" >/dev/null 2>&1 || {
			BV_MSG="gzip: the copy is damaged"
			return 1
		}
		if command -v sqlite3 >/dev/null 2>&1; then
			# A plain copy for a moment: for this user only, and gone after Ctrl-C too.
			local t="${BK_STATE:?}/.verify.$$.sqlite"
			mkdir -p -- "$BK_STATE"
			h=$(
				trap 'rm -f -- "${t:?}"' EXIT
				trap 'exit 130' INT TERM HUP
				(umask 077 && bk_unz "$f" >"$t" 2>/dev/null)
				cd -- "$BK_STATE" && sqlite3 "${t##*/}" 'PRAGMA integrity_check;' 2>&1
			)
			[[ $h == ok ]] || {
				BV_MSG="integrity_check: ${h%%$'\n'*}"
				return 1
			}
			BV_MSG="ok — sqlite integrity_check passed"
		else
			BV_MSG="ok — gzip intact (no sqlite3 here for integrity_check)"
		fi
		;;
	*.archive.gz)
		bk_unz "$f" >/dev/null 2>&1 || {
			BV_MSG="gzip: the archive is damaged"
			return 1
		}
		mg_magic "$f" || {
			BV_MSG="not an archive of mongodump"
			return 1
		}
		BV_MSG="ok — gzip intact, mongodump header${BMF_FILES:+, $BMF_FILES collection(s)}"
		;;
	*.rdb.gz)
		bk_unz "$f" >/dev/null 2>&1 || {
			BV_MSG="gzip: the dump is damaged"
			return 1
		}
		h=$(bk_unz "$f" 2>/dev/null | head -c 5)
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

bk_verdict() { # id snapshot 0|1 : after a check, its result in state/verify.list and the log
	local st=$BV_ST # ok, or sum: an encrypted file that is as it was written, and no more is known
	(($3)) && st=bad
	mkdir -p -- "$BK_STATE"
	printf '%s|%s|%s|%s\n' "${2##*/}" "$st" "$BK_EPOCH" "${BV_MSG//|/!}" >>"$BK_STATE/verify.list"
	bk_log "$1" verify "${2##*/}: $BV_MSG"
}

bk_toc() { # dump : what pg_restore lists ; it stops early, the rest is read and dropped
	local -a p
	if [[ -n ${2:-} ]]; then bk_dec "$1" | bk_dk exec -i "$2" sh -c "$BK_DRAIN" sh pg_restore -l; else bk_dec "$1" | sh -c "$BK_DRAIN" sh pg_restore -l; fi
	p=("${PIPESTATUS[@]}")
	((p[0] == 0 && p[1] == 0))
}

bk_verify() { # id [file] -> exit code ; records the result in state/verify.list
	bk_path_fix
	bk_load || return 2
	bk_find "$1" || {
		printf '%s: no such job\n' "$1"
		return 2
	}
	local f=${2:-} rc st
	bk_crypt_conf "${J_RAW[$BI]}"
	bk_list "$BI"
	if [[ -z $f ]]; then
		((${#BS[@]})) || {
			printf '%s: no snapshots yet\n' "$1"
			return 1
		}
		f=${BS[${#BS[@]} - 1]}
	elif [[ -n $EN_KIND ]]; then
		f="$EN_KIND:/${f##*/}"
		en_row "$1" "${f##*/}" || {
			printf '%s: no snapshot named %s\n' "$1" "$2"
			return 2
		}
	else
		[[ $f == */* ]] || f="${J_DEST[$BI]%/}/$f" # the name --list shows
		[[ -e $f ]] || { # a wrong name says nothing about the snapshot: not recorded
			printf '%s: no snapshot named %s\n' "$1" "$2"
			return 2
		}
	fi
	bk_stamp
	BV_ST=ok
	if [[ -n $EN_KIND ]]; then en_verify "$1" "$f"; else bk_verify_file "$f" "${J_TYPE[$BI]}" "${J_SRC[$BI]}"; fi
	rc=$?
	if ((rc == 2)); then # says nothing about the snapshot: not recorded as its state
		bk_log "$1" verify "${f##*/}: not checked: $BV_MSG"
		printf '%s not checked: %s\n' "${f##*/}" "$BV_MSG"
		return 2
	fi
	st=ok
	((rc)) && st=bad
	bk_verdict "$1" "$f" "$rc"
	printf '%s %s: %s\n' "${f##*/}" "$st" "$BV_MSG"
	return "$rc"
}

# --- Settings of the drills and the destination (options field) ----------------------
bk_seg() { # options key -> BO ; as bk_opt, but spaces around a part do not hide it
	local p rest="$1;"
	BO=""
	while [[ -n $rest ]]; do
		p=${rest%%;*}
		rest=${rest#*;}
		p=${p#"${p%%[![:space:]]*}"}
		[[ $p == "$2="* ]] || continue
		p=${p#"$2="}
		BO=${p%"${p##*[![:space:]]}"}
		return 0
	done
	return 1
}

bk_drill_conf() { # options type -> DC_DAYS (0 = no schedule) DC_SQL DC_ERR (a setting that is not usable)
	local p k rest="$1;"
	DC_DAYS=0 DC_SQL="" DC_ERR=""
	if [[ $2 == elastic || $2 == wsl ]] && bk_seg "$1" drill && [[ -n $BO && $BO != no && $BO != off ]]; then
		dr_never "$2"
		DC_ERR="drill= is not for $2 jobs: $DRO"
		return 0
	fi
	while [[ -n $rest ]]; do # a misspelled key must not pass for "no drill wanted"
		p=${rest%%;*}
		rest=${rest#*;}
		p=${p#"${p%%[![:space:]]*}"}
		k=${p%%=*}
		case $k in drill | drill_query | drill_space | mount) ;; drill* | mount*) DC_ERR="unknown option \"$k\"" ;; esac
	done
	bk_seg "$1" drill
	case $BO in
	"" | no | off) ;;
	daily) DC_DAYS=1 ;;
	weekly) DC_DAYS=7 ;;
	monthly) DC_DAYS=30 ;;
	*)
		if [[ $BO =~ ^[0-9]{1,4}$ ]] && ((10#$BO > 0)); then DC_DAYS=$((10#$BO)); else DC_ERR="drill=$BO: daily, weekly, monthly or a number of days"; fi
		;;
	esac
	bk_seg "$1" mount && [[ $BO != no ]] && bk_unwin "$BO" && [[ $BU != /?* ]] && DC_ERR="mount=$BO: the path of a mount point, or no"
	bk_seg "$1" drill_space && [[ $BO != unchecked ]] && DC_ERR="drill_space=$BO: only \"unchecked\" is known"
	bk_seg "$1" drill_query || return 0
	local re='^([Ss][Ee][Ll][Ee][Cc][Tt]|[Ww][Ii][Tt][Hh])[[:space:](]'
	case $2 in
	postgres | mysql | sqlite)
		if [[ ! $BO =~ $re || $BO == *\\* || $BO == *[[:cntrl:]]* ]]; then
			DC_ERR="drill_query: one SELECT without a backslash"
		else DC_SQL=$BO; fi
		;;
	*) DC_ERR="drill_query is for postgres, mysql and sqlite" ;;
	esac
}

bk_mount_gone() { # id dest options -> 0 + BMG when the destination's file system is not mounted
	# Known from mount=PATH in the options, else from the last good run: it wrote
	# below mount point M, M is no mount point now, and the destination has fallen
	# back to the file system M was mounted on. Anything less is no evidence.
	local m="" d="" p known=0
	BMG=""
	if bk_seg "$3" mount; then
		[[ $BO == no ]] && return 1
		bk_unwin "$BO"
		[[ $BU == /?* ]] && bk_real "$BU" && m=${BRL%/} known=1
	fi
	if ((!known)) && [[ -r $BK_STATE/$1.mount ]]; then
		IFS='|' read -r d m <"$BK_STATE/$1.mount" || true
		[[ $d == "$2" ]] || return 1
	fi
	[[ $m == /?* ]] || return 1
	ut_free "$m"
	p=$BMNT
	[[ -n $p && $p != "$m" ]] || return 1
	if ((!known)); then
		ut_free "$2"
		[[ $BMNT == "$p" ]] || return 1
	fi
	BMG=$m
}

# --- Size and time of the past runs (state/<id>.hist) --------------------------------
# epoch|settings|bytes|added KB|seconds|files|flag, one line per good run. "settings"
# is a checksum of what decides the size: runs with other ones are not compared.
# flag: 1 far smaller than usual, 0 not, ? nothing to compare with, s too small to tell.
bk_median() { # numbers... -> BMED
	local i k t
	local -a a=("$@")
	for ((i = 1; i < ${#a[@]}; i++)); do
		t=${a[i]}
		for ((k = i; k > 0; k--)); do
			((a[k - 1] > t)) || break
			a[k]=${a[k - 1]}
		done
		a[k]=$t
	done
	BMED=${a[${#a[@]} / 2]:-0}
}

bk_shrunk() { # id settings bytes files -> BSH (the flag) BSH_MSG
	# Compared with the middle of the last 9 like runs, not with the last one: a
	# second partial backup is as small as the first. "Far smaller" is below half.
	# Dumps and archives drift by a few percent from day to day, and a clean-up
	# seldom removes half, while a lost folder, mount or database takes most of it.
	# Below 32 KB the frame of a dump outweighs its rows: nothing can be told.
	local e f b a s n x ub uf
	local -a bs=() fs=()
	BSH="?" BSH_MSG=""
	[[ -r $BK_STATE/$1.hist ]] || return 0
	while IFS='|' read -r e f b a s n x; do
		[[ $f == "$2" && $b =~ ^[0-9]{1,18}$ && $n =~ ^[0-9]{1,18}$ ]] || continue
		bs+=("$b") fs+=("$n")
	done <<EOT
$(tail -n 60 "$BK_STATE/$1.hist" 2>/dev/null)
EOT
	n=${#bs[@]}
	((n)) || return 0
	x=$((n > 9 ? n - 9 : 0))
	bk_median "${bs[@]:x}"
	ub=$BMED
	bk_median "${fs[@]:x}"
	uf=$BMED
	BSH=0
	if ((uf >= 10 && $4 * 2 < uf)); then
		BSH=1 BSH_MSG="$4 files, usually $uf"
	elif ((ub < 32768)); then
		((uf >= 10)) || BSH=s
	elif (($3 * 2 < ub)); then
		bk_kbh $(($3 / 1024))
		BSH_MSG=$BKH
		bk_kbh $((ub / 1024))
		BSH=1 BSH_MSG+=", usually $BKH"
	fi
	return 0
}

bk_hist_add() { # id line
	local f="$BK_STATE/$1.hist" n
	printf '%s\n' "$2" >>"$f" 2>/dev/null || return 0
	n=$(wc -l <"$f" 2>/dev/null)
	((n > 400)) && tail -n 200 "$f" >"$f.part.$$" 2>/dev/null && mv -f -- "$f.part.$$" "$f"
	return 0
}

# --- Restore drills (--drill, D, or after a run when drill= is due) ---------------------
# The newest snapshot is restored into a scratch folder or a scratch database, looked
# at and removed again. Three results: ok; bad = it does not restore; skip = not
# drilled, which says nothing about the snapshot and never counts as a pass.
#   state/<id>.drill   result|epoch|when|seconds|snapshot|last pass: epoch|when|text
#   state/<id>.scratch kind|name|source|user, written before the scratch thing is made and
#                      removed after it is gone: what a killed drill leaves is found again.
BK_DRILL_MIN=${BACKUP_DRILL_MIN:-240}
[[ $BK_DRILL_MIN =~ ^[1-9][0-9]{0,4}$ ]] || BK_DRILL_MIN=240
BK_DR_NAME='^toolbox_drill_[0-9a-f]{16}$'

# A client that ends before its input does breaks the connection docker has open, and
# that would hide its own exit code: inside a container the rest is read and dropped.
BK_DRAIN='"$@"; r=$?; cat >/dev/null 2>&1; exit $r'

# The mysql client inside a container; the password never appears in argv.
BK_MY_SH='U=$1; shift; if [ "$U" = root ]; then P="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}"; else P="${MYSQL_PASSWORD:-$MARIADB_PASSWORD}"; fi; C=$(command -v mysql || command -v mariadb) || { echo "no mysql client in the container" >&2; exit 127; }; MYSQL_PWD="$P" "$C" -u"$U" "$@"; r=$?; cat >/dev/null 2>&1; exit $r'

# What a mysqldump file holds: "T tables", "I inserts", "E 1" when it is there to its
# last line, "X reason" when a statement in
# it reaches past the database it is loaded into. mysqldump writes some itself: ALTER
# DATABASE by name around triggers after a change of the character set, GTID_PURGED.
BK_MY_AWK='
function deny(w) { if (x == "") { x = w == "" ? substr($0, 1, 80) : w; gsub(/[^ -~]/, "?", x) } }
/^\(/ { next }
{
	if ($0 != "") whole = ($0 ~ /^-- Dump completed/)
	s = toupper(substr($0, 1, 400))
	while (sub(/^[ \t]*\/\*M?![0-9]*[ \t]*/, "", s)) { }
	sub(/^[ \t]+/, "", s)
	if (s ~ /^\\- ENABLE THE SANDBOX MODE/ || s ~ /^--/ || s == "") next
	if (s ~ /^DELIMITER/) { body = (s !~ /^DELIMITER[ \t]+;[ \t]*$/); next }
	if (s ~ /^\\/ || s ~ /^(USE|GRANT|REVOKE|FLUSH|RESET|PURGE|INSTALL|UNINSTALL|CHANGE|SHUTDOWN|KILL|SOURCE|SYSTEM|CONNECT|LOAD)([ \t;`]|$)/) deny("")
	if (s ~ /^(START|STOP)[ \t]+(SLAVE|REPLICA|GROUP_REPLICATION|ALL)/) deny("")
	if (s ~ /^(CREATE|DROP|ALTER|RENAME)[ \t]+(OR[ \t]+REPLACE[ \t]+)?(DATABASE|SCHEMA|USER|ROLE|SERVER|TABLESPACE|LOGFILE|UNDO|RESOURCE|INSTANCE)/) deny("")
	if (s ~ /^SET[ \t]+(PASSWORD|DEFAULT[ \t]+ROLE|ROLE)/ || s ~ /^SET/ && s ~ /(^SET|,)[ \t]*(@@)?(GLOBAL|PERSIST|PERSIST_ONLY)[ \t.]/) deny("")
	if (s ~ /^(DROP|CREATE|ALTER|TRUNCATE|LOCK|INSERT|REPLACE|UPDATE|DELETE)[^`(]*`[^`]*`\./) deny("")
	if (s ~ /^CREATE/ && (e = index(s, " EVENT "))) {
		n = split("TRIGGER PROCEDURE FUNCTION TABLE VIEW SEQUENCE PACKAGE", k, " ")
		for (i = 1; i <= n; i++) if ((p = index(s, " " k[i] " ")) && p < e) e = 0
		if (e) deny("CREATE EVENT")
	}
	if (s ~ /^\).*ENGINE=/ || s ~ /^CREATE SEQUENCE.*ENGINE=/) {
		e = s; sub(/^.*[ )]ENGINE=/, "", e); sub(/[^A-Z0-9_].*$/, "", e)
		if (e !~ /^(INNODB|MYISAM|ARIA|MEMORY|CSV|ARCHIVE|BLACKHOLE|ROCKSDB|TOKUDB|COLUMNSTORE)$/) deny("ENGINE=" e)
	}
	if (s ~ /^\).*(DATA|INDEX) DIRECTORY/) deny("DATA DIRECTORY")
	if (!body && $0 ~ /^CREATE TABLE /) t++
	if (!body && s ~ /^(INSERT|REPLACE)/) ins++
}
END { printf "T %d\nI %d\nE %d\n", t, ins, whole; if (x != "") print "X " x }'

# Loads an RDB file into a redis server of its own: no port, no saving, its own folder.
# It needs as much memory as the live one, so that is looked at first.
# args: folder  in|have  KB for the file  checked|unchecked
BK_RD_SH='d=$1
if [ "$2" = in ]; then
	mkdir -m 700 "$d" || { echo "skip cannot make $d"; exit 0; }
	n=$(df -kP "$d" | awk "NR == 2 { print \$4 }")
	[ "${n:-0}" -gt "$3" ] || { echo "skip not enough space in the container"; exit 0; }
	cat >"$d/dump.rdb" || { echo "skip cannot write the copy"; exit 0; }
fi
cd "$d" || { echo "skip cannot enter $d"; exit 0; }
S=$(command -v redis-server || command -v valkey-server) && K=$(command -v redis-check-rdb || command -v valkey-check-rdb) &&
	C=$(command -v redis-cli || command -v valkey-cli) || { echo "skip redis-server and redis-check-rdb are needed"; exit 0; }
"$K" dump.rdb >check 2>&1 || {
	case $(cat check) in
	*"RDB format version"* | *odule*) w=skip ;;
	*) w=bad ;;
	esac
	echo "$w redis-check-rdb: $(grep -v -e "^\[info\]" -e "AUX FIELD" -e "^\[additional" -e "^--- " check | tail -n 1)"
	exit 0
}
want=$(awk "/keys read/ { a = \$2 } /already expired/ { b = \$2 } END { print a - b }" check)
ttl=$(awk "/^.info. [0-9]+ expires/ { print \$2 }" check)
[ "${want:-0}" -gt 0 ] || { echo "skip nothing to prove: the snapshot holds no key"; exit 0; }
if [ "$4" != unchecked ]; then
	use=$(sed -n "s/.*used-mem = .\([0-9]*\).*/\1/p" check)
	mem=$(awk "/^MemAvailable:/ { print \$2 }" /proc/meminfo 2>/dev/null)
	[ -n "$use" ] && [ -n "$mem" ] || { echo "skip cannot tell how much memory is free (drill_space=unchecked loads it anyway)"; exit 0; }
	[ "$mem" -gt $((use / 512 + 65536)) ] || { echo "skip not enough free memory for a second server: $((mem / 1024)) MB free, the data uses $((use / 1048576)) MB"; exit 0; }
fi
"$S" --port 0 --unixsocket s --unixsocketperm 700 --dir . --dbfilename dump.rdb --save "" --appendonly no --daemonize no >log 2>&1 &
p=$!
trap "kill -9 $p 2>/dev/null; exit 1" TERM INT HUP
i=0 r=""
while [ $i -lt 1800 ] && kill -0 $p 2>/dev/null; do
	r=$("$C" -s s ping 2>/dev/null)
	[ "$r" = PONG ] && break
	i=$((i + 1))
	sleep 1
done
if [ "$r" = PONG ]; then
	got=$("$C" -s s info keyspace | tr -d "\r" | sed -n "s/^db[0-9]*:keys=\([0-9]*\).*/\1/p" | awk "{ n += \$1 } END { print n + 0 }")
	if [ "$got" -gt 0 ] && [ $((got + ${ttl:-0})) -ge "$want" ]; then # a key may run out while it loads
		echo "ok loaded into a server of its own, $got keys"
	else echo "bad only $got of $want keys were loaded"; fi
else
	case $(cat log) in *odule* | *"emory"*) w=skip ;; *) w=bad ;; esac
	echo "$w redis did not load it: $(tail -n 1 log)"
fi
kill $p 2>/dev/null
wait $p 2>/dev/null
exit 0'

dr_do() { # cmd... : run it so that a signal is answered at once ; output in $DR_T.out / .err
	local rc
	set -m # a group of its own: what it starts ends with it
	"$@" >"$DR_T.out" 2>"$DR_T.err" </dev/null &
	DR_PID=$!
	set +m
	wait "$DR_PID"
	rc=$?
	DR_PID=""
	return "$rc"
}

dr_out() { # -> DRO, the first line dr_do printed
	DRO=""
	IFS= read -r DRO <"$DR_T.out" || true
	DRO=${DRO%$'\r'}
}

dr_kill() { # end the command dr_do runs, with all it started, and wait for that
	local i
	[[ -n ${DR_PID:-} ]] || return 0
	kill -TERM -- "-$DR_PID" 2>/dev/null
	for ((i = 0; i < 10; i++)); do
		kill -0 -- "-$DR_PID" 2>/dev/null || break
		sleep 1
	done
	kill -KILL -- "-$DR_PID" 2>/dev/null
	DR_PID=""
	return 0
}

dr_say() { # ok|bad|skip text -> DR_RES DR_MSG ; 1 unless ok
	DR_RES=$1 DR_MSG=${2//[[:cntrl:]]/ }
	[[ $1 == ok ]]
}

dr_err() { # what-failed : the last command's error, as "bad", or "skip" when it is not about the snapshot
	local l last="" first="" w=bad
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -n $l && $l != *"Using a password"* ]] || continue
		[[ -z $first && $l == *[Ee][Rr][Rr][Oo][Rr]* ]] && first=$l
		last=$l
	done <"$DR_T.err"
	l=${first:-$last}
	case $(head -c 20000 "$DR_T.err" 2>/dev/null) in
	*"No space left"* | *"could not extend file"* | *"is full"* | *"rrcode: 28"* | *[Aa]"ccess denied"* | *"ermission denied"* | *"must be owner"* | *"must be superuser"* | \
		*"command denied"* | *"nrecognized option"* | *"llegal option"* | *"nvalid option"* | *"unknown option"* | *"unsupported version"* | *"is not available"* | \
		*"onnection refused"* | *"annot connect"* | *"t connect to"* | *"could not connect"* | *"gone away"* | *"terminating connection"* | *"ost connection"* | \
		*"server closed the connection"* | *"o such container"* | *"is not running"* | *"Docker daemon"* | *"docker daemon"* | *"onnection reset"* | *"error during connect"* | *"no such module"* | *"no such collation"*) w=skip ;;
	esac
	dr_say "$w" "$1${l:+: ${l:0:300}}"
}

dr_pg() { # program db args... : a postgres client of the job's server, connected to db
	local p=$1 d=$2
	local -a c=()
	shift 2
	[[ $p == psql ]] && c=(-X -q -A -t -v ON_ERROR_STOP=1)
	if [[ -n $BD_DOCKER ]]; then
		bk_dk exec -i -e "PGAPPNAME=$DR_NAME" -e PGCONNECT_TIMEOUT=10 "$BD_DOCKER" sh -c "$BK_DRAIN" sh "$p" -U "${BD_USER:-postgres}" -d "$d" ${c[@]+"${c[@]}"} "$@"
		return $? # in a signal handler a bare return gives the status from before the signal
	fi
	[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
	[[ -n $BD_PORT ]] && c+=(-p "$BD_PORT")
	[[ -n $BD_USER ]] && c+=(-U "$BD_USER")
	PGAPPNAME=$DR_NAME PGCONNECT_TIMEOUT=10 "$p" -w -d "$d" ${c[@]+"${c[@]}"} "$@"
}

dr_my() { # db args... : the mysql client of the job's server ; db "" = none
	local d=$1 m
	local -a c=()
	shift
	if [[ -n $BD_DOCKER ]]; then
		bk_dk exec -i "$BD_DOCKER" sh -c "$BK_MY_SH" sh "${BD_USER:-root}" --connect-timeout=10 -A -N -B "$@" ${d:+"$d"}
		return $?
	fi
	m=$(command -v mysql 2>/dev/null || command -v mariadb 2>/dev/null)
	[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
	[[ -n $BD_PORT ]] && c+=(-P "$BD_PORT")
	[[ -n $BD_USER ]] && c+=(-u "$BD_USER")
	"$m" ${c[@]+"${c[@]}"} --connect-timeout=10 -A -N -B "$@" ${d:+"$d"}
}

dr_pg_load() { dr_pg pg_restore "$DR_NAME" --exit-on-error --no-owner --no-privileges --no-comments --no-security-labels --no-publications --no-subscriptions --no-tablespaces < <(bk_dec "$1"); }
# A dump without its events: in a drill they would start to run, on the live server.
dr_my_text() { bk_unz "$1" | LC_ALL=C awk '/^-- Dumping events for database/ { off = 1 } /^-- (Dumping routines for database|Dump completed)/ { off = 0 } !off'; }
dr_my_load() { dr_my_text "$1" | dr_my "$DR_NAME" --binary-mode; }
dr_my_look() { dr_my_text "$1" | LC_ALL=C awk "$BK_MY_AWK"; }
dr_cksum() { cksum <"$1"; }
dr_untar() { bk_unz "$1" | tar -xof - -C "$2"; }
dr_unzip() { bk_unz "$1" >"$2"; }
dr_bytes() { # file : the size it unpacks to ; fails when gzip does
	local -a p
	bk_unz "$1" | wc -c
	p=("${PIPESTATUS[@]}")
	return "${p[0]}"
}
# The names, and the lines they take: a name may hold a line break, which GNU tar
# lists escaped and busybox tar as it is. Without the folder itself.
dr_count() { cd -- "$1" && echo "$(($(find . -exec sh -c 'for f do echo; done' sh {} + | wc -l) - 1)) $(($(find . | wc -l) - 1))"; }
dr_files() { cd -- "$1" && find . -type f | wc -l; }
dr_sqlite() { # folder sql : no ~/.sqliterc, which could open another file
	cd -- "$1" && HOME="$1" XDG_CONFIG_HOME="$1" sqlite3 -batch -readonly copy.sqlite "$2"
}
dr_redis_dk() { # image file name KB : a container of the live one's image, without a network
	bk_dk run --rm -i --network none --name "$3" --entrypoint sh "$1" -c "$BK_RD_SH" sh "/tmp/$3" in "$4" "$DR_ANY" < <(bk_unz "$2")
}

dr_room() { # KB needed, free KB (or ""), where : 1 + skip when it does not fit or nobody can tell
	local need=$(($1 + DR_MARGIN)) a
	if [[ ! $2 =~ ^[0-9]+$ ]]; then
		[[ $DR_ANY == unchecked ]] && return 0
		dr_say skip "cannot tell how much space is free $3 (drill_space=unchecked restores anyway)"
		return 1
	fi
	(($2 >= need)) && return 0
	bk_kbh "$2"
	a=$BKH
	bk_kbh "$need"
	dr_say skip "not enough space $3: $a free, about $BKH needed"
}

dr_note() { # kind : write down what is about to be made ; 1 when that cannot be written
	local n=$DR_NAME
	[[ $1 != dir ]] || n=$DR_DIR
	printf '%s|%s|%s|%s|%s\n' "$1" "$n" "$DR_SRC" "${BD_USER:-}" "${DR_DIR:+dir}" >"$DR_JRN" 2>/dev/null && return 0
	dr_say skip "cannot write $DR_JRN"
}

dr_mkdir() { # the scratch folder, beside the snapshots -> DR_DIR
	DR_DIR="$DR_DEST/.$DR_NAME"
	[[ ! -e $DR_DIR && ! -L $DR_DIR ]] || {
		dr_say skip "$DR_DIR exists already"
		return 1
	}
	dr_note dir || return 1
	(umask 077 && mkdir -- "$DR_DIR") 2>"$DR_T.err" || {
		dr_err "cannot make a scratch folder"
		DR_RES=skip
		return 1
	}
}

dr_drop() { # remove what $DR_JRN names, and only that ; 1 = DR_LEFT is still there
	local kind name src user more type i l
	DR_LEFT=""
	[[ -e $DR_JRN ]] || return 0
	IFS='|' read -r kind name src user more <"$DR_JRN" || true
	DR_LEFT=${name:-$DR_JRN}
	case $kind in
	dir)
		[[ ${name##*/.} =~ $BK_DR_NAME && $name == /* && ! -L $name ]] || return 1
		if [[ -d $name ]]; then
			chmod -R u+rwX "$name" 2>/dev/null # a folder that was read-only in the source
			rm -rf -- "$name" 2>/dev/null
		elif [[ ! -d ${name%/*} ]] || bk_mount_gone "$BK_ID" "$DR_DEST" "$DR_OPT"; then
			return 1 # its disk is away, and it comes back with it
		fi
		[[ ! -e $name ]] || return 1
		;;
	redis | container)
		[[ $name =~ $BK_DR_NAME ]] || return 1
		l=$(bk_dk ps -a --filter "name=^/$name\$" --format '{{.Names}}' 2>/dev/null) || return 1
		[[ $l != "$name" ]] || bk_dk rm -f -v "$name" >/dev/null 2>&1 || {
			# --rm may have been faster
			sleep 2
			l=$(bk_dk ps -a --filter "name=^/$name\$" --format '{{.Names}}' 2>/dev/null) && [[ -z $l ]] || return 1
		}
		;;
	postgres | mysql)
		[[ $name =~ $BK_DR_NAME ]] || return 1
		local BD_DOCKER BD_USER BD_HOST BD_PORT BD_DB DR_NAME=$name
		bk_dbsrc "$src" "$kind"
		BD_USER=$user
		[[ $BD_DB != "$name" ]] || return 1
		if [[ $kind == postgres ]]; then
			# A CREATE DATABASE that was cut off may still run in the server: its
			# connections carry the scratch name, end them and wait. Only our own: a role
			# may not end an autovacuum worker, and DROP DATABASE does that itself.
			for ((i = 0; i < 10; i++)); do
				l=$(dr_pg psql "$DR_ADM" -c "SELECT count(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE pid <> pg_backend_pid() AND usename = current_user AND (datname = '$name' OR application_name = '$name')" 2>/dev/null </dev/null) || return 1
				[[ ${l%$'\r'} == 0 ]] && break
				sleep 1
			done
			dr_pg psql "$DR_ADM" -c "DROP DATABASE IF EXISTS $name" >/dev/null 2>&1 </dev/null
			l=$(dr_pg psql "$DR_ADM" -c "SELECT count(*) FROM pg_database WHERE datname = '$name'" 2>/dev/null </dev/null)
		else
			for i in $(dr_my "" -e "SELECT id FROM information_schema.processlist WHERE db = '$name'" 2>/dev/null </dev/null | tr -dc '0-9\n'); do
				dr_my "" -e "KILL $i" >/dev/null 2>&1 </dev/null
			done
			dr_my "" -e "DROP DATABASE IF EXISTS \`$name\`" >/dev/null 2>&1 </dev/null
			l=$(dr_my "" -e "SELECT count(*) FROM information_schema.schemata WHERE schema_name = '$name'" 2>/dev/null </dev/null)
		fi
		[[ ${l%$'\r'} == 0 ]] || return 1
		# A drill of every database has its files in a folder of the same name (dr_all).
		i="$DR_DEST/.$name"
		if [[ -n ${DR_KEEP:-} ]]; then
			printf 'dir|%s||\n' "$i" >"$DR_JRN" && DR_LEFT=""
			return
		fi
		if [[ -n $more || -d $i ]]; then # the same care as for any scratch folder: its disk may be away
			printf 'dir|%s||\n' "$i" >"$DR_JRN" || return 1
			dr_drop
			return
		fi
		;;
	*) return 1 ;;
	esac
	rm -f -- "$DR_JRN"
	DR_LEFT=""
}

dr_free_at() { # folder on the database server -> BFREE, "" when it cannot be seen from here
	BFREE=""
	[[ $1 == /?* ]] || return 0
	if [[ -n $BD_DOCKER ]]; then
		ut_df_read <<<"$(bk_dk exec "$BD_DOCKER" df -kP "$1" 2>/dev/null)"
	else
		case $BD_HOST in "" | localhost | 127.* | ::1 | /*) [[ -d $1 ]] && ut_free "$1" ;; esac
	fi
	return 0
}

dr_rows() { # cmd... : the job's own query on the scratch copy
	local t=$1
	shift
	if [[ -z $DC_SQL ]]; then
		dr_say ok "$t (no row count: drill_query is not set)"
		return
	fi
	dr_do "$@" || {
		dr_err "$t, but the row-count query failed"
		[[ $DR_RES == skip ]] || DR_RES=bad
		return 1
	}
	dr_out
	if [[ $DRO =~ ^[0-9]{1,18}$ ]] && ((10#$DRO > 0)); then
		dr_say ok "$t, the query counts $DRO"
	else dr_say bad "$t, but the row-count query gives \"${DRO:0:40}\""; fi
}

dr_folder() { # snapshot
	local need n
	if [[ -d $1 ]]; then
		dr_do du -sk "$1"
		dr_out
		need=${DRO%%[!0-9]*}
	else
		dr_do dr_bytes "$1" || {
			dr_say bad "gzip cannot unpack the archive to its end"
			return
		}
		dr_out
		need=${DRO//[!0-9]/}
		need=$((${need:-0} / 1024 + ${BMF_FILES:-0} * 4))
	fi
	ut_free "$DR_DEST"
	dr_room "${need:-0}" "$BFREE" "in $DR_DEST" && dr_mkdir || return
	if [[ -d $1 ]]; then
		dr_do cp -RP "$1/." "$DR_DIR" || {
			dr_err "not every file can be read back"
			return
		}
		dr_do dr_files "$DR_DIR"
		dr_out
		n=${DRO//[!0-9]/}
	else
		dr_do dr_untar "$1" "$DR_DIR" || {
			dr_err "tar cannot restore it"
			return
		}
		dr_do dr_count "$DR_DIR"
		dr_out
		n=${DRO%% *}
		[[ ${DRO#* } != "$BMF_FILES" ]] || n=$BMF_FILES
	fi
	if [[ $n != "$BMF_FILES" ]]; then
		dr_say bad "${n:-0} entries were restored, the manifest has $BMF_FILES"
		return
	fi
	dr_do dr_files "$DR_DIR"
	dr_out
	if ((${DRO//[!0-9]/} == 0)); then
		dr_say skip "nothing to prove: the snapshot holds no file"
	elif [[ -d $1 ]]; then
		dr_say ok "restored, all $n file(s) there (a folder snapshot has no checksums to compare)"
	else dr_say ok "restored, all $n entries there"; fi
}

dr_lite() { # snapshot
	local need n
	command -v sqlite3 >/dev/null 2>&1 || {
		dr_say skip "sqlite3 is not installed"
		return
	}
	dr_do dr_bytes "$1" || {
		dr_say bad "gzip cannot unpack the copy to its end"
		return
	}
	dr_out
	need=${DRO//[!0-9]/}
	ut_free "$DR_DEST"
	dr_room $((${need:-0} / 1024)) "$BFREE" "in $DR_DEST" && dr_mkdir || return
	dr_do dr_unzip "$1" "$DR_DIR/copy.sqlite" || {
		dr_err "cannot unpack it"
		return
	}
	dr_do dr_sqlite "$DR_DIR" "PRAGMA integrity_check" || {
		dr_err "sqlite cannot read it"
		return
	}
	dr_out
	[[ $DRO == ok ]] || {
		dr_say bad "integrity_check: ${DRO:0:200}"
		return
	}
	dr_do dr_sqlite "$DR_DIR" "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"
	dr_out
	n=$DRO
	if [[ ! $n =~ ^[1-9][0-9]*$ ]]; then
		dr_say skip "nothing to prove: the snapshot holds no table"
		return
	fi
	dr_rows "restored, integrity_check ok, $n table(s)" dr_sqlite "$DR_DIR" "$DC_SQL"
}

dr_postgres() { # snapshot
	local q="'" live need dir like tables n ext
	local rel="FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname <> 'information_schema' AND n.nspname !~ '^pg_'"
	if [[ -z $BD_DOCKER ]] && ! { command -v psql && command -v pg_restore; } >/dev/null 2>&1; then
		dr_say skip "psql and pg_restore are not installed"
		return
	fi
	dr_do bk_toc "$1" "$BD_DOCKER" || {
		dr_err "pg_restore cannot read the dump"
		return
	}
	# Code in these can act outside the database it is loaded into.
	ext=$(LC_ALL=C awk '/^[0-9]+; [0-9]+ [0-9]+ (EXTENSION|PROCEDURAL LANGUAGE) - / { n = ($4 == "EXTENSION") ? $6 : $7; if (n ~ /^(dblink|[a-z0-9_]*_fdw|pg_cron|pg_background|pg_net|http|plpython[23]?u|plperlu|pltclu|plsh|pljavau?|pglogical.*|citus.*|timescaledb.*|aws_.*)$/) { print n; exit } }' "$DR_T.out")
	tables=$(LC_ALL=C awk '/^[0-9]+; [0-9]+ [0-9]+ TABLE / && $5 != "DATA" && $5 != "ATTACH" { n++ } END { print n + 0 }' "$DR_T.out")
	if [[ -n $ext ]]; then
		dr_say skip "the dump uses $ext, which can act outside a scratch database while it is restored"
		return
	elif [[ $tables == 0 ]]; then
		dr_say skip "nothing to prove: the dump holds no table"
		return
	fi
	live=${BD_DB//$q/$q$q}
	DR_ADM=postgres
	dr_do dr_pg psql postgres -c "SELECT 1" || {
		DR_ADM=$BD_DB # a server without a database "postgres": create it from the job's own
		dr_do dr_pg psql "$DR_ADM" -c "SELECT 1" || {
			dr_err "cannot log in to the server"
			DR_RES=skip
			return
		}
	}
	# What the live one is like; nothing is written there.
	dr_do dr_pg psql "$DR_ADM" -c "SELECT pg_database_size(oid) / 1024 || ' ' || format('ENCODING %L LC_COLLATE %L LC_CTYPE %L', pg_encoding_to_char(encoding), datcollate, datctype) FROM pg_database WHERE datname = '$live'"
	dr_out
	need=${DRO%% *} like=${DRO#* }
	if [[ ! $need =~ ^[0-9]+$ ]]; then # the live one is gone: a dump is packed, about 10:1 at most
		read -r need _ <<<"$(du -sk "$1" 2>/dev/null)"
		need=$((${need:-0} * 10)) like=""
	fi
	dr_do dr_pg psql "$DR_ADM" -c "SELECT current_setting('data_directory')"
	dr_out
	dr_free_at "$DRO"
	# Twice: the tables, and the write-ahead log of filling them.
	dr_room $((need * 2)) "$BFREE" "on the database server" && dr_note postgres || return
	dr_do dr_pg psql "$DR_ADM" -c "CREATE DATABASE $DR_NAME TEMPLATE template0 $like" || {
		dr_err "cannot make a scratch database"
		DR_RES=skip
		return
	}
	dr_do dr_pg psql "$DR_NAME" -c "SELECT current_database() || ' ' || (SELECT count(*) $rel)"
	dr_out
	[[ $DRO == "$DR_NAME 0" ]] || {
		dr_say skip "not connected to the empty scratch database (got \"${DRO:0:60}\"): nothing was restored"
		return
	}
	dr_do dr_pg_load "$1" || {
		dr_err "pg_restore failed"
		return
	}
	dr_do dr_pg psql "$DR_NAME" -c "SELECT count(*) || ' ' || count(*) FILTER (WHERE c.relkind = 'r' AND pg_relation_size(c.oid) > 0) $rel AND c.relkind IN ('r', 'p')"
	dr_out
	n=${DRO%% *}
	if [[ ! $n =~ ^[0-9]+$ ]] || ((n < tables)); then
		dr_say bad "${n:-0} tables were restored, the dump lists $tables"
		return
	elif [[ ${DRO#* } == 0 ]]; then
		dr_say skip "nothing to prove: $n tables were restored and all are empty"
		return
	fi
	# Three statements in one session: the query cannot write, not even here.
	dr_rows "restored, $n table(s)" dr_pg psql "$DR_NAME" -c "SET statement_timeout = '30min'" -c "SET default_transaction_read_only = on" -c "$DC_SQL"
}

dr_mysql() { # snapshot
	local q="'" live need like="" tables ins why whole n l
	if [[ -z $BD_DOCKER ]] && ! { command -v mysql || command -v mariadb; } >/dev/null 2>&1; then
		dr_say skip "the mysql client is not installed"
		return
	fi
	dr_do dr_bytes "$1" || {
		dr_say bad "gzip cannot unpack the dump to its end"
		return
	}
	dr_do dr_my_look "$1"
	while read -r n l; do case $n in T) tables=$l ;; I) ins=$l ;; E) whole=$l ;; X) why=$l ;; esac done <"$DR_T.out"
	if [[ -n ${why:-} ]]; then
		dr_say skip "the dump reaches past its own database: $why"
		[[ $why == *GTID_PURGED* ]] && DR_MSG+=" (set-gtid-purged=OFF under [mysqldump] in my.cnf leaves it out)"
		return 1
	elif [[ ${whole:-0} != 1 ]]; then
		dr_say bad "the dump has no \"Dump completed\" line: it was cut short"
		return
	elif [[ ! ${tables:-} =~ ^[1-9] || ! ${ins:-} =~ ^[1-9] ]]; then
		dr_say skip "nothing to prove: the dump holds ${tables:-no} tables and ${ins:-no} rows"
		return
	fi
	l=" ${DC_SQL//[\` ]/ }"
	shopt -s nocasematch
	[[ ${l// ./.} == *[!a-z0-9_\$]"$BD_DB."* || ${l// ./.} == *[!a-z0-9_\$]"$BD_DB ."* ]] && why=1
	shopt -u nocasematch
	if [[ -n ${why:-} ]]; then
		dr_say skip "drill_query names the live database $BD_DB, so it would count there: leave the name out"
		return
	fi
	live=${BD_DB//$q/$q$q}
	dr_do dr_my "" -e "SELECT @@datadir" || {
		dr_err "cannot log in to the server"
		DR_RES=skip
		return
	}
	dr_out
	dr_free_at "$DRO"
	dr_do dr_my "" -e "SELECT ceil(coalesce(sum(data_length + index_length), 0) / 1024) FROM information_schema.tables WHERE table_schema = '$live'"
	dr_out
	need=$DRO
	dr_do dr_bytes "$1"
	dr_out
	l=$((${DRO//[!0-9]/} / 1024)) # the live one may be empty or gone: never less than the text
	[[ $need =~ ^[0-9]{1,15}$ ]] && ((need > l)) || need=$l
	dr_room $((need * 2)) "$BFREE" "on the database server" || return
	dr_do dr_my "" -e "SELECT concat(default_character_set_name, ' ', default_collation_name) FROM information_schema.schemata WHERE schema_name = '$live'"
	dr_out
	[[ $DRO =~ ^([a-zA-Z0-9_]+)\ ([a-zA-Z0-9_]+)$ ]] && like="CHARACTER SET ${BASH_REMATCH[1]} COLLATE ${BASH_REMATCH[2]}"
	dr_note mysql || return
	# Without IF NOT EXISTS: one that is there already is refused by the server.
	dr_do dr_my "" -e "CREATE DATABASE \`$DR_NAME\` $like" || {
		dr_err "cannot make a scratch database"
		DR_RES=skip
		return
	}
	local cnt="SELECT concat(coalesce(database(), '-'), ' ', (SELECT count(*) FROM information_schema.tables WHERE table_schema = '$DR_NAME' AND table_type IN ('BASE TABLE', 'SYSTEM VERSIONED')))"
	dr_do dr_my "$DR_NAME" -e "$cnt"
	dr_out
	[[ $DRO == "$DR_NAME 0" ]] || {
		dr_say skip "not connected to the empty scratch database (got \"${DRO:0:60}\"): nothing was restored"
		return
	}
	dr_do dr_my_load "$1" || {
		dr_err "the dump does not load"
		return
	}
	dr_do dr_my "$DR_NAME" -e "$cnt"
	dr_out
	n=${DRO#* }
	[[ $n == "$tables" ]] || {
		dr_say bad "${n:-0} tables were restored, the dump has $tables"
		return
	}
	dr_rows "restored, $n table(s)" dr_my "$DR_NAME" -e "SET SESSION TRANSACTION READ ONLY; $DC_SQL"
}

dr_redis() { # snapshot
	local need img
	dr_do dr_bytes "$1" || {
		dr_say bad "gzip cannot unpack the dump to its end"
		return
	}
	dr_out
	need=$((${DRO//[!0-9]/} / 1024))
	if [[ -n $BD_DOCKER ]]; then
		dr_do bk_dk inspect -f '{{.Image}}' "$BD_DOCKER" || {
			dr_err "cannot look at the container"
			DR_RES=skip
			return
		}
		dr_out
		img=$DRO
		dr_note redis || return
		dr_do dr_redis_dk "$img" "$1" "$DR_NAME" $((need + DR_MARGIN)) || {
			dr_err "the scratch container ended early"
			DR_RES=skip
			return
		}
	else
		ut_free "$DR_DEST"
		dr_room "$need" "$BFREE" "in $DR_DEST" && dr_mkdir || return
		dr_do dr_unzip "$1" "$DR_DIR/dump.rdb" || {
			dr_err "cannot unpack it"
			return
		}
		dr_do sh -c "$BK_RD_SH" sh "$DR_DIR" have 0 "$DR_ANY"
	fi
	dr_out
	case $DRO in
	"ok "* | "bad "* | "skip "*) dr_say "${DRO%% *}" "${DRO#* }" ;;
	*) dr_say skip "no answer from the scratch redis server" ;;
	esac
}

bk_drill_read() { # id -> DS_RES DS_AT DS_WHEN DS_SECS DS_SNAP DS_PASS (epoch, 0 = never) DS_PWHEN DS_MSG
	DS_RES="" DS_AT=0 DS_WHEN="" DS_SECS="" DS_SNAP="" DS_PASS=0 DS_PWHEN="" DS_MSG=""
	[[ -r $BK_STATE/$1.drill ]] || return 0
	IFS='|' read -r DS_RES DS_AT DS_WHEN DS_SECS DS_SNAP DS_PASS DS_PWHEN DS_MSG <"$BK_STATE/$1.drill" || true
	[[ $DS_AT =~ ^[0-9]{1,12}$ ]] || DS_AT=0
	[[ $DS_PASS =~ ^[0-9]{1,12}$ ]] || DS_PASS=0
}

bk_drill_due() { # after bk_drill_conf and bk_drill_read: now -> 0 when the run that just ended should drill
	((DC_DAYS > 0)) || return 1
	((DS_AT > $1)) && return 0 # the clock went back
	# Six hours early, so that a run at the same time each day is not a day late.
	# After a failed or skipped drill: again, but not with every run of a busy job.
	if [[ $DS_RES == ok ]]; then (($1 - DS_PASS >= DC_DAYS * 86400 - 21600)); else (($1 - DS_AT >= 64800)); fi
}

dr_write() { # id result text [seconds]
	local m=${3//|/!} f="$BK_STATE/$1.drill"
	printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$2" "$BK_EPOCH" "$BK_HUMAN" "${4:-0}" "${DR_SNAP##*/}" "$DS_PASS" "$DS_PWHEN" "$m" >"$f.part.$$" 2>/dev/null &&
		mv -f -- "$f.part.$$" "$f"
}

dr_end() { # [text] : a signal, the time limit or the normal end: clean up, write the result
	local secs st
	trap '' INT TERM HUP
	dr_kill
	[[ -n ${DR_DOG:-} ]] && kill -TERM -- "-$DR_DOG" 2>/dev/null
	DR_DOG=""
	[[ -e $DR_T.late ]] && set -- "it took longer than $BK_DRILL_MIN minutes (BACKUP_DRILL_MIN)"
	[[ -n ${1:-} ]] && dr_say skip "$1"
	dr_drop || DR_MSG+="; $DR_LEFT could not be removed, the next drill tries again"
	secs=$((${EPOCHSECONDS:-$(date +%s)} - BK_EPOCH))
	# Only now: dr_drop still reports through DR_RES what the drill found.
	[[ $DR_RES == ok ]] && DS_PASS=$BK_EPOCH DS_PWHEN=$BK_HUMAN
	dr_write "$BK_ID" "$DR_RES" "$DR_MSG" "$secs"
	case $DR_RES in ok) st="drill ok" ;; bad) st="drill failed" ;; *) st="not drilled" ;; esac
	bk_log "$BK_ID" drill "$st: ${DR_SNAP##*/}: $DR_MSG (${secs}s)"
	rm -f -- "$DR_T.out" "$DR_T.err" "$DR_T.late"
	bk_unlock
	trap - INT TERM HUP
	printf '%s: %s: %s\n' "$BK_ID" "$st" "$DR_MSG"
	case $DR_RES in ok) return 0 ;; bad) return 1 ;; esac
	return 5
}

bk_drill() { # id -> 0 passed, 1 failed, 2 unknown job, 3 already running, 5 not drilled
	local i type h n
	bk_path_fix
	BK_ID=$1
	bk_load || {
		printf '%s: cannot read %s\n' "$1" "$BK_JOBS"
		return 2
	}
	bk_find "$1" || {
		printf '%s: no such job in %s\n' "$1" "$BK_JOBS"
		return 2
	}
	i=$BI type=${J_TYPE[$BI]}
	[[ -z ${J_BAD[$i]} ]] || {
		printf '%s: bad job line: %s\n' "$1" "${J_BAD[$i]}"
		return 2
	}
	bk_stamp
	bk_gate "restore the newest snapshot of $1 into a scratch copy and remove that" || {
		bk_log "$1" skipped "drill: dry run or read-only mode"
		return 5
	}
	mkdir -p -- "$BK_STATE" 2>/dev/null
	# "~" cannot be in a job id: a lock of its own, the next backup does not wait for a drill.
	bk_lock "$1~drill" || {
		printf '%s: a drill is already running (pid %s)\n' "$1" "$BK_LOCKPID"
		return 3
	}
	DR_PID="" DR_DOG="" DR_DIR="" DR_SNAP="" DR_ADM=postgres DR_LEFT=""
	DR_DEST=${J_DEST[$i]} DR_SRC=${J_SRC[$i]} DR_OPT=${J_OPT[$i]}
	DR_T="$BK_STATE/.drill.$1~$$" DR_JRN="$BK_STATE/$1.scratch"
	dr_say skip "it did not get to an end"
	bk_drill_read "$1"
	trap 'bk_unlock' EXIT
	trap 'i=130; [[ -e $DR_T.late ]] && i=5; dr_end "interrupted"; exit "$i"' INT TERM HUP
	rm -f -- "$BK_STATE/.drill.$1~"* 2>/dev/null # "~": job a must not match job a.b
	bk_drill_conf "${J_OPT[$i]}" "$type"
	bk_unc_load
	if [[ -n $DC_ERR ]]; then
		dr_end "a setting is not usable: $DC_ERR"
		return
	elif bk_blocked_sql "$DC_SQL"; then
		dr_end "its drill_query came with an import and is not confirmed (toolbox backup --trust)"
		return
	elif bk_mount_gone "$1" "$DR_DEST" "${J_OPT[$i]}"; then
		dr_end "the destination is not mounted: $BMG"
		return
	fi
	# What an earlier drill left behind goes first, or nothing new is made.
	if [[ -e $DR_JRN ]]; then
		for DR_ADM in postgres ""; do
			[[ -n $DR_ADM ]] || { bk_dbsrc "$DR_SRC" "$type" && DR_ADM=$BD_DB; }
			dr_drop && break
		done
		[[ -z $DR_LEFT ]] || {
			dr_end "$DR_LEFT of an earlier drill cannot be removed"
			return
		}
	fi
	bk_crypt_conf "${J_RAW[$i]}"
	bk_list "$i"
	((${#BS[@]})) || {
		dr_end "there is no snapshot"
		return
	}
	DR_SNAP=${BS[${#BS[@]} - 1]}
	DR_ANY=checked
	bk_seg "${J_OPT[$i]}" drill_space && DR_ANY=$BO
	DR_MARGIN=$BK_MINFREE_MB
	bk_opt "${J_OPT[$i]}" min_free && [[ $BO =~ ^[0-9]{1,9}$ ]] && DR_MARGIN=$((10#$BO))
	DR_MARGIN=$((DR_MARGIN * 1024))
	h=$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -dc '0-9a-f')
	DR_NAME=toolbox_drill_$h
	[[ $DR_NAME =~ $BK_DR_NAME ]] || {
		dr_end "no random name for the scratch copy (/dev/urandom)"
		return
	}
	dr_write "$1" started "started" # until the end is written: a drill that was killed
	set -m
	(
		# In short steps: once the runner is gone its number may belong to somebody else.
		for ((n = 0; n < BK_DRILL_MIN * 4; n++)); do
			sleep 15
			kill -0 $$ 2>/dev/null || exit 0
		done
		: >"$DR_T.late"
		kill -TERM $$
	) >/dev/null 2>&1 </dev/null &
	DR_DOG=$!
	set +m
	bk_say "drill    ${DR_SNAP##*/} as $DR_NAME …"
	# The manifest proves that this is the file the run wrote.
	bk_mf_read "$DR_SNAP.manifest"
	if [[ -n $EN_KIND ]]; then
		dr_engine "$DR_SNAP"
	elif [[ ! $BMF_FILES =~ ^[0-9]+$ || ($BMF_CK != *" "* && ! -d $DR_SNAP) ]]; then
		dr_say skip "the snapshot has no manifest to compare with"
	elif [[ ! -d $DR_SNAP ]] && dr_do dr_cksum "$DR_SNAP" && dr_out && [[ $DRO != "$BMF_CK" ]]; then
		dr_say bad "the checksum differs from the manifest: the file changed or is damaged"
	elif ! bk_key_ok "$DR_SNAP"; then
		dr_say skip "it is encrypted: $KEY_WHY"
	else
		bk_dbsrc "$DR_SRC" "$type"
		bk_opt "${J_OPT[$i]}" user && BD_USER=$BO
		case $type in
		folder | volume | config) dr_folder "$DR_SNAP" ;;
		sqlite) dr_lite "$DR_SNAP" ;;
		mongodb) dr_mongo "$DR_SNAP" ;;
		*-all) ty_sql "$type" && dr_all "$DR_SNAP" "$KIND" ;;
		wsl) dr_never wsl && dr_say skip "$DRO" ;;
		*) "dr_$type" "$DR_SNAP" ;;
		esac
		# A failure of the server is none of the snapshot.
		if [[ $DR_RES == bad ]]; then
			case ${type%-all} in
			postgres) dr_do dr_pg psql "$DR_ADM" -c "SELECT 1" ;;
			mysql) dr_do dr_my "" -e "SELECT 1" ;;
			esac || dr_say skip "the server does not answer any more: $DR_MSG"
		fi
	fi
	# Retention of a run that started meanwhile, or a disk that went away.
	[[ $DR_RES != bad || -n $EN_KIND || -e $DR_SNAP ]] || dr_say skip "the snapshot was removed meanwhile"
	dr_end
}

# What state/<id>.hist says about a job, and when its destination is full.
# in:  J|job|keep|snapshots|mode|free KB|mount point|margin KB  and  H|job|a hist line
# out: Z|job|smaller, steady, unknown or small|usual KB|usual seconds|durations, oldest first
#      F|job|days until a run would be refused, empty = not within a year ; only with
#      enough runs to say so
# The forecast counts this tool's snapshots alone, all jobs on that mount point: each
# adds one per run until "keep" is reached, then grows only as its snapshots do.
# Enough = 5 like runs over 3 days; the growth is the middle slope between all pairs.
BK_TREND_AWK='
function med(a, n,  i, k, v) {
	for (i = 2; i <= n; i++) { v = a[i]; for (k = i - 1; k > 0 && a[k] > v; k--) a[k + 1] = a[k]; a[k + 1] = v }
	return n ? a[int(n / 2) + 1] : 0
}
function total(j, d,  c, s) { # KB of job j in d days
	c = nsnap[j] + rate[j] * d
	if (keep[j] > 0 && c > keep[j]) c = keep[j] > nsnap[j] ? keep[j] : nsnap[j]
	s = size[j] + grow[j] * rate[j] * d
	if (s < 0) s = 0
	if (mode[j] == "rsync") return s + (c > 1 ? c - 1 : 0) * plus[j]
	return c * s - grow[j] * c * (c - 1) / 2
}
BEGIN { FS = "|" }
$1 == "J" { j = $2; job[++nj] = j; keep[j] = $3 + 0; nsnap[j] = $4 + 0; mode[j] = $5; free[j] = $6; mnt[j] = $7; marg[j] = $8 + 0; next }
$1 == "H" && $3 ~ /^[0-9]+$/ && $5 ~ /^[0-9]+$/ && $7 ~ /^[0-9]+$/ {
	j = $2; i = ++n[j]
	at[j, i] = $3; cf[j, i] = $4; kb[j, i] = $5 / 1024; ad[j, i] = $6 + 0; se[j, i] = $7 + 0; fl[j, i] = $9
}
END {
	for (x = 1; x <= nj; x++) {
		j = job[x]; m = n[j]
		if (!m) continue
		c = 0; h = ""
		for (i = m; i > 0 && c < 30; i--) if (cf[j, i] == cf[j, m]) { c++; X[c] = at[j, i]; Y[c] = kb[j, i]; A[c] = ad[j, i]; D[c] = se[j, i]; h = se[j, i] " " h }
		q = c < 9 ? c : 9
		for (i = 1; i <= q; i++) a[i] = Y[i]
		u = med(a, q)
		for (i = 1; i <= q; i++) a[i] = D[i]
		t = med(a, q)
		f = fl[j, m]
		printf "Z|%s|%s|%d|%d|%s\n", j, f == "1" ? "smaller" : f == "0" ? "steady" : f == "s" ? "small" : "unknown", u, t, h
		if (c < 5 || X[1] - X[c] < 259200) continue
		p = 0
		for (i = 1; i < c; i++) for (k = i + 1; k <= c; k++) b[++p] = (Y[i] - Y[k]) / (k - i)
		grow[j] = med(b, p)
		rate[j] = (c - 1) * 86400 / (X[1] - X[c])
		q = c < 3 ? c : 3
		for (i = 1; i <= q; i++) a[i] = Y[i]
		size[j] = med(a, q)
		for (i = 1; i < c; i++) a[i] = A[i]
		plus[j] = med(a, c - 1)
		if (free[j] ~ /^[0-9]+$/ && mnt[j] != "") { ok[j] = 1; fr[mnt[j]] = free[j] }
	}
	for (x = 1; x <= nj; x++) if (job[x] in ok) printf "F|%s|\n", job[x]
	for (d = 0; d <= 365; d++) {
		for (v in fr) use[v] = 0
		for (x = 1; x <= nj; x++) if ((j = job[x]) in ok) use[mnt[j]] += total(j, d) - total(j, 0)
		for (x = 1; x <= nj; x++) if (((j = job[x]) in ok) && !(j in full)) {
			s = size[j] + grow[j] * rate[j] * d
			if (fr[mnt[j]] - use[mnt[j]] < s * 1.25 + marg[j]) { full[j] = 1; printf "F|%s|%d\n", j, d }
		}
	}
}'

bk_drill_state() { # job-index now ran(0|1) -> QC (g y r d, "" = no drill wanted and none done) QW (two words) QT (a sentence)
	local id=${J_ID[$1]} d="" due last=0 n=$DC_DAYS
	QC="" QW="" QT=""
	if [[ -n $DC_ERR ]]; then
		QC=y QW="bad setting" QT="a setting is not usable: $DC_ERR"
		return
	fi
	bk_drill_read "$id"
	if bk_running "$id~drill"; then
		QC=y QW=running QT="the newest snapshot is being restored into a scratch copy"
		return
	fi
	if ((DS_PASS > 0)); then
		bk_ago $(($2 - DS_PASS))
		d=", the last good one $BAGO"
	fi
	if [[ -e $BK_STATE/$id.scratch ]]; then
		IFS='|' read -r _ last _ <"$BK_STATE/$id.scratch" || true
		QC=y QW="left over" QT="a drill did not clean up: $last is still there, the next drill removes it$d"
		return
	fi
	case $DS_RES in
	"")
		((n)) || return 0
		QC=d QW="not yet" QT="no restore was tried yet"
		(($3 == 0)) || QC=y
		return
		;;
	bad) QC=r QW=failed QT="$DS_SNAP does not restore ($DS_WHEN): $DS_MSG$d" ;;
	ok)
		bk_ago $(($2 - DS_PASS))
		QC=g QW="ok ${BAGO% ago}" QT="$DS_SNAP: $DS_MSG"
		[[ $BAGO == "just now" ]] && QW="ok now"
		((n)) || return 0
		# Late once the run that should have drilled is over, or after a second round
		# without any run.
		due=$((DS_PASS + n * 86400 - 21600))
		[[ -r $BK_STATE/$id.last ]] && IFS='|' read -r _ last _ <"$BK_STATE/$id.last"
		[[ $last =~ ^[0-9]{1,12}$ ]] || last=0
		if (($2 - DS_PASS > (2 * n + 1) * 86400 || ($2 - DS_PASS > (n + 1) * 86400 && last >= due))); then
			QC=y QW=overdue QT="the last restore drill was $BAGO, every $n day(s) is asked for"
		fi
		;;
	started) QC=y QW=interrupted QT="the drill of $DS_WHEN did not get to an end$d" ;;
	*) QC=y QW="not drilled" QT="$DS_MSG ($DS_WHEN)$d" ;;
	esac
}

# --- Scan (background; also --list) -------------------------------------------
scan_job() {
	local i n y mo d h mi ep now_min line id t snaps tags=" " be=none p kb want
	local a1 a2 a3 a4 a5 trend=""
	local -a all=() nsn=()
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
	local chans="?" wt

	local -a dests=() dfree=()
	n=${#J_ID[@]}
	prog_total "$n"
	for ((i = 0; i < n; i++)); do
		id=${J_ID[$i]}
		printf 'J|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${J_LINE[$i]}" "$id" "${J_TYPE[$i]}" "${J_SRC[$i]}" \
			"${J_DEST[$i]}" "${J_SCHED[$i]}" "${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}" "${J_BAD[$i]//|/!}" "${J_RAW[$i]//|/¦}"
		bk_blocked "${J_OPT[$i]}" "${J_RAW[$i]}" && printf 'H|%s|%s\n' "$i" "$UNC_BAD"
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
		# The drill: what it found, or why there is none.
		if [[ -z ${J_BAD[$i]} ]]; then
			bk_drill_conf "${J_OPT[$i]}" "${J_TYPE[$i]}"
			a1=0
			[[ -r $BK_STATE/$id.last ]] && a1=1
			if ((DC_DAYS)) && bk_blocked_sql "$DC_SQL"; then
				QC=y QW="not drilled" QT="its drill_query came with an import and is not confirmed (--trust)"
			else bk_drill_state "$i" "$ep" "$a1"; fi
			[[ -z $QC ]] || printf 'Q|%s|%s|%s|%s|%s\n' "$i" "$QC" "$DC_DAYS" "$QW" "${QT//|/!}"
			if bk_mount_gone "$id" "${J_DEST[$i]}" "${J_OPT[$i]}"; then
				# With a "pre" hook the disk may be mounted for the run only.
				bk_opt "${J_OPT[$i]}" pre && [[ -n $BO ]] && BO=pre
				printf 'M|%s|%s|%s\n' "$i" "$BO" "$BMG"
			fi
		fi
		# The copy on the other machine, and what would be left undone without a word.
		wt=""
		if [[ -z ${J_BAD[$i]} ]]; then
			if bk_x "${J_RAW[$i]}" copy && co_conf "$XO"; then
				co_known "$id"
				a1="" a2="" a3="" a4="" a5=""
				[[ -r $BK_STATE/$id.copy ]] && IFS='|' read -r a1 a2 a3 _ a4 a5 <"$BK_STATE/$id.copy"
				BAGO=""
				[[ $a2 =~ ^[0-9]+$ ]] && bk_ago $((ep - a2))
				printf 'C|%s|%s|%s|%s|%s|%s|%s\n' "$i" "$a1" "${#CK[@]}" "$a3" "$BAGO" "$a4" "${a5//|/!}"
			fi
			bk_old_unknown "${J_OPT[$i]}" && wt+="; not known in the options field, so ignored: $OU"
			bk_x "${J_RAW[$i]}" ping && [[ ! -e $BK_STATE/$id.ping ]] && wt+="; no ping address is set (P, or --ping $id)"
			if bk_x "${J_RAW[$i]}" notify; then
				if [[ $chans == "?" ]]; then
					chans=" "
					[[ -n ${_NOTIFY_LIB_LOADED:-} ]] && nt_init "$SCRIPT_DIR/../.." && nt_load && chans=" ${NT_NAME[*]:-} "
				fi
				[[ $chans == *" $XO "* ]] || wt+="; there is no channel $XO (toolbox notify)"
			fi
			[[ -z $wt ]] || printf 'W|%s|%s\n' "$i" "${wt#; }"
		fi
		# Running now?
		bk_running "$id" && printf 'K|%s|%s\n' "$i" "$BK_LOCKPID"
		prog_step
		# Snapshots.
		[[ -z ${J_BAD[$i]} ]] || continue
		bk_list "$i"
		nsn[i]=${#BS[@]}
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
		BFREE="" BMNT=""
		[[ $q == - ]] || ut_free "$q"
		printf 'D|%s|%s\n' "$i" "$BFREE"
		[[ -r $BK_STATE/${J_ID[$i]}.hist ]] || continue
		a1=$BK_MINFREE_MB a2=tar
		bk_opt "${J_OPT[$i]}" min_free && [[ $BO =~ ^[0-9]{1,9}$ ]] && a1=$((10#$BO))
		bk_opt "${J_OPT[$i]}" mode && [[ $BO == rsync ]] && a2=rsync
		{ [[ ${J_TYPE[$i]} == elastic ]] || bk_x "${J_RAW[$i]}" engine; } && a2=rsync # like it, each run adds what changed
		trend+="J|$i|${J_KEEP[$i]}|${nsn[i]:-0}|$a2|$BFREE|$BMNT|$((a1 * 1024))"$'\n'
		trend+=$(tail -n 200 "$BK_STATE/${J_ID[$i]}.hist" 2>/dev/null | sed "s/^/H|$i|/")$'\n'
	done
	[[ -z $trend ]] || printf '%s' "$trend" | LC_ALL=C awk "$BK_TREND_AWK"
	local du_out="" e
	local -a paths=()
	for e in ${all[@]+"${all[@]}"}; do [[ ${e#*|} != /* ]] || paths+=("${e#*|}"); done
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
		[[ $path == /* ]] && while IFS=$'\t' read -r kb p; do [[ $p == "$path" ]] && kbv=$kb && break; done <<<"$du_out"
		vs="" vm=""
		while IFS= read -r line; do
			[[ $line == "$base|"* ]] || continue
			t=${line#*|}
			vs=${t%%|*}
			vm=${line##*|}
		done <<<"$vlist"
		files=""
		if [[ $path != /* ]]; then
			en_row "${J_ID[$ji]}" "$base"
			kbv=$ER_KB files=$ER_FILES
		elif [[ -r $path.manifest ]]; then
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
	J_QC=() J_QN=() J_QW=() J_QT=() J_MNT=() J_MPRE=() J_TR=() J_UKB=() J_USEC=() J_DHIST=() J_FULL=() J_FC=()
	J_CRC=() J_CN=() J_CAGO=() J_CMSG=() J_WARN=()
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
			J_QC+=("") J_QN+=("") J_QW+=("") J_QT+=("") J_MNT+=("") J_MPRE+=("")
			J_CRC+=("") J_CN+=("") J_CAGO+=("") J_CMSG+=("") J_WARN+=("")
			J_TR+=("") J_UKB+=("") J_USEC+=("") J_DHIST+=("") J_FULL+=("") J_FC+=("")
			;;
		C) IFS='|' read -r a b c d e f g <<<"$rest" && J_CRC[a]=$b J_CN[a]=$c J_CAGO[a]=$e J_CMSG[a]=$g ;;
		W) J_WARN[${rest%%|*}]=${rest#*|} ;;
		H) J_UNC[${rest%%|*}]=${rest#*|} ;;
		Q) IFS='|' read -r a b c d e <<<"$rest" && J_QC[a]=$b J_QN[a]=$c J_QW[a]=$d J_QT[a]=$e ;;
		M) IFS='|' read -r a b c <<<"$rest" && J_MNT[a]=$c J_MPRE[a]=$b ;;
		Z) IFS='|' read -r a b c d e <<<"$rest" && J_TR[a]=$b J_UKB[a]=$c J_USEC[a]=$d J_DHIST[a]=$e ;;
		F) IFS='|' read -r a b <<<"$rest" && J_FULL[a]=$b J_FC[a]=1 ;;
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
	sum) VC=g VS="checksum ok" ;;
	rec) VC=g VS="record ok" ;;
	bad) VC=r VS=damaged ;;
	nomanifest) VC=y VS="no manifest" ;;
	*) VC=d VS=unchecked ;;
	esac
}

# --- Non-interactive tables (no lib/tui.sh) ---------------------------------------
cli_verb() { # run|verify|drill|copy|fetch job [snapshot] : (act_cli, lib/tui.sh)
	local rc
	BK_VERB=1
	case $1 in run) bk_run "$2" ;; drill) bk_drill "$2" ;; copy) bk_copy_by_hand "$2" "${3:-}" ;; fetch) bk_fetch "$2" "${3:-}" ;; *) bk_verify "$2" "${3:-}" ;; esac
	rc=$?
	((GATE_HIT)) && rc=0
	cli_done "$rc"
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i k n late now due newest full more days ep note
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
	ck_num BACKUP_FULL_DAYS 14
	full=$CK_N
	ck_num BACKUP_VERIFY_DAYS 0
	days=$CK_N
	ep=$(date +%s)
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
		# Beside what the runs say: these never hide behind one of the findings below.
		more=0 note=""
		if [[ -n ${J_MNT[$i]} && ${J_MPRE[$i]} != pre && ${J_LMSG[$i]} != "destination not mounted"* ]]; then
			ck_add crit "$n" "the destination is not mounted: ${J_MNT[$i]} (runs are refused until it is)"
			more=1
		fi
		case ${J_QC[$i]} in
		r) ck_add crit "$n" "restore drill, ${J_QW[$i]}: ${J_QT[$i]}" && more=1 ;;
		y)
			if [[ ${J_QW[$i]} != running ]] && { ((J_QN[i] > 0)) || [[ ${J_QW[$i]} == "bad setting" || ${J_QW[$i]} == "left over" ]]; }; then
				ck_add warn "$n" "restore drill, ${J_QW[$i]}: ${J_QT[$i]}"
				more=1
			fi
			;;
		esac
		if [[ ${J_CRC[$i]} == 1 ]]; then
			ck_add warn "$n" "the copy failed ${J_CAGO[$i]}: ${J_CMSG[$i]}" && more=1
		elif [[ -z ${J_CRC[$i]} && -n ${J_CN[$i]} ]] && ((J_NSNAP[i] > 0)); then
			ck_add warn "$n" "nothing was copied to the other machine yet (--copy $n)" && more=1
		fi
		[[ -z ${J_WARN[$i]} ]] || { ck_add warn "$n" "${J_WARN[$i]}" && more=1; }
		if [[ -n ${J_FULL[$i]} ]] && ((J_FULL[i] <= full)); then
			if ((J_FULL[i] == 0)); then
				ck_add warn "$n" "the destination has no room for the next run"
			else ck_add warn "$n" "the destination is full in about ${J_FULL[$i]} day(s) at this growth"; fi
			more=1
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
			# Never checked. A warning only where checks are asked for: by age classes, which
			# look at each snapshot, or by BACKUP_VERIFY_DAYS. drill= has its own finding.
			case $VS in unchecked | "no manifest")
				note=", the newest snapshot was never checked (V)"
				bk_drill_read "$n"
				if [[ $DS_RES == ok && $DS_SNAP == "${P_PATH[$newest]##*/}" ]]; then
					note=""
				elif bk_classes "${J_RAW[$i]}" && ! bk_x "${J_RAW[$i]}" engine && [[ ${J_TYPE[$i]} != elastic ]]; then
					ck_add warn "$n" "the newest snapshot was never checked, so keep_daily= and the like do not count it (--verify $n)" && more=1
				elif ((days > 0)); then
					rep_checked "$n"
					if ((CKD == 0)); then
						ck_add warn "$n" "no snapshot was ever checked (--verify $n)" && more=1
					elif ((ep - CKD > days * 86400)); then
						ck_add warn "$n" "the newest snapshot was never checked, the last good check of an older one was $(((ep - CKD) / 86400)) days ago" && more=1
					fi
				fi
				;;
			esac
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
		elif [[ $JS == never && ${J_SCHED[$i]} != manual ]] && ((!more)); then
			ck_add ok "$n" "waiting for its first run"
		elif ((!more)); then
			ck_add ok "$n" "$JS$note"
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
	local enc cpy eng
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		job_code "$i"
		bk_x "${J_RAW[$i]}" encrypt && enc=${XO%%:*} || enc=""
		bk_x "${J_RAW[$i]}" engine && eng=$XO || eng=""
		bk_x "${J_RAW[$i]}" copy && cpy=$XO || cpy=""
		k=""
		[[ -z ${J_CRC[$i]} ]] || k=$((J_CRC[i] == 0))
		js_row id "${J_ID[$i]}" type "${J_TYPE[$i]}" source "${J_SRC[$i]}" destination "${J_DEST[$i]}" \
			schedule "${J_SCHED[$i]}" keep# "${J_KEEP[$i]}" last_result "$JS" last_run "${J_WHEN[$i]}" \
			last_message "${J_LMSG[$i]}" next_run "${J_NEXT[$i]}" snapshots# "${J_NSNAP[$i]}" total_kb# "${J_TOT[$i]}" \
			problem "${J_BAD[$i]:-${J_UNC[$i]:+not confirmed: ${J_UNC[$i]}}}" \
			drill_days# "${J_QN[$i]}" drill "${J_QW[$i]}" drill_text "${J_QT[$i]}" size_trend "${J_TR[$i]}" \
			usual_kb# "${J_UKB[$i]}" usual_seconds# "${J_USEC[$i]}" full_in_days# "${J_FULL[$i]}" not_mounted "${J_MNT[$i]}" \
			encrypted "$enc" engine "$eng" copy_to "$cpy" copy_ok? "$k" copies# "${J_CN[$i]}" copy_text "${J_CMSG[$i]}" left_undone "${J_WARN[$i]}"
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
		printf '  %-18s %-12s %-9s %-24s %-6s %-7s %s\n' ID TYPE LAST SCHEDULE SNAPS SIZE DEST
		for ((i = 0; i < n; i++)); do
			job_code "$i"
			b=${J_WORDS[$i]:-${J_SCHED[$i]}}
			((${#b} > 24)) && b="${b:0:23}~"
			bk_kbh "${J_TOT[$i]}"
			[[ ${J_NSNAP[$i]} == 0 ]] && BKH="-"
			printf '  %-18s %-12s %-9s %-24s %-6s %-7s %s\n' "${J_ID[$i]:0:18}" "${J_TYPE[$i]}" "$JS" "$b" "${J_NSNAP[$i]}" "$BKH" "${J_DEST[$i]}"
			[[ -n ${J_UNC[$i]} ]] && printf '  %-18s does not run, imported and not confirmed: %s (--trust)\n' "" "${J_UNC[$i]}"
			[[ -n ${J_MNT[$i]} ]] && printf '  %-18s not mounted: %s\n' "" "${J_MNT[$i]}"
			[[ -n ${J_QC[$i]} ]] && printf '  %-18s restore drill, %s: %s\n' "" "${J_QW[$i]}" "${J_QT[$i]}"
			[[ -z ${J_BAD[$i]} ]] && bk_x "${J_RAW[$i]}" encrypt && printf '  %-18s encrypted with %s: %s\n' "" "$([[ $XO == age:* ]] && echo age || echo gpg)" "$BK_LOSS"
			[[ -n ${J_CRC[$i]} ]] && printf '  %-18s copy %s, %s: %s\n' "" "$([[ ${J_CRC[$i]} == 0 ]] && echo ok || echo failed)" "${J_CAGO[$i]}" "${J_CMSG[$i]}"
			[[ -n ${J_WARN[$i]} ]] && printf '  %-18s %s\n' "" "${J_WARN[$i]}"
			[[ ${J_TR[$i]} == smaller ]] && printf '  %-18s the last snapshot is far smaller than the ones before\n' ""
			[[ -n ${J_FULL[$i]} ]] && printf '  %-18s the destination is full in about %s day(s) at this growth\n' "" "${J_FULL[$i]}"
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

usage() { # header lines 5-27 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 27)) && break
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
	0) COLH=(JOB STATE SIZE "LAST RUN:16" "NEXT RUN:16" KEPT:7:r DRILL:12 TYPE:12 TOOK:8:r SOURCE:36 DESTINATION:36) ;;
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
		ROWC=("${J_WHEN[i]:0:16}" "${J_NEXT[i]:0:16}" "$k" "${J_QW[i]}" "${J_TYPE[i]}" "${J_DUR[i]}" "${J_SRC[i]}" "${J_DEST[i]}")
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
	volume) TT="docker volume · tar.gz (gzip -$lv)" ;;
	config) TT="configuration, packages, crontabs · tar.gz" ;;
	mongodb) TT="mongodb · mongodump --archive --gzip" ;;
	postgres-all) TT="every postgres database · pg_dump -Fc each, roles" ;;
	mysql-all) TT="every mysql database · mysqldump each, accounts" ;;
	elastic) TT="elasticsearch / opensearch · a snapshot in its repository" ;;
	wsl) TT="WSL distro · wsl --export | gzip -$lv" ;;
	*) TT=${J_TYPE[$i]:--} ;;
	esac
	bk_x "${J_RAW[$i]}" engine && TT="folder · $XO repository"
}

keep_text() { # job index -> KT, what the job keeps
	local -a c=()
	local k w="dwmy"
	KT=${J_KEEP[$1]}
	[[ $KT == 0 ]] && KT=all
	bk_classes "${J_RAW[$1]}" || return 0
	IFS='|' read -r -a c <<<"$GC"
	for k in 0 1 2 3; do ((c[k] == 0)) || KT+=" · ${c[k]}${w:k:1}"; done
}

det_more() { # job index : the options after field 8
	local i=$1 raw=${J_RAW[$1]} v="" k
	if bk_x "$raw" encrypt; then
		det_field encrypt "$XO"
		dl_wrap "$YE" "Be sure: $BK_LOSS."
		if [[ $XO == age:* ]] && ! bk_x "$raw" identity; then det_field checks "checksum only, no private key"; fi
	fi
	if bk_x "$raw" copy; then
		det_field copy "$XO"
		if [[ ${J_CRC[$i]} == 1 ]]; then
			dl_wrap "$RE" "The copy failed ${J_CAGO[$i]}: ${J_CMSG[$i]}"
		else det_field "" "${J_CN[$i]:-0} there${J_CAGO[$i]:+ · the last one ${J_CAGO[$i]}}"; fi
	fi
	for k in timeout window nice ionice; do bk_x "$raw" "$k" && v+="${v:+ · }$k $XO"; done
	[[ -z $v ]] || det_field limits "$v"
	v=""
	bk_x "$raw" notify && v="$XO" && { bk_x "$raw" notify_when && [[ $XO == always ]] && v+=" (always)" || v+=" (problems)"; }
	bk_x "$raw" ping && v+="${v:+ · }ping after a good run"
	[[ -z $v ]] || det_field tells "$v"
	[[ -z ${J_WARN[$i]} ]] || dl_wrap "$YE" "${J_WARN[$i]}"
	return 0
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
	if [[ -n ${J_MNT[$i]} ]]; then
		if [[ ${J_MPRE[$i]} == pre ]]; then
			det_field mount "${J_MNT[$i]}: not mounted now"
		else dl_wrap "$RE" "Not mounted: ${J_MNT[$i]}. Runs are refused until it is; mount=no in the options if it is gone for good."; fi
	fi
	if [[ -n ${J_FULL[$i]} ]]; then
		det_field full "in about ${J_FULL[$i]} day(s) at this growth"
	elif [[ ${J_FC[$i]} == 1 ]]; then
		det_field full "not within a year at this growth"
	elif [[ -n ${J_TR[$i]} ]]; then
		det_field full "too few runs to tell"
	fi
	det_more "$i"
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
	if [[ -n ${J_DHIST[$i]} ]]; then
		BK_HV=${J_DHIST[$i]}
		det_spark_row took BK_HV "usually ${J_USEC[$i]}s" 0
	fi
	if [[ -n ${J_QC[$i]} ]]; then
		det_sub "restore drill"
		if ((J_QN[i] > 0)); then det_field every "${J_QN[$i]} day(s), after a run"; else det_field every "only by hand (D)"; fi
		det_field result "${J_QW[$i]}"
		code_color "${J_QC[$i]}"
		dl_wrap "$CC" "${J_QT[$i]}"
	fi
	det_sub "snapshots"
	v=""
	if [[ ${J_NSNAP[$i]} != 0 ]]; then
		kb_human "${J_TOT[$i]}"
		v=" · $KBH"
	fi
	if [[ ${J_KEEP[$i]} == 0 ]]; then
		det_field snaps "${J_NSNAP[$i]}$v · keep all"
	elif bk_classes "${J_RAW[$i]}"; then
		keep_text "$i"
		det_field snaps "${J_NSNAP[$i]}$v"
		det_field keep "$KT"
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
	if [[ -n ${J_TR[$i]} ]]; then
		kb_human "${J_UKB[$i]:-0}"
		case ${J_TR[$i]} in
		smaller) dl_wrap "$YE" "The last one is far smaller than usual ($KBH): a part of the source may be missing. The old ones are kept." ;;
		steady) det_field trend "steady, usually $KBH" ;;
		small) det_field trend "too small to judge" ;;
		*) det_field trend "unknown, no like run before it" ;;
		esac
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
	dl_keys "R|run (output)" "V|verify" "D|drill" "U|restore" "t|schedule" "e|edit" "C|copy" "c|prune" "d|delete" "F|off-site copies" "W|3-2-1"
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
		dl_wrap "$TX" "A job backs up a folder (tar.gz archives or rsync snapshots) or a database (postgres, mysql, sqlite, redis, mongodb — also inside a docker container) into a folder, by hand or on a schedule, and keeps the newest few."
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
	0) KK=("i|new" "R|run+show" "t|schedule" "V|verify" "D|drill" "U|restore" "e|edit" "d|delete" "C|copy" "c|prune" "F|off-site" "W|3-2-1" "P|ping" "H|point in time" "L|log" "v|view") ;;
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
	# The repository and its password file are in the environment.
	en_check) SHOWN="$EN_KIND check" && return ;;
	en_keep) SHOWN="$EN_KIND $([[ $EN_KIND == restic ]] && echo "forget --prune --tag $EN_TAG --host $EN_HOST" || echo "prune --glob-archives '$EN_GLOB'") (keep $KT)" && return ;;
	en_get) SHOWN="$EN_KIND restore ${2:0:8} into $5${6:+, only $6}" && return ;;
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
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"               ${B}c${R} apply retention ${DI}·${R} ${B}L${R} log ${DI}·${R} ${B}P${R} ping address"
		"               ${B}F${R} off-site copies ${DI}·${R} ${B}W${R} 3-2-1 report ${DI}·${R} ${B}H${R} point in time"
		"${A}snapshots${R}      ${B}Enter${R} contents ${DI}·${R} ${B}V${R} verify ${DI}·${R} ${B}U${R} restore ${DI}·${R} ${B}d${R} delete"
		"${A}log${R}            ${B}Enter${R} read ${DI}·${R} ${B}v${R} whole log"
		"               ${B}D${R} restore drill: the newest snapshot into a scratch copy"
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
	if run_shown bash "$SELF_ABS" --run "${J_ID[$JI]}" --now -v "${RA[@]}"; then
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

do_drill() { # D : restore the newest snapshot into a scratch copy, look at it, remove it
	action_busy && return
	((SHEET == 0)) || {
		not_here D "a drill restores the newest snapshot of a job (jobs sheet)"
		return
	}
	sel_job || return
	good_job || return
	run_args
	term_open "Restore drill — ${J_ID[$JI]}"
	printf '  The newest snapshot is restored into a scratch copy, checked and removed.\n'
	case ${J_TYPE[$JI]} in
	postgres | mysql) printf '  That is a new database on the same server (toolbox_drill_…): %s\n\n' "${J_SRC[$JI]}" ;;
	*-all) printf '  Each database in turn, as a new one on the same server (toolbox_drill_…): %s\n\n' "${J_SRC[$JI]}" ;;
	redis | mongodb) printf '  That is a %s server of its own; the live one is not asked.\n\n' "${J_TYPE[$JI]}" ;;
	elastic | wsl)
		dr_never "${J_TYPE[$JI]}"
		printf '  Not for this job: %s.\n' "$DRO"
		term_close "no drill" "$YE"
		return
		;;
	*) printf '  That is a hidden folder in %s (plain files, also when the job encrypts)\n\n' "${J_DEST[$JI]}" ;;
	esac
	confirm_yes "  Start it? [y/N] " || {
		term_close "no drill"
		return
	}
	run_shown bash "$SELF_ABS" --drill "${J_ID[$JI]}" -v "${RA[@]}"
	case $RC in
	0) term_close "${J_ID[$JI]}: the snapshot restores" "$GR" ;;
	1) term_close "${J_ID[$JI]}: the snapshot does not restore" "$RE" ;;
	*) term_close "${J_ID[$JI]}: not drilled" "$YE" ;;
	esac
}

snap_names() { bk_unz "$1" | tar -tf -; }

open_key() { # before an encrypted snapshot of job JI is read by hand : asks for the key file when the job names none
	local k
	bk_crypt_conf "${J_RAW[$JI]}"
	CR_ASK=1
	GPG_TTY=$(tty 2>/dev/null)
	export GPG_TTY
	if [[ $SP == *.age && -z $CR_ID ]]; then
		ask k "  This is encrypted. The file with its age private key (empty = none here): "
		[[ -z $k ]] || { bk_abs "$k" && CR_ID=$BA; }
	fi
	bk_key_ok "$SP" && return 0
	printf '  %sIt cannot be opened: %s%s\n' "$YE" "$KEY_WHY" "$R"
	return 1
}

do_contents() { # Enter on a snapshot / v : the manifest (or the dump's table of contents)
	snap_sel || return
	if [[ $SP == /* && ! -e $SP ]]; then
		toast "${SP##*/} is gone — r refreshes" "$YE"
		return
	fi
	term_open "Contents — ${SP##*/}"
	if en_conf "${J_RAW[$JI]}" "${J_ID[$JI]}" "${J_DEST[$JI]}"; then
		en_row "${J_ID[$JI]}" "${SP##*/}"
		en_time "${SP##*/}" "${J_ID[$JI]}"
		if [[ $EN_KIND == elastic ]]; then
			if el_ready; then page el_indices "${SP##*/}"; else printf '  %s\n' "$BR_MSG"; fi
		elif [[ $EN_KIND == restic ]]; then page bk_eng restic ls "$ER_ID"; else page bk_eng borg list "::${J_ID[$JI]}@$EN_HOST-$ET"; fi
		term_close
		return
	fi
	case $SP in
	*.age | *.gpg)
		if ! open_key; then
			page cat -- "$SP.manifest"
		else
			case $SP in
			*.tar.gz.*) page snap_names "$SP" ;;
			*.dump.*) page bk_toc "$SP" ;;
			*) page cat -- "$SP.manifest" ;;
			esac
		fi
		;;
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
		bk_x "${J_RAW[$JI]}" engine && printf '  The %s repository in %s stays as it is.\n' "$XO" "${J_DEST[$JI]}"
		[[ ${J_TYPE[$JI]} != elastic ]] || printf '  Its snapshots in the repository %s stay as they are.\n' "${J_SRC[$JI]}"
		bk_x "${J_RAW[$JI]}" copy && printf '  The copies at %s stay as they are.\n' "$XO"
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
		for a in last hist mount drill copy up remote small snaps repo ping; do rm -f -- "${BK_STATE:?}/${id:-.none}.$a"; done # not .scratch: it names what is left to remove
		term_close "$id deleted" "$GR"
		;;
	1)
		snap_sel || return
		if [[ $SP != /* ]]; then
			toast "a snapshot inside a repository goes by retention (c), not one by one" "$YE"
			return
		fi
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
	local id=${J_ID[$JI]} e left=0 raw=${J_RAW[$JI]}
	keep_text "$JI"
	if en_conf "$raw" "$id" "${J_DEST[$JI]}"; then
		((J_KEEP[JI] > 0)) || {
			toast "$id keeps every snapshot (keep 0)"
			return
		}
		term_open "Retention — $id (keep $KT)"
		if ! en_ready; then
			printf '  %s\n' "$BR_MSG"
			term_close "nothing removed" "$YE"
			return
		fi
		if ! en_list "$id"; then
			printf '  The repository does not answer, so what is in it is not known.\n'
			term_close "nothing removed" "$YE"
			return
		fi
		printf '  Only snapshots of this job and this machine are looked at. What would go:\n\n'
		en_keep "${J_KEEP[$JI]}" "$raw" dry 2>&1 | act_list
		if ! { confirm_yes "  Check the repository and do it? [y/N] " && gate "apply retention to $EN_REPO"; }; then
			term_close "nothing removed"
			return
		fi
		if run_shown en_check && run_shown en_keep "${J_KEEP[$JI]}" "$raw" && en_list "$id"; then
			bk_stamp
			bk_log "$id" retain "retention applied by hand, keep $KT"
			term_close "$id: retention applied" "$GR"
		else term_close "$id: the repository is not sound, or it did not work" "$RE"; fi
		return
	fi
	bk_retain "$id" "${J_DEST[$JI]}" "${J_KEEP[$JI]}" "$raw"
	if ((${#BRM[@]} == 0)) && [[ -z $PLAN ]]; then
		if [[ ${J_KEEP[$JI]} == 0 ]]; then toast "$id keeps every snapshot (keep 0)"; else toast "$id has ${J_NSNAP[$JI]} snapshot(s), keep ${J_KEEP[$JI]} — nothing to remove" "$GR"; fi
		return
	fi
	term_open "Retention — $id (keep $KT)"
	if [[ -n $PLAN ]]; then
		plan_show | act_list
		[[ $PLAN != *"U|"* ]] || left=1
		((left == 0)) || printf '\n  %sThose without a good check fill no place and stay. V on a snapshot checks it.%s\n' "$YE" "$R"
		if ((${#BRM[@]} == 0)); then
			term_close "nothing to remove" "$GR"
			return
		fi
	else
		printf '  These %s snapshot(s) are older than the newest %s:\n\n' "${#BRM[@]}" "${J_KEEP[$JI]}"
		for e in "${BRM[@]}"; do printf '    %s\n' "${e##*/}"; done | act_list
	fi
	printf '\n'
	if ! { confirm_yes "  Delete the ${#BRM[@]} that go? [y/N] " && gate "delete ${#BRM[@]} old snapshot(s) of $id"; }; then
		term_close "nothing removed"
		return
	fi
	for e in "${BRM[@]}"; do bk_is_snap "${e##*/}" "$id" && rm -rf -- "${e:?}" "${e:?}.manifest"; done
	bk_stamp
	bk_log "$id" retain "removed ${#BRM[@]} old snapshot(s), keep $KT"
	term_close "removed ${#BRM[@]} old snapshot(s)" "$GR"
}

plan_show() { # PLAN, one line per snapshot
	local t n w
	while IFS='|' read -r t n w; do
		case $t in
		K) printf '  %sstays%s  %s  %s%s%s\n' "$GR" "$R" "$n" "$DI" "$w" "$R" ;;
		D) printf '  %sgoes%s   %s\n' "$RE" "$R" "$n" ;;
		U) printf '  %sstays%s  %s  %s%s%s\n' "$YE" "$R" "$n" "$YE" "$w" "$R" ;;
		esac
	done <<<"$PLAN"
}

do_offsite() { # F : the copies on the other machine: list them, copy the newest, bring one back
	action_busy && return
	((SHEET <= 1)) || {
		not_here F "copies belong to jobs and snapshots"
		return
	}
	sel_job || return
	good_job && hooks_ok || return
	local id=${J_ID[$JI]} a
	bk_x "${J_RAW[$JI]}" copy || {
		toast "$id has no second place yet: e, then \"copy to\"" "$YE"
		return
	}
	run_args
	term_open "Copies — $id"
	GATE_READ=1 run_shown bash "$SELF_ABS" --fetch "$id" "${RA[@]}"
	printf '  c copies the newest snapshot there; a name brings that one back to %s\n' "${J_DEST[$JI]}"
	ask a "  c, a name, or empty to leave: "
	case $a in
	"") term_close ;;
	c)
		if run_shown bash "$SELF_ABS" --copy "$id" -v "${RA[@]}"; then term_close "$id copied" "$GR"; else term_close "$id: not copied" "$RE"; fi
		;;
	*)
		if run_shown bash "$SELF_ABS" --fetch "$id" "$a" "${RA[@]}"; then term_close "$a is back" "$GR"; else term_close "nothing was fetched" "$YE"; fi
		;;
	esac
}

do_report() { # W
	action_busy && return
	term_open "3-2-1 report"
	page bk_report
	term_close
}

do_pitr() { # H
	action_busy && return
	((SHEET == 0)) || {
		not_here H "the point-in-time check is for database jobs"
		return
	}
	sel_job || return
	good_job || return
	ty_sql "${J_TYPE[$JI]}" || {
		toast "the point-in-time check is for postgres and mysql jobs" "$YE"
		return
	}
	run_args
	term_open "Point in time — ${J_ID[$JI]}"
	GATE_READ=1 run_shown bash "$SELF_ABS" --pitr "${J_ID[$JI]}" "${RA[@]}"
	term_close
}

do_ping() { # P : the address that is called after each good run
	action_busy && return
	((SHEET == 0)) || {
		not_here P "a ping address belongs to a job"
		return
	}
	sel_job || return
	good_job || return
	local id=${J_ID[$JI]} u had=0
	[[ -e $BK_STATE/$id.ping ]] && had=1
	term_open "Ping address — $id"
	printf '  A watcher like healthchecks.io gives you an address and raises the alarm when\n  nobody calls it in time: that way a run that never starts is noticed too.\n  The address is a secret. It stays in a file only you can read.\n\n'
	((had == 0)) || printf '  An address is set. Empty removes it.\n'
	ask_secret u "  address (https://…): "
	if [[ -z $u && $had == 0 ]]; then
		term_close "no address set"
		return
	fi
	gate "keep a ping address for $id" || {
		term_close
		return
	}
	bk_ping_put "$id" "$u" || {
		term_close "$NT_ERR" "$RE"
		return
	}
	if [[ -n $u ]] && ! bk_x "${J_RAW[$JI]}" ping && confirm_yes "  Add ping=yes to the job, so that it is used? [y/N] "; then
		bk_xtail "${J_RAW[$JI]}"
		bk_line_of "$id" "${J_TYPE[$JI]}" "${J_SRC[$JI]}" "${J_DEST[$JI]}" "${J_SCHED[$JI]}" "${J_KEEP[$JI]}" "${J_EXCL[$JI]}" "${J_OPT[$JI]}" "$XT | ping=yes"
		bk_write_jobs set "${J_LINE[$JI]}" "$BL" "${J_RAW[$JI]}" || {
			term_close "${BW_ERR:-could not write $BK_JOBS}" "$RE"
			return
		}
	fi
	if [[ -n $u ]]; then term_close "$id: ping address kept" "$GR"; else term_close "$id: ping address removed"; fi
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
		bk_xtail "${J_RAW[$JI]}"
		bk_line_of "$id" "${J_TYPE[$JI]}" "${J_SRC[$JI]}" "${J_DEST[$JI]}" "$SCHED" "${J_KEEP[$JI]}" "${J_EXCL[$JI]}" "${J_OPT[$JI]}" "$XT"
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
	case $1 in postgres) pat='postgres|postgis|timescale' ;; mysql) pat='mysql|mariadb|percona' ;; mongodb) pat='mongo' ;; redis) pat='redis|valkey|keydb' ;; *) return 0 ;; esac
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
	for f in w_dir w_file w_db w_redis w_vol w_cfg w_srv w_mg w_es w_wsl excl mode lvl user mf drill dsql pre post $XF; do form_off "$f" 1; done
	case $type in
	folder)
		form_off w_dir 0
		form_off excl 0
		[[ $adv2 == y && $x_engine != none ]] || form_off mode 0
		;;
	volume) form_off w_vol 0 ;;
	config)
		form_off w_cfg 0
		form_off excl 0
		;;
	sqlite) form_off w_file 0 ;;
	redis) form_off w_redis 0 ;;
	mongodb) form_off w_mg 0 ;;
	wsl) form_off w_wsl 0 ;;
	*-all)
		form_off w_srv 0
		form_off excl 0
		;;
	elastic)
		form_off w_es 0
		form_off excl 0
		;;
	*) form_off w_db 0 ;;
	esac
	if [[ $type == elastic ]]; then form_off dest 1; else form_off dest 0; fi
	if [[ $adv == y ]]; then
		for f in mf drill pre post; do form_off "$f" 0; done
		[[ $type != elastic ]] || form_off mf 1
		[[ $type != elastic && $type != wsl ]] || form_off drill 1
		case $type in postgres | mysql | sqlite) form_off dsql 0 ;; esac
		case $type:$mode in postgres:* | postgres-all:* | mongodb:* | elastic:* | folder:rsync) ;; *) form_off lvl 0 ;; esac
		case $type in postgres | mysql | *-all | mongodb | elastic) form_off user 0 ;; esac
	fi
	if [[ $adv2 == y ]]; then
		for f in x_keep_daily x_keep_weekly x_keep_monthly x_keep_yearly x_notify x_ping x_timeout x_window x_nice x_ionice; do form_off "$f" 0; done
		[[ $type != folder ]] || form_off x_engine 0
		[[ $type != volume ]] || form_off x_image 0
		[[ $type != mongodb ]] || form_off x_password 0
		if [[ $type == elastic ]]; then
			form_off x_password 0
			form_off x_ca 0
		elif [[ $type == folder && $x_engine != none ]]; then
			form_off x_password 0
		elif [[ $type != folder || $mode != rsync ]]; then
			form_off x_encrypt 0
			form_off x_copy 0
			[[ $x_encrypt != age:* && -z $x_identity ]] || form_off x_identity 0
			[[ -z $x_copy ]] || { form_off x_copy_keep 0 && form_off x_bwlimit 0; }
		fi
		[[ -z $x_notify ]] || form_off x_notify_when 0
		[[ -z $x_window ]] || form_off x_outside 0
	fi
	f="$type|${x_encrypt:+1}|${x_copy:+1}|$x_engine|$x_ping"
	[[ $f == "$JT_LAST" ]] || SF_LAST="-"
	JT_LAST=$f
	f=$SF_LAST
	sched_live
	[[ $SF_LAST == "$f" ]] && return 0
	[[ -z $x_encrypt ]] || form_note "Encrypted: $BK_LOSS."
	[[ $x_engine == none ]] || form_note "$x_engine makes its own encrypted repository in the destination. Without the password file it cannot be read: keep a copy of it elsewhere."
	[[ -z $x_copy || -n $x_encrypt ]] || form_note "The copies leave this machine unencrypted: \"encrypt for\" changes that."
	[[ $type != config || -n $x_encrypt ]] || form_note "A configuration holds passwords and keys: encrypt it."
	[[ $x_ping != y ]] || form_note "P on the job sets the address to call."
	[[ $type != elastic ]] || form_note "The server writes the snapshot into a repository that is registered there; nothing is kept in \"save to\". A password or an API key: \"off-site, encryption, limits\"."
	docker_dbs "${type%-all}"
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
	volume)
		v=w_vol src=$w_vol
		[[ $src =~ ^[A-Za-z0-9][A-Za-z0-9_.-]+$ ]] || {
			form_bad "$v" "the name of a docker volume"
			return 1
		}
		;;
	config)
		v=w_cfg
		bk_abs "$w_cfg"
		src=$BA
		[[ -d $src && $src != / ]] || {
			form_bad "$v" "a folder that exists, like /etc"
			return 1
		}
		;;
	redis) v=w_redis src=${w_redis:-127.0.0.1:6379} ;;
	mongodb | *-all | elastic | wsl)
		case $type in mongodb) v=w_mg ;; elastic) v=w_es ;; wsl) v=w_wsl ;; *) v=w_srv ;; esac
		src=${!v}
		local BJ_BAD=""
		ty_check "$type" "$src" "$id" - || {
			form_bad "$v" "$BJ_BAD"
			return 1
		}
		;;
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
	[[ $dest != - ]] || dest="" # it was an elastic job
	bk_abs "${dest:-$HOME/backups/$id}"
	dst=$BA
	[[ $dst == *"|"* || $dst == *"'"* ]] && {
		form_bad dest "| and quotes cannot appear in the destination"
		return 1
	}
	[[ $type != elastic ]] || dst=-
	if [[ ($type == folder || $type == config) && -d $src ]] && bk_inside "$dst" "$src"; then
		form_bad dest "inside the folder being backed up — every run would copy the old snapshots"
		return 1
	fi
	# The patterns a new folder job starts with name no database.
	[[ $type != *-all && $type != elastic ]] || [[ $excl != "node_modules;.cache;__pycache__;*.tmp" ]] || excl=""
	sched_check || return 1
	[[ $keep =~ ^[0-9]+$ ]] || {
		form_bad keep "a number, please"
		return 1
	}
	# What a hidden field holds is not the user's answer: closed options keep
	# the values the job came with, and a type drops what it has no use for.
	[[ $adv == y ]] || lvl=$o_lvl user=$o_user mf=$o_mf pre=$o_pre post=$o_post drill=$o_drill dsql=$o_dsql
	case $type in postgres | mysql | *-all | mongodb | elastic) ;; *) user="" ;; esac
	case $type in elastic | wsl) drill="" ;; esac
	case $type in postgres | mysql | sqlite) ;; *) dsql="" ;; esac
	case $type:$mode in postgres:* | postgres-all:* | mongodb:* | elastic:* | folder:rsync) lvl="" ;; esac
	x_check || return 1
	[[ $adv == y ]] || return 0
	[[ -z $lvl || $lvl =~ ^[1-9]$ ]] || {
		form_bad lvl "a level from 1 to 9"
		return 1
	}
	[[ -z $mf || $mf =~ ^[0-9]+$ ]] || {
		form_bad mf "a number of MB"
		return 1
	}
	for v in user drill dsql pre post; do
		[[ ${!v} == *"|"* || ${!v} == *";"* ]] && {
			form_bad "$v" "| and ; cannot appear here"
			return 1
		}
	done
	bk_drill_conf "drill=$drill" "$type"
	[[ -z $DC_ERR ]] || {
		form_bad drill "$DC_ERR"
		return 1
	}
	[[ -z $dsql ]] || bk_drill_conf "drill_query=$dsql" "$type"
	[[ -z $DC_ERR ]] || {
		form_bad dsql "$DC_ERR"
		return 1
	}
	return 0
}

# The options after field 8, as the form asks for them: key|label|kind|choices or hint
X_FORM="engine|stored by|pick|none|restic|borg
password|password file|text|full path, mode 600 (elastic without a user: an API key)
ca|certificate|text|elastic: the file that signed the server's certificate; empty = the system's
encrypt|encrypt for|text|age:FILE, age:age1…, gpg:FINGERPRINT, gpg:FILE, or pass:FILE
identity|age private key|text|a file with mode 600; only to check and restore here, better kept elsewhere
copy|copy to|text|rsync:[user@]host:/folder or rclone:remote:folder
copy_keep|copies to keep there|text|empty = as here; 0 = all
bwlimit|upload limit|text|KB per second; empty = none
keep_daily|keep daily|text|beside \"keep\": the newest of each of the last N days
keep_weekly|keep weekly|text|of each of the last N weeks
keep_monthly|keep monthly|text|of each of the last N months
keep_yearly|keep yearly|text|of each of the last N years
notify|tell|text|a channel of toolbox notify
notify_when|tell about|pick|problem|always
ping|call an address|yn|after each good run
timeout|time limit|text|minutes; empty = none
window|only between|text|HH:MM-HH:MM
outside|at other times|pick|skip|wait
nice|priority (nice)|text|1 (a little lower) to 19 (lowest)
ionice|disk priority|pick|normal|low|idle
image|helper image|text|empty = $BK_VOL_IMG"

x_tail() { # the x_* fields of the form -> XT (" | key=value"…), only those that are shown
	local k v kind _
	XT=""
	while IFS='|' read -r k _ kind _; do
		v=x_$k
		v=${!v}
		case $k:$v in engine:none | ionice:normal | ping:n | *:) continue ;; ping:y) v=yes ;; esac
		case $k in
		engine) [[ $type == folder ]] || continue ;;
		password) [[ ($type == folder && $x_engine != none) || $type == elastic || $type == mongodb ]] || continue ;;
		ca) [[ $type == elastic ]] || continue ;;
		encrypt | identity | copy) [[ $type != elastic && ($type != folder || $x_engine == none) ]] || continue ;;
		copy_keep | bwlimit) [[ $type != elastic && -n $x_copy && ($type != folder || $x_engine == none) ]] || continue ;;
		notify_when) [[ -n $x_notify && $v != problem ]] || continue ;;
		outside) [[ -n $x_window && $v != skip ]] || continue ;;
		image) [[ $type == volume ]] || continue ;;
		esac
		XT+=" | $k=$v"
	done <<<"$X_FORM"
}

x_check() { # form check of these fields -> XT
	local BJ_OPT="" BJ_TYPE=$type BJ_KEEP=$keep BJ_ID=$id BJ_SRC=$src BJ_BAD="" v
	for v in $XF; do
		[[ ${!v} != *"|"* ]] || {
			form_bad "$v" "| cannot appear here"
			return 1
		}
	done
	[[ $type != folder || $mode != rsync || $x_engine != none ]] || BJ_OPT="mode=rsync"
	[[ -z $user ]] || BJ_OPT="user=$user"
	x_tail
	v=$XT
	bk_xcheck "|||||||$v" && XT=$v && return 0
	XT=$v
	v=x_${BJ_BAD%%=*}
	[[ " $XF " == *" $v "* && $adv2 == y ]] || v=adv2
	form_bad "$v" "$BJ_BAD"
	return 1
}

job_wizard() { # new|edit|dup id type src dest sched keep excl opt raw-line -> WL (the new line) ; 1 = cancelled
	local jid=$2 id=$2 type=${3:-folder} src=$4 dest=$5 keep=${7:-7} excl=$8 opt=$9 dst=""
	local w_dir=$HOME/Documents w_file="" w_db="" w_redis=127.0.0.1:6379 mode="" mch="tar.gz" lvl="" pre="" post="" user="" mf="" adv
	local drill="" dsql="" o_mnt="" o_spc=""
	local sk sn sf sd sm st sx NOWP JT_LAST="-" DKPS="?" DKDB=""
	local XF="" k l kind v w_vol="" w_cfg=/etc w_srv=local w_mg="" w_es="" w_wsl="" adv2 xraw=${10:-}
	local x_engine x_password x_encrypt x_identity x_copy x_copy_keep x_bwlimit x_keep_daily x_keep_weekly x_keep_monthly x_keep_yearly
	local x_ca x_notify x_notify_when x_ping x_timeout x_window x_outside x_nice x_ionice x_image
	NOWP=$(date '+%Y %m %d %H %M')
	if [[ -n $src ]]; then
		case $type in folder) w_dir=$src ;; volume) w_vol=$src ;; config) w_cfg=$src ;; sqlite) w_file=$src ;; redis) w_redis=$src ;; *-all) w_srv=$src ;; mongodb) w_mg=$src ;; elastic) w_es=$src ;; wsl) w_wsl=$src ;; *) w_db=$src ;; esac
	fi
	[[ $1 == new ]] && excl="node_modules;.cache;__pycache__;*.tmp"
	bk_opt "$opt" mode && mode=$BO
	bk_opt "$opt" level && lvl=$BO
	bk_opt "$opt" pre && pre=$BO
	bk_opt "$opt" post && post=$BO
	bk_opt "$opt" user && user=$BO
	bk_opt "$opt" min_free && mf=$BO
	bk_seg "$opt" drill && drill=$BO
	bk_seg "$opt" drill_query && dsql=$BO
	bk_seg "$opt" mount && o_mnt=$BO
	bk_seg "$opt" drill_space && o_spc=$BO
	local o_drill=$drill o_dsql=$dsql
	[[ $mode == rsync ]] || command -v rsync >/dev/null 2>&1 && mch="tar.gz|rsync"
	local o_lvl=$lvl o_user=$user o_mf=$mf o_pre=$pre o_post=$post
	form_new
	[[ -n $jid ]] || form_add id "job id" text "" "e.g. home-docs, shop-db"
	form_add type type pick "$type" "" "folder|postgres|postgres-all|mysql|mysql-all|sqlite|redis|mongodb|elastic|volume|config|wsl"
	form_add w_dir folder text "$w_dir" "the folder to back up"
	form_add w_file "database file" text "$w_file"
	form_add w_db database text "$w_db" "dbname, [user@]host[:port]/dbname or docker:CONTAINER/dbname"
	form_add w_vol volume text "$w_vol" "the name docker volume ls shows; a container that writes meanwhile is copied as it is"
	form_add w_cfg folder text "$w_cfg" "with the list of packages, the crontabs and the toolbox settings; run it as root"
	form_add w_redis server text "$w_redis" "host[:port] or docker:CONTAINER"
	form_add w_srv server text "$w_srv" "local, [user@]host[:port] or docker:CONTAINER: every database, and the accounts"
	form_add w_mg mongodb text "$w_mg" "docker:CONTAINER, host[:port] or mongodb://host/?tls=true; with /database for one only"
	form_add w_es repository text "$w_es" "https://host:9200/REPOSITORY, a snapshot repository that is registered there"
	form_add w_wsl distro text "$w_wsl" "a name wsl -l shows; a running one is copied as it is at that moment"
	form_add dest "save to" text "$dest" "empty = ~/backups/<job id>"
	form_add excl exclude text "$excl" "names or patterns separated by ; — empty = nothing"
	form_add mode "save as" pick "${mode:-tar.gz}" "tar.gz archives, or rsync snapshots with hard links" "$mch"
	form_add keep keep text "$keep" "how many snapshots; 0 = all"
	sched_fields "${6:-manual}"
	form_add adv "more options" yn n "compression, hooks, test restores, database user, free-space margin"
	form_add lvl "gzip level" text "${lvl:-6}" "1-9"
	form_add user "database user" text "$user" "empty = the default"
	form_add mf "keep free (MB)" text "${mf:-$BK_MINFREE_MB}" "a run stops when less would stay free"
	form_add drill "test restore" text "$drill" "daily, weekly, monthly or a number of days; empty = never"
	form_add dsql "must count" text "$dsql" "a SELECT that gives a number above 0 in the restored copy; empty = none"
	form_add pre "run before" text "$pre" "a script; empty = none"
	form_add post "run after" text "$post" "a script, gets: id snapshot; empty = none"
	v=n
	bk_xtail "$xraw"
	[[ -z $XT ]] || v=y
	form_add adv2 "off-site, encryption, limits" yn "$v" "a copy elsewhere, encryption, age classes, restic / borg, alerts, time limits"
	while IFS='|' read -r k l kind v; do
		XF+="${XF:+ }x_$k"
		bk_x "$xraw" "$k"
		[[ $k == ping && -n $XO ]] && XO=y
		if [[ $kind == pick ]]; then form_add "x_$k" "$l" pick "$XO" "" "$v"; else form_add "x_$k" "$l" "$kind" "$XO" "$v"; fi
	done <<<"$X_FORM"
	form_run Continue job_check job_live || return 1
	if [[ $type == folder ]]; then
		excl=${excl//|/}
		[[ $x_engine == none ]] || mode=""
		[[ $mode == rsync ]] || mode=""
		[[ $mode == rsync ]] && ! command -v rsync >/dev/null 2>&1 &&
			printf '  %srsync is not installed here: mode=rsync runs will fail%s\n' "$YE" "$R"
	else
		case $type in config | *-all | elastic) excl=${excl//|/} ;; *) excl="" ;; esac
		mode=""
	fi
	if [[ $adv == y && -n $pre ]]; then
		bk_abs "$pre"
		pre=$BA
	fi
	if [[ $adv == y && -n $post ]]; then
		bk_abs "$post"
		post=$BA
	fi
	if [[ $dst == - ]]; then BFREE=""; else ut_free "$dst"; fi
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
	[[ -n $drill ]] && opt+=";drill=$drill"
	[[ -n $dsql ]] && opt+=";drill_query=$dsql"
	[[ -n $o_spc ]] && opt+=";drill_space=$o_spc"
	[[ -n $o_mnt ]] && opt+=";mount=$o_mnt"
	opt=${opt#;}
	opt=${opt//|/}
	x_tail
	bk_line_of "$id" "$type" "$src" "$dst" "$SCHED" "$keep" "$excl" "$opt" "$XT"
	bk_parse_line "$BL" || {
		printf '\n  %s%s%s\n' "$RE" "$BJ_BAD" "$R"
		return 1
	}
	WL=$BL
	WID=$id
	printf '\n  %s%s%s\n\n' "$B" "$WL" "$R"
	[[ $XT != *" | encrypt="* ]] || printf '  %sEncrypted: %s.%s\n  Backups made before this stay as they are. A restore drill (D) proves that the key works.\n\n' "$YE" "$BK_LOSS" "$R"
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
		"${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}" "${J_RAW[$i]}"; then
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
		"${J_KEEP[$i]}" "${J_EXCL[$i]}" "${J_OPT[$i]}" "${J_RAW[$i]}"; then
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
	bk_jobs_backup || {
		term_close "cannot keep a copy of $BK_JOBS in $BK_STATE first" "$RE"
		return
	}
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

restore_engine() { # restic:/NAME job-index
	local id=${J_ID[$2]} name=${1##*/} tgt pat
	en_ready || {
		printf '  %s%s%s\n' "$RE" "$BR_MSG" "$R"
		return 2
	}
	en_row "$id" "$name" || {
		printf '  %sthe list of snapshots does not name it: r refreshes%s\n' "$YE" "$R"
		return 1
	}
	en_time "$name" "$id"
	printf '  job      %s (%s)\n  source   %s\n  snapshot %s, %s file(s)\n\n' "$id" "$EN_KIND" "${J_SRC[$2]}" "$name" "${ER_FILES:-?}"
	printf '  %sIts files come with their full path below the folder you choose.%s\n' "$DI" "$R"
	ask pat "  only files or folders with this name (pattern, empty = all): "
	ask tgt "  restore into " "${J_DEST[$2]%/*}/restore-$id-$ET"
	bk_abs "$tgt"
	tgt=$BA
	guard_source "$tgt" "${J_SRC[$2]}" || return 1
	if inside "$tgt" "$EN_REPO"; then
		printf '  %sthat is inside the repository itself%s\n' "$YE" "$R"
		return 1
	fi
	if [[ -d $tgt && -n $(ls -A -- "$tgt" 2>/dev/null) ]]; then
		confirm_yes "  $tgt is not empty — files with the same names are overwritten. Go on? [y/N] " || return 1
	fi
	gate "restore $name into $tgt" || return 1
	mkdir -p -- "$tgt" || return 2
	run_shown en_get "$ER_ID" "$ET" "$id" "$tgt" "$pat" || return 2
	RESTORED=$tgt
}

restore_volume() { # snapshot job-index : into a new volume, never over one that is there
	local sp=$1 raw=${J_RAW[$2]} a tgt rc
	ask a "  restore into a new docker (v)olume, or a (f)older " v
	if [[ $a == [fF]* ]]; then
		restore_folder "$sp" "$2"
		return
	fi
	ask tgt "  name of the new volume " "${J_SRC[$2]}_restore"
	[[ $tgt =~ ^[A-Za-z0-9][A-Za-z0-9_.-]+$ ]] || {
		printf '  %sthat is no name for a volume%s\n' "$YE" "$R"
		return 1
	}
	a=$(bk_dk volume ls -q 2>/dev/null) || {
		printf '  %sdocker does not answer%s\n' "$RE" "$R"
		return 2
	}
	if [[ $'\n'$a$'\n' == *$'\n'"$tgt"$'\n'* ]]; then
		printf '  %sThe volume %s exists. This tool restores into a new one only; point the container at it.%s\n' "$YE" "$tgt" "$R"
		return 1
	fi
	vol_image "$raw"
	gate "restore ${sp##*/} into a new volume $tgt" || return 1
	run_shown bk_dk volume create "$tgt" && vol_name || return 2
	printf '  %s$ gzip -dc %s | docker run … -v %s:/v %s tar -C / -xf -%s\n\n' "$DI" "${sp##*/}" "$tgt" "$VI" "$R"
	bk_unz "$sp" | vol_untar "$tgt" "$VI"
	rc=$((PIPESTATUS[0] + PIPESTATUS[1]))
	BK_VCT=""
	((rc == 0)) || {
		printf '  %s✖ it did not work (code %s). The unfinished volume %s is still there.%s\n' "$RE" "$rc" "$tgt" "$R"
		return 2
	}
	RESTORED="volume $tgt"
}

restore_folder() { # snapshot job-index
	local sp=$1 i=$2 what pat tgt a n=0 list member
	bk_snap_time "${sp##*/}" "${J_ID[$i]}"
	local def="${J_DEST[$i]}/restore-${J_ID[$i]}-${sp##*"${J_ID[$i]}-"}"
	def=${def%.age}
	def=${def%.gpg}
	def=${def%.tar.gz}
	ask what "  restore (a)ll, or (f)iles matching a pattern " a
	list="${TMPDIR:-/tmp}/bk-restore.$$"
	: >"$list"
	if [[ $what == [fF]* ]]; then
		ask pat "  pattern (glob on the stored path, e.g. */config/*.yml or *report*) "
		[[ -n $pat ]] || return 1
		if [[ $sp == *.age || $sp == *.gpg ]]; then
			while IFS= read -r member; do
				[[ -n $member && $member != */ ]] || continue
				# shellcheck disable=SC2053
				[[ $member == $pat || ${member##*/} == $pat ]] && printf '%s\n' "$member" >>"$list" && n=$((n + 1))
			done <<<"$(snap_names "$sp" 2>/dev/null)"
		elif [[ -r $sp.manifest ]]; then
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
			bk_unz "$sp" | tar -xf - -C "$tgt" -T "$list"
		else
			bk_unz "$sp" | tar -xf - -C "$tgt"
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

db_there() { # type name : after bk_dbsrc -> 0 it exists, 1 it does not, 2 nobody can tell
	local n DR_NAME=toolbox
	if [[ $1 == postgres ]]; then
		n=$(dr_pg psql postgres -c "SELECT count(*) FROM pg_database WHERE datname = '$2'" 2>/dev/null </dev/null) ||
			n=$(dr_pg psql "$BD_DB" -c "SELECT count(*) FROM pg_database WHERE datname = '$2'" 2>/dev/null </dev/null)
	else n=$(dr_my "" -e "SELECT count(*) FROM information_schema.schemata WHERE lower(schema_name) = lower('$2')" 2>/dev/null </dev/null); fi
	case ${n%$'\r'} in 0) return 1 ;; 1) return 0 ;; esac
	return 2
}

restore_all() { # snapshot job-index : one database of a -all job, or its files
	local sp=$1 i=$2 id=${J_ID[$2]} a l d src x=.dump rc RS_CS="" re='DEFAULT (CHARACTER SET [A-Za-z0-9_]+ COLLATE [A-Za-z0-9_]+);$'
	local -a names=() more=()
	ask a "  restore a (d)atabase, or the dumps and the accounts as (f)iles " d
	if [[ $a == [fF]* ]]; then
		restore_folder "$sp" "$i"
		return
	fi
	ty_sql "${J_TYPE[$i]}"
	[[ $KIND == postgres ]] || x=.sql.gz
	while IFS= read -r l; do
		[[ $l != toolbox-databases/databases.sql ]] || more=("$l")
		[[ $l != toolbox-databases/*"$x" ]] || { l=${l#*/} && names+=("${l%"$x"}"); }
	done <<<"$(snap_names "$sp" 2>/dev/null)"
	((${#names[@]})) || {
		printf '  %sno database is in it%s\n' "$YE" "$R"
		return 1
	}
	printf '\n  In it:\n'
	printf '    %s\n' "${names[@]}" | act_list
	ask a "  which one: "
	for l in "${names[@]}"; do [[ $l == "$a" ]] && break; done
	[[ -n $a && $l == "$a" ]] || {
		printf '  %sno database of that name is in it%s\n' "$YE" "$R"
		return 1
	}
	src="${J_SRC[$i]}/$a"
	[[ ${J_SRC[$i]} != local ]] || src=$a
	gate "take the dump of $a out of ${sp##*/}" || return 1
	# The plain dump lies in the closed work folder of the job, and its lock is held so that
	# no run clears that meanwhile.
	bk_lock "$id" || {
		printf '  %sthe job is running (pid %s): wait for it%s\n' "$YE" "$BK_LOCKPID" "$R"
		return 1
	}
	d="${BK_STATE:?}/.work.${id:?}"
	rm -rf -- "${d:?}"
	if (umask 077 && mkdir -- "$d") && bk_unz "$sp" | tar -xf - -C "$d" "toolbox-databases/$a$x" ${more[@]+"${more[@]}"} && [[ -s $d/toolbox-databases/$a$x ]]; then
		while IFS= read -r l; do
			[[ $l != *" \`$a\` "* || ! $l =~ $re ]] || RS_CS=" DEFAULT ${BASH_REMATCH[1]}"
		done <<<"$(cat -- "$d/toolbox-databases/databases.sql" 2>/dev/null)"
		restore_db "$d/toolbox-databases/$a$x" "$i" "$KIND" "$src"
		rc=$?
	else
		printf '  %sthe dump of %s could not be taken out of the snapshot%s\n' "$RE" "$a" "$R"
		rc=2
	fi
	rm -rf -- "${d:?}"
	bk_unlock
	return "$rc"
}

restore_mongo() { # snapshot job-index : one database, under a new name unless asked otherwise
	local sp=$1 i=$2 db tgt a l re rc
	local -a cmd=() args=()
	bk_dbsrc "${J_SRC[$i]}" mongodb
	bk_opt "${J_OPT[$i]}" user && BD_USER=$BO
	db=$BD_DB
	if [[ -z $db ]]; then
		if [[ -r $sp.manifest ]]; then
			printf '  Databases in it:\n'
			sed '1,/^--$/d' "$sp.manifest" | sed 's/\..*$//' | sort -u | sed 's/^/    /' | act_list
		fi
		ask db "  which one: "
	fi
	[[ $db =~ ^[A-Za-z0-9_-]+$ ]] || {
		printf '  %sdatabase names here: letters, digits, _ -%s\n' "$YE" "$R"
		return 1
	}
	# mongorestore ends well when it finds nothing of that name.
	if [[ -r $sp.manifest && $sp == *.archive.gz ]] && ! sed '1,/^--$/d' "$sp.manifest" | grep -q "^$db\."; then
		printf '  %sno database of that name is in it%s\n' "$YE" "$R"
		return 1
	fi
	case $db in admin | config | local)
		printf '  %s%s belongs to the server itself (accounts, settings): restore it by hand with mongorestore%s\n' "$YE" "$db" "$R"
		return 1
		;;
	esac
	ask tgt "  restore into database " "${db}_restore"
	[[ $tgt =~ ^[A-Za-z0-9_-]{1,63}$ ]] || {
		printf '  %sdatabase names here: letters, digits, _ -%s\n' "$YE" "$R"
		return 1
	}
	case $tgt in
	admin | config | local)
		printf '  %snot into %s%s\n' "$YE" "$tgt" "$R"
		return 1
		;;
	"$db") printf '\n  %sThis replaces collections in the live database %s.%s\n' "$YE" "$db" "$R" ;;
	*) printf '\n  %sIf the database %s exists already, its collections of the same names are dropped and replaced.%s\n' "$YE" "$tgt" "$R" ;;
	esac
	ask a "  Type the database name to confirm (empty cancels): "
	[[ $a == "$tgt" ]] || return 1
	args=(--archive --gzip --drop --nsInclude "$db.*")
	[[ $tgt == "$db" ]] || args+=(--nsFrom "$db.*" --nsTo "$tgt.*")
	BR_MSG=""
	mg_cmd "${J_RAW[$i]}" mongorestore "${args[@]}" || {
		printf '  %s%s%s\n' "$RE" "$BR_MSG" "$R"
		return 2
	}
	gate "restore ${sp##*/} into database $tgt" || return 1
	printf '  %s$ mongorestore %s < %s%s\n\n' "$DI" "${args[*]}" "${sp##*/}" "$R"
	l="${BK_STATE:?}/.mongo.$$"
	"${cmd[@]}" < <(bk_dec "$sp") 2>&1 | tee -- "$l"
	rc=${PIPESTATUS[0]}
	a=$(grep 'document(s) restored successfully' "$l" | tail -n 1)
	rm -f -- "$l"
	if ((rc != 0)); then
		printf '  %s✖ mongorestore did not finish%s\n' "$RE" "$R"
		return 2
	fi
	# It ends with 0 too when it found nothing of that name, and when documents were refused.
	re='([0-9]+) document\(s\) restored successfully\. ([0-9]+) document\(s\) failed'
	if [[ ! $a =~ $re ]]; then
		printf '  %s✖ mongorestore did not say what it restored%s\n' "$RE" "$R"
		return 2
	elif ((BASH_REMATCH[2] > 0)); then
		printf '  %s✖ %s document(s) were refused%s\n' "$RE" "${BASH_REMATCH[2]}" "$R"
		return 2
	elif ((BASH_REMATCH[1] == 0)); then
		printf '  %s✖ nothing was restored: no database %s is in it, or it holds no document%s\n' "$RE" "$db" "$R"
		return 2
	fi
	RESTORED=$tgt
}

restore_wsl() { # snapshot job-index : into a new distro, never over one that is there
	local sp=$1 i=$2 a tgt dir w
	if bk_win; then ask a "  restore into a new (d)istro, or (f)iles into a folder " d; else a=f; fi
	if [[ $a == [fF]* ]]; then
		restore_folder "$sp" "$i"
		return
	fi
	ask tgt "  name of the new distro " "${J_SRC[$i]}-restore"
	[[ $tgt =~ ^[A-Za-z0-9._-]{1,64}$ && $tgt != -* ]] || {
		printf '  %sdistro names: letters, digits, . _ -%s\n' "$YE" "$R"
		return 1
	}
	BR_MSG=""
	shopt -s nocasematch
	while IFS= read -r a; do [[ -n $a && $a == "$tgt" ]] && BR_MSG=1; done <<<"$(wsl_names)"
	shopt -u nocasematch
	[[ -z $BR_MSG ]] || {
		printf '  %sThe distro %s exists. This tool restores into a new one only.%s\n' "$YE" "$tgt" "$R"
		return 1
	}
	ask dir "  folder for its disk " "$HOME/wsl/$tgt"
	bk_abs "$dir"
	dir=$BA
	[[ ! -e $dir || -z $(ls -A -- "$dir" 2>/dev/null) ]] || {
		printf '  %s%s is not empty%s\n' "$YE" "$dir" "$R"
		return 1
	}
	gate "restore ${sp##*/} into a new distro $tgt in $dir" || return 1
	mkdir -p -- "$dir" || return 2
	w=$(cygpath -w "$dir")
	case $sp in
	*.age | *.gpg)
		printf '  %s$ … | wsl --import %s %s -%s\n\n' "$DI" "$tgt" "$w" "$R"
		bk_unz "$sp" | bk_wsl --import "$tgt" "$w" - || return 2
		;;
	*) run_shown bk_wsl --import "$tgt" "$w" "$(cygpath -w "$sp")" || return 2 ;;
	esac
	printf '  %sIt starts as root: the default user is set in its /etc/wsl.conf ([user] default=NAME).%s\n' "$DI" "$R"
	RESTORED="distro $tgt"
}

restore_elastic() { # elastic:/NAME job-index : indices under new names, in the same cluster
	local name=${1##*/} pat pre body l n=0
	el_ready || {
		printf '  %s%s%s\n' "$RE" "$BR_MSG" "$R"
		return 2
	}
	printf '  job      %s (elastic)\n  source   %s\n  snapshot %s\n\n  Indices in it:\n' "${J_ID[$2]}" "${J_SRC[$2]}" "$name"
	l=$(el_indices "$name") || {
		printf '  %s%s%s\n' "$RE" "$l" "$R"
		return 2
	}
	sed 's/^/    /' <<<"$l" | act_list
	ask pat "  which (a name or pattern, several with a comma; empty = all but hidden ones): "
	[[ -n $pat ]] || pat="*,-.*"
	[[ $pat =~ ^[A-Za-z0-9._*,-]+$ ]] || {
		printf '  %snames and patterns: letters, digits, . _ - * and commas%s\n' "$YE" "$R"
		return 1
	}
	ask pre "  put in front of their names " "restored-"
	[[ $pre =~ ^[a-z0-9][a-z0-9_-]*$ ]] || {
		printf '  %slower case letters, digits, _ and -; they never go back under their own names here%s\n' "$YE" "$R"
		return 1
	}
	# The server refuses an open index of the same name, but would replace a closed one.
	if ! el_req GET "/$pre*?expand_wildcards=all&filter_path=*.settings.index.uuid" || [[ $EB != "{}" ]]; then
		printf '  %sindices that begin with %s are there already (or the server does not say): choose another beginning%s\n' "$YE" "$pre" "$R"
		return 1
	fi
	body="{\"indices\":\"$pat\",\"include_global_state\":false,\"include_aliases\":false,\"rename_pattern\":\"(.+)\",\"rename_replacement\":\"$pre\$1\"}"
	printf '\n  %sThe cluster needs room for them: a full disk stops every index there from being written.%s\n' "$YE" "$R"
	confirm_yes "  Restore them as $pre… in the cluster at $EL_URL? [y/N] " || return 1
	gate "POST $EL_URL/_snapshot/$EL_REPO/$name/_restore $body" || return 1
	printf '  %s$ POST /_snapshot/%s/%s/_restore %s%s\n' "$DI" "$EL_REPO" "$name" "$body" "$R"
	el_req POST "/_snapshot/$EL_REPO/$name/_restore?wait_for_completion=true" "$body" 86400 || {
		el_why "the server did not restore it"
		printf '  %s✖ %s%s\n' "$RE" "$BR_MSG" "$R"
		return 2
	}
	n=$(el_get snapshot.shards.total)
	[[ $n =~ ^[1-9][0-9]*$ && $(el_get snapshot.shards.failed) == 0 ]] || {
		printf '  %s✖ %s shard(s) restored, %s failed%s\n' "$RE" "${n:-0}" "$(el_get snapshot.shards.failed)" "$R"
		return 2
	}
	RESTORED="$pre… ($n shards)"
}

restore_db() { # snapshot job-index [type source] : the last two for a dump out of a -all job
	local sp=$1 i=$2 type=${3:-${J_TYPE[$2]}} dbsrc=${4:-${J_SRC[$2]}} tgt a rc user there=0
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
		(umask 077 && bk_unz "$sp" >"$tgt") || return 2
		printf '  %s✔ %s written%s\n' "$GR" "$tgt" "$R"
		[[ $type == redis ]] && printf '  %sTo load it: stop redis, replace its dump.rdb (CONFIG GET dir) with this file, start redis.%s\n' "$DI" "$R"
		RESTORED=$tgt
		return 0
		;;
	esac
	bk_dbsrc "$dbsrc" "$type"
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
	else
		# Any other database that is there already belongs to somebody too.
		db_there "$type" "$tgt"
		there=$?
		if ((there != 1)); then
			if ((there)); then
				printf '\n  %sCannot tell whether the database %s exists. If it does, what the snapshot holds is replaced in it.%s\n' "$YE" "$tgt" "$R"
			else printf '\n  %sThe database %s exists. What the snapshot holds is dropped there and replaced.%s\n' "$YE" "$tgt" "$R"; fi
			ask a "  Type the database name to confirm (empty cancels): "
			[[ $a == "$tgt" ]] || return 1
		fi
	fi
	if [[ $type == mysql ]]; then
		# mysqldump may name the live database in the dump itself (ALTER DATABASE, USE).
		a=$(dr_my_look "$sp" 2>/dev/null | sed -n 's/^X //p')
		if [[ -n $a ]]; then
			printf '\n  %sThe dump has a statement that reaches past %s: %s%s\n' "$YE" "$tgt" "$a" "$R"
			ask a "  Type $BD_DB, the live database, to run it all the same (empty cancels): "
			[[ $a == "$BD_DB" ]] || return 1
		fi
	fi
	gate "restore ${sp##*/} into database $tgt" || return 1
	if [[ $type == postgres ]]; then
		user=${BD_USER:-postgres}
		if [[ -n $BD_DOCKER ]]; then
			if ((there)); then
				run_shown bk_dk exec "$BD_DOCKER" createdb -U "$user" "$tgt" || ((there == 2)) || return 2
			fi
			printf '  %s$ docker exec -i %s pg_restore -U %s -d %s --no-owner --clean --if-exists < %s%s\n\n' "$DI" "$BD_DOCKER" "$user" "$tgt" "${sp##*/}" "$R"
			bk_dk exec -i "$BD_DOCKER" pg_restore -U "$user" -d "$tgt" --no-owner --clean --if-exists < <(bk_dec "$sp")
			rc=$?
		else
			local -a c=()
			[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
			[[ -n $BD_PORT ]] && c+=(-p "$BD_PORT")
			[[ -n $BD_USER ]] && c+=(-U "$BD_USER")
			if ((there)); then
				run_shown createdb ${c[@]+"${c[@]}"} "$tgt" || ((there == 2)) || return 2
			fi
			if [[ $sp == *.dump ]]; then
				run_shown pg_restore ${c[@]+"${c[@]}"} -d "$tgt" --no-owner --clean --if-exists "$sp"
			else
				printf '  %s$ … | pg_restore -d %s --no-owner --clean --if-exists%s\n\n' "$DI" "$tgt" "$R"
				bk_dec "$sp" | pg_restore ${c[@]+"${c[@]}"} -d "$tgt" --no-owner --clean --if-exists
			fi
			rc=$?
		fi
	else
		user=${BD_USER:-root}
		if [[ -n $BD_DOCKER ]]; then
			printf '  %s$ docker exec %s mysql -e "CREATE DATABASE IF NOT EXISTS `%s`%s"%s\n' "$DI" "$BD_DOCKER" "$tgt" "${RS_CS:-}" "$R"
			bk_dk exec "$BD_DOCKER" sh -c "$BK_MY_SH" sh "$user" -e "CREATE DATABASE IF NOT EXISTS \`$tgt\`${RS_CS:-}" || return 2
			printf '  %s$ gzip -dc %s | docker exec -i %s mysql %s%s\n\n' "$DI" "${sp##*/}" "$BD_DOCKER" "$tgt" "$R"
			bk_unz "$sp" | bk_dk exec -i "$BD_DOCKER" sh -c "$BK_MY_SH" sh "$user" "$tgt"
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
			run_shown "$m" ${c[@]+"${c[@]}"} -e "CREATE DATABASE IF NOT EXISTS \`$tgt\`${RS_CS:-}" || return 2
			printf '  %s$ gzip -dc %s | mysql %s%s\n\n' "$DI" "${sp##*/}" "$tgt" "$R"
			bk_unz "$sp" | "$m" ${c[@]+"${c[@]}"} "$tgt"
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
	term_open "Restore — ${SP##*/}"
	if en_conf "${J_RAW[$JI]}" "${J_ID[$JI]}" "${J_DEST[$JI]}"; then
		RESTORED=""
		if [[ $EN_KIND == elastic ]]; then restore_elastic "$SP" "$JI"; else restore_engine "$SP" "$JI"; fi
		restore_end $?
		return
	fi
	printf '  job      %s (%s)\n  source   %s\n  snapshot %s\n\n' "${J_ID[$JI]}" "${J_TYPE[$JI]}" "${J_SRC[$JI]}" "$SP"
	bk_crypt_conf "${J_RAW[$JI]}"
	case $SP in *.age | *.gpg)
		open_key || {
			term_close "not restored: no key" "$RE"
			return
		}
		;;
	esac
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
	case ${J_TYPE[$JI]} in
	folder | config) restore_folder "$SP" "$JI" ;;
	volume) restore_volume "$SP" "$JI" ;;
	*-all) restore_all "$SP" "$JI" ;;
	mongodb) restore_mongo "$SP" "$JI" ;;
	wsl) restore_wsl "$SP" "$JI" ;;
	*) restore_db "$SP" "$JI" ;;
	esac
	restore_end $?
}

restore_end() { # 0|1|2 : how a restore of SP ended
	bk_stamp
	case $1 in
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
	KEY:D) do_drill ;;
	KEY:U) do_restore ;;
	KEY:c) do_prune ;;
	KEY:F) do_offsite ;;
	KEY:W) do_report ;;
	KEY:P) do_ping ;;
	KEY:H) do_pitr ;;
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
		--json)
			A_JSON=1
			[[ -n $ACT ]] || ACT=list
			;;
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
		--drill)
			ACT=drill
			A_ID=${2:-}
			(($# > 1)) && shift
			;;
		--copy | --fetch)
			ACT=${1#--}
			A_ID=${2:-}
			(($# > 1)) && shift
			if [[ -n ${2:-} && ${2:-} != -* ]]; then
				A_FILE=$2
				shift
			fi
			;;
		--ping | --pitr)
			ACT=${1#--}
			A_ID=${2:-}
			(($# > 1)) && shift
			;;
		--report) ACT=report ;;
		--now) BK_NOW=1 ;;
		-v | --verbose) BK_VERB=1 ;;
		run | verify | drill | copy | fetch)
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
	drill)
		[[ -n $A_ID && $A_ID != -* ]] || {
			printf 'usage: run.sh --drill ID [--jobs FILE] [--state DIR]\n' >&2
			exit 2
		}
		bk_drill "$A_ID"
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
	copy | fetch | ping | pitr)
		[[ -n $A_ID && $A_ID != -* ]] || {
			printf 'usage: run.sh --%s ID [--jobs FILE] [--state DIR]\n' "$ACT" >&2
			exit 2
		}
		case $ACT in
		copy) bk_copy_by_hand "$A_ID" "$A_FILE" ;;
		fetch) bk_fetch "$A_ID" "$A_FILE" ;;
		ping) bk_ping_set "$A_ID" ;;
		*) bk_pitr "$A_ID" ;;
		esac
		exit $?
		;;
	report)
		scan_apply <<EOF
$(scan_job)
EOF
		bk_report "$A_JSON"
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
