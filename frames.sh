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

frames_states() {
	# No busy state: the dispatcher has no background job (the toast covers
	# the status line). The full sweep adds the scrolled and broken rows.
	printf '%s\n' list help settings search noresults toast compact smallfull tiny groupdata other groupsearch
	((FR_QUICK)) && return 0
	printf '%s\n' end missing
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. list carries both layouts (auto switches
	# at 64x16), help is the overlay that has to fit at every size.
	printf '%s\n' list help groupdata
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	case $st in
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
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
