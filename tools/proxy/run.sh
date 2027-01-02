#!/usr/bin/env bash
# ============================================================================
#  PROXY MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Apache, Caddy, HAProxy and Traefik on one screen, and php-fpm behind them.
#  Sheets 01 sites  02 backends  03 config  04 logs  05 server  06 php-fpm
#  Keys   ↑↓ / j k  move        ←→ / Tab / 1-6  switch sheet   X next proxy
#         Enter  main action    t on/off: a site, a server (drain / maint), the service
#         i new site  I import  C copy  n rename  d remove   w weight of a server
#         e edit  v view (secrets as ***)  L logs  x empty a log  U restore a backup
#         T config test  R test + reload  S rescan as root  O open the ssl tool
#         r refresh  / find  ? help  s set  q quit;  from the toolbox: q / b back
#  Flags  -l / --list   every proxy found here (also without a TTY); + --json
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    PROXY_BACKEND=apache|caddy|haproxy|traefik, APACHE_CONF, CADDYFILE,
#         HAPROXY_CFG, TRAEFIK_CONF, TRAEFIK_API=127.0.0.1:8080, PROXY_BACKUPS=DIR
#  Safe   a change is backed up, tested with the proxy's own test, reloaded only
#         when that passes, and looked at; else the old file is back.
#  Needs  one of the proxies; socat or nc -U for the HAProxy and php-fpm sockets
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Proxy Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (see tools/nginx/run.sh).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

for _l in tui util check files rows ports; do
	# shellcheck disable=SC1090
	[[ -r $SCRIPT_DIR/../../lib/$_l.sh ]] && . "$SCRIPT_DIR/../../lib/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

FX=${PROXY_FIXTURES:-} # replay saved output: tests only
SR=${FX:+$FX/root}     # in front of every path the scan reads
BACKUPS=${PROXY_BACKUPS:-"${SCRIPT_DIR}/backups"}
# shellcheck disable=SC2034
WF_DIR=$BACKUPS # lib/files.sh; one folder per file (back_dir)
TMO=10

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 sites  1 backends  2 config  3 logs  4 server  5 php-fpm
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
TUI_NAME="Proxy Manager"
SUBTITLE="sites, backends, config, logs, service, php-fpm"
SHEET_FULL=(SITES BACKENDS CONFIG LOGS SERVER PHP-FPM)
SHEET_ABBR=(SITE BACK CONF LOGS SRV FPM)
SHEET_COUNTED=(1 1 1 1 0 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" " # no marks here
NMARK=0
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_MSG=""
SUDO_SCAN=0 # S: the scan reads through sudo -n
CNT=(0 0 0 0 0 0)
PROXIES="apache caddy haproxy traefik"
BK=${PROXY_BACKEND:-} # the proxy on screen
V_ROWS=("Service" "Reload" "Config test" "Full config" "Version & modules")

# What the scan says about each proxy: F_<proxy>_<name>
#   bin ver conf (main file) dir (its folder) site (folder for new sites) lay (link: sites-available,
#   dir: *.disabled, block: inside the main file) svc unit boot run pid pids user test msg
#   box (runs in a container) sock (HAProxy) adm (its level) api (host port) why (no live data) files ports eps
FACTS="avail usock root"
for _l in $PROXIES; do
	for _k in bin ver conf dir site lay svc unit boot run pid pids user test msg box sock adm api why files ports eps; do FACTS+=" ${_l}_$_k"; done
done
for _k in $FACTS; do printf -v "F_$_k" '%s' ""; done
unset _l _k

# --- Parsers (awk; they read files, never the network) ---------------------------
# Output fields are split by \034. Text from a file is cleaned of control
# characters (cl) and secrets (mask) before it leaves awk.
# shellcheck disable=SC2016
LIB_AWK='
function rep(s, n,   o) { while (n-- > 0) o = o s; return o }
BEGIN {
	S = "\034"; HEX32 = "[:=][0-9a-fA-F]" rep("[0-9a-fA-F]", 31); B64 = "JDJ" rep("[A-Za-z0-9+/=]", 16) "[A-Za-z0-9+/=]*"
	SECRET = "(passw(or)?d|passphrase|passwd|secret|token|api_?key|credential|authorization|bearer|(private|access|application|consumer|encryption|signing)_?key|hmac[a-z_-]*|key_?id|[_-](key|pass|pwd|pw))[a-z0-9_.-]*[]\"\047]*[ \t]*[ \t:=][ \t:=]*"
	# A header that goes to a server, and an environment value, by the shape of the line.
	HDR = "^[ \t#~]*(requestheader[ \t]+(early[ \t]+)?(set|setifempty|append|add|merge|edit[*]?)|header_up|http-request[ \t]+(set|add|replace)-header|http-check[ \t]+send[ \t]+hdr)[ \t]+[^ \t]+[ \t]+"
	ENVV = "^[ \t#~]*(setenv|passenv|env)[ \t]+[\"\047]?[a-z0-9_]*(pass|pwd|pw|key|secret|token|auth|cred|dsn|salt|sid)[a-z0-9_]*[\"\047]?[ \t]+"
	# A secret that a condition compares with: hdr(X-Token) -m str S, Header(`X-Token`, `S`), %{HTTP:X-Token} S
	NAMES = "[a-z0-9_.-]*(token|auth|key|secret|pass|pwd|cred|cookie|sess|sid|sign)[a-z0-9_.-]*"
	CMP = "((hdr|fhdr|param|urlp)[a-z_]*[(][\"\047]?" NAMES "[^)]*[)]|cook[a-z_]*[(][^)]*[)])(,[^ \t]*)?([ \t]+-(m[ \t]+[a-z]+|[inuM]))*[ \t]+"
	CMP2 = "(header(regexp)?[(]`" NAMES "`[ \t]*,[ \t]*`|%[{]http:" NAMES "[}][ \t]+)"
	KEYV = "(^|[^a-z0-9_-])(kid|cookie|set-cookie)[\"\047]?[ \t]*:[ \t]*"
}
function c1(s) { # also a lone byte: a terminal without UTF-8 takes \233 for ESC [
	gsub(/\302[\200-\237]/, "?", s)
	while (match(s, /(^|[\001-\177])[\200-\237]/)) s = substr(s, 1, RSTART + RLENGTH - 2) "?" substr(s, RSTART + RLENGTH)
	return s
}
function cl(s) { gsub(/[\001-\037\177]/, "?", s); return c1(s) }
function mask(s,   l, t, j, k) {
	gsub(/nexpected token/, "nexpected word", s) # an error message, not a token
	gsub(/\$(2[abxy]|apr1|[1-6y]|argon2[a-z]+)\$[^] \t"\047,}]+/, "***", s)
	gsub(B64, "***", s); gsub(/\{SHA\}[A-Za-z0-9+\/=]+/, "***", s)
	while (match(s, HEX32)) s = substr(s, 1, RSTART) "***" substr(s, RSTART + RLENGTH)
	gsub(/:\/\/([^\/ \t"\047@]+|[^\/ \t"\047@:]*:[^"\047@]*)@/, "://***@", s)
	l = tolower(s); t = ""
	while (match(l, CMP) || match(l, CMP2)) {
		j = RSTART + RLENGTH; k = substr(l, j - 1, 1) == "`" ? "`" : "[ \t]+([}]|[|][|])"
		t = t substr(s, 1, j - 1); s = substr(s, j)
		if (tolower(s) !~ /^((if|unless|-f)[ \t]|[}])/) { t = t "***"; s = match(s, k) ? substr(s, RSTART) : "" }
		l = tolower(s)
	}
	s = t s; l = tolower(s); t = ""
	while (match(l, /[?&](key|sig|signature|auth|code|pass|pwd|pw|sid|session)=[^& \t"\047*]/)) {
		j = RSTART + RLENGTH - 1; t = t substr(s, 1, j - 1) "***"; s = substr(s, j); sub(/^[^& \t"\047]*/, "", s); l = tolower(s)
	}
	s = t s; l = tolower(s)
	if (match(l, HDR)) { t = substr(l, RSTART + RLENGTH); if (t ~ /^"?(\{[^} ]*\}|%\[[^ ]*\])"?[ \t]*$/) return s; match(l, HDR) }
	if (match(l, HDR) || match(l, SECRET) || match(l, ENVV) || match(l, KEYV) || match(l, /^[ \t]*stats[ \t]+auth[ \t]+/) || match(l, /^[ \t#~]*(acme_)?(dns[ \t]+[a-z0-9_]+|eab)[ \t]+/)) {
		l = substr(s, RSTART + RLENGTH)
		if (l != "" && l !~ /^[{(]?[ \t]*$/) s = substr(s, 1, RSTART + RLENGTH - 1) "***"
	}
	return s
}
# words -> W[1..NW]. cm: a # starts a comment 0 never, 1 anywhere, 2 at the start of a word.
function words(s, cm,   i, n, c, q, cur, has) {
	NW = 0; cur = ""; has = 0; q = ""; n = length(s)
	if (s !~ /["\047\\#`]/) { sub(/^[ \t]+/, "", s); NW = split(s, W, /[ \t]+/); if (NW && W[NW] == "") NW--; return NW }
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (q != "") { if (c == "\\" && q == "\"" && i < n) cur = cur substr(s, ++i, 1); else if (c == q) q = ""; else cur = cur c }
		else if (c == "\"" || (c == "\047" && cm < 2) || (c == "`" && cm == 2)) { q = c; has = 1 }
		else if (c == "\\" && cm == 1 && i < n) cur = cur substr(s, ++i, 1)
		else if (c == "#" && (cm == 1 || (cm == 2 && cur == "" && !has))) break
		else if (c == " " || c == "\t") { if (has || cur != "") W[++NW] = cur; cur = ""; has = 0 }
		else cur = cur c
	}
	if (has || cur != "") W[++NW] = cur
	return NW
}
function add(l, w) { return w == "" || index(" " l " ", " " w " ") ? l : l (l == "" ? "" : " ") w }
function real(f) { if (SR != "" && index(f, SR) == 1) f = substr(f, length(SR) + 1); return f }
function out(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q,   s) {
	s = a S b S c S d S e S f S g S h S i S j S k S l S m S n S o S p S q
	print cl2(s)
}
function cl2(s) { gsub(/[\001-\033\035-\037\177]/, "?", s); return c1(s) } # keeps \034
function mk(s) { return mask(s) } # one field: a secret word hides what follows it
'
# shellcheck disable=SC2016
MASK_AWK='
function val(s) { if (match(s, /[:=][ \t]*[^ \t]/)) s = substr(s, 1, RSTART + RLENGTH - 2) "***"; return s }
BEGIN { hide = hdr = -1 }
{
	sub(/\r$/, ""); t = $0; gsub(/\t/, "    ", t)
	match(t, /^ */); ind = RLENGTH; o = mask(t); full = t ~ /[^ ]/
	# The text below a secret key (">-", "|", or on a line of its own), and the headers Traefik sends on.
	if (hide >= 0 && full) { if (ind > hide) o = substr(t, 1, ind) "***"; else hide = -1 }
	if (hide < 0) {
		l = tolower(t)
		if (hdr >= 0 && full && ind <= hdr) hdr = -1
		if (l ~ /^ *\[/) toml = l ~ /customrequestheaders/
		if (hdr >= 0 || toml) o = val(t)
		else if (l ~ /customrequestheaders"?[ ]*[:=] *\{/) o = val(t)
		else if (l ~ /customrequestheaders"? *: *(#.*)?$/) hdr = ind
		if (o != t && t ~ /: *[|>][-+0-9]* *(#.*)?$/) hide = ind
		else if (match(l, SECRET) && RSTART + RLENGTH > length(l) && l ~ /: *$/) hide = ind
	}
	print cl(o)
}'

# I pattern : the files a config pulls in
# shellcheck disable=SC2016
INC_AWK='
{ sub(/\r$/, ""); l = $0; sub(/^[ \t]+/, "", l) }
be == "apache" && tolower(l) ~ /^include(optional)?[ \t]/ { words(l, 0); p = W[2]; if (p !~ /^(\/|[A-Za-z]:)/) p = dir "/" p; print p }
be == "caddy" && l ~ /^import[ \t]/ { words(l, 2); p = W[2]; if (p !~ /[\/.*]/) next; if (p !~ /^(\/|[A-Za-z]:)/) { f = real(FILENAME); sub(/\/[^\/]*$/, "", f); p = f "/" p }; print p }
'

# V file line end off listen names target root tls cert access-log error-log redirect php kind   one per site
# M member: B backend server address options file line        L kind path        P ports        K key value
# shellcheck disable=SC2016
APACHE_AWK='
function ex(s,   k) {
	while (match(s, /\$\{[A-Za-z0-9_]+\}/)) {
		k = substr(s, RSTART + 2, RLENGTH - 3)
		if (!(k in D)) break
		s = substr(s, 1, RSTART - 1) D[k] substr(s, RSTART + RLENGTH)
	}
	return s
}
function begin() { names = target = root = cert = alog = elog = redir = php = sname = ""; tls = 0 }
function save(d) { Z[d, 1] = names; Z[d, 2] = target; Z[d, 3] = root; Z[d, 4] = cert; Z[d, 5] = alog; Z[d, 6] = elog; Z[d, 7] = redir; Z[d, 8] = php; Z[d, 9] = tls; Z[d, 10] = sname }
function load(d) { names = Z[d, 1]; target = Z[d, 2]; root = Z[d, 3]; cert = Z[d, 4]; alog = Z[d, 5]; elog = Z[d, 6]; redir = Z[d, 7]; php = Z[d, 8]; tls = Z[d, 9]; sname = Z[d, 10] }
FNR == 1 { file = real(FILENAME); cont = ""; if (in_v) { in_v = 0; load(0) } bal = ""; nf++ }
env != "" && file == env {
	if (sub(/^[ \t]*export[ \t]+/, "") && (i = index($0, "="))) { v = substr($0, i + 1); gsub(/["\047\r]|\$SUFFIX|\$\{SUFFIX\}/, "", v); D[substr($0, 1, i - 1)] = v }
	next
}
{
	l = $0; sub(/\r$/, "", l)
	if (cont != "") { l = cont l; cont = "" } else at = FNR
	if (l ~ /\\$/) { cont = substr(l, 1, length(l) - 1); next }
	off = sub(/^#~ ?/, "", l)
	sub(/^[ \t]+/, "", l)
	if (l == "" || l ~ /^#/) next
	words(l, 0); d = tolower(W[1])
}
d == "define" && NW >= 3 { D[W[2]] = ex(W[3]); next }
d == "<virtualhost" {
	save(0); begin(); in_v = 1; va = at; voff = off; listen = ""
	for (i = 2; i <= NW; i++) { a = W[i]; sub(/>$/, "", a); if (a == "") continue; if (a ~ /:[0-9]+$/) sub(/^.*:/, "", a); else a = "*"; listen = add(listen, a) }
	next
}
d ~ /^<\/virtualhost/ && in_v {
	if (sname != "") names = add(sname, names)
	n = split(names, x, " "); names = ""; for (i = 1; i <= n; i++) names = add(names, x[i])
	out("V", file, va, FNR, voff, listen, names, mk(target), root, tls, cert, alog, elog, mk(redir), php, "vhost")
	in_v = 0; load(0); next
}
!off && !in_v && file != main && d !~ /^(<\/?(ifmodule|ifdefine|ifversion|if)[ \t>]*|define|undefine)$/ { O[file] = O[file]; if (d == "listen") { a = W[2]; sub(/^.*:/, "", a); O[file] = add(O[file], a) } }
d == "<proxy" && W[2] ~ /^balancer:/ { bal = W[2]; sub(/>$/, "", bal); sub(/^balancer:\/\//, "", bal); next }
d ~ /^<\/proxy/ { bal = ""; next }
off && !(in_v && voff) { next }
d == "balancermember" { i = 2; b = bal; if (W[2] ~ /^balancer:/) { b = W[2]; sub(/^balancer:\/\//, "", b); i = 3 } o = ""; for (j = i + 1; j <= NW; j++) if (W[j] !~ /^secret=/) o = add(o, W[j]); out("B", b, mk(W[i]), mk(W[i]), mk(o), file, at); next }
d == "listen" { a = W[2]; sub(/^.*:/, "", a); ports = add(ports, a); next }
d == "servername" { a = W[2]; sub(/:[0-9]+$/, "", a); sname = ex(a) }
d == "serveralias" { for (i = 2; i <= NW; i++) names = add(names, ex(W[i])) }
d == "documentroot" { root = ex(W[2]) }
d ~ /^proxypass(match)?$/ { a = W[2]; if (a !~ /^[a-z0-9.+-]+:/ && NW > 2) a = W[3]; if (a != "!") target = add(target, ex(a)) }
d == "sethandler" && W[2] ~ /^proxy:/ { php = ex(W[2]) }
d == "sslengine" && tolower(W[2]) == "on" { tls = 1 }
d == "sslcertificatefile" { cert = ex(W[2]) }
(d == "customlog" || d == "transferlog") && W[2] !~ /^\|/ { alog = ex(W[2]); print "L" S "access" S cl(alog) }
d == "errorlog" && W[2] !~ /^(\||syslog)/ { elog = ex(W[2]); print "L" S "error" S cl(elog) }
d ~ /^redirect(match|permanent|temp)?$/ { redir = W[NW] }
END {
	print "P" S cl(ports)
	for (i in O) print "O" S cl(i) S cl(O[i])
	if (root != "") out("V", main, 0, 0, 0, ports, sname, mk(target), root, tls, cert, alog, elog, mk(redir), php, "server")
}'

# shellcheck disable=SC2016
CADDY_AWK='
function addr(a,   p, h) { # one address of a site
	sub(/,$/, "", a); if (a == "") return
	names = add(names, a); h = a; p = ""
	if (h ~ /^http:\/\//) { sub(/^http:\/\//, "", h); p = HP; plain = 1 } else if (sub(/^https:\/\//, "", h)) p = SP
	sub(/\/.*/, "", h)
	if (h ~ /:[0-9]+$/) { p = h; sub(/^.*:/, "", p); sub(/:[0-9]+$/, "", h) }
	if (p == "") p = SP
	listen = add(listen, p)
	if (a !~ /^http:/ && h != "" && p != HP) tls = 1
}
function begin() { names = listen = target = root = cert = alog = redir = php = ""; tls = plain = stat = 0 }
function emit(z) {
	if (target == "" && root == "" && redir == "" && resp) target = "(answers itself)"
	out("V", file, va, z, voff, listen, names, mk(target), root, tls, cert, alog, "", mk(redir), mk(php), kind)
	n = split(target, x, " "); for (i = 1; i <= n && target !~ /^\(/; i++) out("B", names, mk(x[i]), mk(x[i]), "", file, va)
	resp = 0
}
BEGIN { HP = 80; SP = 443 }
FNR == 1 { if (whole) { emit(last); whole = 0 } file = real(FILENAME); depth = 0; in_s = 0; open = 0; here = ""; sub(/^\357\273\277/, "") }
{
	last = FNR; l = $0; sub(/\r$/, "", l)
	if (here != "") { t = l; gsub(/^[ \t]+|[ \t]+$/, "", t); if (t == here) here = ""; next }
	off = sub(/^#~ ?/, "", l)
	if (!words(l, 2)) next
	if (W[NW] ~ /^<<[A-Za-z0-9_-]+$/) here = substr(W[NW], 3)
}
depth == 0 && !open && W[1] == "import" { next }
depth == 0 && !whole {
	if (!open) { begin(); va = FNR; voff = off; kind = "block" }
	if (NW == 1 && W[1] == "{") { in_s = 0; glob = 1; depth = 1; next }
	if (W[1] ~ /^&?\(.*\)$/) { in_s = 0; glob = 0; depth = (W[NW] == "{"); next }
	k = NW; if (W[NW] == "{") k--
	for (i = 1; i <= k; i++) { a = W[i]; while ((j = index(a, ","))) { addr(substr(a, 1, j - 1)); a = substr(a, j + 1) } addr(a) }
	if (W[NW] == "{") { depth = 1; in_s = 1; glob = 0; open = 0 }
	else if (W[NW] ~ /,$/) open = 1
	else { whole = 1; open = 0; kind = "whole" } # one site without braces: the rest of the file is it
	next
}
{
	if (W[1] == "}") { if (--depth <= 0 && !whole) { depth = 0; if (in_s) emit(FNR); in_s = glob = 0 } if (depth < pd) pd = 0; if (depth < ld) ld = 0; next }
	if (glob) {
		if (W[1] == "admin") print "K" S "admin" S cl(W[2])
		if (W[1] == "http_port") HP = W[2]
		if (W[1] == "https_port") SP = W[2]
	}
	if (W[1] == "output" && W[2] == "file" && W[3] != "") { alog = W[3]; print "L" S "access" S cl(W[3]) }
	if (in_s || whole) {
		o = (W[NW] == "{"); k = o ? NW - 1 : NW; i = 2
		if (W[2] ~ /^[\/@*]/ && (W[1] != "root" || k > 2)) i = 3
		if (W[1] == "reverse_proxy") { for (; i <= k; i++) target = add(target, W[i]); if (o) pd = depth + 1 }
		else if (W[1] == "to" && pd && depth == pd) { for (i = 2; i <= k; i++) target = add(target, W[i]) }
		else if (W[1] == "php_fastcgi") { for (; i <= k; i++) php = add(php, W[i]) }
		else if (W[1] == "root") root = W[i]
		else if (W[1] == "redir") { redir = W[i] }
		else if (W[1] == "respond") resp = 1
		else if (W[1] == "tls" && !(depth > 1 && !whole)) { if (W[2] ~ /\// ) cert = W[2]; if (plain == 0) tls = 1 }
	}
	if (W[NW] == "{") depth++
}
END { if (whole) emit(last) }'

# shellcheck disable=SC2016
HAP_SEC='^(global|defaults|frontend|backend|listen|userlist|peers|resolvers|mailers|program|cache|ring|http-errors|fcgi-app|crt-store|traces|log-forward|log-profile|acme)$'
HAPROXY_AWK='
BEGIN { SEC = "'"$HAP_SEC"'" }
function shut() {
	if (sec == "frontend" || sec == "listen") out("V", file, va, za, (offl ? offl : 0), listen, name, mk(target), "", tls, cert, "", "", mk(redir), hosts, sec)
	sec = ""
}
FNR == 1 { shut(); file = real(FILENAME) }
{ l = $0; sub(/\r$/, "", l); if (!words(l, 1)) next; d = W[1] }
d ~ SEC {
	shut(); sec = d; name = W[2]; va = za = FNR; offl = 0; listen = target = cert = redir = hosts = ""; tls = 0; next
}
{ za = FNR }
sec == "global" && d == "stats" && W[2] == "socket" { a = "user"; for (i = 4; i < NW; i++) if (W[i] == "level") a = W[i + 1]; print "K" S "sock" S cl(W[3]) S cl(a); next }
sec == "global" && d == "log" { print "L" S "syslog" S cl(W[2]); next }
d == "disabled" { offl = FNR; if (sec == "backend") print "K" S "offb" S cl(name); next }
d == "bind" {
	n = split(W[2], x, ","); for (i = 1; i <= n; i++) { a = x[i]; if (a !~ /^(unix|abns)@|^\//) sub(/^.*:/, "", a); listen = add(listen, a) }
	for (i = 3; i <= NW; i++) { if (W[i] == "ssl") tls = 1; if (W[i] == "crt") cert = add(cert, W[i + 1]) }
}
d == "default_backend" || d == "use_backend" { target = add(target, W[2]) }
d == "redirect" || (d == "http-request" && W[2] == "redirect") { for (i = 2; i < NW; i++) if (W[i] ~ /^(location|prefix|scheme)$/) redir = W[i + 1] }
d == "acl" && l ~ /hdr(_[a-z]+)?\(host\)|ssl_fc_sni/ { for (i = 4; i <= NW; i++) if (W[i] !~ /^-/) hosts = add(hosts, W[i]) }
d == "server" && sec ~ /^(backend|listen)$/ {
	o = ""; w = 1; for (i = 4; i <= NW; i++) { if (W[i] == "weight") w = W[i + 1]; if (W[i] ~ /^(check|backup|disabled|ssl)$/) o = add(o, W[i]) }
	out("B", name, mk(W[2]), mk(W[3]), o, file, FNR, w)
}
END { shut() }'

# "show stat" -> H backend server state address weight current max total check since role
# shellcheck disable=SC2016
STAT_AWK='
BEGIN { FS = "," }
/^# / { sub(/^# /, ""); n = split($0, h, ","); for (i = 1; i <= n; i++) c[h[i]] = i; next }
NF > 20 {
	r = $(c["bck"]) + 0 ? "backup" : "active"
	out("H", $(c["pxname"]), $(c["svname"]), $(c["status"]), $(c["addr"]), $(c["weight"]), $(c["scur"]), $(c["smax"]), $(c["stot"]), $(c["check_status"]) ($(c["last_chk"]) != "" ? " " $(c["last_chk"]) : ""), $(c["lastchg"]), r)
}'

# YAML and TOML as Traefik uses them -> Q file line path value. Flow maps and anchors are not read.
# shellcheck disable=SC2016
FLAT_AWK='
function unq(v) { sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); if (v ~ /^".*"$/) { v = substr(v, 2, length(v) - 2); gsub(/\\"/, "\"", v) } else if (v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2); return v }
function put(p, v) { print "Q" S cl2(file) S FNR S cl2(p) S cl2(mk(unq(v))) }
function enc(k) { gsub(/%/, "%25", k); gsub(/\./, "%2E", k); return k } # a dot in a name is no step of the path
function path(   i, p) { p = ""; for (i = 1; i <= d; i++) p = p (i > 1 ? "." : "") KEY[i]; return p }
function tkey(s,   o, c, q, i, w) { # a TOML key: a."b.c".d
	o = w = q = ""
	for (i = 1; i <= length(s); i++) {
		c = substr(s, i, 1)
		if (q != "") { if (c == q) q = ""; else w = w c }
		else if (c == "\"" || c == "\047") q = c
		else if (c == ".") { o = o enc(w) "."; w = "" }
		else if (c !~ /[] \t[]/) w = w c
	}
	return o enc(w)
}
function strip(s,   i, c, q) { # without the comment
	if (s !~ /#/) return s
	q = ""
	for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (q != "") { if (c == q) q = "" } else if (c == "\"" || c == "\047") q = c; else if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t]/)) return substr(s, 1, i - 1) }
	return s
}
FNR == 1 { file = real(FILENAME); d = 0; blk = -1; base = ""; split("", IDX); toml = file ~ /\.toml(\.disabled)?$/ }
{ sub(/\r$/, ""); s = $0 }
toml {
	s = strip(s); sub(/^[ \t]+/, "", s); if (s == "") next
	if (s ~ /^\[\[/) { s = tkey(s); base = s "." (IDX[s]++); next }
	if (s ~ /^\[/) { base = tkey(s); put(base, ""); next }
	i = index(s, "="); if (!i) next
	k = tkey(substr(s, 1, i - 1)); put((base == "" ? "" : base ".") k, substr(s, i + 1)); next
}
{
	match(s, /^ */); ind = RLENGTH; t = substr(s, ind + 1)
	if (t == "") next
	if (blk >= 0) { if (ind > blk) next; blk = -1 }
	t = strip(t); sub(/[ \t]+$/, "", t); if (t == "" || t == "---" || t ~ /^\{\{/) next
	while (t == "-" || t ~ /^- /) {
		while (d > 0 && (IN[d] > ind || (IN[d] == ind && KI[d] == "i"))) d--
		p = path(); d++; IN[d] = ind; KI[d] = "i"; KEY[d] = IDX[p]++ + 0
		t = substr(t, 2); match(t, /^ */); t = substr(t, RLENGTH + 1); ind += 1 + RLENGTH
		if (t == "") next
	}
	while (d > 0 && IN[d] >= ind) d--
	if (match(t, /^("[^"]*"|\047[^\047]*\047|[^"\047:[{ ][^: ]*)[ ]*:([ \t]|$)/)) {
		k = substr(t, 1, RLENGTH); sub(/[ ]*:[ \t]?$/, "", k); v = substr(t, RLENGTH + 1)
		d++; IN[d] = ind; KI[d] = "k"; KEY[d] = enc(unq(k))
		if (unq(v) ~ /^[|>][+-]?$/) { blk = ind; next }
		put(path(), v)
	} else put(path(), t)
}'

# Traefik: Q lines of the dynamic files, then "R|S|E<TAB>path<TAB>value" of the API (UT_FLAT_AWK).
# T file line name rule service entrypoints tls state error provider count     B service server state provider
# shellcheck disable=SC2016
TRAEFIK_AWK='
function un(v) { gsub(/\\u0026/, "\\&", v); gsub(/\\u003c/, "<", v); gsub(/\\u003e/, ">", v); gsub(/\\"/, "\"", v); return v }
function dec(k) { gsub(/%2E/, ".", k); gsub(/%25/, "%", k); return k }
function eps(v) { gsub(/[]["\047]/, "", v); gsub(/,/, " ", v); return v }
function rt(n) { if (!(n in rs)) { rs[n] = 1; ro[++nr] = n } }
function sv(k, st, p) { if (!(k in ss)) { ss[k] = 1; so[++ns] = k } if (st != "") sst[k] = st; if (p != "") sp[k] = p }
/^Q/ {
	split($0, q, S); n = split(q[4], p, "."); g = tolower(p[1]); k = tolower(p[2]); v = q[5]
	if (g !~ /^(http|tcp|udp)$/) next
	if (k == "routers" && n >= 3) {
		r = dec(p[3]) "@file"; f = tolower(p[4])
		if (!(r in rs)) { rfile[r] = q[2]; rline[r] = q[3]; cnt[q[2]]++; prov[r] = "file" }
		rt(r)
		if (f == "rule") rule[r] = v; else if (f == "service") svc[r] = v; else if (f == "tls") tls[r] = v != "false"; else if (f == "entrypoints" && v != "") ep[r] = add(ep[r], eps(v))
	}
	if (k == "services" && n >= 7 && tolower(p[4]) == "loadbalancer" && tolower(p[5]) == "servers" && tolower(p[7]) ~ /^(url|address)$/) sv(dec(p[3]) "@file" S v, "", "file")
	next
}
{
	split($0, q, "\t"); t = q[1]; i = index(q[2], "."); k = substr(q[2], 1, i - 1); f = substr(q[2], i + 1); v = un(q[3])
	if (t == "R") { api = 1; if (k != "" && !((t, k) in seen)) { seen[t, k] = 1; ko[++nk] = k } A[t, k, f] = v; if (f ~ /^entryPoints\./) ae[k] = add(ae[k], v); if (f ~ /^error\./) er[k] = er[k] (er[k] == "" ? "" : "; ") v; if (f ~ /^tls/) at[k] = 1 }
	if (t == "S") { if (f == "name") nm[k] = v; if (f == "provider") pr[k] = v; if (f ~ /^loadBalancer\.servers\.[0-9]+\.(url|address)$/) { sl[++nsl] = k; su[nsl] = v } if (index(f, "serverStatus.") == 1) st[k, substr(f, 14)] = v }
	if (t == "E") { if (f == "name") en[k] = v; if (f == "address") ea[k] = v }
}
END {
	for (i = 1; i <= nk; i++) {
		k = ko[i]; r = A["R", k, "name"]; if (r == "" || A["R", k, "provider"] == "internal") continue
		rt(r); rule[r] = A["R", k, "rule"]; svc[r] = A["R", k, "service"]; ep[r] = ae[k]; if (at[k]) tls[r] = 1
		prov[r] = A["R", k, "provider"]; state[r] = A["R", k, "status"]; err[r] = er[k]
	}
	for (i = 1; i <= nr; i++) { r = ro[i]; out("T", rfile[r], rline[r] + 0, r, mk(rule[r]), mk(svc[r]), ep[r], tls[r] + 0, (state[r] != "" ? state[r] : api ? "not loaded" : "file"), mk(err[r]), prov[r], cnt[rfile[r]] + 0) }
	for (i = 1; i <= nsl; i++) sv(nm[sl[i]] S su[i], ((sl[i], su[i]) in st) ? st[sl[i], su[i]] : "no check", pr[sl[i]])
	for (i = 1; i <= ns; i++) { split(so[i], x, S); out("B", mk(x[1]), mk(x[2]), sst[so[i]] != "" ? sst[so[i]] : api ? "not loaded" : "file", sp[so[i]]) }
	for (k in en) print "E" S cl2(en[k]) S cl2(ea[k])
}'

# php-fpm: F file line pool key value
# shellcheck disable=SC2016
FPM_AWK='
FNR == 1 { file = real(FILENAME); sec = "" }
{ sub(/\r$/, ""); s = $0; sub(/^[ \t]+/, "", s); if (s == "" || s ~ /^[;#]/) next }
s ~ /^\[.*\]/ { sec = s; sub(/^\[/, "", sec); sub(/\].*/, "", sec); print "F" S cl2(file) S FNR S cl2(sec) S "" S ""; next }
{ i = index(s, "="); if (!i) next; k = substr(s, 1, i - 1); v = substr(s, i + 1); gsub(/[ \t]/, "", k); sub(/^[ \t]+/, "", v); sub(/[ \t]*(;.*)?$/, "", v); gsub(/^"|"$/, "", v)
  if (k ~ /^(env|php_)/) next
  gsub(/\$pool/, sec, v); print "F" S cl2(file) S FNR S cl2(sec) S cl2(k) S cl2(v) }'

# The line of a test's output that says what is wrong
# shellcheck disable=SC2016
WHY_AWK='
{ sub(/\r$/, ""); if ($0 ~ /AH00558|[Ss]yntax OK|^[ \t]*$|NOTICE/) next
  if ($0 ~ /^\{.*"msg":"/) { if ($0 !~ /"level":"(error|fatal)"/) next; sub(/^.*"msg":"/, ""); sub(/"[,}].*$/, "") }
  sub(/^(Error|AH[0-9]+): */, ""); sub(/^\[[A-Z]+\] *(\([0-9]+\)|[0-9\/]+)? *:? */, ""); sub(/^\[[^]]*\] *(ERROR|ALERT): */, ""); sub(/^config : /, "")
  if (w == "" || (w ~ /using config|provided configuration/)) w = $0 }
END { print cl(mask(w)) }'

# --- Reading other programs ----------------------------------------------------------
PRIV=() # sudo -n for what only root may read; a scan never asks for a password
USOCK=""
cap() { # name cmd… : its output in $TD, in the background
	local n=$1
	shift
	[[ -n $FX ]] || ut_cap "$TD" "$n" "$TMO" "$@"
}

# Config files only root may read are read with sudo, when it works without a password (S).
can_rd() { [[ -r $1 ]] || { [[ -f $1 ]] && ((${#PRIV[@]})); }; }
RDR=()
as_reader() { # file… -> RDR, sudo when one of them needs it
	local f
	RDR=()
	((${#PRIV[@]})) && for f; do [[ $f == /* && -f $f && ! -r $f ]] && RDR=("${PRIV[@]}") && break; done
	return 0
}
conf_awk() { # awk arguments, then files: those nobody here can read are left out
	local a
	local -a w=()
	for a; do
		[[ $a == /* && -f $a ]] && ! can_rd "$a" && continue
		w+=("$a")
	done
	as_reader "${w[@]}"
	${RDR[@]+"${RDR[@]}"} env LC_ALL=C awk "${w[@]}" </dev/null
}

port_ok() { [[ $1 =~ ^[0-9]{1,5}$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535)); }

http_get() { # port path : the body of a GET on this machine; needs no curl
	local l
	exec 3<>"/dev/tcp/127.0.0.1/$1" || return 1
	printf 'GET %s HTTP/1.0\r\nHost: localhost:%s\r\nConnection: close\r\n\r\n' "$2" "$1" >&3
	IFS= read -r l <&3
	[[ $l == *" 200"* ]] || return 1
	while IFS= read -r l <&3 && [[ $l != $'\r' && -n $l ]]; do :; done
	cat <&3
}

usock_find() { # -> USOCK: what can talk to a unix socket here
	USOCK=""
	if type -P socat >/dev/null 2>&1; then
		USOCK=socat
	elif type -P nc >/dev/null 2>&1; then
		[[ $(nc -h 2>&1 </dev/null) == *-U* ]] && USOCK=nc
	fi
}

sock_talk() { # path|127.0.0.1:port cmd… : what cmd prints goes in, the answer comes out
	local a=$1
	shift
	if [[ $a != /* ]]; then
		exec 3<>"/dev/tcp/127.0.0.1/${a##*:}" || return 1
		"$@" >&3
		cat <&3
		return
	fi
	[[ $a != *[,:!]* ]] || return 1 # they mean something to socat
	local -a p=(${PRIV[@]+"${PRIV[@]}"})
	[[ -r $a && -w $a ]] && p=()
	case $USOCK in
	socat) "$@" | ${p[@]+"${p[@]}"} socat -t 5 - "UNIX-CONNECT:$a" ;;
	nc) "$@" | ${p[@]+"${p[@]}"} nc -U "$a" ;;
	*) return 127 ;;
	esac
}

# A FastCGI request by hand, so php-fpm's own status page needs no web server.
fcgi_rec() { # type length
	local a b
	printf -v a '%03o' $(($2 / 256))
	printf -v b '%03o' $(($2 % 256))
	printf "\\001\\00$1\\000\\001\\$a\\$b\\000\\000"
}
fcgi_req() { # path
	local n=0 a b
	local -a p=(SCRIPT_NAME "$1" SCRIPT_FILENAME "$1" REQUEST_METHOD GET QUERY_STRING "")
	fcgi_rec 1 8
	printf '\000\001\000\000\000\000\000\000'
	for a in "${p[@]}"; do n=$((n + 1 + ${#a})); done
	fcgi_rec 4 "$n"
	set -- "${p[@]}"
	while (($#)); do
		printf -v a '%03o' ${#1}
		printf -v b '%03o' ${#2}
		printf "\\$a\\$b%s%s" "$1" "$2"
		shift 2
	done
	fcgi_rec 4 0
	fcgi_rec 5 0
}
fpm_ask() { sock_talk "$1" fcgi_req "$2" | LC_ALL=C tr '\000-\011\013-\037\200-\377' '\n'; } # address path

# --- Background scan ------------------------------------------------------------------
# Scan lines are those of lib/rows.sh. The kind is "<proxy>:<kind>"; EXTRA holds the
# named fields of a row, "name=value" split by ¦ (pk writes, xf reads them):
#   0 sites     file at end how off listen names target root tls cert alog elog redir php n err
#   1 backends  be srv addr weight cur max total check since role live
#   2 config    size sum             3 logs  size unit
#   5 php-fpm   ver file at bin conf unit … and the numbers of the status page
pk() { # name value… -> PK
	local v
	PK=""
	while (($# > 1)); do
		v=$2
		[[ $v == *¦* ]] && v=${v//¦/!}
		[[ -n $v ]] && PK+="${PK:+¦}$1=$v"
		shift 2
	done
}
fact() { rw_fact "$1" "${2//[|[:cntrl:]]/!}"; }

find_bin() { # name… -> BIN, the first one on PATH (no fork)
	local n d IFS=:
	BIN=""
	for n; do
		for d in $PATH; do
			[[ -f $SR$d/$n && -x $SR$d/$n ]] && BIN=$d/$n && return 0
		done
	done
	return 1
}

procs() { # -> PROCS "pid ppid name" of the programs this tool knows, one per line
	local l p
	PROCS=""
	if [[ -n $FX ]]; then
		[[ -r $FX/procs ]] && PROCS=$(<"$FX/procs")
		return
	fi
	if on_windows; then
		PROCS=$(MSYS_NO_PATHCONV=1 tasklist.exe /NH /FO CSV 2>/dev/null | tr -d '"\r' | awk -F, 'tolower($1) ~ /^(httpd|caddy|traefik|haproxy|php-cgi)\.exe$/ { sub(/\.exe$/, "", $1); print $2, 0, tolower($1) }')
		return
	fi
	while read -r l; do
		p=${l%% *}
		# A container's program shows here too, but its files are not on this machine.
		if [[ -r /proc/$p/cgroup ]] && [[ $(<"/proc/$p/cgroup") =~ docker|containerd|libpod|kubepods|/lxc ]]; then l+=" box"; fi
		PROCS+="$l"$'\n'
	done < <(if [[ -r /proc/self/stat ]]; then
		cat /proc/[0-9]*/stat 2>/dev/null | awk '{ p = $1; n = $0; sub(/^[^(]*\(/, "", n); sub(/\) .*/, "", n); sub(/^.*\) /, ""); if ($1 != "Z") print p, $2, n }'
	else ps -axo pid=,ppid=,comm= 2>/dev/null | awk '{ sub(/^.*\//, "", $3); print $1, $2, $3 }'; fi |
		awk '$3 ~ /^(apache2|httpd|caddy|haproxy|traefik|php-fpm.*)$/')
}
proc_of() { # name… -> P_PID (the parent), P_PIDS, P_BOX
	local l a b c d n kids=" "
	P_PID="" P_PIDS="" P_BOX=""
	while read -r a b c d; do
		for n; do
			[[ $c == "$n" ]] || continue
			if [[ -n $d ]]; then P_BOX=1 && continue; fi
			kids+="$a "
		done
	done <<<"$PROCS"
	while read -r a b c d; do
		[[ $kids == *" $a "* && $kids != *" $b "* ]] || continue
		P_PID=${P_PID:-$a}
		P_PIDS+="${P_PIDS:+ }$a"
	done <<<"$PROCS"
}
argv_of() { # pid -> AV
	local a
	AV=()
	if [[ -n $FX ]]; then
		[[ -r $FX/argv.$1 ]] && while IFS= read -r a; do AV+=("$a"); done <"$FX/argv.$1"
	elif [[ -r /proc/$1/cmdline ]]; then
		while IFS= read -r -d '' a; do AV+=("$a"); done <"/proc/$1/cmdline"
	elif ! on_windows; then
		read -r -a AV <<<"$(ps -o args= -p "$1" 2>/dev/null)"
	fi
}

user_name() { # uid -> UNAME
	local n u _
	UNAME=""
	[[ -r $SR/etc/passwd ]] && while IFS=: read -r n _ u _; do [[ $u == "$1" || $n == "$1" ]] && UNAME=$n && return; done <"$SR/etc/passwd"
}

svc_of() { # unit… -> U_SVC U_NAME U_ACT U_BOOT
	local id="" ls="" ac="" uf="" l n
	U_SVC=direct U_NAME="" U_ACT="" U_BOOT=""
	if [[ -r $TD/units ]]; then
		while IFS= read -r l || [[ -n $id ]]; do
			case $l in
			Id=*) id=${l#*=} ;;
			LoadState=*) ls=${l#*=} ;;
			ActiveState=*) ac=${l#*=} ;;
			UnitFileState=*) uf=${l#*=} ;;
			"")
				for n; do [[ $id == "$n.service" && $ls == loaded && -z $U_NAME ]] && U_SVC=systemd U_NAME=$n U_ACT=$ac U_BOOT=$uf; done
				id=""
				;;
			esac
		done <"$TD/units"
		[[ -n $U_NAME ]] && return
	fi
	if [[ -z $FX ]] && type -P rc-service >/dev/null 2>&1; then
		for n; do [[ -x /etc/init.d/$n ]] && U_SVC=openrc U_NAME=$n && return; done
	fi
}
brew_of() { # binary formula : installed by Homebrew?
	[[ $1 == */homebrew/* || $1 == */Cellar/* || (${OSTYPE:-} == darwin* && $1 == /usr/local/*) ]] && type -P brew >/dev/null 2>&1 || return 0
	U_SVC=brew U_NAME=$2
}

run_facts() { # proxy unit… : who starts it and does it run (P_* and U_*)
	local b=$1 r=stopped
	shift
	svc_of "$@"
	[[ -n $P_PID || $U_ACT == active || $U_ACT == reloading ]] && r=running
	fact "${b}_run" "$r"
	fact "${b}_pid" "$P_PID"
	fact "${b}_pids" "$P_PIDS"
	fact "${b}_box" "$P_BOX"
	fact "${b}_boot" "$U_BOOT"
	RUNS=$r
	# A program that nobody starts at boot may be off on purpose.
	if [[ $r == running ]]; then
		rw_chk ok "$b-service" "running"
	elif [[ $U_SVC == systemd && $U_BOOT != enabled* ]]; then
		rw_chk ok "$b-service" "not running, and not enabled at boot"
	elif [[ $U_SVC == systemd ]]; then
		rw_chk crit "$b-service" "$b does not run, though it is enabled at boot"
	elif [[ ${OSTYPE:-} == darwin* && $U_SVC == direct ]]; then
		rw_chk ok "$b-service" "not running"
	else rw_chk warn "$b-service" "$b does not run"; fi
}

test_facts() { # proxy capture : what its config test said
	local b=$1 st=ok w=""
	ut_rc "$TD" "$2"
	if ((RCN != 0)); then
		st=failed
		w=$(cat "$TD/$2" "$TD/$2.err" 2>/dev/null | LC_ALL=C awk "$LIB_AWK$WHY_AWK")
		[[ $2 == fpm.t* ]] && w=${w//"$TD/fpm.${2#fpm.t}"/}
		if [[ $w == *[Pp]"ermission denied"* || $w == *"Operation not permitted"* ]]; then st="no access"; fi
		((RCN == 124)) && st="no answer"
		((RCN == 127)) && st=""
	fi
	fact "${b}_test" "$st"
	fact "${b}_msg" "$w"
	case $st in
	ok) rw_chk ok "$b-config" "the config test passes" ;;
	failed) rw_chk crit "$b-config" "the config test fails: $w" ;;
	*) rw_chk unknown "$b-config" "the config test could not run${w:+: $w}" ;;
	esac
}

walk() { # proxy dir start-file… -> FILES, every file the config pulls in (paths of this machine)
	local b=$1 d=$2 f p n=0 had IFS=$'\n'
	local -a cur=() next=()
	shift 2
	FILES=()
	had=$'\n'
	for f; do cur+=("$SR$f"); done
	while ((${#cur[@]} && n++ < 6)); do
		next=()
		for f in "${cur[@]}"; do
			[[ -f $f && $had != *$'\n'"$f"$'\n'* ]] || continue
			had+="$f"$'\n'
			FILES+=("$f")
			can_rd "$f" && next+=("$f")
		done
		cur=()
		((${#next[@]})) || break
		while read -r p; do
			[[ $p == *[\`\$\\]* ]] && continue
			p=$SR$p
			[[ -d $p ]] && p=${p%/}/*
			# shellcheck disable=SC2206
			for f in $p; do [[ -f $f ]] && cur+=("$f"); done
		done < <(conf_awk -v be="$b" -v dir="$d" -v SR="$SR" "$LIB_AWK$INC_AWK" "${next[@]}" 2>/dev/null)
	done
}
conf_file() { # proxy kind path : note it for the CONFIG sheet (printed with its size at the end)
	[[ $'\n'$CF_ALL == *$'\n'"$1|$2|$3"$'\n'* ]] || CF_ALL+="$1|$2|$3"$'\n'
}
log_file() { # proxy kind path
	[[ $3 == /* || $3 == [A-Za-z]:/* ]] || return 0
	[[ $3 == *[\|\$]* || $3 == *"("* || $3 == /dev/* || $3 == /proc/* ]] && return 0
	[[ -e $SR$3 && ! -f $SR$3 ]] && return 0 # images link them to /dev/stdout
	[[ $LG_ALL == *"|$3"$'\n'* ]] || LG_ALL+="$1|$2|$3"$'\n'
}
log_dir() { # proxy dir…
	local b=$1 f k d
	shift
	for d; do
		for f in "$SR$d"/*; do
			[[ -f $f ]] || continue
			case $f in *.gz | *.bz2 | *.xz | *.zst | *.[0-9]) continue ;; esac
			k=access
			[[ ${f##*/} == *err* ]] && k=error
			log_file "$b" "$k" "${f#"$SR"}"
		done
	done
}
log_unit() { [[ $U_SVC == systemd ]] && LG_ALL+="$1|journal|$U_NAME"$'\n'; } # proxy : its messages in the journal

site_row() { # proxy state code file at end off how count listen names target root tls cert alog elog redir php err
	local n=${11} s=${12} x note
	local -a w
	set -f
	# shellcheck disable=SC2206
	w=($n)
	set +f
	x=${w[0]:-${4##*/}}
	x=${x#http://} x=${x#https://}
	x=${x:-${w[0]}}
	[[ $x == -* ]] && x="./$x"
	pk file "$4" at "$5" end "$6" off "$7" how "$8" n "$9" listen "${10}" names "$n" target "$s" root "${13}" tls "${14}" cert "${15}" \
		alog "${16}" elog "${17}" redir "${18}" php "${19}" err "${20:-}" "${@:21}"
	note=${s:-${13}}
	[[ -n ${19} ]] && note="php ${19}"
	[[ -n ${18} ]] && note="redirect ${18}"
	rw_row 0 "$1:site" "${NAME:-$x}" "$4" "$2" "$3" "$PK" "$note"
}

# --- Apache
scan_apache() {
	local f n d="" env="" lay=main site="" k st c how l ports="" i cnt x prov="" stray sole
	local -a en=() all=() z
	local b=$F_apache_bin conf=$F_apache_conf
	d=${conf%/*}
	[[ ${d##*/} == conf && -d $SR${d%/conf}/conf ]] && ROOT=${ROOT:-${d%/conf}}
	ROOT=${ROOT:-$d}
	k=$(conf_awk 'tolower($1) == "serverroot" { gsub(/["\047\r]/, "", $2); print $2; exit }' "$SR$conf" 2>/dev/null)
	[[ $k == /* || $k == [A-Za-z]:* ]] && ROOT=${k%/}
	[[ -r $SR$d/envvars ]] && env=$d/envvars
	walk apache "$ROOT" "$conf"
	# Where a new site goes: a folder the config really includes.
	k=$(conf_awk -v be=apache -v dir="$ROOT" -v SR="$SR" "$LIB_AWK$INC_AWK" ${FILES[@]+"${FILES[@]}"} 2>/dev/null)
	if [[ -d $SR$d/sites-available ]]; then
		lay=link site=$d/sites-available
	else
		while read -r f; do
			case $f in
			*/conf.d/\*.conf | */vhosts.d/\*.conf | */other/\*.conf | */sites/\*.conf | */servers/\*.conf)
				lay=dir site=${f%/*}
				[[ $f != */conf.d/* ]] && break
				;;
			esac
		done <<<"$k"
	fi
	fact apache_dir "$d"
	fact apache_lay "$lay"
	fact apache_site "$site"
	for f in ${FILES[@]+"${FILES[@]}"}; do
		k=include
		f=${f#"$SR"}
		[[ $f == "$conf" ]] && k=main
		case $f in
		*/mods-enabled/* | */conf.modules.d/*) continue ;;
		*/sites-enabled/*)
			for n in "$SR$d"/sites-available/*; do # the link may have another name
				[[ $SR$f -ef $n ]] || continue
				f=${n#"$SR"} k=site
				[[ " ${en[*]:-} " == *" $f "* ]] && continue 2 # a second link to it
				en+=("$f")
				break
			done
			;;
		*) [[ -n $site && ${f%/*} == "$site" ]] && k=site ;;
		esac
		all+=("$SR$f")
		conf_file apache "$k" "$f"
	done
	if [[ $lay == link ]]; then
		for f in "$SR$site"/*; do
			[[ -f $f ]] || continue
			f=${f#"$SR"}
			[[ $'\n'$CF_ALL == *$'\n'"apache|site|$f"$'\n'* ]] && continue
			all+=("$SR$f")
			conf_file apache site "$f"
		done
		for f in "$SR$d"/sites-enabled/*; do
			[[ -L $f && ! -e $f ]] || continue
			f=${f#"$SR"}
			NAME=${f##*/} site_row apache broken r "$f" 0 0 0 dead 0 "" "" "$(readlink "$SR$f" 2>/dev/null)" "" 0 "" "" "" "" "" "the file it links to is gone"
		done
	elif [[ $lay == dir ]]; then
		for f in "$SR$site"/*.conf.disabled; do
			[[ -f $f ]] || continue
			all+=("$f")
			conf_file apache disabled "${f#"$SR"}"
		done
	fi
	[[ -n $env ]] && all=("$SR$env" ${all[@]+"${all[@]}"})
	((${#all[@]})) || return 0
	l=$(conf_awk -v env="$env" -v main="$conf" -v SR="$SR" "$LIB_AWK$APACHE_AWK" "${all[@]}" 2>/dev/null)
	while IFS=$'\034' read -r k f n _; do
		[[ $k == P ]] && ports=$f
		if [[ $k == L ]]; then
			[[ $n == /* || $n == *'$'* ]] || n=$ROOT/$n
			log_file apache "$f" "$n"
		fi
	done <<<"$l"
	fact apache_ports "$ports"
	# Ports that only one file opens: without that file they are closed for all sites.
	while IFS=$'\034' read -r k f n _; do
		[[ $k == O ]] || continue
		if [[ $lay == link && $f == "$site"/* && " ${en[*]:-} " != *" $f "* ]] || [[ $f == *.disabled ]]; then continue; fi
		for x in $n; do prov+="$x|$f"$'\n'; done
	done <<<"$l"
	log_dir apache /var/log/apache2 /var/log/httpd /usr/local/var/log/httpd /opt/homebrew/var/log/httpd
	while IFS=$'\034' read -r -a z; do
		f=${z[1]:-}
		case ${z[0]:-} in
		V)
			st=enabled c=g how=mark
			cnt=0
			while IFS=$'\034' read -r k n _; do [[ $k == V && $n == "$f" ]] && cnt=$((cnt + 1)); done <<<"$l"
			if [[ ${z[15]:-} == server ]]; then
				how=- NAME="${z[6]:-main server}"
			elif [[ $lay == link && $f == "$site"/* ]]; then
				how=link
				[[ " ${en[*]:-} " == *" $f "* ]] || st=disabled c=d
			elif [[ $lay == dir && $f == "$site"/* ]]; then
				how=file
				[[ $f == *.disabled ]] && st=disabled c=d
			fi
			((${z[4]:-0})) && st=disabled c=d how=mark
			stray="" sole=""
			if [[ $'\n'$l == *$'\n'"O"$'\034'"$f"$'\034'* ]]; then
				stray=1
				# conf.d/ssl.conf also says "Listen 8443": only the block goes, not the file.
				[[ $how == file && $st == enabled ]] && how=mark
				while IFS='|' read -r n k; do [[ $k == "$f" && $'\n'${prov/"$n|$f"$'\n'/} != *$'\n'"$n|"* ]] && sole+="${sole:+ }$n"; done <<<"$prov"
			fi
			[[ ${z[5]} == "*" ]] && z[5]=$ports
			site_row apache "$st" "$c" "$f" "${z[2]}" "${z[3]}" "${z[4]}" "$how" "$cnt" "${z[5]}" "${z[6]:-}" "${z[7]:-}" "${z[8]:-}" "${z[9]:-0}" \
				"${z[10]:-}" "${z[11]:-}" "${z[12]:-}" "${z[13]:-}" "${z[14]%%|*}" "" stray "$stray" sole "$sole"
			NAME=""
			;;
		B)
			pk be "$f" srv "${z[2]:-}" addr "${z[3]:-}" check "${z[4]:-}" live 0
			rw_row 1 apache:server "$f/${z[2]:-}" "" config d "$PK" "a member in the config; Apache tells its state only on its balancer-manager page"
			;;
		esac
	done <<<"$l"
}

# --- Caddy
scan_caddy() {
	local conf=$F_caddy_conf l k f n c st how a x up="" cnt
	local -a z
	if [[ -z $conf ]]; then
		[[ -n $F_caddy_bin ]] && fact caddy_why "no Caddyfile found (CADDYFILE=PATH names one)"
		return 0
	fi
	fact caddy_dir "${conf%/*}"
	conf_file caddy main "$conf"
	if [[ $conf == *.json ]]; then
		fact caddy_why "it runs from $conf (JSON): its sites are not read here"
		return 0
	fi
	walk caddy "${conf%/*}" "$conf"
	((${#FILES[@]})) || return 0
	for f in "${FILES[@]}"; do [[ ${f#"$SR"} == "$conf" ]] || conf_file caddy include "${f#"$SR"}"; done
	fact caddy_lay block
	fact caddy_site "$conf"
	# A folder that is imported by pattern takes one file per site.
	while read -r x; do
		[[ $x == */\*.* || $x == */\* ]] || continue
		[[ $x != *[\|]* && -d $SR${x%/*} ]] && fact caddy_lay dir && fact caddy_site "$x" && break
	done < <(conf_awk -v be=caddy -v SR="$SR" "$LIB_AWK$INC_AWK" "${FILES[@]}" 2>/dev/null)
	l=$(conf_awk -v SR="$SR" "$LIB_AWK$CADDY_AWK" "${FILES[@]}" 2>/dev/null)
	if [[ -r $TD/caddy.up ]]; then
		up=$(LC_ALL=C awk "$UT_FLAT_AWK" "$TD/caddy.up" 2>/dev/null | awk -F'\t' '{ i = $1; sub(/\..*/, "", i); if ($1 ~ /\.address$/) a[i] = $2; if ($1 ~ /\.num_requests$/) n[i] = $2; if ($1 ~ /\.fails$/) print a[i], n[i], $2 }')
	fi
	log_dir caddy /var/log/caddy
	while IFS=$'\034' read -r -a z; do
		f=${z[1]:-}
		case ${z[0]:-} in
		L) log_file caddy "$f" "${z[2]:-}" ;;
		V)
			st=enabled c=g how=mark
			((${z[4]:-0})) && st=disabled c=d
			[[ ${z[15]:-} == whole ]] && how=-
			cnt=0
			while IFS=$'\034' read -r k n _; do [[ $k == V && $n == "$f" ]] && cnt=$((cnt + 1)); done <<<"$l"
			# An address of its own when the first one has a port that matters.
			site_row caddy "$st" "$c" "$f" "${z[2]}" "${z[3]}" "${z[4]}" "$how" "$cnt" "${z[5]:-}" "${z[6]:-}" "${z[7]:-}" "${z[8]:-}" "${z[9]:-0}" \
				"${z[10]:-}" "${z[11]:-}" "" "${z[13]:-}" "${z[14]:-}"
			;;
		B)
			a=${z[2]#http://} a=${a#https://} st=config c=d x="" n=""
			while read -r k x n; do [[ $k == "$a" ]] && break; k="" x="" n=""; done <<<"$up"
			if [[ -n $n ]]; then
				st="in use" c=g
				((n)) && st=failing c=y && rw_chk warn "caddy-backend" "$a failed $n times lately"
			fi
			pk be "$f" srv "${z[2]}" addr "${z[2]}" cur "$x" check "${n:+$n failed lately}" live "$([[ -n $n ]] && echo 1 || echo 0)"
			rw_row 1 caddy:server "${f%% *}/${z[2]}" "" "$st" "$c" "$PK" "${n:+$x requests now, $n failures lately}"
			;;
		esac
	done <<<"$l"
}

# --- HAProxy
hap_print() { printf '%s\n' "$1"; }
scan_haproxy() {
	local l s="" sline=() a f st c how k w x live=0 n cnt be tot bes=""
	local -a z
	fact haproxy_dir "${F_haproxy_conf%/*}"
	fact haproxy_site "$F_haproxy_conf"
	fact haproxy_lay block
	((${#HFILES[@]})) || return 0
	for f in "${HFILES[@]}"; do
		k=include
		[[ ${f#"$SR"} == "$F_haproxy_conf" ]] && k=main
		conf_file haproxy "$k" "${f#"$SR"}"
	done
	l=$HAP_L
	[[ -s $TD/stat ]] && s=$(LC_ALL=C awk "$LIB_AWK$STAT_AWK" "$TD/stat" 2>/dev/null)
	if [[ -n $s ]]; then live=1; elif [[ $RUNS == running ]]; then
		if [[ -z $F_haproxy_sock ]] && ! can_rd "${HFILES[0]}"; then
			x="its config can only be read by root (S)"
		elif [[ -z $F_haproxy_sock ]]; then
			x="no \"stats socket\" in the global section: no live state"
		elif [[ $F_haproxy_sock == /* && -z $USOCK ]]; then
			x="its socket needs socat or nc with -U (Debian: apt install socat)"
		else x="its socket gives no answer${PRIV_NOTE}"; fi
		fact haproxy_why "$x"
	else fact haproxy_why "HAProxy does not run: the servers of its config"; fi
	log_file haproxy log /var/log/haproxy.log
	[[ -e $SR/var/log/haproxy.log ]] || LG_ALL=${LG_ALL/"haproxy|log|/var/log/haproxy.log"$'\n'/}
	while IFS=$'\034' read -r -a z; do
		[[ ${z[0]:-} == V ]] || continue
		f=${z[1]} st=enabled c=g how=word
		((${z[4]:-0})) && st=disabled c=d
		cnt=0
		while IFS=$'\034' read -r k n _; do [[ $k == V && $n == "$f" ]] && cnt=$((cnt + 1)); done <<<"$l"
		NAME=${z[6]} site_row haproxy "$st" "$c" "$f" "${z[2]}" "${z[3]}" "${z[4]}" "$how" "$cnt" "${z[5]:-}" "${z[14]:-}" "${z[7]:-}" "" "${z[9]:-0}" \
			"${z[10]:-}" "" "" "${z[13]:-}" "" "" kind "${z[15]:-}"
	done <<<"$l"
	NAME=""
	((live)) || while IFS=$'\034' read -r -a z; do
		[[ ${z[0]:-} == B ]] || continue
		x=active
		[[ " ${z[4]:-} " == *" backup "* ]] && x=backup
		pk be "${z[1]}" srv "${z[2]}" addr "${z[3]}" weight "${z[7]:-1}" check "$([[ " ${z[4]:-} " == *" check "* ]] || echo "no check")" role "$x" live 0
		rw_row 1 haproxy:server "${z[1]}/${z[2]}" "" config d "$PK" ""
	done <<<"$l"
	((live)) || return 0
	while IFS=$'\034' read -r k be n st a w x cnt tot c f how; do
		[[ $k == H && $n != FRONTEND ]] || continue
		if [[ $n == BACKEND ]]; then
			# A backend nobody can use answers 503; one without servers (stats) is no backend.
			[[ " $bes " == *" $be "* ]] || continue
			if [[ $st == UP* ]]; then rw_chk ok "haproxy-$be" "up"; else rw_chk crit "haproxy-$be" "no server of the backend $be is ready"; fi
			continue
		fi
		bes+=" $be"
		k=d
		case $st in
		UP | "UP "* | OPEN) k=g ;;
		"no check") k=g ;;
		DOWN*) k=r && rw_chk warn "haproxy-$be/$n" "$st${c:+: $c}" ;;
		NOLB* | DRAIN* | MAINT*) k=y ;;
		esac
		[[ $k == r ]] || rw_chk ok "haproxy-$be/$n" "$st"
		pk be "$be" srv "$n" addr "$a" weight "$w" cur "$x" max "$cnt" total "$tot" check "$c" since "$f" role "$how" live 1
		rw_row 1 haproxy:server "$be/$n" "" "$st" "$k" "$PK" "$c"
	done <<<"$s"
}

# --- Traefik
flag_lines() { # the options of its command line, as Q lines
	local a k v i
	for ((i = 1; i < ${#AV[@]}; i++)); do
		a=${AV[i]}
		[[ $a == --*.* || $a == --*=* ]] || continue
		a=${a#--} k=${a%%=*} v=true
		[[ $a == *=* ]] && v=${a#*=}
		printf 'Q\034(command line)\0340\034%s\034%s\n' "$k" "${v//[[:cntrl:]]/ }"
	done
}
traefik_static() { # -> T_DIR (or a file), T_API, the logs
	local p v ap="" on=0 eps="" t
	T_DIR="" T_API=""
	T_STAT=$({
		[[ -n $F_traefik_conf ]] && can_rd "$SR$F_traefik_conf" && conf_awk -v SR="$SR" "$LIB_AWK$FLAT_AWK" "$SR$F_traefik_conf" 2>/dev/null
		flag_lines
	} | LC_ALL=C awk -F'\034' -v OFS='\034' '{ print tolower($4), $4, $5 }')
	while IFS=$'\034' read -r t p v; do
		case $t in
		providers.file.directory | providers.file.filename) T_DIR=$v ;;
		api.insecure) [[ $v == true ]] && on=1 ;;
		entrypoints.traefik.address) ap=$v ;;
		log.filepath) log_file traefik log "$v" ;;
		accesslog.filepath) log_file traefik access "$v" ;;
		esac
		[[ $t == entrypoints.*.address ]] && p=${p#*.} p=${p//%2E/.} && eps+="${eps:+ }${p%.*}=${v##*:}"
	done <<<"$T_STAT"
	[[ $T_DIR == /* || -z $T_DIR || -z $F_traefik_conf ]] || T_DIR=${F_traefik_conf%/*}/$T_DIR
	T_EPS=$eps
	((on)) && T_API=8080
	((on)) && [[ -n $ap ]] && T_API=${ap##*:}
	v=${TRAEFIK_API:-}
	if [[ -n $v ]]; then
		case ${v%:*} in 127.* | localhost | "$v" | "[::1]") T_API=${v##*:} ;; *) T_API="" T_WHY="TRAEFIK_API must be a port of this machine" ;; esac
	elif ((!on)); then T_WHY="its API is not open on this machine (api.insecure is off): the state comes from the files. TRAEFIK_API=127.0.0.1:PORT when it is"; fi
	port_ok "${T_API:-0}" || T_API=""
}
scan_traefik() {
	local f k l st c x lay="" how q="" note api=0
	local -a dyn=() z
	fact traefik_dir "${F_traefik_conf%/*}"
	[[ -n $F_traefik_conf ]] && conf_file traefik main "$F_traefik_conf"
	if [[ -n $T_DIR && -d $SR$T_DIR ]]; then
		lay=dir
		for f in "$SR$T_DIR"/*; do
			case $f in
			*.yml | *.yaml | *.toml) k=include ;;
			*.yml.disabled | *.yaml.disabled | *.toml.disabled) k=disabled ;;
			*) continue ;;
			esac
			[[ -f $f ]] || continue
			dyn+=("$f")
			conf_file traefik "$k" "${f#"$SR"}"
		done
	elif [[ -n $T_DIR && -f $SR$T_DIR ]]; then
		lay=block
		dyn=("$SR$T_DIR")
		conf_file traefik include "$T_DIR"
	fi
	fact traefik_lay "$lay"
	fact traefik_site "$T_DIR"
	l=$({
		((${#dyn[@]})) && conf_awk -v SR="$SR" "$LIB_AWK$FLAT_AWK" "${dyn[@]}" 2>/dev/null
		for x in R:tr.routers S:tr.services E:tr.eps; do
			[[ -s $TD/${x#*:} ]] && LC_ALL=C awk "$UT_FLAT_AWK" "$TD/${x#*:}" | awk -v t="${x%%:*}" '{ print t "\t" $0 }'
		done
	} 2>/dev/null)
	[[ -s $TD/tr.routers ]] && api=1
	if ((!api)); then
		[[ -n $T_API && $RUNS == running ]] && T_WHY="its API on port $T_API gives no answer: the state comes from the files"
		[[ $RUNS != running ]] && T_WHY="Traefik does not run: the state comes from the files"
	else T_WHY=""; fi
	fact traefik_why "$T_WHY"
	fact traefik_api "$( ((api)) && echo "$T_API")"
	l=$(printf '%s\n' "$l" | LC_ALL=C awk "$LIB_AWK$TRAEFIK_AWK")
	while IFS=$'\034' read -r k f x; do [[ $k == E && " $T_EPS " != *" $f="* ]] && T_EPS+="${T_EPS:+ }$f=${x##*:}"; done <<<"$l"
	fact traefik_eps "$T_EPS"
	while IFS=$'\034' read -r -a z; do
		case ${z[0]:-} in
		T)
			f=${z[1]} st=enabled c=g how=- note=""
			case ${z[8]} in
			enabled) ;;
			warning) st=warning c=y && rw_chk warn "traefik-${z[3]}" "${z[9]:-has a warning}" ;;
			disabled) st=error c=r && rw_chk crit "traefik-${z[3]}" "${z[9]:-Traefik refuses it}" ;;
			"not loaded") st="not loaded" c=y ;;
			*) st="in a file" c=d ;;
			esac
			[[ $lay == dir && $f == "$T_DIR"/* ]] && how=file
			[[ $f == *.disabled ]] && st=disabled c=d
			[[ $c == g ]] && rw_chk ok "traefik-${z[3]}" "enabled"
			x=""
			for k in ${z[6]:-}; do
				[[ " $T_EPS " == *" $k="* ]] && k=${T_EPS#*"$k="} && k=${k%% *}
				x+="${x:+ }$k"
			done
			NAME=${z[3]%@file} site_row traefik "$st" "$c" "$f" "${z[2]}" 0 0 "$how" "${z[11]:-0}" "$x" "$(rule_hosts "${z[4]}")" "${z[5]:-}" "" "${z[7]:-0}" \
				"" "" "" "" "" "${z[9]:-}" rule "${z[4]:-}" provider "${z[10]:-}" ep "${z[6]:-}"
			NAME=""
			;;
		B)
			st=${z[3]} c=d
			case $st in UP) c=g ;; DOWN) c=r && rw_chk warn "traefik-${z[1]}/${z[2]}" "DOWN" ;; "no check") c=g ;; file) st="in a file" ;; esac
			pk be "${z[1]}" srv "${z[2]}" addr "${z[2]}" live "$api" role "${z[4]:-}"
			rw_row 1 traefik:server "${z[1]%@file}/${z[2]}" "" "$st" "$c" "$PK" ""
			;;
		esac
	done <<<"$l"
}
rule_hosts() { # a router rule : the host names in it (fork-free inside)
	local r=$1 o="" h re='Host[A-Za-z]*\(([^)]*)\)(.*)'
	while [[ $r =~ $re ]]; do
		h=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]}
		h=${h//[\`\",]/ }
		for h in $h; do o+="${o:+ }$h"; done
	done
	printf '%s' "$o"
}

# --- php-fpm
FPM_KEYS="user group listen pm pm.max_children pm.start_servers pm.min_spare_servers pm.max_spare_servers pm.max_requests pm.process_idle_timeout pm.status_path slowlog request_slowlog_timeout access.log"
fpm_find() { # -> FV FC FB FU: version, main file, binary, units of every php-fpm here
	local f v b u IFS=$' \t\n'
	FV=() FC=() FB=() FU=()
	for f in "$SR"/etc/php/*/fpm/php-fpm.conf "$SR"/etc/php-fpm.conf "$SR"/etc/php[0-9]*/php-fpm.conf "$SR"/etc/php[0-9]*/fpm/php-fpm.conf \
		"$SR"/etc/opt/remi/php*/php-fpm.conf "$SR"/usr/local/etc/php-fpm.conf "$SR"/usr/local/etc/php/*/php-fpm.conf "$SR"/opt/homebrew/etc/php/*/php-fpm.conf; do
		[[ -f $f ]] || continue
		f=${f#"$SR"} v="" b=php-fpm u=php-fpm
		case $f in
		/etc/php/*/fpm/*) v=${f#/etc/php/} v=${v%%/*} b=php-fpm$v u=php$v-fpm ;;
		/etc/opt/remi/*) v=${f#/etc/opt/remi/php} v=${v%%/*} b=/opt/remi/php$v/root/usr/sbin/php-fpm u=php$v-php-fpm ;;
		*/etc/php/*) v=${f#*/etc/php/} v=${v%%/*} b=${f%%/etc/*}/opt/php@$v/sbin/php-fpm u=php@$v ;;
		/etc/php[0-9]*) v=${f#/etc/php} v=${v%%/*} b=php-fpm$v u=php-fpm$v ;;
		esac
		if [[ $b == */* ]]; then BIN=$b; else find_bin "$b" php-fpm; fi
		[[ -x $SR$BIN ]] || BIN=""
		FV+=("$v") FC+=("$f") FB+=("$BIN") FU+=("$u")
	done
}
fpm_read() { # i : the pools of one php-fpm -> FPL (F lines)
	local -a w=()
	local f d=${FC[$1]%/*} p IFS=$'\n'
	w=("$SR${FC[$1]}")
	while read -r p; do
		[[ $p == *[\`\$\\]* ]] && continue
		[[ $p == /* ]] || p=${d%/etc*}/$p
		# shellcheck disable=SC2231
		for f in $SR$p; do [[ -f $f ]] && w+=("$f"); done
	done < <(awk '/^[ \t]*include[ \t]*=/ { sub(/^[^=]*=[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print }' "$SR${FC[$1]}" 2>/dev/null)
	FPF=("${w[@]}")
	FPL=$(conf_awk -v SR="$SR" "$LIB_AWK$FPM_AWK" "${w[@]}" 2>/dev/null)
}
scan_fpm() { # i
	local i=$1 k f n sec key v x pools=0 cur="" c note st code pid="" run=stopped a b
	local -a kv=()
	fpm_read "$i"
	for f in "${FPF[@]}"; do conf_file fpm "$([[ $f == "$SR${FC[$i]}" ]] && echo main || echo pool)" "${f#"$SR"}"; done
	while read -r a b k x; do
		[[ $k == php-fpm* && -z $x ]] || continue
		argv_of "$a"
		[[ "${AV[*]:-}" == *"master process (${FC[$i]})"* ]] && pid=$a
	done <<<"$PROCS"
	svc_of "${FU[$i]}"
	brew_of "${FB[$i]}" "${FU[$i]}"
	[[ -n $pid || $U_ACT == active ]] && run=running
	x="fpm${FV[$i]}"
	test_facts "$x" "fpm.t$i" >"$TD/ft$i"
	st="" n=""
	while IFS='|' read -r k a b _; do [[ $k == F && $a == *_test ]] && st=$b; [[ $k == F && $a == *_msg ]] && n=$b; done <"$TD/ft$i"
	grep '^C' "$TD/ft$i"
	pk ver "${FV[$i]}" conf "${FC[$i]}" bin "${FB[$i]}" svc "$U_SVC" unit "$U_NAME" boot "$U_BOOT" pid "$pid" run "$run" test "$st" msg "$n"
	code=d
	[[ $run == running ]] && code=g
	[[ $st == failed ]] && code=r
	rw_row 5 fpm:master "php-fpm ${FV[$i]}" "${FC[$i]}" "$run" "$code" "$PK" "$([[ $st == failed ]] && echo "config test: $n" || echo "${FC[$i]}")"
	if [[ $run == running ]]; then rw_chk ok "$x-service" running; elif [[ $U_SVC == systemd && $U_BOOT == enabled* ]]; then rw_chk crit "$x-service" "php-fpm ${FV[$i]} does not run, though it is enabled at boot"; fi
	[[ $U_SVC == systemd ]] && LG_ALL+="fpm|journal|$U_NAME"$'\n'
	flush() {
		[[ -n $cur ]] || return 0
		local st="status off" code=d note="" act="" tot="" mx="" on="" y
		get() { # key -> V
			local q
			V=""
			for q in ${kv[@]+"${kv[@]}"}; do [[ $q == "$1="* ]] && V=${q#*=}; done
			return 0
		}
		pk ver "${FV[$i]}" file "$f" at "$n" pool "$cur"
		y=$PK
		for key in $FPM_KEYS; do
			get "$key"
			pk "$key" "$V"
			[[ -n $PK ]] && y+="¦$PK"
			[[ $key == slowlog && -n $V ]] && log_file fpm slow "$V"
			[[ $key == access.log && -n $V ]] && log_file fpm access "$V"
			[[ $key == pm.max_children ]] && mx=$V
			[[ $key == pm.status_path && -n $V ]] && st="no answer"
		done
		get pm && note=$V
		get listen && note+=" · $V" on=$V
		if [[ -s $TD/pool.$i.$cur ]] && grep -q '^accepted conn:' "$TD/pool.$i.$cur"; then
			while IFS=: read -r key V; do
				V=${V#"${V%%[![:space:]]*}"}
				key=${key// /_}
				case $key in
				active_processes) act=$V ;;
				total_processes) tot=$V ;;
				max_children_reached) [[ $V =~ ^[0-9]+$ ]] && ((V > 0)) && rw_chk warn "$x-$cur" "pm.max_children was reached $V times: requests had to wait" && st=full ;;
				listen_queue) [[ $V =~ ^[0-9]+$ ]] && ((V > 0)) && rw_chk warn "$x-$cur" "$V requests wait for a free child" ;;
				esac
				case $key in accepted_conn | *listen_queue | *_processes | max_children_reached | slow_requests) pk "$key" "$V" && y+="¦$PK" ;; esac
			done <"$TD/pool.$i.$cur"
			code=g
			if [[ $st == full ]]; then code=y; fi
			st="$act of ${mx:-?} busy"
			[[ -n $mx && $act == "$mx" ]] && code=r
			rw_chk ok "$x-$cur" "$st"
		elif [[ $st == "no answer" && $run == running ]]; then
			code=y
			[[ -n $USOCK || $on != /* ]] || note+=" · the status needs socat or nc -U"
		elif [[ $st == "no answer" ]]; then st=stopped; fi
		rw_row 5 fpm:pool "$cur${FV[$i]:+ (${FV[$i]})}" "$f" "$st" "$code" "$y" "$note"
	}
	while IFS=$'\034' read -r k a b sec key v; do
		[[ $k == F ]] || continue
		if [[ $sec == global || -z $sec ]]; then
			[[ $key == error_log ]] && log_file fpm error "$v"
			continue
		fi
		if [[ $sec != "$cur" ]]; then
			flush
			cur=$sec f=$a n=$b kv=()
		fi
		[[ -n $key ]] && kv+=("$key=$v")
	done <<<"$FPL"
	flush
}

scan_fpm_copy() { # i : its config under $TD/fpm.i, with no log to open (php-fpm -t creates them, as root)
	local f d=$TD/fpm.$1
	for f in "${FPF[@]}"; do
		mkdir -p "$d${f%/*}" || return 1
		conf_awk -v d="$d" -v main="$SR${FC[$1]}" -v base="${FC[$1]%/etc*}" '
			/^[ \t]*(slowlog|request_slowlog_timeout|access\.log|error_log)[ \t]*=/ { print ";"; next }
			/^[ \t]*include[ \t]*=/ { v = $0; sub(/^[^=]*=[ \t]*/, "", v); if (v !~ /^\//) v = base "/" v; print "include=" d v; next }
			{ print }
			END { if (FILENAME == main) print "[global]\nerror_log = /dev/null" }' "$f" >"$d$f" 2>/dev/null
	done
}
test_quiet() { # what apache2ctl does before a test, without the folders it makes: envvars program args…
	# shellcheck disable=SC2016
	${PRIV[@]+"${PRIV[@]}"} sh -c '. "$1"; [ -d "$APACHE_RUN_DIR" ] || export APACHE_RUN_DIR="$2" APACHE_LOCK_DIR="$2" APACHE_PID_FILE="$2/pid"; shift 2; exec "$@"' sh "$1" "$TD" "${@:2}"
}

scan_job() { # -> scan lines on stdout ; it creates nothing outside its own folder
	exec </dev/null # nothing here may wait for input
	local TD b f n i a x x2 v CF_ALL="" LG_ALL="" RUNS="" ROOT="" T_DIR T_API T_WHY="" T_STAT T_EPS HAP_L="" NAME="" PRIV_NOTE="" avail="" u a2="" c
	local -a FV FC FB FU FPF AV=() FILES=() HF=() HFILES=() w=()
	local FPL PROCS P_PID P_PIDS P_BOX U_SVC U_NAME U_ACT U_BOOT BIN
	prog_total 3
	if [[ -n $FX ]]; then TD=$(mktemp -d "${TMPDIR:-/tmp}/toolbox-proxy.XXXXXX") && cp "$FX"/* "$TD/" 2>/dev/null; else
		TD=$(mktemp -d "${TMPDIR:-/tmp}/toolbox-proxy.XXXXXX") || return 1
	fi
	# shellcheck disable=SC2064
	trap "rm -rf '$TD'" EXIT
	PATH=$PATH:/usr/sbin:/sbin:/usr/local/sbin:/usr/local/bin:/usr/local/apache2/bin:/opt/homebrew/bin:/opt/homebrew/sbin
	on_windows && PATH=$PATH:/c/Apache24/bin:/c/xampp/apache/bin:/c/caddy:/c/traefik
	if [[ -z $FX && ${EUID:-1} != 0 ]] && ! on_windows; then
		if sudo -n true 2>/dev/null; then PRIV=(sudo -n); else PRIV_NOTE=" (it may need root: S)"; fi
	fi
	usock_find
	[[ -n $FX ]] && USOCK=socat
	rw_fact usock "$USOCK"
	rw_fact root "$([[ -n $PRIV_NOTE ]] && echo no || echo yes)"
	procs

	# What is here: the program, else at least its config.
	for b in $PROXIES; do
		case $b in
		apache)
			find_bin apache2ctl httpd apachectl httpd.exe # RHEL's apachectl only calls systemctl
			f=${APACHE_CONF:-}
			for n in /etc/apache2/apache2.conf /etc/apache2/httpd.conf /etc/httpd/conf/httpd.conf /usr/local/apache2/conf/httpd.conf /opt/homebrew/etc/httpd/httpd.conf \
				/usr/local/etc/httpd/httpd.conf /usr/local/etc/apache24/httpd.conf /c/Apache24/conf/httpd.conf /c/xampp/apache/conf/httpd.conf; do [[ -z $f && -f $SR$n ]] && f=$n; done
			# busybox has a httpd of its own.
			[[ ${BIN##*/} == httpd && -z $f ]] && BIN=""
			proc_of apache2 httpd
			;;
		caddy)
			find_bin caddy
			f=${CADDYFILE:-}
			proc_of caddy
			if [[ -z $f && -n $P_PID ]]; then
				argv_of "$P_PID"
				for ((i = 1; i < ${#AV[@]}; i++)); do case ${AV[i]} in --config | -c) f=${AV[i + 1]:-} ;; --config=*) f=${AV[i]#*=} ;; esac; done
				[[ $f == /* ]] || f=""
			fi
			for n in /etc/caddy/Caddyfile /usr/local/etc/Caddyfile /opt/homebrew/etc/Caddyfile /usr/local/etc/caddy/Caddyfile /c/caddy/Caddyfile; do [[ -z $f && -f $SR$n ]] && f=$n; done
			;;
		haproxy)
			find_bin haproxy
			HF=()
			proc_of haproxy
			if [[ -n ${HAPROXY_CFG:-} ]]; then
				HF=("$HAPROXY_CFG")
			elif [[ -n $P_PID ]]; then
				argv_of "$P_PID"
				for ((i = 1; i < ${#AV[@]}; i++)); do
					if [[ ${AV[i]} == -f ]]; then
						for ((i++; i < ${#AV[@]}; i++)); do
							[[ ${AV[i]} == -* ]] && i=$((i - 1)) && break
							[[ ${AV[i]} == /* ]] && HF+=("${AV[i]}")
						done
					fi
				done
			fi
			for n in /etc/haproxy/haproxy.cfg /usr/local/etc/haproxy/haproxy.cfg /usr/local/etc/haproxy.cfg /opt/homebrew/etc/haproxy.cfg /usr/local/etc/haproxy.conf; do
				((${#HF[@]} == 0)) && [[ -f $SR$n ]] && HF=("$n")
			done
			f=${HF[0]:-}
			;;
		traefik)
			find_bin traefik
			f=${TRAEFIK_CONF:-}
			proc_of traefik
			AV=()
			if [[ -n $P_PID ]]; then
				argv_of "$P_PID"
				for ((i = 1; i < ${#AV[@]}; i++)); do
					case ${AV[i]} in --[cC]onfig[fF]ile=*) [[ -n $f ]] || f=${AV[i]#*=} ;; --[cC]onfig[fF]ile) [[ -n $f ]] || f=${AV[i + 1]:-} ;; esac
				done
				[[ $f == /* ]] || f=""
			fi
			for n in /etc/traefik/traefik.yml /etc/traefik/traefik.yaml /etc/traefik/traefik.toml "${HOME:-/root}/.config/traefik.yml" /opt/homebrew/etc/traefik/traefik.toml /usr/local/etc/traefik/traefik.toml; do [[ -z $f && -f $SR$n ]] && f=$n; done
			;;
		esac
		printf -v "F_${b}_bin" '%s' "$BIN"
		printf -v "F_${b}_conf" '%s' "$f"
		if [[ -z $BIN && ! -e $SR$f || -z $BIN$f ]]; then
			fact "${b}_box" "$P_BOX"
			# Traefik in a container still answers on its API.
			[[ $b == traefik && -n ${TRAEFIK_API:-} ]] || continue
		fi
		avail+="${avail:+ }$b"
	done
	rw_fact avail "$avail"
	fpm_find

	# Everything that starts a program or asks a socket, at the same time.
	if [[ -z $FX && -d /run/systemd/system ]]; then
		cap units systemctl show -p Id,LoadState,ActiveState,UnitFileState apache2 httpd caddy haproxy traefik ${FU[@]+"${FU[@]}"}
	fi
	T_API=""
	for b in $avail; do
		x=F_${b}_bin
		x=${!x}
		x2=F_${b}_conf
		x2=${!x2}
		case $b in
		apache)
			[[ -n $x ]] || continue
			v=$x
			for n in httpd; do [[ -x ${x%/*}/$n ]] && v=${x%/*}/$n; done
			w=("$x" configtest)
			[[ ${x##*/} == httpd* ]] && w=("$x" -t)
			[[ -n ${APACHE_CONF:-} ]] && w=("$x" -t -f "$APACHE_CONF")
			if [[ ${x##*/} == apache2ctl && -x ${x%/*}/apache2 && -r ${x2%/*}/envvars ]]; then
				cap apache.v test_quiet "${x2%/*}/envvars" "${x%/*}/apache2" -V
				cap apache.t test_quiet "${x2%/*}/envvars" "${x%/*}/apache2" -t ${APACHE_CONF:+-f "$APACHE_CONF"}
			else
				cap apache.v "$v" -V
				cap apache.t ${PRIV[@]+"${PRIV[@]}"} "${w[@]}"
			fi
			;;
		caddy)
			if [[ -n $x ]]; then
				# Its certificate library makes ~/.step at every start.
				cap caddy.v env STEPPATH="$TD/step" "$x" version
				# "adapt" reads and does nothing else; "validate" as root would create the log files.
				[[ -z $x2 || $x2 == *.json ]] || cap caddy.t ${PRIV[@]+"${PRIV[@]}"} env STEPPATH="$TD/step" "$x" adapt --config "$x2" --adapter caddyfile
			fi
			a=""
			[[ -z $x2 ]] || a=$(conf_awk '$1 == "admin" { print $2; exit }' "$SR$x2" 2>/dev/null)
			a=${a:-localhost:2019}
			F_caddy_api=""
			case ${a%:*} in localhost | 127.* | "[::1]" | "") F_caddy_api=${a##*:} ;; esac
			if port_ok "${F_caddy_api:-0}"; then
				cap caddy.up http_get "$F_caddy_api" /reverse_proxy/upstreams
				fact caddy_api "$F_caddy_api"
			else fact caddy_why "its admin address ($a) is not a port of this machine: no live state"; fi
			;;
		haproxy)
			[[ -n $x ]] && cap haproxy.v "$x" -v
			FILES=()
			w=()
			for f in ${HF[@]+"${HF[@]}"}; do
				w+=(-f "$f")
				if [[ -d $SR$f ]]; then for n in "$SR$f"/*.cfg; do [[ -f $n ]] && FILES+=("$n"); done; else FILES+=("$SR$f"); fi
			done
			fact haproxy_files "$(IFS=¦ && printf '%s' "${HF[*]:-}")"
			HFILES=(${FILES[@]+"${FILES[@]}"})
			[[ -n $x ]] && ((${#w[@]})) && cap haproxy.t ${PRIV[@]+"${PRIV[@]}"} "$x" -c "${w[@]}"
			((${#FILES[@]})) && HAP_L=$(conf_awk -v SR="$SR" "$LIB_AWK$HAPROXY_AWK" "${FILES[@]}" 2>/dev/null)
			F_haproxy_sock="" n=""
			while IFS=$'\034' read -r a f v x2 _; do
				[[ $a == K && $f == sock ]] || continue
				v=${v#unix@}
				case $v in
				/*) ;;
				*@*) v=${v#*@} ;;
				esac
				case $v in /* | 127.*:* | localhost:* | '*':* | :* | '[::1]':*) ;; *) continue ;; esac
				[[ -z $F_haproxy_sock || ($x2 == admin && $n != admin) ]] && F_haproxy_sock=$v n=$x2
			done <<<"$HAP_L"
			fact haproxy_sock "$F_haproxy_sock"
			fact haproxy_adm "$n"
			[[ -n $F_haproxy_sock ]] && cap stat sock_talk "$F_haproxy_sock" hap_print "show stat"
			;;
		traefik)
			[[ -n $x ]] && cap traefik.v "$x" version
			proc_of traefik
			AV=()
			[[ -n $P_PID ]] && argv_of "$P_PID"
			traefik_static
			if [[ -n $T_API ]]; then
				cap tr.routers http_get "$T_API" "/api/http/routers?per_page=1000"
				cap tr.services http_get "$T_API" "/api/http/services?per_page=1000"
				cap tr.eps http_get "$T_API" /api/entrypoints
			fi
			;;
		esac
	done
	for ((i = 0; i < ${#FC[@]}; i++)); do
		fpm_read "$i"
		[[ -n ${FB[$i]} && -z $FX ]] && scan_fpm_copy "$i" && cap "fpm.t$i" ${PRIV[@]+"${PRIV[@]}"} "${FB[$i]}" -t -y "$TD/fpm.$i${FC[$i]}"
		x="" x2=""
		while IFS=$'\034' read -r a f n v b u; do
			[[ $a == F ]] || continue
			[[ $v != "$a2" ]] && a2=$v x="" x2=""
			[[ $b == listen ]] && x=$u
			[[ $b == pm.status_path ]] && x2=$u
			if [[ -n $x && $x2 == /* && $v =~ ^[A-Za-z0-9_.-]+$ ]]; then
				[[ $x =~ ^[0-9]+$ ]] && x=127.0.0.1:$x
				case $x in /* | 127.*:* | localhost:* | '[::]':*) cap "pool.$i.$v" fpm_ask "$x" "$x2" ;; esac
				x2=""
			fi
		done <<<"$FPL"
	done
	prog_step
	wait
	prog_step

	for b in $avail; do
		x=F_${b}_bin
		x=${!x}
		x2=F_${b}_conf
		x2=${!x2}
		ROOT=""
		v=""
		case $b in
		apache)
			while IFS= read -r a; do
				case $a in
				"Server version:"*) v=${a#*Apache/} v=${v%% *} ;;
				*HTTPD_ROOT=*) ROOT=${a#*=\"} ROOT=${ROOT%\"*} ;;
				*SERVER_CONFIG_FILE=*) a=${a#*=\"} a=${a%\"*} && [[ -z ${APACHE_CONF:-} ]] && F_apache_conf=$a ;;
				esac
			done < <(cat "$TD/apache.v" 2>/dev/null)
			F_apache_conf=${F_apache_conf//\\//}
			[[ $F_apache_conf == /* || $F_apache_conf == [A-Za-z]:* ]] || F_apache_conf=$ROOT/$F_apache_conf
			x2=$F_apache_conf
			proc_of apache2 httpd
			;;
		caddy) read -r v _ < <(cat "$TD/caddy.v" 2>/dev/null) && v=${v#v} ;;
		haproxy) while read -r a n a f _; do [[ $n == version ]] && v=$a; done < <(head -1 "$TD/haproxy.v" 2>/dev/null) ;;
		traefik) while read -r a f; do [[ $a == Version: ]] && v=$f; done < <(cat "$TD/traefik.v" 2>/dev/null) ;;
		esac
		[[ $b == apache ]] || proc_of "$b"
		fact "${b}_ver" "$v"
		fact "${b}_bin" "$x"
		fact "${b}_conf" "$x2"
		run_facts "$b" "$b" $([[ $b == apache ]] && echo "apache2 httpd")
		n=$b
		[[ $b == apache ]] && n=httpd
		brew_of "$x" "$n"
		fact "${b}_svc" "$U_SVC"
		fact "${b}_unit" "$U_NAME"
		n=""
		if [[ -n $P_PID && -r /proc/$P_PID/status && -z $FX ]]; then while read -r a n _; do [[ $a == Uid: ]] && break; done <"/proc/$P_PID/status"; fi
		[[ $b == caddy ]] && user_name "${n:-caddy}" && fact caddy_user "$UNAME"
		if [[ $b == traefik ]]; then
			:
		elif [[ -n $x && -z $x2 ]]; then
			rw_chk unknown "$b-config" "no config file found"
		elif [[ -n $x ]]; then
			test_facts "$b" "$b.t"
		else rw_chk unknown "$b-config" "no $b program found: only its files can be read"; fi
		log_unit "$b"
		"scan_$b"
	done
	for ((i = 0; i < ${#FC[@]}; i++)); do scan_fpm "$i"; done
	prog_step

	# One cksum for every config file (its size too), one du for the logs.
	w=()
	while IFS='|' read -r b n f; do [[ -n $f ]] && can_rd "$SR$f" && w+=("$SR$f"); done <<<"$CF_ALL"
	a=""
	((${#w[@]})) && a=$'\n'$(as_reader "${w[@]}" && ${RDR[@]+"${RDR[@]}"} cksum "${w[@]}" 2>/dev/null)$'\n'
	while IFS='|' read -r b n f; do
		[[ -n $f ]] || continue
		v="" x=""
		if [[ $a == *" $SR$f"$'\n'* ]]; then
			v=${a%%" $SR$f"$'\n'*}
			v=${v##*$'\n'}
			x=${v#* }
		fi
		pk sum "$v" size "$x"
		c=d
		[[ $n == main ]] && c=g
		rw_row 2 "$b:$n" "${f##*/}" "$f" "$n" "$c" "$PK" "$(can_rd "$SR$f" || echo "not readable without root")"
	done <<<"$CF_ALL"
	w=()
	while IFS='|' read -r b n f; do [[ -n $f && $n != journal && -r $SR$f ]] && w+=("$SR$f"); done <<<"$LG_ALL"
	a=""
	((${#w[@]})) && a=$'\n'$(du -k "${w[@]}" 2>/dev/null)$'\n'
	while IFS='|' read -r b n f; do
		[[ -n $f ]] || continue
		x="" v="" c=g
		if [[ $n == journal ]]; then
			v=journal
		elif [[ ! -e $SR$f ]]; then
			v=missing c=d
			[[ -d $SR${f%/*} && ! -x $SR${f%/*} ]] && v="needs root" # nobody else may look into the folder
		elif [[ $a == *$'\t'"$SR$f"$'\n'* ]]; then
			x=${a%%$'\t'"$SR$f"$'\n'*}
			x=${x##*$'\n'}
			[[ $x =~ ^[0-9]+$ ]] || x=""
			((x >= 102400)) && c=y
			v="?"
			[[ -n $x ]] && kb_human "$x" && v=$KBH
		else v="?" c=d; fi
		pk kb "$x"
		rw_row 3 "$b:$n" "${f##*/}" "$f" "$v" "$c" "$PK" "$([[ $n == journal ]] && echo "journalctl -u $f")"
	done <<<"$LG_ALL"
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
xf() { # row name -> V, a named field ; 1 = it has none
	local s="¦${Y_X[$1]}¦"
	V=""
	[[ $s == *"¦$2="* ]] || return 1
	V=${s#*"¦$2="}
	V=${V%%¦*}
}
fv() { # name -> V, a fact of the proxy on screen
	local n="F_${BK}_$1"
	V=""
	[[ -n $BK ]] && V=${!n:-}
}

scan_apply() { # stdin: scan_job output
	local i s
	rw_apply
	[[ -n $BK && " $F_avail " == *" $BK "* ]] || BK=${F_avail%% *}
	CNT=(0 0 0 0 0 0)
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		on_sheet "$i" "${Y_SH[$i]}" && s=${Y_SH[$i]} && CNT[s]=$((CNT[s] + 1))
	done
	return 0
}
on_sheet() { # row sheet : 0 = it is shown there for this proxy
	[[ ${Y_SH[$1]} == "$2" ]] || return 1
	case ${Y_KIND[$1]} in "$BK":*) return 0 ;; fpm:*) return 0 ;; esac
	return 1
}

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	BUSY_MSG="reading the proxies…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	prog_begin
	bg_start scan_job && return 0
	JOB=""
	prog_end
	toast "could not start the scan (no temporary folder)" "$RE"
}

job_collect() { # apply a finished job; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_MSG ]] && toast "$SCAN_MSG" "$GR"
		else
			LOADED=1
			build_list
			toast "could not read the proxies — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
sheet_columns() {
	case $SHEET in
	0) COLH=(SITE STATE SCHEME LISTEN:12 "SERVES:36" "NAMES:36" FILE:40) ;;
	1) COLH=("BACKEND / SERVER" STATE WEIGHT ADDRESS:22 NOW:9 "CHECK:30") ;;
	2) COLH=(FILE KIND SIZE PATH:60) ;;
	3) COLH=(LOG SIZE KIND PATH:60) ;;
	4) COLH=(ITEM STATE "") ;;
	5) COLH=(POOL STATE MODE LISTEN:30 "SETTINGS:40") ;;
	esac
}
row_cols() { # row -> ROWC
	local i=$1 a b
	case $SHEET in
	0)
		xf "$i" listen
		a=$V
		xf "$i" names
		ROWC=("$a" "${Y_NOTE[i]}" "$V" "${Y_ARG[i]}")
		;;
	1)
		xf "$i" addr
		a=$V
		xf "$i" cur && b=$V
		xf "$i" max && b="${b:-0}/$V"
		ROWC=("$a" "${b:-}" "${Y_NOTE[i]}")
		;;
	2 | 3) ROWC=("${Y_ARG[i]}") ;;
	5)
		xf "$i" listen
		ROWC=("$V" "${Y_NOTE[i]}")
		;;
	esac
}

size_h() { # row field(bytes|kb) -> SZ
	SZ="-"
	xf "$1" "$2" || return 0
	[[ $V =~ ^[0-9]+$ ]] || return 0
	[[ $2 == size ]] && V=$(((V + 1023) / 1024))
	kb_human "$V"
	SZ=$KBH
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NHEAD=0 HEAD_AT=-1
	local i a st nocase=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if ((SHEET == 4)); then
		[[ -n $BK ]] && for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
			srv_row "$i"
			add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]}"
		done
	else
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			on_sheet "$i" "$SHEET" || continue
			a="" st=${Y_VAL[$i]}
			case $SHEET in
			0)
				xf "$i" tls
				a=http
				[[ $V == 1 ]] && a=https
				;;
			1) xf "$i" weight && a=$V ;;
			2) size_h "$i" size && a=$SZ ;;
			3)
				a=${Y_KIND[$i]#*:}
				size_h "$i" kb
				[[ $SZ == "-" ]] || st=$SZ
				;;
			5) xf "$i" pm && a=$V ;;
			esac
			add_row "$i" "${Y_KEY[$i]}" "$st" "${Y_CODE[$i]}" "$a" "${Y_KEY[$i]} ${Y_VAL[$i]} ${Y_NOTE[$i]} ${Y_ARG[$i]} ${Y_X[$i]}"
		done
	fi
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	((SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	((COUNT)) || OFF=0
	return 0
}

srv_row() { # server row -> SR_ST / SR_C
	SR_ST="-" SR_C=d
	case $1 in
	0)
		fv run
		SR_ST=${V:-unknown}
		[[ $V == running ]] && SR_C=g
		;;
	1)
		fv run
		[[ $V == running ]] && SR_ST=reload SR_C=y
		;;
	2)
		fv test
		case $V in ok) SR_C=g ;; failed) SR_C=r ;; "no access" | "no answer") SR_C=y ;; esac
		SR_ST=${V:--}
		[[ $BK == traefik ]] && SR_ST="has none"
		;;
	3) SR_ST=view ;;
	4)
		fv ver
		SR_ST=${V:--}
		;;
	esac
}

# --- Details (fork-free) ------------------------------------------------------
prim_label() {
	PRIM=edit
	sel_gi || {
		PRIM=refresh
		((SHEET == 0)) && [[ -n $BK ]] && PRIM="new site"
		return
	}
	case $SHEET in
	0)
		[[ ${Y_VAL[$GI]} == broken ]] && PRIM="remove the link"
		[[ -z ${Y_ARG[$GI]} ]] && PRIM=details
		;;
	1)
		PRIM="open the config"
		[[ $BK == haproxy ]] && xf "$GI" live && [[ $V == 1 ]] && PRIM="drain / maint / ready"
		;;
	3) PRIM=open ;;
	4)
		case $GI in
		0) fv run && if [[ $V == running ]]; then PRIM=stop; else PRIM=start; fi ;;
		1) PRIM="test + reload" ;;
		2) PRIM=test ;;
		*) PRIM=view ;;
		esac
		;;
	5) [[ ${Y_KIND[$GI]} == fpm:master ]] && PRIM="test + reload" ;;
	esac
}

install_hint() { # dim lines
	DL+=("${DI}Debian/Ubuntu  apt install apache2 | caddy | haproxy${R}")
	DL+=("${DI}Fedora/RHEL    dnf install httpd | caddy | haproxy${R}")
	DL+=("${DI}Alpine         apk add apache2 | caddy | haproxy | traefik${R}")
	DL+=("${DI}macOS          brew install httpd | caddy | haproxy | traefik${R}")
	DL+=("${DI}Windows        winget install CaddyServer.Caddy${R}")
	DL+=("${DI}Traefik        github.com/traefik/traefik/releases${R}")
}
det_empty() {
	if ((!LOADED)); then
		det_head reading
		DL+=("${TX}Reading the proxies…${R}")
		return
	fi
	if [[ -n $QUERY ]]; then
		det_head "no match"
		dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		return
	fi
	if [[ -z $BK && $SHEET != 5 ]]; then
		det_head "no proxy found"
		dl_wrap "$TX" "None of Apache, Caddy, HAProxy and Traefik is installed on this machine. Install one, then press r."
		[[ -n ${F_traefik_box:-} ]] && dl_wrap "$YE" "Traefik runs in a container: publish its API on this machine and start with TRAEFIK_API=127.0.0.1:PORT to see its routers. The docker tool manages the container."
		[[ -n ${F_apache_box:-}${F_caddy_box:-}${F_haproxy_box:-} ]] && dl_wrap "$YE" "A proxy runs in a container here: the docker tool manages it."
		DL+=("")
		install_hint
		DL+=("" "${DI}nginx has a tool of its own: nginx${R}")
		return
	fi
	det_head "nothing here"
	case $SHEET in
	0)
		dl_wrap "$TX" "$BK has no sites."
		cta_mark
		dl_keys "i|new site" "X|next proxy"
		;;
	1)
		fv why
		dl_wrap "$TX" "$BK has no servers behind it.${V:+ $V.}"
		;;
	5) dl_wrap "$TX" "No php-fpm on this machine (looked in /etc/php, /etc/php-fpm.d, /usr/local/etc and Homebrew). Debian: apt install php-fpm." ;;
	*) empty_msg && dl_wrap "$TX" "$EMSG" ;;
	esac
}

jump_to() { # row -> JT : ssl for a site with TLS
	JT=""
	((SHEET == 0)) && xf "$1" cert && JT=ssl
	return 0
}

det_x() { # row label field : a row of the pane, when the site has it
	xf "$1" "$3" && det_field "$2" "$V"
	return 0
}

det_site() {
	local i=$1 how n off lb
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	xf "$i" err && dl_wrap "$RE" "$V"
	xf "$i" how
	how=$V
	xf "$i" off
	off=$V
	xf "$i" n
	n=${V:-1}
	det_sub server
	xf "$i" names && det_list names "$V" " "
	xf "$i" listen && det_list listen "$V" " "
	xf "$i" tls
	if [[ $V == 1 ]]; then det_field tls yes; else det_field tls no; fi
	det_x "$i" cert cert
	det_x "$i" rule rule
	det_x "$i" entry ep
	det_x "$i" from provider
	det_sub serves
	lb=to
	[[ $BK == traefik ]] && lb=service
	xf "$i" target && det_list "$lb" "$V" " "
	det_x "$i" root root
	det_x "$i" php php
	det_x "$i" redirect redir
	det_sub files
	if [[ -n ${Y_ARG[$i]} ]]; then
		xf "$i" at
		[[ $V == 0 ]] && V=""
		det_field file "${Y_ARG[$i]}${V:+:$V}"
		((n > 1)) && [[ $how == link || $how == file ]] && dl_wrap "$DI" "$n sites share this file: t switches all of them"
	else dl_wrap "$DI" "not from a file here: change it where it is set (labels of the container, …)"; fi
	det_x "$i" access alog
	det_x "$i" errors elog
	[[ $how == mark && $off == 1 ]] && dl_wrap "$DI" "switched off: its lines start with #~"
	[[ $BK == traefik ]] && fv why && [[ -n $V ]] && dl_wrap "$DI" "$V"
	cta_mark
	prim_label
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	jump_to "$i"
	dl_keys "t|on/off" "v|view" "L|logs" "C|copy" "n|rename" "d|remove" ${JT:+"O|open $JT"}
}

det_backend() {
	local i=$1 be k w=0 mx=0 V2
	local -a bars=()
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	xf "$i" be
	be=$V
	det_x "$i" address addr
	det_x "$i" role role
	det_x "$i" check check
	if xf "$i" since && [[ $V =~ ^[0-9]+$ ]]; then
		rw_dur "$V"
		det_field since "$V"
	fi
	xf "$i" cur && V2=$V && xf "$i" max && det_field sessions "$V2 now, $V at most"
	det_x "$i" total total
	for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
		[[ ${Y_SH[$k]} == 1 && ${Y_KIND[$k]} == "$BK":* ]] || continue
		xf "$k" be && [[ $V == "$be" ]] || continue
		xf "$k" weight && [[ $V =~ ^[0-9]+$ ]] || continue
		((V > mx)) && mx=$V
		w=$((w + 1))
		V2=${Y_CODE[$k]}
		((k == i)) && V2=a
		bars+=("${Y_KEY[$k]#*/}|$V|$V|$V2")
	done
	if ((w > 1)); then
		det_sub "weights in $be"
		det_bars "$mx" "${bars[@]}"
	fi
	fv why
	[[ -n $V ]] && DL+=("") && dl_wrap "$DI" "$V"
	cta_mark
	prim_label
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	if [[ $BK == haproxy ]]; then dl_keys "t|drain / maint / ready" "w|weight" "S|rescan as root"; else dl_keys "e|edit the config"; fi
}

det_fpm() {
	local i=$1 k a t m
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	if [[ ${Y_KIND[$i]} == fpm:master ]]; then
		xf "$i" test
		det_field test "${V:--}"
		xf "$i" msg && dl_wrap "$RE" "$V"
		det_x "$i" config conf
		det_x "$i" program bin
		det_x "$i" service unit
		det_x "$i" "at boot" boot
		det_x "$i" pid pid
		cta_mark
		dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "test + reload"
		dl_keys "R|reload" "T|test" "t|start/stop" "e|edit" "L|log"
		return
	fi
	det_x "$i" listen listen
	xf "$i" pm.max_children
	m=$V
	xf "$i" active_processes
	a=$V
	if [[ $a =~ ^[0-9]+$ && $m =~ ^[0-9]+$ ]] && ((m)); then
		xf "$i" total_processes
		t=$V
		det_sub children
		det_meter_row busy $((a * 100 / m)) "$a of $m"
		det_field running "$t"
		xf "$i" listen_queue && det_field waiting "$V"
		xf "$i" max_children_reached && det_field maxed "$V times"
		xf "$i" slow_requests && det_field slow "$V"
		xf "$i" accepted_conn && det_field served "$V"
	fi
	det_sub settings
	for k in mode=pm children=pm.max_children start=pm.start_servers "min idle=pm.min_spare_servers" "max idle=pm.max_spare_servers" requests=pm.max_requests timeout=pm.process_idle_timeout \
		status=pm.status_path user=user slowlog=slowlog "slow at=request_slowlog_timeout"; do
		det_x "$i" "${k%%=*}" "${k#*=}"
	done
	if ! xf "$i" pm.status_path; then
		dl_wrap "$DI" "Set pm.status_path = /status in the pool to see how busy it is."
	fi
	xf "$i" slowlog && ! xf "$i" request_slowlog_timeout && dl_wrap "$DI" "The slow log stays empty until request_slowlog_timeout is set."
	det_field file "${Y_ARG[$i]}"
	cta_mark
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" edit
	dl_keys "e|edit" "v|view" "R|test + reload" "L|slow log"
}

det_server() {
	local i=$1 k ne=0 nd=0 nt=0 nh=0
	det_head "$BK: ${V_ROWS[$i]}"
	srv_row "$i"
	det_state "$SR_C" "$SR_ST"
	case $i in
	0)
		fv boot
		det_field "at boot" "${V:-not known}"
		for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
			[[ ${Y_SH[$k]} == 0 && ${Y_KIND[$k]} == "$BK":* ]] || continue
			if [[ ${Y_VAL[$k]} == enabled ]]; then ne=$((ne + 1)); else nd=$((nd + 1)); fi
			xf "$k" tls
			if [[ $V == 1 ]]; then nt=$((nt + 1)); else nh=$((nh + 1)); fi
		done
		det_sub sites
		det_stack state "enabled|$ne|g|$ne" "other|$nd|d|$nd"
		det_stack tls "https|$nt|c|$nt" "http|$nh|d|$nh"
		;;
	1) dl_wrap "$TX" "Tests the config first and reloads only when the test passes; open connections finish." ;;
	2)
		fv msg
		[[ -n $V ]] && dl_wrap "$DI" "$V"
		case $BK in
		traefik) dl_wrap "$TX" "Traefik has no config test. It keeps the old config when it cannot read a file, and this tool asks its API what it made of a change." ;;
		caddy) dl_wrap "$TX" "The scan reads the Caddyfile (caddy adapt); T runs the full caddy validate." ;;
		esac
		;;
	3) dl_wrap "$TX" "Every file of its config, one after the other; secrets are shown as ***." ;;
	esac
	det_sub about
	fv ver && det_field version "${V:--}"
	fv bin && det_field program "${V:-not found}"
	fv conf && det_field config "${V:--}"
	fv svc && det_field manager "${V:--}"
	fv pid && [[ -n $V ]] && det_field pid "$V"
	fv api && [[ -n $V ]] && det_field api "127.0.0.1:$V"
	fv sock && [[ -n $V ]] && det_field socket "$V"
	fv why && [[ -n $V ]] && dl_wrap "$DI" "$V"
	cta_mark
	prim_label
	dl_cta "$SR_C" "${SR_ST:-ready}" "$PRIM"
	dl_keys "t|start/stop" "R|reload" "T|test" "X|next proxy"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_site "$GI" ;;
	1) det_backend "$GI" ;;
	4) det_server "$GI" ;;
	5) det_fpm "$GI" ;;
	*)
		det_head "${Y_KEY[$GI]}"
		det_state "${Y_CODE[$GI]}" "${Y_VAL[$GI]}"
		det_field kind "${Y_KIND[$GI]#*:}"
		if [[ ${Y_KIND[$GI]} == *:journal ]]; then det_field unit "${Y_ARG[$GI]}"; else det_field path "${Y_ARG[$GI]}"; fi
		if ((SHEET == 2)); then size_h "$GI" size; else size_h "$GI" kb; fi
		det_field size "$SZ"
		[[ -n ${Y_NOTE[$GI]} ]] && dl_wrap "$DI" "${Y_NOTE[$GI]}"
		cta_mark
		prim_label
		dl_cta "${Y_CODE[$GI]}" "${Y_VAL[$GI]}" "$PRIM"
		if ((SHEET == 2)); then dl_keys "v|view" "U|its backups" "T|test" "R|reload"; else dl_keys "x|empty it"; fi
		;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|on/off" "i|new" "d|remove" "R|reload" "X|next proxy" "I|import" "C|copy" "n|rename" "L|logs" "v|view" "T|test" "U|backups") ;;
	1) if [[ $BK == haproxy ]]; then KK=("t|state" "w|weight" "X|next proxy" "S|as root"); else KK=("e|edit" "X|next proxy" "S|as root"); fi ;;
	2) KK=("v|view" "U|backups" "R|reload" "T|test" "X|next proxy") ;;
	3) KK=("x|empty" "X|next proxy" "S|as root") ;;
	4) KK=("t|start/stop" "R|reload" "T|test" "X|next proxy" "U|backups") ;;
	5) KK=("e|edit" "R|reload" "T|test" "t|start/stop" "L|log" "v|view" "S|as root") ;;
	esac
}
sheet_legend() {
	case $SHEET in
	1 | 5)
		ST_C="  ${GR}●${R}${DI} ready  ${R}${YE}●${R}${DI} drained, attention  ${R}${RE}●${R}${DI} down, full${R}"
		ST_P="  ● ready  ● drained, attention  ● down, full"
		;;
	0)
		ST_C="  ${GR}●${R}${DI} enabled  ${R}${DI}○ disabled  ${R}${RE}●${R}${DI} refused${R}"
		ST_P="  ● enabled  ○ disabled  ● refused"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● ok  ● attention  ● failed"
		;;
	esac
}
sheet_counts() { CNP="$COUNT shown  ·  ${BK:-no proxy}"; }

header_right2() { # cols -> H2 / H2P
	local n=0 b c=$YE
	if ((!LOADED)); then
		H2P=reading H2="${DI}reading${R}"
		return
	fi
	if [[ -z $BK ]]; then
		H2P="no proxy found" H2="${YE}no proxy found${R}"
		return
	fi
	for b in $F_avail; do n=$((n + 1)); done
	fv ver
	H2P="$BK${V:+ $V}"
	fv run
	[[ $V == running ]] && c=$GR
	H2="${DI}$H2P  ·  ${R}$c$V${R}"
	H2P+="  ·  $V"
	((n > 1)) && ((${#H2P} + 14 < $1 / 2)) && H2P+="  ·  X next of $n" && H2+="${DI}  ·  X next of $n${R}"
	return 0
}
empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((!LOADED)); then
		EMSG="reading the proxies…"
	elif [[ -z $BK && $SHEET != 5 ]]; then
		EMSG="no Apache, Caddy, HAProxy or Traefik here"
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
		"${B}← →${R}${DI} / ${R}${B}1-6${R}      switch the sheet"
		"${B}X${R}              the next proxy that is installed here"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search · ${B}r${R} rescan · ${B}S${R} rescan as root"
		""
		"${A}sites${R}          ${B}t${R} on/off ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}I${R} import a file ${DI}·${R} ${B}C${R} copy"
		"               ${B}n${R} rename ${DI}·${R} ${B}d${R} remove (name typed) ${DI}·${R} ${B}L${R} logs"
		"               ${B}O${R} open the ssl tool (a site with a certificate)"
		"${A}backends${R}       ${B}t${R} drain, maint, ready ${DI}·${R} ${B}w${R} weight (HAProxy)"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view, secrets as *** ${DI}·${R} ${B}U${R} backups"
		"${A}logs${R}           ${B}Enter${R} open ${DI}·${R} ${B}x${R} empty the file"
		"${A}server${R}         ${B}t${R} start/stop ${DI}·${R} ${B}Enter${R} run the row"
		"${A}php-fpm${R}        ${B}e${R} edit ${DI}·${R} ${B}R${R} reload ${DI}·${R} ${B}L${R} slow log, error log"
		"${A}any sheet${R}      ${B}R${R} test + reload ${DI}·${R} ${B}T${R} config test"
		"${A}changes${R}        backed up, tested, reloaded — or taken back"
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

# --- What an action works on ------------------------------------------------------
# C_*: the program of the selected row. A php-fpm row has its own, everything
# else belongs to the proxy on screen.
C_BE="" C_BIN="" C_CONF="" C_SVC="" C_UNIT="" C_RUN="" C_PID="" C_PIDS="" C_TEST="" C_USER=""
cx() { # [row] : 1 = its program is not here
	local k v i=${1:-} f
	if [[ -n $i && ${Y_KIND[$i]:-} == fpm:* ]]; then
		C_BE=fpm C_BIN="" C_CONF="" C_SVC="" C_UNIT="" C_RUN="" C_PID="" C_PIDS="" C_TEST="" C_USER=""
		xf "$i" ver
		v=$V
		f=${Y_ARG[$i]}
		for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
			[[ ${Y_KIND[$k]} == fpm:master ]] || continue
			xf "$k" conf
			# A row of CONFIG or LOGS has no version: the folder says it, or there is only one.
			if [[ ${Y_SH[$i]} == 5 ]]; then xf "$k" ver && [[ $V != "$v" ]] && continue; elif [[ ${Y_SH[$i]} == 2 && $f != "${V%/*}"/* && $f != "${V%/*/*}"/php-fpm.d/* ]]; then continue; fi
			xf "$k" bin
			C_BIN=$V
			xf "$k" conf
			C_CONF=$V
			xf "$k" svc
			C_SVC=$V
			xf "$k" unit
			C_UNIT=$V
			xf "$k" run
			C_RUN=$V
			xf "$k" pid
			C_PID=$V
			xf "$k" test
			C_TEST=$V
			break
		done
	else
		C_BE=$BK
		for k in bin conf svc unit run pid pids test user; do
			fv "$k"
			case $k in bin) C_BIN=$V ;; conf) C_CONF=$V ;; svc) C_SVC=$V ;; unit) C_UNIT=$V ;; run) C_RUN=$V ;; pid) C_PID=$V ;; pids) C_PIDS=$V ;; test) C_TEST=$V ;; user) C_USER=$V ;; esac
		done
	fi
	[[ -n $C_BIN ]]
}

ready() { # 0 = something is here and nothing is running
	action_busy && return 1
	if [[ -n $FX ]]; then
		toast "saved output is shown: nothing to change" "$YE"
	elif ((!LOADED)); then
		toast "still reading the proxies…" "$YE"
	elif [[ -z $F_avail ]] && ((SHEET != 5)); then
		toast "no Apache, Caddy, HAProxy or Traefik here" "$RE"
	else return 0; fi
	cli_done 1
	return 1
}

as_user() { # user cmd… : run it as that account (caddy's own, so that no file ends up as root's)
	local u=$1 h="" n _ d
	shift
	while IFS=: read -r n _ _ _ _ d _; do [[ $n == "$u" ]] && h=$d; done </etc/passwd
	if [[ -n $SUDO ]]; then
		as_root -u "$u" env HOME="$h" "$@"
	elif type -P runuser >/dev/null 2>&1; then
		runuser -u "$u" -- env HOME="$h" "$@"
	elif ! type -P su >/dev/null 2>&1; then
		"$@" # a small container without both
	else su -s /bin/sh "$u" -c 'HOME=$1; export HOME; shift; exec "$@"' -- sh "$h" "$@"; fi # busybox reads options up to the --
}

TC=()
test_cmd() { # -> TC, the program's own config test ; 1 = it has none
	local f IFS=¦
	TC=()
	[[ -n $C_BIN ]] || return 1
	case $C_BE in
	apache)
		TC=("$C_BIN" configtest)
		[[ ${C_BIN##*/} == httpd* ]] && TC=("$C_BIN" -t)
		[[ -n ${APACHE_CONF:-} ]] && TC=("$C_BIN" -t -f "$C_CONF")
		;;
	caddy)
		TC=("$C_BIN" validate --config "$C_CONF")
		[[ $C_CONF == *.json ]] || TC+=(--adapter caddyfile)
		if [[ -n $C_USER && $C_USER != "$(id -un 2>/dev/null)" ]] && { [[ -n $SUDO ]] || ((${EUID:-1} == 0)); }; then TC=(as_user "$C_USER" "${TC[@]}"); fi
		return 0
		;;
	haproxy)
		TC=("$C_BIN" -c)
		for f in $F_haproxy_files; do TC+=(-f "$f"); done
		;;
	fpm) TC=("$C_BIN" -t -y "$C_CONF") ;;
	*) return 1 ;;
	esac
	[[ -n $SUDO && $C_SVC != brew ]] && TC=(as_root "${TC[@]}")
	return 0
}
clean() { LC_ALL=C awk "$LIB_AWK$MASK_AWK"; } # stdin: control characters as ?, secrets as ***
clean_run() { # cmd… : its output cleaned, its exit code kept
	local tf rc
	# A file, not a pipe: a service that it starts would hold the pipe open.
	tf=$(mktemp "${TMPDIR:-/tmp}/toolbox-out.XXXXXX") || return 1
	"$@" >"$tf" 2>&1
	rc=$?
	clean <"$tf"
	rm -f -- "$tf"
	return "$rc"
}
run_test() { # the config test on the action screen
	test_cmd || return 0
	run_read clean_run "${TC[@]}"
}

SC=()
svc_cmd() { # start|stop|reload|restart -> SC ; 1 = this tool cannot do it here
	local f IFS=¦ r=$C_BE
	SC=()
	case $C_SVC in
	systemd) SC=(as_root systemctl "$1" "$C_UNIT") ;;
	openrc) SC=(as_root rc-service "$C_UNIT" "$1") ;;
	brew) [[ $1 == reload ]] || SC=(brew services "$1" "$C_UNIT") ;;
	esac
	((${#SC[@]})) && return 0
	IFS=' '
	case $r:$1 in
	apache:*)
		if on_windows; then
			r=$1
			[[ $r == reload ]] && r=restart
			SC=("$C_BIN" -k "$r")
		else
			r=$1
			[[ $r == reload ]] && r=graceful
			SC=(as_root "$C_BIN" "$r")
			[[ ${C_BIN##*/} == httpd ]] && SC=(as_root "$C_BIN" -k "$r")
		fi
		;;
	caddy:start) SC=("$C_BIN" start --config "$C_CONF" --adapter caddyfile) && [[ -n $C_USER ]] && ((${EUID:-1} == 0)) && SC=(as_user "$C_USER" "${SC[@]}") ;;
	caddy:reload) SC=("$C_BIN" reload --config "$C_CONF" --adapter caddyfile) ;;
	caddy:stop) SC=("$C_BIN" stop --config "$C_CONF" --adapter caddyfile) ;;
	haproxy:start | haproxy:reload)
		argv_of "${C_PID:-0}"
		[[ " ${AV[*]:-} " == *" -W"* ]] && HAP_W=1
		if [[ $1 == reload ]] && ((HAP_W)); then
			SC=(as_root kill -USR2 "$C_PID") # the master reads the config again
		else
			SC=(as_root "$C_BIN" -D -p /run/haproxy.pid)
			((HAP_W)) && SC+=(-W) # as it ran before
			IFS=¦
			for f in $F_haproxy_files; do SC+=(-f "$f"); done
			IFS=' '
			# shellcheck disable=SC2206
			[[ $1 == reload ]] && SC+=(-sf $C_PIDS)
		fi
		;;
	# shellcheck disable=SC2206
	haproxy:stop) SC=(as_root kill -USR1 $C_PIDS) ;;
	fpm:start) SC=(as_root "$C_BIN" -D -y "$C_CONF") ;;
	fpm:reload) SC=(as_root kill -USR2 "$C_PID") ;;
	fpm:stop) SC=(as_root kill -QUIT "$C_PID") ;;
	esac
	((${#SC[@]}))
}

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local pre="" w
	while :; do
		case ${1:-} in
		clean_run) shift ;;
		as_root)
			pre=${SUDO:+sudo }
			shift
			;;
		w_root | r_root)
			if [[ $1 == w_root ]] && ! writable "$2"; then pre=${SUDO:+sudo }; elif [[ $1 == r_root && ! -r $2 ]]; then pre=${SUDO:+sudo }; fi
			shift 2
			;;
		as_user)
			if [[ -n $SUDO ]]; then pre="sudo -u $2 "; elif type -P runuser >/dev/null; then pre="runuser -u $2 -- "; else pre="su $2 -c "; fi
			shift 2
			;;
		*) break ;;
		esac
	done
	SHOWN=$pre
	if [[ ${1:-} == ha_send ]]; then
		SHOWN="echo '$2' | socat - UNIX-CONNECT:$F_haproxy_sock"
		return
	fi
	for w; do
		case $w in
		"" | *[[:space:]\"\'\$\>\<\|\;\&\*]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}

# --- One change, all of it or nothing -------------------------------------------------
# tx_begin; tx_put / tx_del / tx_move / tx_link …; tx_end "what was done"
# Every step is written down with its way back. tx_end runs the config test and
# the reload; when one of them fails every step is taken back.
TX=()
tmp="" # the scratch copy of an action (scratch)
TX_STAY=0 TX_WHY="" # an edit that failed stays on its screen: it can be corrected
TX_STUCK=0 # an undo that did not work out: said, and the action ends
TX_LIVE=0 # the running program was already told about the change
tx_begin() { TX=() TX_LIVE=0 TX_STUCK=0 TX_WHY="" TR_NEW="" TR_GONE="" TR_SKIP=""; }
back_dir() { # file : WF_DIR for it; the folder's name is the path, so U knows where a copy belongs
	local p=${1//%/%25}
	p=${p//:/%3A}
	WF_DIR=$BACKUPS/${p//\//%}
}
sum_of() { # file -> SUM
	SUM=$(r_root "$1" cat -- "$1" 2>/dev/null | cksum)
}
unchanged() { # file : 0 = it is what the scan read; else said
	local i want=""
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_SH[$i]} == 2 && ${Y_ARG[$i]} == "$1" ]] && xf "$i" sum && want=$V; done
	sum_of "$1"
	[[ -z $want || $want == "$SUM" ]] && return 0
	printf '\n  %s✖ %s was changed since it was read (by somebody else?): nothing was written. r reads it again.%s\n' "$RE" "$1" "$R"
	cli_done 1
	return 1
}
# A step is written down before it is made: a signal in between finds it, and a
# step that was not made is taken back without harm.
tx_put() { # new-content target
	back_dir "$2"
	if [[ -n $GATE ]]; then
		:
	elif wf_there "$2"; then
		wf_save "$2" || return 1
		TX+=("put|$WF_MADE|$2")
	else TX+=("rm|$2|"); fi
	wf_set "$1" "$2" || return 1
	[[ -n $GATE ]] || wf_trim "$2" "$1"
}
taken() { # path : 0 = something is there; said
	wf_there "$1" || [[ -L $1 ]] || return 1
	printf '  %s✖ %s is already there.%s\n' "$RE" "$1" "$R"
	cli_done 1
}
tx_move() { # from to (the same folder)
	taken "$2" && return 1
	[[ -n $GATE ]] || TX+=("mv|$2|$1")
	wf_mv "$1" "${2##*/}"
}
tx_del() { # file : only the copy in the backups stays (a folder may be imported by "*", also hidden files)
	back_dir "$1"
	if [[ -z $GATE ]]; then
		wf_save "$1" || return 1
		TX+=("put|$WF_MADE|$1")
	fi
	wf_rm "$1"
}
tx_link() { # target link
	taken "$2" && return 1
	[[ -n $GATE ]] || TX+=("rm|$2|")
	wf_ln "$1" "$2"
}
tx_unlink() { # link
	[[ -n $GATE ]] || TX+=("ln|$1|$(readlink "$1")")
	wf_rm "$1"
}
tx_undo() { # 1 = something could not be put back
	local i k a b x rc=0
	[[ -z $GATE ]] || return 1
	((${#TX[@]})) || return 0
	printf '\n  %sEvery step is taken back:%s\n' "$YE" "$R"
	for ((i = ${#TX[@]} - 1; i >= 0; i--)); do
		IFS='|' read -r k a b <<<"${TX[i]}"
		case $k in
		put)
			back_dir "$b"
			sum_of "$a"
			x=$SUM
			sum_of "$b"
			# Not written at all (a full disk): nothing to do.
			# (An unreadable file has the sum of an empty one: then write.)
			[[ $x == "$SUM" && $SUM != *" 0" ]] || wf_set "$a" "$b" || rc=1
			;;
		rm) if wf_there "$a" || [[ -L $a ]]; then wf_rm "$a" || rc=1; fi ;;
		mv) if wf_there "$a" && ! wf_there "$b"; then wf_mv "$a" "${b##*/}" || rc=1; fi ;;
		ln) [[ -L $a ]] || wf_ln "$b" "$a" || rc=1 ;;
		esac
	done
	TX=()
	return $rc
}
tx_keep() { TX=() TX_LIVE=0; } # the change stays
tx_stop() { # signal-number : TERM or HUP while a change is open: untested files never stay
	trap '' INT TERM HUP
	((${#TX[@]} == 0)) || tx_undo
	trap : INT TERM HUP # what is started again must not ignore them
	((TX_LIVE)) && come_back
	[[ -z $tmp ]] || rm -f -- "$tmp"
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
		term_close "$why, and not every file could be put back: look at the screen above (copies: $BACKUPS)" "$RE"
	elif ((live)) && ! come_back; then
		TX_LIVE=0 TX_STUCK=1
		term_close "$why. The old files are back, but ${C_BE/fpm/php-fpm} $LIVE_WHY: look at its log now" "$RE"
	else
		TX_LIVE=0
		((TX_STAY)) || term_close "nothing changed: $why" "$RE"
	fi
	return 1
}
tx_end() { # done-text : test, reload, look whether it runs, close. 0 = the change stays
	local w=""
	if ((${#TX[@]} == 0)) && [[ -z $GATE ]]; then
		term_close "nothing changed"
		return 1
	fi
	printf '\n'
	if [[ $C_BE == traefik && -n $TR_SKIP ]]; then
		tx_keep
		term_close "$1 — $TR_SKIP" "$YE"
		return 0
	elif [[ $C_BE == traefik ]]; then
		tr_judge || {
			tx_fail "$TR_WHY"
			return 1
		}
		tx_keep
		term_close "$1${TR_WHY:+ — $TR_WHY}" "${TR_C:-$GR}"
		return 0
	fi
	if ! test_cmd; then
		tx_keep
		term_close "$1 — not tested: no $C_BE program found here" "$YE"
		return 0
	fi
	if ! run_test; then
		w="the config test fails"
		[[ $C_TEST == failed ]] && w+=" (it failed before this change too)"
		[[ $C_BE == apache ]] && mod_hint
		if [[ $C_TEST == failed ]] && ((${#TX[@]})) && confirm_extra "  The test failed before this change too. Keep the change, without a reload? [y/N] "; then
			tx_keep
			term_close "$1 — not reloaded: the config test still fails" "$YE"
			return 0
		fi
		tx_fail "$w"
		return 1
	fi
	if [[ $C_RUN != running ]]; then
		tx_keep
		term_close "$1 — $C_BE does not run, so nothing was reloaded" "$GR"
		return 0
	fi
	if ! svc_cmd reload; then
		tx_keep
		term_close "$1 — reload $C_BE yourself: this tool does not know how it was started" "$YE"
		return 0
	fi
	if ! ports_free; then
		tx_fail "$PF_WHY"
		return 1
	fi
	reload_now
	case $? in
	0)
		tx_keep
		term_close "$1 — tested and reloaded$LIVE_WHY" "$GR"
		;;
	2) # it runs, and the config passed the test: taking it back could only confuse it
		tx_keep
		term_close "$1 — tested; the reload is $LIVE_WHY" "$YE"
		;;
	*)
		tx_fail "$LIVE_WHY"
		return 1
		;;
	esac
}

# --- After a reload: a signal only says that it was sent
L_PID="" L_PIDS="" L_KIDS="" L_ORPH="" L_SURE=0 LIVE_WHY="" PF_WHY="" HAP_W=0
live() { # -> L_PID, L_PIDS, L_KIDS: the processes of C_BE right now
	local a b c x
	L_KIDS=""
	procs
	case $C_BE in
	apache) proc_of apache2 httpd ;;
	fpm)
		P_PID=""
		while read -r a b c x; do
			[[ $c == php-fpm* && -z $x ]] || continue
			argv_of "$a"
			[[ "${AV[*]:-}" == *"master process ($C_CONF)"* ]] && P_PID=$a
		done <<<"$PROCS"
		P_PIDS=$P_PID
		;;
	*) proc_of "$C_BE" ;;
	esac
	L_PID="" L_PIDS=""
	for a in $P_PIDS; do # a worker whose master died is not the program
		[[ " $L_ORPH " == *" $a "* ]] || L_PID=${L_PID:-$a} L_PIDS+="${L_PIDS:+ }$a"
	done
	while read -r a b c x; do [[ -n $a && " $L_PIDS " == *" $b "* ]] && L_KIDS+="$a "; done <<<"$PROCS"
}
reload_now() { # 0 = it runs and took the config, 1 = it failed, 2 = it runs, not confirmed ; LIVE_WHY
	local old i a new had=0
	LIVE_WHY=""
	L_ORPH=""
	[[ -n $GATE ]] || live
	L_ORPH=$L_KIDS
	[[ -z $L_PID ]] || C_PID=$L_PID C_PIDS=$L_PIDS # the scan may be old
	svc_cmd reload
	if [[ -n $GATE ]]; then
		run_shown clean_run "${SC[@]}"
		return
	fi
	old=" $L_PIDS $L_KIDS "
	[[ -n $L_KIDS ]] && had=1
	TX_LIVE=1 L_SURE=0 # from here on a signal has to bring it back
	LIVE_WHY="the reload failed"
	run_shown clean_run "${SC[@]}" || {
		L_SURE=1
		return 1
	}
	if [[ -z ${old// /} ]]; then
		LIVE_WHY=" (its processes cannot be seen from here)"
		[[ $C_SVC == systemd ]] || return 0
		LIVE_WHY=""
		sleep 2
		systemctl is-active --quiet "$C_UNIT" && return 0
		LIVE_WHY="it does not run any more after the reload"
		return 1
	fi
	printf '  %sLooking whether it took the config…%s\n' "$DI" "$R"
	new=""
	for ((i = 0; i < 12; i++)); do
		sleep 1
		live
		if [[ -z $L_PID ]]; then
			L_SURE=1
			LIVE_WHY="it does not run any more after the reload (a port or socket it cannot open?)"
			return 1
		fi
		LIVE_WHY=""
		# Caddy answers itself whether it took it. A pool may have no child at all.
		[[ $C_BE == caddy ]] && return 0
		[[ $C_BE == fpm ]] && ((!had && i >= 2)) && return 0
		# A process that was not there before, and is still there a second later.
		for a in $new; do [[ " $L_PIDS $L_KIDS " == *" $a "* ]] && return 0; done
		new=""
		for a in $L_PIDS $L_KIDS; do [[ $old == *" $a "* ]] || new+="$a "; done
	done
	LIVE_WHY="not confirmed: it runs, but no new process came up yet. It waits for old connections, still reads the config, or refused it (L shows its log)"
	return 2
}
come_back() { # after an undo : it runs with the old config again; 1 = LIVE_WHY
	local i k a sure=$L_SURE
	live
	if [[ -n $L_PID ]]; then
		C_PID=$L_PID C_PIDS=$L_PIDS
		# A reload that is still under way makes a new process too: then that proves nothing.
		svc_cmd reload && reload_now && ((sure)) && return 0
		live
		if [[ -n $L_PID ]]; then
			LIVE_WHY="did not confirm the reload yet"
			return 1
		fi
	fi
	printf '\n  %sIt stopped, so it is started again.%s\n' "$YE" "$R"
	LIVE_WHY="DOES NOT RUN"
	svc_cmd start || return 1
	for ((i = 0; i < 5; i++)); do # its last workers may still hold the ports
		procs
		k=0
		while read -r a _; do [[ -n $a && " $L_ORPH " == *" $a "* ]] && k=1; done <<<"$PROCS"
		((k)) || break
		sleep 1
	done
	run_shown clean_run "${SC[@]}"
	sleep 2
	live
	[[ -n $L_PID ]] || { [[ $C_SVC == systemd ]] && systemctl is-active --quiet "$C_UNIT"; } || return 1
	LIVE_WHY=""
}
want_ports() { # -> WP, the ports of the config as it is on disk now ; 1 = PF_WHY
	local i f k v x
	local -a w=()
	WP=" "
	while IFS= read -r f; do
		[[ -n $f && $f != *.disabled ]] && wf_there "$f" || continue
		if [[ $C_BE == apache && $f == */sites-available/* ]]; then
			link_of "$f"
			[[ -n $LNKS ]] || continue
		fi
		[[ " ${w[*]:-} " == *" $f "* ]] || w+=("$f")
	done < <(
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_SH[$i]} == 2 && ${Y_KIND[$i]} == "$C_BE":* && ($C_BE != fpm || ${Y_ARG[$i]} == "${C_CONF%/*}"/*) ]] && printf '%s\n' "${Y_ARG[$i]}"; done
		for ((i = 0; i < ${#TX[@]}; i++)); do
			IFS='|' read -r k f _ <<<"${TX[i]}"
			[[ $k == rm || $k == mv ]] && printf '%s\n' "$f"
		done
	)
	((${#w[@]})) || return 0
	[[ -n $SUDO ]] && PRIV=(sudo)
	case $C_BE in
	apache) while IFS=$'\034' read -r k f _; do [[ $k == P ]] && WP+="$f "; done < <(conf_awk "$LIB_AWK$APACHE_AWK" "${w[@]}" 2>/dev/null) ;;
	haproxy) while IFS=$'\034' read -r k f _ _ i v _; do [[ $k == V && $i == 0 ]] && WP+="$v "; done < <(conf_awk "$LIB_AWK$HAPROXY_AWK" "${w[@]}" 2>/dev/null) ;;
	fpm)
		while IFS=$'\034' read -r k _ _ x i v; do
			[[ $k == F && $i == listen ]] || continue
			if [[ $v != /* ]]; then
				WP+="${v##*:} "
			elif [[ ! -d ${v%/*} ]] && ! as_root test -d "${v%/*}" 2>/dev/null; then
				ctl_clean PF_WHY "the pool $x listens on $v, and there is no folder ${v%/*}: php-fpm would stop"
				PRIV=()
				return 1
			fi
		done < <(conf_awk "$LIB_AWK$FPM_AWK" "${w[@]}" 2>/dev/null)
		;;
	esac
	PRIV=()
}
ports_free() { # before a reload : 1 = a port of the config belongs to another program (PF_WHY)
	local l="" p k a n i known=" " mine
	PF_WHY=""
	[[ -z $GATE && $C_BE != caddy ]] || return 0 # Caddy tries it itself and keeps the old config
	want_ports || return 1
	case $C_BE in apache) mine="apache2 httpd" ;; fpm) mine="php-fpm" ;; *) mine=$C_BE ;; esac
	if [[ -n ${_PT_LIB_LOADED:-} ]]; then l=$(pt_collect ${SUDO:+sudo} 2>/dev/null); fi
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ (${Y_SH[$i]} == 0 && ${Y_VAL[$i]} == enabled) || ${Y_KIND[$i]} == fpm:pool ]] && [[ ${Y_KIND[$i]} == "$C_BE":* ]] && xf "$i" listen && known+="${V##*:} "; done
	[[ $C_BE == apache ]] && known+="$F_apache_ports "
	for p in $WP; do
		port_ok "$p" || continue
		n=""
		while IFS='|' read -r k a _ _ i _ x _; do [[ $k == L && $a == tcp && $i == "$p" ]] && n=${x:-?} && [[ " $mine " == *" ${x%%[0-9.]*} "* || " $mine " == *" $x "* ]] && n="" && break; done <<<"$l"
		if [[ $n == "?" || -z $l ]]; then
			# Nobody says whose it is: then only a port that is new for this proxy counts.
			n=""
			[[ $known != *" $p "* ]] && (exec 3<>"/dev/tcp/127.0.0.1/$p") 2>/dev/null && n="another program"
		fi
		[[ -n $n ]] || continue
		ctl_clean PF_WHY "port $p is taken by $n"
		printf '\n  %s✖ %s.%s\n' "$YE" "$PF_WHY" "$R"
		confirm_extra "  ${C_BE/fpm/php-fpm} may stop when it cannot open it. Reload all the same? [y/N] " || return 1
	done
	return 0
}
mod_hint() { # Apache refuses a directive when its module is off
	local w
	[[ -d ${C_CONF%/*}/mods-available ]] || return 0
	case $KIND in proxy) w="proxy proxy_http" ;; php) w="proxy proxy_fcgi" ;; *) return 0 ;; esac
	printf '  %sIs a module missing? sudo a2enmod %s, then systemctl restart apache2.%s\n' "$YE" "$w" "$R"
}

# Traefik tests nothing by itself, so its API is asked what became of the file.
TR_WHY="" TR_C="" TR_NEW="" TR_GONE="" TR_SKIP=""
tr_judge() { # TR_NEW: routers that must be there, TR_GONE: that must not ; 1 = refused
	local i p r out st
	TR_WHY="" TR_C=""
	if [[ $C_RUN != running && -z $F_traefik_api ]]; then
		TR_WHY="Traefik does not run"
		return 0
	fi
	if [[ -z $F_traefik_api ]]; then
		TR_WHY="not checked: Traefik has no config test and its API is not open here. Look at its log (L)" TR_C=$YE
		return 0
	fi
	[[ -z $GATE ]] || return 0
	printf '  %sAsking Traefik what it made of the file…%s\n' "$DI" "$R"
	p=$F_traefik_api
	for ((i = 0; i < 8; i++)); do
		sleep 1
		out=$(ut_tmo 3 http_get "$p" "/api/http/routers?per_page=1000" 2>/dev/null | LC_ALL=C awk "$UT_FLAT_AWK" |
			awk -F'\t' '{ i = $1; sub(/\..*/, "", i); f = substr($1, length(i) + 2); if (f == "name") n[i] = $2; if (f == "status") s[i] = $2; if (f ~ /^error/) e[i] = $2 } END { for (i in n) print n[i] "|" s[i] "|" e[i] }')
		TR_WHY=""
		[[ -n $out ]] || TR_WHY="Traefik's API gives no answer"
		for r in $TR_NEW; do
			st=$'\n'$out
			if [[ $st != *$'\n'"$r@file|"* ]]; then
				TR_WHY="Traefik did not take the router $r (a mistake in the file?)"
			else
				st=${st#*$'\n'"$r@file|"}
				st=${st%%$'\n'*}
				[[ $st == enabled\|* ]] || TR_WHY="Traefik refuses the router $r: ${st#*|}"
			fi
		done
		for r in $TR_GONE; do [[ $'\n'$out == *$'\n'"$r@file|"* ]] && TR_WHY="Traefik still has the router $r"; done
		# An edit may change nothing that shows: give the file watcher its two seconds.
		[[ -z $TR_WHY ]] && ((i >= 2)) && break
	done
	ctl_clean TR_WHY "${TR_WHY//\\\"/\"}"
	[[ -z $TR_WHY ]] || return 1
	TR_WHY="Traefik took it"
}
routers_of() { # file -> ROUTERS, their names
	local i
	ROUTERS=""
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_SH[$i]} == 0 && ${Y_KIND[$i]} == traefik:* && ${Y_ARG[$i]} == "$1" ]] && ROUTERS+="${ROUTERS:+ }${Y_KEY[$i]}"; done
}

show_diff() { # old new : without secrets and control characters
	local tmp="" tf=""
	tmp=$(mktemp "${TMPDIR:-/tmp}/toolbox-a.XXXXXX") && tf=$(mktemp "${TMPDIR:-/tmp}/toolbox-b.XXXXXX") || return 0
	{ [[ -z $1 ]] || r_root "$1" cat -- "$1"; } 2>/dev/null | clean >"$tmp"
	clean <"$2" >"$tf"
	if cmp -s "$tmp" "$tf"; then printf '\n  %s(only something that is shown as *** changes)%s\n\n' "$DI" "$R"; else wf_diff "$tmp" "$tf" | act_list; fi
	rm -f -- "$tmp" "$tf"
}

# --- Text of a site ----------------------------------------------------------------------
site_text() { # row [old] : (old: of WF_OLD, to write it again) the lines of its block, or the whole file when it has it alone
	local f=${Y_ARG[$1]} a b
	xf "$1" at
	a=${V:-0}
	xf "$1" end
	b=${V:-0}
	if [[ -n ${2:-} ]]; then printf '%s' "$WF_OLD"; else r_root "$f" cat -- "$f"; fi |
		if ((a == 0 || b == 0)); then cat; else awk -v a="$a" -v b="$b" 'NR >= a && NR <= b { sub(/^#~ ?/, ""); print }'; fi
}
# These work on WF_OLD (wf_get): a file that could not be read must never be written.
same_end() { # stdin, without a line end after the last line when WF_OLD has none
	if [[ $WF_OLD == *$'\n' ]]; then cat; else awk 'NR > 1 { printf "\n" } { printf "%s", $0 }'; fi
}
cut_text() { # from to : without these lines
	printf '%s' "$WF_OLD" | awk -v a="$1" -v b="$2" 'NR >= a && NR <= b { gone = 1; next } gone && /^[ \t\r]*$/ { gone = 0; next } { gone = 0; print }'
}
mark_text() { # from to on|off : switch lines on or off with "#~ "
	printf '%s' "$WF_OLD" | awk -v a="$1" -v b="$2" -v w="$3" 'NR >= a && NR <= b { if (w == "off") $0 = "#~ " $0; else sub(/^#~ ?/, "") } { print }' | same_end
}
word_text() { # section-line disabled-line (0 = switch off) : HAProxy's own word for "off"
	# A line that we did not write ("disabled # ticket 12") is only marked, and comes back as it was.
	printf '%s' "$WF_OLD" | awk -v a="$1" -v b="$2" -v sec="$HAP_SEC" '
		{ l[NR] = $0 }
		END {
			if (!b) for (i = a + 1; i <= NR; i++) {
				t = l[i]; gsub(/^[ \t]+|\r$/, "", t); split(t, w, /[ \t]+/)
				if (w[1] ~ sec) break
				if (l[i] ~ /^#~ [ \t]*disabled([ \t\r#]|$)/) { sub(/^#~ /, "", l[i]); b = -1; break }
			}
			for (i = 1; i <= NR; i++) {
				if (b > 0 && i == b) { if (i == a + 1 && l[i] == "\tdisabled") continue; l[i] = "#~ " l[i] }
				print l[i]
				if (!b && i == a) print "\tdisabled"
			}
		}' | same_end
}
only_comments() { ! grep -qv '^[[:space:]]*\(#.*\)\{0,1\}$' "$1"; } # file

find_like() { # name except-row : a site of this proxy with that name
	local k
	for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
		[[ ${Y_SH[$k]} == 0 && ${Y_KIND[$k]} == "$BK":* && ${Y_KEY[$k]} == "$1" && $k != "${2:--}" ]] && return 0
	done
	return 1
}

NEWF="" NEW_OFF=0
site_place() { # name -> NEWF, the file a new site goes to ; 1 = taken, or there is no place (WHY)
	local d
	fv lay
	d=$V
	fv site
	WHY="" NEWF=""
	case $BK:$d in
	apache:link | apache:dir) NEWF=$V/$1.conf ;;
	caddy:dir)
		NEWF=${V##*/}
		NEWF=${V%/*}/$1${NEWF#\*}
		;;
	traefik:dir) NEWF=$V/$1.yml ;;
	caddy:block | haproxy:block)
		NEWF=$V # appended
		return 0
		;;
	*)
		WHY="$BK includes no folder for sites: edit its config (CONFIG sheet, e)"
		[[ $BK == traefik ]] && WHY="Traefik reads no folder (providers.file.directory): set one, or edit its file"
		return 1
		;;
	esac
	if ! wf_may "$NEWF"; then
		WHY=$WF_WHY
		return 1
	fi
	if wf_there "$NEWF" || [[ -L $NEWF ]] || wf_there "$NEWF.disabled"; then
		WHY="$NEWF is already there"
		return 1
	fi
}
site_write() { # text-file name on|off : as a file of its own, or at the end of the main one
	local new=$1 lay old=$TMPF rc=1
	fv lay
	lay=$V
	if [[ $lay == block ]]; then
		unchanged "$NEWF" || return 1
		wf_get "$NEWF" && wf_new < <(
			printf '%s' "$WF_OLD"
			printf '\n'
			if [[ $3 == off ]]; then awk '{ print "#~ " $0 }' "$new"; else cat "$new"; fi
		) && tx_put "$TMPF" "$NEWF" && rc=0
	elif [[ $3 == off && $BK == caddy ]]; then
		wf_new < <(awk '{ print "#~ " $0 }' "$new") && tx_put "$TMPF" "$NEWF" && rc=0
	else
		[[ $3 == off && $lay == dir ]] && NEWF=$NEWF.disabled
		TMPF=""
		tx_put "$new" "$NEWF" && rc=0
	fi
	[[ -z $TMPF ]] || rm -f -- "$TMPF"
	TMPF=$old
	((rc == 0)) || return 1
	if [[ $lay == link && $3 == on ]]; then
		fv dir
		tx_link "../sites-available/$2.conf" "$V/sites-enabled/$2.conf" || return 1
	fi
}

# --- Forms: nothing that could end a line, a quote or a block reaches a config -----------
V_NAME='[A-Za-z0-9][A-Za-z0-9._-]{0,62}'
ok_name() { local LC_ALL=C; [[ $1 =~ ^$V_NAME$ && $1 != *..* ]]; }
ok_host() { # a host name, *.example.com, or an IPv4 address
	local LC_ALL=C re='^(\*\.)?([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$'
	((${#1} <= 253)) && [[ $1 =~ $re ]]
}
ok_addr() { # host:port or [ipv6]:port
	local LC_ALL=C re='^\[[0-9A-Fa-f:.]{2,45}\]:([0-9]{1,5})$'
	if [[ $1 =~ $re ]]; then
		port_ok "${BASH_REMATCH[1]}"
		return
	fi
	[[ $1 == *:* && $1 != \** ]] && ok_host "${1%:*}" && port_ok "${1##*:}"
}
ok_url() { # http(s)://host[:port][/path]
	local LC_ALL=C re='^https?://([^/]+)(/[A-Za-z0-9._~/-]*)?$' h
	[[ $1 =~ $re ]] || return 1
	h=${BASH_REMATCH[1]}
	ok_addr "$h" || { [[ $h != \** ]] && ok_host "$h"; }
}
ok_path() { local LC_ALL=C; [[ $1 =~ ^([A-Za-z]:)?/[A-Za-z0-9._@+/-]*$ && $1 != *..* ]]; }

KIND="" WHY=""
new_check() { # name kind target hosts port -> WHY, BAD (the field)
	local w n=0
	BAD=name WHY="letters, digits, dot, dash, underscore"
	ok_name "$1" || return 1
	if find_like "$1"; then
		WHY="$1 is already there"
		return 1
	fi
	site_place "$1" || return 1
	BAD=kind WHY="$BK serves no files itself: proxy or redirect"
	[[ $BK == haproxy || $BK == traefik ]] && [[ $2 != proxy && $2 != redirect ]] && return 1
	BAD=hosts
	set -f
	for w in $4; do
		WHY="\"$w\" is no host name"
		ok_host "$w" || {
			set +f
			return 1
		}
		n=$((n + 1))
	done
	set +f
	WHY="Traefik needs a host name for its rule"
	[[ $BK == traefik ]] && ((!n)) && return 1
	[[ $BK == traefik && $4 == *\** ]] && WHY="Traefik takes no * in a name here" && return 1
	BAD=port WHY="\"$5\" is no port"
	if [[ $BK != traefik ]]; then
		port_ok "$5" || return 1
		[[ $BK != caddy && $5 == 443 ]] && WHY="443 needs a certificate: make the site on port 80, then add HTTPS with the ssl tool" && return 1
		if [[ $BK == haproxy ]]; then
			for ((n = 0; n < ${#Y_KEY[@]}; n++)); do
				[[ ${Y_SH[$n]} == 0 && ${Y_KIND[$n]} == haproxy:* && ${Y_VAL[$n]} == enabled ]] || continue
				xf "$n" listen
				[[ " $V " == *" $5 "* ]] && WHY="the frontend ${Y_KEY[$n]} already listens on $5: add the name there (e), or take another port" && return 1
			done
		fi
	fi
	BAD=target n=0
	case $2 in
	static)
		WHY="a full path, without spaces or quotes"
		ok_path "$3" || return 1
		;;
	php)
		WHY="web root and php-fpm address, as in: /var/www/app /run/php/php-fpm.sock"
		[[ $3 == *" "* ]] && ok_path "${3%% *}" || return 1
		w=${3##* }
		ok_path "$w" || ok_addr "$w" || return 1
		;;
	redirect)
		WHY="http(s)://name, without a query"
		ok_url "$3" || return 1
		;;
	proxy)
		for w in $3; do
			n=$((n + 1))
			if [[ $BK == haproxy ]]; then
				WHY="\"$w\" is no host:port (HAProxy)"
				ok_addr "$w" || return 1
			else
				WHY="\"$w\" is no http(s)://host:port"
				ok_url "$w" || return 1
				[[ $BK == caddy && $w == *://*/* ]] && WHY="Caddy takes no path in an upstream" && return 1
			fi
		done
		((n)) || WHY="where should it go?"
		((n)) || return 1
		[[ $BK == apache ]] && ((n > 1)) && WHY="one address (several need a balancer: edit the file)" && return 1
		;;
	*)
		BAD=kind WHY="static, proxy, redirect or php"
		return 1
		;;
	esac
	WHY=""
}

template() { # name kind target hosts port entrypoint : the new site on stdout (every value was checked)
	local n=$1 k=$2 t=$3 h=$4 p=$5 e=${6:-} w i=0 r s
	r=${t%% *}
	s=${t##* }
	case $BK in
	apache)
		fv ports
		[[ " $V " == *" $p "* ]] || printf 'Listen %s\n\n' "$p"
		printf '<VirtualHost *:%s>\n' "$p"
		set -f
		for w in $h; do
			if ((i++)); then printf '    ServerAlias %s\n' "$w"; else printf '    ServerName %s\n' "$w"; fi
		done
		set +f
		case $k in
		proxy) printf '    ProxyPreserveHost On\n    ProxyPass / %s/\n    ProxyPassReverse / %s/\n' "${t%/}" "${t%/}" ;;
		redirect) printf '    Redirect permanent / %s/\n' "${t%/}" ;;
		*)
			printf '    DocumentRoot %s\n' "$r"
			if [[ $k == php ]]; then
				printf '    DirectoryIndex index.php index.html\n    <FilesMatch "\\.php$">\n'
				if [[ $s == /* ]]; then printf '        SetHandler "proxy:unix:%s|fcgi://localhost"\n' "$s"; else printf '        SetHandler "proxy:fcgi://%s"\n' "$s"; fi
				printf '    </FilesMatch>\n'
			fi
			printf '    <Directory %s>\n        Require all granted\n    </Directory>\n' "$r"
			;;
		esac
		printf '</VirtualHost>\n'
		;;
	caddy)
		set -f
		for w in $h; do
			((i++)) && printf ', '
			case $p in 443) printf '%s' "$w" ;; 80) printf 'http://%s' "$w" ;; *) printf 'http://%s:%s' "$w" "$p" ;; esac
		done
		set +f
		((i)) || printf ':%s' "$p"
		printf ' {\n'
		case $k in
		proxy) printf '\treverse_proxy %s\n' "$t" ;;
		redirect) printf '\tredir %s{uri} permanent\n' "${t%/}" ;;
		*)
			printf '\troot * %s\n' "$r"
			if [[ $k == php ]]; then
				[[ $s == /* ]] && s=unix/$s
				printf '\tphp_fastcgi %s\n' "$s"
			fi
			printf '\tfile_server\n'
			;;
		esac
		printf '}\n'
		;;
	haproxy)
		printf 'frontend %s\n\tmode http\n\tbind *:%s\n' "$n" "$p"
		[[ -n $h ]] && printf '\tacl host_ok hdr(host),field(1,:) -i %s\n\thttp-request deny deny_status 404 unless host_ok\n' "$h"
		if [[ $k == redirect ]]; then
			printf '\thttp-request redirect prefix %s code 301\n' "${t%/}"
		else
			printf '\toption forwardfor\n\tdefault_backend %s_be\n\nbackend %s_be\n\tmode http\n\tbalance roundrobin\n' "$n" "$n"
			for w in $t; do printf '\tserver s%s %s check\n' "$((++i))" "$w"; done
		fi
		;;
	traefik)
		r=""
		for w in $h; do r+="${r:+ || }Host(\`$w\`)"; done
		printf 'http:\n  routers:\n    %s:\n      rule: "%s"\n' "$n" "$r"
		[[ -n $e ]] && printf '      entryPoints: ["%s"]\n' "$e"
		if [[ $k == redirect ]]; then
			w=${t//./\\\\.}
			printf '      service: noop@internal\n      middlewares: ["%s-to"]\n  middlewares:\n    %s-to:\n      redirectRegex:\n        regex: "^https?://[^/]+/(.*)"\n        replacement: "%s/${1}"\n        permanent: true\n' "$n" "$n" "${t%/}"
		else
			printf '      service: %s\n  services:\n    %s:\n      loadBalancer:\n        servers:\n' "$n" "$n"
			for w in $t; do printf '          - url: "%s"\n' "$w"; done
		fi
		;;
	esac
}

# --- Actions --------------------------------------------------------------------------------
do_next() { # X
	local b first="" hit=0
	for b in $F_avail; do
		[[ -n $first ]] || first=$b
		if ((hit == 1)); then
			hit=2
			break
		fi
		[[ $b == "$BK" ]] && hit=1
	done
	((hit == 2)) || b=$first
	if [[ -z $b || $b == "$BK" ]]; then
		toast "no other proxy is installed here" "$MU"
		return
	fi
	BK=$b
	QUERY="" SEL=0 OFF=0 SEL_MEM=(0 0 0 0 0 0)
	for ((b = 0; b < SHEETS; b++)); do CNT[b]=0; done
	for ((b = 0; b < ${#Y_KEY[@]}; b++)); do on_sheet "$b" "${Y_SH[$b]}" && CNT[${Y_SH[$b]}]=$((CNT[${Y_SH[$b]}] + 1)); done
	build_list
	toast "$BK" "$GR"
}

do_sudo() { # S : rescan as root
	if on_windows; then
		toast "Windows: start Git Bash with Run as administrator" "$MU"
		return
	fi
	if [[ ${EUID:-1} == 0 ]]; then
		toast "already root" "$MU"
		return
	fi
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	action_busy && return
	term_open "Rescan as root"
	printf '  %s$ sudo -v%s\n\n' "$DI" "$R"
	if sudo -v; then
		SUDO_SCAN=1
		term_close "rescanning as root…" "$GR"
	else
		term_close "sudo failed" "$RE"
	fi
}

on_sites() { # key text : 0 = a site is selected
	if ((SHEET != 0)); then
		not_here "$1" "$2 works on the SITES sheet"
		return 1
	fi
	ready && sel_gi || return 1
	cx
	return 0
}
may() { # file : 1 = root must not write there (said)
	wf_may "$1" && return 0
	toast "$WF_WHY" "$RE"
	cli_done 1
	return 1
}
has_file() { # row : 0 = it comes from a file that is there
	if [[ -z ${Y_ARG[$1]} ]]; then
		toast "${Y_KEY[$1]} is not set in a file here (a container's labels, …)" "$YE"
	elif [[ ${Y_VAL[$1]} == broken ]]; then
		toast "${Y_KEY[$1]} links to a file that is gone — d removes the link" "$YE"
	else return 0; fi
	cli_done 1
	return 1
}
shared() { # row text : other sites that the file of this one switches too. They are named; --yes does not cover them
	local k p l="" sole
	xf "$1" sole
	sole=$V
	for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
		[[ ${Y_SH[$k]} == 0 && ${Y_KIND[$k]} == "$BK":* && ${Y_KEY[$k]} != "${Y_KEY[$1]}" ]] || continue
		if [[ ${Y_ARG[$k]} == "${Y_ARG[$1]}" ]]; then
			l+="${l:+, }${Y_KEY[$k]}"
		elif [[ -n $sole && ${Y_VAL[$k]} == enabled ]]; then
			xf "$k" listen
			for p in $V; do [[ " $sole " == *" $p "* ]] && l+="${l:+, }${Y_KEY[$k]} (port $p)" && break; done
		fi
	done
	[[ -n $l ]] || return 0
	printf '  %s%s also %s: %s%s\n' "$YE" "${Y_ARG[$1]##*/}" "$2" "$l" "$R"
	confirm_extra "  Go on with all of them? [y/N] " && printf '\n' && return 0
	cli_done 1
	term_close "nothing changed: $l would be ${3:-switched} too" "$YE"
	return 1
}

tr_names() { # file -> ROUTERS, the HTTP routers in it
	local n
	ROUTERS=""
	while read -r n; do [[ " $ROUTERS " == *" $n "* ]] || ROUTERS+="${ROUTERS:+ }$n"; done < <(LC_ALL=C awk "$LIB_AWK$FLAT_AWK" "$1" 2>/dev/null |
		awk -F'\034' 'tolower($4) ~ /^http\.routers\./ { split($4, p, "."); gsub(/%2E/, ".", p[3]); gsub(/%25/, "%", p[3]); print p[3] }')
}
tr_expect() { # target file-with-the-new-text : what Traefik has to say after this write
	local old
	[[ $C_BE == traefik ]] || return 0
	if [[ $1 == "$C_CONF" ]]; then
		TR_SKIP="Traefik reads this file only when it starts: restart it"
		return 0
	fi
	routers_of "$1"
	old=$ROUTERS
	if [[ $1 == *.disabled ]]; then
		TR_SKIP="the file is off, so Traefik does not read it"
		return 0
	fi
	tr_names "$2"
	TR_NEW=$ROUTERS
	for old in $old; do [[ " $TR_NEW " == *" $old "* ]] || TR_GONE+="${TR_GONE:+ }$old"; done
}

scratch() { # file -> tmp, a copy only we can read ("" = failed, said)
	tmp=$(mktemp "${TMPDIR:-/tmp}/toolbox-edit.XXXXXX" 2>/dev/null)
	if [[ -z $tmp ]] || ! { [[ -z $1 ]] || { wf_get "$1" && printf '%s' "$WF_OLD"; }; } >"$tmp"; then
		[[ -n $tmp ]] && rm -f -- "$tmp"
		tmp=""
		printf '  %s✖ %s could not be copied for the editor%s\n' "$RE" "$1" "$R"
		cli_done 1
		return 1
	fi
}

edit_target() { # row -> SF
	local k a
	SF=${Y_ARG[$1]}
	((SHEET == 1)) || return 0
	# A server stands in the file of the site that sends to it.
	SF=$C_CONF
	xf "$1" addr
	a=$V
	for ((k = 0; k < ${#Y_KEY[@]}; k++)); do
		[[ ${Y_SH[$k]} == 0 && ${Y_KIND[$k]} == "$BK":* && -n ${Y_ARG[$k]} ]] || continue
		xf "$k" target && [[ " $V " == *" $a "* || " $V " == *" ${Y_KEY[$1]%%/*} "* ]] && SF=${Y_ARG[$k]} && return 0
	done
}

do_edit() { # e / Enter : a scratch copy is edited, then written, tested and reloaded
	local f a again=0 rc
	ready && sel_gi || return
	case $SHEET in
	0) has_file "$GI" || return ;;
	1 | 2 | 5) ;;
	*)
		not_here e "edit works on sites, config files and pools"
		return
		;;
	esac
	cx "$GI"
	edit_target "$GI"
	f=$SF
	[[ $f == "(command line)" || -z $f ]] && return
	may "$f" || return
	term_open "Edit — $f"
	if ! unchanged "$f"; then
		term_close "$f changed since it was read: nothing written" "$YE"
		return
	fi
	scratch "$f" || {
		term_close "could not read $f" "$RE"
		return
	}
	while :; do
		GATE_READ=1 edit_file "$tmp"
		rc=$?
		if ((rc == 2)); then
			term_close "the editor could not be started" "$RE"
			break
		fi
		if r_root "$f" cat -- "$f" | cmp -s - "$tmp"; then
			printf '\n  unchanged — nothing to test.\n'
			term_close "${f##*/} unchanged"
			break
		fi
		show_diff "$f" "$tmp"
		# Somebody else may have written it while the editor was open.
		unchanged "$f" || {
			term_close "$f changed meanwhile: nothing written" "$YE"
			break
		}
		tx_begin
		tr_expect "$f" "$tmp"
		TX_STAY=1
		if tx_put "$tmp" "$f"; then
			tx_end "${f##*/} saved" && break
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
	rm -f -- "$tmp"
}

view_text() { # row|"" file : cleaned, secrets as ***
	{ if [[ -n $1 ]]; then site_text "$1"; else r_root "$2" cat -- "$2"; fi; } | clean
}
do_view() { # v
	ready && sel_gi || return
	case $SHEET in
	3 | 4) activate && return ;;
	0) has_file "$GI" || return ;;
	esac
	cx "$GI"
	edit_target "$GI"
	[[ -n $SF ]] || return
	term_open "View — $SF"
	if ((SHEET == 0)); then page view_text "$GI" ""; else page view_text "" "$SF"; fi
	term_close
}
all_files() { # every file of the proxy on screen, cleaned
	local i
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 2 && ${Y_KIND[$i]} == "$BK":* ]] || continue
		printf '=== %s (%s)\n\n' "${Y_ARG[$i]}" "${Y_VAL[$i]}"
		view_text "" "${Y_ARG[$i]}"
		printf '\n'
	done
}
version_text() {
	case $C_BE in
	apache)
		local h=$C_BIN
		[[ -x ${C_BIN%/*}/httpd ]] && h=${C_BIN%/*}/httpd
		"$h" -V 2>&1
		printf '\n'
		"$h" -M 2>&1
		;;
	caddy) "$C_BIN" version && "$C_BIN" list-modules ;;
	haproxy) "$C_BIN" -vv ;;
	*) "$C_BIN" version ;;
	esac 2>&1 | clean
}

clean_live() { # stdin : clean, line by line as they come
	local -a a=(awk)
	[[ $(awk -W version 2>&1 </dev/null) == *mawk* ]] && a=(awk -W interactive) # it waits for 4 KB else
	LC_ALL=C "${a[@]}" "$LIB_AWK"'{ sub(/\r$/, ""); gsub(/\t/, "    "); print cl(mask($0)); fflush() }'
}
follow_log() { r_root "$1" tail -n 50 -f "$1" | clean_live; }
log_block() { block_clean pb_file "$@"; } # the viewer's sources for a log (page_file, page_journal), cleaned
jr_block() { block_clean pb_journal "$@"; }
block_clean() { # source op cursor : not in a pipe, it sets variables
	local rc
	"$@" >"$BG_DIR/log.block"
	rc=$?
	clean <"$BG_DIR/log.block"
	return "$rc"
}
page_log() { # file
	if ((!ACT_ON)); then
		r_root "$1" cat -- "$1" | clean
		return
	fi
	if [[ ! -r $1 ]] && needs_sudo && ! as_root tail -c 1 -- "$1" >/dev/null; then
		PB_FOLLOW=() ACT_RES="${YE}not opened, it needs root$R"
		return 1
	fi
	# shellcheck disable=SC2034
	PB_FILE=$1 PB_PREP=0 PB_FIND=1
	page_blocks log_block end
}
do_follow() { # L, Enter on logs
	local f="" a="" k
	ready && sel_gi || return
	case $SHEET in
	0)
		xf "$GI" alog && f=$V
		xf "$GI" elog && a=$V
		f=${f//'${APACHE_LOG_DIR}'//var/log/apache2}
		a=${a//'${APACHE_LOG_DIR}'//var/log/apache2}
		[[ -n $f ]] || { f=$a && a=""; }
		;;
	3) f=${Y_ARG[$GI]} ;;
	5) xf "$GI" slowlog && f=$V ;;
	*)
		not_here L "logs work on sites, pools and the LOGS sheet"
		return
		;;
	esac
	if [[ ${Y_KIND[$GI]} == *:journal ]]; then
		term_open "Journal — $f"
		if ((ACT_ON)) && as_root journalctl -n 0 -q >/dev/null; then # the password is asked here
			PB_JC=(as_root journalctl --no-pager -q -o short-iso -u "$f")
			page_blocks jr_block end
		else page_journal as_root journalctl --no-pager -q -o short-iso -u "$f"; fi
		term_close
		return
	fi
	if [[ -z $f && $SHEET == 5 ]]; then
		for ((k = 0; k < ${#Y_KEY[@]}; k++)); do [[ ${Y_KIND[$k]} == fpm:error ]] && f=${Y_ARG[$k]}; done
	fi
	if [[ -n $a && $a != "$f" ]]; then
		term_open "Logs — ${Y_KEY[$GI]}"
		ask k "  (a)ccess or (e)rror log? " a
		[[ $k == [eE]* ]] && f=$a
	elif [[ -z $f ]]; then
		toast "${Y_KEY[$GI]} has no log file of its own — see the LOGS sheet" "$YE"
		return
	elif ! wf_there "$f"; then
		toast "$f does not exist yet" "$YE"
		return
	else term_open "Logs — $f"; fi
	PB_FOLLOW=(follow_log "$f")
	page_log "$f"
	term_close
}

do_clear_log() { # x
	local f
	if ((SHEET != 3)); then
		not_here x "emptying works on the LOGS sheet"
		return
	fi
	ready && sel_gi || return
	f=${Y_ARG[$GI]}
	if [[ ${Y_KIND[$GI]} == *:journal ]]; then
		toast "the journal cleans itself (the logs tool shows how)" "$YE"
		return
	fi
	if [[ ${Y_VAL[$GI]} == missing || ${Y_VAL[$GI]} == journal || $f == *syslog || $f == */messages ]]; then
		toast "$f is not there, or not this proxy's own" "$YE"
		return
	fi
	size_h "$GI" kb
	term_open "Empty log — $f"
	printf '  size : %s\n\n  The file is emptied in place: the proxy keeps writing to it, the old lines\n  are gone for good.\n\n' "$SZ"
	if ! confirm_yes "  Empty ${f##*/}? [y/N] "; then
		term_close "cancelled"
		return
	fi
	if wf_empty "$f"; then term_close "${f##*/} emptied" "$GR"; else term_close "could not empty ${f##*/}" "$RE"; fi
}

link_of() { # file -> LNKS, its links in sites-enabled, one per line (they may have other names)
	local l
	LNKS=""
	fv dir
	for l in "$V"/sites-enabled/*; do [[ -L $l && $l -ef $1 ]] && LNKS+="$l"$'\n'; done
}
links_off() { # file : its links go; other names than usual are noted beside its backups
	local l t note=""
	link_of "$1"
	[[ -n $LNKS ]] || return 1
	back_dir "$1"
	while IFS= read -r l; do
		[[ -n $l ]] || continue
		t=$(readlink "$l")
		[[ $l == */"${1##*/}" && $t == "../sites-available/${1##*/}" ]] || note+="${l##*/}|$t"$'\n'
		tx_unlink "$l" || return 1
	done <<<"$LNKS"
	[[ -z $GATE ]] || return 0
	rm -f -- "$WF_DIR/links" 2>/dev/null
	[[ -z $note ]] || { mkdir -p "$WF_DIR" && printf '%s' "$note" >"$WF_DIR/links"; } 2>/dev/null ||
		printf '  %sIts link had another name (%s); it comes back as %s.%s\n' "$YE" "${note%%|*}" "${1##*/}" "$R"
}
links_on() { # file : a link, or those that were there before
	local n t d ok=0
	fv dir
	d=$V/sites-enabled
	back_dir "$1"
	while IFS='|' read -r n t; do
		[[ -n $n && $n != */* && -n $t ]] || continue
		if [[ $t == /* ]]; then [[ $t -ef $1 ]] || continue; else [[ $d/$t -ef $1 ]] || continue; fi
		tx_link "$t" "$d/$n" || return 1
		ok=1
	done < <([[ -r $WF_DIR/links ]] && cat -- "$WF_DIR/links")
	((ok)) || tx_link "../sites-available/${1##*/}" "$d/${1##*/}"
}

site_toggle() { # row : on or off, the way this proxy does it
	local i=$1 k=${Y_KEY[$1]} f=${Y_ARG[$1]} st=${Y_VAL[$1]} how to=off ok=0 a b
	has_file "$i" && may "$f" || return
	xf "$i" how
	how=$V
	[[ $st == disabled ]] && to=on
	if [[ $how == "-" ]]; then
		toast "$k cannot be switched here: it is part of ${f##*/} (e edits it)" "$YE"
		cli_done 1
		return
	fi
	term_open "Switch $to — $k"
	printf '  file: %s\n\n' "$f"
	unchanged "$f" || {
		term_close "$f changed since it was read: nothing written" "$YE"
		return
	}
	if [[ $how == link || $how == file ]]; then shared "$i" "switches $to" || return; fi
	tx_begin
	if [[ $C_BE == traefik ]]; then
		routers_of "$f"
		if [[ $to == on ]]; then TR_NEW=$ROUTERS; else TR_GONE=$ROUTERS; fi
	fi
	case $how in
	link)
		if [[ $to == on ]]; then links_on "$f"; else links_off "$f"; fi && ok=1
		;;
	file) if [[ $to == on ]]; then tx_move "$f" "${f%.disabled}"; else tx_move "$f" "$f.disabled"; fi && ok=1 ;;
	*)
		xf "$i" at
		a=$V
		xf "$i" end
		b=$V
		if ! wf_get "$f"; then
			false
		elif [[ $how == word ]]; then
			xf "$i" off
			b=0
			[[ $to == on ]] && b=$V
			wf_new < <(word_text "$a" "$b")
		else wf_new < <(mark_text "$a" "$b" "$to"); fi && {
			tx_put "$TMPF" "$f" && ok=1
			rm -f -- "$TMPF"
		}
		;;
	esac
	if ((ok)); then tx_end "$k is $to"; else tx_fail "$k could not be switched"; fi
}

do_remove() { # d
	local i k f how n a b x name be=""
	on_sites d remove || return
	i=$GI
	k=${Y_KEY[$i]}
	f=${Y_ARG[$i]}
	if [[ ${Y_VAL[$i]} == broken ]]; then
		term_open "Remove the link $k"
		if confirm_yes "  Remove $f? [y/N] "; then
			tx_begin
			if tx_unlink "$f"; then tx_end "the link is gone"; else tx_fail "$f could not be removed"; fi
		else term_close cancelled; fi
		return
	fi
	has_file "$i" || return
	xf "$i" how
	how=$V
	xf "$i" n
	n=${V:-1}
	xf "$i" at
	a=${V:-0}
	xf "$i" end
	b=${V:-0}
	if [[ $how == "-" ]] || { [[ $BK == traefik ]] && ((n > 1)); }; then
		toast "$k shares ${f##*/} with other things: remove it there (e)" "$YE"
		cli_done 1
		return
	fi
	may "$f" || return
	term_open "Remove site — $k"
	# A file with more in it than this site keeps the rest.
	xf "$i" stray || :
	if ((n > 1)) || [[ $f == "$C_CONF" || ($V == 1 && $how == mark) ]]; then
		printf '  lines %s to %s of %s\n' "$a" "$b" "$f"
		x=part
	else
		printf '  file : %s\n' "$f"
		x=file
	fi
	xf "$i" names
	printf '  names: %s\n\n  A copy goes to %s; U brings it back.\n\n' "${V:--}" "$BACKUPS"
	unchanged "$f" || {
		term_close "$f changed since it was read: nothing removed" "$YE"
		return
	}
	if [[ $x == file ]]; then shared "$i" "takes away" removed || return; fi
	if [[ $BK == haproxy ]]; then
		# The backend that "new site" made with it goes too, when nothing else can use it.
		be=$(r_root "$f" cat -- "$f" | awk -v n="${k}_be" -v a="$a" -v b="$b" -v sec="$HAP_SEC" '
			{ sub(/#.*/, "") }
			$1 ~ sec { own = ($1 == "backend" && $2 == n); if (own) { h = 1; next } }
			own || (NR >= a && NR <= b) { next }
			index($0, n) || ($1 == "use_backend" && $2 ~ /%\[/) { u = 1 }
			END { if (h && !u) print n }')
		[[ -z $be ]] || printf '  %sIts backend %s goes too: nothing else uses it.%s\n\n' "$YE" "$be" "$R"
	fi
	ask_name name "  Type the name of the site to remove it: " "$k"
	if [[ $name != "$k" ]]; then
		term_close "nothing removed"
		return
	fi
	printf '\n'
	tx_begin
	[[ $BK == traefik && $f != *.disabled ]] && routers_of "$f" && TR_GONE=$ROUTERS
	if [[ $x == file ]]; then
		if [[ $how == link ]]; then
			link_of "$f"
			[[ -z $LNKS ]] || links_off "$f" || {
				tx_fail "the link could not be removed"
				return
			}
		fi
		if tx_del "$f"; then tx_end "$k removed"; else tx_fail "$f could not be removed"; fi
		return
	fi
	wf_get "$f" && wf_new < <(cut_text "$a" "$b" | if [[ -z $be ]]; then cat; else
		awk -v n="$be" -v sec="$HAP_SEC" '$1 ~ sec { off = ($1 == "backend" && $2 == n) } !off { print }'
	fi) || {
		term_close "nothing removed" "$RE"
		return
	}
	if [[ -n $TMPF ]] && tx_put "$TMPF" "$f"; then
		rm -f -- "$TMPF"
		tx_end "$k removed"
	else tx_fail "$f could not be written"; fi
}

add_site() { # name kind target hosts port entrypoint : every value was checked
	local p=$1
	wf_new < <(template "$@") || {
		term_close "nothing written" "$RE"
		return
	}
	tmp=$TMPF
	view_text "" "$tmp" | sed 's/^/    /'
	printf '\n'
	if confirm_yes "  Write it to $NEWF? [y/N] "; then
		printf '\n'
		tx_begin
		KIND=$2 TR_NEW=$1
		if site_write "$tmp" "$1" on; then
			case $2 in static | php) printf '  %sThe files belong in %s.%s\n' "$DI" "${3%% *}" "$R" ;; esac
			tx_end "$p created"
		else tx_fail "$NEWF could not be written"; fi
		KIND=""
	else term_close "nothing written"; fi
	rm -f -- "$tmp"
}

new_live() {
	form_off root 1
	form_off up 1
	form_off red 1
	form_off sock 1
	case $kind in
	proxy) form_off up 0 ;;
	redirect) form_off red 0 ;;
	php)
		form_off root 0
		form_off sock 0
		;;
	*) form_off root 0 ;;
	esac
}
new_target() { # -> target, from the fields of the form
	case $kind in
	proxy) target=$up ;;
	redirect) target=$red ;;
	php) target="$root $sock" ;;
	*) target=$root ;;
	esac
}
new_ok() { # form check of do_new
	local f
	new_target
	new_check "$name" "$kind" "$target" "$hosts" "$port" && return 0
	f=$BAD
	if [[ $f == target ]]; then
		case $kind in proxy) f=up ;; redirect) f=red ;; *) f=root ;; esac
	fi
	form_bad "$f" "$WHY"
	return 1
}
do_new() { # i
	local name kind target="" hosts port=80 root up red sock ep="" k="static|proxy|redirect|php" a u
	if ((SHEET != 0)); then
		not_here i "a new site works on the SITES sheet"
		return
	fi
	ready || return
	cx
	[[ $BK == haproxy || $BK == traefik ]] && k="proxy|redirect"
	WHY=""
	site_place "x$$" || {
		toast "$WHY" "$YE"
		return
	}
	term_open "New $BK site"
	form_new
	form_note "Tested before it goes live; a site that fails the test is taken away again."
	form_add name name text "" "for the file, e.g. shop"
	form_add kind type pick "" "" "$k"
	form_add hosts "host names" text "" "separated by a space"
	form_add up "goes to" text "$([[ $BK == haproxy ]] && echo 127.0.0.1:3000 || echo http://127.0.0.1:3000)" "$([[ $BK == apache ]] && echo "one address" || echo "several with a space between")"
	form_add root "web root" text "" "a folder that exists"
	a=""
	for u in /run/php/*.sock /run/php-fpm/*.sock; do [[ -S $u && -z $a ]] && a=$u; done
	form_add sock "php-fpm" text "${a:-127.0.0.1:9000}" "its socket or address"
	form_add red "redirect to" text "" "https://www.example.com"
	if [[ $BK == traefik ]]; then
		a=""
		fv eps
		for u in $V; do [[ ${u%%=*} == traefik ]] || a+="${a:+|}${u%%=*}"; done
		[[ -n $a ]] && form_add ep "entry point" pick "" "" "$a"
	else form_add port port text "$([[ $BK == haproxy ]] && echo 8080 || echo 80)" "$([[ $BK == caddy ]] && echo "443 = HTTPS, Caddy gets the certificate")"; fi
	form_run Continue new_ok new_live || {
		term_close "new site cancelled"
		return
	}
	new_target
	add_site "$name" "$kind" "$target" "$hosts" "$port" "$ep"
}

do_copy() { # C : the text of a site under a new name, switched off
	local i k f name h a
	on_sites C copy || return
	i=$GI
	has_file "$i" || return
	k=${Y_KEY[$i]}
	f=${Y_ARG[$i]}
	term_open "Copy site — $k"
	printf '  The copy is switched off: it still answers to the same names.\n\n'
	h=${k//[^A-Za-z0-9._-]/-}
	ask name "  new name     " "$h-copy"
	WHY="not a plain name"
	if ! ok_name "$name" || ! site_place "$name"; then
		printf '\n  %s%s%s\n' "$YE" "$WHY" "$R"
		term_close "nothing copied: $WHY" "$YE"
		return
	fi
	if [[ $BK == haproxy ]] && find_like "$name"; then
		term_close "$name is already there" "$YE"
		return
	fi
	[[ $BK == traefik && $f == *.toml* ]] && NEWF=${NEWF%.yml}.toml
	wf_get "$f" && wf_new < <(if [[ $BK == traefik ]]; then
		printf '%s' "$WF_OLD" # its services and middlewares stand elsewhere in it
	elif [[ $BK == haproxy ]]; then
		site_text "$i" old | awk -v n="$name" 'NR == 1 { print $1, n; print "\tdisabled"; next } $1 != "disabled" { print }'
	else site_text "$i" old; fi) && [[ -s $TMPF ]] || {
		term_close "nothing copied" "$RE"
		return
	}
	tmp=$TMPF
	ask a "  Edit the copy now (names, ports)? [Y/n] " y
	[[ $a == [nN]* ]] || GATE_READ=1 edit_file "$tmp"
	printf '\n'
	tx_begin
	TR_SKIP="t switches it on"
	a=off
	[[ $BK == haproxy ]] && a=on # it says "disabled" itself
	if site_write "$tmp" "$name" $a; then tx_end "$name written, switched off"; else tx_fail "$NEWF could not be written"; fi
	rm -f -- "$tmp"
}

relink() { # links old-name new-name : the links again, to the new name of the file
	local l n
	while IFS= read -r l; do
		[[ -n $l ]] || continue
		n=${l##*/}
		[[ $n == "$2" ]] && n=$3 # a name of its own (010-shop.conf) says the order: it stays
		tx_link "../sites-available/$3" "${l%/*}/$n" || return 1
	done <<<"$1"
}
do_rename() { # n
	local i k f how name old d ext a
	on_sites n rename || return
	i=$GI
	has_file "$i" || return
	k=${Y_KEY[$i]}
	f=${Y_ARG[$i]}
	xf "$i" how
	how=$V
	case $how in
	link | file) old=${f##*/} old=${old%.disabled} ext=.${old##*.} old=${old%.*} ;;
	word) old=$k ;;
	*)
		toast "$k is named by its address: change it with e" "$YE"
		return
		;;
	esac
	may "$f" || return
	term_open "Rename — $old"
	ask name "  new name     " "$old"
	if [[ -z $name || $name == "$old" ]]; then
		term_close unchanged
		return
	fi
	WHY="not a plain name"
	if ! ok_name "$name"; then
		term_close "$WHY" "$YE"
		return
	fi
	unchanged "$f" || {
		term_close "$f changed since it was read: nothing renamed" "$YE"
		return
	}
	printf '\n'
	tx_begin
	if [[ $how == word ]]; then
		if find_like "$name"; then
			term_close "$name is already there" "$YE"
			return
		fi
		xf "$i" at
		a=$V
		# The second word: a comment may follow it.
		wf_get "$f" && wf_new < <(printf '%s' "$WF_OLD" | awk -v a="$a" -v n="$name" 'NR == a && match($0, /^[ \t]*[a-z]+[ \t]+/) { h = substr($0, 1, RLENGTH); t = substr($0, RLENGTH + 1); sub(/^[^ \t\r#]+/, n, t); $0 = h t } { print }' | same_end) || {
			term_close "nothing renamed" "$RE"
			return
		}
		if tx_put "$TMPF" "$f"; then tx_end "$old is now $name"; else tx_fail "$f could not be written"; fi
		rm -f -- "$TMPF"
		return
	fi
	d=${f%/*}/$name$ext
	[[ $f == *.disabled ]] && d+=.disabled
	if [[ $C_BE == traefik ]]; then
		TR_SKIP="the names of its routers stay"
		[[ $f == *.disabled ]] && TR_SKIP="it is switched off"
	fi
	LNKS=""
	[[ $how == link ]] && link_of "$f"
	a=$LNKS
	if { [[ -z $a ]] || links_off "$f"; } && tx_move "$f" "$d" && relink "$a" "${f##*/}" "$name$ext"; then
		tx_end "$old is now $name"
	else tx_fail "$old could not be renamed"; fi
}

do_import() { # I : a file you already have, as a site
	local src name ext w en=on a
	if ((SHEET != 0)); then
		not_here I "import works on the SITES sheet"
		return
	fi
	ready || return
	cx
	WHY=""
	site_place "x$$" || {
		toast "$WHY" "$YE"
		return
	}
	term_open "Import a site for $BK"
	printf '  %s gets a copy of the file you pick; the file itself stays as it is.\n\n' "$BK"
	if ! pick_file src "$PWD" '*'; then
		term_close "import cancelled"
		return
	fi
	[[ -f $src && -r $src ]] || {
		term_close "$src cannot be read" "$YE"
		return
	}
	w=$(LC_ALL=C tr -d '\011\012\015\040-\176\200-\377' <"$src" | wc -c)
	((w == 0)) || {
		term_close "not a text file: ${src##*/}" "$YE"
		return
	}
	case $BK in
	apache) grep -qi '^[[:space:]]*<VirtualHost' "$src" || WHY="no <VirtualHost> in it" ;;
	haproxy) if grep -qE '^(global|defaults)' "$src"; then WHY="a whole haproxy.cfg: import only its frontend and backend sections"; elif ! grep -qE '^(frontend|listen|backend)' "$src"; then WHY="no frontend, backend or listen section in it"; fi ;;
	caddy) grep -q '{' "$src" || WHY="no site block in it" ;;
	traefik) grep -qE '^\[?(http|tcp|udp|tls)' "$src" || WHY="no dynamic Traefik config (http:, tcp:)" ;;
	esac
	if [[ -n $WHY ]]; then
		printf '\n  %s%s: %s%s\n' "$YE" "${src##*/}" "$WHY" "$R"
		term_close "not imported: $WHY" "$YE"
		return
	fi
	name=${src##*/} name=${name%.*} name=${name//[^A-Za-z0-9._-]/-}
	ask name "  name of the site  " "$name"
	WHY="not a plain name"
	if ! ok_name "$name" || ! site_place "$name"; then
		term_close "not imported: $WHY" "$YE"
		return
	fi
	ext=${src##*.}
	[[ $BK == traefik && $ext == toml ]] && NEWF=${NEWF%.yml}.toml
	scratch "$src" || {
		term_close "not imported" "$RE"
		return
	}
	printf '\n'
	view_text "" "$tmp" | sed 's/^/    /' | act_list
	printf '\n'
	if confirm_yes "  Add it to $NEWF and switch it on? [y/N] "; then
		printf '\n'
		tx_begin
		if [[ $BK == traefik ]]; then tr_names "$tmp" && TR_NEW=$ROUTERS; fi
		if site_write "$tmp" "$name" on; then tx_end "$name imported"; else tx_fail "$NEWF could not be written"; fi
	else term_close "import cancelled"; fi
	rm -f -- "$tmp"
}

# --- HAProxy's servers, through its socket
ha_ask() { # command : its answer
	PRIV=() USOCK=$F_usock
	[[ -n $SUDO ]] && PRIV=(sudo)
	sock_talk "$F_haproxy_sock" hap_print "$1"
}
ha_send() { # command : no answer means it worked
	local a
	a=$(ut_tmo 6 ha_ask "$1") || {
		printf 'no answer from %s\n' "$F_haproxy_sock"
		return 1
	}
	a=${a//$'\n'/ }
	[[ -z ${a// /} ]] || {
		printf '%s\n' "$a" | clean
		return 1
	}
}
ha_ready() { # row : 0 = its server can be changed at runtime ; else said
	if [[ $BK != haproxy ]]; then
		toast "$BK has no switch for one server: edit the config (e)" "$YE"
	elif ! xf "$1" live || [[ $V != 1 ]]; then
		fv why
		toast "no live state: ${V:-HAProxy does not answer}" "$YE"
	elif [[ $F_haproxy_adm != admin ]]; then
		toast "its socket is read-only: \"stats socket $F_haproxy_sock level admin\" in the global section" "$YE"
	elif [[ ! ${Y_KEY[$1]} =~ ^[A-Za-z0-9_.:-]+/[A-Za-z0-9_.:-]+$ ]]; then
		toast "a name this tool does not send to the socket" "$YE"
	else return 0; fi
	cli_done 1
	return 1
}
ha_left() { # backend server -> LEFT, how many others would take its visitors (weight 0 takes none) ; -1 = no answer
	LEFT=$(ut_tmo 6 ha_ask "show stat" | LC_ALL=C awk "$LIB_AWK$STAT_AWK" | awk -F'\034' -v b="$1" -v s="$2" '$2 == b && $3 != "BACKEND" && $3 != "FRONTEND" && $3 != s && $6 + 0 > 0 && ($4 ~ /^UP/ || $4 == "no check" || $4 == "OPEN") { n++ } $2 == b { h = 1 } END { print h ? n + 0 : -1 }')
	[[ $LEFT =~ ^[0-9]+$ ]]
}
ha_guard() { # backend server question : 0 = go on. Counted now, not by the scan, and again after the answer
	local name="" asked=0
	while :; do
		if ! ha_left "$1" "$2"; then
			cli_done 1
			term_close "HAProxy does not answer: nothing changed" "$RE"
			return 1
		fi
		if ((LEFT == 0)) && [[ $name != "$1" ]]; then
			printf '  %sNo other server of %s is ready: its visitors get an error (503).%s\n\n' "$RE" "$1" "$R"
			ask_name name "  Type the name of the backend to go on: " "$1"
			if [[ $name != "$1" ]]; then
				term_close "nothing changed"
				return 1
			fi
		elif ((LEFT > 0 && !asked)); then
			if ! confirm_yes "  $3 ($LEFT other ready)? [y/N] "; then
				term_close "nothing changed"
				return 1
			fi
			asked=1
		else break; fi
	done
	printf '\n'
}
do_state() { # row [state]
	local i=$1 to=${2:-} k=${Y_KEY[$1]} be srv st
	ha_ready "$i" || return
	be=${k%%/*} srv=${k#*/} st=${Y_VAL[$i]}
	term_open "Server $k"
	printf '  now  : %s\n  drain: no new sessions, the running ones finish\n  maint: off at once, no health checks\n\n' "$st"
	if [[ -z $to ]]; then
		form_new
		form_add to state pick "$([[ $st == MAINT* || $st == DRAIN* ]] && echo ready || echo drain)" "" "ready|drain|maint"
		form_run Set || {
			term_close cancelled
			return
		}
	fi
	needs_sudo && [[ -n $SUDO ]] && { as_root true || {
		term_close "sudo failed" "$RE"
		return
	}; }
	if [[ $to != ready ]]; then ha_guard "$be" "$srv" "Set $k to $to" || return; fi
	if run_shown ha_send "set server $k state $to"; then
		printf '  %sUntil HAProxy is reloaded: a reload reads the config again.%s\n' "$DI" "$R"
		term_close "$k is set to $to" "$GR"
	else term_close "$k was not changed" "$RE"; fi
}
weight_ok() { local LC_ALL=C; [[ $w =~ ^[0-9]{1,3}$ ]] && ((10#$w <= 256)) && return 0; form_bad w "0 to 256"; return 1; }
do_weight() { # row [weight]
	local i=$1 w=${2:-} k=${Y_KEY[$1]} old
	ha_ready "$i" || return
	xf "$i" weight
	old=${V:-1}
	term_open "Weight of $k"
	if [[ -z $w ]]; then
		form_new
		form_note "A server with weight 20 gets twice as many requests as one with 10; 0 gets none."
		form_add w weight text "$old" "0 to 256"
		form_run Set weight_ok || {
			term_close cancelled
			return
		}
	fi
	if ((10#$w == 0)); then ha_guard "${k%%/*}" "${k#*/}" "0 means no new requests for $k. Go on" || return; fi
	if run_shown ha_send "set server $k weight $((10#$w))"; then
		printf '  %sUntil HAProxy is reloaded; the config keeps %s.%s\n' "$DI" "$old" "$R"
		term_close "$k has weight $((10#$w))" "$GR"
	else term_close "$k was not changed" "$RE"; fi
}

# --- The programs themselves
service_toggle() { # start|stop
	local v=$1 n=$C_BE
	[[ $n == fpm ]] && n=php-fpm
	if ! svc_cmd "$v"; then
		toast "no service manager here starts or stops $n: use what started it" "$YE"
		cli_done 1
		return
	fi
	term_open "$n — $v"
	if [[ $v == start ]]; then
		if ! run_test; then
			cli_done 1
			term_close "the config test fails: not started" "$RE"
			return
		fi
	elif ! confirm_yes "  Stop $n? Nothing behind it can be reached then. [y/N] "; then
		term_close "nothing changed"
		return
	fi
	if run_shown clean_run "${SC[@]}"; then term_close "$n ${v/stop/stopp}ed" "$GR"; else term_close "could not $v $n" "$RE"; fi
}
do_toggle() { # t
	ready && sel_gi || return
	cx "$GI"
	case $SHEET in
	0)
		cx
		site_toggle "$GI"
		;;
	1) do_state "$GI" ;;
	4 | 5) if [[ $C_RUN == running ]]; then service_toggle stop; else service_toggle start; fi ;;
	*) not_here t "on/off works on sites, servers and the service" ;;
	esac
}
cx_sel() { # the program of the selection, or of the proxy on screen
	ready || return 1
	if sel_gi && ((SHEET != 4)); then cx "$GI"; else cx; fi
}
do_test() { # T
	cx_sel || return
	if [[ $C_BE == traefik ]]; then
		toast "Traefik has no config test: SITES shows what its API says of each router" "$YE"
		cli_done 1
		return
	fi
	term_open "Config test"
	if ! test_cmd; then
		cli_done 1
		term_close "no $C_BE program found here" "$RE"
		return
	fi
	run_test
	cli_done "$RC"
	if ((RC == 0)); then term_close "the config test passes" "$GR"; else term_close "the config test fails — see the output" "$RE"; fi
}
do_reload() { # R : test, then reload only when it passed
	cx_sel || return
	if [[ $C_BE == traefik ]]; then
		toast "Traefik takes changes of its dynamic files by itself; its static file needs a restart" "$YE"
		cli_done 1
		return
	fi
	if [[ $C_RUN != running ]]; then
		toast "${C_BE/fpm/php-fpm} does not run — t on its row starts it" "$YE"
		cli_done 1
		return
	fi
	if ! svc_cmd reload; then
		toast "this tool does not know how ${C_BE/fpm/php-fpm} was started" "$YE"
		cli_done 1
		return
	fi
	term_open "Test + reload"
	if ! run_test; then
		cli_done 1
		term_close "the config test fails: nothing was reloaded" "$RE"
	elif ! ports_free; then
		cli_done 1
		term_close "nothing was reloaded: $PF_WHY" "$RE"
	else
		reload_now
		case $? in
		0) term_close "${C_BE/fpm/php-fpm} reloaded${LIVE_WHY}" "$GR" ;;
		2) term_close "${C_BE/fpm/php-fpm}: the reload is $LIVE_WHY" "$YE" ;;
		*)
			cli_done 1
			term_close "${C_BE/fpm/php-fpm}: $LIVE_WHY. Look at its log; U brings an older config back" "$RE"
			;;
		esac
		TX_LIVE=0
	fi
}

# --- U : backups
back_path() { # folder-name -> V, the path it stands for
	V=${1//%3A/:}
	V=${V//%25/$'\001'}
	V=${V//%//}
	V=${V//$'\001'/%}
}
do_restore() { # U : one of the copies this tool made
	local f="" d n pick="" list="" new=0
	ready || return
	if sel_gi && ((SHEET == 0 || SHEET == 2 || SHEET == 5)); then f=${Y_ARG[$GI]}; fi
	if [[ -n $f ]]; then
		back_dir "$f"
		for n in $(ls -1r "$WF_DIR" 2>/dev/null); do [[ $n == "${f##*/}".[0-9]* ]] && list+="${list:+|}${n#"${f##*/}".}  $f"; done
	fi
	if [[ -z $list ]]; then # of every file, also of a removed one
		while IFS= read -r n; do list+="${list:+|}$n"; done < <(
			for d in "$BACKUPS"/%*; do
				[[ -d $d ]] || continue
				back_path "${d##*/}"
				for n in "$d/${V##*/}".[0-9]*; do [[ -f $n ]] && printf '%s  %s\n' "${n#"$d/${V##*/}".}" "$V"; done
			done | sort -r | head -40
		)
	fi
	if [[ -z $list ]]; then
		toast "no backups yet: one is made before every change" "$TX"
		return
	fi
	term_open "Restore a file"
	form_new
	form_note "Newest first. The file as it is now is backed up too."
	form_add pick backup pick "" "date-time and the file" "$list"
	form_run Show || {
		term_close unchanged
		return
	}
	f=${pick#*  }
	back_dir "$f"
	n=$WF_DIR/${f##*/}.${pick%%  *}
	wf_open "$n" || {
		term_close "nothing changed: the backup cannot be read" "$RE"
		return
	}
	cx
	# The proxy it belongs to, when another one is on screen.
	for d in $PROXIES; do case $f in *"/$d"/* | *"/$d"2/*) [[ " $F_avail " == *" $d "* ]] && BK=$d && cx ;; esac; done
	for ((d = 0; d < ${#Y_KEY[@]}; d++)); do
		[[ ${Y_SH[$d]} == 2 && ${Y_ARG[$d]} == "$f" ]] || continue
		if [[ ${Y_KIND[$d]} == fpm:* ]]; then cx "$d"; else BK=${Y_KIND[$d]%%:*} && cx; fi
	done
	if ! wf_may "$f"; then
		rm -f -- "$TMPF"
		cli_done 1
		term_close "$WF_WHY" "$RE"
		return
	fi
	wf_there "$f" || new=1
	if ((new)); then
		printf '  %s is gone; this copy would put it back:\n\n' "$f"
		view_text "" "$TMPF" | sed 's/^/    /' | act_list
	else show_diff "$f" "$TMPF"; fi
	if ! confirm_yes "  Put this copy back? [y/N] "; then
		term_close unchanged
		return
	fi
	printf '\n'
	tx_begin
	tr_expect "$f" "$TMPF"
	if tx_put "$TMPF" "$f"; then tx_end "${f##*/} is back"; else tx_fail "$f could not be written"; fi
	rm -f -- "$TMPF"
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		if ((SHEET == 0)) && [[ -n $BK ]]; then do_new; else action_busy || start_scan refreshed; fi
		return
	fi
	case $SHEET in
	0)
		if [[ ${Y_VAL[$GI]} == broken ]]; then do_remove; else do_edit; fi
		;;
	1) if [[ $PRIM == drain* ]]; then ready && { cx || :; } && do_state "$GI"; else do_edit; fi ;;
	2) do_edit ;;
	3) do_follow ;;
	4)
		case $GI in
		0) do_toggle ;;
		1) do_reload ;;
		2) do_test ;;
		3)
			ready || return
			term_open "Config of $BK"
			page all_files
			term_close
			;;
		4)
			ready || return
			cx || {
				toast "no $BK program found here" "$RE"
				return
			}
			term_open "Version of $BK"
			page version_text
			term_close
			;;
		esac
		;;
	5) if [[ ${Y_KIND[$GI]} == fpm:master ]]; then do_reload; else do_edit; fi ;;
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
	KEY:w)
		if ((SHEET != 1)); then not_here w "a weight belongs to a server (BACKENDS)"; elif ready && sel_gi; then do_weight "$GI"; fi
		;;
	KEY:R) do_reload ;;
	KEY:T) do_test ;;
	KEY:U) do_restore ;;
	KEY:X) do_next ;;
	KEY:S) do_sudo ;;
	KEY:O) sheet_jump "opens the ssl tool for a site with a certificate" ;;
	KEY:r) action_busy || start_scan "rescanned" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_FILES_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'proxy: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_site() { # name [whole] -> GI, on its proxy ; 1 = said. whole: two sites of one file are one
	local n=$1 i hit=-1 c=0 b=${PROXY_BACKEND:-}
	case $n in apache/* | caddy/* | haproxy/* | traefik/*) b=${n%%/*} n=${n#*/} ;; esac
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 0 && ${Y_KEY[$i]} == "$n" ]] || continue
		[[ -z $b || ${Y_KIND[$i]} == "$b":* ]] || continue
		if [[ -n ${2:-} ]] && ((hit >= 0)) && [[ ${Y_ARG[$i]} == "${Y_ARG[$hit]}" ]] && xf "$i" how && [[ $V == link || $V == file ]]; then continue; fi
		hit=$i c=$((c + 1))
	done
	if ((c > 1)); then
		cli_bad "$c sites are named $n: say which proxy (apache/$n, caddy/$n, …) or use the tool"
	elif ((hit < 0)); then
		cli_bad "no site named \"$n\" (see --list)"
	else
		BK=${Y_KIND[$hit]%%:*}
		SHEET=0
		build_list
		cli_sel "$hit" && sel_gi
	fi
}
cli_prog() { # [name] -> SHEET and selection for test, reload, start, stop ; 1 = said
	local i n=${1:-$BK}
	if [[ $n == fpm* || $n == php-fpm* ]]; then
		SHEET=5
		build_list
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_KIND[$i]} == fpm:master ]] || continue
			xf "$i" ver
			[[ $n == fpm || $n == php-fpm || $n == "fpm$V" || $n == "php-fpm$V" ]] || continue
			cli_sel "$i" && cx "$i" && return 0
		done
		cli_bad "no $n here"
		return 1
	fi
	if [[ -z ${1:-} && $F_avail == *" "* && -z ${PROXY_BACKEND:-} ]]; then
		cli_bad "say which: ${F_avail// / | } | fpm"
	elif [[ -z $n || " $F_avail " != *" $n "* ]]; then
		cli_bad "${n:-a proxy} is not installed here (found: ${F_avail:-none})"
	else
		BK=$n
		SHEET=4
		build_list
		cx
		return 0
	fi
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 a=${2:-} i n ep=""
	scan_now
	case $v in
	test | reload | start | stop)
		cli_prog "$a" || return
		case $v:$C_RUN in
		test:*) do_test ;;
		reload:*) do_reload ;;
		start:running) cli_same "it already runs" ;;
		stop:stopped) cli_same "it does not run" ;;
		*) service_toggle "$v" ;;
		esac
		;;
	enable | disable)
		cli_site "$a" whole || return
		if [[ $v == enable && ${Y_VAL[$GI]} == broken ]]; then
			cli_bad "$a is only a link to a file that is gone: \"remove $a\" takes it away"
			return
		fi
		if [[ ${v}d == "${Y_VAL[$GI]}" ]] || [[ $v == enable && ${Y_VAL[$GI]} != disabled ]]; then
			cli_same "$a is already ${v}d"
		else
			cx
			cli_ok "$v $a, and reload $BK when its config test passes?" && site_toggle "$GI"
		fi
		;;
	remove) cli_site "$a" && do_remove ;;
	server | weight)
		if [[ $v == server && $3 != ready && $3 != drain && $3 != maint ]]; then
			cli_bad "a state is ready, drain or maint"
			return
		fi
		if [[ $v == weight ]] && { [[ ! $3 =~ ^[0-9]{1,3}$ ]] || ((10#$3 > 256)); }; then
			cli_bad "a weight is 0 to 256"
			return
		fi
		[[ " $F_avail " == *" haproxy "* ]] || {
			cli_bad "HAProxy is not installed here"
			return
		}
		BK=haproxy SHEET=1
		build_list
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == 1 && ${Y_KIND[$i]} == haproxy:* && ${Y_KEY[$i]} == "$a" ]] || continue
			cx
			if [[ $v == server ]]; then do_state "$i" "$3"; else do_weight "$i" "$3"; fi
			return
		done
		cli_bad "no server \"$a\" (BACKEND/SERVER, see --list)"
		;;
	add)
		cli_prog "" || return
		SHEET=0
		[[ ${5:-} == "*" ]] && set -- "$1" "$2" "$3" "$4" "" "${6:-}" # no host name: any
		n=${6:-80}
		[[ $BK == haproxy && -z ${6:-} ]] && n=8080
		if [[ $BK == traefik && -n ${6:-} ]]; then
			for i in $F_traefik_eps; do [[ ${i##*=} == "$6" || ${i%%=*} == "$6" ]] && ep=${i%%=*}; done
			[[ -n $ep ]] || {
				cli_bad "Traefik has no entry point on $6 (${F_traefik_eps:-none known})"
				return
			}
		fi
		if new_check "$2" "$3" "$4" "${5:-}" "$n"; then
			term_open "New $BK site"
			add_site "$2" "$3" "$4" "${5:-}" "$n" "$ep"
		else cli_bad "$BAD: $WHY"; fi
		;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local b k
	need_libs --check || return 3
	ck_begin proxy "$@" || return "$CK_RC"
	scan_now
	rw_check
	for b in $PROXIES; do # known names, nothing to say
		for k in service config; do [[ " ${RC_NM[*]:-} " == *" $b-$k "* ]] || ck_add na "$b-$k" "$b is not installed here"; done
	done
	[[ " ${RC_NM[*]:-} " == *" fpm"* ]] || ck_add na fpm "no php-fpm here"
	ck_end
}

print_json() { # --list --json
	local i s b k
	local -a w
	need_libs --json || return 1
	scan_now
	js_open proxy
	js_table proxies
	for b in $F_avail; do
		w=(name "$b")
		for k in ver run test conf unit why; do
			s="F_${b}_$k"
			w+=("${k/ver/version}" "${!s}")
		done
		js_row "${w[@]}"
	done
	for ((s = 0; s < SHEETS; s++)); do
		((s == 4)) && continue
		js_table "$(printf '%s' "${SHEET_FULL[$s]}" | tr '[:upper:]' '[:lower:]')"
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$s" ]] || continue
			w=(proxy "${Y_KIND[$i]%%:*}" kind "${Y_KIND[$i]#*:}" name "${Y_KEY[$i]}" state "${Y_VAL[$i]}" file "${Y_ARG[$i]}")
			case $s in
			0) for k in listen names target root redir php tls cert err; do xf "$i" $k && w+=("$k" "$V"); done ;;
			1) for k in addr weight cur total check role; do xf "$i" $k && w+=("$k" "$V"); done ;;
			5) for k in ver listen pm pm.max_children active_processes total_processes max_children_reached listen_queue; do xf "$i" $k && w+=("$k" "$V"); done ;;
			esac
			js_row "${w[@]}" note "${Y_NOTE[$i]}"
		done
	done
	js_close
}

print_plain() {
	local i s b
	need_libs --list || return 1
	printf '\n  %s %s\n' "PROXY" "$TOOLBOX_VERSION"
	scan_now
	for b in $PROXIES; do
		BK=$b
		if [[ " $F_avail " != *" $b "* ]]; then
			fv box
			printf '\n  %-9s not installed here%s\n' "$b" "${V:+ (it runs in a container: see the docker tool)}"
			continue
		fi
		fv ver
		s=$V
		fv run
		printf '\n  %-9s %s, %s' "$b" "${s:-version not known}" "$V"
		fv test
		[[ -n $V ]] && printf ', config test: %s' "$V"
		printf '\n'
		fv msg
		[[ -n $V ]] && printf '            %s\n' "$V"
		fv why
		[[ -n $V ]] && printf '            %s\n' "$V"
	done
	for ((s = 0; s < SHEETS; s++)); do
		((s == 4)) && continue
		printf '\n  %s\n' "${SHEET_FULL[$s]}"
		b=0
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$s" ]] || continue
			b=1
			printf '  %-8s %-34s %-14s %s\n' "${Y_KIND[$i]%%:*}" "${Y_KEY[$i]}" "${Y_VAL[$i]}" "$(((s == 2 || s == 3)) && echo "${Y_ARG[$i]}" || echo "${Y_NOTE[$i]}")"
		done
		((b)) || printf '  none\n'
	done
	printf '\n  %s\n\n' "Run ./cli.sh proxy in a terminal for the interactive UI."
}

usage() { # header lines 5-18 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 18)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} ]]; then
		printf 'proxy: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'proxy: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="PROXY"
	TUI_DWG="PRX-029"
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
			act_cli proxy "$@"
			exit $?
		fi
		printf 'proxy: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
