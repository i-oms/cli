# frames.sh — the db tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# below are filled exactly as scan_apply fills them from a scan_job run
# (C/P/D/T/X/U/N/O lines) and nothing here runs a database client, docker
# or writes a file. Two hosts: a postgres shop cluster (the main set) and
# a small redis (its own branches). See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="DB MANAGER"
	TUI_DWG="DBS-017"
	SUDO=""
	return 0
}

fr_db_reset() {
	C_NAME=() C_ENG=() C_HOST=() C_PORT=() C_USER=() C_DB=() C_OPT=() C_SRC=()
	C_ST=() C_VER=() C_UP=() C_CONN=() C_MAX=() C_SIZE=() C_ROLE=() C_ERR=() C_CDB=() C_CUSR=() C_SR=()
	D_NAME=() D_SIZE=() D_OWNER=() D_ENC=() D_TBL=() D_FLAG=()
	T_SCH=() T_NAME=() T_ROWS=() T_DATA=() T_IDX=() T_EXTRA=() T_KIND=() T_DEAD=() T_EXACT=()
	X_ID=() X_USER=() X_DB=() X_CLI=() X_STATE=() X_SECS=() X_WAIT=() X_APP=() X_QUERY=() X_XACT=() X_BORN=()
	zv_reset
	SVIEW=s OADV=0 TADV=0 DADV=0 ZTRY="" ZSEL=""
	U_NAME=() U_SUPER=() U_LOGIN=() U_CDB=() U_CROLE=() U_REPL=() U_MEMBER=() U_VALID=()
	U_GRANT=()
	N_DB=() N_NAME=() N_OWNER=() N_TBL=() N_SIZE=()
	O_KIND=() O_SCH=() O_NAME=() O_TBL=() O_SIZE=() O_INFO=() O_INFO2=() O_FLAG=() O_ID=()
	Q_KIND=() Q_ENG=() Q_SRV=() Q_DB=() Q_AT=() Q_SECS=() Q_RC=() Q_RES=() Q_NAME=() Q_SQL=()
	K_NAME=() K_SRV=() K_DB=() K_WHAT=() K_OP=() K_W=() K_C=() K_CH=() K_CRON=() K_SQL=() K_BAD=()
	sr_reset
	SR_OKIND="" SR_OKIND_FOR=""
	DB_READONLY=0
	CURN="" CURDB="" CURSCH=""
	OKIND=""
	DET_ERR="" DET_FOR=""
	LOADED=1
	LOADED_SCH=""
	LIST_CAPPED=0
	CI=-1
	CNT_FOR=-1
	REDIS_DBS=16
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# name eng host port user db opt src st ver up conn max size role err cdb cusr
fr_c_add() {
	local i=${#C_NAME[@]}
	C_NAME[i]=$1 C_ENG[i]=$2 C_HOST[i]=$3 C_PORT[i]=$4 C_USER[i]=$5 C_DB[i]=$6
	C_OPT[i]=$7 C_SRC[i]=$8 C_ST[i]=$9 C_VER[i]=${10} C_UP[i]=${11} C_CONN[i]=${12}
	C_MAX[i]=${13} C_SIZE[i]=${14} C_ROLE[i]=${15} C_ERR[i]=${16} C_CDB[i]=${17} C_CUSR[i]=${18}
}

fr_d_add() { # name size owner enc tbl flag
	local i=${#D_NAME[@]}
	D_NAME[i]=$1 D_SIZE[i]=$2 D_OWNER[i]=$3 D_ENC[i]=$4 D_TBL[i]=$5 D_FLAG[i]=$6
}

fr_t_add() { # sch name rows data idx extra kind dead exact
	local i=${#T_NAME[@]}
	T_SCH[i]=$1 T_NAME[i]=$2 T_ROWS[i]=$3 T_DATA[i]=$4 T_IDX[i]=$5 T_EXTRA[i]=$6
	T_KIND[i]=$7 T_DEAD[i]=$8 T_EXACT[i]=$9
}

fr_x_add() { # id user db cli state secs wait app query
	local i=${#X_ID[@]}
	X_ID[i]=$1 X_USER[i]=$2 X_DB[i]=$3 X_CLI[i]=$4 X_STATE[i]=$5 X_SECS[i]=$6
	X_WAIT[i]=$7 X_APP[i]=$8 X_QUERY[i]=$9 X_XACT[i]=${10:-} X_BORN[i]=""
}

fr_u_add() { # name super login cdb crole repl member valid
	local i=${#U_NAME[@]}
	U_NAME[i]=$1 U_SUPER[i]=$2 U_LOGIN[i]=$3 U_CDB[i]=$4 U_CROLE[i]=$5 U_REPL[i]=$6
	U_MEMBER[i]=$7 U_VALID[i]=$8 U_GRANT[i]=""
}

fr_n_add() { # db name owner tbl size
	local i=${#N_NAME[@]}
	N_DB[i]=$1 N_NAME[i]=$2 N_OWNER[i]=$3 N_TBL[i]=$4 N_SIZE[i]=$5
}

fr_q_add() { # kind eng srv db at secs rc res name sql
	local i=${#Q_KIND[@]}
	Q_KIND[i]=$1 Q_ENG[i]=$2 Q_SRV[i]=$3 Q_DB[i]=$4 Q_AT[i]=$5 Q_SECS[i]=$6
	Q_RC[i]=$7 Q_RES[i]=$8 Q_NAME[i]=$9 Q_SQL[i]=${10}
}

# The QUERIES sheet as q_load fills it: saved first, then recent, newest first.
fr_db_queries() {
	fr_q_add s postgres prod-pg shopdb 20261216-091500 0.42s 0 "(12 rows)" "late orders" \
		$'SELECT id, customer_id, total\n  FROM orders\n WHERE shipped_at IS NULL\n   AND created_at < now() - interval \'2 days\'\n ORDER BY created_at;'
	fr_q_add s postgres prod-pg shopdb 20261215-180000 1.20s 0 "(1 row)" "daily revenue" \
		"SELECT sum(total) FROM orders WHERE created_at::date = current_date;"
	fr_q_add s redis redis-cache db0 20261214-120000 0.01s 0 "(integer) 15230" "key count" "DBSIZE"
	fr_q_add h postgres prod-pg shopdb 20261217-101700 0.05s 0 "UPDATE 3" "" \
		"UPDATE products SET price = price * 1.1 WHERE sku LIKE 'A%' AND discontinued = false;"
	fr_q_add h postgres prod-pg shopdb 20261217-101200 0.30s 1 "error: relation \"order\" does not exist" "" \
		"select * from order limit 10;"
	fr_q_add h mysql local-mysql shop 20261216-220000 12s 0 "4 rows in set" "" \
		"SELECT table_name, round(data_length/1024/1024) AS mb FROM information_schema.tables WHERE table_schema = 'shop' ORDER BY data_length DESC LIMIT 4;"
	return 0
}

fr_o_add() { # kind sch name tbl size info info2 flag id
	local i=${#O_NAME[@]}
	O_KIND[i]=$1 O_SCH[i]=$2 O_NAME[i]=$3 O_TBL[i]=$4 O_SIZE[i]=$5 O_INFO[i]=$6
	O_INFO2[i]=$7 O_FLAG[i]=$8 O_ID[i]=$9
}

# The shop cluster: prod postgres (current), a local mysql, a redis cache,
# a docker postgres, an auth-failed mariadb, a sqlite file, a dead redis
# and one long-named server still being probed.
fr_db_linux() {
	fr_db_reset

	fr_c_add prod-pg postgres db.internal 5432 app shopdb "sslmode=require" conf \
		ok 16.4 864000 23 100 51539607552 primary "" shopdb app
	fr_c_add local-mysql mysql 127.0.0.1 3306 root "" "" "local:mysql" \
		ok 8.4.2 18000 7 151 2254857830 "" "" shop root
	fr_c_add redis-cache redis 127.0.0.1 6379 "" 0 "" conf \
		ok 7.4.0 7200 3 "" 1288490188 "" "" "" ""
	fr_c_add docker-pg16 postgres "" "" "" "" "container=agentic-pg" "docker:agentic-pg" \
		ok 16.4 259200 2 100 1073741824 primary "" postgres postgres
	fr_c_add staging-maria mariadb 127.0.0.1 3307 app "" "" conf \
		auth "" "" "" "" "" "" "password authentication failed for user \"app\"" "" ""
	fr_c_add old-sqlite sqlite /home/dev/data/app.db "" "" "" "" conf \
		ok 3.45.0 "" "" "" 419430400 "" "" main ""
	fr_c_add dead-redis redis 127.0.0.1 6380 "" 0 "" "local:redis" \
		down "" "" "" "" "" "" "connection refused" "" ""
	fr_c_add prod-cluster-eu-west-1-primary-replica-very-long postgres db2.internal 5432 app shopdb "" conf \
		pending "" "" "" "" "" "" "" "" ""
	# Search engines (indexes 8-10): a yellow cluster, typesense through
	# its published port, an opensearch that wants TLS options.
	fr_c_add docker:search-es elastic "elasticsearch:9.6.0" "" "" "" "container=search-es" docker \
		ok 9.6.0 259200 "" "" 91226112 docker-cluster "" "" ""
	C_SR[8]="yellow|docker-cluster|1|14|1523400|113173488|536870912"
	fr_c_add docker:search-ts typesense "typesense/typesense:30.2" "" "" "" "container=search-ts,hostport=18108" docker \
		ok 30.2 "" "" "" "" "" "" "" ""
	C_SR[9]="green||1|3|48210|35250176|8135999488"
	fr_c_add logs-opensearch opensearch 10.0.4.12 9200 admin "" "" conf \
		error "" "" "" "" "" "" "curl: (60) schannel: SEC_E_UNTRUSTED_ROOT (0x80090325) - The certificate chain was issued by an authority that is not trusted." "" ""

	fr_d_add postgres 9437184 postgres UTF8 8 ""
	fr_d_add shopdb 51539607552 app UTF8 42 ""
	fr_d_add analytics 12884901888 dev UTF8 18 ""
	fr_d_add template1 7340032 postgres UTF8 0 t
	fr_d_add archive_2024 23068672000 app UTF8 31 n

	fr_n_add shopdb public app 30 42949672960
	fr_n_add shopdb app app 9 6442450944
	fr_n_add shopdb audit dev 3 2040109465
	fr_n_add analytics public dev 12 8589934592
	fr_n_add analytics marts dev 6 4294967296

	fr_t_add public orders 1523400 2254857830 966367641 "12-13 08:00" r 120 0
	fr_t_add app order_items 890120 1288490188 429496729 "12-13 07:45" r 300 0
	fr_t_add public products 48210 314572800 125829120 "12-13 06:10" r 40 1
	fr_t_add public order_totals 0 0 0 "" v 0 0
	fr_t_add app audit_log 4500000 6442450944 1073741824 "12-12 23:00" r 1200000 0
	fr_t_add audit sessions_archive 99000 268435456 67108864 "12-01 02:00" m 12 0
	fr_t_add public very-long-table-name-that-must-clip-in-the-row-2026 12 12288 0 "" r 0 0

	fr_o_add i public orders_pkey orders 47185920 id 88210 p 16384
	fr_o_add i public orders_customer_idx orders 12582912 customer_id 0 "" 16385
	fr_o_add i public idx_products_sku products 8388608 sku 1204 u 16386
	fr_o_add i app broken_idx order_items 0 "item_id" 0 x 16387
	fr_o_add f public calculate_total "" 0 "amount numeric, tax numeric" numeric sql 16400
	fr_o_add f public format_order_id "" 0 "order_id bigint" text plpgsql 16401
	fr_o_add p app cleanup_old_orders "" 0 "" void plpgsql 16402
	fr_o_add t public orders_ai orders 0 "BEFORE INSERT" "" "" 16410
	fr_o_add t public orders_bd orders 0 "AFTER DELETE" "" x 16411
	fr_o_add s public order_seq "" 0 1048576 bigint c 16420
	fr_o_add s audit audit_seq "" 0 42 bigint "" 16421
	fr_o_add e "" nightly_event "" 0 "EVERY 1 DAY" enabled "" 16430

	fr_x_add 8821 app shopdb "10.0.0.14:54321" active 45 "" api "SELECT * FROM orders WHERE id = 8821"
	fr_x_add 8822 app shopdb "10.0.0.15:12345" idle 300 "" worker ""
	fr_x_add 8823 dev analytics "10.0.0.20:22222" "idle in transaction" 900 "Lock: transactionid" psql \
		"UPDATE products SET price = price * 1.1 WHERE sku LIKE 'A%' AND discontinued = false RETURNING id, sku, price" 4200
	fr_x_add 8824 app shopdb "10.0.0.14:54399" active 720 "" api "SELECT pg_sleep(60)"

	fr_u_add app 0 1 1 0 0 "pg_read_all_data" ""
	fr_u_add postgres 1 1 1 1 1 "" ""
	fr_u_add reporter 0 1 0 0 0 "pg_read_all_data analytics_ro" ""
	fr_u_add legacy_sync 0 0 0 0 0 "" ""
	U_GRANT[0]="connects: analytics shopdb · in shopdb: app INSERT,SELECT (9 tbl) · public SELECT (42 tbl) · sales USAGE"
	U_GRANT[2]="connects: analytics shopdb · in analytics: public SELECT (18 tbl)"

	CURN=prod-pg
	CURDB=shopdb
	CI=0
	return 0
}

# A redis cache: CLIENT LIST has one row, the ACL user is 'default', keys
# are the TABLES rows (db0) with their TTL in T_DEAD.
fr_db_redis() {
	fr_db_reset

	fr_c_add redis-cache redis 127.0.0.1 6379 "" 0 "" conf \
		ok 7.4.0 7200 3 "" 1288490188 "" "" "" ""

	fr_d_add db0 -1 "" "" 15230 ""

	fr_t_add db0 "session:8821" "" 2048 0 "" string 3600 0
	fr_t_add db0 "cart:42" "" 18342 0 "" hash -1 0
	fr_t_add db0 "cache:products" "" 524288 0 "" list -2 0
	fr_t_add db0 "leaderboard:2026" "" 65536 0 "" zset 86400 0

	fr_x_add 12 default db0 "127.0.0.1:51234" "" 0 "" "" ""

	fr_u_add default 0 1 0 0 0 "" "on ~* +@all"
	U_GRANT[0]="keys: ~* · commands: +@all · channels: &*"

	CURN=redis-cache
	CURDB=db0
	CI=0
	return 0
}

# The engines with files of their own (mongo.sh, mssql.sh, pooler.sh), one server
# of each; $1 is the index of the current one.
fr_db_more() {
	fr_db_reset
	fr_c_add docker:mongo mongodb "mongo:8" "" "" "" "container=mongo" docker ok 8.3.18 86400 12 99316 2254857830 "primary · rs0" "" shop root@admin
	fr_c_add erp-sqlserver-production-eu-west mssql erp.internal 1433 app erp "" conf ok 16.0.4175.1 864000 31 32767 51539607552 "availability group" "" erp app
	fr_c_add docker:pgbouncer pgbouncer "edoburu/pgbouncer" "" "" "" "container=pgbouncer" docker ok 1.25.2 "" 48 100 "" pooler "" "" ""
	fr_c_add proxysql proxysql 10.0.4.20 6032 radmin "" "" conf ok 3.1.14 7200 210 2048 "" pooler "" "" radmin
	CI=$1 CURN=${C_NAME[$1]} CURDB=shop
	if (($1 == 0)); then
		fr_d_add shop 2254857830 "" "" 14 ""
		fr_d_add admin 151552 "" "" 2 s
		fr_t_add shop orders 1523400 2254857830 966367641 "1480 bytes a document" r 4096 0
		fr_t_add shop a-collection-with-a-very-long-name-from-an-import-2026 250 24576 86016 "time series" r 0 0
		fr_t_add shop cheap 0 0 0 "" v 0 0
		fr_o_add i shop price_-1_at_1 orders 24576 "ttl partial (price -1, at)" 0 "" ""
		fr_o_add i shop _id_ orders 20480 "(_id)" 88210 pu ""
		fr_x_add 74757 root shop "10.0.0.14:38202" active 75 Lock api 'query shop.orders {"find":"orders","filter":{"qty":{"$gt":5}}}'
		fr_x_add tf4fedc75 "" "" "10.0.0.15:55148" "idle in transaction" 700 "" worker "" 720
		fr_x_add c52 "" "" "10.0.0.15:55150" idle 0 "" worker ""
		fr_u_add root@admin 1 1 0 0 0 root@admin ""
		fr_u_add app@admin 0 1 0 0 0 "readWrite@shop read@analytics" ""
		U_GRANT[1]="readWrite@shop · read@analytics"
	elif (($1 == 1)); then
		CURDB=erp
		fr_d_add erp 51539607552 sa "SQL_Latin1_General_CP1_CI_AS full" "" ""
		fr_d_add master 10485760 sa "SQL_Latin1_General_CP1_CI_AS simple" "" s
		fr_t_add dbo SalesOrderHeader 1523400 2254857830 966367641 "heap (no clustered index)" r 819200 0
		fr_o_add i dbo PK_SalesOrderHeader SalesOrderHeader 47185920 "clustered (SalesOrderID)" "" pu 901578250
		fr_o_add p dbo CloseOrder "" 0 "sql stored procedure" "" "" 917578307
		fr_x_add 53 app erp 10.0.0.4 active 75 "Lock: behind 55" "Core Microsoft SqlClient Data Provider" "UPDATE dbo.SalesOrderHeader SET Status = 5"
		fr_u_add sa 1 1 1 1 0 sysadmin ""
	else
		CURDB=""
		SHEET=1 ZFOR="p|$CURN|"
		if (($1 == 2)); then
			fr_z_add DATABASES 0 shop waiting y "3 waiting" D:shop 0 0 "goes to~db.internal:5432/shop~clients~45 served, 3 waiting~longest~14s~size~20 for each user, 5 in reserve~!~Every server connection of a pool is in use. A longer pool, shorter transactions, or pool_mode transaction helps.~"
			fr_z_add DATABASES 1 a_service_account_with_a_very_long_name_for_this_list waiting y "3 waiting" P:shop/app 0 0 "database~shop~servers~20 busy, 0 idle, 0 to be checked~"
			fr_z_add DATABASES 0 analytics paused y "0 clients" D:analytics 1 0 "goes to~db.internal:5432/analytics~!~New queries wait until it is resumed (t). Clients give up after query_wait_timeout.~"
		else
			fr_z_add CLIENTS 0 "all clients" ok g "210 connected" ALL "" 0 "clients~210~"
			fr_z_add HOSTGROUPS 0 "hostgroup 0" waiting r "12 waiting" H:0 "" 0 "waiting~12 clients~"
			fr_z_add HOSTGROUPS 1 "db-primary.internal.example-with-a-long-name:3306" full y "100/100 in use" S:0 "" 0 "in use~100 in use, 0 idle, at most 100~"
			fr_z_add HOSTGROUPS 1 db-replica:3306 shunned r "0/100 in use" S:1 "" 0 "failed~44~"
		fi
		Z_NOTE="Averages are of the last statistics period (stats_period, 60 s by default)."$'\n'
		fr_x_add 0x7486905c89a0 app shop "10.0.0.14:39510" waiting 14 "a server connection" api ""
	fi
}

# The views of insight.sh: group depth name state color aux id born blocks details,
# as zv_add gets them. "~" stands for the separator of the details.
fr_z_add() {
	zv_add "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10//\~/$ZUS}"
}

fr_db_view() { # view : on the shop cluster
	local q="UPDATE products SET price = price * 1.1 WHERE sku LIKE 'A%' AND discontinued = false"
	SHEET=4 SVIEW=$1
	case $1 in
	i) SHEET=3 SVIEW=s OADV=1 ;;
	b) SHEET=3 SVIEW=s OADV=2 ;;
	g) SHEET=2 SVIEW=s TADV=1 ;;
	c | m) SHEET=1 SVIEW=s DADV=1 ;;
	esac
	ZFOR="$1|$CURN|$CURDB"
	case $1 in
	l)
		fr_z_add "" 0 "8823 dev" "blocks 3" r "idle in tx" 8823 1.5 1 "user~dev~session~idle in transaction~tx open~1h10m~blocks~3 sessions, the longest for 12m~#query~$q~!~K cancels a running query, and this session runs none: it only holds its transaction open. K a second time ends the session.~"
		fr_z_add "" 1 "8824 app" "waits 12m" r active 8824 2.5 2 "user~app~waits~12m~#waits for~transactionid ShareLock~held by~8823 dev~#query~$q~"
		fr_z_add "" 2 "8831 a_service_account_with_a_very_long_name_for_this_list" "waits 45s" y active 8831 3.5 0 "waits~45s~#waits for~tuple ExclusiveLock on order_items~held by~8824 app~root~8823 dev~#query~$q~"
		fr_z_add "" 7 "8832 app" "waits 3s" g active 8832 4.5 0 "waits~3s~held by~8831~root~8823 dev~"
		fr_z_add "" 0 "prepared payment-2026-12-17-000042" "blocks 1" y prepared "P:payment" "" 1 "tx open~2h3m~!~A prepared transaction has no session to end.~"
		;;
	t)
		fr_z_add "OPEN FOR A MINUTE OR MORE" 0 "8823 dev" 1h10m r "idle in tx" 8823 1.5 0 "user~dev~tx open~1h10m~xids~48k behind: vacuum keeps what is younger~#query~$q~"
		fr_z_add PREPARED 0 payment-2026-12-17-000042 2h3m y shopdb "P:payment" "" 0 "owner~app~database~shopdb~age~2h3m~"
		fr_z_add WRAPAROUND 0 shopdb 31% y "660.1M xids" A:shopdb "" 0 "xid age~660.1M of 2147M~~330% of the freeze age 200.0M~multixact~12k of 2147M~"
		fr_z_add WRAPAROUND 0 postgres 2% g "44.0M xids" A:postgres "" 0 "xid age~44.0M of 2147M~"
		;;
	r)
		fr_z_add "REPLICAS OF THIS SERVER" 0 standby-eu-west-1-with-a-long-name "late 2m" y 48.1M C:1 "" 0 "client~10.0.4.9~state~streaming~sync~async~behind~48.1M~replay~2m~"
		fr_z_add "REPLICATION SLOTS" 0 cdc_orders inactive r 21.4G L:cdc "" 0 "type~logical · pgoutput~database~shopdb~holds~21.4G of WAL~status~extended~inactive~for 3d2h~!~Nobody reads this slot, and the server keeps every WAL file from its position on until the disk is full.~"
		Z_NOTE="max_slot_wal_keep_size is -1: a slot nobody reads keeps WAL until the disk is full."$'\n'
		;;
	q)
		fr_z_add "" 0 "$q" 4h12m r 120k 1 "" 0 "total~4h12m~calls~120k~average~12.6s~slowest~48s~rows~240k · 2 a call~database~shopdb~user~app~#query~$q~"
		fr_z_add "" 0 'SELECT * FROM orders WHERE customer_id = $1' 31m y 1.2Mx 2 "" 0 "total~31m~calls~1.2M~average~1.5s~slowest~2.0s~database~shopdb~#query~SELECT * FROM orders WHERE customer_id = \$1~"
		Z_NOTE="Counted for 12d4h, since 2026-12-05 08:00."$'\n'
		;;
	i)
		fr_z_add INVALID 0 app.broken_idx 0B r order_items X:1 "" 0 "table~app.order_items~#index~btree (item_id)~"
		fr_z_add DUPLICATE 0 "orders_customer_idx, orders_customer_id_idx_created_by_an_old_migration" 12.0M y orders D:1 "" 0 "table~orders~extra~12.0M~scans~40k / 0~#index~btree (customer_id)~!~One is enough.~"
		fr_z_add UNUSED 0 idx_products_sku 8.0M y products U:1 "" 0 "table~products~size~8.0M~#index~btree (sku)~counted~for 42d3h~!~No query on this server used it in that time.~"
		fr_z_add "FOREIGN KEY WITHOUT INDEX" 0 order_items_product_fkey 1.2G y order_items F:1 "" 0 "table~app.order_items~columns~product_id~points to~products~"
		fr_z_add "OFTEN READ WHOLE" 0 audit_log "9.1M rows" d 210x M:1 "" 0 "rows~about 4.5M~full~210 full reads, 9.1M rows~"
		;;
	b)
		fr_z_add TABLES 0 app.audit_log 2.6G y 43% t:app.audit_log "" 0 "size~6.0G~free~about 2.6G (43%)~rows~about 4.5M~dead~1.2M~vacuum~2026-12-12 23:00~!~New rows fill this space, so it costs nothing if the table grows back.~"
		fr_z_add INDEXES 0 orders_customer_id_created_at_an_index_with_a_very_long_name 210.4M y 61% i:x "" 0 "table~orders~size~344.9M~free~about 210.4M (61%)~"
		fr_z_add INDEXES 0 idx_products_sku 3.1M d 42% i:y "" 0 "table~products~size~7.4M~"
		Z_NOTE="An estimate from the column statistics: no table is read."$'\n'
		;;
	g)
		fr_z_add "WHOLE DATABASE" 0 "all listed tables" +212.4M/day y 48.0G "*" "" 0 "now~48.0G~then~41.8G (30d ago)~change~+6.2G (+15%)~a day~+212.4M~30 days~54.2G~"
		fr_z_add GROWS 0 app.audit_log +190.0M/day y 7.0G app.audit_log "" 0 "now~7.0G~a day~+190.0M~30 days~12.6G~doubles~in 38 days at this pace~#sizes~7.0G 0d ago · 6.8G 1d ago~!~It grows by a third or more in a month.~"
		fr_z_add GROWS 0 a_table_with_a_really_long_name_that_does_not_fit_2026 +1.2M/day g 300.0M x "" 0 "now~300.0M~30 days~336.0M~"
		fr_z_add SHRINKS 0 order_items -3.0M/day g 1.6G y "" 0 "now~1.6G~"
		fr_z_add UNCHANGED 0 products same d 420.0M z "" 0 "now~420.0M~"
		Z_NOTE="Table and index sizes, remembered once a day when this database is opened here."$'\n'
		;;
	c)
		fr_z_add "WORTH A LOOK" 0 fsync off r "" A:fsync "" 0 "now~off~set by~configuration file (/var/lib/postgresql/data/postgresql.conf:238)~default~on~memory~15.6G in the server~!~A crash of the machine can destroy every database of this server.~"
		fr_z_add "WORTH A LOOK" 0 shared_buffers low y 128.0M A:sb "" 0 "now~128.0M~!~128.0M is 1% of the memory. The usual start is a quarter (3.9G).~"
		fr_z_add "WAITS FOR A RESTART" 0 max_connections restart y "" R:mc "" 0 "now~100~"
		fr_z_add "EXTENSION UPDATES" 0 postgis "3.4.0 → 3.5.1" y public X:postgis "" 0 "version~3.4.0~on disk~3.5.1~"
		fr_z_add "CHANGED FROM THE DEFAULT" 0 log_line_prefix "%m [%p] %q%u@%d of a long value" g "%m [%p]" S:llp "" 0 "value~%m [%p] %q%u@%d~changes~with a reload~"
		;;
	m)
		fr_z_add STATE 0 memory 91% y 1.2G memory "" 0 "used~1.2G~limit~1.3G~policy~noeviction~!~At the limit every write fails with an error: the policy is noeviction.~"
		fr_z_add PERSISTENCE 0 "snapshot (RDB)" failed r "" rdb "" 0 "result~err~"
		fr_z_add PERSISTENCE 0 "append-only file (AOF)" off d "" aof "" 0 "rule~save 3600 1~"
		fr_z_add "LARGEST KEYS OF THE SAMPLE" 0 "cache:products:by-category:2026:with-a-very-long-name" 48.0M y list K:x "" 0 "type~list~memory~48.0M~"
		fr_z_add "BY PREFIX (SAMPLE)" 0 "session:*" 8.1M g "1204 keys" P:s "" 0 "keys~1204~"
		fr_z_add SETTINGS 0 maxmemory-policy noeviction g "" C:maxmemory-policy "" 0 "value~noeviction~change~E~"
		fr_z_add SETTINGS 0 requirepass "***" g "" C:requirepass "" 0 "value~***~"
		Z_NOTE="2000 of 15230 keys of db0 looked at (SCAN, at most 2000, DB_SAMPLE)."$'\n'
		;;
	esac
}

fr_db_search() { # the yellow elastic (index 8) is current: its indexes and fields
	fr_db_linux
	local i
	for i in "products|yellow|open|1523400|91226112|1|1|shop catalog|i" "logs-app|green|open||4980||||s" \
		"orders-2026.12|green|open|48210|20971520|3|0||i" "archive-very-long-index-name-for-the-older-orders|green|close|0|0|1|0||i"; do
		IFS='|' read -r J_NAME[${#J_NAME[@]}] J_HEALTH[${#J_HEALTH[@]}] J_STATUS[${#J_STATUS[@]}] J_DOCS[${#J_DOCS[@]}] \
			J_SIZE[${#J_SIZE[@]}] J_PRI[${#J_PRI[@]}] J_REP[${#J_REP[@]}] J_ALIAS[${#J_ALIAS[@]}] J_KIND[${#J_KIND[@]}] <<<"$i"
		J_INFO+=("") J_INFO2+=("")
	done
	FD_NAME=(meta.color meta.color.keyword name name.keyword price created_at body.very.deeply.nested.field.with.a.long.path)
	FD_TYPE=(text keyword text keyword long date text)
	FD_FLAG=("" m "" m "" "" x)
	FD_INFO=("" "" "" "" "" "" "")
	Y_KIND=(a t t p p l n n y) Y_NAME=(shop logs-tpl .kibana-reporting my-pipe logs@default-pipeline my-ilm nightly-2026.12.17-a-rather-long-snapshot-name nightly-2026.12.16 my-syn)
	Y_TGT=(products "logs-app* metrics-app*" ".kibana-reporting*" "" "" "" backups backups "")
	Y_INFO=("" "data stream" "data stream" "lowercase names before indexing every product document" "" "changed 2026-12-18T06:00:13" SUCCESS FAILED "2 rules")
	Y_INFO2=("" "" "" "" "" "" "4 indexes" "4 indexes" "") Y_FLAG=("" "" d "" d "" "" "" "")
	W_ID=(node1:375 node1:8812 node1:8813) W_ACT=("geoip-downloader[c]" "indices:data/write/reindex" "indices:data/write/update/byquery")
	W_ST=(persistent running running) W_SECS=(7234 95 1260) W_TGT=("child of cluster:2" "" "")
	W_INFO=("id=geoip-downloader" "reindex from [products] to [products-v2]" "update-by-query [orders-2026.12]") W_CAN=("" 1 1)
	V_KIND=(u u u r k k) V_NAME=(elastic app_user old_user viewer ingest-key frontend-search-key-with-a-long-name)
	V_ID=("" "" "" "" vxoriKIBu-46pamIe2RI 9a1) V_ROLE=(superuser viewer viewer "monitor read" elastic "documents:search")
	V_TGT=("" "" "" "" "" books) V_ST=(reserved on off reserved on invalidated) V_INFO=("" "" "" "" "expires 2027-01-01" "")
	CURN=docker:search-es
	CURDB=products
	CI=8
}

frames_states() {
	printf '%s\n' servers srsearch sridx srfld srobj srobjkind srtsk srusr srqry databases tables objects sessions users queries search \
		vlock vtx vrepl vslow vidx vbloat vgrow vconf vmem qrycheck vempty \
		vcluster vsentinel mgsrv mgcoll mgsess mssess pgbpool psqpool \
		noresults help settings pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' sridxclosed srts srsearcherr srauth srdocker srdown srsqlite srpend dbtpl schrow schon \
		tblvac tblview tblexact tbllong schfilter objidx objinv objfunc \
		objproc objtrig objseq objevent objkind sessrun sesslong usrsuper \
		usrlogin usrsel noserver dberr redis redisdb redissrv qrysaved qryerr qrylong \
		qryempty qryro qrynosrv vlockdeep vslot verr vunread vredis \
		mgdb mgobj mgusr mgqry msdb mstbl msobj msusr plsess plsrv pltbl end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. servers carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' servers help
}

fr_db_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

frames_apply() { # STATE
	local st=$1
	SHEET=0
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	BUSY_PCT=-1
	MARKS=" "
	NMARK=0
	fr_db_linux

	case $st in
	sridx | sridxclosed)
		fr_db_search
		SHEET=1
		;;
	srfld)
		fr_db_search
		SHEET=2
		;;
	srqry)
		fr_db_queries
		fr_db_search
		Q_KIND+=(s h h) Q_ENG+=(elastic elastic meili) Q_SRV+=(docker:search-es docker:search-es docker:search-ms)
		Q_DB+=(products products movies) Q_AT+=(20261218-100000 20261218-100500 20261218-101000) Q_SECS+=(0.48s 0.51s 0.50s)
		Q_RC+=(0 1 0) Q_RES+=("HTTP 200 · 18 lines" "error: HTTP 404: no such index [nope]" "HTTP 200 · 14 lines")
		Q_NAME+=(health "" "") Q_SQL+=("GET /_cluster/health" $'POST /products/_search\n{"query":{"match":{"name":"a very long product name to search for"}}}' $'POST /indexes/movies/search\n{"q":"A"}')
		SHEET=6
		;;
	srobj | srtsk | srusr)
		fr_db_search
		case $1 in srobj) SHEET=3 ;; srtsk) SHEET=4 ;; *) SHEET=5 ;; esac
		;;
	vlock | vlockdeep) fr_db_view l ;;
	vtx) fr_db_view t ;;
	vrepl | vslot) fr_db_view r ;;
	vslow) fr_db_view q ;;
	vidx) fr_db_view i ;;
	vbloat) fr_db_view b ;;
	vgrow) fr_db_view g ;;
	vconf) fr_db_view c ;;
	vmem)
		fr_db_redis
		fr_db_view m
		;;
	vempty)
		fr_db_view q
		zv_reset
		ZFOR="q|$CURN|$CURDB"
		Z_MSG="pg_stat_statements is not loaded — i sets it up (needs a restart)"
		Z_NOTE="Postgres counts its statements only with the extension pg_stat_statements, which has to be loaded when the server starts."$'\n'
		;;
	verr)
		fr_db_view l
		zv_reset
		ZFOR="l|$CURN|$CURDB"
		fr_z_add "NOT READABLE" 0 "lock waits" error r "" "" "" 0 "#error~ERROR 1227 (42000) at line 2: Access denied; you need (at least one of) the PROCESS privilege(s) for this operation — this login may not read it~"
		;;
	vunread)
		SHEET=4 SVIEW=r
		;;
	vredis)
		fr_db_redis
		SHEET=4 SVIEW=q ZFOR="q|$CURN|$CURDB"
		fr_z_add "" 0 "HGETALL cart:42" 120ms r 4m 88 "" 0 "took~120ms~ran~4m ago~client~127.0.0.1:51234~#command~HGETALL cart:42~"
		;;
	vcluster | vsentinel)
		fr_db_redis
		SHEET=4 SVIEW=r ZFOR="r|$CURN|$CURDB"
		if [[ $st == vcluster ]]; then
			fr_z_add CLUSTER 0 cluster failing r "10922 slots up" CLU "" 0 "state~fail~slots~16384 of 16384~failing~5462 slots~nodes~6~!~Slots without a working server. Commands on their keys fail, and with cluster-require-full-coverage (the default) every other command does too.~"
			fr_z_add CLUSTER 0 "172.20.0.2:6379 (this node)" ok y "5461 slots" N:1 "" 0 "role~master~slots~5461 of 16384~ranges~0-5460~moving~[5->-292f8b365bb7edb5e285caf0b7e6ddc7265d2f4f]~!~No replica: when this node fails, its slots have no server and commands on their keys fail.~"
			fr_z_add CLUSTER 1 "redis-cluster-node-with-a-very-long-name.internal:6379" "maybe down" y replica N:2 "" 0 "role~replica of 172.20.0.2:6379~"
		else
			fr_z_add SENTINEL 0 "mymaster 10.0.0.2:6379" "no quorum" r "1/3 agree" S:mymaster "" 0 "quorum~2 of 3 sentinels~!~NOQUORUM 1 usable Sentinels. Not enough available Sentinels to reach the specified quorum for this master~"
			fr_z_add SENTINEL 1 "replica 10.0.0.3:6379" ok g "" S:r "" 0 "link~ok~"
			fr_z_add SENTINEL 1 "sentinel 10.0.0.5:26379" "maybe down" y "" S:s "" 0 "heard~31s ago~"
		fi
		Z_NOTE="The cluster as this node sees it; another node can see it differently for a moment."$'\n'
		;;
	mg*)
		fr_db_more 0
		case $st in mgdb) SHEET=1 ;; mgcoll) SHEET=2 ;; mgobj) SHEET=3 ;; mgsess) SHEET=4 ;; mgusr) SHEET=5 ;; mgqry)
			SHEET=6
			fr_q_add h mongodb docker:mongo shop 20261217-101700 0.05s 0 "(12 documents)" "" 'db.orders.find({qty: {$gt: 5}}).sort({created: -1})'
			;;
		esac
		;;
	msdb | mstbl | msobj | mssess | msusr)
		fr_db_more 1
		case $st in msdb) SHEET=1 ;; mstbl) SHEET=2 ;; msobj) SHEET=3 ;; mssess) SHEET=4 ;; *) SHEET=5 ;; esac
		;;
	pgbpool | plsess | plsrv | pltbl)
		fr_db_more 2
		case $st in plsess) SHEET=4 ;; plsrv) SHEET=0 ;; pltbl) SHEET=2 ;; esac
		;;
	psqpool) fr_db_more 3 ;;
	srobjkind)
		fr_db_search
		SHEET=3 SR_OKIND=p SR_OKIND_FOR=$CURN
		;;
	servers | srauth | srdocker | srdown | srsqlite | srpend | srsearch | srts | srsearcherr) SHEET=0 ;;
	databases | dbtpl | schrow) SHEET=1 ;;
	schon)
		SHEET=1
		CURSCH=app
		;;
	tables | tblvac | tblview | tblexact | tbllong) SHEET=2 ;;
	schfilter)
		SHEET=2
		CURSCH=app
		;;
	objects | objidx | objinv | objfunc | objproc | objtrig | objseq | objevent) SHEET=3 ;;
	objkind)
		SHEET=3
		OKIND=t
		;;
	sessions | sessrun | sesslong) SHEET=4 ;;
	users | usrsuper | usrlogin | usrsel) SHEET=5 ;;
	queries | qrysaved | qryerr | qrylong)
		SHEET=6
		fr_db_queries
		;;
	qrycheck)
		SHEET=6
		fr_db_queries
		K_NAME=("${Q_NAME[0]// /_}") K_SRV=(prod-cluster-eu-west-1-primary) K_DB=(shopdb) K_WHAT=(rows) K_OP=(ge) K_W=(10) K_C=(100)
		K_CH=(ops-channel) K_CRON=("*/15 * * * *") K_SQL=("select 1") K_BAD=("")
		;;
	qryempty) SHEET=6 ;;
	qryro)
		SHEET=6
		fr_db_queries
		DB_READONLY=1
		;;
	qrynosrv)
		SHEET=6
		fr_db_queries
		CURN=""
		CURDB=""
		;;
	noserver)
		SHEET=2
		CURN=""
		CURDB=""
		;;
	dberr)
		SHEET=1
		D_NAME=() D_SIZE=() D_OWNER=() D_ENC=() D_TBL=() D_FLAG=()
		DET_ERR="permission denied for database shopdb"
		;;
	search)
		SHEET=2
		SEARCHING=1
		QUERY="order"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-db"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_db_reset
		LOADED=0
		;;
	empty)
		fr_db_reset
		;;
	toast)
		TOAST="✔ connected to prod-pg (16.4)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="probing database servers…"
		;;
	compact) DENSITY=compact ;;
	smallfull)
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	redis)
		SHEET=2
		fr_db_redis
		;;
	redisdb)
		SHEET=1
		fr_db_redis
		;;
	redissrv)
		fr_db_redis
		;;
	end) SHEET=6 && fr_db_queries ;;
	esac

	build_list

	case $st in
	srauth) fr_db_pick 4 ;;
	vcluster | psqpool | mgsess) fr_db_pick 1 ;;
	plsrv) fr_db_pick 2 ;;
	srdocker) fr_db_pick 3 ;;
	srdown) fr_db_pick 6 ;;
	srsqlite) fr_db_pick 5 ;;
	srpend) fr_db_pick 7 ;;
	srsearch) fr_db_pick 8 ;;
	sridxclosed) fr_db_pick 3 ;;
	srts) fr_db_pick 9 ;;
	srsearcherr) fr_db_pick 10 ;;
	dbtpl) fr_db_pick 3 ;;
	schrow) fr_db_pick $((SCH_BASE + 1)) ;;
	schon) fr_db_pick $((SCH_BASE + 1)) ;;
	tblvac) fr_db_pick 4 ;;
	tblview) fr_db_pick 3 ;;
	tblexact) fr_db_pick 2 ;;
	tbllong) fr_db_pick 6 ;;
	objidx) fr_db_pick 1 ;;
	objinv) fr_db_pick 3 ;;
	objfunc) fr_db_pick 4 ;;
	objproc) fr_db_pick 6 ;;
	objtrig) fr_db_pick 8 ;;
	objseq) fr_db_pick 9 ;;
	objevent) fr_db_pick 11 ;;
	objkind) fr_db_pick 8 ;;
	sessrun) fr_db_pick 2 ;;
	vlockdeep) fr_db_pick 3 ;;
	vslot) fr_db_pick 1 ;;
	sesslong) fr_db_pick 3 ;;
	usrsuper) fr_db_pick 1 ;;
	usrlogin) fr_db_pick 3 ;;
	usrsel) fr_db_pick 0 ;;
	redis) fr_db_pick 1 ;;
	qrysaved | qrycheck | qryro | qrynosrv) fr_db_pick 0 ;;
	qryerr) fr_db_pick 4 ;;
	qrylong) fr_db_pick 5 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
