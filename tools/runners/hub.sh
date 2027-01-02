#!/usr/bin/env bash
# ============================================================================
#  tools/runners/hub.sh — GitHub beyond one runner: the QUEUE sheet (which jobs
#  wait, and why) and labels / runner groups of several registrations at once
#  (AGENTS.md §5u "Queue", "Several registrations"). Sourced by run.sh, never run.
# ============================================================================

HQ_MAX=20 # repositories asked at most, and runs per repository

# --- The queue ---------------------------------------------------------------------
# GitHub has no list of waiting jobs for an organization: every repository is
# asked for its queued and running runs, then each run for its jobs. Repositories:
# the scopes that are one, those of the jobs these runners had, and the ten of an
# organization's scope that were pushed to last.
QJ_REPO=() QJ_NAME=() QJ_AGE=() QJ_LAB=() QJ_WF=() QJ_REF=() QJ_URL=() QJ_C=() QJ_ST=() QJ_WHY=()
QJ_ASKED="" QJ_HOSTED=0 QJ_MORE=0
QUEUE=idle # idle (never asked) | pending | loaded
WANT_QUEUE=0

hq_repos() { # -> HQ_U, the repository URLs known from the scopes and the jobs
	local i u x
	HQ_U=()
	for u in ${SCOPES[@]+"${SCOPES[@]}"}; do rn_scope "$u" && [[ $SC_KIND == repos ]] && HQ_U+=("$SC_URL"); done
	for ((i = 0; i < ${#J_U[@]}; i++)); do
		[[ ${J_REPO[i]-} == ?*/?* ]] || continue
		rn_scope "${J_SRV[i]:-https://github.com}/${J_REPO[i]}" || continue
		for x in ${HQ_U[@]+"${HQ_U[@]}"}; do [[ $x == "$SC_URL" ]] && continue 2; done
		HQ_U+=("$SC_URL")
	done
	return 0
}

hq_get() { # name host path : ask GitHub, flattened -> RT_DIR/name.f ; the reason in name.e
	rn_api GET "$2" "$3" >"$RT_DIR/$1.o" 2>"$RT_DIR/$1.e" &&
		LC_ALL=C awk "$UT_FLAT_AWK" "$RT_DIR/$1.o" >"$RT_DIR/$1.f" 2>/dev/null
}

hq_jobs() { # stdin: a run's flattened jobs -> created|name|workflow|branch|url|labels of those that are queued
	LC_ALL=C awk -F'\t' '
		function v(s) { gsub(/\|/, "!", s); if (s == "null") s = ""; return s }
		{
			n = split($1, a, ".")
			if (a[1] != "jobs") next
			k = a[2] + 0
			if (k + 1 > nj) nj = k + 1
			if (n == 3) f[k, a[3]] = $2
			else if (n == 4 && a[3] == "labels") lab[k] = lab[k] (lab[k] == "" ? "" : ",") v($2)
		}
		END {
			for (k = 0; k < nj; k++) if (f[k, "status"] == "queued")
				print v(f[k, "created_at"]) "|" v(f[k, "name"]) "|" v(f[k, "workflow_name"]) "|" v(f[k, "head_branch"]) "|" v(f[k, "html_url"]) "|" lab[k]
		}'
}

hq_why() { # repo-url labels -> HQ_C HQ_ST HQ_W : can one of the listed runners (G_*) take it?
	local u=$1 l=$2 own k x y s idle=0 busy=0 off=0 seen=0 nc=0 miss="" have org=0
	local -a want=()
	rn_scope "$u"
	own=https://$SC_HOST/${SC_API#repos/}
	own=${own%/*}
	IFS=, read -ra want <<<"$l"
	if ((${#want[@]} == 0)); then
		HQ_C=d HQ_ST="by group" HQ_W="It names a runner group and no label; GitHub does not say which one."
		return
	fi
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	for ((k = 0; k < ${#G_KIND[@]}; k++)); do
		s=${G_SCOPE[$k]}
		[[ $s == "$u" || $s == "$own" || $s == */enterprises/* ]] || continue
		[[ ${G_KIND[$k]} == err ]] && continue
		[[ $s == "$u" ]] || org=1
		[[ ${G_KIND[$k]} == runner ]] || continue
		seen=$((seen + 1))
		for x in "${want[@]}"; do [[ ,${G_LABELS[$k]}, == *",$x,"* ]] || continue 2; done
		if [[ ${G_ST[$k]} != online ]]; then
			off=$((off + 1)) y=${G_NAME[$k]}
		elif [[ ${G_BUSY[$k]} == true ]]; then
			busy=$((busy + 1))
		else idle=$((idle + 1)); fi
	done
	if ((idle)); then
		HQ_C=g HQ_ST="can start" HQ_W="$idle idle runner(s) have these labels. When it still waits, their group does not admit this repository."
	elif ((busy)); then
		HQ_C=y HQ_ST="all busy" HQ_W="$busy runner(s) have these labels, every one with a job."
	elif ((off)); then
		HQ_C=r HQ_ST=offline HQ_W="Only offline runners have these labels: $y$( ((off > 1)) && printf ' and %s more' $((off - 1)))."
	else
		for x in "${want[@]}"; do
			have=0
			for ((k = 0; k < ${#G_KIND[@]}; k++)); do
				s=${G_SCOPE[$k]}
				[[ ${G_KIND[$k]} == runner && ${G_ST[$k]} == online ]] || continue
				[[ $s == "$u" || $s == "$own" || $s == */enterprises/* ]] || continue
				[[ ,${G_LABELS[$k]}, == *",$x,"* ]] && have=1 && break
			done
			((have)) || miss+="${miss:+, }$x"
		done
		HQ_C=r HQ_ST="no runner"
		if [[ -n $miss ]]; then HQ_W="No online runner has: $miss."; else HQ_W="Each label exists, but no single runner has all of them."; fi
		if ((! org)); then
			HQ_C=y HQ_ST="not seen"
			HQ_W+=" The runners of ${own##*/} are not in the list, one of them may fit: add it under Watched scopes."
		fi
	fi
	((nc)) && shopt -u nocasematch
	return 0
}

hq_runs() { # repo-index query : its runs of that status, and their jobs -> RT_DIR/j<index>.*
	local i=$1 k id=0 n=0
	rn_scope "${HQ_U[$i]}"
	hq_get "r$i.$2" "$SC_HOST" "$SC_API/actions/runs?status=$2&per_page=$HQ_MAX" || return 1
	while IFS=$'\t' read -r k id; do
		[[ $k == workflow_runs.*.id && ${k//[!.]/} == .. && $id =~ ^[0-9]+$ ]] || continue
		hq_get "q$i.$2.$n" "$SC_HOST" "$SC_API/actions/runs/$id/jobs?filter=latest&per_page=100" &
		n=$((n + 1))
		((n % 5)) || wait
	done <"$RT_DIR/r$i.$2.f"
	wait
}

rn_queue() { # M|repositories asked|GitHub-hosted jobs left out|1 = more runs than were read ; X|repo|why ; Q|repo|name|seconds|labels|workflow|branch|url|code|state|why
	local i u f t nm wf ref url lab x hosted=0 more=0 re='^(ubuntu|windows|macos)-'
	rn_tmp
	hq_repos
	for u in ${SCOPES[@]+"${SCOPES[@]}"}; do
		rn_scope "$u" && [[ $SC_KIND == orgs ]] || continue
		hq_get org "$SC_HOST" "$SC_API/repos?sort=pushed&direction=desc&per_page=10" || continue
		while IFS=$'\t' read -r f nm; do
			[[ $f == *.full_name && $f != *.*.* ]] && rn_scope "https://$SC_HOST/$nm" || continue
			for t in ${HQ_U[@]+"${HQ_U[@]}"}; do [[ $t == "$SC_URL" ]] && continue 2; done
			HQ_U+=("$SC_URL")
		done <"$RT_DIR/org.f"
	done
	((${#HQ_U[@]} > HQ_MAX)) && HQ_U=("${HQ_U[@]:0:HQ_MAX}") more=1
	prog_total "${#HQ_U[@]}"
	for ((i = 0; i < ${#HQ_U[@]}; i++)); do
		hq_runs "$i" queued &
		hq_runs "$i" in_progress &
		rn_scope "${HQ_U[$i]}"
		for u in ${SCOPES[@]+"${SCOPES[@]}"}; do [[ $u == "$SC_URL" ]] && SC_API="" && break; done
		# Runners of a repository that is no scope here: the reason a job waits may be there.
		[[ -n $SC_API ]] && hq_get "g$i" "$SC_HOST" "$SC_API/actions/runners?per_page=100" &
		((i % 4 == 3)) && wait
		prog_step
	done
	wait
	ut_now
	for ((i = 0; i < ${#HQ_U[@]}; i++)); do
		u=${HQ_U[$i]}
		if [[ ! -e $RT_DIR/r$i.queued.f ]]; then
			t=""
			[[ -r $RT_DIR/r$i.queued.e ]] && IFS= read -r t <"$RT_DIR/r$i.queued.e"
			t=${t//[[:cntrl:]]/?}
			printf 'X|%s|%s\n' "$u" "${t//|/!}"
			continue
		fi
		[[ -r $RT_DIR/g$i.f ]] && while IFS='|' read -r f t url nm lab wf ref x; do
			G_KIND+=(runner) G_SCOPE+=("$t") G_ID+=("$url") G_NAME+=("$nm") G_OS+=("$lab") G_ST+=("$wf") G_BUSY+=("$ref") G_LABELS+=("$x")
		done < <(rn_gh_rows "$u" "$RT_DIR/g$i.f" | grep '^G')
		for f in "$RT_DIR/r$i".*.f; do grep -q "^workflow_runs\.$((HQ_MAX - 1))\.id" "$f" && more=1; done
		for f in "$RT_DIR/q$i".*.f; do
			[[ -e $f ]] || continue
			hq_jobs <"$f"
		done | LC_ALL=C sort >"$RT_DIR/l$i" # the longest wait first
		while IFS='|' read -r t nm wf ref url lab; do
			if [[ $lab =~ $re && ,$lab, != *,self-hosted,* ]]; then
				hosted=$((hosted + 1))
				continue
			fi
			t=${t/T/ }
			if [[ $t =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2} ]]; then
				ce_mins "${t:0:16}"
				t=$((UT_AT > CE_N * 60 ? UT_AT - CE_N * 60 : 0))
			else t=""; fi
			hq_why "$u" "$lab"
			printf 'Q|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$u" "$nm" "$t" "$lab" "$wf" "$ref" "$url" "$HQ_C" "$HQ_ST" "$HQ_W"
		done <"$RT_DIR/l$i"
	done
	printf 'M|%s|%s|%s\n' "${#HQ_U[@]}" "$hosted" "$more"
	rm -rf "$RT_DIR"
	return 0
}

queue_apply() { # stdin: rn_queue output
	local tag a b c d e f g h i j
	QJ_REPO=() QJ_NAME=() QJ_AGE=() QJ_LAB=() QJ_WF=() QJ_REF=() QJ_URL=() QJ_C=() QJ_ST=() QJ_WHY=()
	QJ_ASKED=0 QJ_HOSTED=0 QJ_MORE=0
	while IFS='|' read -r tag a b c d e f g h i j; do
		case $tag in
		M) QJ_ASKED=$a QJ_HOSTED=$b QJ_MORE=$c ;;
		X | Q)
			[[ $tag == X ]] && j=${b:-no answer} b="cannot read" c="" d="" e="" f="" g="" h=r i=error
			QJ_REPO+=("$a") QJ_NAME+=("$b") QJ_AGE+=("$c") QJ_LAB+=("$d") QJ_WF+=("$e") QJ_REF+=("$f")
			QJ_URL+=("$g") QJ_C+=("$h") QJ_ST+=("$i") QJ_WHY+=("$j")
			;;
		esac
	done
	return 0
}

want_queue() { # the QUEUE sheet needs its list; it compares with the runners of sheet 02
	[[ $REMOTE == loaded ]] || WANT_REMOTE=1
	WANT_QUEUE=1
	want_drop
}

queue_rows() { # build_list, sheet 05
	local i k last="" aux
	for ((i = 0; i < ${#QJ_REPO[@]}; i++)); do
		[[ ${QJ_REPO[$i]} == "$last" ]] && continue
		last=${QJ_REPO[$i]}
		rn_scope "$last" || continue
		add_head "$SC_SHORT"
		for ((k = i; k < ${#QJ_REPO[@]}; k++)); do
			[[ ${QJ_REPO[$k]} == "$last" ]] || break
			aux="-"
			if [[ -n ${QJ_AGE[$k]} ]]; then
				dur_txt "${QJ_AGE[$k]}"
				aux=$DUR
			fi
			add_row "$k" "${QJ_NAME[$k]}" "${QJ_ST[$k]}" "${QJ_C[$k]}" "$aux" \
				"${QJ_NAME[$k]} ${QJ_ST[$k]} ${QJ_LAB[$k]} ${QJ_WF[$k]} ${QJ_REF[$k]} $SC_SHORT"
		done
		add_head_end
	done
}

det_queue() { # index
	local i=$1
	det_head "${QJ_NAME[$i]}"
	det_state "${QJ_C[$i]}" "${QJ_ST[$i]}"
	dl_wrap "$TX" "${QJ_WHY[$i]}"
	rn_scope "${QJ_REPO[$i]}"
	det_field repo "$SC_SHORT"
	if [[ ${QJ_ST[$i]} != error ]]; then
		if [[ -n ${QJ_AGE[$i]} ]]; then
			dur_txt "${QJ_AGE[$i]}"
			det_field waiting "$DUR"
		fi
		det_long labels "${QJ_LAB[$i]//,/, }" 4
		[[ -n ${QJ_WF[$i]} ]] && det_field workflow "${QJ_WF[$i]}"
		[[ -n ${QJ_REF[$i]} ]] && det_field branch "${QJ_REF[$i]}"
		det_long url "${QJ_URL[$i]}" 4
	fi
	det_sub "the list"
	queue_note
	cta_mark
	dl_keys "Enter|ask again" "i|new runner"
}

queue_note() { # what the list covers
	dl_wrap "$DI" "Asked: $QJ_ASKED repositories (the watched ones, those of the jobs here, and an organization's latest)."
	((QJ_HOSTED)) && dl_wrap "$DI" "$QJ_HOSTED more wait for GitHub's own runners."
	((QJ_MORE)) && dl_wrap "$YE" "There are more runs or repositories than were read (at most $HQ_MAX)."
	return 0
}

# --- Labels and groups of several registrations ------------------------------------------
item_key() { # sheet index -> IK, a registration's identity for marks
	IK=""
	[[ $1 == 1 && ${G_KIND[$2]} == runner ]] && IK="${G_SCOPE[$2]}#${G_ID[$2]}"
	return 0
}

toggle_mark() { # Space
	if ((SHEET != 1)); then
		not_here Space "marking works on the GITHUB sheet"
		return
	fi
	sel_gi || return
	item_key 1 "$GI"
	[[ -n $IK ]] || return
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a : every shown registration, or none when all are marked
	local k all=1
	if ((SHEET != 1)); then
		not_here a "marking works on the GITHUB sheet"
		return
	fi
	for ((k = 0; k < COUNT; k++)); do
		((F_IDX[k] >= 0)) || continue
		item_key 1 "${F_IDX[$k]}"
		[[ -z $IK || $MARKS == *" $IK "* ]] && continue
		all=0
		MARKS+="$IK "
	done
	((all)) && MARKS=" "
	build_list
}

hb_pick() { # -> HB, the marked registrations, else the selected one; 1 when none
	local i
	HB=()
	if ((NMARK)); then
		for ((i = 0; i < ${#G_KIND[@]}; i++)); do
			item_key 1 "$i"
			[[ -n $IK && $MARKS == *" $IK "* ]] && HB+=("$i")
		done
	elif sel_gi && [[ ${G_KIND[$GI]} == runner ]]; then
		HB=("$GI")
	fi
	((${#HB[@]})) && return 0
	toast "select or mark registrations first" "$YE"
	return 1
}

hb_names() { # the picked registrations as lines
	local i
	for i in "${HB[@]}"; do
		rn_scope "${G_SCOPE[$i]}"
		printf '    %-28s %-20s %s\n' "${G_NAME[$i]//[[:cntrl:]]/?}" "$SC_SHORT" "${G_LABELS[$i]//,/, }"
	done
}

hb_call() { # name METHOD path [json] : one change, one result line -> HB_OK HB_BAD
	local out n=${1//[[:cntrl:]]/?}
	[[ -z $GATE ]] || return 1
	if out=$(rn_api "$2" "$SC_HOST" "$3" "${4:-}" 2>&1 >/dev/null); then # only the reason
		HB_OK=$((HB_OK + 1))
		printf '  %s✔%s %s\n' "$GR" "$R" "$n"
		act_log 0 "runners: $2 $3${4:+ $4}"
	else
		HB_BAD=$((HB_BAD + 1))
		out=$(printf '%s\n' "$out" | rn_clean | tail -n 1)
		printf '  %s✖%s %s  %s\n' "$RE" "$R" "$n" "${out:-failed}"
		act_log 1 "runners: $2 $3${4:+ $4}"
	fi
}

hb_end() { # what : the result of all of them
	local t="$1: $HB_OK done"
	((HB_BAD)) && t+=", $HB_BAD failed"
	((HB_BAD)) || MARKS=" "
	if ((HB_BAD)); then term_close "$t" "$RE"; else term_close "$t" "$GR"; fi
}

hb_labels_ok() { # form check
	ok_labels "$labs" && [[ -n $OL || $what == replace ]] && return 0
	form_bad labs "letters, digits, dot, dash and underscore, separated by commas"
	return 1
}

do_labels_many() { # E with marks : add, remove or replace custom labels
	local what=add labs="" i l body n has
	hb_pick || return
	if [[ $GH_MODE == none ]]; then
		toast "labels are changed through the GitHub API — needs gh or GH_TOKEN" "$YE"
		return
	fi
	term_open "Labels — ${#HB[@]} registrations"
	form_new
	form_add what "do what" pick add "" "add|remove|replace"
	form_add labs labels text "" "comma separated; replace with none removes all"
	form_run Continue hb_labels_ok || {
		term_close "nothing changed"
		return
	}
	hb_names | act_list
	printf '\n  Custom labels only (self-hosted, the OS and the architecture stay).\n'
	n="$what ${OL//,/, }"
	[[ $what == replace ]] && n="replace them all with ${OL:-nothing}"
	confirm_yes "  In these ${#HB[@]}: $n? [y/N] " || {
		term_close "nothing changed"
		return
	}
	printf '\n'
	gate "$what the labels ${OL:-(none)} of ${#HB[@]} registrations on GitHub" || {
		term_close
		return
	}
	body='{"labels":['
	for l in ${OL//,/ }; do body+="\"$l\","; done
	body="${body%,}]}"
	HB_OK=0 HB_BAD=0
	for i in "${HB[@]}"; do
		rn_scope "${G_SCOPE[$i]}" || continue
		n="$SC_API/actions/runners/${G_ID[$i]}/labels"
		case $what in
		add) hb_call "${G_NAME[$i]}" POST "$n" "$body" ;;
		replace) hb_call "${G_NAME[$i]}" PUT "$n" "$body" ;;
		*)
			has=0
			for l in ${OL//,/ }; do
				[[ ,${G_LABELS[$i]}, == *",$l,"* ]] || continue
				has=1
				hb_call "${G_NAME[$i]}: $l" DELETE "$n/$l"
			done
			((has)) || printf '  - %s  has none of them\n' "${G_NAME[$i]//[[:cntrl:]]/?}"
			;;
		esac
	done
	printf '\n'
	hb_end labels
}

hg_list() { # host api-path : id|name|visibility|1 when public repositories may use it
	local rc=0
	rn_tmp
	hq_get g "$1" "$2/actions/runner-groups?per_page=100" || rc=1
	if ((rc == 0)); then
		LC_ALL=C awk -F'\t' '
			{
				n = split($1, a, ".")
				if (a[1] != "runner_groups" || n != 3) next
				gsub(/\|/, "!", $2)
				k = a[2] + 0; f[k, a[3]] = $2
				if (k + 1 > m) m = k + 1
			}
			END { for (k = 0; k < m; k++) print f[k, "id"] "|" f[k, "name"] "|" f[k, "visibility"] "|" (f[k, "allows_public_repositories"] == "true") }' "$RT_DIR/g.f"
	else
		rn_clean <"$RT_DIR/g.e" | head -n 1 >&2
	fi
	rm -rf "$RT_DIR"
	return "$rc"
}

do_group() { # m : move the picked registrations to a runner group
	local i ans scope="" out l id nm vis pub n=0 pick=0
	local -a ids=() names=()
	if ((SHEET != 1)); then
		not_here m "runner groups belong to registrations, on the GITHUB sheet"
		return
	fi
	need_loaded || return
	action_busy && return
	hb_pick || return
	for i in "${HB[@]}"; do
		[[ -n $scope && $scope != "${G_SCOPE[$i]}" ]] && {
			toast "mark registrations of one organization only" "$YE"
			return
		}
		scope=${G_SCOPE[$i]}
	done
	rn_scope "$scope" || return
	if [[ $SC_KIND == repos ]]; then
		toast "a repository has no runner groups, only an organization or an enterprise" "$YE"
		return
	fi
	if [[ $GH_MODE == none ]]; then
		toast "groups are changed through the GitHub API — needs gh or GH_TOKEN" "$YE"
		return
	fi
	term_open "Runner group — $SC_SHORT"
	hb_names | act_list
	((ACT_ON)) && act_status "asking GitHub for the groups…"
	if ! out=$(hg_list "$SC_HOST" "$SC_API" 2>&1); then
		printf '\n  %s\n' "${out:-GitHub gave no answer}"
		term_close "the groups could not be read" "$RE"
		return
	fi
	printf '\n  Groups:\n'
	while IFS='|' read -r id nm vis pub; do
		[[ $id =~ ^[0-9]+$ ]] || continue
		n=$((n + 1))
		ids+=("$id")
		names+=("${nm//[[:cntrl:]]/?}")
		printf '    %2d  %-28s %s repositories%s\n' "$n" "${nm//[[:cntrl:]]/?}" "$vis" "$([[ $pub == 1 ]] && printf ', public ones too')"
	done <<<"$out"
	printf '\n  The group decides which repositories may use the runners.\n\n'
	ask ans "  Move to group number (Enter cancels): "
	if [[ ! $ans =~ ^[1-9][0-9]{0,2}$ ]] || ((ans > n)); then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	pick=$((ans - 1))
	confirm_yes "  Move ${#HB[@]} registration(s) to ${names[$pick]}? [y/N] " || {
		term_close "nothing changed"
		return
	}
	printf '\n'
	gate "move ${#HB[@]} registrations to the runner group ${names[$pick]} on GitHub" || {
		term_close
		return
	}
	HB_OK=0 HB_BAD=0
	for i in "${HB[@]}"; do
		hb_call "${G_NAME[$i]}" PUT "$SC_API/actions/runner-groups/${ids[$pick]}/runners/${G_ID[$i]}"
	done
	printf '\n'
	hb_end "moved to ${names[$pick]}"
}
