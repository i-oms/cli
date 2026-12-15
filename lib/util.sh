#!/usr/bin/env bash
# ============================================================================
#  lib/util.sh — small process helpers shared by tools (db, net, ssh)
#
#  A data library (no UI): sourcing it only defines the functions below; it
#  never draws, reads input or writes files, and it does not need
#  lib/tui.sh, so a tool's --list can use it too.
#
#    ut_tmo SECS CMD…  run CMD (a command or a shell function) with a
#                      watchdog, since macOS has no `timeout`: its status,
#                      or 124 with "timed out after Ns" on stderr when it
#                      had to be killed. stdin is passed through; the
#                      watchdog holds neither stdout nor stderr, so
#                      `x=$(ut_tmo 5 cmd)` returns as soon as cmd ends.
#
#    ut_clip TEXT      put TEXT on the clipboard: clip.exe / pbcopy /
#                      wl-copy / xclip / xsel, else (or when that fails)
#                      OSC 52 to the terminal; UT_CLIPW says where it went
#                      ("clipboard" or "terminal clipboard (OSC 52)"),
#                      status 1 when nothing took it. TUI-only (no fallback).
#
#  A lone copy of a tool folder (no lib/) defines a one-line fallback that
#  runs CMD without a watchdog (see the tool's header): --list still works,
#  it just cannot give up on a hung command.
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_UT_LIB_LOADED:-} ]]; then return 0; fi
_UT_LIB_LOADED=1

ut_kids() { # pid -> KIDS, its descendants (empty where ps shows no parents, e.g. busybox)
	# pid and ppid are the first two numbers side by side: a Windows user name
	# may hold spaces, so their column is not fixed.
	KIDS=$(ps -ef 2>/dev/null | awk -v root="$1" '
		{ for (i = 2; i < NF; i++) if ($i ~ /^[0-9]+$/ && $(i + 1) ~ /^[0-9]+$/) { par[$i] = $(i + 1); break } }
		END {
			want[root] = 1
			do {
				more = 0
				for (c in par) if (!(c in want) && (par[c] in want)) { want[c] = 1; more = 1; printf "%s ", c }
			} while (more)
		}')
}

ut_tmo() { # secs cmd... : run with a watchdog (macOS has no timeout); 124 on timeout
	local t=$1 p w rc
	shift
	"$@" 0<&0 &
	p=$!
	# The watchdog must not hold stdout/stderr: a $(…) around ut_tmo would
	# otherwise wait for its sleep to end, i.e. always the full timeout.
	# TERM (the command finished) also ends the sleep. On a timeout the
	# command goes with everything it started: a killed function would leave
	# its docker or curl running.
	# The loop: a TERM that reaches the sleep before its exec is lost.
	(
		IFS=$' \t\n'
		trap 'n=0; while kill "$!" && ((n++ < 5000)); do :; done; exit 0' TERM
		sleep "$t" &
		wait "$!"
		ut_kids "$p"
		kill "$p" $KIDS
	) >/dev/null 2>&1 &
	w=$!
	wait "$p"
	rc=$?
	kill "$w" 2>/dev/null
	wait "$w" 2>/dev/null
	if ((rc == 143)); then
		echo "timed out after ${t}s" >&2
		return 124
	fi
	return $rc
}

ut_clip() { # text -> UT_CLIPW (where it went); 1 when nothing took it
	# A clipboard command when one is there (clip.exe on Windows and WSL,
	# pbcopy, wl-copy under Wayland, xclip or xsel under X11); when none is
	# there or it fails, OSC 52, which the terminal itself puts on the
	# clipboard (works over ssh). UT_CLIP_TTY overrides /dev/tty for tests.
	local -a c=()
	UT_CLIPW=clipboard
	if command -v clip.exe >/dev/null 2>&1; then
		c=(clip.exe)
	elif command -v pbcopy >/dev/null 2>&1; then
		c=(pbcopy)
	elif [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v wl-copy >/dev/null 2>&1; then
		c=(wl-copy)
	elif [[ -n ${DISPLAY:-} ]] && command -v xclip >/dev/null 2>&1; then
		c=(xclip -selection clipboard)
	elif [[ -n ${DISPLAY:-} ]] && command -v xsel >/dev/null 2>&1; then
		c=(xsel -b -i)
	fi
	if ((${#c[@]})) && printf '%s' "$1" | "${c[@]}" 2>/dev/null; then
		return 0
	fi
	command -v base64 >/dev/null 2>&1 || return 1
	UT_CLIPW="terminal clipboard (OSC 52)"
	{ printf '\e]52;c;%s\a' "$(printf '%s' "$1" | base64 | tr -d '\r\n')" >"${UT_CLIP_TTY:-/dev/tty}"; } 2>/dev/null
}
