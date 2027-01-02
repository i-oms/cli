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
#    fl_ssh CONFIG  after fl_load: adds the machines that only a "# tags:" comment
#                      above their Host line in ~/.ssh/config describes (the ssh
#                      tool writes it; needs lib/sshkeys.sh). FL_SRC is "ssh" for
#                      them and "" for those of hosts.conf, which wins: the tags the
#                      config has for one of its machines only go to FL_STAG.
#    fl_name_ok N   0 when N can be a name
#    fl_tag TAG     -> FL_HIT, the names with that tag; 1 when there is none.
#                      "all" = every name of hosts.conf, and no other
#
#  Bash 3.2-safe; fork-free.
# ============================================================================

if [[ -n ${_FLEET_LIB_LOADED:-} ]]; then return 0; fi
_FLEET_LIB_LOADED=1

FL_NAME=() FL_TAGS=() FL_NOTE=() FL_SRC=() FL_STAG=() FL_HIT=() FL_BAD=0

fl_name_ok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; }

fl_load() { # file
	local line n t x seen=" "
	FL_NAME=() FL_TAGS=() FL_NOTE=() FL_SRC=() FL_STAG=() FL_BAD=0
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
		FL_NAME+=("$n") FL_TAGS+=("${t[*]:-}") FL_NOTE+=("${x:-}") FL_SRC+=("") FL_STAG+=("")
	done <"$1"
	return 0
}

fl_ssh() { # ssh config
	local e n w t i at
	sk_hosts "$1"
	for e in ${SK_TAGGED[@]+"${SK_TAGGED[@]}"}; do
		n="" at=-1
		for w in ${e%|*}; do # one Host line = one machine, whatever names it has
			fl_name_ok "$w" || continue
			for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
				[[ ${FL_NAME[$i]} == "$w" ]] && ((at < 0 || i < at)) && at=$i
			done
			# A name on the list of production machines is the one to use: with
			# another one the question for it would not come.
			if [[ -z $n ]]; then
				n=$w
			elif declare -F prod_set >/dev/null; then
				TOOLBOX_REMOTE=$n HOSTNAME="" prod_set
				((PROD_ON)) || { TOOLBOX_REMOTE=$w HOSTNAME="" prod_set && ((PROD_ON)) && n=$w; }
				prod_set
			fi
		done
		[[ -n $n ]] || continue
		if ((at < 0)); then
			FL_NAME+=("$n") FL_TAGS+=("") FL_NOTE+=("") FL_SRC+=(ssh) FL_STAG+=("")
			at=$((${#FL_NAME[@]} - 1))
		fi
		t=${FL_STAG[$at]}
		for w in ${e##*|}; do [[ " $t " == *" $w "* ]] || t+="${t:+ }$w"; done
		FL_STAG[at]=$t
		[[ -z ${FL_SRC[$at]} ]] || FL_TAGS[at]=$t
	done
	return 0
}

fl_tag() { # tag
	local i
	FL_HIT=()
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		if [[ $1 == all ]]; then [[ -z ${FL_SRC[$i]} ]]; else [[ " ${FL_TAGS[$i]} " == *" $1 "* ]]; fi &&
			FL_HIT+=("${FL_NAME[$i]}")
	done
	((${#FL_HIT[@]}))
}
