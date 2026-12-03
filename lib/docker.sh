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
#
#  A lone copy of a tool folder (no lib/) defines a one-line `dk` fallback
#  itself (see the tool's header); dk_tty is only used by the TUI, which
#  needs the toolbox (and so this file) anyway.
#
#  Bash 3.2-safe.
# ============================================================================

if [[ -n ${_DK_LIB_LOADED:-} ]]; then return 0; fi
_DK_LIB_LOADED=1

dk_on_win() { case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac; return 1; }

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
