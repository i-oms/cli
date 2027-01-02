#!/usr/bin/env bash
# ============================================================================
#  tools/db/insight.sh — the monitoring views of the db tool (AGENTS.md §5q
#  "Views"). Sourced by run.sh, never run.
#
#  SESSIONS  f   sessions → locks → transactions → replication → slow queries
#  OBJECTS   a   index advice (postgres, mysql, mariadb)
#  The views of advice.sh (settings, redis, growth, reclaimable space) use the
#  same frame.
#
#  A view is a list of its own on that sheet. Its queries run only when it is
#  opened (and, for locks, transactions and replication, every DB_AUTO s), in
#  the scan job, through db_qz like every other query. Each one reads catalog
#  and statistics views only, never a table's rows, and is bounded on the server
#  too: a client that gives up does not end its query. A part that fails is a row
#  of its own ("NOT READABLE"): it is never shown as "none found".
#
#  zv_job prints, after run.sh's M|view|kind|server|database:
#    Z|group|depth|name|state|code|aux|id|born|blocks|details   one row; details is
#        label US value US …; label "#x" opens a section, "!" is advice
#    M|znote|text   what to know about the figures (details, empty list)
#    M|zmsg|text    what an empty list means
# ============================================================================

SVIEW=s  # the view of SESSIONS: s l t r q (zv_views)
OADV=0   # OBJECTS: 1 = index advice, 2 = reclaimable space
TADV=0   # 1 = TABLES shows the growth
DADV=0   # 1 = DATABASES shows the settings view
SCAN_ZV="" # the view the running scan reads
ZFOR=""  # "view|server|database" the rows below belong to
ZTRY=""  # the last one asked for: a failed read is not repeated on its own
ZSEL=""  # id of the selected row, to find it again after a refresh
Z_GRP=() Z_DEP=() Z_NAME=() Z_ST=() Z_DC=() Z_AUX=() Z_ID=() Z_BORN=() Z_BLK=() Z_DET=()
Z_NOTE="" Z_MSG=""
ZUS=$'\037'

# Thresholds, shared by the views and --check (0 as the first one: not checked).
zv_limits() { # -> XACT_W/C IDLE_W/C PREP_W/C SLOT_W/C LAG_W/C WAIT_W/C (s; MB for slots) WRAP_W (% of the server's freeze age) WRAP_C (% of the hard limit)
	local v d
	for v in LAG:30:300 WAIT:30:300 XACT:3600:86400 IDLETX:600:14400 PREP:900:86400 WRAP:200:75 SLOT:1024:20480; do
		d=${v#*:} v=${v%%:*}
		zv_num "DB_${v}_WARN" "${d%:*}" "${v}_W"
		zv_num "DB_${v}_CRIT" "${d#*:}" "${v}_C"
	done
}
zv_num() { # env-variable default result-variable
	local n=${!1:-}
	[[ $n =~ ^[0-9]{1,9}$ ]] || n=$2
	printf -v "$3" '%s' "$((10#$n))"
}
zv_limits

zv_views() { # engine -> ZVS, the views of SESSIONS in the order of f
	case $1 in
	postgres | mysql | mariadb) ZVS=sltrq ;;
	redis) ZVS=srq ;;
	*) ZVS=s ;;
	esac
}

zv_cur() { # 0 when the current sheet shows a view -> ZV (and CI)
	ZV=""
	case $SHEET in
	1) if cur_ok && pl_is "${C_ENG[$CI]}"; then ZV=p; elif ((DADV)); then ZV=c; fi ;;
	2) ((TADV)) && ZV=g ;;
	3) case $OADV in 1) ZV=i ;; 2) ZV=b ;; esac ;;
	4) [[ $SVIEW == s ]] || ZV=$SVIEW ;;
	esac
	[[ -n $ZV ]] && cur_ok || {
		ZV=""
		return 1
	}
	[[ $ZV == c && ${C_ENG[$CI]} == redis ]] && ZV=m
	case $ZV:${C_ENG[$CI]} in
	[igb]:postgres | [igb]:mysql | [igb]:mariadb | g:sqlite | c:postgres | m:redis | p:pgbouncer | p:proxysql) return 0 ;;
	[igbcm]:*) ;;
	*)
		zv_views "${C_ENG[$CI]}"
		[[ $ZVS == *"$ZV"* ]] && return 0
		;;
	esac
	ZV=""
	return 1
}

zv_word() { # view -> ZW
	case $1 in
	l) ZW="locks: who blocks whom" ;;
	t) ZW="open transactions" ;;
	r) ZW="replication" ;;
	q) ZW="slowest queries" ;;
	i) ZW="index advice" ;;
	b) ZW="reclaimable space" ;;
	g) ZW="table growth" ;;
	c) ZW="extensions and settings" ;;
	m) ZW="memory, persistence and settings" ;;
	p) ZW="pools and waiting clients" ;;
	*) ZW="sessions" ;;
	esac
}

# --- SQL ----------------------------------------------------------------------
zq_secs() { # -> ZT, seconds a statement may take on the server: less than DB_TMO
	ZT=8
	[[ $DB_TMO =~ ^[0-9]{1,5}$ ]] && ((10#$DB_TMO < 10)) && ZT=$((10#$DB_TMO > 3 ? 10#$DB_TMO - 2 : 1))
	return 0
}

zq_pg() { # sql... : each in a read-only transaction of its own with time limits -> ZQ
	# SET LOCAL, not SET: behind a pooler a session setting would stay for the next
	# client. {{x}} is x as text on one line, without the separator.
	local s
	zq_secs
	ZQ=""
	for s in "$@"; do
		s=${s//'{{'/"replace(regexp_replace(coalesce(("}
		s=${s//'}}'/")::text,''),'[[:cntrl:]]+',' ','g'),'|','!')"}
		ZQ+="begin transaction read only;"$'\n'"set local statement_timeout='${ZT}s'; set local lock_timeout='500ms';"$'\n'"$s"$'\n'"commit;"$'\n'
	done
}

# One SET each server understands: the first part is for MySQL 5.7+ (MariaDB
# skips comments of those versions), the second for MariaDB alone.
zq_my() { # sql -> ZQ
	zq_secs
	ZQ="SET SESSION lock_wait_timeout=1 /*!50708 , max_execution_time=${ZT}000 */ /*M!100101 , max_statement_time=${ZT} */;"$'\n'"$1"
}

my_kind() { # idx -> MYK: maria | new (SHOW REPLICA STATUS, 8.0.22+) | 8 | old
	local v=${C_VER[$1]:-} a b c
	IFS=. read -r a b c <<<"${v%%-*}"
	[[ $a =~ ^[0-9]{1,4}$ && $b =~ ^[0-9]{1,4}$ ]] || a=0 b=0
	c=${c%%[!0-9]*}
	MYK=old
	if [[ ${C_ENG[$1]} == mariadb ]] || ((a >= 10)); then
		MYK=maria
	elif ((a > 8 || (a == 8 && (b > 0 || ${c:-0} >= 22)))); then
		MYK=new
	elif ((a == 8)); then MYK=8; fi
}

# awk shared by the views: d() collects details, z() prints a row.
ZV_AWK='
function cl(s) { gsub(/[\001-\037\177]|\302[\200-\237]/, " ", s); gsub(/\|/, "!", s); return s }
function d(l, v) { if (v != "") D = D l "\037" cl(v) "\037" }
function z(g, dep, n, st, c, aux, id, born, blk) {
	print "Z|" g "|" dep "|" cl(n) "|" cl(st) "|" c "|" cl(aux) "|" cl(id) "|" cl(born) "|" blk "|" D
	D = ""
}
function dur(s) {
	if (s == "" || s + 0 < 0) return "?"
	s = int(s)
	if (s < 60) return s "s"
	if (s < 3600) return int(s / 60) "m"
	if (s < 86400) return int(s / 3600) "h" int(s % 3600 / 60) "m"
	return int(s / 86400) "d" int(s % 86400 / 3600) "h"
}
function ms(x) {
	if (x == "") return "?"
	if (x < 10) return sprintf("%.2fms", x)
	if (x < 1000) return sprintf("%.0fms", x)
	if (x < 60000) return sprintf("%.1fs", x / 1000)
	return dur(x / 1000)
}
function by(b) {
	if (b == "") return "?"
	b += 0 # a piece of a longer string would be compared as text
	if (b < 0) b = 0
	if (b < 1024) return sprintf("%.0fB", b)
	if (b < 1048576) return sprintf("%.1fK", b / 1024)
	if (b < 1073741824) return sprintf("%.1fM", b / 1048576)
	return sprintf("%.1fG", b / 1073741824)
}
function num(n) {
	if (n == "") return "?"
	n += 0
	if (n < 10000) return sprintf("%.0f", n)
	if (n < 1000000) return sprintf("%.0fk", n / 1000)
	return sprintf("%.1fM", n / 1000000)
}
function lv(x, w, c) { return x + 0 >= c ? "r" : x + 0 >= w ? "y" : "g" }
function note(s) { print "M|znote|" cl(s) }
function msg(s) { print "M|zmsg|" cl(s) }
'

zv_awk() { # program [-v name=value]... ; stdin: rows
	local p=$1
	shift
	LC_ALL=C awk -F'|' "$@" "$ZV_AWK$p"
}

zv_err() { # what text : a part that could not be read, as a row
	local w=$1 t=${2//[[:cntrl:]]/ }
	t=${t//|/!}
	[[ -n $t ]] || t="no answer from the server"
	case $t in
	*denied* | *"must be superuser"* | *privilege*) t+=" — this login may not read it" ;;
	*XAER_RMERR*) t+=" — XA RECOVER needs the XA_RECOVER_ADMIN privilege" ;;
	*"statement timeout"* | *"execution time exceeded"* | *max_statement_time* | *"timed out after"*) t+=" — stopped so that the server is not held up" ;;
	esac
	printf 'Z|NOT READABLE|0|%s|error|r||||0|#error\037%s\037\n' "$w" "$t"
}

zv_bad() { # -> ZE, the first error line of QZE ("" when there is none)
	local l
	ZE=""
	while IFS= read -r l; do
		case $l in *ERROR* | *FATAL* | *"timed out"* | *denied*)
			ZE=${l%$'\r'}
			return 0
			;;
		esac
	done <<<"$QZE"
	return 0
}

zv_ask() { # idx db what sql [client-option...] -> QZ; prints the error row, 1 when nothing came back
	local rc
	db_qz "$1" "$2" "$4" "${@:5}"
	rc=$?
	zv_bad
	((rc)) && [[ -z $ZE ]] && ZE=${QZE%%$'\n'*}
	[[ -n $ZE ]] && zv_err "$3" "$ZE"
	return "$rc"
}

zv_job() { # idx db view : its Z / M lines
	case $3:${C_ENG[$1]} in
	l:postgres) zv_lock_pg "$1" "$2" ;;
	l:*) zv_lock_my "$1" ;;
	t:postgres) zv_tx_pg "$1" ;;
	t:*) zv_tx_my "$1" ;;
	r:postgres) zv_repl_pg "$1" ;;
	r:redis) zv_repl_rd "$1" ;;
	r:*) zv_repl_my "$1" ;;
	q:postgres) zv_slow_pg "$1" "$2" ;;
	q:redis) zv_slow_rd "$1" ;;
	q:*) zv_slow_my "$1" ;;
	i:postgres) zv_idx_pg "$1" "$2" ;;
	i:*) zv_idx_my "$1" "$2" ;;
	b:postgres) ad_bloat_pg "$1" "$2" ;;
	b:*) ad_bloat_my "$1" "$2" ;;
	g:*) ad_grow_job "$1" "$2" ;;
	c:*) ad_conf_pg "$1" "$2" ;;
	m:*) ad_redis "$1" "$2" ;;
	p:*) pl_pools "$1" ;;
	esac | zv_hush
}

zv_hush() { # a statement that names a password or key is not shown (q_secret)
	local l a b
	while IFS= read -r l; do
		if [[ $l == *"#query$ZUS"* ]]; then
			a=${l#*"#query$ZUS"}
			a=${a%%"$ZUS"*}
			if q_secret "$a"; then
				b="(hidden: it names a password or key)"
				l=${l/"#query$ZUS$a"/"#query$ZUS$b"}
				# the slow queries carry the text as their name as well
				[[ $l == "Z||0|$a|"* ]] && l="Z||0|$b|${l#"Z||0|$a|"}"
			fi
		fi
		printf '%s\n' "$l"
	done
}

# --- Locks ----------------------------------------------------------------------
# S|pid|born|user|db|client|state|open for|state for|waits for|what|kind|blockers|app|query
# B|waiter|blocker|waits for   G|waiter|gid|age|owner|db
# pg_blocking_pids takes the lock manager's locks for a moment, so it is asked
# once for each waiting session (at most 200), and only while the view is open.
# It names the leader of parallel workers, and 0 for a prepared transaction.
SQL_PG_LOCKS="with w as (select pid, min(locktype||' '||mode||case when locktype in ('relation','extend','page','tuple') then ' on '||case when database = (select oid from pg_database where datname=current_database()) then relation::regclass::text else 'relation '||relation end else '' end) as what, min((to_jsonb(l)->>'waitstart')::timestamptz) as since from pg_locks l where not granted and pid is not null group by pid limit 200),
b as (select w.*, pg_blocking_pids(pid) as by from w),
i as (select pid from b union select unnest(by) from b)
select 'S', a.pid, extract(epoch from a.backend_start)::text, {{a.usename}}, {{a.datname}}, coalesce(host(a.client_addr),'local'), coalesce(a.state,''), extract(epoch from now()-a.xact_start)::bigint, extract(epoch from now()-a.state_change)::bigint, case when b.pid is null then '' else coalesce(extract(epoch from now()-coalesce(b.since,a.query_start))::bigint::text,'-1') end, {{b.what}}, coalesce(a.backend_type,''), array_to_string(b.by,' '), {{a.application_name}}, coalesce(to_jsonb(a)->>'leader_pid',''), {{left(a.query,2000)}} from pg_stat_activity a left join b on b.pid=a.pid where a.pid in (select pid from i);"
# A prepared transaction holds its locks without a session. Its own transaction
# lock says which virtual transaction it has, and so which locks are its.
SQL_PG_LOCKS_PREP="select distinct 'G', l.pid, {{p.gid}}, extract(epoch from now()-p.prepared)::bigint, {{p.owner}}, {{p.database}} from pg_locks l join pg_locks h on h.granted and h.pid is null and h.locktype=l.locktype and h.database is not distinct from l.database and h.relation is not distinct from l.relation and h.page is not distinct from l.page and h.tuple is not distinct from l.tuple and h.transactionid is not distinct from l.transactionid and h.classid is not distinct from l.classid and h.objid is not distinct from l.objid and h.objsubid is not distinct from l.objsubid join pg_locks x on x.pid is null and x.locktype='transactionid' and x.virtualtransaction=h.virtualtransaction join pg_prepared_xacts p on p.transaction=x.transactionid where not l.granted limit 200;"

zv_lock_pg() { # idx db
	zq_pg "$SQL_PG_LOCKS" "$SQL_PG_LOCKS_PREP"
	zv_ask "$1" "$2" "lock waits" "$ZQ" || return 0
	zv_tree 1 <<<"$QZ"
}

# InnoDB row locks, then table (metadata) locks. MariaDB and MySQL before 8 have
# the first in information_schema; only MySQL shows who holds a metadata lock. A
# blocker is named only when the two lock types exclude each other.
zq_my_edges() { # idx [blocker-id] -> ZE_SQL, the B rows
	local w="" x="'EXCLUSIVE','SHARED_NO_READ_WRITE'"
	my_kind "$1"
	[[ -n ${2:-} ]] && w=" AND b.trx_mysql_thread_id=$2"
	if [[ $MYK == maria || $MYK == old ]]; then
		ZE_SQL="SELECT DISTINCT 'B', r.trx_mysql_thread_id, b.trx_mysql_thread_id, TIMESTAMPDIFF(SECOND,r.trx_wait_started,NOW()), b.trx_id, TIMESTAMPDIFF(SECOND,b.trx_started,NOW()) FROM information_schema.INNODB_LOCK_WAITS w JOIN information_schema.INNODB_TRX r ON r.trx_id=w.requesting_trx_id JOIN information_schema.INNODB_TRX b ON b.trx_id=w.blocking_trx_id WHERE 1=1$w LIMIT 500;"
		return
	fi
	ZE_SQL="SELECT DISTINCT 'B', r.trx_mysql_thread_id, b.trx_mysql_thread_id, TIMESTAMPDIFF(SECOND,r.trx_wait_started,NOW()), b.trx_id, TIMESTAMPDIFF(SECOND,b.trx_started,NOW()) FROM performance_schema.data_lock_waits w JOIN information_schema.INNODB_TRX r ON r.trx_id=w.REQUESTING_ENGINE_TRANSACTION_ID JOIN information_schema.INNODB_TRX b ON b.trx_id=w.BLOCKING_ENGINE_TRANSACTION_ID WHERE 1=1$w LIMIT 500;"
	w=""
	[[ -n ${2:-} ]] && w=" AND tg.PROCESSLIST_ID=$2"
	ZE_SQL+=$'\n'"SELECT DISTINCT 'B', tp.PROCESSLIST_ID, tg.PROCESSLIST_ID, tp.PROCESSLIST_TIME, '', '' FROM performance_schema.metadata_locks p JOIN performance_schema.metadata_locks g ON g.OBJECT_TYPE=p.OBJECT_TYPE AND g.OBJECT_SCHEMA=p.OBJECT_SCHEMA AND g.OBJECT_NAME=p.OBJECT_NAME AND g.OWNER_THREAD_ID<>p.OWNER_THREAD_ID AND ((g.LOCK_STATUS='GRANTED' AND (p.LOCK_TYPE IN ($x) OR g.LOCK_TYPE IN ($x))) OR (g.LOCK_STATUS='PENDING' AND g.LOCK_TYPE IN ($x) AND p.LOCK_TYPE NOT IN ($x))) JOIN performance_schema.threads tp ON tp.THREAD_ID=p.OWNER_THREAD_ID JOIN performance_schema.threads tg ON tg.THREAD_ID=g.OWNER_THREAD_ID WHERE p.LOCK_STATUS='PENDING' AND p.OBJECT_TYPE='TABLE'$w LIMIT 500;"
}
SQL_MY_LOCK_S="SELECT 'S', p.ID, '', IFNULL(p.USER,''), IFNULL(p.DB,''), IFNULL(p.HOST,''), IF(t.trx_id IS NOT NULL AND p.COMMAND='Sleep','idle in transaction',IFNULL(p.COMMAND,'')), IFNULL(TIMESTAMPDIFF(SECOND,t.trx_started,NOW()),''), p.TIME, IF(t.trx_state='LOCK WAIT',TIMESTAMPDIFF(SECOND,t.trx_wait_started,NOW()),IF(p.STATE LIKE 'Waiting for%lock%',p.TIME,'')), IF(t.trx_state='LOCK WAIT','row lock',IFNULL(p.STATE,'')), '', '', '', '', IFNULL(LEFT(p.INFO,2000),'') FROM information_schema.PROCESSLIST p LEFT JOIN information_schema.INNODB_TRX t ON t.trx_mysql_thread_id=p.ID WHERE t.trx_id IS NOT NULL OR p.STATE LIKE 'Waiting for%lock%' LIMIT 1000;"

zv_lock_my() { # idx
	zq_my_edges "$1"
	zq_my "$SQL_MY_LOCK_S"$'\n'"SELECT 'V', @@performance_schema;"$'\n'"$ZE_SQL"
	zv_ask "$1" "" "lock waits" "$ZQ" || return 0
	[[ $MYK == new || $MYK == 8 ]] && [[ $'\n'$QZ$'\n' == *$'\n''V|0'$'\n'* ]] &&
		printf 'M|znote|performance_schema is off on this server, so it cannot say who blocks whom: only the waiting sessions are listed.\n'
	[[ $MYK == maria || $MYK == old ]] &&
		printf 'M|znote|Row locks only: this server does not say who holds a table (metadata) lock.\n'
	zv_tree <<<"$QZ"
}

# Every waiting session once, below the first blocker found from the root down:
# a queue on one lock would give a tree that grows with every path through it.
# Its other blockers are in the details. A circle has no root: it is opened at one
# of its own members.
zv_tree() { # [1 = postgres] ; stdin: S / B / G rows
	zv_awk '
	function edge(w, b) {
		if (w == b || (w, b) in E) return
		E[w, b] = 1; nb[w]++; BL[w, nb[w]] = b; nc[b]++; CH[b, nc[b]] = w
	}
	function bfs(r,   q, h, t, n, i, c) {
		h = t = 1; q[1] = r; seen[r] = 1; dep[r] = 0; root[r] = r
		while (h <= t) {
			n = q[h++]
			for (i = 1; i <= nc[n]; i++) {
				c = CH[n, i]
				if (c in seen) continue
				seen[c] = 1; par[c] = n; dep[c] = dep[n] + 1; root[c] = r
				nk[n]++; KID[n, nk[n]] = c; q[++t] = c
			}
		}
		for (i = t; i > 1; i--) { c = q[i]; sub_[par[c]] += sub_[c] + 1; if (wl[c] > wl[par[c]]) wl[par[c]] = wl[c] }
	}
	function show(n,   i, st, c, k, oth) {
		# gawk 5.2 takes an element nobody set for an array when it is passed on twice
		if (!(n in BO)) BO[n] = ""
		if (!(n in ST)) ST[n] = ""
		# all it blocks may stand below another blocker already
		if (!dep[n] && !sub_[n]) for (i = 1; i <= nc[n]; i++) if (wl[CH[n, i]] > wl[n]) wl[n] = wl[CH[n, i]]
		c = dep[n] ? (W[n] == "" ? "y" : lv(W[n], ww, wc)) : lv(wl[n], ww, wc)
		st = W[n] != "" ? "waits " dur(W[n]) : "blocks " (sub_[n] ? sub_[n] : nc[n])
		if (!dep[n] && cyc[n]) st = "circle"
		d("what", ty[n] != "" && ty[n] != "client backend" ? ty[n] : "")
		d("user", U[n]); d("database", DB[n]); d("client", CLI[n]); d("app", AP[n])
		d("session", ST[n]); d("for", IDL[n] != "" ? dur(IDL[n]) : "")
		d("tx open", XA[n] != "" ? dur(XA[n]) : "")
		if (W[n] != "") { d("waits", dur(W[n])); d("#waits for", WH[n]) }
		if (sub_[n]) d("blocks", sub_[n] " session" (sub_[n] > 1 ? "s" : "") ", the longest for " dur(wl[n]))
		else if (!dep[n]) d("blocks", nc[n] " session" (nc[n] > 1 ? "s" : "") ", listed below another blocker")
		if (dep[n]) { d("held by", nm(par[n])); if (root[n] != par[n]) d("root", nm(root[n])) }
		oth = ""
		for (i = 1; i <= nb[n]; i++) if (BL[n, i] != par[n]) { if (++k <= 10) oth = oth (oth == "" ? "" : ", ") nm(BL[n, i]) }
		if (k > 10) oth = oth " and " (k - 10) " more"
		if (dep[n] || cyc[n]) d("#also held by", oth)
		if (Q[n] != "") d("#query", Q[n])
		if (n ~ /^P:/) d("!", "A prepared transaction has no session to end: it holds its locks until somebody runs " (pg ? "COMMIT PREPARED or ROLLBACK PREPARED with its name in its database" : "XA COMMIT or XA ROLLBACK (XA RECOVER lists them)") ". The program that prepared it decides which.")
		else if (n == "?") d("!", "Something holds the lock, but this server or this login does not show what.")
		else if (cyc[n]) d("!", "These sessions wait for each other. The server ends such a circle by itself by cancelling one of them.")
		else if (!dep[n]) {
			if (pg && ST[n] == "") d("!", "This login may not see what the session does (pg_read_all_stats shows it), so K does not touch it.")
			else if (ST[n] ~ /^idle in transaction/) d("!", "K cancels a running query, and this session runs none: it only holds its transaction open. K a second time ends the session; what it has not committed is rolled back and the locks are free.")
			else d("!", "K cancels its query: the session stays, its transaction fails and lets go of the locks once the program rolls back. K a second time ends the session.")
		}
		z("", dep[n], nm(n), st, c, n ~ /^P:/ ? "prepared" : ST[n] ~ /^idle in tr/ ? "idle in tx" : ST[n], n, BO[n], nc[n] + 0)
		for (i = 1; i <= nk[n]; i++) show(KID[n, i])
	}
	function nm(n) {
		if (n ~ /^P:/) return "prepared " substr(n, 3)
		if (n == "?") return "not visible"
		return n (U[n] != "" ? " " U[n] : "")
	}
	$1 == "S" {
		n = $2; id[++N] = n; BO[n] = $3; U[n] = $4; DB[n] = $5; CLI[n] = $6; ST[n] = $7; XA[n] = $8; IDL[n] = $9
		if ($10 != "") { W[n] = $10; wl[n] = $10 }
		WH[n] = $11; ty[n] = $12; AP[n] = $14; Q[n] = $16
		if ($15 != "" && $15 != n) AP[n] = AP[n] " (worker of " $15 ")"
		k = split($13, a, " ")
		for (i = 1; i <= k; i++) { if (a[i] == 0) prep[n] = 1; else edge(n, a[i]) }
	}
	$1 == "B" {
		b = $3
		if (b == 0) { b = "P:transaction " $5; XA[b] = $6; ST[b] = "prepared" }
		edge($2, b); if (W[$2] == "") { W[$2] = $4; wl[$2] = $4 }
	}
	$1 == "G" && ($2 in prep) {
		b = "P:" $3; XA[b] = $4; U[b] = $5; DB[b] = $6; ST[b] = "prepared"; edge($2, b); prep[$2] = 2
	}
	END {
		for (i = 1; i <= N; i++) { n = id[i]; if (prep[n] == 1 || (W[n] != "" && !nb[n])) edge(n, "?") }
		for (k in E) { split(k, a, SUBSEP); if (!(a[2] in nb) && !(a[2] in isr)) { isr[a[2]] = 1; R[++nr] = a[2] } }
		# a fixed order: the roots as numbers, then by how much they hold up
		for (i = 2; i <= nr; i++) for (j = i; j > 1 && R[j] + 0 < R[j - 1] + 0; j--) { t = R[j]; R[j] = R[j - 1]; R[j - 1] = t }
		for (i = 1; i <= nr; i++) bfs(R[i])
		for (i = 1; i <= N; i++) {
			n = id[i]
			if (!nb[n] || (n in seen)) continue
			for (k in on) delete on[k]
			while (!(n in on)) { on[n] = 1; n = BL[n, 1] }
			cyc[n] = 1; R[++nr] = n; bfs(n)
		}
		for (i = 2; i <= nr; i++) for (j = i; j > 1 && sub_[R[j]] > sub_[R[j - 1]]; j--) { t = R[j]; R[j] = R[j - 1]; R[j - 1] = t }
		for (i = 1; i <= nr; i++) show(R[i])
		msg("no session waits for a lock")
	}' -v ww="$WAIT_W" -v wc="$WAIT_C" -v pg="${1:-0}"
}

# --- Transactions, prepared ones, wraparound ------------------------------------------
# S|pid|born|user|db|client|state|open for|state for|xid kept|app|query
# P|gid|age|owner|db|xid   A|db|xid age|multixact age|freeze max|multixact freeze max   H|hidden
SQL_PG_TX="select 'S', pid, extract(epoch from backend_start)::text, {{usename}}, {{datname}}, coalesce(host(client_addr),'local'), coalesce(state,''), extract(epoch from now()-xact_start)::bigint, extract(epoch from now()-state_change)::bigint, age(backend_xmin), {{application_name}}, {{left(query,2000)}} from pg_stat_activity where backend_type='client backend' and pid<>pg_backend_pid() and now()-xact_start >= interval '1 minute' order by xact_start limit 200;"
SQL_PG_HID="select 'H', count(*) from pg_stat_activity where usename is not null and (backend_type is null or query='<insufficient privilege>');"
SQL_PG_PREP="select 'P', {{gid}}, extract(epoch from now()-prepared)::bigint, {{owner}}, {{database}}, transaction from pg_prepared_xacts order by prepared limit 200;"
SQL_PG_WRAP="select 'A', {{datname}}, age(datfrozenxid), mxid_age(datminmxid), current_setting('autovacuum_freeze_max_age'), current_setting('autovacuum_multixact_freeze_max_age') from pg_database order by greatest(age(datfrozenxid),mxid_age(datminmxid)) desc limit 200;"
SQL_MY_TX="SELECT 'S', t.trx_mysql_thread_id, '', IFNULL(p.USER,''), IFNULL(p.DB,''), IFNULL(p.HOST,''), IF(t.trx_mysql_thread_id=0,'prepared',IF(p.COMMAND='Sleep','idle in transaction',IFNULL(p.COMMAND,''))), TIMESTAMPDIFF(SECOND,t.trx_started,NOW()), IFNULL(p.TIME,''), t.trx_rows_modified, '', IFNULL(LEFT(p.INFO,2000),''), t.trx_id FROM information_schema.INNODB_TRX t LEFT JOIN information_schema.PROCESSLIST p ON p.ID=t.trx_mysql_thread_id WHERE t.trx_started <= NOW() - INTERVAL 1 MINUTE ORDER BY t.trx_started LIMIT 200;"

zv_tx_pg() { # idx
	zq_pg "$SQL_PG_TX" "$SQL_PG_HID" "$SQL_PG_PREP" "$SQL_PG_WRAP"
	zv_ask "$1" "${C_DB[$1]}" "transactions" "$ZQ" || return 0
	zv_tx <<<"$QZ"
}
zv_tx_my() { # idx
	zq_my "$SQL_MY_TX"
	zv_ask "$1" "" "transactions" "$ZQ" && zv_tx <<<"$QZ"
	# Its own run: a login without the right still sees the sessions above.
	zq_my $'SELECT \'XA\';\nXA RECOVER;'
	zv_ask "$1" "" "prepared (XA) transactions" "$ZQ" || return 0
	zv_awk '
	$1 == "XA" { on = 1; next }
	on && NF >= 4 {
		d("format", $1)
		d("!", "An XA transaction that was prepared and never finished keeps its locks and its undo log, also over a restart. XA COMMIT or XA ROLLBACK with its id ends it; the transaction manager that made it decides which. The server does not say how old it is.")
		z("PREPARED", 0, $4, "XA", "y", "", "P:" $4, "", 0)
	}' <<<"$QZ"
}

zv_tx() { # stdin: S P A H rows
	zv_awk '
	$1 == "S" {
		idle = $7 ~ /^idle in transaction/
		if ($7 == "prepared") {
			d("tx open", dur($8)); d("rows", $10)
			d("!", "This transaction has no session any more: it was prepared (XA) and waits for XA COMMIT or XA ROLLBACK.")
			z("OPEN FOR A MINUTE OR MORE", 0, "transaction " $13, dur($8), lv($8, pw, pc), "prepared", "P:" $13, "", 0)
			next
		}
		c = idle ? lv($9, iw, ic) : "g"
		x = lv($8, xw, xc)
		if (x == "r" || (x == "y" && c == "g")) c = x
		d("user", $4); d("database", $5); d("client", $6); d("app", $11)
		d("session", $7); d("for", $9 == "" ? "" : dur($9)); d("tx open", dur($8))
		if ($3 != "" && $10 != "") d("xids", num($10) " behind: vacuum keeps what is younger")
		else if ($3 == "") d("rows", $10 " changed")
		if ($12 != "") d("#query", $12)
		if (idle) d("!", "It waits for its program, not for the database. Until the transaction ends its locks stay, and vacuum or purge cannot remove the rows it may still see. K has no query to cancel here; K a second time ends the session and rolls back.")
		z("OPEN FOR A MINUTE OR MORE", 0, $2 " " $4, dur($8), c, idle ? "idle in tx" : $7, $2, $3, 0)
	}
	$1 == "P" {
		d("owner", $4); d("database", $5); d("age", dur($3)); d("xid", $6)
		d("!", "A prepared transaction belongs to no session and survives a restart. It keeps its locks and holds back vacuum until COMMIT PREPARED or ROLLBACK PREPARED is run in its database. The program that prepared it decides which.")
		z("PREPARED", 0, $2, dur($3), lv($3, pw, pc), $5, "P:" $2, "", 0)
	}
	$1 == "H" && $2 > 0 { note($2 " sessions of other users are hidden from this login (pg_read_all_stats shows them), so this list may be incomplete.") }
	$1 == "A" {
		# Autovacuum starts at the freeze age: a figure a little above it is normal.
		p = $3 * 100 / 2147483648; m = $4 * 100 / 2147483648
		pf = $3 * 100 / ($5 > 0 ? $5 : 1); mf = $4 * 100 / ($6 > 0 ? $6 : 1)
		c = (p >= rc || m >= rc) ? "r" : (pf >= rw || mf >= rw) ? "y" : "g"
		w = p > m ? p : m
		d("xid age", num($3) " of 2147M"); d("", sprintf("%.0f%% of the freeze age %s", pf, num($5)))
		d("multixact", num($4) " of 2147M"); d("", sprintf("%.0f%% of the freeze age %s", mf, num($6)))
		if (c != "g") d("!", "Autovacuum should have frozen this database by now. Look for what holds it back: an old transaction or prepared transaction above, a replication slot, or a table autovacuum cannot finish. At the hard limit the server refuses every write.")
		else d("!", "At 100% of the freeze age autovacuum starts a freeze run by itself: normal. At the hard limit of 2147M the server refuses every write.")
		z("WRAPAROUND", 0, $2, sprintf("%.0f%%", w), c, m > p ? num($4) " multi" : num($3) " xids", "A:" $2, "", 0)
	}
	END { msg("no transaction is open for a minute or more") }' \
		-v xw="$XACT_W" -v xc="$XACT_C" -v iw="$IDLETX_W" -v ic="$IDLETX_C" -v pw="$PREP_W" -v pc="$PREP_C" -v rw="$WRAP_W" -v rc="$WRAP_C"
}

# --- Replication --------------------------------------------------------------------
# R|receiver status ("" none, ? hidden)|source|bytes not replayed|seconds since the last
#   replayed transaction|bytes behind the source|paused
# C|name|client|state|sync|bytes behind|write lag|replay lag|backend start
# L|slot|type|plugin|database|active|bytes held|wal_status|bytes to the limit|inactive s|reason|bytes unconfirmed|temporary
PG_LSN="(select case when pg_is_in_recovery() then coalesce(pg_last_wal_receive_lsn(),pg_last_wal_replay_lsn()) else pg_current_wal_lsn() end)"
SQL_PG_RECV="select 'R', coalesce((select coalesce(w.status,'?') from pg_stat_wal_receiver w limit 1),''), {{(select to_jsonb(w)->>'sender_host' from pg_stat_wal_receiver w limit 1)}}, pg_wal_lsn_diff(pg_last_wal_receive_lsn(),pg_last_wal_replay_lsn()), extract(epoch from now()-pg_last_xact_replay_timestamp())::bigint, (select pg_wal_lsn_diff(w.latest_end_lsn,pg_last_wal_replay_lsn()) from pg_stat_wal_receiver w limit 1), case when pg_is_in_recovery() then pg_is_wal_replay_paused() end where pg_is_in_recovery();"
SQL_PG_SEND="select 'C', {{coalesce(nullif(application_name,''),host(client_addr),'?')}}, coalesce(host(client_addr),'local'), coalesce(state,'?'), coalesce(sync_state,''), pg_wal_lsn_diff($PG_LSN,replay_lsn), extract(epoch from write_lag)::bigint, extract(epoch from replay_lag)::bigint, extract(epoch from now()-backend_start)::bigint from pg_stat_replication where state is distinct from 'backup' order by 6 desc nulls last limit 200;"
SQL_PG_SLOT="select 'L', slot_name, slot_type, coalesce(plugin,''), {{database}}, active, pg_wal_lsn_diff($PG_LSN,restart_lsn), coalesce(to_jsonb(s)->>'wal_status',''), coalesce(to_jsonb(s)->>'safe_wal_size',''), extract(epoch from now()-(to_jsonb(s)->>'inactive_since')::timestamptz)::bigint, coalesce(to_jsonb(s)->>'invalidation_reason',''), pg_wal_lsn_diff($PG_LSN,confirmed_flush_lsn), temporary from pg_replication_slots s order by 7 desc nulls last limit 200;"

zv_repl_pg() { # idx
	zq_pg "$SQL_PG_RECV" "$SQL_PG_SEND" "$SQL_PG_SLOT" "select 'K', coalesce(current_setting('max_slot_wal_keep_size',true),'');"
	zv_ask "$1" "${C_DB[$1]}" "replication" "$ZQ" || return 0
	zv_awk '
	$1 == "K" { if ($2 == "-1") note("max_slot_wal_keep_size is -1: a slot nobody reads keeps WAL until the disk is full.") 
		else if ($2 != "") note("max_slot_wal_keep_size is " $2 ": a slot that holds more loses its WAL and becomes useless.") }
	$1 == "R" {
		b = $4; hid = $2 == "?"
		c = "g"; s = b + 0 <= 0 ? 0 : $5
		if ($2 == "") { st = "not connected"; c = "r" }
		else if (hid) { st = "hidden"; c = "y" }
		else if (b == "") { st = "unknown"; c = "y" }
		else if (s == 0) st = "caught up"
		else { st = "late " dur(s); c = lv(s, lw, lc) }
		if ($7 == "t") { st = "paused"; c = "y" }
		d("source", $3); d("receiver", $2 == "" ? "none running" : hid ? "hidden from this login" : $2)
		d("to replay", by(b)); d("behind", $6 == "" ? "" : by($6) " of what the source last reported")
		d("last tx", $5 == "" ? "" : dur($5) " ago")
		if ($2 == "") d("!", "No WAL receiver runs: this replica gets nothing new from its source (it may still read an archive). What it has may be old.")
		else if (s == 0 && $5 > lw) d("!", "Everything received is replayed. The last transaction is old because the source wrote nothing since, not because this replica is late.")
		if ($7 == "t") d("!", "Replay is paused (pg_wal_replay_resume() goes on).")
		z("THIS SERVER IS A REPLICA", 0, $3 == "" ? "from its source" : "from " $3, st, c, by(b), "R", "", 0)
	}
	$1 == "C" {
		n++; c = "g"
		if ($4 == "?") { st = "hidden"; c = "y" }
		else if ($4 != "streaming") { st = $4; c = "y" }
		else if ($6 + 0 <= 0) st = "caught up"
		else if ($8 == "") st = "no delay known"
		else { st = "late " dur($8); c = lv($8, lw, lc) }
		d("client", $3); d("state", $4 == "?" ? "hidden from this login" : $4); d("sync", $5)
		d("behind", $6 == "" ? "" : by($6)); d("replay", $8 == "" ? "" : dur($8)); d("write", $7 == "" ? "" : dur($7)); d("up", $9 == "" ? "" : dur($9))
		if ($8 == "" && $4 == "streaming") d("!", "No time is measured while nothing new is written: the replica is idle, and the bytes say whether it is late.")
		if ($4 == "catchup") d("!", "It reads older WAL to catch up with this server.")
		z("REPLICAS OF THIS SERVER", 0, $2, st, c, $6 == "" ? "" : by($6), "C:" $2 ":" $3, "", 0)
	}
	$1 == "L" {
		mb = $7 / 1048576; lost = $8 == "lost" || $11 != ""
		c = $6 == "t" && !lost && $8 != "unreserved" ? "g" : $6 != "t" && sw && mb >= sc ? "r" : "y"
		st = lost ? "lost" : $6 == "t" ? "active" : "inactive"
		d("type", $3 ($4 == "" ? "" : " · " $4) ($13 == "t" ? " · temporary" : "")); d("database", $5)
		d("holds", $7 == "" ? "no WAL" : by($7) " of WAL"); d("status", $8); d("limit in", $9 == "" ? "" : by($9))
		d("inactive", $10 == "" || $6 == "t" ? "" : "for " dur($10)); d("reason", $11)
		d("unread", $12 == "" ? "" : by($12))
		if (lost) d("!", "The WAL this slot needs is gone: whoever read it cannot go on and has to be set up again.")
		else if ($6 != "t" && $7 != "") d("!", "Nobody reads this slot, and the server keeps every WAL file from its position on until the disk is full" ($5 != "" ? ", and old rows of the system catalog with it" : "") ". If its replica or consumer is gone for good, drop the slot; if it comes back, it goes on from here.")
		z("REPLICATION SLOTS", 0, $2, st, c, $7 == "" ? "-" : by($7), "L:" $2, "", 0)
	}
	END { msg("no replica, no replication slot, and this server is no replica") }' \
		-v lw="$LAG_W" -v lc="$LAG_C" -v sw="$SLOT_W" -v sc="$SLOT_C" <<<"$QZ"
}

# The replica status by column name: the places differ between servers and versions.
# -> L|channel|host|port|io|sql|seconds|log read|pos read|log run|pos run|io errno|io error|sql errno|sql error|delay|doing
MY_REPL_AWK='
/^(Connection_name|Replica_IO_State|Slave_IO_State)\|/ {
	for (i in P) delete P[i]
	for (i = 1; i <= NF; i++) { h = $i; sub(/Replica_/, "Slave_", h); sub(/_Source/, "_Master", h); sub(/^Source_/, "Master_", h); P[h] = i }
	on = 1; next
}
function f(n) { return n in P ? ($(P[n]) == "NULL" ? "" : $(P[n])) : "" }
on && NF >= 30 {
	ch = f("Connection_name"); if (ch == "") ch = f("Channel_Name")
	print "L|" ch "|" f("Master_Host") "|" f("Master_Port") "|" f("Slave_IO_Running") "|" f("Slave_SQL_Running") "|" f("Seconds_Behind_Master") "|" f("Master_Log_File") "|" f("Read_Master_Log_Pos") "|" f("Relay_Master_Log_File") "|" f("Exec_Master_Log_Pos") "|" f("Last_IO_Errno") "|" f("Last_IO_Error") "|" f("Last_SQL_Errno") "|" f("Last_SQL_Error") "|" f("SQL_Delay") "|" f("Slave_SQL_Running_State")
	next
}
{ on = 0 }'

zq_my_repl() { # idx -> ZQ, the replica status with its headings
	local s="SHOW REPLICA STATUS;"
	my_kind "$1"
	case $MYK in maria) s="SHOW ALL SLAVES STATUS;" ;; 8 | old) s="SHOW SLAVE STATUS;" ;; esac
	zq_my "$s"
}

zv_repl_my() { # idx
	zq_my_repl "$1"
	if zv_ask "$1" "" "replication of this server" "$ZQ" --column-names; then
		LC_ALL=C awk -F'|' "$MY_REPL_AWK" <<<"$QZ" | zv_awk '
		{
			io = $5; sq = $6; c = "g"
			if (io == "Yes" && sq == "Yes") {
				if ($7 == "") { st = "delay unknown"; c = "y" } else if ($7 > 0) { st = "late " dur($7); c = lv($7, lw, lc) } else st = "caught up"
			} else if (io == "Connecting" && sq == "Yes") { st = "not connected"; c = "r" }
			else if (io == "No" && sq == "No" && $12 + 0 == 0 && $14 + 0 == 0) { st = "stopped"; c = "r" }
			else if ($12 + 0 || $14 + 0) { st = "broken"; c = "r" } else { st = "stopped"; c = "r" }
			lag = $8 == $10 && $8 != "" ? $9 - $11 : ""
			d("source", $3 ":" $4); d("channel", $2); d("receiver", io); d("applier", sq)
			d("late", io != "Yes" ? "not known while the source is away" : $7 == "" ? "" : dur($7)); d("to apply", lag != "" ? by(lag) : $8 == "" ? "" : "from " $10 " to " $8)
			d("delay", $16 > 0 ? dur($16) " on purpose" : ""); d("#applier", $17)
			if ($12 + 0) d("#receiver error " $12, $13)
			# a statement that failed stands in the error with its values
			sub(/ Query: .*/, " (the statement is left out)", $15)
			if ($14 + 0) d("#applier error " $14, $15)
			if ($14 + 0) d("!", "The applier stopped at a change it could not make. Skipping it lets this copy differ from its source: find out why first.")
			else if (io != "Yes" && $7 == "0") d("!", "The server reports 0 s behind, but only for what has arrived: the source is not connected, so nobody knows what is missing.")
			z("THIS SERVER IS A REPLICA", 0, "from " $3 ($2 == "" ? "" : " (" $2 ")"), st, c, lag != "" ? by(lag) : "", "R:" $2, "", 0)
		}' -v lw="$LAG_W" -v lc="$LAG_C"
	fi
	zq_my "SELECT 'C', ID, IFNULL(USER,''), IFNULL(HOST,''), TIME, IFNULL(STATE,'') FROM information_schema.PROCESSLIST WHERE COMMAND LIKE 'Binlog Dump%' LIMIT 200; SELECT 'N', COUNT(*) FROM information_schema.USER_PRIVILEGES WHERE PRIVILEGE_TYPE IN ('PROCESS','SUPER');"
	zv_ask "$1" "" "replicas of this server" "$ZQ" || return 0
	zv_awk '
	$1 == "C" {
		d("user", $3); d("client", $4); d("up", dur($5)); d("#state", $6)
		d("!", "This side only sees that the replica is connected and reads the binary log. How late it is stands on the replica itself: add it as a server.")
		z("REPLICAS OF THIS SERVER", 0, $4, "connected", "g", dur($5), "C:" $2, "", 0)
	}
	$1 == "N" && $2 == 0 { hid = 1; note("This login seems to lack the PROCESS privilege: replicas that read from this server would not be visible to it.") }
	END { msg(hid ? "nothing visible to this login" : "this server is no replica, and no replica reads from it") }' <<<"$QZ"
}

zv_repl_rd() { # idx
	local out
	out=$(printf 'INFO server\nINFO replication\nINFO cluster\n' | db_q "$1" 0 2>&1)
	case $out in
	*redis_mode:sentinel*)
		zv_sentinel "$1"
		return 0
		;;
	*role:*) ;;
	*)
		zv_err "replication" "${out%%$'\n'*}"
		return 0
		;;
	esac
	[[ $out == *cluster_enabled:1* ]] && zv_cluster "$1"
	LC_ALL=C awk -F: -v lw="$LAG_W" -v lc="$LAG_C" "$ZV_AWK"'
	{ sub(/\r$/, ""); k = $1; v = substr($0, length(k) + 2); V[k] = v; if (k ~ /^slave[0-9]+$/) S[++n] = v }
	function kv(s, k,   a, i, c) { c = split(s, a, ","); for (i = 1; i <= c; i++) if (index(a[i], k "=") == 1) return substr(a[i], length(k) + 2); return "" }
	END {
		if (V["role"] == "slave") {
			up = V["master_link_status"] == "up"; io = V["master_last_io_seconds_ago"]
			syn = V["master_sync_in_progress"] == 1
			c = up ? lv(io, lw, lc) : "r"
			d("source", V["master_host"] ":" V["master_port"]); d("link", V["master_link_status"])
			d("heard", io == "" || io < 0 ? "" : dur(io) " ago"); d("down for", V["master_link_down_since_seconds"] == "" || V["master_link_down_since_seconds"] < 0 ? "" : dur(V["master_link_down_since_seconds"]))
			d("to load", syn && V["master_sync_left_bytes"] > 0 ? by(V["master_sync_left_bytes"]) : "")
			if (!up) d("!", syn ? "It loads a full copy of the source." : "The link to the source is down: what this replica holds may be old.")
			z("THIS SERVER IS A REPLICA", 0, "from " V["master_host"] ":" V["master_port"], up ? "connected" : syn ? "loading" : "not connected", c, "", "R", "", 0)
		}
		for (i = 1; i <= n; i++) {
			s = S[i]; b = V["master_repl_offset"] - kv(s, "offset"); l = kv(s, "lag"); on = kv(s, "state") == "online"
			c = on ? lv(l, lw, lc) : "y"
			d("state", kv(s, "state")); d("behind", on ? by(b) : ""); d("heard", dur(l) " ago")
			if (on) d("!", "The seconds say when the replica last reported (it does so every second); the bytes say how much it has not confirmed.")
			z("REPLICAS OF THIS SERVER", 0, kv(s, "ip") ":" kv(s, "port"), on ? (b > 0 ? "late" : "caught up") : kv(s, "state"), c, on ? by(b) : "", "C:" kv(s, "ip") ":" kv(s, "port"), "", 0)
		}
		msg("this server is no replica, and no replica reads from it")
	}' <<<"$out"
}

# One line a node: id ip:port@bus[,name] flags master-id ping pong epoch link slot…
# A node in front of its replicas. What is shown is how this node sees the cluster.
zv_cluster() { # idx
	local out
	out=$(printf 'CLUSTER INFO\nCLUSTER NODES\n' | db_q "$1" 0 2>&1)
	if [[ $out != *myself* ]]; then
		zv_err "cluster" "${out%%$'\n'*}"
		return 0
	fi
	LC_ALL=C awk "$ZV_AWK"'
	function has(i, f) { return index("," FL[i] ",", "," f ",") }
	function row(i, dep,   j, st, c, k, x) {
		st = has(i, "fail") ? "failed" : has(i, "fail?") ? "maybe down" : has(i, "handshake") || has(i, "noaddr") ? "joining" : !has(i, "myself") && LN[i] != "connected" ? "no link" : "ok"
		c = st == "failed" ? "r" : st == "ok" ? "g" : "y"
		for (j = 1; j <= n; j++) if (MA[j] == ID[i]) k++
		d("role", dep < 0 ? "replica" : dep ? "replica of " AD[BY[MA[i]]] : "master"); d("link", has(i, "myself") ? "this node" : LN[i]); d("flags", FL[i])
		if (!dep) { d("slots", SC[i] " of 16384"); d("ranges", SL[i]); d("moving", MV[i]); d("replicas", k + 0 "") }
		d("epoch", EP[i]); d("id", ID[i])
		if (MV[i] != "") d("!", "Slots are on their way to or from another node. When nobody moves them any more, redis-cli --cluster fix ends it.")
		if (!dep && SC[i] && !k) d("!", "No replica: when this node fails, its slots have no server and commands on their keys fail.")
		if (!dep && !SC[i]) { if (c == "g") c = "d"; d("!", "A master without slots holds no keys.") }
		if (dep < 0) d("!", "Its master is not known to this node.")
		if (!dep && SC[i] && !k && c == "g") c = "y"
		x = dep ? "replica" : SC[i] " slots"
		z("CLUSTER", dep > 0 ? 1 : 0, AD[i] (has(i, "myself") ? " (this node)" : ""), st, c, x, "N:" ID[i], "", 0)
		DONE[i] = 1
	}
	{ sub(/\r$/, "") }
	/^cluster_[a-z_]+:/ { split($0, a, ":"); V[a[1]] = a[2]; next }
	$3 ~ /master|slave/ {
		n++; ID[n] = $1; BY[$1] = n; FL[n] = $3; MA[n] = $4 == "-" ? "" : $4; EP[n] = $7; LN[n] = $8
		AD[n] = $2; sub(/@[^,]*/, "", AD[n]); sub(/,$/, "", AD[n]); if (AD[n] ~ /^:/) AD[n] = "unknown address " AD[n]
		for (i = 9; i <= NF; i++) {
			if ($i ~ /^\[/) { MV[n] = MV[n] (MV[n] == "" ? "" : " ") $i; continue }
			SL[n] = SL[n] (SL[n] == "" ? "" : " ") $i
			k = split($i, a, "-"); SC[n] += k > 1 ? a[2] - a[1] + 1 : 1
		}
		SC[n] += 0
	}
	END {
		ok = V["cluster_state"] == "ok"
		d("state", V["cluster_state"]); d("slots", V["cluster_slots_assigned"] " of 16384"); d("maybe", V["cluster_slots_pfail"] + 0 ? V["cluster_slots_pfail"] " slots on a node that may be down" : ""); d("failing", V["cluster_slots_fail"] + 0 ? V["cluster_slots_fail"] " slots" : "")
		d("nodes", V["cluster_known_nodes"]); d("masters", V["cluster_size"] " with slots")
		if (!ok) d("!", "Slots without a working server. Commands on their keys fail, and with cluster-require-full-coverage (the default) every other command does too.")
		z("CLUSTER", 0, "cluster", ok ? "ok" : "failing", ok ? "g" : "r", V["cluster_slots_ok"] + 0 " slots up", "CLU", "", 0)
		# masters by their first slot
		for (i = 1; i <= n; i++) if (MA[i] == "") { X[++m] = i; F[i] = SL[i] == "" ? 99999 : SL[i] + 0 }
		for (i = 2; i <= m; i++) { k = X[i]; for (j = i - 1; j >= 1 && F[X[j]] > F[k]; j--) X[j + 1] = X[j]; X[j + 1] = k }
		for (i = 1; i <= m; i++) { row(X[i], 0); for (j = 1; j <= n; j++) if (MA[j] == ID[X[i]]) row(j, 1) }
		for (j = 1; j <= n; j++) if (!DONE[j]) row(j, -1)
		note("The cluster as this node sees it; another node can see it differently for a moment.")
	}' <<<"$out"
}

# The answers are lists of "field", "value" lines; every entry starts with its name.
zv_sentinel() { # idx
	local out m k="" v cmds="" n=0
	out=$(printf 'SENTINEL MASTERS\n' | db_q "$1" 0 2>&1)
	out=${out//$'\r'/}
	[[ $out == ERR* || $out == NO[AP]* ]] && {
		zv_err "sentinel" "${out%%$'\n'*}"
		return 0
	}
	while IFS= read -r k && IFS= read -r v; do
		[[ $k == name ]] || continue
		db_qr "$v"
		# SLAVES, not REPLICAS: servers before 5.0 know only that name.
		cmds+="ECHO __R__$n"$'\n'"SENTINEL SLAVES $QR"$'\n'"ECHO __S__$n"$'\n'"SENTINEL SENTINELS $QR"$'\n'"ECHO __Q__$n"$'\n'"SENTINEL CKQUORUM $QR"$'\n'
		n=$((n + 1))
	done <<<"$out"
	{
		printf '__M__\n%s\n' "$out"
		[[ -n $cmds ]] && printf '%sECHO __E__\n' "$cmds" | db_q "$1" 0 2>&1
	} | LC_ALL=C awk "$ZV_AWK"'
	function bad(f) { return f ~ /o_down/ ? "r" : f ~ /s_down|disconnected/ ? "y" : "g" }
	function word(f) { return f ~ /o_down/ ? "down" : f ~ /s_down/ ? "maybe down" : f ~ /disconnected/ ? "no link" : "ok" }
	{ sub(/\r$/, "") }
	# A sentinel has no ECHO: the marker stands in its error, which is enough.
	match($0, /__[MRSQE]__[0-9]*/) { part = substr($0, RSTART + 2, 1); g = substr($0, RSTART + 5, RLENGTH - 5) + 0; odd = 0; next }
	part == "Q" { if ($0 != "" && !(g in CK)) CK[g] = $0; next }
	part ~ /[MRS]/ {
		if (!odd) { if ($0 == "") next; if ($0 ~ /^(ERR|NOPERM|NOAUTH)/) { E[g] = $0; next } key = $0; odd = 1; next }
		odd = 0
		if (key == "name") { if (part == "M") { g = nm++; c = 0 } else c = ++N[part, g] }
		V[part, g, c, key] = $0
	}
	END {
		for (g = 0; g < nm; g++) {
			f = V["M", g, 0, "flags"]; q = V["M", g, 0, "quorum"] + 0; all = N["S", g] + 1; okq = CK[g] ~ /^OK/
			c = bad(f); st = word(f)
			d("address", V["M", g, 0, "ip"] ":" V["M", g, 0, "port"]); d("quorum", q " of " all " sentinels"); d("check", CK[g]); d("replicas", N["R", g] + 0 "")
			d("limit", ms(V["M", g, 0, "down-after-milliseconds"])); d("failover", ms(V["M", g, 0, "failover-timeout"]) " at most"); d("epoch", V["M", g, 0, "config-epoch"]); d("flags", f)
			if (CK[g] != "" && !okq) { d("!", "Not enough sentinels can be reached: this master would not be replaced when it fails."); if (c == "g") { c = "r"; st = "no quorum" } }
			else if (all < 3) { d("!", "Fewer than three sentinels: when the machine of one fails, the rest may not agree on a new master."); if (c == "g") c = "y" }
			if (!N["R", g]) { d("!", "No replica is known: there is nothing to fail over to."); if (c == "g") c = "y" }
			z("SENTINEL", 0, V["M", g, 0, "name"], st, c, "quorum " q "/" all, "M:" V["M", g, 0, "name"], "", 0)
			for (i = 1; i <= N["R", g]; i++) {
				f = V["R", g, i, "flags"]; lk = V["R", g, i, "master-link-status"]; c = bad(f); st = word(f)
				if (c == "g" && lk != "ok") { c = "y"; st = "no link" }
				d("role", "replica"); d("source", V["R", g, i, "master-host"] ":" V["R", g, i, "master-port"]); d("link", lk); d("priority", V["R", g, i, "slave-priority"]); d("offset", V["R", g, i, "slave-repl-offset"]); d("flags", f)
				if (V["R", g, i, "slave-priority"] == "0") d("!", "Priority 0: it never becomes the master.")
				z("SENTINEL", 1, V["R", g, i, "ip"] ":" V["R", g, i, "port"], st, c, "replica", "R:" g ":" V["R", g, i, "name"], "", 0)
			}
			for (i = 1; i <= N["S", g]; i++) {
				f = V["S", g, i, "flags"]
				d("role", "sentinel"); d("heard", ms(V["S", g, i, "last-hello-message"]) " ago"); d("flags", f); d("id", V["S", g, i, "runid"])
				z("SENTINEL", 1, V["S", g, i, "ip"] ":" V["S", g, i, "port"], word(f), bad(f), "sentinel", "S:" g ":" V["S", g, i, "name"], "", 0)
			}
			if (g in E) note(V["M", g, 0, "name"] ": " E[g])
		}
		note("As this sentinel sees it. It counts itself in the number of sentinels, and is not listed.")
		msg("this sentinel watches no master")
	}'
}

# --- Slowest queries ------------------------------------------------------------------
# I|…|  what the server has   T|seconds|since|dropped   Q|db|user|calls|total ms|mean|max|rows|blocks read|temp blocks|query
# The columns were renamed in 1.8 (Postgres 13), and an extension stays at its old
# version after an upgrade: psql looks first, then asks by the names that exist.
SQL_PG_PSS="select current_setting('pg_stat_statements.max',true) is not null as zl, coalesce((select quote_ident(n.nspname) from pg_extension e join pg_namespace n on n.oid=e.extnamespace where e.extname='pg_stat_statements'),'') as zs \\gset
select :'zs' <> '' as zx, :'zs' <> '' and (:'zl')::boolean as zg, case when v then 'total_exec_time' else 'total_time' end as zt, case when v then 'mean_exec_time' else 'mean_time' end as zm, case when v then 'max_exec_time' else 'max_time' end as zh, exists (select 1 from pg_class c join pg_extension e on e.extnamespace=c.relnamespace and e.extname='pg_stat_statements' where c.relname='pg_stat_statements_info') as zi from (select exists (select 1 from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_extension e on e.extnamespace=c.relnamespace and e.extname='pg_stat_statements' where c.relname='pg_stat_statements' and a.attname='total_exec_time') as v) x \\gset
select 'I', (:'zl')::boolean, (:'zx')::boolean, exists (select 1 from pg_available_extensions where name='pg_stat_statements');
\\if :zg
\\if :zi
select 'T', extract(epoch from now()-stats_reset)::bigint, to_char(stats_reset,'YYYY-MM-DD HH24:MI'), dealloc from :zs.pg_stat_statements_info;
\\endif
select 'Q', {{d.datname}}, {{r.rolname}}, s.calls, s.:zt, s.:zm, s.:zh, s.rows, s.shared_blks_read, s.temp_blks_written, {{left(s.query,2000)}} from (select * from :zs.pg_stat_statements order by :zt desc limit 50) s left join pg_database d on d.oid=s.dbid left join pg_roles r on r.oid=s.userid order by s.:zt desc;
\\endif"

ZV_SLOW_AWK='
function slow(db, us, n, tot, mean, mx, rows, more, q,   c) {
	c = mean >= 10000 ? "r" : mean >= 1000 ? "y" : "g"
	d("total", ms(tot)); d("calls", num(n)); d("average", ms(mean)); d("slowest", ms(mx))
	d("rows", rows == "" ? "" : num(rows) (n > 0 ? " · " num(rows / n) " a call" : ""))
	d("database", db); d("user", us); d("more", more); d("#query", q)
	z("", 0, q, ms(tot), c, num(n) "x", ++N, "", 0)
}'

zv_slow_pg() { # idx db
	zq_pg "$SQL_PG_PSS"
	zv_ask "$1" "$2" "statement statistics" "$ZQ" || return 0
	zv_awk "$ZV_SLOW_AWK"'
	$1 == "I" {
		if ($2 != "t" && $4 == "t") { m = "pg_stat_statements is not loaded — i sets it up (needs a restart)"; note("Postgres counts its statements only with the extension pg_stat_statements, which has to be loaded when the server starts. i shows what would change and asks.") }
		else if ($2 != "t") { m = "pg_stat_statements is not installed on this server"; note("The extension comes with the package postgresql-contrib (or the official image).") }
		else if ($3 != "t") { m = "pg_stat_statements is loaded but not created in this database — i creates it"; note("The server counts already; the view has to be created once in the database you ask from.") }
		else m = "nothing counted yet"
		msg(m)
	}
	$1 == "T" { note("Counted for " dur($2) ", since " $3 "." ($4 > 0 ? " The table was full " $4 " times: rare statements were dropped (pg_stat_statements.max)." : "")) }
	$1 == "Q" {
		if ($11 ~ /^<insufficient privilege>/) hid++
		slow($2, $3, $4, $5, $6, $7, $8, $9 > 0 || $10 > 0 ? num($9) " blocks from disk" ($10 > 0 ? ", " num($10) " temporary blocks written" : "") : "", $11)
	}
	END {
		if (N) note("The server replaces constants by $1, $2 in most statements; commands such as SET or CREATE can keep them. All databases of the server, the 50 with the most total time. c starts the count again.")
		if (hid) note(hid " texts belong to other users and are hidden from this login (pg_read_all_stats shows them).")
	}' <<<"$QZ"
}

SQL_MY_SLOW="SELECT 'I', @@performance_schema, @@slow_query_log, @@long_query_time, @@slow_query_log_file, @@log_output, (SELECT COUNT(*) FROM performance_schema.setup_consumers WHERE NAME='statements_digest' AND ENABLED='YES');
SHOW GLOBAL STATUS WHERE Variable_name IN ('Slow_queries','Uptime');
SELECT 'Q', IFNULL(SCHEMA_NAME,''), '', COUNT_STAR, SUM_TIMER_WAIT/1000000000, AVG_TIMER_WAIT/1000000000, MAX_TIMER_WAIT/1000000000, SUM_ROWS_SENT, SUM_ROWS_EXAMINED, SUM_NO_INDEX_USED, IFNULL(LEFT(DIGEST_TEXT,2000),'(all other statements: the digest table is full)'), LEFT(FIRST_SEEN,16) FROM performance_schema.events_statements_summary_by_digest ORDER BY SUM_TIMER_WAIT DESC LIMIT 50;"

zv_slow_my() { # idx
	zq_my "$SQL_MY_SLOW"
	zv_ask "$1" "" "statement statistics" "$ZQ" || return 0
	zv_awk "$ZV_SLOW_AWK"'
	$1 == "I" { info = 1; pfs = $2; sl = $3; lq = $4; lf = $5; lo = $6; con = $7 }
	$1 == "Slow_queries" { sq = $2 }
	$1 == "Uptime" { up = $2 }
	$1 == "Q" {
		if (since == "" || $12 < since) since = $12
		slow($2, $3, $4, $5, $6, $7, $8, $9 > 0 ? num($9) " rows read" ($10 > 0 ? ", " num($10) " times without an index" : "") : "", $11)
	}
	END {
		if (!info) exit
		if (pfs != 1) { msg("performance_schema is off on this server: no statement is counted"); note("performance_schema=ON in the server configuration turns it on; it needs a restart.") }
		else if (con + 0 == 0) { msg("performance_schema is on, but it does not collect statements"); note("The consumer statements_digest is off in performance_schema.setup_consumers.") }
		else msg("nothing counted yet")
		if (N) note("The server replaces constants by ?. The 50 with the most total time, counted since the start of the server " dur(up) " ago or the last reset (oldest entry " since "). c starts the count again.")
		note("Slow log: " (sl == 1 ? "on, " : "off, ") "threshold " lq + 0 " s, " num(sq) " slow queries since the start" (sl == 1 ? ", written to " (lo ~ /TABLE/ ? "the table mysql.slow_log" (lo ~ /FILE/ ? " and " lf : "") : lf) : "") ". It holds full texts with their values, so it is not read here: mysqldumpslow -s t sums it up without them.")
	}' <<<"$QZ"
}

zv_slow_rd() { # idx : command and key only; the other arguments are data
	local out n
	out=$(printf 'CONFIG GET slowlog-log-slower-than\nCONFIG GET slowlog-max-len\nSLOWLOG LEN\nSLOWLOG GET 50\n' | db_q "$1" 0 --no-raw 2>&1)
	n=$?
	if ((n)) || [[ -z $out || $out == *NOAUTH* || $out == *NOPERM*[sS]lowlog* ]]; then
		zv_err "slow log" "${out%%$'\n'*}"
		return 0
	fi
	LC_ALL=C awk -v now="${EPOCHSECONDS:-$(date +%s)}" "$ZV_AWK"'
	# redis-cli: " 1) 1) (integer) 14", "    2) (integer) TIME", …, "    4) 1) \"get\"",
	# "       2) \"key\"", "    5) \"ip:port\"": depth and number say what a line is.
	function unq(s) { sub(/^"/, "", s); sub(/"$/, "", s); return s }
	function out(   u, c) {
		if (id == "") return
		u = toupper(a1)
		c = us / 1000 >= 100 ? "r" : us / 1000 >= 10 ? "y" : "g"
		# the first argument of these is no key
		if (u ~ /^(EVAL|EVALSHA|EVAL_RO|EVALSHA_RO|AUTH|HELLO|ACL|CONFIG|MIGRATE|SCRIPT|FUNCTION|PUBLISH|SPUBLISH|ECHO|PING)$/ && na > 1) k = u " (" na - 1 " hidden)"
		else k = u (na > 1 ? " " a2 : "") (na > 2 ? " (+" na - 2 " hidden)" : "")
		d("took", ms(us / 1000)); d("ran", dur(now - t) " ago"); d("client", cl_); d("#command", k)
		z("", 0, k, ms(us / 1000), c, dur(now - t), id, "", 0); N++
		id = ""
	}
	{
		l = $0; sub(/\r$/, "", l)
		if (l ~ /^ *[0-9]+\) "slowlog-log-slower-than"$/) { want = "thr"; next }
		if (l ~ /^ *[0-9]+\) "slowlog-max-len"$/) { want = "max"; next }
		if (want != "") { v = l; sub(/^ *[0-9]+\) /, "", v); CFG[want] = unq(v); want = ""; next }
		if (l ~ /^\(integer\)/) { len = substr(l, 11); next }
		if (l ~ /^ *[0-9]+\) 1\) \(integer\) /) { out(); sub(/^.*\(integer\) /, "", l); id = l; a1 = a2 = cl_ = ""; na = 0; t = us = 0; args = 0; next }
		if (id == "") { if (l ~ /^\(error\)/) bad = substr(l, 9); next }
		if (l ~ /^ *2\) \(integer\) /) { sub(/^.*\(integer\) /, "", l); t = l; next }
		if (l ~ /^ *3\) \(integer\) /) { sub(/^.*\(integer\) /, "", l); us = l; next }
		if (!args && l ~ /^ *4\) +1\) "/) { args = 1; na = 1; match(l, /^ *4\) */); ind = RLENGTH; l = substr(l, ind + 1); sub(/^ *1\) /, "", l); a1 = unq(l); next }
		if (args) {
			match(l, /^ */)
			if (RLENGTH >= ind) { na++; if (na == 2) { sub(/^ *2\) /, "", l); a2 = unq(l) } ; next }
			args = 0
			if (l ~ /^ *5\) "/) { sub(/^ *5\) /, "", l); cl_ = unq(l) }
		}
	}
	END {
		out()
		if (bad != "") { d("#error", bad); z("NOT READABLE", 0, "slow log", "error", "r", "", "", "", 0) }
		if (CFG["thr"] == "") note("The threshold is not readable (CONFIG GET is not allowed here).")
		else if (CFG["thr"] < 0) { msg("the slow log is off (slowlog-log-slower-than is negative)"); note("CONFIG SET slowlog-log-slower-than 10000 would keep commands over 10 ms.") }
		else note("Commands that took " CFG["thr"] / 1000 " ms or more, the newest 50 of " len + 0 " kept (at most " CFG["max"] "). Time in the command alone, without waiting. Values are not shown. c empties it.")
		msg("no command was slow enough to be kept")
	}' <<<"$out"
}

# --- Index advice ---------------------------------------------------------------------
# Advice only. Statistics, never a table: sizes are the catalog page counts, which
# take no lock. A partitioned index is judged with all its parts; a part cannot be
# dropped alone and is not listed.
SQL_PG_IX="with recursive tr(root, rel) as (select i.indexrelid, i.indexrelid from pg_index i where not exists (select 1 from pg_inherits h where h.inhrelid=i.indexrelid) union all select tr.root, h.inhrelid from tr join pg_inherits h on h.inhparent=tr.rel),
us as (select tr.root, sum(c.relpages)::bigint*current_setting('block_size')::bigint as size, sum(coalesce(pg_stat_get_numscans(tr.rel),0))::bigint as scans, count(*)-1 as parts from tr join pg_class c on c.oid=tr.rel group by tr.root),
ix as (select i.indexrelid as oid, i.indrelid as rel, n.nspname as sch, t.relname as tbl, c.relname as idx, us.size, us.scans, us.parts, i.indisvalid as ok, i.indisunique or i.indisprimary or i.indisexclusion or i.indisreplident or exists (select 1 from pg_constraint k where k.conindid=i.indexrelid and k.contype in ('p','u','x')) as keep, am.amname as am, i.indnatts as natts, array_upper(i.indclass,1)+1 as nkey, i.indkey::text||' ' as k, i.indclass::text||' ' as cl, i.indcollation::text||' ' as co, i.indoption::text||' ' as op, case when i.indexprs is null then '' else pg_get_expr(i.indexprs,i.indrelid) end as ex, case when i.indpred is null then '' else pg_get_expr(i.indpred,i.indrelid) end as pr from us join pg_index i on i.indexrelid=us.root join pg_class c on c.oid=i.indexrelid join pg_am am on am.oid=c.relam join pg_class t on t.oid=i.indrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname !~ '^pg_' and n.nspname <> 'information_schema')"
SQL_PG_ADV_U="$SQL_PG_IX select 'U', {{sch}}, {{tbl}}, {{idx}}, size, parts, {{substring(pg_get_indexdef(oid) from ' USING (.*)\$')}}, exists (select 1 from pg_constraint k where k.contype='f' and k.conrelid=ix.rel and (string_to_array(rtrim(ix.k),' ')::int2[])[1:array_length(k.conkey,1)] @> k.conkey) from ix where ok and not keep and scans=0 and size >= 65536 order by size desc limit 200;"
SQL_PG_ADV_X="$SQL_PG_IX select 'X', {{sch}}, {{tbl}}, {{idx}}, size, parts, {{substring(pg_get_indexdef(oid) from ' USING (.*)\$')}} from ix where not ok order by size desc limit 200;"
SQL_PG_ADV_D="$SQL_PG_IX select 'D', {{min(sch)}}, {{min(tbl)}}, {{string_agg(quote_ident(idx)||case when keep then '*' else '' end,', ' order by keep desc, oid)}}, sum(size)-max(size), count(*) filter (where keep), {{substring(pg_get_indexdef(min(oid::bigint)::oid) from ' USING (.*)\$')}}, string_agg(scans::text,' / ' order by keep desc, oid) from ix where ok group by rel, am, natts, k, cl, co, op, ex, pr having count(*)>1 order by 5 desc limit 200;"
SQL_PG_ADV_P="$SQL_PG_IX select distinct on (a.size, a.oid) 'P', {{a.sch}}, {{a.tbl}}, {{a.idx}}, a.size, {{b.idx}}, {{substring(pg_get_indexdef(a.oid) from ' USING (.*)\$')}}, {{substring(pg_get_indexdef(b.oid) from ' USING (.*)\$')}}, a.scans from ix a join ix b on b.rel=a.rel and b.oid<>a.oid and a.am='btree' and b.am='btree' and a.ok and b.ok and not a.keep and a.ex='' and b.ex='' and a.pr=b.pr and a.natts=a.nkey and a.nkey<b.nkey and b.k like a.k||'%' and b.cl like a.cl||'%' and b.co like a.co||'%' and b.op like a.op||'%' order by a.size desc, a.oid, b.keep desc, b.nkey limit 200;"
# Only indexes that can be searched by the key's columns, in any order, and that
# hold every row count; a part of a partitioned table has its parent's key.
SQL_PG_ADV_F="select 'F', {{n.nspname}}, {{t.relname}}, {{k.conname}}, t.relpages::bigint*current_setting('block_size')::bigint, {{(select string_agg(quote_ident(a.attname),', ' order by u.o) from unnest(k.conkey) with ordinality u(att,o) join pg_attribute a on a.attrelid=k.conrelid and a.attnum=u.att)}}, {{k.confrelid::regclass}}, greatest(t.reltuples,0)::bigint from pg_constraint k join pg_class t on t.oid=k.conrelid join pg_namespace n on n.oid=t.relnamespace where k.contype='f' and coalesce(to_jsonb(k)->>'conparentid','0')='0' and not exists (select 1 from pg_index i join pg_class c on c.oid=i.indexrelid join pg_am am on am.oid=c.relam where i.indrelid=k.conrelid and i.indisvalid and i.indpred is null and am.amname in ('btree','hash') and (string_to_array(i.indkey::text,' ')::int2[])[1:array_length(k.conkey,1)] @> k.conkey) order by 5 desc limit 200;"
SQL_PG_ADV_M="select 'M', {{s.schemaname}}, {{s.relname}}, s.seq_scan, s.seq_tup_read, coalesce(s.idx_scan,0), s.n_live_tup, c.relpages::bigint*current_setting('block_size')::bigint from pg_stat_user_tables s join pg_class c on c.oid=s.relid where s.n_live_tup >= 10000 and s.seq_scan >= 50 and s.seq_tup_read/s.seq_scan >= s.n_live_tup/10 order by s.seq_tup_read desc limit 50;"
SQL_PG_ADV_T="select 'T', extract(epoch from now()-s.stats_reset)::bigint, to_char(s.stats_reset,'YYYY-MM-DD HH24:MI'), extract(epoch from now()-pg_postmaster_start_time())::bigint, pg_is_in_recovery(), (select count(*) from pg_stat_replication), (select count(*) from pg_stat_user_indexes x join pg_class c on c.oid=x.indexrelid where x.idx_scan=0 and c.relpages::bigint*current_setting('block_size')::bigint < 65536) from pg_stat_database s where s.datname=current_database();"

ZV_IX_AWK='
function q(s, t) { return (s == "" || s == "public" || s == cur ? "" : s ".") t }
function young() { return since != "" && since + 0 < 604800 }
function unused(name, tbl, size, def, parts, fk) {
	d("table", tbl); d("size", size == "" ? "" : by(size)); d("parts", parts > 0 ? parts : ""); d("#index", def)
	d("counted", since == "" ? "since an unknown time" : "for " dur(since))
	if (young()) d("!", "Too early to tell: the count is only " dur(since) " old. A job that runs once a week or month may still need it.")
	else d("!", "No query on this server used it in that time. Ask before you drop it: a monthly job, a replica (it has its own count) or a program that is not running now may need it.")
	if (fk) d("!", "It begins with the columns of a foreign key: without it, a delete in the other table reads this whole table.")
	z("UNUSED", 0, name, size == "" ? "unused" : by(size), young() ? "d" : "y", tbl, "U:" name, "", 0)
}'

zv_idx_pg() { # idx db
	zq_pg "$SQL_PG_ADV_T" "$SQL_PG_ADV_X" "$SQL_PG_ADV_D" "$SQL_PG_ADV_P" "$SQL_PG_ADV_U" "$SQL_PG_ADV_F" "$SQL_PG_ADV_M"
	zv_ask "$1" "$2" "index statistics" "$ZQ" || return 0
	zv_awk "$ZV_IX_AWK"'
	$1 == "T" {
		# never reset: counted since the database exists, or since a crash, which the
		# server does not tell; what is sure is the time since its start
		reset = $2; since = $2 == "" ? $4 : $2
		note("Use is counted " ($2 == "" ? "since the last crash or reset, at least since the server started " dur($4) " ago" : "since " $3 " (" dur($2) ")") ". Every server counts for itself: " ($5 == "t" ? "this is a replica, its primary has its own count." : $6 > 0 ? "look at the " $6 " connected replica" ($6 > 1 ? "s" : "") " too." : "a replica has its own count."))
		if ($7 > 0) note($7 " more unused indexes are smaller than 64K or back a constraint: not listed.")
	}
	$1 == "X" {
		d("table", q($2, $3)); d("size", by($5)); d("#index", $7)
		d("!", $6 > 0 ? "Not every part of the partitioned table has this index yet: create it on the rest and attach it." : "A CREATE INDEX CONCURRENTLY failed, or is still running. While it is invalid no query uses it, but every write keeps it up to date. REINDEX (x on OBJECTS) rebuilds it, or it can go.")
		z("INVALID", 0, q($2, $4), by($5), "r", $3, "X:" $2 "." $4, "", 0)
	}
	$1 == "D" {
		d("table", q($2, $3)); d("extra", by($5)); d("scans", $8); d("#indexes", $4); d("#index", $7)
		d("!", "These are the same: columns, order, operator class, collation, condition and method. One is enough." ($6 > 0 ? " The ones with * back a constraint or a unique rule: keep those" ($6 > 1 ? " (there are " $6 ", so a constraint is doubled)." : ".") : ""))
		z("DUPLICATE", 0, $4, by($5), "y", $3, "D:" $2 "." $4, "", 0)
	}
	$1 == "P" {
		d("table", q($2, $3)); d("size", by($5)); d("scans", $9); d("#index", $7); d("#covered by " $6, $8)
		d("!", "The longer index can answer the same searches, so this one may not be needed. That is weaker than a duplicate: this one is smaller and can be faster.")
		z("COVERED BY A LONGER ONE", 0, q($2, $4), by($5), "d", $3, "P:" $2 "." $4, "", 0)
	}
	$1 == "U" { unused(q($2, $4), q($2, $3), $5, $7, $6, $8 == "t") }
	$1 == "F" {
		d("table", q($2, $3)); d("size", by($5)); d("rows", "about " num($8)); d("columns", $6); d("points to", $7)
		d("!", "A delete or a key change in " $7 " reads this whole table to look for rows that point there, and holds locks while it does. It only matters when such rows are deleted or changed, or joined this way.")
		z("FOREIGN KEY WITHOUT INDEX", 0, $4, by($5), $8 >= 10000 ? "y" : "d", $3, "F:" $2 "." $3 "." $4, "", 0)
	}
	$1 == "M" {
		d("rows", "about " num($7)); d("size", by($8)); d("full", num($4) " full reads, " num($5) " rows"); d("by index", num($6) " reads")
		d("!", "A hint, not proof: this table is often read whole. A query that wants few of its rows may miss an index (the slow queries on SESSIONS show which); reports and dumps read it whole on purpose.")
		z("OFTEN READ WHOLE", 0, q($2, $3), num($5) " rows", "d", num($4) "x", "M:" $2 "." $3, "", 0)
	}
	END { msg("nothing to advise in this database") }' <<<"$QZ"
}

# I|table|index|non-unique|type|columns with prefix length and order   C|table|index|uses
# S|table|rows read whole|rows   K|table|first column   P|performance_schema|uptime
zv_idx_my() { # idx db : InnoDB makes the index of a foreign key itself, so none can be missing
	db_ql mysql "$2"
	zq_my "SET SESSION group_concat_max_len=16384;
SELECT 'P', @@performance_schema;
SHOW GLOBAL STATUS WHERE Variable_name='Uptime';
SELECT DISTINCT 'K', TABLE_NAME, COLUMN_NAME FROM information_schema.KEY_COLUMN_USAGE WHERE TABLE_SCHEMA=$QL AND REFERENCED_TABLE_NAME IS NOT NULL AND ORDINAL_POSITION=1;
SELECT DISTINCT 'K', REFERENCED_TABLE_NAME, REFERENCED_COLUMN_NAME FROM information_schema.KEY_COLUMN_USAGE WHERE REFERENCED_TABLE_SCHEMA=$QL AND ORDINAL_POSITION=1;
SELECT 'I', TABLE_NAME, INDEX_NAME, MIN(NON_UNIQUE), INDEX_TYPE, GROUP_CONCAT(CONCAT(IFNULL(COLUMN_NAME,'(expression)'),IFNULL(CONCAT('(',SUB_PART,')'),''),IF(COLLATION='D',' desc','')) ORDER BY SEQ_IN_INDEX SEPARATOR ', '), SUM(COLUMN_NAME IS NULL) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=$QL GROUP BY TABLE_NAME, INDEX_NAME, INDEX_TYPE ORDER BY TABLE_NAME, MIN(NON_UNIQUE), INDEX_NAME LIMIT 5000;
SELECT 'C', OBJECT_NAME, INDEX_NAME, COUNT_STAR FROM performance_schema.table_io_waits_summary_by_index_usage WHERE OBJECT_SCHEMA=$QL AND INDEX_NAME IS NOT NULL;
SELECT 'S', p.OBJECT_NAME, p.COUNT_READ, t.TABLE_ROWS FROM performance_schema.table_io_waits_summary_by_index_usage p JOIN information_schema.TABLES t ON t.TABLE_SCHEMA=p.OBJECT_SCHEMA AND t.TABLE_NAME=p.OBJECT_NAME WHERE p.OBJECT_SCHEMA=$QL AND p.INDEX_NAME IS NULL AND t.TABLE_ROWS >= 10000 AND p.COUNT_READ >= t.TABLE_ROWS*50 ORDER BY p.COUNT_READ DESC LIMIT 50;"
	zv_ask "$1" "" "index statistics" "$ZQ" || return 0
	zv_awk "$ZV_IX_AWK"'
	$1 == "P" { pfs = $2 }
	$1 == "Uptime" { since = $2 }
	$1 == "K" { FK[$2, $3] = 1 }
	$1 == "I" { n++; T[n] = $2; X[n] = $3; NU[n] = $4; TY[n] = $5; C[n] = $6; EX[n] = $7; if (!($2 in A)) A[$2] = n; Z[$2] = n }
	$1 == "C" { U[$2, $3] = $4 }
	$1 == "S" { s++; ST[s] = $2; SR[s] = $3; SN[s] = $4 }
	function first(c) { sub(/,.*/, "", c); sub(/\([0-9]+\).*/, "", c); sub(/ desc$/, "", c); return c }
	END {
		for (i = 1; i <= n; i++) {
			if (EX[i] + 0) { ex++; continue } # an expression is not compared
			for (j = A[T[i]]; j <= Z[T[i]]; j++) {
				if (j == i || TY[j] != TY[i] || EX[j] + 0) continue
				if (C[j] == C[i]) {
					if (j < i || (i, j) in done) continue
					done[i, j] = 1; gone[j] = 1
					d("table", T[i]); d("#index", TY[i] " (" C[i] ")")
					d("!", "The same columns in the same order and of the same type: one is enough." (NU[i] == 0 ? " Keep " X[i] ", which is " (X[i] == "PRIMARY" ? "the primary key." : "unique.") : ""))
					z("DUPLICATE", 0, X[i] " = " X[j], "duplicate", "y", T[i], "D:" T[i] "." X[i] "." X[j], "", 0)
				} else if (NU[i] && TY[i] == "BTREE" && index(C[j], C[i] ", ") == 1 && !((i) in pre) && !(i in gone)) {
					pre[i] = 1
					d("table", T[i]); d("#index", "(" C[i] ")"); d("#covered by " X[j], "(" C[j] ")")
					d("!", "The longer index can answer the same searches, so this one may not be needed. That is weaker than a duplicate: this one is smaller and can be faster.")
					z("COVERED BY A LONGER ONE", 0, X[i], "covered", "d", T[i], "P:" T[i] "." X[i], "", 0)
				}
			}
		}
		if (pfs == 1) for (i = 1; i <= n; i++) {
			if (!NU[i] || ((T[i], first(C[i])) in FK) || !((T[i], X[i]) in U) || U[T[i], X[i]] + 0) continue
			unused(X[i], T[i], "", TY[i] " (" C[i] ")", 0, 0)
		}
		for (i = 1; i <= s; i++) {
			d("rows", "about " num(SN[i])); d("full", num(SR[i]) " rows read without an index")
			d("!", "A hint, not proof: this table is often read whole. A query that wants few of its rows may miss an index (the slow queries on SESSIONS show which); reports and dumps read it whole on purpose.")
			z("OFTEN READ WHOLE", 0, ST[i], num(SR[i]) " rows", "d", "", "M:" ST[i], "", 0)
		}
		if (pfs != "" && pfs != 1) note("performance_schema is off on this server: which indexes are used is not known. Duplicates are found without it.")
		else note("Use is counted since the server started " dur(since) " ago, or since somebody emptied the statistics. Every server counts for itself: a replica has its own. Tables nobody opened since then, unique indexes and those a foreign key needs are not called unused.")
		if (n >= 5000) note("Only the first 5000 indexes were read.")
		if (ex) note(ex " indexes on expressions were not compared.")
		msg(pfs == 1 ? "nothing to advise in this database" : "no duplicate index; use is not known (performance_schema is off)")
	}' -v cur="$2" <<<"$QZ"
}

# --- The rows on screen ------------------------------------------------------------------
zv_keep() { # before new rows: remember the selected one by its id
	ZSEL=""
	zv_cur && [[ $ZFOR == "$ZV|$CURN|$CURDB" ]] && sel_gi && ZSEL=${Z_ID[$GI]:-}
	return 0
}

zv_reset() {
	ZFOR="" Z_NOTE="" Z_MSG=""
	Z_GRP=() Z_DEP=() Z_NAME=() Z_ST=() Z_DC=() Z_AUX=() Z_ID=() Z_BORN=() Z_BLK=() Z_DET=()
}

zv_add() { # the fields of a Z row (scan_apply)
	Z_GRP+=("$1") Z_DEP+=("$2") Z_NAME+=("$3") Z_ST+=("$4") Z_DC+=("$5") Z_AUX+=("$6") Z_ID+=("$7") Z_BORN+=("$8") Z_BLK+=("${9:-0}") Z_DET+=("${10}")
}

zv_build_list() { # build_list for a view
	local i j g="" pad k
	[[ $ZFOR == "$ZV|$CURN|$CURDB" ]] || return 0
	for ((i = 0; i < ${#Z_NAME[@]}; i++)); do
		if [[ ${Z_GRP[$i]} != "$g" ]]; then
			[[ -n $g ]] && add_head_end
			g=${Z_GRP[$i]}
			add_head "$g"
		fi
		j=${Z_DEP[$i]} pad=""
		((j > 8)) && j=8
		((j)) && printf -v pad '%*s' $((j * 2)) ""
		add_row "$i" "$pad${Z_NAME[$i]}" "${Z_ST[$i]}" "${Z_DC[$i]}" "${Z_AUX[$i]}" "${Z_NAME[$i]} ${Z_ST[$i]} ${Z_AUX[$i]} ${Z_GRP[$i]} ${Z_DET[$i]//$ZUS/ }"
	done
	[[ -n $g ]] && add_head_end
	[[ -n $ZSEL ]] || return 0
	for ((k = 0; k < ${#F_IDX[@]}; k++)); do
		i=${F_IDX[$k]}
		((i >= 0)) && [[ ${Z_ID[$i]} == "$ZSEL" ]] && SEL=$k && break
	done
	ZSEL=""
	return 0
}

zv_columns() {
	case $ZV in
	l) COLH=("SESSION" "STATE" "DOES" "WAITS FOR:40" "QUERY:70") ;;
	t) COLH=("TRANSACTION" "AGE" "STATE" "QUERY:70") ;;
	r) COLH=("LINK" "STATE" "BEHIND") ;;
	q) COLH=("QUERY" "TOTAL" "CALLS" "AVERAGE:9:r" "SLOWEST:9:r" "DATABASE:16") ;;
	b) COLH=("TABLE OR INDEX" "FREE" "SHARE" "SIZE:9:r") ;;
	g) COLH=("TABLE" "CHANGE" "SIZE NOW" "IN 30 DAYS:10:r") ;;
	c) COLH=("NAME" "VALUE" "DEFAULT / SCHEMA") ;;
	m) COLH=("WHAT" "VALUE" "DETAIL") ;;
	p) COLH=("POOL" "STATE" "CLIENTS") ;;
	*) COLH=("INDEX" "SIZE" "TABLE" "DEFINITION:50") ;;
	esac
}

zv_val() { # row label -> ZD, a detail's value
	local s="$ZUS${Z_DET[$1]}"
	ZD=""
	[[ $s == *"$ZUS$2$ZUS"* ]] || return 0
	ZD=${s#*"$ZUS$2$ZUS"}
	ZD=${ZD%%"$ZUS"*}
}

zv_row_cols() { # row -> ROWC
	local l
	local -a w=()
	ROWC=()
	case $ZV in
	l) w=("#waits for" "#query") ;;
	t) w=("#query") ;;
	q) w=(average slowest database) ;;
	i) w=("#index") ;;
	b) w=(size) ;;
	g) w=("30 days") ;;
	esac
	for l in ${w[@]+"${w[@]}"}; do
		zv_val "$1" "$l"
		ROWC+=("$ZD")
	done
}

zv_notes() { # the notes on the figures, into DL
	local s=$Z_NOTE
	while [[ -n $s ]]; do
		dl_wrap "$DI" "${s%%$'\n'*}"
		s=${s#*$'\n'}
	done
}

zv_det() { # row
	local i=$1 s=${Z_DET[$1]} l v
	det_head "${Z_NAME[$i]}"
	det_state "${Z_DC[$i]}" "${Z_ST[$i]}"
	while [[ $s == *"$ZUS"* ]]; do
		l=${s%%"$ZUS"*}
		s=${s#*"$ZUS"}
		v=${s%%"$ZUS"*}
		s=${s#*"$ZUS"}
		case $l in
		"!")
			DL+=("")
			dl_wrap "$TX" "$v"
			;;
		"#"*)
			ctl_clean l "${l#\#}"
			clip_to l "$l" $((DET_W > 6 ? DET_W - 4 : 2))
			det_sub "$l"
			dl_wrap "$MU" "$v"
			;;
		*) det_field "$l" "$v" ;;
		esac
	done
	if [[ -n $Z_NOTE ]]; then
		det_sub "about these figures"
		zv_notes
	fi
	cta_mark
	dl_cta "${Z_DC[$i]}" "${Z_ST[$i]}" "view all of it"
	zv_keyhints
	dl_keys "${KK[@]}"
}

zv_det_empty() {
	zv_word "$ZV"
	det_head "$ZW"
	if [[ $ZFOR == "$ZV|$CURN|$CURDB" ]]; then
		if ((${#Z_NAME[@]})); then dl_wrap "$TX" "No row matches the search."; else dl_wrap "$TX" "$Z_MSG"; fi
		[[ -n $Z_NOTE ]] && DL+=("") && zv_notes
	else
		DL+=("${DI}reading…${R}")
	fi
	cta_mark
	zv_keyhints
	dl_keys "${KK[@]}"
}

zv_keyhints() { # -> KK
	KK=("v|view" "f|next view")
	case $ZV in
	l | t) KK=("K|cancel query" "K K|end session" "${KK[@]}") ;;
	q)
		KK+=("c|count again")
		[[ ${C_ENG[$CI]} == postgres ]] && KK=("i|set up" "${KK[@]}")
		;;
	i) KK=("v|view" "a|reclaimable space") ;;
	b) KK=("v|view" "a|back to objects") ;;
	g) KK=("v|view" "a|back to tables") ;;
	c) KK=("v|view" "a|back to databases") ;;
	m) KK=("v|view" "E|change a setting" "a|back to databases") ;;
	p) KK=("v|view" "t|pause / resume") ;;
	esac
	return 0
}

zv_legend() {
	case $ZV in
	l | t | r | p)
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} long  ${R}${RE}●${R}${DI} too long / broken${R}"
		ST_P="  ● fine  ● long  ● too long / broken"
		;;
	q)
		ST_C="  ${GR}●${R}${DI} quick  ${R}${YE}●${R}${DI} > 1 s a call  ${R}${RE}●${R}${DI} > 10 s${R}"
		ST_P="  ● quick  ● > 1 s a call  ● > 10 s"
		if is_redis; then
			ST_C="  ${GR}●${R}${DI} short  ${R}${YE}●${R}${DI} > 10 ms  ${R}${RE}●${R}${DI} > 100 ms${R}"
			ST_P="  ● short  ● > 10 ms  ● > 100 ms"
		fi
		;;
	g)
		ST_C="  ${GR}●${R}${DI} changes  ${R}${YE}●${R}${DI} a third more in a month  ${R}${DI}○ steady or new${R}"
		ST_P="  ● changes  ● a third more in a month  ○ steady or new"
		;;
	c | m)
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} worth a look  ${R}${RE}●${R}${DI} data at risk  ${R}${DI}○ hint${R}"
		ST_P="  ● fine  ● worth a look  ● data at risk  ○ hint"
		;;
	b)
		ST_C="  ${YE}●${R}${DI} worth a look  ${R}${DI}○ normal${R}"
		ST_P="  ● worth a look  ○ normal"
		;;
	*)
		ST_C="  ${YE}●${R}${DI} worth a look  ${R}${RE}●${R}${DI} invalid  ${R}${DI}○ hint${R}"
		ST_P="  ● worth a look  ● invalid  ○ hint"
		;;
	esac
}

zv_empty() { # empty_msg for a view
	if [[ $ZFOR == "$ZV|$CURN|$CURDB" ]]; then
		EMSG=${Z_MSG:-nothing here}
	elif [[ -n $JOB ]]; then
		zv_word "$ZV"
		EMSG="reading $ZW…"
	else EMSG="not read yet — r reads it"; fi
}

zv_idle() { # the view needs reading: its first time, or its refresh (sheet_idle)
	if [[ $ZFOR != "$ZV|$CURN|$CURDB" ]]; then
		[[ $ZTRY != "$ZV|$CURN|$CURDB" ]]
		return
	fi
	[[ $ZV == [ltrp] ]] && ((DB_AUTO > 0 && SECONDS - LAST_SCAN >= DB_AUTO))
}

# --- Keys --------------------------------------------------------------------------------
zv_open() { # after SVIEW / OADV changed: show it and read it
	SEL=0 OFF=0 ZTRY=""
	build_list
	[[ -z $JOB ]] && start_scan "" sess # else sheet_idle does it when the job is done
	return 0
}

do_sess_view() { # f on SESSIONS : the next view
	need_cur || return 0
	zv_views "${C_ENG[$CI]}"
	if [[ $ZVS == s ]]; then
		toast "${C_ENG[$CI]} has no other view of its sessions" "$YE"
		return 0
	fi
	[[ $ZVS == *"$SVIEW"* ]] || SVIEW=s
	SVIEW=${ZVS#*"$SVIEW"}
	SVIEW=${SVIEW:0:1}
	[[ -n $SVIEW ]] || SVIEW=s
	zv_word "$SVIEW"
	toast "$ZW" "$MU"
	zv_open
}

do_advice() { # a : the advice view of this sheet, and back
	local e
	((SHEET >= 1 && SHEET <= 3)) || {
		not_here a "advice is on DATABASES, TABLES and OBJECTS"
		return 0
	}
	need_cur || return 0
	e=${C_ENG[$CI]}
	case $SHEET:$e in
	1:postgres | 1:redis) DADV=$((1 - DADV)) ;;
	2:postgres | 2:mysql | 2:mariadb | 2:sqlite) TADV=$((1 - TADV)) ;;
	3:postgres | 3:mysql | 3:mariadb) OADV=$(((OADV + 1) % 3)) ;;
	2:redis) not_here a "memory by key and prefix is on DATABASES" && return 0 ;;
	*)
		toast "no advice for $e on this sheet" "$YE"
		return 0
		;;
	esac
	zv_cur && zv_word "$ZV" && toast "$ZW" "$MU"
	zv_open
}

zv_key() { # EV : 0 when the key was handled, or has no meaning in a view
	local k=${EV#KEY:}
	[[ $EV == KEY:* ]] && zv_cur || return 1
	case $ZV:$k in
	[ltrq]:f) do_sess_view ;;
	[igbcm]:a) do_advice ;;
	m:E) ad_rset ;;
	p:t) return 1 ;;
	[lt]:K) do_kill ;;
	q:c) zv_reset_stats ;;
	q:i) zv_enable ;;
	?:v) zv_view ;;
	?:[rReWATX]) return 1 ;;
	i:?) not_here "$k" "a goes on to the reclaimable space, then back to the objects" ;;
	[gbcm]:?) not_here "$k" "a goes back to the list" ;;
	p:?) not_here "$k" "t pauses and resumes, e opens the console" ;;
	*) not_here "$k" "f goes on to the other views and back to the sessions" ;;
	esac
	return 0
}

zv_page() { # row : everything about it, as plain text
	local s=${Z_DET[$1]} l v
	printf '  %s\n  %s\n\n' "${Z_NAME[$1]}" "${Z_ST[$1]}"
	while [[ $s == *"$ZUS"* ]]; do
		l=${s%%"$ZUS"*}
		s=${s#*"$ZUS"}
		v=${s%%"$ZUS"*}
		s=${s#*"$ZUS"}
		case $l in
		"!") printf '\n%s\n' "$v" | fold -s -w 100 ;;
		"#"*) printf '\n-- %s\n%s\n' "${l#\#}" "$v" | fold -s -w 100 ;;
		*) printf '  %-10s %s\n' "$l" "$v" ;;
		esac
	done
	[[ -n $Z_NOTE ]] && printf '\n-- about these figures\n%s' "$Z_NOTE" | fold -s -w 100
	return 0
}

zv_view() { # v / Enter
	if ! sel_gi; then
		[[ -z $JOB ]] && start_scan "refreshed" sess
		return 0
	fi
	zv_word "$ZV"
	term_open "$ZW — $CURN"
	page zv_page "$GI"
	RETURN_SCAN=none
	term_close
}

zv_kill_sql() { # GI hard : the guarded statement -> ZK_SQL (postgres), ZK_CHK (mysql); 1 = nothing to end
	local id=${Z_ID[$GI]} born=${Z_BORN[$GI]} f=pg_cancel_backend
	ZK_SQL="" ZK_CHK=""
	case $id in
	P:*)
		toast "a prepared transaction has no session to end — see the details" "$YE"
		return 1
		;;
	esac
	[[ $id =~ ^[0-9]+$ ]] || {
		toast "this row is no session" "$YE"
		return 1
	}
	if [[ ${C_ENG[$CI]} != postgres ]]; then
		[[ $ZV == l ]] && ((Z_BLK[GI] > 0)) && zq_my_edges "$CI" "$id" && zq_my "$ZE_SQL" && ZK_CHK=$ZQ
		return 0
	fi
	[[ $born =~ ^[0-9]+(\.[0-9]+)?$ ]] || {
		toast "this login may not see whose session $id is, so it is not touched" "$YE"
		return 1
	}
	(($2)) && f=pg_terminate_backend
	# One statement: the same process with the same start, and still in the way.
	ZK_SQL="select $f(a.pid) from pg_stat_activity a where a.pid=$id and extract(epoch from a.backend_start)::text='$born'"
	[[ $ZV == l ]] && ((Z_BLK[GI] > 0)) &&
		ZK_SQL+=" and exists (select 1 from (select distinct pid from pg_locks where not granted and pid is not null) w where a.pid = any(pg_blocking_pids(w.pid)))"
	ZK_SQL+=";"
}

zv_reset_stats() { # c on the slow queries : start the count again
	local e=${C_ENG[$CI]} sql show
	sr_rw || return 0
	case $e in
	postgres)
		sql="select quote_ident(n.nspname) as zs from pg_extension e join pg_namespace n on n.oid=e.extnamespace where e.extname='pg_stat_statements' \\gset"$'\n'"select :zs.pg_stat_statements_reset();"
		show="select pg_stat_statements_reset();"
		;;
	redis) sql="SLOWLOG RESET" show="SLOWLOG RESET" ;;
	*) sql="TRUNCATE TABLE performance_schema.events_statements_summary_by_digest;" show=$sql ;;
	esac
	((${#Z_NAME[@]})) || {
		toast "there is nothing to start again" "$YE"
		return 0
	}
	term_open "Count again — $CURN"
	if [[ $e == redis ]]; then
		printf '  The slow log of this server is emptied. Its entries are gone for everybody.\n\n'
	else
		printf '  Lost: what was counted so far for every statement of every database and user\n  of this server. Monitoring that reads these figures sees them drop to zero.\n  No data of yours is touched.\n\n'
	fi
	confirm_yes "  Start the count again? [y/N] " || {
		RETURN_SCAN=none
		term_close "nothing changed"
		return 0
	}
	RETURN_SCAN=sess
	db_show "$CI" "$([[ $e == postgres ]] && printf '%s' "$CURDB")" "$show"
	if [[ $e == redis ]]; then run_shown db_pipe_redis "$CI" "$sql"; else run_shown db_sql "$CI" "$([[ $e == postgres ]] && printf '%s' "$CURDB")" "$sql"; fi
	if ((RC == 0)); then term_close "counting from now on" "$GR"; else term_close "could not reset it" "$RE"; fi
}

# What stands in shared_preload_libraries: ALTER SYSTEM replaces the whole list, so
# the entries have to be read first, from the files (a value that still waits for a
# restart counts more than the running one), and written back with the new one.
SQL_PG_PRE="select 'A', rolsuper, pg_is_in_recovery(), exists (select 1 from pg_available_extensions where name='pg_stat_statements'), exists (select 1 from pg_extension where extname='pg_stat_statements'), current_setting('pg_stat_statements.max',true) is not null, (select count(*) from pg_stat_activity where backend_type='client backend' and pid<>pg_backend_pid()), (select count(*) from pg_stat_replication) from pg_roles where rolname=current_user;
select 'S', source, {{setting}} from pg_settings where name='shared_preload_libraries';
select 'F', {{sourcefile}}, {{setting}} from pg_file_settings where name='shared_preload_libraries' order by seqno desc limit 1;"

zv_pre_read() { # idx db -> ZP_* ; 1 with ZP_ERR
	local k a b c d e f g h
	ZP_SUPER="" ZP_REC="" ZP_AVAIL="" ZP_EXT="" ZP_LOAD="" ZP_SES=0 ZP_REP=0 ZP_SRC="" ZP_RUN="" ZP_FILE="" ZP_SET="" ZP_ERR="" ZP_SEEN=""
	zq_pg "${SQL_PG_PRE%%;*};" "${SQL_PG_PRE#*;}"
	db_qz "$1" "$2" "$ZQ" || {
		ZP_ERR=${QZE%%$'\n'*}
		return 1
	}
	while IFS='|' read -r k a b c d e f g h; do
		case $k in
		A) ZP_SUPER=$a ZP_REC=$b ZP_AVAIL=$c ZP_EXT=$d ZP_LOAD=$e ZP_SES=$f ZP_REP=$g ;;
		S) ZP_SRC=$a ZP_RUN=$b ZP_SEEN=1 ;;
		F) ZP_FILE=$a ZP_SET=$b ;;
		esac
	done <<<"$QZ"
	[[ -n $ZP_SUPER ]] && return 0
	ZP_ERR="the server did not say what this login may do"
	return 1
}

zv_pre_list() { # list -> ZL, each entry as a quoted literal; 1 when it cannot be read safely
	local s=$1 x
	ZL=""
	while [[ -n ${s//[[:space:]]/} ]]; do
		x=${s%%,*}
		if [[ $x == "$s" ]]; then s=""; else s=${s#*,}; fi
		x=${x#"${x%%[![:space:]]*}"}
		x=${x%"${x##*[![:space:]]}"}
		[[ $x == \"*\" ]] && x=${x#\"} && x=${x%\"}
		[[ $x =~ ^[A-Za-z0-9_./\$-]+$ ]] || return 1
		ZL+="${ZL:+, }'$x'"
	done
	return 0
}

zv_enable() { # i on the slow queries (postgres) : create the extension, or have it loaded at the next start
	local base new a undo="ALTER SYSTEM RESET shared_preload_libraries;"
	if [[ ${C_ENG[$CI]} != postgres ]]; then
		toast "nothing to set up here — see the details" "$YE"
		return 0
	fi
	sr_rw || return 0
	term_open "Statement statistics — $CURN / $CURDB"
	RETURN_SCAN=none
	if ! zv_pre_read "$CI" "$CURDB"; then
		printf '  %s\n' "$ZP_ERR"
		term_close "could not read the server's settings" "$RE"
		return 0
	fi
	if [[ $ZP_EXT == t && $ZP_LOAD == t ]]; then
		term_close "pg_stat_statements already works here" "$GR"
		return 0
	fi
	if [[ $ZP_REC == t ]]; then
		printf '  This server is a replica: set it up on its primary first. The extension then\n  arrives here by itself; the setting has to be made on each server.\n'
		term_close "nothing changed: a replica" "$YE"
		return 0
	fi
	if [[ $ZP_LOAD == t ]]; then
		printf '  The server loads pg_stat_statements already. Its view is missing in %s.\n  No restart is needed.\n\n' "$CURDB"
		if confirm_yes "  Create the extension in $CURDB? [y/N] "; then
			RETURN_SCAN=sess
			db_show "$CI" "$CURDB"
			if run_shown db_sql "$CI" "$CURDB" "CREATE EXTENSION pg_stat_statements;"; then term_close "the extension is there" "$GR"; else term_close "could not create it" "$RE"; fi
		else term_close "nothing changed"; fi
		return 0
	fi
	if [[ $ZP_AVAIL != t ]]; then
		printf '  The server has no files of this extension (package postgresql-contrib).\n  Loading a library that is not there would stop the server from starting.\n'
		term_close "nothing changed: not installed" "$YE"
		return 0
	fi
	if [[ $ZP_SUPER != t ]]; then
		printf '  Only a superuser can change what the server loads. On a managed server the\n  provider has a setting for it (shared_preload_libraries in the parameter group).\n'
		term_close "nothing changed: no superuser" "$YE"
		return 0
	fi
	if [[ -z $ZP_SEEN || $ZP_SRC == "command line" || $ZP_SRC == "environment variable" ]]; then
		printf '  shared_preload_libraries is set on the command line of the server:\n\n    now  %s\n\n  That wins over every file, so a change made here would do nothing. Add\n  pg_stat_statements there (the command of the container or the unit).\n' "${ZP_RUN:-(empty)}"
		term_close "nothing changed: set on the command line" "$YE"
		return 0
	fi
	# The files say what the next start loads; without an entry the running value does.
	base=$ZP_RUN
	[[ -n $ZP_FILE ]] && base=$ZP_SET
	if ! zv_pre_list "$base"; then
		printf '  now  %s\n\n  This list holds a name that cannot be written back safely.\n' "$base"
		term_close "nothing changed: edit the file by hand" "$YE"
		return 0
	fi
	if [[ ", $ZL," == *"pg_stat_statements'"* ]]; then
		printf '  The files name it already (%s).\n  The server loads it at its next start.\n' "$base"
		term_close "it waits for a restart of the server" "$YE"
		return 0
	fi
	new="${ZL:+$ZL, }'pg_stat_statements'"
	[[ $ZP_FILE == *postgresql.auto.conf && -n $ZL ]] && undo="ALTER SYSTEM SET shared_preload_libraries = $ZL;"
	printf '  shared_preload_libraries\n    now   %s\n    then  %s\n\n' "${base:-(empty)}" "${new//\'/}"
	[[ $base != "$ZP_RUN" ]] && printf '  The running server still has: %s (a change waits for the restart)\n' "${ZP_RUN:-(empty)}"
	printf '  Written to postgresql.auto.conf, which wins over postgresql.conf from now on.\n  Nothing happens until the server is restarted, and this tool does not restart\n  it. A restart ends every session: %s now' "$ZP_SES"
	[[ $ZP_REP =~ ^[1-9] ]] && printf ', and %s replica connection(s) for a moment' "$ZP_REP"
	printf '.\n  After it, i creates the extension in this database.\n\n'
	if ! confirm_yes "  Write this setting? [y/N] "; then
		term_close "nothing changed"
		return 0
	fi
	# Somebody else may have changed it while the question stood here.
	a="$ZP_SRC|$ZP_RUN|$ZP_FILE|$ZP_SET"
	if ! zv_pre_read "$CI" "$CURDB" || [[ "$ZP_SRC|$ZP_RUN|$ZP_FILE|$ZP_SET" != "$a" ]]; then
		term_close "the setting changed meanwhile — look again" "$YE"
		return 0
	fi
	db_show "$CI" "$CURDB"
	if ! run_shown db_sql "$CI" "$CURDB" "ALTER SYSTEM SET shared_preload_libraries = $new;"; then
		term_close "could not write the setting" "$RE"
		return 0
	fi
	((GATE_HIT)) && {
		term_close
		return 0
	}
	zv_pre_read "$CI" "$CURDB" && zv_pre_list "$ZP_SET" && [[ $ZL == "$new" ]] || {
		printf '  The file now says: %s\n' "${ZP_SET:-?}"
		term_close "the setting is not what was written — check it before a restart" "$RE"
		return 0
	}
	printf '  To take it back: %s\n' "$undo"
	term_close "written — restart the server when it suits, then press i again" "$GR"
}

# --- --check: one more read per server, with the thresholds of the views ---------------------
# T|kind|value|who  (run.sh's db_waits prints them, check_waits judges them)
SQL_PG_CHK=("select 'T', 'xact', coalesce(extract(epoch from now()-xact_start)::bigint,0), pid||' '||{{usename}} from pg_stat_activity where backend_type='client backend' and pid<>pg_backend_pid() and state not like 'idle in transaction%' and xact_start is not null order by xact_start limit 1;"
	"select 'T', 'idle', coalesce(extract(epoch from now()-state_change)::bigint,0), pid||' '||{{usename}} from pg_stat_activity where backend_type='client backend' and state like 'idle in transaction%' order by state_change limit 1;"
	"select 'T', 'hidden', count(*), '' from pg_stat_activity where usename is not null and (backend_type is null or query='<insufficient privilege>') having count(*)>0;"
	"select 'T', 'prep', extract(epoch from now()-prepared)::bigint, {{gid}} from pg_prepared_xacts order by prepared limit 1;"
	"select 'T', 'wrap', greatest(age(datfrozenxid)*100.0/current_setting('autovacuum_freeze_max_age')::bigint, mxid_age(datminmxid)*100.0/current_setting('autovacuum_multixact_freeze_max_age')::bigint)::bigint||' '||(greatest(age(datfrozenxid),mxid_age(datminmxid))*100.0/2147483648)::bigint, {{datname}} from pg_database order by greatest(age(datfrozenxid),mxid_age(datminmxid)) desc limit 20;"
	"select 'T', 'slot', coalesce((pg_wal_lsn_diff($PG_LSN,restart_lsn)/1048576)::bigint,0), slot_name||' '||coalesce(nullif(to_jsonb(s)->>'wal_status',''),'-') from pg_replication_slots s where not active limit 50;")
SQL_MY_CHK="SELECT 'T', IF(t.trx_mysql_thread_id=0,'prep',IF(p.COMMAND='Sleep','idle','xact')), IF(p.COMMAND='Sleep',p.TIME,TIMESTAMPDIFF(SECOND,t.trx_started,NOW())), IF(t.trx_mysql_thread_id=0,t.trx_id,CONCAT(t.trx_mysql_thread_id,' ',IFNULL(p.USER,''))) FROM information_schema.INNODB_TRX t LEFT JOIN information_schema.PROCESSLIST p ON p.ID=t.trx_mysql_thread_id WHERE t.trx_started <= NOW() - INTERVAL 1 MINUTE ORDER BY t.trx_started LIMIT 200;"

zv_check() { # server kind value who : one T row as a finding (only what is over a limit)
	local n=$1 v=$3 w=$4 lv=ok
	case $2 in
	hidden)
		# Said, but no unknown: a monitoring login would turn a healthy server into one.
		((XACT_W || IDLETX_W)) && ck_add ok "$n" "$v session(s) of other users are hidden from this login, so their transactions are not judged"
		return 0
		;;
	wrap)
		((WRAP_W)) && [[ $v =~ ^([0-9]{1,9})\ ([0-9]{1,9})$ ]] || return 0
		((BASH_REMATCH[1] >= WRAP_W)) && lv=warn
		((BASH_REMATCH[2] >= WRAP_C)) && lv=crit
		[[ $lv == ok ]] || ck_add "$lv" "$n" "database $w: transaction ids at ${BASH_REMATCH[2]}% of the hard limit, ${BASH_REMATCH[1]}% of the freeze age"
		return 0
		;;
	esac
	[[ $v =~ ^[0-9]{1,15}$ ]] || return 0
	case $2 in
	xact) ((XACT_W)) && ck_level "$v" "$XACT_W" "$XACT_C" && lv=$CK_LV w="session $w: transaction open for $v s" ;;
	idle) ((IDLETX_W)) && ck_level "$v" "$IDLETX_W" "$IDLETX_C" && lv=$CK_LV w="session $w: idle in transaction for $v s" ;;
	prep) ((PREP_W)) && ck_level "$v" "$PREP_W" "$PREP_C" && lv=$CK_LV w="prepared transaction $w: $v s old" ;;
	slot)
		((SLOT_W)) || return 0
		ck_level "$v" "$SLOT_W" "$SLOT_C"
		lv=$CK_LV
		case $w in *" lost" | *" unreserved") [[ $lv == ok ]] && lv=warn ;; esac
		w="replication slot ${w% *}: nobody reads it, $v MB of WAL held (status ${w##* })"
		;;
	*) return 0 ;;
	esac
	[[ $lv == ok ]] || ck_add "$lv" "$n" "$w"
	return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'insight.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
