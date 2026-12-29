#!/usr/bin/env bash
# ============================================================================
#  lib/files.sh — changing a system file safely
#
#  Shared by system, storage and security (/etc/fstab, sysctl and limits drop-ins). It uses
#  lib/tui.sh to ask and to run commands; sourcing it only defines functions.
#
#    WF_DIR, WF_KEEP      the tool's backup folder, copies kept per file (10)
#    wf_stamp             -> STAMP, unique for this moment and process
#    wf_new < CONTENT     -> TMPF, a temporary file with the whole new content,
#                         read back and compared. 1 = it could not be written
#                         (said on screen; TMPF is empty then and wf_put refuses)
#    wf_cat FILE          print it, with a line end after the last line
#    wf_put NEW TARGET    copy TARGET to WF_DIR (-> WF_MADE), then replace it as
#                         root: a full disk or a stop leaves the old file whole.
#                         1 = nothing was written, or the command failed
#    wf_diff OLD NEW      print what changes, as - and + lines
#    wf_backups GLOB…     -> WF_LIST, the backups whose file name matches, newest
#                         first, separated by | (for a form's pick)
# ============================================================================

if [[ -n ${_FILES_LIB_LOADED:-} ]]; then return 0; fi
_FILES_LIB_LOADED=1

WF_DIR="" WF_KEEP=10 WF_MADE="" WF_LIST=""

wf_stamp() { STAMP="$(date +%Y%m%d-%H%M%S)-$$"; } # one fork, action paths only

wf_new() { # stdin: the new content -> TMPF
	local t=""
	# In memory first: on a full /tmp only some writes fail, and half a file
	# must never replace a system file.
	IFS= read -r -d '' t
	TMPF=$(mktemp "${TMPDIR:-/tmp}/toolbox-file.XXXXXX" 2>/dev/null)
	if [[ -n $TMPF ]] && printf '%s' "$t" 2>/dev/null >"$TMPF" && [[ $(cat -- "$TMPF" && printf x) == "${t}x" ]]; then return 0; fi
	[[ -n $TMPF ]] && rm -f -- "$TMPF"
	TMPF=""
	printf '  %s✖ no temporary file could be written (%s): is the disk full?%s\n' "$RE" "${TMPDIR:-/tmp}" "$R"
	cli_done 1
	return 1
}

wf_cat() { # file
	local l
	[[ -r $1 ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$1"
}

wf_there() { [[ -e $1 ]] || { [[ -n ${SUDO:-} ]] && as_root test -e "$1" 2>/dev/null; }; } # file : also in a folder only root may enter

wf_put() { # new-content target
	local n f k=0 r=0
	if [[ ! -f $1 ]]; then
		cli_done 1
		return 1
	fi
	# Its mode and owner stay; a link stays one; a mounted file is only filled.
	# shellcheck disable=SC2016
	local PUT_SH='set -e; umask 022; i=0; while [ -L "$2" ] && [ $i -lt 20 ]; do l=$(readlink "$2"); case $l in /*) ;; *) l=$(dirname "$2")/$l ;; esac; set -- "$1" "$l"; i=$((i + 1)); done; mkdir -p "$(dirname "$2")"; n="$2.toolbox-new"; trap '\''rm -f "$n"'\'' EXIT; if [ -e "$2" ]; then cp -p "$2" "$n"; fi; cat "$1" >"$n"; mv -f "$n" "$2" 2>/dev/null || cat "$n" >"$2"'
	WF_MADE=""
	if [[ $GATE == "" ]] && wf_there "$2"; then
		wf_stamp
		f="${WF_DIR:?}/${2##*/}.$STAMP"
		# Written and taken back within one second: never over the first backup.
		while [[ -e $f ]]; do f=$f-2; done
		if ! mkdir -p "$WF_DIR" 2>/dev/null || ! { if [[ -r $2 ]]; then cat -- "$2"; else as_root cat -- "$2"; fi; } >"$f" 2>/dev/null; then
			rm -f -- "$f" 2>/dev/null
			printf '  %s✖ %s could not be backed up to %s: nothing was written%s\n' "$RE" "$2" "$WF_DIR" "$R"
			cli_done 1
			return 1
		fi
		WF_MADE=$f
	fi
	printf '  %swrites %s%s\n' "$DI" "$2" "$R"
	run_shown as_root sh -c "$PUT_SH" sh "$1" "$2" || r=1
	# After the write, and never the new copy (the clock may be behind the others)
	# or the one that was just put back.
	[[ -n $WF_MADE ]] && for n in $(ls -1r "$WF_DIR" 2>/dev/null); do # names without blanks: ours
		[[ $n == "${2##*/}".[0-9]* && $WF_DIR/$n != "$WF_MADE" && $WF_DIR/$n != "$1" ]] || continue
		k=$((k + 1))
		((k >= WF_KEEP)) && rm -f -- "${WF_DIR:?}/${n:?}"
	done
	return $r
}

wf_diff() { # old new
	local l
	printf '\n'
	while IFS= read -r l; do
		case $l in
		'< '*) printf '  %s- %s%s\n' "$RE" "${l#< }" "$R" ;;
		'> '*) printf '  %s+ %s%s\n' "$GR" "${l#> }" "$R" ;;
		esac
	done < <(diff "$1" "$2" 2>/dev/null)
	printf '\n'
}

wf_backups() { # name-glob…
	local n g
	WF_LIST=""
	for n in $(ls -1r "$WF_DIR" 2>/dev/null); do
		# shellcheck disable=SC2053
		for g; do [[ $n == $g ]] && WF_LIST+="${WF_LIST:+|}$n" && break; done
	done
}
