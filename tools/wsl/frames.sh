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
	D_KALI=() D_KOSVER=() D_KUSER=() D_KEX=() D_KEXV=() D_KSWIN=() D_KSSL=() D_KSESM=()
	WSL_DEFVER="" PF_FREE="" PF_TOT="" PF_TEXT=() PF_FAIL=0 PF_ARCH=""
	K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()
	HOST_KB="" HOST_CPU="" VM_KB="" VM_AV="" VM_CPU="" WC_BAD=() WC_MEM=""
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
	WSL_DEFVER=2
	PF_FREE=800000000 PF_TOT=1000000000
	D_NAME=(Ubuntu-24.04 docker-desktop Legacy wsltest frame-fixture-a-very-long-distro-name-that-must-clip-somewhere kali-linux)
	D_STATE=(Running Running Stopped Converting Stopped Running)
	D_VER=(2 2 1 2 2 2)
	D_DEF=(1 0 0 0 0 0)
	D_RUN=(1 1 0 0 0 1)
	D_BASE=("/c/Users/dev/AppData/Local/Packages/CanonicalGroupLimited.Ubuntu24.04LTS_79rhkp1fndgsc/LocalState" /d/DockerDesktopWSL/main /c/WSL/Legacy /e/WSL/wsltest /e/WSL/long /e/WSL/kali-linux)
	D_VHD=("/c/Users/dev/AppData/Local/Packages/CanonicalGroupLimited.Ubuntu24.04LTS_79rhkp1fndgsc/LocalState/ext4.vhdx" /d/DockerDesktopWSL/main/ext4.vhdx "" /e/WSL/wsltest/ext4.vhdx /e/WSL/long/ext4.vhdx /e/WSL/kali-linux/ext4.vhdx)
	D_KB=(8388608 98304 "" "" 1048576 524288)
	D_FREE=(20000000 214725756 "" "" 900000000 800000000)
	D_TOT=(500000000 294126588 "" "" 1000000000 1000000000)
	D_UID=(1000 0 1000 "" 0 1000)
	D_FLAGS=(15 7 7 5 15 15)
	D_OWNER=("" "Docker Desktop" "" "" "" "")
	D_KALI=(no no no no no yes)
	D_KOSVER=("" "" "" "" "" 2026.3)
	D_KUSER=("" "" "" "" "" kali)
	D_KEX=(no no no no no yes)
	D_KEXV=("" "" "" "" "" 3.2)
	D_KSWIN=(0 0 0 0 0 1)
	D_KSSL=(0 0 0 0 0 0)
	D_KSESM=(0 0 0 0 0 0)
	HOST_KB=16401320 HOST_CPU=12 VM_KB=7945312 VM_AV=4449916 VM_CPU=4
	D_EXT=("" /d/DockerDesktopWSL/disk/docker_data.vhdx "" "" "" "")
	D_EKB=("" 61981696 "" "" "" "")
	D_MEM=(412000 2721964 "" "" "" 90000)
	D_IN=(4194304 63868 "" "" "" 300000)
	D_GKB=(3943040 0 "" "" -2097152 "")
	D_GDAY=(12 1 "" "" 30 "")
	D_HIST=("4445568 5000000 5100000 6800000 8388608" "62079980 62079980" "" "" "3145728 1048576" "")
	D_XST=(ok "" "" "" changed "") D_XSC=(on "" "" "" on "")
	D_XDIR=(/d/backups "" "" "" /d/backups "") D_XKEEP=(3 "" "" "" 10 "") D_XEV=(week "" "" "" day "")
	D_XAGE=(90000 "" "" "" "" "") D_XRC=(0 "" "" "" "" "") D_XTX=("Ubuntu-24.04-20270101-123000.tar, 3.9G" "" "" "" "" "")
	K_NAME=(.wslconfig "wsl.conf · Ubuntu-24.04" "wsl.conf · docker-desktop" "wsl.conf · Legacy" "wsl.conf · kali-linux")
	K_PATH=(/c/Users/dev/.wslconfig /etc/wsl.conf /etc/wsl.conf /etc/wsl.conf /etc/wsl.conf)
	K_DI=(-1 0 1 2 5)
	K_ST=(present present absent unread present)
	K_BODY=($'[wsl2]\nmemory=8GB\nprocessors=4\nnetworkingMode=mirrored\n' $'[boot]\nsystemd=true\n\n[user]\ndefault=dev\n' "" "" $'[user]\ndefault=kali\n')
	ws_limits "${K_BODY[0]}"
	return 0
}

frames_states() {
	printf '%s\n' v1sel distros disks config kali kali-stopped kali-kex search noresults help settings pending missing other empty toast busy compact smallfull tiny limits usage datadisk exportbad
	((FR_QUICK)) && return 0
	printf '%s\n' managed longname end kali-none kali-fresh kali-v1 kali-busy
}

frames_deep() {
	printf '%s\n' distros help kali kali-stopped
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
	distros | managed | longname | end | v1sel) SHEET=0 ;;
	disks | usage | datadisk | exportbad) SHEET=1 ;;
	config | limits) SHEET=2 ;;
	kali | kali-none | kali-fresh | kali-stopped | kali-kex | kali-v1 | kali-busy) SHEET=3 ;;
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

	case $st in
	limits)
		K_BODY[0]=$'[wsl2]\nmemory=64GB\nprocessors=99\nswap=0\n'
		ws_limits "${K_BODY[0]}"
		;;
	exportbad) D_XAGE[0]=100 D_XRC[0]=1 D_XTX[0]="not enough room in /d/backups: needs 9.0G, 2.1G free" ;;
	kali-none)
		for ((i = 0; i < ${#D_KALI[@]}; i++)); do D_KALI[i]=no; done
		;;
	kali-fresh)
		D_KALI[5]=yes D_UID[5]=0 D_KUSER[5]=root D_KOSVER[5]=2026.3
		D_KEX[5]=no D_KEXV[5]="" D_KSWIN[5]=0 D_KSSL[5]=0 D_KSESM[5]=0
		;;
	kali-kex) D_KSWIN[5]=1 D_KSSL[5]=1 D_KSESM[5]=1 ;;
	kali-v1) D_VER[5]=1 D_STATE[5]=Running ;;
	kali-busy)
		BG_PID=$$
		BUSY_MSG="probing kali-linux…"
		JOB=scan
		;;
	kali-stopped)
		D_RUN[5]=0 D_KALI[5]=unknown D_KOSVER[5]="" D_KUSER[5]="" D_KEX[5]=no D_KEXV[5]=""
		D_KSWIN[5]=0 D_KSSL[5]=0 D_KSESM[5]=0
		;;
	esac
	build_list
	case $st in
	managed | datadisk) SEL=1 ;;
	longname) SEL=4 ;;
	v1sel) SEL=2 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
