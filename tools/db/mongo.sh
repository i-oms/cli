#!/usr/bin/env bash
# ============================================================================
#  tools/db/mongo.sh — MongoDB for the db tool (AGENTS.md §5q "MongoDB").
#  Sourced by run.sh, never run. Prefix mg_, constants MG_.
#
#  Everything goes through mongosh, and mongodump / mongorestore for dumps.
#  A script travels on stdin into a 0600 file. The login (address, name, password)
#  is an argument of connect() in a second one that is loaded before it, never one of
#  a program: a syntax error prints the lines of its own file around it. Names and values stand in a script as JSON strings (sr_jstr).
# ============================================================================

# Inside a container: $1 f = a script from stdin, i = the shell, t = a program
# (its name and options follow). The login is the container's own. HOME is the
# temp folder, or mongosh leaves a log file of every run in the container.
DB_SH_MG='m=$1 d=$2; shift 2; umask 077
u=${MONGO_INITDB_ROOT_USERNAME:-} p=${MONGO_INITDB_ROOT_PASSWORD:-}
f=${MONGO_INITDB_ROOT_USERNAME_FILE:-}; [ -z "$u" ] && [ -n "$f" ] && u=$(cat "$f")
f=${MONGO_INITDB_ROOT_PASSWORD_FILE:-}; [ -z "$p" ] && [ -n "$f" ] && p=$(cat "$f")
o=$(tr "\0" " " </proc/1/cmdline 2>/dev/null | sed -n "s/.* --port[= ]\([0-9][0-9]*\) .*/\1/p"); o=${o:-27017}
e() { printf %s "$1" | sed "s/[\\\\\"]/\\\\&/g"; }
t=$(mktemp -d /tmp/.dbtool.XXXXXX) || exit 1
trap "rm -rf $t" EXIT; trap "exit 129" HUP; trap : INT; trap "exit 143" TERM
if [ "$m" = t ]; then
	c=$1; shift; printf "password: \"%s\"\n" "$(e "$p")" >"$t/c"
	"$c" --config="$t/c" --host=127.0.0.1 --port="$o" ${u:+"--username=$u" --authenticationDatabase=admin} "$@"; r=$?; exit $r
fi
command -v mongosh >/dev/null 2>&1 || { echo "mongosh: command not found in this container" >&2; exit 127; }
l=""; [ -n "$u" ] && l=", \"$(e "$u")\", \"$(e "$p")\""
printf "db = connect(\"mongodb://127.0.0.1:%s/admin?directConnection=true&appName=cli-toolbox&serverSelectionTimeoutMS=5000\"%s).getSiblingDB(\"%s\");\n" "$o" "$l" "$(e "${d:-test}")" >"$t/l.js"
if [ "$m" = i ]; then mongosh --nodb --shell "$t/l.js"; else
	cat >"$t/s.js"; HOME=$t mongosh --nodb --quiet --norc --file "$t/l.js" --file "$t/s.js"; fi
r=$?; exit $r'

mg_login() { # idx db -> MGL, the script that logs in on this host
	local o=${C_OPT[$1]} u="mongodb://${C_HOST[$1]:-127.0.0.1}:${C_PORT[$1]:-27017}/" a=admin q
	db_opt "$o" authdb && a=$OV
	u+="$a?directConnection=true&appName=cli-toolbox&serverSelectionTimeoutMS=5000"
	db_opt "$o" ssl && u+="&tls=true"
	db_opt "$o" cacert && sr_urlenc "$OV" && u+="&tls=true&tlsCAFile=$UE"
	u=${u/&tls=true&tls=true/&tls=true}
	sr_jstr "$u"
	q=$JS
	if [[ -n ${C_USER[$1]} ]]; then
		sr_jstr "${C_USER[$1]}"
		q+=", $JS"
		sr_jstr "$PWV"
		q+=", $JS"
	fi
	sr_jstr "${2:-test}"
	MGL="db = connect($q).getSiblingDB($JS);"
}

mg_tmp() { # in a subshell: DB_TF, a private folder that goes however the subshell ends
	DB_TF="" # not a local: bash 3.2 drops locals before it runs the EXIT trap
	trap '[[ -n $DB_TF ]] && rm -rf "$DB_TF"' EXIT
	trap 'exit 129' HUP
	trap : INT
	trap 'exit 143' TERM
	umask 077
	DB_TF=$(mktemp -d "${TMPDIR:-/tmp}/dbtool.XXXXXX") || exit 1
}

mg_client() { # idx db mode : q / s = the script on stdin, i = the shell
	local o=${C_OPT[$1]} OV MGL r
	if db_opt "$o" container; then
		if [[ $3 == i ]]; then dk_tty exec -it "$OV" sh -c "$DB_SH_MG" sh i "$2"; else dk exec -i "$OV" sh -c "$DB_SH_MG" sh f "$2"; fi
		return
	fi
	command -v mongosh >/dev/null 2>&1 || {
		echo "mongosh: command not found" >&2
		return 127
	}
	db_pw "${C_NAME[$1]}"
	(
		mg_tmp
		mg_login "$1" "$2"
		printf '%s\n' "$MGL" >"$DB_TF/l.js"
		if [[ $3 == i ]]; then
			mongosh --nodb --shell "$DB_TF/l.js"
		else
			cat >"$DB_TF/s.js"
			[[ $OS_NAME == Windows ]] || export HOME=$DB_TF
			mongosh --nodb --quiet --norc --file "$DB_TF/l.js" --file "$DB_TF/s.js"
		fi
		r=$?
		exit $r
	)
}

mg_tool() { # idx program args... : mongodump / mongorestore; the archive passes through
	local i=$1 c=$2 o=${C_OPT[$1]} OV r a=admin
	shift 2
	if db_opt "$o" container; then
		dk exec -i "$OV" sh -c "$DB_SH_MG" sh t "" "$c" "$@"
		return
	fi
	command -v "$c" >/dev/null 2>&1 || {
		echo "$c: command not found — install the MongoDB Database Tools" >&2
		return 127
	}
	db_pw "${C_NAME[$i]}"
	local -a l=("--host=${C_HOST[$i]:-127.0.0.1}" "--port=${C_PORT[$i]:-27017}")
	db_opt "$o" authdb && a=$OV
	[[ -n ${C_USER[$i]} ]] && l+=("--username=${C_USER[$i]}" "--authenticationDatabase=$a")
	if db_opt "$o" ssl || db_opt "$o" cacert; then l+=(--ssl); fi
	db_opt "$o" cacert && l+=("--sslCAFile=$OV")
	(
		mg_tmp
		sr_jstr "$PWV"
		printf 'password: %s\n' "$JS" >"$DB_TF/c"
		"$c" "--config=$DB_TF/c" "${l[@]}" "$@"
		r=$?
		exit $r
	)
}

# A document as JSON. EJSON alone rounds a 64-bit number past 2^53, silently.
MG_EJ='const __big = v => Array.isArray(v) ? v.map(__big) : v && v._bsontype === "Long" ? (Number.isSafeInteger(Number(v)) ? v : {$numberLong: String(v)}) : v && !v._bsontype && Object.prototype.toString.call(v) === "[object Object]" ? Object.fromEntries(Object.entries(v).map(e => [e[0], __big(e[1])])) : v;
const __json = (v, n) => EJSON.stringify(__big(v), null, n);
'

# What every script starts with. L prints a row: fields cleaned, joined by "|".
# An API call is never made inside map / forEach: mongosh cannot wait there. Nor is one
# returned straight out of a try: its error would pass the catch by.
MG_JS=$MG_EJ'const C = s => String(s === undefined || s === null ? "" : s).replace(/[\x00-\x1f\x7f]+/g, " ").replace(/\|/g, "!");
const L = (...a) => print(a.map(C).join("|"));
const N = x => x === undefined || x === null ? "" : Math.round(Number(x));
const A = db.getSiblingDB("admin");
const SYS = ["admin", "config", "local"];
// A name that C changes would lead to another one: such a thing is counted, not listed.
let odd = 0;
const FINE = n => C(n) === String(n) || (odd++, false);
const ERR = e => C(e && e.message ? e.message : e).slice(0, 300);
const OPS = o => { try { const r = A.aggregate([{$currentOp: Object.assign({allUsers: true}, o)}]).toArray(); return r } catch (e) { if (e.code !== 13) throw e; return A.aggregate([{$currentOp: Object.assign({allUsers: false}, o)}]).toArray() } };
'

mg_q() { # idx db script -> QZ (rows), QZE (errors) ; 1 when it did not end
	# As db_qz: the last line proves that all of it ran; one more try when it is missing.
	local n rc=1 f
	f=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || f=/dev/null
	for n in 1 2; do
		QZ=$(printf '%s%s\nprint("Z");\n' "$MG_JS" "$3" | ut_tmo "$DB_TMO" mg_client "$1" "$2" q 2>"$f")
		rc=$?
		QZE=$(<"$f")
		QZ=${QZ//$'\r'/}
		QZE=${QZE//$'\r'/}
		if [[ $'\n'$QZ$'\n' == *$'\n'Z$'\n'* ]]; then
			rc=0
			break
		fi
		((rc == 0)) && rc=1
		[[ -n $QZE ]] || QZE="incomplete answer from the server"
		db_errclass "$QZE"
		[[ $EC == error && $QZE != *Error:* ]] || break
	done
	[[ $f == /dev/null ]] || rm -f "$f"
	return $rc
}

mg_do() { # idx db script : a change, for run_shown / quick; DB_SHOW is what the screen shows of it
	if mg_q "$1" "$2" "$3"; then
		QZ=${QZ%Z}
		[[ -n ${QZ//[[:space:]]/} ]] && printf '%s\n' "${QZ%$'\n'}"
		return 0
	fi
	printf '%s\n' "$QZE"
	return 1
}

mg_out() { # idx db script : a view, its output as it comes
	printf '%s%s\n' "$MG_JS" "$3" | ut_tmo "$DB_TMO" mg_client "$1" "$2" s 2>&1
}

# --- Scan ------------------------------------------------------------------------
MG_PROBE='const h = A.runCommand({hello: 1}), b = A.runCommand({buildInfo: 1});
const l = A.runCommand({listDatabases: 1});
let s = {}, w = "", size = 0, first = "", most = -1;
try { s = A.runCommand({serverStatus: 1, repl: 0, metrics: 0, wiredTiger: 0, locks: 0, tcmalloc: 0}) } catch (e) {}
try { const u = A.runCommand({connectionStatus: 1}).authInfo.authenticatedUsers[0]; if (u) w = u.user + "@" + u.db } catch (e) {}
for (const d of l.databases) { const z = Number(d.sizeOnDisk || 0); size += z; if (!SYS.includes(d.name) && z > most) { most = z; first = d.name } }
const c = s.connections || {};
const role = h.msg === "isdbgrid" ? "mongos" : h.setName ? (h.isWritablePrimary ? "primary" : h.secondary ? "secondary" : h.arbiterOnly ? "arbiter" : "member") + " · " + h.setName : "standalone";
L("P", "", "ok", b.version, N(s.uptime), N(c.current), c.available === undefined ? "" : N(c.current) + N(c.available), size, role, "", first || "test", w);'

mg_probe() { # idx -> its P line
	local i=$1 l
	if mg_q "$i" "" "$MG_PROBE"; then
		while IFS= read -r l; do
			[[ $l == "P||"* ]] && printf 'P|%s|%s\n' "${C_NAME[$i]}" "${l#P||}"
		done <<<"$QZ"
		return 0
	fi
	db_errclass "$QZE"
	while IFS= read -r l; do [[ -n ${l//[[:space:]]/} ]] && break; done <<<"$QZE"
	l=${l//|/!}
	[[ -n $l ]] || l="no answer"
	printf 'P|%s|%s||||||||%s\n' "${C_NAME[$i]}" "$EC" "${l:0:300}"
}

# An entry of $currentOp is a running operation, a connection that waits for its
# next one, or a session that holds a transaction open and runs nothing. The id is
# the operation ("77"), the connection ("c12") or the session ("t" + its start);
# the last field (the connection, or the whole session id) is asked again by K.
MG_SESS='const own = e => (e.appName || "") === "cli-toolbox";
for (const e of OPS({idleConnections: true})) {
	const t = e.transaction, sid = e.lsid && e.lsid.id ? String(e.lsid.id) : "", idle = e.type === "idleSession";
	if (own(e) || (idle ? !t : !(e.client || e.client_s))) continue;
	// A driver keeps one "hello" open to hear of changes: that is no work.
	const run = e.active && !(e.command && e.command.maxAwaitTimeMS !== undefined && (e.command.hello || e.command.isMaster || e.command.ismaster));
	const q = (run || !e.active) && e.command && Object.keys(e.command).length ? (e.op || "") + " " + (e.ns || "") + " " + EJSON.stringify(e.command).slice(0, 2000) : "";
	const u = e.effectiveUsers && e.effectiveUsers[0];
	L("X", idle ? "t" + sid.slice(0, 8) : e.opid !== undefined && run ? e.opid : "c" + e.connectionId, u ? u.user : "", (e.ns || "").split(".")[0], e.client || e.client_s,
		idle ? "idle in transaction" : run ? "active" : "idle", idle ? N(t.timeInactiveMicros / 1e6) : run ? N(e.secs_running || 0) : 0, e.waitingForLock ? "Lock" : e.waitingForFlowControl ? "flow control" : "",
		e.appName, q, t && t.timeOpenMicros !== undefined ? N(t.timeOpenMicros / 1e6) : "", idle ? sid : e.connectionId);
}'

# $collStats and $indexStats need one call a collection: after TIME s the rest is
# listed without figures (-1), and a note says so.
MG_DET='const t0 = Date.now();
try { for (const d of A.runCommand({listDatabases: 1}).databases) { if (!FINE(d.name)) continue; let n = ""; try { n = db.getSiblingDB(d.name).getCollectionNames().filter(x => !x.startsWith("system.")).length } catch (e) {}
	L("D", d.name, N(d.sizeOnDisk || 0), "", d.empty ? "empty" : "", n, SYS.includes(d.name) ? "s" : "") } } catch (e) { L("E", ERR(e)) }
try { const r = [], o = []; let late = 0;
	for (const c of db.getCollectionInfos({}, {nameOnly: true, authorizedCollections: true})) {
		if (c.name.startsWith("system.") || !FINE(c.name)) continue;
		if (r.length >= CAP) break;
		const v = c.type === "view", row = [db.getName(), c.name, v ? 0 : -1, v ? 0 : -1, v ? 0 : -1, c.type === "timeseries" ? "time series" : "", v ? "v" : "r", 0];
		r.push(row);
		if (v) continue;
		if (Date.now() - t0 > TIME * 1000) { late++; continue }
		const k = db.getCollection(c.name);
		let sz = {};
		try { let n = 0, d = 0, x = 0, f = 0, raw = 0;
			for (const p of k.aggregate([{$collStats: {storageStats: {}}}]).toArray()) { const s = p.storageStats; n += Number(s.count || 0); d += Number(s.storageSize || 0); x += Number(s.totalIndexSize || 0); f += Number(s.freeStorageSize || 0); raw += Number(s.size || 0);
				for (const i in s.indexSizes || {}) sz[i] = (sz[i] || 0) + Number(s.indexSizes[i]);
				if (s.capped) row[5] = "capped" }
			row[2] = n; row[3] = d; row[4] = x; row[7] = f; if (n && raw) row[5] += (row[5] ? " · " : "") + Math.round(raw / n) + " bytes a document";
		} catch (e) {}
		if (c.type === "timeseries") continue;
		const use = {};
		try { for (const i of k.aggregate([{$indexStats: {}}]).toArray()) use[i.name] = (use[i.name] || 0) + Number(i.accesses.ops) } catch (e) {}
		try { for (const i of k.getIndexes()) if (FINE(i.name)) o.push(["i", db.getName(), i.name, c.name, sz[i.name] || 0, (i.expireAfterSeconds !== undefined ? "ttl " : "") + (i.hidden ? "hidden " : "") + (i.partialFilterExpression ? "partial " : "") + (i.sparse ? "sparse " : "") + "(" + Object.entries(i.key).map(e => e[1] === 1 ? e[0] : e[0] + " " + e[1]).join(", ") + ")", i.name in use ? use[i.name] : "", i.name === "_id_" ? "pu" : i.unique ? "u" : "", ""]) } catch (e) {}
	}
	r.sort((a, b) => b[3] + b[4] - a[3] - a[4]); o.sort((a, b) => b[4] - a[4]);
	for (const x of r) L("T", ...x);
	for (const x of o.slice(0, CAP * 2)) L("O", ...x);
	if (late) L("E", late + " collections are listed without figures: reading them took longer than " + TIME + " s (DB_TMO)");
} catch (e) { L("E", ERR(e)) }
'
MG_USERS='try { for (const u of A.runCommand({usersInfo: {forAllDBs: true}}).users) { if (!FINE(u.user)) continue; const r = u.roles.map(x => x.role + "@" + x.db);
	L("U", u.user + "@" + u.db, r.some(x => /^(root|userAdminAnyDatabase|__system)@admin$/.test(x)) ? 1 : 0, 1, 0, 0, 0, r.join(" "), "");
	if (r.length) L("G", u.user + "@" + u.db, r.join(" · ")) } } catch (e) { L("E", "users: " + ERR(e)) }
if (odd) L("E", odd + " not listed: their names hold a vertical bar or a control character");
'

mg_details() { # idx db mode
	local l t
	if [[ $3 == sess ]]; then
		mg_q "$1" "$2" "$MG_SESS"
	else
		t=$((DB_TMO > 9 ? DB_TMO / 2 : 4))
		mg_q "$1" "$2" "const CAP = $LIST_CAP, TIME = $t;"$'\n'"$MG_DET"$'\n'"$MG_USERS"$'\n'"try { $MG_SESS } catch (e) { L(\"E\", \"sessions: \" + ERR(e)) }"
	fi || {
		[[ $3 == sess ]] && return 0
		l=${QZE%%$'\n'*}
		printf 'E|%s\n' "${l//|/!}"
		return 0
	}
	while IFS= read -r l; do [[ $l == [DTOXUGE]\|* ]] && printf '%s\n' "$l"; done <<<"$QZ"
	return 0
}

mg_waits() { # idx -> L / E lines for --check: how far the other members are behind the primary
	mg_q "$1" "" 'if (A.runCommand({hello: 1}).setName) try { const m = A.runCommand({replSetGetStatus: 1}).members, p = m.find(x => x.state === 1);
	if (!p) L("E", "repl", "the replica set has no primary");
	else for (const x of m) if (x !== p && x.state !== 7) L("L", "member " + x.name, x.optimeDate ? Math.max(0, N((p.optimeDate - x.optimeDate) / 1000)) : "", x.health === 1 && x.state === 2 ? "up" : "stopped", x.lastHeartbeatMessage || x.stateStr);
} catch (e) { L("E", "repl", e.code === 13 ? "this login may not read it (it needs the role clusterMonitor)" : ERR(e)) }'
	local l
	while IFS= read -r l; do [[ $l == [LE]\|* ]] && printf '%s\n' "$l"; done <<<"$QZ"
	return 0
}

# --- Views -------------------------------------------------------------------------
mg_settings_out() { # idx
	mg_out "$1" "" 'const J = (t, f) => { print("-- " + t); try { print(EJSON.stringify(f(), null, 2)) } catch (e) { print(ERR(e)) } print("") };
J("started with", () => A.runCommand({getCmdLineOpts: 1}).parsed);
J("replica set", () => { const r = A.runCommand({replSetGetStatus: 1}); return {set: r.set, members: r.members.map(m => ({name: m.name, state: m.stateStr, health: m.health, last: m.optimeDate, source: m.syncSourceHost, problem: m.lastHeartbeatMessage}))} });
J("connections", () => A.runCommand({serverStatus: 1}).connections);
J("memory", () => A.runCommand({serverStatus: 1}).mem);
J("operations since the start", () => A.runCommand({serverStatus: 1}).opcounters);
J("machine", () => { const h = A.runCommand({hostInfo: 1}); return {system: h.system, os: h.os} });
J("feature compatibility", () => A.runCommand({getParameter: 1, featureCompatibilityVersion: 1}).featureCompatibilityVersion);'
}

mg_db_out() { # idx db
	mg_out "$1" "$2" 'print(EJSON.stringify(db.runCommand({dbStats: 1}), null, 2)); print("");
for (const c of db.getCollectionInfos()) if (!c.name.startsWith("system.")) print("  " + c.type.padEnd(12) + c.name + (Object.keys(c.options || {}).length ? "  " + EJSON.stringify(c.options) : ""));'
}

mg_coll_out() { # idx db collection : options, indexes, and the fields of some documents
	sr_jstr "$3"
	mg_out "$1" "$2" "const NAME = $JS;"'
const k = db.getCollection(NAME), i = db.getCollectionInfos({name: NAME})[0];
print("-- " + (i ? i.type : "gone") + " " + NAME); print(EJSON.stringify(i && i.options || {}, null, 2)); print("");
if (i && i.type !== "view") { print("-- indexes"); for (const x of k.getIndexes()) print("  " + EJSON.stringify(x)); print("") }
const TY = v => v === null ? "null" : Array.isArray(v) ? "array" : v instanceof Date ? "date" : v instanceof RegExp ? "regex" : typeof v === "object" ? (v._bsontype || "object") : typeof v;
const F = {}, W = (o, p, depth) => { for (const f of Object.keys(o)) { const n = p + f, t = TY(o[f]); F[n] = F[n] || {n: 0, t: {}}; F[n].n++; F[n].t[t] = 1; if (t === "object" && depth < 2) W(o[f], n + ".", depth + 1) } };
const s = k.aggregate([{$sample: {size: 100}}], {maxTimeMS: 8000}).toArray(); for (const d of s) W(d, "", 0);
print("-- fields of " + s.length + " documents picked at random"); print("");
for (const f of Object.keys(F)) print("  " + f.padEnd(40) + String(Math.round(100 * F[f].n / s.length) + "%").padStart(5) + "  " + Object.keys(F[f].t).join(", "));'
}

mg_index_out() { # idx db collection index
	local c
	sr_jstr "$3"
	c=$JS
	sr_jstr "$4"
	mg_out "$1" "$2" "const k = db.getCollection($c), NAME = $JS;"'
for (const x of k.getIndexes()) if (x.name === NAME) print(EJSON.stringify(x, null, 2)); print("");
for (const x of k.aggregate([{$indexStats: {}}]).toArray()) if (x.name === NAME) print("used " + x.accesses.ops + " times since " + x.accesses.since.toISOString() + (x.host ? " on " + x.host : ""));'
}

mg_grants_out() { # idx user@db
	mg_user "$2"
	mg_out "$1" "" "const u = A.runCommand({usersInfo: {user: $MGU, db: $MGD}, showPrivileges: true}).users[0];"'
if (!u) print("no such user"); else { print("-- roles"); for (const r of u.roles) print("  " + r.role + " on " + r.db); print(""); print("-- what they allow");
for (const p of u.inheritedPrivileges) { const r = p.resource; print("  " + (r.cluster ? "the cluster" : r.anyResource ? "everything" : r.db === "" && r.collection === "" ? "every database" : (r.db || "*") + "." + (r.collection || "*")) + ": " + p.actions.join(", ")) } }'
}

mg_user() { # user@db -> MGU / MGD, as JSON strings
	sr_jstr "${1%@*}"
	MGU=$JS
	sr_jstr "${1##*@}"
	MGD=$JS
}

# --- Documents -------------------------------------------------------------------------
# A block source for the viewer, as dr_rows: cursors are offsets, MD_* belong to
# mg_docs. Filter and order are JSON that is parsed, never run as a program.
mg_docs_js() { # mode offset limit -> MDJ
	local w o n
	sr_jstr "$MD_COLL"
	n=$JS
	sr_jstr "${MD_WHERE:-{\}}"
	w=$JS
	sr_jstr "${MD_ORDER:-{\}}"
	o=$JS
	MDJ="const k = db.getCollection($n), w = EJSON.parse($w), o = EJSON.parse($o);"
	if [[ $1 == count ]]; then
		MDJ+=$'\n'"print(\"C|\" + k.countDocuments(w, {maxTimeMS: $((DB_TMO > 4 ? DB_TMO * 1000 - 3000 : 1000))}));"
		return 0
	fi
	# Without an order the same document can come twice: _id is unique and has an index.
	((MD_STABLE)) && MDJ+=$'\n''if (!("_id" in o)) o._id = 1;'
	MDJ+=$'\n'"let n = 0; for (const d of k.find(w).sort(o).skip($2).limit($3).maxTimeMS($((DB_TMO > 4 ? DB_TMO * 1000 - 3000 : 1000))).toArray()) { n++; print(__json(d, $((MD_EXP * 2)))) }"
	MDJ+=$'\n''print("__PAGE__ " + n);'
}

mg_docs_count() { # -> MD_N ; 1 when it did not answer
	local l n=""
	act_status "counting… (up to ${DB_TMO}s)"
	mg_docs_js count
	mg_q "$CI" "$CURDB" "$MDJ" || return 1
	while IFS= read -r l; do [[ $l == C\|* ]] && n=${l#C|}; done <<<"$QZ"
	[[ $n =~ ^[0-9]+$ ]] || return 1
	MD_N=$n MD_EXACT=1
}

mg_docs_page() { # op cursor
	local off=0 lim=$DB_ROWS n="" of=""
	case $1 in
	next) off=$2 ;;
	prev)
		off=$(($2 - DB_ROWS))
		((off < 0)) && lim=$2 off=0
		;;
	last)
		mg_docs_count || {
			echo "no count within ${DB_TMO}s (DB_TMO), so the end is not known — w narrows the documents"
			return 1
		}
		off=$((MD_N > 0 ? (MD_N - 1) / DB_ROWS * DB_ROWS : 0))
		;;
	esac
	if [[ $1 == first ]]; then
		printf '%s$ db.%s.find(%s)%s.limit(%s)%s\n' "$DI" "$MD_COLL" "$MD_WHERE" "${MD_ORDER:+.sort($MD_ORDER)}" "$lim" "$R"
		((MD_STABLE)) || printf '%sNo fixed order here: documents can repeat or be missed between pages. o sets one.%s\n' "$YE" "$R"
		printf '\n'
	fi
	mg_docs_js page "$off" "$lim"
	mg_q "$CI" "$CURDB" "$MDJ" || {
		printf '%s\n' "$QZE"
		return 1
	}
	QZ=${QZ%$'\n'Z}
	n=${QZ##*__PAGE__ }
	[[ $QZ == *"__PAGE__ "* && $n =~ ^[0-9]+$ ]] || return 1
	QZ=${QZ%__PAGE__ *}
	printf '%s' "$QZ"
	PB_A=$off PB_Z=$((off + n)) PB_H=$((off == 0)) PB_T=$((n < lim))
	[[ $1 == last ]] && PB_T=1
	((PB_T && n + off > 0)) && MD_N=$PB_Z MD_EXACT=1
	((MD_N >= PB_Z && MD_N > 0)) && of=" of $MD_N" && ((! MD_EXACT)) && of=" of about $MD_N"
	if ((n)); then PB_LAB="documents $((off + 1))-$PB_Z$of"; else PB_LAB="no documents${MD_WHERE:+ match}"; fi
	return 0
}

mg_docs_key() { # key -> 0 = read again
	case $1 in
	w) act_edit 0 "filter${MD_WHERE:+ (now: $MD_WHERE)} — JSON such as  {\"qty\": {\"\$gt\": 5}}  · empty: all" "$MD_WHERE" || return 1 ;;
	o) act_edit 0 "order${MD_ORDER:+ (now: $MD_ORDER)} — JSON such as  {\"created\": -1}  · empty: _id" "$MD_ORDER" || return 1 ;;
	x)
		MD_EXP=$((! MD_EXP))
		return 0
		;;
	c)
		if mg_docs_count; then PB_NOTE="✔ $MD_N documents${MD_WHERE:+ match}"; else PB_NOTE="✖ no count within ${DB_TMO}s (DB_TMO)"; fi
		return 1
		;;
	*) return 2 ;;
	esac
	[[ -z $AE_VAL || $AE_VAL == "{"*"}" ]] || {
		PB_NOTE="a JSON object in { }, names in double quotes"
		return 1
	}
	if [[ $1 == w ]]; then MD_WHERE=$AE_VAL MD_N=0 MD_EXACT=0; else MD_ORDER=$AE_VAL; fi
	return 0
}

mg_docs() { # Enter on a collection
	local MD_COLL=${T_NAME[$GI]} MD_WHERE="" MD_ORDER="" MD_EXP=0 MD_N=${T_ROWS[$GI]} MD_EXACT=${T_EXACT[$GI]:-0} MD_STABLE=1 MDJ
	[[ $MD_N =~ ^[0-9]+$ ]] || MD_N=0
	[[ ${T_KIND[$GI]} == v || ${T_EXTRA[$GI]} == "time series"* ]] && MD_STABLE=0
	term_open "Documents — $MD_COLL"
	PB_KEYFN=mg_docs_key PB_HINT="w filter · o order · x expand · c count"
	page_blocks mg_docs_page
	RETURN_SCAN=none
	term_close
}

mg_count_job() { # idx db collection -> C|n
	sr_jstr "$3"
	mg_q "$1" "$2" "print(\"C|\" + db.getCollection($JS).countDocuments({}));"
	printf '%s\n' "$QZ"
}

# --- Changes ----------------------------------------------------------------------------
mg_show() { # db what-the-user-sees : for cmd_label
	DB_SHOW_PREFIX="mongosh ${C_NAME[$CI]}/$1> " DB_SHOW=$2
}

mg_ok_db() { # name : a database name every server takes
	[[ $1 =~ ^[A-Za-z0-9_-]{1,63}$ ]]
}

mg_new_check() {
	mg_ok_db "$n" || {
		form_bad n "1-63 letters, digits, _ and -"
		return 1
	}
	[[ -n $c && $c != system.* && $c != *'$'* && ${#c} -le 120 ]] || {
		form_bad c "a name without \$, not starting with system."
		return 1
	}
}

mg_new_db() { # i on DATABASES : a database exists from its first collection on
	local n c
	term_open "New collection — $CURN"
	form_new
	form_add n database text "$([[ " admin config local " == *" $CURDB "* ]] || printf '%s' "$CURDB")" "a new name makes a new database"
	form_add c collection text
	form_run Create mg_new_check || {
		term_close "cancelled"
		return
	}
	sr_jstr "$c"
	mg_show "$n" "db.createCollection($JS)"
	if run_shown mg_do "$CI" "$n" "db.createCollection($JS);"; then term_close "$n.$c created" "$GR"; else term_close "could not create it" "$RE"; fi
}

mg_drop_db() {
	local n=${D_NAME[$GI]}
	case $n in admin | config | local)
		toast "$n is a system database — not dropped" "$YE"
		return
		;;
	esac
	term_open "Drop database — $n on $CURN"
	db_human "${D_SIZE[$GI]}"
	printf '  %s · %s collections\n\n' "$HB" "${D_TBL[$GI]:-?}"
	db_typed database "$n" || {
		term_close "cancelled"
		return
	}
	printf '\n'
	mg_show "$n" "db.dropDatabase()"
	if run_shown mg_do "$CI" "$n" "db.dropDatabase();"; then
		((GATE_HIT)) || [[ $CURDB != "$n" ]] || CURDB=${C_DB[$CI]:-${C_CDB[$CI]}}
		[[ $CURDB == "$n" ]] && ((! GATE_HIT)) && CURDB=admin
		term_close "$n dropped" "$GR"
	else
		term_close "could not drop $n" "$RE"
	fi
}

mg_drop_coll() {
	local n=${T_NAME[$GI]} w=collection
	[[ ${T_KIND[$GI]} == v ]] && w=view
	[[ " admin config local " == *" $CURDB "* ]] && {
		toast "$CURDB belongs to the server — nothing is dropped there" "$YE"
		return
	}
	term_open "Drop $w — $n"
	db_count "${T_ROWS[$GI]}"
	db_human "$((T_DATA[GI] + T_IDX[GI]))"
	printf '  %s.%s · about %s documents · %s\n\n' "$CURDB" "$n" "$HN" "$HB"
	db_typed "$w" "$n" || {
		term_close "cancelled"
		return
	}
	printf '\n'
	sr_jstr "$n"
	mg_show "$CURDB" "db.getCollection($JS).drop()"
	if run_shown mg_do "$CI" "$CURDB" "if (!db.getCollection($JS).drop()) throw new Error(\"not there any more\");"; then term_close "$n dropped" "$GR"; else term_close "could not drop $n" "$RE"; fi
}

mg_drop_index() {
	local n=${O_NAME[$GI]} t=${O_TBL[$GI]} c
	[[ $n == _id_ ]] && {
		toast "the index on _id belongs to its collection — not dropped" "$YE"
		return
	}
	[[ " admin config local " == *" $CURDB "* ]] && {
		toast "$CURDB belongs to the server — nothing is dropped there" "$YE"
		return
	}
	term_open "Drop index — $n"
	printf '  index %s on %s.%s\n  %s%s%s\n\n' "$n" "$CURDB" "$t" "$DI" "${O_INFO[$GI]:0:200}" "$R"
	db_typed index "$n" || {
		term_close "cancelled"
		return
	}
	printf '\n'
	sr_jstr "$t"
	c=$JS
	sr_jstr "$n"
	mg_show "$CURDB" "db.getCollection($c).dropIndex($JS)"
	if run_shown mg_do "$CI" "$CURDB" "db.getCollection($c).dropIndex($JS);"; then term_close "index $n dropped" "$GR"; else term_close "could not drop $n" "$RE"; fi
}

mg_user_ok() { # user@db : 0 when it may be changed from here
	if [[ $1 == "${C_CUSR[$CI]}" ]]; then
		toast "$1 is the account the tool connects as — not dropped" "$YE"
		return 1
	fi
	return 0
}

mg_drop_user() {
	local n=${U_NAME[$GI]}
	mg_user_ok "$n" || return
	term_open "Drop user — $n on $CURN"
	db_typed user "$n" || {
		term_close "cancelled"
		return
	}
	printf '\n'
	mg_user "$n"
	mg_show "${n##*@}" "db.dropUser($MGU)"
	if run_shown mg_do "$CI" "${n##*@}" "db.dropUser($MGU);"; then term_close "$n dropped" "$GR"; else term_close "could not drop $n" "$RE"; fi
}

mg_new_user() {
	local n h="%" pw pw2 g=nothing r="" a on=$CURDB
	[[ " admin config local " == *" $on "* ]] && on=""
	term_open "New user — $CURN"
	form_new
	form_add n "user name" text
	form_add pw password secret
	form_add pw2 "again" secret
	if [[ -n $on ]]; then
		form_add g "rights on $on" pick read "" "nothing|read|read and write|owner"
	else form_note "It gets no rights: open a database of yours first to give some."; fi
	form_run Create newuser_check || {
		term_close "cancelled"
		return
	}
	pw2=""
	case $g in read) r=read ;; "read and write") r=readWrite ;; owner) r=dbOwner ;; esac
	if [[ -n $r ]]; then
		sr_jstr "$on"
		r="{role: \"$r\", db: $JS}"
	fi
	sr_jstr "$n"
	a=$JS
	sr_jstr "$pw"
	mg_show admin "db.createUser({user: $a, pwd: \"***\", roles: [$r]})"
	if run_shown mg_do "$CI" admin "db.createUser({user: $a, pwd: $JS, roles: [$r]});"; then term_close "user $n created (it signs in against admin)" "$GR"; else term_close "could not create $n" "$RE"; fi
}

mg_passwd() {
	local n=${U_NAME[$GI]} pw
	term_open "Set password — $n on $CURN"
	db_read_pw pw "  new password: " || {
		term_close "cancelled"
		return
	}
	mg_user "$n"
	sr_jstr "$pw"
	printf '\n'
	mg_show "${n##*@}" "db.changeUserPassword($MGU, \"***\")"
	if run_shown mg_do "$CI" "${n##*@}" "db.changeUserPassword($MGU, $JS);"; then term_close "password set for $n" "$GR"; else term_close "could not set it" "$RE"; fi
}

mg_kill() { # K : stop the operation; K again within 10 s ends its session (its transaction rolls back)
	local id=${X_ID[$GI]} born=${X_BORN[$GI]} hard=0
	action_busy && return
	[[ $LASTK_ID == "$CURN:$id" ]] && ((SECONDS - LASTK_AT <= 10)) && hard=1
	LASTK_ID="$CURN:$id" LASTK_AT=$SECONDS
	case $id in
	c*)
		toast "$id runs nothing: there is no operation to stop" "$YE"
		return
		;;
	t*) ((hard)) || {
		toast "$id runs nothing — K again within 10 s ends the session and rolls its transaction back" "$YE"
		return
	} ;;
	esac
	if ((hard)); then
		mg_show admin "killAllSessionsByPattern — the session of $id"
		quick "ending the session of ${id}…" "the session of $id ended" mg_kill_job "$CI" "$id" "$born" 1
	else
		mg_show admin "killOp $id"
		quick "stopping ${id}…" "$id is told to stop — K again within 10 s ends its session" mg_kill_job "$CI" "$id" "$born" 0
	fi
}

mg_kill_job() { # idx id born hard : only while the operation still belongs to the same connection
	local i b
	sr_jstr "$2"
	i=$JS
	sr_jstr "$3"
	b=$JS
	mg_do "$1" "" "const e = OPS({idleConnections: false}).find(x => $i[0] === \"t\" ? x.lsid && String(x.lsid.id) === $b : String(x.opid) === $i && C(x.connectionId) === $b);
if (!e) throw new Error(\"not done: it has ended already\");
if (!$4) A.runCommand({killOp: 1, op: e.opid});
else if (!e.lsid) throw new Error(\"not done: it has no session to end\");
else A.runCommand({killAllSessionsByPattern: [{lsid: e.lsid}]});
print(\"done\");"
}

# --- Dump, restore ------------------------------------------------------------------------
mg_size() { # idx db [collection] -> MGN, the bytes its data takes on the disk ("" = not known)
	local l js="db.runCommand({dbStats: 1}).storageSize"
	[[ -n ${3:-} ]] && sr_jstr "$3" && js="db.getCollection($JS).aggregate([{\$collStats: {storageStats: {}}}]).toArray().reduce((a, x) => a + Number(x.storageStats.storageSize), 0)"
	MGN=""
	mg_q "$1" "$2" "L(\"N\", N($js));" || return 0
	while IFS= read -r l; do [[ $l == N\|* ]] && MGN=${l#N|}; done <<<"$QZ"
}

mg_there() { # database [collection] : does it hold something ; 1 + MGW
	sr_jstr "${2:-}"
	MGW="cannot ask the server for $1"
	mg_q "$CI" "$1" "const c = db.getCollectionInfos({}, {nameOnly: true, authorizedCollections: true}); L(\"N\", c.filter(x => $JS === \"\" || x.name === $JS).length);" || {
		MGW+=": ${QZE%%$'\n'*}"
		return 1
	}
	[[ $'\n'$QZ != *$'\nN|0\n'* ]] && return 0
	if [[ -n ${2:-} ]]; then MGW="no dump made — $1 has no collection $2"; else MGW="no dump made — there is no database $1, or it is empty"; fi
	return 1
}

mg_dump() { # [database] : D on a server, a database, a collection
	local db=${1:-} t="" scope=all dir f part
	local -a a=()
	case $SHEET in
	0) [[ -n $db ]] && scope=db ;;
	1)
		sel_gi || return
		scope=db db=${D_NAME[$GI]}
		;;
	2)
		sel_gi || return
		[[ ${T_KIND[$GI]} == v ]] && {
			toast "a view holds no documents — it is in the dump of its database" "$YE"
			return
		}
		scope=table db=$CURDB t=${T_NAME[$GI]}
		;;
	*)
		not_here D "dump works on servers, databases and collections"
		return
		;;
	esac
	term_open "Dump — ${C_NAME[$CI]}${db:+ / $db}${t:+ / $t}"
	ask_opt dir "  save to folder " "$DB_DUMP_DIR"
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ -n $GATE ]] || mkdir -p -- "$dir" 2>/dev/null || {
		term_close "cannot create $dir" "$RE"
		return
	}
	db_safe_file "${C_NAME[$CI]}"
	f=$SF
	[[ -n $db ]] && db_safe_file "$db" && f+="-$SF" && a+=("--db=$db")
	[[ -n $t ]] && db_safe_file "$t" && f+="-$SF" && a+=("--collection=$t")
	# mongodump ends well for a name that is not there.
	if [[ -n $db ]] && ! mg_there "$db" "$t"; then
		cli_done 1
		RETURN_SCAN=none
		term_close "$MGW" "$YE"
		return
	fi
	db_stamp
	f="$dir/$f-$STAMP.archive.gz"
	part="$f.part"
	printf '\n  %s→ %s%s\n\n' "$DI" "$f" "$R"
	db_room "$dir" "$scope" archive "$db" "${t:+$GI}" "" || {
		RETURN_SCAN=none
		term_close "no dump made — there may not be enough room" "$YE"
		return
	}
	[[ $scope == all ]] && printf '  %sThe dump of a server holds its users and their password hashes too.%s\n\n' "$DI" "$R"
	DB_SHOW="mongodump --archive --gzip${a[*]:+ ${a[*]}} > $f"
	run_shown db_pipe_to "$part" raw mg_tool "$CI" mongodump --archive --gzip ${a[@]+"${a[@]}"}
	RETURN_SCAN=none
	if ((GATE_HIT)); then
		term_close
	elif ((RC == 0)) && [[ -s $part ]]; then
		mv -f -- "$part" "$f"
		db_human "$(wc -c <"$f" | tr -dc 0-9)"
		printf '  %s✔ %s (%s)%s\n' "$GR" "$f" "$HB" "$R"
		term_close "dump saved: ${f##*/} ($HB)" "$GR"
	else
		rm -f -- "$part"
		cli_done 1
		term_close "dump failed — nothing kept" "$RE"
	fi
}

mg_archive() { # idx file -> MGA, the databases an archive holds (one a line); 1 when it cannot be read
	local out l n
	MGA=""
	out=$(mg_tool "$1" mongorestore --archive --gzip --dryRun -vv <"$2" 2>&1) || {
		printf '%s\n' "$out" | tail -n 3
		return 1
	}
	# "… archive prelude shop.orders": one line a collection (newer tools put the name in `…`).
	while IFS= read -r l; do
		[[ $l == *"archive prelude "* ]] || continue
		n=${l##*archive prelude }
		n=${n%$'\r'}
		n=${n#\`}
		n=${n%%.*}
		[[ -n $n && $'\n'$MGA != *$'\n'$n$'\n'* ]] && MGA+=$n$'\n'
	done <<<"$out"
	[[ -n $MGA ]]
}

mg_restore() { # U on DATABASES
	local f src n="" to="" l have=0 i
	local -a a=()
	((SHEET == 1)) || {
		not_here U "restore works on DATABASES"
		return
	}
	sr_rw || return
	term_open "Restore — $CURN"
	ask f "  dump file (.archive.gz, from D or mongodump --archive --gzip) "
	[[ $f == "~/"* ]] && f="$HOME/${f#\~/}"
	f=${f#[\"\']}
	f=${f%[\"\']}
	[[ -r $f && -f $f ]] || {
		term_close "not a readable file: ${f:-nothing}" "$YE"
		return
	}
	act_status "reading the archive…"
	mg_archive "$CI" "$f" || {
		term_close "not an archive mongorestore can read" "$YE"
		return
	}
	printf '  It holds: %s\n\n' "$(printf '%s' "$MGA" | tr '\n' ' ')"
	src=${MGA%$'\n'}
	if [[ $src != *$'\n'* && " admin config local " != *" $src "* ]]; then
		ask to "  into which database " "$src"
		mg_ok_db "$to" && [[ " admin config local " != *" $to "* ]] || {
			term_close "\"$to\" cannot take it" "$YE"
			return
		}
		[[ $to == "$src" ]] || a=("--nsFrom=$src.*" "--nsTo=$to.*")
		for ((i = 0; i < ${#D_NAME[@]}; i++)); do [[ ${D_NAME[$i]} == "$to" ]] && have=1; done
	else
		printf '  Several databases, or one of the server: each goes back under its own name,\n  and with "admin" come the users and roles of that server.\n\n'
		to="" have=1
	fi
	if ((have)); then
		printf '  %sWhat is there stays: a document whose _id exists is not replaced, and indexes\n  that differ stop it.%s\n' "$YE" "$R"
		if [[ -n $to ]]; then n=$to l=database; else n=$CURN l=server; fi
		db_typed "$l" "$n" || {
			term_close "cancelled"
			return
		}
	fi
	printf '\n'
	DB_SHOW="mongorestore --archive --gzip${a[*]:+ ${a[*]}} < $f"
	run_shown mg_restore_in "$CI" "$f" ${a[@]+"${a[@]}"}
	if ((RC == 0)); then term_close "restored${to:+ into $to}" "$GR"; else term_close "restore reported errors — check the output" "$RE"; fi
}

mg_restore_in() { # idx file args... ; mongorestore ends with 0 when documents were refused: its last line tells
	local i=$1 f=$2 out rc
	shift 2
	out=$(mg_tool "$i" mongorestore --archive --gzip "$@" <"$f" 2>&1)
	rc=$?
	printf '%s\n' "$out"
	[[ $out =~ \ ([0-9]+)\ document\(s\)\ failed ]] && ((BASH_REMATCH[1] > 0)) && return 1
	return $rc
}

# --- Queries -----------------------------------------------------------------------------
# A query is JavaScript for mongosh, and the server has no read-only session. So a
# query counts as a read only when every call in it is on a list, and nothing in it
# is assigned, defined or reached by a computed name. Nor may it name a function without
# calling it, since find(f) calls f: so a word that stands alone is db, a key or a constant,
# and a member that is not called leads on to the next one or ends the query. Whatever
# else asks first.
MG_Q_AWK='BEGIN { RS = "\001"
	n = split("find findOne aggregate countDocuments estimatedDocumentCount count distinct getIndexes getIndexKeys stats dataSize storageSize totalSize totalIndexSize latencyStats explain sort limit skip projection hint batchSize maxTimeMS collation allowDiskUse toArray pretty next hasNext min max comment itcount size isCapped getCollection getSiblingDB getCollectionNames getCollectionInfos getName version serverStatus hostInfo serverCmdLineOpts currentOp getUsers getUser getRoles getRole status conf hello isMaster getReplicationInfo ObjectId ISODate NumberLong NumberInt NumberDecimal Long Int32 Double Decimal128 UUID BinData Timestamp Date RegExp print printjson", a, " ")
	for (i = 1; i <= n; i++) OK[a[i]] = 1
	n = split("db true false null undefined NaN Infinity MinKey MaxKey", a, " ")
	for (i = 1; i <= n; i++) WORD[a[i]] = 1 }
# the tokens of o: T[1..NT] ; a name, a number, "" for a text, or one character
function tokens(s) {
	NT = 0
	while (s != "") {
		if (match(s, /^[ \t\r\n]+/)) { s = substr(s, RLENGTH + 1); continue }
		if (!match(s, /^[A-Za-z_$][A-Za-z0-9_$]*/) && !match(s, /^[0-9][0-9A-Za-z_.]*/) && !match(s, /^""/)) RLENGTH = 1
		T[++NT] = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
	}
	T[NT + 1] = ""
}
function ends(i) { # from T[i] on only members and [numbers] follow, to the end of the statement
	while (1) {
		if (T[i] == "" || T[i] == ";") return 1
		if (T[i] == "." && T[i + 1] ~ /^[A-Za-z_$]/) i += 2
		else if (T[i] == "[" && T[i + 1] ~ /^[0-9]+$/ && T[i + 2] == "]") i += 3
		else return 0
	}
}
function bare(   i, t, p, q) { # -> a name that stands where a function could be handed on
	for (i = 1; i <= NT; i++) {
		t = T[i]; p = T[i - 1]; q = T[i + 1]
		if (t == "[" && p ~ /^([A-Za-z0-9_$"].*|[]})])$/) {
			if (q ~ /^[0-9]+$/ && T[i + 2] == "]") continue
			if (q == "\"\"" && T[i + 2] == "]" && (T[i + 3] == "." || T[i + 3] == "[" || ends(i + 3))) continue
			return "a computed name"
		}
		if (t !~ /^[A-Za-z_$]/ || q == "(") continue
		if (p == ".") { if (q == "." || q == "[" || ends(i + 1)) continue; return t }
		if (t in WORD || q == ":" && (p == "{" || p == ",")) continue
		if (t == "new" && q ~ /^(Date|ObjectId)$/ && T[i + 2] == "(") continue
		return t
	}
	return ""
}
{
	s = raw = $0; o = ""; why = ""
	while (s != "") {
		if (!match(s, /["\047`\/]/)) { o = o s; break }
		c = substr(s, RSTART, 1); o = o substr(s, 1, RSTART - 1); s = substr(s, RSTART + 1)
		if (c == "/") {
			p = o; gsub(/[ \t\r\n]/, "", p); p = substr(p, length(p))
			if (p ~ /[:(,\[]/ && match(s, /^([^*\/"\047`\\\n[]|\[[^]\/"\047`\\\n[]+\])([^\/"\047`\\\n[]|\[[^]\/"\047`\\\n[]+\])*\/[a-z]*/)) { s = substr(s, RLENGTH + 1); o = o "0"; continue }
			why = "a comment or a pattern this check cannot read"; continue
		}
		if (c == "`") why = "a template string"
		e = 0
		while (match(s, /[\\"\047`]/)) {
			ch = substr(s, RSTART, 1)
			# "$\out" and "\u0024out" are $out too.
			if (ch == "\\") { why = "an escape in a string"; s = substr(s, RSTART + 2); continue }
			s = substr(s, RSTART + 1)
			if (ch == c) { e = 1; break }
		}
		if (!e) { why = "a string without an end"; s = "" }
		o = o "\"\""
	}
	if (o ~ /\][ \t\r\n]*\(|\)[ \t\r\n]*\(|\?\./) why = "a call by a computed name"
	tokens(o); loose = bare()
	gsub(/(^|[^A-Za-z0-9_$.])new[ \t]+(Date|ObjectId)[ \t]*\(/, ":0(", o)
	if (o ~ /(^|[^=!<>])=([^=]|$)|\+\+|--|=>/ || o ~ /(^|[^A-Za-z0-9_$.])(function|class|new|delete)([^A-Za-z0-9_$]|$)/) why = "it assigns or defines something"
	if (o ~ /\][ \t\r\n]*:/) why = "a computed name"
	# A blank that is none of these would hide a call from the search below.
	if (o ~ /[^ -~\t\r\n]/) why = "a character this check does not know"
	if (raw ~ /\$(out|merge)/) why = "$out / $merge write a collection"
	t = o
	while (match(t, /[A-Za-z_$][A-Za-z0-9_$]*[ \t\r\n]*\(/)) {
		f = substr(t, RSTART, RLENGTH - 1); t = substr(t, RSTART + RLENGTH); gsub(/[ \t\r\n]/, "", f)
		if (!(f in OK)) { why = f "()"; break }
	}
	if (why == "" && loose != "") why = loose == "a computed name" ? loose : "it names " loose " without calling it"
	bad = ""
	if (loose ~ /^(drop[A-Za-z]*|shutdown[A-Za-z]*|deleteMany|remove)$/) bad = loose
	else if (match(raw, /(^|[^A-Za-z0-9_])(drop[A-Za-z]*|shutdown[A-Za-z]*)["\047 ]*[:(]/)) { bad = substr(raw, RSTART, RLENGTH); gsub(/[^A-Za-z]/, "", bad) }
	else if (o ~ /(deleteMany|remove)[ \t\r\n]*\([ \t\r\n]*(\{[ \t\r\n]*\})?[ \t\r\n]*[,)]/) bad = "it deletes every document of the collection"
	m = o; sub(/[; \t\r\n]+$/, "", m)
	print (bad != "" ? "danger" : why != "" ? "write" : "read")
	print (m ~ /;/ || m ~ /^[ \t\r\n]*(var|let|const|if|for|while|try|function|\{)([^A-Za-z0-9_$]|$)/ ? 1 : 0)
	print bad != "" ? bad : why
}'

mg_q_class() { # query -> QCL QWHY QN ; QMS 1 = statements, 0 = one expression whose value is shown
	QN=1
	{
		read -r QCL
		read -r QMS
		IFS= read -r QWHY
	} <<<"$(printf '%s' "$1" | LC_ALL=C awk "$MG_Q_AWK")"
	[[ -n $QCL ]] || QCL=write QMS=1 QWHY="not understood"
}

mg_q_exec() { # idx db query out-file -> QRC QERR QSEEN QSUM QLAST, as q_exec
	local tok="__DBQ_END_${RANDOM}${RANDOM}__" js l=200
	mg_q_class "$3"
	if ((QMS)); then
		js=$3$'\n'
	else
		js="$MG_EJ"$'\n'"const __r = ("$'\n'"$3"$'\n'");
if (__r && typeof __r.hasNext === \"function\") { let n = 0; while (n < $l && __r.hasNext()) { print(__json(__r.next(), 2)); n++ }
	if (__r.hasNext()) print(\"… the first $l documents; .limit() and .skip() show others\"); print(\"(\" + n + \" documents)\") }
else if (__r !== undefined) print(typeof __r === \"object\" ? __json(__r, 2) : String(__r));"
	fi
	js+=$'\n'"print(\"$tok\");"
	if ((DB_QTMO > 0)); then
		printf '%s\n' "$js" | ut_tmo "$DB_QTMO" mg_client "$1" "$2" s >"$4.raw" 2>"$4.e"
	else
		printf '%s\n' "$js" | mg_client "$1" "$2" s >"$4.raw" 2>"$4.e"
	fi
	QRC=$? QSEEN=0 QSUM="" QLAST="" QERR=""
	# The output, its end marker taken out; a line with the marker proves the end.
	LC_ALL=C awk -v T="$tok" -v M="$4.m" '{ sub(/\r$/, "") } index($0, T) { seen = 1; next } { print; if ($0 ~ /^\([0-9]+ documents\)$/) sum = $0 } END { print seen + 0 > M; print sum > M }' "$4.raw" >"$4"
	[[ -r $4.m ]] && {
		read -r QSEEN
		IFS= read -r QSUM
	} <"$4.m"
	if ((QRC != 0 || ! QSEEN)); then
		while IFS= read -r l; do [[ $l == *Error* ]] && QERR=${l%$'\r'} && break; done <"$4.e"
		cat -- "$4.e" >>"$4"
	fi
	rm -f -- "$4.raw" "$4.e" "$4.m"
}

# --- Keys ----------------------------------------------------------------------------------
mg_act() { # key : 0 = done here (or has no meaning here), 1 = the tool's own action fits
	case $SHEET:$1 in [1-5]:[dPK]) sel_gi || return 0 ;; esac
	case $SHEET:$1 in [1235]:[diP] | 4:K) sr_rw || return 0 ;; esac
	case $SHEET:$1 in
	1:i) mg_new_db ;;
	1:d) mg_drop_db ;;
	2:d) mg_drop_coll ;;
	3:d) mg_drop_index ;;
	5:d) mg_drop_user ;;
	5:i) mg_new_user ;;
	5:P) mg_passwd ;;
	4:K) mg_kill ;;
	5:t) toast "MongoDB cannot lock an account — P changes its password, d drops it" "$YE" ;;
	5:E) toast "roles are changed in the shell (e): db.grantRolesToUser() — v shows what a user may do" "$YE" ;;
	[1-3]:x) toast "MongoDB needs no maintenance from here" "$YE" ;;
	?:X) toast "add .explain(\"executionStats\") to the query (R) — it shows the plan" "$YE" ;;
	6:[DA]) toast "this works on SQL queries — Enter shows the documents" "$YE" ;;
	*) return 1 ;;
	esac
	return 0
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'mongo.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
