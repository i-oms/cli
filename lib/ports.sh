#!/usr/bin/env bash
# ============================================================================
#  lib/ports.sh — listening sockets and connections, normalized for every OS
#
#  A data library (no UI): the ports tool lists listeners and connections
#  with it, and the firewall (EXPOSURE sheet) and proc (ports of a process)
#  tools are meant to reuse it. Sourcing it only defines `pt_*` functions and
#  a few globals; it never draws, reads input or writes files. It does not
#  need lib/tui.sh.
#
#  One collector call per OS, then a parser that reads stdin (so fixtures
#  test the parsers directly):
#
#    Linux    ss -Htuanp            -> pt_parse_ss
#             netstat -tuanp        -> pt_parse_netstat   (no ss: busybox, old)
#    macOS    lsof -nP -iTCP -iUDP -F pcLftPnT  -> pt_parse_lsof
#    Windows  netstat -ano + tasklist /SVC /FO CSV /NH -> pt_parse_win
#
#  Output, one record per line ('|' inside a value becomes '!'):
#
#    L|proto|fam|addr|port|pid|name|user|services        a listener
#    N|proto|fam|laddr|lport|raddr|rport|state|pid|name|user   a connection
#
#  proto = tcp | udp, fam = 4 | 6, pid/name/user empty when the owner is not
#  visible (another user's socket without root). States are normalized to
#  ESTABLISHED, CLOSE_WAIT, SYN_SENT, SYN_RECV, FIN_WAIT, LAST_ACK, CLOSING;
#  TIME_WAIT sockets (no owner) are dropped. Bash 3.2-safe.
# ============================================================================

if [[ -n ${_PT_LIB_LOADED:-} ]]; then return 0; fi
_PT_LIB_LOADED=1

PT_BK=""  # win | ss | netstat | lsof | none
PT_ERR="" # first error line of the collector, when it failed

pt_on_win() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }

pt_detect() { # -> PT_BK (PORTS_BACKEND forces one)
	case ${PORTS_BACKEND:-} in win | ss | netstat | lsof)
		PT_BK=$PORTS_BACKEND
		return 0
		;;
	esac
	PT_BK=none
	if pt_on_win; then
		command -v netstat.exe >/dev/null 2>&1 && PT_BK=win
	elif [[ ${OSTYPE:-} == darwin* ]] && command -v lsof >/dev/null 2>&1; then
		PT_BK=lsof
	elif command -v ss >/dev/null 2>&1; then
		PT_BK=ss
	elif command -v netstat >/dev/null 2>&1; then
		PT_BK=netstat
	elif command -v lsof >/dev/null 2>&1; then
		PT_BK=lsof
	fi
	[[ $PT_BK != none ]]
}

pt_hostport() { # "addr:port" -> PT_A (no brackets, no %iface) and PT_P
	local s=$1
	PT_P=${s##*:}
	PT_A=${s%:*}
	PT_A=${PT_A#[}
	PT_A=${PT_A%]}
	PT_A=${PT_A%%%*}
	[[ $PT_P == "*" ]] && PT_P=""
	return 0
}

pt_fam() { # addr -> PT_F (4 | 6)
	case $1 in *:*) PT_F=6 ;; *) PT_F=4 ;; esac
	case $1 in ::ffff:*.*) PT_F=4 ;; esac
}

pt_scope() { # addr -> PT_SC: loopback | any | lan | public
	local a=${1#::ffff:}
	case $a in
	127.* | ::1 | localhost) PT_SC=loopback ;;
	0.0.0.0 | :: | "*" | "") PT_SC=any ;;
	10.* | 192.168.* | 169.254.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].* | 100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].*) PT_SC=lan ;;
	[fF][cdCD]* | [fF][eE]80:*) PT_SC=lan ;;
	*) PT_SC=public ;;
	esac
}

pt_state() { # raw state -> PT_S (normalized; "" = a listener)
	case $1 in
	LISTEN | LISTENING | UNCONN | "") PT_S="" ;;
	ESTAB | ESTABLISHED) PT_S=ESTABLISHED ;;
	CLOSE-WAIT | CLOSE_WAIT) PT_S=CLOSE_WAIT ;;
	SYN-SENT | SYN_SENT) PT_S=SYN_SENT ;;
	SYN-RECV | SYN_RECV | SYN_RECEIVED) PT_S=SYN_RECV ;;
	FIN-WAIT-1 | FIN-WAIT-2 | FIN_WAIT1 | FIN_WAIT2 | FIN_WAIT_1 | FIN_WAIT_2) PT_S=FIN_WAIT ;;
	LAST-ACK | LAST_ACK) PT_S=LAST_ACK ;;
	CLOSING) PT_S=CLOSING ;;
	TIME-WAIT | TIME_WAIT) PT_S=TIME_WAIT ;;
	CLOSED | CLOSE) PT_S=CLOSED ;;
	*) PT_S=$1 ;;
	esac
}

pt_emit_l() { # proto addr port pid name user services
	pt_fam "$2"
	printf 'L|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$PT_F" "$2" "$3" "$4" "${5//|/!}" "${6//|/!}" "${7//|/!}"
}

pt_emit_n() { # proto laddr lport raddr rport state pid name user
	pt_fam "$2"
	printf 'N|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$PT_F" "$2" "$3" "$4" "$5" "$6" "$7" "${8//|/!}" "${9//|/!}"
}

# --- ss -Htuanp ---------------------------------------------------------------
# Netid State Recv-Q Send-Q Local:Port Peer:Port users:(("name",pid=1,fd=3),…)
pt_parse_ss() {
	local net st rq sq loc peer proc la lp ra rp pid name t
	while read -r net st rq sq loc peer proc; do
		case $net in tcp | udp) ;; *) continue ;; esac
		pt_state "$st"
		[[ $PT_S == TIME_WAIT ]] && continue
		pt_hostport "$loc"
		la=$PT_A lp=$PT_P
		pt_hostport "$peer"
		ra=$PT_A rp=$PT_P
		pid="" name=""
		case $proc in *pid=*)
			t=${proc#*\(\(\"}
			name=${t%%\"*}
			t=${proc#*pid=}
			pid=${t%%[!0-9]*}
			;;
		esac
		[[ -n $lp ]] || continue
		if [[ $st == LISTEN || ($net == udp && -z $rp) ]]; then
			pt_emit_l "$net" "$la" "$lp" "$pid" "$name" "" ""
		elif [[ $net == tcp || -n $rp ]]; then
			pt_emit_n "$net" "$la" "$lp" "$ra" "$rp" "$PT_S" "$pid" "$name" ""
		fi
	done
	return 0
}

# --- netstat -tuanp (Linux net-tools and busybox) -----------------------------
# Proto Recv-Q Send-Q Local Foreign [State] PID/Program  (udp has no State)
pt_parse_netstat() {
	local proto rq sq loc fr f6 rest st pp pid name la lp ra rp
	while read -r proto rq sq loc fr f6 rest; do
		case $proto in tcp | tcp6 | udp | udp6) ;; *) continue ;; esac
		st="" pp=""
		case $f6 in
		LISTEN | ESTABLISHED | TIME_WAIT | CLOSE_WAIT | SYN_SENT | SYN_RECV | FIN_WAIT1 | FIN_WAIT2 | LAST_ACK | CLOSING | CLOSE)
			st=$f6 pp=$rest
			;;
		*) pp="$f6${rest:+ $rest}" ;;
		esac
		pt_state "$st"
		[[ $PT_S == TIME_WAIT ]] && continue
		pid="" name=""
		case $pp in [0-9]*/*)
			pid=${pp%%/*}
			name=${pp#*/}
			name=${name%%[: ]*}
			;;
		esac
		pt_hostport "$loc"
		la=$PT_A lp=$PT_P
		pt_hostport "$fr"
		ra=$PT_A rp=$PT_P
		[[ -n $lp ]] || continue
		proto=${proto%6}
		if [[ $st == LISTEN || ($proto == udp && (-z $rp || $rp == 0)) ]]; then
			pt_emit_l "$proto" "$la" "$lp" "$pid" "$name" "" ""
		elif [[ $proto == tcp || -n $rp ]]; then
			pt_emit_n "$proto" "$la" "$lp" "$ra" "$rp" "$PT_S" "$pid" "$name" ""
		fi
	done
	return 0
}

# --- lsof -nP -iTCP -iUDP -F pcLftPnT (macOS, also Linux) ---------------------
# One field per line: p<pid> c<command> L<login> then per file f<fd> t<IPv4|IPv6>
# P<TCP|UDP> n<name> T<ST=LISTEN>…  The name is "a:p" or "a:p->b:q".
pt_parse_lsof() {
	local line tag val pid="" cmd="" user="" fam="" proto="" name="" st="" have=0
	_pt_lsof_flush() {
		((have)) || return 0
		have=0
		[[ -n $name ]] || return 0
		local proto2 la lp ra="" rp=""
		case $proto in TCP) proto2=tcp ;; UDP) proto2=udp ;; *) return 0 ;; esac
		if [[ $name == *"->"* ]]; then
			pt_hostport "${name%%->*}"
			la=$PT_A lp=$PT_P
			pt_hostport "${name#*->}"
			ra=$PT_A rp=$PT_P
		else
			pt_hostport "$name"
			la=$PT_A lp=$PT_P
		fi
		[[ -n $lp ]] || return 0
		pt_state "$st"
		[[ $PT_S == TIME_WAIT ]] && return 0
		if [[ $st == LISTEN || ($proto2 == udp && -z $rp) ]]; then
			pt_emit_l "$proto2" "$la" "$lp" "$pid" "$cmd" "$user" ""
		elif [[ -n $rp ]]; then
			pt_emit_n "$proto2" "$la" "$lp" "$ra" "$rp" "$PT_S" "$pid" "$cmd" "$user"
		fi
	}
	while IFS= read -r line || [[ -n $line ]]; do
		tag=${line:0:1}
		val=${line:1}
		case $tag in
		p)
			_pt_lsof_flush
			pid=$val cmd="" user=""
			;;
		c) cmd=$val ;;
		L) user=$val ;;
		f)
			_pt_lsof_flush
			have=1 fam="" proto="" name="" st=""
			;;
		t) fam=$val ;;
		P) proto=$val ;;
		n) name=$val ;;
		T) case $val in ST=*) st=${val#ST=} ;; esac ;;
		esac
	done
	_pt_lsof_flush
	return 0
}

# --- Windows: netstat -ano + tasklist /SVC /FO CSV /NH ------------------------
# pid -> image and services are kept in one variable per pid (bash 3.2 has no
# associative arrays): PTW_<pid> and PTS_<pid>.
PT_WPIDS=""
pt_winmap_load() { # stdin: tasklist /SVC /FO CSV /NH
	local line img pid svc v
	for v in $PT_WPIDS; do unset "PTW_$v" "PTS_$v"; done
	PT_WPIDS=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ $line == \"*\",\"*\",\"*\" ]] || continue
		line=${line#\"}
		img=${line%%\",\"*}
		line=${line#*\",\"}
		pid=${line%%\",\"*}
		svc=${line#*\",\"}
		svc=${svc%\"}
		[[ $pid =~ ^[0-9]+$ ]] || continue
		[[ $svc == N/A ]] && svc=""
		printf -v "PTW_$pid" '%s' "$img"
		printf -v "PTS_$pid" '%s' "${svc//,/ }"
		PT_WPIDS+=" $pid"
	done
	return 0
}

pt_parse_win() { # stdin: netstat -ano (pt_winmap_load first for names)
	local proto loc fr st pid la lp ra rp v name svc
	while read -r proto loc fr st pid; do
		proto=${proto%$'\r'}
		case $proto in TCP | UDP) ;; *) continue ;; esac
		if [[ $proto == UDP ]]; then
			pid=$st st=""
		fi
		pid=${pid%$'\r'}
		[[ $pid =~ ^[0-9]+$ ]] || pid=""
		pt_state "$st"
		[[ $PT_S == TIME_WAIT ]] && continue
		name="" svc=""
		if [[ -n $pid ]]; then
			v="PTW_$pid"
			name=${!v:-}
			v="PTS_$pid"
			svc=${!v:-}
		fi
		[[ $pid == 0 ]] && pid="" && name=""
		pt_hostport "$loc"
		la=$PT_A lp=$PT_P
		pt_hostport "$fr"
		ra=$PT_A rp=$PT_P
		[[ -n $lp ]] || continue
		if [[ $proto == UDP ]]; then
			[[ $fr == "*:*" ]] || continue # connected UDP is rare: skip
			pt_emit_l udp "$la" "$lp" "$pid" "$name" "" "$svc"
		elif [[ $st == LISTENING ]]; then
			pt_emit_l tcp "$la" "$lp" "$pid" "$name" "" "$svc"
		else
			pt_emit_n tcp "$la" "$lp" "$ra" "$rp" "$PT_S" "$pid" "$name" ""
		fi
	done
	return 0
}

# --- Collector ------------------------------------------------------------------
pt_collect() { # [prefix…] (e.g. sudo -n) -> L/N lines on stdout; 1 on failure
	local out rc tf tp
	PT_ERR=""
	[[ -n $PT_BK ]] || pt_detect
	case $PT_BK in
	win)
		tf="${TMPDIR:-/tmp}/ptw.$$.$RANDOM" # no mktemp: a fork is ~1 s on a busy Windows host
		: >"$tf" || return 1
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' tasklist.exe /SVC /FO CSV /NH >"$tf" 2>/dev/null &
		tp=$!
		out=$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' netstat.exe -ano 2>&1)
		rc=$?
		wait "$tp" 2>/dev/null
		pt_winmap_load <"$tf"
		rm -f -- "$tf"
		((rc == 0)) || {
			PT_ERR=${out%%$'\n'*}
			return 1
		}
		pt_parse_win <<<"$out"
		;;
	ss)
		out=$("$@" ss -Htuanp 2>&1)
		rc=$?
		((rc == 0)) || {
			PT_ERR=${out%%$'\n'*}
			return 1
		}
		pt_parse_ss <<<"$out"
		;;
	netstat)
		out=$("$@" netstat -tuanp 2>/dev/null)
		rc=$?
		[[ -n $out ]] || out=$("$@" netstat -tuan 2>&1) # no -p (macOS netstat, old)
		pt_parse_netstat <<<"$out"
		;;
	lsof)
		# lsof exits 1 when nothing matched: that is an empty list, not an error.
		out=$("$@" lsof -nP -iTCP -iUDP -F pcLftPnT 2>/dev/null)
		pt_parse_lsof <<<"$out"
		;;
	*)
		PT_ERR="no ss, netstat or lsof found"
		return 1
		;;
	esac
	return 0
}

# --- TCP probe (bash /dev/tcp under a watchdog; no nc needed) -----------------
pt_tcp_probe() { # host port [seconds] -> PT_PR: open | closed | timeout, PT_MS
	local h=$1 p=$2 s=${3:-3} pid t0="" t1 s0=$SECONDS
	PT_PR=closed PT_MS=""
	[[ -n ${EPOCHREALTIME:-} ]] && t0=${EPOCHREALTIME/[.,]/}
	(exec 3<>"/dev/tcp/$h/$p") 2>/dev/null &
	pid=$!
	# Time-based watchdog: on a busy Windows host one `sleep` fork can cost more
	# than its own 0.1 s, so counting iterations would stretch the timeout.
	while kill -0 "$pid" 2>/dev/null && ((SECONDS - s0 < s)); do
		sleep 0.1
	done
	if kill -0 "$pid" 2>/dev/null; then
		kill "$pid" 2>/dev/null
		wait "$pid" 2>/dev/null
		PT_PR=timeout
		return 2
	fi
	if wait "$pid"; then
		PT_PR=open
		if [[ -n $t0 && -n ${EPOCHREALTIME:-} ]]; then
			t1=${EPOCHREALTIME/[.,]/}
			PT_MS=$(((t1 - t0) / 1000))
		fi
		return 0
	fi
	return 1
}

# --- Names and risk ---------------------------------------------------------------
pt_wellknown() { # port -> PT_WK (common service name, "" when unknown)
	case $1 in
	20) PT_WK=ftp-data ;; 21) PT_WK=ftp ;; 22) PT_WK=ssh ;; 23) PT_WK=telnet ;;
	25) PT_WK=smtp ;; 53) PT_WK=dns ;; 67 | 68) PT_WK=dhcp ;; 69) PT_WK=tftp ;;
	80) PT_WK=http ;; 88) PT_WK=kerberos ;; 110) PT_WK=pop3 ;; 111) PT_WK=rpcbind ;;
	123) PT_WK=ntp ;; 135) PT_WK=msrpc ;; 137) PT_WK=netbios-ns ;; 138) PT_WK=netbios-dgm ;;
	139) PT_WK=netbios ;; 143) PT_WK=imap ;; 161) PT_WK=snmp ;; 389) PT_WK=ldap ;;
	443) PT_WK=https ;; 445) PT_WK=smb ;; 465) PT_WK=smtps ;; 500) PT_WK=ike ;;
	514) PT_WK=syslog ;; 587) PT_WK=submission ;; 631) PT_WK=ipp ;; 636) PT_WK=ldaps ;;
	853) PT_WK=dns-tls ;; 873) PT_WK=rsync ;; 993) PT_WK=imaps ;; 995) PT_WK=pop3s ;;
	1080) PT_WK=socks ;; 1194) PT_WK=openvpn ;; 1433) PT_WK=mssql ;; 1521) PT_WK=oracle ;;
	1883) PT_WK=mqtt ;; 2049) PT_WK=nfs ;; 2375) PT_WK=docker-api ;; 2376) PT_WK=docker-tls ;;
	2379) PT_WK=etcd ;; 2380) PT_WK=etcd-peer ;; 3000) PT_WK=dev-server ;; 3306) PT_WK=mysql ;;
	3389) PT_WK=rdp ;; 4369) PT_WK=epmd ;; 5000) PT_WK=dev-server ;; 5037) PT_WK=adb ;;
	5173) PT_WK=vite ;; 5353) PT_WK=mdns ;; 5355) PT_WK=llmnr ;; 5432) PT_WK=postgres ;;
	5672) PT_WK=amqp ;; 5900) PT_WK=vnc ;; 5984) PT_WK=couchdb ;; 6379) PT_WK=redis ;;
	6443) PT_WK=k8s-api ;; 7680) PT_WK=delivery-opt ;; 8000) PT_WK=http-alt ;;
	8080) PT_WK=http-alt ;; 8086) PT_WK=influxdb ;; 8443) PT_WK=https-alt ;;
	8888) PT_WK=http-alt ;; 9000) PT_WK=dev-server ;; 9042) PT_WK=cassandra ;;
	9090) PT_WK=prometheus ;; 9100) PT_WK=node-exporter ;; 9200) PT_WK=elasticsearch ;;
	9300) PT_WK=es-transport ;; 9418) PT_WK=git ;; 11211) PT_WK=memcached ;;
	15672) PT_WK=rabbitmq-ui ;; 27017 | 27018) PT_WK=mongodb ;; 51820) PT_WK=wireguard ;;
	*) PT_WK="" ;;
	esac
}

pt_risk() { # port -> PT_RK: 2 never public (unauthenticated by default),
	#            1 usually local-only, 0 meant to be reachable
	case $1 in
	2375 | 23 | 11211) PT_RK=2 ;;
	135 | 139 | 445 | 1433 | 1521 | 2379 | 2380 | 3306 | 3389 | 5432 | 5672 | 5900 | 5984 | 6379 | 8086 | 9042 | 9200 | 9300 | 15672 | 27017 | 27018) PT_RK=1 ;;
	*) PT_RK=0 ;;
	esac
}
