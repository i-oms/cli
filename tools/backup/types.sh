# types.sh: the job types mongodb, postgres-all, mysql-all, elastic and wsl (sourced by run.sh
# after engine.sh; no lib/tui.sh here).
#
#   mongodb        mongodump --archive --gzip, one file: <id>-<ts>.archive.gz
#   postgres-all   every database of a server, each in a dump of its own, and the roles:
#   mysql-all      <id>-<ts>.tar.gz with toolbox-databases/NAME.dump or NAME.sql.gz and
#                  globals.sql or accounts.sql
#   elastic        a snapshot in a repository that is registered at the server (el_*); nothing
#                  passes through here. Listed like a restic repository, as elastic:/NAME
#   wsl            wsl --export, <id>-<ts>.tar.gz, on Windows

ty_login() { # raw-line : 1 + BR_MSG while its login came with an import that nobody confirmed
	local UNC UNC_BAD
	local -a UNC_OK
	bk_unc_load
	! bk_blocked "" "$1" || [[ $UNC_BAD != *login=* ]] || {
		BR_MSG="imported and not confirmed: $UNC_BAD (toolbox backup --trust)"
		return 1
	}
}

# --- The source field ---------------------------------------------------------------

ty_check() { # type source id dest -> 0 ; 1 + BJ_BAD
	local srv='^(local|docker:[A-Za-z0-9][A-Za-z0-9_.-]*|([^]@/[:space:][:cntrl:]]+@)?[A-Za-z0-9][A-Za-z0-9._-]*(:[0-9]+)?)$'
	local mg='^(docker:[A-Za-z0-9][A-Za-z0-9_.-]*|local|[A-Za-z0-9][A-Za-z0-9._-]*(:[0-9]+)?)(/[A-Za-z0-9_-]+)?$'
	local mu='^mongodb(\+srv)?://[A-Za-z0-9._:,-]+(/[A-Za-z0-9_-]*)?(\?[A-Za-z0-9._=&%/:-]+)?$'
	case $1 in
	postgres-all | mysql-all) [[ $2 =~ $srv ]] || BJ_BAD="the source is a server: local, [user@]host[:port] or docker:CONTAINER" ;;
	mongodb) [[ $2 =~ $mg || $2 =~ $mu ]] || BJ_BAD="the source is docker:CONTAINER, host[:port] or mongodb://…, with /database for one; a login never stands in it" ;;
	elastic)
		if ! el_src "$2"; then
			BJ_BAD="the source is http(s)://host:port/REPOSITORY, a snapshot repository that is registered there"
		elif [[ $3 == *[A-Z]* ]]; then
			BJ_BAD="the id of an elastic job names its snapshots: lower case only"
		elif [[ $4 != - ]]; then BJ_BAD="the destination of an elastic job is - (the repository is the source field)"; fi
		;;
	wsl)
		if [[ ! $2 =~ ^[A-Za-z0-9._-]{1,64}$ || $2 == -* ]]; then
			BJ_BAD="the source is the name of a distro (wsl -l)"
		else
			case $2 in docker-desktop* | rancher-desktop* | podman-machine*) BJ_BAD="$2 belongs to an app, and its data is not in an export: use a volume job" ;; esac
		fi
		;;
	*) return 0 ;;
	esac
	[[ -z $BJ_BAD ]]
}

ty_server() { # source of a -all job : as bk_dbsrc, without a database
	local s=$1
	case $s in local) return 0 ;; docker:*) BD_DOCKER=${s#docker:} && return 0 ;; esac
	if [[ $s == *@* ]]; then
		BD_USER=${s%@*}
		s=${s##*@}
	fi
	BD_HOST=${s%%:*}
	[[ $s != *:* ]] || BD_PORT=${s#*:}
}

ty_mongo() { # source -> BD_DOCKER BD_HOST BD_PORT BD_DB BD_URI (without the database)
	local s=$1 p q=""
	if [[ $s == mongodb*://* ]]; then
		p=${s%%://*}:// s=${s#*://}
		[[ $s != *\?* ]] || q="?${s#*\?}"
		s=${s%%\?*}
		[[ $s != */* ]] || BD_DB=${s#*/}
		BD_URI="$p${s%%/*}/$q"
		return 0
	fi
	[[ $s != */* ]] || BD_DB=${s#*/}
	s=${s%%/*}
	case $s in local) return 0 ;; docker:*) BD_DOCKER=${s#docker:} && return 0 ;; esac
	BD_HOST=${s%%:*}
	[[ $s != *:* ]] || BD_PORT=${s#*:}
}

ty_sql() { # job type -> KIND, the database program behind it ; 1 when it is none
	KIND=""
	case $1 in postgres | mysql) KIND=$1 ;; postgres-all | mysql-all) KIND=${1%-all} ;; *) return 1 ;; esac
}

# --- Every database of a server -------------------------------------------------------

my_events() { # after bk_dbsrc : does BD_DB hold scheduled events ? --events needs a right of its own, so only then
	local n q="'"
	[[ -n $BD_DOCKER ]] || command -v mysql >/dev/null 2>&1 || command -v mariadb >/dev/null 2>&1 || return 1
	n=${BD_DB//\\/\\\\}
	n=$(dr_my "" -e "SELECT count(*) FROM information_schema.events WHERE event_schema = '${n//$q/$q$q}'" 2>/dev/null </dev/null) || return 1
	[[ ${n%$'\r'} =~ ^[1-9] ]]
}

bk_dump_cmd() { # postgres|mysql, after bk_dbsrc -> cmd, the dump of BD_DB ; 1 + BR_MSG
	local e ev=""
	[[ $1 == postgres ]] || ! my_events || ev=--events
	if [[ $1 == postgres ]]; then
		if [[ -n $BD_DOCKER ]]; then
			cmd=(bk_dk exec "$BD_DOCKER" pg_dump -U "${BD_USER:-postgres}" -Fc "$BD_DB")
			return 0
		fi
		command -v pg_dump >/dev/null 2>&1 || {
			BR_MSG="pg_dump is not installed (or use a docker: source)"
			return 1
		}
		cmd=(pg_dump -Fc)
		[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
		[[ -n $BD_PORT ]] && cmd+=(-p "$BD_PORT")
		[[ -n $BD_USER ]] && cmd+=(-U "$BD_USER")
		cmd+=(-w "$BD_DB")
		return 0
	fi
	if [[ -n $BD_DOCKER ]]; then
		# The password comes from the container's own environment, never argv.
		cmd=(bk_dk exec "$BD_DOCKER" sh -c 'D=$(command -v mysqldump || command -v mariadb-dump); [ -n "$D" ] || { echo "no mysqldump in the container" >&2; exit 127; }; if [ "$1" = root ]; then P="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}"; else P="${MYSQL_PASSWORD:-$MARIADB_PASSWORD}"; fi; MYSQL_PWD="$P" exec "$D" --single-transaction --routines --triggers ${3:+"$3"} -u"$1" "$2"' sh "${BD_USER:-root}" "$BD_DB" "$ev")
		return 0
	fi
	e=$(command -v mysqldump 2>/dev/null || command -v mariadb-dump 2>/dev/null)
	[[ -n $e ]] || {
		BR_MSG="mysqldump is not installed (or use a docker: source)"
		return 1
	}
	cmd=("$e" --single-transaction --routines --triggers ${ev:+"$ev"})
	[[ -n $BD_HOST ]] && cmd+=(-h "$BD_HOST")
	[[ -n $BD_PORT ]] && cmd+=(-P "$BD_PORT")
	[[ -n $BD_USER ]] && cmd+=(-u "$BD_USER")
	cmd+=("$BD_DB")
}

al_list() { # postgres|mysql : the databases of the server, one per line
	local DR_NAME=toolbox q="SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate ORDER BY datname"
	if [[ $1 == postgres ]]; then
		dr_pg psql postgres -c "$q" </dev/null || dr_pg psql template1 -c "$q" </dev/null
	else dr_my "" -r -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name NOT IN ('information_schema', 'performance_schema', 'mysql', 'sys') ORDER BY schema_name" </dev/null; fi
}

al_scope() { # a mysql server : may this login see every database, and their events ; adds to warn / info
	local g
	g=$(dr_my "" -r -e "SHOW GRANTS" 2>/dev/null </dev/null | grep ' ON \*\.\* TO ')
	if [[ ! $g =~ (GRANT |, )(ALL\ PRIVILEGES|SELECT|SHOW\ DATABASES)(,| ON) ]]; then
		warn="${warn:+$warn; }only the databases this login sees are in it: it has no SELECT on the whole server"
	elif [[ ! $g =~ (GRANT |, )(ALL\ PRIVILEGES|EVENT)(,| ON) ]]; then info="events may be missing: this login has no EVENT right"; fi
}

al_made() { # folder : how each database in it was made, its character set above all
	local l n
	dr_my "" -r -e "SELECT concat('CREATE DATABASE IF NOT EXISTS \`', replace(schema_name, '\`', '\`\`'), '\` DEFAULT CHARACTER SET ', default_character_set_name, ' COLLATE ', default_collation_name, ';') FROM information_schema.schemata ORDER BY schema_name" </dev/null |
		while IFS= read -r l; do
			l=${l%$'\r'}
			n=${l#*\`}
			n=${n%\`*}
			[[ ! -e $1/${n//\`\`/\`}.sql.gz ]] || printf '%s\n' "$l"
		done
}

al_globals() { # [option] : the roles and tablespaces of a postgres server
	local -a c=()
	if [[ -n $BD_DOCKER ]]; then
		bk_dk exec "$BD_DOCKER" pg_dumpall -U "${BD_USER:-postgres}" --globals-only "$@" </dev/null
		return
	fi
	[[ -n $BD_HOST ]] && c+=(-h "$BD_HOST")
	[[ -n $BD_PORT ]] && c+=(-p "$BD_PORT")
	[[ -n $BD_USER ]] && c+=(-U "$BD_USER")
	pg_dumpall -w ${c[@]+"${c[@]}"} --globals-only "$@" </dev/null
}

al_accounts() { # the accounts of a mysql server as statements, without the server's own ; AL_MISS, those it cannot show
	local users u out n bad
	AL_MISS=""
	users=$(dr_my "" -r -e "SELECT concat(quote(user), '@', quote(host)) FROM mysql.user WHERE host <> '' AND user NOT IN ('mysql.sys', 'mysql.session', 'mysql.infoschema', 'mariadb.sys')" </dev/null) || return 1
	out=$(al_show "$users" | dr_my "" -r 2>/dev/null) || {
		# One that cannot be shown must not take the others along: a line each, so the errors name them.
		out=$(al_show "$users" | dr_my "" -r --force 2>&1 >/dev/null)
		bad=$(printf '%s\n' "$out" | sed -n 's/^ERROR .* at line \([0-9][0-9]*\).*/\1/p')
		n=1 out=""
		while IFS= read -r u; do
			n=$((n + 1))
			if [[ $'\n'$bad$'\n' == *$'\n'$n$'\n'* ]]; then AL_MISS+="${AL_MISS:+, }${u%$'\r'}"; else out+=$u$'\n'; fi
		done <<<"$users"
		[[ -n $AL_MISS && -n ${out//[[:space:]]/} ]] || return 1
		out=$(al_show "$out" | dr_my "" -r) || return 1
	}
	while IFS= read -r u; do [[ -z ${u%$'\r'} ]] || printf '%s;\n' "${u%$'\r'}"; done <<<"$out"
}

al_show() { # accounts, one a line : the statements that show them, line N + 1 for account N
	local u
	printf '/*!80017 SET SESSION print_identified_with_as_hex = ON */;\n'
	while IFS= read -r u; do [[ -z ${u%$'\r'} ]] || printf 'SHOW CREATE USER %s; SHOW GRANTS FOR %s;\n' "${u%$'\r'}" "${u%$'\r'}"; done <<<"$1"
}

al_stage() { # postgres|mysql folder gzip-level leave-out errfile : the dumps in FOLDER/toolbox-databases ; 1 (4 no room) + BR_MSG ; adds to warn and info
	local d="$2/toolbox-databases" list db p x=.dump n=0 f
	local -a cmd=() skip=() rcs=()
	p=psql
	[[ $1 == postgres ]] || p=mysql
	if [[ -z $BD_DOCKER && -z $(command -v "$p") && ($p == psql || -z $(command -v mariadb)) ]]; then
		BR_MSG="the $1 client is not installed here (or use a docker: source)"
		return 1
	fi
	mkdir -p -- "$d" || {
		BR_MSG="cannot make $d"
		return 1
	}
	ut_free "$2"
	if [[ -n $BFREE && -n $BLKB ]] && ((BFREE < BLKB + BLKB / 4)); then
		BR_MSG="not enough space in $2 for the dumps"
		return 4
	fi
	IFS=';' read -r -a skip <<<"$4"
	list=$(al_list "$1" 2>"$5") || {
		BR_MSG="cannot ask the server for its databases"
		return 1
	}
	[[ $1 == postgres ]] || x=.sql.gz
	while IFS= read -r db; do
		db=${db%$'\r'}
		[[ -n $db ]] || continue
		for p in ${skip[@]+"${skip[@]}"}; do
			# shellcheck disable=SC2053
			[[ -n $p && $db == $p ]] && continue 2
		done
		# It becomes a file name here and on every system it is restored on ; "=" would
		# make pg_dump read it as a connection string.
		case $db in -* | .* | *[][/\\:*?\"\<\>\|=\;]* | *[[:cntrl:]]*)
			BR_MSG="the name of the database $db cannot be a file name: back it up in a job of its own and leave it out here (excludes)"
			return 1
			;;
		esac
		f="$d/$db$x"
		[[ ! -e $f ]] || {
			BR_MSG="two databases differ in upper and lower case only: $db"
			return 1
		}
		BD_DB=$db
		bk_dump_cmd "$1" || return 1
		bk_say "dumping  $db …"
		if [[ $1 == postgres ]]; then
			("${cmd[@]}") </dev/null 2>"$5" >"$f" # its own shell: a trap here would print into the file
			rcs=($? 0)
		else
			"${cmd[@]}" </dev/null 2>"$5" | gzip -"$3" >"$f"
			rcs=("${PIPESTATUS[@]}")
		fi
		((rcs[0] == 0 && rcs[1] == 0)) || { # one that is missing is not "all databases"
			BR_MSG="the dump of $db failed"
			return 1
		}
		n=$((n + 1))
	done <<<"$list"
	BD_DB=""
	((n > 0)) || {
		BR_MSG="the server has no database to back up"
		return 1
	}
	if [[ $1 == mysql ]]; then
		al_scope
		al_made "$d" >"$d/databases.sql" 2>/dev/null
		if al_accounts >"$d/accounts.sql" 2>"$5"; then
			[[ -z $AL_MISS ]] || warn="${warn:+$warn; }accounts the server cannot show are not in it: $AL_MISS"
			: >"$5"
			return 0
		fi
		rm -f -- "$d/accounts.sql"
		warn="${warn:+$warn; }the accounts are not in it, this login may not read them"
	elif ! al_globals >"$d/globals.sql" 2>"$5"; then
		# Only a superuser sees the password hashes, and hosted servers have none.
		if al_globals --no-role-passwords >"$d/globals.sql" 2>"$5"; then
			info="the roles are without their passwords, which only a superuser may read"
			: >"$5"
			return 0
		fi
		rm -f -- "$d/globals.sql"
		warn="the roles are not in it, pg_dumpall could not read them"
	fi
	return 0
}

dr_all() { # snapshot postgres|mysql : a drill of every database in it, one after the other
	local f kind=$2 n=0 m=0 empty="" skip="" src=$DR_SRC k dir
	dr_do dr_bytes "$1" || {
		dr_say bad "gzip cannot unpack the archive to its end"
		return
	}
	dr_out
	f=${DRO//[!0-9]/}
	ut_free "$DR_DEST"
	dr_room $((${f:-0} / 1024)) "$BFREE" "in $DR_DEST" && dr_mkdir || return
	dir=$DR_DIR
	dr_do dr_untar "$1" "$dir" || {
		dr_err "tar cannot unpack it"
		return
	}
	for f in "$dir"/toolbox-databases/*; do
		BD_DB=${f##*/}
		case $BD_DB in
		*.dump) BD_DB=${BD_DB%.dump} ;;
		*.sql.gz) BD_DB=${BD_DB%.sql.gz} ;;
		*) continue ;;
		esac
		m=$((m + 1))
		DR_SRC="$src/$BD_DB"
		[[ $src != local ]] || DR_SRC=$BD_DB
		"dr_$kind" "$f"
		k=""
		IFS='|' read -r k _ <"$DR_JRN" || true
		case $DR_RES:$DR_MSG in
		ok:*) n=$((n + 1)) ;;
		"skip:nothing to prove"*) empty+="${empty:+, }$BD_DB" ;;
		*) skip="$BD_DB: $DR_MSG" ;;
		esac
		# The scratch database goes before the next one is made, the folder stays.
		if [[ $k != dir ]] && ! DR_KEEP=1 dr_drop; then
			dr_say skip "${skip:-$BD_DB: $DR_MSG}"
			return
		fi
		[[ -z $skip ]] || break
	done
	DR_SRC=$src
	if [[ -n $skip ]]; then
		dr_say "$DR_RES" "$skip"
	elif ((n == 0)); then
		dr_say skip "nothing to prove: no database in it holds a row"
	else dr_say ok "restored $n of $m databases one by one${empty:+ (empty: $empty)}; the accounts file was not tried"; fi
}

# --- MongoDB ------------------------------------------------------------------------------

# A MongoDB tool inside the container. The login is that of the container's environment; the
# password goes through a file descriptor, never argv.
BK_MG_SH='p=$1
shift
command -v "$p" >/dev/null || { echo "no $p in the container" >&2; exit 127; }
U=${MONGO_INITDB_ROOT_USERNAME:-} P=${MONGO_INITDB_ROOT_PASSWORD:-}
[ -z "${MONGO_INITDB_ROOT_USERNAME_FILE:-}" ] || U=$(cat "$MONGO_INITDB_ROOT_USERNAME_FILE")
[ -z "${MONGO_INITDB_ROOT_PASSWORD_FILE:-}" ] || P=$(cat "$MONGO_INITDB_ROOT_PASSWORD_FILE")
[ -n "$U" ] || exec "$p" "$@"
Q=$(printf "%s" "$P" | sed "s/[\\\\\"]/\\\\&/g")
exec 3<<EOF
password: "$Q"
EOF
exec "$p" --username "$U" --authenticationDatabase admin --config /dev/fd/3 "$@"'

mg_cmd() { # raw-line program args... : after bk_dbsrc -> cmd ; 1 + BR_MSG
	local raw=$1 p=$2
	shift 2
	if [[ -n $BD_DOCKER ]]; then
		cmd=(bk_dk exec -i "$BD_DOCKER" sh -c "$BK_MG_SH" sh "$p" "$@")
		return 0
	fi
	command -v "$p" >/dev/null 2>&1 || {
		BR_MSG="$p is not installed (MongoDB Database Tools; or use a docker: source)"
		return 1
	}
	cmd=("$p")
	[[ -z $BD_URI ]] || cmd+=(--uri "$BD_URI")
	[[ -z $BD_HOST ]] || cmd+=(--host "$BD_HOST")
	[[ -z $BD_PORT ]] || cmd+=(--port "$BD_PORT")
	if bk_xp "$raw" password; then
		ty_login "$raw" || return 1
		bk_xp "$raw" password
		nt_closed "$XO" || {
			BR_MSG="password file: $NT_ERR"
			return 1
		}
		cmd+=(--username "$BD_USER" --config "$XO")
		[[ $BD_URI == *[?\&]authSource=* ]] || cmd+=(--authenticationDatabase admin)
	fi
	cmd+=("$@")
}

mg_names() { # mongodump's messages : the collections it wrote
	sed -n 's/^.*done dumping `*\(.*[^`]\)`* ([0-9]* document.*$/\1/p' "$1"
}

mg_magic() { # snapshot : 0 = an archive of mongodump
	[[ $(bk_unz "$1" 2>/dev/null | head -c 4 | od -An -tx1 | tr -d ' \n') == 6de29981 ]]
}

# Loads an archive into a mongod of its own, in a container without a network.
# args: folder  KB it needs
BK_MD_SH='d=$1
command -v mongod >/dev/null && command -v mongorestore >/dev/null || { echo "skip mongod and mongorestore are not both in the image"; exit 0; }
mkdir -m 700 "$d" || { echo "skip cannot make $d"; exit 0; }
n=$(df -kP "$d" | awk "NR == 2 { print \$4 }")
[ "${n:-0}" -gt "$2" ] || { echo "skip not enough space in the container"; exit 0; }
mongod --dbpath "$d" --bind_ip 127.0.0.1 --port 27017 --wiredTigerCacheSizeGB 0.25 >"$d.log" 2>&1 &
p=$!
trap "kill -9 $p 2>/dev/null; exit 1" TERM INT HUP
i=0
until grep -qi "waiting for connections" "$d.log"; do
	i=$((i + 1))
	[ $i -lt 120 ] && kill -0 $p 2>/dev/null || { echo "skip the scratch mongod did not start: $(tail -n 1 "$d.log" | cut -c 1-200)"; exit 0; }
	sleep 1
done
mongorestore --archive --gzip --host 127.0.0.1 --port 27017 >"$d.out" 2>&1
r=$?
s=$(tail -n 1 "$d.out")
n=$(printf "%s\n" "$s" | sed -n "s/^.*[^0-9]\([0-9][0-9]*\) document(s) restored successfully.*/\1/p")
f=$(printf "%s\n" "$s" | sed -n "s/^.*successfully\. \([0-9][0-9]*\) document(s) failed.*/\1/p")
if ! kill -0 $p 2>/dev/null; then
	echo "skip the scratch mongod ended: $(tail -n 1 "$d.log" | cut -c 1-200)"
elif [ $r -ne 0 ] || [ "${f:-1}" -ne 0 ]; then
	echo "bad mongorestore (code $r): $(printf "%s" "$s" | cut -c 1-200)"
elif [ "${n:-0}" -eq 0 ]; then
	echo "skip nothing to prove: the snapshot holds no document"
else echo "ok loaded into a server of its own, $n documents"; fi
kill $p 2>/dev/null
wait $p 2>/dev/null
exit 0'

dr_mongo_dk() { # image snapshot name KB
	bk_dk run --rm -i --network none --name "$3" --entrypoint sh "$1" -c "$BK_MD_SH" sh "/tmp/$3" "$4" < <(bk_dec "$2")
}

dr_mongo() { # snapshot
	local need
	if [[ -z $BD_DOCKER ]]; then
		dr_say skip "a drill needs a server of its own, which is made from the container of a docker: source"
		return
	fi
	dr_do dr_bytes "$1" || {
		dr_say bad "gzip cannot unpack the archive to its end"
		return
	}
	dr_out
	need=${DRO//[!0-9]/}
	dr_do bk_dk inspect -f '{{.Image}}' "$BD_DOCKER" || {
		dr_err "cannot look at the container"
		DR_RES=skip
		return
	}
	dr_out
	dr_note container || return
	dr_do dr_mongo_dk "$DRO" "$1" "$DR_NAME" $((${need:-0} / 512 + DR_MARGIN)) || {
		dr_err "the scratch container ended early"
		DR_RES=skip
		return
	}
	dr_out
	case $DRO in
	"ok "* | "bad "* | "skip "*) dr_say "${DRO%% *}" "${DRO#* }" ;;
	*) dr_say skip "no answer from the scratch server" ;;
	esac
}

# --- A WSL distro --------------------------------------------------------------------------

bk_wsl() { WSL_UTF8=1 MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' wsl.exe "$@"; }

wsl_names() { bk_wsl -l -q 2>/dev/null </dev/null | tr -d '\000\r'; }

wsl_tar() { bk_wsl --export "$1" - </dev/null; } # distro : its files as a tar

wsl_there() { # distro : 1 + BR_MSG
	local n
	if ! bk_win; then
		BR_MSG="WSL distros exist on Windows only: this job runs there, in Git Bash"
	elif ! command -v wsl.exe >/dev/null 2>&1; then
		BR_MSG="wsl.exe was not found: WSL is not installed"
	else
		while IFS= read -r n; do [[ $n != "$1" ]] || return 0; done <<<"$(wsl_names)"
		BR_MSG="$1 is not registered (wsl -l)"
	fi
	return 1
}

# --- Elasticsearch and OpenSearch -------------------------------------------------------------
# The server writes the snapshot into its repository by itself. Ours carry "id@machine" in
# their metadata, and only those are listed or removed, whatever else is in the repository.
# state/<id>.snaps   NAME|KB it added|indices|bytes in all|SUCCESS, PARTIAL or FAILED
# state/<id>.repo    the kind of repository (fs, s3 …), for the 3-2-1 report

EL_NOW="" # the snapshot this run is making

el_src() { # source -> EL_URL EL_REPO
	local re='^(https?://[A-Za-z0-9][A-Za-z0-9._-]*(:[0-9]+)?(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*)/([A-Za-z0-9_-][A-Za-z0-9._-]*)$'
	EL_URL="" EL_REPO=""
	[[ $1 =~ $re ]] || return 1
	EL_URL=${BASH_REMATCH[1]} EL_REPO=${BASH_REMATCH[4]}
}

el_conf() { # raw-line id -> EN_KIND=elastic and its settings ; 1 when the job is of another type
	local t s o _
	IFS='|' read -r _ t s _ _ _ _ o _ <<<"$1|"
	bk_trim t "$t"
	[[ $t == elastic ]] || return 1
	bk_trim s "$s"
	el_src "$s" || return 1
	EN_KIND=elastic EN_REPO=$s EN_ID=$2 EL_RAW=$1
	EN_HOST=${HOSTNAME:-host}
	EN_HOST=${EN_HOST//[!A-Za-z0-9._-]/_}
	EL_USER="" EL_CA=""
	bk_trim o "$o"
	bk_opt "$o" user && EL_USER=$BO
	bk_xp "$1" ca && EL_CA=$XO
	bk_xp "$1" password
	EN_PW=$XO
}

el_login() { # the login as a curl config on stdout
	local k=""
	[[ -n $EN_PW ]] || return 0
	IFS= read -r k <"$EN_PW" || true
	k=${k%$'\r'}
	if [[ -n $EL_USER ]]; then
		nt_cq "$EL_USER:$k"
		printf 'user = %s\n' "$NT_CQ"
	else
		nt_cq "Authorization: ApiKey $k"
		printf 'header = %s\n' "$NT_CQ"
	fi
}

el_req() { # method path [json] [seconds] -> EB (the answer) EC (its code) ; 0 on a 2xx
	local -a c=(curl -q -sS -g --proto '=http,https' --connect-timeout 10 --max-time "${4:-60}" -X "$1" -K - -w '\n%{http_code}')
	# http is for this machine only (el_ready), and a proxy would read the login.
	[[ $EL_URL == https:* ]] || c+=(--noproxy '*')
	if [[ -n $EL_CA ]]; then
		c+=(--cacert "$EL_CA")
		# A CA of one's own names no place to ask whether a certificate was revoked, and the curl
		# of Windows refuses it for that. The certificate itself is checked as ever.
		! bk_win || c+=(--ssl-revoke-best-effort)
	fi
	[[ -z ${3:-} ]] || c+=(-H 'Content-Type: application/json' --data-binary "$3")
	EB=$(el_login | "${c[@]}" "$EL_URL$2" 2>&1)
	EC=${EB##*$'\n'}
	EB=${EB%$'\n'*}
	[[ $EC == 2[0-9][0-9] ]]
}

el_get() { # key : its first value in EB
	printf '%s\n' "$EB" | LC_ALL=C awk "$UT_FLAT_AWK" | KEY=$1 LC_ALL=C awk -F '\t' '$1 == ENVIRON["KEY"] { print $2; exit }'
}

el_why() { # what -> BR_MSG, with the reason the server gave
	local r
	r=$(el_get error.reason)
	[[ -n $r ]] || r=${EB%%$'\n'*}
	BR_MSG="$1${r:+: ${r:0:300}}"
	[[ $EC != 401 && $EC != 403 ]] || BR_MSG="$1: the login is refused (code $EC)"
	return 1
}

el_ready() { # 1 + BR_MSG
	BR_MSG=""
	if ! command -v curl >/dev/null 2>&1; then
		BR_MSG="curl is not installed"
	elif [[ -z ${_UT_LIB_LOADED:-} || -z ${_NOTIFY_LIB_LOADED:-} ]]; then
		BR_MSG="elastic jobs need lib/util.sh and lib/notify.sh from the toolbox"
	elif [[ -n $EL_CA && ! -r $EL_CA ]]; then
		BR_MSG="certificate file not found: $EL_CA"
	elif [[ -n $EN_PW ]]; then
		if ! ty_login "$EL_RAW"; then
			return 1
		elif ! nt_closed "$EN_PW"; then
			BR_MSG="password file: $NT_ERR"
		elif [[ ! -s $EN_PW ]]; then
			BR_MSG="password file: $EN_PW is empty"
		elif ! nt_url "$EL_URL"; then BR_MSG="a password goes over https only (http for localhost): $EL_URL"; fi
	fi
	[[ -z $BR_MSG ]]
}

el_repo() { # id : is the repository registered
	local t
	el_req GET "/_snapshot/$EL_REPO" || {
		if [[ $EC == 404 ]]; then
			BR_MSG="no repository $EL_REPO is registered at $EL_URL: that is done once, at the server"
		else el_why "cannot ask $EL_URL"; fi
		return 1
	}
	t=$(el_get "$EL_REPO.type")
	printf '%s\n' "${t:-unknown}" >"$BK_STATE/$1.repo"
}

el_list() { # id : ask the repository, write state/<id>.snaps
	local f="$BK_STATE/$1.snaps" old=""
	[[ ! -r $f ]] || old=$(cat -- "$f")
	el_req GET "/_snapshot/$EL_REPO/$1-*?ignore_unavailable=true&filter_path=snapshots.snapshot,snapshots.state,snapshots.metadata.toolbox_backup" || return 1
	printf '%s\n' "$EB" | LC_ALL=C awk "$UT_FLAT_AWK" | OLD=$old LC_ALL=C awk -F '\t' -v id="$1" -v own="$1@$EN_HOST" '
		BEGIN { n = split(ENVIRON["OLD"], l, "\n"); for (i = 1; i <= n; i++) { split(l[i], p, "|"); was[p[1]] = p[2] "|" p[3] "|" p[4] } }
		{ split($1, k, "."); i = k[2]; if (!(i in seen)) { seen[i] = 1; ord[++m] = i }; a[i, k[3]] = $2 }
		END {
			for (x = 1; x <= m; x++) {
				i = ord[x]; s = a[i, "snapshot"]; t = substr(s, length(id) + 2)
				if (a[i, "metadata"] != own || a[i, "state"] == "IN_PROGRESS" || index(s, id "-") != 1) continue
				if (length(t) != 15 || t !~ /^[0-9]+-[0-9]+$/) continue
				print s "|" ((s in was) ? was[s] : "||") "|" a[i, "state"]
			}
		}' | sort >"$f.part.$$" && mv -f -- "$f.part.$$" "$f"
}

el_run() { # id leave-out -> snap, warn, EN_BAD, ER_* ; 1 + BR_MSG
	local name="$1-$BK_TS" e body ix="" st="" miss=0
	local -a ex=()
	EN_BAD=0
	IFS=';' read -r -a ex <<<"$2"
	for e in ${ex[@]+"${ex[@]}"}; do
		[[ -n $e ]] || continue
		[[ $e =~ ^[A-Za-z0-9._*-]+$ ]] || {
			BR_MSG="excludes: \"$e\" is no name or pattern of an index"
			return 1
		}
		ix+=",-$e"
	done
	body="{\"include_global_state\":true,\"metadata\":{\"toolbox_backup\":\"$1@$EN_HOST\"}${ix:+,\"indices\":\"*$ix\"}}"
	bk_say "writing  snapshot $name into $EN_REPO …"
	EL_NOW=$name
	el_req PUT "/_snapshot/$EL_REPO/$name?wait_for_completion=false" "$body" || {
		[[ $EC != [45]* ]] || EL_NOW="" # the server refused it: there is nothing to remove
		el_why "the server did not take a snapshot"
		return 1
	}
	e=1
	while :; do
		sleep "$e"
		((e >= 10)) || e=$((e + 1))
		if el_req GET "/_snapshot/$EL_REPO/$name?filter_path=snapshots.state,snapshots.indices,snapshots.shards,snapshots.failures.reason"; then
			miss=0
			st=$(el_get snapshots.0.state)
			case $st in SUCCESS | PARTIAL | FAILED) break ;; esac
		fi
		# A server that restarts is given ten minutes.
		[[ $st == IN_PROGRESS && $EC == 2* ]] || miss=$((miss + 1))
		((miss < 60)) || {
			el_why "the server does not say how the snapshot goes"
			return 1
		}
	done
	ER_FILES=$(printf '%s\n' "$EB" | LC_ALL=C awk "$UT_FLAT_AWK" | grep -c '^snapshots\.0\.indices\.')
	case $st in
	FAILED)
		BR_MSG="the snapshot failed: $(el_get snapshots.0.failures.0.reason)"
		return 1
		;;
	PARTIAL) EN_BAD=1 warn="partial: $(el_get snapshots.0.shards.failed) of $(el_get snapshots.0.shards.total) shards are missing" ;;
	esac
	EL_NOW=""
	ER_KB="" ER_BYTES="" ER_ID=$st
	if el_req GET "/_snapshot/$EL_REPO/$name/_status?filter_path=snapshots.stats"; then
		ER_BYTES=$(el_get snapshots.0.stats.total.size_in_bytes)
		e=$(el_get snapshots.0.stats.incremental.size_in_bytes)
		[[ ! $e =~ ^[0-9]+$ ]] || ER_KB=$((e / 1024 + 1))
	fi
	printf '%s|%s|%s|%s|%s\n' "$name" "$ER_KB" "$ER_FILES" "$ER_BYTES" "$st" >>"$BK_STATE/$1.snaps"
	el_list "$1" && en_row "$1" "$name" || {
		BR_MSG="the repository does not list the new snapshot"
		return 1
	}
	snap="elastic:/$name"
}

el_drop() { # the snapshot of a run that was cut short: a DELETE also ends one that is being written
	[[ -z $EL_NOW ]] || el_req DELETE "/_snapshot/$EL_REPO/$EL_NOW" "" 120 || [[ $EC == 404 ]] ||
		bk_log "$EN_ID" warn "the server did not confirm that the unfinished snapshot $EL_NOW is gone: look in its repository"
	EL_NOW=""
	return 0
}

el_keep() { # keep raw-line [dry] : remove what retention lets go ; only whole ones fill a place
	local n st i k=0 good=""
	local -a all=() gone=()
	# Others remove snapshots too (ILM, SLM, an admin): one that is gone must not fill a place.
	el_list "$EN_ID" || {
		el_why "cannot ask the repository for its snapshots"
		printf '%s\n' "$BR_MSG" >&2
		return 1
	}
	while IFS='|' read -r n _ _ _ st; do
		[[ -n $n ]] || continue
		all+=("$n")
		[[ $st != SUCCESS ]] || good+="$n"$'\n'
	done <"$BK_STATE/$EN_ID.snaps"
	if bk_classes "$2"; then
		bk_plan_of "$EN_ID" "$1" "$good" ${all[@]+"${all[@]}"}
		bk_plan_gone
		gone=(${PG[@]+"${PG[@]}"})
	else
		for ((i = ${#all[@]} - 1; i >= 0; i--)); do
			if ((k >= $1)); then
				gone+=("${all[i]}")
			elif [[ $'\n'$good == *$'\n'"${all[i]}"$'\n'* ]]; then k=$((k + 1)); fi
		done
	fi
	for n in ${gone[@]+"${gone[@]}"}; do
		printf '%s\n' "$n"
		[[ -n ${3:-} ]] || el_req DELETE "/_snapshot/$EL_REPO/$n" "" 3600 || {
			el_why "could not remove $n"
			printf '%s\n' "$BR_MSG" >&2
			return 1
		}
	done
}

el_away() { # did the last request get no answer about the snapshot: no server, a refused login, too busy
	[[ $EC != [245][0-9][0-9] || $EC == 401 || $EC == 403 || $EC == 429 || $EC == 50[234] ]]
}

el_verify() { # snapshot, after en_row -> 0 / 1 / 2 not checked, BV_MSG
	local st n f
	[[ $ER_ID == SUCCESS ]] || {
		BV_MSG="the server calls it $ER_ID: shards are missing"
		return 1
	}
	el_req GET "/_snapshot/$EL_REPO/${1##*/}/_status?filter_path=snapshots.state,snapshots.shards_stats" "" 600 || {
		el_why "the server cannot read it"
		BV_MSG=$BR_MSG
		el_away && return 2
		return 1
	}
	st=$(el_get snapshots.0.state) n=$(el_get snapshots.0.shards_stats.total) f=$(el_get snapshots.0.shards_stats.failed)
	[[ $st == SUCCESS && $f == 0 ]] || {
		BV_MSG="the server says $st, ${f:-?} of ${n:-?} shards failed"
		return 1
	}
	el_req POST "/_snapshot/$EL_REPO/_verify" "" 120 || {
		el_why "its nodes do not reach the repository"
		BV_MSG=$BR_MSG
		el_away && return 2
		return 1
	}
	BV_ST=rec
	BV_MSG="ok by the server's own record: complete, $n shard(s), and its nodes reach the repository. The data was not read; restoring an index (U) proves it"
}

el_indices() { # snapshot name : its indices, one per line
	el_req GET "/_snapshot/$EL_REPO/$1?filter_path=snapshots.indices" || {
		el_why "the server does not show it"
		printf '%s\n' "$BR_MSG"
		return 1
	}
	printf '%s\n' "$EB" | LC_ALL=C awk "$UT_FLAT_AWK" | sed -n 's/^snapshots\.0\.indices\.[0-9]*	//p' | sort
}
