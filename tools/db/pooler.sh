#!/usr/bin/env bash
# ============================================================================
#  tools/db/pooler.sh — PgBouncer and ProxySQL for the db tool (AGENTS.md §5q
#  "Connection poolers"). Sourced by run.sh, never run. Prefix pl_.
#
#  A pooler holds no data: what is shown is its admin console (pools, waiting
#  clients, servers). DATABASES is the view "p" (insight.sh), SESSIONS the
#  clients; the one change is pause / resume (t).
# ============================================================================

pl_is() { # engine
	[[ $1 == pgbouncer || $1 == proxysql ]]
}

# In the container: $1 user, the rest goes to psql. Over the Unix socket PgBouncer
# lets the system user it runs as in as "pgbouncer", without a password.
DB_SH_PGB='u=${1:-pgbouncer}; shift
command -v psql >/dev/null 2>&1 || { echo "psql: command not found in this container" >&2; exit 127; }
c=$(tr "\0" "\n" </proc/1/cmdline 2>/dev/null | sed -n "/\.ini\$/p" | head -n 1); c=${c:-/etc/pgbouncer/pgbouncer.ini}
g() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p" "$c" 2>/dev/null | tail -n 1; }
o=$(g listen_port); s=$(g unix_socket_dir); o=${o:-6432}; s=${s:-/tmp}
[ -S "$s/.s.PGSQL.$o" ] || s=127.0.0.1
PGCONNECT_TIMEOUT=5; export PGCONNECT_TIMEOUT
exec psql -X -h "$s" -p "$o" -U "$u" -d pgbouncer "$@"'
# ProxySQL: the first admin login of its config file, in a 0600 option file.
DB_SH_PSQ='c=mysql; command -v mysql >/dev/null 2>&1 || c=mariadb
command -v "$c" >/dev/null 2>&1 || { echo "mysql: command not found in this container" >&2; exit 127; }
f=$(tr "\0" "\n" </proc/1/cmdline 2>/dev/null | sed -n "/\.cnf\$/p" | head -n 1); f=${f:-/etc/proxysql.cnf}
a=$(sed -n "s/^[[:space:]]*admin_credentials[[:space:]]*=[[:space:]]*\"\([^\";]*\).*/\1/p" "$f" 2>/dev/null | head -n 1); a=${a:-admin:admin}
o=$(sed -n "s/^[[:space:]]*mysql_ifaces[[:space:]]*=[[:space:]]*\"[^\";]*:\([0-9][0-9]*\).*/\1/p" "$f" 2>/dev/null | head -n 1); o=${o:-6032}
umask 077; t=$(mktemp /tmp/.dbtool.XXXXXX) || exit 1
trap "rm -f $t" EXIT; trap "exit 129" HUP; trap : INT; trap "exit 143" TERM
printf "[client]\nuser=%s\npassword=\"%s\"\n" "${a%%:*}" "${a#*:}" >"$t"
"$c" --defaults-extra-file="$t" -h 127.0.0.1 -P "$o" --protocol=TCP "$@"; r=$?; exit $r'

pl_client() { # idx mode(q|s|i) args...
	local i=$1 m=$2 o=${C_OPT[$1]} OV MYA c r
	shift 2
	local -a a=() x=(exec -i)
	if [[ ${C_ENG[$i]} == pgbouncer ]]; then
		case $m in q) a=(-w -q -A "-F|" -P footer=off) ;; s) a=(-w -v ON_ERROR_STOP=1) ;; esac
	else
		case $m in q) a=(-N -B) ;; s) a=(--table) ;; esac
	fi
	if db_opt "$o" container; then
		[[ $m == i ]] && x=(exec -it)
		if [[ ${C_ENG[$i]} == pgbouncer ]]; then a=(sh -c "$DB_SH_PGB" sh "${C_USER[$i]}" ${a[@]+"${a[@]}"}); else a=(sh -c "$DB_SH_PSQ" sh ${a[@]+"${a[@]}"}); fi
		if [[ $m == i ]]; then dk_tty "${x[@]}" "$OV" "${a[@]}" "$@"; else dk "${x[@]}" "$OV" "${a[@]}" "$@"; fi
		return
	fi
	db_pw "${C_NAME[$i]}"
	if [[ ${C_ENG[$i]} == pgbouncer ]]; then
		command -v psql >/dev/null 2>&1 || {
			echo "psql: command not found" >&2
			return 127
		}
		(
			[[ -n $PWV ]] && export PGPASSWORD=$PWV
			db_opt "$o" sslmode && export PGSSLMODE=$OV
			export PGCONNECT_TIMEOUT=${PGCONNECT_TIMEOUT:-5}
			exec psql -X -h "${C_HOST[$i]:-127.0.0.1}" -p "${C_PORT[$i]:-6432}" -U "${C_USER[$i]:-pgbouncer}" -d pgbouncer ${a[@]+"${a[@]}"} "$@"
		)
		return
	fi
	c=mysql
	command -v mysql >/dev/null 2>&1 || c=mariadb
	command -v "$c" >/dev/null 2>&1 || {
		echo "mysql: command not found" >&2
		return 127
	}
	(
		db_my_args "$i" "$c"
		[[ -n ${C_PORT[$i]} ]] || MYA+=(-P 6032)
		"$c" ${MYA[@]+"${MYA[@]}"} --connect-timeout=5 ${a[@]+"${a[@]}"} "$@"
		r=$?
		exit $r
	)
}

# PgBouncer knows only its SHOW commands, so the marks around each answer are
# psql's own: "@name" before it and "Z" at the end.
pl_ask() { # idx name... : SHOW name for each (pgbouncer) -> QZ QZE ; 1 when it did not end
	local i=$1 s="" n f rc=1
	shift
	for n in "$@"; do s+="\\echo @$n"$'\n'"SHOW $n;"$'\n'; done
	f=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || f=/dev/null
	QZ=$(printf '%s\\echo Z\n' "$s" | ut_tmo "$DB_TMO" pl_client "$i" q 2>"$f")
	rc=$?
	QZE=$(<"$f")
	[[ $f == /dev/null ]] || rm -f "$f"
	QZ=${QZ//$'\r'/}
	QZE=${QZE//$'\r'/}
	[[ $'\n'$QZ$'\n' == *$'\n'Z$'\n'* && $QZ == *'|'* ]] && return 0
	[[ -n $QZE ]] || QZE="no answer from the console"
	((rc)) || rc=1
	return $rc
}

# The columns differ from version to version: they are read by name. V(name) in
# the program of a section is a field of the current row.
PL_AWK='
/^@/ { sec = substr($0, 2); hd = 1; delete H; next }
/^Z$/ { sec = ""; next }
hd { hd = 0; for (i = 1; i <= NF; i++) H[$i] = i; next }
function V(n) { return n in H ? $(H[n]) : "" }
'

SQL_PSQ_PROBE="SELECT 'V', variable_value FROM global_variables WHERE variable_name='admin-version';
SELECT 'M', variable_value FROM global_variables WHERE variable_name='mysql-max_connections';
SELECT 'U', Variable_Value FROM stats_mysql_global WHERE Variable_Name='ProxySQL_Uptime';
SELECT 'C', Variable_Value FROM stats_mysql_global WHERE Variable_Name='Client_Connections_connected';"

pl_probe() { # idx -> its P line
	local i=$1 l v="" up="" c="" m="" ok=0
	if [[ ${C_ENG[$i]} == pgbouncer ]]; then
		pl_ask "$i" VERSION LISTS CONFIG && ok=1
		if ((ok)); then
			IFS='|' read -r v c m <<<"$(LC_ALL=C awk -F'|' "$PL_AWK"'
			sec == "VERSION" { v = $1 }
			sec == "LISTS" && $1 == "used_clients" { c = $2 }
			sec == "CONFIG" && $1 == "max_client_conn" { m = $2 }
			END { sub(/^PgBouncer /, "", v); print v "|" c "|" m }' <<<"$QZ")"
			# Before 1.24 the version came as a notice, and the heading line stands for it.
			if [[ $v != [0-9]* ]]; then v=""; [[ $QZE == *"PgBouncer "[0-9]* ]] && v=${QZE#*PgBouncer } && v=${v%%[!0-9.]*}; fi
		fi
	else
		db_qz "$i" "" "$SQL_PSQ_PROBE" && ok=1
		while IFS='|' read -r l c; do
			case $l in V) v=${c%%-*} ;; M) m=$c ;; U) up=$c ;; C) l=$c ok=2 ;; esac
			((ok == 2)) && break
		done <<<"$QZ"
	fi
	if ((ok)); then
		printf 'P|%s|ok|%s|%s|%s|%s||pooler|||%s\n' "${C_NAME[$i]}" "$v" "$up" "$c" "$m" "${C_USER[$i]}"
		return 0
	fi
	db_errclass "$QZE"
	while IFS= read -r l; do [[ -n ${l//[[:space:]]/} ]] && break; done <<<"$QZE"
	[[ -n $l ]] || l="no answer"
	l=${l//|/!}
	printf 'P|%s|%s||||||||%s\n' "${C_NAME[$i]}" "$EC" "${l:0:300}"
}

pl_details() { # idx -> its clients as X rows
	local l
	if [[ ${C_ENG[$1]} == pgbouncer ]]; then
		pl_ask "$1" CLIENTS || {
			l=${QZE%%$'\n'*}
			printf 'E|%s\n' "${l//|/!}"
			return 0
		}
		# A client that does not wait keeps its last figures, so wait counts only then.
		zv_awk "$PL_AWK"'sec == "CLIENTS" && V("database") != "pgbouncer" {
			w = V("state") ~ /^waiting/; a = V("addr"); if (a == "unix") a = "local"; else a = a ":" V("port")
			print "X|" V("ptr") "|" cl(V("user")) "|" cl(V("database")) "|" a "|" V("state") "|" (w ? V("wait") + 0 : 0) "|" (w ? "a server connection" : "") "|" cl(V("application_name")) "||" "|" V("connect_time")
		}' <<<"$QZ"
		return 0
	fi
	db_qz "$1" "" "SELECT 'X', SessionID, user, db, cli_host || ':' || cli_port, command, time_ms/1000, CASE WHEN command='Connect' THEN 'a server connection' ELSE '' END, 'hostgroup ' || hostgroup, REPLACE(REPLACE(REPLACE(COALESCE(info,''),CHAR(10),' '),CHAR(13),' '),'|','!') FROM stats_mysql_processlist;" || {
		l=${QZE%%$'\n'*}
		printf 'E|%s\n' "${l//|/!}"
		return 0
	}
	while IFS= read -r l; do [[ $l == X\|* ]] && printf '%s\n' "$l"; done <<<"$QZ"
	return 0
}

# --- The pools (view p) ---------------------------------------------------------------
pl_pools() { # idx
	if [[ ${C_ENG[$1]} == proxysql ]]; then
		pl_pools_psq "$1"
		return
	fi
	pl_ask "$1" DATABASES POOLS STATS || {
		zv_err "pools" "${QZE%%$'\n'*}"
		return 0
	}
	zv_awk "$PL_AWK"'
	sec == "DATABASES" && V("name") != "pgbouncer" { D1[++n] = V("name"); TO[n] = V("host") ":" V("port") "/" V("database"); SZ[n] = V("pool_size"); RV[n] = V("reserve_pool_size") != "" ? V("reserve_pool_size") : V("reserve_pool"); MO[n] = V("pool_mode"); MX[n] = V("max_connections"); CU[n] = V("current_connections"); PA[n] = V("paused"); DI[n] = V("disabled") }
	sec == "POOLS" && V("database") != "pgbouncer" { k = ++p; PD[k] = V("database"); PU[k] = V("user"); CA[k] = V("cl_active"); CW[k] = V("cl_waiting"); SA[k] = V("sv_active"); SI[k] = V("sv_idle"); SU[k] = V("sv_used"); SL[k] = V("sv_login"); MW[k] = V("maxwait"); PM[k] = V("pool_mode") }
	sec == "STATS" { Q[$1] = V("avg_query_count"); QT[$1] = V("avg_query_time"); WT[$1] = V("avg_wait_time") }
	END {
		for (i = 1; i <= n; i++) {
			a = w = s = m = 0
			for (k = 1; k <= p; k++) if (PD[k] == D1[i]) { a += CA[k]; w += CW[k]; s += SA[k] + SI[k] + SU[k]; if (MW[k] + 0 > m) m = MW[k] + 0 }
			st = PA[i] + 0 ? "paused" : DI[i] + 0 ? "disabled" : w ? "waiting" : "ok"
			c = st == "ok" ? "g" : st == "waiting" ? lv(m, WW, WC) : "y"; if (st == "waiting" && c == "g") c = "y"
			d("goes to", TO[i]); d("mode", MO[i]); d("clients", a " served, " w " waiting"); d("longest", w ? dur(m) : "")
			d("servers", s " open"); d("size", SZ[i] " for each user" (RV[i] + 0 ? ", " RV[i] " in reserve" : "")); d("limit", MX[i] + 0 ? CU[i] " of " MX[i] : "")
			d("queries", Q[D1[i]] == "" ? "" : Q[D1[i]] " a second"); d("average", QT[D1[i]] == "" ? "" : ms(QT[D1[i]] / 1000)); d("wait", WT[D1[i]] == "" ? "" : ms(WT[D1[i]] / 1000) " on average")
			if (st == "paused") d("!", "New queries wait until it is resumed (t). Clients give up after query_wait_timeout.")
			if (st == "waiting") d("!", "Every server connection of a pool is in use. A longer pool, shorter transactions, or pool_mode transaction helps.")
			z("DATABASES", 0, D1[i], st, c, w ? w " waiting" : a " clients", "D:" D1[i], PA[i] + 0, 0)
			for (k = 1; k <= p; k++) if (PD[k] == D1[i]) {
				w = CW[k] + 0
				d("database", D1[i]); d("clients", CA[k] " served, " w " waiting"); d("longest", w ? dur(MW[k]) : ""); d("servers", SA[k] " busy, " SI[k] " idle, " SU[k] " to be checked"); d("login", SL[k] + 0 ? SL[k] : ""); d("mode", PM[k])
				c = w ? lv(MW[k], WW, WC) : "g"; if (w && c == "g") c = "y"
				z("DATABASES", 1, PU[k], w ? "waiting" : "ok", c, w ? w " waiting" : SA[k] + SI[k] + SU[k] " servers", "P:" D1[i] "/" PU[k], PA[i] + 0, 0)
			}
		}
		note("Averages are of the last statistics period (stats_period, 60 s by default).")
		msg("no database is configured in this pooler")
	}' -v WW="${WAIT_W:-30}" -v WC="${WAIT_C:-300}" <<<"$QZ"
}

pl_pools_psq() { # idx
	zv_ask "$1" "" "pools" "SELECT 'S', hostgroup_id, hostname, port, status, weight, max_connections, max_replication_lag, comment FROM runtime_mysql_servers;
SELECT 'P', hostgroup, srv_host, srv_port, status, ConnUsed, ConnFree, ConnOK, ConnERR, Queries, Latency_us FROM stats_mysql_connection_pool ORDER BY hostgroup, srv_host, srv_port;
SELECT 'W', hostgroup, COUNT(*), MAX(time_ms) FROM stats_mysql_processlist WHERE command='Connect' GROUP BY hostgroup;
SELECT 'G', Variable_Name, Variable_Value FROM stats_mysql_global WHERE Variable_Name IN ('Client_Connections_connected','Client_Connections_aborted','Client_Connections_created','Active_Transactions','Slow_queries','Questions');" || return 0
	zv_awk '
	$1 == "S" { MX[$2 "|" $3 "|" $4] = $7; WG[$2 "|" $3 "|" $4] = $6; CM[$2 "|" $3 "|" $4] = $9 }
	$1 == "P" { n++; for (i = 2; i <= 11; i++) F[n, i] = $i; if (!($2 in SEEN)) { SEEN[$2] = 1; HG[++h] = $2 } US[$2] += $6 }
	$1 == "W" { W[$2] = $3; MW[$2] = $4 / 1000; if (!($2 in SEEN)) { SEEN[$2] = 1; HG[++h] = $2 } }
	$1 == "G" { G[$2] = $3 }
	END {
		d("clients", G["Client_Connections_connected"]); d("created", G["Client_Connections_created"]); d("aborted", G["Client_Connections_aborted"]); d("open tx", G["Active_Transactions"]); d("queries", G["Questions"]); d("slow", G["Slow_queries"])
		z("CLIENTS", 0, "all clients", "ok", "g", G["Client_Connections_connected"] + 0 " connected", "ALL", "", 0)
		for (j = 1; j <= h; j++) {
			g = HG[j]; w = W[g] + 0; c = w ? lv(MW[g], WW, WC) : "g"; if (w && c == "g") c = "y"
			d("in use", US[g] + 0 " connections"); d("waiting", w " clients"); d("longest", w ? dur(MW[g]) : "")
			if (w) d("!", "These clients wait for a server connection of this hostgroup: every one is in use, or no server answers.")
			z("HOSTGROUPS", 0, "hostgroup " g, w ? "waiting" : "ok", c, w ? w " waiting" : US[g] + 0 " in use", "H:" g, "", 0)
			for (i = 1; i <= n; i++) if (F[i, 2] == g) {
				k = F[i, 2] "|" F[i, 3] "|" F[i, 4]; st = tolower(F[i, 5]); gsub(/_/, " ", st)
				c = F[i, 5] == "ONLINE" ? "g" : F[i, 5] ~ /^SHUNNED/ ? "r" : "y"; full = MX[k] + 0 && F[i, 6] + 0 >= MX[k] + 0
				if (c == "g" && full) c = "y"
				d("in use", F[i, 6] " in use, " F[i, 7] " idle" (MX[k] + 0 ? ", at most " MX[k] : "")); d("opened", F[i, 8]); d("failed", F[i, 9]); d("queries", F[i, 10]); d("ping", ms(F[i, 11] / 1000)); d("weight", WG[k]); d("comment", CM[k])
				if (st == "shunned") d("!", "ProxySQL sends nothing there after too many errors; it tries again by itself.")
				if (full) d("!", "All its connections are in use (max_connections of the server in ProxySQL).")
				z("HOSTGROUPS", 1, F[i, 3] ":" F[i, 4], full && st == "online" ? "full" : st, c, F[i, 6] "/" (MX[k] + 0 ? MX[k] : "?") " in use", "S:" k, "", 0)
			}
		}
		note("ProxySQL does not say whether it is paused (PROXYSQL PAUSE closes its doors to new clients).")
	}' -v WW="${WAIT_W:-30}" -v WC="${WAIT_C:-300}" <<<"$QZ"
}

pl_settings_out() { # idx
	if [[ ${C_ENG[$1]} == pgbouncer ]]; then
		printf 'SHOW CONFIG;\nSHOW SERVERS;\nSHOW USERS;\n' | pl_client "$1" s 2>&1
	else
		# A password has no place on a screen: the names stay, the values go.
		printf '%s\n' "SELECT variable_name, CASE WHEN variable_name LIKE '%password%' OR variable_name LIKE '%credentials%' THEN '(hidden)' ELSE variable_value END AS value FROM runtime_global_variables ORDER BY 1; SELECT rule_id, active, match_digest, match_pattern, destination_hostgroup, apply FROM runtime_mysql_query_rules;" | pl_client "$1" s 2>&1
	fi
}

# --- Pause, resume ------------------------------------------------------------------------
pl_do() { # idx command seconds
	printf '%s;\n' "$2" | ut_tmo "$3" pl_client "$1" s 2>&1
}

pl_pause() { # t : on a database of PgBouncer, or the whole pooler
	local db="" w=pause on=0 what lim=$DB_QTMO
	((lim > 0)) || lim=60
	if ((SHEET == 1)); then
		sel_gi || return
		db=${Z_ID[$GI]#?:}
		# the row of a pool is DATABASE/USER, and both may hold a "/"
		[[ ${Z_ID[$GI]} != P:* ]] || db=${db%"/${Z_NAME[$GI]}"}
		on=${Z_BORN[$GI]:-0}
	fi
	DB_SHOW_PREFIX="${C_NAME[$CI]}> "
	if [[ ${C_ENG[$CI]} == proxysql ]]; then
		term_open "Pause / resume — $CURN"
		printf '  ProxySQL stops taking new clients; the ones it has go on. It does not say\n  which state it is in now.\n\n'
		ask_opt w "  pause or resume " pause
		case $w in
		pause) DB_SHOW="PROXYSQL PAUSE" ;;
		resume) DB_SHOW="PROXYSQL RESUME" ;;
		*)
			term_close "cancelled"
			return
			;;
		esac
		what=$CURN
	else
		if ((SHEET == 0)); then
			term_open "Pause / resume — every database of $CURN"
			ask_opt w "  pause or resume " pause
			[[ $w == resume ]] && on=1
			[[ $w == pause || $w == resume ]] || {
				term_close "cancelled"
				return
			}
			what="every database of $CURN"
		else
			db_qi postgres "$db"
			what=$db
			((on)) && w=resume
			if ((on)); then term_open "Resume — $db"; else term_open "Pause — $db"; fi
		fi
		if ((on)); then DB_SHOW=RESUME; else
			DB_SHOW=PAUSE
			printf '  New queries wait in PgBouncer, and what runs is let finish first: in transaction\n  mode the transactions, in session mode until the clients leave. So this can take\n  long; after %ss this stops waiting for it, and the pause stays in force.\n\n' "$lim"
		fi
		[[ -n $db ]] && DB_SHOW+=" $QI"
	fi
	if ! confirm_yes "  ${w} ${what}? [y/N] "; then
		term_close "cancelled"
		return
	fi
	printf '\n'
	run_shown pl_do "$CI" "$DB_SHOW" "$lim"
	if ((RC == 0)); then term_close "$what: ${w}d" "$GR"; else term_close "$w did not end well — see the output" "$RE"; fi
}

# --- Keys ------------------------------------------------------------------------------------
pl_act() { # key : 0 = done here (or has no meaning here), 1 = the tool's own action fits
	case $SHEET:$1 in
	[01]:t) if sr_rw; then pl_pause; fi ;;
	[0-5]:[R]) toast "a pooler's console takes no queries from here — e opens it" "$YE" ;;
	0:D | 1:[DUxidCaScPE] | [2-5]:[iDUxKdtPEXCcafS] | 0:[xUKPacfS]) toast "a pooler has nothing for $1 — t pauses and resumes, e opens its console" "$YE" ;;
	*) return 1 ;;
	esac
	return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'pooler.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
