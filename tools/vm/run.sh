#!/usr/bin/env bash
# ============================================================================
#  VM MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Guests of libvirt, Proxmox, LXD / Incus, Podman, Multipass and Hyper-V.
#  Sheets 01 guests   02 snapshots   03 storage   04 networks   05 host
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter / o  console of a running guest, else its definition
#         t start / shut down   K force off   R reboot   A autostart
#         i snapshot or clone   U revert to a snapshot   x resize CPU / memory
#         d delete a snapshot or a guest (its disks are a second question)
#         e edit the definition   v view
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list   plain table (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    LIBVIRT_DEFAULT_URI (default qemu:///system), VM_WAIT (seconds to
#         wait for a guest to shut down, 60)
#  Needs  one of virsh, qm / pct, incus, lxc, podman, multipass, Hyper-V
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "VM Manager needs bash."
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

# Shared libraries, resolved from this script (never $PWD). A lone copy of this
# folder still prints its table with --list; only the TUI needs lib/tui.sh.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/check.sh
[[ -r ${SCRIPT_DIR}/../../lib/check.sh ]] && . "${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/files.sh
[[ -r ${SCRIPT_DIR}/../../lib/files.sh ]] && . "${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/docker.sh
[[ -r ${SCRIPT_DIR}/../../lib/docker.sh ]] && . "${SCRIPT_DIR}/../../lib/docker.sh"
WF_DIR="${SCRIPT_DIR}/backups" # lib/files.sh

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() { shift && "$@"; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 guests  1 snapshots  2 storage  3 networks  4 host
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
TUI_NAME="VM Manager"
SUBTITLE="virtual machines and system containers, whoever runs them"
SHEET_FULL=(GUESTS SNAPSHOTS STORAGE NETWORKS HOST)
SHEET_ABBR=(GUESTS SNAPS STORE NETS HOST)
SHEET_COUNTED=(1 1 1 1 0)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="view"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)
FX=${VM_FIXTURES:-} # recorded output instead of the programs (tools/vm/AGENTS.md)
LV_URI=${VIRSH_DEFAULT_CONNECT_URI:-${LIBVIRT_DEFAULT_URI:-qemu:///system}}
WAIT_N=${VM_WAIT:-60}
[[ $WAIT_N =~ ^[1-9][0-9]{0,3}$ ]] || WAIT_N=60
KINDS="libvirt proxmox lxd incus podman multipass hyperv"

H_CPU="" H_KB=""
B_KIND=() B_VER=() B_ST=() B_LOC=() B_CPU=() B_KB=() B_NOTE=()
G_B=() G_ID=() G_NAME=() G_TYPE=() G_ST=() G_CPU=() G_KB=() G_AUTO=() G_IPS=() G_OS=() G_POD=() G_FLAG=() G_NS=()
D_G=() D_DEV=() D_KIND=() D_PATH=() D_KB=() D_FLAG=()
S_G=() S_ID=() S_NAME=() S_WHEN=() S_UP=() S_ST=() S_CUR=() S_DESC=()
P_B=() P_KIND=() P_POOL=() P_NAME=() P_ST=() P_CAP=() P_USED=() P_PATH=() P_TYPE=() P_BY=()
N_B=() N_NAME=() N_ST=() N_TYPE=() N_BR=() N_SUB=() N_ID=()
HR_KIND=() HR_NAME=() HR_VAL=() HR_CODE=() HR_TEXT=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

kind_label() { # kind -> KL
	case $1 in
	proxmox) KL=Proxmox ;;
	lxd) KL=LXD ;;
	incus) KL=Incus ;;
	podman) KL=Podman ;;
	multipass) KL=Multipass ;;
	hyperv) KL=Hyper-V ;;
	*) KL=$1 ;;
	esac
}

# --- Parsers (stdin -> lines; tested on recorded output) -------------------------
# Fields are separated by "|"; one inside a value becomes "!". Lines:
#   H|cpus|KB                                               this machine
#   B|kind|version|state|local|cpus|KB|note                 state: up partial denied down none
#   G|kind|id|name|type|state|cpus x100|KB|autostart|ips|os|pod|flags
#   D|kind|guest id|device|kind|path|KB|flags               kind: disk cdrom backing mount
#   S|kind|guest id|id|name|when|parent|state|current|description
#   P|kind|pool or volume|pool|name|state|KB|used KB|path|type
#   N|kind|name|state|type|bridge|subnet|id
# M|kind|id|mac addresses (to find an address in the neighbour table) and
# A|mac|address are used up by scan_clean.
AWK_LIB='
function c(s) { gsub(/\|/, "!", s); return s }
function when(t,   z, e, doe, y, doy, mp, d, m) { # epoch -> text, UTC
	if (t !~ /^[0-9]+$/) return ""
	z = int(t / 86400) + 719468; e = int(z / 146097); doe = z - e * 146097
	y = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
	doy = doe - (365 * y + int(y / 4) - int(y / 100)); mp = int((5 * doy + 2) / 153)
	d = doy - int((153 * mp + 2) / 5) + 1; m = mp < 10 ? mp + 3 : mp - 9
	return sprintf("%04d-%02d-%02d %02d:%02d UTC", y + e * 400 + (m <= 2), m, d, int(t % 86400 / 3600), int(t % 3600 / 60))
}
function kb(v,   n, u) { # "512MiB", "2GB", "32G", "64.00 MiB", plain bytes -> KB
	if (v !~ /^[0-9]/) return ""
	n = v + 0; u = v; gsub(/[0-9. ]/, "", u)
	if (u ~ /^[Kk]/) return n
	if (u ~ /^[Mm]/) return n * 1024
	if (u ~ /^[Gg]/) return n * 1048576
	if (u ~ /^[Tt]/) return n * 1073741824
	if (u ~ /^[Pp]/) return n * 1099511627776
	return u == "" || u ~ /^[Bb]/ ? n / 1024 : ""
}
function un(s) { # the inside of a JSON string
	gsub(/\\u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]|\\[bfnrt]/, "?", s)
	gsub(/\\"/, "\"", s); gsub(/\\\//, "/", s); gsub(/\\\\/, "\\", s)
	return c(s)
}
'

# virsh, several commands in one process, with "MARK section uuid" lines between.
LV_AWK=$AWK_LIB'
function ent(s) { gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "\047", s); gsub(/&amp;/, "\\&", s); return s }
function at(s, k,   i, q, r) {
	i = index(s, " " k "="); if (!i) return ""
	r = substr(s, i + length(k) + 2); q = substr(r, 1, 1); r = substr(r, 2)
	return c(ent(substr(r, 1, index(r, q) - 1)))
}
function txt(s) { sub(/^[^>]*>/, "", s); sub(/<\/[^<]*$/, "", s); return c(ent(s)) }
function val(s) { sub(/^[^:]*:[ \t]*/, "", s); sub(/[ \t]+$/, "", s); return c(s) }
function st(s) {
	return s ~ /^(running|idle|blocked)$/ ? "running" : s ~ /^(paused|pmsuspended)$/ ? "paused" : s == "shut off" ? "stopped" : s == "in shutdown" ? "stopping" : s == "crashed" ? "crashed" : "unknown"
}
function flush(   i, f) {
	if (obj != "" && name == "") miss++
	if (obj == "DOM" && name != "") {
		f = flag
		if (I["Persistent"] == "no") f = f " transient"
		if (I["Managed save"] == "yes") f = f " saved"
		print "G|libvirt|" id "|" name "|vm|" st(I["State"]) "|" cpu * 100 "|" mem "|" (I["Autostart"] ~ /^enable/ ? 1 : 0) "|" ips "|" os "||" f
		print "M|libvirt|" id "|" macs
		for (i = 1; i <= nd; i++) print "D|libvirt|" id "|" dt[i] "|" dk[i] "|" dp[i] "|" (dt[i] in cap ? cap[dt[i]] / 1024 : "") "|" df[i]
		for (i = 1; i <= ns; i++) print "S|libvirt|" id "|" sn[i] "|" sn[i] "|" sw[i] "|" sp[i] "|" ss[i] "|" (sn[i] == cur) "|"
	} else if (obj == "POOL" && name != "") {
		print "P|libvirt|pool|" name "|" name "|" I["State"] "|" kb(I["Capacity"]) "|" kb(I["Allocation"]) "|" path "|" ptype
		for (i = 1; i <= nd; i++) print "P|libvirt|volume|" name "|" dt[i] "||" df[i] "|" cap[i] "|" dp[i] "|" dk[i]
	} else if (obj == "NET" && name != "")
		print "N|libvirt|" name "|" (I["Active"] == "yes" ? "active" : "inactive") "|" (ptype == "" ? "isolated" : ptype) "|" c(br) "|" path "|" id
}
function reset() {
	split("", I); split("", cap); name = ips = os = macs = flag = cur = path = ptype = br = ""; nd = ns = 0; cpu = mem = ""; deep = disk = 0
}
$1 == M {
	if ($2 == "DOM" || $2 == "POOL" || $2 == "NET" || $2 == "END") { flush(); reset(); obj = $2 == "END" ? "" : $2; id = $3 }
	sec = $2; at0 = NR
	next
}
sec == "VER" { if (/^Running hypervisor:/) ver = val($0); else if (/^CPU\(s\):/) hcpu = $2; else if (/^Memory size:/) hkb = $3; next }
sec == "DOM" || sec == "POOL" || sec == "NET" {
	if (/^Name:/) name = val($0)
	else if (/^[A-Z][A-Za-z ()]*:/) { k = $0; sub(/:.*/, "", k); I[k] = val($0) }
	next
}
sec == "XML" {
	if (/^  <vcpu/) { cpu = at($0, "current"); if (cpu == "") cpu = txt($0) + 0 }
	else if (/^  <currentMemory/ || (/^  <memory / && mem == "")) mem = txt($0) + 0
	else if (/^    <type arch=/) { if (os == "") os = at($0, "arch") }
	else if (/<libosinfo:os id=/) { os = at($0, "id"); sub(/^https?:\/\//, "", os) }
	else if (/^    <nvram/) flag = flag " nvram"
	else if (/^    <tpm/) flag = flag " tpm"
	else if (/<target type=.virtio. name=.org\.qemu\.guest_agent\.0/) flag = flag " agent"
	else if (/^    <disk /) { nd++; disk = 1; deep = 0; dk[nd] = at($0, "device"); dt[nd] = dp[nd] = df[nd] = ""; if (dk[nd] == "") dk[nd] = "disk" }
	else if (/^    <\/disk>/) disk = 0
	else if (disk && /<(backingStore|mirror)/ && !/\/>/) deep++
	else if (disk && /<\/(backingStore|mirror)>/) deep--
	else if (disk && /<source /) {
		p = at($0, "file"); if (p == "") p = at($0, "dev"); if (p == "") p = at($0, "volume"); if (p == "") p = at($0, "name"); if (p == "") p = at($0, "dir")
		if (!deep) dp[nd] = p
		else if (p != "") print "D|libvirt|" id "||backing|" p "||"
	}
	else if (disk && !deep && /^      <target /) dt[nd] = at($0, "dev")
	else if (disk && !deep && /^      <(readonly|shareable)\/>/) df[nd] = df[nd] " kept"
	else if (/^      <mac address=/) macs = macs " " at($0, "address")
	next
}
sec == "BLK" { if ($2 ~ /^[0-9]+$/) cap[$1] = $2; next }
sec == "IF" { if ($3 ~ /^ipv[46]$/) { a = $4; sub(/\/.*/, "", a); if (index(" " ips " ", " " a " ") == 0) ips = ips (ips == "" ? "" : " ") c(a) } next }
sec == "CUR" { if (cur == "") cur = c($0); next }
sec == "SNAP" {
	if (!match($0, / [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] [+-][0-9]+ +/)) next
	n = substr($0, 1, RSTART - 1); gsub(/^ +| +$/, "", n)
	r = substr($0, RSTART + RLENGTH); gsub(/ +$/, "", r)
	sn[++ns] = c(n); sw[ns] = substr($0, RSTART + 1, 16); ss[ns] = r; sub(/ .*/, "", ss[ns]); sub(/^[^ ]+ */, "", r); sp[ns] = c(r)
	next
}
sec == "PXML" { if (/^<pool type=/) ptype = at($0, "type"); else if (/^    <path>/) path = txt($0); next }
sec == "NXML" {
	if (/^  <forward /) ptype = at($0, "mode")
	else if (/^  <bridge /) br = at($0, "name")
	else if (/^  <ip /) { p = at($0, "netmask"); if (p == "") p = at($0, "prefix"); path = path (path == "" ? "" : " ") at($0, "address") "/" p }
	next
}
sec == "VOL" {
	if (NR - at0 < 3 || $0 ~ /^ *$/) next
	l = $0; sub(/^ /, "", l); n = split(l, w, /   +/)
	if (n < 5) next
	nd++; dt[nd] = c(w[1]); dp[nd] = c(w[2]); dk[nd] = c(w[3]); df[nd] = kb(w[4]); cap[nd] = kb(w[5])
}
END { flush(); print "V|" c(ver) "|" hcpu "|" hkb "|" (sec == "END") "|" miss + 0 }
'

# The config files of Proxmox (sections: the current state, [PENDING], one per
# snapshot), after the output of qm list or pct list. -v t=vm|ct
PV_AWK=$AWK_LIB'
function opt(s, k,   n, i, a) { n = split(s, a, ","); for (i = 1; i <= n; i++) if (index(a[i], k "=") == 1) return substr(a[i], length(k) + 2); return "" }
function flush(   cpu) {
	if (id == "") return
	if (snap != "") { print "S|proxmox|" id "|" snap "|" snap "|" when(K["snaptime"]) "|" c(K["parent"]) "|" ("vmstate" in K ? "with memory" : "disks only") "|" (snap == cur) "|" desc; return }
	if (sec) return
	cur = K["parent"]
	if (t == "ct") cpu = K["cores"]
	else { cpu = (K["cores"] == "" ? 1 : K["cores"]) * (K["sockets"] == "" ? 1 : K["sockets"]); if (K["vcpus"] + 0) { cpu = K["vcpus"] + 0; flag = flag " vcpus" } }
	mem = K["memory"]; sub(/^current=/, "", mem); sub(/,.*/, "", mem); if (mem == "") mem = 512
	if (K["template"] == 1) flag = flag " template"
	if (K["protection"] == 1) flag = flag " protected"
	if (K["lock"] != "") flag = flag " lock:" c(K["lock"])
	s = ST[id]; s = s ~ /^(running|stopped|paused)$/ ? s : s == "suspended" || s == "prelaunch" ? "paused" : s == "" ? "unknown" : c(s)
	G = "G|proxmox|" id "|" c(t == "ct" ? K["hostname"] : K["name"]) "|" t "|" s "|" (cpu == "" ? "" : cpu * 100) "|" mem * 1024 "|" (K["onboot"] == 1) "|" ips "|" c(K["ostype"]) "||"
	M = "M|proxmox|" id "|" macs
}
function done() { flush(); if (G != "") { print G flag (pend ? " pending" : "") (K0 > 1 ? " sockets:" K0 : ""); print M }; G = ""; id = "" }
function start() { split("", K); snap = ""; sec = 0; desc = "" }
FNR == 1 && FILENAME != "-" { done(); start(); id = FILENAME; sub(/^.*\//, "", id); sub(/\.conf$/, "", id); flag = ips = macs = cur = ""; pend = 0; K0 = 1 }
FILENAME == "-" { if ($1 ~ /^[0-9]+$/) ST[$1] = t == "ct" ? $2 : $3; next }
/^\[/ {
	flush(); start()
	sec = 1; snap = $0; gsub(/^\[|\][ \t\r]*$/, "", snap)
	if (snap == "PENDING") { snap = ""; sec = 2 } else if (snap ~ /^special:/) snap = ""
	snap = c(snap)
	next
}
/^#/ { if (snap != "") { d = substr($0, 2); gsub(/%3A/, ":", d); gsub(/%0A/, " ", d); desc = desc (desc == "" ? "" : " ") c(d) } next }
/^[a-z][a-z0-9_]*:/ {
	k = $0; sub(/:.*/, "", k); v = $0; sub(/^[^:]*:[ \t]*/, "", v); sub(/[ \t\r]+$/, "", v)
	if (sec == 2) { pend = 1; next }
	K[k] = v
	if (sec) next
	if (k == "sockets") K0 = v + 0
	if (k ~ /^net[0-9]+$/) {
		m = t == "ct" ? opt(v, "hwaddr") : v
		if (t == "vm") { sub(/,.*/, "", m); sub(/^[^=]*=/, "", m) }
		macs = macs " " c(m)
	}
	if (k ~ /^(net|ipconfig)[0-9]+$/ && (x = opt(v, "ip")) ~ /^[0-9]/) { sub(/\/.*/, "", x); ips = ips (ips == "" ? "" : " ") c(x) }
	if (k ~ /^(scsi|sata|virtio|ide|efidisk|tpmstate|unused|mp)[0-9]+$/ || k == "rootfs") {
		p = v; sub(/,.*/, "", p); sub(/^(file|volume)=/, "", p)
		if (p == "none") next
		print "D|proxmox|" id "|" k "|" (v ~ /media=cdrom/ ? "cdrom" : p ~ /^\// ? "mount" : "disk") "|" c(p) "|" kb(opt(v, "size")) "|"
	}
}
END { done() }
'

# LXD and Incus: `list --all-projects --format json` through UT_FLAT_AWK. Only the
# keys named here are kept: the config also holds cloud-init data and passwords.
LX_AWK=$AWK_LIB'
function cpus(v,   n, a, i, r, x) { # "2", "0-3", "0,2-3"
	if (v == "") return ""
	if (v ~ /^[0-9]+$/) return v * 100
	n = split(v, a, ",")
	for (i = 1; i <= n; i++) { if (a[i] !~ /^[0-9]+(-[0-9]+)?$/) return ""; x = split(a[i], r, "-"); n2 += x == 2 ? r[2] - r[1] + 1 : 1 }
	i = n2; n2 = 0
	return i * 100
}
function flush(   id, s, i) {
	if (F["name"] == "") return
	id = (F["project"] == "" ? "default" : F["project"]) "/" F["name"]
	s = tolower(F["status"]); s = s == "frozen" ? "paused" : s ~ /^(running|stopped|error|starting|stopping)$/ ? s : "unknown"
	print "G|" B "|" id "|" F["name"] "|" (F["type"] == "virtual-machine" ? "vm" : "ct") "|" s "|" cpus(F["expanded_config.limits.cpu"]) "|" kb(F["expanded_config.limits.memory"]) "|" (F["expanded_config.boot.autostart"] == "true") "|" ips "|" F["expanded_config.image.description"] "|" (id ~ /^default\// ? "" : F["project"]) "|" (F["ephemeral"] == "true" ? " ephemeral" : "") (F["expanded_config.limits.cpu"] ~ /[-,]/ ? " pinned" : "")
	for (i in dev) if (T[i, "type"] == "disk") print "D|" B "|" id "|" i "|" (T[i, "pool"] != "" && T[i, "source"] == "" ? "disk" : "mount") "|" (T[i, "pool"] == "" ? "" : T[i, "source"] == "" ? "its own, in the pool " T[i, "pool"] : T[i, "pool"] ":") T[i, "source"] "|" kb(T[i, "size"]) "|"
	for (i = 0; i <= ns; i++) if (S[i, "name"] != "") {
		s = S[i, "name"]; sub(/^.*\//, "", s)
		print "S|" B "|" id "|" s "|" s "|" S[i, "created_at"] "||" (S[i, "stateful"] == "true" ? "with memory" : "disks only") "||"
	}
}
{
	t = index($0, "\t"); p = substr($0, 1, t - 1); v = un(substr($0, t + 1))
	n = p; sub(/\..*/, "", n); sub(/^[0-9]+\./, "", p)
	if (n != cur) { flush(); cur = n; split("", F); split("", dev); split("", T); split("", S); ips = ""; ns = -1 }
	if (p ~ /^(name|project|status|type|ephemeral)$/ || p ~ /^expanded_config\.(limits\.(cpu|memory)|boot\.autostart|image\.description)$/) F[p] = v
	else if (p ~ /^expanded_devices\..*\.(type|path|pool|source|size)$/) {
		k = p; sub(/^.*\./, "", k); d = p; sub(/^expanded_devices\./, "", d); sub(/\.[a-z]*$/, "", d)
		dev[d] = 1; T[d, k] = v
	} else if (p ~ /^state\.network\..*\.addresses\.[0-9]+\.address$/) {
		if (v !~ /^(127\.|::1$|fe80:)/) ips = ips (ips == "" ? "" : " ") v
	} else if (p ~ /^snapshots\.[0-9]+\.(name|created_at|stateful)$/) {
		split(p, a, "."); ns = a[2] + 0
		if (a[3] == "created_at") { v = substr(v, 1, 16) " UTC"; sub(/T/, " ", v) }
		S[ns, a[3]] = v
	}
}
END { flush() }
'

# Storage pools (-v what=P), volumes (V, -v pool=), networks (N) of LXD and Incus.
LXS_AWK=$AWK_LIB'
function flush() {
	if (F["name"] == "") return
	if (what == "P") print "P|" B "|pool|" F["name"] "|" F["name"] "|" (F["status"] == "Created" || F["status"] == "" ? "active" : tolower(F["status"])) "|@" F["name"] "@||" F["config.source"] "|" F["driver"]
	else if (what == "V") { if (F["type"] == "custom" && F["name"] !~ /\//) print "P|" B "|volume|" pool "|" F["name"] "||" kb(F["config.size"]) "||" pool ":" F["name"] "|" F["content_type"] "|" u }
	else if (F["type"] != "loopback") print "N|" B "|" F["name"] "|" (F["managed"] == "true" ? "managed" : "host") "|" F["type"] "||" F["config.ipv4.address"] (F["config.ipv6.address"] == "" ? "" : " " F["config.ipv6.address"]) "|" F["name"]
}
{
	t = index($0, "\t"); p = substr($0, 1, t - 1); v = un(substr($0, t + 1))
	n = p; sub(/\..*/, "", n); sub(/^[0-9]+\./, "", p)
	if (n != cur) { flush(); cur = n; split("", F); u = "" }
	if (p ~ /^used_by\.[0-9]+$/) { sub(/^.*\//, "", v); sub(/\?.*/, "", v); u = u (u == "" ? "" : " ") v }
	else F[p] = v
}
END { flush() }
'

# Podman: "ps" lines (UT_FLAT_AWK), "I|id|…" lines of inspect, then the pods.
# Commands, labels and environments are not kept: they hold passwords.
PM_AWK=$AWK_LIB'
function st(s) {
	s = tolower(s)
	return s ~ /^(running|paused|stopping|removing|degraded|dead)$/ ? s : s ~ /^(exited|stopped|created|configured|initialized)$/ ? "stopped" : "unknown"
}
function flush(   i, pol) {
	if (F["Id"] == "") return
	if (what == "pods") { print "G|podman|" F["Id"] "|" F["Name"] "|pod|" st(F["Status"]) "||||||||"; return }
	if (F["IsInfra"] == "true") return
	pol = R[F["Id"]]
	print "G|podman|" F["Id"] "|" F["Names.0"] "|ct|" st(F["State"]) "|" CP[F["Id"]] "|" ME[F["Id"]] "|" (pol ~ /^(always|unless-stopped)$/) "|" IP[F["Id"]] "|" F["Image"] "|" F["Pod"] "|" (F["AutoRemove"] == "true" ? " ephemeral" : "")
	print "M|podman|" F["Id"] "|" MA[F["Id"]]
	for (i = 0; ("Mounts." i) in F; i++) print "D|podman|" F["Id"] "|" i "|mount|" F["Mounts." i] "||"
}
/^I\|/ {
	split($0, a, "|"); CP[a[2]] = a[3] ? int(a[3] / 10000000) : ""; ME[a[2]] = a[4] ? int(a[4] / 1024) : ""; R[a[2]] = a[5]
	n = split(a[6], b, " ")
	for (i = 1; i <= n; i++) if (b[i] ~ /^([0-9a-f][0-9a-f]:)+[0-9a-f][0-9a-f]$/ && length(b[i]) == 17) MA[a[2]] = MA[a[2]] " " b[i]; else IP[a[2]] = IP[a[2]] (IP[a[2]] == "" ? "" : " ") b[i]
	next
}
/^WHAT / { flush(); split("", F); cur = ""; what = $2; next }
{
	t = index($0, "\t"); p = substr($0, 1, t - 1); v = un(substr($0, t + 1))
	n = p; sub(/\..*/, "", n); sub(/^[0-9]+\./, "", p)
	if (n != cur) { flush(); cur = n; split("", F) }
	F[p] = v
}
END { flush() }
'

PMS_AWK=$AWK_LIB'
function flush() {
	if (what == "N") { if (F["name"] != "") print "N|podman|" F["name"] "|" (F["internal"] == "true" ? "internal" : "active") "|" F["driver"] "|" F["network_interface"] "|" F["subnets.0.subnet"] (F["subnets.1.subnet"] == "" ? "" : " " F["subnets.1.subnet"]) "|" F["name"] }
	else if (F["Name"] != "") print "P|podman|volume|volumes|" F["Name"] "|" (F["Anonymous"] == "true" ? "anonymous" : "named") "|||" F["Mountpoint"] "|" F["Driver"]
}
{
	t = index($0, "\t"); p = substr($0, 1, t - 1); v = un(substr($0, t + 1))
	n = p; sub(/\..*/, "", n); sub(/^[0-9]+\./, "", p)
	if (n != cur) { flush(); cur = n; split("", F) }
	F[p] = v
}
END { flush() }
'

# multipass: "list", then "info" and "list --snapshots", each after a WHAT line.
MP_AWK=$AWK_LIB'
function st(s) {
	s = tolower(s)
	return s ~ /^(running|stopped|starting|deleted)$/ ? s : s == "suspended" ? "paused" : s == "restarting" ? "starting" : s ~ /^(delayed shutdown|suspending)$/ ? "stopping" : "unknown"
}
function inst(   i) { if (N[cur, "name"] != "") O[++no] = cur }
/^WHAT / { what = $2; next }
{
	t = index($0, "\t"); p = substr($0, 1, t - 1); v = un(substr($0, t + 1)); n = split(p, a, ".")
	if (what == "list" && a[1] == "list") {
		if (a[3] == "name") O[++no] = v
		L[a[2], a[3] (n > 3 ? "." a[4] : "")] = v
	} else if (what == "info" && a[1] == "info") I[a[2], substr(p, length(a[2]) + 7)] = v
	else if (what == "snaps" && a[1] == "info" && n == 4) { if (!((a[2], a[3]) in Q)) { Q[a[2], a[3]] = 1; sg[++ns] = a[2]; sn[ns] = a[3] } I2[a[2], a[3], a[4]] = v }
}
END {
	for (i = 1; i <= no; i++) {
		x = O[i]; ips = ""
		for (k = 0; (k2 = L[i - 1, "ipv4." k]) != ""; k++) ips = ips (k ? " " : "") k2
		mem = I[x, "memory.total"]
		cpu = I[x, "cpu_count"]
		print "G|multipass|" x "|" x "|vm|" st(L[i - 1, "state"]) "|" (cpu ~ /^[0-9]+$/ ? cpu * 100 : "") "|" (mem == "" ? "" : mem / 1024) "||" ips "|" L[i - 1, "release"] "||"
		if ((d = I[x, "disks.sda1.total"]) != "") print "D|multipass|" x "|sda1|disk||" d / 1024 "|"
	}
	for (i = 1; i <= ns; i++) print "S|multipass|" sg[i] "|" sn[i] "|" sn[i] "||" I2[sg[i], sn[i], "parent"] "|disks only||" I2[sg[i], sn[i], "comment"]
}
'

# Hyper-V, everything in one PowerShell process. No double quote may stand in it.
HV_PS='
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
function c($s) { ([string]$s).Replace("|", "!").Replace([char]10, [char]32).Replace([char]13, [char]32) }
function o { ($args | ForEach-Object { c $_ }) -join "|" }
try {
  if (-not (Get-Service vmms -ErrorAction SilentlyContinue)) { o E none "the Hyper-V service (vmms) is not installed"; return }
  $me = [Security.Principal.WindowsIdentity]::GetCurrent()
  $adm = (New-Object Security.Principal.WindowsPrincipal $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $adm -and -not ($me.Groups | Where-Object { $_.Value -eq "S-1-5-32-578" })) { o E denied "only an administrator or a member of Hyper-V Administrators sees the guests: start the toolbox from such a terminal"; return }
  $h = Get-VMHost
  $ver = (Get-Module Hyper-V | Select-Object -First 1).Version
  $vms = @(Get-VM)
  foreach ($v in $vms) {
    $st = switch -regex ([string]$v.State) { "^Running" { "running" } "^(Paused|Saved|FastSaved)$" { "paused" } "^Off" { "stopped" } "^(Starting|Resuming)" { "starting" } "^(Stopping|Saving|Pausing)" { "stopping" } default { "unknown" } }
    $ad = @($v.NetworkAdapters)
    $ip = ($ad | ForEach-Object { $_.IPAddresses } | Where-Object { $_ -and $_ -notlike "fe80:*" }) -join " "
    $f = ""
    if ($v.DynamicMemoryEnabled) { $f += " dynamic" }
    if ([string]$v.State -like "*Saved") { $f += " saved" }
    if ($v.Name -eq "DockerDesktopVM") { $f += " docker" }
    o G hyperv $v.Id $v.Name vm $st ($v.ProcessorCount * 100) ([int64]($v.MemoryStartup / 1KB)) ([int]([string]$v.AutomaticStartAction -ne "Nothing")) $ip ("generation " + $v.Generation) "" $f
    foreach ($d in @($v.HardDrives)) {
      $n = ""; if ($d.Path -and (Test-Path -LiteralPath $d.Path)) { $n = [int64]((Get-Item -LiteralPath $d.Path).Length / 1KB) }
      o D hyperv $v.Id ([string]$d.ControllerType + $d.ControllerNumber + ":" + $d.ControllerLocation) disk $d.Path $n ""
    }
    foreach ($d in @($v.DVDDrives)) { if ($d.Path) { o D hyperv $v.Id dvd cdrom $d.Path "" "" } }
  }
  if ($vms.Count) { foreach ($s in @(Get-VMSnapshot -VM $vms)) {
    o S hyperv $s.VMId $s.Id $s.Name ($s.CreationTime.ToString("yyyy-MM-dd HH:mm")) $s.ParentSnapshotName ([string]$s.SnapshotType) ([int]($s.Id -eq ($vms | Where-Object Id -eq $s.VMId).ParentSnapshotId)) ""
  } }
  foreach ($n in @(Get-VMSwitch)) { o N hyperv $n.Name active ([string]$n.SwitchType).ToLower() $n.NetAdapterInterfaceDescription "" $n.Id }
  o P hyperv pool disks $h.VirtualHardDiskPath active "" "" $h.VirtualHardDiskPath folder
  o B hyperv $ver up 1 $h.LogicalProcessorCount ([int64]($h.MemoryCapacity / 1KB)) ""
} catch { o E down $_.Exception.Message }
'
HV_PS=${HV_PS//\"/\'}

# --- Scanning -----------------------------------------------------------------
# Each backend is asked in a process of its own, with a time limit, and answers
# with its B line whatever happens: one that fails never hides the others.
SD=""
NT=""
scan_fx() { # name seconds cmd… -> the files name and name.err in SD
	local f="$SD/$1" s=$2
	shift 2
	if [[ -n $FX ]]; then
		[[ -r $FX/${f##*/} ]] && cat "$FX/${f##*/}" >"$f"
		return
	fi
	ut_tmo "$s" nt_nopc "$@" </dev/null >"$f" 2>"$f.err"
}
scan_has() { # program… : one of them is here (with fixtures: their recorded output is)
	local p
	for p; do
		if [[ -n $FX ]]; then [[ -e $FX/has.$p ]] && return 0; else command -v "$p" >/dev/null 2>&1 && return 0; fi
	done
	return 1
}
scan_why() { # name… -> WHY, WST (denied | down) from what the program said
	local l n
	WHY="" WST=down
	for n; do
		[[ -r $SD/$n.err ]] || continue
		while IFS= read -r l; do
			[[ -n ${l//[[:space:]]/} && $l != *"first time running"* ]] || continue
			WHY+="${WHY:+ }${l//|/!}"
		done <"$SD/$n.err"
		[[ -n $WHY ]] && break
	done
	WHY=${WHY:0:300}
	case $WHY in *[Pp]ermission* | *denied* | *authentication* | *"not authorized"* | *"run as root"*) WST=denied ;; esac
	[[ -n $WHY ]] || WHY="it gave no answer"
}
scan_bad() { # kind version name… : the B line of a backend that did not answer
	local k=$1 v=$2
	shift 2
	scan_why "$@"
	printf 'B|%s|%s|%s|1|||%s\n' "$k" "$v" "$WST" "$WHY"
}
scan_part() { # what name… : a second question failed; say so beside the rest
	local w=$1
	shift
	scan_why "$@"
	NT+="${NT:+; }$w not read: $WHY"
}

scan_libvirt() {
	local M="@$RANDOM$RANDOM$RANDOM" u s="" k loc=1 v cpu kb whole miss
	scan_fx lv1 20 virsh --connect "$LV_URI" "echo UP; list --all --uuid; echo POOLS; pool-list --all --uuid; echo NETS; net-list --all --uuid"
	if ! grep -q '^UP' "$SD/lv1" 2>/dev/null; then
		scan_bad libvirt "" lv1
		return
	fi
	[[ -n $FX && -r $FX/mark ]] && M=$(<"$FX/mark")
	k=DOM
	while read -r u; do
		case $u in
		POOLS) k=POOL ;;
		NETS) k=NET ;;
		*-*-*-*-*)
			[[ $u =~ ^[0-9a-f-]{36}$ ]] || continue
			s+="echo $M $k $u; "
			case $k in
			DOM) s+="dominfo $u; echo $M XML; dumpxml $u; echo $M BLK; domblkinfo $u --all; echo $M IF; domifaddr $u; domifaddr $u --source arp; echo $M SNAP; snapshot-list $u --parent; echo $M CUR; snapshot-current $u --name; " ;;
			POOL) s+="pool-info $u; echo $M PXML; pool-dumpxml $u; echo $M VOL; vol-list $u --details; " ;;
			NET) s+="net-info $u; echo $M NXML; net-dumpxml $u; " ;;
			esac
			;;
		esac
	done <"$SD/lv1"
	scan_fx lv2 60 virsh --connect "$LV_URI" "echo $M VER; version; nodeinfo; ${s}echo $M END"
	LC_ALL=C awk -v M="$M" "$LV_AWK" "$SD/lv2" >"$SD/lv3"
	grep -v '^V|' "$SD/lv3"
	IFS='|' read -r _ v cpu kb whole miss < <(grep '^V|' "$SD/lv3")
	case $LV_URI in *://[!/]* | test:*) loc=0 ;; esac
	[[ $whole == 1 ]] || scan_part "the rest" lv2
	[[ ${miss:-0} == 0 ]] || NT+="${NT:+; }$miss guests, pools or networks gave no details"
	printf 'B|libvirt|%s|%s|%s|%s|%s|%s\n' "$v" "$([[ -n $NT ]] && echo partial || echo up)" "$loc" "$cpu" "$kb" "$NT"
}

PV_DIR=/etc/pve
[[ -n $FX ]] && PV_DIR=$FX/pve
scan_proxmox() {
	local f ok=0 d
	local -a c
	if [[ -z $FX ]] && ((${EUID:-1} != 0)); then
		printf 'B|proxmox||denied|1|||qm and pct work for root only: sudo ./cli.sh vm\n'
		return
	fi
	for d in "qm vm qemu-server" "pct ct lxc"; do
		# shellcheck disable=SC2086
		set -- $d
		scan_has "$1" || continue
		scan_fx "$1" 30 "$1" list || {
			scan_part "$1 guests" "$1"
			continue
		}
		ok=1 c=()
		for f in "$PV_DIR/$3"/[0-9]*.conf; do [[ -r $f ]] && c+=("$f"); done
		((${#c[@]})) && LC_ALL=C awk -v t="$2" "$PV_AWK" - "${c[@]}" <"$SD/$1"
	done
	if ((!ok)); then
		scan_bad proxmox "" qm pct
		return
	fi
	if scan_fx pvesm 30 pvesm status; then
		LC_ALL=C awk 'NR > 1 && $3 ~ /^(active|inactive|disabled)$/ { print "P|proxmox|pool|" $1 "|" $1 "|" $3 "|" ($3 == "active" ? $4 : "") "|" ($3 == "active" ? $5 : "") "||" $2 }' "$SD/pvesm"
	else scan_part storage pvesm; fi
	scan_fx pveversion 20 pveversion
	if scan_fx bridges 10 ip -br addr show type bridge; then
		LC_ALL=C awk '{ s = $3; for (i = 4; i <= NF; i++) if ($i !~ /^fe80:/) s = s " " $i; print "N|proxmox|" $1 "|" ($2 == "DOWN" ? "down" : "active") "|bridge|" $1 "|" s "|" $1 }' "$SD/bridges"
	else scan_part networks bridges; fi
	f=""
	[[ -r $SD/pveversion ]] && read -r f <"$SD/pveversion"
	f=${f#pve-manager/}
	printf 'B|proxmox|%s|%s|1|||%s\n' "${f%%/*}" "$([[ -n $NT ]] && echo partial || echo up)" "$NT"
}

scan_lx() { # lxd|incus
	local k=$1 p=incus v="" l pool cpu="" kb="" loc=1 rem
	[[ $k == lxd ]] && p=lxc
	scan_fx "$p.ver" 20 "$p" version
	while IFS= read -r l; do
		case $l in
		"Client version:"*) v=${l#*: } ;;
		"Server version:"*) [[ $l == *unreachable* ]] || v=${l#*: } ;;
		esac
	done < <(cat "$SD/$p.ver" 2>/dev/null)
	if [[ -z $v ]]; then
		printf 'B|%s||none|1|||the program lxc here is not the LXD client\n' "$k"
		return
	fi
	if ! scan_fx "$p.list" 40 "$p" list --all-projects --format json; then
		scan_bad "$k" "$v" "$p.list"
		return
	fi
	LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.list" | LC_ALL=C awk -v B="$k" "$LX_AWK"
	scan_fx "$p.remote" 10 "$p" remote get-default && read -r rem <"$SD/$p.remote" && [[ $rem != local ]] && loc=0
	if scan_fx "$p.pools" 20 "$p" storage list --format json; then
		LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.pools" | LC_ALL=C awk -v B="$k" -v what=P "$LXS_AWK" >"$SD/$p.P"
		while IFS='|' read -r _ _ _ pool _; do
			[[ $pool =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
			cpu="" kb=""
			scan_fx "$p.res.$pool" 15 "$p" query "/1.0/storage-pools/$pool/resources" &&
				IFS=' ' read -r cpu kb < <(LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.res.$pool" | LC_ALL=C awk -F '\t' '$1 == "space.total" { t = $2 } $1 == "space.used" { u = $2 } END { printf "%.0f %.0f\n", t / 1024, u / 1024 }')
			LC_ALL=C awk -v q="@$pool@||" -v r="$cpu|$kb|" '{ i = index($0, q); if (i) print substr($0, 1, i - 1) r substr($0, i + length(q)) }' "$SD/$p.P"
			if scan_fx "$p.vol.$pool" 20 "$p" storage volume list "$pool" --format json; then
				LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.vol.$pool" | LC_ALL=C awk -v B="$k" -v what=V -v pool="$pool" "$LXS_AWK"
			else scan_part "volumes of $pool" "$p.vol.$pool"; fi
		done <"$SD/$p.P"
	else scan_part storage "$p.pools"; fi
	if scan_fx "$p.nets" 20 "$p" network list --format json; then
		LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.nets" | LC_ALL=C awk -v B="$k" -v what=N "$LXS_AWK"
	else scan_part networks "$p.nets"; fi
	cpu="" kb=""
	((loc)) || { scan_fx "$p.host" 20 "$p" query /1.0/resources &&
		IFS=' ' read -r cpu kb < <(LC_ALL=C awk "$UT_FLAT_AWK" "$SD/$p.host" | LC_ALL=C awk -F '\t' '$1 == "cpu.total" { t = $2 } $1 == "memory.total" { u = $2 } END { printf "%.0f %.0f\n", t, u / 1024 }'); }
	printf 'B|%s|%s|%s|%s|%s|%s|%s\n' "$k" "$v" "$([[ -n $NT ]] && echo partial || echo up)" "$loc" "$cpu" "$kb" "$NT"
}
scan_lxd() {
	local p l
	# Ubuntu ships a script under this name that installs LXD when it is called:
	# looking must not do that.
	if [[ -z $FX ]]; then
		p=$(command -v lxc)
		if [[ $(head -c 2 "$p" 2>/dev/null | tr -d '\0') == '#!' ]] && grep -q -e lxd-installer -e 'snap install' "$p" 2>/dev/null; then
			printf 'B|lxd||none|1|||LXD is not installed (lxc is the script that would install it)\n'
			return
		fi
	fi
	scan_lx lxd
}
scan_incus() { scan_lx incus; }

scan_podman() {
	local v="" cpu="" kb="" loc=1 rootless="" ids l
	# shellcheck disable=SC2016
	if ! scan_fx pm.info 30 podman info --format '{{.Version.Version}}|{{.Host.CPUs}}|{{.Host.MemTotal}}|{{.Host.ServiceIsRemote}}|{{.Host.Security.Rootless}}' ||
		! scan_fx pm.ps 30 podman ps -a --no-trunc --format json; then
		scan_bad podman "" pm.info pm.ps
		return
	fi
	IFS='|' read -r v cpu kb loc rootless <"$SD/pm.info"
	[[ $loc == true ]] && loc=0 || loc=1
	[[ $kb =~ ^[0-9]{1,18}$ ]] && kb=$((kb / 1024))
	ids=$(LC_ALL=C awk "$UT_FLAT_AWK" "$SD/pm.ps" | tee "$SD/pm.flat" | LC_ALL=C awk -F '\t' '$1 ~ /^[0-9]+\.Id$/ && $2 ~ /^[0-9a-f]+$/ { print $2 }')
	if [[ -n $ids ]]; then
		# shellcheck disable=SC2086
		scan_fx pm.insp 40 podman container inspect --format 'I|{{.ID}}|{{.HostConfig.NanoCpus}}|{{.HostConfig.Memory}}|{{.HostConfig.RestartPolicy.Name}}|{{range .NetworkSettings.Networks}}{{.IPAddress}} {{.GlobalIPv6Address}} {{.MacAddress}} {{end}}' $ids || scan_part "limits and addresses" pm.insp
	fi
	scan_fx pm.pods 30 podman pod ps --no-trunc --format json || scan_part pods pm.pods
	{
		[[ -r $SD/pm.insp ]] && grep '^I|' "$SD/pm.insp"
		echo "WHAT ps"
		cat "$SD/pm.flat"
		echo "WHAT pods"
		[[ -r $SD/pm.pods ]] && LC_ALL=C awk "$UT_FLAT_AWK" "$SD/pm.pods"
	} | LC_ALL=C awk "$PM_AWK"
	for l in "N networks network" "V volumes volume"; do
		# shellcheck disable=SC2086
		set -- $l
		if scan_fx "pm.$3" 30 podman "$3" ls --format json; then
			LC_ALL=C awk "$UT_FLAT_AWK" "$SD/pm.$3" | LC_ALL=C awk -v what="$1" "$PMS_AWK"
		else scan_part "$2" "pm.$3"; fi
	done
	l=up
	[[ -n $NT ]] && l=partial
	[[ $rootless == true ]] && NT+="${NT:+; }only the containers of this user, root has its own"
	printf 'B|podman|%s|%s|%s|%s|%s|%s\n' "$v" "$l" "$loc" "$cpu" "$kb" "$NT"
}

scan_multipass() {
	local v="" names=() n
	scan_fx mp.ver 20 multipass version && read -r _ v <"$SD/mp.ver"
	if ! scan_fx mp.list 30 multipass list --format json; then
		scan_bad multipass "$v" mp.list
		return
	fi
	LC_ALL=C awk "$UT_FLAT_AWK" "$SD/mp.list" >"$SD/mp.flat"
	while IFS= read -r n; do [[ $n =~ ^[A-Za-z][A-Za-z0-9-]*$ ]] && names+=("$n"); done < <(LC_ALL=C awk -F '\t' '$1 ~ /^list\.[0-9]+\.name$/ { print $2 }' "$SD/mp.flat")
	if ((${#names[@]})); then
		scan_fx mp.info 40 multipass info --format json "${names[@]}" || scan_part "sizes" mp.info
		scan_fx mp.snaps 30 multipass list --snapshots --format json || scan_part snapshots mp.snaps
	fi
	{
		echo "WHAT list"
		cat "$SD/mp.flat"
		for n in info snaps; do
			echo "WHAT $n"
			[[ -r $SD/mp.$n ]] && LC_ALL=C awk "$UT_FLAT_AWK" "$SD/mp.$n"
		done
	} | LC_ALL=C awk "$MP_AWK"
	printf 'B|multipass|%s|%s|1|||%s\n' "$v" "$([[ -n $NT ]] && echo partial || echo up)" "$NT"
}

scan_hyperv() {
	scan_fx hv 60 powershell.exe -NoProfile -NonInteractive -Command "$HV_PS"
	LC_ALL=C awk -F '|' '
		{ sub(/\r$/, "") }
		$1 == "E" { print "B|hyperv||" $2 "|1|||" $3; e = 1; next }
		/^[BGDSPN]\|hyperv\|/ { print; if ($1 == "B") e = 1 }
		END { if (!e) print "B|hyperv||down|1|||PowerShell gave no whole answer" }' "$SD/hv"
}

scan_job() { scan_all "${ONLY:-}" | scan_clean; }

scan_all() { # [kind] : all backends that are here, or one
	local k here="" cpu="" kb="" f
	export LC_ALL=C # the programs answer in English
	SD=$(mktemp -d "${TMPDIR:-/tmp}/vm-scan.XXXXXX" 2>/dev/null) || return 1
	# The answers hold cloud-init data and passwords: they go whatever ends this.
	trap 'rm -rf -- "${SD:?}"' EXIT
	trap 'exit 143' INT TERM HUP
	for k in $KINDS; do
		[[ -z $1 || $1 == "$k" ]] || continue
		case $k in
		libvirt) scan_has virsh ;;
		proxmox) scan_has qm pct ;;
		lxd) scan_has lxc ;;
		hyperv) if [[ -n $FX ]]; then scan_has hyperv; else [[ -n ${SYSTEMROOT:-} && -d $SYSTEMROOT/System32/WindowsPowerShell/v1.0/Modules/Hyper-V ]]; fi ;;
		*) scan_has "$k" ;;
		esac && here+="$k "
	done
	# shellcheck disable=SC2086
	set -- $here
	prog_total $(($# + 1))
	for k; do
		{
			if [[ -z ${UT_FLAT_AWK:-} && " lxd incus podman multipass " == *" $k "* ]]; then
				printf 'B|%s||down|1|||reading it needs lib/util.sh of the toolbox\n' "$k"
			else "scan_$k"; fi >"$SD/out.$k" 2>/dev/null
			prog_step
		} &
	done
	if [[ -n $FX ]]; then
		[[ -r $FX/host ]] && read -r cpu kb <"$FX/host"
		[[ -r $FX/neigh ]] && cat "$FX/neigh"
	else
		if [[ -r /proc/meminfo ]]; then
			while read -r k f _; do [[ $k == MemTotal: ]] && kb=$f && break; done </proc/meminfo
		else
			f=$(sysctl -n hw.memsize 2>/dev/null)
			[[ $f =~ ^[0-9]{1,18}$ ]] && kb=$((f / 1024))
		fi
		cpu=${NUMBER_OF_PROCESSORS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null)}
		if (($#)) && command -v ip >/dev/null 2>&1; then
			ut_tmo 5 ip neigh show 2>/dev/null | LC_ALL=C awk '$NF != "FAILED" { for (i = 2; i < NF; i++) if ($i == "lladdr") print "A|" tolower($(i + 1)) "|" $1 }'
		fi
	fi
	printf 'H|%s|%s\n' "$cpu" "$kb"
	wait
	prog_step
	for k; do
		cat "$SD/out.$k"
		grep -q '^B|' "$SD/out.$k" || printf 'B|%s||down|1|||it could not be read\n' "$k"
	done
	# A full temporary folder cut the answers: no end line, so nobody takes them.
	echo full >"$SD/probe" 2>/dev/null && [[ -s $SD/probe ]] && printf 'Z|\n'
}

# No control character leaves the scan, every number is one, and a guest without
# an address gets the one the neighbour table has for its card.
scan_clean() {
	LC_ALL=C awk -F '|' '
	function num(i) { $i = $i ~ /^[0-9]+(\.[0-9]+)?(e\+[0-9]+)?$/ && $i < 1e15 ? sprintf("%.0f", $i) : "" }
	BEGIN { OFS = "|" }
	{ gsub(/[\001-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?") }
	$1 == "A" { ip[$2] = ip[$2] (ip[$2] == "" ? "" : " ") $3; next }
	$1 == "M" { mac[$2, $3] = tolower($4); next }
	$1 == "H" { num(2); num(3) }
	$1 == "B" { num(6); num(7) }
	$1 == "G" { num(7); num(8); num(9) }
	$1 == "D" { num(7) }
	$1 == "P" { num(7); num(8) }
	{ l[++n] = $0 }
	END {
		for (i = 1; i <= n; i++) {
			if (l[i] ~ /^G\|/) {
				$0 = l[i]
				if ($10 == "" && $6 == "running") {
					m = split(mac[$2, $3], a, " ")
					for (j = 1; j <= m; j++) if (a[j] in ip) $10 = $10 ($10 == "" ? "" : " ") ip[a[j]]
				}
				l[i] = $0
			}
			print l[i]
		}
	}'
}

scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l got=0 x y n
	H_CPU="" H_KB=""
	B_KIND=() B_VER=() B_ST=() B_LOC=() B_CPU=() B_KB=() B_NOTE=()
	G_B=() G_ID=() G_NAME=() G_TYPE=() G_ST=() G_CPU=() G_KB=() G_AUTO=() G_IPS=() G_OS=() G_POD=() G_FLAG=() G_NS=()
	D_G=() D_DEV=() D_KIND=() D_PATH=() D_KB=() D_FLAG=()
	S_G=() S_ID=() S_NAME=() S_WHEN=() S_UP=() S_ST=() S_CUR=() S_DESC=()
	P_B=() P_KIND=() P_POOL=() P_NAME=() P_ST=() P_CAP=() P_USED=() P_PATH=() P_TYPE=() P_BY=()
	N_B=() N_NAME=() N_ST=() N_TYPE=() N_BR=() N_SUB=() N_ID=()
	while IFS='|' read -r tag a b c d e f g h i j k l; do
		case $tag in
		H) H_CPU=$a H_KB=$b ;;
		B) B_KIND+=("$a") B_VER+=("$b") B_ST+=("$c") B_LOC+=("$d") B_CPU+=("$e") B_KB+=("$f") B_NOTE+=("$g") ;;
		G)
			G_B+=("$a") G_ID+=("$b") G_NAME+=("${c:-$b}") G_TYPE+=("$d") G_ST+=("$e") G_CPU+=("$f") G_KB+=("$g")
			G_AUTO+=("$h") G_IPS+=("$i") G_OS+=("$j") G_POD+=("$k") G_FLAG+=(" $l ") G_NS+=(0)
			;;
		D) D_G+=("$a $b") D_DEV+=("$c") D_KIND+=("$d") D_PATH+=("$e") D_KB+=("$f") D_FLAG+=("$g") ;;
		S) S_G+=("$a $b") S_ID+=("$c") S_NAME+=("$d") S_WHEN+=("$e") S_UP+=("$f") S_ST+=("$g") S_CUR+=("$h") S_DESC+=("$i") ;;
		P) P_B+=("$a") P_KIND+=("$b") P_POOL+=("$c") P_NAME+=("$d") P_ST+=("$e") P_CAP+=("$f") P_USED+=("$g") P_PATH+=("$h") P_TYPE+=("$i") P_BY+=("$j") ;;
		N) N_B+=("$a") N_NAME+=("$b") N_ST+=("$c") N_TYPE+=("$d") N_BR+=("$e") N_SUB+=("$f") N_ID+=("$g") ;;
		Z) got=1 ;;
		esac
	done
	((got)) || return 1
	# A snapshot and a disk belong to a guest by its index from here on.
	for ((x = 0; x < ${#G_ID[@]}; x++)); do
		y="${G_B[$x]} ${G_ID[$x]}"
		for ((n = 0; n < ${#S_G[@]}; n++)); do [[ ${S_G[$n]} == "$y" ]] && S_G[n]=$x G_NS[x]=$((G_NS[x] + 1)); done
		for ((n = 0; n < ${#D_G[@]}; n++)); do [[ ${D_G[$n]} == "$y" ]] && D_G[n]=$x; done
		if [[ ${G_TYPE[$x]} == ct && ${G_B[$x]} == podman && -n ${G_POD[$x]} ]]; then
			for ((n = 0; n < ${#G_ID[@]}; n++)); do [[ ${G_TYPE[$n]} == pod && ${G_ID[$n]} == "${G_POD[$x]}" ]] && G_POD[x]=${G_NAME[$n]}; done
		fi
	done
	for ((n = 0; n < ${#P_PATH[@]}; n++)); do
		[[ ${P_KIND[$n]} == volume && -n ${P_PATH[$n]} ]] || continue
		for ((x = 0; x < ${#D_PATH[@]}; x++)); do
			[[ ${D_PATH[$x]} == "${P_PATH[$n]}" && ${D_G[$x]} =~ ^[0-9]+$ && ${G_B[${D_G[$x]}]} == "${P_B[$n]}" ]] || continue
			y=${G_NAME[${D_G[$x]}]}
			[[ " ${P_BY[$n]} " == *" $y "* ]] || P_BY[n]+="${P_BY[$n]:+ }$y"
		done
	done
	host_rows
	return 0
}

kb_size() { # KB -> KBH, also in a lone folder without lib/tui.sh
	KBH=-
	[[ -n $1 ]] || return 0
	if [[ -n ${_TUI_LIB_LOADED:-} ]]; then kb_human "$1"; else KBH="$(($1 / 1024))M"; fi
	KBH=${KBH/.0/}
}
cpu_text() { # cpus x100 -> CT
	CT=""
	[[ -n $1 ]] || return 0
	CT=$(($1 / 100))
	(($1 % 100)) && printf -v CT '%s.%02d' "$CT" $(($1 % 100))
	return 0
}

cap_of() { # kind -> CC_CPU, CC_KB: the machine its guests run on
	local i
	CC_CPU=$H_CPU CC_KB=$H_KB
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		[[ ${B_KIND[$i]} == "$1" && ${B_LOC[$i]} == 0 ]] && CC_CPU=${B_CPU[$i]} CC_KB=${B_KB[$i]}
	done
	return 0
}
alloc() { # "" = all guests of this machine, or a kind -> AL_* (running and all, guests without a limit)
	local i k j loc
	AL_RC=0 AL_RM=0 AL_C=0 AL_M=0 AL_R=0 AL_N=0 AL_U=0
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		[[ ${G_TYPE[$i]} == pod ]] && continue
		if [[ -n $1 ]]; then [[ ${G_B[$i]} == "$1" ]] || continue; else
			loc=1
			for ((j = 0; j < ${#B_KIND[@]}; j++)); do [[ ${B_KIND[$j]} == "${G_B[$i]}" ]] && loc=${B_LOC[$j]}; done
			((loc)) || continue
		fi
		AL_N=$((AL_N + 1)) AL_C=$((AL_C + ${G_CPU[$i]:-0})) AL_M=$((AL_M + ${G_KB[$i]:-0}))
		[[ ${G_ST[$i]} == stopped || ${G_ST[$i]} == deleted ]] && continue
		AL_R=$((AL_R + 1)) AL_RC=$((AL_RC + ${G_CPU[$i]:-0})) AL_RM=$((AL_RM + ${G_KB[$i]:-0}))
		[[ -n ${G_KB[$i]} && -n ${G_CPU[$i]} ]] || AL_U=$((AL_U + 1))
	done
}

hr_add() { HR_KIND+=("$1") HR_NAME+=("$2") HR_VAL+=("$3") HR_CODE+=("$4") HR_TEXT+=("$5"); }
hr_cap() { # kind ("" = this machine), cpus, KB : what the running guests may use against what there is
	local c=g t
	alloc "$1"
	kb_size "$AL_RM"
	t=$KBH
	kb_size "$3"
	[[ -n $3 && $3 != 0 ]] && ((AL_RM > $3)) && c=r
	hr_add mem memory "$t of $KBH" "$c" "$1"
	cpu_text "$AL_RC"
	c=g
	# More virtual CPUs than real ones only means waiting; four times as many is a lot.
	[[ -n $2 ]] && ((AL_RC > $2 * 400)) && c=y
	hr_add cpu CPUs "$CT of ${2:--}" "$c" "$1"
}
host_rows() {
	local i k c t
	HR_KIND=() HR_NAME=() HR_VAL=() HR_CODE=() HR_TEXT=()
	hr_add group "THIS MACHINE" "" "" ""
	hr_cap "" "$H_CPU" "$H_KB"
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		[[ ${B_LOC[$i]} == 0 && -n ${B_KB[$i]} ]] || continue
		kind_label "${B_KIND[$i]}"
		hr_add group "THE HOST OF $KL" "" "" ""
		hr_cap "${B_KIND[$i]}" "${B_CPU[$i]}" "${B_KB[$i]}"
	done
	hr_add group BACKENDS "" "" ""
	for k in $KINDS; do
		c=d t="not installed"
		for ((i = 0; i < ${#B_KIND[@]}; i++)); do
			[[ ${B_KIND[$i]} == "$k" ]] || continue
			case ${B_ST[$i]} in
			up) c=g t="answers" ;;
			partial) c=y t="partly read" ;;
			denied) c=y t="not allowed" ;;
			down) c=r t="no answer" ;;
			esac
		done
		kind_label "$k"
		hr_add backend "$KL" "$t" "$c" "$k"
	done
}

st_code() { # state -> SC, its dot
	case $1 in
	running) SC=g ;;
	stopped | deleted) SC=d ;;
	crashed | error | dead) SC=r ;;
	*) SC=y ;;
	esac
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="asking the hypervisors…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	prog_begin
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOT
$(scan_job)
EOT
	prog_end
	LOADED=1
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	prog_end
	LOADED=1
	if ((rc == 0)) && scan_apply <"$BG_OUT"; then
		build_list
		[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
	else
		build_list
		toast "could not read the guests — press r to retry" "$RE"
	fi
	return 0
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(GUEST STATE MEMORY "CPUS:6:r" "KIND:9" "ADDRESS:39" "BOOT:4" "SNAPS:5:r" "SYSTEM:40") ;;
	1) COLH=(SNAPSHOT STATE "" "TAKEN:16" "GUEST:28" "AFTER:24" "NOTE:40") ;;
	2) COLH=(NAME USED SIZE "STATE:10" "TYPE:12" "USED BY:30" "PATH:60") ;;
	3) COLH=(NETWORK STATE TYPE "BRIDGE:30" "SUBNET:44") ;;
	4) COLH=(ITEM STATE "" "NOTE:60") ;;
	esac
}

type_text() { # guest index -> TT
	case ${G_TYPE[$1]} in ct) TT=container ;; pod) TT=pod ;; *) TT=VM ;; esac
}

row_cols() { # item index -> ROWC
	local i=$1 b=""
	case $SHEET in
	0)
		cpu_text "${G_CPU[i]}"
		type_text "$i"
		[[ ${G_AUTO[i]} == 1 ]] && b=yes
		ROWC=("$CT" "$TT" "${G_IPS[i]}" "$b" "${G_NS[i]#0}" "${G_OS[i]}")
		;;
	1) ROWC=("${S_WHEN[i]:0:16}" "${G_NAME[${S_G[i]}]}" "${S_UP[i]}" "${S_DESC[i]}") ;;
	2) ROWC=("${P_ST[i]}" "${P_TYPE[i]}" "${P_BY[i]}" "${P_PATH[i]}") ;;
	3) ROWC=("${N_BR[i]}" "${N_SUB[i]}") ;;
	4)
		[[ ${HR_KIND[i]} == backend ]] && b_of "${HR_TEXT[i]}" && b=${B_NOTE[BI]}
		ROWC=("$b")
		;;
	esac
}

b_of() { # kind -> BI ; 1 = it is not here
	for ((BI = 0; BI < ${#B_KIND[@]}; BI++)); do [[ ${B_KIND[$BI]} == "$1" ]] && return 0; done
	return 1
}

pool_pct() { # storage index -> PP ("" = not known), PC its color
	PP="" PC=d
	[[ ${P_KIND[$1]} == pool && -n ${P_CAP[$1]} && -n ${P_USED[$1]} ]] && ((P_CAP[$1] > 0)) && PP=$((P_USED[$1] * 100 / P_CAP[$1])) PC=g
	[[ -n $PP ]] && ((PP >= 85)) && PC=y
	[[ -n $PP ]] && ((PP >= 95)) && PC=r
	return 0
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0 NHEAD=0 HEAD_AT=-1
	local i b k st code nocase=0 open=0
	CNT=("${#G_ID[@]}" "${#S_ID[@]}" "${#P_NAME[@]}" "${#N_NAME[@]}" "")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	for k in $KINDS; do
		((SHEET < 4)) || break
		kind_label "$k"
		add_head "$KL"
		case $SHEET in
		0) for ((i = 0; i < ${#G_ID[@]}; i++)); do
			[[ ${G_B[$i]} == "$k" ]] || continue
			st_code "${G_ST[$i]}"
			kb_size "${G_KB[$i]}"
			type_text "$i"
			st=${G_ST[$i]}
			[[ ${G_FLAG[$i]} == *" template "* ]] && st=template SC=d
			add_row "$i" "${G_NAME[$i]}" "$st" "$SC" "$KBH" "${G_NAME[$i]} ${G_ID[$i]} $st $TT $KL ${G_IPS[$i]} ${G_OS[$i]} ${G_POD[$i]}"
		done ;;
		1) for ((i = 0; i < ${#S_ID[@]}; i++)); do
			[[ ${S_G[$i]} =~ ^[0-9]+$ ]] || continue
			b=${S_G[$i]}
			[[ ${G_B[$b]} == "$k" ]] || continue
			code=d
			[[ ${S_CUR[$i]} == 1 ]] && code=a
			add_row "$i" "${S_NAME[$i]}" "${S_ST[$i]}" "$code" "" "${S_NAME[$i]} ${G_NAME[$b]} ${S_WHEN[$i]} ${S_DESC[$i]} $KL"
		done ;;
		2)
			add_head_end
			for st in pool volume; do
				add_head "$KL ${st}s"
				for ((i = 0; i < ${#P_NAME[@]}; i++)); do
					[[ ${P_B[$i]} == "$k" && ${P_KIND[$i]} == "$st" ]] || continue
					kb_size "${P_CAP[$i]}"
					code=$KBH
					pool_pct "$i"
					if [[ -n $PP ]]; then b="$PP %"; else
						kb_size "${P_USED[$i]}"
						b=$KBH
					fi
					[[ -n ${P_BY[$i]} ]] && PC=g
					[[ ${P_KIND[$i]} == pool && ${P_ST[$i]} != active && ${P_ST[$i]} != running && ${P_ST[$i]} != disabled ]] && PC=y
					add_row "$i" "${P_NAME[$i]}" "$b" "$PC" "$code" "${P_NAME[$i]} ${P_POOL[$i]} ${P_TYPE[$i]} ${P_PATH[$i]} ${P_BY[$i]} $KL"
				done
				add_head_end
			done
			;;
		3) for ((i = 0; i < ${#N_NAME[@]}; i++)); do
			[[ ${N_B[$i]} == "$k" ]] || continue
			code=g
			case ${N_ST[$i]} in inactive | down) code=y ;; host) code=d ;; esac
			add_row "$i" "${N_NAME[$i]}" "${N_ST[$i]}" "$code" "${N_TYPE[$i]}" "${N_NAME[$i]} ${N_ST[$i]} ${N_TYPE[$i]} ${N_BR[$i]} ${N_SUB[$i]} $KL"
		done ;;
		esac
		add_head_end
	done
	if ((SHEET == 4)); then
		for ((i = 0; i < ${#HR_NAME[@]}; i++)); do
			if [[ ${HR_KIND[$i]} == group ]]; then
				((open)) && add_head_end
				add_head "${HR_NAME[$i]}"
				open=1
			else add_row "$i" "${HR_NAME[$i]}" "${HR_VAL[$i]}" "${HR_CODE[$i]}" "" "${HR_NAME[$i]} ${HR_VAL[$i]}"; fi
		done
		((open)) && add_head_end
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
	sel_skip 1
	return 0
}

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	sel_gi || return 0
	PRIM=view
	((SHEET == 2 || SHEET == 4)) && PRIM=details
	((SHEET == 0)) && [[ ${G_ST[$GI]} == running && ${G_TYPE[$GI]} != pod ]] && PRIM=console
	return 0
}

det_none() {
	if ((!LOADED)); then
		det_head "guests"
		DL+=("${TX}Asking the hypervisors…${R}")
		return
	fi
	det_head "no hypervisor here"
	dl_wrap "$TX" "None of libvirt, Proxmox, LXD, Incus, Podman, Multipass and Hyper-V was found on this machine."
	DL+=("")
	DL+=("${DI}Debian/Ubuntu  sudo apt install libvirt-daemon-system virtinst${R}")
	DL+=("${DI}Fedora         sudo dnf install @virtualization${R}")
	DL+=("${DI}containers     podman · incus (your package manager)${R}")
	DL+=("${DI}macOS          brew install multipass · podman${R}")
	DL+=("")
	dl_wrap "$DI" "WSL distros are in the wsl tool, Docker containers in the docker tool."
}

det_notes() { # the backends that could not be asked, under any pane without a selection
	local i
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		case ${B_ST[$i]} in up) continue ;; esac
		kind_label "${B_KIND[$i]}"
		dl_wrap "$YE" "$KL: ${B_NOTE[$i]}"
	done
}

det_empty() {
	if [[ -n $QUERY ]]; then
		det_head "no match"
		DL+=("${DI}nothing matches “${QUERY}”${R}" "" "${TX}Try another word, or press${R} ${B}Esc${R}" "${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0) det_head "no guests" ;;
	1) det_head "no snapshots" && dl_wrap "$TX" "i on a guest takes one." ;;
	2) det_head "no storage" ;;
	*) det_head "no networks" ;;
	esac
	det_notes
}

det_guest() {
	local i=$1 k n=0 t
	local -a w
	type_text "$i"
	kind_label "${G_B[$i]}"
	st_code "${G_ST[$i]}"
	ctl_clean t "${G_NAME[$i]}"
	det_head "$t"
	det_state "$SC" "${G_ST[$i]}"
	t=${G_FLAG[$i]}
	[[ $t == *" template "* ]] && dl_wrap "$DI" "A template: clone it, it is not started."
	[[ $t == *" transient "* ]] && dl_wrap "$YE" "Transient: it is gone when it stops."
	[[ $t == *" ephemeral "* ]] && dl_wrap "$YE" "Ephemeral: it is deleted when it stops."
	[[ $t == *" docker "* ]] && dl_wrap "$DI" "This one belongs to Docker Desktop: see the docker tool."
	[[ $t == *" lock:"* ]] && dl_wrap "$YE" "Locked by a task: ${t##* lock:}"
	[[ $t == *" pending "* ]] && dl_wrap "$YE" "Changes wait: they take effect after it was shut down and started again."
	[[ ${G_ST[$i]} == degraded ]] && dl_wrap "$YE" "Not every container of this pod runs."
	det_field kind "$TT · $KL"
	[[ ${G_B[$i]} == podman || ${G_ID[$i]} == "${G_NAME[$i]}" ]] || det_field id "${G_ID[$i]}"
	[[ ${G_TYPE[$i]} == pod ]] || {
		cpu_text "${G_CPU[$i]}"
		det_field cpus "${CT:-no limit known}"
		kb_size "${G_KB[$i]}"
		det_field memory "${KBH/#-/no limit known}"
	}
	det_list address "${G_IPS[$i]}" " "
	t=no
	[[ ${G_AUTO[$i]} == 1 ]] && t=yes
	[[ -n ${G_AUTO[$i]} ]] && det_field "at boot" "$t"
	[[ -n ${G_OS[$i]} ]] && det_long system "${G_OS[$i]}" 2
	if [[ -n ${G_POD[$i]} ]]; then
		t=project
		[[ ${G_B[$i]} == podman ]] && t=pod
		det_field "$t" "${G_POD[$i]}"
	fi
	if [[ ${G_TYPE[$i]} == pod ]]; then
		det_sub containers
		for ((k = 0; k < ${#G_ID[@]}; k++)); do
			[[ ${G_TYPE[$k]} == ct && ${G_B[$k]} == podman && ${G_POD[$k]} == "${G_NAME[$i]}" ]] && ((n++ < 40)) && det_field "${G_ST[$k]:0:8}" "${G_NAME[$k]}"
		done
	fi
	n=0
	for ((k = 0; k < ${#D_G[@]}; k++)); do
		[[ ${D_G[$k]} == "$i" && ${D_KIND[$k]} != backing && -n ${D_PATH[$k]}${D_KB[$k]} ]] || continue
		((n == 0)) && det_sub disks
		((n++ < 40)) || break
		kb_size "${D_KB[$k]}"
		t=""
		[[ $KBH != - ]] && t=" ($KBH)"
		[[ ${D_KIND[$k]} == disk ]] || t+=" ${D_KIND[$k]}"
		det_field "${D_DEV[$k]:0:8}" "${D_PATH[$k]:-the image}$t"
	done
	if ((G_NS[i])); then
		det_sub snapshots
		n=0
		for ((k = 0; k < ${#S_G[@]}; k++)); do [[ ${S_G[$k]} == "$i" ]] && ((n++ < 40)) && det_field "" "${S_NAME[$k]}  ${S_WHEN[$k]}"; done
	fi
	cta_mark
	prim_label
	st_code "${G_ST[$i]}"
	dl_cta "$SC" "${G_ST[$i]}" "$PRIM"
	case ${G_ST[$i]} in
	stopped) w=("t|start") ;;
	paused) w=("t|resume" "K|force off") ;;
	*) w=("t|shut down" "R|reboot" "K|force off") ;;
	esac
	dl_keys "${w[@]}" "i|snapshot, clone" "x|resize" "A|at boot" "e|edit" "v|view" "d|delete"
}

det_snap() {
	local i=$1 g=${S_G[$1]} k t
	ctl_clean t "${S_NAME[$i]}"
	det_head "$t"
	det_state "$([[ ${S_CUR[$i]} == 1 ]] && printf a || printf d)" "${S_ST[$i]}"
	det_field guest "${G_NAME[$g]}"
	det_field now "${G_ST[$g]}"
	det_field taken "${S_WHEN[$i]:-not told}"
	[[ -n ${S_UP[$i]} ]] && det_field after "${S_UP[$i]}"
	[[ -n ${S_DESC[$i]} ]] && det_long note "${S_DESC[$i]}" 4
	for ((k = 0, t = 0; k < ${#S_UP[@]}; k++)); do [[ ${S_G[$k]} == "$g" && ${S_UP[$k]} == "${S_NAME[$i]}" ]] && t=$((t + 1)); done
	((t)) && det_field "built on" "$t newer"
	DL+=("")
	dl_wrap "$DI" "Going back to it discards everything ${G_NAME[$g]} wrote since."
	cta_mark
	dl_keys "U|revert to it" "i|take a new one" "d|delete it" "v|view"
}

det_store() {
	local i=$1 k n=0 u=0
	ctl_clean k "${P_NAME[$i]}"
	det_head "$k"
	kind_label "${P_B[$i]}"
	det_field kind "$KL ${P_KIND[$i]}${P_TYPE[$i]:+ · ${P_TYPE[$i]}}"
	[[ -n ${P_ST[$i]} ]] && det_field state "${P_ST[$i]}"
	[[ -n ${P_PATH[$i]} ]] && det_long path "${P_PATH[$i]}" 3
	pool_pct "$i"
	if [[ -n $PP ]]; then
		det_meter_row used "$PP" "$PP %" "$PC"
		kb_size "${P_USED[$i]}"
		k=$KBH
		kb_size "${P_CAP[$i]}"
		det_field size "$k of $KBH"
	elif [[ -n ${P_CAP[$i]} ]]; then
		kb_size "${P_CAP[$i]}"
		det_field size "$KBH"
		kb_size "${P_USED[$i]}"
		det_field "on disk" "$KBH"
	fi
	if [[ ${P_KIND[$i]} == pool ]]; then
		[[ -n ${P_ST[$i]} && ${P_ST[$i]} != active && ${P_ST[$i]} != running ]] && dl_wrap "$YE" "This pool is not active: guests with disks on it do not start."
		for ((k = 0; k < ${#P_NAME[@]}; k++)); do
			[[ ${P_KIND[$k]} == volume && ${P_B[$k]} == "${P_B[$i]}" && ${P_POOL[$k]} == "${P_POOL[$i]}" ]] || continue
			n=$((n + 1)) u=$((u + ${P_CAP[$k]:-0}))
		done
		if ((n)); then
			det_field volumes "$n"
			kb_size "$u"
			((u)) && det_field promised "$KBH to its volumes"
			[[ -n ${P_CAP[$i]} ]] && ((u > P_CAP[i])) && dl_wrap "$YE" "The volumes may grow to more than the pool holds."
		fi
	else
		det_list "used by" "${P_BY[$i]}" " "
		[[ -n ${P_BY[$i]} || ${P_B[$i]} == podman ]] || dl_wrap "$DI" "No guest names it. It may still be a base image, an ISO or a backup."
	fi
	cta_mark
}

det_net() {
	local i=$1 k
	ctl_clean k "${N_NAME[$i]}"
	det_head "$k"
	kind_label "${N_B[$i]}"
	det_field kind "$KL · ${N_TYPE[$i]}"
	det_field state "${N_ST[$i]}"
	[[ -n ${N_BR[$i]} ]] && det_field bridge "${N_BR[$i]}"
	det_list subnet "${N_SUB[$i]}" " "
	[[ ${N_ST[$i]} == inactive ]] && dl_wrap "$YE" "Not active: a guest that uses it does not start."
	cta_mark
}

det_host() {
	local i=$1 k=${HR_TEXT[$1]} c
	det_head "${HR_NAME[$i]}"
	if [[ ${HR_KIND[$i]} == backend ]]; then
		det_state "${HR_CODE[$i]}" "${HR_VAL[$i]}"
		if b_of "$k"; then
			[[ -n ${B_VER[$BI]} ]] && det_field version "${B_VER[$BI]}"
			[[ $k == libvirt ]] && det_field address "$LV_URI"
			[[ -n ${B_NOTE[$BI]} ]] && dl_wrap "$YE" "${B_NOTE[$BI]}"
			alloc "$k"
			det_field guests "$AL_R of $AL_N run"
			cpu_text "$AL_C"
			det_field "all CPUs" "$CT"
			kb_size "$AL_M"
			det_field "all mem." "$KBH"
		else
			case $k in
			libvirt) dl_wrap "$DI" "apt install libvirt-daemon-system · dnf install @virtualization" ;;
			proxmox) dl_wrap "$DI" "Proxmox VE is a system of its own: proxmox.com" ;;
			lxd) dl_wrap "$DI" "snap install lxd" ;;
			hyperv) dl_wrap "$DI" "A feature of Windows Pro, Enterprise and Server." ;;
			*) dl_wrap "$DI" "Install it with your package manager: $k" ;;
			esac
		fi
	else
		if [[ -n $k ]]; then cap_of "$k"; else CC_CPU=$H_CPU CC_KB=$H_KB; fi
		alloc "$k"
		det_field running "$AL_R of $AL_N guests"
		if [[ ${HR_KIND[$i]} == mem ]]; then
			[[ -n $CC_KB && $CC_KB != 0 ]] && c=$((AL_RM * 100 / CC_KB)) && det_meter_row running "$c" "$c %" "${HR_CODE[$i]}"
			[[ -n $CC_KB && $CC_KB != 0 ]] && det_field "if all" "$((AL_M * 100 / CC_KB)) % when every guest runs"
			[[ ${HR_CODE[$i]} == r ]] && dl_wrap "$RE" "The running guests were promised more memory than there is."
		else
			[[ -n $CC_CPU && $CC_CPU != 0 ]] && det_field running "$((AL_RC / CC_CPU)) % of the CPUs" && det_field "if all" "$((AL_C / CC_CPU)) %"
			[[ ${HR_CODE[$i]} == y ]] && dl_wrap "$YE" "More than four virtual CPUs for each real one: guests wait for each other."
		fi
		((AL_U)) && dl_wrap "$DI" "$AL_U running without a known limit, not counted."
		dl_wrap "$DI" "What guests may use, not what they use now: the proc and metrics tools show that."
	fi
	cta_mark
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ((!LOADED)) || { ((${#B_KIND[@]} == 0 && SHEET < 4)); }; then
		det_none
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_guest "$GI" ;;
	1) det_snap "$GI" ;;
	2) det_store "$GI" ;;
	3) det_net "$GI" ;;
	4) det_host "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|start/stop" "R|reboot" "i|snapshot" "x|resize" "A|boot" "v|view" "e|edit" "K|force off" "d|delete") ;;
	1) KK=("U|revert" "i|new" "d|delete" "v|view") ;;
	*) KK=() ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} broken  ${R}${DI}○ off${R}"
		ST_P="  ● running  ● attention  ● broken  ○ off"
		;;
	1)
		ST_C="  ${A}●${R}${DI} the guest stands on it${R}"
		ST_P="  ● the guest stands on it"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} in use  ${R}${YE}●${R}${DI} from 85 %  ${R}${RE}●${R}${DI} from 95 %  ${R}${DI}○ no guest${R}"
		ST_P="  ● in use  ● from 85 %  ● from 95 %  ○ no guest"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${DI}○ none${R}"
		ST_P="  ● ok  ● attention  ○ none"
		;;
	esac
}

totals() { # -> TRUN, TBAD
	local i
	TRUN=0 TBAD=0
	for ((i = 0; i < ${#G_ST[@]}; i++)); do [[ ${G_ST[$i]} == running ]] && TRUN=$((TRUN + 1)); done
	for ((i = 0; i < ${#B_ST[@]}; i++)); do [[ ${B_ST[$i]} == up || ${B_ST[$i]} == none ]] || TBAD=$((TBAD + 1)); done
	return 0
}

sheet_counts() {
	totals
	CNP="$((COUNT - NHEAD)) shown  ·  ${TRUN} running"
}

header_right2() { # cols -> H2 / H2P
	local i s=""
	if ((!LOADED)); then
		H2P="guests …"
		H2="${DI}${H2P}${R}"
		return
	fi
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		[[ ${B_ST[$i]} == none ]] && continue
		kind_label "${B_KIND[$i]}"
		s+="${s:+ + }$KL"
	done
	totals
	H2P="${s:-no hypervisor}"
	H2="${DI}${H2P}${R}"
	if ((TBAD)); then
		H2P+="  ·  $TBAD not read"
		H2+="${DI}  ·  ${R}${YE}$TBAD not read${R}"
	elif [[ -n $s ]]; then
		H2P+="  ·  $TRUN running"
		H2+="${DI}  ·  ${R}${GR}$TRUN running${R}"
	fi
}

empty_msg() {
	if ((!LOADED)); then
		EMSG="asking the hypervisors…"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((${#B_KIND[@]} == 0)); then
		EMSG="no hypervisor was found here"
	else
		totals
		EMSG="nothing here"
		((TBAD)) && EMSG="not everything could be read (sheet 5)"
	fi
}

on_return() { start_scan; }

cmd_label() { # cmd… -> SHOWN, as the user would type it, secrets masked
	local w
	[[ $1 == vx ]] && shift
	SHOWN=""
	if [[ $1 == hv_run ]]; then
		SHOWN=${2//\$v/"(Get-VM -Id $HV_ID)"}
		SHOWN=${SHOWN//\$env:VMT_A/"'$HV_A'"}
		SHOWN=${SHOWN//\$env:VMT_B/"'$HV_B'"}
	elif [[ $1 == lx_put ]]; then
		SHOWN="$2 config edit ${3#*/} --project ${3%%/*} < the new text"
	else
		for w; do
			case $w in
			"" | *[[:space:]\"\'\$\>\<\|\;\&\*]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
			*) SHOWN+="$w " ;;
			esac
		done
	fi
	act_mask "${SHOWN% }"
	SHOWN=$ACT_AM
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
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      console of a running guest, else view"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}guests${R}         ${B}t${R} start / shut down ${DI}·${R} ${B}R${R} reboot ${DI}·${R} ${B}K${R} force off"
		"               ${B}i${R} snapshot or clone ${DI}·${R} ${B}x${R} resize CPU / memory"
		"               ${B}A${R} start at boot ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}v${R} view its definition"
		"               ${B}d${R} delete, its disks are a second question"
		"${A}snapshots${R}      ${B}U${R} revert ${DI}·${R} ${B}i${R} take one ${DI}·${R} ${B}d${R} delete ${DI}·${R} ${B}v${R} view"
		"${A}not here${R}       new guests from an ISO: use the hypervisor's own tool"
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

# --- The backends' commands -------------------------------------------------------
# be_cmd OP GUEST [ARG] [ARG2] -> CMD, the command (several are separated by "&&");
# 1 = this backend cannot do it, WHY says so. OPs: start resume stop kill reboot auto
# (1/0) cpus (n) mem (MB) snap (name) revert (snapshot id) snapdel (id) clone (name)
# delete (disks: 0/1) console view.
CMD=()
WHY=""
HV_ID="" HV_A="" HV_B=""
vx() { nt_nopc "$@" </dev/null; }

be_cmd() {
	local k=${G_B[$2]}
	CMD=() WHY=""
	[[ $k == lxd || $k == incus ]] && k=lx
	"cmd_$k" "$@"
	((${#CMD[@]})) && return 0
	kind_label "${G_B[$2]}"
	[[ -n $WHY ]] || WHY="$KL has no such thing"
	return 1
}

cmd_libvirt() {
	local id=${G_ID[$2]} a=${3:-}
	local -a v=(virsh --connect "$LV_URI")
	case $1 in
	start) CMD=("${v[@]}" start "$id") ;;
	resume) CMD=("${v[@]}" resume "$id") ;;
	stop) CMD=("${v[@]}" shutdown "$id") ;;
	kill) CMD=("${v[@]}" destroy "$id") ;;
	reboot) CMD=("${v[@]}" reboot "$id") ;;
	auto) if ((a)); then CMD=("${v[@]}" autostart "$id"); else CMD=("${v[@]}" autostart "$id" --disable); fi ;;
	cpus) CMD=("${v[@]}" setvcpus "$id" "$a" --config --maximum "&&" "${v[@]}" setvcpus "$id" "$a" --config) ;;
	mem) CMD=("${v[@]}" setmaxmem "$id" "${a}M" --config "&&" "${v[@]}" setmem "$id" "${a}M" --config) ;;
	snap) CMD=("${v[@]}" snapshot-create-as "$id" "$a") ;;
	revert) CMD=("${v[@]}" snapshot-revert "$id" --snapshotname "$a") ;;
	snapdel) CMD=("${v[@]}" snapshot-delete "$id" --snapshotname "$a") ;;
	clone)
		if command -v virt-clone >/dev/null 2>&1; then
			CMD=(virt-clone --connect "$LV_URI" --original "${G_NAME[$2]}" --name "$a" --auto-clone)
		else WHY="cloning a libvirt guest needs virt-clone (package virtinst, or virt-install)"; fi
		;;
	delete)
		CMD=("${v[@]}" undefine "$id")
		((G_NS[$2])) && CMD+=(--snapshots-metadata)
		[[ ${G_FLAG[$2]} == *" saved "* ]] && CMD+=(--managed-save)
		if [[ ${G_FLAG[$2]} == *" nvram "* ]]; then if ((a)); then CMD+=(--nvram); else CMD+=(--keep-nvram); fi; fi
		# Disks that stay may be encrypted with a key that only the TPM has.
		[[ ${G_FLAG[$2]} == *" tpm "* ]] && ((!a)) && CMD+=(--keep-tpm)
		((a)) && CMD+=(--storage "$DISK_T")
		;;
	console) CMD=("${v[@]}" console "$id") ;;
	view) CMD=("${v[@]}" dumpxml "$id") ;;
	esac
}

cmd_proxmox() {
	local id=${G_ID[$2]} a=${3:-} p=qm s
	[[ ${G_TYPE[$2]} == ct ]] && p=pct
	case $1 in
	start | resume | stop | reboot | kill)
		s=$1
		[[ $s == stop ]] && s=shutdown
		[[ $s == kill ]] && s=stop
		CMD=("$p" "$s" "$id")
		[[ $s == shutdown ]] && CMD+=(--timeout "$WAIT_N")
		;;
	auto) CMD=("$p" set "$id" --onboot "$a") ;;
	cpus)
		if [[ $p == pct ]]; then
			CMD=(pct set "$id" --cores "$a")
			return
		fi
		s=${G_FLAG[$2]}
		if [[ $s == *" vcpus "* ]]; then
			WHY="it uses hot-plugged CPUs (vcpus): change that in its definition (e)"
			return
		fi
		if [[ $s == *" sockets:"* ]]; then s=${s##* sockets:} s=${s%% *}; else s=1; fi
		[[ $s =~ ^[0-9]{1,3}$ ]] || s=1
		if ((a % s)); then WHY="it has $s sockets: say a multiple of $s"; else CMD=(qm set "$id" --cores "$((a / s))"); fi
		;;
	mem) CMD=("$p" set "$id" --memory "$a") ;;
	snap) CMD=("$p" snapshot "$id" "$a") ;;
	revert) CMD=("$p" rollback "$id" "$a") ;;
	snapdel) CMD=("$p" delsnapshot "$id" "$a") ;;
	clone)
		s=$(ut_tmo 20 pvesh get /cluster/nextid </dev/null 2>/dev/null)
		s=${s//[\"[:space:]]/}
		if [[ ! $s =~ ^[1-9][0-9]{2,8}$ ]]; then
			WHY="Proxmox gave no free number for the clone"
		elif [[ $p == qm ]]; then CMD=(qm clone "$id" "$s" --name "$a" --full 1); else CMD=(pct clone "$id" "$s" --hostname "$a" --full 1); fi
		;;
	delete) CMD=("$p" destroy "$id") ;;
	console) if [[ $p == pct ]]; then CMD=(pct enter "$id"); else CMD=(qm terminal "$id"); fi ;;
	view) CMD=("$p" config "$id" --current 1) ;;
	esac
}

cmd_lx() {
	local p=incus n=${G_ID[$2]#*/} a=${3:-}
	local -a j=(--project "${G_ID[$2]%%/*}")
	[[ ${G_B[$2]} == lxd ]] && p=lxc
	case $1 in
	start | resume) CMD=("$p" start "$n" "${j[@]}") ;;
	stop) CMD=("$p" stop "$n" "${j[@]}" --timeout "$WAIT_N") ;;
	kill) CMD=("$p" stop "$n" "${j[@]}" --force) ;;
	reboot) CMD=("$p" restart "$n" "${j[@]}" --timeout "$WAIT_N") ;;
	auto) CMD=("$p" config set "$n" "boot.autostart=$([[ $a == 1 ]] && echo true || echo false)" "${j[@]}") ;;
	cpus) CMD=("$p" config set "$n" "limits.cpu=$a" "${j[@]}") ;;
	mem) CMD=("$p" config set "$n" "limits.memory=${a}MiB" "${j[@]}") ;;
	snap) if [[ $p == incus ]]; then CMD=(incus snapshot create "$n" "$a" "${j[@]}"); else CMD=(lxc snapshot "$n" "$a" "${j[@]}"); fi ;;
	revert) if [[ $p == incus ]]; then CMD=(incus snapshot restore "$n" "$a" "${j[@]}"); else CMD=(lxc restore "$n" "$a" "${j[@]}"); fi ;;
	snapdel) if [[ $p == incus ]]; then CMD=(incus snapshot delete "$n" "$a" "${j[@]}"); else CMD=(lxc delete "$n/$a" "${j[@]}"); fi ;;
	clone) CMD=("$p" copy "$n" "$a" "${j[@]}" --instance-only) ;;
	delete) CMD=("$p" delete "$n" "${j[@]}") ;;
	console) CMD=("$p" exec "$n" "${j[@]}" -- sh -c "command -v bash >/dev/null && exec bash -l; exec sh -l") ;;
	view) CMD=("$p" config show "$n" "${j[@]}" --expanded) ;;
	esac
}

cmd_podman() {
	local id=${G_ID[$2]} a=${3:-}
	local -a p=(podman)
	[[ ${G_TYPE[$2]} == pod ]] && p=(podman pod)
	case $1 in
	start | stop | kill) CMD=("${p[@]}" "$1" "$id") ;;
	resume) CMD=("${p[@]}" unpause "$id") ;;
	reboot) CMD=("${p[@]}" restart "$id") ;;
	delete)
		CMD=("${p[@]}" rm "$id")
		((a)) && [[ ${G_TYPE[$2]} == ct ]] && CMD=(podman rm --volumes "$id")
		;;
	view) CMD=("${p[@]}" inspect "$id") ;;
	*)
		if [[ ${G_TYPE[$2]} == pod ]]; then
			WHY="that works on the containers of a pod, not on the pod"
			return
		fi
		case $1 in
		auto) CMD=(podman update --restart "$([[ $a == 1 ]] && echo always || echo no)" "$id") ;;
		cpus) CMD=(podman update --cpus "$a" "$id") ;;
		mem) CMD=(podman update --memory "${a}m" "$id") ;;
		clone) CMD=(podman container clone "$id" "$a") ;;
		console) CMD=(podman exec -it "$id" sh -c "command -v bash >/dev/null && exec bash -l; exec sh -l") ;;
		*) WHY="Podman has no snapshots: podman commit makes an image of a container" ;;
		esac
		;;
	esac
}

cmd_multipass() {
	local n=${G_ID[$2]} a=${3:-} h=""
	case $1 in
	start | resume) CMD=(multipass start "$n") ;;
	stop) CMD=(multipass stop "$n") ;;
	kill) CMD=(multipass stop --force "$n") ;;
	reboot) CMD=(multipass restart "$n") ;;
	cpus) CMD=(multipass set "local.$n.cpus=$a") ;;
	mem) CMD=(multipass set "local.$n.memory=${a}M") ;;
	snap) CMD=(multipass snapshot --name "$a" "$n") ;;
	revert) CMD=(multipass restore --destructive "$n.$a") ;;
	clone) CMD=(multipass clone --name "$a" "$n") ;;
	delete | snapdel)
		# Old versions keep a deleted instance until it is purged, and want
		# --purge for a snapshot; new ones delete for good and ask without --force.
		h=$(ut_tmo 20 multipass help delete </dev/null 2>/dev/null)
		CMD=(multipass delete)
		[[ $h == *--force* ]] && CMD+=(--force)
		[[ $1 == snapdel && $h == *--purge* ]] && CMD+=(--purge)
		if [[ $1 == delete ]]; then CMD+=("$n"); else CMD+=("$n.$a"); fi
		;;
	console) CMD=(multipass shell "$n") ;;
	view) CMD=(multipass info "$n") ;;
	esac
}

hv_run() { # PowerShell text; $v is the guest, $env:VMT_A and _B its arguments
	VMT_ID=$HV_ID VMT_A=$HV_A VMT_B=$HV_B powershell.exe -NoProfile -NonInteractive -Command \
		"\$ErrorActionPreference = 'Stop'; try { \$v = Get-VM -Id \$env:VMT_ID; $1 } catch { [Console]::Error.WriteLine(\$_.Exception.Message); exit 1 }"
}
cmd_hyperv() {
	local a=${3:-}
	HV_ID=${G_ID[$2]} HV_A=$a HV_B=""
	case $1 in
	start) CMD=(hv_run 'Start-VM -VM $v') ;;
	resume) if [[ ${G_FLAG[$2]} == *" saved "* ]]; then CMD=(hv_run 'Start-VM -VM $v'); else CMD=(hv_run 'Resume-VM -VM $v'); fi ;;
	stop) CMD=(hv_run 'Stop-VM -VM $v') ;;
	kill) CMD=(hv_run 'Stop-VM -VM $v -TurnOff -Force') ;;
	# Restart-VM pulls the plug: this is the gentle way.
	reboot) CMD=(hv_run 'Stop-VM -VM $v; Start-VM -VM $v') ;;
	auto) if ((a)); then CMD=(hv_run 'Set-VM -VM $v -AutomaticStartAction Start'); else CMD=(hv_run 'Set-VM -VM $v -AutomaticStartAction Nothing'); fi ;;
	cpus) CMD=(hv_run 'Set-VM -VM $v -ProcessorCount $env:VMT_A') ;;
	mem)
		HV_A=$((a * 1048576))
		CMD=(hv_run 'Set-VM -VM $v -MemoryStartupBytes $env:VMT_A')
		;;
	snap) CMD=(hv_run 'Checkpoint-VM -VM $v -SnapshotName $env:VMT_A') ;;
	revert) CMD=(hv_run 'Restore-VMSnapshot -VMSnapshot (Get-VMSnapshot -VM $v | Where-Object Id -eq $env:VMT_A) -Confirm:$false') ;;
	snapdel) CMD=(hv_run 'Remove-VMSnapshot -VMSnapshot (Get-VMSnapshot -VM $v | Where-Object Id -eq $env:VMT_A) -Confirm:$false') ;;
	delete) CMD=(hv_run 'Remove-VM -VM $v -Force') ;;
	clone) WHY="Hyper-V clones by export and import: use its own manager" ;;
	console) CMD=(vmconnect.exe localhost -G "$HV_ID") ;;
	view) CMD=(hv_run '$v | Format-List *') ;;
	esac
}

run_cmds() { # the commands in CMD, until one fails
	local w
	local -a c=()
	for w in "${CMD[@]}" "&&"; do
		if [[ $w != "&&" ]]; then
			c+=("$w")
			continue
		fi
		run_shown vx "${c[@]}" || return 1
		c=()
	done
	return 0
}

# --- What an action works on ----------------------------------------------------
guest_ok() { # guest index : may it be changed? 1 (with a toast) when not
	local i=$1
	b_of "${G_B[$i]}"
	if [[ ! ${G_ID[$i]} =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]]; then
		toast "its id has characters this tool does not pass on" "$YE"
	elif [[ ${G_FLAG[$i]} == *" docker "* ]]; then
		toast "this guest belongs to Docker Desktop: use the docker tool" "$YE"
	elif [[ ${G_ST[$i]} == deleted ]]; then
		toast "it is deleted: multipass recover ${G_NAME[$i]} brings it back" "$YE"
	elif [[ ${G_FLAG[$i]} == *" lock:"* ]]; then
		toast "a task of Proxmox holds it: wait until that is done" "$YE"
	else return 0; fi
	return 1
}
sel_guest() { # key : -> AI, AN its name; 1 (with a toast) when it cannot be changed
	((SHEET == 0)) || {
		not_here "$1" "it works on a guest"
		return 1
	}
	action_busy && return 1
	sel_gi || return 1
	AI=$GI AN=${G_NAME[$GI]}
	guest_ok "$AI"
}
sel_snap() { # key : -> SI, SN the snapshot, AI, AN its guest
	((SHEET == 1)) || {
		not_here "$1" "it works on a snapshot (sheet 2)"
		return 1
	}
	action_busy && return 1
	sel_gi || return 1
	SI=$GI SN=${S_NAME[$GI]} AI=${S_G[$GI]} AN=${G_NAME[${S_G[$GI]}]}
	guest_ok "$AI" || return 1
	case ${S_ID[$SI]} in
	"" | -* | *[?!]*)
		toast "this snapshot has a name this tool does not pass on" "$YE"
		return 1
		;;
	esac
}

fresh() { # ask the backend of AI again -> AI, its index now ; 1 = gone, 2 = no answer
	local k=${G_B[$AI]} id=${G_ID[$AI]} i
	((ACT_ON)) && act_status "looking at $AN again…"
	ONLY=$k scan_apply < <(ONLY=$k scan_job) || return 2
	b_of "$k" || return 2
	case ${B_ST[$BI]} in up | partial) ;; *) return 2 ;; esac
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		[[ ${G_B[$i]} == "$k" && ${G_ID[$i]} == "$id" ]] || continue
		AI=$i
		return 0
	done
	return 1
}
looks() { # -> LK, what an answer was based on
	local i
	LK="${G_ST[$AI]}|${G_IPS[$AI]}|${G_FLAG[$AI]}"
	for ((i = 0; i < ${#D_G[@]}; i++)); do [[ ${D_G[$i]} == "$AI" && ${D_KIND[$i]} == disk ]] && LK+="|${D_PATH[$i]}"; done
	for ((i = 0; i < ${#S_G[@]}; i++)); do [[ ${S_G[$i]} == "$AI" ]] && LK+="|${S_ID[$i]}"; done
	return 0
}
same_now() { # after a yes: is the guest still what the question said? (closes the screen when not)
	local was rc=0
	looks
	was=$LK
	fresh || rc=$?
	looks_rc "$rc" && looks && [[ $LK == "$was" ]] && return 0
	((rc)) || printf '\n  %s%s changed meanwhile (it is %s now): nothing was done. Look again.%s\n' "$YE" "$AN" "${G_ST[$AI]}" "$R"
	cli_done 1
	term_close "$AN changed meanwhile — nothing was done" "$YE"
	return 1
}
looks_rc() { # result of fresh
	case $1 in
	0) return 0 ;;
	1) printf '\n  %s%s is not there any more.%s\n' "$YE" "$AN" "$R" ;;
	*) printf '\n  %sIts state could not be read again: nothing was done.%s\n' "$RE" "$R" ;;
	esac
	return 1
}
settle() { # states seconds : wait until AI is in one of them -> 0 ; NS its state
	local t=0 rc
	NS=""
	[[ -n $GATE ]] && return 0
	while :; do
		rc=0
		fresh || rc=$?
		NS=""
		((rc == 0)) && NS=${G_ST[$AI]}
		((rc == 1)) && NS=gone
		[[ " $1 " == *" $NS "* ]] && return 0
		((t >= $2)) && return 1
		((ACT_ON)) && act_status "waiting for $AN (${NS:-no answer}, ${t}s of $2)…"
		sleep 2
		t=$((t + 2))
	done
}

# Is the guest the other end of this SSH session, or the machine it runs on?
agent_ips() { # more addresses of AI, from inside the guest -> AG
	AG=""
	[[ ${G_ST[$AI]} == running ]] || return 0
	case ${G_B[$AI]}:${G_TYPE[$AI]} in
	libvirt:*) [[ ${G_FLAG[$AI]} == *" agent "* ]] && AG=$(ut_tmo 8 virsh --connect "$LV_URI" domifaddr "${G_ID[$AI]}" --source agent </dev/null 2>/dev/null | LC_ALL=C awk '$3 ~ /^ipv[46]$/ { sub(/\/.*/, "", $4); print $4 }') ;;
	proxmox:vm) AG=$(ut_tmo 8 qm guest cmd "${G_ID[$AI]}" network-get-interfaces </dev/null 2>/dev/null | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -F '\t' '$1 ~ /\.ip-address$/ { print $2 }') ;;
	proxmox:ct) AG=$(ut_tmo 8 pct exec "${G_ID[$AI]}" -- ip -o addr show </dev/null 2>/dev/null | LC_ALL=C awk '$3 ~ /^inet6?$/ { sub(/\/.*/, "", $4); print $4 }') ;;
	esac
	return 0
}
ours() { # -> 0 when this session depends on AI ; says so, or that it cannot be told
	local a ips
	nt_ssh_session
	((NT_SSH_IN)) || return 1
	agent_ips
	ips="${G_IPS[$AI]} $AG"
	for a in $ips; do
		a=${a%%%*}
		[[ $a =~ ^[0-9A-Fa-f.:]+$ ]] || continue
		if [[ -n $NT_SSH_FROM ]] && nt_in_net "$a" "${NT_SSH_FROM%%%*}"; then
			printf '  %sYour SSH session comes from %s (%s): it ends when that guest goes.%s\n\n' "$YE" "$AN" "$a" "$R"
			return 0
		elif [[ -n $NT_SSH_LADDR ]] && nt_in_net "$a" "${NT_SSH_LADDR%%%*}"; then
			printf '  %sThis SSH session runs inside %s (%s): it ends with it.%s\n\n' "$YE" "$AN" "$a" "$R"
			return 0
		fi
	done
	[[ ${G_ST[$AI]} != running || -n ${ips//[[:space:]]/} ]] || printf '  %sIts address is not known, so this cannot tell whether your SSH session goes through it.%s\n\n' "$DI" "$R"
	return 1
}
ask_guest() { # question : a yes, or the typed name when this session depends on the guest
	local typed=""
	if ours; then
		ask_name typed "  Type $AN to go on: " "$AN"
		[[ $typed == "$AN" ]]
		return
	fi
	confirm_yes "  $1 [y/N] "
}
ask_typed() { # what : the name has to be typed
	local typed="" n=${2:-$AN}
	ours
	ask_name typed "  Type $n to $1: " "$n"
	[[ $typed == "$n" ]]
}
facts() { # the guest as it is now, above a question
	type_text "$AI"
	kind_label "${G_B[$AI]}"
	printf '  %s · %s on %s%s%s\n\n' "${G_ST[$AI]}" "$TT" "$KL" "${G_IPS[$AI]:+ · ${G_IPS[$AI]}}" "${G_POD[$AI]:+ · ${G_POD[$AI]}}"
}
need_cmd() { # be_cmd with a toast when the backend cannot
	be_cmd "$@" && return 0
	toast "$WHY" "$YE"
	return 1
}

# --- Power ------------------------------------------------------------------------
do_toggle() { # t
	sel_guest t || return
	case ${G_ST[$AI]} in
	stopped | paused | crashed) do_start ;;
	*) do_stop ;;
	esac
}

do_start() { # on AI
	local op=start
	if [[ ${G_FLAG[$AI]} == *" template "* ]]; then
		toast "$AN is a template: clone it (i)" "$YE"
		return
	fi
	[[ ${G_ST[$AI]} == paused ]] && op=resume
	need_cmd "$op" "$AI" || return
	term_open "Start $AN"
	facts
	if [[ $op == start ]]; then
		cap_of "${G_B[$AI]}"
		b_of "${G_B[$AI]}" && alloc "$([[ ${B_LOC[$BI]} == 0 ]] && printf '%s' "${G_B[$AI]}")"
		if [[ -n ${G_KB[$AI]} && -n $CC_KB ]] && ((AL_RM + G_KB[AI] > CC_KB)); then
			kb_size "$((AL_RM + G_KB[AI]))"
			printf '  %sThe running guests may then use %s of memory, ' "$YE" "$KBH"
			kb_size "$CC_KB"
			printf 'this machine has %s.%s\n\n' "$KBH" "$R"
		fi
	fi
	if ! confirm_yes "  $([[ $op == start ]] && echo Start || echo Resume) $AN? [y/N] "; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd "$op" "$AI"
	if run_cmds && settle "running" 20; then
		term_close "$AN runs" "$GR"
	else
		[[ -n $NS ]] && printf '\n  %sIt is %s.%s\n' "$RE" "$NS" "$R"
		cli_done 1
		term_close "$AN did not start" "$RE"
	fi
}

do_stop() { # on AI
	local rc=0 how="asked to shut down"
	need_cmd stop "$AI" || return
	term_open "Shut down $AN"
	facts
	case ${G_B[$AI]} in
	podman) how="sent its stop signal, and killed when its own stop timeout (10 seconds by default) is over" ;;
	esac
	printf '  It is %s.\n' "$how"
	[[ ${G_FLAG[$AI]} == *" ephemeral "* ]] && printf '  %sIt is deleted when it stops, with its disk.%s\n' "$YE" "$R"
	[[ ${G_FLAG[$AI]} == *" transient "* ]] && printf '  %sIts definition is gone when it stops (it is transient).%s\n' "$YE" "$R"
	printf '\n'
	if [[ ${G_FLAG[$AI]} == *" ephemeral "* || ${G_FLAG[$AI]} == *" transient "* ]]; then
		ask_typed "shut it down" || rc=1
	else ask_guest "Shut down $AN?" || rc=1; fi
	if ((rc)); then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd stop "$AI"
	run_cmds || rc=1
	if settle "stopped gone" "$((rc ? 0 : WAIT_N))"; then
		term_close "$AN is off" "$GR"
	else
		printf '\n  %sIt is still %s: the system inside did not answer. K forces it off.%s\n' "$YE" "${NS:-not telling}" "$R"
		cli_done 1
		term_close "$AN did not shut down — K forces it off" "$YE"
	fi
}

do_kill() { # K
	sel_guest K || return
	if [[ ${G_ST[$AI]} == stopped ]]; then
		toast "$AN is off already" "$DI"
		return
	fi
	need_cmd kill "$AI" || return
	term_open "Force off $AN"
	facts
	printf '  %sLike pulling the plug: what the guest has not written yet is lost,%s\n  %sand its file system may need a repair. t shuts it down properly.%s\n\n' "$YE" "$R" "$YE" "$R"
	[[ ${G_FLAG[$AI]} == *" ephemeral "* ]] && printf '  %sIt is deleted when it stops, with its disk.%s\n\n' "$YE" "$R"
	if ! ask_typed "force it off"; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd kill "$AI"
	if run_cmds && settle "stopped gone" 20; then
		term_close "$AN was forced off" "$GR"
	else
		cli_done 1
		term_close "$AN is still ${NS:-there}" "$RE"
	fi
}

do_reboot() { # R
	sel_guest R || return
	if [[ ${G_ST[$AI]} != running && ${G_ST[$AI]} != degraded ]]; then
		toast "$AN does not run: t starts it" "$YE"
		return
	fi
	need_cmd reboot "$AI" || return
	term_open "Reboot $AN"
	facts
	[[ ${G_B[$AI]} == libvirt ]] && printf '  The guest restarts inside the same virtual machine: a new size or definition needs a shut down and a start.\n\n'
	if ! ask_guest "Reboot $AN?"; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd reboot "$AI"
	if run_cmds && settle "running degraded" 30; then
		if [[ ${G_B[$AI]} == libvirt ]]; then term_close "$AN was asked to reboot" "$GR"; else term_close "$AN rebooted" "$GR"; fi
	else
		cli_done 1
		term_close "$AN did not reboot" "$RE"
	fi
}

do_auto() { # [1|0] ; A
	local to=${1:-}
	sel_guest A || return
	[[ -n $to ]] || to=$((G_AUTO[AI] == 1 ? 0 : 1))
	need_cmd auto "$AI" "$to" || return
	if [[ ${G_FLAG[$AI]} == *" transient "* ]]; then
		toast "$AN is transient: libvirt keeps nothing to start" "$YE"
		return
	fi
	term_open "Start at boot: $AN"
	facts
	[[ ${G_B[$AI]} == podman ]] && printf '  Podman brings containers back at boot only when its service is enabled:\n  systemctl enable podman-restart (with --user for your own containers).\n\n'
	if ! confirm_yes "  $([[ $to == 1 ]] && echo "Start $AN when the host starts?" || echo "No longer start $AN when the host starts?") [y/N] "; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd auto "$AI" "$to"
	if run_cmds; then
		term_close "$AN $([[ $to == 1 ]] && echo starts || echo 'does not start') at boot" "$GR"
	else term_close "not changed" "$RE"; fi
}

# --- Size -------------------------------------------------------------------------
mem_mb() { # "2048", "2048M", "2G", "1.5G" -> MB ; 1 = no size
	local v=$1 f=""
	MB=""
	[[ $v =~ ^([0-9]{1,8})(\.([0-9]))?([MmGg]?)([Ii]?[Bb])?$ ]] || return 1
	f=${BASH_REMATCH[3]:-0}
	MB=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[4]} in [Gg]) MB=$((MB * 1024 + f * 1024 / 10)) ;; *) [[ -z ${BASH_REMATCH[3]} ]] || return 1 ;; esac
	((MB > 0))
}
size_bad() { # cpus memory ("same" keeps) -> NC, NM (MB; "" = keep) ; 1 = SB says why not
	NC="" NM="" SB=""
	cap_of "${G_B[$AI]}"
	if [[ $1 != same ]]; then
		if [[ ! $1 =~ ^[1-9][0-9]{0,3}$ ]]; then SB="CPUs: a whole number from 1"; elif [[ -n $CC_CPU ]] && (($1 > CC_CPU)); then SB="this machine has $CC_CPU CPUs"; else NC=$1; fi
	fi
	[[ -n $SB ]] && return 0
	if [[ $2 != same ]]; then
		if ! mem_mb "$2"; then SB="memory: a size such as 2048M or 2G"; elif ((MB < 16)); then SB="memory: at least 16M"; elif [[ -n $CC_KB ]] && ((MB * 1024 > CC_KB)); then
			kb_size "$CC_KB"
			SB="this machine has $KBH of memory"
		else NM=$MB; fi
	fi
	[[ -n $SB ]] && return 0
	[[ -n $NC ]] && ((NC * 100 == ${G_CPU[$AI]:-0})) && [[ ${G_FLAG[$AI]} != *" pinned "* ]] && NC=""
	[[ -n $NM ]] && ((NM * 1024 == ${G_KB[$AI]:-0})) && NM=""
	return 1
}
f_size() { # form check
	size_bad "${f_cpu:-same}" "${f_mem:-same}" || return 0
	case $SB in *CPU*) form_bad f_cpu "$SB" ;; *) form_bad f_mem "$SB" ;; esac
	return 1
}
do_resize() { # [cpus memory] ; x
	local f_cpu=${1:-} f_mem=${2:-} t c rc=0 at="at once"
	sel_guest x || return
	if [[ ${G_FLAG[$AI]} == *" transient "* ]]; then
		toast "$AN is transient: there is no definition to change" "$YE"
		return
	fi
	need_cmd mem "$AI" 1 || return
	if [[ ${G_ST[$AI]} != stopped && ${G_B[$AI]} == multipass ]]; then
		toast "Multipass changes the size of a stopped guest only: t shuts it down" "$YE"
		return
	elif [[ ${G_ST[$AI]} != stopped && ${G_B[$AI]} == hyperv ]]; then
		toast "Hyper-V changes the CPUs of a guest only when it is off: t shuts it down" "$YE"
		return
	fi
	if (($# == 2)) && size_bad "$f_cpu" "$f_mem"; then
		cli_bad "$SB"
		return
	fi
	term_open "Resize $AN"
	if (($# < 2)); then
		t=""
		[[ -n ${G_KB[$AI]} ]] && t=$((G_KB[AI] / 1024))M
		cpu_text "${G_CPU[$AI]}"
		form_new
		cap_of "${G_B[$AI]}"
		c=$CT
		[[ $c == *.* ]] && c=""
		t=${t#-}
		form_add f_cpu CPUs text "$c" "empty = as it is; this machine has ${CC_CPU:-?}"
		kb_size "$CC_KB"
		form_add f_mem memory text "$t" "2048M, 2G; empty = as it is; this machine has $KBH"
		form_run Continue f_size || {
			term_close "unchanged"
			return
		}
		[[ $f_cpu == "$c" ]] && f_cpu=same
		[[ $f_mem == "$t" ]] && f_mem=same
		size_bad "${f_cpu:-same}" "${f_mem:-same}"
	fi
	if [[ -z $NC$NM ]]; then
		cli_done 0
		term_close "$AN has that size already"
		return
	fi
	facts
	# Say what there is no command for before anything was changed.
	if [[ -n $NC ]] && ! be_cmd cpus "$AI" "$NC"; then
		printf '  %s%s%s\n' "$YE" "$WHY" "$R"
		cli_done 1
		term_close "$WHY" "$YE"
		return
	fi
	cpu_text "${G_CPU[$AI]}"
	[[ -n $NC ]] && printf '  CPUs    %s → %s\n' "${CT:-no limit}" "$NC"
	kb_size "${G_KB[$AI]}"
	[[ -n $NM ]] && printf '  memory  %s → %sM\n' "${KBH/#-/no limit}" "$NM"
	if [[ ${G_ST[$AI]} != stopped ]]; then
		case ${G_B[$AI]}:${G_TYPE[$AI]} in
		libvirt:* | proxmox:vm) at="after $AN was shut down and started again (a reboot inside is not enough)" ;;
		*:vm) at="at once where the guest can take it, else after a restart" ;;
		esac
		b_of "${G_B[$AI]}" && alloc "$([[ ${B_LOC[$BI]} == 0 ]] && printf '%s' "${G_B[$AI]}")"
		if [[ -n $NM && -n $CC_KB ]] && ((AL_RM - ${G_KB[$AI]:-0} + NM * 1024 > CC_KB)); then
			printf '  %sThe running guests may then use more memory than this machine has.%s\n' "$YE" "$R"
		fi
		[[ -n $NM && $at == "at once"* ]] && ((NM * 1024 < ${G_KB[$AI]:-0})) && printf '  %sLess memory while it runs: what does not fit any more may be killed.%s\n' "$YE" "$R"
	else at="at the next start"; fi
	printf '\n  It takes effect %s.\n\n' "$at"
	if ! confirm_yes "  Resize $AN? [y/N] "; then
		term_close "unchanged"
		return
	fi
	same_now || return
	if [[ -n $NC ]]; then be_cmd cpus "$AI" "$NC" && run_cmds || rc=1; fi
	if [[ -n $NM ]] && ((rc == 0)); then be_cmd mem "$AI" "$NM" && run_cmds || rc=1; fi
	if ((rc)); then term_close "not resized, or only in part" "$RE"; else term_close "$AN resized, effective $at" "$GR"; fi
}

# --- Snapshots and clones -----------------------------------------------------------
name_ok() { # snap|clone name : 1 with NB, why not. The rule every backend accepts.
	NB=""
	if [[ $1 == snap ]]; then
		[[ $2 =~ ^[A-Za-z][A-Za-z0-9-]{0,38}[A-Za-z0-9]$ ]] || NB="a letter, then letters, digits and -, up to 40"
	else [[ $2 =~ ^[A-Za-z][A-Za-z0-9-]{0,60}[A-Za-z0-9]$ ]] || NB="a letter, then letters, digits and -, like a host name"; fi
	[[ -z $NB ]]
}
name_free() { # snap|clone name : 1 with NB when it is taken
	local i
	if [[ $1 == snap ]]; then
		for ((i = 0; i < ${#S_G[@]}; i++)); do [[ ${S_G[$i]} == "$AI" && ${S_NAME[$i]} == "$2" ]] && NB="$AN has a snapshot of that name"; done
	else for ((i = 0; i < ${#G_ID[@]}; i++)); do [[ ${G_B[$i]} == "${G_B[$AI]}" && ${G_NAME[$i]} == "$2" ]] && NB="there is a guest of that name"; done; fi
	[[ -z $NB ]]
}
f_new() { # form check
	local w=clone
	[[ $f_what == snapshot ]] && w=snap
	name_ok "$w" "$f_name" && name_free "$w" "$f_name" && return 0
	form_bad f_name "$NB"
	return 1
}
do_new() { # i
	local f_what=snapshot f_name="" t
	if ((SHEET == 1)); then
		action_busy && return
		sel_gi || {
			toast "pick a guest on sheet 1 first" "$YE"
			return
		}
		AI=${S_G[$GI]} AN=${G_NAME[${S_G[$GI]}]}
		guest_ok "$AI" || return
	else sel_guest i || return; fi
	term_open "New from $AN"
	printf -v t 'snap-%s' "$(date +%Y%m%d-%H%M%S)"
	form_new
	((SHEET == 0)) && form_add f_what what pick "" "a snapshot is a point to go back to; a clone is a guest of its own" "snapshot|clone"
	form_add f_name name text "$t" "letters, digits and -"
	form_run Continue f_new || {
		term_close "unchanged"
		return
	}
	if [[ $f_what == snapshot ]]; then mk_snap "$f_name"; else mk_clone "$f_name"; fi
}
mk_snap() { # name ; on AI, the screen is open
	facts
	if ! be_cmd snap "$AI" "$1"; then
		printf '  %s\n' "$WHY"
		cli_done 1
		term_close "$WHY" "$YE"
		return
	fi
	if [[ ${G_B[$AI]} == multipass && ${G_ST[$AI]} != stopped ]]; then
		cli_done 1
		term_close "Multipass takes a snapshot of a stopped guest only: t shuts it down" "$YE"
		return
	fi
	if [[ ${G_ST[$AI]} != stopped ]]; then
		case ${G_B[$AI]} in
		libvirt) printf '  It runs: its memory is saved too, and it stands still while that is written.\n\n' ;;
		hyperv) ;;
		*) printf '  It runs: the snapshot has its disks as after a power cut, without its memory.\n\n' ;;
		esac
	fi
	printf '  A snapshot lives on the same storage as the guest: it is no backup.\n\n'
	if ! confirm_yes "  Take the snapshot $1 of $AN? [y/N] "; then
		term_close "unchanged"
		return
	fi
	same_now || return
	if ! name_free snap "$1"; then
		cli_done 1
		term_close "$NB" "$YE"
		return
	fi
	be_cmd snap "$AI" "$1"
	if run_cmds; then term_close "snapshot $1 taken" "$GR"; else term_close "no snapshot was taken" "$RE"; fi
}
mk_clone() { # name ; on AI, the screen is open
	local i t=0
	facts
	if ! be_cmd clone "$AI" "$1"; then
		printf '  %s\n' "$WHY"
		cli_done 1
		term_close "$WHY" "$YE"
		return
	fi
	case ${G_B[$AI]} in
	libvirt | multipass)
		if [[ ${G_ST[$AI]} != stopped ]]; then
			cli_done 1
			term_close "only a guest that is off can be cloned here: t shuts it down" "$YE"
			return
		fi
		;;
	*) [[ ${G_ST[$AI]} == running && ${G_B[$AI]} != podman ]] && printf '  It runs: the copy has its disks as after a power cut.\n\n' ;;
	esac
	for ((i = 0; i < ${#D_G[@]}; i++)); do [[ ${D_G[$i]} == "$AI" && ${D_KIND[$i]} == disk ]] && t=$((t + ${D_KB[$i]:-0})); done
	kb_size "$t"
	((t)) && printf '  Its disks are copied: up to %s. That can take a while.\n' "$KBH"
	[[ ${G_B[$AI]} == podman ]] && printf '  The clone gets the same image and settings, not the files written inside.\n'
	[[ ${G_B[$AI]} == podman ]] || printf '  The clone has the same users, keys and host name inside as %s.\n' "$AN"
	printf '\n'
	if ! confirm_yes "  Clone $AN to $1? [y/N] "; then
		term_close "unchanged"
		return
	fi
	same_now || return
	if ! name_free clone "$1"; then
		cli_done 1
		term_close "$NB" "$YE"
		return
	fi
	be_cmd clone "$AI" "$1"
	if run_cmds; then term_close "$1 was cloned from $AN" "$GR"; else term_close "not cloned" "$RE"; fi
}

do_revert() { # U
	local i n=0 id
	sel_snap U || return
	id=${S_ID[$SI]}
	need_cmd revert "$AI" "$id" || return
	if [[ ${G_B[$AI]} == multipass && ${G_ST[$AI]} != stopped ]]; then
		toast "Multipass goes back only when the guest is off: t shuts it down" "$YE"
		return
	fi
	term_open "Revert $AN to $SN"
	facts
	printf '  snapshot  %s\n  taken     %s\n  holds     %s\n' "$SN" "${S_WHEN[$SI]:-not told}" "${S_ST[$SI]}"
	[[ -n ${S_DESC[$SI]} ]] && printf '  note      %s\n' "${S_DESC[$SI]}"
	printf '\n  %sLost for good: everything %s wrote to its disks since then — files, databases,%s\n  %slogs, mail. Its CPUs, memory and devices go back to what they were, too.%s\n' "$YE" "$AN" "$R" "$YE" "$R"
	case ${G_ST[$AI]}:${S_ST[$SI]} in
	stopped:*) ;;
	*:shutoff | *:"disks only") printf '  %sIt runs now: it is stopped like with a pulled plug, and may stay off.%s\n' "$YE" "$R" ;;
	*) printf '  %sIt runs now: what its programs hold in memory is lost as well.%s\n' "$YE" "$R" ;;
	esac
	for ((i = 0; i < ${#S_UP[@]}; i++)); do [[ ${S_G[$i]} == "${S_G[$SI]}" && ${S_UP[$i]} == "$SN" ]] && n=$((n + 1)); done
	((n)) && printf '  Newer snapshots are built on it: %s.\n' "$n"
	printf '  To keep the state of today, take a snapshot of it first (i).\n\n'
	if ! ask_typed "throw that away"; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd revert "$AI" "$id"
	if run_cmds; then
		[[ -n $GATE ]] || fresh
		term_close "$AN is back at $SN (${G_ST[$AI]})" "$GR"
	else term_close "not reverted" "$RE"; fi
}

do_snapdel() { # d on sheet 2
	local i n=0 id
	sel_snap d || return
	id=${S_ID[$SI]}
	need_cmd snapdel "$AI" "$id" || return
	term_open "Delete the snapshot $SN"
	facts
	for ((i = 0; i < ${#S_UP[@]}; i++)); do [[ ${S_G[$i]} == "${S_G[$SI]}" && ${S_UP[$i]} == "$SN" ]] && n=$((n + 1)); done
	printf '  Taken %s. %s itself stays as it is now; the way back to this point is lost.\n' "${S_WHEN[$SI]:-at a time not told}" "$AN"
	((n)) && printf '  Newer snapshots are built on it (%s): they stay.\n' "$n"
	printf '\n'
	local typed=""
	ask_name typed "  Type $SN to delete it: " "$SN"
	if [[ $typed != "$SN" ]]; then
		term_close "unchanged"
		return
	fi
	same_now || return
	be_cmd snapdel "$AI" "$id"
	if run_cmds; then term_close "snapshot $SN deleted" "$GR"; else term_close "not deleted" "$RE"; fi
}

# --- Delete a guest -------------------------------------------------------------------
# The guest and its disks are two questions. libvirt and Podman can delete the one
# without the other. Proxmox, LXD, Incus and Multipass cannot: there, a no to the
# second question means that nothing is deleted. Hyper-V leaves the files alone.
base_of() { # -> BASED, the volumes that another one is built on, one per line ; 1 = not known
	local i p n=0 s=""
	BASED=""
	for ((i = 0; i < ${#P_PATH[@]}; i++)); do
		p=${P_PATH[$i]}
		[[ ${P_B[$i]} == libvirt && ${P_KIND[$i]} == volume && -n $p ]] || continue
		[[ $p =~ ^/[A-Za-z0-9_./+@:=,\ -]*$ ]] || return 1
		s+="vol-dumpxml --vol '$p'; " n=$((n + 1))
	done
	for ((i = 0; i < ${#P_ST[@]}; i++)); do
		[[ ${P_B[$i]} == libvirt && ${P_KIND[$i]} == pool && ${P_ST[$i]} != running ]] && return 1
	done
	[[ -n $s ]] || return 0
	s=$(ut_tmo 60 virsh --connect "$LV_URI" "${s}echo ALLREAD" </dev/null 2>/dev/null) || [[ -n $s ]] || return 1
	[[ $s == *ALLREAD* && $(printf '%s\n' "$s" | grep -c '^</volume>') == "$n" ]] || return 1
	BASED=$(printf '%s\n' "$s" | LC_ALL=C awk '/<backingStore/ { b = 1 } /<\/backingStore>/ { b = 0 } b && /<path>/ { sub(/^.*<path>/, ""); sub(/<\/path>.*/, ""); print }')
}
in_pool() { # path : it is a volume libvirt knows
	local i
	for ((i = 0; i < ${#P_PATH[@]}; i++)); do [[ ${P_B[$i]} == libvirt && ${P_KIND[$i]} == volume && ${P_PATH[$i]} == "$1" ]] && return 0; done
	return 1
}
disk_plan() { # -> DISK_T (targets to delete, with commas), DISK_L (shown), DISK_K (kept, with why), DISK_O (1 = disks outside of every pool were not looked into)
	local i j p why known=1
	DISK_T="" DISK_L="" DISK_K="" DISK_O=0
	[[ ${G_B[$AI]} == libvirt ]] && { base_of || known=0; }
	for ((i = 0; i < ${#D_G[@]}; i++)); do
		[[ ${D_G[$i]} == "$AI" ]] || continue
		p=${D_PATH[$i]} why=""
		[[ -n $p ]] || continue
		kb_size "${D_KB[$i]}"
		case ${D_KIND[$i]} in
		disk) ;;
		*) continue ;;
		esac
		if [[ ${G_B[$AI]} == libvirt ]]; then
			[[ ${D_FLAG[$i]} == *kept* ]] && why="read-only or shared"
			for ((j = 0; j < ${#D_G[@]}; j++)); do
				[[ ${D_G[$j]} =~ ^[0-9]+$ && ${D_G[$j]} != "$AI" && -n ${D_PATH[$j]} ]] || continue
				[[ ${D_PATH[$j]} == "$p" ]] && why="another guest uses it"
				[[ ${G_B[${D_G[$j]}]} == libvirt && ${D_KIND[$j]} == disk ]] && ! in_pool "${D_PATH[$j]}" && DISK_O=1
			done
			in_pool "$p" || why="in no storage pool of libvirt: remove it yourself"
			[[ $'\n'$BASED$'\n' == *$'\n'"$p"$'\n'* ]] && why="other disks are built on it"
			((known)) || why="it could not be checked whether other disks are built on it"
			[[ ${D_DEV[$i]} =~ ^[a-z0-9]+$ ]] || why="it has no plain device name"
		fi
		if [[ -n $why ]]; then DISK_K+="    $p ($why)"$'\n'; else
			DISK_T+="${DISK_T:+,}${D_DEV[$i]}"
			DISK_L+="    $p  ${KBH#-}"$'\n'
		fi
	done
}
do_delete() { # [disks] ; d
	local want=${1:-} disks=0 k t="" p
	if ((SHEET == 1)); then
		do_snapdel
		return
	fi
	sel_guest d || return
	k=${G_B[$AI]}
	if [[ ${G_FLAG[$AI]} == *" transient "* ]]; then
		toast "$AN is transient: it is gone when it stops" "$YE"
		return
	elif [[ ${G_FLAG[$AI]} == *" protected "* ]]; then
		toast "Proxmox protects $AN from deletion: switch that off first" "$YE"
		return
	elif [[ ${G_ST[$AI]} != stopped ]]; then
		toast "$AN is ${G_ST[$AI]}: shut it down first (t)" "$YE"
		return
	fi
	term_open "Delete $AN"
	facts
	disk_plan
	if ((G_NS[AI])); then printf '  Its snapshots go with it: %s\n\n' "${G_NS[$AI]}"; fi
	if [[ ${G_TYPE[$AI]} == pod ]]; then
		for ((p = 0; p < ${#G_ID[@]}; p++)); do [[ ${G_TYPE[$p]} == ct && ${G_B[$p]} == podman && ${G_POD[$p]} == "$AN" ]] && t+=" ${G_NAME[$p]}"; done
		[[ -n $t ]] && printf '  Its containers go with it:%s\n\n' "$t"
	elif [[ $k == podman ]]; then
		printf '  The files written inside it are gone. Named volumes stay.\n\n'
	fi
	# The first question.
	if ! ask_typed "delete it"; then
		term_close "unchanged"
		return
	fi
	# The second one.
	case $k in
	hyperv) [[ -n $DISK_L ]] && printf '\n  Hyper-V keeps the disk files. Remove them yourself when nobody needs them:\n%s\n' "$DISK_L" ;;
	podman)
		if [[ ${G_TYPE[$AI]} == ct ]]; then
			printf '\n  Anonymous volumes (made without a name) can go too.\n'
			if [[ $want == disks ]] || confirm_extra "  Delete its anonymous volumes as well? [y/N] "; then disks=1; fi
		fi
		;;
	libvirt)
		if [[ -n $DISK_K ]]; then printf '\n  These disks stay in any case:\n%s' "$DISK_K" | act_list; fi
		if [[ -n $DISK_L ]]; then
			printf '\n  These disks can be deleted, with everything on them:\n%s\n' "$DISK_L" | act_list
			((DISK_O)) && printf '  %sOther guests have disks outside of every storage pool: whether those are built\n  on one of these could not be checked.%s\n\n' "$YE" "$R"
			if [[ $want == disks ]] || confirm_extra "  Delete these disks for good? No keeps them. [y/N] "; then disks=1; fi
		fi
		;;
	*)
		kind_label "$k"
		printf '\n  %s cannot delete a guest and keep its disks:\n%s\n' "$KL" "${DISK_L:-    its disk image$'\n'}" | act_list
		if [[ $want != disks ]] && ! confirm_extra "  Delete these disks with it? No deletes nothing. [y/N] "; then
			((CLI_ON)) && cli_bad "nothing was deleted: $KL deletes the disks too, say: delete $AN disks"
			term_close "unchanged: $AN and its disks are still there"
			return
		fi
		disks=1
		;;
	esac
	p=$DISK_T
	same_now || return
	disk_plan # with the disks of the other guests as they are now
	if ((disks)) && [[ $k == libvirt && $DISK_T != "$p" ]]; then
		cli_done 1
		term_close "the disks changed meanwhile — nothing was done" "$YE"
		return
	fi
	be_cmd delete "$AI" "$disks"
	if ! run_cmds; then
		term_close "$AN was not deleted" "$RE"
		return
	fi
	if [[ -n $GATE ]]; then
		term_close ""
	elif fresh || (($? == 2)); then
		cli_done 1
		term_close "$AN is still listed — look again" "$YE"
	elif ((disks)); then
		term_close "$AN and $([[ -n $DISK_K ]] && echo "some of ")its disks are deleted" "$GR"
	elif [[ $k == podman ]]; then
		term_close "$AN is deleted" "$GR"
	else term_close "$AN is deleted, its disks are kept" "$GR"; fi
}

# --- Look and edit --------------------------------------------------------------------
# Definitions hold passwords (VNC, cloud-init, environments): none is shown.
HIDE_AWK='
function ind(s) { match(s, /^[ ]*/); return RLENGTH }
{
	gsub(/[\001-\010\013-\037\177]/, "?"); gsub(/\302[\200-\237]/, "?")
	l = $0
	if (arr) { if (l ~ /^[ ]*\]/) arr = 0; else if (l ~ /=/) sub(/=.*/, "=***\"", l); else if (l ~ /"/) { sub(/".*/, "\"***\"", l) } print l; next }
	if (blk >= 0 && on) { if (l ~ /^[ ]*$/ || ind(l) > blk) next; on = 0 }
	if (l ~ /^[ ]*"(Env|Cmd|Command|Args|Entrypoint|CreateCommand|Annotations|Labels)": *[\[{]/ && l !~ /[\]}],?$/) { print l; arr = 1; if (l ~ /\{/) { arr = 0; obj = 1 } next }
	if (obj) { if (l ~ /^[ ]*\}/) obj = 0; else sub(/": .*/, "\": \"***\"", l); print l; next }
	low = tolower(l)
	if (match(low, /(passwd|password|secret|token)[ \t]*=[ \t]*(\047[^\047]*\047|"[^"]*")/)) { p = substr(l, RSTART, RLENGTH); sub(/=.*/, "=\047***\047", p); l = substr(l, 1, RSTART - 1) p substr(l, RSTART + RLENGTH) }
	if (low ~ /<qemu:(env|arg) /) gsub(/value[ \t]*=[ \t]*(\047[^\047]*\047|"[^"]*")/, "value=\047***\047", l)
	if (low ~ /^[ ]*(environment\.|user\.|cloud-init\.|raw\.)[^:]*:/ || low ~ /^[ ]*"?[a-z0-9_.-]*(pass|secret|token|sshkeys|private_?key|api_?key|credential)[a-z0-9_.-]*"?[ ]*:/) {
		if (l ~ /:[ ]*[|>][-+0-9]*[ ]*$/ || l ~ /:[ ]*$/ || l ~ /:[ ]*["\047]/) { blk = ind(l); on = 1 }
		sub(/:.*/, ": ***", l)
	}
	print l
}'
hide() { LC_ALL=C awk -v blk=-1 "$HIDE_AWK"; } # stdin -> stdout
see() { "$@" </dev/null 2>&1 | hide; }

do_view() { # v, Enter on a guest that is off
	local g="" id
	action_busy && return
	sel_gi || return
	case $SHEET in
	0) g=$GI ;;
	1)
		g=${S_G[$GI]} id=${S_ID[$GI]}
		[[ ${G_B[$g]} == libvirt && $id != *[?!]* && $id != -* ]] || g=""
		;;
	3) [[ ${N_B[$GI]} == libvirt ]] && g=0 ;;
	esac
	if [[ -z $g ]]; then
		toast "all that is known is in the details (] scrolls them)" "$DI"
		return
	fi
	if ((SHEET == 0)); then
		guest_ok "$g" || return
		need_cmd view "$g" || return
		term_open "${G_NAME[$g]}"
		if [[ ${CMD[0]} == hv_run ]]; then page see "${CMD[@]}"; else page see ut_tmo 30 nt_nopc "${CMD[@]}"; fi
	elif ((SHEET == 1)); then
		term_open "${S_NAME[$GI]}"
		page see ut_tmo 30 virsh --connect "$LV_URI" snapshot-dumpxml "${G_ID[$g]}" --snapshotname "$id"
	else
		term_open "${N_NAME[$GI]}"
		page see ut_tmo 30 virsh --connect "$LV_URI" net-dumpxml "${N_ID[$GI]}"
	fi
	term_close
}

do_console() { # Enter on a running guest
	sel_guest Enter || return
	need_cmd console "$AI" || return
	term_open "Console of $AN"
	case ${G_B[$AI]}:${G_TYPE[$AI]} in
	libvirt:*) printf '  Ctrl-] leaves it. An empty screen: press Enter; nothing at all: the guest has no serial console.\n\n' ;;
	proxmox:vm) printf '  Ctrl-O leaves it. It needs a serial port in the guest (serial0).\n\n' ;;
	esac
	declare -F dk_needs_winpty >/dev/null && dk_needs_winpty && [[ ${CMD[0]} == podman || ${CMD[0]} == multipass ]] && CMD=(winpty "${CMD[@]}")
	cmd_label "${CMD[@]}"
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	run_tty nt_nopc "${CMD[@]}"
	term_close "left $AN"
}

def_get() { # stdout: the definition of AI, whole, with its secrets
	case ${G_B[$AI]} in
	libvirt) ut_tmo 30 virsh --connect "$LV_URI" dumpxml "${G_ID[$AI]}" --inactive --security-info ;;
	proxmox) cat -- "$DEF_F" ;;
	lxd) ut_tmo 30 lxc config show "${G_ID[$AI]#*/}" --project "${G_ID[$AI]%%/*}" ;;
	incus) ut_tmo 30 incus config show "${G_ID[$AI]#*/}" --project "${G_ID[$AI]%%/*}" ;;
	esac </dev/null 2>/dev/null
}
lx_put() { # program project/name file
	"$1" config edit "${2#*/}" --project "${2%%/*}" <"$3"
}
xml_id() { LC_ALL=C awk '/^  <(name|uuid)>/ { sub(/^ */, ""); print }' "$1"; } # file : the lines that say which guest it is
do_edit() { # e
	local k f old new rc=0 TD=""
	sel_guest e || return
	k=${G_B[$AI]}
	case $k in
	podman) toast "a container has no definition to edit: x resizes it, else create it anew" "$YE" && return ;;
	multipass | hyperv) toast "$AN has no definition file: x resizes it" "$YE" && return ;;
	esac
	if [[ ${G_FLAG[$AI]} == *" transient "* ]]; then
		toast "$AN is transient: there is no definition to change" "$YE"
		return
	fi
	DEF_F="$PV_DIR/qemu-server/${G_ID[$AI]}.conf"
	[[ ${G_TYPE[$AI]} == ct ]] && DEF_F="$PV_DIR/lxc/${G_ID[$AI]}.conf"
	term_open "Edit $AN"
	# In BG_DIR: removed when the tool ends, however it ends.
	bg_dir && TD=$(mktemp -d "$BG_DIR/edit.XXXXXX" 2>/dev/null)
	f=yaml
	[[ $k == libvirt ]] && f=xml
	[[ $k == proxmox ]] && f=conf
	old="$TD/$k-${G_ID[$AI]//\//-}.$f" new="$TD/new.$f"
	if [[ -z $TD ]] || ! (umask 077 && def_get >"$old") || [[ ! -s $old ]] || ! (umask 077 && cat "$old" >"$new"); then
		[[ -n $TD ]] && rm -rf -- "$TD"
		term_close "its definition could not be read" "$RE"
		return
	fi
	TMPDIR=$BG_DIR GATE_READ=1 edit_file "$new" || rc=$?
	if ((rc)) || [[ ! -s $new ]]; then
		rc=5
	elif [[ $k == libvirt && $(xml_id "$old") != "$(xml_id "$new")" ]]; then
		printf '  %sThe name or the uuid was changed: that would make a second guest. Nothing was done.%s\n' "$YE" "$R"
		rc=6
	else
		hide <"$old" >"$TD/a"
		hide <"$new" >"$TD/b"
		wf_diff "$TD/a" "$TD/b" | act_list
		cmp -s "$TD/a" "$TD/b" && printf '  Only values that are not shown here changed (passwords, cloud-init, environment).\n\n'
		[[ $k == proxmox ]] && printf '  %sProxmox does not check this file before it is used: an error shows at the next start.%s\n\n' "$DI" "$R"
		if [[ ${G_ST[$AI]} != stopped ]]; then
			if [[ $k == lxd || $k == incus ]]; then printf '  It runs: what can change while it runs changes at once.\n\n'; else printf '  It runs: this takes effect after it was shut down and started again.\n\n'; fi
		fi
		if ! confirm_yes "  Save this definition of $AN? [y/N] "; then
			rc=5
		elif ! def_get | cmp -s - "$old"; then
			printf '\n  %sSomebody else changed it meanwhile: nothing was saved.%s\n' "$YE" "$R"
			rc=6
		elif [[ $k == proxmox ]]; then
			wf_put "$new" "$DEF_F" || rc=1
		elif [[ -n $GATE ]] || wf_save "$old"; then
			case $k in
			libvirt) run_shown vx virsh --connect "$LV_URI" define "$new" --validate || rc=1 ;;
			*) run_shown lx_put "$([[ $k == lxd ]] && echo lxc || echo incus)" "${G_ID[$AI]}" "$new" || rc=1 ;;
			esac
			wf_trim "$old" "$new"
		else rc=1; fi
	fi
	rm -rf -- "${TD:?}"
	[[ -n $WF_MADE ]] && ((rc == 0 || rc == 1)) && printf '\n  The old definition: %s\n' "$WF_MADE"
	case $rc in
	0) term_close "definition of $AN saved" "$GR" ;;
	5) term_close "unchanged" ;;
	6) term_close "nothing was saved" "$YE" ;;
	*) term_close "the definition was not taken" "$RE" ;;
	esac
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		start_scan "refreshed"
	elif ((SHEET == 0)) && [[ ${G_ST[$GI]} == running && ${G_TYPE[$GI]} != pod ]]; then
		do_console
	else do_view; fi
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
	KEY:K) do_kill ;;
	KEY:R) do_reboot ;;
	KEY:A) do_auto ;;
	KEY:x) do_resize ;;
	KEY:i) do_new ;;
	KEY:U) do_revert ;;
	KEY:d) do_delete ;;
	KEY:e) do_edit ;;
	KEY:v) do_view ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
guest_named() { # name : "web", "proxmox:101", "incus:project/web", a number or an id -> GI, HITS
	local n=$1 k="" i
	case " $KINDS " in *" ${n%%:*} "*) [[ $n == *:* ]] && k=${n%%:*} n=${n#*:} ;; esac
	HITS=0
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		[[ -z $k || $k == "${G_B[$i]}" ]] || continue
		[[ ${G_NAME[$i]} == "$n" || ${G_ID[$i]} == "$n" ]] || continue
		GI=$i HITS=$((HITS + 1))
	done
	return 0
}
bad_backends() { # -> BB, the backends that could not be asked
	local i
	BB=""
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		[[ ${B_ST[$i]} == down || ${B_ST[$i]} == denied ]] || continue
		kind_label "${B_KIND[$i]}"
		BB+="${BB:+; }$KL: ${B_NOTE[$i]}"
	done
}

cli_verb() { # verb guest [arguments] : (act_cli, lib/tui.sh)
	local v=$1 n=$2 i j s
	if ! scan_apply <<EOT; then
$(scan_job)
EOT
		cli_bad "the guests could not be read (is the temporary folder full?)"
		return
	fi
	guest_named "$n"
	if ((HITS == 0)); then
		bad_backends
		cli_bad "no guest named \"$n\" (see --list)${BB:+. Not read: $BB}"
		return
	elif ((HITS > 1)); then
		cli_bad "$HITS guests are named $n: say BACKEND:$n, or its id"
		return
	fi
	i=$GI s=${G_ST[$GI]}
	case $v in
	revert | delete-snapshot)
		j=-1
		for ((GI = 0; GI < ${#S_ID[@]}; GI++)); do [[ ${S_G[$GI]} == "$i" && (${S_NAME[$GI]} == "$3" || ${S_ID[$GI]} == "$3") ]] && j=$GI; done
		if ((j < 0)); then
			cli_bad "${G_NAME[$i]} has no snapshot named \"$3\""
			return
		fi
		SHEET=1
		build_list
		cli_sel "$j" || return
		;;
	*)
		SHEET=0
		build_list
		cli_sel "$i" || return
		;;
	esac
	case $v in
	start) if [[ $s == running ]]; then cli_same "$n already runs"; else sel_guest t && case $s in stopped | paused | crashed) do_start ;; *) toast "$n is $s" "$YE" ;; esac; fi ;;
	stop) if [[ $s == stopped ]]; then cli_same "$n is off"; else sel_guest t && do_stop; fi ;;
	kill) if [[ $s == stopped ]]; then cli_same "$n is off"; else do_kill; fi ;;
	reboot) do_reboot ;;
	autostart)
		case $3 in
		on) j=1 ;;
		off) j=0 ;;
		*)
			cli_bad "say on or off"
			return
			;;
		esac
		if [[ ${G_AUTO[$i]} == "$j" ]]; then cli_same "$n: start at boot is $3"; else do_auto "$j"; fi
		;;
	resize) do_resize "$3" "$4" ;;
	snapshot | clone)
		sel_guest i || {
			cli_done 1
			TOASTC=${RE:-}
			return
		}
		j=snap
		[[ $v == clone ]] && j=clone
		s=${3:-}
		[[ -n $s ]] || printf -v s 'snap-%s' "$(date +%Y%m%d-%H%M%S)"
		if ! name_ok "$j" "$s" || ! name_free "$j" "$s"; then
			cli_bad "$s: $NB"
			return
		fi
		term_open "$v of $n"
		if [[ $j == snap ]]; then mk_snap "$s"; else mk_clone "$s"; fi
		;;
	revert) do_revert ;;
	delete-snapshot) do_delete ;;
	delete)
		if [[ -n ${3:-} && $3 != disks ]]; then
			cli_bad "after the guest only the word disks can follow (it deletes them too)"
			return
		fi
		do_delete "${3:-}"
		;;
	esac
	((CLI_RAN || CLI_REF || GATE_HIT)) || {
		cli_done 1 # a guard said no: its text is the toast
		TOASTC=${RE:-}
	}
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n lv t
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'vm: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin vm "$@" || return "$CK_RC"
	if ! scan_apply <<EOT; then
$(scan_job)
EOT
		ck_add unknown - "the guests could not be read"
		ck_end
		return
	fi
	n=0
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		[[ ${B_ST[$i]} == none ]] && continue
		n=$((n + 1))
		kind_label "${B_KIND[$i]}"
		case ${B_ST[$i]} in
		up) ck_add ok "${B_KIND[$i]}" "$KL answers" ;;
		*) ck_add unknown "${B_KIND[$i]}" "$KL: ${B_NOTE[$i]}" ;;
		esac
	done
	if ((n == 0)); then
		ck_add unknown - "no hypervisor was found on this machine"
		ck_end
		return
	fi
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		lv=ok t=${G_ST[$i]}
		[[ ${G_FLAG[$i]} == *" template "* ]] && continue
		case $t in
		crashed | error | dead) lv=crit ;;
		paused | degraded) lv=warn ;;
		unknown) lv=unknown ;;
		stopped)
			if ((${#CK_ONLY[@]})); then
				lv=crit # asked for by name, "off" is no answer
			elif [[ ${G_AUTO[$i]} == 1 ]]; then lv=warn t="off, but it should start with the host"; fi
			;;
		esac
		ck_add "$lv" "${G_NAME[$i]}" "$t"
	done
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		[[ ${P_KIND[$i]} == pool ]] || continue
		pool_pct "$i"
		[[ -n $PP ]] || continue
		lv=ok
		((PP >= 85)) && lv=warn
		((PP >= 95)) && lv=crit
		ck_add "$lv" "pool:${P_NAME[$i]}" "$PP % used"
	done
	for ((i = 0; i < ${#HR_KIND[@]}; i++)); do
		[[ ${HR_KIND[$i]} == mem ]] || continue
		if [[ ${HR_CODE[$i]} == r ]]; then ck_add warn memory "the running guests may use ${HR_VAL[$i]}"; else ck_add ok memory "${HR_VAL[$i]}"; fi
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i g
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'vm: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	if ! scan_apply <<EOT; then
$(scan_job)
EOT
		printf 'vm: the guests could not be read (is the temporary folder full?)\n' >&2
		return 1
	fi
	js_open vm
	js_val cpus# "$H_CPU" memory_kb# "$H_KB"
	js_table backends
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		js_row backend "${B_KIND[$i]}" state "${B_ST[$i]}" backend_version "${B_VER[$i]}" here? "${B_LOC[$i]}" note "${B_NOTE[$i]}"
	done
	js_table guests
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		cpu_text "${G_CPU[$i]}"
		type_text "$i"
		g=""
		[[ ${G_B[$i]} == podman ]] || g=${G_POD[$i]}
		js_row backend "${G_B[$i]}" id "${G_ID[$i]}" name "${G_NAME[$i]}" type "$TT" state "${G_ST[$i]}" cpus# "$CT" memory_kb# "${G_KB[$i]}" \
			autostart? "${G_AUTO[$i]}" addresses "${G_IPS[$i]}" system "${G_OS[$i]}" pod "$([[ ${G_B[$i]} == podman ]] && printf '%s' "${G_POD[$i]}")" project "$g" snapshots# "${G_NS[$i]}"
	done
	js_table disks
	for ((i = 0; i < ${#D_G[@]}; i++)); do
		g=${D_G[$i]}
		[[ $g =~ ^[0-9]+$ && ${D_KIND[$i]} != backing ]] && js_row backend "${G_B[$g]}" guest "${G_NAME[$g]}" device "${D_DEV[$i]}" kind "${D_KIND[$i]}" path "${D_PATH[$i]}" size_kb# "${D_KB[$i]}"
	done
	js_table snapshots
	for ((i = 0; i < ${#S_G[@]}; i++)); do
		g=${S_G[$i]}
		[[ $g =~ ^[0-9]+$ ]] && js_row backend "${G_B[$g]}" guest "${G_NAME[$g]}" name "${S_NAME[$i]}" taken "${S_WHEN[$i]}" parent "${S_UP[$i]}" holds "${S_ST[$i]}" current? "${S_CUR[$i]}" note "${S_DESC[$i]}"
	done
	js_table storage
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		js_row backend "${P_B[$i]}" kind "${P_KIND[$i]}" pool "${P_POOL[$i]}" name "${P_NAME[$i]}" state "${P_ST[$i]}" size_kb# "${P_CAP[$i]}" used_kb# "${P_USED[$i]}" type "${P_TYPE[$i]}" path "${P_PATH[$i]}" used_by "${P_BY[$i]}"
	done
	js_table networks
	for ((i = 0; i < ${#N_NAME[@]}; i++)); do
		js_row backend "${N_B[$i]}" name "${N_NAME[$i]}" state "${N_ST[$i]}" type "${N_TYPE[$i]}" bridge "${N_BR[$i]}" subnets "${N_SUB[$i]}"
	done
	js_close
}

print_plain() {
	local i g n
	if ! scan_apply <<EOT; then
$(scan_job)
EOT
		printf 'vm: the guests could not be read (is the temporary folder full?)\n' >&2
		return 1
	fi
	printf '\n  VM MANAGER %s\n' "$TOOLBOX_VERSION"
	n=0
	for ((i = 0; i < ${#B_KIND[@]}; i++)); do
		kind_label "${B_KIND[$i]}"
		case ${B_ST[$i]} in up) g=answers ;; partial) g="partly read" ;; denied) g="not allowed" ;; none) g="not installed" ;; *) g="no answer" ;; esac
		[[ ${B_ST[$i]} == none ]] || n=1
		printf '  %-10s %-14s %s\n' "$KL" "$g" "${B_VER[$i]}${B_NOTE[$i]:+  ${B_NOTE[$i]}}"
	done
	((n)) || printf '  none of libvirt, Proxmox, LXD, Incus, Podman, Multipass and Hyper-V is installed\n'
	printf '\n  GUESTS (%s)\n  %-28s %-10s %-10s %-9s %-6s %-8s %-5s %s\n' "${#G_ID[@]}" NAME BACKEND STATE KIND CPUS MEMORY BOOT ADDRESS
	for ((i = 0; i < ${#G_ID[@]}; i++)); do
		cpu_text "${G_CPU[$i]}"
		kb_size "${G_KB[$i]}"
		type_text "$i"
		n=${G_NAME[$i]} g=no
		((${#n} > 28)) && n="${n:0:27}~"
		[[ ${G_AUTO[$i]} == 1 ]] && g=yes
		[[ -n ${G_AUTO[$i]} ]] || g=-
		printf '  %-28s %-10s %-10s %-9s %-6s %-8s %-5s %s\n' "$n" "${G_B[$i]}" "${G_ST[$i]}" "$TT" "${CT:--}" "$KBH" "$g" "${G_IPS[$i]:--}"
	done
	printf '\n  SNAPSHOTS (%s)\n' "${#S_ID[@]}"
	for ((i = 0; i < ${#S_G[@]}; i++)); do
		[[ ${S_G[$i]} =~ ^[0-9]+$ ]] && printf '  %-28s %-28s %-20s %s\n' "${G_NAME[${S_G[$i]}]}" "${S_NAME[$i]}" "${S_WHEN[$i]:--}" "${S_ST[$i]}"
	done
	printf '\n  STORAGE (%s)\n' "${#P_NAME[@]}"
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		kb_size "${P_USED[$i]}"
		n=$KBH
		kb_size "${P_CAP[$i]}"
		printf '  %-10s %-7s %-28s %-8s %-8s %s\n' "${P_B[$i]}" "${P_KIND[$i]}" "${P_NAME[$i]}" "$n" "$KBH" "${P_PATH[$i]}"
	done
	printf '\n  NETWORKS (%s)\n' "${#N_NAME[@]}"
	for ((i = 0; i < ${#N_NAME[@]}; i++)); do printf '  %-10s %-20s %-9s %-10s %-16s %s\n' "${N_B[$i]}" "${N_NAME[$i]}" "${N_ST[$i]}" "${N_TYPE[$i]}" "${N_BR[$i]}" "${N_SUB[$i]}"; done
	printf '\n  HOST\n'
	for ((i = 0; i < ${#HR_KIND[@]}; i++)); do
		case ${HR_KIND[$i]} in mem | cpu) printf '  %-10s %s (running guests may use)%s\n' "${HR_NAME[$i]}" "${HR_VAL[$i]}" "${HR_TEXT[$i]:+  on the host of ${HR_TEXT[$i]}}" ;; esac
	done
	printf '\n  Run ./cli.sh vm in a terminal for the interactive UI.\n\n'
	return 0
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
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'vm: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'vm: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'vm: ./run.sh --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="VM MANAGER"
	TUI_DWG="VMS-031"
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
			act_cli vm "$@"
			exit $?
		fi
		printf 'vm: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
