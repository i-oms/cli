#!/usr/bin/env bash
# ============================================================================
#  MAP  (part of CLI TOOLBOX; shows the toolbox release version)
#  How this machine is wired: domain, proxy, port, container or service, database
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-4  sheet     Enter / o  the whole chain
#         O open the tool the row belongs to
#         x the map as Graphviz text
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text
#         --dot   Graphviz text: map --dot | dot -Tsvg > map.svg
#         --check [NAME]…   upstream, exposed, certificate, backup, dns; exit 0-3
#         -h / --help  this
#  Env    MAP_ADDR="203.0.113.7 …"  public addresses that lead here (NAT, CDN)
#         MAP_DIRECT="22 80 443"  TCP ports that are meant to be reached directly
#         MAP_DNS=1 (0 = do not look the names up)   MAP_TIMEOUT=60 (s per tool)
#  Needs  awk, and the other tools of the toolbox beside it: it reads their
#         --list --json and changes nothing
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Map needs bash."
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
SELF_ABS="$SCRIPT_DIR/${SELF##*/}"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
ROOT_DIR="${SCRIPT_DIR%/*/*}"
FX=${MAP_FIXTURES:-}

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
for _l in tui util check net rows; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

MAP_DIRECT=${MAP_DIRECT-22 80 443}
MAP_ADDR=${MAP_ADDR:-}
[[ ${MAP_TIMEOUT:-} =~ ^[1-9][0-9]{0,3}$ ]] || MAP_TIMEOUT=60

# --- State ------------------------------------------------------------------
SHEETS=4
SHEET=0
SEL_MEM=(0 0 0 0)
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
TUI_NAME="Map"
SUBTITLE="how this machine is wired"
SHEET_FULL=(SITES PORTS ORPHANS SOURCES)
SHEET_ABBR=(SITE PORT ORPH SRC)
SHEET_COUNTED=(1 1 1 0)
COUNT=0
MARKS=" " # no marks here
NMARK=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
LOADED=0
JOB="" # scan
BUSY_MSG=""
SCAN_MSG=""
CNT=(0 0 0 0)
FACTS="found unread"
F_found="" F_unread=""
DOT="" # the map as Graphviz statements
SOURCES=(nginx proxy ports docker services db ssl hosts firewall backup)

# Names and states as the proxy tool prints them, for the join and for the look-ups.
PROXY_AWK='
function pname(a) { # "https://shop.org:8443/x" -> shop.org ; "" = no host name (a pattern, a port)
	a = tolower(a); sub(/^https?:\/\//, "", a); sub(/\/.*/, "", a); sub(/:[0-9]+$/, "", a)
	return a ~ /[][{}()$^+?|\\:]/ || a ~ /^\./ || a ~ /\.$/ ? "" : a
}
function pon() { return J["state"] ~ /^(enabled|warning|in a file)$/ && prun[J["proxy"]] != "stopped" }
'

# --- Joining ----------------------------------------------------------------
# One awk reads what the tools said (UT_ROWS_AWK) after a file of its own:
#   @src TAB tool TAB exit code     @own TAB address     @dns TAB name TAB addresses [TAB late]
# and prints the rows of lib/rows.sh, plus G|statement for --dot. EXTRA of a row
# is "column¦column¦tree line¦…"; a tree line is depth, color code, text.
MAP_AWK='
function clean(s) { gsub(/[[:cntrl:]]/, " ", s); gsub(/\|/, "!", s); gsub(/¦/, "!", s); return s }
function row(sh, kind, key, arg, val, code, x, note) {
	print "Y|" sh "|" kind "|" clean(key) "|" clean(arg) "|" clean(val) "|" code "|" x "|" clean(note)
}
function chk(level, name, text) { print "C|" level "|" name "|" clean(text) }
function find(kind, key, arg, val, code, note, name) { # one line of ORPHANS
	nf[name]++; total++
	row(2, kind, key, arg, val, code, TREE, note)
	chk("warn", name, key ": " note)
}
function tree(d, code, text) { TREE = TREE "¦" d code clean(text) }
function add(list, w) { return (index(" " list " ", " " w " ") || w == "") ? list : list (list == "" ? "" : " ") w }
function join2(a, b) { return a == "" ? b : (b == "" ? a : a ", " b) }
function low(a) { a = tolower(a); gsub(/[][]/, "", a); sub(/%.*/, "", a); sub(/^::ffff:/, "", a); return a }
function loop(a) { return a == "localhost" || a ~ /^127\./ || a == "::1" }
function mine(a) { return loop(a) || (a in own) || a == "0.0.0.0" || a == "::" }
function private(a) {
	if (a ~ /:/) return a ~ /^(f[cd]|fe[89ab])/
	return a ~ /^(10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.)/
}
# --- Graphviz
function dq(s) { s = clean(s); gsub(/\\/, "/", s); gsub(/"/, "\047", s); return "\"" s "\"" }
function node(id, label, shape, color) {
	if (id in seen_n) return
	seen_n[id] = 1
	print "G|" dq(id) " [label=" dq(label) ", shape=" shape (color == "" ? "" : ", color=" color) "];"
}
function edge(a, b, label, color) {
	if ((a, b) in seen_e) return
	seen_e[a, b] = 1
	print "G|" dq(a) " -> " dq(b) " [" (label == "" ? "" : "label=" dq(label) (color == "" ? "" : ", ")) (color == "" ? "" : "color=" color) "];"
}
# --- Reading
FNR == 1 && FILENAME != "" { UTT = UTB = "" }
/^@src\t/ { split($0, f, "\t"); rc[f[2]] = f[3]; next }
/^@own\t/ { split($0, f, "\t"); z = low(f[2]); own[z] = 1; if (!loop(z) && !private(z)) pub[z ~ /:/ ? 6 : 4] = 1; next }
/^@dns\t/ { split($0, f, "\t"); dns[f[2]] = f[3]; asked[f[2]] = 1; nask++; if (f[3] != "") nans++; if (f[4] != "") { late[f[2]] = 1; nlate++ } next }
{
	r = ut_row($0)
	if (!r) next
	k = UTT "." UTB
	if (r == 2) {
		said[UTT] = 1
		if (UTT == "nginx") { top[UTT] = J["state"]; why[UTT] = J["error"]; hidden = J["not_read"] }
		else if (UTT == "docker") { top[UTT] = J["engine"]; why[UTT] = J["error"] }
		else if (UTT == "ports" || UTT == "firewall") { top[UTT] = J["backend"]; why[UTT] = J["note"]; if (UTT == "firewall") { fwroot = J["needs_root"] == "true"; fwbe = J["backend"] } }
		else if (UTT == "services") { top[UTT] = J["manager"]; why[UTT] = J["note"] }
		else if (UTT == "hosts") { top[UTT] = J["state"]; if (J["state"] != "ok") why[UTT] = J["file"] " is " J["state"] }
		else if (UTT == "backup") { top[UTT] = J["error"] == "" ? "ok" : "error"; why[UTT] = J["error"] }
		next
	}
	rows[UTT]++
	if (UTT == "proxy") { px_read(UTB); next }
	if (k == "nginx.servers") {
		nv++; vn[nv] = J["names"]; vl[nv] = J["listen"]; va[nv] = J["listen_on"]; vt[nv] = J["targets"]; vr[nv] = J["root"]
		vc[nv] = J["certificate"]; vd[nv] = J["redirect"]; vf[nv] = J["file"]; vs[nv] = J["tls"] == "true"
		vo[nv] = J["state"] == "enabled"
	} else if (k == "nginx.upstreams") up[J["state"] == "enabled", J["name"]] = J["servers"]
	else if (k == "ports.listening") {
		o = J["container"] != "" ? "c" J["container"] : (J["unit"] != "" ? "u" J["unit"] : (J["windows_service"] != "" ? "w" J["windows_service"] : J["process"]))
		listen(J["proto"], J["port"], J["addresses"], J["pid"], J["process"], J["container"], J["unit"], J["windows_service"], o)
	} else if (k == "ports.connections") {
		if (J["pid"] != "" && mine(low(J["remote"]))) conn[J["pid"]] = conn[J["pid"]] " " J["remote_ports"]
	} else if (k == "docker.containers") {
		nc++; cn[nc] = J["name"]; ci[nc] = J["image"]; cw[nc] = J["networks"]; cj[nc] = J["project"]; cid[J["name"]] = nc
		cr[nc] = J["state"] == "running" || J["state"] == "paused"
		if (cr[nc]) cp[nc] = J["ports"]
	} else if (k == "services.services") { if (J["pid"] + 0 > 4) unit[J["pid"]] = J["unit"] }
	else if (k == "db.servers") {
		nd++; dn[nd] = J["name"]; de[nd] = J["engine"]; dv[nd] = J["version"]; ds[nd] = J["state"]; dw[nd] = J["where"]
	} else if (k == "ssl.certificates") {
		ne++; en[ne] = J["name"]; ef[ne] = J["certificate"]; ed[ne] = J["days_left"]
		em[ne] = tolower(J["names_in_certificate"] != "" ? J["names_in_certificate"] : J["domains"]); gsub(/[,;]+/, " ", em[ne])
	} else if (k == "hosts.entries") { if (J["on"] == "true") { z = tolower(J["name"]); if (!(z in host)) host[z] = J["address"] } }
	else if (k == "firewall.exposure") {
		z = J["proto"] "/" J["port"]
		v = J["verdict"]
		if (!(z in fw) || v ~ /^(open|exposed|unfiltered|bypass)$/) { fw[z] = v; fwhy[z] = J["why"] }
	} else if (k == "backup.jobs") {
		nj++; jn[nj] = J["id"]; jt[nj] = J["type"]; js[nj] = J["source"]; jr[nj] = J["last_result"]; jb[nj] = J["problem"]
	}
}
# --- The other proxies: Apache, Caddy, HAProxy, Traefik
function px_read(t,   k, n, i, w) {
	if (t == "proxies") {
		np++; prun[J["name"]] = J["run"]
		if (J["run"] != "stopped" && J["why"] ~ /not read here|no Caddyfile|only be read by root/) phidden = join2(phidden, J["name"] ": " J["why"])
	} else if (t == "config") {
		if (J["note"] ~ /^not readable/ && J["proxy"] != "fpm" && prun[J["proxy"]] != "stopped") phidden = join2(phidden, J["file"])
	} else if (t == "backends") { # "app/a1" -> up[1, "haproxy:app"], as if it were an upstream of nginx
		k = J["proxy"] ":" substr(J["name"], 1, index(J["name"], "/") - 1)
		up[1, k] = add(up[1, k], J["state"] ~ /^MAINT/ ? "" : plain(J["addr"], J["proxy"]))
	} else if (t == "sites") {
		oo++; op[oo] = J["proxy"]; oq[oo] = J["name"]; onm[oo] = J["names"]; ol[oo] = J["listen"]; ot[oo] = J["target"]; oz[oo] = J["php"]
		oroot[oo] = J["root"]; oc[oo] = J["cert"]; od[oo] = J["redir"]; of[oo] = J["file"]; os[oo] = J["tls"] == "1"; ob[oo] = pon()
		ow[oo] = prun[J["proxy"]] == "stopped" ? J["proxy"] " is stopped" : J["state"]
	}
}
function plain(s, by,   c, h, n, b, i, l) { # a server as its proxy writes it -> host:port or unix:/path
	sub(/^proxy:/, "", s); sub(/^ipv[46]@/, "", s)
	if (s ~ /^(unix|abns|\/)/) { sub(/[|!].*/, "", s); if (s ~ /^unix[^\/]*\//) sub(/^unix[^\/]*\/+/, "unix:/", s); else s = "unix:" s; return s }
	c = ""
	if (match(s, /^[a-z0-9+.-]+:\/\//)) { c = substr(s, 1, RLENGTH - 3); s = substr(s, RLENGTH + 1) }
	sub(/\/.*/, "", s); sub(/^[^@]*@/, "", s)
	if (s ~ /^:/) s = "localhost" s
	if (s ~ /:[0-9]+-[0-9]+$/) { # Caddy: a range of ports
		h = s; sub(/:[0-9-]+$/, "", h); n = s; sub(/^.*:/, "", n); split(n, b, "-"); l = ""
		for (i = b[1] + 0; i <= b[2] + 0 && i < b[1] + 64; i++) l = add(l, h ":" i)
		return l
	}
	if (s ~ /:[^]]*$/ && s !~ /^[0-9a-f:]*::[0-9a-f:]*$/) return s
	# No port: HAProxy takes the one the client came to, which nobody can look up here.
	return s ":" (by == "haproxy" ? "$port" : (c ~ /^(https|wss|h2)$/ ? 443 : (c == "fcgi" ? 8000 : (c == "ajp" ? 8009 : 80))))
}
function px_join(   o, n, i, a, b, l, k, p, q, w, x) { # their sites -> server blocks like those of nginx
	for (o = 1; o <= oo; o++) {
		p = op[o]; nv++
		n = ot[o] ~ /^\(/ ? 0 : split(ot[o], a, " "); l = ""
		for (i = 1; i <= n; i++) {
			w = a[i]
			if (p == "traefik" && w ~ /@internal$/) continue
			if (p == "haproxy" || p == "traefik" || w ~ /^balancer:/) {
				sub(/^balancer:\/\//, "", w); sub(/\/.*/, "", w)
				if (p == "traefik") { sub(/@file$/, "", w); q = oq[o]; sub(/^.*@/, "", q); if (!((1, p ":" w) in up) && ((1, p ":" w "@" q) in up)) w = w "@" q }
				if (w ~ /%\[/) { l = add(l, "$" w); continue }
				k = p ":" w
				if (!((1, k) in up)) up[1, k] = ""
				l = add(l, k)
			} else l = add(l, plain(w, p))
		}
		if (p == "haproxy" && l == "" && ((1, p ":" oq[o]) in up)) l = p ":" oq[o] # a "listen" has its own servers
		vx[nv] = p == "haproxy" && split(l, b, " ") > 1 # which name goes to which backend is not known
		n = split(oz[o], a, " "); for (i = 1; i <= n; i++) l = add(l, plain(a[i], p))
		vt[nv] = l
		n = split(onm[o], a, " "); l = ""; for (i = 1; i <= n; i++) l = add(l, pname(a[i]))
		vn[nv] = l; vp[nv] = p; vq[nv] = oq[o] " (" p ")"
		n = split(ol[o], a, " "); l = ""
		for (i = 1; i <= n; i++) if (a[i] ~ /^[0-9]+$/) { l = add(l, a[i]); va[nv] = add(va[nv], where(p, a[i])) }
		vl[nv] = l; vr[nv] = oroot[o]; vc[nv] = oc[o]; vd[nv] = od[o]; vf[nv] = of[o]; vs[nv] = os[o]; vo[nv] = ob[o]; vw[nv] = ow[o]
	}
}
function where(p, port,   i, n, a, x, l) { # the addresses it has that port open on, for lack of a better word any
	l = ""
	for (i = 1; i <= nl; i++) {
		if (lp[i] != "tcp" || ln[i] != port || lc[i] != "" || (lm[i] != "" && lm[i] !~ (p == "apache" ? "apache|httpd" : p))) continue
		n = split(la[i], a, " ")
		for (x = 1; x <= n; x++) l = add(l, (a[x] ~ /:/ ? "[" a[x] "]" : a[x]) ":" port)
	}
	return l == "" ? "*:" port : l
}
function web(   a, b) { # the state of the tools that know sites
	a = state("nginx"); b = state("proxy")
	return a == "ok" || b == "ok" ? "ok" : (a == "away" ? b : a)
}
function unweb() { # why sites may be missing
	if (hidden != "") return "nginx files that could not be read: " hidden
	if (phidden != "") return "config that could not be read: " phidden
	if (!have("nginx") && state("nginx") != "away") return "the nginx tool could not say what is a site"
	if (!have("proxy") && state("proxy") != "away") return "the proxy tool could not say what is a site"
	return ""
}
function listen(proto, port, addrs, pid, name, ct, un, ws, o,   i, n, a, x) {
	i = lk[proto, port, o]
	if (!i) {
		i = lk[proto, port, o] = ++nl
		lp[i] = proto; ln[i] = port; li[i] = pid; lm[i] = name; lc[i] = ct; lu[i] = un; lw[i] = ws
	}
	n = split(addrs, a, " ")
	for (x = 1; x <= n; x++) la[i] = add(la[i], low(a[x]))
}
# --- Names and addresses
function split_hp(s,   p) { # host:port -> TH TP
	TP = ""
	if (s ~ /^\[/) { p = index(s, "]"); TH = substr(s, 2, p - 2); s = substr(s, p + 1); sub(/^:/, "", s); TP = s; return }
	if (s ~ /:[0-9]+(-[0-9]+)?$/) { TP = s; sub(/^.*:/, "", TP); sub(/:[0-9-]+$/, "", s) }
	TH = s
}
function fronts(s,   h, p, m, b) { # one address:port of a "listen" -> isfront[address, port]
	split_hp(s); h = low(TH)
	if (h !~ /^[0-9.]+$/ && h !~ /:/ && h != "localhost") h = "*" # a name: any address
	m = split(TP, b, "-")
	for (p = b[1] + 0; p <= b[m] + 0; p++) isfront[h, p ""] = 1
}
function targets(list, on,   n, a, i, s, m, b, j, def) { # -> nt, tk (net sock var none), th, tp, tv (as the config calls it)
	nt = 0
	split("", tseen)
	n = split(list, a, " ")
	for (i = 1; i <= n; i++) {
		s = a[i]
		def = s ~ /^(https|grpcs):/ ? 443 : 80
		sub(/^[a-z][a-z0-9+]*:\/\//, "", s)
		if (s ~ /^unix:/) { target("sock", s, "", s); continue }
		sub(/[\/?].*/, "", s)
		sub(/\$(request_uri|uri|document_uri).*/, "", s) # they start with a slash: the path
		if (s ~ /[${]/) { target("var", s, "", s); continue }
		j = (on, s) in up ? on : 1 # a disabled site may also mean an enabled upstream
		if ((j, s) in up) {
			m = split(up[j, s], b, " ")
			if (!m) target("none", s, "", s)
			for (j = 1; j <= m; j++) {
				if (b[j] ~ /^unix:/) { target("sock", b[j], "", s); continue }
				if (b[j] ~ /[${]/) { target("var", b[j], "", s); continue }
				split_hp(b[j]); target("net", TH, TP == "" ? 80 : TP, s)
			}
			continue
		}
		split_hp(s); target("net", TH, TP == "" ? def : TP, "")
	}
}
function target(kind, h, p, via) {
	if ((kind, h, p) in tseen) return
	tseen[kind, h, p] = 1
	nt++; tk[nt] = kind; th[nt] = tolower(h); tp[nt] = p; tv[nt] = via
}
function local_of(h) { # the address a target means, "" = another machine
	h = low(h)
	if (h == "localhost") return h
	if (h !~ /^[0-9.]+$/ && h !~ /:/ && (h in host)) h = low(host[h])
	return mine(h) ? h : ""
}
function at(h, port,   i, n, a, x, other, any) { # listener for host:port ; -1 = only on another address, 0 = none
	other = 0
	any = h ~ /:/ ? " :: * " : " 0.0.0.0 :: * " # an IPv4-only listener does not take IPv6
	for (i = 1; i <= nl; i++) {
		if (lp[i] != "tcp" || ln[i] != port) continue
		n = split(la[i], a, " ")
		for (x = 1; x <= n; x++) {
			if (index(any, " " a[x] " ") || a[x] == h) return i
			if (h == "localhost" && loop(a[x])) return i
		}
		other = -1; ELSE = la[i]
	}
	return other
}
function covers(k, name,   n, a, i, w) { # certificate k names it, or its wildcard does
	n = split(em[k], a, " ")
	for (i = 1; i <= n; i++) {
		if (a[i] == name) return 1
		if (a[i] ~ /^\*\./) { w = name; sub(/^[^.]*/, "*", w); if (w == a[i]) return 1 }
	}
	return 0
}
function cert_of(file, name,   k, a, b) {
	if (file != "") {
		for (k = 1; k <= ne; k++) if (ef[k] == file) return k
		a = file; sub(/\/[^\/]*$/, "", a)
		for (k = 1; k <= ne; k++) { b = ef[k]; sub(/\/[^\/]*$/, "", b); if (b != "" && a == b) return k }
	}
	for (k = 1; k <= ne; k++) if (covers(k, name)) return k
	return 0
}
# --- Databases and backups
function fits(type, e) { return (type == "postgres" && e ~ /^postgres/) || (type == "mysql" && e ~ /^(mysql|maria)/) || (type == "redis" && e ~ /^(redis|valkey)/) || (type == "sqlite" && e == "sqlite") }
function can_dump(e) { return e ~ /^(postgres|mysql|maria|redis|valkey|sqlite)/ }
function jobs_of(d,   k, s, c, l, i) { # -> names of the backup jobs of database d
	l = ""
	for (k = 1; k <= nj; k++) {
		if (jb[k] != "" || !fits(jt[k], de[d])) continue
		s = js[k]
		if (jt[k] == "sqlite") { if (s == dw[d]) l = join2(l, job(k)); continue }
		if (s ~ /^docker:/) { c = substr(s, 8); sub(/\/.*/, "", c); if (c == dc[d] && c != "") l = join2(l, job(k)); continue }
		if (dc[d] == "" && dp[d] == "") continue
		if (jt[k] == "redis") { if (s == "local") s = "localhost" }
		else { if (s ~ /\//) sub(/\/[^\/]*$/, "", s); else s = "localhost"; sub(/^[^@]*@/, "", s) }
		split_hp(s)
		if (TH == "") TH = "localhost"
		if (TP == "") TP = jt[k] == "postgres" ? 5432 : (jt[k] == "mysql" ? 3306 : 6379)
		if (local_of(TH) == "") continue
		if (TP == dp[d] || (dc[d] != "" && ((dc[d], TP) in pubp))) l = join2(l, job(k))
	}
	return l
}
function job(k) { return jn[k] (jr[k] == "failed" ? " (its last run failed)" : "") }
function folder_job(p,   k, l, s) {
	l = ""
	for (k = 1; k <= nj; k++) if (jt[k] == "folder" && jb[k] == "") { s = js[k]; sub(/\/$/, "", s); if (p == s || index(p "/", s "/") == 1) l = join2(l, job(k)) }
	return l
}
function live_copy(d,   j) { # a folder job copies the file while programs write to it
	j = de[d] == "sqlite" ? folder_job(dw[d]) : ""
	return j == "" ? "" : "only copied with its folder by " j ": the copy of a file in use may be damaged"
}
function db_name(d,   v) { v = dv[d]; sub(/[ -].*/, "", v); return de[d] (v == "" ? "" : " " v) }
function tree_db(x, d,   j) {
	tree(x, ds[d] == "ok" || ds[d] == "yellow" ? "g" : "d", "database " dn[d] " · " db_name(d) (ds[d] == "" ? "" : " · " ds[d]))
	if (!have("backup")) return
	j = jobs_of(d)
	if (j != "") tree(x + 1, "g", "backup job " j)
	else if (can_dump(de[d])) tree(x + 1, "y", (j = live_copy(d)) == "" ? "no backup job" : j)
	else tree(x + 1, "d", "the backup tool has no jobs for " de[d])
}
# --- Listeners
function owner(i) {
	if (lc[i] != "") return "container " lc[i]
	if (lu[i] != "") return "unit " lu[i]
	if (lw[i] != "") return "service " lw[i]
	if (lm[i] != "") return lm[i]
	return "unknown program"
}
function front(i,   n, a, x, p) { # a proxy itself: its name, and every address in a "listen"
	if (lm[i] != "" && lm[i] !~ /nginx|openresty|angie|apache|httpd|caddy|haproxy|traefik/) return 0
	n = split(la[i], a, " "); p = ln[i]
	for (x = 1; x <= n; x++) if (!loop(a[x]) && !(("*", p) in isfront) && !((a[x], p) in isfront) && !((a[x] ~ /:/ ? "::" : "0.0.0.0", p) in isfront)) return 0
	return 1
}
function reach(i,   k, a, past) { # -> RC code, RW word, RY why
	k = lp[i] "/" ln[i]
	a = " " la[i] " "
	RY = ""; MISS = 0
	gsub(/ (127\.[0-9.]*|::1)/, "", a)
	if (a ~ /^ *$/) { RC = "d"; RW = "this machine"; RY = "listens on loopback only"; return 0 }
	if (state("firewall") == "away") { RC = "g"; RW = "network"; RY = "there is no firewall here"; return 1 }
	if (!have("firewall") || fwroot) { RC = "d"; RW = "not known"; RY = "it listens on the network, and the firewall was not read"; return 0 }
	past = lc[i] != "" && fwbe !~ /^(netsh|win|pf|alf|mac)/ ? "Docker publishes a port past the rules of " fwbe : ""
	# Without a docker-proxy there is no socket, and the firewall tool lists sockets.
	if (!(k in fw) && past != "") { RC = "g"; RW = "network"; RY = past; return 1 }
	if (!(k in fw)) { RC = "d"; RW = "not known"; RY = "it listens on the network, and the firewall tool does not list it"; MISS = 1; return 0 }
	RY = fwhy[k]
	if (fw[k] == "blocked" && past != "" && RY !~ /DOCKER-USER|StrictForwardPorts/) { RC = "y"; RW = "network"; RY = past ", so its block does not hold"; return 1 }
	if (fw[k] == "blocked" || fw[k] == "local") { RC = "d"; RW = "blocked"; return 0 }
	RC = "g"; RW = "network"
	return 1
}
function tree_listener(x, i,   n, a, j, d, c, k, s) {
	s = lp[i] " " ln[i] " on " la[i]
	reach(i)
	tree(x, "g", s)
	tree(x + 1, RC, "reached from: " RW (RY == "" ? "" : ", " RY))
	c = lc[i] == "" ? 0 : cid[lc[i]]
	tree(x + 1, "g", owner(i) (c && ci[c] != "" ? " (" ci[c] ")" : (lm[i] != "" && owner(i) != lm[i] ? " (" lm[i] ")" : "")) (li[i] != "" ? ", PID " li[i] : ""))
	if (c && cj[c] != "") tree(x + 2, "d", "compose project " cj[c])
	n = split(ld[i], a, " ")
	for (j = 1; j <= n; j++) tree_db(x + 2, a[j])
	n = split(lx[i], a, " ")
	for (j = 1; j <= n; j++) { tree(x + 2, "g", "is connected to port " ln[a[j]] ", " owner(a[j])); k = split(ld[a[j]], b2, " "); if (k) tree_db(x + 3, b2[1]) }
	n = split(ly[i], a, " ")
	for (j = 1; j <= n; j++) { tree(x + 2, "d", "can reach, over a Docker network:"); tree_db(x + 3, a[j]) }
}
function dbs_behind(i,   n, a, j, s, b) {
	s = ""
	n = split(ld[i], a, " "); for (j = 1; j <= n; j++) s = join2(s, de[a[j]])
	n = split(lx[i], a, " "); for (j = 1; j <= n; j++) if (split(ld[a[j]], b, " ")) s = join2(s, de[b[1]])
	n = split(ly[i], a, " "); for (j = 1; j <= n; j++) s = join2(s, de[a[j]])
	return s
}
function dot_listener(i,   p, o, n, a, j, b) {
	if (i in dotted) return
	dotted[i] = 1
	p = "port " ln[i] "/" lp[i]; o = owner(i)
	node(p, ln[i] "/" lp[i], "ellipse"); node(o, o, lc[i] != "" ? "component" : "box"); edge(p, o)
	n = split(ld[i], a, " ")
	for (j = 1; j <= n; j++) { node("db " dn[a[j]], db_name(a[j]), "cylinder"); edge(o, "db " dn[a[j]]) }
	n = split(lx[i], a, " ")
	for (j = 1; j <= n; j++) { dot_listener(a[j]); edge(o, "port " ln[a[j]] "/" lp[a[j]]) }
	n = split(ly[i], a, " ")
	for (j = 1; j <= n; j++) { node("db " dn[a[j]], db_name(a[j]), "cylinder"); edge(o, "db " dn[a[j]], "same network") }
}
function dns_state(name,   n, a, i, h, x, f) { # -> DC code, DT text ; 1 = a finding
	DC = "d"; DT = ""
	if (!(name in asked)) return 0
	if (dns[name] == "") {
		if (name in late) { DT = "the name server did not answer in time"; return 0 }
		if (!nans) { DT = "no name could be looked up"; return 0 } # more likely no name server than no name
		DC = "y"; DT = "does not resolve"; return 1
	}
	n = split(dns[name], a, " ")
	x = 0
	for (i = 1; i <= n; i++) {
		h = low(a[i])
		if (mine(h) || (h in named)) { DC = "g"; DT = "resolves to " a[i] ", this machine" ((name in host) ? "; only by the hosts file here, others may get another address" : ""); return 0 }
		if (private(h) || (h ~ /:/ ? pub[6] : pub[4]) || hasnamed) x = 1
	}
	DT = "resolves to " a[1] (n > 1 ? " and " n - 1 " more" : "")
	if (!x) { DT = DT "; this machine has no public address to compare (MAP_ADDR)"; return 0 }
	DC = "y"; DT = DT ", not this machine"
	return 1
}
function state(t) { # ok, away (not on this machine), error (it could not look), late, none (no answer)
	if (rc[t] == 124) return "late"
	if (!said[t]) return "none"
	if (!(t in top)) return "ok"
	if (top[t] == "missing" || (top[t] == "none" && t != "ports")) return "away"
	return top[t] ~ /^(none|down|error|unreadable|pending)?$/ ? "error" : "ok"
}
function have(t) { return state(t) == "ok" }
function source(t, what, n,   v, c, note, z, h) {
	note = why[t]; z = state(t); h = t == "nginx" ? hidden : (t == "proxy" ? phidden : "")
	if (z == "late") { v = "timed out"; c = "r"; note = "it took too long (MAP_TIMEOUT)" }
	else if (z == "none") { v = "no answer"; c = "r"; note = "./cli.sh " t " --list --json gave nothing" }
	else if (z == "error") { v = "not read"; c = "r"; if (note == "") note = "the " t " tool could not look" }
	else if (z == "away") { v = "not here"; c = "d" }
	else if (t == "firewall" && fwroot) { v = "needs root"; c = "y"; note = "the rules can only be read as root, so nothing is said about who reaches a port" }
	else if (h != "") { v = "partly read"; c = "y"; unread++; note = "not readable: " h }
	else { v = "read"; c = "g"; if (note == "") note = what ": " n + 0 }
	if (c == "r") unread++
	row(3, "src", t, t, v, c, "", note)
}
function lacks(name, a, b, c,   i, t, z) { # a finding that needs tools a b c: say why it cannot be judged
	t[1] = a; t[2] = b; t[3] = c
	for (i = 1; i <= 3; i++) if (t[i] != "") {
		z = t[i] == "web" ? web() : state(t[i])
		if (t[i] == "web" && z != "ok") t[i] = state("nginx") == "away" ? "proxy" : "nginx"
		if (z == "late" || z == "none") { chk("unknown", name, "the " t[i] " tool gave no answer"); return 1 }
		if (z == "error") { chk("unknown", name, "the " t[i] " tool could not look" (why[t[i]] == "" ? "" : ": " why[t[i]])); return 1 }
		if (t[i] == "firewall" && fwroot) { chk("unknown", name, "the firewall can only be read as root"); return 1 }
	}
	for (i = 1; i <= 3; i++) if (t[i] != "" && t[i] != "firewall" && t[i] != "web" && !have(t[i])) { chk("na", name, t[i] == "proxy" ? "no nginx or other proxy here" : "no " t[i] " here"); return 1 }
	return 0
}
function unsure(name,   u) { # what may be missing although the tools it needs did answer
	u = name == "backup" ? "" : unweb()
	if (u != "") return u
	if ((name == "exposed" || name == "backup") && !have("docker") && state("docker") != "away") u = "the docker tool could not look" (why["docker"] == "" ? "" : ": " why["docker"])
	else if (name == "exposed" && unlisted != "") u = "not in the firewall tool: port " unlisted
	else if (name == "dns" && nlate) u = "the name server did not answer for " nlate " of the names"
	return u
}
END {
	n = split(tolower(addr), a, " "); for (i = 1; i <= n; i++) { named[low(a[i])] = 1; hasnamed = 1 }
	n = split(direct, a, " "); for (i = 1; i <= n; i++) isdirect[a[i]] = 1
	if (fwroot) split("", fw) # the firewall tool then says "off" of every port
	if (said["proxy"]) { top["proxy"] = np ? "ok" : "missing"; if (!np) why["proxy"] = "no Apache, Caddy, HAProxy or Traefik here" }
	noweb = unweb() != ""

	# Published ports: "127.0.0.1:8080->80/tcp, [::]:5000-5002->5000-5002/tcp"
	for (c = 1; c <= nc; c++) {
		n = split(cp[c], a, /, */)
		for (i = 1; i <= n; i++) {
			if (!(m = index(a[i], "->"))) continue
			s = substr(a[i], 1, m - 1); pr = a[i]; sub(/^.*\//, "", pr)
			q = s; sub(/^.*:/, "", q); h = s
			if (!sub(/:[0-9-]+$/, "", h)) h = "0.0.0.0"
			m = split(q, b, "-")
			lo = b[1] + 0; hi = (m > 1 ? b[2] : b[1]) + 0
			if (hi - lo > 2000) hi = lo + 2000
			for (p = lo; p <= hi; p++) {
				pubp[cn[c], p] = 1; hit = 0
				for (x = 1; x <= nl; x++) if (lp[x] == pr && ln[x] == p) {
					if (lc[x] == cn[c]) hit = 1
					else if (lc[x] == "" && (lm[x] == "" || lm[x] ~ /docker|wslrelay|vpnkit|rootless|slirp|pasta|conmon/)) { lc[x] = cn[c]; lu[x] = lw[x] = ""; hit = 1 }
				}
				if (!hit) listen(pr, p, h, "", "", cn[c], "", "", "c" cn[c])
			}
		}
	}
	for (i = 1; i <= nl; i++) if (lc[i] == "" && lu[i] == "" && lw[i] == "" && li[i] != "" && (li[i] in unit)) lu[i] = unit[li[i]]

	# Databases: their container, or their port here
	for (d = 1; d <= nd; d++) {
		if (dw[d] ~ /^docker:/) { dc[d] = substr(dw[d], 8); cdb[dc[d]] = add(cdb[dc[d]], d); dl[d] = 1; continue }
		if (de[d] == "sqlite") { dl[d] = 1; continue }
		split_hp(dw[d])
		if (TP == "") TP = de[d] ~ /^postgres/ ? 5432 : (de[d] ~ /^(mysql|maria)/ ? 3306 : (de[d] ~ /^(redis|valkey)/ ? 6379 : ""))
		h = TH == "" || TH ~ /^\// ? "localhost" : local_of(TH)
		if (h == "") continue
		dp[d] = TP; dl[d] = 1
		if (TP != "" && (i = at(h, TP)) > 0) { pdb[i] = add(pdb[i], d); if (lc[i] != "") dc[d] = lc[i] }
	}
	for (i = 1; i <= nl; i++) {
		if (lc[i] != "" && (lc[i] in cdb)) ld[i] = cdb[lc[i]]
		else if (i in pdb) ld[i] = pdb[i]
	}
	# What a program is connected to, what a container shares a network with
	for (i = 1; i <= nl; i++) {
		if (li[i] != "" && lc[i] == "" && (li[i] in conn)) {
			n = split(conn[li[i]], a, " ")
			for (x = 1; x <= n; x++) for (j = 1; j <= nl; j++) if (j != i && lp[j] == "tcp" && ln[j] == a[x] && li[j] != li[i] && (ld[j] != "" || lc[j] != "" || lu[j] != "")) lx[i] = add(lx[i], j)
		}
		if (lc[i] == "" || ld[i] != "" || !(c = cid[lc[i]])) continue
		n = split(cw[c], a, /[, ]+/)
		for (x = 1; x <= n; x++) {
			if (a[x] ~ /^(bridge|host|none)?$/) continue
			for (k = 1; k <= nc; k++) if (k != c && cr[k] && index("," cw[k] ",", "," a[x] ",") && (cn[k] in cdb)) { m = split(cdb[cn[k]], b, " "); for (j = 1; j <= m; j++) ly[i] = add(ly[i], b[j]) }
		}
	}

	# SITES: one row per name and proxy, over all its server blocks
	px_join()
	for (v = 1; v <= nv; v++) {
		m = vx[v] ? 0 : split(tolower(vn[v]), b, " "); n = 0
		for (i = 1; i <= m; i++) if (b[i] != "_") a[++n] = b[i]
		noname = !n
		if (noname) { q = vf[v]; sub(/^.*\//, "", q); n = 1; a[1] = vp[v] == "" ? "any name (" q ":" vl[v] ")" : vq[v] }
		for (i = 1; i <= n; i++) {
			s = a[i]
			if (!((vp[v], s) in sid)) { sid[vp[v], s] = ++ns; sn[ns] = s; sp[ns] = vp[v]; su[ns] = noname }
			x = sid[vp[v], s]
			if (!vo[v]) sw[x] = vw[v]
			if (vx[v]) { m = split(vn[v], b, " "); for (j = 1; j <= m; j++) sh[x] = add(sh[x], b[j]) }
			if (vo[v] && !so[x]) { so[x] = 1; sl[x] = st[x] = sr[x] = sc[x] = sf[x] = sd[x] = ""; sv[x] = 0 }
			if (!vo[v] && so[x]) continue
			m = split(vl[v], b, " "); for (j = 1; j <= m; j++) sl[x] = add(sl[x], b[j])
			m = split(vt[v], b, " "); for (j = 1; j <= m; j++) st[x] = add(st[x], b[j])
			m = split(vr[v], b, " "); for (j = 1; j <= m; j++) sr[x] = add(sr[x], b[j])
			if (vs[v]) sv[x] = 1
			m = split(vc[v], b, " "); for (j = 1; j <= m; j++) sc[x] = add(sc[x], b[j])
			if (vo[v]) { m = split(va[v], b, " "); for (j = 1; j <= m; j++) { split_hp(b[j]); if (!loop(low(TH))) outer[x, TP] = 1 } }
			if (sd[x] == "") sd[x] = vd[v]
			sf[x] = add(sf[x], vf[v])
		}
		if (vo[v]) { m = split(va[v], b, " "); for (j = 1; j <= m; j++) fronts(b[j]) }
	}
	judge = have("ports")
	node("network", "network", "doublecircle")
	for (x = 1; x <= ns; x++) {
		s = sn[x]; site = su[x] ? "" : s
		px = sp[x] == "" ? "nginx" : sp[x]; tool = sp[x] == "" ? "nginx" : "proxy:" sp[x]
		TREE = ""; to = ends = ""; good = bad = away = 0; code = "g"; word = ""
		id = "site " s (sp[x] == "" || su[x] ? "" : " (" sp[x] ")")
		off = sw[x] == "" ? "disabled" : sw[x]
		tree(0, so[x] ? "g" : "d", s (so[x] ? "" : " (" off ")"))
		if (site != "" && (site in host)) tree(1, "d", "hosts file: " host[site])
		isdns = 0
		nh = split(so[x] ? (site == "" ? sh[x] : site) : "", hn, " ")
		for (i = 1; i <= nh; i++) {
			j = dns_state(hn[i])
			if (j) { dh[++isdns] = hn[i]; dx[isdns] = DT }
			if (site == "") DT = hn[i] (DT == "" ? "" : ": " DT)
			if (DT != "") tree(1, DC, DT)
		}
		m = split(sf[x], b, " ")
		tree(1, so[x] ? "g" : "d", px (m > 1 ? ", " m " files, first " : (m ? ", " : "")) b[1])
		n = split(sl[x], a, " ")
		for (i = 1; i <= n; i++) {
			k = "tcp/" a[i]
			j = so[x] && a[i] !~ /^unix:/ && !((x, a[i]) in outer) # on loopback only
			if (j) tree(2, "d", "port " a[i] ": this machine only")
			else tree(2, (k in fw) && fw[k] == "blocked" && so[x] ? "y" : "d", "port " a[i] ((k in fw) ? ": " fw[k] ", " fwhy[k] : ""))
			if (so[x] && (x, a[i]) in outer) edge("network", id, ":" a[i])
		}
		if (so[x]) node(id, s, "house")
		if (sv[x]) {
			m = split(sc[x], b, " "); if (!m) m = 1
			for (j = 1; j <= m; j++) {
				k = have("ssl") && !(px == "caddy" && b[j] == "") ? cert_of(b[j], site) : 0
				if (!k && site == "" && have("ssl")) for (i = 1; i <= nh && !k; i++) k = cert_of("", hn[i])
				if (!k && so[x] && site == "" && px ~ /haproxy|traefik/) blind = s
				if (k) {
					if (so[x]) used[k] = 1
					tree(1, ed[k] == "" ? "d" : (ed[k] + 0 < 8 ? "r" : (ed[k] + 0 < 22 ? "y" : "g")), "certificate " en[k] (ed[k] == "" ? "" : ", " ed[k] " days left"))
				} else if (px == "caddy" && b[j] == "") tree(1, "g", "certificate: Caddy gets and renews it itself")
				else tree(1, "d", "certificate " (b[j] == "" ? (px == "traefik" ? "chosen by traefik" : "of the whole " px) : b[j]) ", not one of the ssl tool")
			}
		}
		targets(st[x], so[x] + 0)
		nbad = 0
		for (i = 1; i <= nt; i++) {
			via = tv[i] != "" && tv[i] != th[i] ? tv[i] " → " : ""
			if (tk[i] != "net") {
				tree(1, "d", "→ " th[i] (tk[i] == "sock" ? ", a socket: not checked" : (tk[i] == "none" ? ", an upstream without a server in use: not checked" : ", decided per request: not checked")))
				to = join2(to, th[i]); away++; if (ends == "") ends = tk[i] == "sock" ? "a socket" : "not known"; continue
			}
			t = (th[i] ~ /:/ ? "[" th[i] "]" : th[i]) ":" tp[i]
			to = join2(to, t)
			h = local_of(th[i])
			if (h == "") {
				tree(1, "d", "→ " via t ", another machine or a container: not checked")
				away++; if (ends == "") ends = "another machine"
				if (so[x]) { node("far " t, t, "box3d"); edge(id, "far " t) }
				continue
			}
			if (!judge) { tree(1, "d", "→ " via t ", listeners not read"); away++; continue }
			l = at(h, tp[i])
			if (l > 0) {
				good++
				tree(1, "g", "→ " via t)
				tree_listener(2, l)
				w = owner(l); q = dbs_behind(l)
				if (index(", " ends ",", ", " w ",") == 0) ends = join2(ends, w)
				if (q != "") ends = ends " → " q
				if (so[x]) { behind[l] = join2(behind[l], s); dot_listener(l); edge(id, "port " ln[l] "/" lp[l]) }
				continue
			}
			tree(1, so[x] ? "r" : "d", "→ " via t ", nobody listens there" (l < 0 ? " (only on " ELSE ")" : ""))
			if (so[x]) {
				bad++; nbad++; dead[nbad] = t; deadw[nbad] = l < 0 ? "nobody listens on " t ", only on " ELSE : "nobody listens on " t
				node("dead " t, t, "octagon", "red"); edge(id, "dead " t, "", "red")
			}
		}
		n = split(sr[x], a, " ")
		for (i = 1; i <= n; i++) {
			q = have("backup") ? folder_job(a[i]) : ""
			tree(1, "g", "files in " a[i])
			if (q != "") tree(2, "g", "backup job " q)
		}
		if (sd[x] != "" ) tree(1, "d", "redirects to " sd[x])
		if (!so[x]) { word = off; code = off ~ /^(error|broken)$/ ? "r" : "d" }
		else if (bad) { word = good + away ? good + away " of " nt " up" : "broken"; code = "r" }
		else if (good) word = "ok"
		else if (away) { word = "not checked"; code = "d" }
		else if (sr[x] != "") { word = "files"; to = sr[x] }
		else if (sd[x] != "") { word = "redirect"; to = sd[x] }
		else word = "answers itself"
		if (code == "g" && isdns) code = "y"
		row(0, "site", s, tool, word, code, clean(to) "¦" clean(ends) TREE, isdns ? (site == "" ? dh[1] ": " : "") dx[1] : "")
		for (i = 1; i <= nbad; i++) { fk[++nk] = "up"; fn[nk] = s; fv[nk] = dead[i]; fx[nk] = deadw[i]; ft[nk] = TREE; fo[nk] = tool }
		for (i = 1; i <= isdns; i++) if (!(dh[i] in dnsed)) { z = dh[i]; dnsed[z] = 1; fk[++nk] = "dns"; fn[nk] = z; fv[nk] = dns[z] == "" ? "no address" : dns[z]; fx[nk] = dx[i]; ft[nk] = TREE; fo[nk] = "hosts" }
	}

	# PORTS, by number (those only docker knows came last)
	for (i = 1; i <= nl; i++) {
		for (j = i - 1; j > 0 && ln[ord[j]] + 0 > ln[i] + 0; j--) ord[j + 1] = ord[j]
		ord[j + 1] = i
	}
	for (z = 1; z <= nl; z++) {
		i = ord[z]
		TREE = ""
		open = reach(i); miss = MISS
		w = RW; code = RC; why1 = RY
		serves = ""
		if (behind[i] != "") serves = behind[i]
		else if (lp[i] == "tcp" && lm[i] != "" && front(i)) serves = "the sites"
		q = dbs_behind(i); if (q != "") serves = serves (serves == "" ? "" : " · ") q
		note = ""
		if (open && behind[i] != "") { code = "y"; note = "also reached without the proxy" }
		tree_listener(0, i)
		if (behind[i] != "") tree(1, "g", "serves " behind[i])
		if (note != "") tree(1, "y", note)
		o = lc[i] != "" ? "docker" : (lu[i] != "" || lw[i] != "" ? "services" : "ports")
		row(1, "port", ln[i] "/" lp[i], o, w, code, clean(owner(i)) "¦" clean(serves) TREE, note)
		if (ld[i] != "" || behind[i] != "" || (open && lp[i] == "tcp")) dot_listener(i)
		if (!open && !miss) continue
		if (open && (lp[i] == "tcp" || ld[i] != "")) edge("network", "port " ln[i] "/" lp[i], "", ld[i] != "" ? "red" : "")
		if (lp[i] != "tcp" || behind[i] != "" || (ln[i] in isdirect) || front(i) || lm[i] ~ /^sshd/) continue
		if (noweb && ld[i] == "") continue # it may be a site in what was not read
		if (miss) { unlisted = add(unlisted, ln[i]); continue }
		q = owner(i) (ld[i] != "" ? " db" : "")
		if (owner(i) == "unknown program") q = q " " ln[i] # without root: not one program
		if (q in ef1) { p = ef1[q]; fm[p] = fm[p] ", " ln[i]; ft[p] = ft[p] TREE; continue } # one program, one finding
		ef1[q] = ++nk
		fk[nk] = "expo"; fn[nk] = ln[i] "/tcp"; fv[nk] = owner(i); ft[nk] = TREE; fo[nk] = "firewall"
		fx[nk] = (ld[i] != "" ? "a database, " : "") "reached from the network with nothing in front"
		fc[nk] = ld[i] != "" ? "r" : "y"
	}

	# ORPHANS
	for (g = 1; g <= 5; g++) {
		c = substr("up   expo cert backudns  ", g * 5 - 4, 5); sub(/ +$/, "", c)
		if (g == 1) { name = "upstream"; skip = lacks(name, "web", "ports"); head = "NOBODY LISTENS BEHIND THE SITE" }
		else if (g == 2) { name = "exposed"; skip = lacks(name, "ports", "firewall"); head = "REACHED FROM THE NETWORK, NOTHING IN FRONT" }
		else if (g == 3) { name = "certificate"; skip = lacks(name, "ssl", "web"); head = "CERTIFICATE NO SITE USES"
			if (!skip && unsure(name) != "") { skip = 1; chk("unknown", name, unsure(name)) }
			else if (!skip && blind != "") { skip = 1; chk("na", name, "the certificate of " blind " is not one the ssl tool knows, so none can be called unused") } }
		else if (g == 4) { name = "backup"; skip = lacks(name, "db", "backup"); head = "DATABASE WITHOUT A BACKUP JOB" }
		else { name = "dns"; skip = lacks(name, "web"); head = "NAME THAT LEADS ELSEWHERE" }
		if (skip) continue
		headed = 0
		for (i = 1; i <= nk; i++) if (fk[i] == c) {
			if (!headed++) row(2, "group", head, "", "", "h")
			TREE = "¦" ft[i]
			find(c, fn[i], fo[i], fv[i], c == "up" ? "r" : (c == "expo" ? fc[i] : "y"), fx[i] (fm[i] == "" ? "" : ", also ports " substr(fm[i], 3)), name)
		}
		if (c == "cert") for (k = 1; k <= ne; k++) {
			if (used[k]) continue
			if (!headed++) row(2, "group", head, "", "", "h")
			TREE = ""; tree(0, "y", "certificate " en[k]); tree(1, "d", "for " em[k]); if (ed[k] != "") tree(1, "d", ed[k] " days left"); tree(1, "d", "a program that is no proxy may use it")
			TREE = "¦" TREE
			find("cert", en[k], "ssl", ed[k] == "" ? "unused" : ed[k] " days left", "y", "no site uses it", name)
		}
		if (c == "backu") for (d = 1; d <= nd; d++) {
			if (!dl[d] || !can_dump(de[d]) || jobs_of(d) != "") continue
			if (!headed++) row(2, "group", head, "", "", "h")
			TREE = ""; tree_db(0, d); if (dc[d] != "") tree(1, "d", "container " dc[d]); TREE = "¦" TREE
			find("backup", dn[d], "backup", db_name(d), "y", (w = live_copy(d)) == "" ? "no job of the backup tool saves it" : w, name)
		}
		if (c == "dns" && !nask) chk("na", name, "no name was looked up")
		else if (c == "dns" && !nans) chk("unknown", name, "no name could be looked up")
		else if ((w = unsure(name)) != "") chk("unknown", name, w)
		else if (!nf[name]) chk("ok", name, "nothing found")
	}
	source("nginx", "server blocks and files", rows["nginx"])
	source("proxy", "sites of Apache, Caddy, HAProxy and Traefik", oo)
	source("ports", "sockets and connections", rows["ports"])
	source("docker", "containers", nc)
	source("services", "services and timers", rows["services"])
	source("db", "databases", nd)
	source("ssl", "certificates", ne)
	source("hosts", "lines", rows["hosts"])
	source("firewall", "rules and ports", rows["firewall"])
	source("backup", "jobs", nj)
	if (!total) row(2, "none", unread ? "Nothing found so far" : "Nothing found", "", "", unread ? "y" : "g", "", unread ? "not every tool answered: see SOURCES" : "see SOURCES for what was read")
	print "F|found|" total + 0
	print "F|unread|" unread + 0
}
'

domains() { # dir -> the names of the enabled sites that can be looked up
	local f
	local -a in=()
	for f in "$1/nginx.json" "$1/proxy.json"; do [[ -s $f ]] && in+=("$f"); done
	((${#in[@]})) || return 0
	LC_ALL=C awk "$UT_ROWS_AWK$PROXY_AWK"'
	ut_row($0) != 1 { next }
	UTB == "proxies" { prun[J["name"]] = J["run"] }
	(UTB == "servers" && J["state"] == "enabled") || (UTT == "proxy" && UTB == "sites" && pon()) {
		n = split(tolower(J["names"]), a, " ")
		for (i = 1; i <= n; i++) if (UTT == "proxy") a[i] = pname(a[i])
		for (i = 1; i <= n; i++) if (a[i] ~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/ && a[i] !~ /^[0-9.]+$/ && !s[a[i]]++) print a[i]
	}' "${in[@]}"
}

ask_dns() { # name file
	NT_RES=""
	nt_resolve "$1"
	printf '@dns\t%s\t%s\n' "$1" "$NT_RES" >"$2"
}

read_tools() { # dir : NAME.json of every tool, and "meta"
	local t d=$1 n i
	if [[ -n $FX ]]; then
		for t in "${SOURCES[@]}"; do [[ -r $FX/$t.json ]] && cp -- "$FX/$t.json" "$d/$t.json"; done
		for t in rc addrs dns; do [[ -r $FX/$t ]] && cat -- "$FX/$t"; done >"$d/meta"
		return 0
	fi
	for t in "${SOURCES[@]}"; do ut_cap "$d" "$t.json" "$MAP_TIMEOUT" bash "$ROOT_DIR/tools/$t/run.sh" --list --json; done
	nt_addrs >"$d/own"
	wait
	for t in "${SOURCES[@]}"; do
		ut_rc "$d" "$t.json"
		printf '@src\t%s\t%s\n' "$t" "$RCN"
	done >"$d/meta"
	while IFS= read -r t; do [[ -n $t ]] && printf '@own\t%s\n' "$t"; done <"$d/own" >>"$d/meta"
	[[ ${MAP_DNS:-1} != 0 ]] || return 0
	i=0
	while IFS= read -r n; do
		i=$((i + 1))
		{ ut_tmo 8 ask_dns "$n" "$d/dns.$i" || printf '@dns\t%s\t\tlate\n' "$n" >"$d/dns.$i"; } </dev/null >/dev/null 2>&1 &
		((i % 16)) || wait
	done < <(domains "$d")
	wait
	((i)) && cat "$d"/dns.* >>"$d/meta"
	return 0
}

scan_job() { # -> scan lines on stdout
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} ]] || return 1
	local t
	local -a files=()
	TD=$(mktemp -d "${TMPDIR:-/tmp}/map.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$TD'" EXIT
	trap 'exit 130' INT TERM HUP
	read_tools "$TD"
	for t in "${SOURCES[@]}"; do [[ -s $TD/$t.json ]] && files+=("$TD/$t.json"); done
	LC_ALL=C awk -v addr="${MAP_ADDR//\\/}" -v direct="${MAP_DIRECT//\\/}" "$UT_ROWS_AWK$PROXY_AWK$MAP_AWK" "$TD/meta" ${files[@]+"${files[@]}"} || return 1
	rm -rf -- "$TD"
	return 0
}

scan_apply() { # stdin: scan_job output
	local l rows=""
	DOT=""
	while IFS= read -r l; do
		if [[ $l == G\|* ]]; then DOT+="	${l#G|}"$'\n'; else rows+=$l$'\n'; fi
	done
	rw_apply <<<"$rows"
}

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	JOB=scan
	BUSY_MSG="asking the other tools…"
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job && return 0
	JOB=""
	toast "could not start the scan (no temporary folder)" "$RE"
}

job_collect() { # apply a finished scan; 0 when the screen changed
	bg_busy || return 1
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	if ((rc == 0)) && scan_apply <"$BG_OUT"; then
		build_list
		[[ -n $SCAN_MSG ]] && toast "$SCAN_MSG" "$GR"
	else
		LOADED=1
		build_list
		toast "could not read this machine — press r to retry" "$RE"
	fi
	return 0
}

# --- Rows ---------------------------------------------------------------------
sheet_columns() {
	case $SHEET in
	0) COLH=(DOMAIN STATE "" TARGET:24 "ENDS AT:44") ;;
	1) COLH=(PORT "REACHED FROM" "" "PROGRAM:26" "SERVES:40") ;;
	2) COLH=(WHAT FOUND "" WHY:60) ;;
	*) COLH=(TOOL ANSWER "" NOTE:60) ;;
	esac
}
row_cols() { # item index -> ROWC
	local a b
	case ${Y_KIND[$1]} in
	site | port)
		a=${Y_X[$1]%%¦*} b=${Y_X[$1]#*¦}
		ROWC=("$a" "${b%%¦*}")
		;;
	*) if ((SHEET < 2)); then ROWC=("" ""); else ROWC=("${Y_NOTE[$1]}"); fi ;;
	esac
}

build_list() { rw_list; }

tree_of() { # item index -> TL, the tree lines "depth code text" ; 1 = it has none
	local x=${Y_X[$1]}
	TL=()
	[[ $x == *¦*¦* ]] || return 1
	x=${x#*¦}
	x=${x#*¦}
	while [[ -n $x ]]; do
		[[ -n ${x%%¦*} ]] && TL+=("${x%%¦*}")
		[[ $x == *¦* ]] || break
		x=${x#*¦}
	done
	((${#TL[@]}))
}

show_tree() { # item index : the whole chain as text
	local l p
	tree_of "$1" || return 0
	for l in "${TL[@]}"; do
		printf -v p '%*s' $((${l:0:1} * 3)) ""
		((${l:0:1})) && p="${p%   }└─ "
		printf '%s%s\n' "$p" "${l:2}"
	done
}

prim_label() {
	PRIM=""
	sel_gi || return 0
	case ${Y_KIND[$GI]} in src) PRIM="open the tool" ;; none | group) ;; *) PRIM="the whole chain" ;; esac
}

build_details() { # [visible rows]
	local i l p n
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head reading
			dl_wrap "$DI" "asking the other tools: nginx, proxy, ports, docker, services, db, ssl, hosts, firewall, backup…"
		elif [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		elif ((SHEET == 0)); then
			det_head "no sites"
			dl_wrap "$TX" "Neither nginx nor another proxy has sites here. PORTS shows what listens on this machine."
		else
			det_head "nothing here"
			dl_wrap "$TX" "Nothing was found for this sheet. SOURCES says what was read."
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]}"
	[[ -n ${Y_VAL[$i]} ]] && det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
	if tree_of "$i"; then
		det_sub "chain"
		for l in "${TL[@]}"; do
			code_color "${l:1:1}"
			[[ ${l:1:1} == [gd] ]] && CC=$TX
			[[ ${l:1:1} == d ]] && CC=$DI
			n=$((${l:0:1} * 2))
			printf -v p '%*s' "$n" ""
			((n)) && p="${p%  }└ "
			DET_W=$((DET_W - n))
			n=${#DL[@]}
			dl_wrap "$CC" "${l:2}"
			DET_W=$((DET_W + ${#p}))
			for (( ; n < ${#DL[@]}; n++)); do
				DL[n]="$DI$p$R${DL[$n]}"
				p=${p//└/ }
			done
		done
	fi
	cta_mark
	prim_label
	[[ -n $PRIM ]] && dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	if [[ -n ${Y_ARG[$i]} ]]; then dl_keys "O|open ${Y_ARG[$i]%%:*}" "x|Graphviz"; else dl_keys "x|Graphviz"; fi
	det_trim "${1:-0}"
}

sheet_keys() { KK=("O|its tool" "x|Graphviz"); }

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} look at it  ${R}${RE}●${R}${DI} broken${R}"
	ST_P="  ● fine  ● look at it  ● broken"
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }

header_right2() { # cols -> H2 / H2P
	local c=$DI
	if ((! LOADED)); then
		H2P=reading
	elif [[ -n $F_unread ]] && ((F_unread)); then
		H2P="$F_unread not read" c=$RE
	elif [[ -n $F_found ]] && ((F_found)); then
		H2P="$F_found to look at" c=$YE
	else H2P="all wired up"; fi
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="asking the other tools…"
	elif ((SHEET == 0)); then
		EMSG="no sites here"
	else EMSG="nothing here"; fi
}

on_return() { start_scan; }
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
		"${B}← →${R}${DI} / ${R}${B}1-4${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      the whole chain of the row"
		"${B}/${R}              search · ${B}r${R} read again"
		""
		"${A}go there${R}       ${B}O${R} open the tool the row belongs to"
		"${A}take along${R}     ${B}x${R} the map as Graphviz text"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		""
	)
	help_box
}

# --- Actions ------------------------------------------------------------------
dot_out() {
	printf 'digraph machine {\n\trankdir=LR;\n\tnode [fontname="monospace"];\n%s}\n' "$DOT"
}

show_dot() {
	if [[ -z $DOT ]]; then
		toast "nothing was read yet" "$YE"
		return
	fi
	term_open "Graphviz (./cli.sh map --dot)"
	page dot_out
	term_close
}

jump_to() { # item index -> JT, the tool, and JQ, the row to open there
	local c=${Y_X[$1]%%¦*}
	JT=${Y_ARG[$1]%%:*} JQ=""
	# The proxy tool has one proxy on screen; this says which.
	[[ ${Y_ARG[$1]} == proxy:* ]] && export PROXY_BACKEND=${Y_ARG[$1]#*:}
	case ${Y_KIND[$1]} in
	site | up)
		JQ=${Y_KEY[$1]#any name (}
		if [[ $JQ != "${Y_KEY[$1]}" ]]; then JQ=${JQ%%:*}; else JQ=${JQ% (*)}; fi
		;;
	cert | dns) JQ=${Y_KEY[$1]} ;;
	port | expo)
		JQ=${Y_KEY[$1]%/*}
		case $JT in docker) JQ=${c#container } ;; services) JQ=${c#* } JQ=${JQ%.service} ;; esac
		;;
	esac
}

activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	if [[ ${Y_KIND[$GI]} == src ]]; then
		sheet_open_tool "${Y_ARG[$GI]}"
	elif tree_of "$GI"; then
		term_open "${Y_KEY[$GI]}"
		page show_tree "$GI"
		term_close
	else toast "nothing to open here"; fi
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:O) sheet_jump "opens the tool a row belongs to" ;;
	KEY:x) show_dot ;;
	KEY:r) action_busy || start_scan "read again" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'map: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	bg_dir || return 1
	trap bg_cleanup EXIT
	# In the background: the shell runs a trap only when a foreground command is
	# over, and the tools would go on without it for up to MAP_TIMEOUT seconds.
	trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 143' INT TERM HUP
	(scan_job) >"$BG_DIR/scan" &
	wait $!
	trap - INT TERM HUP
	scan_apply <"$BG_DIR/scan"
	[[ -n $F_unread ]]
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	need_libs --check || return 3
	ck_begin map "$@" || return "$CK_RC"
	scan_now || ck_add unknown - "the other tools could not be read"
	rw_check
	ck_end
}

print_json() { # --list --json
	local i l rc=0
	need_libs --json || return 1
	scan_now || rc=1
	js_open map
	js_val found# "$F_found" not_read# "$F_unread"
	js_table sites
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == site ]] || continue
		SHEET=0 row_cols "$i"
		js_row domain "${Y_KEY[$i]}" proxy "${Y_ARG[$i]#proxy:}" state "${Y_VAL[$i]}" target "${ROWC[0]}" ends_at "${ROWC[1]}" note "${Y_NOTE[$i]}"
	done
	js_table ports
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == port ]] || continue
		row_cols "$i"
		js_row port# "${Y_KEY[$i]%/*}" proto "${Y_KEY[$i]#*/}" reached_from "${Y_VAL[$i]}" program "${ROWC[0]}" serves "${ROWC[1]}" note "${Y_NOTE[$i]}"
	done
	js_table orphans
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 2 && ${Y_KIND[$i]} != group && ${Y_KIND[$i]} != none ]] || continue
		js_row kind "${Y_KIND[$i]}" name "${Y_KEY[$i]}" found "${Y_VAL[$i]}" why "${Y_NOTE[$i]}"
	done
	js_table sources
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == src ]] && js_row tool "${Y_KEY[$i]}" answer "${Y_VAL[$i]}" note "${Y_NOTE[$i]}"
	done
	js_table chains # the tree of every site, line by line
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == site ]] && tree_of "$i" || continue
		for l in "${TL[@]}"; do js_row domain "${Y_KEY[$i]}" proxy "${Y_ARG[$i]#proxy:}" depth# "${l:0:1}" text "${l:2}"; done
	done
	js_close
	return $rc
}

print_plain() {
	local i
	need_libs --list || return 1
	printf '\n  %s %s\n' "MAP" "$TOOLBOX_VERSION"
	scan_now || {
		printf '\n  the other tools could not be read\n\n'
		return 1
	}
	printf '\n  SITES\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == site ]] || continue
		printf '\n'
		show_tree "$i" | while IFS= read -r l; do printf '  %s\n' "$l"; done
	done
	((CNT[0])) || printf '  none\n'
	printf '\n  PORTS\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_KIND[$i]} == port ]] || continue
		row_cols "$i"
		printf '  %-11s %-14s %-32s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${ROWC[0]}" "${ROWC[1]}${Y_NOTE[$i]:+ (${Y_NOTE[$i]})}"
	done
	printf '\n  ORPHANS\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 2 ]] || continue
		if [[ ${Y_KIND[$i]} == group ]]; then printf '  -- %s\n' "${Y_KEY[$i]}"; else printf '  %-28s %-32s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}"; fi
	done
	printf '\n  SOURCES\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_KIND[$i]} == src ]] && printf '  %-11s %-14s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}"; done
	printf '\n  %s\n\n' "Run ./cli.sh map in a terminal for the interactive UI."
}

usage() { # header lines 5-20 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 20)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_NT_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} ]]; then
		printf 'map: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'map: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="MAP"
	TUI_DWG="MAP-038"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os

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
	--dot)
		need_libs --dot || exit 1
		scan_now || {
			echo "map: the other tools could not be read" >&2
			exit 1
		}
		dot_out
		exit 0
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli map "$@"
			exit $?
		fi
		printf 'map: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
