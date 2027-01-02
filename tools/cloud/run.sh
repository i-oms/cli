#!/usr/bin/env bash
# ============================================================================
#  CLOUD  (part of CLI TOOLBOX; shows the toolbox release version)
#  Instances, network, storage, cost and identity at cloud providers, through
#  the command line program of each provider and its saved login.
#  Sheets 01 providers  02 instances  03 network  04 storage  05 cost
#         06 identity
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  switch sheet   Enter  main action
#         t start / stop an instance   R reboot   n region   A all regions
#         y copy the address (or id)   O open the tool it belongs to
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list [TARGET [SHEET]]  tables; without TARGET no provider is
#         asked. TARGET is PROVIDER[:PROFILE][@REGION], @all = every region.
#         --list --json: JSON.   --check TARGET…  problems, exit 0-3
#         -h / --help  this
#  Env    CLOUD_TARGET, CLOUD_TARGETS (for --check), CLOUD_BUCKETS (how many
#         are looked at, 25), CLOUD_KEY_DAYS (365), CLOUD_PAID=1 (--list may
#         read a cost that is billed)
#  Needs  the provider's own program, signed in. No credential is ever shown.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Cloud needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists (see tools/nginx/run.sh).
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared libraries, resolved from this script (never $PWD).
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/check.sh
[[ -r ${SCRIPT_DIR}/../../lib/check.sh ]] && . "${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/rows.sh
[[ -r ${SCRIPT_DIR}/../../lib/rows.sh ]] && . "${SCRIPT_DIR}/../../lib/rows.sh"
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh" # the SSH session, addresses
# shellcheck source=../../lib/dates.sh
[[ -r ${SCRIPT_DIR}/../../lib/dates.sh ]] && . "${SCRIPT_DIR}/../../lib/dates.sh"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 providers  1 instances  2 network  3 storage  4 cost  5 identity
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
TUI_NAME="Cloud"
SUBTITLE="instances, network, storage and cost at your providers"
SHEET_FULL=(PROVIDERS INSTANCES NETWORK STORAGE COST IDENTITY)
SHEET_ABBR=(PRV INS NET STO CST ID)
SHEET_COUNTED=(1 1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan
JOB_SH=0
JOB_FOR=""
BUSY_MSG=""
CNT=(0 0 0 0 0 0)
FACTS="none"
F_none=""
ROW_MAX=2000 # rows per kind on the screen; --list, --json and --check have them all

HOOKS=(local inst net stor cost ident) # what a provider file defines, per sheet
PARTS=("" "" "" "" "" "")              # the rows of each sheet, as scan_job printed them
RD=(0 0 0 0 0 0)                       # the provider was asked for this sheet
TG=""                                  # the target: provider:profile
PV="" PF="" RG="" PX=""                # its provider, profile, region, and what its file keeps (account)
RALL=0                                 # read every region
PAID_OK=0                              # the user said yes to a cost call that is billed

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
X=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Providers --------------------------------------------------------------
# One file each in providers/. ID_meta sets what the provider is called and can do:
#   PV_T title  PV_B program  PV_URL install page  PV_RGN 1 = one region per call, 2 = may have none
#   PV_ENV variables that would override the chosen profile  PV_AGE what the age counts from
#   PV_OFF verb of a stop  PV_BILL what a stopped instance still costs  PV_RST what a reboot is
#   PV_PAID why a cost call is billed ("" = free)  PV_EMPTY 1 = no output is an empty list
# ID_args sets CA (before the command) and CZ (after it): profile, region, output.
# ID_local looks at local files only. ID_inst, _net, _stor, _cost, _ident read a sheet
# through cl_cap + cl_map, or say cl_na. ID_one reads one instance again. ID_power sets CP,
# the command of start | stop | reboot. ID_regions lists regions. ID_warn adds to a stop.
PVS="aws gcloud azure digitalocean hetzner oracle linode vultr scaleway openstack alibaba"
for p in $PVS; do
	# shellcheck source=/dev/null
	[[ -r $SCRIPT_DIR/providers/$p.sh ]] && . "$SCRIPT_DIR/providers/$p.sh"
done
U=$'\037'
ENVP="(environment)" # the profile of credentials that stand in variables

pv_meta() { # provider id
	PV_T=$1 PV_B="" PV_URL="" PV_RGN=0 PV_ENV="" PV_AGE=created PV_OFF=stop PV_BILL="" PV_RST="" PV_PAID="" PV_EMPTY=0
	declare -F "$1_meta" >/dev/null && "$1_meta"
}
have_pv() { command -v "$PV_B" >/dev/null 2>&1; }

cl() { # arguments… : the provider's program, always with the profile and region chosen here
	(
		local v
		CA=() CZ=()
		if [[ $PF != "$ENVP" ]]; then for v in $PV_ENV; do unset "$v"; done; fi
		"${PV}_args"
		# Git Bash must not rewrite "/subscriptions/…" into a Windows path.
		MSYS2_ARG_CONV_EXCL='*' exec "$PV_B" ${CA[@]+"${CA[@]}"} "$@" ${CZ[@]+"${CZ[@]}"}
	)
}

id_ok() { [[ ${#1} -lt 400 && $1 =~ ^[A-Za-z0-9_/\(][A-Za-z0-9._:/\(\)-]*$ ]]; } # an id or a name that goes into a command
rg_ok() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,62}$ ]]; }               # a region
pf_ok() { [[ -n $1 && $1 != -* && $1 != *[[:cntrl:]\|!]* && ${#1} -lt 200 ]]; } # a profile

# --- Local files: names only ---------------------------------------------------
cl_cfg() { # -> CFGD, where programs keep their settings on this system
	CFGD=$HOME/.config
	if on_windows && [[ -n ${APPDATA:-} ]]; then CFGD=${APPDATA//\\//}; fi
}
cl_ini() { # file "keys to show" "keys that only count" : "section U key U value" ; a secret is "set"
	[[ -r $1 ]] && LC_ALL=C awk -v U="$U" -v show=" $2 " -v sec=" $3 " '
		{ sub(/\r$/, ""); gsub(/[\001-\010\013-\037\177]/, "?") }
		/^[ \t]*[#;]/ { next }
		/^[ \t]*\[/ { s = $0; sub(/^[ \t]*\[[ \t]*/, "", s); sub(/[ \t]*\].*$/, "", s); print s U U; next }
		/^[^ \t].*=/ {
			k = $0; sub(/[ \t]*=.*/, "", k); k = tolower(k); v = $0; sub(/^[^=]*=[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
			if (index(show, " " k " ")) print s U k U v
			else if (index(sec, " " k " ") && v != "") print s U k U "set"
		}' "$1"
}
cl_row() { # rw_row, but the seventh word is fields split by U, which rw_row would clean away
	local a o="" n=0
	for a in "$@"; do
		n=$((n + 1))
		if ((n == 7)); then a=${a//$U/$'\n'} a=${a//[[:cntrl:]]/$U}; else a=${a//[[:cntrl:]]/ }; fi
		o+="|${a//|/!}"
	done
	printf 'Y%s\n' "$o"
}
cl_tgt() { # profile region login note current(0/1) [extra] [code] [word] : one row of the first sheet
	local c=${7:-g} w=${8:-set up}
	pf_ok "$1" || {
		cl_row 0 odd "$PV" "" "not used" d "$PV${U}$2${U}$3${U}0${U}" "a profile with a name this tool does not pass on"
		return
	}
	cl_row 0 tgt "$PV:$1" "$1" "$w" "$c" "$PV$U$2$U$3$U$5$U${6:-}" "$4"
}
local_job() { # every provider, without asking one
	local out PV p
	for p in $PVS; do
		PV=$p
		declare -F "${PV}_meta" >/dev/null || continue
		pv_meta "$PV"
		rw_grp 0 "$PV_T"
		if ! have_pv; then
			rw_row 0 none "$PV" "" "not installed" d "$PV" "$PV_B: $PV_URL"
			continue
		fi
		out=$("${PV}_local")
		if [[ -n $out ]]; then printf '%s\n' "$out"; else rw_row 0 none "$PV" "" "not signed in" d "$PV" "$PV_B is installed, but no login was found"; fi
	done
}

# --- Answers ------------------------------------------------------------------
# JSON -> lines (UT_FLAT_AWK) -> rows. cl_map picks fields by path, so a provider file is
# mostly a table. "#" in a path is any number of an array, a last "*" any keys below (k=v),
# "^N:" a field of the N-th "#" of the item (0 = the root), "~" a blank. A list is joined with blanks.
AWK_LIB='
function clean(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); gsub(/\|/, "!", s); return s }
function hex(s,   i, n) { n = 0; s = tolower(s); for (i = 1; i <= length(s); i++) n = n * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1; return n }
function une(v,   o, i, c, n) { # the inside of a JSON string
	if (!index(v, "\\")) return v
	o = ""
	while ((i = index(v, "\\"))) {
		o = o substr(v, 1, i - 1); c = substr(v, i + 1, 1); v = substr(v, i + 2)
		if (c == "u") {
			n = hex(substr(v, 1, 4)); v = substr(v, 5)
			if (n < 32 || (n >= 127 && n < 160) || (n >= 55296 && n < 57344)) c = "?"
			else if (n < 128) c = sprintf("%c", n)
			else if (n < 2048) c = sprintf("%c%c", 192 + int(n / 64), 128 + n % 64)
			else c = sprintf("%c%c%c", 224 + int(n / 4096), 128 + int(n / 64) % 64, 128 + n % 64)
		} else if (c ~ /[bfnrt]/) c = " "
		o = o c
	}
	return o v
}
function num(s) { return s ~ /^-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$/ && length(s) < 40 ? s + 0 : 0 }
function epoch(t,   y, m, d, era, yoe, doy, z, e) {
	if (t ~ /^[0-9]+$/ && length(t) == 10) return t + 0
	if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) return 0
	y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
	if (m <= 2) y--
	era = int(y / 400); yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	e = (era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468) * 86400 + substr(t, 12, 2) * 3600 + substr(t, 15, 2) * 60
	if (match(t, /[-+][0-9][0-9]:?[0-9][0-9]$/) && RSTART > 11) { z = substr(t, RSTART); gsub(/:/, "", z); e -= (substr(z, 1, 1) == "-" ? -1 : 1) * (substr(z, 2, 2) * 3600 + substr(z, 4, 2) * 60) }
	return e
}
function age(t,   e) { e = epoch(t); if (!e) return ""; e = now - e; return sprintf("%d", e < 0 ? 0 : e) }
function base(s) { sub(/^.*\//, "", s); return s }
function uniq(s,   a, i, n, o, k) { n = split(s, a, " "); o = ""; for (i = 1; i <= n; i++) if (!((s, a[i]) in U_)) { U_[s, a[i]] = 1; o = o (o == "" ? "" : " ") a[i] } for (k in U_) delete U_[k]; return o }
function inner(ip) { return ip ~ /^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.|169\.254\.|[fF][cdCD][0-9a-fA-F][0-9a-fA-F]:|[fF][eE]80:)/ } # a private address
function has(l, w) { return w != "" && index(" " l " ", " " w " ") > 0 }
function common(a, b,   x, i, n) { n = split(a, x, " "); for (i = 1; i <= n; i++) if (has(b, x[i])) return 1; return 0 }
function add(s, t) { return t == "" ? s : s (s == "" ? "" : ", ") t }
function y(sh, kind, key, arg, val, code, x, note) { print "Y|" sh "|" kind "|" clean(key) "|" clean(arg) "|" clean(val) "|" code "|" x "|" clean(note) }
function f_(n) { return clean(F[n]) }
'
AWK_KIND='
function inst(   s, run, c, me, peer, n, all) {
	if (F["id"] == "") return
	s = tolower(F["state"]); sub(/^(vm|status) /, "", s); run = F["run"]; c = "y"; n = F["note"]
	if (run == "") run = s ~ /^(running|active|up)$/ ? "on" : s ~ /^(stopped|off|offline|deallocated|terminated|shutoff|halted|archive|archived|paused|suspended|shelved.*|stopped in place|stopped_in_place)$/ ? "off" : s ~ /^(error|failed|locked|crashed|broken|repairing)/ ? "bad" : "busy"
	if (run == "on") c = "g"; else if (run == "off" || run == "gone") c = "d"; else if (run == "bad") c = "r" # "half": off, and still billed; it can be started and stopped
	F["pub"] = uniq(F["pub"]); F["priv"] = uniq(F["priv"]); all = F["pub"] " " F["priv"]
	if (hid != "" && (tolower(F["id"]) == hid || tolower(F["vmid"]) == hid)) me = 1
	else if (common(all, addrs) || has(all, laddr)) me = 2
	if (has(all, from)) peer = 1
	n = add(me == 1 ? "this machine" : me == 2 ? "has an address of this machine" : "", n)
	if (peer) n = add("your SSH session comes from it", n)
	y(1, "inst", F["name"] != "" ? F["name"] : F["id"], F["id"], F["state"] != "" ? F["state"] : "unknown", c, f_("id") U age(F["at"]) U f_("type") U f_("zone") U (F["rg"] != "" ? f_("rg") : rg) U f_("pub") U f_("priv") U f_("tags") U f_("fws") U f_("eph") U run U f_("more") U me + 0 U peer + 0 U f_("name"), n)
}
BEGIN {
	# What is asked for from everywhere by scanners: databases, and ways to take a machine over.
	split("3306 MySQL 5432 PostgreSQL 1433 SQL-Server 1521 Oracle 27017 MongoDB 6379 Redis 9200 Elasticsearch 9300 Elasticsearch 5984 CouchDB 11211 memcached 9042 Cassandra 8123 ClickHouse 26257 CockroachDB 7700 Meilisearch 8108 Typesense 2379 etcd 2375 Docker 2376 Docker 6443 Kubernetes 10250 kubelet 15672 RabbitMQ 5672 RabbitMQ 9092 Kafka 4222 NATS 22 SSH 23 Telnet 3389 RDP 5900 VNC 5985 WinRM 5986 WinRM 8006 Proxmox 9090 Cockpit 10000 Webmin 445 SMB 873 rsync 2049 NFS 111 rpcbind", P_, " ")
	for (i = 1; i in P_; i += 2) { PN[++np] = P_[i] + 0; PT[np] = P_[i + 1] }
}
function rule(   o, s, i, j, n, a, r, lo, hi, hit, hp, c, all, p, soft) {
	p = tolower(F["proto"]); if (p == "-1" || p == "*" || p == "" || p == "any" || p == "null") p = "all"
	if (p == "6") p = "tcp"; if (p == "17") p = "udp"; if (p == "1") p = "icmp"
	if (F["from"] != "") F["ports"] = F["from"] == F["to"] || F["to"] == "" ? F["from"] : F["from"] "-" F["to"]
	gsub(/:/, "-", F["ports"]); gsub(/[ ,\/]+/, " ", F["ports"]); s = F["ports"]; sub(/^ /, "", s); sub(/ $/, "", s)
	if (s == "" || s == "*" || s == "-1 -1" || s == "-1--1" || tolower(s) ~ /^(all|any)$/ || s == "0-65535" || s == "1-65535" || s == "0" || s == "1 65535") { all = 1; s = "all ports" }
	if (p ~ /^icmp/ || p ~ /^(esp|ah|gre)$/) { all = 0; s = "" }
	n = split(s, a, " "); if (!all) { s = ""; for (i = 1; i <= n; i++) { split(a[i], r, "-"); s = s (i > 1 ? " " : "") (r[1] == r[2] ? r[1] : a[i]) } } # 22-22 is 22
	n = split(F["src"], a, " ")
	for (i = 1; i <= n; i++) if (tolower(a[i]) ~ /^(0\.0\.0\.0\/0|::\/0|\*|internet|any|0\.0\.0\.0|::)$/) o = 1
	c = "d"; F["act"] = F["act"] == "" ? "allow" : tolower(F["act"])
	if (o && F["act"] ~ /^(allow|accept|accept_policy)/ && p !~ /^(udp|icmp|esp|ah|gre)/) {
		if (all) { hit = "all ports"; hp = "1-65535" }
		else {
			n = split(s, a, " ")
			for (i = 1; i <= n; i++) {
				if (a[i] !~ /^[0-9]+(-[0-9]+)?$/) continue
				split(a[i], r, "-"); lo = r[1] + 0; hi = r[2] == "" ? lo : r[2] + 0
				for (j = 1; j <= np; j++) if (PN[j] >= lo && PN[j] <= hi) { soft += PN[j] == 22; hit = add(hit, PT[j] " " PN[j]); hp = add(hp, PN[j]) }
			}
		}
		if (hit != "") c = soft && hit == "SSH 22" ? "y" : "r"
	}
	if (F["act"] !~ /^(allow|accept)/) c = "d"; else if (o && c == "d") c = "g"
	gsub(/,/, "", hp)
	y(2, "rule", F["name"] != "" ? F["name"] : F["id"], F["id"], (F["act"] ~ /^(allow|accept)/ ? "" : F["act"] " ") (s == "" ? p : p == "all" ? s : p " " s), c, f_("id") U U p U s U f_("src") U (F["rg"] != "" ? f_("rg") : rg) U F["act"] U f_("on") U hp U f_("used"), add(hit == "" ? "" : "open to the whole internet: " hit, F["note"]))
}
function raw(a, b, c, d) { print "Q|" clean(a) "|" clean(b) "|" clean(c) "|" clean(d) } # for the provider file: cl_raw
function vol(   free) {
	if (F["id"] == "") return
	free = F["to"] == "" || tolower(F["state"]) ~ /^(available|unattached)$/
	y(3, "vol", F["name"] != "" ? F["name"] : F["id"], F["id"], free ? "unattached" : "attached", free ? "y" : "g", f_("id") U age(F["at"]) U num(F["size"]) U (F["zone"] != "" ? f_("zone") : F["rg"] != "" ? f_("rg") : rg) U f_("type") U f_("to") U f_("enc"), add(free ? "nothing uses it, and it is billed" : "", F["note"]))
}
function snap() { if (F["id"] != "") y(3, "snap", F["name"] != "" ? F["name"] : F["id"], F["id"], F["state"] == "" ? "kept" : F["state"], tolower(F["state"]) ~ /error|fail/ ? "r" : "d", f_("id") U age(F["at"]) U (F["size"] == "" ? "" : num(F["size"])) U (F["rg"] != "" ? f_("rg") : rg) U f_("of"), F["note"]) }
function money(v, cur) { return sprintf("%.2f %s", num(v), cur) }
function cost(k, kind, v, cur, note) { y(4, kind, k, "", money(v, cur), kind == "total" ? "g" : "d", sprintf("%.4f", num(v)) U U clean(cur), note) }
function who(k, v, c, note, more) { y(5, "who", k, "", v, c == "" ? "d" : c, more, note) }
function key(k, at, note,   a, c) { a = age(at); c = a != "" && a + 0 > kdays * 86400 ? "y" : "g"; y(5, "key", k, "", a == "" ? "age not known" : int(a / 86400) " days", a == "" ? "d" : c, U a, add(c == "y" && a != "" ? "older than " kdays " days: make a new one" : "", note)) }
'
AWK_MAP='
function fit(p, r,   a, c, i, j, s) { # does the rest of a path match ; MK = the keys under "*"
	MK = ""; c = split(p, a, ".")
	for (i = 1; i <= c; i++) {
		if (a[i] == "*") { MK = r; return r != "" }
		j = index(r, "."); s = j ? substr(r, 1, j - 1) : r; r = j ? substr(r, j + 1) : ""
		if (a[i] == "#") { if (s !~ /^[0-9]+$/) return 0 } else if (s != a[i]) return 0
	}
	return r == ""
}
function take(l, pre, rest, v,   f, k) {
	if (l == L && !(pre in seen)) { seen[pre] = 1; ord[++N] = pre; for (k = 0; k <= L; k++) par[pre, k] = PP[k] }
	if (v == "null" || v == "") return
	for (f = 1; f <= nf; f++) {
		if (fl[f] != l) continue
		if (!wild[f]) { if (rest == fp[f]) S[pre, f] = v; continue }
		if (fit(fp[f], rest)) S[pre, f] = S[pre, f] (S[pre, f] == "" ? "" : " ") (MK == "" ? v : MK "=" v)
	}
}
BEGIN {
	FS = "\t"; n = item == "" ? 0 : split(item, seg, "."); L = 0
	for (i = 1; i <= n; i++) if (seg[i] == "#" || seg[i] == "*" || i == n) at_[i] = ++L
	nf = split(spec, sp, " ")
	for (i = 1; i <= nf; i++) {
		j = index(sp[i], "="); fn[i] = substr(sp[i], 1, j - 1); fp[i] = substr(sp[i], j + 1); gsub(/~/, " ", fp[i]); fl[i] = L
		if (substr(fp[i], 1, 1) == "^") { fl[i] = substr(fp[i], 2, 1) + 0; fp[i] = substr(fp[i], 4) }
		wild[i] = fp[i] ~ /[#*]/
	}
}
$0 == "END" { whole = 1; next }
{
	p = $1; v = une(substr($0, length($1) + 2)); pre = ""; PP[0] = ""; take(0, "", p, v)
	for (i = 1; i <= n; i++) {
		j = index(p, "."); s = j ? substr(p, 1, j - 1) : p; p = j ? substr(p, j + 1) : ""
		if (seg[i] == "#") { if (s !~ /^[0-9]+$/) break } else if (seg[i] != "*" && s != seg[i]) break
		pre = pre s "."
		if (i in at_) { PP[at_[i]] = pre; take(at_[i], pre, p, v) }
	}
}
END {
	if (!whole) { print "CUT"; exit }
	for (i_ = 1; i_ <= N; i_++) {
		split("", F); skip = 0
		for (f = 1; f <= nf; f++) F[fn[f]] = S[par[ord[i_], fl[f]], f]
		if (F["next_"] != "") more_ = 1
		post()
		if (skip) continue
		if (kind == "inst") inst(); else if (kind == "rule") rule(); else if (kind == "vol") vol(); else if (kind == "snap") snap()
	}
	done_()
	print more_ ? "MORE" : "END"
}
'

cl_fields() { # local file, item, "field=path …" : one line per item, the fields split by U in the order of the list
	[[ -r $1 ]] || return 0
	LC_ALL=C awk 'NR == 1 { sub(/^\357\273\277/, "") } { print }' "$1" | LC_ALL=C awk "$UT_FLAT_AWK" |
		LC_ALL=C awk -v U="$U" -v item="$2" -v spec="$3" "$AWK_LIB$AWK_KIND$AWK_MAP"'
			function post(   o, f) { for (f = 1; f <= nf; f++) o = o (f > 1 ? U : "") f_(fn[f]); print o }
			function done_() { }
			BEGIN { whole = 1 }'
}

err_text() { # file of an answer, exit code -> ET (secrets hidden), ES (a word for the list)
	local l f
	ET="" ES="not read"
	for f in "$1.err" "$1"; do # some programs say on stdout what went wrong
		[[ -z $ET && -r $f ]] || continue
		while IFS= read -r l || [[ -n $l ]]; do
			while [[ $l =~ $'\033'\[[0-9\;]*m ]]; do l=${l/"${BASH_REMATCH[0]}"/}; done # colors
			l=${l//[[:cntrl:]]/ }
			[[ -n ${l//[[:space:]]/} ]] && ET+="${ET:+ }${l#"${l%%[![:space:]]*}"}"
			((${#ET} > 600)) && break
		done <"$f"
	done
	act_mask "${ET:-$PV_B ended with code $2}"
	ET=${ACT_AM//|/!}
	while [[ $ET =~ (AKIA|ASIA|LTAI)[A-Za-z0-9]{8,} ]]; do ET=${ET/"${BASH_REMATCH[0]}"/…${BASH_REMATCH[0]: -4}}; done # key ids, as the identity sheet shows them
	ET=${ET:0:600}
	case $ET in
	*UnauthorizedOperation* | *AccessDenied* | *"not authorized to"* | *"ot allowed"* | *[Ff]orbidden* | *PERMISSION_DENIED* | *"ermission"*denied* | *"does not have permission"* | *AuthorizationFailed* | *NotAuthorizedOrNotFound* | *"nsufficient"* | *"not have"*access* | *NoPermission* | *"HTTP 403"* | *" 403"*) ES="not allowed" ;;
	*[Cc]redentials* | *[Ee]xpired* | *InvalidClientTokenId* | *AuthFailure* | *NotAuthenticated* | *InvalidAccessKeyId* | *SignatureDoesNotMatch* | *[Uu]nauthori[sz]ed* | *[Uu]nauthenticated* | *"az login"* | *"auth login"* | *"Unable to authenticate"* | *"nvalid"*[Tt]oken* | *"nvalid API"* | *[Ll]"og in"* | *" 401"*) ES="login refused" ;;
	*"timed out"* | *[Tt]imeout* | *"deadline exceeded"*) ES="no answer" ;;
	*"ould not connect"* | *"onnection refused"* | *"o such host"* | *"ailed to establish"* | *"ame resolution"* | *"etwork is unreachable"* | *"nable to establish connection"*) ES="no connection" ;;
	esac
}
cl_err() { rw_row "$1" err "$2${RGN_W}" "$2" "$3" r "" "$4" >>"$D/rows"; } # sheet, what, word, text
cl_na() { rw_row "$1" na "$2" "" "${4:-not offered}" d "" "$3" >>"$D/rows"; }       # the provider cannot fill this
cl_who() { rw_row 5 who "$1" "" "$2" "$3" "" "$4" >>"$D/rows"; } # what, value, code, note : a line of the identity sheet

CAPN=0
cl_cap() { # name arguments… : ask in the background, eight at a time
	local n=$1
	shift
	((CAPN > 0 && CAPN % 8 == 0)) && wait
	CAPN=$((CAPN + 1))
	ut_cap "$D" "$n" "${CL_TMO:-75}" cl "$@"
}
# The end of a cost map whose items put t_ (sum), cu_ (currency), sn_ / sv_ (services, sc_ of them).
AWK_COST='
	cost("month to date", "total", t_, cu_ == "" ? "USD" : cu_, t_note)
	for (i_ = 1; i_ <= sc_; i_++) { b_ = 1; for (z_ = 1; z_ <= sc_; z_++) if (sv_[z_] > sv_[b_]) b_ = z_; cost(sn_[b_], "service", sv_[b_], cu_); sv_[b_] = -1 }'
MAPV="" # a list for the awk code of the next maps (m)
cl_map() { # name sheet "what it is" kind item "field=path …" ["awk code per item"] ["awk code at the end"] : rows to $D/rows ; 1 = not read
	local f=$D/$1 o w
	ut_rc "$D" "$1"
	if ((RCN)); then
		err_text "$f" "$RCN"
		cl_err "$2" "$3" "$ES" "$ET"
		return 1
	fi
	if ((PV_EMPTY)) && [[ ! -s $f ]]; then o=END; else
		o=$(LC_ALL=C awk 'NR == 1 { sub(/^\357\273\277/, "") } { print }' "$f" |
			LC_ALL=C awk "$UT_FLAT_AWK"'END { if (d == 0 && s ~ /^[ \t\r\n]*[\[{]/) print "END"; else if (s ~ /^[ \t\r\n]*null[ \t\r\n]*$/) print "END" }' |
			LC_ALL=C awk -v U="$U" -v item="$5" -v spec="$6" -v kind="$4" -v now="$NOW" -v rg="$RGI" -v m="$MAPV" -v kdays="$KDAYS" \
				-v hid="$HID" -v addrs="$ADDRS" -v from="$NT_SSH_FROM" -v laddr="$NT_SSH_LADDR" \
				"$AWK_LIB$AWK_KIND$AWK_MAP function post() { ${7:-} } function done_() { ${8:-} }")
	fi
	case $o in
	END | *$'\n'END) w="" o=${o%END} ;;
	MORE | *$'\n'MORE) w="there are more than the program hands over at once" o=${o%MORE} ;;
	CUT | *$'\n'CUT) w="the answer was cut short" o="" ;;
	*) w="the answer could not be taken apart" o="" ;;
	esac
	o=${o%$'\n'}
	# The exit code is 0, and still it says that something is missing.
	[[ -z $w && -s $f.err ]] && grep -qiE 'did not succeed|unreachable|partial(ly)? (result|fail)|incomplete|could not be (read|retrieved|listed)' "$f.err" && {
		err_text "$f" 0
		w=$ET
	}
	[[ -z $w ]] || cl_err "$2" "$3" "partly read" "$w"
	[[ -z $o ]] || printf '%s\n' "$o" >>"$D/rows"
	[[ -z $w ]]
}

month_span() { # -> MS MT ME: the first of this month, tomorrow, the first of the next month (UTC)
	dt_to_iso "$((NOW / 86400))"
	MS=${DT%-*}-01
	dt_to_iso "$((NOW / 86400 + 1))"
	MT=$DT
	dt_from_iso "$MS"
	dt_to_iso "$((CIV + 31))"
	ME=${DT%-*}-01
}
cl_raw() { # first word of raw() : those lines, without it
	LC_ALL=C awk -v w="Q|$1|" 'index($0, w) == 1 { print substr($0, length(w) + 1) }' "$D/rows"
}
cl_out() { # name -> CO, a short answer without blanks and quotes ; 1 = an error (CO is its text)
	ut_rc "$D" "$1"
	CO=""
	if ((RCN)); then
		err_text "$D/$1" "$RCN"
		CO=$ET
		return 1
	fi
	[[ -r $D/$1 ]] && CO=$(<"$D/$1")
	CO=${CO//[[:space:]\"]/}
	[[ $CO != null ]] || CO=""
}
cl_bucket() { # name age region public(yes|no|may|?|-) versioning encryption GB note ; "-" = not looked at
	local v="not known" c=y n=${8:-}
	case $4 in
	yes) v=public c=r n="open to the public${n:+, $n}" ;;
	no) v=private c=g ;;
	may) v="may be public" n="what is in it can be made public one by one${n:+, $n}" ;;
	-) v="not looked at" c=d ;;
	*) n="whether it is public could not be read${n:+, $n}" ;;
	esac
	cl_row 3 bucket "$1" "$1" "$v" "$c" "$1$U$2$U$3$U$4$U$5$U$6$U$7" "$n" >>"$D/rows"
}

here_look() { # -> HID (this machine's id at its provider, lower case) ADDRS NT_SSH_* ; local files only
	local f
	HID="" ADDRS=""
	for f in ${CLOUD_HOST_ID_FILE:-/var/lib/cloud/data/instance-id} /sys/class/dmi/id/board_asset_tag; do
		rw_rd "$f"
		[[ $V =~ ^[A-Za-z0-9._-]{6,255}$ && $V != *[Dd]efault* ]] || continue
		HID=$(printf '%s' "$V" | tr '[:upper:]' '[:lower:]')
		break
	done
	ADDRS=$(nt_addrs | grep -vE '^(127\.|169\.254\.|172\.1[7-9]\.0\.1$|::1$|fe80)' | tr '\n' ' ')
	nt_ssh_session
}

# What the firewall of this machine lets in, for the rules that stand in front of it.
AWK_PUT='
FILENAME ~ /expo$/ { split($0, e, "|"); EX[++ne] = e[1]; EW[ne] = e[2]; next }
FILENAME ~ /mine$/ { split($0, e, "|"); split(e[8], q, U); if (e[3] == "inst" && q[13] == 1) mine = mine " " q[9]; next }
/^Y\|/ {
	split($0, e, "|"); k = e[3]; c = e[7]
	if (k == "rule" && mine != "" && c ~ /[ry]/) {
		split(e[8], q, U); w = ""
		if (common(q[8], mine)) {
			for (i = 1; i <= ne; i++) if (q[9] == "1-65535" || has(q[9], EX[i])) w = add(w, EW[i] " " EX[i])
			if (w != "") $0 = $0 (e[9] == "" ? "" : ", ") "and the firewall of this machine lets it in: " w
			else if (ne) $0 = $0 ", this machine stands behind it"
		}
	}
	if (k == "err") { print; next }
	g = k in G ? k : ""
	r[k, c, ++n[k, c]] = $0; cnt[k]++; if (!(k in K)) { K[k] = ++nk; KK[nk] = k }
}
function put(k,   j, i, left) {
	left = max ? max : 1e9
	if (k in G && cnt[k]) print "Y|3|group|" G[k] "|||h||"
	if (k ~ /^(total|forecast|service|who|key|na)$/) { for (i = 1; i <= tn[k]; i++) print T[k, i]; return }
	for (j = 1; j <= 4; j++) for (i = 1; i <= n[k, CO[j]] && left > 0; i++) { print r[k, CO[j], i]; left-- }
	if (max && cnt[k] > max) print "Y|" SH[k] "|more|" cnt[k] - max " more not shown||" cnt[k] "|d||--list shows everything"
}
'

scan_job() { # sheet, rows per kind (0 = all) : 0 = local files, else asks the provider
	local D s=$1 r f
	bg_dir || return 1
	if ((s == 0)); then
		local_job
		printf 'F|end|1\n'
		return 0
	fi
	D=$(mktemp -d "$BG_DIR/scan.XXXXXX") || return 1
	: >"$D/rows"
	ut_now
	NOW=$UT_AT RGN_W="" RGI=$RG
	ck_num CLOUD_KEY_DAYS 365
	KDAYS=$CK_N
	here_look
	regions_to_read "$s"
	"${PV}_${HOOKS[s]}"
	: >"$D/mine"
	: >"$D/expo"
	if ((s == 2)) && [[ -n $HID ]] && grep -qE '^Y\|2\|rule\|[^|]*\|[^|]*\|[^|]*\|[ry]\|' "$D/rows"; then
		mv -f -- "$D/rows" "$D/net" && : >"$D/rows"
		"${PV}_inst"
		mv -f -- "$D/rows" "$D/mine" && mv -f -- "$D/net" "$D/rows"
		f=$SCRIPT_DIR/../firewall/run.sh
		if [[ -r $f ]] && LC_ALL=C awk -v U="$U" -F'|' '{ split($8, q, U) } $3 == "inst" && q[13] == 1 { ok = 1 } END { exit !ok }' "$D/mine"; then
			ut_tmo 40 "$BASH" "$f" --list --json </dev/null 2>/dev/null | LC_ALL=C awk "$UT_ROWS_AWK"'ut_row($0) == 1 && UTB == "exposure" && J["verdict"] ~ /^(open|exposed|unfiltered)$/ && J["proto"] ~ /tcp/ { p = J["process"]; gsub(/[^A-Za-z0-9._ -]/, "?", p); print J["port"] "|" p }' >"$D/expo"
		fi
	fi
	LC_ALL=C awk -v U="$U" -v max="$2" "$AWK_LIB$AWK_PUT"'
		BEGIN { G["bucket"] = "BUCKETS"; G["vol"] = "VOLUMES"; G["snap"] = "SNAPSHOTS"; split("r y g d", CO, " "); SH["inst"] = 1; SH["rule"] = 2; SH["bucket"] = SH["vol"] = SH["snap"] = 3 }
		/^Y\|/ && FILENAME !~ /mine$/ { split($0, e, "|"); k = e[3]; if (k != "err") T[k, ++tn[k]] = $0 }
		END { z = split("inst rule bucket vol snap total forecast service who key na", o, " "); for (i_ = 1; i_ <= z; i_++) put(o[i_]) }' "$D/expo" "$D/mine" "$D/rows"
	printf 'F|end|1\n'
	rm -rf -- "$D"
}

REGIONS=""
regions_to_read() { # sheet -> REGIONS ; fixed in one region, else all that the account has
	REGIONS=$RG
	((RALL && PV_RGN)) && (($1 < 4)) || return 0
	"${PV}_regions" "$1"
	[[ -n ${REGIONS// /} ]] && return 0
	REGIONS=$RG
	grep -q '^Y|[0-9]|err|' "$D/rows" || cl_err "$1" "the other regions" "not read" "the provider named none"
}

# --- Parts -> rows ----------------------------------------------------------------
xsplit() { # fields -> X
	local IFS=$U g=1
	[[ $- == *f* ]] && g=0
	set -f
	# shellcheck disable=SC2206
	X=($1)
	((g)) && set +f
	return 0
}

prod_tgt() { # the toolbox's production switch (lib/tui.sh) for the chosen profile
	# The patterns (prod= in settings.conf) plus "*prod*" are asked with the names of the
	# profile and of its project. Then the target is what has to be typed.
	local n hit=0
	for n in "$PF" "${PX%% *}"; do
		[[ -n $n && $n != "$ENVP" ]] || continue
		HOSTNAME=$n TOOLBOX_REMOTE="" TOOLBOX_PROD=0 TOOLBOX_PROD_NAMES="${TOOLBOX_PROD_NAMES:-} *prod*" prod_set
		((PROD_ON)) && hit=1
	done
	prod_set
	((hit)) && PROD_ON=1 PROD_HOST=$TG
	return 0
}

set_tgt() { # row index of a target : use it ; nothing is asked yet
	local i=$1
	TG=${Y_KEY[$i]} PF=${Y_ARG[$i]}
	xsplit "${Y_X[$i]}"
	PV=${X[0]} RG=${X[1]:-} PX=${X[4]:-} RALL=0
	pv_meta "$PV"
	forget
	prod_tgt
}
forget() { # what was read belongs to another target or region
	local i
	for i in 1 2 3 4 5; do PARTS[i]="" RD[i]=0; done
	return 0
}

merge() { # the parts -> the rows of all sheets
	local i k opv=$PV opf=$PF otg=$TG opx=$PX
	rw_apply <<EOT
${PARTS[0]}
${PARTS[1]}
${PARTS[2]}
${PARTS[3]}
$([[ -n $PV_PAID && ${RD[4]} == 0 && -n $TG ]] && rw_row 4 ask "month to date" "" "not asked" d "" "$PV_PAID")
${PARTS[4]}
${PARTS[5]}
EOT
	CNT[0]=0
	for i in 1 2 3 4 5; do ((RD[i])) || CNT[i]=""; done # not asked is not 0
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		k=${Y_KIND[$i]}
		case $k in
		tgt)
			CNT[0]=$((CNT[0] + 1))
			PV=${Y_X[$i]%%"$U"*} PF=${Y_ARG[$i]} TG=${Y_KEY[$i]}
			xsplit "${Y_X[$i]}"
			PX=${X[4]:-}
			prod_tgt
			((PROD_ON)) && [[ $PROD_HOST == "$TG" ]] && Y_NOTE[i]="production${Y_NOTE[$i]:+ · ${Y_NOTE[$i]}}"
			[[ $TG == "$otg" ]] && Y_VAL[i]="in use"
			;;
		err) ((Y_SH[i])) && CNT[Y_SH[i]]="?" ;;
		na | more | ask) [[ ${CNT[Y_SH[i]]:-?} == "?" ]] || CNT[Y_SH[i]]=$((CNT[Y_SH[i]] - 1)) ;;
		esac
	done
	PV=$opv PF=$opf TG=$otg PX=$opx
	prod_tgt
}

take() { # text of scan_job, sheet
	[[ $1 == *'F|end|1' ]] || return 1
	PARTS[$2]=${1%'F|end|1'}
	RD[$2]=1
	merge
	if (($2 == 0)) && [[ -z $TG ]]; then pick_first && merge; fi
	return 0
}
pick_first() { # CLOUD_TARGET, or the only target there is
	local i n=0 at=-1
	if [[ -n ${CLOUD_TARGET:-} ]]; then
		find_tgt "$CLOUD_TARGET"
		return
	fi
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == tgt ]] && n=$((n + 1)) at=$i; done
	((n == 1)) || return 1
	set_tgt "$at"
}

find_tgt() { # PROVIDER[:PROFILE][@REGION] -> chosen ; 1 = WHY_NOT
	local w=$1 rg="" i n=0 at=-1 cur=-1 pv pass
	WHY_NOT=""
	for pass in 1 2; do # a profile may hold an "@" itself
		if ((pass == 2)); then
			[[ $w == *@* ]] || break
			rg=${w##*@} w=${w%@*}
		fi
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == tgt ]] || continue
			if [[ ${Y_KEY[$i]} == "$w" ]]; then
				set_tgt "$i"
				[[ -z $rg ]] || set_region "$rg"
				return
			fi
			pv=${Y_X[$i]%%"$U"*}
			[[ $w == "$pv" ]] || continue
			n=$((n + 1)) at=$i
			xsplit "${Y_X[$i]}"
			[[ ${X[3]} == 1 ]] && cur=$i
		done
		((n)) && break
	done
	if ((cur >= 0)); then at=$cur; elif ((n > 1)); then
		WHY_NOT="$w has $n profiles and none is the current one: say $w:PROFILE (see --list)"
		return 1
	fi
	if ((at < 0)); then
		ctl_clean w "$w"
		WHY_NOT="no target \"$w\": --list shows the providers with a login"
		return 1
	fi
	set_tgt "$at"
	[[ -z $rg ]] || set_region "$rg"
}
set_region() { # name or "all" ; 1 = WHY_NOT
	if ((! PV_RGN)); then
		WHY_NOT="$PV_T answers for all regions at once"
		[[ $1 == all ]] && return 0
		return 1
	elif [[ $1 == all ]]; then RALL=1; elif rg_ok "$1"; then RG=$1 RALL=0; else
		WHY_NOT="this is not the name of a region"
		return 1
	fi
	forget
}

rg_word() { # -> RW, what was read
	if ((! PV_RGN)); then RW="all regions"; elif ((RALL)); then RW="all regions"; else RW=${RG:-no region}; fi
}

can_read() { # sheet : may it be asked now ; 1 = WHY_NOT
	WHY_NOT=""
	if [[ -z $TG ]]; then WHY_NOT="choose a provider on the first sheet"; elif ((PV_RGN == 1)) && [[ -z $RG ]]; then
		WHY_NOT="this profile has no region: n chooses one"
	elif (($1 == 4)) && [[ -n $PV_PAID ]] && ((! PAID_OK)); then WHY_NOT="$PV_PAID"; fi
	[[ -z $WHY_NOT ]]
}

start_scan() { # [toast when finished] : what the open sheet needs
	SCAN_DONE_MSG=${1:-}
	JOB_SH=0
	((SHEET)) && can_read "$SHEET" && JOB_SH=$SHEET
	BUSY_MSG="looking for logins on this machine…"
	((JOB_SH)) && BUSY_MSG="asking $PV_T for ${HOOKS_W[JOB_SH]}…"
	JOB_FOR=$TG$U$RG$U$RALL
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job "$JOB_SH" "$ROW_MAX" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}
HOOKS_W=(logins instances "its firewall rules" storage "the cost" "who you are")

need_scan() { # a sheet is open that was not asked yet
	((SHEET > 0 && ! RD[SHEET])) && can_read "$SHEET" || return 1
	[[ $JOB == scan && $JOB_SH == "$SHEET" && $JOB_FOR == "$TG$U$RG$U$RALL" ]] && return 1
	start_scan
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	LOADED=1
	# Another target or region was chosen meanwhile: these rows are not of it.
	if ((JOB_SH)) && [[ $JOB_FOR != "$TG$U$RG$U$RALL" ]]; then
		build_list
		need_scan
		return 0
	fi
	((JOB_SH == 4)) && PAID_OK=0 # the yes was for one reading
	if ((rc == 0)) && take "$(<"$BG_OUT")" "$JOB_SH"; then
		build_list
		[[ -z $SCAN_DONE_MSG ]] || toast "$SCAN_DONE_MSG" "$GR"
		need_scan
	else
		if ((JOB_SH)); then
			RD[JOB_SH]=1 # asked; r asks again
			PARTS[JOB_SH]="Y|$JOB_SH|err|${HOOKS_W[JOB_SH]}||not read|r||the reading was stopped; r tries again"
			merge
		fi
		build_list
		toast "could not read it — press r to retry" "$RE"
	fi
	return 0
}

NO_SCAN=0 # a screen closes and nothing is to be read again
on_return() { ((NO_SCAN)) || start_scan; }

# --- Lists ------------------------------------------------------------------
age_to() { # seconds -> AGE ("3d")
	local s=$1
	AGE=""
	[[ $s =~ ^[0-9]{1,10}$ ]] || return 0
	s=$((10#$s))
	if ((s < 120)); then AGE="${s}s"; elif ((s < 7200)); then AGE="$((s / 60))m"; elif ((s < 172800)); then AGE="$((s / 3600))h"; else AGE="$((s / 86400))d"; fi
}

sheet_columns() {
	case $SHEET in
	0) COLH=("PROVIDER : PROFILE" STATE "" "REGION:18" "LOGIN:16" "ACCOUNT / PROJECT:44") ;;
	1) COLH=(INSTANCE STATE AGE "TYPE:20" "ZONE:20" "PUBLIC:39" "PRIVATE:30") ;;
	2) COLH=("FIREWALL / GROUP" "LETS IN" "" "FROM:40" "REGION:16" "NOTE:70") ;;
	3) COLH=(NAME STATE AGE "GB:7:r" "REGION:18" "TYPE:18" "USED BY / VERSIONS:40") ;;
	4) COLH=(WHAT AMOUNT "" "NOTE:60") ;;
	*) COLH=(WHAT VALUE AGE "NOTE:70") ;;
	esac
}

row_cols() { # item index -> ROWC, ROWA
	xsplit "${Y_X[$1]}"
	age_to "${X[1]:-}"
	ROWA=$AGE ROWC=()
	case ${Y_KIND[$1]} in
	tgt) ROWA="" ROWC=("${X[1]:-}" "${X[2]:-}" "${X[4]:-}") ;;
	inst) ROWC=("${X[2]:-}" "${X[3]:-}" "${X[5]:-}" "${X[6]:-}") ;;
	rule) ROWA="" ROWC=("${X[4]:-}" "${X[5]:-}" "${Y_NOTE[$1]}") ;;
	bucket) ROWC=("${X[6]:-}" "${X[2]:-}" bucket "${X[4]:-}") ;;
	vol) ROWC=("${X[2]:-}" "${X[3]:-}" "${X[4]:-}" "${X[5]:-}") ;;
	snap) ROWC=("${X[2]:-}" "${X[3]:-}" snapshot "${X[4]:-}") ;;
	total | forecast | service | who | key | ask) ROWA="" ROWC=("${Y_NOTE[$1]}") ;;
	*) ROWA="" ;;
	esac
	return 0
}

build_list() {
	NMARK=0
	rw_list
	sel_skip 1
	return 0
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() {
	PRIM=refresh
	sel_gi || return 0
	xsplit "${Y_X[$GI]}"
	case ${Y_KIND[$GI]} in
	tgt) PRIM="open its instances" ;;
	inst) if [[ ${X[10]:-} == off || ${X[10]:-} == half ]]; then PRIM=start; elif [[ ${X[10]:-} == on ]]; then PRIM=$PV_OFF; fi ;;
	ask) PRIM="read it" ;;
	err) PRIM="ask again" ;;
	*) PRIM="show the note" ;;
	esac
}

det_none() {
	if ((! LOADED)); then
		det_head cloud
		DL+=("${TX}Looking for logins…${R}")
	elif [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}" "")
		DL+=("${TX}Another word, or${R} ${B}Esc${R}${TX} to clear the search.${R}")
	elif ((SHEET)) && ! can_read "$SHEET"; then
		DL+=("${DI}nothing was asked${R}" "")
		dl_wrap "$TX" "$WHY_NOT"
	elif bg_busy || ((! RD[SHEET])); then
		DL+=("${TX}Asking the provider…${R}")
	else
		rg_word
		DL+=("${DI}nothing here${R}" "")
		dl_wrap "$TX" "$PV_T answered: there is nothing of this kind in $RW."
		((PV_RGN && ! RALL)) && {
			dl_wrap "$YE" "Other regions were not read."
			dl_keys "A|read all regions" "n|another region"
		}
	fi
}

build_details() { # [visible rows]
	local i k c v n
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_none
		return
	fi
	i=$GI k=${Y_KIND[$GI]} c=${Y_CODE[$GI]} v=${Y_VAL[$GI]} n=${Y_NOTE[$GI]}
	xsplit "${Y_X[$i]}"
	age_to "${X[1]:-}"
	det_head "${Y_KEY[$i]}"
	[[ -z $v ]] || det_state "$c" "$v"
	if [[ -n $n ]]; then
		if [[ $c == [yr] ]]; then dl_wrap "$YE" "$n"; else dl_wrap "$TX" "$n"; fi
	fi
	case $k in
	tgt)
		det_field region "${X[1]:-(none set)}"
		det_field login "${X[2]:-}"
		det_list account "${X[4]:-}" " "
		[[ ${X[3]:-} == 1 ]] && dl_wrap "$DI" "The current profile of its own program."
		dl_wrap "$DI" "Seen in local files only. The provider is asked when you open a sheet."
		cta_mark
		dl_cta "$c" "$v" "open its instances"
		dl_keys "n|region" "A|all regions" "O|dns tool"
		;;
	none | odd) dl_wrap "$DI" "r looks again." ;;
	inst)
		det_field id "${X[0]}"
		det_field type "${X[2]:-}"
		det_field zone "${X[3]:-}"
		[[ -z $AGE ]] || det_field "$PV_AGE" "$AGE ago"
		det_list public "${X[5]:-}" " "
		det_list private "${X[6]:-}" " "
		[[ -n ${X[9]:-} ]] && dl_wrap "$YE" "A stop changes its public address: ${X[9]}"
		[[ -n ${X[7]:-} ]] && det_long tags "${X[7]}" 6
		[[ -n ${X[8]:-} ]] && det_list firewall "${X[8]}" " "
		cta_mark
		prim_label
		dl_cta "$c" "$v" "$PRIM"
		dl_keys "t|start / $PV_OFF" "R|reboot" "y|copy address" "O|ssh tool"
		;;
	rule)
		det_field id "${X[0]}"
		det_field protocol "${X[2]:-}"
		det_field ports "${X[3]:-}"
		det_list from "${X[4]:-}" " "
		det_field region "${X[5]:-}"
		det_field action "${X[6]:-}"
		[[ -n ${X[9]:-} ]] && det_long "used by" "${X[9]}" 4
		[[ $c == [ry] ]] && dl_wrap "$DI" "The firewall of the machine itself may still stop it."
		cta_mark
		dl_keys "y|copy the id" "O|this machine's firewall"
		;;
	bucket)
		det_field region "${X[2]:-}"
		[[ -z $AGE ]] || det_field created "$AGE ago"
		det_field public "${X[3]:-?}"
		det_field versions "${X[4]:-?}"
		det_field encrypted "${X[5]:-?}"
		det_field GB "${X[6]:-not read}"
		cta_mark
		dl_keys "y|copy the name"
		;;
	vol | snap)
		det_field id "${X[0]}"
		det_field size "${X[2]:-?} GB"
		det_field region "${X[3]:-}"
		[[ -z $AGE ]] || det_field created "$AGE ago"
		if [[ $k == vol ]]; then
			det_field type "${X[4]:-}"
			det_list "used by" "${X[5]:-}" " "
			det_field encrypted "${X[6]:-?}"
		else det_field of "${X[4]:-}"; fi
		cta_mark
		dl_keys "y|copy the id"
		;;
	ask)
		cta_mark
		dl_cta "$c" "$v" "read it"
		;;
	err)
		case $v in
		"not allowed") dl_wrap "$TX" "Your login may not read this, so nothing can be said about it. It is not the same as \"there are none\"." ;;
		"partly read") dl_wrap "$TX" "What stands here is not all." ;;
		*) dl_wrap "$TX" "This could not be read, so the list is not complete." ;;
		esac
		cta_mark
		dl_keys "r|ask again" "n|region"
		;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("n|region" "A|all regions" "O|dns tool") ;;
	1) KK=("t|start/stop" "R|reboot" "y|copy address" "n|region" "A|all regions" "O|ssh") ;;
	2) KK=("y|copy id" "n|region" "A|all regions" "O|firewall") ;;
	3) KK=("y|copy id" "n|region" "A|all regions") ;;
	*) KK=("r|ask again") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} open / broken  ${R}${DI}○ off${R}"
	ST_P="  ● fine  ● attention  ● open / broken  ○ off"
}

sheet_counts() {
	local k bad=0
	for k in ${F_DC[@]+"${F_DC[@]}"}; do [[ $k == [ry] ]] && bad=$((bad + 1)); done
	CNP="$((COUNT - NHEAD)) shown  ·  $bad to look at"
	if ((SHEET > 0 && SHEET < 4 && RD[SHEET] && PV_RGN)); then
		if ((RALL)); then CNP+="  ·  all regions"; else CNP+="  ·  $RG only"; fi
	fi
	return 0
}

header_right2() { # cols -> H2 / H2P
	local c s max=$(($1 / 2 - 6))
	rg_word
	ctl_clean c "$TG"
	s=" · $RW"
	max=$((max - ${#s}))
	((max < 8)) && max=8
	((${#c} > max)) && c="…${c:$((${#c} - max + 1))}"
	((${#s} > $1 / 3)) && s=""
	if ((! LOADED)); then c="…" s=""; elif [[ -z $c ]]; then c="no provider chosen" s=""; fi
	H2P=$c$s
	if ((PROD_ON)) && [[ $PROD_HOST == "$TG" ]]; then H2="${RE}${B}$c${R}${RE}$s${R}"; else H2="${TX}$c${R}${DI}$s${R}"; fi
}

empty_msg() {
	if ((! LOADED)); then EMSG="looking for logins…"; elif [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; elif ((SHEET)) && ! can_read "$SHEET"; then EMSG=$WHY_NOT; elif bg_busy; then EMSG="asking the provider…"; else
		rg_word
		EMSG="nothing here in $RW"
	fi
}

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	local -a c
	[[ $1 == ut_tmo ]] && shift 2
	if [[ $1 == cl ]]; then
		CA=() CZ=() RGI=${RGI:-$RG}
		"${PV}_args"
		c=("$PV_B" ${CA[@]+"${CA[@]}"} "${@:2}" ${CZ[@]+"${CZ[@]}"})
	else c=("$@"); fi
	SHOWN=""
	for w in "${c[@]}"; do
		case $w in "" | *[[:space:]\"\'\$\>\<\|\;\&\*\(]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;; *) SHOWN+="$w " ;; esac
	done
	act_mask "${SHOWN% }"
	SHOWN=$ACT_AM
}

render() { sheet_render; }

draw_help() {
	local -a leave
	if ((HOSTED)); then
		leave=("${B}q${R} / ${B}b${R}          back to the toolbox list" "${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else leave=("${B}q${R}              quit"); fi
	BOX=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}g${R} / ${B}G${R}          first / last ${DI}·${R} ${B}PgUp PgDn${R} a page"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}6${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} ask again"
		""
		"${A}provider${R}       ${B}Enter${R} use it ${DI}·${R} nothing is asked before"
		"${A}region${R}         ${B}n${R} choose one ${DI}·${R} ${B}A${R} all, and back"
		"${A}instances${R}      ${B}t${R} start / stop ${DI}·${R} ${B}R${R} reboot ${DI}·${R} ${B}y${R} copy address"
		"${A}network${R}        open to everyone on a database or admin port: marked"
		"${A}cost${R}           asked only after a yes where it is billed"
		"${A}neighbours${R}     ${B}O${R} dns, ssh or firewall tool"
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

# --- Changes --------------------------------------------------------------------
pick_inst() { # key what : -> RI, X
	if ! sel_gi || [[ ${Y_KIND[$GI]} != inst ]]; then
		not_here "$1" "$2"
		return 1
	fi
	RI=$GI
	xsplit "${Y_X[$RI]}"
	id_ok "${X[0]}" && { [[ -z ${X[3]:-} ]] || id_ok "${X[3]}"; } && { [[ -z ${X[11]:-} ]] || id_ok "${X[11]}"; } && [[ ${X[14]:-} != -* ]] && return 0
	toast "an id this tool does not pass on" "$YE"
	return 1
}

fresh() { # IN_ID IN_RG IN_ZONE IN_MORE : reads the instance again by its id -> X (of that reading), FR_V, FR_N ; 1 = WHY_NOT
	local D l a=""
	WHY_NOT="nothing was changed: it could not be read again"
	bg_dir || return 1
	D=$(mktemp -d "$BG_DIR/one.XXXXXX") || return 1
	: >"$D/rows"
	ut_now
	NOW=$UT_AT RGN_W="" KDAYS=365 CAPN=0
	((ACT_ON)) && act_status "reading it once more…"
	here_look
	"${PV}_one"
	FR_V="" FR_N=""
	while IFS= read -r l; do
		case $l in
		'Y|1|err|'*)
			printf '  %s%s%s\n' "$RE" "${l##*|}" "$R"
			rm -rf -- "$D"
			return 1
			;;
		'Y|1|inst|'*"|$IN_ID|"*) a=$l ;;
		esac
	done <"$D/rows"
	rm -rf -- "$D"
	X=("")
	if [[ -n $a ]]; then
		FR_N=${a##*|} l=${a%|*}
		xsplit "${l##*|}"
		l=${l%|*} l=${l%|*}
		FR_V=${l##*|}
	fi
	[[ ${X[0]} == "$IN_ID" ]] && return 0
	WHY_NOT="nothing was changed: $IN_ID is not there any more"
	return 1
}

do_power() { # start | stop | reboot ; "" = what fits its state
	local v=${1:-} now name typed="" loss="" w a="" k=t
	[[ $v == reboot ]] && k=R
	pick_inst "$k" "it starts, stops or reboots an instance" || return
	name=${Y_KEY[$RI]} now=${X[10]}
	IN_ID=${X[0]} IN_ZONE=${X[3]:-} IN_RG=${X[4]:-} IN_MORE=${X[11]:-} IN_NAME=${X[14]:-}
	RGI=$IN_RG
	((PV_RGN)) && [[ -z $RGI ]] && RGI=$RG
	if [[ -z $v ]]; then
		case $now in on) v=stop ;; off | half) v=start ;; *)
			toast "$name is ${Y_VAL[$RI]}: wait, then press r" "$YE"
			return
			;;
		esac
	fi
	[[ $now == gone ]] && {
		toast "$name is ${Y_VAL[$RI]} for good" "$YE"
		((CLI_ON)) && cli_done 1
		return
	}
	case $v:$now in
	start:on | stop:off)
		cli_same "$name is ${Y_VAL[$RI]} already"
		return
		;;
	esac
	w=$v
	[[ $v == stop ]] && w=$PV_OFF
	term_open "$w $name"
	a=$A
	((PROD_ON)) && [[ $PROD_HOST == "$TG" ]] && a=$RE
	printf '  %s%s%s (%s)\n  at %s, target %s%s%s%s\n\n' "$B" "$name" "$R" "$IN_ID" "$PV_T" "$a$B" "$TG" "$R" "${RGI:+, region $RGI}"
	if ! fresh; then
		cli_done 1
		term_close "$WHY_NOT" "$YE"
		return
	fi
	printf '  It is %s now.\n' "$FR_V"
	case $v:${X[10]} in
	start:off | stop:on | reboot:on | start:half | stop:half) ;;
	start:on | stop:off)
		cli_done 0
		term_close "$name is $FR_V already"
		return
		;;
	*)
		cli_done 1
		term_close "nothing was done: $name is $FR_V" "$YE"
		return
		;;
	esac
	case ${X[12]} in
	1) typed=1 && printf '  %sThis is the machine you are working on: you are cut off%s.%s\n' "$RE" "$([[ $v == stop ]] && echo ", and this tool cannot start it again from here")" "$R" ;;
	2) typed=1 && printf '  %sIt has an address of this machine: it may be the one you are working on.%s\n' "$RE" "$R" ;;
	esac
	[[ ${X[13]} == 1 ]] && typed=1 && printf '  %sYour SSH session comes from it: that session ends.%s\n' "$RE" "$R"
	if [[ $v == stop ]]; then
		[[ -n ${X[9]:-} ]] && loss=1 && printf '  %sIts public address %s is given back; after a start it has another one.%s\n' "$YE" "${X[9]}" "$R"
		WARN=()
		STOP_NO=""
		declare -F "${PV}_warn" >/dev/null && "${PV}_warn"
		for a in ${WARN[@]+"${WARN[@]}"}; do
			loss=1
			printf '  %s%s%s\n' "$YE" "$a" "$R"
		done
		[[ -z $PV_BILL ]] || printf '  %s\n' "$PV_BILL"
		[[ -z $STOP_NO ]] || {
			cli_done 1
			term_close "$STOP_NO" "$YE"
			return
		}
	elif [[ $v == reboot && -n $PV_RST ]]; then printf '  %s\n' "$PV_RST"; fi
	printf '\n'
	if [[ -n $typed$loss ]]; then
		ask_word "$w $name?" "$name" || {
			term_close "nothing was done" "$YE"
			return
		}
	elif ! confirm_yes "  $w $name? [y/N] "; then
		term_close "nothing was done" "$YE"
		return
	fi
	now=${X[10]}
	if ! fresh || [[ ${X[10]} != "$now" ]]; then
		[[ ${X[0]:-} != "$IN_ID" ]] || WHY_NOT="nothing was done: meanwhile it is $FR_V"
		cli_done 1
		term_close "$WHY_NOT" "$YE"
		return
	fi
	CP=()
	"${PV}_power" "$v"
	run_shown ut_tmo 600 cl "${CP[@]}"
	if ((RC)); then term_close "$PV_T did not do it" "$RE"; else term_close "$name: $w was asked for; r shows how far it is" "$GR"; fi
}

ask_word() { # what, name : the name typed, and the target's on a production profile
	local a=""
	if [[ $GATE == ro ]]; then
		gate "$1"
		return 1
	fi
	ask_name a "  $1 Type $2 to go on: " "$2"
	if [[ $a != "$2" ]]; then
		printf '  %snot confirmed%s\n' "$YE" "$R"
		return 1
	fi
	prod_typed
}

# --- Region, cost, the rest ---------------------------------------------------------
do_region() { # n
	local v=""
	if [[ -z $TG ]]; then
		toast "choose a provider first" "$YE"
		return
	elif ((! PV_RGN)); then
		toast "$PV_T answers for all regions at once" "$YE"
		return
	fi
	term_open "Region at $PV_T"
	printf '  %sOnly this tool uses it; the settings of %s stay as they are.%s\n\n' "$DI" "$PV_B" "$R"
	ask v "  Region (all = every region, slower): " "$RG"
	TERM_NOWAIT=1 NO_SCAN=1
	if [[ -n $v ]] && set_region "$v"; then
		term_close ""
		((SHEET == 0 || SHEET > 3)) && set_sheet 1
		merge
		build_list
		need_scan
	else term_close "${WHY_NOT:-still $RG}" "$YE"; fi
	NO_SCAN=0
}
do_all() { # A
	if [[ -z $TG ]]; then
		toast "choose a provider first" "$YE"
	elif ((! PV_RGN)); then
		toast "$PV_T answers for all regions at once" "$YE"
	else
		RALL=$((1 - RALL))
		forget
		merge
		build_list
		need_scan || toast "$( ((RALL)) && echo "every region is read from now on" || echo "only ${RG:-one region} is read")"
	fi
}
do_cost() { # Enter on the row that asks
	term_open "Cost at $PV_T"
	printf '  %s\n\n' "$PV_PAID"
	GATE_READ=1
	if confirm_extra "  Ask for the cost now? [y/N] "; then PAID_OK=1; fi
	GATE_READ=0 TERM_NOWAIT=1 NO_SCAN=1
	term_close ""
	NO_SCAN=0
	((PAID_OK)) && start_scan
	return 0
}
do_copy() { # y
	sel_gi || return 0
	xsplit "${Y_X[$GI]}"
	local t=${Y_KEY[$GI]}
	case ${Y_KIND[$GI]} in
	inst)
		t=${X[5]%% *}
		[[ -n $t ]] || t=${X[6]%% *}
		[[ -n $t ]] || t=${X[0]}
		;;
	rule | vol | snap) t=${X[0]} ;;
	esac
	if ut_clip "$t"; then toast "$t copied to the $UT_CLIPW" "$GR"; else toast "no clipboard was found" "$RE"; fi
}
jump_to() { # item index -> JT, the tool that knows more
	case ${Y_KIND[$1]} in
	inst) JT=ssh ;;
	rule) JT=firewall ;;
	tgt) JT=dns ;;
	esac
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	case ${Y_KIND[$GI]} in
	tgt)
		if [[ ${Y_KEY[$GI]} != "$TG" ]]; then
			set_tgt "$GI"
			merge
		fi
		set_sheet 1
		need_scan
		;;
	inst) do_power ;;
	ask) do_cost ;;
	err) start_scan ;;
	*) toast "${Y_NOTE[$GI]:-nothing to do here}" ;;
	esac
	return 0
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	WHY_NOT=""
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	need_scan
	((rc == 2)) || return 0
	case "$EV" in KEY:[tRnAr]) action_busy && return 0 ;; esac
	case "$EV" in
	KEY:t) do_power ;;
	KEY:R) do_power reboot ;;
	KEY:n) do_region ;;
	KEY:A) do_all ;;
	KEY:y) do_copy ;;
	KEY:O) sheet_jump "it opens the ssh, firewall or dns tool" ;;
	KEY:r) start_scan "refreshed" ;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
need_libs() { # what for
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} ]] && return 0
	printf 'cloud: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

read_now() { # sheet : scan_job in the open ; 1 = WHY_NOT
	can_read "$1" || (($1 == 0)) || return 1
	WHY_NOT="the answer was cut short"
	bg_dir || return 1
	take "$(scan_job "$1" 0)" "$1" && WHY_NOT=""
}

open_tgt() { # target ; 1 = WHY_NOT
	TG=""
	((RD[0])) || CLOUD_TARGET="" read_now 0 || return 1
	find_tgt "$1" && merge
}

cli_verb() { # verb target instance : (act_cli, lib/tui.sh)
	local v=$1 w=$3 i at=-1 n=0 err=""
	open_tgt "$2" && read_now 1 || {
		cli_bad "$WHY_NOT"
		return
	}
	SHEET=1
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == err ]] && err="${Y_VAL[$i]}: ${Y_NOTE[$i]}"
		[[ ${Y_KIND[$i]} == inst ]] || continue
		[[ ${Y_ARG[$i]} == "$w" ]] && at=$i n=1 && break
		[[ ${Y_KEY[$i]} == "$w" ]] && at=$i n=$((n + 1))
	done
	if ((n != 1)); then
		rg_word
		if [[ -n $err ]]; then
			printf 'cloud: %s\n' "$err" >&2
			cli_done 1
		elif ((n)); then cli_bad "$n instances have this name: use the id (see --list)"; else cli_bad "no instance $w at $TG ($RW)"; fi
		return
	fi
	build_list
	cli_sel "$at" || return
	do_power "$v"
	((CLI_RAN || CLI_REF)) || cli_done 1
}

tool_check() { # --check TARGET… : lib/check.sh holds the contract
	local i n lv t s x
	local -a tgs=()
	if [[ -z ${_CHECK_LIB_LOADED:-} ]] || ! need_libs --check; then return 3; fi
	ck_begin cloud "$@" || return "$CK_RC"
	trap bg_cleanup EXIT
	tgs=(${CK_ONLY[@]+"${CK_ONLY[@]}"})
	CK_ONLY=() CK_HIT=() # they name targets, not findings
	if ((${#tgs[@]} == 0)); then
		set -f
		# shellcheck disable=SC2206
		tgs=(${CLOUD_TARGETS:-})
		set +f
	fi
	((${#tgs[@]})) || ck_add unknown - "no provider was asked: name a target (--check aws) or set CLOUD_TARGETS"
	for t in ${tgs[@]+"${tgs[@]}"}; do
		if ! open_tgt "$t"; then
			ck_add unknown "$t" "$WHY_NOT"
			continue
		fi
		if ! can_read 1; then
			ck_add unknown "$TG" "$WHY_NOT"
			continue
		fi
		for s in 1 2 3 5; do read_now "$s" || ck_add unknown "$TG" "${HOOKS[s]}: $WHY_NOT"; done
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			n=$TG/${Y_KEY[$i]} x="${Y_VAL[$i]}${Y_NOTE[$i]:+, ${Y_NOTE[$i]}}"
			case ${Y_CODE[$i]} in r) lv=crit ;; y) lv=warn ;; *) lv=ok ;; esac
			case ${Y_KIND[$i]} in
			err) ck_add unknown "$n" "$x" ;;
			inst) # an instance that starts or stops is no problem
				[[ $lv == warn ]] && lv=ok
				ck_add "$lv" "$n" "$x"
				;;
			rule | who | key) ck_add "$lv" "$n" "$x" ;;
			bucket)
				[[ ${Y_VAL[$i]} == "not known" ]] && lv=unknown
				ck_add "$lv" "$n" "$x"
				;;
			esac
		done
	done
	ck_end
}

list_read() { # [target [sheet]] : for --list ; without a target nobody is asked
	local s=${2:-} i rc=0
	if (($# > 2)); then
		printf 'cloud: --list [TARGET [SHEET]]\n' >&2
		return 2
	fi
	if [[ -z ${1:-} ]]; then
		CLOUD_TARGET="" read_now 0
		TG=""
		merge
		return 0
	fi
	open_tgt "$1" || {
		printf 'cloud: %s\n' "$WHY_NOT" >&2
		return 2
	}
	case $s in
	"") s="1 2 3 4 5" ;;
	instances) s=1 ;; network) s=2 ;; storage) s=3 ;; cost) s=4 ;; identity) s=5 ;;
	*)
		printf 'cloud: SHEET is instances, network, storage, cost or identity\n' >&2
		return 2
		;;
	esac
	[[ ${CLOUD_PAID:-} == 1 ]] && PAID_OK=1
	for i in $s; do
		read_now "$i" && continue
		if ((i == 4)) && [[ -n $PV_PAID ]] && ((! PAID_OK)); then
			[[ -n ${2:-} ]] || continue
			printf 'cloud: %s Set CLOUD_PAID=1 to ask for it.\n' "$PV_PAID" >&2
			return 2
		fi
		printf 'cloud: %s: %s\n' "${HOOKS_W[i]}" "$WHY_NOT" >&2
		rc=1
	done
	return "$rc"
}

print_json() { # [target [sheet]]
	local i n a v o c k rc=0
	need_libs --json || return 1
	trap bg_cleanup EXIT
	list_read "$@" || rc=$?
	((rc == 2)) && return 2
	rg_word
	js_open cloud
	js_val asked "$TG" region "${TG:+$RW}"
	for c in targets:tgt instances:inst rules:rule buckets:bucket volumes:vol snapshots:snap cost:cost identity:who not_read:err; do
		js_table "${c%%:*}"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			k=${Y_KIND[$i]}
			case $k in total | forecast | service) k=cost ;; key) k=who ;; none | odd) k=tgt ;; na | ask) k=err ;; esac
			[[ $k == "${c#*:}" ]] || continue
			n=${Y_KEY[$i]} a=${Y_ARG[$i]} v=${Y_VAL[$i]} o=${Y_NOTE[$i]}
			xsplit "${Y_X[$i]}"
			case $k in
			tgt) js_row target "$n" provider "${X[0]}" profile "$a" state "$v" region "${X[1]:-}" login "${X[2]:-}" current? "${X[3]:-}" account "${X[4]:-}" note "$o" ;;
			inst) js_row name "$n" id "${X[0]}" state "$v" type "${X[2]:-}" zone "${X[3]:-}" region "${X[4]:-}" public "${X[5]:-}" private "${X[6]:-}" age_s# "${X[1]:-}" tags "${X[7]:-}" firewalls "${X[8]:-}" note "$o" ;;
			rule) js_row name "$n" id "${X[0]}" protocol "${X[2]:-}" ports "${X[3]:-}" from "${X[4]:-}" region "${X[5]:-}" action "${X[6]:-}" used_by "${X[9]:-}" flagged? "$([[ ${Y_CODE[$i]} == [ry] ]] && echo 1 || echo 0)" note "$o" ;;
			bucket) js_row name "$n" region "${X[2]:-}" state "$v" versioning "${X[4]:-}" encryption "${X[5]:-}" gb# "${X[6]:-}" age_s# "${X[1]:-}" note "$o" ;;
			vol) js_row name "$n" id "${X[0]}" state "$v" gb# "${X[2]:-}" zone "${X[3]:-}" type "${X[4]:-}" used_by "${X[5]:-}" encrypted "${X[6]:-}" age_s# "${X[1]:-}" note "$o" ;;
			snap) js_row name "$n" id "${X[0]}" state "$v" gb# "${X[2]:-}" region "${X[3]:-}" of "${X[4]:-}" age_s# "${X[1]:-}" note "$o" ;;
			cost) js_row name "$n" kind "${Y_KIND[$i]}" amount# "${X[0]}" currency "${X[2]:-}" note "$o" ;;
			who) js_row name "$n" value "$v" note "$o" ;;
			err) js_row name "$n" sheet "${HOOKS[Y_SH[i]]}" state "$v" note "$o" ;;
			esac
		done
	done
	js_close
	return "$rc"
}

print_plain() { # [target [sheet]]
	local i w l rc=0
	need_libs --list || return 1
	trap bg_cleanup EXIT
	list_read "$@" || rc=$?
	((rc == 2)) && return 2
	printf '\n  CLOUD %s\n' "$TOOLBOX_VERSION"
	rg_word
	if [[ -n $TG ]]; then
		printf '  target %s, %s' "$TG" "$RW"
		((PV_RGN && ! RALL)) && printf ' (the other regions were not read: @all reads them)'
		printf '\n'
	else printf '  no provider was asked: --list TARGET does, for example --list aws:default\n'; fi
	for ((SHEET = 0; SHEET < SHEETS; SHEET++)); do
		((RD[SHEET])) || continue
		[[ -n $TG && $SHEET == 0 ]] && continue
		printf '\n  %s (%s)\n' "${SHEET_FULL[$SHEET]}" "${CNT[$SHEET]}"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$SHEET" ]] || continue
			if [[ ${Y_KIND[$i]} == group ]]; then
				printf '  -- %s\n' "${Y_KEY[$i]}"
				continue
			fi
			row_cols "$i"
			l=""
			for w in ${ROWC[@]+"${ROWC[@]}"}; do l+="  ${w:--}"; done
			[[ -n ${Y_NOTE[$i]} && $l != *"${Y_NOTE[$i]}" ]] && l+="  (${Y_NOTE[$i]})"
			printf '  %-36s %-16s %-5s%s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]:--}" "$ROWA" "$l"
		done
	done
	printf '\n  Run ./cli.sh cloud in a terminal for the interactive UI.\n\n'
	return "$rc"
}

usage() { # the header comment of this file
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 3)) && continue
		[[ $l == "# ===="* ]] && break
		l=${l#\#}
		printf '%s\n' "${l#  }"
	done <"$SELF"
	if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
		cli_help
		printf '\n PROVIDER is one of: %s. INSTANCE is a name or an id.\n' "$PVS"
	fi
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'cloud: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'cloud: this tool needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		exit 1
	fi
	need_libs "the screen" || exit 1
	TUI_TITLE="CLOUD"
	TUI_DWG="CLD-034"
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
	pv_meta ""
	build_list
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	[[ -n ${_TUI_LIB_LOADED:-} ]] && pv_meta ""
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
		js=0 ar=()
		for a in "$@"; do
			case $a in --json) js=1 ;; -l | --list) ;; -*)
				printf 'cloud: unknown option "%s" (see --help)\n' "$a" >&2
				exit 2
				;;
			*) ar+=("$a") ;; esac
		done
		if ((js)); then print_json ${ar[@]+"${ar[@]}"}; else print_plain ${ar[@]+"${ar[@]}"}; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]] && need_libs "$1"; then
			act_cli cloud "$@"
			exit $?
		fi
		printf 'cloud: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
