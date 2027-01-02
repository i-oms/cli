#!/usr/bin/env bash
# ============================================================================
#  tools/db/advice.sh — the advice views of the db tool (AGENTS.md §5q "Views").
#  Sourced by run.sh after insight.sh, never run. Prefix ad_.
#
#  DATABASES  a   c  extensions and settings (postgres)
#                 m  memory, persistence, keys and settings (redis)
#  TABLES     a   g  table growth (every SQL engine)
#  OBJECTS    a   b  reclaimable space, after the index advice (postgres, mysql, mariadb)
#
#  They use insight.sh's frame: an ad_* job prints its Z / M lines. Only E on a
#  redis setting changes anything.
#
#  Sizes over time: DB_STATE/sizes.conf, one block per database and day:
#    S|epoch|server|database     then its tables, largest first:
#    T|schema|table|bytes|rows
# ============================================================================

AD_EVERY=72000 # s between two samples of a database: one a day
AD_KEEP=60     # samples kept for a database
AD_TABLES=300  # tables in a sample
AD_ALL=400     # samples in the file
AD_SEEN="|"    # databases whose sample of today was made or found in this session
DB_SAMPLE=${DB_SAMPLE:-2000} # redis keys looked at
[[ $DB_SAMPLE =~ ^[1-9][0-9]{0,4}$ ]] || DB_SAMPLE=2000

# --- Growth ---------------------------------------------------------------------
ad_sample_due() { # server database : 0 when this session did not look for today's sample yet
	[[ ${C_ENG[$CI]} != redis && -n $2 && -z $CURSCH && -z ${GATE:-} ]] || return 1
	case ${C_ENG[$CI]} in postgres | mysql | mariadb | sqlite) ;; *) return 1 ;; esac # the engines of the growth view
	[[ $AD_SEEN != *"|$1/$2|"* ]]
}

ad_sample_job() { # server database ; stdin: the scan's rows. Adds a sample when the last one is old enough
	local f="$DB_STATE/sizes.conf" tmp rc
	declare -F ut_lock >/dev/null || return 0
	[[ -d $DB_STATE ]] || (umask 077 && mkdir -p -- "$DB_STATE") 2>/dev/null || return 0
	ut_lock "$f.lock" 3 || return 0
	[[ -e $f ]] || : >"$f"
	ut_now
	tmp="$f.tmp.$$"
	# Two reads of the file: which samples are too many, then the rest as it is.
	(
		umask 077
		AD_K="$1|$2" LC_ALL=C awk -F'|' -v now="$UT_AT" -v every="$AD_EVERY" -v keep="$AD_KEEP" -v max="$AD_TABLES" -v all="$AD_ALL" '
			BEGIN { me = ENVIRON["AD_K"] }
			pass == 1 { if ($1 == "S") { k = $3 "|" $4; n[k]++; N++; if (k == me) last = $2 } next }
			pass == 2 {
				if (!asked++ && last != "" && now - last < every && now >= last) { early = 1; exit 3 }
				if ($1 == "S") {
					k = $3 "|" $4; c[k]++; i++
					drop = (c[k] <= n[k] - keep + (k == me)) || (i <= N - all + 1) || $2 > now
				}
				if (!drop) print
				next
			}
			$1 == "T" && $8 != "v" {
				b = $5 + $6
				if (b > 0 && m < max) { if (!m++) print "S|" now "|" me; print "T|" $2 "|" $3 "|" sprintf("%.0f", b) "|" $4 }
			}' pass=1 "$f" pass=2 "$f" pass=3 - >"$tmp" 2>/dev/null
	)
	rc=$?
	if ((rc == 0)) && [[ -s $tmp ]]; then mv -f -- "$tmp" "$f"; else rm -f -- "$tmp"; fi
	ut_unlock "$f.lock"
	return 0
}

ad_grow_job() { # idx db
	local f="$DB_STATE/sizes.conf"
	ut_now
	[[ -r $f ]] || f=/dev/null
	AD_K="${C_NAME[$1]}|$2" LC_ALL=C awk -F'|' -v now="$UT_AT" -v file="$DB_STATE/sizes.conf" "$ZV_AWK"'
	BEGIN { me = ENVIRON["AD_K"] }
	$1 == "S" { on = ($3 "|" $4 == me); if (on) { n++; t[n] = $2 } next }
	on && $1 == "T" {
		k = $2 "." $3
		if (!(k in idx)) { idx[k] = ++m; K[m] = k; NM[m] = ($2 == "public" || $2 == "main" ? "" : $2 ".") $3 }
		i = idx[k]; c[i]++; A[i, c[i]] = n; B[i, c[i]] = $4; R[i, c[i]] = $5; tot[n] += $4
	}
	function sg(b) { return (b < 0 ? "-" : "+") by(b < 0 ? -b : b) }
	function ago(x) { return int((now - x) / 86400) "d ago" }
	# first..last of one table (i = 0: the whole database)
	function row(i,   o, l, dt, per, was, is, st, c0, g, s, j, pct, w) {
		l = i ? c[i] : n
		is = i ? B[i, l] : tot[l]
		# the oldest one inside 30 days
		for (o = 1; o < l; o++) if (t[i ? A[i, o] : o] >= t[n] - 30 * 86400) break
		was = i ? B[i, o] : tot[o]; w = t[i ? A[i, o] : o]
		dt = (t[n] - w) / 86400
		if (o == l || dt < 0.5) { g = "NEW"; st = by(is); c0 = "d"; per = "" }
		else {
			per = (is - was) / dt; pct = was > 0 ? 100 * (is - was) / was : 0
			st = per > -512 && per < 512 ? "same" : sg(per) "/day"
			g = st == "same" ? "UNCHANGED" : per > 0 ? "GROWS" : "SHRINKS"
			c0 = st == "same" ? "d" : per * 30 >= is * 0.3 && per >= 1048576 ? "y" : "g"
		}
		d("now", by(is))
		if (per != "") {
			d("then", by(was) " (" ago(w) ")"); d("change", sg(is - was) sprintf(" (%+.0f%%)", pct)); d("a day", sg(per))
			if (per >= 512) { d("30 days", by(is + 30 * per)); d("doubles", is / per < 3650 ? "in " int(is / per + 0.5) " days at this pace" : "") }
			if (i) d("rows", "about " num(R[i, l]) ", " num(R[i, o]) " then")
		}
		s = ""
		for (j = l; j >= 1 && l - j < 15; j--) s = s (s == "" ? "" : " · ") by(i ? B[i, j] : tot[j]) " " ago(t[i ? A[i, j] : j])
		d("#sizes", s)
		if (c0 == "y") d("!", "It grows by a third or more in a month. Look whether old rows can go, or whether the disk has room for it.")
		G[i] = i ? g : "WHOLE DATABASE"; P[i] = per == "" ? is : per < 0 ? -per : per
		z0(G[i], i ? NM[i] : "all listed tables", st, c0, by(is), i ? K[i] : "*")
	}
	function z0(g, nm, st, c0, aux, id) { OUT[g] = OUT[g] SUBSEP sprintf("%020.0f", P[id == "*" ? 0 : idx[id]]) "\t" line(g, nm, st, c0, aux, id) }
	function line(g, nm, st, c0, aux, id,   s) {
		s = "Z|" g "|0|" cl(nm) "|" cl(st) "|" c0 "|" cl(aux) "|" cl(id) "||0|" D
		D = ""
		return s
	}
	function put(g,   a, k, i, j, x) {
		k = split(OUT[g], a, SUBSEP)
		for (i = 3; i <= k; i++) { x = a[i]; for (j = i - 1; j >= 2 && a[j] < x; j--) a[j + 1] = a[j]; a[j + 1] = x }
		for (i = 2; i <= k && i <= 101; i++) print substr(a[i], index(a[i], "\t") + 1)
	}
	END {
		if (n < 2) {
			msg(n ? "one sample so far, from " dur(now - t[1]) " ago — a change shows from the next day on" : "no sizes remembered yet — r reads the tables")
		} else {
			row(0)
			for (i = 1; i <= m; i++) { if (A[i, c[i]] == n) row(i); else gone++ }
			split("WHOLE DATABASE;GROWS;SHRINKS;NEW;UNCHANGED", g, ";")
			for (i = 1; i <= 5; i++) put(g[i])
			if (gone) note("Listed before but not in the last sample: " gone " (dropped, renamed or no longer among the largest).")
		}
		note("Table and index sizes, remembered once a day when this database is opened here (samples so far: " n + 0 (n ? ", the first " dur(now - t[1]) " ago" : "") "), at most the 300 largest tables. Days without a sample are spread evenly. Kept in " file ".")
	}' "$f"
}

# --- Reclaimable space -------------------------------------------------------------
# An estimate from the catalog and the column statistics: how many pages the rows
# would fill if packed, against the pages there are. No table is read. Padding
# between columns is not known, so small differences mean nothing.
SQL_PG_BLOAT_S="st as (select schemaname, tablename, attname, null_frac, avg_width from pg_stats where not inherited),
bs as (select current_setting('block_size')::numeric as b)"
SQL_PG_BLOAT_T="with $SQL_PG_BLOAT_S,
c as (select c.oid, n.nspname as sch, c.relname as tbl, c.relpages::numeric as pages, c.reltuples::numeric as tup, coalesce(substring(array_to_string(c.reloptions,' ') from 'fillfactor=([0-9]+)')::numeric,100) as ff, (select count(*) from pg_attribute a where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped) as nat from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind in ('r','m') and c.relpages>=128 and n.nspname !~ '^pg_' and n.nspname<>'information_schema'),
w as (select c.oid, count(s.attname) as nst, sum((1-s.null_frac)*s.avg_width)::numeric as dat, max(s.null_frac) as nf from c left join st s on s.schemaname=c.sch and s.tablename=c.tbl group by c.oid),
e as (select c.*, w.nst, ceil(c.tup*(4+ceil((23+case when w.nf>0 then ceil(c.nat/8.0) else 0 end)/8.0)*8+ceil(w.dat/8.0)*8)/((bs.b-24)*c.ff/100.0)) as need, bs.b from c join w on w.oid=c.oid cross join bs)
select case when nst<nat or tup<0 then 'U' else 'B' end, 't', {{sch}}, {{tbl}}, {{tbl}}, (pages*b)::bigint, (greatest(pages-need,0)*b)::bigint, tup::bigint, coalesce(s.n_dead_tup,0), coalesce(to_char(greatest(s.last_vacuum,s.last_autovacuum),'YYYY-MM-DD HH24:MI'),'never') from e left join pg_stat_user_tables s on s.relid=e.oid where nst<nat or tup<0 or (pages-need)*b>=1048576 order by 1, 7 desc limit 300;"
SQL_PG_BLOAT_I="with $SQL_PG_BLOAT_S,
i as (select i.indexrelid as oid, n.nspname as sch, t.relname as tbl, c.relname as idx, c.relpages::numeric as pages, c.reltuples::numeric as tup, coalesce(substring(array_to_string(c.reloptions,' ') from 'fillfactor=([0-9]+)')::numeric,90) as ff, i.indnatts as nat, i.indkey, t.oid as rel, i.indexprs is null as plain from pg_index i join pg_class c on c.oid=i.indexrelid join pg_class t on t.oid=i.indrelid join pg_namespace n on n.oid=c.relnamespace join pg_am am on am.oid=c.relam where am.amname='btree' and c.relkind='i' and c.relpages>=128 and n.nspname !~ '^pg_' and n.nspname<>'information_schema'),
k as (select i.oid, unnest(i.indkey::int2[]) as att from i),
w as (select i.oid, count(s.attname) as nst, sum((1-s.null_frac)*s.avg_width)::numeric as dat, max(s.null_frac) as nf from i join k on k.oid=i.oid left join pg_attribute a on a.attrelid=i.rel and a.attnum=k.att left join st s on s.schemaname=i.sch and s.tablename=i.tbl and s.attname=a.attname group by i.oid),
e as (select i.*, w.nst, 1+ceil(i.tup*(4+ceil((8+case when w.nf>0 then ceil(i.nat/8.0) else 0 end)/8.0)*8+ceil(w.dat/8.0)*8)/((bs.b-40)*i.ff/100.0))*1.01 as need, bs.b from i join w on w.oid=i.oid cross join bs)
select case when not plain or nst<nat or tup<0 then 'U' else 'B' end, 'i', {{sch}}, {{idx}}, {{tbl}}, (pages*b)::bigint, (greatest(pages-need,0)*b)::bigint, tup::bigint, 0, '' from e where not plain or nst<nat or tup<0 or (pages-need)*b>=1048576 order by 1, 7 desc limit 300;"

ad_bloat_pg() { # idx db
	zq_pg "$SQL_PG_BLOAT_T" "$SQL_PG_BLOAT_I"
	zv_ask "$1" "$2" "table statistics" "$ZQ" || return 0
	zv_awk '
	$1 == "U" { u[$2]++ }
	$1 == "B" {
		p = $6 > 0 ? 100 * $7 / $6 : 0; lim = $2 == "t" ? 20 : 40
		if (p < lim) next
		nm = ($3 == "public" ? "" : $3 ".") $4; tb = ($3 == "public" ? "" : $3 ".") $5
		c = p >= ($2 == "t" ? 35 : 55) && $7 >= 10485760 ? "y" : "d"
		if ($2 == "i") d("table", tb)
		d("size", by($6)); d("free", "about " by($7) sprintf(" (%.0f%%)", p)); d("rows", "about " num($8))
		if ($2 == "t") {
			d("dead", num($9)); d("vacuum", $10)
			d("!", "New rows fill this space, so it costs nothing if the table grows back. Dead rows need a VACUUM first (x on TABLES). Only VACUUM FULL gives the space back to the disk: it writes the table anew, needs room for the copy and locks the table for everybody meanwhile.")
		} else d("!", "x on OBJECTS rebuilds the index (REINDEX CONCURRENTLY from Postgres 12 on: no lock for the writers, room for a second copy). An index whose rows arrive in random order settles at about a third free: that is normal.")
		z($2 == "t" ? "TABLES" : "INDEXES", 0, nm, by($7), c, sprintf("%.0f%%", p), $2 ":" $3 "." $4, "", 0)
	}
	END {
		note("An estimate from the column statistics: no table is read, and 10 to 20% off is normal. Listed from 1M and 20% (indexes 40%) on. Large values stored apart (TOAST) are not judged. Index entries of equal values are packed since Postgres 13, so such an index can hold more free space than shown.")
		if (u["t"] + u["i"]) note("Not judged: " u["t"] + 0 " tables and " u["i"] + 0 " indexes, because they were never analyzed, this login may not read them, or the index is on an expression.")
		msg("no table or index with much free space")
	}' <<<"$QZ"
}

ad_bloat_my() { # idx db
	db_ql mysql "$2"
	zq_my "SELECT 'P', @@innodb_file_per_table;
SELECT 'B', TABLE_NAME, IFNULL(DATA_LENGTH,0)+IFNULL(INDEX_LENGTH,0), DATA_FREE, ENGINE, IFNULL(TABLE_ROWS,0), IFNULL(UPDATE_TIME,'') FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL AND DATA_FREE>=8388608 ORDER BY DATA_FREE DESC LIMIT 200;"
	zv_ask "$1" "" "table sizes" "$ZQ" || return 0
	zv_awk '
	$1 == "P" { fpt = $2 }
	$1 == "B" {
		p = 100 * $4 / ($3 + $4)
		if (p < 20) next
		d("size", by($3)); d("free", by($4) sprintf(" (%.0f%%)", p)); d("rows", "about " num($6)); d("engine", $5)
		d("!", "The server reuses this space for new rows of the table. OPTIMIZE TABLE (x on TABLES) gives it back to the disk: InnoDB builds the table anew, which takes room for a second copy and much I/O; writers wait at its start and end.")
		z("TABLES", 0, $2, by($4), p >= 35 && $4 >= 104857600 ? "y" : "d", sprintf("%.0f%%", p), "t:" $2, "", 0)
	}
	END {
		note("What the server itself counts as free in the file of each table (DATA_FREE), from 8M and 20% on. MySQL 8 refreshes the figure once a day: analyze the table for a new one. Free space inside pages is not counted.")
		if (fpt != 1) note("innodb_file_per_table is off: newer tables share one file, and its free space is shown for each of them.")
		msg("no table with much free space")
	}' <<<"$QZ"
}

# --- Postgres: extensions and settings ------------------------------------------------
# R|MemTotal kB|cgroup v2|cgroup v1   H|sessions|temp files|temp bytes|block hits|block reads|since
# X|extension|installed|available|schema   S|name|setting|unit|default|source|file|pending|context|what
# The memory of the server is read from its own /proc, by the server, and only when
# the login may (a plain login would get an error).
# (the right is asked for first: the server checks it even inside a CASE).
SQL_PG_RAMQ="select (has_function_privilege('pg_read_file(text,bigint,bigint,boolean)','EXECUTE') and (rolsuper or exists (select 1 from pg_roles g where g.rolname='pg_read_server_files' and pg_has_role(g.oid,'USAGE'))))::text as zr_ok from pg_roles where rolname=current_user \\gset"
SQL_PG_RAM="\\if :zr_ok
select 'R', substring(pg_read_file('/proc/meminfo',0,400,true) from 'MemTotal: +([0-9]+)'), trim(pg_read_file('/sys/fs/cgroup/memory.max',0,30,true),chr(10)), trim(pg_read_file('/sys/fs/cgroup/memory/memory.limit_in_bytes',0,30,true),chr(10));
\\endif"
SQL_PG_LOAD="select 'H', (select count(*) from pg_stat_activity where backend_type='client backend'), sum(temp_files)::bigint, sum(temp_bytes)::bigint, sum(blks_hit)::bigint, sum(blks_read)::bigint, extract(epoch from now()-coalesce(min(stats_reset),pg_postmaster_start_time()))::bigint, (select count(*) from pg_stat_replication), pg_is_in_recovery() from pg_stat_database;"
SQL_PG_EXT="select 'X', {{e.extname}}, {{e.extversion}}, {{a.default_version}}, {{n.nspname}}, {{a.comment}} from pg_extension e join pg_namespace n on n.oid=e.extnamespace left join pg_available_extensions a on a.name=e.extname order by 2;"
SQL_PG_SET="select 'S', name, {{setting}}, {{unit}}, {{boot_val}}, {{source}}, {{sourcefile}}||coalesce(':'||sourceline,''), pending_restart, context, {{short_desc}}, source not in ('default','override','client','session') and setting is distinct from boot_val and name !~ '^lc_|^default_text_search' from pg_settings where pending_restart or (source not in ('default','override','client','session') and setting is distinct from boot_val) or name in ('shared_buffers','work_mem','maintenance_work_mem','effective_cache_size','max_connections','fsync','full_page_writes','autovacuum','track_counts','synchronous_commit','password_encryption','data_checksums','autovacuum_work_mem','autovacuum_max_workers','huge_pages') order by name;"

ad_conf_pg() { # idx db
	zq_pg "$SQL_PG_RAMQ" "$SQL_PG_RAM" "$SQL_PG_LOAD" "$SQL_PG_EXT" "$SQL_PG_SET"
	zv_ask "$1" "$2" "settings" "$ZQ" || return 0
	zv_awk '
	function val(n, s, u,   a) {
		if (n ~ /conninfo|passphrase/ || s ~ /[Pp][Aa][Ss][Ss]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Kk][Ee][Yy][ ]*=|:\/\/[^\/ @]*:[^\/ @]*@/) return s == "" ? "(empty)" : "***"
		if (s == "") return "(empty)"
		if (s ~ /^-?[0-9.]+$/ && u != "") {
			if (s < 0) return s
			if (u ~ /^[0-9]*[kM]?B$/) return by(bytes(s, u))
			return s " " u
		}
		return s
	}
	function bytes(s, u,   f) { f = u + 0 ? u + 0 : 1; return s * f * (u ~ /kB/ ? 1024 : u ~ /MB/ ? 1048576 : 1) }
	function B(n) { return bytes(SV[n], SU[n]) }
	function ad(n, st, c, aux, why) { A++; d("now", val(n, SV[n], SU[n])); d("set by", SS[n]); d("default", val(n, SD[n], SU[n])); d("memory", ram ? by(ram) (lim ? " (limit of the container)" : " in the server") : "not known"); d("!", why); z("WORTH A LOOK", 0, n, st, c, aux, "A:" n, "", 0) }
	$1 == "R" {
		ram = $2 * 1024
		for (i = 3; i <= 4; i++) if ($i ~ /^[0-9]+$/ && $i + 0 > 0 && ($i + 0 < ram || !ram) && $i + 0 < 1e15) { ram = $i + 0; lim = 1 }
	}
	$1 == "H" { ses = $2; tf = $3; tb = $4; hit = $5; rd = $6; since = $7 }
	$1 == "X" { x++; XN[x] = $2; XV[x] = $3; XA[x] = $4; XS[x] = $5; XC[x] = $6 }
	$1 == "S" { s++; N[s] = $2; SV[$2] = $3; SU[$2] = $4; SD[$2] = $5; SS[$2] = $6 ($7 != "" ? " (" $7 ")" : ""); PR[s] = $8; CX[s] = $9; DS[s] = $10; CH[s] = $11 }
	END {
		if (!s) exit
		if (SV["fsync"] == "off") ad("fsync", "off", "r", "", "A crash of the machine can destroy every database of this server: nothing is forced to the disk. Only a server whose data can be thrown away may run like this.")
		if (SV["full_page_writes"] == "off") ad("full_page_writes", "off", "r", "", "A page half written in a crash cannot be repaired. Safe only on storage that writes whole pages.")
		if (SV["autovacuum"] == "off") ad("autovacuum", "off", "r", "", "Dead rows stay, statistics age, and in the end the server stops accepting writes when its transaction ids run out.")
		if (SV["track_counts"] == "off") ad("track_counts", "off", "r", "", "Autovacuum does not know which tables need it without these counts.")
		if (SV["synchronous_commit"] == "off") ad("synchronous_commit", "off", "y", "", "A commit is reported before it is on the disk: a crash can lose the last moments of confirmed transactions. Nothing gets corrupted.")
		if (SV["password_encryption"] == "md5") ad("password_encryption", "md5", "y", "", "New passwords are stored as md5, which is deprecated and easy to crack. scram-sha-256 needs clients of Postgres 10 or newer; each password has to be set again.")
		sb = B("shared_buffers"); wm = B("work_mem"); mc = SV["max_connections"] + 0; ec = B("effective_cache_size"); mm = B("maintenance_work_mem")
		if (ram >= 1073741824) {
			if (sb < ram / 10) ad("shared_buffers", "low", "y", by(sb), sprintf("%s is %.0f%% of the memory. The usual start is a quarter (%s), if Postgres is the main program on this machine. Blocks found in it: %s of %s reads. It needs a restart.", by(sb), 100 * sb / ram, by(ram / 4), hit + rd ? sprintf("%.1f%%", 100 * hit / (hit + rd)) : "?", num(hit + rd)))
			else if (sb > ram * 0.45) ad("shared_buffers", "high", "y", by(sb), sprintf("%s is %.0f%% of the memory. Above 40%% the system cache holds the same blocks again and there is less left for the sessions.", by(sb), 100 * sb / ram))
			if (ec < ram / 3) ad("effective_cache_size", "low", "d", by(ec), sprintf("It takes no memory: it tells the planner how much can be expected in all caches. %s of %s makes index scans look dearer than they are; half to three quarters of the memory is usual.", by(ec), by(ram)))
			if (wm * mc + sb > ram) ad("work_mem", "high", wm * ses + sb > ram ? "r" : "y", by(wm), sprintf("The limit holds for each sort or hash of each session. %d connections × %s + %s shared = %s, more than the memory of %s. Now %d sessions are open. Fewer connections (a pooler) or a smaller work_mem, with a larger one only for the role that needs it.", mc, by(wm), by(sb), by(wm * mc + sb), by(ram), ses))
			if (mm < 268435456 && ram >= 8589934592) ad("maintenance_work_mem", "low", "d", by(mm), sprintf("VACUUM and CREATE INDEX work with %s; 256M to 1G makes them faster on a machine with %s. Each of the %s autovacuum workers may take as much.", by(mm), by(ram), SV["autovacuum_max_workers"]))
		}
		if (tb > 1073741824 && since > 0) ad("work_mem", "spills", "d", by(wm), sprintf("Sorts and hashes wrote %s in %s temporary files in %s: they did not fit into work_mem. Look for the query first (slowest queries, \"temporary blocks\"); raise work_mem only for the role that runs it.", by(tb), num(tf), dur(since)))
		if (mc > 400) ad("max_connections", mc "", "d", ses " open", sprintf("Every connection is a process, and %d of them cost memory and time even when idle. Now %d are open. A pooler (PgBouncer) serves many clients with few connections.", mc, ses))
		if (SV["data_checksums"] == "off") ad("data_checksums", "off", "d", "", "A block the disk damaged is not noticed when it is read. pg_checksums turns them on while the server is stopped (Postgres 12+).")
		for (i = 1; i <= s; i++) if (PR[i] == "t") {
			n = N[i]; d("now", val(n, SV[n], SU[n])); d("set by", SS[n]); d("#what it is", DS[i])
			d("!", "The file holds another value than the running server: it counts from the next restart on.")
			z("WAITS FOR A RESTART", 0, n, "restart", "y", "", "R:" n, "", 0)
		}
		for (k = 1; k <= 2; k++) for (i = 1; i <= x; i++) {
			up = XA[i] != "" && XA[i] != XV[i]
			if (up != (k == 1)) continue
			d("version", XV[i]); d("on disk", XA[i] == "" ? "not on the server any more" : XA[i]); d("schema", XS[i]); d("#what it is", XC[i])
			if (up) d("!", "The server has the files of another version than this database uses. ALTER EXTENSION " XN[i] " UPDATE; brings it up; read its release notes first. Each database has its own version.")
			z(k == 1 ? "EXTENSION UPDATES" : "EXTENSIONS", 0, XN[i], up ? XV[i] " → " XA[i] : XV[i], up ? "y" : XA[i] == "" ? "y" : "g", XS[i], "X:" XN[i], "", 0)
		}
		for (i = 1; i <= s; i++) if (CH[i] == "t") {
			n = N[i]; d("value", val(n, SV[n], SU[n])); d("default", val(n, SD[n], SU[n])); d("set by", SS[n])
			d("changes", CX[i] == "postmaster" ? "with a restart" : CX[i] == "sighup" ? "with a reload" : CX[i] == "internal" ? "never" : "at once, also for one role or database")
			d("#what it is", DS[i])
			z("CHANGED FROM THE DEFAULT", 0, n, val(n, SV[n], SU[n]), "g", val(n, SD[n], SU[n]), "S:" n, "", 0)
		}
		note("Advice only: nothing is changed here. " (ram ? "The server sees " by(ram) " of memory" (lim ? ", the limit of its container" : "") "; other programs on it need some too." : "The memory of the server is not known: the login needs pg_read_server_files, and the server Linux. So the sizes are not judged.") " Extensions are those of this database.")
		msg("nothing changed from the defaults")
	}' <<<"$QZ"
}

# --- Redis: memory, persistence, keys, settings ------------------------------------------
# What E may change. Left out on purpose: dir, dbfilename, logfile and the like
# (they let a login write files), passwords (t / P on USERS), ports and modules.
RD_CAN="|maxmemory|maxmemory-policy|maxmemory-samples|save|appendonly|appendfsync|timeout|tcp-keepalive|maxclients|slowlog-log-slower-than|slowlog-max-len|latency-monitor-threshold|notify-keyspace-events|lazyfree-lazy-eviction|lazyfree-lazy-expire|activedefrag|"

ad_redis() { # idx db
	local out k cmds="" n=0 db=${2#db}
	out=$(printf 'INFO everything\nECHO __CONF__\nCONFIG GET *\nECHO __CLU__\nCLUSTER INFO\nECHO __END__\n' | db_q "$1" 0 2>&1)
	if [[ $out != *redis_version* || $out != *__END__* ]]; then
		zv_err "server information" "${out%%$'\n'*}"
		return 0
	fi
	[[ $db =~ ^[0-9]+$ ]] || db=0
	ut_now
	{
		printf '%s\n' "$out"
		# SCAN, a part of the keys: never KEYS, which stops the server for everybody.
		if [[ $out != *redis_mode:sentinel* ]]; then
			printf '__KEYS__\n'
			while IFS= read -r k; do
				k=${k%$'\r'}
				[[ -n $k ]] || continue
				db_qr "$k"
				cmds+="ECHO $QR"$'\n'"TYPE $QR"$'\n'"MEMORY USAGE $QR"$'\n'"TTL $QR"$'\n'
				n=$((n + 1))
				((n >= DB_SAMPLE)) && break
			done < <(db_q "$1" "$db" --scan </dev/null 2>/dev/null)
			[[ -n $cmds ]] && printf '%s' "$cmds" | db_q "$1" "$db" 2>/dev/null
		fi
	} | LC_ALL=C awk -v now="$UT_AT" -v kdb="db$db" -v max="$DB_SAMPLE" -v can="$RD_CAN" "$ZV_AWK"'
	{ sub(/\r$/, "") }
	$0 == "__CONF__" { part = 1; next }
	$0 == "__CLU__" { part = 2; next }
	$0 == "__END__" { part = 3; next }
	$0 == "__KEYS__" { part = 4; kl = 0; next }
	part < 1 || part == 2 {
		i = index($0, ":")
		if (i > 1 && $0 !~ /^#/) { V[substr($0, 1, i - 1)] = substr($0, i + 1) }
		next
	}
	part == 1 { if (cn == "") { if ($0 ~ /^[a-z0-9-]+$/) cn = $0; else if ($0 ~ /NOPERM|ERR/) cbad = $0 } else { CF[cn] = $0; cn = "" } next }
	part == 4 {
		kl++
		if (kl % 4 == 1) k = $0
		else if (kl % 4 == 2) ty = $0
		else if (kl % 4 == 3) mem = $0 + 0
		else {
			if (mem <= 0) next # gone meanwhile
			ns++; sm += mem; TN[ty]++; TM[ty] += mem; if ($0 == -1) nottl++
			p = k
			if (match(p, /[:.\/|]/) && RSTART > 1) p = substr(p, 1, RSTART) "*"; else p = "(no prefix)"
			PN[p]++; PM[p] += mem
			# the 15 largest
			for (i = nb; i >= 1 && BM[i] < mem; i--) if (i < 15) { BM[i + 1] = BM[i]; BK[i + 1] = BK[i]; BT[i + 1] = BT[i]; BL[i + 1] = BL[i] }
			if (i < 15) { BM[i + 1] = mem; BK[i + 1] = k; BT[i + 1] = ty; BL[i + 1] = $0; if (nb < 15) nb++ }
		}
	}
	function cfg(n) { return n in CF ? (CF[n] == "" ? "(empty)" : CF[n]) : "?" }
	function yn(s) { return s + 0 ? "yes" : "no" }
	END {
		mm = V["maxmemory"] + 0; u = V["used_memory"] + 0; pol = V["maxmemory_policy"]
		if (V["redis_mode"] == "sentinel") {
			for (i = 0; ("master" i) in V; i++) {
				split(V["master" i], a, ","); nm = a[1]; sub(/^name=/, "", nm); st = a[2]; sub(/^status=/, "", st)
				for (j = 3; j in a; j++) { split(a[j], b, "="); d(b[1], b[2]) }
				z("SENTINEL", 0, nm, st, st == "ok" ? "g" : "r", "", "N:" nm, "", 0)
			}
			note("This is a Sentinel: it watches other servers and holds no keys.")
			exit
		}
		d("used", by(u)); d("limit", mm ? by(mm) : "none"); d("peak", by(V["used_memory_peak"])); d("rss", by(V["used_memory_rss"])); d("machine", V["total_system_memory"] ? by(V["total_system_memory"]) : ""); d("policy", pol); d("evicted", num(V["evicted_keys"]) " keys since the start")
		c = mm ? lv(100 * u / mm, 80, 95) : "g"
		if (!mm) d("!", "Without maxmemory it grows until the system stops it. A limit below what the machine has, and a policy that fits, avoid that.")
		else if (c != "g" && pol == "noeviction") d("!", "At the limit every write fails with an error: the policy is noeviction.")
		else if (c == "r") { c = "y"; d("!", "It is full and removes keys by its policy (" pol "). For a cache that is normal; data that must stay does not belong here.") }
		if (pol ~ /^volatile/ && ns && nottl == ns) d("!", "The policy removes only keys with a time to live, and no key of the sample has one: at the limit writes fail.")
		z("STATE", 0, "memory", mm ? sprintf("%.0f%%", 100 * u / mm) : by(u), c, mm ? by(u) : "no limit", "memory", "", 0)
		fr = V["mem_fragmentation_ratio"] + 0
		d("ratio", fr); d("lost", by(V["mem_fragmentation_bytes"])); d("alloc", V["mem_allocator"])
		big = u > 104857600
		if (big && fr > 1.5) d("!", "The system gave it far more memory than the data needs. activedefrag, or a restart when it suits, gives it back.")
		if (big && fr < 0.9) d("!", "Part of it is in the swap space: that makes every answer slow. Give the machine more memory or the server a smaller limit.")
		z("STATE", 0, "fragmentation", fr "", big && (fr > 1.5 || fr < 0.9) ? "y" : "g", "", "frag", "", 0)
		h = V["keyspace_hits"] + 0; mi = V["keyspace_misses"] + 0
		d("found", num(h)); d("missed", num(mi)); d("expired", num(V["expired_keys"]))
		if (h + mi >= 1000 && h / (h + mi) < 0.8) d("!", "More than one read in five finds nothing. For a cache that can mean: too little memory, times to live that are too short, or keys nobody writes.")
		z("STATE", 0, "hit rate", h + mi ? sprintf("%.1f%%", 100 * h / (h + mi)) : "no reads", h + mi < 1000 ? "d" : h / (h + mi) < 0.8 ? "y" : "g", num(h + mi) " reads", "hits", "", 0)

		rdb = ("save" in CF) ? CF["save"] != "" : 1; aof = V["aof_enabled"] + 0
		if (V["loading"] + 0) { d("!", "It reads its data from the disk and answers no reads yet."); z("PERSISTENCE", 0, "loading", "loading", "y", "", "load", "", 0) }
		d("rule", cfg("save")); d("saved", V["rdb_last_save_time"] + 0 ? dur(now - V["rdb_last_save_time"]) " ago" : "never"); d("result", V["rdb_last_bgsave_status"]); d("took", V["rdb_last_bgsave_time_sec"] >= 0 ? V["rdb_last_bgsave_time_sec"] "s" : ""); d("unsaved", num(V["rdb_changes_since_last_save"]) " changes"); d("saving", yn(V["rdb_bgsave_in_progress"]))
		bad = V["rdb_last_bgsave_status"] != "ok"
		if (bad) d("!", "The last snapshot failed: disk full, no right to write, or not enough memory for the fork. With stop-writes-on-bgsave-error every write is refused until one works.")
		else if (!rdb && !aof) d("!", "Neither snapshots nor the append-only file are on: after a restart every key is gone. Right for a cache, wrong for data.")
		z("PERSISTENCE", 0, "snapshot (RDB)", bad ? "failed" : V["rdb_bgsave_in_progress"] + 0 ? "saving" : rdb ? "on" : "off", bad ? "r" : rdb ? "g" : aof ? "d" : "y", "", "rdb", "", 0)
		bad = aof && (V["aof_last_write_status"] != "ok" || V["aof_last_bgrewrite_status"] != "ok")
		d("flushed", aof ? cfg("appendfsync") : ""); d("size", aof ? by(V["aof_current_size"]) : ""); d("base", aof ? by(V["aof_base_size"]) : ""); d("write", aof ? V["aof_last_write_status"] : ""); d("rewrite", aof ? V["aof_last_bgrewrite_status"] : ""); d("busy", aof ? yn(V["aof_rewrite_in_progress"]) : "")
		if (bad) d("!", "Its last write or rewrite failed: look at the free space and the log of the server.")
		z("PERSISTENCE", 0, "append-only file (AOF)", bad ? "failed" : V["aof_rewrite_in_progress"] + 0 ? "rewriting" : aof ? "on" : "off", bad ? "r" : aof ? "g" : "d", "", "aof", "", 0)
		if (V["cluster_enabled"] + 0) {
			ok = V["cluster_state"] == "ok"
			d("slots", V["cluster_slots_assigned"] " of 16384, " V["cluster_slots_fail"] + 0 " failing"); d("nodes", V["cluster_known_nodes"] " (" V["cluster_size"] " with slots)")
			if (!ok) d("!", "Part of the slots has no working server: commands on those keys fail.")
			z("CLUSTER", 0, "cluster", V["cluster_state"], ok ? "g" : "r", "", "clu", "", 0)
			note("A cluster: keys and memory are those of this node alone.")
		}
		tot = 0
		if (match(V[kdb], /keys=[0-9]+/)) tot = substr(V[kdb], RSTART + 5, RLENGTH - 5) + 0
		part_ = tot > ns
		for (i = 1; i <= nb; i++) {
			d("type", BT[i]); d("memory", by(BM[i])); d("lives", BL[i] < 0 ? "for good" : dur(BL[i]) " more"); d("share", sprintf("%.1f%%", 100 * BM[i] / sm))
			if (BM[i] >= 10485760) d("!", "Commands on a key of this size hold up every other client; deleting it does too, UNLINK does not.")
			z("LARGEST KEYS" (part_ ? " OF THE SAMPLE" : ""), 0, BK[i], by(BM[i]), BM[i] >= 10485760 ? "y" : "g", BT[i], "K:" BK[i], "", 0)
		}
		for (p in PM) { np++; X[np] = p }
		for (i = 2; i <= np; i++) { p = X[i]; for (j = i - 1; j >= 1 && PM[X[j]] < PM[p]; j--) X[j + 1] = X[j]; X[j + 1] = p }
		for (i = 1; i <= np && i <= 15; i++) {
			p = X[i]; d("keys", PN[p]); d("memory", by(PM[p])); d("a key", by(PM[p] / PN[p])); d("share", sprintf("%.1f%%", 100 * PM[p] / sm))
			if (part_) d("in all", "about " by(PM[p] * tot / ns) ", if the rest looks the same")
			z("BY PREFIX" (part_ ? " (SAMPLE)" : ""), 0, p, by(PM[p]), "g", num(PN[p]) " keys", "P:" p, "", 0)
		}
		m = split("maxmemory maxmemory-policy maxmemory-samples save appendonly appendfsync timeout tcp-keepalive maxclients slowlog-log-slower-than slowlog-max-len latency-monitor-threshold notify-keyspace-events lazyfree-lazy-eviction lazyfree-lazy-expire activedefrag bind protected-mode requirepass masterauth", o, " ")
		for (i = 1; i <= m; i++) {
			n = o[i]
			if (!(n in CF)) continue
			v = cfg(n); c = "g"
			if (n ~ /pass|auth/) { v = CF[n] == "" ? "not set" : "***"; if (n == "requirepass" && v == "not set") { c = "d"; d("!", "The default user has no password by this setting. Who can connect is then up to bind, the firewall and the ACLs (USERS).") } }
			if (n == "maxmemory") v = CF[n] + 0 ? by(CF[n]) : "no limit"
			d("value", v)
			d("change", index(can, "|" n "|") ? "E" : "in the config file of the server")
			z("SETTINGS", 0, n, v, c, "", "C:" n, "", 0)
		}
		if (cbad != "") note("The settings are not readable for this login: " cbad)
		note((ns + 0) " of " tot " keys of " kdb " looked at (SCAN, at most " max ", DB_SAMPLE)" (part_ ? ": shares are right for an even mix, a single large key can be missing." : ".") " Memory as the server counts it; large collections are estimated from a few elements.")
	}'
}

ad_rset() { # E on a redis setting : CONFIG SET, then CONFIG REWRITE as its own question
	local n old v file why="" line want
	sel_gi || return 0
	n=${Z_ID[$GI]}
	[[ $n == C:* ]] || {
		toast "E changes a row under SETTINGS" "$YE"
		return 0
	}
	n=${n#C:}
	[[ $RD_CAN == *"|$n|"* ]] || {
		toast "$n is not changed from here — it belongs into the config file of the server" "$YE"
		return 0
	}
	sr_rw || return 0
	term_open "Setting — $n on $CURN"
	RETURN_SCAN=none
	old=$(printf 'CONFIG GET %s\nECHO __END__\n' "$n" | db_q "$CI" 0 2>&1)
	if [[ $old != *__END__* || $old != "$n"* ]]; then
		printf '  %s\n' "${old%%$'\n'*}"
		term_close "the setting could not be read" "$RE"
		return 0
	fi
	old=${old//$'\r'/}
	old=${old#*$'\n'}
	old=${old%$'\n'__END__*}
	[[ $old == __END__* ]] && old=""
	printf '  now: %s\n\n' "${old:-(empty)}"
	cs_edit "$n — \"\" is an empty value, nothing keeps it" "$old" || AE_VAL=""
	v=$AE_VAL
	if [[ -z $v || $v == "$old" ]]; then
		term_close "nothing changed"
		return 0
	fi
	[[ $v == '""' ]] && v=""
	[[ $v =~ ^[A-Za-z0-9\ ._-]*$ ]] || {
		term_close "letters, digits, blanks and . _ - only" "$YE"
		return 0
	}
	case $n in
	maxmemory | maxmemory-policy) why="A limit below what is used makes the server remove keys at once, or refuse
  writes (noeviction). Removed keys do not come back." ;;
	save) [[ -z $v ]] && why="Snapshots are then off: without an append-only file a restart loses every key." ;;
	appendonly)
		if [[ $v == yes ]]; then why="The server writes the whole data set to the disk once, now."; else why="Changes since the last snapshot are then lost in a restart."; fi
		;;
	maxclients) why="New clients above the limit are refused." ;;
	timeout) why="Idle clients are disconnected after that many seconds; 0 never does." ;;
	esac
	[[ -n $why ]] && printf '  %s%s%s\n\n' "$YE" "$why" "$R"
	if ! confirm_yes "  Change $n from \"$old\" to \"$v\" on $CURN? [y/N] "; then
		term_close "nothing changed"
		return 0
	fi
	db_qr "$v"
	RETURN_SCAN=sess
	db_show "$CI" "" "CONFIG SET $n $QR"
	if ! run_shown db_pipe_redis "$CI" "CONFIG SET $n $QR"; then
		term_close "the server did not take it" "$RE"
		return 0
	fi
	((GATE_HIT)) && {
		term_close
		return 0
	}
	# The file is another thing: it gets every running setting, not only this one.
	file=$(printf 'INFO server\n' | db_q "$CI" 0 2>/dev/null)
	want=""
	while IFS= read -r line; do [[ $line == config_file:* ]] && want=${line#config_file:}; done <<<"${file//$'\r'/}"
	if [[ -z $want ]]; then
		printf '  The server was started without a config file, so this lasts until its next restart.\n  Put it where the server is started (the command of the container or the unit).\n'
		term_close "$n changed until the next restart" "$GR"
		return 0
	fi
	printf '  It counts until the next restart. CONFIG REWRITE writes every running setting into\n  %s, also those others changed since the start.\n\n' "$want"
	if confirm_yes "  Write the config file too? [y/N] "; then
		db_show "$CI" "" "CONFIG REWRITE"
		if run_shown db_pipe_redis "$CI" "CONFIG REWRITE"; then term_close "$n changed, also in the file" "$GR"; else term_close "$n changed, but the file was not written" "$YE"; fi
	else term_close "$n changed until the next restart" "$GR"; fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'advice.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
