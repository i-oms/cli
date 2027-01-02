#!/usr/bin/env bash
# ============================================================================
#  lib/undo.sh — a change that undoes itself unless somebody keeps it
#
#  For changes that can cut the session that makes them (firewall rules, network
#  settings of the kernel). A background sh, started as root, sleeps and then
#  runs the restore text; it survives the session. Keeping the change removes its
#  token. Used by firewall, system, security, vpn and net. Needs lib/tui.sh (run_shown, as_root, gate).
#
#    UN_DIR UN_SECS UN_WHAT UN_KEEP   set by the tool: its state folder, the
#                      seconds to answer, "firewall", and the command line that
#                      keeps a change made without a terminal
#    un_arm TEXT STAMP start the timer; TEXT is sh, STAMP a name for its files
#                      -> UN_ON=1, UN_TOKEN, UN_REST ; 1 = no safety net
#    un_keep LABEL     ask "keep it?" while it runs, then close the action screen
#    un_now            undo at once ; 1 = the restore failed (said on screen)
#    un_waits          0 (said on screen) while an earlier change can still undo
#                      itself: its restore text would take a newer one with it
#    un_pending        the same without a word; ask it again right before un_arm:
#                      another session may have been faster than the question
#    un_disarm         stop this timer, or every one when UN_TOKEN is empty
#
#  Files in UN_DIR: rollback-STAMP.token / .sh / .at and rollback.log.
#  Bash 3.2-safe; the timer itself is POSIX sh.
# ============================================================================

if [[ -n ${_UN_LIB_LOADED:-} ]]; then return 0; fi
_UN_LIB_LOADED=1
UN_ON=0     # a timer is running for the change on screen
UN_TOKEN="" # its token: the timer acts only while this file exists
UN_REST=""  # what it runs
UN_AT=0     # $SECONDS when it started

un_arm() { # restore-text stamp : start the timer -> UN_ON=1 ; 1 = there is none
	local sc tok log at q
	UN_ON=0
	mkdir -p "$UN_DIR" 2>/dev/null || return 1
	# One script and token per change: an older timer still sleeping is never
	# rewritten under its feet, and never undoes a newer change.
	tok="$UN_DIR/rollback-$2.token"
	log="$UN_DIR/rollback.log"
	sc="$UN_DIR/rollback-$2.sh"
	# When it is over, by the timer that was started with it.
	printf '%s\n' "$(($(date +%s) + UN_SECS + 15))" >"$tok" || return 1
	q=\'${tok//\'/\'\\\'\'}\' # single-quoted for sh
	at=$(date +%H:%M:%S)
	{
		printf '#!/bin/sh\n# cli-toolbox %s: undo the change armed at %s unless it is kept\n' "$UN_WHAT" "$at"
		printf 'sleep %s\n' "$((UN_SECS + 5))"
		# rm without -f is the claim: only one of the timer and the answer gets it.
		printf 'rm %s 2>/dev/null </dev/null || exit 0\n' "$q"
		# The log must not claim an undo that failed.
		printf 'if (\n%s\n); then\n' "$1"
		printf '\techo "$(date) rolled back by the timer (armed %s)"\n' "$at"
		printf 'else\n'
		printf '\techo "$(date) ROLLBACK FAILED (armed %s): the restore command returned an error — check the %s by hand"\n' "$at" "$UN_WHAT"
		printf 'fi\n'
	} >"$sc" || return 1
	printf 'armed %s · undo after %ss\n' "$at" "$UN_SECS" >"$UN_DIR/rollback-$2.at"
	UN_AT=$SECONDS
	if ! as_root sh -c 'nohup sh "$1" >>"$2" 2>&1 </dev/null &' _ "$sc" "$log"; then
		rm -f -- "$tok"
		return 1
	fi
	act_log 0 "timed undo armed: $((UN_SECS + 5)) s"
	UN_ON=1
	UN_REST=$1
	UN_TOKEN=$tok
	return 0
}

un_pending() { # 0 = a timer still runs -> UN_LEFT, the seconds it has
	local t e now
	now=$(date +%s)
	for t in "$UN_DIR"/rollback-*.token; do
		e=""
		{ read -r e <"$t"; } 2>/dev/null
		# One that is over is of a machine that restarted while it was waiting.
		[[ $e =~ ^[0-9]+$ ]] && ((e > now)) && UN_LEFT=$((e - now)) && return 0
	done
	return 1
}
un_waits() {
	un_pending || return 1
	toast "an earlier change is still waiting to be kept or undone: try again in $UN_LEFT s" "$YE"
	cli_done 1
}

un_disarm() { # stop this change's timer (every timer when no change is on screen); 1 = too late, it fired
	local f rc=1
	gate "stop the undo timer" || return 1
	if [[ -n $UN_TOKEN ]]; then
		rm -- "$UN_TOKEN" 2>/dev/null </dev/null && rc=0
		rm -f -- "${UN_TOKEN%.token}.at"
	else
		for f in "$UN_DIR"/rollback-*.token; do
			[[ -e $f ]] && rm -- "$f" 2>/dev/null </dev/null && rc=0
		done
		for f in "$UN_DIR"/rollback-*.at; do
			[[ -e $f ]] && rm -f -- "$f"
		done
	fi
	UN_TOKEN=""
	UN_ON=0
	return $rc
}

un_now() { # -> 0 restored; 1 = the restore failed (said on screen)
	local rc=0
	# The token goes only after the restore worked: if it fails, or the session
	# drops in the middle, the timer still does it. When the timer was faster,
	# restore once more after it: a slow plan may have added to it.
	[[ -n $UN_TOKEN && -e $UN_TOKEN ]] || sleep 2
	printf '\n  %sUndoing…%s\n' "$YE" "$R"
	if run_shown as_root sh -c "$UN_REST"; then
		[[ -n $UN_TOKEN ]] && un_disarm # never with an empty UN_TOKEN: that stops every session's timer
	else
		rc=1
		if [[ -n $UN_TOKEN && -e $UN_TOKEN ]]; then
			printf '\n  %s✖ The undo failed.%s The timer tries it again in a moment; see %s\n' "$RE" "$R" "$UN_DIR/rollback.log"
		else
			printf '\n  %s✖ The undo failed — check the %s by hand.%s The log is in %s\n' "$RE" "$UN_WHAT" "$R" "$UN_DIR"
		fi
	fi
	UN_TOKEN=""
	UN_ON=0
	return $rc
}

un_keep() { # label : ask while the timer runs; no answer = undo
	local a="" left=$((UN_SECS - (SECONDS - UN_AT)))
	if ((CLI_ON && ! CLI_TTY)); then # nobody to ask: a second call, over a connection that still works, keeps it
		printf '\n  %sThis is undone in about %ss unless you run:%s %s\n' "$YE" "$((left + 5))" "$R" "$UN_KEEP"
		term_close "$1 — not kept yet" "$YE"
		return 0
	fi
	if ((left < 1)); then
		printf '\n  %sThe change took longer than the %ss undo timer.%s\n' "$YE" "$UN_SECS" "$R"
	else
		printf '\n  %sStill connected and working as expected?%s Keep it? [y/N] %s(undo in %ss)%s ' "$B" "$R" "$DI" "$left" "$R"
		if read -r -t "$left" a && [[ $a == [yY]* ]]; then
			if un_disarm; then
				printf '  %s✔ kept — the undo timer is stopped.%s\n' "$GR" "$R"
				term_close "✔ $1 — kept" "$GR"
				return 0
			fi
			printf '  %sToo late: the timer has already undone it.%s\n' "$YE" "$R"
		fi
		printf '\n'
	fi
	cli_done 1
	if un_now; then
		term_close "$1 — undone (rolled back)" "$YE"
	else
		term_close "✖ $1 — the undo failed" "$RE"
	fi
	return 1
}
