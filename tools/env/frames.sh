# frames.sh — the env tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the Linux
# set is fed through scan_apply exactly as scan_job output would be
# (H/R/W/M/V/Q/P/S/E/G/B/Z/U lines — derive() then computes the current rows,
# the shadow state and the doctor list for real). Nothing here probes a
# version, reads a profile or writes a file. See CONTRIBUTING.md
# "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="DEV ENVIRONMENT"
	TUI_DWG="ENV-014"
	SUDO=""
	return 0
}

fr_env_reset() {
	R_STATE=() R_VER=() R_PATH=() R_OWNER=() R_NOTE=() R_RANK=()
	W_RT=() W_NAME=() W_PATH=() W_VER=() W_KIND=() W_OWNER=()
	M_ID=() M_RT=() M_PATH=() M_INIT=() M_PROF=()
	V_RT=() V_MGR=() V_VER=() V_DEF=() V_CUR=() V_PATH=()
	Q_RT=() Q_FILE=() Q_VAL=()
	P_DIR=() P_OK=() P_NBIN=() P_DUP=() P_SRC=() P_SHD=() P_SHS=() P_EX=()
	E_NAME=() E_VAL=() E_SRC=() E_LINE=() E_KIND=() E_ISSUE=() E_TYPE=() E_SYS=()
	S_DIR=() S_RAW=() S_SRC=() S_OK=()
	G_MGR=() G_NAME=() G_VER=() G_SRC=() G_DIR=() G_NEW=()
	NW_KEY=() NW_VER=() NW_AT=""
	EV_TODAY=2027-01-02
	SCOPE=0
	X_SEV=() X_TEXT=() X_SHEET=() X_KEY=() X_FIX=()
	U_RAW=() U_UNIX=() U_TYPE=""
	B_FILE="" B_EXISTS=0 B_HAS=0 B_DEDUP=0 B_FRONT="" B_INITS=""
	EV_BPROF=0
	H_OS="" H_SHELL="" H_PROFILE="" H_PM=""
	EV_PROJ=/home/dev/projects/shop
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	SHOW_SYS=0
	return 0
}

# One Linux host: node under nvm (a second nvm version and a shadowed brew
# copy), python under pyenv with a Store alias ahead of it, go from the
# system, a macOS-stub java (synthetic linux rows for the branch), a broken
# ruby, rust shadowed by the system copy over rustup's, php, a Store-alias
# dotnet, git. pyenv is installed but not set up; volta is set up but not
# active; the project pins python 3.11.9 (not installed). PATH has a
# duplicate, a missing folder and an empty entry; two *_HOME variables
# point at missing folders; .bash_profile does not read .bashrc.
fr_env_linux() {
	fr_env_reset
	scan_apply <<'EOF'
H|linux|bash|/home/dev/.bashrc|apt
R|0|ok|v22.11.0|/home/dev/.nvm/versions/node/v22.11.0/bin/node|nvm|
R|1|ok|Python 3.12.4|/home/dev/.pyenv/versions/3.12.4/bin/python3|pyenv|
R|2|ok|go1.22.5|/usr/local/go/bin/go|system|
R|3|stub|-|/usr/bin/java|system|macOS stub: needs the Command Line Tools / a JDK
R|4|broken|-|/usr/local/bin/ruby|rbenv|no version from ruby within 12s
R|5|ok|rustc 1.81.0|/root/.cargo/bin/rustc|system|
R|6|ok|PHP 8.3.12|/opt/homebrew/bin/php|brew|
R|7|alias|-|/home/dev/AppData/Local/Microsoft/WindowsApps/dotnet.exe|store|only the Microsoft Store alias is on PATH
R|10|ok|git version 2.47.0|/usr/bin/git|system|
W|1|python3|/home/dev/AppData/Local/Microsoft/WindowsApps/python3.exe|-|alias|store
W|0|node|/home/dev/.nvm/versions/node/v22.11.0/bin/node|v22.11.0|bin|nvm
W|0|node|/home/dev/.nvm/versions/node/v20.18.0/bin/node|v20.18.0|later|nvm
W|0|node|/opt/homebrew/bin/node|v23.3.0|shadow|brew
W|1|python3|/home/dev/.pyenv/versions/3.12.4/bin/python3|Python 3.12.4|bin|pyenv
W|1|python3|/opt/homebrew/bin/python3|Python 3.13.1|shadow|brew
W|4|ruby|/usr/local/bin/ruby|-|broken|rbenv
W|5|rustc|/root/.cargo/bin/rustc|rustc 1.81.0|bin|system
W|5|rustc|/home/dev/.cargo/bin/rustc|rustc 1.81.0|shadow|rustup
W|7|dotnet|/home/dev/AppData/Local/Microsoft/WindowsApps/dotnet.exe|-|alias|store
M|nvm|node|/home/dev/.nvm|1|1
M|pyenv|python|/home/dev/.pyenv|0|0
M|rustup|rust|/home/dev/.cargo|1|1
M|volta|node|/home/dev/.volta|0|1
V|node|nvm|22.11.0|1|/home/dev/.nvm/versions/node/v22.11.0
V|node|nvm|20.18.0|0|/home/dev/.nvm/versions/node/v20.18.0
V|python|pyenv|3.12.4|1|/home/dev/.pyenv/versions/3.12.4
V|python|pyenv|3.13.1|0|/home/dev/.pyenv/versions/3.13.1
V|rust|rustup|1.81.0-x86_64-unknown-linux-gnu|1|/home/dev/.rustup/toolchains/1.81.0-x86_64-unknown-linux-gnu
Q|node|.nvmrc|v20.18.0
Q|python|.python-version|3.11.9
Q|rust|rust-toolchain|1.81.0
P|x|/opt/homebrew/bin|1|214||PATH|0|2|||6
P|x|/home/dev/bin|1|3||PATH|0|0|
P|x|/opt/homebrew/bin|1|214|1|PATH|0|0|
P|x|/nonexistent-dir-xyz|0|0||PATH|0|0|
P|x||2|0||PATH|0|0|
P|x|/usr/local/bin|1|89||profile block|2|0|node python3|1|
E|JAVA_HOME|/|environment|0|inherited|
E|CARGO_HOME|/home/dev/.cargo|/home/dev/.bashrc|12|profile|
E|EDITOR|vim|environment|0|inherited|
E|PYTHONPATH|/home/dev/lib:/opt/py/site|/home/dev/.bashrc|14|profile|
E|MY_TOKEN|secret123|/home/dev/.bashrc|30|block|
E|GRADLE_USER_HOME|/definitely/missing/gradle|/home/dev/.bashrc|8|profile|
E|HTTPS_PROXY|http://bob:secret@proxy.example.com:3128|/home/dev/.bashrc|31|block|
E|LANG|en_US.UTF-8|/etc/environment|0|envfile||1
E|CORP_MIRROR|https://mirror.example.com/a/very/long/path/that/does/not/fit|/etc/profile.d/zz-toolbox-env.sh|3|block||1
S|/usr/local/sbin|/usr/local/sbin|/etc/environment|1
S|/usr/bin|/usr/bin|/etc/environment|1
S|/opt/a-folder-with-a-very-long-name/that/is/not/there/any/more/bin|/opt/a-folder-with-a-very-long-name/that/is/not/there/any/more/bin|/etc/profile.d/zz-toolbox-env.sh|0
S|||/etc/environment|2
G|npm|@scope/a-package-with-quite-a-long-name-for-one-column|1.5.0||/home/dev/.nvm/versions/node/v22.11.0/lib
G|npm|npm|10.9.0||/home/dev/.nvm/versions/node/v22.11.0/lib
G|pipx|cowsay|5.0||/home/dev/.local/share/pipx/venvs/cowsay
G|cargo|ripgrep|14.1.0||/home/dev/.cargo/bin
G|go|golang.org/x/tools/gopls|v0.16.1|golang.org/x/tools|/home/dev/go/bin/gopls
G|gem|rake|13.0.0||/var/lib/gems/3.1.0
B|/home/dev/.bashrc|1|1|0|/opt/homebrew/bin|nvm pyenv
Z|bashprofile
U|/opt/homebrew/bin:/home/dev/bin:/usr/local/bin:/usr/bin:/bin|/opt/homebrew/bin:/home/dev/bin:/usr/local/bin:/usr/bin:/bin
Y|unix
EOF
	return 0
}

frames_states() {
	printf '%s\n' runtimes versions path vars doctor search noresults help \
		settings pending empty toast busy compact smallfull tiny \
		packages pkgnew syspath sysvars sysempty asking
	((FR_QUICK)) && return 0
	printf '%s\n' rtshadow rtbroken rtstub rtalias rtmissing vernode verpy \
		pathdup pathempty varmissing varblock docrust docmgr docpin docpath end \
		rtended pathsysgone varproxy pkgnone
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. runtimes carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' runtimes help
}

fr_env_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

fr_env_doc() { # pattern : select the first doctor row that fits it
	local k
	for ((k = 0; k < ${#X_TEXT[@]}; k++)); do
		# shellcheck disable=SC2053
		[[ ${X_TEXT[$k]} == $1 ]] && fr_env_pick "$k" && return 0
	done
	return 1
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
	TOAST_ACK=""
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	BUSY_PCT=-1
	MARKS=" "
	NMARK=0
	fr_env_linux

	case $st in
	runtimes | rtshadow | rtbroken | rtstub | rtalias | rtmissing) SHEET=0 ;;
	versions | vernode | verpy) SHEET=1 ;;
	path | pathdup | pathempty) SHEET=2 ;;
	vars | varmissing | varblock) SHEET=3 ;;
	packages | pkgnew | pkgnone) SHEET=5 ;;
	syspath | pathsysgone) SHEET=2 SCOPE=1 ;;
	sysvars) SHEET=3 SCOPE=1 ;;
	varproxy) SHEET=3 ;;
	rtended) SHEET=0 ;;
	sysempty)
		SHEET=2 SCOPE=1
		S_DIR=() S_RAW=() S_SRC=() S_OK=()
		;;
	asking)
		SHEET=5
		BG_PID=$$
		JOB=outdated
		BUSY_MSG="asking the registries…"
		;;
	doctor | docrust | docmgr | docpin | docpath) SHEET=4 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="py"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-rt"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_env_reset
		LOADED=0
		;;
	empty)
		fr_env_reset
		scan_apply <<'EOF'
H|linux|bash|/home/dev/.bashrc|apt
EOF
		;;
	toast)
		TOAST="✔ fixed: pyenv is set up in the profile"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="probing runtimes…"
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
	end) SHEET=4 ;;
	esac

	case $st in
	pkgnew)
		NW_KEY=("npm|@scope/a-package-with-quite-a-long-name-for-one-column" "gem|rake") NW_VER=(2.0.0 13.3.0) NW_AT="2027-01-02 10:00"
		gp_merge
		;;
	pkgnone) G_MGR=() G_NAME=() G_VER=() G_SRC=() G_DIR=() G_NEW=() ;;
	esac
	build_list

	case $st in
	rtshadow) fr_env_pick 5 ;;
	rtbroken) fr_env_pick 4 ;;
	rtstub) fr_env_pick 3 ;;
	rtalias) fr_env_pick 7 ;;
	rtmissing) fr_env_pick 8 ;;
	vernode) fr_env_pick 1 ;;
	verpy) fr_env_pick 2 ;;
	pathdup) fr_env_pick 2 ;;
	pathempty) fr_env_pick 4 ;;
	varmissing) fr_env_pick 1 ;;
	varblock) fr_env_pick 3 ;;
	rtended) fr_env_pick 1 ;;
	pathsysgone) fr_env_pick 2 ;;
	varproxy) fr_env_pick 6 ;;
	docrust) fr_env_doc "Rust:*" ;;
	docmgr) fr_env_doc "pyenv is*" ;;
	docpin) fr_env_doc "*3.11.9*" ;;
	docpath) fr_env_doc "PATH:*" ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
