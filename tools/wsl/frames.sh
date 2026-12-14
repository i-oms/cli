# frames.sh — the wsl tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run wsl.exe, reg.exe or any other command, and nothing may write
# outside the harness scratch folder. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="WSL MANAGER"
	TUI_DWG="WSL-025"
	return 0
}

fr_wsl_clear() {
	D_NAME=() D_STATE=() D_VER=() D_DEF=() D_RUN=() D_BASE=() D_VHD=()
	D_KB=() D_FREE=() D_TOT=() D_UID=() D_FLAGS=() D_OWNER=()
	K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()
}

# The fixture data set. Every state starts from it.
fr_wsl_fixture() {
	WSL=ok
	WSL_ERR=""
	LOADED=1
	JOB=""
	WVER=2.7.3.0
	KVER=6.6.114.1-1
	WCONF=/c/Users/dev/.wslconfig
	D_NAME=(Ubuntu-24.04 docker-desktop Legacy wsltest frame-fixture-a-very-long-distro-name-that-must-clip-somewhere)
	D_STATE=(Running Running Stopped Converting Stopped)
	D_VER=(2 2 1 2 2)
	D_DEF=(1 0 0 0 0)
	D_RUN=(1 1 0 0 0)
	D_BASE=("/c/Users/dev/AppData/Local/Packages/CanonicalGroupLimited.Ubuntu24.04LTS_79rhkp1fndgsc/LocalState" /d/DockerDesktopWSL/main /c/WSL/Legacy /e/WSL/wsltest /e/WSL/long)
	D_VHD=("/c/Users/dev/AppData/Local/Packages/CanonicalGroupLimited.Ubuntu24.04LTS_79rhkp1fndgsc/LocalState/ext4.vhdx" /d/DockerDesktopWSL/main/ext4.vhdx "" /e/WSL/wsltest/ext4.vhdx /e/WSL/long/ext4.vhdx)
	D_KB=(8388608 98304 "" "" 1048576)
	D_FREE=(20000000 214725756 "" "" 900000000)
	D_TOT=(500000000 294126588 "" "" 1000000000)
	D_UID=(1000 0 1000 "" 0)
	D_FLAGS=(15 7 7 5 15)
	D_OWNER=("" "Docker Desktop" "" "" "")
	K_NAME=(.wslconfig "wsl.conf · Ubuntu-24.04" "wsl.conf · docker-desktop" "wsl.conf · Legacy")
	K_PATH=(/c/Users/dev/.wslconfig /etc/wsl.conf /etc/wsl.conf /etc/wsl.conf)
	K_DI=(-1 0 1 2)
	K_ST=(present present absent unread)
	K_BODY=($'[wsl2]\nmemory=8GB\nprocessors=4\nnetworkingMode=mirrored\n' $'[boot]\nsystemd=true\n\n[user]\ndefault=dev\n' "" "")
	return 0
}

frames_states() {
	printf '%s\n' distros disks config search noresults help settings pending missing other empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' managed longname end
}

frames_deep() {
	printf '%s\n' distros help
}

frames_apply() { # STATE
	local st=$1
	SHEET=0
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
	BG_PID=0
	BUSY_MSG=""
	fr_wsl_fixture

	case $st in
	distros | managed | longname | end) SHEET=0 ;;
	disks) SHEET=1 ;;
	config) SHEET=2 ;;
	search)
		SEARCHING=1
		QUERY="ubuntu"
		;;
	noresults)
		SEARCHING=1
		QUERY="zzzz-no-distro"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		WSL=pending
		LOADED=0
		fr_wsl_clear
		;;
	missing)
		WSL=missing
		WSL_ERR="wsl.exe was not found: WSL is not installed (wsl --install, as administrator)."
		fr_wsl_clear
		;;
	other)
		WSL=other
		WSL_ERR="WSL is a Windows feature: nothing to manage on this host."
		fr_wsl_clear
		;;
	empty) fr_wsl_clear ;;
	toast)
		TOAST="✔ Ubuntu-24.04 is the default distro"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		BUSY_MSG="asking wsl.exe…"
		JOB=scan
		;;
	compact) DENSITY=compact ;;
	smallfull)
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
	managed) SEL=1 ;;
	longname) SEL=4 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
