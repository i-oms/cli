#!/usr/bin/env bash
# ============================================================================
#  lib/runbooks.sh — runbooks: a list of steps, walked one by one
#
#  For cli.sh only (`toolbox runbook`, `R` in the toolbox). Needs lib/tui.sh
#  (the action screens) and lib/util.sh (ut_trust_*). Sourcing it draws nothing.
#
#  A runbook is runbooks/NAME.md (docs/guide.md "Runbooks"):
#
#      # Title
#      A description, any lines.
#
#      1. A step in words
#      2. `one command line`
#
#  A step is one line; a command stands alone in backticks and holds none itself.
#  Anything else after the first step is reported with its line number, never
#  guessed at, and a runbook with such a line does not run.
#
#    rb_scan           every runbook -> RB_N RB_S RB_T (name, state, title), RB_NOTE
#    rb_take NAME      a private copy of the file, its trust and its steps; only
#                      that copy is shown, confirmed and run, so nothing can
#                      change between the check and the run
#    rb_walk NAME      the walk itself, on an action screen or on the terminal
#    rb_cli ARGS…      `toolbox runbook …`
#    rb_screen         the list in the toolbox
#
#  Bash 3.2-safe.
# ============================================================================

if [[ -n ${_RB_LIB_LOADED:-} ]]; then return 0; fi
_RB_LIB_LOADED=1
RB_DIR=${RUNBOOKS_DIR:-$ROOT/runbooks}
RB_STATE=${RUNBOOKS_STATE:-$ROOT/state/runbooks} # one trust record per runbook
RB_N=() RB_S=() RB_T=() RB_NOTE="" RB_SEL=0
RB_TITLE="" RB_DESC=() RB_KIND=() RB_TEXT=() RB_BAD=()
RB_FILE="" RB_REC="" RB_COPY="" RB_TRUST="" # ok | new | changed

# --- Reading ------------------------------------------------------------------
rb_path() { # name -> RB_FILE, RB_REC ; 1 = not a name a runbook can have
	local re='^(examples/)?[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
	[[ $1 =~ $re ]] || return 1
	RB_FILE=$RB_DIR/$1.md
	RB_REC=$RB_STATE/$1.trust
}

rb_ctl() { # text : 0 = it holds a control character (C0, DEL or C1), seen as bytes
	local LC_ALL=C
	[[ $1 == *[[:cntrl:]]* || $1 == *$'\xc2'[$'\x80'-$'\x9f']* ]]
}

rb_hidden() { # text : 0 = invisible or reordering characters: a command would not read as it runs
	local LC_ALL=C
	[[ $1 == *$'\xe2\x80'[$'\x8b'-$'\x8f'$'\xa8'-$'\xae']* || $1 == *$'\xe2\x81'[$'\xa0'-$'\xaf']* ||
		$1 == *$'\xef\xbb\xbf'* || $1 == *$'\xc2\xad'* ]]
}

rb_bad() { # line-number why [text]
	local t=${3:-}
	rb_hidden "$t" && t=""
	RB_BAD+=("line $1: $2${t:+: ${t:0:60}}")
}

rb_parse() { # file -> RB_TITLE RB_DESC RB_KIND (t text, c command) RB_TEXT RB_BAD
	local l t n=0 want=1 begun=0
	local step='^([0-9]{1,3})\. +(.*)$' like='^[[:space:]]*[0-9]+[.)]([[:space:]`]|$)'
	RB_TITLE="" RB_DESC=() RB_KIND=() RB_TEXT=() RB_BAD=()
	while IFS= read -r l || [[ -n $l ]]; do
		n=$((n + 1))
		if ((n > 1000)); then
			rb_bad "$n" "a runbook has at most 1000 lines"
			break
		fi
		l=${l%$'\r'}
		((n == 1)) && l=${l#$'\xef\xbb\xbf'} # Notepad's mark
		if rb_ctl "${l//$'\t'/ }"; then
			rb_bad "$n" "it holds a control character"
			want=0 # was it a step? Any number may follow
			continue
		fi
		t=${l//$'\t'/ }
		t=${t%"${t##*[! ]}"}
		if [[ -z $RB_TITLE && -n $t ]]; then
			if [[ $t == "# "*[!\ ]* ]]; then
				RB_TITLE=${t#\# }
				continue
			fi
			RB_TITLE="(no title)"
			rb_bad "$n" "a runbook starts with its title, \"# TITLE\""
		fi
		if [[ $t =~ $step ]]; then
			begun=1
			((want == 0 || 10#${BASH_REMATCH[1]} == want)) || rb_bad "$n" "step ${BASH_REMATCH[1]} stands where step $want belongs"
			want=$((10#${BASH_REMATCH[1]} + 1))
			t=${BASH_REMATCH[2]}
			if [[ $t != '`'* ]]; then
				RB_KIND+=(t) RB_TEXT+=("$t")
				continue
			fi
			t=${t#?}
			if [[ $t != *'`' ]]; then
				rb_bad "$n" "a command stands alone in backticks, nothing after it" "\`$t"
				continue
			fi
			t=${t%?}
			if [[ $t == *'`'* ]]; then
				rb_bad "$n" "no backtick inside a command, write \$(...)" "$t"
			elif [[ -z ${t// /} ]]; then
				rb_bad "$n" "an empty command"
			elif [[ $l == *'`'*$'\t'*'`'* ]]; then
				rb_bad "$n" "a tab in a command, write spaces" "$t"
			elif rb_hidden "$t"; then
				rb_bad "$n" "the command holds invisible characters"
			elif ((${#t} > 4000)); then
				rb_bad "$n" "a command has at most 4000 characters"
			else RB_KIND+=(c) RB_TEXT+=("$t"); fi
		elif [[ -z $t ]]; then
			((begun || ${#RB_DESC[@]} == 0)) || RB_DESC+=("")
		elif [[ $t =~ $like ]]; then
			begun=1
			rb_bad "$n" "a step is \"N. text\" or \"N. \`command\`\", from the start of the line" "$t"
		elif [[ $t == '```'* ]]; then
			rb_bad "$n" "no code blocks, a command is a step of its own"
		elif [[ $t == '#'* ]]; then
			rb_bad "$n" "one title only" "$t"
		elif ((begun)); then
			rb_bad "$n" "not a step (a step is one line)" "$t"
		else RB_DESC+=("$t"); fi
	done <"$1"
	[[ -n $RB_TITLE ]] || RB_TITLE="(no title)"
	n=${#RB_DESC[@]}
	((n)) && [[ -z ${RB_DESC[n - 1]} ]] && RB_DESC=("${RB_DESC[@]:0:n-1}")
	((${#RB_KIND[@]} || ${#RB_BAD[@]})) || RB_BAD=("there are no steps")
	return 0
}

rb_trust() { # file : -> RB_TRUST of its content against RB_REC
	RB_TRUST=ok
	ut_trust_ok "$1" "$RB_REC" && return 0
	RB_TRUST=new
	[[ -e $RB_REC ]] && RB_TRUST=changed
	return 0
}

rb_scan() { # -> RB_N RB_S RB_T, RB_NOTE
	local f n x=0
	RB_N=() RB_S=() RB_T=() RB_NOTE=""
	for f in "$RB_DIR"/*.md "$RB_DIR"/examples/*.md; do
		[[ -f $f ]] || continue
		n=${f#"$RB_DIR"/}
		n=${n%.md}
		rb_path "$n" || {
			x=$((x + 1))
			continue
		}
		RB_N+=("$n")
		RB_TITLE="(not readable)" RB_BAD=() RB_TRUST=broken
		if [[ -r $f ]]; then
			rb_parse "$f"
			rb_trust "$f"
			((${#RB_BAD[@]})) && RB_TRUST=broken
		fi
		RB_S+=("$RB_TRUST") RB_T+=("$RB_TITLE")
	done
	((x)) && RB_NOTE="$x left out: a file name is letters, digits, . _ - and ends in .md"
	return 0
}

rb_take() { # name -> RB_COPY, RB_TRUST and the steps ; 1 = said why not
	RB_COPY=""
	if ! rb_path "$1" || [[ ! -f $RB_FILE ]]; then
		ctl_clean RB_NOTE "there is no runbook \"$1\""
	elif ! bg_dir || ! cp -- "$RB_FILE" "$BG_DIR/runbook.$((ACT_SEQ += 1))" 2>/dev/null; then
		RB_NOTE="cannot read $RB_FILE"
	else
		RB_COPY=$BG_DIR/runbook.$ACT_SEQ
		rb_parse "$RB_COPY"
		rb_trust "$RB_COPY"
		return 0
	fi
	return 1
}

# --- Showing ------------------------------------------------------------------
rb_wrap() { # prefix text : cut into lines of the window, so that nothing is hidden
	local w=$((COLS - ${#1} - 4)) t=$2 p=$1 c
	((w < 10)) && w=10
	while :; do
		c=${t:0:w}
		# Text breaks at a space; a command is cut anywhere, so that it stays exact.
		((${#t} > w)) && [[ $1 != *'$ ' && $c == *[!\ ]\ * ]] && c="${c% *} "
		printf '  %s%s\n' "$p" "$c"
		t=${t:${#c}}
		[[ -n $t ]] || break
		spaces_to p "${#1}"
	done
}

rb_text() { # the runbook of rb_take or rb_parse in full
	local i p
	printf '\n'
	rb_wrap "" "$RB_TITLE"
	printf '\n'
	for ((i = 0; i < ${#RB_DESC[@]}; i++)); do rb_wrap "" "${RB_DESC[i]}"; done
	((${#RB_DESC[@]})) && printf '\n'
	for ((i = 0; i < ${#RB_KIND[@]}; i++)); do
		printf -v p '%3d. ' "$((i + 1))"
		[[ ${RB_KIND[i]} == c ]] && p+='$ '
		rb_wrap "$p" "${RB_TEXT[i]}"
	done
	((${#RB_BAD[@]})) || return 0
	printf '\n  It does not run until these lines are right:\n'
	for ((i = 0; i < ${#RB_BAD[@]}; i++)); do rb_wrap "" "${RB_BAD[i]}"; done
}

rb_took() { # seconds -> RB_TM
	if (($1 < 60)); then RB_TM="${1}s"; else RB_TM="$(($1 / 60))m $(($1 % 60))s"; fi
}

# --- Asking and running ---------------------------------------------------------
rb_flush() { # drop what was typed while a command ran: it must not answer the next question
	local s
	[[ -t 0 ]] || return 0
	s=$(stty -g 2>/dev/null) || return 0
	stty -icanon -echo min 0 time 0 2>/dev/null
	dd bs=4096 count=1 >/dev/null 2>&1
	stty "$s" 2>/dev/null
}

rb_ask() { # c|t label -> 0 run it / next, 1 skip, 2 stop, 3 the window changed: show the step again
	local a
	rb_flush
	if ((! ACT_ON)); then
		while :; do
			if [[ $1 == c ]]; then
				printf '  Run it? [y run, s skip, q stop] '
			else printf '  Done? [Enter next, q stop] '; fi
			IFS= read -r a || return 2
			case $1$a in
			c[yY] | c[yY]es | t | t[yY]) return 0 ;;
			c[sSnN]) return 1 ;;
			?[qQ]) return 2 ;;
			esac
		done
	fi
	ACT_VIEWED=0
	printf '\e7'
	act_raw
	act_chrome
	rb_key "$1" "$2"
	a=$?
	printf '\e8'
	act_cooked
	return "$a"
}

rb_key() { # c|t label : the dock of rb_ask, until one of its keys comes
	local l k r="" EV_TICK=0
	act_fit l "$2"
	if [[ $1 == c ]]; then act_fit k "y run it · s skip · q stop here"; else act_fit k "Enter next · q stop here"; fi
	while [[ -z $r ]]; do
		act_dock "$B$l$R" "" "$DI$k$R"
		read_ev || EV=ESC
		case $1:$EV in
		c:KEY:[yY] | t:KEY:[yY] | t:ENTER) r=0 ;;
		c:KEY:[sSnN]) r=1 ;;
		?:KEY:[qQ] | ?:ESC | ?:CTRLC) r=2 ;;
		?:RESIZE)
			act_resized
			r=3
			;;
		esac
	done
	return "$r"
}

rb_run() { # command -> RC, RB_TM ; the command keeps the terminal
	local t=$SECONDS
	((ACT_ON)) || trap ':' INT # Ctrl-C ends the command, not the walk
	run_shown "$BASH" -c "$1"  # cmd_label (cli.sh) prints and logs the command alone
	((ACT_ON)) || trap - INT
	rb_took $((SECONDS - t))
	if ((ACT_ON)); then
		# It may have been a full-screen program: back to our screen and margins, and
		# to the last row, since nobody knows where it left the cursor.
		printf '\e[0m\e[?1047h'
		((WINCHED)) && WINCHED=0 && refresh_size
		act_chrome
		printf '\e[%s;1H' "$ACT_BOT"
		act_cooked
	fi
	[[ -n $GATE ]] || printf '  %sexit code %s, took %s%s\n' "$DI" "$RC" "$RB_TM" "$R"
	return "$RC"
}

rb_confirm() { # show the copy in full and ask ; 0 = it may run from now on
	if ((${#RB_BAD[@]})); then
		page rb_text
		RB_NOTE="${#RB_BAD[@]} line(s) to correct first"
		return 1
	fi
	rb_text | act_list
	printf '\n'
	if [[ $RB_TRUST == new ]]; then say "It was not confirmed on this machine yet."; else say "It changed since it was confirmed."; fi
	RB_NOTE="not confirmed: it does not run"
	rb_flush
	confirm_yes "  Let it run from now on, until the file changes? [y/N] " || return 1
	gate "confirm $RB_FILE" || return 1
	[[ $RB_STATE != "$ROOT/state/"* ]] || state_dir
	if ! (umask 077 && ut_trust_save "$RB_COPY" "$RB_REC" && own_like -R "$RB_STATE"); then
		RB_NOTE="cannot write $RB_REC"
		return 1
	fi
	RB_NOTE="confirmed" RB_TRUST=ok
}

rb_walk() { # name -> RB_NOTE ; 0 = to the end, 1 = stopped, refused or a step failed
	local ACT_TOOL=runbook i n k a rc=0 last=0 ran=0 skip=0 sum="" auto=0 show l
	RB_NOTE="nothing was run"
	[[ $GATE != ro ]] || {
		gate "run the runbook $1"
		return 1
	}
	rb_take "$1" || return 1
	if [[ $GATE == dry ]] && ((${#RB_BAD[@]} == 0)); then
		[[ $RB_TRUST == ok ]] || say "Not confirmed yet: a real run asks for that first."
		((ACT_ON)) || auto=1 # nothing runs, so nothing has to be asked
	elif [[ $RB_TRUST != ok ]] || ((${#RB_BAD[@]})); then
		rb_confirm || return 1
	fi
	n=${#RB_KIND[@]}
	((ACT_ON)) && printf '\e[%s;1H' "$ACT_BOT" # the walk grows from the last row, as rb_run leaves it
	printf '\n'
	rb_wrap "" "$RB_TITLE"
	for ((i = 0; i < ${#RB_DESC[@]}; i++)); do rb_wrap "" "${RB_DESC[i]}"; done
	for ((i = 0; i < n; i++)); do
		k=${RB_KIND[i]} show=1
		while :; do
			if ((show)); then
				printf '\n  %sStep %s of %s%s\n' "$B" "$((i + 1))" "$n" "$R"
				l=""
				[[ $k == c ]] && l='$ '
				if ((auto)) && [[ $k == c ]]; then
					: # run_shown prints it
				elif ((${#RB_TEXT[i]} > 2 * (COLS - 8))); then
					rb_wrap "$l" "${RB_TEXT[i]}" | act_list
				else rb_wrap "$l" "${RB_TEXT[i]}"; fi
			fi
			show=0 a=0
			if ((! auto)); then
				if [[ $k == c ]]; then l="Step $((i + 1)) of $n: run this command?"; else l="Step $((i + 1)) of $n: done?"; fi
				rb_ask "$k" "$l"
				a=$?
			fi
			((a == 3)) && show=1 && continue
			# A yes to a command on a production machine also needs its name.
			((a == 0 && ! auto)) && [[ $k == c ]] && ! prod_typed && continue
			break
		done
		((a == 2)) && break
		[[ $k == c ]] || continue
		if ((a == 1)); then
			skip=$((skip + 1))
			sum+=", step $((i + 1)) skipped"
			say "skipped"
			continue
		fi
		ran=$((ran + 1)) last=0
		rb_run "${RB_TEXT[i]}" || last=$?
		sum+=", step $((i + 1)) exit $last $RB_TM"
		((last)) || continue
		rc=1
		rb_flush
		if ((i + 1 < n)) && ! confirm_yes "  The step failed. Go on with the next one? [y/N] "; then
			a=2
			break
		fi
	done
	if [[ $GATE == dry ]]; then
		RB_NOTE="dry run: $ran of $n steps would run a command, nothing was run"
		return 0
	fi
	RB_NOTE="$ran run, $skip skipped"
	if ((a == 2)); then
		rc=1
		RB_NOTE="stopped at step $((i + 1)) of $n: $RB_NOTE"
	elif ((rc)); then
		RB_NOTE="at the end, not every step worked: $RB_NOTE"
	else RB_NOTE="done: $RB_NOTE"; fi
	# The log line of a command has no room for its time, so it stands here.
	k=$rc
	((a == 2 && last == 0)) && k=-
	[[ -z $sum ]] || act_log "$k" "runbook $1: ${sum#, }$( ((a == 2)) && printf ', stopped at step %s' "$((i + 1))")"
	return "$rc"
}

# --- toolbox runbook … -----------------------------------------------------------
rb_usage() {
	cat <<'USAGE'
Usage: ./cli.sh runbook [list | show NAME | run NAME | trust NAME]

Runbooks are lists of steps in runbooks/NAME.md. A step is one line, text or a
command:

  # Title
  What it is for.

  1. Tell the others that the site goes down
  2. `df -h`

  list         the runbooks and their state (the default)
  show NAME    the runbook as it is read, with the lines that are wrong
  run NAME     walk it: each command is shown and runs only when you type y.
               Needs a terminal; there is no flag that answers for you.
  trust NAME   confirm a new or changed runbook without running it

State: ready; new or changed = run shows it in full and asks first; broken = a
line cannot be read, it does not run.
Exit code: 0 done, 1 stopped, refused or a step failed, 2 wrong use.
USAGE
}

rb_cli() { # [list | show | run | trust] [NAME]
	local cmd=${1:-list} i w=4 rc=0 n=2
	case $cmd in
	-h | --help | help)
		rb_usage
		return 0
		;;
	list) n=1 ;;
	esac
	case $cmd in list | show | run | trust) ;; *) n=-1 ;; esac
	if (($# > n || ($# < n && n == 2))); then
		rb_usage >&2
		return 2
	fi
	load_settings # PROD and read-only mode
	set +u        # as in the tools, colours that are not set are empty
	if [[ -t 1 ]]; then
		detect_colors
		refresh_size
	fi
	if [[ $cmd == list ]]; then
		rb_scan
		if ((${#RB_N[@]} == 0)); then
			printf '\n  No runbooks in %s.\n' "$RB_DIR"
		else
			for n in "${RB_N[@]}"; do ((${#n} > w)) && w=${#n}; done
			printf '\n  %-*s  %-7s  %s\n  %-*s  %-7s  %s\n' "$w" NAME STATE TITLE "$w" "----" "-----" "-----"
			for ((i = 0; i < ${#RB_N[@]}; i++)); do
				printf '  %-*s  %-7s  %s\n' "$w" "${RB_N[i]}" "${RB_S[i]/#ok/ready}" "${RB_T[i]}"
			done
		fi
		[[ -z $RB_NOTE ]] || printf '\n  %s\n' "$RB_NOTE"
		printf '\n'
		return 0
	fi
	n=${2%.md}
	if ! rb_path "$n" || [[ ! -f $RB_FILE ]]; then
		ctl_clean n "$n"
		printf 'runbook: there is no "%s" (see: runbook list)\n' "$n" >&2
		return 2
	fi
	trap bg_cleanup EXIT
	if [[ $cmd != show && -z $GATE && ! (-t 0 && -t 1) ]]; then
		printf 'runbook: %s asks questions and needs a terminal; nothing was done\n' "$cmd" >&2
		return 2
	fi
	if [[ $cmd == run ]]; then
		rb_walk "$n" || rc=1
	elif ! rb_take "$n"; then
		rc=1
	elif [[ $cmd == show ]]; then
		rb_text
		((${#RB_BAD[@]} == 0)) || rc=1
		RB_NOTE=""
	elif [[ $RB_TRUST == ok ]] && ((${#RB_BAD[@]} == 0)); then
		RB_NOTE="already confirmed"
	elif [[ -n $GATE ]]; then
		gate "confirm $RB_FILE"
		cli_gate_rc || rc=1
		RB_NOTE=""
	else rb_confirm || rc=1; fi
	if [[ -n $RB_NOTE ]]; then
		if ((rc)); then printf '\n  runbook: %s\n\n' "$RB_NOTE" >&2; else printf '\n  %s\n\n' "$RB_NOTE"; fi
	else printf '\n'; fi
	return "$rc"
}

# --- The screen ---------------------------------------------------------------
rb_pick() { # -> RB_SEL, RB_ACT ; 1 = back
	local top=0 n=${#RB_N[@]} h w i y b t s c l EV_TICK=0
	RB_ACT=""
	act_raw
	act_chrome
	while :; do
		h=$((ACT_BOT - ACT_TOP + 1)) w=$((COLS - 40))
		((w < 1)) && w=1
		((RB_SEL >= n)) && RB_SEL=$((n - 1))
		((RB_SEL < 0)) && RB_SEL=0
		((RB_SEL < top)) && top=$RB_SEL
		((RB_SEL >= top + h)) && top=$((RB_SEL - h + 1))
		if ((BASH_VERSINFO[0] < 4)) || ! read -t 0; then
			b=$'\e[?7l'
			for ((i = 0; i < h; i++)); do
				b+=$'\e['"$((ACT_TOP + i));1H"
				if ((top + i < n)); then
					s=${RB_S[top + i]} c=$YE
					case $s in ok) s=ready c=$GR ;; broken) c=$RE ;; esac
					printf -v t '%-24s ' "${RB_N[top + i]:0:24}"
					printf -v s '%-8s' "$s"
					l="$TX$t$R$c$s$R $DI${RB_T[top + i]:0:w}$R"
					if ((top + i == RB_SEL)); then b+=" $A▌$R $l"; else b+="   $l"; fi
				elif ((n == 0 && i == 0)); then
					act_fit t "no runbooks yet, i makes one"
					b+="  $DI$t$R"
				fi
				b+=$'\e[K'
			done
			printf '%s\e[?7h' "$b"
			act_fit t "${RB_NOTE:-$n shown}"
			act_fit l "Enter run · v view · i new · e edit · d delete · r rescan · Esc back"
			act_dock "${B}Runbooks$R" "$DI$t$R" "$DI$l$R"
		fi
		read_ev || return 1
		case $EV in
		UP | KEY:k) RB_SEL=$((RB_SEL - 1)) ;;
		DOWN | KEY:j) RB_SEL=$((RB_SEL + 1)) ;;
		MOUSE:64*) RB_SEL=$((RB_SEL - 3)) ;;
		MOUSE:65*) RB_SEL=$((RB_SEL + 3)) ;;
		MOUSE:0\;*M)
			y=${EV%M}
			y=${y##*;}
			i=$((top + y - ACT_TOP))
			((y >= ACT_TOP && y <= ACT_BOT && i < n)) || continue
			((i == RB_SEL)) && RB_ACT=run && return 0
			RB_SEL=$i
			;;
		PGUP) RB_SEL=$((RB_SEL - h)) ;;
		PGDN) RB_SEL=$((RB_SEL + h)) ;;
		HOME | KEY:g) RB_SEL=0 ;;
		END | KEY:G) RB_SEL=$((n - 1)) ;;
		ENTER | KEY:o) RB_ACT=run ;;
		KEY:v) RB_ACT=view ;;
		KEY:e) RB_ACT=edit ;;
		KEY:d) RB_ACT=delete ;;
		KEY:i) RB_ACT=new ;;
		KEY:r) RB_ACT=scan ;;
		RESIZE) act_resized ;;
		ESC | CTRLC | KEY:q | KEY:b) return 1 ;;
		esac
		((n)) || case $RB_ACT in run | view | edit | delete) RB_ACT="" ;; esac
		[[ -z $RB_ACT ]] || return 0
	done
}

rb_edit() { # name : in the editor, then its confirmation -> RB_NOTE ; 1 = not as wanted
	RB_NOTE="unchanged"
	rb_path "$1"
	edit_file "$RB_FILE"
	case $? in
	1) return 0 ;;
	2)
		RB_NOTE="could not open the editor"
		return 1
		;;
	esac
	rb_take "$1" || return 1
	[[ $RB_TRUST == ok ]] || rb_confirm
}

rb_new() { # -> RB_NOTE, RB_NEW ; 1 = not made
	local n=""
	RB_NEW=""
	ask n "  Name (letters, digits, . _ -): "
	n=${n%.md}
	RB_NOTE="nothing was made"
	[[ -n $n ]] || return 1
	if [[ $n == */* ]] || ! rb_path "$n"; then
		RB_NOTE="not a name: letters, digits, . _ - and at most 64"
		return 1
	fi
	if [[ -e $RB_FILE || -L $RB_FILE ]]; then
		RB_NOTE="$n exists already, e edits it"
		return 1
	fi
	gate "write $RB_FILE" || return 1
	rm -f -- "$RB_REC" 2>/dev/null # of an older one with this name
	if ! mkdir -p -- "$RB_DIR" 2>/dev/null || ! (
		set -C
		printf '%s\n' "# $n" "What it is for, and when to use it." "" \
			"1. A step in words: what to do or to look at" "2. \`date\`" >"$RB_FILE"
	) 2>/dev/null; then
		RB_NOTE="cannot write $RB_FILE"
		return 1
	fi
	RB_NEW=$n
	act_log 0 "new runbook $n"
	rb_edit "$n" || return 1
	[[ $RB_NOTE != unchanged ]] || RB_NOTE="$n made"
}

rb_do() { # RB_ACT on the selected runbook -> RB_NOTE ; 1 = shown as a failure
	local ACT_TOOL=runbook n=${RB_N[RB_SEL]:-}
	case $RB_ACT in
	run) rb_walk "$n" ;;
	view)
		rb_take "$n" || return 1
		page rb_text
		RB_NOTE=""
		;;
	new) rb_new ;;
	edit)
		if [[ $n == examples/* ]]; then
			RB_NOTE="examples belong to the toolbox: i makes a runbook of your own"
			return 1
		fi
		rb_edit "$n"
		;;
	delete)
		RB_NOTE="examples belong to the toolbox and stay"
		[[ $n != examples/* ]] || return 1
		RB_NOTE="$n was kept"
		rb_path "$n"
		confirm_yes "  Delete the runbook $n? [y/N] " || return 0
		run_shown rm -f -- "$RB_FILE" || return 1
		[[ -z $GATE ]] || return 0
		rm -f -- "$RB_REC" 2>/dev/null
		RB_NOTE="$n deleted"
		;;
	esac
}

rb_screen() { # `R` in the toolbox
	local i c
	term_open "Runbooks"
	RB_NOTE=""
	while :; do
		c=$RB_NOTE
		act_status "reading the runbooks…"
		rb_scan
		[[ -n $c ]] && RB_NOTE=$c
		for ((i = 0; i < ${#RB_N[@]}; i++)); do [[ ${RB_N[i]} == "${RB_NEW:-}" ]] && RB_SEL=$i; done
		RB_NEW=""
		printf '\e[%s;1H\e[J' "$ACT_TOP"
		rb_pick || break
		RB_NOTE=""
		[[ $RB_ACT != scan ]] || continue
		[[ $RB_ACT == new ]] || ACT_TITLE="Runbooks › ${RB_N[RB_SEL]}"
		printf '\e[%s;1H\e[J' "$ACT_TOP"
		act_chrome
		printf '\e[%s;1H\n' "$ACT_TOP"
		act_cooked
		ACT_RES="" ACT_LOG="" ACT_VIEWED=0 GATE_HIT=0 c=$MU
		rb_do || c=$YE
		if ((! ACT_VIEWED)); then
			ACT_RES="$c${RB_NOTE:-finished}$R"
			((GATE_HIT)) && ACT_RES="$TOASTC$TOAST$R"
			act_wait
		fi
		GATE_HIT=0 ACT_TITLE="Runbooks"
	done
	TERM_NOWAIT=1
	term_close
}
