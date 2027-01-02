#!/usr/bin/env bash
# ============================================================================
#  AGENT LAUNCHER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Install / open / manage free & paid CLI coding agents from one screen.
#
#  Design notes (per modern TUI practice — lazygit, btop, k9s, Charm apps):
#    · persistent header / content / footer, nothing jumps around
#    · alternate screen, cursor hidden, single buffered repaint (no flicker)
#    · semantic color: green = ready, yellow = action needed, magenta = paid
#    · no painted background, so light and dark terminal themes both work
#    · mouse and keyboard are equal citizens; filter tabs, details on demand
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  filter
#         Enter      open (installs first if needed)
#         i install  d / u uninstall  c clear cache   o open
#         R newer versions?  U update the marked (Space / a) or all of them
#         r refresh  / search    ? help  s settings  q quit  PgUp PgDn
#         from the toolbox: q / b back to its list, Q / Ctrl-C quit all
#  Mouse  click row = select · click again = open · wheel = scroll
#         click a filter tab = switch
#  Config agents.conf (catalog) · settings.conf (UI prefs, saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Agent Launcher needs bash."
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

# --- Tool Registry ----------------------------------------------------------
# id|display|category|npm_package|binary|description|auth_note
# category: free | paid
TOOLS=(
	"opencode|OpenCode|free|@opencode/cli|opencode|Open-source terminal agent (v2); free models included, no account needed.|Free models / BYO key"
	"copilot|GitHub Copilot CLI|free|@github/copilot|copilot|GitHub's terminal agent, included in the free Copilot plan.|Copilot Free / paid"
	"crush|Crush|free|@charmland/crush|crush|Charm's polished terminal agent; free Hyper tier + BYO or local models.|Free tier / BYO key"
	"kilocode|Kilo Code CLI|free|@kilocode/cli|kilo|Terminal agent over 500+ models; free credits plus your own keys.|Free credits / Kilo account"
	"cline|Cline|free|cline|cline|Open-source autonomous CLI agent; free Cline billing or your own keys.|Free tier / BYO key"
	"freebuff|FreeBuff|free|freebuff|freebuff|The 100% free, ad-supported terminal agent (built on Codebuff).|Free (ad-supported)"
	"antigravity|Antigravity CLI|free|script:https://antigravity.google/cli/install.sh https://antigravity.google/cli/install.ps1|agy|Google's successor to Gemini CLI (Jun 2026); single binary, no Node.|Google account / AI Pro"
	"kiro|Kiro CLI|free|script:https://cli.kiro.dev/install https://cli.kiro.dev/install.ps1|kiro-cli|AWS's spec-driven terminal agent; free plan with 50 credits a month.|Kiro Free / Pro"
	"qoder|Qoder CLI|free|@qoder-ai/qodercli|qodercli|Alibaba's Qoder agent in the terminal; free plan credits, paid Pro.|Qoder Free / Pro"
	"codebuddy|CodeBuddy Code|free|@tencent-ai/codebuddy-code|codebuddy|Tencent's terminal coding agent; free tier with a CodeBuddy account.|CodeBuddy Free / Pro"
	"claude|Claude Code|paid|@anthropic-ai/claude-code|claude|Anthropic's flagship terminal agent; best for large refactors.|Claude Pro / Max / API"
	"codex|Codex CLI|paid|@openai/codex|codex|OpenAI's terminal agent (GPT-6); free use is desktop-app only.|ChatGPT Plus / Pro / API"
	"gemini|Gemini CLI|paid|@google/gemini-cli|gemini|Google's terminal agent; for free/AI Pro use Antigravity CLI (Jun 2026).|Gemini API / Code Assist"
	"qwen|Qwen Code|paid|@qwen-code/qwen-code|qwen|Alibaba's Qwen terminal agent; free OAuth tier ended Apr 2026.|Qwen plan / API / local"
	"amp|Amp|paid|@ampcode/cli|amp|Sourcegraph's frontier agent CLI; bring your own keys or credits.|Amp credits / API"
	"factory|Factory Droid|paid|droid|droid|Factory's autonomous agent (Droid); the free plan is bring-your-own.|Factory plan / BYO"
	"codebuff|Codebuff|paid|codebuff|codebuff|Fast agent built for deep codebase context.|Codebuff credits"
	"cursor|Cursor CLI|paid|script:https://cursor.com/install https://cursor.com/install?win32=true|cursor-agent|Cursor's agent in the terminal; uses your Cursor plan and models.|Cursor plan"
	"auggie|Auggie|paid|@augmentcode/auggie|auggie|Augment Code's terminal agent with its deep codebase context engine.|Augment plan"
	"letta|Letta Code|paid|@letta-ai/letta-code|letta|Memory-first, stateful agent that learns across sessions (Letta).|Letta Cloud / BYO key"
	"continue|Continue CLI|paid|@continuedev/cli|cn|Continue's open-source terminal agent; your own models and rules.|BYO key / Continue Hub"
	"pi|Pi|paid|@mariozechner/pi-coding-agent|pi|Minimal, hackable open-source agent; any provider or local model.|BYO key / local"
	"vibe|Mistral Vibe|paid|uv:mistral-vibe|vibe|Mistral's open-source CLI agent (Devstral); Python 3.12+ via uv.|Mistral plan / API"
	"aider|Aider|paid|pipx:aider-chat|aider|Git-native pair programmer; every edit is a commit. Any model.|BYO key / local"
)

CATALOG_FILE="${SCRIPT_DIR}/agents.conf"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime from the toolbox root: palette, text helpers, settings,
# overlay box, key decoder and terminal lifecycle. It is resolved from this
# script, never $PWD. A lone copy of this folder can still print its status
# table; only the interactive UI needs the library.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"

# The toolbox is one project with one version (the release tag): read it from
# the toolbox root, the same way the dispatcher does. "dev" without the library.
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# The catalog lives in agents.conf next to this script so it can be edited
# without touching bash. The TOOLS list above is the fallback for a lone script.
load_catalog() {
	local -a builtin=("${TOOLS[@]}") fromfile=()
	local f=$CATALOG_FILE line pipes
	if [[ -r $f ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			line=${line#"${line%%[![:space:]]*}"}
			[[ -z $line || $line == \#* ]] && continue
			pipes=${line//[^|]/}
			((${#pipes} >= 6)) || continue
			fromfile+=("$line")
		done <"$f"
	fi
	if ((${#fromfile[@]})); then TOOLS=("${fromfile[@]}"); else TOOLS=("${builtin[@]}"); fi
}
load_catalog

command_exists() { command -v "$1" >/dev/null 2>&1; }
has_npm() { command_exists npm; }
has_pipx() { command_exists pipx; }

# --- State ------------------------------------------------------------------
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
COUNT=0
COLS=80
DET_W=30
NINST=0

F_IDX=()
F_ID=()
F_NAME=()
F_CAT=()
F_PKG=()
F_BIN=()
F_DESC=()
F_AUTH=()
F_STATUS=()
INSTALLED=()
DL=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
L=()

# The footer's last line (the status line: busy spinner, toast or counters),
# built in one place so a busy tick rewrites only that line (AGENTS.md §8).
AG_SL_ROW=0 AG_SL_COLS=0 AG_SL_COMPACT=0

# --- Catalog / install detection -------------------------------------------
# Spawning npm is the slow part of this tool: `npm ls -g`, `npm root -g` and
# `npm -v` each took ~3 s on Windows (and hundreds of ms elsewhere), and they
# used to run before the first frame. So the global node_modules dir is derived
# without npm (npm_root_guess), "installed" is a PATH lookup or a directory
# test, and everything that still forks (du, node -v, the `npm root -g`
# fallback) runs in scan_job, a background job behind the busy spinner.
NPM_ROOT=""

# on_windows lives in lib/tui.sh; this fallback only exists for a lone copy of
# the folder, so `--list` still works without the library (AGENTS.md inv. 6).
[[ -n ${_TUI_LIB_LOADED:-} ]] || on_windows() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
# Progress counting for the busy bar (lib/tui.sh prog_*), no-ops in a lone copy.
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# Catalog field 4 says how an agent is installed. Fork-free; sets globals:
#   <pkg>                        npm global package (the default)
#   pipx:<pkg>  /  uv:<pkg>      Python tool via pipx / `uv tool`
#   script:<sh-url> <ps1-url>    the vendor's install script; the PowerShell
#                                one runs on Windows, the shell one elsewhere
# -> PK_KIND (npm|pipx|uv|script), PK_NAME, PK_SH, PK_PS, PK_LABEL (for display)
pkg_split() {
	PK_SH="" PK_PS=""
	case $1 in
	pipx:*) PK_KIND=pipx PK_NAME=${1#pipx:} ;;
	uv:*) PK_KIND=uv PK_NAME=${1#uv:} ;;
	script:*)
		PK_KIND=script PK_NAME=${1#script:}
		PK_SH=${PK_NAME%% *}
		PK_PS=${PK_NAME#* }
		[[ $PK_PS == "$PK_NAME" ]] && PK_PS=""
		;;
	*) PK_KIND=npm PK_NAME=$1 ;;
	esac
	case $PK_KIND in
	npm) PK_LABEL=$PK_NAME ;;
	script) PK_LABEL="install script" ;;
	*) PK_LABEL="$PK_KIND $PK_NAME" ;;
	esac
}

npm_root_guess() { # -> NPM_ROOT from env, ~/.npmrc, APPDATA or node's path
	local p=${npm_config_prefix:-${NPM_CONFIG_PREFIX:-}} line node="" win=0 root
	on_windows && win=1
	if [[ -z $p && -n ${HOME:-} && -r $HOME/.npmrc ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			line=${line// /}
			[[ $line == prefix=* ]] || continue
			p=${line#prefix=}
			p=${p#\"}
			p=${p%\"}
			case $p in "~/"*) p="$HOME/${p#\~/}" ;; '${HOME}'/* | '$HOME'/*) p="$HOME/${p#*/}" ;; esac
		done <"$HOME/.npmrc"
	fi
	# npm's built-in default on Windows is %APPDATA%\npm.
	[[ -z $p && $win == 1 && -n ${APPDATA:-} ]] && p="$APPDATA/npm"
	if [[ -z $p ]] && command_exists node; then
		node=$(command -v node)
		p=${node%/*}
		((win)) || p=${p%/bin}
	fi
	[[ -n $p ]] || return 1
	p=${p//\\//}
	if ((win)); then root="$p/node_modules"; else root="$p/lib/node_modules"; fi
	[[ -d $root ]] || return 1
	NPM_ROOT=$root
}

# Fast and fork-free apart from the one-time npm_root_guess: a binary on PATH,
# or the package directory under the global node_modules, means installed.
detect_installed() {
	[[ -n $NPM_ROOT ]] || npm_root_guess
	INSTALLED=()
	local t id name cat pkg bin desc auth ins
	for t in "${TOOLS[@]}"; do
		IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
		ins=0
		pkg_split "$pkg"
		if command_exists "$bin"; then
			ins=1
		elif [[ $PK_KIND == npm && -n $NPM_ROOT && -d $NPM_ROOT/$PK_NAME ]]; then
			ins=1
		fi
		INSTALLED+=("$ins")
	done
}

# --- Newer versions -----------------------------------------------------------
# Asked only on R (or U before any answer): one `npm outdated` for the agents
# npm installed. Per catalog index: UPD_OLD / UPD_NEW, "" when nothing is newer.
UPD_OLD=()
UPD_NEW=()
UPD_ASKED=0
UPD_ON=0 # 1 while npm is asked
AMARK=" " # marked catalog indices, " 3 7 "

upd_kind() { # catalog index -> UK, what can update it: npm | pipx | uv | "" (its own updater, or not installed)
	local id name cat pkg _r
	UK=""
	[[ ${INSTALLED[$1]:-0} == 1 ]] || return 0
	IFS='|' read -r id name cat pkg _r <<<"${TOOLS[$1]}"
	# A program on PATH that npm did not install (a vendor's own installer) has
	# no folder there: npm would only add a second copy.
	pkg_dir "$pkg"
	[[ -z $PD ]] || UK=$PK_KIND
}

upd_lt() { # a b : 0 when version a is older than b (1.2.0-rc1 counts as older than 1.2.0)
	local a=${1%%+*} b=${2%%+*} x y i
	local -a A B
	IFS=. read -r -a A <<<"${a%%-*}"
	IFS=. read -r -a B <<<"${b%%-*}"
	for ((i = 0; i < ${#A[@]} || i < ${#B[@]}; i++)); do
		x=${A[i]:-0} y=${B[i]:-0}
		x=${x%%[!0-9]*} y=${y%%[!0-9]*}
		((10#${x:-0} < 10#${y:-0})) && return 0
		((10#${x:-0} > 10#${y:-0})) && return 1
	done
	[[ $a == *-* && $b != *-* ]]
}

upd_parse() { # npm outdated --parseable on stdin (FOLDER:NAME@WANTED:NAME@HERE:NAME@NEWEST) -> N|name|here|newest
	local l n b c d re='^(.*[/\\]node_modules[/\\].*):((@[^/:@]+/)?[^/:@]+)@[^:@]*:(@[^/:@]+/)?[^/:@]+@([^:@]+):(@[^/:@]+/)?[^/:@]+@([^:@]+)(:|$)'
	while IFS= read -r l || [[ -n $l ]]; do
		[[ ${l%$'\r'} =~ $re ]] || continue
		d=${BASH_REMATCH[1]//\\//} n=${BASH_REMATCH[2]} b=${BASH_REMATCH[5]} c=${BASH_REMATCH[7]}
		# npm also names copies inside other packages: only the global one counts.
		[[ ${d%"/node_modules/$n"} == "$d" || ${d%"/node_modules/$n"} == */node_modules/* ]] ||
			printf 'N|%s|%s|%s\n' "$n" "$b" "$c"
	done
	return 0
}

upd_job() { # package... : in the background -> N| lines, or E|reason
	local d o rc l why=""
	d=$(mktemp "${TMPDIR:-/tmp}/agents-upd.XXXXXX") || return 1
	o=$(ut_tmo 90 npm outdated -g --parseable "$@" 2>"$d" </dev/null)
	rc=$?
	# npm exits 1 when something is outdated and when it failed.
	if ((rc)) && [[ -z $o ]]; then
		while IFS= read -r l; do
			l=${l%$'\r'}
			case $l in *"npm error code"* | *"npm ERR! code"*) why=${l##* } && break ;; esac
		done <"$d"
		((rc == 124)) && why="no answer in 90 seconds"
		printf 'E|%s\n' "${why:-npm failed (code $rc)}"
	else
		printf 'K|\n'
		upd_parse <<<"$o"
	fi
	rm -f -- "$d"
}

upd_apply() { # stdin: upd_job output -> UPD_*, UPD_N ; 1 + UPD_ERR when npm gave no answer
	local tag a b c i id name cat pkg _r ok=0
	UPD_ERR="npm gave no answer" UPD_N=0
	local -a old=() new=()
	for ((i = 0; i < ${#TOOLS[@]}; i++)); do old+=("") new+=(""); done
	while IFS='|' read -r tag a b c; do
		case $tag in
		K) ok=1 ;;
		E) ctl_clean UPD_ERR "$a" ;;
		N)
			# A pre-release can be ahead of the newest release: not an update.
			[[ $b$c != *[!0-9A-Za-z.+-]* ]] && upd_lt "$b" "$c" || continue
			for ((i = 0; i < ${#TOOLS[@]}; i++)); do
				IFS='|' read -r id name cat pkg _r <<<"${TOOLS[$i]}"
				[[ $pkg == "$a" ]] && old[i]=$b new[i]=$c UPD_N=$((UPD_N + 1))
			done
			;;
		esac
	done
	((ok)) || return 1
	UPD_OLD=("${old[@]}") UPD_NEW=("${new[@]}") UPD_ASKED=1
}

upd_toast() { # the answer in one line
	if ((UPD_N == 0)); then
		toast "no newer version on npm" "$GR"
	elif ((UPD_N == 1)); then
		toast "1 agent has a newer version — U updates it" "$YE"
	else
		toast "$UPD_N agents have a newer version — U updates them" "$YE"
	fi
}

check_updates() { # R
	local i id name cat pkg _r
	local -a names=()
	if bg_busy; then
		toast "busy — try again in a moment" "$YE"
		return
	fi
	if ! has_npm || [[ -z ${_UT_LIB_LOADED:-} ]]; then
		toast "npm is not installed" "$YE"
		return
	fi
	for ((i = 0; i < ${#TOOLS[@]}; i++)); do
		upd_kind "$i"
		[[ $UK == npm ]] || continue
		IFS='|' read -r id name cat pkg _r <<<"${TOOLS[$i]}"
		names+=("$pkg")
	done
	if ((${#names[@]} == 0)); then
		toast "no agent here was installed with npm" "$YE"
		return
	fi
	toast "" ""
	UPD_ON=1
	BUSY_MSG="asking npm for newer versions…"
	prog_begin
	bg_start upd_job "${names[@]}" && return 0
	UPD_ON=0
	prog_end
	toast "no temp folder to work in" "$RE"
}

# --- Disk usage -------------------------------------------------------------
# "Cache" here means regenerable data only: subdirectories these CLIs rebuild
# on the next run. Credentials, settings, session history and project data are
# never listed as cache and never deleted.
SIZE_KB=()
CACHE_KB=()
CACHE_DIRS=()
SHOW_SIZE=0
SIZES_PENDING=0 # 1 while scan_job runs: installed rows show "…" for size
SCAN_DONE_MSG=""
BUSY_MSG=""

pkg_dir() { # package -> PD, its install dir on disk, empty when unknown
	PD=""
	pkg_split "$1"
	case $PK_KIND in
	npm) [[ -n $NPM_ROOT ]] && PD="$NPM_ROOT/$PK_NAME" ;;
	pipx) # pipx < 1.3 used ~/.local/pipx, newer releases ~/.local/share/pipx
		PD="$HOME/.local/share/pipx/venvs/$PK_NAME"
		[[ -d $PD ]] || PD="$HOME/.local/pipx/venvs/$PK_NAME"
		;;
	uv)
		PD="$HOME/.local/share/uv/tools/$PK_NAME"
		[[ ! -d $PD && -n ${APPDATA:-} ]] && PD="${APPDATA//\\//}/uv/tools/$PK_NAME"
		;;
	esac # script installs have no package dir we can know: cache only
	[[ -n $PD && -d $PD ]] || PD=""
}

agent_cache_dirs() { # bin pkg -> CDIRS, newline-terminated existing cache dirs
	local bin=$1 base=${2##*/} d e dup
	local -a seen=()
	CDIRS=""
	for d in "$HOME/.$bin/cache" "$HOME/.$bin/Cache" "$HOME/.$bin/tmp" \
		"$HOME/.$bin/log" "$HOME/.$bin/logs" "$HOME/.$bin/statsig" \
		"$HOME/.cache/$bin" "$HOME/.cache/$base" \
		"$HOME/.local/share/$bin/cache" "$HOME/.local/share/$bin/log"; do
		[[ -d $d ]] || continue
		# `cache` and `Cache` are one directory on case-insensitive filesystems
		# (Windows, default macOS): compare identity, not spelling, or it is
		# measured and listed twice.
		dup=0
		for e in ${seen[@]+"${seen[@]}"}; do
			[[ $d -ef $e ]] && dup=1 && break
		done
		((dup)) && continue
		seen+=("$d")
		CDIRS+="$d"$'\n'
	done
}

dir_kb() { # dir -> size in KB, 0 when it cannot be read
	local out kb
	[[ -d $1 ]] || {
		printf '0'
		return
	}
	out=$(du -sk "$1" 2>/dev/null) || {
		printf '0'
		return
	}
	kb=${out%%[!0-9]*}
	printf '%s' "${kb:-0}"
}

json_version() { # package.json -> JV, its first "version" value; fork-free
	local line
	JV=""
	[[ -r $1 ]] || return 1
	while IFS= read -r line; do
		case $line in
		*'"version"'*)
			line=${line#*'"version"'}
			line=${line#*'"'}
			JV=${line%%'"'*}
			return 0
			;;
		esac
	done <"$1"
	return 1
}

# The slow half of a refresh, run in the background (or captured once for
# --list). It prints lines for scan_apply:
#   V|node version|npm version
#   R|global node_modules dir
#   A|installed|package KB|cache KB|cache dirs, each ended by \037   (per agent)
# Every directory of every installed agent is measured by a single `du`, not
# one fork per directory.
scan_job() {
	local nv="" pv="" node="" t id name cat pkg bin desc auth i j k n line path kb
	local -a paths=() kbs=() own=()
	nv=$(node -v 2>/dev/null)
	nv=${nv#v}
	if [[ -z $NPM_ROOT ]] && has_npm; then
		NPM_ROOT=$(npm root -g 2>/dev/null)
		NPM_ROOT=${NPM_ROOT//\\//}
		[[ -d $NPM_ROOT ]] || NPM_ROOT=""
	fi
	command_exists node && node=$(command -v node)
	if json_version "$NPM_ROOT/npm/package.json" ||
		{ [[ -n $node ]] && json_version "${node%/*}/node_modules/npm/package.json"; }; then
		pv=$JV
	elif has_npm; then
		pv=$(npm -v 2>/dev/null)
	fi
	detect_installed

	# Collect each installed agent's dirs once; own[i] lists its path indices.
	i=0
	for t in "${TOOLS[@]}"; do
		IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
		own[i]=""
		if [[ ${INSTALLED[$i]} == 1 ]]; then
			pkg_dir "$pkg" # also sets PK_KIND / PK_NAME
			if [[ $PK_KIND == script ]]; then
				agent_cache_dirs "$bin" "$bin"
			else agent_cache_dirs "$bin" "$PK_NAME"; fi
			n=0
			while IFS= read -r path; do
				[[ -n $path && -d $path ]] || continue
				k=-1
				for ((j = 0; j < ${#paths[@]}; j++)); do
					[[ ${paths[$j]} == "$path" ]] && k=$j && break
				done
				if ((k < 0)); then
					k=${#paths[@]}
					paths+=("$path")
					kbs+=(0)
				fi
				# The first entry is the package dir (or "-" when it has none).
				((n == 0)) && [[ $path != "$PD" ]] && own[i]="- "
				own[i]+="$k "
				n=$((n + 1))
			done <<<"${PD:+$PD$'\n'}${CDIRS}"
			[[ -z ${own[$i]} ]] && own[i]="- "
		fi
		i=$((i + 1))
	done

	if ((${#paths[@]})); then
		prog_total "${#paths[@]}"
		while IFS= read -r line; do
			kb=${line%%[!0-9]*}
			path=${line#*$'\t'}
			for ((j = 0; j < ${#paths[@]}; j++)); do
				[[ ${paths[$j]} == "$path" ]] && kbs[j]=${kb:-0} && break
			done
			prog_step
		done <<EOF
$(du -sk -- "${paths[@]}" 2>/dev/null)
EOF
	fi

	printf 'V|%s|%s\n' "$nv" "$pv"
	printf 'R|%s\n' "$NPM_ROOT"
	local pk ck dl first
	i=0
	for t in "${TOOLS[@]}"; do
		if [[ ${INSTALLED[$i]} == 1 ]]; then
			pk=0 ck=0 dl="" first=1
			for k in ${own[$i]}; do
				if ((first)); then
					first=0
					[[ $k == - ]] || pk=${kbs[$k]}
					continue
				fi
				ck=$((ck + ${kbs[$k]}))
				dl+="${paths[$k]}"$'\037'
			done
			printf 'A|1|%s|%s|%s\n' "$pk" "$ck" "$dl"
		else
			printf 'A|0|-1|-1|\n'
		fi
		i=$((i + 1))
	done
}

scan_apply() { # stdin: scan_job output -> versions, NPM_ROOT, INSTALLED, sizes
	local tag a b c d
	local -a ins=() sk=() ck=() cdl=()
	while IFS='|' read -r tag a b c d; do
		case $tag in
		V)
			NODE_VER=${a:-none}
			NPM_VER=${b:-none}
			;;
		R) [[ -n $a ]] && NPM_ROOT=$a ;;
		A)
			ins+=("$a")
			sk+=("$b")
			ck+=("$c")
			cdl+=("${d//$'\037'/$'\n'}")
			;;
		esac
	done
	((${#ins[@]} == ${#TOOLS[@]})) || return 1
	INSTALLED=("${ins[@]}")
	SIZE_KB=("${sk[@]}")
	CACHE_KB=("${ck[@]}")
	CACHE_DIRS=("${cdl[@]}")
	SIZES_PENDING=0
	return 0
}

# Refresh: installed state now (fast), sizes and versions in the background.
start_scan() { # [toast when finished] [busy label]
	SCAN_DONE_MSG=${1:-}
	UPD_ON=0
	BUSY_MSG=${2:-measuring disk usage…}
	detect_installed
	SIZES_PENDING=1
	build_list
	# Paint the fresh list before forking: a fork alone can take ~250 ms on
	# Windows, and the user should see the list, not a blank or stale screen.
	((UI_ACTIVE)) && render
	prog_begin
	bg_start scan_job && return 0
	# No temp dir for the job: measure in the foreground instead.
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	build_list
	[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
}

scan_collect() { # main loop: apply the job's result once it has finished
	bg_busy || {
		UPD_ON=0 # an action screen stopped the question
		return 0
	}
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 0
	if ((UPD_ON)); then
		UPD_ON=0
		prog_end
		if ((rc == 0)) && upd_apply <"$BG_OUT"; then
			build_list
			upd_toast
		else
			((rc)) && UPD_ERR="it was stopped"
			toast "npm was not asked: $UPD_ERR" "$RE"
		fi
		return 0
	fi
	if ((rc == 0)) && scan_apply <"$BG_OUT"; then
		prog_end
		build_list
		[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
	else
		prog_end
		SIZES_PENDING=0
		toast "could not measure disk usage — press r to retry" "$RE"
	fi
}

size_cell() { # catalog index -> HU, the 7-cell size column ("…" while pending)
	if ((SIZES_PENDING)) && [[ ${INSTALLED[$1]:-0} == 1 ]]; then
		HU="      …"
		return
	fi
	footprint_kb "$1"
	human_kb "$FK"
}

human_kb() { # KB -> HU, right-aligned in 7 cells; -1 renders as "-"
	local kb=$1 s
	if ((kb < 0)); then
		s="-"
	elif ((kb < 1024)); then
		s="${kb}K"
	elif ((kb < 1048576)); then
		s="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		s="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
	printf -v HU '%7s' "$s"
}

# Total footprint of one catalog entry (package + cache), -1 when not installed.
footprint_kb() { # catalog index -> FK
	local kb=${SIZE_KB[$1]:--1}
	((kb >= 0)) && kb=$((kb + ${CACHE_KB[$1]:-0}))
	FK=$kb
}

build_list() {
	F_IDX=()
	F_ID=()
	F_NAME=()
	F_CAT=()
	F_PKG=()
	F_BIN=()
	F_DESC=()
	F_AUTH=()
	F_STATUS=()
	CNT_ALL=0
	CNT_FREE=0
	CNT_PAID=0
	CNT_INS=0
	NINST=0
	local i=0 t id name cat pkg bin desc auth ins q hay nocase=0
	# Bash 3.2 has no lowercase expansion; nocasematch gives the same
	# case-insensitive search and is restored right after the loop.
	q=$QUERY
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	for t in "${TOOLS[@]}"; do
		IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
		ins=${INSTALLED[$i]:-0}
		CNT_ALL=$((CNT_ALL + 1))
		if ((ins)); then
			CNT_INS=$((CNT_INS + 1))
			NINST=$((NINST + 1))
		fi
		if [[ $cat == "free" ]]; then CNT_FREE=$((CNT_FREE + 1)); else CNT_PAID=$((CNT_PAID + 1)); fi
		i=$((i + 1))

		case "$MODE" in
		free) [[ $cat == "free" ]] || continue ;;
		paid) [[ $cat == "paid" ]] || continue ;;
		installed) ((ins)) || continue ;;
		esac
		if [[ -n $q ]]; then
			hay="${name} ${desc} ${auth} ${id} ${pkg}"
			[[ $hay == *"$q"* ]] || continue
		fi
		F_IDX+=("$((i - 1))")
		F_ID+=("$id")
		F_NAME+=("$name")
		F_CAT+=("$cat")
		F_PKG+=("$pkg")
		F_BIN+=("$bin")
		F_DESC+=("$desc")
		F_AUTH+=("$auth")
		F_STATUS+=("$ins")
	done
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_NAME[@]}
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

# --- Rendering --------------------------------------------------------------
LR=""
list_row() { # filtered index -> LR is exactly the left pane width
	# width: 2 + dot + space + NAMEW + space + 10 (state) [+ space + 7 (size)]
	local i=$1 gi=${F_IDX[$1]}
	local name="${F_NAME[$i]}" cat="${F_CAT[$i]}" ins="${F_STATUS[$i]}"
	local sel=0
	((i == SEL)) && sel=1
	local nm st status sc dotc dot sz="" mk=" "
	[[ $AMARK == *" $gi "* ]] && mk="${A}✔${R}"
	fit_to nm "$name" "$NAMEW"
	if ((ins)) && [[ -n ${UPD_NEW[$gi]:-} ]]; then
		status="update"
		sc=$YE
	elif ((ins)); then
		status="installed"
		sc=$GR
	else
		status="install"
		sc=$DI
	fi
	printf -v st '%*s' 10 "$status"
	dot="●"
	dotc=$CY
	[[ $cat == "paid" ]] && dotc=$A2
	if ((SHOW_SIZE)); then
		size_cell "$gi"
		sz=$HU
	fi
	if ((sel)); then
		[[ $mk == " " ]] || mk+=$SB
		LR="${SB}${A}▌${R}${SB}${mk}${dotc}${dot}${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
		((SHOW_SIZE)) && LR+="${SB} ${DI}${sz}${R}"
	else
		LR=" ${mk}${dotc}${dot}${R} ${TX}${nm}${R} ${sc}${st}${R}"
		((SHOW_SIZE)) && LR+=" ${DI}${sz}${R}"
	fi
}

build_details() {
	DL=()
	if ((COUNT == 0)); then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	local idx=${F_IDX[$SEL]} id name cat pkg bin desc auth _r line word
	IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
	det_head "$name"
	line=""
	for word in $desc; do
		if ((${#line} == 0)); then
			line="$word"
		elif ((${#line} + 1 + ${#word} <= DET_W)); then
			line+=" $word"
		else
			DL+=("${TX}${line}${R}")
			line="$word"
		fi
	done
	[[ -n $line ]] && DL+=("${TX}${line}${R}")
	DL+=("")
	det_field category "$cat"
	det_field auth "$auth"
	pkg_split "$pkg"
	det_field package "$PK_LABEL"
	det_field binary "$bin"
	local lbl
	printf -v lbl '%-9s' "state"
	if [[ ${F_STATUS[$SEL]} == 1 ]]; then
		DL+=("${DI}${lbl}${R}${GR}● installed${R}")
	else
		DL+=("${DI}${lbl}${R}${YE}○ not installed${R}")
	fi
	if [[ ${F_STATUS[$SEL]} == 1 && -n ${UPD_NEW[$idx]:-} ]]; then
		DL+=("${DI}update   ${R}${YE}${UPD_OLD[$idx]} → ${UPD_NEW[$idx]}${R}")
	fi
	if [[ ${F_STATUS[$SEL]} == 1 ]] && ((SIZES_PENDING)); then
		det_field size "…"
		det_field cache "…"
	elif [[ ${F_STATUS[$SEL]} == 1 ]]; then
		local psz csz tsz cpath n=0 first=""
		human_kb "${SIZE_KB[$idx]:--1}"
		psz=${HU#"${HU%%[! ]*}"}
		human_kb "${CACHE_KB[$idx]:--1}"
		csz=${HU#"${HU%%[! ]*}"}
		footprint_kb "$idx"
		human_kb "$FK"
		tsz=${HU#"${HU%%[! ]*}"}
		det_field size "$tsz (pkg $psz / cache $csz)"
		while IFS= read -r cpath; do
			[[ -n $cpath ]] || continue
			((n == 0)) && first=$cpath
			n=$((n + 1))
		done <<<"${CACHE_DIRS[$idx]:-}"
		if ((n)); then
			det_field cache "$first"
			((n > 1)) && det_field "" "(+$((n - 1)) more)"
		else
			det_field cache "none found"
		fi
	fi
	DL+=("")
	if [[ ${F_STATUS[$SEL]} == 1 ]]; then
		if [[ -n ${UPD_NEW[$idx]:-} ]]; then
			line="${B}U${R}${DI} update${R}"
		else
			line="${B}R${R}${DI} newer version?${R}"
		fi
		DL+=("${GR}●${R}${TX} ready${R}  ${DI}·${R}  ${B}Enter${R}${DI} to launch${R}")
		DL+=("${B}d${R}${TX} uninstall${R}  ${DI}·${R}  ${B}c${R}${DI} clear cache${R}")
		DL+=("$line")
	else
		DL+=("${YE}○${R}${TX} install${R}  ${DI}·${R}  ${B}Enter${R}${DI} to get + open${R}")
	fi
}

# Filter tabs, shared by both layouts. Sets TB (colored), TBP (plain),
# TAB_HITS and leaves the caller to place the row.
# While typing a search the prompt owns the whole row, so the query can never
# be squeezed out by the tabs. Long queries keep their tail and the cursor.
build_tabs() {
	local -a full=(ALL FREE PAID INSTALLED) abbr=(ALL FREE PAID INST) mmode=(all free paid installed)
	local -a mcnt=("$CNT_ALL" "$CNT_FREE" "$CNT_PAID" "$CNT_INS")
	local style=counts i=0 label x=2 no
	# Sheet-numbered tabs (DESIGN.md §5: "01 ALL 24"). Try roomy labels first,
	# then abbreviations, then numbered labels alone, then bare labels, so the
	# tab row never overflows a narrow compact terminal.
	for style in counts abbr numbered bare; do
		TB="  "
		TBP="  "
		TAB_HITS=()
		x=2
		for i in 0 1 2 3; do
			no="0$((i + 1))"
			case $style in
			counts) label=" ${no} ${full[$i]} ${mcnt[$i]} " ;;
			abbr) label=" ${no} ${abbr[$i]} ${mcnt[$i]} " ;;
			numbered) label=" ${no} ${abbr[$i]} " ;;
			*) label=" ${abbr[$i]} " ;;
			esac
			TBP+="$label"
			if [[ $MODE == "${mmode[$i]}" ]]; then
				TB+="${TABBG}${TABFG}${B}${label}${R}"
			elif [[ $style == bare ]]; then
				TB+="${DI}${label}${R}"
			else
				TB+=" ${A}${no}${R}${DI}${label:3}${R}"
			fi
			TAB_HITS+=("$((x + 1)):$((x + ${#label})):${mmode[$i]}")
			x=$((x + ${#label}))
			if ((i < 3)); then
				TB+=" "
				TBP+=" "
				x=$((x + 1))
			fi
		done
		((${#TBP} <= COLS - 14)) && return 0
	done
}

# One line per agent: no detail pane, no subtitle. Used on terminals that
# cannot host the two-pane layout, and when the user forces it.
render_compact() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	if ((cols < 40 || rows < 8)); then
		small_notice "compact mode needs 40×8 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi

	local _r _s
	hdr_ver "$cols" "AGENT LAUNCHER" "${OS_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  AGENT LAUNCHER  ${HVP}" \
		"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	TAB_Y=3
	local vis=$((rows - 6))
	((vis < 1)) && vis=1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0

	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		local first last tailc tailp
		if ((COUNT == 0)); then
			first=0
			last=0
		else
			first=$((OFF + 1))
			last=$((OFF + vis))
			((last > COUNT)) && last=$COUNT
		fi
		tailp=" ${first}-${last} / ${COUNT} "
		tailc="${DI}${tailp}${R}"
		spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
		L+=("$_s")
	fi
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	LIST_TOP=5
	LIST_BOTTOM=$((rows - 2))
	local k fi name cat ins nm st sc tier tierc dot dotc namew gi sz mk
	SHOW_SIZE=0
	namew=$((cols - 21))
	if ((cols >= 76)); then
		SHOW_SIZE=1
		namew=$((cols - 29))
	fi
	((namew < 8)) && namew=8
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi >= COUNT)); then
			spaces_to _s "$cols"
			L+=("$_s")
			continue
		fi
		name="${F_NAME[$fi]}"
		cat="${F_CAT[$fi]}"
		ins="${F_STATUS[$fi]}"
		fit_to nm "$name" "$namew"
		mk=" "
		[[ $AMARK == *" ${F_IDX[$fi]} "* ]] && mk="${A}✔${R}"
		if ((ins)) && [[ -n ${UPD_NEW[${F_IDX[$fi]}]:-} ]]; then
			st="update"
			sc=$YE
		elif ((ins)); then
			st="installed"
			sc=$GR
		else
			st="install"
			sc=$DI
		fi
		printf -v st '%*s' 10 "$st"
		tier="$cat"
		tierc=$CY
		[[ $cat == paid ]] && tierc=$A2
		dot="●"
		dotc=$CY
		[[ $cat == paid ]] && dotc=$A2
		sz=""
		if ((SHOW_SIZE)); then
			size_cell "${F_IDX[$fi]}"
			sz=" ${DI}${HU}${R}"
		fi
		if ((fi == SEL)); then
			[[ $mk == " " ]] || mk+=$SB
			if ((SHOW_SIZE)); then
				L+=("${SB}${A}▌${R}${SB}${mk}${dotc}${dot}${R}${SB} ${B}${TX}${nm}${R}${SB} ${tierc}${tier}${R}${SB} ${sc}${st}${R}${SB}${sz}${R}")
			else
				L+=("${SB}${A}▌${R}${SB}${mk}${dotc}${dot}${R}${SB} ${B}${TX}${nm}${R}${SB} ${tierc}${tier}${R}${SB} ${sc}${st}${R}")
			fi
		else
			L+=(" ${mk}${dotc}${dot}${R} ${TX}${nm}${R} ${tierc}${tier}${R} ${sc}${st}${R}${sz}")
		fi
	done

	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")
	local keys kp
	host_keys
	if ((cols >= 80)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}i${R}${DI} install  ${R}${B}/${R}${DI} find  ${R}${B}s${R}${DI} settings  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓ move  ⏎ open  i install  / find  s settings  ? help  ${HKP}"
	elif ((cols >= 56)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓ move  ⏎ open  / find  ? help  ${HKP}"
	elif ((HOSTED)); then
		# 40 cells: the leave keys matter more than search (? help lists it).
		keys="  ${B}↑↓${R}  ${B}⏎${R}${DI} open  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓  ⏎ open  ? help  ${HKP}"
	else
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help${R}"
		kp="  ↑↓ move  ⏎ open  / find  ? help"
	fi
	if ((SIZES_PENDING || UPD_ON)); then
		# Compact has no status line: the busy indicator takes the legend's place.
		local bm=${TOAST:-$BUSY_MSG}
		((${#bm} > cols - 6)) && clip_to bm "$bm" $((cols - 6))
		keys="  ${YE}${SPIN}${R} ${YE}${bm}${R}"
		kp="  ${SPIN} ${bm}"
	fi
	local rinf="" rinfp=""
	if ((cols - ${#kp} >= 26)); then
		rinfp="${COUNT} shown"
		rinf="${DI}${rinfp}${R}"
	fi
	spread_to SL "$keys" "$kp" "$rinf" "$rinfp" "$cols"
	L+=("$SL")
	AG_SL_ROW=$((${#L[@]}))
	AG_SL_COLS=$cols
	AG_SL_COMPACT=1

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

# The full footer's last line (busy spinner, toast or the counters).
agents_status_line() { # cols -> SL
	local cols=$1 status statusp sn rinf rinfp
	if ((SIZES_PENDING || UPD_ON)); then
		# Busy indicator (DESIGN.md §5): spinner, then the toast or the job label.
		busy_hint
		((${#TOAST} + ${#BUSY_MSG} + ${#BH} + 6 <= cols)) || BH=""
		if [[ -n $TOAST ]]; then
			status="  ${YE}${SPIN}${R} ${TOASTC}${TOAST}${BH}${R}"
			statusp="  ${SPIN} ${TOAST}${BH}"
		else
			status="  ${YE}${SPIN} ${BUSY_MSG}${BH}${R}"
			statusp="  ${SPIN} ${BUSY_MSG}${BH}"
		fi
	elif [[ -n $TOAST ]]; then
		status="${TOASTC}  ${TOAST}${R}"
		statusp="  ${TOAST}"
	elif [[ $AMARK != " " ]]; then
		local -a mk
		read -r -a mk <<<"$AMARK"
		status="  ${A}✔${R}${DI} ${#mk[@]} marked  ·  U update  ·  Space toggle  ·  Esc clear${R}"
		statusp="  ✔ ${#mk[@]} marked  ·  U update  ·  Space toggle  ·  Esc clear"
	elif ((cols >= 106)); then
		status="  ${DI}${CY}●${R}${DI} free  ${R}${A2}●${R}${DI} paid  ·  ${GR}●${R}${DI} installed  ·  click a row to select, click again to open${R}"
		statusp="  ● free  ● paid  ·  ● installed  ·  click a row to select, click again to open"
	else
		status="  ${CY}●${R}${DI} free  ${R}${A2}●${R}${DI} paid  ·  ${GR}●${R}${DI} installed${R}"
		statusp="  ● free  ● paid  ·  ● installed"
	fi
	# Title block: counters, then the sheet number of the active tab.
	local sn=1
	case $MODE in free) sn=2 ;; paid) sn=3 ;; installed) sn=4 ;; esac
	sheet_tag "$sn" 4
	local rinf="${DI}${COUNT} shown  ·  ${NINST} installed${R}  ${RU}│${R}  ${SH}"
	local rinfp="${COUNT} shown  ·  ${NINST} installed  │  ${SHP}"
	# If the left text leaves no comfortable gap, shed the sheet tag, then the
	# counters, rather than letting the two run together.
	if ((cols - ${#statusp} - ${#rinfp} < 4)); then
		rinf="${DI}${COUNT} shown  ·  ${NINST} installed${R}"
		rinfp="${COUNT} shown  ·  ${NINST} installed"
	fi
	if ((cols - ${#statusp} - ${#rinfp} < 4)); then
		rinf=""
		rinfp=""
	fi
	spread_to SL "$status" "$statusp" "$rinf" "$rinfp" "$cols"
}

# The compact footer's last line (the key row; a busy indicator replaces it).
agents_status_line_compact() { # cols -> SL
	local cols=$1 keys kp rinf="" rinfp=""
	host_keys
	if ((cols >= 80)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}i${R}${DI} install  ${R}${B}/${R}${DI} find  ${R}${B}s${R}${DI} settings  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓ move  ⏎ open  i install  / find  s settings  ? help  ${HKP}"
	elif ((cols >= 56)); then
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓ move  ⏎ open  / find  ? help  ${HKP}"
	elif ((HOSTED)); then
		# 40 cells: the leave keys matter more than search (? help lists it).
		keys="  ${B}↑↓${R}  ${B}⏎${R}${DI} open  ${R}${B}?${R}${DI} help  ${R}${HK}"
		kp="  ↑↓  ⏎ open  ? help  ${HKP}"
	else
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help${R}"
		kp="  ↑↓ move  ⏎ open  / find  ? help"
	fi
	if ((SIZES_PENDING || UPD_ON)); then
		# Compact has no status line: the busy indicator takes the legend's place.
		local bm=${TOAST:-$BUSY_MSG}
		((${#bm} > cols - 6)) && clip_to bm "$bm" $((cols - 6))
		keys="  ${YE}${SPIN}${R} ${YE}${bm}${R}"
		kp="  ${SPIN} ${bm}"
	fi
	if ((cols - ${#kp} >= 26)); then
		rinfp="${COUNT} shown"
		rinf="${DI}${rinfp}${R}"
	fi
	spread_to SL "$keys" "$kp" "$rinf" "$rinfp" "$cols"
}

# A busy tick only advances one spinner glyph; the frame above the status line
# did not change, so rewriting it would cost 5-30 ms (measured) per tick for
# nothing. One cursor-addressed line replaces render for that tick.
agents_spin_draw() { # rewrite the footer's status line; 1 when it should not
	((AG_SL_ROW > 0 && AG_SL_COLS > 0)) || return 1
	((HELP || SETTINGS)) && return 1 # an overlay hides the line: do not animate
	if ((AG_SL_COMPACT)); then
		agents_status_line_compact "$AG_SL_COLS"
	else
		agents_status_line "$AG_SL_COLS"
	fi
	printf '\e[%d;1H%s\e[K' "$AG_SL_ROW" "$SL"
}

render() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	local compact=0
	[[ $DENSITY == compact ]] && compact=1
	[[ $DENSITY == auto ]] && ((cols < 64 || rows < 16)) && compact=1
	if ((compact)); then
		render_compact
		return
	fi
	if ((cols < 64 || rows < 16)); then
		small_notice "this UI needs at least 64×16 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi

	local lw=$((cols * 46 / 100))
	((lw < 36)) && lw=36
	((lw > cols - 26)) && lw=$((cols - 26))
	local rw=$((cols - lw - 1))
	# The size column needs 8 more cells; below that the name keeps the room and
	# the numbers stay in the details pane only.
	SHOW_SIZE=0
	NAMEW=$((lw - 15))
	if ((lw >= 46)); then
		SHOW_SIZE=1
		NAMEW=$((lw - 23))
	fi
	((NAMEW < 10)) && NAMEW=10
	DET_W=$((rw - 1))

	# 1 header ---------------------------------------------------------------
	local _r _s
	dwg_tag
	hdr_ver "$cols" "AGENT LAUNCHER" "${DWP}${OS_NAME} · ${SHELL_NAME}"
	spread_to _s "  ${TITLEG}${R}  ${HV}" "  AGENT LAUNCHER  ${HVP}" \
		"${DW}${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${DWP}${OS_NAME} · ${SHELL_NAME}" "$cols"
	L+=("$_s")
	local sub="free & paid CLI coding agents  ·  install, open, manage"
	local rp2="node ${NODE_VER}  ·  npm ${NPM_VER}"
	spread_to _s "  ${DI}${sub}${R}" "  ${sub}" "${DI}${rp2}${R}" "$rp2" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	# 2 filter tabs ----------------------------------------------------------
	local content_end=$((rows - 3))
	TAB_Y=4
	LIST_TOP=6
	LIST_BOTTOM=$content_end
	local vis=$((content_end - 6 + 1))
	((vis < 1)) && vis=1
	# Keep the selection inside the viewport before anything reads the range.
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0

	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		local first last tailc tailp
		if ((COUNT == 0)); then
			first=0
			last=0
		else
			first=$((OFF + 1))
			last=$((OFF + vis))
			((last > COUNT)) && last=$COUNT
		fi
		tailp=" ${first}-${last} / ${COUNT} "
		tailc="${DI}${tailp}${R}"
		spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
		L+=("$_s")
	fi
	# The pane divider joins the rules above and below it, like a drawing border.
	joint_rule_to _r "$cols" "$lw" "┬"
	L+=("${RU}${_r}${R}")

	# 3 content --------------------------------------------------------------
	build_details
	local k fi right
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then
			list_row "$fi"
		else
			spaces_to LR "$lw"
		fi
		right="${DL[$k]:-}"
		((${#right} > DET_W)) && clip_to right "$right" "$DET_W"
		L+=("${LR}${RU}│${R}${right}")
	done

	# 4 footer ---------------------------------------------------------------
	joint_rule_to _r "$cols" "$lw" "┴"
	L+=("${RU}${_r}${R}")
	local keys
	host_keys
	if ((cols >= 108)); then
		keys="  ${B}↑↓${R}${DI} move   ${R}${B}←→${R}${DI} filter   ${R}${B}Enter${R}${DI} open   ${R}${B}i${R}${DI} install   ${R}${B}/${R}${DI} search   ${R}${B}r${R}${DI} refresh   ${R}${B}?${R}${DI} help   ${R}${HK}"
	else
		keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}i${R}${DI} install  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${HK}"
	fi
	L+=("$keys")
	agents_status_line "$cols"
	L+=("$SL")
	AG_SL_ROW=$((${#L[@]}))
	AG_SL_COLS=$cols
	AG_SL_COMPACT=0

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

draw_help() {
	local -a HELP_LEAVE
	if ((HOSTED)); then
		HELP_LEAVE=("${B}q${R} / ${B}b${R}          back to the toolbox list"
			"${B}Q${R} / ${B}Ctrl-C${R}     quit the toolbox")
	else
		HELP_LEAVE=("${B}q${R}              quit")
	fi
	local -a hl=(
		""
		"${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last agent"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch filter tab"
		"${B}Enter${R}          open, or install then open"
		"${B}i${R}              install selected agent"
		"${B}d${R} / ${B}u${R}          uninstall selected agent"
		"${B}c${R}              clear its cache (regenerable only)"
		"${B}R${R}              ask npm for newer versions"
		"${B}U${R}              update the marked agents, or all with a newer version"
		"${B}Space${R} / ${B}a${R}      mark an agent / all installed"
		"${B}o${R}              open selected agent"
		"${B}/${R}              search the catalog"
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}r${R}              refresh installed status"
		"${B}?${R}              toggle this help"
		"${HELP_LEAVE[@]}"
		""
		"${DI}mouse${R}          click to select · click again to open"
		"${DI}               wheel to scroll · click tabs to filter"
		""
	)
	# help_box (lib/tui.sh) fits the list to short terminals; draw_settings is
	# shared as is.
	BOX=("${hl[@]}")
	help_box
}

# --- Actions ----------------------------------------------------------------
set_mode() {
	MODE="$1"
	SEL=0
	OFF=0
	build_list
}

cycle_mode() {
	local -a order=(all free paid installed) i
	local cur=0
	for i in 0 1 2 3; do [[ $MODE == "${order[$i]}" ]] && cur=$i; done
	cur=$(((cur + $1 + 4) % 4))
	set_mode "${order[$cur]}"
}

activate_selected() {
	((COUNT == 0)) && {
		toast "nothing selected" "$YE"
		return
	}
	local idx=${F_IDX[$SEL]}
	if [[ ${INSTALLED[$idx]:-0} == 1 ]]; then do_open "$idx"; else do_install "$idx"; fi
}

do_install() {
	local idx=$1
	local id name cat pkg bin desc auth
	IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
	pkg_split "$pkg"
	term_open "Install $name"
	printf '  package : %s\n\n' "$PK_LABEL"
	local ok=0 why="Check npm / network and try again." cmd
	gate "install $name ($PK_LABEL)" || {
		term_close
		((SIZES_PENDING)) && start_scan
		return
	}
	case $PK_KIND in
	pipx)
		why="Needs pipx (or pip3) and network."
		if has_pipx; then
			pipx install "$PK_NAME" && ok=1
		elif command_exists pip3; then
			pip3 install --user "$PK_NAME" && ok=1
		fi
		;;
	uv)
		why="Needs uv (https://docs.astral.sh/uv/) and network."
		command_exists uv && uv tool install "$PK_NAME" && ok=1
		;;
	script)
		# A remote script runs with the user's rights: show it, ask first.
		if on_windows && [[ -n $PK_PS ]]; then
			cmd="irm '$PK_PS' | iex"
			why="Needs PowerShell and network."
		else
			cmd="curl -fsSL '$PK_SH' | bash"
			why="Needs curl, bash and network."
		fi
		printf '  This runs the vendor install script:\n\n    %s\n\n' "$cmd"
		if confirm_yes "  Run it? [y/N] "; then
			printf '\n'
			if on_windows && [[ -n $PK_PS ]]; then
				command_exists powershell.exe &&
					powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$cmd" && ok=1
			elif command_exists curl; then
				curl -fsSL "$PK_SH" | bash && ok=1
			fi
		else
			why="Cancelled — nothing installed."
		fi
		;;
	*)
		if has_npm; then
			npm install -g "$PK_NAME" && ok=1
			if ((! ok)) && ! on_windows && command_exists sudo; then
				printf '\n  npm failed. If it may not write to the global folder, root can:\n\n    sudo npm install -g %s\n\n' "$PK_NAME"
				confirm_yes "  Run it as root? [y/N] " && sudo npm install -g "$PK_NAME" && ok=1
			fi
		fi
		;;
	esac
	printf '\n'
	if ((ok)); then
		printf '  %s✔ %s installed.%s\n' "$GR" "$name" "$R"
		[[ $PK_KIND == npm ]] || command_exists "$bin" ||
			printf '  %s%s is not on PATH yet — open a new terminal if it does not show as installed.%s\n' "$DI" "$bin" "$R"
	else printf '  %s✖ Install failed.%s %s\n' "$RE" "$R" "$why"; fi
	[[ $why == Cancelled* ]] || act_log "$((1 - ok))" "install $name ($PK_LABEL)"
	((ok)) && UPD_NEW[idx]=""
	if ((ok)); then ACT_RES="$GR✔ $name installed$R"; else ACT_RES="$RE✖ not installed$R"; fi
	term_close
	start_scan
	if ((ok)); then
		toast "$name installed — press Enter to launch" "$GR"
	else toast "install of $name failed" "$RE"; fi
}

upd_cmd() { # catalog index -> UC, the command that updates it
	local id name cat pkg _r
	UC=()
	upd_kind "$1"
	IFS='|' read -r id name cat pkg _r <<<"${TOOLS[$1]}"
	case $UK in
	npm)
		# A global folder of root's: root's npm has to write there.
		[[ -w $NPM_ROOT ]] || on_windows || ! command_exists sudo || UC=(sudo)
		UC+=(npm install -g "$PK_NAME@${UPD_NEW[$1]:-latest}")
		;;
	pipx) UC=(pipx upgrade "$PK_NAME") ;;
	uv) UC=(uv tool upgrade "$PK_NAME") ;;
	esac
}

do_update() { # U : the marked agents, or every one with a newer version
	local i k name rc n=0 bad=0 stop=0 res="" v id cat pkg _r
	local -a todo=() mk=()
	if ((UPD_ON)); then
		toast "still asking npm — press U again in a moment" "$YE"
		return
	fi
	if [[ $AMARK == " " ]] && ((!UPD_ASKED)); then
		check_updates
		return
	fi
	read -r -a mk <<<"$AMARK"
	if ((${#mk[@]} == 0)); then
		for ((i = 0; i < ${#TOOLS[@]}; i++)); do
			[[ ${INSTALLED[$i]:-0} == 1 && -n ${UPD_NEW[$i]:-} ]] && mk+=("$i")
		done
	fi
	if ((${#mk[@]} == 0)); then
		toast "nothing to update — R asks npm again" "$GR"
		return
	fi
	term_open "Update agents"
	for i in "${mk[@]}"; do
		IFS='|' read -r id name _r <<<"${TOOLS[$i]}"
		upd_kind "$i"
		v="newest version"
		if [[ -z $UK ]]; then
			printf '  %s-%s %-22s %snot from npm, pipx or uv: use its own updater%s\n' "$YE" "$R" "$name" "$DI" "$R"
			continue
		elif [[ -n ${UPD_NEW[$i]:-} ]]; then
			v="${UPD_OLD[$i]} → ${UPD_NEW[$i]}"
		elif [[ $UK == npm ]] && ((UPD_ASKED)); then
			printf '  %s✔%s %-22s %salready the newest%s\n' "$GR" "$R" "$name" "$DI" "$R"
			AMARK=${AMARK/" $i "/ }
			continue
		fi
		upd_cmd "$i"
		printf '  %s●%s %-22s %s\n      %s%s%s\n' "$A" "$R" "$name" "$v" "$DI" "${UC[*]}" "$R"
		todo+=("$i")
	done
	printf '\n'
	if ((${#todo[@]} == 0)); then
		term_close "nothing to update" "$GR"
		((SIZES_PENDING)) && start_scan
		return
	fi
	printf '  %sClose these agents first: one that runs keeps its old files in use.%s\n\n' "$DI" "$R"
	if ! confirm_yes "  Update ${#todo[@]} agent(s)? [y/N] " || ! gate "update ${#todo[@]} agent(s)"; then
		term_close "nothing updated"
		((SIZES_PENDING)) && start_scan
		return
	fi
	for ((k = 0; k < ${#todo[@]}; k++)); do
		i=${todo[$k]}
		IFS='|' read -r id name cat pkg _r <<<"${TOOLS[$i]}"
		if ((stop)); then
			res+="  $YE-$R $name: not started"$'\n'
			continue
		fi
		((ACT_ON)) && act_status "$((k + 1)) of ${#todo[@]}: $name"
		upd_cmd "$i"
		printf '\n  %s$ %s%s\n\n' "$DI" "${UC[*]}" "$R"
		"${UC[@]}"
		rc=$?
		v=""
		if [[ $UK == npm ]]; then
			# npm's word is not enough: the version that is there now decides.
			json_version "$NPM_ROOT/$PK_NAME/package.json" && v=$JV
			ctl_clean v "$v"
			((rc == 0)) && [[ -n ${UPD_NEW[$i]:-} && $v != "${UPD_NEW[$i]}" ]] && rc=1
		fi
		act_log "$rc" "${UC[*]}"
		if ((rc == 0)); then
			n=$((n + 1))
			res+="  $GR✔$R $name${v:+ $v}"$'\n'
			AMARK=${AMARK/" $i "/ }
			UPD_NEW[i]=""
		else
			bad=$((bad + 1))
			res+="  $RE✖$R $name: failed (code $rc)${v:+, still $v}"$'\n'
			((rc == 130)) && stop=1
		fi
	done
	printf '\n%s' "$res"
	v="$n updated"
	((bad)) && v+=", $bad failed"
	((stop)) && v+=", stopped"
	if ((bad)); then term_close "$v" "$RE"; else term_close "$v" "$GR"; fi
	start_scan
	if ((bad)); then toast "$v" "$RE"; else toast "$v" "$GR"; fi
}

toggle_mark() { # Space : the selected agent, then one down
	((COUNT)) || return 0
	local i=${F_IDX[$SEL]}
	if [[ $AMARK == *" $i "* ]]; then
		AMARK=${AMARK/" $i "/ }
	elif [[ ${INSTALLED[$i]:-0} == 1 ]]; then
		AMARK+="$i "
	else
		toast "only installed agents can be marked" "$YE"
		return 0
	fi
	move_sel 1
}

mark_all() { # a : every installed agent in this list, or none of them
	local i k=0
	for i in ${F_IDX[@]+"${F_IDX[@]}"}; do
		[[ ${INSTALLED[$i]:-0} == 1 && $AMARK != *" $i "* ]] && AMARK+="$i " k=1
	done
	((k)) || AMARK=" "
	return 0
}

do_open() {
	local idx=$1
	local id name cat pkg bin desc auth
	IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
	if [[ ${INSTALLED[$idx]:-0} != 1 ]]; then
		toast "$name is not installed — press i to install" "$YE"
		return
	fi
	term_open "$name"
	gate "open $name" || {
		term_close
		((SIZES_PENDING)) && start_scan
		return
	}
	run_tty "$bin"
	local rc=$RC
	printf '  %s exited (code %s).\n' "$name" "$rc"
	# A clean exit needs no extra key; after an error the code stays readable.
	((rc == 0)) && TERM_NOWAIT=1
	term_close "$name closed"
	((SIZES_PENDING)) && start_scan
	return 0
}

safe_cache_dir() { # 0 when this path is a per-agent cache dir we may delete
	local d=$1 rel
	[[ -n $d && -d $d ]] || return 1
	[[ $d == "$HOME"/* ]] || return 1
	rel=${d#"$HOME"/}
	case $rel in
	.cache | .config | .local | .local/share | .local/state | .npm | "") return 1 ;;
	esac
	# At least two levels below $HOME: .foo/cache or .cache/foo, never a root.
	[[ $rel == */* ]] || return 1
	return 0
}

do_uninstall() {
	local idx=$1
	local id name cat pkg bin desc auth
	IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
	if [[ ${INSTALLED[$idx]:-0} != 1 ]]; then
		toast "$name is not installed" "$YE"
		return
	fi
	pkg_split "$pkg"
	term_open "Uninstall $name"
	printf '  package : %s\n' "$PK_LABEL"
	if [[ $PK_KIND == script ]]; then
		# Vendor scripts put files in their own places and ship no common
		# uninstaller; deleting guesses would be unsafe. Point at the binary.
		printf '  %s was installed by its vendor script, which has no standard\n' "$name"
		printf '  uninstaller. Remove it by hand or with the vendor'"'"'s instructions:\n\n'
		printf '    binary : %s\n' "$(command -v "$bin" 2>/dev/null || printf '%s' "$bin")"
		term_close "$name: remove it by hand (vendor install)" "$YE"
		((SIZES_PENDING)) && start_scan
		return
	fi
	printf '  removes : the CLI only — cache and config are kept\n\n'
	local ok=0
	if confirm_yes "  Remove $name? [y/N] " && gate "uninstall $name ($PK_LABEL)"; then
		case $PK_KIND in
		pipx) has_pipx && pipx uninstall "$PK_NAME" && ok=1 ;;
		uv) command_exists uv && uv tool uninstall "$PK_NAME" && ok=1 ;;
		*)
			if has_npm; then
				npm uninstall -g "$PK_NAME" && ok=1
				if ((! ok)) && ! on_windows && command_exists sudo; then
					printf '\n  npm failed. If it may not write to the global folder, root can:\n\n    sudo npm uninstall -g %s\n\n' "$PK_NAME"
					confirm_yes "  Run it as root? [y/N] " && sudo npm uninstall -g "$PK_NAME" && ok=1
				fi
			fi
			;;
		esac
		printf '\n'
		if ((ok)); then
			act_log 0 "uninstall $name ($PK_LABEL)"
			printf '  %s✔ %s uninstalled.%s\n' "$GR" "$name" "$R"
		else
			act_log 1 "uninstall $name ($PK_LABEL)"
			printf '  %s✖ Uninstall failed.%s Check npm / permissions and try again.\n' "$RE" "$R"
		fi
	else
		printf '  cancelled — nothing removed.\n'
	fi
	if ((ok)); then ACT_RES="$GR✔ done$R"; else ACT_RES="${DI}nothing changed$R"; fi
	term_close
	start_scan
	if ((ok)); then toast "$name uninstalled" "$GR"; else toast "uninstall cancelled" "$MU"; fi
}

do_clear_cache() {
	local idx=$1
	local id name cat pkg bin desc auth
	IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
	if ((SIZES_PENDING)); then
		toast "still measuring $name — press c again in a moment" "$YE"
		return
	fi
	local dirs=${CACHE_DIRS[$idx]:-}
	if [[ -z $dirs ]]; then
		toast "$name has no cache dirs to clear" "$YE"
		return
	fi
	local d sz
	term_open "Clear cache — $name"
	human_kb "${CACHE_KB[$idx]:--1}"
	sz=${HU#"${HU%%[! ]*}"}
	printf '  %s of regenerable data in:\n\n' "$sz"
	while IFS= read -r d; do
		[[ -n $d ]] && printf '    %s\n' "$d"
	done <<<"$dirs"
	printf '\n  %sCredentials, settings and sessions are not touched.%s\n\n' "$DI" "$R"
	local ok=0 freed=0 kb
	if confirm_yes "  Delete this cache? [y/N] " && gate "rm -rf ${dirs//$'\n'/ }"; then
		while IFS= read -r d; do
			[[ -n $d ]] || continue
			safe_cache_dir "$d" || {
				printf '  %sskipped%s %s\n' "$YE" "$R" "$d"
				continue
			}
			kb=$(dir_kb "$d")
			if rm -rf -- "$d" 2>/dev/null; then
				freed=$((freed + kb))
				ok=1
				act_log 0 "rm -rf $d"
			else
				act_log 1 "rm -rf $d"
				printf '  %scould not remove%s %s\n' "$RE" "$R" "$d"
			fi
		done <<<"$dirs"
	else
		printf '  cancelled — nothing removed.\n'
	fi
	if ((ok)); then ACT_RES="$GR✔ done$R"; else ACT_RES="${DI}nothing changed$R"; fi
	term_close
	start_scan
	if ((ok)); then
		human_kb "$freed"
		sz=${HU#"${HU%%[! ]*}"}
		toast "$sz freed" "$GR"
	else
		toast "cache not cleared" "$MU"
	fi
}

handle_mouse() {
	((SETTINGS)) && return
	local b x y act
	local s="$1"
	act="${s: -1}"
	s="${s%?}"
	IFS=';' read -r b x y <<<"$s"
	[[ $b =~ ^[0-9]+$ ]] || return
	# wheel (bit 6 set)
	if ((b >= 64)); then
		if ((b == 64)); then move_sel -3; elif ((b == 65)); then move_sel 3; fi
		return
	fi
	((b & 32)) && return        # motion: ignore
	(((b & 3) != 0)) && return  # left button only
	[[ $act == "M" ]] || return # press only
	local h
	for h in "${TAB_HITS[@]}"; do
		local hs=${h%%:*} rest=${h#*:}
		local he=${rest%%:*} hm=${rest#*:}
		if ((y == TAB_Y && x >= hs && x <= he)); then
			set_mode "$hm"
			return
		fi
	done
	if ((y >= LIST_TOP && y <= LIST_BOTTOM)); then
		local idx=$((OFF + y - LIST_TOP))
		if ((idx < COUNT)); then
			if ((idx == SEL)); then activate_selected; else SEL=$idx; fi
		fi
	fi
}

handle_ev() {
	EV="${1:-$EV}"
	local k
	if ((SEARCHING)); then
		case "$EV" in
		ENTER) SEARCHING=0 ;;
		ESC | CTRLC)
			SEARCHING=0
			QUERY=""
			SEL=0
			OFF=0
			build_list
			;;
		BACKSPACE)
			QUERY="${QUERY%?}"
			SEL=0
			OFF=0
			build_list
			;;
		UP) move_sel -1 ;;
		DOWN) move_sel 1 ;;
		KEY:*)
			k="${EV#KEY:}"
			QUERY+="$k"
			SEL=0
			OFF=0
			build_list
			;;
		esac
		# Explicit 0: a bare return would pass on build_list's last status
		# (1 when its final ((SEL < 0)) test is false) and the loop would quit.
		return 0
	fi

	if ((SETTINGS)); then
		case "$EV" in
		UP | KEY:k) ((SET_ROW > 0)) && SET_ROW=$((SET_ROW - 1)) || SET_ROW=2 ;;
		DOWN | KEY:j) ((SET_ROW < 2)) && SET_ROW=$((SET_ROW + 1)) || SET_ROW=0 ;;
		LEFT | KEY:h) change_setting -1 ;;
		RIGHT | KEY:l | TAB | ENTER) change_setting 1 ;;
		KEY:s | ESC) SETTINGS=0 ;;
		EOF) return 1 ;;
		CTRLC | KEY:Q)
			host_exit quit
			return 1
			;;
		esac
		return 0
	fi

	case "$EV" in
	RESIZE) return 0 ;; # read_ev already measured the new size (size_changed)
	NONE) return 0 ;;
	EOF) return 1 ;;
	# Hosted by the toolbox: q / b go back to its tool list, Q / Ctrl-C quit
	# the toolbox too. Standalone: q, Q and Ctrl-C all quit.
	KEY:q)
		host_exit back
		return 1
		;;
	KEY:b)
		if ((HOSTED)); then
			host_exit back
			return 1
		fi
		;;
	CTRLC | KEY:Q)
		host_exit quit
		return 1
		;;
	ESC)
		((HELP)) || search_drop || job_cancel || AMARK=" "
		HELP=0
		SETTINGS=0
		;;
	UP | KEY:k) move_sel -1 ;;
	DOWN | KEY:j) move_sel 1 ;;
	PGUP) move_sel -8 ;;
	PGDN) move_sel 8 ;;
	HOME | KEY:g) SEL=0 ;;
	END | KEY:G) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
	LEFT | KEY:h) cycle_mode -1 ;;
	RIGHT | KEY:l | TAB) cycle_mode 1 ;;
	SHIFTTAB) cycle_mode -1 ;;
	ENTER | KEY:o) activate_selected ;;
	KEY:i) ((COUNT > 0)) && do_install "${F_IDX[$SEL]}" ;;
	KEY:d | KEY:u) ((COUNT > 0)) && do_uninstall "${F_IDX[$SEL]}" ;;
	KEY:R) check_updates ;;
	KEY:U) do_update ;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:c) ((COUNT > 0)) && do_clear_cache "${F_IDX[$SEL]}" ;;
	KEY:r)
		toast "" ""
		start_scan "status refreshed" "refreshing installed status…"
		;;
	KEY:/) SEARCHING=1 ;;
	KEY:s)
		SETTINGS=1
		HELP=0
		;;
	KEY:\?)
		HELP=$((! HELP))
		((HELP)) && SETTINGS=0
		;;
	MOUSE:*) handle_mouse "${EV#MOUSE:}" ;;
	esac
	return 0
}

# --- Non-interactive fallback ----------------------------------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local t id name cat pkg bin desc auth i=0
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'agents: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	detect_installed
	scan_apply <<EOF
$(scan_job)
EOF
	js_open agents
	js_table agents
	for t in "${TOOLS[@]}"; do
		IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
		footprint_kb "$i"
		js_row id "$id" name "$name" tier "$cat" installed? "$((${INSTALLED[$i]:-0} ? 1 : 0))" size_kb# "${FK#-1}" package "$pkg" command "$bin"
		i=$((i + 1))
	done
	js_close
}

print_plain() {
	# No theme here: this path must also work when lib/tui.sh is not reachable.
	local t id name cat pkg bin desc auth ins mark rule sz i=0
	if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
		make_blanks
		rule_to rule 70
	else
		rule=$(printf '%70s' '' | tr ' ' '-')
	fi
	# No UI to keep alive here, so the scan runs in the foreground.
	detect_installed
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "AGENT LAUNCHER" "$TOOLBOX_VERSION"
	printf '  %s\n\n' "install / open CLI coding agents"
	printf '  %-20s %-7s %-14s %6s  %s\n' "AGENT" "TIER" "STATE" "SIZE" "PACKAGE"
	printf '  %s\n' "$rule"
	for t in "${TOOLS[@]}"; do
		IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
		ins=${INSTALLED[$i]:-0}
		if ((ins)); then mark="installed"; else mark="not installed"; fi
		footprint_kb "$i"
		human_kb "$FK"
		sz=${HU#"${HU%%[! ]*}"}
		pkg_split "$pkg"
		printf '  %-20s %-7s %-14s %6s  %s\n' "$name" "$cat" "$mark" "$sz" "$PK_LABEL"
		i=$((i + 1))
	done
	printf '\n  %s\n' "Run ./cli.sh agents in a terminal for the full interactive UI."
	printf '  %s\n\n' "Non-interactive mode: showing status only."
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

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'agents: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'agents: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'agents: ./cli.sh agents --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="AGENT LAUNCHER"
	TUI_NAME="Agent Launcher"
	TUI_DWG="AGT-001"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks

	detect_os # OS_NAME, SHELL_NAME (lib/tui.sh)
	# `node -v` / `npm -v` cost seconds on Windows; scan_job fills them in.
	NODE_VER="…"
	NPM_VER="…"
	SPIN_DRAW=agents_spin_draw # bg_start shows the busy line before forking
	JOB_COLLECT=scan_collect   # Esc cancels the scan through it (job_cancel)

	if [[ -n $START_QUERY ]]; then # opened from `f` in the toolbox
		QUERY=$START_QUERY
		build_list
	fi
	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap 'bg_cleanup; restore_term; exit 130' INT TERM HUP
	printf '\e[2J\e[H'

	# Installed state is known almost at once; sizes and versions follow from
	# the background job while the list is already usable.
	start_scan "" "scanning installed agents…"

	local draw=1
	while :; do
		scan_collect && draw=1
		((draw || FR_DIRTY)) && draw_due
		draw=1
		if bg_busy; then EV_TICK=$TICK_TMO; else EV_TICK=0; fi
		read_ev || break
		if [[ $EV == TICK ]]; then
			if bg_busy; then
				spin_next
				# The frame above the status line did not change; rewrite only
				# that line (agents_spin_draw) and skip the full render.
				agents_spin_draw
				draw=0
			fi
			continue
		fi
		ev_settle
		handle_ev || break
	done

	bg_cleanup
	# Hosted, the screen goes back to the toolbox as it is (no shell flash), and
	# the toolbox takes over at once (its list, or its own goodbye).
	leave_term
	((HOSTED)) || printf '\n  %sBye — happy coding.%s\n\n' "$A" "$R"
	exit "$EXIT_RC"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	--check) # never fall through to the list: its exit 0 would read as "ok"
		printf 'agents: nothing to check here (no --check)\n' >&2
		exit 3
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then
			print_json
			exit $?
		fi
		[[ -n ${_TUI_LIB_LOADED:-} ]] && {
			load_settings
			detect_colors
		}
		print_plain
		exit 0
		;;
	"") ;;
	*)
		printf 'agents: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		[[ -n ${_TUI_LIB_LOADED:-} ]] && {
			load_settings
			detect_colors
		}
		print_plain
		exit 0
	fi
	main
fi
