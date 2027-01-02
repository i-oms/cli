#!/usr/bin/env bash
# ============================================================================
#  tools/db/change.sh — actions of the db tool that need more than one statement
#  (AGENTS.md §5q). Sourced by run.sh, never run.
#
#  xp_  EXPLAIN (X)              kc_  query checks (A on QUERIES, --check query:NAME)
#  cp_  copy to another server (C on DATABASES and TABLES)
#  gr_  rights (E on USERS)      re_  one value of one row (E in the row browser)
# ============================================================================

DB_XTMO=${DB_XTMO:-30} # s a measured query may run
[[ $DB_XTMO =~ ^[1-9][0-9]{0,4}$ ]] || DB_XTMO=30

cs_trim() { # query -> CT, without its last ";" and blanks
	CT=${1%"${1##*[![:space:]]}"}
	while [[ $CT == *";" ]]; do
		CT=${CT%;}
		CT=${CT%"${CT##*[![:space:]]}"}
	done
}

cs_edit() { # label default -> AE_VAL ; 1 = Esc. act_edit, and the output goes on below the text
	local rc=0
	((ACT_ON)) && printf '\e7'
	act_raw
	act_chrome
	act_edit 0 "$1" "$2" || rc=1
	((ACT_ON)) && printf '\e8'
	act_cooked
	return "$rc"
}

cs_word() { # statement -> CW_, its first word in lower case (of those asked for here)
	local w=${1#"${1%%[!( ]*}"} x nc=0
	w=${w%%[[:space:]\(]*}
	CW_=other
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	for x in select with values table insert update delete replace merge; do [[ $w == "$x" ]] && CW_=$x; done
	((nc)) && shopt -u nocasematch
	return 0
}

cs_read_one() { # engine query : 0 when it is one statement that reads for certain -> CT ; 1 with CWHY
	# Judged by the whole statement (a WITH … DELETE is a write). The server's
	# read-only transaction stays the guard for what this cannot see.
	q_fix "$1" "$2"
	q_class "$1" "$QF"
	CWHY=""
	if ((${#QP[@]} != 1 || QPM[0])); then CWHY="it has to be one statement, without client commands"; else
		cs_word "${QP[0]}"
		case $CW_ in select | with | values | table) ;; *) CWHY="it has to be a SELECT" ;; esac
		[[ $QCL == read ]] || CWHY="it changes data or calls a function that does"
	fi
	cs_trim "$QF"
	[[ -z $CWHY ]]
}

# --- EXPLAIN -----------------------------------------------------------------------
xp_out() { # idx db statement(s) : on stdout, errors included
	local m=s
	case ${C_ENG[$1]} in mysql | mariadb) m=t ;; esac
	printf '%s\n' "$3" | if [[ ${C_ENG[$1]} == sqlite ]] && q_sqlite_safe; then
		ut_tmo $((DB_XTMO + 10)) db_client "$1" "$2" s -safe
	else
		ut_tmo $((DB_XTMO + 10)) db_client "$1" "$2" $m
	fi 2>&1
	(($? == 124)) && printf '\nstopped after %s s\n' $((DB_XTMO + 10))
	return 0
}

xp_show() { # XQ run and shown ; 1 when it ended with an error
	local out
	act_status "asking ${C_NAME[$CI]}… Ctrl-C cancels"
	out=$(xp_out "$CI" "$QDB" "$XQ")
	page printf '%s\n' "$out"
	[[ $out == *"| 1317 |"* ]] && printf '  Stopped at the time limit: the figures go only as far as it came.\n' && return 1
	[[ $'\n'$out != *$'\n'ERROR* && $out != *"stopped after"* && $out != *"rror: "* ]]
}

xp_sql() { # engine query measure(0|1) -> XQ, the statements; XS, the one that matters, for the screen
	local q=$2 kind=$1
	case $1 in
	postgres)
		XS="EXPLAIN"
		(($3)) && XS="EXPLAIN (ANALYZE, BUFFERS)"
		XQ=$'\\set QUIET on\n\\pset footer off\nBEGIN TRANSACTION READ ONLY;\n'"SET LOCAL statement_timeout = '${DB_XTMO}s';"$'\nSET LOCAL lock_timeout = \'3s\';\n'"$XS"$'\n'"$q"$'\n;\nROLLBACK;'
		;;
	sqlite)
		XS="EXPLAIN QUERY PLAN"
		XQ=$'PRAGMA query_only = ON;\n'"$XS"$'\n'"$q"$'\n;'
		;;
	*)
		XS="EXPLAIN"
		if (($3)); then
			XS="EXPLAIN ANALYZE"
			[[ $kind == mariadb ]] && XS="ANALYZE"
		fi
		XQ="SET SESSION lock_wait_timeout=3 /*!50708 , max_execution_time=${DB_XTMO}000 */ /*M!100101 , max_statement_time=${DB_XTMO} */;"$'\n'
		if (($3)); then XQ+=$'START TRANSACTION READ ONLY;\n'; fi
		XQ+="$XS"$'\n'"$q"$'\n'
		# At the time limit MySQL gives the plan as far as it came, and only a warning (1317).
		if [[ $kind == mysql ]] && (($3)); then XQ+=$'\\G\nSHOW WARNINGS;'; else XQ+=';'; fi
		(($3)) && XQ+=$'\nROLLBACK;'
		;;
	esac
}

do_explain() { # X : how the server would run a query, and how it did
	local e sql="" can=0 a b c
	q_target || return
	e=${C_ENG[$CI]}
	case $e in postgres | mysql | mariadb | sqlite) ;; *)
		toast "$e has no query plans — use f on SESSIONS for the slow commands" "$YE"
		return
		;;
	esac
	if ((SHEET == 6)) && sel_gi; then
		sr_qfam "${Q_ENG[$GI]}"
		a=$QFM
		sr_qfam "$e"
		[[ $a == "$QFM" ]] || {
			toast "that query is for ${Q_ENG[$GI]}, the current server is $e" "$YE"
			return
		}
		sql=${Q_SQL[$GI]}
	fi
	term_open "Plan — ${C_NAME[$CI]}${QDBN:+ / $QDBN}"
	RETURN_SCAN=none
	if [[ -z $sql ]]; then
		printf '  %sThe query to explain: one line here, or Enter on an empty line for the editor.%s\n\n' "$DI" "$R"
		cs_edit "SQL to explain — empty: open the editor" "" || {
			term_close "cancelled"
			return
		}
		sql=$AE_VAL
		if [[ -z ${sql//[[:space:]]/} ]]; then
			q_editor "" || {
				term_close "nothing to explain"
				return
			}
			sql=$QE_SQL
		fi
	fi
	cs_read_one "$e" "$sql" && can=1
	a=$CWHY
	sql=$CT
	q_preview "$sql"
	if ((${#QP[@]} != 1 || QPM[0])); then
		term_close "a plan is for one statement" "$YE"
		return
	fi
	[[ $CW_ == other ]] && {
		term_close "no plan for this kind of statement — write it without EXPLAIN" "$YE"
		return
	}
	xp_sql "$e" "$sql" 0
	printf '  %sThe plan alone: the query does not run. The figures are estimates.%s\n\n' "$DI" "$R"
	if ! xp_show; then
		term_close "the server could not plan it" "$RE"
		return
	fi
	if [[ $e == sqlite ]]; then
		term_close "sqlite shows the plan only, it does not measure"
		return
	fi
	if ((! can)); then
		printf '  Not measured: that would run it, and %s.\n' "$a"
		term_close "plan shown; not measured, $a" "$YE"
		return
	fi
	if [[ $e == mysql ]]; then # EXPLAIN ANALYZE came with 8.0.18
		IFS=. read -r a b c <<<"${C_VER[$CI]%%-*}"
		c=${c%%[!0-9]*}
		if [[ ! $a$b${c:-0} =~ ^[0-9]+$ ]] || ((a < 8 || (a == 8 && b == 0 && ${c:-0} < 18))); then
			term_close "plan shown; measuring needs MySQL 8.0.18"
			return
		fi
	fi
	printf '\n  To measure it, the server runs the query for real: at most %s s, in a read-only\n  transaction that is rolled back. What that does not undo: functions that act outside\n  the transaction (another server, a file, ending a session), and the load itself.\n\n' "$DB_XTMO"
	if ! GATE_READ=1 confirm_yes "  Run it and measure? [y/N] "; then
		term_close "plan shown, not measured"
		return
	fi
	xp_sql "$e" "$sql" 1
	if xp_show; then term_close "measured and rolled back" "$GR"; else term_close "it did not finish — rolled back" "$YE"; fi
}

# --- Query checks --------------------------------------------------------------------
# checks.conf (git-ignored, 0600), one line each, the query last and encoded as in
# queries.conf. It runs unattended, so only as it was confirmed here (ut_trust_*):
#   name|server|database|rows or value|ge or lt|warn|crit|channel|cron expression|query
KC_TAG=cli-toolbox-db-
K_NAME=() K_SRV=() K_DB=() K_WHAT=() K_OP=() K_W=() K_C=() K_CH=() K_CRON=() K_SQL=() K_BAD=()

kc_load() { # DB_CHECKS -> K_*
	local line n s d w o a b ch cr sql
	K_NAME=() K_SRV=() K_DB=() K_WHAT=() K_OP=() K_W=() K_C=() K_CH=() K_CRON=() K_SQL=() K_BAD=()
	[[ -r $DB_CHECKS ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ -n $line && $line != \#* ]] || continue
		IFS='|' read -r n s d w o a b ch cr _ <<<"$line"
		sql=$line
		for _ in 1 2 3 4 5 6 7 8 9; do sql=${sql#*|}; done
		[[ $n =~ ^[A-Za-z0-9._-]{1,40}$ ]] || n="line $((${#K_NAME[@]} + 1))"
		K_NAME+=("$n") K_SRV+=("$s") K_DB+=("$d") K_WHAT+=("$w") K_OP+=("$o") K_W+=("$a") K_C+=("$b") K_CH+=("$ch") K_CRON+=("$cr")
		[[ $line == *"|"*"|"*"|"*"|"*"|"*"|"*"|"*"|"*"|"?* && $w =~ ^(rows|value)$ && $o =~ ^(ge|lt)$ && $a =~ ^-?[0-9]{1,15}$ && $b =~ ^(-?[0-9]{1,15})?$ && $n != "line "* ]] && o="" || o="not a valid line"
		q_dec sql "$sql"
		K_SQL+=("$sql") K_BAD+=("$o")
	done <"$DB_CHECKS"
}

kc_find() { # name -> KI ; 1 when there is none
	for ((KI = 0; KI < ${#K_NAME[@]}; KI++)); do [[ ${K_NAME[$KI]} == "$1" ]] && return 0; done
	KI=-1
	return 1
}

kc_trusted() { [[ ! -s $DB_CHECKS ]] || ut_trust_ok "$DB_CHECKS" "$DB_STATE/checks.trust"; }

kc_write() { # [skip-index] [new line] : the file again, and confirmed as it is now
	local tmp="$DB_CHECKS.tmp.$$" i x skip=${1:--1}
	gate "write $DB_CHECKS" || return 1
	(
		umask 077
		{
			printf '%s\n' "# Database Manager query checks (tools/db): made with A on QUERIES." \
				"# name|server|database|rows/value|ge/lt|warn|crit|channel|cron|query  (\\n = a newline)"
			for ((i = 0; i < ${#K_NAME[@]}; i++)); do
				((i == skip)) && continue
				q_enc x "${K_SQL[$i]}"
				printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${K_NAME[$i]}" "${K_SRV[$i]}" "${K_DB[$i]}" "${K_WHAT[$i]}" "${K_OP[$i]}" "${K_W[$i]}" "${K_C[$i]}" "${K_CH[$i]}" "${K_CRON[$i]}" "$x"
			done
			if [[ -n ${2:-} ]]; then printf '%s\n' "$2"; fi
		} >"$tmp"
	) && mv -f -- "$tmp" "$DB_CHECKS" || {
		rm -f -- "$tmp"
		return 1
	}
	(umask 077 && ut_trust_save "$DB_CHECKS" "$DB_STATE/checks.trust") || return 1
	kc_load
}

kc_measure() { # idx db rows|value query -> KV ; 1 with KE
	local e=${C_ENG[$1]} sql n=0 on=0 l ZT
	local -a o=()
	KV="" KE=""
	case $e in postgres | mysql | mariadb | sqlite) ;; *)
		KE="no query checks on $e"
		return 1
		;;
	esac
	cs_read_one "$e" "$4" || {
		KE=$CWHY
		return 1
	}
	zq_secs
	[[ $DB_TMO =~ ^[0-9]{1,5}$ ]] && ((10#$DB_TMO > 10)) && ZT=$((10#$DB_TMO - 2))
	if [[ $3 == rows ]]; then
		sql="SELECT 'N', count(*) FROM ("$'\n'"$CT"$'\n'") check_rows;"
	else
		sql="SELECT 'V';"$'\n'"$CT"$'\n'";"
	fi
	case $e in
	postgres) sql="begin transaction read only;"$'\n'"set local statement_timeout='${ZT}s'; set local lock_timeout='2s';"$'\n'"$sql"$'\n'"rollback;" ;;
	sqlite)
		sql=$'PRAGMA query_only = ON;\n'"$sql"
		q_sqlite_safe && o=(-safe)
		;;
	*) sql="SET SESSION lock_wait_timeout=2 /*!50708 , max_execution_time=${ZT}000 */ /*M!100101 , max_statement_time=${ZT} */;"$'\nSTART TRANSACTION READ ONLY;\n'"$sql"$'\nROLLBACK;' ;;
	esac
	db_qz "$1" "$2" "$sql" ${o[@]+"${o[@]}"}
	while IFS= read -r l; do
		l=${l%$'\r'}
		[[ $l == Z ]] && break
		if [[ $3 == rows ]]; then
			[[ $l == N\|* ]] && KV=${l#N|}
		elif [[ $l == V ]] && ((! on)); then
			on=1
		elif ((on)) && [[ -n $l ]]; then
			((n++ == 0)) && KV=${l%%|*}
		fi
	done <<<"$QZ"
	zv_bad
	[[ $e == sqlite && -n $QZE ]] && ZE=${QZE%%$'\n'*}
	if [[ -n $ZE ]]; then
		KV="" KE=$ZE
	elif ((n > 1)); then
		KV="" KE="it gives $n rows, one was expected"
	elif [[ ! $KV =~ ^-?[0-9]{1,15}(\.[0-9]*)?$ ]]; then
		KE="no number came back${KV:+ (${KV:0:20})}"
		KV=""
	fi
	KV=${KV%%.*}
	[[ $KV == "-" ]] && KV=0
	[[ -z $KE ]]
}

kc_level() { # value op warn crit -> CK_LV
	CK_LV=ok
	if [[ $2 == ge ]]; then
		(($1 >= $3)) && CK_LV=warn
		[[ -n $4 ]] && (($1 >= $4)) && CK_LV=crit
	else
		(($1 < $3)) && CK_LV=warn
		[[ -n $4 ]] && (($1 < $4)) && CK_LV=crit
	fi
	return 0
}

kc_check() { # the query checks, for --check
	local i n ok=1 w
	kc_load
	((${#K_NAME[@]})) || return 0
	kc_trusted || ok=0
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		n="query:${K_NAME[$i]}"
		ck_want "$n" || continue
		if [[ -n ${K_BAD[$i]} ]]; then
			ck_add unknown "$n" "${K_BAD[$i]} in ${DB_CHECKS##*/}"
		elif ((! ok)); then
			ck_add unknown "$n" "not run: ${DB_CHECKS##*/} was changed outside the tool (A on QUERIES confirms it)"
		elif ! db_idx "${K_SRV[$i]}"; then
			ck_add unknown "$n" "no server named ${K_SRV[$i]}"
		elif [[ ${C_ST[$CI]} != ok ]]; then
			ck_add unknown "$n" "its server ${K_SRV[$i]} is ${C_ST[$CI]}"
		elif ! kc_measure "$CI" "${K_DB[$i]}" "${K_WHAT[$i]}" "${K_SQL[$i]}"; then
			ck_add unknown "$n" "$KE"
		else
			kc_level "$KV" "${K_OP[$i]}" "${K_W[$i]}" "${K_C[$i]}"
			w="at least"
			[[ ${K_OP[$i]} == lt ]] && w=below
			n="$KV"
			[[ ${K_WHAT[$i]} == rows ]] && n+=" rows"
			ck_add "$CK_LV" "query:${K_NAME[$i]}" "$n (warning: $w ${K_W[$i]}${K_C[$i]:+, critical: $w ${K_C[$i]}})"
		fi
	done
	return 0
}

kc_line() { # index -> KL, in words
	local w="at least"
	[[ ${K_OP[$1]} == lt ]] && w=below
	KL="${K_WHAT[$1]} $w ${K_W[$1]}${K_C[$1]:+ / ${K_C[$1]}} on ${K_SRV[$1]}${K_DB[$1]:+ / ${K_DB[$1]}}"
}

kc_form_live() {
	local on=0
	[[ ${kc_act:-} == remove ]] && on=1
	for _ in kc_what kc_op kc_w kc_c kc_ch kc_cron; do form_off "$_" "$on"; done
}

kc_form_check() {
	[[ ${kc_act:-} == remove ]] && return 0
	[[ $kc_w =~ ^-?[0-9]{1,15}$ ]] || {
		form_bad kc_w "a whole number"
		return 1
	}
	[[ $kc_c =~ ^(-?[0-9]{1,15})?$ ]] || {
		form_bad kc_c "a whole number, or empty"
		return 1
	}
	[[ -n $kc_cron ]] || return 0
	ce_parse "$kc_cron" || {
		form_bad kc_cron "$CE_ERR"
		return 1
	}
	[[ $SC_BE == none ]] && {
		form_bad kc_cron "no crontab and no Task Scheduler here: leave it empty"
		return 1
	}
	if [[ $SC_BE == schtasks ]] && ! sc_win_sched "$kc_cron"; then
		form_bad kc_cron "$SC_WERR"
		return 1
	fi
	return 0
}

do_qcheck() { # A on QUERIES : a saved query as a check, by hand or at set times
	local q e n i=-1 kc_act="" kc_what=rows kc_op="at least" kc_w=1 kc_c="" kc_ch=none kc_cron="" chans=none k x op tag old=""
	q_sel || return
	action_busy && return
	q=$GI
	[[ ${Q_KIND[$q]} == s ]] || {
		toast "save the query first (w), a check needs its name" "$YE"
		return
	}
	declare -F ut_trust_ok sc_cmd >/dev/null || {
		toast "checks need lib/util.sh and lib/sched.sh — run db from the toolbox" "$YE"
		return
	}
	n=${Q_NAME[$q]// /_}
	kc_load
	kc_find "$n" && i=$KI
	term_open "Check — ${Q_NAME[$q]}"
	RETURN_SCAN=none
	if ! kc_trusted; then
		printf '  %s%s was changed outside the tool, so none of its checks runs:%s\n\n' "$YE" "$DB_CHECKS" "$R"
		for ((k = 0; k < ${#K_NAME[@]}; k++)); do
			kc_line "$k"
			ctl_clean x "${K_NAME[$k]}: ${K_BAD[$k]:-$KL}"
			printf '  %s\n' "$x"
			q_preview "${K_SQL[$k]}"
		done
		if ! confirm_yes "  Are these the checks you want? [y/N] " || ! kc_write; then
			term_close "not confirmed — they stay off" "$YE"
			return
		fi
		i=-1
		kc_find "$n" && i=$KI
	fi
	if ((i >= 0)); then
		[[ -z ${K_BAD[$i]} ]] && kc_what=${K_WHAT[$i]} kc_w=${K_W[$i]} kc_c=${K_C[$i]} kc_ch=${K_CH[$i]:-none} kc_cron=${K_CRON[$i]}
		[[ ${K_OP[$i]} == lt ]] && kc_op=below
		old=${K_CRON[$i]}
	else
		sc_backend
	fi
	sc_backend
	q_target || {
		term_close "no server to run it on" "$YE"
		return
	}
	e=${C_ENG[$CI]}
	if ((i < 0)); then
		if q_secret "${Q_SQL[$q]}"; then
			term_close "no check: the query looks like it holds a password or key" "$YE"
			return
		fi
		case $e in postgres | mysql | mariadb | sqlite) ;; *)
			term_close "query checks are for SQL servers — this is $e" "$YE"
			return
			;;
		esac
		if ! cs_read_one "$e" "${Q_SQL[$q]}"; then
			term_close "no check: $CWHY" "$YE"
			return
		fi
	fi
	q_preview "${Q_SQL[$q]}"
	form_new
	form_note "toolbox db --check runs it on ${C_NAME[$CI]}${QDBN:+ / $QDBN} in a read-only transaction with a time limit, and judges the number."
	if [[ ${C_SRC[$CI]} != docker ]] && ! db_is_docker "$CI" && [[ $e != sqlite ]]; then
		db_pw "${C_NAME[$CI]}"
		[[ -n $PWV ]] && form_note "The password typed with A is known to this session only: a run by itself needs ~/.pgpass or ~/.my.cnf."
	fi
	if [[ -r ${SCRIPT_DIR}/../../lib/notify.sh ]]; then
		# shellcheck source=../../lib/notify.sh
		. "${SCRIPT_DIR}/../../lib/notify.sh"
		nt_init "$SCRIPT_DIR/../.."
		if nt_load; then for k in ${NT_NAME[@]+"${NT_NAME[@]}"}; do chans+="|$k"; done; fi
	fi
	[[ "|$chans|" == *"|$kc_ch|"* ]] || chans+="|$kc_ch"
	((i >= 0)) && form_add kc_act "do what" pick change "" "change|remove"
	form_add kc_what count pick "$kc_what" "the rows it gives, or the one number it returns" "rows|value"
	form_add kc_op "warn when" pick "$kc_op" "" "at least|below"
	form_add kc_w "warning at" text "$kc_w"
	form_add kc_c "critical at" text "$kc_c" "empty: never critical"
	form_add kc_ch "alert to" pick "$kc_ch" "channels come from: toolbox notify" "$chans"
	form_add kc_cron "run at" text "$kc_cron" "minute hour day month weekday · */15 * * * * · empty: only with --check"
	form_run Save kc_form_check kc_form_live || {
		term_close "cancelled"
		return
	}
	tag=$KC_TAG$n
	if [[ $kc_act == remove ]]; then
		if [[ -n $old ]] && ! run_shown sc_remove "$tag"; then
			term_close "its schedule could not be removed — the check stays" "$RE"
			return
		fi
		if kc_write "$i"; then term_close "check removed" "$GR"; else term_close "could not write $DB_CHECKS" "$RE"; fi
		return
	fi
	act_status "trying it on ${C_NAME[$CI]}…"
	if ! kc_measure "$CI" "$QDB" "$kc_what" "${Q_SQL[$q]}"; then
		ctl_clean x "$KE"
		printf '  %s\n' "$x"
		term_close "no check: the query did not give a number" "$RE"
		return
	fi
	op=ge
	[[ $kc_op == below ]] && op=lt
	kc_level "$KV" "$op" "$kc_w" "$kc_c"
	printf '  now: %s%s → %s\n\n' "$KV" "$([[ $kc_what == rows ]] && printf ' rows')" "$CK_LV"
	if [[ -n $kc_cron ]] && { [[ -n ${DB_CHECKS_SET}${DB_CONF_SET} ]]; }; then
		term_close "DB_CONF or DB_CHECKS point elsewhere: a scheduled run would not see them" "$YE"
		return
	fi
	confirm_yes "  Save this check? [y/N] " || {
		term_close "nothing changed"
		return
	}
	[[ $kc_ch == none ]] && kc_ch=""
	if [[ -n $kc_cron ]]; then
		local -a run=(--check --quiet "query:$n")
		[[ -n $kc_ch ]] && run=(--check --quiet --notify "$kc_ch" "query:$n")
		ce_words "$kc_cron"
		sc_where "$tag"
		printf '  %s, in %s\n' "$CE_WORDS" "$SC_WHERE"
		[[ -n $kc_ch ]] || printf '  %sNo channel: a run by itself tells nobody.%s\n' "$YE" "$R"
		if [[ $SC_BE == crontab ]]; then
			sc_cmd "$SCRIPT_DIR/run.sh" "${run[@]}"
			run_shown sc_cron_put "$tag" "$kc_cron" "$SC_CRON >/dev/null 2>&1"
		else
			[[ -n ${GATE:-} ]] || mkdir -p -- "$DB_STATE" 2>/dev/null
			if gate "schedule $tag" && sc_win_tr "$DB_STATE/sched-$n.sh" "written by the db tool for its Task Scheduler entry" "$SCRIPT_DIR/run.sh" "${run[@]}"; then
				run_shown sc_win_put "$tag" "$SC_WIN" "${SC_WARGS[@]}"
			else RC=1; fi
		fi
		((RC == 0)) || {
			term_close "not scheduled, and the check was not saved" "$RE"
			return
		}
	elif [[ -n $old ]]; then
		run_shown sc_remove "$tag" || {
			term_close "its schedule could not be removed — nothing changed" "$RE"
			return
		}
	fi
	q_enc x "${Q_SQL[$q]}"
	if kc_write "$i" "$n|${C_NAME[$CI]}|$QDB|$kc_what|$op|$kc_w|$kc_c|$kc_ch|$kc_cron|$x"; then
		term_close "saved: toolbox db --check query:$n" "$GR"
	else term_close "could not write $DB_CHECKS" "$RE"; fi
}

# --- Copy to another server or database -----------------------------------------------------
cp_ident() { # idx db -> CPI, what tells this server from every other ("" = not known); CPR (1 = a replica)
	local l
	CPI="" CPR=0
	if [[ ${C_ENG[$1]} == postgres ]]; then
		zq_pg "select 'I', extract(epoch from pg_postmaster_start_time())::text, pg_is_in_recovery()::int, (select min(oid)::text||'-'||max(oid)::text from pg_database where datallowconn), current_setting('port');"
	else
		zq_my "SHOW VARIABLES WHERE Variable_name IN ('server_uuid','server_uid','hostname','port','datadir','socket');
SELECT 'I', @@server_id, 0;"
	fi
	db_qz "$1" "$2" "$ZQ" || return 1
	while IFS= read -r l; do
		l=${l%$'\r'}
		case $l in
		"I|"*)
			CPI+="$l;"
			[[ ${C_ENG[$1]} == postgres && $l == "I|"*"|1|"* ]] && CPR=1
			;;
		server_u*\|* | hostname\|* | port\|* | datadir\|* | socket\|*) CPI+="$l;" ;;
		esac
	done <<<"$QZ"
	[[ -n $CPI ]]
}

cp_cluster() { # idx db -> CPC, the cluster a postgres server belongs to (the same on its replicas)
	CPC=""
	[[ ${C_ENG[$1]} == postgres ]] || return 0
	db_qz "$1" "$2" "select 'C', system_identifier from pg_control_system();" || return 0
	while IFS= read -r l; do [[ $l == C\|* ]] && CPC=${l#C|}; done <<<"$QZ"
	return 0
}

cp_tables() { # idx db -> CPT, "schema.table" a line, and CPS, its schemas; 1 when they cannot be read
	local sql l
	CPT="" CPS=$'\n'
	if [[ ${C_ENG[$1]} == postgres ]]; then
		sql="select 'T', {{n.nspname}}, {{c.relname}} from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind in ('r','p','m','v','f','S') and n.nspname !~ '^pg_' and n.nspname<>'information_schema' and not exists (select 1 from pg_depend d where d.classid='pg_class'::regclass and d.objid=c.oid and d.deptype in ('e','i','a') and (d.deptype='e' or c.relkind='S')) order by 2,3;"
		zq_pg "$sql" "select 'S', {{nspname}} from pg_namespace;"
	else
		db_ql mysql "$2"
		zq_my "SELECT 'T', '', TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA=$QL ORDER BY 3;"
	fi
	db_qz "$1" "$([[ ${C_ENG[$1]} == postgres ]] && printf '%s' "$2")" "$ZQ" || return 1
	while IFS= read -r l; do
		l=${l%$'\r'}
		case $l in
		T\|*)
			l=${l#T|}
			[[ $l == "|"* ]] && l=${l#|} || l=${l/|/.}
			CPT+="$l"$'\n'
			;;
		S\|*) CPS+="${l#S|}"$'\n' ;;
		esac
	done <<<"$QZ"
}

cp_common() { # list list -> CPN (how many lines both have), CPL (the first of them)
	local a
	CPN=0 CPL=""
	while IFS= read -r a; do
		[[ -n $a ]] || continue
		CPN=$((CPN + 1))
		((CPN <= 8)) && CPL+="${CPL:+, }$a"
	done <<<"$(printf '%s=\n%s' "$1" "$2" | LC_ALL=C awk '$0 == "=" { two = 1; next } $0 == "" { next } !two { a[$0] = 1; next } $0 in a')"
	((CPN > 8)) && CPL+=", …"
	return 0
}

# The dump of MySQL ends with a line of its own: without it half of it is missing,
# whatever the exit codes say. The first line of a MariaDB dump is no comment to a
# MySQL client. On an error MariaDB's client prints the whole INSERT: only its
# message is shown.
cp_filter() { # marker-file keep-first(0|1) : stdin -> stdout
	LC_ALL=C awk -v M="$1" -v keep="$2" '
		NR <= 2 && !keep && /enable the sandbox mode/ { next }
		{ print; if ($0 != "") last = $0 }
		END { print (last ~ /^-- Dump completed/) + 0 > M }'
}

cp_pipe() { # src-idx src-db tgt-idx tgt-db table-ref-or-name replace(0|1) : 0 = all of it arrived
	local s=$1 sd=$2 t=$3 td=$4 tb=$5 rep=$6 tf ok=1 keep=1
	local -a a=() b=() st
	if [[ ${C_ENG[$s]} == postgres ]]; then
		a=(-Fc --no-owner --no-privileges)
		[[ -n $tb ]] && a+=(-t "$tb")
		# One transaction: the target gets everything or nothing.
		b=(--no-owner --no-privileges --single-transaction)
		((rep)) && b+=(--clean --if-exists)
		db_tool "$s" pg_dump "${a[@]}" -d "$sd" </dev/null | db_tool "$t" pg_restore "${b[@]}" -d "$td"
		st=("${PIPESTATUS[@]}")
	else
		db_my_part "$s"
		a=(--single-transaction --hex-blob --triggers "${MYP[@]}")
		((rep)) || a+=(--skip-add-drop-table)
		[[ -n $tb ]] || a+=(--routines --events)
		[[ ${C_ENG[$t]} == mysql ]] && keep=0
		tf=$(mktemp "${TMPDIR:-/tmp}/dbtool.XXXXXX") || return 1
		db_tool "$s" mysqldump "${a[@]}" "$sd" ${tb:+"$tb"} </dev/null | cp_filter "$tf" "$keep" | db_tool "$t" mysql "$td" 2>&1 |
			LC_ALL=C awk '/^(ERROR|[Ww]arning|[Ee]rror|mysql|mariadb|docker|OCI|bash|sh):?[ :]/ { print substr($0, 1, 400) }'
		st=("${PIPESTATUS[@]}")
		ok=$(<"$tf")
		rm -f -- "$tf"
		st=("${st[0]}" "${st[2]}")
	fi
	((st[0] == 0)) || printf 'reading the source failed (code %s)\n' "${st[0]}"
	((st[1] == 0)) || printf 'writing the target failed (code %s)\n' "${st[1]}"
	((st[0] == 0 && st[1] == 0)) && [[ $ok != 1 ]] && printf 'the dump was cut short: its last line is missing\n' && return 1
	((st[0] == 0 && st[1] == 0))
}

cp_rows() { # idx db table-ref -> CPN, the exact number of rows ("" when it did not answer)
	local l
	CPN=""
	db_qz "$1" "$2" "SELECT 'C', count(*) FROM $3;" || return 1
	while IFS= read -r l; do [[ $l == C\|* ]] && CPN=${l#C|}; done <<<"$QZ"
	CPN=${CPN%$'\r'}
	[[ $CPN =~ ^[0-9]+$ ]]
}

cp_prod() { # idx : the target's name or address looks like production (prod= in settings.conf)
	local p nc=0 r=1 h=${C_HOST[$1]} n=${C_NAME[$1]} IFS=$' ,\t'
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	set -f
	for p in ${PROD_PAT:-} ${TOOLBOX_PROD_NAMES:-}; do
		# shellcheck disable=SC2053 # a pattern on purpose
		[[ $n == $p || $h == $p || ${h%%.*} == $p ]] && r=0
	done
	set +f
	((nc)) && shopt -u nocasematch
	return "$r"
}

cp_form_check() {
	[[ -n $cp_db && $cp_db != *[\|=]* && $cp_db != *://* && $cp_db != -* ]] || {
		form_bad cp_db "a database name"
		return 1
	}
	db_sys_db "$e" "$cp_db" && [[ $e != postgres || $cp_db != postgres ]] && {
		form_bad cp_db "a system database is no target"
		return 1
	}
	return 0
}

do_copy() { # C : a database or a table to another server, or another database of this one
	local e s db tbl="" tref="" tname="" i cp_t cp_db new=0 rep=0 list="" src_id src_cl src_tabs t a what before="" n1 td
	need_cur || return
	e=${C_ENG[$CI]}
	case $e in postgres | mysql | mariadb) ;; *)
		toast "copy works between Postgres, and between MySQL / MariaDB servers" "$YE"
		return
		;;
	esac
	case $SHEET in
	1)
		sel_db || return
		db=${D_NAME[$GI]}
		;;
	2)
		sel_gi || return
		[[ ${T_KIND[$GI]} == [rp] ]] || {
			toast "a view is copied with its database" "$YE"
			return
		}
		db=$CURDB tbl=$GI
		db_tbl_ref "$GI"
		tref=$TR tname=${T_NAME[$GI]}
		[[ $e == postgres ]] && tname=${T_SCH[$GI]}.$tname
		;;
	*)
		not_here C "copy works on databases and tables"
		return
		;;
	esac
	db_sys_db "$e" "$db" && [[ $db != postgres ]] && {
		toast "$db belongs to the server — it is not copied" "$YE"
		return
	}
	sr_rw || return
	s=$CI
	cp_t=$CURN
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		[[ ${C_ST[$i]} == ok && ${C_NAME[$i]} != *"|"* ]] || continue
		case $e:${C_ENG[$i]} in postgres:postgres | m*:mysql | m*:mariadb) list+="${list:+|}${C_NAME[$i]}" ;; esac
	done
	what="database $db"
	[[ -n $tbl ]] && what="table $tname of $db"
	term_open "Copy — $what"
	RETURN_SCAN=none
	form_new
	form_note "The data goes through this machine, from $CURN to the server you pick. Nothing of it is written to a file here."
	form_add cp_t "to server" pick "$cp_t" "only servers that answer" "$list"
	form_add cp_db "to database" text "$db" "made there when it does not exist"
	form_run Go cp_form_check || {
		term_close "cancelled"
		return
	}
	db_idx "$cp_t" || {
		term_close "no such server" "$RE"
		return
	}
	t=$CI CI=$s
	act_status "looking at both sides…"
	# Two connections can lead to one server: what they are called decides nothing.
	if ! cp_ident "$s" "$([[ $e == postgres ]] && printf '%s' "$db")"; then
		term_close "the source did not answer — nothing copied" "$RE"
		return
	fi
	src_id=$CPI
	cp_cluster "$s" "$db"
	src_cl=$CPC
	td=""
	[[ $e == postgres ]] && td=${C_DB[$t]}
	if ! cp_ident "$t" "$td"; then
		term_close "the target did not answer — nothing copied" "$RE"
		return
	fi
	if ((CPR)) || [[ ${C_ROLE[$t]} == replica ]]; then
		term_close "the target is a replica: it takes no changes" "$YE"
		return
	fi
	cp_cluster "$t" "$td"
	if [[ $cp_db == "$db" ]] && { [[ $src_id == "$CPI" ]] || [[ -n $src_cl && $src_cl == "$CPC" ]]; }; then
		printf '  %s and %s lead to the same server%s, and the database is the same.\n' "$CURN" "$cp_t" "$([[ $src_id == "$CPI" ]] || printf ' or its replica')"
		term_close "source and target are the same database — nothing copied" "$RE"
		return
	fi
	cp_tables "$s" "$db" || {
		term_close "the tables of the source cannot be read — nothing copied" "$RE"
		return
	}
	src_tabs=$CPT
	# Does the target database exist?
	if [[ $e == postgres ]]; then
		db_ql postgres "$cp_db"
		a="select 'E', count(*) from pg_database where datname=$QL;"
	else
		db_ql mysql "$cp_db"
		a="SELECT 'E', COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME=$QL;"
	fi
	db_qz "$t" "$td" "$a" || QZ=""
	case $'\n'$QZ in
	*$'\n''E|0'*) new=1 ;;
	*$'\n''E|1'*) ;;
	*)
		term_close "the databases of the target cannot be read — nothing copied" "$RE"
		return
		;;
	esac
	if ((new)); then
		db_ok_name "$cp_db" || {
			term_close "\"$cp_db\" does not exist there and is no plain name for a new one" "$YE"
			return
		}
	else
		cp_tables "$t" "$cp_db" || {
			term_close "the tables of the target cannot be read — nothing copied" "$RE"
			return
		}
		before=$CPT
		if [[ -n $tbl ]]; then
			if [[ $'\n'$before == *$'\n'"$tname"$'\n'* ]]; then rep=1; fi
			if [[ $e == postgres && $CPS != *$'\n'"${T_SCH[$tbl]}"$'\n'* ]]; then
				term_close "schema ${T_SCH[$tbl]} is missing in $cp_db — create it first (i on DATABASES)" "$YE"
				return
			fi
		else
			cp_common "$src_tabs" "$before"
			if ((CPN)); then
				printf '  %s of the tables are in %s / %s already:\n  %s\n\n  A whole database is not copied over them. Take a new name, or copy table by table.\n' "$CPN" "$cp_t" "$cp_db" "$CPL"
				term_close "nothing copied: $cp_db there holds the same tables" "$YE"
				return
			fi
		fi
	fi
	if [[ ${C_ENG[$t]} == mysql ]] && db_gen_bad "$s" "$db" "${tbl:+${T_NAME[$tbl]}}"; then
		printf '  There are generated columns. This mysqldump is the one of MariaDB and writes their values,\n  which MySQL refuses.\n'
		term_close "nothing copied — it needs MySQL's own client tools" "$YE"
		return
	fi
	# What will happen.
	printf '  from  %s / %s%s\n  to    %s / %s%s\n' "$CURN" "$db" "${tname:+ · $tname}" "$cp_t" "$cp_db" "$( ((new)) && printf ' (new)')"
	if [[ -n $tbl ]]; then a=$((${T_DATA[$tbl]:-0} + ${T_IDX[$tbl]:-0})); else a=${D_SIZE[$GI]:--1}; fi
	db_human "$a"
	printf '  size  about %s on the source\n\n' "$HB"
	if [[ $e == postgres ]]; then
		printf '  In one transaction: the target gets all of it or nothing. Owners and rights are not\n  copied%s.\n\n' "$([[ -n $tbl ]] && printf ', nor tables that a foreign key of it points to')"
	else
		printf '  MySQL has no transaction around a dump: if it stops half-way, what arrived stays in\n  the target. Accounts and rights are not copied, nor anything that\n  the source login may not see%s.\n\n' "$([[ -n $tbl ]] && printf ', nor tables that a foreign key of it points to')"
		[[ $e == "${C_ENG[$t]}" ]] || printf '  %sFrom %s to %s: types, collations or views one of them does not know stop it.%s\n\n' "$YE" "$e" "${C_ENG[$t]}" "$R"
	fi
	if ((rep)); then
		printf '  %s%s is in %s / %s already. To copy, that table there is dropped first, with all its rows.%s\n' "$YE" "$tname" "$cp_t" "$cp_db" "$R"
		[[ $e == postgres ]] || printf '  %sIf the copy then fails, the old table is gone too.%s\n' "$YE" "$R"
		db_typed "table" "$tname" || {
			term_close "nothing copied" "$YE"
			return
		}
	fi
	printf '  The target is %s%s / %s%s.\n' "$B" "$cp_t" "$cp_db" "$R"
	ask a "  Type it to start ($cp_t/$cp_db): "
	if [[ $a != "$cp_t/$cp_db" ]]; then
		term_close "the name did not match — nothing copied" "$YE"
		return
	fi
	if cp_prod "$t"; then
		ask a "  PROD: $cp_t matches the production names. Type its database again ($cp_db): "
		[[ $a == "$cp_db" ]] || {
			term_close "not confirmed — nothing copied" "$YE"
			return
		}
	fi
	prod_typed || {
		term_close "nothing copied" "$YE"
		return
	}
	printf '\n'
	if ((new)); then
		db_qi "$e" "$cp_db"
		db_show "$t" ""
		run_shown db_sql "$t" "$td" "CREATE DATABASE $QI;" || {
			term_close "could not create $cp_db — nothing copied" "$RE"
			return
		}
	fi
	if [[ $e == postgres ]]; then
		DB_SHOW="pg_dump -Fc ${tref:+-t $tref }-d $db ($CURN) | pg_restore --single-transaction $( ((rep)) && printf -- '--clean --if-exists ')-d $cp_db ($cp_t)"
		a=$tref
	else
		DB_SHOW="mysqldump $( ((rep)) || printf -- '--skip-add-drop-table ')$db${tbl:+ ${T_NAME[$tbl]}} ($CURN) | mysql $cp_db ($cp_t)"
		a=""
		[[ -n $tbl ]] && a=${T_NAME[$tbl]}
	fi
	run_shown cp_pipe "$s" "$db" "$t" "$cp_db" "$a" "$rep"
	((GATE_HIT)) && {
		term_close
		return
	}
	[[ $cp_t == "$CURN" ]] && RETURN_SCAN=det
	if ((RC == 0)); then
		a="copied to $cp_t / $cp_db"
		if [[ -n $tbl ]]; then
			act_status "counting the rows on both sides…"
			n1=""
			cp_rows "$s" "$([[ $e == postgres ]] && printf '%s' "$db")" "$tref" && n1=$CPN
			if [[ $e != postgres ]]; then
				db_qi mysql "$cp_db"
				tref=$QI
				db_qi mysql "${T_NAME[$tbl]}"
				tref+=".$QI"
			fi
			if cp_rows "$t" "$([[ $e == postgres ]] && printf '%s' "$cp_db")" "$tref" && [[ -n $n1 ]]; then
				printf '  rows: %s on the source now, %s in the copy\n' "$n1" "$CPN"
				[[ $n1 == "$CPN" ]] || a+=" — the source has $n1 rows now, the copy $CPN"
			else printf '  rows: not counted within %s s\n' "$DB_TMO"; fi
		elif cp_tables "$t" "$cp_db"; then
			cp_common "$src_tabs" "$CPT"
			i=$(printf '%s' "$src_tabs" | grep -c .)
			printf '  tables, views and sequences: %s of %s are there\n' "$CPN" "$i"
			((CPN == i)) || {
				term_close "not complete: $CPN of $i objects are in $cp_db — look at the output" "$RE"
				return
			}
		fi
		term_close "$a" "$GR"
		return
	fi
	if [[ $e == postgres ]]; then
		if ((new)); then
			printf '  The copy was rolled back. The new database %s on %s is empty and stays.\n' "$cp_db" "$cp_t"
		else printf '  The copy was rolled back: %s / %s is as it was.\n' "$cp_t" "$cp_db"; fi
	elif cp_tables "$t" "$cp_db"; then
		# What is there now and was not before.
		a=$(printf '%s=\n%s' "$before" "$CPT" | LC_ALL=C awk '$0 == "=" { two = 1; next } $0 == "" { next } !two { a[$0] = 1; next } !($0 in a)')
		printf '  It stopped half-way. In %s / %s are now, new and maybe incomplete:\n%s\n' "$cp_t" "$cp_db" "$(printf '%s\n' "${a:-(no table)}" | sed 's/^/    /')"
		((rep)) && [[ $'\n'$CPT != *$'\n'"$tname"$'\n'* ]] && printf '  %sThe old table %s was dropped before and is gone.%s\n' "$RE" "$tname" "$R"
	else
		printf '  %sWhat is left in %s / %s cannot be read: look there before you try again.%s\n' "$RE" "$cp_t" "$cp_db" "$R"
	fi
	term_close "the copy failed — see what is left in the target" "$RE"
}

# --- Rights ----------------------------------------------------------------------------------
gr_words() { # engine level text -> GW, the privileges; 1 when one is not known
	local lv=$2 x ok n=0 IFS=,
	local -a w
	GW=""
	x=${3#"${3%%[![:space:]]*}"}
	x=${x%"${x##*[![:space:]]}"}
	shopt -q nocasematch || {
		shopt -s nocasematch
		n=1
	}
	case $1:$lv:$x in
	*:*:all) GW="ALL PRIVILEGES" ;;
	postgres:database:read) GW="CONNECT" ;;
	postgres:database:write) GW="CONNECT, TEMPORARY" ;;
	postgres:schema:read) GW="USAGE" ;;
	postgres:schema:write) GW="USAGE, CREATE" ;;
	*:read) GW="SELECT" ;;
	*:write) GW="SELECT, INSERT, UPDATE, DELETE" ;;
	*)
		case $1:$lv in
		postgres:database) ok="CONNECT,CREATE,TEMPORARY,TEMP" ;;
		postgres:schema) ok="USAGE,CREATE" ;;
		postgres:*) ok="SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN" ;;
		*:database) ok="SELECT,INSERT,UPDATE,DELETE,CREATE,DROP,REFERENCES,INDEX,ALTER,CREATE VIEW,SHOW VIEW,TRIGGER,CREATE ROUTINE,ALTER ROUTINE,EXECUTE,EVENT,LOCK TABLES,CREATE TEMPORARY TABLES" ;;
		*) ok="SELECT,INSERT,UPDATE,DELETE,CREATE,DROP,REFERENCES,INDEX,ALTER,CREATE VIEW,SHOW VIEW,TRIGGER" ;;
		esac
		w=($x)
		for x in ${w[@]+"${w[@]}"}; do
			x=${x#"${x%%[![:space:]]*}"}
			x=${x%"${x##*[![:space:]]}"}
			# The word as it stands in the list, not as it was typed.
			local y hit=""
			for y in $ok; do [[ -n $x && $x == "$y" ]] && hit=$y; done
			[[ -n $hit ]] || {
				GW=""
				GBAD="\"$x\" is no right of this kind: $ok"
				break
			}
			GW+="${GW:+, }$hit"
		done
		;;
	esac
	((n)) && shopt -u nocasematch
	[[ -n $GW ]]
}

gr_level() { # the form's words -> GLV database | schema | tables | table | new
	case $gr_on in "the database"*) GLV=database ;; "the schema"*) GLV=schema ;; "all tables"*) GLV=tables ;; "one table") GLV=table ;; *) GLV=new ;; esac
}

gr_live() {
	gr_level
	FORM_NOTES=()
	if [[ $e == postgres ]]; then
		form_off gr_sch $([[ $GLV == database ]] && echo 1 || echo 0)
		form_off gr_own $([[ $GLV == new ]] && echo 0 || echo 1)
	fi
	form_off gr_tbl $([[ $GLV == table ]] && echo 0 || echo 1)
	GBAD=""
	gr_words "$e" "$GLV" "$gr_r" && form_note "$GW"
	case $e:$GLV in
	postgres:table | postgres:tables) form_note "To reach a table the role also needs USAGE on its schema (\"the schema\", read)." ;;
	postgres:new) form_note "Counts for tables that role makes from now on, not for those of others and not for the tables there are." ;;
	esac
	[[ $gr_who == PUBLIC* ]] && form_note "PUBLIC is every account of the server, also those made later."
	return 0
}

gr_check() {
	gr_level
	GBAD="name the rights"
	gr_words "$e" "$GLV" "$gr_r" || {
		form_bad gr_r "$GBAD"
		return 1
	}
	if [[ $e == postgres && $GLV != database && -z $gr_sch ]]; then
		form_bad gr_sch "a schema"
		return 1
	fi
	[[ $GLV != table || -n $gr_tbl ]] || {
		form_bad gr_tbl "a table"
		return 1
	}
	return 0
}

gr_my_db() { # db user host revoke(0|1) -> GDB, the database as GRANT needs it; GPR (1 = partial_revokes) ; GDB2, its second spelling when both are granted
	# There "_" and "%" are wildcards: my_app.* would also be myXapp.*. Backslashes make
	# them plain, except with partial_revokes, where they are plain already. A REVOKE has
	# to spell it as the GRANT did, so the server is asked.
	local l pr=OFF esc=$1 have="" both="" a b c
	esc=${esc//_/\\_}
	esc=${esc//%/\\%}
	db_ql mysql "$2"
	a=$QL
	db_ql mysql "$3"
	b=$QL
	db_ql mysql "$esc"
	c=$QL
	db_ql mysql "$1"
	db_qz "$CI" "" "SHOW VARIABLES LIKE 'partial_revokes';
SELECT 'G' FROM mysql.db WHERE User=$a AND Host=$b AND Db=$QL;
SELECT 'H' FROM mysql.db WHERE User=$a AND Host=$b AND Db=$c AND Db<>$QL;" || [[ -n $QZ ]] || return 1
	while IFS= read -r l; do
		case $l in "partial_revokes|ON"*) pr=ON ;; G*) have=plain ;; H*) both=1 ;; esac
	done <<<"$QZ"
	GDB=$esc GPR=0 GDB2=""
	[[ $pr == ON ]] && GDB=$1 GPR=1
	(($4)) && [[ $have == plain ]] && GDB=$1 && GDB2=${both:+$esc}
	return 0
}

do_grant() { # E on USERS : give or take rights
	local e u gr_do=grant gr_who="this account" gr_on gr_sch gr_tbl="" gr_r=read gr_own="" GLV GW GBAD GPR=0 GDB2="" on to sql sql2="" ok=0 own=0 kinds l
	need_cur || return
	e=${C_ENG[$CI]}
	case $e in postgres | mysql | mariadb) ;; *)
		toast "rights are edited on Postgres, MySQL and MariaDB" "$YE"
		return
		;;
	esac
	sel_gi || return
	sr_rw || return
	u=${U_NAME[$GI]}
	[[ -n $CURDB ]] || {
		toast "open a database first (DATABASES)" "$YE"
		return
	}
	gr_sch=${CURSCH:-public}
	gr_own=${C_CUSR[$CI]}
	term_open "Rights — $u on $CURN / $CURDB"
	RETURN_SCAN=none
	form_new
	form_add gr_do "do what" pick grant "" "grant|revoke"
	if [[ $e == postgres ]]; then
		form_add gr_who "for" pick "this account" "" "this account|PUBLIC (everybody)"
		kinds="the database|the schema|all tables of the schema|one table|new tables of the schema"
		form_add gr_on "on" pick "all tables of the schema" "" "$kinds"
		form_add gr_sch schema text "$gr_sch"
	else
		kinds="the database (all its tables)|one table"
		gr_on=${kinds%%|*}
		form_add gr_on "on" pick "$gr_on" "" "$kinds"
	fi
	form_add gr_tbl table text ""
	[[ $e == postgres ]] && form_add gr_own "made by" text "$gr_own" "the role whose new tables it is about"
	form_add gr_r rights text read "read · write · all · or names: SELECT, INSERT"
	form_run Next gr_check gr_live || {
		term_close "cancelled"
		return
	}
	gr_level
	gr_words "$e" "$GLV" "$gr_r"
	if [[ $e == postgres ]]; then
		db_qi postgres "$gr_sch"
		on=$QI
		case $GLV in
		database)
			db_qi postgres "$CURDB"
			on="DATABASE $QI"
			;;
		schema) on="SCHEMA $on" ;;
		tables) on="ALL TABLES IN SCHEMA $on" ;;
		table)
			db_qi postgres "$gr_tbl"
			on="TABLE $on.$QI"
			;;
		esac
		db_qi postgres "$u"
		to=$QI
		[[ $gr_who == PUBLIC* ]] && to=PUBLIC
		if [[ $GLV == new ]]; then
			db_qi postgres "$gr_own"
			sql="ALTER DEFAULT PRIVILEGES FOR ROLE $QI IN SCHEMA $on "
			on=TABLES
		else sql=""; fi
	else
		my_split "$u"
		if [[ $GLV == database ]]; then
			gr_my_db "$CURDB" "$MU_N" "$MU_H" $([[ $gr_do == revoke ]] && echo 1 || echo 0) || {
				term_close "the rights of the server cannot be read — nothing changed" "$RE"
				return
			}
			db_qi mysql "$GDB"
			on="$QI.*"
		else
			db_qi mysql "$CURDB"
			on=$QI
			db_qi mysql "$gr_tbl"
			on+=".$QI"
		fi
		db_ql mysql "$MU_N"
		to=$QL
		db_ql mysql "$MU_H"
		to+="@$QL"
		# A role of MariaDB has no host, and its name stands alone.
		[[ $e == mariadb && -z $MU_H ]] && db_qi mysql "$MU_N" && to=$QI
		sql=""
	fi
	if [[ $gr_do == grant ]]; then sql+="GRANT $GW ON $on TO $to;"; else sql+="REVOKE $GW ON $on FROM $to;"; fi
	if [[ -n $GDB2 ]]; then # each takes what was granted in its spelling, and fails when that is nothing
		db_qi mysql "$GDB2"
		sql2="REVOKE $GW ON $QI.* FROM $to;"
	fi
	printf '  %s\n\n' "$sql${sql2:+$'\n'  $sql2}"
	if [[ $to == PUBLIC ]]; then
		if [[ $gr_do == grant ]]; then
			printf '  %sPUBLIC is everybody: every account of this server gets it, also those made later.%s\n\n' "$YE" "$R"
		else
			printf '  %sEvery account that has this only through PUBLIC loses it, maybe your own.%s\n\n' "$YE" "$R"
			own=1
		fi
	elif ((U_SUPER[GI])); then
		if [[ $gr_do == grant ]]; then
			printf '  %s%s is a superuser: it may do all of this already. The grant changes nothing now, and\n  stays when the superuser right is taken away.%s\n\n' "$YE" "$u" "$R"
		elif ((GPR)); then printf '  %spartial_revokes is on: this takes the right away even from a superuser like %s.%s\n\n' "$YE" "$u" "$R"
		else printf '  %s%s is a superuser: a revoke does not stop it from anything.%s\n\n' "$YE" "$u" "$R"; fi
	fi
	if [[ $gr_do == revoke && $own == 0 ]]; then
		if [[ $u == "${C_CUSR[$CI]}" ]]; then own=1; elif [[ $e == postgres ]]; then
			# A role the login is a member of gives the login its rights.
			for ((l = 0; l < ${#U_NAME[@]}; l++)); do
				[[ ${U_NAME[$l]} == "${C_CUSR[$CI]}" && " ${U_MEMBER[$l]} " == *" $u "* ]] && own=1
			done
		elif db_qz "$CI" "" "SELECT CURRENT_ROLE();"; then # `name`@`host` on MySQL, the name on MariaDB
			[[ $QZ == *"\`$MU_N\`@\`$MU_H\`"* ]] && own=1
			[[ -z $MU_H && ${QZ%%$'\n'*} == "$MU_N" ]] && own=1
		fi
		((own)) && printf '  %sThis is a right of the login this tool uses (%s): it may lock itself out.%s\n' "$YE" "${C_CUSR[$CI]}" "$R"
		l="a role or a server-wide right"
		((GPR)) && l="a role"
		[[ $e == postgres ]] && l="PUBLIC, a membership or ownership"
		printf '  What %s gets through %s stays.\n\n' "$u" "$l"
	fi
	if ((own)); then
		l=$u
		[[ $to == PUBLIC ]] && l=PUBLIC
		db_typed "account" "$l" && prod_typed || {
			term_close "nothing changed" "$YE"
			return
		}
	elif ! confirm_yes "  Run it? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	RETURN_SCAN=det
	db_show "$CI" "$CURDB"
	l=""
	[[ $e == postgres ]] && l=$CURDB
	run_shown db_sql "$CI" "$l" "$sql" && ok=1
	[[ -n $sql2 ]] && run_shown db_sql "$CI" "$l" "$sql2" && ok=1
	if ((ok)); then
		[[ $gr_do == revoke && $e == postgres ]] && printf '  A revoke takes only what this login, or the owner it acts for, has granted. v shows what is left.\n'
		term_close "done — v shows the rights" "$GR"
	else term_close "the server refused it — nothing changed" "$RE"; fi
}

# --- One value of one row ------------------------------------------------------------------------
# Values never become SQL text: they go as hex digits, and the server decodes them.
re_hex() { # text -> RX, its bytes as hex digits
	local LC_ALL=C s=$1 i n x
	RX=""
	for ((i = 0; i < ${#s}; i++)); do
		printf -v n '%d' "'${s:i:1}"
		((n < 0)) && n=$((n + 256))
		printf -v x '%02x' "$((n & 255))"
		RX+=$x
	done
}

re_unhex() { # hex -> RT
	local i s=""
	for ((i = 0; i < ${#1}; i += 2)); do s+="\\x${1:i:2}"; done
	printf -v RT '%b' "$s"
}

re_val() { # engine type text -> RV, an SQL expression for the value; 1 when the text does not fit the type
	case $1:$2 in
	mysql:*int | mariadb:*int | mysql:decimal | mariadb:decimal | mysql:float | mariadb:float | mysql:double | mariadb:double | mysql:year | mariadb:year)
		# A number compared with text would be compared as a rounded double.
		[[ $3 =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || return 1
		RV=$3
		return 0
		;;
	esac
	re_hex "$3"
	case $1 in
	postgres) RV="convert_from(decode('$RX','hex'),'UTF8')::$2" ;;
	sqlite) RV="CAST(X'$RX' AS TEXT)" ;;
	*) RV="_utf8mb4 X'$RX'" ;;
	esac
	[[ -n $RX ]] || { [[ $1 == m* ]] && RV="''"; }
	return 0
}

re_columns() { # -> RC_N (names) RC_T (types) RC_NN (1 = not null) RC_G (1 = made by the server) RC_K (1 = key) ; 1 with REW
	local e=${C_ENG[$CI]} q k n t nn g p eng=""
	RC_N=() RC_T=() RC_NN=() RC_G=() RC_K=() REW=""
	case $e in
	postgres)
		db_ql postgres "$DR_REF"
		q="select 'C', a.attname, format_type(a.atttypid,-1), a.attnotnull::int, case when coalesce(to_jsonb(a)->>'attgenerated','')<>'' or coalesce(to_jsonb(a)->>'attidentity','')='a' then 1 else 0 end, case when exists (select 1 from pg_index i where i.indrelid=a.attrelid and i.indisprimary and a.attnum = any(i.indkey::int2[])) then 1 else 0 end from pg_attribute a where a.attrelid=$QL::regclass and a.attnum>0 and not a.attisdropped order by a.attnum;"
		;;
	sqlite)
		db_ql sqlite "${T_NAME[$GI]}"
		q="select 'C', name, lower(type), \"notnull\", hidden>0, pk>0 from pragma_table_xinfo($QL) order by cid;"
		;;
	*)
		db_ql mysql "${T_SCH[$GI]}"
		k=$QL
		db_ql mysql "${T_NAME[$GI]}"
		q="SELECT 'E', ENGINE FROM information_schema.TABLES WHERE TABLE_SCHEMA=$k AND TABLE_NAME=$QL;
SELECT 'C', COLUMN_NAME, DATA_TYPE, IS_NULLABLE='NO', EXTRA LIKE '% GENERATED%', COLUMN_KEY='PRI' FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=$k AND TABLE_NAME=$QL ORDER BY ORDINAL_POSITION;"
		;;
	esac
	db_qz "$CI" "$DR_DB" "$q" || {
		REW=${QZE%%$'\n'*}
		return 1
	}
	while IFS='|' read -r k n t nn g p; do
		p=${p%$'\r'}
		case $k in
		E) eng=$n ;;
		C)
			[[ $p == [01] && $g == [01] ]] || {
				REW="a column name holds a character this cannot handle"
				return 1
			}
			RC_N+=("$n") RC_T+=("$t") RC_NN+=("$nn") RC_G+=("$g") RC_K+=("$p")
			;;
		esac
	done <<<"$QZ"
	[[ " ${RC_K[*]:-} " == *" 1 "* ]] || REW="the table has no primary key, so one row cannot be named for certain"
	case $e in m*) [[ $eng == InnoDB ]] || REW="the table is ${eng:-of an unknown engine}: a wrong change could not be rolled back" ;; esac
	[[ -z $REW ]]
}

re_digest() { # -> RD, an expression over every column of the row zq_row
	local i e=${C_ENG[$CI]} c=""
	if [[ $e == postgres ]]; then
		RD="md5(zq_row::text)"
		return
	fi
	for ((i = 0; i < ${#RC_N[@]}; i++)); do
		db_qi "$e" "${RC_N[$i]}"
		if [[ $e == sqlite ]]; then c+="${c:+||','||}quote($QI)"; else c+="${c:+,}IFNULL(HEX(CAST($QI AS BINARY)),'-')"; fi
	done
	if [[ $e == sqlite ]]; then RD="hex($c)"; else RD="SHA2(CONCAT_WS(',',$c),256)"; fi
}

re_read() { # where-expression -> RO (old values as hex, "-" = NULL), ROD (the digest) ; 1 with REW
	local e=${C_ENG[$CI]} i sel="" l x
	for ((i = 0; i < ${#RC_N[@]}; i++)); do
		db_qi "$e" "${RC_N[$i]}"
		case $e in
		postgres) x="coalesce(encode(convert_to(left(zq_row.$QI::text,2001),'UTF8'),'hex'),'-')" ;;
		sqlite) x="ifnull(hex(substr(CAST($QI AS TEXT),1,2001)),'-')" ;;
		*) x="IFNULL(HEX(LEFT(CONVERT($QI USING utf8mb4),2001)),IF($QI IS NULL,'-',HEX('(binary)')))" ;;
		esac
		sel+=", $x"
	done
	re_digest
	local as="AS zq_row"
	db_qz "$CI" "$DR_DB" "SELECT 'R', $RD$sel FROM $DR_REF $as WHERE $1;" || {
		REW=${QZE%%$'\n'*}
		return 1
	}
	zv_bad
	RO=() ROD="" l=0
	while IFS= read -r x; do
		x=${x%$'\r'}
		[[ $x == R\|* ]] || continue
		l=$((l + 1))
		IFS='|' read -r -a RO <<<"${x#R|}"
	done <<<"$QZ"
	if [[ -n $ZE ]]; then REW=$ZE; elif ((l == 0)); then REW="no row has this key"; elif ((l > 1)); then REW="$l rows have this key"; else
		ROD=${RO[0]}
		RO=("${RO[@]:1}")
		[[ -n $ROD && $ROD != NULL && ${#ROD} -lt 200000 ]] || REW="the row is too large to compare"
	fi
	[[ -z $REW ]]
}

re_sql() { # column-index value-expression where -> RQ, the whole script
	local e=${C_ENG[$CI]} c
	db_qi "$e" "${RC_N[$1]}"
	c=$QI
	case $e in
	postgres)
		RQ="\\set QUIET on
begin;
set local statement_timeout='10s'; set local lock_timeout='3s';
with zq_u as (update $DR_REF as zq_row set $c = $2 where $3 and $RD = '$ROD' returning 1) select count(*) = 1 as zq_ok from zq_u \\gset
\\if :zq_ok
commit;
\\else
rollback;
do \$zq\$ begin raise exception 'nothing written: the row was changed or removed meanwhile'; end \$zq\$;
\\endif
\\echo one row changed"
		;;
	sqlite)
		# The UPDATE can hit one row at most (the full key); none is an error, which
		# ends the script before COMMIT.
		RQ=".timeout 3000
BEGIN IMMEDIATE;
UPDATE $DR_REF AS zq_row SET $c = $2 WHERE $3 AND $RD = '$ROD';
SELECT CASE changes() WHEN 1 THEN 'one row changed' ELSE abs(-9223372036854775807 - 1) END AS result;
COMMIT;"
		;;
	*)
		# No IF outside a procedure: a prepared statement commits, or names what went wrong.
		RQ="SET SESSION sql_mode=CONCAT(@@sql_mode,',STRICT_ALL_TABLES'), innodb_lock_wait_timeout=3, lock_wait_timeout=3;
START TRANSACTION;
UPDATE $DR_REF AS zq_row SET $c = $2 WHERE $3 AND $RD = '$ROD';
SET @zq_n = ROW_COUNT();
SET @zq_s = IF(@zq_n = 1, 'COMMIT', 'SELECT nothing_written_the_row_was_changed_or_removed_meanwhile');
PREPARE zq_p FROM @zq_s;
EXECUTE zq_p;
ROLLBACK;
SELECT 'one row changed' AS result;"
		;;
	esac
}

re_edit() { # on the open screen; DR_* of do_data : change one value of one row -> RMSG
	local e=${C_ENG[$CI]} i v w="" ws="" c=-1 x old oldn=0 t new RV RX RT shown
	RMSG="nothing changed"
	if [[ ${T_KIND[$GI]} == [vm] ]]; then
		RMSG="a view has no rows of its own to change"
		return
	fi
	((DB_READONLY)) && {
		RMSG="read-only mode (W) — nothing is changed"
		return
	}
	act_status "reading the columns…"
	re_columns || {
		RMSG=$REW
		return
	}
	printf '  One value of one row of %s. Which row?\n\n' "$DR_REF"
	for ((i = 0; i < ${#RC_N[@]}; i++)); do
		((RC_K[i])) || continue
		ask v "  ${RC_N[$i]} = "
		[[ -n $v ]] || return
		db_qi "$e" "${RC_N[$i]}"
		re_val "$e" "${RC_T[$i]}" "$v" || {
			RMSG="${RC_N[$i]} takes a number"
			return
		}
		w+="${w:+ AND }zq_row.$QI = $RV"
		ws+="${ws:+ AND }$QI = '$v'"
	done
	act_status "reading the row…"
	re_read "$w" || {
		ctl_clean RMSG "$REW"
		return
	}
	printf '\n'
	for ((i = 0; i < ${#RC_N[@]}; i++)); do
		if [[ ${RO[$i]:-} == - ]]; then RT="(null)"; else re_unhex "${RO[$i]:-}"; fi
		ctl_clean x "${RC_N[$i]}"
		ctl_clean RT "$RT"
		x="$x  $RT"
		((${#x} > COLS - 6)) && x="${x:0:COLS-7}…"
		printf '  %s%s%s\n' "$( ((RC_K[i])) && printf '%s' "$DI")" "$x" "$R"
	done
	printf '\n'
	ask v "  which column? "
	for ((i = 0; i < ${#RC_N[@]}; i++)); do [[ ${RC_N[$i]} == "$v" ]] && c=$i; done
	if ((c < 0)); then
		[[ -n $v ]] && RMSG="no column named $v"
		return
	fi
	t=${RC_T[$c]}
	if ((RC_K[c])); then RMSG="$v is a part of the key: that would make it another row"; elif ((RC_G[c])); then RMSG="the server fills $v itself"; else
		case $t in
		bytea | *blob* | *binary | bit | '"bit"' | geometry | point | polygon | linestring | vector | tsvector | '') RMSG="a value of type ${t:-none} is not edited here — R runs an UPDATE" ;;
		*) RMSG="" ;;
		esac
	fi
	[[ -z $RMSG ]] || return
	RMSG="nothing changed"
	if [[ ${RO[$c]:-} == - ]]; then old="" oldn=1; else
		re_unhex "${RO[$c]:-}"
		old=$RT
	fi
	if ((${#old} > 2000)) || [[ $old == *[[:cntrl:]]* ]]; then
		RMSG="this value is long or has several lines — R runs an UPDATE"
		return
	fi
	printf '  %sTab takes the old value to edit it. \\N is NULL, "" an empty text, nothing keeps it.%s\n' "$DI" "$R"
	if ((oldn)); then cs_edit "$v (now NULL)" ""; else cs_edit "$v" "$old"; fi || return
	new=$AE_VAL
	[[ -n $new ]] || return
	if [[ $new == '\N' ]]; then
		((oldn)) && return
		((RC_NN[c])) && {
			RMSG="$v may not be NULL"
			return
		}
		RV=NULL shown=NULL
	else
		[[ $new == '""' ]] && new=""
		((! oldn)) && [[ $new == "$old" ]] && return
		re_val "$e" "$t" "$new" || {
			RMSG="$v takes a number"
			return
		}
		db_ql sqlite "$new"
		shown=$QL
	fi
	re_sql "$c" "$RV" "$w"
	db_qi "$e" "$v"
	db_ql sqlite "$old"
	x=$QL
	((oldn)) && x=NULL
	ctl_clean shown "UPDATE $DR_REF SET $QI = $shown WHERE $ws;"
	ctl_clean x "$x"
	printf '\n  %s\n  %swas: %s. It is written only if no column of the row changed since it was read,\n  and only if exactly one row is hit. Triggers of the table run as with any change.%s\n\n' "$shown" "$DI" "$x" "$R"
	confirm_yes "  Change it on $CURN / $CURDB? [y/N] " || return
	# The log gets the statement without the values.
	db_show "$CI" "$CURDB" "UPDATE $DR_REF SET $QI = … WHERE (the key) AND (the row is unchanged);"
	run_shown db_sql "$CI" "$DR_DB" "$RQ"
	if ((GATE_HIT)); then
		RMSG=$TOAST
	elif ((RC == 0)); then
		RMSG="✔ one row changed"
	else
		RMSG="✖ nothing was written"
		printf '  Nothing was written. Without another reason above, somebody changed or removed\n  the row meanwhile%s.\n\n' "$([[ $e == sqlite ]] && printf ' ("integer overflow" stands for that)')"
		ask x "  Enter goes back to the rows "
	fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	printf 'change.sh is a part of the db tool: start run.sh\n' >&2
	exit 1
fi
