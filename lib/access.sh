#!/usr/bin/env bash
# ============================================================================
#  lib/access.sh — reading web access logs (logs; nginx)
#
#  A data library (no UI, no lib/tui.sh, no other library): it reads lines from
#  stdin and prints counts. Nothing is written and nothing is started but awk.
#
#    al_scan NOW TZ [SINCE [UNTIL [TOP]]] < LINES
#        NOW, SINCE, UNTIL  local wall-clock seconds (days since 1970 * 86400 +
#                           seconds of the local day); SINCE 0 = the last 24 h,
#                           UNTIL 0 = NOW
#        TZ                 minutes east of UTC (a zone in a line is converted)
#        TOP                rows of each list (default 10)
#      Several logs in one pass: a line "\001$AL_NONCE\037ID" before each log
#      (AL_NONCE: a random word in the environment, so that no log line can
#      pose as one). Without such a line everything is ID 0. Rotated copies of
#      a log come before it, with the same ID.
#
#  Output, one record per line, fields separated by \037, control characters
#  in the texts already "?":
#    A|id|requests|unread|bytes|first|last|slow   slow = 1: the log has times
#    H|id|step|1xx|2xx|3xx|4xx|5xx     24 steps from SINCE to UNTIL, 0 = oldest
#    I|id|requests|4xx and 5xx|address             by requests
#    E|id|4xx|5xx|address                          by 4xx + 5xx
#    P|id|requests|4xx|5xx|path                    by requests
#    F|id|count|status|path                        4xx and 5xx answers by count
#    G|id|requests|user agent                      by requests
#    S|id|slowest ms|average ms|requests|path      by the slowest answer
#
#  Formats, told apart line by line: common and combined (Apache, nginx, Caddy
#  and Traefik as text), a virtual host in front (vhost_combined), a response
#  time after the quoted fields (nginx $request_time "0.123", rt=0.123,
#  request_time=0.123, Traefik "12ms"), and JSON lines of Caddy, Traefik and of
#  an nginx log_format with the usual names (status, request_uri or request,
#  remote_addr, http_user_agent, request_time). A bare whole number at the end
#  (Apache %D or %T) is not read: microseconds or seconds cannot be told apart.
#
#  The query string of a path is cut off before it is counted: it often holds
#  tokens. Bounded: at most AL_MAX different addresses, paths and agents per log
#  (20000); what comes later is counted as "(others)". POSIX awk only.
# ============================================================================
[[ -n ${_ACCESS_LIB_LOADED:-} ]] && return 0
_ACCESS_LIB_LOADED=1

IFS= read -r -d '' AL_AWK <<'AWK'
function al_days(y, m, d,    era, yoe, doy) { # days since 1970-01-01
	if (m <= 2) y -= 1
	era = int((y >= 0 ? y : y - 399) / 400)
	yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
function al_zone(z) { # "+0530" "+05:30" "Z" -> minutes east
	if (z !~ /^[+-][0-9][0-9]:?[0-9][0-9]/) return 0
	sub(/:/, "", z)
	return (substr(z, 2, 2) * 60 + substr(z, 4, 2)) * (substr(z, 1, 1) == "-" ? -1 : 1)
}
function al_iso(s,    t, z) { # 2026-12-13T11:58:59[.123](Z|+01:00) -> local seconds, -1 = not one
	if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T ][0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) return -1
	t = al_days(substr(s, 1, 4) + 0, substr(s, 6, 2) + 0, substr(s, 9, 2) + 0) * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 2)
	z = substr(s, 20)
	sub(/^[.,][0-9]+/, "", z)
	return (z == "" ? t : t + (tzm - al_zone(z)) * 60)
}
function al_clf(s) { # 13/Dec/2026:11:58:59 +0000 -> local seconds
	if (s !~ /^[0-9][0-9]\/[A-Z][a-z][a-z]\/[0-9][0-9][0-9][0-9]:[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/ || !(substr(s, 4, 3) in MON)) return -1
	return al_days(substr(s, 8, 4) + 0, MON[substr(s, 4, 3)], substr(s, 1, 2) + 0) * 86400 + substr(s, 13, 2) * 3600 + substr(s, 16, 2) * 60 + substr(s, 19, 2) + (tzm - al_zone(substr(s, 22))) * 60
}
function al_quoted(s) { # a quoted field at the start of s -> QV, QR (the rest); 0 = none
	sub(/^ +/, "", s)
	if (!match(s, /^"([^"\\]|\\.)*"/)) return 0
	QV = substr(s, 2, RLENGTH - 2)
	QR = substr(s, RLENGTH + 1)
	return 1
}
function al_j(l, k,    p, s) { # the value of the first "k": of a JSON line, a list's first item
	p = index(l, "\"" k "\":")
	if (!p) return ""
	s = substr(l, p + length(k) + 3, 2000)
	sub(/^[ \[]+/, "", s)
	if (substr(s, 1, 1) == "\"") {
		if (!match(s, /^"([^"\\]|\\.)*"/)) return ""
		s = substr(s, 2, RLENGTH - 2)
		gsub(/\\u0026/, "\\&", s)
		gsub(/\\"/, "\"", s)
		gsub(/\\\//, "/", s)
		return s
	}
	return (match(s, /^[-+.0-9A-Za-z]+/) ? substr(s, 1, RLENGTH) : "")
}
function al_first(l, ks,    n, i, a, v) { # the first of these names that has a value
	n = split(ks, a, " ")
	for (i = 1; i <= n; i++) {
		v = al_j(l, a[i])
		if (v != "" && v != "null") return v
	}
	return ""
}
function al_json(l,    v, r) { # -> T ADDR PATH ST BY UA MS; 0 = not an access line
	ST = al_first(l, "status DownstreamStatus")
	if (ST !~ /^[1-5][0-9][0-9]$/) return 0
	ADDR = al_first(l, "client_ip remote_ip ClientHost remote_addr client")
	PATH = al_first(l, "uri RequestPath request_uri path")
	if (PATH == "") {
		r = al_j(l, "request")
		if (split(r, W, " ") > 1) PATH = W[2]
	}
	if (PATH == "") return 0
	BY = al_first(l, "size DownstreamContentSize body_bytes_sent bytes_sent bytes") + 0
	UA = al_first(l, "User-Agent request_User-Agent http_user_agent user_agent agent")
	MS = -1
	v = al_j(l, "duration") # Caddy: seconds
	if (v == "") v = al_j(l, "request_time")
	if (v ~ /^[0-9.]+(e-?[0-9]+)?$/) MS = v * 1000
	else {
		v = al_j(l, "Duration") # Traefik: nanoseconds
		if (v ~ /^[0-9]+$/) MS = v / 1000000
	}
	v = al_first(l, "ts time time_iso8601 @timestamp timestamp StartUTC time_local msec")
	if (v ~ /^1[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]/) T = substr(v, 1, 10) + tzm * 60
	else {
		T = al_iso(v)
		if (T < 0) T = al_clf(v)
	}
	return 1
}
function al_text(l,    p, n, s) { # the same from a common or combined line
	if (!match(l, /\[[0-9][0-9]\/[A-Z][a-z][a-z]\/[0-9][0-9][0-9][0-9]:[0-9:]+ [+-][0-9][0-9][0-9][0-9]\]/)) return 0
	p = RSTART
	T = al_clf(substr(l, p + 1, RLENGTH - 2))
	s = substr(l, p + RLENGTH)
	n = split(substr(l, 1, p - 1), W, " ")
	if (!n) return 0
	# vhost_combined: "example.com:443 203.0.113.9 - - ["
	ADDR = (n > 3 && W[1] ~ /:[0-9]+$/ && W[2] ~ /^[0-9a-fA-F:.]+$/ && W[2] ~ /[:.]/ ? W[2] : W[1])
	if (!al_quoted(s)) return 0
	s = QR
	n = split(QV, W, " ")
	PATH = (n > 1 ? W[2] : "(bad request)")
	if (!match(s, /^ +[1-5][0-9][0-9]( |$)/)) return 0
	ST = substr(s, RSTART, RLENGTH)
	gsub(/ /, "", ST)
	s = substr(s, RLENGTH + 1)
	sub(/^ +/, "", s)
	BY = (match(s, /^[0-9]+/) ? substr(s, 1, RLENGTH) + 0 : 0)
	sub(/^[^ ]+/, "", s)
	UA = ""
	if (al_quoted(s)) {
		s = QR
		if (al_quoted(s)) {
			UA = QV
			s = QR
		}
	}
	MS = -1
	if (match(s, /(^| |")(rt=|request_time=)?"?[0-9]+\.[0-9][0-9][0-9]("| |$)/)) {
		s = substr(s, RSTART, RLENGTH)
		gsub(/[^0-9.]/, "", s)
		MS = s * 1000
	} else if (match(s, / [0-9]+ms$/)) MS = substr(s, RSTART + 1, RLENGTH - 3) + 0
	return 1
}
function al_key(kind, k, n) { # k, or "(others)" once the table of this log is full
	if (((id, kind, k) in KN)) return k
	if (KC[id, kind] >= max) return "(others)"
	KC[id, kind]++
	KN[id, kind, k] = 1
	return k
}
function al_clean(s) {
	gsub(/[\001-\037\177]/, "?", s)
	return substr(s, 1, 300)
}
# The `top` largest of V over the keys "id SUBSEP key" of one log, in order:
# one walk per log and list, a small sorted buffer.
function al_top(V, want,    k, a, n, i, j, x) {
	n = 0
	for (k in V) {
		if (substr(k, 1, length(want) + 1) != want SUBSEP) continue
		x = V[k]
		if (x <= 0 || n == top && (x < TV[n] || x == TV[n] && k > TK[n])) continue
		for (i = (n < top ? n : top - 1); i > 0 && (TV[i] < x || TV[i] == x && TK[i] > k); i--) {
			TV[i + 1] = TV[i]
			TK[i + 1] = TK[i]
		}
		TV[i + 1] = x
		TK[i + 1] = k
		if (n < top) n++
	}
	return n
}
function al_name(k) { return al_clean(substr(k, index(k, SUBSEP) + 1)) }
BEGIN {
	US = "\037"
	mk = "\001" ENVIRON["AL_NONCE"] US
	split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", mn, " ")
	for (i = 1; i <= 12; i++) MON[mn[i]] = i
	id = "0"
	if (until <= 0) until = now
	if (since <= 0) since = until - 86400
	step = (until - since) / 24
	if (step <= 0) step = 1
}
substr($0, 1, 1) == "\001" && ENVIRON["AL_NONCE"] != "" && index($0, mk) == 1 {
	split($0, f, US)
	id = f[2]
	if (!(id in IDS)) { IDS[id] = ++nid; ORD[nid] = id }
	next
}
{
	sub(/\r$/, "")
	if ($0 == "") next
	if (!(id in IDS)) { IDS[id] = ++nid; ORD[nid] = id }
	p = index($0, "{")
	if (!(p && p < 60 && al_json(substr($0, p))) && !al_text($0)) {
		bad[id]++
		next
	}
	if (T < 0 || T < since || T > until) next
	if (!(id in t1) || T < t1[id]) t1[id] = T
	if (!(id in t2) || T > t2[id]) t2[id] = T
	req[id]++
	byt[id] += BY
	sub(/[?#].*$/, "", PATH)
	c = substr(ST, 1, 1) + 0
	h = int((T - since) / step)
	H[id, (h > 23 ? 23 : h), c]++
	if (ADDR == "") ADDR = "?"
	a = al_key("i", ADDR)
	cA[id, a]++
	u = al_key("p", PATH)
	cP[id, u]++
	g = al_key("g", UA == "" ? "-" : UA)
	cG[id, g]++
	if (c >= 4) {
		eA[id, a]++
		if (c == 4) e4[id, a]++
		p45[id, u, c]++
		if (u != "(others)") cF[id, ST " " u]++
	}
	if (MS >= 0) {
		slow[id] = 1
		sN[id, u]++
		sS[id, u] += MS
		if (MS > sM[id, u]) sM[id, u] = MS
	}
}
END {
	for (q = 1; q <= nid; q++) {
		id = ORD[q]
		printf "A%s%s%s%d%s%d%s%.0f%s%d%s%d%s%d\n", US, id, US, req[id], US, bad[id], US, byt[id], US, t1[id], US, t2[id], US, slow[id]
		if (!req[id]) continue
		for (h = 0; h < 24; h++) printf "H%s%s%s%d%s%d%s%d%s%d%s%d%s%d\n", US, id, US, h, US, H[id, h, 1], US, H[id, h, 2], US, H[id, h, 3], US, H[id, h, 4], US, H[id, h, 5]
		n = al_top(cA, id)
		for (i = 1; i <= n; i++) printf "I%s%s%s%d%s%d%s%s\n", US, id, US, TV[i], US, eA[TK[i]], US, al_name(TK[i])
		n = al_top(eA, id)
		for (i = 1; i <= n; i++) printf "E%s%s%s%d%s%d%s%s\n", US, id, US, e4[TK[i]], US, TV[i] - e4[TK[i]], US, al_name(TK[i])
		n = al_top(cP, id)
		for (i = 1; i <= n; i++) printf "P%s%s%s%d%s%d%s%d%s%s\n", US, id, US, TV[i], US, p45[TK[i], 4], US, p45[TK[i], 5], US, al_name(TK[i])
		n = al_top(cF, id)
		for (i = 1; i <= n; i++) {
			k = al_name(TK[i])
			printf "F%s%s%s%d%s%s%s%s\n", US, id, US, TV[i], US, substr(k, 1, 3), US, substr(k, 5)
		}
		n = al_top(cG, id)
		for (i = 1; i <= n; i++) printf "G%s%s%s%d%s%s\n", US, id, US, TV[i], US, al_name(TK[i])
		n = al_top(sM, id)
		for (i = 1; i <= n; i++) printf "S%s%s%s%d%s%d%s%d%s%s\n", US, id, US, TV[i] + 0.5, US, sS[TK[i]] / sN[TK[i]] + 0.5, US, sN[TK[i]], US, al_name(TK[i])
	}
}
AWK

al_scan() { # now tz [since [until [top]]] : stdin -> the records above
	local top=${5:-10} max=${AL_MAX:-20000}
	[[ $top =~ ^[1-9][0-9]{0,2}$ ]] || top=10
	[[ $max =~ ^[1-9][0-9]{0,6}$ ]] || max=20000
	LC_ALL=C awk -v now="$1" -v tzm="$2" -v since="${3:-0}" -v until="${4:-0}" -v top="$top" -v max="$max" "$AL_AWK"
}
