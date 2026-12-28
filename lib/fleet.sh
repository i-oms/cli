#!/usr/bin/env bash
# ============================================================================
#  lib/fleet.sh — the list of machines (hosts.conf), shared by cli.sh and fleet
#
#  A data library (no UI): sourcing it only defines the functions below; it
#  never draws, asks or writes files, and it does not need lib/tui.sh.
#
#    fl_load FILE   -> FL_NAME / FL_TAGS / FL_NOTE from "name|tags|note" lines.
#                      A name is what ssh is given: a Host of ~/.ssh/config, so
#                      no user, port or key is stored here. Tags are words with
#                      spaces (or commas) between them. FL_BAD = lines that
#                      cannot be used; a name listed twice counts once.
#    fl_name_ok N   0 when N can be a name
#    fl_tag TAG     -> FL_HIT, the names with that tag ("all" = every name);
#                      1 when there is none
#
#  Bash 3.2-safe; fork-free.
# ============================================================================

if [[ -n ${_FLEET_LIB_LOADED:-} ]]; then return 0; fi
_FLEET_LIB_LOADED=1

FL_NAME=() FL_TAGS=() FL_NOTE=() FL_HIT=() FL_BAD=0

fl_name_ok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; }

fl_load() { # file
	local line n t x seen=" "
	FL_NAME=() FL_TAGS=() FL_NOTE=() FL_BAD=0
	[[ -r $1 ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue
		IFS='|' read -r n t x <<<"${line//[[:cntrl:]]/ }"
		IFS=$' \t' read -r n <<<"$n" # the ends only: "my host" is no name
		if ! fl_name_ok "$n" || [[ $seen == *" $n "* ]]; then
			FL_BAD=$((FL_BAD + 1))
			continue
		fi
		seen+="$n "
		IFS=$' \t,' read -r -a t <<<"$t" # one space between the tags
		FL_NAME+=("$n") FL_TAGS+=("${t[*]:-}") FL_NOTE+=("${x:-}")
	done <"$1"
	return 0
}

fl_tag() { # tag
	local i
	FL_HIT=()
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		[[ $1 == all || " ${FL_TAGS[$i]} " == *" $1 "* ]] && FL_HIT+=("${FL_NAME[$i]}")
	done
	((${#FL_HIT[@]}))
}
