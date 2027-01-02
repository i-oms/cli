#!/usr/bin/env bash
# ============================================================================
#  tools/runners/clean.sh — work folders: what is in them, cleaning them while
#  no job runs, and the disk guard (AGENTS.md §5u "Cleaning"). Sourced by
#  run.sh, never run.
#
#  A runner can take a job at any moment and there is no way to pause it. So a
#  folder is first renamed away (one step, no copy), then the process list is
#  read again: when a job started meanwhile the folder goes back to its name.
#  Only then something is deleted.
# ============================================================================

WK_TRASH=.toolbox-clean # the start of the name of a folder set aside for deletion

wk_kind() { # work-dir name -> WKK: cache actions temp left checkout other
	local LC_ALL=C
	WKK=other
	# A link is never ours, and a name with control characters is never touched.
	[[ -d $1/$2 && ! -L $1/$2 && $2 != *[[:cntrl:]\|]* ]] || return 0
	case $2 in
	_tool) WKK=cache ;;
	_actions) WKK=actions ;;
	_temp) WKK=temp ;;
	"$WK_TRASH".*) WKK=left ;;
	*) # the runner checks a repository out into REPO/REPO
		[[ -d $1/$2/$2 && ! -L $1/$2/$2 ]] && WKK=checkout ;;
	esac
	return 0
}

wk_word() { # kind -> WKW, for people
	case $1 in
	cache) WKW="tool cache" ;;
	actions) WKW="downloaded actions" ;;
	temp) WKW="temporary files" ;;
	left) WKW="left from an earlier clean" ;;
	checkout) WKW="checkout" ;;
	*) WKW="not the runner's own, kept" ;;
	esac
}

wk_df_line() { # a df -kP line -> WD_PCT WD_FREE WD_MNT; 1 when it is none
	# From the right: a device name may hold spaces.
	local re='[[:space:]]([0-9]+)[[:space:]]+([0-9]+)%[[:space:]]+(/.*)$'
	WD_PCT="" WD_FREE="" WD_MNT=""
	[[ ${1%$'\r'} =~ $re ]] || return 1
	WD_FREE=${BASH_REMATCH[1]} WD_PCT=${BASH_REMATCH[2]} WD_MNT=${BASH_REMATCH[3]}
}

wk_df() { # dir -> WD_PCT WD_FREE WD_MNT of its volume; 1 when unknown
	local l
	while IFS= read -r l; do wk_df_line "$l" && return 0; done <<EOT
$(LC_ALL=C df -kP "$1" 2>/dev/null)
EOT
	return 1
}

wk_plan() { # work-dir : what is in it -> PL_N PL_K PL_KB (KB, by size), PL_KEEP (names that stay)
	local p n kb l i j t
	local -a a=()
	PL_N=() PL_K=() PL_KB=() PL_KEEP=()
	for p in "$1"/* "$1"/.[!.]*; do
		[[ -e $p || -L $p ]] || continue
		n=${p##*/}
		wk_kind "$1" "$n"
		if [[ $WKK == other ]]; then
			[[ $n == _PipelineMapping || $n == _update* ]] || PL_KEEP+=("$n")
			continue
		fi
		PL_N+=("$n") PL_K+=("$WKK") PL_KB+=(0)
		a+=("$p")
	done
	((${#a[@]})) || return 0
	while IFS=$'\t' read -r kb l; do
		for ((i = 0; i < ${#PL_N[@]}; i++)); do
			[[ $l == "$1/${PL_N[$i]}" && $kb =~ ^[0-9]+$ ]] && PL_KB[i]=$kb
		done
	done <<EOT
$(LC_ALL=C du -sk -- "${a[@]}" 2>/dev/null)
EOT
	for ((i = 1; i < ${#PL_N[@]}; i++)); do
		for ((j = i; j > 0 && PL_KB[j] > PL_KB[j - 1]; j--)); do
			t=${PL_N[$j]} PL_N[j]=${PL_N[$((j - 1))]} PL_N[j-1]=$t
			t=${PL_K[$j]} PL_K[j]=${PL_K[$((j - 1))]} PL_K[j-1]=$t
			t=${PL_KB[$j]} PL_KB[j]=${PL_KB[$((j - 1))]} PL_KB[j-1]=$t
		done
	done
	return 0
}

# wk_mounted, wk_busy, wk_run and wk_rest_in also run in another account's own
# bash (declare -f, see wk_do): they use nothing but their arguments.
wk_mounted() { # dir : 0 when something is mounted below it (or nobody can tell)
	local l m n=0
	if [[ -r /proc/self/mountinfo ]]; then
		while read -r _ _ _ _ l _; do
			n=1
			printf -v m '%b' "$l" # a blank in the path is written \040
			[[ $m == "$1"/* ]] && return 0
		done </proc/self/mountinfo
	else
		while IFS= read -r l; do
			n=1
			[[ $l == *" on $1/"* ]] && return 0
		done <<EOT
$(mount 2>/dev/null)
EOT
	fi
	((! n))
}

wk_busy() { # runner-dir windows(0/1) : 0 no job runs, 1 one does, 2 cannot tell
	local l out rc=0 re='^(.*)/bin[^/]*/Runner\.Worker(\.exe)?([[:space:]]|$)'
	if (($2)); then
		out=$(powershell.exe -NoProfile -NonInteractive -Command \
			"Get-CimInstance Win32_Process -Filter \"Name = 'Runner.Worker.exe'\" -ErrorAction Stop | ForEach-Object { 'P ' + \$_.ExecutablePath }; 'END'" </dev/null 2>/dev/null)
		[[ $out == *END* ]] || return 2
	else
		# hidepid: other accounts' processes are not shown, a job might be one.
		[[ ! -d /proc/self || -r /proc/1/stat ]] || return 2
		out=$(ps -ww -eo args= 2>/dev/null) || out=$(ps -eo args= 2>/dev/null) || out=$(ps -o args 2>/dev/null) || return 2
		[[ -n $out ]] || return 2
	fi
	while IFS= read -r l; do
		l=${l%$'\r'}
		if (($2)); then
			[[ $l == P\ * ]] || continue
			l=${l#P }
			l=${l//\\//}
			[[ -n $l ]] || rc=2 # another account's: no path for us
		fi
		[[ $l =~ $re ]] || continue
		[[ ${BASH_REMATCH[1]} -ef $1 ]] && return 1
		[[ -d ${BASH_REMATCH[1]} ]] || rc=2 # a container's, or not for us to see
	done <<<"$out"
	return "$rc"
}

wk_run() { # runner-dir work-dir windows(0/1) trash-name entry... : 0 all gone, 3 nothing touched, 4 something stayed
	local d=$1 w=$2 win=$3 t=$4.$$ e rc=0 i
	local -a in=()
	shift 4
	[[ -z ${GATE:-} ]] || return 3
	CDPATH='' cd -P -- "$w" 2>/dev/null && [[ $PWD == "$w" ]] || {
		printf 'not cleaned: %s cannot be entered, or is a link now\n' "$w"
		return 3
	}
	if wk_mounted "$w"; then
		printf 'not cleaned: something is mounted below %s\n' "$w"
		return 3
	fi
	wk_busy "$d" "$win" || rc=$?
	if ((rc)); then
		if ((rc == 1)); then printf 'not cleaned: a job is running\n'; else printf 'not cleaned: cannot tell whether a job is running\n'; fi
		return 3
	fi
	(umask 077 && mkdir -- "$t") || return 3
	for e in "$@"; do
		[[ $e != */* && -d ./$e && ! -L ./$e ]] || continue
		if mv -- "./$e" "./$t/" 2>/dev/null; then in+=("$e"); else
			printf 'kept: %s cannot be moved (in use, or another account'"'"'s)\n' "$e"
			rc=4
		fi
	done
	if ! wk_busy "$d" "$win"; then
		for e in ${in[@]+"${in[@]}"}; do
			[[ -e ./$e || -L ./$e ]] || mv -- "./$t/$e" "./$e"
		done
		rmdir -- "./$t" 2>/dev/null
		printf 'not cleaned: a job started meanwhile; the folders are back in place\n'
		return 3
	fi
	# Go's module cache is read-only folders: rm needs them writable.
	find "./$t" -type d ! -perm -200 -exec chmod u+rwx {} + 2>/dev/null
	rm -rf -- "./$t" 2>/dev/null
	for ((i = 0; i < ${#in[@]}; i++)); do
		if [[ -e ./$t/${in[$i]} ]]; then
			printf 'not all of %s could be removed\n' "${in[$i]}"
			rc=4
		else printf 'removed %s\n' "${in[$i]}"; fi
	done
	[[ ! -d ./$t ]] || rc=4
	return "$rc"
}

wk_rest_in() { # work-dir trash-name : as root, only what wk_run set aside
	CDPATH='' cd -P -- "$1" 2>/dev/null && [[ $PWD == "$1" ]] || return 3
	if wk_mounted "$1"; then return 3; fi
	[[ -z ${GATE:-} ]] || return 3
	# After cd and by relative name: a folder swapped for a link leads nowhere.
	rm -rf -- "./$2".*
}

wk_rest() { # work-dir : files a job's containers left as root
	gate "remove what is left in $1" || return 1
	as_root bash -c "$(declare -f wk_mounted wk_rest_in); wk_rest_in \"\$@\"" bash "$1" "$WK_TRASH"
}

wk_left() { # work-dir : 0 when something set aside is still there
	local p
	for p in "$1/$WK_TRASH".*; do [[ -d $p ]] && return 0; done
	return 1
}

wk_do() { # runner-dir work-dir entry... : wk_run as the account the runner belongs to
	local d=$1 w=$2 win=0 src
	shift 2
	gate "remove $* from $w" || return 1
	rn_win && win=1
	if ! rn_foreign "$d"; then
		(wk_run "$d" "$w" "$win" "$WK_TRASH" "$@")
		return
	fi
	# What is in there was written by jobs: never root, always their account.
	rn_folder_user "$d"
	if [[ $RN_OS != linux || -z $FO || $FO == root ]]; then
		printf 'not cleaned: start the tool as the account that owns %s\n' "$d"
		return 3
	fi
	src="$(declare -f wk_mounted wk_busy wk_run); wk_run \"\$@\""
	if ((${EUID:-1} == 0)); then
		rn_as "$FO" bash -c "$src" bash "$d" "$w" 0 "$WK_TRASH" "$@"
	else
		as_root setsid -w runuser -u "$FO" -- bash -c "$src" bash "$d" "$w" 0 "$WK_TRASH" "$@"
	fi
}

wk_guard() { # runner-dir work-dir -> 0 when it may be cleaned (WP, its real path); GW says why not
	local d w o i x
	guard_dir "$2" || return 1
	phys_dir "$1" || return 1
	d=$PH
	phys_dir "$2" || return 1
	w=$PH
	rn_dirs
	for ((i = 0; i < ${#RN_DIRS[@]}; i++)); do
		phys_dir "${RN_DIRS[$i]}" || continue
		o=$PH
		if [[ $o == "$w" || $o == "$w"/* ]]; then
			GW="a runner lives in it"
			return 1
		fi
		[[ $o == "$d" ]] && continue
		if [[ $w == "$o"/* ]]; then
			GW="it is part of another runner"
			return 1
		fi
		rn_read_runner "$o" || continue
		x=${RJ_WORK:-_work}
		case $x in /* | [A-Za-z]:*) ;; *) x=$o/$x ;; esac
		phys_dir "$x" || continue
		if [[ $PH == "$w" || $PH == "$w"/* || $w == "$PH"/* ]]; then
			GW="another runner uses it too: ${o##*/}"
			return 1
		fi
	done
	WP=$w
	return 0
}

wk_show() { # the plan as lines
	local i
	for ((i = 0; i < ${#PL_N[@]}; i++)); do
		wk_word "${PL_K[$i]}"
		kb_human "${PL_KB[$i]}"
		printf '  %8s  %-28s %s\n' "$KBH" "$WKW" "${PL_N[$i]}"
	done
	for ((i = 0; i < ${#PL_KEEP[@]}; i++)); do
		wk_word other
		printf '  %8s  %-28s %s\n' "" "$WKW" "${PL_KEEP[$i]//[[:cntrl:]]/?}"
	done
}

do_clean() { # c : remove checkouts, actions, temporary files and, asked apart, the tool cache
	local i w d n kb=0 ckb=0 have=0 rc=0 t
	local -a go=()
	sel_runner || return
	i=$RI
	configured "$i" || return
	if ((${U_BUSY[$i]:-0})); then
		toast "${U_NAME[$i]} is running a job — clean it when the job is done" "$YE"
		return
	fi
	work_dir "$i"
	d=${U_DIR[$i]}
	if [[ ! -d $WD ]]; then
		toast "${U_NAME[$i]} has no work folder yet" "$YE"
		return
	fi
	if ! wk_guard "$d" "$WD"; then
		toast "not cleaned: $GW" "$RE"
		return
	fi
	w=$WP
	term_open "Clean — ${U_NAME[$i]}"
	((ACT_ON)) && act_status "measuring ${w}…"
	wk_plan "$w"
	printf '  work folder : %s\n' "$w"
	if wk_df "$w"; then
		kb_human "$WD_FREE"
		printf '  volume      : %s%% used, %s free\n' "$WD_PCT" "$KBH"
	fi
	printf '\n'
	if ((${#PL_N[@]} == 0)); then
		cli_done 0
		printf '  Nothing to remove.\n'
		term_close "${U_NAME[$i]}: nothing to remove" "$GR"
		return
	fi
	wk_show | act_list
	printf '\n  The next jobs check out and download what they need again.\n'
	[[ ${U_STATE[$i]} == running ]] && printf '  The runner keeps running. Should a job start now, nothing is removed.\n'
	printf '\n'
	for ((n = 0; n < ${#PL_N[@]}; n++)); do
		if [[ ${PL_K[$n]} == cache ]]; then ckb=${PL_KB[$n]} have=1; else go+=("${PL_N[$n]}") kb=$((kb + PL_KB[n])); fi
	done
	kb_human "$ckb"
	t=$KBH
	kb_human "$kb"
	if ((${#go[@]})); then
		if ! confirm_yes "  Remove $KBH, all but the tool cache? [y/N] "; then
			printf '  cancelled — nothing changed.\n'
			term_close "cancelled"
			return
		fi
		((have)) && confirm_extra "  The tool cache ($t) too? [y/N] " && go+=(_tool)
	elif confirm_yes "  Remove the tool cache ($t)? [y/N] "; then
		go=(_tool)
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	run_shown wk_do "$d" "$w" "${go[@]}" || rc=$?
	if ((rc == 4)) && wk_left "$w" && { needs_sudo || ((${EUID:-1} == 0)); }; then
		printf '\n  What is left belongs to another account (containers write as root).\n\n'
		if confirm_extra "  Remove that as root? [y/N] "; then
			run_shown wk_rest "$w" && rc=0
		fi
	fi
	case $rc in
	0) term_close "${U_NAME[$i]}: work folder cleaned" "$GR" ;;
	4) term_close "${U_NAME[$i]}: some of it could not be removed" "$YE" ;;
	*) term_close "${U_NAME[$i]}: nothing was removed" "$RE" ;;
	esac
}

# --- The disk guard --------------------------------------------------------------
# state/clean.conf: percent|N  every|30m,1h or 1d  toolcache|0,1  runner|DIR|WORK…
# The scheduler starts `run.sh --clean-idle`. Nobody watches that run, so it
# follows the file only while it is, byte for byte, the one that was confirmed
# (state/clean.ok): a runner that is not in it is never touched.
RN_STATE=${RUNNERS_STATE:-${SCRIPT_DIR}/state}
GD_CONF=$RN_STATE/clean.conf
GD_TAG=cli-toolbox-runners-clean
GD_SEEN=0 GD_ST="" GD_SC="" GD_AGE="" GD_CODE="" GD_TEXT="" # gd_job's answer
GD_PCT="" GD_EVERY="" GD_CACHE=0 GD_DIR=() GD_WORK=()

gd_load() { # -> GD_*; 1 when there is no usable file
	local k a b
	GD_PCT="" GD_EVERY="" GD_CACHE=0 GD_DIR=() GD_WORK=()
	[[ -r $GD_CONF ]] || return 1
	while IFS='|' read -r k a b; do
		b=${b%$'\r'} a=${a%$'\r'}
		case $k in
		percent) [[ $a =~ ^[5-9][0-9]$ ]] && GD_PCT=$a ;;
		every) case $a in 30m | 1h | 1d) GD_EVERY=$a ;; esac ;;
		toolcache) [[ $a == 1 ]] && GD_CACHE=1 ;;
		runner) [[ $a == /* && $b == /* ]] && GD_DIR+=("$a") GD_WORK+=("$b") ;;
		esac
	done <"$GD_CONF"
	[[ -n $GD_PCT && -n $GD_EVERY ]] && ((${#GD_DIR[@]}))
}

gd_job() { # K|state (off ok changed bad)|schedule (on off na)|percent|every|age of the last run (s)|code|text
	local st=off at="" c="" t="" age=""
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_SC_LIB_LOADED:-} ]] || return 0
	if [[ -e $GD_CONF ]]; then
		st=bad
		if gd_load; then
			st=changed
			ut_trust_ok "$GD_CONF" "$RN_STATE/clean.ok" && st=ok
		fi
	fi
	SC_ST=off
	[[ $st == off ]] || sc_state "$GD_TAG"
	[[ -r $RN_STATE/clean.last ]] && IFS='|' read -r at c t <"$RN_STATE/clean.last"
	ut_now
	[[ $at =~ ^[0-9]+$ ]] && age=$((UT_AT - at))
	printf 'K|%s|%s|%s|%s|%s|%s|%s\n' "$st" "$SC_ST" "$GD_PCT" "$GD_EVERY" "$age" "$c" "$t"
}

gd_apply() { # K|… without the tag
	IFS='|' read -r GD_ST GD_SC GD_PCT GD_EVERY GD_AGE GD_CODE GD_TEXT <<<"$1"
	GD_SEEN=1
}

gd_late() { # 0 when the last run is older than its schedule allows
	local m=7200
	[[ $GD_EVERY == 1h ]] && m=14400
	[[ $GD_EVERY == 1d ]] && m=180000
	[[ -n $GD_AGE ]] && ((GD_AGE > m))
}

gd_note() { # code text : how the run went
	[[ -z $GATE ]] || return 0
	ut_now
	printf '%s|%s|%s\n' "$UT_AT" "$1" "${2//[|[:cntrl:]]/ }" >"$RN_STATE/clean.last"
}

gd_word() { # every -> GW_W
	case $1 in 30m) GW_W="every 30 minutes" ;; 1h) GW_W="every hour" ;; *) GW_W="every day at 03:30" ;; esac
}

gd_one() { # index : clean that runner until its volume is under the limit -> GO_N GO_KB, GO_T (why not)
	local d=${GD_DIR[$1]} w=${GD_WORK[$1]} k n rc out pass now x
	GO_N=0 GO_KB=0 GO_T=""
	if ! rn_read_runner "$d"; then
		GO_T="no longer a registered runner"
		return 1
	fi
	x=${RJ_WORK:-_work}
	case $x in /* | [A-Za-z]:*) ;; *) x=$d/$x ;; esac
	[[ -d $x ]] || return 0 # no job yet
	if ! wk_guard "$d" "$x"; then
		GO_T=$GW
		return 1
	fi
	if [[ $WP != "$w" ]]; then
		GO_T="its work folder is another one now"
		return 1
	fi
	if ! wk_df "$w"; then
		GO_T="its volume cannot be read"
		return 1
	fi
	((WD_PCT >= GD_PCT)) && [[ -z $GATE ]] || return 0
	wk_plan "$w"
	for pass in 0 1; do
		((pass && ! GD_CACHE)) && break
		for ((k = 0; k < ${#PL_N[@]}; k++)); do
			n=${PL_N[$k]}
			if [[ ${PL_K[$k]} == cache ]]; then ((pass)) || continue; else ((pass)) && continue; fi
			rc=0
			out=$(wk_do "$d" "$w" "$n" 2>&1) || rc=$?
			if ((rc == 3)); then
				GO_T=${out##*$'\n'}
				return 0 # a job runs, mostly: the next run tries again
			fi
			if ((rc == 4)) && ((${EUID:-1} == 0)) && wk_left "$w"; then wk_rest "$w" >/dev/null 2>&1; fi
			if [[ -e $w/$n ]] || wk_left "$w"; then
				GO_T="not all of $n could be removed"
				wk_left "$w" && return 1
				continue
			fi
			GO_N=$((GO_N + 1)) GO_KB=$((GO_KB + PL_KB[k]))
			now_text now
			printf '%s|%s|%s|%s\n' "$now" "${PL_KB[$k]}" "${PL_K[$k]}" "$w/$n" >>"$RN_STATE/cleaned.log"
			wk_df "$w" && ((WD_PCT < GD_PCT)) && return 0
		done
	done
	return 0
}

clean_idle() { # --clean-idle, what the scheduler starts -> 0 done or nothing to do, 1 a runner was left out, 2 refused
	local i rc=0 n=0 kb=0 t="" why=""
	PATH=$PATH:/usr/sbin:/sbin # cron leaves them out
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'runners: --clean-idle needs lib/ from the toolbox\n' >&2
		return 2
	fi
	load_settings
	if ! gd_load; then
		printf 'runners: the disk guard is not set up (SETUP sheet)\n' >&2
		return 2
	fi
	if ! ut_trust_ok "$GD_CONF" "$RN_STATE/clean.ok"; then
		why="refused: ${GD_CONF##*/} changed since it was confirmed"
		[[ -n $GATE ]] || gd_note 2 "$why"
		printf 'runners: %s\n' "$why" >&2
		return 2
	fi
	if ! gate "clean idle runners whose volume is at $GD_PCT% or more"; then
		[[ $GATE == dry ]] && return 0
		return 2
	fi
	if ! UT_LOCK_AGE=86400 ut_lock "$RN_STATE/clean.lock"; then
		printf 'runners: another clean is running\n' >&2
		return 2
	fi
	trap 'ut_unlock "$RN_STATE/clean.lock"' EXIT
	trap 'exit 130' INT TERM HUP
	for ((i = 0; i < ${#GD_DIR[@]}; i++)); do
		gd_one "$i" || rc=1
		n=$((n + GO_N)) kb=$((kb + GO_KB))
		[[ -n $GO_T ]] && why+="${why:+; }${GD_DIR[$i]##*/}: $GO_T"
	done
	kb_human "$kb"
	t="removed $n folders, $KBH"
	((n)) || t="nothing removed"
	t+="${why:+ ($why)}"
	gd_note "$rc" "$t"
	((n)) && act_log "$rc" "runners: disk guard: $t"
	printf 'runners: %s\n' "$t"
	return "$rc"
}

gd_form_ok() { # form check
	[[ $pct =~ ^[5-9][0-9]$ ]] && return 0
	form_bad pct "50 to 99"
	return 1
}

gd_form_live() {
	FORM_NOTES=()
	form_note "Checkouts, downloaded actions and temporary files of idle runners go, the biggest first, until the volume is under the limit. A runner with a job is left alone."
}

do_guard() { # SETUP, disk guard : set it up, or switch it off
	local i k pct=85 every="30 minutes" cache=n body why
	local -a dirs=() works=()
	if [[ -z ${_SC_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		toast "the disk guard needs lib/ from the toolbox" "$YE"
		return
	fi
	sc_backend
	if [[ $SC_BE == none ]]; then
		toast "no scheduler here (no crontab, no schtasks)" "$YE"
		return
	fi
	if [[ -n ${RUNNERS_STATE:-}${RUNNERS_CONF:-} ]]; then
		toast "RUNNERS_STATE or RUNNERS_CONF is set: a scheduled run would not see it" "$YE"
		return
	fi
	term_open "Disk guard"
	gd_apply "$(k=$(gd_job) && printf '%s' "${k#K|}")"
	if [[ $GD_SC == on && $GD_ST == ok ]]; then
		gd_word "$GD_EVERY"
		printf '  on: %s, from %s%% used\n  last run: %s\n\n' "$GW_W" "$GD_PCT" "${GD_TEXT:-none yet}"
		if [[ -r $RN_STATE/cleaned.log ]]; then
			printf '  Removed lately:\n'
			tail -n 10 "$RN_STATE/cleaned.log" | while IFS='|' read -r k i _ why; do
				[[ $i =~ ^[0-9]+$ ]] || continue
				kb_human "$i"
				printf '    %s  %8s  %s\n' "$k" "$KBH" "${why//[[:cntrl:]]/?}"
			done
			printf '\n'
		fi
		if ! confirm_yes "  Switch it off? [y/N] "; then
			term_close "nothing changed"
		elif run_shown sc_remove "$GD_TAG"; then
			[[ -n $GATE ]] || rm -f -- "$GD_CONF" "$RN_STATE/clean.ok" "$RN_STATE/clean.last"
			term_close "the disk guard is off" "$GR"
		else
			term_close "the schedule could not be removed" "$RE"
		fi
		return
	fi
	printf '  Removes old job files of idle runners by itself when their disk fills up.\n\n'
	((ACT_ON)) && act_status "measuring the work folders…"
	for ((i = 0; i < ${#U_DIR[@]}; i++)); do
		case ${U_STATE[$i]} in running | stopped) ;; *) continue ;; esac
		work_dir "$i"
		why=""
		if [[ ! -d $WD ]]; then
			why="no work folder yet"
		elif ! wk_guard "${U_DIR[$i]}" "$WD"; then
			why=$GW
		elif [[ "${U_DIR[$i]}$WP" == *[\|[:cntrl:]]* ]]; then
			why="its path holds | or a control character"
		elif rn_foreign "${U_DIR[$i]}" && ! ((${EUID:-1} == 0)); then
			why="another account's: set the guard up as root"
		elif ! wk_df "$WP"; then
			why="its volume cannot be read"
		fi
		if [[ -n $why ]]; then
			printf '  %s-%s %-24s %s%s%s\n' "$YE" "$R" "${U_NAME[$i]//[[:cntrl:]]/?}" "$DI" "$why" "$R"
			continue
		fi
		kb_human "${U_WKB[$i]:--1}"
		printf '  %s✔%s %-24s %8s  on a volume %s%% used\n' "$GR" "$R" "${U_NAME[$i]//[[:cntrl:]]/?}" "$KBH" "$WD_PCT"
		dirs+=("${U_DIR[$i]}")
		works+=("$WP")
	done
	printf '\n'
	if ((${#dirs[@]} == 0)); then
		printf '  No runner here can be cleaned.\n'
		term_close "nothing to guard" "$YE"
		return
	fi
	if ! confirm_yes "  Let it remove such files without asking, in these ${#dirs[@]} runner(s)? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	form_new
	form_add pct "from % used" text "$pct" "nothing happens below that"
	form_add every "look every" pick "$every" "" "30 minutes|hour|day"
	form_add cache "tool caches too" yn n "last, and only when the rest was not enough"
	form_run Schedule gd_form_ok gd_form_live || {
		term_close "nothing changed"
		return
	}
	case $every in hour) every=1h when="17 * * * *" ;; day) every=1d when="30 3 * * *" ;; *) every=30m when="*/30 * * * *" ;; esac
	[[ $cache == y ]] && cache=1 || cache=0
	body="percent|$pct"$'\n'"every|$every"$'\n'"toolcache|$cache"
	for ((i = 0; i < ${#dirs[@]}; i++)); do body+=$'\n'"runner|${dirs[$i]}|${works[$i]}"; done
	gd_put "$when" "$body"
	if ((RC)); then term_close "not scheduled" "$RE"; else term_close "✔ the disk guard is on; runners --check tells when it stops" "$GR"; fi
}

gd_put() { # cron-expression file-content -> RC
	RC=1
	if ! gate "write $GD_CONF and schedule it ($1)"; then
		[[ $GATE == dry ]] && RC=0
		return
	fi
	[[ -d $RN_STATE ]] || (umask 077 && mkdir -p -- "$RN_STATE")
	if ! (umask 077 && printf '%s\n' "$2" >"$GD_CONF") 2>/dev/null || ! (umask 077 && ut_trust_save "$GD_CONF" "$RN_STATE/clean.ok"); then
		printf '  cannot write %s\n' "$RN_STATE"
		return
	fi
	rm -f -- "$RN_STATE/clean.last"
	if [[ $SC_BE == crontab ]]; then
		sc_cmd "$SCRIPT_DIR/run.sh" --clean-idle
		run_shown sc_cron_put "$GD_TAG" "$1" "$SC_CRON >/dev/null 2>&1"
	elif sc_win_sched "$1" && sc_win_tr "$RN_STATE/clean-task.sh" "written by the runners tool for its Task Scheduler entry" "$SCRIPT_DIR/run.sh" --clean-idle; then
		run_shown sc_win_put "$GD_TAG" "$SC_WIN" "${SC_WARGS[@]}"
	fi
	((RC)) && rm -f -- "$GD_CONF" "$RN_STATE/clean.ok"
	return 0
}
