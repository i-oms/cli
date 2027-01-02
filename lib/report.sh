#!/usr/bin/env bash
# ============================================================================
#  Shared library: the report of a whole machine, and what changed since
#
#  No UI. Used by cli.sh (`report`). Needs lib/util.sh. One table (RP_SPEC) says
#  which rows of which tool's `--list --json` are part of the description, and it
#  drives everything: the report file, the Markdown and HTML pages, the comparison.
#
#    rp_pick FILE…            the tools' JSON -> lines "id<FS>cell<FS>…" (FS = RP_FS)
#                             and "!<FS>id<FS>tool<FS>why" for what could not be read
#    rp_page md|html FILE     a report file as a document, on stdout
#    rp_diff OLD NEW          lines "+|-|~ <FS> id <FS> title <FS> name <FS> detail";
#                             "!" = a table that was not compared, and why, with
#                             "new" as the last field when only NEW lacks it
#
#  A report file is js_* output (lib/util.sh): the head, one table per id with the
#  columns of RP_SPEC, then "not_read". Snapshots are these files.
#
#  Bash 3.2-safe; awk without extensions.
# ============================================================================

if [[ -n ${_RP_LIB_LOADED:-} ]]; then return 0; fi
_RP_LIB_LOADED=1

RP_FS=$'\037'

# tool|table ("" = the values at the top)|id|title|columns. After a column:
#   *  part of the row's name: another value is another row
#   !  a change of it is reported
#   ~  the same, but not when one side is empty (only root sees it, or a server is down)
# A column without a mark is only shown. What moves by itself (load, sizes, PIDs,
# last runs) must stay without one.
RP_SPEC='system|identity|machine|Machine|name* value!
system|time|clock|Clock|name* value~
system|hardware|hardware|Hardware|name* value! note
system|kernel|kernel|Kernel values|name* value~
storage|mounts|volumes|Volumes|name* value note
storage|raid|raid|RAID|name* value! note
storage|lvm|lvm|LVM|name* value note
storage|shares|shares|Network shares|name* value! note
ports|listening|listeners|Listening ports|proto* port* addresses* process~ user~ container~ unit~ windows_service
firewall||firewall|Firewall|name* value!
firewall|rules|firewall_rules|Firewall rules|chain* action* direction* proto* ports* source* interface* comment*
services|services|services|Services started at boot|name* boot! description
cron|crontab_jobs|cron_jobs|Cron jobs of this account|schedule* command* state!
cron|system_jobs|system_jobs|System cron jobs|file* user* schedule* command* state!
cron|timers|timers|Timers|unit* scope* schedule! state!
cron|windows_tasks|tasks|Scheduled tasks|name* trigger! state!
users|users|users|Accounts|name* uid! state! sudo! groups! keys~
users|keys|login_keys|Login keys|user* fingerprint* type bits comment on!
users|sudo_rules|sudo_rules|Sudo rules|file* text*
nginx|servers|sites|Web sites|names* listen_on* file* targets! root! certificate! redirect! state!
nginx|upstreams|upstreams|Upstreams|name* state* servers!
proxy|sites|proxy_sites|Sites of Apache, Caddy, HAProxy, Traefik|proxy* name* listen* file* names! target! root! cert! redir! php! state!
proxy|backends|proxy_servers|Servers behind those proxies|proxy* name* addr~ weight
ssl|certificates|certificates|Certificates|name* domains! until engine! renewal!
docker|containers|containers|Containers|name* image! ports~ networks! mounts! project state
docker|compose|compose_projects|Compose projects|project* directory! running total
db|servers|databases|Databases|name* engine! version~ where! state
backup|jobs|backup_jobs|Backup jobs|id* type! source! destination! schedule! keep! last_result last_run
vpn|tunnels|vpn_tunnels|VPN tunnels|name* backend* addresses! port! up
vpn|peers|vpn_peers|VPN peers|tunnel* name* allowed! status
wsl|distros|distros|WSL distros|name* wsl! disk! state'

RP_TOOLS=" " # the tools RP_SPEC names
RP_IDS=""    # its tables: a report says which ones it was asked for
while IFS='|' read -r _rp _ _ri _; do
	[[ $RP_TOOLS == *" $_rp "* ]] || RP_TOOLS+="$_rp "
	RP_IDS+="${RP_IDS:+ }$_ri"
done <<<"$RP_SPEC"
unset _rp _ri

RP_AWK='
function rp_spec(   l, n, i, k, a, c) {
	n = split(ENVIRON["RP_SPEC"], l, "\n")
	for (i = 1; i <= n; i++) {
		split(l[i], a, "|")
		NID++; ID[NID] = a[3]; TOOL[a[3]] = a[1]; TITLE[a[3]] = a[4]; AT[a[1], a[2]] = a[3]
		NC[a[3]] = k = split(a[5], c, " ")
		for (; k > 0; k--) {
			MARK[a[3], k] = ""
			if (c[k] ~ /[*!~]$/) { MARK[a[3], k] = substr(c[k], length(c[k])); c[k] = substr(c[k], 1, length(c[k]) - 1) }
			COL[a[3], k] = c[k]
		}
	}
}
function label(s) { gsub(/_/, " ", s); return s }
BEGIN { FSX = ENVIRON["RP_FS"]; rp_spec() }
'

# What a row must be to count, and the columns the tools do not have by that name.
RP_PICK_AWK='
function lost(ids, why,   a, n, i) {
	n = split(ids, a, " ")
	for (i = 1; i <= n; i++) if (!(a[i] in gone)) { gone[a[i]] = 1; GL = GL "!" FSX a[i] FSX TOOL[a[i]] FSX (why == "" ? "could not be read" : why) "\n" }
}
function put(id,   k, s) {
	s = id
	for (k = 1; k <= NC[id]; k++) s = s FSX J[COL[id, k]]
	OUT[id, ++N[id]] = s
}
function top(t,   a, n, i, v) {
	if (t == "firewall") {
		if (J["needs_root"] == "true" || J["state"] == "unknown") lost("firewall firewall_rules", "needs root")
		n = split("backend state incoming outgoing", a, " ")
		for (i = 1; i <= n; i++) v[i] = J[a[i]]
		for (i = 1; i <= n; i++) { J["name"] = a[i]; J["value"] = v[i]; put("firewall") }
	}
	if (t == "ports" && J["backend"] == "none") lost("listeners", J["note"])
	if (t == "docker" && J["engine"] != "ok" && J["engine"] != "missing") lost("containers compose_projects", J["error"])
	if (t == "nginx" && J["state"] != "ok" && J["state"] != "missing") lost("sites upstreams", J["error"])
	if (t == "nginx" && J["not_read"] != "") lost("sites upstreams", "not readable: " J["not_read"])
	if (t == "users" && J["state"] != "ok") lost("users login_keys sudo_rules", J["error"])
	if (t == "users" && J["sudoers_read"] == "false") lost("sudo_rules", "no readable sudoers file")
	if (t == "cron" && J["crontab"] == "denied") lost("cron_jobs", J["message"])
	if (t == "services" && J["manager"] == "none") lost("services", J["note"])
	if (t == "backup" && J["error"] != "") lost("backup_jobs", J["error"])
	if (t == "vpn" && J["wireguard"] == "true" && J["access"] == "none") lost("vpn_tunnels vpn_peers", "needs root")
}
{ r = ut_row($0) }
r == 2 { top(UTT); next }
r == 1 && UTT == "proxy" {
	if (UTB == "proxies" && J["why"] ~ /only be read by root|not read here/) lost("proxy_sites proxy_servers", J["name"] ": " J["why"])
	if (UTB == "config" && J["proxy"] != "fpm" && J["note"] ~ /^not readable/) lost("proxy_sites proxy_servers", "not readable: " J["file"])
	if (UTB == "sites") J["state"] = J["state"] ~ /^(disabled|broken)$/ ? J["state"] : "enabled" # the rest is how Traefik feels now
	if (UTB == "backends" && J["proxy"] == "traefik" && J["role"] != "file") next # Docker hands out new addresses at every start
}
r == 1 && ((UTT, UTB) in AT) {
	id = AT[UTT, UTB]; n = J["name"]
	if (id == "machine" && (n == "Uptime" || n ~ /^Start /)) next
	if (id == "hardware" && J["value"] ~ /(°C|rpm)$/) next
	if (id == "raid" && J["value"] ~ /^(active|active-idle|write-pending|read-auto|check)$/) J["value"] = "clean" # each write flips it
	if (id == "system_jobs" && J["state"] == "noread") lost(id, J["file"] " needs root")
	if (id == "clock" && n != "Time zone" && n != "NTP service") next
	if ((id == "kernel" && n == "Loaded modules") || J["value"] ~ /^Linux(, macOS| only)$/) next
	# Ports a program was handed for the moment (DNS lookups), and mDNS, which
	# every browser joins. One without a program stays: WireGuard is in the kernel.
	if (id == "listeners" && J["proto"] == "udp" && (J["port"] + 0 > 32767 || J["port"] + 0 == 5353) && J["process"] != "") next
	if (id == "services") {
		if (J["boot"] == "" || J["boot"] ~ /^(-|disabled|manual|static|masked|indirect|generated|transient|no|off|unknown)/) next
		sub(/_[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]+$/, "", J["name"]) # Windows: a new number at every login
	}
	if (id == "users") gsub(/:[0-9]+/, "", J["sudo"]) # the line of the rule moves with every edit
	if (id == "timers" && J["unit"] ~ /^run-/) next
	if (id == "tasks" && J["system"] == "true") next
	if (id == "firewall_rules") {
		if (J["id"] ~ /f2b|fail2ban|crowdsec|DOCKER/) next # their own programs change these all the time
		J["chain"] = J["id"]; if (!sub(/[ #]+[0-9]+$/, "", J["chain"]) && J["chain"] ~ /^[0-9]+$/) J["chain"] = ""
		if (J["chain"] == J["comment"]) J["chain"] = ""
	}
	put(id)
}
END {
	for (i = 1; i <= NID; i++) for (k = 1; k <= N[ID[i]]; k++) print OUT[ID[i], k]
	printf "%s", GL
}'

RP_PAGE_AWK='
function md(s) { gsub(/[][\\|<>*_`]/, "\\\\&", s); return s }
function ht(s) { gsub(/&/, "\\&amp;", s); gsub(/</, "\\&lt;", s); gsub(/>/, "\\&gt;", s); gsub(/"/, "\\&quot;", s); return s }
function word(s) { return FMT == "md" ? md(s) : ht(s) }
{ r = ut_row($0) }
r == 2 { HOST = J["host"]; TAKEN = J["taken"]; USR = J["user"]; VER = J["toolbox"]; next }
r == 1 && UTB == "not_read" { WHY[J["id"]] = J["why"]; next }
r == 1 && (UTB in NC) {
	n = ++N[UTB]
	for (k = 1; k <= NC[UTB]; k++) { v = J[COL[UTB, k]]; if (v == "true") v = "yes"; if (v == "false") v = "no"; V[UTB, n, k] = v; if (v != "") SHOW[UTB, k] = 1 }
}
END {
	sum = "Taken " TAKEN " as " USR " with the CLI Toolbox " VER "."
	if (FMT == "md") print "# " md(HOST) "\n\n" md(sum)
	else {
		print "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">"
		print "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src '\''none'\''; style-src '\''unsafe-inline'\''\">"
		print "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>" ht(HOST) "</title>\n<style>"
		print "body{margin:0;padding:2rem;background:#0a2342;color:#eaf2ff;font:14px/1.5 ui-monospace,Consolas,Menlo,monospace}"
		print "h1{color:#ff7a59;margin:0}h2{color:#8fd3ff;margin:2.2rem 0 .6rem;font-size:1.05rem}p{color:#b9cce8}a{color:#8fd3ff}nav a{margin-right:1rem;white-space:nowrap}"
		print "div{overflow-x:auto}table{border-collapse:collapse}th,td{text-align:left;vertical-align:top;padding:.3rem 1rem .3rem 0;border-bottom:1px solid #14365f;overflow-wrap:anywhere;min-width:4rem}th{color:#b9cce8;font-weight:normal}.no{color:#ff9388}"
		print "@media print{body{background:#fff;color:#000;padding:0}h1,h2,p,th,a{color:#000}nav{display:none}td,th{border-color:#ccc}}"
		print "</style>\n</head>\n<body>\n<h1>" ht(HOST) "</h1>\n<p>" ht(sum) "</p>\n<nav>"
		for (i = 1; i <= NID; i++) if (N[ID[i]] || (ID[i] in WHY)) print "<a href=\"#" ID[i] "\">" ht(TITLE[ID[i]]) "</a>"
		print "</nav>"
	}
	for (i = 1; i <= NID; i++) {
		id = ID[i]
		if (!N[id] && !(id in WHY)) { none = none (none == "" ? "" : ", ") TITLE[id]; continue }
		if (FMT == "md") print "\n## " TITLE[id] "\n"; else print "<h2 id=\"" id "\">" ht(TITLE[id]) (N[id] > 9 ? " (" N[id] ")" : "") "</h2>"
		if (id in WHY) print (FMT == "md" ? "**Not complete:** " md(WHY[id]) "\n" : "<p class=\"no\">Not complete: " ht(WHY[id]) "</p>")
		if (!N[id]) continue
		h = ""; l = ""
		for (k = 1; k <= NC[id]; k++) if ((id, k) in SHOW) { h = h (FMT == "md" ? "| " label(COL[id, k]) " " : "<th>" label(COL[id, k]) "</th>"); l = l "| --- " }
		print (FMT == "md" ? h "|\n" l "|" : "<div><table>\n<tr>" h "</tr>")
		for (n = 1; n <= N[id]; n++) {
			h = ""
			for (k = 1; k <= NC[id]; k++) if ((id, k) in SHOW) h = h (FMT == "md" ? "| " word(V[id, n, k]) " " : "<td>" word(V[id, n, k]) "</td>")
			print (FMT == "md" ? h "|" : "<tr>" h "</tr>")
		}
		if (FMT != "md") print "</table></div>"
	}
	if (none != "") print (FMT == "md" ? "\n## Nothing found\n\n" : "<h2>Nothing found</h2>\n<p>") none "." (FMT == "md" ? "" : "</p>")
	if (FMT != "md") print "</body>\n</html>"
}'

RP_DIFF_AWK='
function skip(id, why, new) { if (!(id in SK)) { SK[id] = 1; print "!" FSX id FSX TITLE[id] FSX why FSX new } }
FNR == 1 { F++ }
{ r = ut_row($0) }
$0 != "" { LAST[F] = $0 }
r != 2 && UTB == "not_read" { FULL[F] = 1 }
r == 2 { WHO[F] = J["user"]; GOOD[F] = (UTT == "report" && J["version"] == 1); IDS[F] = J["tables"]; next }
r == 1 && UTB == "not_read" { MISS[F, J["id"]] = J["why"]; next }
r == 1 && (UTB in NC) {
	key = ""; det = ""
	for (k = 1; k <= NC[UTB]; k++) {
		v = J[COL[UTB, k]]; m = MARK[UTB, k]
		if (m == "*") { key = key FSX v; continue }
		if (m != "" && v != "") det = det (det == "" ? "" : " · ") label(COL[UTB, k]) " " v
	}
	CT[F, UTB]++; n = ++NR_[F]; BASE[F, n] = UTB key; DT[F, n] = det; TB[F, n] = UTB; KEY[F, n] = key
	for (k = 1; k <= NC[UTB]; k++) ROW[F, n, k] = J[COL[UTB, k]]
}
# Rows of one name are told apart by a number. Equal rows get the same number in
# both files whatever their order, so only a real change is a change.
function number(   f, n, c, b, k) {
	for (n = 1; n <= NR_[1]; n++) { b = BASE[1, n]; NO[1, n] = c = ++DUP[b]; FP[b, c] = DT[1, n] }
	for (n = 1; n <= NR_[2]; n++) {
		b = BASE[2, n]
		for (c = 1; c <= DUP[b]; c++) if (!((b, c) in USED) && FP[b, c] == DT[2, n]) { USED[b, c] = 1; NO[2, n] = c; break }
	}
	for (n = 1; n <= NR_[2]; n++) if (!((2, n) in NO)) {
		b = BASE[2, n]; c = 1
		while ((b, c) in USED) c++
		USED[b, c] = 1; NO[2, n] = c
	}
	for (f = 1; f <= 2; f++) for (n = 1; n <= NR_[f]; n++) {
		k = TB[f, n] FSX NO[f, n] KEY[f, n]
		if (f == 1) AK[++NA] = k; else BK[++NB] = k
		HAS[f, k] = 1; DET[k] = DT[f, n]
		for (c = 1; c <= NC[TB[f, n]]; c++) VAL[f, k, c] = ROW[f, n, c]
	}
}
function name(key,   a, n, i, s) {
	n = split(key, a, FSX); s = ""
	for (i = 3; i <= n; i++) if (a[i] != "" && !(a[i] == "any" && n > 6)) s = s (s == "" ? "" : " · ") a[i]
	return s
}
# A report of an older toolbox has no "tables" and was not asked for these two.
function knows(f, id) { return IDS[f] == "" ? id !~ /^proxy_/ : index(" " IDS[f] " ", " " id " ") }
function idof(key) { return substr(key, 1, index(key, FSX) - 1) }
function line(c, key, d,   id) { id = idof(key); if (!(id in SK)) OUTL[id] = OUTL[id] c FSX id FSX TITLE[id] FSX name(key) FSX d "\n" }
END {
	for (i = 1; i <= 2; i++) if (!GOOD[i] || !FULL[i] || LAST[i] !~ /^}\r?$/) exit 3 # not a report, or cut short
	number()
	for (i = 1; i <= NID; i++) {
		id = ID[i]
		if (CT[1, id] + CT[2, id] && (!knows(1, id) || !knows(2, id))) skip(id, "the " (knows(1, id) ? "second" : "first") " report is of a toolbox that did not read it", "")
		else if ((2, id) in MISS) skip(id, MISS[2, id], ((1, id) in MISS) ? "" : "new")
		else if ((1, id) in MISS) skip(id, "not read the first time: " MISS[1, id], "")
		else if (WHO[1] != WHO[2] && (id == "cron_jobs" || TOOL[id] == "users")) skip(id, "taken as " WHO[1] " and as " WHO[2], "")
	}
	for (i = 1; i <= NA; i++) if (!((2, AK[i]) in HAS)) line("-", AK[i], "")
	for (i = 1; i <= NB; i++) {
		key = BK[i]
		if (!((1, key) in HAS)) { line("+", key, DET[key]); continue }
		id = idof(key); d = ""
		for (k = 1; k <= NC[id]; k++) {
			m = MARK[id, k]; a = VAL[1, key, k]; b = VAL[2, key, k]
			if ((m != "!" && m != "~") || a "" == b "" || (m == "~" && (a == "" || b == ""))) continue
			d = d (d == "" ? "" : "; ") label(COL[id, k]) ": " (a == "" ? "(none)" : a) " → " (b == "" ? "(none)" : b)
		}
		if (d != "") line("~", key, d)
	}
	for (i = 1; i <= NID; i++) printf "%s", OUTL[ID[i]]
}'

rp_awk() { # program file… : RP_FMT for the pages
	local p=$1
	shift
	RP_SPEC=$RP_SPEC RP_FS=$RP_FS LC_ALL=C awk -v FMT="${RP_FMT:-}" "$UT_ROWS_AWK$RP_AWK$p" "$@"
}
rp_pick() { rp_awk "$RP_PICK_AWK" "$@"; }
rp_page() { RP_FMT=$1 rp_awk "$RP_PAGE_AWK" "$2"; }
rp_diff() { rp_awk "$RP_DIFF_AWK" "$1" "$2"; }

rp_cols() { # id -> RP_C, its columns without the marks
	local a b c d e
	RP_C=()
	while IFS='|' read -r a b c d e; do
		[[ $c == "$1" ]] || continue
		e=${e//[*!~]/}
		read -r -a RP_C <<<"$e"
	done <<<"$RP_SPEC"
}
