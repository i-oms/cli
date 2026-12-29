#!/usr/bin/env bash
# ============================================================================
#  lib/rows.sh — the row model of the sheet tools that mostly state facts
#
#  Shared by system, storage and security: every sheet has the same kind of row, and what
#  can be done with one is decided by its kind. The scan prints lines; the screen,
#  --list and --json read them back. It needs lib/tui.sh for rw_list and
#  lib/util.sh for rw_json.
#
#  The scan (a background job):
#    rw_row SHEET KIND KEY ARG VALUE CODE [EXTRA] [NOTE]   CODE: g y r d
#    rw_grp SHEET TEXT       a heading (kind "group")
#    rw_fact NAME VALUE      one of the names in FACTS -> F_NAME
#    rw_chk LEVEL NAME TEXT  a finding of --check (levels of lib/check.sh)
#  Small readers, answer in V:
#    rw_rd FILE (its first line) · rw_when EPOCH · rw_dur SECONDS
#  The tool:
#    rw_apply                stdin: the lines -> Y_*, F_*, RC_*, CNT, LOADED
#    rw_list                 build_list
#    rw_check                ck_add for every finding
#    rw_plain · rw_json      the sheets as text · as js_table rows
# ============================================================================

if [[ -n ${_ROWS_LIB_LOADED:-} ]]; then return 0; fi
_ROWS_LIB_LOADED=1

FACTS=""
Y_SH=() Y_KIND=() Y_KEY=() Y_ARG=() Y_VAL=() Y_CODE=() Y_X=() Y_NOTE=()
RC_LV=() RC_NM=() RC_TX=()

rw_row() {
	local a o="" n=0
	for a in "$@"; do
		if [[ $a == *[[:cntrl:]]* ]]; then a=${a//[[:cntrl:]]/ }; fi
		[[ $a == *'|'* ]] && a=${a//|/!}
		if ((n)); then o+="|$a"; else o=$a; fi
		n=$((n + 1))
	done
	while ((n < 8)); do
		o+="|"
		n=$((n + 1))
	done
	printf 'Y|%s\n' "$o"
}
rw_grp() { rw_row "$1" group "$2" "" "" h; }
rw_fact() { printf 'F|%s|%s\n' "$1" "$2"; }
rw_chk() {
	local t=${3//[[:cntrl:]]/ }
	printf 'C|%s|%s|%s\n' "$1" "$2" "${t//|/!}"
}

rw_rd() { # "" when it cannot be read
	V=""
	[[ -r $1 ]] && { read -r V <"$1"; } 2>/dev/null
	return 0
}

rw_when() {
	V=$(date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null)
}

rw_dur() {
	local s=$1
	if ((s >= 86400)); then V="$((s / 86400))d $((s % 86400 / 3600))h"; elif ((s >= 3600)); then V="$((s / 3600))h $((s % 3600 / 60))m"; else V="$((s / 60))m"; fi
}

rw_apply() {
	local k a b c d e f g h
	Y_SH=() Y_KIND=() Y_KEY=() Y_ARG=() Y_VAL=() Y_CODE=() Y_X=() Y_NOTE=()
	RC_LV=() RC_NM=() RC_TX=()
	for k in $FACTS; do printf -v "F_$k" '%s' ""; done
	CNT=()
	for ((k = 0; k < SHEETS; k++)); do CNT[k]=0; done
	while IFS='|' read -r k a b c d e f g h; do
		case $k in
		F) [[ " $FACTS " == *" $a "* ]] && printf -v "F_$a" '%s' "$b" ;;
		C) RC_LV+=("$a") RC_NM+=("$b") RC_TX+=("$c") ;;
		Y)
			[[ $a == [0-9] ]] && ((a < SHEETS)) || continue
			Y_SH+=("$a") Y_KIND+=("$b") Y_KEY+=("$c") Y_ARG+=("$d") Y_VAL+=("$e") Y_CODE+=("$f") Y_X+=("$g") Y_NOTE+=("$h")
			[[ $b == group ]] || CNT[a]=$((CNT[a] + 1))
			;;
		esac
	done
	LOADED=1
	return 0
}

rw_list() {
	local i nocase=0 open=0
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NHEAD=0 HEAD_AT=-1
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == "$SHEET" ]] || continue
		if [[ ${Y_KIND[$i]} == group ]]; then
			((open)) && add_head_end
			add_head "${Y_KEY[$i]}"
			open=1
			continue
		fi
		add_row "$i" "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_CODE[$i]}" "" "${Y_KEY[$i]} ${Y_VAL[$i]} ${Y_NOTE[$i]}"
	done
	((open)) && add_head_end
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	((SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	((COUNT)) || OFF=0
	return 0
}

rw_check() {
	local i
	for ((i = 0; i < ${#RC_LV[@]}; i++)); do ck_add "${RC_LV[$i]}" "${RC_NM[$i]}" "${RC_TX[$i]}"; done
}

rw_plain() {
	local i s
	for ((s = 0; s < SHEETS; s++)); do
		printf '\n  %s\n' "${SHEET_FULL[$s]}"
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$s" ]] || continue
			if [[ ${Y_KIND[$i]} == group ]]; then printf '  -- %s\n' "${Y_KEY[$i]}"; else printf '  %-36s %-28s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}"; fi
		done
	done
}

rw_json() {
	local i s
	for ((s = 0; s < SHEETS; s++)); do
		js_table "$(printf '%s' "${SHEET_FULL[$s]}" | tr '[:upper:]' '[:lower:]')"
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == "$s" && ${Y_KIND[$i]} != group ]] && js_row name "${Y_KEY[$i]}" value "${Y_VAL[$i]}" note "${Y_NOTE[$i]}"
		done
	done
}
