# frames.sh — the agents tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run npm, du or any other command, and nothing may write outside the
# harness scratch folder. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="AGENT LAUNCHER"
	TUI_DWG="AGT-001"

	# A long display name and a wide-character name, after the real catalog.
	local n=${#TOOLS[@]} i
	TOOLS+=("frame-fixture|A Very Long Agent Display Name That Should Clip In The List|free|frame-long|frame-long|A long description for wrapping in the details pane. It keeps going so the harness checks a multi-line description as well.|npm login")
	TOOLS+=("frame-cjk|日本語エージェント|paid|frame-cjk|frame-cjk|フレームハーネスのための説明。|API key")
	n=$((n + 2))

	# Every third real agent is installed; the long fixture is installed too.
	INSTALLED=()
	SIZE_KB=()
	CACHE_KB=()
	CACHE_DIRS=()
	for ((i = 0; i < n; i++)); do
		if ((i < n - 2)) && ((i % 3 == 0)); then
			INSTALLED+=(1)
		elif ((i == n - 2)); then
			INSTALLED+=(1)
		else
			INSTALLED+=(0)
		fi
		if ((${INSTALLED[i]})); then
			SIZE_KB+=($((12000 + i * 2700)))
			CACHE_KB+=($((800 + i * 130)))
			CACHE_DIRS+=("$HOME/.frame/cache"$'\n'"$HOME/.cache/frame-agent-$i")
		else
			SIZE_KB+=(-1)
			CACHE_KB+=(-1)
			CACHE_DIRS+=("")
		fi
	done
	NODE_VER="v22.11.0"
	NPM_VER="10.9.0"
	SIZES_PENDING=0
	return 0
}

frames_states() {
	# The dispatcher's list also names busy; here it is real (SIZES_PENDING).
	printf '%s\n' list help settings search noresults toast busy compact smallfull tiny updates updmarks updcompact asking
	((FR_QUICK)) && return 0
	printf '%s\n' installed end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. list carries both layouts (auto switches
	# at 64x16), the help overlay has to fit at every size.
	printf '%s\n' list help
}

frames_apply() { # STATE
	local st=$1
	MODE="all"
	SEL=0
	OFF=0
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
	SIZES_PENDING=0
	BUSY_MSG=""
	UPD_OLD=() UPD_NEW=() UPD_ASKED=0 UPD_ON=0 AMARK=" "
	case $st in
	updates | updmarks | updcompact)
		UPD_ASKED=1
		UPD_OLD[0]=1.14.22 UPD_NEW[0]=1.15.0 UPD_OLD[3]=0.128.0-beta.20261201 UPD_NEW[3]=0.129.0
		UPD_OLD[6]=1.0.9 UPD_NEW[6]=2.0.0
		[[ $st == updates ]] || AMARK=" 0 3 24 "
		[[ $st == updcompact ]] && DENSITY=compact
		;;
	asking)
		UPD_ON=1
		BUSY_MSG="asking npm for newer versions…"
		;;
	esac
	case $st in
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	search)
		SEARCHING=1
		QUERY="claude"
		;;
	noresults)
		SEARCHING=1
		QUERY="zzzz-no-agent"
		;;
	toast) TOAST="installed frame-fixture" TOASTC=$GR ;;
	busy)
		SIZES_PENDING=1
		BUSY_MSG="measuring installed agents…"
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
	installed) MODE="installed" ;;
	esac
	build_list
	case $st in
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	return 0
}
