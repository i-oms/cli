#!/usr/bin/env bash
# ============================================================================
#  HOSTS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  The hosts file: entries, groups, profiles, backups and the DNS cache.
#  Sheets 01 entries  02 groups  03 profiles  04 system (file, DNS, backups)
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–4  a sheet
#         Enter  edit · expand a folded group · apply a profile · restore
#         i add (127.0.0.1 by default)  e edit the line  E edit the file
#         t on/off (entry or group)  d remove  m move to a group  x split
#         T resolve the name now  I import names into a group (file / URL)
#         p save the file as a profile  n rename a group  f fold a group
#         F flush the DNS cache  U restore a backup  v view / diff  r refresh  / find  ? help
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         -h / --help   this text
#  Env    HOSTS_FILE (the file to manage), HOSTS_BACKUPS, HOSTS_PROFILES
#  Needs  awk; sudo on Linux/macOS (an elevated Git Bash on Windows) to write
#         the system file. Every write is backed up first (newest 10 kept).
#  Config settings.conf, backups/ and profiles/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Hosts Manager needs bash."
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
BACKUP_DIR=${HOSTS_BACKUPS:-"${SCRIPT_DIR}/backups"}
PROFILE_DIR=${HOSTS_PROFILES:-"${SCRIPT_DIR}/profiles"}
BACKUP_KEEP=10
FOLD_AT=300                              # groups with more names than this fold into one row
SCAN_DIR="${TMPDIR:-/tmp}/hosts-scan.$$" # the scanner's array files

# Shared TUI runtime and the shared resolver helpers (lib/net.sh: DNS flush,
# resolution check, Windows elevation), both resolved from this script. A
# lone copy of this folder still prints its tables with --list.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 entries  1 groups  2 profiles  3 system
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
TUI_NAME="Hosts Manager"
SUBTITLE="entries, groups, profiles, DNS"
SHEET_FULL=(ENTRIES GROUPS PROFILES SYSTEM)
SHEET_ABBR=(ENTR GRPS PROF SYS)
SHEET_COUNTED=(1 1 1 0)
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

HF="" # the hosts file in use
LOADED=0
JOB="" # scan | probe | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 "")
EXPANDED=" " # big groups shown member by member (" name name ")

# What the scan found (scan_apply)
HF_STATE=pending # pending | ok | missing | unreadable
HF_BYTES=0 HF_W=0 HF_ADMIN=0 HF_SYS=0 HF_CK=""
T_LINES=0 T_NE=0 T_ON=0 T_CM=0 T_BL=0 T_BAD=0 T_NG=0 T_CR=0 T_BOM=0
NOW=0
FL_LABEL="" FL_ROOT=0
FL_CMDS=()
E_LN=() E_IP=() E_NM=() E_ON=() E_G=() E_NN=() E_POS=() E_FL=() E_OT=() E_FIRST=() E_CM=()
G_NAME=() G_S=() G_E=() G_N=() G_ON=() G_CF=() G_DUP=() G_FOLD=() G_KIND=()
G_TOP="" # the 8 largest groups (indices, largest first), once per scan
R_IDX=() R_NM=() R_ST=() R_DC=() R_AUX=() R_HAY=()
X_LN=() X_KIND=() X_TXT=()
M_IP=() M_NM=()
B_FILE=()
P_NAME=() P_AT=() P_N=() P_WHEN=() P_NOTE=() P_CUR=()
RES_NAME="" RES_VAL="" RES_VIA=""
RK="" RI=0 # row kind of the selection: e entry, g folded group, x problem line

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

RE_V4='^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'
RE_V6='^[0-9A-Fa-f:.]+$'
RE_NAME='^[A-Za-z0-9._-]+$'
RE_WORD='^[A-Za-z0-9._-]+$'

# --- Small helpers (tool-local: --list must work without the library) ---------
is_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
wcmd() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

hosts_default() { # -> HF, the hosts file of this system (HOSTS_FILE overrides)
	if [[ -n ${HOSTS_FILE:-} ]]; then
		HF=$HOSTS_FILE
	elif is_win; then
		local d=${SYSTEMROOT:-${SystemRoot:-C:\\Windows}} drv rest
		drv=${d%%:*}
		rest=${d#*:}
		rest=${rest//\\//}
		# lower-case the drive letter without a `tr` pipeline (no case
		# conversion expansion on bash 3.2)
		local up=ABCDEFGHIJKLMNOPQRSTUVWXYZ lo=abcdefghijklmnopqrstuvwxyz pre
		if [[ ${#drv} == 1 && $up == *"$drv"* ]]; then
			pre=${up%%"$drv"*}
			drv=${lo:${#pre}:1}
		fi
		HF="/$drv$rest/System32/drivers/etc/hosts"
	else
		HF=/etc/hosts
	fi
}

sys_defaults() { # -> DEFS, the entries this OS ships ("ip name,ip name")
	if is_win; then
		DEFS="" # Windows resolves localhost itself
	else
		case ${OSTYPE:-} in
		darwin*) DEFS="127.0.0.1 localhost,255.255.255.255 broadcasthost,::1 localhost" ;;
		*) DEFS="127.0.0.1 localhost,::1 localhost" ;;
		esac
	fi
}

count_h() { # n -> CH, short count: 950, 12k, 1.2M
	local n=$1
	if ((n < 1000)); then
		CH=$n
	elif ((n < 100000)); then
		CH="$((n / 1000)).$(((n % 1000) / 100))k"
		CH=${CH/.0k/k}
	elif ((n < 1000000)); then
		CH="$((n / 1000))k"
	else
		CH="$((n / 1000000)).$(((n % 1000000) / 100000))M"
	fi
}

age_h() { # seconds -> AGE, e.g. 5m, 3h, 2d
	local s=$1
	if ((s < 60)); then
		AGE="now"
	elif ((s < 3600)); then
		AGE="$((s / 60))m"
	elif ((s < 86400)); then
		AGE="$((s / 3600))h"
	else
		AGE="$((s / 86400))d"
	fi
}

bk_when() { # backup path -> BW, "2026-12-02 06:00:01" from hosts-20261202-060001
	local b=${1##*/}
	b=${b#hosts-}
	if [[ $b =~ ^[0-9]{8}-[0-9]{6} ]]; then
		BW="${b:0:4}-${b:4:2}-${b:6:2} ${b:9:2}:${b:11:2}:${b:13:2}"
		((${#b} > 15)) && BW+=" (${b:16})"
	else
		BW=$b
	fi
}

valid_ip() { # ip -> 0 for an IPv4 or IPv6 address
	local ip=$1 p t r
	if [[ $ip == *:* ]]; then
		t=${ip%%\%*}
		[[ $t =~ $RE_V6 ]] || return 1
		r=${t//::/}
		(((${#t} - ${#r}) / 2 <= 1)) || return 1
		return 0
	fi
	[[ $ip =~ $RE_V4 ]] || return 1
	local IFS=.
	for p in $ip; do ((10#$p <= 255)) || return 1; done
	return 0
}

valid_name() { # name -> 0 ok; VN_WHY says why not
	local n=$1
	VN_WHY=""
	case $n in *'*'*)
		VN_WHY="hosts files have no wildcards: list each name (or run a local DNS server such as dnsmasq)"
		return 1
		;;
	esac
	if ! [[ $n =~ $RE_NAME ]]; then
		VN_WHY="only letters, digits, dot, hyphen and underscore"
		return 1
	fi
	if ((${#n} > 253)); then
		VN_WHY="longer than 253 characters"
		return 1
	fi
	case $n in .* | *. | *..* | -*)
		VN_WHY="starts or ends with a dot or hyphen, or has an empty label"
		return 1
		;;
	esac
	return 0
}

# --- The scanner: one awk pass (POSIX awk; [ \t] instead of classes) ---------
# Output ('|' in a value becomes '!'):
#   T|lines|names|enabled|comments|blank|bad|groups|crlf lines|bom|shown entries
#   A|<array>|v1<US>v2…     whole arrays in one line each (US = \037), or
#                           "@file" holding that line; OT, CM and RAUX carry a
#                           "_" before each value (they may be empty):
#                           LN IP NM ON G NN POS FL OT FS CM
#                           for the shown entries, and RIDX RNM RST RDC RAUX
#                           RHAY = the ENTRIES rows, already in file order
#   G|#|name|start|end (0 = unclosed)|names|enabled|conflicts|dups|fold|kind
#   X|line|kind|text           (bad, unclosed, stray, dupgroup)
#   M|ip|name                  a default entry that is missing
# flag: ok | dup | conflict | badname. fold: 0 small, 1 folded, 2 expanded.
# kind: group (marked block) | run (a long stretch of ungrouped lines with one
# address, e.g. a pasted block list). A disabled entry starts with "#~".
# Arrays instead of a record per entry: bash reads 50k entries this way in a
# fraction of a second (one `read -ra` per array) instead of ~10 s.
read -r -d '' HF_AWK <<'AWK'
function isv4(s,  p, n, i) {
	n = split(s, p, ".")
	if (n != 4) return 0
	for (i = 1; i <= 4; i++) if (p[i] !~ /^[0-9]+$/ || length(p[i]) > 3 || p[i] + 0 > 255) return 0
	return 1
}
function isv6(s,  t, c) {
	t = s
	sub(/%[A-Za-z0-9._-]+$/, "", t)
	if (index(t, ":") == 0 || t !~ /^[0-9A-Fa-f:.]+$/) return 0
	c = t
	if (gsub(/::/, "", c) > 1) return 0
	return 1
}
function fam(ip) { return index(ip, ":") ? 6 : 4 }
function cl(s) { gsub(/\|/, "!", s); return s }
function prob(ln, kind, txt) { nx++; x_ln[nx] = ln; x_k[nx] = kind; x_t[nx] = substr(cl(txt), 1, 200) }
BEGIN { ne = 0; ng = 0; cur = 0; nx = 0; nen = 0; ncm = 0; nbl = 0; nbad = 0; ncr = 0; bom = 0 }
{
	t = $0
	if (sub(/\r$/, "", t)) ncr++
	if (NR == 1 && substr(t, 1, 3) == "\357\273\277") { t = substr(t, 4); bom = 1 }
	s = t
	sub(/^[ \t]+/, "", s)
	sub(/[ \t]+$/, "", s)
	if (s == "") { nbl++; next }
	if (s ~ /^#[ \t]*>>>[ \t]*group[ \t]/) {
		n = s
		sub(/^#[ \t]*>>>[ \t]*group[ \t]+/, "", n)
		if (cur) { prob(gs[cur], "unclosed", "group " gname[cur] " has no end marker before line " NR); cur = 0 }
		ng++; gname[ng] = n; gs[ng] = NR; ge[ng] = 0; gn[ng] = 0; gon[ng] = 0; cur = ng
		if (n in gseen) prob(NR, "dupgroup", "group " n " appears twice")
		gseen[n] = 1
		next
	}
	if (s ~ /^#[ \t]*<<<[ \t]*group[ \t]/) {
		n = s
		sub(/^#[ \t]*<<<[ \t]*group[ \t]+/, "", n)
		if (cur && n == gname[cur]) { ge[cur] = NR; cur = 0 }
		else prob(NR, "stray", "end marker of group " n " without its start")
		next
	}
	on = 1
	if (substr(s, 1, 2) == "#~") { on = 0; s = substr(s, 3); sub(/^[ \t]+/, "", s) }
	else if (substr(s, 1, 1) == "#") { ncm++; next }
	cm = ""
	p = index(s, "#")
	if (p) { cm = substr(s, p + 1); sub(/^[ \t]+/, "", cm); s = substr(s, 1, p - 1); sub(/[ \t]+$/, "", s) }
	nf = split(s, f, /[ \t]+/)
	if (nf < 2 || !(isv4(f[1]) || isv6(f[1]))) { nbad++; prob(NR, "bad", t); next }
	for (k = 2; k <= nf; k++) {
		ne++
		e_ln[ne] = NR; e_ip[ne] = f[1]; e_nm[ne] = f[k]; e_on[ne] = on; e_g[ne] = cur
		e_nn[ne] = nf - 1; e_pos[ne] = k - 1; e_cm[ne] = cm
		if (cur) { gn[cur]++; if (on) gon[cur]++ }
		if (on) {
			nen++
			key = tolower(f[k]) SUBSEP fam(f[1])
			if (!(key in first)) first[key] = NR
			kip = key SUBSEP f[1]
			cnt[kip]++
			if (cnt[kip] == 1) { nips[key]++; ipl[key] = ipl[key] (ipl[key] == "" ? "" : ",") f[1] }
			onp[tolower(f[k]) SUBSEP f[1]] = 1
		}
	}
}
function ch(n,  s) {
	if (n < 1000) return n ""
	if (n < 100000) { s = sprintf("%.1fk", n / 1000); sub(/\.0k$/, "k", s); return s }
	if (n < 1000000) return int(n / 1000) "k"
	return sprintf("%.1fM", n / 1000000)
}
function gcode(g) {
	if (!gend[g]) { GST = "unclosed"; return "r" }
	if (gn[g] == 0) { GST = "empty"; return "d" }
	if (gcf[g] > 0) { GST = (gon[g] == gn[g]) ? "on" : (gon[g] ? "mixed" : "off"); return "r" }
	if (gon[g] == gn[g]) { GST = "on"; return "g" }
	if (gon[g] == 0) { GST = "off"; return "d" }
	GST = "mixed"; return "y"
}
# One array per line: "A|name|_v1<US>_v2…" (the "_" keeps empty values).
function arr(tag, src, n, pre,  i, out) {
	if (DIR == "") {
		printf "A|%s|", tag
		for (i = 1; i <= n; i++) printf "%s%s%s", (i > 1 ? US : ""), pre, src[i]
		printf "\n"
		return
	}
	# Big arrays go to a file each: bash slurps a file with $(<f) in ms,
	# while `read` takes seconds per megabyte.
	out = DIR "/" tag
	printf "" > out
	for (i = 1; i <= n; i++) printf "%s%s%s", (i > 1 ? US : ""), pre, src[i] > out
	close(out)
	printf "A|%s|@%s\n", tag, out
}
END {
	US = "\037"
	if (cur) prob(gs[cur], "unclosed", "group " gname[cur] " has no end marker")
	for (g = 1; g <= ng; g++) { gend[g] = ge[g]; gkind[g] = "group" }
	# Flags: conflicts (same name, same family, other address), duplicates.
	for (i = 1; i <= ne; i++) {
		fl = "ok"; ot = ""; fs = 0
		if (e_nm[i] !~ /^[A-Za-z0-9._-]+$/ || length(e_nm[i]) > 253) fl = "badname"
		else if (e_on[i]) {
			key = tolower(e_nm[i]) SUBSEP fam(e_ip[i])
			if (nips[key] > 1) {
				fl = "conflict"; fs = first[key]
				m = split(ipl[key], a, ",")
				for (j = 1; j <= m; j++) if (a[j] != e_ip[i]) ot = ot (ot == "" ? "" : ",") a[j]
			} else if (cnt[key SUBSEP e_ip[i]] > 1) { fl = "dup"; fs = first[key] }
		}
		e_fl[i] = fl; e_ot[i] = ot; e_fs[i] = fs
		g = e_g[i]
		if (g && fl == "conflict") gcf[g]++
		if (g && fl == "dup") gdu[g]++
	}
	# Runs: long stretches of ungrouped entries with one address (a block
	# list pasted in without group markers) fold like big groups.
	nr = 0; open = 0
	for (i = 1; i <= ne; i++) {
		if (e_g[i]) { open = 0; continue }
		if (open && e_ip[i] == rip[nr]) { rn[nr]++; re[nr] = e_ln[i] }
		else { nr++; rip[nr] = e_ip[i]; rs[nr] = e_ln[i]; re[nr] = e_ln[i]; rn[nr] = 1; ron[nr] = 0; rcf[nr] = 0; rdu[nr] = 0; open = 1 }
		if (e_on[i]) ron[nr]++
		if (e_fl[i] == "conflict") rcf[nr]++
		if (e_fl[i] == "dup") rdu[nr]++
		e_r[i] = nr
	}
	ngt = ng
	for (r = 1; r <= nr; r++) {
		if (rn[r] <= FOLD) continue
		ngt++
		gname[ngt] = rip[r] " list"; gs[ngt] = rs[r]; gend[ngt] = re[r]; ge[ngt] = re[r]
		gn[ngt] = rn[r]; gon[ngt] = ron[r]; gcf[ngt] = rcf[r]; gdu[ngt] = rdu[r]; gkind[ngt] = "run"
		runof[r] = ngt
	}
	for (g = 1; g <= ngt; g++) {
		fold[g] = 0
		if (gn[g] > FOLD) {
			k = (gkind[g] == "run") ? "@" gs[g] : gname[g]
			fold[g] = index(EXP, " " k " ") ? 2 : 1
		}
	}
	# The entries the list shows (members of folded groups and runs stay here).
	no = 0
	for (i = 1; i <= ne; i++) {
		g = e_g[i]
		if (g && fold[g] == 1) continue
		if (!g && e_r[i] in runof && fold[runof[e_r[i]]] == 1) continue
		no++; o[no] = i
	}
	printf "T|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d\n", NR, ne, nen, ncm, nbl, nbad, ng, ncr, bom, no
	for (k = 1; k <= no; k++) { i = o[k]
		v_ln[k] = e_ln[i]; v_ip[k] = e_ip[i]; v_nm[k] = cl(e_nm[i]); v_on[k] = e_on[i]; v_g[k] = e_g[i] - 1
		v_nn[k] = e_nn[i]; v_pos[k] = e_pos[i]; v_fl[k] = e_fl[i]; v_ot[k] = e_ot[i]; v_fs[k] = e_fs[i]; v_cm[k] = cl(e_cm[i])
	}
	arr("LN", v_ln, no, ""); arr("IP", v_ip, no, ""); arr("NM", v_nm, no, ""); arr("ON", v_on, no, ""); arr("G", v_g, no, "")
	arr("NN", v_nn, no, ""); arr("POS", v_pos, no, ""); arr("FL", v_fl, no, ""); arr("OT", v_ot, no, "_"); arr("FS", v_fs, no, "")
	arr("CM", v_cm, no, "_")
	for (g = 1; g <= ngt; g++)
		printf "G|%d|%s|%d|%d|%d|%d|%d|%d|%d|%s\n", g, cl(gname[g]), gs[g], gend[g], gn[g], gon[g], gcf[g] + 0, gdu[g] + 0, fold[g], gkind[g]
	for (i = 1; i <= nx; i++) printf "X|%d|%s|%s\n", x_ln[i], x_k[i], x_t[i]
	# ENTRIES rows in file order: shown entries, folded groups/runs, problems.
	nrow = 0; k = 1; xi = 1
	for (g = 1; g <= ngt; g++) if (fold[g] == 1) { nfg++; fgl[nfg] = g }
	fi = 1
	while (k <= no || fi <= nfg || xi <= nx) {
		lk = (k <= no) ? v_ln[k] : 1e12
		lf = (fi <= nfg) ? gs[fgl[fi]] : 1e12
		lx = (xi <= nx) ? x_ln[xi] : 1e12
		nrow++
		if (lf <= lk && lf <= lx) {
			g = fgl[fi]; fi++
			c = gcode(g)
			r_idx[nrow] = no + g - 1; r_nm[nrow] = "[+] " cl(gname[g]); r_st[nrow] = ch(gn[g]) " names"; r_dc[nrow] = c
			r_aux[nrow] = gkind[g]; r_hay[nrow] = cl(gname[g]) " " gkind[g] " " GST
		} else if (lx <= lk) {
			r_idx[nrow] = no + ngt + xi - 1; r_nm[nrow] = x_t[xi]; r_st[nrow] = x_k[xi]; r_dc[nrow] = "r"
			r_aux[nrow] = "line"; r_hay[nrow] = x_t[xi] " " x_k[xi] " problem"; xi++
		} else {
			i = o[k]
			if (e_fl[i] == "conflict") { c = "r"; st = "conflict" }
			else if (e_fl[i] == "dup") { c = "y"; st = "duplicate" }
			else if (e_fl[i] == "badname") { c = "y"; st = "bad name" }
			else if (e_on[i]) { c = "g"; st = "on" } else { c = "d"; st = "off" }
			gnm = e_g[i] ? cl(gname[e_g[i]]) : ""
			r_idx[nrow] = k - 1; r_nm[nrow] = v_nm[k]; r_st[nrow] = e_ip[i]; r_dc[nrow] = c; r_aux[nrow] = gnm
			r_hay[nrow] = v_nm[k] " " e_ip[i] " " gnm " " v_cm[k] " " st
			k++
		}
	}
	arr("RIDX", r_idx, nrow, ""); arr("RNM", r_nm, nrow, ""); arr("RST", r_st, nrow, ""); arr("RDC", r_dc, nrow, "")
	arr("RAUX", r_aux, nrow, "_"); arr("RHAY", r_hay, nrow, "")
	m = split(DEF, d, ",")
	for (i = 1; i <= m; i++) {
		split(d[i], pr, " ")
		if (!((tolower(pr[2]) SUBSEP pr[1]) in onp)) printf "M|%s|%s\n", pr[1], pr[2]
	}
}
AWK

# Import: any hosts file or block list -> one unique lower-case name per line.
# Lines may be "ip name…" or a bare "name"; local names are skipped.
read -r -d '' IMPORT_AWK <<'AWK'
{
	sub(/\r$/, "")
	sub(/#.*/, "")
	gsub(/^[ \t]+|[ \t]+$/, "")
	if ($0 == "") next
	n = split($0, f, /[ \t]+/)
	st = (f[1] ~ /^[0-9.]+$/ || index(f[1], ":")) ? 2 : 1
	for (k = st; k <= n; k++) {
		h = tolower(f[k])
		if (h ~ /^(localhost|localhost\.localdomain|local|broadcasthost|ip6-.*|0\.0\.0\.0)$/) continue
		if (h !~ /^[a-z0-9._-]+$/ || h ~ /^[.-]/ || h ~ /[.-]$/) { bad++; continue }
		if (!(h in seen)) { seen[h] = 1; print h }
	}
}
END { if (bad) print bad > "/dev/stderr" }
AWK

scan_file() { # file [fold] [expanded] [array dir] -> the scanner's records
	local defs
	sys_defaults
	defs=$DEFS
	LC_ALL=C awk -v FOLD="${2:-$FOLD_AT}" -v EXP="${3:- }" -v DEF="$defs" -v DIR="${4:-}" "$HF_AWK" "$1"
}

is_sys_hosts() { # 0 when HF is the system file (Windows needs elevation for it)
	case $HF in */drivers/etc/hosts | /etc/hosts) return 0 ;; esac
	return 1
}

scan_job() {
	prog_total 3
	local st=ok ck="" bytes=0 w=0 adm=0 sys=0 f c dir
	[[ -n $HF ]] || hosts_default
	if [[ ! -e $HF ]]; then
		st=missing
	elif [[ ! -r $HF ]]; then
		st=unreadable
	else
		ck=$(cksum <"$HF" 2>/dev/null)
		bytes=${ck#* }
		bytes=${bytes%% *}
	fi
	is_sys_hosts && sys=1
	declare -F nt_is_admin >/dev/null && nt_is_admin && adm=1
	if is_win && ((sys)); then
		((adm)) && w=1
	elif [[ -e $HF ]]; then
		[[ -w $HF ]] && w=1
	else
		dir=${HF%/*}
		[[ -w ${dir:-/} ]] && w=1
	fi
	printf 'F|%s|%s|%s|%s|%s|%s|%s\n' "$HF" "$st" "$bytes" "$w" "$adm" "$sys" "$ck"
	printf 'N|%s\n' "${EPOCHSECONDS:-$(date +%s 2>/dev/null)}"
	if declare -F nt_flush_plan >/dev/null; then
		nt_flush_plan
		printf 'D|%s|%s\n' "$NT_FL_LABEL" "$NT_FL_ROOT"
		for c in ${NT_FL_CMDS[@]+"${NT_FL_CMDS[@]}"}; do printf 'Q|%s\n' "$c"; done
	else
		printf 'D|unknown (lib/net.sh missing)|0\n'
	fi
	for f in "$BACKUP_DIR"/hosts-*; do
		[[ -f $f ]] && printf 'B|%s\n' "$f"
	done
	prog_step
	if [[ -r $PROFILE_DIR/index.conf ]]; then
		local -a pf=()
		local line pn
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			pn=${line%%|*}
			[[ -n $pn && -f $PROFILE_DIR/$pn.hosts ]] || continue
			pf+=("$PROFILE_DIR/$pn.hosts")
			printf 'P|%s\n' "$line"
		done <"$PROFILE_DIR/index.conf"
		# One cksum for every profile: "current" when one equals the hosts file.
		if ((${#pf[@]})) && [[ -n $ck ]]; then
			local sum size path
			while read -r sum size path; do
				[[ "$sum $size" == "$ck" ]] && printf 'C|%s\n' "${path##*/}"
			done < <(cksum "${pf[@]}" 2>/dev/null)
		fi
	fi
	prog_step
	if [[ $st == ok ]]; then
		mkdir -p "$SCAN_DIR" 2>/dev/null || SCAN_DIR=""
		scan_file "$HF" "$FOLD_AT" "$EXPANDED" "$SCAN_DIR"
	fi
	prog_step
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
us_split() { # array-name text : split text on \037 into that array
	# Word splitting is ~25x faster than read -a; the name is one of ours.
	local IFS=$'\037'
	eval "$1=()"
	[[ -n $2 ]] || return 0
	set -f
	eval "$1=(\$2)"
	set +f
}

scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k v line got=0 cur=" "
	E_LN=() E_IP=() E_NM=() E_ON=() E_G=() E_NN=() E_POS=() E_FL=() E_OT=() E_FIRST=() E_CM=()
	R_IDX=() R_NM=() R_ST=() R_DC=() R_AUX=() R_HAY=()
	G_NAME=() G_S=() G_E=() G_N=() G_ON=() G_CF=() G_DUP=() G_FOLD=() G_KIND=()
	X_LN=() X_KIND=() X_TXT=() M_IP=() M_NM=() B_FILE=() FL_CMDS=()
	P_NAME=() P_AT=() P_N=() P_WHEN=() P_NOTE=() P_CUR=()
	T_LINES=0 T_NE=0 T_ON=0 T_CM=0 T_BL=0 T_BAD=0 T_NG=0 T_CR=0 T_BOM=0
	while IFS= read -r line; do
		tag=${line%%|*}
		if [[ $tag == A ]]; then
			line=${line#A|}
			a=${line%%|*}
			line=${line#*|}
			if [[ $line == @* ]]; then
				line=$(<"${line#@}")
			fi
			case $a in
			LN) v=E_LN ;; IP) v=E_IP ;; NM) v=E_NM ;; ON) v=E_ON ;; G) v=E_G ;;
			NN) v=E_NN ;; POS) v=E_POS ;; FL) v=E_FL ;; OT) v=E_OT ;; FS) v=E_FIRST ;;
			CM) v=E_CM ;; RIDX) v=R_IDX ;; RNM) v=R_NM ;; RST) v=R_ST ;; RDC) v=R_DC ;;
			RAUX) v=R_AUX ;; RHAY) v=R_HAY ;;
			*) continue ;;
			esac
			us_split "$v" "$line"
			case $a in
			OT) E_OT=(${E_OT[@]+"${E_OT[@]#_}"}) ;;
			CM) E_CM=(${E_CM[@]+"${E_CM[@]#_}"}) ;;
			RAUX) R_AUX=(${R_AUX[@]+"${R_AUX[@]#_}"}) ;;
			esac
			continue
		fi
		IFS='|' read -r tag a b c d e f g h i j k <<<"$line"
		case $tag in
		G)
			G_NAME+=("$b")
			G_S+=("$c")
			G_E+=("$d")
			G_N+=("$e")
			G_ON+=("$f")
			G_CF+=("$g")
			G_DUP+=("$h")
			G_FOLD+=("$i")
			G_KIND+=("$j")
			;;
		X)
			X_LN+=("$a")
			X_KIND+=("$b")
			X_TXT+=("$c")
			;;
		M)
			M_IP+=("$a")
			M_NM+=("$b")
			;;
		T) T_LINES=$a T_NE=$b T_ON=$c T_CM=$d T_BL=$e T_BAD=$f T_NG=$g T_CR=$h T_BOM=$i ;;
		F)
			HF=$a HF_STATE=$b HF_BYTES=${c:-0} HF_W=$d HF_ADMIN=$e HF_SYS=$f HF_CK=$g
			got=1
			;;
		N) NOW=${a:-0} ;;
		D) FL_LABEL=$a FL_ROOT=${b:-0} ;;
		Q) FL_CMDS+=("$a") ;;
		B) B_FILE=("$a" ${B_FILE[@]+"${B_FILE[@]}"}) ;; # newest first
		P)
			P_NAME+=("$a")
			P_AT+=("${b:-0}")
			P_N+=("${c:-0}")
			P_WHEN+=("$d")
			P_NOTE+=("$e")
			;;
		C) cur+="$a " ;;
		esac
	done
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		case $cur in *" ${P_NAME[$i]}.hosts "*) P_CUR+=(1) ;; *) P_CUR+=(0) ;; esac
	done
	hs_rank_groups
	((got)) || return 1
	return 0
}

hs_rank_groups() { # -> G_TOP, the panes' "groups by size" bars (once per scan)
	# A selection pass per place, no sort; runs are not groups.
	local n i bi bv
	G_TOP=""
	for ((n = 0; n < 8; n++)); do
		bi=-1 bv=0
		for ((i = 0; i < ${#G_NAME[@]}; i++)); do
			[[ ${G_KIND[$i]} == group ]] && ((G_N[i] > bv)) || continue
			[[ " $G_TOP " == *" $i "* ]] && continue
			bi=$i bv=${G_N[$i]}
		done
		((bi < 0)) && break
		G_TOP+="${G_TOP:+ }$bi"
	done
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading the hosts file…"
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

probe_job() { # name : resolve through the system resolver
	if nt_resolve "$1"; then
		printf 'R|%s|%s|%s\n' "$1" "$NT_RES" "$NT_VIA"
	else
		printf 'R|%s||%s\n' "$1" "$NT_VIA"
	fi
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j tag a b c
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
			toast "could not read the hosts file — press r to retry" "$RE"
		fi
		;;
	probe)
		((rc == 0)) || return 0
		IFS='|' read -r tag a b c <"$BG_OUT"
		RES_NAME=$a RES_VAL=$b RES_VIA=$c
		if [[ -z $b ]]; then
			toast "$a does not resolve (${c:-no resolver})" "$RE"
		else
			toast "$a → $b" "$GR"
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
entry_code() { # entry index -> EC (dot code) and EST (state word)
	local i=$1
	if ((E_ON[i])); then
		EC=g EST=on
	else
		EC=d EST=off
	fi
	case ${E_FL[$i]} in
	conflict) EC=r EST=conflict ;;
	dup) EC=y EST=duplicate ;;
	badname) EC=y EST="bad name" ;;
	esac
}

group_code() { # group index -> GC / GST
	local i=$1
	if ((G_E[i] == 0)); then
		GC=r GST=unclosed
	elif ((G_N[i] == 0)); then
		GC=d GST=empty
	elif ((G_ON[i] == G_N[i])); then
		GC=g GST=on
	elif ((G_ON[i] == 0)); then
		GC=d GST=off
	else
		GC=y GST=mixed
	fi
	((G_CF[i] > 0)) && GC=r
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(NAME ADDRESS GROUP STATE:9 COMMENT:28 LINE:6:r) ;;
	1) COLH=(GROUP STATE NAMES LINES:13) ;;
	2) COLH=(PROFILE NAMES SAVED NOTE:40) ;;
	3) COLH=(ITEM STATE "") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 GI=$1 RK RI EC EST GC GST
	case $SHEET in
	0)
		row_kind
		case $RK in
		e)
			entry_code "$RI"
			ROWC=("$EST" "${E_CM[RI]}" "${E_LN[RI]}")
			;;
		g)
			group_code "$RI"
			ROWC=("$GST" "" "${G_S[RI]}")
			;;
		x) ROWC=("" "" "${X_LN[RI]}") ;;
		esac
		;;
	1) ((G_E[i])) && ROWC=("${G_S[i]}–${G_E[i]}") ;;
	2) ROWC=("${P_NOTE[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nocase=0 ne=${#E_LN[@]} ng=${#G_NAME[@]} nx=${#X_LN[@]} st
	CNT=("$T_NE" "$T_NG" "${#P_NAME[@]}" "")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if ((LOADED)); then
		case $SHEET in
		0) [[ $HF_STATE == ok ]] && rows_entries ;;
		1)
			for ((i = 0; i < ng; i++)); do
				[[ ${G_KIND[$i]} == group ]] || continue
				group_code "$i"
				count_h "${G_N[$i]}"
				add_row "$i" "${G_NAME[$i]}" "$GST" "$GC" "$CH" "${G_NAME[$i]} $GST"
			done
			;;
		2)
			for ((i = 0; i < ${#P_NAME[@]}; i++)); do
				age_h $((NOW - P_AT[i]))
				st="${P_N[$i]} names"
				((P_N[i] == 1)) && st="1 name"
				if ((P_CUR[i])); then
					add_row "$i" "${P_NAME[$i]}" "$st" g "$AGE" "${P_NAME[$i]} ${P_NOTE[$i]} current"
				else
					add_row "$i" "${P_NAME[$i]}" "$st" d "$AGE" "${P_NAME[$i]} ${P_NOTE[$i]}"
				fi
			done
			;;
		3) rows_system ;;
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

rows_entries() { # the rows the scanner built (file order), filtered by the search
	local i n=${#R_IDX[@]}
	if [[ -z $QUERY ]]; then
		F_IDX=(${R_IDX[@]+"${R_IDX[@]}"})
		F_NAME=(${R_NM[@]+"${R_NM[@]}"})
		F_ST=(${R_ST[@]+"${R_ST[@]}"})
		F_DC=(${R_DC[@]+"${R_DC[@]}"})
		F_AUX=(${R_AUX[@]+"${R_AUX[@]}"})
		return 0
	fi
	# Inline (no add_row per row): this loop may see 50k rows per keystroke.
	for ((i = 0; i < n; i++)); do
		[[ ${R_HAY[i]} == *"$QUERY"* ]] || continue
		F_IDX+=("${R_IDX[i]}")
		F_NAME+=("${R_NM[i]}")
		F_ST+=("${R_ST[i]}")
		F_DC+=("${R_DC[i]}")
		F_AUX+=("${R_AUX[i]}")
	done
}

rows_system() {
	local st code n=${#M_IP[@]} i
	case $HF_STATE in
	ok)
		if ((HF_W)); then
			st=writable code=g
		elif [[ -n $SUDO ]] && ! is_win; then
			st="via sudo" code=g
		elif is_win && ((HF_SYS)); then
			st="needs admin" code=y
		else
			st=read-only code=y
		fi
		;;
	*) st=$HF_STATE code=r ;;
	esac
	((T_BAD > 0)) && code=y
	add_row 0 "Hosts file" "$st" "$code" "" "hosts file $HF"
	if ((${#FL_CMDS[@]})); then
		add_row 1 "DNS cache" "flushable" g "" "dns cache flush $FL_LABEL"
	else
		add_row 1 "DNS cache" "none" d "" "dns cache flush $FL_LABEL"
	fi
	if [[ -z $DEFS ]]; then
		add_row 2 "Default entries" "n/a" d "" "default entries localhost"
	elif ((n == 0)); then
		add_row 2 "Default entries" "ok" g "" "default entries localhost"
	else
		add_row 2 "Default entries" "$n missing" y "" "default entries localhost missing"
	fi
	for ((i = 0; i < ${#B_FILE[@]}; i++)); do
		bk_when "${B_FILE[$i]}"
		add_row $((3 + i)) "backup ${BW}" "saved" d "" "backup ${BW}"
	done
}

row_kind() { # GI (sheet 0) -> RK e|g|x and RI (index into that kind's arrays)
	local ne=${#E_LN[@]} ng=${#G_NAME[@]}
	if ((GI < ne)); then
		RK=e RI=$GI
	elif ((GI < ne + ng)); then
		RK=g RI=$((GI - ne))
	else
		RK=x RI=$((GI - ne - ng))
	fi
}

# --- Details ------------------------------------------------------------------
det_entry() {
	local i=$1 names="" k gname="" ln=${E_LN[$1]}
	entry_code "$i"
	det_head "${E_NM[$i]}"
	det_state "$EC" "$EST"
	det_field address "${E_IP[$i]}"
	if ((E_NN[i] > 1)); then
		# Names of one line are consecutive in the arrays.
		for ((k = i - E_POS[i] + 1; k < i - E_POS[i] + 1 + E_NN[i] && k < ${#E_LN[@]}; k++)); do
			((k >= 0)) && names+="${E_NM[$k]} "
		done
		det_list "line has" "${names% }" " "
	fi
	((E_G[i] >= 0)) && gname=${G_NAME[${E_G[$i]}]}
	det_field group "${gname:-—}"
	det_field line "$ln"
	[[ -n ${E_CM[$i]} ]] && det_field comment "${E_CM[$i]}"
	case ${E_FL[$i]} in
	conflict)
		det_field also "${E_OT[$i]//,/, }"
		if ((E_FIRST[i] == ln)); then
			DL+=("${YE}conflict — this line wins (first match)${R}")
		else
			DL+=("${RE}conflict — line ${E_FIRST[$i]} wins (first match)${R}")
		fi
		;;
	dup) DL+=("${YE}duplicate — the same address is on line ${E_FIRST[$i]}${R}") ;;
	badname) dl_wrap "$YE" "Not a valid host name: it can never match. Hosts files have no wildcards." ;;
	esac
	if [[ $RES_NAME == "${E_NM[$i]}" ]]; then
		if [[ -z $RES_VAL ]]; then
			det_field resolves "no (${RES_VIA})"
		elif [[ " $RES_VAL " == *" ${E_IP[$i]} "* ]]; then
			det_field resolves "$RES_VAL ✔"
		else
			det_field resolves "$RES_VAL (not this line)"
		fi
	fi
	cta_mark
	dl_cta "$EC" "$EST" "edit"
	if ((E_ON[i])); then
		dl_keys "t|off" "d|remove" "m|group" "T|resolve" "x|split" "F|flush DNS"
	else
		dl_keys "t|on" "d|remove" "m|group" "x|split"
	fi
}

hs_onoff() { # on total : the names as an on/off stack (all one way: one row)
	if (($1 > 0 && $1 < $2)); then
		count_h "$1"
		local a=$CH
		count_h $(($2 - $1))
		det_stack names "on|$1|g|$a" "off|$(($2 - $1))|d|$CH"
	else
		count_h "$2"
		if (($1 > 0)); then det_field names "$CH (all on)"; else det_field names "$CH (all off)"; fi
	fi
}

hs_groupbars() { # [selected group] : the largest groups as bars, the selection in the accent
	local me=${1:--1} x on=0
	local -a bars=()
	for x in $G_TOP; do
		count_h "${G_N[$x]}"
		if ((x == me)); then
			bars+=("${G_NAME[$x]}|${G_N[$x]}|$CH|a")
			on=1
		else
			bars+=("${G_NAME[$x]}|${G_N[$x]}|$CH")
		fi
	done
	if ((me >= 0 && ! on)); then
		count_h "${G_N[$me]}"
		bars+=("${G_NAME[$me]}|${G_N[$me]}|$CH|a")
	fi
	((${#bars[@]} > 1)) || return 0
	det_sub "groups by size"
	det_bars 0 "${bars[@]}"
}

hs_members() { # group : its entries, from the first line of the block
	# E_* is in file order, so a binary search finds the block's first
	# entry and the walk stops after DET_LIST_MAX (fork-free, any size).
	local g=$1 lo=0 hi=${#E_LN[@]} mid k n=0 more=0 lst="" us=$'\037'
	while ((lo < hi)); do
		mid=$(((lo + hi) / 2))
		if ((E_LN[mid] < G_S[g])); then lo=$((mid + 1)); else hi=$mid; fi
	done
	for ((k = lo; k < ${#E_LN[@]}; k++)); do
		((G_E[g] > 0 && E_LN[k] > G_E[g])) && break
		((E_G[k] == g)) || continue
		if ((n < DET_LIST_MAX)); then
			if ((E_ON[k])); then lst+="${E_IP[$k]} ${E_NM[$k]}$us"; else lst+="${E_IP[$k]} ${E_NM[$k]} (off)$us"; fi
		else
			more=$((more + 1))
		fi
		n=$((n + 1))
	done
	((n)) || return 0
	det_sub "entries"
	det_list "" "$lst" "$us"
	((more)) && det_field "" "(+$more more)"
	return 0
}

det_folded() {
	local g=$1
	group_code "$g"
	det_head "${G_NAME[$g]}"
	det_state "$GC" "$GST"
	hs_onoff "${G_ON[$g]}" "${G_N[$g]}"
	det_field lines "${G_S[$g]}–${G_E[$g]}"
	((G_CF[g] > 0)) && det_field conflict "${G_CF[$g]} names"
	((G_DUP[g] > 0)) && det_field dups "${G_DUP[$g]} names"
	DL+=("")
	if [[ ${G_KIND[$g]} == run ]]; then
		dl_wrap "$TX" "${G_N[$g]} ungrouped lines in a row point at ${G_NAME[$g]% list} (a pasted block list), folded into one row. I with a group name puts a list in a group you can switch as a whole."
	else
		dl_wrap "$TX" "A big group is folded into one row so the list stays fast. Enter lists every name; search then covers them too."
	fi
	cta_mark
	dl_cta "$GC" "$GST" "expand"
	if [[ ${G_KIND[$g]} == run ]]; then
		dl_keys "t|all on/off" "d|remove the lines"
	else
		dl_keys "t|all on/off" "d|remove group" "I|re-import"
	fi
}

det_problem() {
	local k=$1 why
	case ${X_KIND[$k]} in
	bad) why="Not an IP address followed by host names: the system skips this line." ;;
	unclosed) why="A group start marker without its end marker. Fix it with E (edit the file)." ;;
	stray) why="A group end marker without its start. Fix it with E or remove it with d." ;;
	dupgroup) why="Two groups share this name; group actions would pick the wrong one. Rename one (E)." ;;
	*) why="" ;;
	esac
	det_head "line ${X_LN[$k]}"
	det_state r "${X_KIND[$k]}"
	det_field text "${X_TXT[$k]}"
	DL+=("")
	dl_wrap "$TX" "$why"
	cta_mark
	dl_cta r "${X_KIND[$k]}" "fix the line"
	dl_keys "d|remove the line" "E|edit the file"
}

det_group() {
	local g=$1
	group_code "$g"
	det_head "${G_NAME[$g]}"
	det_state "$GC" "$GST"
	hs_onoff "${G_ON[$g]}" "${G_N[$g]}"
	if ((G_E[g])); then det_field lines "${G_S[$g]}–${G_E[$g]}"; else det_field lines "${G_S[$g]}– (no end marker)"; fi
	((G_CF[g] > 0)) && det_field conflict "${G_CF[$g]} names"
	((G_DUP[g] > 0)) && det_field dups "${G_DUP[$g]} names"
	case ${G_FOLD[$g]} in
	1) det_field view "folded (f unfolds)" ;;
	2) det_field view "expanded (f folds)" ;;
	esac
	((G_FOLD[g] == 1)) || hs_members "$g"
	hs_groupbars "$g"
	cta_mark
	dl_cta "$GC" "$GST" "show its entries"
	dl_keys "t|all on/off" "n|rename" "d|delete" "I|import into it"
}

det_profile() {
	local i=$1 code=d st=saved
	((P_CUR[i])) && code=g st="matches the hosts file"
	det_head "${P_NAME[$i]}"
	det_state "$code" "$st"
	det_field saved "${P_WHEN[$i]:-?}"
	det_field names "${P_N[$i]}"
	[[ -n ${P_NOTE[$i]} ]] && det_field note "${P_NOTE[$i]}"
	det_field file "$PROFILE_DIR/${P_NAME[$i]}.hosts"
	if ((${#P_NAME[@]} > 1)); then
		# Names per saved profile, this one in the accent (profiles are few).
		local k
		local -a bars=()
		for ((k = 0; k < ${#P_NAME[@]}; k++)); do
			count_h "${P_N[$k]}"
			if ((k == i)); then bars+=("${P_NAME[$k]}|${P_N[$k]}|$CH|a"); else bars+=("${P_NAME[$k]}|${P_N[$k]}|$CH"); fi
		done
		det_sub "names per profile"
		det_bars 0 "${bars[@]}"
	fi
	cta_mark
	dl_cta "$code" "$st" "apply (diff first)"
	dl_keys "v|diff" "d|delete" "p|save another"
}

det_system() {
	local r=$1 i c
	case $r in
	0)
		det_head "Hosts file"
		case $HF_STATE in
		ok) det_state g "readable" ;;
		*) det_state r "$HF_STATE" ;;
		esac
		det_field path "$HF"
		if [[ $HF_STATE == ok ]]; then
			det_field size "$HF_BYTES bytes · $T_LINES lines"
			det_field groups "$T_NG"
			hs_onoff "$T_ON" "$T_NE"
			c=LF
			((T_CR * 2 > T_LINES)) && c=CRLF
			((T_BOM)) && c+=" + BOM"
			det_field endings "$c (kept on write)"
			((T_BAD > 0)) && det_field problems "$T_BAD bad lines"
		fi
		if ((HF_W)); then
			det_field write "directly"
		elif is_win && ((HF_SYS)); then
			det_field write "needs an elevated Git Bash"
		elif [[ -n $SUDO ]]; then
			det_field write "through sudo"
		else
			det_field write "no (read-only)"
		fi
		det_field backups "$BACKUP_DIR (${#B_FILE[@]})"
		[[ $HF_STATE == ok ]] && hs_groupbars
		cta_mark
		dl_cta g "$HF_STATE" "view"
		dl_keys "E|edit the file" "p|save as profile" "F|flush DNS"
		;;
	1)
		det_head "DNS cache"
		if ((${#FL_CMDS[@]})); then
			det_state g "$FL_LABEL"
			for c in "${FL_CMDS[@]}"; do det_field run "$c"; done
			if ((FL_ROOT)) && is_win; then
				det_field needs "an elevated shell"
			elif ((FL_ROOT)); then
				det_field needs "root (sudo)"
			fi
			DL+=("")
			dl_wrap "$TX" "Flush after a change so programs stop using cached answers. Browsers keep their own cache too."
			cta_mark
			dl_cta g "$FL_LABEL" "flush now"
		else
			det_state d "${FL_LABEL:-none}"
			DL+=("")
			dl_wrap "$TX" "No local DNS cache was found: lookups read the hosts file directly, so changes apply at once."
			cta_mark
			dl_cta d "nothing to flush" "check again"
		fi
		;;
	2)
		det_head "Default entries"
		if [[ -z $DEFS ]]; then
			det_state d "not needed"
			dl_wrap "$TX" "Windows resolves localhost itself; its hosts file ships with comments only."
			cta_mark
			dl_cta d "n/a" "view the file"
		elif ((${#M_IP[@]} == 0)); then
			det_state g "all present"
			det_list expected "${DEFS//,/  ·  }" "·"
			cta_mark
			dl_cta g "ok" "view the file"
		else
			det_state y "${#M_IP[@]} missing"
			for ((i = 0; i < ${#M_IP[@]}; i++)); do det_field missing "${M_IP[$i]} ${M_NM[$i]}"; done
			dl_wrap "$TX" "Without them some programs cannot reach localhost."
			cta_mark
			dl_cta y "missing" "add them"
		fi
		;;
	*)
		i=$((r - 3))
		bk_when "${B_FILE[$i]}"
		det_head "backup"
		det_state d "saved $BW"
		det_field file "${B_FILE[$i]}"
		DL+=("")
		dl_wrap "$TX" "Restoring shows the difference first and backs up the current file before writing."
		cta_mark
		dl_cta d "backup" "restore"
		dl_keys "U|restore" "v|diff" "d|delete"
		;;
	esac
}

det_none() {
	case $HF_STATE in
	pending) DL+=("${DI}reading the hosts file…${R}") ;;
	missing | unreadable)
		DL+=("${RE}${HF} is ${HF_STATE}${R}")
		DL+=("")
		dl_wrap "$TX" "Set HOSTS_FILE to manage another file, or press i to create it."
		;;
	*)
		if [[ -n $QUERY ]]; then
			DL+=("${DI}nothing matches “${QUERY}”${R}")
			DL+=("")
			DL+=("${TX}Press${R} ${B}Esc${R} ${TX}to clear the search.${R}")
			return
		fi
		case $SHEET in
		0)
			DL+=("${DI}no entries${R}")
			DL+=("")
			dl_keys "i|add an entry" "I|import a list"
			;;
		1)
			DL+=("${DI}no groups${R}")
			DL+=("")
			dl_wrap "$TX" "Groups are marked blocks (# >>> group name). Make one with i, or move entries into one with m."
			;;
		2)
			DL+=("${DI}no profiles${R}")
			DL+=("")
			dl_wrap "$TX" "A profile is a saved copy of the whole file (say dev, staging). p saves one; Enter on it switches back."
			;;
		esac
		;;
	esac
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_none
		return
	fi
	case $SHEET in
	0)
		row_kind
		case $RK in
		e) det_entry "$RI" ;;
		g) det_folded "$RI" ;;
		x) det_problem "$RI" ;;
		esac
		;;
	1) det_group "$GI" ;;
	2) det_profile "$GI" ;;
	3) det_system "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	if ! sel_gi; then
		case $SHEET in
		0) PRIM="add entry" ;;
		2) PRIM="save profile" ;;
		esac
		return
	fi
	case $SHEET in
	0)
		row_kind
		case $RK in e) PRIM=edit ;; g) PRIM=expand ;; x) PRIM="fix line" ;; esac
		;;
	1) PRIM="show entries" ;;
	2) PRIM="apply" ;;
	3)
		case $GI in
		0) PRIM=view ;;
		1) PRIM=flush ;;
		2) if ((${#M_IP[@]})); then PRIM="add missing"; else PRIM=view; fi ;;
		*) PRIM=restore ;;
		esac
		;;
	esac
}

sheet_keys() {
	case $SHEET in
	0) KK=("t|on/off" "i|add" "d|remove" "m|group" "E|edit file" "T|resolve" "F|flush DNS" "I|import" "p|profile" "x|split" "v|view") ;;
	1) KK=("t|on/off" "i|new group" "d|delete" "n|rename" "I|import" "f|fold" "F|flush DNS") ;;
	2) KK=("p|save" "v|diff" "d|delete" "F|flush DNS") ;;
	3) KK=("F|flush DNS" "E|edit file" "v|view" "U|restore" "d|delete backup") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} on  ${R}${DI}○ off  ${R}${YE}●${R}${DI} duplicate  ${R}${RE}●${R}${DI} conflict${R}"
		ST_P="  ● on  ○ off  ● duplicate  ● conflict"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} all on  ${R}${YE}●${R}${DI} mixed  ${R}${DI}○ off  ${R}${RE}●${R}${DI} conflict${R}"
		ST_P="  ● all on  ● mixed  ○ off  ● conflict"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} matches the hosts file  ${R}${DI}○ saved${R}"
		ST_P="  ● matches the hosts file  ○ saved"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} problem${R}"
		ST_P="  ● ok  ● attention  ● problem"
		;;
	esac
}

sheet_counts() {
	case $SHEET in
	0)
		CNP="${T_NE} names  ·  ${T_ON} on"
		(((T_BAD + ${#X_LN[@]}) > 0)) && CNP+="  ·  ${#X_LN[@]} problems"
		;;
	1) CNP="${T_NG} groups" ;;
	2) CNP="${#P_NAME[@]} profiles" ;;
	*) CNP="${#B_FILE[@]} backups" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local w="read-only" c=$YE
	case $HF_STATE in
	pending)
		H2P="hosts …"
		H2="${DI}${H2P}${R}"
		return
		;;
	ok)
		if ((HF_W)); then
			w=writable c=$GR
		elif [[ -n $SUDO ]] && ! is_win; then
			w="sudo" c=$GR
		elif is_win && ((HF_SYS)); then
			w="needs admin"
		fi
		;;
	*) w=$HF_STATE c=$RE ;;
	esac
	H2P="$HF  ·  $w"
	((${#H2P} > ${1:-80} / 2)) && H2P="hosts  ·  $w"
	H2="${DI}${H2P%"$w"}${R}${c}${w}${R}"
}

empty_msg() {
	case $HF_STATE in
	pending) EMSG="reading the hosts file…" ;;
	missing | unreadable) EMSG="$HF is $HF_STATE" ;;
	*) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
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
	[[ $1 == wcmd ]] && shift
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}entries${R}        ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}d${R} remove"
		"               ${B}m${R} move to a group ${DI}·${R} ${B}x${R} split the line"
		"               ${B}T${R} resolve now ${DI}·${R} ${B}E${R} edit the whole file"
		"${A}groups${R}         ${B}t${R} all on/off ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} delete"
		"               ${B}I${R} import a list ${DI}·${R} ${B}f${R} fold / unfold"
		"${A}profiles${R}       ${B}p${R} save ${DI}·${R} ${B}Enter${R} apply ${DI}·${R} ${B}v${R} diff ${DI}·${R} ${B}d${R} delete"
		"${A}system${R}         ${B}F${R} flush DNS ${DI}·${R} ${B}U${R} restore a backup"
		"${A}writes${R}         backed up first; refused if the file changed"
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

# --- The writer: lossless line edits -------------------------------------------
# HL holds the lines without their "\n" (a CR stays inside the line, so CRLF
# files keep their endings); HL_NL says whether the file ended with a
# newline. Edits change single lines by number; everything else is written
# back byte for byte.
hf_load() { # -> HL, HL_NL, HL_EOL ($'\r' when most lines end with CR)
	HL=()
	HL_NL=1
	HL_EOL=""
	local line n=0 cr=0
	if [[ -e $HF ]]; then
		while :; do
			if IFS= read -r line; then
				HL[n]=$line
			else
				[[ -n $line ]] || break
				HL[n]=$line
				HL_NL=0
			fi
			[[ $line == *$'\r' ]] && cr=$((cr + 1))
			n=$((n + 1))
			((HL_NL)) || break
		done <"$HF"
	fi
	((cr * 2 > n)) && HL_EOL=$'\r'
	((n == 0)) && is_win && HL_EOL=$'\r'
	return 0
}

hf_emit() { # file : write HL back
	local n=${#HL[@]}
	if ((n == 0)); then
		: >"$1"
	elif ((HL_NL)); then
		printf '%s\n' "${HL[@]}" >"$1"
	else
		if ((n > 1)); then printf '%s\n' "${HL[@]:0:n-1}" >"$1"; else : >"$1"; fi
		printf '%s' "${HL[n - 1]}" >>"$1"
	fi
}

hl_del() { HL=("${HL[@]:0:$1}" "${HL[@]:$1+1}"); } # 0-based index
hl_ins() {                                         # 0-based index, lines...
	local at=$1
	shift
	HL=("${HL[@]:0:at}" "$@" "${HL[@]:at}")
}

line_split() { # text [0-based index] -> LS_BOM LS_LEAD LS_OFF LS_F (ip names…) LS_CM LS_EOL
	local t=$1
	LS_BOM="" LS_EOL="" LS_CM="" LS_OFF=0
	if [[ ${2:-1} == 0 && $t == $'\xef\xbb\xbf'* ]]; then
		LS_BOM=$'\xef\xbb\xbf'
		t=${t#"$LS_BOM"}
	fi
	if [[ $t == *$'\r' ]]; then
		LS_EOL=$'\r'
		t=${t%$'\r'}
	fi
	LS_LEAD=${t%%[![:space:]]*}
	t=${t#"$LS_LEAD"}
	if [[ $t == '#~'* ]]; then
		LS_OFF=1
		t=${t#'#~'}
		t=${t#"${t%%[![:space:]]*}"}
	fi
	if [[ $t == *'#'* ]]; then
		LS_CM="#${t#*#}"
		t=${t%%#*}
	fi
	LS_F=()
	read -ra LS_F <<<"$t"
}

line_make() { # ip names comment -> LM, using LS_BOM/LS_LEAD/LS_OFF/LS_EOL
	local m=""
	((LS_OFF)) && m="#~ "
	LM="${LS_BOM}${LS_LEAD}${m}$1"$'\t'"$2"
	[[ -n $3 ]] && LM+=" $3"
	LM+=$LS_EOL
}

line_toggle() { # 0-based index on|off : add or drop the "#~ " marker in place
	local t=${HL[$1]} bom="" lead
	if [[ $1 == 0 && $t == $'\xef\xbb\xbf'* ]]; then
		bom=$'\xef\xbb\xbf'
		t=${t#"$bom"}
	fi
	lead=${t%%[![:space:]]*}
	t=${t#"$lead"}
	case $2 in
	off)
		[[ $t == '#'* || -z ${t%$'\r'} ]] && return 0 # comments stay as they are
		HL[$1]="${bom}${lead}#~ ${t}"
		;;
	on)
		[[ $t == '#~'* ]] || return 0
		t=${t#'#~'}
		case $t in ' '* | $'\t'*) t=${t:1} ;; esac
		HL[$1]="${bom}${lead}${t}"
		;;
	esac
}

mk_tmp() { TMPF="${TMPDIR:-/tmp}/hosts-tool.$$.$RANDOM"; }

hf_fresh() { # 0 when the file is what the last scan saw
	local ck=""
	[[ -e $HF ]] && ck=$(cksum <"$HF" 2>/dev/null)
	[[ $ck == "$HF_CK" ]]
}

can_write() { # 0 when this shell writes HF without sudo
	if is_win && is_sys_hosts; then
		((HF_ADMIN))
		return
	fi
	writable "$HF"
}

write_gate() { # 0 when a write is possible at all; else a toast saying why
	can_write && return 0
	if is_win; then
		toast "the hosts file needs an elevated shell — run Git Bash as administrator, then press r" "$YE"
		return 1
	fi
	[[ -n $SUDO ]] && return 0
	toast "$HF is not writable and sudo is missing" "$RE"
	return 1
}

hf_backup() { # copy HF into BACKUP_DIR first (newest BACKUP_KEEP kept) -> BK_MADE
	BK_MADE=""
	[[ -e $HF ]] || return 0
	mkdir -p "$BACKUP_DIR" 2>/dev/null || return 1
	local ts f i
	local -a all=()
	ts=$(date +%Y%m%d-%H%M%S)
	f="$BACKUP_DIR/hosts-$ts"
	[[ -e $f ]] && f="$f-$$$RANDOM"
	r_root "$HF" cp -- "$HF" "$f" || return 1
	BK_MADE=$f
	for f in "$BACKUP_DIR"/hosts-*; do [[ -f $f ]] && all+=("$f"); done
	for ((i = 0; i < ${#all[@]} - BACKUP_KEEP; i++)); do rm -f -- "${all[$i]}"; done
	return 0
}

flush_run() { # in the open terminal: run the DNS-flush commands
	local c
	local -a w
	if ((${#FL_CMDS[@]} == 0)); then
		printf '  %sNo local DNS cache found (%s): lookups read the hosts file directly.%s\n' "$DI" "${FL_LABEL:-none}" "$R"
		return 0
	fi
	if is_win && ((FL_ROOT && ! HF_ADMIN)); then
		printf '  %sFlushing needs an elevated shell: run Git Bash as administrator.%s\n' "$YE" "$R"
		return 1
	fi
	for c in "${FL_CMDS[@]}"; do
		read -ra w <<<"$c"
		if is_win; then
			run_shown wcmd "${w[@]}" || return 1
		elif ((FL_ROOT)); then
			run_shown as_root "${w[@]}" || return 1
		else
			run_shown "${w[@]}" || return 1
		fi
	done
	return 0
}

commit_open() { # tmp : in the open terminal — backup, write (sudo when needed), offer a flush
	local tmp=$1 a
	if ! hf_fresh; then
		printf '  %sThe hosts file changed since the scan — nothing written. Retry after the refresh.%s\n' "$YE" "$R"
		rm -f -- "$tmp"
		return 1
	fi
	gate "write $HF" || {
		rm -f -- "$tmp"
		return 1
	}
	if ! hf_backup; then
		printf '  %sCould not back up %s to %s — nothing written.%s\n' "$RE" "$HF" "$BACKUP_DIR" "$R"
		rm -f -- "$tmp"
		return 1
	fi
	[[ -n $BK_MADE ]] && printf '  %sbackup  %s%s\n\n' "$DI" "$BK_MADE" "$R"
	if ! run_shown w_root "$HF" cp -- "$tmp" "$HF"; then
		rm -f -- "$tmp"
		return 1
	fi
	rm -f -- "$tmp"
	if ((${#FL_CMDS[@]})); then
		if confirm_extra "  Flush the DNS cache now (${FL_LABEL})? [y/N] "; then
			printf '\n'
			flush_run
		fi
	fi
	return 0
}

commit_job() { # tmp : the quick write as a job body (fresh check, backup, copy)
	local tmp=$1 rc=0
	if ! hf_fresh; then
		echo "the hosts file changed since the scan — refreshed, try again"
		rc=1
	elif ! hf_backup || ! cp -- "$tmp" "$HF" 2>/dev/null; then
		echo "could not write $HF"
		rc=1
	fi
	rm -f -- "$tmp"
	return $rc
}

commit_quick() { # tmp message : write without leaving the TUI when no root is needed
	local tmp=$1 msg=$2 tip=""
	gate "write $HF — $msg" || {
		rm -f -- "$tmp"
		return 1
	}
	if can_write; then
		# cksum, mkdir, date, cp, rm: 6-8 forks, seconds on Windows — so the
		# whole write runs behind the spinner; job_collect's act branch toasts
		# the result and rescans.
		((${#FL_CMDS[@]})) && tip="  ·  F flushes the DNS cache"
		quick "writing the hosts file…" "${msg}${tip}" commit_job "$tmp"
		return 0
	fi
	if ! write_gate; then
		rm -f -- "$tmp"
		return 1
	fi
	term_open "Write the hosts file"
	printf '  %s%s%s\n\n' "$TX" "$msg" "$R"
	if commit_open "$tmp"; then
		term_close "✔ $msg" "$GR"
	else
		term_close "✖ not written" "$RE"
	fi
}

# --- Actions ------------------------------------------------------------------
need_file() { # 0 when the hosts file was read
	[[ $HF_STATE == ok ]] && return 0
	if [[ $HF_STATE == pending ]]; then
		toast "still reading the hosts file…" "$YE"
	else
		toast "$HF is $HF_STATE" "$RE"
	fi
	return 1
}

ready() { # common guard for writes: loaded, idle, writable somehow
	action_busy && return 1
	if [[ $JOB == scan ]]; then
		toast "wait — still reading the hosts file" "$YE"
		return 1
	fi
	write_gate
}

group_index() { # name -> GX (index) ; 1 when there is no such group
	local i
	for ((i = 0; i < ${#G_NAME[@]}; i++)); do
		[[ ${G_KIND[$i]} == group && ${G_NAME[$i]} == "$1" ]] && GX=$i && return 0
	done
	return 1
}

group_block() { # name -> GB (lines of a new group block, with the file's EOL)
	GB=()
	[[ ${#HL[@]} -gt 0 && -n ${HL[${#HL[@]} - 1]%$'\r'} ]] && GB+=("$HL_EOL")
	GB+=("# >>> group $1$HL_EOL" "# <<< group $1$HL_EOL")
}

entry_owner() { # name ip -> EO_LN/EO_IP: an enabled entry for the same name and family with another ip
	local n=$1 ip=$2 i fam=4 f2
	EO_LN="" EO_IP=""
	[[ $ip == *:* ]] && fam=6
	shopt -s nocasematch
	for ((i = 0; i < ${#E_NM[@]}; i++)); do
		((E_ON[i])) || continue
		[[ ${E_NM[$i]} == "$n" ]] || continue
		f2=4
		[[ ${E_IP[$i]} == *:* ]] && f2=6
		((f2 == fam)) || continue
		[[ ${E_IP[$i]} == "$ip" ]] && continue
		EO_LN=${E_LN[$i]} EO_IP=${E_IP[$i]} EO_NN=${E_NN[$i]}
		break
	done
	shopt -u nocasematch
	[[ -n $EO_LN ]]
}

do_add() { # [address name] : i, a new entry (ENTRIES) or a new empty group (GROUPS)
	ready || return
	if ((SHEET == 1)); then
		do_new_group
		return
	fi
	((SHEET == 0)) || {
		not_here i "add works on ENTRIES and GROUPS"
		return
	}
	local ip=${1:-} names=${2:-} n grp="" cm="" a line off_lines=""
	if ((! CLI_ON)) && sel_gi; then
		row_kind
		[[ $RK == e ]] && ((E_G[RI] >= 0)) && grp=${G_NAME[${E_G[$RI]}]}
	fi
	term_open "Add an entry"
	form_new
	if ((CLI_ON)); then
		entry_check || {
			cli_bad "$FORM_ERR"
			term_close
			return
		}
	else
		form_note "127.0.0.1 points a name at this machine · 0.0.0.0 blocks it"
		form_add ip address text 127.0.0.1
		form_add names "host names" text "" "space separated"
		form_add grp group text "$grp" "empty = none; a new name makes a new group"
		form_add cm comment text "" "optional"
		form_run Add entry_check || {
			term_close "add cancelled"
			return
		}
	fi
	set -f
	# shellcheck disable=SC2086
	set -- $names
	set +f
	for n in "$@"; do
		if entry_owner "$n" "$ip"; then
			printf '  %s%s already points to %s (line %s) — the first match wins.%s\n' "$YE" "$n" "$EO_IP" "$EO_LN" "$R"
			if ((CLI_ON && EO_NN > 1)); then
				cli_bad "line $EO_LN also holds other names: change it in the tool"
				term_close
				return
			fi
			off_lines+="$EO_LN "
		fi
	done
	if [[ -n $off_lines ]]; then
		if ((! CLI_ON)); then
			ask a "  (d)isable those lines, (k)eep both, (c)ancel? " d
		elif confirm_yes "  Turn those lines off? [y/N] "; then a=d; else a=c; fi
		case $a in
		[cC]*)
			term_close "add cancelled"
			return
			;;
		[kK]*) off_lines="" ;;
		esac
	fi
	hf_load
	for n in $off_lines; do line_toggle $((n - 1)) off; done
	line="${ip}"$'\t'"$*"
	[[ -n $cm ]] && line+=" # $cm"
	line+=$HL_EOL
	if [[ -n $grp ]] && group_index "$grp"; then
		hl_ins $((G_E[GX] - 1)) "$line"
	elif [[ -n $grp ]]; then
		group_block "$grp"
		HL+=("${GB[@]:0:${#GB[@]}-1}" "$line" "${GB[${#GB[@]} - 1]}")
	else
		HL+=("$line")
	fi
	mk_tmp
	hf_emit "$TMPF"
	printf '\n  %s+ %s%s\n\n' "$GR" "${line%$'\r'}" "$R"
	if commit_open "$TMPF"; then
		term_close "✔ added $*" "$GR"
	else
		term_close "✖ not added" "$RE"
	fi
}

do_new_group() {
	local name
	term_open "New group"
	printf '  %sA group is a marked block (# >>> group name … # <<< group name) you can switch on and off at once.%s\n\n' "$DI" "$R"
	ask name "  group name   "
	if [[ -z $name || ! $name =~ $RE_WORD ]]; then
		printf '\n  %sletters, digits, dot, hyphen, underscore — cancelled.%s\n' "$YE" "$R"
		term_close "new group cancelled"
		return
	fi
	if group_index "$name"; then
		printf '\n  %sgroup %s exists.%s\n' "$YE" "$name" "$R"
		term_close "group $name exists" "$YE"
		return
	fi
	hf_load
	group_block "$name"
	HL+=("${GB[@]}")
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ group $name added — m moves entries into it" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_edit() { # e : rewrite an entry's line, or fix a problem line
	need_file || return
	ready || return
	((SHEET == 0)) || {
		[[ $SHEET == 3 ]] && {
			do_raw
			return
		}
		not_here e "edit works on ENTRIES (E edits the whole file)"
		return
	}
	sel_gi || return
	row_kind
	local ln ip names grp="" cm a t
	case $RK in
	g)
		toast "Enter expands the group; e edits one entry" "$YE"
		return
		;;
	x)
		ln=${X_LN[$RI]}
		hf_load
		t=${HL[ln - 1]}
		term_open "Fix line $ln"
		printf '  %scurrent: %s%s\n\n' "$DI" "${t%$'\r'}" "$R"
		ask a "  new text     (empty keeps it, - deletes the line) "
		if [[ -z $a ]]; then
			term_close "unchanged"
			return
		fi
		if [[ $a == - ]]; then
			hl_del $((ln - 1))
		else
			line_split "$a"
			if ((${#LS_F[@]} < 2)) || ! valid_ip "${LS_F[0]}"; then
				printf '  %sstill not "address name…".%s\n' "$YE" "$R"
				confirm_yes "  Write it anyway? [y/N] " || {
					term_close "unchanged"
					return
				}
			fi
			[[ $t == *$'\r' ]] && a+=$'\r'
			HL[ln - 1]=$a
		fi
		;;
	e)
		ln=${E_LN[$RI]}
		hf_load
		line_split "${HL[ln - 1]}" $((ln - 1))
		cm=${LS_CM#\#}
		cm=${cm# }
		term_open "Edit line $ln"
		form_new
		form_note "now: ${HL[ln - 1]%$'\r'}"
		form_add ip address text "${LS_F[0]}"
		form_add names "host names" text "${LS_F[*]:1}" "space separated"
		form_add cm comment text "$cm" "empty = none"
		form_run Save entry_check || {
			term_close "edit cancelled"
			return
		}
		set -f
		# shellcheck disable=SC2086
		set -- $names
		set +f
		line_make "$ip" "$*" "${cm:+# $cm}"
		if [[ $LM == "${HL[ln - 1]}" ]]; then
			term_close "unchanged"
			return
		fi
		HL[ln - 1]=$LM
		printf '\n  %s+ %s%s\n\n' "$GR" "${LM%$'\r'}" "$R"
		;;
	esac
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ line $ln saved" "$GR"; else term_close "✖ not written" "$RE"; fi
}

problems_of() { # file -> PB (count of bad / marker problems), PBL (first lines)
	local tag a b c
	PB=0
	PBL=()
	while IFS='|' read -r tag a b c; do
		[[ $tag == X ]] || continue
		PB=$((PB + 1))
		((${#PBL[@]} < 8)) && PBL+=("line $a  $b  $c")
	done < <(scan_file "$1" 0 " " | grep '^X|')
}

do_raw() { # E : the whole file in $EDITOR, validated before it is written
	need_file || return
	ready || return
	local before a rc
	# The terminal screen first: the freshness check, the copy and the
	# validation below are 4-5 forks, seconds on Windows.
	term_open "Edit the hosts file"
	hf_fresh || {
		printf '  %sThe hosts file changed since the scan — nothing opened. Retry after the refresh.%s\n' "$YE" "$R"
		term_close "the hosts file changed since the scan — refreshed, try again" "$YE"
		return
	}
	mk_tmp
	cp -- "$HF" "$TMPF" 2>/dev/null || r_root "$HF" cat -- "$HF" >"$TMPF"
	problems_of "$TMPF"
	before=$PB
	printf '  %sYou edit a copy; it is checked, then written with a backup.%s\n\n' "$DI" "$R"
	while :; do
		edit_file "$TMPF"
		rc=$?
		if ((rc == 1)); then
			rm -f -- "$TMPF"
			printf '\n  unchanged — nothing written.\n'
			term_close "hosts file unchanged"
			return
		fi
		((rc == 2)) && {
			rm -f -- "$TMPF"
			term_close "could not open the editor" "$RE"
			return
		}
		problems_of "$TMPF"
		((PB > before)) || break
		printf '\n  %s%s problem lines (was %s):%s\n' "$YE" "$PB" "$before" "$R"
		for a in "${PBL[@]}"; do printf '    %s\n' "$a"; done
		ask a "  (e)dit again, (k)eep as it is, (d)iscard? " e
		case $a in
		[kK]*) break ;;
		[dD]*)
			rm -f -- "$TMPF"
			term_close "edit discarded"
			return
			;;
		esac
	done
	printf '\n'
	if commit_open "$TMPF"; then term_close "✔ hosts file saved" "$GR"; else term_close "✖ not written" "$RE"; fi
}

group_toggle() { # group index on|off|auto : every entry line of the group
	local g=$1 to=$2 k
	if ((G_E[g] == 0)); then
		toast "group ${G_NAME[$g]} has no end marker — fix it with E" "$RE"
		return 1
	fi
	if [[ $to == auto ]]; then
		to=on
		((G_ON[g] == G_N[g] && G_N[g] > 0)) && to=off
	fi
	hf_load
	if [[ ${G_KIND[$g]} == run ]]; then
		for ((k = G_S[g] - 1; k < G_E[g]; k++)); do line_toggle "$k" "$to"; done
	else
		for ((k = G_S[g]; k < G_E[g] - 1; k++)); do line_toggle "$k" "$to"; done
	fi
	mk_tmp
	hf_emit "$TMPF"
	commit_quick "$TMPF" "${G_KIND[$g]} ${G_NAME[$g]} $to (${G_N[$g]} names)"
}

do_toggle() { # t : an entry's line, or a whole group
	need_file || return
	ready || return
	sel_gi || return
	case $SHEET in
	0)
		row_kind
		case $RK in
		e)
			local ln=${E_LN[$RI]} to=off
			((E_ON[RI])) || to=on
			hf_load
			line_toggle $((ln - 1)) "$to"
			mk_tmp
			hf_emit "$TMPF"
			if ((E_NN[RI] > 1)); then
				commit_quick "$TMPF" "line $ln $to (${E_NN[$RI]} names share it — x splits)"
			else
				commit_quick "$TMPF" "${E_NM[$RI]} $to"
			fi
			;;
		g) group_toggle "$RI" auto ;;
		x) not_here t "a problem line has no on/off — e fixes it" ;;
		esac
		;;
	1) group_toggle "$GI" auto ;;
	*) not_here t "on/off works on entries and groups" ;;
	esac
}

do_remove() { # d
	need_file || return
	sel_gi || return
	case $SHEET in
	0)
		ready || return
		row_kind
		case $RK in
		e) remove_entry "$RI" ;;
		g) remove_group "$RI" ;;
		x)
			local ln=${X_LN[$RI]}
			term_open "Remove line $ln"
			printf '  %s\n\n' "${X_TXT[$RI]}"
			confirm_yes "  Remove this line? [y/N] " || {
				term_close "nothing removed"
				return
			}
			hf_load
			hl_del $((ln - 1))
			mk_tmp
			hf_emit "$TMPF"
			if commit_open "$TMPF"; then term_close "✔ line $ln removed" "$GR"; else term_close "✖ not written" "$RE"; fi
			;;
		esac
		;;
	1)
		ready || return
		remove_group "$GI"
		;;
	2) remove_profile "$GI" ;;
	3)
		((GI >= 3)) || {
			not_here d "only backups can be removed here"
			return
		}
		local b=${B_FILE[$((GI - 3))]}
		term_open "Delete a backup"
		printf '  %s\n\n' "$b"
		confirm_yes "  Delete this backup? [y/N] " && gate "rm $b" || {
			term_close "kept"
			return
		}
		rm -f -- "$b" && term_close "✔ backup deleted" "$GR" || term_close "✖ could not delete it" "$RE"
		;;
	esac
}

remove_entry() { # entry index : the name; the whole line when it is the only one
	local i=$1 ln=${E_LN[$1]} rest=() k
	term_open "Remove ${E_NM[$i]}"
	hf_load
	printf '  line %s: %s\n\n' "$ln" "${HL[ln - 1]%$'\r'}"
	if ! confirm_yes "  Remove ${E_NM[$i]}? [y/N] "; then
		term_close "nothing removed"
		return
	fi
	line_split "${HL[ln - 1]}" $((ln - 1))
	for ((k = 1; k < ${#LS_F[@]}; k++)); do
		[[ ${LS_F[$k]} == "${E_NM[$i]}" ]] || rest+=("${LS_F[$k]}")
	done
	if ((${#rest[@]} == 0)); then
		hl_del $((ln - 1))
	else
		line_make "${LS_F[0]}" "${rest[*]}" "$LS_CM"
		HL[ln - 1]=$LM
	fi
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ ${E_NM[$i]} removed" "$GR"; else term_close "✖ not written" "$RE"; fi
}

remove_group() { # group index : markers only, or the whole block
	local g=$1 a s=${G_S[$1]} e=${G_E[$1]}
	if ((e == 0)); then
		toast "group ${G_NAME[$g]} has no end marker — fix it with E" "$RE"
		return
	fi
	if [[ ${G_KIND[$g]} == run ]]; then
		term_open "Remove ${G_NAME[$g]}"
		printf '  lines %s–%s · %s names (comments between them go too)\n\n' "$s" "$e" "${G_N[$g]}"
		confirm_yes "  Delete lines ${s}–$e? [y/N] " || {
			term_close "nothing removed"
			return
		}
		hf_load
		HL=("${HL[@]:0:s-1}" "${HL[@]:e}")
		mk_tmp
		hf_emit "$TMPF"
		if commit_open "$TMPF"; then term_close "✔ lines ${s}–$e removed" "$GR"; else term_close "✖ not written" "$RE"; fi
		return
	fi
	term_open "Remove group ${G_NAME[$g]}"
	printf '  lines %s–%s · %s names\n\n' "$s" "$e" "${G_N[$g]}"
	ask a "  (k)eep its entries ungrouped, (d)elete them too, (c)ancel? " k
	hf_load
	case $a in
	[kK]*)
		hl_del $((e - 1))
		hl_del $((s - 1))
		;;
	[dD]*)
		confirm_yes "  Delete ${G_N[$g]} names for good? [y/N] " || {
			term_close "nothing removed"
			return
		}
		HL=("${HL[@]:0:s-1}" "${HL[@]:e}")
		;;
	*)
		term_close "nothing removed"
		return
		;;
	esac
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ group ${G_NAME[$g]} removed" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_move() { # m : an entry's line into a group (- = no group)
	need_file || return
	ready || return
	((SHEET == 0)) || {
		not_here m "move works on ENTRIES"
		return
	}
	sel_gi || return
	row_kind
	[[ $RK == e ]] || {
		not_here m "move works on single entries"
		return
	}
	local i=$RI ln=${E_LN[$RI]} grp list="" k t e at
	for ((k = 0; k < ${#G_NAME[@]}; k++)); do [[ ${G_KIND[$k]} == group ]] && list+="${G_NAME[$k]} "; done
	term_open "Move ${E_NM[$i]} to a group"
	printf '  %sgroups: %s%s\n' "$DI" "${list:-none yet}" "$R"
	printf '  %sa new name makes a new group · - takes it out of its group · empty cancels%s\n\n' "$DI" "$R"
	ask grp "  group        "
	if [[ -z $grp ]]; then
		term_close "move cancelled"
		return
	fi
	if [[ $grp != - && ! $grp =~ $RE_WORD ]]; then
		printf '\n  %sletters, digits, dot, hyphen, underscore — cancelled.%s\n' "$YE" "$R"
		term_close "move cancelled"
		return
	fi
	hf_load
	t=${HL[ln - 1]}
	[[ $t == *$'\r' ]] || t+=$HL_EOL
	if [[ $grp == - ]]; then
		((E_G[i] >= 0)) || {
			term_close "${E_NM[$i]} is in no group"
			return
		}
		hl_del $((ln - 1))
		HL+=("$t")
	elif group_index "$grp"; then
		e=${G_E[$GX]}
		((e > 0)) || {
			term_close "group $grp has no end marker — fix it with E" "$RE"
			return
		}
		((E_G[i] == GX)) && {
			term_close "already in $grp"
			return
		}
		hl_del $((ln - 1))
		at=$((e - 1))
		((e > ln)) && at=$((e - 2))
		hl_ins "$at" "$t"
	else
		hl_del $((ln - 1))
		group_block "$grp"
		HL+=("${GB[@]:0:${#GB[@]}-1}" "$t" "${GB[${#GB[@]} - 1]}")
	fi
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ line $ln moved${grp:+ to $grp}" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_split() { # x : one name per line
	need_file || return
	ready || return
	((SHEET == 0)) || {
		not_here x "split works on ENTRIES"
		return
	}
	sel_gi || return
	row_kind
	[[ $RK == e ]] || return
	((E_NN[RI] > 1)) || {
		toast "${E_NM[$RI]} is alone on its line" "$YE"
		return
	}
	local ln=${E_LN[$RI]} k c
	local -a out=()
	hf_load
	line_split "${HL[ln - 1]}" $((ln - 1))
	for ((k = 1; k < ${#LS_F[@]}; k++)); do
		c=""
		((k == 1)) && c=$LS_CM
		line_make "${LS_F[0]}" "${LS_F[$k]}" "$c"
		out+=("$LM")
		LS_BOM=""
	done
	HL=("${HL[@]:0:ln-1}" "${out[@]}" "${HL[@]:ln}")
	mk_tmp
	hf_emit "$TMPF"
	commit_quick "$TMPF" "line $ln split into ${#out[@]} lines"
}

do_test() { # T : resolve the selected name now (background)
	need_file || return
	((SHEET == 0)) || {
		not_here T "resolve works on ENTRIES"
		return
	}
	sel_gi || return
	row_kind
	[[ $RK == e ]] || {
		not_here T "resolve works on single entries"
		return
	}
	declare -F nt_resolve >/dev/null || {
		toast "resolving needs lib/net.sh from the toolbox" "$RE"
		return
	}
	action_busy && return
	[[ $JOB == scan ]] && {
		toast "wait — still reading the hosts file" "$YE"
		return
	}
	BUSY_MSG="resolving ${E_NM[$RI]}…"
	JOB=probe
	bg_start probe_job "${E_NM[$RI]}" || JOB=""
}

do_flush() { # F
	if ((${#FL_CMDS[@]} == 0)); then
		toast "no local DNS cache found (${FL_LABEL:-none}) — changes apply at once" "$DI"
		return
	fi
	if is_win && ((FL_ROOT && ! HF_ADMIN)); then
		toast "flushing needs an elevated shell — run Git Bash as administrator" "$YE"
		return
	fi
	action_busy && return
	term_open "Flush the DNS cache — $FL_LABEL"
	if flush_run; then term_close "✔ DNS cache flushed" "$GR"; else term_close "✖ flush failed" "$RE"; fi
}

import_live() { # form hook: what to do with a group that exists
	group_index "$grp"
	form_off how $?
}

import_check() {
	[[ $grp =~ $RE_WORD ]] || {
		form_bad grp "letters, digits, dot, hyphen, underscore"
		return 1
	}
	valid_ip "$ip" || {
		form_bad ip "\"$ip\" is not an address"
		return 1
	}
	if group_index "$grp" && ((G_E[GX] == 0)); then
		form_bad grp "that group has no end marker — fix it with E"
		return 1
	fi
	return 0
}

entry_check() { # form check of do_add and do_edit: ip, names, and grp when asked
	local x g=1 n=0 why=""
	valid_ip "$ip" || {
		form_bad ip "\"$ip\" is not an IPv4 or IPv6 address"
		return 1
	}
	[[ $- == *f* ]] && g=0
	set -f
	for x in $names; do
		n=$((n + 1))
		valid_name "$x" || why="$x: $VN_WHY"
	done
	((g)) && set +f
	((n)) || why="at least one name"
	[[ -z $why ]] || {
		form_bad names "$why"
		return 1
	}
	[[ -n ${grp:-} ]] || return 0
	[[ $grp =~ $RE_WORD ]] || {
		form_bad grp "letters, digits, dot, hyphen, underscore"
		return 1
	}
	if group_index "$grp" && ((G_E[GX] == 0)); then
		form_bad grp "that group has no end marker — fix it with E"
		return 1
	fi
	return 0
}

do_import() { # I : names from a file or URL into a group
	need_file || return
	ready || return
	local src grp ip how a n=0 bad=0 mode=new list tmp size line
	local -a nl=()
	if ((SHEET == 1)) && sel_gi; then
		grp=${G_NAME[$GI]}
	elif ((SHEET == 0)) && sel_gi; then
		row_kind
		[[ $RK == g && ${G_KIND[$RI]} == group ]] && grp=${G_NAME[$RI]}
	fi
	term_open "Import names into a group"
	printf '  %sA hosts file or block list: "address name…" lines or one name per line.%s\n' "$DI" "$R"
	printf '  %sLocal names (localhost, broadcasthost…) are skipped. Empty cancels.%s\n\n' "$DI" "$R"
	ask src "  file or URL  "
	src=${src#[\"\']}
	src=${src%[\"\']}
	[[ -z $src ]] && {
		term_close "import cancelled"
		return
	}
	mk_tmp
	list=$TMPF
	tmp="$TMPF.src"
	case $src in
	http://*)
		# Names from a list anyone on the way can change must not reach the hosts file.
		printf '  %sRefused: http is not protected on the way here. Use the https address.%s\n' "$YE" "$R"
		term_close "import cancelled: https only" "$YE"
		return
		;;
	https://*)
		if command -v curl >/dev/null 2>&1; then
			run_read curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 --max-filesize 52428800 -o "$tmp" "$src"
		elif command -v wget >/dev/null 2>&1; then
			run_read wget -q -T 120 -O "$tmp" "$src"
		else
			printf '  %sneither curl nor wget is installed.%s\n' "$RE" "$R"
			false
		fi || {
			rm -f -- "$tmp"
			term_close "download failed" "$RE"
			return
		}
		;;
	*)
		[[ $src == "~/"* ]] && src="$HOME/${src#\~/}"
		if is_win && [[ $src == [A-Za-z]:* ]] && command -v cygpath >/dev/null 2>&1; then src=$(cygpath -u "$src"); fi
		[[ -f $src && -r $src ]] || {
			printf '  %s%s is not a readable file.%s\n' "$YE" "$src" "$R"
			term_close "import cancelled" "$YE"
			return
		}
		cp -- "$src" "$tmp" || {
			term_close "could not read $src" "$RE"
			return
		}
		;;
	esac
	size=$(wc -c <"$tmp" 2>/dev/null)
	size=${size//[[:space:]]/}
	if ((${size:-0} > 52428800)); then
		rm -f -- "$tmp"
		printf '  %smore than 50 MB — not a hosts list.%s\n' "$RE" "$R"
		term_close "import cancelled" "$RE"
		return
	fi
	bad=$(LC_ALL=C awk "$IMPORT_AWK" "$tmp" 2>&1 >"$list")
	[[ $bad =~ ^[1-9] ]] || bad=""
	rm -f -- "$tmp"
	while IFS= read -r line; do
		nl+=("$line")
	done <"$list"
	rm -f -- "$list"
	n=${#nl[@]}
	((n > 0)) || {
		term_close "nothing to import" "$YE"
		return
	}
	if ((n > 300000)); then
		ask a "  That is a lot for a hosts file. Type yes to go on: "
		[[ $a == yes ]] || {
			term_close "import cancelled"
			return
		}
	fi
	if [[ -z $grp ]]; then
		grp=${src##*/}
		grp=${grp%%[?#]*}
		grp=${grp%.*}
		grp=${grp//[^A-Za-z0-9._-]/-}
		[[ -z $grp ]] && grp=imported
	fi
	form_new
	form_note "$n names found${bad:+, $bad invalid skipped}"
	for ((a = 0; a < n && a < 5; a++)); do form_note "${nl[$a]}"; done
	((n > 5)) && form_note "… $((n - 5)) more"
	if is_win && ((n + T_NE > 20000)); then
		form_note "Large hosts files slow the Windows DNS Client down (every lookup reads the file)."
	fi
	form_add grp group text "$grp" "letters, digits, dot, hyphen, underscore"
	form_add ip address text 0.0.0.0 "0.0.0.0 blocks the names"
	form_add how "its names" pick replace "the group exists already" "replace|append"
	form_run Continue import_check import_live || {
		term_close "import cancelled"
		return
	}
	group_index "$grp" && mode=$how
	confirm_yes "  Write $n entries ($ip) to group $grp? [y/N] " || {
		term_close "import cancelled"
		return
	}
	hf_load
	for ((a = 0; a < n; a++)); do nl[a]="${ip} ${nl[$a]}${HL_EOL}"; done
	case $mode in
	replace) HL=("${HL[@]:0:G_S[GX]}" "${nl[@]}" "${HL[@]:G_E[GX]-1}") ;;
	append) hl_ins $((G_E[GX] - 1)) "${nl[@]}" ;;
	new)
		group_block "$grp"
		HL+=("${GB[@]:0:${#GB[@]}-1}" "${nl[@]}" "${GB[${#GB[@]} - 1]}")
		;;
	esac
	mk_tmp
	hf_emit "$TMPF"
	printf '\n'
	if commit_open "$TMPF"; then term_close "✔ $n names imported into $grp" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_rename() { # n : a group
	((SHEET == 1)) || {
		not_here n "rename works on GROUPS"
		return
	}
	need_file || return
	ready || return
	sel_gi || return
	local g=$GI name eol
	((G_E[g] > 0)) || {
		toast "group ${G_NAME[$g]} has no end marker — fix it with E" "$RE"
		return
	}
	term_open "Rename group ${G_NAME[$g]}"
	ask name "  new name     " "${G_NAME[$g]}"
	if [[ $name == "${G_NAME[$g]}" || -z $name ]]; then
		term_close "unchanged"
		return
	fi
	[[ $name =~ $RE_WORD ]] || {
		printf '\n  %sletters, digits, dot, hyphen, underscore — cancelled.%s\n' "$YE" "$R"
		term_close "rename cancelled"
		return
	}
	group_index "$name" && {
		term_close "group $name exists" "$YE"
		return
	}
	hf_load
	eol=""
	[[ ${HL[G_S[g] - 1]} == *$'\r' ]] && eol=$'\r'
	HL[G_S[g] - 1]="# >>> group ${name}${eol}"
	eol=""
	[[ ${HL[G_E[g] - 1]} == *$'\r' ]] && eol=$'\r'
	HL[G_E[g] - 1]="# <<< group ${name}${eol}"
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ group renamed to $name" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_fold() { # f : fold / unfold a big group
	((SHEET == 1)) || {
		not_here f "fold works on GROUPS"
		return
	}
	sel_gi || return
	local n=${G_NAME[$GI]}
	case ${G_FOLD[$GI]} in
	0) toast "$n is small (${G_N[$GI]} names) — it always shows in full" "$DI" ;;
	1)
		EXPANDED+="$n "
		start_scan "$n unfolded"
		;;
	2)
		EXPANDED=${EXPANDED/ $n / }
		start_scan "$n folded"
		;;
	esac
}

do_profile_save() { # p
	need_file || return
	action_busy && return
	local name note a when at f idx tmp line
	term_open "Save the hosts file as a profile"
	printf '  %sA profile is a copy of the whole file; apply it later from PROFILES.%s\n\n' "$DI" "$R"
	ask name "  profile name "
	if [[ -z $name || ! $name =~ $RE_WORD ]]; then
		printf '\n  %sletters, digits, dot, hyphen, underscore — cancelled.%s\n' "$YE" "$R"
		term_close "profile not saved"
		return
	fi
	f="$PROFILE_DIR/$name.hosts"
	if [[ -e $f ]]; then
		confirm_yes "  Profile $name exists. Replace it? [y/N] " || {
			term_close "profile not saved"
			return
		}
	fi
	ask note "  note         (optional) "
	note=${note//|/!}
	gate "save profile $name" || {
		term_close
		return
	}
	mkdir -p "$PROFILE_DIR" || {
		term_close "cannot create $PROFILE_DIR" "$RE"
		return
	}
	r_root "$HF" cp -- "$HF" "$f" || {
		term_close "could not copy the hosts file" "$RE"
		return
	}
	at=${EPOCHSECONDS:-$(date +%s)}
	when=$(date '+%Y-%m-%d %H:%M')
	idx="$PROFILE_DIR/index.conf"
	tmp="$idx.tmp"
	: >"$tmp"
	if [[ -r $idx ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			[[ ${line%%|*} == "$name" ]] || printf '%s\n' "$line" >>"$tmp"
		done <"$idx"
	fi
	printf '%s|%s|%s|%s|%s\n' "$name" "$at" "$T_NE" "$when" "$note" >>"$tmp"
	mv -f -- "$tmp" "$idx"
	printf '  %s✔ saved %s%s\n' "$GR" "$f" "$R"
	term_close "✔ profile $name saved" "$GR"
}

remove_profile() { # profile index
	local i=$1 idx="$PROFILE_DIR/index.conf" tmp line
	term_open "Delete profile ${P_NAME[$i]}"
	confirm_yes "  Delete profile ${P_NAME[$i]}? [y/N] " && gate "delete profile ${P_NAME[$i]}" || {
		term_close "kept"
		return
	}
	rm -f -- "$PROFILE_DIR/${P_NAME[$i]}.hosts"
	tmp="$idx.tmp"
	: >"$tmp"
	while IFS= read -r line || [[ -n $line ]]; do
		[[ ${line%%|*} == "${P_NAME[$i]}" ]] || printf '%s\n' "$line" >>"$tmp"
	done <"$idx"
	mv -f -- "$tmp" "$idx"
	term_close "✔ profile ${P_NAME[$i]} deleted" "$GR"
}

show_diff() { # file label : a short unified diff against the hosts file
	local f=$1 out n=0 add=0 del=0 line
	out=$(diff -u "$HF" "$f" 2>/dev/null)
	if [[ -z $out ]]; then
		printf '  %sidentical to the hosts file.%s\n' "$DI" "$R"
		return 1
	fi
	while IFS= read -r line; do
		case $line in
		'+++'* | '---'*) ;;
		+*) add=$((add + 1)) ;;
		-*) del=$((del + 1)) ;;
		esac
	done <<<"$out"
	printf '  %s+%s lines  -%s lines%s (%s → %s)\n\n' "$TX" "$add" "$del" "$R" "$HF" "$2"
	while IFS= read -r line; do
		n=$((n + 1))
		((n > 3)) || continue
		((n > 33)) && {
			printf '  %s… v shows the whole diff%s\n' "$DI" "$R"
			break
		}
		line=${line%$'\r'}
		case $line in
		+*) printf '  %s%s%s\n' "$GR" "$line" "$R" ;;
		-*) printf '  %s%s%s\n' "$RE" "$line" "$R" ;;
		*) printf '  %s%s%s\n' "$DI" "$line" "$R" ;;
		esac
	done <<<"$out"
	printf '\n'
	return 0
}

replace_with() { # file label : the hosts file becomes that file (diff, confirm, backup)
	local f=$1
	term_open "Apply $2"
	show_diff "$f" "$2" || {
		term_close "$2 matches the hosts file"
		return
	}
	confirm_yes "  Replace the hosts file with $2? [y/N] " || {
		term_close "nothing changed"
		return
	}
	mk_tmp
	cp -- "$f" "$TMPF" || {
		term_close "could not read $f" "$RE"
		return
	}
	if commit_open "$TMPF"; then term_close "✔ $2 applied" "$GR"; else term_close "✖ not written" "$RE"; fi
}

do_view() { # v
	need_file || return
	action_busy && return
	local f=""
	case $SHEET in
	2) sel_gi && f="$PROFILE_DIR/${P_NAME[$GI]}.hosts" ;;
	3) sel_gi && ((GI >= 3)) && f=${B_FILE[$((GI - 3))]} ;;
	esac
	if [[ -n $f ]]; then
		term_open "Diff — hosts file → ${f##*/}"
		page diff -u "$HF" "$f"
		term_close
		return
	fi
	term_open "View — $HF"
	page r_root "$HF" cat -- "$HF"
	term_close
}

add_defaults() { # SYSTEM row: put the missing default entries back
	local i at=0 n=${#HL[@]} t
	local -a add=()
	ready || return
	term_open "Add the default entries"
	for ((i = 0; i < ${#M_IP[@]}; i++)); do printf '  + %s %s\n' "${M_IP[$i]}" "${M_NM[$i]}"; done | act_list
	printf '\n'
	confirm_yes "  Add them at the top (after the leading comments)? [y/N] " || {
		term_close "nothing added"
		return
	}
	hf_load
	n=${#HL[@]}
	for ((i = 0; i < n; i++)); do
		t=${HL[$i]#$'\xef\xbb\xbf'}
		t=${t%$'\r'}
		t=${t#"${t%%[![:space:]]*}"}
		[[ -z $t || $t == '#'* ]] || break
	done
	at=$i
	for ((i = 0; i < ${#M_IP[@]}; i++)); do add+=("${M_IP[$i]}"$'\t'"${M_NM[$i]}${HL_EOL}"); done
	hl_ins "$at" "${add[@]}"
	mk_tmp
	hf_emit "$TMPF"
	if commit_open "$TMPF"; then term_close "✔ default entries added" "$GR"; else term_close "✖ not written" "$RE"; fi
}

activate() { # Enter / o / second click
	if [[ $HF_STATE == pending ]]; then
		toast "still reading the hosts file…" "$YE"
		return
	fi
	if ! sel_gi; then
		case $SHEET in
		0) do_add ;;
		2) do_profile_save ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	case $SHEET in
	0)
		row_kind
		case $RK in
		e | x) do_edit ;;
		g)
			if [[ ${G_KIND[$RI]} == run ]]; then
				EXPANDED+="@${G_S[$RI]} "
				start_scan "${G_NAME[$RI]} expanded (until the lines move) — r keeps it"
			else
				EXPANDED+="${G_NAME[$RI]} "
				start_scan "${G_NAME[$RI]} expanded — f on GROUPS folds it again"
			fi
			;;
		esac
		;;
	1)
		local n=${G_NAME[$GI]}
		((G_FOLD[GI] == 1)) && EXPANDED+="$n " && start_scan
		set_sheet 0
		QUERY=$n
		SEARCHING=1
		build_list
		toast "group $n — Esc clears the filter" "$DI"
		;;
	2) need_file && ready && replace_with "$PROFILE_DIR/${P_NAME[$GI]}.hosts" "profile ${P_NAME[$GI]}" ;;
	3)
		case $GI in
		0) do_view ;;
		1) do_flush ;;
		2) if ((${#M_IP[@]})); then add_defaults; else do_view; fi ;;
		*)
			bk_when "${B_FILE[$((GI - 3))]}"
			need_file && ready && replace_with "${B_FILE[$((GI - 3))]}" "backup $BW"
			;;
		esac
		;;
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
	KEY:i) do_add ;;
	KEY:e) do_edit ;;
	KEY:E) need_file && do_raw ;;
	KEY:t) do_toggle ;;
	KEY:d) do_remove ;;
	KEY:m) do_move ;;
	KEY:x) do_split ;;
	KEY:T) do_test ;;
	KEY:F) do_flush ;;
	KEY:I) do_import ;;
	KEY:n) do_rename ;;
	KEY:f) do_fold ;;
	KEY:p) do_profile_save ;;
	KEY:v) do_view ;;
	KEY:U)
		if ((SHEET == 3)) && sel_gi && ((GI >= 3)); then activate; else not_here U "restores a backup (sheet 04)"; fi
		;;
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
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i g
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'hosts: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	hosts_default
	sys_defaults
	scan_apply <<EOF
$(scan_job)
EOF
	rm -rf "$SCAN_DIR"
	js_open hosts
	js_val file "$HF" state "$HF_STATE" writable? "$((HF_W ? 1 : 0))" dns_cache "$FL_LABEL"
	if [[ $HF_STATE != ok ]]; then
		js_close
		return 1
	fi
	js_table entries
	for ((i = 0; i < ${#E_LN[@]}; i++)); do
		g=""
		((E_G[i] >= 0)) && g=${G_NAME[${E_G[$i]}]}
		js_row line# "${E_LN[$i]}" on? "$((E_ON[i] ? 1 : 0))" address "${E_IP[$i]}" name "${E_NM[$i]}" group "$g" \
			flag "${E_FL[$i]#ok}"
	done
	js_table groups
	for ((i = 0; i < ${#G_NAME[@]}; i++)); do
		js_row name "${G_NAME[$i]}" kind "${G_KIND[$i]}" names# "${G_N[$i]}" on# "${G_ON[$i]}"
	done
	js_table problems
	for ((i = 0; i < ${#X_LN[@]}; i++)); do
		js_row line# "${X_LN[$i]}" kind "${X_KIND[$i]}" text "${X_TXT[$i]}"
	done
	js_close
}

cli_verb() { # verb args… : (act_cli, lib/tui.sh)
	local v=$1 n=$2 ip=${3:-} i gi=-1 hits=0 to=0
	FOLD_AT=999999999 # every entry has a row of its own
	hosts_default
	sys_defaults
	scan_apply <<EOF
$(scan_job)
EOF
	rm -rf "$SCAN_DIR"
	LOADED=1
	if [[ $v == flush ]]; then
		if ((${#FL_CMDS[@]})); then do_flush; else cli_same "no local DNS cache: changes apply at once"; fi
		return
	fi
	need_file || return
	if [[ $v == profile ]]; then
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do [[ $n == "${P_NAME[$i]}" ]] && gi=$i; done
		if ((gi < 0)); then
			cli_bad "no profile named \"$n\" (see p in the tool)"
		elif ((P_CUR[gi])); then
			cli_same "the hosts file already is profile $n"
		else
			ready && replace_with "$PROFILE_DIR/$n.hosts" "profile $n"
		fi
		return
	fi
	[[ $v == add ]] && ip=$2 n=$3
	for ((i = 0; i < ${#E_NM[@]}; i++)); do
		[[ $n == "${E_NM[$i]}" && (-z $ip || $ip == "${E_IP[$i]}") ]] || continue
		# Switching a shared line on would bring its other names back too.
		[[ $v == add ]] && ((! E_ON[i] && E_NN[i] > 1)) && continue
		gi=$i hits=$((hits + 1))
	done
	SHEET=0
	build_list
	[[ $v == on || $v == add ]] && to=1
	if [[ $v == add ]] && ((! hits)); then
		do_add "$ip" "$n"
	elif ((hits > 1)); then
		cli_bad "$hits lines name $n: add the address, or use the tool"
	elif ((hits)); then
		cli_sel "$gi" || return
		if [[ $v == remove ]]; then
			do_remove
		elif ((E_ON[gi] == to)); then
			cli_same "$n is already $( ((to)) && printf on || printf off)"
		elif ((E_NN[gi] > 1)); then
			cli_bad "line ${E_LN[$gi]} also holds other names, which would go ${v/add/on} too: use the tool"
		else do_toggle; fi
	elif [[ $v != remove ]] && group_index "$n"; then
		ready && group_toggle "$GX" "$v"
	else
		cli_bad "no entry named \"$n\"${ip:+ at $ip} (see --list)"
	fi
}

print_plain() {
	local i n g st
	hosts_default
	sys_defaults
	scan_apply <<EOF
$(scan_job)
EOF
	rm -rf "$SCAN_DIR"
	printf '\n  %s %s\n' "HOSTS MANAGER" "$TOOLBOX_VERSION"
	if [[ $HF_STATE != ok ]]; then
		printf '  %s is %s\n\n' "$HF" "$HF_STATE"
		return 1
	fi
	st="read-only"
	((HF_W)) && st=writable
	printf '  %s · %s bytes · %s lines · %s names (%s on) · %s groups · %s\n' "$HF" "$HF_BYTES" \
		"$T_LINES" "$T_NE" "$T_ON" "${#G_NAME[@]}" "$st"
	printf '  DNS cache: %s · backups: %s · profiles: %s\n' "${FL_LABEL:-?}" "${#B_FILE[@]}" "${#P_NAME[@]}"

	printf '\n  ENTRIES\n'
	printf '  %-5s %-9s %-39s %-30s %s\n' LINE STATE ADDRESS NAME GROUP
	for ((i = 0; i < ${#E_LN[@]}; i++)); do
		st=on
		((E_ON[i])) || st=off
		[[ ${E_FL[$i]} != ok ]] && st=${E_FL[$i]}
		g=""
		((E_G[i] >= 0)) && g=${G_NAME[${E_G[$i]}]}
		printf '  %-5s %-9s %-39s %-30s %s\n' "${E_LN[$i]}" "$st" "${E_IP[$i]}" "${E_NM[$i]}" "$g"
	done
	if ((${#G_NAME[@]})); then
		printf '\n  GROUPS AND RUNS\n'
		printf '  %-24s %-8s %-8s %s\n' NAME NAMES ON LINES
		for ((i = 0; i < ${#G_NAME[@]}; i++)); do
			n=${G_NAME[$i]}
			[[ ${G_KIND[$i]} == run ]] && n+=" (run)"
			((G_FOLD[i] == 1)) && n+=" (folded)"
			printf '  %-24s %-8s %-8s %s-%s\n' "$n" "${G_N[$i]}" "${G_ON[$i]}" "${G_S[$i]}" "${G_E[$i]}"
		done
	fi
	if ((${#X_LN[@]})); then
		printf '\n  PROBLEMS\n'
		for ((i = 0; i < ${#X_LN[@]}; i++)); do
			printf '  line %-5s %-9s %s\n' "${X_LN[$i]}" "${X_KIND[$i]}" "${X_TXT[$i]}"
		done
	fi
	if ((${#M_IP[@]})); then
		printf '\n  MISSING DEFAULTS\n'
		for ((i = 0; i < ${#M_IP[@]}; i++)); do printf '  %s %s\n' "${M_IP[$i]}" "${M_NM[$i]}"; done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh hosts in a terminal for the interactive UI."
	return 0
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
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'hosts: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'hosts: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'hosts: ./cli.sh hosts --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="HOSTS MANAGER"
	TUI_DWG="HST-008"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	hosts_default
	sys_defaults

	init_term
	refresh_size
	trap 'bg_cleanup; rm -rf "$SCAN_DIR"; restore_term' EXIT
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
	--check) # never fall through to the list: its exit 0 would read as "ok"
		printf 'hosts: nothing to check here (no --check)\n' >&2
		exit 3
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli hosts "$@"
			exit $?
		fi
		printf 'hosts: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
