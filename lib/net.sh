#!/usr/bin/env bash
# ============================================================================
#  lib/net.sh — name resolution helpers shared by the hosts and net tools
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
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_NT_LIB_LOADED:-} ]]; then return 0; fi
_NT_LIB_LOADED=1

NT_FL_LABEL="" NT_FL_ROOT=0 NT_RES="" NT_VIA=""
NT_FL_CMDS=()

nt_on_win() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }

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
