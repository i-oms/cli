#!/usr/bin/env bash
# ============================================================================
#  tools/db/mssql.sh — SQL Server for the db tool (AGENTS.md §5q "SQL Server").
#  Sourced by run.sh, never run. Prefix ms_, constants MS_.
#
#  Everything goes through sqlcmd, in a container first. Read-mostly: lists,
#  definitions, rows, counts, queries, ending a session. Names go into T-SQL
#  quoted (db_qi [name], db_ql N'text').
# ============================================================================

# In the container: $1 database, $2 user, $3 f = a script from stdin | i = the shell;
# the rest goes to sqlcmd. The password is the container's own, in the environment.
# -C trusts the server's certificate: it is this very container, over loopback.
DB_SH_MS='d=$1 u=${2:-sa} m=$3; shift 3
c=""; for x in /opt/mssql-tools18/bin/sqlcmd /opt/mssql-tools/bin/sqlcmd "$(command -v sqlcmd 2>/dev/null)"; do [ -x "$x" ] && c=$x && break; done
[ -n "$c" ] || { echo "sqlcmd: command not found in this container" >&2; exit 127; }
p=${MSSQL_SA_PASSWORD:-${SA_PASSWORD:-}}; f=${MSSQL_SA_PASSWORD_FILE:-}; [ -z "$p" ] && [ -n "$f" ] && p=$(cat "$f")
[ -n "$p" ] || { echo "Login failed for user $u: the container has no password in its environment" >&2; exit 1; }
SQLCMDPASSWORD=$p; export SQLCMDPASSWORD; unset SQLCMDINI
if [ "$m" = i ]; then exec "$c" -S 127.0.0.1 -U "$u" -C ${d:+-d "$d"} "$@"; fi
umask 077; t=$(mktemp /tmp/.dbtool.XXXXXX) || exit 1
trap "rm -f $t" EXIT; trap "exit 129" HUP; trap : INT; trap "exit 143" TERM
cat >"$t"; "$c" -S 127.0.0.1 -U "$u" -C -l 5 ${d:+-d "$d"} -i "$t" "$@" </dev/null; r=$?; exit $r'

ms_client() { # idx db mode args... : q = rows, s = the script on stdin as it is (its options in args), i = the shell
	local i=$1 db=$2 m=$3 o=${C_OPT[$1]} OV DB_TF f r
	shift 3
	# -x: no $(variable) in a script. Not -X, which would also stop "!!command" lines:
	# it makes sqlcmd ignore SQLCMDPASSWORD. So no such line may get here: names from
	# the server have no line breaks (ms_sql), and ms_q_exec refuses one in a query.
	# -I: quoted identifiers, off in sqlcmd; the lists need it (FOR XML … .value).
	local -a a=()
	[[ $m == i ]] || a=(-x -I)
	[[ $m == q ]] && a+=(-r1 -h -1 -W -w 65535)
	if db_opt "$o" container; then
		if [[ $m == i ]]; then dk_tty exec -it "$OV" sh -c "$DB_SH_MS" sh "$db" "${C_USER[$i]}" i "$@"; else dk exec -i "$OV" sh -c "$DB_SH_MS" sh "$db" "${C_USER[$i]}" f ${a[@]+"${a[@]}"} "$@"; fi
		return
	fi
	command -v sqlcmd >/dev/null 2>&1 || {
		echo "sqlcmd: command not found" >&2
		return 127
	}
	db_pw "${C_NAME[$i]}"
	a=(-S "${C_HOST[$i]:-127.0.0.1},${C_PORT[$i]:-1433}" -l 5 ${a[@]+"${a[@]}"})
	if [[ -n ${C_USER[$i]} ]]; then a+=(-U "${C_USER[$i]}"); else a+=(-E); fi
	[[ -n $db ]] && a+=(-d "$db")
	db_opt "$o" ssl && a+=(-N)
	[[ $OS_NAME == Windows ]] && a+=(-f 65001)
	(
		[[ -n $PWV ]] && export SQLCMDPASSWORD=$PWV
		unset SQLCMDINI # a start script of its own
		[[ $m == i ]] && exec sqlcmd "${a[@]}" "$@"
		# Without one sqlcmd would ask on the terminal.
		[[ -n ${C_USER[$i]} && -z $PWV && -z ${SQLCMDPASSWORD:-} ]] && {
			echo "Login failed for user: no password (A sets it)" >&2
			exit 1
		}
		db_tmp_trap
		cat >"$DB_TF"
		f=$DB_TF
		# It takes a "/" in an argument for the start of an option.
		[[ $OS_NAME == Windows ]] && f=$(cygpath -w "$f")
		sqlcmd "${a[@]}" -i "$f" "$@" </dev/null
		r=$?
		exit $r
	)
}

ms_sql() { # sql -> MSQ : {{x}} is x on one line, without the separator
	MSQ=${1//'{{'/"REPLACE(REPLACE(REPLACE(CAST("}
	MSQ=${MSQ//'}}'/" AS nvarchar(2000)),CHAR(13),' '),CHAR(10),' '),'|','!')"}
	# Every part is a batch of its own: one that is refused does not take the others along.
	MSQ="SET NOCOUNT ON; SET LOCK_TIMEOUT 3000;"$'\nGO\n'"$MSQ"$'\nGO'
}

MS_PROBE="SELECT CONCAT('P|',CONVERT(nvarchar(64),SERVERPROPERTY('ProductVersion')),'|',DATEDIFF(SECOND,(SELECT create_date FROM sys.databases WHERE name='tempdb'),GETDATE()),'|',@@MAX_CONNECTIONS,'|',CASE WHEN SERVERPROPERTY('IsHadrEnabled')=1 THEN 'availability group' ELSE 'standalone' END,'|',{{DB_NAME()}},'|',{{SUSER_SNAME()}});
GO
SELECT CONCAT('S|',SUM(CAST(size AS bigint))*8192) FROM sys.master_files;
GO
SELECT CONCAT('N|',COUNT(*)) FROM sys.dm_exec_sessions WHERE is_user_process=1;"

ms_probe() { # idx -> its P line
	local i=$1 k a b c d e f ver="" up="" mx="" role="" cdb="" cu="" size="" n="" st=ok msg=""
	ms_sql "$MS_PROBE"
	db_qz "$i" "${C_DB[$i]}" "$MSQ"
	while IFS='|' read -r k a b c d e f; do
		case $k in
		P) ver=$a up=$b mx=$c role=$d cdb=$e cu=$f ;;
		S) size=$a ;;
		N) n=$a ;;
		esac
	done <<<"$QZ"
	if [[ -z $ver ]]; then
		db_errclass "$QZE"
		st=$EC
		while IFS= read -r msg; do [[ $msg == *[a-z]* && $msg != Msg\ * ]] && break; done <<<"$QZE"
		msg=${msg//|/!}
		msg=${msg:-no answer}
	fi
	printf 'P|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${C_NAME[$i]}" "$st" "$ver" "$up" "$n" "$mx" "$size" "$role" "${msg:0:300}" "$cdb" "$cu"
}

MS_SESS="SELECT CONCAT('X|',s.session_id,'|',{{s.login_name}},'|',{{DB_NAME(COALESCE(r.database_id,s.database_id))}},'|',{{COALESCE(c.client_net_address,s.host_name)}},'|',
CASE WHEN r.session_id IS NOT NULL THEN 'active' WHEN s.open_transaction_count>0 THEN 'idle in transaction' ELSE 'idle' END,'|',
DATEDIFF(SECOND,CASE WHEN r.session_id IS NOT NULL THEN r.start_time ELSE s.last_request_end_time END,GETDATE()),'|',
CASE WHEN r.blocking_session_id<>0 THEN CONCAT('Lock: behind ',r.blocking_session_id) ELSE r.wait_type END,'|',{{s.program_name}},'|',{{LEFT(t.text,2000)}},'|',
(SELECT MAX(DATEDIFF(SECOND,a.transaction_begin_time,GETDATE())) FROM sys.dm_tran_session_transactions x JOIN sys.dm_tran_active_transactions a ON a.transaction_id=x.transaction_id WHERE x.session_id=s.session_id),'|',CONVERT(varchar(33),s.login_time,126))
FROM sys.dm_exec_sessions s LEFT JOIN sys.dm_exec_requests r ON r.session_id=s.session_id LEFT JOIN sys.dm_exec_connections c ON c.session_id=s.session_id AND c.parent_connection_id IS NULL
OUTER APPLY sys.dm_exec_sql_text(COALESCE(r.sql_handle,c.most_recent_sql_handle)) t WHERE s.is_user_process=1 AND s.session_id<>@@SPID ORDER BY s.session_id;"

ms_cat() { # -> MSC, the lists of the connected database
	MSC="SELECT CONCAT('D|',{{d.name}},'|',(SELECT SUM(CAST(f.size AS bigint))*8192 FROM sys.master_files f WHERE f.database_id=d.database_id),'|',{{SUSER_SNAME(d.owner_sid)}},'|',d.collation_name,' ',LOWER(d.recovery_model_desc),' ',NULLIF(LOWER(d.state_desc),'online'),'||',CASE WHEN d.database_id<=4 THEN 's' END,CASE WHEN d.state<>0 THEN 'n' END) FROM sys.databases d ORDER BY d.name;
GO
SELECT TOP ($LIST_CAP) CONCAT('T|',{{s.name}},'|',{{o.name}},'|',COALESCE(x.n,0),'|',COALESCE(x.d,0)*8192,'|',COALESCE(x.i,0)*8192,'|',x.w,'|',CASE o.type WHEN 'V' THEN 'v' ELSE 'r' END,'|',COALESCE(x.f,0)*8192)
FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id OUTER APPLY (SELECT SUM(CASE WHEN p.index_id<2 AND a.type=1 THEN p.rows END) n, SUM(CASE WHEN p.index_id<2 THEN a.used_pages END) d, SUM(CASE WHEN p.index_id>1 THEN a.used_pages END) i, SUM(a.total_pages-a.used_pages) f, MIN(CASE p.index_id WHEN 0 THEN 'heap (no clustered index)' END) w
FROM sys.partitions p JOIN sys.allocation_units a ON a.container_id=CASE WHEN a.type=2 THEN p.partition_id ELSE p.hobt_id END WHERE p.object_id=o.object_id) x
WHERE o.type IN ('U','V') AND o.is_ms_shipped=0 ORDER BY COALESCE(x.d,0)+COALESCE(x.i,0) DESC, o.name;
GO
SELECT TOP ($((LIST_CAP * 2))) CONCAT('O|i|',{{s.name}},'|',{{i.name}},'|',{{o.name}},'|',(SELECT SUM(a.used_pages)*8192 FROM sys.partitions p JOIN sys.allocation_units a ON a.container_id=CASE WHEN a.type=2 THEN p.partition_id ELSE p.hobt_id END WHERE p.object_id=i.object_id AND p.index_id=i.index_id),'|',LOWER(i.type_desc),' (',
{{STUFF((SELECT ', '+c.name+CASE k.is_descending_key WHEN 1 THEN ' desc' ELSE '' END FROM sys.index_columns k JOIN sys.columns c ON c.object_id=k.object_id AND c.column_id=k.column_id WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>0 ORDER BY k.key_ordinal FOR XML PATH(''),TYPE).value('.','nvarchar(1000)'),1,2,'')}},')||',CASE WHEN i.is_primary_key=1 THEN 'p' END,CASE WHEN i.is_unique=1 THEN 'u' END,CASE WHEN i.is_disabled=1 THEN 'x' END,'|',i.object_id)
FROM sys.indexes i JOIN sys.objects o ON o.object_id=i.object_id JOIN sys.schemas s ON s.schema_id=o.schema_id WHERE i.index_id>0 AND o.is_ms_shipped=0 AND i.is_hypothetical=0 AND o.type IN ('U','V') ORDER BY o.name, i.index_id;
GO
SELECT TOP ($LIST_CAP) CONCAT('O|',CASE WHEN o.type IN ('P','PC') THEN 'p' WHEN o.type='TR' THEN 't' WHEN o.type='SO' THEN 's' ELSE 'f' END,'|',{{s.name}},'|',{{o.name}},'|',{{OBJECT_NAME(NULLIF(o.parent_object_id,0))}},'|0|',LOWER(REPLACE(o.type_desc,'_',' ')),'||',CASE WHEN o.type='TR' AND OBJECTPROPERTY(o.object_id,'ExecIsTriggerDisabled')=1 THEN 'x' END,'|',o.object_id)
FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id WHERE o.type IN ('P','PC','FN','IF','TF','FS','FT','TR','SO') AND o.is_ms_shipped=0 ORDER BY o.name;
GO
SELECT CONCAT('U|',{{p.name}},'|',COALESCE(IS_SRVROLEMEMBER('sysadmin',p.name),0),'|',1-p.is_disabled,'|',COALESCE(IS_SRVROLEMEMBER('dbcreator',p.name),0),'|',COALESCE(IS_SRVROLEMEMBER('securityadmin',p.name),0),'|0|',
{{STUFF((SELECT ' '+g.name FROM sys.server_role_members m JOIN sys.server_principals g ON g.principal_id=m.role_principal_id WHERE m.member_principal_id=p.principal_id ORDER BY g.name FOR XML PATH(''),TYPE).value('.','nvarchar(1000)'),1,1,'')}},'|')
FROM sys.server_principals p WHERE p.type IN ('S','U','G','E','X') AND p.name NOT LIKE '##%' ORDER BY p.name;
GO
SELECT CONCAT('G|',{{SUSER_SNAME(u.sid)}},'|in ',{{DB_NAME()}},': ',{{STRING_AGG(r.name,', ')}}) FROM sys.database_principals u JOIN sys.database_role_members m ON m.member_principal_id=u.principal_id JOIN sys.database_principals r ON r.principal_id=m.role_principal_id WHERE SUSER_SNAME(u.sid) IS NOT NULL GROUP BY u.sid;
GO
$MS_SESS"
}

ms_details() { # idx db mode
	local l rc
	if [[ $3 == sess ]]; then MSC=$MS_SESS; else ms_cat; fi
	ms_sql "$MSC"
	db_qz "$1" "$2" "$MSQ"
	rc=$?
	while IFS= read -r l; do [[ $l == [DTOXUG]\|* ]] && printf '%s\n' "$l"; done <<<"$QZ"
	[[ $3 == sess ]] && return 0
	while IFS= read -r l; do
		# "Msg 300, Level 14, …" and then the sentence
		[[ -n ${l//[[:space:]]/} && $l != Msg\ * && $l != Warning:* && $l != *STRING_AGG* ]] || continue
		printf 'E|%s\n' "${l//|/!}"
		rc=0
		break
	done <<<"$QZE"
	((rc)) && printf 'E|no complete answer from the server\n'
	return 0
}

# --- Views ------------------------------------------------------------------------------
ms_out() { # idx db sql [sqlcmd-option...] : as a table, or as the options say
	local i=$1 d=$2 q=$3
	shift 3
	(($#)) || set -- -W -s "|" -w 65535
	printf '%s\n' "SET NOCOUNT ON; SET LOCK_TIMEOUT 3000;" GO "$q" GO | ut_tmo "$DB_TMO" ms_client "$i" "$d" s "$@" 2>&1
}

ms_settings_out() { # idx
	ms_out "$1" "" "SELECT @@VERSION AS version;
GO
SELECT name, value, value_in_use, minimum, maximum, description FROM sys.configurations ORDER BY name;"
}

ms_db_out() { # idx db
	ms_out "$1" "$2" "SELECT name, state_desc, recovery_model_desc, compatibility_level, collation_name, is_read_only, is_read_committed_snapshot_on, log_reuse_wait_desc, create_date FROM sys.databases WHERE database_id=DB_ID();
GO
SELECT name, type_desc, CAST(size AS bigint)*8/1024 AS size_mb, CAST(FILEPROPERTY(name,'SpaceUsed') AS bigint)*8/1024 AS used_mb, CASE max_size WHEN -1 THEN 'no limit' ELSE CAST(CAST(max_size AS bigint)*8/1024 AS varchar(20))+' MB' END AS limit, physical_name FROM sys.database_files;
GO
SELECT TOP (5) type, backup_finish_date, CAST(backup_size/1048576 AS bigint) AS size_mb FROM msdb.dbo.backupset WHERE database_name=DB_NAME() ORDER BY backup_finish_date DESC;"
}

ms_ref() { # schema name -> QL, the literal OBJECT_ID() takes
	local a
	db_qi mssql "$1"
	a=$QI
	db_qi mssql "$2"
	db_ql mssql "$a.$QI"
	QL=N$QL
}

ms_table_out() { # idx table-index
	ms_ref "${T_SCH[$2]}" "${T_NAME[$2]}"
	ms_out "$1" "$CURDB" "SELECT c.name, TYPE_NAME(c.user_type_id) AS type, CASE c.max_length WHEN -1 THEN 'max' ELSE CAST(c.max_length AS varchar(10)) END AS bytes, c.precision, c.scale, c.is_nullable AS nullable, c.is_identity AS [identity], d.definition AS [default] FROM sys.columns c LEFT JOIN sys.default_constraints d ON d.object_id=c.default_object_id WHERE c.object_id=OBJECT_ID($QL) ORDER BY c.column_id;
GO
SELECT i.name AS [index], i.type_desc, i.is_unique, i.is_primary_key, i.filter_definition FROM sys.indexes i WHERE i.object_id=OBJECT_ID($QL) AND i.index_id>0;
GO
SELECT f.name AS foreign_key, OBJECT_NAME(f.parent_object_id) AS from_table, OBJECT_NAME(f.referenced_object_id) AS to_table, f.delete_referential_action_desc AS on_delete FROM sys.foreign_keys f WHERE f.parent_object_id=OBJECT_ID($QL) OR f.referenced_object_id=OBJECT_ID($QL);
GO
SELECT name AS [check], definition FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID($QL);"
	[[ ${T_KIND[$2]} == v ]] && ms_def "$1" "OBJECT_ID($QL)"
	return 0
}

ms_def() { # idx object-id-expression : a module's text, whole
	ms_out "$1" "$CURDB" "SELECT COALESCE((SELECT definition FROM sys.sql_modules WHERE object_id=$2), N'-- no text: it is encrypted, not written in T-SQL, or this login may not read it');" -y 0 # takes no -h beside it
}

ms_obj_out() { # idx object-index
	local id=${O_ID[$2]} q
	[[ $id =~ ^-?[0-9]+$ ]] || id=0
	case ${O_KIND[$2]} in
	i)
		db_ql mssql "${O_NAME[$2]}"
		q=N$QL
		ms_out "$1" "$CURDB" "SELECT i.name, i.type_desc, i.is_unique, i.is_primary_key, i.fill_factor, i.is_disabled, i.filter_definition FROM sys.indexes i WHERE i.object_id=$id AND i.name=$q;
GO
SELECT c.name AS [column], k.key_ordinal AS position, k.is_descending_key AS descending, k.is_included_column AS included FROM sys.indexes i JOIN sys.index_columns k ON k.object_id=i.object_id AND k.index_id=i.index_id JOIN sys.columns c ON c.object_id=k.object_id AND c.column_id=k.column_id WHERE i.object_id=$id AND i.name=$q ORDER BY k.key_ordinal;
GO
SELECT u.user_seeks, u.user_scans, u.user_lookups, u.user_updates, u.last_user_seek, u.last_user_scan FROM sys.dm_db_index_usage_stats u JOIN sys.indexes i ON i.object_id=u.object_id AND i.index_id=u.index_id WHERE u.database_id=DB_ID() AND i.object_id=$id AND i.name=$q;"
		;;
	s) ms_out "$1" "$CURDB" "SELECT name, TYPE_NAME(user_type_id) AS type, start_value, increment, minimum_value, maximum_value, current_value, is_cycling FROM sys.sequences WHERE object_id=$id;" ;;
	*) ms_def "$1" "$id" ;;
	esac
}

ms_grants_out() { # idx login
	db_ql mssql "$2"
	ms_out "$1" "$CURDB" "SELECT r.name AS server_role FROM sys.server_role_members m JOIN sys.server_principals r ON r.principal_id=m.role_principal_id JOIN sys.server_principals p ON p.principal_id=m.member_principal_id WHERE p.name=N$QL;
GO
SELECT s.state_desc, s.permission_name, s.class_desc FROM sys.server_permissions s JOIN sys.server_principals p ON p.principal_id=s.grantee_principal_id WHERE p.name=N$QL;
GO
SELECT DB_NAME() AS [database], u.name AS [user], r.name AS role FROM sys.database_principals u LEFT JOIN sys.database_role_members m ON m.member_principal_id=u.principal_id LEFT JOIN sys.database_principals r ON r.principal_id=m.role_principal_id WHERE u.sid=SUSER_SID(N$QL);
GO
SELECT d.state_desc, d.permission_name, d.class_desc, OBJECT_SCHEMA_NAME(d.major_id) AS [schema], OBJECT_NAME(d.major_id) AS object FROM sys.database_permissions d JOIN sys.database_principals u ON u.principal_id=d.grantee_principal_id WHERE u.sid=SUSER_SID(N$QL);"
}

ms_count_job() { # idx db table-ref -> C|n
	ms_sql "SELECT CONCAT('C|',COUNT_BIG(*)) FROM $3;"
	db_qz "$1" "$2" "$MSQ"
	printf '%s\n' "$QZ"
}

# --- Rows ---------------------------------------------------------------------------------
ms_rows_page() { # op offset ; MR_REF from ms_rows
	local off=0 lim=$DB_ROWS n out of=""
	case $1 in
	next) off=$2 ;;
	prev)
		off=$(($2 - DB_ROWS))
		((off < 0)) && lim=$2 off=0
		;;
	last)
		ms_count_job "$CI" "$CURDB" "$MR_REF" >/dev/null
		n=""
		while IFS= read -r out; do [[ $out == C\|* ]] && n=${out#C|}; done <<<"$QZ"
		[[ $n =~ ^[0-9]+$ ]] || {
			echo "no count within ${DB_TMO}s (DB_TMO), so the end is not known"
			return 1
		}
		MR_N=$n
		off=$((n > 0 ? (n - 1) / DB_ROWS * DB_ROWS : 0))
		;;
	esac
	# Text past 256 characters is cut by sqlcmd; R shows a whole value.
	# One batch: a SELECT that is refused ends it, and one that fails later leaves its error number.
	out=$(ms_out "$CI" "$CURDB" "DECLARE @n int, @e int;
SELECT * FROM $MR_REF ORDER BY $MR_ORD OFFSET $off ROWS FETCH NEXT $lim ROWS ONLY;
SELECT @n=@@ROWCOUNT, @e=@@ERROR;
SELECT CONCAT('__PAGE__ ',@e,' ',@n) AS [__PAGE__H];") || {
		printf '%s\n' "$out"
		return 1
	}
	out=${out//$'\r'/}
	n=${out##*$'\n'"__PAGE__ 0 "} # the server's own count: a value may hold line breaks
	n=${n%%$'\n'*}
	[[ $out == *$'\n'"__PAGE__ 0 "* && $n =~ ^[0-9]{1,9}$ ]] || {
		printf '%s\n' "${out%$'\n'__PAGE__H*}"
		return 1
	}
	out=${out%$'\n'__PAGE__H*}
	while [[ $out == *$'\n' ]]; do out=${out%$'\n'}; done
	if [[ $1 == first ]]; then
		printf '%s$ SELECT * FROM %s%s\n' "$DI" "$MR_REF" "$R"
		[[ $MR_ORD == "(SELECT NULL)" ]] && printf '%sNo primary key: rows can repeat or be missed between pages.%s\n' "$YE" "$R"
		printf '\n'
	fi
	printf '%s\n' "$out"
	PB_A=$off PB_Z=$((off + n)) PB_H=$((off == 0)) PB_T=$((n < lim))
	[[ $1 == last ]] && PB_T=1
	((MR_N >= PB_Z && MR_N > 0)) && of=" of about $MR_N"
	if ((n)); then PB_LAB="rows $((off + 1))-$PB_Z$of"; else PB_LAB="no rows"; fi
	return 0
}

ms_rows() { # Enter on a table
	local MR_REF MR_ORD="(SELECT NULL)" MR_N=${T_ROWS[$GI]} l
	[[ $MR_N =~ ^[0-9]+$ ]] || MR_N=0
	db_tbl_ref "$GI"
	MR_REF=$TR
	ms_ref "${T_SCH[$GI]}" "${T_NAME[$GI]}"
	term_open "Rows — ${T_SCH[$GI]}.${T_NAME[$GI]}"
	ms_sql "SELECT CONCAT('K|',QUOTENAME(c.name)) FROM sys.indexes i JOIN sys.index_columns k ON k.object_id=i.object_id AND k.index_id=i.index_id JOIN sys.columns c ON c.object_id=k.object_id AND c.column_id=k.column_id WHERE i.is_primary_key=1 AND i.object_id=OBJECT_ID($QL) ORDER BY k.key_ordinal;"
	db_qz "$CI" "$CURDB" "$MSQ"
	while IFS= read -r l; do
		[[ $l == "K|["* ]] || continue
		if [[ $MR_ORD == "(SELECT NULL)" ]]; then MR_ORD=${l#K|}; else MR_ORD+=", ${l#K|}"; fi
	done <<<"$QZ"
	PB_KEYFN="" PB_HINT=""
	page_blocks ms_rows_page
	RETURN_SCAN=none
	term_close
}

# --- Queries ----------------------------------------------------------------------------------
# T-SQL needs no ";" between statements and has no read-only session. So a query is
# a read only when it starts with SELECT or WITH and no word in it can change
# anything; a read runs in a transaction that is rolled back. A line that sqlcmd
# takes for itself (GO, :out file, :r file) is never part of a read.
MS_Q_AWK='BEGIN { RS = "\001"
	n = split("INSERT UPDATE DELETE MERGE INTO EXEC EXECUTE CREATE ALTER DROP TRUNCATE GRANT REVOKE DENY BACKUP RESTORE KILL SHUTDOWN DBCC BULK OPENROWSET OPENQUERY OPENDATASOURCE WRITETEXT UPDATETEXT RECONFIGURE USE SET DECLARE WAITFOR BEGIN COMMIT ROLLBACK SAVE REVERT ENABLE DISABLE ADD SEND RECEIVE CHECKPOINT NEXT DEALLOCATE OPEN PRINT RAISERROR THROW IF WHILE GOTO", a, " ")
	for (i = 1; i <= n; i++) W[a[i]] = 1 }
{
	gsub(/\r/, "\n") # it ends a "--" comment too
	s = raw = $0; o = ""; why = ""
	while (s != "") {
		if (!match(s, /[\047"[]|--|\/\*/)) { o = o s; break }
		c = substr(s, RSTART, RLENGTH); o = o substr(s, 1, RSTART - 1) " "; s = substr(s, RSTART + RLENGTH)
		if (c == "--") { if (match(s, /\n/)) s = substr(s, RSTART); else s = ""; continue }
		if (c == "/*") { e = index(s, "*/"); if (!e || index(substr(s, 1, e), "/*")) { why = "a comment this check cannot read"; s = "" } else s = substr(s, e + 2); continue }
		q = c == "[" ? "]" : c
		while ((e = index(s, q)) && substr(s, e + 1, 1) == q) s = substr(s, e + 2)
		if (!e) { why = "a quote without an end"; s = "" } else s = substr(s, e + 1)
		o = o "x " # T-SQL needs no blank behind a quote: SELECT \047a\047DELETE FROM t
	}
	u = toupper(o); gsub(/[0-9]\./, "& ", u); gsub(/[^A-Z0-9_@#$.]+/, " ", u); sub(/^ /, "", u)
	n = split(u, w, " "); bad = ""
	for (i = 1; i <= n; i++) {
		if (why == "" && w[i] in W) why = w[i]
		# … nor behind a number: SELECT 1DELETE FROM t
		if (why == "" && w[i] ~ /^[.$]*[0-9]/ && w[i] !~ /^[.$]*[0-9.]+(E[0-9]*)?[.]?$/ && w[i] !~ /^0X[0-9A-F]*$/) why = "a word right behind a number"
		if (w[i] ~ /^(DROP|TRUNCATE|SHUTDOWN|RESTORE)$/ && bad == "") bad = w[i]
		if ((w[i] == "DELETE" || w[i] == "UPDATE") && (" " u " ") !~ / WHERE /) bad = w[i] " without WHERE: every row"
	}
	if (n && w[1] != "SELECT" && w[1] != "WITH" && why == "") why = w[1]
	m = split(raw, L, "\n")
	for (i = 1; i <= m; i++) { l = toupper(L[i]); if (l ~ /^[ \t]*(:|!!)|^[ \t]*(GO|EXIT|QUIT|RESET|ED|LIST)([^A-Z0-9_]|$)/) { why = "a command of sqlcmd"; cmd = l !~ /^[ \t]*GO/ || cmd } }
	print bad != "" ? "danger" : why != "" ? "write" : "read"
	print bad != "" ? bad : why
	print cmd + 0
}'

ms_q_class() { # query -> QCL QWHY QN ; QCMD 1 = it holds a command of sqlcmd other than GO
	QN=1
	{
		read -r QCL
		IFS= read -r QWHY
		read -r QCMD
	} <<<"$(printf '%s' "$1" | LC_ALL=C awk "$MS_Q_AWK")"
	[[ -n $QCL ]] || QCL=write QWHY="not understood" QCMD=1
}

ms_q_exec() { # idx db query out-file guard -> QRC QERR QSEEN QSUM QLAST, as q_exec
	local tok="__DBQ_END_${RANDOM}${RANDOM}__" q=$3
	ms_q_class "$3"
	if ((QCMD)); then
		# ":r", ":out" and "!!" reach the files and the programs of this machine.
		QERR="refused: a command of sqlcmd works only in the shell (e)"
		printf '%s\n' "$QERR" >"$4"
		QRC=1 QSEEN=0 QSUM="" QLAST=""
		return 0
	elif [[ $QCL == read ]]; then
		q="BEGIN TRANSACTION;"$'\n'"$q"$'\n'"IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;"
	elif (($5)); then
		printf 'refused: %s is not a read, and the tool is read-only\n' "$QWHY" >"$4"
		QRC=1 QSEEN=0 QSUM="" QLAST="" QERR="refused: not a read"
		return 0
	fi
	q+=$'\nGO\n'"PRINT '$tok';"$'\nGO'
	if ((DB_QTMO > 0)); then
		printf '%s\n' "$q" | ut_tmo "$DB_QTMO" ms_client "$1" "$2" s -b -W -s "|" -w 65535 >"$4.raw" 2>&1
	else
		printf '%s\n' "$q" | ms_client "$1" "$2" s -b -W -s "|" -w 65535 >"$4.raw" 2>&1
	fi
	QRC=$? QSEEN=0 QSUM="" QLAST="" QERR=""
	LC_ALL=C awk -v T="$tok" -v M="$4.m" '{ sub(/\r$/, "") } index($0, T) { seen = 1; next } { print }
		msg { err = err == "" ? $0 : err; msg = 0 }
		/^Msg [0-9]+, Level / { split($0, a, /[ ,]+/); msg = a[4] > 10 }
		/^Sqlcmd: Error/ && err == "" { err = $0 }
		/^\([0-9]+ rows? affected\)$/ { sum = $0 }
		/[^ \t]/ { last = $0 }
		END { print seen + 0 > M; print sum > M; print err > M; print last > M }' "$4.raw" >"$4"
	[[ -r $4.m ]] && {
		read -r QSEEN
		IFS= read -r QSUM
		IFS= read -r QERR
		IFS= read -r QLAST
	} <"$4.m"
	rm -f -- "$4.raw" "$4.m"
}

# --- Keys -----------------------------------------------------------------------------------------
ms_kill() { # K, K again within 10 s : a query alone cannot be cancelled from outside, so the session ends
	local id=${X_ID[$GI]} b=${X_BORN[$GI]}
	action_busy && return
	[[ $id =~ ^[0-9]+$ && $b =~ ^[0-9T:.-]+$ ]] || return
	if [[ $LASTK_ID != "$CURN:$id" ]] || ((SECONDS - LASTK_AT > 10)); then
		LASTK_ID="$CURN:$id" LASTK_AT=$SECONDS
		toast "SQL Server can only end the whole session — K again within 10 s does it and rolls back what is open" "$YE"
		return
	fi
	DB_SHOW_PREFIX="sqlcmd $CURN> " DB_SHOW="KILL $id"
	quick "ending session ${id}…" "session $id is told to end (a rollback can take its time)" ms_kill_job "$CI" "$id" "$b"
}

ms_kill_job() { # idx id login-time : only while the number still belongs to the same login
	ms_sql "IF EXISTS (SELECT 1 FROM sys.dm_exec_sessions WHERE session_id=$2 AND is_user_process=1 AND CONVERT(varchar(33),login_time,126)='$3') BEGIN EXEC('KILL $2'); SELECT 'K|done'; END ELSE SELECT 'K|gone';"
	db_qz "$1" "" "$MSQ"
	[[ $QZ == *"K|done"* && $QZE != *"Msg "* ]] && return 0
	if [[ $QZ == *"K|gone"* ]]; then echo "not done: that session has ended already"; else printf '%s\n' "${QZE:-no answer from the server}"; fi
	return 1
}

ms_act() { # key : 0 = done here (or has no meaning here), 1 = the tool's own action fits
	case $SHEET:$1 in
	4:K) if sel_gi && sr_rw; then ms_kill; fi ;;
	0:D | 1:[DUxidCa] | 2:[DxdCa] | 3:[dxa] | 4:f | 5:[iPdtE]) toast "SQL Server is read-only here, but for K and R — e opens sqlcmd" "$YE" ;;
	[1-6]:X) toast "run the query in the shell (e) after  SET SHOWPLAN_TEXT ON" "$YE" ;;
	6:[DA]) toast "this does not work on SQL Server yet — Enter shows the rows" "$YE" ;;
	*) return 1 ;;
	esac
	return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'mssql.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
