#!/usr/bin/env bash
# ============================================================================
#  DEV ENVIRONMENT  (part of CLI TOOLBOX; shows the toolbox release version)
#  Runtimes, version managers, PATH and environment variables in one place.
#  Sheets 01 runtimes  02 versions  03 path  04 vars  05 doctor
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  versions · use as default · list a folder · edit · go to it
#         i install / add (version, runtime, PATH folder, variable)  d remove
#         p pin a version for the project   e edit a variable / its source
#         K / J  move a PATH entry up / down   x fix (dedupe PATH, doctor)
#         v view (copies, available versions, a folder, a value)  E profile
#         r refresh  / find  ? help  s settings
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         -h / --help   this text
#  Env    ENV_PROFILE (profile file to manage), ENV_PROJECT (project folder),
#         ENV_TMO (version probe timeout, s), ENV_CATALOG (runtimes.conf)
#  Edits  only inside the "# >>> cli-toolbox env >>>" block of the profile
#         (backed up first); Windows user variables through the registry.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Dev Environment needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (a `$(cd "$(dirname …)" && pwd)` costs
# two forks on every start, about a second each on a busy Windows host).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists: from a deleted or closed starting folder the
# shell could not return, so the path is then used as written.
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
CATALOG_FILE=${ENV_CATALOG:-"${SCRIPT_DIR}/runtimes.conf"}
BACKUP_DIR="${SCRIPT_DIR}/backups"

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 runtimes  1 versions  2 path  3 vars  4 doctor
SHEET=0
SEL_MEM=(0 0 0 0 0)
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
TUI_NAME="Dev Environment"
SUBTITLE="runtimes, versions, PATH, variables"
SHEET_FULL=(RUNTIMES VERSIONS PATH VARS DOCTOR)
SHEET_ABBR=(RUN VER PATH VARS DOC)
SHEET_COUNTED=(1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="versions"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

LOADED=0
JOB="" # scan
BUSY_MSG=""
SCAN_DONE_MSG=""
CNT=(0 0 0 0 0)
EV_TMO=${ENV_TMO:-12}
EV_PROJ=${ENV_PROJECT:-$PWD}

# Catalog (runtimes.conf, or the built-in copy below)
C_ID=() C_NAME=() C_BINS=() C_VARGS=() C_MGRS=() C_PKG=()

# What the scan found (scan_apply)
H_OS="" H_SHELL="" H_PROFILE="" H_PM=""
R_STATE=() R_VER=() R_PATH=() R_OWNER=() R_NOTE=()        # by catalog index
W_RT=() W_NAME=() W_PATH=() W_VER=() W_KIND=() W_OWNER=() # every copy
M_ID=() M_RT=() M_PATH=() M_INIT=() M_PROF=()             # managers
V_RT=() V_MGR=() V_VER=() V_DEF=() V_CUR=() V_PATH=()     # versions
Q_RT=() Q_FILE=() Q_VAL=()                                # project pins
P_DIR=() P_OK=() P_NBIN=() P_DUP=() P_SRC=() P_SHD=() P_SHS=() P_EX=() P_BY=() P_OV=()
E_NAME=() E_VAL=() E_SRC=() E_LINE=() E_KIND=() E_ISSUE=() E_TYPE=() # variables
X_SEV=() X_TEXT=() X_SHEET=() X_KEY=() X_FIX=()                      # doctor
U_RAW=() U_UNIX=() U_TYPE=""                                         # Windows user PATH
B_FILE="" B_EXISTS=0 B_HAS=0 B_DEDUP=0 B_FRONT="" B_INITS=""
BV_NAME=() BV_VAL=() B_EXTRA=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Small helpers (also used by --list, so they never come from the lib) -----
ev_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

ev_trim() { # text -> ET without leading/trailing blanks
	ET=${1#"${1%%[![:space:]]*}"}
	ET=${ET%"${ET##*[![:space:]]}"}
}

ev_tilde() { # path -> ETL with $HOME shown as ~
	ETL=$1
	[[ -n ${HOME:-} && $ETL == "$HOME"* ]] && ETL="~${ETL#"$HOME"}"
}

ev_up() { # text -> EU in upper case (bash 3.2 has no case-changing expansion)
	local s=$1 c lo=abcdefghijklmnopqrstuvwxyz UP=ABCDEFGHIJKLMNOPQRSTUVWXYZ p
	EU=""
	while [[ -n $s ]]; do
		c=${s:0:1}
		s=${s:1}
		case $c in
		[a-z])
			p=${lo%%"$c"*}
			c=${UP:${#p}:1}
			;;
		esac
		EU+=$c
	done
}

ev_w2u() { # Windows path -> EWU (C:\a\b -> /c/a/b); other paths unchanged
	local p=$1 d
	case $p in
	[A-Za-z]:\\* | [A-Za-z]:/* | [A-Za-z]:)
		d=${p:0:1}
		case $d in [A-Z])
			local lo=abcdefghijklmnopqrstuvwxyz UP=ABCDEFGHIJKLMNOPQRSTUVWXYZ q
			q=${UP%%"$d"*}
			d=${lo:${#q}:1}
			;;
		esac
		p=${p:2}
		p=${p//\\//}
		EWU="/$d$p"
		;;
	*) EWU=${p//\\//} ;;
	esac
	EWU=${EWU%/}
	[[ -z $EWU ]] && EWU=/
}

ev_expand() { # value -> EXP: %NAME% (Windows) and a leading ~ / $HOME / ${HOME}
	local s=$1 out="" nm v re='^[A-Za-z_][A-Za-z0-9_]*$'
	while [[ $s == *%*%* ]]; do
		out+=${s%%\%*}
		s=${s#*%}
		nm=${s%%\%*}
		s=${s#*%}
		v=""
		if [[ $nm =~ $re ]]; then
			v=${!nm:-}
			if [[ -z $v ]]; then
				ev_up "$nm"
				v=${!EU:-}
			fi
		fi
		if [[ -n $v ]]; then out+=$v; else out+="%$nm%"; fi
	done
	out+=$s
	case $out in
	"~" | "~/"*) out="${HOME:-}${out#\~}" ;;
	'$HOME' | '$HOME/'*) out="${HOME:-}${out#\$HOME}" ;;
	'${HOME}' | '${HOME}/'*) out="${HOME:-}${out#\$\{HOME\}}" ;;
	esac
	EXP=$out
}

ev_ver() { # text -> EVV, the first version-looking word in it
	local re='([0-9]+\.[0-9]+(\.[0-9]+)?([-+._][0-9A-Za-z]+)*)'
	EVV=""
	[[ $1 =~ $re ]] && EVV=${BASH_REMATCH[1]}
}

ev_secret() { # name : 0 when the value should be masked
	local u
	ev_up "$1"
	u=$EU
	case $u in PWD | OLDPWD) return 1 ;; esac
	case $u in *KEY* | *TOKEN* | *SECRET* | *PASS* | *PWD* | *CREDENTIAL* | *AUTH* | *PRIVATE*) return 0 ;; esac
	return 1
}

ev_mask() { # name value -> EVM (masked when the name looks secret)
	if ev_secret "$1" && [[ -n $2 ]]; then
		EVM="${2:0:2}… (${#2} chars, hidden — v shows it)"
	else
		EVM=$2
	fi
}

ev_cell() { # var text width : left-aligned, cut to width (ASCII tables only)
	local _t=$2
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%-*s' "$3" "$_t"
}

# --- Catalog ------------------------------------------------------------------
EV_BUILTIN=(
	"node|Node.js|node|--version|nvm fnm volta nvm-windows|winget=OpenJS.NodeJS.LTS brew=node apt=nodejs dnf=nodejs apk=nodejs"
	"python|Python|python3 python|--version|pyenv pyenv-win uv conda|winget=Python.Python.3.13 brew=python apt=python3 dnf=python3 apk=python3"
	"go|Go|go|version|goenv|winget=GoLang.Go brew=go apt=golang-go dnf=golang apk=go"
	"java|Java|java|-version|sdkman jenv|winget=EclipseAdoptium.Temurin.21.JDK brew=openjdk apt=default-jdk dnf=java-21-openjdk apk=openjdk21"
	"ruby|Ruby|ruby|--version|rbenv rvm|winget=RubyInstallerTeam.Ruby.3.3 brew=ruby apt=ruby-full dnf=ruby apk=ruby"
	"rust|Rust|rustc cargo|--version|rustup|winget=Rustlang.Rustup brew=rustup apt=rustup dnf=rustup apk=rustup"
	"php|PHP|php|--version||winget=PHP.PHP.8.3 brew=php apt=php-cli dnf=php-cli apk=php83"
	"dotnet|.NET SDK|dotnet|--version||winget=Microsoft.DotNet.SDK.8 brewcask=dotnet-sdk apt=dotnet-sdk-8.0 dnf=dotnet-sdk-8.0 apk=dotnet8-sdk"
	"deno|Deno|deno|--version||winget=DenoLand.Deno brew=deno"
	"bun|Bun|bun|--version||winget=Oven-sh.Bun brew=oven-sh/bun/bun"
	"git|Git|git|--version||winget=Git.Git brew=git apt=git dnf=git apk=git"
	"docker|Docker|docker|--version||winget=Docker.DockerDesktop brewcask=docker apt=docker.io dnf=moby-engine apk=docker"
	"kubectl|kubectl|kubectl|version --client||winget=Kubernetes.kubectl brew=kubectl apk=kubectl"
	"terraform|Terraform|terraform|version||winget=Hashicorp.Terraform brew=hashicorp/tap/terraform"
	"aws|AWS CLI|aws|--version||winget=Amazon.AWSCLI brew=awscli apt=awscli apk=aws-cli"
	"az|Azure CLI|az|--version||winget=Microsoft.AzureCLI brew=azure-cli"
	"gcloud|Google Cloud CLI|gcloud|--version||winget=Google.CloudSDK brewcask=google-cloud-sdk"
)

catalog_add() { # one catalog line -> appended to C_* (bad lines ignored)
	local line=${1%$'\r'} id nm bins va mg pk
	line=${line#"${line%%[![:space:]]*}"}
	[[ -z $line || $line == \#* ]] && return 1
	IFS='|' read -r id nm bins va mg pk <<<"$line"
	ev_trim "$id"
	id=$ET
	ev_trim "$nm"
	nm=$ET
	ev_trim "$bins"
	bins=$ET
	[[ -n $id && -n $nm && -n $bins ]] || return 1
	ev_trim "$va"
	va=$ET
	ev_trim "$mg"
	mg=$ET
	ev_trim "$pk"
	pk=$ET
	C_ID+=("$id")
	C_NAME+=("$nm")
	C_BINS+=("$bins")
	C_VARGS+=("${va:---version}")
	C_MGRS+=("$mg")
	C_PKG+=("$pk")
}

load_catalog() {
	local line
	C_ID=() C_NAME=() C_BINS=() C_VARGS=() C_MGRS=() C_PKG=()
	if [[ -r $CATALOG_FILE ]]; then
		while IFS= read -r line || [[ -n $line ]]; do catalog_add "$line"; done <"$CATALOG_FILE"
	fi
	if ((${#C_ID[@]} == 0)); then
		for line in "${EV_BUILTIN[@]}"; do catalog_add "$line"; done
	fi
	return 0
}

cat_index() { # runtime id -> CI (catalog index); 1 when unknown
	local i
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		[[ ${C_ID[$i]} == "$1" ]] && CI=$i && return 0
	done
	return 1
}

mgr_rt() { # manager -> MRT, the runtime it manages
	case $1 in
	nvm | fnm | volta | nvm-windows) MRT=node ;;
	pyenv | pyenv-win | uv | conda) MRT=python ;;
	goenv) MRT=go ;;
	sdkman | jenv) MRT=java ;;
	rbenv | rvm) MRT=ruby ;;
	rustup) MRT=rust ;;
	*) MRT="" ;;
	esac
}

# --- The toolbox block in the profile -------------------------------------------
# Everything this tool writes into a shell profile lives between these two
# lines (the same marked-block style as `cli.sh install`'s PATH block). The
# block is regenerated from its parsed state, so the parser and the writer
# must stay in step: vars, "# init: <mgr>" … "# end init" sections, one
# `export PATH="a:b:$PATH"` front line, "# dedupe PATH" and its snippet.
BLK_OPEN="# >>> cli-toolbox env >>>"
BLK_CLOSE="# <<< cli-toolbox env <<<"

ev_profile() { # -> PF, the profile file this tool manages
	if [[ -n ${ENV_PROFILE:-} ]]; then
		PF=$ENV_PROFILE
		return
	fi
	case ${SHELL##*/} in
	zsh) PF="${HOME:-}/.zshrc" ;;
	*) PF="${HOME:-}/.bashrc" ;;
	esac
}

ev_unesc() { # "quoted" value body -> EUV with \\ \" \` undone
	local s=$1 out="" c
	while [[ -n $s ]]; do
		c=${s:0:1}
		s=${s:1}
		if [[ $c == "\\" && -n $s ]]; then
			c=${s:0:1}
			s=${s:1}
		fi
		out+=$c
	done
	EUV=$out
}

ev_esc() { # value -> EEV for a double-quoted shell string ($ stays live)
	local s=${1//\\/\\\\}
	s=${s//\"/\\\"}
	s=${s//\`/\\\`}
	EEV=$s
}

block_read() { # file -> BV_NAME/BV_VAL, B_INITS, B_FRONT, B_DEDUP, B_EXTRA, B_HAS, B_EXISTS
	local f=$1 line inb=0 sect="" nm v re='^export[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)="(.*)"$'
	BV_NAME=() BV_VAL=() B_EXTRA=()
	B_INITS="" B_FRONT="" B_DEDUP=0 B_HAS=0 B_EXISTS=0
	[[ -f $f ]] || return 0
	B_EXISTS=1
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		if ((! inb)); then
			[[ $line == "$BLK_OPEN" ]] && inb=1 && B_HAS=1
			continue
		fi
		[[ $line == "$BLK_CLOSE" ]] && break
		case $line in
		"# Managed by toolbox env"*) continue ;;
		"# init: "*)
			sect=init
			B_INITS+="${line#\# init: } "
			continue
			;;
		"# end init")
			sect=""
			continue
			;;
		"# dedupe PATH")
			sect=dedupe
			B_DEDUP=1
			continue
			;;
		esac
		[[ -n $sect ]] && continue
		if [[ $line == 'export PATH="'*':$PATH"' ]]; then
			v=${line#export PATH=\"}
			B_FRONT=${v%:\$PATH\"}
			continue
		fi
		if [[ $line =~ $re ]]; then
			nm=${BASH_REMATCH[1]}
			ev_unesc "${BASH_REMATCH[2]}"
			BV_NAME+=("$nm")
			BV_VAL+=("$EUV")
			continue
		fi
		[[ -n $line ]] && B_EXTRA+=("$line")
	done <"$f"
	B_INITS=${B_INITS% }
	return 0
}

init_lines() { # manager -> IL (array): the profile lines that set it up
	IL=()
	case $1 in
	nvm)
		IL=('export NVM_DIR="$HOME/.nvm"' '[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"')
		;;
	fnm)
		IL=('[ -d "$HOME/.local/share/fnm" ] && export PATH="$HOME/.local/share/fnm:$PATH"'
			'command -v fnm >/dev/null 2>&1 && eval "$(fnm env --use-on-cd)"')
		;;
	volta) IL=('export VOLTA_HOME="$HOME/.volta"' 'export PATH="$VOLTA_HOME/bin:$PATH"') ;;
	pyenv)
		IL=('export PYENV_ROOT="$HOME/.pyenv"'
			'[ -d "$PYENV_ROOT/bin" ] && export PATH="$PYENV_ROOT/bin:$PATH"'
			'command -v pyenv >/dev/null 2>&1 && eval "$(pyenv init -)"')
		;;
	goenv)
		IL=('export GOENV_ROOT="$HOME/.goenv"'
			'[ -d "$GOENV_ROOT/bin" ] && export PATH="$GOENV_ROOT/bin:$PATH"'
			'command -v goenv >/dev/null 2>&1 && eval "$(goenv init -)"')
		;;
	rbenv)
		IL=('[ -d "$HOME/.rbenv/bin" ] && export PATH="$HOME/.rbenv/bin:$PATH"'
			'command -v rbenv >/dev/null 2>&1 && eval "$(rbenv init -)"')
		;;
	jenv)
		IL=('[ -d "$HOME/.jenv/bin" ] && export PATH="$HOME/.jenv/bin:$PATH"'
			'command -v jenv >/dev/null 2>&1 && eval "$(jenv init -)"')
		;;
	sdkman)
		IL=('export SDKMAN_DIR="$HOME/.sdkman"'
			'[ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ] && . "$SDKMAN_DIR/bin/sdkman-init.sh"')
		;;
	rvm) IL=('[ -s "$HOME/.rvm/scripts/rvm" ] && . "$HOME/.rvm/scripts/rvm"') ;;
	rustup) IL=('[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"') ;;
	*) return 1 ;;
	esac
}

block_text() { # state -> BT (array): the whole block, or empty when nothing is managed
	local i m
	BT=()
	((${#BV_NAME[@]} || ${#B_EXTRA[@]} || B_DEDUP)) || [[ -n $B_INITS || -n $B_FRONT ]] || return 0
	BT+=("$BLK_OPEN")
	BT+=("# Managed by toolbox env (tools/env). Edit it there: this block is rewritten.")
	for ((i = 0; i < ${#BV_NAME[@]}; i++)); do
		ev_esc "${BV_VAL[$i]}"
		BT+=("export ${BV_NAME[$i]}=\"$EEV\"")
	done
	for ((i = 0; i < ${#B_EXTRA[@]}; i++)); do BT+=("${B_EXTRA[$i]}"); done
	for m in $B_INITS; do
		init_lines "$m" || continue
		BT+=("# init: $m")
		BT+=("${IL[@]}")
		BT+=("# end init")
	done
	[[ -n $B_FRONT ]] && BT+=("export PATH=\"$B_FRONT:\$PATH\"")
	if ((B_DEDUP)); then
		BT+=("# dedupe PATH")
		BT+=('__ctb_r=$PATH: __ctb_p=')
		BT+=('while [ -n "$__ctb_r" ]; do __ctb_d=${__ctb_r%%:*}; __ctb_r=${__ctb_r#*:}; [ -n "$__ctb_d" ] || continue; case ":$__ctb_p:" in *":$__ctb_d:"*) ;; *) __ctb_p=${__ctb_p:+$__ctb_p:}$__ctb_d ;; esac; done')
		BT+=('export PATH="$__ctb_p"; unset __ctb_r __ctb_p __ctb_d')
	fi
	BT+=("$BLK_CLOSE")
}

# --- Scan (background job; also --list) ---------------------------------------
ev_split_path() { # PATH-like list -> EP (array)
	EP=()
	local r="${1}:"
	while [[ -n $r ]]; do
		EP+=("${r%%:*}")
		r=${r#*:}
	done
}

ev_index() { # -> DN (array, one per EP entry): "/name/name/…/" of every entry
	# One glob per folder (a readdir, no stat per file): stat is slow on Windows.
	local n d f l
	DN=()
	for ((n = 0; n < ${#EP[@]}; n++)); do
		d=${EP[$n]}
		l=/
		if [[ -n $d && -d $d ]]; then
			for f in "$d"/*; do
				[[ $f == "$d/*" ]] && break
				l+="${f##*/}/"
			done
		fi
		DN[n]=$l
	done
	DN_OK=1
}

ev_copies() { # name -> EC (array of paths): every executable with that name on PATH
	EC=()
	local n d f x c dup
	for ((n = 0; n < ${#EP[@]}; n++)); do
		d=${EP[$n]}
		[[ -n $d ]] || continue
		for x in "" .exe .cmd .bat; do
			[[ -z $x ]] || ev_win || break
			if ((${DN_OK:-0})); then
				[[ ${DN[$n]} == */"$1$x"/* ]] || continue
			fi
			f="$d/$1$x"
			[[ -f $f && -x $f ]] || continue
			dup=0
			for c in ${EC[@]+"${EC[@]}"}; do [[ $c -ef $f ]] && dup=1 && break; done
			((dup)) || EC+=("$f")
			break
		done
	done
}

ev_find() { # name [extra paths...] -> EF, the first executable found ("" when none)
	local n=$1 f
	shift
	ev_copies "$n"
	EF=${EC[0]:-}
	[[ -n $EF ]] && return 0
	for f in "$@"; do
		[[ -f $f && -x $f ]] && EF=$f && return 0
	done
	return 1
}

ev_owner() { # path -> EO, who put it there (a manager, brew, system …)
	local p=$1 h=${HOME:-/nonexistent}
	EO=system
	case $p in
	"${NVM_DIR:-$h/.nvm}"/*) EO=nvm ;;
	*/fnm_multishells/* | */fnm/node-versions/* | "${FNM_DIR:-$h/.local/share/fnm}"/*) EO=fnm ;;
	"${VOLTA_HOME:-$h/.volta}"/*) EO=volta ;;
	"$h"/.pyenv/pyenv-win/*) EO=pyenv-win ;;
	"${PYENV_ROOT:-$h/.pyenv}"/*) EO=pyenv ;;
	*/uv/python/*) EO=uv ;;
	*conda3/* | *miniconda*/* | *anaconda*/* | *miniforge*/* | *mambaforge*/*) EO=conda ;;
	"${GOENV_ROOT:-$h/.goenv}"/*) EO=goenv ;;
	"${SDKMAN_DIR:-$h/.sdkman}"/*) EO=sdkman ;;
	"$h"/.jenv/*) EO=jenv ;;
	"${RBENV_ROOT:-$h/.rbenv}"/*) EO=rbenv ;;
	"$h"/.rvm/*) EO=rvm ;;
	"${CARGO_HOME:-$h/.cargo}"/bin/*) EO=rustup ;;
	/opt/homebrew/* | /usr/local/Cellar/* | /home/linuxbrew/*) EO=brew ;;
	"$h"/scoop/*) EO=scoop ;;
	*/WinGet/Links/* | */WinGet/Packages/*) EO=winget ;;
	*/chocolatey/*) EO=choco ;;
	*/WindowsApps/*) EO=store ;;
	"$h"/*) EO=user ;;
	esac
	if [[ $EO == system && -n ${NVM_HOME:-} ]]; then
		ev_w2u "${NVM_SYMLINK:-}"
		[[ -n ${NVM_SYMLINK:-} && $p == "$EWU"/* ]] && EO=nvm-windows
	fi
}

ev_mgr_scan() { # mgr path -> V|rt|mgr|version|default|path lines
	local m=$1 p=$2 line v def="" d x f hop=0 g=""
	case $m in
	nvm)
		d=${NVM_DIR:-$HOME/.nvm}
		[[ -r $d/alias/default ]] && read -r def <"$d/alias/default"
		while [[ -n $def && -r $d/alias/$def ]] && ((hop < 3)); do
			read -r def <"$d/alias/$def"
			hop=$((hop + 1))
		done
		def=${def#v}
		for x in "$d"/versions/node/v*; do
			[[ -d $x ]] || continue
			v=${x##*/v}
			f=0
			[[ -n $def && ($v == "$def" || $v == "$def".*) ]] && f=1
			printf 'V|node|nvm|%s|%s|%s\n' "$v" "$f" "$x/bin"
		done
		;;
	nvm-windows)
		ev_w2u "${NVM_HOME:-}"
		d=$EWU
		for x in "$d"/v[0-9]*; do
			[[ -d $x ]] || continue
			printf 'V|node|nvm-windows|%s|0|%s\n' "${x##*/v}" "$x"
		done
		;;
	fnm)
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ $line == *v[0-9]* ]] || continue
			v=${line#*v}
			v=${v%% *}
			f=0
			[[ $line == *default* ]] && f=1
			printf 'V|node|fnm|%s|%s|\n' "$v" "$f"
		done < <("$p" list 2>/dev/null)
		;;
	volta)
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ $line == *node@* ]] || continue
			v=${line#*node@}
			v=${v%% *}
			f=0
			[[ $line == *default* ]] && f=1
			printf 'V|node|volta|%s|%s|\n' "$v" "$f"
		done < <("$p" list node --format plain 2>/dev/null)
		;;
	pyenv | pyenv-win | goenv | rbenv | jenv)
		mgr_rt "$m"
		g=$("$p" global 2>/dev/null)
		g=${g%%$'\n'*}
		g=${g%$'\r'}
		while IFS= read -r line; do
			line=${line%$'\r'}
			line=${line#\* }
			ev_trim "$line"
			v=${ET%% (set by*}
			v=${v%% *}
			[[ -z $v || $v == system ]] && continue
			f=0
			[[ $v == "$g" ]] && f=1
			printf 'V|%s|%s|%s|%s|\n' "$MRT" "$m" "$v" "$f"
		done < <("$p" versions --bare 2>/dev/null || "$p" versions 2>/dev/null)
		;;
	uv)
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in cpython-* | pypy-* | graalpy-*) ;; *) continue ;; esac
			v=${line%% *}
			x=${v#*-}
			x=${x%%-*}
			d=${line#"$v"}
			ev_trim "$d"
			case $g in *" ${v%%-*}-$x "*) continue ;; esac
			g+=" ${v%%-*}-$x "
			printf 'V|python|uv|%s|0|%s\n' "${v%%-*}-$x" "${ET%% -> *}"
		done < <("$p" python list --only-installed --python-preference only-managed 2>/dev/null)
		;;
	conda)
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -z $line || $line == \#* ]] && continue
			v=${line%% *}
			f=0
			[[ $line == *" * "* ]] && f=1
			d=${line##* }
			[[ -z $v ]] && continue
			printf 'V|python|conda|env:%s|%s|%s\n' "$v" "$f" "$d"
		done < <("$p" env list 2>/dev/null)
		;;
	sdkman)
		d="${SDKMAN_DIR:-$HOME/.sdkman}/candidates/java"
		for x in "$d"/*; do
			[[ -d $x && ${x##*/} != current ]] || continue
			f=0
			[[ -e $d/current && $x -ef $d/current ]] && f=1
			printf 'V|java|sdkman|%s|%s|%s\n' "${x##*/}" "$f" "$x/bin"
		done
		;;
	rvm)
		d="$HOME/.rvm/rubies"
		for x in "$d"/ruby-*; do
			[[ -d $x ]] || continue
			f=0
			[[ -e $d/default && $x -ef $d/default ]] && f=1
			printf 'V|ruby|rvm|%s|%s|%s\n' "${x##*/ruby-}" "$f" "$x/bin"
		done
		;;
	rustup)
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line ]] || continue
			[[ $line == "no installed"* || $line == error* ]] && continue
			v=${line%% *}
			f=0
			[[ $line == *default* ]] && f=1
			printf 'V|rust|rustup|%s|%s|\n' "$v" "$f"
		done < <("$p" toolchain list 2>/dev/null)
		;;
	esac
	return 0
}

ev_pins() { # project dir -> Q|rt|file|value lines
	local d=$1 f line v k
	[[ -d $d ]] || return 0
	for f in .nvmrc .node-version; do
		[[ -r $d/$f ]] && read -r v <"$d/$f" && printf 'Q|node|%s|%s\n' "$f" "${v%$'\r'}"
	done
	[[ -r $d/.python-version ]] && read -r v <"$d/.python-version" && printf 'Q|python|.python-version|%s\n' "${v%$'\r'}"
	[[ -r $d/.go-version ]] && read -r v <"$d/.go-version" && printf 'Q|go|.go-version|%s\n' "${v%$'\r'}"
	[[ -r $d/.java-version ]] && read -r v <"$d/.java-version" && printf 'Q|java|.java-version|%s\n' "${v%$'\r'}"
	[[ -r $d/.ruby-version ]] && read -r v <"$d/.ruby-version" && printf 'Q|ruby|.ruby-version|%s\n' "${v%$'\r'}"
	if [[ -r $d/.sdkmanrc ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ $line == java=* ]] && printf 'Q|java|.sdkmanrc|%s\n' "${line#java=}"
		done <"$d/.sdkmanrc"
	fi
	for f in rust-toolchain.toml rust-toolchain; do
		[[ -r $d/$f ]] || continue
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			*channel*=*)
				v=${line#*=}
				v=${v//\"/}
				ev_trim "$v"
				printf 'Q|rust|%s|%s\n' "$f" "$ET"
				break
				;;
			"[toolchain]" | "") ;;
			*)
				[[ $f == rust-toolchain ]] && printf 'Q|rust|%s|%s\n' "$f" "$line" && break
				;;
			esac
		done <"$d/$f"
	done
	if [[ -r $d/go.mod ]]; then
		v=""
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			"toolchain go"*) v=${line#toolchain go} ;;
			"go "[0-9]*) [[ -z $v ]] && v=${line#go } ;;
			esac
		done <"$d/go.mod"
		[[ -n $v ]] && printf 'Q|go|go.mod|%s\n' "$v"
	fi
	if [[ -r $d/.tool-versions ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -z $line || $line == \#* ]] && continue
			k=${line%% *}
			v=${line#* }
			v=${v%% *}
			case $k in nodejs) k=node ;; golang) k=go ;; esac
			printf 'Q|%s|.tool-versions|%s\n' "$k" "$v"
		done <"$d/.tool-versions"
	fi
	return 0
}

ev_reg_parse() { # one `reg query` value line -> RQN RQT RQV (1 when not a value line)
	local l=$1 r
	l=${l%$'\r'}
	[[ $l == "    "*"    REG_"* ]] || return 1
	l=${l#"${l%%[![:space:]]*}"}
	RQN=${l%%    *}
	r=${l#*    }
	RQT=${r%%    *}
	if [[ $r == *"    "* ]]; then RQV=${r#*    }; else RQV=""; fi
	return 0
}

scan_job() {
	prog_total 3
	local os=linux sh T n i j k d f b c v m line w kind owner first ok nb dup src pl_seen_list=""
	ev_win && os=windows
	case ${OSTYPE:-} in darwin*) os=macos ;; esac
	sh=${SHELL##*/}
	ev_profile
	# Temp files share one prefix (no mkdir: every fork costs ~1 s on Windows).
	T="${TMPDIR:-/tmp}/ctb-env.$$.$RANDOM."
	: >"${T}names" 2>/dev/null || T=""
	local pm=""
	ev_split_path "$PATH"
	ev_win && shopt -s nocasematch
	ev_index
	for m in winget brew apt-get dnf apk; do
		ev_find "$m" && pm=$m && break
	done
	[[ $os == windows && $pm != winget ]] && pm=""
	printf 'H|%s|%s|%s|%s\n' "$os" "${sh:-sh}" "$PF" "$pm"

	ev_split_path "$PATH"
	local -a path_e=("${EP[@]}")
	local wn=0
	[[ $os == windows ]] && shopt -s nocasematch && wn=1

	# macOS ships stubs that pop up an "install the developer tools" dialog.
	local clt=1
	if [[ $os == macos ]]; then
		[[ -x /usr/bin/xcode-select ]] && { /usr/bin/xcode-select -p >/dev/null 2>&1 || clt=0; }
	fi

	# Every copy of every runtime binary, probed in parallel under a watchdog.
	# Versions of plain binaries are cached until the binary changes; copies a
	# manager controls (shims, nvm's link) are always asked again.
	local cache="${TMPDIR:-/tmp}/cli-toolbox-env.${USER:-${USERNAME:-u}}.cache" ck cv nprobe
	local -a cp_rt=() cp_name=() cp_path=() cp_kind=() cp_ver=() pids=() ca_p=() ca_v=()
	if [[ -r $cache ]]; then
		while IFS='|' read -r ck cv; do
			ca_p+=("$ck")
			ca_v+=("$cv")
		done <"$cache"
	fi
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		nprobe=0
		for b in ${C_BINS[$i]}; do
			ev_copies "$b"
			for f in ${EC[@]+"${EC[@]}"}; do
				kind=bin
				[[ $f == */WindowsApps/* && ! -s $f ]] && kind=alias
				if [[ $os == macos && $f == /usr/bin/* ]]; then
					case $b in git | python3) ((clt)) || kind=stub ;; java) [[ -x /usr/libexec/java_home ]] && { /usr/libexec/java_home >/dev/null 2>&1 || kind=stub; } ;; esac
				fi
				k=${#cp_path[@]}
				cp_rt+=("$i")
				cp_name+=("$b")
				cp_path+=("$f")
				cp_kind+=("$kind")
				cv=""
				ev_owner "$f"
				if [[ $kind == bin && $EO != nvm* && $EO != pyenv* && $EO != rbenv && $EO != goenv && $EO != jenv && $EO != rustup && $EO != fnm && $EO != volta && -r $cache && ! $f -nt $cache ]]; then
					for ((j = 0; j < ${#ca_p[@]}; j++)); do [[ ${ca_p[$j]} == "$f" ]] && cv=${ca_v[$j]} && break; done
				fi
				cp_ver+=("$cv")
				if [[ $kind == bin && -z $cv && -n $T ]] && ((nprobe < 3)); then
					nprobe=$((nprobe + 1))
					# shellcheck disable=SC2086 # the version args are words
					(cd / && exec "$f" ${C_VARGS[$i]}) </dev/null >"${T}p$k" 2>&1 &
					pids+=($!)
				elif [[ $kind == bin && -z $cv ]]; then
					cp_kind[k]=later
				fi
			done
		done
	done

	# Version managers.
	local -a mg_id=() mg_path=()
	local h=${HOME:-/nonexistent}
	[[ -s ${NVM_DIR:-$h/.nvm}/nvm.sh ]] && mg_id+=(nvm) && mg_path+=("${NVM_DIR:-$h/.nvm}")
	if [[ $os == windows && -n ${NVM_HOME:-} ]]; then
		mg_id+=(nvm-windows)
		ev_w2u "$NVM_HOME"
		mg_path+=("$EWU")
	fi
	ev_find fnm "${FNM_DIR:-$h/.local/share/fnm}/fnm" && mg_id+=(fnm) && mg_path+=("$EF")
	ev_find volta "${VOLTA_HOME:-$h/.volta}/bin/volta" && mg_id+=(volta) && mg_path+=("$EF")
	if [[ -d $h/.pyenv/pyenv-win ]]; then
		ev_find pyenv "$h/.pyenv/pyenv-win/bin/pyenv" && mg_id+=(pyenv-win) && mg_path+=("$EF")
	else
		ev_find pyenv "${PYENV_ROOT:-$h/.pyenv}/bin/pyenv" && mg_id+=(pyenv) && mg_path+=("$EF")
	fi
	ev_find uv && mg_id+=(uv) && mg_path+=("$EF")
	ev_find conda "${CONDA_EXE:-/nonexistent}" && mg_id+=(conda) && mg_path+=("$EF")
	ev_find goenv "${GOENV_ROOT:-$h/.goenv}/bin/goenv" && mg_id+=(goenv) && mg_path+=("$EF")
	[[ -d ${SDKMAN_DIR:-$h/.sdkman}/candidates ]] && mg_id+=(sdkman) && mg_path+=("${SDKMAN_DIR:-$h/.sdkman}")
	ev_find jenv "$h/.jenv/bin/jenv" && mg_id+=(jenv) && mg_path+=("$EF")
	ev_find rbenv "${RBENV_ROOT:-$h/.rbenv}/bin/rbenv" && mg_id+=(rbenv) && mg_path+=("$EF")
	[[ -d $h/.rvm/rubies ]] && mg_id+=(rvm) && mg_path+=("$h/.rvm")
	ev_find rustup "${CARGO_HOME:-$h/.cargo}/bin/rustup" "${CARGO_HOME:-$h/.cargo}/bin/rustup.exe" && mg_id+=(rustup) && mg_path+=("$EF")
	if [[ -n $T ]]; then
		for ((j = 0; j < ${#mg_id[@]}; j++)); do
			ev_mgr_scan "${mg_id[$j]}" "${mg_path[$j]}" >"${T}m$j" 2>/dev/null &
			pids+=($!)
		done
	fi

	# Windows: the registry's user and system PATH and user variables, read in
	# the background with the probes.
	local ureg="" sreg="" utype=""
	local -a regv_n=() regv_t=() regv_v=()
	if [[ $os == windows && -n $T ]]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' reg query 'HKCU\Environment' >"${T}ru" 2>/dev/null &
		pids+=($!)
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' reg query 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' /v Path >"${T}rs" 2>/dev/null &
		pids+=($!)
	fi
	# PATH entries: existence, duplicates, executables (for the shadow map).
	local -a p_ok=() p_nb=() p_dup=()
	for ((n = 0; n < ${#path_e[@]}; n++)); do
		d=${path_e[$n]}
		ok=1 nb=0 dup=""
		if [[ -z $d ]]; then
			ok=2
		elif [[ ! -d $d ]]; then
			ok=0
		fi
		for ((j = 0; j < n; j++)); do
			if [[ ${path_e[$j]%/} == "${d%/}" ]] || { ((ok == 1)) && [[ ${path_e[$j]} -ef $d ]]; }; then
				dup=$((j + 1))
				break
			fi
		done
		if ((ok == 1)) && [[ -z $dup && -n $T ]]; then
			if [[ $os == windows ]]; then
				for f in "$d"/*.[eE][xX][eE] "$d"/*.[cC][mM][dD] "$d"/*.[bB][aA][tT] "$d"/*.[cC][oO][mM]; do
					[[ $f == *"/*."* ]] && continue
					nb=$((nb + 1))
					printf '%s\t%s\n' "$n" "${f##*/}"
				done >>"${T}names"
			else
				for f in "$d"/*; do
					[[ -f $f && -x $f ]] || continue
					nb=$((nb + 1))
					printf '%s\t%s\n' "$n" "${f##*/}"
				done >>"${T}names"
			fi
		fi
		p_ok+=("$ok")
		p_nb+=("$nb")
		p_dup+=("$dup")
	done

	# Wait for the probes and manager listings (watchdog: EV_TMO seconds).
	if ((${#pids[@]})); then
		(
			sleep "$EV_TMO"
			for k in "${pids[@]}"; do
				kill -0 "$k" 2>/dev/null && printf '%s\n' "$k" >>"${T}killed" && kill "$k" 2>/dev/null
			done
		) &
		local wd=$!
		wait "${pids[@]}" 2>/dev/null
		kill "$wd" 2>/dev/null
	fi

	if [[ $os == windows && -n $T ]]; then
		while IFS= read -r line; do
			ev_reg_parse "$line" || continue
			if [[ $RQN == Path ]]; then
				ureg=$RQV utype=$RQT
			else
				regv_n+=("$RQN")
				regv_t+=("$RQT")
				regv_v+=("$RQV")
			fi
		done <"${T}ru"
		while IFS= read -r line; do
			ev_reg_parse "$line" || continue
			[[ $RQN == Path ]] && sreg=$RQV
		done <"${T}rs"
	fi

	prog_step
	# Shadow map: names that an earlier PATH entry already provides.
	# Per entry also: up to 24 hidden names, the entries that win over it
	# ("by", 1-based) and the later entries it wins over ("over"). Tabs are
	# whitespace to read, so an empty field travels as "-".
	local -a s_shd=() s_shs=() s_ex=() s_by=() s_ov=()
	if [[ -n $T && -s ${T}names ]]; then
		while IFS=$'\t' read -r k i j v w x; do
			s_shd[k]=$i
			s_shs[k]=$j
			s_ex[k]=${v#-}
			s_by[k]=${w#-}
			s_ov[k]=${x#-}
		done < <(awk -F'\t' -v win=$wn '
			{ n = $2; if (win) { n = tolower(n); sub(/\.(exe|cmd|bat|com)$/, "", n) }
			  if (n in first) { if (first[n] != $1) { f = first[n]; shd[$1]++; shs[f]++
			      if (cnt[$1] < 24) { ex[$1] = ex[$1] (cnt[$1] ? " " : "") n; cnt[$1]++ }
			      if (!((f, $1) in pr)) { pr[f, $1] = 1
			          by[$1] = by[$1] (by[$1] == "" ? "" : " ") (f + 1)
			          ov[f] = ov[f] (ov[f] == "" ? "" : " ") ($1 + 1) } } }
			  else first[n] = $1 }
			END { for (i in shd) printf "%s\t%d\t%d\t%s\t%s\t%s\n", i, shd[i], shs[i] + 0, ex[i], by[i], (i in ov) ? ov[i] : "-"
			      for (i in shs) if (!(i in shd)) printf "%s\t0\t%d\t-\t-\t%s\n", i, shs[i], ov[i] }' "${T}names")
	fi

	prog_step
	# Where each PATH entry comes from: profile lines, the block, the registry.
	local -a pl_file=() pl_no=() pl_text=() pl_blk=()
	local pfile ln inb hpre="${HOME:-/nonexistent}"
	for pfile in "$h/.bashrc" "$h/.bash_profile" "$h/.bash_login" "$h/.profile" "$h/.zshrc" "$h/.zprofile" "$h/.zshenv" "$PF"; do
		[[ -r $pfile ]] || continue
		case " ${pl_seen_list:-} " in *" $pfile "*) continue ;; esac
		pl_seen_list="${pl_seen_list:-} $pfile"
		ln=0 inb=0
		while IFS= read -r line || [[ -n $line ]]; do
			ln=$((ln + 1))
			line=${line%$'\r'}
			[[ $line == "$BLK_OPEN" ]] && inb=1
			[[ $line == "$BLK_CLOSE" ]] && inb=0
			ev_trim "$line"
			[[ $ET == \#* ]] && continue
			case $line in *PATH*)
				pl_file+=("$pfile")
				pl_no+=("$ln")
				pl_text+=("$line")
				pl_blk+=("$inb")
				;;
			esac
		done <"$pfile"
	done
	local -a ru=() su=()
	if [[ $os == windows ]]; then
		local r e
		r="$ureg;"
		while [[ -n $r ]]; do
			e=${r%%;*}
			r=${r#*;}
			[[ -n $e ]] || continue
			ev_expand "$e"
			ev_w2u "$EXP"
			ru+=("$EWU")
			printf 'U|%s|%s\n' "${e//|/!}" "${EWU//|/!}"
		done
		printf 'Y|%s\n' "${utype:-REG_EXPAND_SZ}"
		r="$sreg;"
		while [[ -n $r ]]; do
			e=${r%%;*}
			r=${r#*;}
			[[ -n $e ]] || continue
			ev_expand "$e"
			ev_w2u "$EXP"
			su+=("$EWU")
		done
	fi
	local fm1 fm2 fm3 fm4 mg
	for ((n = 0; n < ${#path_e[@]}; n++)); do
		d=${path_e[$n]%/}
		[[ -z $d ]] && d=${path_e[$n]}
		src=inherited
		if [[ -n $d ]]; then
			fm1=$d fm2=$d fm3=$d fm4=$d
			if [[ $d == "$hpre"/* ]]; then
				fm2="\$HOME${d#"$hpre"}"
				fm3="\${HOME}${d#"$hpre"}"
				fm4="~${d#"$hpre"}"
			fi
			for ((j = 0; j < ${#pl_text[@]}; j++)); do
				line=${pl_text[$j]}
				if [[ $line == *"$fm1"* || $line == *"$fm2"* || $line == *"$fm3"* || $line == *"$fm4"* ]]; then
					if ((pl_blk[j])); then
						src=block
					else
						ev_tilde "${pl_file[$j]}"
						src="$ETL:${pl_no[$j]}"
					fi
					break
				fi
			done
			if [[ $src == inherited ]]; then
				for e in ${ru[@]+"${ru[@]}"}; do [[ $e == "$d" ]] && src="user registry" && break; done
			fi
			if [[ $src == inherited ]]; then
				for e in ${su[@]+"${su[@]}"}; do [[ $e == "$d" ]] && src="system registry" && break; done
			fi
			if [[ $src == inherited ]]; then
				case $d in
				"${PYENV_ROOT:-$h/.pyenv}/shims") src="pyenv init" ;;
				"${RBENV_ROOT:-$h/.rbenv}/shims") src="rbenv init" ;;
				"${GOENV_ROOT:-$h/.goenv}/shims") src="goenv init" ;;
				"$h/.jenv/shims") src="jenv init" ;;
				"${NVM_DIR:-$h/.nvm}"/*) src="nvm (nvm use)" ;;
				*/fnm_multishells/*) src="fnm env" ;;
				"${SDKMAN_DIR:-$h/.sdkman}"/*) src="sdkman init" ;;
				esac
			fi
			if [[ $src == inherited ]]; then
				if [[ $os == windows ]]; then
					case $d in /mingw64/bin | /usr/bin | /bin | /usr/local/bin | /usr/bin/vendor_perl | /usr/bin/core_perl | /usr/lib/lapack | /cmd | /mingw64/libexec/git-core | "$h/bin") src="Git Bash" ;; esac
				elif [[ $os == macos ]]; then
					case $d in /usr/bin | /bin | /usr/sbin | /sbin | /usr/local/bin) src="/etc/paths" ;; esac
					for f in /etc/paths.d/*; do
						[[ -r $f ]] || continue
						while IFS= read -r line; do [[ $line == "$d" ]] && src=$f; done <"$f"
					done
				else
					case $d in /usr/local/sbin | /usr/local/bin | /usr/sbin | /usr/bin | /sbin | /bin | /usr/games | /usr/local/games | /snap/bin) src=system ;; esac
				fi
			fi
		fi
		v=${s_ex[$n]:-}
		printf 'P|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$((n + 1))" "${path_e[$n]//|/!}" "${p_ok[$n]}" "${p_nb[$n]}" \
			"${p_dup[$n]}" "$src" "${s_shd[$n]:-0}" "${s_shs[$n]:-0}" "$v" "${s_by[$n]:-}" "${s_ov[$n]:-}"
	done

	# Managers: initialised in this shell? set up in a profile?
	local prof_all="" rt init prof
	for pfile in "$h/.bashrc" "$h/.bash_profile" "$h/.bash_login" "$h/.profile" "$h/.zshrc" "$h/.zprofile" "$h/.zshenv" "$PF"; do
		[[ -r $pfile ]] || continue
		while IFS= read -r line || [[ -n $line ]]; do
			ev_trim "$line"
			[[ $ET == \#* && $ET != "# init: "* ]] && continue
			prof_all+="$line"$'\n'
		done <"$pfile"
	done
	local pj=":${PATH}:"
	for ((j = 0; j < ${#mg_id[@]}; j++)); do
		m=${mg_id[$j]}
		mgr_rt "$m"
		rt=$MRT
		init=1 prof=1
		case $m in
		nvm)
			[[ -n ${NVM_DIR:-} || $pj == *":${mg_path[$j]}/versions/"* ]] || init=0
			[[ $prof_all == *nvm.sh* ]] || prof=0
			;;
		fnm)
			[[ -n ${FNM_MULTISHELL_PATH:-} || $pj == *fnm_multishells* ]] || init=0
			[[ $prof_all == *"fnm env"* ]] || prof=0
			;;
		volta)
			[[ $pj == *":${VOLTA_HOME:-$h/.volta}/bin:"* ]] || init=0
			[[ $prof_all == *VOLTA_HOME* || $os == windows ]] || prof=0
			;;
		pyenv)
			[[ $pj == *":${PYENV_ROOT:-$h/.pyenv}/shims:"* ]] || init=0
			[[ $prof_all == *"pyenv init"* ]] || prof=0
			;;
		goenv)
			[[ $pj == *":${GOENV_ROOT:-$h/.goenv}/shims:"* ]] || init=0
			[[ $prof_all == *"goenv init"* ]] || prof=0
			;;
		rbenv)
			[[ $pj == *":${RBENV_ROOT:-$h/.rbenv}/shims:"* ]] || init=0
			[[ $prof_all == *"rbenv init"* ]] || prof=0
			;;
		jenv)
			[[ $pj == *":$h/.jenv/shims:"* ]] || init=0
			[[ $prof_all == *"jenv init"* ]] || prof=0
			;;
		sdkman)
			[[ -n ${SDKMAN_DIR:-} ]] || init=0
			[[ $prof_all == *sdkman-init* ]] || prof=0
			;;
		rvm)
			[[ -n ${rvm_path:-} || $pj == *":$h/.rvm/bin:"* ]] || init=0
			[[ $prof_all == *scripts/rvm* ]] || prof=0
			;;
		rustup)
			[[ $pj == *":${CARGO_HOME:-$h/.cargo}/bin:"* ]] || init=0
			[[ $prof_all == *.cargo/env* || $prof_all == *.cargo/bin* || $os == windows ]] || prof=0
			;;
		esac
		printf 'M|%s|%s|%s|%s|%s\n' "$m" "$rt" "${mg_path[$j]//|/!}" "$init" "$prof"
		if [[ -n $T && -r ${T}m$j ]]; then
			while IFS= read -r line || [[ -n $line ]]; do printf '%s\n' "$line"; done <"${T}m$j"
		fi
	done

	# Runtimes: every copy with its version, the winner, its owner.
	local killed=" " cache_new=""
	[[ -n $T && -r ${T}killed ]] && while IFS= read -r line; do killed+="$line "; done <"${T}killed"
	local win wver wown note st out
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		win="" wver="" wown="" note="" st=missing
		for ((k = 0; k < ${#cp_path[@]}; k++)); do
			[[ ${cp_rt[$k]} == "$i" ]] || continue
			v=${cp_ver[$k]}
			out=""
			if [[ -z $v && ${cp_kind[$k]} == bin && -n $T && -r ${T}p$k ]]; then
				IFS= read -r -d '' out <"${T}p$k" || true
				ev_ver "$out"
				v=$EVV
				[[ -n $v ]] && cache_new+="${cp_path[$k]}|$v"$'\n'
			fi
			ev_owner "${cp_path[$k]}"
			owner=$EO
			kind=${cp_kind[$k]}
			if [[ $kind == bin && -z $v && ${cp_kind[$k]} == bin ]]; then
				kind=broken
			fi
			[[ $kind == later ]] && kind=bin v=""
			printf 'W|%s|%s|%s|%s|%s|%s\n' "$i" "${cp_name[$k]}" "${cp_path[$k]//|/!}" "${v:--}" "$kind" "$owner"
			if [[ -z $win && $kind == bin ]]; then
				win=${cp_path[$k]} wver=$v wown=$owner st=ok
			fi
			if [[ $st == missing && $kind != bin ]]; then
				st=$kind
				[[ $kind == broken ]] && note="no version from ${cp_path[$k]##*/} within ${EV_TMO}s" && win=${cp_path[$k]} wown=$owner
			fi
		done
		[[ $st == alias ]] && note="only the Microsoft Store alias is on PATH"
		[[ $st == stub ]] && note="macOS stub: needs the Command Line Tools / a JDK"
		printf 'R|%s|%s|%s|%s|%s|%s\n' "$i" "$st" "$wver" "${win//|/!}" "$wown" "$note"
	done
	if [[ -n $cache_new ]]; then
		{
			for ((j = 0; j < ${#ca_p[@]}; j++)); do
				[[ $cache_new == *"${ca_p[$j]}|"* ]] || printf '%s|%s\n' "${ca_p[$j]}" "${ca_v[$j]}"
			done
			printf '%s' "$cache_new"
		} >"$cache" 2>/dev/null
	fi

	ev_pins "$EV_PROJ"

	# Variables: profile assignments, the block, the registry, well-known env.
	local re='^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$' nm val seen=" "
	pl_seen_list=""
	for pfile in "$h/.bashrc" "$h/.bash_profile" "$h/.bash_login" "$h/.profile" "$h/.zshrc" "$h/.zprofile" "$h/.zshenv" "$PF"; do
		[[ -r $pfile ]] || continue
		case " ${pl_seen_list:-} " in *" $pfile "*) continue ;; esac
		pl_seen_list="${pl_seen_list:-} $pfile"
		ln=0 inb=0
		local sect=""
		while IFS= read -r line || [[ -n $line ]]; do
			ln=$((ln + 1))
			line=${line%$'\r'}
			[[ $line == "$BLK_OPEN" ]] && inb=1 && continue
			[[ $line == "$BLK_CLOSE" ]] && inb=0 && continue
			if ((inb)); then
				case $line in "# init: "* | "# dedupe PATH") sect=x ;; "# end init") sect="" && continue ;; esac
				[[ -n $sect ]] && continue
			fi
			[[ $line =~ $re ]] || continue
			nm=${BASH_REMATCH[2]}
			val=${BASH_REMATCH[3]}
			[[ $nm == PATH ]] && continue
			case $val in \"*\") val=${val#\"} && val=${val%\"} ;; \'*\') val=${val#\'} && val=${val%\'} ;; esac
			ev_tilde "$pfile"
			kind=profile
			((inb)) && kind=block
			printf 'E|%s|%s|%s|%s|%s|\n' "$nm" "${val//|/!}" "$ETL" "$ln" "$kind"
			seen+="$nm "
		done <"$pfile"
	done
	for ((j = 0; j < ${#regv_n[@]}; j++)); do
		printf 'E|%s|%s|user registry|0|registry|%s\n' "${regv_n[$j]}" "${regv_v[$j]//|/!}" "${regv_t[$j]}"
		seen+="${regv_n[$j]} "
	done
	for nm in JAVA_HOME GOPATH GOROOT NVM_DIR PYENV_ROOT CARGO_HOME RUSTUP_HOME ANDROID_HOME \
		ANDROID_SDK_ROOT DOTNET_ROOT VOLTA_HOME SDKMAN_DIR CONDA_PREFIX VIRTUAL_ENV PIPX_HOME \
		GEM_HOME NODE_OPTIONS EDITOR VISUAL LANG; do
		[[ -n ${!nm:-} ]] || continue
		case $seen in *" $nm "*) continue ;; esac
		val=${!nm}
		printf 'E|%s|%s|environment|0|inherited|\n' "$nm" "${val//|/!}"
	done

	# The toolbox block in the managed profile.
	block_read "$PF"
	ev_tilde "$PF"
	printf 'B|%s|%s|%s|%s|%s|%s\n' "$ETL" "$B_EXISTS" "$B_HAS" "$B_DEDUP" "${B_FRONT//|/!}" "$B_INITS"
	# bash reads ~/.bash_profile (not ~/.bashrc) in a login shell.
	if [[ $PF == "$h/.bashrc" && -r $h/.bash_profile ]]; then
		IFS= read -r -d "" line <"$h/.bash_profile" || true
		[[ $line == *bashrc* ]] || printf 'Z|bashprofile\n'
	fi

	((wn)) && shopt -u nocasematch
	[[ -n $T ]] && rm -f -- "$T"*
	prog_step
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i xb xo got=0 n
	local -a rt_ver=()
	R_STATE=() R_VER=() R_PATH=() R_OWNER=() R_NOTE=()
	W_RT=() W_NAME=() W_PATH=() W_VER=() W_KIND=() W_OWNER=()
	M_ID=() M_RT=() M_PATH=() M_INIT=() M_PROF=()
	V_RT=() V_MGR=() V_VER=() V_DEF=() V_CUR=() V_PATH=()
	Q_RT=() Q_FILE=() Q_VAL=()
	P_DIR=() P_OK=() P_NBIN=() P_DUP=() P_SRC=() P_SHD=() P_SHS=() P_EX=() P_BY=() P_OV=()
	E_NAME=() E_VAL=() E_SRC=() E_LINE=() E_KIND=() E_ISSUE=() E_TYPE=()
	X_SEV=() X_TEXT=() X_SHEET=() X_KEY=() X_FIX=()
	U_RAW=() U_UNIX=() U_TYPE=""
	EV_BPROF=0
	for ((n = 0; n < ${#C_ID[@]}; n++)); do
		R_STATE+=(missing)
		R_VER+=("")
		R_PATH+=("")
		R_OWNER+=("")
		R_NOTE+=("")
	done
	while IFS='|' read -r tag a b c d e f g h i xb xo; do
		case $tag in
		H) H_OS=$a H_SHELL=$b H_PROFILE=$c H_PM=$d got=1 ;;
		R) R_STATE[a]=$b R_VER[a]=$c R_PATH[a]=$d R_OWNER[a]=$e R_NOTE[a]=$f ;;
		W)
			W_RT+=("$a")
			W_NAME+=("$b")
			W_PATH+=("$c")
			W_VER+=("$d")
			W_KIND+=("$e")
			W_OWNER+=("$f")
			;;
		M)
			M_ID+=("$a")
			M_RT+=("$b")
			M_PATH+=("$c")
			M_INIT+=("$d")
			M_PROF+=("$e")
			;;
		V)
			V_RT+=("$a")
			V_MGR+=("$b")
			V_VER+=("$c")
			V_DEF+=("${d:-0}")
			V_CUR+=(0)
			V_PATH+=("$e")
			;;
		Q)
			Q_RT+=("$a")
			Q_FILE+=("$b")
			Q_VAL+=("$c")
			;;
		P)
			P_DIR+=("$b")
			P_OK+=("$c")
			P_NBIN+=("$d")
			P_DUP+=("$e")
			P_SRC+=("$f")
			P_SHD+=("${g:-0}")
			P_SHS+=("${h:-0}")
			P_EX+=("$i")
			P_BY+=("$xb")
			P_OV+=("$xo")
			;;
		E)
			E_NAME+=("$a")
			E_VAL+=("$b")
			E_SRC+=("$c")
			E_LINE+=("$d")
			E_KIND+=("$e")
			E_ISSUE+=("")
			E_TYPE+=("$f")
			;;
		U)
			U_RAW+=("$a")
			U_UNIX+=("$b")
			;;
		Y) U_TYPE=$a ;;
		B) B_FILE=$a B_EXISTS=$b B_HAS=$c B_DEDUP=$d B_FRONT=$e B_INITS=$f ;;
		Z) EV_BPROF=1 ;;
		esac
	done
	((got)) || return 1
	derive
	return 0
}

derive() { # cross-references and the doctor list (fork-free)
	local i j k m rt v hit wm
	X_SEV=() X_TEXT=() X_SHEET=() X_KEY=() X_FIX=()
	# Which version row is the one in use?
	for ((j = 0; j < ${#V_VER[@]}; j++)); do
		cat_index "${V_RT[$j]}" || continue
		if [[ ${R_OWNER[$CI]} == "${V_MGR[$j]}" && -n ${R_VER[$CI]} ]]; then
			v=${V_VER[$j]}
			[[ ${R_VER[$CI]} == "$v" || ${R_VER[$CI]} == "${v#v}" || $v == "${R_VER[$CI]}"-* ]] && V_CUR[j]=1
		fi
		[[ ${V_MGR[$j]} == rustup || ${V_MGR[$j]} == conda ]] && ((V_DEF[j])) && [[ ${R_OWNER[$CI]} == "${V_MGR[$j]}" ]] && V_CUR[j]=1
	done
	# Shim managers (pyenv, rbenv, goenv, jenv) run their global version
	# when the probe's version names no row exactly.
	local any
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		any=0
		for ((j = 0; j < ${#V_VER[@]}; j++)); do
			[[ ${V_RT[$j]} == "${C_ID[$i]}" ]] && ((V_CUR[j])) && any=1
		done
		((any)) && continue
		for ((j = 0; j < ${#V_VER[@]}; j++)); do
			[[ ${V_RT[$j]} == "${C_ID[$i]}" && ${V_MGR[$j]} == "${R_OWNER[$i]}" ]] && ((V_DEF[j])) && V_CUR[j]=1
		done
	done
	# Runtimes.
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		rt=${C_ID[$i]}
		case ${R_STATE[$i]} in
		broken) xadd r "${C_NAME[$i]}: ${R_NOTE[$i]}" 0 "$rt" "" ;;
		alias) xadd y "${C_NAME[$i]}: only the Microsoft Store alias is on PATH" 0 "$rt" "" ;;
		esac
		# A copy that a manager owns, hidden behind one it does not.
		if [[ ${R_STATE[$i]} == ok ]]; then
			for ((m = 0; m < ${#M_ID[@]}; m++)); do
				[[ ${M_RT[$m]} == "$rt" && ${M_INIT[$m]} == 1 ]] || continue
				[[ ${R_OWNER[$i]} == "${M_ID[$m]}" ]] && continue
				hit=0
				for ((k = 0; k < ${#W_RT[@]}; k++)); do
					[[ ${W_RT[$k]} == "$i" && ${W_OWNER[$k]} == "${M_ID[$m]}" ]] && hit=1 && break
				done
				if ((hit)); then
					R_STATE[i]=shadow
					R_NOTE[i]="${R_OWNER[$i]} copy wins over ${M_ID[$m]} (PATH order)"
					xadd y "${C_NAME[$i]}: the ${R_OWNER[$i]} copy wins over ${M_ID[$m]}" 0 "$rt" ""
					break
				fi
			done
		fi
		# A Store alias ahead of a real copy of the same name.
		for ((k = 0; k < ${#W_RT[@]}; k++)); do
			[[ ${W_RT[$k]} == "$i" && ${W_KIND[$k]} == alias ]] || continue
			for ((j = k + 1; j < ${#W_RT[@]}; j++)); do
				if [[ ${W_RT[$j]} == "$i" && ${W_NAME[$j]} == "${W_NAME[$k]}" && ${W_KIND[$j]} == bin ]]; then
					xadd y "${W_NAME[$k]} runs the Store alias, not ${W_PATH[$j]}" 2 "${W_PATH[$k]%/*}" ""
					break
				fi
			done
		done
	done
	# Managers.
	for ((m = 0; m < ${#M_ID[@]}; m++)); do
		if [[ ${M_INIT[$m]} == 0 ]]; then
			if [[ ${M_PROF[$m]} == 0 ]] && init_lines "${M_ID[$m]}"; then
				xadd y "${M_ID[$m]} is installed but not set up in the shell profile" 1 "${M_RT[$m]}" "init:${M_ID[$m]}"
			elif [[ ${M_PROF[$m]} == 1 ]]; then
				xadd y "${M_ID[$m]} is set up in a profile but not active here — open a new terminal" 1 "${M_RT[$m]}" ""
			fi
		fi
	done
	# Project pins that are not installed.
	for ((k = 0; k < ${#Q_RT[@]}; k++)); do
		v=${Q_VAL[$k]#v}
		[[ $v =~ ^[0-9] ]] || continue
		hit=0
		for ((j = 0; j < ${#V_VER[@]}; j++)); do
			[[ ${V_RT[$j]} == "${Q_RT[$k]}" ]] || continue
			[[ ${V_VER[$j]} == "$v" || ${V_VER[$j]} == "$v".* || ${V_VER[$j]} == "$v"-* ]] && hit=1 && break
		done
		if ((! hit)) && cat_index "${Q_RT[$k]}"; then
			[[ ${R_VER[$CI]} == "$v" || ${R_VER[$CI]} == "$v".* ]] && hit=1
		fi
		((hit)) || xadd y "project wants ${Q_RT[$k]} ${Q_VAL[$k]} (${Q_FILE[$k]}) — not installed" 1 "${Q_RT[$k]}" "pin:${Q_RT[$k]}:$v"
	done
	# PATH.
	local nmiss=0 ndup=0 nempty=0 w=entries
	for ((k = 0; k < ${#P_DIR[@]}; k++)); do
		case ${P_OK[$k]} in 0) nmiss=$((nmiss + 1)) ;; 2) nempty=$((nempty + 1)) ;; esac
		[[ -n ${P_DUP[$k]} ]] && ndup=$((ndup + 1))
	done
	((nmiss)) && xadd y "PATH: $nmiss folder(s) that do not exist" 2 "" ""
	((ndup == 1)) && w=entry
	((ndup)) && xadd y "PATH: $ndup duplicate $w" 2 "" "dedupe"
	((nempty)) && xadd r "PATH has an empty entry (the current folder is searched)" 2 "" "dedupe"
	# Variables pointing at missing folders.
	for ((k = 0; k < ${#E_NAME[@]}; k++)); do
		case ${E_NAME[$k]} in *_HOME | *_ROOT | *_DIR | GOPATH) ;; *) continue ;; esac
		ev_expand "${E_VAL[$k]}"
		case $EXP in /* | [A-Za-z]:\\* | [A-Za-z]:/*) ;; *) continue ;; esac
		[[ $EXP == *'$'* ]] && continue
		if [[ ! -d $EXP ]]; then
			E_ISSUE[k]="folder does not exist"
			xadd r "${E_NAME[$k]} points at a missing folder ($EXP)" 3 "${E_NAME[$k]}|${E_SRC[$k]}" ""
		fi
	done
	((EV_BPROF)) && xadd y "~/.bash_profile does not read ~/.bashrc (login shells miss it)" 4 "" "bashprofile"
	return 0
}

xadd() { # sev text sheet key fix
	X_SEV+=("$1")
	X_TEXT+=("$2")
	X_SHEET+=("$3")
	X_KEY+=("$4")
	X_FIX+=("$5")
}

start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="probing runtimes…"
	prog_begin
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	build_list
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the environment — press r to retry" "$RE"
		fi
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
rt_code() { # catalog index -> RC (dot) and RS (status word)
	RS=${R_VER[$1]:-}
	case ${R_STATE[$1]} in
	ok) RC=g ;;
	shadow) RC=y ;;
	alias) RC=y RS=alias ;;
	stub) RC=y RS=stub ;;
	broken) RC=r RS=broken ;;
	*) RC=d RS="not found" ;;
	esac
	[[ -z $RS ]] && RS="?"
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(RUNTIME VERSION FROM PINNED:10 BINARY:50 NOTE:50) ;;
	1) COLH=("RUNTIME VERSION" STATE MANAGER PATH:60) ;;
	2) COLH=("# FOLDER" STATE PROGS "ADDED BY:36" HIDDEN:6:r "HIDES:6:r") ;;
	3) COLH=(VARIABLE KIND "" VALUE:48 "SET IN:36" ISSUE:36) ;;
	4) COLH=(FINDING LEVEL FIX SHEET:12) ;;
	esac
}

row_cols() { # item index -> ROWC (a secret's value stays masked, ev_mask)
	local i=$1 k a="" b=""
	case $SHEET in
	0)
		for ((k = 0; k < ${#Q_RT[@]}; k++)); do
			[[ ${Q_RT[k]} == "${C_ID[i]}" ]] && a=${Q_VAL[k]} && break
		done
		ev_tilde "${R_PATH[i]}"
		ROWC=("$a" "$ETL" "${R_NOTE[i]}")
		;;
	1)
		ev_tilde "${V_PATH[i]}"
		ROWC=("$ETL")
		;;
	2)
		((${P_SHD[i]:-0})) && a=${P_SHD[i]}
		((${P_SHS[i]:-0})) && b=${P_SHS[i]}
		ROWC=("${P_SRC[i]}" "$a" "$b")
		;;
	3)
		ev_mask "${E_NAME[i]}" "${E_VAL[i]}"
		a=${E_SRC[i]}
		((${E_LINE[i]:-0} > 0)) && a+=":${E_LINE[i]}"
		ev_tilde "$a"
		ROWC=("$EVM" "$ETL" "${E_ISSUE[i]}")
		;;
	4) ROWC=("${SHEET_FULL[${X_SHEET[i]}]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code aux nocase=0 nm n=0 ok=0
	for ((i = 0; i < ${#C_ID[@]}; i++)); do [[ ${R_STATE[$i]:-missing} != missing ]] && n=$((n + 1)); done
	CNT=("$n" "${#V_VER[@]}" "${#P_DIR[@]}" "${#E_NAME[@]}" "${#X_SEV[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if ((LOADED)); then
		case $SHEET in
		0)
			# Installed first, then the rest of the catalog.
			for ok in 1 0; do
				for ((i = 0; i < ${#C_ID[@]}; i++)); do
					if ((ok)); then [[ ${R_STATE[$i]} == missing ]] && continue; else [[ ${R_STATE[$i]} != missing ]] && continue; fi
					rt_code "$i"
					add_row "$i" "${C_NAME[$i]}" "$RS" "$RC" "${R_OWNER[$i]}" \
						"${C_ID[$i]} ${C_NAME[$i]} ${R_VER[$i]} ${R_OWNER[$i]} ${R_STATE[$i]} ${C_MGRS[$i]}"
				done
			done
			;;
		1)
			for ((i = 0; i < ${#V_VER[@]}; i++)); do
				st=installed code=d
				((V_DEF[i])) && st=default code=g
				((V_CUR[i])) && st=current code=g
				add_row "$i" "${V_RT[$i]} ${V_VER[$i]}" "$st" "$code" "${V_MGR[$i]}" \
					"${V_RT[$i]} ${V_VER[$i]} ${V_MGR[$i]} $st"
			done
			;;
		2)
			for ((i = 0; i < ${#P_DIR[@]}; i++)); do
				ev_tilde "${P_DIR[$i]}"
				nm=$ETL
				[[ -z $nm ]] && nm="(empty = current folder)"
				st=ok code=g
				case ${P_OK[$i]} in 0) st=missing code=y ;; 2) st=empty code=r ;; esac
				[[ -n ${P_DUP[$i]} ]] && st="dup of #${P_DUP[$i]}" code=y
				[[ $st == ok ]] && ((P_SHD[i] > 0)) && st="${P_SHD[$i]} hidden"
				aux=${P_NBIN[$i]}
				((P_OK[i] == 1)) || aux=-
				[[ -n ${P_DUP[$i]} ]] && aux=-
				add_row "$i" "$((i + 1)) $nm" "$st" "$code" "$aux" "${P_DIR[$i]} ${P_SRC[$i]} $st"
			done
			;;
		3)
			for ((i = 0; i < ${#E_NAME[@]}; i++)); do
				code=g
				[[ ${E_KIND[$i]} == inherited ]] && code=d
				[[ -n ${E_ISSUE[$i]} ]] && code=r
				aux=""
				ev_secret "${E_NAME[$i]}" && aux=secret
				add_row "$i" "${E_NAME[$i]}" "${E_KIND[$i]}" "$code" "$aux" "${E_NAME[$i]} ${E_KIND[$i]} ${E_SRC[$i]}"
			done
			;;
		4)
			for ((i = 0; i < ${#X_SEV[@]}; i++)); do
				st=warning
				[[ ${X_SEV[$i]} == r ]] && st=problem
				aux=""
				[[ -n ${X_FIX[$i]} ]] && aux=fix
				add_row "$i" "${X_TEXT[$i]}" "$st" "${X_SEV[$i]}" "$aux" "${X_TEXT[$i]} $st"
			done
			;;
		esac
	fi
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

rt_versions() { # runtime id -> RVN, how many versions managers hold for it
	local j
	RVN=0
	for ((j = 0; j < ${#V_RT[@]}; j++)); do [[ ${V_RT[$j]} == "$1" ]] && RVN=$((RVN + 1)); done
}

rt_mgrs() { # runtime id -> RMG, the managers present for it ("" when none)
	local m
	RMG=""
	for ((m = 0; m < ${#M_ID[@]}; m++)); do [[ ${M_RT[$m]} == "$1" ]] && RMG+="${M_ID[$m]} "; done
	RMG=${RMG% }
}

prim_label() { # -> PRIM, what Enter does for the selection
	if ((! LOADED)); then
		PRIM=refresh
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		return
	fi
	case $SHEET in
	0)
		rt_mgrs "${C_ID[$GI]}"
		if [[ -n $RMG ]]; then PRIM=versions; else PRIM=install; fi
		;;
	1) PRIM="use as default" ;;
	2) PRIM="list files" ;;
	3) PRIM=edit ;;
	4) PRIM="go to it" ;;
	esac
}

# --- Details ------------------------------------------------------------------
det_missing() {
	DL+=("${DI}reading the environment…${R}")
	DL+=("")
	dl_wrap "$TX" "Every runtime on PATH is asked for its version in parallel; version managers list what they hold."
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	1)
		DL+=("${DI}no version managers found${R}")
		DL+=("")
		dl_wrap "$TX" "nvm, fnm, volta, pyenv, uv, goenv, sdkman, jenv, rbenv, rvm and rustup are recognised. Install one, then press r."
		;;
	3)
		DL+=("${DI}no variables set in your profile${R}")
		DL+=("")
		dl_keys "i|add a variable"
		;;
	4)
		DL+=("${GR}●${R}${TX} nothing to fix${R}")
		DL+=("")
		dl_wrap "$TX" "PATH, managers, project pins and variables all look right."
		;;
	*) DL+=("${DI}nothing here${R}") ;;
	esac
}

ev_pkg_cmd() { # catalog index -> PKC (array) installing it with the OS package manager
	local w k v pk=${C_PKG[$1]} want=$H_PM
	PKC=()
	[[ $want == apt-get ]] && want=apt
	for w in $pk; do
		k=${w%%=*}
		v=${w#*=}
		case $want:$k in
		winget:winget) PKC=(winget install --id "$v" -e) ;;
		brew:brew) PKC=(brew install "$v") ;;
		brew:brewcask) PKC=(brew install --cask "$v") ;;
		apt:apt) PKC=(as_root apt-get install -y "$v") ;;
		dnf:dnf) PKC=(as_root dnf install -y "$v") ;;
		apk:apk) PKC=(as_root apk add "$v") ;;
		*) continue ;;
		esac
		return 0
	done
	return 1
}

det_runtime() {
	local i=$1 k n=0 v line rt=${C_ID[$1]}
	det_head "${C_NAME[$i]}"
	rt_code "$i"
	case ${R_STATE[$i]} in
	ok) det_state g "installed" ;;
	shadow) det_state y "installed — shadowed" ;;
	missing) det_state d "not found on PATH" ;;
	*) det_state "$RC" "${R_STATE[$i]}" ;;
	esac
	[[ -n ${R_VER[$i]} ]] && det_field version "${R_VER[$i]}"
	if [[ -n ${R_PATH[$i]} ]]; then
		ev_tilde "${R_PATH[$i]}"
		det_field binary "$ETL"
		det_field owner "${R_OWNER[$i]}"
	fi
	[[ -n ${R_NOTE[$i]} ]] && dl_wrap "$YE" "${R_NOTE[$i]}"
	for ((k = 0; k < ${#W_RT[@]}; k++)); do
		[[ ${W_RT[$k]} == "$i" ]] || continue
		n=$((n + 1))
	done
	for ((k = 0; k < ${#Q_RT[@]}; k++)); do
		[[ ${Q_RT[$k]} == "$rt" ]] && det_field pinned "${Q_VAL[$k]} (${Q_FILE[$k]})"
	done
	if ((n > 1)); then
		# Every copy on PATH, in PATH order: the first one runs.
		det_sub "copies on PATH ($n)"
		line=""
		for ((k = 0; k < ${#W_RT[@]}; k++)); do
			[[ ${W_RT[$k]} == "$i" ]] || continue
			ev_tilde "${W_PATH[$k]}"
			v=${W_VER[$k]}
			[[ ${W_KIND[$k]} != bin ]] && v=${W_KIND[$k]}
			line+="$v ${ETL}|"
		done
		det_list "" "${line%|}" "|"
	fi
	rt_mgrs "$rt"
	rt_versions "$rt"
	if [[ -n $RMG ]]; then
		det_sub "versions ($RVN)"
		det_field managers "$RMG"
		ev_ver_rows "$rt" -1
	fi
	if [[ ${R_STATE[$i]} == missing ]]; then
		if ev_pkg_cmd "$i"; then
			line="${PKC[*]}"
			det_field install "${line#as_root }"
		fi
		[[ -n ${C_MGRS[$i]} ]] && det_field via "${C_MGRS[$i]}"
	fi
	cta_mark
	if [[ -n $RMG ]]; then
		dl_cta "$RC" "${RS}" "versions"
		dl_keys "i|install a version" "p|pin" "v|copies"
	else
		dl_cta "$RC" "${RS}" "install"
		dl_keys "i|install" "v|copies"
	fi
}

ev_ver_rows() { # runtime id, selected version row (-1 none) : one row per version a manager holds
	local j lbl v n=0 more=0
	for ((j = 0; j < ${#V_VER[@]}; j++)); do
		[[ ${V_RT[$j]} == "$1" ]] || continue
		n=$((n + 1))
		if ((n > DET_LIST_MAX)); then
			more=$((more + 1))
			continue
		fi
		lbl=""
		((V_DEF[j])) && lbl=default
		((V_CUR[j])) && lbl="in use"
		v="${V_VER[$j]}  ${V_MGR[$j]}"
		((j == $2)) && v+="  < this"
		det_field "$lbl" "$v"
	done
	((more)) && det_field "" "(+$more more)"
	return 0
}

det_version() {
	local i=$1 k
	det_head "${V_RT[$i]} ${V_VER[$i]}"
	if ((V_CUR[i])); then
		det_state g "in use here"
	elif ((V_DEF[i])); then
		det_state g "default"
	else
		det_state d "installed"
	fi
	local yn=no code=d
	((V_DEF[i])) && yn=yes
	((V_DEF[i] || V_CUR[i])) && code=g
	det_field manager "${V_MGR[$i]}"
	det_field default "$yn"
	if [[ -n ${V_PATH[$i]} ]]; then
		ev_tilde "${V_PATH[$i]}"
		det_field path "$ETL"
	fi
	for ((k = 0; k < ${#Q_RT[@]}; k++)); do
		[[ ${Q_RT[$k]} == "${V_RT[$i]}" ]] && det_field pinned "${Q_VAL[$k]} (${Q_FILE[$k]})"
	done
	ev_tilde "$EV_PROJ"
	det_field project "$ETL"
	rt_versions "${V_RT[$i]}"
	if ((RVN > 1)); then
		det_sub "all ${V_RT[$i]} versions ($RVN)"
		ev_ver_rows "${V_RT[$i]}" "$i"
	fi
	cta_mark
	dl_cta "$code" "${V_MGR[$i]}" "use as default"
	dl_keys "p|pin here" "i|install" "d|uninstall" "v|available"
}

det_path() {
	local i=$1 st
	ev_tilde "${P_DIR[$i]}"
	det_head "#$((i + 1)) of ${#P_DIR[@]}"
	case ${P_OK[$i]} in
	0) det_state y "folder does not exist" ;;
	2) det_state r "empty entry — the current folder" ;;
	*)
		if [[ -n ${P_DUP[$i]} ]]; then det_state y "duplicate of #${P_DUP[$i]}"; else det_state g "ok"; fi
		;;
	esac
	det_field folder "${ETL:-(empty)}"
	det_field source "${P_SRC[$i]:-unknown}"
	if ((P_OK[i] == 1)) && [[ -z ${P_DUP[$i]} ]]; then
		det_field programs "${P_NBIN[$i]}"
		if ((P_SHD[i] > 0 || P_SHS[i] > 0)); then
			det_sub "shadowing"
			if ((P_SHD[i] > 0)); then
				det_field hidden "${P_SHD[$i]} (an earlier entry wins)"
				[[ -n ${P_BY[$i]:-} ]] && det_field "by" "#${P_BY[$i]// / #}"
				[[ -n ${P_EX[$i]} ]] && dl_wrap "$MU" "${P_EX[$i]}" 2
			fi
			if ((P_SHS[i] > 0)); then
				det_field hides "${P_SHS[$i]} in later entries"
				[[ -n ${P_OV[$i]:-} ]] && det_field "in" "#${P_OV[$i]// / #}"
			fi
		fi
	fi
	det_path_all "$i"
	cta_mark
	local code=g
	st=ok
	case ${P_OK[$i]} in 0) st=missing code=y ;; 2) st=empty code=y ;; esac
	dl_cta "$code" "$st" "list files"
	dl_keys "K|up" "J|down" "d|remove" "x|dedupe" "i|add" "e|source"
}

det_path_all() { # selected entry : the whole PATH — entry states, and the folders with most programs
	local k nok=0 nmiss=0 ndup=0 nemp=0 nshd=0 j b t m
	local -a top=()
	((${#P_DIR[@]} > 1)) || return 0
	for ((k = 0; k < ${#P_DIR[@]}; k++)); do
		if [[ -n ${P_DUP[$k]} ]]; then
			ndup=$((ndup + 1))
		else
			case ${P_OK[$k]} in
			0) nmiss=$((nmiss + 1)) ;;
			2) nemp=$((nemp + 1)) ;;
			*) if ((P_SHD[k] > 0)); then nshd=$((nshd + 1)); else nok=$((nok + 1)); fi ;;
			esac
		fi
	done
	det_sub "whole PATH (${#P_DIR[@]})"
	det_stack entries "ok|$nok|g|$nok" "shadowed|$nshd|c|$nshd" "missing|$nmiss|y|$nmiss" \
		"duplicate|$ndup|y|$ndup" "empty|$nemp|r|$nemp"
	# The five folders with the most programs (PATH is short: a scan per
	# frame is a few dozen compares), plus the selected one when not among them.
	for ((m = 0; m < 5; m++)); do
		b=-1
		for ((k = 0; k < ${#P_DIR[@]}; k++)); do
			((P_OK[k] == 1)) && [[ -z ${P_DUP[$k]} ]] || continue
			case " ${top[*]:-} " in *" $k "*) continue ;; esac
			if ((b < 0)); then b=$k; elif ((P_NBIN[k] > P_NBIN[b])); then b=$k; fi
		done
		((b < 0)) && break
		((P_NBIN[b] == 0)) && break
		top+=("$b")
	done
	((${#top[@]})) || return 0
	case " ${top[*]} " in *" $1 "*) ;; *) ((P_OK[$1] == 1)) && [[ -z ${P_DUP[$1]} ]] && top+=("$1") ;; esac
	local -a bars=()
	for k in "${top[@]}"; do
		ev_tilde "${P_DIR[$k]}"
		t=${ETL%/*}
		t="${t##*/}/${ETL##*/}" # the last two folders tell entries apart
		[[ $ETL == */* ]] || t=$ETL
		j=""
		((k == $1)) && j=a
		bars+=("#$((k + 1)) $t|${P_NBIN[$k]}|${P_NBIN[$k]}|$j")
	done
	det_sub "most programs"
	det_bars 0 "${bars[@]}"
}

det_var() {
	local i=$1 code=g
	[[ ${E_KIND[$i]} == inherited ]] && code=d
	[[ -n ${E_ISSUE[$i]} ]] && code=r
	det_head "${E_NAME[$i]}"
	det_state "$code" "${E_KIND[$i]}"
	ev_mask "${E_NAME[$i]}" "${E_VAL[$i]}"
	det_field value "${EVM:-(empty)}"
	if ! ev_secret "${E_NAME[$i]}"; then
		ev_expand "${E_VAL[$i]}"
		[[ $EXP != "${E_VAL[$i]}" ]] && det_field expands "$EXP"
	fi
	if ((E_LINE[i] > 0)); then
		det_field file "${E_SRC[$i]}:${E_LINE[$i]}"
	else
		det_field source "${E_SRC[$i]}"
	fi
	[[ -n ${E_ISSUE[$i]} ]] && DL+=("${RE}${E_ISSUE[$i]}${R}")
	# A PATH-like value (PYTHONPATH, MANPATH, CLASSPATH …): one row per entry.
	if [[ ${E_NAME[$i]} == *PATH* || ${E_NAME[$i]} == *Path* ]] && ! ev_secret "${E_NAME[$i]}"; then
		local sep=":"
		[[ ${E_VAL[$i]} == *";"* ]] && sep=";"
		if [[ ${E_VAL[$i]} == *"$sep"* ]] && ! [[ $sep == ":" && ${E_VAL[$i]} == [A-Za-z]:[\\/]* ]]; then
			det_sub "entries"
			det_list "" "${E_VAL[$i]}" "$sep"
		fi
	fi
	cta_mark
	dl_cta "$code" "${E_KIND[$i]}" "edit"
	dl_keys "e|edit" "d|remove" "v|reveal" "i|add"
}

det_doctor() {
	local i=$1 s
	det_head "doctor"
	if [[ ${X_SEV[$i]} == r ]]; then det_state r problem; else det_state y warning; fi
	dl_wrap "$TX" "${X_TEXT[$i]}"
	s=${X_SHEET[$i]}
	DL+=("")
	det_field sheet "${SHEET_FULL[$s]}"
	case ${X_FIX[$i]} in
	init:*) det_field fix "add the ${X_FIX[$i]#init:} setup to the block" ;;
	dedupe) det_field fix "dedupe PATH" ;;
	pin:*) det_field fix "install the pinned version" ;;
	bashprofile) det_field fix "make ~/.bash_profile read ~/.bashrc" ;;
	*) det_field fix "by hand (Enter shows it)" ;;
	esac
	if ((${#X_SEV[@]} > 1)); then
		local k np=0 nw=0
		for ((k = 0; k < ${#X_SEV[@]}; k++)); do
			if [[ ${X_SEV[$k]} == r ]]; then np=$((np + 1)); else nw=$((nw + 1)); fi
		done
		DL+=("")
		det_stack all "problems|$np|r|$np" "warnings|$nw|y|$nw"
	fi
	cta_mark
	dl_cta "${X_SEV[$i]}" "${X_TEXT[$i]%%:*}" "go to it"
	if [[ -n ${X_FIX[$i]} ]]; then dl_keys "x|fix it"; else dl_keys "Enter|show"; fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ((! LOADED)); then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_runtime "$GI" ;;
	1) det_version "$GI" ;;
	2) det_path "$GI" ;;
	3) det_var "$GI" ;;
	4) det_doctor "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("i|install" "p|pin" "v|copies" "E|profile") ;;
	1) KK=("i|install" "d|uninstall" "p|pin" "v|available") ;;
	2) KK=("K|up" "J|down" "d|remove" "x|dedupe" "i|add" "e|source" "v|list") ;;
	3) KK=("i|add" "e|edit" "d|remove" "v|reveal") ;;
	4) KK=("x|fix" "E|profile") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} installed  ${R}${YE}●${R}${DI} shadowed  ${R}${RE}●${R}${DI} broken  ○ missing${R}"
		ST_P="  ● installed  ● shadowed  ● broken  ○ missing"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} in use / default  ○ installed${R}"
		ST_P="  ● in use / default  ○ installed"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} missing / duplicate  ${R}${RE}●${R}${DI} empty${R}"
		ST_P="  ● ok  ● missing / duplicate  ● empty"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} set by you  ${R}${RE}●${R}${DI} problem  ○ inherited${R}"
		ST_P="  ● set by you  ● problem  ○ inherited"
		;;
	*)
		ST_C="  ${YE}●${R}${DI} warning  ${R}${RE}●${R}${DI} problem${R}"
		ST_P="  ● warning  ● problem"
		;;
	esac
}

sheet_counts() {
	case $SHEET in
	0) CNP="${CNT[0]} of ${#C_ID[@]} installed" ;;
	1) CNP="${COUNT} shown  ·  ${#M_ID[@]} managers" ;;
	2) CNP="${COUNT} entries" ;;
	3) CNP="${COUNT} variables" ;;
	*) CNP="${COUNT} issues" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local n=${#X_SEV[@]}
	if ((! LOADED)); then
		H2P="probing…"
		H2="${DI}${H2P}${R}"
		return
	fi
	ev_tilde "$H_PROFILE"
	if ((n)); then
		H2P="$ETL  ·  $n issues"
		H2="${DI}${ETL}  ·  ${R}${YE}${n} issues${R}"
	else
		H2P="$ETL  ·  healthy"
		H2="${DI}${ETL}  ·  ${R}${GR}healthy${R}"
	fi
	if ((${#H2P} > $1 / 2)); then
		if ((n)); then
			H2P="$n issues"
			H2="${YE}${H2P}${R}"
		else
			H2P="healthy"
			H2="${GR}${H2P}${R}"
		fi
	fi
}

empty_msg() {
	if ((! LOADED)); then
		EMSG="probing runtimes…"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	else
		EMSG="nothing here"
	fi
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	ev_sh_mgr)
		shift
		SHOWN="$1 ${*:3}"
		return
		;;
	reg_q)
		shift
		pre="reg "
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}

render() { sheet_render; }

draw_help() {
	local -a leave
	if ((HOSTED)); then
		leave=("${B}q${R} / ${B}b${R}          back to the toolbox list"
			"${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else
		leave=("${B}q${R}              quit")
	fi
	BOX=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}  search   ${B}r${R}  refresh   ${B}E${R}  edit the profile"
		""
		"${A}runtimes${R}       ${B}i${R} install ${DI}·${R} ${B}p${R} pin ${DI}·${R} ${B}v${R} every copy"
		"${A}versions${R}       ${B}Enter${R} default ${DI}·${R} ${B}i${R} install ${DI}·${R} ${B}d${R} uninstall"
		"               ${B}p${R} pin for the project ${DI}·${R} ${B}v${R} available"
		"${A}path${R}           ${B}K${R}/${B}J${R} up/down ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}i${R} add"
		"               ${B}x${R} dedupe ${DI}·${R} ${B}e${R} its source ${DI}·${R} ${B}v${R} files"
		"${A}vars${R}           ${B}i${R} add ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}v${R} reveal"
		"${A}doctor${R}         ${B}Enter${R} go to it ${DI}·${R} ${B}x${R} fix it"
		"${A}edits${R}          only in the toolbox block, backed up first"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
	)
	help_box
}

# --- Actions ----------------------------------------------------------------
need_loaded() {
	((LOADED)) && return 0
	toast "still reading the environment — a moment" "$YE"
	return 1
}

ev_sh_mgr() { # mgr dir args... : nvm / sdkman / rvm are shell functions — source, then call
	local m=$1 d=$2
	shift 2
	case $m in
	nvm) bash -c '. "$1/nvm.sh" && shift && nvm "$@"' _ "$d" "$@" ;;
	sdkman) bash -c '. "$1/bin/sdkman-init.sh" && shift && sdk "$@"' _ "$d" "$@" ;;
	rvm) bash -c '. "$1/scripts/rvm" && shift && rvm "$@"' _ "$d" "$@" ;;
	esac
}

mgr_path() { # mgr -> MP, its command or folder ("" when absent)
	local m
	MP=""
	for ((m = 0; m < ${#M_ID[@]}; m++)); do
		[[ ${M_ID[$m]} == "$1" ]] && MP=${M_PATH[$m]} && return 0
	done
	return 1
}

mgr_cmd() { # mgr verb version -> MC (array); 1 with MCW (why) when not possible
	local m=$1 v=$3
	MC=() MCW=""
	mgr_path "$m" || {
		MCW="$m is not installed"
		return 1
	}
	case $m:$2 in
	nvm:install) MC=(ev_sh_mgr nvm "$MP" install "$v") ;;
	nvm:use) MC=(ev_sh_mgr nvm "$MP" alias default "$v") ;;
	nvm:remove) MC=(ev_sh_mgr nvm "$MP" uninstall "$v") ;;
	nvm:list) MC=(ev_sh_mgr nvm "$MP" ls-remote --lts) ;;
	nvm-windows:install) MC=(nvm install "$v") ;;
	nvm-windows:use) MC=(nvm use "$v") ;;
	nvm-windows:remove) MC=(nvm uninstall "$v") ;;
	nvm-windows:list) MC=(nvm list available) ;;
	fnm:install) MC=("$MP" install "$v") ;;
	fnm:use) MC=("$MP" default "$v") ;;
	fnm:remove) MC=("$MP" uninstall "$v") ;;
	fnm:list) MC=("$MP" list-remote --lts) ;;
	volta:install | volta:use) MC=("$MP" install "node@$v") ;;
	volta:remove) MCW="volta keeps every node it fetched — remove ~/.volta/tools/image/node/$v by hand" ;;
	volta:list) MCW="volta has no list of available versions — see nodejs.org" ;;
	pyenv:install | pyenv-win:install | goenv:install | rbenv:install) MC=("$MP" install "$v") ;;
	pyenv:use | pyenv-win:use | goenv:use | rbenv:use | jenv:use) MC=("$MP" global "$v") ;;
	pyenv:remove | goenv:remove | rbenv:remove) MC=("$MP" uninstall -f "$v") ;;
	pyenv-win:remove) MC=("$MP" uninstall "$v") ;;
	pyenv:list | pyenv-win:list | goenv:list | rbenv:list) MC=("$MP" install --list) ;;
	uv:install) MC=("$MP" python install "$v") ;;
	uv:use) MCW="uv picks Python per project — p pins it" ;;
	uv:remove) MC=("$MP" python uninstall "$v") ;;
	uv:list) MC=("$MP" python list) ;;
	conda:*) MCW="conda environments are listed only — use conda itself" ;;
	sdkman:install) MC=(ev_sh_mgr sdkman "$MP" install java "$v") ;;
	sdkman:use) MC=(ev_sh_mgr sdkman "$MP" default java "$v") ;;
	sdkman:remove) MC=(ev_sh_mgr sdkman "$MP" uninstall java "$v") ;;
	sdkman:list) MC=(ev_sh_mgr sdkman "$MP" list java) ;;
	jenv:install) MCW="jenv adds JDKs you already have: jenv add <folder>" ;;
	jenv:remove) MC=("$MP" remove "$v") ;;
	jenv:list) MC=("$MP" versions) ;;
	rvm:install) MC=(ev_sh_mgr rvm "$MP" install "$v") ;;
	rvm:use) MC=(ev_sh_mgr rvm "$MP" alias create default "ruby-$v") ;;
	rvm:remove) MC=(ev_sh_mgr rvm "$MP" remove "$v") ;;
	rvm:list) MC=(ev_sh_mgr rvm "$MP" list known) ;;
	rustup:install) MC=("$MP" toolchain install "$v") ;;
	rustup:use) MC=("$MP" default "$v") ;;
	rustup:remove) MC=("$MP" toolchain uninstall "$v") ;;
	rustup:list) MCW="rustup channels: stable, beta, nightly, or a version like 1.78" ;;
	*) MCW="$m cannot $2" ;;
	esac
	[[ -z $MCW ]]
}

pick_mgr() { # runtime id [default] -> PM (a manager present for it); asks when several
	rt_mgrs "$1"
	PM=""
	[[ -n $RMG ]] || return 1
	if [[ $RMG != *" "* ]]; then
		PM=$RMG
		return 0
	fi
	ask PM "  manager      ($RMG) " "${2:-${RMG%% *}}"
	case " $RMG " in *" $PM "*) return 0 ;; esac
	printf '\n  %s"%s" is not one of: %s%s\n' "$YE" "$PM" "$RMG" "$R"
	return 1
}

mgr_default_ver() { # mgr -> MDV, a sensible version to suggest
	case $1 in
	nvm | fnm) MDV=--lts ;;
	nvm-windows) MDV=lts ;;
	volta) MDV=lts ;;
	rustup) MDV=stable ;;
	*) MDV="" ;;
	esac
}

do_install() { # i
	need_loaded || return
	case $SHEET in
	0 | 1) install_version ;;
	2) path_add ;;
	3) var_add ;;
	*) not_here i "install works on runtimes and versions" ;;
	esac
}

install_version() {
	sel_gi || return
	local i rt v pre=""
	if ((SHEET == 0)); then
		i=$GI
		rt=${C_ID[$i]}
	else
		rt=${V_RT[$GI]}
		pre=${V_MGR[$GI]}
		cat_index "$rt"
		i=$CI
	fi
	rt_mgrs "$rt"
	if [[ -z $RMG ]]; then
		install_runtime "$i"
		return
	fi
	term_open "Install — ${C_NAME[$i]}"
	pick_mgr "$rt" "$pre" || {
		term_close "install cancelled"
		return
	}
	mgr_default_ver "$PM"
	printf '  %sv on the VERSIONS sheet lists what %s can install.%s\n' "$DI" "$PM" "$R"
	ask v "  version      " "$MDV"
	if [[ -z $v ]]; then
		printf '\n  cancelled.\n'
		term_close "install cancelled"
		return
	fi
	mgr_cmd "$PM" install "$v" || {
		printf '\n  %s%s%s\n' "$YE" "$MCW" "$R"
		term_close "$MCW" "$YE"
		return
	}
	printf '\n'
	if run_shown "${MC[@]}"; then
		term_close "${C_NAME[$i]} $v installed with $PM" "$GR"
	else
		term_close "$PM install failed (exit $RC)" "$RE"
	fi
}

install_runtime() { # catalog index : no manager — the OS package manager
	local i=$1
	term_open "Install — ${C_NAME[$i]}"
	if ! ev_pkg_cmd "$i"; then
		printf '  %sNo package for %s with %s here.%s\n' "$YE" "${C_NAME[$i]}" "${H_PM:-any package manager}" "$R"
		[[ -n ${C_MGRS[$i]} ]] && printf '  Version managers for it: %s\n' "${C_MGRS[$i]}"
		term_close "no package for ${C_NAME[$i]}" "$YE"
		return
	fi
	printf '  %s%s is not on PATH. It can be installed with %s:%s\n' "$TX" "${C_NAME[$i]}" "$H_PM" "$R"
	cmd_label "${PKC[@]}"
	printf '    %s\n\n' "$SHOWN"
	if ! confirm_yes "  Run it now? [y/N] "; then
		printf '  cancelled.\n'
		term_close "install cancelled"
		return
	fi
	if run_shown "${PKC[@]}"; then
		term_close "${C_NAME[$i]} installed — open a new terminal if it is not found" "$GR"
	else
		term_close "install failed (exit $RC)" "$RE"
	fi
}

do_use() { # Enter on VERSIONS
	need_loaded || return
	sel_gi || return
	local i=$GI
	term_open "Use as default — ${V_RT[$i]} ${V_VER[$i]}"
	mgr_cmd "${V_MGR[$i]}" use "${V_VER[$i]}" || {
		printf '  %s%s%s\n' "$YE" "$MCW" "$R"
		term_close "$MCW" "$YE"
		return
	}
	if run_shown "${MC[@]}"; then
		printf '  %sNew terminals pick it up; this one may still use the old version.%s\n' "$DI" "$R"
		term_close "${V_RT[$i]} ${V_VER[$i]} is the default" "$GR"
	else
		term_close "${V_MGR[$i]} failed (exit $RC)" "$RE"
	fi
}

do_remove() { # d
	need_loaded || return
	case $SHEET in
	1) version_remove ;;
	2) path_remove ;;
	3) var_remove ;;
	*) not_here d "remove works on versions, PATH and variables" ;;
	esac
}

version_remove() {
	sel_gi || return
	local i=$GI
	term_open "Uninstall — ${V_RT[$i]} ${V_VER[$i]}"
	mgr_cmd "${V_MGR[$i]}" remove "${V_VER[$i]}" || {
		printf '  %s%s%s\n' "$YE" "$MCW" "$R"
		term_close "$MCW" "$YE"
		return
	}
	((V_CUR[i] || V_DEF[i])) && printf '  %sThis is the version in use / the default.%s\n\n' "$YE" "$R"
	if ! confirm_yes "  Uninstall ${V_RT[$i]} ${V_VER[$i]} (${V_MGR[$i]})? [y/N] "; then
		printf '  cancelled.\n'
		term_close "uninstall cancelled"
		return
	fi
	if run_shown "${MC[@]}"; then
		term_close "${V_RT[$i]} ${V_VER[$i]} removed" "$GR"
	else
		term_close "uninstall failed (exit $RC)" "$RE"
	fi
}

do_view() { # v
	need_loaded || return
	sel_gi || return
	local i=$GI k
	case $SHEET in
	0)
		term_open "Every copy — ${C_NAME[$i]}"
		for ((k = 0; k < ${#W_RT[@]}; k++)); do
			[[ ${W_RT[$k]} == "$i" ]] || continue
			printf '  %s%s%s  %s(%s, %s)%s\n' "$B" "${W_PATH[$k]}" "$R" "$DI" "${W_KIND[$k]}" "${W_OWNER[$k]}" "$R"
			if [[ ${W_KIND[$k]} == bin || ${W_KIND[$k]} == broken ]]; then
				# shellcheck disable=SC2086
				"${W_PATH[$k]}" ${C_VARGS[$i]} </dev/null 2>&1 | sed -n '1,4s/^/    /p'
			fi
			printf '\n'
		done
		printf '  %sThe first copy wins; K/J on the PATH sheet change the order.%s\n' "$DI" "$R"
		term_close
		;;
	1)
		mgr_cmd "${V_MGR[$i]}" list "" || {
			toast "$MCW" "$YE"
			return
		}
		term_open "Available — ${V_MGR[$i]}"
		page "${MC[@]}"
		term_close
		;;
	2)
		if ((P_OK[i] != 1)); then
			toast "nothing to list: the folder does not exist" "$YE"
			return
		fi
		term_open "Programs in ${P_DIR[$i]}"
		page ls -1 -- "${P_DIR[$i]}"
		term_close
		;;
	3)
		term_open "Variable — ${E_NAME[$i]}"
		printf '  %s=%s\n' "${E_NAME[$i]}" "${E_VAL[$i]}"
		ev_expand "${E_VAL[$i]}"
		[[ $EXP != "${E_VAL[$i]}" ]] && printf '  %sexpands to%s %s\n' "$DI" "$R" "$EXP"
		printf '  %ssource%s %s%s\n' "$DI" "$R" "${E_SRC[$i]}" "$( ((E_LINE[i] > 0)) && printf ':%s' "${E_LINE[$i]}")"
		term_close
		;;
	*) do_goto ;;
	esac
}

# --- Writing the profile block --------------------------------------------------
backup_file() { # file -> a copy in BACKUP_DIR (newest 10 kept per file name)
	local f=$1 b n=0 ts k
	[[ -f $f ]] || return 0
	mkdir -p "$BACKUP_DIR" || return 1
	ts=$(date +%Y%m%d-%H%M%S)
	b="$BACKUP_DIR/${f##*/}.$ts"
	cp -p -- "$f" "$b" || return 1
	local -a all=()
	for k in "$BACKUP_DIR/${f##*/}".*; do [[ -f $k ]] && all+=("$k"); done
	n=${#all[@]}
	for ((k = 0; k < n - 10; k++)); do rm -f -- "${all[$k]}"; done
	BK=$b
}

write_preview() { # file newfile title : diff, confirm, back up, write -> 0 when written
	local f=$1 nf=$2
	printf '  %sChanges to %s:%s\n\n' "$DI" "$f" "$R"
	if command -v diff >/dev/null 2>&1; then
		if [[ -f $f ]]; then diff -u -- "$f" "$nf" | sed '1,2d; s/^/    /'; else sed 's/^/    + /' "$nf"; fi
	else
		sed 's/^/    /' "$nf"
	fi
	printf '\n'
	if ! { confirm_yes "  Write it? [y/N] " && gate "write $f"; }; then
		printf '  cancelled — nothing written.\n'
		return 1
	fi
	BK=""
	backup_file "$f" || {
		printf '  %scould not back up %s — nothing written.%s\n' "$RE" "$f" "$R"
		return 1
	}
	[[ -n $BK ]] && printf '  %sbackup: %s%s\n' "$DI" "$BK" "$R"
	if cat -- "$nf" >"$f"; then
		act_log 0 "write $f"
		printf '  %s✔ written%s\n' "$GR" "$R"
		return 0
	fi
	act_log 1 "write $f"
	printf '  %s✖ could not write %s%s\n' "$RE" "$f" "$R"
	return 1
}

block_apply() { # the block state (BV_*, B_*) -> PF rewritten with it (preview + confirm)
	# The block is replaced where it stands; a new one goes at the end, after
	# one blank line. Lines outside it are copied byte for byte, and removing
	# the whole block at the end of the file also drops the blank line the
	# tool put before it, so add + remove leaves the file as it was.
	local tmp line inb=0 eol="" n=0 last="" done=0 k
	local -a pend=() # blank lines not written yet
	tmp="${TMPDIR:-/tmp}/ctb-env-profile.$$"
	block_text
	{
		if [[ -f $PF ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				n=$((n + 1))
				((n == 1)) && [[ $line == *$'\r' ]] && eol=$'\r'
				if ((! inb)) && [[ ${line%$'\r'} == "$BLK_OPEN" ]]; then
					inb=1
					done=1
					if ((${#BT[@]})); then
						for k in ${pend[@]+"${pend[@]}"}; do printf '%s\n' "$k"; done
						pend=()
						for k in "${BT[@]}"; do printf '%s%s\n' "$k" "$eol"; done
					elif ((${#pend[@]})); then
						pend=("${pend[@]:1}") # the separator the tool added
					fi
					continue
				fi
				if ((inb)); then
					[[ ${line%$'\r'} == "$BLK_CLOSE" ]] && inb=0
					continue
				fi
				if [[ -z ${line%$'\r'} ]]; then
					pend+=("$line")
					continue
				fi
				for k in ${pend[@]+"${pend[@]}"}; do printf '%s\n' "$k"; done
				pend=()
				printf '%s\n' "$line"
				last=$line
			done <"$PF"
		fi
		for k in ${pend[@]+"${pend[@]}"}; do printf '%s\n' "$k"; done
		if ((! done && ${#BT[@]})); then
			[[ -n ${last%$'\r'} && ${#pend[@]} -eq 0 ]] && printf '%s\n' "$eol"
			for k in "${BT[@]}"; do printf '%s%s\n' "$k" "$eol"; done
		fi
	} >"$tmp"
	if [[ -f $PF ]] && cmp -s -- "$PF" "$tmp"; then
		rm -f -- "$tmp"
		printf '  nothing to change.\n'
		return 1
	fi
	write_preview "$PF" "$tmp"
	local rc=$?
	rm -f -- "$tmp"
	return $rc
}

block_load() { # re-read the profile right before a change (the scan may be stale)
	ev_profile
	block_read "$PF"
}

line_disable() { # file line : comment one of the user's lines out (preview + confirm)
	local f=$1 no=$2 tmp line n=0
	tmp="${TMPDIR:-/tmp}/ctb-env-line.$$"
	while IFS= read -r line || [[ -n $line ]]; do
		n=$((n + 1))
		if ((n == no)); then
			printf '# (disabled by toolbox env) %s\n' "$line"
		else
			printf '%s\n' "$line"
		fi
	done <"$f" >"$tmp"
	write_preview "$f" "$tmp"
	local rc=$?
	rm -f -- "$tmp"
	return $rc
}

src_file() { # "~/.bashrc:12" -> SFF (file) SFL (line); 1 when not a file:line source
	local s=$1
	[[ $s == *:[0-9]* ]] || return 1
	SFL=${s##*:}
	SFF=${s%:*}
	[[ $SFF == "~"* ]] && SFF="${HOME:-}${SFF#\~}"
	[[ -f $SFF ]]
}

# --- Windows registry ---------------------------------------------------------------
reg_q() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' reg "$@"; }

reg_broadcast() { # tell running programs the environment changed (setx does it)
	[[ -z $GATE ]] || return 0
	MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' setx CTB_ENV_REFRESH 1 >/dev/null 2>&1
	reg_q delete 'HKCU\Environment' /v CTB_ENV_REFRESH /f >/dev/null 2>&1
	return 0
}

reg_set() { # name type value
	run_shown reg_q add 'HKCU\Environment' /v "$1" /t "$2" /d "$3" /f || return 1
	reg_broadcast
}

reg_path_write() { # new list (;-joined) : preview the user PATH change, then write it
	local new=$1 e r
	printf '  %sUser PATH (registry), new order:%s\n' "$DI" "$R"
	r="$new;"
	while [[ -n $r ]]; do
		e=${r%%;*}
		r=${r#*;}
		[[ -n $e ]] && printf '    %s\n' "$e"
	done
	printf '\n  %sOnly new terminals and programs see it.%s\n' "$DI" "$R"
	confirm_yes "  Write the user PATH? [y/N] " || {
		printf '  cancelled — nothing written.\n'
		return 1
	}
	reg_set Path "${U_TYPE:-REG_EXPAND_SZ}" "$new"
}

user_index() { # unix dir -> UI (index in U_UNIX); 1 when not in the user PATH
	local k
	for ((k = 0; k < ${#U_UNIX[@]}; k++)); do
		[[ ${U_UNIX[$k]} == "${1%/}" ]] && UI=$k && return 0
	done
	return 1
}

user_join() { # U list with one index left out (-1 = none) -> UJ
	local k skip=$1
	UJ=""
	for ((k = 0; k < ${#U_RAW[@]}; k++)); do
		((k == skip)) && continue
		UJ+="${U_RAW[$k]};"
	done
	UJ=${UJ%;}
}

# --- PATH actions -------------------------------------------------------------------
front_has() { # dir -> 0 when it is in B_FRONT
	case ":$B_FRONT:" in *":$1:"*) return 0 ;; esac
	return 1
}

front_ok() { # dir -> 0 when it can be written into the block's PATH line
	# The entry lands inside export PATH="…:$PATH": a quote, backtick,
	# backslash or $ would break that line or run as code in every new
	# shell, and a colon would split the entry.
	case $1 in
	*[\"\`\\\$:]* | *$'\n'* | *$'\r'*) return 1 ;;
	esac
	return 0
}

front_form() { # dir -> FF, the dir as the block writes it ($HOME for the home folder)
	FF=$1
	[[ -n ${HOME:-} && $FF == "$HOME"/* ]] && FF="\$HOME${FF#"$HOME"}"
}

front_list() { # B_FRONT -> FL (array)
	FL=()
	local r="$B_FRONT:"
	[[ -n $B_FRONT ]] || return 0
	while [[ -n $r ]]; do
		FL+=("${r%%:*}")
		r=${r#*:}
	done
}

front_join() { # FL -> B_FRONT
	local e
	B_FRONT=""
	for e in ${FL[@]+"${FL[@]}"}; do B_FRONT+="$e:"; done
	B_FRONT=${B_FRONT%:}
}

front_index() { # dir -> FI (index in FL, matching $HOME forms); 1 when absent
	local k
	front_form "$1"
	for ((k = 0; k < ${#FL[@]}; k++)); do
		[[ ${FL[$k]} == "$1" || ${FL[$k]} == "$FF" ]] && FI=$k && return 0
	done
	return 1
}

path_remove() {
	sel_gi || return
	local i=$GI d=${P_DIR[$GI]} src=${P_SRC[$GI]}
	case $src in
	block)
		term_open "Remove from PATH — $d"
		block_load
		front_list
		if front_index "$d"; then
			local -a keep=()
			local k
			for ((k = 0; k < ${#FL[@]}; k++)); do ((k == FI)) || keep+=("${FL[$k]}"); done
			FL=(${keep[@]+"${keep[@]}"})
			front_join
			block_apply && {
				term_close "$d leaves PATH in new terminals" "$GR"
				return
			}
			term_close "nothing changed"
		else
			printf '  %s%s is not a front entry of the block (an init section adds it).%s\n' "$YE" "$d" "$R"
			term_close "not removed" "$YE"
		fi
		;;
	"user registry")
		user_index "$d" || {
			toast "not found in the user PATH" "$YE"
			return
		}
		term_open "Remove from the user PATH — $d"
		user_join "$UI"
		if reg_path_write "$UJ"; then term_close "removed from the user PATH" "$GR"; else term_close "nothing changed"; fi
		;;
	*)
		if src_file "$src"; then
			term_open "Remove from PATH — $d"
			printf '  %s%s comes from %s. That line is commented out (nothing deleted).%s\n\n' "$DI" "$d" "$src" "$R"
			if line_disable "$SFF" "$SFL"; then term_close "line disabled — new terminals drop $d" "$GR"; else term_close "nothing changed"; fi
			return
		fi
		toast "$d comes from $src — it cannot be removed here" "$YE"
		;;
	esac
}

path_move() { # -1 up / +1 down
	need_loaded || return
	((SHEET == 2)) || {
		local key=J
		[[ $1 == -1 ]] && key=K
		not_here "$key" "moving works on the PATH sheet"
		return
	}
	sel_gi || return
	local d=${P_DIR[$GI]} src=${P_SRC[$GI]} k t end=last
	(($1 < 0)) && end=first
	if [[ $src == "user registry" ]]; then
		user_index "$d" || return
		k=$((UI + $1))
		if ((k < 0 || k >= ${#U_RAW[@]})); then
			toast "already the $end user PATH entry" "$YE"
			return
		fi
		term_open "Move in the user PATH — $d"
		t=${U_RAW[$UI]}
		U_RAW[UI]=${U_RAW[$k]}
		U_RAW[k]=$t
		t=${U_UNIX[$UI]}
		U_UNIX[UI]=${U_UNIX[$k]}
		U_UNIX[k]=$t
		user_join -1
		if reg_path_write "$UJ"; then term_close "user PATH reordered" "$GR"; else term_close "nothing changed"; fi
		return
	fi
	block_load
	front_list
	if [[ $src == block ]] && front_index "$d"; then
		k=$((FI + $1))
		if ((k < 0 || k >= ${#FL[@]})); then
			toast "already the $end entry of the block" "$YE"
			return
		fi
		term_open "Move in PATH — $d"
		t=${FL[$FI]}
		FL[FI]=${FL[$k]}
		FL[k]=$t
		front_join
		if block_apply; then term_close "PATH order changed for new terminals" "$GR"; else term_close "nothing changed"; fi
		return
	fi
	if (($1 > 0)); then
		toast "$d comes from $src — only block and user-registry entries move down" "$YE"
		return
	fi
	if ev_win && [[ $src == "system registry" ]]; then
		toast "the system PATH needs an administrator — add it to the block instead (i)" "$YE"
		return
	fi
	front_ok "$d" || {
		toast "that folder name holds a quote, backtick, backslash, \$ or : — it cannot go into the block" "$YE"
		return
	}
	term_open "Put first — $d"
	printf '  %s%s comes from %s. It can be put ahead of everything through the%s\n' "$DI" "$d" "$src" "$R"
	printf '  %stoolbox block in %s.%s\n\n' "$DI" "$PF" "$R"
	front_form "$d"
	FL=("$FF" ${FL[@]+"${FL[@]}"})
	front_join
	if block_apply; then term_close "$d comes first in new terminals" "$GR"; else term_close "nothing changed"; fi
}

path_add_live() { # form hook
	[[ $where == "user registry" ]]
	form_off pos $?
}

path_add_check() { # form check -> d, as a shell path
	[[ $d == "~/"* ]] && d="${HOME:-}${d#\~}"
	if ev_win && [[ $d == [A-Za-z]:* ]]; then
		ev_w2u "$d"
		d=$EWU
	fi
	d=${d%/}
	[[ -n $d ]] || {
		form_bad d "which folder?"
		return 1
	}
	front_ok "$d" || {
		form_bad d "a PATH entry cannot hold \" \` \\ \$ or : here"
		return 1
	}
}

var_add_check() { # form check
	var_name_ok "$n" && return 0
	form_bad n "not a variable name (PATH lives on the PATH sheet)"
	return 1
}

path_add() {
	local d where="" pos=last
	term_open "Add a folder to PATH"
	form_new
	form_add d folder text "" "an existing folder, ~/… works"
	if ev_win; then
		form_add where where pick "this shell's block" "the block in $PF is for Git Bash; the registry is for all programs" "this shell's block|user registry"
		form_add pos position pick last "in the user PATH" "last|first"
	fi
	form_run Add path_add_check path_add_live || {
		term_close "add cancelled"
		return
	}
	if [[ ! -d $d ]]; then
		printf '  %s%s does not exist.%s\n' "$YE" "$d" "$R"
		confirm_yes "  Add it anyway? [y/N] " || {
			term_close "add cancelled"
			return
		}
	fi
	if [[ $where == "user registry" ]]; then
		local w
		w=$(cygpath -w -- "$d" 2>/dev/null || printf '%s' "$d")
		user_join -1
		if [[ $pos == first ]]; then UJ="$w${UJ:+;$UJ}"; else UJ="${UJ:+$UJ;}$w"; fi
		if reg_path_write "$UJ"; then term_close "added to the user PATH" "$GR"; else term_close "nothing changed"; fi
		return
	fi
	block_load
	front_list
	if front_index "$d"; then
		printf '\n  already in the block.\n'
		term_close "already there"
		return
	fi
	front_form "$d"
	FL=("$FF" ${FL[@]+"${FL[@]}"})
	front_join
	printf '\n'
	if block_apply; then term_close "$d added for new terminals" "$GR"; else term_close "nothing changed"; fi
}

do_fix() { # x
	need_loaded || return
	case $SHEET in
	2) path_dedupe ;;
	4) doctor_fix ;;
	*) not_here x "fix works on the PATH and DOCTOR sheets" ;;
	esac
}

path_dedupe() {
	local a k j dup new=""
	term_open "Dedupe PATH"
	if ev_win && ((${#U_RAW[@]})); then
		# User entries that repeat, or that the system PATH already has.
		local -a keep=()
		for ((k = 0; k < ${#U_UNIX[@]}; k++)); do
			dup=0
			for ((j = 0; j < k; j++)); do [[ ${U_UNIX[$j]} == "${U_UNIX[$k]}" ]] && dup=1; done
			for ((j = 0; j < ${#P_DIR[@]}; j++)); do
				[[ ${P_SRC[$j]} == "system registry" && ${P_DIR[$j]%/} == "${U_UNIX[$k]}" ]] && dup=1
			done
			((dup)) || new+="${U_RAW[$k]};"
		done
		new=${new%;}
		user_join -1
		if [[ $new != "$UJ" ]]; then
			printf '  %sThe user PATH (registry) repeats entries.%s\n' "$DI" "$R"
			reg_path_write "$new" && printf '\n'
		fi
	fi
	block_load
	if ((B_DEDUP)); then
		printf '  %sThe block already dedupes PATH for every new shell.%s\n' "$DI" "$R"
		confirm_yes "  Turn that off? [y/N] " || {
			term_close "unchanged"
			return
		}
		B_DEDUP=0
	else
		printf '  %sAdds a few lines to the toolbox block that drop repeated PATH%s\n' "$DI" "$R"
		printf '  %sentries (and an empty one) when a shell starts — every copy%s\n' "$DI" "$R"
		printf '  %safter the first goes, so the order stays the same.%s\n\n' "$DI" "$R"
		B_DEDUP=1
	fi
	if block_apply; then term_close "PATH dedupe $( ((B_DEDUP)) && printf on || printf off) for new terminals" "$GR"; else term_close "nothing changed"; fi
}

doctor_fix() {
	sel_gi || return
	local f=${X_FIX[$GI]} m rt v
	case $f in
	init:*)
		m=${f#init:}
		term_open "Set up $m"
		block_load
		case " $B_INITS " in *" $m "*)
			printf '  already in the block — open a new terminal.\n'
			term_close "already set up"
			return
			;;
		esac
		B_INITS="${B_INITS:+$B_INITS }$m"
		if block_apply; then term_close "$m is set up for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	dedupe) path_dedupe ;;
	pin:*)
		v=${f##*:}
		rt=${f#pin:}
		rt=${rt%%:*}
		term_open "Install the pinned $rt $v"
		pick_mgr "$rt" || {
			printf '  %sno version manager for %s here.%s\n' "$YE" "$rt" "$R"
			term_close "no manager for $rt" "$YE"
			return
		}
		mgr_cmd "$PM" install "$v" || {
			printf '  %s%s%s\n' "$YE" "$MCW" "$R"
			term_close "$MCW" "$YE"
			return
		}
		if run_shown "${MC[@]}"; then term_close "$rt $v installed" "$GR"; else term_close "install failed (exit $RC)" "$RE"; fi
		;;
	bashprofile)
		term_open "~/.bash_profile → ~/.bashrc"
		local bp="${HOME:-}/.bash_profile" tmp
		tmp="${TMPDIR:-/tmp}/ctb-env-bp.$$"
		{
			cat -- "$bp"
			printf '\n%s\n%s\n%s\n' "$BLK_OPEN" '[ -f "$HOME/.bashrc" ] && . "$HOME/.bashrc"' "$BLK_CLOSE"
		} >"$tmp"
		if write_preview "$bp" "$tmp"; then term_close "~/.bash_profile reads ~/.bashrc now" "$GR"; else term_close "nothing changed"; fi
		rm -f -- "$tmp"
		;;
	*) toast "no automatic fix — Enter shows where it is" "$YE" ;;
	esac
}

do_goto() { # Enter on DOCTOR: the item the issue is about
	sel_gi || return
	local s=${X_SHEET[$GI]} key=${X_KEY[$GI]} k
	set_sheet "$s"
	[[ -n $key ]] || return 0
	for ((k = 0; k < COUNT; k++)); do
		case $s in
		0) [[ ${C_ID[${F_IDX[$k]}]} == "$key" ]] && SEL=$k && return 0 ;;
		1) [[ ${V_RT[${F_IDX[$k]}]} == "$key" ]] && SEL=$k && return 0 ;;
		2) [[ ${P_DIR[${F_IDX[$k]}]} == "$key" ]] && SEL=$k && return 0 ;;
		3) [[ "${E_NAME[${F_IDX[$k]}]}|${E_SRC[${F_IDX[$k]}]}" == "$key" ]] && SEL=$k && return 0 ;;
		esac
	done
	return 0
}

# --- Variables ----------------------------------------------------------------------
var_name_ok() { [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*$ && $1 != PATH ]]; }

var_put_block() { # name value -> set in the block state
	local k
	for ((k = 0; k < ${#BV_NAME[@]}; k++)); do
		if [[ ${BV_NAME[$k]} == "$1" ]]; then
			BV_VAL[k]=$2
			return 0
		fi
	done
	BV_NAME+=("$1")
	BV_VAL+=("$2")
}

var_drop_block() { # name -> removed from the block state; 1 when absent
	local k found=1
	local -a nn=() vv=()
	for ((k = 0; k < ${#BV_NAME[@]}; k++)); do
		if [[ ${BV_NAME[$k]} == "$1" ]]; then
			found=0
			continue
		fi
		nn+=("${BV_NAME[$k]}")
		vv+=("${BV_VAL[$k]}")
	done
	BV_NAME=(${nn[@]+"${nn[@]}"})
	BV_VAL=(${vv[@]+"${vv[@]}"})
	return $found
}

var_add() {
	local n v where=""
	term_open "Add a variable"
	form_new
	form_add n name text
	form_add v value text "" "\$ stays live in the block: \$HOME expands when the shell starts"
	ev_win && form_add where where pick "user registry" "the registry is for all programs; the block in $PF is for Git Bash" "user registry|this shell's block"
	form_run Add var_add_check || {
		term_close "add cancelled"
		return
	}
	if [[ $where == "user registry" ]]; then
		if reg_set "$n" REG_EXPAND_SZ "$v"; then term_close "$n set for new programs" "$GR"; else term_close "could not set $n" "$RE"; fi
		return
	fi
	block_load
	var_put_block "$n" "$v"
	printf '  %s$ stays live in the value ($HOME expands when the shell starts).%s\n\n' "$DI" "$R"
	if block_apply; then term_close "$n set for new terminals" "$GR"; else term_close "nothing changed"; fi
}

var_edit() { # e on VARS
	sel_gi || return
	local i=$GI n=${E_NAME[$GI]} v a
	case ${E_KIND[$i]} in
	block)
		term_open "Edit — $n"
		ask v "  value        " "${E_VAL[$i]}"
		block_load
		var_put_block "$n" "$v"
		printf '\n'
		if block_apply; then term_close "$n changed for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	registry)
		term_open "Edit — $n (user registry)"
		ask v "  value        " "${E_VAL[$i]}"
		printf '\n'
		if reg_set "$n" "${E_TYPE[$i]:-REG_EXPAND_SZ}" "$v"; then term_close "$n changed for new programs" "$GR"; else term_close "could not set $n" "$RE"; fi
		;;
	profile)
		term_open "Edit — $n"
		printf '  %s%s is set in %s:%s (your own line).%s\n' "$DI" "$n" "${E_SRC[$i]}" "${E_LINE[$i]}" "$R"
		printf '  %s(o)verride it in the toolbox block (later, so it wins), or (E)dit the file.%s\n' "$DI" "$R"
		ask a "  choice       " o
		if [[ $a == [eE]* ]]; then
			src_file "${E_SRC[$i]}:${E_LINE[$i]}" || return
			edit_file "$SFF"
			term_close "${SFF##*/} edited"
			return
		fi
		ask v "  value        " "${E_VAL[$i]}"
		block_load
		var_put_block "$n" "$v"
		printf '\n'
		if block_apply; then term_close "$n overridden for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	*)
		term_open "Set — $n"
		printf '  %s%s is inherited from the environment; set it in the block.%s\n' "$DI" "$n" "$R"
		ask v "  value        " "${E_VAL[$i]}"
		block_load
		var_put_block "$n" "$v"
		printf '\n'
		if block_apply; then term_close "$n set for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	esac
}

var_remove() {
	sel_gi || return
	local i=$GI n=${E_NAME[$GI]}
	case ${E_KIND[$i]} in
	block)
		term_open "Remove — $n"
		block_load
		var_drop_block "$n" || {
			printf '  not in the block any more.\n'
			term_close "nothing changed"
			return
		}
		if block_apply; then term_close "$n removed for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	registry)
		term_open "Remove — $n (user registry)"
		confirm_yes "  Delete $n from the user environment? [y/N] " || {
			term_close "remove cancelled"
			return
		}
		if run_shown reg_q delete 'HKCU\Environment' /v "$n" /f; then
			reg_broadcast
			term_close "$n removed for new programs" "$GR"
		else
			term_close "could not remove $n" "$RE"
		fi
		;;
	profile)
		src_file "${E_SRC[$i]}:${E_LINE[$i]}" || return
		term_open "Remove — $n"
		printf '  %sThat line in %s is commented out (nothing deleted).%s\n\n' "$DI" "${E_SRC[$i]}" "$R"
		if line_disable "$SFF" "$SFL"; then term_close "$n disabled for new terminals" "$GR"; else term_close "nothing changed"; fi
		;;
	*) toast "$n is inherited from the environment — nothing to remove here" "$YE" ;;
	esac
}

do_edit() { # e
	need_loaded || return
	case $SHEET in
	3) var_edit ;;
	2)
		sel_gi || return
		if src_file "${P_SRC[$GI]}"; then
			term_open "Edit — ${SFF##*/}"
			edit_file "$SFF"
			term_close "${SFF##*/} edited"
		elif [[ ${P_SRC[$GI]} == block ]]; then
			do_profile
		else
			toast "${P_DIR[$GI]} comes from ${P_SRC[$GI]} — no file to edit" "$YE"
		fi
		;;
	*) not_here e "edit works on PATH and variables (E edits the profile)" ;;
	esac
}

do_profile() { # E
	ev_profile
	term_open "Edit — $PF"
	printf '  %sThe toolbox block is rewritten by this tool; edit around it.%s\n' "$DI" "$R"
	edit_file "$PF"
	term_close "${PF##*/} edited"
}

# --- Pins -------------------------------------------------------------------------
pin_file() { # runtime -> PNF (file name), PNK (format: plain toml sdkman tool)
	PNK=plain
	case $1 in
	node) PNF=.nvmrc ;;
	python) PNF=.python-version ;;
	go) PNF=.go-version ;;
	ruby) PNF=.ruby-version ;;
	java)
		PNF=.java-version
		mgr_path sdkman && PNF=.sdkmanrc PNK=sdkman
		;;
	rust) PNF=rust-toolchain.toml PNK=toml ;;
	*) return 1 ;;
	esac
	if [[ -f $EV_PROJ/.tool-versions && ! -f $EV_PROJ/$PNF ]]; then
		PNF=.tool-versions PNK=tool
	fi
	return 0
}

do_pin() { # p
	need_loaded || return
	sel_gi || return
	local rt v d f tmp line k asdf done=0
	case $SHEET in
	0)
		rt=${C_ID[$GI]}
		v=${R_VER[$GI]}
		;;
	1)
		rt=${V_RT[$GI]}
		v=${V_VER[$GI]}
		;;
	*)
		not_here p "pin works on runtimes and versions"
		return
		;;
	esac
	pin_file "$rt" || {
		toast "no pin file is known for $rt" "$YE"
		return
	}
	term_open "Pin $rt for a project"
	ask d "  project      " "$EV_PROJ"
	[[ $d == "~/"* ]] && d="${HOME:-}${d#\~}"
	if [[ ! -d $d ]]; then
		printf '\n  %s%s is not a folder — cancelled.%s\n' "$YE" "$d" "$R"
		term_close "pin cancelled"
		return
	fi
	EV_PROJ=$d
	pin_file "$rt"
	ask v "  version      " "$v"
	[[ -z $v ]] && {
		term_close "pin cancelled"
		return
	}
	f="$d/$PNF"
	tmp="${TMPDIR:-/tmp}/ctb-env-pin.$$"
	case $PNK in
	plain) printf '%s\n' "$v" >"$tmp" ;;
	toml) printf '[toolchain]\nchannel = "%s"\n' "$v" >"$tmp" ;;
	sdkman)
		{
			[[ -f $f ]] && while IFS= read -r line || [[ -n $line ]]; do [[ $line == java=* ]] || printf '%s\n' "$line"; done <"$f"
			printf 'java=%s\n' "$v"
		} >"$tmp"
		;;
	tool)
		asdf=$rt
		case $rt in node) asdf=nodejs ;; go) asdf=golang ;; esac
		{
			while IFS= read -r line || [[ -n $line ]]; do
				if [[ ${line%% *} == "$asdf" ]]; then
					printf '%s %s\n' "$asdf" "$v"
					done=1
				else
					printf '%s\n' "$line"
				fi
			done <"$f"
			((done)) || printf '%s %s\n' "$asdf" "$v"
		} >"$tmp"
		;;
	esac
	printf '\n'
	if write_preview "$f" "$tmp"; then
		term_close "$rt $v pinned in $PNF" "$GR"
	else
		term_close "nothing changed"
	fi
	rm -f -- "$tmp"
}

activate() { # Enter / o / second click
	if ((! LOADED)); then
		start_scan
		return
	fi
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	local k rt
	case $SHEET in
	0)
		rt=${C_ID[$GI]}
		rt_mgrs "$rt"
		if [[ -z $RMG ]]; then
			do_install
			return
		fi
		set_sheet 1
		for ((k = 0; k < COUNT; k++)); do
			[[ ${V_RT[${F_IDX[$k]}]} == "$rt" ]] && SEL=$k && return 0
		done
		toast "$RMG holds no $rt versions yet — i installs one" "$YE"
		;;
	1) do_use ;;
	2) do_view ;;
	3) do_edit ;;
	4) do_goto ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:i) do_install ;;
	KEY:d) do_remove ;;
	KEY:p) do_pin ;;
	KEY:e) do_edit ;;
	KEY:E) do_profile ;;
	KEY:v) do_view ;;
	KEY:K) path_move -1 ;;
	KEY:J) path_move 1 ;;
	KEY:x) do_fix ;;
	KEY:r)
		toast "" ""
		[[ $JOB == scan ]] || start_scan "refreshed"
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i st
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'env: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open env
	js_val system "$H_OS" shell "$H_SHELL" profile "$H_PROFILE" package_manager "$H_PM" project "$EV_PROJ"
	js_table runtimes
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		js_row id "${C_ID[$i]}" name "${C_NAME[$i]}" state "${R_STATE[$i]}" runtime_version "${R_VER[$i]}" \
			owner "${R_OWNER[$i]}" path "${R_PATH[$i]}"
	done
	js_table versions
	for ((i = 0; i < ${#V_VER[@]}; i++)); do
		js_row runtime "${V_RT[$i]}" installed "${V_VER[$i]}" manager "${V_MGR[$i]}" default? "$((V_DEF[i] ? 1 : 0))" \
			current? "$((V_CUR[i] ? 1 : 0))"
	done
	js_table path
	for ((i = 0; i < ${#P_DIR[@]}; i++)); do
		st=ok
		case ${P_OK[$i]} in 0) st=missing ;; 2) st=empty ;; esac
		js_row position# "$((i + 1))" folder "${P_DIR[$i]}" state "$st" duplicate_of# "${P_DUP[$i]}" \
			programs# "${P_NBIN[$i]}" source "${P_SRC[$i]}"
	done
	js_table variables # secrets masked, as everywhere in this tool
	for ((i = 0; i < ${#E_NAME[@]}; i++)); do
		ev_mask "${E_NAME[$i]}" "${E_VAL[$i]}"
		js_row name "${E_NAME[$i]}" kind "${E_KIND[$i]}" source "${E_SRC[$i]}" value "$EVM"
	done
	js_table doctor
	for ((i = 0; i < ${#X_SEV[@]}; i++)); do
		st=warning
		[[ ${X_SEV[$i]} == r ]] && st=problem
		js_row severity "$st" text "${X_TEXT[$i]}"
	done
	js_close
}

print_plain() {
	local i k c1 c2 c3 v
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "DEV ENVIRONMENT" "$TOOLBOX_VERSION"
	ev_tilde "$H_PROFILE"
	printf '  %s · %s · profile %s · package manager %s · project %s\n' "$H_OS" "$H_SHELL" "$ETL" "${H_PM:-none}" "$EV_PROJ"

	k=0
	for ((i = 0; i < ${#C_ID[@]}; i++)); do [[ ${R_STATE[$i]} == missing ]] || k=$((k + 1)); done
	printf '\n  RUNTIMES (%s of %s installed)\n' "$k" "${#C_ID[@]}"
	printf '  %-18s %-16s %-10s %s\n' NAME VERSION OWNER PATH
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		[[ ${R_STATE[$i]} == missing ]] && continue
		ev_cell c1 "${C_NAME[$i]}" 18
		v=${R_VER[$i]:-${R_STATE[$i]}}
		[[ ${R_STATE[$i]} != ok ]] && v="$v (${R_STATE[$i]})"
		ev_cell c2 "$v" 16
		ev_cell c3 "${R_OWNER[$i]:--}" 10
		ev_tilde "${R_PATH[$i]}"
		printf '  %s %s %s %s\n' "$c1" "$c2" "$c3" "${ETL:--}"
	done
	v=""
	for ((i = 0; i < ${#C_ID[@]}; i++)); do [[ ${R_STATE[$i]} == missing ]] && v+="${C_ID[$i]} "; done
	[[ -n $v ]] && printf '  not found: %s\n' "$v"

	printf '\n  VERSIONS (%s, managers: %s)\n' "${#V_VER[@]}" "${M_ID[*]:-none}"
	printf '  %-8s %-24s %-12s %s\n' RUNTIME VERSION MANAGER STATE
	for ((i = 0; i < ${#V_VER[@]}; i++)); do
		v=installed
		((V_DEF[i])) && v=default
		((V_CUR[i])) && v=current
		ev_cell c1 "${V_VER[$i]}" 24
		printf '  %-8s %s %-12s %s\n' "${V_RT[$i]}" "$c1" "${V_MGR[$i]}" "$v"
	done
	for ((i = 0; i < ${#Q_RT[@]}; i++)); do
		printf '  pinned: %s %s (%s)\n' "${Q_RT[$i]}" "${Q_VAL[$i]}" "${Q_FILE[$i]}"
	done

	printf '\n  PATH (%s entries)\n' "${#P_DIR[@]}"
	printf '  %-3s %-10s %-6s %-20s %s\n' '#' STATE PROGS SOURCE FOLDER
	for ((i = 0; i < ${#P_DIR[@]}; i++)); do
		v=ok
		case ${P_OK[$i]} in 0) v=missing ;; 2) v=empty ;; esac
		[[ -n ${P_DUP[$i]} ]] && v="dup#${P_DUP[$i]}"
		ev_cell c1 "$v" 10
		ev_cell c2 "${P_SRC[$i]}" 20
		ev_tilde "${P_DIR[$i]}"
		printf '  %-3s %s %-6s %s %s\n' "$((i + 1))" "$c1" "${P_NBIN[$i]}" "$c2" "$ETL"
	done

	printf '\n  VARIABLES (%s)\n' "${#E_NAME[@]}"
	printf '  %-24s %-10s %-22s %s\n' NAME KIND SOURCE VALUE
	for ((i = 0; i < ${#E_NAME[@]}; i++)); do
		ev_cell c1 "${E_NAME[$i]}" 24
		v=${E_SRC[$i]}
		((E_LINE[i] > 0)) && v+=":${E_LINE[$i]}"
		ev_cell c2 "$v" 22
		ev_mask "${E_NAME[$i]}" "${E_VAL[$i]}"
		printf '  %s %-10s %s %s\n' "$c1" "${E_KIND[$i]}" "$c2" "$EVM"
	done

	printf '\n  DOCTOR (%s)\n' "${#X_SEV[@]}"
	for ((i = 0; i < ${#X_SEV[@]}; i++)); do
		v=warning
		[[ ${X_SEV[$i]} == r ]] && v=problem
		printf '  %-8s %s%s\n' "$v" "${X_TEXT[$i]}" "$([[ -n ${X_FIX[$i]} ]] && printf '  [x fixes]')"
	done
	((${#X_SEV[@]})) || printf '  nothing to fix\n'
	printf '\n  %s\n\n' "Run ./cli.sh env in a terminal for the interactive UI."
	return 0
}

usage() { # header lines 5-20 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 20)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

load_catalog

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'env: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'env: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'env: ./cli.sh env --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="DEV ENVIRONMENT"
	TUI_DWG="ENV-014"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	ev_profile

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	sheet_loop

	bg_cleanup
	leave_term
	((HOSTED)) || printf '\n  %sBye.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	--check) # never fall through to the list: its exit 0 would read as "ok"
		printf 'env: nothing to check here (no --check)\n' >&2
		exit 3
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		printf 'env: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
