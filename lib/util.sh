#!/usr/bin/env bash
# ============================================================================
#  lib/util.sh — small process helpers shared by tools (db, net)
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
#  A lone copy of a tool folder (no lib/) defines a one-line fallback that
#  runs CMD without a watchdog (see the tool's header): --list still works,
#  it just cannot give up on a hung command.
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_UT_LIB_LOADED:-} ]]; then return 0; fi
_UT_LIB_LOADED=1

ut_tmo() { # secs cmd... : run with a watchdog (macOS has no timeout); 124 on timeout
	local t=$1 p w rc
	shift
	"$@" 0<&0 &
	p=$!
	# The watchdog must not hold stdout/stderr: a $(…) around ut_tmo would
	# otherwise wait for its sleep to end, i.e. always the full timeout.
	(
		sleep "$t"
		kill "$p"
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
