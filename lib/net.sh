#!/usr/bin/env bash
# ============================================================================
#  lib/net.sh — name resolution and Windows command helpers
#  shared by the hosts, net, users, firewall, logs, runners, wsl and vpn tools
#
#  A data library (no UI): sourcing it only defines `nt_*` functions and a
#  few globals; it never draws, reads input or writes files, and it does not
#  need lib/tui.sh. Callers run the commands it plans (so they can print
#  them, add sudo, or stub them in tests).
#
#    nt_flush_plan   -> NT_FL_LABEL, NT_FL_CMDS (one command line per entry,
#                       split with read -ra), NT_FL_ROOT (1 = needs root /
#                       an elevated shell). No cache found: NT_FL_CMDS=().
#    nt_is_admin     0 when root (Unix) or an elevated shell (Windows)
#    nt_resolve NAME -> NT_RES (space-separated addresses the system resolver
#                       returns, hosts file included), NT_VIA (how); 1 = none
#    nt_ip4 ADDR     -> I4, the address as a number; nt_ip6 ADDR -> I6, its 32
#                       hex digits; 1 = not an address
#    nt_in_net A NET  0 when NET holds the address (or range) A, both families
#                       — vpn, security
#    nt_addrs        this machine's own addresses on stdout, one per line, both
#                       families, without prefix or zone — security, map
#    nt_country ADDR -> NT_CC, the country from a database on this machine (mmdblookup
#                       or geoiplookup); nobody is asked. 1 = not known — users, security
#    nt_ssh_session  this shell's SSH session from SSH_CONNECTION, also when
#                       sudo or su took that away (the parent processes know it):
#                       NT_SSH (1 = came in over SSH), NT_SSH_FROM (client
#                       address), NT_SSH_LADDR (this host's address it
#                       reached), NT_SSH_PORT (that port) — firewall, vpn.
#                       NT_SSH_IN=1 also when it came in over SSH but not all of
#                       that is known: a guard must then assume the worst
#
#    nt_nopc CMD...  run CMD with Git Bash's MSYS path/argument conversion
#                       off (netsh, tasklist, /add style flags stay as typed;
#                       a no-op wrapper elsewhere) — used by firewall, users
#    nt_net ARGS...  net.exe with the same conversion off
#    nt_win_cols     net.exe's name table on stdin -> one name per line
#                       (the 25-cell columns between the dashes and "The
#                       command completed"; English output)
#    nt_win_val LABEL TEXT -> WV, the value after net.exe's 29-cell label
#                       column ("Full Name", "Account active", …); 1 = absent
#
#    nt_for SECS CMD…   -> NT_FOR_CMD, an argv that ends CMD after SECS seconds
#    nt_cap_plan, nt_cap_run   a packet capture with tcpdump (the contract is
#                       above them) — net, ports
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_NT_LIB_LOADED:-} ]]; then return 0; fi
_NT_LIB_LOADED=1

NT_FL_LABEL="" NT_FL_ROOT=0 NT_RES="" NT_VIA=""
NT_FL_CMDS=()

nt_ip4() { # a.b.c.d -> I4; 1 when it is not one
	local a b c d
	[[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
	a=$((10#${BASH_REMATCH[1]})) b=$((10#${BASH_REMATCH[2]})) c=$((10#${BASH_REMATCH[3]})) d=$((10#${BASH_REMATCH[4]}))
	((a < 256 && b < 256 && c < 256 && d < 256)) || return 1
	I4=$(((a << 24) | (b << 16) | (c << 8) | d))
}

nt_ip6() { # IPv6 address -> I6, its 32 hex digits ; 1 when it is not one
	local a=${1%%%*} l r n g o="" t
	[[ $a == *:* && $a != *[!0-9A-Fa-f:.]* && $a != *:::* && $a != *::*::* ]] || return 1
	if [[ $a == *.* ]]; then # ::ffff:192.0.2.1
		nt_ip4 "${a##*:}" || return 1
		printf -v t '%x:%x' $((I4 >> 16)) $((I4 & 65535))
		a=${a%:*}:$t
	fi
	l=$a r=""
	[[ $a == *::* ]] && l=${a%%::*} r=${a#*::}
	[[ $l != :* && $l != *: && $r != :* && $r != *: ]] || return 1
	local -a L=() R=()
	IFS=: read -r -a L <<<"$l"
	IFS=: read -r -a R <<<"$r"
	n=$((8 - ${#L[@]} - ${#R[@]}))
	if [[ $a == *::* ]]; then ((n > 0)) || return 1; else ((n == 0)) || return 1; fi
	for g in ${L[@]+"${L[@]}"}; do
		((${#g} <= 4)) || return 1
		printf -v t '%04x' $((16#$g))
		o+=$t
	done
	for ((; n > 0; n--)); do o+=0000; done
	for g in ${R[@]+"${R[@]}"}; do
		((${#g} <= 4)) || return 1
		printf -v t '%04x' $((16#$g))
		o+=$t
	done
	I6=$o
}

nt_in_net() { # address[/prefix] net[/prefix] : 0 when the net holds the whole of it
	local a=${1%/*} net=${2%/*} p=32 q m
	if nt_ip4 "$a"; then
		m=$I4
		nt_ip4 "$net" || return 1
		q=32
		[[ $2 == */* ]] && p=${2#*/}
		[[ $1 == */* ]] && q=${1#*/}
		[[ $p =~ ^[0-9]{1,2}$ && $q =~ ^[0-9]{1,2}$ ]] || return 1
		p=$((10#$p)) q=$((10#$q))
		((p <= 32 && q >= p)) || return 1
		((p == 0)) && return 0
		(((m >> (32 - p)) == (I4 >> (32 - p))))
		return
	fi
	nt_ip6 "$a" || return 1
	m=$I6
	nt_ip6 "$net" || return 1
	p=128 q=128
	[[ $2 == */* ]] && p=${2#*/}
	[[ $1 == */* ]] && q=${1#*/}
	[[ $p =~ ^[0-9]{1,3}$ && $q =~ ^[0-9]{1,3}$ ]] || return 1
	p=$((10#$p)) q=$((10#$q))
	((p <= 128 && q >= p)) || return 1
	[[ ${m:0:p/4} == "${I6:0:p/4}" ]] || return 1
	((p % 4 == 0)) && return 0
	(((16#${m:p/4:1} >> (4 - p % 4)) == (16#${I6:p/4:1} >> (4 - p % 4))))
}

nt_addrs() { # this machine's addresses, one per line
	if nt_on_win; then
		ipconfig.exe 2>/dev/null | LC_ALL=C awk '/IPv[46]/ { sub(/\r$/, ""); sub(/^.*\. : /, ""); sub(/[%(].*/, ""); print }'
	else
		{ ip -o addr || ifconfig; } 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "inet" || $i == "inet6") { a = $(i + 1); sub(/^addr:/, "", a); sub(/[\/%].*/, "", a); print a } }'
	fi
}

nt_ssh_lost() { # -> NT_SC, the SSH_CONNECTION of a parent; else NT_SF, the address who(1) has for this terminal; NT_SX=1: an sshd is above, but nothing tells from where
	local p=$PPID l n=0
	NT_SC="" NT_SF="" NT_SX=0
	[[ -d /proc/self ]] || return 0
	while [[ $p =~ ^[0-9]+$ ]] && ((p > 1 && n++ < 40)); do
		while IFS= read -r -d '' l; do [[ $l == SSH_CONNECTION=* ]] && NT_SC=${l#*=} && return 0; done 2>/dev/null <"/proc/$p/environ"
		{ read -r l <"/proc/$p/stat"; } 2>/dev/null || break
		[[ $l == *"(sshd"* ]] && NT_SX=1
		read -r _ p _ <<<"${l##*) }"
	done
	l=$(who -m 2>/dev/null)
	[[ $l =~ \(([^()]+)\)[[:space:]]*$ ]] || return 0
	l=${BASH_REMATCH[1]}
	nt_ip4 "$l" || nt_ip6 "${l%%%*}" || {
		[[ $l == *.* ]] && l=$(getent ahosts "$l" 2>/dev/null) || return 0
		l=${l%%[[:space:]]*}
	}
	NT_SF=$l NT_SX=0
}
nt_ssh_session() { # -> NT_SSH / NT_SSH_FROM / NT_SSH_LADDR / NT_SSH_PORT ; from who(1) only the address is known, and NT_SSH stays 0
	local a b c d
	NT_SSH=0 NT_SSH_FROM="" NT_SSH_LADDR="" NT_SSH_PORT="" NT_SX=${NT_SX:-0}
	if [[ -z ${SSH_CONNECTION:-} ]]; then
		[[ -n ${NT_SC+x} ]] || nt_ssh_lost
		NT_SSH_FROM=$NT_SF
	fi
	read -r a b c d <<<"${SSH_CONNECTION:-$NT_SC}"
	NT_SSH_IN=0
	[[ -n $NT_SSH_FROM || $NT_SX == 1 ]] && NT_SSH_IN=1
	[[ $d =~ ^[0-9]+$ ]] || return 0
	NT_SSH=1 NT_SSH_IN=1 NT_SSH_FROM=$a NT_SSH_LADDR=$c NT_SSH_PORT=$d
}

nt_on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

nt_is_admin() { # 0 when this shell may change system files
	if nt_on_win; then
		# `net session` only succeeds in an elevated shell.
		MSYS_NO_PATHCONV=1 net session >/dev/null 2>&1
		return
	fi
	((${EUID:-1} == 0))
}

nt_flush_plan() { # -> NT_FL_LABEL / NT_FL_CMDS / NT_FL_ROOT for this host
	NT_FL_CMDS=()
	NT_FL_ROOT=1
	if nt_on_win; then
		NT_FL_LABEL="Windows DNS Client"
		NT_FL_CMDS=("ipconfig /flushdns")
		return 0
	fi
	case ${OSTYPE:-} in
	darwin*)
		NT_FL_LABEL="mDNSResponder"
		NT_FL_CMDS=("dscacheutil -flushcache" "killall -HUP mDNSResponder")
		return 0
		;;
	esac
	if command -v resolvectl >/dev/null 2>&1 && [[ -d /run/systemd/resolve ]]; then
		NT_FL_LABEL="systemd-resolved"
		NT_FL_CMDS=("resolvectl flush-caches")
	elif command -v systemd-resolve >/dev/null 2>&1 && [[ -d /run/systemd/resolve ]]; then
		NT_FL_LABEL="systemd-resolved"
		NT_FL_CMDS=("systemd-resolve --flush-caches")
	elif command -v nscd >/dev/null 2>&1 && [[ -e /var/run/nscd/socket || -e /run/nscd/socket ]]; then
		NT_FL_LABEL="nscd"
		NT_FL_CMDS=("nscd -i hosts")
	elif command -v pidof >/dev/null 2>&1 && pidof dnsmasq >/dev/null 2>&1; then
		NT_FL_LABEL="dnsmasq"
		NT_FL_CMDS=("killall -HUP dnsmasq")
	else
		NT_FL_LABEL="none"
		NT_FL_ROOT=0
	fi
	return 0
}

nt_resolve() { # name -> NT_RES / NT_VIA through the system resolver (hosts file first)
	local name=$1 out line a seen=" "
	NT_RES="" NT_VIA=""
	if nt_on_win; then
		# ping resolves through the Windows DNS Client (hosts file included);
		# one echo with a short wait, the address is in "Pinging name [ip]".
		NT_VIA="ping"
		out=$(MSYS_NO_PATHCONV=1 ping -n 1 -w 300 "$name" 2>/dev/null)
		while IFS= read -r line; do
			case $line in *"["*"]"*)
				a=${line#*[}
				a=${a%%]*}
				NT_RES=$a
				break
				;;
			esac
		done <<<"$out"
	elif command -v getent >/dev/null 2>&1; then
		NT_VIA="getent"
		out=$(getent ahosts "$name" 2>/dev/null || getent hosts "$name" 2>/dev/null)
		while IFS=' 	' read -r a line; do
			[[ -n $a ]] || continue
			case $seen in *" $a "*) continue ;; esac
			seen+="$a "
			NT_RES+="${NT_RES:+ }$a"
		done <<<"$out"
	elif command -v dscacheutil >/dev/null 2>&1; then
		NT_VIA="dscacheutil"
		out=$(dscacheutil -q host -a name "$name" 2>/dev/null)
		while IFS= read -r line; do
			case $line in ip_address:* | ipv6_address:*)
				a=${line#*: }
				case $seen in *" $a "*) continue ;; esac
				seen+="$a "
				NT_RES+="${NT_RES:+ }$a"
				;;
			esac
		done <<<"$out"
	else
		NT_VIA="none"
	fi
	[[ -n $NT_RES ]]
}

nt_country() { # address -> NT_CC ; 1 = not known
	local d f
	NT_CC=""
	if command -v mmdblookup >/dev/null 2>&1; then
		for d in /usr/share/GeoIP /var/lib/GeoIP /usr/local/share/GeoIP /opt/homebrew/var/GeoIP; do
			for f in "$d"/*Country*.mmdb "$d"/*City*.mmdb; do
				[[ -r $f ]] || continue
				# The answer looks like: "Germany" <utf8_string>
				NT_CC=$(mmdblookup --file "$f" --ip "$1" country names en 2>/dev/null | awk -F'"' 'NF > 2 { print $2; exit }')
				[[ -n $NT_CC ]] && break 2
			done
		done
	fi
	if [[ -z $NT_CC ]] && command -v geoiplookup >/dev/null 2>&1; then
		f=geoiplookup
		[[ $1 == *:* ]] && f=geoiplookup6
		NT_CC=$("$f" "$1" 2>/dev/null | awk -F': ' '/Country/ && !/not found/ { print $2; exit }')
	fi
	NT_CC=${NT_CC//[[:cntrl:]]/?}
	[[ -n $NT_CC ]]
}

# --- Windows command helpers (net.exe, netsh.exe) -------------------------------
nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

nt_net() { # net.exe with MSYS argument conversion off (/add, /delete stay as typed)
	MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' net "$@"
}

nt_win_cols() { # net's name table on stdin -> one name per line (25-cell columns)
	# `net user` packs names (20 chars at most) into 25-cell columns, so every
	# full cell ends in padding; `net localgroup NAME` prints one member per
	# line, and a member such as "NT AUTHORITY\Authenticated Users" is longer
	# than a cell. A line whose full cells do not all end in two spaces is
	# one name.
	local line on=0 c r cols
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		---*)
			on=1
			continue
			;;
		"The command completed"*) on=0 ;;
		esac
		((on)) || continue
		cols=1 r=$line
		while ((${#r} > 25)); do
			[[ ${r:0:25} == *"  " ]] || {
				cols=0
				break
			}
			r=${r:25}
		done
		if ((! cols)); then
			line=${line%"${line##*[![:space:]]}"}
			[[ -n $line ]] && printf '%s\n' "$line"
			continue
		fi
		while [[ -n $line ]]; do
			c=${line:0:25}
			line=${line:25}
			c=${c%"${c##*[![:space:]]}"}
			[[ -n $c ]] && printf '%s\n' "$c"
		done
	done
}

nt_win_val() { # label text -> WV (the value after the 29-cell label column)
	local line
	WV=""
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == "$1 "* ]]; then
			WV=${line:29}
			WV=${WV#"${WV%%[![:space:]]*}"}
			WV=${WV%"${WV##*[![:space:]]}"}
			return 0
		fi
	done <<<"$2"
	return 1
}

# --- A command with a time limit, and packet capture -----------------------------
# nt_for SECS CMD… -> NT_FOR_CMD, an argv that runs CMD for at most SECS seconds.
#   The limit belongs to the command, not to the caller: it also ends when the
#   tool is killed or its terminal closes, and under sudo the watchdog runs as
#   root too (a user cannot signal a root process). Ctrl-C ends it at once. It
#   gets no input.
#
# nt_cap_plan IFACE SECS PACKETS KB [FILTER WORD…]
#   Plans a tcpdump capture: 0 and NT_CAP_CMD (argv), NT_CAP_SHOW (as a person
#   would type it) and NT_CAP_KB; 1 and NT_CAP_ERR when it is not installed or an
#   argument is no good. The filter is one argument per word, as `read -r -a`
#   splits a typed line; never build a shell string from it. A word that starts
#   with "-" is refused: tcpdump would take it as an option, and some options run
#   programs. Limits: 1-3600 s, 1-1000000 packets, 1-1048576 KB.
# nt_cap_run FILE [PREFIX…]
#   Runs the plan into FILE, which must not exist yet; it is created 0600 and owned
#   by the caller. PREFIX is how the caller becomes root (as_root). Ends at
#   whichever limit comes first; the size limit is exact, so the last packet may be
#   cut. 0 when a packet was captured; NT_CAP_BYTES is the size of the file,
#   NT_CAP_ERR says what went wrong; a file without a packet is removed.
# The caller's part: gate the change, show NT_CAP_SHOW before it runs, and say
# $NT_CAP_NOTE.
NT_FOR_CMD=() NT_CAP_CMD=() NT_CAP_SHOW="" NT_CAP_ERR="" NT_CAP_KB=0 NT_CAP_BYTES=0
NT_CAP_NOTE="A capture holds what was sent: passwords, cookies and keys of unencrypted traffic can be read from the file. Share it with care and delete it when you are done."
# shellcheck disable=SC2016 # sh expands it
NT_FOR_SH='t=$1; shift
"$@" </dev/null & p=$!
trap "kill $p 2>/dev/null" HUP INT TERM
(trap "" HUP INT TERM; n=0
while [ "$n" -lt "$t" ] && kill -0 "$p" 2>/dev/null; do sleep 1; n=$((n + 1)); done
kill "$p" 2>/dev/null && sleep 2 && kill -9 "$p") </dev/null >/dev/null 2>&1 &
wait "$p"; r=$?
kill -0 "$p" 2>/dev/null && { wait "$p"; r=$?; }
exit "$r"'

nt_for() { # seconds cmd... -> NT_FOR_CMD
	NT_FOR_CMD=(sh -c "$NT_FOR_SH" sh "$@")
}

nt_cap_plan() { # iface seconds packets kb [filter word...] -> NT_CAP_CMD NT_CAP_SHOW NT_CAP_KB ; 1 + NT_CAP_ERR
	local ifc=$1 s=$2 n=$3 kb=$4 w bin=""
	shift 4
	NT_CAP_ERR="" NT_CAP_CMD=() NT_CAP_SHOW="" NT_CAP_KB=0
	if ! [[ $ifc =~ ^[A-Za-z0-9_][A-Za-z0-9_.:@-]{0,63}$ ]]; then
		NT_CAP_ERR="not an interface name: $ifc"
	elif ! [[ $s =~ ^[1-9][0-9]{0,3}$ ]] || ((s > 3600)); then
		NT_CAP_ERR="the time limit is 1 to 3600 seconds"
	elif ! [[ $n =~ ^[1-9][0-9]{0,6}$ ]] || ((n > 1000000)); then
		NT_CAP_ERR="the packet limit is 1 to 1000000"
	elif ! [[ $kb =~ ^[1-9][0-9]{0,6}$ ]] || ((kb > 1048576)); then
		NT_CAP_ERR="the size limit is 1 KB to 1 GB"
	fi
	for w in "$@"; do
		[[ $w != -* && $w != *[[:cntrl:]]* ]] || NT_CAP_ERR="a filter word cannot start with \"-\": $w"
	done
	[[ -z $NT_CAP_ERR ]] || return 1
	# Debian keeps it in /usr/sbin, which is not on a user's PATH.
	for w in "$(command -v tcpdump 2>/dev/null)" /usr/sbin/tcpdump /sbin/tcpdump /usr/bin/tcpdump; do
		[[ -n $w && -x $w ]] && bin=$w && break
	done
	if [[ -z $bin ]]; then
		NT_CAP_ERR="tcpdump is not installed"
		return 1
	fi
	# -p: the interface is not put into promiscuous mode. To stdout: tcpdump gives
	# up root before it opens a file, and AppArmor limits where it may write.
	nt_for "$s" "$bin" -p -nn -U -i "$ifc" -c "$n" -w - -- "$@"
	NT_CAP_CMD=("${NT_FOR_CMD[@]}") NT_CAP_KB=$kb
	w="$*"
	w=${w//\'/\'\\\'\'}
	NT_CAP_SHOW="tcpdump -p -nn -i $ifc -c $n${w:+ '$w'}   # at most $s s and $kb KB"
}

nt_cap_run() { # file [prefix...] -> NT_CAP_BYTES ; 1 + NT_CAP_ERR
	local f=$1 rc
	shift
	NT_CAP_ERR="" NT_CAP_BYTES=0
	if ((${#NT_CAP_CMD[@]} == 0)); then
		NT_CAP_ERR="nothing was planned"
	elif [[ -e $f || -L $f ]]; then
		NT_CAP_ERR="$f exists already"
	fi
	[[ -z $NT_CAP_ERR ]] || return 1
	(
		umask 077
		set -C # never into a file or a link that appeared meanwhile
		{ exec 7>"$f"; } 2>/dev/null || exit 97
		"$@" "${NT_CAP_CMD[@]}" | head -c "$((NT_CAP_KB * 1024))" >&7
		exit "${PIPESTATUS[0]}"
	)
	rc=$?
	if ((rc == 97)); then
		NT_CAP_ERR="cannot write $f"
		return 1
	fi
	NT_CAP_BYTES=$(wc -c <"$f" 2>/dev/null)
	NT_CAP_BYTES=$((NT_CAP_BYTES + 0))
	((NT_CAP_BYTES > 24)) && return 0 # 24 bytes are the header alone
	rm -f -- "$f"
	NT_CAP_BYTES=0
	if ((rc)); then NT_CAP_ERR="tcpdump failed (code $rc)"; else NT_CAP_ERR="no packet matched"; fi
	return 1
}
