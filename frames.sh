# frames.sh — the dispatcher's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after cli.sh, from the repo root. Fixtures
# only: nothing here may run a command or touch a file outside the harness
# scratch folder. See CONTRIBUTING.md "Frame check" for the contract.

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="CLI TOOLBOX"
	TUI_DWG="TBX-000"
	# The action screens of lib/tui.sh (input, dialog, form, viewer, picker) are
	# drawn by their own loops, so render hands over to fr_act for those states.
	eval "fr_list_$(declare -f render)"
	render() { if [[ -n $FR_ACT ]]; then fr_act; else fr_list_render; fi; }

	# Two stress rows and one broken one, after the real catalog. The long
	# name and the wide-character name show clipping; the last row has no
	# entry, so the list draws the coral "missing" state.
	local n=${#T_NAMES[@]}
	T_NAMES+=("frame-fixture-a-very-long-tool-name-that-must-clip" "frame-日本語ツール" "frame-fixture-missing-entry")
	T_LABELS+=("A Frame Fixture With A Very Long Display Name" "日本語ツール" "Missing Entry Fixture")
	T_DESCS+=("A long description used by the frame harness to exercise wrapping in the details pane." "フレームハーネスのための説明。" "This fixture has no entry file.")
	T_DIRS+=("$ROOT/tools/frame-fixture" "$ROOT/tools/frame-日本語ツール" "$ROOT/tools/frame-fixture-missing-entry")
	T_ENTRIES+=("run.sh" "run.sh" "run.sh")
	T_GROUPS+=("dev" "other" "other")
	T_OK+=(1 1 0)
	TOTAL=$((n + 3))
	return 0
}

FR_ACT=""
fr_act() { # one frame of an action screen: the first key read ends the subshell
	(
		read_ev() { exit 0; }
		read() { return 1; } # "no keys waiting": draw
		act_raw() { :; }
		ACT_ON=1
		ACT_TITLE="Remove frame-fixture-a-very-long-object-name-that-must-clip-at-every-width"
		act_chrome
		case $FR_ACT in
		actinput) act_edit 0 "HostName (an IP address or a DNS name that the server answers to, whichever is shorter)" "frame-default.example.com" ;;
		actyesno) act_yesno "Delete frame-fixture-a-very-long-object-name and everything that depends on it?" 1 ;;
		actform)
			local a b c d e
			form_new
			form_add a "a label longer than its column" text "a long value that has to scroll inside its field: /var/lib/frame/fixture/path" "a hint that is too long for a narrow window and so it must be cut"
			form_add b token secret "frame-secret"
			form_add c service yn y
			form_add d mode pick "" "" "a long option that must be cut at narrow widths, with more text|two"
			form_add e folder text
			FORM_NOTES=("a note under the fields that is wider than the narrowest window allows")
			form_run Continue
			;;
		actview)
			VW=("xplain line" "x$GR● a colored line$R that is long enough to be clipped at every width of the grid, however wide the terminal is: $SCRATCH/$SCRATCH/$SCRATCH/$SCRATCH" x)
			local i
			for ((i = 0; i < 60; i++)); do VW+=("xline $i"); done
			act_view "Inspect frame-fixture"
			;;
		actblocks)
			bg_dir
			act_status() { :; } # saves the cursor, which the checker does not replay
			fr_block() {
				printf 'row %s of a block that is wider than the narrowest window, so it is cut at the edge\n' 1 2 3 4 5 6 7 8 9
				PB_A=1 PB_Z=2 PB_H=0 PB_T=0 PB_LAB="rows 1201-1300 of about 1200000000"
			}
			PB_FN=fr_block PB_HINT="w filter · o order · x expand · c count" PB_NOTE="one condition only, without \";\""
			act_view "Rows — frame-fixture"
			;;
		actfind | actfindnone)
			FN_TEXT="frame-default.example.com and a long text to look for in every tool"
			FN_NOTE="logs not searched: no answer in 20s · health not searched: no answer in 20s"
			if [[ $FR_ACT == actfind ]]; then
				for ((i = 0; i < 60; i++)); do
					FN_T+=("a-tool-with-a-long-name") FN_S+=("a sheet with a long name") FN_R+=("row $i · フレーム · a row that is wider than the narrowest window allows, and wider than most: $SCRATCH/$SCRATCH/$SCRATCH")
				done
			fi
			find_pick
			;;
		actrun | actrunnone)
			# shellcheck source=lib/runbooks.sh
			. "$ROOT/lib/util.sh" && . "$ROOT/lib/runbooks.sh"
			if [[ $FR_ACT == actrun ]]; then
				for ((i = 0; i < 60; i++)); do
					RB_N+=("examples/a-runbook-with-a-long-name-$i") RB_T+=("a title that is wider than the narrowest window allows, and wider than most: $SCRATCH/$SCRATCH/$SCRATCH")
					case $((i % 4)) in 0) RB_S+=(ok) ;; 1) RB_S+=(new) ;; 2) RB_S+=(changed) ;; 3) RB_S+=(broken) ;; esac
				done
				RB_SEL=2 RB_NOTE="1 left out: a file name is letters, digits, . _ - and ends in .md"
			fi
			rb_pick
			;;
		actstep)
			. "$ROOT/lib/util.sh" && . "$ROOT/lib/runbooks.sh"
			rb_key c "Step 12 of 34: run this command?"
			;;
		actpick) ACT_PF="" pick_file ACT_PF "$ROOT" '*.md' ;;
		esac
	)
}

frames_states() {
	# No busy state: the dispatcher has no background job (the toast covers
	# the status line). The full sweep adds the scrolled and broken rows.
	printf '%s\n' list remote remoteprod help settings setnotify search noresults toast update compact smallfull tiny groupdata other groupsearch \
		actinput actyesno actform actview actblocks actpick actfind actfindnone actrun actrunnone actstep
	((FR_QUICK)) && return 0
	printf '%s\n' end missing
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. list carries both layouts (auto switches
	# at 64x16), help is the overlay that has to fit at every size.
	printf '%s\n' list help groupdata actform actview
}

frames_apply() { # STATE
	local st=$1
	SEL=0
	OFF=0
	GTAB=all
	QUERY=""
	SEARCHING=0
	HELP=0
	SETTINGS=0
	SET_ROW=0
	TOAST=""
	TOASTC=""
	UPD_POPUP=0
	UPD_FROM=""
	UPD_TO=""
	UPD_CMD=""
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	FR_ACT=""
	TOOLBOX_REMOTE="" PROD_ON=0 GATE=""
	case $st in
	remote) TOOLBOX_REMOTE=web1 ;;
	remoteprod) TOOLBOX_REMOTE=deploy@database-primary-01.eu-central.example.com PROD_ON=1 GATE=ro ;;
	act*) FR_ACT=$st ;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	setnotify)
		SETTINGS=1
		SET_ROW=3
		SET_XVAL=("12 channels")
		;;
	search)
		SEARCHING=1
		QUERY="dock"
		;;
	noresults)
		SEARCHING=1
		QUERY="zzzz-no-tool"
		;;
	toast) TOAST="back from docker" TOASTC=$MU ;;
	update) UPD_POPUP=1 UPD_FROM="v1.2.7" UPD_TO="v1.9.9" UPD_CMD="toolbox update" UPD_BADGE="v1.9.9" ;;
	groupdata) GTAB=data ;;
	other) GTAB=other ;;
	groupsearch)
		# On the network tab, searching "dock" must still find docker (dev):
		# a non-empty query ignores the active group.
		GTAB=network
		SEARCHING=1
		QUERY="dock"
		;;
	compact) DENSITY=compact ;;
	smallfull)
		# Comfortable at a size below 64x16: the full-layout notice.
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	esac
	build_list
	case $st in
	end)
		# The last real tool, with the three fixtures below it.
		((COUNT > 3)) && SEL=$((COUNT - 4))
		;;
	missing) SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	return 0
}
