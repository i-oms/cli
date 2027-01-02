#!/usr/bin/env bash
# ============================================================================
#  QUEUES  (part of CLI TOOLBOX; shows the toolbox release version)
#  RabbitMQ, Kafka, NATS JetStream and Redis streams: depth, rates, lag.
#  Sheets 01 brokers  02 queues, topics, streams  03 consumers  04 users / vhosts
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l  switch sheet   Enter / v  view
#         D peek at messages (none is taken)   i new queue, topic or stream
#         c purge   d delete   x reset the offsets of a Kafka group   y copy name
#         r refresh  / find  ? help  s settings  q quit (b / Q in the toolbox)
#  Flags  -l / --list  tables, --json JSON   --check [NAME]  problems, exit 0-3
#         (docs/guide.md)   -h / --help  this text
#  Env    QUEUES_CONTAINERS="name-* …" or none: which containers it looks at
#         QUEUES_HOST=0: no brokers of this machine itself
#         QUEUES_KAFKA=host:port, QUEUES_KAFKA_CONFIG=client.properties
#         QUEUES_DEPTH_WARN / _CRIT, QUEUES_LAG_WARN / _CRIT (10000 / 100000)
#  Needs  docker, or rabbitmqctl, kafka-topics.sh, nats, redis-cli on this machine.
#  Logins RABBITMQADMIN_USERNAME / _PASSWORD, REDISCLI_AUTH, NATS_*: as the programs
#         read them; they are never shown or put on a command line.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Queues needs bash."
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
[[ -r ${SCRIPT_DIR}/../../lib/docker.sh ]] && . "${SCRIPT_DIR}/../../lib/docker.sh"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 brokers  1 queues  2 consumers  3 users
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
TUI_NAME="Queues"
SUBTITLE="RabbitMQ, Kafka, NATS and Redis streams: depth, rates, lag"
SHEET_FULL=(BROKERS QUEUES CONSUMERS USERS)
SHEET_ABBR=(BRK QUE CON USR)
SHEET_COUNTED=(1 1 1 1)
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
JOB=""
BUSY_MSG=""
SCAN_DONE_MSG=""
RATED=0 # the second reading, which gives the rates, was started
CNT=(0 0 0 0)
FACTS="docker"
F_docker=""
ONLY=""      # one broker: an action reads no other
ONLY_V=""    # and of RabbitMQ one vhost
ROW_MAX=2000 # rows per sheet on the screen; --list, --json and --check have them all
RATE_GAP=5   # seconds between two readings that give a rate

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
X=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

have() { command -v "$1" >/dev/null 2>&1; }

# --- Scripts for sh ------------------------------------------------------------
# They run inside the container (docker exec), or here for a broker of this machine.
# An answer is a stream of lines. "$M S name arg" starts a section, "$M R code text"
# ends it, "$M I key value" is a fact, and "$M Z" says that all of it came. $M is a
# random word, so nothing a broker prints can pass as one of these lines.
# No single quotes in them. Every command has an end of its own where there is a
# `timeout`: killing `docker exec` here leaves it running there.
SH_ENV='
unset JMX_PORT KAFKA_JMX_PORT KAFKA_JMX_OPTS
case ${KAFKA_OPTS:-} in *javaagent*) unset KAFKA_OPTS ;; esac
if [ -z "${REDISCLI_AUTH:-}" ]; then
	[ -z "${REDIS_PASSWORD:-}" ] && [ -f "${REDIS_PASSWORD_FILE:-}" ] && REDIS_PASSWORD=$(cat "$REDIS_PASSWORD_FILE")
	[ -z "${REDIS_PASSWORD:-}" ] || { REDISCLI_AUTH=$REDIS_PASSWORD; export REDISCLI_AUTH; }
fi
'
SH_RUN=$SH_ENV'exec "$@"'
SH_PRE=$SH_ENV'
M=$1; shift
T=
command -v timeout >/dev/null 2>&1 && T="timeout 25"
fact() { printf "%s I %s\n" "$M" "$*"; }
end() { printf "%s Z\n" "$M"; exit 0; }
run() { # section command...
	printf "%s S %s\n" "$M" "$1"
	shift
	{ e=$("$@" 2>&1 >&3 </dev/null); r=$?; } 3>&1
	[ "$r" = 0 ] && e=
	case $r in 124 | 143) e="timed out
$e" ;; esac # 143: an older busybox
	printf "\n%s R %s %s\n" "$M" "$r" "$(printf "%s" "$e" | grep -v " WARN " | grep . | head -n 3 | tr "\n\r" "  " | cut -c1-300)"
}
'
SH_rabbitmq=$SH_PRE'
P=$1 V=$2
c() { $T $P rabbitmqctl -q --formatter json "$@"; }
command -v rabbitmqctl >/dev/null 2>&1 || { fact none rabbitmqctl; end; }
run status c status
[ "$r" = 0 ] || end
q() { run "q $1" c list_queues -p "$1" name type state messages messages_ready messages_unacknowledged consumers message_bytes policy members online; }
[ -z "$V" ] || { q "$V"; end; } # an action reads its vhost only: each call takes two seconds
run vhosts c list_vhosts name description
run users c list_users
n=0
$T $P rabbitmqctl -q list_vhosts name --no-table-headers 2>/dev/null </dev/null | while IFS= read -r v; do
	n=$((n + 1))
	[ "$n" -le 20 ] || { fact cut "only the first 20 vhosts were read"; break; }
	q "$v"
	run "c $v" c list_consumers -p "$v" queue_name consumer_tag ack_required prefetch_count active
done
end'
# Part 1: topics and offsets. Part 2: groups. Each call starts a Java of its own, so
# the two parts run side by side and nothing else does.
SH_KFIND='
F= D= S=
for d in "" "${KAFKA_HOME:-/opt/kafka}/bin/" /opt/kafka/bin/ /opt/bitnami/kafka/bin/; do
	for s in .sh ""; do
		command -v "${d}kafka-topics$s" >/dev/null 2>&1 && { F=1 D=$d S=$s; break 2; }
	done
done
if [ -z "$B" ]; then # the first listener without a login; with a login file any
	set -f; IFS=,
	p=",${KAFKA_LISTENER_SECURITY_PROTOCOL_MAP:-${KAFKA_CFG_LISTENER_SECURITY_PROTOCOL_MAP:-}},"
	for l in ${KAFKA_ADVERTISED_LISTENERS:-${KAFKA_CFG_ADVERTISED_LISTENERS:-}}; do
		ln=${l%%:*}
		[ "$ln" = CONTROLLER ] && continue
		case $p in *",$ln:PLAINTEXT,"*) ;; *) [ "$ln" = PLAINTEXT ] || [ -r "$C" ] || continue ;; esac
		B=${l#*://}
		break
	done
	unset IFS; set +f
	B=${B:-localhost:9092}
fi
k() { # program arguments... : with the address and the login file
	kp=$1; shift
	if [ -r "$C" ]; then set -- "$@" --command-config "$C"; fi
	$T "$D$kp$S" --bootstrap-server "$B" "$@"
}
'
SH_kafka=$SH_PRE'
Q=$1 B=$2 C=$3
'$SH_KFIND'
if [ "$Q" = 1 ]; then
	[ -n "$F" ] || { fact none kafka-topics.sh; end; }
	fact dir "$D"; fact suf "$S"; fact boot "$B"
	[ -z "$C" ] || [ -r "$C" ] || fact cut "the login file cannot be read there: $C"
	p=$(command -v "${D}kafka-topics$S")
	fact version "$(ls "${p%/*}"/../libs/kafka-clients-*.jar "${p%/*}"/../share/java/kafka/kafka-clients-*.jar 2>/dev/null | sed -n "s/.*kafka-clients-\(.*\)\.jar$/\1/p" | head -n 1)"
	run topics k kafka-topics --describe
	[ "$r" = 0 ] || end
	run end k kafka-get-offsets --time latest
	run start k kafka-get-offsets --time earliest
elif [ -n "$F" ]; then
	run groups k kafka-consumer-groups --describe --all-groups
	[ "$r" = 0 ] && run state k kafka-consumer-groups --describe --all-groups --state
fi
end'
SH_nats=$SH_PRE'
U=$1
n() { $T nats ${U:+"--server=$U" --no-context} "$@"; }
command -v nats >/dev/null 2>&1 || { fact none nats; end; }
run info n account info
[ "$r" = 0 ] || end
l=$(n stream ls --names -a 2>/dev/null </dev/null)
c=$(printf "%s\n" "$l" | grep -c .)
o=0
while :; do # a page holds 256 streams
	run streams n request --raw "\$JS.API.STREAM.LIST" "{\"offset\":$o}"
	o=$((o + 256))
	[ "$o" -lt "$c" ] && [ "$r" = 0 ] || break
done
[ "$c" -le 200 ] || fact cut "only the consumers of the first 200 streams were read"
for s in $(printf "%s\n" "$l" | head -n 200); do
	run consumers n request --raw "\$JS.API.CONSUMER.LIST.$s" "{\"offset\":0}"
done
end'
# Keys go back and forth as redis-cli --no-raw writes them: quoted, with escapes.
SH_redis=$SH_PRE'
H=$1
R=
for p in redis-cli valkey-cli keydb-cli; do command -v $p >/dev/null 2>&1 && { R=$p; break; }; done
[ -n "$R" ] || { fact none redis-cli; end; }
rc() { $T $R ${H:+-h "$H"} "$@"; }
p=$(rc ping 2>&1 </dev/null | head -n 1)
[ "$p" = PONG ] || { fact fail "$p"; end; }
i=$(rc info 2>/dev/null </dev/null | tr -d "\r")
fact dir "$R"
fact version "$(printf "%s\n" "$i" | sed -n "s/^redis_version://p")"
fact mode "$(printf "%s\n" "$i" | sed -n "s/^redis_mode://p")"
fact role "$(printf "%s\n" "$i" | sed -n "s/^role://p")"
t=0
for db in $(printf "%s\n" "$i" | sed -n "s/^db\([0-9]*\):keys=.*/\1/p"); do
	cur=0
	while :; do
		t=$((t + 1))
		[ "$t" -le 150 ] || { fact cut "too many keys: only the first 300000 were looked at for streams"; break 2; }
		o=$(printf "SCAN %s COUNT 2000 TYPE stream\n" "$cur" | rc -n "$db" --no-raw 2>&1)
		cur=$(printf "%s\n" "$o" | sed -n "1s/^1) \"\([0-9]*\)\"$/\1/p")
		[ -n "$cur" ] || { fact err "database $db: $(printf "%s\n" "$o" | head -n 1)"; break; }
		printf "%s\n" "$o" | sed 1d | sed -n "s/^[^\"]*\(\".*\"\)$/\1/p" | while IFS= read -r q; do
			printf "ECHO %s\nECHO %s\nXINFO STREAM %s\nECHO %s\nXINFO GROUPS %s\n" "$M:$db" "$q" "$q" "$M:g" "$q"
		done | rc -n "$db" --no-raw 2>&1 | LC_ALL=C cut -c1-400
		[ "$cur" = 0 ] && break
	done
done
du() { rc acl getuser default 2>/dev/null </dev/null | grep -x -e nopass -e on; :; }
printf "\n"
run acl rc acl users
run default du
end'

# The management API of RabbitMQ, for what rabbitmqctl cannot do. bash speaks the
# HTTP itself: the image has no curl, and the login stays out of every command line.
# shellcheck disable=SC2016
SH_HTTP='LC_ALL=C
u=${RABBITMQADMIN_USERNAME:-${RABBITMQ_DEFAULT_USER:-guest}}
p=${RABBITMQADMIN_PASSWORD:-${RABBITMQ_DEFAULT_PASS:-guest}}
a=$(printf "%s:%s" "$u" "$p" | base64 | tr -d "\n")
exec 3<>/dev/tcp/127.0.0.1/15672 || exit 7
printf "%s %s HTTP/1.0\r\nHost: localhost\r\nAuthorization: Basic %s\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s" "$1" "$2" "$a" "${#3}" "$3" >&3
cat <&3'

# The last messages of one partition, by offset: without a group nothing is committed.
SH_KPEEK=$SH_ENV'
T=
command -v timeout >/dev/null 2>&1 && T="timeout 30"
B=$1 C=$2 t=$3 q=$4 n=$5 w=$6 M=$7
'$SH_KFIND'
x=$(printf "%s" "$t" | sed "s/\./\\\\./g")
e=$(k kafka-get-offsets --topic-partitions "$x:$q" --time latest | sed -n "s/.*:\([0-9]*\)$/\1/p")
s=$(k kafka-get-offsets --topic-partitions "$x:$q" --time earliest | sed -n "s/.*:\([0-9]*\)$/\1/p")
[ -n "$e" ] && [ -n "$s" ] || { echo "the offsets could not be read"; exit 1; }
[ "$e" -gt "$s" ] || { echo "$M empty"; exit 0; }
o=$s
[ "$w" = newest ] && [ $((e - n)) -gt "$s" ] && o=$((e - n))
[ $((e - o)) -ge "$n" ] || n=$((e - o)) # it waits for as many as it was told
g() { # the name of the option, which changed with Kafka 4.2
	z=$1; shift
	k kafka-console-consumer --topic "$t" --partition "$q" --offset "$o" --max-messages "$n" --timeout-ms 8000 \
		$z print.timestamp=true $z print.offset=true $z print.key=true $z print.headers=false $z "line.separator=
$M
" "$@" 2>/dev/null
}
if $T "${D}kafka-console-consumer$S" --help 2>&1 | grep -q -e --formatter-property; then g --formatter-property; else
	D0=$D; C0=$C; C=
	if [ -r "$C0" ]; then g --property --consumer.config "$C0"; else g --property; fi
fi
exit 0'

# --- Answers to rows -----------------------------------------------------------
# "Y|sheet|kind|name|broker|value|code|fields|note" (lib/rows.sh), fields by \037:
#   broker  kind container address dir suffix version queues groups where server api
#   queue   space in-count out-count in/s out/s type readers parts under bytes ready
#           unacked policy odd internal from..to
#   cg      (a consumer group) topic - out-count - out/s kind members detail pending odd state space
#   user    kind tags
# odd = the name cannot be given back to the program as it is shown here.
U=$'\037'
AWK_LIB='
function clean(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); gsub(/\|/, "!", s); return s }
function utf(s,   t) { # bytes that are no UTF-8 become "?"
	t = s
	gsub(/[\302-\337][\200-\277]/, "", t); gsub(/[\340-\357][\200-\277][\200-\277]/, "", t); gsub(/[\360-\364][\200-\277][\200-\277][\200-\277]/, "", t)
	if (t ~ /[\200-\377]/) gsub(/[\200-\377]/, "?", s)
	return s
}
function odd(s) { return s == "" || s ~ /^-/ || s ~ /[\001-\037\177|\\]/ || s ~ /\302[\200-\237]/ || length(s) > 400 || utf(s) != s }
function num(s) { return s ~ /^[0-9]+$/ && length(s) < 16 }
function unesc(s,   o, i, c) { # the inside of a JSON string ; BAD = something in it cannot be shown
	o = ""; BAD = 0
	while ((i = index(s, "\\"))) {
		o = o substr(s, 1, i - 1); c = substr(s, i + 1, 1); s = substr(s, i + 2)
		if (c == "u") {
			c = tolower(substr(s, 1, 4)); s = substr(s, 5)
			if (c == "003c") c = "<"; else if (c == "003e") c = ">"; else if (c == "0026") c = "&"; else { c = "?"; BAD = 1 }
		} else if (c !~ /["\\\/]/) { c = "?"; BAD = 1 }
		o = o c
	}
	return o s
}
function js(l, k) { # the text of "k" in one JSON object
	if (!match(l, "\"" k "\":\"([^\"\\\\]|\\\\.)*\"")) { BAD = 0; return "" }
	return unesc(substr(l, RSTART + length(k) + 4, RLENGTH - length(k) - 5))
}
function jn(l, k) { return match(l, "\"" k "\":-?[0-9]+") ? substr(l, RSTART + length(k) + 3, RLENGTH - length(k) - 3) : "" }
function jl(l, k,   s, n) { # how many texts are in the list "k" ; -1 = it is none
	if (!match(l, "\"" k "\":\\[[^]]*\\]")) return -1
	s = substr(l, RSTART + length(k) + 3, RLENGTH); n = gsub(/"/, "", s); return n / 2
}
function word(t,   s) { # an error in one or two words
	s = tolower(t)
	if (s ~ /noauth|wrongpass|noperm|authoriz|authentic|sasl|permission denied|password|erlang cookie|only root/) return "login refused"
	if (s ~ /timed out|timeout/) return "no answer"
	if (s ~ /refused|no servers available|nodedown|unable to perform|could not connect|unresponsive/) return "no connection"
	return "not read"
}
function out(sh, kind, name, val, code, x, note) { gsub(/\|/, "!", x); val = clean(val); print "Y|" sh "|" kind "|" clean(utf(name)) "|" id "|" val "|" code "|" x "|" clean(utf(note)) }
function bad(sh, what, t) { part = part (part == "" ? "" : ", ") what; out(sh, "err", what, word(t), "r", "", t == "" ? "the answer was cut short" : t) }
function broker(st, code, note) {
	if (st == "up" && part != "") { st = "partial"; code = "y"; note = note (note == "" ? "" : ". ") "not read: " part }
	if (st == "up" && cut != "") { code = "y"; note = note (note == "" ? "" : ". ") cut }
	print "Y|0|broker|" id "|" id "|" st "|" code "|" kind U ctr U clean(utf(I["boot"] != "" ? I["boot"] : boot)) U clean(I["dir"]) U I["suf"] U clean(utf(I["version"])) U nq + 0 U ng + 0 U where U server U api "|" clean(utf(note))
}
function dead(   t) { # the broker gave nothing ; 1 = said so
	if (I["none"] != "") { broker("no program", "y", I["none"] " was not found " (ctr != "" ? "in the container" : "on this machine")); return 1 }
	if (I["fail"] != "") { broker(word(I["fail"]), "r", I["fail"]); return 1 }
	if (late && (first == "" || rc[first] == -1)) { broker("no answer", "r", "it did not answer in time"); return 1 }
	if (first != "" && (first in rc) && rc[first] != 0) { broker(word(err[first]), "r", err[first]); return 1 }
	if (!whole) { t = loose; broker(word(t), "r", t == "" ? "the answer was cut short" : t); return 1 }
	return 0
}
function level(n, w, c) { return n + 0 >= c + 0 ? "r" : n + 0 >= w + 0 ? "y" : "g" }
function depth(n, readers,   c) { # of a real queue -> code, NOTE
	NOTE = ""; c = level(n, DW, DC)
	if (c != "g") NOTE = "more than " (c == "r" ? DC : DW) " messages wait"
	if (n > 0 && !readers) { if (c == "g") c = "y"; NOTE = "nobody reads it" (NOTE == "" ? "" : ": " NOTE) }
	if (c == "g" && !n && !readers) c = "d"
	return c
}
'
AWK_LIBT=$AWK_LIB # without the rules below
AWK_LIB+='
# The lines of the protocol; the rest is for the backend.
/^timed out after [0-9]+s$/ { late = 1 }
FILENAME != fn { fn = FILENAME; nf++; sec = "" }
index($0, M " ") == 1 {
	t = substr($0, length(M) + 4); k = substr($0, length(M) + 2, 1)
	if (k == "S") { sec = t; sub(/ .*/, "", sec); arg = substr(t, length(sec) + 2); if (!(sec in rc)) rc[sec] = -1; if (first == "" && M != "") first = sec }
	else if (k == "R") { split(t, a, " "); if (rc[sec] <= 0) { rc[sec] = a[1]; err[sec] = substr(t, length(a[1]) + 2) }; if (a[1] != 0) ERR[++ne] = sec SUBSEP arg SUBSEP substr(t, length(a[1]) + 2); sec = "" }
	else if (k == "I") { k = t; sub(/ .*/, "", k); t = substr(t, length(k) + 2); if (k == "cut") cut = t; else if (k == "err") bad(1, "streams", t); else I[k] = t }
	else if (k == "Z") { if (++zs >= parts) whole = 1 }
	next
}
'
AWK_rabbitmq='
nf == 1 { # the flattened answer of the API: "0.message_stats.publish<TAB>3"
	t = $0; sub(/\t.*/, "", t); v = substr($0, length(t) + 2)
	if (t == "http") { api = v; next }
	n = t; sub(/\..*/, "", n); t = substr(t, length(n) + 2)
	if (n != last) { if (last != "") keep(); last = n; av = an = ap = ad = "" }
	if (t == "vhost") av = unesc(v); else if (t == "name") an = unesc(v); else if (t == "message_stats.publish") ap = v; else if (t == "message_stats.deliver_get") ad = v
	next
}
function keep() { PUB[av, an] = num(ap) ? ap : 0; DLV[av, an] = num(ad) ? ad : 0 }
sec == "status" && /"rabbitmq_version":/ {
	I["version"] = js($0, "rabbitmq_version")
	if (match($0, /"alarms":\[[^]]+\]/)) alarm = substr($0, RSTART + 9, RLENGTH - 9)
	next
}
sec == "vhosts" && /"name":/ { n = js($0, "name"); o = BAD || odd(n); out(3, "vhost", n, "vhost", "g", "vhost" U clean(js($0, "description")) U o, ""); next }
sec == "users" && /"user":/ {
	n = js($0, "user"); o = BAD || odd(n); t = ""
	if (match($0, /"tags":\[[^]]*\]/)) { t = substr($0, RSTART + 8, RLENGTH - 9); gsub(/"/, "", t); gsub(/,/, ", ", t) }
	out(3, "user", n, "user", "g", "user" U clean(t) U o, ""); next
}
sec == "q" && /"name":/ {
	nq++; n = js($0, "name"); o = BAD || odd(n) || odd(arg); m = jn($0, "messages"); c = jn($0, "consumers") + 0; st = js($0, "state"); ty = js($0, "type")
	mem = jl($0, "members"); on = jl($0, "online"); under = mem > 0 && on >= 0 && on < mem ? mem - on : 0
	if (ty == "stream") { code = under ? "y" : "g"; NOTE = "" } else code = depth(m, c)
	if (under) { code = on * 2 > mem ? (code == "r" ? "r" : "y") : "r"; NOTE = under " of " mem " members are offline" }
	if (st ~ /down|minority|crashed|stopped/ || m == "") { code = "r"; NOTE = "the queue is " (st == "" ? "not answering" : clean(st)) }
	r1 = r2 = ""
	if (api == 200) { if ((arg, n) in PUB) { r1 = PUB[arg, n]; r2 = DLV[arg, n] } else r1 = r2 = 0 }
	out(1, "queue", n, m == "" ? "?" : m, code, clean(arg) U r1 U r2 U U U clean(ty) U c U U under U jn($0, "message_bytes") U jn($0, "messages_ready") U jn($0, "messages_unacknowledged") U clean(js($0, "policy")) U o U (n ~ /^amq\./) U, NOTE)
	next
}
sec == "c" && /"queue_name":/ {
	ng++; n = js($0, "consumer_tag"); q = js($0, "queue_name"); act = $0 ~ /"active":true/
	out(2, "reader", n, act ? "active" : "waiting", act ? "g" : "d", clean(q) U U U U U "consumer" U 1 U U U 1 U (act ? "active" : "waiting") U clean(arg) U jn($0, "prefetch_count") U ($0 ~ /"ack_required":true/), "")
	next
}
sec == "" && loose == "" { loose = $0 }
END {
	if (last != "") keep()
	if (!dead()) {
		for (i = 1; i <= ne; i++) { split(ERR[i], a, SUBSEP); if (a[1] == "q") bad(1, "queues of " a[2], a[3]); else if (a[1] == "c") bad(2, "consumers of " a[2], a[3]); else bad(3, a[1], a[3]) }
		if (!whole) bad(1, "queues", "")
		if (alarm != "") broker("alarm", "r", "an alarm is on, publishers are blocked: " alarm)
		else broker("up", "g", api == 200 ? "" : "the management API is not open to this tool, so there are no rates, no peek and no new queue (RABBITMQADMIN_USERNAME, RABBITMQADMIN_PASSWORD)")
	}
}'
AWK_kafka='
function kv(l, k) { return match(l, k ": *[^\t]*") ? substr(l, RSTART + length(k) + 1, RLENGTH - length(k) - 1) : "" }
function trim(s) { sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
sec == "topics" && /^Topic: / { t = trim(kv($0, "Topic")); if (t !~ /^[a-zA-Z0-9._-]+$/ || (t in np)) next; T[++nt] = t; np[t] = 0; rep[t] = trim(kv($0, "ReplicationFactor")); cfg[t] = kv($0, "Configs"); next }
sec == "topics" && /^\tTopic: / {
	t = trim(kv($0, "Topic")); if (!(t in np)) next
	np[t]++; l = trim(kv($0, "Leader")); if (l !~ /^[0-9]+$/) off[t]++
	r = split(trim(kv($0, "Replicas")), a, ","); i = split(trim(kv($0, "Isr")), a, ","); if (i < r) und[t]++
	next
}
(sec == "end" || sec == "start") && /^[a-zA-Z0-9._-]+:[0-9]+:[0-9]*$/ { split($0, a, ":"); if (a[3] == "") next; if (sec == "end") { e[a[1]] += a[3]; en[a[1]]++ } else { s[a[1]] += a[3]; sn[a[1]]++ }; next }
/^GROUP / { pt = index($0, sec == "groups" ? "TOPIC" : "COORDINATOR"); next }
sec == "groups" && pt && match(substr($0, pt), /^[a-zA-Z0-9._-]+ +[0-9]+ +([0-9]+|-) +([0-9]+|-) +(-?[0-9]+|-) +/) {
	g = trim(substr($0, 1, pt - 1)); split(substr($0, pt), a, " "); k = g SUBSEP a[1]
	if (!(k in lag)) { K[++nk] = k; lag[k] = 0; rd[a[1]]++ }
	if (a[5] ~ /^[0-9]+$/) lag[k] += a[5]; else if (a[5] == "-") un[k]++
	if (a[3] != "-") cur[k] += a[3]
	det[k] = det[k] (det[k] == "" ? "" : ";") a[2] ": at " a[3] " of " a[4] (a[5] == "0" ? "" : ", lag " a[5]) (a[6] == "-" ? "" : ", read")
	seen[g] = 1
	next
}
sec == "state" && pt && NF > 4 && $NF ~ /^[0-9]+$/ { g = trim(substr($0, 1, pt - 1)); st[g] = $(NF - 1); mem[g] = $NF; if (!(g in seen)) { seen[g] = 1; K[++nk] = g SUBSEP; lag[g SUBSEP] = "" }; next }
sec == "" && loose == "" && /[^ ]/ { loose = $0 }
END {
	if (dead()) exit
	if (rc["end"] != 0) bad(1, "offsets", err["end"]); else if (rc["start"] != 0) bad(1, "first offsets", err["start"])
	if (rc["groups"] != 0) bad(2, "groups", err["groups"]); else if (rc["state"] != 0) bad(2, "states", err["state"])
	for (i = 1; i <= nt; i++) {
		t = T[i]; nq++; inner = t ~ /^__/ ; code = inner ? "d" : "g"; note = ""; d = "?"
		if (en[t] == np[t] && sn[t] == np[t]) { d = sprintf("%.0f", e[t] - s[t]); if (d == 0 && !inner) code = "d" } else if (rc["end"] == 0 && rc["start"] == 0) note = "some offsets are not known"
		if (und[t]) { code = "y"; note = und[t] " of " np[t] " partitions are under-replicated" }
		if (off[t]) { code = "r"; note = off[t] " of " np[t] " partitions have no leader" }
		ty = cfg[t] ~ /cleanup\.policy=[a-z,]*compact/ ? "compacted" : "topic"
		out(1, "queue", t, d, code, U (en[t] == np[t] ? sprintf("%.0f", e[t]) : "") U U U U ty U (rc["groups"] == 0 ? rd[t] + 0 : "") U np[t] U und[t] + 0 U U U U "replicas " rep[t] U 0 U inner U, note)
	}
	for (i = 1; i <= nk; i++) {
		ng++; split(K[i], a, SUBSEP); g = a[1]; t = a[2]; m = mem[g]; l = lag[K[i]]; code = "g"; note = ""
		if (l != "") { l = sprintf("%.0f", l); code = level(l, LW, LC); if (code != "g") note = "the lag is over " (code == "r" ? LC : LW) }
		if (st[g] == "Empty" && l + 0 > 0) { if (code == "g") code = "y"; note = "nobody reads" (note == "" ? "" : ": " note) }
		else if (st[g] ~ /^(Empty|Dead)$/ && code == "g") code = "d"
		else if (st[g] ~ /Rebalanc|Assigning|Reconciling/ && code == "g") { code = "y"; note = "members are being moved" }
		if (un[K[i]]) note = note (note == "" ? "" : ". ") un[K[i]] " partitions were never read by it"
		# A name the program could not print has "?" in it.
		out(2, "cg", g, l == "" ? "-" : l, code, t U U (t in np ? sprintf("%.0f", cur[K[i]]) : "") U U U "group" U m U det[K[i]] U U (odd(g) || g ~ /[?]/ || !(g in st)) U st[g] U, note)
	}
	if (!whole) bad(1, "the rest", "")
	broker("up", "g", "")
}'
# One document after the other, flattened by UT_FLAT_AWK: "streams.0.config.name".
AWK_nats='
nf == 1 { if (sec == "info" && /Connected Server Version:/) { I["version"] = $NF } if (sec == "" && loose == "" && /[^ ]/) loose = $0; next }
{ t = $0; sub(/\t.*/, "", t); v = substr($0, length(t) + 2) }
t == "type" { flush(); cl = v ~ /consumer_list/; next }
t == "total" && cl && v > 256 { cut = "a stream has more than 256 consumers, and only those were read"; next }
t == "error.description" { jerr = v; next }
t ~ /^(streams|consumers)\.[0-9]+\./ {
	split(t, a, "."); if (a[1] "." a[2] != cur) { flush(); cur = a[1] "." a[2] }
	J[substr(t, length(cur) + 2)] = v
	if (t ~ /\.cluster\.replicas\.[0-9]+\.name$/) reps++
	if (t ~ /\.cluster\.replicas\.[0-9]+\.offline$/ && v == "true") offl++
	if (t ~ /\.subjects\.[0-9]+$/) subj = subj (subj == "" ? "" : " ") unesc(v)
}
function flush(   n, m, c, code, ty, l) {
	if (cur ~ /^streams/) {
		nq++; n = unesc(J["config.name"]); m = J["state.messages"]; c = J["state.consumer_count"] + 0; ty = J["config.retention"]; NOTE = ""
		if (ty ~ /workqueue|interest/) code = depth(m, c); else code = m + 0 ? "g" : "d"
		if (n ~ /^KV_/) ty = "key-value"; if (n ~ /^OBJ_/) ty = "object store"
		if (offl) { code = "r"; NOTE = offl " of " reps + 1 " replicas are offline" }
		out(1, "queue", n, m == "" ? "?" : m, code, U J["state.last_seq"] U U U U clean(ty) U c U U offl + 0 U J["state.bytes"] U U U clean(subj) U (BAD || odd(n) || n ~ /[ .*>\/]/) U 0 U J["state.first_seq"] ".." J["state.last_seq"], NOTE)
	} else if (cur != "") {
		ng++; n = unesc(J["name"]); l = J["num_pending"]; code = level(l, LW, LC); note = code == "g" ? "" : "the lag is over " (code == "r" ? LC : LW)
		ty = J["config.deliver_subject"] != "" ? "push" : "pull"; c = ty == "push" ? (J["push_bound"] == "true") : J["num_waiting"] + 0
		if (J["paused"] == "true") { st = "paused"; if (code == "g") code = "y" } else st = c ? "reading" : "idle"
		if (code == "g" && !c) code = "d"
		out(2, "cg", n, l == "" ? "?" : l, code, clean(unesc(J["stream_name"])) U U J["delivered.stream_seq"] U U U ty U c U "delivered up to " J["delivered.stream_seq"] ", acknowledged up to " J["ack_floor.stream_seq"] U J["num_ack_pending"] U (BAD || odd(n)) U st U, note)
	}
	split("", J); cur = ""; reps = offl = 0; subj = ""
}
END {
	flush()
	if (dead()) exit
	if (rc["streams"] != 0) bad(1, "streams", err["streams"]); else if (jerr != "") bad(1, "streams", jerr)
	if (("consumers" in rc) && rc["consumers"] != 0) bad(2, "consumers", err["consumers"])
	if (!whole) bad(1, "the rest", "")
	broker("up", "g", "")
}'
AWK_redis='
function unq(s,   o, i, c, h) { # as redis-cli quotes it ; BAD = not printable
	s = substr(s, 2, length(s) - 2); o = ""; BAD = 0
	while ((i = index(s, "\\"))) {
		o = o substr(s, 1, i - 1); c = substr(s, i + 1, 1); s = substr(s, i + 2)
		if (c == "x") {
			h = (index("0123456789abcdef", substr(s, 1, 1)) - 1) * 16 + index("0123456789abcdef", substr(s, 2, 1)) - 1; s = substr(s, 3)
			if (h < 128) { c = "?"; BAD = 1 } else c = sprintf("%c", h)
		} else if (c !~ /["\\]/) { c = "?"; BAD = 1 }
		o = o c
	}
	return o s
}
function val(s) { sub(/^\(integer\) /, "", s); return s }
function grp(   code, note, st) {
	if (gn == "") return
	ng++; n = unq(gn); o = BAD || so || odd(n); l = G["lag"]; if (!num(l)) l = ""
	code = l == "" ? "g" : level(l, LW, LC); note = code == "g" ? "" : "the lag is over " (code == "r" ? LC : LW)
	st = G["consumers"] + 0 ? "has consumers" : "no consumers"
	if (!(G["consumers"] + 0)) { if (l + 0 > 0) { if (code == "g") code = "y"; note = "nobody reads" (note == "" ? "" : ": " note) } else if (code == "g") code = "d" }
	g[++gi] = n; gv[gi] = l == "" ? "?" : l; gc[gi] = code; gx[gi] = U U (num(G["entries-read"]) ? G["entries-read"] : "") U U U "group" U G["consumers"] U "read up to " unq(G["last-delivered-id"]) U G["pending"] U o U st U db; gt[gi] = note
	gn = ""; split("", G)
}
function stream(   i, code) {
	if (key == "") return
	grp(); n = unq(key); so = BAD || odd(n) || key !~ /"$/; nq++; code = V["length"] + 0 ? "g" : "d"
	if (serr != "") { out(1, "queue", n, "?", "r", db U U U U U "stream" U U U 0 U U U U U 1 U 0 U, serr) }
	else out(1, "queue", n, V["length"], code, db U V["entries-added"] U U U U "stream" U V["groups"] U U 0 U U U U U so U 0 U unq(V["last-generated-id"]), "")
	for (i = 1; i <= gi; i++) out(2, "cg", g[i], gv[i], gc[i], clean(utf(n)) gx[i], gt[i])
	gi = 0; key = serr = ""; split("", V)
}
index($0, "\"" M ":") == 1 {
	t = substr($0, length(M) + 3); sub(/"$/, "", t)
	if (t == "g") { ing = 1; want = ""; stop = 0 } else { stream(); db = t; wantkey = 1; ing = stop = 0; want = "" }
	next
}
wantkey { key = $0; wantkey = 0; next }
sec == "acl" { if ($0 != "") users[++nu] = $0; next }
sec == "default" { flag[$0] = 1; next }
key != "" && /^\(error\)/ { serr = $0; next }
key != "" && !stop {
	t = $0; while (match(t, /^ *[0-9]+\) /)) t = substr(t, RLENGTH + 1)
	if (want != "") {
		if (ing) { if (want == "name") gn = t; else G[want] = val(t) } else V[want] = val(t)
		want = ""; next
	}
	if (t !~ /^"[a-z-]+"$/) next
	t = substr(t, 2, length(t) - 2)
	if (ing && t == "name") grp()
	if (!ing && t == "first-entry") { stop = 1; next } # messages follow
	want = t; next
}
sec == "" && loose == "" && /[^ ]/ { loose = $0 }
END {
	if (key != "" && whole) stream()
	if (dead()) exit
	if (!whole) bad(1, "the rest", "")
	for (i = 1; i <= nu; i++) { # of the login only what says that there is none
		n = users[i]; t = n == "default" && flag["nopass"] && flag["on"]
		out(3, "user", n, "user", "g", "user" U (t ? "no password" : "") U odd(n), t ? "everybody who reaches the port may do everything this user may" : "")
	}
	if (nq) broker("up", "g", ""); else broker("up", part == "" ? "d" : "g", part == "" && cut == "" ? "no streams in it" : "")
	}'
# All brokers together: a heading per broker, what is broken first, and the rates
# from the counters of the reading before ("old" is its file, "new" gets this one).
AWK_ALL='
BEGIN { FS = "|"; OFS = "|"; while ((getline l < old) > 0) { i = index(l, "\t"); split(substr(l, i + 1), a, " "); k = substr(l, 1, i - 1); ot[k] = a[1]; oi[k] = a[2]; oo[k] = a[3] } }
$1 == "T" { at = $2; next }
$1 == "F" { print; next }
$1 != "Y" || NF < 9 { next }
$2 > 0 && ($3 == "queue" || $3 == "cg") {
	n = split($8, x, U); k = $3 U $4 U $5 U x[1] U ($3 == "cg" ? x[12] : "")
	i = x[2] == "" ? "-" : x[2]; o = x[3] == "" ? "-" : x[3]
	if (i != "-" || o != "-") print k "\t" at " " i " " o > new
	if (k in ot) {
		d = at - ot[k]
		if (d >= 2) { x[4] = rate(i, oi[k], d); x[5] = rate(o, oo[k], d) }
		$8 = x[1]; for (j = 2; j <= n; j++) $8 = $8 U x[j]
	}
}
function rate(a, b, d) { return a == "-" || b == "-" || a + 0 < b + 0 ? "" : sprintf(a - b < 10 * d && a > b ? "%.1f" : "%.0f", (a - b) / d) }
{ b = $2 + 0 ? $5 : "-"; if (!((b) in bs)) { bs[b] = 1; B[++nb] = b } k = $2 SUBSEP b SUBSEP $7; cnt[$2, b]++; c[$2]++; r[k, ++m[k]] = $0 }
END {
	for (s = 0; s < 4; s++) {
		left = max ? max : 1e9
		for (i = 1; i <= nb; i++) {
			if (!cnt[s, B[i]]) continue
			if (s) print "Y|" s "|group|" B[i] "|||h||"
			for (j = 1; j < 5; j++) { k = s SUBSEP B[i] SUBSEP substr("rygd", j, 1); for (h = 1; h <= m[k] && left > 0; h++) { print r[k, h]; left-- } }
		}
		if (max && c[s] > max) print "Y|" s "|more|" c[s] - max " more not shown|||d||--list shows everything"
	}
	print "F|end|1"
}'

# --- Finding brokers --------------------------------------------------------------
# A broker is "kind id container address server": id is the container's name, or
# local:KIND for one of this machine (":" cannot be in a container's name).
ctr_ok() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; }
in_scope() { # container name : is it one of QUEUES_CONTAINERS
	local p g=1 rc=1
	[[ $- == *f* ]] && g=0
	set -f
	for p in ${QUEUES_CONTAINERS:-*}; do
		# shellcheck disable=SC2053 # a pattern on purpose
		[[ $1 == $p ]] && rc=0
	done
	((g)) && set +f
	return "$rc"
}
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

scan_find() { # [id] -> "kind|id|container|address|server" lines, and "F|docker|why"
	local o n img ports pub=" " box="" ip k p nat="" rc=0 e
	if [[ ${QUEUES_CONTAINERS:-*} != none ]] && have docker; then
		e=$BG_DIR/dock.err
		o=$(ut_tmo 20 dk ps --format '{{.Names}}|{{.Image}}|{{.Ports}}' 2>"$e" </dev/null) || rc=$?
		if ((rc)); then
			IFS= read -r n <"$e"
			rw_fact docker "${n:-docker ended with code $rc}"
		fi
		while IFS='|' read -r n img ports; do
			ctr_ok "$n" || continue
			while [[ $ports =~ :([0-9]+)-\>[0-9]+/tcp ]]; do
				pub+="${BASH_REMATCH[1]} " # not also shown as a broker of this machine
				p=${ports%%"${BASH_REMATCH[0]}"*}
				[[ ${BASH_REMATCH[0]} == *'->4222/tcp' ]] && { [[ $p == *'[::]' || $p == *'[::1]' || $p == *0.0.0.0 || $p == *127.0.0.1 ]]; } && nat+=" $n=${BASH_REMATCH[1]} "
				ports=${ports#*"${BASH_REMATCH[0]}"}
			done
			in_scope "$n" || continue
			img=${img##*/} img=${img%%[:@]*}
			case $img in
			*exporter* | *-ui | *ui-* | *connect* | *insight* | *commander* | *operator*) continue ;;
			rabbitmq*) k=rabbitmq ;;
			kafka* | cp-kafka | cp-server) k=kafka ;;
			nats-box*) box=$n && continue ;;
			nats | nats-server) k=nats ;;
			redis* | valkey* | keydb*) k=redis ;;
			*) continue ;;
			esac
			[[ -z ${1:-} || $1 == "$n" ]] || continue
			if [[ $k == nats ]]; then
				nat+=" @$n " # when all containers are known
			else
				printf '%s|%s|%s||%s\n' "$k" "$n" "$n" "$n"
			fi
		done <<<"$o"
		# The image of the server has no client and no shell. Its port and the client here,
		# or a nats-box container that reaches it, lead to it.
		for n in $nat; do
			[[ $n == @* ]] || continue
			n=${n#@} p=""
			for k in $nat; do [[ $k == "$n="* ]] && p=${k#*=}; done
			if [[ -n $p ]] && have nats; then
				printf 'nats|%s||nats://127.0.0.1:%s|%s\n' "$n" "$p" "$n"
			elif [[ -n $box ]]; then
				ip=$(ut_tmo 10 dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$n" 2>/dev/null </dev/null)
				ip=${ip%% *}
				[[ $ip =~ ^[0-9a-fA-F.:]+$ ]] || ip=$n
				printf 'nats|%s|%s|nats://%s:4222|%s\n' "$n" "$box" "$ip" "$n"
			else printf 'nats|%s||-|%s\n' "$n" "$n"; fi
		done
	fi
	[[ ${QUEUES_HOST:-1} == 0 ]] && return 0
	for k in rabbitmq:5672:rabbitmqctl kafka:9092:kafka-topics nats:4222:nats redis:6379:redis-cli; do
		n=${k%%:*} p=${k#*:} e=""
		p=${p%%:*}
		[[ -z ${1:-} || $1 == "local:$n" ]] || continue
		case $n in
		kafka) e=${QUEUES_KAFKA:-} ;;
		nats) [[ -n ${NATS_URL:-}${NATS_CONTEXT:-} ]] && printf 'nats|local:nats|||\n' && continue ;;
		esac
		if [[ -n $e ]]; then
			printf 'kafka|local:kafka||%s|\n' "$e"
		elif [[ $pub != *" $p "* ]] && ut_tmo 5 port_open "$p" 2>/dev/null; then
			case $n in kafka) e=localhost:9092 ;; nats) e=nats://127.0.0.1:4222 ;; redis) e=127.0.0.1 ;; esac
			printf '%s|local:%s||%s|\n' "$n" "$n" "$e"
		fi
	done
}

# --- Talking to a broker -----------------------------------------------------------
# Logins travel as names of variables only: docker takes the value from this process.
BK="" BI="" BC="" BB="" BD="" BS="" BP="" BA="" BSV=""
bk_env() { # -> BE ; a broker gets the login of its own kind only
	local v
	BE=()
	case $BK in
	rabbitmq) set -- RABBITMQADMIN_USERNAME RABBITMQADMIN_PASSWORD ;;
	nats) set -- NATS_USER NATS_PASSWORD NATS_TOKEN ;;
	redis) set -- REDISCLI_AUTH ;;
	*) set -- ;;
	esac
	for v in "$@"; do
		[[ -n ${!v:-} ]] && BE+=(-e "$v")
	done
	return 0
}
bk_sh() { # script arguments... : in the container BC, or here ; reads no input unless it is given some
	local s=$1
	shift
	if [[ -n $BC ]]; then
		bk_env
		dk exec -i ${BE[@]+"${BE[@]}"} "$BC" sh -c "$s" sh "$@"
	else sh -c "$s" sh "$@"; fi
}
bk() { # program arguments... : one command of the broker's own program
	if [[ -z $BC && $BK == rabbitmq ]]; then as_root "$@"; else bk_sh "$SH_RUN" "$@"; fi
}
bk_http() { # method path [body] -> HC (status), HB (answer) ; 1 = no answer
	local o
	if [[ -n $BC ]]; then
		bk_env
		o=$(ut_tmo 20 dk exec -i ${BE[@]+"${BE[@]}"} "$BC" bash -c "$SH_HTTP" bash "$1" "$2" "${3:-}" 2>/dev/null </dev/null | LC_ALL=C tr -d '\000' | head -c 8000000)
	else o=$(ut_tmo 20 "$BASH" -c "$SH_HTTP" bash "$1" "$2" "${3:-}" 2>/dev/null </dev/null | LC_ALL=C tr -d '\000' | head -c 8000000); fi
	HC="" HB=""
	[[ $o =~ ^HTTP/1\.[01]\ ([0-9][0-9][0-9]) ]] || return 1
	HC=${BASH_REMATCH[1]} HB=${o#*$'\r\n\r\n'}
	return 0
}
url_to() { # var text : percent-encoded, byte by byte
	local LC_ALL=C _s=$2 _o="" _c _i _n
	for ((_i = 0; _i < ${#_s}; _i++)); do
		_c=${_s:_i:1}
		case $_c in [a-zA-Z0-9._~-]) _o+=$_c ;; *)
			printf -v _n '%d' "'$_c"
			printf -v _c '%%%02X' $((_n & 255))
			_o+=$_c
			;;
		esac
	done
	printf -v "$1" '%s' "$_o"
}

scan_broker() { # kind id container address server file : its rows in FILE
	local f=$6 m="@$RANDOM$RANDOM$RANDOM@" where parts=1
	local -a v
	BK=$1 BI=$2 BC=$3 BB=$4
	where="this machine"
	[[ -n $5 ]] && where="container $5"
	[[ -n $BC && $BC != "$5" ]] && where+=", through $BC"
	ut_now
	{
		printf 'T|%s\n' "$UT_AT"
		case $BK in
		rabbitmq)
			: >"$f.api"
			if [[ -n $BC ]]; then ut_tmo 90 bk_sh "$SH_rabbitmq" "$m" "" "$ONLY_V" >"$f.raw" 2>&1 </dev/null; else
				ut_tmo 90 bk_sh "$SH_rabbitmq" "$m" "${SUDO:+sudo -n}" "$ONLY_V" >"$f.raw" 2>&1 </dev/null
			fi
			if bk_http GET '/api/queues?disable_stats=false&enable_queue_totals=false&columns=vhost,name,message_stats.publish,message_stats.deliver_get'; then
				printf 'http\t%s\n' "$HC" >"$f.api"
				[[ $HC == 200 ]] && printf '%s\n' "$HB" | LC_ALL=C awk "$UT_FLAT_AWK" >>"$f.api"
			else printf 'http\t0\n' >"$f.api"; fi
			;;
		kafka)
			parts=2
			ut_tmo 100 bk_sh "$SH_kafka" "$m" 2 "$BB" "${QUEUES_KAFKA_CONFIG:-}" >"$f.two" 2>&1 </dev/null &
			ut_tmo 100 bk_sh "$SH_kafka" "$m" 1 "$BB" "${QUEUES_KAFKA_CONFIG:-}" >"$f.raw" 2>&1 </dev/null
			wait
			# Without an answer to the first part the second says nothing new.
			cat "$f.two" >>"$f.raw"
			;;
		nats)
			if [[ $BB == - ]]; then
				printf '%s I none nats, and a published port or a nats-box container to use it from,\n' "$m" >"$f.raw"
			else ut_tmo 60 bk_sh "$SH_nats" "$m" "$BB" >"$f.raw" 2>&1 </dev/null; fi
			LC_ALL=C grep '^{' "$f.raw" | LC_ALL=C awk "$UT_FLAT_AWK" >"$f.api"
			;;
		*) ut_tmo 90 bk_sh "$SH_redis" "$m" "$BB" >"$f.raw" 2>&1 </dev/null ;;
		esac
		v=(-v M="$m" -v U="$U" -v id="$BI" -v kind="$BK" -v ctr="$BC" -v server="$5" -v where="$where" -v boot="${BB//\\/?}" -v parts="$parts"
			-v DW="$Q_DW" -v DC="$Q_DC" -v LW="$Q_LW" -v LC="$Q_LC")
		case $BK in
		rabbitmq) LC_ALL=C awk "${v[@]}" "$AWK_LIB$AWK_rabbitmq" "$f.api" "$f.raw" ;;
		kafka) LC_ALL=C awk "${v[@]}" "$AWK_LIB$AWK_kafka" "$f.raw" ;;
		nats) LC_ALL=C awk "${v[@]}" "$AWK_LIB$AWK_nats" "$f.raw" "$f.api" ;;
		*) LC_ALL=C awk "${v[@]}" "$AWK_LIB$AWK_redis" "$f.raw" ;;
		esac
	} >"$f" 2>/dev/null
}

scan_limits() { # the thresholds -> Q_*
	ck_num QUEUES_DEPTH_WARN 10000 && Q_DW=$CK_N
	ck_num QUEUES_DEPTH_CRIT 100000 && Q_DC=$CK_N
	ck_num QUEUES_LAG_WARN 10000 && Q_LW=$CK_N
	ck_num QUEUES_LAG_CRIT 100000 && Q_LC=$CK_N
}

scan_job() { # rows per sheet (0 = all) [1 = not before RATE_GAP seconds after the last one]
	local d k id c b s n=0 t=0 old="" i
	bg_dir || return 1
	d=$(mktemp -d "$BG_DIR/scan.XXXXXX") || return 1
	scan_limits
	old=$BG_DIR/counters
	[[ -r $old ]] || : >"$old"
	if ((${2:-0})); then
		ut_now
		IFS=$'\t' read -r _ t <"$old"
		t=${t%% *}
		[[ $t =~ ^[0-9]+$ ]] && ((t = RATE_GAP - (UT_AT - t), t > 0 && t <= RATE_GAP)) && sleep "$t"
	fi
	scan_find "$ONLY" >"$d/find"
	while IFS='|' read -r k id c b s; do
		if [[ $k == F ]]; then
			printf 'F|%s|%s\n' "$id" "$c" >"$d/00"
			continue
		fi
		n=$((n + 1))
		printf -v i '%02d' "$n"
		scan_broker "$k" "$id" "$c" "$b" "$s" "$d/$i" &
		((n % 6 == 0)) && wait
	done <"$d/find"
	wait
	: >>"$d/00" # so that there is always something to read
	: >"$d/new"
	LC_ALL=C awk -v U="$U" -v max="${1:-0}" -v old="$old" -v new="$d/new" "$AWK_ALL" "$d"/[0-9][0-9]
	[[ -n $ONLY ]] || { : >"$old" && cat "$d/new" >"$old"; }
	rm -rf -- "$d"
}

take() { # the text of scan_job ; 1 = it is not whole
	local i
	[[ $1 == *'F|end|1' ]] || return 1
	rw_apply <<<"$1"
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		case ${Y_KIND[$i]} in
		broker | err)
			act_mask "${Y_NOTE[$i]}" # what a program said may quote an address with a login
			Y_NOTE[i]=$ACT_AM
			[[ ${Y_KIND[$i]} == err ]] && CNT[Y_SH[i]]=$((CNT[Y_SH[i]] - 1))
			;;
		more) CNT[Y_SH[i]]=$((CNT[Y_SH[i]] - 1 + ${Y_KEY[$i]%% *})) ;;
		esac
	done
	if [[ -n $F_docker ]]; then
		act_mask "$F_docker"
		F_docker=$ACT_AM
	fi
	return 0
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

start_scan() { # [toast when finished] [1 = the second reading, for the rates]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="asking the brokers…"
	((${2:-0})) && BUSY_MSG="reading once more, for the rates…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job "$ROW_MAX" "${2:-0}" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	LOADED=1
	if ((rc == 0)) && take "$(<"$BG_OUT")"; then
		build_list
		[[ -z $SCAN_DONE_MSG ]] || toast "$SCAN_DONE_MSG" "$GR"
		if ((! RATED && CNT[1] > 0)); then
			RATED=1
			start_scan "" 1
		fi
	else
		build_list
		toast "could not read it — press r to retry" "$RE"
	fi
	return 0
}

on_return() { start_scan; }

# --- Lists ------------------------------------------------------------------
sheet_columns() {
	case $SHEET in
	0) COLH=(BROKER STATE QUEUES "KIND:9" "VERSION:16" "GROUPS:6:r" "WHERE:40" "ADDRESS:30") ;;
	1) COLH=(QUEUE DEPTH READERS "IN/S:8:r" "OUT/S:8:r" "TYPE:12" "VHOST / DB:20" "PARTS:5:r" "SIZE:8:r") ;;
	2) COLH=(GROUP LAG MEMBERS "STATE:20" "READS:50" "READ/S:8:r" "NOT ACKED:9:r") ;;
	*) COLH=(NAME KIND "" "BROKER:30" "TAGS:40") ;;
	esac
}

size_to() { # bytes -> SZ
	SZ=""
	[[ $1 =~ ^[0-9]{1,18}$ ]] || return 0
	if (($1 < 1024)); then SZ="${1}B"; else
		kb_human $(($1 / 1024))
		SZ=$KBH
	fi
}

row_cols() { # item index -> ROWC, ROWA
	xsplit "${Y_X[$1]}"
	case ${Y_KIND[$1]} in
	broker) ROWA=${X[6]} ROWC=("${X[0]}" "${X[5]}" "${X[7]}" "${X[8]}" "${X[2]}") ;;
	queue)
		size_to "${X[9]}"
		ROWA=${X[6]} ROWC=("${X[3]}" "${X[4]}" "${X[5]}" "${X[0]}" "${X[7]}" "$SZ")
		;;
	reader | cg) ROWA=${X[6]} ROWC=("${X[10]}" "${X[0]}" "${X[4]}" "${X[8]}") ;;
	user | vhost) ROWA="" ROWC=("${Y_ARG[$1]}" "${X[1]}") ;;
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
	case ${Y_KIND[$GI]} in more | err) ;; *) PRIM=view ;; esac
}

det_none() {
	if ((! LOADED)); then
		det_head "queues"
		DL+=("${TX}Looking for brokers…${R}")
	elif [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}" "")
		DL+=("${TX}Another word, or${R} ${B}Esc${R}${TX} to clear the search.${R}")
	elif ((CNT[0])); then
		DL+=("${DI}nothing here${R}" "")
		dl_wrap "$TX" "The brokers answered, and there is nothing of this kind in them. The first sheet says which could not be read."
	else
		det_head "no broker found"
		[[ -z $F_docker ]] || dl_wrap "$RE" "The containers could not be read: $F_docker"
		dl_wrap "$TX" "RabbitMQ, Kafka, NATS and Redis are looked for in docker ps and on their usual ports of this machine (5672, 9092, 4222, 6379)."
		DL+=("")
		[[ -n ${QUEUES_CONTAINERS:-} ]] && dl_wrap "$YE" "QUEUES_CONTAINERS is set: $QUEUES_CONTAINERS"
		[[ ${QUEUES_HOST:-1} == 0 ]] && dl_wrap "$YE" "QUEUES_HOST is 0: this machine itself is not looked at."
		have docker || dl_wrap "$DI" "docker is not installed here (https://docs.docker.com/engine/install/)."
		dl_wrap "$DI" "Kafka elsewhere: QUEUES_KAFKA=host:9092. NATS elsewhere: NATS_URL or NATS_CONTEXT."
	fi
}

build_details() { # [visible rows]
	local i k c v s
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_none
		return
	fi
	i=$GI k=${Y_KIND[$GI]} c=${Y_CODE[$GI]} v=${Y_VAL[$GI]}
	xsplit "${Y_X[$i]}"
	det_head "${Y_KEY[$i]}"
	if [[ -n ${Y_NOTE[$i]} ]]; then
		if [[ $c == [yr] ]]; then dl_wrap "$YE" "${Y_NOTE[$i]}"; else dl_wrap "$TX" "${Y_NOTE[$i]}"; fi
	fi
	case $k in
	broker)
		det_state "$c" "$v"
		det_field kind "${X[0]}"
		det_field version "${X[5]}"
		det_field where "${X[8]}"
		[[ -n ${X[2]} ]] && det_long address "${X[2]}" 2
		det_field queues "${X[6]}"
		[[ ${X[0]} == rabbitmq ]] || det_field groups "${X[7]}"
		case $v in
		"login refused") login_hint "${X[0]}" && dl_wrap "$TX" "$LH_" ;;
		"no program") case ${X[0]} in
			nats) dl_wrap "$DI" "The NATS image has no client. Install nats here (https://github.com/nats-io/natscli) and publish port 4222, or run a natsio/nats-box container in the same network." ;;
			redis) dl_wrap "$DI" "Install redis-cli (package redis-tools or redis)." ;;
			kafka) dl_wrap "$DI" "The tools come with Kafka (https://kafka.apache.org/downloads); KAFKA_HOME names its folder." ;;
			rabbitmq) dl_wrap "$DI" "It comes with the server (https://www.rabbitmq.com/docs/download)." ;;
			esac ;;
		esac
		cta_mark
		dl_cta "$c" "$v" view
		dl_keys "i|new queue" "r|refresh"
		;;
	queue)
		det_field broker "${Y_ARG[$i]}"
		det_field type "${X[5]}"
		[[ -n ${X[0]} ]] && { if [[ ${X[5]} == stream && ${X[0]} =~ ^[0-9]+$ ]]; then det_field database " ${X[0]}"; else det_field vhost " ${X[0]}"; fi; }
		det_field messages "$v"
		[[ -n ${X[10]}${X[11]} ]] && det_field "" "${X[10]:-?} ready, ${X[11]:-?} not acknowledged"
		size_to "${X[9]}"
		[[ -n $SZ ]] && det_field size "$SZ"
		rate_text "${X[1]}" "${X[3]}"
		det_field in "$RT_"
		rate_text "${X[2]}" "${X[4]}"
		det_field out "$RT_"
		det_field readers "${X[6]:-?}"
		[[ -n ${X[7]} ]] && det_field parts "${X[7]}, ${X[8]} under-replicated"
		[[ -n ${X[12]} ]] && det_long "about" "${X[12]}"
		[[ -n ${X[15]:-} ]] && det_field ids "${X[15]}"
		if [[ ${X[13]} == 1 ]]; then dl_wrap "$YE" "Its name holds signs that cannot be shown, so this tool only looks at it."; fi
		if [[ ${X[14]:-} == 1 ]]; then dl_wrap "$DI" "It belongs to the broker itself and is not changed here."; fi
		cta_mark
		dl_cta "$c" "$v messages" view
		dl_keys "D|peek" "c|purge" "d|delete" "i|new" "y|copy name"
		;;
	cg | reader)
		det_field broker "${Y_ARG[$i]}"
		det_field reads "${X[0]:-nothing yet}"
		[[ -n ${X[11]:-} ]] && det_field in " ${X[11]}"
		det_field state "${X[10]}"
		if [[ $k == cg ]]; then
			det_field lag "$v"
			[[ -n ${X[8]} ]] && det_field pending "${X[8]} taken, not acknowledged"
			det_field members "${X[6]:-?}"
			rate_text "${X[2]}" "${X[4]}"
			det_field reading "$RT_"
			if [[ ${X[7]} == *": at "* ]]; then
				det_sub partitions
				det_list "" "${X[7]}" ";"
			elif [[ -n ${X[7]} ]]; then dl_wrap "$MU" "${X[7]}"; fi
		else
			det_field prefetch "${X[12]:-}"
			if [[ ${X[13]:-} == 1 ]]; then det_field ack "by hand"; else det_field ack "automatic"; fi
		fi
		cta_mark
		dl_cta "$c" "${X[10]:-$v}" view
		[[ ${X[5]} == group && ${X[10]} != *consumers ]] && dl_keys "x|reset its offsets"
		dl_keys "y|copy name"
		;;
	user | vhost)
		det_field kind "$k"
		det_field broker "${Y_ARG[$i]}"
		if [[ $k == user ]]; then det_field tags "${X[1]:-none}"; else det_field about "${X[1]}"; fi
		cta_mark
		dl_cta "$c" "$k" "what it may do"
		;;
	err)
		dl_wrap "$TX" "This could not be read, so the list is not complete. It is not the same as \"there are none\"."
		cta_mark
		dl_keys "r|ask again"
		;;
	*) dl_wrap "$DI" "--list shows everything." ;;
	esac
	det_trim "${1:-0}"
}

login_hint() { # kind -> LH_
	case $1 in
	rabbitmq) LH_="rabbitmqctl wants root, or the user the server runs as." ;;
	kafka) LH_="Put the login into a client.properties file and name it in QUEUES_KAFKA_CONFIG (for a container: its path in there)." ;;
	nats) LH_="Set NATS_USER and NATS_PASSWORD, NATS_TOKEN or NATS_CREDS before you start the tool." ;;
	*) LH_="Set REDISCLI_AUTH before you start the tool." ;;
	esac
}

rate_text() { # counter rate -> RT_
	if [[ -n $2 ]]; then RT_="$2 a second"; elif [[ -n $1 ]]; then RT_="not known yet (needs two readings)"; else RT_="not known"; fi
}

sheet_keys() {
	case $SHEET in
	0) KK=("v|view" "i|new queue") ;;
	1) KK=("v|view" "D|peek" "i|new" "c|purge" "d|delete") ;;
	2) KK=("v|view" "x|reset offsets") ;;
	*) KK=("v|view") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} bad  ${R}${DI}○ empty${R}"
	ST_P="  ● fine  ● attention  ● bad  ○ empty"
}

sheet_counts() {
	local k bad=0
	for k in ${F_DC[@]+"${F_DC[@]}"}; do [[ $k == [ry] ]] && bad=$((bad + 1)); done
	CNP="$((COUNT - NHEAD)) shown  ·  $bad to look at"
}

header_right2() { # cols -> H2 / H2P
	H2P="${CNT[0]} brokers"
	((CNT[0] == 1)) && H2P="1 broker"
	((LOADED)) || H2P="…"
	if [[ -n $F_docker ]]; then
		H2P="docker not read"
		H2="${RE}$H2P${R}"
	else H2="${TX}$H2P${R}"; fi
}

empty_msg() {
	if ((! LOADED)); then EMSG="looking for brokers…"; elif [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; elif ((CNT[0])); then EMSG="nothing here"; else EMSG="no broker found"; fi
}

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	local -a c
	case $1 in
	bk | kf_reset | rd_do) c=("${@:2}") ;;
	kf_purge) c=("${2}kafka-delete-records$BS" --bootstrap-server "$BB" --offset-json-file "all partitions of $3, up to the end") ;;
	rq_make) c=(PUT "http://127.0.0.1:15672/api/queues/$2" "$3") ;;
	*) c=("$@") ;;
	esac
	case $1 in bk | kf_reset | rd_do | kf_purge) [[ -n $BC ]] && c=(docker exec "$BC" "${c[@]}") ;; esac
	SHOWN=""
	for w in "${c[@]}"; do
		case $w in "" | *[[:space:]\"\'\$\>\<\|\;\&\*\(\\]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;; *) SHOWN+="$w " ;; esac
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}v${R}      everything about it"
		"${B}/${R}              search this sheet ${DI}·${R} ${B}r${R} refresh"
		""
		"${B}D${R}              peek at messages; none is taken"
		"${B}i${R}              new queue, topic or stream"
		"${B}c${R} ${DI}/${R} ${B}d${R}          purge / delete (name typed)"
		"${B}x${R}              reset the offsets of a Kafka group"
		"${B}y${R}              copy the name"
		""
		"${A}rates${R}          need two readings; ${B}r${R} takes one more"
		"${A}logins${R}         come from the programs' own variables"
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
bk_load() { # broker id -> BI BK BC BB BD BS BSV BA BST ; 1 = not known
	local i
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == broker && ${Y_KEY[$i]} == "$1" ]] || continue
		xsplit "${Y_X[$i]}"
		BI=$1 BK=${X[0]} BC=${X[1]} BB=${X[2]} BD=${X[3]} BS=${X[4]} BSV=${X[9]} BA=${X[10]:-} BST=${Y_VAL[$i]}
		return 0
	done
	return 1
}

pick_row() { # key, " kinds ", what it does, 1 = to change it : -> RI RK RN RB RT (topic) RS (space) RTY, B*
	sel_gi && [[ $2 == *" ${Y_KIND[$GI]} "* ]] || {
		not_here "$1" "$3"
		return 1
	}
	RI=$GI RK=${Y_KIND[$GI]} RN=${Y_KEY[$GI]} RB=${Y_ARG[$GI]} RT="" RS=""
	bk_load "$RB" || {
		toast "its broker is not known any more: press r" "$YE"
		return 1
	}
	xsplit "${Y_X[$RI]}"
	RTY=${X[5]:-}
	case $RK in
	queue)
		RS=${X[0]}
		if [[ ${X[13]} == 1 ]]; then
			toast "a name this tool does not pass on" "$YE"
			return 1
		elif (($4)) && [[ ${X[14]:-} == 1 || $RN == amq.* || $RN == __* && $BK == kafka ]]; then
			toast "$RN belongs to the broker itself: it is not changed here" "$YE"
			return 1
		fi
		;;
	cg) RT=${X[0]} RS=${X[11]:-} && [[ ${X[9]} != 1 ]] || {
		toast "a name this tool does not pass on" "$YE"
		return 1
	} ;;
	user | vhost) [[ ${X[2]} != 1 ]] || {
		toast "a name this tool does not pass on" "$YE"
		return 1
	} ;;
	esac
	return 0
}

act_busy() { # text : in the dock of an action screen
	((ACT_ON)) && act_status "$1"
	return 0
}

say_target() {
	local w=""
	case $BK in rabbitmq) w=" in the vhost $RS" ;; redis) w=" in database $RS" ;; esac
	[[ -n $RT ]] && w=" on ${RT}$w"
	[[ $RK == broker ]] && w=""
	printf '  %s%s%s%s\n  of the %s broker %s%s%s\n\n' "$B" "$RN" "$R" "$w" "$BK" "$A$B" "$RB" "$R"
}

# The broker is read again and the same row looked up in the answer.
fresh() { # [1 = an action from the command line has just read it] -> FV (value), FX (fields) ; 1 = WHY_NOT
	local o l k n b v x why="" found=0
	if ((${1:-0} && CLI_ON)); then
		FV=${Y_VAL[$RI]}
		xsplit "${Y_X[$RI]}"
		FX=("${X[@]}")
		return 0
	fi
	WHY_NOT="nothing was changed: it could not be read again"
	FV="" FX=()
	bg_dir || return 1
	act_busy "reading it once more…"
	o=$(ONLY=$RB ONLY_V=$RS && scan_job 0)
	[[ $o == *'F|end|1' ]] || return 1
	while IFS= read -r l; do
		case $l in
		"Y|"[0-9]"|$RK|$RN|$RB|"*) ;;
		"Y|"[0-9]"|err|"* | "Y|0|broker|"*"|r|"*)
			act_mask "${l##*|}"
			why=$ACT_AM
			continue
			;;
		*) continue ;;
		esac
		IFS='|' read -r _ _ k n b v _ x _ <<<"$l"
		xsplit "$x"
		if [[ $k == queue ]]; then [[ ${X[0]} == "$RS" && ${X[5]} == "$RTY" ]] || continue; else [[ ${X[0]} == "$RT" && ${X[11]:-} == "$RS" ]] || continue; fi
		FV=$v FX=("${X[@]}") found=1
		break
	done <<<"$o"
	((found)) && [[ $FV != "?" ]] && return 0
	[[ -z $why ]] || printf '  %s%s%s\n' "$RE" "$why" "$R"
	[[ -n $why || -n $FV ]] || WHY_NOT="nothing was changed: it is not there any more"
	return 1
}

kf_opts() { # -> KO, the address and the login file (when it can be read there)
	KO=(--bootstrap-server "$BB")
	# shellcheck disable=SC2016
	[[ -z ${QUEUES_KAFKA_CONFIG:-} ]] || ! bk_sh '[ -r "$1" ]' "$QUEUES_KAFKA_CONFIG" </dev/null || KO+=(--command-config "$QUEUES_KAFKA_CONFIG")
}
rd_opts() { # -> KO
	KO=(-n "${RS:-0}")
	[[ -z $BB ]] || KO=(-h "$BB" "${KO[@]}")
}
nt_opts() { # -> KO
	KO=()
	[[ -z $BB ]] || KO=("--server=$BB" --no-context)
}

# These programs end with 0 even when they say that it did not work.
kf_reset() { # program arguments...
	local o rc=0
	o=$(ut_tmo 60 bk "$@" 2>&1 </dev/null) || rc=$?
	printf '%s\n' "$o"
	((rc)) && return "$rc"
	[[ $o != *Error:* && $o == *" ${RT} "* ]]
}
kf_purge() { # folder topic partitions
	local i o rc=0 j="" opt
	opt=("${KO[@]}")
	for ((i = 0; i < $3; i++)); do j+="${j:+,}{\"topic\":\"$2\",\"partition\":$i,\"offset\":-1}"; done
	o=$(printf '{"partitions":[%s],"version":1}' "$j" | ut_tmo 60 bk "${1}kafka-delete-records$BS" "${opt[@]}" --offset-json-file /dev/stdin 2>&1) || rc=$?
	printf '%s\n' "$o"
	((rc)) && return "$rc"
	[[ $o != *error:* && $o == *low_watermark* ]]
}
rd_do() { # program arguments... ; "redis-cli -e" came with Redis 7 only
	local o rc=0
	o=$(ut_tmo 60 bk "$@" 2>&1 </dev/null) || rc=$?
	printf '%s\n' "$o"
	((rc)) && return "$rc"
	[[ -n $o && $o != *"(error)"* ]]
}
rq_make() { # encoded-vhost/encoded-name body
	if ! bk_http PUT "/api/queues/$1" "$2"; then
		echo "the management API does not answer"
		return 1
	fi
	case $HC in
	201) echo "created" ;;
	204) echo "it was there already, with the same settings" ;;
	*)
		printf 'the API said %s: %s\n' "$HC" "${HB:0:300}"
		return 1
		;;
	esac
}

# --- Changes ------------------------------------------------------------------
do_drop() { # purge|delete
	local w=$1 a="" key=d was np rd
	[[ $w == purge ]] && key=c
	pick_row "$key" " queue " "it ${w}s a queue, a topic or a stream" 1 || return
	np=${X[7]}
	if [[ $w == purge ]]; then
		if [[ $BK:$RTY == rabbitmq:stream ]]; then
			toast "a RabbitMQ stream cannot be purged: it drops old messages by its own limits" "$YE"
			return
		elif [[ $RTY == compacted ]]; then
			toast "Kafka does not delete the records of a compacted topic" "$YE"
			return
		fi
	fi
	term_open "$w $RN"
	say_target
	if ! fresh 1; then
		term_close "$WHY_NOT" "$YE"
		return
	fi
	was=$FV np=${FX[7]}
	printf '  It holds %s%s messages%s now' "$B" "$FV" "$R"
	[[ ${FX[11]} =~ ^[1-9][0-9]*$ ]] && printf ', %s of them are with a consumer' "${FX[11]}"
	printf '.\n'
	rd=${FX[6]}
	if [[ $rd =~ ^[1-9][0-9]*$ ]]; then
		case $BK in kafka | redis) printf '  %s%s consumer groups know it.%s\n' "$YE" "${FX[6]}" "$R" ;; *) printf '  %s%s consumers read from it.%s\n' "$YE" "${FX[6]}" "$R" ;; esac
	fi
	[[ $RTY == key-value || $RTY == "object store" ]] && printf '  %sIt is the %s bucket %s: what is in it is data, not a queue.%s\n' "$RE" "$RTY" "${RN#*_}" "$R"
	if [[ $w == purge ]]; then
		case $BK in
		rabbitmq) printf '  Messages that a consumer has taken and not acknowledged stay.\n' ;;
		redis) printf '  The consumer groups stay; entries they have not acknowledged are gone for them too.\n' ;;
		esac
		printf '  %sAll messages in it are lost.%s\n\n' "$RE" "$R"
	else
		case $BK in
		rabbitmq) printf '  Its bindings go with it, and its consumers are told that it ended.\n' ;;
		kafka) printf '  A program that still writes to it may create it again, where the broker allows that.\n' ;;
		*) printf '  Its consumers go with it.\n' ;;
		esac
		printf '  %sIt and all messages in it are deleted for good.%s\n\n' "$RE" "$R"
	fi
	if [[ $GATE == ro ]]; then
		gate "$w $RN"
		term_close ""
		return
	fi
	ask_name a "  Type $RN to $w it: " "$RN"
	if [[ $a != "$RN" ]] || ! prod_typed; then
		term_close "nothing was changed" "$YE"
		return
	fi
	if ! fresh; then
		term_close "$WHY_NOT" "$YE"
		return
	fi
	if [[ ${FX[6]} != "$rd" ]]; then
		cli_done 1
		term_close "nothing was changed: it had ${rd:-?} readers, now it has ${FX[6]:-?}" "$YE"
		return
	fi
	[[ $FV == "$was" ]] || printf '  It holds %s messages now.\n' "$FV"
	case $BK:$w in
	rabbitmq:purge) run_shown bk rabbitmqctl purge_queue "$RN" -p "$RS" ;;
	rabbitmq:delete) run_shown bk rabbitmqctl delete_queue "$RN" -p "$RS" ;;
	kafka:purge)
		kf_opts
		run_shown kf_purge "$BD" "$RN" "$np"
		;;
	kafka:delete) # --topic is a pattern there: a.b would also delete aXb
		kf_opts
		run_shown bk "${BD}kafka-topics$BS" "${KO[@]}" --delete --topic "${RN//./\\.}"
		;;
	nats:purge)
		nt_opts
		run_shown bk nats ${KO[@]+"${KO[@]}"} stream purge "$RN" --force
		;;
	nats:delete)
		nt_opts
		run_shown bk nats ${KO[@]+"${KO[@]}"} stream rm "$RN" --force
		;;
	redis:purge)
		rd_opts
		run_shown rd_do "$BD" "${KO[@]}" --no-raw XTRIM "$RN" MAXLEN 0
		;;
	redis:delete)
		rd_opts
		run_shown rd_do "$BD" "${KO[@]}" --no-raw DEL "$RN"
		;;
	esac
	if ((RC)); then term_close "$RN: the $w failed" "$RE"; elif [[ $w == purge ]]; then term_close "$RN is empty" "$GR"; else term_close "$RN is deleted" "$GR"; fi
}

new_ok() { # form check, and for the command line : name opt -> WHY_NOT ; 1 = no
	WHY_NOT=""
	case $BK in
	rabbitmq) [[ $name != amq.* && $name != -* && $name != *[[:cntrl:]\|\\]* && ${#name} -gt 0 && ${#name} -le 200 ]] || WHY_NOT="a name of up to 200 signs, without | and \\, and not amq.*" ;;
	kafka) [[ $name =~ ^[a-zA-Z0-9_.][a-zA-Z0-9._-]{0,248}$ && $name != . && $name != .. && $name != __* ]] || WHY_NOT="letters, digits, dot, dash and _, and not __*" ;;
	nats) [[ $name =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]{0,31}$ ]] || WHY_NOT="up to 32 letters, digits, dashes and _" ;;
	*) [[ $name != -* && $name != *[[:cntrl:]\|\\]* && ${#name} -gt 0 && ${#name} -le 200 ]] || WHY_NOT="a name of up to 200 signs, without | and \\" ;;
	esac
	[[ -z $WHY_NOT ]] || {
		form_bad name "$WHY_NOT"
		return 1
	}
	case $BK in
	rabbitmq) [[ -n $opt && $opt != *[[:cntrl:]]* ]] || WHY_NOT="a vhost, / is the first one" ;;
	kafka) [[ -z $opt || $opt =~ ^[1-9][0-9]{0,3}$ ]] || WHY_NOT="a number of partitions, or nothing for the broker's own" ;;
	nats) [[ $opt =~ ^[^-[:space:],][^[:space:],]*$ ]] || WHY_NOT="a subject like orders.> without spaces" ;;
	*) [[ $opt != -* && $opt != *[[:cntrl:]\|\\]* && -n $opt ]] || WHY_NOT="a name for its first consumer group" ;;
	esac
	[[ -z $WHY_NOT ]] && return 0
	form_bad opt "$WHY_NOT"
	return 1
}

do_new() { # [name [option]] ; the broker of the selected row
	local name=${1:-} opt=${2:-} ty="" v q
	if ! sel_gi || ! bk_load "${Y_ARG[$GI]}"; then
		not_here i "it makes a queue, on the broker of the selected row"
		return
	fi
	RB=$BI RK=queue RT="" RTY="" RS=""
	case $BST in up | partial | alarm) ;; *)
		toast "$RB: $BST" "$YE"
		return
		;;
	esac
	if [[ $BK == rabbitmq && $BA != 200 ]]; then
		toast "rabbitmqctl cannot make a queue, and the management API is not open to this tool" "$YE"
		return
	fi
	if [[ -z $opt ]]; then case $BK in rabbitmq) opt=/ ;; nats) opt=$name ;; redis) opt=workers ;; esac fi
	if ((CLI_ON)); then
		new_ok || {
			cli_bad "$WHY_NOT"
			return
		}
		term_open "New queue on $RB"
	else
		term_open "New on $RB"
		form_new
		form_add name name text "$name"
		case $BK in
		rabbitmq)
			form_add opt vhost text "$opt"
			form_add ty type pick "vhost's own" "quorum is kept on several nodes" "vhost's own|classic|quorum|stream"
			;;
		kafka) form_add opt partitions text "" "empty: as the broker is set" ;;
		nats)
			form_add opt subjects text "orders.>" "what is published there is kept"
			form_add ty keeps pick limits "work: until one consumer has acknowledged it" "limits|work"
			;;
		*) form_add opt group text workers "a stream without entries needs a group" ;;
		esac
		form_run Create new_ok || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
	fi
	RN=$name
	case $BK in rabbitmq) RS=$opt ;; redis) RS=0 ;; esac
	say_target
	for v in ${Y_KEY[@]+"${!Y_KEY[@]}"}; do
		[[ ${Y_KIND[$v]} == queue && ${Y_KEY[$v]} == "$name" && ${Y_ARG[$v]} == "$RB" ]] || continue
		xsplit "${Y_X[$v]}"
		[[ $BK == rabbitmq && ${X[0]} != "$RS" || $BK == redis && ${X[0]} != 0 ]] && continue
		cli_same "$name is there already"
		term_close "$name is there already" "$YE"
		return
	done
	if ! confirm_yes "  Create $name? [y/N] "; then
		term_close "nothing was made" "$YE"
		return
	fi
	case $BK in
	rabbitmq)
		url_to v "$RS"
		url_to q "$name"
		case $ty in classic | quorum | stream) ty=",\"arguments\":{\"x-queue-type\":\"$ty\"}" ;; *) ty="" ;; esac
		run_shown rq_make "$v/$q" "{\"durable\":true$ty}"
		;;
	kafka)
		kf_opts
		run_shown bk "${BD}kafka-topics$BS" "${KO[@]}" --create --topic "$name" ${opt:+--partitions "$opt"}
		;;
	nats)
		nt_opts
		run_shown bk nats ${KO[@]+"${KO[@]}"} stream add "$name" "--subjects=$opt" "--retention=${ty:-limits}" --storage=file --defaults
		;;
	*)
		rd_opts
		run_shown rd_do "$BD" "${KO[@]}" --no-raw XGROUP CREATE "$name" "$opt" '$' MKSTREAM
		;;
	esac
	if ((RC)); then term_close "$name was not made" "$RE"; else term_close "$name is there" "$GR"; fi
}

to_ok() { # form check : to val
	case $to in
	"an offset") [[ $val =~ ^(0|[1-9][0-9]{0,17})$ ]] || {
		form_bad val "a number"
		return 1
	} ;;
	"a time") [[ $val =~ ^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$ ]] || {
		form_bad val "like 2026-12-31T18:00:00 (UTC)"
		return 1
	} ;;
	esac
}
to_live() { case $to in "the first"* | "the end"*) form_off val 1 ;; *) form_off val 0 ;; esac; }

inactive() { # by what was read just now ; 1 = said why not
	[[ ${FX[10]} == Empty && ${FX[6]} == 0 ]] && return 0
	printf '  %sThe group is %s and has %s members. Stop its programs first.%s\n' "$RE" "${FX[10]:-?}" "${FX[6]:-?}" "$R"
	WHY_NOT="not reset: the group is in use"
	return 1
}

do_reset() { # [earliest|latest|OFFSET|TIME]
	local to="" val="" a="" t=${1:-}
	local -a how=()
	pick_row x " cg " "it sets a Kafka group to another offset" 1 || return
	if [[ $BK != kafka || -z $RT ]]; then
		toast "only the offsets of a Kafka group are reset here" "$YE"
		return
	elif [[ $RT == __* ]]; then
		toast "$RT belongs to the broker itself: it is not changed here" "$YE"
		return
	fi
	if ((CLI_ON)); then
		case $t in
		earliest | latest) how=("--to-$t") ;;
		[0-9]*T*) to="a time" val=$t ;;
		*) to="an offset" val=$t ;;
		esac
		to_ok || {
			cli_bad "TO is earliest, latest, an offset, or a time like 2026-12-31T18:00:00 (UTC)"
			return
		}
	fi
	term_open "Reset $RN"
	say_target
	if ! fresh 1 || ! inactive; then
		cli_done 1
		term_close "$WHY_NOT" "$YE"
		return
	fi
	if ((! CLI_ON)); then
		form_new
		form_add to "start at" pick "" "" "the first message|the end, skipping all|an offset|a time"
		form_add val "which one" text "" "an offset, or 2026-12-31T18:00:00 (UTC)"
		form_run Plan to_ok to_live || {
			TERM_NOWAIT=1
			term_close ""
			return
		}
	fi
	printf '  %s is %s messages behind on %s now.\n\n' "$RN" "$FV" "$RT"
	case $to in
	"the first"*) how=(--to-earliest) ;;
	"the end"*) how=(--to-latest) ;;
	"an offset") how=(--to-offset "$val") ;;
	"a time") how=(--to-datetime "$val.000") ;;
	esac
	kf_opts
	how=("${BD}kafka-consumer-groups$BS" "${KO[@]}" --reset-offsets --group "$RN" --topic "$RT" "${how[@]}")
	printf '  The plan; nothing is changed yet:\n\n'
	run_read kf_reset "${how[@]}" --dry-run
	if ((RC)); then
		cli_done 1
		term_close "not reset: Kafka refused the plan" "$RE"
		return
	fi
	printf '  Its programs read from there when they start again: messages come twice, or are skipped.\n\n'
	if ! confirm_yes "  Set the offsets of $RN on $RT as planned? [y/N] "; then
		term_close "nothing was changed" "$YE"
		return
	fi
	ask_name a "  Once more, type $RN to do it: " "$RN"
	if [[ $a != "$RN" ]]; then
		term_close "nothing was changed" "$YE"
		return
	fi
	if ! fresh || ! inactive; then
		cli_done 1
		term_close "$WHY_NOT" "$YE"
		return
	fi
	run_shown kf_reset "${how[@]}" --execute
	if ((RC)); then term_close "$RN was not reset" "$RE"; else term_close "$RN starts there next time" "$GR"; fi
}

# --- Looking ----------------------------------------------------------------------
# Messages are somebody else's bytes: control characters go, a long one is cut.
AWK_PEEK='
function show(s,   i, n, a) { # lines of a message, indented, so that none can pass as a heading
	s = utf(s); gsub(/\r/, "", s); gsub(/\t/, " ", s); cutt = length(s) > 4000; s = substr(s, 1, 4000)
	n = split(s, a, "\n")
	for (i = 1; i <= n; i++) print "    " clean2(a[i])
	if (cutt) print "    (cut here)"
	print ""
}
function clean2(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\302[\200-\237]/, "?", s); return s }
function head(t) { print "  " clean2(utf(t)) }
function text(s) { # the inside of a JSON string, with its line breaks
	gsub(/\\\\/, "\001", s); gsub(/\\n/, "\n", s); gsub(/\\t/, " ", s); gsub(/\\r/, "", s); gsub(/\\"/, "\"", s); gsub(/\\\//, "/", s)
	gsub(/\\u003[cC]/, "<", s); gsub(/\\u003[eE]/, ">", s); gsub(/\\u0026/, "\\&", s); gsub(/\\(u....|[bf])/, "?", s); gsub(/\001/, "\\", s)
	return s
}
function b64(s, max,   o, i, n, v, c, k, t) {
	o = ""; n = length(s); if (n > max) n = max
	for (i = 1; i + 3 <= n; i += 4) {
		v = 0; k = 3
		for (c = 0; c < 4; c++) { t = substr(s, i + c, 1); if (t == "=") { k--; t = "A" } v = v * 64 + index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", t) - 1 }
		o = o ch(int(v / 65536)) (k > 1 ? ch(int(v / 256) % 256) : "") (k > 2 ? ch(v % 256) : "")
	}
	return o
}
function ch(n) { return n ? sprintf("%c", n) : "\001" }
'
AWK_PRABBIT='
{ t = $0; sub(/\t.*/, "", t); v = substr($0, length(t) + 2); i = t; sub(/\..*/, "", i); t = substr(t, length(i) + 2); if (i != last) { if (last != "") one(); last = i } J[t] = v }
function one() {
	n++; head(n ". key " text(J["routing_key"]) ", exchange " (J["exchange"] == "" ? "(default)" : text(J["exchange"])) ", " J["payload_bytes"] " bytes" (J["redelivered"] == "true" ? ", delivered before" : ""))
	if (J["payload_encoding"] == "base64") show(b64(J["payload"], 5400)); else show(text(J["payload"]))
	split("", J)
}
END { if (last != "") one(); else print "  It has no message that is ready." }'
AWK_PNATS='
{ t = $0; sub(/\t.*/, "", t); v = substr($0, length(t) + 2) }
t == "type" { if (J["seq"] != "") one(); next }
t ~ /^message\./ { J[substr(t, 9)] = v }
function one() { n++; head("#" J["seq"] "  " text(J["subject"]) "  " J["time"]); show(b64(J["data"], 5400)); split("", J) }
END { if (J["seq"] != "") one(); if (!n) print "  It has no message." }'
AWK_PKAFKA='
$0 == M { one(); m = ""; has = 0; next }
index($0, M " empty") == 1 { print "  This partition has no message."; n = 1; next }
{ m = m (has ? "\n" : "") substr($0, 1, 5000); has = 1; if (length(m) > 20000) m = substr(m, 1, 20000) }
function one(   a, k) {
	if (split(m, a, "\t") < 4 || a[1] !~ /Time/) return
	k = length(a[1]) + length(a[2]) + 3; n++; t = a[1]; sub(/^[A-Za-z]*:/, "", t)
	head(a[2] "  " (t ~ /^[0-9]+$/ ? when(t) : t) "  key " (length(a[3]) > 200 ? substr(a[3], 1, 200) "…" : a[3])); show(substr(m, k + length(a[3]) + 1))
}
function when(ms,   d, s, e, o, y, p, k) { # milliseconds since 1970 -> UTC
	s = int(ms / 1000); d = int(s / 86400); s -= d * 86400; d += 719468; e = int(d / 146097); o = d - e * 146097
	y = int((o - int(o / 1460) + int(o / 36524) - int(o / 146096)) / 365); k = o - (365 * y + int(y / 4) - int(y / 100)); p = int((5 * k + 2) / 153)
	d = k - int((153 * p + 2) / 5) + 1; p = p < 10 ? p + 3 : p - 9; y = y + e * 400 + (p < 3)
	return sprintf("%04d-%02d-%02d %02d:%02d:%02d UTC", y, p, d, int(s / 3600), int(s / 60) % 60, s % 60)
}
END { if (!n) { print "  No message came."; if (m != "") show(m) } }'
SH_NPEEK=$SH_ENV'
U=$1 s=$2 o=$3 z=$4 c=$5
T=
command -v timeout >/dev/null 2>&1 && T="timeout 15"
while [ "$c" -gt 0 ] && [ "$o" -le "$z" ]; do
	a=$($T nats ${U:+"--server=$U" --no-context} request --raw "\$JS.API.STREAM.MSG.GET.$s" "{\"seq\":$o,\"next_by_subj\":\">\"}" 2>&1 </dev/null | head -c 400000)
	q=$(printf "%s" "$a" | sed -n "s/.*\"seq\":\([0-9][0-9]*\).*/\1/p" | head -n 1)
	[ -n "$q" ] || break
	if [ ${#a} -ge 400000 ]; then printf "{\"type\":\"m\",\"message\":{\"seq\":%s,\"subject\":\"(over 300 KB, not shown)\"}}\n" "$q"; else printf "%s\n" "$a"; fi
	o=$((q + 1)) c=$((c - 1))
done'

peek_text() { # count partition newest|oldest : the messages, from the broker RB
	local v q m="@$RANDOM$RANDOM$RANDOM@" from
	case $BK in
	rabbitmq)
		url_to v "$RS"
		url_to q "$RN"
		if ! bk_http POST "/api/queues/$v/$q/get" "{\"count\":$1,\"ackmode\":\"ack_requeue_true\",\"encoding\":\"auto\",\"truncate\":4100}"; then
			echo "  The management API does not answer."
		elif [[ $HC != 200 ]]; then
			printf '  The API said %s: %s\n' "$HC" "${HB:0:300}"
		else printf '%s\n' "$HB" | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk "$AWK_LIBT$AWK_PEEK$AWK_PRABBIT"; fi
		;;
	kafka) ut_tmo 90 bk_sh "$SH_KPEEK" "$BB" "${QUEUES_KAFKA_CONFIG:-}" "$RN" "$2" "$1" "$3" "$m" 2>&1 </dev/null | head -c 8000000 | LC_ALL=C tr '\000' '?' | LC_ALL=C awk -v M="$m" "$AWK_LIBT$AWK_PEEK$AWK_PKAFKA" ;;
	nats)
		v=${FX[15]%%..*} q=${FX[15]##*..}
		[[ $v =~ ^[0-9]{1,18}$ && $q =~ ^[0-9]{1,18}$ ]] || v=1 q=0
		from=$v
		[[ $3 == newest ]] && ((q - $1 + 1 > v)) && from=$((q - $1 + 1))
		ut_tmo 90 bk_sh "$SH_NPEEK" "$BB" "$RN" "$from" "$q" "$1" 2>&1 </dev/null | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk "$AWK_LIBT$AWK_PEEK$AWK_PNATS"
		;;
	*)
		rd_opts
		v=(XREVRANGE "$RN" + -)
		[[ $3 == oldest ]] && v=(XRANGE "$RN" - +)
		ut_tmo 30 bk "$BD" "${KO[@]}" --no-raw "${v[@]}" COUNT "$1" 2>&1 </dev/null | head -c 8000000 | LC_ALL=C awk "$AWK_LIBT$AWK_PEEK"'{ print "  " clean2(utf(substr($0, 1, 4000))) (length($0) > 4000 ? " (cut here)" : "") }'
		;;
	esac
}
n_ok() {
	[[ $n =~ ^[1-9][0-9]?$|^100$ ]] || {
		form_bad n "a number from 1 to 100"
		return 1
	}
	[[ $BK != kafka || $p =~ ^(0|[1-9][0-9]{0,4})$ ]] && { [[ $BK != kafka ]] || ((p < np)); } && return 0
	form_bad p "a partition from 0 to $((np - 1))"
	return 1
}

do_peek() { # D
	local n=10 p=0 w=newest np=1
	pick_row D " queue " "it shows messages of a queue, and takes none" 0 || return
	np=${X[7]:-1}
	[[ $np =~ ^[1-9][0-9]{0,5}$ ]] || np=1
	if [[ $BK:$RTY == rabbitmq:stream ]]; then
		toast "RabbitMQ gives the messages of a stream to consumers only" "$YE"
		return
	elif [[ $BK == rabbitmq && $BA != 200 ]]; then
		toast "rabbitmqctl cannot read messages, and the management API is not open to this tool" "$YE"
		return
	fi
	term_open "Peek at $RN"
	form_new
	form_add n "how many" text 10 "up to 100"
	if [[ $BK != rabbitmq ]]; then
		form_add w which pick newest "" "newest|oldest"
	fi
	[[ $BK == kafka ]] && form_add p partition text 0 "0 to $((np - 1))"
	form_run Peek n_ok || {
		TERM_NOWAIT=1
		term_close ""
		return
	}
	xsplit "${Y_X[$RI]}"
	FX=("${X[@]}")
	if [[ $BK == rabbitmq ]]; then
		say_target
		printf '  RabbitMQ has no way to only look. The oldest messages are taken out and put back:\n'
		printf '  %safterwards they are marked as delivered before, and their order may have changed.\n  A queue with a delivery limit counts this as one try, and may drop a message for it.%s\n\n' "$YE" "$R"
		if ! { confirm_yes "  Take $n messages out and put them back? [y/N] " && gate "get $n messages of $RN and put them back"; }; then
			term_close "nothing was read" "$YE"
			return
		fi
		act_log 0 "get $n messages of $RN (vhost $RS) on $RB, and requeue them"
	fi
	act_busy "reading messages…"
	page peek_text "$n" "$p" "$w"
	term_close ""
}

mask_lines() { # stdin : no secrets, no control characters
	local l
	while IFS= read -r l || [[ -n $l ]]; do
		if [[ -z $l ]]; then
			printf '\n'
			continue
		fi
		act_mask "${l//$'\t'/  }"
		printf '  %s\n' "$ACT_AM"
	done
}
title() { printf '\n%s\n\n' "$1"; }
show_cmd() { ut_tmo 45 bk "$@" 2>&1 </dev/null | head -c 2000000; }
rq_json() { # the objects whose field $1 is the text $2, one "key  value" line per leaf
	LC_ALL=C awk -v K="$1" "$AWK_LIBT"'BEGIN { want = ENVIRON["QV_NAME"] } index($0, "\"" K "\":") { if (js($0, K) == want) { sub(/^,/, ""); print } }' | LC_ALL=C awk "$UT_FLAT_AWK"
}
desc_text() { # everything about RN
	case $BK:$RK in
	rabbitmq:broker) show_cmd rabbitmqctl -q cluster_status ;;
	rabbitmq:queue)
		show_cmd rabbitmqctl -q --formatter json list_queues -p "$RS" name type state messages messages_ready messages_unacknowledged consumers message_bytes durable auto_delete exclusive arguments policy effective_policy_definition members online leader memory | QV_NAME=$RN rq_json name
		title BINDINGS
		show_cmd rabbitmqctl -q --formatter json list_bindings -p "$RS" source_name destination_name destination_kind routing_key arguments | QV_NAME=$RN rq_json destination_name
		;;
	rabbitmq:reader)
		show_cmd rabbitmqctl -q --formatter json list_consumers -p "$RS" queue_name channel_pid consumer_tag ack_required prefetch_count active activity_status arguments | QV_NAME=$RN rq_json consumer_tag
		title "CHANNELS AND CONNECTIONS"
		show_cmd rabbitmqctl -q list_channels pid connection consumer_count messages_unacknowledged prefetch_count
		;;
	rabbitmq:user) show_cmd rabbitmqctl -q list_user_permissions "$RN" ;;
	rabbitmq:vhost) show_cmd rabbitmqctl -q list_permissions -p "$RN" ;;
	kafka:broker)
		kf_opts
		title "UNDER-REPLICATED PARTITIONS"
		show_cmd "${BD}kafka-topics$BS" "${KO[@]}" --describe --under-replicated-partitions
		title "PARTITIONS WITHOUT A LEADER"
		show_cmd "${BD}kafka-topics$BS" "${KO[@]}" --describe --unavailable-partitions
		;;
	kafka:queue)
		kf_opts
		show_cmd "${BD}kafka-topics$BS" "${KO[@]}" --describe --topic "${RN//./\\.}"
		;;
	kafka:cg)
		kf_opts
		show_cmd "${BD}kafka-consumer-groups$BS" "${KO[@]}" --describe --group "$RN"
		title MEMBERS
		show_cmd "${BD}kafka-consumer-groups$BS" "${KO[@]}" --describe --group "$RN" --members --verbose
		;;
	nats:broker)
		nt_opts
		show_cmd nats ${KO[@]+"${KO[@]}"} account info
		;;
	nats:queue)
		nt_opts
		show_cmd nats ${KO[@]+"${KO[@]}"} stream info "$RN"
		;;
	nats:cg)
		nt_opts
		show_cmd nats ${KO[@]+"${KO[@]}"} consumer info "$RT" "$RN"
		;;
	redis:broker)
		rd_opts
		show_cmd "$BD" "${KO[@]}" info | tr -d '\r'
		;;
	redis:queue)
		rd_opts
		show_cmd "$BD" "${KO[@]}" --no-raw XINFO STREAM "$RN" | sed '/^ *[0-9]*) "first-entry"/,$d' # messages follow
		title "CONSUMER GROUPS"
		show_cmd "$BD" "${KO[@]}" --no-raw XINFO GROUPS "$RN"
		;;
	redis:cg)
		rd_opts
		title CONSUMERS
		show_cmd "$BD" "${KO[@]}" --no-raw XINFO CONSUMERS "$RT" "$RN"
		title "TAKEN, NOT ACKNOWLEDGED"
		show_cmd "$BD" "${KO[@]}" --no-raw XPENDING "$RT" "$RN"
		;;
	redis:user) # without the hashes of the passwords
		rd_opts
		show_cmd "$BD" "${KO[@]}" ACL GETUSER "$RN" | LC_ALL=C sed 's/[0-9a-f]\{64\}/***/g'
		;;
	esac
}
do_view() { # v, Enter
	pick_row v " broker queue cg reader user vhost " "it shows everything about the selected row" 0 || return
	[[ $RK == reader ]] && RS=${X[11]}
	term_open "$RN"
	act_busy "reading…"
	page view_text
	term_close ""
}
view_text() { desc_text 2>&1 | mask_lines; }

# --- Keys -------------------------------------------------------------------------
activate() { # Enter / o / second click
	if ! sel_gi || [[ ${Y_KIND[$GI]} == err ]]; then start_scan "refreshed"; elif [[ ${Y_KIND[$GI]} == more ]]; then toast "${Y_NOTE[$GI]}" "$YE"; else do_view; fi
	return 0
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	WHY_NOT=""
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) || return 0
	case "$EV" in KEY:[vDicdx]) action_busy && return 0 ;; esac
	case "$EV" in
	KEY:v) do_view ;;
	KEY:D) do_peek ;;
	KEY:i) do_new ;;
	KEY:c) do_drop purge ;;
	KEY:d) do_drop delete ;;
	KEY:x) do_reset ;;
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
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} && -n ${_DK_LIB_LOADED:-} ]] && return 0
	printf 'queues: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

read_now() {
	[[ -n ${SUDO:-} ]] || pick_sudo
	bg_dir && take "$(scan_job 0)"
}

cli_find() { # kind name topic space : select the row ; 1 = said why not
	local i why=""
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == err ]] && why="${Y_KEY[$i]}: ${Y_NOTE[$i]}"
		[[ ${Y_KIND[$i]} == "$1" && ${Y_KEY[$i]} == "$2" ]] || continue
		xsplit "${Y_X[$i]}"
		if [[ $1 == queue ]]; then [[ ${X[0]} == "$4" ]] || continue; else [[ ${X[0]} == "$3" ]] || continue; fi
		SHEET=${Y_SH[$i]}
		build_list
		cli_sel "$i" && return 0
	done
	if [[ -n $why ]]; then
		printf 'queues: %s\n' "$why" >&2
		cli_done 1
	else cli_bad "no \"$2\"${4:+ in \"$4\"} on $BI (see --list)"; fi
	return 1
}

cli_verb() { # verb args… : (act_cli, lib/tui.sh)
	local v=$1 b=$2 n=$3 s=${4:-}
	WHY_NOT=""
	if ! ctr_ok "$b" && [[ ! $b =~ ^local:(rabbitmq|kafka|nats|redis)$ ]]; then
		cli_bad "\"$b\" is not the name of a broker (see --list)"
		return
	fi
	ONLY=$b
	if ! read_now; then
		printf 'queues: the answer was cut short\n' >&2
		cli_done 1
		return
	elif ! bk_load "$b"; then
		if [[ -n $F_docker ]]; then
			printf 'queues: docker: %s\n' "$F_docker" >&2
			cli_done 1
		else cli_bad "no broker named \"$b\" (see --list)"; fi
		return
	fi
	case $BST in up | partial | alarm) ;; *)
		printf 'queues: %s: %s\n' "$b" "$BST" >&2
		cli_done 1
		return
		;;
	esac
	case $v in
	create)
		SHEET=0
		build_list
		do_new "$n" "$s"
		;;
	purge | delete)
		[[ -n $s ]] || case $BK in rabbitmq) s=/ ;; redis) s=0 ;; esac
		cli_find queue "$n" "" "$s" || return
		do_drop "$v"
		;;
	reset)
		cli_find cg "$n" "$s" "" || return
		do_reset "$5"
		;;
	esac
	((CLI_RAN || CLI_REF)) || {
		cli_done 1 # a guard said no: its text is the toast
		TOASTC=${RE:-}
	}
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n lv t
	if [[ -z ${_CHECK_LIB_LOADED:-} ]] || ! need_libs --check; then return 3; fi
	ck_begin queues "$@" || return "$CK_RC"
	trap bg_cleanup EXIT
	if ! read_now; then
		ck_add unknown - "the answer was cut short"
		ck_end
		return
	fi
	[[ -z $F_docker ]] || ck_add unknown docker "the containers could not be read: $F_docker"
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		n=${Y_KEY[$i]} t=${Y_NOTE[$i]}
		case ${Y_CODE[$i]} in r) lv=crit ;; y) lv=warn ;; *) lv=ok ;; esac
		xsplit "${Y_X[$i]}"
		case ${Y_KIND[$i]} in
		broker)
			case ${Y_VAL[$i]} in
			up) ck_add ok "$n" "${t:-up}" ;;
			partial) ck_add unknown "$n" "$t" ;;
			alarm) ck_add crit "$n" "$t" ;;
			"no connection" | "no answer") ck_add crit "$n" "${Y_VAL[$i]}: $t" ;;
			*) ck_add unknown "$n" "${Y_VAL[$i]}: $t" ;;
			esac
			;;
		queue)
			[[ ${X[0]} == / || ${X[0]} == 0 && ${X[5]} == stream ]] || n=${X[0]:+${X[0]}/}$n
			[[ ${Y_VAL[$i]} == "?" ]] && [[ $lv != crit ]] && lv=unknown
			ck_add "$lv" "${Y_ARG[$i]}/$n" "${Y_VAL[$i]} messages${t:+, $t}"
			;;
		cg) ck_add "$lv" "${Y_ARG[$i]}/$n${X[0]:+/${X[0]}}" "lag ${Y_VAL[$i]}${t:+, $t}" ;;
		esac
	done
	ck_end
}

print_json() {
	local i n b v o c
	need_libs --json || return 1
	trap bg_cleanup EXIT
	read_now || {
		printf 'queues: the answer was cut short\n' >&2
		return 1
	}
	js_open queues
	js_val docker_error "$F_docker"
	for c in brokers queues consumers users not_read; do
		js_table "$c"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			case $c:${Y_KIND[$i]} in
			brokers:broker | queues:queue | consumers:cg | consumers:reader | users:user | users:vhost | not_read:err) ;;
			*) continue ;;
			esac
			n=${Y_KEY[$i]} b=${Y_ARG[$i]} v=${Y_VAL[$i]} o=${Y_NOTE[$i]}
			xsplit "${Y_X[$i]}"
			case $c in
			brokers) js_row name "$n" kind "${X[0]}" state "$v" version "${X[5]}" where "${X[8]}" address "${X[2]}" queues# "${X[6]}" groups# "${X[7]}" note "$o" ;;
			queues) js_row broker "$b" space "${X[0]}" name "$n" type "${X[5]}" messages# "$v" ready# "${X[10]}" unacked# "${X[11]}" readers# "${X[6]}" in_per_s# "${X[3]}" out_per_s# "${X[4]}" partitions# "${X[7]}" under_replicated# "${X[8]}" bytes# "${X[9]}" internal? "${X[14]}" note "$o" ;;
			consumers) js_row broker "$b" kind "${X[5]}" name "$n" reads "${X[0]}" space "${X[11]}" state "${X[10]}" lag# "$v" members# "${X[6]}" pending# "${X[8]}" note "$o" ;;
			users) js_row broker "$b" kind "${Y_KIND[$i]}" name "$n" tags "${X[1]}" note "$o" ;;
			not_read) js_row broker "$b" name "$n" state "$v" note "$o" ;;
			esac
		done
	done
	js_close
}

print_plain() {
	local i w l
	need_libs --list || return 1
	trap bg_cleanup EXIT
	read_now || {
		printf 'queues: the answer was cut short\n' >&2
		return 1
	}
	printf '\n  QUEUES %s\n' "$TOOLBOX_VERSION"
	[[ -z $F_docker ]] || printf '  the containers could not be read: %s\n' "$F_docker"
	[[ -n $F_docker ]] || ((CNT[0])) || printf '  no RabbitMQ, Kafka, NATS or Redis was found in docker ps or on this machine\n'
	for ((SHEET = 0; SHEET < SHEETS; SHEET++)); do
		printf '\n  %s (%s)\n' "${SHEET_FULL[$SHEET]}" "${CNT[$SHEET]}"
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$SHEET" ]] || continue
			if [[ ${Y_KIND[$i]} == group ]]; then
				printf '  -- %s\n' "${Y_KEY[$i]}"
				continue
			fi
			ROWC=()
			row_cols "$i"
			l=""
			for w in ${ROWC[@]+"${ROWC[@]}"}; do l+="  ${w:--}"; done
			[[ -n ${Y_NOTE[$i]} ]] && l+="  (${Y_NOTE[$i]})"
			printf '  %-36s %-12s %-4s%s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]:--}" "$ROWA" "$l"
		done
	done
	printf '\n  Run ./cli.sh queues in a terminal for the interactive UI.\n\n'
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
		printf '\n BROKER and the names are those of --list. OPTION is the vhost (RabbitMQ), the number\n'
		printf ' of partitions (Kafka), the subject (NATS) or the first group (Redis). TO is earliest,\n'
		printf ' latest, an offset or a time like 2026-12-31T18:00:00 (UTC).\n'
	fi
	return 0
}

main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'queues: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'queues: this tool needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="QUEUES"
	TUI_DWG="QUE-035"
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
		js=0
		for a in "$@"; do
			case $a in --json) js=1 ;; -l | --list) ;; *)
				printf 'queues: unknown option "%s" (see --help)\n' "$a" >&2
				exit 2
				;;
			esac
		done
		if ((js)); then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]] && need_libs "$1"; then
			act_cli queues "$@"
			exit $?
		fi
		printf 'queues: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
