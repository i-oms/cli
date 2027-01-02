#!/usr/bin/env bash
# ============================================================================
#  tools/runners/upgrade.sh — the manual upgrade and just-in-time runners
#  (AGENTS.md §5u "Upgrade", "Just in time"). Sourced by run.sh, never run.
#
#  A package holds the program only: bin, externals and the scripts beside
#  them. The registration (.runner, .credentials*), .env, _diag and _work are
#  not in it, so an upgrade puts the old program aside, moves the new one in,
#  asks it for its version, and puts the old one back when it does not answer.
# ============================================================================

UP_NEW=.toolbox-new # a package unpacked beside the runner
UP_OLD=.toolbox-old # the program it replaces, until the new one answered

# --- Upgrade ------------------------------------------------------------------
up_swap() { # runner-dir new old version listener : 0 done, 3 nothing changed, 4 the old program could not be put back
	local d=$1 s=$2 o=$3 v=$4 f n got="" ok=1
	local -a in=()
	[[ -z ${GATE:-} ]] || return 3
	CDPATH='' cd -P -- "$d" 2>/dev/null || return 3
	[[ -f ./$s/$5 && -d ./$s/externals ]] || {
		rm -rf -- "./$s"
		printf 'not upgraded: the package is not complete\n'
		return 3
	}
	mkdir -- "./$o" || return 3
	for f in "./$s"/*; do
		n=${f##*/}
		if [[ -e ./$n || -L ./$n ]]; then mv -- "./$n" "./$o/$n" || { ok=0 && break; }; fi
		in+=("$n")
		mv -- "$f" "./$n" || { ok=0 && break; }
	done
	# A service starts this copy, which names the node version in externals.
	if ((ok)) && [[ -f ./runsvc.sh && -f ./bin/runsvc.sh ]]; then
		if mv -- ./runsvc.sh "./$o/runsvc.sh"; then
			in+=(runsvc.sh)
			cp -- ./bin/runsvc.sh ./runsvc.sh && chmod 755 ./runsvc.sh || ok=0
		else ok=0; fi
	fi
	if ((ok)); then
		got=$("./$5" --version 2>/dev/null </dev/null)
		got=${got%$'\r'}
		[[ $got == "$v" ]] || ok=0
	fi
	if ((ok)); then
		rm -rf -- "./$o" "./$s"
		# What the runner's own updates left: bin.2.330.0 beside a link called bin.
		for f in ./bin.[0-9]* ./externals.[0-9]*; do
			[[ -d $f && ! -L $f && ${f##*/} =~ ^(bin|externals)\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && rm -rf -- "$f"
		done
		printf 'version %s is in place\n' "$got"
		return 0
	fi
	for n in ${in[@]+"${in[@]}"}; do rm -rf -- "./$n"; done
	for f in "./$o"/*; do
		[[ -e $f || -L $f ]] || continue
		n=${f##*/}
		[[ ! -e ./$n && ! -L ./$n ]] && mv -- "$f" "./$n" || ok=4
	done
	rm -rf -- "./$s"
	if ((ok == 4)); then
		printf 'the old program could not be put back whole: it is in %s/%s\n' "$d" "$o"
		return 4
	fi
	rmdir -- "./$o" 2>/dev/null
	if [[ -n $got ]]; then got="the new program says version $got"; else got="the new program could not be put in place or does not start"; fi
	printf 'not upgraded: %s; the old version is back in place\n' "$got"
	return 3
}

up_unpack() { # runner-dir folder : the package into a new folder in there, as the account that owns it
	local d=$1 t rc
	if ! rn_foreign "$d"; then
		pkg_unpack "$d/$2"
		return
	fi
	# That account may not be able to read the cache, and root writes nothing into its folder.
	t=$(mktemp -d "${TMPDIR:-/tmp}/rn-up.XXXXXX") || return 1
	cp -- "$PKG" "$t/p.tar.gz" && as_root chown -R "$FO" "$t" &&
		rn_own "$FO" sh -c 'mkdir -- "$1" && tar -xzof "$2" -C "$1"' sh "$d/$2" "$t/p.tar.gz"
	rc=$?
	as_root rm -rf -- "$t"
	return "$rc"
}

up_drop() { # runner-dir folder : an unpacked package that is not used after all
	if rn_foreign "$1"; then rn_own "$FO" rm -rf -- "$1/$2"; else rm -rf -- "${1:?}/${2:?}"; fi
}

up_do() { # runner-dir version service pid "wrapper pids" running(0/1) : 0 done, 3 nothing changed, 4 broken, 5 done but not started
	local d=$1 v=$2 win=0 rc s=$UP_NEW.$$ o=$UP_OLD.$$
	gate "replace the runner program in $d with version $v" || return 1
	rn_win && win=1
	if rn_foreign "$d"; then
		rn_folder_user "$d"
		[[ $RN_OS == linux && -n $FO && $FO != root ]] || {
			printf 'not upgraded: start the tool as the account that owns %s\n' "$d"
			return 3
		}
	fi
	up_unpack "$d" "$s" || {
		up_drop "$d" "$s"
		printf 'not upgraded: the package could not be unpacked\n'
		return 3
	}
	# Read again: the last scan is older than the download.
	wk_busy "$d" "$win" || {
		if (($? == 1)); then printf 'not upgraded: a job started meanwhile\n'; else printf 'not upgraded: cannot tell whether a job is running\n'; fi
		up_drop "$d" "$s"
		return 3
	}
	if (($6)) && ! rn_ctl stop "$d" "$3" "$4" "$5"; then
		up_drop "$d" "$s"
		printf 'not upgraded: the runner did not stop\n'
		return 3
	fi
	if rn_foreign "$d"; then
		rn_own "$FO" bash -c "$(declare -f up_swap); up_swap \"\$@\"" bash "$d" "$s" "$o" "$v" "$LISTENER"
	else (up_swap "$d" "$s" "$o" "$v" "$LISTENER"); fi
	rc=$?
	((rc != 4 && $6)) || return "$rc"
	rn_ctl start "$d" "$3" "" "" && return "$rc"
	printf 'the runner could not be started again\n'
	((rc)) || rc=5
	return "$rc"
}

do_upgrade() { # U : the newest runner program in the same folder, the registration stays
	local i d n v info new sha rc=0 run=0
	sel_runner || return
	i=$RI d=${U_DIR[$RI]} n=${U_NAME[$RI]} v=${U_VER[$RI]}
	configured "$i" || return
	if ((${U_BUSY[$i]:-0})); then
		toast "$n is running a job — upgrade it when the job is done" "$YE"
		return
	fi
	if [[ -n ${U_SVC[$i]} ]]; then win_admin || return; fi
	guard_runner_dir "$d" || {
		toast "not upgraded: $GW" "$RE"
		return
	}
	[[ ${U_STATE[$i]} == running ]] && run=1
	term_open "Upgrade — $n"
	printf '  folder  : %s\n  version : %s\n' "$d" "${v:-unknown}"
	((ACT_ON)) && act_status "asking GitHub for the latest release…"
	if ! info=$(rn_latest "$PLAT") || ! IFS='|' read -r _ new sha <<<"$info" || [[ -z $new ]]; then
		printf '\n  GitHub gave no answer about the latest release.\n'
		cli_done 1
		term_close "$n: not upgraded" "$RE"
		return
	fi
	LATEST_VER=$new LATEST_SHA=$sha
	printf '  latest  : %s\n\n' "$new"
	if [[ $v == "$new" ]]; then
		cli_done 0
		printf '  It is the latest version already.\n'
		term_close "$n has the latest version" "$GR"
		return
	fi
	printf '  The program is replaced; registration, labels, .env, logs and work folder stay.\n'
	((run)) && printf '  The runner is stopped for that moment and started again.\n'
	[[ -z $v ]] && printf '  %sThe installed version does not answer; it cannot be put back if the new one fails.%s\n' "$YE" "$R"
	printf '\n'
	confirm_yes "  Upgrade to $new? [y/N] " || {
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	}
	printf '\n'
	[[ $GATE == dry ]] || pkg_get || {
		cli_done 1
		term_close "$n: no runner package, nothing changed" "$RE"
		return
	}
	printf '\n'
	run_shown up_do "$d" "$LATEST_VER" "${U_SVC[$i]}" "${U_PID[$i]}" "${U_WP[$i]}" "$run" || rc=$?
	case $rc in
	0) term_close "$n upgraded to $LATEST_VER" "$GR" ;;
	4) term_close "$n: the upgrade failed half way — see the output" "$RE" ;;
	5) term_close "$n upgraded, but not running: t starts it" "$YE" ;;
	*) term_close "$n: not upgraded" "$RE" ;;
	esac
}

# --- Just in time ---------------------------------------------------------------
# GitHub makes the registration and hands it over as one text; the runner takes it at its
# start, does one job at most, and GitHub drops it. The text holds the runner's key: it goes
# through the environment (as the tokens do), never argv, a file or the screen.
RN_JIT="" # that text, while a runner is started

jit_labels() { # extra labels "a,b" -> JL, a JSON array ; GitHub adds none by itself
	local os=Linux arch=X64 l
	case $RN_OS in macos) os=macOS ;; windows) os=Windows ;; esac
	case ${PLAT##*-} in arm64) arch=ARM64 ;; arm) arch=ARM ;; esac
	JL="\"self-hosted\",\"$os\",\"$arch\""
	local IFS=,
	for l in $1; do JL+=",\"$l\""; done # ok_labels let plain characters through only
	JL="[$JL]"
}

jit_group() { # name -> JG, the id of that runner group ; 1 when there is none
	local id nm _
	JG=1
	[[ -n $1 && $1 != Default ]] || return 0
	while IFS='|' read -r id nm _; do
		[[ $nm == "$1" && $id =~ ^[0-9]+$ ]] && JG=$id && return 0
	done <<<"$(hg_list "$SC_HOST" "$SC_API" 2>/dev/null)"
	return 1
}

jit_start() { # dir : start the runner with RN_JIT, and wait until it took it
	local n=0
	(
		export ACTIONS_RUNNER_INPUT_JITCONFIG=$RN_JIT
		rn_bg_start "$1"
	) || return 1
	while [[ ! -e $1/.runner ]] && ((n < 20)); do
		sleep 1
		n=$((n + 1))
	done
	[[ -e $1/.runner ]] && return 0
	printf 'the runner did not take its configuration: see _diag in %s\n' "$1"
	return 1
}

jit_apply() { # dir : W_NAME as a just-in-time runner -> 0 started ; WZ
	local d=$1 out err id="" re='"runner"[[:space:]]*:[[:space:]]*\{[[:space:]]*"id"[[:space:]]*:[[:space:]]*([0-9]+)'
	WZ="GitHub gave no configuration"
	rn_scope "$W_URL" || return 1
	jit_group "$W_GROUP" || {
		printf '  %sNo runner group is called %s.%s\n' "$RE" "$W_GROUP" "$R"
		return 1
	}
	jit_labels "$W_LABELS"
	gate "register $W_NAME on GitHub as a just-in-time runner" || return 1
	printf '  Asking GitHub for the configuration of %s… ' "$W_NAME"
	rn_tmp
	out=$(rn_api POST "$SC_HOST" "$SC_API/actions/runners/generate-jitconfig" \
		"{\"name\":\"$W_NAME\",\"runner_group_id\":$JG,\"labels\":$JL,\"work_folder\":\"_work\"}" 2>"$RT_DIR/e")
	IFS= read -r err <"$RT_DIR/e"
	rm -rf "$RT_DIR"
	if ! rn_jget "$out" encoded_jit_config || [[ -z $JV ]]; then
		printf '%sno%s\n  %s\n' "$RE" "$R" "${err//[[:cntrl:]]/?}"
		return 1
	fi
	RN_JIT=$JV JV=""
	[[ $out =~ $re ]] && id=${BASH_REMATCH[1]}
	out=""
	printf '%sok%s\n\n' "$GR" "$R"
	if run_shown jit_start "$d"; then
		RN_JIT=""
		WZ="$W_NAME started, it takes one job"
		return 0
	fi
	RN_JIT=""
	WZ="$W_NAME did not start"
	[[ -z $id ]] || rn_api DELETE "$SC_HOST" "$SC_API/actions/runners/$id" >/dev/null 2>&1 ||
		WZ+="; its registration stays on GitHub (sheet 02, d)"
	return 1
}
