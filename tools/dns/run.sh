#!/usr/bin/env bash
# ============================================================================
#  DNS  (part of CLI TOOLBOX; shows the toolbox release version)
#  DNS zones and records at your provider, what the world sees of them, local resolvers
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-5  sheet     Enter  read a provider / open a zone
#         i add   e edit   d delete   C duplicate   U undo the last change
#         D export the zone as a BIND file   I import one   T ask the servers   y copy
#         r read again   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  providers with a key, local resolvers, history: asks nobody
#         --list ZONES [--json]  the zones, from every provider that has a key
#         --list ZONE [--json]   the records of one zone, from its provider
#         --check [NAME]…   provider, delegation, spf, dmarc, mx, local; exit 0-3
#         -h / --help  this
#  Env    DNS_ZONES="example.com …"  --check asks only the public resolvers for these
#         DNS_DKIM="google selector1 …"  DKIM selectors to look for
#         DNS_TIMEOUT=30 (s per request)   DNS_BULK=50 (records one import may add)
#  Needs  curl; the keys are the ones the ssl tool keeps in acme.sh's account.conf
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "DNS needs bash."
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
HIST="${DNS_HISTORY:-$SCRIPT_DIR/history.log}"

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
for _l in tui util check net rows dnskeys; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

[[ ${DNS_TIMEOUT:-} =~ ^[1-9][0-9]{0,2}$ ]] || DNS_TIMEOUT=30
[[ ${DNS_BULK:-} =~ ^[1-9][0-9]{0,2}$ ]] || DNS_BULK=50
DNS_DKIM=${DNS_DKIM:-google selector1 selector2 default k1 s1 mail}

# --- State ------------------------------------------------------------------
SHEETS=5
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
TUI_NAME="DNS"
SUBTITLE="zones, records and what the world sees"
SHEET_FULL=(ZONES RECORDS CHECKS LOCAL HISTORY)
SHEET_ABBR=(ZONE REC CHK LOC HIST)
SHEET_COUNTED=(1 1 0 1 1)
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
JOB="" # zones | records | checks | local
BUSY_MSG=""
SCAN_MSG=""
CNT=(0 0 0 0 0)
FACTS="end"
TD=""
# Every sheet is read on its own; its rows stay until it is read again.
Z_TWICE=0 W_KEEP=0 W_OK=0 SSHN="" H_BAD=0
DAL=() RP_L=() W_L=() LN=()
P_ACCT="" P_ZONES="" P_CHECKS="" P_LOCAL="" P_HIST=""
ZP=""                           # providers whose zones were asked for
Z_P="" Z_ID="" Z_N="" Z_ST=""   # the open zone
R_L=()                          # its records, one line each
UL="" UW=""
H_L=()                          # the last state of every change

# --- Providers ----------------------------------------------------------------
# A record is one line, fields split by \037: id, type, name (relative, "@" is the
# zone itself), ttl (1 = automatic), priority, proxied (0 / 1 / empty), value, the
# provider's own spelling (Route 53), and why the tool must not change it.
# TXT values are the plain text, without quotes; hosts have no dot at the end; an
# SRV value is "weight port target", a CAA value is: 0 issue "ca.example".
S=$'\037'
PROVS="cloudflare digitalocean godaddy linode vultr porkbun namecheap route53"

prov_vars() { # provider -> PVV, the variables it needs
	case $1 in
	cloudflare) PVV="CF_Token" ;;
	digitalocean) PVV="DO_API_KEY" ;;
	godaddy) PVV="GD_Key GD_Secret" ;;
	linode) PVV="LINODE_V4_API_KEY" ;;
	vultr) PVV="VULTR_API_KEY" ;;
	porkbun) PVV="PORKBUN_API_KEY PORKBUN_SECRET_API_KEY" ;;
	namecheap) PVV="NAMECHEAP_USERNAME NAMECHEAP_API_KEY NAMECHEAP_SOURCEIP" ;;
	*) PVV="AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY" ;;
	esac
}
prov_label() { # provider -> PL, its name
	local i
	PL=$1
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do [[ ${PV_ID[$i]} == "$1" ]] && PL=${PV_NAME[$i]}; done
}
prov_keys() { # provider -> K1 K2 K3 ; 1 = no complete key. Never print them.
	local v n=0
	K1="" K2="" K3=""
	prov_vars "$1"
	for v in $PVV; do
		acct_get "$v" || return 1
		[[ $AGV == *[[:cntrl:]]* ]] && return 1
		n=$((n + 1))
		printf -v "K$n" '%s' "$AGV"
	done
}
cesc() { # var text : quoted for a curl config line
	local q=${2//\\/\\\\}
	q=${q//\"/\\\"}
	printf -v "$1" '%s' "$q"
}
# The address of a test server, on this machine only: a key must not leave it by accident.
test_base() { [[ ${DNS_TEST_API:-} =~ ^http://127\.0\.0\.1:[0-9]+$ ]]; }

run_curl() { # stdin: curl config ; AB the answer, AC its HTTP code, AX curl's exit code
	local o
	local -a p=(--proto '=https')
	test_base && p=(--proto '=http' --noproxy '*')
	# -q: ~/.curlrc could switch the certificate check off. The key comes in through
	# stdin: not in the arguments, not in a file. The answer stays in memory: a full
	# temporary folder must not cut it short.
	AC="" AX=0 AB=""
	{ o=$(exec curl -q -g -sS "${p[@]}" --connect-timeout 10 -m "$DNS_TIMEOUT" --max-filesize 30000000 -w '\n%{http_code}' -K - 2>/dev/null); } 2>/dev/null || AX=$?
	AC=${o##*$'\n'}
	AB=${o%$'\n'*}
	[[ $AC =~ ^[1-5][0-9][0-9]$ ]] || AC=""
	return 0
}

api() { # provider method path [json] -> 0 = done ; else AE says why, AU: 0 never sent, 1 not clear, 2 the provider said no
	local p=$1 m=$2 u=$3 d=${4:-} h a b base
	AE="" AU=0 AB=""
	prov_label "$p"
	prov_keys "$p" || {
		AE="$PL: no key in ${ACCT##*/}"
		return 1
	}
	cesc a "$K1"
	cesc b "$K2"
	case $p in
	cloudflare) base=https://api.cloudflare.com/client/v4 h="Authorization: Bearer $a" ;;
	digitalocean) base=https://api.digitalocean.com h="Authorization: Bearer $a" ;;
	godaddy) base=https://api.godaddy.com h="Authorization: sso-key $a:$b" ;;
	linode) base=https://api.linode.com h="Authorization: Bearer $a" ;;
	vultr) base=https://api.vultr.com h="Authorization: Bearer $a" ;;
	porkbun) base=https://api.porkbun.com/api/json/v3 h="X-API-Key: $a" ;;
	namecheap) base=https://api.namecheap.com h="Accept: application/xml" ;;
	*) return 1 ;;
	esac
	test_base && base="$DNS_TEST_API/$p"
	run_curl < <(
		printf 'url = "%s"\nrequest = "%s"\nheader = "%s"\n' "$base$u" "$m" "$h"
		[[ $p == porkbun ]] && printf 'header = "X-Secret-API-Key: %s"\n' "$b"
		if [[ $p == namecheap ]]; then
			cesc h "$K3"
			printf 'data-urlencode = "ApiUser=%s"\ndata-urlencode = "UserName=%s"\ndata-urlencode = "ApiKey=%s"\ndata-urlencode = "ClientIp=%s"\n' "$a" "$a" "$b" "$h"
			printf 'data = "%s"\n' "$d"
		elif [[ -n $d ]]; then
			cesc h "$d"
			printf 'header = "Content-Type: application/json"\ndata-raw = "%s"\n' "$h"
		fi
	)
	if ((AX)); then
		AU=1
		case $AX in
		5 | 6 | 7) AE="$PL could not be reached" AU=0 ;;
		35 | 51 | 60) AE="$PL: the certificate or the TLS handshake was not accepted" ;;
		63) AE="$PL: the answer is too large" ;;
		28) AE="$PL did not answer in time" ;;
		*) AE="$PL: the connection broke (curl $AX)" ;;
		esac
		return 1
	fi
	AU=1
	case $AC in
	2??)
		case $p in
		cloudflare | porkbun) # both say in the body whether it worked
			b=$(json_flat | LC_ALL=C awk -F'\t' '$1 == "success" || $1 == "status" { print $2; exit }')
			case $b in
			true | SUCCESS) return 0 ;;
			"")
				AE="$PL answered HTTP $AC, but not in a form that can be read"
				return 1
				;;
			esac
			AU=2
			;;
		*) return 0 ;;
		esac
		;;
	408) ;;
	4??) AU=2 ;;
	esac
	AE=$(json_flat | LC_ALL=C awk "${API_AWK%%END \{*}"' $1 ~ /(^|\.)(message|reason)$/ && $2 != "" { print dec($2); exit }')
	for h in "$K1" "$K2" "$K3"; do [[ -n $h ]] && AE=${AE//"$h"/***}; done
	AE=${AE:0:160}
	case $AC in
	401 | 403) AE="$PL refused the key (HTTP $AC)${AE:+: $AE}" ;;
	429) AE="$PL: too many requests, try again later" ;;
	3??) AE="$PL answered with a redirect (HTTP $AC); a key is never sent on" ;;
	*) AE="$PL: HTTP ${AC:-code missing}${AE:+: $AE}" ;;
	esac
	return 1
}

aws_run() { # route53 arguments… -> AB ; else AE, AU as api
	local rc=0
	AE="" AU=0 AB=""
	command -v aws >/dev/null 2>&1 || {
		AE="Route 53 needs the aws command line tool"
		return 1
	}
	prov_keys route53 || {
		AE="Route 53: no key in ${ACCT##*/}"
		return 1
	}
	[[ -d $TD ]] && : >"$TD/err" || {
		AE="the temporary folder cannot be written"
		return 1
	}
	AB=$(
		cd -- "$TD" || exit 1
		unset AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWS_PROFILE AWS_ENDPOINT_URL AWS_ENDPOINT_URL_ROUTE_53
		export AWS_ACCESS_KEY_ID=$K1 AWS_SECRET_ACCESS_KEY=$K2 AWS_PAGER="" AWS_MAX_ATTEMPTS=1 MSYS_NO_PATHCONV=1
		export AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true # ~/.aws/config could send the key elsewhere
		exec aws route53 "$@" --output json --cli-connect-timeout 10 --cli-read-timeout "$DNS_TIMEOUT" </dev/null 2>err
	) || rc=$?
	((rc == 0)) && return 0
	AE=$(tr '\n' ' ' <"$TD/err" | clean_text)
	AE=${AE//"$K1"/***}
	AE=${AE//"$K2"/***}
	AE="Route 53: ${AE:0:200}"
	AU=1
	[[ $AE == *"An error occurred ("* && $AE != *InternalFailure* && $AE != *ServiceUnavailable* ]] && AU=2
	return 1
}

# UTF-8 in, UTF-8 out: control characters (C1 too), lone bytes and direction marks as "?".
CLEAN_AWK='
function clean(s) {
	gsub(/[\001-\037\177]/, "?", s)
	gsub(/\302[\200-\237]/, "?", s)
	gsub(/\342\200[\213-\217\252-\256]/, "?", s)
	gsub(/\342\201[\246-\251]/, "?", s)
	while (match(s, /(^|[\001-\177])[\200-\277]/)) s = substr(s, 1, RSTART + RLENGTH - 2) "?" substr(s, RSTART + RLENGTH)
	return s
}
'
# What a record may look like, for every answer, file and history line.
RO_DIRTY="it holds characters that cannot be shown"
REC_AWK=$CLEAN_AWK'
function num(v, max) { v = v ""; if (v !~ /^[0-9]+$/ || length(v) > 10 || v + 0 > (max ? max : 2147483647)) return ""; return sprintf("%d", v + 0) }
function host(n) { return n == "@" || n == "*" || n ~ /^(\*\.)?[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?)*$/ }
function ip6(a,   p, n, k, i, g, l, r, L, K, b, bl, c, o) { # RFC 5952: small letters, no leading zeros, the longest gap as ::
	a = tolower(a); if (a !~ /^[0-9a-f:]+$/) return a
	p = index(a, "::"); l = p ? substr(a, 1, p - 1) : a; r = p ? substr(a, p + 2) : ""
	n = l == "" ? 0 : split(l, L, ":"); k = r == "" ? 0 : split(r, K, ":")
	if (p ? n + k > 7 : n != 8) return a
	for (i = 1; i <= 8; i++) { g[i] = i <= n ? L[i] : (i > 8 - k ? K[i - 8 + k] : "0"); sub(/^0+/, "", g[i]); if (g[i] == "") g[i] = "0" }
	b = 0; bl = 1; c = 0
	for (i = 1; i <= 8; i++) { if (g[i] == "0") { c++; if (c > bl) { bl = c; b = i - c + 1 } } else c = 0 }
	o = ""
	for (i = 1; i <= 8; i++) { if (b && i == b) { o = o "::"; i += bl - 1; continue } o = o (o == "" || o ~ /:$/ ? "" : ":") g[i] }
	return o
}
function form(id, type, name, ttl, prio, px, val, raw, ro,   t, w) { # the one way a record leaves an answer
	t = ttl; w = ""
	if (type !~ /^[A-Z][A-Z0-9_-]*$/ || length(type) > 12) { val = clean(type) " " val; type = "OTHER"; w = "its type is not one" }
	ttl = num(ttl == "" ? 0 : ttl); if (ttl == "") { ttl = 0; w = "its TTL is not a number" }
	if (type !~ /^(MX|SRV|URI)$/) prio = ""
	else if (prio != "") { prio = num(prio, 65535); if (prio == "") w = "its priority is not a number" }
	else if (type != "URI") w = "its priority is missing"
	if (id !~ /^[A-Za-z0-9_-]*$/) { id = ""; w = "its number has an unknown form" }
	if (px !~ /^[01]?$/) px = ""
	if (type ~ /^(CNAME|MX|NS|PTR|ALIAS|SRV)$/) val = tolower(val)
	if (type == "AAAA") val = ip6(val)
	if (!host(name)) w = "its name is not a host name"
	if (val == "") w = "it has no value"
	if (type == "SRV" && val !~ /^[0-9]+ [0-9]+ [^ ]+$/ || type == "CAA" && val !~ /^[0-9]+ [a-zA-Z0-9]+ /) w = "its value has an unknown form"
	if (ro == "" && DIRTY) ro = "'"$RO_DIRTY"'"
	if (ro == "") ro = w
	if (ro == "" && type !~ /^(A|AAAA|CNAME|MX|TXT|NS|SRV|CAA)$/) ro = "this tool does not change " type " records"
	print "R" S id S type S name S ttl S prio S px S val S raw S ro
}
'
clean_text() { LC_ALL=C awk "$CLEAN_AWK"'{ print clean($0) }'; }
clean_tabs() { LC_ALL=C awk "$CLEAN_AWK"'{ match($0, /^\t*/); print substr($0, 1, RLENGTH) clean(substr($0, RLENGTH + 1)) }'; }

# Reads "path TAB value" of UT_FLAT_AWK. mode=zones prints Z lines, mode=records R lines;
# both end with "N<S>count<S>next": next is the page to ask for, or empty.
API_AWK=$REC_AWK'
function hex(h,   i, n) { n = 0; h = tolower(h); for (i = 1; i <= length(h); i++) n = n * 16 + index("0123456789abcdef", substr(h, i, 1)) - 1; return n }
function u8(n) {
	if (n < 32 || (n >= 127 && n < 160)) { DIRTY = 1; return "?" }
	if (n < 128) return sprintf("%c", n)
	if (n < 2048) return sprintf("%c%c", 192 + int(n / 64), 128 + n % 64)
	if (n < 65536) return sprintf("%c%c%c", 224 + int(n / 4096), 128 + int(n / 64) % 64, 128 + n % 64)
	return sprintf("%c%c%c%c", 240 + int(n / 262144), 128 + int(n / 4096) % 64, 128 + int(n / 64) % 64, 128 + n % 64)
}
function dec(s,   o, p, c, n, m, r) { # a JSON string; DIRTY = something in it cannot be shown
	o = ""
	while ((p = index(s, "\\")) > 0) {
		o = o substr(s, 1, p - 1); c = substr(s, p + 1, 1); s = substr(s, p + 2)
		if (c == "u") {
			n = hex(substr(s, 1, 4)); s = substr(s, 5)
			if (n >= 55296 && n < 56320 && substr(s, 1, 2) == "\\u") {
				m = hex(substr(s, 3, 4)); s = substr(s, 7)
				n = 65536 + (n - 55296) * 1024 + m - 56320
			}
			o = o u8(n)
		} else if (c ~ /[nrtbf]/) { DIRTY = 1; o = o "?" }
		else o = o c
	}
	o = o s; r = clean(o)
	if (r != o) DIRTY = 1
	return r
}
function untext(v,   o, i, n, c, q) { # "a" "b" -> ab ; text without quotes stays
	if (v !~ /^("([^"\\]|\\.)*"[ \t]*)+$/) return v # only when all of it is quoted
	o = ""; q = 0; n = length(v)
	for (i = 1; i <= n; i++) {
		c = substr(v, i, 1)
		if (c == "\"") { q = !q; continue }
		if (c == "\\") {
			if (substr(v, i + 1, 3) ~ /^[0-9][0-9][0-9]$/) { c = substr(v, i + 1, 3); o = o sprintf("%c", prov == "route53" ? substr(c, 1, 1) * 64 + substr(c, 2, 1) * 8 + substr(c, 3, 1) : c + 0); i += 3 }
			else { i++; o = o substr(v, i, 1) }
			continue
		}
		if (q) o = o c
	}
	i = clean(o); if (i != o) DIRTY = 1
	return i
}
function nodot(h) { if (h != "." && h !~ / \.$/) sub(/\.$/, "", h); return h }
function rel(n,   z) { # full name -> relative
	n = tolower(nodot(n)); gsub(/\\052/, "*", n); z = tolower(zone)
	if (n == z || n == "" || n == "@") return "@"
	if (length(n) > length(z) && substr(n, length(n) - length(z)) == "." z) return substr(n, 1, length(n) - length(z) - 1)
	return n
}
function full(h) { return (h == "@" || h == "") ? zone : nodot(h) }
function g(k) { return (k in J) ? (J[k] == "null" ? "" : dec(J[k])) : "" }
function gs(k) { return (k in J) ? dec(J[k]) : "" } # a text may be the word null
function out(id, type, name, ttl, prio, px, val, raw, ro) {
	if (type ~ /^(CNAME|MX|NS|PTR|ALIAS|SRV)$/) val = nodot(val)
	if (type == "TXT" || type == "SPF") val = untext(val)
	form(id, type, name == "" ? "@" : tolower(name), ttl, prio, px, val, raw, ro)
	count++
}
function rawgd(b,   s, k, i, n, K) { # a GoDaddy record as it came, without type and name
	s = "\"data\":\"" J[b "data"] "\""
	n = split("ttl priority port weight", K, " ")
	for (i = 1; i <= n; i++) { k = b K[i]; if ((k in J) && J[k] ~ /^[0-9]+$/) s = s ",\"" K[i] "\":" J[k] }
	n = split("service protocol", K, " ")
	for (i = 1; i <= n; i++) { k = b K[i]; if ((k in J) && J[k] != "null") s = s ",\"" K[i] "\":\"" J[k] "\"" }
	return s
}
function rawcf(b,   s, i) { # what an undone delete brings back besides the record
	s = ""
	if ((b "comment") in J && J[b "comment"] != "null" && J[b "comment"] != "") s = "\"comment\":\"" J[b "comment"] "\""
	if ((b "tags.0") in J) {
		s = s (s == "" ? "" : ",") "\"tags\":["
		for (i = 0; (b "tags." i) in J; i++) s = s (i ? "," : "") "\"" J[b "tags." i] "\""
		s = s "]"
	}
	return s
}
function zone_out(id, name, ns, st) { print "Z" S prov S id S tolower(nodot(name)) S ns S (st ~ /^[a-z_ -]+$/ ? st : "not known"); count++ }
function list(k,   i, o) { o = ""; for (i = 0; (k "." i) in J; i++) o = o (i ? " " : "") tolower(nodot(g(k "." i))); return o }
BEGIN { FS = "\t"; S = "\037"; NEXT = ""; count = 0 }
{
	p = index($0, "\t"); last = $0; k = substr($0, 1, p - 1); J[k] = substr($0, p + 1)
	if (prov == "godaddy" && mode == "records" && k ~ /^[0-9]+\./ && k !~ /^[0-9]+\.(data|name|type|ttl|priority|port|weight|service|protocol)$/) { sub(/\..*/, "", k); ODD[k] = 1 }
}
END {
	if (last != "1\tend") exit 1 # cut short, or not JSON
	if (mode == "zones") {
		if (prov == "cloudflare") {
			for (i = 0; ("result." i ".id") in J; i++) { b = "result." i "."; zone_out(g(b "id"), g(b "name"), list(b "name_servers"), g(b "status")) }
			if (g("result_info.total_pages") + 0 > page + 0) NEXT = page + 1
			TOTAL = g("result_info.total_count")
		} else if (prov == "digitalocean" || prov == "vultr") {
			for (i = 0; ("domains." i "." (prov == "vultr" ? "domain" : "name")) in J; i++) { b = g("domains." i "." (prov == "vultr" ? "domain" : "name")); zone_out(b, b, prov == "vultr" ? "ns1.vultr.com ns2.vultr.com" : "ns1.digitalocean.com ns2.digitalocean.com ns3.digitalocean.com", "active") }
			if (prov == "vultr") NEXT = g("meta.links.next"); else if (g("links.pages.next") != "") NEXT = page + 1
			TOTAL = g("meta.total")
		} else if (prov == "godaddy") {
			for (i = 0; (i ".domain") in J; i++) { b = g(i ".domain"); zone_out(b, b, list(i ".nameServers"), tolower(g(i ".status"))) }
			if (i) NEXT = b # a short page may still not be the last
		} else if (prov == "linode") {
			for (i = 0; ("data." i ".id") in J; i++) zone_out(g("data." i ".id"), g("data." i ".domain"), "ns1.linode.com ns2.linode.com ns3.linode.com ns4.linode.com ns5.linode.com", g("data." i ".type") == "slave" ? "secondary" : g("data." i ".status"))
			if (g("pages") + 0 > page + 0) NEXT = page + 1
			TOTAL = g("results")
		} else if (prov == "porkbun") {
			for (i = 0; ("domains." i ".domain") in J; i++) { b = g("domains." i ".domain"); zone_out(b, b, "", tolower(g("domains." i ".status"))) }
			if (i) NEXT = page + i
		} else if (prov == "route53") {
			for (i = 0; ("HostedZones." i ".Id") in J; i++) { b = g("HostedZones." i ".Id"); sub(/^.*\//, "", b); zone_out(b, g("HostedZones." i ".Name"), "", g("HostedZones." i ".Config.PrivateZone") == "true" ? "private" : "active") }
		}
		print "N" S count S NEXT S TOTAL S S; exit
	}
	if (prov == "cloudflare") {
		for (i = 0; ("result." i ".id") in J; i++) {
			b = "result." i "."; DIRTY = 0; ty = g(b "type"); v = gs(b "content"); pr = g(b "priority"); ro = ""
			if (ty == "SRV") { pr = g(b "data.priority"); v = g(b "data.weight") " " g(b "data.port") " " nodot(g(b "data.target")) }
			if (ty == "CAA") v = (g(b "data.flags") + 0) " " g(b "data.tag") " \"" g(b "data.value") "\""
			if (g(b "meta.read_only") == "true") ro = "Cloudflare manages it"
			out(g(b "id"), ty, rel(g(b "name")), g(b "ttl"), pr, g(b "proxied") == "true" ? 1 : 0, v, rawcf(b), ro)
		}
		if (g("result_info.total_pages") + 0 > page + 0) NEXT = page + 1
		TOTAL = g("result_info.total_count")
	} else if (prov == "digitalocean") {
		for (i = 0; ("domain_records." i ".id") in J; i++) {
			b = "domain_records." i "."; DIRTY = 0; ty = g(b "type"); v = gs(b "data")
			if (ty ~ /^(CNAME|MX|NS|SRV)$/) v = full(v)
			if (ty == "SRV") v = g(b "weight") " " g(b "port") " " v
			if (ty == "CAA") v = (g(b "flags") + 0) " " g(b "tag") " \"" nodot(v) "\""
			out(g(b "id"), ty, g(b "name"), g(b "ttl"), g(b "priority"), "", v, "", "")
		}
		if (g("links.pages.next") != "") NEXT = page + 1
		TOTAL = g("meta.total")
	} else if (prov == "godaddy") {
		for (i = 0; (i ".type") in J; i++) {
			b = i "."; DIRTY = 0; ty = g(b "type"); n = g(b "name"); v = gs(b "data"); ro = ""; if (i in ODD) ro = "it has a field this tool does not know"
			if (ty ~ /^(CNAME|MX|NS|SRV)$/) v = full(v)
			if (ty == "SRV") { n = g(b "service") "." g(b "protocol") (n == "@" || n == "" ? "" : "." n); v = (g(b "weight") + 0) " " g(b "port") " " v; ro = "SRV records of GoDaddy are only shown" }
			if (ty == "CAA") ro = "CAA records of GoDaddy are only shown"
			if (ty == "NS" && n == "@") ro = "GoDaddy manages the name servers of the zone"
			out("", ty, n, g(b "ttl"), g(b "priority"), "", v, rawgd(b), ro)
		}
	} else if (prov == "linode") {
		for (i = 0; ("data." i ".id") in J; i++) {
			b = "data." i "."; DIRTY = 0; ty = g(b "type"); n = g(b "name"); v = gs(b "target"); ro = ""
			if (ty == "SRV") { n = g(b "service") "." g(b "protocol"); if (n !~ /^_/) n = "_" n; if (n !~ /\._/) sub(/\./, "._", n); n = n (g(b "name") == "" ? "" : "." g(b "name")); v = g(b "weight") " " g(b "port") " " full(v); ro = "SRV records of Linode are only shown" }
			if (ty == "CAA") v = "0 " g(b "tag") " \"" v "\""
			out(g(b "id"), ty, n == "" ? "@" : n, g(b "ttl_sec"), g(b "priority"), "", v, "", ro)
		}
		if (g("pages") + 0 > page + 0) NEXT = page + 1
		TOTAL = g("results")
	} else if (prov == "vultr") {
		for (i = 0; ("records." i ".id") in J; i++) {
			b = "records." i "."; DIRTY = 0
			out(g(b "id"), g(b "type"), g(b "name") == "" ? "@" : g(b "name"), g(b "ttl"), g(b "priority"), "", gs(b "data"), "", "")
		}
		NEXT = g("meta.links.next"); TOTAL = g("meta.total")
	} else if (prov == "porkbun") {
		for (i = 0; ("records." i ".id") in J; i++) {
			b = "records." i "."; DIRTY = 0
			out(g(b "id"), g(b "type"), rel(g(b "name")), g(b "ttl"), g(b "prio"), "", gs(b "content"), "", "")
		}
	} else if (prov == "route53") {
		for (i = 0; ("ResourceRecordSets." i ".Type") in J; i++) {
			b = "ResourceRecordSets." i "."; ty = g(b "Type"); n = rel(g(b "Name")); ro = ""
			if ((b "SetIdentifier") in J) ro = "it belongs to a routing policy (weighted, latency, failover)"
			if ((b "HealthCheckId") in J) ro = "it depends on a health check"
			if ((b "AliasTarget.DNSName") in J) { DIRTY = 0; out("", ty, n, 0, "", "", "alias of " nodot(g(b "AliasTarget.DNSName")), "", "aliases of Route 53 are only shown"); continue }
			for (j = 0; (b "ResourceRecords." j ".Value") in J; j++) {
				DIRTY = 0; v = gs(b "ResourceRecords." j ".Value"); raw = "\"Value\":\"" J[b "ResourceRecords." j ".Value"] "\""; pr = ""
				if (ty == "MX" || ty == "SRV") { pr = v; sub(/ .*/, "", pr); sub(/^[^ ]* +/, "", v); v = nodot(v) }
				out("", ty, n, g(b "TTL"), pr, "", v, raw, ro)
			}
		}
		if (g("NextToken") != "") NEXT = "more"
	}
	print "N" S count S NEXT S TOTAL S S
}
'
# The answer as "path TAB value". It is wrapped, so that an answer that was cut short or is
# not JSON never ends with the line "1 TAB end" (API_AWK looks for it).
json_flat() { printf '[%s,"end"]' "$AB" | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk '{ sub(/^0\./, ""); print }'; }
lines_of() { # text -> LN, its lines (no here-string: that would be a file)
	local IFS=$'\n' f=$-
	set -f
	LN=($1)
	[[ $f == *f* ]] || set +f
}
api_parse() { # zones|records provider zone page
	json_flat | LC_ALL=C awk -v mode="$1" -v prov="$2" -v zone="$3" -v page="$4" "$API_AWK"
}

# Namecheap answers in XML: one element per line, attributes only.
XML_AWK=$REC_AWK'
function at(k,   p, s) {
	p = index($0, " " k "=\""); if (!p) return ""
	s = substr($0, p + length(k) + 3); s = substr(s, 1, index(s, "\"") - 1)
	gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;|&#39;/, "\047", s); gsub(/&amp;/, "\\&", s)
	return clean(s)
}
BEGIN { RS = "<"; S = "\037" }
/^ApiResponse/ { st = at("Status") }
/^Error / { err = $0; sub(/^[^>]*>/, "", err) }
/^TotalItems>/ { tot = $0; sub(/^[^>]*>/, "", tot) }
/^Domain / && mode == "zones" { print "Z" S prov S tolower(at("Name")) S tolower(at("Name")) S S (at("IsOurDNS") == "false" ? "dns elsewhere" : "active"); n++ }
/^[Hh]ost / && mode == "records" {
	ty = at("Type"); v = at("Address"); if (ty ~ /^(CNAME|MX|NS)$/) sub(/\.$/, "", v)
	form(at("HostId"), ty, tolower(at("Name")), at("TTL"), ty == "MX" ? at("MXPref") : "", "", v, "", "Namecheap replaces every record of a zone at once: only shown"); n++
}
END { print "N" S (n + 0) S (mode == "zones" && tot + 0 > page * 100 ? page + 1 : "") S (mode == "zones" ? num(tot) : "") S st S clean(err) }
'

urlenc() { # text -> UE
	local LC_ALL=C s=$1 c h i
	UE=""
	for ((i = 0; i < ${#s}; i++)); do
		c=${s:i:1}
		case $c in
		[A-Za-z0-9._~-]) UE+=$c ;;
		*)
			printf -v h '%%%02X' "'$c"
			UE+=$h
			;;
		esac
	done
}
page_take() { # zones|records provider zone page : AB -> LN, P_NEXT, P_TOTAL ; 1 = AE
	local o t n c st er
	P_NEXT="" P_TOTAL=""
	o=${AB#"${AB%%[![:space:]]*}"}
	if [[ $2 == namecheap ]]; then
		[[ $o == \<* ]] && o=$(printf '%s' "$AB" | LC_ALL=C awk -v mode="$1" -v prov="$2" -v page="$4" "$XML_AWK")
	else
		[[ $o == [\[\{]* ]] && o=$(api_parse "$@")
	fi
	AE="$PL: the answer could not be read"
	lines_of "$o"
	n=${#LN[@]}
	((n)) || return 1
	t=${LN[n - 1]}
	[[ $t == N"$S"* ]] || return 1
	unset "LN[n - 1]"
	t=${t#N"$S"} c=${t%%"$S"*} t=${t#*"$S"}
	P_NEXT=${t%%"$S"*} t=${t#*"$S"}
	P_TOTAL=${t%%"$S"*} t=${t#*"$S"}
	st=${t%%"$S"*} er=${t#*"$S"}
	if [[ $2 == namecheap && $st != OK ]]; then
		AE="Namecheap: ${er:-no valid answer}"
		return 1
	fi
	[[ $c =~ ^[0-9]{1,7}$ ]] && ((c == n - 1)) || return 1
	[[ $P_TOTAL =~ ^[0-9]{1,7}$ ]] || P_TOTAL=""
	AE=""
}
gd_pages() { # path zone -> RP_L, every record. The reference does not say whether a page may
	# be shorter than asked for, nor how "offset" counts: so read on to an empty page, and try.
	local u=$1 z=$2 o=0 k=0 c0 skip=1 p1
	local -a all=() first=()
	gd_get() { api godaddy GET "$u?limit=500&offset=$1" && page_take records godaddy "$z" "$1"; }
	gd_get 0 || return 1
	first=(${LN[@]+"${LN[@]}"})
	all=(${first[@]+"${first[@]}"})
	c0=${#first[@]} p1="${first[*]-}"
	if ((c0 >= 20)); then # offset 1 is the second record, or a whole page?
		gd_get 1 || return 1
		[[ ${LN[0]-} == "${first[1]}" ]] || skip=0
	fi
	o=0
	while ((c0)); do
		((k++ < 400)) || {
			AE="more pages than this tool reads"
			return 1
		}
		if ((skip)); then o=${#all[@]}; else o=$((o + 1)); fi
		gd_get "$o" || return 1
		((${#LN[@]})) || break
		if [[ "${LN[*]}" == "$p1" ]]; then
			((skip)) && break
			continue
		fi
		all+=("${LN[@]}")
	done
	RP_L=(${all[@]+"${all[@]}"})
	no_twice
}
no_twice() { # a page that came twice: the list cannot be trusted
	((${#RP_L[@]} > 1)) || return 0
	[[ $Z_TWICE == 1 || -z $(printf '%s\n' "${RP_L[@]}" | LC_ALL=C sort | uniq -d | head -n 1) ]] && return 0
	AE="$PL sent the same page twice"
	return 1
}
read_pages() { # zones|records provider zone-id zone-name -> RP_L, its lines ; 1 = AE. A page that fails fails all of it.
	local m=$1 p=$2 id z u page=1 k=0 total="" l old="" Z_TWICE=0
	RP_L=()
	urlenc "$3"
	id=$UE
	urlenc "$4"
	z=$UE
	prov_label "$p"
	if [[ $p:$m == godaddy:records ]]; then
		gd_pages "/v1/domains/$z/records" "$4"
		return
	fi
	case $p:$m in porkbun:zones) page=0 ;; vultr:* | godaddy:*) page="" ;; esac
	while :; do
		k=$((k + 1))
		((k > 400)) && {
			AE="more pages than this tool reads"
			return 1
		}
		case $p:$m in
		cloudflare:zones) u="/zones?per_page=50&page=$page" ;;
		cloudflare:*) u="/zones/$id/dns_records?per_page=1000&page=$page" ;;
		digitalocean:zones) u="/v2/domains?per_page=200&page=$page" ;;
		digitalocean:*) u="/v2/domains/$z/records?per_page=200&page=$page" ;;
		godaddy:*) u="/v1/domains?statuses=ACTIVE&includes=nameServers&limit=500${page:+&marker=$page}" ;;
		linode:zones) u="/v4/domains?page_size=500&page=$page" ;;
		linode:*) u="/v4/domains/$id/records?page_size=500&page=$page" ;;
		vultr:zones) u="/v2/domains?per_page=500${page:+&cursor=$page}" ;;
		vultr:*) u="/v2/domains/$z/records?per_page=500${page:+&cursor=$page}" ;;
		porkbun:zones) u="/domain/listAll" ;;
		porkbun:*) u="/dns/retrieve/$z" ;;
		namecheap:zones) u="Command=namecheap.domains.getList&PageSize=100&Page=$page" ;;
		namecheap:*) # the suffix may have two parts (co.uk): the registered name is the first label
			u="Command=namecheap.domains.dns.getHosts&SLD=${z%%.*}&TLD=${z#*.}" ;;
		esac
		case $p:$m in
		route53:zones) aws_run list-hosted-zones || return 1 ;;
		route53:*) aws_run list-resource-record-sets --hosted-zone-id "$id" || return 1 ;;
		namecheap:*) api "$p" POST /xml.response "$u" || return 1 ;;
		porkbun:zones) api "$p" POST "$u" "{\"start\":\"$page\"}" || return 1 ;;
		*) api "$p" GET "$u" || return 1 ;;
		esac
		page_take "$m" "$p" "$4" "$page" || return 1
		total=$P_TOTAL
		if [[ "${LN[*]-}" == "$old" ]] && ((k > 1)); then
			case $p:$m in godaddy:zones | porkbun:zones) break ;; esac # nothing new: that was all
			AE="$PL sent the same page twice"
			return 1
		fi
		old="${LN[*]-}"
		RP_L+=(${LN[@]+"${LN[@]}"})
		[[ -n $P_NEXT ]] || break
		urlenc "$P_NEXT"
		if [[ $UE == "$page" ]] || ((${#LN[@]} == 0)); then
			AE="$PL: the list could not be read to its end"
			return 1
		fi
		page=$UE
	done
	# What came must be what the provider counted, and no line twice (a page asked for twice).
	if [[ -n $total ]] && ((10#$total != ${#RP_L[@]})); then
		AE="$PL says $total, ${#RP_L[@]} were read: read again"
		return 1
	fi
	((k > 1)) || Z_TWICE=1
	no_twice
}

# --- Public resolvers (DNS over HTTPS, JSON) ------------------------------------
# https://developers.google.com/speed/public-dns/docs/doh/json
# https://developers.cloudflare.com/1.1.1.1/encryption/dns-over-https/make-api-requests/dns-json/
doh() { # stdin: "tag server name type" per line ; adds to DAL: tag S status S ad S type S data
	local t s n ty b i=0 all="" f o=""
	local -a tags=() par=()
	while read -r t s n ty; do
		[[ $n =~ ^[A-Za-z0-9_.*-]+$ && $ty =~ ^[A-Z0-9]+$ ]] && ! is_private "$n" || continue
		case $s in google) b=https://dns.google/resolve ;; *) b=https://cloudflare-dns.com/dns-query ;; esac
		test_base && b="$DNS_TEST_API/doh-$s"
		tags[i]=$t
		o+="url = \"$b?name=$n&type=$ty\""$'\n'"output = \"q.$i\""$'\n'
		i=$((i + 1))
	done
	((i)) || return 0
	[[ $(curl -V 2>/dev/null) =~ ^curl\ ([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] > 7 || (BASH_REMATCH[1] == 7 && BASH_REMATCH[2] >= 66))) && par=(--parallel --parallel-max 12)
	if test_base; then par+=(--proto '=http' --noproxy '*'); else par+=(--proto '=https'); fi
	printf '%s' "$o" | (cd -- "$TD" && rm -f q.* && exec curl -q -g -sS -f "${par[@]}" --connect-timeout 5 -m 60 --max-filesize 2000000 -H 'accept: application/dns-json' -K -) >/dev/null 2>&1
	for ((n = 0; n < i; n++)); do
		f=""
		[[ -s $TD/q.$n ]] && IFS= read -r -d '' f <"$TD/q.$n"
		f=${f%"${f##*[![:space:]]}"}
		[[ $f == \{*\} ]] || f='{"Status":-1}' # no answer, or one cut short: "not known", never "does not exist"
		all+="${all:+,}{\"tag\":\"${tags[$n]}\",\"r\":$f}"
	done
	lines_of "$(printf '[%s]' "$all" | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -v mode=doh "${API_AWK%%END \{*}"'
	END {
		for (i = 0; (i ".tag") in J; i++) {
			t = g(i ".tag"); st = g(i ".r.Status"); ad = (g(i ".r.AD") == "true") ? 1 : 0; n = 0
			if (st !~ /^[0-9]+$/ || length(st) > 4) st = -1
			for (j = 0; (i ".r.Answer." j ".type") in J; j++) {
				DIRTY = 0; ty = g(i ".r.Answer." j ".type"); v = untext(g(i ".r.Answer." j ".data"))
				if (ty !~ /^[0-9]+$/) continue
				if (ty == 2 || ty == 5 || ty == 12 || ty == 15) v = nodot(v)
				print t S st S ad S ty S v; n++
			}
			if (!n) print t S st S ad S "" S ""
		}
	}')"
	DAL+=(${LN[@]+"${LN[@]}"})
}
is_private() { # a name that only means something inside a network: public resolvers are not told
	[[ $Z_ST == private ]] && return 0
	case .$1 in *.local | *.lan | *.internal | *.corp | *.intranet | *.private | *.home | *.home.arpa | *.localdomain) return 0 ;; esac
	return 1
}
type_num() { case $1 in A) TN=1 ;; NS) TN=2 ;; CNAME) TN=5 ;; PTR) TN=12 ;; MX) TN=15 ;; TXT) TN=16 ;; AAAA) TN=28 ;; SRV) TN=33 ;; DS) TN=43 ;; CAA) TN=257 ;; *) TN=0 ;; esac }
ans_of() { # tag type -> AN (values, one per line, sorted), AS its status (-1 = no answer), AD
	local a l
	local -a v=()
	type_num "$2"
	AN="" AS=-1 AD=0
	for l in ${DAL[@]+"${DAL[@]}"}; do
		[[ $l == "$1$S"* ]] || continue
		l=${l#*"$S"}
		AS=${l%%"$S"*} l=${l#*"$S"}
		AD=${l%%"$S"*} l=${l#*"$S"}
		[[ ${l%%"$S"*} == "$TN" ]] && v+=("${l#*"$S"}")
	done
	[[ $AS =~ ^-?(0|[1-9][0-9]{0,3})$ ]] || AS=-1
	[[ $AD == 1 ]] || AD=0
	((${#v[@]})) && AN=$(printf '%s\n' "${v[@]}" | LC_ALL=C sort)
	return 0
}

# --- Reading --------------------------------------------------------------------
rec_split() { # line -> C_ID C_TYPE C_NAME C_TTL C_PRIO C_PX C_VAL C_RAW C_RO ; no here-string: a full disk would empty it
	local r=$1$S$S$S$S$S$S$S$S$S
	C_ID=${r%%"$S"*} r=${r#*"$S"}
	C_TYPE=${r%%"$S"*} r=${r#*"$S"}
	C_NAME=${r%%"$S"*} r=${r#*"$S"}
	C_TTL=${r%%"$S"*} r=${r#*"$S"}
	C_PRIO=${r%%"$S"*} r=${r#*"$S"}
	C_PX=${r%%"$S"*} r=${r#*"$S"}
	C_VAL=${r%%"$S"*} r=${r#*"$S"}
	C_RAW=${r%%"$S"*} r=${r#*"$S"}
	C_RO=${r%%"$S"*}
	# These three are used in arithmetic, where a text could run a command.
	[[ $C_TTL =~ ^(0|[1-9][0-9]{0,9})$ ]] || C_TTL=0
	[[ $C_PRIO =~ ^(0|[1-9][0-9]{0,4})$ ]] || C_PRIO=""
	[[ $C_PX == [01] ]] || C_PX=""
}
rec_at() { # index -> RL ; 1 = no such record
	RL=""
	[[ $1 =~ ^(0|[1-9][0-9]{0,6})$ ]] && (($1 < ${#R_L[@]})) || return 1
	RL=${R_L[$1]}
}
rec_join() { CL="$C_ID$S$C_TYPE$S$C_NAME$S$C_TTL$S$C_PRIO$S$C_PX$S$C_VAL$S$C_RAW$S$C_RO"; }
fqdn() { if [[ $1 == @ ]]; then FQ=$2; else FQ="$1.$2"; fi; }

scan_td() { # a job's own folder, gone with the job
	TD=$(mktemp -d "${TMPDIR:-/tmp}/dns.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$TD'" EXIT
	trap 'ut_kids "${BASHPID:-$$}"; [[ -n $KIDS ]] && kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
}
acct_rows() { # -> P_ACCT ; reads the key file, asks nobody
	local p l=""
	for p in $PROVS; do
		[[ " $ZP " == *" $p "* ]] && continue
		prov_label "$p"
		if prov_keys "$p"; then
			if [[ $p == route53 ]] && ! command -v aws >/dev/null 2>&1; then
				l+="Y|0|nokey|$PL|$p|no aws|d||a key is there, but the aws command line tool is not installed"$'\n'
			else l+="Y|0|prov|$PL|$p|key found|g||Enter reads its zones"$'\n'; fi
		else l+="Y|0|nokey|$PL|$p|no key|d||the ssl tool adds one: $PVV"$'\n'; fi
	done
	K1="" K2="" K3=""
	P_ACCT="Y|0|group|PROVIDERS NOT READ||||"$'\n'$l
	[[ -n $l ]] || P_ACCT=""
}
zone_split() { # line -> zp zi zn zns zs ; ZOK=0 when it is not what it should be
	local l=${1#Z"$S"}
	zp=${l%%"$S"*} l=${l#*"$S"}
	zi=${l%%"$S"*} l=${l#*"$S"}
	zn=${l%%"$S"*} l=${l#*"$S"}
	zns=${l%%"$S"*} zs=${l#*"$S"}
	ZOK=0
	[[ $zi =~ ^[A-Za-z0-9_.-]+$ ]] && is_host "$zn" && ZOK=1
	return 0
}
zones_job() { # provider… -> rows of sheet 0
	local p id n ns st i=0 k l real real1 dnssec zp zi zn zns zs ZOK
	local -a ZL=()
	scan_td || return 1
	for p in "$@"; do
		prov_label "$p"
		if read_pages zones "$p" "" ""; then
			for l in ${RP_L[@]+"${RP_L[@]}"}; do
				zone_split "$l"
				((ZOK)) && ZL+=("$l")
			done
		else
			rw_row 0 provbad "$PL" "$p" "not read" r "" "$AE"
			rw_chk unknown provider "$AE"
		fi
	done
	DAL=()
	doh < <(for ((i = 0; i < ${#ZL[@]}; i++)); do
		zone_split "${ZL[$i]}"
		[[ $zs == private ]] || printf 'n%s google %s NS\nd%s google %s DS\n' "$i" "$zn" "$i" "$zn"
	done)
	k=""
	for ((i = 0; i < ${#ZL[@]}; i++)); do
		zone_split "${ZL[$i]}"
		p=$zp id=$zi n=$zn ns=$zns st=$zs
		prov_label "$p"
		[[ $k == "$p" ]] || rw_grp 0 "$PL"
		k=$p
		ans_of "n$i" NS
		zone_judge "$n" "$p" "$ns" "$st"
		real=$AN
		ans_of "d$i" DS
		if [[ $ZJ == private ]]; then dnssec="—"; elif ((AS != 0)); then dnssec="not known"; elif [[ -z $AN ]]; then dnssec=unsigned; elif ((AD)); then dnssec=signed; else dnssec="signed, not validated"; fi
		real1=${real//$'\n'/ }
		rw_row 0 zone "$n" "$p/$id" "$ZJ" "$ZC" "${real1:-—}¦$dnssec¦$ns¦$st" "$ZW"
	done
	rw_fact end 1
}
ns_lower() { printf '%s\n' $1 | tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; }
zone_judge() { # name provider its-name-servers state ; AN / AS from the NS question -> ZJ ZC ZW
	local w h
	if [[ $4 == private ]]; then
		ZJ=private ZC=d ZW="only visible inside its VPC; public resolvers are not asked"
		return
	elif is_private "$1"; then
		ZJ=internal ZC=d ZW="a name for a network of its own; public resolvers are not asked"
		return
	elif ((AS == 3)); then
		ZJ="does not exist" ZC=r ZW="no public name server knows $1: not registered, or expired"
	elif ((AS != 0)); then
		ZJ="not known" ZC=y ZW="the public resolver gave no usable answer (code $AS)"
		((AS == 2)) && ZJ="broken" ZC=r ZW="SERVFAIL: the name servers do not answer for it, or DNSSEC does not fit"
	elif [[ -z $AN ]]; then
		ZJ="not delegated" ZC=r ZW="no NS records are visible for it"
	elif [[ -z $3 ]]; then
		ZJ=delegated ZC=g ZW=""
		h=""
		case $2 in porkbun) h=porkbun ;; route53) h=awsdns ;; namecheap) h=registrar-servers ;; esac
		[[ -n $h && $(ns_lower "$AN") != *"$h"* ]] && ZJ="served elsewhere" ZC=y ZW="changes here have no effect: the name servers are ${AN//$'\n'/, }"
	else
		w=$(ns_lower "$3") h=$(ns_lower "$AN")
		if [[ $w == "$h" ]]; then
			ZJ=delegated ZC=g ZW=""
		elif [[ -n $(printf '%s\n' "$w" "$h" | sort | uniq -d) ]]; then
			ZJ="differs" ZC=y ZW="the registrar's name servers are not all the ones of the provider"
		else ZJ="served elsewhere" ZC=y ZW="changes here have no effect: the name servers are ${AN//$'\n'/, }"; fi
	fi
	[[ $ZC == g ]] || rw_chk "$([[ $ZC == r ]] && echo crit || echo warn)" delegation "$1: $ZW"
	[[ $4 == pending || $4 == moved || $4 == disabled ]] && [[ $ZC == g ]] && ZC=y ZW="the provider says: $4"
	return 0
}
records_job() { # provider zone-id zone -> the lines of its records, then how many
	scan_td || return 1
	if read_pages records "$1" "$2" "$3"; then
		((${#RP_L[@]})) && printf '%s\n' "${RP_L[@]}" | LC_ALL=C sort -t "$S" -k4,4 -k3,3 -k8,8
		printf 'K%s%s\n' "$S" "${#RP_L[@]}"
	else printf 'E%s%s\n' "$S" "$AE"; fi
}

# --- Checks ---------------------------------------------------------------------
row_chk() { # level(ok warn crit unknown na) check text value note zone
	local c=g
	case $1 in warn) c=y ;; crit) c=r ;; unknown) c=y ;; na) c=d ;; esac
	rw_row 2 chk "$3" "$2" "$4" "$c" "" "$5"
	[[ $1 == na ]] || rw_chk "$1" "$2" "$6: $3: $4${5:+ ($5)}"
}
flat() { FL=${1//$'\n'/, }; }
dig_ask() { # server name type -> AN AS ; AS -1 = no answer, -2 = no dig
	local o
	AN="" AS=-1
	command -v dig >/dev/null 2>&1 || {
		AS=-2
		return
	}
	# HOME: no ~/.digrc (dig -r would say so too, but old versions do not know it)
	o=$(HOME=$TD dig +norecurse +time=3 +tries=1 +noall +comments +answer "$3" "$2" "@$1" 2>/dev/null | tr '\t' ' ' | clean_text)
	[[ $o == *"status: "* ]] || return 0
	case $o in *"status: NOERROR"*) AS=0 ;; *"status: NXDOMAIN"*) AS=3 ;; *) AS=2 ;; esac
	AN=$(printf '%s\n' "$o" | LC_ALL=C awk -v t="$3" 'BEGIN { FS = "[ \t]+" } /^;/ { next } $4 == t { s = $0; for (i = 0; i < 4; i++) sub(/^[^ \t]+[ \t]+/, "", s); if (t ~ /^(CNAME|MX|NS|PTR)$/) sub(/\.$/, "", s); if (t == "TXT") { gsub(/" "/, "", s); gsub(/^"|"$/, "", s); gsub(/\\"/, "\"", s) } print s }' | LC_ALL=C sort)
}
checks_job() { # zone name type [value the provider has]
	local z=$1 q=$2 ty=$3 want=${4:-} n s k v a ip real="" spf m lv no
	local -a ns=()
	DAL=()
	scan_td || return 1
	fqdn "$q" "$z"
	{
		printf 'ns google %s NS\npg google %s %s\npc cloudflare %s %s\n' "$z" "$FQ" "$ty" "$FQ" "$ty"
		printf 'spf google %s TXT\ndmarc google _dmarc.%s TXT\nmx google %s MX\ncaa google %s CAA\nds google %s DS\nap google %s A\n' "$z" "$z" "$z" "$z" "$z" "$z"
		for s in $DNS_DKIM; do [[ $s =~ ^[A-Za-z0-9._-]+$ ]] && printf 'k_%s google %s._domainkey.%s TXT\n' "$s" "$s" "$z"; done
	} >"$TD/ask" && doh <"$TD/ask"
	rw_grp 2 "$ty $FQ"
	[[ -n $want ]] && rw_row 2 ans "at the provider" "$ty" "$want" g "" ""
	ans_of ns NS
	while IFS= read -r a; do [[ $a =~ ^[A-Za-z0-9.-]+$ ]] && ns+=("$a"); done < <(printf '%s\n' "$AN")
	((AS == 0 && ${#ns[@]})) || row_chk crit delegation "name servers" "none" "nobody serves this zone (code $AS)" "$z"
	for a in ${ns[@]+"${ns[@]}"}; do
		dig_ask "$a" "$FQ" "$ty"
		flat "$AN"
		if ((AS == -2)); then
			rw_row 2 ans "$a" "$ty" "not asked" d "" "asking a name server itself needs dig (dnsutils, bind-utils)"
			continue
		elif ((AS < 0)); then
			row_chk warn delegation "$a" "no answer" "it could not be reached from here" "$z"
			continue
		elif ((AS == 2)); then
			row_chk crit delegation "$a" "refuses" "it does not serve $z" "$z"
			continue
		fi
		[[ -z $real ]] && real=$AN
		k=g no=""
		[[ $AN == "$real" ]] || k=y no="the name servers do not agree yet"
		rw_row 2 ans "$a" "$ty" "${FL:-no such record}" "$k" "" "$no"
	done
	for a in "pg:Google 8.8.8.8" "pc:Cloudflare 1.1.1.1"; do
		ans_of "${a%%:*}" "$ty"
		flat "$AN"
		k=g no=""
		if ((AS != 0 && AS != 3)); then
			k=y FL="no usable answer" no="code $AS"
		elif [[ -z $real && $AN == "" ]]; then
			k=d
		elif [[ -n $real && $AN != "$real" ]]; then
			k=y no="not there yet: the old answer stays until its TTL is over"
		elif [[ -n $want && $AN != *"$want"* && $ty != MX ]]; then
			k=y no="not what the provider has (a proxied record answers with the proxy)"
		fi
		rw_row 2 ans "${a#*:}" "$ty" "${FL:-no such record}" "$k" "" "$no"
	done
	mail_rows "$z"
	rw_fact end 1
}
mail_rows() { # zone ; answers in DAL
	local z=$1 spf m k n s a ip v lv no
	local -a mx=()
	rw_grp 2 "MAIL OF $z"
	ans_of mx MX
	m=$AN
	if ((AS != 0 && AS != 3)); then row_chk unknown mx "MX" "not known" "the resolver answered with code $AS" "$z"; elif [[ -z $m ]]; then row_chk na mx "MX" "none" "it takes no mail" "$z"; else
		[[ $m == "0 ." || $m == "0 " ]] && row_chk na mx "MX" "0 ." "it says that it takes no mail" "$z"
		while IFS=' ' read -r n a; do [[ $a =~ ^[A-Za-z0-9.-]+$ && $a != . ]] && mx+=("$a"); done < <(printf '%s\n' "$m")
	fi
	doh < <(for a in ${mx[@]+"${mx[@]}"}; do printf '%s google %s A\n%s6 google %s AAAA\n' "$a" "$a" "$a" "$a"; done)
	doh < <(for a in ${mx[@]+"${mx[@]}"}; do
		ans_of "$a" A
		for v in $AN; do is_v4 "$v" && printf '%s\n' "$v"; done
	done | sort -u | while IFS=. read -r a n k v; do printf 'p_%s.%s.%s.%s google %s.%s.%s.%s.in-addr.arpa PTR\n' "$a" "$n" "$k" "$v" "$v" "$k" "$n" "$a"; done)
	for a in ${mx[@]+"${mx[@]}"}; do
		ans_of "$a" A
		ip=$AN
		ans_of "${a}6" AAAA
		if [[ -z $ip$AN ]]; then
			row_chk crit mx "MX $a" "no address" "mail to $z is lost while this is so" "$z"
			continue
		fi
		no="" lv=ok
		for v in $ip; do
			ans_of "p_$v" PTR
			if [[ -z $AN ]]; then no="$v has no PTR name; many mail servers refuse it" lv=warn; elif [[ $(ns_lower "$AN") != *"$(ns_lower "$a")"* ]]; then no="PTR of $v: ${AN//$'\n'/, }"; fi
		done
		[[ -n $ip ]] || ip=$AN
		row_chk "$lv" mx "MX $a" "${ip//$'\n'/, }" "$no" "$z"
	done
	if ((${#mx[@]})) && ck_want mx; then mx_ports "$z" "${mx[@]}"; fi
	ans_of spf TXT
	n=0 spf=""
	while IFS= read -r v; do [[ $v == [vV]=[sS][pP][fF]1 || $v == [vV]=[sS][pP][fF]1\ * ]] && spf=$v n=$((n + 1)); done < <(printf '%s\n' "$AN")
	if ((AS != 0 && AS != 3)); then row_chk unknown spf SPF "not known" "code $AS" "$z"; elif ((n > 1)); then row_chk crit spf SPF "$n records" "more than one makes every check fail" "$z"; elif ((n == 0)); then
		if ((${#mx[@]})); then row_chk warn spf SPF "none" "anybody can send in the name of $z" "$z"; else row_chk na spf SPF none "no mail here; \"v=spf1 -all\" would say so" "$z"; fi
	elif [[ $spf == *+all* || $spf == *" all"* ]]; then row_chk crit spf SPF "$spf" "it allows every server" "$z"; elif [[ $spf == *"?all"* ]]; then row_chk warn spf SPF "$spf" "it decides nothing" "$z"; else row_chk ok spf SPF "$spf" "" "$z"; fi
	ans_of dmarc TXT
	n=0 v=""
	while IFS= read -r s; do [[ $s == [vV]=DMARC1* ]] && v=$s n=$((n + 1)); done < <(printf '%s\n' "$AN")
	if ((AS != 0 && AS != 3)); then row_chk unknown dmarc DMARC "not known" "code $AS" "$z"; elif ((n > 1)); then row_chk crit dmarc DMARC "$n records" "more than one counts as none" "$z"; elif ((n == 0)); then
		if ((${#mx[@]})) || [[ -n $spf ]]; then row_chk warn dmarc DMARC none "nothing says what happens to forged mail" "$z"; else row_chk na dmarc DMARC none "no mail here" "$z"; fi
	elif [[ $v == *"p=none"* ]]; then row_chk na dmarc DMARC "$v" "it only watches" "$z"; else row_chk ok dmarc DMARC "$v" "" "$z"; fi
	k=0
	for s in $DNS_DKIM; do
		ans_of "k_$s" TXT
		[[ $AN == *p=* ]] || continue
		k=1
		row_chk ok dkim "DKIM $s" "${AN:0:60}…" "" "$z"
	done
	((k)) || rw_row 2 ans "DKIM" "" "none of the selectors" d "" "looked for: $DNS_DKIM (DNS_DKIM)"
	rw_grp 2 "CERTIFICATES AND SIGNING"
	ans_of caa CAA
	if [[ -n $AN ]]; then row_chk ok caa CAA "${AN//$'\n'/, }" "only these may issue" "$z"; else row_chk na caa CAA none "every certificate authority may issue" "$z"; fi
	ans_of ds DS
	if ((AS == 2)); then row_chk crit dnssec DNSSEC broken "resolvers that validate refuse the zone" "$z"; elif [[ -n $AN ]]; then row_chk ok dnssec DNSSEC signed "" "$z"; else row_chk na dnssec DNSSEC "not signed" "" "$z"; fi
}

# Does each mail server take a connection on port 25: one address each, all at once, five
# seconds, nothing is sent. A no is no finding: many networks block outgoing port 25.
mx_ports() { # zone host… ; addresses in DAL
	local z=$1 a v n i=0 open=0 why
	local -a host=() ip=()
	shift
	for a; do
		v=""
		ans_of "$a" A
		for n in $AN; do is_v4 "$n" && v=$n && break; done
		[[ -n $v ]] || ans_of "${a}6" AAAA
		[[ -n $v ]] || for n in $AN; do is_v6 "$n" && v=$n && break; done
		[[ -n $v ]] || continue
		# An MX of somebody else's zone must not make this machine knock on its own network.
		for n in 0.0.0.0/8 10.0.0.0/8 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 224.0.0.0/3 ::/8 fc00::/7 fe80::/10 ff00::/8; do
			nt_in_net "$v" "$n" || continue
			rw_row 2 ans "port 25 $a" "" "not tried" d "" "$v is not an address of the internet"
			continue 2
		done
		host[i]=$a ip[i]=$v
		# shellcheck disable=SC2016
		ut_cap "$TD" "p25.$i" 5 "$BASH" -c 'exec 3<>"/dev/tcp/$1/25"' _ "$v"
		i=$((i + 1))
		((i % 10)) || wait
	done
	wait
	for ((n = 0; n < i; n++)); do ut_rc "$TD" "p25.$n" && ((RCN == 0)) && open=1; done
	for ((n = 0; n < i; n++)); do
		ut_rc "$TD" "p25.$n"
		if ((RCN == 0)); then
			row_chk ok mx "port 25 ${host[n]}" "takes connections" "${ip[n]}" "$z"
			continue
		fi
		why="no answer in 5 seconds"
		((RCN == 124)) || why="no connection"
		grep -qi refused "$TD/p25.$n.err" 2>/dev/null && why="refused"
		if ((open)); then why+="; port 25 of another mail server answers, so look at this one"; else why+="; many networks block outgoing port 25, so this does not say that the server is down"; fi
		row_chk na mx "port 25 ${host[n]}" "not reachable from here" "${ip[n]}: $why" "$z"
	done
}

# --- Local resolvers --------------------------------------------------------------
# Only commands that read: rndc status, named-checkconf -l / -px, named-checkzone, unbound-control status /
# list_forwards, unbound-checkconf, dnsmasq --test, pihole status, resolvectl status.
has() { command -v "$1" >/dev/null 2>&1; }
loc() { # name value code note ; a check when it is y or r
	rw_row 3 "$5" "$1" "" "$2" "$3" "" "$4"
	case $3 in y) rw_chk warn local "$1: $2${4:+ ($4)}" ;; r) rw_chk crit local "$1: $2${4:+ ($4)}" ;; esac
}
one() { # command… -> OUT (cleaned), 1 = it failed
	local rc=0
	OUT=$(ut_tmo 8 "$@" 2>&1 </dev/null) || rc=1
	OUT=$(tr '\t' ' ' <<<"$OUT" | clean_text)
	return $rc
}
conf_lines() { # awk-program file… : a config file or two that may be missing or closed
	local p=$1 f
	shift
	for f in "$@"; do [[ -f $f && -r $f ]] && LC_ALL=C awk "$CLEAN_AWK$p" "$f"; done
}
# The zone files BIND is the source of: "zone view TAB format TAB path" per line. -x hides the keys.
NAMED_AWK='
function val(s) { sub(/^[^"]*"/, "", s); sub(/".*$/, "", s); return s }
/^\tdirectory "/ { dir = val($0) }
/^view "/ { view = val($0) }
/^}/ { view = "_default" }
/^\t?zone "/ { ind = $0; sub(/z.*$/, "", ind); z = val($0); f = t = ""; fmt = "text"; next }
z != "" && $0 == ind "};" {
	if (f != "" && f !~ /^\// && dir ~ /^\//) f = dir "/" f
	if ((t == "master" || t == "primary") && f ~ /^\//) print z " " view "\t" fmt "\t" f
	z = ""; next
}
z != "" && index($0, ind "\ttype ") == 1 { t = $2; sub(/;$/, "", t) }
z != "" && index($0, ind "\tfile \"") == 1 { f = val($0) }
z != "" && index($0, ind "\tmasterfile-format ") == 1 { fmt = $2; sub(/;$/, "", fmt) }
BEGIN { view = "_default" }'
bind_zone() { # zone view files -> BC its color, BN what the check says ; 1 = no file here to check
	local l=$'\n'$3 fmt
	BC="" BN=""
	[[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_./-]*$ && $l == *$'\n'"$1 $2"$'\t'* ]] || return 1
	l=${l#*$'\n'"$1 $2"$'\t'} l=${l%%$'\n'*}
	fmt=${l%%$'\t'*} l=${l#*$'\t'}
	[[ $fmt =~ ^(text|raw|map)$ ]] || return 1
	# -i local: no name outside the zone is looked up, so nobody is asked.
	if one named-checkzone -i local -f "$fmt" "$1" "$l"; then BC=g; else BC=r; fi
	BN=$(LC_ALL=C awk -v z="zone $1/IN: " '
		/^OK$/ || /: loaded serial [0-9]+/ || /not loaded due to errors/ { next }
		{ if (index($0, z) == 1) $0 = substr($0, length(z) + 1); o = o (o == "" ? "" : "; ") $0 }
		END { print substr(o, 1, 240) }' <<<"$OUT")
	case $BC$BN in
	r | r*"permission denied"*) BC=d BN="$l could not be checked${BN:+: no right to read it}" ;;
	g) BN="its file is fine" ;;
	g*) BC=y ;;
	esac
}
local_job() {
	local n=0 a b c f files t
	scan_td || return 1
	if has named; then
		n=1
		rw_grp 3 "BIND"
		if pgrep -x named >/dev/null 2>&1 || pgrep -x named-pkcs11 >/dev/null 2>&1; then a=running; else a=stopped; fi
		if [[ $a == stopped ]]; then loc named "does not run" d "" svc; elif one rndc status; then
			b=${OUT##*number of zones: } b=${b%%[!0-9]*}
			loc named running g "${b:+$b zones}" svc
		else loc named running g "rndc gives no status: ${OUT:0:90}" svc; fi
		if has named-checkconf; then
			if one named-checkconf; then loc named-checkconf "config is fine" g "" cfg; else loc named-checkconf "config has an error" r "${OUT:0:160}" cfg; fi
			files=""
			has named-checkzone && files=$(ut_tmo 8 named-checkconf -px 2>/dev/null </dev/null | clean_tabs | LC_ALL=C awk "$NAMED_AWK")
			if one named-checkconf -l; then
				t=$SECONDS
				while read -r a b f c; do
					[[ -n $a && $a != . && $a != localhost ]] || continue
					BC=g BN=""
					if [[ $b == IN && -n $files ]]; then
						if ((SECONDS - t < 20)); then bind_zone "$a" "$f" "$files" || BC=g; else BN="not checked: there are too many zones"; fi
					fi
					# A reverse zone that is fine is most often one that the package brought.
					[[ $a == *.arpa && $BC != [yr] ]] && continue
					rw_row 3 lzone "$a" "$f" "${c:-zone}" "$BC" "" "class $b, view $f${BN:+ · $BN}"
					case $BC in y) rw_chk warn local "zone $a: $BN" ;; r) rw_chk crit local "zone $a does not load: $BN" ;; esac
				done <<<"$OUT"
			fi
		fi
	fi
	if has unbound; then
		n=1
		rw_grp 3 "UNBOUND"
		if pgrep -x unbound >/dev/null 2>&1; then loc unbound running g "" svc; else loc unbound "does not run" d "" svc; fi
		if one unbound-checkconf; then loc unbound-checkconf "config is fine" g "" cfg; else loc unbound-checkconf "config has an error" r "${OUT:0:160}" cfg; fi
		if one unbound-control list_forwards; then
			while read -r a b c f; do [[ $c == forward ]] && rw_row 3 fwd "forward $a" "" "$f" g "" ""; done <<<"$OUT"
		fi
	fi
	if has pihole-FTL; then
		n=1
		rw_grp 3 "PI-HOLE"
		if pgrep -x pihole-FTL >/dev/null 2>&1; then loc pihole-FTL running g "" svc; else loc pihole-FTL "does not run" r "" svc; fi
		has pihole && one pihole status && { if [[ $OUT == *"locking is enabled"* ]]; then loc blocking on g "" cfg; else loc blocking off y "" cfg; fi; }
		conf_lines '{ sub(/^[ \t]*#.*/, ""); if (match($0, /[][,][ \t]+#/)) $0 = substr($0, 1, RSTART) } /^[ \t]*upstreams[ \t]*=/ { u = 1 } u { s = s $0; if ($0 ~ /\]/) { u = 0; gsub(/.*\[|\].*|"/, "", s); print "Y|3|fwd|forward .||" clean(s) "|g||" } }' /etc/pihole/pihole.toml
	elif has dnsmasq; then
		n=1
		rw_grp 3 "DNSMASQ"
		if pgrep -x dnsmasq >/dev/null 2>&1; then loc dnsmasq running g "" svc; else loc dnsmasq "does not run" d "" svc; fi
		if one dnsmasq --test; then loc "dnsmasq --test" "config is fine" g "" cfg; else loc "dnsmasq --test" "config has an error" r "${OUT:0:160}" cfg; fi
		conf_lines '/^[ \t]*(server|address|local)=/ { gsub(/\|/, "!"); k = $0; sub(/=.*/, "", k); v = $0; sub(/^[^=]*=/, "", v); print "Y|3|fwd|" clean(k) "||" clean(v) "|g||" }' /etc/dnsmasq.conf /etc/dnsmasq.d/*.conf
	fi
	if has resolvectl && one resolvectl status --no-pager; then
		n=1
		rw_grp 3 "SYSTEMD-RESOLVED"
		while IFS= read -r a; do
			a=${a#"${a%%[![:space:]]*}"}
			case $a in "DNS Servers: "* | "Current DNS Server: "* | "DNS Domain: "*) rw_row 3 fwd "${a%%: *}" "" "${a#*: }" g "" "" ;; esac
		done <<<"$OUT"
	fi
	if [[ -r /etc/resolv.conf ]]; then
		rw_grp 3 "THIS MACHINE ASKS"
		conf_lines '$1 == "nameserver" || $1 == "search" { gsub(/\|/, "!"); k = $1; $1 = ""; sub(/^ /, ""); print "Y|3|fwd|" k "||" clean($0) "|g||/etc/resolv.conf" }' /etc/resolv.conf
	fi
	rw_fact end 1
	return 0
}

# --- History ----------------------------------------------------------------------
# One line per state of a change, appended: number, state (sent, done, failed, not
# confirmed), time, what (add, edit, delete, undo:N), provider, zone id, zone, old
# record, new record (their fields split by \036). A line "sent" that never got a
# second one is a change that was cut off: not confirmed.
RS_=$'\036'
# Nothing of this file is trusted: a line is used only when every field has the form this
# tool writes. mode=list prints the last state of each change, newest first, then the change
# undo takes (U) or why there is none (W), and how many lines were not used (B).
HIST_AWK=$REC_AWK'
function recok(r,   f) {
	if (r == "") return 1
	if (split(r, f, "\036") != 9) return 0
	if (f[1] !~ /^[A-Za-z0-9_-]*$/ || f[2] !~ /^[A-Z]+$/ || !host(f[3]) || num(f[4]) == "" || f[5] != "" && num(f[5]) == "") return 0
	if (f[6] !~ /^[01]?$/ || f[7] == "" || clean(f[7]) != f[7] || f[9] != "") return 0
	return f[8] ~ /^("(data|ttl|priority|port|weight|service|protocol|Value|comment|tags)":("([^"\\]|\\.)*"|[0-9]+|\[("([^"\\]|\\.)*",?)*\]),?)*$/
}
BEGIN { S = "\037"; max = 0; bad = 0 }
{
	n = split($0, f, S)
	if (n != 9 || f[1] !~ /^[0-9]+$/ || length(f[1]) > 9 || f[2] !~ /^(sent|done|failed|not confirmed)$/ || f[3] !~ /^[0-9: -]+$/ || f[4] !~ /^(add|edit|delete|undo:[0-9]+)$/ || index(" " provs " ", " " f[5] " ") == 0 || f[6] !~ /^[A-Za-z0-9_.-]+$/ || !host(f[7]) || f[8] f[9] == "" || !recok(f[8]) || !recok(f[9])) { bad++; next }
	id = f[1] + 0
	if (id > max) max = id
	last[id] = $0; st[id] = (f[2] == "sent" ? "not confirmed" : f[2]); op[id] = f[4]
	if (f[4] ~ /^undo:/) back[substr(f[4], 6) + 0] = id
}
END {
	if (mode == "next") { print max + 1; exit }
	u = ""
	for (i = max; i > 0; i--) if (i in last) {
		if (shown++ < 300) print last[i]
		if (u != "" || op[i] ~ /^undo:/ || st[i] == "failed") continue
		if ((i in back) && st[back[i]] == "done") continue
		if ((i in back) && st[back[i]] == "not confirmed") u = "W" S "the undo of change " i " is not confirmed: look at the zone and put it right by hand"
		else if (st[i] != "done") u = "W" S "the last change (" op[i] ", number " i ") is not confirmed: look at the zone and put it right by hand"
		else u = "U" S last[i]
	}
	print (u == "" ? "W" S "there is no change to undo" : u)
	print "B" S bad
}
'
hist_read() { # -> H_L, one line per change, its last state, newest first ; P_HIST, UL, UW, H_BAD
	local l i=0 st ts op p z o n c what x
	H_L=() P_HIST="" UL="" UW="there is no change to undo" H_BAD=0
	[[ -f $HIST && -r $HIST ]] || return 0
	lines_of "$(LC_ALL=C awk -v mode=list -v provs="$PROVS" "$HIST_AWK" "$HIST")"
	for l in ${LN[@]+"${LN[@]}"}; do
		case $l in
		U"$S"*) UL=${l#U"$S"} ;;
		W"$S"*) UW=${l#W"$S"} ;;
		B"$S"*) H_BAD=${l#B"$S"} ;;
		*) H_L+=("$l") ;;
		esac
	done
	for l in ${H_L[@]+"${H_L[@]}"}; do
		hist_split "$l"
		st=$H_ST ts=$H_TS op=$H_OP p=$H_P z=$H_Z o=$H_O n=$H_N
		[[ $st == sent ]] && st="not confirmed"
		case $st in done) c=g ;; failed) c=d ;; *) c=y ;; esac
		rec_split "${n:-$o}"
		fqdn "$C_NAME" "$z"
		x="$C_TYPE $FQ"
		prov_label "$p"
		rec_text "$o"
		what=$RT
		rec_text "$n"
		cell what "$what"
		cell RT "$RT"
		P_HIST+="Y|4|hist|$ts|$i|$st|$c|$op¦$x¦$PL¦$what¦$RT|${what:-nothing} → ${RT:-nothing}"$'\n'
		i=$((i + 1))
	done
	[[ $H_BAD == 0 ]] || P_HIST+="Y|4|note|not used||$H_BAD lines|y||lines of history.log that do not have the form this tool writes"$'\n'
}
cell() { # var text : safe in a row of lib/rows.sh
	local _t=${2//|/!}
	_t=${_t//¦/!}
	ctl_clean "$1" "$_t"
}
hist_split() { # line -> H_ID H_ST H_TS H_OP H_P H_ZID H_Z H_O H_N
	local r=$1
	H_ID=${r%%"$S"*} r=${r#*"$S"}
	H_ST=${r%%"$S"*} r=${r#*"$S"}
	H_TS=${r%%"$S"*} r=${r#*"$S"}
	H_OP=${r%%"$S"*} r=${r#*"$S"}
	H_P=${r%%"$S"*} r=${r#*"$S"}
	H_ZID=${r%%"$S"*} r=${r#*"$S"}
	H_Z=${r%%"$S"*} r=${r#*"$S"}
	H_O=${r%%"$S"*} H_N=${r#*"$S"}
	H_O=${H_O//$RS_/$S} H_N=${H_N//$RS_/$S}
}
hist_add() { # number state op old new : appended only
	local ts
	[[ -z $GATE ]] || return 1
	ts=$(date '+%Y-%m-%d %H:%M:%S')
	{ printf '%s\n' "$1$S$2$S$ts$S$3$S$Z_P$S$Z_ID$S$Z_N$S${4//$S/$RS_}$S${5//$S/$RS_}" >>"$HIST"; } 2>/dev/null
}
hist_end() { # as hist_add, for the result: under the lock, since hist_open may be trimming the file
	local rc=0
	ut_lock "$HIST.lock" 15 || {
		hist_add "$@"
		return
	}
	hist_add "$@" || rc=1
	ut_unlock "$HIST.lock"
	return $rc
}
hist_open() { # op old new : notes the change as sent -> HN ; 1 = it cannot be written
	local rc=0 n
	[[ -z $GATE ]] || return 1
	ut_lock "$HIST.lock" 15 || return 1
	if [[ ! -e $HIST ]]; then (umask 077 && : >>"$HIST") 2>/dev/null; fi
	HN=$(LC_ALL=C awk -v mode=next -v provs="$PROVS" "$HIST_AWK" "$HIST" 2>/dev/null)
	if [[ $HN =~ ^[1-9][0-9]{0,8}$ ]]; then
		n=$(LC_ALL=C awk 'END { print NR }' "$HIST")
		if ((${n:-0} > 4000)); then # the newest 2000 lines stay
			if (umask 077 && tail -n 2000 "$HIST" >"$HIST.tmp") 2>/dev/null; then mv -f -- "$HIST.tmp" "$HIST"; else rm -f -- "$HIST.tmp"; fi
		fi
		# A line that was cut off has no end: the next one must not grow on to it.
		[[ -s $HIST && -n $(tail -c 1 "$HIST") ]] && printf '\n' >>"$HIST"
		hist_add "$HN" sent "$1" "$2" "$3" || rc=1
	else rc=1; fi
	ut_unlock "$HIST.lock"
	return $rc
}

# --- Values -----------------------------------------------------------------------
rec_text() { # line -> RT, for a reader
	local t
	RT=""
	[[ -n $1 ]] || return 0
	rec_split "$1"
	ttl_word "$C_TTL"
	t=$TW
	RT="$C_VAL${C_PRIO:+ (priority $C_PRIO)}, TTL $t"
	[[ $C_PX == 1 ]] && RT+=", proxied"
	return 0
}
bad() { # var why
	BADV=$1 BADW=$2
	return 1
}
is_v4() {
	local IFS=. o LC_ALL=C
	[[ $1 =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
	for o in $1; do ((10#$o < 256)) && [[ $o == 0 || $o != 0* ]] || return 1; done
}
is_v6() {
	local a=$1 n LC_ALL=C
	[[ $a =~ ^[0-9A-Fa-f:]+(\.[0-9]+\.[0-9]+\.[0-9]+)?$ && $a == *:*:* && $a != *:::* && $a != *::*::* ]] || return 1
	[[ $a != *.* ]] || { is_v4 "${a##*:}" || return 1; a="${a%:*}:0:0"; }
	n=${a//[!:]/}
	n=${#n}
	[[ ! $a =~ [0-9A-Fa-f]{5} ]] || return 1
	if [[ $a == *::* ]]; then ((n <= 7)); else ((n == 7)) && [[ $a != :* && $a != *: ]]; fi
}
is_host() { # name : letters, digits, - and _ ; a wildcard only in front
	local LC_ALL=C l h=${1%.} # a letter is a to z, not an accented one
	[[ ${#h} -le 253 && $h =~ ^(\*\.)?[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?(\.[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?)*$ ]] || return 1
	while [[ -n $h ]]; do
		l=${h%%.*}
		((${#l} <= 63)) || return 1
		[[ $h == *.* ]] || break
		h=${h#*.}
	done
}
raw_of() { # provider : C_* -> C_RAW, the JSON this provider gets for the value (GoDaddy and Route 53 keep it per set)
	local v=$C_VAL
	case $1 in
	godaddy)
		ut_json "$v"
		C_RAW="\"data\":$UT_JS,\"ttl\":$C_TTL${C_PRIO:+,\"priority\":$C_PRIO}"
		;;
	route53)
		case $C_TYPE in
		TXT)
			txt_quote "$v"
			octal "$TQ"
			;;
		CNAME | NS | MX | SRV) v="${C_PRIO:+$C_PRIO }${v%.}." ;;
		esac
		ut_json "$v"
		C_RAW="\"Value\":$UT_JS"
		;;
	*) C_RAW="" ;;
	esac
}
norm_val() { # type value -> NV : host names in small letters, IPv6 in its one short form
	NV=$2
	case $1 in
	CNAME | MX | NS | PTR | ALIAS | SRV)
		NV=$(printf '%s' "$2" | LC_ALL=C tr '[:upper:]' '[:lower:]')
		[[ $NV == . || $NV == *" ." ]] || NV=${NV%.}
		;;
	AAAA) NV=$(printf '%s\n' "$2" | LC_ALL=C awk "$REC_AWK"'{ print ip6($0) }') ;;
	esac
}
near_ttl() { # provider ttl -> NT : Linode knows some values only and takes the nearest
	local t d best=99999999
	NT=$2
	[[ $1 == linode ]] && (($2 > 0)) || return 0
	for t in 300 3600 7200 14400 28800 57600 86400 172800 345600 604800 1209600 2419200; do
		d=$((t > $2 ? t - $2 : $2 - t))
		((d < best)) && best=$d NT=$t
	done
	return 0
}
new_rec() { # provider zone name type value ttl priority proxied [ttl it has] -> N_L ; 1 = BADV BADW
	local p=$1 z=$2 n=$3 t=$4 v=$5 ttl=$6 pr=$7 px=$8 has=${9:-} a b h lo=30 hi=604800
	N_L=""
	[[ $t != *[a-z]* ]] || t=$(printf '%s' "$t" | LC_ALL=C tr '[:lower:]' '[:upper:]')
	case $t in A | AAAA | CNAME | MX | TXT | NS | SRV | CAA) ;; *) bad F_T "a type is A, AAAA, CNAME, MX, TXT, NS, SRV or CAA" || return ;; esac
	[[ $n$v != *[[:cntrl:]]* ]] || bad F_N "control characters are not allowed" || return
	n=${n%.}
	n=$(printf '%s' "$n" | LC_ALL=C tr '[:upper:]' '[:lower:]')
	[[ $n == "$z" || -z $n ]] && n=@
	n=${n%."$z"}
	if [[ $n != @ && $n != "*" ]] && ! is_host "$n"; then
		[[ $n == *[!\ -~]* ]] && bad F_N "write an international name in its xn-- form" || bad F_N "not a host name (www, *.dev, @ for the zone itself)"
		return
	fi
	case $p:$t:$n in
	namecheap:*) bad F_T "Namecheap replaces all records of a zone at once: this tool only shows them" || return ;;
	godaddy:SRV:* | godaddy:CAA:* | linode:SRV:*)
		prov_label "$p"
		bad F_T "$t records of $PL are only shown: add it on their page"
		return
		;;
	godaddy:NS:@) bad F_T "GoDaddy manages the name servers of the zone itself" || return ;;
	esac
	fqdn "$n" "$z"
	((${#FQ} <= 253)) || bad F_N "the name is too long" || return
	[[ $t == TXT ]] || v=${v#"${v%%[![:space:]]*}"} v=${v%"${v##*[![:space:]]}"} # blanks belong to a text
	[[ -n $v ]] || bad F_V "a value is needed" || return
	case $t in
	A) is_v4 "$v" || bad F_V "not an IPv4 address" || return ;;
	AAAA) is_v6 "$v" || bad F_V "not an IPv6 address" || return ;;
	CNAME | MX | NS)
		[[ $v == @ ]] && v=$z
		if [[ $t == MX && $v == . ]]; then
			[[ -z $pr || $pr =~ ^0+$ ]] || bad F_P "\"no mail\" (the host .) has priority 0" || return
			pr=0
		else
			v=${v%.}
			if is_v4 "$v" || ! is_host "$v" || [[ $v == \** ]]; then
				bad F_V "a host name is needed, not an address or a URL"
				return
			fi
			[[ $t != CNAME || $n != @ ]] || bad F_N "a CNAME cannot stand at the zone itself: it would hide its NS and MX" || return
			norm_val CNAME "$v"
			v=$NV
			[[ $t != CNAME || $v != "$FQ" ]] || bad F_V "it would point at itself" || return
		fi
		;;
	SRV)
		[[ $v =~ ^([0-9]{1,5})\ +([0-9]{1,5})\ +([^ ]+)$ ]] || bad F_V "SRV: weight port target, as in 5 5060 sip.example.com" || return
		a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} h=${BASH_REMATCH[3]%.}
		((10#$a < 65536 && 10#$b < 65536)) && is_host "$h" || bad F_V "SRV: numbers below 65536 and a host name" || return
		[[ $n == _*._* ]] || bad F_N "SRV: the name starts with _service._protocol" || return
		v="$((10#$a)) $((10#$b)) $h"
		;;
	CAA)
		[[ $v =~ ^([0-9]{1,3})\ +(issue|issuewild|iodef|issuemail)\ +\"?([^\"\\]*)\"?$ ]] || bad F_V 'CAA: flag tag value, as in 0 issue "letsencrypt.org"' || return
		((10#${BASH_REMATCH[1]} < 256)) || bad F_V "the flag is 0 to 255" || return
		v="$((10#${BASH_REMATCH[1]})) ${BASH_REMATCH[2]} \"${BASH_REMATCH[3]}\""
		if [[ $p == linode && $v != 0\ * ]]; then bad F_V "Linode knows no CAA flag: it is always 0" || return; fi
		;;
	TXT) ((${#v} <= 2048)) || bad F_V "longer than 2048 characters" || return ;;
	esac
	case $t in AAAA | SRV)
		norm_val "$t" "$v"
		v=$NV
		;;
	esac
	if [[ $t == MX || $t == SRV ]]; then
		[[ ${pr:=10} =~ ^[0-9]{1,5}$ ]] && ((10#$pr < 65536)) || bad F_P "a priority is 0 to 65535" || return
		pr=$((10#$pr))
	else pr=""; fi
	[[ $ttl == auto ]] && ttl=1
	[[ $ttl == default ]] && ttl=0
	[[ -n $ttl ]] || { if [[ $p == cloudflare ]]; then ttl=1; else ttl=3600; fi; }
	case $p in
	cloudflare) lo=60 hi=86400 ;;
	porkbun) lo=600 ;;
	linode) lo=300 hi=2419200 ;;
	route53) lo=0 hi=2147483647 ;;
	esac
	if [[ $ttl == "$has" ]]; then
		: # what it has already may stay
	elif [[ $ttl =~ ^[0-9]{1,10}$ ]] && ttl=$((10#$ttl)) && { ((ttl >= lo && ttl <= hi)) || [[ $p:$ttl == cloudflare:1 || $p:$ttl == linode:0 ]]; }; then
		near_ttl "$p" "$ttl"
		ttl=$NT
	else
		a=""
		[[ $p == cloudflare ]] && a=", or auto"
		[[ $p == linode ]] && a=", or default"
		prov_label "$p"
		bad F_TTL "a TTL at $PL is $lo to $hi seconds$a"
		return
	fi
	if [[ $p == cloudflare ]]; then
		[[ $px == 1 && ($t == A || $t == AAAA || $t == CNAME) ]] && px=1 ttl=1 || px=0
	else px=""; fi
	C_ID="" C_TYPE=$t C_NAME=$n C_TTL=$ttl C_PRIO=$pr C_PX=$px C_VAL=$v C_RO=""
	raw_of "$p"
	N_L="$S$t$S$n$S$ttl$S$pr$S$px$S$v$S$C_RAW$S"
}
octal() { # text -> v (of raw_of) : Route 53 takes letters beyond ASCII as \ooo only
	local LC_ALL=C s=$1 c n
	v=$s
	[[ $s == *[$'\x80'-$'\xff']* ]] || return 0
	v=""
	while [[ -n $s ]]; do
		c=${s:0:1} s=${s:1}
		if [[ $c == [$'\x80'-$'\xff'] ]]; then
			printf -v n '%d' "'$c"
			printf -v c '\\%03o' "$((n & 255))"
		fi
		v+=$c
	done
}
txt_quote() { # text -> TQ : "part" "part", each at most 255 bytes
	local LC_ALL=C s=$1 part k
	TQ=""
	while :; do
		k=255
		while [[ ${s:k:1} == [$'\x80'-$'\xbf'] ]]; do k=$((k - 1)); done # never inside a letter
		part=${s:0:k} s=${s:k}
		part=${part//\\/\\\\}
		part=${part//\"/\\\"}
		TQ+="${TQ:+ }\"$part\""
		[[ -n $s ]] || break
	done
}

# --- Changing ---------------------------------------------------------------------
js_field() { ut_json "$2"; JB+="${JB:+,}\"$1\":$UT_JS"; }
js_num() { JB+="${JB:+,}\"$1\":$2"; }
body_of() { # provider zone line -> JB, the JSON fields of a record
	local p=$1 z=$2 w po t v
	rec_split "$3"
	JB="" v=$C_VAL
	fqdn "$C_NAME" "$z"
	case $C_TYPE in SRV | CAA) # weight, port, target ; flag, tag, value
		w=${v%% *} t=${v#* }
		po=${t%% *} t=${t#* }
		t=${t#\"} t=${t%\"}
		;;
	esac
	case $p in
	cloudflare)
		js_field type "$C_TYPE"
		js_field name "$FQ"
		js_num ttl "$C_TTL"
		case $C_TYPE in
		SRV)
			ut_json "$t"
			JB+=",\"data\":{\"priority\":$C_PRIO,\"weight\":$w,\"port\":$po,\"target\":$UT_JS}"
			;;
		CAA)
			ut_json "$t"
			JB+=",\"data\":{\"flags\":$w,\"tag\":\"$po\",\"value\":$UT_JS}"
			;;
		TXT)
			txt_quote "$v"
			js_field content "$TQ"
			;;
		*) js_field content "$v" ;;
		esac
		[[ $C_TYPE == MX ]] && js_num priority "$C_PRIO"
		case $C_TYPE in A | AAAA | CNAME) if [[ $C_PX == 1 ]]; then js_num proxied true; else js_num proxied false; fi ;; esac
		;;
	digitalocean)
		js_field type "$C_TYPE"
		js_field name "$C_NAME"
		((C_TTL)) && js_num ttl "$C_TTL"
		case $C_TYPE in
		CNAME | MX | NS) js_field data "${v%.}." ;; # a full name ends with a dot, "www" alone would be inside the zone
		SRV)
			js_field data "${t%.}."
			js_num weight "$w"
			js_num port "$po"
			;;
		CAA)
			[[ $po == iodef || $t == *. ]] || t+=. # "Data needs to end with a dot (.)"
			js_field data "$t"
			js_num flags "$w"
			js_field tag "$po"
			;;
		*) js_field data "$v" ;;
		esac
		[[ -n $C_PRIO ]] && js_num priority "$C_PRIO"
		;;
	linode)
		js_field type "$C_TYPE"
		if [[ $C_NAME == @ ]]; then js_field name ""; else js_field name "$C_NAME"; fi
		js_num ttl_sec "$C_TTL"
		if [[ $C_TYPE == CAA ]]; then
			js_field target "$t"
			js_field tag "$po"
		else js_field target "$v"; fi
		[[ -n $C_PRIO ]] && js_num priority "$C_PRIO"
		;;
	vultr | porkbun)
		w=data
		[[ $p == porkbun ]] && w=content
		js_field type "$C_TYPE"
		if [[ $C_NAME == @ ]]; then js_field name ""; else js_field name "$C_NAME"; fi
		if [[ $p == vultr && $C_TYPE == TXT ]]; then
			txt_quote "$v"
			v=$TQ
		fi
		js_field "$w" "$v"
		((C_TTL)) && js_num ttl "$C_TTL"
		if [[ -n $C_PRIO ]]; then if [[ $p == vultr ]]; then js_num priority "$C_PRIO"; else js_num prio "$C_PRIO"; fi; fi
		;;
	esac
}
key_of() { # C_* -> KEY: the same type, name, priority and value = the same record
	KEY="$C_TYPE$S$C_NAME$S$C_PRIO$S$C_VAL"
}
same_rec() { # line line
	rec_split "$1"
	key_of
	local a=$KEY
	rec_split "$2"
	key_of
	[[ $a == "$KEY" ]]
}
fresh() { # -> W_L : the zone as the provider has it now
	local l
	W_L=()
	W_OK=0
	read_pages records "$Z_P" "$Z_ID" "$Z_N" || return 1
	for l in ${RP_L[@]+"${RP_L[@]}"}; do W_L+=("${l#R"$S"}"); done
	W_OK=1
	return 0
}
look() { # old new : one pass over W_L -> ON lines that are exactly old, OK_ the same record as old,
	# NK the same record as new, NL its line, CF a record a CNAME cannot stand beside
	local l o="" n="" t="" nm="" om=""
	ON=0 OK_=0 NK=0 NL="" CF=""
	if [[ -n $1 ]]; then
		rec_split "$1"
		key_of
		o=$KEY om=$C_NAME
	fi
	if [[ -n $2 ]]; then
		rec_split "$2"
		key_of
		n=$KEY t=$C_TYPE nm=$C_NAME
	fi
	for l in ${W_L[@]+"${W_L[@]}"}; do
		# Most lines are about another name: no need to take them apart.
		[[ -n $om && $l == *"$S$om$S"* || -n $nm && $l == *"$S$nm$S"* ]] || continue
		[[ -n $1 && $l == "$1" ]] && ON=$((ON + 1))
		rec_split "$l"
		key_of
		[[ -n $o && $KEY == "$o" ]] && OK_=$((OK_ + 1))
		[[ -n $n && $KEY == "$n" ]] && NK=$((NK + 1)) NL=$l
		[[ -n $n && $C_NAME == "$nm" && $l != "$1" && $KEY != "$n" && ($t == CNAME || $C_TYPE == CNAME) ]] && CF=$C_TYPE
	done
	return 0
}
set_lines() { # type name : from W_L -> SET, the JSON part of every record of that set, sorted
	local l
	SET="" SETRO=""
	local -a s=()
	for l in ${W_L[@]+"${W_L[@]}"}; do
		[[ $l == *"$S$1$S$2$S"* ]] || continue
		rec_split "$l"
		[[ $C_TYPE == "$1" && $C_NAME == "$2" ]] || continue
		[[ -z $C_RO || $C_RO == "$RO_DIRTY" ]] || SETRO=$C_RO
		s+=("$C_RAW")
	done
	((${#s[@]})) && SET=$(printf '%s\n' "${s[@]}" | LC_ALL=C sort)
	return 0
}
set_send() { # old new : GoDaddy and Route 53 keep all records of one name and type together
	# The records beside the changed one go back exactly as they came (C_RAW), never re-made.
	local old=$1 new=$2 l t n ttl ottl="" gone=0 cnt=0 body="" osig="" oraw="" nraw="" b
	rec_split "$old"
	oraw=$C_RAW ottl=$C_TTL
	rec_split "${new:-$old}"
	t=$C_TYPE n=$C_NAME ttl=$C_TTL
	[[ -n $new ]] && nraw=$C_RAW
	set_lines "$t" "$n"
	[[ -z $SETRO ]] || {
		AE="a record beside it cannot be changed: $SETRO" AU=0
		return 1
	}
	if [[ $Z_P == godaddy ]]; then
		urlenc "$n"
		b="/v1/domains/$Z_N/records/$t/$UE"
		if [[ -z $old ]]; then # adds to the set, replaces nothing
			ut_json "$n"
			api godaddy PATCH "/v1/domains/$Z_N/records" "[{\"type\":\"$t\",\"name\":$UT_JS,$nraw}]"
			return
		fi
		# PUT and DELETE replace the whole set. Read it once more, by the one address the
		# reference describes, and go on only when both readings say the same.
		if ! gd_pages "$b" "$Z_N"; then
			AU=0
			return 1
		fi
		l=$SET
		W_L=()
		for body in ${RP_L[@]+"${RP_L[@]}"}; do W_L+=("${body#R"$S"}"); done
		body=""
		set_lines "$t" "$n"
		if [[ $SET != "$l" || -z $SET ]]; then
			AE="GoDaddy gave two different answers for the $t records of this name: nothing was sent" AU=0
			return 1
		fi
	fi
	lines_of "$SET"
	osig=""
	for l in ${LN[@]+"${LN[@]}"}; do
		[[ -n $l ]] || {
			AE="a record of this set could not be read" AU=0
			return 1
		}
		osig+="${osig:+,}{$l}"
		if [[ -n $old && $l == "$oraw" ]] && ((! gone)); then
			gone=1
			continue
		fi
		body+="${body:+,}{$l}" cnt=$((cnt + 1))
	done
	if [[ -n $old ]] && ((! gone)); then
		AE="the record is not in its set any more: nothing was sent" AU=0
		return 1
	fi
	[[ -n $nraw ]] && body+="${body:+,}{$nraw}" cnt=$((cnt + 1))
	if [[ $Z_P == godaddy ]]; then
		if ((cnt)); then api godaddy PUT "$b" "[$body]"; else api godaddy DELETE "$b"; fi
		return
	fi
	if [[ -z $ottl || $ottl == 0 ]] || [[ -z $old ]]; then
		for l in ${W_L[@]+"${W_L[@]}"}; do
			rec_split "$l"
			[[ $C_TYPE == "$t" && $C_NAME == "$n" ]] && ottl=$C_TTL
		done
	fi
	[[ -n $new ]] || ttl=$ottl
	fqdn "$n" "$Z_N"
	ut_json "$FQ."
	# One batch, all or nothing. The old set is deleted as it was read: Route 53 refuses
	# the batch when the set has changed since.
	l=""
	[[ -n $osig ]] && l="{\"Action\":\"DELETE\",\"ResourceRecordSet\":{\"Name\":$UT_JS,\"Type\":\"$t\",\"TTL\":$ottl,\"ResourceRecords\":[$osig]}}"
	((cnt)) && l+="${l:+,}{\"Action\":\"CREATE\",\"ResourceRecordSet\":{\"Name\":$UT_JS,\"Type\":\"$t\",\"TTL\":$ttl,\"ResourceRecords\":[$body]}}"
	l="{\"Changes\":[$l]}"
	if ! { printf '%s' "$l" >"$TD/batch.json"; } 2>/dev/null || [[ $(cat "$TD/batch.json") != "$l" ]]; then
		AE="the temporary folder is full: nothing was sent" AU=0
		return 1
	fi
	aws_run change-resource-record-sets --hosted-zone-id "$Z_ID" --change-batch file://batch.json
}
send() { # old new : one request that writes
	local id m=POST u
	AE="" AU=0
	case $Z_P in godaddy | route53)
		set_send "$1" "$2"
		return
		;;
	esac
	rec_split "$1"
	id=$C_ID
	[[ -z $1 || $id =~ ^[A-Za-z0-9_-]+$ ]] || {
		AE="the record has no usable number"
		return 1
	}
	case $Z_P in
	cloudflare) u="/zones/$Z_ID/dns_records" ;;
	digitalocean) u="/v2/domains/$Z_N/records" ;;
	linode) u="/v4/domains/$Z_ID/records" ;;
	vultr) u="/v2/domains/$Z_N/records" ;;
	porkbun) if [[ -z $1 ]]; then u="/dns/create/$Z_N"; elif [[ -z $2 ]]; then u="/dns/delete/$Z_N/$id"; else u="/dns/edit/$Z_N/$id"; fi ;;
	*)
		AE="the tool does not change records of this provider"
		return 1
		;;
	esac
	JB=""
	if [[ -n $2 ]]; then
		body_of "$Z_P" "$Z_N" "$2"
		[[ -n $JB ]] || {
			AE="the request could not be made"
			return 1
		}
		[[ -z $1 && $Z_P == cloudflare && -n $C_RAW ]] && JB+=",$C_RAW" # an undone delete: comment and tags
	fi
	if [[ -n $1 && $Z_P != porkbun ]]; then
		u+="/$id"
		if [[ -z $2 ]]; then m=DELETE; elif [[ $Z_P == linode ]]; then m=PUT; else m=PATCH; fi
	fi
	[[ -n $JB ]] && JB="{$JB}" # not inside ${JB:+…}: bash 3.2 keeps the backslash that needs
	api "$Z_P" "$m" "$u" "$JB"
}
ttl_word() { # ttl -> TW
	case $1 in 0) TW=default ;; 1) TW=auto ;; *) TW=$1 ;; esac
}
apply() { # op old new : read again, compare, note it, send it, read it back. 0 done, 1 failed, 3 not confirmed
	local op=$1 old=$2 new=$3 l rc=0 au ok0 nk0 st why="" a="" b i tries=3 made="" set0=""
	[[ -z $GATE ]] || return 1
	if ((! W_KEEP || ! W_OK)) && ! fresh; then
		printf '  nothing was changed: %s\n' "$AE"
		return 1
	fi
	look "$old" "$new"
	if [[ -n $old ]] && ((! ON)); then
		printf '  nothing was changed: the record is not as it was when it was read. Read the zone again (r).\n'
		return 1
	fi
	[[ -n $old && -n $new ]] && same_rec "$old" "$new" && a=ttl # only the TTL or the proxy changes
	if [[ -n $new && -z $a ]] && ((NK)); then
		printf '  nothing was changed: this record is there already\n'
		return 1
	fi
	if [[ -n $CF ]]; then
		rec_split "$new"
		printf '  nothing was changed: %s has a %s record, and a CNAME stands alone\n' "$C_NAME" "$CF"
		return 1
	fi
	ok0=$OK_ nk0=$NK
	rec_split "${new:-$old}"
	case $Z_P in godaddy | route53)
		set_lines "$C_TYPE" "$C_NAME"
		set0=$SET
		;;
	esac
	hist_open "$op" "$old" "$new" || {
		printf '  nothing was changed: the history cannot be written (%s)\n' "$HIST"
		return 1
	}
	send "$old" "$new" || rc=1
	why=$AE au=$AU
	if ((rc && au == 0)); then # it never left this machine
		hist_end "$HN" failed "$op" "$old" "$new"
		W_OK=0
		printf '  nothing was sent: %s\n' "$why"
		return 1
	fi
	# Whatever it said, look: a request that ran out of time may have been done, and so may
	# one whose answer came back damaged.
	st="not confirmed"
	((rc && au == 2)) && tries=1
	for ((i = 1; i <= tries; i++)); do
		if fresh; then
			look "$old" "$new"
			if [[ -z $new ]]; then
				((OK_ < ok0)) && st="done"
			elif [[ -n $a ]]; then
				rec_split "$old"
				b="$C_TTL$S$C_PX"
				rec_split "$NL"
				((NK)) && [[ $C_TTL$S$C_PX != "$b" ]] && st="done" made=$NL
			elif ((NK > nk0)) && { [[ -z $old ]] || ((OK_ < ok0)); }; then
				st="done" made=$NL
			fi
			[[ $st == "done" ]] && break
			((rc && au == 2)) && st=failed
		elif ((! rc)); then why=$AE; fi
		((i < tries)) && sleep 1
	done
	[[ -z $made ]] || { l=$new new=$made; }
	hist_end "$HN" "$st" "$op" "$old" "$new" || printf '  The history could not be written: it still says "not confirmed" for this change (%s).\n' "$HIST"
	case $st in
	failed)
		printf '  the provider did not take it: %s\n' "$why"
		return 1
		;;
	done) ;;
	*)
		printf '  NOT CONFIRMED: %s\n  It was sent once and is not sent again. Read the zone before you try once more.\n' "${why:-the provider said yes, but the zone does not show it yet}"
		return 3
		;;
	esac
	((rc)) && printf '  the answer was: %s\n' "$why"
	printf '  written, read back and compared: it is there as asked\n'
	if [[ -n $made ]]; then
		rec_split "$l"
		a=$C_TTL b=$C_PX
		rec_split "$made"
		if [[ $C_TTL != "$a" ]]; then
			ttl_word "$a"
			a=$TW
			ttl_word "$C_TTL"
			printf '  but the provider made TTL %s of %s\n' "$TW" "$a"
		fi
		[[ $C_PX == "$b" ]] || printf '  but the provider made proxied = %s of %s\n' "$C_PX" "$b"
	fi
	case $Z_P in godaddy | route53) # the set was replaced: is everything beside it still there, unchanged ?
		rec_split "${new:-$old}"
		set_lines "$C_TYPE" "$C_NAME"
		b=$SET
		rec_split "$old"
		a=$C_RAW
		lines_of "$set0"
		for l in ${LN[@]+"${LN[@]}"}; do
			[[ $l != "$a" ]] || continue
			[[ $'\n'$b$'\n' == *$'\n'"$l"$'\n'* ]] && continue
			cell l "$l"
			printf '  CAREFUL: a record beside it is gone or changed: %s\n' "$l"
		done
		;;
	esac
	return 0
}
ssh_names() { # -> SSHN, the host names of hosts.conf and ~/.ssh/config, in small letters, between spaces
	local l
	[[ -z $SSHN ]] || return 0
	SSHN=$(for l in "$ROOT_DIR/hosts.conf" "$HOME/.ssh/config"; do [[ -f $l && -r $l ]] && LC_ALL=C awk '!/^[ \t]*#/' "$l"; done | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -c 'a-z0-9_.\n-' ' ' | LC_ALL=C tr '\n' ' ')
	SSHN=" $SSHN "
}
guard_of() { # line -> GN: names to type before it goes, GW why ; looks at the zone in R_L
	local l me v i more
	local -a from=() names=()
	GN="" GW=""
	rec_split "$1"
	fqdn "$C_NAME" "$Z_N"
	me=$FQ v=$C_VAL
	case $C_TYPE in NS | MX) GN=$FQ GW="an $C_TYPE record" ;; esac
	[[ $C_NAME == @ && $C_TYPE != TXT && $C_TYPE != CAA ]] && GN=$FQ GW="a record of the zone itself"
	case $C_TYPE in A | AAAA | CNAME | ALIAS) ;; *) return 0 ;; esac
	nt_ssh_session >/dev/null 2>&1
	[[ -n ${NT_MINE:-} ]] || NT_MINE=$(nt_addrs 2>/dev/null | tr '\n' ' ')
	ssh_names
	# The CNAMEs of the zone, once: which names lead to this one, and where this one leads.
	for l in ${R_L[@]+"${R_L[@]}"}; do
		[[ $l == *"${S}CNAME$S"* ]] || continue
		rec_split "$l"
		[[ $C_TYPE == CNAME ]] || continue
		fqdn "$C_NAME" "$Z_N"
		from+=("$FQ $C_VAL")
	done
	names=("$me")
	for ((i = 0; i < ${#names[@]} && i < 200; i++)); do
		if [[ $SSHN == *" ${names[i]} "* ]]; then
			GN=$me GW="your SSH hosts use this name"
			[[ $i == 0 ]] || GW="your SSH host ${names[i]} leads here"
			return 0
		fi
		for l in ${from[@]+"${from[@]}"}; do [[ ${l#* } == "${names[i]}" && " ${names[*]} " != *" ${l%% *} "* ]] && names+=("${l%% *}"); done
	done
	for ((i = 0; i < 9; i++)); do # forward, to an address of this machine
		[[ " $NT_MINE ${NT_SSH_LADDR:-} " == *" $v "* ]] && GN=$me GW="it leads to this machine" && return 0
		more=""
		for l in ${R_L[@]+"${R_L[@]}"}; do
			rec_split "$l"
			fqdn "$C_NAME" "$Z_N"
			[[ $FQ == "$v" ]] || continue
			case $C_TYPE in A | AAAA) [[ " $NT_MINE ${NT_SSH_LADDR:-} " == *" $C_VAL "* ]] && GN=$me GW="it leads to this machine" && return 0 ;; CNAME) more=$C_VAL ;; esac
		done
		[[ -n $more ]] || break
		v=$more
	done
	return 0
}
set_ttl() { # new line [more lines] : Route 53 has one TTL for all values of a name and type -> CL, SETN values beside it
	local l t n v new=$1
	shift
	SETN=0
	rec_split "$new"
	t=$C_TYPE n=$C_NAME v=""
	for l in "$@" ${R_L[@]+"${R_L[@]}"}; do
		[[ $l == *"$S$t$S$n$S"* ]] || continue
		rec_split "$l"
		[[ $C_TYPE == "$t" && $C_NAME == "$n" && -z $C_RO ]] && v=$C_TTL SETN=$((SETN + 1))
	done
	rec_split "$new"
	[[ -n $v ]] && C_TTL=$v
	rec_join
}
change() { # op old new : shows it, asks, runs apply. RC as apply
	local op=$1 old=$2 new=$3 n x typed="" SETN=0
	if [[ $Z_P == route53 && -n $new && ${#R_L[@]} -gt 0 ]]; then
		set_ttl "$new"
		[[ -n $old ]] || new=$CL
	fi
	rec_split "${new:-$old}"
	fqdn "$C_NAME" "$Z_N"
	prov_label "$Z_P"
	n="$C_TYPE $FQ"
	ZT=$n
	RC=1
	if [[ -n $old ]]; then
		rec_split "$old"
		if [[ -n $C_RO ]]; then
			printf '  %s%s: %s%s\n' "$YE" "$n" "$C_RO" "$R"
			return 1
		fi
	fi
	printf '\n  %s%s%s at %s\n' "$B" "$n" "$R" "$PL"
	rec_text "$old"
	printf '    old  %s%s%s\n' "$DI" "${RT:-nothing}" "$R"
	rec_text "$new"
	printf '    new  %s%s%s\n\n' "$A" "${RT:-nothing: the record is deleted}" "$R"
	if [[ -z $new && $Z_P == cloudflare ]]; then
		rec_split "$old"
		printf '  Undo brings the record back%s, with a new number; other settings of it are lost.\n\n' "${C_RAW:+ with its comment and tags}"
	fi
	((SETN > 1)) && [[ -n $old ]] && printf '  The TTL counts for all %s values of this name.\n\n' "$SETN"
	if [[ -n $old ]]; then
		guard_of "$old"
		if [[ -n $GN && (-z $new || $GW == it* || $GW == your*) ]]; then
			printf '  %sCareful: %s.%s\n' "$YE" "$GW" "$R"
			ask_name typed "  Type $GN to go on: " "$GN"
			if [[ $typed != "$GN" ]]; then
				printf '  %snot the name: nothing was changed%s\n' "$YE" "$R"
				return 1
			fi
		fi
	fi
	[[ -n $typed ]] || confirm_yes "  Send this to $PL? [y/N] " || return 1
	bg_dir || return 1
	TD=$BG_DIR
	x="${op%%:*} $n at $PL" # guard_of has used C_* and FQ since
	SHOWN_AS=$x run_shown apply "$op" "$old" "$new"
}
rec_open() { # the selected record -> RL ; toasts when there is none
	RL=""
	if ((SHEET != 1)) || ! sel_gi || [[ ${Y_KIND[$GI]} != rec ]]; then
		toast "select a record on the RECORDS sheet" "$YE"
		return 1
	fi
	rec_at "${Y_ARG[$GI]}"
}
zone_ready() {
	[[ -n $Z_N ]] && return 0
	toast "open a zone first (Enter on ZONES)" "$YE"
	return 1
}
changed_end() { # after change: back to the screen, the zone is read again
	if ((RC == 0)); then term_close "$1" "$GR"; elif ((RC == 3)); then term_close "not confirmed: look at the zone before you try again" "$RE"; else term_close "nothing was changed" "$YE"; fi
	hist_read
	((CLI_ON)) || start_records
}
rec_check() { # form check
	local pr=$F_P t=$F_T n=$F_N v=$F_V l
	case $F_PRE in
	"www pair") n=www t=CNAME v=$Z_N ;;
	"no mail (SPF)") n=@ t=TXT v="v=spf1 -all" ;;
	"Google mail") n=@ t=MX v=smtp.google.com pr=1 ;;
	"Microsoft mail") n=@ t=MX v="${Z_N//./-}.mail.protection.outlook.com" pr=0 ;;
	"CAA Let's Encrypt") n=@ t=CAA v='0 issue "letsencrypt.org"' ;;
	esac
	new_rec "$Z_P" "$Z_N" "$n" "$t" "$v" "$F_TTL" "$pr" "$([[ $F_PX == y ]] && echo 1)" "$F_HAS" || {
		form_bad "$BADV" "$BADW"
		return 1
	}
}
rec_form() { # title old-line(or empty) edit|new
	local pre="" ttl=3600
	F_PRE=none F_T=A F_N="" F_V="" F_P="" F_PX=n F_HAS=""
	[[ $Z_P == cloudflare ]] && ttl=auto
	if [[ -n $2 ]]; then
		rec_split "$2"
		ttl_word "$C_TTL"
		F_T=$C_TYPE F_N=$C_NAME F_V=$C_VAL F_P=$C_PRIO ttl=$TW
		[[ $C_PX == 1 ]] && F_PX=y
		[[ $3 == edit ]] && F_HAS=$C_TTL
	fi
	F_TTL=$ttl
	term_open "$1"
	form_new
	if [[ $3 == new ]]; then
		[[ -n $2 ]] || form_add F_PRE "Preset" pick none "fills in the fields below" "none|www pair|Google mail|Microsoft mail|no mail (SPF)|CAA Let's Encrypt"
		form_add F_T "Type" pick "$F_T" "" "A|AAAA|CNAME|MX|TXT|NS|SRV|CAA"
		form_add F_N "Name" text "$F_N" "www, *.dev, or @ for $Z_N itself"
	fi
	form_add F_V "Value" text "$F_V" "address, host name or text, without quotes"
	form_add F_TTL "TTL" text "$F_TTL" "seconds$([[ $Z_P == cloudflare ]] && echo ', or auto')"
	if [[ $3 == new || $F_T == MX || $F_T == SRV ]]; then form_add F_P "Priority" text "$F_P" "MX and SRV only"; fi
	if [[ $Z_P == cloudflare ]] && [[ $3 == new || $F_T == A || $F_T == AAAA || $F_T == CNAME ]]; then form_add F_PX "Proxied" yn "$F_PX" "through Cloudflare's network"; fi
	form_note "SRV: weight port target. CAA: 0 issue \"letsencrypt.org\"."
	form_run "Continue" rec_check || {
		term_close
		return 1
	}
}
can_write() {
	case $Z_P in namecheap)
		toast "Namecheap replaces all records of a zone at once: this tool only shows them" "$YE"
		return 1
		;;
	esac
}
do_add() { # [line to copy]
	zone_ready && can_write || return
	rec_form "New record in $Z_N" "${1:-}" new || return
	change add "" "$N_L"
	changed_end "added"
}
keep_id() { # old line, N_L : the number stays
	local id raw n
	rec_split "$1"
	id=$C_ID raw=$C_RAW n=$C_NAME
	rec_split "$N_L"
	C_ID=$id C_NAME=$n
	case $Z_P in
	cloudflare) C_RAW=$raw ;; # comment and tags stay as they are
	godaddy) # a text that stood in quotes there gets them again
		if [[ $C_TYPE == TXT && $raw == '"data":"\"'* ]]; then
			txt_quote "$C_VAL"
			ut_json "$TQ"
			C_RAW="\"data\":$UT_JS,\"ttl\":$C_TTL"
		fi
		;;
	esac
	rec_join
	N_L=$CL
}
same_all() { # line line : nothing a reader can see differs
	local a
	same_rec "$1" "$2" || return 1
	rec_split "$1"
	a=$C_TTL$S$C_PX
	rec_split "$2"
	[[ $a == "$C_TTL$S$C_PX" ]]
}
do_edit() {
	rec_open && can_write || return
	local old=$RL
	rec_split "$old"
	if [[ -n $C_RO ]]; then
		toast "$C_RO" "$YE"
		return
	fi
	fqdn "$C_NAME" "$Z_N"
	rec_form "Edit $C_TYPE $FQ" "$old" edit || return
	keep_id "$old"
	if same_all "$N_L" "$old"; then
		term_close "nothing changed"
		return
	fi
	change edit "$old" "$N_L"
	changed_end "changed"
}
do_delete() {
	rec_open && can_write || return
	term_open "Delete a record"
	change delete "$RL" ""
	changed_end "deleted"
}
do_undo() {
	local id op o n l old new
	hist_read
	if [[ -z $UL ]]; then
		if ((CLI_ON)); then cli_bad "$UW"; else toast "$UW" "$YE"; fi
		return
	fi
	hist_split "$UL"
	id=$H_ID op=$H_OP Z_P=$H_P Z_ID=$H_ZID Z_N=$H_Z o=$H_O n=$H_N
	term_open "Undo change $id ($op)"
	RC=1 R_L=()
	if ! bg_dir || ! { TD=$BG_DIR && fresh; }; then
		printf '  %s\n' "${AE:-no temporary folder}"
		term_close "nothing was changed: ${AE:-no temporary folder}" "$RE"
		((CLI_ON)) && cli_done 1
		return
	fi
	R_L=(${W_L[@]+"${W_L[@]}"})
	old="" new=""
	if [[ -n $n ]]; then # the record this change left: the same in every field, its number aside
		for l in ${W_L[@]+"${W_L[@]}"}; do [[ ${l#*"$S"} == "${n#*"$S"}" ]] && old=$l; done
		if [[ -z $old ]]; then
			printf '  The record is no longer as this change left it.\n'
			term_close "nothing was changed: somebody changed the record since" "$RE"
			((CLI_ON)) && cli_done 1
			return
		fi
	fi
	if [[ -n $o ]]; then
		rec_split "$o"
		[[ -n $old ]] && C_ID=${old%%"$S"*} || C_ID=""
		rec_join
		new=$CL
	fi
	change "undo:$id" "$old" "$new"
	changed_end "undone"
}

# --- BIND files -------------------------------------------------------------------
bind_out() { # lines of R_L
	local l v t w
	printf '; %s, exported %s\n; SOA is left out: the provider writes its own\n$ORIGIN %s.\n$TTL 3600\n' "$Z_N" "$(date '+%Y-%m-%d %H:%M')" "$Z_N"
	for l in ${R_L[@]+"${R_L[@]}"}; do
		rec_split "$l"
		v=$C_VAL t=$C_TTL w=""
		((t > 1)) || t=300
		[[ $C_TYPE == SOA ]] && continue
		is_host "$C_NAME" || [[ $C_NAME == [@*] ]] || w="its name is not a host name"
		[[ $C_RO == "$RO_DIRTY" ]] && w=$C_RO
		case $C_TYPE in
		A | AAAA | CAA | CNAME | NS | PTR | MX | SRV | TXT | SPF) ;;
		HTTPS | SVCB | TLSA | SSHFP | NAPTR | DS | DNSKEY | LOC | URI | SMIMEA | CERT) ;;
		*) w="$C_TYPE is not a type of the DNS: the provider makes it" ;;
		esac
		[[ $v == "alias of "* ]] && w="an alias of Route 53"
		if [[ -n $w ]]; then
			cell v "$v"
			cell C_NAME "$C_NAME"
			printf '; left out: %s %s %s (%s)\n' "$C_NAME" "$C_TYPE" "$v" "$w"
			continue
		fi
		case $C_TYPE in
		CNAME | NS | PTR | MX | SRV) v="${C_PRIO:+$C_PRIO }${v%.}." ;;
		TXT | SPF)
			txt_quote "$v"
			v=$TQ
			;;
		esac
		[[ $C_PX == 1 ]] && v+=" ; proxied"
		printf '%s\t%s\tIN\t%s\t%s\n' "$C_NAME" "$t" "$C_TYPE" "$v"
	done
}
# Zone lines ("1" first) and the lines of a BIND file ("2"): one record per output line,
# name S ttl S type S priority S value ; "!" lines say what was not read.
BIND_AWK=$REC_AWK'
function abs(n) { if (n == "@") return org; if (n ~ /\.$/) return n; return n (org == "." ? "" : ".") org }
function utf(s) { gsub(/[\302-\337][\200-\277]/, "", s); gsub(/[\340-\357][\200-\277][\200-\277]/, "", s); gsub(/[\360-\364][\200-\277][\200-\277][\200-\277]/, "", s); return s !~ /[\200-\377]/ }
function bye(w) { print "!" S NR S clean(w) }
function secs(t,   n, s, c) {
	t = tolower(t); s = 0
	while (match(t, /^[0-9]+/)) {
		n = substr(t, 1, RLENGTH) + 0; c = substr(t, RLENGTH + 1, 1); t = substr(t, RLENGTH + 2)
		s += n * (c == "m" ? 60 : c == "h" ? 3600 : c == "d" ? 86400 : c == "w" ? 604800 : 1)
	}
	return s > 2147483647 ? 2147483647 : s
}
function push() { if (has) { w[++nw] = tok; quo[nw] = qt } tok = ""; has = 0; qt = 0 }
{
	line = $0; sub(/\r$/, "", line)
	if (!depth) { nw = 0; lead = (line ~ /^[ \t]/); q = 0; tok = ""; has = 0; qt = 0; odd = 0 }
	for (i = 1; i <= length(line); i++) { # words, comments, brackets, quotes and backslashes
		c = substr(line, i, 1)
		if (c == "\\") {
			if (substr(line, i + 1, 3) ~ /^[0-9][0-9][0-9]$/) { c = substr(line, i + 1, 3) + 0; c = c ? sprintf("%c", c) : "\001"; i += 3 } else c = substr(line, ++i, 1)
			if (!nw) odd = 1
			tok = tok c; has = 1; continue
		}
		if (c == "\"") { q = !q; has = 1; qt = 1; continue }
		if (q) { tok = tok c; continue }
		if (c == ";") break
		if (c == "(" || c == ")" || c == " " || c == "\t") { push(); if (c == "(") depth++; else if (c == ")") depth--; continue }
		tok = tok c; has = 1
	}
	if (q) { bye("a quote is not closed"); q = 0; depth = 0; nw = 0; next }
	push()
	if (depth > 0) next
	if (depth < 0) { bye("a bracket too much"); depth = 0; nw = 0; next }
	if (!nw) next
	s = 1
	if (toupper(w[1]) == "$ORIGIN" && nw > 1) { org = abs(w[2]); next }
	if (toupper(w[1]) == "$TTL" && w[2] ~ /^[0-9]+([smhdwSMHDW][0-9]+)*[smhdwSMHDW]?$/) { def = secs(w[2]); next }
	if (w[1] ~ /^\$/) { bye(w[1] " is not read"); next }
	if (!lead) { name = abs(w[s++]); if (odd) name = "" }
	ttl = def
	while (s <= nw && (toupper(w[s]) == "IN" || w[s] ~ /^[0-9]+([smhdwSMHDW][0-9]+)*[smhdwSMHDW]?$/)) { if (toupper(w[s]) != "IN") ttl = secs(w[s]); s++ }
	ty = toupper(w[s++]); pr = ""; v = ""
	if (ty == "SOA") next
	if (name == "") { bye("no usable name"); next }
	if (ty !~ /^(A|AAAA|CNAME|MX|TXT|NS|SRV|CAA)$/) {
		if (ty ~ /^[A-Z][A-Z0-9]*$/ && length(ty) < 11) bye(ty " records are not read: " name); else bye("not a record: " substr($0, 1, 60))
		next
	}
	if (ty == "MX" || ty == "SRV") pr = w[s++]
	if (s > nw) { bye(ty " without a value: " name); next }
	if (ty ~ /^(CNAME|NS|MX)$/) v = abs(w[s])
	else if (ty == "SRV") v = w[s] " " w[s + 1] " " abs(w[s + 2])
	else if (ty == "TXT") for (; s <= nw; s++) v = v w[s]
	else for (; s <= nw; s++) v = v (v == "" ? "" : " ") (quo[s] ? "\"" w[s] "\"" : w[s])
	if (clean(v) != v || clean(name) != name || clean(pr) != pr) { bye("control characters: " name); next }
	if (!utf(v)) { bye("not UTF-8 text: " name); next }
	print name S ttl S ty S pr S v
}
BEGIN { S = "\037"; def = 3600; org = org0 "."; name = "" }
END { if (depth > 0) bye("a bracket is not closed") }
'
do_export() { # file
	local f=$1 t
	[[ $f == "~/"* ]] && f="$HOME/${f#??}"
	if [[ -e $f || -L $f ]]; then
		printf '  %s%s is there already: nothing was written%s\n' "$YE" "$f" "$R"
		RC=1
		cli_done 1
		return
	fi
	SHOWN_AS="write ${#R_L[@]} records of $Z_N to $f" run_shown export_write "$f"
}
export_write() {
	[[ -z $GATE ]] || return 1
	(umask 077 && set -C && bind_out >"$1") || return 1
}
do_import() { # file : only adds; what the zone has and the file has not is listed, never deleted
	local f=$1 l n t ty pr v bad_=0 have=0 twice=0 k rc=0 x keys="$S" zone_="$S" cn="$S" nm="$S" adds="$S" ns=0 clash=0 note="" z="" m
	local -a new=() seen_=() src=()
	[[ $f == "~/"* ]] && f="$HOME/${f#??}"
	RC=1
	if [[ ! -f $f || ! -r $f ]]; then
		printf '  %s%s cannot be read%s\n' "$RE" "$f" "$R"
		cli_done 1
		return
	fi
	# Every key once, between line ends: looking one up is one match, not a loop.
	x=$'\n'
	for l in ${R_L[@]+"${R_L[@]}"}; do
		rec_split "$l"
		key_of
		zone_+=$x$KEY$x
		if [[ $C_TYPE == CNAME ]]; then cn+="$C_NAME$S"; else nm+="$C_NAME$S"; fi
	done
	printf '  reading %s…\n' "$f"
	lines_of "$(LC_ALL=C awk -v org0="$Z_N" "$BIND_AWK" "$f" 2>/dev/null)"
	src=(${LN[@]+"${LN[@]}"})
	for l in ${src[@]+"${src[@]}"}; do
		n=${l%%"$S"*} l=${l#*"$S"}
		t=${l%%"$S"*} l=${l#*"$S"}
		if [[ $n == "!" ]]; then
			bad_=$((bad_ + 1))
			((bad_ <= 20)) && printf '  %sline %s: %s%s\n' "$YE" "$t" "$l" "$R"
			continue
		fi
		ty=${l%%"$S"*} l=${l#*"$S"}
		pr=${l%%"$S"*} v=${l#*"$S"}
		n=${n%.}
		m=$(printf '%s' "$n" | LC_ALL=C tr '[:upper:]' '[:lower:]')
		if [[ $m != "$Z_N" && $m != *."$Z_N" ]]; then
			printf '  %s%s is not in %s%s\n' "$YE" "$n" "$Z_N" "$R"
			bad_=$((bad_ + 1))
			continue
		fi
		[[ $t =~ ^[0-9]{1,10}$ ]] || t=3600
		k=$t
		l=30 m=604800
		case $Z_P in porkbun) l=600 ;; cloudflare) l=60 m=86400 ;; linode) l=300 m=2419200 ;; route53) l=0 m=2147483647 ;; esac
		((k < l)) && k=$l
		((k > m)) && k=$m
		if ! new_rec "$Z_P" "$Z_N" "$n" "$ty" "$v" "$k" "$pr" ""; then
			printf '  %s%s %s: %s%s\n' "$YE" "$ty" "$n" "$BADW" "$R"
			bad_=$((bad_ + 1))
			continue
		fi
		key_of
		if [[ $keys == *"$x$KEY$x"* ]]; then
			twice=$((twice + 1))
			continue
		fi
		keys+=$x$KEY$x
		if [[ $zone_ == *"$x$KEY$x"* ]]; then
			have=$((have + 1))
			continue
		fi
		if [[ $C_TYPE == NS && $C_NAME == @ ]]; then
			printf '  %sNS %s: the name servers of the zone itself are not taken from a file%s\n' "$YE" "$C_VAL" "$R"
			ns=$((ns + 1))
			continue
		fi
		if [[ $C_TYPE == CNAME && ($cn$nm$adds == *"$S$C_NAME$S"*) ]] || [[ $C_TYPE != CNAME && $cn == *"$S$C_NAME$S"* ]]; then
			printf '  %s%s %s: a CNAME stands alone, and this name has another record%s\n' "$RE" "$C_TYPE" "$C_NAME" "$R"
			clash=$((clash + 1))
			continue
		fi
		if [[ $C_TYPE == CNAME ]]; then cn+="$C_NAME$S"; else adds+="$C_NAME$S"; fi
		if [[ $Z_P == route53 ]]; then # one TTL for the whole set: the zone's, else that of the first line
			set_ttl "$N_L" ${new[@]+"${new[@]}"}
			N_L=$CL
			rec_split "$N_L"
		fi
		[[ $C_TTL == "$t" || $C_PX == 1 ]] || note+="  $C_TYPE $C_NAME $C_VAL: TTL $C_TTL (the file says $t)"$'\n'
		new+=("$N_L")
	done
	((bad_ > 20)) && printf '  … and %s more lines\n' "$((bad_ - 20))"
	printf '\n  %s: %s in the zone already, %s new, %s twice in the file, %s not used\n\n' "$f" "$have" "${#new[@]}" "$twice" "$((bad_ + ns + clash))"
	[[ -z $note ]] || printf '%s\n' "$note"
	if ((have + ${#new[@]} + ns + clash == 0)); then
		printf '  %sno line of this file is a record this tool can use%s\n' "$RE" "$R"
		cli_done 1
		return
	fi
	if ((clash)); then
		printf '  %snothing was added: put the file right first%s\n' "$RE" "$R"
		cli_done 1
		return
	fi
	{
		for l in ${new[@]+"${new[@]}"}; do
			rec_text "$l"
			printf '  + %-6s %-28s %s\n' "$C_TYPE" "$C_NAME" "$RT"
		done
		for l in ${R_L[@]+"${R_L[@]}"}; do
			rec_split "$l"
			key_of
			[[ $keys == *"$x$KEY$x"* ]] && continue
			rec_text "$l"
			cell n "$C_NAME"
			cell v "$RT"
			printf '    %-6s %-28s %s (only in the zone, it stays)\n' "$C_TYPE" "$n" "$v"
		done
	} | act_list
	if ((${#new[@]} == 0)); then
		cli_same "nothing to add"
		RC=0
		return
	fi
	if ((${#new[@]} > DNS_BULK)); then
		printf '  %smore than %s new records: raise DNS_BULK if that is meant%s\n' "$YE" "$DNS_BULK" "$R"
		cli_done 1
		return
	fi
	confirm_yes "  Add these ${#new[@]} records, one by one? [y/N] " || return
	bg_dir || return
	TD=$BG_DIR k=0 W_OK=0
	for l in "${new[@]}"; do
		rec_split "$l"
		fqdn "$C_NAME" "$Z_N"
		# The reading after one record is the reading before the next.
		SHOWN_AS="add $C_TYPE $FQ ($((k + 1)) of ${#new[@]})" W_KEEP=1 run_shown apply add "" "$l"
		if ((RC)); then
			rc=$RC
			printf '  %sstopped here: %s of %s added%s\n' "$RE" "$k" "${#new[@]}" "$R"
			break
		fi
		k=$((k + 1))
	done
	W_KEEP=0
	RC=$rc
}
bind_form() { # title button hint default -> F_F
	F_F=$4
	term_open "$1"
	form_new
	form_add F_F "File" text "$4" "$3"
	form_run "$2" && [[ -n $F_F ]] && return 0
	term_close
	return 1
}

# --- Jobs -------------------------------------------------------------------------
merge() { # the parts -> the rows of all sheets
	local i rec="" c x n t
	((${#R_L[@]})) && for ((i = 0; i < ${#R_L[@]}; i++)); do
		rec_split "${R_L[$i]}"
		c=g
		[[ -n $C_RO ]] && c=d
		[[ $C_PX == 1 ]] && c=y
		cell x "$C_VAL"
		cell n "$C_NAME"
		cell t "$C_TYPE"
		rec+="Y|1|rec|$n|$i|$t|$c||$x"$'\n'
	done
	rw_apply < <(printf '%s' "$P_ZONES$P_ACCT$rec$P_CHECKS$P_LOCAL$P_HIST")
	[[ $JOB == "" ]] || LOADED=1
}
start_job() { # name text cmd…
	JOB=$1 BUSY_MSG=$2
	shift 2
	((UI_ACTIVE)) && render # paint before forking
	bg_start "$@" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}
start_zones() { start_job zones "reading the zones…" zones_job $ZP; }
start_records() {
	[[ -n $Z_N ]] && start_job records "reading $Z_N…" records_job "$Z_P" "$Z_ID" "$Z_N"
}
records_take() { # file -> R_L ; 1 = AE
	local l n=""
	R_L=() AE=""
	while IFS= read -r l; do
		case $l in E"$S"*) AE=${l#E"$S"} ;; K"$S"*) n=${l#K"$S"} ;; R"$S"*) R_L+=("${l#R"$S"}") ;; esac
	done <"$1"
	[[ -z $AE && $n != "${#R_L[@]}" ]] && R_L=() AE="the list was cut short: is the temporary folder full?"
	[[ -z $AE ]]
}
job_text() { # file -> JT ; 1 = its last line is missing
	JT=""
	IFS= read -r -d '' JT <"$1"
	[[ $JT == *'F|end|1'$'\n' ]] && return 0
	toast "the answer was cut short: is the temporary folder full?" "$RE"
	return 1
}
job_collect() { # apply a finished job; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j=$JOB
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	if ((rc)); then
		toast "could not read it — press r to retry" "$RE"
	else
		case $j in
		records)
			if records_take "$BG_OUT"; then toast "" ""; else toast "$AE" "$RE"; fi
			;;
		*)
			if job_text "$BG_OUT"; then
				case $j in zones) P_ZONES=$JT && acct_rows ;; checks) P_CHECKS=$JT ;; local) P_LOCAL=$JT ;; esac
			fi
			;;
		esac
	fi
	merge
	LOADED=1
	build_list
	return 0
}

# --- Rows -------------------------------------------------------------------------
sheet_columns() {
	case $SHEET in
	0) COLH=(ZONE STATE "" "NAME SERVERS:44" "DNSSEC:12") ;;
	1) COLH=(NAME TYPE "" "VALUE:44" "TTL:8") ;;
	2) COLH=("ASKED" ANSWER "" "NOTE:60") ;;
	3) COLH=(WHAT STATE "" "NOTE:60") ;;
	*) COLH=(TIME STATE "" "RECORD:30" "OLD → NEW:44") ;;
	esac
}
row_cols() { # item index -> ROWC
	local a b
	case ${Y_KIND[$1]} in
	zone)
		a=${Y_X[$1]} b=${Y_X[$1]#*¦}
		ROWC=("${a%%¦*}" "${b%%¦*}")
		;;
	rec)
		rec_at "${Y_ARG[$1]}"
		rec_split "$RL"
		ttl_word "$C_TTL"
		ROWC=("${C_PRIO:+$C_PRIO }$C_VAL" "$TW")
		;;
	hist)
		b=${Y_X[$1]#*¦}
		ROWC=("${Y_X[$1]%%¦*} ${b%%¦*}" "${Y_NOTE[$1]}")
		;;
	prov | nokey | provbad) ROWC=("${Y_NOTE[$1]}" "") ;;
	*) ROWC=("${Y_NOTE[$1]}") ;;
	esac
}
build_list() { rw_list; }
prim_label() {
	PRIM=""
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	prov) PRIM="read its zones" ;;
	provbad) PRIM="try again" ;;
	zone) PRIM="open its records" ;;
	rec) PRIM="edit" ;;
	esac
}
build_details() { # [visible rows]
	local i a b c d e
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		elif ((SHEET == 1)); then
			det_head "no zone is open"
			dl_wrap "$TX" "Press Enter on a zone of the ZONES sheet to read its records."
		elif ((SHEET == 2)); then
			det_head "nothing was asked"
			dl_wrap "$TX" "Press T on a record or a zone: its name servers and two public resolvers are asked, the mail settings of the zone are looked at, and each of its mail servers gets a connection on port 25."
		else
			det_head "nothing here"
			if ((SHEET == 4)); then dl_wrap "$TX" "Every change this tool makes is written here, with the old value."; else dl_wrap "$TX" "No resolver of this machine was found."; fi
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	case ${Y_KIND[$i]} in
	zone)
		IFS=$S read -r a b c d <<<"${Y_X[$i]//¦/$S}"
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		det_long "in public" "$a"
		[[ -n $c ]] && det_long "provider" "$c"
		det_field "DNSSEC" "$b"
		det_field "status" "$d"
		;;
	rec)
		rec_at "${Y_ARG[$i]}"
		rec_split "$RL"
		fqdn "$C_NAME" "$Z_N"
		ttl_word "$C_TTL"
		a=$TW
		det_long "name" "$FQ"
		det_long "value" "$C_VAL" 8
		det_field "TTL" "$a"
		[[ -n $C_PRIO ]] && det_field "priority" "$C_PRIO"
		if [[ $C_PX == 1 ]]; then det_field "proxied" "yes"; elif [[ $C_PX == 0 ]]; then det_field "proxied" "no"; fi
		[[ -n $C_RO ]] && dl_wrap "$YE" "read only: $C_RO"
		;;
	hist)
		IFS=$S read -r a b c d e <<<"${Y_X[$i]//¦/$S}"
		det_field "what" "$a"
		det_long "record" "$b"
		det_field "provider" "$c"
		det_long "old" "${d:-nothing}" 5
		det_long "new" "${e:-nothing}" 5
		;;
	*)
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	esac
	cta_mark
	prim_label
	[[ -n $PRIM ]] && dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case $SHEET in
	0) dl_keys "T|check" "y|copy" ;;
	1) dl_keys "i|add" "e|edit" "d|delete" "C|duplicate" "T|check" "D|export" "I|import" "y|copy" ;;
	4) dl_keys "U|undo the last" ;;
	*) dl_keys "y|copy" ;;
	esac
	det_trim "${1:-0}"
}
sheet_keys() {
	case $SHEET in
	0) KK=("T|check" "y|copy") ;;
	1) KK=("i|add" "e|edit" "d|delete" "T|check" "D|export") ;;
	4) KK=("U|undo") ;;
	*) KK=("y|copy") ;;
	esac
}
sheet_legend() {
	if ((SHEET == 1)); then
		ST_C="  ${GR}●${R}${DI} plain  ${R}${YE}●${R}${DI} proxied  ${R}${DI}● read only${R}"
		ST_P="  ● plain  ● proxied  ● read only"
	else
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} look at it  ${R}${RE}●${R}${DI} broken${R}"
		ST_P="  ● fine  ● look at it  ● broken"
	fi
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }
header_right2() { # cols -> H2 / H2P
	H2P=${Z_N:-no zone open}
	((${#H2P} > 40)) && H2P="${H2P:0:39}~"
	H2="$DI$H2P$R"
}
empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif [[ -n $JOB ]]; then
		EMSG="reading…"
	else
		case $SHEET in
		1) EMSG="${Z_N:+$Z_N has no records}${Z_N:-open a zone first: Enter on ZONES}" ;;
		2) EMSG="press T on a zone or a record" ;;
		3) EMSG="no local resolver here" ;;
		*) EMSG="nothing here yet" ;;
		esac
		((SHEET == 1)) && [[ -n $Z_N ]] && EMSG="$Z_N has no records"
	fi
}
on_return() { :; }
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
		"${B}← →${R}${DI} / ${R}${B}1-5${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      read a provider · open a zone · edit"
		"${B}/${R}              search · ${B}r${R} read again"
		""
		"${A}records${R}        ${B}i${R} add · ${B}e${R} edit · ${B}d${R} delete · ${B}C${R} duplicate"
		"${A}zone${R}           ${B}D${R} export as a BIND file · ${B}I${R} import one"
		"${A}look${R}           ${B}T${R} ask the servers · ${B}y${R} copy the value"
		"${A}back${R}           ${B}U${R} undo the last change"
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

# --- Actions ------------------------------------------------------------------------
sheet_to() { # index
	SEL_MEM[SHEET]=$SEL
	SHEET=$1 SEL=0 OFF=0 QUERY="" SEARCHING=0
	build_list
}
zone_open() { # provider/id zone
	Z_P=${1%%/*} Z_ID=${1#*/} Z_N=$2 Z_ST=${3:-} R_L=()
	merge
}
activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case ${Y_KIND[$GI]} in
	prov | provbad)
		[[ " $ZP " == *" ${Y_ARG[$GI]} "* ]] || ZP="${ZP:+$ZP }${Y_ARG[$GI]}"
		start_zones
		;;
	zone)
		zone_open "${Y_ARG[$GI]}" "${Y_KEY[$GI]}" "${Y_VAL[$GI]}"
		sheet_to 1
		start_records
		;;
	rec) do_edit ;;
	nokey) toast "${Y_NOTE[$GI]}" "$YE" ;;
	*) toast "nothing to open here" ;;
	esac
}
do_checks() {
	local z=$Z_N n=@ t=A v="" st=$Z_ST Z_ST=""
	if sel_gi && [[ ${Y_KIND[$GI]} == zone ]]; then z=${Y_KEY[$GI]} st=${Y_VAL[$GI]}; elif ((SHEET == 1)) && sel_gi; then
		rec_at "${Y_ARG[$GI]}"
		rec_split "$RL"
		n=$C_NAME t=$C_TYPE v=$C_VAL
		type_num "$t"
		((TN)) || {
			toast "$t records are not asked for" "$YE"
			return
		}
	fi
	[[ -n $z ]] || {
		toast "select a zone or a record first" "$YE"
		return
	}
	if [[ $st == private ]] || is_private "$z"; then
		toast "$z is private: public resolvers are not asked about it" "$YE"
		return
	fi
	sheet_to 2
	start_job checks "asking the name servers…" checks_job "$z" "${n/#\*/toolbox-check}" "$t" "$v"
}
handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) || return 0
	case "$EV" in KEY:[iedCUDITyr]) action_busy && return 0 ;; esac
	case "$EV" in
	KEY:i) do_add ;;
	KEY:e) do_edit ;;
	KEY:d) do_delete ;;
	KEY:C) rec_open && do_add "$RL" ;;
	KEY:U) do_undo ;;
	KEY:D)
		if zone_ready && bind_form "Export $Z_N" "Write it" "a new file; nothing is overwritten" "$HOME/$Z_N.zone"; then
			do_export "$F_F"
			term_close
		fi
		;;
	KEY:I)
		if zone_ready && can_write && bind_form "Import into $Z_N" "Read it" "a BIND zone file; only adds records" ""; then
			do_import "$F_F"
			changed_end "imported"
		fi
		;;
	KEY:T) do_checks ;;
	KEY:y)
		if sel_gi; then
			rc=${Y_KEY[$GI]}
			[[ ${Y_KIND[$GI]} == rec ]] && rec_at "${Y_ARG[$GI]}" && rec_split "$RL" && rc=$C_VAL
			[[ ${Y_KIND[$GI]} == ans || ${Y_KIND[$GI]} == chk ]] && rc=${Y_VAL[$GI]}
			if ut_clip "$rc"; then toast "copied to the $UT_CLIPW" "$GR"; else toast "no clipboard was found" "$RE"; fi
		fi
		;;
	KEY:r)
		case $SHEET in
		0) if [[ -n $ZP ]]; then start_zones; else acct_rows && merge && build_list; fi ;;
		1) zone_ready && start_records ;;
		2) [[ -n $Z_N ]] && ! is_private "$Z_N" && start_job checks "asking the name servers…" checks_job "$Z_N" @ A ;;
		3) start_job local "looking for resolvers…" local_job ;;
		*) hist_read && merge && build_list ;;
		esac
		;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && declare -F acct_get >/dev/null && return 0
	printf 'dns: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}
scan_run() { # file cmd… : a job in the open; a signal ends what it started
	local f=$1 rc=0
	shift
	bg_dir || return 1
	trap bg_cleanup EXIT
	trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 143' INT TERM HUP
	("$@") >"$BG_DIR/$f" &
	wait $! || rc=$?
	trap - INT TERM HUP
	return $rc
}
with_keys() { # -> ZP, every provider that can be asked
	local p
	ZP=""
	for p in $PROVS; do
		prov_keys "$p" || continue
		[[ $p == route53 ]] && ! has aws && continue
		ZP="${ZP:+$ZP }$p"
	done
	K1="" K2="" K3=""
}
zones_now() { # -> P_ZONES
	with_keys
	[[ -n $ZP ]] || return 1
	scan_run zones zones_job $ZP
	job_text "$BG_DIR/zones" || JT+=$'\nC|unknown|provider|the answer was cut short: is the temporary folder full?\n'
	P_ZONES=$JT
}
zone_find() { # [provider[/id]:]zone -> Z_* ; 1 = WHY. Asks the providers for their zones
	local w=$1 p="" l i=0 miss="" want="" ids="" zp zi zn zns zs ZOK
	[[ $w == */*:* ]] && want=${w#*/} && want=${want%%:*} && w=${w%%/*}:${w#*:} # the id as it is written
	w=$(printf '%s' "${w%.}" | tr '[:upper:]' '[:lower:]')
	[[ $w == *:* ]] && p=${w%%:*} w=${w#*:}
	with_keys
	if [[ -n $p ]]; then
		[[ " $ZP " == *" $p "* ]] || {
			WHY="no key for the provider \"$p\""
			return 1
		}
		ZP=$p
	fi
	[[ -n $ZP ]] || {
		WHY="no provider has a key: the ssl tool adds one"
		return 1
	}
	bg_dir || return 1
	TD=$BG_DIR
	for p in $ZP; do
		read_pages zones "$p" "" "" || {
			miss+="${miss:+; }$AE"
			continue
		}
		for l in ${RP_L[@]+"${RP_L[@]}"}; do
			zone_split "$l"
			((ZOK)) && [[ $zn == "$w" && (-z $want || $zi == "$want") ]] || continue
			Z_P=$zp Z_ID=$zi Z_N=$zn Z_ST=$zs i=$((i + 1)) ids+="${ids:+ or }$zp/$zi:$zn"
		done
	done
	if ((i == 1)); then return 0; fi
	if ((i)); then WHY="$w is there more than once: write $ids"; else WHY="no zone \"$w\"${miss:+ in what could be read ($miss)}"; fi
	return 1
}
tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local z zones="" i l=""
	need_libs --check || return 3
	ck_begin dns "$@" || return "$CK_RC"
	if [[ -n ${DNS_ZONES:-} ]]; then
		for z in $DNS_ZONES; do
			if is_host "$z"; then zones+=" $z"; else ck_add unknown provider "DNS_ZONES: \"$z\" is not a zone name"; fi
		done
	elif ck_want provider || ck_want delegation || ck_want spf || ck_want dmarc || ck_want mx; then
		if zones_now; then
			rw_apply < <(printf '%s' "$P_ZONES")
			ck_want provider || ck_want delegation && rw_check
			for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_KIND[$i]} == zone && ${Y_CODE[$i]} != r && ${Y_CODE[$i]} != d ]] && zones+=" ${Y_KEY[$i]}"; done
		else ck_add na provider "no provider has a key"; fi
	fi
	for z in $zones; do
		is_private "$z" && continue
		scan_run c checks_job "$z" @ A
		rw_apply <"$BG_DIR/c"
		[[ $F_end == 1 ]] || ck_add unknown provider "$z: the answer was cut short (is the temporary folder full?)"
		rw_check
	done
	scan_run l local_job
	rw_apply <"$BG_DIR/l"
	rw_check
	ck_end
}
list_what() { # what [json] : "" = nothing is asked, ZONES, or a zone name
	local w=$1 js=${2:-} i rc=0 a
	need_libs --list || return 1
	trap bg_cleanup EXIT
	hist_read
	case $w in
	"")
		acct_rows
		scan_run l local_job
		job_text "$BG_DIR/l"
		P_LOCAL=$JT
		;;
	ZONES | zones)
		P_HIST=""
		zones_now || echo "dns: no provider has a key: the ssl tool adds one" >&2
		;;
	*)
		P_HIST=""
		if ! is_host "${w#*:}" || ! zone_find "$w"; then
			printf 'dns: %s\n' "${WHY:-not a zone name}" >&2
			return 1
		fi
		scan_run r records_job "$Z_P" "$Z_ID" "$Z_N"
		records_take "$BG_DIR/r" || {
			printf 'dns: %s\n' "$AE" >&2
			return 1
		}
		;;
	esac
	merge
	for ((i = 0; i < ${#RC_LV[@]}; i++)); do [[ ${RC_NM[$i]} == provider ]] && rc=1; done
	if [[ -n $js ]]; then
		js_open dns
		js_val zone "$Z_N" provider "$Z_P"
		js_table providers
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			case ${Y_KIND[$i]} in prov | nokey | provbad) js_row provider "${Y_ARG[$i]}" name "${Y_KEY[$i]}" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}" ;; esac
		done
		js_table zones
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_KIND[$i]} == zone ]] || continue
			row_cols "$i"
			js_row zone "${Y_KEY[$i]}" provider "${Y_ARG[$i]%%/*}" state "${Y_VAL[$i]}" name_servers "${ROWC[0]}" dnssec "${ROWC[1]}" note "${Y_NOTE[$i]}"
		done
		js_table records
		for ((i = 0; i < ${#R_L[@]}; i++)); do
			rec_split "${R_L[$i]}"
			a="" && [[ -n $C_PX ]] && a=$C_PX
			js_row name "$C_NAME" type "$C_TYPE" value "$C_VAL" ttl# "$C_TTL" priority# "$C_PRIO" proxied# "$a" read_only "$C_RO"
		done
		js_table local
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_SH[$i]} == 3 && ${Y_KIND[$i]} != group ]] && js_row what "${Y_KEY[$i]}" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}"; done
		js_table history
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do [[ ${Y_KIND[$i]} == hist ]] && row_cols "$i" && js_row time "${Y_KEY[$i]}" state "${Y_VAL[$i]}" change "${ROWC[0]}" old_new "${Y_NOTE[$i]}"; done
		js_close
		return $rc
	fi
	printf '\n  DNS %s%s\n' "$TOOLBOX_VERSION" "${Z_N:+ · $Z_N at $Z_P}"
	for ((a = 0; a < SHEETS; a++)); do
		((CNT[a])) || continue
		printf '\n  %s\n' "${SHEET_FULL[$a]}"
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$a" ]] || continue
			if [[ ${Y_KIND[$i]} == group ]]; then
				printf '  -- %s\n' "${Y_KEY[$i]}"
				continue
			fi
			row_cols "$i"
			printf '  %-30s %-16s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${ROWC[0]}${ROWC[1]:+  ${ROWC[1]}}"
		done
	done
	[[ -n $w ]] || printf '\n  No provider was asked. ./cli.sh dns --list ZONES asks those with a key.\n'
	printf '\n'
	return $rc
}
cli_find() { # name type [value] -> RL ; else says why
	local l n=$1 t i=0 k="" v
	t=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')
	n=$(printf '%s' "${n%.}" | tr '[:upper:]' '[:lower:]')
	[[ $n == "$Z_N" ]] && n=@
	n=${n%."$Z_N"}
	RL=""
	norm_val "$t" "${3:-}"
	v=$NV
	for l in ${R_L[@]+"${R_L[@]}"}; do
		[[ $l == *"$S$t$S$n$S"* ]] || continue
		rec_split "$l"
		[[ $C_NAME == "$n" && $C_TYPE == "$t" ]] || continue
		[[ $# -lt 3 || $C_VAL == "$v" ]] || continue
		key_of
		[[ -n $k && $k == "$KEY" ]] && continue # the same record twice: one of them will do
		RL=$l k=$KEY i=$((i + 1))
	done
	((i == 1)) && return 0
	if ((i)); then cli_bad "$i $t records are called $n: give the value too"; else cli_bad "no such $t record: $n (see --list $Z_N)"; fi
	return 1
}
cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 z=${2:-} l
	if [[ $v == undo ]]; then
		do_undo
		return
	fi
	if ! is_host "${z#*:}" || ! zone_find "$z"; then
		cli_bad "${WHY:-not a zone name}"
		return
	fi
	if ! fresh; then
		printf '  %s\n' "$AE" >&2
		cli_done 1
		return
	fi
	R_L=(${W_L[@]+"${W_L[@]}"})
	[[ $Z_P != namecheap || $v == export ]] || {
		cli_bad "Namecheap replaces all records of a zone at once: this tool only shows them"
		return
	}
	case $v in
	add)
		new_rec "$Z_P" "$Z_N" "$3" "$4" "$5" "${6:-}" "${7:-}" "" || {
			cli_bad "$BADW"
			return
		}
		for l in ${R_L[@]+"${R_L[@]}"}; do
			same_rec "$l" "$N_L" && {
				cli_same "it is there already"
				return
			}
		done
		change add "" "$N_L"
		;;
	edit)
		cli_find "$3" "$4" "$5" || return
		rec_split "$RL"
		new_rec "$Z_P" "$Z_N" "$C_NAME" "$C_TYPE" "$6" "${7:-$C_TTL}" "$C_PRIO" "$C_PX" "$C_TTL" || {
			cli_bad "$BADW"
			return
		}
		l=$RL
		keep_id "$l"
		if ! same_all "$N_L" "$l"; then change edit "$l" "$N_L"; elif [[ $C_PX == 1 && -n ${7:-} ]]; then cli_same "a proxied record always has the TTL auto"; else cli_same "it has this value already"; fi
		;;
	delete)
		shift 2
		cli_find "$@" || return
		change delete "$RL" ""
		;;
	export) do_export "$3" ;;
	import) do_import "$3" ;;
	esac
}
usage() { # the header without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 5)) && [[ $l == *====* ]] && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main ---------------------------------------------------------------------------
main() {
	if ! need_libs "the TUI"; then exit 1; fi
	TUI_TITLE="DNS"
	TUI_DWG="DNS-032"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	acct_rows
	hist_read
	merge
	LOADED=1
	build_list
	start_job local "looking for resolvers…" local_job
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
		_w="" _j=""
		[[ $1 == --json ]] && _j=1
		shift
		for _a in "$@"; do if [[ $_a == --json ]]; then _j=1; else _w=$_a; fi; done
		list_what "$_w" "$_j"
		exit $?
		;;
	"") ;;
	*)
		if need_libs "$1"; then
			act_cli dns "$@"
			exit $?
		fi
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		list_what ""
		exit $?
	fi
	main
fi
