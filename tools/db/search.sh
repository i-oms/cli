#!/usr/bin/env bash
# ============================================================================
#  Search engines for the Database Manager: Elasticsearch, OpenSearch,
#  Typesense and Meilisearch, spoken to over HTTP with curl.
#  Sourced by run.sh (this folder); defines functions and constants only.
#  Engines: elastic | opensearch | typesense | meili.  Prefix: sr_.
#  JSON is read with UT_FLAT_AWK (lib/util.sh); a lone copy of this folder
#  has no lib/, so its probe reports that instead of a version.
# ============================================================================

sr_is() { # engine : 0 for a search engine
	case $1 in elastic | opensearch | typesense | meili) return 0 ;; esac
	return 1
}

DB_FAMS="sql doc kv search pool" # the order of the groups on SERVERS
db_fam() { # engine -> FAM (one of DB_FAMS) and FAMU, its group heading
	case $1 in
	mongodb) FAM=doc FAMU=DOCUMENT ;;
	pgbouncer | proxysql) FAM=pool FAMU=POOLERS ;;
	redis) FAM=kv FAMU=KEY-VALUE ;;
	elastic | opensearch | typesense | meili) FAM=search FAMU=SEARCH ;;
	*) FAM=sql FAMU=RELATIONAL ;;
	esac
}

# Discovery: a container by its image -> SE (engine) and, for an image without
# curl (typesense), SP, the host port published for the engine's own port.
sr_img_eng() { # image ports -> SE / SP ; 1 when the image is no search engine
	local img=${1##*/} x
	SE="" SP=""
	case $img in
	*dashboards* | kibana*) return 1 ;;
	elasticsearch*) SE=elastic ;;
	opensearch*) SE=opensearch ;;
	typesense*)
		SE=typesense
		x=${2%%"->8108/tcp"*}
		[[ $x != "$2" ]] && SP=${x##*:}
		[[ $SP =~ ^[0-9]+$ ]] || SP=""
		;;
	meilisearch*) SE=meili ;;
	*) return 1 ;;
	esac
	return 0
}

# --- The HTTP client --------------------------------------------------------
# One sh body runs every request, inside a container (docker exec, the
# container's own credentials from its environment: nothing leaves it) or on
# the host (DBH_URL / DBH_CA / DBH_HDR from sr_target). The credential goes
# into a 0600 header file that curl reads (-H @file): never argv, never shown.
#   $1 engine  $2 mode: m = request lines "METHOD /path" on stdin
#                       1 = one request: $3 method $4 path $5 body (0/1,
#                           the body on stdin) $6 content type
# Each answer is its body, then a line "__DBH__ <http code>" (000 = no
# connection; "nocurl" when curl is missing); "__DBH_END__" ends the run,
# so an answer that was cut short (docker exec under load) shows.
# https to a plain-http server (curl 35) is tried once more as http, and a
# private CA whose revocation list Windows (Schannel) cannot reach (curl 60,
# "revocation") once more with --ssl-revoke-best-effort: the chain is still
# verified, only the missing revocation list is tolerated.
DB_SH_HTTP='e=$1 m=$2; shift 2
u=${DBH_URL:-} c=${DBH_CA:-} a=${DBH_HDR:-}
b64() { printf %s "$1" | base64 | tr -d "\n"; }
if [ -z "$u" ]; then
	case $e in
	elastic)
		u=http://localhost:9200 f=/usr/share/elasticsearch/config/certs/http_ca.crt
		[ -r "$f" ] && u=https://localhost:9200 c=$f
		p=${ELASTIC_PASSWORD:-}
		[ -z "$p" ] && [ -n "${ELASTIC_PASSWORD_FILE:-}" ] && [ -r "$ELASTIC_PASSWORD_FILE" ] && p=$(cat "$ELASTIC_PASSWORD_FILE")
		[ -n "$p" ] && a="Authorization: Basic $(b64 "elastic:$p")" ;;
	opensearch)
		u=https://localhost:9200 c=/usr/share/opensearch/config/root-ca.pem
		[ "${DISABLE_SECURITY_PLUGIN:-}" = true ] && u=http://localhost:9200 c=
		p=${OPENSEARCH_INITIAL_ADMIN_PASSWORD:-}
		[ -n "$p" ] && [ -n "$c" ] && a="Authorization: Basic $(b64 "admin:$p")" ;;
	typesense)
		u=http://localhost:${TYPESENSE_API_PORT:-8108}
		[ -n "${TYPESENSE_API_KEY:-}" ] && a="X-TYPESENSE-API-KEY: $TYPESENSE_API_KEY" ;;
	meili)
		p=${MEILI_HTTP_ADDR:-:7700}
		u=http://localhost:${p##*:}
		[ -n "${MEILI_MASTER_KEY:-}" ] && a="Authorization: Bearer $MEILI_MASTER_KEY" ;;
	esac
fi
if ! command -v curl >/dev/null 2>&1; then
	echo "curl: command not found" >&2
	echo "__DBH__ nocurl"
	echo __DBH_END__
	exit 0
fi
umask 077
t=/tmp/.dbh.$$
trap "rm -f $t $t.b $t.o $t.e" EXIT
trap "exit 129" HUP
trap "exit 143" TERM
: >"$t" || exit 1
[ -n "$a" ] && printf "%s\n" "$a" >"$t"
a=
x=
r() {
	if [ "$3" = 1 ]; then
		curl -sS -g --connect-timeout 5 $x ${c:+--cacert} ${c:+"$c"} -H @"$t" -H "Content-Type: ${4:-application/json}" -X "$1" --data-binary @"$t.b" -w "\n__DBH__ %{http_code}\n" "$u$2"
	else
		curl -sS -g --connect-timeout 5 $x ${c:+--cacert} ${c:+"$c"} -H @"$t" -X "$1" -w "\n__DBH__ %{http_code}\n" "$u$2" </dev/null
	fi
}
q() {
	r "$@" >"$t.o" 2>"$t.e"
	s=$?
	if [ "$s" = 35 ] && [ "${u%%:*}" = https ] && [ -z "$c" ]; then
		u=http:${u#https:}
		r "$@"
	elif [ "$s" = 60 ] && [ -z "$x" ] && grep -q revocation "$t.e" 2>/dev/null; then
		x=--ssl-revoke-best-effort
		r "$@"
	else
		cat "$t.o"
		cat "$t.e" >&2
	fi
	rm -f "$t.o" "$t.e"
}
if [ "$m" = 1 ]; then
	[ "$3" = 1 ] && cat >"$t.b"
	q "$1" "$2" "$3" "$4"
else
	while read -r rm rp; do
		[ -n "$rm" ] && q "$rm" "$rp" 0
	done
fi
echo __DBH_END__'

sr_target() { # idx -> SR_URL, SR_CA, SR_HDR for curl on this host; 1 (SR_WHY) when it cannot be reached
	local i=$1 e=${C_ENG[$1]} o=${C_OPT[$1]} h=${C_HOST[$1]} p=${C_PORT[$1]} u=${C_USER[$1]} s=http key="" l ctr=""
	SR_URL="" SR_CA="" SR_HDR="" SR_WHY=""
	if db_opt "$o" container; then
		# A container without curl (typesense): its published port, and the
		# key from its own environment or command line (memory only).
		ctr=$OV
		db_opt "$o" hostport && p=$OV
		[[ -n $p ]] || {
			SR_WHY="$ctr has no curl and publishes no port for the API"
			return 1
		}
		h=127.0.0.1
		while IFS= read -r l; do
			l=${l%$'\r'}
			case $e:$l in
			typesense:TYPESENSE_API_KEY=* | meili:MEILI_MASTER_KEY=* | elastic:ELASTIC_PASSWORD=* | opensearch:OPENSEARCH_INITIAL_ADMIN_PASSWORD=*) key=${l#*=} ;;
			typesense:--api-key=*) [[ -n $key ]] || key=${l#*=} ;;
			esac
		done < <(dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}{{range .Config.Cmd}}{{println .}}{{end}}' "$ctr" 2>/dev/null)
	else
		db_pw "${C_NAME[$i]}" && key=$PWV
		if [[ -z $key ]]; then
			case $e in
			elastic) key=${ELASTIC_PASSWORD:-} ;;
			opensearch) key=${OPENSEARCH_PASSWORD:-} ;;
			typesense) key=${TYPESENSE_API_KEY:-} ;;
			meili) key=${MEILI_MASTER_KEY:-${MEILI_API_KEY:-}} ;;
			esac
		fi
	fi
	db_opt "$o" tls && s=https
	db_opt "$o" cacert && s=https SR_CA=$OV
	db_default_port "$e"
	SR_URL="$s://${h:-127.0.0.1}:${p:-$DP}"
	[[ -n $key ]] || return 0
	case $e in
	elastic | opensearch)
		if db_opt "$o" apikey; then
			SR_HDR="Authorization: ApiKey $key"
		else
			[[ -n $u ]] || { [[ $e == elastic ]] && u=elastic || u=admin; }
			SR_HDR="Authorization: Basic $(printf '%s' "$u:$key" | base64 | tr -d '\n')"
		fi
		;;
	typesense) SR_HDR="X-TYPESENSE-API-KEY: $key" ;;
	meili) SR_HDR="Authorization: Bearer $key" ;;
	esac
	return 0
}

sr_http() { # idx mode args... : DB_SH_HTTP for this server -> answers with markers on stdout
	local i=$1 e=${C_ENG[$1]} o=${C_OPT[$1]}
	shift
	if db_opt "$o" container; then
		local ctr=$OV
		if ! db_opt "$o" hostport; then
			dk exec -i "$ctr" sh -c "$DB_SH_HTTP" sh "$e" "$@"
			return
		fi
	fi
	command -v curl >/dev/null 2>&1 || {
		echo "curl: command not found" >&2
		printf '__DBH__ nocurl\n__DBH_END__\n'
		return 0
	}
	sr_target "$i" || {
		printf '%s\n' "$SR_WHY" >&2
		printf '__DBH__ nocurl\n__DBH_END__\n'
		return 0
	}
	(
		export DBH_URL=$SR_URL DBH_CA=$SR_CA DBH_HDR=$SR_HDR
		exec sh -c "$DB_SH_HTTP" sh "$e" "$@"
	)
}

sr_split() { # file -> SR_B (bodies) SR_C (http codes), SR_DONE (1 = the end marker came)
	local line body=""
	SR_B=() SR_C=() SR_DONE=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		"__DBH__ "*)
			SR_B+=("${body%$'\n'}")
			SR_C+=("${line#__DBH__ }")
			body=""
			;;
		__DBH_END__) SR_DONE=1 ;;
		*) body+=$line$'\n' ;;
		esac
	done <"$1"
}

sr_flat() { # -> stdout: SR_B flattened as one JSON array (path "N.key…" for answer N), TAB value
	local n b out="["
	for ((n = 0; n < ${#SR_B[@]}; n++)); do
		b=${SR_B[$n]}
		b=${b#"${b%%[![:space:]]*}"}
		case $b in "{"* | "["*) ;; *) b=null ;; esac
		((n)) && out+=","
		out+=$b
	done
	[[ -n ${UT_FLAT_AWK:-} ]] || return 1
	printf '%s]\n' "$out" | LC_ALL=C awk "$UT_FLAT_AWK"
}

sr_errmsg() { # answer index -> SRM, the server's reason for a failed answer
	local b=${SR_B[$1]} k v
	SRM=""
	# The first cause is the useful one ("all shards failed" is the summary).
	while IFS=$'\t' read -r k v; do
		case $k in
		"$1.error.root_cause.0.reason") SRM=$v ;;
		"$1.error.reason" | "$1.message" | "$1.error") [[ -n $SRM ]] || SRM=$v ;;
		esac
	done <<<"$SR_FLAT"
	[[ -n $SRM ]] || SRM=${b%%$'\n'*}
	SRM=${SRM:0:200}
}

sr_classify() { # code -> EC (auth | down | noclient | denied | error)
	case $1 in
	nocurl) EC=noclient ;;
	000) EC=down ;;
	401) EC=auth ;;
	403) EC=denied ;;
	*) EC=error ;;
	esac
}

# --- Probing one server -------------------------------------------------------
# P|name|st|ver|up|||size|cluster|err||          the common probe line
# H|name|engine|health|cluster|nodes|indices|docs|mem-used|mem-max
#   health green | yellow | red; mem = JVM heap (elastic, opensearch),
#   the server's memory (typesense: used by typesense / the machine's).
sr_probe() { # idx -> its P and H lines
	local i=$1 e=${C_ENG[$1]} rq tmp err="" n st=ok ver="" up="" size="" clu="" msg="" eng=$e
	local health="" nodes="" nidx=0 docs=0 mu="" mm="" k v rc
	case $e in
	elastic | opensearch)
		rq='GET /?filter_path=version.number,version.distribution,cluster_name
GET /_cluster/stats?filter_path=status,indices.count,indices.docs.count,indices.store.size_in_bytes,nodes.count.total,nodes.jvm.mem,nodes.jvm.max_uptime_in_millis'
		;;
	typesense) rq='GET /debug
GET /health
GET /metrics.json
GET /collections?exclude_fields=fields' ;;
	meili) rq='GET /version
GET /health
GET /stats' ;;
	esac
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || {
		printf 'P|%s|error||||||||no temp file\n' "${C_NAME[$i]}"
		return
	}
	printf '%s\n' "$rq" | ut_tmo "$DB_TMO" sr_http "$i" m >"$tmp" 2>"$tmp.e"
	rc=$?
	err=$(<"$tmp.e")
	err=${err//$'\r'/}
	sr_split "$tmp"
	rm -f "$tmp" "$tmp.e"
	SR_FLAT=$(sr_flat) || SR_FLAT=""
	if ((! SR_DONE)) || ((${#SR_C[@]} == 0)); then
		db_errclass "$err"
		st=$EC
		((rc == 124)) && st=down
		msg=${err%%$'\n'*}
		[[ -n $msg ]] || msg="no complete answer (exit $rc)"
	elif [[ -z ${UT_FLAT_AWK:-} ]]; then
		st=error msg="this folder has no lib/util.sh (JSON reader) — run it from the toolbox"
	else
		for ((n = 0; n < ${#SR_C[@]}; n++)); do
			[[ ${SR_C[$n]} == 2[0-9][0-9] ]] && continue
			sr_classify "${SR_C[$n]}"
			st=$EC
			if [[ ${SR_C[$n]} == 000 || ${SR_C[$n]} == nocurl ]]; then
				msg=${err%%$'\n'*}
				[[ -n $msg ]] || msg="no connection"
				# It answered, but not in the expected protocol: TLS, not down.
				case $err in *"(35)"* | *"(52)"* | *"(51)"* | *"(58)"* | *"(60)"* | *"(77)"* | *SSL* | *certificate* | *schannel*) st=error ;; esac
			else
				sr_errmsg "$n"
				msg="HTTP ${SR_C[$n]}: $SRM"
			fi
			break
		done
	fi
	if [[ $st == ok ]]; then
		while IFS=$'\t' read -r k v; do
			case $e:$k in
			elastic:0.version.number | opensearch:0.version.number) ver=$v ;;
			*:0.version.distribution) [[ $v == opensearch ]] && eng=opensearch ;;
			*:0.cluster_name) clu=$v ;;
			elastic:1.status | opensearch:1.status) health=$v ;;
			*:1.indices.count) nidx=$v ;;
			*:1.indices.docs.count) docs=$v ;;
			*:1.indices.store.size_in_bytes) size=$v ;;
			*:1.nodes.count.total) nodes=$v ;;
			*:1.nodes.jvm.mem.heap_used_in_bytes) mu=$v ;;
			*:1.nodes.jvm.mem.heap_max_in_bytes) mm=$v ;;
			*:1.nodes.jvm.max_uptime_in_millis) up=$((${v%%.*} / 1000)) ;;
			typesense:0.version) ver=$v ;;
			typesense:1.ok) if [[ $v == true ]]; then health=green; else health=red; fi ;;
			typesense:2.typesense_memory_active_bytes) mu=$v ;;
			typesense:2.system_memory_total_bytes) mm=$v ;;
			typesense:3.*.num_documents)
				nidx=$((nidx + 1))
				[[ $v =~ ^[0-9]+$ ]] && docs=$((docs + v))
				;;
			meili:0.pkgVersion) ver=$v ;;
			meili:1.status) if [[ $v == available ]]; then health=green; else health=red; fi ;;
			meili:2.databaseSize) size=$v ;;
			meili:2.indexes.*.numberOfDocuments)
				nidx=$((nidx + 1))
				[[ $v =~ ^[0-9]+$ ]] && docs=$((docs + v))
				;;
			esac
		done <<<"$SR_FLAT"
		[[ $e == typesense || $e == meili ]] && nodes=1
		[[ -n $ver ]] || st=error msg="no version in the answer"
	fi
	msg=${msg//|/!}
	printf 'P|%s|%s|%s|%s|||%s|%s|%s||\n' "${C_NAME[$i]}" "$st" "${ver//|/!}" "$up" "$size" "${clu//|/!}" "$msg"
	[[ $st == ok ]] && printf 'H|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${C_NAME[$i]}" "$eng" "$health" "${clu//|/!}" \
		"$nodes" "$nidx" "$docs" "$mu" "$mm"
	return 0
}

sr_details() { # idx db mode -> the details of a search server (sheets 2-6; later steps)
	return 0
}

# --- Lists and the detail pane ----------------------------------------------------
sr_state() { # idx : SS / SC from the cluster health (after srv_state said "up")
	local h=${C_SR[$1]:-}
	h=${h%%|*}
	case $h in
	yellow) SS=yellow SC=y ;;
	red) SS=red SC=r ;;
	esac
}

sr_key_ok() { # EV : 1 (after a toast) when the key does nothing for a search server yet
	local k=${EV#KEY:} i=-1
	[[ $EV == KEY:* ]] || return 0
	case $k in A | T | r | R | W | / | q | Q | "?" | s | [1-7]) return 0 ;; esac
	[[ $k == v ]] && ((SHEET >= 1 && SHEET <= 5)) && return 0
	[[ $k == i ]] && ((SHEET == 0 || SHEET == 6)) && return 0
	if ((SHEET == 0)); then
		[[ $k == d ]] && return 0
		sel_gi && i=$GI
	elif ((SHEET == 6)); then
		[[ $k == [wdvE] ]] && return 0
		[[ -n $CURN ]] && db_idx "$CURN" && i=$CI
	else
		[[ -n $CURN ]] && db_idx "$CURN" && i=$CI
	fi
	((i >= 0)) && sr_is "${C_ENG[$i]}" || return 0
	toast "$k is not available for ${C_ENG[$i]} yet" "$YE"
	return 1
}

sr_keys() { # sheet_keys for a search server: only the keys that work for it yet
	local i=-1 k
	if ((SHEET == 6)); then
		# QUERIES is shared: only the CSV export is SQL's alone.
		sr_cur || return 0
		local kk=()
		for k in "${KK[@]}"; do [[ $k == D\|* ]] || kk+=("$k"); done
		KK=("${kk[@]}")
		return 0
	fi
	if ((SHEET == 0)); then
		sel_gi && i=$GI
	elif ((SHEET < 6)); then
		[[ -n $CURN ]] && db_idx "$CURN" && i=$CI
	fi
	((i >= 0)) && sr_is "${C_ENG[$i]}" || return 0
	case $SHEET in
	0) KK=("i|new" "v|cluster" "D|backup" "T|test" "A|key" "d|remove") ;;
	1) KK=("i|new" "d|drop" "x|actions" "a|alias" "E|document" "D|export" "U|import" "v|view") ;;
	2) KK=("v|view index") ;;
	3) KK=("i|new" "E|edit" "d|delete" "x|snapshot / restore" "f|kind" "v|definition") ;;
	4) KK=("K|cancel" "v|view") ;;
	5) KK=("i|new" "d|delete" "P|password" "t|on / off" "E|edit role" "v|view") ;;
	*) KK=() ;;
	esac
	return 0
}

sr_det_server() { # idx : the detail pane of a search server on SERVERS
	local i=$1 e=${C_ENG[$1]} h clu nodes nidx docs mu mm pct
	IFS='|' read -r h clu nodes nidx docs mu mm <<<"${C_SR[$i]:-}"
	det_head "${C_NAME[$i]}"
	srv_state "$i"
	det_state "$SC" "$SS"
	det_field engine "${e}${C_VER[$i]:+ ${C_VER[$i]}}"
	if db_opt "${C_OPT[$i]}" container; then
		local ctr=$OV
		if db_opt "${C_OPT[$i]}" hostport; then
			det_field via "$ctr on 127.0.0.1:$OV"
		else
			det_field via "docker exec $ctr"
		fi
	else
		db_default_port "$e"
		det_field host "${C_HOST[$i]:-127.0.0.1}:${C_PORT[$i]:-$DP}"
	fi
	if [[ ${C_ST[$i]} == ok ]]; then
		[[ $SS == up && -n $h ]] && det_field health "$h"
		[[ -n $clu ]] && det_field cluster "$clu"
		[[ $e == elastic || $e == opensearch ]] && [[ -n $nodes ]] && det_field nodes "$nodes"
		det_field indexes "${nidx:-0}"
		db_count "$docs"
		det_field docs "$HN"
		[[ -n ${C_SIZE[$i]} ]] && db_human "${C_SIZE[$i]}" && det_field store "$HB"
		if [[ $mm =~ ^[0-9]+$ && $mu =~ ^[0-9]+$ ]] && ((mm > 0)); then
			pct=$((mu * 100 / mm))
			db_human "$mu"
			local used=$HB
			db_human "$mm"
			if [[ $e == typesense ]]; then
				det_field memory "$used of $HB"
			else
				det_meter_row heap "$pct" "$used / $HB" ""
			fi
		fi
		[[ -n ${C_UP[$i]} ]] && db_dur "${C_UP[$i]}" && det_field uptime "$HD"
	fi
	[[ -n ${C_OPT[$i]} ]] && det_field options "${C_OPT[$i]}"
	det_field source "${C_SRC[$i]}"
	if [[ -n ${C_ERR[$i]} ]]; then
		DL+=("")
		dl_wrap "$RE" "${C_ERR[$i]}"
		case ${C_ST[$i]} in
		auth) dl_wrap "$TX" "A asks for the password or API key for this session (never saved); a saved connection also reads ELASTIC_PASSWORD, OPENSEARCH_PASSWORD, TYPESENSE_API_KEY or MEILI_MASTER_KEY." ;;
		error) case ${C_ERR[$i]} in *"(35)"* | *"(52)"* | *"(51)"* | *"(58)"* | *"(60)"* | *"(77)"* | *SSL* | *certificate* | *schannel*)
			dl_wrap "$TX" "A TLS server needs options tls=1, and cacert=PATH for a private CA (the certificate is always verified)."
			;;
		esac ;;
		esac
	fi
	cta_mark
	prim_label
	dl_cta "$SC" "$SS" "$PRIM"
	dl_keys "A|key" "T|test" "i|new" "d|remove"
}

# --- S2: indexes, fields, documents -------------------------------------------------
# Scan lines (sr_details, the current search server):
#   J|name|health|status|docs|bytes|pri|rep|aliases|kind|info|info2
#       kind i index, s data stream, c collection (typesense), m meili index;
#       info / info2: typesense default sorting field / created (epoch),
#       meili primary key / last update.
#   F|name|type|flags|info   the fields of the current index (CURDB):
#       flags f facet / filterable, s sortable, x not indexed, o optional,
#       i infix, q searchable, d displayed, m multi-field; info: meili docs with it
#   M|db|name   the index chosen when none was current (the largest / first)
J_NAME=() J_HEALTH=() J_STATUS=() J_DOCS=() J_SIZE=() J_PRI=() J_REP=() J_ALIAS=() J_KIND=() J_INFO=() J_INFO2=()
FD_NAME=() FD_TYPE=() FD_FLAG=() FD_INFO=()

sr_reset() {
	sr_reset_more
	J_NAME=() J_HEALTH=() J_STATUS=() J_DOCS=() J_SIZE=() J_PRI=() J_REP=() J_ALIAS=() J_KIND=() J_INFO=() J_INFO2=()
	FD_NAME=() FD_TYPE=() FD_FLAG=() FD_INFO=()
}

sr_cur() { cur_ok && sr_is "${C_ENG[$CI]}"; } # the current server is a search engine (CI set)

sr_run() { # idx requests -> SR_B / SR_C / SR_FLAT / SR_ERR; 1 (SRM) when the run did not complete
	local tmp rc
	SRM="" SR_ERR=""
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || {
		SRM="no temp file"
		return 1
	}
	printf '%s\n' "$2" | ut_tmo "$DB_TMO" sr_http "$1" m >"$tmp" 2>"$tmp.e"
	rc=$?
	SR_ERR=$(<"$tmp.e")
	SR_ERR=${SR_ERR//$'\r'/}
	sr_split "$tmp"
	rm -f "$tmp" "$tmp.e"
	if ((! SR_DONE)) || ((${#SR_C[@]} == 0)); then
		SRM=${SR_ERR%%$'\n'*}
		[[ -n $SRM ]] || SRM="no complete answer from the server (exit $rc)"
		return 1
	fi
	SR_FLAT=$(sr_flat) || {
		SRM="this folder has no lib/util.sh (JSON reader)"
		return 1
	}
	return 0
}

sr_ok() { # answer index : 0 for a 2xx answer, else 1 with SRM
	[[ ${SR_C[$1]} == 2[0-9][0-9] ]] && return 0
	if [[ ${SR_C[$1]} == 000 || ${SR_C[$1]} == nocurl ]]; then
		SRM=${SR_ERR%%$'\n'*}
		[[ -n $SRM ]] || SRM="no connection"
	else
		sr_errmsg "$1"
		SRM="HTTP ${SR_C[$1]}: $SRM"
	fi
	return 1
}

sr_urlenc() { # text -> UE, percent-encoded (path segments and query values)
	local s=$1 c o="" k LC_ALL=C
	for ((k = 0; k < ${#s}; k++)); do
		c=${s:k:1}
		case $c in
		[A-Za-z0-9._~-]) o+=$c ;;
		*) o+=$(printf '%%%02X' "'$c") ;;
		esac
	done
	UE=$o
}

sr_jstr() { # text -> JS, a JSON string literal (quotes included)
	local s=${1//\\/\\\\}
	s=${s//\"/\\\"}
	s=${s//[$'\t\n\r']/ }
	JS="\"$s\""
}

sr_details() { # idx db mode -> J / F rows of a search server (E|msg on failure)
	local i=$1 db=$2 mode=$3 e=${C_ENG[$1]} rq p v n k r line
	if [[ $mode == sess ]]; then
		sr_more "$i" sess
		return 0
	fi
	case $e in
	elastic | opensearch)
		rq='GET /_cat/indices?format=json&bytes=b&s=store.size:desc&h=index,health,status,docs.count,store.size,pri,rep
GET /_cat/aliases?format=json&h=alias,index
GET /_data_stream?filter_path=data_streams.name,data_streams.status,data_streams.indices.index_name
GET /_data_stream/_stats?filter_path=data_streams.data_stream,data_streams.store_size_bytes'
		;;
	typesense) rq='GET /collections?exclude_fields=fields
GET /aliases' ;;
	meili) rq='GET /indexes?limit=1000
GET /stats' ;;
	esac
	sr_run "$i" "$rq" || {
		printf 'E|%s\n' "${SRM//|/!}"
		return 0
	}
	sr_ok 0 || {
		printf 'E|%s\n' "${SRM//|/!}"
		return 0
	}
	# Per answer index n, field by field (sparse arrays by row number).
	local -a nm hl st dc sz pr rp al kd i1 i2
	local an=() ai=() dsn=() dss=() dsb=() dsz=() cnt=0 first=""
	while IFS=$'\t' read -r p v; do
		v=${v//|/!}
		case $p in
		0.*)
			r=${p#0.}
			case $e in
			elastic | opensearch)
				n=${r%%.*} k=${r#*.}
				case $k in
				index) nm[n]=$v ;;
				health) hl[n]=$v ;;
				status) st[n]=$v ;;
				docs.count) dc[n]=$v ;;
				store.size) sz[n]=$v ;;
				pri) pr[n]=$v ;;
				rep) rp[n]=$v ;;
				esac
				;;
			typesense)
				n=${r%%.*} k=${r#*.}
				case $k in
				name) nm[n]=$v ;;
				num_documents) dc[n]=$v ;;
				default_sorting_field) i1[n]=$v ;;
				created_at) i2[n]=$v ;;
				esac
				;;
			meili)
				r=${r#results.}
				n=${r%%.*} k=${r#*.}
				case $k in
				uid) nm[n]=$v ;;
				primaryKey) i1[n]=$v ;;
				updatedAt) i2[n]=${v%%.*} ;;
				esac
				;;
			esac
			;;
		1.*)
			r=${p#1.}
			case $e in
			elastic | opensearch)
				n=${r%%.*} k=${r#*.}
				[[ $k == alias ]] && an[n]=$v
				[[ $k == index ]] && ai[n]=$v
				;;
			typesense)
				r=${r#aliases.}
				n=${r%%.*} k=${r#*.}
				[[ $k == name ]] && an[n]=$v
				[[ $k == collection_name ]] && ai[n]=$v
				;;
			meili)
				# 1.indexes.<uid>.<stat>: the uid has no dots.
				r=${r#indexes.}
				n=${r%%.*} k=${r#*.}
				case $k in
				numberOfDocuments) dsn[${#dsn[@]}]="$n|docs|$v" ;;
				indexSize) dsn[${#dsn[@]}]="$n|size|$v" ;;
				isIndexing) [[ $v == true ]] && dsn[${#dsn[@]}]="$n|busy|1" ;;
				esac
				;;
			esac
			;;
		2.data_streams.*)
			r=${p#2.data_streams.}
			n=${r%%.*} k=${r#*.}
			[[ $k == name ]] && dss[n]=$v
			[[ $k == status ]] && dsb[n]=$v
			;;
		3.data_streams.*)
			r=${p#3.data_streams.}
			n=${r%%.*} k=${r#*.}
			[[ $k == data_stream ]] && dsz[${#dsz[@]}]=$v
			[[ $k == store_size_bytes ]] && dsz[${#dsz[@]}]=$v
			;;
		esac
	done <<<"$SR_FLAT"
	# Meili stats, matched by uid.
	if [[ $e == meili ]]; then
		for line in ${dsn[@]+"${dsn[@]}"}; do
			for n in ${!nm[@]}; do
				[[ ${nm[n]} == "${line%%|*}" ]] || continue
				k=${line#*|}
				case ${k%%|*} in
				docs) dc[n]=${k#*|} ;;
				size) sz[n]=${k#*|} ;;
				busy) st[n]=indexing ;;
				esac
			done
		done
	fi
	# Index rows; dot-names (system / hidden) are left out.
	local kind=i
	[[ $e == typesense ]] && kind=c
	[[ $e == meili ]] && kind=m
	for n in ${!nm[@]}; do
		[[ ${nm[n]} == .* ]] && continue
		((cnt >= LIST_CAP)) && break
		local als="" j
		for j in ${!an[@]}; do
			[[ ${ai[j]} == "${nm[n]}" && ${an[j]} != .* ]] && als+="${als:+ }${an[j]}"
		done
		[[ -n $first ]] || first=${nm[n]}
		printf 'J|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${nm[n]}" "${hl[n]:-}" "${st[n]:-}" "${dc[n]:-}" "${sz[n]:-}" \
			"${pr[n]:-}" "${rp[n]:-}" "$als" "$kind" "${i1[n]:-}" "${i2[n]:-}"
		cnt=$((cnt + 1))
	done
	# Data streams (elastic / opensearch): status is their health.
	for n in ${!dss[@]}; do
		local b=""
		for ((j = 0; j + 1 < ${#dsz[@]}; j += 2)); do [[ ${dsz[j]} == "${dss[n]}" ]] && b=${dsz[j + 1]}; done
		local h=""
		case ${dsb[n]:-} in GREEN | green) h=green ;; YELLOW | yellow) h=yellow ;; RED | red) h=red ;; esac
		printf 'J|%s|%s|open||%s||||s||\n' "${dss[n]}" "$h" "$b"
	done
	if [[ -z $db ]]; then
		db=$first
		[[ -n $db ]] && printf 'M|db|%s\n' "$db"
	fi
	# Aliases are objects too (Y rows), from the answer already read.
	for n in ${!an[@]}; do
		[[ ${an[n]} == .* ]] || printf 'Y|a|%s|%s|||\n' "${an[n]}" "${ai[n]:-}"
	done
	[[ -n $db ]] && sr_fields "$i" "$db"
	sr_more "$i" full
	return 0
}

sr_fields() { # idx index -> its F rows
	local i=$1 e=${C_ENG[$1]} rq p v r n k sf=" " ff=" " qf=" " df=" " star=0 dstar=0
	sr_urlenc "$2"
	case $e in
	elastic | opensearch) rq="GET /$UE/_mapping" ;;
	typesense) rq="GET /collections/$UE" ;;
	meili) rq="GET /indexes/$UE/settings
GET /indexes/$UE/stats" ;;
	esac
	sr_run "$i" "$rq" || {
		printf 'E|%s\n' "${SRM//|/!}"
		return 0
	}
	sr_ok 0 || {
		printf 'E|%s\n' "${SRM//|/!}"
		return 0
	}
	case $e in
	elastic | opensearch)
		# 0.<index>.mappings.properties.a.properties.b.type -> a.b; a multi-field
		# (a.fields.keyword.type) -> a.keyword. A data stream answers for
		# each backing index: a field is listed once.
		local seen=" " nm tp fl
		local -a fn ft ff2
		n=0
		while IFS=$'\t' read -r p v; do
			[[ $p == *.mappings.properties.* ]] || continue
			r=${p#*.mappings.properties.}
			case $r in
			*.type) nm=${r%.type} tp=$v fl="" ;;
			*.index)
				[[ $v == false ]] || continue
				nm=${r%.index} tp="" fl=x
				;;
			*) continue ;;
			esac
			[[ $nm == *.fields.* ]] && fl+=m
			nm=${nm//.properties./.}
			nm=${nm//.fields./.}
			case $seen in
			*" $nm "*)
				for ((k = 0; k < n; k++)); do
					[[ ${fn[k]} == "$nm" ]] || continue
					[[ -n $tp && -z ${ft[k]} ]] && ft[k]=$tp
					[[ -n $fl ]] && ff2[k]+=$fl
				done
				continue
				;;
			esac
			seen+="$nm "
			fn[n]=$nm ft[n]=$tp ff2[n]=$fl
			n=$((n + 1))
		done <<<"$SR_FLAT"
		for ((k = 0; k < n && k < LIST_CAP * 2; k++)); do
			printf 'F|%s|%s|%s|\n' "${fn[k]//|/!}" "${ft[k]//|/!}" "${ff2[k]}"
		done
		;;
	typesense)
		local -a fn ft fl
		while IFS=$'\t' read -r p v; do
			[[ $p == 0.fields.* ]] || continue
			r=${p#0.fields.}
			n=${r%%.*} k=${r#*.}
			case $k in
			name) fn[n]=${v//|/!} ;;
			type) ft[n]=$v ;;
			facet) [[ $v == true ]] && fl[n]+=f ;;
			sort) [[ $v == true ]] && fl[n]+=s ;;
			index) [[ $v == false ]] && fl[n]+=x ;;
			optional) [[ $v == true ]] && fl[n]+=o ;;
			infix) [[ $v == true ]] && fl[n]+=i ;;
			esac
		done <<<"$SR_FLAT"
		for n in ${!fn[@]}; do printf 'F|%s|%s|%s|\n' "${fn[n]}" "${ft[n]:-}" "${fl[n]:-}"; done
		;;
	meili)
		# Settings name the searchable / filterable / sortable / displayed
		# attributes ("*" = all); the stats' fieldDistribution names every
		# field and how many documents carry it.
		local -a fn fc
		n=0
		while IFS=$'\t' read -r p v; do
			case $p in
			0.searchableAttributes.*) [[ $v == "*" ]] && star=1 || qf+="$v " ;;
			0.displayedAttributes.*) [[ $v == "*" ]] && dstar=1 || df+="$v " ;;
			0.sortableAttributes.*) sf+="$v " ;;
			0.filterableAttributes.*) # a name, or {attributePatterns: [...]} (1.14+)
				r=${p#0.filterableAttributes.}
				r=${r#*.}
				[[ $r == [0-9]* || $r == attributePatterns.* ]] && ff+="$v "
				;;
			1.fieldDistribution.*)
				fn[n]=${p#1.fieldDistribution.} fc[n]=$v
				n=$((n + 1))
				;;
			# The index's own objects: synonyms, stop words, ranking rules, embedders.
			0.synonyms.*)
				r=${p#0.synonyms.}
				printf 'Y|y|%s|%s|%s||\n' "${r%.*}" "$2" "${v//|/!}"
				;;
			0.stopWords.*) printf 'Y|w|%s|%s|||\n' "${v//|/!}" "$2" ;;
			0.rankingRules.*) printf 'Y|g|%s|%s|%s||\n' "${v//|/!}" "$2" "${p#0.rankingRules.}" ;;
			0.embedders.*.source) r=${p#0.embedders.} && printf 'Y|b|%s|%s|%s||\n' "${r%.source}" "$2" "$v" ;;
			esac
		done <<<"$SR_FLAT"
		for ((k = 0; k < n; k++)); do
			local f="" x=${fn[k]}
			case $ff in *" $x "* | *" * "*) f+=f ;; esac
			case $sf in *" $x "* | *" * "*) f+=s ;; esac
			((star)) && f+=q || case $qf in *" $x "*) f+=q ;; esac
			((dstar)) && f+=d || case $df in *" $x "*) f+=d ;; esac
			printf 'F|%s||%s|%s\n' "${x//|/!}" "$f" "${fc[k]}"
		done
		;;
	esac
}

sr_apply() { # tag a b c … : a J / F scan line into the arrays (scan_apply)
	case $1 in
	J) J_NAME+=("$2") J_HEALTH+=("$3") J_STATUS+=("$4") J_DOCS+=("$5") J_SIZE+=("$6") J_PRI+=("$7") J_REP+=("$8") \
	J_ALIAS+=("$9") J_KIND+=("${10}") J_INFO+=("${11}") J_INFO2+=("${12%%|*}") ;;
	F) FD_NAME+=("$2") FD_TYPE+=("$3") FD_FLAG+=("$4") FD_INFO+=("$5") ;;
	esac
}

sr_tabs() { # the tab names for the current server's family
	if sr_cur; then
		SHEET_FULL=(SERVERS INDEXES FIELDS OBJECTS TASKS USERS QUERIES)
		SHEET_ABBR=(SRV IDX FLD OBJ TSK USR QRY)
	else
		SHEET_FULL=(SERVERS DATABASES TABLES OBJECTS SESSIONS USERS QUERIES)
		SHEET_ABBR=(SRV DB TBL OBJ SES USR QRY)
		if is_mongo; then
			SHEET_FULL[2]=COLLECTIONS SHEET_ABBR[2]=COL
		elif cur_ok && pl_is "${C_ENG[$CI]}"; then SHEET_FULL[1]=POOLS SHEET_ABBR[1]=PL SHEET_FULL[4]=CLIENTS SHEET_ABBR[4]=CLI; fi
	fi
}

sr_idx_state() { # J index -> SS / SC
	SS=${J_HEALTH[$1]} SC=g
	case $SS in
	yellow) SC=y ;;
	red) SC=r ;;
	"") SS=open ;;
	esac
	[[ ${J_STATUS[$1]} == close ]] && SS=closed SC=d
	[[ ${J_STATUS[$1]} == indexing ]] && SS=indexing SC=y
}

sr_flag_words() { # flags -> FW, in words
	local f=$1
	FW=""
	[[ $f == *q* ]] && FW+=" search"
	[[ $f == *f* ]] && FW+=" facet"
	[[ $f == *s* ]] && FW+=" sort"
	[[ $f == *d* ]] && FW+=" shown"
	[[ $f == *o* ]] && FW+=" optional"
	[[ $f == *i* ]] && FW+=" infix"
	[[ $f == *m* ]] && FW+=" multi"
	[[ $f == *x* ]] && FW+=" not-indexed"
	FW=${FW# }
	FWS=${FW%% *} # the first, short enough for the list
	case $FWS in not-indexed) FWS=noidx ;; optional) FWS=opt ;; esac
}

sr_flag_notes() { # flags idx -> detail rows, what each one allows
	[[ $1 == *q* ]] && det_field search "searched by a query"
	[[ $1 == *f* ]] && det_field facet "can be filtered and counted"
	[[ $1 == *s* ]] && det_field sort "results can be sorted by it"
	[[ $1 == *d* ]] && det_field shown "returned with a result"
	[[ $1 == *o* ]] && det_field optional "a document may leave it out"
	[[ $1 == *i* ]] && det_field infix "matches inside a word too"
	[[ $1 == *m* ]] && det_field multi "a second index of ${FD_NAME[$2]%.*}"
	[[ $1 == *x* ]] && det_field "no index" "stored only: no search or filter on it"
	return 0
}

sr_legend() { # sheet_legend for sheets 1-5 of a search server
	case $SHEET in
	1)
		ST_C="  ${GR}●${R}${DI} green  ${R}${YE}●${R}${DI} yellow  ${R}${RE}●${R}${DI} red  ${R}${DI}○ closed · size · docs${R}"
		ST_P="  ● green  ● yellow  ● red  ○ closed · size · docs"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} field  ${R}${DI}○ not indexed · type · flag${R}"
		ST_P="  ● field  ○ not indexed · type · flag"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} yours  ${R}${RE}●${R}${DI} failed snapshot  ${R}${DI}○ built-in${R}"
		ST_P="  ● yours  ● failed snapshot  ○ built-in"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} running / done  ${R}${YE}●${R}${DI} queued / > 1 min  ${R}${RE}●${R}${DI} failed / > 10 min${R}"
		ST_P="  ● running / done  ● queued / > 1 min  ● failed / > 10 min"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} on  ${R}${YE}●${R}${DI} built-in  ${R}${DI}○ off / invalidated${R}"
		ST_P="  ● on  ● built-in  ○ off / invalidated"
		;;
	*)
		ST_C="" ST_P=""
		;;
	esac
}

sr_empty() { # empty_msg for sheets 1-5 of a search server -> EMSG; 1 when the usual text fits
	[[ -z $QUERY ]] && ((LOADED)) || return 1
	case $SHEET:${C_ENG[$CI]} in
	4:typesense) EMSG="Typesense runs every write at once: no task queue" ;;
	4:*) EMSG="no tasks running" ;;
	5:*) EMSG=${SR_UNOTE:-no users, roles or keys} ;;
	3:*) EMSG="no objects" ;;
	2:*) EMSG="no fields${CURDB:+ in $CURDB}" ;;
	1:*) EMSG="no indexes yet" ;;
	*) return 1 ;;
	esac
}

sr_columns() { # sheet_columns for sheets 1-5 of a search server
	case $SHEET in
	1)
		COLH=(INDEX SIZE DOCS HEALTH:12 SHARDS:7 "ALIASES:28")
		[[ ${C_ENG[CI]} == typesense ]] && COLH[1]=DOCS COLH[2]=""
		;;
	2) COLH=(FIELD TYPE FLAGS DOCS:7:r "ALL FLAGS:40") ;;
	3) COLH=(OBJECT INFO TARGET DETAIL:48) ;;
	4) COLH=(TASK STATE TARGET TIME:7:r ID:26 DETAIL:48) ;;
	5) COLH=(NAME STATE ROLE ROLES:30 TARGET:30) ;;
	esac
}

sr_row_cols() { # row_cols for sheets 1-5 of a search server
	local i=$1 a="" b=""
	case $SHEET in
	1)
		[[ -n ${J_PRI[i]} ]] && a="${J_PRI[i]}+${J_REP[i]:-0}"
		sr_idx_state "$i"
		ROWC=("$SS" "$a" "${J_ALIAS[i]}")
		;;
	2)
		[[ -n ${FD_INFO[i]} ]] && db_count "${FD_INFO[i]}" && a=$HN
		sr_flag_words "${FD_FLAG[i]}"
		[[ $FW == *" "* ]] || FW="" # one flag: FLAGS says it
		ROWC=("$a" "$FW")
		;;
	3)
		a=${Y_INFO[i]}
		[[ -z $a ]] && a=${Y_INFO2[i]}
		ROWC=("$a")
		;;
	4)
		((${W_SECS[i]:-0} > 0)) && db_dur "${W_SECS[i]}" && a=$HD
		[[ -n ${W_ACT[i]} ]] && b=${W_ID[i]}
		ROWC=("$a" "$b" "${W_INFO[i]}")
		;;
	5)
		[[ ${V_ROLE[i]} == *" "* ]] && a=${V_ROLE[i]} # one role: ROLE says it
		ROWC=("$a" "${V_TGT[i]}")
		;;
	esac
}

sr_build_list() { # build_list for sheets 1-5 of a search server
	local i st code aux
	CNT[1]=${#J_NAME[@]} CNT[2]=${#FD_NAME[@]} CNT[3]=${#Y_NAME[@]} CNT[4]=${#W_ID[@]} CNT[5]=${#V_NAME[@]}
	case $SHEET in
	1)
		for ((i = 0; i < ${#J_NAME[@]}; i++)); do
			sr_idx_state "$i"
			code=$SC
			db_count "${J_DOCS[$i]}"
			# size, then the documents (typesense has no size: documents only)
			if [[ -n ${J_SIZE[$i]} ]]; then
				db_human "${J_SIZE[$i]}"
				st=$HB aux=$HN
			else
				st=$HN aux=""
			fi
			[[ ${J_KIND[$i]} == s ]] && aux=stream
			add_row "$i" "${J_NAME[$i]}" "$st" "$code" "$aux" "${J_NAME[$i]} ${J_ALIAS[$i]} $SS"
		done
		;;
	2)
		for ((i = 0; i < ${#FD_NAME[@]}; i++)); do
			code=g
			[[ ${FD_FLAG[$i]} == *x* ]] && code=d
			sr_flag_words "${FD_FLAG[$i]}"
			add_row "$i" "${FD_NAME[$i]}" "${FD_TYPE[$i]:--}" "$code" "$FWS" "${FD_NAME[$i]} ${FD_TYPE[$i]} $FW"
		done
		;;
	3)
		# One group per kind; built-in (managed) objects follow the user's own, dimmed.
		local k pass one=""
		[[ -n $SR_OKIND && $SR_OKIND_FOR == "$CURN" ]] && one=$SR_OKIND
		for k in $SR_YKINDS; do
			[[ -z $one || $k == "$one" ]] || continue
			sr_kind_word "$k"
			[[ -n $one ]] || add_head "$KWU"
			for pass in 0 1; do
				for ((i = 0; i < ${#Y_NAME[@]}; i++)); do
					[[ ${Y_KIND[$i]} == "$k" ]] || continue
					if ((pass)); then [[ ${Y_FLAG[$i]} == *d* ]] || continue; else [[ ${Y_FLAG[$i]} == *d* ]] && continue; fi
					code=g st=${Y_INFO2[$i]:-}
					((pass)) && code=d st=built-in
					case $k in n)
						st=${Y_INFO[$i]:-}
						[[ $st == FAILED || $st == PARTIAL ]] && code=r
						;;
					esac
					add_row "$i" "${Y_NAME[$i]}" "${st:-}" "$code" "${Y_TGT[$i]%% *}" "${Y_NAME[$i]} $KW ${Y_TGT[$i]} ${Y_INFO[$i]}"
				done
			done
			[[ -n $one ]] || add_head_end
		done
		;;
	4)
		for ((i = 0; i < ${#W_ID[@]}; i++)); do
			sr_task_state "$i"
			add_row "$i" "${W_ACT[$i]:-${W_ID[$i]}}" "$SS" "$SC" "${W_TGT[$i]}" "${W_ID[$i]} ${W_ACT[$i]} ${W_ST[$i]} ${W_TGT[$i]} ${W_INFO[$i]}"
		done
		;;
	5)
		local k
		for k in u r k; do
			case $k in u) add_head USERS ;; r) add_head ROLES ;; k) add_head "API KEYS" ;; esac
			for ((i = 0; i < ${#V_NAME[@]}; i++)); do
				[[ ${V_KIND[$i]} == "$k" ]] || continue
				sr_user_state "$i"
				add_row "$i" "${V_NAME[$i]}" "$SS" "$SC" "${V_ROLE[$i]%% *}" "${V_NAME[$i]} ${V_ROLE[$i]} ${V_TGT[$i]} $SS"
			done
			add_head_end
		done
		;;
	esac
}

sr_prim() { # prim_label for sheets 1-5 of a search server
	case $SHEET in
	1) PRIM="browse documents" ;;
	2) PRIM="view index" ;;
	3) PRIM="view definition" ;;
	4) PRIM="view task" ;;
	5) PRIM=view ;;
	*) PRIM=refresh ;;
	esac
}

sr_det() { # build_details for sheets 1-5 of a search server
	local i=$1 e=${C_ENG[$CI]}
	case $SHEET in
	1)
		det_head "${J_NAME[$i]}"
		sr_idx_state "$i"
		det_state "$SC" "$SS"
		case ${J_KIND[$i]} in s) det_field kind "data stream" ;; c) det_field kind collection ;; esac
		db_count "${J_DOCS[$i]}"
		[[ -n ${J_DOCS[$i]} ]] && det_field docs "$HN"
		[[ -n ${J_SIZE[$i]} ]] && db_human "${J_SIZE[$i]}" && det_field size "$HB"
		[[ -n ${J_PRI[$i]} ]] && det_field shards "${J_PRI[$i]} primary · ${J_REP[$i]:-0} replica"
		[[ -n ${J_ALIAS[$i]} ]] && det_field aliases "${J_ALIAS[$i]}"
		case $e in
		typesense) [[ -n ${J_INFO[$i]} ]] && det_field sorted "${J_INFO[$i]}" ;;
		meili)
			[[ -n ${J_INFO[$i]} ]] && det_field key "${J_INFO[$i]}"
			[[ -n ${J_INFO2[$i]} ]] && det_field updated "${J_INFO2[$i]/T/ }"
			;;
		esac
		[[ ${J_HEALTH[$i]} == yellow ]] && ((${J_REP[$i]:-0} > 0)) && {
			DL+=("")
			dl_wrap "$TX" "yellow: a replica has no node to live on (one node holds a primary and never its own replica)."
		}
		if [[ ${J_NAME[$i]} == "$CURDB" ]]; then
			det_sub "fields"
			det_field count "${#FD_NAME[@]}"
		fi
		cta_mark
		sr_prim
		dl_cta "$SC" "$SS" "$PRIM"
		dl_keys "v|view" "3|fields"
		;;
	2)
		det_head "${FD_NAME[$i]}"
		det_state g "${FD_TYPE[$i]:-field}"
		det_field index "$CURDB"
		[[ -n ${FD_TYPE[$i]} ]] && det_field type "${FD_TYPE[$i]}"
		sr_flag_notes "${FD_FLAG[$i]}" "$i"
		[[ -n ${FD_INFO[$i]} ]] && db_count "${FD_INFO[$i]}" && det_field docs "$HN have it"
		cta_mark
		sr_prim
		dl_cta g "${FD_TYPE[$i]:-field}" "$PRIM"
		dl_keys "v|view index" "2|indexes"
		;;
	3)
		sr_kind_word "${Y_KIND[$i]}"
		det_head "${Y_NAME[$i]}"
		local yc=g ys=$KW
		[[ ${Y_FLAG[$i]} == *d* ]] && yc=d ys="$KW · built-in"
		det_state "$yc" "$ys"
		case ${Y_KIND[$i]} in
		a) det_field index "${Y_TGT[$i]}" ;;
		t) det_field patterns "${Y_TGT[$i]}" ;;
		n) det_field repo "${Y_TGT[$i]}" ;;
		y | w | g | b) [[ -n ${Y_TGT[$i]} ]] && det_field target "${Y_TGT[$i]}" ;;
		*) [[ -n ${Y_TGT[$i]} ]] && det_field target "${Y_TGT[$i]}" ;;
		esac
		[[ -n ${Y_INFO[$i]} ]] && dl_wrap "$TX" "${Y_INFO[$i]}"
		[[ -n ${Y_INFO2[$i]} ]] && det_field info "${Y_INFO2[$i]}"
		cta_mark
		sr_prim
		dl_cta "$yc" "$ys" "$PRIM"
		dl_keys "v|definition"
		;;
	4)
		sr_task_state "$i"
		det_head "${W_ACT[$i]:-task}"
		det_state "$SC" "$SS"
		det_field id "${W_ID[$i]}"
		[[ -n ${W_TGT[$i]} ]] && det_field target "${W_TGT[$i]}"
		((${W_SECS[$i]:-0} > 0)) && db_dur "${W_SECS[$i]}" && det_field running "$HD"
		if [[ ${W_CAN[$i]} == 1 ]]; then det_field cancel possible; else det_field cancel no; fi
		[[ -n ${W_INFO[$i]} ]] && {
			DL+=("")
			dl_wrap "$TX" "${W_INFO[$i]}"
		}
		cta_mark
		sr_prim
		dl_cta "$SC" "$SS" "$PRIM"
		dl_keys "v|task"
		;;
	5)
		sr_user_state "$i"
		det_head "${V_NAME[$i]}"
		det_state "$SC" "$SS"
		case ${V_KIND[$i]} in u) det_field kind user ;; r) det_field kind role ;; k) det_field kind "API key" ;; esac
		[[ -n ${V_ID[$i]} ]] && det_field id "${V_ID[$i]}"
		if [[ ${V_KIND[$i]} == k ]]; then
			[[ -n ${V_ROLE[$i]} ]] && dl_wrap "$TX" "actions: ${V_ROLE[$i]}"
			[[ -n ${V_TGT[$i]} ]] && dl_wrap "$TX" "on: ${V_TGT[$i]}"
		elif [[ -n ${V_ROLE[$i]} && ${V_KIND[$i]} == r ]]; then
			dl_wrap "$TX" "cluster: ${V_ROLE[$i]}"
		elif [[ -n ${V_ROLE[$i]} ]]; then
			dl_wrap "$TX" "roles: ${V_ROLE[$i]}"
		fi
		[[ -n ${V_INFO[$i]} ]] && dl_wrap "$DI" "${V_INFO[$i]}"
		cta_mark
		sr_prim
		dl_cta "$SC" "$SS" "$PRIM"
		dl_keys "v|view"
		;;
	*)
		det_head "—"
		;;
	esac
}

sr_view_path() { # -> SVP (request lines) and SVT (title) for the selection on sheets 1-5; 1 when none
	local e=${C_ENG[$CI]} n
	SVP="" SVT=""
	if ((SHEET == 2)); then n=$CURDB; else
		sel_gi || return 1
	fi
	case $SHEET in
	1 | 2)
		((SHEET == 1)) && n=${J_NAME[$GI]}
		[[ -n $n ]] || return 1
		sr_urlenc "$n"
		SVT="Index — $n"
		case $e in
		elastic | opensearch) SVP="GET /$UE
GET /$UE/_stats/docs,store,indexing,search?level=indices&filter_path=indices.*.total" ;;
		typesense) SVP="GET /collections/$UE" ;;
		meili) SVP="GET /indexes/$UE
GET /indexes/$UE/settings
GET /indexes/$UE/stats" ;;
		esac
		;;
	3)
		local k=${Y_KIND[$GI]} t
		sr_urlenc "${Y_NAME[$GI]}"
		n=$UE
		sr_urlenc "${Y_TGT[$GI]}"
		t=$UE
		sr_kind_word "$k"
		SVT="$KW — ${Y_NAME[$GI]}"
		case $e:$k in
		typesense:a) SVP="GET /aliases/$n" ;;
		*:a) SVP="GET /_cat/aliases/$n?format=json&h=alias,index,filter,routing.index,routing.search,is_write_index" ;;
		*:t) SVP="GET /_index_template/$n" ;;
		*:c) SVP="GET /_component_template/$n" ;;
		*:p) SVP="GET /_ingest/pipeline/$n" ;;
		elastic:l) SVP="GET /_ilm/policy/$n" ;;
		opensearch:l) SVP="GET /_plugins/_ism/policies/$n" ;;
		*:r) SVP="GET /_snapshot/$n" ;;
		*:n) SVP="GET /_snapshot/$t/$n" ;;
		elastic:y) SVP="GET /_synonyms/$n" ;;
		typesense:y) SVP="GET /synonym_sets/$n" ;;
		typesense:u) SVP="GET /curation_sets/$n" ;;
		typesense:w) SVP="GET /stopwords/$n" ;;
		typesense:e) SVP="GET /presets/$n" ;;
		typesense:k) SVP="GET /analytics/rules/$n" ;;
		meili:y) SVP="GET /indexes/$t/settings/synonyms" ;;
		meili:w) SVP="GET /indexes/$t/settings/stop-words" ;;
		meili:g) SVP="GET /indexes/$t/settings/ranking-rules" ;;
		meili:b) SVP="GET /indexes/$t/settings/embedders" ;;
		meili:m) SVP="GET /webhooks/$n" ;;
		esac
		;;
	4)
		sr_urlenc "${W_ID[$GI]}"
		SVT="Task ${W_ID[$GI]}"
		case $e in meili) SVP="GET /tasks/$UE" ;; *) SVP="GET /_tasks/$UE" ;; esac
		;;
	5)
		sr_urlenc "${V_NAME[$GI]}"
		n=$UE
		sr_urlenc "${V_ID[$GI]}"
		SVT="${V_NAME[$GI]}"
		case $e:${V_KIND[$GI]} in
		elastic:u) SVP="GET /_security/user/$n" ;;
		elastic:r) SVP="GET /_security/role/$n" ;;
		elastic:k) SVP="GET /_security/api_key?id=$UE" ;;
		opensearch:u) SVP="GET /_plugins/_security/api/internalusers/$n" ;;
		opensearch:r) SVP="GET /_plugins/_security/api/roles/$n" ;;
		typesense:k) SVP="GET /keys/$UE" ;;
		meili:k) SVP="GET /keys/$UE" ;;
		esac
		;;
	esac
	[[ -n $SVP ]]
}

sr_show_out() { # idx title requests : the answers, flattened, secrets masked
	local p v n=0
	sr_run "$1" "$3" || {
		printf '%s\n' "$SRM"
		return 1
	}
	sr_ok 0 || {
		printf '%s\n' "$SRM"
		return 1
	}
	printf '%s%s · %s%s\n\n' "$DI" "${C_ENG[$1]}" "$2" "$R"
	while IFS=$'\t' read -r p v; do
		p=${p#[0-9].}
		# Never shown: key values, hashes, passwords.
		case $p in key | *.key | value | *.value | *.hash | hash | *password* | api_key | *.api_key | encoded | *.encoded | token | *.token | *_token) v="***" ;; esac
		[[ -n $p ]] || continue
		printf '%-56s %s\n' "$p" "$v"
		n=$((n + 1))
	done <<<"$SR_FLAT"
	((n)) || printf '%s(an empty answer: nothing set here)%s\n' "$DI" "$R"
	return 0
}

sr_view() { # v on sheets 1-5 of a search server
	sr_view_path || {
		toast "nothing to show here" "$YE"
		return
	}
	term_open "$SVT"
	page sr_show_out "$CI" "$SVT" "$SVP"
	RETURN_SCAN=none
	term_close
}

# The document browser: offset pages like the table browser (dr_rows).
# Elasticsearch / OpenSearch cannot page past index.max_result_window
# (10,000) with from / size: w narrows the documents there.
SR_DOC_AWK='
BEGIN { FS = "\t"; n = 0; cur = "" }
function out() {
	if (cur == "") return
	n++
	nm = (id != "" ? id : "#" (off + n))
	if (xp) { print ""; print "-- " nm; printf "%s", body }
	else print nm "  " line
}
{
	p = $1; v = substr($0, length($1) + 2)
	if (p == tot) { total = v; next }
	if (index(p, pre) != 1) next
	r = substr(p, length(pre) + 1); k = r; sub(/\..*/, "", k); rest = substr(r, length(k) + 2)
	if (k != cur) { out(); cur = k; id = ""; line = ""; body = "" }
	if (idr != "" && rest == idr) { id = v; next }
	if (index(rest, src) != 1) next
	f = substr(rest, length(src) + 1)
	if (pk != "" && f == pk) { if (id == "") id = v; next }
	line = line (line == "" ? "" : "  ·  ") f "=" v
	body = body "  " f ": " v "\n"
}
END { out(); print n "|" total > cf }'

sr_doc_req() { # off lim -> SDQ (method path), SDB (body) for this engine
	local off=$1 lim=$2 q="" s="" f
	case ${C_ENG[$CI]} in
	elastic | opensearch)
		q='{"match_all":{}}'
		if [[ -n $SD_WHERE ]]; then
			sr_jstr "$SD_WHERE"
			q="{\"query_string\":{\"query\":$JS}}"
		fi
		s='"_doc"'
		if [[ -n $SD_ORDER ]]; then
			s=""
			for f in ${SD_ORDER//,/ }; do
				case $f in *:desc) s+="{\"${f%:desc}\":\"desc\"}," ;; *:asc) s+="{\"${f%:asc}\":\"asc\"}," ;; *) s+="{\"$f\":\"asc\"}," ;; esac
			done
			s+='"_doc"'
		fi
		SDQ="POST /$SD_UE/_search?filter_path=hits.total.value,hits.hits._id,hits.hits._source"
		SDB="{\"from\":$off,\"size\":$lim,\"track_total_hits\":true,\"sort\":[$s],\"query\":$q}"
		;;
	typesense)
		SDQ="GET /collections/$SD_UE/documents/search?q=*&offset=$off&limit=$lim"
		[[ -n $SD_WHERE ]] && sr_urlenc "$SD_WHERE" && SDQ+="&filter_by=$UE"
		[[ -n $SD_ORDER ]] && sr_urlenc "$SD_ORDER" && SDQ+="&sort_by=$UE"
		SDB=""
		;;
	meili)
		SDQ="POST /indexes/$SD_UE/documents/fetch"
		SDB="{\"offset\":$off,\"limit\":$lim"
		[[ -n $SD_WHERE ]] && sr_jstr "$SD_WHERE" && SDB+=",\"filter\":$JS"
		if [[ -n $SD_ORDER ]]; then
			s=""
			for f in ${SD_ORDER//,/ }; do s+="${s:+,}\"$f\""; done
			SDB+=",\"sort\":[$s]"
		fi
		SDB+="}"
		;;
	esac
}

sr_doc_fetch() { # off lim out-file count-file : one page -> formatted lines; 1 with the reason on stdout
	local tmp rc m p pre src idr="" pk="" tot
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || {
		echo "no temp file"
		return 1
	}
	sr_doc_req "$1" "$2"
	m=${SDQ%% *} p=${SDQ#* }
	if [[ -n $SDB ]]; then
		printf '%s' "$SDB" | ut_tmo "$DB_TMO" sr_http "$CI" 1 "$m" "$p" 1 >"$tmp" 2>"$tmp.e"
	else
		ut_tmo "$DB_TMO" sr_http "$CI" 1 "$m" "$p" 0 </dev/null >"$tmp" 2>"$tmp.e"
	fi
	rc=$?
	SR_ERR=$(<"$tmp.e")
	sr_split "$tmp"
	rm -f "$tmp" "$tmp.e"
	if ((! SR_DONE)) || ((${#SR_C[@]} == 0)); then
		echo "${SR_ERR:-no complete answer from the server (exit $rc)}"
		return 1
	fi
	SR_FLAT=$(sr_flat) || {
		echo "this folder has no lib/util.sh (JSON reader)"
		return 1
	}
	sr_ok 0 || {
		echo "$SRM"
		return 1
	}
	case ${C_ENG[$CI]} in
	elastic | opensearch) pre=0.hits.hits. src=_source. idr=_id tot=0.hits.total.value ;;
	typesense) pre=0.hits. src=document. pk=id tot=0.found ;;
	meili) pre=0.results. src="" pk=$SD_PK tot=0.total ;;
	esac
	printf '%s\n' "$SR_FLAT" | LC_ALL=C awk -v pre="$pre" -v src="$src" -v idr="$idr" -v pk="$pk" -v tot="$tot" \
		-v xp="$SD_EXP" -v off="$1" -v cf="$4" "$SR_DOC_AWK" >"$3"
}

sr_doc_count() { # -> SD_N, the documents that match; 1 when it did not answer
	local f="$BG_DIR/sd.n" n t
	sr_doc_fetch 0 0 /dev/null "$f" >/dev/null || return 1
	IFS='|' read -r n t <"$f"
	[[ $t =~ ^[0-9]+$ ]] || return 1
	SD_N=$t
}

sr_doc_page() { # op cursor : a block source (lib "The viewer")
	local off=0 lim=$SD_LIM n t f="$BG_DIR/sd.n" o="$BG_DIR/sd.out" of=""
	case $1 in
	next) off=$2 ;;
	prev)
		off=$(($2 - SD_LIM))
		((off < 0)) && lim=$2 off=0
		;;
	last)
		sr_doc_count || {
			echo "no document count within ${DB_TMO}s (DB_TMO) — w narrows the documents"
			return 1
		}
		off=$((SD_N > 0 ? (SD_N - 1) / SD_LIM * SD_LIM : 0))
		;;
	esac
	if [[ ${C_ENG[$CI]} == elastic || ${C_ENG[$CI]} == opensearch ]] && ((off + lim > 10000)); then
		((off >= 10000)) && {
			echo "past 10,000 documents (index.max_result_window): w narrows them"
			return 1
		}
		lim=$((10000 - off))
	fi
	: >"$f"
	sr_doc_fetch "$off" "$lim" "$o" "$f" || return 1
	IFS='|' read -r n t <"$f"
	[[ $n =~ ^[0-9]+$ ]] || return 1
	[[ $t =~ ^[0-9]+$ ]] && SD_N=$t
	if [[ $1 == first ]]; then
		printf '%s%s %s%s%s%s\n\n' "$DI" "${C_ENG[$CI]}" "$SD_IDX" "${SD_WHERE:+ · filter: $SD_WHERE}" "${SD_ORDER:+ · order: $SD_ORDER}" "$R"
	fi
	cat "$o"
	PB_A=$off PB_Z=$((off + n)) PB_H=$((off == 0)) PB_T=$((n < lim || off + n >= SD_N))
	((SD_N > 0)) && of=" of $SD_N"
	if ((n)); then PB_LAB="documents $((off + 1))-$PB_Z$of"; else PB_LAB="no documents${SD_WHERE:+ match}"; fi
	return 0
}

sr_doc_key() { # key : the browser's own keys -> 0 = read again
	local was hint
	case $1 in
	w)
		case ${C_ENG[$CI]} in
		elastic | opensearch) hint="query (Lucene) — such as  price:>2 AND name:dune" ;;
		typesense) hint="filter_by — such as  year:>1900 && genre:=fiction" ;;
		meili) hint="filter (filterable fields) — such as  year > 1900" ;;
		esac
		act_edit 0 "${hint}${SD_WHERE:+ (now: $SD_WHERE)} · empty: all" "" || return 1
		was=$SD_WHERE
		;;
	o)
		act_edit 0 "order — such as  year:desc,title:asc${SD_ORDER:+ (now: $SD_ORDER)} · empty: none" "" || return 1
		[[ -z $AE_VAL || $AE_VAL =~ ^[A-Za-z0-9_.@-]+(:(asc|desc))?(,[A-Za-z0-9_.@-]+(:(asc|desc))?)*$ ]] || {
			PB_NOTE="field:asc or field:desc, comma-separated"
			return 1
		}
		was=$SD_ORDER
		;;
	x)
		SD_EXP=$((! SD_EXP))
		return 0
		;;
	c)
		if sr_doc_count; then PB_NOTE="✔ $SD_N documents${SD_WHERE:+ match}"; else PB_NOTE="✖ no count within ${DB_TMO}s (DB_TMO)"; fi
		return 1
		;;
	*) return 2 ;;
	esac
	[[ $AE_VAL == "$was" ]] && return 1
	if [[ $1 == w ]]; then SD_WHERE=$AE_VAL SD_N=0; else SD_ORDER=$AE_VAL; fi
	return 0
}

sr_docs() { # Enter on INDEXES : the documents in the viewer, a page at a time
	sel_gi || return
	local SD_IDX=${J_NAME[$GI]} SD_UE SD_WHERE="" SD_ORDER="" SD_EXP=0 SD_N=${J_DOCS[$GI]:-0} SD_PK=${J_INFO[$GI]:-} SD_LIM=$DB_ROWS
	((SD_LIM > 250)) && SD_LIM=250 # typesense's most per page
	[[ $SD_N =~ ^[0-9]+$ ]] || SD_N=0
	[[ ${C_ENG[$CI]} == meili ]] || SD_PK=""
	sr_urlenc "$SD_IDX"
	SD_UE=$UE
	term_open "Documents — $SD_IDX"
	PB_KEYFN=sr_doc_key PB_HINT="w filter · o order · x expand · c count"
	page_blocks sr_doc_page
	RETURN_SCAN=none
	term_close
}

sr_activate() { # Enter on sheets 1-5 of a search server (a row is selected)
	case $SHEET in
	1) sr_docs ;;
	*) sr_view ;;
	esac
}

# --- S3: objects, tasks, users (read-only) ---------------------------------------------
#   Y|kind|name|target|info|info2|flags   OBJECTS; flags d = built-in / managed
#       kinds: a alias  t index template  c component template  p ingest pipeline
#       l lifecycle policy (ILM / ISM)  r snapshot repository  n snapshot
#       y synonyms  u curation  w stop words  e preset  g ranking rule
#       b embedder  m webhook
#   W|id|action|state|secs|target|info|cancellable   TASKS
#   V|kind|name|id|roles|targets|state|info   USERS: u user, r role, k API key
#   M|unote|text   why USERS is empty (security off, no permission)
# Key values (meili's `key`, a key's `value`), hashes and passwords are never
# kept: the parsers skip them and every view masks them.
Y_KIND=() Y_NAME=() Y_TGT=() Y_INFO=() Y_INFO2=() Y_FLAG=()
W_ID=() W_ACT=() W_ST=() W_SECS=() W_TGT=() W_INFO=() W_CAN=()
V_KIND=() V_NAME=() V_ID=() V_ROLE=() V_TGT=() V_ST=() V_INFO=()
SR_UNOTE=""
SR_YKINDS="a t c p l r n y u w e k g b m"
SR_OKIND="" SR_OKIND_FOR="" # f on OBJECTS: one kind only, for this server

sr_reset_tasks() { W_ID=() W_ACT=() W_ST=() W_SECS=() W_TGT=() W_INFO=() W_CAN=(); }
sr_reset_more() {
	Y_KIND=() Y_NAME=() Y_TGT=() Y_INFO=() Y_INFO2=() Y_FLAG=()
	V_KIND=() V_NAME=() V_ID=() V_ROLE=() V_TGT=() V_ST=() V_INFO=()
	SR_UNOTE=""
	sr_reset_tasks
}

sr_kind_word() { # object kind -> KW (word) KWU (heading)
	case $1 in
	a) KW=alias KWU=ALIASES ;;
	t) KW="index template" KWU="INDEX TEMPLATES" ;;
	c) KW="component template" KWU="COMPONENT TEMPLATES" ;;
	p) KW="ingest pipeline" KWU=PIPELINES ;;
	l) KW="lifecycle policy" KWU="LIFECYCLE POLICIES" ;;
	r) KW="snapshot repository" KWU=REPOSITORIES ;;
	n) KW=snapshot KWU=SNAPSHOTS ;;
	y) KW=synonyms KWU=SYNONYMS ;;
	u) KW=curation KWU=CURATION ;;
	w) KW="stop words" KWU="STOP WORDS" ;;
	e) KW=preset KWU=PRESETS ;;
	k) KW="analytics rule" KWU="ANALYTICS RULES" ;;
	g) KW="ranking rule" KWU="RANKING RULES" ;;
	b) KW=embedder KWU=EMBEDDERS ;;
	m) KW=webhook KWU=WEBHOOKS ;;
	u*) KW=user KWU=USERS ;;
	*) KW=object KWU=OBJECTS ;;
	esac
}

sr_more_rq() { # engine mode -> SRQ (request lines) and SRL (their labels), objects / tasks / users
	SRQ="" SRL=()
	local l
	sr_q() { SRQ+="$2"$'\n' && SRL+=("$1"); }
	if [[ $2 == sess ]]; then
		case $1 in
		elastic | opensearch) sr_q task "GET /_tasks?detailed=true&group_by=none&filter_path=tasks.node,tasks.id,tasks.action,tasks.running_time_in_nanos,tasks.cancellable,tasks.description,tasks.parent_task_id" ;;
		meili) sr_q task "GET /tasks?limit=100" ;;
		esac
		return 0
	fi
	case $1 in
	elastic | opensearch)
		sr_q itpl "GET /_index_template?filter_path=index_templates.name,index_templates.index_template.index_patterns,index_templates.index_template.data_stream,index_templates.index_template._meta.managed"
		sr_q ctpl "GET /_component_template?filter_path=component_templates.name,component_templates.component_template._meta.managed"
		sr_q pipe "GET /_ingest/pipeline?filter_path=*.description,*._meta.managed"
		if [[ $1 == elastic ]]; then
			sr_q ilm "GET /_ilm/policy?filter_path=*.modified_date,*.policy._meta.managed"
		else
			sr_q ism "GET /_plugins/_ism/policies?filter_path=policies._id,policies.policy.description"
		fi
		sr_q repo "GET /_snapshot"
		[[ $1 == elastic ]] && sr_q snap "GET /_snapshot/_all/_all?verbose=false&filter_path=snapshots.snapshot,snapshots.repository,snapshots.state,snapshots.indices"
		[[ $1 == elastic ]] && sr_q syn "GET /_synonyms"
		sr_q task "GET /_tasks?detailed=true&group_by=none&filter_path=tasks.node,tasks.id,tasks.action,tasks.running_time_in_nanos,tasks.cancellable,tasks.description,tasks.parent_task_id"
		if [[ $1 == elastic ]]; then
			sr_q user "GET /_security/user?filter_path=*.roles,*.enabled,*.full_name,*.metadata._reserved"
			sr_q role "GET /_security/role?filter_path=*.metadata._reserved,*.cluster"
			sr_q key "GET /_security/api_key?filter_path=api_keys.id,api_keys.name,api_keys.username,api_keys.invalidated,api_keys.expiration"
		else
			sr_q osuser "GET /_plugins/_security/api/internalusers"
			sr_q osrole "GET /_plugins/_security/api/roles"
		fi
		;;
	typesense)
		sr_q tsyn "GET /synonym_sets"
		sr_q tcur "GET /curation_sets"
		sr_q tstop "GET /stopwords"
		sr_q tpre "GET /presets"
		sr_q tana "GET /analytics/rules"
		sr_q tkey "GET /keys"
		;;
	meili)
		sr_q mhook "GET /webhooks"
		sr_q task "GET /tasks?limit=100"
		sr_q mkey "GET /keys?limit=1000"
		;;
	esac
	unset -f sr_q
}

sr_more() { # idx mode -> the Y / W / V rows (and M|unote)
	local i=$1 e=${C_ENG[$1]} n p v r k l base=0 a b
	sr_more_rq "$e" "$2"
	[[ -n $SRQ ]] || return 0
	sr_run "$i" "${SRQ%$'\n'}" || {
		[[ $2 == sess ]] || printf 'E|%s\n' "${SRM//|/!}"
		return 0
	}
	# Rows are gathered per answer (sparse arrays by item number), then printed.
	local -a s1 s2 s3 s4 s5 s6 s7 repos=()
	local cur=-1 lab note=""
	sr_flush() { # the gathered rows of answer $cur
		local j
		# dot-named templates belong to the stack: built-in
		[[ $lab == itpl || $lab == ctpl ]] && for j in ${!s1[@]}; do [[ ${s1[j]} == .* ]] && s4[j]=1; done
		case $lab in
		itpl) for j in ${!s1[@]}; do printf 'Y|t|%s|%s|%s||%s\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:+data stream}" "${s4[j]:+d}"; done ;;
		ctpl) for j in ${!s1[@]}; do printf 'Y|c|%s||||%s\n' "${s1[j]}" "${s4[j]:+d}"; done ;;
		pipe | ilm)
			local kp=l
			[[ $lab == pipe ]] && kp=p
			for j in ${!s1[@]}; do printf 'Y|%s|%s||%s||%s\n' "$kp" "${s1[j]}" "${s2[j]:-}" "${s4[j]:+d}"; done
			;;
		ism) for j in ${!s1[@]}; do printf 'Y|l|%s||%s||\n' "${s1[j]}" "${s2[j]:-}"; done ;;
		repo) for j in ${!s1[@]}; do
			printf 'Y|r|%s||%s||\n' "${s1[j]}" "${s2[j]:-}"
			repos[${#repos[@]}]=${s1[j]}
		done ;;
		snap) for j in ${!s1[@]}; do printf 'Y|n|%s|%s|%s|%s|\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:-}" "${s4[j]:+${s4[j]} indexes}"; done ;;
		syn | tsyn | tcur | tstop | tpre | tana)
			local kk=y
			case $lab in tcur) kk=u ;; tstop) kk=w ;; tpre) kk=e ;; tana) kk=k ;; esac
			for j in ${!s1[@]}; do printf 'Y|%s|%s|%s|%s||\n' "$kk" "${s1[j]}" "${s2[j]:-}" "${s3[j]:-}"; done
			;;
		mhook) for j in ${!s1[@]}; do printf 'Y|m|%s||%s||\n' "${s1[j]}" "${s2[j]:-}"; done ;;
		task) for j in ${!s1[@]}; do
			# our own listing request is not news; persistent tasks ([c]) run for ever
			[[ ${s2[j]:-} == cluster:monitor/tasks/lists* ]] && continue
			[[ ${s2[j]:-} == *'[c]' ]] && s3[j]=persistent s7[j]=""
			printf 'W|%s|%s|%s|%s|%s|%s|%s\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:-}" "${s4[j]:-}" "${s5[j]:-}" "${s6[j]:-}" "${s7[j]:-}"
		done ;;
		user | osuser) for j in ${!s1[@]}; do printf 'V|u|%s||%s||%s|\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:-${s4[j]:-on}}"; done ;;
		role | osrole) for j in ${!s1[@]}; do printf 'V|r|%s||%s||%s|\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:-}"; done ;;
		key | tkey | mkey) for j in ${!s1[@]}; do printf 'V|k|%s|%s|%s|%s|%s|%s\n' "${s1[j]}" "${s2[j]:-}" "${s3[j]:-}" "${s4[j]:-}" "${s5[j]:-on}" "${s6[j]:-}"; done ;;
		esac
		s1=() s2=() s3=() s4=() s5=() s6=() s7=()
	}
	while IFS=$'\t' read -r p v; do
		v=${v//|/!}
		n=${p%%.*}
		r=${p#*.}
		[[ $n =~ ^[0-9]+$ ]] || continue
		if ((n != cur)); then
			((cur >= 0)) && sr_flush
			cur=$n lab=${SRL[$n]:-}
			if ! sr_ok "$n"; then
				case $lab in user | role | key | osuser | osrole | tkey | mkey) [[ -n $note ]] || note=$SRM ;; esac
				lab=skip
			fi
		fi
		case $lab in
		itpl)
			r=${r#index_templates.} a=${r%%.*} k=${r#*.}
			case $k in name) s1[a]=$v ;; index_template.index_patterns.*) s2[a]+="${s2[a]:+ }$v" ;; index_template.data_stream.*) s3[a]=1 ;; index_template._meta.managed) [[ $v == true ]] && s4[a]=1 ;; esac
			;;
		ctpl)
			r=${r#component_templates.} a=${r%%.*} k=${r#*.}
			case $k in name) s1[a]=$v ;; component_template._meta.managed) [[ $v == true ]] && s4[a]=1 ;; esac
			;;
		pipe | ilm)
			# {name: {...}}: names can hold dots, so the last part decides.
			case $r in
			*.description) a=${r%.description} ;;
			*.policy._meta.managed) a=${r%.policy._meta.managed} ;;
			*._meta.managed) a=${r%._meta.managed} ;;
			*.modified_date) a=${r%.modified_date} ;;
			*) continue ;;
			esac
			[[ $a == .* ]] && continue
			b=-1
			for k in ${!s1[@]}; do [[ ${s1[k]} == "$a" ]] && b=$k; done
			((b < 0)) && b=${#s1[@]} && s1[b]=$a
			case $r in *.description) s2[b]=$v ;; *.modified_date) s2[b]="changed ${v%%.*}" ;; *managed) [[ $v == true ]] && s4[b]=1 ;; esac
			;;
		ism)
			r=${r#policies.} a=${r%%.*} k=${r#*.}
			case $k in _id) s1[a]=$v ;; policy.description) s2[a]=$v ;; esac
			;;
		repo)
			a=${r%%.*} k=${r#*.}
			[[ $k == type ]] || continue
			s1[${#s1[@]}]=$a
			s2[$((${#s1[@]} - 1))]=$v
			;;
		snap)
			r=${r#snapshots.} a=${r%%.*} k=${r#*.}
			case $k in snapshot) s1[a]=$v ;; repository) s2[a]=$v ;; state) s3[a]=$v ;; indices.*) s4[a]=$((${s4[a]:-0} + 1)) ;; esac
			;;
		syn)
			r=${r#results.} a=${r%%.*} k=${r#*.}
			case $k in synonyms_set) s1[a]=$v ;; count) s3[a]="$v rules" ;; esac
			;;
		tsyn | tcur)
			a=${r%%.*} k=${r#*.}
			case $k in name) s1[a]=$v ;; items.*.id) s3[a]=$((${s3[a]%% *} + 1))" items" ;; esac
			;;
		tstop)
			r=${r#stopwords.} a=${r%%.*} k=${r#*.}
			case $k in id) s1[a]=$v ;; locale) s2[a]=$v ;; stopwords.*) s3[a]=$((${s3[a]%% *} + 1))" words" ;; esac
			;;
		tpre)
			r=${r#presets.} a=${r%%.*} k=${r#*.}
			case $k in name) s1[a]=$v ;; value.collection) s2[a]=$v ;; esac
			;;
		tana)
			a=${r%%.*} k=${r#*.}
			case $k in name) s1[a]=$v ;; type) s3[a]=$v ;; collection | params.destination.collection) s2[a]=$v ;; esac
			;;
		mhook)
			r=${r#results.} a=${r%%.*} k=${r#*.}
			case $k in uuid) s1[a]=$v ;; url) s2[a]=$v ;; esac
			;;
		task)
			case $e in
			meili)
				r=${r#results.} a=${r%%.*} k=${r#*.}
				case $k in
				uid) s1[a]=$v ;;
				type) s2[a]=$v ;;
				status) s3[a]=$v ;;
				indexUid) s5[a]=$v ;;
				duration) s6[a]=${s6[a]:+${s6[a]} · }$v ;;
				enqueuedAt) s6[a]="${v%%.*}${s6[a]:+ · ${s6[a]}}" ;;
				error.message) s6[a]="${s6[a]:+${s6[a]} · }$v" ;;
				esac
				[[ ${s3[a]:-} == enqueued || ${s3[a]:-} == processing ]] && s7[a]=1
				;;
			*)
				r=${r#tasks.} a=${r%%.*} k=${r#*.}
				case $k in
				node) s1[a]="$v:${s1[a]#*:}" ;;
				id) s1[a]="${s1[a]%%:*}:$v" ;;
				action) s2[a]=$v ;;
				running_time_in_nanos) s4[a]=$((${v%%.*} / 1000000000)) ;;
				cancellable) [[ $v == true ]] && s7[a]=1 ;;
				description) s6[a]=$v ;;
				parent_task_id) s5[a]="child of $v" ;;
				esac
				s3[a]=running
				;;
			esac
			;;
		user)
			a=${r%%.*} k=${r#*.}
			b=-1
			for l in ${!s1[@]}; do [[ ${s1[l]} == "$a" ]] && b=$l; done
			((b < 0)) && b=${#s1[@]} && s1[b]=$a
			case $k in roles.*) s2[b]+="${s2[b]:+ }$v" ;; enabled) [[ $v == false ]] && s3[b]=off ;; metadata._reserved) [[ $v == true ]] && s4[b]=reserved ;; full_name) ;; esac
			;;
		osuser)
			a=${r%%.*} k=${r#*.}
			b=-1
			for l in ${!s1[@]}; do [[ ${s1[l]} == "$a" ]] && b=$l; done
			((b < 0)) && b=${#s1[@]} && s1[b]=$a
			case $k in backend_roles.* | opendistro_security_roles.*) s2[b]+="${s2[b]:+ }$v" ;; reserved) [[ $v == true ]] && s4[b]=reserved ;; hidden) [[ $v == true ]] && s3[b]=hidden ;; esac
			;;
		role | osrole)
			a=${r%%.*} k=${r#*.}
			b=-1
			for l in ${!s1[@]}; do [[ ${s1[l]} == "$a" ]] && b=$l; done
			((b < 0)) && b=${#s1[@]} && s1[b]=$a
			case $k in metadata._reserved | reserved | static) [[ $v == true ]] && s3[b]=reserved ;; cluster.* | cluster_permissions.*) s2[b]+="${s2[b]:+ }$v" ;; esac
			;;
		key)
			r=${r#api_keys.} a=${r%%.*} k=${r#*.}
			case $k in id) s2[a]=$v ;; name) s1[a]=$v ;; username) s3[a]=$v ;; invalidated) [[ $v == true ]] && s5[a]=invalidated ;; expiration) s6[a]="expires $v" ;; esac
			[[ -n ${s1[a]:-} ]] || s1[a]="(no name)"
			;;
		tkey)
			r=${r#keys.} a=${r%%.*} k=${r#*.}
			case $k in
			id) s2[a]=$v && [[ -n ${s1[a]:-} ]] || s1[a]="key $v" ;;
			description) s1[a]=$v ;;
			actions.*) s3[a]+="${s3[a]:+ }$v" ;;
			collections.*) s4[a]+="${s4[a]:+ }$v" ;;
			value_prefix) s6[a]="${v}…" ;;
			esac
			;;
		mkey)
			r=${r#results.} a=${r%%.*} k=${r#*.}
			case $k in
			name) s1[a]=$v ;;
			uid) s2[a]=$v && [[ -n ${s1[a]:-} ]] || s1[a]=$v ;;
			actions.*) s3[a]+="${s3[a]:+ }$v" ;;
			indexes.*) s4[a]+="${s4[a]:+ }$v" ;;
			description) s6[a]=$v ;;
			key) ;; # the key itself is never kept
			esac
			;;
		esac
	done <<<"$SR_FLAT"
	((cur >= 0)) && sr_flush
	unset -f sr_flush
	[[ -n $note ]] && printf 'M|unote|%s\n' "${note//|/!}"
	# OpenSearch lists snapshots one repository at a time.
	if [[ $e == opensearch && ${#repos[@]} -gt 0 && $2 != sess ]]; then
		SRQ=""
		for r in "${repos[@]}"; do
			sr_urlenc "$r"
			SRQ+="GET /_cat/snapshots/$UE?format=json&h=id,status,indices"$'\n'
		done
		if sr_run "$i" "${SRQ%$'\n'}"; then
			s1=() s2=() s3=() s4=()
			while IFS=$'\t' read -r p v; do
				n=${p%%.*} r=${p#*.} a=${r%%.*} k=${r#*.}
				[[ $n =~ ^[0-9]+$ && $a =~ ^[0-9]+$ ]] || continue
				b=$((n * 100000 + a))
				s2[b]=${repos[n]}
				case $k in id) s1[b]=${v//|/!} ;; status) s3[b]=$v ;; indices) s4[b]=$v ;; esac
			done <<<"$SR_FLAT"
			for b in ${!s1[@]}; do printf 'Y|n|%s|%s|%s|%s indexes|\n' "${s1[b]}" "${s2[b]}" "${s3[b]:-}" "${s4[b]:-?}"; done
		fi
	fi
	return 0
}

sr_apply_more() { # tag a b c … : Y / W / V into the arrays
	case $1 in
	Y) Y_KIND+=("$2") Y_NAME+=("$3") Y_TGT+=("$4") Y_INFO+=("$5") Y_INFO2+=("$6") Y_FLAG+=("$7") ;;
	W) W_ID+=("$2") W_ACT+=("$3") W_ST+=("$4") W_SECS+=("${5:-0}") W_TGT+=("$6") W_INFO+=("$7") W_CAN+=("${8%%|*}") ;;
	V) V_KIND+=("$2") V_NAME+=("$3") V_ID+=("$4") V_ROLE+=("$5") V_TGT+=("$6") V_ST+=("$7") V_INFO+=("$8") ;;
	esac
}

sr_task_state() { # W index -> SS / SC
	SS=${W_ST[$1]} SC=g
	case $SS in
	failed) SC=r ;;
	canceled | persistent) SC=d ;;
	succeeded) SC=g SS=done ;;
	enqueued) SC=y SS=queued ;;
	running | processing)
		SC=g
		db_dur "${W_SECS[$1]}"
		[[ ${C_ENG[$CI]} == meili ]] || SS=$HD
		((W_SECS[$1] >= 60)) && SC=y
		((W_SECS[$1] >= 600)) && SC=r
		;;
	esac
}

sr_user_state() { # V index -> SS / SC
	SS=${V_ST[$1]:-on} SC=g
	case $SS in
	off | invalidated | hidden) SC=d ;;
	reserved) SC=y SS=built-in ;;
	esac
	[[ ${V_KIND[$1]} == r && -z ${V_ST[$1]} ]] && SS=role
}

# --- S4: index and document actions, JSONL import / export ------------------------------
# Every write goes through sr_do (one request on an action screen, shown as
# "METHOD /path" by cmd_label) and is refused in read-only mode (W). A drop
# needs the typed name; system names (".…"), patterns and _all are refused.

# A raw JSON reader for bulk data (the flattener loses the documents' own
# JSON). Reads one sr_http answer; mode arr prints each element of the array
# at path `arr` on its own line, bulk the same as Elasticsearch bulk pairs
# (from _id / _source), lines copies a JSONL body, one prints the value at path
# `one`, obj the top-level object without the keys in `drop` (space list).
# cf / sf get the count and the value at `sidp`; ef the reason when the
# answer is not 2xx (exit 2) or incomplete (exit 3).
SR_JX_AWK='
function ev(c, e,   p, v) {
	p = cp[c] key[c]
	v = substr(body, vs[c], e - vs[c] + 1)
	if (arr != "" && typ[c] == "a" && cp[c] == arr ".") {
		if (mode == "bulk") {
			if (eid != "") printf "{\"index\":{\"_id\":%s}}\n%s\n", eid, esrc
			else printf "{\"index\":{}}\n%s\n", esrc
			eid = ""
			esrc = "{}"
		} else print v
		cnt++
	} else if (mode == "bulk" && c >= 2 && typ[c] == "o" && typ[c - 1] == "a" && cp[c - 1] == arr ".") {
		if (key[c] == "_id") eid = v
		else if (key[c] == "_source") esrc = v
	}
	if (one != "" && p == one) print v
	if (sidp != "" && p == sidp) sid = v
	if (mode == "obj" && c == 1 && !(key[1] in DROP)) kept = kept (kept != "" ? "," : "") substr(body, mk, e - mk + 1)
}
function parse(   n, i, ch, d, ins, isk, ks, k, lit) {
	n = length(body)
	d = 0
	typ[0] = "r"
	esrc = "{}"
	for (i = 1; i <= n; i++) {
		ch = substr(body, i, 1)
		if (ins) {
			if (ch == "\\") { i++; continue }
			if (ch == "\"") {
				ins = 0
				if (isk) k = substr(body, ks + 1, i - ks - 1)
				else ev(d, i)
			}
			continue
		}
		if (lit) {
			if (ch !~ /[],}: \t\r\n]/) continue
			lit = 0
			ev(d, i - 1)
		}
		if (ch == "\"") {
			ins = 1
			if (typ[d] == "o" && expk[d]) { isk = 1; ks = i; if (d == 1) mk = i } else { isk = 0; vs[d] = i }
			continue
		}
		if (ch == "{" || ch == "[") {
			vs[d] = i
			d++
			typ[d] = (ch == "{") ? "o" : "a"
			expk[d] = (ch == "{")
			key[d] = (ch == "[") ? 0 : ""
			cp[d] = (d == 1) ? "" : cp[d - 1] key[d - 1] "."
			continue
		}
		if (ch == "}" || ch == "]") { d--; ev(d, i); continue }
		if (ch == ":") { key[d] = k; expk[d] = 0; continue }
		if (ch == ",") { if (typ[d] == "o") expk[d] = 1; else key[d]++; continue }
		if (ch ~ /[ \t\r\n]/) continue
		lit = 1
		vs[d] = i
	}
}
/^__DBH__ / { code = substr($0, 9); done = 1; exit }
{
	sub(/\r$/, "")
	if (mode == "lines") { if ($0 != "") { print; cnt++ }; if (!first) first = $0 }
	else body = body $0 "\n"
}
END {
	if (!done) { print "no complete answer from the server" > ef; exit 3 }
	if (code !~ /^2/) { print "HTTP " code ": " substr((mode == "lines") ? first : body, 1, 300) > ef; exit 2 }
	if (mode != "lines") {
		split(drop, dl, " ")
		for (j in dl) DROP[dl[j]] = 1
		parse()
	}
	if (mode == "obj") print "{" kept "}"
	if (cf != "") print cnt + 0 > cf
	if (sf != "") print sid > sf
}'

sr_rw() { # 0 when writes are allowed; else a toast (read-only mode)
	((DB_READONLY)) || return 0
	toast "read-only mode (W) — nothing is changed" "$YE"
	return 1
}

sr_name_ok() { # engine name : 0 for a name a new index / collection may take (else SRM)
	SRM=""
	case $1 in
	elastic | opensearch) [[ $2 =~ ^[a-z0-9][a-z0-9._-]{0,254}$ ]] || SRM="lower case letters, digits and . _ - (a letter or digit first)" ;;
	meili) [[ $2 =~ ^[A-Za-z0-9_-]+$ ]] && ((${#2} <= 400)) || SRM="letters, digits, _ and - only" ;;
	*) [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,254}$ ]] || SRM="letters, digits and . _ - only" ;;
	esac
	[[ -z $SRM ]]
}

sr_target_ok() { # name : 0 when a destructive call may name it (else a toast)
	case $1 in
	"" | .* | _all | *[*?,]*)
		toast "${1:-nothing}: a system name or a pattern — refused" "$YE"
		return 1
		;;
	esac
}

sr_has_index() { # name : 0 when INDEXES lists it
	local x
	for x in ${J_NAME[@]+"${J_NAME[@]}"}; do [[ $x == "$1" ]] && return 0; done
	return 1
}

sr_req() { # idx method path [body-file] [content-type] -> SR_B / SR_C / SR_FLAT; 0 for 2xx, else 1 with SRM
	local tmp rc b=0 bf=${4:-}
	SRM="" SR_ERR="" SR_FLAT=""
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || {
		SRM="no temp file"
		return 1
	}
	if [[ -n $bf ]]; then b=1; else bf=/dev/null; fi
	if ((DB_QTMO > 0)); then
		ut_tmo "$DB_QTMO" sr_http "$1" 1 "$2" "$3" "$b" "${5:-}" <"$bf" >"$tmp" 2>"$tmp.e"
	else
		sr_http "$1" 1 "$2" "$3" "$b" "${5:-}" <"$bf" >"$tmp" 2>"$tmp.e"
	fi
	rc=$?
	SR_ERR=$(<"$tmp.e")
	SR_ERR=${SR_ERR//$'\r'/}
	sr_split "$tmp"
	rm -f "$tmp" "$tmp.e"
	if ((! SR_DONE)) || ((${#SR_C[@]} == 0)); then
		SRM=${SR_ERR%%$'\n'*}
		[[ -n $SRM ]] || SRM="no complete answer from the server (exit $rc)"
		return 1
	fi
	# A JSONL answer (typesense import) is no JSON value: the caller reads SR_B.
	if [[ ${SR_B[0]} == *$'\n'"{"* ]]; then
		[[ ${SR_C[0]} == 2[0-9][0-9] ]] && return 0
		SRM="HTTP ${SR_C[0]}: ${SR_B[0]%%$'\n'*}"
		return 1
	fi
	SR_FLAT=$(sr_flat) || {
		SRM="this folder has no lib/util.sh (JSON reader)"
		return 1
	}
	sr_ok 0
}

sr_req_out() { # idx method path [body-file] [content-type] : sr_req, then the answer in short (run_shown)
	local p v n=0
	SR_TASK=""
	sr_req "$@" || {
		printf '  %s%s%s\n' "$RE" "$SRM" "$R"
		return 1
	}
	while IFS=$'\t' read -r p v; do
		[[ -n $p ]] || continue
		p=${p#0.}
		case $p in key | *.key | value | *.value | *password* | hash | *.hash | api_key | encoded | token | *.token | *_token) v="***" ;; esac
		[[ $p == taskUid || $p == task ]] && SR_TASK=$v
		n=$((n + 1))
		((n <= 12)) && printf '  %-36s %s\n' "$p" "${v:0:80}"
	done <<<"$SR_FLAT"
	((n > 12)) && printf '  %s… %s more%s\n' "$DI" $((n - 12)) "$R"
	((n)) || printf '  ok\n'
	return 0
}

sr_closed() { # text : term_close for a finished write; a queued one names its task
	if ((RC)); then
		term_close "$1: failed" "$RE"
	elif [[ -n ${SR_TASK:-} ]]; then
		term_close "$1: queued as task $SR_TASK — TASKS shows how it ends" "$GR"
	else
		term_close "$1: done" "$GR"
	fi
}

sr_do() { # method path [body] [content-type] : one request on an action screen -> RC (0 = 2xx)
	local bf=""
	if [[ -n ${3:-} ]]; then
		bg_dir || return 1
		bf="$BG_DIR/sr.body"
		printf '%s' "$3" >"$bf" || return 1
		((${#3} <= 400 && ! ${SR_SECRET:-0})) && printf '  %s%s%s\n' "$DI" "$3" "$R"
	fi
	run_shown sr_req_out "$CI" "$1" "$2" "$bf" "${4:-}"
	[[ -n $bf ]] && rm -f -- "$bf"
	return "$RC"
}

sr_new_index() { # i on INDEXES
	sr_rw || return
	local e=${C_ENG[$CI]} n pk f body a w=index
	[[ $e == typesense ]] && w=collection
	term_open "New $w — $CURN"
	ask n "  name "
	sr_name_ok "$e" "$n" || {
		term_close "${n:-no name}: $SRM" "$YE"
		return
	}
	sr_has_index "$n" && {
		term_close "$n exists" "$YE"
		return
	}
	if [[ $e == meili ]]; then
		ask pk "  primary key (empty: Meilisearch takes the field that ends in id) "
		[[ -z $pk || $pk =~ ^[A-Za-z0-9_-]{1,200}$ ]] || {
			term_close "not a field name: $pk" "$YE"
			return
		}
		sr_jstr "$n"
		body="{\"uid\":$JS"
		[[ -n $pk ]] && sr_jstr "$pk" && body+=",\"primaryKey\":$JS"
		sr_do POST /indexes "$body}"
	else
		bg_dir || return
		f="$BG_DIR/new-index.json"
		sr_jstr "$n"
		if [[ $e == typesense ]]; then
			printf '{\n  "name": %s,\n  "fields": [\n    {"name": ".*", "type": "auto"}\n  ]\n}\n' "$JS"
		else
			printf '{\n  "settings": {\n    "number_of_shards": 1,\n    "number_of_replicas": 1\n  },\n  "mappings": {\n    "properties": {\n    }\n  }\n}\n'
		fi >"$f"
		ask a "  (e)dit the definition first, or (c)reate with these defaults " e
		if [[ $a == [eE]* ]]; then
			edit_file "$f"
			if (($? == 2)); then
				rm -f -- "$f"
				term_close "no editor" "$YE"
				return
			fi
		fi
		body=$(<"$f")
		rm -f -- "$f"
		[[ -n ${body//[[:space:]]/} ]] || {
			term_close "cancelled (empty definition)"
			return
		}
		sr_urlenc "$n"
		if [[ $e == typesense ]]; then sr_do POST /collections "$body"; else sr_do PUT "/$UE" "$body"; fi
	fi
	((RC == 0)) && CURDB=$n
	sr_closed "create $n"
}

sr_drop_index() { # d on INDEXES
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} p w=index
	sr_target_ok "$n" || return
	sr_urlenc "$n"
	case $e in
	typesense) p="/collections/$UE" w=collection ;;
	meili) p="/indexes/$UE" ;;
	*)
		p="/$UE"
		[[ ${J_KIND[$GI]} == s ]] && p="/_data_stream/$UE" w="data stream"
		;;
	esac
	term_open "Drop $w — $n on $CURN"
	db_count "${J_DOCS[$GI]:-0}"
	printf '  %s documents' "$HN"
	[[ -n ${J_SIZE[$GI]} ]] && db_human "${J_SIZE[$GI]}" && printf ' · %s' "$HB"
	[[ -n ${J_ALIAS[$GI]} ]] && printf ' · aliases %s' "${J_ALIAS[$GI]}"
	printf '\n\n'
	db_typed "$w" "$n" || {
		term_close "cancelled"
		return
	}
	printf '\n'
	sr_do DELETE "$p" && [[ $CURDB == "$n" ]] && CURDB=""
	sr_closed "drop $n"
}

sr_del_query() { # n ue : delete the documents that match a query (inside sr_maint's screen)
	local e=${C_ENG[$CI]} w SD_IDX=$1 SD_UE=$2 SD_WHERE SD_ORDER="" SD_EXP=0 SD_PK="" SD_N=""
	case $e in
	elastic | opensearch) ask w "  delete the documents matching (Lucene query, e.g. status:old) " ;;
	typesense) ask w "  delete the documents matching (filter_by, e.g. year:<1900) " ;;
	*) ask w "  delete the documents matching (filter, e.g. year < 1900) " ;;
	esac
	[[ -n $w ]] || return 1
	SD_WHERE=$w
	if bg_dir && sr_doc_count; then
		db_count "$SD_N"
		printf '  %s%s documents match.%s\n' "$YE" "$HN" "$R"
		((SD_N == 0)) && return 1
	else
		printf '  %sThe count did not answer; the query may still be wrong.%s\n' "$YE" "$R"
	fi
	db_typed index "$1" || return 1
	printf '\n'
	sr_jstr "$w"
	case $e in
	elastic | opensearch) sr_do POST "/$2/_delete_by_query?conflicts=proceed&wait_for_completion=false" "{\"query\":{\"query_string\":{\"query\":$JS}}}" ;;
	typesense)
		sr_urlenc "$w"
		sr_do DELETE "/collections/$2/documents?filter_by=$UE"
		;;
	*) sr_do POST "/indexes/$2/documents/delete" "{\"filter\":$JS}" ;;
	esac
}

sr_maint() { # x on INDEXES : the index's actions
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} ue a v d s=${J_KIND[$GI]} ok=1
	sr_target_ok "$n" || return
	sr_urlenc "$n"
	ue=$UE
	term_open "Actions — $n on $CURN"
	case $e in
	elastic | opensearch)
		printf '  (r)efresh  (f)lush  force-(m)erge  (c)lear caches  (o)pen / close\n'
		printf '  re(p)licas  refresh (i)nterval  re(x)index into  clo(n)e to  (q)uery delete\n\n'
		ask a "  action " r
		case $a in
		r*) sr_do POST "/$ue/_refresh" ;;
		f*) sr_do POST "/$ue/_flush" ;;
		c*) sr_do POST "/$ue/_cache/clear" ;;
		m*)
			ask v "  merge down to how many segments " 1
			[[ $v =~ ^[1-9][0-9]{0,2}$ ]] || ok=0
			((ok)) && confirm_yes "  A force-merge rewrites the segments (heavy disk I/O). Go on? [y/N] " && sr_do POST "/$ue/_forcemerge?max_num_segments=$v" || ok=0
			;;
		o*)
			if [[ $s == s ]]; then
				printf '  %sA data stream is not closed; roll it over or drop it.%s\n' "$YE" "$R"
				ok=0
			elif [[ ${J_STATUS[$GI]} == close ]]; then
				sr_do POST "/$ue/_open"
			else
				confirm_yes "  Close $n? Reads and writes stop until it is opened. [y/N] " && sr_do POST "/$ue/_close" || ok=0
			fi
			;;
		p*)
			ask v "  replicas " "${J_REP[$GI]:-1}"
			[[ $v =~ ^[0-9]{1,2}$ ]] && sr_do PUT "/$ue/_settings" "{\"index\":{\"number_of_replicas\":$v}}" || ok=0
			;;
		i*)
			ask v "  refresh interval (1s, 30s, -1 = off) " 1s
			[[ $v =~ ^(-1|[0-9]{1,5}(ms|s|m))$ ]] && sr_do PUT "/$ue/_settings" "{\"index\":{\"refresh_interval\":\"$v\"}}" || ok=0
			;;
		x*)
			ask d "  into index "
			if ! sr_name_ok "$e" "$d" || [[ $d == "$n" ]]; then
				printf '  %s%s%s\n' "$YE" "${SRM:-the same index}" "$R"
				ok=0
			elif sr_has_index "$d" && ! confirm_yes "  $d exists: copy the documents into it? [y/N] "; then
				ok=0
			else
				sr_jstr "$n"
				v="{\"source\":{\"index\":$JS},\"dest\":{\"index\":"
				sr_jstr "$d"
				v+=$JS
				[[ $s == s ]] && v+=",\"op_type\":\"create\""
				# In the background: the answer is a task (TASKS shows it).
				sr_do POST "/_reindex?wait_for_completion=false" "$v}}"
			fi
			;;
		n*)
			ask d "  clone to (a new index) "
			if [[ $s == s ]]; then
				printf '  %sA data stream is not cloned; reindex it instead.%s\n' "$YE" "$R"
				ok=0
			elif ! sr_name_ok "$e" "$d" || sr_has_index "$d"; then
				printf '  %s%s%s\n' "$YE" "${SRM:-$d exists}" "$R"
				ok=0
			elif confirm_yes "  The clone blocks writes to $n while it runs. Go on? [y/N] "; then
				sr_urlenc "$d"
				d=$UE
				sr_do PUT "/$ue/_settings" '{"index":{"blocks":{"write":true}}}' && sr_do POST "/$ue/_clone/$d"
				v=$RC
				sr_do PUT "/$ue/_settings" '{"index":{"blocks":{"write":null}}}'
				((v == 0)) || RC=$v
			else
				ok=0
			fi
			;;
		q*) sr_del_query "$n" "$ue" || ok=0 ;;
		*) ok=0 ;;
		esac
		;;
	typesense)
		printf '  (q)uery delete  clo(n)e the schema to a new collection\n\n'
		ask a "  action " q
		case $a in
		q*) sr_del_query "$n" "$ue" || ok=0 ;;
		n*)
			ask d "  new collection "
			if ! sr_name_ok "$e" "$d" || sr_has_index "$d"; then
				printf '  %s%s%s\n' "$YE" "${SRM:-$d exists}" "$R"
				ok=0
			else
				sr_jstr "$d"
				sr_do POST "/collections?src_name=$ue" "{\"name\":$JS}"
			fi
			;;
		*) ok=0 ;;
		esac
		;;
	meili)
		printf '  (q)uery delete  (s)wap with another index  primary (k)ey\n\n'
		ask a "  action " q
		case $a in
		q*) sr_del_query "$n" "$ue" || ok=0 ;;
		s*)
			ask d "  swap with index "
			if [[ $d == "$n" ]] || ! sr_has_index "$d"; then
				printf '  %sname another index on this server%s\n' "$YE" "$R"
				ok=0
			elif confirm_yes "  $n and $d trade their documents and settings. Go on? [y/N] "; then
				sr_jstr "$n"
				v="[{\"indexes\":[$JS,"
				sr_jstr "$d"
				sr_do POST /swap-indexes "$v$JS]}]"
			else
				ok=0
			fi
			;;
		k*)
			ask d "  primary key (only while the index is empty) " "${J_INFO[$GI]}"
			[[ $d =~ ^[A-Za-z0-9_-]{1,200}$ ]] && sr_jstr "$d" && sr_do PATCH "/indexes/$ue" "{\"primaryKey\":$JS}" || ok=0
			;;
		*) ok=0 ;;
		esac
		;;
	esac
	if ((! ok)); then term_close "cancelled"; else sr_closed "$n"; fi
}

sr_aliases() { # a on INDEXES : add / remove / move an alias
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} a al k body="" old=""
	[[ $e == meili ]] && {
		toast "Meilisearch has no aliases (x swaps two indexes)" "$YE"
		return
	}
	sr_target_ok "$n" || return
	term_open "Aliases — $n on $CURN"
	printf '  aliases now: %s\n\n' "${J_ALIAS[$GI]:-none}"
	ask a "  (a)dd or move an alias here, (r)emove one " a
	case $a in
	r*)
		al=${J_ALIAS[$GI]%% *}
		ask al "  remove alias " "$al"
		[[ " ${J_ALIAS[$GI]} " == *" $al "* && -n $al ]] || {
			term_close "$n has no alias ${al:-?}" "$YE"
			return
		}
		sr_jstr "$al"
		if [[ $e == typesense ]]; then
			sr_urlenc "$al"
			sr_do DELETE "/aliases/$UE"
		else
			k=$JS
			sr_jstr "$n"
			sr_do POST /_aliases "{\"actions\":[{\"remove\":{\"index\":$JS,\"alias\":$k}}]}"
		fi
		;;
	a*)
		ask al "  alias "
		sr_name_ok "$e" "$al" && ! sr_has_index "$al" || {
			term_close "${al:-no name}: ${SRM:-an index has that name}" "$YE"
			return
		}
		sr_jstr "$al"
		if [[ $e == typesense ]]; then
			# An alias names one collection: PUT moves it here.
			k=$JS
			sr_jstr "$n"
			sr_urlenc "$al"
			sr_do PUT "/aliases/$UE" "{\"collection_name\":$JS}"
		else
			# Elsewhere already: moved in one atomic step (remove + add).
			for ((k = 0; k < ${#Y_NAME[@]}; k++)); do
				[[ ${Y_KIND[$k]} == a && ${Y_NAME[$k]} == "$al" ]] && old+="${old:+ }${Y_TGT[$k]}"
			done
			for k in $old; do
				[[ $k == "$n" ]] && continue
				sr_jstr "$k"
				body+="{\"remove\":{\"index\":$JS,\"alias\":"
				sr_jstr "$al"
				body+="$JS}},"
			done
			[[ -n $body ]] && printf '  %smoved from: %s%s\n' "$YE" "$old" "$R"
			sr_jstr "$n"
			body+="{\"add\":{\"index\":$JS,\"alias\":"
			sr_jstr "$al"
			sr_do POST /_aliases "{\"actions\":[$body$JS}}]}"
		fi
		;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	sr_closed "aliases of $n"
}

sr_doc_path() { # index id -> SDP, the document's path
	local ue
	sr_urlenc "$1"
	ue=$UE
	sr_urlenc "$2"
	case ${C_ENG[$CI]} in
	typesense) SDP="/collections/$ue/documents/$UE" ;;
	meili) SDP="/indexes/$ue/documents/$UE" ;;
	*) SDP="/$ue/_doc/$UE" ;;
	esac
}

sr_doc_one() { # E on INDEXES : one document by id -> view, edit, delete
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} id a f src p v
	term_open "Document — $n on $CURN"
	ask id "  document id "
	[[ -n $id ]] || {
		term_close "cancelled"
		return
	}
	sr_doc_path "$n" "$id"
	sr_req "$CI" GET "$SDP" || {
		term_close "$SRM" "$YE"
		return
	}
	printf '\n'
	while IFS=$'\t' read -r p v; do
		p=${p#0.}
		[[ $e == elastic || $e == opensearch ]] && {
			[[ $p == _source.* ]] || continue
			p=${p#_source.}
		}
		printf '  %-36s %s\n' "$p" "$v"
	done <<<"$SR_FLAT"
	printf '\n'
	if ((DB_READONLY)); then
		term_close "read-only mode (W)"
		return
	fi
	ask a "  (e)dit, (d)elete, or Enter to leave " ""
	case $a in
	e*)
		[[ ${J_KIND[$GI]} == s ]] && {
			term_close "a data stream is append-only: documents are not replaced" "$YE"
			return
		}
		bg_dir || return
		f="$BG_DIR/doc.json"
		if [[ $e == elastic || $e == opensearch ]]; then
			printf '%s\n__DBH__ 200\n' "${SR_B[0]}" | LC_ALL=C awk -v one=_source -v ef=/dev/null "$SR_JX_AWK" >"$f"
		else
			printf '%s\n' "${SR_B[0]}" >"$f"
		fi
		edit_file "$f"
		case $? in
		1)
			rm -f -- "$f"
			term_close "unchanged"
			return
			;;
		2)
			rm -f -- "$f"
			term_close "no editor" "$YE"
			return
			;;
		esac
		src=$(<"$f")
		rm -f -- "$f"
		[[ -n ${src//[[:space:]]/} ]] || {
			term_close "cancelled (empty document)"
			return
		}
		case $e in
		typesense)
			sr_urlenc "$n"
			sr_do POST "/collections/$UE/documents?action=upsert" "$src"
			;;
		meili)
			sr_urlenc "$n"
			sr_do POST "/indexes/$UE/documents" "[$src]"
			;;
		*) sr_do PUT "$SDP?refresh=wait_for" "$src" ;;
		esac
		sr_closed "save document $id"
		;;
	d*)
		confirm_yes "  Delete document $id from $n? [y/N] " || {
			term_close "cancelled"
			return
		}
		[[ $e == elastic || $e == opensearch ]] && SDP+="?refresh=wait_for"
		sr_do DELETE "$SDP"
		sr_closed "delete document $id"
		;;
	*)
		RETURN_SCAN=none
		term_close "" ""
		TERM_NOWAIT=1
		;;
	esac
}

sr_page_to() { # method path body mode arr sid-path : one answer -> stdout; SRC count, SRS value at sid-path; 1 with SRM
	local tmp bf=/dev/null b=0 rc
	SRC=0 SRS="" SRM=""
	tmp=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX" 2>/dev/null) || {
		SRM="no temp file"
		return 1
	}
	if [[ -n $3 ]]; then
		printf '%s' "$3" >"$tmp.b"
		bf=$tmp.b b=1
	fi
	if ((DB_QTMO > 0)); then
		ut_tmo "$DB_QTMO" sr_http "$CI" 1 "$1" "$2" "$b" "" <"$bf" >"$tmp" 2>"$tmp.e"
	else
		sr_http "$CI" 1 "$1" "$2" "$b" "" <"$bf" >"$tmp" 2>"$tmp.e"
	fi
	LC_ALL=C awk -v mode="$4" -v arr="$5" -v sidp="$6" -v cf="$tmp.c" -v sf="$tmp.s" -v ef="$tmp.x" "$SR_JX_AWK" "$tmp"
	rc=$?
	[[ -s $tmp.c ]] && SRC=$(<"$tmp.c")
	[[ -s $tmp.s ]] && SRS=$(<"$tmp.s")
	if ((rc)); then
		[[ -s $tmp.x ]] && SRM=$(<"$tmp.x")
		[[ -n $SRM ]] || SRM=$(<"$tmp.e")
		SRM=${SRM%%$'\n'*}
		[[ -n $SRM ]] || SRM="no answer"
	fi
	rm -f "$tmp" "$tmp.b" "$tmp.e" "$tmp.c" "$tmp.s" "$tmp.x"
	return "$rc"
}

sr_export() { # D on INDEXES : every document into a JSONL file (*.part, then renamed)
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} ue dir f part tot=0 sid="" off=0 m p body mode arr="" sidp="" rc=0 pg=0
	sr_urlenc "$n"
	ue=$UE
	term_open "Export — $n on $CURN"
	ask dir "  save to folder " "$DB_DUMP_DIR"
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ -d $dir && -w $dir ]] || {
		term_close "not a writable folder: ${dir:-nothing}" "$YE"
		return
	}
	db_safe_file "$n"
	db_stamp
	f="${dir%/}/$SF-$STAMP.jsonl"
	part="$f.part"
	gate "write $f" || {
		term_close
		return
	}
	: >"$part" || {
		term_close "cannot write $part" "$RE"
		return
	}
	case $e in
	elastic | opensearch) printf '  %sElasticsearch bulk lines (action, document), read back by U.%s\n' "$DI" "$R" ;;
	*) printf '  %sOne document per line.%s\n' "$DI" "$R" ;;
	esac
	while :; do
		body=""
		case $e in
		elastic | opensearch)
			mode=bulk arr=hits.hits sidp=_scroll_id m=POST
			if [[ -z $sid ]]; then
				p="/$ue/_search?scroll=2m&filter_path=_scroll_id,hits.hits._id,hits.hits._source"
				body='{"size":1000,"sort":["_doc"]}'
			else
				p="/_search/scroll?filter_path=_scroll_id,hits.hits._id,hits.hits._source"
				body="{\"scroll\":\"2m\",\"scroll_id\":$sid}"
			fi
			;;
		meili) mode=arr arr=results m=GET p="/indexes/$ue/documents?limit=1000&offset=$off" ;;
		*) mode=lines m=GET p="/collections/$ue/documents/export" ;;
		esac
		sr_page_to "$m" "$p" "$body" "$mode" "$arr" "$sidp" >>"$part" || {
			rc=1
			break
		}
		[[ -n $SRS ]] && sid=$SRS
		tot=$((tot + SRC)) pg=$((pg + 1))
		((pg % 10 == 1)) && printf '  %s documents…\n' "$tot"
		case $e in
		typesense) break ;;
		meili)
			((SRC < 1000)) && break
			off=$((off + 1000))
			;;
		*) ((SRC == 0)) && break ;;
		esac
	done
	if [[ -n $sid ]] && bg_dir; then
		# The scroll context would hold its segments for two more minutes.
		m=$SRM
		printf '{"scroll_id":%s}' "$sid" >"$BG_DIR/sr.sc" && sr_req "$CI" DELETE /_search/scroll "$BG_DIR/sr.sc" >/dev/null 2>&1
		rm -f -- "$BG_DIR/sr.sc"
		SRM=$m
	fi
	if ((rc == 0)) && mv -f -- "$part" "$f"; then
		term_close "$tot documents → $f" "$GR"
	else
		rm -f -- "$part"
		term_close "export failed: $SRM" "$RE"
	fi
	RETURN_SCAN=none
}

sr_import() { # U on INDEXES : a JSONL file into the index (in pieces)
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${J_NAME[$GI]} ue f first bulk=0 tmpd k=0 nd=0 per=2000 c bad=0 why="" stop=0 tasks="" p ct wrap="" strip=0 ds=0 line fails
	sr_target_ok "$n" || return
	sr_urlenc "$n"
	ue=$UE
	term_open "Import — into $n on $CURN"
	pick_file f "$DB_DUMP_DIR" '*json*' || {
		term_close "cancelled"
		return
	}
	while IFS= read -r first || [[ -n $first ]]; do
		first=${first%$'\r'}
		[[ -n ${first//[[:space:]]/} ]] && break
	done <"$f"
	line=${first//[[:space:]]/}
	case $line in '{"index":'* | '{"create":'* | '{"update":'* | '{"delete":'*) bulk=1 ;; esac
	case $e in
	elastic | opensearch)
		((bulk)) || wrap='{"index":{}}'
		[[ ${J_KIND[$GI]} == s ]] && ds=1 && wrap='{"create":{}}'
		;;
	*)
		[[ $line == "{"* ]] || {
			term_close "not one JSON document per line: ${f##*/}" "$YE"
			return
		}
		((bulk)) && strip=1 # an Elasticsearch export: its documents only
		;;
	esac
	tmpd=$(mktemp -d "${TMPDIR:-/tmp}/dbimp.XXXXXX" 2>/dev/null) || {
		term_close "no temp folder" "$RE"
		return
	}
	LC_ALL=C awk -v n="$per" -v pre="$tmpd/c." -v wrap="$wrap" -v bulk=$((bulk && ! strip)) -v strip="$strip" -v ds="$ds" '
		{ sub(/\r$/, "") }
		/^[ \t]*$/ { next }
		{
			act = ($0 ~ /^\{[ \t]*"(index|create|update|delete)"[ \t]*:/)
			if (strip && act) next
			if (!bulk || act) {
				if (k % n == 0) { if (out != "") close(out); out = pre int(k / n) }
				k++
				if (wrap != "") print wrap > out
				if (ds && act) sub(/"index"/, "\"create\"")
			}
			print > out
		}
		END { print k + 0 > (pre "n") }' "$f"
	nd=$(<"$tmpd/c.n")
	db_count "$nd"
	printf '  %s → %s: %s documents\n\n' "${f##*/}" "$n" "$HN"
	if ((nd == 0)) || ! { confirm_yes "  Import $HN documents into $n? Same ids are replaced. [y/N] " && gate "import $HN documents into $n on $CURN"; }; then
		rm -rf -- "$tmpd"
		term_close "cancelled"
		return
	fi
	for ((c = 0; c * per < nd; c++)); do
		case $e in
		elastic | opensearch) p="/$ue/_bulk?filter_path=errors,items.*.error.reason" ct=application/x-ndjson ;;
		typesense) p="/collections/$ue/documents/import?action=upsert" ct=text/plain ;;
		*) p="/indexes/$ue/documents" ct=application/x-ndjson ;;
		esac
		if ! sr_req "$CI" POST "$p" "$tmpd/c.$c" "$ct"; then
			why=$SRM stop=1
			break
		fi
		k=$(((c + 1) * per))
		((k > nd)) && k=$nd
		case $e in
		elastic | opensearch)
			fails=$(printf '%s\n' "$SR_FLAT" | LC_ALL=C awk -F'\t' '$1 ~ /\.error\.reason$/ { n++; if (!r) r = $2 } END { print n + 0 "\t" r }')
			bad=$((bad + ${fails%%$'\t'*}))
			[[ -z $why && -n ${fails#*$'\t'} ]] && why=${fails#*$'\t'}
			;;
		typesense)
			fails=$(printf '%s\n' "${SR_B[0]}" | LC_ALL=C awk '/"success":false/ { n++; if (!r) { r = $0; sub(/.*"error":"/, "", r); sub(/".*/, "", r) } } END { print n + 0 "\t" r }')
			bad=$((bad + ${fails%%$'\t'*}))
			[[ -z $why && -n ${fails#*$'\t'} ]] && why=${fails#*$'\t'}
			;;
		*)
			while IFS=$'\t' read -r p line; do [[ $p == 0.taskUid ]] && tasks+="${tasks:+ }$line"; done <<<"$SR_FLAT"
			;;
		esac
		printf '  %s / %s sent\n' "$k" "$nd"
	done
	rm -rf -- "$tmpd"
	[[ $e == elastic || $e == opensearch ]] && sr_req "$CI" POST "/$ue/_refresh" >/dev/null 2>&1
	if ((stop)); then
		term_close "import stopped after $k of $nd: $why" "$RE"
	elif [[ $e == meili ]]; then
		term_close "$nd documents queued as task(s) $tasks — TASKS shows the result" "$GR"
	elif ((bad)); then
		term_close "$((k - bad)) imported, $bad failed: $why" "$YE"
	else
		term_close "$k documents imported" "$GR"
	fi
}

sr_okind() { # f on OBJECTS : the next kind present, then all again
	local k i next="" seen=0 cur=""
	[[ $SR_OKIND_FOR == "$CURN" ]] && cur=$SR_OKIND
	for k in $SR_YKINDS; do
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == "$k" ]] || continue
			if [[ -z $cur ]] || ((seen)); then next=$k; fi
			break
		done
		[[ -n $next ]] && break
		[[ $k == "$cur" ]] && seen=1
	done
	SR_OKIND=$next SR_OKIND_FOR=$CURN SEL=0
	if [[ -n $next ]]; then
		sr_kind_word "$next"
		toast "objects: $KWU only (f: the next kind)" "$DI"
	else
		toast "objects: every kind" "$DI"
	fi
	build_list
}

sr_act() { # EV : 0 when it was a search server's action on this sheet (done here)
	[[ $EV == KEY:* ]] || return 1
	local k=${EV#KEY:}
	if ((SHEET == 0)); then
		[[ $k == [vD] ]] && sel_gi && sr_is "${C_ENG[$GI]}" || return 1
		sel_server || return 0
		if [[ $k == v ]]; then sr_cluster; else sr_backup; fi
		return 0
	fi
	((SHEET >= 1 && SHEET <= 5)) && sr_cur || return 1
	case $SHEET:$k in
	1:i) sr_new_index ;;
	1:d) sr_drop_index ;;
	1:x) sr_maint ;;
	1:a) sr_aliases ;;
	1:E) sr_doc_one ;;
	1:D) sr_export ;;
	1:U) sr_import ;;
	3:i) sr_obj_new ;;
	3:E) sr_obj_edit ;;
	3:d) sr_obj_del ;;
	3:x) sr_obj_x ;;
	3:f) sr_okind ;;
	4:K) sr_task_cancel ;;
	5:i) sr_user_new ;;
	5:d) sr_user_del ;;
	5:P) sr_user_pw ;;
	5:t) sr_user_lock ;;
	5:E) sr_role_edit ;;
	*) return 1 ;;
	esac
	return 0
}

# --- S5: object, key, user and task actions; snapshots and dumps; cluster views ----------
# Objects are edited as their JSON in the editor (pretty-printed by SR_PRETTY_AWK),
# then sent back whole. Built-in objects are not changed. A password typed
# here, and a new key, never pass through argv; a new key goes to the
# clipboard and is shown only when the user asks, once.

SR_PRETTY_AWK='
function nl() { printf "\n%*s", 2 * d, "" }
{ s = s $0 "\n" }
END {
	n = length(s)
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (ins) {
			printf "%s", c
			if (c == "\\") { i++; printf "%s", substr(s, i, 1) }
			else if (c == "\"") ins = 0
			continue
		}
		if (c == "\"") { ins = 1; printf "%s", c; continue }
		if (c ~ /[ \t\r\n]/) continue
		if (c == "{" || c == "[") {
			nx = substr(s, i + 1, 1)
			if (nx == "}" || nx == "]") { printf "%s%s", c, nx; i++; continue }
			printf "%s", c; d++; nl(); continue
		}
		if (c == "}" || c == "]") { d--; nl(); printf "%s", c; continue }
		if (c == ",") { printf ","; nl(); continue }
		if (c == ":") { printf ": "; continue }
		printf "%s", c
	}
	printf "\n"
}'

sr_raw() { # method path [one-path] [drop-keys] -> SRAW, the raw JSON value there (the whole answer when no path); 1 with SRM
	SRAW=""
	sr_req "$CI" "$1" "$2" || return 1
	if [[ -z ${3:-} ]]; then
		SRAW=${SR_B[0]}
	else
		SRAW=$(printf '%s\n__DBH__ 200\n' "${SR_B[0]}" | LC_ALL=C awk -v one="$3" -v ef=/dev/null "$SR_JX_AWK")
	fi
	[[ -n $SRAW ]] || {
		SRM="the answer has no ${3:-body}"
		return 1
	}
	# Read-only fields the server adds and refuses back.
	[[ -n ${4:-} ]] && SRAW=$(printf '%s\n__DBH__ 200\n' "$SRAW" | LC_ALL=C awk -v mode=obj -v drop="$4" -v ef=/dev/null "$SR_JX_AWK")
	return 0
}

sr_edit_send() { # text method path [prefix] [suffix] : text in the editor, then sent -> 0 when sent (RC), 1 = not sent (SRM)
	local f body
	SRM=""
	bg_dir || return 1
	f="$BG_DIR/obj.json"
	printf '%s\n' "$1" | LC_ALL=C awk "$SR_PRETTY_AWK" >"$f"
	edit_file "$f"
	case $? in
	1) SRM=unchanged ;;
	2) SRM="no editor" ;;
	esac
	body=$(<"$f")
	rm -f -- "$f"
	[[ -z $SRM ]] || return 1
	[[ -n ${body//[[:space:]]/} ]] || {
		SRM="cancelled (empty)"
		return 1
	}
	sr_do "$2" "$3" "${4:-}$body${5:-}"
	return 0
}

sr_obj_spec() { # kind raw-name -> OG (GET path) OONE (its value) OPUT (method path) OPRE/OSUF (wrap) ODEL (method path) OTPL; 1 when the kind has no such action
	local e=${C_ENG[$CI]} n
	sr_urlenc "$2"
	n=$UE
	OG="" OONE="" OPUT="" OPRE="" OSUF="" ODEL="" OTPL="" ODROP=""
	case $e:$1 in
	*:t)
		OG="/_index_template/$n" OONE=index_templates.0.index_template OPUT="PUT $OG" ODEL="DELETE $OG"
		OTPL='{"index_patterns":["'"$2"'-*"],"priority":200,"template":{"settings":{"number_of_shards":1,"number_of_replicas":1},"mappings":{"properties":{}}}}'
		;;
	*:c)
		OG="/_component_template/$n" OONE=component_templates.0.component_template OPUT="PUT $OG" ODEL="DELETE $OG"
		OTPL='{"template":{"mappings":{"properties":{}}}}'
		;;
	*:p)
		OG="/_ingest/pipeline/$n" OONE=$2 OPUT="PUT $OG" ODEL="DELETE $OG"
		ODROP="created_date_millis modified_date_millis created_date modified_date"
		OTPL='{"description":"","processors":[{"set":{"field":"ingested_at","value":"{{_ingest.timestamp}}"}}]}'
		;;
	elastic:l)
		OG="/_ilm/policy/$n" OONE="$2.policy" OPUT="PUT $OG" OPRE='{"policy":' OSUF='}' ODEL="DELETE $OG"
		OTPL='{"phases":{"hot":{"actions":{}},"delete":{"min_age":"30d","actions":{"delete":{}}}}}'
		;;
	opensearch:l)
		OG="/_plugins/_ism/policies/$n" OONE=policy OPUT="PUT $OG" OPRE='{"policy":' OSUF='}' ODEL="DELETE $OG"
		ODROP="policy_id last_updated_time schema_version user"
		OTPL='{"description":"","default_state":"hot","states":[{"name":"hot","actions":[],"transitions":[]}]}'
		;;
	*:r)
		OG="/_snapshot/$n" OONE=$2 OPUT="PUT $OG" ODEL="DELETE $OG"
		OTPL='{"type":"fs","settings":{"location":"'"$2"'"}}'
		;;
	elastic:y)
		OG="/_synonyms/$n" OONE=synonyms_set OPUT="PUT $OG" OPRE='{"synonyms_set":' OSUF='}' ODEL="DELETE $OG"
		OTPL='[{"id":"s1","synonyms":"tv, television"}]'
		;;
	typesense:y | typesense:u)
		OG="/synonym_sets/$n"
		[[ $1 == u ]] && OG="/curation_sets/$n"
		OONE=items OPUT="PUT $OG" OPRE='{"items":' OSUF='}' ODEL="DELETE $OG"
		OTPL='[{"id":"s1","synonyms":["tv","television"]}]'
		[[ $1 == u ]] && OTPL='[{"id":"r1","rule":{"query":"example","match":"exact"},"includes":[{"id":"1","position":1}]}]'
		;;
	typesense:w)
		OG="/stopwords/$n" OONE=stopwords OPUT="PUT $OG" ODEL="DELETE $OG" ODROP=id
		OTPL='{"stopwords":["the","a","an"],"locale":"en"}'
		;;
	typesense:e)
		OG="/presets/$n" OONE=value OPUT="PUT $OG" OPRE='{"value":' OSUF='}' ODEL="DELETE $OG"
		OTPL='{"collection":"","q":"*","query_by":""}'
		;;
	typesense:k)
		OG="/analytics/rules/$n" OPUT="PUT $OG" ODEL="DELETE $OG"
		OTPL='{"name":"'"$2"'","type":"popular_queries","collection":"","event_type":"search","params":{"destination_collection":"","limit":1000}}'
		;;
	meili:y | meili:w | meili:g | meili:b)
		local s=synonyms m=PUT t
		case $1 in w) s=stop-words ;; g) s=ranking-rules ;; b) s=embedders m=PATCH ;; esac
		sr_urlenc "$3"
		t=$UE
		OG="/indexes/$t/settings/$s" OPUT="$m $OG" ODEL="DELETE $OG"
		;;
	meili:m)
		OG="/webhooks/$n" ODEL="DELETE $OG"
		OTPL='{"url":"https://example.com/hook","headers":{}}'
		;;
	*:n) ODEL="DELETE /_snapshot/$3/$n" ;;
	*) return 1 ;;
	esac
	return 0
}

sr_obj_builtin() { # Y index : 0 (after a toast) when the object belongs to the stack
	[[ ${Y_FLAG[$1]} == *d* ]] || return 1
	toast "${Y_NAME[$1]} is built-in (managed by the stack) — not changed" "$YE"
}

sr_obj_edit() { # E on OBJECTS
	sr_rw || return
	sel_gi || return
	local k=${Y_KIND[$GI]} n=${Y_NAME[$GI]} t=${Y_TGT[$GI]} put
	sr_obj_builtin "$GI" && return
	case $k in
	a)
		toast "aliases change on INDEXES (a)" "$YE"
		return
		;;
	n)
		toast "a snapshot is not edited: x restores it" "$YE"
		return
		;;
	esac
	sr_obj_spec "$k" "$n" "$t" && [[ -n $OPUT ]] || {
		toast "$n: no edit for this kind (v shows it)" "$YE"
		return
	}
	sr_kind_word "$k"
	term_open "Edit $KW — $n on $CURN"
	sr_raw GET "$OG" "$OONE" "$ODROP" || {
		term_close "$SRM" "$RE"
		return
	}
	put=${OPUT#* }
	if [[ ${C_ENG[$CI]} == opensearch && $k == l ]]; then
		# ISM updates only with the version just read (optimistic locking).
		local p v sq="" pt=""
		while IFS=$'\t' read -r p v; do
			case $p in 0._seq_no) sq=$v ;; 0._primary_term) pt=$v ;; esac
		done <<<"$SR_FLAT"
		put+="?if_seq_no=$sq&if_primary_term=$pt"
	fi
	if sr_edit_send "$SRAW" "${OPUT%% *}" "$put" "$OPRE" "$OSUF"; then
		sr_closed "$KW $n"
	else
		term_close "$SRM"
	fi
}

sr_obj_del() { # d on OBJECTS
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} k=${Y_KIND[$GI]} n=${Y_NAME[$GI]} t=${Y_TGT[$GI]} what
	sr_obj_builtin "$GI" && return
	if [[ $k == a ]]; then
		toast "aliases are removed on INDEXES (a)" "$YE"
		return
	fi
	sr_obj_spec "$k" "$n" "$t" && [[ -n $ODEL ]] || {
		toast "$n: not deleted from here" "$YE"
		return
	}
	sr_kind_word "$k"
	what="$KW $n"
	term_open "Delete $KW — $n on $CURN"
	if [[ $e == meili && $k == [ywgb] ]]; then
		printf '  %sThis resets every %s of index %s to the default.%s\n\n' "$YE" "$KW" "$t" "$R"
		what="$KW of $t"
	fi
	case $k in
	n | r)
		[[ $k == r ]] && printf '  %sThe repository is forgotten; its files stay where they are.%s\n' "$DI" "$R"
		db_typed "$KW" "$n" || {
			term_close "cancelled"
			return
		}
		;;
	*)
		confirm_yes "  Delete $what? [y/N] " || {
			term_close "cancelled"
			return
		}
		;;
	esac
	sr_do ${ODEL%% *} "${ODEL#* }"
	sr_closed "delete $what"
}

sr_obj_new() { # i on OBJECTS
	sr_rw || return
	local e=${C_ENG[$CI]} k n t="" a kinds
	case $e in
	elastic) kinds="(t)emplate  (c)omponent template  (p)ipeline  (l)ifecycle policy  (r)epository  s(y)nonyms" ;;
	opensearch) kinds="(t)emplate  (c)omponent template  (p)ipeline  (l)ifecycle policy  (r)epository" ;;
	typesense) kinds="s(y)nonyms  c(u)ration  stop (w)ords  pr(e)set  analytics rule (k)" ;;
	meili) kinds="s(y)nonyms  stop (w)ords  (g) ranking rules  (m) webhook  — per index: y w g" ;;
	esac
	term_open "New object — $CURN"
	printf '  %s\n\n' "$kinds"
	ask k "  kind "
	k=${k:0:1}
	[[ $kinds == *"($k)"* ]] || {
		term_close "cancelled"
		return
	}
	sr_kind_word "$k"
	if [[ $e == meili && $k != m ]]; then
		ask t "  index " "$CURDB"
		sr_has_index "$t" || {
			term_close "no index $t" "$YE"
			return
		}
		sr_obj_spec "$k" x "$t"
		sr_raw GET "$OG" || {
			term_close "$SRM" "$RE"
			return
		}
		printf '  %sThe whole setting of %s opens; add yours to it.%s\n' "$DI" "$t" "$R"
		if sr_edit_send "$SRAW" "${OPUT%% *}" "${OPUT#* }"; then sr_closed "$KW of $t"; else term_close "$SRM"; fi
		return
	fi
	if [[ $e == meili ]]; then
		n=""
	else
		ask n "  name "
		sr_name_ok "$e" "$n" || {
			term_close "${n:-no name}: $SRM" "$YE"
			return
		}
	fi
	sr_obj_spec "$k" "$n" || {
		term_close "cancelled"
		return
	}
	[[ $e == meili ]] && OPUT="POST /webhooks"
	if sr_edit_send "$OTPL" "${OPUT%% *}" "${OPUT#* }" "$OPRE" "$OSUF"; then
		sr_closed "$KW${n:+ $n}"
	else
		term_close "$SRM"
	fi
}

sr_snap_now() { # repo : a snapshot of every index (and the cluster state) into repo, in the background
	local s
	db_stamp
	ask s "  snapshot name " "snap-$STAMP"
	[[ $s =~ ^[a-z0-9][a-z0-9._-]{0,200}$ ]] || {
		SRM="lower case letters, digits and . _ - only"
		return 1
	}
	sr_urlenc "$1"
	local r=$UE
	sr_urlenc "$s"
	sr_do PUT "/_snapshot/$r/$UE?wait_for_completion=false" '{"indices":"*","include_global_state":true}'
}

sr_obj_x() { # x on OBJECTS : a repository snapshots / verifies; a snapshot restores
	sr_rw || return
	sel_gi || return
	local k=${Y_KIND[$GI]} n=${Y_NAME[$GI]} t=${Y_TGT[$GI]} a ix pre b
	case $k in
	r)
		term_open "Repository — $n on $CURN"
		ask a "  (s)napshot every index now, or (v)erify the repository " s
		case $a in
		v*)
			sr_urlenc "$n"
			sr_do POST "/_snapshot/$UE/_verify"
			;;
		s*) sr_snap_now "$n" || {
			term_close "${SRM:-cancelled}" "$YE"
			return
		} ;;
		*)
			term_close "cancelled"
			return
			;;
		esac
		sr_closed "repository $n"
		;;
	n)
		[[ ${Y_INFO[$GI]} == SUCCESS || ${Y_INFO[$GI]} == PARTIAL ]] || {
			toast "$n is ${Y_INFO[$GI]:-not complete} — not restored" "$YE"
			return
		}
		term_open "Restore snapshot — $n from $t"
		printf '  %s · %s\n\n' "${Y_INFO[$GI]}" "${Y_INFO2[$GI]:-}"
		ask ix "  indexes (comma list or pattern) " "*,-.*"
		ask pre "  restore under a new name prefix (empty = over the same names) " "restored-"
		[[ -z $pre || $pre =~ ^[a-z0-9][a-z0-9._-]{0,60}$ ]] || {
			term_close "not a name prefix: $pre" "$YE"
			return
		}
		[[ -z $pre ]] && printf '  %sAn open index with the same name stops the restore: close or drop it first.%s\n' "$YE" "$R"
		db_typed snapshot "$n" || {
			term_close "cancelled"
			return
		}
		sr_jstr "$ix"
		b="{\"indices\":$JS,\"include_global_state\":false"
		if [[ -n $pre ]]; then
			sr_jstr "$pre\$1"
			b+=",\"rename_pattern\":\"(.+)\",\"rename_replacement\":$JS"
		fi
		sr_urlenc "$t"
		a=$UE
		sr_urlenc "$n"
		sr_do POST "/_snapshot/$a/$UE/_restore" "$b}"
		sr_closed "restore $n"
		;;
	*) not_here x "x snapshots a repository or restores a snapshot" ;;
	esac
}

sr_backup() { # D on SERVERS : a server-wide backup (snapshot, dump)
	sr_rw || return
	local e=${C_ENG[$CI]} a p r k
	term_open "Backup — ${C_NAME[$CI]}"
	case $e in
	elastic | opensearch)
		# The repositories of this server: OBJECTS has them when it is current.
		r=""
		if [[ ${C_NAME[$CI]} == "$CURN" ]]; then
			for ((k = 0; k < ${#Y_NAME[@]}; k++)); do [[ ${Y_KIND[$k]} == r ]] && r+="${r:+ }${Y_NAME[$k]}"; done
		fi
		printf '  repositories: %s\n' "${r:-none known (OBJECTS i r adds one; path.repo must allow its folder)}"
		ask a "  into repository " "${r%% *}"
		[[ -n $a ]] || {
			term_close "cancelled"
			return
		}
		sr_snap_now "$a" || {
			term_close "${SRM:-cancelled}" "$YE"
			return
		}
		;;
	meili)
		ask a "  (d)ump (portable, any version) or (s)napshot (same version) " d
		case $a in d*) p=/dumps ;; s*) p=/snapshots ;; *)
			term_close "cancelled"
			return
			;;
		esac
		printf '  %sWritten inside the server (--dump-dir / --snapshot-dir).%s\n' "$DI" "$R"
		sr_do POST "$p"
		;;
	typesense)
		db_stamp
		ask a "  snapshot folder on the server " "/data/snapshots/snap-$STAMP"
		[[ $a == /* && $a != *[[:space:]]* ]] || {
			term_close "an absolute path on the server" "$YE"
			return
		}
		sr_urlenc "$a"
		sr_do POST "/operations/snapshot?snapshot_path=$UE"
		;;
	esac
	sr_closed "backup of ${C_NAME[$CI]}"
}

sr_cluster() { # v on SERVERS : cluster views
	local e=${C_ENG[$CI]} a t q
	term_open "Cluster — ${C_NAME[$CI]}"
	case $e in
	elastic | opensearch)
		ask a "  (n)odes, cluster (s)ettings, (a)llocation explain, (p)ending tasks " n
		case $a in
		s*) t="cluster settings" q="GET /_cluster/settings?flat_settings=true" ;;
		a*) t="allocation explain" q="GET /_cluster/allocation/explain" ;;
		p*) t="pending tasks" q="GET /_cluster/pending_tasks" ;;
		*) t="nodes" q="GET /_nodes/stats/jvm,os,fs,process,indices?filter_path=nodes.*.name,nodes.*.roles,nodes.*.host,nodes.*.jvm.mem.heap_used_percent,nodes.*.jvm.uptime_in_millis,nodes.*.os.cpu.percent,nodes.*.os.mem.used_percent,nodes.*.fs.total,nodes.*.indices.docs.count,nodes.*.indices.store.size_in_bytes,nodes.*.process.open_file_descriptors" ;;
		esac
		;;
	typesense)
		ask a "  (m)etrics, (s)tats, (h)ealth " m
		case $a in s*) t=stats q="GET /stats.json" ;; h*) t=health q="GET /health" ;; *) t=metrics q="GET /metrics.json" ;; esac
		;;
	meili)
		ask a "  (s)tats, (v)ersion, (e)xperimental features " s
		case $a in v*) t=version q="GET /version" ;; e*) t="experimental features" q="GET /experimental-features" ;; *) t=stats q="GET /stats" ;; esac
		;;
	esac
	page sr_show_out "$CI" "$t" "$q"
	RETURN_SCAN=none
	term_close
}

sr_task_cancel() { # K on TASKS
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} id=${W_ID[$GI]}
	[[ ${W_CAN[$GI]} == 1 ]] || {
		toast "task $id cannot be cancelled" "$YE"
		return
	}
	term_open "Cancel task — $id on $CURN"
	printf '  %s\n  %s\n\n' "${W_ACT[$GI]}" "${W_INFO[$GI]}"
	confirm_yes "  Cancel it? [y/N] " || {
		term_close "cancelled nothing"
		return
	}
	sr_urlenc "$id"
	case $e in
	meili) sr_do POST "/tasks/cancel?uids=$UE" ;;
	*) sr_do POST "/_tasks/$UE/_cancel" ;;
	esac
	RETURN_SCAN=sess
	sr_closed "cancel $id"
}

sr_new_key() { # body path secret-path : create a key; it goes to the clipboard, on screen only when asked
	local SR_SECRET=1 p v sec="" a
	sr_do POST "$2" "$1" || return 1
	while IFS=$'\t' read -r p v; do [[ $p == "$3" ]] && sec=$v; done <<<"$SR_FLAT"
	[[ -n $sec ]] || return 0
	printf '\n  %sThe key is shown by the server only now.%s\n' "$YE" "$R"
	if ut_clip "$sec"; then
		printf '  It is in the %s.\n' "$UT_CLIPW"
	else
		printf '  %sNo clipboard here.%s\n' "$YE" "$R"
	fi
	if GATE_READ=1 confirm_yes "  Show it on screen once? [y/N] "; then
		printf '\n  %s\n\n' "$sec"
		ask a "  Enter when it is saved " ""
	fi
	sec=""
}

sr_user_new() { # i on USERS
	sr_rw || return
	local e=${C_ENG[$CI]} k n pw r b JS
	term_open "New — $CURN"
	case $e in
	elastic) ask k "  (u)ser, (r)ole or API (k)ey " u ;;
	opensearch) ask k "  (u)ser or (r)ole " u ;;
	*) k=k ;;
	esac
	case $k in
	u*)
		ask n "  user name "
		[[ $n =~ ^[A-Za-z0-9_.@-]{1,200}$ ]] || {
			term_close "not a user name: ${n:-empty}" "$YE"
			return
		}
		db_read_pw pw "  password: " || {
			term_close "no password (or the two differ)" "$YE"
			return
		}
		r=readall
		[[ $e == elastic ]] && r=viewer
		ask r "  roles (comma list) " "$r"
		b=""
		for k in ${r//,/ }; do sr_jstr "$k" && b+="${b:+,}$JS"; done
		sr_jstr "$pw"
		pw=""
		sr_urlenc "$n"
		local SR_SECRET=1
		if [[ $e == elastic ]]; then
			sr_do POST "/_security/user/$UE" "{\"password\":$JS,\"roles\":[$b]}"
		else
			sr_do PUT "/_plugins/_security/api/internalusers/$UE" "{\"password\":$JS,\"backend_roles\":[$b]}"
		fi
		JS=""
		sr_closed "user $n"
		;;
	r*)
		ask n "  role name "
		[[ $n =~ ^[A-Za-z0-9_.-]{1,200}$ ]] || {
			term_close "not a role name: ${n:-empty}" "$YE"
			return
		}
		sr_urlenc "$n"
		if [[ $e == elastic ]]; then
			b='{"cluster":["monitor"],"indices":[{"names":["*"],"privileges":["read","view_index_metadata"]}]}'
			sr_edit_send "$b" PUT "/_security/role/$UE" || {
				term_close "$SRM"
				return
			}
		else
			b='{"cluster_permissions":["cluster_monitor"],"index_permissions":[{"index_patterns":["*"],"allowed_actions":["read"]}]}'
			sr_edit_send "$b" PUT "/_plugins/_security/api/roles/$UE" || {
				term_close "$SRM"
				return
			}
		fi
		sr_closed "role $n"
		;;
	k*)
		ask n "  what the key is for (its name) "
		[[ -n $n ]] || {
			term_close "cancelled"
			return
		}
		sr_jstr "$n"
		case $e in
		elastic)
			ask k "  expires after (e.g. 30d, empty = never) " ""
			[[ -z $k || $k =~ ^[0-9]{1,5}[dhm]$ ]] || {
				term_close "not a duration: $k" "$YE"
				return
			}
			b="{\"name\":$JS${k:+,\"expiration\":\"$k\"}}"
			sr_new_key "$b" /_security/api_key 0.encoded
			;;
		typesense)
			ask k "  (s)earch only on some collections, or (a)ll actions " s
			if [[ $k == a* ]]; then
				b="{\"description\":$JS,\"actions\":[\"*\"],\"collections\":[\"*\"]}"
			else
				ask r "  collections (comma list) " "${CURDB:-*}"
				b=""
				for k in ${r//,/ }; do sr_jstr "$k" && b+="${b:+,}$JS"; done
				sr_jstr "$n"
				b="{\"description\":$JS,\"actions\":[\"documents:search\"],\"collections\":[$b]}"
			fi
			sr_new_key "$b" /keys 0.value
			;;
		meili)
			ask r "  indexes (comma list) " "*"
			ask k "  actions (comma list: search, documents.add, *) " search
			local ix="" ac=""
			for a in ${r//,/ }; do sr_jstr "$a" && ix+="${ix:+,}$JS"; done
			for a in ${k//,/ }; do sr_jstr "$a" && ac+="${ac:+,}$JS"; done
			sr_jstr "$n"
			b="{\"name\":$JS,\"actions\":[$ac],\"indexes\":[$ix],\"expiresAt\":null}"
			sr_new_key "$b" /keys 0.key
			;;
		esac
		sr_closed "key $n"
		;;
	*) term_close "cancelled" ;;
	esac
}

sr_user_del() { # d on USERS
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} k=${V_KIND[$GI]} n=${V_NAME[$GI]} id=${V_ID[$GI]} w
	[[ ${V_ST[$GI]} == reserved ]] && {
		toast "$n is built-in — not deleted" "$YE"
		return
	}
	[[ $k == u && ($n == "${C_USER[$CI]}" || (-z ${C_USER[$CI]} && ($n == elastic || $n == admin))) ]] && {
		toast "$n is the user this tool signs in as — not deleted" "$YE"
		return
	}
	case $k in u) w=user ;; r) w=role ;; *) w="API key" ;; esac
	term_open "Delete $w — $n on $CURN"
	if [[ $k == k ]]; then
		printf '  %sApps that use this key stop working.%s\n' "$YE" "$R"
		confirm_yes "  Delete key $n? [y/N] " || {
			term_close "cancelled"
			return
		}
	else
		db_typed "$w" "$n" || {
			term_close "cancelled"
			return
		}
	fi
	sr_urlenc "$n"
	case $e:$k in
	elastic:u) sr_do DELETE "/_security/user/$UE" ;;
	elastic:r) sr_do DELETE "/_security/role/$UE" ;;
	elastic:k)
		sr_jstr "$id"
		sr_do DELETE /_security/api_key "{\"ids\":[$JS]}"
		;;
	opensearch:u) sr_do DELETE "/_plugins/_security/api/internalusers/$UE" ;;
	opensearch:r) sr_do DELETE "/_plugins/_security/api/roles/$UE" ;;
	*:k)
		sr_urlenc "$id"
		sr_do DELETE "/keys/$UE"
		;;
	esac
	sr_closed "delete $w $n"
}

sr_user_pw() { # P on USERS : a user's password
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${V_NAME[$GI]} pw JS SR_SECRET=1
	[[ ${V_KIND[$GI]} == u ]] || {
		toast "P sets a user's password" "$YE"
		return
	}
	term_open "Password — $n on $CURN"
	db_read_pw pw "  new password: " || {
		term_close "no password (or the two differ)" "$YE"
		return
	}
	sr_jstr "$pw"
	pw=""
	sr_urlenc "$n"
	if [[ $e == elastic ]]; then
		sr_do POST "/_security/user/$UE/_password" "{\"password\":$JS}"
	else
		sr_do PATCH "/_plugins/_security/api/internalusers/$UE" "[{\"op\":\"add\",\"path\":\"/password\",\"value\":$JS}]"
	fi
	JS=""
	sr_closed "password of $n"
}

sr_user_lock() { # t on USERS : an Elasticsearch user on / off
	sr_rw || return
	sel_gi || return
	local n=${V_NAME[$GI]} op=_disable
	[[ ${C_ENG[$CI]} == elastic && ${V_KIND[$GI]} == u ]] || {
		toast "t turns an Elasticsearch user on or off" "$YE"
		return
	}
	[[ ${V_ST[$GI]} == off ]] && op=_enable
	[[ $op == _disable && $n == "${C_USER[$CI]:-elastic}" ]] && {
		toast "$n is the user this tool signs in as — not turned off" "$YE"
		return
	}
	term_open "User ${op#_} — $n on $CURN"
	sr_urlenc "$n"
	sr_do PUT "/_security/user/$UE/$op"
	sr_closed "$n ${op#_}d"
}

sr_role_edit() { # E on USERS : a role's definition
	sr_rw || return
	sel_gi || return
	local e=${C_ENG[$CI]} n=${V_NAME[$GI]} g
	[[ ${V_KIND[$GI]} == r ]] || {
		toast "E edits a role" "$YE"
		return
	}
	[[ ${V_ST[$GI]} == reserved ]] && {
		toast "$n is built-in — not changed" "$YE"
		return
	}
	sr_urlenc "$n"
	g="/_security/role/$UE"
	[[ $e == opensearch ]] && g="/_plugins/_security/api/roles/$UE"
	term_open "Edit role — $n on $CURN"
	local dr=""
	[[ $e == opensearch ]] && dr="static hidden reserved"
	sr_raw GET "$g" "$n" "$dr" || {
		term_close "$SRM" "$RE"
		return
	}
	if sr_edit_send "$SRAW" PUT "$g"; then sr_closed "role $n"; else term_close "$SRM"; fi
}

# --- S6: QUERIES for the HTTP engines -----------------------------------------------------
# A query is "METHOD /path" on its first line (GET when only a path), then an
# optional body. q_run (run.sh) calls sr_q_fix / sr_q_class / sr_q_exec in
# place of the SQL ones; history, saving, timing and the guards stay shared.
# Read: GET, HEAD and the POSTs that only search or count. Danger (the typed
# name): DELETE, delete-by-query, snapshot restore. A danger call that names a
# system index, a pattern or _all is refused outright.

sr_qfam() { # engine -> QFM, which servers a saved query fits
	case $1 in
	redis) QFM=redis ;;
	elastic | opensearch) QFM=es ;;
	typesense | meili | mongodb | mssql) QFM=$1 ;;
	*) QFM=sql ;;
	esac
}

sr_q_parse() { # query -> SQM (method) SQP (path) SQB (body); 1 with SRM
	local l first="" body="" seen=0
	SQM="" SQP="" SQB="" SRM=""
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		if ((! seen)); then
			[[ -n ${l//[[:space:]]/} ]] || continue
			[[ $l == "#"* || $l == "--"* || $l == "//"* ]] && continue
			first=$l seen=1
			continue
		fi
		body+=$l$'\n'
	done <<<"$1"
	first=${first#"${first%%[![:space:]]*}"}
	case $first in
	/*) SQM=GET SQP=$first ;;
	*)
		SQM=${first%%[[:space:]]*}
		SQP=${first#"$SQM"}
		SQP=${SQP#"${SQP%%[![:space:]]*}"}
		;;
	esac
	case $SQM in
	[Gg][Ee][Tt]) SQM=GET ;;
	[Pp][Oo][Ss][Tt]) SQM=POST ;;
	[Pp][Uu][Tt]) SQM=PUT ;;
	[Dd][Ee][Ll][Ee][Tt][Ee]) SQM=DELETE ;;
	[Hh][Ee][Aa][Dd]) SQM=HEAD ;;
	[Pp][Aa][Tt][Cc][Hh]) SQM=PATCH ;;
	*)
		SRM="the first line is METHOD /path (GET, POST, PUT, DELETE, HEAD, PATCH)"
		return 1
		;;
	esac
	SQP=${SQP%%[[:space:]]*}
	[[ $SQP == /* ]] || SQP=/$SQP
	[[ $SQP == "/" || $SQP =~ ^/[^[:cntrl:]]*$ ]] || {
		SRM="not a path: $SQP"
		return 1
	}
	body=${body%"${body##*[![:space:]]}"}
	body=${body#"${body%%[![:space:]]*}"}
	SQB=$body
}

sr_q_fix() { # query -> QF, the request in its one form ("" when it does not parse; QFE why)
	QF="" QFE=""
	sr_q_parse "$1" || {
		QFE=$SRM
		return 0
	}
	QF="$SQM $SQP"
	[[ -n $SQB ]] && QF+=$'\n'"$SQB"
	return 0
}

sr_q_class() { # engine query -> QCL read|write|danger|refused, QWHY, QN, QTGT (the name a danger call types)
	local e=$1 p s
	QN=1 QTGT=""
	sr_q_parse "$2" || {
		QCL=refused QWHY=$SRM
		return 0
	}
	p=${SQP%%\?*}
	QCL=write QWHY="$SQM $p"
	case $SQM in
	GET | HEAD) QCL=read ;;
	POST)
		case $p in
		*/_search | */_search/scroll | */_search/template | */_msearch | */_count | */_mget | */_field_caps | */_analyze | \
			*/_validate/query | */_explain/* | /_query | /_sql | /_sql/translate | /_plugins/_sql | /_plugins/_ppl | \
			/multi_search | */documents/search | /multi-search | /indexes/*/search | /indexes/*/documents/fetch | \
			/indexes/*/facet-search | /indexes/*/similar) QCL=read ;;
		*/_delete_by_query | /indexes/*/documents/delete | /_snapshot/*/_restore) QCL=danger ;;
		esac
		;;
	DELETE)
		case $p in
		/_search/scroll | /_pit) ;;
		*) QCL=danger ;;
		esac
		;;
	esac
	[[ $QCL == danger ]] || return 0
	# The name typed back: the index the call names, else the server.
	s=${p#/}
	case $e in
	typesense) [[ $s == collections/* ]] && s=${s#collections/} || s="" ;;
	meili) [[ $s == indexes/* ]] && s=${s#indexes/} || s="" ;;
	esac
	s=${s%%/*}
	[[ $e == elastic || $e == opensearch ]] && [[ $s == _* && $s != _all ]] && s=""
	case $s in
	.* | _all | *[*?,]* | *%2[Aa]* | *%2[Cc]*)
		QCL=refused QWHY="$SQM on ${s:-?}: system names, patterns and _all are refused here"
		return 0
		;;
	esac
	QTGT=$s
}

sr_q_exec() { # out-file : the request in SQM / SQP / SQB on CI -> the answer in the file; QRC QERR QSEEN QSUM QLAST
	local f=$1 raw="$1.raw" bf=/dev/null b=0 ct="" code n=0 ch=""
	QRC=0 QERR="" QSEEN=0 QSUM="" QLAST=""
	if [[ -n $SQB ]]; then
		printf '%s\n' "$SQB" >"$f.b"
		bf=$f.b b=1
		case ${SQP%%\?*} in
		*/_bulk | */_msearch | */_msearch/template) ct=application/x-ndjson ;;
		*/documents/import) ct=text/plain ;;
		esac
	fi
	if ((DB_QTMO > 0)); then
		ut_tmo "$DB_QTMO" sr_http "$CI" 1 "$SQM" "$SQP" "$b" "$ct" <"$bf" >"$raw" 2>"$raw.e"
	else
		sr_http "$CI" 1 "$SQM" "$SQP" "$b" "$ct" <"$bf" >"$raw" 2>"$raw.e"
	fi
	QRC=$?
	rm -f -- "$f.b"
	code=$(LC_ALL=C awk -v of="$f.body" '/^__DBH__ / { c = substr($0, 9); d = 1; next } /^__DBH_END__$/ { e = 1; next } !d { sub(/\r$/, ""); print > of } END { if (!e) c = c "!"; print c }' "$raw")
	[[ -f $f.body ]] || : >"$f.body"
	if [[ $code == *! || -z $code ]]; then
		QERR=$(<"$raw.e")
		QERR=${QERR%%$'\n'*}
		[[ -n $QERR ]] || QERR="no complete answer (exit $QRC)"
		((QRC)) || QRC=1
	else
		QSEEN=1
		[[ $code == nocurl || $code == 000 ]] && {
			QERR=$(<"$raw.e")
			QERR=${QERR%%$'\n'*}
			QERR=${QERR:-no connection}
			QRC=1
		}
	fi
	# One JSON value: indented; anything else (_cat tables, JSONL): as it came.
	IFS= read -r -n 1 ch <"$f.body" 2>/dev/null
	if [[ $ch == "{" || $ch == "[" ]] && (($(LC_ALL=C grep -c '^[[{]' "$f.body") <= 1)); then
		LC_ALL=C awk "$SR_PRETTY_AWK" "$f.body" >"$f"
	else
		cat -- "$f.body" >"$f"
	fi
	if [[ -z $QERR && $code != 2[0-9][0-9] ]]; then
		QERR=$(LC_ALL=C awk 'match($0, /"(reason|message|error)" *: *"[^"]*"/) { s = substr($0, RSTART, RLENGTH); sub(/^"[a-z]+" *: *"/, "", s); sub(/"$/, "", s); print s; exit }' "$f.body")
		QERR="HTTP $code${QERR:+: $QERR}"
		QRC=1
	elif [[ -z $QERR ]]; then
		n=$(LC_ALL=C awk 'END { print NR }' "$f")
		QSUM="HTTP $code · $n lines"
	fi
	rm -f -- "$raw" "$raw.e" "$f.body"
}
