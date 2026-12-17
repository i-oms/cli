#!/usr/bin/env bash
# ============================================================================
#  lib/docker.sh — the docker CLI as Git Bash must call it (docker, db tools)
#
#  A data library (no UI): sourcing it only defines the functions below; it
#  never draws, reads input or writes files, and it does not need
#  lib/tui.sh, so a tool's --list can use it too.
#
#    dk ARGS…         docker with MSYS argument conversion off: Git Bash
#                     rewrites anything that looks like a POSIX path
#                     (/bin/sh -> C:/Program Files/Git/usr/bin/sh) before
#                     docker.exe sees it; container paths and commands must
#                     reach the engine untouched. Elsewhere the two
#                     variables mean nothing.
#    dk_tty ARGS…     the same for `exec -it` / `run -it`: mintty (the
#                     default Git Bash window) is not a console to
#                     docker.exe, so it goes through winpty when present.
#    dk_needs_winpty  0 when dk_tty will use winpty
#    dk_log_blocks    a container's log as a block source for the viewer of
#                     lib/tui.sh; set DK_LOG to the container first
#
#  A lone copy of a tool folder (no lib/) defines a one-line `dk` fallback
#  itself (see the tool's header); dk_tty is only used by the TUI, which
#  needs the toolbox (and so this file) anyway.
#
#  Bash 3.2-safe.
# ============================================================================

if [[ -n ${_DK_LIB_LOADED:-} ]]; then return 0; fi
_DK_LIB_LOADED=1

dk_on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }

dk_needs_winpty() {
	dk_on_win && [[ ${TERM_PROGRAM:-} == mintty ]] && command -v winpty >/dev/null 2>&1
}

dk_tty() {
	if dk_needs_winpty; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' winpty docker "$@"
	else
		dk "$@"
	fi
}

# Cursors are time stamps: a block ends only where the stamp changes, so no
# line is shown twice or lost. Backwards, `--tail` has to grow (docker ignores
# the time limit's side of the log: `--until T --tail N` answers nothing), so
# DK_BACK remembers how many lines from the end the first loaded one is.
DK_LOG=""
DK_BACK=0
DK_LOG_N=1000
dk_log_blocks() { # op cursor
	local m="$BG_DIR/block.m" c=$2 n=$DK_LOG_N k got=0 tot=0 old=0 f="" l="" x=0 last=-1
	local -a a=(logs --timestamps)
	case $1 in
	first | next)
		[[ $1 == first ]] && c=""
		[[ -n $c ]] && a+=(--since "$c")
		: >"$m"
		dk "${a[@]}" "$DK_LOG" 2>&1 | PB_M=$m LC_ALL=C awk -v c="$c" -v n="$n" '
			!/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ { if (!g) { print; bad = 1 }; next }
			c != "" && ($1 "") <= (c "") { next }
			g >= n && $1 != l { more = 1; exit }
			{ print; l = $1; g++; if (f == "") f = l }
			END { print g + 0, more + 0, bad + 0, f, l > ENVIRON["PB_M"] }'
		read -r got x tot f l <"$m"
		((${got:-0} == 0 && ${tot:-0})) && return 1
		PB_T=$((! ${x:-0}))
		[[ $1 == first ]] && PB_H=1
		DK_BACK=0
		;;
	*)
		[[ $1 == last ]] && c="" DK_BACK=0
		k=$((DK_BACK + n + 1))
		while :; do
			: >"$m"
			dk "${a[@]}" --tail "$k" "$DK_LOG" 2>&1 | PB_M=$m LC_ALL=C awk -v c="$c" -v n="$n" '
				!/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ { if (!tot) { print; bad = 1 }; next }
				{ tot++ }
				c != "" && ($1 "") >= (c "") { next }
				{ r[++o] = $0; t[o] = $1; delete r[o - n - 1]; delete t[o - n - 1] }
				END {
					s = o > n ? o - n + 1 : 1
					if (o > n) {
						while (s <= o && t[s] == t[s - 1]) s++
						if (s > o) s = o - n + 1
					}
					for (i = s; i <= o; i++) print r[i]
					print o - s + 1, tot + 0, o + 0, bad + 0, t[s], t[o] > ENVIRON["PB_M"]
				}' >"$m.out"
			read -r got tot old x f l <"$m"
			((${tot:-0} < k || old > n || tot == last)) && break
			last=$tot k=$((k * 4))
		done
		cat -- "$m.out"
		((${tot:-0} == 0 && ${x:-0})) && return 1
		PB_H=$((tot < k && old <= n)) PB_T=0
		[[ $1 == last ]] && PB_T=1
		DK_BACK=$((tot - old + got))
		;;
	esac
	PB_A=$f PB_Z=$l
	[[ -n $f ]] && pb_span "$f" "$l" && PB_LAB+=" UTC"
	return 0
}
