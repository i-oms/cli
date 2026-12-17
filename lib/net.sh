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
#    nt_ssh_session  this shell's SSH session from SSH_CONNECTION (no fork):
#                       NT_SSH (1 = came in over SSH), NT_SSH_FROM (client
#                       address), NT_SSH_LADDR (this host's address it
#                       reached), NT_SSH_PORT (that port) — firewall, vpn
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
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_NT_LIB_LOADED:-} ]]; then return 0; fi
_NT_LIB_LOADED=1

NT_FL_LABEL="" NT_FL_ROOT=0 NT_RES="" NT_VIA=""
NT_FL_CMDS=()

nt_ssh_session() { # SSH_CONNECTION -> NT_SSH / NT_SSH_FROM / NT_SSH_LADDR / NT_SSH_PORT
	local a b c d
	NT_SSH=0 NT_SSH_FROM="" NT_SSH_LADDR="" NT_SSH_PORT=""
	[[ -n ${SSH_CONNECTION:-} ]] || return 0
	read -r a b c d <<<"$SSH_CONNECTION"
	[[ $d =~ ^[0-9]+$ ]] || return 0
	NT_SSH=1 NT_SSH_FROM=$a NT_SSH_LADDR=$c NT_SSH_PORT=$d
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
