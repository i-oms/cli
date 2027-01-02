#!/usr/bin/env bash
# ============================================================================
#  NGINX MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Sites, config files, logs and the nginx service from one screen.
#  Sheets 01 sites  02 config  03 logs  04 server (service, caches)  05 upstreams
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: edit · open log · run the server row
#         t site on/off · service start/stop · server of an upstream down/up
#         e edit  v view  L logs  x empty a log file
#         i new site  I import your config file  C copy  n rename  d remove
#         A HTTPS with a certificate  P ask the site here  D changes  U restore
#         S settings of a site  M maintenance  V requests (access log)  c cache
#         R test + reload  T config test  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    NGINX_BIN, NGINX_CONF override the detected binary and nginx.conf;
#         NGX_SCAN_MB: read at most that much of an access log (20)
#  Needs  nginx; sudo for system installs. Every config change is backed up and
#         tested (nginx -t), and taken back when the test fails.
#  Config settings.conf, backups/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Nginx Manager needs bash."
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

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# shellcheck source=../../lib/dates.sh
[[ -r ${SCRIPT_DIR}/../../lib/dates.sh ]] && . "${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/files.sh
[[ -r ${SCRIPT_DIR}/../../lib/files.sh ]] && . "${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/access.sh
[[ -r ${SCRIPT_DIR}/../../lib/access.sh ]] && . "${SCRIPT_DIR}/../../lib/access.sh"
BACKUPS=${NGINX_BACKUPS:-"${SCRIPT_DIR}/backups"} # one folder per file (back_dir), history.log
# shellcheck disable=SC2034
WF_DIR=$BACKUPS # lib/files.sh
SSL_W=${SSL_WARN:-} SSL_C=${SSL_CRIT:-} # days, as in the ssl tool
[[ $SSL_W =~ ^[1-9][0-9]{0,3}$ ]] || SSL_W=21
[[ $SSL_C =~ ^[1-9][0-9]{0,3}$ ]] || SSL_C=7

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 sites  1 config  2 logs  3 server  4 upstreams
SHEET=0
SEL_MEM=(0 0 0 0 0)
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
TUI_NAME="Nginx Manager"
SUBTITLE="sites, config, logs, service, upstreams"
SHEET_FULL=(SITES CONFIG LOGS SERVER UPSTREAMS)
SHEET_ABBR=(SITE CONF LOGS SRV UPS)
SHEET_COUNTED=(1 1 1 0 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="edit"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

NGX=pending # pending | ok | missing
NGX_ERR=""
LOADED=0
JOB="" # scan | act | traffic | stat
IDLE_EVERY=1 # ticks: the requests of LOGS, the numbers of Live status (sheet_idle)
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)

# What the scan found (scan_apply)
NGINX_BIN=${NGINX_BIN:-}
NVER=""    # 1.27.3
CONF=""    # /etc/nginx/nginx.conf
CD=""      # /etc/nginx
PREFIX=""  # --prefix
PIDF=""    # pid file
SVC=direct # systemd | openrc | brew | windows | direct
RUNNING="" # running | stopped | ""(unknown)
NPID=""
TEST="" # ok | failed | no access | "" (not run)
TEST_MSG=""
DCONF=""  # the config file nginx was built with
ERRLOG="" # the error log of the main config
LAYOUT=""   # sites-available | conf.d | http.d | servers | main
SITE_DIR="" # where `i` writes a new site

S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
S_SET=() S_MNT=() # the marker lines of our own blocks: settings, maintenance
C_KIND=() C_PATH=() C_NAME=() C_KB=()
G_KIND=() G_PATH=() G_KB=()
V_BASE=("Service" "Reload" "Config test" "Full config" "Version & modules" "Lint" "Live status")
V_ROWS=("${V_BASE[@]}")                                  # then one per cache
O_ZONE=() O_PATH=() O_KB=()                              # the caches
B_UP=() B_ADDR=() B_OPTS=() B_FILE=() B_LINE=() B_CTX=() # servers of the upstreams, and ("" = no upstream) direct targets
B_DOWN=() B_ANS=()
Y_URL="" Y_HOST="" # the status page
NGX_SMOD=0 NGX_SDIR="" NGX_SHAS=0 NGX_BR=0 NGX_GRP="" NGX_STUB=0 MAINLOG=""
W_CODE=() W_SITE=() W_AT=() W_TEXT=() # findings of the lint: code, site index ("" = none), file:line
LINT=""                              # "" not run | ok | partly | test fails
T_SITE=() T_PATH=() T_ST=() T_DAYS=() # certificates of the sites that are on
H_KEY=() H_TEXT=()                   # the last change of each file made here

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Root ---------------------------------------------------------------------
# System installs (/etc/nginx, /var/log/nginx, the service) need root.
# SUDO is "sudo" only when we are not root and sudo exists; on Windows and
# for Homebrew everything belongs to the user.
# pick_sudo, as_root, writable, w_root and r_root come from lib/tui.sh
# ("Privilege helpers").

svc_needs_root() { # 0 when service commands need root (so they run in the open)
	[[ -n $SUDO ]] || return 1
	case $SVC in brew | windows) return 1 ;; esac
	return 0
}

NC=() # the nginx command line: binary, -c conf (and -p prefix on Windows)
ngx_cmd() {
	NC=("$NGINX_BIN")
	[[ $SVC == windows && -n $PREFIX ]] && NC+=(-p "$PREFIX/")
	[[ -n $CONF ]] && NC+=(-c "$CONF")
}

# --- What nginx makes of the config (NGX-3, NGX-8, NGX-11) ---------------------------
# stdin: "nginx -T", or the same form made by conf_files. It is read as nginx reads it:
# its words, quotes and includes, servers per address:port, the first default, the first
# owner of a name. Fields are split by \034:
#   V n file line names foreign-include     a server block, in reading order
#   N n address:port options default(0/1)   one of its listeners
#   K file line certificate key             a certificate with a fixed path
#   W code file line text                   a finding (codes: tools/nginx/AGENTS.md)
#   R file line location root               "root" that repeats the location: is the folder there?
#   A n file brace-line brace-column why    may HTTPS be added to it? "" = yes
#   X file                                  not readable
#   E n                                     this block only redirects
#   D n file line where directive name      a directive that replaces those above it (n 0: http)
#   U n name file line http|stream          an upstream
#   Q n address options file line column start-line   its server; where its ";" stands
#   J file line name address http|stream    a *_pass: as written, and with a port
#   O folder zone                           a cache
#   Y n modifier path                       a location with stub_status
#   G "" | udp | pattern                    stream { }: is there, has UDP, includes this
#   Z user group    B module                user, load_module
# extra=FILE: a file nginx does not load, read as if it stood last in http { }.
# shellcheck disable=SC2016
TREE_AWK='
function full(f) { if (f !~ /^(\/|[A-Za-z]:)/) f = dir "/" f; gsub(/\/\/+/, "/", f); return f }
function short(f) { return index(f, dir "/") == 1 ? substr(f, length(dir) + 2) : f }
function at(s) { return short(sf[s]) ":" sl[s] }
function has(l, w) { return index(" " l " ", " " w " ") > 0 }
function add(l, w) { return has(l, w) ? l : l (l == "" ? "" : " ") w }
function out(s) { gsub(/[\001-\033\035-\037\177|]/, "!", s); print s }
function find(code, s, text) { out("W" S code S sf[s] S sl[s] S text) }
function ver(a,   x, y, i) { # the running version is at least a
	split(nver, x, "."); split(a, y, ".")
	for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
	return 1
}
function globre(p,   i, c, o, k) {
	o = "^"
	for (i = 1; i <= length(p); i++) {
		c = substr(p, i, 1)
		if (c == "*") o = o "[^/]*"
		else if (c == "?") o = o "[^/]"
		else if (c == "[" && (k = index(substr(p, i + 2), "]"))) { c = substr(p, i, k + 2); i += k + 1; sub(/^\[!/, "[^", c); o = o c }
		else if (c ~ /[A-Za-z0-9_\/ -]/) o = o c
		else if (c == "\\") o = o "\\\\"
		else o = o "[" (c == "^" ? "\\^" : c) "]"
	}
	return o "$"
}
function include(p,   i, j, k, re, l, m, b, pb) {
	p = full(p)
	if (p !~ /[*?[]/) { if (p in nl) parse(p); else if (p in lost) gone(p); return }
	re = globre(p); pb = p; sub(/.*\//, "", pb); m = 0
	for (i = 1; i <= nf; i++) {
		b = fo[i]; sub(/.*\//, "", b)
		if (fo[i] ~ re && (b !~ /^\./ || pb ~ /^\./)) { # as glob() sorts them
			for (j = ++m; j > 1 && l[j - 1] > fo[i]; j--) l[j] = l[j - 1]
			l[j] = fo[i]
		}
	}
	for (i = 1; i <= m; i++) if (l[i] in lost) gone(l[i]); else parse(l[i])
	sub(/\/[^\/]*$/, "", p); if (p in lost) gone(p)
}
function gone(f) { if (!(f in said)) { said[f] = 1; partial = 1; out("X" S f) } }
function parse(f,   i, line, n, j, c, q, t, got, esc, dol) {
	if (deep >= 12) return
	deep++; was[f] = 1; fstack[deep] = f; q = ""; t = ""; got = 0
	for (i = 1; i <= nl[f]; i++) {
		line = L[f, i]
		if (q == "" && !got && !lua && line ~ /^[ \t\r]*(#.*)?$/) {
			if (index(line, "# >>> toolbox ")) ours = 1; else if (index(line, "# <<< toolbox ")) ours = 0
			continue
		}
		if (q == "" && !got && !lua && line ~ /^[^"\047\\#{};]*;[ \t\r]*$/) { # the usual line, without the slow way
			if (!nt) tl = i
			match(line, /;[ \t\r]*$/); si = i; sc = RSTART
			sub(/;[ \t\r]*$/, "", line); n = split(line, W, /[ \t\r]+/)
			for (j = 1; j <= n; j++) if (W[j] != "") T[++nt] = W[j]
			stmt(f); nt = 0; continue
		}
		n = length(line)
		for (j = 1; j <= n + 1; j++) {
			c = j > n ? "\n" : substr(line, j, 1)
			if (lua) { j = luaskip(line, j, n); if (j > n) break; continue }
			if (q != "") {
				if (c == "\\" && j < n) { c = substr(line, ++j, 1); t = t (c ~ /["\047\\]/ ? "" : "\\") c }
				else if (c == q) q = ""
				else t = t c
				continue
			}
			if (!got) {
				if (c ~ /[ \t\r\n]/) continue
				if (c == "#") break
				if (c == ";") { si = i; sc = j; stmt(f); nt = 0; continue }
				if (c == "{") { block(f, i, j); nt = 0; continue }
				if (c == "}") { shut(); nt = 0; continue }
				if (!nt) tl = i
				got = 1; dol = 0
				if (c == "\"" || c == "\047") { q = c; continue }
			}
			if (c == "\\" && j < n) { c = substr(line, ++j, 1); t = t (c ~ /["\047\\]/ ? "" : "\\") c; dol = 0; continue }
			if (c == "{" && dol) { t = t c; dol = 0; continue }
			if (c ~ /[ \t\r\n;{]/) { T[++nt] = t; t = ""; got = 0; if (c ~ /[;{]/) j--; continue }
			dol = c == "$"; t = t c
		}
	}
	deep--
}
function luaskip(line, j, n,   c) { # Lua between braces: its strings and comments do not count
	for (; j <= n; j++) {
		c = substr(line, j, 1)
		if (luaq != "") { if (c == "\\") j++; else if (c == luaq) luaq = ""; continue }
		if (c == "\"" || c == "\047") luaq = c
		else if (c == "-" && substr(line, j, 2) == "--") return n + 1
		else if (c == "{") lua++
		else if (c == "}" && --lua == 0) { shut(); return j }
	}
	luaq = ""
	return n + 1
}
function block(f, i, j,   k, a) {
	k = T[1]; d++; st[d] = "-"
	if (k ~ /_by_lua_block$/) lua = 1
	if (k == "http" && d == 1) st[d] = "http"
	else if (k == "stream" && d == 1) { st[d] = "stream"; out("G" S "") }
	else if (k == "upstream" && !sdeep) { st[d] = "upstream"; nup++; out("U" S nup S T[2] S f S tl S st[d - 1]) }
	else if (k == "server" && st[d - 1] == "http") {
		st[d] = "server"; s = ++ns; sf[s] = f; sl[s] = tl; bl[s] = i; bc[s] = j; sdeep = d; loc = 0
	} else if (sdeep && (k == "if" || k == "limit_except")) {
		st[d] = "if"; for (a = 2; a <= nt; a++) cond = cond " " T[a]
		if (st[d - 1] == "server" && k == "if") ifs[s] = 1
		if (loc) lw[loc] = 1
	} else if (sdeep && k == "location") {
		st[d] = "location"; nloc++; lsrv[nloc] = s; lpar[nloc] = loc; lline[nloc] = tl; lfile[nloc] = f
		lmod[nloc] = nt > 2 ? T[2] : ""; lpath[nloc] = T[nt]
		if (nt == 2 && T[2] ~ /^(=|\^~|~\*?)./) { a = T[2]; match(a, /^(=|\^~|~\*?)/); lmod[nloc] = substr(a, 1, RLENGTH); lpath[nloc] = substr(a, RLENGTH + 1) }
		loc = nloc
	} else if (sdeep) { if (loc) lw[loc] = 1; else other[s] = 1 }
}
function shut(   k, d2) {
	if (d < 1) return
	if (st[d] == "http" && extra != "" && !was[extra] && (extra in nl)) { d2 = d; parse(extra); d = d2 }
	if (st[d] == "location") loc = lpar[loc]
	if (st[d] == "server") {
		if (!nlis[s]) { T[1] = "listen"; T[2] = su ? "80" : "8000"; nt = 2; listen(sf[s]); implicit[s] = 1 }
		if (P[s, "ssl"] == "on") for (k = 1; k <= nlis[s]; k++) gs[lk[s, k]] = 1 # before 1.25.1
		sdeep = s = 0
	}
	if (st[d] == "if") cond = ""
	d--
}
function httpsback(   i, x, n, k) { # does this send the visitor to https on the same name?
	for (i = 2; i <= nt; i++) {
		x = tolower(T[i])
		if (x ~ /^\$scheme/ ) return 1
		if (x !~ /^https:\/\//) continue
		x = substr(x, 9)
		if (x ~ /^\$/) return 1
		sub(/[\/:$?].*/, "", x); back[s] = back[s] " " x
	}
	return 0
}
function addr(a, p) { return a ~ /^unix:/ || a ~ /:[0-9]+$/ ? a : a ":" p }
function target(k, v,   p) { # of a *_pass -> what an upstream would be called, and its address
	p = k ~ /^memcached/ ? 11211 : 80
	if (match(v, /^[a-z]+:\/\//)) { if (v ~ /^(https|grpcs):/) p = 443; v = substr(v, RLENGTH + 1) }
	if (v ~ /^unix:/) { v = substr(v, 6); sub(/:.*/, "", v); return "unix:" v S "unix:" v }
	sub(/\/.*/, "", v)
	return v S addr(v, p)
}
function extras(f, k,   i, v) {
	if (!d && k == "user") out("Z" S T[2] S (nt > 2 ? T[3] : ""))
	else if (!d && k == "load_module") out("B" S T[2])
	else if (st[1] == "stream" && k == "listen") { for (i = 3; i <= nt; i++) if (T[i] == "udp") out("G" S "udp") }
	else if (k ~ /^(proxy|fastcgi|grpc|uwsgi|scgi|memcached)_pass$/) { if (T[2] !~ /\$/) out("J" S f S tl S target(k, T[2]) S (st[1] == "stream" ? "stream" : "http")) }
	else if (k ~ /^(proxy|fastcgi|uwsgi|scgi)_cache_path$/) {
		for (i = 3; i <= nt; i++) if (T[i] ~ /^keys_zone=/) { v = substr(T[i], 11); sub(/:.*/, "", v) }
		out("O" S T[2] S v)
	} else if (k == "stub_status" && sdeep) out("Y" S s S (loc ? lmod[loc] : "=") S (loc ? lpath[loc] : "/"))
	else if (!ours && (sdeep || st[d] == "http") && k ~ /^(add_header|auth_basic|limit_req|expires|client_max_body_size)$/)
		out("D" S (sdeep ? s : 0) S f S tl S (sdeep && loc ? lpath[loc] : sdeep ? "server" : "http") S k S T[2])
	if (st[d] == "server" && k == "return" && !ours) rt[s] = 1
}
function stmt(f,   k, i, v) {
	k = T[1]
	if (!nt) return
	if (k == "include") { v = T[2]; nt = 0; if (st[d] == "stream") out("G" S full(v)); include(v); return }
	if (st[d] == "upstream") {
		v = ""; for (i = 3; i <= nt; i++) v = v (i > 3 ? " " : "") T[i]
		if (k == "server") out("Q" S nup S addr(T[2], 80) S v S f S si S sc S tl)
		return
	}
	extras(f, k)
	if (st[d] == "http") { if (!(k in H)) { H[k] = T[2]; for (i = 3; i <= nt; i++) H[k] = H[k] " " T[i] } return }
	if (!sdeep) return
	if (k ~ /^(return|rewrite)$/ && httpsback()) loops[s] = 1
	if (k == "set" && T[3] ~ /\$(scheme|https)/) own_rules[s] = 1
	if (st[d] == "if") {
		if (k == "root") unsure[s] = 1
		if (k ~ /^(return|rewrite)$/ && cond ~ /\$(scheme|https|server_port)/) loops[s] = 1
		return
	}
	if (st[d] == "location") {
		if (k == "root") lroot[loc] = T[2]
		else if (k == "alias") lalias[loc] = 1
		else if (k !~ /^(expires|add_header|access_log|error_log|log_not_found|index|autoindex|autoindex_.*|etag|if_modified_since|gzip|gzip_.*|brotli|brotli_.*|charset|default_type|tcp_nopush|tcp_nodelay|sendfile|sendfile_max_chunk|aio|directio|output_buffers|limit_rate|limit_rate_after|open_file_cache|open_file_cache_.*|client_max_body_size|keepalive_timeout|send_timeout|server_tokens|max_ranges)$/) lw[loc] = 1
		return
	}
	if (st[d] != "server") return
	if (f != sf[s] && k ~ /^(listen|server_name|ssl|ssl_certificate|ssl_certificate_key|return|rewrite|http2)$/) foreign[s] = f
	if (k == "listen") listen(f)
	else if (k == "server_name") for (i = 2; i <= nt; i++) { v = T[i]; if (v !~ /^~/) v = tolower(v); if (v == "") v = "\"\""; gsub(/[ \t]/, "\\s", v); names[s] = add(names[s], v) }
	else if (k == "ssl_certificate") { ncert[s]++; cert[s, ncert[s]] = T[2]; certl[s, ncert[s]] = f S tl }
	else if (k == "ssl_certificate_key") ckey[s, ++nkey[s]] = T[2]
	else if (k ~ /^(root|server_tokens|ssl|http2)$/) P[s, k] = T[2]
	else if (k == "ssl_protocols") { P[s, k] = T[2]; for (i = 3; i <= nt; i++) P[s, k] = P[s, k] " " T[i] }
	else if (k == "return") { if (T[2] ~ /^(30[12378]|http|\$scheme)/) ret[s] = 1; other[s] = 1 }
	else if (k !~ /^(access_log|error_log|http[23]|http3_.*|ssl_.*|index|charset|add_header|client_.*|keepalive_.*|send_timeout|gzip|gzip_.*|sendfile|autoindex|error_page|expires|resolver|resolver_timeout|etag|large_client_header_buffers)$/) other[s] = 1
}
function listen(f,   a, p, o, i, lo, hi, u) {
	a = T[2]; o = ""
	for (i = 3; i <= nt; i++) o = o " " T[i]
	if (a ~ /^unix:/) { put(a, o); return }
	if (a ~ /^[0-9]+(-[0-9]+)?$/) { p = a; a = "*" }
	else if (match(a, /:[0-9]+(-[0-9]+)?$/)) { p = substr(a, RSTART + 1); a = substr(a, 1, RSTART - 1) }
	else p = 80
	if (a == "0.0.0.0") a = "*"
	a = tolower(a); if (a ~ /^\[[0:]+\]$/ && a ~ /::/) a = "[::]"
	split(p, u, "-"); lo = u[1] + 0; hi = u[2] == "" ? lo : u[2] + 0
	if (hi - lo > 200) hi = lo # only its first port is looked at
	for (i = lo; i <= hi; i++) put(a ":" i, o)
}
function put(a, o,   u) {
	u = (" " o " ") ~ / quic / ? a "/udp" : a
	nlis[s]++; lk[s, nlis[s]] = u; lo_[s, nlis[s]] = substr(o, 2)
	if (!((u, s) in ing)) { ing[u, s] = 1; if (!(u in gn)) gl[++ng] = u; gm[u, ++gn[u]] = s }
	if ((" " o " ") ~ / (default|default_server) / && !(u in gd)) gd[u] = s
	if ((" " o " ") ~ / ssl /) gs[u] = 1
	if ((" " o " ") ~ / http2 /) gh[u] = 1
}
function take(u, s, n,   x, c, k) { # the name table of one address:port -> 1 = it is ours
	c = substr(n, 1, 1)
	if (c == "~") k = "r" S n
	else if (substr(n, 1, 2) == "*.") k = "w" S substr(n, 3)
	else if (c == ".") k = "w" S substr(n, 2)
	else if (n ~ /\.\*$/) k = "t" S n
	else k = "e" S n
	x = "e" S substr(n, 2)
	if (c == "." && ((u, x) in own)) { lostto = own[u, x]; return 0 }
	if ((u, k) in own) { lostto = own[u, k]; return 0 }
	own[u, k] = s; if (c == ".") own[u, x] = s
	return 1
}
function prot(s) { return (s, "ssl_protocols") in P ? P[s, "ssl_protocols"] : ("ssl_protocols" in H ? H["ssl_protocols"] : "") }
function lint(   i, j, k, u, n, a, b, x, y, g, dead, w, r, m, tok, tn, big) {
	# Names, per address:port, in the order nginx adds them.
	for (i = 1; i <= ng; i++) {
		u = gl[i]; g = (u in gd) ? gd[u] : gm[u, 1]; live[g] = 1
		for (j = 1; j <= gn[u]; j++) {
			s = gm[u, j]; n = split(names[s], a, " ")
			for (k = 1; k <= n; k++) {
				if (a[k] == "\"\"" || a[k] == "_") continue
				if (take(u, s, a[k])) { live[s] = 1; continue }
				if (lostto == s) { live[s] = 1; continue } # twice in one block: harmless
				if (u ~ /\/udp$/) continue
				x = s S lostto
				if (!(x in dup)) dupo[++nd] = x
				dup[x] = add(dup[x], a[k]); dupu[x] = add(dupu[x], u)
			}
		}
		if (gn[u] > 1 && !(u in gd) && u !~ /\/udp$/) { x = gm[u, 1]; if (!(x in nodef)) nodefo[++nn] = x; nodef[x] = add(nodef[x], u) }
	}
	for (s = 1; s <= ns; s++) if (!live[s]) {
		dead[s] = 1; x = ""; for (i = 1; i <= nlis[s]; i++) { u = lk[s, i]; g = (u in gd) ? gd[u] : gm[u, 1]; x = add(x, at(g)) }
		if (names[s] == "" || names[s] ~ /^("")$/) find("unused", s, "has no server_name and is not the default of its address: it gets at most requests without a Host. The others go to " x)
		else if (names[s] ~ /^("" )?_( "")?$/) find("unused", s, "\"_\" is no catch-all: unknown names go to the default, " x ". Only default_server makes it one")
		else find("unused", s, (names[s] ~ /""/ ? "gets at most requests without a Host" : "never gets a request") ": its names (" names[s] ") belong to a block that is read earlier. Unknown names go to " x)
	}
	for (i = 1; i <= nd; i++) { x = dupo[i]; split(x, b, S); if (!(b[1] in dead)) find("duplicate", b[1], dup[x] " on " dupu[x] " is already served by " at(b[2]) ": this block never gets it") }
	for (i = 1; i <= nn; i++) { x = nodefo[i]; find("default", x, "no default_server on " nodef[x] ": unknown names go to this block, only because it is read first") }
	m = 0
	for (s = 1; s <= ns; s++) {
		tok = (s, "server_tokens") in P ? P[s, "server_tokens"] : ("server_tokens" in H ? H["server_tokens"] : "on")
		if (tok == "on" || tok == "build") { m++; if (!tn) tn = s }
	}
	if (m) find("tokens", tn, "server_tokens is on for " m " of " ns " server block(s): every answer names the nginx version")
	for (i = 1; i <= ng; i++) { # the default server of an address decides which protocols it speaks
		u = gl[i]; s = (u in gd) ? gd[u] : gm[u, 1]
		if (!(u in gs) || (s in weak)) continue
		x = prot(s); y = ""
		if (x == "") { if (!ver("1.27.3")) y = (ver("1.9.1") ? "" : "SSLv3 ") "TLSv1 TLSv1.1"; w = "not set, and nginx " nver " then allows " y }
		else { n = split(x, a, " "); for (k = 1; k <= n; k++) if (a[k] ~ /^(SSLv2|SSLv3|TLSv1|TLSv1\.1)$/) y = add(y, a[k]); w = "allows " y }
		if (y != "") { weak[s] = 1; find("protocols", s, "ssl_protocols on " u " " w ": outdated, TLSv1.2 TLSv1.3 is enough") }
	}
	# A root that stands only in locations. Anything unusual in the block: no word about it.
	for (k = 1; k <= nloc; k++) if (k in lroot) inroot[lsrv[k]] = 1
	for (s = 1; s <= ns; s++) {
		if (!(s in inroot) || ((s, "root") in P) || ("root" in H) || unsure[s]) continue
		r = ""; big = other[s]; x = 0
		for (k = 1; k <= nloc; k++) {
			if (lsrv[k] != s) continue
			if (!lpar[k] && ((lpath[k] == "/" && lmod[k] !~ /^(=|~)/) || lmod[k] ~ /^~/)) big = 1
			if (lw[k] || lalias[k] || lpath[k] ~ /^@/) continue
			y = k; while (y && !(y in lroot) && !lalias[y]) y = lpar[y]
			if (!y) r = r (r == "" ? "" : ", ") "location " (lmod[k] == "" ? "" : lmod[k] " ") lpath[k]
		}
		# A location that only holds other locations answers nothing itself when they have "/"; rare, so no exception.
		if (r == "" && !big) r = "every address outside its locations"
		if (r != "") find("root", s, "root stands only inside locations: " r " looks for files in the built-in folder \"html\". Put root in the server block")
	}
	for (k = 1; k <= nloc; k++) if ((k in lroot) && lmod[k] !~ /^(=|~)/ && lpath[k] ~ /^\/./ && lroot[k] !~ /\$/) {
		x = lpath[k]; sub(/\/+$/, "", x); y = lroot[k]; sub(/\/+$/, "", y)
		if (length(y) > length(x) && substr(y, length(y) - length(x) + 1) == x) out("R" S lfile[k] S lline[k] S lpath[k] S y)
	}
}
function numeric(a) { return a ~ /^(\*|[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|\[[0-9a-f:.]+\]):[0-9]+$/ }
function why(s,   i, j, n, a, o, u, x, k, m) { # why HTTPS cannot be added to block s
	if (foreign[s] != "") return "a part of it (listen, names, certificate or redirect) stands in " short(foreign[s])
	if (ncert[s] || P[s, "ssl"] == "on") return "it has a certificate already"
	for (i = 1; i <= nlis[s]; i++) {
		if (!numeric(lk[s, i])) return "it listens on " lk[s, i]
		if ((" " lo_[s, i] " ") ~ / ssl / || lk[s, i] ~ /:443$/) return "it listens on 443 or with ssl already"
		n = split(lo_[s, i], a, " ")
		for (j = 1; j <= n; j++) if (a[j] !~ /^(default_server|default|ipv6only=on)$/) return "its listen line has the option " a[j]
	}
	if (ret[s]) return "it only redirects: the certificate belongs to the block that serves the site"
	n = split(names[s], a, " ")
	for (j = 1; j <= n; j++) if (has(back[s], a[j])) loops[s] = 1
	if (loops[s]) return "it sends visitors to https already: with HTTPS in the same block that goes round in circles"
	if (own_rules[s]) return "it has rules of its own about http and https"
	if (!n) return "it has no server_name"
	for (j = 1; j <= n; j++) if (a[j] !~ /^(\*\.|\.)?[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/ || a[j] !~ /\./) return "its name " a[j] " is not one a certificate can be checked against"
	for (i = 1; i <= nlis[s]; i++) {
		u = lk[s, i]; sub(/:[0-9]+$/, ":443", u)
		if (!(u in gn)) continue
		if (!(u in gs)) return at(gm[u, 1]) " uses " u " without ssl"
		for (k = 1; k <= gn[u]; k++) { x = gm[u, k]; if (x == s) continue; for (j = 1; j <= n; j++) if (has(names[x], a[j])) return a[j] " has HTTPS already, in " at(x) }
	}
	return ""
}
BEGIN { S = "\034"; HD = "# configuration file " }
index($0, HD) == 1 && /:$/ { f = substr($0, length(HD) + 1); f = substr(f, 1, length(f) - 1); if (!(f in nl)) { nl[f] = 0; fo[++nf] = f; cur = f } else cur = ""; next }
index($0, "# unread file ") == 1 && files { f = substr($0, 15); lost[f] = 1; nf++; fo[nf] = f; cur = ""; next }
cur != "" { L[cur, ++nl[cur]] = $0 }
END {
	if (!nf) exit
	if (fo[1] in lost) gone(fo[1]); else parse(fo[1])
	for (s = 1; s <= ns; s++) {
		out("V" S s S sf[s] S sl[s] S names[s] S implicit[s] + 0)
		for (i = 1; i <= nlis[s]; i++) { u = lk[s, i]; out("N" S s S u S lo_[s, i] S (((u in gd) ? gd[u] : gm[u, 1]) == s) S gh[u] + 0) }
		for (i = 1; i <= ncert[s]; i++) if (cert[s, i] !~ /\$|^(data|engine|store):/) { split(certl[s, i], a, S); out("K" S a[1] S a[2] S full(cert[s, i]) S (ckey[s, i] == "" ? "" : full(ckey[s, i]))) }
		out("A" S s S sf[s] S bl[s] S bc[s] S why(s))
		if (ret[s] || (rt[s] && loops[s])) out("E" S s)
	}
	if (ns && "ssl_certificate" in H && H["ssl_certificate"] !~ /\$/) out("K" S fo[1] S 1 S full(H["ssl_certificate"]) S "")
	if (!partial && extra == "") lint()
}
'

# A config as it may be shown in a diff: control characters as "?", secrets as ***.
# What nginx knows by its grammar (headers, parameters, conditions, maps), then the
# words that act_mask of lib/tui.sh looks for too. Statement by statement.
# shellcheck disable=SC2016
CLEAN_AWK='
function plain(v) { gsub(/["\047 ()]/, "", v); return v ~ /^(\$[a-z0-9_{}$.:-]*|upgrade|close|keep-alive|https?|on|off|[0-9]?[0-9]?[0-9]?|\*\*\*)?$/ }
function cut(s, n) { return substr(s, 1, n) "***" }
function part(s,   l, c, t, k, h, v, n) { # one statement, without its ; or {
	gsub(/:\/\/[^\/ "\047@]+@/, "://***@", s); gsub(/:\/\/[^\/ "\047@:]*:[^ "\047]*@/, "://***@", s)
	gsub(/\$(2[abxy]|apr1|[1-6y]|argon2[a-z]+)\$[^ "\047]+/, "***", s)
	t = ""
	while (match(tolower(s), /[?&]([a-z_-]*key|sig|signature|[a-z_-]*token|auth|pass|password|pwd|secret|sid|session)=[^&* "\047$]/)) { t = t substr(s, 1, RSTART + RLENGTH - 2) "***"; s = substr(s, RSTART + RLENGTH - 1); sub(/^[^& "\047]*/, "", s) }
	s = t s; l = tolower(s); c = l; sub(/^[ #]*/, "", c); k = c; sub(/ .*/, "", k); n = length(s) - length(c)
	if (c ~ /^[^ :]+:[^ ]+$/ && c !~ /^(https?|unix):/) return cut(s, n + index(c, ":")) # a line of a password file
	if (k ~ /^(proxy|grpc)_set_header$|^add_header$|^(fastcgi|uwsgi|scgi)_param$|^set$|^map$|^geo$/ && match(c, /^[a-z_]+ +[^ ]+ +/)) {
		h = substr(c, 1, RLENGTH); v = substr(c, RLENGTH + 1)
		if (!plain(v) && (k ~ /^(proxy|grpc)/ ? h !~ / ["\047]?(host|connection|upgrade|x-real-ip|x-forwarded-[a-z]+|accept-encoding)["\047]? / : h ~ SEC)) return cut(s, n + RLENGTH)
		return s
	}
	if (k ~ /^(secure_link_(md5|secret)|proxy_ssl_password|auth_jwt_key|aws_[a-z_]*)$/) return cut(s, n + length(k) + 1)
	if (k == "if" && c ~ SEC && match(s, /(!?[=~][*]?) +[^ ]/)) { if (!plain(substr(s, RSTART + RLENGTH - 1))) return cut(s, RSTART + RLENGTH - 2) ")"; return s }
	if (s !~ /^ *#/ && k ~ /^(server_tokens|auth_basic.*|auth_request|proxy_cookie.*|.*_(pass|hide)_header|limit_.*|ssl_.*|.*_ssl_certificate_key|.*_cache.*|log_format|underscores.*|include|location|server_name|access_log|error_log|proxy_pass|rewrite|server|upstream|root|alias|return)$/) {
		if (k != "return" || c !~ /(token|key|secret|password)=/) return s
	}
	if (match(l, SEC "[\"\047]?[ ]*[ :=][ ]*")) { if (!plain(substr(s, RSTART + RLENGTH))) return cut(s, RSTART + RLENGTH - 1) }
	return s
}
function entry(s) { # a line of a map that asks for a secret: what it compares with
	if (s ~ /^ *(#|default |include |hostnames|volatile|$)/) return s
	match(s, /^ */); return substr(s, 1, RLENGTH) "***" (match(s, / [^ ]+ *$/) ? substr(s, RSTART) : "")
}
BEGIN { SEC = "([a-z0-9_-]*(passw|pwd|secret|token|credential|authorization|bearer|apikey|auth|cookie|session|signature|dsn|hmac|salt)|([a-z0-9_-]*[_-]|api)(key|pass|pw|sid|pat))[a-z0-9_-]*" }
{
	sub(/\r$/, ""); gsub(/\t/, "    "); gsub(/[\001-\037\177]/, "?")
	gsub(/\302[\200-\237]/, "?"); while (match($0, /(^|[\001-\177])[\200-\237]/)) $0 = substr($0, 1, RSTART + RLENGTH - 2) "?" substr($0, RSTART + RLENGTH)
	if ($0 ~ /-----BEGIN .*PRIVATE/) { pem = 1; print; next }
	if (pem) { if ($0 ~ /-----END/) pem = 0; else $0 = "***"; print; next }
	if ($0 ~ /^[ #]*[^ :;{}"\047]+:[^ ;]+$/) { print part($0); next }
	if ($0 ~ /^ *#/) { sub(/;$/, ""); print part($0); next }
	o = ""; p = ""; n = length($0)
	for (i = 1; i <= n + 1; i++) {
		c = i > n ? "" : substr($0, i, 1)
		if (q != "") { p = p c; if (c == "\\") p = p substr($0, ++i, 1); else if (c == q) q = ""; if (i <= n) continue }
		else if ((c == "\"" || c == "\047") && p ~ /(^|[ (])$/) { q = c; p = p c; continue }
		else if (i <= n && c !~ /[;{}]/ || p ~ /\$$/ && c == "{") { p = p c; if (c == "{") brace = 1; continue }
		else if (c == "}" && brace) { p = p c; brace = 0; continue }
		if (carry != "") { m = part(carry " " p); if (m ~ /\*\*\*/ && m != carry " " p) p = p ~ /^ *$/ ? p : "***"; else if (i > n) carry = carry " " p }
		else {
			raw = p; p = map && c != "{" ? entry(p) : part(p)
			if (i > n && raw !~ /^ *(#.*)?$/) carry = raw
		}
		if (c == "{" && raw ~ /^ *(map|geo) /) { v = tolower(raw); sub(/^ *[a-z]+ +/, "", v); sub(/ .*/, "", v); if (v ~ SEC) map = 1 }
		if (c == "}") map = 0
		if (c != "") carry = ""
		o = o p c; p = ""
	}
	print o
}'

# --- Background scan ----------------------------------------------------------
# Everything that touches the disk or starts nginx runs here, behind the busy
# spinner (DESIGN.md §5). Output lines for scan_apply (`|`-separated; a `|`
# inside a value is replaced, values never carry one):
#   E|missing|message                  nothing found
#   B|bin|version|conf|prefix|pidfile|svc|layout|sitedir|built-in conf|error log
#   T|ok/failed/no access|message      S|running/stopped/|pid
#   F|kind|state|path|name|names|listen|ssl|roots|proxies|cert|alog|elog|blocks|link|locs|return
#   C|kind|path|name|kb               G|kind|path|kb
#   K|file|certificate|state|days     L|ok/partly/test fails
#   W|code|file|line|text             H|file|time|action|outcome
#   U|number|upstream|address|options|file|line|http or stream|marked down|answer
#   O|zone|folder|kb                  Y|url of the status page|name to ask for
#   M|stream module|folder that stream { } includes|stream { } is there|brotli|group of nginx|stub_status|main access log
# An F line ends with the marker lines of our own blocks: settings, maintenance.
P_NAMES="" P_LISTEN="" P_SSL=0 P_ROOT="" P_PROXY="" P_CERT="" P_ALOG="" P_ELOG="" P_BLOCKS=0 P_PID="" P_LOCS=0 P_RET="" P_SET="" P_MNT=""

add_word() { # var word : append word to the space-separated list var once
	local cur
	eval "cur=\${$1}"
	case " $cur " in *" $2 "*) return 0 ;; esac
	printf -v "$1" '%s' "${cur:+$cur }$2"
}

first_word() { # text -> FW, its first whitespace-separated word
	FW=${1#"${1%%[![:space:]]*}"}
	FW=${FW%%[[:space:]]*}
}

parse_conf() { # file -> P_* (server names, ports, ssl, roots, proxies, cert, logs, locations)
	local line st
	P_NAMES="" P_LISTEN="" P_SSL=0 P_ROOT="" P_PROXY="" P_CERT="" P_ALOG="" P_ELOG="" P_BLOCKS=0 P_PID="" P_LOCS=0 P_RET="" P_SET="" P_MNT=""
	[[ -r $1 ]] || return 1
	set -f # server_name *.example.com must not glob
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line//|/!}
		case $line in
		*"# >>> toolbox settings id="*) P_SET=${line#*"toolbox settings "} ;;
		*"# >>> toolbox maintenance id="*) P_MNT=${line#*"toolbox maintenance "} ;;
		esac
		line=${line%%#*}
		# One statement per `;`, and braces end statements too, so a one-line
		# `server { listen 443 ssl; … }` parses like the usual long form.
		line=${line//\{/\{;}
		line=${line//\}/;}
		while [[ -n $line ]]; do
			st=${line%%;*}
			if [[ $st == "$line" ]]; then line=""; else line=${line#*;}; fi
			st=${st#"${st%%[![:space:]]*}"}
			[[ -n $st ]] && parse_stmt "$st"
		done
	done <"$1"
	set +f
	return 0
}

parse_stmt() { # one statement without its `;` -> updates P_*
	local v w
	case $1 in
	server | server[[:space:]{]*)
		[[ $1 =~ ^server[[:space:]]*\{ || $1 == server ]] && P_BLOCKS=$((P_BLOCKS + 1))
		;;
	server_name[[:space:]]*)
		for w in ${1#server_name}; do add_word P_NAMES "$w"; done
		;;
	listen[[:space:]]*)
		v=${1#listen}
		first_word "$v"
		w=${FW##*:}
		[[ -n $w ]] && add_word P_LISTEN "$w"
		case " $v " in *[[:space:]]ssl[[:space:]]* | *[[:space:]]quic[[:space:]]*) P_SSL=1 ;; esac
		[[ $w == 443 ]] && P_SSL=1
		;;
	root[[:space:]]*)
		first_word "${1#root}"
		[[ -n $FW ]] && add_word P_ROOT "$FW"
		;;
	proxy_pass[[:space:]]*)
		first_word "${1#proxy_pass}"
		[[ -n $FW ]] && add_word P_PROXY "$FW"
		;;
	location[[:space:]]*) P_LOCS=$((P_LOCS + 1)) ;;
	return[[:space:]]*)
		# The first redirect target (return 301 https://…), for the pane.
		v=${1#return}
		first_word "$v"
		case $FW in 30[1278])
			v=${v#*"$FW"}
			first_word "$v"
			[[ -z $P_RET && -n $FW ]] && P_RET="$FW"
			;;
		esac
		;;
	ssl_certificate[[:space:]]*)
		first_word "${1#ssl_certificate}"
		[[ -z $P_CERT ]] && P_CERT=$FW
		P_SSL=1
		;;
	access_log[[:space:]]*)
		first_word "${1#access_log}"
		[[ -z $P_ALOG ]] && P_ALOG=$FW
		;;
	error_log[[:space:]]*)
		first_word "${1#error_log}"
		[[ -z $P_ELOG ]] && P_ELOG=$FW
		;;
	pid[[:space:]]*)
		first_word "${1#pid}"
		P_PID=$FW
		;;
	esac
}

# A log path from a directive or -V: absolute, or relative to the prefix.
# Variables, syslog, stderr and "off" are not files.

log_path() { # path -> LP ("" = not a file)
	LP=$1
	case $LP in "" | off | stderr | syslog:* | memory:* | *'$'*)
		LP=""
		return
		;;
	esac
	[[ $LP == /* || $LP == [A-Za-z]:* ]] || LP="${PREFIX%/}/$LP"
}

find_bin() { # -> NB
	local c
	NB=${NGINX_BIN:-}
	[[ -n $NB && -x $NB ]] && return 0
	NB=$(command -v nginx 2>/dev/null)
	[[ -n $NB ]] && return 0
	for c in /usr/sbin/nginx /usr/local/sbin/nginx /usr/local/nginx/sbin/nginx \
		/opt/homebrew/bin/nginx /usr/local/bin/nginx; do
		[[ -x $c ]] && NB=$c && return 0
	done
	NB=""
	return 1
}

on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

run_state() { # pidfile service : -> RUN running | stopped | "" ; PID
	local v
	RUN="" PID=""
	[[ -r $1 ]] && { read -r PID <"$1" || true; }
	PID=${PID%$'\r'}
	[[ $PID =~ ^[0-9]+$ ]] || PID=""
	case $2 in
	systemd)
		v=$(systemctl is-active nginx 2>/dev/null)
		case $v in active | reloading) RUN=running ;; inactive | failed) RUN=stopped ;; esac
		;;
	windows)
		v=$(MSYS_NO_PATHCONV=1 tasklist.exe /NH /FI "IMAGENAME eq nginx.exe" 2>/dev/null)
		case $v in *nginx.exe*) RUN=running ;; *) RUN=stopped ;; esac
		;;
	esac
	if [[ -z $RUN ]]; then
		if [[ -n $PID ]] && { [[ -d /proc/$PID ]] || ps -p "$PID" >/dev/null 2>&1; }; then
			RUN=running
		elif [[ -n $NGINX_BIN ]]; then RUN=stopped; fi
	fi
	return 0
}

scan_job() {
	prog_total 3
	local nb v line opt ver="" prefix="" conf="" elog="" alog="" pidp="" cd svc=direct
	local layout="" sitedir="" f n st kind
	find_bin
	nb=$NB
	if [[ -n $nb ]]; then
		v=$("$nb" -V 2>&1)
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in
			*"nginx version:"*)
				ver=${line##*/}
				ver=${ver%% *}
				;;
			*"configure arguments:"*)
				for opt in $line; do
					case $opt in
					--prefix=*) prefix=${opt#*=} ;;
					--conf-path=*) conf=${opt#*=} ;;
					--error-log-path=*) elog=${opt#*=} ;;
					--http-log-path=*) alog=${opt#*=} ;;
					--pid-path=*) pidp=${opt#*=} ;;
					esac
				done
				;;
			esac
		done <<<"$v"
	fi
	if on_win; then
		svc=windows
		[[ -n $nb ]] && prefix=${nb%/*}
	elif [[ -n $nb && $nb == */homebrew/* || $nb == /usr/local/bin/nginx || $nb == /usr/local/Cellar/* ]] &&
		command -v brew >/dev/null 2>&1; then
		svc=brew
	elif command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		svc=systemd
	elif command -v rc-service >/dev/null 2>&1; then
		svc=openrc
	fi
	[[ -z $prefix && -n $nb ]] && prefix=/etc/nginx
	PREFIX=$prefix
	local dconf=$conf
	[[ -z $dconf || $dconf == /* || $dconf == [A-Za-z]:* ]] || dconf="${prefix%/}/$dconf"
	# The config file: override, -V (relative to the prefix), usual places.
	if [[ -n ${NGINX_CONF:-} ]]; then
		conf=$NGINX_CONF
	elif [[ -n $conf ]]; then
		[[ $conf == /* || $conf == [A-Za-z]:* ]] || conf="${prefix%/}/$conf"
	fi
	if [[ -z $conf || ! -e $conf ]]; then
		for f in /etc/nginx/nginx.conf /usr/local/etc/nginx/nginx.conf \
			/opt/homebrew/etc/nginx/nginx.conf /usr/local/nginx/conf/nginx.conf \
			"${prefix%/}/conf/nginx.conf"; do
			[[ -e $f ]] && conf=$f && break
		done
	fi
	if [[ -z $nb && (-z $conf || ! -e $conf) ]]; then
		printf 'E|missing|nginx not found (no binary on PATH, no nginx.conf)\n'
		return 0
	fi
	cd=${conf%/*}
	parse_conf "$conf"
	local mainpid=$P_PID mainblocks=$P_BLOCKS
	local -a mainrow=("$P_NAMES" "$P_LISTEN" "$P_SSL" "$P_ROOT" "$P_PROXY" "$P_CERT" "$P_ALOG" "$P_ELOG" "$P_BLOCKS" "" "$P_LOCS" "$P_RET" "$P_SET" "$P_MNT")
	[[ -n $mainpid ]] && pidp=$mainpid
	[[ -z $pidp ]] && pidp=/run/nginx.pid
	[[ $pidp == /* || $pidp == [A-Za-z]:* ]] || pidp="${prefix%/}/$pidp"

	if [[ -d $cd/sites-available ]]; then
		layout=sites-available sitedir=$cd/sites-available
	elif [[ -d $cd/conf.d ]]; then
		layout=conf.d sitedir=$cd/conf.d
	elif [[ -d $cd/http.d ]]; then
		layout=http.d sitedir=$cd/http.d
	elif [[ -d $cd/servers ]]; then
		layout=servers sitedir=$cd/servers
	else
		layout=main
	fi
	log_path "${mainrow[7]:-$elog}"
	printf 'B|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$nb" "$ver" "$conf" "$prefix" "$pidp" "$svc" "$layout" "$sitedir" "$dconf" "$LP"

	# Running?
	NGINX_BIN=$nb
	run_state "$pidp" "$svc"
	printf 'S|%s|%s\n' "$RUN" "$PID"

	# Config test without sudo: permission errors are "no access", not "failed".
	if [[ -n $nb ]]; then
		local -a nc=("$nb")
		[[ $svc == windows ]] && nc+=(-p "$prefix/")
		nc+=(-c "$conf" -t)
		local tout trc msg="" st2
		tout=$("${nc[@]}" 2>&1)
		trc=$?
		test_line "$tout"
		msg=$TL
		if ((trc == 0)); then
			st2=ok msg=""
		elif [[ $tout == *"Permission denied"* || $tout == *"Operation not permitted"* ]]; then
			st2="no access"
		else
			st2=failed
		fi
		printf 'T|%s|%s\n' "$st2" "${msg//|/!}"
	fi

	# The lint and the certificates, from what nginx makes of the files.
	local a b c d seen=$'\n' fs=$'\034'
	CONF=$conf CD=$cd NVER=$ver SVC=$svc TEST=${st2:-}
	conf_tree 0
	while IFS=$fs read -r a b c d _; do
		[[ $a == K && $seen != *$'\n'"$b $d"$'\n'* ]] || continue
		seen+="$b $d"$'\n'
		cert_look 0 "$d"
		printf 'K|%s|%s|%s|%s\n' "$b" "$d" "$CS" "$CDAYS"
	done <<<"$TREE"
	if [[ ${st2:-} == failed ]]; then
		printf 'L|test fails\n' # nginx refuses it: what it would make of it is nobody's business yet
	elif [[ $'\n'$TREE == *$'\n'"X$fs"* || $'\n'$TREE != *$'\n'"V$fs"* && -z $TREE ]]; then
		printf 'L|partly\n'
	else
		printf 'L|ok\n'
		while IFS= read -r a; do [[ -n $a ]] && printf 'W|%s\n' "$a"; done <<<"$(lint_lines)"
	fi
	[[ -r $BACKUPS/history.log ]] && awk -F'|' 'NF >= 4 { l[$3] = $3 "|" $1 "|" $2 "|" $4 } END { for (k in l) print "H|" l[k] }' "$BACKUPS/history.log"

	# Modules, caches, the status page, and who answers behind the sites.
	local sdir="" shas=0 br=0 smod=0 stub=0 grp="" usr=""
	v=" ${v//$'\n'/ } "
	while IFS=$fs read -r a b c d _; do
		case $a in
		G)
			shas=1
			[[ $b == */\*.conf || $b == */\* ]] && [[ ${b%/*} != *[\*\?[]* && -z $sdir ]] && sdir=${b%/*}
			;;
		Z) usr=$b grp=${c:-$b} ;;
		B) case $b in *brotli_filter*) br=1 ;; *ngx_stream_module*) smod=1 ;; esac ;;
		esac
	done <<<"$TREE"
	[[ $v == *" --with-stream "* ]] && smod=1
	[[ $v =~ \ --add-module=[^\ ]*brotli ]] && br=1
	[[ $v == *--with-http_stub_status_module* ]] && stub=1
	[[ -n $grp || ! $v =~ \ --group=([^\ ]+) ]] || grp=${BASH_REMATCH[1]}
	[[ -n $grp || ! $v =~ \ --user=([^\ ]+) ]] || grp=${BASH_REMATCH[1]}
	log_path "${mainrow[6]:-$alog}"
	printf 'M|%s|%s|%s|%s|%s|%s|%s\n' "$smod" "$sdir" "$shas" "$br" "${grp:-nobody}" "$stub" "$LP"
	ADDRS=""
	stat_find
	while IFS='|' read -r a b; do
		[[ -n $b ]] || continue
		c=""
		if [[ -r $b && -x $b ]] && declare -F ut_tmo >/dev/null; then
			c=$(ut_tmo 5 du -sk "$b" 2>/dev/null)
			c=${c%%[!0-9]*}
		fi
		printf 'O|%s|%s|%s\n' "$a" "$b" "$c"
	done <<<"$(cache_dirs)"
	backends

	prog_step
	# Sites: name, state and what the file says.
	local -a logs=()
	emit_site() { # kind state path name
		local lt=""
		parse_conf "$3"
		# A symlinked site (an imported file kept where it was): show its target.
		[[ -L $3 ]] && lt=$(readlink "$3" 2>/dev/null)
		printf 'F|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" \
			"$P_NAMES" "$P_LISTEN" "$P_SSL" "$P_ROOT" "$P_PROXY" "$P_CERT" "$P_ALOG" "$P_ELOG" "$P_BLOCKS" "${lt//|/!}" \
			"$P_LOCS" "$P_RET" "$P_SET" "$P_MNT"
		[[ -n $P_ALOG ]] && logs+=("access|$P_ALOG")
		[[ -n $P_ELOG ]] && logs+=("error|$P_ELOG")
	}
	if ((mainblocks > 0)); then
		printf 'F|main|enabled|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$conf" "${conf##*/}" "${mainrow[@]}"
	fi
	[[ -n ${mainrow[6]} ]] && logs+=("access|${mainrow[6]}")
	[[ -n ${mainrow[7]} ]] && logs+=("error|${mainrow[7]}")
	if [[ -d $cd/sites-available ]]; then
		for f in "$cd"/sites-available/*; do
			[[ -f $f || -L $f ]] || continue
			n=${f##*/}
			st=disabled
			[[ -e $cd/sites-enabled/$n || -L $cd/sites-enabled/$n ]] && st=enabled
			[[ -e $f ]] || st=broken # a link whose file is gone: nginx -t fails
			emit_site avail "$st" "$f" "$n"
		done
	fi
	if [[ -d $cd/sites-enabled ]]; then
		for f in "$cd"/sites-enabled/*; do
			[[ -e $f || -L $f ]] || continue
			n=${f##*/}
			[[ -e $cd/sites-available/$n || -L $cd/sites-available/$n ]] && continue
			if [[ -L $f && -e $f ]]; then
				emit_site linked enabled "$f" "$n" # a link to a file elsewhere
			elif [[ -L $f ]]; then
				emit_site linked broken "$f" "$n"
			else
				emit_site enabled-only enabled "$f" "$n"
			fi
		done
	fi
	for kind in conf.d http.d servers stream; do
		v=$cd/$kind
		[[ $kind != stream ]] || v=$sdir
		[[ -d $v && ($kind != stream || $sdir != "$cd"/conf.d) ]] || continue
		for f in "$v"/*; do
			[[ -f $f || -L $f ]] || continue
			n=${f##*/}
			st=enabled
			[[ -e $f ]] || st=broken
			case $n in
			*.disabled)
				[[ $st == enabled ]] && st=disabled
				emit_site "$kind" "$st" "$f" "${n%.disabled}"
				;;
			*.conf) emit_site "$kind" "$st" "$f" "$n" ;;
			*) [[ $kind == servers ]] && emit_site "$kind" enabled "$f" "$n" ;;
			esac
		done
	done

	prog_step
	# Config files: the top level of the config dir, snippets, modules.
	local -a cfiles=() ckind=()
	for f in "$cd"/*; do
		[[ -f $f ]] || continue
		cfiles+=("$f")
		if [[ $f == "$conf" ]]; then ckind+=(main); else ckind+=(include); fi
	done
	for f in "$cd"/snippets/* "$cd"/modules-enabled/*; do
		[[ -f $f ]] || continue
		cfiles+=("$f")
		case $f in */snippets/*) ckind+=(snippet) ;; *) ckind+=(module) ;; esac
	done

	# Logs: directives, -V defaults, the usual folders. Deduplicated by path.
	[[ -n $alog ]] && logs+=("access|$alog")
	[[ -n $elog ]] && logs+=("error|$elog")
	for f in /var/log/nginx/* "${prefix%/}/logs/"* /usr/local/var/log/nginx/* /opt/homebrew/var/log/nginx/*; do
		[[ -f $f ]] || continue
		case $f in *.gz | *.bz2 | *.xz | *.zst) continue ;; esac
		case ${f##*/} in *error*) logs+=("error|$f") ;; *) logs+=("access|$f") ;; esac
	done
	local -a lpath=() lkind=()
	local e seen=" "
	for e in ${logs[@]+"${logs[@]}"}; do
		log_path "${e#*|}"
		[[ -n $LP ]] || continue
		# Docker images link access.log to /dev/stdout: not a file to manage.
		[[ -e $LP && ! -f $LP ]] && continue
		case $seen in *" $LP "*) continue ;; esac
		seen+="$LP "
		lpath+=("$LP")
		lkind+=("${e%%|*}")
	done

	prog_step
	# One du for every config file and log that exists.
	local -a ex=()
	for f in ${cfiles[@]+"${cfiles[@]}"} ${lpath[@]+"${lpath[@]}"}; do [[ -e $f ]] && ex+=("$f"); done
	local du_out="" kb p
	((${#ex[@]})) && du_out=$(du -k "${ex[@]}" 2>/dev/null)
	size_of() { # path -> KB from du_out ("" when unknown)
		KB=""
		while IFS=$'\t' read -r kb p; do
			[[ $p == "$1" ]] && KB=$kb && return 0
		done <<<"$du_out"
	}
	local i
	for ((i = 0; i < ${#cfiles[@]}; i++)); do
		size_of "${cfiles[$i]}"
		printf 'C|%s|%s|%s|%s\n' "${ckind[$i]}" "${cfiles[$i]}" "${cfiles[$i]#"$cd"/}" "$KB"
	done
	for ((i = 0; i < ${#lpath[@]}; i++)); do
		size_of "${lpath[$i]}"
		[[ -e ${lpath[$i]} ]] || KB=-1
		printf 'G|%s|%s|%s\n' "${lkind[$i]}" "${lpath[$i]}" "$KB"
	done
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p q r got=0
	S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
	S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
	S_SET=() S_MNT=()
	B_UP=() B_ADDR=() B_OPTS=() B_FILE=() B_LINE=() B_CTX=() B_DOWN=() B_ANS=() O_ZONE=() O_PATH=() O_KB=()
	Y_URL="" Y_HOST="" TR_STATE="" TR_N=() V_ROWS=("${V_BASE[@]}")
	NGX_SMOD=0 NGX_SDIR="" NGX_SHAS=0 NGX_BR=0 NGX_GRP="" NGX_STUB=0 MAINLOG=""
	C_KIND=() C_PATH=() C_NAME=() C_KB=()
	G_KIND=() G_PATH=() G_KB=()
	W_CODE=() W_SITE=() W_AT=() W_TEXT=() T_SITE=() T_PATH=() T_ST=() T_DAYS=() H_KEY=() H_TEXT=()
	TEST="" TEST_MSG="" RUNNING="" NPID="" LINT=""
	NGX=ok NGX_ERR=""
	while IFS="|" read -r tag a b c d e f g h i j k l m n o p q r; do
		case $tag in
		E) NGX=$a NGX_ERR=$b got=1 ;;
		B)
			NGINX_BIN=$a NVER=$b CONF=$c PREFIX=$d PIDF=$e SVC=$f LAYOUT=$g SITE_DIR=$h DCONF=$i ERRLOG=$j
			CD=${CONF%/*}
			got=1
			;;
		S) RUNNING=$a NPID=$b ;;
		T) TEST=$a TEST_MSG=$b ;;
		L) LINT=$a ;;
		K) T_SITE+=("$a") T_PATH+=("$b") T_ST+=("$c") T_DAYS+=("$d") ;;
		W) W_CODE+=("$a") W_SITE+=("$b") W_AT+=("$b:$c") W_TEXT+=("$d") ;;
		H) H_KEY+=("$a") H_TEXT+=("$b  $c: $d") ;;
		U) B_UP[a]=$b B_ADDR[a]=$c B_OPTS[a]=$d B_FILE[a]=$e B_LINE[a]=$f B_CTX[a]=$g B_DOWN[a]=$h B_ANS[a]=$i ;;
		O) O_ZONE+=("$a") O_PATH+=("$b") O_KB+=("$c") V_ROWS+=("Cache $a") ;;
		Y) Y_URL=$a Y_HOST=$b ;;
		M) NGX_SMOD=$a NGX_SDIR=$b NGX_SHAS=$c NGX_BR=$d NGX_GRP=$e NGX_STUB=$f MAINLOG=$g ;;
		F)
			S_KIND+=("$a")
			S_STATE+=("$b")
			S_PATH+=("$c")
			S_NAME+=("$d")
			S_NAMES+=("$e")
			S_LISTEN+=("$f")
			S_SSL+=("${g:-0}")
			S_ROOT+=("$h")
			S_PROXY+=("$i")
			S_CERT+=("$j")
			S_ALOG+=("$k")
			S_ELOG+=("$l")
			S_BLOCKS+=("${m:-0}")
			S_LINK+=("$n")
			S_LOCS+=("${o:-0}")
			S_RET+=("$p")
			S_SET+=("$q")
			S_MNT+=("$r")
			;;
		C)
			C_KIND+=("$a")
			C_PATH+=("$b")
			C_NAME+=("$c")
			C_KB+=("$d")
			;;
		G)
			G_KIND+=("$a")
			G_PATH+=("$b")
			G_KB+=("$c")
			;;
		esac
	done
	((got)) || return 1
	# The lint names the files nginx reads; the sheets know sites.
	for ((i = 0; i < ${#T_SITE[@]}; i++)); do tree_site "${T_SITE[i]}" && T_SITE[i]=$TS || T_SITE[i]=""; done
	for ((i = 0; i < ${#W_SITE[@]}; i++)); do
		W_AT[i]=${W_AT[i]#"$CD"/}
		tree_site "${W_SITE[i]}" && W_SITE[i]=$TS || W_SITE[i]=""
	done
	return 0
}

site_mark() { # site index -> SMK: "" | y | r, what its certificates and the lint say
	local k
	SMK=""
	for ((k = 0; k < ${#T_SITE[@]}; k++)); do
		[[ ${T_SITE[k]} == "$1" ]] || continue
		case ${T_ST[k]} in missing | expired | late | future | "not readable") SMK=r ;; soon) SMK=${SMK:-y} ;; esac
	done
	for ((k = 0; k < ${#W_SITE[@]}; k++)); do
		[[ ${W_SITE[k]} == "$1" ]] && case ${W_CODE[k]} in duplicate | unused) SMK=${SMK:-y} ;; esac
	done
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading nginx config…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the nginx setup — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	traffic)
		TR_STATE=done
		((rc == 0)) && traffic_apply <"$BG_OUT"
		;;
	stat)
		Y_AT=$SECONDS
		if ((rc == 0)); then stat_apply <"$BG_OUT"; fi
		;;
	esac
	return 0
}

sheet_idle() { # lib idle tick: the requests for LOGS, once per scan; the live numbers every 2 s
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB && $NGX == ok ]] || return 1
	if ((SHEET == 2)) && [[ -z $TR_STATE ]] && declare -F al_scan dt_civil >/dev/null; then
		BUSY_MSG="reading the access logs…" JOB=traffic
		bg_start traffic_job || JOB=""
		return 0
	fi
	if ((SHEET == 3)) && [[ -n $Y_URL && $RUNNING == running ]] && sel_gi && ((GI == 6 && SECONDS - Y_AT >= 2)) && command -v curl >/dev/null 2>&1; then
		BUSY_MSG="live…" JOB=stat
		bg_start stat_job || JOB=""
		return 0
	fi
	return 1
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(SITE STATE SCHEME LISTEN:14 "SERVES:36" "SERVER NAMES:36" FILE:36) ;;
	1) COLH=(FILE KIND SIZE PATH:60) ;;
	2) COLH=(LOG SIZE KIND "WRITTEN BY:28" PATH:48) ;;
	3) COLH=(ITEM STATE "") ;;
	4) COLH=(SERVER STATE KIND UPSTREAM:28 OPTIONS:28 "WRITTEN IN:44") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a k
	case $SHEET in
	0)
		a=${S_PROXY[i]:+→ ${S_PROXY[i]}}
		[[ -n $a ]] || a=${S_ROOT[i]}
		[[ -n $a ]] || a=${S_RET[i]:+redirect ${S_RET[i]}}
		ROWC=("${S_LISTEN[i]}" "$a" "${S_NAMES[i]}" "${S_PATH[i]}")
		;;
	1) ROWC=("${C_PATH[i]}") ;;
	2)
		a=""
		for ((k = 0; k < ${#S_NAME[@]}; k++)); do
			log_path "${S_ALOG[k]}"
			if [[ -z $LP || $LP != "${G_PATH[i]}" ]]; then
				log_path "${S_ELOG[k]}"
				[[ -n $LP && $LP == "${G_PATH[i]}" ]] || continue
			fi
			a+="${a:+, }${S_NAME[k]}"
		done
		ROWC=("$a" "${G_PATH[i]}")
		;;
	4) ROWC=("${B_UP[i]:--}" "${B_OPTS[i]}" "${B_FILE[i]#"$CD"/}:${B_LINE[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code aux nocase=0
	CNT=("${#S_NAME[@]}" "${#C_PATH[@]}" "${#G_PATH[@]}" "" "${#B_ADDR[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $NGX == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#S_NAME[@]}; i++)); do
				code=d
				[[ ${S_STATE[$i]} == enabled ]] && code=g
				[[ ${S_STATE[$i]} == broken ]] && code=r
				if [[ $code == g ]]; then
					site_mark "$i"
					code=${SMK:-g}
				fi
				st=${S_STATE[$i]}
				[[ $st != enabled || -z ${S_MNT[i]} ]] || { st="closed" && [[ $code == r ]] || code=y; }
				aux=http
				((S_SSL[i])) && aux=https
				add_row "$i" "${S_NAME[$i]}" "$st" "$code" "$aux" \
					"${S_NAME[$i]} ${S_NAMES[$i]} ${S_LISTEN[$i]} ${S_STATE[$i]} ${S_PROXY[$i]} ${S_ROOT[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#C_PATH[@]}; i++)); do
				code=d
				[[ ${C_KIND[$i]} == main ]] && code=g
				aux="-"
				if [[ -n ${C_KB[$i]} ]]; then
					kb_human "${C_KB[$i]}"
					aux=$KBH
				fi
				add_row "$i" "${C_NAME[$i]}" "${C_KIND[$i]}" "$code" "$aux" "${C_NAME[$i]} ${C_KIND[$i]}"
			done
			;;
		2)
			for ((i = 0; i < ${#G_PATH[@]}; i++)); do
				if [[ ${G_KB[$i]} == -1 ]]; then
					st=missing code=d
				elif [[ -z ${G_KB[$i]} ]]; then
					st="?" code=d
				else
					kb_human "${G_KB[$i]}"
					st=$KBH code=g
					((G_KB[i] >= 102400)) && code=y
				fi
				add_row "$i" "${G_PATH[$i]##*/}" "$st" "$code" "${G_KIND[$i]}" "${G_PATH[$i]} ${G_KIND[$i]}"
			done
			;;
		3)
			for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
				srv_row "$i"
				add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]}"
			done
			;;
		4)
			for ((i = 0; i < ${#B_ADDR[@]}; i++)); do
				be_row "$i"
				aux=direct
				[[ -z ${B_UP[i]} ]] || aux=upstream
				add_row "$i" "${B_ADDR[i]}" "$BE_ST" "$BE_C" "$aux" "${B_ADDR[i]} ${B_UP[i]} $BE_ST ${B_FILE[i]}"
			done
			;;
		esac
	fi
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

srv_row() { # server row -> SR_ST / SR_C, its status word and dot
	SR_ST="" SR_C=d
	case $1 in
	0)
		case $RUNNING in
		running) SR_ST=running SR_C=g ;;
		stopped) SR_ST=stopped ;;
		*) SR_ST=unknown ;;
		esac
		;;
	1)
		SR_ST=reload SR_C=y
		[[ $RUNNING == running ]] || SR_ST="-" SR_C=d
		;;
	2)
		case $TEST in
		ok) SR_ST=ok SR_C=g ;;
		failed) SR_ST=failed SR_C=r ;;
		"no access") SR_ST="no access" SR_C=y ;;
		*) SR_ST="-" ;;
		esac
		;;
	3) SR_ST="nginx -T" ;;
	4) SR_ST=${NVER:--} ;;
	5)
		SR_ST=$LINT
		case $LINT in
		ok)
			SR_C=g
			((${#W_CODE[@]})) && SR_C=y SR_ST="${#W_CODE[@]} found"
			;;
		partly) SR_C=y ;;
		"") SR_ST="-" ;;
		esac
		;;
	6)
		SR_ST="no page"
		[[ -z $Y_URL ]] || SR_ST=on SR_C=g
		[[ -z $Y_ERR ]] || SR_ST="no answer" SR_C=y
		[[ $RUNNING == running ]] || SR_ST="-" SR_C=d
		;;
	*)
		SR_ST="?" SR_C=d
		[[ -z ${O_KB[$1 - ${#V_BASE[@]}]} ]] || { kb_human "${O_KB[$1 - ${#V_BASE[@]}]}" && SR_ST=$KBH SR_C=g; }
		;;
	esac
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=edit
	if [[ $NGX != ok ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="new site"
		return
	fi
	case $SHEET in
	0) [[ ${S_STATE[$GI]} == broken ]] && PRIM="remove the link" ;;
	2) PRIM=open ;;
	3)
		case $GI in
		0) if [[ $RUNNING == running ]]; then PRIM=stop; else PRIM=start; fi ;;
		1) PRIM="test + reload" ;;
		2) PRIM=test ;;
		3 | 4 | 5) PRIM=view ;;
		6) if [[ -n $Y_URL ]]; then PRIM=refresh; else PRIM="add the page"; fi ;;
		*) PRIM="empty it" ;;
		esac
		;;
	esac
}

det_missing() {
	if [[ $NGX == pending ]]; then
		det_head "nginx"
		DL+=("${TX}Reading the nginx setup…${R}")
		return
	fi
	det_head "nginx not found"
	dl_wrap "$TX" "No nginx binary on PATH (or in /usr/sbin) and no nginx.conf in the usual places. Install it, or point NGINX_BIN / NGINX_CONF at it, then press r."
	DL+=("")
	DL+=("${DI}Debian/Ubuntu  sudo apt install nginx${R}")
	DL+=("${DI}Fedora/RHEL    sudo dnf install nginx${R}")
	DL+=("${DI}Alpine         sudo apk add nginx${R}")
	DL+=("${DI}macOS          brew install nginx${R}")
	DL+=("${DI}Windows        nginx.org/en/download.html${R}")
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no sites${R}")
		DL+=("")
		if [[ -n $SITE_DIR ]]; then
			dl_wrap "$TX" "New sites go to ${SITE_DIR}."
			DL+=("")
			dl_keys "i|new site" "I|import a file"
		else
			dl_wrap "$TX" "This setup keeps its servers in ${CONF##*/} itself (no sites-available or conf.d folder). Edit it on the CONFIG sheet."
		fi
		;;
	1) DL+=("${DI}no config files${R}") ;;
	4)
		DL+=("${DI}nothing behind nginx${R}")
		DL+=("")
		dl_wrap "$TX" "Servers of upstream blocks and the targets of proxy_pass, fastcgi_pass and the like appear here, with whether they answer."
		;;
	2)
		DL+=("${DI}no log files found${R}")
		DL+=("")
		dl_wrap "$TX" "Logs listed in access_log / error_log and the usual log folders appear here."
		;;
	esac
}

jump_to() { # site index -> JT : ssl when the site has a certificate
	JT=""
	((SHEET == 0 && S_SSL[$1])) && [[ ${S_STATE[$1]} != broken ]] && JT=ssl
	return 0
}

det_site() {
	local i=$1 code=d st=${S_STATE[$1]} act=edit k w
	det_head "${S_NAME[$i]}"
	[[ $st == enabled ]] && code=g
	[[ $st == broken ]] && code=r
	det_state "$code" "$st"
	if [[ $st == broken ]]; then
		det_field link "${S_LINK[$i]:--}"
		det_field file "${S_PATH[$i]}"
		DL+=("${RE}the linked file is gone — nginx -t fails while it is listed${R}")
		cta_mark
		dl_cta "$code" "$st" "remove the link"
		dl_keys "d|remove link" "I|import" "R|reload"
		return
	fi
	if [[ -n ${S_MNT[i]} ]]; then
		dl_wrap "$YE" "In maintenance: visitors get the code 503."
		mark_val "${S_MNT[i]}" allow
		[[ -z $V ]] || det_list "open for" "$V" ","
	fi
	det_sub "server"
	det_list names "${S_NAMES[$i]}" " "
	det_list listen "${S_LISTEN[$i]}" " "
	if ((S_SSL[i])); then
		det_field tls "yes"
		[[ -n ${S_CERT[$i]} ]] && det_field cert "${S_CERT[$i]}"
		for ((k = 0; k < ${#T_SITE[@]}; k++)); do
			[[ ${T_SITE[k]} == "$i" ]] || continue
			cert_word "${T_ST[k]}" "${T_DAYS[k]}"
			if [[ ${T_PATH[k]} == "${S_CERT[$i]}" ]]; then w=$CW; else w="${T_PATH[k]##*/}: $CW"; fi
			case $CWC in r) DL+=("${RE}${w:0:DET_W}${R}") ;; y) DL+=("${YE}${w:0:DET_W}${R}") ;; *) det_field "" "$w" ;; esac
		done
	else
		det_field tls "no"
	fi
	((S_BLOCKS[i] > 1)) && det_field servers "${S_BLOCKS[$i]} server blocks"
	((${S_LOCS[i]:-0})) && det_field location "${S_LOCS[$i]} block(s)"
	# Every root and proxy target in the file, not only the first.
	if [[ -n ${S_PROXY[$i]}${S_ROOT[$i]}${S_RET[$i]:-} ]]; then
		det_sub "serves"
		[[ -n ${S_PROXY[$i]} ]] && det_list proxy "${S_PROXY[$i]}" " "
		[[ -n ${S_ROOT[$i]} ]] && det_list root "${S_ROOT[$i]}" " "
		[[ -n ${S_RET[$i]:-} ]] && det_field redirect "${S_RET[$i]}"
	fi
	det_sub "files"
	det_field file "${S_PATH[$i]}"
	[[ -n ${S_LINK[$i]} ]] && det_field link "${S_LINK[$i]}"
	local lk
	if [[ -n ${S_ALOG[$i]} ]]; then
		det_field access "${S_ALOG[$i]}"
		log_kb "${S_ALOG[$i]}" && lk=$LKB && kb_human "$lk" && det_field "" "$KBH on disk"
	fi
	if [[ -n ${S_ELOG[$i]} ]]; then
		det_field errors "${S_ELOG[$i]}"
		log_kb "${S_ELOG[$i]}" && lk=$LKB && kb_human "$lk" && det_field "" "$KBH on disk"
	fi
	det_last "${S_PATH[$i]}"
	if [[ -n ${S_SET[i]} ]]; then
		det_sub "settings (S)"
		for k in headers hsts gzip rate body cache allow deny login; do
			mark_val "${S_SET[i]}" "$k"
			case $k:$V in *: | *:n | *:off) continue ;; login:*) V="a user and a password" ;; rate:*/m) V="${V%/m} requests a minute" ;; rate:*) V+=" requests a second" ;; *:y) V=on ;; esac
			det_field "$k" "$V"
		done
	fi
	if log_of "$i" && [[ -n ${TR_N[LI]:-} ]]; then
		det_sub "requests, 24 hours"
		det_traffic "$LI"
	fi
	w=0
	for ((k = 0; k < ${#W_SITE[@]}; k++)); do
		[[ ${W_SITE[k]} == "$i" ]] || continue
		((w++)) || det_sub "lint"
		dl_wrap "$YE" "line ${W_AT[k]##*:}: ${W_TEXT[k]}"
	done
	[[ -r ${S_PATH[$i]} ]] || DL+=("${YE}not readable — values need root${R}")
	cta_mark
	dl_cta "$code" "$st" "$act"
	jump_to "$i"
	case ${S_KIND[$i]} in
	main | enabled-only) dl_keys "v|view" "S|settings" "M|maintenance" "V|requests" "L|logs" "P|ask it" "A|https" "D|changes" "U|restore" "R|reload" "T|test" ${JT:+"O|open $JT"} ;;
	linked) dl_keys "v|view" "S|settings" "M|maintenance" "V|requests" "L|logs" "P|ask it" "A|https" "D|changes" "U|restore" "d|remove link" "C|copy" "R|reload" ${JT:+"O|open $JT"} ;;
	*)
		if [[ $st == enabled ]]; then
			dl_keys "t|disable" "S|settings" "M|maintenance" "V|requests" "v|view" "L|logs" "P|ask it" "A|https" "D|changes" "U|restore" "C|copy" "n|rename" "d|remove" "R|reload" ${JT:+"O|open $JT"}
		else
			dl_keys "t|enable" "S|settings" "v|view" "A|https" "D|changes" "U|restore" "C|copy" "n|rename" "d|remove" "R|reload" ${JT:+"O|open $JT"}
		fi
		;;
	esac
}

det_last() { # file : the last change made here
	local k
	site_key "$1"
	for ((k = 0; k < ${#H_KEY[@]}; k++)); do [[ ${H_KEY[k]} == "$KEY" ]] && det_field changed "${H_TEXT[k]}"; done
	return 0
}

det_config() {
	local i=$1 code=d
	det_head "${C_NAME[$i]}"
	[[ ${C_KIND[$i]} == main ]] && code=g
	det_state "$code" "${C_KIND[$i]}"
	det_field file "${C_PATH[$i]}"
	if [[ -n ${C_KB[$i]} ]]; then
		kb_human "${C_KB[$i]}"
		det_field size "$KBH"
	fi
	[[ ${C_KIND[$i]} == main ]] && dl_wrap "$TX" "The main config. Sites and the files on this sheet are pulled in by its include lines."
	det_last "${C_PATH[$i]}"
	[[ -r ${C_PATH[$i]} ]] || DL+=("${YE}not readable — v asks for sudo${R}")
	cta_mark
	dl_cta "$code" "${C_KIND[$i]}" "edit"
	dl_keys "v|view" "D|changes" "U|restore" "T|test" "R|reload"
}

log_kb() { # directive path -> LKB, the size of that log on the LOGS sheet; 1 when unknown
	local k
	LKB=""
	log_path "$1"
	[[ -n $LP ]] || return 1
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_PATH[$k]} == "$LP" ]] || continue
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || return 1
		LKB=${G_KB[$k]}
		return 0
	done
	return 1
}

det_log_users() { # log index : the sites whose access_log / error_log is this file
	local i=$1 k list="" NL=$'\n'
	for ((k = 0; k < ${#S_NAME[@]}; k++)); do
		log_path "${S_ALOG[$k]}"
		if [[ -n $LP && $LP == "${G_PATH[$i]}" ]]; then
			list+="${list:+$NL}${S_NAME[$k]}"
			continue
		fi
		log_path "${S_ELOG[$k]}"
		[[ -n $LP && $LP == "${G_PATH[$i]}" ]] && list+="${list:+$NL}${S_NAME[$k]}"
	done
	[[ -n $list ]] && det_list "site" "$list" "$NL"
	return 0
}

det_log_sizes() { # log index : this log among the largest logs (one scale, selection in accent)
	# Logs are a short list (tens), so the ranking is cheap per frame.
	local i=$1 k j top n=${#G_PATH[@]} have=0 code
	local -a order=() items=()
	for ((k = 0; k < n; k++)); do
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] && have=$((have + 1))
	done
	((have > 1)) || return 0
	for ((j = 0; j < 6 && j < have; j++)); do
		top=-1
		for ((k = 0; k < n; k++)); do
			[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || continue
			[[ " ${order[*]-} " == *" $k "* ]] && continue
			if ((top < 0)); then top=$k; elif ((G_KB[k] > G_KB[top])); then top=$k; fi
		done
		order+=("$top")
	done
	if [[ ${G_KB[$i]} =~ ^[0-9]+$ && " ${order[*]} " != *" $i "* ]]; then
		order[${#order[@]} - 1]=$i
	fi
	det_sub "largest logs"
	for k in "${order[@]}"; do
		kb_human "${G_KB[$k]}"
		code=c
		((G_KB[k] >= 102400)) && code=y
		((k == i)) && code=a
		items+=("${G_PATH[$k]##*/}|${G_KB[$k]}|$KBH|$code")
	done
	det_bars 0 "${items[@]}"
}

det_traffic() { # log index : the last 24 hours, as far as they were read
	local i=$1 c1 c2 c3 c4 c5
	read -r c1 c2 c3 c4 c5 <<<"${TR_C[i]}"
	if ((TR_N[i] == 0)); then
		det_field requests 0
		return
	fi
	det_spark_row "per hour" "TR_H[$i]" "${TR_H[i]##* }" 0
	det_spark_row "4xx+5xx" "TR_HE[$i]" "${TR_HE[i]##* }" 0 r
	det_stack status "2xx|$c2|g" "3xx|$c3|c" "4xx|$c4|y" "5xx|$c5|r" "1xx|$c1|d"
}
det_requests() { # log index : sheet LOGS
	local i=$1 k t a b c d list
	local -a bars
	if [[ -z ${TR_N[i]:-} ]]; then
		if [[ ${G_KB[i]} != -1 && ${G_KB[i]:-0} != 0 ]]; then
			if [[ $TR_STATE != done ]]; then dl_wrap "$DI" "reading its requests…"; else dl_wrap "$DI" "Its requests were not read: V reads them, with sudo when that is needed."; fi
		fi
		return
	fi
	det_sub "requests, 24 hours"
	det_field requests "${TR_N[i]}"
	((TR_UN[i] == 0)) || det_field unread "${TR_UN[i]} lines in another format"
	det_traffic "$i"
	for k in "E:addresses with errors" "F:failed paths" "S:slowest (ms)" "P:paths" "I:addresses" "G:programs"; do
		bars=() list=${TR_TOP[i]:-}
		while [[ -n $list ]]; do
			IFS=$US read -r t a b c d <<<"${list%%$'\n'*}"
			list=${list#*$'\n'}
			[[ $t == "${k%%:*}" ]] && ((${#bars[@]} < 5)) || continue
			case $t in P | S) c=$d ;; F) c="$b $c" ;; G) c=$b ;; E) a=$((a + b)) ;; esac
			ctl_clean c "$c"
			bars+=("${c//|//}|$a|$a|c")
		done
		((${#bars[@]})) || continue
		det_sub "${k#*:}"
		det_bars 0 "${bars[@]}"
	done
}
det_upstream() { # backend index
	local i=$1 k up=${B_UP[$1]}
	det_head "${B_ADDR[i]}"
	be_row "$i"
	det_state "$BE_C" "$BE_ST"
	if [[ -n $up ]]; then
		det_field upstream "$up"
		[[ -z ${B_OPTS[i]} ]] || det_field options "${B_OPTS[i]}"
	else det_field kind "a target in the site itself"; fi
	((B_DOWN[i])) && [[ ${B_ANS[i]} != "not asked" ]] && det_field asked "${B_ANS[i]/up/it answers}"
	det_field file "${B_FILE[i]}"
	det_field line "${B_LINE[i]}"
	case ${B_ANS[i]} in
	"no answer") ((B_DOWN[i])) || dl_wrap "$RE" "No connection within 2 seconds: nginx answers 502 or 504 when it has no other server." ;;
	"not asked") dl_wrap "$DI" "Not asked: only TCP addresses and sockets in a folder that can be seen are tried." ;;
	esac
	if [[ -n $up ]]; then
		be_users "$up"
		[[ -z $V ]] || det_list "used by" "$V" ", "
		det_sub "servers of $up"
		for ((k = 0; k < ${#B_UP[@]}; k++)); do
			[[ ${B_UP[k]} == "$up" && ${B_CTX[k]} == "${B_CTX[i]}" ]] || continue
			be_row "$k"
			det_field "" "${B_ADDR[k]} · $BE_ST"
		done
		be_row "$i"
	fi
	cta_mark
	dl_cta "$BE_C" "$BE_ST" "edit the file"
	if [[ -z $up ]]; then
		dl_keys "v|view the file" "r|ask again"
	elif ((B_DOWN[i])); then dl_keys "t|back into the upstream" "v|view the file" "r|ask again"; else dl_keys "t|take it out (down)" "v|view the file" "r|ask again"; fi
}
det_log() {
	local i=$1 code=g st
	det_head "${G_PATH[$i]##*/}"
	det_field file "${G_PATH[$i]}"
	det_field kind "${G_KIND[$i]} log"
	if [[ ${G_KB[$i]} == -1 ]]; then
		code=d st=missing
		det_state d "missing — nginx creates it on first write"
	else
		if [[ -n ${G_KB[$i]} ]]; then
			kb_human "${G_KB[$i]}"
			st=$KBH
		else
			st="?"
		fi
		((${G_KB[i]:-0} >= 102400)) && code=y
		det_state "$code" "$st"
		((${G_KB[i]:-0} >= 102400)) && dl_wrap "$DI" "Large: x empties it (nginx keeps writing to the same file)."
	fi
	[[ ${G_KIND[i]} != access ]] || det_requests "$i"
	det_log_users "$i"
	det_log_sizes "$i"
	cta_mark
	dl_cta "$code" "${G_KIND[$i]}" "open it, newest lines first"
	if [[ ${G_KIND[i]} == access ]]; then dl_keys "V|requests" "v|view" "x|empty file"; else dl_keys "v|view" "x|empty file"; fi
}

det_overview() { # the whole setup at a glance: site states, TLS share, log space
	local k ne=0 nd=0 nb=0 nt=0 lt=0 ln=0
	((${#S_NAME[@]})) || return 0
	for ((k = 0; k < ${#S_NAME[@]}; k++)); do
		case ${S_STATE[$k]} in
		broken) nb=$((nb + 1)) ;;
		disabled) nd=$((nd + 1)) ;;
		*) ne=$((ne + 1)) ;;
		esac
		((S_SSL[k])) && nt=$((nt + 1))
	done
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do
		[[ ${G_KB[$k]} =~ ^[0-9]+$ ]] || continue
		lt=$((lt + G_KB[k]))
		ln=$((ln + 1))
	done
	det_sub "setup"
	det_stack sites "enabled|$ne|g|$ne" "disabled|$nd|d|$nd" "broken|$nb|r|$nb"
	det_stack tls "https|$nt|c|$nt" "http|$((${#S_NAME[@]} - nt))|d|$((${#S_NAME[@]} - nt))"
	if ((ln)); then
		kb_human "$lt"
		det_field logs "$KBH in $ln file(s)"
	fi
}

det_server() {
	local i=$1
	det_head "${V_ROWS[$i]}"
	srv_row "$i"
	case $i in
	0)
		det_state "$SR_C" "$SR_ST${NPID:+ · pid $NPID}"
		det_field manager "$SVC"
		det_overview
		;;
	1) dl_wrap "$TX" "Tests the config first and reloads only when the test passes: workers pick up the new config, open connections finish on the old one." ;;
	2)
		det_state "$SR_C" "$SR_ST"
		[[ -n $TEST_MSG ]] && dl_wrap "$DI" "$TEST_MSG"
		[[ $TEST == "no access" ]] && dl_wrap "$TX" "The test needs root here; Enter runs it with sudo."
		;;
	3) dl_wrap "$TX" "nginx -T: the whole config with every include expanded, in a pager." ;;
	4) dl_wrap "$TX" "nginx -V: version, build options and compiled-in modules." ;;
	5)
		det_state "$SR_C" "$SR_ST"
		case $LINT in
		partly) dl_wrap "$TX" "A part of the config is not readable without root; Enter reads it with sudo." ;;
		"test fails") dl_wrap "$TX" "nginx refuses the config: see Config test first." ;;
		*) dl_wrap "$TX" "What nginx -t does not say: names served twice, blocks that never get a request, a missing default_server, old TLS versions, the version in every answer, root inside locations." ;;
		esac
		for ((i = 0; i < ${#W_CODE[@]}; i++)); do dl_wrap "$DI" "${W_CODE[i]}  ${W_AT[i]}"; done
		;;
	6)
		det_state "$SR_C" "$SR_ST"
		if [[ -n $Y_ERR ]]; then
			det_field page "$Y_URL"
			dl_wrap "$YE" "$Y_ERR"
		elif [[ -z $Y_URL ]]; then
			dl_wrap "$TX" "nginx has no status page (stub_status) that can be asked from here. Enter adds one: a small site on 127.0.0.1, for this machine only."
		else
			det_field page "$Y_URL"
			if [[ -n $Y_ACT ]]; then
				det_spark_row "requests" Y_H "${Y_RATE:-…}/s" 0
				det_spark_row "connect." Y_HC "$Y_ACT" 0
				det_stack now "working|$((Y_RD + Y_WR))|g" "waiting|$Y_WA|d"
				det_field total "$Y_REQ requests since the start"
				((Y_LOST == 0)) || det_field dropped "$Y_LOST connections: worker_connections is too small"
			fi
		fi
		;;
	[7-9] | [1-9][0-9]*)
		det_state "$SR_C" "$SR_ST"
		det_field folder "${O_PATH[i - ${#V_BASE[@]}]}"
		dl_wrap "$TX" "Answers that nginx keeps, so that the server behind it is not asked again. Enter or c counts them and deletes them after a question."
		[[ -n ${O_KB[i - ${#V_BASE[@]}]} ]] || dl_wrap "$DI" "Its size needs root; c counts it."
		;;
	esac
	DL+=("")
	det_field version "${NVER:--}"
	det_field binary "${NGINX_BIN:--}"
	det_field config "${CONF:--}"
	det_field layout "$LAYOUT"
	[[ -n $SUDO ]] && det_field root "sudo (asks when needed)"
	cta_mark
	prim_label
	dl_cta "$SR_C" "${SR_ST:-ready}" "$PRIM"
	dl_keys "t|start/stop" "R|reload" "T|test"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $NGX != ok ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_site "$GI" ;;
	1) det_config "$GI" ;;
	2) det_log "$GI" ;;
	3) det_server "$GI" ;;
	4) det_upstream "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|on/off" "i|new" "I|import" "d|remove" "R|reload" "S|settings" "M|maintenance" "A|https" "P|ask it" "V|requests" "C|copy" "n|rename" "L|logs" "v|view" "D|changes" "U|restore" "T|test") ;;
	1) KK=("v|view" "D|changes" "U|restore" "R|reload" "T|test") ;;
	2) KK=("V|requests" "x|empty" "v|view" "R|reload") ;;
	3)
		KK=("t|start/stop" "R|reload" "T|test")
		((${#O_ZONE[@]} == 0)) || KK+=("c|empty cache")
		;;
	4) KK=("t|down/up" "v|view" "r|ask again" "R|reload" "T|test") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} enabled  ${R}${YE}●${R}${DI} look at it  ${R}${DI}○ disabled  ${R}${RE}●${R}${DI} broken${R}"
		ST_P="  ● enabled  ● look at it  ○ disabled  ● broken"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} main config  ${R}${DI}○ included file${R}"
		ST_P="  ● main config  ○ included file"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} log  ${R}${YE}●${R}${DI} over 100M  ${R}${DI}○ missing${R}"
		ST_P="  ● log  ● over 100M  ○ missing"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} answers  ${R}${RE}●${R}${DI} no answer  ${R}${DI}○ down, or not asked${R}"
		ST_P="  ● answers  ● no answer  ○ down, or not asked"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● ok  ● attention  ● failed"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	for ((i = 0; i < ${#S_STATE[@]}; i++)); do [[ ${S_STATE[$i]} == enabled ]] && n=$((n + 1)); done
	CNP="${COUNT} shown  ·  ${n} enabled"
}

header_right2() { # cols -> H2 / H2P
	case $NGX in
	ok)
		H2P="nginx ${NVER:-?}  ·  ${RUNNING:-unknown}"
		if [[ $RUNNING == running ]]; then
			H2="${DI}nginx ${NVER:-?}  ·  ${R}${GR}running${R}"
		else
			H2="${DI}nginx ${NVER:-?}  ·  ${R}${YE}${RUNNING:-unknown}${R}"
		fi
		;;
	pending)
		H2P="nginx …"
		H2="${DI}${H2P}${R}"
		;;
	*)
		H2P="nginx not found"
		H2="${RE}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	case $NGX in
	ok) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
	pending) EMSG="reading the nginx setup…" ;;
	*) EMSG="nginx not found — install it, then press r" ;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	w_root | r_root)
		if [[ $1 == w_root ]] && writable "$2"; then
			:
		elif [[ $1 == r_root && -r $2 ]]; then
			:
		else
			pre=${SUDO:+sudo }
		fi
		shift 2
		;;
	esac
	SHOWN=$pre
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}sites${R}          ${B}t${R} enable/disable ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
		"               ${B}i${R} new site ${DI}·${R} ${B}I${R} import a file you have"
		"               ${B}C${R} copy ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}L${R} logs"
		"               ${B}A${R} HTTPS with a certificate ${DI}·${R} ${B}O${R} the ssl tool"
		"               ${B}P${R} ask the site, here, without DNS"
		"               ${B}S${R} settings: headers, limits, login ${DI}·${R} ${B}M${R} maintenance"
		"               ${B}V${R} its requests ${DI}(also on logs)${R}"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
		"${A}both${R}           ${B}D${R} last change, history ${DI}·${R} ${B}U${R} restore a backup"
		"${A}logs${R}           ${B}Enter${R} open ${DI}·${R} ${B}v${R} view ${DI}·${R} ${B}x${R} empty the file"
		"${A}server${R}         ${B}t${R} start/stop ${DI}·${R} ${B}Enter${R} run the row ${DI}·${R} ${B}c${R} empty a cache"
		"${A}upstreams${R}      ${B}t${R} take a server out, or back in"
		"${A}any sheet${R}      ${B}R${R} test + reload ${DI}·${R} ${B}T${R} config test"
		"${A}changes${R}        are backed up and tested; taken back if it fails"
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
need_ngx() { # 0 when nginx was found, else a toast
	[[ $NGX == ok ]] && return 0
	if [[ $NGX == pending ]]; then toast "still reading the nginx setup…" "$YE"; else toast "nginx not found — install it, then press r" "$RE"; fi
	return 1
}

need_bin() {
	need_ngx || return 1
	[[ -n $NGINX_BIN ]] && return 0
	toast "no nginx binary found — only files can be edited" "$RE"
	return 1
}

# The test that guards every change. Runs with sudo when the plain test could
# not read everything (pid file, logs, certificates).
test_cmd() { # -> TC (array): the nginx -t command line
	ngx_cmd
	TC=("${NC[@]}" -t)
	if [[ -n $SUDO && $TEST != ok && $SVC != brew ]]; then TC=(as_root "${TC[@]}"); fi
}

svc_cmd() { # verb -> SC (array): start | stop | reload | restart
	ngx_cmd
	case $SVC in
	systemd) SC=(as_root systemctl "$1" nginx) ;;
	openrc) SC=(as_root rc-service nginx "$1") ;;
	brew)
		if [[ $1 == reload ]]; then SC=("${NC[@]}" -s reload); else SC=(brew services "$1" nginx); fi
		;;
	windows)
		case $1 in
		start) SC=(win_start) ;;
		stop) SC=("${NC[@]}" -s quit) ;;
		reload) SC=("${NC[@]}" -s reload) ;;
		*) SC=(win_restart) ;;
		esac
		;;
	*)
		case $1 in
		start) SC=(as_root "${NC[@]}") ;;
		stop) SC=(as_root "${NC[@]}" -s quit) ;;
		reload) SC=(as_root "${NC[@]}" -s reload) ;;
		*) SC=(direct_restart) ;;
		esac
		;;
	esac
}

# nginx for Windows runs in the foreground of its console: start it detached
# from its own folder, so relative paths in nginx.conf resolve.
win_start() {
	(cd -- "$PREFIX" && MSYS_NO_PATHCONV=1 cmd.exe /c start "" /min nginx.exe)
}
win_restart() {
	ngx_cmd
	"${NC[@]}" -s quit
	sleep 1
	win_start
}
direct_restart() {
	ngx_cmd
	as_root "${NC[@]}" -s quit
	sleep 1
	as_root "${NC[@]}"
}

test_reload() { # the body of R: test, then reload only when it passed (a background job: no sudo)
	local SUDO=""
	test_cmd
	"${TC[@]}" || return 1
	run_state "$PIDF" "$SVC"
	NPID=$PID
	reload_mark
	svc_cmd reload
	"${SC[@]}" || return 1
	took_it && return 0
	printf '%s\n' "$LIVE_WHY" >&2
	return 1
}

# --- A change of the config: all of it or nothing (NGX-1) ------------------------------
# tx_begin ACTION FILE; tx_put / tx_copy / tx_del / tx_move / tx_link / tx_unlink …;
# tx_end "what was done". Every step is noted with its way back before it is made.
# tx_end runs nginx -t and, after a yes, the reload; when one fails every step is taken
# back, through lib/files.sh like the change itself. Never write the config another way.
TXS=()
TX_ACT="" TX_FILE=""
TX_STAY=0 TX_WHY="" # an edit that failed stays on its screen: it can be corrected
TX_STUCK=0          # an undo that did not work out: said, and the action ends
TX_LIVE=0           # the running nginx was told about the change
TX_OFF=0            # the file belongs to a site that is off: nothing to reload
PRE="" PRE_MSG=""   # the config test before the change: ok | failed | no access
WHY=""

tx_begin() { # action file
	TXS=() TX_LIVE=0 TX_STUCK=0 TX_WHY="" TX_OFF=0 TX_ACT=$1 TX_FILE=$2 PRE=ok PRE_MSG=""
	local out
	[[ -n $NGINX_BIN ]] || return 0
	# Said now, so that a failure later is not blamed on this change.
	test_cmd
	out=$("${TC[@]}" 2>&1) && return 0
	PRE=failed
	[[ $out == *"Permission denied"* || $out == *"Operation not permitted"* ]] && PRE="no access"
	test_line "$out"
	PRE_MSG=$TL
}
test_line() { # nginx -t output -> TL, the line that says why
	local l
	TL=""
	while IFS= read -r l; do
		l=${l%$'\r'}
		case $l in *"[emerg]"* | *"[alert]"*) TL=${l#nginx: } && return ;; esac
		[[ -n $TL || $l == *"[warn]"* ]] || TL=${l#nginx: }
	done <<<"$1"
}

site_key() { KEY=${1%.disabled}; } # file -> KEY: a site has one name here, on or off
back_dir() { # file -> WF_DIR for it; the folder's name is the path, so U knows where a copy belongs
	local p
	site_key "$1"
	# "=" first: a name that starts with digits must not look like one of the codes.
	p=${KEY//=/=e}
	p=${p//%/=p}
	p=${p//:/=c}
	WF_DIR=$BACKUPS/${p//\//%}
}
back_path() { # folder-name -> V, the path it stands for
	V=${1//%//}
	V=${V//=c/:}
	V=${V//=p/%}
	V=${V//=e/=}
}
save() { # file [key] : a copy in the backups (-> WF_MADE), for key's folder
	back_dir "${2:-$1}"
	[[ -z $GATE ]] || return 0
	# A toolbox that root installed: its folder is made as root, readable, the copies are not.
	[[ -d $WF_DIR ]] || mkdir -p "$WF_DIR" 2>/dev/null || { [[ -n $SUDO ]] && as_root mkdir -p "$WF_DIR"; }
	wf_save "$1" || return 1
	# 600, or less when the file itself may not even be written by its owner.
	case ${WF_OWN:-} in [45]??\ *) w_root "$WF_MADE" chmod 400 "$WF_MADE" 2>/dev/null ;; esac
	return 0
}
sum_of() { # file -> SUM
	SUM=$(r_root "$1" cat -- "$1" 2>/dev/null | cksum)
}
tx_put() { # new-content target [mode owner, when it is a new file]
	if [[ -n $GATE ]]; then
		back_dir "$2"
	elif wf_there "$2"; then
		save "$2" || return 1
		TXS+=("put|$WF_MADE|$2")
	else
		back_dir "$2"
		TXS+=("rm|$2|")
	fi
	if [[ -n ${3:-} ]]; then wf_do "write $2" put "$2" "$1" "$3" "${4:-}"; else wf_set "$1" "$2"; fi || return 1
	[[ -n $GATE ]] || wf_trim "$2" "$1"
}
taken() { # path : 0 = something is there; said
	wf_there "$1" || [[ -L $1 ]] || return 1
	printf '  %s✖ %s is already there.%s\n' "$RE" "$1" "$R"
	cli_done 1
}
tx_copy() { # from to : with the mode and owner of the first
	taken "$2" && return 1
	if [[ -n $GATE ]]; then
		wf_set "$1" "$2"
		return
	fi
	save "$1" "$2" || return 1
	TXS+=("rm|$2|")
	wf_set "$WF_MADE" "$2" || return 1
	wf_trim "$1" ""
}
tx_move() { # from to (the same folder)
	taken "$2" && return 1
	if [[ -z $GATE ]]; then
		if [[ ! -L $1 ]]; then
			save "$1" "$2" || return 1
			wf_trim "$1" ""
		fi
		TXS+=("mv|$2|$1")
	fi
	wf_mv "$1" "${2##*/}"
}
tx_del() { # file : its copy in the backups stays
	if [[ -z $GATE ]]; then
		save "$1" || return 1
		TXS+=("put|$WF_MADE|$1")
	fi
	wf_rm "$1" || return 1
	[[ -n $GATE ]] || wf_trim "$1" ""
}
tx_keepcopy() { # file : its text, before a step that only changes a link to it
	[[ -z $GATE ]] || return 0
	save "$1" && wf_trim "$1" ""
}
tx_link() { # target link
	taken "$2" && return 1
	[[ -n $GATE ]] || TXS+=("rm|$2|")
	wf_ln "$1" "$2"
}
tx_unlink() { # link
	[[ -n $GATE ]] || TXS+=("ln|$1|$(readlink "$1")")
	wf_rm "$1"
}
tx_undo() { # 1 = something could not be put back
	local i k a b x rc=0
	[[ -z $GATE ]] || return 1
	((${#TXS[@]})) || return 0
	printf '\n  %sEvery step is taken back:%s\n' "$YE" "$R"
	for ((i = ${#TXS[@]} - 1; i >= 0; i--)); do
		IFS='|' read -r k a b <<<"${TXS[i]}"
		case $k in
		put)
			back_dir "$b"
			WF_DIR=${a%/*} # wf_set reads the old mode and owner there
			sum_of "$a"
			x=$SUM
			sum_of "$b"
			# Not written at all (a full disk): nothing to do.
			if [[ $x != "$SUM" || $SUM == *" 0" ]] || ! wf_there "$b"; then wf_set "$a" "$b" || rc=1; fi
			;;
		rm) if wf_there "$a" || [[ -L $a ]]; then wf_rm "$a" || rc=1; fi ;;
		mv) if { wf_there "$a" || [[ -L $a ]]; } && ! wf_there "$b"; then wf_mv "$a" "${b##*/}" || rc=1; fi ;;
		ln) [[ -L $a ]] || wf_ln "$b" "$a" || rc=1 ;;
		esac
	done
	TXS=()
	return $rc
}
hist() { # outcome : one line about this change (D shows them)
	local t l
	[[ -z $GATE && -n $TX_FILE ]] || return 0
	site_key "$TX_FILE"
	t=$(date '+%Y-%m-%d %H:%M:%S')
	l="$t|$TX_ACT|$KEY|${1//[|[:cntrl:]]/ }"
	if [[ -d $BACKUPS ]] || mkdir -p "$BACKUPS" 2>/dev/null || { [[ -n $SUDO ]] && as_root mkdir -p "$BACKUPS"; }; then
		# shellcheck disable=SC2016
		w_root "$BACKUPS/history.log" sh -c 'umask 022; printf "%s\n" "$2" >>"$1"
			[ "$(wc -l <"$1")" -le 600 ] || { tail -n 400 "$1" >"$1.tmp" && mv -f "$1.tmp" "$1"; }' sh "$BACKUPS/history.log" "$l" 2>/dev/null
	fi
	return 0
}
tx_keep() { # outcome : the change stays
	hist "$1"
	TXS=() TX_LIVE=0
}
tx_stop() { # signal-number : TERM or HUP while a change is open: an untested file never stays
	trap '' INT TERM HUP
	((${#TXS[@]} == 0)) || { tx_undo && hist "taken back: interrupted"; }
	trap : INT TERM HUP
	((TX_LIVE)) && come_back
	[[ -z ${TMPF:-} ]] || rm -f -- "$TMPF"
	((CLI_ON)) || on_signal
	bg_cleanup
	exit $((128 + $1))
}
tx_fail() { # why : take it back and close the screen
	local why=$1 live=$TX_LIVE
	printf '\n  %s✖ %s%s\n' "$RE" "$why" "$R"
	cli_done 1
	TX_WHY=$why
	if [[ -n $GATE ]]; then
		term_close "nothing changed"
	elif ! tx_undo; then
		TX_STUCK=1
		hist "FAILED and not all of it taken back: $why"
		term_close "$why, and not every file could be put back: look at the screen above (copies: $BACKUPS)" "$RE"
	else
		hist "taken back: $why"
		if ((live)) && ! come_back; then
			TX_LIVE=0 TX_STUCK=1
			term_close "$why. The old files are back, but nginx $LIVE_WHY: look at its error log now" "$RE"
		else
			TX_LIVE=0
			((TX_STAY)) || term_close "nothing changed: $why" "$RE"
		fi
	fi
	return 1
}
tx_end() { # done-text : test, offer the reload, look whether nginx took it. 0 = the change stays
	local a w
	if ((${#TXS[@]} == 0)) && [[ -z $GATE ]]; then
		term_close "nothing changed"
		return 1
	fi
	if [[ -z $NGINX_BIN ]]; then
		printf '\n  %sno nginx binary — skipping the config test.%s\n' "$DI" "$R"
		tx_keep "not tested"
		term_close "$1 — not tested: no nginx binary" "$YE"
		return 0
	fi
	printf '\n  %sTesting the config…%s\n' "$DI" "$R"
	test_cmd
	if ! run_read "${TC[@]}"; then
		if [[ $PRE == ok ]]; then
			tx_fail "the config test fails with this change"
			return 1
		fi
		w="the config test failed before this change too"
		[[ $PRE == failed ]] || w="the config test may not read everything here ($PRE)"
		printf '  %s%s%s%s\n' "$YE" "$w" "${PRE_MSG:+: $PRE_MSG}" "$R"
		if confirm_extra "  Keep the change all the same, without a reload? [y/N] "; then
			tx_keep "kept, but the config test fails"
			term_close "$1 — not reloaded: the config test still fails" "$YE"
			return 0
		fi
		tx_fail "$w"
		return 1
	fi
	if ((TX_OFF)); then
		tx_keep "the site is off"
		term_close "$1 — the site is off, so nothing was reloaded" "$GR"
		return 0
	fi
	[[ -n $GATE ]] || { run_state "$PIDF" "$SVC" && RUNNING=$RUN NPID=$PID; }
	if [[ $RUNNING != running ]]; then
		printf '  %snginx is not running — start it on the SERVER sheet (t).%s\n' "$DI" "$R"
		tx_keep "tested; nginx does not run"
		term_close "$1 — config ok" "$GR"
		return 0
	fi
	live_conf
	if [[ -n $LC && ! $LC -ef $CONF ]]; then
		printf '  %sThe running nginx uses another config: %s%s\n' "$YE" "$LC" "$R"
		tx_keep "tested; nginx runs with $LC"
		term_close "$1 — config ok, not reloaded: nginx runs with $LC" "$YE"
		return 0
	fi
	[[ -n $LC || $SVC == windows ]] || printf '  %sWhich config the running nginx uses cannot be seen from here.%s\n' "$YE" "$R"
	ask a "  Reload nginx now? [Y/n] "
	if [[ $a == [nN]* ]]; then
		tx_keep "tested, not reloaded"
		term_close "$1 — config ok — not reloaded" "$GR"
		return 0
	fi
	reload_now
	case $? in
	0)
		tx_keep "tested and reloaded"
		term_close "$1 — config ok — reloaded" "$GR"
		;;
	2) # it runs and the test passed: an undo could leave it with the new config and the old file
		tx_keep "tested; the reload is not confirmed"
		term_close "$1 — config ok; the reload is $LIVE_WHY" "$YE"
		;;
	*)
		tx_fail "$LIVE_WHY"
		return 1
		;;
	esac
	return 0
}

# --- After a reload: the signal only says that it was sent. nginx that cannot open a port
# (the test does not see that) goes on with its old workers and writes it to its error log.
KIDS_N=""
workers() { # -> KIDS_N, the children of the master
	local p=$NPID
	KIDS_N=""
	[[ $p =~ ^[0-9]+$ && $SVC != windows ]] || return 1
	KIDS_N=" $(if [[ -r /proc/self/stat ]]; then cat /proc/[0-9]*/stat 2>/dev/null | awk -v p="$p" '{ n = $1; sub(/^.*\) /, ""); if ($2 == p && $1 != "Z") print n }'
	else ps -axo pid=,ppid= 2>/dev/null | awk -v p="$p" '$2 == p { print $1 }'; fi | tr '\n' ' ')"
	[[ $KIDS_N == *[0-9]* ]]
}
err_size() { # -> ES, the bytes of the main error log ("" = not a file we can read)
	ES=""
	[[ -n $ERRLOG && -f $ERRLOG ]] && read -r ES _ <<<"$(r_root "$ERRLOG" wc -c "$ERRLOG" 2>/dev/null)"
	[[ $ES =~ ^[0-9]+$ ]] || ES=""
}
reload_now() { # 0 = nginx took the config, 1 = it did not, 2 = not confirmed ; LIVE_WHY
	LIVE_WHY="the reload failed"
	svc_cmd reload
	if [[ -n $GATE ]]; then
		run_shown "${SC[@]}"
		return 0
	fi
	reload_mark
	((${#TXS[@]} == 0)) || TX_LIVE=1 # from here on a signal has to bring it back
	run_shown "${SC[@]}" || return 1
	took_it
}
reload_mark() { # before a reload -> RM_OLD its workers, RM_FROM the size of the error log
	workers
	RM_OLD=$KIDS_N
	err_size
	RM_FROM=$ES
}
took_it() { # after a reload : 0 1 2 and LIVE_WHY as reload_now
	local old=$RM_OLD from=$RM_FROM i k l
	[[ $old == *[0-9]* ]] || return 0 # nothing to compare with
	for ((i = 0; i < 10; i++)); do
		sleep 1
		workers
		for k in $KIDS_N; do [[ $old == *" $k "* ]] || return 0; done
		[[ -n $from ]] || continue
		err_size
		((${ES:-0} > from)) || continue
		k=$(r_root "$ERRLOG" tail -c "+$((from + 1))" "$ERRLOG" | grep -F '[emerg]')
		l=${k%%$'\n'*}
		[[ -n $l ]] || continue
		# A port that is taken is tried five times; what comes after the last try is the answer.
		[[ $l != *"bind()"* || $k == *"still could not bind"* ]] || continue
		ctl_clean l "${l#*\[emerg\] }"
		LIVE_WHY="nginx refused the config at the reload: ${l#*: }"
		return 1
	done
	printf '  %snginx runs, but no new worker came up within 10 seconds: it may still use the old config. See its error log.%s\n' "$YE" "$R"
	LIVE_WHY="not confirmed (see the error log)"
	return 2
}
come_back() { # after an undo : nginx has the old files again; 1 = LIVE_WHY
	run_state "$PIDF" "$SVC"
	RUNNING=$RUN NPID=$PID
	if [[ $RUNNING == running ]]; then
		reload_now
		(($? != 1)) && return 0
		LIVE_WHY="refused them"
		return 1
	fi
	LIVE_WHY="DOES NOT RUN"
	svc_cmd start
	run_shown "${SC[@]}"
}
live_conf() { # -> LC, the config file the running master was started with ("" = not known)
	local a p=""
	LC=""
	[[ $NPID =~ ^[0-9]+$ && $SVC != windows ]] || return 0
	if [[ -r /proc/$NPID/cmdline ]]; then a=$(tr '\000' ' ' <"/proc/$NPID/cmdline"); else a=$(ps -o args= -p "$NPID" 2>/dev/null); fi
	[[ $a == *"master process "* ]] || return 0
	a=" ${a#*master process } "
	[[ $a =~ [[:space:]]-p[[:space:]]*([^[:space:]]+) ]] && p=${BASH_REMATCH[1]}
	LC=$DCONF
	[[ $a =~ [[:space:]]-c[[:space:]]*([^[:space:]]+) ]] && LC=${BASH_REMATCH[1]}
	[[ -z $LC || $LC == /* ]] || LC="${p:-$PREFIX}/$LC"
}

clean() { LC_ALL=C awk "$CLEAN_AWK"; } # stdin : control characters as ?, secrets as ***
show_diff() { # old new : "" = no such file. Without secrets
	local tmp="" tf=""
	bg_dir && tmp=$(mktemp "$BG_DIR/a.XXXXXX") && tf=$(mktemp "$BG_DIR/b.XXXXXX") || return 0
	{ [[ -z $1 ]] || r_root "$1" cat -- "$1"; } 2>/dev/null | clean >"$tmp"
	r_root "$2" cat -- "$2" 2>/dev/null | clean >"$tf"
	if cmp -s "$tmp" "$tf"; then printf '\n  %s(only something that is shown as *** changes)%s\n\n' "$DI" "$R"; else wf_diff "$tmp" "$tf" | act_list; fi
	rm -f -- "$tmp" "$tf"
}
scratch() { # file name -> tmp, a copy only we can read ("" = failed, said); "" : an empty one
	tmp=""
	if ! bg_dir || ! mkdir -p "$BG_DIR/edit" || ! { [[ -z $1 ]] || { wf_get "$1" && printf '%s' "$WF_OLD"; }; } >"$BG_DIR/edit/$2"; then
		printf '  %s✖ %s could not be copied for the editor%s\n' "$RE" "$2" "$R"
		cli_done 1
		return 1
	fi
	tmp=$BG_DIR/edit/$2
}
may() { # file : 1 = root must not write there (said)
	wf_may "$1" && return 0
	toast "$WF_WHY" "$RE"
	cli_done 1
	return 1
}

sel_file() { # -> SF, the file behind the selection; 1 when none
	sel_gi || return 1
	case $SHEET in
	0) SF=${S_PATH[$GI]} ;;
	1) SF=${C_PATH[$GI]} ;;
	2) SF=${G_PATH[$GI]} ;;
	4) if tree_site "${B_FILE[$GI]}"; then SF=${S_PATH[TS]}; else SF=${B_FILE[$GI]}; fi ;;
	*) return 1 ;;
	esac
}

do_edit() { # e / Enter on sites and config
	need_ngx || return
	action_busy && return
	((SHEET <= 1 || SHEET == 4)) || {
		not_here e "edit works on sites, config files and upstreams"
		return
	}
	sel_file || return
	if [[ -L $SF && ! -e $SF ]]; then
		toast "${SF##*/} links to a file that is gone — d removes the link" "$YE"
		return
	fi
	may "$SF" || return
	local f=$SF
	term_open "Edit — ${f##*/}"
	if ! scratch "$f" "${f##*/}"; then
		term_close "could not read $f" "$RE"
		return
	fi
	edit_change edit "$f" "${f##*/} saved"
}

# The text in $tmp is edited, shown as a difference, written and tested. When the test fails
# the old file is back, and the text can be corrected.
edit_change() { # action file done-text [new: the file is not there yet]
	local f=$2 want rc t=$tmp
	sum_of "$f"
	want=$SUM
	while :; do
		GATE_READ=1 edit_file "$t"
		rc=$?
		if ((rc == 2)); then
			term_close "the editor could not be started" "$RE"
			break
		fi
		if r_root "$f" cat -- "$f" | cmp -s - "$t"; then
			printf '\n  unchanged — nothing to test.\n'
			term_close "${f##*/} unchanged"
			break
		fi
		show_diff "$f" "$t"
		sum_of "$f"
		if [[ $SUM != "$want" ]]; then # somebody else wrote it while the editor was open
			cli_done 1
			term_close "$f changed meanwhile: nothing written" "$YE"
			break
		fi
		tx_begin "$1" "$f"
		file_off "$f"
		TX_STAY=1
		if tx_put "$t" "$f"; then
			tx_end "$3" && break
		else tx_fail "$f could not be written"; fi
		TX_STAY=0
		[[ -z $GATE ]] && ((!TX_STUCK)) || break
		printf '\n'
		if ! confirm_yes "  The old file is back. Edit your text again? [y/N] "; then
			term_close "nothing changed: $TX_WHY" "$RE"
			break
		fi
	done
	TX_STAY=0
	rm -f -- "$t"
}

do_view() { # v
	need_ngx || return
	action_busy && return
	if ((SHEET == 3)); then
		activate
		return
	fi
	sel_file || return
	if [[ ! -e $SF ]]; then
		toast "${SF##*/} does not exist yet" "$YE"
		return
	fi
	term_open "View — $SF"
	page r_root "$SF" cat -- "$SF"
	term_close
}

do_follow() { # L on sites (their logs) / Enter on logs
	need_ngx || return
	action_busy && return
	local -a files=()
	local f a
	sel_gi || return
	case $SHEET in
	0)
		for f in "${S_ALOG[$GI]}" "${S_ELOG[$GI]}"; do
			log_path "$f"
			[[ -n $LP && -e $LP ]] && files+=("$LP")
		done
		if ((${#files[@]} == 0)); then
			toast "${S_NAME[$GI]} has no log files of its own — see the LOGS sheet" "$YE"
			return
		fi
		;;
	2)
		[[ -e ${G_PATH[$GI]} ]] || {
			toast "${G_PATH[$GI]##*/} does not exist yet" "$YE"
			return
		}
		files=("${G_PATH[$GI]}")
		;;
	*)
		not_here L "logs work on sites and the LOGS sheet"
		return
		;;
	esac
	term_open "Logs — ${files[*]##*/}"
	f=${files[0]}
	if ((${#files[@]} > 1)) && [[ ${files[1]} != "$f" ]]; then
		ask a "  (a)ccess or (e)rror log? " a
		[[ $a == [eE]* ]] && f=${files[1]}
	fi
	PB_FOLLOW=(r_root "$f" tail -n 50 -f "$f")
	page_file "$f" end
	term_close
}

do_clear_log() { # x : empty one log file (nginx keeps its file handle)
	need_ngx || return
	action_busy && return
	((SHEET == 2)) || {
		not_here x "emptying works on the LOGS sheet"
		return
	}
	sel_gi || return
	local f=${G_PATH[$GI]}
	[[ -e $f ]] || {
		toast "${f##*/} does not exist" "$YE"
		return
	}
	kb_human "${G_KB[$GI]:-0}"
	term_open "Empty log — $f"
	printf '  size : %s\n\n  The file is truncated in place: nginx keeps writing to it, the old lines\n  are gone for good.\n\n' "$KBH"
	if confirm_yes "  Empty ${f##*/}? [y/N] "; then
		printf '\n'
		if run_shown w_root "$f" sh -c ': > "$1"' sh "$f"; then
			term_close "${f##*/} emptied — $KBH freed" "$GR"
		else
			term_close "could not empty ${f##*/}" "$RE"
		fi
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
	fi
}

do_toggle() { # t : enable/disable a site, start/stop the service
	need_ngx || return
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) site_toggle "$GI" ;;
	3) service_toggle ;;
	4) do_mark "$GI" ;;
	*) not_here t "on/off works on sites, the service and upstreams" ;;
	esac
}

site_toggle() { # site index
	local i=$1 n=${S_NAME[$1]} f=${S_PATH[$1]} st=${S_STATE[$1]} link
	local to=""
	if [[ $st == broken ]]; then
		toast "$n links to a file that is gone — d removes the link" "$YE"
		return
	fi
	case ${S_KIND[$i]} in
	linked)
		toast "$n links to a file elsewhere — d removes the link, I imports it again" "$YE"
		return
		;;
	main)
		toast "$n is the main config — edit its server blocks instead" "$YE"
		return
		;;
	enabled-only)
		toast "sites-enabled/$n is a file, not a link — move it to sites-available first" "$YE"
		return
		;;
	avail)
		link="$CD/sites-enabled/$n"
		if [[ $st == enabled ]]; then
			if [[ ! -L $link ]]; then
				toast "sites-enabled/$n is a copy, not a link — remove it by hand" "$YE"
				return
			fi
		fi
		;;
	*)
		# mv would silently replace a file that already has the other name.
		to="$f.disabled"
		[[ $st == enabled ]] || to=${f%.disabled}
		if [[ -e $to || -L $to ]]; then
			toast "${to##*/} already exists — rename or remove one of the two first" "$YE"
			return
		fi
		;;
	esac
	may "${link:-$f}" || return
	local verb=enable
	[[ $st == enabled ]] && verb=disable
	if [[ $verb == enable ]]; then term_open "Enable — $n"; else term_open "Disable — $n"; fi
	printf '\n'
	tx_begin "$verb" "$f"
	if [[ -n $to ]]; then
		tx_move "$f" "$to"
	elif [[ $verb == disable ]]; then
		tx_keepcopy "$f" && tx_unlink "$link"
	else tx_keepcopy "$f" && tx_link "$f" "$link"; fi || {
		tx_fail "could not $verb $n"
		return
	}
	tx_end "$n ${verb}d"
}

service_toggle() {
	need_bin || return
	local verb=start
	[[ $RUNNING == running ]] && verb=stop
	svc_cmd "$verb"
	if svc_needs_root; then
		term_open "nginx — $verb"
		if [[ $verb == start ]]; then
			test_cmd
			run_read "${TC[@]}" || {
				printf '  %sThe config test failed — not starting.%s\n' "$YE" "$R"
				cli_done 1
				term_close "config test failed — not started" "$RE"
				return
			}
		fi
		if run_shown "${SC[@]}"; then term_close "nginx ${verb/stop/stopp}ed" "$GR"; else term_close "could not $verb nginx" "$RE"; fi
	else
		quick "nginx: ${verb}…" "nginx ${verb/stop/stopp}ed" "${SC[@]}"
	fi
}

do_reload() { # R : test, then reload only when it passed
	need_bin || return
	action_busy && return
	[[ $RUNNING == running ]] || {
		toast "nginx is not running — start it on the SERVER sheet (t)" "$YE"
		return
	}
	if svc_needs_root || [[ -n $SUDO && $TEST != ok ]]; then
		term_open "Test + reload"
		test_cmd
		if ! run_read "${TC[@]}"; then
			printf '  %sThe config test failed — nothing was reloaded.%s\n' "$YE" "$R"
			cli_done 1
			term_close "config test failed — not reloaded" "$RE"
			return
		fi
		svc_cmd reload
		[[ -n $GATE ]] || { run_state "$PIDF" "$SVC" && NPID=$PID; }
		reload_now
		case $? in
		0) term_close "nginx reloaded" "$GR" ;;
		2) term_close "the reload is $LIVE_WHY" "$YE" ;;
		*)
			cli_done 1
			term_close "$LIVE_WHY" "$RE"
			;;
		esac
	else
		quick "testing + reloading…" "config ok — nginx reloaded" test_reload
	fi
}

do_test() { # T : the config test, output shown
	need_bin || return
	action_busy && return
	term_open "Config test"
	test_cmd
	if run_read "${TC[@]}"; then term_close "config test passed" "$GR"; else term_close "config test failed — see the output" "$RE"; fi
}

do_dump() { # nginx -T in a pager
	need_bin || return
	action_busy && return
	test_cmd
	term_open "Full config (nginx -T)"
	local -a dump=("${TC[@]}")
	dump[${#dump[@]} - 1]=-T
	page "${dump[@]}"
	term_close
}

do_version() { # nginx -V, one build option per line
	need_bin || return
	action_busy && return
	term_open "nginx -V"
	local line w
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == *"configure arguments:"* ]]; then
			printf '  configure arguments:\n'
			for w in ${line#*:}; do printf '    %s\n' "$w"; done
		else
			printf '  %s\n' "$line"
		fi
	done < <("$NGINX_BIN" -V 2>&1)
	term_close
}

site_template() { # kind names port target [PHP address] -> the server block on stdout
	local kind=$1 names=$2 port=$3 target=$4 a u
	if [[ $kind == stream ]]; then
		printf 'server {\n    listen %s;\n    listen [::]:%s;\n    proxy_pass %s;\n    proxy_connect_timeout 5s;\n}\n' "$port" "$port" "$target"
		return
	fi
	if [[ $kind == balanced ]]; then
		u=${names%% *}
		u=${u//[!A-Za-z0-9]/_}_servers
		printf 'upstream %s {\n' "$u"
		for a in $target; do printf '    server %s;\n' "$a"; done
		printf '    keepalive 16;\n}\n\n'
	fi
	printf 'server {\n    listen %s;\n    listen [::]:%s;\n    server_name %s;\n\n' "$port" "$port" "$names"
	case $kind in
	proxy)
		printf '    location / {\n'
		printf '        proxy_pass %s;\n' "$target"
		printf '        proxy_http_version 1.1;\n'
		printf '        proxy_set_header Host $host;\n'
		printf '        proxy_set_header X-Real-IP $remote_addr;\n'
		printf '        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n'
		printf '        proxy_set_header X-Forwarded-Proto $scheme;\n'
		printf '        proxy_set_header Upgrade $http_upgrade;\n'
		printf '        proxy_set_header Connection "upgrade";\n'
		printf '    }\n'
		;;
	balanced)
		printf '    location / {\n'
		printf '        proxy_pass http://%s;\n' "$u"
		printf '        proxy_http_version 1.1;\n'
		printf '        proxy_set_header Connection "";\n'
		printf '        proxy_set_header Host $host;\n'
		printf '        proxy_set_header X-Real-IP $remote_addr;\n'
		printf '        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n'
		printf '        proxy_set_header X-Forwarded-Proto $scheme;\n'
		printf '    }\n'
		;;
	websocket)
		printf '    location / {\n'
		printf '        if ($http_upgrade !~* "^websocket$") { return 426; }\n'
		printf '        proxy_pass %s;\n' "$target"
		printf '        proxy_http_version 1.1;\n'
		printf '        proxy_set_header Upgrade $http_upgrade;\n'
		printf '        proxy_set_header Connection "upgrade";\n'
		printf '        proxy_set_header Host $host;\n'
		printf '        proxy_set_header X-Real-IP $remote_addr;\n'
		printf '        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n'
		printf '        proxy_set_header X-Forwarded-Proto $scheme;\n'
		printf '        proxy_read_timeout 1h;\n        proxy_send_timeout 1h;\n        proxy_buffering off;\n'
		printf '    }\n'
		;;
	php)
		printf '    root %s;\n    index index.php index.html;\n\n' "$target"
		printf '    location / {\n        try_files $uri $uri/ /index.php?$args;\n    }\n'
		printf '    location ~ \\.php$ {\n'
		printf '        # only a script that is there: never a picture with .php behind its name\n'
		printf '        try_files $uri =404;\n'
		printf '        include fastcgi_params;\n'
		printf '        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;\n'
		printf '        fastcgi_pass %s;\n    }\n' "$5"
		printf '    location ~ /\\.(?!well-known) {\n        deny all;\n    }\n'
		;;
	spa)
		printf '    root %s;\n    index index.html;\n\n' "$target"
		printf '    # every address that is no file is a page of the app\n'
		printf '    location / {\n        try_files $uri $uri/ /index.html;\n    }\n'
		printf '    # asked again each time, so that a new version shows at once\n'
		printf '    location = /index.html {\n        add_header Cache-Control "no-cache";\n    }\n'
		;;
	redirect)
		printf '    return 301 %s$request_uri;\n' "${target%/}"
		;;
	*)
		printf '    root %s;\n    index index.html index.htm;\n\n' "$target"
		printf '    location / {\n        try_files $uri $uri/ =404;\n    }\n'
		;;
	esac
	printf '}\n'
}

site_live() { # form hook of do_new
	form_off root 1
	form_off up 1
	form_off red 1
	FORM_NOTES=()
	[[ $kind == stream ]] || form_note "Written to $SITE_DIR."
	form_off names 0
	form_off php 1
	form_off back 1
	form_off to 1
	case $kind in
	proxy | websocket) form_off up 0 ;;
	redirect) form_off red 0 ;;
	balanced) form_off back 0 ;;
	stream)
		form_note "Written to ${NGX_SDIR:-$CD/stream.d}, outside http { }."
		form_off to 0
		form_off names 1
		;;
	php)
		form_off root 0
		form_off php 0
		;;
	*) form_off root 0 ;;
	esac
}

good_addr() { # host:port or unix:/path
	[[ $1 =~ ^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+):([0-9]{1,5})$ ]] && ((10#${BASH_REMATCH[2]} >= 1 && 10#${BASH_REMATCH[2]} <= 65535)) || [[ $1 =~ ^unix:/[A-Za-z0-9._/@+-]+$ ]]
}
php_addr() { # -> V, where PHP-FPM listens here
	local f
	V=127.0.0.1:9000
	for f in /run/php/php*-fpm.sock /run/php-fpm/*.sock /run/php-fpm*/*.sock /var/run/php*.sock /opt/homebrew/var/run/php*.sock; do [[ -S $f ]] && V=unix:$f; done
	good_addr "$V" || V=127.0.0.1:9000
}
site_check() { # form check of do_new -> file
	local a k
	ok_name "$name" || {
		form_bad name "a plain file name"
		return 1
	}
	file="$SITE_DIR/$name"
	[[ $LAYOUT == sites-available || $name == *.conf ]] || file="$file.conf"
	if [[ $kind == stream ]]; then
		file="${NGX_SDIR:-$CD/stream.d}/${name%.conf}.conf"
		if ((!NGX_SMOD)); then
			form_bad kind "this nginx has no stream module (Debian, Ubuntu: libnginx-mod-stream; RHEL: nginx-mod-stream)"
			return 1
		elif ((NGX_SHAS)) && [[ -z $NGX_SDIR ]]; then
			form_bad kind "${CONF##*/} has a stream { } that includes no folder: edit it by hand (sheet CONFIG)"
			return 1
		fi
		for ((k = 0; k < ${#S_LISTEN[@]}; k++)); do [[ " ${S_LISTEN[k]} " != *" $port "* ]] || {
			form_bad port "${S_NAME[k]} listens on $port already"
			return 1
		}; done
		good_addr "$to" || {
			form_bad to "host:port"
			return 1
		}
	fi
	if [[ $kind == balanced ]]; then
		for a in $back; do good_addr "$a" || {
			form_bad back "\"$a\" is not host:port"
			return 1
		}; done
		[[ $back == *[!\ ]* ]] || {
			form_bad back "at least one server"
			return 1
		}
	fi
	if [[ $kind == php ]] && ! good_addr "$php"; then
		form_bad php "host:port or unix:/path/to/the.sock"
		return 1
	fi
	if [[ -e $file || -e $file.disabled ]]; then
		form_bad name "$file already exists"
		return 1
	fi
	if [[ ($kind == proxy || $kind == websocket) && ! $up =~ ^https?://[^[:space:]]+$ ]]; then
		form_bad up "an http:// or https:// address"
		return 1
	fi
	[[ $port =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || {
		form_bad port "\"$port\" is not a port"
		return 1
	}
}

import_check() { # form check of do_import -> SFN
	ok_name "$name" || {
		form_bad name "a plain file name"
		return 1
	}
	site_file "$name" || {
		form_bad name "$SFN is taken"
		return 1
	}
}

do_new() { # i : a new site from a template
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here i "new site works on the SITES sheet"
		return
	}
	if [[ -z $SITE_DIR ]]; then
		toast "no sites folder (sites-available, conf.d, http.d, servers) — edit ${CONF##*/}" "$YE"
		return
	fi
	local name names kind root up red port target file="" a tmp link php back to main="" V
	php_addr
	term_open "New site"
	form_new
	form_add name "file name" text "" "e.g. example.com"
	form_add names "server names" text "" "space separated; empty = the file name"
	form_add kind type pick static "" "static|proxy|redirect|php|spa|balanced|websocket|stream"
	form_add root "web root" text "" "empty = /var/www/<first server name>"
	form_add php "PHP-FPM" text "$V" "unix:/path/to/the.sock or host:port"
	form_add up "upstream URL" text http://127.0.0.1:3000
	form_add back "servers" text "127.0.0.1:3000 127.0.0.1:3001" "host:port of each, space separated"
	form_add to "forward to" text 127.0.0.1:5432 "TCP, any protocol: databases, mail, …"
	form_add red "redirect to" text "" "scheme://host; empty = https://<first server name>"
	form_add port "listen port" text 80
	form_run Continue site_check site_live || {
		term_close "new site cancelled"
		return
	}
	names=${names:-${name%.conf}}
	case $kind in
	proxy | websocket) target=$up ;;
	balanced) target=$back ;;
	stream) target=$to ;;
	redirect) target=${red:-https://${names%% *}} ;;
	*) target=${root:-/var/www/${names%% *}} ;;
	esac
	site_template "$kind" "$names" "$port" "$target" "$php" | sed 's/^/    /'
	printf '\n'
	if [[ $kind == stream ]] && ((!NGX_SHAS)); then
		bg_dir
		main="$BG_DIR/edit/main"
		printf '  %s gets a stream { } for such files, at its end:\n\n    stream {\n        include %s/*.conf;\n    }\n\n' "$CONF" "${file%/*}"
	fi
	if ! confirm_yes "  Write $file? [y/N] "; then
		printf '  cancelled — nothing written.\n'
		term_close "new site cancelled"
		return
	fi
	may "$file" && { [[ -z $main ]] || may "$CONF"; } || {
		term_close "$WF_WHY" "$RE"
		return
	}
	bg_dir && mkdir -p "$BG_DIR/edit" && tmp="$BG_DIR/edit/${file##*/}" && site_template "$kind" "$names" "$port" "$target" "$php" >"$tmp" || {
		cli_done 1
		term_close "no temporary file could be written" "$RE"
		return
	}
	ask a "  Edit it before it is tested? [y/N] "
	[[ $a != [yY]* ]] || GATE_READ=1 edit_file "$tmp"
	if [[ -n $main ]]; then
		wf_get "$CONF" || {
			term_close "nothing changed: $CONF cannot be read" "$RE"
			return
		}
		a=""
		[[ $WF_OLD == *$'\n' ]] || a=$'\n'
		printf '%s%s\n%s stream\nstream {\n    include "%s/*.conf";\n}\n%s stream\n' "$WF_OLD" "$a" "$MK_A" "${file%/*}" "$MK_Z" >"$main"
	fi
	link=""
	if [[ $LAYOUT == sites-available && $kind != stream ]]; then
		ask a "  Enable it now (link into sites-enabled)? [Y/n] "
		[[ $a == [nN]* ]] || link="$CD/sites-enabled/$name"
	fi
	[[ $kind == static || $kind == php || $kind == spa ]] && printf '  %sCreate %s and put the files there.%s\n' "$DI" "$target" "$R"
	while :; do
		tx_begin new "$file"
		[[ $LAYOUT != sites-available || $kind == stream || -n $link ]] || TX_OFF=1
		TX_STAY=1
		if tx_put "$tmp" "$file" && { [[ -z $link ]] || tx_link "$file" "$link"; } && { [[ -z $main ]] || tx_put "$main" "$CONF"; }; then
			tx_end "$name created" && break
		else tx_fail "$file could not be written"; fi
		TX_STAY=0
		[[ -z $GATE ]] && ((!TX_STUCK)) || break
		printf '\n'
		if ! confirm_yes "  Nothing was left behind. Edit the text and try again? [y/N] "; then
			term_close "$name not created: $TX_WHY" "$RE"
			break
		fi
		GATE_READ=1 edit_file "$tmp"
	done
	TX_STAY=0
	rm -f -- "$tmp"
}

do_remove() { # d : remove a site's file (and its sites-enabled link)
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here d "remove works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} link
	case ${S_KIND[$i]} in main)
		toast "$n is the main config — it cannot be removed here" "$YE"
		return
		;;
	esac
	may "$f" || return
	term_open "Remove site — $n"
	printf '  file : %s\n  names: %s\n\n' "$f" "${S_NAMES[$i]:--}"
	if [[ -L $f ]]; then
		printf '  %sOnly the link is removed — %s itself is kept.%s\n\n' "$DI" "${S_LINK[$i]:-its target}" "$R"
	else
		printf '  %sThe file is deleted; its copy in the backups stays (U brings it back).%s\n\n' "$YE" "$R"
	fi
	if ! confirm_yes "  Remove $n? [y/N] "; then
		printf '  cancelled — nothing removed.\n'
		term_close "remove cancelled"
		return
	fi
	printf '\n'
	tx_begin remove "$f"
	link="$CD/sites-enabled/$n"
	if [[ ${S_KIND[$i]} == avail && -L $link ]] && ! tx_unlink "$link"; then
		tx_fail "could not remove the link"
		return
	fi
	if [[ -L $f ]]; then tx_unlink "$f"; else tx_del "$f"; fi || {
		tx_fail "could not remove $n"
		return
	}
	if [[ ${S_STATE[$i]} == disabled ]]; then
		tx_keep "the site was off"
		term_close "$n removed" "$GR"
		return
	fi
	tx_end "$n removed"
}

# --- Site management: import, copy, rename ---------------------------------
ok_name() { # name : 0 when it is a plain file name
	[[ -n $1 && $1 != */* && $1 != .* && $1 != *[[:space:][:cntrl:]\|]* && $1 != *\\* ]]
}

site_file() { # name -> SFN, that site's file in SITE_DIR; 1 when the name is taken
	SFN="$SITE_DIR/$1"
	[[ $LAYOUT == sites-available || $1 == *.conf ]] || SFN="$SFN.conf"
	[[ -e $SFN || -L $SFN || -e $SFN.disabled || -L $SFN.disabled ]] && return 1
	if [[ $LAYOUT == sites-available ]]; then
		[[ -e $CD/sites-enabled/$1 || -L $CD/sites-enabled/$1 ]] && return 1
	fi
	return 0
}

opens_block() { # line word : 0 when the line starts a `word {` block
	local r
	[[ $1 == "$2" || $1 == "$2"[[:space:]{]* ]] || return 1
	r=${1#"$2"}
	r=${r#"${r%%[![:space:]]*}"}
	[[ -z $r || $r == \{* ]]
}

conf_kind() { # file -> CK: whole (an nginx.conf), server (has server blocks), none
	local line t
	CK=none
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%%#*}
		t=${line#"${line%%[![:space:]]*}"}
		if opens_block "$t" http || opens_block "$t" events; then
			CK=whole
			return 0
		fi
		opens_block "$t" server && CK=server
	done <"$1"
	return 0
}

do_import() { # I : add a config file you already have as a site
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here I "import works on the SITES sheet"
		return
	}
	if [[ -z $SITE_DIR ]]; then
		toast "no sites folder — add an include line for your file to ${CONF##*/}" "$YE"
		return
	fi
	local src name how a en=1 dest link=""
	term_open "Import a config file"
	printf '  %sAdds a server config you already have to nginx (%s).%s\n' "$DI" "$SITE_DIR" "$R"
	printf '  %scopy: nginx gets its own copy.  link: nginx reads your file in place,%s\n' "$DI" "$R"
	printf '  %sso later edits to it go live on the next reload.%s\n' "$DI" "$R"
	printf '  %sPick the file below (*.conf first), starting where the toolbox was opened.%s\n' "$DI" "$R"
	# The shared picker lists $PWD (the caller's folder: the scripts return to
	# it after finding their own) and also takes a typed or pasted path.
	if ! pick_file src "$PWD" '*.conf'; then
		printf '\n  cancelled.\n'
		term_close "import cancelled"
		return
	fi
	printf '\n  %sconfig file%s  %s\n' "$DI" "$R" "$src"
	if [[ ! -f $src || ! -r $src || $src == *[[:cntrl:]\|]* ]]; then
		printf '\n  %s%s is not a readable file — nothing imported.%s\n' "$YE" "$src" "$R"
		term_close "not a readable file: ${src##*/}" "$YE"
		return
	fi
	case $src in "$SITE_DIR"/* | "$CD/sites-enabled"/*)
		printf '\n  %sThat file is already a site here — select it and press t.%s\n' "$YE" "$R"
		term_close "${src##*/} is already a site" "$YE"
		return
		;;
	esac
	conf_kind "$src"
	case $CK in
	whole)
		printf '\n  %sThis is a whole nginx.conf (it has an http or events block).%s\n' "$YE" "$R"
		printf '  Files in %s are included inside http { }, so it would break nginx.\n' "$SITE_DIR"
		printf '  Put its server { } blocks in a file of their own and import that.\n'
		term_close "not imported — a whole nginx.conf" "$YE"
		return
		;;
	none)
		printf '\n  %sNo server { } block found in it.%s\n' "$YE" "$R"
		if ! confirm_yes "  Import it anyway (e.g. upstream or map blocks)? [y/N] "; then
			term_close "import cancelled"
			return
		fi
		;;
	esac
	name=${src##*/}
	[[ $LAYOUT == sites-available ]] && name=${name%.conf}
	form_new
	form_note "Config file: $src"
	form_add name "site name" text "$name"
	how=copy
	if on_win; then
		form_note "It is copied: links need extra rights on Windows."
	else
		form_add how "add by" pick copy "copy: nginx gets its own; link: it reads your file, later edits go live on a reload" "copy|link"
	fi
	form_add en "enable now" yn y
	form_run Import import_check || {
		term_close "import cancelled"
		return
	}
	if [[ $en == y ]]; then en=1; else en=0; fi
	dest=$SFN
	[[ $LAYOUT != sites-available ]] && ((! en)) && dest="$SFN.disabled"
	[[ $LAYOUT == sites-available ]] && ((en)) && link="$CD/sites-enabled/${SFN##*/}"
	printf '\n'
	may "$dest" || {
		term_close "$WF_WHY" "$RE"
		return
	}
	import_put "$en" && return
	((en && !TX_STUCK)) && [[ -z $GATE ]] || {
		term_close "nothing imported: $TX_WHY" "$RE"
		return
	}
	if ! confirm_yes "  Nothing was left behind. Import it all the same, switched off? [y/N] "; then
		term_close "import undone — the config test failed" "$YE"
		return
	fi
	link=""
	[[ $LAYOUT == sites-available ]] || dest="$SFN.disabled"
	import_put 0
}
import_put() { # on(0/1) ; the rest from do_import
	local rc=1
	tx_begin import "$dest"
	(($1)) || TX_OFF=1
	TX_STAY=1
	if { if [[ $how == link ]]; then tx_link "$src" "$dest"; else tx_put "$src" "$dest"; fi; } &&
		{ [[ -z $link ]] || tx_link "$dest" "$link"; }; then
		[[ $how == copy ]] || printf '  %snginx must be able to read %s (and its folders).%s\n' "$DI" "$src" "$R"
		tx_end "$name imported" && rc=0
	else tx_fail "$dest could not be made"; fi
	TX_STAY=0
	return $rc
}

do_copy() { # C : a site under a new name, written disabled
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here C "copy works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} name dest a b
	case ${S_KIND[$i]} in main)
		toast "$n is the main config — copy its server blocks by hand" "$YE"
		return
		;;
	stream)
		toast "$n is a stream proxy — make a new one with i" "$YE"
		return
		;;
	esac
	if [[ ${S_STATE[$i]} == broken ]]; then
		toast "$n links to a file that is gone" "$YE"
		return
	fi
	[[ -n $SITE_DIR ]] || return
	term_open "Copy site — $n"
	printf '  %sThe copy is written disabled: it still answers to %s.%s\n\n' "$DI" "${S_NAMES[$i]:-the same names}" "$R"
	name=${n%.conf}-copy
	[[ $n == *.conf ]] && name+=.conf
	ask name "  new name     " "$name"
	if ! ok_name "$name"; then
		printf '\n  %s"%s" is not a plain file name — cancelled.%s\n' "$YE" "$name" "$R"
		term_close "copy cancelled"
		return
	fi
	if ! site_file "$name"; then
		printf '\n  %s%s is taken — nothing copied.%s\n' "$YE" "$SFN" "$R"
		term_close "${SFN##*/} exists" "$YE"
		return
	fi
	dest=$SFN
	[[ $LAYOUT != sites-available ]] && dest="$SFN.disabled"
	printf '\n'
	may "$dest" || {
		term_close "$WF_WHY" "$RE"
		return
	}
	tx_begin copy "$dest"
	if ! tx_copy "$f" "$dest"; then
		tx_fail "could not write $dest"
		return
	fi
	if [[ -n ${S_SET[i]}${S_MNT[i]} && -z $GATE ]] && scratch "$dest" "${dest##*/}"; then
		# Names of variables and zones are global in nginx: the copy gets its own.
		for a in "${S_SET[i]}" "${S_MNT[i]}"; do
			mark_val "$a" id
			[[ $V =~ ^[0-9a-f]{8}$ ]] || continue
			new_id
			LC_ALL=C sed -e "s/\\(toolbox_[a-z]*_\\)$V/\\1$MID/g" -e "s/ id=$V / id=$MID /" "$tmp" >"$tmp.new" && cat -- "$tmp.new" >"$tmp"
		done
		tx_put "$tmp" "$dest" || {
			tx_fail "could not write $dest"
			return
		}
		rm -f -- "$tmp" "$tmp.new"
	fi
	tx_keep "from $n, switched off"
	[[ -z $GATE ]] || {
		term_close "$name"
		return
	}
	ask a "  Edit it now (server_name, ports)? [Y/n] "
	if [[ $a != [nN]* ]] && scratch "$dest" "${dest##*/}"; then
		sum_of "$dest"
		b=$SUM
		GATE_READ=1 edit_file "$tmp"
		if ! cmp -s "$tmp" "$dest"; then
			show_diff "$dest" "$tmp"
			sum_of "$dest"
			tx_begin edit "$dest"
			if [[ $b != "$SUM" ]] || ! tx_put "$tmp" "$dest"; then
				tx_fail "$dest could not be written"
				return
			fi
			tx_keep "not tested: it is off"
		fi
		rm -f -- "$tmp"
	fi
	ask a "  Enable it now? [y/N] "
	if [[ $a != [yY]* ]]; then
		term_close "${dest##*/} created (disabled)" "$GR"
		return
	fi
	tx_begin enable "$dest"
	if [[ $LAYOUT == sites-available ]]; then tx_link "$dest" "$CD/sites-enabled/${dest##*/}"; else tx_move "$dest" "$SFN"; fi || {
		tx_fail "copied, but enabling failed"
		return
	}
	TX_STAY=1
	tx_end "$name created" || ((TX_STUCK)) || term_close "${dest##*/} is there, but off: $TX_WHY" "$RE"
	TX_STAY=0
}

do_rename() { # n : rename a site's file (its sites-enabled link follows)
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here n "rename works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} f=${S_PATH[$GI]} st=${S_STATE[$GI]} name dest old new
	case ${S_KIND[$i]} in
	main | enabled-only | linked | stream)
		toast "$n is not in ${SITE_DIR##*/} — rename it by hand" "$YE"
		return
		;;
	esac
	if [[ $st == broken ]]; then
		toast "$n links to a file that is gone — d removes it" "$YE"
		return
	fi
	old="$CD/sites-enabled/$n"
	if [[ ${S_KIND[$i]} == avail && $st == enabled && ! -L $old ]]; then
		toast "sites-enabled/$n is a copy, not a link — rename it by hand" "$YE"
		return
	fi
	term_open "Rename site — $n"
	ask name "  new name     " "$n"
	if [[ $name == "$n" || -z $name ]]; then
		printf '\n  unchanged.\n'
		term_close "rename cancelled"
		return
	fi
	if ! ok_name "$name"; then
		printf '\n  %s"%s" is not a plain file name — cancelled.%s\n' "$YE" "$name" "$R"
		term_close "rename cancelled"
		return
	fi
	if ! site_file "$name"; then
		printf '\n  %s%s is taken — nothing renamed.%s\n' "$YE" "$SFN" "$R"
		term_close "${SFN##*/} exists" "$YE"
		return
	fi
	dest=$SFN
	[[ $LAYOUT != sites-available && $st == disabled ]] && dest="$SFN.disabled"
	printf '\n'
	may "$f" || {
		term_close "$WF_WHY" "$RE"
		return
	}
	tx_begin rename "$dest"
	new="$CD/sites-enabled/${dest##*/}"
	if ! tx_move "$f" "$dest" ||
		{ [[ ${S_KIND[$i]} == avail && $st == enabled ]] && ! { tx_unlink "$old" && tx_link "$dest" "$new"; }; }; then
		tx_fail "could not rename $n"
		return
	fi
	if [[ $st != enabled ]]; then
		tx_keep "was $n"
		term_close "$n renamed to ${dest##*/}" "$GR"
		return
	fi
	tx_end "$n renamed to ${dest##*/}"
}

# --- NGX-1, NGX-9: the copies of a file, U and D -------------------------------------
copies_of() { # file -> CP, its copies in the backups, newest first ; 1 = none
	local n
	CP=()
	back_dir "$1"
	while IFS= read -r n; do [[ -n $n ]] && CP+=("$WF_DIR/${n#* }"); done < <(
		for n in "$WF_DIR"/*; do [[ -f $n ]] && stamp_of "$n" && printf '%s %s\n' "$STAMP" "${n##*/}"; done | LC_ALL=C sort -r
	)
	((${#CP[@]}))
}
stamp_of() { # copy -> STAMP "20270102-101112-4711", COPY_N the file's own name ; 1 = not one of ours
	[[ ${1##*/} =~ ^(.+)\.([0-9]{8}-[0-9]{6}-[0-9-]+)$ ]] || return 1
	COPY_N=${BASH_REMATCH[1]} STAMP=${BASH_REMATCH[2]}
}
when_of() { # stamp -> WHEN "2027-01-02 10:11:12"
	WHEN="${1:0:4}-${1:4:2}-${1:6:2} ${1:9:2}:${1:11:2}:${1:13:2}"
}
now_file() { # key copy -> NF, where that file is now, or was ; NEWF=1 = it is gone
	NEWF=0
	for NF in "$1" "$1.disabled"; do { wf_there "$NF" || [[ -L $NF ]]; } && return 0; done
	stamp_of "$2"
	NF=${1%/*}/$COPY_N NEWF=1
}
same_file() { # a b : the same bytes
	r_root "$1" cat -- "$1" 2>/dev/null | cmp -s - <(r_root "$2" cat -- "$2" 2>/dev/null)
}

do_restore() { # U [file copy] : one of the copies this tool made
	local f="" d n pick="" list="" key
	need_ngx || return
	action_busy && return
	if [[ -z ${1:-} ]]; then
		((SHEET <= 1)) && sel_file && f=$SF
		if [[ -n $f ]] && copies_of "$f"; then
			for n in "${CP[@]}"; do stamp_of "$n" && when_of "$STAMP" && list+="${list:+|}$WHEN  $KEY  (${STAMP:16})"; done
		else # of every file, also of a removed one
			while IFS= read -r n; do [[ -n $n ]] && list+="${list:+|}$n"; done < <(
				for d in "$BACKUPS"/*; do
					[[ -d $d ]] || continue
					back_path "${d##*/}"
					for n in "$d"/*; do [[ -f $n ]] && stamp_of "$n" && when_of "$STAMP" && printf '%s  %s  (%s)\n' "$WHEN" "$V" "${STAMP:16}"; done
				done | LC_ALL=C sort -r | head -40
			)
		fi
		if [[ -z $list ]]; then
			toast "no backups yet: one is made before every change" "$TX"
			return
		fi
		term_open "Restore a file"
		form_new
		form_note "Newest first: the file as it was before the change of that time. The file as it is now is backed up too."
		form_add pick backup pick "" "the time of the change, and the file" "$list"
		form_run Show || {
			term_close unchanged
			return
		}
		key=${pick:21}
		n=${key##*  (}
		key=${key%  (*}
		back_dir "$key"
		d=${pick:0:19}
		d=${d//[-:]/}
		d="${d/ /-}-${n%)}"
		n=""
		copies_of "$key"
		for f in ${CP[@]+"${CP[@]}"}; do stamp_of "$f" && [[ $STAMP == "$d" ]] && n=$f; done
	else
		key=$1 n=$2
		term_open "Restore — $key"
	fi
	if [[ -z $n ]] || ! wf_open "$n"; then
		cli_done 1
		term_close "nothing changed: the backup cannot be read" "$RE"
		return
	fi
	now_file "$key" "$n"
	stamp_of "$n"
	when_of "$STAMP"
	if ! wf_may "$NF"; then
		rm -f -- "$TMPF"
		cli_done 1
		term_close "$WF_WHY" "$RE"
		return
	fi
	if ((NEWF)); then
		printf '  %s is gone; the copy of %s would put it back:\n\n' "$NF" "$WHEN"
		clean <"$TMPF" | sed 's/^/    /' | act_list
		printf '\n'
	elif same_file "$NF" "$TMPF"; then
		rm -f -- "$TMPF"
		cli_done 0
		term_close "${NF##*/} is the same as that copy already"
		return
	else
		printf '  %s, back to the copy of %s:\n' "$NF" "$WHEN"
		show_diff "$NF" "$TMPF"
	fi
	if ! confirm_yes "  Put this copy back? [y/N] "; then
		rm -f -- "$TMPF"
		term_close unchanged
		return
	fi
	printf '\n'
	tx_begin restore "$NF"
	file_off "$NF"
	if tx_put "$TMPF" "$NF"; then
		if ((NEWF)) && [[ $NF == "$CD/sites-available/"* ]]; then
			d="$CD/sites-enabled/${NF##*/}"
			if [[ ! -e $d && ! -L $d ]] && confirm_extra "  Switch it on again too (link into sites-enabled)? [y/N] "; then
				TX_OFF=0
				tx_link "$NF" "$d" || {
					tx_fail "the link could not be made"
					return
				}
			fi
		fi
		tx_end "${NF##*/} is back as of $WHEN"
	else tx_fail "$NF could not be written"; fi
	rm -f -- "$TMPF"
}
file_off() { # file -> TX_OFF : does nginx read it?
	local n=${1##*/}
	TX_OFF=0
	case $1 in
	*.disabled) TX_OFF=1 ;;
	"$CD/sites-available/"*) [[ -e $CD/sites-enabled/$n || -L $CD/sites-enabled/$n ]] || TX_OFF=1 ;;
	esac
}

diff_text() { # file : what the last change did, and the list of changes
	local n f=$1 i=0 a k o t
	site_key "$f"
	if copies_of "$f"; then
		for n in "${CP[@]}"; do
			same_file "$f" "$n" || break
			i=$((i + 1))
		done
		if ((i < ${#CP[@]})); then
			n=${CP[i]}
			stamp_of "$n" && when_of "$STAMP"
			printf '  Since the copy of %s (- then, + now):\n' "$WHEN"
			show_diff "$n" "$f"
		else printf '  The text is the same as in every copy (%s).\n\n' "${#CP[@]}"; fi
	else printf '  No copy of it yet: one is made before every change.\n\n'; fi
	printf '  Changes made here, newest first:\n'
	n=0
	while IFS='|' read -r t a k o; do
		[[ $k == "$KEY" ]] || continue
		n=$((n + 1))
		printf '    %s  %-8s %s\n' "$t" "$a" "$o"
	done < <([[ -f $BACKUPS/history.log ]] && r_root "$BACKUPS/history.log" awk '{ l[NR] = $0 } END { for (i = NR; i; i--) print l[i] }' "$BACKUPS/history.log")
	((n)) || printf '    none\n'
}
do_diff() { # D
	need_ngx || return
	action_busy && return
	((SHEET <= 1)) || {
		not_here D "the difference to the last backup works on sites and config files"
		return
	}
	sel_file || return
	[[ -e $SF ]] || {
		toast "${SF##*/} links to a file that is gone" "$YE"
		return
	}
	term_open "Changes — $SF"
	# Not in the viewer's subshell: show_diff needs the screen's temporary folder.
	bg_dir
	page diff_text "$SF"
	cli_done 0
	term_close
}

# --- What nginx -T says: for the scan, the certificate, the test and the lint ---------
conf_files() { # [as_root] : the config with its includes in the form of nginx -T, from the files
	local -a next=("$CONF") all=()
	local seen=$'\n' f n=0 g pat rd=""
	[[ ${1:-} == as_root ]] && rd=as_root
	while ((${#next[@]} && n < 12)); do
		n=$((n + 1))
		all=()
		for f in "${next[@]}"; do
			[[ $seen == *$'\n'"$f"$'\n'* ]] && continue
			seen+="$f"$'\n'
			if [[ -d $f || ( ! -e $f && ! -L $f ) ]]; then continue; fi
			if [[ -r $f || -n $rd ]]; then all+=("$f"); else printf '# unread file %s\n' "$f"; fi
		done
		next=()
		((${#all[@]})) || break
		$rd awk 'FNR == 1 { printf "\n# configuration file %s:\n", FILENAME } { print }' "${all[@]}" 2>/dev/null
		while IFS= read -r pat; do
			[[ $pat == /* || $pat == [A-Za-z]:* ]] || pat=$CD/$pat
			while [[ $pat == *//* ]]; do pat=${pat//\/\//\/}; done
			if [[ $pat != *[\*\?[]* ]]; then
				next+=("$pat")
				continue
			fi
			g=${pat%/*}
			if [[ $g != *[\*\?[]* && -d $g && ! ( -r $g && -x $g ) ]]; then
				printf '# unread file %s\n' "$g"
				continue
			fi
			local IFS=
			for f in $pat; do [[ -e $f || -L $f ]] && next+=("$f"); done
			unset IFS
		done < <($rd awk '{ sub(/^[ \t]*#.*/, ""); gsub(/["\047\r]/, ""); gsub(/[;{}]/, "\n"); n = split($0, a, "\n"); for (i = 1; i <= n; i++) if (match(a[i], /^[ \t]*include[ \t]+/)) { s = substr(a[i], RLENGTH + 1); sub(/[ \t]+$/, "", s); print s } }' "${all[@]}" 2>/dev/null)
	done
}
conf_tree() { # root(0/1) [extra file] -> TREE, the lines of TREE_AWK ; SEEN = nginx | files
	local d="" su=0 x=${2:-} nc="" rd=""
	((${EUID:-1} == 0)) || [[ -n $SUDO || $SVC == windows ]] && su=1
	(($1)) && [[ -n $SUDO && $TEST != ok && $SVC != brew ]] && rd=as_root
	ngx_cmd
	SEEN=nginx
	[[ -n $NGINX_BIN ]] && d=$($rd "${NC[@]}" -T 2>/dev/null)
	if [[ $d != *"# configuration file "* ]]; then # 1.9.1 and older, a failing test, no right to read a key
		SEEN=files
		d=$(conf_files $rd)
	fi
	if [[ -n $x && $d != *"# configuration file $x:"* ]]; then
		d+=$'\n'"# configuration file $x:"$'\n'$(r_root "$x" cat -- "$x" 2>/dev/null)
	fi
	[[ $SEEN == files ]] && nc=1
	TREE=$(LC_ALL=C awk -v dir="$CD" -v nver="$NVER" -v su="$su" -v files="$nc" -v extra="$x" "$TREE_AWK" <<<"$d")
}
tree_site() { # engine file -> TS, the index of its site, 1 = it is none
	local i
	for ((i = 0; i < ${#S_PATH[@]}; i++)); do
		[[ ${S_PATH[i]} == "$1" || $CD/sites-enabled/${S_NAME[i]} == "$1" ]] && TS=$i && return 0
	done
	TS=""
	return 1
}

# --- Certificates --------------------------------------------------------------------
x509_date() { # "Jan  2 03:04:05 2027 GMT" -> XD, days since 1970 ; 1 = no date
	local m d t y k="JanFebMarAprMayJunJulAugSepOctNovDec"
	read -r m d t y _ <<<"$1"
	[[ ${#m} == 3 && $k == *"$m"* && $d =~ ^[0-9]{1,2}$ && $y =~ ^[0-9]{4}$ ]] && declare -F dt_civil >/dev/null || return 1
	k=${k%%"$m"*}
	dt_civil "$y" "$((${#k} / 3 + 1))" "$d"
	XD=$CIV
}
cert_look() { # root(0/1) file -> CS: ok | soon | late | expired | future | missing | no access | not readable ; CDAYS, CTEXT
	local rd="" l now y m d
	CS="" CDAYS="" CTEXT=""
	if [[ ! -r $2 ]]; then
		if (($1)) && [[ -n $SUDO ]] && as_root test -e "$2" 2>/dev/null; then
			rd=as_root
		elif [[ -e $2 || ( ! -x ${2%/*} && -d ${2%/*} ) ]] || ! way_seen "$2"; then
			CS="no access"
			return
		else
			CS=missing
			return
		fi
	fi
	command -v openssl >/dev/null 2>&1 || return 0
	CS="not readable"
	CTEXT=$($rd openssl x509 -noout -text -in "$2" 2>/dev/null </dev/null) || return 0
	while IFS= read -r l; do
		case $l in
		*"Not After"*) x509_date "${l#*: }" && CDAYS=$XD ;;
		*"Not Before"*) x509_date "${l#*: }" && y=$XD ;;
		esac
	done <<<"$CTEXT"
	CS=ok
	[[ -n $CDAYS ]] || return 0
	l=$y
	read -r y m d <<<"$(date -u '+%Y %m %d')"
	dt_civil "$y" "$m" "$d"
	now=$CIV
	CDAYS=$((CDAYS - now))
	if ((CDAYS <= 0)) && ! $rd openssl x509 -noout -checkend 0 -in "$2" >/dev/null 2>&1 </dev/null; then
		CS=expired
	elif [[ -n $l ]] && ((l > now)); then
		CS=future
	elif ((CDAYS <= SSL_C)); then
		CS=late
	elif ((CDAYS <= SSL_W)); then CS=soon; fi
}
way_seen() { # path : 0 = its folders can be looked into, so "not there" is true
	local p=${1%/*}
	while [[ -n $p && ! -e $p ]]; do p=${p%/*}; done
	[[ -x ${p:-/} ]]
}
cert_word() { # state days -> CW, CWC (g y r d)
	CWC=g CW="$2 days left"
	[[ -n $2 ]] || CW="expiry unknown"
	case $1 in
	soon) CWC=y ;;
	late) CWC=r ;;
	expired) CW="expired $((-$2)) days ago" CWC=r ;;
	future) CW="not valid yet" CWC=r ;;
	missing) CW="the file is missing" CWC=r ;;
	"no access") CW="only root can read it" CWC=d ;;
	"not readable") CW="no certificate in that file" CWC=r ;;
	"") CW="not looked at (openssl is missing)" CWC=d ;;
	esac
}
cert_sans() { # CTEXT -> SANS, its names
	local l next=0
	SANS=""
	while IFS= read -r l; do
		if ((next)); then
			l=${l//DNS:/}
			SANS=${l//[, ]/ }
			break
		fi
		[[ $l == *"Subject Alternative Name"* ]] && next=1
	done <<<"$CTEXT"
	read -r -a SANA <<<"$SANS"
	SANS=${SANA[*]-}
}
covers() { # name : is it in SANS? A "*" stands for one label ; .x is x and *.x
	local n=$1 s
	[[ $n == .* ]] && { covers "${n#.}" && covers "*$n" && return 0 || return 1; }
	for s in ${SANA[@]+"${SANA[@]}"}; do
		shopt -s nocasematch
		if [[ "$s" == "$n" ]] || [[ $s == \*.* && $n != \*.* && $n == *.* && "${n#*.}" == "${s#\*.}" ]]; then
			shopt -u nocasematch
			return 0
		fi
		shopt -u nocasematch
	done
	return 1
}

# The certificates the ssl tool manages (tools/ssl/AGENTS.md): certbot's renewal files,
# and what acme.sh installed (its own folder is not for other programs, acme.sh says).
certs_list() { # -> CL_N CL_C CL_K CL_E ; CL_NOTE
	local f l c k v le=${CERTBOT_DIR:-/etc/letsencrypt} ac=${ACME_HOME:-${LE_WORKING_DIR:-${HOME:-}/.acme.sh}}
	CL_N=() CL_C=() CL_K=() CL_E=() CL_NOTE=""
	while IFS= read -r f; do
		[[ $f == *.conf ]] || continue
		c="" k=""
		while IFS= read -r l; do
			case $l in "fullchain = "*) c=${l#*= } ;; "privkey = "*) k=${l#*= } ;; "["*) break ;; esac
		done < <(r_root "$le/renewal/$f" cat -- "$le/renewal/$f" 2>/dev/null)
		f=${f%.conf}
		[[ -n $c ]] || c=$le/live/$f/fullchain.pem
		[[ -n $k ]] || k=$le/live/$f/privkey.pem
		CL_N+=("$f") CL_C+=("$c") CL_K+=("$k") CL_E+=(certbot)
	done < <([[ -d $le/renewal ]] && r_root "$le/renewal" ls -1 "$le/renewal" 2>/dev/null)
	for f in "$ac"/*/*.conf; do
		[[ -r $f ]] || continue
		v=${f%/*}
		v=${v##*/}
		[[ ${v%_ecc}.conf == "${f##*/}" ]] || continue
		c="" k=""
		while IFS= read -r l; do
			l=${l//\'/}
			case $l in Le_RealFullChainPath=*) c=${l#*=} ;; Le_RealKeyPath=*) k=${l#*=} ;; esac
		done <"$f"
		if [[ -n $c && -n $k ]]; then
			CL_N+=("${v%_ecc}") CL_C+=("$c") CL_K+=("$k")
			if [[ $v == *_ecc ]]; then CL_E+=("acme.sh ecc"); else CL_E+=("acme.sh"); fi
		else CL_NOTE+="${CL_NOTE:+, }${v%_ecc}"; fi
	done
	[[ -z $CL_NOTE ]] || CL_NOTE="Not installed for a server yet, so not offered (ssl tool, I): $CL_NOTE"
	((${#CL_N[@]}))
}
cert_fits() { # index names : 0 = nginx can use it for these names ; WHY
	local c=${CL_C[$1]} k=${CL_K[$1]} n a b miss="" u="" rd=""
	WHY=""
	local LC_ALL=C
	[[ $c =~ ^([A-Za-z]:)?/[A-Za-z0-9._@+/-]+$ && $k =~ ^([A-Za-z]:)?/[A-Za-z0-9._@+/-]+$ ]] || {
		WHY="its path holds characters this tool does not write into a config"
		return 1
	}
	command -v openssl >/dev/null 2>&1 || {
		WHY="openssl is missing: the certificate cannot be checked"
		return 1
	}
	cert_look 1 "$c"
	case $CS in
	ok | soon | late) ;;
	*)
		cert_word "$CS" "$CDAYS"
		WHY="$c: $CW"
		return 1
		;;
	esac
	cert_sans
	set -f # *.example.com is a name here
	for n in $2; do covers "$n" || miss+="${miss:+, }$n"; done
	set +f
	[[ -z $miss ]] || {
		WHY="it is not for $miss (it is for ${SANS:-no name})"
		return 1
	}
	[[ -r $c ]] || rd=as_root
	a=$($rd openssl x509 -noout -pubkey -in "$c" 2>/dev/null </dev/null)
	rd=""
	[[ -r $k ]] || rd=as_root
	$rd test -f "$k" 2>/dev/null || {
		WHY="its key $k is missing"
		return 1
	}
	b=$($rd openssl pkey -pubout -passin pass: -in "$k" 2>/dev/null </dev/null)
	[[ -n $b ]] || {
		WHY="its key $k cannot be read (a passphrase?)"
		return 1
	}
	[[ $a == "$b" ]] || {
		WHY="the key $k does not belong to the certificate"
		return 1
	}
	# The master reads both files. As root it can; under another account they must be open to it.
	[[ $NPID =~ ^[0-9]+$ && -r /proc/$NPID/status ]] && while read -r n a b _; do [[ $n == Uid: ]] && u=$b; done <"/proc/$NPID/status"
	if [[ -n $u && $u != 0 ]]; then
		if [[ $u == "${EUID:-}" ]]; then
			[[ -r $c && -r $k ]] || WHY="nginx runs as user $u, who cannot read it"
		elif [[ -n $SUDO ]]; then
			as_root -u "#$u" test -r "$c" 2>/dev/null && as_root -u "#$u" test -r "$k" 2>/dev/null || WHY="nginx runs as user $u, who cannot read it"
		else WHY="nginx runs as user $u: whether it can read the key cannot be seen from here"; fi
	fi
	[[ -z $WHY ]]
}
http2_way() { # -> H2W: new (http2 on;), old (a word of listen), "" (not built in)
	local a b c _ v
	H2W=""
	v=$("$NGINX_BIN" -V 2>&1)
	[[ $v == *--with-http_v2_module* ]] || return 0
	H2W=old
	IFS=. read -r a b c _ <<<"${NVER%%[!0-9.]*}"
	[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] || return 0
	c=${c:-0}
	((a > 1 || (a == 1 && (b > 25 || (b == 25 && c >= 1))))) && H2W=new
	return 0
}
https_lines() { # listen-addresses implicit(0/1) has443(0/1) certificate key name http2(y/n) redirect(y/n) : the lines to add
	local a o="" i=$ND
	[[ $3 == 0 && $7 == y && $H2W == old ]] && o=" http2"
	printf '%s# toolbox: HTTPS with the certificate %s\n' "$i" "$6"
	(($2)) && printf '%slisten 80;\n' "$i" # without any listen line it was port 80: that has to stay
	for a in $1; do
		a=${a%:*}
		if [[ $a == \* ]]; then a=443; else a=$a:443; fi
		printf '%slisten %s ssl%s;\n' "$i" "$a" "$o"
	done
	[[ $7 == y && $H2W == new ]] && printf '%shttp2 on;\n' "$i"
	printf '%sssl_certificate %s;\n%sssl_certificate_key %s;\n' "$i" "$4" "$i" "$5"
	[[ $8 == y ]] || return 0
	printf '%s# toolbox: HTTP goes to HTTPS, but not the request that renews the certificate\n' "$i"
	# shellcheck disable=SC2016
	printf '%sset $toolbox_https $scheme;\n%sif ($uri ~ "^/\\.well-known/acme-challenge/") { set $toolbox_https ok; }\n%sif ($toolbox_https = http) { return 301 https://$host$request_uri; }\n' "$i" "$i" "$i"
}
put_lines() { # text-file file line column : the file with the text behind the "{" that stands there ; 1 = it does not
	local at
	# The place in bytes; the rest of that line stays on it when it is empty or a comment.
	at=$(LC_ALL=C awk -v l="$3" -v c="$4" '
		NR < l { n += length($0) + 1; next }
		substr($0, c, 1) != "{" { exit 1 }
		{ r = substr($0, c + 1); cr = r ~ /\r$/; if (r ~ /^[ \t\r]*(#.*)?$/) print n + length($0) + 1, 1, cr + 0; else print n + c, 0, 0; exit }' "$2") || return 1
	[[ -n $at ]] || return 1
	# shellcheck disable=SC2086
	set -- "$1" "$2" $at
	head -c "$3" "$2"
	(($4)) || printf '\n'
	if (($5)); then awk '{ printf "%s\r\n", $0 }' "$1"; else cat -- "$1"; fi
	tail -c "+$(($3 + 1))" "$2"
}
open_443() { # does something answer on port 443 of this machine?
	(ut_tmo 3 bash -c ': </dev/tcp/127.0.0.1/443') >/dev/null 2>&1
}

attach_find() { # site index -> AT_F AT_L AT_C (file, line and column of its "{"), AT_NAMES AT_ON AT_IMP ; 1 = WHY
	local i=$1 f=${S_PATH[$1]} a b c d e g n=0 x="" srv="" fs=$'\034' all=" " mine=" "
	WHY="" AT_ON="" AT_443=0 AT_IMP=0
	case ${S_KIND[i]} in main)
		WHY="the server blocks stand in ${CONF##*/} itself: move the site to a file of its own first"
		return 1
		;;
	esac
	a="$CD/sites-enabled/${S_NAME[i]}"
	if [[ ${S_KIND[i]} == avail && -e $a && ! $a -ef $f ]]; then
		WHY="sites-enabled/${S_NAME[i]} is a copy, not a link: nginx reads that one"
		return 1
	fi
	[[ ${S_STATE[i]} == disabled ]] && x=$f
	conf_tree 1 "$x"
	while IFS=$fs read -r a b c d e g; do
		case $a in
		X)
			WHY="a part of the config cannot be read: $b"
			return 1
			;;
		A)
			tree_site "$c" && [[ $TS == "$i" ]] || continue
			n=$((n + 1))
			srv=$b AT_L=$d AT_C=$e WHY=$g
			;;
		esac
	done <<<"$TREE"
	if ((n != 1)); then
		WHY="$n server blocks in the file: which one is meant is not clear. Edit it by hand (e)"
		((n)) || WHY="no server block of this file is in the config that nginx reads"
		return 1
	fi
	[[ -z $WHY ]] || return 1
	AT_F=$f
	while IFS=$fs read -r a b c d e g; do
		case $a in
		V) [[ $b == "$srv" ]] && AT_NAMES=$e AT_IMP=$g ;;
		N)
			[[ $b == "$srv" ]] && { [[ " $AT_ON " == *" $c "* ]] || [[ " $AT_ON" == *" ${c%:*}:"* ]] || AT_ON+="${AT_ON:+ }$c"; }
			[[ $c == *:443 ]] && AT_443=1 all+="${c%:*} "
			;;
		esac
	done <<<"$TREE"
	# An address of its own wins over "*": whoever listens there gets every request for it, so
	# the two must not be mixed by a line this tool adds.
	set -f
	for a in $AT_ON; do mine+="${a%:*} "; done
	for a in $mine; do
		[[ $all == *" $a "* ]] && continue
		b="*"
		[[ $a == \[* ]] && b="[::]"
		if [[ $a != "$b" ]]; then
			[[ $all == *" $b "* ]] && WHY="it listens on $a only, and other sites have HTTPS on $b: with a 443 line for $a they would get no request there any more"
			continue
		fi
		for c in $all; do
			case $c in "*" | "[::]") continue ;; \[*) [[ $b == "[::]" ]] || continue ;; *) [[ $b == "*" ]] || continue ;; esac
			[[ $mine == *" $c "* ]] || WHY="another site has HTTPS on the address $c alone: requests to it would never reach this site"
		done
	done
	set +f
	[[ -z $WHY ]] || return 1
	((AT_443)) || ! open_443 || {
		WHY="another program answers on port 443 of this machine: nginx could not open it"
		return 1
	}
}

do_attach() { # A [site index, certificate name] : HTTPS for a site, with a certificate of the ssl tool
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here A "attaching a certificate works on sites"
		return
	}
	sel_gi || return
	local i=$GI n=${S_NAME[$GI]} k pick=${1:-} list="" h2=y redir=y ok="" bad="" tmp=""
	[[ ${S_STATE[i]} != broken ]] || {
		toast "$n links to a file that is gone" "$YE"
		cli_done 1
		return
	}
	need_bin && may "${S_PATH[i]}" || return
	term_open "HTTPS for $n"
	if ! attach_find "$i"; then
		printf '  %sThis tool cannot add HTTPS here: %s.%s\n  Nothing was changed.\n' "$YE" "$WHY" "$R"
		cli_done 1
		term_close "not done: $WHY" "$YE"
		return
	fi
	printf '  file  : %s\n  names : %s\n  listen: %s\n\n' "$AT_F" "$AT_NAMES" "$AT_ON"
	if ! certs_list; then
		printf '  The ssl tool knows no certificate yet. %s\n' "$CL_NOTE"
		cli_done 1
		term_close "no certificate to attach: get one in the ssl tool (O)" "$YE"
		return
	fi
	for ((k = 0; k < ${#CL_N[@]}; k++)); do
		if [[ -n $pick && ${CL_N[k]} != "$pick" ]]; then continue; fi
		if cert_fits "$k" "$AT_NAMES"; then
			ok+=" $k"
			list+="${list:+|}${CL_N[k]}  (${CL_E[k]}, $CDAYS days left)"
		else bad+="  ${CL_N[k]}: $WHY"$'\n'; fi
	done
	[[ -z $bad ]] || printf '  %sNot for this site:%s\n%s\n' "$DI" "$R" "$bad"
	[[ -z $CL_NOTE ]] || printf '  %s%s%s\n\n' "$DI" "$CL_NOTE" "$R"
	if [[ -z $ok ]]; then
		cli_done 1
		term_close "no certificate fits ${AT_NAMES// /, }${pick:+ (asked for: $pick)}" "$YE"
		return
	fi
	http2_way
	k=${ok# }
	k=${k%% *}
	if ((!CLI_ON)); then
		form_new
		form_note "$n answers to: $AT_NAMES. HTTPS lines are added at the top of its server block; nothing else in the file changes."
		form_add pick certificate pick "" "from the ssl tool, checked for these names" "$list"
		form_add redir "send HTTP to HTTPS" yn y "/.well-known/acme-challenge/ stays on HTTP, so renewing goes on working"
		[[ -n $H2W ]] && form_add h2 "HTTP/2" yn y
		form_run Show || {
			term_close "nothing changed"
			return
		}
		for k in $ok; do [[ $pick == "${CL_N[k]}  (${CL_E[k]},"* ]] && break; done
	fi
	# The place again, from the file as it is now; what is shown is what is written.
	scratch "$AT_F" "${AT_F##*/}" || {
		term_close "could not read $AT_F" "$RE"
		return
	}
	local want
	sum_of "$AT_F"
	want=$SUM
	ND="    "
	https_lines "$AT_ON" "$AT_IMP" "$AT_443" "${CL_C[k]}" "${CL_K[k]}" "${CL_N[k]}" "$h2" "$redir" >"$BG_DIR/https"
	if ! put_lines "$BG_DIR/https" "$tmp" "$AT_L" "$AT_C" >"$tmp.new"; then
		cli_done 1
		term_close "nothing changed: the server block is not where nginx sees it (was the file changed just now?)" "$RE"
		return
	fi
	show_diff "$tmp" "$tmp.new"
	if ! confirm_yes "  Write this to $AT_F? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	sum_of "$AT_F"
	if [[ $SUM != "$want" ]]; then
		cli_done 1
		term_close "$AT_F changed meanwhile: nothing written" "$YE"
		return
	fi
	printf '\n'
	tx_begin https "$AT_F"
	file_off "$AT_F"
	if tx_put "$tmp.new" "$AT_F"; then tx_end "$n has HTTPS with ${CL_N[k]} (P tests it)"; else tx_fail "$AT_F could not be written"; fi
	rm -f -- "$tmp" "$tmp.new"
}

# --- NGX-8: ask the site, here, without DNS -------------------------------------------
host_has() { # address : 0 = it is one of this machine, 1 = it is not, or nobody can say
	local a=$1 l
	case $a in 127.* | ::1 | localhost) return 0 ;; esac
	if [[ -z $ADDRS ]]; then
		ADDRS=$({ ip -o addr show 2>/dev/null || ifconfig -a 2>/dev/null || awk '/32 host LOCAL/ { print p } { p = $2 }' /proc/net/fib_trie; } 2>/dev/null)
		ADDRS=" ${ADDRS//[$'\n\t'\/%]/ } "
	fi
	l=$ADDRS
	[[ $l == *" $a "* || $l == *":$a "* ]]
}
probe_where() { # host port scheme -> PW, the address on this machine that answers for it ; 1 = none, WHY
	local a b c d e g want n hit=0 fs=$'\034' p
	PW="" PWO=""
	WHY="no site here has that name on port $2"
	while IFS=$fs read -r a b c d e g; do
		[[ $a == V ]] && want=$e && continue
		[[ $a == N && $c == *":$2" ]] || continue
		hit=0
		for n in $want; do
			case $n in
			\"\" | _ | '~'*) continue ;;
			.*) [[ $1 == "${n#.}" || $1 == *"$n" ]] && hit=1 ;;
			\*.*) [[ $1 == *"${n#\*}" ]] && hit=1 ;;
			*.\*) [[ $1 == "${n%\*}"* ]] && hit=1 ;;
			*) [[ $1 == "$n" ]] && hit=1 ;;
			esac
		done
		((hit)) || continue
		p=${c%:*}
		case $p in
		\*) p=127.0.0.1 ;;
		"[::]") p="[::1]" ;;
		esac
		n=${p#[}
		if ! host_has "${n%]}"; then
			WHY="it cannot be seen that $p is an address of this machine"
			continue
		fi
		PW=$p PWO=$d WHY=""
		[[ $p == "[::1]" ]] || return 0 # IPv4 when there is both
	done <<<"$TREE"
	[[ -n $PW ]]
}
probe_get() { # url host port address options : one request -> PC PT PV PR (code, time, version, where to), PE
	local out rc
	local -a c=(curl -q -sS -g --noproxy '*' --proto '=http,https' --connect-timeout 5 -m "${NGINX_PROBE_TIME:-10}" -o /dev/null -w '%{http_code}|%{time_total}|%{http_version}|%{redirect_url}')
	[[ $2 == \[* || $2 =~ ^[0-9.]+$ ]] || c+=(--resolve "$2:$3:$4")
	case " $5 " in *" proxy_protocol "*) c+=(--haproxy-protocol) ;; esac
	PE="" PS=""
	out=$("${c[@]}" --url "$1" 2>"$BG_DIR/probe.err")
	rc=$?
	case $rc in 35 | 51 | 58 | 60 | 77 | 83)
		PS=$(head -1 "$BG_DIR/probe.err")
		PS=${PS#curl: (*) }
		((rc == 35)) || { out=$("${c[@]}" -k --url "$1" 2>"$BG_DIR/probe.err") && rc=0; }
		;;
	esac
	((rc == 0)) || { PE=$(head -1 "$BG_DIR/probe.err") PE=${PE#curl: (*) }; }
	ctl_clean PE "$PE"
	ctl_clean PS "$PS"
	ctl_clean out "$out"
	IFS='|' read -r PC PT PV PR <<<"$out"
	return $rc
}
probe_cert() { # host port address : one line about the certificate that is served
	local o
	command -v openssl >/dev/null 2>&1 && declare -F ut_tmo >/dev/null || return 0
	o=$(ut_tmo 8 openssl s_client -connect "$3:$2" -servername "$1" </dev/null 2>/dev/null)
	[[ $o == *"BEGIN CERTIFICATE"* ]] || return 0
	printf '%s\n' "$o" >"$BG_DIR/probe.crt"
	cert_look 0 "$BG_DIR/probe.crt"
	cert_sans
	cert_word "$CS" "$CDAYS"
	ctl_clean SANS "$SANS"
	printf '      certificate for %s · %s\n' "${SANS:-no name}" "$CW"
}
probe_url() { # url options : that address and where it leads, as long as that is here
	local u=$1 o=$2 s h p hop=0 c
	local LC_ALL=C
	while ((hop < 6)); do
		if [[ ! $u =~ ^(https?)://(\[[0-9a-fA-F:]+\]|[A-Za-z0-9._-]+)(:([0-9]{1,5}))?(/.*)?$ ]]; then
			printf '      → %s: not followed\n' "${u:0:200}"
			return 0
		fi
		s=${BASH_REMATCH[1]} h=${BASH_REMATCH[2]} p=${BASH_REMATCH[4]}
		[[ $h != *[A-Z]* ]] || h=$(printf '%s' "$h" | tr 'A-Z' 'a-z')
		[[ -n $p ]] || { if [[ $s == https ]]; then p=443; else p=80; fi; }
		if ((hop)) || [[ -z $PW ]]; then
			if ! probe_where "$h" "$p"; then
				printf '      → %s  %snot followed: %s%s\n' "${u:0:200}" "$YE" "$WHY" "$R"
				return 0
			fi
			o=$PWO
		fi
		case $PCHAIN in *" $u "*)
			printf '      → %s  %sin a circle%s\n' "$u" "$RE" "$R"
			PBAD=$((PBAD + 1))
			return 0
			;;
		esac
		case $'\n'$PSEEN in *$'\n'"$u $PW"$'\n'*)
			((hop)) && printf '      → %s (see above)\n' "$u"
			return 0
			;;
		esac
		PCHAIN+=" $u "
		PSEEN+="$u $PW"$'\n'
		if probe_get "$u" "$h" "$p" "$PW" "$o"; then
			c=$GR
			case $PC in 5*) c=$RE PBAD=$((PBAD + 1)) ;; 4*) c=$YE ;; esac
			printf '  %s%s%s  %ss  %s  at %s%s\n' "$c" "$PC" "$R" "$PT" "${u:0:200}" "$PW" "${PV:+  HTTP/$PV}"
		else
			printf '  %s✖%s  %s  at %s: %s\n' "$RE" "$R" "${u:0:200}" "$PW" "$PE"
			PBAD=$((PBAD + 1))
			[[ $s == https ]] && probe_cert "$h" "$p" "$PW"
			return 0
		fi
		if [[ $s == https ]]; then
			[[ -z $PS ]] || { printf '      %snot trusted: %s%s\n' "$RE" "$PS" "$R" && PBAD=$((PBAD + 1)); }
			probe_cert "$h" "$p" "$PW"
		fi
		[[ -n $PR && $PC == 3* ]] || return 0
		u=$PR
		hop=$((hop + 1))
	done
	printf '      %s… and on: more than 5 redirects%s\n' "$RE" "$R"
	PBAD=$((PBAD + 1))
}
probe_site() { # site index : every name on every port it listens on
	local i=$1 a b c d e g names n x p s k=0 left=0 mine=0 srv="" fs=$'\034'
	PBAD=0 PSEEN="" PCHAIN=""
	while IFS=$fs read -r a b c d e g; do
		if [[ $a == V ]]; then
			mine=0
			tree_site "$c" && [[ $TS == "$i" ]] && mine=1 names=$e srv=$b
			continue
		fi
		[[ $a == N ]] && ((mine)) && [[ $b == "$srv" ]] || continue
		p=${c##*:}
		case $c in
		unix:* | */udp)
			printf '  %s%s: not asked (only TCP)%s\n' "$DI" "$c" "$R"
			continue
			;;
		esac
		x=${c%:*}
		case $x in \*) x=127.0.0.1 ;; "[::]") x="[::1]" ;; esac
		n=${x#[}
		if ! host_has "${n%]}"; then
			printf '  %s%s: not asked, it cannot be seen that it is an address of this machine%s\n' "$YE" "$c" "$R"
			continue
		fi
		s=http
		case " $d " in *" ssl "*) s=https ;; esac
		[[ $p == 80 && $s == http || $p == 443 && $s == https ]] && p="" || p=:$p
		set -f
		for n in $names; do
			case $n in \"\" | _ | '~'* | *\** | .* | *[!a-z0-9._-]*) printf '  %s%s: a pattern or no host name, nothing to ask for%s\n' "$DI" "$n" "$R" && continue ;; esac
			k=$((k + 1))
			((k <= 12)) || { left=$((left + 1)) && continue; }
			PW=$x PCHAIN=""
			probe_url "$s://$n$p/" "$d"
		done
		set +f
		if [[ -z $names || $names == _ || $names == '""' ]]; then
			if [[ $e == 1 ]]; then
				k=$((k + 1))
				PW=$x PCHAIN=""
				probe_url "$s://$x$p/" "$d"
			else printf '  %s%s: no name, and not the default here: nothing reaches it%s\n' "$YE" "$c" "$R"; fi
		fi
	done <<<"$TREE"
	((left)) && printf '  %s… and %s more, not asked%s\n' "$DI" "$left" "$R"
	((k)) || { PBAD=1 && printf '  %sNothing could be asked.%s\n' "$YE" "$R"; }
	return 0
}
do_probe() { # P
	need_ngx || return
	action_busy && return
	((SHEET == 0)) || {
		not_here P "asking a site works on the SITES sheet"
		return
	}
	sel_gi || return
	local n=${S_NAME[$GI]} i=$GI w=""
	if [[ ${S_STATE[i]} != enabled ]]; then
		w="$n is off: nginx does not serve it"
	elif [[ ${S_KIND[i]} == stream ]]; then
		w="$n is a stream (TCP) proxy: UPSTREAMS shows whether its target answers"
	elif ! command -v curl >/dev/null 2>&1; then
		w="curl is not installed"
	elif [[ $RUNNING != running ]]; then w="nginx is not running"; fi
	if [[ -n $w ]]; then
		toast "$w" "$YE"
		cli_done 1
		return
	fi
	term_open "Ask $n, on this machine"
	printf '  %sGET / with the name sent to nginx here: DNS is not asked, and a redirect\n  to another machine is shown, not followed.%s\n\n' "$DI" "$R"
	live_conf
	[[ -z $LC || $LC -ef $CONF ]] || printf '  %sThe running nginx uses another config: %s%s\n\n' "$YE" "$LC" "$R"
	bg_dir
	ADDRS=""
	conf_tree 1
	probe_site "$i"
	printf '\n'
	if ((PBAD)); then
		cli_done 1
		term_close "$n: something is wrong, see above" "$RE"
	else
		cli_done 0
		term_close "$n answers" "$GR"
	fi
}

# --- Our own lines in a site's file: settings (NGX-2) and maintenance (NGX-4) ---------
# One marked block behind the "{" of every server block that serves the site, and one in
# front of the first "server" for what nginx only takes at http level (geo, map, the zone of
# limit_req). The first marker holds the values. Without its block the file is, byte for
# byte, what it was. The names of variables and zones are global in nginx, hence the id.
MK_A='# >>> toolbox' MK_Z='# <<< toolbox'
# The request of a certificate renewal. Only its own kind of name, to the end: a path that a
# server behind nginx reads differently ("/..;/admin") must not get past a login.
ACME='"^/\.well-known/acme-challenge/[A-Za-z0-9_-]+$"'

marks() { # settings|maintenance file http-text server-text [line:column… line-of-"server"] : the file with these blocks instead of the old ones ("" = without)
	# shellcheck disable=SC2016
	{ cat -- "$2" && printf x; } | LC_ALL=C awk -v BINMODE=3 -v name="$1" -v hf="$3" -v sf="$4" -v at=" ${5:-} " -v first="${6:-0}" '
		function put(s) { if (o) print h; h = s; o = 1 }
		function lines(f,   l) { while ((getline l < f) > 0) put(l cr); close(f) }
		{ s = $0; cr = ""; if (s ~ /\r$/) { cr = "\r"; sub(/\r$/, "", s) } }
		s ~ "^[ \t]*# >>> toolbox " name "( |$)" { drop = 1 }
		NR == first && hf != "" { if (s !~ /^[ \t]*server([ \t{]|$)/) bad = 1; lines(hf) }
		{ if (!drop) put($0); else if (s ~ "^[ \t]*# <<< toolbox " name "$") drop = 0 }
		(k = index(at, " " NR ":")) {
			c = substr(at, k + length(NR) + 2) + 0
			if (substr(s, c, 1) != "{" || substr(s, c + 1) !~ /^[ \t]*(#.*)?$/) bad = 1
			if (sf != "") lines(sf)
		}
		END { if (bad || drop) exit 1; printf "%s", substr(h, 1, length(h) - 1) }'
}
new_id() { # -> MID, an id that no other site has
	local i
	while :; do
		printf -v MID '%04x%04x' "$RANDOM" "$RANDOM"
		for ((i = 0; i < ${#S_SET[@]}; i++)); do [[ "${S_SET[i]} ${S_MNT[i]}" == *"id=$MID"* ]] && continue 2; done
		return 0
	done
}
own_id() { # id site-index : is it a good one, and only of this site? (a file copied by hand has the same)
	local i
	[[ $1 =~ ^[0-9a-f]{8}$ ]] || return 1
	for ((i = 0; i < ${#S_SET[@]}; i++)); do [[ $i != "$2" && "${S_SET[i]} ${S_MNT[i]}" == *"id=$1"* ]] && return 1; done
	return 0
}
mark_val() { # marker-text key -> V, its value
	V=" $1"
	if [[ $V == *" $2="* ]]; then V=${V#*" $2="} V=${V%% *}; else V=""; fi
}
blocks_find() { # site index -> BF "line:column …" of every "{" that serves it, BF_S the line of the first "server", BF_IDS ; 1 = WHY
	local i=$1 a b c d e g x="" skip=" " all="" n=0 fs=$'\034' f=${S_PATH[$1]}
	local -a sl=()
	WHY="" BF="" BF_S=0 BF_IDS=" "
	a="$CD/sites-enabled/${S_NAME[i]}"
	if [[ ${S_KIND[i]} == avail && -e $a && ! $a -ef $f ]]; then
		WHY="sites-enabled/${S_NAME[i]} is a copy, not a link: nginx reads that one"
		return 1
	fi
	[[ ${S_STATE[i]} == disabled ]] && x=$f
	conf_tree 1 "$x"
	while IFS=$fs read -r a b c d e g; do
		case $a in
		V) sl[b]=$d ;;
		E) skip+="$b " ;;
		A) tree_site "$c" && [[ $TS == "$i" ]] && all+=" $b:$d:$e" ;;
		X) tree_site "$b" && [[ $TS == "$i" ]] && WHY="$b cannot be read" && return 1 ;;
		esac
	done <<<"$TREE"
	for a in $all; do
		b=${a%%:*}
		n=$((n + 1))
		[[ $skip != *" $b "* ]] || continue
		((BF_S)) || BF_S=${sl[b]}
		BF+="${BF:+ }${a#*:}" BF_IDS+="$b "
	done
	[[ -z $BF ]] || return 0
	WHY="no server block of this file is in the config that nginx reads"
	((n == 0)) || WHY="it only redirects: choose the site that it leads to"
	return 1
}
addrs_ok() { # text -> ADS, the addresses and ranges in it, one blank between them ; 1 = V is none
	local a p o
	ADS=""
	set -f
	# shellcheck disable=SC2086
	set -- ${1//,/ }
	set +f
	for a in "$@"; do
		V=$a p=${a#*/} o=${a%%/*}
		[[ $a == */* ]] || p=0
		[[ $p =~ ^[0-9]{1,3}$ ]] || return 1
		if [[ $o =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
			((10#${BASH_REMATCH[1]} < 256 && 10#${BASH_REMATCH[2]} < 256 && 10#${BASH_REMATCH[3]} < 256 && 10#${BASH_REMATCH[4]} < 256 && 10#$p < 33)) || return 1
		else [[ $o =~ ^[0-9a-fA-F:.]{2,45}$ && $o == *:*:* ]] && ((10#$p < 129)) || return 1; fi
		ADS+="${ADS:+ }$a"
	done
	return 0
}
geo_lines() { # variable : 1 for an address in ADS
	local a
	printf 'geo $%s {\n    default 0;\n' "$1"
	for a in $ADS; do printf '    %s 1;\n' "$a"; done
	printf '}\n'
}
# The text in $tmp with the new blocks, shown, asked, written, tested. PW_NEW: a new password
# file for PW_F ; PW_OLD: one that is not needed any more.
marks_write() { # settings|maintenance site-index action done-text
	local f=${S_PATH[$2]} want h=$BG_DIR/m.http s=$BG_DIR/m.srv
	scratch "$f" "${f##*/}" || {
		term_close "could not read $f" "$RE"
		return 1
	}
	sum_of "$f"
	want=$SUM
	[[ -s $h ]] || h=""
	if [[ ! -s $s ]]; then
		marks "$1" "$tmp" "" "" >"$tmp.new"
	else marks "$1" "$tmp" "$h" "$s" "$BF" "$BF_S" >"$tmp.new"; fi || {
		cli_done 1
		rm -f -- "$tmp" "$tmp.new"
		term_close "nothing changed: put a line break in front of \"server\" and behind its \"{\" first, and the two marker lines of the toolbox must be whole" "$RE"
		return 1
	}
	if cmp -s "$tmp" "$tmp.new" && [[ -z $PW_NEW ]]; then
		rm -f -- "$tmp" "$tmp.new"
		cli_done 0
		term_close "${S_NAME[$2]} is like that already"
		return 0
	fi
	cmp -s "$tmp" "$tmp.new" || show_diff "$tmp" "$tmp.new"
	[[ -z $PW_NEW ]] || printf '  %s: %s (only the hash is kept; for root and nginx to read)\n\n' "$PW_F" "$PW_WHAT"
	[[ -z $NOTES ]] || printf '%s%s%s\n' "$YE" "$NOTES" "$R"
	if ! confirm_yes "  Write this to $f? [y/N] "; then
		rm -f -- "$tmp" "$tmp.new"
		term_close "nothing changed"
		return 1
	fi
	sum_of "$f"
	if [[ $SUM != "$want" ]]; then
		cli_done 1
		rm -f -- "$tmp" "$tmp.new"
		term_close "$f changed meanwhile: nothing written" "$YE"
		return 1
	fi
	printf '\n'
	tx_begin "$3" "$f"
	file_off "$f"
	if { [[ -z $PW_NEW ]] || tx_put "$PW_NEW" "$PW_F" "$PW_MODE" "$PW_OWN"; } && { cmp -s "$tmp" "$tmp.new" || tx_put "$tmp.new" "$f"; } &&
		{ [[ -z $PW_OLD ]] || tx_del "$PW_OLD"; }; then
		tx_end "$4"
	else tx_fail "$f could not be written"; fi
	rm -f -- "$tmp" "$tmp.new"
}
site_marks() { # what title : the checks in front of both ; -> i n
	need_bin || return 1
	action_busy && return 1
	((SHEET == 0)) || {
		not_here "$1" "$2 works on sites"
		return 1
	}
	sel_gi || return 1
	i=$GI n=${S_NAME[$GI]}
	case ${S_STATE[i]}:${S_KIND[i]} in
	broken:*) toast "$n links to a file that is gone" "$YE" ;;
	*:stream) toast "$n is a stream (TCP) proxy: $2 is for web sites" "$YE" ;;
	*)
		may "${S_PATH[i]}"
		return
		;;
	esac
	cli_done 1
	return 1
}

# --- Settings of a site ----------------------------------------------------------------
GZ_TYPES="text/plain text/css text/xml text/javascript application/javascript application/json application/xml application/rss+xml application/manifest+json image/svg+xml font/ttf font/otf"
Z_ID="" Z_HD=n Z_HS=off Z_GZ=n Z_RT="" Z_BD="" Z_AL="" Z_DN="" Z_CA="" Z_PW="" Z_ON=n Z_USER="" Z_PASS="" Z_PASS2=""
PW_F="" PW_NEW="" PW_OLD="" PW_MODE="" PW_OWN="" PW_WHAT="" NOTES=""
set_read() { # marker-text -> Z_*
	local k v
	Z_ID="" Z_HD=n Z_HS=off Z_GZ=n Z_RT="" Z_BD="" Z_AL="" Z_DN="" Z_CA="" Z_PW="" Z_ON=n Z_USER="" Z_PASS="" Z_PASS2=""
	for k in ID:id HD:headers HS:hsts GZ:gzip RT:rate BD:body AL:allow DN:deny CA:cache PW:login; do
		mark_val "$1" "${k#*:}"
		v=$V
		case $k in HD:* | GZ:*) [[ $v == y ]] || v=n ;; HS:*) [[ $v == 1[dy] ]] || v=off ;; esac
		printf -v "Z_${k%:*}" '%s' "$v"
	done
	Z_AL=${Z_AL//,/ } Z_DN=${Z_DN//,/ }
	[[ $Z_PW =~ ^toolbox-[A-Za-z0-9._-]+\.htpasswd$ ]] && Z_ON=y || Z_PW=""
}
set_check() { # form check : are the values ones that may stand in a config?
	[[ -z $Z_RT || $Z_RT =~ ^[1-9][0-9]{0,4}(/m)?$ ]] || {
		form_bad Z_RT "a number (requests per second), or 30/m (per minute)"
		return 1
	}
	[[ -z $Z_BD || $Z_BD =~ ^[1-9][0-9]{0,5}[kKmMgG]?$ ]] || {
		form_bad Z_BD "a size like 50m or 1g"
		return 1
	}
	[[ -z $Z_CA || $Z_CA =~ ^[1-9][0-9]{0,3}[mhdwy]$ ]] || {
		form_bad Z_CA "a time like 1h, 30d or 1y"
		return 1
	}
	addrs_ok "$Z_AL" || {
		form_bad Z_AL "\"$V\" is not an address or a range (10.0.0.0/8)"
		return 1
	}
	Z_AL=$ADS
	addrs_ok "$Z_DN" || {
		form_bad Z_DN "\"$V\" is not an address or a range (10.0.0.0/8)"
		return 1
	}
	Z_DN=$ADS
	[[ $Z_ON == y ]] || return 0
	[[ -n $Z_PW || -n $Z_USER ]] || {
		form_bad Z_USER "the login needs a user"
		return 1
	}
	[[ -n $Z_USER ]] || return 0
	[[ $Z_USER =~ ^-?[A-Za-z0-9._@][A-Za-z0-9._@-]{0,63}$ ]] || {
		form_bad Z_USER "letters, digits and . _ @ - only"
		return 1
	}
	[[ $Z_USER != -* ]] || {
		[[ -n $Z_PW ]] && return 0
		form_bad Z_USER "there is no login yet"
		return 1
	}
	command -v openssl >/dev/null 2>&1 || {
		form_bad Z_USER "openssl is not installed: no password hash can be made"
		return 1
	}
	[[ -n $Z_PASS ]] || {
		form_bad Z_PASS "a password for $Z_USER"
		return 1
	}
	[[ $Z_PASS == "$Z_PASS2" ]] || {
		form_bad Z_PASS2 "not the same as the first"
		return 1
	}
}
set_live() { # form hook
	local o=1
	[[ $Z_ON == y ]] && o=0
	form_off Z_USER $o
	[[ $Z_USER == -* || -z $Z_USER ]] && o=1
	form_off Z_PASS $o
	form_off Z_PASS2 $o
}
pw_users() { # -> V, the names in the password file
	V=""
	[[ -z $Z_PW ]] || V=$(r_root "$CD/$Z_PW" cut -d: -f1 "$CD/$Z_PW" 2>/dev/null | tr '\n' ' ')
	ctl_clean V "${V% }"
}
pw_make() { # site-name : PW_NEW with Z_USER added, changed or gone ; 1 = said
	local h="" u=${Z_USER#-} a=-6 tf=$BG_DIR/pw.new
	# macOS and Windows have no crypt() that knows $6$; nginx does $apr1$ by itself everywhere.
	on_win || [[ ${OSTYPE:-} == darwin* ]] && a=-apr1
	if [[ $Z_USER != -* ]]; then
		h=$(printf '%s\n' "$Z_PASS" | openssl passwd "$a" -stdin 2>/dev/null)
		[[ $h == \$6\$* || $a == -apr1 ]] || h=$(printf '%s\n' "$Z_PASS" | openssl passwd -apr1 -stdin 2>/dev/null)
		Z_PASS="" Z_PASS2=""
		if [[ $h != \$6\$* && $h != \$apr1\$* ]]; then
			cli_done 1
			term_close "nothing changed: openssl made no password hash" "$RE"
			return 1
		fi
	fi
	PW_WHAT="user $u"
	if [[ -n $Z_PW ]]; then PW_F=$CD/$Z_PW; else
		Z_PW="toolbox-${1//[!A-Za-z0-9._-]/_}-$Z_ID.htpasswd"
		PW_F=$CD/$Z_PW
	fi
	[[ $Z_USER != -* ]] || PW_WHAT="without user $u"
	wf_get "$PW_F" || { # else the users in it would be lost
		term_close "nothing changed: $PW_F cannot be read" "$RE"
		return 1
	}
	(
		umask 077
		printf '%s' "$WF_OLD" | awk -F: -v u="$u" '$1 != u && NF > 1' >"$tf"
		[[ -z $h ]] || printf '%s:%s\n' "$u" "$h" >>"$tf"
	)
	if [[ ! -s $tf ]]; then
		cli_done 1
		term_close "nothing changed: $u is the only user. Switch the login off instead" "$YE"
		return 1
	fi
	PW_NEW=$tf PW_MODE=600 PW_OWN=""
	if [[ -n $SUDO || ${EUID:-1} == 0 ]] && [[ $SVC != brew ]]; then
		if [[ -n $SUDO ]] && wf_mine "$PW_F"; then
			cli_done 1
			term_close "nothing changed: $CD belongs to you, so the password file cannot be given to the group of nginx" "$YE"
			return 1
		fi
		PW_MODE=640 PW_OWN=root:$NGX_GRP
	fi
}
nver_min() { # major minor patch : the version of nginx is at least that
	local a b c
	IFS=. read -r a b c <<<"${NVER%%[!0-9.]*}"
	[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] || return 1
	((a * 1000000 + b * 1000 + ${c:-0} >= $1 * 1000000 + $2 * 1000 + $3))
}
set_lines() { # -> the two texts in BG_DIR, NOTES (what nginx will not do as one may think)
	local i="    " a b c d e g k=" " hs="" fs=$'\034' inh=0 own=0 top=0 x="" id=$Z_ID
	NOTES=""
	: >"$BG_DIR/m.http"
	: >"$BG_DIR/m.srv"
	[[ $Z_HD$Z_GZ$Z_ON == nnn && $Z_HS == off && -z $Z_RT$Z_BD$Z_AL$Z_DN$Z_CA ]] && return 0
	# An add_header in a location drops those of the server block, and one in the server block
	# those of http. From 1.29.3 nginx can be told to keep them.
	while IFS=$fs read -r a b c d e g; do
		[[ $a == D ]] || continue
		x=${g#*"$fs"} g=${g%%"$fs"*}
		if [[ $b == 0 ]]; then
			[[ $g == add_header ]] && top=1
			continue
		fi
		[[ $BF_IDS == *" $b "* ]] || continue
		case $g:$e in
		add_header:server) own=1 k+="$x " ;;
		add_header:*) hs+="${hs:+, }${e}" ;;
		limit_req:server | auth_basic:server | expires:server) ;;
		client_max_body_size:server) [[ -z $Z_BD ]] || NOTES+="  Line $d sets client_max_body_size too: take that line out first, nginx refuses both."$'\n' ;;
		limit_req:*) [[ -z $Z_RT ]] || NOTES+="  location $e has its own limit_req: only that one counts there."$'\n' ;;
		auth_basic:*) [[ $Z_ON == n ]] || NOTES+="  location $e has its own auth_basic: only that one counts there."$'\n' ;;
		client_max_body_size:*) [[ -z $Z_BD ]] || NOTES+="  location $e has its own client_max_body_size: only that one counts there."$'\n' ;;
		expires:*) [[ -z $Z_CA ]] || NOTES+="  location $e has its own expires: only that one counts there."$'\n' ;;
		esac
	done <<<"$TREE"
	k=$(printf '%s' "$k" | tr 'A-Z' 'a-z')
	{
		printf '%s settings (http)\n' "$MK_A"
		ADS=$Z_AL
		[[ -z $Z_AL ]] || geo_lines "toolbox_ok_$id"
		ADS=$Z_DN
		[[ -z $Z_DN ]] || geo_lines "toolbox_deny_$id"
		[[ -z $Z_RT ]] || printf 'limit_req_zone $binary_remote_addr zone=toolbox_rate_%s:10m rate=%sr/%s;\n' "$id" "${Z_RT%/m}" "$([[ $Z_RT == */m ]] && printf m || printf s)"
		# A map, no location: a location for pictures would take them away from a proxy_pass.
		[[ -z $Z_CA ]] || printf 'map "$sent_http_cache_control|$uri" $toolbox_cache_%s {\n    default off;\n    "~*^\\|.*\\.(css|js|mjs|png|jpe?g|gif|webp|avif|ico|svg|woff2?|ttf|otf|mp4|webm)$" %s;\n}\n' "$id" "$Z_CA"
		printf '%s settings\n' "$MK_Z"
	} >"$BG_DIR/m.http"
	[[ -n $Z_AL$Z_DN$Z_RT$Z_CA ]] || : >"$BG_DIR/m.http"
	{
		printf '%s%s settings id=%s headers=%s hsts=%s gzip=%s rate=%s body=%s allow=%s%s cache=%s login=%s (S in the nginx tool changes them)\n' \
			"$i" "$MK_A" "$id" "$Z_HD" "$Z_HS" "$Z_GZ" "$Z_RT" "$Z_BD" "${Z_AL// /,}" "${Z_DN:+ deny=${Z_DN// /,}}" "$Z_CA" "$([[ $Z_ON == n ]] || printf '%s' "$Z_PW")"
		if [[ -n $Z_AL$Z_DN ]]; then
			if [[ -n $Z_AL ]]; then
				printf '%sset $toolbox_no 1;\n%sif ($toolbox_ok_%s) { set $toolbox_no 0; }\n' "$i" "$i" "$id"
			else printf '%sset $toolbox_no 0;\n' "$i"; fi
			# After the allow list: an address in both is refused.
			[[ -z $Z_DN ]] || printf '%sif ($toolbox_deny_%s) { set $toolbox_no 1; }\n' "$i" "$id"
			printf '%sif ($uri ~ %s) { set $toolbox_no 0; }\n%sif ($toolbox_no) { return 403; }\n' "$i" "$ACME" "$i"
		fi
		if [[ $Z_ON == y ]]; then
			printf '%sset $toolbox_login "Login";\n%sif ($uri ~ %s) { set $toolbox_login off; }\n' "$i" "$i" "$ACME"
			printf '%sauth_basic $toolbox_login;\n%sauth_basic_user_file "%s/%s";\n' "$i" "$i" "$CD" "$Z_PW"
		fi
		if [[ -n $Z_RT ]]; then
			a=${Z_RT%/m}
			((a = a * 2, a > 1000)) && a=1000
			printf '%slimit_req zone=toolbox_rate_%s burst=%s nodelay;\n%slimit_req_status 429;\n' "$i" "$id" "$a" "$i"
		fi
		[[ -z $Z_BD ]] || printf '%sclient_max_body_size %s;\n' "$i" "$Z_BD"
		[[ -z $Z_CA ]] || printf '%sexpires $toolbox_cache_%s;\n' "$i" "$id"
		if [[ $Z_GZ == y ]]; then
			printf '%sgzip on;\n%sgzip_vary on;\n%sgzip_proxied any;\n%sgzip_comp_level 5;\n%sgzip_min_length 1024;\n%sgzip_types %s;\n' "$i" "$i" "$i" "$i" "$i" "$i" "$GZ_TYPES"
			((NGX_BR)) && printf '%sbrotli on;\n%sbrotli_comp_level 5;\n%sbrotli_types %s;\n' "$i" "$i" "$i" "$GZ_TYPES"
		fi
		if [[ $Z_HD == y || $Z_HS != off ]]; then
			nver_min 1 29 3 && ((!top || !own)) && inh=1
			((inh)) && printf '%sadd_header_inherit merge;\n' "$i"
			if [[ $Z_HD == y ]]; then
				[[ $k == *" x-content-type-options "* ]] || printf '%sadd_header X-Content-Type-Options "nosniff" always;\n' "$i"
				[[ $k == *" x-frame-options "* ]] || printf '%sadd_header X-Frame-Options "SAMEORIGIN" always;\n' "$i"
				[[ $k == *" referrer-policy "* ]] || printf '%sadd_header Referrer-Policy "strict-origin-when-cross-origin" always;\n' "$i"
			fi
			a=86400
			[[ $Z_HS == 1y ]] && a=31536000
			[[ $Z_HS == off || $k == *" strict-transport-security "* ]] || printf '%sadd_header Strict-Transport-Security "max-age=%s" always;\n' "$i" "$a"
		fi
		printf '%s%s settings\n' "$i" "$MK_Z"
	} >"$BG_DIR/m.srv"
	if [[ $Z_HD == y || $Z_HS != off ]] && ((!inh)); then
		[[ -z $hs ]] || NOTES+="  These locations have add_header lines of their own, and nginx then sends none of the new headers there: $hs."$'\n'
		((top && !own)) && NOTES+="  ${CONF##*/} sets headers for all sites: with headers in this server block nginx leaves those out here."$'\n'
	fi
	[[ -z $Z_AL || -z $Z_DN ]] || NOTES+="  \"Not from\" is stronger than \"only from\": an address in both is refused."$'\n'
	[[ -z $Z_RT$Z_AL$Z_DN ]] || NOTES+="  Addresses are those that nginx sees: behind a proxy or a CDN that is the proxy, unless real_ip is set up."$'\n'
	[[ $Z_HS != 1y ]] || NOTES+="  HSTS: browsers refuse plain HTTP for this name for a year, also when HTTPS breaks. There is no way back for them."$'\n'
	return 0
}
do_settings() { # S [setting value]
	local i n k
	site_marks S settings || return
	set_read "${S_SET[i]}"
	term_open "Settings — $n"
	if ! blocks_find "$i"; then
		cli_done 1
		term_close "not done: $WHY" "$YE"
		return
	fi
	[[ $CD =~ ^([A-Za-z]:)?/[A-Za-z0-9._@+/\ -]+$ ]] || Z_PW="" # the path goes into the config
	PW_NEW="" PW_OLD="" PW_F=""
	k=$Z_PW
	if (($#)); then
		case $1 in
		headers | gzip) [[ $2 == on || $2 == off ]] && { [[ $2 == on ]] && V=y || V=n; } ;;
		hsts) [[ $2 == off || $2 == 1[dy] ]] && V=$2 ;;
		rate | body | allow | deny | cache) V=$2 && { [[ $2 != off ]] || V=""; } ;;
		login | login-remove) V=$2 ;;
		*) false ;;
		esac || {
			cli_bad "\"$1 $2\": headers, gzip on|off; hsts off|1d|1y; rate, body, allow, deny, cache VALUE|off; login USER|off; login-remove USER"
			return
		}
		case $1 in
		headers) Z_HD=$V ;;
		gzip) Z_GZ=$V ;;
		hsts) Z_HS=$V ;;
		rate) Z_RT=$V ;;
		body) Z_BD=$V ;;
		allow) Z_AL=$V ;;
		deny) Z_DN=$V ;;
		cache) Z_CA=$V ;;
		login-remove) Z_ON=y Z_USER=-$V ;;
		login)
			Z_ON=y Z_USER=$V
			[[ $V == off ]] && Z_ON=n Z_USER=""
			if [[ $Z_ON == y && -z $GATE ]]; then
				ask_secret Z_PASS "  Password for $V: "
				((!CLI_REF)) || return
				ask_secret Z_PASS2 "  Again: "
			fi
			[[ -z $GATE ]] || Z_PASS=dry Z_PASS2=dry
			;;
		esac
		FORM_ERR=""
		set_check || {
			cli_bad "$FORM_ERR"
			return
		}
	else
		pw_users
		form_new
		form_note "One marked block in ${S_PATH[i]}. Empty or \"no\" everywhere takes it out again."
		form_add Z_HD "security headers" yn "$Z_HD" "nosniff, frames only from the same site, a short referrer"
		((S_SSL[i])) && form_add Z_HS "HSTS" pick "$Z_HS" "browsers use only HTTPS for that long; try 1d first" "off|1d|1y"
		form_add Z_GZ "compression" yn "$Z_GZ" "gzip$( ((NGX_BR)) && printf ' and brotli') for text, scripts, JSON, SVG"
		form_add Z_RT "requests / s" text "$Z_RT" "per address; more get 429. 30/m = per minute; empty = no limit"
		form_add Z_BD "largest upload" text "$Z_BD" "50m, 1g; empty = as now (nginx: 1m)"
		form_add Z_CA "keep files" text "$Z_CA" "30d: browsers keep css, js, pictures, fonts that long, when the site says nothing itself"
		form_add Z_AL "only from" text "$Z_AL" "addresses or ranges, all others get 403; empty = everybody"
		form_add Z_DN "not from" text "$Z_DN" "addresses or ranges that get 403, also when they are in \"only from\"; empty = nobody"
		form_add Z_ON "login" yn "$Z_ON" "a user and a password for the whole site"
		form_add Z_USER "user" text "" "adds it or gives a new password; -name takes it out${V:+. Now: $V}"
		form_add Z_PASS "password" secret "" "only its hash is kept"
		form_add Z_PASS2 "again" secret ""
		form_run Show set_check set_live || {
			Z_PASS="" Z_PASS2=""
			term_close "nothing changed"
			return
		}
	fi
	own_id "$Z_ID" "$i" || { new_id && Z_ID=$MID; }
	if [[ $Z_ON == y && ! $CD =~ ^([A-Za-z]:)?/[A-Za-z0-9._@+/\ -]+$ ]]; then
		cli_done 1
		term_close "not done: the path of $CD cannot stand in a config" "$YE"
		return
	fi
	if [[ $Z_ON == y && -n $Z_USER ]]; then
		bg_dir
		pw_make "$n" || return
	elif [[ $Z_ON == n && -n $k ]] && wf_there "$CD/$k"; then
		PW_OLD=$CD/$k # unless a copy of this site asks for the same users
		for ((V = 0; V < ${#S_SET[@]}; V++)); do [[ $V != "$i" && "${S_SET[V]} " == *" login=$k "* ]] && PW_OLD=""; done
	fi
	bg_dir
	set_lines
	marks_write settings "$i" settings "$n has its settings"
	[[ -z $PW_NEW ]] || rm -f -- "$BG_DIR/pw.new"
	PW_NEW="" PW_OLD=""
}

# --- Maintenance -----------------------------------------------------------------------
M_AL="" M_MIN=60 M_TXT=""
maint_check() { # form check
	addrs_ok "$M_AL" || {
		form_bad M_AL "\"$V\" is not an address or a range (10.0.0.0/8)"
		return 1
	}
	M_AL=$ADS
	[[ $M_MIN =~ ^[1-9][0-9]{0,4}$ ]] || {
		form_bad M_MIN "minutes, a number"
		return 1
	}
	[[ -n $M_TXT && $M_TXT != *[\"\$\\\#\;\{\}\<\>\&[:cntrl:]]* ]] || {
		form_bad M_TXT "a plain sentence, without \" \$ \\ # ; { } < > &"
		return 1
	}
}
maint_lines() { # id -> the two texts in BG_DIR
	local i="    " m="$MK_A maintenance"
	: >"$BG_DIR/m.http"
	ADS=$M_AL
	[[ -z $M_AL ]] || { printf '%s (http)\n' "$m" && geo_lines "toolbox_up_$1" && printf '%s maintenance\n' "$MK_Z"; } >"$BG_DIR/m.http"
	{
		printf '%s%s id=%s allow=%s (M in the nginx tool opens the site again)\n' "$i" "$m" "$1" "${M_AL// /,}"
		printf '%sset $toolbox_closed 1;\n' "$i"
		[[ -z $M_AL ]] || printf '%sif ($toolbox_up_%s) { set $toolbox_closed 0; }\n' "$i" "$1"
		printf '%sif ($uri ~ %s) { set $toolbox_closed 0; }\n%sif ($toolbox_closed) { return 503; }\n' "$i" "$ACME" "$i"
		printf '%serror_page 503 @toolbox_closed;\n%slocation @toolbox_closed {\n' "$i" "$i"
		printf '%s    default_type text/html;\n%s    add_header Retry-After %s always;\n%s    add_header Cache-Control no-store always;\n' "$i" "$i" "$((M_MIN * 60))" "$i"
		printf '%s    return 503 "<!doctype html><html><head><meta charset=utf-8><meta name=viewport content=width=device-width><title>503</title></head><body><p>%s</p></body></html>";\n%s}\n' "$i" "$M_TXT" "$i"
		printf '%s%s maintenance\n' "$i" "$MK_Z"
	} >"$BG_DIR/m.srv"
}
do_maint() { # M [on|off addresses]
	local i n id
	site_marks M maintenance || return
	PW_NEW="" PW_OLD="" NOTES=""
	bg_dir
	if [[ -n ${S_MNT[i]} ]]; then
		[[ ${1:-} != on ]] || {
			cli_same "$n is in maintenance already (off first, to change its addresses)"
			return
		}
		term_open "End of maintenance — $n"
		: >"$BG_DIR/m.http"
		: >"$BG_DIR/m.srv"
		marks_write maintenance "$i" open "$n is open again"
		return
	fi
	[[ ${1:-} != off ]] || {
		cli_same "$n is not in maintenance"
		return
	}
	if [[ ${S_STATE[i]} == disabled ]]; then
		toast "$n is off: nobody gets it" "$YE"
		cli_done 1
		return
	fi
	term_open "Maintenance — $n"
	if ! blocks_find "$i"; then
		cli_done 1
		term_close "not done: $WHY" "$YE"
		return
	fi
	M_AL=${2:-} M_MIN=60 M_TXT="We are working on this site. Please try again later."
	if (($#)); then
		maint_check || {
			cli_bad "$FORM_ERR"
			return
		}
	else
		form_new
		form_note "Visitors get a short page with the code 503 until M opens the site again. Certificate renewal over HTTP goes on."
		form_add M_TXT "text" text "$M_TXT"
		form_add M_MIN "back in (min)" text "$M_MIN" "sent as Retry-After: search engines wait and keep the site"
		form_add M_AL "open for" text "" "addresses or ranges that see the site as usual; empty = nobody"
		form_run Show maint_check || {
			term_close "nothing changed"
			return
		}
	fi
	[[ -z $M_AL ]] || NOTES="  Addresses are those that nginx sees: behind a proxy or a CDN that is the proxy, unless real_ip is set up."$'\n'
	new_id
	maint_lines "$MID"
	marks_write maintenance "$i" close "$n is closed (503)"
}

# --- Upstreams (NGX-5) -------------------------------------------------------------------
tcp_ask() { # address : up | no answer | not asked
	local h p
	case $1 in
	unix:*)
		p=${1#unix:}
		if [[ -S $p ]]; then printf up; elif [[ $p == /* ]] && way_seen "$p"; then printf 'no answer'; else printf 'not asked'; fi
		return
		;;
	esac
	if [[ ! $1 =~ ^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+):([0-9]{1,5})$ ]] || ! declare -F ut_tmo >/dev/null; then
		printf 'not asked'
		return
	fi
	h=${BASH_REMATCH[1]#[} p=${BASH_REMATCH[2]}
	# shellcheck disable=SC2016
	if ut_tmo 2 "$BASH" -c 'exec 3<>"/dev/tcp/$1/$2"' _ "${h%]}" "$p" >/dev/null 2>&1; then printf up; else printf 'no answer'; fi
}
backends() { # TREE -> "U|number|upstream|address|options|file|line|http or stream|marked down|answer", all asked at once
	local a b c d e f g h i n=0 names=" " seen=$'\n' udp=0 fs=$'\034' w
	local -a un=() uc=() r=()
	while IFS=$fs read -r a b c d e f g h; do
		case $a in
		U) un[b]=$c uc[b]=$f names+="$c " ;;
		G) [[ $b == udp ]] && udp=1 ;;
		Q) r+=("${un[b]}|$c|$d|$e|$h|${uc[b]}") ;;
		esac
	done <<<"$TREE"
	while IFS=$fs read -r a b c d e f; do # a target that stands in the site itself
		[[ $a == J && $names != *" $d "* && $seen != *$'\n'"$b $e"$'\n'* ]] || continue
		seen+="$b $e"$'\n'
		r+=("|$e||$b|$c|$f")
	done <<<"$TREE"
	for ((i = 0; i < ${#r[@]}; i++)); do
		IFS='|' read -r a b c d e f <<<"${r[i]}"
		(
			w=$(tcp_ask "$b")
			[[ $w == "no answer" && $f == stream ]] && ((udp)) && w="not asked"
			case " $c " in *" down "*) n=1 ;; esac
			printf 'U|%s|%s|%s|%s\n' "$i" "${r[i]}" "$n" "$w"
		) &
		((i % 16 != 15)) || wait
	done
	wait
}
be_row() { # backend index -> BE_ST BE_C
	case ${B_DOWN[$1]}:${B_ANS[$1]} in
	1:*) BE_ST="down" BE_C=d ;;
	0:up) BE_ST=answers BE_C=g ;;
	0:"no answer") BE_ST="no answer" BE_C=r ;;
	*) BE_ST=${B_ANS[$1]:-?} BE_C=d ;;
	esac
}
be_users() { # upstream -> V, the sites that send to it
	local k w
	V=""
	for ((k = 0; k < ${#S_NAME[@]}; k++)); do
		set -f
		for w in ${S_PROXY[k]}; do
			w=${w#*://}
			[[ ${w%%/*} == "$1" ]] && V+="${V:+, }${S_NAME[k]}" && break
		done
		set +f
	done
}
mark_line() { # file line column-of-";" on(1/0) : the file with "down" put in front of that ";", or taken out
	{ cat -- "$1" && printf x; } | LC_ALL=C awk -v BINMODE=3 -v l="$2" -v c="$3" -v on="$4" '
		function put(s) { if (o) print h; h = s; o = 1 }
		NR == l {
			a = substr($0, 1, c - 1); b = substr($0, c)
			if (substr(b, 1, 1) != ";") bad = 1
			else if (on) a = a " down"
			else if (a ~ /[ \t]down$/) sub(/[ \t]down$/, "", a)
			else if (match(a, /[ \t]down[ \t][^;{]*$/)) a = substr(a, 1, RSTART - 1) substr(a, RSTART + 5)
			else bad = 1
			$0 = a b; done = 1
		}
		{ put($0) }
		END { if (bad || !done) exit 1; printf "%s", substr(h, 1, length(h) - 1) }'
}
do_mark() { # backend index : t on UPSTREAMS
	local i=$1 up=${B_UP[$1]} ad=${B_ADDR[$1]} f=${B_FILE[$1]} on=1 a b c d e g h k live=0 hit="" un="" fs=$'\034' typed="" want tmp=""
	need_bin || return
	if [[ -z $up ]]; then
		toast "$ad stands in the site itself, in no upstream block: switch the site off, or close it with M" "$YE"
		cli_done 1
		return
	fi
	((B_DOWN[i])) && on=0
	tree_site "$f" && f=${S_PATH[TS]}
	may "$f" || return
	if ((on)); then term_open "Take $ad out of $up"; else term_open "Put $ad back into $up"; fi
	conf_tree 1
	while IFS=$fs read -r a b c d e g h k; do
		[[ $a == U && $c == "$up" && $g == "${B_CTX[i]}" ]] && un=$b
		[[ $a == Q && $b == "$un" && $c == "$ad" && $e == "${B_FILE[i]}" && $k == "${B_LINE[i]}" ]] && hit="$g $h"
	done <<<"$TREE"
	scratch "$f" "${f##*/}" || {
		term_close "could not read $f" "$RE"
		return
	}
	sum_of "$f"
	want=$SUM
	if [[ -z $hit ]] || ! mark_line "$tmp" "${hit% *}" "${hit#* }" "$on" >"$tmp.new"; then
		cli_done 1
		term_close "nothing changed: the line of $ad is not as it was read, or it goes over several lines (r reads again, e edits)" "$YE"
		return
	fi
	show_diff "$tmp" "$tmp.new"
	for ((k = 0; k < ${#B_UP[@]}; k++)); do [[ $k != "$i" && ${B_UP[k]} == "$up" && ${B_CTX[k]} == "${B_CTX[i]}" && ${B_DOWN[k]} == 0 && ${B_ANS[k]} == up ]] && live=$((live + 1)); done
	if ((on)) && ((live == 0)); then
		printf '  %sNo other server of %s answers: without %s its visitors get an error (502).%s\n' "$RE" "$up" "$ad" "$R"
		ask_name typed "  Type $up to do it all the same: " "$up"
		[[ $typed == "$up" ]]
	else
		((!on)) || printf '  %s more server(s) of %s answer. Requests that run now are finished.\n' "$live" "$up"
		[[ $on == 1 || ${B_ANS[i]} == up ]] || printf '  %s%s does not answer yet.%s\n' "$YE" "$ad" "$R"
		confirm_yes "  Write this to $f? [y/N] "
	fi || {
		term_close "nothing changed"
		return
	}
	sum_of "$f"
	if [[ $SUM != "$want" ]]; then
		cli_done 1
		term_close "$f changed meanwhile: nothing written" "$YE"
		return
	fi
	printf '\n'
	tx_begin "$( ((on)) && printf down || printf up)" "$f"
	file_off "$f"
	if tx_put "$tmp.new" "$f"; then
		if ((on)); then tx_end "$ad gets no new requests"; else tx_end "$ad is back in $up"; fi
	else tx_fail "$f could not be written"; fi
	rm -f -- "$tmp" "$tmp.new"
}

# --- Requests from the access logs (NGX-7): lib/access.sh reads them ----------------------
US=$'\037'
SCAN_MB=${NGX_SCAN_MB:-20} # read at most the last N MB of a log (its rotated copies included)
[[ $SCAN_MB =~ ^[1-9][0-9]{0,3}$ ]] || SCAN_MB=20
TR_STATE="" # "" not read | done
TR_N=() TR_UN=() TR_BY=() TR_A=() TR_H=() TR_HE=() TR_C=() TR_ROW=() TR_TOP=() TR_SL=()
tr_now() { # -> NOWL (local seconds), TZOFF (minutes)
	local y mo d h mi s z
	read -r y mo d h mi s z <<<"$(date '+%Y %m %d %H %M %S %z')"
	dt_civil "$y" "$mo" "$d"
	NOWL=$((CIV * 86400 + 10#$h * 3600 + 10#$mi * 60 + 10#$s))
	TZOFF=$((10#${z:1:2} * 60 + 10#${z:3:2}))
	[[ $z != -* ]] || TZOFF=-$TZOFF
}
tr_feed() { # file id seconds-back : its lines behind a marker, the newest SCAN_MB of them ; with r_root on an action screen
	local f=$1 left=$((SCAN_MB * 1048576)) s n c
	printf '\001%s\037%s\n' "$AL_NONCE" "$2"
	read -r s _ <<<"$(r_root "$f" wc -c "$f" 2>/dev/null)"
	if ((${s:-0} > left)); then r_root "$f" tail -c "$left" "$f" | sed 1d; else r_root "$f" cat -- "$f"; fi 2>/dev/null
	left=$((left - ${s:-0}))
	# The rotated copies that were written to since then, newest first.
	while IFS= read -r n; do
		((left > 0)) || break
		[[ $n =~ [.-][0-9]+(\.(gz|bz2|xz|zst))?$ ]] || continue
		c=cat
		case $n in *.gz) c="gzip -dc" ;; *.bz2) c="bzip2 -dc" ;; *.xz) c="xz -dc" ;; *.zst) c="zstd -dcq" ;; esac
		read -r s _ <<<"$(r_root "$n" wc -c "$n" 2>/dev/null)"
		[[ $c == cat ]] || s=$((${s:-0} * 10))
		r_root "$n" cat -- "$n" 2>/dev/null | $c 2>/dev/null | tail -c "$left"
		printf '\n'
		left=$((left - ${s:-0}))
	done < <(r_root "${f%/*}/." find "$f"[.-]* -prune -type f -mtime "-$(($3 / 86400 + 2))" -exec ls -1t {} + 2>/dev/null)
}
traffic_job() { # the last 24 hours of every access log that can be read
	local i
	tr_now
	export AL_NONCE="$RANDOM$RANDOM$RANDOM"
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		[[ ${G_KIND[i]} == access && -s ${G_PATH[i]} && -r ${G_PATH[i]} ]] && tr_feed "${G_PATH[i]}" "$i" 86400
	done | al_scan "$NOWL" "$TZOFF" $((NOWL - 86400)) "$NOWL" 6
}
traffic_apply() { # stdin: the records of lib/access.sh -> TR_*, by log index
	local t i a b c d e f got=0 c1 c2 c3 c4 c5
	TR_N=() TR_UN=() TR_BY=() TR_A=() TR_H=() TR_HE=() TR_C=() TR_ROW=() TR_TOP=() TR_SL=()
	while IFS=$US read -r t i a b c d e f; do
		[[ $i =~ ^[0-9]{1,6}$ ]] || continue
		case $t in
		A) got=1 TR_N[i]=$a TR_UN[i]=$b TR_BY[i]=$c TR_A[i]=$d TR_SL[i]=$f TR_C[i]="0 0 0 0 0" ;;
		H)
			TR_H[i]+="${TR_H[i]:+ }$((b + c + d + e + f))"
			TR_HE[i]+="${TR_HE[i]:+ }$((e + f))"
			TR_ROW[i]+="$a $b $c $d $e $f"$'\n'
			read -r c1 c2 c3 c4 c5 <<<"${TR_C[i]:-0 0 0 0 0}"
			TR_C[i]="$((c1 + b)) $((c2 + c)) $((c3 + d)) $((c4 + e)) $((c5 + f))"
			;;
		*) TR_TOP[i]+="$t$US$a$US$b$US$c$US$d"$'\n' ;;
		esac
	done
	((got))
}
traffic_late() { # log index since : 0 = the log begins later than that, or only its end was read ; V = from when
	local s=${TR_A[$1]:-0}
	((s > $2 + 3600)) || return 1
	dt_to_iso $((s / 86400))
	printf -v V '%s %02d:%02d' "$DT" $((s % 86400 / 3600)) $((s % 3600 / 60))
}
traffic_print() { # log index since until : the report
	local i=$1 since=$2 st=$((($3 - $2) / 24)) c1 c2 c3 c4 c5 k t a b c d list q mx=1 bar
	read -r c1 c2 c3 c4 c5 <<<"${TR_C[i]:-0 0 0 0 0}"
	kb_human $((${TR_BY[i]:-0} / 1024))
	printf '  %s requests · %s sent · 2xx %s · 3xx %s · 4xx %s · 5xx %s\n' "${TR_N[i]:-0}" "$KBH" "$c2" "$c3" "$c4" "$c5"
	((${TR_UN[i]:-0} == 0)) || printf '  %s%s lines are in a format this tool does not read%s\n' "$YE" "${TR_UN[i]}" "$R"
	((${TR_N[i]:-0})) || return 0
	traffic_late "$i" "$since" && printf '  %sThe first request in it is of %s (at most %s MB are read, NGX_SCAN_MB).%s\n' "$DI" "$V" "$SCAN_MB" "$R"
	for a in ${TR_H[i]}; do ((a <= mx)) || mx=$a; done
	printf '\n  %s%-16s %8s %8s %8s %8s%s\n' "$A" FROM 2XX 3XX 4XX 5XX "$R"
	while read -r k c1 c2 c3 c4 c5; do
		[[ -n $k ]] || continue
		q=$((since + k * st))
		dt_to_iso $((q / 86400))
		a=$((c1 + c2 + c3 + c4 + c5))
		b=$((a * 24 / mx))
		((a > 0 && b == 0)) && b=1
		printf -v bar '%*s' "$b" ""
		printf '  %s %02d:%02d %8s %8s %8s %8s  %s%s%s\n' "$DT" $((q % 86400 / 3600)) $((q % 3600 / 60)) "$c2" "$c3" "$c4" "$c5" "$DI" "${bar// /#}" "$R"
	done <<<"${TR_ROW[i]}"
	for k in "E:     4XX     5XX          ADDRESSES WITH ERRORS" "F:   COUNT  STATUS          FAILED PATHS" "S: SLOW MS  AVG MS   COUNT  SLOWEST PATHS" \
		"P:REQUESTS     4XX     5XX  PATHS" "I:REQUESTS  FAILED          ADDRESSES" "G:REQUESTS                  PROGRAMS"; do
		list=${TR_TOP[i]:-}
		[[ $'\n'$list == *$'\n'"${k%%:*}$US"* ]] || continue
		printf '\n  %s%s%s\n' "$A" "${k#*:}" "$R"
		while [[ -n $list ]]; do
			IFS=$US read -r t a b c d <<<"${list%%$'\n'*}"
			list=${list#*$'\n'}
			[[ $t == "${k%%:*}" ]] || continue
			case $t in
			P | S) printf '  %8s %7s %7s  %s\n' "$a" "$b" "$c" "$d" ;;
			G) printf '  %8s %7s %7s  %s\n' "$a" "" "" "$b" ;;
			*) printf '  %8s %7s %7s  %s\n' "$a" "$b" "" "$c" ;;
			esac
		done
	done
	((${TR_SL[i]:-0})) || printf '\n  %sNo times in this log: with $request_time at the end of its log_format the slowest paths show too.%s\n' "$DI" "$R"
}
win_secs() { # "30m" "24h" "7d" -> WS, seconds ; 1 = none
	[[ $1 =~ ^([1-9][0-9]{0,3})([mhdw])$ ]] || return 1
	case ${BASH_REMATCH[2]} in m) WS=60 ;; h) WS=3600 ;; d) WS=86400 ;; *) WS=604800 ;; esac
	WS=$((WS * BASH_REMATCH[1]))
	((WS >= 1440))
}
traffic_check() { win_secs "$tw" || { form_bad tw "a time like 1h, 24h or 7d (24m at least)" && return 1; }; }
log_of() { # site index -> LI, the log index of its access log (without its own: the main one) ; 1 = none
	local k
	log_path "${S_ALOG[$1]}"
	[[ -n $LP || -n ${S_ALOG[$1]} ]] || LP=$MAINLOG
	for ((k = 0; k < ${#G_PATH[@]}; k++)); do [[ -n $LP && ${G_PATH[k]} == "$LP" ]] && LI=$k && return 0; done
	return 1
}
do_traffic() { # V [log index, window]
	local i=${1:-} tw=${2:-24h} f
	need_ngx || return
	action_busy && return
	if [[ -z $i ]]; then
		sel_gi || return
		case $SHEET in
		0) log_of "$GI" && i=$LI || {
			toast "${S_NAME[$GI]} has no access log that is a file" "$YE"
			return
		} ;;
		2) i=$GI ;;
		*)
			not_here V "the requests are read on sites and logs"
			return
			;;
		esac
	fi
	f=${G_PATH[i]}
	if [[ ${G_KIND[i]} != access || ! -e $f ]]; then
		toast "${f##*/} is no access log with requests in it" "$YE"
		cli_done 1
		return
	fi
	term_open "Requests — ${f##*/}"
	if [[ -z ${2:-} ]]; then
		form_new
		form_add tw "the last" text 24h "1h, 24h, 7d; rotated copies are read too"
		form_run Show traffic_check || {
			term_close
			return
		}
	elif ! win_secs "$tw"; then
		cli_bad "\"$tw\" is not a time like 1h, 24h or 7d"
		return
	fi
	[[ -r $f ]] || as_root true
	tr_now
	export AL_NONCE="$RANDOM$RANDOM$RANDOM"
	bg_dir
	traffic_apply < <(tr_feed "$f" "$i" "$WS" | al_scan "$NOWL" "$TZOFF" $((NOWL - WS)) "$NOWL" 20)
	TR_STATE="" # the sheet shows 24 hours: read again there
	printf '  %s, the last %s\n' "$f" "$tw"
	page traffic_print "$i" $((NOWL - WS)) "$NOWL"
	TR_N=()
	cli_done 0
	term_close
}

# --- stub_status (NGX-6) ------------------------------------------------------------------
stat_find() { # TREE -> "Y|url|name", the first status page that can be asked from here
	local a b c d e g s="" l="" p="" m="" n="" fs=$'\034' o
	while IFS=$fs read -r a b c d; do [[ $a == Y && $c != *'~'* && $d != *[!A-Za-z0-9._/-]* ]] && s=$b p=$d && break; done <<<"$TREE"
	[[ -n $s ]] || return 0
	while IFS=$fs read -r a b c d e g; do
		[[ $a == V && $b == "$s" ]] && n=${e%% *}
		[[ $a == N && $b == "$s" && $c == *:[0-9]* && $c != */udp && -z $l ]] || continue
		o=${c%:*} m=$d
		case $o in "*") o=127.0.0.1 ;; "[::]") o="[::1]" ;; esac
		a=${o#[}
		host_has "${a%]}" && l=$o:${c##*:}
	done <<<"$TREE"
	[[ -n $l ]] || return 0
	o=http
	case " $m " in *" ssl "*) o=https ;; esac
	[[ $n =~ ^[a-z0-9.-]+$ ]] || n=localhost
	printf 'Y|%s://%s%s|%s\n' "$o" "$l" "$p" "$n"
}
stat_job() { # one look at the page : "time-in-ms code" and its text
	local t=${EPOCHREALTIME:-} o
	t=${t//[!0-9]/}
	if [[ -n $t ]]; then t=${t:0:${#t}-3}; else t=$(date +%s)000; fi
	# -k: its own machine, and nothing secret is sent
	o=$(curl -q -sS -k --noproxy '*' -m 3 -H "Host: $Y_HOST" -w '\n%{http_code}' --url "$Y_URL" 2>&1)
	printf '%s %s\n%s\n' "$t" "${o##*$'\n'}" "${o%$'\n'*}"
}
stat_apply() { # stdin: stat_job -> Y_* numbers ; 1 = Y_ERR
	local t c l a b q d
	Y_ERR=""
	read -r t c
	while IFS= read -r l; do
		l=${l%$'\r'}
		if [[ $l =~ ^Active\ connections:\ ([0-9]+) ]]; then
			Y_ACT=${BASH_REMATCH[1]}
		elif [[ $l =~ ^\ *([0-9]+)\ ([0-9]+)\ ([0-9]+) ]]; then
			a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} q=${BASH_REMATCH[3]}
		elif [[ $l =~ Reading:\ ([0-9]+)\ Writing:\ ([0-9]+)\ Waiting:\ ([0-9]+) ]]; then
			Y_RD=${BASH_REMATCH[1]} Y_WR=${BASH_REMATCH[2]} Y_WA=${BASH_REMATCH[3]}
		fi
	done
	if [[ -z ${q:-} ]]; then
		Y_ERR="the page does not answer"
		[[ $c =~ ^[1-5][0-9][0-9]$ ]] && Y_ERR="the page answers $c: was nginx reloaded since it was added?"
		Y_T=0
		return 1
	fi
	Y_LOST=$((a - b))
	# This tool's own question and its connection are not counted.
	((${Y_ACT:-0} > 0 && ${Y_WR:-0} > 0)) && Y_ACT=$((Y_ACT - 1)) Y_WR=$((Y_WR - 1))
	if ((Y_T > 0 && t > Y_T && q > Y_REQ)); then
		d=$(((q - Y_REQ - 1) * 10000 / (t - Y_T)))
		Y_RATE="$((d / 10)).$((d % 10))"
		Y_H+="${Y_H:+ }$((d / 10))"
		Y_HC+="${Y_HC:+ }$Y_ACT"
		while [[ $Y_H == *" "* ]] && ((${#Y_H} > 400)); do Y_H=${Y_H#* } Y_HC=${Y_HC#* }; done
	fi
	Y_T=$t Y_REQ=$q
}
stat_reset() { Y_T=0 Y_REQ=0 Y_RATE="" Y_H="" Y_HC="" Y_ACT="" Y_RD="" Y_WR="" Y_WA="" Y_LOST=0 Y_ERR="" Y_AT=-9; }
stat_reset
cli_status() { # the numbers, twice within a second
	if [[ -z $Y_URL ]]; then
		cli_bad "nginx has no status page (stub_status) that can be asked from here: status-page adds one"
		return
	fi
	stat_apply < <(stat_job) && sleep 1 && stat_apply < <(stat_job)
	if [[ -n $Y_ERR ]]; then
		printf '  %s: %s\n' "$Y_URL" "$Y_ERR"
		cli_done 1
		return
	fi
	printf '  connections  %s (reading %s, writing %s, waiting %s)\n  requests     %s/s, %s since the start\n  dropped      %s connections\n' "$Y_ACT" "$Y_RD" "$Y_WR" "$Y_WA" "${Y_RATE:-0.0}" "$Y_REQ" "$Y_LOST"
	cli_done 0
}
do_stat_add() { # Enter on its row when there is none : a page for this machine only
	local p k l="" f tmp link=""
	need_bin || return
	action_busy && return
	if ((!NGX_STUB)); then
		toast "this nginx is built without stub_status: it has no such page" "$YE"
		cli_done 1
		return
	fi
	f="$SITE_DIR/toolbox-status"
	[[ $LAYOUT == sites-available ]] && link="$CD/sites-enabled/toolbox-status" || f+=.conf
	if [[ -z $SITE_DIR ]]; then
		toast "no sites folder to put it in — edit ${CONF##*/}" "$YE"
		cli_done 1
		return
	elif [[ -e $f || -e $f.disabled ]]; then
		toast "${f##*/} is there already, but nginx does not show its page: is it switched off?" "$YE"
		cli_done 1
		return
	fi
	may "$f" || return
	term_open "A status page for this machine"
	for ((k = 0; k < ${#S_LISTEN[@]}; k++)); do l+=" ${S_LISTEN[k]}"; done
	for ((p = 18080; p < 18100; p++)); do [[ "$l " != *" $p "* && $(tcp_ask "127.0.0.1:$p") != up ]] && break; done
	nver_min 1 7 5 && k="stub_status" || k="stub_status on"
	bg_dir || return
	tmp=$BG_DIR/status
	printf '# toolbox: the numbers of nginx, for this machine only\nserver {\n    listen 127.0.0.1:%s;\n    server_name localhost;\n    access_log off;\n\n    location = /nginx_status {\n        %s;\n        allow 127.0.0.1;\n        deny all;\n    }\n    location / {\n        return 404;\n    }\n}\n' "$p" "$k" >"$tmp"
	sed 's/^/    /' "$tmp"
	printf '\n'
	if ! confirm_yes "  Write $f? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	tx_begin new "$f"
	if tx_put "$tmp" "$f" && { [[ -z $link ]] || tx_link "$f" "$link"; }; then tx_end "the status page is there"; else tx_fail "$f could not be written"; fi
	rm -f -- "$tmp"
}

# --- Cache (NGX-10) -----------------------------------------------------------------------
# sh, as root when needed: look|purge FOLDER CONFIG-FOLDER. It works from inside the folder,
# follows no link, and touches only files named like nginx names them (32 hex digits).
# Anything else in there means that the folder is no cache: refused.
# shellcheck disable=SC2016
CACHE_SH='
set -f
LC_ALL=C; export LC_ALL
d=${2%/}
refused() { echo "E $1"; exit 3; }
[ ! -L "$d" ] || refused "$d is a link"
[ -d "$d" ] || refused "$d is not there (nginx makes it at its start)"
cd -P "$d/" 2>/dev/null || refused "$d cannot be entered"
p=$(env pwd -P)
case $p in /*/*) ;; *) refused "$p is too near to the root to be a cache" ;; esac
case $3/ in "$p"/*) refused "the config of nginx is in $p" ;; esac
h="[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]"; h=$h$h$h$h
x=$(find . ! -type d ! -type f | head -n 1)
[ -z "$x" ] || refused "$p holds something that is no file: $x"
x=$(find . | grep -vE "^\.$|^\./(client|proxy|fastcgi|uwsgi|scgi)_temp(/[0-9]+)*$|^\./([0-9a-f]{1,2}/){0,2}[0-9a-f]{1,2}$|^\./([0-9a-f]{1,2}/){0,3}[0-9a-f]{32}(\.[0-9]+)?$" | head -n 1)
[ -z "$x" ] || refused "$p is no cache folder: it holds $x"
if [ "$1" = purge ]; then find . -xdev -type f -name "$h" -delete; exit; fi
find . -xdev -type f -name "$h" -exec ls -ln {} + | awk -v p="$p" "{ n++; s += \$5 } END { printf \"%d %.0f %s\n\", n, s / 1024, p }"
'
cache_sh() { # look|purge folder
	[[ $1 == look || -z $GATE ]] || return 1
	if [[ -n $SUDO && ! ( -r $2 && -w $2 && -x $2 ) ]]; then as_root sh -c "$CACHE_SH" sh "$1" "$2" "$CD"; else sh -c "$CACHE_SH" sh "$1" "$2" "$CD"; fi
}
do_purge() { # cache index : c, Enter on its row
	local i=$1 o n kb p z=${O_ZONE[$1]} f=${O_PATH[$1]}
	need_bin || return
	action_busy && return
	term_open "Empty the cache $z"
	# The folder must be one that nginx itself names now, not one from an old scan.
	conf_tree 1
	cache_dirs | grep -Fxq -- "$z|$f" && [[ $SEEN == nginx ]] || {
		cli_done 1
		term_close "not done: nginx -T does not name $f as a cache (any more)" "$YE"
		return
	}
	printf '  %scounting…%s\n' "$DI" "$R"
	o=$(cache_sh look "$f" 2>&1)
	if [[ ! $o =~ ^([0-9]+)\ ([0-9]+)\ (/.*)$ ]]; then
		ctl_clean o "${o#E }"
		cli_done 1
		term_close "not done: ${o:-the folder could not be read}" "$YE"
		return
	fi
	n=${BASH_REMATCH[1]} kb=${BASH_REMATCH[2]} p=${BASH_REMATCH[3]}
	kb_human "$kb"
	printf '  folder : %s\n  holds  : %s answers, %s\n\n' "$p" "$n" "$KBH"
	if ((n == 0)); then
		cli_same "the cache $z is empty"
		term_close "the cache $z is empty"
		return
	fi
	printf '  nginx asks the server behind it again for each of them. Nothing else changes.\n\n'
	if ! confirm_yes "  Delete these $n files ($KBH)? [y/N] "; then
		term_close "nothing deleted"
		return
	fi
	SHOWN_AS="empty $p ($n files)"
	if run_shown cache_sh purge "$f"; then
		term_close "the cache $z is empty: $KBH freed" "$GR"
	else term_close "not everything could be deleted" "$RE"; fi
}
cache_dirs() { # TREE -> "zone|folder"
	local a b c fs=$'\034'
	while IFS=$fs read -r a b c _; do
		[[ $a == O && $b != *'$'* ]] || continue
		[[ $b == /* || $b == [A-Za-z]:* ]] || b=${PREFIX%/}/$b
		printf '%s|%s\n' "${c:-?}" "$b"
	done <<<"$TREE"
}

# --- NGX-11: what nginx -t does not say -----------------------------------------------
lint_lines() { # TREE -> "code|file|line|text" ; "X|file" = not readable
	local a b c d e fs=$'\034'
	while IFS=$fs read -r a b c d e; do
		case $a in
		W) printf '%s|%s|%s|%s\n' "$b" "$c" "$d" "$e" ;;
		X) printf 'X|%s\n' "$b" ;;
		R) # /static/ with "root …/static": only when that folder is really not there
			[[ -x $e ]] && [[ ! -e $e$d ]] && printf 'alias|%s|%s|%s\n' "$b" "$c" "location $d looks for its files in $e$d, which is not there: root takes the whole address. alias, or a shorter root, is meant"
			;;
		esac
	done <<<"$TREE"
}
do_lint() { # Enter on its row
	need_ngx || return
	action_busy && return
	local a b c d n=0 lost="" list
	term_open "Lint — what nginx -t does not say"
	conf_tree 1
	list=$(lint_lines)
	while IFS='|' read -r a b c d; do
		[[ -n $a ]] || continue
		if [[ $a == X ]]; then
			lost+="  $b"$'\n'
			continue
		fi
		n=$((n + 1))
		printf '  %s%s:%s%s  (%s)\n' "$B" "${b#"$CD"/}" "$c" "$R" "$a"
		printf '%s\n' "$d" | fold -s -w $((COLS > 24 ? COLS - 8 : 72)) | sed 's/^/      /'
		printf '\n'
	done <<<"$list"
	if [[ $SEEN == nginx ]]; then
		printf '  %sRead: the whole config, as nginx -T prints it.%s\n' "$DI" "$R"
	else printf '  %sRead: the files, by their includes (nginx -T gave nothing here).%s\n' "$DI" "$R"; fi
	if [[ -n $lost ]]; then
		printf '\n  %sOnly a part of the config could be read, so nothing is said about it. Missing:%s\n%s' "$YE" "$R" "$lost"
		cli_done 3
		term_close "not checked: a part of the config cannot be read" "$YE"
	elif ((n)); then
		cli_done 1
		term_close "$n finding(s)" "$YE"
	else
		cli_done 0
		term_close "nothing found" "$GR"
	fi
}

activate() { # Enter / o / second click
	if [[ $NGX != ok ]]; then
		start_scan
		return
	fi
	if ! sel_gi; then
		if ((SHEET == 0)) && [[ -n $SITE_DIR ]]; then do_new; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0) if [[ ${S_STATE[$GI]} == broken ]]; then do_remove; else do_edit; fi ;;
	1) do_edit ;;
	2) do_follow ;;
	3)
		case $GI in
		0) do_toggle ;;
		1) do_reload ;;
		2) do_test ;;
		3) do_dump ;;
		4) do_version ;;
		5) do_lint ;;
		6) if [[ -n $Y_URL ]]; then Y_AT=-9; else do_stat_add; fi ;;
		*) do_purge $((GI - ${#V_BASE[@]})) ;;
		esac
		;;
	4) do_edit ;;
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
	KEY:t) do_toggle ;;
	KEY:e) do_edit ;;
	KEY:v) do_view ;;
	KEY:L) do_follow ;;
	KEY:x) do_clear_log ;;
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
	KEY:I) do_import ;;
	KEY:C) do_copy ;;
	KEY:n) do_rename ;;
	KEY:R) do_reload ;;
	KEY:T) do_test ;;
	KEY:A) do_attach ;;
	KEY:P) do_probe ;;
	KEY:D) do_diff ;;
	KEY:U) do_restore ;;
	KEY:S) do_settings ;;
	KEY:M) do_maint ;;
	KEY:V) do_traffic ;;
	KEY:c)
		if ((SHEET == 3)) && sel_gi && ((GI >= ${#V_BASE[@]})); then
			do_purge $((GI - ${#V_BASE[@]}))
		elif ((${#O_ZONE[@]} == 1)); then
			do_purge 0
		else not_here c "it empties a cache: select one on the SERVER sheet"; fi
		;;
	KEY:O) sheet_jump "opens ssl for a site with a certificate" ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
cli_verb() { # verb [site] [what] : (act_cli, lib/tui.sh)
	local v=$1 n=${2:-} i gi=-1 hits=0 f
	if [[ -z ${_FILES_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		cli_bad "needs the toolbox root (lib/ two levels up)"
		return
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	SHEET=3
	case $v in
	test)
		need_bin || return
		do_test
		cli_done "$RC"
		return
		;;
	reload) do_reload ;;
	lint) do_lint ;;
	status)
		need_bin || return
		cli_status
		;;
	status-page)
		if [[ -n $Y_URL ]]; then cli_same "there is a status page: $Y_URL"; else do_stat_add; fi
		;;
	mark)
		case $4 in up | down) ;; *)
			cli_bad "\"$4\": up or down"
			return
			;;
		esac
		for ((i = 0; i < ${#B_ADDR[@]}; i++)); do [[ ${B_UP[i]} == "$n" && ${B_ADDR[i]} == "$3" ]] && gi=$i hits=$((hits + 1)); done
		if ((hits != 1)); then
			cli_bad "$hits servers \"$3\" in an upstream \"$n\" (see --list)"
		elif [[ ${B_DOWN[gi]} == $([[ $4 == down ]] && printf 1 || printf 0) ]]; then
			cli_same "$3 is $4 in $n already"
		else do_mark "$gi"; fi
		return
		;;
	purge)
		for ((i = 0; i < ${#O_ZONE[@]}; i++)); do [[ ${O_ZONE[i]} == "$n" ]] && gi=$i; done
		if ((gi < 0)); then cli_bad "nginx has no cache \"$n\" (see --list)"; else do_purge "$gi"; fi
		return
		;;
	traffic)
		for ((i = 0; i < ${#G_PATH[@]}; i++)); do [[ $n == "${G_PATH[i]}" || $n == "${G_PATH[i]##*/}" ]] && gi=$i; done
		for ((i = 0; gi < 0 && i < ${#S_NAME[@]}; i++)); do [[ $n == "${S_NAME[i]}" ]] && log_of "$i" && gi=$LI; done
		if ((gi < 0)); then cli_bad "no site or access log \"$n\" (see --list)"; else do_traffic "$gi" "${3:-24h}"; fi
		return
		;;
	start | stop)
		case $v:$RUNNING in
		start:running) cli_same "nginx is already running" ;;
		stop:stopped) cli_same "nginx is not running" ;;
		start:stopped | stop:running) service_toggle ;;
		*) cli_bad "cannot tell whether nginx runs" ;;
		esac
		;;
	esac
	[[ -n $n ]] || return 0
	need_ngx || return
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do [[ $n == "${S_NAME[$i]}" ]] && gi=$i hits=$((hits + 1)); done
	if ((hits > 1)); then
		cli_bad "$hits site files are named $n: use the tool"
	elif ((gi < 0)) && [[ $v == restore || $v == diff ]] && f=$(cli_file "$n") && [[ -n $f ]]; then
		if [[ $v == restore ]]; then
			cli_restore "$f" "${3:-}"
		elif ! wf_there "$f"; then
			cli_bad "$f is gone (restore brings it back)"
		else
			SHEET=1
			printf '\n'
			bg_dir
			diff_text "$f"
			cli_done 0
		fi
	elif ((gi < 0)); then
		cli_bad "no site named \"$n\" (see --list)"
	elif [[ $v == maintenance && $3 != on && $3 != off ]]; then
		cli_bad "\"$3\": on or off"
	elif [[ $v != *able ]]; then
		SHEET=0
		build_list
		cli_sel "$gi" || return
		case $v in
		ask) do_probe ;;
		diff) do_diff ;;
		https) do_attach "$3" ;;
		set) do_settings "$3" "$4" ;;
		maintenance) do_maint "$3" "${4:-}" ;;
		restore) cli_restore "${S_PATH[$gi]}" "${3:-}" ;;
		esac
	elif [[ ${S_STATE[$gi]} == "${v}d" ]]; then
		cli_same "$n is already ${v}d"
	else
		cli_ok "$v $n, and reload nginx when its config test passes?" && site_toggle "$gi"
	fi
}

cli_file() { # name : a config file of the CONFIG sheet, or a removed one that has copies
	local i d
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do [[ $1 == "${C_NAME[i]}" || $1 == "${C_PATH[i]}" ]] && printf '%s' "${C_PATH[i]}" && return; done
	for d in "$BACKUPS"/*; do
		[[ -d $d ]] || continue
		back_path "${d##*/}"
		[[ $V == "$1" || ${V##*/} == "$1" ]] && printf '%s' "$V" && return
	done
}
cli_restore() { # file [time of the copy] : without it the newest that differs from the file
	local n key
	site_key "$1"
	key=$KEY
	copies_of "$key" || {
		cli_bad "no backup of $key"
		return
	}
	for n in "${CP[@]}"; do
		stamp_of "$n"
		if [[ -n $2 ]]; then
			[[ $STAMP == "$2" || ${STAMP%-*} == "$2" ]] || continue
		else
			now_file "$key" "$n"
			((NEWF)) || ! same_file "$NF" "$n" || continue
		fi
		do_restore "$key" "$n"
		return
	done
	if [[ -z $2 ]]; then
		cli_same "every copy of $key is the same as the file"
		return
	fi
	printf 'Copies of %s:\n' "$key"
	for n in "${CP[@]}"; do stamp_of "$n" && printf '  %s\n' "$STAMP"; done
	cli_bad "no copy of that time"
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i k l n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'nginx: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin nginx "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $NGX != ok ]]; then
		ck_add unknown - "$NGX_ERR"
		ck_end
		return
	fi
	case $RUNNING in
	running) ck_add ok service "running" ;;
	stopped) ck_add crit service "nginx is not running" ;;
	*) ck_add unknown service "cannot tell whether nginx runs" ;;
	esac
	case $TEST in
	ok) ck_add ok config "nginx -t passes" ;;
	failed) ck_add crit config "nginx -t fails: $TEST_MSG" ;;
	*) ck_add unknown config "nginx -t could not run${TEST_MSG:+: $TEST_MSG}" ;;
	esac
	# Per site: its certificates, and names or blocks that get no request. What could only be
	# better (server_tokens, old TLS, default_server, root) is for the lint, not for an alarm.
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do
		[[ ${S_STATE[i]} == enabled ]] || continue
		n=0
		for ((k = 0; k < ${#T_SITE[@]}; k++)); do
			[[ ${T_SITE[k]} == "$i" ]] || continue
			cert_word "${T_ST[k]}" "${T_DAYS[k]}"
			case ${T_ST[k]} in
			soon) l=warn ;;
			late | expired | future | missing | "not readable") l=crit ;;
			"no access" | "") l=na ;;
			*) continue ;;
			esac
			n=1
			ck_add $l "${S_NAME[i]}" "certificate ${T_PATH[k]}: $CW"
		done
		for ((k = 0; k < ${#W_SITE[@]}; k++)); do
			[[ ${W_SITE[k]} == "$i" && (${W_CODE[k]} == duplicate || ${W_CODE[k]} == unused) ]] || continue
			n=1
			ck_add warn "${S_NAME[i]}" "line ${W_AT[k]##*:}: ${W_TEXT[k]}"
		done
		[[ -z ${S_MNT[i]} ]] || { n=1 && ck_add warn "${S_NAME[i]}" "in maintenance: visitors get 503"; }
		((n)) || ck_add ok "${S_NAME[i]}" "nothing found"
	done
	# Who answers behind nginx. An upstream is down when none of its servers does.
	local u seen=" "
	for ((i = 0; i < ${#B_ADDR[@]}; i++)); do
		u=${B_UP[i]}
		if [[ -z $u ]]; then
			case ${B_ANS[i]} in
			up) ck_add ok "${B_ADDR[i]}" "answers" ;;
			"no answer") ck_add warn "${B_ADDR[i]}" "no answer (${B_FILE[i]#"$CD"/}:${B_LINE[i]})" ;;
			esac
			continue
		fi
		[[ $seen != *" ${B_CTX[i]}/$u "* ]] || continue
		seen+="${B_CTX[i]}/$u "
		l="" n=0
		for ((k = i; k < ${#B_ADDR[@]}; k++)); do
			[[ ${B_UP[k]} == "$u" && ${B_CTX[k]} == "${B_CTX[i]}" && ${B_DOWN[k]} == 0 ]] || continue
			if [[ ${B_ANS[k]} == "no answer" ]]; then l+="${l:+, }${B_ADDR[k]}"; else n=$((n + 1)); fi
		done
		if ((n == 0)); then
			ck_add crit "upstream $u" "no server of it answers${l:+: $l}"
		elif [[ -n $l ]]; then
			ck_add warn "upstream $u" "no answer: $l"
		else ck_add ok "upstream $u" "its servers answer"; fi
	done
	ck_end
}

# Every server block and upstream of the files on stdin ("state<TAB>path", the
# main file first), for print_json: the sheets show files, but one file can hold
# several servers. Fields are split by \034, since a name may hold a "|":
#   V state file names listen tls targets roots certificates redirect addresses
#   U state name servers      X path = could not be read
BLOCKS_AWK='
function word(s) { sub(/^[ \t]+/, "", s); sub(/[ \t].*/, "", s); return s }
function rest(s) { sub(/^[ \t]*[^ \t]+[ \t]*/, "", s); gsub(/[ \t]+/, " ", s); sub(/ $/, "", s); return s }
function add(list, w) { return index(" " list " ", " " w " ") ? list : list (list == "" ? "" : " ") w }
function stmt(s,   w, v, f, n, a, i) {
	sub(/^[ \t]+/, "", s)
	w = word(s); v = rest(s)
	if (w == "include") { include(word(v)); return }
	# A server marked "down" gets no requests: nobody has to listen there.
	if (upstream != "" && st[d] == "upstream") { if (w == "server" && (" " v " ") !~ / down /) ups[on, upstream] = add(ups[on, upstream], word(v)); return }
	if (!srv) return
	if (w == "server_name") { n = split(v, a, " "); for (i = 1; i <= n; i++) names = add(names, a[i]) }
	else if (w == "listen") {
		f = word(v)
		if (f !~ /^unix:/) {
			if (f ~ /^[0-9]+(-[0-9]+)?$/) f = "*:" f
			else if (f !~ /:[0-9]+(-[0-9]+)?$/) f = f ":80"
			addrs = add(addrs, f)
			sub(/^.*:/, "", f)
		}
		ports = add(ports, f)
		if ((" " v " ") ~ / (ssl|quic) / || f == 443) tls = 1
	} else if (w ~ /^(proxy|fastcgi|grpc|uwsgi|scgi)_pass$/) targets = add(targets, word(v))
	else if (w == "root") roots = add(roots, word(v))
	else if (w == "ssl_certificate") { cert = add(cert, word(v)); tls = 1 }
	else if (w == "return" && ret == "" && v ~ /^30[12378] /) ret = rest(v)
}
function lost(f) { if (on && !(f in gone)) { gone[f] = 1; print "X" S f } }
function include(f,   cmd, l, all, n, a, i, keep, g) { # a path or a pattern
	if (f !~ /^(\/|[A-Za-z]:)/) f = dir "/" f
	gsub(/\/\/+/, "/", f)
	all = f
	if (f ~ /[*?[]/) {
		if (f !~ /^[]A-Za-z0-9_.:\/*?[+-]+$/) { lost(f); return } # it goes to a shell
		g = f; sub(/\/[^\/]*$/, "", g)
		cmd = "for f in " f "; do [ ! -f \"$f\" ] || echo \"$f\"; done; d=" g "; [ ! -d \"$d\" ] || { [ -r \"$d\" ] && [ -x \"$d\" ]; } || echo \"!\""
		all = ""
		while ((cmd | getline l) > 0) { if (l == "!") lost(g); else all = all (all == "" ? "" : "\n") l }
		close(cmd)
	}
	n = split(all, a, "\n")
	for (i = 1; i <= n; i++) {
		if (srv || upstream != "") { parse(a[i]); continue }
		# Outside a server: the sites come on stdin, under sites-available.
		g = a[i]; sub(/\/sites-enabled\//, "/sites-available/", g)
		if ((a[i] in seen) || (g in seen)) continue
		seen[a[i]] = 1
		keep = file; file = a[i]; parse(file); file = keep
	}
}
function open_block(s) {
	st[++d] = word(s)
	if (st[d] == "server" && !srv) { srv = d; names = ports = addrs = targets = roots = cert = ret = ""; tls = 0 }
	else if (st[d] == "upstream") { upstream = rest(s); if (!((on, upstream) in ups)) { ups[on, upstream] = ""; uo[++un] = upstream; us[un] = on } }
}
function shut() {
	if (srv && d == srv) {
		print "V" S state S file S names S (ports == "" ? 80 : ports) S tls S targets S roots S cert S ret S (addrs ports == "" ? "*:80" : addrs)
		srv = 0
	}
	if (d > 0 && st[d] == "upstream") upstream = ""
	if (d > 0) d--
}
function parse(path,   line, c, k, q, buf, p, r) { # the characters that end a statement, outside quotes
	if (deep >= 5) return
	deep++
	while ((r = (getline line < path)) > 0) {
		sub(/\r$/, "", line); gsub(/\034/, " ", line)
		k = length(line); p = " "
		for (j[deep] = 1; j[deep] <= k; j[deep]++) {
			c = substr(line, j[deep], 1)
			if (c == "\\" && j[deep] < k) { # the next character means nothing here
				c = substr(line, ++j[deep], 1)
				buf = buf (c == "\"" || c == "\047" || c == "\\" ? "" : "\\") c; c = "\\"
			}
			else if (q != "") { if (c == q) q = ""; else buf = buf c }
			else if ((c == "\"" || c == "\047") && p ~ /[ \t;{}]/) q = c # only where a word starts
			else if (c == "#" && p ~ /[ \t;{}]/) break
			else if (c == ";") { stmt(buf); buf = "" }
			else if (c == "{" && p != "$") { open_block(buf); buf = "" }
			else if (c == "}" && buf !~ /\$\{[^}]*$/) { shut(); buf = "" }
			else buf = buf c
			p = c
		}
		if (q == "") buf = buf " "
	}
	close(path)
	if (r < 0) lost(path)
	deep--
}
BEGIN { FS = "\t"; S = "\034" }
{ ls[++nl] = $1; lf[nl] = $2; seen[$2] = 1 }
END {
	for (x = 1; x <= nl; x++) {
		state = ls[x]; file = lf[x]; on = state != "disabled"; d = srv = 0; upstream = ""
		if (state == "closed") lost(file); else parse(file)
	}
	for (i = 1; i <= un; i++) print "U" S (us[i] ? "enabled" : "disabled") S uo[i] S ups[us[i], uo[i]]
}
'
blocks() { # every server block of the sites, every upstream
	local i k seen=$'\n'"$CONF"$'\n'
	{
		printf 'enabled\t%s\n' "$CONF"
		for ((i = 0; i < ${#S_PATH[@]}; i++)); do
			[[ ${S_STATE[$i]} == broken || $seen == *$'\n'"${S_PATH[$i]}"$'\n'* ]] && continue
			seen+="${S_PATH[$i]}"$'\n'
			printf '%s\t%s\n' "${S_STATE[$i]}" "${S_PATH[$i]}"
		done
		for k in sites-available sites-enabled conf.d http.d servers; do # a folder that hides its sites
			[[ -d $CD/$k ]] && ! [[ -r $CD/$k && -x $CD/$k ]] && printf 'closed\t%s\n' "$CD/$k"
		done
	} | LC_ALL=C awk -v dir="$CD" "$BLOCKS_AWK"
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i a b c d e f g h k l m bl lost="" fs=$'\034'
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'nginx: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open nginx
	js_val state "$NGX" error "$NGX_ERR"
	if [[ $NGX != ok ]]; then
		js_close
		return 1
	fi
	js_val nginx_version "$NVER" running "$RUNNING" config_file "$CONF" service "$SVC" test "$TEST" \
		test_message "$TEST_MSG" layout "$LAYOUT" lint_state "$LINT"
	bl=$(blocks)
	while IFS=$fs read -r a b; do [[ $a == X ]] && lost+="${lost:+ }$b"; done <<<"$bl"
	js_val not_read "$lost"
	js_table sites
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do
		js_row name "${S_NAME[$i]}" state "${S_STATE[$i]}" tls? "$((S_SSL[i] ? 1 : 0))" listen "${S_LISTEN[$i]}" \
			server_names "${S_NAMES[$i]}" proxy "${S_PROXY[$i]}" root "${S_ROOT[$i]}" certificate "${S_CERT[$i]}" \
			file "${S_PATH[$i]}" maintenance? "$([[ -n ${S_MNT[$i]} ]] && printf 1 || printf 0)"
	done
	js_table servers # one per server block; "sites" is one per file
	while IFS=$fs read -r a b c d e f g h k l m; do
		[[ $a == V ]] && js_row names "$d" listen "$e" listen_on "$m" tls? "$f" targets "$g" root "$h" certificate "$k" redirect "$l" state "$b" file "$c"
	done <<<"$bl"
	js_table upstreams
	while IFS=$fs read -r a b c d; do [[ $a == U ]] && js_row name "$c" servers "$d" state "$b"; done <<<"$bl"
	js_table backends # one per server of an upstream, and per target that stands in a site
	for ((i = 0; i < ${#B_ADDR[@]}; i++)); do
		js_row upstream "${B_UP[i]}" address "${B_ADDR[i]}" options "${B_OPTS[i]}" down? "${B_DOWN[i]}" answer "${B_ANS[i]}" \
			context "${B_CTX[i]}" file "${B_FILE[i]}" line# "${B_LINE[i]}"
	done
	js_table caches
	for ((i = 0; i < ${#O_ZONE[@]}; i++)); do js_row zone "${O_ZONE[i]}" folder "${O_PATH[i]}" size_kb# "${O_KB[i]}"; done
	js_table certificates # of the sites that are on
	for ((i = 0; i < ${#T_SITE[@]}; i++)); do
		a=""
		[[ -z ${T_SITE[i]} ]] || a=${S_NAME[${T_SITE[i]}]}
		js_row site "$a" file "${T_PATH[i]}" state "${T_ST[i]:-unknown}" days_left# "${T_DAYS[i]}"
	done
	js_table lint
	for ((i = 0; i < ${#W_CODE[@]}; i++)); do js_row code "${W_CODE[i]}" at "${W_AT[i]}" text "${W_TEXT[i]}"; done
	js_table config
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		js_row kind "${C_KIND[$i]}" size_kb# "${C_KB[$i]}" file "${C_PATH[$i]}"
	done
	js_table logs
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		js_row kind "${G_KIND[$i]}" size_kb# "${G_KB[$i]#-1}" file "${G_PATH[$i]}"
	done
	js_close
}

print_plain() {
	local i n st ssl kb
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "NGINX MANAGER" "$TOOLBOX_VERSION"
	if [[ $NGX != ok ]]; then
		printf '  %s\n\n' "$NGX_ERR"
		return 1
	fi
	printf '  nginx %s · %s · config %s · %s · test %s\n' "${NVER:-?}" "${RUNNING:-unknown}" \
		"$CONF" "$SVC" "${TEST:-not run}"
	[[ -n $TEST_MSG ]] && printf '  %s\n' "$TEST_MSG"

	printf '\n  SITES (%s, layout %s)\n' "${#S_NAME[@]}" "$LAYOUT"
	printf '  %-28s %-9s %-6s %-14s %s\n' NAME STATE TLS LISTEN SERVER_NAMES
	for ((i = 0; i < ${#S_NAME[@]}; i++)); do
		n=${S_NAME[$i]}
		((${#n} > 28)) && n="${n:0:27}~"
		ssl=no
		((S_SSL[i])) && ssl=yes
		st=${S_STATE[$i]}
		[[ $st != enabled || -z ${S_MNT[i]} ]] || st=closed
		printf '  %-28s %-9s %-6s %-14s %s\n' "$n" "$st" "$ssl" "${S_LISTEN[$i]:--}" "${S_NAMES[$i]:--}"
	done

	for ((i = 0; i < ${#T_SITE[@]}; i++)); do
		((i)) || printf '\n  CERTIFICATES (%s)\n' "${#T_SITE[@]}"
		cert_word "${T_ST[$i]}" "${T_DAYS[$i]}"
		printf '  %-28s %s\n' "$CW" "${T_PATH[$i]}"
	done
	if ((${#W_CODE[@]})); then
		printf '\n  LINT (%s)\n' "${#W_CODE[@]}"
		for ((i = 0; i < ${#W_CODE[@]}; i++)); do printf '  %-10s %s\n             %s\n' "${W_CODE[$i]}" "${W_AT[$i]}" "${W_TEXT[$i]}"; done
	elif [[ $LINT != ok ]]; then printf '\n  LINT  %s\n' "${LINT:-not run}"; fi

	if ((${#B_ADDR[@]})); then
		printf '\n  UPSTREAMS (%s)\n  %-28s %-10s %-20s %s\n' "${#B_ADDR[@]}" SERVER STATE UPSTREAM FILE
		for ((i = 0; i < ${#B_ADDR[@]}; i++)); do
			be_row "$i"
			printf '  %-28s %-10s %-20s %s\n' "${B_ADDR[i]}" "$BE_ST" "${B_UP[i]:--}" "${B_FILE[i]#"$CD"/}:${B_LINE[i]}"
		done
	fi
	for ((i = 0; i < ${#O_ZONE[@]}; i++)); do
		((i)) || printf '\n  CACHES (%s)\n  %-20s %-9s %s\n' "${#O_ZONE[@]}" ZONE SIZE_KB FOLDER
		printf '  %-20s %-9s %s\n' "${O_ZONE[i]}" "${O_KB[i]:-?}" "${O_PATH[i]}"
	done

	printf '\n  CONFIG (%s)\n' "${#C_PATH[@]}"
	printf '  %-9s %-9s %s\n' KIND SIZE_KB FILE
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		printf '  %-9s %-9s %s\n' "${C_KIND[$i]}" "${C_KB[$i]:--}" "${C_PATH[$i]}"
	done

	printf '\n  LOGS (%s)\n' "${#G_PATH[@]}"
	printf '  %-7s %-9s %s\n' KIND SIZE_KB FILE
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		kb=${G_KB[$i]:-?}
		[[ $kb == -1 ]] && kb=missing
		printf '  %-7s %-9s %s\n' "${G_KIND[$i]}" "$kb" "${G_PATH[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh nginx in a terminal for the interactive UI."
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
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'nginx: missing shared libraries (lib/tui.sh, files.sh, util.sh): %s\n' "$TUI_LIB" >&2
		printf 'nginx: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'nginx: ./cli.sh nginx --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="NGINX MANAGER"
	TUI_DWG="NGX-003"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT
	trap 'tx_stop 15' TERM
	trap 'tx_stop 1' HUP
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
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			trap 'tx_stop 15' TERM
			trap 'tx_stop 1' HUP
			act_cli nginx "$@"
			exit $?
		fi
		printf 'nginx: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
