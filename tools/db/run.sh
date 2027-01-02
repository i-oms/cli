#!/usr/bin/env bash
# ============================================================================
#  DATABASE MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Postgres, MySQL/MariaDB, Redis and SQLite through their own clients;
#  Elasticsearch, OpenSearch, Typesense and Meilisearch over HTTP (search.sh);
#  MongoDB, SQL Server (mostly reading), PgBouncer and ProxySQL pools.
#  Sheets 01 servers 02 databases 03 tables 04 objects 05 sessions 06 users
#         07 queries (saved and recent)
#  Keys   ↑↓ / j k  move    ←→ / Tab / h l  switch sheet    1–7  a sheet
#         Enter  servers → databases / schemas → tables → rows · run a query
#         R run a query   E edit · a row (row browser) · rights   w save
#         X explain   W read-only mode   e engine shell   C copy to a server
#         i new   d remove / drop   v settings · structure · definition · grants
#         S schema filter   f object kind · sessions: locks …   c row count
#         a advice: settings · growth · indexes, free space   + load more
#         D dump / CSV  U restore  x maintain  t (un)lock · pause pool  P / A password
#         A on a saved query: a check with limits, alerts and a schedule
#         K cancel (twice: end session)  T test  r refresh  / find  q quit
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [SERVER | query:NAME]  problems, exit 0-3  -h / --help  this
#  Env    DB_CONF  DB_QUERIES  DB_TMO / DB_QTMO (s)  DB_READONLY=1  DB_DUMP_DIR
#         DB_DOCKER_FILTER  DB_NO_DOCKER=1  DB_AUTO (s)  DB_ROWS (page, 100)
#         DB_CHECKS  DB_XTMO (s, explain)  DB_SAMPLE (redis keys looked at)
#  Needs  psql / mysql / redis-cli / sqlite3 / mongosh / sqlcmd / curl, or docker
#         (docker exec, no client here). Passwords are never stored.
#  Config settings.conf, connections.conf, queries.conf, checks.conf, state/
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Database Manager needs bash."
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
DB_CONF_SET=${DB_CONF:+1}
DB_CONF=${DB_CONF:-"${SCRIPT_DIR}/connections.conf"}
DB_TMO=${DB_TMO:-20}
DB_AUTO=${DB_AUTO:-5}
DB_DUMP_DIR=${DB_DUMP_DIR:-"${HOME:-.}/db-dumps"}
DB_ROWS=${DB_ROWS:-100} # rows per page of the table browser
[[ $DB_ROWS =~ ^[1-9][0-9]{0,4}$ ]] || DB_ROWS=100
DB_QUERIES=${DB_QUERIES:-"${SCRIPT_DIR}/queries.conf"} # saved and recent queries
DB_CHECKS_SET=${DB_CHECKS:+1}
DB_CHECKS=${DB_CHECKS:-"${SCRIPT_DIR}/checks.conf"} # saved queries as checks (change.sh)
DB_STATE=${DB_STATE:-"${SCRIPT_DIR}/state"}         # table sizes over time, what was confirmed
DB_QTMO=${DB_QTMO:-0}                                  # a query's time limit (s); 0 = none, Ctrl-C cancels
[[ $DB_QTMO =~ ^[0-9]{1,6}$ ]] || DB_QTMO=0
DB_READONLY=${DB_READONLY:-0} # 1 = start with read-only mode on (W)
[[ $DB_READONLY == 1 ]] || DB_READONLY=0
Q_HIST=100 # recent queries kept

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its table with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# docker with Git Bash's path conversion off (dk / dk_tty, lib/docker.sh,
# shared with the docker tool) and the watchdog (ut_tmo, lib/util.sh). A lone
# copy of this folder has no lib/: --list then gets one-line fallbacks (dk as
# in the library; ut_tmo without a watchdog). dk_tty is TUI-only.
DK_LIB="${SCRIPT_DIR}/../../lib/docker.sh"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/docker.sh
[[ -r $DK_LIB ]] && . "$DK_LIB"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# Schedules of the query checks.
# shellcheck source=../../lib/sched.sh
[[ -r ${SCRIPT_DIR}/../../lib/sched.sh ]] && . "${SCRIPT_DIR}/../../lib/sched.sh"
[[ -n ${_DK_LIB_LOADED:-} ]] || dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() {
	shift
	"$@"
}
# Without it the room for a dump is "not known" (db_room).
declare -F ut_free >/dev/null || ut_free() { BFREE=""; }
# The search engines (Elasticsearch, OpenSearch, Typesense, Meilisearch) live
# in their own file in this folder.
# shellcheck source=search.sh
. "${SCRIPT_DIR}/search.sh" || exit 1
# The monitoring views (locks, transactions, replication, slow queries, index
# advice) live in theirs.
# shellcheck source=insight.sh
. "${SCRIPT_DIR}/insight.sh" || exit 1
# Settings, growth, free space; then explain, checks, copy, rights, row edits.
# shellcheck source=advice.sh
. "${SCRIPT_DIR}/advice.sh" || exit 1
# shellcheck source=change.sh
. "${SCRIPT_DIR}/change.sh" || exit 1
# MongoDB, SQL Server and the connection poolers: one file each.
# shellcheck source=mongo.sh
. "${SCRIPT_DIR}/mongo.sh" || exit 1
# shellcheck source=mssql.sh
. "${SCRIPT_DIR}/mssql.sh" || exit 1
# shellcheck source=pooler.sh
. "${SCRIPT_DIR}/pooler.sh" || exit 1

# --- State ------------------------------------------------------------------
SHEETS=7 # 0 servers  1 databases  2 tables  3 objects  4 sessions  5 users  6 queries
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0)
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
TUI_NAME="Database Manager"
SUBTITLE="servers, tables, objects, sessions, dumps"
SHEET_FULL=(SERVERS DATABASES TABLES OBJECTS SESSIONS USERS QUERIES)
SHEET_ABBR=(SRV DB TBL OBJ SES USR QRY)
SHEET_COUNTED=(1 1 1 1 1 1 1)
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
IDLE_EVERY=1 # SESSIONS refreshes itself every DB_AUTO seconds

LOADED=0
JOB="" # scan | act | count
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0 0 0)
LAST_SCAN=0
LASTK_ID="" # K twice on the same session within 10 s = terminate
LASTK_AT=0

# Connections (scan "C|" + "P|" lines)
C_NAME=() C_ENG=() C_HOST=() C_PORT=() C_USER=() C_DB=() C_OPT=() C_SRC=()
C_ST=() C_VER=() C_UP=() C_CONN=() C_MAX=() C_SIZE=() C_ROLE=() C_ERR=() C_CDB=() C_CUSR=()
C_SR=() # search engines (H line): "health|cluster|nodes|indexes|docs|mem-used|mem-max", by connection index
# Details of the current server (CURN) and database (CURDB)
CURN=""
CURDB=""
DET_FOR=""
DET_ERR=""
D_NAME=() D_SIZE=() D_OWNER=() D_ENC=() D_TBL=() D_FLAG=()
T_SCH=() T_NAME=() T_ROWS=() T_DATA=() T_IDX=() T_EXTRA=() T_KIND=() T_DEAD=()
T_EXACT=() # 1 where T_ROWS is an exact count (c), not the catalog's estimate
X_ID=() X_USER=() X_DB=() X_CLI=() X_STATE=() X_SECS=() X_WAIT=() X_APP=() X_QUERY=() X_XACT=() X_BORN=()
U_NAME=() U_SUPER=() U_LOGIN=() U_CDB=() U_CROLE=() U_REPL=() U_MEMBER=() U_VALID=()
U_GRANT=() # scan-fed grants/access summary per user (G rows), for the detail pane
# Schemas of every database (postgres; N_DB is the database each belongs
# to) and the current database's objects: indexes (i), functions (f),
# procedures (p), aggregates (a), triggers (t), sequences (s), events (e).
# O_INFO / O_INFO2 / O_FLAG depend on the kind (see scan_job).
N_DB=() N_NAME=() N_OWNER=() N_TBL=() N_SIZE=()
O_KIND=() O_SCH=() O_NAME=() O_TBL=() O_SIZE=() O_INFO=() O_INFO2=() O_FLAG=() O_ID=()
CURSCH=""       # schema filter of TABLES / OBJECTS ("" = every schema)
LOADED_SCH=""   # the schema the lists were read for ("" = every schema)
LIST_CAPPED=0   # 1 when a list hit its row cap, so a filter must ask the server
LIST_CAP=500    # rows read for each list; + doubles it
CAP_T=0 CAP_O=0 # which lists hit it: TABLES, OBJECTS
OKIND=""        # object-kind filter of OBJECTS ("" = every kind)
SCH_BASE=100000 # DATABASES rows from this index up are schemas (N_* index + base)
CNT_FOR=-1      # the table a running exact count belongs to
CNT_NAME=""
# The detail pane's "largest" bars: DBV holds one size per row of the ranked
# list and DBR_ORD its largest indexes; both are kept while DBR_KEY (the list
# and its sizes) is unchanged, so a frame never re-ranks thousands of tables.
DBV=() DBR_ORD=() DBR_KEY=""

# Passwords typed with A live only in this process (never on disk or argv).
DB_PWN=() DB_PWV=()

# Saved (s) and recent (h) queries from queries.conf (q_load).
Q_KIND=() Q_ENG=() Q_SRV=() Q_DB=() Q_AT=() Q_SECS=() Q_RC=() Q_RES=() Q_NAME=() Q_SQL=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Small helpers (tool-local: --list runs without lib/tui.sh) ----------------
db_human() { # bytes -> HB: 512B 1.4K 3.2M 1.1G ("-" when unknown/negative)
	local b=${1:-}
	[[ $b =~ ^[0-9]+$ ]] || {
		HB="-"
		return
	}
	if ((b < 1024)); then
		HB="${b}B"
	elif ((b < 1048576)); then
		HB="$((b / 1024)).$(((b % 1024) * 10 / 1024))K"
	elif ((b < 1073741824)); then
		HB="$((b / 1048576)).$(((b % 1048576) * 10 / 1048576))M"
	else
		HB="$((b / 1073741824)).$(((b % 1073741824) * 10 / 1073741824))G"
	fi
}

db_count() { # n -> HN: 950  12k  3.4M rows
	local n=${1:-}
	[[ $n =~ ^[0-9]+$ ]] || {
		HN="-"
		return
	}
	if ((n < 10000)); then
		HN=$n
	elif ((n < 1000000)); then
		HN="$((n / 1000))k"
	else
		HN="$((n / 1000000)).$(((n % 1000000) / 100000))M"
	fi
}

db_dur() { # seconds -> HD: 45s 12m 3h 2d
	local s=${1:-0}
	[[ $s =~ ^[0-9]+$ ]] || s=0
	if ((s < 60)); then
		HD="${s}s"
	elif ((s < 3600)); then
		HD="$((s / 60))m"
	elif ((s < 86400)); then
		HD="$((s / 3600))h$(((s % 3600) / 60))m"
	else
		HD="$((s / 86400))d$(((s % 86400) / 3600))h"
	fi
}

db_eng_label() { # engine -> EL: pg / mysql / maria / redis / sqlite
	case $1 in
	postgres) EL=pg ;;
	mariadb) EL=maria ;;
	elastic) EL=es ;;
	mongodb) EL=mongo ;;
	pgbouncer) EL=pgb ;;
	opensearch) EL=os ;;
	typesense) EL=ts ;;
	*) EL=$1 ;;
	esac
}

db_default_port() { # engine -> DP
	case $1 in
	postgres) DP=5432 ;;
	mysql | mariadb) DP=3306 ;;
	redis) DP=6379 ;;
	mongodb) DP=27017 ;;
	mssql) DP=1433 ;;
	pgbouncer) DP=6432 ;;
	proxysql) DP=6032 ;;
	elastic | opensearch) DP=9200 ;;
	typesense) DP=8108 ;;
	meili) DP=7700 ;;
	*) DP="" ;;
	esac
}

db_opt() { # options-string key -> OV (value, "" when absent); 1 when absent
	local o=",$1," k=$2
	OV=""
	case $o in *",$k="*) ;; *",$k,"*)
		OV=1
		return 0
		;;
	*) return 1 ;; esac
	OV=${o#*",$k="}
	OV=${OV%%,*}
}

# Identifiers and literals. User input never reaches SQL unquoted: names a
# user types for something new must match db_ok_name; names that come from
# the server's own catalog are quoted with the engine's rules.
db_ok_name() { [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]]; }
db_qi() { # engine name -> QI, a quoted identifier
	case $1 in
	mysql | mariadb) QI="\`${2//\`/\`\`}\`" ;;
	mssql) QI="[${2//]/]]}]" ;;
	*) QI="\"${2//\"/\"\"}\"" ;;
	esac
}
db_ql() { # engine text -> QL, a quoted string literal
	local s=$2
	case $1 in mysql | mariadb) s=${s//\\/\\\\} ;; esac
	s=${s//\'/\'\'} # not inside double quotes: bash 3.2 would keep the backslashes
	QL="'$s'"
}
db_qr() { # text -> QR, a redis-cli argument in double quotes
	local s=${1//\\/\\\\}
	s=${s//\"/\\\"}
	QR="\"$s\""
}

db_pw() { # connection name -> PWV, the session password ("" when none)
	local i
	PWV=""
	for ((i = 0; i < ${#DB_PWN[@]}; i++)); do
		[[ ${DB_PWN[$i]} == "$1" ]] && PWV=${DB_PWV[$i]} && return 0
	done
	return 1
}

db_idx() { # connection name -> CI (index), 1 when not listed
	local i
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		[[ ${C_NAME[$i]} == "$1" ]] && CI=$i && return 0
	done
	CI=-1
	return 1
}

db_is_docker() { db_opt "${C_OPT[$1]}" container; }

# --- Connections file -----------------------------------------------------------
# connections.conf (git-ignored), one connection per line, `|`-separated:
#   name | engine | host | port | user | database | options
# engine: postgres | mysql | mariadb | redis | sqlite | mongodb | mssql |
# elastic | opensearch | typesense | meili | pgbouncer | proxysql.  host: a name, an IP, a socket dir (postgres) / socket
# file (mysql, also options socket=), or the database FILE for sqlite.
# options: comma-separated key=value — sslmode= (postgres: disable|require|
# verify-full …), ssl=1 (mysql/redis TLS), container=NAME (talk to that docker
# container through `docker exec`), hostport=N (a container without curl:
# its published API port), tls=1 / cacert=PATH (search over https),
# apikey=1 (elastic/opensearch: the key is an API key, not a password),
# authdb=NAME (mongodb: where the user is kept, admin by default).
# Passwords are never written here: ~/.pgpass, ~/.my.cnf, REDISCLI_AUTH,
# ELASTIC_PASSWORD, OPENSEARCH_PASSWORD, TYPESENSE_API_KEY, MEILI_MASTER_KEY,
# or A in the TUI (kept in memory for the session only).
DB_CONF_HEAD='# Database Manager connections (tools/db). One per line:
#   name | engine | host | port | user | database | options
# engine: postgres | mysql | mariadb | redis | sqlite (host = the .db file)
#         mongodb | mssql (SQL Server) | pgbouncer | proxysql (admin console)
#         elastic | opensearch | typesense | meili (search engines, over HTTP)
# options: sslmode=require, ssl=1, socket=/path, container=NAME (docker exec)
#          tls=1, cacert=/path, apikey=1 (search engines), authdb=NAME (mongodb)
# Passwords and keys are never stored here (use ~/.pgpass, ~/.my.cnf,
# REDISCLI_AUTH, ELASTIC_PASSWORD, OPENSEARCH_PASSWORD, TYPESENSE_API_KEY,
# MEILI_MASTER_KEY, or A in the tool).'

db_read_conf() { # -> "C|…" lines for the saved connections on stdout
	local line n e h p u d o
	[[ -r $DB_CONF ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in "" | "#"* | [[:space:]]"#"*) continue ;; esac
		IFS='|' read -r n e h p u d o <<<"$line"
		n=$(db_trim_s "$n")
		[[ -n $n ]] || continue
		e=$(db_trim_s "$e")
		case $e in
		postgres | postgresql | pg) e=postgres ;;
		mysql | mariadb | redis | sqlite | elastic | opensearch | typesense | meili | mongodb | mssql | pgbouncer | proxysql) ;;
		mongo) e=mongodb ;;
		sqlserver) e=mssql ;;
		sqlite3) e=sqlite ;;
		elasticsearch | es) e=elastic ;;
		meilisearch) e=meili ;;
		*) continue ;;
		esac
		printf 'C|%s|%s|%s|%s|%s|%s|%s|saved\n' "$n" "$e" "$(db_trim_s "$h")" "$(db_trim_s "$p")" \
			"$(db_trim_s "$u")" "$(db_trim_s "$d")" "$(db_trim_s "$o")"
	done <"$DB_CONF"
}
db_trim_s() { # text -> stdout without surrounding blanks (scan path only)
	local s=$1
	s=${s#"${s%%[![:space:]]*}"}
	s=${s%"${s##*[![:space:]]}"}
	printf '%s' "$s"
}

# --- Discovery ------------------------------------------------------------------
# Database containers (docker ps) and local servers on default ports when the
# matching client is installed. Discovered rows are not saved.
db_discover() { # saved-names -> "C|…" lines
	local saved=" $1 " line n img ports st eng
	if [[ ${DB_NO_DOCKER:-0} != 1 ]] && command -v docker >/dev/null 2>&1; then
		while IFS='|' read -r n img ports st; do
			[[ -n $n ]] || continue
			# shellcheck disable=SC2053
			[[ $n == ${DB_DOCKER_FILTER:-*} ]] || continue
			local xo=""
			case ${img##*/} in
			*pgbouncer*) eng=pgbouncer ;;
			proxysql*) eng=proxysql ;;
			mongo | mongo:* | mongo@* | mongodb-*-server*) eng=mongodb ;;
			postgres* | postgis* | timescale* | *pgvector*) eng=postgres ;;
			mariadb*) eng=mariadb ;;
			mysql* | percona*) eng=mysql ;;
			redis* | valkey* | keydb*) eng=redis ;;
			server | server:* | server@* | azure-sql-edge*)
				[[ $img == mcr.microsoft.com/* ]] || continue
				eng=mssql
				;;
			*)
				sr_img_eng "$img" "$ports" || continue
				eng=$SE
				[[ -n $SP ]] && xo=",hostport=$SP"
				;;
			esac
			case $saved in *" docker:$n "*) continue ;; esac
			printf 'C|docker:%s|%s|%s||||container=%s%s|docker\n' "$n" "$eng" "${img//|/!}" "$n" "$xo"
		done < <(dk ps --format '{{.Names}}|{{.Image}}|{{.Ports}}|{{.Status}}' 2>/dev/null)
	fi
	local p c e
	for p in postgres:5432:psql mysql:3306:mysql redis:6379:redis-cli elastic:9200:curl typesense:8108:curl meili:7700:curl \
		mongodb:27017:mongosh mssql:1433:sqlcmd pgbouncer:6432:psql proxysql:6032:mysql; do
		e=${p%%:*}
		c=${p##*:}
		p=${p#*:}
		p=${p%%:*}
		command -v "$c" >/dev/null 2>&1 || {
			[[ $c == mysql ]] && command -v mariadb >/dev/null 2>&1 || continue
		}
		case $saved in *" local:$e "*) continue ;; esac
		(exec 3<>"/dev/tcp/127.0.0.1/$p") 2>/dev/null || continue
		printf 'C|local:%s|%s|127.0.0.1|%s||||local\n' "$e" "$e" "$p"
	done
}

db_tmp_trap() { # in a MySQL client's subshell: PWV in a 0600 options file DB_TF, never in argv; it goes however the subshell ends
	local w
	DB_TF=""       # not a local: bash 3.2 drops locals before it runs the EXIT trap
	trap '[[ -n $DB_TF ]] && rm -f "$DB_TF"' EXIT
	trap 'exit 129' HUP
	trap : INT # the client's own key (it cancels a query); if it dies of it, the subshell ends too
	trap 'exit 143' TERM
	DB_TF=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX") || exit 1
	chmod 600 "$DB_TF"
	w=${PWV//\\/\\\\}
	w=${w//\"/\\\"}
	{
		# ~/.my.cnf is read after this file, and a password there would win: it is
		# read in here instead, and not found a second time. Windows clients do not read it.
		if [[ $OS_NAME != Windows && -r ${HOME:-/}/.my.cnf ]]; then printf '!include %s\n' "$HOME/.my.cnf"; fi
		printf '[client]\npassword="%s"\n' "$w"
	} >"$DB_TF"
	export MYSQL_HISTFILE="${MYSQL_HISTFILE:-${HOME:-}/.mysql_history}"
	[[ $OS_NAME == Windows ]] || export HOME=$DB_TF
}

# --- Running a client ---------------------------------------------------------------
# The sh -c bodies used inside a container. Credentials stay inside the
# container (its own environment), never on the host's command line.
DB_SH_PG='u=${2:-${POSTGRES_USER:-postgres}}; d=${1:-${POSTGRES_DB:-$u}}; shift 2; exec psql -X -U "$u" -d "$d" "$@"'
DB_SH_MY='d=$1; u=${2:-root}; shift 2
c=mysql; command -v mysql >/dev/null 2>&1 || c=mariadb
p=${MYSQL_ROOT_PASSWORD:-${MARIADB_ROOT_PASSWORD:-}}
f=${MYSQL_ROOT_PASSWORD_FILE:-${MARIADB_ROOT_PASSWORD_FILE:-}}
[ -z "$p" ] && [ -n "$f" ] && [ -r "$f" ] && p=$(cat "$f")
[ "$u" != root ] && p=${MYSQL_PASSWORD:-${MARIADB_PASSWORD:-}}
umask 077; t=$(mktemp /tmp/.dbtool.XXXXXX 2>/dev/null) || t=/tmp/.dbtool.$$
trap "rm -f $t" EXIT; trap "exit 129" HUP; trap : INT; trap "exit 143" TERM
printf "[client]\nuser=%s\npassword=%s\n" "$u" "$p" >"$t"
"$c" --defaults-extra-file="$t" --default-character-set=utf8mb4 ${d:+"--database=$d"} "$@"; r=$?; exit $r'
# The port is the one in the server's process title ("redis-sentinel *:26379
# [sentinel]"): a sentinel and many cluster nodes do not listen on 6379.
DB_SH_RDP='p=$(tr "\0" " " </proc/1/cmdline 2>/dev/null | sed -n "s/^[^ ]*-se[a-z]* [^ ]*:\([0-9][0-9]*\) .*/\1/p"); p=${p:-6379}
'
DB_SH_RD='n=${1:-0}; shift 2
[ -n "${REDIS_PASSWORD:-}" ] && export REDISCLI_AUTH="$REDIS_PASSWORD"
c=redis-cli; command -v redis-cli >/dev/null 2>&1 || c=valkey-cli
'$DB_SH_RDP'exec "$c" --no-auth-warning -p "$p" -n "$n" "$@"'
DB_SH_DUMP_PG='u=${2:-${POSTGRES_USER:-postgres}}; d=$1; shift 2; exec "$@" -U "$u" ${d:+"$d"}'

db_my_args() { # idx client : in a client's subshell; the login and address options -> MYA. PWV from db_pw
	local o=${C_OPT[$1]} h=${C_HOST[$1]} p=${C_PORT[$1]}
	MYA=()
	if [[ -n $PWV ]]; then
		db_tmp_trap
		MYA=("--defaults-extra-file=$DB_TF")
	fi
	if db_opt "$o" socket; then
		MYA+=("--socket=$OV")
	elif [[ $h == /* ]]; then
		MYA+=("--socket=$h")
	else
		[[ -n $h ]] && MYA+=(-h "$h" --protocol=TCP)
		[[ -n $p ]] && MYA+=(-P "$p")
	fi
	[[ -n ${C_USER[$1]} ]] && MYA+=(-u "${C_USER[$1]}")
	if db_opt "$o" ssl; then # MySQL 8 dropped --ssl, MariaDB never had --ssl-mode
		if [[ $("$2" --version 2>/dev/null) == *MariaDB* ]]; then MYA+=(--ssl); else MYA+=(--ssl-mode=REQUIRED); fi
	fi
	return 0
}

db_client() { # idx db mode args... : run the engine client; stdin/stdout pass through
	# mode: q = batch (rows on stdout, never prompts)   i = interactive shell
	#       s = statements shown to the user   t = s with bordered tables (mysql)
	local i=$1 db=$2 mode=$3 e=${C_ENG[$1]} o=${C_OPT[$1]} h=${C_HOST[$1]} p=${C_PORT[$1]} u=${C_USER[$1]}
	shift 3
	local -a a=()
	case $e in
	mongodb)
		mg_client "$i" "$db" "$mode"
		return
		;;
	mssql)
		ms_client "$i" "$db" "$mode" "$@"
		return
		;;
	pgbouncer | proxysql)
		pl_client "$i" "$mode" "$@"
		return
		;;
	esac
	if db_opt "$o" container; then
		local ctr=$OV
		local -a x=(exec -i)
		[[ $mode == i ]] && x=(exec -it)
		case $e in
		postgres)
			case $mode in q) a=(-q -A -t "-F|" -v ON_ERROR_STOP=0) ;; s) a=(-v ON_ERROR_STOP=1) ;; esac
			if [[ $mode == i ]]; then
				dk_tty "${x[@]}" "$ctr" sh -c "$DB_SH_PG" sh "$db" "$u" ${a[@]+"${a[@]}"} "$@"
			else
				dk "${x[@]}" "$ctr" sh -c "$DB_SH_PG" sh "$db" "$u" ${a[@]+"${a[@]}"} "$@"
			fi
			;;
		mysql | mariadb)
			case $mode in q) a=(-N -B --force) ;; t) a=(--table) ;; esac
			if [[ $mode == i ]]; then
				dk_tty "${x[@]}" "$ctr" sh -c "$DB_SH_MY" sh "$db" "$u" ${a[@]+"${a[@]}"} "$@"
			else
				dk "${x[@]}" "$ctr" sh -c "$DB_SH_MY" sh "$db" "$u" ${a[@]+"${a[@]}"} "$@"
			fi
			;;
		redis)
			if [[ $mode == i ]]; then
				dk_tty "${x[@]}" "$ctr" sh -c "$DB_SH_RD" sh "${db:-0}" "" "$@"
			else
				dk "${x[@]}" "$ctr" sh -c "$DB_SH_RD" sh "${db:-0}" "" "$@"
			fi
			;;
		*) return 127 ;;
		esac
		return
	fi
	db_pw "${C_NAME[$i]}"
	case $e in
	postgres)
		command -v psql >/dev/null 2>&1 || {
			echo "psql: command not found" >&2
			return 127
		}
		a=(-X)
		[[ -n $h ]] && a+=(-h "$h")
		[[ -n $p ]] && a+=(-p "$p")
		[[ -n $u ]] && a+=(-U "$u")
		[[ -n $db ]] && a+=(-d "$db")
		case $mode in q) a+=(-w -q -A -t "-F|" -v ON_ERROR_STOP=0) ;; s) a+=(-v ON_ERROR_STOP=1) ;; esac
		(
			[[ -n $PWV ]] && export PGPASSWORD=$PWV
			db_opt "$o" sslmode && export PGSSLMODE=$OV
			export PGCONNECT_TIMEOUT=${PGCONNECT_TIMEOUT:-5}
			exec psql "${a[@]}" "$@"
		)
		;;
	mysql | mariadb)
		local c=mysql
		command -v mysql >/dev/null 2>&1 || c=mariadb
		command -v "$c" >/dev/null 2>&1 || {
			echo "mysql: command not found" >&2
			return 127
		}
		(
			db_my_args "$i" "$c"
			a=(${MYA[@]+"${MYA[@]}"} --connect-timeout=5)
			[[ -n $db ]] && a+=("--database=$db")
			# Else it follows the locale: text sent from a C locale would be stored wrong.
			[[ $mode == i ]] || a+=(--default-character-set=utf8mb4)
			case $mode in q) a+=(-N -B --force) ;; t) a+=(--table) ;; esac
			"$c" "${a[@]}" "$@"
			r=$? # not the last command: an exec in its place would skip the trap
			exit $r
		)
		;;
	redis)
		command -v redis-cli >/dev/null 2>&1 || {
			echo "redis-cli: command not found" >&2
			return 127
		}
		a=(--no-auth-warning)
		[[ -n $h ]] && a+=(-h "$h")
		[[ -n $p ]] && a+=(-p "$p")
		[[ -n $u ]] && a+=(--user "$u")
		db_opt "$o" ssl && a+=(--tls)
		a+=(-n "${db:-0}")
		(
			[[ -n $PWV ]] && export REDISCLI_AUTH=$PWV
			exec redis-cli "${a[@]}" "$@"
		)
		;;
	sqlite)
		command -v sqlite3 >/dev/null 2>&1 || {
			echo "sqlite3: command not found" >&2
			return 127
		}
		a=()
		case $mode in q) a=(-batch -noheader -separator "|") ;; s) a=(-bail -header -column) ;; esac
		sqlite3 ${a[@]+"${a[@]}"} "$h" "$@"
		;;
	esac
}

db_q() { # idx db : stdin = SQL / redis commands -> rows on stdout, under DB_TMO
	ut_tmo "$DB_TMO" db_client "$1" "$2" q "${@:3}"
}

db_qz() { # idx db sql [client-option...] -> QZ (rows; mysql and proxysql tabs already `|`), QZE (stderr), rc
	# The script ends with a marker row; when it is missing the answer was cut
	# short (docker exec on Windows can lose piped stdin under load) and the
	# query runs once more. Refusals (auth, down, no client) are not retried.
	local e=${C_ENG[$1]} n rc=1 f
	f=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || f=""
	for n in 1 2; do
		if [[ -n $f ]]; then
			QZ=$(printf '%s\n%s\n' "$3" "select 'Z';" | db_q "$1" "$2" "${@:4}" 2>"$f")
			rc=$?
			QZE=$(<"$f")
		else
			QZ=$(printf '%s\n%s\n' "$3" "select 'Z';" | db_q "$1" "$2" "${@:4}" 2>/dev/null)
			rc=$?
			QZE=""
		fi
		case $e in mysql | mariadb | proxysql) QZ=$(printf '%s\n' "$QZ" | db_tab2bar) ;; esac
		if [[ $'\n'$QZ$'\n' == *$'\n'Z$'\n'* ]]; then
			rc=0
			break
		fi
		((rc == 0)) && rc=1
		[[ -n $QZE ]] || QZE="incomplete answer from the server"
		db_errclass "$QZE"
		[[ $EC == error ]] || break
	done
	[[ -n $f ]] && rm -f "$f"
	return $rc
}

db_errclass() { # stderr text -> EC: auth | down | noclient | denied | error
	case $1 in
	*"command not found"* | *"not found"*"exec"* | *"executable file not found"*) EC=noclient ;;
	*"password authentication failed"* | *"no password supplied"* | *"Access denied"* | *"Authentication failed"* | *"requires authentication"* | *"Login failed for user"* | *"ProxySQL Error: Access denied"* | *"NOAUTH"* | *"WRONGPASS"* | *"authentication failed"*) EC=auth ;;
	*"Connection refused"* | *ECONNREFUSED* | *ENOTFOUND* | *"Login timeout expired"* | *"could not connect"* | *"Can't connect"* | *"timed out"* | *"No such container"* | *"is not running"* | *"Could not connect"* | *"Name or service not known"* | *"could not translate host"* | *"unable to open database"*) EC=down ;;
	*"permission denied"* | *"Permission denied"* | *"not authorized on"* | *"permission was denied"* | *"FATAL:  not allowed"* | *"can only connect locally"*) EC=denied ;;
	*) EC=error ;;
	esac
}

db_tab2bar() { # stdin (mysql -B rows) -> `|` rows (a `|` inside a value becomes !)
	local line
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line//|/!}
		printf '%s\n' "${line//$'\t'/|}"
	done
}

# --- Fixed catalog queries ----------------------------------------------------------
SQL_PG_PROBE="select 'P', current_setting('server_version'), extract(epoch from now()-pg_postmaster_start_time())::bigint, (select count(*) from pg_stat_activity where backend_type='client backend'), current_setting('max_connections'), (select coalesce(sum(pg_database_size(datname)),0) from pg_database where has_database_privilege(datname,'CONNECT')), case when pg_is_in_recovery() then 'replica' else 'primary' end, current_database(), current_user;"
SQL_PG_DET="select 'D', datname, case when has_database_privilege(datname,'CONNECT') then pg_database_size(datname) else -1 end, pg_get_userbyid(datdba), pg_encoding_to_char(encoding)||' '||datcollate, '', (case when datistemplate then 't' else '' end)||(case when not datallowconn then 'n' else '' end)||(case when datname in ('postgres','template0','template1') then 's' else '' end) from pg_database order by 3 desc;
select 'X', pid, coalesce(usename,''), coalesce(datname,''), coalesce(host(client_addr),'local'), coalesce(state,''), coalesce(extract(epoch from now()-coalesce(query_start,backend_start))::bigint,0), coalesce(wait_event_type||':'||wait_event,''), replace(coalesce(application_name,''),'|','!'), replace(replace(replace(coalesce(query,''),chr(10),' '),chr(13),' '),'|','!'), coalesce(extract(epoch from now()-xact_start)::bigint::text,''), coalesce(extract(epoch from backend_start)::text,'') from pg_stat_activity where pid<>pg_backend_pid() and backend_type='client backend' order by 7 desc;
select 'U', rolname, rolsuper::int, rolcanlogin::int, rolcreatedb::int, rolcreaterole::int, rolreplication::int, coalesce((select string_agg(b.rolname,' ') from pg_auth_members m join pg_roles b on b.oid=m.roleid where m.member=r.oid),''), coalesce(rolvaliduntil::text,'') from pg_roles r where rolname !~ '^pg_' order by 1;
select 'G', r.rolname, 'connects: ' || coalesce(string_agg(replace(d.datname,'|','!'), ' ' order by d.datname),'') from pg_roles r cross join pg_database d where r.rolname !~ '^pg_' and not d.datistemplate and has_database_privilege(r.rolname, d.datname, 'CONNECT') group by r.rolname order by 1;"
# Tables and objects of the connected database (its schemas come from
# db_pg_schemas, one query per database). A schema filter goes into the
# queries, so the row cap (LIST_CAP a list) then applies inside that schema.
# Functions an extension owns are left out (postgis alone has hundreds).
# The routine kind is read through to_jsonb(p): pg_proc.prokind came with
# Postgres 11, proisagg left with it, and naming a missing column is an error.
db_sql_pg_obj() { # schema ("" = all) -> SQLT
	local f="" ns="n.nspname not in ('pg_catalog','information_schema') and n.nspname !~ '^pg_toast' and n.nspname !~ '^pg_temp'"
	[[ -n $1 ]] && db_ql postgres "$1" && f=" and n.nspname=$QL"
	SQLT="select 'T', n.nspname, c.relname, greatest(c.reltuples,0)::bigint, pg_table_size(c.oid), pg_indexes_size(c.oid), coalesce(to_char(greatest(s.last_vacuum,s.last_autovacuum),'YYYY-MM-DD HH24:MI'),'never')||' / '||coalesce(to_char(greatest(s.last_analyze,s.last_autoanalyze),'YYYY-MM-DD HH24:MI'),'never'), case c.relkind when 'f' then 'r' else c.relkind end, coalesce(s.n_dead_tup,0) from pg_class c join pg_namespace n on n.oid=c.relnamespace left join pg_stat_user_tables s on s.relid=c.oid where c.relkind in ('r','p','m','v','f') and $ns$f order by pg_total_relation_size(c.oid) desc, 3 limit $LIST_CAP;
select 'O', 'i', n.nspname, c.relname, t.relname, pg_relation_size(c.oid), replace(coalesce(substring(pg_get_indexdef(i.indexrelid) from ' USING (.*)\$'),''),'|','!'), coalesce(s.idx_scan,0), (case when i.indisprimary then 'p' else '' end)||(case when i.indisunique then 'u' else '' end)||(case when not i.indisvalid then 'x' else '' end)||(case when i.indisexclusion or i.indisreplident then 'k' else '' end), c.oid from pg_index i join pg_class c on c.oid=i.indexrelid join pg_class t on t.oid=i.indrelid join pg_namespace n on n.oid=c.relnamespace left join pg_stat_user_indexes s on s.indexrelid=c.oid where $ns$f order by pg_relation_size(c.oid) desc, 4 limit $LIST_CAP;
select 'O', case coalesce(to_jsonb(p)->>'prokind', case when (to_jsonb(p)->>'proisagg')::boolean then 'a' else 'f' end) when 'p' then 'p' when 'a' then 'a' else 'f' end, n.nspname, p.proname, '', 0, replace(pg_get_function_identity_arguments(p.oid),'|','!'), replace(coalesce(pg_get_function_result(p.oid),''),'|','!'), l.lanname, p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_language l on l.oid=p.prolang where $ns$f and not exists (select 1 from pg_depend d where d.classid='pg_proc'::regclass and d.objid=p.oid and d.deptype='e') order by 3, 4 limit $LIST_CAP;
select 'O', 't', n.nspname, t.tgname, c.relname, 0, (case when t.tgtype & 2 <> 0 then 'before' when t.tgtype & 64 <> 0 then 'instead of' else 'after' end)||' '||concat_ws('/', case when t.tgtype & 4 <> 0 then 'insert' end, case when t.tgtype & 16 <> 0 then 'update' end, case when t.tgtype & 8 <> 0 then 'delete' end, case when t.tgtype & 32 <> 0 then 'truncate' end)||' -> '||p.proname, '', case t.tgenabled when 'D' then 'x' else '' end, t.oid from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace join pg_proc p on p.oid=t.tgfoid where not t.tgisinternal and $ns$f order by 3, 5, 4 limit $LIST_CAP;
select 'O', 's', n.nspname, q.sequencename, '', 0, 'last '||coalesce(q.last_value::text,'-')||', step '||q.increment_by, q.data_type::text, case when q.cycle then 'c' else '' end, 0 from pg_sequences q join pg_namespace n on n.nspname=q.schemaname where $ns$f order by 3, 4 limit $LIST_CAP;"
}
SQL_MY_PROBE="SELECT 'P', VERSION(), @@max_connections, @@read_only, IFNULL(DATABASE(),''), CURRENT_USER();
SHOW GLOBAL STATUS WHERE Variable_name IN ('Uptime','Threads_connected');
SELECT 'S', IFNULL(SUM(DATA_LENGTH+INDEX_LENGTH),0) FROM information_schema.TABLES;
SELECT 'R';
SHOW REPLICA STATUS;"
SQL_MY_DET="SET SESSION group_concat_max_len = 4096;
SELECT 'D', s.SCHEMA_NAME, IFNULL(SUM(t.DATA_LENGTH+t.INDEX_LENGTH),0), '', CONCAT(s.DEFAULT_CHARACTER_SET_NAME,' ',s.DEFAULT_COLLATION_NAME), COUNT(t.TABLE_NAME), IF(s.SCHEMA_NAME IN ('mysql','sys','information_schema','performance_schema'),'s','') FROM information_schema.SCHEMATA s LEFT JOIN information_schema.TABLES t ON t.TABLE_SCHEMA=s.SCHEMA_NAME GROUP BY s.SCHEMA_NAME, s.DEFAULT_CHARACTER_SET_NAME, s.DEFAULT_COLLATION_NAME ORDER BY 3 DESC;
SELECT 'X', ID, IFNULL(USER,''), IFNULL(DB,''), IFNULL(HOST,''), IFNULL(COMMAND,''), IFNULL(TIME,0), IFNULL(STATE,''), '', IFNULL(REPLACE(REPLACE(REPLACE(INFO,CHAR(10),' '),CHAR(13),' '),'|','!'),'') FROM information_schema.PROCESSLIST WHERE ID<>CONNECTION_ID() ORDER BY TIME DESC;
SELECT 'U', CONCAT(User,'@',Host), IF(Super_priv='Y',1,0), 1, IF(Create_priv='Y',1,0), IF(Grant_priv='Y',1,0), IF(Repl_slave_priv='Y',1,0), '', '' FROM mysql.user ORDER BY 2;
SELECT 'G', REPLACE(REPLACE(g.GRANTEE, CHAR(39), ''), CHAR(96), ''), REPLACE(GROUP_CONCAT(g.txt ORDER BY g.txt SEPARATOR ' · '), '|', '!') FROM (SELECT GRANTEE, CONCAT('global: ', GROUP_CONCAT(PRIVILEGE_TYPE ORDER BY PRIVILEGE_TYPE)) AS txt FROM information_schema.USER_PRIVILEGES WHERE PRIVILEGE_TYPE<>'USAGE' GROUP BY GRANTEE UNION ALL SELECT GRANTEE, CONCAT(TABLE_SCHEMA, '.*: ', GROUP_CONCAT(PRIVILEGE_TYPE ORDER BY PRIVILEGE_TYPE)) AS txt FROM information_schema.SCHEMA_PRIVILEGES GROUP BY GRANTEE, TABLE_SCHEMA UNION ALL SELECT GRANTEE, CONCAT('+', COUNT(*), ' table-level (v)') AS txt FROM information_schema.TABLE_PRIVILEGES GROUP BY GRANTEE) g GROUP BY g.GRANTEE;"

# MariaDB sequences are information_schema.TABLES rows of type SEQUENCE (no
# such rows on MySQL, so the one query serves both). Index sizes come last,
# from InnoDB's statistics (I rows, same order as the index rows); an account
# without SELECT on mysql.* only loses the sizes (db_emit drops that error).
db_sql_my_tbl() { # db -> SQLT: its T rows, then O rows (indexes, routines, triggers, events, sequences), I rows
	db_ql mysql "$1"
	SQLT="SELECT 'T', TABLE_SCHEMA, TABLE_NAME, IFNULL(TABLE_ROWS,0), IFNULL(DATA_LENGTH,0), IFNULL(INDEX_LENGTH,0), CONCAT(IFNULL(ENGINE,'view'),' · ',IFNULL(TABLE_COLLATION,'')), IF(TABLE_TYPE='VIEW','v','r'), IFNULL(DATA_FREE,0) FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL AND TABLE_TYPE<>'SEQUENCE' ORDER BY IFNULL(DATA_LENGTH,0)+IFNULL(INDEX_LENGTH,0) DESC LIMIT $LIST_CAP;
SELECT 'O', 'i', TABLE_SCHEMA, INDEX_NAME, TABLE_NAME, 0, CONCAT(INDEX_TYPE,' (',GROUP_CONCAT(IFNULL(COLUMN_NAME,'expression') ORDER BY SEQ_IN_INDEX SEPARATOR ', '),')'), IFNULL(MAX(CARDINALITY),0), IF(INDEX_NAME='PRIMARY','p',IF(MIN(NON_UNIQUE)=0,'u','')), '' FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=$QL GROUP BY TABLE_SCHEMA, TABLE_NAME, INDEX_NAME, INDEX_TYPE ORDER BY TABLE_NAME, INDEX_NAME LIMIT $((LIST_CAP * 2));
SELECT 'O', IF(r.ROUTINE_TYPE='PROCEDURE','p','f'), r.ROUTINE_SCHEMA, r.ROUTINE_NAME, '', 0, IFNULL((SELECT GROUP_CONCAT(CONCAT(IFNULL(CONCAT(p.PARAMETER_MODE,' '),''),IFNULL(p.PARAMETER_NAME,''),' ',p.DTD_IDENTIFIER) ORDER BY p.ORDINAL_POSITION SEPARATOR ', ') FROM information_schema.PARAMETERS p WHERE p.SPECIFIC_SCHEMA=r.ROUTINE_SCHEMA AND p.SPECIFIC_NAME=r.SPECIFIC_NAME AND p.ROUTINE_TYPE=r.ROUTINE_TYPE AND p.ORDINAL_POSITION>0),''), IFNULL(r.DTD_IDENTIFIER,''), r.ROUTINE_BODY, '' FROM information_schema.ROUTINES r WHERE r.ROUTINE_SCHEMA=$QL ORDER BY 4 LIMIT $LIST_CAP;
SELECT 'O', 't', TRIGGER_SCHEMA, TRIGGER_NAME, EVENT_OBJECT_TABLE, 0, LOWER(CONCAT(ACTION_TIMING,' ',EVENT_MANIPULATION)), '', '', '' FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=$QL ORDER BY 5, 4 LIMIT $LIST_CAP;
SELECT 'O', 'e', EVENT_SCHEMA, EVENT_NAME, '', 0, IFNULL(CONCAT('every ',INTERVAL_VALUE,' ',LOWER(INTERVAL_FIELD)),CONCAT('at ',IFNULL(EXECUTE_AT,'?'))), LOWER(STATUS), IF(STATUS='ENABLED','','x'), '' FROM information_schema.EVENTS WHERE EVENT_SCHEMA=$QL ORDER BY 4 LIMIT $LIST_CAP;
SELECT 'O', 's', TABLE_SCHEMA, TABLE_NAME, '', 0, '', '', '', '' FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL AND TABLE_TYPE='SEQUENCE' ORDER BY 4 LIMIT $LIST_CAP;
SELECT 'I', database_name, table_name, index_name, stat_value*@@innodb_page_size FROM mysql.innodb_index_stats WHERE database_name=$QL AND stat_name='size' ORDER BY table_name, index_name LIMIT $((LIST_CAP * 2));"
}

# --- Probing one server (scan job) ------------------------------------------------
db_probe() { # idx -> one "P|name|st|ver|up|conn|max|size|role|err|curdb|curuser" line
	local i=$1 e=${C_ENG[$1]} out err rc st=ok ver="" up="" conn="" mx="" size="" role="" msg="" cdb="" cu="" line k v f tmp
	if sr_is "$e"; then
		sr_probe "$i"
		return
	fi
	case $e in
	mongodb)
		mg_probe "$i"
		return
		;;
	mssql)
		ms_probe "$i"
		return
		;;
	pgbouncer | proxysql)
		pl_probe "$i"
		return
		;;
	esac
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || tmp=/dev/null
	case $e in
	postgres | mysql | mariadb)
		local q=$SQL_PG_PROBE
		[[ $e == postgres ]] || q=$SQL_MY_PROBE
		db_qz "$i" "${C_DB[$i]}" "$q"
		rc=$?
		out=$QZ
		printf '%s' "$QZE" >"$tmp"
		;;
	redis) out=$(printf 'INFO\n' | db_q "$i" 0 2>"$tmp") ;;
	sqlite)
		if [[ ! -e ${C_HOST[$i]} ]]; then
			printf 'P|%s|down||||||||file not found\n' "${C_NAME[$i]}"
			rm -f "$tmp"
			return
		fi
		out=$(printf "select 'P', sqlite_version(), (select count(*) from sqlite_master where type='table');\n" | db_q "$i" "" 2>"$tmp")
		;;
	esac
	[[ $e == postgres || $e == mysql || $e == mariadb ]] || rc=$?
	[[ $tmp != /dev/null ]] && {
		err=$(<"$tmp")
		rm -f "$tmp"
	}
	err=${err//$'\r'/}
	case $e in
	postgres)
		IFS='|' read -r k ver up conn mx size role cdb cu <<<"${out%%$'\n'*}"
		[[ $k == P ]] || st=down
		;;
	mysql | mariadb)
		local rep=0 seen=0
		while IFS= read -r line; do
			case $line in
			P\|*)
				IFS='|' read -r k ver mx role cdb cu <<<"$line"
				seen=1
				if [[ $role == 1 ]]; then role="read-only"; else role=primary; fi
				[[ $ver == *MariaDB* ]] && C_ENG[i]=mariadb
				;;
			Uptime\|*) up=${line#*|} ;;
			Threads_connected\|*) conn=${line#*|} ;;
			S\|*) size=${line#*|} ;;
			R) rep=1 ;;
			Z) rep=0 ;; # the marker of db_qz
			*) ((rep)) && [[ -n $line ]] && role=replica ;;
			esac
		done <<<"$out"
		((seen)) || st=down
		ver=${ver%%-*}
		;;
	redis)
		while IFS=: read -r k v; do
			v=${v%$'\r'}
			case $k in
			redis_version | valkey_version) [[ -z $ver ]] && ver=$v ;;
			uptime_in_seconds) up=$v ;;
			connected_clients) conn=$v ;;
			maxclients) mx=$v ;;
			used_memory) size=$v ;;
			role) role=$v ;;
			redis_mode) f=$v ;;
			esac
		done <<<"$out"
		[[ -z $f || $f == standalone ]] || role+="${role:+ · }$f"
		[[ -n $ver ]] || st=down
		cdb=0
		;;
	sqlite)
		IFS='|' read -r k ver f <<<"${out%%$'\n'*}"
		[[ $k == P ]] || st=down
		size=$(wc -c <"${C_HOST[$i]}" 2>/dev/null)
		size=${size//[!0-9]/}
		role="$f tables"
		cdb=main
		;;
	esac
	if [[ $st != ok ]]; then
		db_errclass "$err"
		st=$EC
		((rc == 124)) || [[ $err == *"timed out"* ]] && st=down
		msg=${err%%$'\n'*}
		[[ -z $msg ]] && msg="no answer (exit $rc)"
	fi
	msg=${msg//|/!}
	printf 'P|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${C_NAME[$i]}" "$st" "${ver//|/!}" "$up" "$conn" "$mx" "$size" "$role" "$msg" "$cdb" "$cu"
}

db_pg_schemas() { # idx db -> its N rows; silent when the database cannot be read
	local line
	db_qz "$1" "$2" "select 'N', current_database(), n.nspname, pg_get_userbyid(n.nspowner), (select count(*) from pg_class c where c.relnamespace=n.oid and c.relkind in ('r','p','m','v','f')), (select coalesce(sum(pg_total_relation_size(c.oid)),0) from pg_class c where c.relnamespace=n.oid and c.relkind in ('r','p','m')) from pg_namespace n where n.nspname not in ('pg_catalog','information_schema') and n.nspname !~ '^pg_toast' and n.nspname !~ '^pg_temp' order by 2;"
	printf '%s\n' "$QZ" | while IFS= read -r line; do [[ $line == N\|* ]] && printf '%s\n' "$line"; done
}

db_pg_grants() { # idx db -> G rows: grants in db per schema (table privs + nspacl USAGE; silent on failure)
	local line
	db_qz "$1" "$2" "select 'G', t.grantee, 'in ' || current_database() || ': ' || string_agg(replace(t.part,'|','!'), ' · ' order by t.sch) from (select grantee, table_schema as sch, table_schema || ' ' || string_agg(distinct privilege_type, ',' order by privilege_type) || ' (' || count(distinct table_name) || ' tbl)' as part from information_schema.role_table_grants where table_schema not in ('pg_catalog','information_schema') group by grantee, table_schema union all select (x.grantee)::regrole::text, n.nspname, n.nspname || ' ' || x.privilege_type from pg_namespace n, aclexplode(n.nspacl) x where n.nspname not in ('pg_catalog','information_schema') and n.nspname !~ '^pg_toast|^pg_temp') t group by t.grantee order by 1;"
	printf '%s\n' "$QZ" | while IFS= read -r line; do [[ $line == G\|* ]] && printf '%s\n' "$line"; done
}

# --- Details of the current server --------------------------------------------------
db_details() { # idx db mode(full|sess) -> D/T/X/U lines (E|msg on failure)
	local i=$1 db=$2 mode=$3 e=${C_ENG[$1]} out line k
	case $e in
	postgres)
		if [[ $mode == sess ]]; then
			db_qz "$i" "${C_DB[$i]}" "$SQL_PG_DET"
			printf '%s\n' "$QZ" | while IFS= read -r line; do [[ $line == X\|* ]] && printf '%s\n' "$line"; done
			return
		fi
		db_qz "$i" "${C_DB[$i]}" "$SQL_PG_DET"
		db_emit "$QZ"$'\n'"$QZE" $?
		[[ -n $db ]] || return 0
		# Schemas of every database: one query per connectable database
		# (flags n = no connections), in parallel like the probes, in D
		# order. A database that cannot be read contributes nothing.
		local dn dsz down denc dtbl dflag found=0 tmpd="" n=0
		local -a dl=()
		while IFS='|' read -r k dn dsz down denc dtbl dflag; do
			[[ $k == D ]] || continue
			[[ $dflag == *n* ]] && continue
			dl+=("$dn")
			[[ $dn == "$db" ]] && found=1
		done <<<"$QZ"
		((found)) || dl+=("$db")
		tmpd=$(mktemp -d "${TMPDIR:-/tmp}/dbsch.XXXXXX" 2>/dev/null) || tmpd=""
		if [[ -n $tmpd ]]; then
			for ((n = 0; n < ${#dl[@]}; n++)); do
				(db_pg_schemas "$i" "${dl[$n]}" >"$tmpd/$n" 2>/dev/null </dev/null) &
			done
			wait
			for ((n = 0; n < ${#dl[@]}; n++)); do [[ -r $tmpd/$n ]] && cat "$tmpd/$n"; done
			rm -rf "$tmpd"
		else
			for ((n = 0; n < ${#dl[@]}; n++)); do db_pg_schemas "$i" "${dl[$n]}" </dev/null; done
		fi
		db_sql_pg_obj "$CURSCH"
		printf 'M|sch|%s\n' "${CURSCH//|/!}"
		db_qz "$i" "$db" "$SQLT"
		db_emit "$QZ"$'\n'"$QZE" $?
		db_pg_grants "$i" "$db" </dev/null
		;;
	mysql | mariadb)
		if [[ $mode == sess ]]; then
			db_qz "$i" "" "$SQL_MY_DET"
			printf '%s\n' "$QZ" | while IFS= read -r line; do [[ $line == X\|* ]] && printf '%s\n' "$line"; done
			return
		fi
		local sql=$SQL_MY_DET
		if [[ -n $db ]]; then
			db_sql_my_tbl "$db"
			sql+=$'\n'$SQLT
		fi
		db_qz "$i" "" "$sql"
		db_emit "$QZ"$'\n'"$QZE" $?
		;;
	redis) db_redis_details "$i" "${db#db}" "$mode" ;;
	elastic | opensearch | typesense | meili) sr_details "$i" "$db" "$mode" ;;
	mongodb) mg_details "$i" "$db" "$mode" ;;
	mssql) ms_details "$i" "$db" "$mode" ;;
	pgbouncer | proxysql) pl_details "$i" ;;
	sqlite)
		[[ $mode == sess ]] && return 0
		db_sqlite_details "$i"
		;;
	esac
}

db_emit() { # client output -> the tagged rows; the first error line as E|
	local line err="" first="" rows=0
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		[DTXUNOGI]\|*)
			printf '%s\n' "$line"
			rows=$((rows + 1))
			;;
		*innodb_index_stats*) ;; # index sizes are optional (needs SELECT on mysql.*)
		*ERROR* | *error* | *denied* | *refused*) [[ -z $err ]] && err=${line//|/!} ;;
		*) [[ -z $first && -n $line ]] && first=${line//|/!} ;;
		esac
	done <<<"$1"
	# A failed client with no rows and no ERROR line: what it said is the reason.
	((rows == 0 && ${2:-0} != 0)) && [[ -z $err ]] && err=${first:-no answer from the server (exit ${2:-?})}
	[[ -n $err ]] && printf 'E|%s\n' "$err"
	return 0
}

db_redis_details() { # idx db mode
	local i=$1 n=${2:-0} mode=$3 out line k v id addr name age idle cmd usr db f
	if [[ $mode != sess ]]; then
		# Keyspaces: db0…dbN from INFO keyspace (db0 always listed).
		out=$(printf 'INFO keyspace\nCONFIG GET databases\n' | db_q "$i" 0 2>/dev/null)
		local seen0=0 ndb=16 prev=""
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in
			db[0-9]*:keys=*)
				k=${line%%:*}
				v=${line#*:}
				[[ $k == db0 ]] && seen0=1
				local keys=${v#keys=}
				keys=${keys%%,*}
				local exp=${v#*expires=}
				exp=${exp%%,*}
				printf 'D|%s|-1||keys %s · expires %s|%s|\n' "$k" "$keys" "$exp" "$keys"
				;;
			*) [[ $prev == databases && $line =~ ^[0-9]+$ ]] && ndb=$line ;;
			esac
			prev=$line
		done <<<"$out"
		((seen0)) || printf 'D|db0|-1||empty|0|\n'
		printf 'M|dbs|%s\n' "$ndb"
		# Keys of the current keyspace: the first LIST_CAP names, then type/ttl/memory.
		local -a keys=()
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line ]] && keys+=("$line")
			((${#keys[@]} >= LIST_CAP)) && break
		done < <(db_q "$i" "$n" --scan </dev/null 2>/dev/null)
		if ((${#keys[@]})); then
			local cmds="" kk
			for kk in "${keys[@]}"; do
				db_qr "$kk"
				cmds+="TYPE $QR"$'\n'"TTL $QR"$'\n'"MEMORY USAGE $QR"$'\n'
			done
			local -a res=()
			while IFS= read -r line; do res+=("${line%$'\r'}"); done < <(printf '%s' "$cmds" | db_q "$i" "$n" 2>/dev/null)
			local j=0 t ttl mem
			for kk in "${keys[@]}"; do
				t=${res[j]:-?} ttl=${res[j + 1]:--1} mem=${res[j + 2]:-0}
				j=$((j + 3))
				[[ $mem =~ ^[0-9]+$ ]] || mem=0
				printf 'T|db%s|%s|0|%s|0|%s|%s|%s\n' "$n" "${kk//|/!}" "$mem" "ttl $ttl" "$t" "$ttl"
			done
		fi
		# ACL users (Redis 6+).
		out=$(printf 'ACL LIST\n' | db_q "$i" 0 2>/dev/null)
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in user\ *)
				name=${line#user }
				name=${name%% *}
				local on=0 su=0
				[[ " $line " == *" on "* ]] && on=1
				[[ $line == *"+@all"* ]] && su=1
				# Tokens of the ACL line, sans secrets: the password hash
				# (#...) and any plaintext (>...) never reach U_VALID or G.
				local -a toks=()
				IFS=' ' read -ra toks <<<"${line#user "$name" }"
				local valid="" t
				for t in "${toks[@]}"; do
					case $t in '#'*) ;; '>'*) ;; *) valid+="${valid:+ }$t" ;; esac
				done
				printf 'U|%s|%s|%s|0|0|0||%s\n' "$name" "$su" "$on" "$valid"
				local gkeys="" cmds="" chans="" gt=""
				for t in "${toks[@]}"; do
					case $t in
					'#'*) ;;
					'~'*) gkeys+="${gkeys:+ }$t" ;;
					'&'*) chans+="${chans:+ }$t" ;;
					'+'* | '-'*) cmds+="${cmds:+ }$t" ;;
					esac
				done
				[[ -n $gkeys ]] && gt="keys: $gkeys"
				[[ -n $cmds ]] && gt+="${gt:+ · }commands: $cmds"
				[[ -n $chans ]] && gt+="${gt:+ · }channels: $chans"
				[[ -n $gt ]] && printf 'G|%s|%s\n' "$name" "${gt//|/!}"
				;;
			esac
		done <<<"$out"
	fi
	out=$(printf 'CLIENT LIST\n' | db_q "$i" 0 2>/dev/null)
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ $line == id=* ]] || continue
		id="" addr="" name="" age=0 idle=0 cmd="" usr="" db=""
		for f in $line; do
			case $f in
			id=*) id=${f#id=} ;;
			addr=*) addr=${f#addr=} ;;
			name=*) name=${f#name=} ;;
			age=*) age=${f#age=} ;;
			idle=*) idle=${f#idle=} ;;
			cmd=*) cmd=${f#cmd=} ;;
			user=*) usr=${f#user=} ;;
			db=*) db=${f#db=} ;;
			esac
		done
		[[ $cmd == client* ]] && continue # this very client
		local stt=idle
		((idle < 2)) && stt=active
		printf 'X|%s|%s|db%s|%s|%s|%s||%s|%s\n' "$id" "${usr:-default}" "$db" "$addr" "$stt" "$idle" "${name//|/!}" "${cmd//|/!} (connected $age s)"
	done <<<"$out"
}

db_sqlite_details() { # idx
	local i=$1 out line k n t x sz=""
	sz=$(wc -c <"${C_HOST[$i]}" 2>/dev/null)
	sz=${sz//[!0-9]/}
	out=$(printf "select 'D', name, file from pragma_database_list;\nselect 'N', type, name from sqlite_master where type in ('table','view') and name not like 'sqlite_%%' order by name;\nselect 'O', type, name, tbl_name from sqlite_master where type in ('index','trigger') and name not like 'sqlite_%%' order by tbl_name, name;\n" | db_q "$i" "" 2>&1)
	local -a tn=() tt=() ok=() on=() ot=()
	while IFS='|' read -r k n t x; do
		case $k in
		O)
			# Indexes and triggers (the automatic sqlite_autoindex_* are skipped);
			# printed below, once dbstat has given the sizes.
			if [[ $n == index ]]; then ok+=(i); else ok+=(t); fi
			on+=("$t") ot+=("$x")
			;;
		D) printf 'D|%s|%s||%s|||\n' "$n" "$([[ $n == main ]] && printf '%s' "${sz:--1}" || printf -- -1)" "${t:-in memory}" ;;
		N)
			tt+=("$n")
			tn+=("$t")
			;;
		esac
	done <<<"$out"
	((${#tn[@]})) || return 0
	# Row counts (exact; the first LIST_CAP tables) and sizes from dbstat when built in.
	local sql="" j q
	for ((j = 0; j < ${#tn[@]} && j < LIST_CAP; j++)); do
		db_qi sqlite "${tn[$j]}"
		db_ql sqlite "${tn[$j]}"
		sql+="select 'C', $QL, count(*) from $QI;"$'\n'
	done
	local -a cn=() cc=()
	while IFS='|' read -r k n q; do
		[[ $k == C ]] && cn+=("$n") && cc+=("$q")
	done < <(printf '%s' "$sql" | db_q "$i" "" 2>/dev/null)
	local -a sn=() ss=()
	while IFS='|' read -r k n q; do
		[[ $k == S ]] && sn+=("$n") && ss+=("$q")
	done < <(printf "select 'S', name, sum(pgsize) from dbstat group by name;\n" | db_q "$i" "" 2>/dev/null)
	for ((j = 0; j < ${#tn[@]}; j++)); do
		local rows=0 size=0 m
		for ((m = 0; m < ${#cn[@]}; m++)); do [[ ${cn[$m]} == "${tn[$j]}" ]] && rows=${cc[$m]}; done
		for ((m = 0; m < ${#sn[@]}; m++)); do [[ ${sn[$m]} == "${tn[$j]}" ]] && size=${ss[$m]}; done
		local kind=r
		[[ ${tt[$j]} == view ]] && kind=v
		printf 'T|main|%s|%s|%s|0|%s|%s|0\n' "${tn[$j]//|/!}" "$rows" "$size" "${tt[$j]}" "$kind"
	done
	for ((j = 0; j < ${#on[@]}; j++)); do
		local size=0 m
		for ((m = 0; m < ${#sn[@]}; m++)); do [[ ${ok[$j]} == i && ${sn[$m]} == "${on[$j]}" ]] && size=${ss[$m]}; done
		printf 'O|%s|main|%s|%s|%s|||||\n' "${ok[$j]}" "${on[$j]//|/!}" "${ot[$j]//|/!}" "${size:-0}"
	done
}

# --- The scan job -----------------------------------------------------------------
# Output (`|`-separated; a `|` inside a value is replaced, values never carry one):
#   C|name|engine|host|port|user|db|options|src     a connection (saved/docker/local)
#   P|name|st|ver|up|conn|max|size|role|err|curdb|curuser   its probe
#   K|curname|curdb                                 whose details follow
#   D|name|size|owner|enc|tables|flags              databases / keyspaces
#   T|schema|name|rows|data|index|extra|kind|dead   tables / keys
#   X|id|user|db|client|state|secs|wait|app|query|tx-secs|start   sessions
#   U|name|super|login|createdb|createrole|repl|memberof|valid   users / roles
#   G|user|text                     grants/access summary for that user (detail pane)
#   N|db|name|owner|tables|size                     schemas of every database (postgres)
#   O|kind|schema|name|table|size|info|info2|flags|id   objects of the database:
#       i index     info = method (columns)   info2 = scans (pg) / cardinality
#                   flags p primary, u unique, x invalid, k other constraint or
#                   replica identity   id = oid (pg)
#       f p a       function / procedure / aggregate: info = arguments,
#                   info2 = returns, flags = language, id = oid (pg)
#       t trigger   info = when it fires, flags x = disabled
#       s sequence  info = last value and step, info2 = type
#       e event     info = schedule, info2 = status, flags x = disabled (mysql)
#   I|schema|table|index|bytes   an index size that arrives after its O row
#   M|dbs|n (redis keyspaces)   M|sch|name (the lists' schema filter)   M|sess
#   M|view|kind|server|database, then M|znote|…, M|zmsg|… and Z|… rows   a view (insight.sh)
#   E|message
scan_job() { # mode: full | det | sess
	local mode=${1:-full} line names="" i
	if [[ $mode == full ]]; then
		local saved
		saved=$(db_read_conf)
		C_NAME=() C_ENG=() C_HOST=() C_PORT=() C_USER=() C_DB=() C_OPT=() C_SRC=()
		local tag n e h p u d o s
		while IFS='|' read -r tag n e h p u d o s; do
			[[ $tag == C ]] || continue
			names+="$n "
		done <<<"$saved"
		local all
		all=$saved$'\n'$(db_discover "$names")
		while IFS='|' read -r tag n e h p u d o s; do
			[[ $tag == C ]] || continue
			C_NAME+=("$n") C_ENG+=("$e") C_HOST+=("$h") C_PORT+=("$p") C_USER+=("$u") C_DB+=("$d") C_OPT+=("$o") C_SRC+=("$s")
			printf 'C|%s|%s|%s|%s|%s|%s|%s|%s\n' "$n" "$e" "$h" "$p" "$u" "$d" "$o" "$s"
		done <<<"$all"
		# Probe every server in parallel (each under DB_TMO).
		local tmpd
		tmpd=$(mktemp -d "${TMPDIR:-/tmp}/dbscan.XXXXXX" 2>/dev/null) || tmpd=""
		if [[ -n $tmpd ]]; then
			prog_total "${#C_NAME[@]}"
			for ((i = 0; i < ${#C_NAME[@]}; i++)); do
				(
					db_probe "$i" >"$tmpd/$i" 2>/dev/null </dev/null
					prog_step
				) &
			done
			wait
			for ((i = 0; i < ${#C_NAME[@]}; i++)); do
				[[ -r $tmpd/$i ]] && cat "$tmpd/$i"
			done
			rm -rf "$tmpd"
		else
			prog_total "${#C_NAME[@]}"
			for ((i = 0; i < ${#C_NAME[@]}; i++)); do
				db_probe "$i" </dev/null
				prog_step
			done
		fi
	fi
	[[ -n $CURN ]] || return 0
	db_idx "$CURN" || return 0
	printf 'K|%s|%s\n' "$CURN" "$CURDB"
	[[ $mode == sess ]] && printf 'M|sess\n'
	if [[ $mode == det ]] && ad_sample_due "$CURN" "$CURDB"; then
		local out
		out=$(db_details "$CI" "$CURDB" "$mode" </dev/null)
		printf '%s\n' "$out"
		ad_sample_job "$CURN" "$CURDB" <<<"$out"
	elif [[ $mode != sess || -z $SCAN_ZV ]]; then db_details "$CI" "$CURDB" "$mode" </dev/null; fi
	if [[ -n $SCAN_ZV ]]; then
		printf 'M|view|%s|%s|%s\n' "$SCAN_ZV" "$CURN" "$CURDB"
		zv_job "$CI" "$CURDB" "$SCAN_ZV" </dev/null
	fi
	return 0
}

scan_apply() { # [mode] ; stdin: scan_job output
	local mode=${1:-full} tag a b c d e f g h i j k got=0
	if [[ $mode == full ]]; then
		C_NAME=() C_ENG=() C_HOST=() C_PORT=() C_USER=() C_DB=() C_OPT=() C_SRC=()
		C_ST=() C_VER=() C_UP=() C_CONN=() C_MAX=() C_SIZE=() C_ROLE=() C_ERR=() C_CDB=() C_CUSR=() C_SR=()
	fi
	zv_keep
	if [[ $mode == sess ]]; then
		[[ -n $SCAN_ZV ]] || X_ID=() X_USER=() X_DB=() X_CLI=() X_STATE=() X_SECS=() X_WAIT=() X_APP=() X_QUERY=() X_XACT=() X_BORN=()
		sr_reset_tasks
	else
		D_NAME=() D_SIZE=() D_OWNER=() D_ENC=() D_TBL=() D_FLAG=()
		T_SCH=() T_NAME=() T_ROWS=() T_DATA=() T_IDX=() T_EXTRA=() T_KIND=() T_DEAD=() T_EXACT=()
		X_ID=() X_USER=() X_DB=() X_CLI=() X_STATE=() X_SECS=() X_WAIT=() X_APP=() X_QUERY=() X_XACT=() X_BORN=()
		U_NAME=() U_SUPER=() U_LOGIN=() U_CDB=() U_CROLE=() U_REPL=() U_MEMBER=() U_VALID=()
		U_GRANT=()
		N_DB=() N_NAME=() N_OWNER=() N_TBL=() N_SIZE=()
		O_KIND=() O_SCH=() O_NAME=() O_TBL=() O_SIZE=() O_INFO=() O_INFO2=() O_FLAG=() O_ID=()
		sr_reset
		LOADED_SCH=""
		LIST_CAPPED=0
		DET_ERR=""
		DET_FOR=""
	fi
	local ni=0 nf=0 nt=0 ns=0 icur=0 itry=0 on=0
	REDIS_DBS=16
	while IFS='|' read -r tag a b c d e f g h i j k; do
		case $tag in
		C)
			C_NAME+=("$a") C_ENG+=("$b") C_HOST+=("$c") C_PORT+=("$d") C_USER+=("$e") C_DB+=("$f") C_OPT+=("$g") C_SRC+=("$h")
			C_ST+=(pending) C_VER+=("") C_UP+=("") C_CONN+=("") C_MAX+=("") C_SIZE+=("") C_ROLE+=("") C_ERR+=("") C_CDB+=("") C_CUSR+=("")
			got=1
			;;
		P)
			if db_idx "$a"; then
				C_ST[CI]=$b C_VER[CI]=$c C_UP[CI]=$d C_CONN[CI]=$e C_MAX[CI]=$f C_SIZE[CI]=$g C_ROLE[CI]=$h C_ERR[CI]=$i C_CDB[CI]=$j C_CUSR[CI]=$k
				[[ $c == *MariaDB* || $c == 1[0-9].*-MariaDB* ]] && C_ENG[CI]=mariadb
			fi
			;;
		H)
			# A search engine's probe: OpenSearch can answer on a port
			# discovered as elastic, so the engine comes from the answer.
			if db_idx "$a"; then
				C_ENG[CI]=$b
				C_SR[CI]="$c|$d|$e|$f|$g|$h|$i"
			fi
			;;
		K)
			[[ $mode == sess ]] || DET_FOR="$a|$b"
			got=1
			;;
		D) D_NAME+=("$a") D_SIZE+=("$b") D_OWNER+=("$c") D_ENC+=("$d") D_TBL+=("$e") D_FLAG+=("$f") ;;
		T) T_SCH+=("$a") T_NAME+=("$b") T_ROWS+=("$c") T_DATA+=("$d") T_IDX+=("$e") T_EXTRA+=("$f") T_KIND+=("$g") T_DEAD+=("${h:-0}") ;;
		X) X_ID+=("$a") X_USER+=("$b") X_DB+=("$c") X_CLI+=("$d") X_STATE+=("$e") X_SECS+=("${f:-0}") X_WAIT+=("$g") X_APP+=("$h") X_QUERY+=("$i") X_XACT+=("$j") X_BORN+=("$k") ;;
		Z) zv_add "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" "$i" "$j" ;;
		U) U_NAME+=("$a") U_SUPER+=("$b") U_LOGIN+=("$c") U_CDB+=("$d") U_CROLE+=("$e") U_REPL+=("$f") U_MEMBER+=("$g") U_VALID+=("$h") U_GRANT+=("") ;;
		G)
			# Grants text for one user (several G rows per user append).
			# MySQL grantees arrive quoted ('app_rw'@'%'): unquote here.
			local gu=${a//\'/} gj
			gu=${gu//\`/}
			for ((gj = 0; gj < ${#U_NAME[@]}; gj++)); do
				if [[ ${U_NAME[$gj]} == "$gu" ]]; then
					[[ -n ${U_GRANT[$gj]} ]] && U_GRANT[$gj]+=' · '
					U_GRANT[$gj]+=$b
					break
				fi
			done
			;;
		N) N_DB+=("$a") N_NAME+=("$b") N_OWNER+=("$c") N_TBL+=("${d:-0}") N_SIZE+=("${e:-0}") ;;
		O)
			O_KIND+=("$a") O_SCH+=("$b") O_NAME+=("$c") O_TBL+=("$d") O_SIZE+=("${e:-0}") O_INFO+=("$f") O_INFO2+=("$g") O_FLAG+=("$h") O_ID+=("$i")
			case $a in i) ni=$((ni + 1)) ;; t) nt=$((nt + 1)) ;; s) ns=$((ns + 1)) ;; *) nf=$((nf + 1)) ;; esac
			;;
		I)
			# Sizes come in the index rows' order, so the match is normally
			# the next row: the cursor makes this linear, not n x n.
			on=${#O_NAME[@]}
			itry=0
			while ((itry < on)); do
				((icur >= on)) && icur=0
				if [[ ${O_KIND[icur]} == i && ${O_NAME[icur]} == "$c" && ${O_TBL[icur]} == "$b" && ${O_SCH[icur]} == "$a" ]]; then
					[[ $d =~ ^[0-9]+$ ]] && O_SIZE[icur]=$d
					icur=$((icur + 1))
					break
				fi
				icur=$((icur + 1))
				itry=$((itry + 1))
			done
			;;
		M)
			[[ $a == dbs ]] && REDIS_DBS=$b
			[[ $a == sch ]] && LOADED_SCH=$b
			# A search server opened with no index current: the scan chose one.
			[[ $a == db && -n $DET_FOR ]] && CURDB=$b DET_FOR="${DET_FOR%%|*}|$b"
			[[ $a == unote ]] && SR_UNOTE=$b
			[[ $a == view ]] && zv_reset && ZFOR="$b|$c|$d"
			[[ $a == znote ]] && Z_NOTE+=$b$'\n'
			[[ $a == zmsg ]] && Z_MSG=$b
			;;
		J | F) sr_apply "$tag" "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" "$i" "$j" "$k" ;;
		Y | W | V) sr_apply_more "$tag" "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" ;;
		E) [[ -z $DET_ERR ]] && DET_ERR=$a ;;
		esac
	done
	if [[ $mode != sess ]]; then
		if [[ $mode == det && -z $DET_ERR && -z $CURSCH ]] && ((${#T_NAME[@]})) && [[ $AD_SEEN != *"|$DET_FOR|"* ]]; then
			AD_SEEN+="${DET_FOR/|//}|"
		fi
		CAP_T=0 CAP_O=0 LIST_CAPPED=0
		if db_idx "${DET_FOR%%|*}" && [[ ${C_ENG[$CI]} != sqlite ]]; then
			[[ ${C_ENG[$CI]} == m[yao][srn]* ]] && ni=$((ni / 2)) # its index cap is twice as high
			((${#T_NAME[@]} >= LIST_CAP)) && CAP_T=1
			((ni >= LIST_CAP || nf >= LIST_CAP || nt >= LIST_CAP || ns >= LIST_CAP)) && CAP_O=1
			LIST_CAPPED=$((CAP_T | CAP_O))
		fi
		# A filter on a schema that is gone (dropped, another database) is dropped.
		# Only the loaded database's schemas count: another database may
		# hold a schema of the same name.
		if [[ -n $CURSCH && -n $DET_FOR ]]; then
			local j ok=0 have=0 cdb=${DET_FOR#*|}
			for ((j = 0; j < ${#N_NAME[@]}; j++)); do
				[[ ${N_DB[$j]} == "$cdb" ]] || continue
				have=1
				[[ ${N_NAME[$j]} == "$CURSCH" ]] && ok=1
			done
			((have && ! ok)) && CURSCH=""
		fi
	fi
	[[ $mode == full ]] && return 0 # an empty list is still a result
	return 0
}
REDIS_DBS=16

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished] [mode: full | det | sess]
	SCAN_DONE_MSG=${1:-}
	SCAN_MODE=${2:-full}
	case $SCAN_MODE in
	sess) BUSY_MSG="" ;;
	det) BUSY_MSG="reading ${CURN}…" ;;
	*) BUSY_MSG="probing database servers…" ;;
	esac
	JOB=scan
	LAST_SCAN=$SECONDS
	# A full scan reads the servers again first; the view follows (sheet_idle).
	SCAN_ZV=""
	[[ $SCAN_MODE != full ]] && zv_cur && SCAN_ZV=$ZV ZTRY="$ZV|$CURN|$CURDB"
	[[ -n $SCAN_ZV && $SCAN_MODE == sess && $ZFOR != "$ZTRY" ]] && zv_word "$ZV" && BUSY_MSG="reading ${ZW}…"
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job "$SCAN_MODE" && return 0
	JOB=""
	scan_apply "$SCAN_MODE" <<EOS
$(scan_job "$SCAN_MODE")
EOS
	LOADED=1
	after_scan
	build_list
}
SCAN_MODE=full

after_scan() { # after a full scan: keep CURN valid, default CURDB
	if [[ -n $CURN ]] && ! db_idx "$CURN"; then
		CURN="" CURDB="" CURSCH=""
	fi
	if [[ -z $CURN ]] && ((${#C_NAME[@]})); then
		local i
		for ((i = 0; i < ${#C_NAME[@]}; i++)); do
			[[ ${C_ST[$i]} == ok ]] && CURN=${C_NAME[$i]} && break
		done
	fi
	if [[ -n $CURN && -z $CURDB ]] && db_idx "$CURN"; then
		CURDB=${C_DB[$CI]:-${C_CDB[$CI]}}
	fi
}

det_stale() { # 0 when the loaded lists belong to another database than CURDB
	# An empty DET_FOR (no det finished yet) never counts as stale here:
	# re-running on it would loop. The full-scan branch keeps its own
	# check, where empty does count (the first scan picks the server).
	[[ -n $DET_FOR && -n $CURN && -n $CURDB && $DET_FOR != "$CURN|$CURDB" ]]
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j m
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		m=$SCAN_MODE
		if ((rc == 0)) && scan_apply "$m" <"$BG_OUT"; then
			if [[ $m == full ]]; then
				after_scan
				# The first full scan picked a server: read its details now.
				if [[ -n $CURN && $DET_FOR != "$CURN|$CURDB" ]] && db_idx "$CURN" && [[ ${C_ST[$CI]} == ok ]]; then
					build_list
					start_scan "$SCAN_DONE_MSG" det
					return 0
				fi
			fi
			# Lists read for a schema filter that no longer applies (the schema
			# went away meanwhile): read them again for the current one.
			if [[ $m == det && -n $LOADED_SCH && $LOADED_SCH != "$CURSCH" ]]; then
				build_list
				start_scan "$SCAN_DONE_MSG" det
				return 0
			fi
			# The selection switched CURDB while this scan ran: the lists
			# just read belong to the previous database, read the new one's.
			# (A sess scan keeps the previous det's DET_FOR, so the same
			# check applies to it.)
			if [[ ($m == det || $m == sess) ]] && det_stale; then
				build_list
				start_scan "$SCAN_DONE_MSG" det
				return 0
			fi
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			# Died or cancelled: the lists still hold the last database read, so
			# go back to it — SQL and drops run against CURN / CURDB.
			if det_stale; then
				CURN=${DET_FOR%%|*} CURDB=${DET_FOR#*|} CURSCH=""
			fi
			[[ -n $LOADED_SCH && $LOADED_SCH != "$CURSCH" ]] && CURSCH=$LOADED_SCH
			build_list
			toast "could not read the servers — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan "" det
		;;
	count)
		local line n=""
		if ((rc == 0)); then
			while IFS= read -r line; do [[ $line == C\|* ]] && n=${line#C|}; done <"$BG_OUT"
		fi
		n=${n%$'\r'}
		if [[ $n =~ ^[0-9]+$ ]]; then
			((CNT_FOR >= 0)) && [[ ${T_NAME[$CNT_FOR]:-} == "$CNT_NAME" ]] && T_ROWS[CNT_FOR]=$n && T_EXACT[CNT_FOR]=1
			build_list
			toast "✔ $CNT_NAME: $n rows (exact)" "$GR"
		else
			toast "✖ no count for $CNT_NAME within ${DB_TMO}s — try it in the shell (e)" "$RE"
		fi
		# CURDB switched while counting: the count was for the old
		# database's table; queue the new database's lists in the background.
		if det_stale; then
			build_list
			start_scan "" det
		fi
		;;
	esac
	return 0
}

sheet_idle() { # SESSIONS refreshes itself every DB_AUTO seconds (lib idle tick)
	((SHEET >= 1 && SHEET <= 4)) || return 1
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB && -n $CURN ]] || return 1
	if zv_cur; then
		zv_idle || return 1
	else
		((SHEET == 4 && DB_AUTO > 0 && SECONDS - LAST_SCAN >= DB_AUTO)) || return 1
	fi
	start_scan "" sess
	return 0
}

cur_ok() { # 0 when a reachable current server is selected (CI set)
	[[ -n $CURN ]] && db_idx "$CURN" && [[ ${C_ST[$CI]} == ok ]]
}

# --- Lists ------------------------------------------------------------------
srv_state() { # idx -> SS / SC: status word and dot code
	case ${C_ST[$1]} in
	ok) SS=up SC=g ;;
	pending) SS="…" SC=d ;;
	auth) SS=auth SC=y ;;
	noclient) SS="no client" SC=y ;;
	denied) SS=denied SC=y ;;
	down) SS=down SC=r ;;
	*) SS=error SC=r ;;
	esac
	[[ ${C_ST[$1]} == ok ]] && sr_is "${C_ENG[$1]}" && sr_state "$1"
	return 0
}

sess_state() { # idx -> SS / SC
	local s=${X_SECS[$1]:-0} st=${X_STATE[$1]}
	db_dur "$s"
	SS=$HD
	case $st in
	idle | Sleep | "") SC=d ;;
	*)
		if ((s >= 600)); then
			SC=r
		elif ((s >= 60)); then
			SC=y
		else
			SC=g
		fi
		[[ -n ${X_WAIT[$1]} && ${X_WAIT[$1]} == Lock* ]] && [[ $SC == g ]] && SC=y
		;;
	esac
	# The limits of --check: a transaction left open, or open for very long.
	if [[ $st == "idle in transaction"* ]]; then
		((s >= 60)) && SC=y
		((IDLETX_W && s >= IDLETX_W)) && SC=r
	fi
	[[ ${X_XACT[$1]:-} =~ ^[0-9]{1,15}$ ]] && ((XACT_W && X_XACT[$1] >= XACT_W)) && SC=r
	return 0
}

is_redis() { cur_ok && [[ ${C_ENG[$CI]} == redis ]]; }
is_mongo() { cur_ok && [[ ${C_ENG[$CI]} == mongodb ]]; }

db_kind_word() { # object kind -> KW (word) KWP (plural) KWS (short) KWU (heading)
	case $1 in
	i) KW=index KWP=indexes KWS=index KWU=INDEXES ;;
	f) KW=function KWP=functions KWS=func KWU=FUNCTIONS ;;
	p) KW=procedure KWP=procedures KWS=proc KWU=PROCEDURES ;;
	a) KW=aggregate KWP=aggregates KWS=agg KWU=AGGREGATES ;;
	t) KW=trigger KWP=triggers KWS=trigger KWU=TRIGGERS ;;
	s) KW=sequence KWP=sequences KWS=seq KWU=SEQUENCES ;;
	e) KW=event KWP=events KWS=event KWU=EVENTS ;;
	*) KW=object KWP="all objects" KWS=obj KWU=OBJECTS ;;
	esac
}

obj_state() { # object index, engine -> OS (state words) OC (dot code)
	local fl=${O_FLAG[$1]}
	OC=g
	case ${O_KIND[$1]} in
	i)
		OS=index
		[[ $fl == *u* ]] && OS="unique index"
		[[ $fl == *p* ]] && OS="primary key"
		if [[ $fl == *x* ]]; then
			OS="invalid index" OC=r
		elif [[ ($2 == postgres || $2 == mongodb || $2 == mssql) && $fl != *[puk]* && ${O_INFO2[$1]} == 0 ]]; then
			# No scan since the statistics were last reset: a candidate to drop.
			OS="$OS · never used" OC=y
		fi
		;;
	f) OS=function ;;
	p) OS=procedure ;;
	a) OS=aggregate ;;
	t)
		OS=trigger
		[[ $fl == *x* ]] && OS="trigger · disabled" OC=d
		;;
	s) OS=sequence ;;
	e)
		OS=event
		[[ $fl == *x* ]] && OS="event · disabled" OC=d
		;;
	*) OS=object ;;
	esac
}

sel_schema() { # DATABASES: 0 when the selection is a schema row -> NI (N_* index)
	((SHEET == 1)) && sel_gi && ((GI >= SCH_BASE)) && NI=$((GI - SCH_BASE))
}

sel_db() { # DATABASES: the selected database -> GI; a schema row is refused
	sel_gi || return 1
	((GI < SCH_BASE)) && return 0
	toast "that row is a schema — pick the database row for this (Enter opens its tables)" "$YE"
	return 1
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	if ((SHEET >= 1 && SHEET <= 5)) && sr_cur; then
		sr_columns
		return 0
	fi
	if zv_cur; then
		zv_columns
		return 0
	fi
	case $SHEET in
	0) COLH=(SERVER STATE ENGINE VERSION:12 SESSIONS:9:r SIZE:7:r UPTIME:8:r HOST:30 USER:14 ROLE:10) ;;
	1) COLH=(DATABASE SIZE TABLES OWNER:18 ENCODING:20) ;;
	2)
		COLH=(TABLE SIZE ROWS DATA:7:r INDEXES:7:r KIND:10 SCHEMA:16)
		is_mongo && COLH=(COLLECTION SIZE DOCUMENTS DATA:7:r INDEXES:7:r KIND:10 DATABASE:16)
		;;
	3) COLH=(OBJECT INFO "BELONGS TO" DETAIL:44) ;;
	4) COLH=(SESSION TIME STATE DATABASE:16 CLIENT:22 WAITING:18 APP:18 QUERY:70) ;;
	5) COLH=(USER ACCESS RIGHTS "MEMBER OF:36" "VALID UNTIL:20") ;;
	6) COLH=(QUERY TIME WHERE SERVER:18 DATABASE:16 "LAST RUN:16" RESULT:24) ;;
	esac
}

sort_child() { # a schema stays under its database, a waiting session under its blocker (list_sort)
	((SHEET == 1 && $1 >= SCH_BASE)) && return 0
	((SHEET == 4)) && zv_cur && ((${Z_DEP[$1]:-0} > 0))
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b="" c=""
	if ((SHEET >= 1 && SHEET <= 5)) && sr_cur; then
		sr_row_cols "$i"
		return 0
	fi
	if zv_cur; then
		zv_row_cols "$i"
		return 0
	fi
	case $SHEET in
	0)
		a=${C_CONN[i]}
		[[ -n $a && ${C_MAX[i]} =~ ^[1-9][0-9]*$ ]] && a+="/${C_MAX[i]}"
		[[ -n ${C_SIZE[i]} ]] && db_human "${C_SIZE[i]}" && b=$HB
		[[ -n ${C_UP[i]} ]] && db_dur "${C_UP[i]}" && c=$HD
		ROWC=("${C_VER[i]%%[- ]*}" "$a" "$b" "$c" "${C_HOST[i]:-local socket}${C_PORT[i]:+:${C_PORT[i]}}"
			"${C_CUSR[i]:-${C_USER[i]}}" "${C_ROLE[i]}")
		;;
	1)
		if ((i >= SCH_BASE)); then
			ROWC=("${N_OWNER[i - SCH_BASE]}" "")
		else
			ROWC=("${D_OWNER[i]}" "${D_ENC[i]}")
		fi
		;;
	2)
		a=${T_KIND[i]}
		case $a in
		r) a=table ;; v) a=view ;; m) a="mat. view" ;; p) a=partition ;;
		esac
		if [[ ${T_SCH[i]} != db* || $a != "${T_KIND[i]}" ]]; then # redis keys have one size
			db_human "${T_DATA[i]}"
			b=$HB
			db_human "${T_IDX[i]}"
			c=$HB
		fi
		ROWC=("$b" "$c" "$a" "${T_SCH[i]}")
		;;
	3)
		a=${O_INFO[i]}
		[[ ${O_KIND[i]} == [fpa] ]] && a="($a)${O_INFO2[i]:+ → ${O_INFO2[i]}}"
		ROWC=("$a")
		;;
	4) ROWC=("${X_DB[i]}" "${X_CLI[i]}" "${X_WAIT[i]}" "${X_APP[i]}" "${X_QUERY[i]}") ;;
	5) ROWC=("${U_MEMBER[i]}" "${U_VALID[i]}") ;;
	6)
		a=${Q_AT[i]}
		[[ $a == [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-* ]] && a="${a:0:4}-${a:4:2}-${a:6:2} ${a:9:2}:${a:11:2}"
		ROWC=("${Q_SRV[i]}" "${Q_DB[i]}" "$a" "${Q_RES[i]}")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0 NHEAD=0
	local i j st code aux nocase=0 s srch=0
	CNT=("${#C_NAME[@]}" "${#D_NAME[@]}" "${#T_NAME[@]}" "${#O_NAME[@]}" "${#X_ID[@]}" "${#U_NAME[@]}" "${#Q_KIND[@]}")
	sr_tabs
	sr_cur && srch=1
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	# A search server's sheets 2-6 are its own (search.sh); its tab counts too.
	((srch)) && sr_build_list
	local view=0
	zv_cur && view=1 && zv_build_list
	((view || (srch && SHEET >= 1 && SHEET <= 5))) || case $SHEET in
	0)
		# Grouped by type: RELATIONAL, KEY-VALUE, SEARCH (an empty group goes).
		local fam
		for fam in $DB_FAMS; do
			case $fam in sql) add_head RELATIONAL ;; doc) add_head DOCUMENT ;; kv) add_head KEY-VALUE ;; pool) add_head POOLERS ;; *) add_head SEARCH ;; esac
			for ((i = 0; i < ${#C_NAME[@]}; i++)); do
				db_fam "${C_ENG[$i]}"
				[[ $FAM == "$fam" ]] || continue
				srv_state "$i"
				db_eng_label "${C_ENG[$i]}"
				add_row "$i" "${C_NAME[$i]}" "$SS" "$SC" "$EL" \
					"${C_NAME[$i]} ${C_ENG[$i]} $FAMU ${C_HOST[$i]} ${C_SRC[$i]} ${C_VER[$i]} $SS"
			done
			add_head_end
		done
		;;
	1)
		for ((i = 0; i < ${#D_NAME[@]}; i++)); do
			code=g
			[[ ${D_FLAG[$i]} == *[tns]* ]] && code=d
			[[ ${D_NAME[$i]} == "$CURDB" ]] && code=g
			if [[ ${D_SIZE[$i]} == -1 ]]; then st="${D_TBL[$i]:-0} keys"; else db_human "${D_SIZE[$i]}" && st=$HB; fi
			aux=""
			[[ -n ${D_TBL[$i]} && ${D_SIZE[$i]} != -1 ]] && aux="${D_TBL[$i]} tbl"
			add_row "$i" "${D_NAME[$i]}" "$st" "$code" "$aux" "${D_NAME[$i]} ${D_OWNER[$i]} ${D_ENC[$i]}"
			# Each database's schemas follow it as rows of their own.
			for ((j = 0; j < ${#N_NAME[@]}; j++)); do
				[[ ${N_DB[$j]} == "${D_NAME[$i]}" ]] || continue
				db_human "${N_SIZE[$j]}"
				aux="${N_TBL[$j]} tbl"
				[[ ${N_DB[$j]} == "$CURDB" && ${N_NAME[$j]} == "$CURSCH" ]] && aux="filter"
				add_row $((SCH_BASE + j)) "  ${N_NAME[$j]}" "$HB" g "$aux" "${N_NAME[$j]} ${N_OWNER[$j]} schema ${D_NAME[$i]}"
			done
		done
		;;
	2)
		local eng=""
		cur_ok && eng=${C_ENG[$CI]}
		for ((i = 0; i < ${#T_NAME[@]}; i++)); do
			[[ -n $CURSCH && ${T_SCH[$i]} != "$CURSCH" ]] && continue
			code=g
			s=$((T_DATA[i] + T_IDX[i]))
			db_human "$s"
			st=$HB
			if [[ ${T_SCH[$i]} == db* && ${T_KIND[$i]} != [rvmp] ]]; then
				aux=${T_KIND[$i]} # redis: the key's type
				[[ ${T_DEAD[$i]} == -2 ]] && code=d
			else
				db_count "${T_ROWS[$i]}"
				aux="$HN rows"
				[[ $HN == 1 ]] && aux="1 row"
				[[ $eng == mongodb ]] && aux="$HN docs"
				[[ ${T_KIND[$i]} == v ]] && code=d aux=view
				# Vacuum candidate: dead tuples over 20 % of the live ones.
				[[ $eng == postgres ]] && ((T_DEAD[i] > 1000 && T_DEAD[i] * 5 > T_ROWS[i])) && code=y
			fi
			local nm=${T_NAME[$i]}
			[[ -z $CURSCH && -n ${T_SCH[$i]} && ${T_SCH[$i]} != public && ${T_SCH[$i]} != main && ${T_SCH[$i]} != db* && ${T_SCH[$i]} != "$CURDB" ]] && nm="${T_SCH[$i]}.$nm"
			add_row "$i" "$nm" "$st" "$code" "$aux" "${T_SCH[$i]} ${T_NAME[$i]} ${T_KIND[$i]}"
		done
		;;
	3)
		# One group per kind, under a heading (INDEXES 12 ───), in a fixed
		# order; the kind filter (f) shows one group without its heading.
		local oeng="" ok kinds="i f p a t s e"
		cur_ok && oeng=${C_ENG[$CI]}
		[[ -n $OKIND ]] && kinds=$OKIND
		for ok in $kinds; do
			if [[ -z $OKIND ]]; then
				db_kind_word "$ok"
				add_head "$KWU"
			fi
			for ((i = 0; i < ${#O_NAME[@]}; i++)); do
				[[ ${O_KIND[$i]} == "$ok" ]] || continue
				[[ -n $CURSCH && ${O_SCH[$i]} != "$CURSCH" ]] && continue
				obj_state "$i" "$oeng"
				db_kind_word "${O_KIND[$i]}"
				case ${O_KIND[$i]} in
				i)
					if [[ $oeng == postgres || ${O_SIZE[$i]} != 0 ]]; then db_human "${O_SIZE[$i]}" && st=$HB; else
						st=idx
						[[ ${O_FLAG[$i]} == *u* ]] && st=unique
						[[ ${O_FLAG[$i]} == *p* ]] && st=primary
					fi
					;;
				f | p | a) st=${O_FLAG[$i]:--} ;;
				t | e) if [[ ${O_FLAG[$i]} == *x* ]]; then st=off; else st=on; fi ;;
				*) st=${O_INFO2[$i]:--} ;;
				esac
				local nm=${O_NAME[$i]}
				[[ -z $CURSCH && -n ${O_SCH[$i]} && ${O_SCH[$i]} != public && ${O_SCH[$i]} != main && ${O_SCH[$i]} != "$CURDB" ]] && nm="${O_SCH[$i]}.$nm"
				# The group says the kind; the aux column says what it belongs to.
				aux=$KWS
				[[ ${O_KIND[$i]} == [it] && -n ${O_TBL[$i]} ]] && aux=${O_TBL[$i]}
				add_row "$i" "$nm" "$st" "$OC" "$aux" "${O_SCH[$i]} ${O_NAME[$i]} ${O_TBL[$i]} $KW ${KWP} ${O_INFO[$i]}"
			done
			[[ -z $OKIND ]] && add_head_end
		done
		;;
	4)
		for ((i = 0; i < ${#X_ID[@]}; i++)); do
			sess_state "$i"
			add_row "$i" "${X_ID[$i]} ${X_USER[$i]}" "$SS" "$SC" "${X_STATE[$i]:0:10}" \
				"${X_ID[$i]} ${X_USER[$i]} ${X_DB[$i]} ${X_CLI[$i]} ${X_STATE[$i]} ${X_QUERY[$i]} ${X_APP[$i]}"
		done
		;;
	5)
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			if ((U_SUPER[i])); then
				st=super code=y
			elif ((U_LOGIN[i])); then
				st=login code=g
			else
				st="no login" code=d
			fi
			((U_LOGIN[i])) || code=d
			aux=""
			((U_REPL[i])) && aux=repl
			((U_CDB[i])) && aux="${aux:+$aux }createdb"
			add_row "$i" "${U_NAME[$i]}" "$st" "$code" "$aux" "${U_NAME[$i]} ${U_MEMBER[$i]} $st"
		done
		;;
	6)
		# SAVED, then RECENT (newest first): a query of another engine family
		# (redis against SQL) is dimmed; Enter refuses it.
		local k fam="" nm qf at
		cur_ok && sr_qfam "${C_ENG[$CI]}" && fam=$QFM
		for k in s h; do
			if [[ $k == s ]]; then add_head SAVED; else add_head RECENT; fi
			for ((i = 0; i < ${#Q_KIND[@]}; i++)); do
				[[ ${Q_KIND[$i]} == "$k" ]] || continue
				qf=${Q_SQL[$i]//[[:space:]]/ }
				while [[ $qf == *"  "* ]]; do qf=${qf//  / }; done
				qf=${qf# }
				nm=$qf
				[[ $k == s ]] && nm=${Q_NAME[$i]}
				code=g
				[[ ${Q_RC[$i]} == 0 ]] || code=r
				if [[ -n $fam ]]; then
					sr_qfam "${Q_ENG[$i]}"
					[[ $QFM == "$fam" ]] || code=d
				fi
				if [[ $k == s ]]; then
					db_eng_label "${Q_ENG[$i]}"
					aux=$EL
				else
					at=${Q_AT[$i]#*-}
					aux=${at:0:2}:${at:2:2}
					[[ $at == [0-9][0-9][0-9][0-9]* ]] || aux=""
				fi
				st=${Q_SECS[$i]:--}
				[[ $code == r ]] && st=error
				add_row "$i" "$nm" "$st" "$code" "$aux" "${Q_NAME[$i]} ${Q_ENG[$i]} ${Q_SRV[$i]} ${Q_DB[$i]} $qf"
			done
			add_head_end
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
		sel_skip 1 # never on a group heading (OBJECTS)
	fi
	return 0
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	if ! sel_gi; then
		((SHEET == 0)) && PRIM="new connection"
		((SHEET == 6)) && PRIM="new query"
		return
	fi
	if ((SHEET > 0 && SHEET < 6)) && sr_cur; then
		sr_prim
		return
	fi
	if zv_cur; then
		PRIM="view all of it"
		return
	fi
	case $SHEET in
	0) if [[ ${C_ST[$GI]} == ok ]] && sr_is "${C_ENG[$GI]}"; then PRIM="open indexes"; elif [[ ${C_ST[$GI]} == ok ]] && pl_is "${C_ENG[$GI]}"; then PRIM="open pools"; elif [[ ${C_ST[$GI]} == ok ]]; then PRIM="open databases"; elif [[ ${C_ST[$GI]} == auth ]]; then PRIM="enter password"; else PRIM="test again"; fi ;;
	1) PRIM="open tables" ;;
	2) if is_redis; then PRIM="view value"; elif is_mongo; then PRIM="browse documents"; else PRIM="browse rows"; fi ;;
	3) PRIM="view definition" ;;
	4) PRIM="view query" ;;
	5) PRIM="view grants" ;;
	6) PRIM="run query" ;;
	esac
}

# --- Details ------------------------------------------------------------------
det_need_server() {
	det_head "no server"
	DL+=("${DI}no server selected${R}")
	DL+=("")
	dl_wrap "$TX" "Pick a server on SERVERS and press Enter. Its databases, tables, sessions and users show here."
	DL+=("")
	dl_keys "1|servers"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if ((SHEET == 6)); then
		DL+=("${DI}no queries yet${R}")
		DL+=("")
		dl_wrap "$TX" "R runs a query on the current server and database: one line, or Enter on an empty line for the editor. Every run is kept here (RECENT); w saves one under a name."
		DL+=("")
		q_mode_note
		dl_keys "R|new query" "W|read-only"
		return
	fi
	if ((SHEET > 0)) && ! cur_ok; then
		det_need_server
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no servers${R}")
		DL+=("")
		dl_wrap "$TX" "Add one with i (postgres, mysql, mariadb, redis or a sqlite file). Database containers in docker ps and servers on the default local ports appear by themselves."
		DL+=("")
		dl_keys "i|new connection" "r|refresh"
		;;
	1) DL+=("${DI}no databases${R}") ;;
	2)
		DL+=("${DI}no tables in ${CURDB:-this database}${CURSCH:+ · $CURSCH}${R}")
		DL+=("")
		if [[ -n $CURSCH ]]; then
			dl_wrap "$TX" "The schema filter is on $CURSCH. S moves to the next schema and, after the last one, back to all."
		else
			dl_wrap "$TX" "Pick a database on DATABASES (Enter) to list its tables."
		fi
		;;
	3)
		db_kind_word "$OKIND"
		if is_redis; then
			DL+=("${DI}redis has no schema objects${R}")
		else
			DL+=("${DI}no ${KWP/all objects/objects} in ${CURDB:-this database}${CURSCH:+ · $CURSCH}${R}")
			DL+=("")
			dl_wrap "$TX" "Indexes, functions, procedures, triggers, sequences and events of the current database show here. f changes the kind, S the schema."
		fi
		;;
	4) DL+=("${DI}no other sessions${R}") ;;
	5) DL+=("${DI}no users${R}") ;;
	esac
	[[ -n $DET_ERR ]] && {
		DL+=("")
		dl_wrap "$RE" "$DET_ERR"
	}
}

db_rank() { # key n : DBV sizes -> DBR_ORD, the indexes of the n largest (> 0), largest first
	local n=$2 k j v cnt=0 m=${#DBV[@]}
	local -a tv=() ti=()
	for ((k = 0; k < m; k++)); do
		v=${DBV[k]}
		((v > 0)) || continue
		((cnt == n)) && ((v <= tv[cnt - 1])) && continue # two steps: bash 3.2 reads tv[-1] otherwise
		j=$cnt
		((cnt < n)) && cnt=$((cnt + 1))
		((j >= n)) && j=$((n - 1))
		while ((j > 0)) && ((tv[j - 1] < v)); do
			tv[j]=${tv[j - 1]}
			ti[j]=${ti[j - 1]}
			j=$((j - 1))
		done
		tv[j]=$v
		ti[j]=$k
	done
	DBR_KEY=$1
	DBR_ORD=(${ti[@]+"${ti[@]:0:cnt}"})
}

db_size_bars() { # kind sel : bars of the 6 largest databases (d), schemas (n) or tables / keys (t)
	# The selection (sel, -1 = none) is drawn in accent and takes the last
	# bar when it is not among the largest. The ranking is cached (DBR_KEY).
	local kind=$1 sel=$2 k n key v nm t code in=0
	local -a items=() ord=()
	case $kind in
	d) n=${#D_NAME[@]} key="d|$CURN|${D_NAME[*]-}|${D_SIZE[*]-}|${D_TBL[*]-}" ;;
	n) n=${#N_NAME[@]} key="n|$CURN|${N_DB[$sel]-}|${N_DB[*]-}|${N_NAME[*]-}|${N_SIZE[*]-}" ;;
	*) n=${#T_NAME[@]} key="t|$CURN|$DET_FOR|${T_NAME[*]-}|${T_DATA[*]-}|${T_IDX[*]-}" ;;
	esac
	((n > 1)) || return 0
	if [[ $key != "$DBR_KEY" ]]; then
		DBV=()
		for ((k = 0; k < n; k++)); do
			case $kind in
			d)
				v=${D_SIZE[$k]}
				[[ $v == -1 ]] && v=${D_TBL[$k]:-0}
				;;
			n) # only the schemas of the selection's database
				v=${N_SIZE[$k]}
				[[ ${N_DB[$k]} == "${N_DB[$sel]}" ]] || v=0
				;;
			*)
				v=${T_DATA[$k]:-0} t=${T_IDX[$k]:-0}
				[[ $t =~ ^[0-9]+$ ]] || t=0
				[[ $v =~ ^[0-9]+$ ]] && v=$((10#$v + 10#$t))
				;;
			esac
			[[ $v =~ ^[0-9]+$ ]] || v=0
			DBV[k]=$v
		done
		db_rank "$key" 6
	fi
	ord=(${DBR_ORD[@]+"${DBR_ORD[@]}"})
	((${#ord[@]} > 1)) || return 0
	if ((sel >= 0)); then
		for k in "${ord[@]}"; do ((k == sel)) && in=1; done
		((in)) || ord[${#ord[@]} - 1]=$sel
	fi
	for k in "${ord[@]}"; do
		v=${DBV[$k]:-0}
		case $kind in
		d) nm=${D_NAME[$k]} ;;
		n) nm=${N_NAME[$k]} ;;
		*) nm=${T_NAME[$k]} ;;
		esac
		if [[ $kind == d && ${D_SIZE[$k]} == -1 ]]; then
			t="$v keys"
		else
			db_human "$v"
			t=$HB
		fi
		code=c
		((k == sel)) && code=a
		items+=("${nm//|//}|$v|$t|$code")
	done
	det_bars 0 "${items[@]}"
}

det_server() {
	local i=$1 m pct e=${C_ENG[$1]}
	if sr_is "$e"; then
		sr_det_server "$i"
		return
	fi
	det_head "${C_NAME[$i]}"
	srv_state "$i"
	det_state "$SC" "$SS"
	local ver=${C_VER[$i]%%-*}
	det_field engine "${e}${ver:+ $ver}"
	if db_opt "${C_OPT[$i]}" container; then
		det_field via "docker exec $OV"
	elif [[ $e == sqlite ]]; then
		det_field file "${C_HOST[$i]}"
	else
		det_field host "${C_HOST[$i]:-local socket}${C_PORT[$i]:+:${C_PORT[$i]}}"
	fi
	# The full version string when the engine row had to shorten it.
	[[ ${C_VER[$i]} == *-* ]] && det_long version "${C_VER[$i]}" 2
	[[ -n ${C_USER[$i]}${C_CUSR[$i]} ]] && det_field user "${C_CUSR[$i]:-${C_USER[$i]}}"
	[[ -n ${C_DB[$i]}${C_CDB[$i]} ]] && det_field database "${C_DB[$i]:-${C_CDB[$i]}}"
	if [[ ${C_ST[$i]} == ok ]]; then
		[[ -n ${C_UP[$i]} ]] && db_dur "${C_UP[$i]}" && det_field uptime "$HD"
		if [[ ${C_MAX[$i]} =~ ^[0-9]+$ && ${C_MAX[$i]} -gt 0 && ${C_CONN[$i]} =~ ^[0-9]+$ ]]; then
			pct=$((C_CONN[i] * 100 / C_MAX[i]))
			m=""
			((pct >= 80)) && m=y
			((pct >= 95)) && m=r
			det_meter_row sessions "$pct" "${C_CONN[$i]}/${C_MAX[$i]} max" "$m"
		elif [[ -n ${C_CONN[$i]} ]]; then
			det_field sessions "${C_CONN[$i]}"
		fi
		if [[ -n ${C_SIZE[$i]} ]]; then
			db_human "${C_SIZE[$i]}"
			[[ $e == redis ]] && HB+=" memory"
			det_field size "$HB"
		fi
		[[ -n ${C_ROLE[$i]} ]] && det_field role "${C_ROLE[$i]}"
	fi
	[[ -n ${C_OPT[$i]} ]] && det_field options "${C_OPT[$i]}"
	det_field source "${C_SRC[$i]}"
	# The open server's databases are loaded: show how its size splits.
	if [[ ${C_ST[$i]} == ok && ${C_NAME[$i]} == "$CURN" ]] && ((${#D_NAME[@]} > 1)); then
		det_sub "largest databases"
		db_size_bars d -1
	fi
	if [[ -n ${C_ERR[$i]} ]]; then
		DL+=("")
		dl_wrap "$RE" "${C_ERR[$i]}"
		case ${C_ST[$i]} in
		auth) dl_wrap "$TX" "A asks for the password for this session (never saved), or use ~/.pgpass / ~/.my.cnf / REDISCLI_AUTH." ;;
		noclient) dl_wrap "$TX" "Install the client, or point options at a container (container=NAME)." ;;
		esac
	fi
	cta_mark
	prim_label
	dl_cta "$SC" "$SS" "$PRIM"
	if [[ ${C_ST[$i]} == ok ]] && eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
	elif [[ ${C_ST[$i]} == ok ]]; then
		dl_keys "e|shell" "v|settings" "D|dump all" "T|test" "i|new" "d|remove"
	else
		dl_keys "A|password" "T|test" "e|shell" "i|new" "d|remove"
	fi
}

det_database() {
	local i=$1 e=${C_ENG[$CI]}
	det_head "${D_NAME[$i]}"
	local code=g st=database
	[[ ${D_FLAG[$i]} == *t* ]] && st=template code=d
	[[ ${D_FLAG[$i]} == *s* ]] && st=system code=d
	[[ ${D_FLAG[$i]} == *n* ]] && st="no connections" code=d
	[[ ${D_NAME[$i]} == "$CURDB" ]] && st="$st · current"
	det_state "$code" "$st"
	if [[ ${D_SIZE[$i]} == -1 ]]; then
		det_field keys "${D_TBL[$i]:-0}"
	else
		db_human "${D_SIZE[$i]}"
		det_field size "$HB"
		[[ -n ${D_TBL[$i]} ]] && det_field tables "${D_TBL[$i]}"
	fi
	[[ -n ${D_OWNER[$i]} ]] && det_field owner "${D_OWNER[$i]}"
	if [[ -n ${D_ENC[$i]} ]]; then
		local lbl=encoding
		[[ $e == redis ]] && lbl=keyspace
		[[ $e == sqlite ]] && lbl=file
		det_field "$lbl" "${D_ENC[$i]}"
	fi
	det_field server "$CURN"
	if ((${#D_NAME[@]} > 1)); then
		det_sub "largest databases"
		db_size_bars d "$i"
	fi
	cta_mark
	dl_cta "$code" "${D_NAME[$i]}" "open tables"
	if eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
		return
	fi
	case $e in
	redis) dl_keys "e|shell" "D|dump" "d|flush" ;;
	sqlite) dl_keys "e|shell" "D|backup" "x|vacuum" "v|info" ;;
	*) dl_keys "e|shell" "D|dump" "U|restore" "x|maintain" "v|info" "i|new" "d|drop" ;;
	esac
}

det_schema() { # N_* index
	local i=$1
	det_head "${N_NAME[$i]}"
	if [[ ${N_DB[$i]} == "$CURDB" && ${N_NAME[$i]} == "$CURSCH" ]]; then det_state g "schema · filter on"; else det_state g schema; fi
	det_field database "${N_DB[$i]:-$CURDB}"
	det_field owner "${N_OWNER[$i]:--}"
	det_field tables "${N_TBL[$i]}"
	db_human "${N_SIZE[$i]}"
	det_field size "$HB"
	det_field server "$CURN"
	if ((${#N_NAME[@]} > 1)); then
		det_sub "largest schemas"
		db_size_bars n "$i"
	fi
	cta_mark
	dl_cta g "${N_NAME[$i]}" "open its tables"
	dl_keys "v|info" "D|dump" "i|new" "d|drop" "e|shell"
}

det_object() {
	local i=$1 e=${C_ENG[$CI]} k=${O_KIND[$1]}
	db_kind_word "$k"
	det_head "${O_NAME[$i]}"
	obj_state "$i" "$e"
	det_state "$OC" "$OS"
	[[ -n ${O_SCH[$i]} ]] && det_field schema "${O_SCH[$i]}"
	[[ -n ${O_TBL[$i]} ]] && det_field table "${O_TBL[$i]}"
	case $k in
	i)
		[[ -n ${O_INFO[$i]} ]] && det_long columns "${O_INFO[$i]}"
		if [[ $e == postgres || $e == mongodb || $e == mssql ]]; then
			db_human "${O_SIZE[$i]}"
			det_field size "$HB"
			det_field scans "${O_INFO2[$i]:-0}"
		else
			[[ ${O_SIZE[$i]} != 0 ]] && db_human "${O_SIZE[$i]}" && det_field size "$HB"
			[[ -n ${O_INFO2[$i]} ]] && det_field distinct "${O_INFO2[$i]}"
		fi
		;;
	f | p | a)
		det_long args "${O_INFO[$i]:-none}"
		[[ -n ${O_INFO2[$i]} ]] && det_long returns "${O_INFO2[$i]}"
		[[ -n ${O_FLAG[$i]} ]] && det_field language "${O_FLAG[$i]}"
		;;
	t) [[ -n ${O_INFO[$i]} ]] && det_long fires "${O_INFO[$i]}" ;;
	s)
		[[ -n ${O_INFO[$i]} ]] && det_field value "${O_INFO[$i]}"
		[[ -n ${O_INFO2[$i]} ]] && det_field type "${O_INFO2[$i]}"
		[[ ${O_FLAG[$i]} == *c* ]] && det_field cycle yes
		;;
	e)
		[[ -n ${O_INFO[$i]} ]] && det_field schedule "${O_INFO[$i]}"
		[[ -n ${O_INFO2[$i]} ]] && det_field status "${O_INFO2[$i]}"
		;;
	esac
	cta_mark
	dl_cta "$OC" "$KW" "view definition"
	if eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
		return
	fi
	if [[ $k == i && $e == postgres ]]; then
		dl_keys "v|definition" "x|reindex" "d|drop" "f|kind" "S|schema"
	else
		dl_keys "v|definition" "d|drop" "f|kind" "S|schema"
	fi
}

det_table() {
	local i=$1 e=${C_ENG[$CI]} s
	det_head "${T_NAME[$i]}"
	if [[ $e == redis ]]; then
		det_state g "${T_KIND[$i]}"
		det_field keyspace "${T_SCH[$i]}"
		db_human "${T_DATA[$i]}"
		det_field memory "$HB"
		case ${T_DEAD[$i]} in -1) det_field ttl "none" ;; -2) det_field ttl "expired" ;; *) det_field ttl "${T_DEAD[$i]} s" ;; esac
		if ((${#T_NAME[@]} > 1)); then
			det_sub "largest keys"
			db_size_bars t "$i"
		fi
		cta_mark
		dl_cta g "${T_KIND[$i]}" "view value"
		dl_keys "v|value" "d|delete" "e|shell"
		return
	fi
	local code=g st=table w="browse rows"
	[[ $e == mongodb ]] && st=collection w="browse documents"
	[[ ${T_KIND[$i]} == v ]] && st=view code=d
	[[ ${T_KIND[$i]} == m ]] && st="materialized view"
	[[ ${T_KIND[$i]} == p ]] && st="partitioned table"
	[[ $e == postgres ]] && ((T_DEAD[i] > 1000 && T_DEAD[i] * 5 > T_ROWS[i])) && code=y st="$st · needs vacuum"
	det_state "$code" "$st"
	if [[ $e == mongodb ]]; then det_field database "${T_SCH[$i]}"; elif [[ -n ${T_SCH[$i]} ]]; then det_field schema "${T_SCH[$i]}"; fi
	if [[ ${T_EXACT[$i]:-0} == 1 ]]; then
		HN="${T_ROWS[$i]} (exact)"
	else
		db_count "${T_ROWS[$i]}"
		[[ $e != sqlite ]] && HN+=" (estimate)"
	fi
	if [[ $e == mongodb ]]; then det_field docs "$HN"; else det_field rows "$HN"; fi
	s=$((T_DATA[i] + T_IDX[i]))
	db_human "$s"
	det_field total "$HB"
	# Data vs indexes as one bar, the sizes in the legend.
	local hd
	db_human "${T_DATA[$i]}"
	hd=$HB
	db_human "${T_IDX[$i]}"
	if ((s > 0)); then
		det_stack split "data|${T_DATA[$i]}|c|$hd" "indexes|${T_IDX[$i]}|a|$HB"
	else
		det_field data "$hd"
		det_field indexes "$HB"
	fi
	case $e in
	postgres)
		# Dead tuples against live rows; "needs vacuum" starts at 20 %.
		local dp=0 dc=""
		((T_ROWS[i] > 0)) && dp=$((T_DEAD[i] * 100 / T_ROWS[i]))
		((dp > 100)) && dp=100
		((dp >= 20 && T_DEAD[i] > 1000)) && dc=y
		db_count "${T_DEAD[$i]}"
		det_ruler_row dead "$dp" 20 50 100 "$HN tuples · ${dp}%" "$dc"
		det_field "vac/anl" "${T_EXTRA[$i]}"
		;;
	mysql | mariadb)
		det_field engine "${T_EXTRA[$i]}"
		db_human "${T_DEAD[$i]}"
		det_field free "$HB"
		;;
	mongodb | mssql)
		[[ -n ${T_EXTRA[$i]} ]] && det_field about "${T_EXTRA[$i]}"
		db_human "${T_DEAD[$i]}"
		det_field free "$HB"
		;;
	esac
	# Its indexes, from the OBJECTS list (fork-free).
	local j ix="" nix=0
	for ((j = 0; j < ${#O_NAME[@]}; j++)); do
		[[ ${O_KIND[$j]} == i && ${O_TBL[$j]} == "${T_NAME[$i]}" && ${O_SCH[$j]} == "${T_SCH[$i]}" ]] || continue
		nix=$((nix + 1))
		ix+="${ix:+,}${O_NAME[$j]}"
	done
	((nix)) && det_list "index" "$ix" ","
	if ((${#T_NAME[@]} > 1)); then
		det_sub "largest tables"
		db_size_bars t "$i"
	fi
	cta_mark
	dl_cta "$code" "$st" "$w"
	if eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
		return
	fi
	dl_keys "v|structure" "c|count" "x|maintain" "D|dump / CSV" "S|schema" "d|drop" "e|shell"
}

det_session() {
	local i=$1
	det_head "${C_ENG[$CI]} session ${X_ID[$i]}"
	sess_state "$i"
	det_state "$SC" "${X_STATE[$i]:-?} · $SS"
	det_field user "${X_USER[$i]:--}"
	[[ -n ${X_DB[$i]} ]] && det_field database "${X_DB[$i]}"
	det_field client "${X_CLI[$i]:--}"
	[[ -n ${X_APP[$i]} ]] && det_field app "${X_APP[$i]}"
	[[ -n ${X_WAIT[$i]} ]] && det_field waiting "${X_WAIT[$i]}"
	[[ -n ${X_XACT[$i]:-} ]] && db_dur "${X_XACT[$i]}" && det_field "tx open" "$HD"
	if [[ ${X_STATE[$i]} == "idle in transaction"* ]] && ((X_SECS[i] >= 60)); then
		DL+=("")
		dl_wrap "$TX" "It waits for its program with a transaction open: its locks stay, and old row versions cannot be cleaned up. K has no query to cancel; K a second time ends the session and rolls back."
	fi
	if [[ -n ${X_QUERY[$i]} ]]; then
		det_sub "query"
		dl_wrap "$MU" "${X_QUERY[$i]:0:2000}"
	fi
	# Every session of the server by state, as the list colors them.
	local k na=0 ns=0 nl=0 ni=0
	for ((k = 0; k < ${#X_ID[@]}; k++)); do
		sess_state "$k"
		case $SC in
		g) na=$((na + 1)) ;;
		y) ns=$((ns + 1)) ;;
		r) nl=$((nl + 1)) ;;
		*) ni=$((ni + 1)) ;;
		esac
	done
	sess_state "$i"
	if ((${#X_ID[@]} > 1)); then
		det_sub "all sessions"
		det_stack states "active|$na|g|$na" "> 1 min|$ns|y|$ns" "> 10 min|$nl|r|$nl" "idle|$ni|d|$ni"
	fi
	cta_mark
	dl_cta "$SC" "$SS" "view query"
	if eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
		return
	fi
	dl_keys "K|cancel" "K K|end session" "v|query"
}

det_user() {
	local i=$1 e=${C_ENG[$CI]} f=""
	det_head "${U_NAME[$i]}"
	local code=g st=login
	((U_SUPER[i])) && st=superuser code=y
	((U_LOGIN[i])) || st="locked / no login" code=d
	det_state "$code" "$st"
	((U_SUPER[i])) && f+="superuser "
	((U_CDB[i])) && f+="createdb "
	if ((U_CROLE[i])); then
		if [[ $e == postgres ]]; then f+="createrole "; else f+="grant "; fi
	fi
	((U_REPL[i])) && f+="replication "
	det_field rights "${f:-none}"
	[[ -n ${U_MEMBER[$i]} ]] && det_list "member" "${U_MEMBER[$i]}" " "
	if [[ -n ${U_GRANT[$i]:-} ]]; then
		DL+=("${DI}grants${R}")
		dl_wrap "$TX" "${U_GRANT[$i]}"
	elif [[ $e == redis && -n ${U_VALID[$i]} ]]; then
		det_field acl "${U_VALID[$i]}"
	fi
	if [[ $e != redis && -n ${U_VALID[$i]} ]]; then det_field valid "${U_VALID[$i]}"; fi
	[[ ${U_NAME[$i]} == "${C_CUSR[$CI]}" || ${U_NAME[$i]} == "${C_CUSR[$CI]%%@*}" ]] && DL+=("${YE}this is the user the tool connects as${R}")
	cta_mark
	dl_cta "$code" "$st" "view grants"
	if eng_has; then
		eng_keys
		dl_keys "${KK[@]}"
		return
	fi
	dl_keys "v|grants" $([[ $e == redis ]] || printf 'E|rights') "t|lock" "P|password" "i|new" "d|drop"
}

q_mode_note() { # the detail rows on where R runs and in which mode
	if cur_ok; then
		det_field "runs on" "${CURN}${CURDB:+ / $CURDB}"
	else
		det_field "runs on" "no server — pick one on SERVERS"
	fi
	if ((DB_READONLY)); then det_field mode "read-only (W)"; else det_field mode "writes ask first (W)"; fi
}

det_query() { # Q_* index
	local i=$1 code=g st n=0 l rest
	if [[ ${Q_KIND[$i]} == s ]]; then det_head "${Q_NAME[$i]}"; else det_head "recent query"; fi
	st="ran ok"
	[[ ${Q_RC[$i]} == 0 ]] || st="failed" code=r
	det_state "$code" "$st${Q_RES[$i]:+ · ${Q_RES[$i]}}"
	local at=${Q_AT[$i]}
	[[ $at == [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-* ]] && at="${at:0:4}-${at:4:2}-${at:6:2} ${at:9:2}:${at:11:2}"
	db_eng_label "${Q_ENG[$i]}"
	det_field "last run" "${at:--}${Q_SECS[$i]:+ · ${Q_SECS[$i]}}"
	det_field "ran on" "${Q_SRV[$i]:--}${Q_DB[$i]:+ / ${Q_DB[$i]}} ($EL)"
	q_mode_note
	if [[ ${Q_KIND[$i]} == s ]] && kc_find "${Q_NAME[$i]// /_}"; then
		kc_line "$KI"
		det_field check "${K_BAD[$KI]:-$KL}"
		[[ -n ${K_CRON[$KI]} ]] && det_field runs "${K_CRON[$KI]}${K_CH[$KI]:+ · alerts ${K_CH[$KI]}}"
		[[ ${K_SQL[$KI]} == "${Q_SQL[$i]}" ]] || DL+=("${YE}the check runs an older text (A)${R}")
	fi
	det_sub query
	rest=${Q_SQL[$i]}
	while [[ -n $rest ]] && ((n < 12)); do
		l=${rest%%$'\n'*}
		if [[ $rest == *$'\n'* ]]; then rest=${rest#*$'\n'}; else rest=""; fi
		n=$((n + 1))
		dl_wrap "$TX" "${l:- }"
	done
	[[ -n $rest ]] && DL+=("${DI}… v shows all of it${R}")
	cta_mark
	dl_cta "$code" "$st" "run it on ${CURN:-the current server}"
	dl_keys "E|edit" "w|save" "X|explain" "A|check" "v|view" "D|csv" "d|delete" "R|new"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if zv_cur; then
		if sel_gi; then zv_det "$GI"; else zv_det_empty; fi
		det_trim "${1:-0}"
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	if ((SHEET > 0 && SHEET < 6)) && ! cur_ok; then
		det_need_server
		return
	fi
	if ((SHEET > 0 && SHEET < 6)) && sr_cur; then
		sr_det "$GI"
		det_trim "${1:-0}"
		return
	fi
	case $SHEET in
	0) det_server "$GI" ;;
	1) if ((GI >= SCH_BASE)); then det_schema $((GI - SCH_BASE)); else det_database "$GI"; fi ;;
	2) det_table "$GI" ;;
	3) det_object "$GI" ;;
	4) det_session "$GI" ;;
	5) det_user "$GI" ;;
	6) det_query "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Engines with keys of their own (mongo.sh, mssql.sh, pooler.sh) ------------
eng_has() { # 0 when this sheet belongs to one of them -> EH (its prefix), CI
	local i=-1
	if ((SHEET == 0)); then sel_gi && i=$GI; elif cur_ok; then i=$CI; fi
	((i >= 0)) || return 1
	case ${C_ENG[$i]} in
	mongodb) EH=mg ;;
	mssql) EH=ms ;;
	pgbouncer | proxysql) EH=pl ;;
	*) return 1 ;;
	esac
	CI=$i
}

eng_act() { # EV : 0 when the key was done by the engine's own file, or means nothing for it
	[[ $EV == KEY:* ]] && eng_has && "${EH}_act" "${EV#KEY:}"
}

eng_keys() { # -> KK, the keys of this sheet for the engine EH
	case $EH:$SHEET in
	m?:0) KK=("i|new" "e|shell" "v|settings" "T|test" "A|password" "d|remove") ;;
	mg:1) KK=("e|shell" "D|dump" "U|restore" "i|new" "d|drop" "v|info") ;;
	ms:1) KK=("e|shell" "v|info") ;;
	mg:2) KK=("v|structure" "c|count" "D|dump" "d|drop" "e|shell") ;;
	ms:2) KK=("v|structure" "c|count" "e|shell") ;;
	mg:3) KK=("v|definition" "d|drop" "e|shell") ;;
	ms:3) KK=("v|definition" "f|kind" "e|shell") ;;
	mg:4) KK=("K|stop" "K K|end session" "v|query" "e|shell") ;;
	ms:4) KK=("K K|end session" "v|query" "e|shell") ;;
	mg:5) KK=("i|new" "P|password" "v|grants" "d|drop") ;;
	ms:5) KK=("v|grants" "e|shell") ;;
	pl:0) KK=("i|new" "e|console" "v|settings" "t|pause / resume" "T|test" "A|password" "d|remove") ;;
	pl:4) KK=("v|view" "e|console") ;;
	pl:*) KK=("e|console") ;;
	*) KK=("R|new" "E|edit" "w|save" "W|read-only" "v|view" "d|delete") ;;
	esac
	[[ $EH == mg && $SHEET == 0 ]] && KK=("D|dump" "${KK[@]}")
	[[ $EH != pl && $SHEET == [1-5] ]] && KK+=("R|query")
	return 0
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	if zv_cur; then
		zv_keyhints
		if [[ $ZV == p ]]; then KK+=("e|console"); else KK+=("R|query" "e|shell"); fi
		return 0
	fi
	case $SHEET in
	0) KK=("i|new" "e|shell" "T|test" "D|dump" "A|password" "v|settings" "d|remove") ;;
	1)
		KK=("e|shell" "D|dump" "U|restore" "C|copy" "x|maintain" "i|new" "d|drop" "v|info")
		if is_redis; then KK=("a|memory" "e|shell" "D|dump" "d|drop" "v|info"); elif cur_ok && [[ ${C_ENG[$CI]} == postgres ]]; then KK+=("a|settings"); fi
		;;
	2) if is_redis; then KK=("v|value" "d|delete" "e|shell"); else KK=("v|structure" "S|schema" "c|count" "D|dump" "C|copy" "a|growth" "x|maintain" "d|drop" "e|shell"); fi ;;
	3) KK=("v|definition" "f|kind" "S|schema" "d|drop" "x|reindex" "e|shell")
		cur_ok && [[ ${C_ENG[$CI]} == postgres || ${C_ENG[$CI]} == m[ya][sr]* ]] && KK+=("a|indexes, free space")
		;;
	4) KK=("K|cancel" "v|query" "f|locks, slow queries…" "e|shell") ;;
	5)
		KK=("i|new" "t|lock" "P|password" "v|grants" "d|drop")
		is_redis || KK=("i|new" "E|rights" "${KK[@]:1}")
		;;
	6) KK=("R|new" "E|edit" "w|save" "X|explain" "A|check" "W|read-only" "v|view" "D|csv" "d|delete") ;;
	esac
	((SHEET > 0 && SHEET < 5)) && KK+=("R|query" "X|explain")
	eng_has && eng_keys
	(((SHEET == 2 && CAP_T) || (SHEET == 3 && CAP_O))) && KK=("+|load more" "${KK[@]}")
	sr_keys
	return 0
}

sheet_legend() {
	if zv_cur; then
		zv_legend
		return 0
	fi
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} up  ${R}${YE}●${R}${DI} auth / no client  ${R}${RE}●${R}${DI} down${R}"
		ST_P="  ● up  ● auth / no client  ● down"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} table  ${R}${YE}●${R}${DI} needs vacuum  ${R}${DI}○ view${R}"
		ST_P="  ● table  ● needs vacuum  ○ view"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} object  ${R}${YE}●${R}${DI} index never used  ${R}${RE}●${R}${DI} invalid  ${R}${DI}○ disabled${R}"
		ST_P="  ● object  ● index never used  ● invalid  ○ disabled"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} active  ${R}${YE}●${R}${DI} > 1 min  ${R}${RE}●${R}${DI} > 10 min  ${R}${DI}○ idle${R}"
		ST_P="  ● active  ● > 1 min  ● > 10 min  ○ idle"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} login  ${R}${YE}●${R}${DI} superuser  ${R}${DI}○ no login${R}"
		ST_P="  ● login  ● superuser  ○ no login"
		;;
	6)
		ST_C="  ${GR}●${R}${DI} ran ok  ${R}${RE}●${R}${DI} failed  ${R}${DI}○ other engine${R}"
		ST_P="  ● ran ok  ● failed  ○ other engine"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} database  ${R}${DI}○ system / template${R}"
		ST_P="  ● database  ○ system / template"
		;;
	esac
	((SHEET > 0 && SHEET < 6)) && sr_cur && sr_legend
	return 0
}

sheet_counts() {
	local n=0 i
	if zv_cur; then
		zv_word "$ZV"
		CNP="$((COUNT - NHEAD)) shown  ·  $ZW"
		return 0
	fi
	if ((SHEET > 0 && SHEET < 6)) && sr_cur; then
		CNP="$((COUNT - NHEAD)) shown"
		if ((SHEET == 4)); then
			for ((i = 0; i < ${#W_ST[@]}; i++)); do case ${W_ST[$i]} in running | processing | enqueued) n=$((n + 1)) ;; esac done
			CNP+="  ·  ${n} running"
		fi
		return 0
	fi
	case $SHEET in
	0)
		for ((i = 0; i < ${#C_ST[@]}; i++)); do [[ ${C_ST[$i]} == ok ]] && n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} up"
		;;
	2)
		CNP="${COUNT} shown"
		[[ -n $CURSCH ]] && CNP+="  ·  schema ${CURSCH}"
		((CAP_T)) && CNP+="  ·  + more"
		;;
	3)
		db_kind_word "$OKIND"
		CNP="$((COUNT - NHEAD)) shown  ·  ${KWP}"
		((CAP_O)) && CNP+="  ·  + more"
		;;
	4)
		for ((i = 0; i < ${#X_STATE[@]}; i++)); do case ${X_STATE[$i]} in idle | Sleep | "") ;; *) n=$((n + 1)) ;; esac done
		CNP="${COUNT} shown  ·  ${n} active"
		;;
	6)
		CNP="$((COUNT - NHEAD)) shown"
		((DB_READONLY)) && CNP+="  ·  read-only"
		;;
	*) CNP="${COUNT} shown" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	if [[ -n $CURN ]]; then
		H2P="${CURN}${CURDB:+ · $CURDB}${CURSCH:+ · $CURSCH}"
		((DB_READONLY)) && H2P+=" · read-only"
		((${#H2P} > $1 / 2)) && H2P="…${H2P: -$(($1 / 2 - 1))}"
		H2="${DI}${H2P}${R}"
	elif ((LOADED)); then
		H2P="no server selected"
		H2="${DI}${H2P}${R}"
	else
		H2P="probing…"
		H2="${DI}${H2P}${R}"
	fi
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((SHEET == 6)); then
		EMSG="no queries yet — R runs one"
	elif ((! LOADED)); then
		EMSG="probing database servers…"
	elif ((SHEET > 0)) && ! cur_ok; then
		EMSG="pick a server on SERVERS (Enter)"
	elif zv_cur; then
		zv_empty
	elif ((SHEET > 0 && SHEET < 6)) && sr_cur && sr_empty; then
		:
	else
		EMSG="nothing here"
	fi
}

on_return() { # after term_close: rescan what the action may have changed
	local m=${RETURN_SCAN:-det}
	RETURN_SCAN=""
	if [[ $m == none ]]; then
		build_list
	elif [[ $m == det ]] && ! cur_ok; then
		start_scan "" full
	else
		start_scan "" "$m"
	fi
}
RETURN_SCAN=""

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local w
	case $1 in
	sc_cron_put)
		SHOWN="crontab: add the line  $3 $4 # $2"
		return
		;;
	sc_win_put)
		SHOWN="schtasks /Create /F ${*:4} /TN $2 /TR $3"
		return
		;;
	sc_remove)
		SHOWN="remove the schedule $2"
		return
		;;
	cp_pipe)
		SHOWN=$DB_SHOW
		return
		;;
	db_sql)
		SHOWN="${DB_SHOW_PREFIX}${DB_SHOW:-$4}"
		return
		;;
	db_pipe_redis)
		# Never echo the command itself: ACL SETUSER carries >password.
		SHOWN="${DB_SHOW_PREFIX}${DB_SHOW:-redis command}"
		return
		;;
	mg_do | mg_kill_job | ms_kill_job | pl_do)
		SHOWN=$DB_SHOW_PREFIX$DB_SHOW
		return
		;;
	db_pipe_to | db_rdb_to | db_sqlite_to | db_feed_to | mg_restore_in)
		SHOWN="${DB_SHOW:-$*}"
		return
		;;
	sr_req_out)
		SHOWN="$3 $4"
		return
		;;
	esac
	SHOWN=""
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}7${R})"
		"${B}Enter${R}          servers → databases / schemas → tables → rows"
		"${B}/${R}  ${B}r${R}           search · refresh"
		""
		"${A}servers${R}        ${B}i${R} new ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}T${R} test ${DI}·${R} ${B}A${R} password"
		"${A}databases${R}      ${B}i${R} create (or a schema) ${DI}·${R} ${B}d${R} drop ${DI}·${R} ${B}U${R} restore ${DI}·${R} ${B}C${R} copy"
		"${A}tables${R}         ${B}v${R} structure ${DI}·${R} ${B}c${R} count ${DI}·${R} ${B}x${R} maintain ${DI}·${R} ${B}C${R} copy ${DI}·${R} ${B}d${R} drop"
		"${A}table rows${R}     ${B}w${R} filter ${DI}·${R} ${B}o${R} order ${DI}·${R} ${B}E${R} change one value"
		"${A}objects${R}        ${B}f${R} kind ${DI}·${R} ${B}v${R} definition ${DI}·${R} ${B}x${R} reindex ${DI}·${R} ${B}d${R} drop"
		"${A}advice ${R}${B}a${R}       settings ${DI}·${R} redis memory ${DI}·${R} growth ${DI}·${R} indexes, free space"
		"${A}schema${R}         ${B}S${R} next schema, then all ${DI}·${R} ${B}+${R} load more of a cut list"
		"${A}sessions${R}       ${B}K${R} cancel query ${DI}·${R} ${B}K K${R} end session ${DI}·${R} ${B}f${R} next view"
		"${A}its views${R}      locks ${DI}·${R} transactions ${DI}·${R} replication ${DI}·${R} slow queries"
		"${A}slow queries${R}   ${B}c${R} count again ${DI}·${R} ${B}i${R} set up pg_stat_statements"
		"${A}users${R}          ${B}i${R} new ${DI}·${R} ${B}E${R} rights ${DI}·${R} ${B}t${R} lock ${DI}·${R} ${B}P${R} password ${DI}·${R} ${B}d${R} drop"
		"${A}queries${R}        ${B}Enter${R} run ${DI}·${R} ${B}E${R} edit ${DI}·${R} ${B}w${R} save ${DI}·${R} ${B}D${R} csv ${DI}·${R} ${B}A${R} check"
		"${A}anywhere${R}       ${B}R${R} query ${DI}·${R} ${B}X${R} explain ${DI}·${R} ${B}W${R} read-only ${DI}·${R} ${B}e${R} shell ${DI}·${R} ${B}D${R} dump ${DI}·${R} ${B}v${R} view"
		"${A}search${R}         ${B}x${R} index actions ${DI}·${R} ${B}a${R} alias ${DI}·${R} ${B}E${R} document / edit ${DI}·${R} ${B}D${R} ${B}U${R} jsonl"
		"${A}safety${R}         drops need the typed name; system DBs refused"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
	)
	help_box
}

# --- Running tools for actions (on an action screen) -----------------------------------
DB_SH_PGTOOL='u=${1:-${POSTGRES_USER:-postgres}}; shift; p=$1; shift; exec "$p" -U "$u" "$@"'
DB_SH_MYTOOL='u=${1:-root}; shift; p=$1; shift
case $p in mysqldump) command -v mysqldump >/dev/null 2>&1 || p=mariadb-dump ;; mysql) command -v mysql >/dev/null 2>&1 || p=mariadb ;; esac
w=${MYSQL_ROOT_PASSWORD:-${MARIADB_ROOT_PASSWORD:-}}
f=${MYSQL_ROOT_PASSWORD_FILE:-${MARIADB_ROOT_PASSWORD_FILE:-}}
[ -z "$w" ] && [ -n "$f" ] && [ -r "$f" ] && w=$(cat "$f")
[ "$u" != root ] && w=${MYSQL_PASSWORD:-${MARIADB_PASSWORD:-}}
umask 077; t=$(mktemp /tmp/.dbtool.XXXXXX 2>/dev/null) || t=/tmp/.dbtool.$$
trap "rm -f $t" EXIT; trap "exit 129" HUP; trap : INT; trap "exit 143" TERM
printf "[client]\nuser=%s\npassword=%s\n" "$u" "$w" >"$t"
"$p" --defaults-extra-file="$t" "$@"; r=$?; exit $r'
DB_SH_RDB='f=$(mktemp /tmp/.dbtool.XXXXXX 2>/dev/null) || f=/tmp/.dbtool.$$.rdb
[ -n "${REDIS_PASSWORD:-}" ] && export REDISCLI_AUTH="$REDIS_PASSWORD"
c=redis-cli; command -v redis-cli >/dev/null 2>&1 || c=valkey-cli
'$DB_SH_RDP'"$c" --no-auth-warning -p "$p" --rdb "$f" >&2 && cat "$f"; r=$?; rm -f "$f"; exit $r'

db_tool() { # idx prog args... : a server tool (pg_dump, pg_restore, psql, mysqldump, mysql)
	# with the connection's host/port/user; stdin/stdout pass through.
	local i=$1 prog=$2 e=${C_ENG[$1]} o=${C_OPT[$1]} h=${C_HOST[$1]} p=${C_PORT[$1]} u=${C_USER[$1]}
	shift 2
	if db_opt "$o" container; then
		case $e in
		postgres) dk exec -i "$OV" sh -c "$DB_SH_PGTOOL" sh "$u" "$prog" "$@" ;;
		mysql | mariadb) dk exec -i "$OV" sh -c "$DB_SH_MYTOOL" sh "$u" "$prog" "$@" ;;
		*) return 127 ;;
		esac
		return
	fi
	command -v "$prog" >/dev/null 2>&1 || {
		case $prog in mysqldump) command -v mariadb-dump >/dev/null 2>&1 && prog=mariadb-dump ;; mysql) command -v mariadb >/dev/null 2>&1 && prog=mariadb ;; esac
	}
	command -v "$prog" >/dev/null 2>&1 || {
		echo "$prog: command not found — install the $e client tools" >&2
		return 127
	}
	db_pw "${C_NAME[$i]}"
	case $e in
	postgres)
		local -a a=()
		[[ -n $h ]] && a+=(-h "$h")
		[[ -n $p ]] && a+=(-p "$p")
		[[ -n $u ]] && a+=(-U "$u")
		(
			[[ -n $PWV ]] && export PGPASSWORD=$PWV
			db_opt "$o" sslmode && export PGSSLMODE=$OV
			exec "$prog" "${a[@]}" "$@"
		)
		;;
	mysql | mariadb)
		(
			local r
			db_my_args "$i" "$prog"
			"$prog" ${MYA[@]+"${MYA[@]}"} "$@"
			r=$?
			exit $r
		)
		;;
	*) return 127 ;;
	esac
}

db_my_part() { # idx -> MYP, what mysqldump needs for a part of a server
	# Tablespaces would need the PROCESS privilege. With GTIDs on, MySQL also writes the
	# transaction state of the whole server: the dump could not be restored where it came from.
	MYP=(--no-tablespaces)
	[[ $(db_tool "$1" mysqldump --help </dev/null 2>/dev/null) == *set-gtid-purged* ]] && MYP+=(--set-gtid-purged=OFF)
	return 0
}

db_gen_bad() { # idx db table : 0 when the dump would hold what MySQL refuses to take back
	# MariaDB's mysqldump writes the values of generated columns; only MariaDB ignores them.
	local w="TABLE_SCHEMA NOT IN ('mysql','sys','information_schema','performance_schema')"
	[[ $(db_tool "$1" mysqldump --version </dev/null 2>/dev/null) == *MariaDB* ]] || return 1
	[[ -n $2 ]] && db_ql mysql "$2" && w="TABLE_SCHEMA=$QL"
	[[ -n $3 ]] && db_ql mysql "$3" && w+=" AND TABLE_NAME=$QL"
	db_qz "$1" "" "SELECT 'G', COUNT(*) FROM information_schema.COLUMNS WHERE $w AND EXTRA LIKE '% GENERATED%';" || return 1
	[[ $'\n'$QZ == *$'\n'G\|[1-9]* ]]
}

db_sql() { # idx db sql : run statements in the open terminal (stops at the first error)
	# An end marker proves the whole script reached the server: a cut-short
	# stdin (docker exec under load) must not be reported as success.
	local end="" f rc=0 seen=0 line
	case ${C_ENG[$1]} in
	postgres) end='\echo __END__' ;;
	mysql | mariadb) end="SELECT '__END__' AS __END__;" ;;
	sqlite) end=".print __END__" ;;
	esac
	f=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || f=/dev/null
	{
		printf '%s\n%s\n' "$3" "$end" | db_client "$1" "$2" s 2>&1
		echo "__RC__ $?"
	} | while IFS= read -r line; do
		case $line in
		"__RC__ "*) printf '%s %s\n' "${line#__RC__ }" "$seen" >"$f" ;;
		*__END__*) seen=1 ;;
		*) printf '%s\n' "$line" ;;
		esac
	done
	[[ $f != /dev/null ]] && {
		read -r rc seen <"$f"
		rm -f "$f"
	}
	rc=${rc:-1}
	if ((rc == 0 && ! seen)) && [[ -n $end ]]; then
		printf '  %sno complete answer from the server — the statements may not have run; check and retry.%s\n' "$YE" "$R"
		return 1
	fi
	return "$rc"
}

db_sql_q() { # idx db sql : batch, for quick actions -> rows
	printf '%s\n' "$3" | db_q "$1" "$2"
}

db_feed() { # file -> its content on stdout (gunzip for .gz)
	case $1 in *.gz) gzip -dc -- "$1" ;; *) cat -- "$1" ;; esac
}

db_show() { # idx db [display] -> DB_SHOW_PREFIX (and DB_SHOW) for cmd_label
	local e=${C_ENG[$1]} c
	case $e in postgres) c=psql ;; mysql | mariadb) c=mysql ;; redis) c=redis-cli ;; mongodb) c=mongosh ;; mssql) c=sqlcmd ;; *) c=sqlite3 ;; esac
	DB_SHOW_PREFIX="$c ${C_NAME[$1]}${2:+/$2}> "
	DB_SHOW=${3:-}
}
DB_SHOW_PREFIX=""
DB_SHOW=""

db_read_pw() { # var prompt : a password typed twice, hidden; 1 when empty/mismatch
	local _a _b
	ask_secret _a "$2"
	[[ -n $_a ]] || return 1
	ask_secret _b "  again: "
	[[ $_a == "$_b" ]] || {
		printf '  %sThe two entries differ.%s\n' "$YE" "$R"
		return 1
	}
	printf -v "$1" '%s' "$_a"
}

db_typed() { # what name : 0 when the user types the name back exactly
	local a
	printf '  %sThis cannot be undone.%s\n' "$YE" "$R"
	ask a "  Type the $1 name to confirm ($2): "
	[[ -n $a && $a == "$2" ]]
}

need_cur() { # 0 with CI set when a reachable server is current, else a toast
	cur_ok && return 0
	toast "pick a reachable server on SERVERS first (Enter)" "$YE"
	return 1
}

sel_server() { # the server an action works on -> CI (sheet 0: the selection)
	if ((SHEET == 0)); then
		sel_gi || return 1
		CI=$GI
		[[ ${C_ST[$CI]} == ok ]] || {
			toast "${C_NAME[$CI]} is ${C_ST[$CI]} — T tests again, A takes a password" "$YE"
			return 1
		}
		return 0
	fi
	need_cur
}

pg_major() { # idx -> PM (server major version, 0 when unknown)
	PM=${C_VER[$1]%%.*}
	[[ $PM =~ ^[0-9]+$ ]] || PM=0
}

my_split() { # "user@host" -> MU_N / MU_H (split at the last @)
	MU_N=${1%@*}
	MU_H=${1##*@}
}

db_sys_db() { # engine name : 0 for a database that must not be dropped
	case $1 in
	postgres) case $2 in postgres | template0 | template1) return 0 ;; esac ;;
	mysql | mariadb) case $2 in mysql | sys | information_schema | performance_schema) return 0 ;; esac ;;
	esac
	return 1
}

db_sys_user() { # engine name : 0 for an account that must not be dropped/locked
	case $1 in
	postgres) [[ $2 == postgres ]] && return 0 ;;
	mysql | mariadb)
		case $2 in root@* | mysql.sys@* | mysql.session@* | mysql.infoschema@* | mariadb.sys@* | "@"*) return 0 ;; esac
		;;
	redis) [[ $2 == default ]] && return 0 ;;
	esac
	return 1
}

# --- Actions: connections -------------------------------------------------------------
conn_live() { # form hook: a file for sqlite, a server for the rest
	local f lite=0
	[[ $eng == sqlite ]] && lite=1
	form_off file $((1 - lite))
	for f in h p u; do form_off "$f" "$lite"; done
	form_off d "$lite"
	[[ $eng == redis || $eng == pgbouncer || $eng == proxysql ]] && form_off d 1
	if sr_is "$eng"; then
		form_off d 1
		[[ $eng == elastic || $eng == opensearch ]] || form_off u 1
	fi
	FORM_NOTES=()
	form_note "Saved to ${DB_CONF##*/}, without a password."
	db_default_port "$eng"
	((lite)) || form_note "default port: $DP"
	sr_is "$eng" && form_note "key: A, or ELASTIC_PASSWORD, OPENSEARCH_PASSWORD, TYPESENSE_API_KEY, MEILI_MASTER_KEY"
}

conn_check() {
	local v
	if [[ ! $name =~ ^[A-Za-z0-9._@-]+$ || $name == docker* || $name == local* ]]; then
		form_bad name "letters, digits, . _ @ - (not docker… / local…)"
		return 1
	fi
	if db_idx "$name"; then
		form_bad name "$name exists already"
		return 1
	fi
	if [[ $eng == sqlite ]]; then
		[[ -n $file ]] || {
			form_bad file "which database file?"
			return 1
		}
	else
		[[ $p =~ ^[0-9]*$ ]] || {
			form_bad p "\"$p\" is not a port"
			return 1
		}
	fi
	for v in file h p u d o; do
		[[ ${!v} == *"|"* ]] && {
			form_bad "$v" "no | allowed in a field"
			return 1
		}
	done
	return 0
}

do_new_conn() {
	local name eng file h p u d o
	term_open "New connection"
	form_new
	form_add name name text
	form_add eng engine pick postgres "" "postgres|mysql|mariadb|redis|sqlite|mongodb|mssql|elastic|opensearch|typesense|meili|pgbouncer|proxysql"
	form_add file "database file" text "" "a path; sqlite3 creates it on first use"
	form_add h host text 127.0.0.1 "or a socket path"
	form_add p port text "" "empty = the engine's default"
	form_add u user text "" "empty = the client's default"
	form_add d database text "" "empty = the default"
	form_add o options text "" "sslmode=require, ssl=1, container=NAME, tls=1, cacert=PATH, authdb=NAME"
	form_run Save conn_check conn_live || {
		term_close "cancelled"
		return
	}
	if [[ $eng == sqlite ]]; then
		h=$file p="" u="" d=""
		[[ $h == "~/"* ]] && h="$HOME/${h#\~/}"
		[[ $h == /* || $h == [A-Za-z]:* ]] || h="$PWD/$h"
		[[ -e $h ]] || printf '  %s%s does not exist yet — sqlite3 creates it on first use.%s\n' "$DI" "$h" "$R"
	else
		db_default_port "$eng"
		h=${h:-127.0.0.1} p=${p:-$DP}
		[[ $eng == redis ]] && d=0
		pl_is "$eng" && d=""
		sr_is "$eng" && d=""
		[[ $eng == typesense || $eng == meili ]] && u=""
	fi
	gate "add $name to $DB_CONF" || {
		term_close
		return
	}
	if [[ ! -e $DB_CONF ]]; then
		printf '%s\n' "$DB_CONF_HEAD" >"$DB_CONF" || {
			term_close "cannot write ${DB_CONF}" "$RE"
			return
		}
	fi
	printf '%s | %s | %s | %s | %s | %s | %s\n' "$name" "$eng" "$h" "$p" "$u" "$d" "$o" >>"$DB_CONF"
	printf '\n  %s✔ saved%s — testing it now.\n' "$GR" "$R"
	RETURN_SCAN=full
	term_close "$name added" "$GR"
}

do_remove_conn() {
	sel_gi || return
	local n=${C_NAME[$GI]} line f tmp
	if [[ ${C_SRC[$GI]} != saved ]]; then
		toast "$n was discovered (${C_SRC[$GI]}), not saved — nothing to remove" "$YE"
		return
	fi
	term_open "Remove connection — $n"
	printf '  Only the line in %s goes; the server and its data are untouched.\n\n' "${DB_CONF##*/}"
	if ! { confirm_yes "  Remove $n? [y/N] " && gate "remove $n from $DB_CONF"; }; then
		term_close "cancelled"
		return
	fi
	tmp="$DB_CONF.tmp.$$"
	: >"$tmp" || {
		term_close "cannot write ${DB_CONF}" "$RE"
		return
	}
	while IFS= read -r line || [[ -n $line ]]; do
		f=${line%%|*}
		f=${f%$'\r'}
		f=${f#"${f%%[![:space:]]*}"}
		f=${f%"${f##*[![:space:]]}"}
		case $line in "#"* | "") ;; *) [[ $f == "$n" ]] && continue ;; esac
		printf '%s\n' "$line" >>"$tmp"
	done <"$DB_CONF"
	mv -f -- "$tmp" "$DB_CONF"
	[[ $CURN == "$n" ]] && CURN="" CURDB=""
	RETURN_SCAN=full
	term_close "$n removed" "$GR"
}

do_auth() { # A : a password for this session only
	sel_gi || return
	((SHEET == 0)) || {
		not_here A "passwords are per server — use it on SERVERS"
		return
	}
	local n=${C_NAME[$GI]} pw i
	if db_is_docker "$GI"; then
		toast "$n goes through docker exec — the container's own credentials are used" "$YE"
		return
	fi
	term_open "Password — $n"
	printf '  %sKept in memory for this session only: never written, never on a command line.%s\n\n' "$DI" "$R"
	ask_secret pw "  password: "
	if [[ -z $pw ]]; then
		term_close "cancelled"
		return
	fi
	for ((i = 0; i < ${#DB_PWN[@]}; i++)); do
		[[ ${DB_PWN[$i]} == "$n" ]] && DB_PWV[i]=$pw && pw="" && break
	done
	[[ -n $pw ]] && DB_PWN+=("$n") && DB_PWV+=("$pw")
	RETURN_SCAN=full
	term_close "password set for $n — testing" "$GR"
}

do_test() { # T
	((SHEET == 0)) || {
		not_here T "test works on SERVERS"
		return
	}
	action_busy && return
	start_scan "servers tested" full
}

# --- Actions: shell, views -----------------------------------------------------------
do_shell() { # e
	local db=""
	sel_server || return
	if ((SHEET == 0)); then db=${C_DB[$CI]}; else db=$CURDB; fi
	((SHEET == 1)) && sel_gi && ((GI < SCH_BASE)) && db=${D_NAME[$GI]}
	[[ ${C_ENG[$CI]} == redis ]] && db=${db#db}
	term_open "Shell — ${C_NAME[$CI]}${db:+ / $db}"
	printf '  %sLeave the client (\\q, exit or Ctrl-D) to come back.%s\n\n' "$DI" "$R"
	run_tty db_client "$CI" "$db" i
	RETURN_SCAN=det
	TERM_NOWAIT=1 # the user left the client; run_tty already held an error
	term_close
}

db_settings_out() { # idx
	case ${C_ENG[$1]} in
	postgres) db_sql "$1" "${C_DB[$1]}" "select name, setting, unit, source from pg_settings order by name;" ;;
	mysql | mariadb) db_sql "$1" "" "SHOW GLOBAL VARIABLES;" ;;
	redis) printf 'INFO everything\n' | db_client "$1" 0 s ;;
	sqlite) db_sql "$1" "" "pragma page_size; pragma page_count; pragma journal_mode; pragma user_version; pragma compile_options;" ;;
	mongodb) mg_settings_out "$1" ;;
	mssql) ms_settings_out "$1" ;;
	pgbouncer | proxysql) pl_settings_out "$1" ;;
	esac
}

db_info_out() { # idx db
	local i=$1 d=$2
	case ${C_ENG[$i]} in
	postgres) db_sql "$i" "$d" "select nspname as schema, pg_get_userbyid(nspowner) as owner from pg_namespace where nspname !~ '^pg_' and nspname <> 'information_schema' order by 1;
select extname as extension, extversion as version from pg_extension order by 1;
select pg_size_pretty(pg_database_size(current_database())) as size, current_setting('server_encoding') as encoding;" ;;
	mysql | mariadb)
		db_qi mysql "$d"
		db_sql "$i" "" "SHOW CREATE DATABASE $QI;"
		;;
	redis) printf 'INFO keyspace\nDBSIZE\n' | db_client "$i" "${d#db}" s ;;
	sqlite) printf '.schema\n' | db_client "$i" "" s ;;
	mongodb) mg_db_out "$i" "$d" ;;
	mssql) ms_db_out "$i" "$d" ;;
	esac
}

db_ddl_out() { # idx table-index : structure and DDL of a table (redis: a key's value)
	local i=$1 t=$2 e=${C_ENG[$1]} q1 q2
	case $e in
	mongodb) mg_coll_out "$i" "$CURDB" "${T_NAME[$t]}" ;;
	mssql) ms_table_out "$i" "$t" ;;
	postgres)
		db_qi postgres "${T_SCH[$t]}"
		q1=$QI
		db_qi postgres "${T_NAME[$t]}"
		# \d+ : columns, indexes, constraints, foreign keys both ways, triggers.
		db_sql "$i" "$CURDB" "\\d+ $q1.$QI"
		printf '\n-- DDL (pg_dump -s)\n\n'
		db_tool "$i" pg_dump -s -t "$q1.$QI" -d "$CURDB"
		;;
	mysql | mariadb)
		db_qi mysql "${T_SCH[$t]}"
		q1=$QI
		db_qi mysql "${T_NAME[$t]}"
		q1="$q1.$QI"
		# One client run (each one costs seconds through docker exec on Windows).
		q2="SHOW FULL COLUMNS FROM $q1;"
		if [[ ${T_KIND[$t]} == v ]]; then
			q2+=$'\n'"SHOW CREATE VIEW $q1\\G"
		else
			local a
			db_ql mysql "${T_SCH[$t]}"
			a=$QL
			db_ql mysql "${T_NAME[$t]}"
			q2+=$'\n'"SHOW INDEX FROM $q1;"
			q2+=$'\n'"SELECT CONSTRAINT_NAME AS foreign_key, COLUMN_NAME AS col, CONCAT(REFERENCED_TABLE_SCHEMA,'.',REFERENCED_TABLE_NAME,'(',REFERENCED_COLUMN_NAME,')') AS refers_to FROM information_schema.KEY_COLUMN_USAGE WHERE TABLE_SCHEMA=$a AND TABLE_NAME=$QL AND REFERENCED_TABLE_NAME IS NOT NULL ORDER BY 1, ORDINAL_POSITION;"
			q2+=$'\n'"SHOW CREATE TABLE $q1\\G"
		fi
		printf '%s\n' "$q2" | db_client "$i" "" t
		;;
	sqlite)
		db_qi sqlite "${T_NAME[$t]}"
		db_ql sqlite "${T_NAME[$t]}"
		db_sql "$i" "" "pragma table_info($QI); pragma index_list($QI); pragma foreign_key_list($QI);"
		printf '\n-- DDL\n\n'
		printf '%s\n' "select sql || ';' from sqlite_master where tbl_name=$QL and sql is not null;" | db_client "$i" "" q
		;;
	redis)
		local n=${T_SCH[$t]#db} c
		db_qr "${T_NAME[$t]}"
		case ${T_KIND[$t]} in
		string) c="GET $QR" ;;
		hash) c="HGETALL $QR" ;;
		list) c="LRANGE $QR 0 199" ;;
		set) c="SRANDMEMBER $QR 200" ;;
		zset) c="ZRANGE $QR 0 199 WITHSCORES" ;;
		stream) c="XRANGE $QR - + COUNT 50" ;;
		*) c="TYPE $QR" ;;
		esac
		printf '  %s (%s, first items)\n\n' "${T_NAME[$t]}" "${T_KIND[$t]}"
		printf '%s\n' "$c" | db_client "$i" "$n" s
		;;
	esac
}

db_grants_out() { # idx user-index
	local i=$1 u=${U_NAME[$2]}
	case ${C_ENG[$i]} in
	postgres)
		db_ql postgres "$u"
		db_sql "$i" "$CURDB" "\\du+ $u
select table_schema, table_name, string_agg(privilege_type, ', ' order by privilege_type) as privileges from information_schema.role_table_grants where grantee=$QL group by 1,2 order by 1,2 limit 300;
select datname as database, has_database_privilege($QL, datname, 'CONNECT') as can_connect, has_database_privilege($QL, datname, 'CREATE') as can_create from pg_database where not datistemplate order by 1;"
		;;
	mysql | mariadb)
		my_split "$u"
		local a b
		db_ql mysql "$MU_N"
		a=$QL
		db_ql mysql "$MU_H"
		b=$QL
		a+="@$b"
		[[ ${C_ENG[$i]} == mariadb && -z $MU_H ]] && db_qi mysql "$MU_N" && a=$QI # a role
		db_sql "$i" "" "SHOW GRANTS FOR $a;"
		;;
	redis)
		db_qr "$u"
		printf 'ACL GETUSER %s\n' "$QR" | db_client "$i" 0 s
		;;
	mongodb) mg_grants_out "$i" "$u" ;;
	mssql) ms_grants_out "$i" "$u" ;;
	esac
}

db_query_out() { # session index
	local x=$1
	printf '  session  %s\n  user     %s\n  database %s\n  client   %s\n  state    %s\n  running  %ss\n  waiting  %s\n  app      %s\n\n' \
		"${X_ID[$x]}" "${X_USER[$x]}" "${X_DB[$x]:--}" "${X_CLI[$x]}" "${X_STATE[$x]:--}" "${X_SECS[$x]}" "${X_WAIT[$x]:--}" "${X_APP[$x]:--}"
	printf '%s\n' "${X_QUERY[$x]:-(no query text)}" | fold -s -w 100
}

do_view() { # v / Enter on tables, sessions, users
	local title
	if ((SHEET > 0 && SHEET < 6)) && sr_cur; then
		sr_view
		return
	fi
	if ((SHEET == 6)); then
		do_query_view
		return
	fi
	if ((SHEET == 0)); then
		sel_server || return
		term_open "Settings — ${C_NAME[$CI]}"
		page db_settings_out "$CI"
		RETURN_SCAN=none
		term_close
		return
	fi
	need_cur || return
	sel_gi || return
	if sel_schema; then
		term_open "Schema — ${N_NAME[$NI]} in ${N_DB[$NI]:-$CURDB}"
		page db_schema_out "$CI" "$NI"
		RETURN_SCAN=none
		term_close
		return
	fi
	case $SHEET in
	1) title="Database — ${D_NAME[$GI]}" ;;
	2) if is_redis; then title="${T_NAME[$GI]}"; else title="Structure — ${T_NAME[$GI]}"; fi ;;
	3) title="Definition — ${O_NAME[$GI]}" ;;
	4) title="Session ${X_ID[$GI]}" ;;
	5) title="Grants — ${U_NAME[$GI]}" ;;
	esac
	term_open "$title"
	case $SHEET in
	1) page db_info_out "$CI" "${D_NAME[$GI]}" ;;
	2) page db_ddl_out "$CI" "$GI" ;;
	3) page db_obj_out "$CI" "$GI" ;;
	4) page db_query_out "$GI" ;;
	5) page db_grants_out "$CI" "$GI" ;;
	esac
	RETURN_SCAN=none
	term_close
}

# --- Actions: create / drop -------------------------------------------------------------
do_new() { # i
	case $SHEET in
	0) do_new_conn ;;
	1) do_new_db ;;
	5) do_new_user ;;
	6) do_query_new ;;
	*) not_here i "new works on servers, databases (also schemas), users and queries" ;;
	esac
}

newdb_check() {
	db_ok_name "$n" || {
		form_bad n "letters, digits and _ only, not starting with a digit"
		return 1
	}
	[[ -z $o ]] || db_ok_name "$o" || {
		form_bad o "owner \"$o\" is not a plain identifier"
		return 1
	}
}

do_new_db() {
	need_cur || return
	local e=${C_ENG[$CI]} n o="" k=database sql
	case $e in
	redis)
		toast "redis keyspaces db0…db$((REDIS_DBS - 1)) always exist" "$YE"
		return
		;;
	sqlite)
		toast "a sqlite database is a file — add it as a new connection on SERVERS" "$YE"
		return
		;;
	esac
	term_open "New database — $CURN"
	form_new
	[[ $e == postgres && -n $CURDB ]] && form_add k create pick database "a schema goes into $CURDB" "database|schema"
	form_add n name text "" "letters, digits, _"
	[[ $e == postgres ]] && form_add o owner text "" "empty = ${C_CUSR[$CI]:-you}"
	form_run Create newdb_check || {
		term_close "cancelled"
		return
	}
	if [[ $k == schema ]]; then
		do_new_schema "$n" "$o"
		return
	fi
	db_qi "$e" "$n"
	sql="CREATE DATABASE $QI"
	if [[ $e != postgres ]]; then
		sql+=" CHARACTER SET utf8mb4"
	elif [[ -n $o ]]; then
		db_qi postgres "$o"
		sql+=" OWNER $QI"
	fi
	sql+=";"
	db_show "$CI" ""
	if run_shown db_sql "$CI" "${C_DB[$CI]}" "$sql"; then
		term_close "$n created" "$GR"
	else
		term_close "could not create $n" "$RE"
	fi
}

newuser_check() {
	[[ $n =~ ^[A-Za-z_][A-Za-z0-9_.-]{0,62}$ ]] || {
		form_bad n "letters, digits, _ . - and not starting with a digit"
		return 1
	}
	[[ $h =~ ^[A-Za-z0-9.%_:-]+$ ]] || {
		form_bad h "\"$h\" is not a host pattern"
		return 1
	}
	[[ -n $pw ]] || {
		form_bad pw "a password is needed"
		return 1
	}
	[[ $pw == "$pw2" ]] || {
		form_bad pw2 "the two entries differ"
		return 1
	}
}

do_new_user() {
	need_cur || return
	local e=${C_ENG[$CI]} n h="%" pw pw2 cdb=n sup=n g=nothing sql shown
	[[ $e == sqlite ]] && {
		toast "sqlite has no users" "$YE"
		return
	}
	term_open "New user — $CURN"
	form_new
	form_add n "user name" text
	case $e in mysql | mariadb) form_add h "from host" text "%" "where it connects from; % = anywhere" ;; esac
	form_add pw password secret
	form_add pw2 "again" secret
	case $e in
	postgres)
		form_add cdb "may create databases" yn n
		form_add sup superuser yn n
		;;
	mysql | mariadb)
		[[ -n $CURDB ]] && form_add g "rights on $CURDB" pick nothing "" "nothing|read|write|all"
		;;
	redis) form_add g rights pick read-only "" "read-only|write (no admin)|all" ;;
	esac
	form_run Create newuser_check || {
		term_close "cancelled"
		return
	}
	pw2=""
	case $e in
	postgres)
		db_qi postgres "$n"
		local qn=$QI opts="LOGIN"
		[[ $cdb == y ]] && opts+=" CREATEDB"
		[[ $sup == y ]] && opts+=" SUPERUSER"
		db_ql postgres "$pw"
		sql="CREATE ROLE $qn WITH $opts PASSWORD $QL;"
		shown="CREATE ROLE $qn WITH $opts PASSWORD '***';"
		;;
	mysql | mariadb)
		local qa qb
		db_ql mysql "$n"
		qa=$QL
		db_ql mysql "$h"
		qb=$QL
		db_ql mysql "$pw"
		sql="CREATE USER $qa@$qb IDENTIFIED BY $QL;"
		shown="CREATE USER $qa@$qb IDENTIFIED BY '***';"
		if [[ -n $CURDB && $g == [rwa]* ]]; then
			gr_my_db "$CURDB" "$n" "$h" 0 || {
				term_close "the server did not answer — nothing created" "$RE"
				return
			}
			db_qi mysql "$GDB"
			case $g in r*) g="SELECT" ;; w*) g="SELECT, INSERT, UPDATE, DELETE" ;; a*) g="ALL PRIVILEGES" ;; esac
			sql+=" GRANT $g ON $QI.* TO $qa@$qb;"
			shown+=" GRANT $g ON $QI.* TO $qa@$qb;"
		fi
		;;
	redis)
		case $g in w*) g="~* &* +@all -@dangerous" ;; a*) g="~* &* +@all" ;; *) g="~* &* +@read +ping +info" ;; esac
		db_qr "$n"
		sql="ACL SETUSER $QR on >$pw $g"
		shown="ACL SETUSER $QR on >*** $g"
		;;
	esac
	printf '\n'
	db_show "$CI" "" "$shown"
	if [[ $e == redis ]]; then
		run_shown db_pipe_redis "$CI" "$sql"
	else
		run_shown db_sql "$CI" "${C_DB[$CI]}" "$sql"
	fi
	if ((RC == 0)); then term_close "user $n created" "$GR"; else term_close "could not create $n" "$RE"; fi
}

db_pipe_redis() { # idx command [db] : one redis command from stdin, error = rc 1
	local out n
	for n in 1 2; do
		out=$(printf '%s\nECHO __END__\n' "$2" | db_client "$1" "${3:-0}" q 2>&1)
		[[ $out == *__END__* ]] && break
	done
	[[ $out == *__END__* ]] || {
		printf '%s\nno complete answer from the server\n' "$out"
		return 1
	}
	out=${out%__END__*}
	printf '%s\n' "$out"
	[[ $out != *ERR* && $out != *NOPERM* && $out != *WRONGTYPE* ]]
}

do_remove() { # d
	case $SHEET in
	0) do_remove_conn ;;
	1) if sel_schema; then do_drop_schema; else do_drop_db; fi ;;
	2) do_drop_table ;;
	3) do_drop_obj ;;
	4) not_here d "use K to cancel or end a session" ;;
	5) do_drop_user ;;
	6) do_query_del ;;
	esac
}

do_drop_db() {
	need_cur || return
	sel_db || return
	local e=${C_ENG[$CI]} n=${D_NAME[$GI]} sql n2=0 x pg=0
	case $e in
	sqlite)
		toast "sqlite: delete the file itself (or remove the connection)" "$YE"
		return
		;;
	redis)
		term_open "Flush keyspace — $n on $CURN"
		printf '  Deletes every key in %s (%s keys).\n\n' "$n" "${D_TBL[$GI]:-?}"
		if ! db_typed keyspace "$n"; then
			term_close "cancelled"
			return
		fi
		db_show "$CI" "$n" "FLUSHDB"
		run_shown db_pipe_redis "$CI" "FLUSHDB" "${n#db}"
		if ((RC == 0)); then term_close "$n flushed" "$GR"; else term_close "flush failed" "$RE"; fi
		return
		;;
	esac
	if db_sys_db "$e" "$n"; then
		toast "$n is a system database — not dropped" "$YE"
		return
	fi
	if [[ $n == "${C_CDB[$CI]}" || $n == "${C_DB[$CI]}" ]]; then
		toast "$n is the database the tool connects to — connect elsewhere first" "$YE"
		return
	fi
	for ((x = 0; x < ${#X_DB[@]}; x++)); do [[ ${X_DB[$x]} == "$n" ]] && n2=$((n2 + 1)); done
	term_open "Drop database — $n on $CURN"
	db_human "${D_SIZE[$GI]}"
	printf '  %s · %s tables · %s open sessions\n\n' "$HB" "${D_TBL[$GI]:-?}" "$n2"
	if ! db_typed database "$n"; then
		term_close "cancelled"
		return
	fi
	db_qi "$e" "$n"
	sql="DROP DATABASE $QI;"
	if [[ $e == postgres ]] && ((n2 > 0)); then
		pg_major "$CI"
		if ((PM >= 13)) && confirm_yes "  End its $n2 sessions and drop (WITH (FORCE))? [y/N] "; then
			sql="DROP DATABASE $QI WITH (FORCE);"
		fi
	fi
	printf '\n'
	db_show "$CI" ""
	if run_shown db_sql "$CI" "${C_DB[$CI]}" "$sql"; then
		[[ $CURDB == "$n" ]] && CURDB=${C_DB[$CI]:-${C_CDB[$CI]}} && CURSCH=""
		term_close "$n dropped" "$GR"
	else
		term_close "could not drop $n" "$RE"
	fi
}

db_tbl_ref() { # table index -> TR, the qualified, quoted name; TK the object kind word
	local t=$1 e=${C_ENG[$CI]}
	case $e in
	sqlite) db_qi sqlite "${T_NAME[$t]}" && TR=$QI ;;
	*)
		db_qi "$e" "${T_SCH[$t]}"
		TR=$QI
		db_qi "$e" "${T_NAME[$t]}"
		TR+=".$QI"
		;;
	esac
	case ${T_KIND[$t]} in v) TK=VIEW TKW=view ;; m) TK="MATERIALIZED VIEW" TKW="materialized view" ;; *) TK=TABLE TKW=table ;; esac
}

do_drop_table() {
	need_cur || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${T_NAME[$GI]}
	if [[ $e == redis ]]; then
		term_open "Delete key — $n"
		printf '  %s · %s · in %s\n\n' "${T_KIND[$GI]}" "${T_EXTRA[$GI]}" "${T_SCH[$GI]}"
		if ! confirm_yes "  Delete this key? [y/N] "; then
			term_close "cancelled"
			return
		fi
		db_qr "$n"
		db_show "$CI" "${T_SCH[$GI]}" "UNLINK $QR"
		run_shown db_pipe_redis "$CI" "UNLINK $QR" "${T_SCH[$GI]#db}"
		if ((RC == 0)); then term_close "key deleted" "$GR"; else term_close "delete failed" "$RE"; fi
		return
	fi
	db_tbl_ref "$GI"
	term_open "Drop $TKW — $n"
	db_count "${T_ROWS[$GI]}"
	db_human "$((T_DATA[GI] + T_IDX[GI]))"
	printf '  %s · about %s rows · %s\n\n' "$TR" "$HN" "$HB"
	if ! db_typed "$TKW" "$n"; then
		term_close "cancelled"
		return
	fi
	printf '\n'
	db_show "$CI" "$CURDB"
	if run_shown db_sql "$CI" "$CURDB" "DROP $TK $TR;"; then
		term_close "$n dropped" "$GR"
		return
	fi
	# Postgres refuses while views or foreign keys depend on it: offer CASCADE.
	if [[ $e == postgres ]] && confirm_yes "  Drop with CASCADE (the objects listed above go too)? [y/N] "; then
		printf '\n'
		if run_shown db_sql "$CI" "$CURDB" "DROP $TK $TR CASCADE;"; then
			term_close "$n dropped (cascade)" "$GR"
			return
		fi
	fi
	term_close "could not drop $n" "$RE"
}

do_drop_user() {
	need_cur || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${U_NAME[$GI]} sql a
	if db_sys_user "$e" "$n"; then
		toast "$n is a built-in account — not dropped" "$YE"
		return
	fi
	if [[ $n == "${C_CUSR[$CI]}" || ($e == postgres && $n == "${C_USER[$CI]}") ]]; then
		toast "$n is the account the tool connects as — not dropped" "$YE"
		return
	fi
	term_open "Drop user — $n on $CURN"
	if ! db_typed user "$n"; then
		term_close "cancelled"
		return
	fi
	case $e in
	postgres)
		db_qi postgres "$n"
		sql="DROP ROLE $QI;"
		if confirm_yes "  First move what $n owns in ${CURDB:-this database} to ${C_CUSR[$CI]:-you} and drop its grants? [y/N] "; then
			sql="REASSIGN OWNED BY $QI TO CURRENT_USER; DROP OWNED BY $QI; $sql"
		fi
		;;
	mysql | mariadb)
		my_split "$n"
		db_ql mysql "$MU_N"
		a=$QL
		db_ql mysql "$MU_H"
		sql="DROP USER $a@$QL;"
		[[ $e == mariadb && -z $MU_H ]] && db_qi mysql "$MU_N" && sql="DROP ROLE $QI;"
		;;
	redis)
		db_qr "$n"
		db_show "$CI" "" "ACL DELUSER $QR"
		run_shown db_pipe_redis "$CI" "ACL DELUSER $QR"
		if ((RC == 0)); then term_close "$n dropped" "$GR"; else term_close "could not drop $n" "$RE"; fi
		return
		;;
	esac
	printf '\n'
	db_show "$CI" "$CURDB"
	if run_shown db_sql "$CI" "${CURDB:-${C_DB[$CI]}}" "$sql"; then
		term_close "$n dropped" "$GR"
	else
		term_close "could not drop $n" "$RE"
	fi
}

# --- Actions: users ----------------------------------------------------------------------
do_lock() { # t : lock / unlock a user
	((SHEET == 5)) || {
		not_here t "lock/unlock works on USERS"
		return
	}
	need_cur || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${U_NAME[$GI]} on=${U_LOGIN[$GI]} sql verb a
	if db_sys_user "$e" "$n" || [[ $n == "${C_CUSR[$CI]}" ]]; then
		toast "$n is built in or the account in use — not locked" "$YE"
		return
	fi
	case $e in
	postgres)
		db_qi postgres "$n"
		if ((on)); then sql="ALTER ROLE $QI NOLOGIN;" verb=locked; else sql="ALTER ROLE $QI LOGIN;" verb=unlocked; fi
		;;
	mysql | mariadb)
		my_split "$n"
		db_ql mysql "$MU_N"
		a=$QL
		db_ql mysql "$MU_H"
		term_open "Lock / unlock — $n"
		ask verb "  (l)ock or (u)nlock? " l
		if [[ $verb == [uU]* ]]; then sql="ALTER USER $a@$QL ACCOUNT UNLOCK;" verb=unlocked; else sql="ALTER USER $a@$QL ACCOUNT LOCK;" verb=locked; fi
		db_show "$CI" ""
		if run_shown db_sql "$CI" "" "$sql"; then term_close "$n $verb" "$GR"; else term_close "could not change $n" "$RE"; fi
		return
		;;
	redis)
		db_qr "$n"
		if ((on)); then sql="ACL SETUSER $QR off" verb=locked; else sql="ACL SETUSER $QR on" verb=unlocked; fi
		quick "changing ${n}…" "$n $verb" db_pipe_redis "$CI" "$sql"
		return
		;;
	esac
	quick "changing ${n}…" "$n $verb" db_sql_check "$CI" "${C_DB[$CI]}" "$sql"
}

db_sql_check() { # idx db sql : batch run for quick actions; rc 1 on an ERROR line
	db_qz "$1" "$2" "$3"
	local rc=$?
	printf '%s\n%s\n' "${QZ%Z}" "$QZE"
	((rc == 0)) && [[ $QZE != *ERROR* ]]
}

do_passwd() { # P
	((SHEET == 5)) || {
		not_here P "passwords are set on USERS"
		return
	}
	need_cur || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${U_NAME[$GI]} pw sql shown a
	term_open "Set password — $n on $CURN"
	db_read_pw pw "  new password: " || {
		term_close "cancelled"
		return
	}
	case $e in
	postgres)
		db_qi postgres "$n"
		db_ql postgres "$pw"
		sql="ALTER ROLE $QI PASSWORD $QL;"
		shown="ALTER ROLE $QI PASSWORD '***';"
		;;
	mysql | mariadb)
		my_split "$n"
		db_ql mysql "$MU_N"
		a=$QL
		db_ql mysql "$MU_H"
		local b=$QL
		db_ql mysql "$pw"
		sql="ALTER USER $a@$b IDENTIFIED BY $QL;"
		shown="ALTER USER $a@$b IDENTIFIED BY '***';"
		;;
	redis)
		db_qr "$n"
		db_show "$CI" "" "ACL SETUSER $QR resetpass >***"
		run_shown db_pipe_redis "$CI" "ACL SETUSER $QR resetpass >$pw"
		if ((RC == 0)); then term_close "password set for $n" "$GR"; else term_close "could not set it" "$RE"; fi
		return
		;;
	*)
		term_close "not available" "$YE"
		return
		;;
	esac
	printf '\n'
	db_show "$CI" "" "$shown"
	if run_shown db_sql "$CI" "${C_DB[$CI]}" "$sql"; then term_close "password set for $n" "$GR"; else term_close "could not set it" "$RE"; fi
}

# --- Actions: sessions -----------------------------------------------------------------------
do_kill() { # K : cancel the query; K again within 10 s ends the session
	((SHEET == 4)) || {
		not_here K "K works on SESSIONS"
		return
	}
	need_cur || return
	sel_gi || return
	action_busy && return
	local e=${C_ENG[$CI]} id u st born hard=0 sql
	ZK_CHK=""
	if zv_cur; then
		zv_kill_sql "$GI" 0 || return
		id=${Z_ID[$GI]} u=${Z_NAME[$GI]#* } st=${Z_AUX[$GI]} born=${Z_BORN[$GI]}
	else
		id=${X_ID[$GI]} u=${X_USER[$GI]} st=${X_STATE[$GI]} born=${X_BORN[$GI]:-}
	fi
	case $u in "system user" | event_scheduler | rdsadmin)
		toast "$u is a server thread — not touched" "$YE"
		return
		;;
	esac
	[[ $LASTK_ID == "$CURN:$id" ]] && ((SECONDS - LASTK_AT <= 10)) && hard=1
	LASTK_ID="$CURN:$id"
	LASTK_AT=$SECONDS
	[[ $e == redis ]] && hard=1
	# A cancel would be reported as done and change nothing.
	if ((! hard)) && [[ $st == "idle in t"* ]]; then
		toast "$id runs no query to cancel — K again within 10 s ends the session and rolls its transaction back" "$YE"
		return
	fi
	case $e in
	postgres)
		[[ $id =~ ^[0-9]+$ ]] || return
		if ((hard)); then sql="pg_terminate_backend"; else sql="pg_cancel_backend"; fi
		if zv_cur; then
			zv_kill_sql "$GI" "$hard" || return
			sql=$ZK_SQL
		elif [[ $born =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
			# The process number may belong to another session by now.
			sql="select $sql(pid) from pg_stat_activity where pid=$id and extract(epoch from backend_start)::text='$born';"
		else sql="select $sql($id);"; fi
		;;
	mysql | mariadb)
		[[ $id =~ ^[0-9]+$ ]] || return
		if ((hard)); then sql="KILL $id;"; else sql="KILL QUERY $id;"; fi
		;;
	redis)
		[[ $id =~ ^[0-9]+$ ]] || return
		quick "disconnecting client ${id}…" "client $id disconnected" db_pipe_redis "$CI" "CLIENT KILL ID $id"
		return
		;;
	*) return ;;
	esac
	if ((hard)); then
		quick "ending session ${id}…" "session $id ended" db_kill_job "$CI" "$sql" "${ZK_CHK:-}"
	else
		quick "cancelling the query of ${id}…" "query of $id cancelled — K again within 10 s ends the session" db_kill_job "$CI" "$sql" "${ZK_CHK:-}"
	fi
}

db_kill_job() { # idx sql [check-sql] -> rc 0 when the server says done
	if [[ -n ${3:-} ]]; then # mysql: is it still in the way? (postgres asks in the same statement)
		db_qz "$1" "" "$3"
		[[ $'\n'$QZ == *$'\n'B\|* ]] || {
			printf 'not done: it blocks nobody any more (or that could not be read)\n'
			return 1
		}
	fi
	db_qz "$1" "${C_DB[$1]}" "$2" || {
		printf '%s\n' "${QZE:-no answer}"
		return 1
	}
	[[ $QZE == *ERROR* ]] && {
		printf '%s\n' "$QZE"
		return 1
	}
	# pg_cancel/terminate_backend answer t or f (f: the session was gone).
	[[ $'\n'$QZ$'\n' == *$'\n'f$'\n'* ]] && {
		printf 'the session had already ended\n'
		return 1
	}
	[[ ${C_ENG[$1]} == postgres && $'\n'$QZ$'\n' != *$'\n't$'\n'* ]] && {
		printf 'not done: the session has ended, or blocks nobody any more\n'
		return 1
	}
	printf 'done\n'
	return 0
}

# --- Actions: dump, restore, maintenance ----------------------------------------------------
db_safe_file() {
	local s=${1//[^A-Za-z0-9._-]/_}
	SF=${s#.}
}

db_stamp() { # -> STAMP YYYYmmdd-HHMMSS (one date call, action path only)
	STAMP=$(date +%Y%m%d-%H%M%S 2>/dev/null)
	[[ -n $STAMP ]] || STAMP=$SECONDS
}

do_dump() { # [database] : D ; the argument comes from cli_verb
	local e scope="" db=${1:-} tbl="" sch="" dir f fmt=plain ext part rc a="" how
	if ((SHEET == 6)); then
		do_query_csv
		return
	fi
	sel_server || return
	e=${C_ENG[$CI]}
	if [[ $e == mongodb ]]; then
		mg_dump "$db"
		return
	fi
	case $SHEET in
	0) if [[ -n $db ]]; then scope=db; else scope=all; fi ;;
	1)
		sel_gi || return
		if ((GI >= SCH_BASE)); then
			scope=schema db=${N_DB[$((GI - SCH_BASE))]} sch=${N_NAME[$((GI - SCH_BASE))]}
		else
			scope=db db=${D_NAME[$GI]}
		fi
		;;
	2)
		sel_gi || return
		[[ $e == redis ]] && {
			toast "redis dumps the whole server — use D on SERVERS or DATABASES" "$YE"
			return
		}
		scope=table db=$CURDB tbl=$GI
		;;
	*)
		not_here D "dump works on servers, databases, schemas and tables"
		return
		;;
	esac
	[[ $e == redis ]] && scope=all
	term_open "Dump — ${C_NAME[$CI]}${db:+ / $db}${sch:+ / $sch}${tbl:+ / ${T_NAME[$tbl]}}"
	ask_opt dir "  save to folder " "$DB_DUMP_DIR"
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ -n $GATE ]] || mkdir -p -- "$dir" 2>/dev/null || {
		term_close "cannot create $dir" "$RE"
		return
	}
	db_safe_file "${C_NAME[$CI]}"
	f=$SF
	[[ -n $db ]] && db_safe_file "$db" && f+="-$SF"
	[[ -n $sch ]] && db_safe_file "$sch" && f+="-$SF"
	[[ -n $tbl ]] && db_safe_file "${T_NAME[$tbl]}" && f+="-$SF"
	db_stamp
	f+="-$STAMP"
	case $e in
	postgres)
		if [[ $scope == table ]]; then
			ask_opt a "  format: (c)ustom for pg_restore, (p)lain SQL.gz, cs(v) rows only " c
		elif [[ $scope != all ]]; then
			ask_opt a "  format: (c)ustom for pg_restore, (p)lain SQL.gz " c
		fi
		if [[ $scope != all ]]; then
			case $a in [pP]*) ;; [vV]*) if [[ $scope == table ]]; then fmt=csv; else fmt=custom; fi ;; *) fmt=custom ;; esac
		fi
		;;
	mysql | mariadb)
		if [[ $scope == table ]]; then
			ask a "  (s)ql.gz dump, or (t)ab-separated rows only " s
			[[ $a == [tT]* ]] && fmt=csv
		fi
		;;
	sqlite)
		if [[ $scope == table ]]; then
			ask a "  (b)ackup of the whole file, or (c)sv rows of this table " b
			[[ $a == [cC]* ]] && fmt=csv
		fi
		;;
	esac
	how=$e
	[[ $fmt == csv ]] && how=csv
	case $e:$fmt in
	postgres:custom) ext=dump ;;
	mysql:csv | mariadb:csv) ext=tsv ;;
	*:csv) ext=csv ;;
	redis:*) ext=rdb ;;
	sqlite:*) ext=sqlite ;;
	*) ext=sql.gz ;;
	esac
	f="$dir/$f.$ext"
	part="$f.part"
	printf '\n  %s→ %s%s\n\n' "$DI" "$f" "$R"
	db_room "$dir" "$scope" "$fmt" "$db" "$tbl" "$sch" || {
		RETURN_SCAN=none
		term_close "no dump made — there may not be enough room" "$YE"
		return
	}
	case $how in
	csv)
		# Rows only, with a header line: for spreadsheets and other tools.
		db_tbl_ref "$tbl"
		DB_SHOW="rows of $TR > $f"
		run_shown db_pipe_to "$part" raw db_csv_out "$CI" "$TR"
		;;
	postgres)
		local -a args=()
		if [[ $scope == all ]]; then
			DB_SHOW="pg_dumpall | gzip > $f"
			run_shown db_pipe_to "$part" gz db_tool "$CI" pg_dumpall
		else
			args=(pg_dump)
			[[ $fmt == custom ]] && args+=(-Fc)
			if [[ -n $tbl ]]; then
				db_tbl_ref "$tbl"
				args+=(-t "$TR")
			fi
			[[ -n $sch ]] && db_qi postgres "$sch" && args+=(-n "$QI")
			args+=(-d "$db")
			DB_SHOW="${args[*]} > $f"
			if [[ $fmt == custom ]]; then
				run_shown db_pipe_to "$part" raw db_tool "$CI" "${args[@]}"
			else
				run_shown db_pipe_to "$part" gz db_tool "$CI" "${args[@]}"
			fi
		fi
		;;
	mysql | mariadb)
		local -a args=(mysqldump --single-transaction --triggers)
		[[ $scope == table ]] || args+=(--routines --events)
		if [[ $scope == all ]]; then
			args+=(--all-databases)
		else
			db_my_part "$CI"
			args+=("${MYP[@]}" "$db")
			[[ -n $tbl ]] && args+=("${T_NAME[$tbl]}")
		fi
		if [[ $e == mysql ]] && db_gen_bad "$CI" "$db" "${tbl:+${T_NAME[$tbl]}}"; then
			printf '  %sThis mysqldump is the one of MariaDB. It writes the values of generated columns, and MySQL\n  refuses them: the dump could not be restored there. MySQL'"'"'s own mysqldump does it right.%s\n\n' "$YE" "$R"
			confirm_yes "  Dump anyway? [y/N] " || {
				RETURN_SCAN=none
				term_close "no dump made — install the client tools of MySQL" "$YE"
				return
			}
		fi
		DB_SHOW="${args[*]} | gzip > $f"
		run_shown db_pipe_to "$part" gz db_tool "$CI" "${args[@]}"
		;;
	redis)
		DB_SHOW="redis-cli --rdb $f"
		if db_is_docker "$CI"; then
			run_shown db_pipe_to "$part" raw dk exec -i "$OV" sh -c "$DB_SH_RDB"
		else
			run_shown db_rdb_to "$part"
		fi
		;;
	sqlite)
		case $part in *"'"*)
			term_close "the path holds a quote — pick another folder" "$YE"
			return
			;;
		esac
		DB_SHOW="sqlite3 ${C_HOST[$CI]} .backup $f"
		run_shown db_sqlite_to "$part"
		;;
	esac
	if ((GATE_HIT)); then
		RETURN_SCAN=none
		term_close
		return
	fi
	rc=$RC
	# mysql prints no header for an empty result: write the column names, so
	# an empty table exports as a header-only file instead of "failed".
	if ((rc == 0)) && [[ $how == csv && ! -s $part ]] && [[ $e == mysql || $e == mariadb ]]; then
		db_tsv_head "$CI" "$tbl" >"$part"
		[[ -s $part ]] && printf '  %sthe table is empty — header line only%s\n' "$DI" "$R"
	fi
	if ((rc == 0)) && [[ -s $part ]]; then
		mv -f -- "$part" "$f"
		db_human "$(wc -c <"$f" | tr -dc 0-9)"
		printf '  %s✔ %s (%s)%s\n' "$GR" "$f" "$HB" "$R"
		RETURN_SCAN=none
		term_close "dump saved: ${f##*/} ($HB)" "$GR"
	else
		rm -f -- "$part"
		RETURN_SCAN=none
		cli_done 1 # also when the command said 0 and wrote nothing
		term_close "dump failed — nothing kept" "$RE"
	fi
}

db_sqlite_to() { # file : as db_rdb_to
	db_private "$1" && db_client "$CI" "" x ".backup '$1'"
}

# Is there room for a dump? Its size is a guess: what the server uses (indexes and
# free space in its files included; a dump holds neither), half of it when the
# dump is compressed. So a small disk is a question, never a refusal, and what
# is not known is said and asks nothing.
db_room() { # folder scope format database table-index schema : 1 = stopped by the answer
	local i n="" gz=1 est how="" free MGN
	case ${C_ENG[$CI]}:$3 in *:csv | sqlite:* | redis:*) gz=0 ;; esac
	case $2 in
	table)
		n=${T_DATA[$5]:-}
		[[ ${C_ENG[$CI]} == sqlite && $3 != csv ]] && n=${C_SIZE[$CI]:-}
		;;
	schema) for ((i = 0; i < ${#N_NAME[@]}; i++)); do [[ ${N_DB[$i]} == "$4" && ${N_NAME[$i]} == "$6" ]] && n=${N_SIZE[$i]}; done ;;
	db)
		# Asked now: from the command line no list is loaded.
		if [[ ${C_ENG[$CI]} == mongodb ]]; then
			mg_size "$CI" "$4"
			n=$MGN ZQ="" gz=0 # its files are compressed already
		elif [[ ${C_ENG[$CI]} == postgres ]]; then
			db_ql postgres "$4"
			zq_pg "select 'N', pg_database_size(datname) from pg_database where datname=$QL;"
		else
			db_ql mysql "$4"
			zq_my "SELECT 'N', SUM(DATA_LENGTH+INDEX_LENGTH) FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL;"
		fi
		[[ -n $ZQ ]] && db_qz "$CI" "$([[ ${C_ENG[$CI]} == postgres ]] && printf '%s' "${C_DB[$CI]}")" "$ZQ" &&
			while IFS='|' read -r i est; do [[ $i == N ]] && n=$est; done <<<"$QZ"
		;;
	*) n=${C_SIZE[$CI]:-} ;;
	esac
	ut_free "$1"
	free=$BFREE
	if [[ ! $n =~ ^[0-9]{1,16}$ || ! $free =~ ^[0-9]{1,15}$ ]]; then
		[[ $n =~ ^[0-9]{1,16}$ ]] && n="the free space of $1" || n="how big this will be"
		printf '  %sroom: %s is not known, so this is not checked%s\n\n' "$DI" "$n" "$R"
		return 0
	fi
	db_human "$n"
	est="roughly $HB"
	((gz)) && db_human $((n / 2)) && est="roughly $HB" && n=$((n / 2)) && how=" (a guess: half of its size on the server)"
	db_human $((free * 1024))
	if ((n / 1024 < free)); then
		printf '  %sroom: %s needed%s, %s free%s\n\n' "$DI" "$est" "$how" "$HB" "$R"
		return 0
	fi
	printf '  %sThere may not be enough room: %s free in %s,%s\n  %s needed%s.\n  The need is an estimate: the dump can also come out much smaller. A dump that\n  fills the disk fails, and its part is removed again.\n\n' "$YE" "$HB" "$1" "$R" "$est" "$how"
	confirm_yes "  Dump anyway? [y/N] "
}

db_private() { # file : empty, and closed to others before the first byte (a dump can hold password hashes)
	rm -f -- "$1" && (umask 077 && : >"$1")
}

db_rdb_to() { # file : redis-cli makes the file itself
	db_private "$1" && db_client "$CI" 0 q --rdb "$1"
}

db_pipe_to() { # file raw|gz cmd... : cmd's stdout into file (gzipped when gz)
	local f=$1 how=$2 rc
	shift 2
	db_private "$f" || return 1
	if [[ $how == gz ]]; then
		set -o pipefail
		"$@" </dev/null | gzip -c >"$f"
		rc=$?
		set +o pipefail
	else
		"$@" </dev/null >"$f"
		rc=$?
	fi
	return $rc
}

do_restore() { # U : a dump file into a database (new or the selected one)
	need_cur || return
	if is_mongo; then
		mg_restore
		return
	fi
	local e=${C_ENG[$CI]} f target a kind new=0
	case $e in
	redis)
		toast "redis restores by replacing dump.rdb while the server is stopped — not done from here" "$YE"
		return
		;;
	sqlite)
		toast "sqlite: restore a .sql dump with e (shell) and .read, or copy the .sqlite backup" "$YE"
		return
		;;
	esac
	((SHEET == 1)) || {
		not_here U "restore works on DATABASES"
		return
	}
	sel_db || return
	term_open "Restore — $CURN"
	ask f "  dump file (.dump .sql .sql.gz) "
	[[ $f == "~/"* ]] && f="$HOME/${f#\~/}"
	f=${f#[\"\']}
	f=${f%[\"\']}
	[[ -r $f && -f $f ]] || {
		term_close "not a readable file: ${f:-nothing}" "$YE"
		return
	}
	case $f in
	*.dump | *.backup | *.pgdump) kind=custom ;;
	*.sql | *.sql.gz) kind=sql ;;
	*)
		term_close "unknown dump type (.dump, .sql or .sql.gz)" "$YE"
		return
		;;
	esac
	[[ $kind == custom && $e != postgres ]] && {
		term_close "a .dump file is a postgres custom dump" "$YE"
		return
	}
	ask a "  into (n)ew database or (s)elected ${D_NAME[$GI]} " n
	if [[ $a == [sS]* ]]; then
		target=${D_NAME[$GI]}
		if db_sys_db "$e" "$target"; then
			term_close "$target is a system database — not restored into" "$YE"
			return
		fi
		printf '  %sObjects in the dump replace or collide with what is in %s.%s\n' "$YE" "$target" "$R"
		db_typed database "$target" || {
			term_close "cancelled"
			return
		}
	else
		ask target "  new database name          "
		db_ok_name "$target" || {
			term_close "\"$target\" is not a plain identifier" "$YE"
			return
		}
		new=1
	fi
	printf '\n'
	if ((new)); then
		db_qi "$e" "$target"
		db_show "$CI" ""
		run_shown db_sql "$CI" "${C_DB[$CI]}" "CREATE DATABASE $QI;" || {
			term_close "could not create $target" "$RE"
			return
		}
	fi
	case $e:$kind in
	postgres:custom)
		DB_SHOW="pg_restore --no-owner --no-privileges -d $target < $f"
		run_shown db_feed_to "$f" db_tool "$CI" pg_restore --no-owner --no-privileges -d "$target"
		;;
	postgres:sql)
		DB_SHOW="psql -v ON_ERROR_STOP=1 -d $target < $f"
		run_shown db_feed_to "$f" db_tool "$CI" psql -X -q -v ON_ERROR_STOP=1 -d "$target"
		;;
	*)
		DB_SHOW="mysql $target < $f"
		DB_NOSAND=0
		[[ $e != mysql ]] || DB_NOSAND=1
		run_shown db_feed_to "$f" db_tool "$CI" mysql --default-character-set=utf8mb4 "$target"
		DB_NOSAND=0
		;;
	esac
	if ((RC == 0)); then term_close "restored into $target" "$GR"; else term_close "restore reported errors — check the output" "$RE"; fi
}

db_feed_to() { # file cmd... : the file (gunzipped) on cmd's stdin
	local f=$1 rc
	shift
	set -o pipefail
	if ((${DB_NOSAND:-0})); then
		# The first line of a MariaDB dump: MySQL's client stops at its "\-".
		db_feed "$f" | LC_ALL=C sed -e '1{' -e '/enable the sandbox mode/d' -e '}' | "$@"
	else db_feed "$f" | "$@"; fi
	rc=$?
	set +o pipefail
	return $rc
}

do_maint() { # x : vacuum / analyze / optimize
	need_cur || return
	local e=${C_ENG[$CI]} a sql db=$CURDB what
	case $SHEET in
	1)
		sel_db || return
		db=${D_NAME[$GI]}
		what="database $db"
		;;
	2)
		sel_gi || return
		db_tbl_ref "$GI"
		what="$TKW ${T_NAME[$GI]}"
		[[ $TK == VIEW ]] && {
			toast "a view holds no data to maintain" "$YE"
			return
		}
		;;
	3)
		do_reindex_obj
		return
		;;
	*)
		not_here x "maintenance works on databases, tables and indexes"
		return
		;;
	esac
	[[ $e == redis ]] && {
		toast "redis needs no vacuum" "$YE"
		return
	}
	term_open "Maintenance — $what"
	case $e in
	postgres)
		ask a "  (a)nalyze, (v)acuum + analyze, (f)ull vacuum (locks), (r)eindex " v
		local obj=""
		((SHEET == 2)) && obj=" $TR"
		case $a in
		a*) sql="ANALYZE VERBOSE$obj;" ;;
		f*)
			confirm_yes "  VACUUM FULL rewrites and locks ${obj:- every table}. Go on? [y/N] " || {
				term_close "cancelled"
				return
			}
			sql="VACUUM (FULL, ANALYZE, VERBOSE)$obj;"
			;;
		r*)
			if ((SHEET == 2)); then sql="REINDEX TABLE$obj;"; else
				db_qi postgres "$db"
				sql="REINDEX DATABASE $QI;"
			fi
			;;
		*) sql="VACUUM (ANALYZE, VERBOSE)$obj;" ;;
		esac
		;;
	mysql | mariadb)
		ask a "  (a)nalyze, (o)ptimize (rebuilds), (c)heck " a
		local op=ANALYZE
		case $a in o*) op=OPTIMIZE ;; c*) op=CHECK ;; esac
		if ((SHEET == 2)); then
			sql="$op TABLE $TR;"
		else
			db_ql mysql "$db"
			local t list="" q
			while IFS= read -r t; do
				t=${t%$'\r'}
				[[ -n $t ]] || continue
				db_qi mysql "$db"
				q=$QI
				db_qi mysql "$t"
				list+="${list:+, }$q.$QI"
			done < <(printf '%s\n' "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL AND TABLE_TYPE='BASE TABLE';" | db_q "$CI" "" 2>/dev/null)
			[[ -n $list ]] || {
				term_close "no tables in $db" "$YE"
				return
			}
			sql="$op TABLE $list;"
		fi
		db=""
		;;
	sqlite)
		ask a "  (v)acuum, (a)nalyze, (i)ntegrity check " v
		case $a in a*) sql="ANALYZE;" ;; i*) sql="PRAGMA integrity_check;" ;; *) sql="VACUUM;" ;; esac
		db=""
		;;
	esac
	printf '\n'
	db_show "$CI" "$db"
	if run_shown db_sql "$CI" "$db" "$sql"; then term_close "$what: done" "$GR"; else term_close "$what: failed" "$RE"; fi
}

# --- Schemas, objects, table rows ------------------------------------------------------
sch_reload() { # read the lists again when the loaded ones cannot answer the schema filter
	[[ $LOADED_SCH == "$CURSCH" ]] && return 0
	# Everything is loaded and nothing was cut off: build_list filters it.
	[[ -n $LOADED_SCH ]] || ((LIST_CAPPED)) || return 0
	action_busy || start_scan "" det
}

do_more() { # + : read twice as many rows for the lists that were cut off
	if (((SHEET == 2 && ! CAP_T) || (SHEET == 3 && ! CAP_O))); then
		toast "the whole list is loaded" "$MU"
		return
	fi
	((SHEET == 2 || SHEET == 3)) || {
		not_here + "load more works on TABLES and OBJECTS"
		return
	}
	need_cur || return
	action_busy && return
	[[ -z $JOB ]] || {
		toast "wait — ${BUSY_MSG:-still reading}" "$YE"
		return
	}
	LIST_CAP=$((LIST_CAP * 2))
	start_scan "up to $LIST_CAP rows a list are loaded" det
}

do_schema() { # S : the next schema, after the last one every schema again
	((SHEET == 2 || SHEET == 3)) || {
		not_here S "the schema filter works on TABLES and OBJECTS"
		return
	}
	need_cur || return
	case ${C_ENG[$CI]} in
	postgres) ;;
	mysql | mariadb)
		toast "mysql: a schema is a database — pick one on DATABASES" "$YE"
		return
		;;
	*)
		toast "${C_ENG[$CI]} has no schemas" "$YE"
		return
		;;
	esac
	# Only the current database's schemas cycle; another database's
	# schemas of the same name must not become the filter.
	local j next="" started=0 any=0
	[[ -z $CURSCH ]] && started=1
	for ((j = 0; j < ${#N_NAME[@]}; j++)); do
		[[ ${N_DB[$j]} == "$CURDB" ]] || continue
		any=1
		if ((started)); then
			next=${N_NAME[$j]}
			break
		fi
		[[ ${N_NAME[$j]} == "$CURSCH" ]] && started=1
	done
	((any)) || {
		toast "no schemas read yet — press r" "$YE"
		return
	}
	CURSCH=$next
	SEL=0
	OFF=0
	build_list
	toast "schema: ${CURSCH:-all}" "$MU"
	sch_reload
}

do_kind() { # f : the next object kind that exists here, then all again
	((SHEET == 3)) || {
		not_here f "the kind filter works on OBJECTS"
		return
	}
	local k j have=" " next="" seen=0
	for ((j = 0; j < ${#O_KIND[@]}; j++)); do
		[[ $have == *" ${O_KIND[$j]} "* ]] || have+="${O_KIND[$j]} "
	done
	for k in i f p a t s e; do
		[[ $have == *" $k "* ]] || continue
		if [[ -z $OKIND ]] || ((seen)); then
			next=$k
			break
		fi
		[[ $k == "$OKIND" ]] && seen=1
	done
	OKIND=$next
	SEL=0
	OFF=0
	build_list
	db_kind_word "$OKIND"
	toast "showing: $KWP" "$MU"
}

db_count_job() { # idx db sql -> the answer rows (C|n)
	db_qz "$1" "$2" "$3"
	printf '%s\n' "$QZ"
}

do_count() { # c : the exact row count of the selected table, in the background
	((SHEET == 2)) || {
		not_here c "count works on TABLES"
		return
	}
	need_cur || return
	sel_gi || return
	if is_redis; then
		toast "a key has no rows — v shows its value" "$YE"
		return
	fi
	action_busy && return
	[[ -z $JOB ]] || {
		toast "wait — ${BUSY_MSG:-still reading}" "$YE"
		return
	}
	local db=$CURDB
	[[ ${C_ENG[$CI]} == m[os]* || ${C_ENG[$CI]} == postgres ]] || db=""
	db_tbl_ref "$GI"
	CNT_FOR=$GI
	CNT_NAME=${T_NAME[$GI]}
	BUSY_MSG="counting ${CNT_NAME}…"
	JOB=count
	toast "" ""
	local -a j=(db_count_job "$CI" "$db" "SELECT 'C', count(*) FROM $TR;")
	case ${C_ENG[$CI]} in
	mongodb) j=(mg_count_job "$CI" "$db" "$CNT_NAME") ;;
	mssql) j=(ms_count_job "$CI" "$db" "$TR") ;;
	esac
	bg_start "${j[@]}" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

# --- Queries: the QUERIES sheet and R ------------------------------------------------
# queries.conf (git-ignored, 0600) holds saved queries (s) and the recent
# history (h, newest first, Q_HIST entries), one per line, `|`-separated:
#   kind | engine | server | db | when | secs | rc | result | name | query
# The query is the last field (it may hold `|`); a newline is `\n`, a
# backslash `\\`. A statement that looks like it carries a secret
# (q_secret) is never written to it.
q_enc() { # var text : text for the file (one line)
	local s=${2//$'\r'/}
	s=${s//$'\x01'/}
	s=${s//\\/\\\\}
	printf -v "$1" '%s' "${s//$'\n'/\\n}"
}

q_dec() { # var text : back from the file
	local s=${2//\\\\/$'\x01'}
	s=${s//\\n/$'\n'}
	printf -v "$1" '%s' "${s//$'\x01'/\\}"
}

q_load() { # DB_QUERIES -> Q_* arrays (saved first, then history newest first)
	local line k e s d at sec rc res nm sql
	Q_KIND=() Q_ENG=() Q_SRV=() Q_DB=() Q_AT=() Q_SECS=() Q_RC=() Q_RES=() Q_NAME=() Q_SQL=()
	[[ -r $DB_QUERIES ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in [sh]\|*) ;; *) continue ;; esac
		IFS='|' read -r k e s d at sec rc res nm _ <<<"$line"
		sql=$line
		for _ in 1 2 3 4 5 6 7 8 9; do sql=${sql#*|}; done
		[[ -n $sql ]] || continue
		q_dec sql "$sql"
		Q_KIND+=("$k") Q_ENG+=("$e") Q_SRV+=("$s") Q_DB+=("$d") Q_AT+=("$at")
		Q_SECS+=("$sec") Q_RC+=("$rc") Q_RES+=("$res") Q_NAME+=("$nm") Q_SQL+=("$sql")
	done <"$DB_QUERIES"
}

q_line() { # index -> one line of the file on stdout
	local x
	q_enc x "${Q_SQL[$1]}"
	printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${Q_KIND[$1]}" "${Q_ENG[$1]}" "${Q_SRV[$1]//|/!}" \
		"${Q_DB[$1]//|/!}" "${Q_AT[$1]}" "${Q_SECS[$1]}" "${Q_RC[$1]}" "${Q_RES[$1]//|/!}" "${Q_NAME[$1]}" "$x"
}

q_write() { # [skip-index] [new history line] : the file again, then the arrays from it
	local f=$DB_QUERIES tmp="$DB_QUERIES.tmp.$$" i n=0 skip=${1:--1} new=${2:-} ns="" nv="" nd=""
	if [[ -n $new ]]; then # the same query on the same database moves to the top
		IFS='|' read -r _ _ ns nd _ _ _ _ _ nv <<<"$new"
		q_dec nv "$nv"
	fi
	if (
		umask 077
		{
			printf '%s\n' "# Database Manager queries (tools/db): saved (s), then recent (h), newest first." \
				"# kind|engine|server|db|when|secs|rc|result|name|query  (\\n = a newline)"
			for ((i = 0; i < ${#Q_KIND[@]}; i++)); do
				[[ ${Q_KIND[$i]} == s ]] && ((i != skip)) && q_line "$i"
			done
			[[ -n $new ]] && printf '%s\n' "$new" && n=1
			for ((i = 0; i < ${#Q_KIND[@]} && n < Q_HIST; i++)); do
				[[ ${Q_KIND[$i]} == h ]] && ((i != skip)) || continue
				[[ -n $new && ${Q_SQL[$i]} == "$nv" && ${Q_SRV[$i]} == "$ns" && ${Q_DB[$i]} == "$nd" ]] && continue
				q_line "$i"
				n=$((n + 1))
			done
		} >"$tmp"
	) && mv -f -- "$tmp" "$f"; then
		q_load
		return 0
	fi
	rm -f -- "$tmp"
	return 1
}

q_secret() { # query : 0 when it looks like it carries a password or key
	local r=1 nc=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	case $1 in *password* | *identified* | *requirepass* | *masterauth* | *"pwd"* | *"acl setuser"* | *secret* | *"pgp_sym"* | \
		*auth2* | *aes_encrypt* | *aes_decrypt* | *des_encrypt* | *"encrypt("* | *"crypt("*) r=0 ;; esac
	[[ $1 =~ (^|[[:space:]\;])auth[[:space:]] ]] && r=0
	[[ $1 =~ ://[^/[:space:]@:]+:[^/[:space:]@]+@ ]] && r=0 # a URI with user:password@
	((nc)) && shopt -u nocasematch
	return $r
}

# The query split into statements by one left-to-right scan that knows
# strings ('…', "…", `…` on MySQL, $tag$…$tag$ on Postgres) and comments
# (--, # on MySQL, /* */): a ";" or a "--" inside a string is text. A
# backslash command anywhere on a line (psql \gexec, \!, mysql \!) and a
# SQLite dot command at a statement's start are statements of their own.
q_part() { # text meta(0/1) : one statement into QP / QPM, blanks collapsed (by word splitting: fast)
	local t IFS=$' \t\n' nf=0
	local -a w
	[[ $- == *f* ]] || nf=1
	set -f
	w=($1)
	((nf)) && set +f
	t="${w[*]}"
	[[ -n $t ]] || return 0
	QP+=("$t")
	QPM+=("$2")
}

Q_PIECE=256
q_pieces() { # line -> QPC : the line in pieces of about Q_PIECE bytes, each cut after a blank
	local ln=$1 n=${#1} p=0 t u
	QPC=()
	while ((n - p > Q_PIECE)); do
		t=${ln:p:Q_PIECE}
		if [[ $t == *[[:space:]]* ]]; then
			u=${t%[[:space:]]*}
			t=${t:0:${#u}+1}
		else # no blank yet: up to and including the next one
			u=${ln:p+Q_PIECE}
			u=${u%%[[:space:]]*}
			t+=$u
			t+=${ln:p+${#t}:1}
		fi
		QPC+=("$t")
		p=$((p + ${#t}))
	done
	QPC+=("${ln:p}")
}

q_sf() { # meta : q_split's statement is complete
	local IFS=
	SA[${#SA[@]}]=$ps
	q_part "${SA[*]}" "$1"
	SA=() sb=0 ps=""
}

q_split() { # engine query -> QP (statements), QPM (1 = a meta command), QPEND (1 = the last one has no terminator)
	# The statement is kept as one string per piece (ps, then SA; sb = not
	# blank) and joined once: appending to one long string copies it whole
	# each time, and bash 3.2 walks the array on every append.
	# One line at a time, ordinary text taken in chunks up to the next
	# character that can matter; an open string, dollar quote or /* comment
	# (q) carries over to the next line. Copying the rest of the whole text
	# per step made a 2,000-line query take minutes.
	# Bytes, not characters (LC_ALL=C): every character that matters is
	# ASCII, and multibyte offsets made each step count from the start.
	local LC_ALL=C e=$1 s=$2 c t w my=0 pg=0 bs=0 q="" k nf=0 pi pc sb=0 ps="" cd=0 IFS
	local -a L SA=()
	[[ $e == "$QS_ENG" && $s == "$QS_KEY" ]] && return 0
	QS_ENG=$e QS_KEY=$s
	QP=() QPM=() QPEND=0
	case $e in mysql | mariadb) my=1 ;; postgres) pg=1 ;; esac
	[[ $- == *f* ]] || nf=1
	set -f
	IFS=$'\n'
	L=($s)
	IFS=$' \t\n'
	QPLAST=${L[${#L[@]} - 1]:-}
	((nf)) && set +f
	for ((k = 0; k < ${#L[@]}; k++)); do
		# A long line goes in pieces of about Q_PIECE bytes, each ending after a
		# blank (no token spans one): every step copies the rest of its piece.
		pc=0
		q_pieces "${L[k]}"
		for ((pi = 0; pi < ${#QPC[@]}; pi++)); do
			s=${QPC[pi]}
			((pi == ${#QPC[@]} - 1)) && s+=$'\n' && pc=1
			[[ $q == '--' ]] && {
				((pc)) && q=""
				continue
			}
			while [[ -n $s ]]; do
				if [[ $q == '*/' ]] && ((pg)); then # Postgres block comments nest (cd = depth)
					while [[ -n $s ]]; do
						t=${s%%[/*]*}
						s=${s:${#t}}
						[[ -n $s ]] || break
						if [[ ${s:0:2} == '/*' ]]; then
							cd=$((cd + 1))
							s=${s:2}
						elif [[ ${s:0:2} == '*/' ]]; then
							s=${s:2}
							cd=$((cd - 1))
							if ((cd == 0)); then
								q=""
								break
							fi
						else
							s=${s:1}
						fi
					done
					continue
				elif [[ $q == '*/' ]]; then # inside a block comment
					if [[ $s == *'*/'* ]]; then
						s=${s#*'*/'}
						q=""
					else
						s=""
					fi
					continue
				elif ((${#q} > 1)); then # inside a dollar quote: ends at its own tag
					if [[ $s == *"$q"* ]]; then
						t=${s%%"$q"*}
						ps+=$t$q sb=1
						s=${s:$((${#t} + ${#q}))}
						q=""
					else
						ps+=$s sb=1
						s=""
					fi
					continue
				elif [[ -n $q ]]; then # inside a string
					if ((bs)); then t=${s%%[$q\\]*}; else t=${s%%"$q"*}; fi
					ps+=$t sb=1
					s=${s:${#t}}
					[[ -n $s ]] || continue
					if [[ ${s:0:1} == '\' ]]; then
						ps+=${s:0:2} sb=1
						s=${s:2}
					elif [[ ${s:1:1} == "$q" ]]; then # a doubled quote stays inside
						ps+=$q$q sb=1
						s=${s:2}
					else
						ps+=$q sb=1
						s=${s:1}
						q=""
					fi
					continue
				fi
				if ((my)); then
					t=${s%%[\'\"\`\;\\#/-]*}
				elif ((pg)); then
					t=${s%%[\'\"\$\;\\/-]*}
				else
					t=${s%%[\'\"\;./-]*}
				fi
				ps+=$t
				[[ $t == *[![:space:]]* ]] && sb=1
				s=${s:${#t}}
				[[ -n $s ]] || break
				c=${s:0:1}
				case $c in
				"'" | '"' | '`')
					# Backslash escapes: MySQL strings, Postgres E'…' strings.
					bs=0
					((my)) && [[ $c != '`' ]] && bs=1
					((pg)) && [[ $c == "'" && $t =~ (^|[^A-Za-z0-9_])[Ee]$ ]] && bs=1
					q=$c
					ps+=$c sb=1
					s=${s:1}
					;;
				'$')
					if [[ $s =~ ^\$[A-Za-z_]*\$ ]]; then
						q=${BASH_REMATCH[0]}
						ps+=$q sb=1
						s=${s:${#q}}
					else
						ps+=$c sb=1
						s=${s:1}
					fi
					;;
				'-' | '#')
					if [[ $c == '#' || ${s:1:1} == - ]]; then # a comment to the line's end
						ps+=" "
						s=""
						((pc)) || q='--'
					else
						ps+=$c sb=1
						s=${s:1}
					fi
					;;
				/)
					if [[ ${s:1:1} == '*' ]]; then
						q='*/' cd=1
						ps+=" "
						s=${s:2}
					else
						ps+=$c sb=1
						s=${s:1}
					fi
					;;
				';')
					q_sf 0
					s=${s:1}
					;;
				'\')
					# One backslash command, up to the line's end or the next
					# backslash (psql runs "\echo a \! cmd" as two commands).
					t=${s%%$'\n'*}
					w=${t:1}
					t="\\${w%%\\*}"
					w=${t%"${t##*[![:space:]]}"}
					if ((my)) && [[ $t == '\G'* || $t == '\g'* ]]; then
						q_sf 0 # a terminator
						s=${s:2}
					elif ((pg)) && [[ $w == '\g' || $w == '\gx' ]]; then
						q_sf 0
						s=${s:${#t}}
					else
						q_sf 0
						q_part "$t" 1
						s=${s:${#t}}
					fi
					;;
				.)
					if ((! sb)); then # sqlite: a dot command at a statement's start
						t=${s%%$'\n'*}
						q_part "$t" 1
						s=${s:${#t}}
					else
						ps+=$c sb=1
						s=${s:1}
					fi
					;;
				*)
					ps+=$c sb=1
					s=${s:1}
					;;
				esac
			done
			SA[${#SA[@]}]=$ps
			ps=""
		done
	done
	((sb)) && QPEND=1
	q_sf 0
	return 0
}
QS_ENG="" QS_KEY="" QPLAST=""

q_fix() { # engine query -> QF : without blank edges; an SQL query that does not end its last statement gets ";" on a line of its own
	local s=$2
	s=${s//$'\r'/}
	s=${s#"${s%%[![:space:]]*}"}
	s=${s%"${s##*[![:space:]]}"}
	QF=$s
	[[ $1 == mongodb ]] && while [[ $QF == *[\;[:space:]] ]]; do QF=${QF%?}; done
	[[ -n $s && $1 != redis && $1 != mongodb ]] || return 0
	q_split "$1" "$s"
	((QPEND)) || return 0
	# After a comment on the last line it goes on a line of its own (the
	# last line from q_split: "##*<newline>" is quadratic on a long one).
	case $QPLAST in *--* | *"#"* | *"/*"*) QF+=$'\n;' ;; *) QF+=";" ;; esac
	QS_KEY=$QF QPEND=0 # the same statements, now ended: q_class needs no second scan
	return 0
}

# What a query does: read (runs at once), write (asks y/n) or danger (asks
# for the typed name). It only decides how much to ask; read-only mode (W)
# adds the guard the server keeps.
Q_SIDE='(pg_terminate_backend|pg_cancel_backend|setval|nextval|pg_reload_conf|lo_[a-z]+|dblink|pg_drop_|pg_create_|pg_replication_|pg_switch_wal|pg_promote|pg_rotate|set_config|pg_advisory|pg_file_|pg_write|writefile|load_extension|read write|read_only|query_only)'
q_stmt() { # engine statement -> QS read|write|danger
	local e=$1 st=$2 w rest r
	st=${st#"${st%%[!( ]*}"}
	w=${st%%[[:space:](]*}
	rest=${st#"$w"}
	rest=" ${rest#"${rest%%[![:space:]]*}"} "
	QS=write
	case $w in
	select | values | table | show | describe | desc | explain | with | pragma | use | begin | start | commit | rollback | \
		savepoint | release | end | listen | unlisten | fetch | close | checksum | help | set)
		QS=read
		case $w in
		select) [[ $rest == *" into "* ]] && QS=write ;;
		with)
			if [[ $rest =~ [[:space:]\(](insert|update|delete|merge|truncate)[[:space:]] ]]; then
				QS=write
				[[ $rest =~ [[:space:]\(](delete|update)[[:space:]] && $rest != *" where "* ]] && QS=danger
			fi
			;;
		explain)
			if [[ $rest =~ [[:space:]\(,](analyze|analyse)[[:space:],\)] ]]; then
				# EXPLAIN ANALYZE runs the statement: judge that statement.
				r=$rest
				r=${r#"${r%%[![:space:]]*}"}
				[[ $r == "("* ]] && r=${r#*)}
				r=${r#"${r%%[![:space:]]*}"}
				while [[ $r =~ ^(analyze|analyse|verbose)[[:space:]] ]]; do
					r=${r#*[[:space:]]}
					r=${r#"${r%%[![:space:]]*}"}
				done
				q_stmt "$e" "$r"
				return 0
			fi
			;;
		pragma)
			[[ $rest == *=* || $rest == *"("* ]] && QS=write
			case $rest in
			" table_info"* | " table_xinfo"* | " table_list"* | " index_list"* | " index_info"* | " index_xinfo"* | \
				" foreign_key_list"* | " foreign_key_check"* | " integrity_check"* | " quick_check"* | " database_list"*) QS=read ;;
			esac
			;;
		set) [[ $rest == *" global "* || $rest == *" persist"* || $rest == *"@@global"* || $rest == *" role "* || $rest == *" session authorization "* ]] && QS=write ;;
		esac
		# Functions with side effects, and anything that would undo read-only mode.
		[[ $QS == read && $rest =~ $Q_SIDE ]] && QS=write
		;;
	drop | truncate) QS=danger ;;
	delete | update) [[ $rest == *" where "* ]] || QS=danger ;;
	alter) [[ $rest == *" drop "* ]] && QS=danger ;;
	system) QS=danger ;;
	esac
	return 0
}

q_meta() { # engine command -> QS : a psql / mysql backslash command or a sqlite dot command
	local w=${2%%[[:space:]]*} a
	a=${2#"$w"}
	a=${a//[[:space:]]/}
	QS=write
	case $w in
	'\!' | '\gexec' | .shell | .system) QS=danger ;;
	'\lo'*) ;;
	'\s') [[ -z $a ]] && QS=read ;;
	'\d'* | '\l' | '\l+' | '\list' | '\list+' | '\x' | '\timing' | '\conninfo' | '\pset' | '\?' | '\h' | '\help' | '\encoding' | '\sf'* | '\sv'* | '\echo' | '\status') QS=read ;;
	.tables | .schema | .indexes | .indices | .databases | .dbinfo | .fullschema | .stats | .show | .help | .mode | .headers | \
		.header | .width | .nullvalue | .print | .timer | .changes | .eqp | .explain | .separator | .dump | .lint) QS=read ;;
	esac
	# \c / \connect reconnect (and drop read-only mode): writes, as above.
	# \g, \o, \w … to "|command" run a shell command.
	[[ $a == '|'* ]] && QS=danger
	return 0
}

q_class() { # engine query -> QCL read|write|danger, QWHY (the first statement past read), QN (statements)
	local e=$1 line w rest c nc=0 k
	QCL=read QWHY="" QN=0
	case $e in
	mongodb)
		mg_q_class "$2"
		return 0
		;;
	mssql)
		ms_q_class "$2"
		return 0
		;;
	esac
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	if [[ $e == redis ]]; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			line=${line#"${line%%[![:space:]]*}"}
			[[ -n $line ]] || continue
			QN=$((QN + 1))
			w=${line%%[[:space:]]*}
			rest=${line#"$w"}
			rest=${rest#"${rest%%[![:space:]]*}"}
			rest=${rest%%[[:space:]]*}
			c=write
			case $w in
			get | mget | exists | type | ttl | pttl | strlen | getrange | hget | hmget | hgetall | hkeys | hvals | hlen | hexists | \
				hstrlen | lrange | llen | lindex | smembers | scard | sismember | smismember | srandmember | sinter | sunion | sdiff | \
				zrange | zrangebyscore | zrevrange | zrevrangebyscore | zcard | zscore | zrank | zrevrank | zcount | zlexcount | \
				xrange | xrevrange | xlen | xinfo | xpending | scan | sscan | hscan | zscan | keys | randomkey | dbsize | info | ping | \
				echo | time | lastsave | role | command | object | bitcount | bitpos | getbit | pfcount | geopos | geodist | \
				geosearch | georadius_ro | dump | lpos | json.get | ft.search | ft.info) c=read ;;
			config) [[ $rest == get ]] && c=read ;;
			client) case $rest in list | info | getname | id) c=read ;; esac ;;
			acl) case $rest in whoami | list | users | cat | getuser | log) c=read ;; esac ;;
			memory) case $rest in usage | stats | doctor) c=read ;; esac ;;
			slowlog) case $rest in get | len) c=read ;; esac ;;
			function) [[ $rest == list ]] && c=read ;;
			flushall | flushdb | shutdown | debug | swapdb | replicaof | slaveof) c=danger ;;
			script) [[ $rest == flush ]] && c=danger ;;
			esac
			# A script (EVAL, FCALL, FUNCTION LOAD) that flushes is as bad as FLUSHALL.
			[[ $line == *flushall* || $line == *flushdb* ]] && c=danger
			q_rank "$c" "$line"
		done <<<"$2"
		((nc)) && shopt -u nocasematch
		return 0
	fi
	q_split "$e" "$2"
	for ((k = 0; k < ${#QP[@]}; k++)); do
		QN=$((QN + 1))
		if ((QPM[k])); then q_meta "$e" "${QP[$k]}"; else q_stmt "$e" "${QP[$k]}"; fi
		q_rank "$QS" "${QP[$k]}"
	done
	((nc)) && shopt -u nocasematch
	return 0
}

q_rank() { # class statement : raise QCL, keep the first statement that did
	local t
	case $QCL:$1 in
	read:write | read:danger | write:danger)
		QCL=$1
		t=${2:0:100}
		ctl_clean t "${t//[[:space:]]/ }"
		((${#t} > 70)) && t="${t:0:69}…"
		QWHY=$t
		;;
	esac
}

Q_SAFE=""
q_sqlite_safe() { # : sqlite3 has -safe (3.37+); asked once
	if [[ -z $Q_SAFE ]]; then
		Q_SAFE=0
		sqlite3 -safe :memory: "select 1" >/dev/null 2>&1 && Q_SAFE=1
	fi
	((Q_SAFE))
}

q_exec() { # idx db query out-file [guard] : the statements as written; output (filtered) into the file
	# guard 1 = the server refuses writes (default: read-only mode)
	# -> QRC, QSEEN (1 = the end marker came back), QSUM (short result), QERR, QLAST
	case ${C_ENG[$1]} in
	mongodb)
		mg_q_exec "$1" "$2" "$3" "$4"
		return
		;;
	mssql)
		ms_q_exec "$1" "$2" "$3" "$4" "${5:-$DB_READONLY}"
		return
		;;
	esac
	local i=$1 e=${C_ENG[$1]} g=${5:-$DB_READONLY} pre="" end="" raw="$4.raw" skip=0 bye=0 tok="__DBQ_END_${RANDOM}${RANDOM}__"
	local -a a=()
	case $e in
	postgres)
		end="\\echo $tok"
		((g)) && pre=$'\\set QUIET on\nSET default_transaction_read_only = on;\n\\set QUIET off'
		a=(s -P "null=(null)")
		;;
	mysql | mariadb)
		end="SELECT '$tok' AS done;"
		((g)) && pre="SET SESSION TRANSACTION READ ONLY;" skip=1
		a=(t -vv) bye=1
		;;
	sqlite)
		# One line for what changed, then the marker (a failed statement stops before both).
		end=$'.headers off\n.mode list\nSELECT \'rows changed: \' || total_changes() WHERE total_changes() > 0;\n.print '"$tok"
		pre='.nullvalue (null)'
		a=(s)
		if ((g)); then
			pre+=$'\nPRAGMA query_only = ON;'
			# -safe also stops writefile(), load_extension() and ATTACH.
			q_sqlite_safe && a+=(-safe)
		fi
		;;
	redis)
		end="ECHO $tok"
		a=(s --no-raw)
		;;
	esac
	{
		[[ -n $pre ]] && printf '%s\n' "$pre"
		printf '%s\n%s\n' "$3" "$end"
	} | if ((DB_QTMO > 0)); then
		ut_tmo "$DB_QTMO" db_client "$i" "$2" "${a[@]}"
	else
		db_client "$i" "$2" "${a[@]}"
	fi >"$raw" 2>&1
	QRC=$?
	# The end marker (and mysql's echo of it) goes; the summary comes along.
	LC_ALL=C awk -v M="$4.m" -v SKIP="$skip" -v BYE="$bye" -v T="$tok" '
		function out(s) {
			print s
			if (err == "" && s ~ /^(psql:.*)?(ERROR|FATAL):|^ERROR [0-9]|^(Parse|Runtime) error|^Error:|^line [0-9]+: |^\(error\)|^ERR /) err = s
			if (s ~ /^\([0-9]+ rows?\)$/ || s ~ /rows? in set|^Empty set|^Query OK|^rows changed: / || \
				s ~ /^(INSERT|UPDATE|DELETE|MERGE|SELECT|COPY|CREATE|DROP|ALTER|TRUNCATE|GRANT|REVOKE|VACUUM|ANALYZE|COMMENT|REINDEX|CALL|DO|REFRESH|CLUSTER)( [0-9 ]+| [A-Z ]+)?$/) sum = s
			if (s !~ /^[ \t]*$/) last = s
		}
		{ sub(/\r$/, "") }
		seen { next }
		SKIP == 1 && !/^ERROR/ {
			if ($0 ~ /^-+$/ && ++sd > 2) SKIP = 0 # no "Query OK": the SET said nothing
			else { if ($0 ~ /^Query OK/) SKIP = 2; next }
		}
		SKIP == 2 { SKIP = 0; if ($0 ~ /^[ \t]*$/) next }
		index($0, T) { seen = 1; nh = 0; next }
		BYE && /^Bye$/ { next } # mysql -vv signs off after an error
		/^[ \t]*$/ || /^-+$/ { held[++nh] = $0; next }
		{ for (k = 1; k <= nh; k++) out(held[k]); nh = 0; out($0) }
		END {
			if (!seen) for (k = 1; k <= nh; k++) if (held[k] !~ /^[ \t]*$/) out(held[k])
			print seen + 0 > M; print sum > M; print err > M; print last > M
		}' "$raw" >"$4"
	QSEEN=0 QSUM="" QERR="" QLAST=""
	[[ -r $4.m ]] && {
		read -r QSEEN
		IFS= read -r QSUM
		IFS= read -r QERR
		IFS= read -r QLAST
	} <"$4.m"
	rm -f -- "$raw" "$4.m"
}

q_ro_refused() { # engine error : the server refused a write under the read-only guard
	case $1:$2 in
	postgres:*"read-only transaction"* | mysql:*"READ ONLY transaction"* | mariadb:*"READ ONLY transaction"*) return 0 ;;
	sqlite:*"readonly database"* | sqlite:*"not authorized"* | sqlite:*"safe mode"*) return 0 ;;
	esac
	return 1
}

q_target() { # the server and database a query runs on -> CI, QDB (client argument), QDBN (shown)
	local db=""
	sel_server || return 1
	pl_is "${C_ENG[$CI]}" && {
		toast "a pooler's console takes no queries from here — e opens it" "$YE"
		return 1
	}
	if ((SHEET == 0)); then db=${C_DB[$CI]:-${C_CDB[$CI]}}; else db=$CURDB; fi
	((SHEET == 1)) && sel_gi && ((GI < SCH_BASE)) && db=${D_NAME[$GI]}
	QDBN=$db QDB=$db
	case ${C_ENG[$CI]} in
	redis)
		QDB=${db#db}
		QDB=${QDB:-0}
		QDBN=db$QDB
		;;
	sqlite) QDB="" QDBN=${C_HOST[$CI]##*/} ;;
	esac
	return 0
}

q_editor() { # [text] : the query in the editor -> QE_SQL; 1 when it came back empty
	local f="$BG_DIR/query.sql" line out="" hd="-- db tool: write the query, save and quit to run it (left empty: nothing runs)"
	if [[ -n ${1:-} ]]; then
		printf '%s\n%s\n' "$hd" "$1" >"$f" || return 1
	else
		printf '%s\n' "$hd" >"$f" || return 1
	fi
	GATE_READ=1 edit_file "$f"
	if (($? == 2)); then
		rm -f -- "$f"
		return 1
	fi
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == "$hd" ]] && continue
		out+="$line"$'\n'
	done <"$f"
	rm -f -- "$f"
	out=${out%"${out##*[![:space:]]}"}
	[[ -n ${out//[[:space:]]/} ]] || return 1
	QE_SQL=$out
}

q_preview() { # query : its first lines, dim, on the action screen
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n > 12)) && continue
		ctl_clean l "${l%$'\r'}"
		printf '  %s%s%s\n' "$DI" "${l:0:COLS-4}" "$R"
	done <<<"$1"
	((n > 12)) && printf '  %s… %s lines in all%s\n' "$DI" "$n" "$R"
	printf '\n'
}

q_dur() { # micro-seconds or "" , seconds -> QD: 0.42s / 12s
	if [[ -n $1 ]]; then
		local ms=$(($1 / 1000))
		if ((ms < 10000)); then
			printf -v QD '%d.%02ds' $((ms / 1000)) $((ms % 1000 / 10))
		else
			QD="$((ms / 1000))s"
		fi
	else
		QD="${2}s"
	fi
}

q_run() { # query : guard, run, show and remember it (on the open action screen; CI, QDB set)
	local e=${C_ENG[$CI]} f t0="" t1="" s0 res col tgt line srch=0 QTGT="" QFE=""
	sr_is "$e" && srch=1
	if ((srch)); then sr_q_fix "$1"; else q_fix "$e" "$1"; fi
	local sql=$QF
	[[ -n $sql ]] || {
		term_close "${QFE:-nothing to run}" "${QFE:+$YE}"
		return 1
	}
	if ((srch)); then sr_q_class "$e" "$sql"; else q_class "$e" "$sql"; fi
	local ro=""
	((DB_READONLY)) && ro="  · read-only"
	printf '  %s%s%s%s%s%s\n\n' "$B" "${C_NAME[$CI]}${QDBN:+ / $QDBN}" "$R" "$DI" "$ro" "$R"
	q_preview "$sql"
	if ((DB_READONLY)) && [[ $QCL != read ]]; then
		printf '  %sRead-only mode is on, and this changes data:%s\n  %s\n' "$YE" "$R" "$QWHY"
		RETURN_SCAN=none
		term_close "not run — read-only mode is on" "$YE"
		return 1
	fi
	tgt=$QDBN
	[[ -z $tgt || $e == redis || $e == sqlite ]] && tgt=${C_NAME[$CI]}
	local tk=database
	((srch)) && tk=index tgt=${QTGT:-${C_NAME[$CI]}}
	[[ $tgt == "${C_NAME[$CI]}" ]] && ((srch)) && tk=server
	case $QCL in
	refused)
		printf '  %s%s%s\n' "$YE" "$QWHY" "$R"
		RETURN_SCAN=none
		term_close "not run" "$YE"
		return 1
		;;
	write)
		if ! confirm_yes "  This changes data ($QWHY). Run it? [y/N] "; then
			RETURN_SCAN=none
			term_close "cancelled"
			return 1
		fi
		;;
	danger)
		printf '  %s⚠ %s%s\n' "$RE" "$QWHY" "$R"
		if ! db_typed "$tk" "$tgt"; then
			RETURN_SCAN=none
			term_close "cancelled — the name did not match" "$YE"
			return 1
		fi
		;;
	esac
	local gtx=$sql
	q_secret "$sql" && gtx="(not shown: it may hold a secret)"
	[[ $QCL == read ]] || gate "${C_NAME[$CI]}${QDBN:+ / $QDBN}: $gtx" || {
		RETURN_SCAN=none
		term_close
		return 1
	}
	bg_dir || {
		term_close "cannot make a temp folder" "$RE"
		return 1
	}
	ACT_SEQ=$((ACT_SEQ + 1))
	f="$BG_DIR/query.$ACT_SEQ"
	# A read runs under the server's read-only guard as well: a function
	# with side effects the classifier does not know is refused there.
	local g=$DB_READONLY
	[[ $QCL == read && $e != redis ]] && g=1
	act_status "running on ${C_NAME[$CI]}… Ctrl-C cancels"
	t0=${EPOCHREALTIME:-}
	t0=${t0//[!0-9]/}
	s0=$SECONDS
	if ((srch)); then
		sr_q_parse "$sql"
		sr_q_exec "$f"
	else
		q_exec "$CI" "$QDB" "$sql" "$f" "$g"
	fi
	if ((g && ! DB_READONLY)) && q_ro_refused "$e" "$QERR"; then
		ctl_clean line "$QERR"
		printf '  %sThe server refused it as a write:%s\n  %s\n' "$YE" "$R" "$line"
		local ok=0
		# What the classifier missed may be destructive: then the typed name.
		case $QERR in
		*DROP* | *TRUNCATE* | *drop* | *truncate*)
			printf '  %s⚠ it drops or empties something%s\n' "$RE" "$R"
			db_typed "database" "$tgt" && ok=1
			;;
		*) confirm_yes "  It changes data after all. Run it without the guard? [y/N] " && ok=1 ;;
		esac
		if ((ok)) && gate "${C_NAME[$CI]}${QDBN:+ / $QDBN}: $gtx"; then
			QCL=write
			act_status "running on ${C_NAME[$CI]}… Ctrl-C cancels"
			t0=${EPOCHREALTIME:-}
			t0=${t0//[!0-9]/}
			s0=$SECONDS
			q_exec "$CI" "$QDB" "$sql" "$f" 0
		fi
	fi
	t1=${EPOCHREALTIME:-}
	t1=${t1//[!0-9]/}
	if [[ -n $t0 && -n $t1 ]]; then q_dur $((t1 - t0)) ""; else q_dur "" $((SECONDS - s0)); fi
	if [[ -n $QERR ]]; then
		res="error: ${QERR#ERROR:  }" col=$RE
		((QRC == 0)) && QRC=1
	elif ((QRC != 0)); then
		res="exit code $QRC${QLAST:+: $QLAST}" col=$RE
	elif ((! QSEEN)); then
		res="no complete answer — the statements may not have run" col=$YE QRC=1
	else
		res=${QSUM:-ok} col=$GR
		[[ $e == redis && -z $QSUM && -n $QLAST ]] && res=$QLAST
	fi
	res=${res//[[:cntrl:]]/ }
	((${#res} > 60)) && res="${res:0:59}…"
	if q_secret "$sql"; then
		printf '  %snot kept in the history: it looks like it holds a password or key%s\n' "$DI" "$R"
	else
		db_stamp
		q_enc line "$sql"
		q_write -1 "h|$e|${C_NAME[$CI]//|/!}|${QDBN//|/!}|$STAMP|$QD|$QRC|${res//|/!}||$line" ||
			printf '  %scould not write %s%s\n' "$YE" "$DB_QUERIES" "$R"
	fi
	if [[ $QCL != read ]]; then # the action log holds changes, never a secret
		if q_secret "$sql"; then line="(not recorded: it may hold a secret)"; else line=$sql; fi
		act_log "$QRC" "${C_NAME[$CI]}${QDBN:+ / $QDBN}: $line"
	fi
	if [[ -s $f ]]; then
		page cat -- "$f"
	else
		printf '  %s(no output)%s\n' "$DI" "$R"
	fi
	rm -f -- "$f"
	RETURN_SCAN=none
	[[ $QCL != read && $QRC == 0 ]] && RETURN_SCAN=det
	if [[ $col == "$GR" ]]; then res="✔ $res · $QD"; else res="✖ $res"; fi
	term_close "$res" "$col"
}

do_query_new() { # R : a query typed on one line, or in the editor, on the current database
	q_target || return
	local lab="SQL" sql
	[[ ${C_ENG[$CI]} == redis ]] && lab="Redis command(s)"
	[[ ${C_ENG[$CI]} == mongodb ]] && lab="mongosh, such as db.orders.find({qty: 5})"
	sr_is "${C_ENG[$CI]}" && lab="METHOD /path (a body: the editor)"
	term_open "Query — ${C_NAME[$CI]}${QDBN:+ / $QDBN}"
	printf '  %sOne line here, or Enter on an empty line for the editor (several statements).%s\n\n' "$DI" "$R"
	if ! cs_edit "$lab on ${C_NAME[$CI]}${QDBN:+ / $QDBN} — empty: open the editor" ""; then
		RETURN_SCAN=none
		term_close "cancelled"
		return
	fi
	sql=$AE_VAL
	if [[ -z ${sql//[[:space:]]/} ]]; then
		if ! q_editor ""; then
			RETURN_SCAN=none
			term_close "nothing to run"
			return
		fi
		sql=$QE_SQL
	fi
	q_run "$sql"
}

q_sel() { # QUERIES: the selected entry -> GI; 1 (and a toast) when none
	((SHEET == 6)) && sel_gi && return 0
	toast "pick a query on QUERIES first (R writes a new one)" "$YE"
	return 1
}

do_query_sel() { # Enter on QUERIES : run the selected query on the current database
	q_sel || return
	local sql=${Q_SQL[$GI]}
	q_target || return
	local qr cr
	sr_qfam "${Q_ENG[$GI]}"
	qr=$QFM
	sr_qfam "${C_ENG[$CI]}"
	cr=$QFM
	if [[ $qr != "$cr" ]]; then
		toast "that query is for ${Q_ENG[$GI]}, the current server is ${C_ENG[$CI]}" "$YE"
		return
	fi
	term_open "Query — ${C_NAME[$CI]}${QDBN:+ / $QDBN}"
	q_run "$sql"
}

do_query_edit() { # E on QUERIES : the selected query in the editor, then run
	q_sel || return
	local sql=${Q_SQL[$GI]}
	q_target || return
	term_open "Query — ${C_NAME[$CI]}${QDBN:+ / $QDBN}"
	if ! q_editor "$sql"; then
		RETURN_SCAN=none
		term_close "nothing to run"
		return
	fi
	q_run "$QE_SQL"
}

do_query_save() { # w on QUERIES : keep the selected query under a name
	q_sel || return
	local i=$GI nm j
	if q_secret "${Q_SQL[$i]}"; then
		toast "not saved — the query looks like it holds a password or key" "$YE"
		return
	fi
	term_open "Save query"
	q_preview "${Q_SQL[$i]}"
	ask nm "  name (letters, digits, space . _ -) " "${Q_NAME[$i]}"
	nm=${nm#"${nm%%[![:space:]]*}"}
	nm=${nm%"${nm##*[![:space:]]}"}
	if [[ ! $nm =~ ^[A-Za-z0-9._\ -]{1,40}$ ]]; then
		RETURN_SCAN=none
		term_close "not saved — a name of 1-40 letters, digits, space . _ -" "$YE"
		return
	fi
	# A saved query of that name is replaced; a saved one renamed keeps its place.
	gate "save query $nm in $DB_QUERIES" || {
		term_close
		return
	}
	local skip=-1
	for ((j = 0; j < ${#Q_KIND[@]}; j++)); do
		[[ ${Q_KIND[$j]} == s && ${Q_NAME[$j]} == "$nm" ]] && skip=$j
	done
	if [[ ${Q_KIND[$i]} == s ]]; then
		((skip >= 0 && skip != i)) && Q_KIND[skip]=x
		Q_NAME[i]=$nm
		skip=-1
	else
		((skip >= 0)) && Q_KIND[skip]=x
		Q_KIND+=(s) Q_ENG+=("${Q_ENG[$i]}") Q_SRV+=("${Q_SRV[$i]}") Q_DB+=("${Q_DB[$i]}") Q_AT+=("${Q_AT[$i]}")
		Q_SECS+=("${Q_SECS[$i]}") Q_RC+=("${Q_RC[$i]}") Q_RES+=("${Q_RES[$i]}") Q_NAME+=("$nm") Q_SQL+=("${Q_SQL[$i]}")
		skip=-1
	fi
	RETURN_SCAN=none
	if q_write "$skip"; then term_close "saved as “$nm”" "$GR"; else term_close "could not write $DB_QUERIES" "$RE"; fi
}

do_query_del() { # d on QUERIES
	q_sel || return
	local what="this history entry"
	if [[ ${Q_KIND[$GI]} == s ]]; then
		what="the saved query “${Q_NAME[$GI]}”"
		if kc_find "${Q_NAME[$GI]// /_}"; then
			toast "it is a check — A removes that first" "$YE"
			return
		fi
		term_open "Delete saved query"
		q_preview "${Q_SQL[$GI]}"
		if ! { confirm_yes "  Delete $what? [y/N] " && gate "delete $what"; }; then
			RETURN_SCAN=none
			term_close "cancelled"
			return
		fi
		RETURN_SCAN=none
		if q_write "$GI"; then term_close "deleted" "$GR"; else term_close "could not write $DB_QUERIES" "$RE"; fi
		return
	fi
	gate "delete $what" || return
	if q_write "$GI"; then
		build_list
		toast "history entry deleted" "$GR"
	else
		toast "could not write $DB_QUERIES" "$RE"
	fi
}

do_query_view() { # v on QUERIES : the whole query text
	q_sel || return
	term_open "Query — ${Q_NAME[$GI]:-recent}"
	page printf '%s\n' "${Q_SQL[$GI]}"
	RETURN_SCAN=none
	term_close
}

q_csv_out() { # idx db query : one SELECT's rows with a header line (mysql: tab-separated), read-only on the server
	case ${C_ENG[$1]} in
	postgres) printf '%s\n' '\set QUIET on' 'SET default_transaction_read_only = on;' "COPY (${3%;}) TO STDOUT WITH (FORMAT csv, HEADER true);" | db_client "$1" "$2" q ;;
	mysql | mariadb) printf '%s\n' 'SET SESSION TRANSACTION READ ONLY;' "$3" | db_client "$1" "$2" x -B ;;
	sqlite)
		local -a a=()
		q_sqlite_safe && a=(-safe)
		printf 'PRAGMA query_only = ON;\n.headers on\n.mode csv\n%s\n' "$3" | db_client "$1" "" x ${a[@]+"${a[@]}"}
		;;
	esac
}

do_query_csv() { # D on QUERIES : the selected query's rows into a CSV / TSV file
	q_sel || return
	q_target || return
	local e=${C_ENG[$CI]} dir f part ext=csv
	[[ $e == redis ]] && {
		toast "a redis reply is no table — Enter shows it" "$YE"
		return
	}
	[[ ${Q_ENG[$GI]} == redis ]] && {
		toast "that query is for redis" "$YE"
		return
	}
	sr_is "$e" || sr_is "${Q_ENG[$GI]}" && {
		toast "CSV is for SQL rows — Enter shows a search answer, D on INDEXES exports documents" "$YE"
		return
	}
	q_fix "$e" "${Q_SQL[$GI]}"
	q_class "$e" "$QF"
	local w=${QF#"${QF%%[![:space:](]*}"}
	w=${w%%[[:space:]]*}
	shopt -s nocasematch
	if [[ $QCL != read || $QN != 1 || ! ($w == select || $w == with || $w == values || $w == table) ]]; then
		shopt -u nocasematch
		toast "CSV takes one SELECT (or WITH … SELECT) — this is not one" "$YE"
		return
	fi
	shopt -u nocasematch
	[[ $e == mysql || $e == mariadb ]] && ext=tsv
	term_open "Export — ${C_NAME[$CI]}${QDBN:+ / $QDBN}"
	q_preview "$QF"
	ask dir "  save to folder " "$DB_DUMP_DIR"
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ -n $GATE ]] || mkdir -p -- "$dir" 2>/dev/null || {
		term_close "cannot create $dir" "$RE"
		return
	}
	db_safe_file "${C_NAME[$CI]}"
	f=$SF
	db_safe_file "${Q_NAME[$GI]:-query}"
	db_stamp
	f="$dir/$f-$SF-$STAMP.$ext"
	part="$f.part"
	printf '\n  %s→ %s%s\n\n' "$DI" "$f" "$R"
	DB_SHOW="query rows > $f"
	run_shown db_pipe_to "$part" raw q_csv_out "$CI" "$QDB" "$QF"
	RETURN_SCAN=none
	if ((RC == 0)) && [[ -s $part ]]; then
		mv -f -- "$part" "$f"
		term_close "saved: ${f##*/}" "$GR"
	else
		rm -f -- "$part"
		term_close "export failed — nothing kept" "$RE"
	fi
}

do_readonly() { # W : read-only mode on / off (this session; DB_READONLY=1 starts with it on)
	if [[ $GATE == ro ]]; then
		toast "the whole toolbox is read-only (readonly= in settings.conf or TOOLBOX_READONLY)" "$YE"
		return
	fi
	if ((DB_READONLY)); then DB_READONLY=0; else DB_READONLY=1; fi
	if ((DB_READONLY)); then
		toast "read-only mode on — queries that change data are refused (server-side too)" "$GR"
	else
		toast "read-only mode off — queries that change data ask first" "$YE"
	fi
}

# The browser's page query is followed by a marker row, "__PAGE__ n", with the
# number of rows on that page, so it knows the last page without parsing the
# client's table. db_page_filter takes the marker out again.
db_rows_out() { # idx db sql expanded(0|1) [page-count-select] : a SELECT's rows, as a table or a field per line
	local sql=$3 cnt=${5:-} m=""
	case ${C_ENG[$1]} in
	postgres)
		[[ -n $cnt ]] && m=$'\n'"\\x off"$'\n'"\\pset tuples_only on"$'\n'"\\pset format unaligned"$'\n'"SELECT '__PAGE__ ' || count(*) FROM ($cnt) page_rows;"
		if (($4)); then
			printf '%s%s\n' "$sql" "$m" | db_client "$1" "$2" s -q -x -P "null=(null)"
		else
			printf '%s%s\n' "$sql" "$m" | db_client "$1" "$2" s -q -P footer=off -P "null=(null)"
		fi
		;;
	mysql | mariadb)
		(($4)) && sql="${sql%;}\\G"
		[[ -n $cnt ]] && m=$'\n'"SELECT CONCAT('__PAGE__ ', COUNT(*)) AS n FROM ($cnt) page_rows\\G"
		printf '%s%s\n' "$sql" "$m" | db_client "$1" "" t
		;;
	sqlite)
		(($4)) && sql=".mode line"$'\n'"$sql"
		[[ -n $cnt ]] && m=$'\n'".headers off"$'\n'".mode list"$'\n'"SELECT '__PAGE__ ' || count(*) FROM ($cnt);"
		printf '.nullvalue (null)\n%s%s\n' "$sql" "$m" | db_client "$1" "" s
		;;
	esac
}

db_page_filter() { # file : stdin -> stdout without the marker row; its number into file
	local line held="" has=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		if [[ $line == *"__PAGE__ "* ]]; then
			line=${line##*__PAGE__ }
			printf '%s\n' "${line%%[!0-9]*}" >"$1"
			has=0 # mysql \G: the "*** 1. row ***" line above belongs to the marker
			continue
		fi
		((has)) && printf '%s\n' "$held"
		has=0
		if [[ $line == "*************************** "*". row ***************************" ]]; then
			held=$line has=1
			continue
		fi
		printf '%s\n' "$line"
	done
	((has)) && printf '%s\n' "$held"
	return 0
}

db_rows_page() { # count-file idx db sql expanded page-count-select : one page for the browser
	db_rows_out "$2" "$3" "$4" "$5" "$6" 2>&1 | db_page_filter "$1"
}

# The rows of a table, a block source for the viewer (lib/tui.sh "The viewer"):
# the cursors are row offsets, the variables DR_* belong to do_data.
dr_order() { # -> DR_KEY : the primary key's columns, the order that makes pages stable
	local line list="" q
	DR_KEY=""
	case ${C_ENG[$CI]} in
	postgres)
		db_ql postgres "$DR_REF"
		q="select 'K', a.attname from pg_index i cross join generate_series(0, i.indnatts - 1) k join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[k] where i.indisprimary and i.indrelid = $QL::regclass order by k;"
		;;
	mysql | mariadb)
		db_ql mysql "${T_SCH[$GI]}"
		q="SELECT 'K', COLUMN_NAME FROM information_schema.STATISTICS WHERE INDEX_NAME='PRIMARY' AND TABLE_SCHEMA=$QL"
		db_ql mysql "${T_NAME[$GI]}"
		q+=" AND TABLE_NAME=$QL ORDER BY SEQ_IN_INDEX;"
		;;
	sqlite)
		db_ql sqlite "${T_NAME[$GI]}"
		q="select 'K', name from pragma_table_info($QL) where pk > 0 order by pk;"
		;;
	esac
	db_qz "$CI" "$DR_DB" "$q" || return 0
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ $line == K\|* ]] || continue
		db_qi "${C_ENG[$CI]}" "${line#K|}"
		list+="${list:+, }$QI"
	done <<<"$QZ"
	# A sqlite table without a declared key still has its rowid.
	[[ -z $list && ${C_ENG[$CI]} == sqlite && ${T_KIND[$GI]} == r ]] && list=rowid
	DR_KEY=$list
}

dr_count() { # -> DR_N, the exact number of matching rows; 1 when it did not answer
	local line n=""
	act_status "counting… (up to ${DB_TMO}s)"
	db_qz "$CI" "$DR_DB" "SELECT 'C', count(*) FROM $DR_REF${DR_WHERE:+ WHERE $DR_WHERE};" || return 1
	while IFS= read -r line; do [[ $line == C\|* ]] && n=${line#C|}; done <<<"$QZ"
	n=${n%$'\r'}
	[[ $n =~ ^[0-9]+$ ]] || return 1
	DR_N=$n DR_EXACT=1
}

dr_rows() { # op cursor : one page of the table
	local off=0 lim=$DB_ROWS n="" sel ord f="$BG_DIR/rows.n" of=""
	case $1 in
	next) off=$2 ;;
	prev)
		off=$(($2 - DB_ROWS))
		((off < 0)) && lim=$2 off=0
		;;
	last)
		dr_count || {
			echo "no row count within ${DB_TMO}s (DB_TMO), so the end is not known — w narrows the rows"
			return 1
		}
		off=$((DR_N > 0 ? (DR_N - 1) / DB_ROWS * DB_ROWS : 0))
		;;
	esac
	# The key breaks ties: rows that sort equal may swap places between pages.
	ord=$DR_ORDER
	[[ -n $DR_KEY ]] && ord+="${ord:+, }$DR_KEY"
	sel="FROM $DR_REF${DR_WHERE:+ WHERE $DR_WHERE}"
	if [[ $1 == first ]]; then
		printf '%s$ SELECT * %s%s LIMIT %s%s\n' "$DI" "$sel" "${ord:+ ORDER BY $ord}" "$lim" "$R"
		[[ -n $DR_KEY || ${T_KIND[$GI]} == v ]] ||
			printf '%sNo primary key: the server gives no fixed order, so rows can repeat or be missed\nbetween pages. o sets an order.%s\n' "$YE" "$R"
		printf '\n'
	fi
	: >"$f"
	db_rows_page "$f" "$CI" "$DR_DB" "SELECT * $sel${ord:+ ORDER BY $ord} LIMIT $lim OFFSET $off;" "$DR_EXP" \
		"SELECT 1 $sel LIMIT $lim OFFSET $off"
	read -r n <"$f"
	# No marker: the statement failed (its message is the output) or was cut short.
	[[ $n =~ ^[0-9]+$ ]] || return 1
	PB_A=$off PB_Z=$((off + n)) PB_H=$((off == 0)) PB_T=$((n < lim))
	[[ $1 == last ]] && PB_T=1 # a full last page
	((PB_T && n + off > 0)) && DR_N=$PB_Z DR_EXACT=1
	((DR_N >= PB_Z && DR_N > 0)) && of=" of $DR_N" && ((! DR_EXACT)) && of=" of about $DR_N"
	if ((n)); then PB_LAB="rows $((off + 1))-$PB_Z$of"; else PB_LAB="no rows${DR_WHERE:+ match}"; fi
	return 0
}

dr_key() { # key : the browser's own keys -> 0 = read again
	local was
	case $1 in
	w)
		act_edit 0 "WHERE${DR_WHERE:+ (now: $DR_WHERE)} — such as  id > 100  · empty: no filter" "" || return 1
		was=$DR_WHERE
		;;
	o)
		act_edit 0 "ORDER BY${DR_ORDER:+ (now: $DR_ORDER)} — such as  created_at DESC  · empty: ${DR_KEY:-none}" "" || return 1
		was=$DR_ORDER
		;;
	x)
		DR_EXP=$((! DR_EXP))
		return 0
		;;
	c)
		if dr_count; then
			PB_NOTE="✔ $DR_N rows${DR_WHERE:+ match}"
		else
			PB_NOTE="✖ no count within ${DB_TMO}s (DB_TMO)"
		fi
		return 1
		;;
	E)
		act_resized # its own page: the viewer draws itself again after it
		act_cooked
		re_edit
		act_raw
		act_resized
		PB_NOTE=$RMSG
		return 0
		;;
	*) return 2 ;;
	esac
	if [[ $AE_VAL == *";"* ]]; then
		PB_NOTE="one condition only, without \";\""
		return 1
	fi
	[[ $AE_VAL == "$was" ]] && return 1
	if [[ $1 == w ]]; then
		DR_WHERE=$AE_VAL DR_N=0 DR_EXACT=0
	else
		DR_ORDER=$AE_VAL
	fi
	return 0
}

do_data() { # Enter on TABLES : all the table's rows in the viewer, read a page at a time
	need_cur || return
	sel_gi || return
	case ${C_ENG[$CI]} in
	mongodb)
		mg_docs
		return
		;;
	mssql)
		ms_rows
		return
		;;
	esac
	local DR_DB=$CURDB DR_REF DR_WHERE="" DR_ORDER="" DR_KEY="" DR_EXP=0 DR_N=${T_ROWS[$GI]} DR_EXACT=${T_EXACT[$GI]:-0}
	db_tbl_ref "$GI"
	DR_REF=$TR
	[[ ${C_ENG[$CI]} == postgres ]] || DR_DB=""
	[[ $DR_N =~ ^[0-9]+$ ]] || DR_N=0
	term_open "Rows — ${T_NAME[$GI]}"
	[[ ${T_KIND[$GI]} == v ]] || dr_order
	PB_KEYFN=dr_key PB_HINT="w filter · o order · x expand · c count · E edit"
	page_blocks dr_rows
	RETURN_SCAN=none
	term_close
}

db_tsv_head() { # idx table-index : the table's column names as one tab-separated line (mysql)
	local a line out="" t=$'\t'
	db_ql mysql "${T_SCH[$2]}"
	a=$QL
	db_ql mysql "${T_NAME[$2]}"
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ -n $line ]] && out+="${out:+$t}$line"
	done < <(printf '%s\n' "SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=$a AND TABLE_NAME=$QL ORDER BY ORDINAL_POSITION;" | db_q "$1" "" 2>/dev/null)
	[[ -n $out ]] && printf '%s\n' "$out"
}

db_csv_out() { # idx table-ref : every row with a header line (mysql: tab-separated)
	case ${C_ENG[$1]} in
	postgres) printf '%s\n' "COPY (SELECT * FROM $2) TO STDOUT WITH (FORMAT csv, HEADER true);" | db_client "$1" "$CURDB" q ;;
	mysql | mariadb) printf '%s\n' "SELECT * FROM $2;" | db_client "$1" "" x -B ;;
	sqlite) printf '.headers on\n.mode csv\nSELECT * FROM %s;\n' "$2" | db_client "$1" "" x ;;
	esac
}

db_schema_out() { # idx schema-index : what a schema holds, in its own database
	db_ql postgres "${N_NAME[$2]}"
	db_sql "$1" "${N_DB[$2]:-$CURDB}" "select n.nspname as schema, pg_get_userbyid(n.nspowner) as owner, coalesce(array_to_string(n.nspacl, ', '),'(default)') as access from pg_namespace n where n.nspname=$QL;
select c.relname as relation, case c.relkind when 'r' then 'table' when 'p' then 'partitioned table' when 'v' then 'view' when 'm' then 'materialized view' when 'f' then 'foreign table' else 'sequence' end as kind, pg_size_pretty(pg_total_relation_size(c.oid)) as size, greatest(c.reltuples,0)::bigint as rows_estimate from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname=$QL and c.relkind in ('r','p','v','m','f','S') order by pg_total_relation_size(c.oid) desc, 1;
select p.proname as routine, case coalesce(to_jsonb(p)->>'prokind', case when (to_jsonb(p)->>'proisagg')::boolean then 'a' else 'f' end) when 'p' then 'procedure' when 'a' then 'aggregate' else 'function' end as kind, pg_get_function_identity_arguments(p.oid) as arguments from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=$QL order by 1 limit 300;"
}

do_new_schema() { # name owner : from do_new_db, whose form checked both: CREATE SCHEMA in the current database
	local n=$1 sql
	db_qi postgres "$n"
	sql="CREATE SCHEMA $QI"
	if [[ -n $2 ]]; then
		db_qi postgres "$2"
		sql+=" AUTHORIZATION $QI"
	fi
	sql+=";"
	db_show "$CI" "$CURDB"
	if run_shown db_sql "$CI" "$CURDB" "$sql"; then
		term_close "schema $n created in $CURDB" "$GR"
	else
		term_close "could not create $n" "$RE"
	fi
}

do_drop_schema() { # d on a schema row (NI from sel_schema)
	need_cur || return
	local n=${N_NAME[$NI]} q db=${N_DB[$NI]:-$CURDB}
	if [[ $n == public ]]; then
		toast "public is the default schema — not dropped" "$YE"
		return
	fi
	term_open "Drop schema — $n in $db"
	db_human "${N_SIZE[$NI]}"
	printf '  %s tables · %s\n\n' "${N_TBL[$NI]}" "$HB"
	if ! db_typed schema "$n"; then
		term_close "cancelled"
		return
	fi
	db_qi postgres "$n"
	q=$QI
	printf '\n'
	db_show "$CI" "$db"
	if run_shown db_sql "$CI" "$db" "DROP SCHEMA $q;"; then
		[[ $CURDB == "$db" && $CURSCH == "$n" ]] && CURSCH=""
		term_close "schema $n dropped" "$GR"
		return
	fi
	# Postgres refuses while the schema holds anything: CASCADE takes it all.
	if confirm_yes "  Drop it with everything inside (CASCADE)? [y/N] "; then
		printf '\n'
		if run_shown db_sql "$CI" "$db" "DROP SCHEMA $q CASCADE;"; then
			[[ $CURDB == "$db" && $CURSCH == "$n" ]] && CURSCH=""
			term_close "schema $n dropped (cascade)" "$GR"
			return
		fi
	fi
	term_close "could not drop $n" "$RE"
}

db_obj_out() { # idx object-index : an object's definition, as the server gives it
	local i=$1 o=$2 e=${C_ENG[$1]} k=${O_KIND[$2]} id=${O_ID[$2]} q1 a b
	db_kind_word "$k"
	printf -- '-- %s %s%s%s\n\n' "$KW" "${O_SCH[$o]:+${O_SCH[$o]}.}" "${O_NAME[$o]}" "${O_TBL[$o]:+ on ${O_TBL[$o]}}"
	case $e in
	mongodb) mg_index_out "$i" "$CURDB" "${O_TBL[$o]}" "${O_NAME[$o]}" ;;
	mssql) ms_obj_out "$i" "$o" ;;
	postgres)
		[[ $id =~ ^[0-9]+$ ]] || id=0
		case $k in
		i)
			printf '%s\n' "select pg_get_indexdef($id) || ';';" | db_client "$i" "$CURDB" q
			printf '\n'
			db_sql "$i" "$CURDB" "select idx_scan as scans, idx_tup_read as tuples_read, idx_tup_fetch as tuples_fetched, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_stat_user_indexes where indexrelid=$id;"
			;;
		f | p) printf '%s\n' "select pg_get_functiondef($id);" | db_client "$i" "$CURDB" q ;;
		a) db_sql "$i" "$CURDB" "select $id::regprocedure as aggregate, aggtransfn as transition, aggfinalfn as final, format_type(aggtranstype, null) as state_type, agginitval as initial from pg_aggregate where aggfnoid=$id;" ;;
		t) printf '%s\n' "select pg_get_triggerdef($id, true) || ';';" "select '';" "select pg_get_functiondef(tgfoid) from pg_trigger where oid=$id;" | db_client "$i" "$CURDB" q ;;
		s)
			db_ql postgres "${O_SCH[$o]}"
			a=$QL
			db_ql postgres "${O_NAME[$o]}"
			printf '%s\n' "select * from pg_sequences where schemaname=$a and sequencename=$QL;" | db_client "$i" "$CURDB" s -q -x
			;;
		esac
		;;
	mysql | mariadb)
		db_qi mysql "${O_SCH[$o]}"
		q1=$QI
		db_qi mysql "${O_NAME[$o]}"
		case $k in
		i)
			db_ql mysql "${O_NAME[$o]}"
			db_qi mysql "${O_TBL[$o]}"
			b="SHOW INDEX FROM $q1.$QI WHERE Key_name=$QL\\G"
			;;
		f) b="SHOW CREATE FUNCTION $q1.$QI\\G" ;;
		p) b="SHOW CREATE PROCEDURE $q1.$QI\\G" ;;
		t) b="SHOW CREATE TRIGGER $q1.$QI\\G" ;;
		s) b="SHOW CREATE SEQUENCE $q1.$QI\\G"$'\n'"SELECT * FROM $q1.$QI\\G" ;;
		*) b="SHOW CREATE EVENT $q1.$QI\\G" ;;
		esac
		printf '%s\n' "$b" | db_client "$i" "" x
		;;
	sqlite)
		db_ql sqlite "${O_NAME[$o]}"
		printf '%s\n' "select sql || ';' from sqlite_master where name=$QL;" | db_client "$i" "" q
		;;
	esac
}

do_drop_obj() { # d on OBJECTS
	need_cur || return
	sel_gi || return
	local e=${C_ENG[$CI]} o=$GI k=${O_KIND[$GI]} n=${O_NAME[$GI]} sql="" shown="" q1 q2 up db=$CURDB
	db_kind_word "$k"
	case $k in i) up=INDEX ;; f) up=FUNCTION ;; p) up=PROCEDURE ;; a) up=AGGREGATE ;; t) up=TRIGGER ;; s) up=SEQUENCE ;; e) up=EVENT ;; *) return ;; esac
	if [[ $k == i && ${O_FLAG[$o]} == *p* ]]; then
		toast "$n is the primary key of ${O_TBL[$o]} — change the table in the shell (e)" "$YE"
		return
	fi
	db_qi "$e" "${O_SCH[$o]}"
	q1=$QI
	db_qi "$e" "$n"
	q2=$QI
	case $e in
	postgres)
		case $k in
		f | p | a)
			[[ ${O_ID[$o]} =~ ^[1-9][0-9]*$ ]] || {
				toast "no object id for $n — press r and try again" "$YE"
				return
			}
			# By oid: regprocedure prints the quoted name with its argument
			# types, so no argument list is pasted into the statement.
			sql="DO \$\$BEGIN EXECUTE 'DROP $up ' || ${O_ID[$o]}::regprocedure; END\$\$;"
			shown="DROP $up $q1.$q2(${O_INFO[$o]});"
			;;
		t)
			db_qi postgres "${O_TBL[$o]}"
			sql="DROP TRIGGER $q2 ON $q1.$QI;"
			;;
		*) sql="DROP $up $q1.$q2;" ;;
		esac
		;;
	mysql | mariadb)
		db=""
		if [[ $k == i ]]; then
			db_qi mysql "${O_TBL[$o]}"
			sql="DROP INDEX $q2 ON $q1.$QI;"
		else
			sql="DROP $up $q1.$q2;"
		fi
		;;
	sqlite)
		db=""
		sql="DROP $up $q2;"
		;;
	*) return ;;
	esac
	term_open "Drop $KW — $n"
	printf '  %s %s%s%s\n' "$KW" "${O_SCH[$o]:+${O_SCH[$o]}.}" "$n" "${O_TBL[$o]:+ on ${O_TBL[$o]}}"
	[[ -n ${O_INFO[$o]} ]] && printf '  %s%s%s\n' "$DI" "${O_INFO[$o]:0:200}" "$R"
	printf '\n'
	if ! db_typed "$KW" "$n"; then
		term_close "cancelled"
		return
	fi
	printf '\n'
	db_show "$CI" "$db" "$shown"
	if run_shown db_sql "$CI" "$db" "$sql"; then
		term_close "$KW $n dropped" "$GR"
	else
		term_close "could not drop $n" "$RE"
	fi
}

do_reindex_obj() { # x on OBJECTS : rebuild the selected index (postgres)
	sel_gi || return
	local e=${C_ENG[$CI]} q1 a sql
	db_kind_word "${O_KIND[$GI]}"
	if [[ ${O_KIND[$GI]} != i ]]; then
		toast "x rebuilds an index — this is a $KW" "$YE"
		return
	fi
	if [[ $e != postgres ]]; then
		toast "$e rebuilds indexes with their table — use x on TABLES" "$YE"
		return
	fi
	db_qi postgres "${O_SCH[$GI]}"
	q1=$QI
	db_qi postgres "${O_NAME[$GI]}"
	term_open "Reindex — ${O_NAME[$GI]}"
	sql="REINDEX INDEX $q1.$QI;"
	pg_major "$CI"
	if ((PM >= 12)); then
		ask a "  (c)oncurrently: slower, writes go on — or (l)ocking " c
		[[ $a == [lL]* ]] || sql="REINDEX INDEX CONCURRENTLY $q1.$QI;"
	elif ! confirm_yes "  REINDEX blocks writes to ${O_TBL[$GI]} while it runs. Go on? [y/N] "; then
		term_close "cancelled"
		return
	fi
	printf '\n'
	db_show "$CI" "$CURDB"
	if run_shown db_sql "$CI" "$CURDB" "$sql"; then
		term_close "${O_NAME[$GI]} rebuilt" "$GR"
	else
		term_close "reindex failed" "$RE"
	fi
}

# --- Enter, keys -----------------------------------------------------------------------------
activate() { # Enter / o / second click
	if zv_cur; then
		zv_view
		return
	fi
	if ! sel_gi; then
		if ((SHEET == 0)); then do_new_conn; elif ((SHEET == 6)); then do_query_new; else start_scan "refreshed" det; fi
		return
	fi
	if ((SHEET > 0 && SHEET < 6)) && sr_cur; then
		sr_activate
		return
	fi
	case $SHEET in
	0)
		case ${C_ST[$GI]} in
		ok)
			CURN=${C_NAME[$GI]}
			CURSCH=""
			CURDB=${C_DB[$GI]:-${C_CDB[$GI]}}
			[[ ${C_ENG[$GI]} == redis ]] && CURDB=db${C_DB[$GI]:-0}
			set_sheet 1
			action_busy || start_scan "" det
			;;
		auth) do_auth ;;
		pending) ;;
		*) action_busy || start_scan "tested" full ;;
		esac
		;;
	1)
		if ((GI >= SCH_BASE)); then
			# A schema row: its tables, through the schema filter. The
			# schema's database becomes current first; its tables then
			# load in the background like any other database switch.
			local sdb=${N_DB[$((GI - SCH_BASE))]:-$CURDB}
			CURSCH=${N_NAME[$((GI - SCH_BASE))]}
			set_sheet 2
			if [[ $sdb == "$CURDB" ]]; then
				sch_reload
			else
				CURDB=$sdb
				action_busy || start_scan "" det
			fi
		else
			CURDB=${D_NAME[$GI]}
			CURSCH=""
			set_sheet 2
			action_busy || start_scan "" det
		fi
		;;
	2) if is_redis; then do_view; else do_data; fi ;;
	6) do_query_sel ;;
	*) do_view ;;
	esac
}

cur_db_follow() { # $1 = SEL before the event: the DATABASES selection switches CURDB
	# Movement only (a sheet switch also reseeds SEL): the selected
	# database becomes current and its tables/objects reload in the
	# background. While a job runs, job_collect's DET_FOR re-check
	# picks the switch up when it finishes, so arrowing through
	# databases never queues a scan per keystroke and never reads on
	# the TUI thread. CURSCH belongs to the old database: cleared.
	case "$EV" in
	UP | DOWN | KEY:k | KEY:j | PGUP | PGDN | HOME | KEY:g | END | KEY:G | MOUSE:*) ;;
	*) return 0 ;;
	esac
	((SHEET == 1 && SEL != $1)) || return 0
	((SEARCHING || HELP || SETTINGS)) && return 0
	cur_ok || return 0
	zv_cur && return 0 # its rows are no databases
	case ${C_ENG[$CI]} in postgres | mysql | mariadb | redis | elastic | opensearch | typesense | meili | mongodb | mssql) ;; *) return 0 ;; esac
	sel_gi || return 0
	local ndb=""
	if sr_is "${C_ENG[$CI]}"; then
		ndb=${J_NAME[$GI]}
	elif ((GI >= SCH_BASE)); then ndb=${N_DB[$((GI - SCH_BASE))]:-}; else ndb=${D_NAME[$GI]}; fi
	[[ -n $ndb && $ndb != "$CURDB" ]] || return 0
	CURDB=$ndb
	CURSCH=""
	[[ -n $JOB ]] && return 0
	start_scan "" det
}

handle_ev() {
	EV="${1:-$EV}"
	local pre_sel=$SEL pre_sheet=$SHEET
	sheet_ev
	case $? in
	0)
		# A sheet switch (key or mouse tab click) reseeds SEL from
		# SEL_MEM: that is not a selection move on DATABASES.
		((SHEET == pre_sheet)) && cur_db_follow "$pre_sel"
		return 0
		;;
	1) return 1 ;;
	esac
	zv_key && return 0
	sr_act && return 0
	sr_key_ok || return 0
	eng_act && return 0
	case "$EV" in
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
	KEY:e) do_shell ;;
	KEY:v) do_view ;;
	KEY:D) do_dump ;;
	KEY:U) do_restore ;;
	KEY:x) do_maint ;;
	KEY:K) do_kill ;;
	KEY:t) do_lock ;;
	KEY:P) do_passwd ;;
	KEY:A) if ((SHEET == 6)); then do_qcheck; else do_auth; fi ;;
	KEY:T) do_test ;;
	KEY:S) do_schema ;;
	KEY:f) if ((SHEET == 4)); then do_sess_view; else do_kind; fi ;;
	KEY:a) do_advice ;;
	KEY:+) do_more ;;
	KEY:c) do_count ;;
	KEY:R) do_query_new ;;
	KEY:E) case $SHEET in 5) do_grant ;; 6) do_query_edit ;; *) not_here E "edit works on QUERIES and USERS (rights), and in the rows of a table" ;; esac ;;
	KEY:X) do_explain ;;
	KEY:C) do_copy ;;
	KEY:w) if ((SHEET == 6)); then do_query_save; else not_here w "save works on QUERIES (7)"; fi ;;
	KEY:W) do_readonly ;;
	KEY:r)
		action_busy || {
			toast "" ""
			if ((SHEET == 0)); then start_scan "refreshed" full; else start_scan "refreshed" det; fi
		}
		;;
	esac
	return 0
}

# --- Non-interactive table (works without lib/tui.sh) ---------------------------------
# Replication and lock waits, for --check only (one more query per server).
# L|name|seconds|state|why   a replica: seconds behind, "" = not known; state up / stopped
# W|sessions|seconds     sessions waiting for a lock, the longest wait (-1 = hidden)
# T|kind|value|who       transactions, wraparound, slots (insight.sh, zv_check)
# E|repl / wait|why      could not be read
# A Postgres replica with nothing left to replay is 0 s behind: the age of the
# last transaction alone keeps growing while the primary is idle.
SQL_PG_WAIT=("select 'L', 'this replica', case when pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() then 0 else extract(epoch from now()-pg_last_xact_replay_timestamp())::bigint end, case when exists (select 1 from pg_stat_wal_receiver) then 'up' else 'stopped' end where pg_is_in_recovery();
select 'L', 'replica '||{{coalesce(nullif(application_name,''),host(client_addr),'?')}}, extract(epoch from replay_lag)::bigint, 'up' from pg_stat_replication where replay_lag is not null;"
	"select 'W', count(distinct l.pid), coalesce(max(extract(epoch from now()-coalesce((to_jsonb(l)->>'waitstart')::timestamptz, a.query_start)))::bigint,-1) from pg_locks l left join pg_stat_activity a on a.pid=l.pid where not l.granted;")
# The answer comes with its headings (the replica status is read by name), so no
# heading may look like a row: "AS h".
SQL_MY_WAIT="SELECT 'W' AS h, COUNT(*), IFNULL(MAX(t),0) FROM (SELECT trx_mysql_thread_id AS id, TIMESTAMPDIFF(SECOND,trx_wait_started,NOW()) AS t FROM information_schema.INNODB_TRX WHERE trx_state='LOCK WAIT' UNION SELECT ID, TIME FROM information_schema.PROCESSLIST WHERE STATE LIKE 'Waiting for%lock%') x;"

db_waits() { # idx -> L / W / T / E lines
	local i=$1 line k v x w=0 link="" io="" f
	local -a a
	case ${C_ENG[$i]} in
	postgres)
		zq_pg "${SQL_PG_WAIT[@]}" "${SQL_PG_CHK[@]}"
		db_qz "$i" "${C_DB[$i]}" "$ZQ"
		while IFS= read -r line; do
			case $line in L\|* | W\|* | T\|*) printf '%s\n' "$line" ;; esac
			[[ $line == W\|* ]] && w=1
		done <<<"$QZ"
		((w)) || printf 'E|wait|%s\n' "${QZE%%$'\n'*}"
		;;
	mysql | mariadb)
		zq_my_repl "$i"
		db_qz "$i" "${C_DB[$i]}" "$ZQ"$'\n'"$SQL_MY_WAIT"$'\n'"$SQL_MY_CHK" --column-names
		[[ $'\n'$QZ == *$'\n'W\|* ]] && w=1
		# Of each kind of transaction the longest is enough.
		LC_ALL=C awk -F'|' '
			/^W\|/ { print }
			/^T\|/ && (!($2 in v) || $3 + 0 > v[$2] + 0) { v[$2] = $3; l[$2] = $0 }
			END { for (k in l) print l[k] }' <<<"$QZ"
		while IFS='|' read -r -a a; do
			[[ ${a[0]-} == L ]] || continue # no replica: one empty line
			f=up
			[[ ${a[4]-} == Yes && ${a[5]-} == Yes ]] || f=stopped
			x=${a[6]-}
			[[ $x =~ ^[0-9]+$ ]] || x=""
			# The number alone: the text can hold the values of a statement.
			v=""
			[[ ${a[11]-} =~ ^[1-9][0-9]*$ ]] && v="receiver error ${a[11]}"
			[[ ${a[13]-} =~ ^[1-9][0-9]*$ ]] && v="applier error ${a[13]}"
			printf 'L|replication from %s%s|%s|%s|%s\n' "${a[2]:-?}" "${a[1]:+ (${a[1]})}" "$x" "$f" "$v"
		done <<<"$(LC_ALL=C awk -F'|' "$MY_REPL_AWK" <<<"$QZ")"
		((w)) || printf 'E|wait|needs the PROCESS privilege\n'
		case $QZE in *"Access denied"*REPLICA* | *"Access denied"*SLAVE* | *"Access denied"*REPLICATION*) printf 'E|repl|needs the REPLICATION CLIENT privilege\n' ;; esac
		;;
	redis)
		while IFS=: read -r k v; do
			v=${v%$'\r'}
			case $k in
			master_link_status) link=$v ;;
			master_last_io_seconds_ago) io=$v ;;
			slave[0-9]*)
				x=${v##*lag=}
				x=${x%%,*}
				[[ $v == *lag=* && $x =~ ^[0-9]+$ ]] || x=""
				f=${v#ip=}
				printf 'L|replica %s|%s|up\n' "${f%%,*}" "$x"
				;;
			esac
		done <<<"$(printf 'INFO replication\n' | db_q "$i" 0 2>/dev/null)"
		[[ $io =~ ^[0-9]+$ ]] || io=""
		[[ -z $link ]] || printf 'L|this replica|%s|%s\n' "$io" "$([[ $link == up ]] && printf up || printf stopped)"
		;;
	mongodb) mg_waits "$i" ;;
	esac
}

check_waits() { # idx : lag and lock waits of one server as findings
	local i=$1 n=${C_NAME[$1]} k a b c d
	while IFS='|' read -r k a b c d; do
		case $k in
		T) zv_check "$n" "$a" "$b" "$c" ;;
		L)
			((LAG_W)) || continue
			if [[ $c == stopped ]]; then
				ck_add crit "$n" "$a: replication is not running${d:+: $d}"
			elif [[ $b =~ ^[0-9]+$ ]]; then
				ck_level "$b" "$LAG_W" "$LAG_C"
				ck_add "$CK_LV" "$n" "$a: $b s behind"
			else
				ck_add unknown "$n" "$a: the delay cannot be read"
			fi
			;;
		W)
			((WAIT_W)) || continue
			if ((a && b < 0)); then
				ck_add unknown "$n" "$a session(s) wait for a lock; this user cannot see for how long"
			elif ((a)); then
				ck_level "$b" "$WAIT_W" "$WAIT_C"
				ck_add "$CK_LV" "$n" "$a session(s) wait for a lock, the longest for $b s"
			fi
			;;
		E)
			[[ $a == repl ]] && ((! LAG_W)) && continue
			[[ $a == wait ]] && ((! WAIT_W)) && continue
			[[ $a == repl ]] && a=replication || a="lock waits"
			ck_add unknown "$n" "$a: ${b:-cannot be read}"
			;;
		esac
	done <<EOF
$(db_waits "$i")
EOF
}

cli_verb() { # dump server [database] : (act_cli, lib/tui.sh)
	local n=$2 db=${3:-} i gi=-1 hits=0
	[[ $GATE == ro ]] && DB_READONLY=1
	scan_apply full <<EOF
$(scan_job full)
EOF
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do [[ $n == "${C_NAME[$i]}" ]] && gi=$i hits=$((hits + 1)); done
	SHEET=0
	build_list
	if ((hits > 1)); then
		cli_bad "$hits servers are named \"$n\": rename one in the tool"
		return
	elif ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no server named \"$n\" (see --list)"
		return
	fi
	case ${C_ENG[$gi]}:$db in
	# "=" and "://": pg_dump would read a connection string, to any server.
	postgres:-* | mysql:-* | mariadb:-* | mongodb:-* | *:*=* | *:*://*) cli_bad "not a database name: $db" ;;
	postgres:* | mysql:* | mariadb:* | mongodb:* | redis: | sqlite:) do_dump "$db" ;;
	redis:* | sqlite:*) cli_bad "${C_ENG[$gi]} dumps the whole server: leave the database out" ;;
	*) cli_bad "dump does not work on ${C_ENG[$gi]}" ;;
	esac
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n s warn crit
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'db: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin db "$@" || return "$CK_RC"
	scan_apply full <<EOF
$(scan_job full)
EOF
	ck_num DB_SESS_WARN 80
	warn=$CK_N
	ck_num DB_SESS_CRIT 95
	crit=$CK_N
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		n=${C_NAME[$i]} s=${C_ST[$i]}
		if [[ $s == ok ]] && sr_is "${C_ENG[$i]}"; then
			case ${C_SR[$i]%%|*} in yellow | red) s=${C_SR[$i]%%|*} ;; esac
		fi
		case $s in
		ok)
			if [[ ${C_CONN[$i]} =~ ^[0-9]+$ && ${C_MAX[$i]} =~ ^[1-9][0-9]*$ ]]; then
				ck_level "$((C_CONN[i] * 100 / C_MAX[i]))" "$warn" "$crit"
				ck_add "$CK_LV" "$n" "${C_CONN[$i]} of ${C_MAX[$i]} sessions in use"
			else
				ck_add ok "$n" "answers"
			fi
			((LAG_W || WAIT_W || XACT_W || IDLETX_W || PREP_W || WRAP_W || SLOT_W)) && ck_want "$n" && check_waits "$i"
			;;
		red) ck_add crit "$n" "cluster health is red" ;;
		yellow) ck_add warn "$n" "cluster health is yellow" ;;
		down) ck_add crit "$n" "down${C_ERR[$i]:+: ${C_ERR[$i]}}" ;;
		*) ck_add unknown "$n" "$s${C_ERR[$i]:+: ${C_ERR[$i]}}" ;;
		esac
	done
	kc_check
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i where st
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'db: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply full <<EOF
$(scan_job full)
EOF
	js_open db
	js_table servers
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		where=${C_HOST[$i]}${C_PORT[$i]:+:${C_PORT[$i]}}
		db_opt "${C_OPT[$i]}" container && where="docker:$OV"
		st=${C_ST[$i]}
		# A search engine that answers reports its health as the state.
		if [[ $st == ok ]] && sr_is "${C_ENG[$i]}"; then
			case ${C_SR[$i]%%|*} in yellow | red) st=${C_SR[$i]%%|*} ;; esac
		fi
		js_row name "${C_NAME[$i]}" engine "${C_ENG[$i]}" state "$st" version "${C_VER[$i]}" sessions# "${C_CONN[$i]}" \
			max_sessions# "${C_MAX[$i]}" size_bytes# "${C_SIZE[$i]}" where "$where" error "${C_ERR[$i]}"
	done
	js_close
}

print_plain() {
	local i n st ver HB
	scan_apply full <<EOS
$(scan_job full)
EOS
	printf '\n  %s %s\n' "DATABASE MANAGER" "$TOOLBOX_VERSION"
	printf '\n  SERVERS (%s)\n' "${#C_NAME[@]}"
	printf '  %-24s %-10s %-10s %-10s %-9s %-11s %-8s %s\n' NAME TYPE ENGINE STATE VERSION SESSIONS SIZE WHERE
	local fam ord=()
	for fam in $DB_FAMS; do
		for ((i = 0; i < ${#C_NAME[@]}; i++)); do
			db_fam "${C_ENG[$i]}"
			[[ $FAM == "$fam" ]] && ord+=("$i")
		done
	done
	for i in ${ord[@]+"${ord[@]}"}; do
		db_fam "${C_ENG[$i]}"
		n=${C_NAME[$i]}
		((${#n} > 24)) && n="${n:0:23}~"
		ver=${C_VER[$i]%%-*}
		ver=${ver%% *}
		db_human "${C_SIZE[$i]}"
		st=${C_ST[$i]}
		local where=${C_HOST[$i]}${C_PORT[$i]:+:${C_PORT[$i]}} ft
		db_opt "${C_OPT[$i]}" container && where="docker exec $OV"
		db_opt "${C_OPT[$i]}" hostport && where="${where#docker exec } on 127.0.0.1:$OV"
		case $FAM in sql) ft=relational ;; doc) ft=document ;; kv) ft=key-value ;; pool) ft=pooler ;; *) ft=search ;; esac
		# A search engine's health (yellow / red) is its state; its
		# sessions column shows the document count.
		if [[ $st == ok ]] && sr_is "${C_ENG[$i]}"; then
			local sh=${C_SR[$i]%%|*} sd=${C_SR[$i]#*|*|*|*|}
			sd=${sd%%|*}
			[[ $sh == yellow || $sh == red ]] && st=$sh
			db_count "$sd"
			C_CONN[i]="$HN docs" C_MAX[i]=""
		fi
		printf '  %-24s %-10s %-10s %-10s %-9s %-11s %-8s %s\n' "$n" "$ft" "${C_ENG[$i]}" "$st" "${ver:--}" \
			"${C_CONN[$i]:--}${C_MAX[$i]:+/${C_MAX[$i]}}" "$HB" "$where"
		[[ $st != ok && -n ${C_ERR[$i]} ]] && printf '  %-24s %s\n' "" "${C_ERR[$i]:0:90}"
	done
	((${#C_NAME[@]})) || printf '  none — add one in %s or start a database container\n' "${DB_CONF##*/}"
	printf '\n  %s\n\n' "Run ./cli.sh db in a terminal for databases, tables, sessions, users, queries and dumps."
	return 0
}

usage() { # header lines 5-23 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 23)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'db: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'db: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'db: ./cli.sh db --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="DATABASE MANAGER"
	TUI_DWG="DBS-017"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	[[ $GATE == ro ]] && DB_READONLY=1 # W cannot turn it off
	detect_colors
	make_blanks
	detect_os

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	q_load
	kc_load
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
			act_cli db "$@"
			exit $?
		fi
		printf 'db: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
