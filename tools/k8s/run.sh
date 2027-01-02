#!/usr/bin/env bash
# ============================================================================
#  KUBERNETES  (part of CLI TOOLBOX; shows the toolbox release version)
#  Contexts, workloads, pods, services, nodes and events, through kubectl.
#  Sheets 01 contexts  02 workloads  03 pods  04 services + ingresses
#         05 nodes  06 events  07 port forwards
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  switch sheet   Enter  main action
#         X use a context (and make it kubectl's own)   n choose the namespace
#         L logs  e shell  v describe  f port forward  R rollout restart
#         x scale  d delete · drain a node   t cordon a node · stop a forward
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list [CONTEXT [NAMESPACE]]  tables; without CONTEXT no cluster
#         is asked, "." is kubectl's current one. --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    K8S_CONTEXT, K8S_NAMESPACE ("*" = all), K8S_KUBECTL (the program),
#         KUBECONFIG; for actions without the screen and for --check too
#  Needs  kubectl. The context and the namespace go along with every call, so a
#         switch in another terminal changes nothing here. No secrets are shown.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Kubernetes needs bash."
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
# shellcheck source=../../lib/docker.sh
[[ -r ${SCRIPT_DIR}/../../lib/docker.sh ]] && . "${SCRIPT_DIR}/../../lib/docker.sh" # dk_needs_winpty

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=7 # 0 contexts  1 workloads  2 pods  3 services  4 nodes  5 events  6 forwards
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0)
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
TUI_NAME="Kubernetes"
SUBTITLE="workloads, pods, services and nodes, through kubectl"
SHEET_FULL=(CONTEXTS WORKLOADS PODS SERVICES NODES EVENTS FORWARDS)
SHEET_ABBR=(CTX WRK POD SVC NOD EV FWD)
SHEET_COUNTED=(1 1 1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="use"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan
JOB_CL=0
JOB_FOR=""
BUSY_MSG=""
CNT=(0 0 0 0 0 0 0)
FACTS="cur cfg"
F_cur="" F_cfg=""

KB=${K8S_KUBECTL:-kubectl}
KB_TMO=15s # of one request; a stream has none
# A kuberc file may change what a command does without a word on its line.
export KUBECTL_KUBERC=false
unset MSYS_NO_PATHCONV # see kb_raw
ROW_MAX=2000 # rows per kind on the screen; --list, --json and --check have them all
LOG_MAX=33554432
CTX=""      # the context every call names
CTX_CL=""   # its cluster
NS=""       # the namespace that is read, "" = all
CL_READ=0   # the cluster was asked
P_LOC=""    # rows of the kubeconfig and the forwards
P_CL=""     # rows of the cluster
FW_DIR="${TMPDIR:-/tmp}/cli-toolbox-k8s-${UID:-0}"

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
X=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- kubectl ----------------------------------------------------------------
# Git Bash would rewrite "arn:aws:…:cluster/x" and "/bin/sh" into Windows paths.
# Arguments stay as they are; KUBECONFIG=/c/… is still turned into a Windows
# path, which MSYS_NO_PATHCONV would stop.
kb_raw() { MSYS2_ARG_CONV_EXCL='*' "$KB" "$@"; }
kb_cfg() { kb_raw config "$@"; }
kb() { # namespace ("" = none or -A) arguments… : always with the context chosen here
	local n=$1
	shift
	kb_raw --context="$CTX" ${n:+--namespace="$n"} --request-timeout="$KB_TMO" "$@"
}
kb_live() { # the same without an end: logs -f, rollout status
	local n=$1
	shift
	kb_raw --context="$CTX" ${n:+--namespace="$n"} "$@"
}
kb_tty() { # a shell in a pod
	local n=$1
	shift
	if dk_needs_winpty; then
		MSYS2_ARG_CONV_EXCL='*' winpty "$KB" --context="$CTX" --namespace="$n" "$@"
	else kb_live "$n" "$@"; fi
}
have_kb() { command -v "$KB" >/dev/null 2>&1; }

# Names go into commands as they are, so they must be names.
name_ok() { [[ $1 =~ ^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$ ]]; }
port_ok() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (($1 <= 65535)); }

# --- Templates --------------------------------------------------------------
# One object = one line, fields split by \037. Free text goes through "%q", so a
# line break in it cannot start a new line. The last line says that all came.
U=$'\037'
T_META="{{with .metadata}}{{.namespace}}$U{{.name}}$U{{.uid}}$U{{.creationTimestamp}}$U{{.deletionTimestamp}}{{end}}"
T_CTRS='{{range .containers}}{{.name}} {{end}}'
T_PORTS='{{range .containers}}{{range .ports}}{{.containerPort}} {{end}}{{end}}'
T_IMGS='{{range .containers}}{{printf "%q" .image}} {{end}}'
T_STATE='{{.name}}~{{.ready}}~{{.restartCount}}~{{with .state}}{{with .waiting}}w~{{.reason}}~~{{end}}{{with .running}}r~~~{{end}}{{with .terminated}}t~{{.reason}}~{{.exitCode}}~{{.signal}}{{end}}{{end}}~{{with .lastState}}{{with .terminated}}{{.reason}}~{{.exitCode}}~{{.finishedAt}}{{end}}{{end}} '
T_END="{{\"\\n\"}}{{end}}END{{\"\\n\"}}"
T_work="{{range .items}}W$U$T_META$U{{.metadata.generation}}$U{{with .spec}}{{.replicas}}$U{{.paused}}$U{{with .persistentVolumeClaimRetentionPolicy}}{{.whenDeleted}},{{.whenScaled}}{{end}}$U{{with .template.spec}}$T_IMGS$U$T_CTRS$U$T_PORTS{{end}}{{end}}$U{{with .status}}{{.observedGeneration}}$U{{.readyReplicas}}$U{{.updatedReplicas}}$U{{.desiredNumberScheduled}}$U{{.numberReady}}$U{{.updatedNumberScheduled}}$U{{range .conditions}}{{.type}}={{.status}}={{.reason}} {{end}}{{end}}$T_END"
T_pods="{{range .items}}P$U$T_META$U{{with .spec}}{{.nodeName}}$U$T_CTRS$U$T_PORTS$U$T_IMGS$U{{range .volumes}}{{if exists . \"emptyDir\"}}{{.name}} {{end}}{{end}}$U{{range .initContainers}}{{.name}}={{.restartPolicy}} {{end}}{{end}}$U{{range .metadata.ownerReferences}}{{if .controller}}{{.kind}}/{{.name}}{{end}}{{end}}$U{{with .metadata.labels}}{{index . \"pod-template-hash\"}}{{end}}$U{{with .metadata.annotations}}{{if exists . \"kubernetes.io/config.mirror\"}}1{{end}}{{end}}$U{{with .status}}{{.phase}}$U{{.reason}}$U{{.podIP}}$U{{range .initContainerStatuses}}$T_STATE{{end}}$U{{range .containerStatuses}}$T_STATE{{end}}$U{{range .conditions}}{{if eq .type \"PodScheduled\"}}{{if .message}}{{printf \"%q\" .message}}{{end}}{{end}}{{end}}{{end}}$T_END"
T_svc="{{range .items}}S$U$T_META$U{{with .spec}}{{.type}}$U{{.clusterIP}}$U{{range .ports}}{{.name}}~{{.port}}~{{.targetPort}}~{{.nodePort}}~{{.protocol}} {{end}}$U{{range .externalIPs}}{{.}} {{end}}{{.externalName}}$U{{range \$k, \$v := .selector}}{{\$k}}={{\$v}} {{end}}{{end}}$U{{with .status}}{{with .loadBalancer}}{{range .ingress}}{{if .ip}}{{.ip}}{{else}}{{.hostname}}{{end}} {{end}}{{end}}{{end}}$T_END"
T_BACK='{{with .service}}{{.name}}:{{with .port}}{{if .name}}{{.name}}{{else}}{{.number}}{{end}}{{end}}{{end}}{{with .resource}}{{.kind}}/{{.name}}{{end}}'
T_ing="{{range .items}}I$U$T_META$U{{with .spec}}{{.ingressClassName}}$U{{range .rules}}{{\$h := .host}}{{with .http}}{{range .paths}}{{\$h}}~{{with .backend}}$T_BACK{{end}}~{{.path}} {{end}}{{else}}{{\$h}}~~ {{end}}{{end}}{{with .defaultBackend}}*~$T_BACK~ {{end}}$U{{range .tls}}{{range .hosts}}{{.}} {{end}}{{end}}{{end}}$U{{with .status}}{{with .loadBalancer}}{{range .ingress}}{{if .ip}}{{.ip}}{{else}}{{.hostname}}{{end}} {{end}}{{end}}{{end}}$T_END"
T_nodes="{{range .items}}N$U$T_META$U{{with .spec}}{{.unschedulable}}$U{{range .taints}}{{.key}}:{{.effect}} {{end}}{{else}}$U{{end}}$U{{range \$k, \$v := .metadata.labels}}{{\$k}} {{end}}$U{{with .status}}{{range .conditions}}{{.type}}={{.status}}={{.reason}} {{end}}$U{{range .addresses}}{{if eq .type \"InternalIP\"}}{{.address}} {{end}}{{end}}$U{{with .nodeInfo}}{{.kubeletVersion}}$U{{printf \"%q\" .osImage}}$U{{.containerRuntimeVersion}} {{.architecture}}{{else}}$U$U{{end}}$U{{with .allocatable}}{{.cpu}}$U{{.memory}}$U{{.pods}}{{end}}{{end}}$T_END"
T_events="{{range .items}}E$U$T_META$U{{printf \"%q\" .type}}$U{{printf \"%q\" .reason}}$U{{with .involvedObject}}{{printf \"%q\" (print .kind \"/\" .name)}}{{end}}$U{{.count}}$U{{.lastTimestamp}}$U{{.eventTime}}$U{{with .series}}{{.count}}$U{{.lastObservedTime}}{{else}}$U{{end}}$U{{printf \"%q\" .message}}$U{{with .source}}{{printf \"%q\" .component}}{{end}}$T_END"
T_ns="{{range .items}}M$U$T_META$U{{with .status}}{{.phase}}{{end}}$T_END"
# Only names, addresses and the kind of login: no token, no key, no argument.
T_CFG="{{range .clusters}}L$U{{printf \"%q\" .name}}$U{{with .cluster}}{{printf \"%q\" .server}}$U{{index . \"insecure-skip-tls-verify\"}}{{end}}{{\"\\n\"}}{{end}}{{range .users}}A$U{{printf \"%q\" .name}}$U{{with .user}}{{if .exec}}program {{printf \"%q\" .exec.command}}{{end}}{{if .token}} token{{end}}{{if .tokenFile}} token file{{end}}{{if index . \"client-certificate-data\"}} certificate{{end}}{{if index . \"client-certificate\"}} certificate file{{end}}{{if .username}} password{{end}}{{if index . \"auth-provider\"}} auth provider{{end}}{{end}}{{\"\\n\"}}{{end}}{{range .contexts}}C$U{{printf \"%q\" .name}}$U{{with .context}}{{printf \"%q\" .cluster}}$U{{printf \"%q\" .user}}$U{{with .namespace}}{{printf \"%q\" .}}{{end}}{{end}}{{\"\\n\"}}{{end}}D$U{{with index . \"current-context\"}}{{printf \"%q\" .}}{{end}}{{\"\\n\"}}END{{\"\\n\"}}"

# The lines of the templates -> "Y|sheet|kind|name|namespace|state|code|fields|note"
# (lib/rows.sh). Nothing leaves but printable text; "|" in a value becomes "!".
AWK_LIB='
function clean(s) {
	gsub(/<no value>/, "", s); gsub(/[\001-\036\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); gsub(/\|/, "!", s)
	return s
}
function unq(s) { # a "%q" text
	if (substr(s, 1, 1) != "\"") return s ~ /^%!q/ ? "" : s # no text there
	s = substr(s, 2, length(s) - 2)
	gsub(/\\\\/, "\001", s); gsub(/\\"/, "\"", s); gsub(/\\[nrt]/, " ", s); gsub(/\\(x..|u....|U........|[abfv])/, "?", s)
	gsub(/\001/, "\\", s)
	return s
}
function unqs(s,   o) { # several of them
	o = ""
	while (match(s, /"([^"\\]|\\.)*"/)) { o = o (o == "" ? "" : " ") unq(substr(s, RSTART, RLENGTH)); s = substr(s, RSTART + RLENGTH) }
	return o
}
function num(s) { return s ~ /^[0-9]+$/ && length(s) < 10 ? s + 0 : 0 }
function epoch(t,   y, m, d, era, yoe, doy) {
	if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) return 0
	y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
	if (m <= 2) y--
	era = int(y / 400); yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return (era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468) * 86400 + substr(t, 12, 2) * 3600 + substr(t, 15, 2) * 60 + substr(t, 18, 2)
}
function age(t,   e) { e = epoch(t); if (!e) return ""; e = now - e; return sprintf("%d", e < 0 ? 0 : e) }
function trim(s) { sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
function row(sh, kind, name, ns, val, code, x, note,   k) {
	k = kind SUBSEP code
	cnt[kind]++
	r[k, ++n[k]] = "Y|" sh "|" kind "|" name "|" ns "|" val "|" code "|" x "|" note
}
function put(kind, head,   i, c, a, left, k) { # what is broken first
	left = max ? max : 1e9
	if (head != "" && cnt[kind]) print "Y|" substr(head, 1, 1) "|group|" substr(head, 3) "|||h||"
	split("r y g d", a, " ")
	for (c = 1; c <= 4; c++) { k = kind SUBSEP a[c]; for (i = 1; i <= n[k] && left > 0; i++) { print r[k, i]; left-- } }
}
function more(sh, kind) { if (max && cnt[kind] > max) print "Y|" sh "|more|" cnt[kind] - max " more " kind " not shown||" cnt[kind] "|d||n chooses one namespace; --list shows everything" }
function owner(o, h,   k, v) {
	k = o; sub(/\/.*/, "", k); v = substr(o, length(k) + 2)
	if (k == "ReplicaSet") { if (h != "" && length(v) > length(h) + 1 && substr(v, length(v) - length(h)) == "-" h) return "deploy/" substr(v, 1, length(v) - length(h) - 1); return "rs/" v }
	if (k == "StatefulSet") return "sts/" v
	if (k == "DaemonSet") return "ds/" v
	if (k == "") return ""
	return tolower(k) "/" v
}
'
AWK_PODS='
# What kubectl calls STATUS: the reason of the first init container that is not
# done, else of a container that waits or ended, else the phase.
function podstate(del, phase, reason, init, pol,   a, b, k, i, j, st, done, al) {
	st = reason != "" ? reason : phase
	restarts = ready = total = running = bad = 0; last = ""; lastend = 0
	k = split(trim(init), a, " "); j = split(trim(pol), b, " ")
	for (i = 1; i <= j; i++) if (b[i] ~ /=Always$/) { sub(/=.*/, "", b[i]); al[b[i]] = 1 }
	done = 1
	for (i = 1; i <= k; i++) {
		split(a[i], f, "~")
		restarts += num(f[3])
		if (f[4] == "t" && f[6] == "0") continue
		if (f[4] == "r" && (f[1] in al)) continue
		done = 0
		if (f[4] == "t") st = "Init:" (f[5] != "" ? f[5] : "ExitCode:" f[6])
		else if (f[4] == "w" && f[5] != "" && f[5] != "PodInitializing") st = "Init:" f[5]
		else st = "Init:" (i - 1) "/" k
		break
	}
	return done ? "" : st
}
function inits(s) { gsub(/=[^ ]*/, "", s); return trim(s) }
function podrow(   st, init, k, a, i, code, note, own, x, ag, run) {
	init = podstate($6, $16, $17, $19, $12)
	st = $17 != "" ? $17 : $16
	k = split(trim($20), a, " "); total = split(trim($8), f, " "); ag = age($5)
	for (i = k; i >= 1; i--) {
		split(a[i], f, "~")
		restarts += num(f[3])
		if (f[2] == "true") ready++
		if (f[8] != "" || f[9] != "") { last = f[1] ": " f[8] (f[9] != "" ? " (" num(f[9]) ")" : ""); lastend = epoch(f[10]) }
		if (init != "") continue
		if (f[4] == "w" && f[5] != "") st = f[5]
		else if (f[4] == "t") st = f[5] != "" ? f[5] : (num(f[7]) ? "Signal:" num(f[7]) : "ExitCode:" num(f[6]))
		else if (f[4] == "r" && f[2] == "true") run = 1
	}
	if (init != "") st = init
	else if (st == "Completed" && run) st = ready == total ? "Running" : "NotReady"
	else if (st == "Running" && ready < total) st = "NotReady"
	if ($6 != "") st = "Terminating"
	code = "y"; note = ""
	if (st == "Running") code = "g"
	else if (st == "Completed" || st == "Succeeded") code = "d"
	else if (st ~ /BackOff|Err|OOM|Evicted|Failed|Invalid|NodeLost|CannotRun|ExitCode:[1-9]|Signal:|Unknown|DeadlineExceeded/) code = "r"
	if ($21 != "" && $7 == "") note = unq($21)
	else if (last != "" && code != "d") {
		note = "last end of " last
		if (code == "g" && now - lastend < 600) { code = "y"; note = "restarted a moment ago, " note }
	}
	own = owner($13, $14)
	x = $4 U ag U ready "/" total U restarts U $18 U $7 U own U trim($8) U trim($9) U trim($11) U $15 U unqs($10) U ($16 == "Succeeded" || $16 == "Failed" ? 1 : 0) U inits($12)
	row(2, "pod", $3, $2, st, code, x, note)
}
'
# File names say the kind: -v kinds="deploy sts …" in the order of the files.
AWK_ROWS='
BEGIN {
	FS = U; split(kinds, K, " ")
	j = split("ns M deploy W sts W ds W pods P svc S ing I nodes N events E", w, " ")
	for (i = 1; i < j; i += 2) letter[w[i]] = w[i + 1]
}
FNR == 1 || FILENAME != fn { if (FILENAME != fn) { fn = FILENAME; kind = fn; sub(/^.*\//, "", kind) } }
{ $0 = clean($0) }
$0 == "END" { whole[kind] = 1; next }
# Only the letter of its own template: no text in an event can pass as a pod.
NF < 5 || $1 != letter[kind] { next }
$1 == "W" {
	if (kind == "ds") { want = num($17); rd = num($18); up = num($19) } else { want = $8 == "" ? 1 : num($8); rd = num($15); up = num($16) }
	ag = age($5); note = ""
	if ($6 != "") { code = "y"; note = "being deleted" }
	else if (!want) code = "d"
	else if (rd < want) { code = rd || ag + 0 < 60 ? "y" : "r"; note = want - rd " of " want " not ready" }
	else if (up < want || num($14) < num($7)) { code = "y"; note = "rolling out: " up " of " want " updated" }
	else code = "g"
	if ($20 ~ /Progressing=False/) { code = "r"; note = "the rollout is stuck" (note != "" ? ": " note : "") }
	if ($20 ~ /ReplicaFailure=True/) { code = "r"; note = "pods cannot be made (see the events)" }
	if ($9 == "true") note = "rollout paused" (note != "" ? ", " note : "")
	row(1, kind, $3, $2, rd "/" want, code, $4 U ag U want U rd U up U unqs($11) U trim($12) U trim($13) U $10 U ($9 == "true"), note)
	next
}
$1 == "P" { podrow(); next }
$1 == "S" {
	t = p = ""; c = split(trim($9), a, " ")
	for (i = 1; i <= c; i++) {
		split(a[i], f, "~")
		t = t (i > 1 ? ", " : "") (f[1] != "" ? f[1] " " : "") num(f[2]) (f[3] != "" && f[3] != f[2] ? "→" f[3] : "") "/" f[5] (num(f[4]) ? " node " num(f[4]) : "")
		if (f[5] == "TCP") p = p (p == "" ? "" : " ") num(f[2])
	}
	ext = trim(trim($12) " " trim($10)); code = "g"; note = ""
	if ($7 == "LoadBalancer" && trim($12) == "") { code = "y"; note = "no address from a load balancer" }
	if ($7 == "ExternalName") code = "d"
	row(3, "svc", $3, $2, $7, code, $4 U age($5) U $8 U t U ext U p U trim($11), note)
	next
}
$1 == "I" {
	c = split(trim($8), a, " "); t = h = b = ""
	for (i = 1; i <= c; i++) {
		split(a[i], f, "~"); s = substr(a[i], length(f[1]) + length(f[2]) + 3) # a path may hold "~"
		if (f[1] == "") f[1] = "*"
		t = t (i > 1 ? ", " : "") f[1] s (f[2] != "" ? " → " f[2] : "")
		if (index(" " h " ", " " f[1] " ") == 0) h = h (h == "" ? "" : " ") f[1]
		sub(/:.*/, "", f[2]); b = b " " f[2] " "
	}
	code = "g"; note = ""
	if (trim($10) == "") { code = "y"; note = "no address yet: does an ingress controller serve class " ($7 == "" ? "(none)" : $7) "?" }
	row(3, "ing", $3, $2, $7 == "" ? "no class" : $7, code, $4 U age($5) U h U t U trim($10) U trim($9) U b, note)
	next
}
$1 == "N" {
	st = "NotReady"; code = "r"; bad = ""; c = split(trim($10), a, " ")
	for (i = 1; i <= c; i++) {
		split(a[i], f, "=")
		if (f[1] == "Ready") { if (f[2] == "True") { st = "Ready"; code = "g" } else if (f[2] == "Unknown") bad = bad " no word from its kubelet," }
		else if (f[2] == "True") bad = bad " " f[1] ","
	}
	sub(/,$/, "", bad); bad = trim(bad)
	if (code == "g" && bad != "") code = "y"
	if ($7 == "true") { st = st == "Ready" ? "cordoned" : "NotReady"; if (code == "g") code = "y"; bad = bad (bad == "" ? "" : ", ") "takes no new pods" }
	c = split($9, a, " "); t = ""
	for (i = 1; i <= c; i++) if (a[i] ~ /^node-role\.kubernetes\.io\//) t = t (t == "" ? "" : " ") substr(a[i], 25)
	m = $16; if (m ~ /^[0-9]+Ki$/) m = sprintf("%.1fG", m / 1048576)
	row(4, "node", $3, "", st, code, $4 U age($5) U t U $12 U trim($11) U unq($13) U $15 U m U $17 U trim($8) U $14 U ($7 == "true"), bad)
	next
}
$1 == "E" {
	t = $14 != "" ? $14 : ($11 != "" ? $11 : ($12 != "" ? $12 : $5)); c = num($13); if (c < num($10)) c = num($10); if (!c) c = 1
	m = unq($15); gsub(/\|/, "!", m); o = unq($9); $7 = unq($7); k = o; sub(/\/.*/, "", k)
	o = tolower(k) substr(o, length(k) + 1)
	print sprintf("%012d", epoch(t)) " Y|5|event|" o "|" $2 "|" unq($8) "|" ($7 == "Warning" ? "y" : "d") "|" $4 U age(t) U c U $7 U unq($16) "|" m >ev
	next
}
$1 == "M" { row(0, "ns", $3, "", $7, $7 == "Active" ? "g" : "y", $4 U age($5), $7 == "Terminating" ? "being deleted" : ""); next }
END {
	put("ns", "0 NAMESPACES"); more(0, "ns")
	put("deploy", "1 DEPLOYMENTS"); more(1, "deploy"); put("sts", "1 STATEFUL SETS"); more(1, "sts"); put("ds", "1 DAEMON SETS"); more(1, "ds")
	put("pod", ""); more(2, "pod")
	put("svc", "3 SERVICES"); more(3, "svc"); put("ing", "3 INGRESSES"); more(3, "ing")
	put("node", "")
	split("ns deploy sts ds pods svc ing nodes events", a, " "); split("0 1 1 1 2 3 3 4 5", at, " ")
	for (i = 1; i in K; i++) if (!(K[i] in whole)) for (j = 1; j in a; j++) if (a[j] == K[i]) print "Y|" at[j] "|err|" K[i] "||not read|r||the answer was cut short"
}'
AWK_CFG='
BEGIN { FS = U }
{ $0 = clean($0) }
$0 == "END" { whole = 1; next }
$1 == "L" { s = unq($3); sub(/\/\/[^\/@]*@/, "//", s); sub(/[?#].*/, "", s); srv[unq($2)] = s; ins[unq($2)] = $4 == "true"; next }
$1 == "A" { a = $3; gsub(/"/, "", a); auth[unq($2)] = trim(a); next }
$1 == "C" { c[++k] = $2; cl[k] = unq($3); us[k] = unq($4); ns[k] = unq($5); next }
$1 == "D" { cur = unq($2) }
END {
	print "F|cur|" cur
	if (!whole) print "F|cfg|the answer was cut short"
	if (k) print "Y|0|group|CONTEXTS|||h||"
	for (i = 1; i <= k; i++) {
		m = unq(c[i]); q = c[i]; gsub(/\\[\\"]/, "", q)
		bad = index(q, "\\") || index(q, "!") || m == "" # an escaped sign, or one that was "|": not the real name
		s = srv[cl[i]]; note = ""
		if (!(cl[i] in srv)) note = "its cluster is not in the kubeconfig"
		else if (ins[cl[i]]) note = "TLS certificate checks are off"
		else if (s ~ /^http:/) note = "no TLS: the login goes over the wire in the clear"
		if (bad) note = "a name this tool does not pass on"
		print "Y|0|" (bad ? "odd" : "ctx") "|" m "|||" (bad ? "d" : note != "" ? "y" : "g") "|" cl[i] U s U us[i] U auth[us[i]] U ns[i] "|" note
	}
}'

# --- Reading ------------------------------------------------------------------
KINDS="ns deploy sts ds pods svc ing nodes events"
kind_sheet() { # kind -> KSH, the sheet its error stands on, and KW, its name
	case $1 in
	ns) KSH=0 KW=namespaces ;;
	deploy) KSH=1 KW=deployments ;;
	sts) KSH=1 KW="stateful sets" ;;
	ds) KSH=1 KW="daemon sets" ;;
	pods) KSH=2 KW=pods ;;
	svc) KSH=3 KW=services ;;
	ing) KSH=3 KW=ingresses ;;
	nodes) KSH=4 KW=nodes ;;
	*) KSH=5 KW=events ;;
	esac
}

err_text() { # file of stderr, exit code -> ET (its last line, secrets hidden), ES (a word for the list)
	local l
	ET="" ES="not read"
	if [[ -r $1 ]]; then
		while IFS= read -r l || [[ -n $l ]]; do
			l=${l%$'\r'}
			[[ -n ${l//[[:space:]]/} ]] && ET=$l
		done <"$1"
	fi
	act_mask "${ET:-kubectl ended with code $2}"
	ET=${ACT_AM//|/!}
	case $ET in
	*"(Forbidden)"* | *" is forbidden"*) ES="not allowed" ;;
	*"have a resource type"*) ES="not in this cluster" ;;
	*Unauthorized* | *"must be logged in"* | *"getting credentials"*) ES="login refused" ;;
	"timed out after"* | *"deadline exceeded"* | *"Client.Timeout"*) ES="no answer" ;;
	"Unable to connect"* | *"connection refused"* | *"no such host"* | *"did you specify the right host"*) ES="no connection" ;;
	esac
}

scan_job() { # 0 = the kubeconfig and the forwards, 1 = the cluster too ; [rows per kind, 0 = all]
	local d k t l
	bg_dir || return 1
	d=$(mktemp -d "$BG_DIR/scan.XXXXXX") || return 1
	ut_cap "$d" cfg 15 kb_cfg view -o "go-template=$T_CFG"
	if (($1)); then
		for k in $KINDS; do
			case $k in deploy | sts | ds) t=$T_work ;; *) t=T_$k t=${!t} ;; esac
			case $k in
			ns | nodes) ut_cap "$d" "$k" 45 kb "" get "$k" -o "go-template=$t" ;;
			*) if [[ -n $NS ]]; then ut_cap "$d" "$k" 45 kb "$NS" get "$k" -o "go-template=$t"; else ut_cap "$d" "$k" 45 kb "" get "$k" -A -o "go-template=$t"; fi ;;
			esac
		done
	fi
	wait
	ut_rc "$d" cfg
	if ((RCN)); then
		err_text "$d/cfg.err" "$RCN"
		rw_fact cfg "$ET"
	else LC_ALL=C awk -v U="$U" "$AWK_LIB$AWK_CFG" "$d/cfg"; fi
	fw_rows
	printf '== cluster\n'
	if (($1)); then
		for k in $KINDS; do
			ut_rc "$d" "$k"
			((RCN)) || continue
			err_text "$d/$k.err" "$RCN"
			kind_sheet "$k"
			rw_row "$KSH" err "$KW" "$k" "$ES" r "" "$ET"
			printf 'END\n' >"$d/$k"
		done
		ut_now
		# shellcheck disable=SC2086 # our own words; the kind is the file's name
		(cd "$d" && LC_ALL=C awk -v U="$U" -v now="$UT_AT" -v max="${2:-0}" -v ev=ev -v kinds="$KINDS" "$AWK_LIB$AWK_PODS$AWK_ROWS" $KINDS)
		[[ -s $d/ev ]] && LC_ALL=C sort -rn "$d/ev" | if ((${2:-0})); then head -n 500; else cat; fi | while IFS= read -r l; do
			l=${l#* }
			act_mask "${l##*|}" # a message may quote an address with a token in it
			printf '%s|%s\n' "${l%|*}" "$ACT_AM"
		done
	fi
	printf 'F|end|1\n'
	rm -rf -- "$d"
}

xsplit() { # fields -> X
	local IFS=$U g=1
	[[ $- == *f* ]] && g=0
	set -f
	# shellcheck disable=SC2206
	X=($1)
	((g)) && set +f
	return 0
}

prod_ctx() { # the toolbox's production switch (lib/tui.sh) for the chosen context
	# The same patterns (prod= in settings.conf) plus "*prod*" are asked with the
	# names of the context and its cluster. Then the context is what has to be typed.
	local n hit=0
	for n in "$CTX" "$CTX_CL"; do
		[[ -n $n ]] || continue
		HOSTNAME=$n TOOLBOX_REMOTE="" TOOLBOX_PROD=0 TOOLBOX_PROD_NAMES="${TOOLBOX_PROD_NAMES:-} *prod*" prod_set
		((PROD_ON)) && hit=1
	done
	prod_set
	((hit)) && PROD_ON=1 PROD_HOST=$CTX
	return 0
}

set_ctx() { # context name : use it here; its cluster is not asked yet
	local i
	CTX=$1 CTX_CL="" NS="" P_CL="" CL_READ=0
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == ctx && ${Y_KEY[$i]} == "$1" ]] || continue
		xsplit "${Y_X[$i]}"
		CTX_CL=${X[0]}
		name_ok "${X[4]:-}" && NS=${X[4]}
	done
	[[ -n ${K8S_NAMESPACE:-} ]] && { if [[ $K8S_NAMESPACE == "*" ]]; then NS=""; elif name_ok "$K8S_NAMESPACE"; then NS=$K8S_NAMESPACE; fi; }
	prod_ctx
}

merge() { # the parts -> the rows of all sheets
	local i keep=$CTX kcl=$CTX_CL
	rw_apply <<EOF2
$P_LOC
$P_CL
EOF2
	CNT[0]=0
	((CL_READ)) || for i in 1 2 3 4 5; do CNT[i]=""; done # not asked is not 0
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		case ${Y_KIND[$i]} in
		ctx)
			CNT[0]=$((CNT[0] + 1))
			xsplit "${Y_X[$i]}"
			CTX=${Y_KEY[$i]} CTX_CL=${X[0]}
			prod_ctx
			[[ $PROD_HOST == "$CTX" ]] && ((PROD_ON)) && Y_NOTE[i]="production${Y_NOTE[$i]:+ · ${Y_NOTE[$i]}}"
			if [[ $CTX == "$keep" ]]; then Y_VAL[i]="in use"; elif [[ $CTX == "$F_cur" ]]; then Y_VAL[i]="kubectl's"; else Y_CODE[i]=d; fi
			;;
		err) ((Y_SH[i])) && CNT[Y_SH[i]]="?" ;;
		ns) [[ -n $NS && ${Y_KEY[$i]} == "$NS" ]] && Y_VAL[i]="in use" ;;
		esac
	done
	CTX=$keep CTX_CL=$kcl
	prod_ctx
}

take() { # text of scan_job, 1 = with the cluster
	[[ $1 == *$'\n''F|end|1' ]] || return 1
	P_LOC=${1%%'== cluster'*}
	if (($2)); then
		P_CL=${1#*$'== cluster\n'} CL_READ=1
	fi
	merge
	if [[ -z $CTX ]]; then
		set_ctx "${K8S_CONTEXT:-$F_cur}"
		merge
	fi
	return 0
}

start_scan() { # [toast when finished] : what the open sheets need
	SCAN_DONE_MSG=${1:-}
	JOB_CL=0
	[[ -n $CTX ]] && ((CL_READ || (SHEET > 0 && SHEET < 6))) && JOB_CL=1
	BUSY_MSG="reading the kubeconfig…"
	((JOB_CL)) && BUSY_MSG="asking $CTX…"
	JOB_FOR=$CTX$U$NS
	ctl_clean BUSY_MSG "$BUSY_MSG"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job "$JOB_CL" "$ROW_MAX" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}

need_scan() { # a sheet of the cluster is open and the cluster was not asked yet
	((SHEET > 0 && SHEET < 6 && ! CL_READ)) && [[ -n $CTX ]] || return 1
	[[ $JOB == scan && $JOB_CL == 1 ]] && return 1
	start_scan
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 k
	bg_poll || rc=$?
	((rc == 1)) && return 1
	if [[ $JOB == act ]]; then
		JOB=""
		if ((rc == 0)); then act_apply; else toast "it was stopped" "$YE"; fi
		rc=$TOAST k=$TOASTC
		start_scan
		toast "$rc" "$k"
		return 0
	fi
	JOB=""
	LOADED=1
	# Another context or namespace was chosen meanwhile: these rows are not of it.
	[[ $JOB_FOR == "$CTX$U$NS" ]] || JOB_CL=0
	if ((rc == 0)) && take "$(<"$BG_OUT")" "$JOB_CL"; then
		build_list
		[[ -z $SCAN_DONE_MSG ]] || toast "$SCAN_DONE_MSG" "$GR"
		((JOB_CL)) || need_scan
	else
		if ((JOB_CL)); then
			CL_READ=1 # asked; r asks again
			[[ -n $P_CL ]] || for rc in 1 2 3 4 5; do P_CL+="Y|$rc|err|cluster||not read|r||the reading was stopped; r tries again"$'\n'; done
			merge
		fi
		build_list
		toast "could not read it — press r to retry" "$RE"
	fi
	return 0
}

NO_SCAN=0 # a screen closes while another context is set for a moment
on_return() { ((NO_SCAN)) || start_scan; }

# --- Port forwards ------------------------------------------------------------
# A forward is a kubectl of its own that outlives this tool, one file per local
# port: "pid|namespace|target|remote port|since", the context, and its proof of
# identity: when it started and its command line. A pid alone may be another program.
fw_dir() { # the folder is ours alone, or it is not used
	[[ -d $FW_DIR || -n $GATE ]] || (umask 077 && mkdir -- "$FW_DIR") 2>/dev/null
	[[ -d $FW_DIR && ! -L $FW_DIR && -O $FW_DIR ]]
}
fw_ident() { # pid -> FC, when it started and the command line it runs now ; "" = no such process
	local w=""
	local -a st
	FC=""
	if [[ -r /proc/self/stat ]]; then
		{ read -r w <"/proc/$1/stat"; } 2>/dev/null
		read -r -a st <<<"${w##*) }"
		[[ ${st[0]:-Z} != Z && -n ${st[19]:-} ]] || return 0 # Z = ended, nobody asked for its result
		FC="${st[19]} "
		# (k3s is also a kubectl, and shows itself as just that word)
		{ while IFS= read -r -d '' w || [[ -n $w ]]; do FC+="$w "; done <"/proc/$1/cmdline"; } 2>/dev/null
	else FC=$(LC_ALL=C ps -ww -o lstart= -o command= -p "$1" 2>/dev/null); fi
	FC=${FC//[[:cntrl:]]/?}
}
fw_load() { # local port -> FP FX FN FT FR FS, FL (still running) ; 1 = there is none
	local cmd=""
	FP="" FX="" FN="" FT="" FR="" FS="" FL=0
	port_ok "$1" && fw_dir && [[ -f $FW_DIR/$1.fwd ]] || return 1
	{
		IFS='|' read -r FP FN FT FR FS
		IFS= read -r FX
		IFS= read -r cmd
	} <"$FW_DIR/$1.fwd"
	[[ $FP =~ ^[1-9][0-9]{0,9}$ ]] && port_ok "$FR" && name_ok "$FN" && name_ok "${FT#*/}" || return 1
	fw_ident "$FP"
	[[ -n $cmd && $FC == "$cmd" ]] && FL=1
	return 0
}
fw_rows() {
	local f p l why st c
	fw_dir || return 0
	for f in "$FW_DIR"/*.fwd; do
		p=${f##*/} p=${p%.fwd}
		fw_load "$p" || continue
		why="" st=running c=g
		if ((! FL)); then
			st=ended c=r
			if [[ -r $FW_DIR/$p.log ]]; then while IFS= read -r l; do [[ $l == "Forwarding from"* || $l == "Handling connection"* ]] || why=$l; done <"$FW_DIR/$p.log"; fi
			act_mask "$why"
			why=${ACT_AM//|/!}
		fi
		FX=${FX//[[:cntrl:]]/?}
		printf 'Y|6|fwd|127.0.0.1:%s|%s|%s|%s|%s|%s\n' "$p" "$FN" "$st" "$c" "$p$U${FX//|/!}$U$FT$U$FR$U$FP$U${FS//[^0-9: -]/}" "$why"
	done
}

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
	0) COLH=(CONTEXT STATE AGE "CLUSTER:30" "NAMESPACE:20" "USER:30" "SERVER:44") ;;
	1) COLH=(WORKLOAD READY AGE "NAMESPACE:24" "IMAGES:60") ;;
	2) COLH=(POD STATUS AGE "READY:6" "RST:5:r" "NAMESPACE:24" "OWNER:34" "NODE:24" "IP:39") ;;
	3) COLH=(NAME TYPE AGE "NAMESPACE:24" "PORTS / ROUTES:60" "ADDRESS:39") ;;
	4) COLH=(NODE STATUS AGE "ROLES:24" "VERSION:18" "IP:39" "CPU:6:r" "MEM:8:r") ;;
	5) COLH=(OBJECT REASON AGE "N:5:r" "NAMESPACE:24" "MESSAGE:90") ;;
	*) COLH=(FORWARD STATE "" "TARGET:40" "PORT:6:r" "NAMESPACE:24" "CONTEXT:34" "SINCE:16") ;;
	esac
}

row_cols() { # item index -> ROWC, ROWA
	local n=${Y_ARG[$1]}
	xsplit "${Y_X[$1]}"
	age_to "${X[1]:-}"
	ROWA=$AGE
	case ${Y_KIND[$1]} in
	ctx) ROWA="" ROWC=("${X[0]}" "${X[4]:-}" "${X[2]:-}" "${X[1]:-}") ;;
	deploy | sts | ds) ROWC=("$n" "${X[5]:-}") ;;
	pod) ROWC=("${X[2]:-}" "${X[3]:-}" "$n" "${X[6]:-}" "${X[5]:-}" "${X[4]:-}") ;;
	svc) ROWC=("$n" "${X[3]:-}" "${X[4]:-${X[2]:-}}") ;;
	ing) ROWC=("$n" "${X[3]:-}" "${X[4]:-}") ;;
	node) ROWC=("${X[2]:-}" "${X[3]:-}" "${X[4]:-}" "${X[6]:-}" "${X[7]:-}") ;;
	event) ROWC=("${X[2]:-}" "$n" "${Y_NOTE[$1]}") ;;
	fwd) ROWA="" ROWC=("${X[2]}" "${X[3]:-}" "$n" "${X[1]}" "${X[5]:-}") ;;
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
ns_word() { if [[ -n $NS ]]; then NW="namespace $NS"; else NW="all namespaces"; fi; }

prim_label() {
	PRIM=refresh
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	ctx) PRIM="use it here" ;;
	ns) PRIM="show this one" ;;
	deploy | sts | ds | pod) PRIM=logs ;;
	svc | ing | node | event) PRIM=describe ;;
	fwd) if [[ ${Y_VAL[$GI]} == running ]]; then PRIM=stop; else PRIM="start again"; fi ;;
	esac
}

det_none() {
	if ((! LOADED)); then
		det_head "kubernetes"
		DL+=("${TX}Reading the kubeconfig…${R}")
	elif ! have_kb; then
		det_head "kubectl is not installed"
		dl_wrap "$TX" "This tool does everything through kubectl. Install it, or name the program in K8S_KUBECTL, then press r."
		DL+=("")
		dl_wrap "$DI" "https://kubernetes.io/docs/tasks/tools/"
		if on_windows; then DL+=("${DI}winget install Kubernetes.kubectl${R}"); else DL+=("${DI}brew install kubectl${R}" "${DI}sudo snap install kubectl --classic${R}"); fi
	elif [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}" "")
		DL+=("${TX}Another word, or${R} ${B}Esc${R}${TX} to clear the search.${R}")
	elif [[ -n $F_cfg ]]; then
		det_head "the kubeconfig cannot be read"
		dl_wrap "$RE" "$F_cfg"
	elif ((SHEET == 6)); then
		DL+=("${DI}no port forwards${R}" "")
		dl_wrap "$TX" "f on a service, a pod or a workload opens a port of it on 127.0.0.1. It stays open when you leave this tool."
	elif ((${#Y_KIND[@]} == 0)) || { ((SHEET == 0)) && [[ -z $QUERY ]]; }; then
		det_head "no context"
		dl_wrap "$TX" "No cluster is set up for kubectl: the kubeconfig has no context."
		DL+=("")
		dl_wrap "$DI" "It is read from KUBECONFIG, else from ~/.kube/config. Your provider's command writes it (aws eks update-kubeconfig, gcloud container clusters get-credentials, …)."
	elif [[ -z $CTX ]]; then
		DL+=("${DI}no context chosen${R}" "")
		dl_wrap "$TX" "Choose one on the first sheet: kubectl has no current one."
	elif bg_busy || ((! CL_READ)); then
		DL+=("${TX}Asking the cluster…${R}")
	else
		ns_word
		DL+=("${DI}nothing here${R}" "")
		dl_wrap "$TX" "$CTX answered: there is nothing of this kind${NS:+ in $NW}."
		[[ -z $NS ]] || { DL+=("") && dl_keys "n|another namespace"; }
	fi
}

det_pods_of() { # owner namespace : its pods, from the last reading
	local i st=""
	local -a it=()
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == pod && ${Y_ARG[$i]} == "$2" && ${Y_X[$i]} == *"$U$1$U"* ]] || continue
		it+=("${Y_VAL[$i]}  ${Y_KEY[$i]}")
	done
	((${#it[@]})) || return 0
	det_sub "pods ${#it[@]}"
	for ((i = 0; i < ${#it[@]} && i < 40; i++)); do
		st=${it[$i]}
		dl_wrap "$MU" "$st" 1
	done
	((i < ${#it[@]})) && DL+=("${DI}(+$((${#it[@]} - i)) more)${R}")
	return 0
}

build_details() { # [visible rows]
	local i k c v n
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_none
		return
	fi
	i=$GI k=${Y_KIND[$GI]} c=${Y_CODE[$GI]} v=${Y_VAL[$GI]} n=${Y_ARG[$GI]}
	xsplit "${Y_X[$i]}"
	age_to "${X[1]:-}"
	det_head "${Y_KEY[$i]}"
	[[ -z $v ]] || det_state "$c" "$v"
	if [[ -n ${Y_NOTE[$i]} ]]; then
		if [[ $c == [yr] ]]; then dl_wrap "$YE" "${Y_NOTE[$i]}"; else dl_wrap "$TX" "${Y_NOTE[$i]}"; fi
	fi
	case $k in
	ctx | odd)
		det_field cluster "${X[0]:-}"
		det_long server "${X[1]:-}" 2
		det_field user "${X[2]:-}"
		det_field login "${X[3]:-}"
		det_field namespace " ${X[4]:-(none set)}"
		[[ ${Y_KEY[$i]} == "$F_cur" ]] && dl_wrap "$DI" "The current context of kubectl."
		dl_wrap "$DI" "Nothing is asked before you open a sheet of the cluster."
		cta_mark
		if [[ $k == odd ]]; then return; fi
		dl_cta "$c" "${v:-ready}" "use it in this tool"
		dl_keys "X|also as kubectl's own" "n|namespace"
		;;
	ns)
		det_field age "$AGE"
		cta_mark
		dl_cta "$c" "$v" "show only this one"
		dl_keys "v|describe" "n|all, or by name" "d|delete"
		;;
	deploy | sts | ds)
		det_field namespace " $n"
		det_field age "$AGE"
		det_field pods "${X[3]:-0} of ${X[2]:-0} ready, ${X[4]:-0} updated"
		det_list images "${X[5]:-}" " "
		[[ -n ${X[7]:-} ]] && det_field ports "${X[7]}"
		[[ ${X[8]:-} == Delete,* ]] && dl_wrap "$YE" "Deleting it deletes its volume claims too."
		[[ ${X[8]:-} == *,Delete ]] && dl_wrap "$YE" "Scaling it down deletes the volume claims of the pods that go."
		det_pods_of "$k/${Y_KEY[$i]}" "$n"
		cta_mark
		dl_cta "$c" "$v" logs
		if [[ $k == ds ]]; then
			dl_keys "v|describe" "R|restart" "e|shell" "d|delete"
		else dl_keys "v|describe" "R|restart" "x|scale" "e|shell" "f|forward" "d|delete"; fi
		;;
	pod)
		det_field namespace " $n"
		det_field age "$AGE"
		det_field ready "${X[2]:-}"
		det_field restarts "${X[3]:-}"
		det_field owner "${X[6]:-nothing: it is not made again}"
		det_field node "${X[5]:-}"
		det_field ip "${X[4]:-}"
		det_list runs "${X[7]:-}" " "
		det_list images "${X[11]:-}" " "
		[[ -n ${X[8]:-} ]] && det_field ports "${X[8]}"
		[[ -n ${X[9]:-} ]] && det_field emptydir "${X[9]}"
		cta_mark
		dl_cta "$c" "$v" logs
		dl_keys "e|shell" "v|describe" "f|forward" "d|delete"
		;;
	svc)
		det_field namespace " $n"
		det_field age "$AGE"
		det_field address "${X[2]:-}"
		[[ -n ${X[4]:-} ]] && det_list outside "${X[4]}" " "
		det_long ports "${X[3]:-}" 6
		if [[ -n ${X[6]:-} ]]; then det_long selects "${X[6]}"; else dl_wrap "$DI" "It selects no pods by itself."; fi
		cta_mark
		dl_cta "$c" "$v" describe
		dl_keys "f|forward" "d|delete"
		;;
	ing)
		det_field namespace " $n"
		det_field age "$AGE"
		det_field address "${X[4]:-}"
		det_field tls "${X[5]:-none}"
		det_sub routes
		dl_wrap "$MU" "${X[3]:-}"
		cta_mark
		dl_cta "$c" "$v" describe
		dl_keys "d|delete"
		;;
	node)
		det_field roles "${X[2]:-}"
		det_field age "$AGE"
		det_field version "${X[3]:-}"
		det_field ip "${X[4]:-}"
		det_field system "${X[5]:-}"
		det_field runtime "${X[10]:-}"
		det_field offers "${X[6]:-?} cpu · ${X[7]:-?} · ${X[8]:-?} pods"
		[[ -n ${X[9]:-} ]] && det_list taints "${X[9]}" " "
		cta_mark
		dl_cta "$c" "$v" describe
		if [[ ${X[11]:-} == 1 ]]; then dl_keys "t|uncordon" "d|drain"; else dl_keys "t|cordon" "d|drain"; fi
		;;
	event)
		det_field namespace " $n"
		det_field age "$AGE"
		det_field count "${X[2]:-}"
		det_field type "${X[3]:-}"
		det_field from "${X[4]:-}"
		cta_mark
		dl_cta "$c" "$v" "describe the object"
		;;
	fwd)
		det_field target "${X[2]:-}"
		det_field port "${X[3]:-}"
		det_field namespace " $n"
		det_long context "${X[1]:-}" 2
		det_field since "${X[5]:-}"
		[[ $v == running ]] && det_field pid "${X[4]:-}"
		dl_wrap "$DI" "Only this machine can use it. It stays open when you leave this tool."
		cta_mark
		prim_label
		dl_cta "$c" "$v" "$PRIM"
		dl_keys "d|forget it" "y|copy the address"
		;;
	err)
		case $v in
		"not allowed") dl_wrap "$TX" "Your login may not list this${NS:+ in $NS}, so nothing can be said about it. It is not the same as \"there are none\"." ;;
		*) dl_wrap "$TX" "This could not be read, so the list is not complete." ;;
		esac
		if [[ -z $NS ]]; then dl_wrap "$DI" "All namespaces were asked. A login is often allowed in one of them only."; fi
		cta_mark
		dl_keys "r|ask again" "n|another namespace" "X|another context"
		;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("X|kubectl's own" "n|namespace" "d|delete a namespace") ;;
	1) KK=("L|logs" "R|restart" "x|scale" "v|describe" "e|shell" "f|forward" "d|delete" "n|namespace") ;;
	2) KK=("L|logs" "e|shell" "v|describe" "f|forward" "d|delete" "n|namespace") ;;
	3) KK=("v|describe" "f|forward" "d|delete" "n|namespace") ;;
	4) KK=("v|describe" "t|cordon" "d|drain") ;;
	5) KK=("v|describe" "n|namespace") ;;
	*) KK=("t|start/stop" "y|copy" "d|forget") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} broken  ${R}${DI}○ idle${R}"
	ST_P="  ● fine  ● attention  ● broken  ○ idle"
}

sheet_counts() {
	local k bad=0
	for k in ${F_DC[@]+"${F_DC[@]}"}; do [[ $k == r ]] && bad=$((bad + 1)); done
	CNP="$((COUNT - NHEAD)) shown  ·  $bad broken"
}

header_right2() { # cols -> H2 / H2P
	local c s max=$(($1 / 2 - 6))
	ctl_clean c "$CTX"
	s=" · ${NS:-all namespaces}"
	max=$((max - ${#s}))
	((max < 8)) && max=8
	((${#c} > max)) && c="…${c:$((${#c} - max + 1))}"
	((${#s} > $1 / 3)) && s=""
	if ((! LOADED)); then c="…" s=""; elif [[ -z $c ]]; then c="no context" s=""; fi
	H2P=$c$s
	if ((PROD_ON)) && [[ $PROD_HOST == "$CTX" ]]; then H2="${RE}${B}$c${R}${RE}$s${R}"; else H2="${TX}$c${R}${DI}$s${R}"; fi
}

empty_msg() {
	if ((! LOADED)); then EMSG="reading the kubeconfig…"; elif ! have_kb; then EMSG="kubectl is not installed"; elif [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; elif bg_busy; then EMSG="asking the cluster…"; else EMSG="nothing here"; fi
}

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w t=0 n=""
	local -a c
	case $1 in
	kb | kb_live | kb_tty)
		[[ -n $2 ]] && n=1
		c=(kubectl "--context=$CTX" ${n:+"--namespace=$2"} "${@:3}")
		;;
	kb_cfg) c=(kubectl config "${@:2}") ;;
	*) c=("$@") ;;
	esac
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}7${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} refresh"
		""
		"${A}context${R}        ${B}Enter${R} use it here ${DI}·${R} ${B}X${R} and as kubectl's own"
		"${A}namespace${R}      ${B}n${R} choose one, or all"
		"${A}workloads${R}      ${B}L${R} logs ${DI}·${R} ${B}R${R} rollout restart ${DI}·${R} ${B}x${R} scale"
		"${A}pods${R}           ${B}L${R} logs ${DI}·${R} ${B}e${R} shell ${DI}·${R} ${B}f${R} port forward"
		"${A}nodes${R}          ${B}t${R} cordon / uncordon ${DI}·${R} ${B}d${R} drain"
		"${A}forwards${R}       ${B}t${R} start / stop ${DI}·${R} ${B}y${R} copy ${DI}·${R} ${B}d${R} forget"
		"${A}any object${R}     ${B}v${R} describe ${DI}·${R} ${B}d${R} delete (name typed)"
		"${A}secrets${R}        never shown; describe hides variables"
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

# --- What an action works on --------------------------------------------------
pick_row() { # key, " kinds ", what it does : -> RI RK RN RS (namespace), X ; 1 with a toast
	sel_gi || {
		not_here "$1" "$3"
		return 1
	}
	RI=$GI RK=${Y_KIND[$GI]} RN=${Y_KEY[$GI]} RS=${Y_ARG[$GI]}
	[[ $2 == *" $RK "* ]] || {
		not_here "$1" "$3"
		return 1
	}
	xsplit "${Y_X[$GI]}"
	[[ $RK == fwd ]] && return 0
	if ! name_ok "${RN#*/}" || { [[ -n $RS ]] && ! name_ok "$RS"; }; then
		toast "a name this tool does not pass on" "$YE"
		return 1
	fi
}

say_target() { # the object, its namespace and, above all, its cluster
	local c=$A t
	((PROD_ON)) && [[ $PROD_HOST == "$CTX" ]] && c=$RE
	ctl_clean t "$CTX"
	printf '  %s%s/%s%s%s\n  in the context %s%s%s\n\n' "$B" "$RK" "$RN" "$R" "${RS:+ in the namespace $RS}" "$c$B" "$t" "$R"
}

act_busy() { # text : in the dock of an action screen
	((ACT_ON)) && act_status "$1"
	return 0
}

# Just before a change the object is read again. Its uid exists once in all
# clusters: the same uid is the same object in the same cluster.
fresh() { # -> FR_N (replicas now) ; 1 = WHY_NOT
	local o rc=0 was
	FR_N=""
	bg_dir || return 1
	xsplit "${Y_X[$RI]}"
	was=${X[0]:-}
	act_busy "reading it once more…"
	o=$(ut_tmo 30 kb "$RS" get "$RK" "$RN" -o "go-template={{.metadata.uid}}$U{{with .spec}}{{.replicas}}{{end}}$U" </dev/null 2>"$BG_DIR/fresh.err") || rc=$?
	if ((rc)); then
		err_text "$BG_DIR/fresh.err" "$rc"
		printf '  %s%s%s\n' "$RE" "$ET" "$R"
		WHY_NOT="nothing was changed: it could not be read again"
		return 1
	fi
	xsplit "$o"
	if [[ -z $was || ${X[0]:-} != "$was" ]]; then
		printf '  %sThis is not the object from the list any more: it was replaced meanwhile.%s\n' "$YE" "$R"
		WHY_NOT="nothing was changed: look at it again"
		return 1
	fi
	[[ ${X[1]:-} =~ ^[0-9]{1,9}$ ]] && FR_N=${X[1]}
	return 0
}

typed() { # what happens, name : the name typed, and the context's on a production cluster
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

now_dir() { # $BG_DIR/now, for a reading in front of the user; a scan may run beside it
	bg_dir || return 1
	[[ -d $BG_DIR/now ]] || mkdir -- "$BG_DIR/now"
}

pods_now() { # namespace ("" = all) get-arguments… : -> PN, the rows of these pods, read now ; 1 = ET
	local n=$1 rc=0
	shift
	PN="" ET="no temporary folder"
	now_dir || return 1
	[[ -n $n ]] || set -- -A "$@"
	act_busy "reading the pods…"
	ut_tmo 45 kb "$n" get pods -o "go-template=$T_pods" "$@" </dev/null >"$BG_DIR/now/pods" 2>"$BG_DIR/now/err" || rc=$?
	if ((rc)); then
		err_text "$BG_DIR/now/err" "$rc"
		return 1
	fi
	ut_now
	PN=$(cd "$BG_DIR/now" && LC_ALL=C awk -v U="$U" -v now="$UT_AT" -v max=0 -v ev=ev -v kinds=pods "$AWK_LIB$AWK_PODS$AWK_ROWS" pods)
	ET="the answer was cut short"
	[[ $PN != *"|err|"* ]]
}

# --- Changes ------------------------------------------------------------------
do_restart() {
	pick_row R " deploy sts ds " "it restarts a workload; d deletes a pod, and its workload makes a new one" || return
	term_open "Restart $RN"
	say_target
	printf '  %sIts pods are replaced step by step, as its update strategy says.%s\n\n' "$DI" "$R"
	if ! confirm_yes "  Restart $RK/$RN? [y/N] " || ! fresh; then
		term_close "${WHY_NOT:-nothing restarted}" "$YE"
		return
	fi
	run_shown kb "$RS" rollout restart "$RK/$RN"
	if ((RC)); then
		term_close "not restarted" "$RE"
	elif ((CLI_ON)) || [[ -n $GATE ]]; then
		term_close "$RN restarts" "$GR"
	else
		printf '\n  %sCtrl-C stops watching, not the restart.%s\n' "$DI" "$R"
		run_read kb_live "$RS" rollout status "$RK/$RN" --timeout=180s
		if ((RC)); then term_close "the restart began; it was not seen to finish" "$YE"; else term_close "$RN restarted" "$GR"; fi
	fi
}

do_scale() { # [number]
	local n=${1:-} now
	pick_row x " deploy sts " "it sets how many pods a deployment or a stateful set has" || return
	now=${X[2]}
	if ((CLI_ON)) && [[ ! $n =~ ^(0|[1-9][0-9]{0,3})$ ]]; then
		cli_bad "N is a number from 0 to 9999"
		return
	elif [[ $n == "$now" ]]; then
		cli_same "$RN has $n already"
		return
	fi
	term_open "Scale $RN"
	say_target
	printf '  Now: %s\n' "$now"
	[[ ${X[8]:-} == *,Delete ]] && printf '  %sThe volume claims of the pods that go are deleted too: their data is lost.%s\n' "$RE" "$R"
	[[ -n $n ]] || ask n "  How many pods? (0 stops all of them) " "$now"
	if [[ ! $n =~ ^(0|[1-9][0-9]{0,3})$ ]]; then
		term_close "a number from 0 to 9999, please" "$YE"
		return
	elif [[ $n == "$now" ]]; then
		term_close "$RN has $n already"
		return
	fi
	((n)) || printf '  %sNothing of it runs then.%s\n' "$YE" "$R"
	if ! confirm_yes "  From $now to $n pods? [y/N] " || ! fresh; then
		term_close "${WHY_NOT:-not scaled}" "$YE"
		return
	fi
	if [[ -n $FR_N && $FR_N != "$now" ]]; then
		term_close "not scaled: it has $FR_N now, somebody or an autoscaler changed it" "$YE"
		return
	fi
	run_shown kb "$RS" scale "$RK/$RN" --current-replicas="$now" --replicas="$n"
	if ((RC)); then term_close "not scaled" "$RE"; else term_close "$RN: $n" "$GR"; fi
}

ns_holds() { # what is in the namespace RN : 1 = not all of it could be read
	local res rc=0 l
	now_dir || return 1
	act_busy "counting what is in it…"
	res=$(ut_tmo 30 kb "" api-resources --verbs=list --namespaced -o name </dev/null 2>"$BG_DIR/now/err" | LC_ALL=C awk '/^[a-z0-9.-]+$/ && !/^events|metrics\.k8s\.io$/ { printf "%s%s", s, $0; s = "," }')
	if [[ -z $res ]]; then
		err_text "$BG_DIR/now/err" 1
		printf '  %sWhat it holds could not be read: %s%s\n' "$YE" "$ET" "$R"
		return 1
	fi
	ut_tmo 90 kb "$RN" get "$res" --ignore-not-found -o name </dev/null >"$BG_DIR/now/all" 2>"$BG_DIR/now/err" || rc=$?
	LC_ALL=C awk '{ k = $0; sub(/\/.*/, "", k); gsub(/[^a-zA-Z0-9.-]/, "?", k); if (!(k in n)) o[++c] = k; n[k]++ } END { for (i = 1; i <= c; i++) printf "  %6d  %s\n", n[o[i]], o[i]; if (!c) print "  nothing was found" }' "$BG_DIR/now/all" | act_list
	grep -q '^persistentvolumeclaim/' "$BG_DIR/now/all" && printf '\n  %sIts volume claims go too. Unless their reclaim policy is Retain, the data is lost.%s\n' "$RE" "$R"
	((rc)) || return 0
	printf '\n  %sNot everything could be counted:%s\n' "$YE" "$R"
	grep -v '^E[0-9]* ' "$BG_DIR/now/err" | head -n 12 | while IFS= read -r l; do
		act_mask "$l"
		printf '    %s\n' "${ACT_AM:0:160}"
	done
	return 1
}

do_delete() {
	local pn pns pst px n=0 list="" ask="It is deleted for good." k
	if ((SHEET == 6)); then
		fw_forget
		return
	fi
	pick_row d " ns deploy sts ds pod svc ing node " "it deletes an object, or drains a node" || return
	case $RK:$RN in
	node:*)
		do_drain
		return
		;;
	ns:default | ns:kube-system | ns:kube-public | ns:kube-node-lease)
		toast "$RN belongs to Kubernetes itself: it is not deleted here" "$YE"
		return
		;;
	esac
	term_open "Delete $RN"
	say_target
	case $RK in
	ns)
		printf '  %sEverything in the namespace goes with it:%s\n\n' "$RE" "$R"
		ns_holds || printf '\n  %sThe list is not complete: there may be more.%s\n' "$RE" "$R"
		ask="All of this is deleted for good."
		;;
	deploy | sts | ds)
		if pods_now "$RS"; then
			while IFS='|' read -r _ _ _ pn pns pst _ px _; do
				xsplit "$px"
				[[ ${X[6]:-} == "$RK/$RN" ]] || continue
				n=$((n + 1))
				list+="    $pn  $pst"$'\n'
			done <<EOT
$PN
EOT
			printf '  Its pods (%s) end with it:\n' "$n"
			printf '%s' "$list" | act_list
		else printf '  %sIts pods could not be read: %s%s\n' "$YE" "$ET" "$R"; fi
		xsplit "${Y_X[$RI]}"
		if [[ ${X[8]:-} == Delete,* ]]; then
			printf '\n  %sIts volume claims are deleted too (persistentVolumeClaimRetentionPolicy): the data is lost.%s\n' "$RE" "$R"
		elif [[ $RK == sts ]]; then printf '\n  Its volume claims stay.\n'; fi
		;;
	pod)
		if [[ ${X[10]:-} == 1 ]]; then
			printf '  A static pod: its node makes it again from a file there.\n'
		elif [[ -n ${X[6]:-} ]]; then
			printf '  It belongs to %s, which makes a new one where one is missing.\n' "${X[6]}"
		else printf '  %sNothing owns it: it is not made again.%s\n' "$RE" "$R"; fi
		[[ -n ${X[9]:-} ]] && printf '  %sThe data in its emptyDir volumes goes with it: %s%s\n' "$YE" "${X[9]}" "$R"
		;;
	svc)
		printf '  Its address %s is given back, and its name inside the cluster ends.\n' "${X[2]:-}"
		[[ -n ${X[4]:-} ]] && printf '  %sFrom outside it is reached at %s.%s\n' "$YE" "${X[4]}" "$R"
		for ((n = 0; n < ${#Y_KIND[@]}; n++)); do
			[[ ${Y_KIND[$n]} == ing && ${Y_ARG[$n]} == "$RS" && ${Y_X[$n]##*"$U"} == *" $RN "* ]] && printf '  %sThe ingress %s leads to it.%s\n' "$YE" "${Y_KEY[$n]}" "$R"
		done
		;;
	ing) printf '  Its routes end: %s\n' "${X[3]:-}" ;;
	esac
	printf '\n'
	k=$RK
	[[ $RK == ns ]] && k=namespace
	if ! typed "$ask" "$RN" || ! fresh; then
		term_close "${WHY_NOT:-nothing deleted}" "$YE"
		return
	fi
	run_shown kb "$RS" delete "$k" "$RN" --wait=false
	if ((RC)); then term_close "not deleted" "$RE"; else term_close "$RN is being deleted" "$GR"; fi
}

say_yes_to() { # confirm_extra; a dry run goes on, to show the command it would come to
	if [[ $GATE == dry ]]; then
		printf '%syes\n' "$1"
		return 0
	fi
	confirm_extra "$1" && return 0
	((CLI_ON)) && printf '  %s--yes does not cover this: run it in a terminal, without --yes.%s\n' "$YE" "$R"
	return 1
}
do_drain() { # RN, from do_delete
	local pn pns pst px own stay=0 nd=0 go=0 lone="" empty="" list="" left=0 i
	local -a flags=()
	term_open "Drain $RN"
	say_target
	if ! pods_now "" --field-selector "spec.nodeName=$RN"; then
		printf '  %sIts pods could not be read: %s%s\n' "$RE" "$ET" "$R"
		term_close "not drained" "$YE"
		return
	fi
	while IFS='|' read -r _ _ _ pn pns pst _ px _; do
		[[ -n $pn ]] || continue
		xsplit "$px"
		own=${X[6]:-}
		if [[ ${X[10]:-} == 1 || $own == ds/* ]]; then
			[[ $own == ds/* ]] && nd=$((nd + 1))
			stay=$((stay + 1))
			list+="    stays   $pns/$pn  (${own:-a static pod of the node})"$'\n'
			continue
		fi
		go=$((go + 1))
		list+="    leaves  $pns/$pn  (${own:-owned by nothing})  $pst"$'\n'
		[[ ${X[12]:-} == 1 ]] && continue # finished: kubectl asks for nothing
		[[ -n $own ]] || lone+="    $pns/$pn"$'\n'
		[[ -z ${X[9]:-} ]] || empty+="    $pns/$pn  (${X[9]})"$'\n'
	done <<EOT
$PN
EOT
	printf '  The node takes no new pods then, and %s pods are evicted; %s stay:\n\n' "$go" "$stay"
	printf '%s' "$list" | act_list
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == node && ${Y_KEY[$i]} != "$RN" && ${Y_VAL[$i]} == Ready ]] && left=$((left + 1))
	done
	((left)) || printf '\n  %sNo other node is ready: nothing can take these pods.%s\n' "$RE" "$R"
	printf '\n'
	if ! typed "$go pods leave the node." "$RN"; then
		term_close "not drained" "$YE"
		return
	fi
	# What loses data is asked on its own, before the first change.
	if [[ -n $empty ]]; then
		printf '\n  %sThese keep data in emptyDir volumes, which is deleted:%s\n%s\n' "$RE" "$R" "$empty"
		say_yes_to "  Delete that data (--delete-emptydir-data)? [y/N] " || {
			term_close "not drained: these pods would lose their emptyDir data" "$YE"
			return
		}
		flags+=(--delete-emptydir-data)
	fi
	if [[ -n $lone ]]; then
		printf '\n  %sThese belong to nothing and are not made again:%s\n%s\n' "$RE" "$R" "$lone"
		say_yes_to "  Delete them for good (--force)? [y/N] " || {
			term_close "not drained: these pods would be gone for good" "$YE"
			return
		}
		flags+=(--force)
	fi
	printf '\n'
	fresh || {
		term_close "$WHY_NOT" "$YE"
		return
	}
	((nd)) && flags=(--ignore-daemonsets ${flags[@]+"${flags[@]}"})
	run_shown kb "" drain "$RN" ${flags[@]+"${flags[@]}"} --timeout=180s
	if ((RC)); then
		[[ -n $GATE ]] || printf '  %sSome pods may have left already, and the node is probably cordoned: t lets pods in again.%s\n' "$YE" "$R"
		term_close "not drained completely" "$RE"
	else term_close "$RN is drained; t lets pods in again" "$GR"; fi
}

do_cordon() { # [cordon|uncordon]
	local w=${1:-} now=uncordon
	if ((SHEET == 6)); then
		fw_toggle
		return
	fi
	pick_row t " node " "it cordons a node, or stops a port forward" || return
	[[ ${X[11]:-} == 1 ]] && now=cordon
	if [[ -z $w ]]; then if [[ $now == cordon ]]; then w=uncordon; else w=cordon; fi; fi
	if [[ $w == "$now" ]]; then
		cli_same "$RN is ${w}ed already"
		return
	fi
	term_open "$w $RN"
	say_target
	if [[ $w == cordon ]]; then printf '  New pods go elsewhere; those that run here stay.\n\n'; else printf '  It takes new pods again.\n\n'; fi
	if ! confirm_yes "  $w $RN? [y/N] " || ! fresh; then
		term_close "${WHY_NOT:-nothing changed}" "$YE"
		return
	fi
	run_shown kb "" "$w" "$RN"
	if ((RC)); then term_close "not changed" "$RE"; else term_close "$RN: ${w}ed" "$GR"; fi
}

# --- Context and namespace ------------------------------------------------------
kube_ctx() { # name : make it kubectl's current one, for every terminal
	local was k=confirm_extra
	ctl_clean was "$F_cur"
	((CLI_ON)) && k=confirm_yes # there it is what was asked for
	printf '  Every terminal and script that runs kubectl without --context uses it then.\n'
	printf '  The current one is %s%s%s, in %s.\n\n' "$B" "${was:-(none)}" "$R" "${KUBECONFIG:-~/.kube/config}"
	"$k" "  Make $1 the current context of kubectl too? [y/N] " || return 1
	run_shown kb_cfg use-context -- "$1"
	((RC)) && return 1
	[[ -z $was ]] || printf '  %sBack: kubectl config use-context %s%s\n' "$DI" "$was" "$R"
	return 0
}

do_switch() { # X
	local c
	if ((SHEET)); then
		set_sheet 0
		toast "Enter uses a context here only; X also makes it kubectl's own" "$YE"
		return
	fi
	sel_gi && [[ ${Y_KIND[$GI]} == ctx ]] || {
		not_here X "it switches to a context"
		return
	}
	c=${Y_KEY[$GI]}
	if [[ $c != "$CTX" ]]; then
		set_ctx "$c"
		merge
		build_list
	fi
	if [[ $c == "$F_cur" ]]; then
		toast "used here, and kubectl's current one already: $c" "$GR"
		return
	fi
	term_open "Context $c"
	printf '  This tool uses %s%s%s now.\n\n' "$B" "$c" "$R"
	if kube_ctx "$c"; then term_close "$c, here and for kubectl" "$GR"; else term_close "$c, in this tool only"; fi
}

pick_ns() { # namespace or "" : show it, on a sheet of the cluster
	if [[ $1 != "$NS" ]]; then
		NS=$1 P_CL="" CL_READ=0
		merge
	fi
	if ((SHEET == 0 || SHEET == 6)); then set_sheet 1; else build_list; fi
	need_scan
}

do_ns() { # n
	local i v="" list="" why="the cluster was not asked yet"
	[[ -n $CTX ]] || {
		toast "choose a context first" "$YE"
		return
	}
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == ns ]] && list+="    ${Y_KEY[$i]}"$'\n'; done
	((CL_READ)) && why="see the first sheet"
	term_open "Namespace"
	if [[ -n $list ]]; then printf '%s' "$list" | act_list; else printf '  %sThe names are not known: %s.%s\n' "$DI" "$why" "$R"; fi
	printf '\n'
	ask v "  Namespace (* = all of them): " "${NS:-*}"
	TERM_NOWAIT=1
	if [[ $v != "*" ]] && ! name_ok "$v"; then
		term_close "this is not the name of a namespace: $v" "$YE"
		return
	fi
	NO_SCAN=1 # term_close would read the old one again
	term_close ""
	NO_SCAN=0
	pick_ns "${v#\*}"
}

# --- Looking ----------------------------------------------------------------------
# describe prints what a container gets as environment: every value that stands
# there as text is hidden, whatever its name; where a value comes from stays.
AWK_DESC='
function ind(s) { match(s, /^ */); return RLENGTH }
{ sub(/\r$/, "") }
blk != "" && $0 !~ /^ *$/ && ind($0) <= bi { blk = "" }
blk == "env" {
	if ($0 ~ /^ *$/) next
	if (ei < 0) ei = ind($0)
	if (ind($0) > ei || !match($0, /^ *[^ :]+:/)) next # the next line of a value
	n = substr($0, 1, RLENGTH); v = substr($0, RLENGTH + 1); sub(/^ +/, "", v)
	if (v !~ /^<set to the (key|multi)/ && v !~ /^\(v[0-9a-z]+:[a-zA-Z.]+(\[[^]]*\])?\)$/ && v != "") v = "***"
	print n " " v
	next
}
blk == "cmd" && hide { hide = 0; match($0, /^ */); print substr($0, 1, RLENGTH) "***"; next }
blk == "cmd" { hide = tolower($0) ~ /^ *--?[a-z0-9-]*(pass|pwd|token|secret|credential|key|auth)[a-z0-9-]*$/ }
/^ *Environment: *$/ { blk = "env"; bi = ind($0); ei = -1 }
/^ *(Command|Args): *$/ { blk = "cmd"; bi = ind($0); hide = 0 }
{ print }'
desc_text() { # namespace kind name
	local l rc=0
	now_dir || return 1
	ut_tmo 60 kb "$1" describe "$2" "$3" </dev/null >"$BG_DIR/now/desc" 2>&1 || rc=$?
	LC_ALL=C awk "$AWK_DESC" "$BG_DIR/now/desc" | while IFS= read -r l; do
		act_mask "$l"
		printf '%s\n' "$ACT_AM"
	done
	: >"$BG_DIR/now/desc"
	((rc == 0)) || printf '\n(kubectl ended with code %s)\n' "$rc"
}

do_describe() { # v, Enter
	local k n s
	pick_row v " ns deploy sts ds pod svc ing node event " "it describes an object of the cluster" || return
	k=$RK n=$RN s=$RS
	[[ $k == ns ]] && k=namespace
	if [[ $k == event ]]; then
		k=${RN%%/*} n=${RN#*/}
		[[ $k =~ ^[a-z]+$ ]] || {
			toast "a name this tool does not pass on" "$YE"
			return
		}
		[[ $k == node || $k == namespace ]] && s=""
	fi
	term_open "$k $n"
	page desc_text "$s" "$k" "$n"
	term_close ""
}

pod_choice() { # title button logs(0/1) : opens the screen -> PP (pod) PC (container) PW (which run) ; from RI
	local i list="" p cs="" first=$RI h1="" h2=""
	PP="" PC="" PW="this run"
	if [[ $RK == pod ]]; then list=$RN; else
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == pod && ${Y_ARG[$i]} == "$RS" && ${Y_X[$i]} == *"$U$RK/$RN$U"* ]] && name_ok "${Y_KEY[$i]}" || continue
			(($3)) || [[ ${Y_VAL[$i]} == Running ]] || continue
			[[ -n $list ]] || first=$i # the rows begin with what is broken
			list+="${list:+|}${Y_KEY[$i]}"
		done
		[[ -n $list ]] || {
			toast "$RN has no $( (($3)) || printf 'running ')pods now" "$YE"
			return 1
		}
	fi
	xsplit "${Y_X[$first]}"
	p=${X[7]:-}
	(($3)) && p+=" ${X[13]:-}"
	for p in $p; do name_ok "$p" && cs+="${cs:+|}$p"; done
	PP=${list%%|*} PC=${cs%%|*}
	[[ -n $PC ]] || {
		toast "its containers are not known" "$YE"
		return 1
	}
	[[ $list == *\|* ]] && h1="←→ changes it"
	[[ $cs == *\|* ]] && h2="←→ changes it"
	term_open "$1"
	[[ -n $h1$h2 ]] || { (($3)) && [[ ${X[3]:-0} != 0 ]]; } || return 0
	form_new
	form_add PP pod pick "$PP" "$h1" "$list"
	form_add PC container pick "$PC" "$h2" "$cs"
	if (($3)); then
		p="this run"
		[[ ${Y_CODE[$first]} == r && ${X[3]:-0} != 0 ]] && p="the run before"
		form_add PW "log of" pick "$p" "why it ended stands in the run before" "this run|the run before"
	fi
	form_run "$2" && return 0
	TERM_NOWAIT=1
	term_close ""
	return 1
}

log_follow() { # namespace pod container : line by line, without control characters
	local l
	kb_live "$1" logs "$2" -c "$3" -f --tail=50 2>&1 | while IFS= read -r l; do
		strip_to l "$l"
		ctl_clean l "$l"
		printf '%s\n' "$l"
	done
}

do_logs() { # L, Enter
	local f sz=0 rc=0 KB_TMO=60s
	local -a a
	pick_row L " deploy sts ds pod " "it shows the logs of a pod" || return
	pod_choice "Logs of $RN" Open 1 || return
	now_dir || return
	f=$BG_DIR/now/log
	a=(logs "$PP" -c "$PC")
	[[ $PW == "the run before" ]] && a+=(--previous)
	act_busy "reading the log…"
	ut_tmo 90 kb "$RS" "${a[@]}" --limit-bytes="$LOG_MAX" </dev/null >"$f" 2>"$BG_DIR/now/err" || rc=$?
	sz=$(wc -c <"$f")
	if ((rc == 0 && sz >= LOG_MAX)); then # the limit cuts the newest lines off
		printf '  %sIt is longer than %s MB: only the newest 50000 lines are shown.%s\n' "$YE" "$((LOG_MAX / 1048576))" "$R"
		ut_tmo 90 kb "$RS" "${a[@]}" --tail=50000 </dev/null >"$f" 2>"$BG_DIR/now/err" || rc=$?
	fi
	if ((rc)); then
		err_text "$BG_DIR/now/err" "$rc"
		printf '  %s%s%s\n' "$RE" "$ET" "$R"
		term_close "the log could not be read" "$RE"
	elif [[ ! -s $f ]]; then
		printf '  The log of %s is empty.\n' "$PC"
		term_close ""
	else
		[[ $PW == "this run" ]] && PB_FOLLOW=(log_follow "$RS" "$PP" "$PC")
		page_file "$f" end
		: >"$BG_DIR/now/log"
		term_close ""
	fi
}

do_shell() { # e
	pick_row e " deploy sts ds pod " "it opens a shell in a pod" || return
	pod_choice "Shell in $RN" Open 0 || return
	say_target
	if ! prod_typed; then
		term_close "no shell opened" "$YE"
		return
	fi
	printf '  %sbash when the image has it, else sh · exit to return%s\n\n' "$DI" "$R"
	cmd_label kb_tty "$RS" exec -it "$PP" -c "$PC" -- sh
	run_tty kb_tty "$RS" exec -it "$PP" -c "$PC" -- sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
	[[ -n $GATE ]] || act_log "$RC" "$SHOWN"
	TERM_NOWAIT=1 # the user left the shell; run_tty already held an error
	term_close "left $PP"
}

# --- Port forwards, the changes -----------------------------------------------------
port_free() { ! (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
port_for() { # remote port -> PL, a free local one like it
	local n=0
	PL=$1
	((PL < 1024)) && PL=$((PL + 8000))
	while ((n++ < 20 && PL < 65535)); do
		port_free "$PL" && [[ ! -e $FW_DIR/$PL.fwd ]] && return 0
		PL=$((PL + 1))
	done
	return 0
}
fw_check() { # form check
	local v
	for v in rp lp; do
		port_ok "${!v}" || {
			form_bad "$v" "a port from 1 to 65535"
			return 1
		}
	done
	port_free "$lp" || {
		form_bad lp "something uses port $lp already"
		return 1
	}
}

do_forward() { # [LOCAL:]PORT ; f
	local rp="" lp="" PL ps
	pick_row f " deploy sts pod svc " "it opens a port of a pod, a service or a workload here" || return
	case $RK in svc) ps=${X[5]:-} ;; pod) ps=${X[8]:-} ;; *) ps=${X[7]:-} ;; esac
	if ((CLI_ON)); then
		rp=${1#*:} lp=${1%%:*}
		port_ok "$rp" && port_ok "$lp" || {
			cli_bad "PORT is a port from 1 to 65535, or LOCAL:PORT"
			return
		}
		[[ $1 == *:* ]] || { port_for "$rp" && lp=$PL; }
		port_free "$lp" || {
			cli_bad "something uses port $lp on this machine already"
			return
		}
		term_open "Forward a port of $RN"
		say_target
		confirm_yes "  Open 127.0.0.1:$lp to port $rp of $RK/$RN? [y/N] " || {
			term_close "no port opened" "$YE"
			return
		}
	else
		rp=${ps%% *}
		port_ok "$rp" && port_for "$rp" && lp=$PL
		term_open "Forward a port of $RN"
		form_new
		form_add rp "its port" text "$rp" "${ps:+it has: $ps}"
		form_add lp "port here" text "$lp" "on 127.0.0.1, for this machine only"
		form_run Open fw_check || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
		say_target
		prod_typed || {
			term_close "no port opened" "$YE"
			return
		}
	fi
	fw_start "$lp" "$rp" "$RK/$RN" "$RS"
}

fw_start() { # local remote target namespace, on an open screen ; through CTX
	local pid i l="" log=$FW_DIR/$1.log
	cmd_label kb_live "$4" port-forward --address=127.0.0.1 "$3" "$1:$2"
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	gate "$SHOWN" || {
		term_close ""
		return
	}
	if ! fw_dir || ! (umask 077 && : >"$log"); then
		cli_done 1
		term_close "cannot be used, or is not a folder of yours: $FW_DIR" "$RE"
		return
	fi
	# A process group of its own (set -m) and no hangup: it stays when this ends.
	set -m
	(
		trap '' HUP
		export MSYS2_ARG_CONV_EXCL='*'
		exec "$KB" --context="$CTX" --namespace="$4" port-forward --address=127.0.0.1 "$3" "$1:$2"
	) </dev/null >"$log" 2>&1 &
	pid=$!
	set +m
	act_busy "opening 127.0.0.1:$1…"
	for ((i = 0; i < 100; i++)); do
		l=$(<"$log")
		[[ $l == *"Forwarding from"* ]] && break
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.2
	done
	if [[ $l != *"Forwarding from 127.0.0.1:$1 "* ]]; then
		kill "$pid" 2>/dev/null # our own child: nobody else can have its number yet
		err_text "$log" 1
		rm -f -- "${FW_DIR:?}/${1:?}.log"
		printf '  %s%s%s\n' "$RE" "$ET" "$R"
		act_log 1 "$SHOWN"
		cli_done 1
		term_close "port $1 was not opened" "$RE"
		return
	fi
	disown "$pid" 2>/dev/null
	fw_ident "$pid"
	now_text l
	(umask 077 && printf '%s|%s|%s|%s|%s\n%s\n%s\n' "$pid" "$4" "$3" "$2" "${l%:*}" "$CTX" "$FC" >"$FW_DIR/$1.fwd")
	act_log 0 "$SHOWN"
	cli_done 0
	printf '  %s✔ 127.0.0.1:%s leads to port %s of %s%s\n' "$GR" "$1" "$2" "$3" "$R"
	term_close "127.0.0.1:$1 is open" "$GR"
}

fw_end() { # local port : ends it when it is ours and running ; 1 = it still runs
	local i
	fw_load "$1" && ((FL)) || return 0
	gate "close 127.0.0.1:$1 (kill $FP)" || return 1
	kill "$FP" || return 1
	for ((i = 0; i < 25; i++)); do
		fw_load "$1"
		((FL)) || return 0
		sleep 0.2
	done
	echo "pid $FP does not end"
	return 1
}

fw_toggle() { # t, Enter
	local p c=$CTX cl=$CTX_CL rc rt
	pick_row t " fwd " "it stops or starts a port forward" || return
	p=${X[0]}
	if [[ ${Y_VAL[$RI]} == running ]]; then
		quick "closing 127.0.0.1:$p…" "127.0.0.1:$p is closed" fw_end "$p"
		return
	fi
	NO_SCAN=1
	term_open "Open 127.0.0.1:$p again"
	# Through the context it was made with, whatever is chosen now.
	CTX=${X[1]} CTX_CL=""
	prod_ctx
	RK=${X[2]%%/*} RN=${X[2]#*/}
	say_target
	if ! fw_load "$p" || [[ $FX != "$CTX" ]]; then
		term_close "it is not known any more" "$YE"
	elif ! port_free "$p"; then
		term_close "something uses port $p already" "$YE"
	elif confirm_yes "  Open it again? [y/N] "; then
		fw_start "$p" "$FR" "$FT" "$FN"
	else term_close "still closed"; fi
	CTX=$c CTX_CL=$cl NO_SCAN=0
	prod_ctx
	rc=$TOAST rt=$TOASTC
	start_scan
	toast "$rc" "$rt"
}

fw_forget() { # d
	pick_row d " fwd " "it forgets a port forward" || return
	local p=${X[0]}
	term_open "Forget 127.0.0.1:$p"
	if ! { confirm_yes "  Close and forget 127.0.0.1:$p? [y/N] " && gate "close and forget 127.0.0.1:$p"; }; then
		term_close "kept"
	elif fw_end "$p"; then
		rm -f -- "${FW_DIR:?}/${p:?}.fwd" "${FW_DIR:?}/${p:?}.log"
		cli_done 0
		term_close "127.0.0.1:$p is closed and forgotten" "$GR"
	else
		cli_done 1
		term_close "it does not end" "$RE"
	fi
}

# --- Keys -------------------------------------------------------------------------
activate() { # Enter / o / second click
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	case ${Y_KIND[$GI]} in
	ctx)
		if [[ ${Y_KEY[$GI]} != "$CTX" ]]; then
			set_ctx "${Y_KEY[$GI]}"
			merge
		fi
		set_sheet 1
		need_scan
		;;
	ns) name_ok "${Y_KEY[$GI]}" && pick_ns "${Y_KEY[$GI]}" ;;
	deploy | sts | ds | pod) do_logs ;;
	svc | ing | node | event) do_describe ;;
	fwd) fw_toggle ;;
	err) start_scan ;;
	*) toast "${Y_NOTE[$GI]}" "$YE" ;;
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
	case "$EV" in KEY:[RxdteLvfXnr]) action_busy && return 0 ;; esac
	case "$EV" in
	KEY:X) do_switch ;;
	KEY:n) do_ns ;;
	KEY:L) do_logs ;;
	KEY:e) do_shell ;;
	KEY:v) do_describe ;;
	KEY:R) do_restart ;;
	KEY:x) do_scale ;;
	KEY:f) do_forward ;;
	KEY:d) do_delete ;;
	KEY:t) do_cordon ;;
	KEY:y)
		if sel_gi; then
			if ut_clip "${Y_KEY[$GI]}"; then toast "copied to the $UT_CLIPW" "$GR"; else toast "no clipboard was found" "$RE"; fi
		fi
		;;
	KEY:r) start_scan "refreshed" ;;
	esac
	return 0
}

# --- Without the screen ---------------------------------------------------------------
need_libs() { # what for
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'k8s: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

read_now() { # 0|1 : scan_job in the open
	bg_dir || return 1
	take "$(scan_job "$1" 0)" "$1"
}

ctx_known() { # name : is it in the kubeconfig, and one we can pass on
	local i
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == ctx && ${Y_KEY[$i]} == "$1" ]] && return 0; done
	return 1
}

open_ctx() { # name ("" or "." = K8S_CONTEXT, else kubectl's own) : -> CTX NS ; 1 = WHY_NOT
	local c=$1
	WHY_NOT=""
	if ! have_kb; then
		WHY_NOT="kubectl is not installed"
	elif ! read_now 0; then
		WHY_NOT="no temporary folder"
	elif [[ -n $F_cfg ]]; then
		WHY_NOT=$F_cfg
	else
		[[ $c == "." ]] && c=$F_cur
		[[ -n $c ]] || c=${K8S_CONTEXT:-$F_cur}
		if [[ -z $c ]]; then
			WHY_NOT="kubectl has no current context: name one in K8S_CONTEXT"
		elif ! ctx_known "$c"; then
			ctl_clean c "$c"
			WHY_NOT="no context named \"$c\" in the kubeconfig"
		elif [[ -n ${K8S_NAMESPACE:-} && $K8S_NAMESPACE != "*" ]] && ! name_ok "$K8S_NAMESPACE"; then
			WHY_NOT="K8S_NAMESPACE is not the name of a namespace"
		else set_ctx "$c"; fi
	fi
	[[ -z $WHY_NOT ]]
}

cli_row() { # kind name namespace : select it ; 1 = said why not
	local i err=""
	read_now 1 || {
		cli_bad "the answer was cut short"
		return 1
	}
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == err ]] && err="${Y_VAL[$i]}: ${Y_NOTE[$i]}"
		[[ ${Y_KIND[$i]} == "$1" && ${Y_KEY[$i]} == "$2" && ${Y_ARG[$i]} == "$3" ]] || continue
		SHEET=${Y_SH[$i]}
		build_list
		cli_sel "$i" && return 0
	done
	if [[ -n $err ]]; then
		printf 'k8s: %s\n' "$err" >&2
		cli_done 1
	else cli_bad "no $1/$2${3:+ in the namespace $3} ($CTX)"; fi
	return 1
}

cli_verb() { # verb args… : (act_cli, lib/tui.sh)
	local v=$1 t=${2:-} k n s
	WHY_NOT=""
	if [[ $v == stop-forward ]]; then
		port_ok "$t" && fw_load "$t" || {
			cli_bad "no forward on port $t (see --list)"
			return
		}
		if confirm_yes "  Close and forget 127.0.0.1:$t (port $FR of $FT)? [y/N] " && gate "close and forget 127.0.0.1:$t"; then
			if fw_end "$t"; then
				rm -f -- "${FW_DIR:?}/${t:?}.fwd" "${FW_DIR:?}/${t:?}.log"
				cli_done 0
				toast "127.0.0.1:$t is closed" "$GR"
			else
				cli_done 1
				toast "it does not end" "$RE"
			fi
		fi
		return
	fi
	if [[ $v == use ]]; then
		open_ctx "$t" || {
			cli_bad "$WHY_NOT"
			return
		}
		if [[ $CTX == "$F_cur" ]]; then cli_same "$CTX is the current context already"; else
			kube_ctx "$CTX" && toast "$CTX is the current context of kubectl" "$GR"
		fi
		return
	fi
	open_ctx "" || {
		cli_bad "$WHY_NOT"
		return
	}
	case $v in
	cordon | uncordon | drain)
		name_ok "$t" || {
			cli_bad "\"$t\" is not the name of a node"
			return
		}
		KINDS=nodes
		cli_row node "$t" "" || return
		if [[ $v == drain ]]; then do_drain_row; else do_cordon "$v"; fi
		;;
	*)
		n=${t##*/} k=${t%/*} s=${NS:-default}
		[[ $k == */* ]] && s=${k%%/*} k=${k#*/}
		case $k in
		deploy | deployment | deployments) k=deploy KINDS=deploy ;;
		sts | statefulset | statefulsets) k=sts KINDS=sts ;;
		ds | daemonset | daemonsets) k=ds KINDS=ds ;;
		po | pod | pods) k=pod KINDS=pods ;;
		svc | service | services) k=svc KINDS="svc ing" ;;
		ing | ingress | ingresses) k=ing KINDS=ing ;;
		ns | namespace | namespaces) k=ns KINDS=ns s="" ;;
		*) k="" ;;
		esac
		if [[ $t != */* || -z $k ]] || ! name_ok "$n" || { [[ -n $s ]] && ! name_ok "$s"; }; then
			cli_bad "say KIND/NAME or NAMESPACE/KIND/NAME; KIND is deploy, sts, ds, pod, svc, ing or ns"
			return
		fi
		NS=$s
		cli_row "$k" "$n" "$s" || return
		case $v in
		restart) do_restart ;;
		scale) do_scale "$3" ;;
		delete) do_delete ;;
		forward) do_forward "$3" ;;
		esac
		;;
	esac
	((CLI_RAN || CLI_REF)) || {
		cli_done 1 # a guard said no: its text is the toast
		TOASTC=${RE:-}
	}
}
do_drain_row() { pick_row d " node " "it drains a node" && do_drain; }

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n lv t=""
	if [[ -z ${_CHECK_LIB_LOADED:-} ]] || ! need_libs --check; then return 3; fi
	ck_begin k8s "$@" || return "$CK_RC"
	trap bg_cleanup EXIT
	if ! open_ctx ""; then
		ck_add unknown - "$WHY_NOT"
		ck_end
		return
	fi
	[[ -n ${K8S_NAMESPACE:-} ]] || NS=""
	KINDS="nodes deploy sts ds pods"
	if ! read_now 1; then
		ck_add unknown - "the answer was cut short"
		ck_end
		return
	fi
	n=0
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == err ]] && n=$((n + 1)) && t=${Y_NOTE[$i]}; done
	if ((n == 5)); then
		ck_add unknown - "$CTX: $t"
		ck_end
		return
	fi
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		n=${Y_KEY[$i]} t=${Y_VAL[$i]}${Y_NOTE[$i]:+, ${Y_NOTE[$i]}}
		case ${Y_CODE[$i]} in r) lv=crit ;; y) lv=warn ;; *) lv=ok ;; esac
		xsplit "${Y_X[$i]}"
		case ${Y_KIND[$i]} in
		err) ck_add unknown "$n" "${Y_VAL[$i]}: ${Y_NOTE[$i]}" ;;
		node) ck_add "$lv" "node/$n" "$t" ;;
		pod)
			# Starting and ending take a moment: five minutes are no moment.
			[[ $lv == warn ]] && ((${X[1]:-0} < 300)) && lv=ok
			ck_add "$lv" "${Y_ARG[$i]}/pod/$n" "$t"
			;;
		deploy | sts | ds) ck_add "$lv" "${Y_ARG[$i]}/${Y_KIND[$i]}/$n" "$t" ;;
		esac
	done
	ck_end
}

list_read() { # [context [namespace]] : for --list ; without a context no cluster is asked
	if (($# > 2)); then
		printf 'k8s: --list [CONTEXT [NAMESPACE]]\n' >&2
		return 2
	fi
	if [[ -z ${1:-} ]]; then
		have_kb && read_now 0
		return 0
	fi
	open_ctx "$1" || {
		printf 'k8s: %s\n' "$WHY_NOT" >&2
		return 2
	}
	if [[ -n ${2:-} ]]; then
		if [[ $2 == "*" ]]; then NS=""; elif name_ok "$2"; then NS=$2; else
			printf 'k8s: "%s" is not the name of a namespace\n' "${2//[[:cntrl:]]/?}" >&2
			return 2
		fi
	fi
	read_now 1 && return 0
	printf 'k8s: the answer was cut short\n' >&2
	return 1
}

print_json() { # [context [namespace]]
	local i n s v c o
	need_libs --json || return 1
	trap bg_cleanup EXIT
	list_read "$@" || return
	js_open k8s
	s=""
	((CL_READ)) && s=$CTX
	js_val kubectl? "$(have_kb && echo 1 || echo 0)" current_context "$F_cur" error "$F_cfg" asked "$s" asked_namespace "${s:+${NS:-*}}"
	for c in contexts namespaces workloads pods services ingresses nodes events forwards not_read; do
		js_table "$c"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			n=${Y_KEY[$i]} s=${Y_ARG[$i]} v=${Y_VAL[$i]} o=${Y_NOTE[$i]}
			case $c:${Y_KIND[$i]} in
			contexts:ctx | contexts:odd | namespaces:ns | workloads:deploy | workloads:sts | workloads:ds | pods:pod | services:svc | ingresses:ing | nodes:node | events:event | forwards:fwd | not_read:err) xsplit "${Y_X[$i]}" ;;
			*) continue ;;
			esac
			case $c in
			contexts) js_row name "$n" current? "$([[ $n == "$F_cur" ]] && echo 1 || echo 0)" cluster "${X[0]:-}" server "${X[1]:-}" user "${X[2]:-}" login "${X[3]:-}" namespace "${X[4]:-}" note "$o" ;;
			namespaces) js_row name "$n" state "$([[ ${Y_CODE[$i]} == g ]] && echo Active || echo Terminating)" age_s# "${X[1]:-}" ;;
			workloads) js_row kind "${Y_KIND[$i]}" namespace "$s" name "$n" ready# "${X[3]:-}" wanted# "${X[2]:-}" updated# "${X[4]:-}" age_s# "${X[1]:-}" images "${X[5]:-}" note "$o" ;;
			pods) js_row namespace "$s" name "$n" status "$v" ready "${X[2]:-}" restarts# "${X[3]:-}" age_s# "${X[1]:-}" owner "${X[6]:-}" node "${X[5]:-}" ip "${X[4]:-}" images "${X[11]:-}" note "$o" ;;
			services) js_row namespace "$s" name "$n" type "$v" address "${X[2]:-}" outside "${X[4]:-}" ports "${X[3]:-}" age_s# "${X[1]:-}" note "$o" ;;
			ingresses) js_row namespace "$s" name "$n" class "$v" hosts "${X[2]:-}" routes "${X[3]:-}" address "${X[4]:-}" tls "${X[5]:-}" age_s# "${X[1]:-}" note "$o" ;;
			nodes) js_row name "$n" status "$v" roles "${X[2]:-}" version "${X[3]:-}" ip "${X[4]:-}" system "${X[5]:-}" cpu "${X[6]:-}" memory "${X[7]:-}" age_s# "${X[1]:-}" note "$o" ;;
			events) js_row namespace "$s" object "$n" reason "$v" type "${X[3]:-}" count# "${X[2]:-}" age_s# "${X[1]:-}" message "$o" ;;
			forwards) js_row local "$n" state "$v" context "${X[1]:-}" namespace "$s" target "${X[2]:-}" port# "${X[3]:-}" pid# "${X[4]:-}" since "${X[5]:-}" note "$o" ;;
			not_read) js_row name "$n" state "$v" note "$o" ;;
			esac
		done
	done
	js_close
}

print_plain() { # [context [namespace]]
	local i w l
	need_libs --list || return 1
	trap bg_cleanup EXIT
	list_read "$@" || return
	printf '\n  KUBERNETES %s\n' "$TOOLBOX_VERSION"
	if ! have_kb; then
		printf '  kubectl is not installed (https://kubernetes.io/docs/tasks/tools/)\n\n'
		return 0
	fi
	[[ -z $F_cfg ]] || printf '  the kubeconfig cannot be read: %s\n' "$F_cfg"
	ctl_clean l "$CTX"
	ns_word
	if ((CL_READ)); then printf '  context %s, %s\n' "$l" "$NW"; else printf '  no cluster was asked: --list CONTEXT [NAMESPACE] does ("." = the current context)\n'; fi
	for ((SHEET = 0; SHEET < SHEETS; SHEET++)); do
		((CL_READ || SHEET == 0 || SHEET == 6)) || continue
		printf '\n  %s (%s)\n' "${SHEET_FULL[$SHEET]}" "${CNT[$SHEET]}"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$SHEET" ]] || continue
			if [[ ${Y_KIND[$i]} == group ]]; then
				((SHEET == 1 || SHEET == 3)) && printf '  -- %s\n' "${Y_KEY[$i]}"
				continue
			fi
			ROWC=()
			row_cols "$i"
			l=""
			for w in ${ROWC[@]+"${ROWC[@]}"}; do l+="  ${w:--}"; done
			[[ -n ${Y_NOTE[$i]} && ${Y_KIND[$i]} != event ]] && l+="  (${Y_NOTE[$i]})"
			printf '  %-42s %-16s %-5s%s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]:--}" "$ROWA" "$l"
		done
	done
	printf '\n  Run ./cli.sh k8s in a terminal for the interactive UI.\n\n'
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
		printf '\n KIND is deploy, sts, ds, pod, svc, ing or ns; NAMESPACE/KIND/NAME also works.\n'
		printf ' The cluster is K8S_CONTEXT, else the current context of kubectl.\n'
	fi
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'k8s: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'k8s: this tool needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="KUBERNETES"
	TUI_DWG="K8S-023"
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
	-l | --list | --json)
		js=0 ar=()
		for a in "$@"; do
			case $a in --json) js=1 ;; -l | --list) ;; -*)
				printf 'k8s: unknown option "%s" (see --help)\n' "$a" >&2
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
			act_cli k8s "$@"
			exit $?
		fi
		printf 'k8s: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
