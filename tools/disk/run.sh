#!/usr/bin/env bash
# ============================================================================
#  DISK MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Where the space went, and getting it back safely.
#  Sheets 01 volumes 02 explore 03 caches 04 large 05 dupes
#         06 held (deleted, still open)  07 rules (old files)
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–7  a sheet
#         Enter  explore a volume · open a folder · clean a cache · view
#         Bksp up  J jump (bookmarks)  B bookmark  O open (the other tool)
#         d delete (trash first)  c clean a cache  x exclude  X show excluded
#         S min size (held: as root)  f filter large files by age and ending
#         + find more  R re-measure  p all fs  I most entries (inodes)
#  Explore (folded in file ops)  i new, link  n rename  e edit  C duplicate
#         y copy  m move  P paste  Space mark  a all  A chmod  z/Z archive/extract
#         . hidden  Y copy path  H sha256  W owner  D compare two folders
#  Rules  Enter preview, then clean   i new  e edit  d delete  t schedule  v log
#         v view  r refresh  / find  ? help  s settings  q quit (toolbox: q b Q)
#  Flags  -l / --list [--json]   --check   --run-rule NAME (scheduler)   -h / --help
#  Env    DISK_ROOT (start folder, ~)  DISK_LARGE (100M)  DISK_DUPE_MIN (1M)
#         DISK_JOBS (du runs, 4)  DISK_TMO (--list: s per du, 20)  DISK_CMP_MAX
#         DISK_HELD_WARN (--check: deleted files holding more than this, 1G)
#         DISK_BOOKMARKS DISK_EXCLUDES DISK_RULES (files)  DISK_STATE (folder)
#  Needs  df, du, find, ls, tar; trash: gio, trash-put, trash or PowerShell
#  Safety never deletes /, ~, mount points, system folders or this toolbox
#  Config settings.conf, excludes.conf, caches.local.conf, bookmarks.conf,
#         rules.conf, state/ here
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Disk Manager needs bash."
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
EXCL_FILE=${DISK_EXCLUDES:-"${SCRIPT_DIR}/excludes.conf"}
LOCAL_CAT="${SCRIPT_DIR}/caches.local.conf"
RULES_FILE=${DISK_RULES:-"${SCRIPT_DIR}/rules.conf"}
DSK_STATE=${DISK_STATE:-"${SCRIPT_DIR}/state"} # sizes over time, what the rules did
REMOVED_LOG="$DSK_STATE/removed.log"           # time|rule|bytes|path
RULE_TAG=cli-toolbox-disk
BOOK_FILE=${DISK_BOOKMARKS:-"${SCRIPT_DIR}/bookmarks.conf"}
TOOLBOX_ROOT="" # physical path of the toolbox (guard_path); no fork either
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -P -- "${SCRIPT_DIR}/../.." 2>/dev/null; then
	TOOLBOX_ROOT=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
else # no way back from here: resolve it in a subshell (one fork)
	TOOLBOX_ROOT=$(CDPATH='' cd -P -- "${SCRIPT_DIR}/../.." 2>/dev/null && pwd -P)
fi

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# ut_clip for Y, the clipboard helper (lib/util.sh, shared with ssh and net).
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
SC_LIB="${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/sched.sh
[[ -r $SC_LIB ]] && . "$SC_LIB"
# prog_step/prog_total count a background job's units for the busy bar
# (lib/tui.sh); cache_job also runs under --list without the library, where
# counting is a no-op (there is no busy bar outside the main UI).
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=7 # 0 volumes  1 explore  2 caches  3 large (or entries)  4 dupes  5 held  6 rules
VIEW=0   # SHEET, or 7 while LARGE shows the folders with the most entries (I)
LG_ENT=0
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0)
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
TUI_NAME="Disk Manager"
SUBTITLE="volumes, folders, caches, cleanup"
SHEET_FULL=(VOLUMES EXPLORE CACHES LARGE DUPES HELD RULES)
SHEET_ABBR=(VOL DIR CAC BIG DUP HLD RUL) # 3 letters: 7 tabs must fit 40 cells
SHEET_COUNTED=(1 1 1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" "
NMARK=0
MARK_ACT="d delete all"
F_MK=()
F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
CNT=("" "" "" "" "" "" "")
LOADED=0
JOB=""   # scan | caches | explore | large | dupes | held | entries | rules | act
JOBQ=" " # queued jobs, run in order when the current one ends
BUSY_MSG=""
ACT_OK=""
PROG_N=0                  # complete lines of the running job's output already applied
PROG_FD=0                 # 1 while fd 9 reads the running job's .part file
PROG_FILE="" PROG_PART="" # the file fd 9 is on, and a half-written last line
RET_JOB=""                # what to rerun after term_close (on_return)
IDLE_EVERY=0

OSK=unix # win | mac | linux | unix (tool-local: --list runs without the library)
case ${OSTYPE:-} in
msys* | cygwin* | win32*) OSK=win ;;
darwin*) OSK=mac ;;
linux*) OSK=linux ;;
esac

case ${DISK_JOBS:-4} in [1-9] | [1-9][0-9]) PAR=${DISK_JOBS:-4} ;; *) PAR=4 ;; esac
SHOW_PSEUDO=0 # p: list pseudo / system filesystems too
BOOK=()        # bookmarked folders
HIDE_DOT=0    # .: leave out names that start with a dot
SHOW_EX=0     # X: show excluded rows (dim) so x can bring them back

# Volumes
V_DEV=() V_MNT=() V_GO=() V_SHOW=() V_KB=() V_USED=() V_FREE=() V_PCT=()
V_FS=() V_OPT=() V_INO=() V_PSEUDO=()
V_DAYS=() V_RATE=() V_QUOTA=() # full in N days at so many % a day (metrics); your quota
MNT_ALL=()                     # every mount point, also those df leaves out
# Explore: the children of X_DIR
X_DIR=""
X_NAME=() X_TYPE=() X_BYTES=() X_MT=() X_LINK=() X_KB=() X_PART=() X_EXCL=()
X_GROW=() X_GSEC=() # change in KB since the size that was remembered, and how long ago
X_ORD=()
X_STATE=none # none | listing | measuring | done | error
X_ERR=""
X_TOTAL=-1
X_WANT="" # select this child once it is listed (after going up)
# Caches (only the entries that exist here)
K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
CP_PATH=() CP_K=() # every existing cache path and its entry
K_TMO=()           # --list: 1 when a du of this cache passed DISK_TMO
CACHE_TMO=0        # seconds per cache du; print_plain sets it from DISK_TMO (0 = no limit)
CACHES_STATE=none  # none | done (measured lazily, on the CACHES sheet)
CACHE_ONLY=""      # measure only this cache entry (after a clean)
CLEAN_ID="" CLEAN_BEFORE=-1
# Large files
G_PATH=() G_BYTES=() G_MT=() G_GONE=()
LG_ROOT="" LG_STATE=none LG_FOUND=0 # none | running | done
# Duplicate groups (paths joined by US)
D_BYTES=() D_N=() D_PATHS=() D_WASTE=() D_GONE=()
DP_ROOT="" DP_STATE=none DP_STAGE=""
US=$'\x1f'
TAB=$'\t'
LG_AGE="" LG_BY="last change" LG_EXT="" # f: the filter of LARGE
# Deleted files that are still open
HO_KB=() HO_BYTES=() HO_BY=() HO_PATH=()
HELD_STATE=none HELD_WHY="" HELD_AS="" # none | running | done; root after S
# Folders with the most entries
EN_N=() EN_PATH=() EN_ROOT="" EN_WANT="" EN_TOTAL=0 EN_STATE=none
# Cleanup rules (rules.conf) and what rules_job says about each
RU_NAME=() RU_DAYS=() RU_PAT=() RU_MAXN=() RU_MAXS=() RU_DIR=() RU_LINE=() RU_BAD=()
RU_SC=() RU_TR=() RU_AGE=() RU_RC=() RU_RN=() RU_RK=() RU_TXT=() RU_WHY=()
RULES_STATE=none RULES_OLD="" RUN_F="" CMP_STOP=""
RL_P=() RL_I=() RL_B=() RL_D=() RL_KB=0 RAGE=()
# The main folders of a home folder: never deleted or cleaned as a whole.
HOME_MAIN=(Desktop Documents Downloads Pictures Music Videos Movies Library AppData OneDrive
	Applications Public .config .local .cache)

# Files: removed (sheet 6 folded into EXPLORE)

EX_LIST=() # excluded paths (excludes.conf)

# --- Small helpers (tool-local: the --list path runs without lib/tui.sh) -------
wcmd() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

LOWER="abcdefghijklmnopqrstuvwxyz"
UPPER="ABCDEFGHIJKLMNOPQRSTUVWXYZ"
upath() { # path -> UP: a Windows path (C:\x) as Git Bash sees it (/c/x); others unchanged
	local p=$1 d i
	UP=$p
	[[ $OSK == win ]] || return 0
	p=${p//\\//}
	if [[ $p == [A-Za-z]:* ]]; then
		d=${p:0:1}
		for ((i = 0; i < 26; i++)); do
			[[ ${UPPER:$i:1} == "$d" ]] && d=${LOWER:$i:1} && break
		done
		p="/$d${p:2}"
	fi
	UP=$p
}

hsize_kb() { # "1.2GB" / "24.0M" / "512kB" / "0B" -> HK (KB), 1 when unreadable
	local s=${1// /} n f u m=0 i=0 fr=0 d=1
	HK=0
	[[ $s =~ ^([0-9]+)(\.([0-9]+))?([KkMGTPkB]*)$ ]] || return 1
	n=${BASH_REMATCH[1]}
	f=${BASH_REMATCH[3]}
	u=${BASH_REMATCH[4]}
	case $u in
	"" | B) m=0 ;;
	[Kk]*) m=1 ;;
	M*) m=1024 ;;
	G*) m=1048576 ;;
	T*) m=1073741824 ;;
	P*) m=1099511627776 ;;
	esac
	if [[ -n $f ]]; then
		f=${f:0:3}
		fr=$((10#$f))
		for ((i = 0; i < ${#f}; i++)); do d=$((d * 10)); done
	fi
	if ((m == 0)); then
		HK=$(((n + 1023) / 1024))
	else
		HK=$((n * m + fr * m / d))
	fi
	return 0
}

hum() { # KB -> HU, e.g. 1.4G (tool-local twin of the lib's kb_human for --list)
	local kb=$1
	if ((kb < 0)); then
		HU="?"
	elif ((kb < 1024)); then
		HU="${kb}K"
	elif ((kb < 1048576)); then
		HU="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	elif ((kb < 1073741824)); then
		HU="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	else
		HU="$((kb / 1073741824)).$(((kb % 1073741824) * 10 / 1073741824))T"
	fi
}

size_arg() { # "100M" / "1G" / "500k" / "250" (MB) -> SA (KB); 1 when invalid
	local s=$1 n u
	SA=0
	[[ $s =~ ^([0-9]+)([kKmMgGtT]?)[bB]?$ ]] || return 1
	n=${BASH_REMATCH[1]}
	u=${BASH_REMATCH[2]}
	case $u in
	k | K) SA=$n ;;
	"" | m | M) SA=$((n * 1024)) ;;
	g | G) SA=$((n * 1048576)) ;;
	t | T) SA=$((n * 1073741824)) ;;
	esac
	((SA > 0))
}

size_arg "${DISK_LARGE:-100M}" || SA=102400
LARGE_KB=$SA
LG_CAP=500 DP_CAP=300 # rows a search keeps; + doubles it and searches again
size_arg "${DISK_DUPE_MIN:-1M}" || SA=1024
DUPE_KB=$SA

home_short() { # path -> HSP (~ for the home folder)
	HSP=$1
	[[ -n ${HOME:-} && ($1 == "$HOME" || $1 == "$HOME"/*) ]] && HSP="~${1#"$HOME"}"
}

mkey() { # path -> MK, the memo variable name of that folder's measured size
	MK="DM_${1//[^A-Za-z0-9]/_}"
}

memo_get() { # path -> MKB (KB) and MPART (1 = some of it was unreadable); 1 when unknown
	local v
	mkey "$1"
	v=${!MK:-}
	[[ -n $v && ${v#*|*|} == "$1" ]] || return 1
	MKB=${v%%|*}
	v=${v#*|}
	MPART=${v%%|*}
	return 0
}

memo_set() { # path kb part
	mkey "$1"
	printf -v "$MK" '%s|%s|%s' "$2" "$3" "$1"
}

memo_drop_up() { # path : forget it and every folder above it (their sizes changed)
	local p=$1
	while [[ -n $p ]]; do
		mkey "$p"
		unset "$MK"
		[[ $p == / || $p != */* ]] && break
		p=${p%/*}
		[[ -z $p ]] && p=/
	done
}

memo_drop_down() { # path : forget it and everything measured below it (R)
	local v
	local val
	for v in $(compgen -v DM_ 2>/dev/null); do
		val=${!v}
		val=${val#*|*|}
		[[ $val == "$1" || $val == "$1"/* ]] && unset "$v"
	done
}

load_excludes() {
	local l
	EX_LIST=()
	[[ -r $EXCL_FILE ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -z $l || $l == \#* ]] && continue
		EX_LIST+=("${l%/}")
	done <"$EXCL_FILE"
}

is_excluded() { # path -> 0 when it (or a folder above it) is excluded
	local e
	for e in ${EX_LIST[@]+"${EX_LIST[@]}"}; do
		[[ $1 == "$e" || $1 == "$e"/* ]] && return 0
	done
	return 1
}

# --- Cache catalog (data-driven) -------------------------------------------------
# id | label | os | kind | paths | clean
#   os     all, unix (linux + mac), linux, mac, win
#   kind   cache (regenerated on demand) · dl (downloaded again when needed)
#          sys (system cache, needs root) · trash · temp · browser · docker · journal
#   paths  ;-separated. ~ = home, @cache = $XDG_CACHE_HOME or ~/.cache,
#          @libc = ~/Library/Caches, @lapp = %LOCALAPPDATA%, @app = %APPDATA%,
#          @temp = %TEMP% / $TMPDIR / /tmp. @docker, @journal and @recycle are
#          measured by their own commands.
#   clean  cmd:<command line> (the tool's own cleaner; contents are removed
#          instead when its binary is missing) · rm (remove the contents of
#          each path) · old:N (entries older than N days) · none
# caches.local.conf (git-ignored) adds lines in the same format.
catalog() { # -> CAT_TXT: the built-in table plus caches.local.conf (no fork)
	IFS= read -r -d '' CAT_TXT <<'EOF' || :
npm|npm cache|all|cache|~/.npm/_cacache;@lapp/npm-cache/_cacache|cmd:npm cache clean --force
yarn|Yarn cache|all|cache|@cache/yarn;@libc/Yarn;@lapp/Yarn/Cache|cmd:yarn cache clean
pnpm|pnpm store|all|cache|~/.local/share/pnpm/store;~/Library/pnpm/store;@lapp/pnpm/store|cmd:pnpm store prune
bun|Bun install cache|all|cache|~/.bun/install/cache|cmd:bun pm cache rm
pip|pip cache|all|cache|@cache/pip;@libc/pip;@lapp/pip/Cache|cmd:pip cache purge
uv|uv cache|all|cache|@cache/uv;@lapp/uv/cache|cmd:uv cache clean
poetry|Poetry cache|all|cache|@cache/pypoetry;@libc/pypoetry;@lapp/pypoetry/Cache|rm
cargo|Cargo registry|all|cache|~/.cargo/registry/cache;~/.cargo/registry/src|rm
gobuild|Go build cache|all|cache|@cache/go-build;@libc/go-build;@lapp/go-build|cmd:go clean -cache
gomod|Go module cache|all|dl|~/go/pkg/mod|cmd:go clean -modcache
gradle|Gradle caches|all|cache|~/.gradle/caches|rm
maven|Maven repository|all|dl|~/.m2/repository|rm
composer|Composer cache|all|cache|@cache/composer;@libc/composer;@lapp/Composer|cmd:composer clear-cache
nuget|NuGet packages|all|dl|~/.nuget/packages|cmd:dotnet nuget locals all --clear
deno|Deno cache|all|cache|@cache/deno;@libc/deno;@lapp/deno|rm
playwright|Playwright browsers|all|dl|@cache/ms-playwright;@libc/ms-playwright;@lapp/ms-playwright|rm
hf|Hugging Face models|all|dl|@cache/huggingface|rm
vscode|VS Code caches|all|cache|~/.config/Code/Cache;~/.config/Code/CachedData;~/Library/Application Support/Code/Cache;~/Library/Application Support/Code/CachedData;@app/Code/Cache;@app/Code/CachedData|rm
chrome|Chrome cache|all|browser|@cache/google-chrome;@libc/Google/Chrome;@lapp/Google/Chrome/User Data/Default/Cache|rm
edge|Edge cache|all|browser|@cache/microsoft-edge;@libc/Microsoft Edge;@lapp/Microsoft/Edge/User Data/Default/Cache|rm
firefox|Firefox cache|all|browser|@cache/mozilla/firefox;@libc/Firefox;@lapp/Mozilla/Firefox/Profiles|rm
thumbs|Thumbnails|linux|cache|@cache/thumbnails|rm
brew|Homebrew downloads|unix|cache|@libc/Homebrew;@cache/Homebrew|cmd:brew cleanup --prune=all
xcode|Xcode DerivedData|mac|cache|~/Library/Developer/Xcode/DerivedData|rm
iosds|iOS DeviceSupport|mac|dl|~/Library/Developer/Xcode/iOS DeviceSupport|rm
android|Android system images|all|dl|~/Library/Android/sdk/system-images;~/Android/Sdk/system-images;@lapp/Android/Sdk/system-images|rm
apt|apt package cache|linux|sys|/var/cache/apt/archives|cmd:apt-get clean
dnf|dnf cache|linux|sys|/var/cache/dnf|cmd:dnf clean all
apk|apk cache|linux|sys|/var/cache/apk|cmd:apk cache clean
pacman|pacman cache|linux|sys|/var/cache/pacman/pkg|cmd:pacman -Sc --noconfirm
journal|systemd journal|linux|journal|@journal|cmd:journalctl --vacuum-time=7d
docker|Docker build cache|all|docker|@docker|cmd:docker builder prune -f
trash|Trash|linux|trash|~/.local/share/Trash|rm
mactrash|Trash|mac|trash|~/.Trash|rm
recycle|Recycle Bin|win|trash|@recycle|cmd:powershell.exe -NoProfile -NonInteractive -Command Clear-RecycleBin -Force -ErrorAction SilentlyContinue
temp|Temp files (older than 7 days)|all|temp|@temp|old:7
EOF
	[[ -r $LOCAL_CAT ]] && CAT_TXT+=$(<"$LOCAL_CAT")
	return 0
}

os_ok() { # catalog os field -> 0 when it applies here
	case $1 in
	all) return 0 ;;
	unix) [[ $OSK != win ]] ;;
	*) [[ $1 == "$OSK" ]] ;;
	esac
}

expand_path() { # catalog path -> EP ("" when the token has no value here)
	local p=$1 v
	EP=""
	case $p in
	"~/"*) p="$HOME/${p#\~/}" ;;
	"@cache/"*) p="${XDG_CACHE_HOME:-$HOME/.cache}/${p#@cache/}" ;;
	"@libc/"*)
		[[ $OSK == mac ]] || return 0
		p="$HOME/Library/Caches/${p#@libc/}"
		;;
	"@lapp/"*)
		v=${LOCALAPPDATA:-}
		[[ $OSK == win && -n $v ]] || return 0
		upath "$v"
		p="$UP/${p#@lapp/}"
		;;
	"@app/"*)
		v=${APPDATA:-}
		[[ $OSK == win && -n $v ]] || return 0
		upath "$v"
		p="$UP/${p#@app/}"
		;;
	@temp)
		if [[ $OSK == win ]]; then
			v=${TEMP:-${TMP:-}}
			[[ -n $v ]] || return 0
			upath "$v"
			p=$UP
		else
			p=${TMPDIR:-/tmp}
			p=${p%/}
		fi
		;;
	@*) EP=$p && return 0 ;;
	esac
	EP=$p
}

load_catalog() { # -> K_* and CP_* for the entries that exist on this host
	local id label os kind paths clean p rest got CAT_TXT=""
	K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
	CP_PATH=() CP_K=()
	CACHES_STATE=none
	catalog
	while IFS='|' read -r id label os kind paths clean; do
		id=${id%$'\r'}
		clean=${clean%$'\r'}
		[[ -z $id || $id == \#* || -z $paths ]] && continue
		os_ok "$os" || continue
		got=""
		rest=$paths
		while [[ -n $rest ]]; do
			p=${rest%%;*}
			if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
			expand_path "$p"
			[[ -n $EP ]] || continue
			case $EP in
			@docker) command -v docker >/dev/null 2>&1 || continue ;;
			@journal) command -v journalctl >/dev/null 2>&1 || continue ;;
			@recycle) [[ $OSK == win ]] && command -v powershell.exe >/dev/null 2>&1 || continue ;;
			*) [[ -d $EP && ! -L $EP ]] || continue ;;
			esac
			case ";$got;" in *";$EP;"*) continue ;; esac
			got+="${got:+;}$EP"
			CP_PATH+=("$EP")
			CP_K+=("${#K_ID[@]}")
		done
		[[ -n $got ]] || continue
		K_ID+=("$id")
		K_LABEL+=("$label")
		K_KIND+=("$kind")
		K_CLEAN+=("$clean")
		K_PATHS+=("$got")
		K_KB+=("")
		K_PKB+=("")
		K_NOTE+=("")
	done <<<"$CAT_TXT"
}

# --- Background jobs ----------------------------------------------------------------
# All output is |-separated lines; a path is always the last field, so a | in
# a file name survives (`read` gives the rest of the line to the last name).

watch_run() { # seconds outfile cmd... : run cmd with a watchdog (macOS has no timeout)
	local t=$1 out=$2 pid t0=$SECONDS
	shift 2
	"$@" >"$out" 2>/dev/null &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		((SECONDS - t0 >= t)) && { # by the clock: a fork can take a second itself
			kill "$pid" 2>/dev/null
			break
		}
		sleep 1
	done
	wait "$pid" 2>/dev/null
}

DF_RE='^(.*[^ ]) +([0-9]+) +([0-9]+) +([0-9]+) +([0-9]+)% +(/.*)$'

scan_job() { # volumes: df, mount and inodes. Fast; caches are measured by cache_job.
	local line
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ $line =~ $DF_RE ]] || continue
		printf 'V|%s|%s|%s|%s|%s|%s\n' "${BASH_REMATCH[1]//|/!}" "${BASH_REMATCH[2]}" \
			"${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}" "${BASH_REMATCH[5]}" "${BASH_REMATCH[6]}"
	done <<EOF
$(LC_ALL=C df -kP 2>/dev/null)
EOF
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line =~ ^(.*)\ on\ (/.*)\ type\ ([^ ]+)\ \((.*)\)$ ]]; then
			printf 'M|%s|%s|%s\n' "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]//|/!}" "${BASH_REMATCH[2]}"
		elif [[ $line =~ ^(.*)\ on\ (/.*)\ \(([^,]+),?\ ?(.*)\)$ ]]; then
			printf 'M|%s|%s|%s\n' "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]//|/!}" "${BASH_REMATCH[2]}"
		fi
	done <<EOF
$(LC_ALL=C mount 2>/dev/null)
EOF
	if [[ $OSK == linux ]]; then
		while IFS= read -r line; do
			[[ $line =~ $DF_RE ]] || continue
			printf 'I|%s|%s\n' "${BASH_REMATCH[5]}" "${BASH_REMATCH[6]}"
		done <<EOF
$(LC_ALL=C df -iP 2>/dev/null)
EOF
	fi
	scan_forecast
	scan_quota
	printf 'Q|volumes\n'
	return 0
}

scan_forecast() { # W|days|percent per day|mount : what the metrics tool worked out from its records
	local f=${DISK_FORECAST:-"$SCRIPT_DIR/../metrics/state/forecast"} m r d t _
	[[ -r $f && -n $(find "$f" -mmin -180 2>/dev/null) ]] || return 0 # the recorder stopped
	while IFS=$'\t' read -r m _ r d t _; do
		# A line that fits badly is a guess, as in metrics and health.
		[[ $d =~ ^[0-9]+$ && $t =~ ^[0-9]+$ ]] && ((t >= 50)) && printf 'W|%s|%s|%s\n' "$d" "$r" "$m"
	done <"$f"
}

QUOTA_RE='(^|,)(usrquota|uquota|usrjquota=[^,]*|quota|grpquota|gquota|prjquota|pquota|with quotas)(,|$)'

scan_quota() { # asks only where a volume has quotas switched on
	command -v quota >/dev/null 2>&1 || return 0
	LC_ALL=C mount 2>/dev/null | sed 's/^.*(\(.*\))$/\1/; s/, /,/g' | grep -E "$QUOTA_RE" >/dev/null || return 0
	watch_run 5 "${BG_OUT:-${TMPDIR:-/tmp}/disk-q.$$}.q" env LC_ALL=C quota
	quota_rows <"${BG_OUT:-${TMPDIR:-/tmp}/disk-q.$$}.q"
	rm -f -- "${BG_OUT:-${TMPDIR:-/tmp}/disk-q.$$}.q"
}

quota_rows() { # stdin: `quota` -> U|used KB|limit KB|device or mount point
	local a b c d held=""
	while read -r a b c d _; do
		[[ $a == Filesystem ]] && continue
		if [[ -n $held && $a =~ ^[0-9]+\*?$ ]]; then # a long name has the numbers on the next line
			d=$c c=$b b=$a a=$held
		fi
		held=""
		[[ $a == /* || $a == *:/* ]] || continue
		if [[ -z $b ]]; then
			held=$a
			continue
		fi
		[[ ${b%\*} =~ ^[0-9]+$ && $c =~ ^[0-9]+$ && $d =~ ^[0-9]+$ ]] || continue
		((d)) || d=$c # only a soft limit
		((d)) && printf 'U|%s|%s|%s\n' "${b%\*}" "$d" "$a"
	done
	return 0
}

cache_job() { # [id] : the size of every cache (or of one entry), one du per path,
	# PAR at a time; each path prints P|cp-index|kb when it finishes, so the
	# sheet fills in live.
	local i p line kb v run=0 only=${1:-} total=0
	local tmp="${BG_OUT:-${TMPDIR:-/tmp}/disk-c.$$}"
	for ((i = 0; i < ${#CP_PATH[@]}; i++)); do
		[[ -n $only && ${K_ID[${CP_K[$i]}]} != "$only" ]] && continue
		total=$((total + 1))
	done
	prog_total "$total"
	for ((i = 0; i < ${#CP_PATH[@]}; i++)); do
		[[ -n $only ]] && [[ ${K_ID[${CP_K[$i]}]} != "$only" ]] && continue
		p=${CP_PATH[$i]}
		case $p in
		@docker)
			v=""
			watch_run 12 "$tmp.dk" wcmd docker system df --format '{{.Type}}|{{.Size}}|{{.Reclaimable}}'
			while IFS='|' read -r line p kb; do
				[[ $line == "Build Cache" ]] || continue
				kb=${kb%% *}
				hsize_kb "$kb" && v=$HK
			done <"$tmp.dk"
			rm -f -- "$tmp.dk"
			printf 'P|%s|%s\n' "$i" "${v:--1}"
			prog_step
			;;
		@journal)
			v=$(journalctl --disk-usage 2>/dev/null)
			kb=-1
			if [[ $v =~ take\ up\ ([0-9.]+[KMGTB]?) ]]; then
				hsize_kb "${BASH_REMATCH[1]}" && kb=$HK
			fi
			printf 'P|%s|%s\n' "$i" "$kb"
			prog_step
			;;
		@recycle)
			printf 'P|%s|-1\n' "$i"
			prog_step
			;;
		*)
			(
				if ((CACHE_TMO > 0)); then # --list: a huge cache must not hold the table
					watch_run "$CACHE_TMO" "$tmp.du$i" du -sk -- "$p"
					kb=$?
					line=""
					IFS= read -r line <"$tmp.du$i"
					rm -f -- "$tmp.du$i"
					((kb == 143)) && line=-2 # killed by the watchdog: P|i|-2
				else
					line=$(du -sk -- "$p" 2>/dev/null)
				fi
				kb=${line%%[[:space:]]*}
				[[ $kb =~ ^-?[0-9]+$ ]] || kb=0
				printf 'P|%s|%s\n' "$i" "$kb"
				prog_step
			) &
			run=$((run + 1))
			if ((run >= PAR)); then
				wait
				run=0
			fi
			;;
		esac
	done
	wait
	return 0
}

# --- Reading `ls -l` output (EXPLORE, FILES, LARGE and DUPES) --------------------
# GNU and BSD ls print a name as it is when their output is not a terminal, so
# a line break inside a name continues the entry on the next line: ls_read
# joins such a line back. Busybox ls prints control characters, and under
# LC_ALL=C every non-ASCII byte, as "?": a name holding "?" is matched back to
# the real one on disk (ls_real; by inode when several names look alike).
# Records written by the jobs escape line breaks (nm_enc), the UI undoes it
# (nm_dec), and names are drawn with control characters shown as "?" (vis_name).
LS_RE='^ *([0-9]+) +([^ ]+) +[0-9]+ +([^ ]+) +([^ ]+) +([0-9]+),?( +[0-9]+)? +([A-Za-z]+ +[0-9]+ +[0-9:]+) (.*)$'

ls_read() { # base callback : ls -l lines on stdin, the callback once per entry (LE_*); base "" = paths
	local _rl _rh=0
	while IFS= read -r _rl; do
		[[ $OSK == win ]] && _rl=${_rl%$'\r'}
		if [[ $_rl =~ $LS_RE ]]; then
			((_rh)) && ls_entry "$1" "$2"
			_rh=1
			LE_INO=${BASH_REMATCH[1]}
			LE_MODE=${BASH_REMATCH[2]}
			LE_UID=${BASH_REMATCH[3]}
			LE_GID=${BASH_REMATCH[4]}
			LE_SIZE=${BASH_REMATCH[5]}
			LE_DATE=${BASH_REMATCH[7]}
			LE_NAME=${BASH_REMATCH[8]}
		elif ((_rh)); then
			LE_NAME+=$'\n'$_rl # the rest of a name that holds a line break
		fi
	done
	((_rh)) && ls_entry "$1" "$2"
	return 0
}

ls_entry() {                               # base callback : finish the entry ls_read holds -> LE_TYPE LE_NAME LE_LINK
	local _en=$LE_NAME _ep _et=${LE_MODE:0:1} # _names: the callback sees these (dynamic scope)
	LE_LINK=""
	if [[ $_et == l && $_en == *" -> "* ]]; then
		LE_LINK=${_en#* -> }
		_en=${_en%% -> *}
	fi
	[[ $_en == . || $_en == .. || -z $_en ]] && return 0
	if [[ $_en == *\?* ]]; then
		if [[ -n $1 ]]; then _ep="${1%/}/$_en"; else _ep=$_en; fi
		ls_real "$_ep" "$LE_INO"
		if [[ -n $1 ]]; then _en=${LN##*/}; else _en=$LN; fi
	fi
	case $_et in -) _et=f ;; d | l) ;; *) _et=o ;; esac
	LE_TYPE=$_et
	LE_NAME=$_en
	"$2"
}

ls_real() { # path inode -> LN, the path on disk ls printed with "?" for some bytes
	local p=$1 pat="" i c ino dg=0 ng=0 nf=0 IFS=
	local LC_ALL=C # busybox masks bytes, so match bytes
	local -a m=()
	LN=$p
	for ((i = 0; i < ${#p}; i++)); do
		c=${p:i:1}
		case $c in
		'?') pat+='?' ;;
		/) pat+=/ ;;
		*) pat+="\\$c" ;;
		esac
	done
	shopt -q dotglob && dg=1
	shopt -q nullglob && ng=1
	[[ $- == *f* ]] && nf=1
	shopt -s dotglob nullglob
	set +f
	# shellcheck disable=SC2206
	m=($pat)
	((dg)) || shopt -u dotglob
	((ng)) || shopt -u nullglob
	((nf)) && set -f
	if ((${#m[@]} == 1)); then
		LN=${m[0]}
		return 0
	fi
	for c in ${m[@]+"${m[@]}"}; do # several look alike: the inode decides (rare)
		ino=$(ls -di -- "$c" 2>/dev/null)
		ino=${ino#"${ino%%[! ]*}"}
		if [[ ${ino%% *} == "$2" ]]; then
			LN=$c
			return 0
		fi
	done
	return 0
}

nm_enc() { # text -> NE, with \ and line breaks escaped (one record per line)
	NE=$1
	[[ $NE == *[\\$'\n\r']* ]] || return 0
	NE=${NE//\\/\\\\}
	NE=${NE//$'\n'/\\n}
	NE=${NE//$'\r'/\\r}
}

nm_dec() { # text -> ND, nm_enc undone
	local t=$1 i c o=""
	ND=$t
	[[ $t == *\\* ]] || return 0
	for ((i = 0; i < ${#t}; i++)); do
		c=${t:i:1}
		if [[ $c == \\ ]]; then
			i=$((i + 1))
			case ${t:i:1} in n) o+=$'\n' ;; r) o+=$'\r' ;; *) o+=${t:i:1} ;; esac
		else
			o+=$c
		fi
	done
	ND=$o
}

vis_name() { # text -> VN, control characters shown as "?" (a line break must not reach the screen)
	VN=${1//[[:cntrl:]]/?}
}

x_entry() { # ls_read callback of explore_job (uses its n, dn, di, zf)
	local e
	nm_enc "$LE_NAME"
	e=$NE
	nm_enc "$LE_LINK"
	printf 'E|%s|%s|%s|%s|%s\n' "$LE_TYPE" "$LE_SIZE" "$LE_DATE" "${NE//|/!}" "$e"
	if [[ $LE_TYPE == d ]]; then
		dn+=("$LE_NAME")
		di+=("$n")
	else
		printf '%s|%s\n' "$(((LE_SIZE + 1023) / 1024))" "$n" >>"$zf"
	fi
	n=$((n + 1))
}

explore_job() { # dir : list it, then measure every child folder (PAR at a time)
	local dir=$1 line n=0 zf i run=0 kb rc
	local -a dn=() di=()
	zf="${BG_OUT:-${TMPDIR:-/tmp}/disk-x.$$}.z"
	: >"$zf"
	[[ -d $dir && -r $dir ]] || {
		printf 'X|cannot read this folder\n'
		return 0
	}
	ls_read "$dir" x_entry <<EOF
$(LC_ALL=C ls -lniA -- "$dir" 2>/dev/null)
EOF
	printf 'N|%s\n' "${#dn[@]}"
	prog_total "${#dn[@]}"
	local p
	for ((i = 0; i < ${#dn[@]}; i++)); do
		p="${dir%/}/${dn[$i]}"
		if is_excluded "$p"; then
			printf 'Z|%s|-2|0\n' "${di[$i]}"
			printf '%s|%s\n' -1 "${di[$i]}" >>"$zf"
			prog_step
			continue
		fi
		if memo_get "$p"; then
			printf 'Z|%s|%s|%s\n' "${di[$i]}" "$MKB" "$MPART"
			printf '%s|%s\n' "$MKB" "${di[$i]}" >>"$zf"
			nm_enc "$p"
			((MPART)) || printf '%s\t%s\t%s\n' "${di[$i]}" "$MKB" "$NE" >>"$zf.g"
			prog_step
			continue
		fi
		(
			line=$(du -skx -- "$p" 2>/dev/null)
			rc=$?
			kb=${line%%[[:space:]]*}
			[[ $kb =~ ^[0-9]+$ ]] || kb=0
			((rc)) && rc=1
			printf 'Z|%s|%s|%s\n' "${di[$i]}" "$kb" "$rc"
			nm_enc "$p"
			((rc)) || printf '%s 1\t%s\t%s\n' "${di[$i]}" "$kb" "$NE" >>"$zf.g"
			printf '%s|%s\n' "$kb" "${di[$i]}" >>"$zf"
			prog_step
		) &
		run=$((run + 1))
		if ((run >= PAR)); then
			wait
			run=0
		fi
	done
	wait
	# The order by size comes from sort here, never from a bash sort in the UI.
	line=""
	while IFS='|' read -r kb i; do line+="$i "; done <<EOF
$(sort -t'|' -k1,1nr -- "$zf" 2>/dev/null)
EOF
	[[ -s $zf.g ]] && sizes_job "$zf.g"
	rm -f -- "$zf" "$zf.g"
	printf 'O|%s\n' "$line"
	return 0
}

winpath() { # path -> WP, as Windows writes it (/c/x -> c:\x); "" when unknown
	if [[ $1 =~ ^/([A-Za-z])(/.*)?$ ]]; then
		WP="${BASH_REMATCH[1]}:${BASH_REMATCH[2]:-/}"
		WP=${WP//\//\\}
		return 0
	fi
	WP=$(cygpath -w -- "$1" 2>/dev/null) || WP=""
}

win_attrib() { # dir : names in it marked hidden or system (Windows): N|name or P|pattern
	local line a rest n pat i c star=0
	local LC_ALL=C
	winpath "$1"
	[[ -n $WP ]] || return 0
	local bs='\' arg
	arg="${WP%"$bs"}$bs*" # c:\x\*  (built here: a heredoc would eat the backslashes)
	# attrib writes names in the ANSI code page, not UTF-8: a name with other
	# than ASCII becomes a pattern, each run of such bytes a "*" (P| lines).
	while IFS= read -r line; do
		line=${line%$'\r'}
		rest=${line#*:"$bs"}
		[[ $rest == "$line" ]] && continue
		a=${line%%:"$bs"*}
		a=${a%?} # the drive letter
		[[ $a == *[HS]* ]] || continue
		n=${rest##*"$bs"}
		if [[ $n != *[!\ -~]* ]]; then
			printf 'N|%s\n' "$n"
			continue
		fi
		pat=""
		star=0
		for ((i = 0; i < ${#n}; i++)); do
			c=${n:i:1}
			if [[ $c == [\ -~] ]]; then
				pat+="$bs$c"
				star=0
			elif ((! star)); then
				pat+='*'
				star=1
			fi
		done
		printf 'P|%s\n' "$pat"
	done <<EOF
$(wcmd attrib /d "$arg" 2>/dev/null)
EOF
}

prune_args() { # -> PA: find arguments that skip excluded folders
	local e
	PA=()
	((${#EX_LIST[@]})) || return 0
	PA=("(")
	for e in "${EX_LIST[@]}"; do
		if [[ $e == *[\\\[\*\?]* ]]; then # -path takes a pattern, this is a name
			e=${e//\\/\\\\} e=${e//\[/\\[} e=${e//\*/\\*} e=${e//\?/\\?}
		fi
		((${#PA[@]} > 1)) && PA+=(-o)
		PA+=(-path "$e")
	done
	PA+=(")" -prune -o)
}

large_entry() { # ls_read callback of large_job (uses its tmp)
	nm_enc "$LE_NAME"
	printf 'H\n'
	printf '%s|%s|%s\n' "$LE_SIZE" "$LE_DATE" "$NE" >>"$tmp"
}

dupes_entry() { # ls_read callback of dupes_job
	nm_enc "$LE_NAME"
	printf '%s|%s|%s\n' "$LE_SIZE" "$LE_INO" "$NE"
}

large_job() { # root minkb : files over the threshold, biggest first (the top LG_CAP)
	local root=$1 min=$2 line tmp b e f=-lnid
	local -a la=()
	if [[ -n $LG_AGE ]]; then # minutes: BSD and GNU round days differently
		b=-mmin
		[[ $LG_BY == "last read" ]] && b=-amin f=-lnidu
		la+=("$b" +"$((LG_AGE * 1440))")
	fi
	if [[ -n $LG_EXT ]]; then
		la+=("(")
		e="$LG_EXT,"
		while [[ -n $e ]]; do
			la+=(-iname "*.${e%%,*}")
			e=${e#*,}
			[[ -n $e ]] && la+=(-o)
		done
		la+=(")")
	fi
	tmp="${BG_OUT:-${TMPDIR:-/tmp}/disk-l.$$}.l"
	: >"$tmp"
	prune_args
	ls_read "" large_entry < <(LC_ALL=C find "$root" -xdev ${PA[@]+"${PA[@]}"} -type f -size +"${min}k" ${la[@]+"${la[@]}"} -exec ls "$f" -- {} + 2>/dev/null)
	while IFS= read -r line; do
		printf 'F|%s\n' "$line"
	done <<EOF
$(sort -t'|' -k1,1nr -- "$tmp" 2>/dev/null | head -n "$LG_CAP")
EOF
	rm -f -- "$tmp"
	return 0
}

dupes_job() { # root minkb : same size, then same cksum; hard links are not waste
	local root=$1 min=$2 line tmp ino b p prev="" cnt=0 crc sz k pk="" grp=""
	local -a batch=()
	tmp="${BG_OUT:-${TMPDIR:-/tmp}/disk-d.$$}.d"
	prune_args
	printf 'S|listing files\n'
	ls_read "" dupes_entry < <(LC_ALL=C find "$root" -xdev ${PA[@]+"${PA[@]}"} -type f -size +"${min}k" -exec ls -lnid -- {} + 2>/dev/null) >"$tmp.a"
	# Keep only sizes seen more than once, one path per inode (hard links).
	sort -t'|' -k1,1n -k2,2n -- "$tmp.a" >"$tmp.b" 2>/dev/null
	: >"$tmp.c"
	local -a gl=()
	flush_size() {
		local x
		((${#gl[@]} > 1)) || return 0
		for x in "${gl[@]}"; do printf '%s\n' "$x" >>"$tmp.c"; done
	}
	local lastino=""
	while IFS='|' read -r b ino p; do
		if [[ $b != "$prev" ]]; then
			flush_size
			gl=()
			prev=$b
			lastino=""
		fi
		[[ $ino == "$lastino" ]] && continue
		lastino=$ino
		gl+=("$p")
	done <"$tmp.b"
	flush_size
	cnt=0
	while IFS= read -r p; do cnt=$((cnt + 1)); done <"$tmp.c"
	printf 'S|comparing %s files\n' "$cnt"
	prog_total "$cnt"
	# cksum in batches: "crc size path"
	: >"$tmp.k"
	batch=()
	# "crc size path" lines, paths escaped like the rest (nm_enc). A path that
	# holds a line break is summed on its own (its cksum line would break).
	dupe_sums() {
		local l
		((${#batch[@]})) || return 0
		while IFS= read -r l; do
			nm_enc "${l#* * }"
			printf '%s%s\n' "${l%"${l#* * }"}" "$NE"
			prog_step
		done < <(cksum -- "${batch[@]}" 2>/dev/null) >>"$tmp.k"
		batch=()
	}
	while IFS= read -r p; do
		nm_dec "$p"
		if [[ $ND == *$'\n'* ]]; then
			line=$(cksum <"$ND" 2>/dev/null) && printf '%s %s\n' "$line" "$p" >>"$tmp.k"
			prog_step
			continue
		fi
		batch+=("$ND")
		if ((${#batch[@]} >= 100)); then
			dupe_sums
			printf 'H\n'
		fi
	done <"$tmp.c"
	dupe_sums
	while IFS= read -r line; do
		crc=${line%% *}
		line=${line#* }
		sz=${line%% *}
		p=${line#* }
		printf '%s:%s|%s\n' "$sz" "$crc" "$p"
	done <"$tmp.k" | sort -t'|' -k1,1 >"$tmp.s" 2>/dev/null
	: >"$tmp.g"
	cnt=0
	emit_grp() {
		((cnt > 1)) || return 0
		sz=${pk%%:*}
		printf '%s|%s|%s|%s\n' "$((((sz + 1023) / 1024) * (cnt - 1)))" "$sz" "$cnt" "$grp" >>"$tmp.g"
	}
	while IFS='|' read -r k p; do
		if [[ $k != "$pk" ]]; then
			emit_grp
			pk=$k
			cnt=0
			grp=""
		fi
		cnt=$((cnt + 1))
		grp+="${grp:+$US}$p"
	done <"$tmp.s"
	emit_grp
	while IFS= read -r line; do
		printf 'D|%s\n' "$line"
	done <<EOF
$(sort -t'|' -k1,1nr -- "$tmp.g" 2>/dev/null | head -n "$DP_CAP")
EOF
	rm -f -- "$tmp.a" "$tmp.b" "$tmp.c" "$tmp.k" "$tmp.s" "$tmp.g"
	return 0
}

# --- Sizes over time (EXPLORE "CHANGE") ------------------------------------------
# state/sizes.tsv: epoch, KB, path (nm_enc), tab-separated; up to 10 records per
# folder, 6 hours apart. Volumes over time belong to the metrics tool.
GROW_AWK='
BEGIN { FS = "\t"; OFS = "\t" }
{ p = $0; sub(/^[^\t]*\t[^\t]*\t/, "", p) }
FILENAME == hist {
	if ($1 !~ /^[0-9]+$/ || $2 !~ /^[0-9]+$/ || p == "" || now - $1 > 34560000 || $1 > now) next
	k = ++n[p]; T[p, k] = $1; K[p, k] = $2; if (k == 1) O[++c] = p
	next
}
{ # index KB, or "index fresh" and KB for a size that was measured just now
	split($1, a, " "); b = 0
	for (i = n[p]; i > 0; i--) if (now - T[p, i] >= 21600) { b = i; break }
	if (!b && n[p] && now - T[p, 1] >= 60) b = 1
	if (b) print "G|" a[1] "|" ($2 - K[p, b]) "|" (now - T[p, b])
	if (a[2] && (!n[p] || now - T[p, n[p]] >= 21600)) {
		k = ++n[p]; T[p, k] = now; K[p, k] = $2; new = 1; if (k == 1) O[++c] = p
	}
}
END {
	if (!new) exit
	for (j = 1; j <= c; j++) {
		p = O[j]
		for (i = n[p] > 10 ? n[p] - 9 : 1; i <= n[p]; i++) print T[p, i], K[p, i], p > out
	}
}'

rule_state_dir() { # the folder for what the rules remember
	[[ -z $GATE ]] || return 1
	[[ -d $DSK_STATE ]] || (umask 077 && mkdir -p -- "$DSK_STATE") 2>/dev/null
}

sizes_job() { # measured-file : G|index|change KB|seconds, and the new sizes remembered
	local h="$DSK_STATE/sizes.tsv" now=${EPOCHSECONDS:-}
	[[ -d $DSK_STATE ]] || (umask 077 && mkdir -p -- "$DSK_STATE") 2>/dev/null || return 0
	[[ -n $now ]] || now=$(date +%s)
	[[ -e $h ]] || (umask 077 && : >"$h") 2>/dev/null || return 0
	LC_ALL=C awk -v now="$now" -v hist="$h" -v out="$h.$$" "$GROW_AWK" "$h" "$1" 2>/dev/null
	[[ -s $h.$$ ]] || return 0
	# The newest 20000 records are enough for every folder somebody looks at.
	(umask 077 && LC_ALL=C sort -t "$TAB" -k1,1nr -- "$h.$$" | head -n 20000 | LC_ALL=C sort -t "$TAB" -k1,1n >"$h.$$.s") 2>/dev/null &&
		[[ -s $h.$$.s ]] && mv -f -- "$h.$$.s" "$h"
	rm -f -- "$h.$$" "$h.$$.s"
}

# --- Deleted files that are still open (HELD) ------------------------------------
# A file without a name keeps its space until the last process closes it. Both
# sources print the same lines for held_rows:
#   F|pid|device:inode|KB|bytes|path     P|pid|command     U|pid|user     C|pid|service or docker:ID
# The Linux part is one sh script, so that S can run all of it through sudo.
HELD_SH='LC_ALL=C; export LC_ALL
L=$(ls -l /proc/[0-9]*/fd 2>/dev/null | awk '\''
/^\/proc\/[0-9]+\/fd:$/ { p = substr($0, 1, length($0) - 1); next }
/ -> \/.* \(deleted\)$/ {
	i = index($0, " -> "); t = substr($0, i + 4); n = split(substr($0, 1, i - 1), f, " ")
	if (t !~ /^\/(memfd:|SYSV|dev\/|anon_hugepage|\[aio\])/) print p "/" f[n] "|" substr(t, 1, length(t) - 10)
}'\'')
[ -n "$L" ] || exit 0
printf "%s\n" "$L" | sed "s/^/N|/"
printf "%s\n" "$L" | cut -d "|" -f 1 | xargs stat -L -c "S|%n|%d:%i|%b|%B|%s|%F" 2>/dev/null
for p in $(printf "%s\n" "$L" | cut -d / -f 3 | sort -u); do
	c=""; read -r c <"/proc/$p/comm" && printf "P|%s|%s\n" "$p" "$c"
	sed -n "s/^[0-9]*:[^:]*:/G|$p|/p" "/proc/$p/cgroup"
	stat -c "U|$p|%U" "/proc/$p"
done 2>/dev/null'

HELD_LINUX_AWK='
{ t = $1 }
t == "N" { p = $0; sub(/^N\|[^|]*\|/, "", p); path[$2] = p }
t == "S" && $NF ~ /^regular/ && $6 > 0 { split($2, a, "/"); printf "F|%s|%s|%.0f|%.0f|%s\n", a[3], $3, int(($4 * $5 + 1023) / 1024), $6, path[$2] }
t == "P" || t == "U" { print }
t == "G" {
	g = $0; sub(/^G\|[^|]*\|/, "", g); u = ""
	if (match(g, /docker[-\/][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]/)) u = "docker:" substr(g, RSTART + 7, 12)
	else { n = split(g, a, "/"); for (i = 1; i <= n; i++) if (a[i] ~ /\.service$/ && a[i] !~ /^user@/) u = a[i] }
	if (u != "" && !($2 in done)) { done[$2] = 1; print "C|" $2 "|" u }
}'

# lsof -F: p, c and L per process, then f, t, D, s, i, n per file.
HELD_LSOF_AWK='
function flush() {
	if (ino != "" && ty ~ /REG$/ && sz > 0 && nm !~ /^\/(dev\/|memfd:|SYSV)/) printf "F|%s|%s:%s|%.0f|%.0f|%s\n", pid, dv, ino, int((sz + 1023) / 1024), sz, nm
	ino = ty = nm = dv = ""; sz = 0
}
{ k = substr($0, 1, 1); v = substr($0, 2) }
k == "p" { flush(); pid = v }
k == "c" { print "P|" pid "|" v }
k == "L" { print "U|" pid "|" v }
k == "f" { flush() }
k == "t" { ty = v }
k == "D" { dv = v }
k == "s" { sz = v + 0 }
k == "i" { ino = v }
k == "n" { nm = v; sub(/ \(deleted\)$/, "", nm) }
END { flush() }'

# One row per file: H|KB|bytes|holders|path, the largest first. A holder is
# "pid command user service", US between two of them.
HELD_ROWS_AWK='
{ v = $0; sub(/^[^|]*\|[^|]*\|/, "", v) }
$1 == "P" { gsub(/[ |]/, "_", v); c[$2] = v }
$1 == "U" { gsub(/[ |]/, "_", v); u[$2] = v }
$1 == "C" { gsub(/[ |]/, "_", v); s[$2] = v }
$1 == "F" {
	if (!($3 in kb)) { o[++n] = $3; kb[$3] = $4; by[$3] = $5; p = $0; for (i = 0; i < 5; i++) sub(/^[^|]*\|/, "", p); path[$3] = p }
	if (!(($3, $2) in h)) { h[$3, $2] = 1; who[$3] = who[$3] " " $2 }
}
END {
	for (i = 1; i <= n; i++) {
		k = o[i]; m = split(who[k], a, " "); t = ""
		for (j = 1; j <= m; j++) t = t (j > 1 ? "\037" : "") a[j] " " (c[a[j]] == "" ? "?" : c[a[j]]) " " (u[a[j]] == "" ? "-" : u[a[j]]) " " (s[a[j]] == "" ? "-" : s[a[j]])
		print "H|" kb[k] "|" by[k] "|" t "|" path[k]
	}
}'

held_rows() { LC_ALL=C awk -F'|' "$HELD_ROWS_AWK" | LC_ALL=C sort -t'|' -k2,2nr | head -n 500; }

held_job() { # [root] : H| rows, or X|why there are none to see
	local -a pre=()
	[[ ${1:-} == root ]] && pre=(sudo -n)
	case $OSK in
	linux) ${pre[@]+"${pre[@]}"} sh -c "$HELD_SH" 2>/dev/null | LC_ALL=C awk -F'|' "$HELD_LINUX_AWK" | held_rows ;;
	win) printf 'X|Windows does not delete a file while a program has it open\n' ;;
	*)
		if ! command -v lsof >/dev/null 2>&1; then
			printf 'X|this needs lsof, which is not installed\n'
			return 0
		fi
		${pre[@]+"${pre[@]}"} lsof -nP +L1 -F pcLftDsin 2>/dev/null | LC_ALL=C awk "$HELD_LSOF_AWK" | held_rows
		;;
	esac
	return 0
}

# --- Folders with the most entries (ENTRIES) -------------------------------------
# Every file, folder and link takes an inode; a volume can run out of them with
# space left. Lines are counted per parent folder, on one file system only.
ENT_AWK='
index($0, root) != 1 { next } # the rest of a name with a line break
{
	p = $0
	if (!sub(/\/[^\/]*$/, "", p)) next
	if (p == "") p = "/"
	c[p]++
	if (++t % 20000 == 0) { print "S|" t; fflush() }
}
END { print "T|" t + 0; for (p in c) print "N|" c[p] "|" p | "LC_ALL=C sort -t\"|\" -k2,2nr | head -n 200" }'

entries_job() { # folder : S| progress, then T|total and N|entries|folder, the most first
	local root=$1
	prune_args
	# No -print after -prune: an excluded folder is left out with all it holds.
	LC_ALL=C find "$root" -xdev ${PA[@]+"${PA[@]}"} -print 2>/dev/null |
		LC_ALL=C awk -v root="${root%/}/" "$ENT_AWK"
	return 0
}

# --- Cleanup rules ---------------------------------------------------------------
# rules.conf: name|days|pattern|files|size|folder, one rule per line. A rule
# removes regular files below the folder whose name matches the pattern and that
# were not touched for that many days. More files or more bytes than the limits:
# nothing is removed. Nobody watches a scheduled run, so it only follows a rule
# whose line stands word for word in state/NAME.ok, written after a preview.
# Never entered: another file system, a link, and these folders:
RULE_KEEP=(.ssh .gnupg .git .svn .hg)

load_rules() { # -> RU_*, RULES_OLD (the file as it was read)
	local l n d p f s dir i j LC_ALL=C
	RU_NAME=() RU_DAYS=() RU_PAT=() RU_MAXN=() RU_MAXS=() RU_DIR=() RU_LINE=() RU_BAD=()
	RULES_OLD=""
	[[ -r $RULES_FILE ]] || return 0
	RULES_OLD=$(<"$RULES_FILE")
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -z $l || $l == \#* ]] && continue
		IFS='|' read -r n d p f s dir <<<"$l"
		rule_ok "$n" "$d" "$p" "$f" "$s" "$dir"
		i=${#RU_NAME[@]}
		for ((j = 0; j < i; j++)); do [[ ${RU_NAME[$j]} == "$n" ]] && RWHY="two rules have this name" && RU_BAD[j]=$RWHY; done
		RU_NAME[i]=$n RU_DAYS[i]=$d RU_PAT[i]=$p RU_MAXN[i]=$f RU_MAXS[i]=$s RU_DIR[i]=$dir RU_LINE[i]=$l RU_BAD[i]=$RWHY
	done <<<"$RULES_OLD"
	return 0
}

rule_ok() { # name days pattern files size folder -> 0, else RWHY (and RBAD, the field)
	RWHY="" RBAD=n
	if [[ ! $1 =~ ^[a-z0-9][a-z0-9_-]*$ ]] || ((${#1} > 30)); then
		RWHY="the name takes small letters, digits, - and _ (30 at most)"
	elif [[ ! $2 =~ ^[1-9][0-9]{0,3}$ ]]; then
		RBAD=d RWHY="the age is a number of days, 1 to 9999"
	elif [[ -z $3 || $3 == *[/\|[:cntrl:]]* ]]; then
		RBAD=p RWHY="the pattern is a file name like *.log, without / or |"
	elif [[ ! $4 =~ ^[1-9][0-9]{0,4}$ ]]; then
		RBAD=f RWHY="the file limit is a number, 1 to 99999"
	elif ! size_arg "$5"; then
		RBAD=s RWHY="the size limit is a size like 500M or 10G"
	elif [[ $6 != /* ]]; then
		RBAD=dir RWHY="the folder is a full path"
	elif [[ $6 != / ]] && [[ $6 == *[\|[:cntrl:]]* || $6/ == *//* || $6/ == */./* || $6/ == */../* ]]; then
		RBAD=dir RWHY="the folder is written without |, . or .. and without a / at the end"
	fi
	[[ -z $RWHY ]]
}

rule_guard() { # folder -> 0 when a rule may clean below it, else GUARD_WHY
	local rc nc=0
	if [[ $OSK == win || $OSK == mac ]]; then
		shopt -q nocasematch || nc=1
		shopt -s nocasematch
	fi
	rule_guard_in "$1"
	rc=$?
	((nc)) && shopt -u nocasematch
	return $rc
}

rule_guard_in() { # the list of d, and what an unattended run must not touch
	local p=$1 e h
	if [[ ! -d $p || -L $p ]]; then
		GUARD_WHY="$p is not a folder"
		return 1
	fi
	if ! real_dir "$p" || [[ $RD != "$p" ]]; then
		GUARD_WHY="$p goes through a link, write the real folder: ${RD:-unknown}"
		return 1
	fi
	if ((${#V_MNT[@]} == 0)); then
		GUARD_WHY="the mounted volumes could not be read"
		return 1
	fi
	guard_path "$p" || return 1
	# Every home folder, not only yours: a rule often runs as root.
	if [[ $p =~ ^((/[A-Za-z])?/(home|Users)/[^/]+) ]]; then
		h=${BASH_REMATCH[1]}
		if [[ $p == "$h" ]]; then
			GUARD_WHY="$p is a home folder, take a folder inside it"
			return 1
		fi
		for e in "${HOME_MAIN[@]}"; do
			[[ $p == "$h/$e" ]] || continue
			GUARD_WHY="$p is a main folder of a home folder, take one inside it"
			return 1
		done
	fi
	for e in "${RULE_KEEP[@]}"; do
		if [[ $p/ == */"$e"/* ]]; then
			GUARD_WHY="nothing below $e is ever cleaned"
			return 1
		fi
	done
	return 0
}

rule_age() { # days -> RAGE, the find tests for "untouched that long"
	# -mmin, not -mtime: BSD and GNU round days differently. -cmin: a file that
	# was unpacked, moved or replaced lately is new here, whatever its date says.
	RAGE=(-mmin +"$(($1 * 1440))")
	# BusyBox has only -ctime, in whole days: up to a day later.
	if find / -prune -cmin +0 >/dev/null 2>&1; then RAGE+=(-cmin +"$(($1 * 1440))"); else RAGE+=(-ctime +"$1"); fi
}

rule_find() { # index file : the rule's files as ls lines in FILE -> RFN files ; 1 = stopped
	local i=$1 tmp=$2 e rc
	local -a k=()
	for e in "${RULE_KEEP[@]}"; do
		((${#k[@]})) && k+=(-o)
		k+=(-name "$e")
	done
	prune_args
	rule_age "${RU_DAYS[$i]}"
	LC_ALL=C find "${RU_DIR[$i]}" -xdev ${PA[@]+"${PA[@]}"} -type d "(" "${k[@]}" ")" -prune -o \
		-type f -name "${RU_PAT[$i]}" "${RAGE[@]}" -exec ls -lnid -- {} + >"$tmp" 2>/dev/null
	rc=$?
	RFN=$(LC_ALL=C grep -c '^ *[0-9][0-9]* -' "$tmp") # a name with a line break has more lines
	((rc < 128))
}

rl_entry() { # ls_read callback : one file of a rule
	[[ $LE_TYPE == f ]] || return 0
	RL_P+=("$LE_NAME") RL_I+=("$LE_INO") RL_B+=("$LE_SIZE") RL_D+=("$LE_DATE")
	RL_KB=$((RL_KB + (LE_SIZE + 1023) / 1024))
}

rule_plan() { # index file : what the rule would remove -> RL_*, RL_KB ; 1 + RWHY = it must not run
	local i=$1
	RL_P=() RL_I=() RL_B=() RL_D=() RL_KB=0 RWHY=""
	if [[ -n ${RU_BAD[$i]} ]]; then
		RWHY=${RU_BAD[$i]}
		return 1
	fi
	if ! rule_guard "${RU_DIR[$i]}"; then
		RWHY="refused: $GUARD_WHY"
		return 1
	fi
	if ! rule_find "$i" "$2"; then
		RWHY="stopped while searching, nothing was removed"
		return 1
	fi
	if ((RFN > RU_MAXN[i])); then
		RWHY="$RFN files match, over the limit of ${RU_MAXN[$i]}: nothing was removed"
		return 1
	fi
	ls_read "" rl_entry <"$2"
	size_arg "${RU_MAXS[$i]}"
	if ((RL_KB > SA)); then
		hum "$RL_KB"
		RWHY="$HU match, over the limit of ${RU_MAXS[$i]}: nothing was removed"
		return 1
	fi
	return 0
}

rk_entry() { # ls_read callback : a file that still meets the rule just before it goes
	local j
	for ((j = a; j < b; j++)); do
		[[ ${RL_P[$j]##*/} == "${LE_NAME#./}" && ${RL_I[$j]} == "$LE_INO" && ${RL_B[$j]} == "$LE_SIZE" && ${RL_D[$j]} == "$LE_DATE" ]] && go+=("$LE_NAME") gx+="$j "
	done
	return 0
}

rule_batch() { # from to : remove RL_* [from,to), all in one folder ; prints the indexes it took ; runs in a subshell, after rule_plan (RAGE)
	# The folder is entered for real and must be the one that was listed, so a
	# link put in its place leads nowhere. Names are then relative to it.
	local a=$1 b=$2 d j gx=""
	local -a n=() go=()
	d=${RL_P[$a]%/*}
	[[ $OSK == win || $OSK == mac ]] && shopt -s nocasematch
	CDPATH='' cd -P -- "$d" 2>/dev/null && [[ $PWD == "$d" ]] || return 1
	shopt -u nocasematch
	for ((j = a; j < b; j++)); do n+=("./${RL_P[$j]##*/}"); done
	ls_read . rk_entry < <(LC_ALL=C find "${n[@]}" -prune -type f "${RAGE[@]}" -exec ls -lnid -- {} + 2>/dev/null)
	((${#go[@]})) || return 0
	gate "remove ${#go[@]} files from $d" || return 1
	rm -f -- "${go[@]}" 2>/dev/null
	printf '%s' "$gx"
}

rule_remove() { # index : remove RL_* -> RDN files, RDK KB, RLEFT still there ; each one is logged
	local i=$1 a b d now j got
	RDN=0 RDK=0 RLEFT=0
	[[ -z $GATE ]] || return 1
	now_text now
	for ((a = 0; a < ${#RL_P[@]}; a = b)); do
		d=${RL_P[$a]%/*}
		for ((b = a + 1; b < ${#RL_P[@]} && b - a < 100; b++)); do [[ ${RL_P[$b]%/*} == "$d" ]] || break; done
		got=" $(rule_batch "$a" "$b")"
		for ((j = a; j < b; j++)); do
			if [[ -e ${RL_P[$j]} || -L ${RL_P[$j]} ]]; then
				RLEFT=$((RLEFT + 1))
				continue
			fi
			[[ $got == *" $j "* ]] || continue # somebody else removed it
			RDN=$((RDN + 1))
			RDK=$((RDK + (RL_B[j] + 1023) / 1024))
			nm_enc "${RL_P[$j]}"
			printf '%s|%s|%s|%s\n' "$now" "${RU_NAME[$i]}" "${RL_B[$j]}" "$NE"
		done >>"$REMOVED_LOG"
	done
	return 0
}

rule_note() { # index code files KB text : how the last run went
	[[ -z $GATE ]] || return 1
	ut_now
	printf '%s|%s|%s|%s|%s\n' "$UT_AT" "$2" "$3" "$4" "$5" >"$DSK_STATE/${RU_NAME[$1]}.last"
}

rule_trust() { # index -> RTR: ok, changed or new (never confirmed)
	local f="$DSK_STATE/${RU_NAME[$1]}.ok"
	RTR=new
	[[ -r $f ]] || return 1
	RTR=changed
	[[ $(<"$f") == "${RU_LINE[$1]}" ]] && RTR=ok
}

rule_run() { # index file : do what rule_plan found -> RTXT, RCODE (0 done, 1 something stayed)
	local i=$1 a
	[[ -z $GATE ]] || return 1
	RCODE=0
	if ! rule_state_dir || ! { (umask 077 && : >>"$REMOVED_LOG"); } 2>/dev/null; then
		RCODE=2 RTXT="$REMOVED_LOG cannot be written, nothing was removed"
		return 1
	fi
	rule_remove "$i"
	hum "$RDK"
	RTXT="removed $RDN files, $HU"
	((RLEFT)) && RCODE=1 RTXT+="; $RLEFT stayed (changed meanwhile, or not yours to delete)"
	((RDN)) && act_log "$RCODE" "disk: cleanup rule ${RU_NAME[$i]}: $RTXT"
	rule_note "$i" "$RCODE" "$RDN" "$RDK" "$RTXT"
	# Keep the log readable: the newest 20000 lines.
	a=$(wc -l <"$REMOVED_LOG")
	if ((a > 25000)); then
		(umask 077 && tail -n 20000 -- "$REMOVED_LOG" >"$REMOVED_LOG.$$") && mv -f -- "$REMOVED_LOG.$$" "$REMOVED_LOG"
	fi
	return "$RCODE"
}

rule_index() { # name -> RI ; 1 when there is no such rule
	for ((RI = 0; RI < ${#RU_NAME[@]}; RI++)); do [[ ${RU_NAME[$RI]} == "$1" ]] && return 0; done
	return 1
}

run_rule() { # name : --run-rule, what the scheduler starts -> 0 done, 1 something stayed, 2 refused
	local rc=2
	PATH=$PATH:/usr/sbin:/sbin # cron leaves them out; macOS keeps mount there
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'disk: --run-rule needs lib/ from the toolbox\n' >&2
		return 2
	fi
	load_settings
	load_rules
	if ! rule_index "$1"; then
		printf 'disk: no cleanup rule is called "%s"\n' "${1//[[:cntrl:]]/?}" >&2
		return 2
	fi
	rule_state_dir
	if ! rule_trust "$RI"; then
		RTXT="refused: the rule was never confirmed"
		[[ $RTR == changed ]] && RTXT="refused: the rule changed since it was confirmed (t on RULES shows and confirms it)"
	elif ! UT_LOCK_AGE=86400 ut_lock "$DSK_STATE/clean.lock"; then
		printf 'disk: another cleanup is running\n' >&2
		return 2
	else
		scan_apply <<<"$(scan_job)"
		RUN_F="$DSK_STATE/run.$$"
		trap 'rm -f -- "${RUN_F:?}"; ut_unlock "$DSK_STATE/clean.lock"' EXIT
		trap 'exit 130' INT TERM HUP
		if ! rule_plan "$RI" "$RUN_F"; then
			RTXT=$RWHY
		elif gate "remove ${#RL_P[@]} files by the rule $1"; then
			rule_run "$RI"
			rc=$RCODE
			printf 'disk: %s: %s\n' "$1" "$RTXT"
			return "$rc"
		else
			[[ $GATE == dry ]] && return 0
			return 2
		fi
	fi
	rule_note "$RI" 2 0 0 "$RTXT"
	printf 'disk: %s: %s\n' "$1" "$RTXT" >&2
	return 2
}

rules_job() { # Q|index|schedule|trust|age of the last run|code|files|KB|text|why it may not run
	local i st at c n k t age why
	ut_now
	for ((i = 0; i < ${#RU_NAME[@]}; i++)); do
		st=off why=${RU_BAD[$i]} at="" c="" n="" k="" t="" age=""
		if [[ -z $why ]]; then
			rule_guard "${RU_DIR[$i]}" || why=$GUARD_WHY
			if declare -F sc_state >/dev/null; then sc_state "$RULE_TAG-${RU_NAME[$i]}" && st=$SC_ST; else st=na; fi
			[[ -r $DSK_STATE/${RU_NAME[$i]}.last ]] && IFS='|' read -r at c n k t <"$DSK_STATE/${RU_NAME[$i]}.last"
			[[ $at =~ ^[0-9]+$ ]] && age=$((UT_AT - at))
		fi
		rule_trust "$i"
		printf 'Q|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$i" "$st" "$RTR" "$age" "$c" "$n" "$k" "${t//|/!}" "${why//|/!}"
	done
	return 0
}

# --- Applying job output (fork-free) -------------------------------------------
kb_add() { # cp-index kb : fold one cache path's size into its entry (-1 = unknown)
	local k n
	[[ $1 =~ ^[0-9]+$ ]] && (($1 < ${#CP_PATH[@]})) || return 1
	k=${CP_K[$1]:-}
	[[ -n $k ]] || return 1
	n=$2
	[[ $n =~ ^-?[0-9]+$ ]] || n=-1
	((n == -2)) && K_TMO[k]=1 n=-1 # --list only: du passed DISK_TMO
	K_PKB[k]+="${K_PKB[$k]:+;}$n"
	if ((n >= 0)); then
		[[ -z ${K_KB[$k]:-} || ${K_KB[$k]:-} == -1 ]] && K_KB[k]=0
		K_KB[k]=$((K_KB[k] + n))
	elif [[ -z ${K_KB[$k]:-} ]]; then
		K_KB[k]=-1
	fi
	return 0
}

cache_clear() { # forget the measured sizes (all, or only the entry in CACHE_ONLY)
	local i
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		[[ -n $CACHE_ONLY && ${K_ID[$i]} != "$CACHE_ONLY" ]] && continue
		K_KB[i]=""
		K_PKB[i]=""
	done
	return 0
}

caches_apply() { # stdin: cache_job output (P| lines); PROG_N were applied live
	local tag a b n=0
	while IFS='|' read -r tag a b; do
		n=$((n + 1))
		((n <= PROG_N)) && continue
		[[ $tag == P ]] || continue
		[[ $a =~ ^[0-9]+$ ]] || continue
		kb_add "$a" "$b"
	done
	((n > PROG_N)) && PROG_N=$n
	CACHES_STATE=done
	CACHE_ONLY=""
	return 0
}

scan_apply() { # stdin: scan_job output (volumes only; caches come from cache_job)
	local tag a b c d e f i j k got=0
	local -a mfs=() mopt=() mmp=() ip=() imp=() fd=() fr=() fm=() qu=() ql=() qm=()
	V_DAYS=() V_RATE=() V_QUOTA=()
	V_DEV=() V_MNT=() V_GO=() V_SHOW=() V_KB=() V_USED=() V_FREE=() V_PCT=()
	V_FS=() V_OPT=() V_INO=() V_PSEUDO=()
	while IFS='|' read -r tag a b c d e f; do
		case $tag in
		V)
			V_DEV+=("$a")
			V_KB+=("$b")
			V_USED+=("$c")
			V_FREE+=("$d")
			V_PCT+=("$e")
			V_MNT+=("$f")
			got=1
			;;
		M)
			mfs+=("$a")
			mopt+=("$b")
			mmp+=("$c")
			;;
		I)
			ip+=("$a")
			imp+=("$b")
			;;
		W) fd+=("$a") fr+=("$b") fm+=("$c") ;;
		U) qu+=("$a") ql+=("$b") qm+=("$c") ;;
		Q) got=1 ;;
		esac
	done
	MNT_ALL=(${mmp[@]+"${mmp[@]}"})
	# Filesystem type, options and inodes per mount; Windows drive letters.
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		V_FS[i]=""
		V_OPT[i]=""
		V_INO[i]=""
		for ((j = 0; j < ${#mmp[@]}; j++)); do
			[[ ${mmp[$j]} == "${V_MNT[$i]}" ]] && V_FS[i]=${mfs[$j]} && V_OPT[i]=${mopt[$j]}
		done
		for ((j = 0; j < ${#imp[@]}; j++)); do
			[[ ${imp[$j]} == "${V_MNT[$i]}" ]] && V_INO[i]=${ip[$j]}
		done
		# macOS: the volume that fills is Data, metrics calls it "/".
		d=${V_MNT[$i]}
		[[ $d == /System/Volumes/Data ]] && d=/
		V_DAYS[i]="" V_RATE[i]="" V_QUOTA[i]=""
		for ((j = 0; j < ${#fm[@]}; j++)); do
			[[ ${fm[$j]} == "$d" || (-n ${fm[$j]} && ${fm[$j]} == "${V_DEV[$i]}") ]] && V_DAYS[i]=${fd[$j]} && V_RATE[i]=${fr[$j]}
		done
		for ((j = 0; j < ${#qm[@]}; j++)); do
			[[ ${qm[$j]} == "${V_MNT[$i]}" || ${qm[$j]} == "${V_DEV[$i]}" ]] && V_QUOTA[i]="${qu[$j]}|${ql[$j]}"
		done
		V_GO[i]=${V_MNT[$i]}
		V_SHOW[i]=${V_MNT[$i]}
		if [[ $OSK == win && ${V_DEV[$i]} == [A-Za-z]:* ]]; then
			upath "${V_DEV[$i]:0:2}"
			V_SHOW[i]="${V_DEV[$i]:0:2} $UP"
			[[ -d $UP ]] && V_GO[i]=$UP
		fi
		V_PSEUDO[i]=0
		# Git Bash lists C: twice ("C:/Program Files/Git" on / and "C:" on /c).
		if [[ $OSK == win && ${V_DEV[$i]} == [A-Za-z]:/* ]]; then
			for ((j = 0; j < ${#V_DEV[@]}; j++)); do
				[[ ${V_DEV[$j]} == "${V_DEV[$i]:0:2}" ]] && V_PSEUDO[i]=1
			done
		fi
		case ${V_FS[$i]} in
		proc | sysfs | devtmpfs | devpts | tmpfs | cgroup | cgroup2 | securityfs | pstore | bpf | \
			tracefs | debugfs | configfs | fusectl | mqueue | hugetlbfs | autofs | squashfs | nsfs | \
			devfs | map | efivarfs | ramfs | binfmt_misc | nullfs) V_PSEUDO[i]=1 ;;
		esac
		((V_KB[i] == 0)) && V_PSEUDO[i]=1
		[[ -d ${V_MNT[$i]} ]] || V_PSEUDO[i]=1 # a file bind-mounted by docker (/etc/hosts)
		case ${V_MNT[$i]} in
		/System/Volumes/Data) ;;
		/System/Volumes/* | /private/var/vm | /dev | /dev/* | /run | /run/* | /sys/* | /proc/* | /snap/*) V_PSEUDO[i]=1 ;;
		esac
	done
	((got)) || return 1
	return 0
}

x_reset() { # dir : forget the listing (a new folder is being read)
	X_DIR=$1
	X_NAME=() X_TYPE=() X_BYTES=() X_MT=() X_LINK=() X_KB=() X_PART=() X_EXCL=()
	X_GROW=() X_GSEC=()
	X_ORD=()
	X_STATE=listing
	X_ERR=""
	X_TOTAL=-1
	X_DIRS=0
	X_DONE=0
}

x_line() { # one explore_job line -> X_* (0 when it changed something)
	local tag a b c d e
	IFS='|' read -r tag a b c d e <<<"$1"
	case $tag in
	E)
		nm_dec "$e"
		e=$ND
		nm_dec "$d"
		X_TYPE+=("$a")
		X_BYTES+=("$b")
		X_MT+=("$c")
		X_LINK+=("$ND")
		X_NAME+=("$e")
		if [[ $a == d ]]; then
			X_KB+=("")
		else
			X_KB+=("$(((b + 1023) / 1024))")
		fi
		X_PART+=(0)
		if is_excluded "${X_DIR%/}/$e"; then X_EXCL+=(1); else X_EXCL+=(0); fi
		;;
	N)
		X_DIRS=$a
		X_STATE=measuring
		;;
	Z)
		if ((b == -2)); then
			X_KB[a]=-2
		else
			X_KB[a]=$b
			X_PART[a]=$c
			memo_set "${X_DIR%/}/${X_NAME[$a]}" "$b" "$c"
		fi
		X_DONE=$((X_DONE + 1))
		;;
	G) X_GROW[a]=$b X_GSEC[a]=$c ;;
	O)
		read -ra X_ORD <<<"$a"
		x_total
		X_STATE=done
		;;
	X)
		X_STATE=error
		X_ERR=$a
		;;
	*) return 1 ;;
	esac
	return 0
}

x_total() { # -> X_TOTAL (all known sizes, excluded ones left out) and the folder's memo
	local i t=0 part=0
	for ((i = 0; i < ${#X_NAME[@]}; i++)); do
		[[ ${X_KB[$i]} == "" ]] && {
			X_TOTAL=-1
			return
		}
		((X_KB[i] >= 0)) && t=$((t + X_KB[i]))
		((X_PART[i])) && part=1
	done
	X_TOTAL=$t
	# A du of this folder (from its parent's listing) is kept: it counts disk
	# blocks, this sum counts file bytes, and the parent should stay consistent.
	memo_get "$X_DIR" || memo_set "$X_DIR" "$t" "$part"
}

large_apply() { # stdin: large_job output (final)
	local tag b m p
	G_PATH=() G_BYTES=() G_MT=() G_GONE=()
	while IFS='|' read -r tag b m p; do
		[[ $tag == F && -n $p ]] || continue # (no result: one empty record)
		nm_dec "$p"
		G_BYTES+=("$b")
		G_MT+=("$m")
		G_PATH+=("$ND")
		G_GONE+=(0)
	done
	LG_STATE=done
}

dupes_apply() { # stdin: dupes_job output (final)
	local tag w b n p
	D_BYTES=() D_N=() D_PATHS=() D_WASTE=() D_GONE=()
	while IFS='|' read -r tag w b n p; do
		[[ $tag == D && -n $p ]] || continue
		D_WASTE+=("$w")
		D_BYTES+=("$b")
		D_N+=("$n")
		nm_dec "$p"
		D_PATHS+=("$ND")
		D_GONE+=(0)
	done
	DP_STATE=done
}

# --- Job control (one background job at a time, the rest queued) ----------------
START_DIR=${DISK_ROOT:-${HOME:-/}}
upath "$START_DIR"
START_DIR=${UP%/}
[[ -n $START_DIR && -d $START_DIR ]] || START_DIR=${HOME:-/}
X_TARGET=$START_DIR

q_add() { # job [front]
	case $JOBQ in *" $1 "*) return 0 ;; esac
	if [[ ${2:-} == front ]]; then JOBQ=" $1${JOBQ}"; else JOBQ+="$1 "; fi
}

run_job() { # job : start it now (nothing else may be running)
	local j=$1
	prog_reset
	prog_end # clear a cancelled job's progress file before this job's own
	JOB=$j
	case $j in
	scan)
		BUSY_MSG="measuring volumes…"
		;;
	caches)
		if [[ -z $CACHE_ONLY ]]; then CACHES_STATE=running; fi
		cache_clear
		BUSY_MSG="measuring caches…"
		prog_begin # cache_job sets the total (it knows the only-filter count)
		;;
	explore)
		x_reset "$X_TARGET"
		home_short "$X_DIR"
		BUSY_MSG="reading ${HSP}…"
		prog_begin # explore_job sets the total once the folder is listed
		;;
	large)
		LG_ROOT=$X_TARGET
		LG_STATE=running
		LG_FOUND=0
		G_PATH=() G_BYTES=() G_MT=() G_GONE=()
		hum "$LARGE_KB"
		BUSY_MSG="looking for files over ${HU}…"
		;;
	dupes)
		DP_ROOT=$X_TARGET
		DP_STATE=running
		DP_STAGE="listing files"
		D_BYTES=() D_N=() D_PATHS=() D_WASTE=() D_GONE=()
		BUSY_MSG="duplicates: listing files…"
		prog_begin # dupes_job sets the total when the comparing stage starts
		;;
	held)
		HELD_STATE=running
		HO_KB=() HO_BYTES=() HO_BY=() HO_PATH=()
		BUSY_MSG="looking for deleted files that are still open…"
		;;
	entries)
		EN_ROOT=${EN_WANT:-$X_TARGET}
		EN_STATE=running
		EN_N=() EN_PATH=() EN_TOTAL=0
		home_short "$EN_ROOT"
		BUSY_MSG="counting entries below ${HSP}…"
		;;
	rules)
		rules_reload
		RULES_STATE=running
		BUSY_MSG="checking the cleanup rules…"
		;;
	esac
	if ((UI_ACTIVE)); then # paint before forking (a fork is slow on Windows)
		build_list
		render
	fi
	case $j in
	scan) bg_start scan_job ;;
	caches) bg_start cache_job "$CACHE_ONLY" ;;
	explore) bg_start explore_job "$X_DIR" ;;
	large) bg_start large_job "$LG_ROOT" "$LARGE_KB" ;;
	dupes) bg_start dupes_job "$DP_ROOT" "$DUPE_KB" ;;
	held) bg_start held_job "$HELD_AS" ;;
	entries) bg_start entries_job "$EN_ROOT" ;;
	rules) bg_start rules_job ;;
	esac && return 0
	# No temp dir for a background job: run it in the foreground.
	BG_OUT="${TMPDIR:-/tmp}/disk-fg.$$"
	case $j in
	scan) scan_job >"$BG_OUT" ;;
	caches) cache_job "$CACHE_ONLY" >"$BG_OUT" ;;
	explore) explore_job "$X_DIR" >"$BG_OUT" ;;
	large) large_job "$LG_ROOT" "$LARGE_KB" >"$BG_OUT" ;;
	dupes) dupes_job "$DP_ROOT" "$DUPE_KB" >"$BG_OUT" ;;
	held) held_job "$HELD_AS" >"$BG_OUT" ;;
	entries) entries_job "$EN_ROOT" >"$BG_OUT" ;;
	rules) rules_job >"$BG_OUT" ;;
	esac
	JOB=""
	sel_key
	job_finish "$j" "$BG_OUT"
	rm -f -- "$BG_OUT"
	BG_OUT=""
	job_after "$j" "$SK2"
	return 0
}

job_after() { # job key : rebuild the list and put the selection back
	build_list
	restore_sel "$2"
	if [[ $1 == explore && -n $X_WANT ]]; then
		restore_sel "$X_WANT"
		X_WANT=""
	fi
}

want_job() { # job : run it now, or after the current one
	local j=$1 cur=$JOB
	if [[ -z $cur ]]; then
		run_job "$j"
		return 0
	fi
	[[ $cur == "$j" && $j != explore ]] && return 0
	# The job the user just asked for pre-empts a background one; a new folder
	# (explore) pre-empts everything. The interrupted job is queued to
	# start over.
	if [[ $cur != act ]] && [[ $j == explore || ($cur != explore) ]]; then
		bg_stop
		JOB=""
		case $cur in
		large) LG_STATE=none ;;
		dupes) DP_STATE=none ;;
		held) HELD_STATE=none ;;
		entries) EN_STATE=none ;;
		rules) RULES_STATE=none ;;
		scan) q_add scan front ;;
		caches)
			CACHES_STATE=none
			CACHE_ONLY=""
			q_add caches front
			;;
		explore) [[ $j == explore ]] || q_add explore front ;;
		esac
		run_job "$j"
	else
		q_add "$j"
	fi
	return 0
}

next_job() { # start the first queued job; 1 when none
	local j q
	[[ -z $JOB ]] || return 1
	q=${JOBQ# }
	[[ -n $q ]] || return 1
	j=${q%% *}
	JOBQ=" ${q#* }"
	run_job "$j"
	return 0
}

lazy_job() { # the visible sheet needs data nobody asked for yet; 1 when not
	[[ -z $JOB ]] || return 1
	case $VIEW in
	1) [[ $X_STATE == none ]] || return 1 ;;
	2) [[ $CACHES_STATE == none ]] || return 1 ;;
	3) [[ $LG_STATE == none ]] || return 1 ;;
	4) [[ $DP_STATE == none ]] || return 1 ;;
	5) [[ $HELD_STATE == none ]] || return 1 ;;
	7) [[ $EN_STATE == none ]] || return 1 ;;
	6) [[ $RULES_STATE == none ]] || return 1 ;;
	*) return 1 ;;
	esac
	case $VIEW in
	1) run_job explore ;;
	2) run_job caches ;;
	3) run_job large ;;
	4) run_job dupes ;;
	5) run_job held ;;
	7) run_job entries ;;
	6) run_job rules ;;
	esac
	return 0
}

feed() { # job line : one line of progress -> 0 when it changed something
	case $1 in
	caches)
		[[ $2 == P\|* ]] || return 1
		local rest=${2#P|}
		local i=${rest%%|*}
		[[ $i =~ ^[0-9]+$ ]] || return 1
		kb_add "$i" "${rest#*|}"
		;;
	explore)
		x_line "$2" || return 1
		[[ $X_STATE == measuring ]] && BUSY_MSG="measuring ${X_DONE}/${X_DIRS} folders…"
		;;
	large)
		[[ $2 == H ]] || return 1
		LG_FOUND=$((LG_FOUND + 1))
		BUSY_MSG="found ${LG_FOUND} large file(s)…"
		;;
	dupes)
		[[ $2 == "S|"* ]] || return 1
		DP_STAGE=${2#S|}
		BUSY_MSG="duplicates: ${DP_STAGE}…"
		;;
	entries)
		[[ $2 == "S|"* ]] || return 1
		BUSY_MSG="counting entries: ${2#S|}…"
		;;
	*) return 1 ;;
	esac
	return 0
}

prog_close() { # close the incremental reader; PROG_N stays for job_finish
	((PROG_FD)) && exec 9<&-
	PROG_FD=0
	PROG_FILE="" PROG_PART=""
	return 0
}

prog_reset() { # a new job starts: forget the old read position
	prog_close
	PROG_N=0
	return 0
}

progress() { # apply the new complete lines of the running job's output
	local f="$BG_OUT.part" line ch=1 k
	[[ -n $BG_OUT && -r $f ]] || return 1
	if ((! PROG_FD)) || [[ $PROG_FILE != "$f" ]]; then
		((PROG_FD)) && exec 9<&-
		exec 9<"$f" || {
			PROG_FD=0
			return 1
		}
		PROG_FD=1 PROG_FILE=$f PROG_PART="" PROG_N=0
	fi
	# One pass over only what was appended since the last tick: the fd keeps its
	# position. A last line without its newline is not a record yet, so it is
	# kept (the read consumed it) and joined with the rest on the next tick.
	while IFS= read -r -u 9 line; do
		[[ -n $PROG_PART ]] && line="$PROG_PART$line" && PROG_PART=""
		PROG_N=$((PROG_N + 1))
		feed "$JOB" "$line" && ch=0
	done
	[[ -n $line ]] && PROG_PART="$PROG_PART$line"
	if ((ch == 0)) && [[ $JOB == explore || $JOB == caches ]]; then
		sel_key
		k=$SK2
		build_list
		restore_sel "$k"
	fi
	return $ch
}

sel_key() { # -> SK2, the selection's identity on its sheet (kept across rebuilds)
	SK2=""
	sel_gi || return 1
	case $VIEW in
	0) SK2=${V_MNT[$GI]} ;;
	1) if ((GI < 0)); then SK2=".."; else SK2=${X_NAME[$GI]}; fi ;;
	2) SK2=${K_ID[$GI]} ;;
	3) SK2=${G_PATH[$GI]} ;;
	4) SK2=${D_PATHS[$GI]%%"$US"*} ;;
	5) SK2=${HO_PATH[$GI]} ;;
	7) SK2=${EN_PATH[$GI]} ;;
	6) SK2=${RU_NAME[$GI]} ;;
	esac
	return 0
}

restore_sel() { # key : select the row with that identity again
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $VIEW in
		0) [[ ${V_MNT[$i]} == "$k" ]] ;;
		1) if ((i < 0)); then [[ $k == ".." ]]; else [[ ${X_NAME[$i]} == "$k" ]]; fi ;;
		2) [[ ${K_ID[$i]} == "$k" ]] ;;
		3) [[ ${G_PATH[$i]} == "$k" ]] ;;
		5) [[ ${HO_PATH[$i]} == "$k" ]] ;;
		7) [[ ${EN_PATH[$i]} == "$k" ]] ;;
		6) [[ ${RU_NAME[$i]} == "$k" ]] ;;
		*) [[ ${D_PATHS[$i]%%"$US"*} == "$k" ]] ;;
		esac && {
			SEL=$r
			return 0
		}
	done
	return 0
}

job_finish() { # job file : apply a finished job's output
	local j=$1 f=$2 line n=0 i
	prog_close
	prog_end
	case $j in
	scan)
		LOADED=1
		if scan_apply <"$f"; then
			:
		else
			toast "could not read the volumes — press r to retry" "$RE"
		fi
		;;
	caches)
		caches_apply <"$f"
		[[ -n $CLEAN_ID ]] && clean_report
		;;
	explore)
		while IFS= read -r line; do
			n=$((n + 1))
			((n <= PROG_N)) && continue
			x_line "$line"
		done <"$f"
		if [[ $X_STATE != error ]]; then
			X_STATE=done
			x_total
		fi
		;;
	files) fm_apply <"$f" ;;
	large) large_apply <"$f" ;;
	dupes) dupes_apply <"$f" ;;
	held) held_apply <"$f" ;;
	entries) entries_apply <"$f" ;;
	rules) rules_apply <"$f" ;;
	act) act_apply ;;
	esac
	return 0
}

clean_report() { # after the rescan that follows a clean: how much it freed
	local i n
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		[[ ${K_ID[$i]} == "$CLEAN_ID" ]] || continue
		n=${K_KB[$i]:--1}
		((n < 0)) && n=0
		if ((CLEAN_BEFORE < 0)); then
			toast "✔ ${K_LABEL[$i]}: cleaned (size was not measured before)" "$GR"
		elif ((CLEAN_BEFORE > n)); then
			hum $((CLEAN_BEFORE - n))
			toast "✔ ${K_LABEL[$i]}: freed $HU" "$GR"
		else
			toast "${K_LABEL[$i]}: nothing freed" "$YE"
		fi
	done
	CLEAN_ID=""
}

job_collect() { # apply a finished job (or new progress); 0 when the screen changed
	local rc=0 j k
	if bg_busy; then
		bg_poll || rc=$?
		if ((rc == 1)); then
			progress && return 0
			return 1
		fi
		j=$JOB
		JOB=""
		sel_key
		k=$SK2
		if ((rc == 0)); then
			job_finish "$j" "$BG_OUT"
		else
			prog_close
			prog_end
			toast "✖ the $j job stopped unexpectedly — press R to retry" "$RE"
			case $j in scan) LOADED=1 ;; large) LG_STATE=done ;; dupes) DP_STATE=done ;; held) HELD_STATE=done ;; entries) EN_STATE=done ;; rules) RULES_STATE=done ;; explore) X_STATE=done ;; caches) CACHES_STATE=done CLEAN_ID="" ;; esac
		fi
		job_after "$j" "$k"
		next_job || lazy_job
		return 0
	fi
	next_job && return 0
	lazy_job && return 0
	return 1
}

# --- Applying the jobs of HELD, ENTRIES and RULES ----------------------------------
held_apply() { # stdin: held_job output
	local tag kb b by p
	HO_KB=() HO_BYTES=() HO_BY=() HO_PATH=() HELD_WHY=""
	while IFS='|' read -r tag kb b by p; do
		case $tag in
		H) HO_KB+=("$kb") HO_BYTES+=("$b") HO_BY+=("$by") HO_PATH+=("$p") ;;
		X) HELD_WHY=$kb ;;
		esac
	done
	HELD_STATE=done
}

entries_apply() { # stdin: entries_job output
	local tag n p
	EN_N=() EN_PATH=() EN_TOTAL=0
	while IFS='|' read -r tag n p; do
		case $tag in
		T) EN_TOTAL=$n ;;
		N) EN_N+=("$n") EN_PATH+=("$p") ;;
		esac
	done
	EN_STATE=done
}

rules_apply() { # stdin: rules_job output
	local tag i st tr age c n k t why
	while IFS='|' read -r tag i st tr age c n k t why; do
		[[ $tag == Q && $i =~ ^[0-9]+$ ]] && ((i < ${#RU_NAME[@]})) || continue
		RU_SC[i]=$st RU_TR[i]=$tr RU_AGE[i]=$age RU_RC[i]=$c RU_RN[i]=$n RU_RK[i]=$k RU_TXT[i]=$t RU_WHY[i]=$why
	done
	RULES_STATE=done
}

ago_text() { # seconds -> AGO ("3 days")
	local n=$(($1 / 86400)) u=day
	((n)) || n=$(($1 / 3600)) u=hour
	((n)) || n=$(($1 / 60)) u=minute
	AGO="$n $u"
	((n == 1)) || AGO+=s
}

grow_text() { # child index -> GRT ("+1.2G"), GRL ("+1.2G in 3 days (+400M a day)"), "" when not known
	local d=${X_GROW[$1]:-} s=${X_GSEC[$1]:-0} g=+
	GRT="" GRL=""
	[[ -n $d ]] || return 0
	((d < 0)) && g=- d=$((-d))
	if ((d == 0)); then
		GRT="0" GRL="none"
	else
		kb_human "$d"
		GRT="$g$KBH" GRL="$g$KBH"
	fi
	ago_text "$s"
	GRL+=" in $AGO"
	if ((d && s >= 172800)); then
		kb_human $((d * 86400 / s))
		GRL+=" ($g$KBH a day)"
	fi
	return 0
}

held_first() { # index -> HFP (pid) HFN (command) HFS (service, docker:ID or -) of the first holder
	local _
	read -r HFP HFN _ HFS <<<"${HO_BY[$1]%%"$US"*}"
}

rule_state() { # index -> RST (status) RDC (dot)
	local i=$1
	if [[ -n ${RU_BAD[$i]}${RU_WHY[$i]:-} ]]; then
		RST="refused" RDC=r
	elif [[ -z ${RU_SC[$i]:-} ]]; then
		RST="…" RDC=d
	elif [[ ${RU_SC[$i]} == on && ${RU_TR[$i]} != ok ]]; then
		RST="confirm" RDC=y
	elif [[ ${RU_RC[$i]:-} == [12] ]]; then
		RST="look" RDC=y
	elif [[ ${RU_SC[$i]} == on ]]; then
		RST="on" RDC=g
	else
		RST="by hand" RDC=d
	fi
}

# --- Lists ------------------------------------------------------------------
kind_short() { # kind -> KS (7 cells at most)
	case $1 in
	cache) KS=regen ;;
	dl) KS=re-dl ;;
	sys) KS=root ;;
	browser) KS=browser ;;
	journal) KS=logs ;;
	*) KS=$1 ;;
	esac
}

ext_of() { # path -> EXT (".iso", at most 7 cells, "" when none)
	local b=${1##*/}
	EXT=""
	[[ $b == *.* && $b != .* ]] || return 0
	EXT=".${b##*.}"
	((${#EXT} > 7)) && EXT=""
	return 0
}

x_row() { # child index -> XS (status) XC (dot code) XA (aux)
	local i=$1 kb=${X_KB[$1]}
	XA=""
	XC=d
	if ((X_EXCL[i])) || [[ $kb == -2 ]]; then
		XS=excluded
		return 0
	fi
	[[ ${X_TYPE[$i]} == d ]] && XC=g
	if [[ -z $kb ]]; then
		XS="…"
		return 0
	fi
	kb_human "$kb"
	XS=$KBH
	((X_PART[i])) && XS="≥$KBH" XC=y
	if ((X_TOTAL > 0)); then
		if ((kb * 100 < X_TOTAL)); then XA="<1%"; else XA="$((kb * 100 / X_TOTAL))%"; fi
	fi
	[[ ${X_TYPE[$i]} == l ]] && XA=link
	return 0
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $VIEW in
	0) COLH=(VOLUME USED FREE SIZE:7:r "FULL IN:8:r" TYPE:8 INODES:6:r DEVICE:28 "MOUNTED ON:28") ;;
	1) COLH=(NAME SIZE SHARE CHANGE:8:r MODIFIED:16 "LINKS TO:36") ;;
	2) COLH=(CACHE SIZE KIND PLACES:6:r FOLDER:44) ;;
	3) COLH=(FILE SIZE TYPE MODIFIED:16 FOLDER:60) ;;
	4) COLH=(FILE WASTED COPIES EACH:7:r "FIRST COPY IN:60") ;;
	5) COLH=(FILE SIZE PID PROGRAM:16 SERVICE:28 WAS:60) ;;
	7) COLH=(FOLDER ENTRIES SHARE PATH:60) ;;
	6) COLH=(RULE STATE AGE FILES:14 "LAST RUN:10" REMOVED:8:r FOLDER:50) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 p n=0
	((i >= 0)) || return 0
	case $VIEW in
	0)
		kb_human "${V_KB[i]}"
		p=${V_DAYS[i]:-}
		case $p in "") ;; 0) p=today ;; 1) p="1 day" ;; *) if ((p > 999)); then p=""; else p+=" days"; fi ;; esac
		ROWC=("$KBH" "$p" "${V_FS[i]}" "${V_INO[i]:+${V_INO[i]}%}" "${V_DEV[i]}" "${V_MNT[i]}")
		;;
	1)
		grow_text "$i"
		ROWC=("$GRT" "${X_MT[i]}" "${X_LINK[i]}")
		;;
	2)
		p=${K_PATHS[i]//[!;]/}
		n=$((${#p} + 1))
		p=${K_PATHS[i]%%;*}
		HSP=""
		[[ $p == @* ]] || home_short "$p"
		ROWC=("$n" "$HSP")
		;;
	3)
		home_short "${G_PATH[i]%/*}"
		ROWC=("${G_MT[i]}" "$HSP")
		;;
	4)
		kb_human $(((D_BYTES[i] + 1023) / 1024))
		p=${D_PATHS[i]%%"$US"*}
		home_short "${p%/*}"
		ROWC=("$KBH" "$HSP")
		;;
	5)
		held_first "$i"
		home_short "${HO_PATH[i]}"
		[[ $HFS == - ]] && HFS=""
		ROWC=("$HFN" "$HFS" "$HSP")
		;;
	7)
		home_short "${EN_PATH[i]}"
		ROWC=("$HSP")
		;;
	6)
		p="" n=""
		if [[ -n ${RU_AGE[i]:-} ]]; then
			ago_text "${RU_AGE[i]}"
			p=$AGO
			hum "${RU_RK[i]:-0}"
			n=$HU
		fi
		home_short "${RU_DIR[i]}"
		ROWC=("${RU_PAT[i]}" "$p" "$n" "$HSP")
		;;
	esac
}

build_list() {
	VIEW=$SHEET
	((SHEET == 3 && LG_ENT)) && VIEW=7
	SHEET_FULL[3]=LARGE SHEET_ABBR[3]=BIG
	((LG_ENT)) && SHEET_FULL[3]=ENTRIES SHEET_ABBR[3]=ENT
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i n code st nocase=0 nm
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	# Tab counts ("" before a sheet's first search, … while it runs)
	n=0
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do ((V_PSEUDO[i] && ! SHOW_PSEUDO)) || n=$((n + 1)); done
	CNT[0]=$n
	CNT[1]=""
	[[ $X_STATE == none ]] || CNT[1]=${#X_NAME[@]}
	CNT[2]=${#K_ID[@]}
	n=0
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do ((G_GONE[i])) || n=$((n + 1)); done
	CNT[3]=""
	[[ $LG_STATE == done ]] && CNT[3]=$n
	[[ $LG_STATE == running ]] && CNT[3]="…"
	n=0
	for ((i = 0; i < ${#D_N[@]}; i++)); do ((D_GONE[i])) || n=$((n + 1)); done
	CNT[4]=""
	[[ $DP_STATE == done ]] && CNT[4]=$n
	[[ $DP_STATE == running ]] && CNT[4]="…"
	CNT[5]="" CNT[6]=""
	[[ $HELD_STATE == done ]] && CNT[5]=${#HO_PATH[@]}
	if ((VIEW == 7)); then
		CNT[3]=""
		[[ $EN_STATE == done ]] && CNT[3]=${#EN_N[@]}
		[[ $EN_STATE == running ]] && CNT[3]="…"
	fi
	[[ $RULES_STATE == none ]] || CNT[6]=${#RU_NAME[@]}
	case $VIEW in
	0)
		for ((i = 0; i < ${#V_MNT[@]}; i++)); do
			((V_PSEUDO[i] && ! SHOW_PSEUDO)) && continue
			code=g
			((V_PCT[i] >= 85)) && code=y
			((V_PCT[i] >= 95)) && code=r
			kb_human "${V_FREE[$i]}"
			add_row "$i" "${V_SHOW[$i]}" "${V_PCT[$i]}% used" "$code" "$KBH" \
				"${V_SHOW[$i]} ${V_MNT[$i]} ${V_DEV[$i]} ${V_FS[$i]}"
		done
		;;
	1)
		if [[ $X_STATE != none ]] && x_has_up; then
			add_row -1 ".." up d "" ".."
		fi
		local -a ord=() seen=()
		if [[ $X_STATE == done ]]; then
			ord=(${X_ORD[@]+"${X_ORD[@]}"})
			for i in ${ord[@]+"${ord[@]}"}; do seen[i]=1; done
		fi
		for ((i = 0; i < ${#X_NAME[@]}; i++)); do ((${seen[i]:-0})) || ord+=("$i"); done
		for i in ${ord[@]+"${ord[@]}"}; do
			((i < ${#X_NAME[@]})) || continue
			((HIDE_DOT)) && [[ ${X_NAME[$i]} == .* ]] && continue
			if ((! SHOW_EX)); then
				((X_EXCL[i])) && continue
				[[ ${X_KB[$i]} == -2 ]] && continue
			fi
			x_row "$i"
			vis_name "${X_NAME[$i]}"
			nm=$VN
			[[ ${X_TYPE[$i]} == d ]] && nm+=/
			add_row "$i" "$nm" "$XS" "$XC" "$XA" "${X_NAME[$i]}"
		done
		;;
	2)
		for ((i = 0; i < ${#K_ID[@]}; i++)); do
			n=${K_KB[$i]}
			if [[ -z $n ]]; then
				st="…" code=d
			elif ((n < 0)); then
				st="?" code=d
			else
				kb_human "$n"
				st=$KBH code=d
				((n > 0)) && code=g
				((n >= 1048576)) && code=y
			fi
			kind_short "${K_KIND[$i]}"
			add_row "$i" "${K_LABEL[$i]}" "$st" "$code" "$KS" "${K_LABEL[$i]} ${K_ID[$i]} ${K_KIND[$i]} ${K_PATHS[$i]}"
		done
		;;
	3)
		for ((i = 0; i < ${#G_PATH[@]}; i++)); do
			((G_GONE[i])) && continue
			is_excluded "${G_PATH[$i]}" && continue
			n=$(((G_BYTES[i] + 1023) / 1024))
			kb_human "$n"
			code=g
			((n >= 1048576)) && code=y
			ext_of "${G_PATH[$i]}"
			vis_name "${G_PATH[$i]##*/}"
			add_row "$i" "$VN" "$KBH" "$code" "$EXT" "${G_PATH[$i]}"
		done
		;;
	4)
		for ((i = 0; i < ${#D_N[@]}; i++)); do
			((D_GONE[i])) && continue
			kb_human "${D_WASTE[$i]}"
			code=g
			((D_WASTE[i] >= 1048576)) && code=y
			nm=${D_PATHS[$i]%%"$US"*}
			vis_name "${nm##*/}"
			add_row "$i" "$VN" "$KBH" "$code" "x${D_N[$i]}" "${D_PATHS[$i]//$US/ }"
		done
		;;
	5)
		for ((i = 0; i < ${#HO_PATH[@]}; i++)); do
			kb_human "${HO_KB[$i]}"
			code=g
			((HO_KB[i] >= 1048576)) && code=y
			held_first "$i"
			vis_name "${HO_PATH[$i]##*/}"
			add_row "$i" "$VN" "$KBH" "$code" "$HFP" "${HO_PATH[$i]} ${HO_BY[$i]//$US/ }"
		done
		;;
	7)
		for ((i = 0; i < ${#EN_N[@]}; i++)); do
			nm=${EN_PATH[$i]##*/}
			vis_name "${nm:-/}"
			n=""
			((EN_TOTAL > 0)) && n="$((EN_N[i] * 100 / EN_TOTAL))%"
			code=g
			((EN_N[i] >= 100000)) && code=y
			add_row "$i" "$VN/" "${EN_N[$i]}" "$code" "$n" "${EN_PATH[$i]}"
		done
		;;
	6)
		for ((i = 0; i < ${#RU_NAME[@]}; i++)); do
			rule_state "$i"
			add_row "$i" "${RU_NAME[$i]:-?}" "$RST" "$RDC" "${RU_DAYS[$i]}d" "${RU_LINE[$i]}"
		done
		;;
	esac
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

x_has_up() { # 0 when the explore folder has a parent worth showing
	[[ $X_DIR == / ]] && return 1
	[[ $OSK == win && $X_DIR =~ ^/[a-z]$ ]] && return 1
	return 0
}

x_parent() { # -> XPA, the explore folder's parent
	XPA=${X_DIR%/*}
	[[ -z $XPA ]] && XPA=/
}

item_key() { # sheet index -> IK, the item's identity for marks
	IK=""
	(($1 == 1 && $2 >= 0)) && IK=${X_NAME[$2]:-}
	IK=${IK// /$US}
}

# --- Detail pane ---------------------------------------------------------------
x_path() { # child index -> XP, its full path
	if [[ $X_DIR == / ]]; then XP="/${X_NAME[$1]}"; else XP="${X_DIR}/${X_NAME[$1]}"; fi
}

# --- Detail graphs ------------------------------------------------------------
# top_n ARRAY N -> TOP_ORD: indexes of the N largest positive values, largest
# first. One pass with a short insertion list; the result is cached per data
# set (TOP_KEY), so a folder of thousands of rows is ranked once per change,
# not once per frame.
TOP_KEY=""
TOP_ORD=()
top_n() {
	local ref="$1[@]" n=$2 k j m v cnt=0 key
	local -a vals=("${!ref}") tv=() ti=()
	key="$1:$n:${vals[*]-}"
	[[ $key == "$TOP_KEY" ]] && return 0
	m=${#vals[@]}
	for ((k = 0; k < m; k++)); do
		v=${vals[k]}
		[[ -n $v && $v != -* ]] || continue
		((v > 0)) || continue
		((cnt == n)) && ((v <= tv[cnt - 1])) && continue # two steps: bash 3.2 reads tv[-1] otherwise
		j=$cnt
		((cnt < n)) && cnt=$((cnt + 1))
		((j >= n)) && j=$((n - 1))
		while ((j > 0)) && ((tv[j - 1] < v)); do
			tv[j]=${tv[j - 1]}
			ti[j]=${ti[j - 1]}
			j=$((j - 1))
		done
		tv[j]=$v
		ti[j]=$k
	done
	TOP_KEY=$key
	TOP_ORD=(${ti[@]+"${ti[@]:0:cnt}"})
}

top_bars() { # title array sel kind : bars of the 6 largest (kind x/k/g), the selection in accent
	# x = folder entries (X_KB, KB), k = caches (K_KB, KB), g = large files
	# (G_BYTES, bytes). The selection takes the last bar when it is not
	# among the largest, so the pane always shows where it stands.
	local k kb nm code in=0
	local -a items=() ord
	top_n "$2" 6
	ord=(${TOP_ORD[@]+"${TOP_ORD[@]}"})
	((${#ord[@]} > 1)) || return 0
	for k in "${ord[@]}"; do ((k == $3)) && in=1; done
	((in)) || ord[${#ord[@]} - 1]=$3
	for k in "${ord[@]}"; do
		case $4 in
		x) kb=${X_KB[$k]:-0} nm=${X_NAME[$k]} ;;
		k) kb=${K_KB[$k]:-0} nm=${K_LABEL[$k]} ;;
		g) kb=$(((G_BYTES[k] + 1023) / 1024)) nm=${G_PATH[$k]##*/} ;;
		esac
		[[ $kb == -* || -z $kb ]] && kb=0
		kb_human "$kb"
		code=c
		((k == $3)) && code=a
		items+=("$nm|$kb|$KBH|$code")
	done
	det_sub "$1"
	det_bars 0 "${items[@]}"
}

det_volume() {
	local i=$1 code=g vc
	((V_PCT[i] >= 85)) && code=y
	((V_PCT[i] >= 95)) && code=r
	det_head "${V_SHOW[$i]}"
	det_state "$code" "${V_PCT[$i]}% used"
	det_meter_row used "${V_PCT[$i]}" "${V_PCT[$i]} %"
	kb_human "${V_KB[$i]}"
	det_field size "$KBH"
	kb_human "${V_USED[$i]}"
	det_field used "$KBH"
	kb_human "${V_FREE[$i]}"
	det_field free "$KBH"
	[[ -n ${V_FS[$i]} ]] && det_field type "${V_FS[$i]}"
	det_field device "${V_DEV[$i]}"
	det_field mount "${V_MNT[$i]}"
	[[ -n ${V_INO[$i]} ]] && det_field inodes "${V_INO[$i]}% used"
	case ${V_DAYS[$i]:-} in
	"") ;;
	0) det_field "full in" "less than a day" ;;
	*) det_field "full in" "${V_DAYS[$i]} days (+${V_RATE[$i]} % a day)" ;;
	esac
	if [[ -n ${V_QUOTA[$i]:-} ]]; then
		kb_human "${V_QUOTA[$i]%|*}"
		vc=$KBH
		kb_human "${V_QUOTA[$i]#*|}"
		det_field "your quota" "$vc of $KBH"
	fi
	[[ -n ${V_OPT[$i]} ]] && det_field options "${V_OPT[$i]}"
	((V_PCT[i] >= 95)) && DL+=("${RE}almost full — see CACHES and LARGE${R}")
	local uh fh k
	kb_human "${V_USED[$i]}"
	uh=$KBH
	kb_human "${V_FREE[$i]}"
	fh=$KBH
	det_stack space "used|${V_USED[$i]}|$code|$uh" "free|${V_FREE[$i]}|d|$fh"
	if ((${#V_PCT[@]} > 1)); then
		local -a items=()
		for ((k = 0; k < ${#V_PCT[@]} && k < 12; k++)); do
			vc=g
			((V_PCT[k] >= 85)) && vc=y
			((V_PCT[k] >= 95)) && vc=r
			((k == i)) && vc=a
			items+=("${V_SHOW[$k]}|${V_PCT[$k]}|${V_PCT[$k]} %|$vc")
		done
		det_sub "all volumes"
		det_bars 100 "${items[@]}"
	fi
	cta_mark
	dl_cta "$code" "${V_PCT[$i]}% used" "explore"
	dl_keys "O|storage" "I|count entries" "p|all filesystems" "J|jump" "R|re-measure"
}

det_child() {
	local i=$1 what
	if ((i < 0)); then
		x_parent
		home_short "$XPA"
		det_head ".."
		dl_wrap "$TX" "Up to $HSP"
		cta_mark
		dl_cta d "parent" "go up"
		dl_keys "Bksp|up" "J|jump"
		return
	fi
	x_row "$i"
	x_path "$i"
	case ${X_TYPE[$i]} in d) what=folder ;; f) what=file ;; l) what=link ;; *) what=other ;; esac
	vis_name "${X_NAME[$i]}"
	det_head "$VN"
	det_state "$XC" "$what · $XS"
	if [[ -n ${X_KB[$i]} ]] && ((X_KB[i] >= 0 && X_TOTAL > 0)); then
		det_meter_row share $((X_KB[i] * 100 / X_TOTAL)) "$((X_KB[i] * 100 / X_TOTAL)) %"
	fi
	[[ ${X_TYPE[$i]} != d ]] && det_field bytes "${X_BYTES[$i]}"
	grow_text "$i"
	[[ -n $GRL ]] && det_field change "$GRL"
	det_field modified "${X_MT[$i]}"
	vis_name "${X_LINK[$i]}"
	[[ -n $VN ]] && det_field target "$VN"
	home_short "$XP"
	vis_name "$HSP"
	det_field path "$VN"
	((X_PART[i])) && DL+=("${YE}some folders inside could not be read${R}")
	if ((X_EXCL[i])) || [[ ${X_KB[$i]} == -2 ]]; then
		DL+=("${DI}excluded — x includes it again${R}")
	fi
	top_bars "largest here" X_KB "$i" x
	cta_mark
	if [[ ${X_TYPE[$i]} == d ]]; then
		dl_cta "$XC" "$what" "open"
	else
		dl_cta "$XC" "$what" "view"
	fi
	dl_keys "d|delete" "x|exclude" "D|compare" "I|count entries" "W|owner" "O|file manager" "Bksp|up"
}

is_archive() { # name -> 0 for a format Z can extract (AK = tgz tar zip gz)
	AK=""
	case $1 in
	*.tar.gz | *.tgz | *.TAR.GZ | *.TGZ) AK=tgz ;;
	*.tar | *.TAR) AK=tar ;;
	*.zip | *.ZIP) AK=zip ;;
	*.gz | *.GZ) AK=gz ;;
	*) return 1 ;;
	esac
	return 0
}

det_cache() {
	local i=$1 n=${K_KB[$1]} code=d st rest p pk sz lbl=path
	if [[ -z $n ]]; then
		st="measuring…"
	elif ((n < 0)); then
		st="size unknown"
	else
		kb_human "$n"
		st=$KBH
		((n > 0)) && code=g
		((n >= 1048576)) && code=y
	fi
	det_head "${K_LABEL[$i]}"
	det_state "$code" "$st"
	case ${K_KIND[$i]} in
	cache) dl_wrap "$TX" "Regenerated on demand: safe to clear." ;;
	dl) dl_wrap "$TX" "Downloaded again when needed (can be large and slow)." ;;
	sys) dl_wrap "$TX" "System package cache: cleaning needs root." ;;
	browser) dl_wrap "$TX" "Close the browser first; it rebuilds its cache." ;;
	trash) dl_wrap "$TX" "Emptying the trash cannot be undone." ;;
	temp) dl_wrap "$TX" "Only entries older than 7 days are removed." ;;
	docker) dl_wrap "$TX" "Build cache only; images and volumes stay (docker tool)." ;;
	journal) dl_wrap "$TX" "Old journal files are vacuumed; recent logs stay." ;;
	esac
	rest=${K_PATHS[$i]}
	pk=${K_PKB[$i]}
	while [[ -n $rest ]]; do
		p=${rest%%;*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		sz=${pk%%;*}
		if [[ $pk == *";"* ]]; then pk=${pk#*;}; else pk=""; fi
		[[ $p == @* ]] && continue
		if [[ -n $sz && $sz != -1 ]]; then kb_human "$sz"; else KBH="…"; fi
		home_short "$p"
		det_field "$lbl" "$KBH  $HSP"
		lbl=""
	done
	clean_plan "$i"
	det_field clean "${CPT:-—}"
	top_bars "largest caches" K_KB "$i" k
	cta_mark
	dl_cta "$code" "$st" "clean"
	dl_keys "c|clean" "v|view" "R|re-measure"
}

det_large() {
	local i=$1 kb code=g
	kb=$(((G_BYTES[i] + 1023) / 1024))
	((kb >= 1048576)) && code=y
	kb_human "$kb"
	det_head "${G_PATH[$i]##*/}"
	det_state "$code" "$KBH"
	det_field bytes "${G_BYTES[$i]}"
	if [[ $LG_BY == "last read" && -n $LG_AGE ]]; then det_field read "${G_MT[$i]}"; else det_field modified "${G_MT[$i]}"; fi
	home_short "${G_PATH[$i]%/*}"
	det_field folder "$HSP"
	local sz=$KBH
	top_bars "largest files" G_BYTES "$i" g
	cta_mark
	dl_cta "$code" "$sz" "view"
	dl_keys "d|delete" "x|exclude" "H|sha256" "O|file manager" "f|filter" "S|min size"
}

det_dupe() {
	local i=$1 code=g rest p k=0 kb
	((D_WASTE[i] >= 1048576)) && code=y
	p=${D_PATHS[$i]%%"$US"*}
	det_head "${p##*/}"
	kb_human "${D_WASTE[$i]}"
	det_state "$code" "${D_N[$i]} copies · $KBH wasted"
	kb=$(((D_BYTES[i] + 1023) / 1024))
	kb_human "$kb"
	det_field each "$KBH (${D_BYTES[$i]} bytes)"
	rest=${D_PATHS[$i]}
	while [[ -n $rest ]]; do
		p=${rest%%"$US"*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*"$US"}; fi
		k=$((k + 1))
		home_short "$p"
		det_field "copy $k" "$HSP"
	done
	kb_human $(((D_BYTES[i] + 1023) / 1024))
	local need=$KBH
	kb_human "${D_WASTE[$i]}"
	det_stack space "kept|$(((D_BYTES[i] + 1023) / 1024))|g|$need" "wasted|${D_WASTE[$i]}|y|$KBH"
	dl_wrap "$DI" "Same size and checksum; compared byte by byte before one is removed."
	cta_mark
	dl_cta "$code" "${D_N[$i]} copies" "list"
	dl_keys "d|keep one" "S|min size" "R|search again"
}

det_held() {
	local i=$1 rest h pid nm us sv
	vis_name "${HO_PATH[$i]##*/}"
	det_head "$VN"
	kb_human "${HO_KB[$i]}"
	local sz=$KBH code=g
	((HO_KB[i] >= 1048576)) && code=y
	det_state "$code" "deleted · $sz still used"
	home_short "${HO_PATH[$i]}"
	det_field was "$HSP"
	det_field bytes "${HO_BYTES[$i]}"
	det_sub "held open by"
	rest=${HO_BY[$i]}
	while [[ -n $rest ]]; do
		h=${rest%%"$US"*}
		if [[ $h == "$rest" ]]; then rest=""; else rest=${rest#*"$US"}; fi
		read -r pid nm us sv <<<"$h"
		det_field "pid $pid" "$nm ($us)"
		[[ $sv == - ]] || det_field "" "$sv"
	done
	dl_wrap "$TX" "The space is free again when every program above has closed the file, which a restart of its service does."
	jump_to "$i"
	cta_mark
	dl_cta "$code" "$sz" "open $JT"
	dl_keys "O|$JT" "v|list" "S|as root" "R|look again"
}

det_entries() {
	local i=$1 k c
	local -a items=()
	vis_name "${EN_PATH[$i]##*/}"
	det_head "${VN:-/}"
	det_state g "${EN_N[$i]} entries"
	home_short "${EN_PATH[$i]}"
	vis_name "$HSP"
	det_field folder "$VN"
	((EN_TOTAL > 0)) && det_meter_row share $((EN_N[i] * 100 / EN_TOTAL)) "$((EN_N[i] * 100 / EN_TOTAL)) % of $EN_TOTAL"
	for ((k = 0; k < ${#EN_N[@]} && k < 6; k++)); do
		vis_name "${EN_PATH[$k]##*/}"
		c=g
		((k == i)) && c=a
		items+=("${VN//|/!}|${EN_N[$k]}|${EN_N[$k]}|$c")
	done
	det_sub "most entries"
	det_bars "${EN_N[0]}" "${items[@]}"
	dl_wrap "$DI" "Files, folders and links directly in it. Each one takes an inode, and a volume can run out of them with space left."
	cta_mark
	dl_cta g "${EN_N[$i]} entries" "open"
	dl_keys "R|count again" "J|other folder"
}

det_rule() {
	local i=$1
	rule_state "$i"
	vis_name "${RU_NAME[$i]}"
	det_head "$VN"
	det_state "$RDC" "$RST"
	if [[ -n ${RU_BAD[$i]} ]]; then
		dl_wrap "$RE" "${RU_BAD[$i]}"
		det_field line "${RU_LINE[$i]}"
	else
		home_short "${RU_DIR[$i]}"
		det_field folder "$HSP"
		det_field files "${RU_PAT[$i]}"
		det_field age "${RU_DAYS[$i]} days"
		det_field "at most" "${RU_MAXN[$i]} files, ${RU_MAXS[$i]}"
		[[ -n ${RU_WHY[$i]:-} ]] && dl_wrap "$RE" "${RU_WHY[$i]}"
		case ${RU_SC[$i]:-} in
		on) if [[ ${RU_TR[$i]} == ok ]]; then det_field schedule "on"; else dl_wrap "$YE" "It is scheduled, but it changed since you confirmed it: it removes nothing until t shows it to you again."; fi ;;
		off) det_field schedule "off" ;;
		esac
		det_sub "last run"
		if [[ -n ${RU_AGE[$i]:-} ]]; then
			ago_text "${RU_AGE[$i]}"
			det_field when "$AGO ago"
			if [[ ${RU_RC[$i]} == 0 ]]; then dl_wrap "$TX" "${RU_TXT[$i]}"; else dl_wrap "$YE" "${RU_TXT[$i]}"; fi
		else
			DL+=("${DI}never${R}")
		fi
	fi
	dl_wrap "$DI" "Age counts from the last change, move or unpacking. Links, other volumes, .ssh, .gnupg and .git are left alone."
	cta_mark
	dl_cta "$RDC" "$RST" "preview"
	dl_keys "c|clean now" "t|schedule" "e|edit" "d|delete rule" "v|what it removed"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	local t
	case $VIEW in
	0) if ((LOADED)); then DL+=("${DI}no volumes${R}"); else DL+=("${DI}reading volumes…${R}"); fi ;;
	1)
		home_short "$X_TARGET"
		case $X_STATE in
		none | listing) DL+=("${DI}reading ${HSP}…${R}") ;;
		error) dl_wrap "$RE" "$X_ERR: $HSP" ;;
		*) DL+=("${DI}empty folder${R}") ;;
		esac
		DL+=("")
		dl_keys "J|jump" "Bksp|up"
		;;
	2)
		DL+=("${DI}no known caches here${R}")
		DL+=("")
		dl_wrap "$TX" "Add your own in caches.local.conf (same format as the table in run.sh)."
		;;
	3)
		lg_filter_text
		home_short "${LG_ROOT:-$X_TARGET}"
		t=$HSP
		case $LG_STATE in
		running) dl_wrap "$TX" "Searching $t for files ${LGF}… found $LG_FOUND so far." ;;
		*) dl_wrap "$TX" "No files $LGF under $t." ;;
		esac
		DL+=("")
		dl_keys "f|filter" "S|min size" "R|search again" "J|other folder"
		;;
	4)
		hum "$DUPE_KB"
		home_short "${DP_ROOT:-$X_TARGET}"
		t=$HSP
		case $DP_STATE in
		running) dl_wrap "$TX" "Looking for duplicates over $HU under $t: ${DP_STAGE}…" ;;
		*) dl_wrap "$TX" "No duplicate files over $HU under $t." ;;
		esac
		DL+=("")
		dl_keys "S|min size" "R|search again" "J|other folder"
		;;
	5)
		if [[ $HELD_STATE != done ]]; then
			dl_wrap "$TX" "Looking for deleted files that a program still has open…"
		elif [[ -n $HELD_WHY ]]; then
			dl_wrap "$TX" "$HELD_WHY."
		else
			dl_wrap "$TX" "No deleted file holds space here."
			if [[ -z $HELD_AS && ${EUID:-1} != 0 ]]; then
				DL+=("")
				dl_wrap "$DI" "Only your own programs were looked at. Root sees all of them."
				dl_keys "S|as root"
			fi
		fi
		;;
	7)
		home_short "${EN_ROOT:-$X_TARGET}"
		if [[ $EN_STATE == done ]]; then dl_wrap "$TX" "Nothing could be counted below $HSP."; else dl_wrap "$TX" "Counting files and folders below ${HSP}…"; fi
		DL+=("")
		dl_keys "J|other folder"
		;;
	6)
		dl_wrap "$TX" "A rule removes old files below one folder: a pattern, an age, and limits. You see every file before it goes, and can let it run on a schedule after that."
		DL+=("")
		dl_keys "i|new rule"
		;;
	esac
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $VIEW in
	0) det_volume "$GI" ;;
	1) det_child "$GI" ;;
	2) det_cache "$GI" ;;
	3) det_large "$GI" ;;
	4) det_dupe "$GI" ;;
	5) det_held "$GI" ;;
	7) det_entries "$GI" ;;
	6) det_rule "$GI" ;;
	esac
	det_trim "${1:-0}"
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=open
	if ! sel_gi; then
		PRIM=refresh
		return
	fi
	case $VIEW in
	0) PRIM=explore ;;
	1)
		if ((GI < 0)); then
			PRIM=up
		elif [[ ${X_TYPE[$GI]} == d ]]; then
			PRIM=open
		else
			PRIM=view
		fi
		;;
	2) PRIM=clean ;;
	3) PRIM=view ;;
	4) PRIM="list copies" ;;
	5)
		jump_to "$GI"
		PRIM="open $JT"
		;;
	7) PRIM=open ;;
	6) PRIM=preview ;;
	esac
}

# --- Sheet-layer hooks ----------------------------------------------------------
sheet_keys() {
	case $VIEW in
	0) KK=("O|storage" "I|entries" "p|all fs" "J|jump" "R|re-measure") ;;
	1)
		KK=("d|delete" "Bksp|up" "J|jump" "x|exclude" "O|open" "v|view" "B|bookmark" "R|re-measure" "X|excluded")
		((${#CLIP[@]})) && KK+=("P|paste")
		KK+=("i|new" "n|rename" "y|copy" "m|move" "e|edit" "Space|mark" "z|archive" "C|duplicate" "A|mode" "W|owner" "D|compare" "H|sha256" "I|entries")
		;;
	2) KK=("c|clean" "v|view" "R|re-measure") ;;
	3) KK=("d|delete" "f|filter" "S|min size" "x|exclude" "R|search" "O|open" "v|view") ;;
	4) KK=("d|keep one" "S|min size" "R|search" "v|view") ;;
	5) KK=("O|open tool" "S|as root" "v|view" "R|look again") ;;
	7) KK=("J|jump" "R|count again") ;;
	6) KK=("i|new" "c|clean" "t|schedule" "e|edit" "d|delete" "v|log" "R|check again") ;;
	esac
}

sheet_legend() {
	case $VIEW in
	0)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} over 85%  ${R}${RE}●${R}${DI} over 95%${R}"
		ST_P="  ● ok  ● over 85%  ● over 95%"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} folder  ${R}${DI}○ file  ${R}${YE}●${R}${DI} partly unreadable${R}"
		ST_P="  ● folder  ○ file  ● partly unreadable"
		;;
	7)
		ST_C="  ${GR}●${R}${DI} folder  ${R}${YE}●${R}${DI} over 100000 entries${R}"
		ST_P="  ● folder  ● over 100000 entries"
		;;
	6)
		ST_C="  ${GR}●${R}${DI} scheduled  ${R}${DI}○ by hand  ${R}${YE}●${R}${DI} look  ${R}${RE}●${R}${DI} refused${R}"
		ST_P="  ● scheduled  ○ by hand  ● look  ● refused"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} cache  ${R}${YE}●${R}${DI} over 1G  ${R}${DI}○ empty / unknown${R}"
		ST_P="  ● cache  ● over 1G  ○ empty / unknown"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} file  ${R}${YE}●${R}${DI} over 1G${R}"
		ST_P="  ● file  ● over 1G"
		;;
	esac
}

sheet_counts() {
	local i t=0
	case $VIEW in
	0)
		for ((i = 0; i < ${#V_MNT[@]}; i++)); do
			((V_PSEUDO[i] && ! SHOW_PSEUDO)) || t=$((t + V_FREE[i]))
		done
		kb_human "$t"
		CNP="${COUNT} volumes  ·  ${KBH} free"
		;;
	1)
		if ((X_TOTAL >= 0)); then kb_human "$X_TOTAL"; else KBH="…"; fi
		CNP="${#X_NAME[@]} items  ·  ${KBH}"
		;;
	2)
		if [[ $CACHES_STATE == done ]]; then
			for ((i = 0; i < ${#K_KB[@]}; i++)); do
				[[ -n ${K_KB[$i]} ]] && ((K_KB[i] > 0)) && t=$((t + K_KB[i]))
			done
			kb_human "$t"
			CNP="${#K_ID[@]} caches  ·  ${KBH} reclaimable"
		else
			CNP="${#K_ID[@]} caches  ·  measuring…"
		fi
		;;
	3)
		for ((i = 0; i < ${#G_PATH[@]}; i++)); do
			((G_GONE[i])) || t=$((t + (G_BYTES[i] + 1023) / 1024))
		done
		kb_human "$t"
		CNP="${COUNT} files  ·  ${KBH}"
		((${#G_PATH[@]} >= LG_CAP)) && CNP+="  ·  + more"
		;;
	4)
		for ((i = 0; i < ${#D_N[@]}; i++)); do ((D_GONE[i])) || t=$((t + D_WASTE[i])); done
		kb_human "$t"
		CNP="${COUNT} groups  ·  ${KBH} wasted"
		((${#D_N[@]} >= DP_CAP)) && CNP+="  ·  + more"
		;;
	5)
		for ((i = 0; i < ${#HO_KB[@]}; i++)); do t=$((t + HO_KB[i])); done
		kb_human "$t"
		CNP="${COUNT} files  ·  ${KBH} held"
		[[ $HELD_AS == root || ${EUID:-1} == 0 ]] || CNP+="  ·  your programs only"
		;;
	7) CNP="${EN_TOTAL} entries in all" ;;
	6) CNP="${COUNT} rules" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local p=$X_TARGET m
	case $VIEW in
	3) p=${LG_ROOT:-$X_TARGET} ;;
	4) p=${DP_ROOT:-$X_TARGET} ;;
	7) p=${EN_ROOT:-${EN_WANT:-$X_TARGET}} ;;
	esac
	home_short "$p"
	p=$HSP
	if ((VIEW == 3)) && [[ -n $LG_AGE$LG_EXT ]]; then
		lg_filter_text
		p+=", $LGF"
	fi
	m=$(($1 / 2 - 6))
	((m < 8)) && m=8
	((${#p} > m)) && p="…${p:$((${#p} - m + 1))}"
	H2P="in $p"
	H2="${DI}in ${R}${TX}${p}${R}"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
		return
	fi
	case $VIEW in
	0) EMSG="reading volumes…" ;;
	1) if [[ $X_STATE == done ]]; then EMSG="empty folder — Bksp goes up"; else EMSG="reading the folder…"; fi ;;
	2) EMSG="no known caches here" ;;
	3) if [[ $LG_STATE == running ]]; then EMSG="searching for large files…"; else EMSG="no large files — S lowers the bar"; fi ;;
	4) if [[ $DP_STATE == running ]]; then EMSG="looking for duplicates…"; else EMSG="no duplicates found"; fi ;;
	5) if [[ $HELD_STATE == done ]]; then EMSG=${HELD_WHY:-no deleted file holds space here}; else EMSG="looking for deleted files that are still open…"; fi ;;
	7) if [[ $EN_STATE == done ]]; then EMSG="nothing counted"; else EMSG="counting entries…"; fi ;;
	6) EMSG="no cleanup rules yet — i makes one" ;;
	esac
}

NEXT_DIR=""
on_return() { # after term_close: open a folder, or rerun what an action changed
	local d j
	if [[ -n $NEXT_DIR ]]; then
		d=$NEXT_DIR
		NEXT_DIR=""
		((SHEET == 1)) || set_sheet 1
		go_dir "$d"
	fi
	if [[ -n $RET_JOB ]]; then
		j=$RET_JOB
		RET_JOB=""
		want_job "$j"
	fi
	build_list
}

RMC='rm -rf -- "$1"/* "$1"/.[!.]* "$1"/..?*'

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	w_root)
		writable "$2" || pre=${SUDO:+sudo }
		shift 2
		;;
	wcmd) shift ;; # MSYS path conversion off: not part of the command
	sc_cron_put) # tag schedule command
		SHOWN="crontab: add the line  $3 $4 # $2"
		return
		;;
	sc_win_put) # tag tr args...
		SHOWN="schtasks /Create /F ${*:4} /TN $2 /TR $3"
		return
		;;
	sc_remove)
		sc_backend
		if [[ $SC_BE == schtasks ]]; then SHOWN="schtasks /Delete /F /TN $2"; else SHOWN="crontab: remove the line ending in  # $2"; fi
		return
		;;
	esac
	if [[ $1 == sh && $2 == -c && $3 == "$RMC" ]]; then
		SHOWN="${pre}rm -rf -- '$5'/* (everything inside)"
		return
	fi
	if [[ $1 == sh && $2 == -c && $3 == "$ZIPC" ]]; then
		cmd_label cd "$5"
		w=$SHOWN
		shift 5
		cmd_label zip -qr "$@"
		SHOWN="${pre}${w} && ${SHOWN}"
		return
	fi
	if [[ $1 == sh && $2 == -c && $3 == *'gzip -dc'* ]]; then
		cmd_label gzip -dc -- "$5"
		w=$SHOWN
		cmd_label x "$6"
		SHOWN="${pre}${w} > ${SHOWN#x }"
		return
	fi
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\(\)]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}7${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R} ${DI}/${R} ${B}R${R}          refresh / measure again"
		""
		"${A}volumes${R}        ${B}Enter${R} explore ${DI}·${R} ${B}O${R} storage ${DI}·${R} ${B}I${R} count entries ${DI}·${R} ${B}p${R} all"
		"${A}explore${R}        ${B}Enter${R} open ${DI}·${R} ${B}Bksp${R} up ${DI}·${R} ${B}J${R} jump to a path"
		"               ${B}d${R} delete ${DI}(trash first)${R} ${DI}·${R} ${B}x${R} exclude ${DI}·${R} ${B}X${R} show excluded"
		"               ${B}O${R} file manager ${DI}·${R} ${B}v${R} view"
		"${A}caches${R}         ${B}c${R} ${DI}/${R} ${B}Enter${R} clean with the tool's own command"
		"${A}large${R} ${DI}·${R} ${A}dupes${R}  search the EXPLORE folder ${DI}·${R} ${B}S${R} min size ${DI}·${R} ${B}+${R} find more"
		"               ${B}d${R} delete ${DI}/${R} keep one copy (checked with cmp) ${DI}·${R} ${B}f${R} filter large"
		"${A}held${R}           deleted but open ${DI}·${R} ${B}O${R} restart its owner ${DI}·${R} ${B}S${R} as root"
		"${A}rules${R}          ${B}Enter${R} preview, clean ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}t${R} schedule ${DI}·${R} ${B}v${R} log"
		"${A}files${R}          ${B}Enter${R} open ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}C${R} duplicate"
		"               ${B}Space${R} mark ${DI}·${R} ${B}a${R} all ${DI}·${R} ${B}y${R} copy ${DI}·${R} ${B}m${R} move ${DI}·${R} ${B}P${R} paste here"
		"               ${B}d${R} delete ${DI}·${R} ${B}A${R} chmod ${DI}·${R} ${B}z${R} archive ${DI}·${R} ${B}Z${R} extract"
		"               ${B}.${R} hidden ${DI}·${R} ${B}W${R} owner ${DI}·${R} ${B}D${R} compare ${DI}·${R} ${B}H${R} sha256 ${DI}·${R} ${B}Y${R} path"
		"${A}folders${R}        ${B}J${R} jump ${DI}(bookmark numbers)${R} ${DI}·${R} ${B}B${R} bookmark"
		"${A}never${R}          /, ~, mount points, system folders, this toolbox"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch"
		""
	)
	help_box
}

# --- Safety ---------------------------------------------------------------------
real_dir() { # folder -> RD, its physical path; 1 when it cannot be resolved
	# `cd -P` in this shell and back, like TOOLBOX_ROOT above: guard_path calls
	# this 2-3 times per item, and a $(...) subshell is a fork (0.25-1.2 s on
	# Windows), so a 10-item move used to freeze the UI for seconds.
	local here=$PWD back=$OLDPWD
	RD=""
	if [[ -d $here && -x $here ]]; then
		CDPATH='' cd -P -- "$1" 2>/dev/null || return 1
		RD=$PWD
		CDPATH='' cd -- "$here" 2>/dev/null
		OLDPWD=$back
	else # no way back from here: resolve it in a subshell (one fork)
		RD=$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P) || return 1
	fi
	[[ -n $RD ]]
}

guard_path() { # path -> 0 when d may delete it, else GUARD_WHY
	# Windows and (by default) macOS ignore case in file names, and `cd -P`
	# keeps the case that was typed: /c/windows is C:\Windows. So every
	# comparison in the guard ignores case there.
	local rc nc=0
	if [[ $OSK == win || $OSK == mac ]]; then
		shopt -q nocasematch || nc=1
		shopt -s nocasematch
	fi
	guard_path_in "$1"
	rc=$?
	((nc)) && shopt -u nocasematch
	return $rc
}

guard_path_in() { # guard_path's checks (case rules set by the caller)
	local p=$1 r d b h e i
	GUARD_WHY=""
	[[ $p == /* ]] || {
		GUARD_WHY="not an absolute path"
		return 1
	}
	[[ -e $p || -L $p ]] || {
		GUARD_WHY="${p##*/} no longer exists"
		return 1
	}
	d=${p%/*}
	b=${p##*/}
	[[ -z $d ]] && d=/
	real_dir "$d" || {
		GUARD_WHY="cannot resolve ${d}"
		return 1
	}
	d=$RD
	if [[ -d $p && ! -L $p ]]; then
		real_dir "$p" || return 1
		r=$RD
	else
		r="${d%/}/$b"
	fi
	h=""
	[[ -n ${HOME:-} ]] && real_dir "$HOME" && h=$RD
	if [[ $r == / || $r =~ ^/[A-Za-z]$ || $r =~ ^/cygdrive(/[A-Za-z])?$ ]]; then
		GUARD_WHY="$r is a filesystem root"
		return 1
	fi
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		if [[ $r == "${V_MNT[$i]}" || $r == "${V_GO[$i]}" ]]; then
			GUARD_WHY="$r is a mount point"
			return 1
		fi
		# rm -rf does not stop at a filesystem boundary.
		if [[ ${V_MNT[$i]} == "$r"/* || ${V_GO[$i]} == "$r"/* ]]; then
			GUARD_WHY="${r##*/} holds a mount point (${V_MNT[$i]})"
			return 1
		fi
	done
	for e in ${MNT_ALL[@]+"${MNT_ALL[@]}"}; do # df leaves out a second mount of one file system
		if [[ $e == "$r" || $e == "$r"/* ]]; then
			GUARD_WHY="$r is or holds a mount point ($e)"
			return 1
		fi
	done
	if [[ -n $h ]] && [[ $r == "$h" || $h == "$r"/* ]]; then
		GUARD_WHY="that is your home folder (or above it)"
		return 1
	fi
	if [[ -n $TOOLBOX_ROOT ]] && [[ $r == "$TOOLBOX_ROOT" || $r == "$TOOLBOX_ROOT"/* || $TOOLBOX_ROOT == "$r"/* ]]; then
		GUARD_WHY="that is (or holds) this toolbox"
		return 1
	fi
	if [[ -n $h ]]; then
		for e in "${HOME_MAIN[@]}"; do
			if [[ $r == "$h/$e" ]]; then
				GUARD_WHY="~/$e is one of your main folders — delete inside it instead"
				return 1
			fi
		done
		for e in .ssh .gnupg; do
			if [[ $r == "$h/$e" || $r == "$h/$e"/* ]]; then
				GUARD_WHY="~/$e holds keys and is never deleted here"
				return 1
			fi
		done
	fi
	# Temp folders are fair game below their top (the checks above still apply).
	case $r in
	/tmp/?* | /var/tmp/?* | /private/tmp/?* | /private/var/tmp/?* | /private/var/folders/*/*/?*) return 0 ;;
	esac
	for e in /bin /boot /dev /etc /lib /lib32 /lib64 /libx32 /proc /root /run /sbin /sys /usr /snap \
		/var /System /Library /private /mingw32 /mingw64 /cygdrive/c/Windows; do
		if [[ $r == "$e" || $r == "$e"/* ]]; then
			GUARD_WHY="$e is a system folder"
			return 1
		fi
	done
	if [[ $OSK == win ]]; then
		case $r in
		/[A-Za-z]/Windows | /[A-Za-z]/Windows/* | "/"[A-Za-z]"/Program Files"* | /[A-Za-z]/ProgramData | \
			/[A-Za-z]/ProgramData/* | '/'[A-Za-z]'/$Recycle.Bin'* | "/"[A-Za-z]"/System Volume Information"* | \
			/[A-Za-z]/Recovery | /[A-Za-z]/Recovery/* | /[A-Za-z]/Users | /[A-Za-z]/Users/Public | /[A-Za-z]/Users/Default)
			GUARD_WHY="$r is a Windows system folder"
			return 1
			;;
		esac
	fi
	for e in /home /Users /Applications /Volumes /mnt /media /opt /srv /tmp; do
		if [[ $r == "$e" ]]; then
			GUARD_WHY="$e itself is shared — delete inside it instead"
			return 1
		fi
	done
	return 0
}

safe_clean_path() { # folder -> 0 when its contents may be removed as a cache
	local rc nc=0      # case rules as in guard_path
	if [[ $OSK == win || $OSK == mac ]]; then
		shopt -q nocasematch || nc=1
		shopt -s nocasematch
	fi
	safe_clean_in "$1"
	rc=$?
	((nc)) && shopt -u nocasematch
	return $rc
}

safe_clean_in() { # safe_clean_path's checks
	local r h e t=""
	[[ -d $1 && ! -L $1 ]] || return 1
	real_dir "$1" || return 1
	r=$RD
	h=""
	[[ -n ${HOME:-} ]] && real_dir "$HOME" && h=$RD
	if [[ $OSK == win ]]; then
		[[ -n ${TEMP:-} ]] && upath "$TEMP" && real_dir "$UP" && t=$RD
	else
		real_dir "${TMPDIR:-/tmp}" && t=$RD
	fi
	[[ -n $t && $r == "$t" ]] && return 0
	case $r in
	/tmp | /var/tmp | /var/cache/?*) return 0 ;;
	esac
	[[ -n $h && $r == "$h"/*/* ]] || return 1
	for e in .cache .local/share .config Library/Caches "Library/Application Support" \
		AppData/Local AppData/Roaming AppData/LocalLow; do
		[[ $r == "$h/$e" ]] && return 1
	done
	return 0
}

trash_cmd() { # path -> TC (array) and TN (where it goes); 1 when there is no trash
	local p=$1 w k e
	TC=()
	TN=""
	case $OSK in
	win)
		command -v powershell.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1 || return 1
		w=$(cygpath -w -- "$p" 2>/dev/null) || return 1
		w=${w//\'/\'\'}
		k=File
		[[ -d $p && ! -L $p ]] && k=Directory
		TC=(powershell.exe -NoProfile -NonInteractive -Command
			"Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::Delete$k('$w','OnlyErrorDialogs','SendToRecycleBin')")
		TN="the Recycle Bin"
		;;
	mac)
		if command -v trash >/dev/null 2>&1; then
			TC=(trash "$p")
		elif command -v osascript >/dev/null 2>&1; then
			e=${p//\\/\\\\}
			e=${e//\"/\\\"}
			TC=(osascript -e "tell application \"Finder\" to delete POSIX file \"$e\"")
		else
			return 1
		fi
		TN="the Trash"
		;;
	*)
		if command -v gio >/dev/null 2>&1; then
			TC=(gio trash -- "$p")
		elif command -v trash-put >/dev/null 2>&1; then
			TC=(trash-put -- "$p")
		elif command -v trash >/dev/null 2>&1; then
			TC=(trash -- "$p")
		else
			return 1
		fi
		TN="the Trash"
		;;
	esac
	return 0
}

choose_removal() { # path big : (open terminal) -> CH t (trash) or D (delete); 1 = cancelled
	local p=$1 big=$2 a
	CH=""
	if trash_cmd "$p" && writable "${p%/*}"; then
		printf '  %sThe trash keeps it recoverable (%s).%s\n\n' "$DI" "$TN" "$R"
		ask a "  (t)rash it, (D)elete permanently, or (n)o? " n
		case $a in
		t | T) CH=t ;;
		D) CH=D ;;
		*) return 1 ;;
		esac
	else
		if writable "${p%/*}"; then
			printf '  %sNo trash command here (gio, trash-put, trash) — removal is permanent.%s\n\n' "$YE" "$R"
		else
			printf '  %sThe folder is not writable — removal is permanent and needs root.%s\n\n' "$YE" "$R"
		fi
		ask a "  Delete it permanently? [y/N] "
		[[ $a == [yY]* ]] || return 1
		CH=D
	fi
	if [[ $CH == D ]] && ((big)); then
		ask a "  It is large or not measured. Type yes to delete it for good: "
		[[ $a == yes ]] || return 1
	fi
	return 0
}

remove_path() { # path mode(t|D) : (open terminal) trash or delete -> 0 when it is gone
	local p=$1
	if [[ $2 == t ]]; then
		trash_cmd "$p" || return 1
		run_shown "${TC[@]}"
	else
		run_shown w_root "${p%/*}" rm -rf -- "$p"
	fi
	[[ -e $p || -L $p ]] && return 1
	return 0
}

# --- FILES: file operations (sheet 06) ---------------------------------------------
# Every change runs in the open terminal: the command is shown (run_shown), root
# is used only when the folder is not writable (w_root / as_root), and paths a
# change removes or moves away pass guard_path first.
explore_need() { # key : 0 when EXPLORE is showing a listed folder
	if ((SHEET != 1)); then
		not_here "$1" "file operations work on EXPLORE"
		return 1
	fi
	[[ $X_STATE == done && -n $X_DIR ]] && return 0
	toast "$1: the folder is still being read" "$YE"
	return 1
}

x_done() { # [name to select] : after a change, read EXPLORE again
	dir_changed "$X_DIR"
	X_WANT=${1:-}
	[[ -z $X_WANT ]] && sel_key && X_WANT=$SK2
	X_TARGET=$X_DIR
	MARKS=" "
	RET_JOB=explore
}

explore_targets() { # -> FT (indices): the marked entries, else the selection; 1 when none
	local i
	FT=()
	if [[ $MARKS != " " ]]; then
		for ((i = 0; i < ${#X_NAME[@]}; i++)); do
			IK=${X_NAME[$i]:-}
			IK=${IK// /$US}
			[[ $MARKS == *" $IK "* ]] && FT+=("$i")
		done
	fi
	if ((${#FT[@]} == 0)); then
		sel_gi && ((GI >= 0)) && FT=("$GI")
	fi
	((${#FT[@]} > 0))
}

ok_fname() { # name -> 0 when it can be one file name, else FNW (why not)
	FNW=""
	case $1 in
	"") FNW="the name is empty" ;;
	. | ..) FNW="$1 is not a name" ;;
	*/*) FNW="a name cannot hold /" ;;
	*$'\n'* | *$'\r'*) FNW="a name cannot hold a line break" ;;
	esac
	if [[ -z $FNW && $OSK == win ]]; then
		case $1 in
		*[\\:\*\?\"\<\>\|]*) FNW='Windows names cannot hold \ : * ? " < > |' ;;
		*. | *" ") FNW="Windows names cannot end in a dot or a space" ;;
		esac
	fi
	[[ -z $FNW ]]
}

keep_both() { # dir name -> KBN, a free name next to it: "name (copy).ext", "name (copy 2).ext"
	local d=$1 n=$2 b e="" i=1
	[[ $d == / ]] && d=""
	b=$n
	if [[ $n == ?*.* && ! -d $d/$n ]]; then
		b=${n%.*}
		e=".${n##*.}"
		if [[ $b == ?*.tar ]]; then
			e=".tar$e"
			b=${b%.tar}
		fi
	fi
	KBN="$b (copy)$e"
	while [[ -e $d/$KBN || -L $d/$KBN ]]; do
		i=$((i + 1))
		KBN="$b (copy $i)$e"
	done
}

dir_changed() { # folder : its size and listings are stale now
	memo_drop_up "$1"
	if [[ $X_DIR == "$1" && $JOB != explore ]]; then # EXPLORE reads it again when shown
		X_TARGET=$X_DIR
		X_STATE=none
	fi
}

fm_join() { # dir name -> FJ
	if [[ $1 == / ]]; then FJ="/$2"; else FJ="$1/$2"; fi
}

new_live() { # form hook
	form_off ed 1
	form_off to 1
	[[ $k == file ]] && form_off ed 0
	[[ $k == link ]] && form_off to 0
	return 0
}

new_check() { # form check -> p
	ok_fname "$n" || {
		form_bad n "$FNW"
		return 1
	}
	fm_join "$X_DIR" "$n"
	p=$FJ
	if [[ -e $p || -L $p ]]; then
		form_bad n "$n already exists"
		return 1
	fi
	[[ $k == link ]] || return 0
	if [[ -z $to || $to == *[[:cntrl:]]* ]]; then
		form_bad to "where does it point?"
		return 1
	fi
}

do_new() { # i : a new folder or an empty file here
	local k n p="" ed
	explore_need i || return
	home_short "$X_DIR"
	t_open "New — in $HSP"
	form_new
	form_add k create pick folder "" "folder|file|link"
	form_add n name text
	form_add to "points to" text "" "a full path, or one from this folder"
	form_add ed "open in editor" yn n
	form_run Create new_check new_live || {
		term_close "nothing created"
		return
	}
	if [[ $k == folder ]]; then
		run_shown w_root "$X_DIR" mkdir -- "$p"
	elif [[ $k == link ]]; then
		if [[ $to == /* ]]; then [[ -e $to ]]; else [[ -e ${X_DIR%/}/$to ]]; fi ||
			printf '  %s%s does not exist (yet): the link leads nowhere.%s\n\n' "$YE" "$to" "$R"
		run_shown w_root "$X_DIR" ln -s -- "$to" "$p"
	else
		run_shown w_root "$X_DIR" touch -- "$p"
	fi
	x_done "$n"
	if [[ ! -e $p && ! -L $p ]]; then
		term_close "could not create $n" "$RE"
		return
	fi
	[[ $k == file && $ed == y ]] && edit_file "$p"
	term_close "✔ created $k $n" "$GR"
}

do_rename() { # n : rename the selected entry
	local old new p q
	explore_need n || return
	sel_gi && ((GI >= 0)) || return
	old=${X_NAME[$GI]}
	x_path "$GI"
	p=$XP
	if ! guard_path "$p"; then
		toast "refused: $GUARD_WHY" "$RE"
		return
	fi
	t_open "Rename — $old"
	ask new "  new name " "$old"
	if [[ $new == "$old" ]]; then
		term_close "name unchanged"
		return
	fi
	if ! ok_fname "$new"; then
		printf '\n  %s%s — not renamed.%s\n' "$YE" "$FNW" "$R"
		term_close "not renamed: $FNW" "$YE"
		return
	fi
	fm_join "$X_DIR" "$new"
	q=$FJ
	if [[ -e $q || -L $q ]] && ! [[ $q -ef $p ]]; then
		printf '\n  %s%s already exists — not renamed.%s\n' "$YE" "$new" "$R"
		term_close "$new already exists" "$YE"
		return
	fi
	printf '\n'
	run_shown w_root "$X_DIR" mv -- "$p" "$q"
	memo_drop_down "$p"
	if [[ -e $q || -L $q ]] && ((RC == 0)); then
		x_done "$new"
		term_close "✔ renamed to $new" "$GR"
	else
		x_done "$old"
		term_close "could not rename $old" "$RE"
	fi
}

do_edit() { # e : open the selected file in the editor
	local p a
	explore_need e || return
	sel_gi && ((GI >= 0)) || return
	if [[ ${X_TYPE[$GI]} == d ]]; then
		toast "e edits files — Enter opens a folder" "$YE"
		return
	fi
	x_path "$GI"
	p=$XP
	t_open "Edit — ${X_NAME[$GI]}"
	if [[ -n ${X_BYTES[$GI]} && ${X_BYTES[$GI]} -gt 10485760 ]]; then
		kb_human $((X_BYTES[GI] / 1024))
		ask a "  It is $KBH — open it in the editor anyway? [y/N] "
		if [[ $a != [yY]* ]]; then
			term_close "not opened"
			return
		fi
	fi
	edit_file "$p"
	case $? in
	0)
		x_done "${X_NAME[$GI]}"
		term_close "✔ ${X_NAME[$GI]} saved" "$GR"
		;;
	1) term_close "${X_NAME[$GI]} unchanged" ;;
	*) term_close "could not open ${X_NAME[$GI]}" "$RE" ;;
	esac
}

do_duplicate() { # C : a copy next to each target ("name (copy).ext")
	local i n=0 bad=0 last=""
	explore_need C || return
	explore_targets || return
	home_short "$X_DIR"
	t_open "Duplicate — ${#FT[@]} item(s) in $HSP"
	for i in "${FT[@]}"; do
		x_path "$i"
		keep_both "$X_DIR" "${X_NAME[$i]}"
		fm_join "$X_DIR" "$KBN"
		if fm_xfer cp "$XP" "$FJ" 0; then
			n=$((n + 1))
			last=$KBN
		else
			bad=$((bad + 1))
		fi
	done
	x_done "$last"
	if ((bad)); then term_close "$n copied, $bad failed" "$RE"; else term_close "✔ $n copied" "$GR"; fi
}

do_clip() { # copy|move : put the targets on the file clipboard
	local i mode=$1 bad="" w=y
	[[ $mode == move ]] && w=m
	explore_need "$w" || return
	explore_targets || return
	CLIP=()
	for i in "${FT[@]}"; do
		x_path "$i"
		if [[ $mode == move ]] && ! guard_path "$XP"; then
			bad="${X_NAME[$i]}: $GUARD_WHY"
			continue
		fi
		CLIP+=("$XP")
	done
	if ((${#CLIP[@]} == 0)); then
		CLIP_MODE=""
		toast "refused — $bad" "$RE"
		build_list
		return
	fi
	CLIP_MODE=$mode
	MARKS=" "
	build_list
	w="copied"
	[[ $mode == move ]] && w="cut"
	if [[ -n $bad ]]; then
		toast "${#CLIP[@]} $w, skipped $bad" "$YE"
	else
		toast "${#CLIP[@]} item(s) $w — open a folder and press P" "$GR"
	fi
}

fm_xfer() { # cp|mv src dst merge(0|1) : copy or move with a progress line -> RC
	# merge=1: dst is an existing folder and src's contents go into it (a move
	# then removes src after a complete copy). Without root the command runs in
	# the background and the size written so far is shown each second; Ctrl-C
	# stops it, and a new copy that was cut short is removed again. When root
	# is needed the command runs as is (sudo may ask for a password).
	local op=$1 src=$2 dst=$3 merge=${4:-0} sd line tot=0 base=0 now pid stop=0 pct
	local -a cmd
	sd=${src%/*}
	[[ -z $sd ]] && sd=/
	if ((merge)); then cmd=(cp -Rp -- "$src/." "$dst"); elif [[ $op == mv ]]; then cmd=(mv -- "$src" "$dst"); else cmd=(cp -Rp -- "$src" "$dst"); fi
	if ! writable "$X_DIR" || { [[ $op == mv ]] && ! writable "$sd"; } || { ((merge)) && ! writable "$dst"; }; then
		run_shown as_root "${cmd[@]}"
		if ((RC == 0 && merge)) && [[ $op == mv ]]; then run_shown as_root rm -rf -- "$src"; fi
		return "$RC"
	fi
	cmd_label "${cmd[@]}"
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
	gate "${cmd[*]}" || {
		RC=1
		return 1
	}
	line=$(du -sk -- "$src" 2>/dev/null)
	tot=${line%%[[:space:]]*}
	[[ $tot =~ ^[0-9]+$ ]] || tot=0
	if ((merge)); then
		line=$(du -sk -- "$dst" 2>/dev/null)
		base=${line%%[[:space:]]*}
		[[ $base =~ ^[0-9]+$ ]] || base=0
	fi
	"${cmd[@]}" &
	pid=$!
	trap 'stop=1; kill "$pid" 2>/dev/null' INT
	while kill -0 "$pid" 2>/dev/null; do
		sleep 1
		kill -0 "$pid" 2>/dev/null || break
		line=$(du -sk -- "$dst" 2>/dev/null)
		now=${line%%[[:space:]]*}
		[[ $now =~ ^[0-9]+$ ]] || now=0
		now=$((now - base))
		((now < 0)) && now=0
		kb_human "$now"
		line=$KBH
		kb_human "$tot"
		pct=0
		((tot > 0)) && pct=$((now * 100 / tot))
		((pct > 100)) && pct=100
		printf '\r  %s%s of %s  (%d%%)  · Ctrl-C stops%s   ' "$DI" "$line" "$KBH" "$pct" "$R"
	done
	wait "$pid"
	RC=$?
	trap ':' INT
	((stop)) && RC=130
	act_log "$RC" "${cmd[*]}"
	printf '\r%60s\r' ''
	if ((stop)); then
		RC=130
		printf '  %s✖ stopped%s\n' "$YE" "$R"
		if ((! merge)) && [[ -e $src || -L $src ]] && [[ -e $dst || -L $dst ]]; then
			rm -rf -- "$dst" 2>/dev/null # only the new, unfinished copy (src is still whole)
			printf '  %sthe unfinished copy was removed%s\n' "$DI" "$R"
		fi
		((merge)) && printf '  %sthe folder was partly merged%s\n' "$YE" "$R"
		return "$RC"
	fi
	if ((RC == 0 && merge)) && [[ $op == mv ]]; then
		run_shown rm -rf -- "$src"
		return "$RC"
	fi
	if ((RC == 0)); then
		printf '  %s✔ done%s\n' "$GR" "$R"
	else
		printf '  %s✖ exited with code %s%s\n' "$RE" "$RC" "$R"
	fi
	return "$RC"
}

do_paste() { # P : copy or move the clipboard into this folder
	local src name dst all="" a n=0 bad=0 skip=0 last="" rs rd sd merge sdir ddir
	explore_need P || return
	if ((${#CLIP[@]} == 0)); then
		toast "the clipboard is empty — y copies, m moves" "$YE"
		return
	fi
	home_short "$X_DIR"
	t_open "Paste — ${#CLIP[@]} item(s) to ${CLIP_MODE} into $HSP"
	real_dir "$X_DIR" && rd=$RD || rd=$X_DIR
	for src in "${CLIP[@]}"; do
		name=${src##*/}
		fm_join "$X_DIR" "$name"
		dst=$FJ
		printf '  %s%s%s\n' "$B" "$name" "$R"
		if [[ ! -e $src && ! -L $src ]]; then
			printf '  %sno longer exists — skipped%s\n\n' "$YE" "$R"
			skip=$((skip + 1))
			continue
		fi
		if [[ -d $src && ! -L $src ]] && real_dir "$src"; then
			rs=$RD
			if [[ $rd == "$rs" || $rd == "$rs"/* ]]; then
				printf '  %sa folder cannot go inside itself — skipped%s\n\n' "$YE" "$R"
				skip=$((skip + 1))
				continue
			fi
		fi
		if [[ $CLIP_MODE == move ]] && ! guard_path "$src"; then
			printf '  %srefused: %s%s\n\n' "$RE" "$GUARD_WHY" "$R"
			skip=$((skip + 1))
			continue
		fi
		merge=0
		if [[ -e $dst || -L $dst ]]; then
			sdir=0 ddir=0
			[[ -d $src && ! -L $src ]] && sdir=1
			[[ -d $dst && ! -L $dst ]] && ddir=1
			if [[ $dst -ef $src ]]; then
				if [[ $CLIP_MODE == move ]]; then
					printf '  %salready here — skipped%s\n\n' "$DI" "$R"
					skip=$((skip + 1))
					continue
				fi
				a=k # a copy onto itself: always a second copy
			elif ((sdir != ddir)); then
				printf '  %sa file and a folder share the name — keeping both%s\n' "$YE" "$R"
				a=k
			elif [[ -n $all ]]; then
				a=$all
			elif ((sdir)); then
				printf '  %sfolder already here — merge copies its contents in; files with the same name are replaced%s\n' "$DI" "$R"
				ask a "  (m)erge, (k)eep both, (s)kip — capital = all the rest " k
			else
				ask a "  already here: (o)verwrite, (k)eep both, (s)kip — capital = all the rest " k
			fi
			case $a in
			K | O | S | M) all=$a ;;
			esac
			case $a in
			s | S)
				printf '  %sskipped%s\n\n' "$DI" "$R"
				skip=$((skip + 1))
				continue
				;;
			o | O | m | M)
				# "replace what has the same name": a folder is merged, a file replaced
				if ! guard_path "$dst"; then
					printf '  %srefused: %s%s\n\n' "$RE" "$GUARD_WHY" "$R"
					skip=$((skip + 1))
					continue
				fi
				if ((sdir)); then
					merge=1
				else
					run_shown w_root "$X_DIR" rm -f -- "$dst" || {
						bad=$((bad + 1))
						continue
					}
				fi
				;;
			*)
				keep_both "$X_DIR" "$name"
				fm_join "$X_DIR" "$KBN"
				dst=$FJ
				;;
			esac
		fi
		if [[ $CLIP_MODE == move ]]; then
			sd=${src%/*}
			[[ -z $sd ]] && sd=/
			fm_xfer mv "$src" "$dst" "$merge"
			memo_drop_down "$src"
			dir_changed "$sd"
		else
			fm_xfer cp "$src" "$dst" "$merge"
		fi
		if ((RC == 0)); then
			n=$((n + 1))
			last=${dst##*/}
		else
			bad=$((bad + 1))
		fi
		printf '\n'
	done
	[[ $CLIP_MODE == move ]] && CLIP=() CLIP_MODE=""
	x_done "$last"
	if ((bad)); then
		term_close "$n pasted, $bad failed, $skip skipped" "$RE"
	elif ((skip)); then
		term_close "$n pasted, $skip skipped" "$YE"
	else
		term_close "✔ $n pasted" "$GR"
	fi
}

CLIP_drop() { # path : forget it on the clipboard (it is gone)
	local c
	local -a keep=()
	for c in ${CLIP[@]+"${CLIP[@]}"}; do [[ $c == "$1" ]] || keep+=("$c"); done
	CLIP=(${keep[@]+"${keep[@]}"})
	((${#CLIP[@]})) || CLIP_MODE=""
}

ok_mode() { # chmod mode -> 0 when it is octal or symbolic
	[[ $1 =~ ^[0-7]{3,4}$ ]] && return 0
	[[ $1 =~ ^[ugoa]*[-+=][rwxXst]*(,[ugoa]*[-+=][rwxXst]*)*$ ]]
}

do_mode() { # A : permissions (chmod) of the targets
	local i m r="" dirs=0 n=0 bad=0 a
	explore_need A || return
	if [[ $OSK == win ]]; then
		toast "Windows keeps permissions in ACLs — chmod does not change them here" "$YE"
		return
	fi
	explore_targets || return
	t_open "Permissions — ${#FT[@]} item(s)"
	for i in "${FT[@]}"; do
		((1)) && printf '  %s  %s\n' "-" "${X_NAME[$i]}"
		[[ ${X_TYPE[$i]} == d ]] && dirs=1
	done
	printf '\n  %sOctal (644, 755) or symbolic (u+x, go-w, a=r).%s\n\n' "$DI" "$R"
	ask m "  new mode: "
	if ! ok_mode "$m"; then
		printf '\n  %s"%s" is not a mode — unchanged.%s\n' "$YE" "$m" "$R"
		term_close "permissions unchanged" "$YE"
		return
	fi
	if ((dirs)); then
		ask a "  Change everything inside the folders too (-R)? [y/N] "
		[[ $a == [yY]* ]] && r=-R
	fi
	printf '\n'
	for i in "${FT[@]}"; do
		x_path "$i"
		if [[ -n $r ]] && ! guard_path "$XP"; then
			printf '  %s✖ %s — %s%s\n' "$RE" "${X_NAME[$i]}" "$GUARD_WHY" "$R"
			bad=$((bad + 1))
			continue
		fi
		if [[ -O $XP ]]; then
			run_shown chmod $r "$m" -- "$XP"
		else
			run_shown as_root chmod $r "$m" -- "$XP"
		fi
		if ((RC == 0)); then n=$((n + 1)); else bad=$((bad + 1)); fi
	done
	x_done ""
	if ((bad)); then term_close "$n changed, $bad failed or refused" "$RE"; else term_close "✔ mode $m on $n item(s)" "$GR"; fi
}

ZIPC='cd "$1" && shift && exec zip -qr "$@"'

bt_find() { # -> BT, a bsdtar that reads and writes .zip ("" when none); BTW=1: a Windows program
	local t
	BT="" BTW=0
	if command -v bsdtar >/dev/null 2>&1; then
		BT=bsdtar
	elif [[ $OSK == win ]]; then # Windows 10 and later ship bsdtar as System32/tar.exe
		t=${SYSTEMROOT:-}
		if [[ -n $t ]]; then
			upath "$t"
			t=$UP
		else
			t=/c/Windows
		fi
		[[ -f $t/System32/tar.exe ]] && BT=$t/System32/tar.exe BTW=1
	else
		t=$(tar --version 2>/dev/null) # macOS and the BSDs: tar is bsdtar
		[[ $t == *bsdtar* ]] && BT=tar
	fi
	[[ -n $BT ]]
}

bt_run() { # args… : run bsdtar (BT, after bt_find); for the Windows tar.exe, absolute paths become Windows paths
	local a
	local -a v=()
	if ((BTW)); then
		for a in "$@"; do
			if [[ $a == /* ]]; then
				winpath "$a"
				v+=("$WP")
			else
				v+=("$a")
			fi
		done
		run_shown wcmd "$BT" ${v[@]+"${v[@]}"}
	else
		run_shown w_root "$X_DIR" "$BT" "$@"
	fi
}

do_archive() { # z : pack the targets into one archive here
	local i n def out p kind
	local -a names=()
	explore_need z || return
	explore_targets || return
	for i in "${FT[@]}"; do names+=("./${X_NAME[$i]}"); done
	if ((${#FT[@]} == 1)); then
		def="${X_NAME[${FT[0]}]}.tar.gz"
	else
		def="${X_DIR##*/}.tar.gz"
		[[ $def == .tar.gz ]] && def="archive.tar.gz"
	fi
	t_open "Archive — ${#FT[@]} item(s)"
	printf '  %sThe ending picks the format: .tar.gz / .tgz, .tar, .zip (zip or bsdtar).%s\n\n' "$DI" "$R"
	ask n "  archive name " "$def"
	if ! ok_fname "$n"; then
		printf '\n  %s%s — nothing packed.%s\n' "$YE" "$FNW" "$R"
		term_close "nothing packed: $FNW" "$YE"
		return
	fi
	case $n in
	*.tar.gz | *.tgz) kind=tgz ;;
	*.tar) kind=tar ;;
	*.zip) kind=zip ;;
	*)
		printf '\n  %sEnd the name in .tar.gz, .tgz, .tar or .zip — nothing packed.%s\n' "$YE" "$R"
		term_close "nothing packed: unknown ending" "$YE"
		return
		;;
	esac
	fm_join "$X_DIR" "$n"
	out=$FJ
	if [[ -e $out || -L $out ]]; then
		printf '\n  %s%s already exists — nothing packed.%s\n' "$YE" "$n" "$R"
		term_close "$n already exists" "$YE"
		return
	fi
	printf '\n'
	case $kind in
	tgz) run_shown w_root "$X_DIR" tar -czf "$out" -C "$X_DIR" "${names[@]}" ;;
	tar) run_shown w_root "$X_DIR" tar -cf "$out" -C "$X_DIR" "${names[@]}" ;;
	zip)
		if ! command -v zip >/dev/null 2>&1; then
			if bt_find; then
				bt_run -a -cf "$out" -C "$X_DIR" "${names[@]}"
			else
				printf '  %sNeither zip nor bsdtar is installed — use .tar.gz instead.%s\n' "$YE" "$R"
				term_close "no zip tool" "$YE"
				return
			fi
		elif ! writable "$X_DIR"; then
			printf '  %sThis folder is not writable — a zip is made only where you can write.%s\n' "$YE" "$R"
			term_close "not writable" "$YE"
			return
		else
			run_shown sh -c "$ZIPC" sh "$X_DIR" "$out" "${names[@]}"
		fi
		;;
	esac
	p=$RC
	if ((p)); then
		[[ -f $out ]] && rm -f -- "$out" 2>/dev/null # no half archive left behind
		x_done ""
		term_close "could not pack $n" "$RE"
		return
	fi
	x_done "$n"
	term_close "✔ packed ${#FT[@]} item(s) into $n" "$GR"
}

do_extract() { # Z : unpack the selected archive into a new folder (or file, for .gz)
	local p n base dest a
	explore_need Z || return
	sel_gi && ((GI >= 0)) || return
	x_path "$GI"
	p=$XP
	n=${X_NAME[$GI]}
	if ! is_archive "$n" || [[ ${X_TYPE[$GI]} == d ]]; then
		toast "Z extracts .tar.gz, .tgz, .tar, .zip and .gz files" "$YE"
		return
	fi
	case $AK in
	tgz)
		base=${n%.*}
		[[ $base == *.tar || $base == *.TAR ]] && base=${base%.*}
		;;
	*) base=${n%.*} ;;
	esac
	[[ -n $base ]] || base="$n.out"
	fm_join "$X_DIR" "$base"
	if [[ -e $FJ || -L $FJ ]]; then
		keep_both "$X_DIR" "$base"
		base=$KBN
	fi
	t_open "Extract — $n"
	if [[ $AK == gz ]]; then
		ask dest "  unpack into the file " "$base"
	else
		ask dest "  unpack into the new folder " "$base"
	fi
	if ! ok_fname "$dest"; then
		printf '\n  %s%s — nothing unpacked.%s\n' "$YE" "$FNW" "$R"
		term_close "nothing unpacked: $FNW" "$YE"
		return
	fi
	fm_join "$X_DIR" "$dest"
	dest=$FJ
	if [[ -e $dest || -L $dest ]]; then
		printf '\n  %s%s already exists — nothing unpacked.%s\n' "$YE" "${dest##*/}" "$R"
		term_close "${dest##*/} already exists" "$YE"
		return
	fi
	if [[ $AK == zip ]] && ! command -v unzip >/dev/null 2>&1 && ! bt_find; then
		printf '\n  %sNeither unzip nor bsdtar is installed.%s\n' "$YE" "$R"
		term_close "no unzip tool" "$YE"
		return
	fi
	printf '\n'
	if [[ $AK == gz ]]; then
		if writable "$X_DIR"; then
			run_shown sh -c 'gzip -dc -- "$1" > "$2"' sh "$p" "$dest"
		else
			run_shown as_root sh -c 'gzip -dc -- "$1" > "$2"' sh "$p" "$dest"
		fi
	else
		run_shown w_root "$X_DIR" mkdir -- "$dest" && case $AK in
		tgz) run_shown w_root "$X_DIR" tar -xzf "$p" -C "$dest" ;;
		tar) run_shown w_root "$X_DIR" tar -xf "$p" -C "$dest" ;;
		zip)
			if command -v unzip >/dev/null 2>&1; then
				run_shown w_root "$X_DIR" unzip -q "$p" -d "$dest"
			else
				bt_find && bt_run -xf "$p" -C "$dest"
			fi
			;;
		esac
	fi
	a=$RC
	x_done "${dest##*/}"
	if ((a)); then
		term_close "unpacking ${n} failed (exit $a)" "$RE"
	else
		term_close "✔ unpacked into ${dest##*/}" "$GR"
	fi
}

do_copy_path() { # Y : the selected entry's path on the clipboard
	local p
	sel_gi && ((GI >= 0)) || return
	x_path "$GI"
	p=$XP
	if ! declare -F ut_clip >/dev/null; then
		toast "copying needs lib/util.sh from the toolbox" "$YE"
		return
	fi
	home_short "$p"
	busy_note "copying $HSP…"
	if ut_clip "$p"; then
		toast "copied $HSP ($UT_CLIPW)" "$GR"
	else
		toast "no clipboard tool found" "$YE"
	fi
}

# --- HELD, ENTRIES, RULES and the file tools ----------------------------------------
jump_to() { # index -> JT : the tool that owns more of this row; JQ, the row to open there
	JT="" JQ=""
	case $VIEW in
	0)
		JT=storage JQ=${V_MNT[$1]}
		if [[ ${V_FS[$1]} == zfs ]]; then
			JQ=${V_DEV[$1]%%/*} # its pool
		elif [[ $OSK == win && ${V_DEV[$1]} == [A-Za-z]:* ]]; then
			JQ=${V_DEV[$1]:0:2}
		elif [[ ${V_DEV[$1]} == /dev/* && ${V_DEV[$1]} != /dev/root ]]; then JQ=${V_DEV[$1]##*/}; fi
		;;
	5)
		held_first "$1"
		case $HFS in
		docker:*) JT=docker JQ=${HFS#docker:} ;;
		*.service) JT=services JQ=${HFS%.service} ;;
		*) JT=proc JQ="$HFP $HFN" ;;
		esac
		;;
	esac
}

do_open_other() { # O : the tool that owns the row, or the folder in the file manager
	case $VIEW in
	0) sheet_jump "opens storage for a volume" ;;
	5)
		HELD_STATE=none # what is restarted there is no longer held
		sheet_jump "opens the tool that can restart the program"
		;;
	6) not_here O "there is nothing to open for a rule" ;;
	*) do_open_fm ;;
	esac
}

do_held_root() { # S on HELD : look at every process, through sudo -n
	if [[ $OSK == win || ${EUID:-1} == 0 ]]; then
		toast "every process is already looked at" "$DI"
		return
	fi
	if [[ -n $HELD_AS ]]; then
		HELD_AS=""
		toast "back to your own processes" "$DI"
	elif ! needs_sudo; then
		toast "sudo is not installed" "$RE"
		return
	else
		t_open "Look at every process"
		printf '  %sOnly root may see which files the programs of other users hold.%s\n\n' "$DI" "$R"
		if ! run_read sudo -v; then
			term_close "sudo failed: still your own processes" "$RE"
			return
		fi
		HELD_AS=root
		HELD_STATE=none
		RET_JOB=held
		term_close "looking as root; S again goes back" "$GR"
		return
	fi
	HELD_STATE=none
	want_job held
}

do_entries() { # I : the folders with the most entries below this volume or folder; on LARGE: and back
	local root=""
	case $VIEW in
	0)
		sel_gi || return
		root=${V_GO[$GI]}
		;;
	1)
		root=$X_DIR
		if sel_gi && ((GI >= 0)); then
			x_path "$GI"
			[[ -d $XP && ! -L $XP ]] && root=$XP
		fi
		;;
	3) ;;
	7)
		LG_ENT=0 SEL=0
		build_list
		lazy_job
		return
		;;
	*)
		not_here I "counts entries below a volume or a folder"
		return
		;;
	esac
	LG_ENT=1
	if [[ -n $root ]]; then
		EN_WANT=$root
		EN_STATE=none
	fi
	((SHEET == 3)) || set_sheet 3
	SEL=0
	build_list
	[[ $EN_STATE == none ]] && want_job entries
	return 0
}

ok_ext() { [[ $1 =~ ^[A-Za-z0-9_.+~-]+(,[A-Za-z0-9_.+~-]+)*$ ]]; } # "log,gz"

filter_check() { # form check
	size_arg "$sz" || [[ $sz == 0 ]] || {
		form_bad sz "a size like 500M, 2G or 100k; 0 for every size"
		return 1
	}
	[[ -z $ag || $ag =~ ^[1-9][0-9]{0,3}$ ]] || {
		form_bad ag "a number of days, or empty"
		return 1
	}
	ex=,${ex// /}
	ex=${ex//,./,}
	ex=${ex#,}
	[[ -z $ex ]] || ok_ext "$ex" || {
		form_bad ex "endings like log,gz,tar.gz, or empty"
		return 1
	}
}

filter_live() { # form hook
	FORM_NOTES=()
	[[ $by == "last read" ]] && form_note "Many systems do not record every read (noatime, relatime): a file that is read each day can look a day older, or never read at all."
	return 0
}

do_filter() { # f on LARGE : by size, age and ending
	local sz ag by ex
	((VIEW == 3)) || {
		not_here f "filters the files of LARGE"
		return
	}
	hum "$LARGE_KB"
	((LARGE_KB)) || HU=0
	t_open "Which files"
	form_new
	form_add sz "larger than" text "$HU" "500M, 2G, 100k; 0 = every size"
	form_add ag "older than days" text "$LG_AGE" "empty = any age"
	form_add by "age counts from" pick "$LG_BY" "" "last change|last read"
	form_add ex endings text "$LG_EXT" "log,gz; empty = all"
	form_run Search filter_check filter_live || {
		TERM_NOWAIT=1
		term_close "filter unchanged"
		return
	}
	LARGE_KB=0
	size_arg "$sz" && LARGE_KB=$SA
	LG_AGE=$ag LG_BY=$by LG_EXT=$ex
	LG_STATE=none
	TERM_NOWAIT=1
	term_close "searching again"
}

lg_filter_text() { # -> LGF, the filter in words
	hum "$LARGE_KB"
	LGF="over $HU"
	((LARGE_KB)) || LGF="of any size"
	[[ -n $LG_EXT ]] && LGF+=", .${LG_EXT//,/ .}"
	[[ -n $LG_AGE ]] || return 0
	if [[ $LG_BY == "last read" ]]; then LGF+=", not read for $LG_AGE days"; else LGF+=", unchanged for $LG_AGE days"; fi
}

do_hash() { # H : SHA-256 of the selected file, to the clipboard
	local p o
	local -a c=()
	case $VIEW in
	1)
		sel_gi && ((GI >= 0)) || return
		x_path "$GI"
		p=$XP
		;;
	3)
		sel_gi || return
		p=${G_PATH[$GI]}
		;;
	*)
		not_here H "the checksum is for a file on EXPLORE or LARGE"
		return
		;;
	esac
	[[ -f $p ]] || {
		toast "H: select a file" "$YE"
		return
	}
	if command -v sha256sum >/dev/null 2>&1; then
		c=(sha256sum)
	elif command -v shasum >/dev/null 2>&1; then
		c=(shasum -a 256)
	elif command -v openssl >/dev/null 2>&1; then
		c=(openssl dgst -sha256 -r)
	else
		toast "no sha256sum, shasum or openssl here" "$RE"
		return
	fi
	t_open "SHA-256 — ${p##*/}"
	act_status "reading ${p##*/}… (Ctrl-C stops)"
	if [[ -r $p ]]; then o=$("${c[@]}" <"$p" 2>/dev/null); else o=$(as_root "${c[@]}" "$p" 2>/dev/null); fi
	o=${o#\\}
	o=${o%%[[:space:]]*}
	if [[ ! $o =~ ^[0-9a-f]{64}$ ]]; then
		term_close "no checksum: stopped, or the file cannot be read" "$RE"
		return
	fi
	vis_name "$p"
	printf '  %s\n\n  %s%s%s\n' "$VN" "$B" "$o" "$R"
	if declare -F ut_clip >/dev/null && ut_clip "$o"; then term_close "SHA-256 copied ($UT_CLIPW)" "$GR"; else term_close "no clipboard tool found" "$YE"; fi
}

ok_owner() { # text -> 0 for USER, USER:GROUP or :GROUP
	[[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_.@-]*(:[A-Za-z0-9_][A-Za-z0-9_.@-]*)?$ || $1 =~ ^:[A-Za-z0-9_][A-Za-z0-9_.@-]*$ ]]
}

# Below a folder, from `ls -lnd`: files folders links hard-linked-files owner:group…
OWN_AWK='
$1 ~ /^[-dlbcps]/ {
	t = substr($1, 1, 1)
	if (t == "d") d++; else if (t == "l") l++; else { f++; if ($2 > 1) h++ }
	k = $3 ":" $4; if (!(k in s) && n < 5) { s[k] = 1; o = o " " k; n++ }
}
END { print f + 0, d + 0, l + 0, h + 0 o }'

do_owner() { # W : owner and group of the targets
	local i w dirs=0 n=0 bad=0 rec=0 f d l h o
	explore_need W || return
	if [[ $OSK == win ]]; then
		toast "Windows keeps owners in ACLs: chown does not change them here" "$YE"
		return
	fi
	explore_targets || return
	t_open "Owner — ${#FT[@]} item(s)"
	for i in "${FT[@]}"; do
		x_path "$i"
		vis_name "${X_NAME[$i]}"
		read -r _ _ o h _ <<<"$(LC_ALL=C ls -ld -- "$XP" 2>/dev/null)"
		printf '  -  %s  %s%s:%s%s\n' "$VN" "$DI" "$o" "$h" "$R"
		[[ ${X_TYPE[$i]} == d ]] && dirs=1
	done
	printf '\n  %sUSER, USER:GROUP or :GROUP, names or numbers.%s\n\n' "$DI" "$R"
	ask w "  new owner: "
	if ! ok_owner "$w"; then
		term_close "\"$w\" is not an owner; unchanged" "$YE"
		return
	fi
	if ((dirs)); then
		printf '\n'
		for i in "${FT[@]}"; do
			[[ ${X_TYPE[$i]} == d ]] || continue
			x_path "$i"
			act_status "counting ${X_NAME[$i]}… (Ctrl-C stops)"
			read -r f d l h o <<<"$(LC_ALL=C find "$XP" -xdev -exec ls -lnd -- {} + 2>/dev/null | LC_ALL=C awk "$OWN_AWK")"
			vis_name "${X_NAME[$i]}"
			printf '  %s holds %s files, %s folders, %s links; owned by %s\n' "$VN" "${f:-?}" "${d:-?}" "${l:-?}" "${o:-?}"
			((${h:-0})) && printf '  %s%s of the files have a second name (hard link), maybe elsewhere: it changes too.%s\n' "$YE" "$h" "$R"
		done
		printf '\n'
		confirm_extra "  Change everything inside the folders too? [y/N] " && rec=1
	fi
	printf '\n'
	for i in "${FT[@]}"; do
		x_path "$i"
		if ! guard_path "$XP"; then
			printf '  %s✖ %s — %s%s\n' "$RE" "${X_NAME[$i]}" "$GUARD_WHY" "$R"
			bad=$((bad + 1))
			continue
		fi
		# -h: a link itself, never what it points to. -P: no link is followed.
		if ((rec)) && [[ ${X_TYPE[$i]} == d ]]; then
			run_shown as_root chown -hRP "$w" -- "$XP"
		else
			run_shown as_root chown -h "$w" -- "$XP"
		fi
		if ((RC == 0)); then n=$((n + 1)); else bad=$((bad + 1)); fi
	done
	x_done ""
	if ((bad)); then term_close "$n changed, $bad failed or refused" "$RE"; else term_close "✔ owner $w on $n item(s)" "$GR"; fi
}

# --- Comparing two folders (D) -----------------------------------------------------
CMP_MAX=${DISK_CMP_MAX:-200000} # entries read per side
[[ $CMP_MAX =~ ^[1-9][0-9]{0,7}$ ]] || CMP_MAX=200000

# ls -ln lines of one side -> type TAB size or link target TAB name. A name that
# goes on after a line break gets "\n"; sockets, pipes and devices are type "o".
CMP_LIST_AWK='
function out() { if (have) print ty "\t" sz "\t" nm; have = 0 }
/^[-dlbcps][-rwxsStTlL]+[^ ]* +[0-9]+ / {
	out(); l = $0; ty = substr(l, 1, 1); sz = $5
	k = 8; if ($5 ~ /,$/) { k = 9; sz = $5 $6 }
	for (i = 0; i < k; i++) sub(/^[^ ]+ +/, "", l)
	sub(/^\.\//, "", l); nm = l; gsub(/\t/, "?", nm); have = 1
	if (ty == "l" && (i = index(nm, " -> "))) { sz = substr(nm, i + 4); nm = substr(nm, 1, i - 1) }
	else if (ty == "-") ty = "f"
	else if (ty != "d") ty = "o"
	if (ty == "d") sz = ""
	next
}
have { nm = nm "\\n" $0 }
END { out() }'

CMP_AWK='
BEGIN { FS = "\t" }
FILENAME == fa { ta[$3] = $1; sa[$3] = $2; next }
{
	if (!($3 in ta)) { print "B\t" $1 "\t" $2 "\t" $3; next }
	if (ta[$3] != $1) print "T\t" ta[$3] "\t" $1 "\t" $3
	else if (sa[$3] != $2) print (($1 == "l") ? "L" : "S") "\t" sa[$3] "\t" $2 "\t" $3
	else print "E\t" $1 "\t" $2 "\t" $3
	delete ta[$3]
}
END { for (p in ta) print "A\t" ta[p] "\t" sa[p] "\t" p }'

cmp_list() { # folder out : 0 complete, 1 cut at CMP_MAX, 2 stopped
	local n tmp=$2
	(
		CDPATH='' cd -- "$1" 2>/dev/null || exit 1
		LC_ALL=C find . -xdev ! -name . -exec ls -lnd -- {} + 2>/dev/null
	) | head -n "$((CMP_MAX + 1))" >"$tmp.raw"
	((PIPESTATUS[0] == 130)) && return 2
	n=$(wc -l <"$tmp.raw")
	LC_ALL=C awk "$CMP_LIST_AWK" "$tmp.raw" >"$tmp"
	((n <= CMP_MAX))
}

cmp_sums() { # a b names-file : D| lines for files that differ, U| for unreadable ones ; 1 = stopped
	local p
	while IFS= read -r p; do
		[[ -n $CMP_STOP ]] && return 1
		cmp -s -- "$1/$p" "$2/$p"
		case $? in
		0) ;;
		1) printf 'D\t\t\t%s\n' "$p" ;;
		*) if [[ -r $1/$p && -r $2/$p ]]; then return 1; else printf 'U\t\t\t%s\n' "$p"; fi ;;
		esac
	done <"$3"
}

cmp_part() { # file letter title : one block of the report
	local n
	n=$(LC_ALL=C grep -c "^$2$TAB" "$1")
	((n)) || return 0
	printf '\n%s (%s)\n' "$3" "$n"
	LC_ALL=C awk -F '\t' -v w="$2" '$1 == w {
		x = ""
		if (w == "S") x = "   " $2 " -> " $3 " bytes"
		if (w == "L") x = "   points to " $2 " -> " $3
		if (w == "T") x = "   " $2 " -> " $3
		if ((w == "A" || w == "B") && $2 == "f") x = "   " $3 " bytes"
		print "  " $4 (($2 == "d" && w != "T") ? "/" : "") x }' "$1" | LC_ALL=C sort | head -n 5000
}

cmp_report() { # a b result cut(0|1) contents-compared(0|1)
	local n d
	printf 'A  %s\nB  %s\n' "$1" "$2"
	(($4)) && printf '\nOnly the first %s entries of a side were read (DISK_CMP_MAX), so "only in" may be wrong.\n' "$CMP_MAX"
	cmp_part "$3" A "only in A"
	cmp_part "$3" B "only in B"
	cmp_part "$3" T "another type (f file, d folder, l link), A -> B"
	cmp_part "$3" S "another size, A -> B"
	cmp_part "$3" L "a link to somewhere else, A -> B"
	cmp_part "$3" D "same size, other content"
	cmp_part "$3" U "could not be read"
	n=$(LC_ALL=C grep -c "^E$TAB" "$3")
	d=$(LC_ALL=C grep -c "^[ABTSLDU]$TAB" "$3")
	printf '\n%s names with the same type and size on both sides, %s differences.\n' "$n" "$d"
	(($5)) || printf 'The contents were not compared.\n'
}

do_compare() { # D : what differs between two folders
	local a b="" p tmp cut=0 n kb sums=0 rc i
	explore_need D || return
	explore_targets || return
	x_path "${FT[0]}"
	a=$XP
	if ((${#FT[@]} == 2)); then
		x_path "${FT[1]}"
		b=$XP
	elif ((${#FT[@]} > 2)); then
		toast "D: mark two folders, or none and select one" "$YE"
		return
	fi
	if [[ ! -d $a || (-n $b && ! -d $b) ]]; then
		toast "D: select a folder (or mark two)" "$YE"
		return
	fi
	t_open "Compare — ${a##*/}"
	if ! bg_dir; then
		term_close "no folder for temporary files" "$RE"
		return
	fi
	if [[ -z $b ]]; then
		for ((i = 0; i < ${#BOOK[@]}; i++)); do
			home_short "${BOOK[$i]}"
			printf '  %s%3d%s  %s\n' "$A" $((i + 1)) "$R" "$HSP"
		done
		home_short "$X_DIR"
		printf '  %sThe other folder: a bookmark number, a full path, or a path relative to %s.%s\n\n' "$DI" "$HSP" "$R"
		ask p "  compare with: "
		if [[ $p =~ ^[0-9]+$ ]] && ((p >= 1 && p <= ${#BOOK[@]})); then p=${BOOK[$((p - 1))]}; fi
		[[ $p == "~" || $p == "~/"* ]] && p="$HOME${p#\~}"
		upath "$p"
		p=$UP
		[[ -n $p && $p != /* ]] && p="${X_DIR%/}/$p"
		if [[ -z $p || ! -d $p ]]; then
			term_close "not a folder: ${p:-nothing typed}" "$YE"
			return
		fi
		b=$p
	fi
	if [[ $a -ef $b ]]; then
		term_close "both are the same folder" "$YE"
		return
	fi
	tmp="$BG_DIR/cmp"
	for p in a b; do
		act_status "reading ${!p}… (Ctrl-C stops)"
		cmp_list "${!p}" "$tmp.$p"
		rc=$?
		if ((rc == 2)); then
			term_close "stopped" "$YE"
			return
		fi
		((rc)) && cut=1
	done
	LC_ALL=C awk -v fa="$tmp.a" "$CMP_AWK" "$tmp.a" "$tmp.b" >"$tmp"
	LC_ALL=C awk -F '\t' '$1 == "E" && $2 == "f" && $3 > 0 { print $4 }' "$tmp" >"$tmp.same"
	read -r n kb <<<"$(LC_ALL=C awk -F '\t' '$1 == "E" && $2 == "f" && $3 > 0 { n++; b += $3 } END { printf "%.0f %.0f\n", n, int((b + 1023) / 1024) }' "$tmp")"
	if ((n)) && command -v cmp >/dev/null 2>&1; then
		hum "$kb"
		printf '  %s files have the same name and size on both sides.\n\n' "$n"
		if confirm_extra "  Compare their contents too (up to $HU to read on each side)? [y/N] "; then
			act_status "comparing $n files… (Ctrl-C stops)"
			CMP_STOP=""
			trap 'CMP_STOP=1' INT
			if cmp_sums "$a" "$b" "$tmp.same" >>"$tmp"; then sums=1; else printf '  %sstopped: the contents are not compared completely%s\n' "$YE" "$R"; fi
			trap ':' INT
		fi
	fi
	page cmp_report "$a" "$b" "$tmp" "$cut" "$sums"
	term_close
}

# --- Cleanup rules: the screen ------------------------------------------------------
rules_reload() { # read rules.conf again; the job then asks the scheduler
	load_rules
	RU_SC=() RU_TR=() RU_AGE=() RU_RC=() RU_RN=() RU_RK=() RU_TXT=() RU_WHY=()
	RULES_STATE=none
}

save_rules() { # new-content : RULES_FILE, unless somebody changed it since it was read
	local now=""
	gate "write $RULES_FILE" || return 1
	[[ -r $RULES_FILE ]] && now=$(<"$RULES_FILE")
	if [[ $now != "$RULES_OLD" ]]; then
		printf '  %s%s changed meanwhile; nothing was written.%s\n' "$RE" "$RULES_FILE" "$R"
		return 1
	fi
	(umask 077 && printf '%s\n' "$1" >"$RULES_FILE.tmp") 2>/dev/null && mv -f -- "$RULES_FILE.tmp" "$RULES_FILE" || {
		printf '  %scannot write %s%s\n' "$RE" "$RULES_FILE" "$R"
		return 1
	}
	act_log 0 "edit $RULES_FILE"
}

rule_check() { # form check
	local j
	upath "$dir"
	dir=$UP
	[[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
	[[ $dir == / ]] || dir=${dir%/}
	if ! rule_ok "$n" "$d" "$p" "$f" "$s" "$dir"; then
		form_bad "$RBAD" "$RWHY"
		return 1
	fi
	for ((j = 0; j < ${#RU_NAME[@]}; j++)); do
		[[ ${RU_NAME[$j]} == "$n" && $j != "$ri" ]] || continue
		form_bad n "there is a rule with this name"
		return 1
	done
	# /tmp is a link on macOS, for one: the rule keeps the real folder.
	[[ -d $dir ]] && real_dir "$dir" && dir=$RD
	if ! rule_guard "$dir"; then
		form_bad dir "$GUARD_WHY"
		return 1
	fi
}

do_rule_edit() { # index, or -1 for a new rule
	local ri=$1 n="" d=30 p="*.log" f=1000 s=10G dir old="" new l out="" found=0
	if ((ri >= 0)); then
		n=${RU_NAME[$ri]} d=${RU_DAYS[$ri]} p=${RU_PAT[$ri]} f=${RU_MAXN[$ri]} s=${RU_MAXS[$ri]} dir=${RU_DIR[$ri]}
		old=${RU_LINE[$ri]}
		if [[ ${RU_SC[$ri]:-off} == on ]]; then
			toast "switch its schedule off first (t), then edit it" "$YE"
			return
		fi
	else
		dir=${X_DIR:-$X_TARGET}
	fi
	t_open "Cleanup rule${n:+ — $n}"
	form_new
	form_add n name text "$n"
	form_add dir folder text "$dir" "everything below it"
	form_add p files text "$p" "*.log, core.*, * for all"
	form_add d "older than days" text "$d"
	form_add f "at most files" text "$f" "more than that: nothing is removed"
	form_add s "at most size" text "$s"
	form_run Save rule_check || {
		term_close "nothing changed"
		return
	}
	new="$n|$d|$p|$f|$s|$dir"
	if [[ -z $RULES_OLD ]]; then
		out="# Cleanup rules of the disk tool: name|days|pattern|files|size|folder"$'\n'
	else
		while IFS= read -r l; do
			l=${l%$'\r'}
			[[ -n $old && $l == "$old" ]] && l=$new found=1
			out+="$l"$'\n'
		done <<<"$RULES_OLD"
	fi
	((found)) || out+="$new"$'\n'
	if save_rules "${out%$'\n'}"; then
		RET_JOB=rules
		term_close "✔ $n saved; Enter shows what it would remove" "$GR"
	else
		term_close "not saved" "$RE"
	fi
}

do_rule_drop() { # index : d, the rule and its schedule
	local i=$1 n=${RU_NAME[$1]} out="" l e
	t_open "Delete rule — $n"
	printf '  %s\n\n  The files are not touched, only the rule and its schedule go.\n\n' "${RU_LINE[$i]}"
	if ! confirm_yes "  Delete the rule? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	if [[ ${RU_SC[$i]:-} == on ]] && ! run_shown sc_remove "$RULE_TAG-$n"; then
		term_close "its schedule could not be removed; the rule stays" "$RE"
		return
	fi
	while IFS= read -r l; do [[ ${l%$'\r'} == "${RU_LINE[$i]}" ]] || out+="$l"$'\n'; done <<<"$RULES_OLD"
	if save_rules "${out%$'\n'}"; then
		if [[ -z $GATE && -z ${RU_BAD[$i]} ]]; then # a usable name, so a plain file name too
			for e in ok last; do rm -f -- "${DSK_STATE:?}/${n:?}.$e"; done
		fi
		RET_JOB=rules
		term_close "✔ rule $n deleted" "$GR"
	else
		term_close "not deleted" "$RE"
	fi
}

rule_show() { # index file : print what the rule would remove ; 1 = it must not run (said)
	local i=$1 j
	printf '  folder : %s\n  files  : %s, not touched for %s days\n  limit  : %s files, %s\n\n' \
		"${RU_DIR[$i]}" "${RU_PAT[$i]}" "${RU_DAYS[$i]}" "${RU_MAXN[$i]}" "${RU_MAXS[$i]}"
	((ACT_ON)) && act_status "searching ${RU_DIR[$i]}… (Ctrl-C stops)"
	if ! rule_plan "$i" "$2"; then
		printf '  %s%s%s\n' "$RE" "$RWHY" "$R"
		return 1
	fi
	if ((${#RL_P[@]} == 0)); then
		printf '  %sNo file is that old: nothing to remove now.%s\n' "$DI" "$R"
		return 0
	fi
	hum "$RL_KB"
	printf '  %s%s files, %s:%s\n\n' "$B" "${#RL_P[@]}" "$HU" "$R"
	for ((j = 0; j < ${#RL_P[@]}; j++)); do
		vis_name "${RL_P[$j]#"${RU_DIR[$i]}"/}"
		hum $(((RL_B[j] + 1023) / 1024))
		printf '    %8s  %s  %s\n' "$HU" "${RL_D[$j]}" "$VN"
	done | act_list
	printf '\n'
}

do_rule_run() { # index : Enter / c on RULES, `disk clean RULE`; preview, ask, remove
	local i=$1 n=${RU_NAME[$1]} f
	t_open "Clean — $n"
	if ! bg_dir; then
		term_close "no folder for temporary files" "$RE"
		return 1
	fi
	f="$BG_DIR/rule"
	if ! rule_show "$i" "$f"; then
		cli_done 2
		term_close "$n: $RWHY" "$RE"
		return 1
	fi
	if ((${#RL_P[@]} == 0)); then
		cli_done 0
		term_close "$n: nothing to remove" "$GR"
		return 0
	fi
	hum "$RL_KB"
	if ! confirm_yes "  Delete these ${#RL_P[@]} files ($HU) for good? [y/N] "; then
		term_close "nothing removed"
		return 1
	fi
	if ! gate "delete ${#RL_P[@]} files by the rule $n"; then
		term_close "nothing removed" "$YE"
		return 1
	fi
	((ACT_ON)) && act_status "removing ${#RL_P[@]} files…"
	rule_run "$i"
	cli_done "$RCODE"
	memo_drop_down "${RU_DIR[$i]}"
	memo_drop_up "${RU_DIR[$i]}"
	RET_JOB=rules
	if ((RCODE)); then term_close "$n: $RTXT" "$YE"; else term_close "✔ $n: $RTXT" "$GR"; fi
}

rule_sched_check() { # form check
	if ! ce_parse "$when" || ((CE_REBOOT)); then
		form_bad when "${CE_ERR:-a time, not the start of the system}"
		return 1
	fi
	sc_backend
	if [[ $SC_BE == schtasks ]] && ! sc_win_sched "$when"; then
		form_bad when "$SC_WERR"
		return 1
	fi
}

rule_sched_live() { # form hook
	FORM_NOTES=()
	ce_words "$when" && form_note "Runs: $CE_WORDS"
	return 0
}

do_rule_sched() { # index : t, let the scheduler run the rule, or stop that
	local i=$1 n=${RU_NAME[$1]} when="30 3 * * *" f
	if ! declare -F sc_cmd >/dev/null || [[ ${RU_SC[$i]:-na} == na ]]; then
		toast "no scheduler here (no crontab, no schtasks)" "$YE"
		return
	fi
	if [[ ${RU_SC[$i]} == on && ${RU_TR[$i]} == ok ]]; then
		t_open "Schedule off — $n"
		if run_shown sc_remove "$RULE_TAG-$n"; then
			[[ -n $GATE ]] || rm -f -- "${DSK_STATE:?}/${n:?}.ok"
			RET_JOB=rules
			term_close "$n: only by hand from now on" "$GR"
		else
			term_close "the schedule could not be removed" "$RE"
		fi
		return
	fi
	if [[ $RULES_FILE != "$SCRIPT_DIR/rules.conf" || $DSK_STATE != "$SCRIPT_DIR/state" ]]; then
		toast "DISK_RULES or DISK_STATE is set: a scheduled run would not see it" "$YE"
		return
	fi
	t_open "Schedule — $n"
	if ! bg_dir; then
		term_close "no folder for temporary files" "$RE"
		return
	fi
	f="$BG_DIR/rule"
	if ! rule_show "$i" "$f"; then
		term_close "$n: $RWHY" "$RE"
		return
	fi
	if ! confirm_yes "  Let it remove such files by itself, without asking? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	form_new
	form_add when "when (cron)" text "$when" "minute hour day month weekday"
	form_run Schedule rule_sched_check rule_sched_live || {
		term_close "nothing changed"
		return
	}
	if ! gate "schedule the rule $n ($when)"; then
		term_close "nothing changed" "$YE"
		return
	fi
	# Exactly the line that was shown: after any edit it is asked for again.
	if ! rule_state_dir || ! (umask 077 && printf '%s\n' "${RU_LINE[$i]}" >"$DSK_STATE/$n.ok") 2>/dev/null; then
		term_close "cannot write $DSK_STATE; not scheduled" "$RE"
		return
	fi
	if [[ $SC_BE == crontab ]]; then
		sc_cmd "$SCRIPT_DIR/run.sh" --run-rule "$n"
		run_shown sc_cron_put "$RULE_TAG-$n" "$when" "$SC_CRON >/dev/null 2>&1"
	elif sc_win_tr "$DSK_STATE/sched-$n.sh" "written by the disk tool for its Task Scheduler entry" "$SCRIPT_DIR/run.sh" --run-rule "$n"; then
		run_shown sc_win_put "$RULE_TAG-$n" "$SC_WIN" "${SC_WARGS[@]}"
	else
		RC=1
	fi
	RET_JOB=rules
	if ((RC)); then term_close "not scheduled" "$RE"; else term_close "✔ $n runs by itself; disk --check tells when it stops" "$GR"; fi
}

rule_log() { # name : what the rule removed, the newest last
	local t n b p
	printf 'Removed by the rule %s\n\n' "$1"
	[[ -r $REMOVED_LOG ]] || return 0
	while IFS='|' read -r t n b p; do
		[[ $n == "$1" ]] || continue
		vis_name "$p"
		hum $(((b + 1023) / 1024))
		printf '%s  %8s  %s\n' "$t" "$HU" "$VN"
	done <"$REMOVED_LOG"
}

cli_verb() { # clean RULE (act_cli, lib/tui.sh)
	load_excludes
	load_rules
	rule_index "$2" || {
		cli_bad "no cleanup rule is called \"$2\""
		return 1
	}
	scan_apply <<<"$(scan_job)"
	do_rule_run "$RI"
}

# --- Actions ----------------------------------------------------------------------
t_open() { # title : open an action screen (term_open stops the job: queue it to run again)
	prog_close
	case $JOB in
	scan) q_add scan front ;;
	caches)
		CACHES_STATE=none
		CACHE_ONLY=""
		q_add caches front
		;;
	explore) q_add explore front ;;
	files) q_add files front ;;
	large) LG_STATE=none ;;
	dupes) DP_STATE=none ;;
	held) HELD_STATE=none ;;
	entries) EN_STATE=none ;;
	rules) RULES_STATE=none ;;
	esac
	term_open "$1"
}

go_dir() { # folder : list it on EXPLORE
	local d=$1
	[[ $d != / ]] && d=${d%/}
	X_TARGET=$d
	SEL=0
	OFF=0
	want_job explore
	build_list
}

go_up() {
	x_has_up || {
		toast "top of this drive — sheet 1 lists the volumes" "$YE"
		return
	}
	x_parent
	X_WANT=${X_DIR##*/}
	go_dir "$XPA"
}

cur_dir() { # -> CD_, the folder the visible sheet is in (EXPLORE)
	CD_=${X_DIR:-$X_TARGET}
}

load_bookmarks() {
	local l
	BOOK=()
	[[ -r $BOOK_FILE ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -z $l || $l == \#* ]] && continue
		BOOK+=("$l")
	done <"$BOOK_FILE"
}

save_bookmarks() {
	local b
	gate "write $BOOK_FILE" || return 1
	{
		printf '# Folders bookmarked in the disk tool (B adds / removes, J lists them).\n'
		for b in ${BOOK[@]+"${BOOK[@]}"}; do printf '%s\n' "$b"; done
	} >"$BOOK_FILE"
}

do_bookmark() { # B : bookmark the current folder, or forget it
	local b found=0
	local -a keep=()
	cur_dir
	[[ -n $CD_ ]] || return
	for b in ${BOOK[@]+"${BOOK[@]}"}; do
		if [[ $b == "$CD_" ]]; then found=1; else keep+=("$b"); fi
	done
	if ((found)); then BOOK=(${keep[@]+"${keep[@]}"}); else BOOK+=("$CD_"); fi
	if ! save_bookmarks 2>/dev/null; then
		load_bookmarks
		toast "cannot write $BOOK_FILE" "$RE"
		return
	fi
	home_short "$CD_"
	if ((found)); then toast "bookmark removed: $HSP" "$GR"; else toast "bookmarked $HSP — J lists bookmarks" "$GR"; fi
}

toggle_mark() { # Space : mark / unmark the selection, then move down
	((SHEET == 1)) || {
		not_here Space "marking works on EXPLORE"
		return
	}
	sel_gi && ((GI >= 0)) || return
	item_key 1 "$GI"
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/" $IK "/ }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a : mark every shown entry, or none when all are marked
	local k all=1
	((SHEET == 1)) || {
		not_here a "marking works on EXPLORE"
		return
	}
	for ((k = 0; k < ${#X_NAME[@]}; k++)); do
		item_key 1 "$k"
		[[ -z $IK || $MARKS == *" $IK "* ]] || {
			all=0
			break
		}
	done
	if ((all)); then
		MARKS=" "
	else
		for ((k = 0; k < ${#X_NAME[@]}; k++)); do
			item_key 1 "$k"
			[[ -z $IK || $MARKS == *" $IK "* ]] || MARKS+="$IK "
		done
	fi
	build_list
}

view_file() {                                                          # file : all of it in the viewer, a block at a time; of a binary one its start
	if ! IFS= read -r -d '' _ < <(head -c 8192 -- "$1" 2>/dev/null); then # no NUL byte in it
		page_file "$1"
	else
		page view_binary "$1"
	fi
}

view_binary() { # file : what it is, then its start (control characters made visible)
	ls -l -- "$1"
	command -v file >/dev/null 2>&1 && file -- "$1"
	printf '\n'
	head -c 65536 -- "$1" 2>/dev/null | cat -v
}

vol_info() { # volume index
	local i=$1
	printf '%s\n\n' "${V_SHOW[$i]}"
	printf 'device   %s\nmount    %s\ntype     %s\noptions  %s\n\n' "${V_DEV[$i]}" "${V_MNT[$i]}" "${V_FS[$i]:--}" "${V_OPT[$i]:--}"
	df -k -- "${V_MNT[$i]}" 2>&1
}

cache_info() { # cache index
	local i=$1 rest p
	clean_plan "$i"
	printf '%s\n\nclean: %s\n' "${K_LABEL[$i]}" "$CPT"
	rest=${K_PATHS[$i]}
	while [[ -n $rest ]]; do
		p=${rest%%;*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		[[ $p == @* ]] && continue
		printf '\n%s\n' "$p"
		ls -la -- "$p" 2>&1 | head -n 200
	done
}

dupe_info() { # group index
	local rest=${D_PATHS[$1]} p
	printf 'Same size (%s bytes) and checksum:\n\n' "${D_BYTES[$1]}"
	while [[ -n $rest ]]; do
		p=${rest%%"$US"*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*"$US"}; fi
		ls -l -- "$p" 2>&1
	done
}

held_info() { # index : the file and every process that has it open
	local rest=${HO_BY[$1]} h
	printf '%s\n%s bytes, deleted. Open in (pid, program, user, service):\n\n' "${HO_PATH[$1]}" "${HO_BYTES[$1]}"
	while [[ -n $rest ]]; do
		h=${rest%%"$US"*}
		if [[ $h == "$rest" ]]; then rest=""; else rest=${rest#*"$US"}; fi
		printf '  %s\n' "$h"
	done
}

do_view() { # v (and Enter on files, large files and duplicate groups)
	sel_gi || return
	case $VIEW in
	0)
		t_open "Volume — ${V_SHOW[$GI]}"
		page vol_info "$GI"
		;;
	1)
		((GI < 0)) && return
		x_path "$GI"
		t_open "View — ${X_NAME[$GI]}"
		if [[ -d $XP ]]; then page ls -la -- "$XP"; else view_file "$XP"; fi
		;;
	2)
		t_open "Cache — ${K_LABEL[$GI]}"
		page cache_info "$GI"
		;;
	3)
		t_open "View — ${G_PATH[$GI]##*/}"
		view_file "${G_PATH[$GI]}"
		;;
	4)
		t_open "Duplicates — ${D_N[$GI]} copies"
		page dupe_info "$GI"
		;;
	5)
		t_open "Held open"
		page held_info "$GI"
		;;
	7)
		t_open "Entries — ${EN_PATH[$GI]}"
		page ls -la -- "${EN_PATH[$GI]}"
		;;
	6)
		t_open "Removed by ${RU_NAME[$GI]}"
		page rule_log "${RU_NAME[$GI]}"
		;;
	esac
	term_close
}

archive_list() { # file : what is inside an archive
	is_archive "$1" || return 1
	ls -l -- "$1"
	printf '\n'
	case $AK in
	tgz) tar -tvzf "$1" 2>&1 ;;
	tar) tar -tvf "$1" 2>&1 ;;
	zip)
		if command -v unzip >/dev/null 2>&1; then
			unzip -l "$1" 2>&1
		elif bt_find; then
			if ((BTW)); then
				winpath "$1"
				wcmd "$BT" -tvf "$WP" 2>&1
			else
				"$BT" -tvf "$1" 2>&1
			fi
		else
			printf '(neither unzip nor bsdtar is installed)\n'
		fi
		;;
	gz) gzip -l "$1" 2>&1 ;;
	esac
}

sel_folder() { # -> SFD, the folder that belongs to the selection
	SFD=$X_DIR
	sel_gi || return 0
	case $VIEW in
	0) SFD=${V_GO[$GI]} ;;
	1) if ((GI >= 0)); then
		x_path "$GI"
		[[ -d $XP ]] && SFD=$XP
	fi ;;
	2) SFD=${K_PATHS[$GI]%%;*} ;;
	3) SFD=${G_PATH[$GI]%/*} ;;
	4)
		SFD=${D_PATHS[$GI]%%"$US"*}
		SFD=${SFD%/*}
		;;
	esac
	[[ -z $SFD || $SFD == @* ]] && SFD=$X_DIR
	return 0
}

do_open_fm() { # O : show the folder in the system file manager
	local w
	sel_folder
	[[ -d $SFD || -f $SFD ]] || {
		toast "no folder to open" "$YE"
		return
	}
	home_short "$SFD"
	case $OSK in
	win)
		winpath "$SFD" # builtin for /c/... paths; cygpath only as its fallback
		w=${WP:-$SFD}
		(wcmd explorer.exe "$w" >/dev/null 2>&1 &)
		;;
	mac) (open "$SFD" >/dev/null 2>&1 &) ;;
	*)
		if command -v xdg-open >/dev/null 2>&1 && [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
			(xdg-open "$SFD" >/dev/null 2>&1 &)
		else
			toast "no desktop session here — no file manager to open" "$YE"
			return
		fi
		;;
	esac
	if [[ -f $SFD ]]; then toast "opened $HSP with its app" "$GR"; else toast "opened $HSP in the file manager" "$GR"; fi
}

do_jump() { # J : list any folder (a bookmark by its number)
	local p base i
	cur_dir
	base=$CD_
	t_open "Jump to a folder"
	if ((${#BOOK[@]})); then
		printf '  %sBookmarks%s %s(B adds or removes the folder you are in)%s\n' "$B" "$R" "$DI" "$R"
		for ((i = 0; i < ${#BOOK[@]}; i++)); do
			home_short "${BOOK[$i]}"
			printf '  %s%3d%s  %s\n' "$A" $((i + 1)) "$R" "$HSP"
		done
		printf '\n'
	fi
	home_short "$base"
	printf '  %sA bookmark number, ~, a full path, or a path relative to %s. Windows paths work too.%s\n\n' "$DI" "$HSP" "$R"
	ask p "  folder " "$HSP"
	if [[ $p =~ ^[0-9]+$ ]] && ((p >= 1 && p <= ${#BOOK[@]})); then
		p=${BOOK[$((p - 1))]}
	fi
	p=${p#[\"\']}
	p=${p%[\"\']}
	[[ $p == "~" ]] && p=$HOME
	[[ $p == "~/"* ]] && p="$HOME/${p#\~/}"
	upath "$p"
	p=$UP
	[[ $p == /* ]] || p="${base%/}/$p"
	if [[ -d $p ]] && p=$(cd -- "$p" 2>/dev/null && pwd); then
		NEXT_DIR=$p
		home_short "$p"
		term_close "→ $HSP"
	else
		printf '\n  %s%s is not a folder.%s\n' "$YE" "$p" "$R"
		term_close "not a folder: $p" "$YE"
	fi
}

do_delete() { # d on EXPLORE and LARGE (DUPES: keep one copy; RULES: the rule)
	local p kb gi what=file big=0
	sel_gi || return
	if ((SHEET == 6)); then
		do_rule_drop "$GI"
		return
	fi
	gi=$GI
	case $VIEW in
	1)
		((GI < 0)) && {
			toast "d: select a file or folder (not ..)" "$YE"
			return
		}
		x_path "$GI"
		p=$XP
		kb=${X_KB[$GI]}
		;;
	3)
		p=${G_PATH[$GI]}
		kb=$(((G_BYTES[GI] + 1023) / 1024))
		;;
	4)
		do_keep_one
		return
		;;
	*)
		not_here d "delete works on EXPLORE, LARGE and DUPES (keep one copy)"
		return
		;;
	esac
	if ! guard_path "$p"; then
		toast "refused: $GUARD_WHY" "$RE"
		return
	fi
	[[ -d $p && ! -L $p ]] && what=folder
	[[ -L $p ]] && what="link (only the link goes)"
	if [[ -z $kb || $kb == -2 ]] || ((kb < 0)); then
		[[ $what == folder ]] && big=1
		KBH="not measured"
	else
		kb_human "$kb"
		((kb >= 1048576)) && big=1
	fi
	t_open "Delete — ${p##*/}"
	home_short "$p"
	printf '  path : %s\n  what : %s\n  size : %s\n\n' "$HSP" "$what" "$KBH"
	if ! choose_removal "$p" "$big"; then
		printf '\n  cancelled — nothing removed.\n'
		term_close "delete cancelled"
		return
	fi
	printf '\n'
	if ! remove_path "$p" "$CH"; then
		term_close "could not remove ${p##*/}" "$RE"
		return
	fi
	memo_drop_down "$p"
	memo_drop_up "${p%/*}"
	if ((SHEET == 1)); then
		X_TARGET=$X_DIR
		RET_JOB=explore
	else
		G_GONE[gi]=1
	fi
	if [[ $CH == t ]]; then term_close "✔ ${p##*/} moved to $TN ($KBH)" "$GR"; else term_close "✔ ${p##*/} deleted ($KBH)" "$GR"; fi
}

do_keep_one() { # d on DUPES : keep one copy, trash or delete the others
	local i=$GI rest p k a keep n=0 gone=0 kb big=0 left="" skipped=0
	local -a arr=()
	sel_gi || return
	i=$GI
	rest=${D_PATHS[$i]}
	while [[ -n $rest ]]; do
		p=${rest%%"$US"*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*"$US"}; fi
		arr+=("$p")
	done
	command -v cmp >/dev/null 2>&1 || {
		toast "cmp is missing — duplicates cannot be verified, nothing removed" "$RE"
		return
	}
	((D_WASTE[i] >= 1048576)) && big=1
	t_open "Keep one copy — ${arr[0]##*/}"
	kb_human "${D_WASTE[$i]}"
	printf '  %s identical copies; removing all but one frees %s.\n\n' "${#arr[@]}" "$KBH"
	for ((k = 0; k < ${#arr[@]}; k++)); do
		home_short "${arr[$k]}"
		printf '  %s%2d%s  %s\n' "$B" "$((k + 1))" "$R" "$HSP"
	done
	printf '\n'
	ask a "  Keep which copy? " 1
	if ! [[ $a =~ ^[0-9]+$ ]] || ((a < 1 || a > ${#arr[@]})); then
		printf '\n  cancelled.\n'
		term_close "nothing removed"
		return
	fi
	keep=${arr[$((a - 1))]}
	if ! choose_removal "${arr[$((a == 1 ? 1 : 0))]}" "$big"; then
		printf '\n  cancelled — nothing removed.\n'
		term_close "nothing removed"
		return
	fi
	printf '\n'
	for ((k = 0; k < ${#arr[@]}; k++)); do
		p=${arr[$k]}
		if [[ $p == "$keep" ]]; then
			left+="${left:+$US}$p"
			continue
		fi
		if ! guard_path "$p"; then
			printf '  %sskipped %s: %s%s\n' "$YE" "$p" "$GUARD_WHY" "$R"
			left+="${left:+$US}$p"
			skipped=$((skipped + 1))
			continue
		fi
		if ! cmp -s -- "$keep" "$p"; then
			printf '  %sskipped %s: its bytes differ from the kept copy%s\n' "$YE" "$p" "$R"
			left+="${left:+$US}$p"
			skipped=$((skipped + 1))
			continue
		fi
		if remove_path "$p" "$CH"; then
			gone=$((gone + 1))
			memo_drop_up "${p%/*}"
		else
			left+="${left:+$US}$p"
			skipped=$((skipped + 1))
		fi
	done
	n=1
	rest=$left
	while [[ $rest == *"$US"* ]]; do
		rest=${rest#*"$US"}
		n=$((n + 1))
	done
	kb=$(((D_BYTES[i] + 1023) / 1024))
	D_PATHS[i]=$left
	D_N[i]=$n
	D_WASTE[i]=$((kb * (n - 1)))
	((n <= 1)) && D_GONE[i]=1
	kb_human $((kb * gone))
	if ((skipped)); then
		term_close "removed $gone copies ($KBH), $skipped skipped" "$YE"
	else
		term_close "✔ removed $gone copies ($KBH)" "$GR"
	fi
}

clean_plan() { # cache index -> CP_MODE (cmd rm old none missing), CP_CMD, CPT, CP_ROOT, CP_DAYS
	local i=$1 spec=${K_CLEAN[$1]} bin
	CP_MODE=none
	CPT=""
	CP_ROOT=0
	CP_DAYS=0
	CP_CMD=()
	case ${K_KIND[$i]} in sys | journal) CP_ROOT=1 ;; esac
	case $spec in
	cmd:*)
		read -ra CP_CMD <<<"${spec#cmd:}"
		bin=${CP_CMD[0]}
		if command -v "$bin" >/dev/null 2>&1; then
			CP_MODE=cmd
			CPT=${spec#cmd:}
			((CP_ROOT)) && [[ -n ${SUDO:-} ]] && CPT="sudo $CPT"
		else
			case ${K_KIND[$i]} in
			docker | journal | trash | sys)
				CP_MODE=missing
				CPT="needs $bin"
				;;
			*)
				CP_MODE=rm
				CPT="remove everything inside ($bin not found)"
				;;
			esac
		fi
		;;
	rm)
		CP_MODE=rm
		CPT="remove everything inside"
		;;
	old:*)
		CP_MODE=old
		CP_DAYS=${spec#old:}
		[[ $CP_DAYS =~ ^[0-9]+$ ]] || CP_DAYS=7
		CPT="remove entries older than $CP_DAYS days"
		;;
	*) CPT="measure only" ;;
	esac
	return 0
}

do_clean() { # c / Enter on CACHES and RULES
	if ((SHEET == 6)); then
		sel_gi && do_rule_run "$GI"
		return
	fi
	((SHEET == 2)) || {
		not_here c "clean works on CACHES and RULES"
		return
	}
	action_busy && return
	sel_gi || return
	local i=$GI p rest t a n=${K_KB[$GI]} uid=""
	local -a paths=() args=()
	clean_plan "$i"
	case $CP_MODE in
	none | missing)
		toast "${K_LABEL[$i]}: ${CPT}" "$YE"
		return
		;;
	esac
	rest=${K_PATHS[$i]}
	while [[ -n $rest ]]; do
		p=${rest%%;*}
		if [[ $p == "$rest" ]]; then rest=""; else rest=${rest#*;}; fi
		[[ $p == @* ]] && continue
		paths+=("$p")
		if [[ $CP_MODE != cmd ]] && ! safe_clean_path "$p"; then
			home_short "$p"
			toast "refused: $HSP is not a cache folder this tool may empty" "$RE"
			return
		fi
	done
	t_open "Clean — ${K_LABEL[$i]}"
	if [[ -n $n && $n != -1 ]]; then kb_human "$n"; else KBH="unknown"; fi
	printf '  size : %s\n' "$KBH"
	for p in ${paths[@]+"${paths[@]}"}; do
		home_short "$p"
		printf '  path : %s\n' "$HSP"
	done
	printf '\n'
	case ${K_KIND[$i]} in
	browser) printf '  %sClose the browser first, or it may keep files in use.%s\n' "$YE" "$R" ;;
	dl) printf '  %sThese are downloaded again the next time they are needed.%s\n' "$YE" "$R" ;;
	trash) printf '  %sEmptying the trash cannot be undone.%s\n' "$YE" "$R" ;;
	esac
	if [[ ${K_ID[$i]} == journal && $CP_MODE == cmd ]]; then
		ask t "  Keep how much of the journal (e.g. 7d, 2w, 12h)? " 7d
		[[ $t =~ ^[0-9]+[hdw]$ ]] || {
			printf '\n  %s"%s" is not a time span — cancelled.%s\n' "$YE" "$t" "$R"
			term_close "clean cancelled"
			return
		}
		CP_CMD=(journalctl "--vacuum-time=$t")
	fi
	printf '  %sWill run:%s\n' "$DI" "$R"
	case $CP_MODE in
	cmd)
		if ((CP_ROOT)); then cmd_label as_root "${CP_CMD[@]}"; else cmd_label "${CP_CMD[@]}"; fi
		printf '    %s\n' "$SHOWN"
		;;
	rm)
		for p in "${paths[@]}"; do
			cmd_label w_root "$p" sh -c "$RMC" sh "$p"
			printf '    %s\n' "$SHOWN"
		done
		;;
	old)
		[[ $OSK != win ]] && uid=$(id -u 2>/dev/null)
		for p in "${paths[@]}"; do
			args=(find "$p" -mindepth 1 -maxdepth 1 -mtime +"$CP_DAYS")
			[[ -n $uid ]] && args+=(-user "$uid")
			args+=(-exec rm -rf {} +)
			cmd_label "${args[@]}"
			printf '    %s\n' "$SHOWN"
		done
		;;
	esac
	printf '\n'
	if ! confirm_yes "  Clean ${K_LABEL[$i]}? [y/N] "; then
		printf '  cancelled — nothing removed.\n'
		term_close "clean cancelled"
		return
	fi
	CLEAN_BEFORE=-1
	[[ -n $n ]] && ((n >= 0)) && CLEAN_BEFORE=$n
	case $CP_MODE in
	cmd)
		if ((CP_ROOT)); then run_shown as_root "${CP_CMD[@]}"; else run_shown "${CP_CMD[@]}"; fi
		;;
	rm)
		for p in "${paths[@]}"; do run_shown w_root "$p" sh -c "$RMC" sh "$p"; done
		;;
	old)
		for p in "${paths[@]}"; do
			args=(find "$p" -mindepth 1 -maxdepth 1 -mtime +"$CP_DAYS")
			[[ -n $uid ]] && args+=(-user "$uid")
			args+=(-exec rm -rf {} +)
			run_shown "${args[@]}"
		done
		((RC)) && printf '  %sSome entries were in use or not yours; they stay.%s\n' "$DI" "$R"
		;;
	esac
	for p in ${paths[@]+"${paths[@]}"}; do memo_drop_up "$p"; done
	CLEAN_ID=${K_ID[$i]}
	CACHE_ONLY=$CLEAN_ID
	RET_JOB=caches
	term_close "measuring ${K_LABEL[$i]} again…"
}

save_excludes() {
	local e
	gate "write $EXCL_FILE" || return 1
	{
		printf '# Paths the disk tool skips (EXPLORE hides them, LARGE and DUPES do not search them).\n'
		for e in ${EX_LIST[@]+"${EX_LIST[@]}"}; do printf '%s\n' "$e"; done
	} >"$EXCL_FILE"
}

do_exclude() { # x : exclude a path from listings and searches, or include it again
	local p e i found=0
	local -a keep=()
	sel_gi || return
	case $VIEW in
	1)
		((GI < 0)) && return
		x_path "$GI"
		p=$XP
		;;
	3) p=${G_PATH[$GI]} ;;
	*)
		not_here x "exclude works on EXPLORE and LARGE"
		return
		;;
	esac
	for e in ${EX_LIST[@]+"${EX_LIST[@]}"}; do
		if [[ $e == "$p" ]]; then found=1; else keep+=("$e"); fi
	done
	if ((found)); then
		EX_LIST=(${keep[@]+"${keep[@]}"})
	else
		EX_LIST+=("$p")
	fi
	if ! save_excludes 2>/dev/null; then
		load_excludes
		toast "cannot write $EXCL_FILE" "$RE"
		return
	fi
	home_short "$p"
	if ((SHEET == 1)); then
		for ((i = 0; i < ${#X_NAME[@]}; i++)); do
			if is_excluded "${X_DIR%/}/${X_NAME[$i]}"; then X_EXCL[i]=1; else X_EXCL[i]=0; fi
		done
		if ((found)); then
			[[ ${X_KB[$GI]} == -2 ]] && X_KB[GI]=""
			memo_drop_up "$X_DIR"
			X_TARGET=$X_DIR
			want_job explore
		fi
	fi
	build_list
	if ((found)); then
		toast "$HSP included again" "$GR"
	else
		toast "$HSP excluded — X shows excluded rows" "$GR"
	fi
}

do_size() { # S : the minimum size on LARGE / DUPES; HELD: as root
	local v cur what
	case $VIEW in
	3)
		cur=$LARGE_KB
		what="Large files: list files over"
		;;
	4)
		cur=$DUPE_KB
		what="Duplicates: compare files over"
		;;
	5)
		do_held_root
		return
		;;
	*)
		not_here S "the size threshold is for LARGE and DUPES"
		return
		;;
	esac
	hum "$cur"
	t_open "Minimum size"
	printf '  %sSizes like 500M, 2G, 100k (a bare number is MB).%s\n\n' "$DI" "$R"
	ask v "  $what " "$HU"
	if ! size_arg "$v"; then
		printf '\n  %s"%s" is not a size — unchanged.%s\n' "$YE" "$v" "$R"
		term_close "size unchanged" "$YE"
		return
	fi
	hum "$SA"
	if ((SHEET == 3)); then
		LARGE_KB=$SA
		LG_STATE=none
	else
		DUPE_KB=$SA
		DP_STATE=none
	fi
	term_close "searching again: over $HU"
}

do_hidden() { # . : names that start with a dot, shown or not
	((SHEET == 1)) || {
		not_here . "hides dot files on EXPLORE"
		return
	}
	HIDE_DOT=$((! HIDE_DOT))
	build_list
	if ((HIDE_DOT)); then toast "names with a dot in front are hidden; their size still counts"; else toast "every name is shown"; fi
}

do_more() { # + : the same search again, keeping twice as many rows
	if ((VIEW == 3 && ${#G_PATH[@]} >= LG_CAP)); then
		LG_CAP=$((LG_CAP * 2))
	elif ((SHEET == 4 && ${#D_N[@]} >= DP_CAP)); then
		DP_CAP=$((DP_CAP * 2))
	elif ((VIEW == 3 || VIEW == 4)); then
		toast "everything that was found is in the list"
		return
	else
		not_here + "find more works on LARGE and DUPES"
		return
	fi
	do_remeasure
}

do_remeasure() { # R : measure the visible sheet again (memoised sizes dropped)
	case $VIEW in
	0) want_job scan ;;
	2)
		CACHES_STATE=none
		CACHE_ONLY=""
		# A running caches job asked only for one entry after a clean; queue a
		# full one (want_job would call it the same job and keep the old run).
		if [[ $JOB == caches ]]; then q_add caches; else want_job caches; fi
		;;
	1)
		memo_drop_down "$X_DIR"
		memo_drop_up "$X_DIR"
		X_TARGET=$X_DIR
		want_job explore
		;;
	3 | 4)
		if [[ $JOB == large || $JOB == dupes ]]; then
			bg_stop
			JOB=""
		fi
		if ((SHEET == 3)); then
			LG_STATE=none
			want_job large
		else
			DP_STATE=none
			want_job dupes
		fi
		;;
	5) want_job held ;;
	7) want_job entries ;;
	6) want_job rules ;;
	esac
	build_list
}

do_refresh() { # r : volumes again; caches on their sheet; the open folder from memory
	want_job scan
	if ((SHEET == 2)); then
		CACHES_STATE=none
		CACHE_ONLY=""
		if [[ $JOB == caches ]]; then q_add caches; else want_job caches; fi
	fi
	if ((SHEET == 1)); then
		X_TARGET=$X_DIR
		want_job explore
	fi
	case $VIEW in 5) want_job held ;; 6) want_job rules ;; esac
	build_list
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		do_refresh
		return
	fi
	case $VIEW in
	0)
		X_WANT=""
		set_sheet 1
		go_dir "${V_GO[$GI]}"
		;;
	1)
		if ((GI < 0)); then
			go_up
			return
		fi
		x_path "$GI"
		if [[ -d $XP ]]; then go_dir "$XP"; else do_view; fi
		;;
	2 | 6) do_clean ;;
	5) do_open_other ;;
	7)
		X_WANT=""
		if [[ -d ${EN_PATH[$GI]} ]]; then
			local d=${EN_PATH[$GI]}
			set_sheet 1
			go_dir "$d"
		else
			toast "that folder is gone; R counts again" "$YE"
		fi
		;;
	*) do_view ;;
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
	BACKSPACE)
		case $VIEW in
		1) go_up ;;
		*) not_here Bksp "up one folder works on EXPLORE" ;;
		esac
		;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:.) do_hidden ;;
	KEY:B) do_bookmark ;;
	KEY:i) if ((SHEET == 6)); then do_rule_edit -1; else do_new; fi ;;
	KEY:n) do_rename ;;
	KEY:e) if ((SHEET != 6)); then do_edit; elif sel_gi; then do_rule_edit "$GI"; fi ;;
	KEY:t) if ((SHEET != 6)); then not_here t "schedules a rule on RULES"; elif sel_gi; then do_rule_sched "$GI"; fi ;;
	KEY:f) do_filter ;;
	KEY:I) do_entries ;;
	KEY:H) do_hash ;;
	KEY:W) do_owner ;;
	KEY:D) do_compare ;;
	KEY:C) do_duplicate ;;
	KEY:y) do_clip copy ;;
	KEY:m) do_clip move ;;
	KEY:P) do_paste ;;
	KEY:A) do_mode ;;
	KEY:z) do_archive ;;
	KEY:Z) do_extract ;;
	KEY:Y) do_copy_path ;;
	KEY:d) do_delete ;;
	KEY:c) do_clean ;;
	KEY:v) do_view ;;
	KEY:x) do_exclude ;;
	KEY:X)
		SHOW_EX=$((! SHOW_EX))
		build_list
		if ((SHOW_EX)); then toast "showing excluded rows (dim)"; else toast "excluded rows hidden"; fi
		;;
	KEY:J) do_jump ;;
	KEY:O) do_open_other ;;
	KEY:S) do_size ;;
	KEY:R) do_remeasure ;;
	KEY:+) do_more ;;
	KEY:r) do_refresh ;;
	KEY:p)
		if ((SHEET == 0)); then
			SHOW_PSEUDO=$((! SHOW_PSEUDO))
			build_list
			if ((SHOW_PSEUDO)); then toast "showing every filesystem"; else toast "system filesystems hidden"; fi
		else
			not_here p "all filesystems is a VOLUMES option"
		fi
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
check_held() { # "deleted": space that is gone until a program is restarted
	local i t=0
	ck_want deleted || return 0
	size_arg "${DISK_HELD_WARN:-1G}" || SA=1048576
	held_apply <<<"$(held_job)"
	if [[ -n $HELD_WHY ]]; then
		ck_add na deleted "$HELD_WHY"
		return 0
	fi
	for ((i = 0; i < ${#HO_KB[@]}; i++)); do t=$((t + HO_KB[i])); done
	hum "$t"
	if ((t >= SA)); then
		held_first 0
		ck_add warn deleted "$HU in ${#HO_KB[@]} deleted files that are still open, the largest in $HFN (pid $HFP)"
	elif [[ ${EUID:-1} == 0 ]]; then
		ck_add ok deleted "$HU in deleted files that are still open"
	else
		ck_add na deleted "only root sees the files of every program"
	fi
}

check_rules() { # "rule:NAME" for each scheduled cleanup rule
	local i n
	load_rules
	((${#RU_NAME[@]})) && [[ -n ${_UT_LIB_LOADED:-} && -n ${_SC_LIB_LOADED:-} ]] || return 0
	rules_apply <<<"$(rules_job)"
	for ((i = 0; i < ${#RU_NAME[@]}; i++)); do
		n="rule:${RU_NAME[$i]}"
		if [[ -n ${RU_BAD[$i]} ]]; then
			ck_add warn "$n" "${RU_BAD[$i]}"
		elif [[ ${RU_SC[$i]:-} != on ]]; then
			ck_add ok "$n" "runs by hand"
		elif [[ ${RU_TR[$i]} != ok ]]; then
			ck_add warn "$n" "is scheduled but was not confirmed as it is now"
		elif [[ -n ${RU_WHY[$i]} ]]; then
			ck_add warn "$n" "${RU_WHY[$i]}"
		elif [[ ${RU_RC[$i]} == [12] ]]; then
			ck_add warn "$n" "${RU_TXT[$i]}"
		else
			ck_add ok "$n" "${RU_TXT[$i]:-has not run yet}"
		fi
	done
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n warn crit t
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'disk: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin disk "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	ck_num DISK_WARN 85
	warn=$CK_N
	ck_num DISK_CRIT 95
	crit=$CK_N
	((${#V_MNT[@]})) || ck_add unknown - "no volume could be read"
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		((V_PSEUDO[i])) && continue
		# A read-only image (snap, ISO) is always full.
		case ",${V_OPT[$i]}," in *,ro,*) continue ;; esac
		case ${V_FS[$i]} in squashfs | iso9660 | udf | erofs) continue ;; esac
		n=${V_MNT[$i]}
		ck_level "${V_PCT[$i]:-0}" "$warn" "$crit"
		t="${V_PCT[$i]}% used"
		if [[ ${V_INO[$i]} =~ ^[0-9]+$ ]] && ((V_INO[i] <= 100 && V_INO[i] >= warn && V_INO[i] > V_PCT[i])); then # over 100: a network mount that counts none
			ck_level "${V_INO[$i]}" "$warn" "$crit"
			t="${V_INO[$i]}% of its inodes used"
		fi
		ck_add "$CK_LV" "$n" "$t"
	done
	check_held
	check_rules
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i n tm
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'disk: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	load_catalog
	scan_apply <<EOF
$(scan_job)
EOF
	PROG_N=0
	case ${DISK_TMO:-20} in 0 | [1-9] | [1-9][0-9] | [1-9][0-9][0-9] | [1-9][0-9][0-9][0-9]) CACHE_TMO=${DISK_TMO:-20} ;; *) CACHE_TMO=20 ;; esac
	caches_apply <<EOF
$(cache_job)
EOF
	js_open disk
	js_table volumes
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		js_row mount "${V_MNT[$i]}" type "${V_FS[$i]}" size_kb# "${V_KB[$i]}" used_kb# "${V_USED[$i]}" \
			free_kb# "${V_FREE[$i]}" used_percent# "${V_PCT[$i]}" system? "$((V_PSEUDO[i] ? 1 : 0))" \
			inodes_percent# "${V_INO[$i]}" full_in_days# "${V_DAYS[$i]}"
	done
	js_table caches
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		n=${K_KB[$i]:-}
		tm=0
		[[ -n ${K_TMO[$i]:-} ]] && tm=1
		js_row id "${K_ID[$i]}" name "${K_LABEL[$i]}" size_kb# "${n#-1}" timed_out? "$tm" paths "${K_PATHS[$i]}"
	done
	held_apply <<<"$(held_job)"
	js_table deleted
	for ((i = 0; i < ${#HO_KB[@]}; i++)); do
		held_first "$i"
		js_row path "${HO_PATH[$i]}" size_kb# "${HO_KB[$i]}" pid# "$HFP" program "$HFN" service "${HFS#-}"
	done
	load_rules
	rules_apply <<<"$(rules_job)"
	js_table rules
	for ((i = 0; i < ${#RU_NAME[@]}; i++)); do
		tm=0
		[[ ${RU_SC[$i]:-} == on ]] && tm=1
		js_row name "${RU_NAME[$i]}" folder "${RU_DIR[$i]}" pattern "${RU_PAT[$i]}" days# "${RU_DAYS[$i]}" scheduled? "$tm" \
			problem "${RU_BAD[$i]:-${RU_WHY[$i]:-}}" last_run_seconds_ago# "${RU_AGE[$i]:-}" last_exit# "${RU_RC[$i]:-}" last_result "${RU_TXT[$i]:-}"
	done
	js_close
}

print_plain() {
	local i n t=0 nm rest p more
	load_catalog
	scan_apply <<EOF
$(scan_job)
EOF
	# Caches are measured separately in the TUI; --list wants all of them,
	# each du bounded by DISK_TMO seconds (0 = no limit).
	PROG_N=0
	case ${DISK_TMO:-20} in 0 | [1-9] | [1-9][0-9] | [1-9][0-9][0-9] | [1-9][0-9][0-9][0-9]) CACHE_TMO=${DISK_TMO:-20} ;; *) CACHE_TMO=20 ;; esac
	caches_apply <<EOF
$(cache_job)
EOF
	printf '\n  %s %s\n' "DISK MANAGER" "$TOOLBOX_VERSION"
	printf '\n  VOLUMES\n'
	printf '  %-26s %-8s %8s %8s %8s %5s  %s\n' MOUNT TYPE SIZE USED FREE USE% 'FULL IN'
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		((V_PSEUDO[i])) && continue
		nm=${V_SHOW[$i]}
		((${#nm} > 26)) && nm="${nm:0:25}~"
		hum "${V_KB[$i]}"
		n=$HU
		hum "${V_USED[$i]}"
		p=$HU
		hum "${V_FREE[$i]}"
		printf '  %-26s %-8s %8s %8s %8s %4s%%  %s\n' "$nm" "${V_FS[$i]:--}" "$n" "$p" "$HU" "${V_PCT[$i]}" "${V_DAYS[$i]:+${V_DAYS[$i]} days}"
	done
	printf '\n  CACHES\n'
	printf '  %-28s %12s %-8s %s\n' NAME SIZE KIND PATH
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		n=${K_KB[$i]:--1}
		if [[ -n ${K_TMO[$i]:-} ]]; then
			HU="not measured"
			((n > 0)) && t=$((t + n))
		elif ((n >= 0)); then
			hum "$n"
			t=$((t + n))
		else
			HU="?"
		fi
		kind_short "${K_KIND[$i]}"
		rest=${K_PATHS[$i]}
		p=${rest%%;*}
		more=""
		[[ $rest == *";"* ]] && more=" (+more)"
		case $p in
		@docker) HSP="(docker system df)" ;;
		@journal) HSP="(journalctl --disk-usage)" ;;
		@recycle) HSP="(size not readable)" ;;
		*) home_short "$p" ;;
		esac
		nm=${K_LABEL[$i]}
		((${#nm} > 28)) && nm="${nm:0:27}~"
		printf '  %-28s %12s %-8s %s%s\n' "$nm" "$HU" "$KS" "$HSP" "$more"
	done
	hum "$t"
	printf '\n  up to %s in %s caches can be reclaimed (toolbox disk, sheet 3).\n' "$HU" "${#K_ID[@]}"
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		[[ -n ${K_TMO[$i]:-} ]] || continue
		printf '  "not measured": it took longer than %s s; DISK_TMO=0 waits as long as it takes.\n' "$CACHE_TMO"
		break
	done
	held_apply <<<"$(held_job)"
	if ((${#HO_KB[@]})); then
		printf '\n  DELETED, BUT STILL OPEN\n'
		printf '  %8s %8s %-16s %-28s %s\n' SIZE PID PROGRAM SERVICE 'FILE (BEFORE)'
		for ((i = 0; i < ${#HO_KB[@]}; i++)); do
			hum "${HO_KB[$i]}"
			held_first "$i"
			vis_name "${HO_PATH[$i]}"
			printf '  %8s %8s %-16s %-28s %s\n' "$HU" "$HFP" "${HFN//[[:cntrl:]]/?}" "$HFS" "$VN"
		done
	fi
	load_rules
	if ((${#RU_NAME[@]})); then
		[[ -n ${_UT_LIB_LOADED:-} ]] && rules_apply <<<"$(rules_job)"
		printf '\n  CLEANUP RULES\n'
		printf '  %-20s %-8s %6s %-16s %s\n' NAME STATE DAYS FILES FOLDER
		for ((i = 0; i < ${#RU_NAME[@]}; i++)); do
			rule_state "$i"
			vis_name "${RU_NAME[$i]}"
			nm=$VN
			vis_name "${RU_PAT[$i]}"
			p=$VN
			vis_name "${RU_DIR[$i]}"
			printf '  %-20s %-8s %6s %-16s %s\n' "$nm" "$RST" "${RU_DAYS[$i]//[[:cntrl:]]/?}" "$p" "$VN"
			vis_name "${RU_BAD[$i]:-${RU_WHY[$i]:-${RU_TXT[$i]:-}}}"
			[[ -z $VN ]] || printf '  %-20s %s\n' '' "$VN"
		done
	fi
	printf '\n'
	return 0
}

usage() { # header lines 5-26 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 26)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -z ${_TUI_LIB_LOADED:-} ]] || cli_help
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'disk: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'disk: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'disk: ./cli.sh disk --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="DISK MANAGER"
	TUI_DWG="DSK-009"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	load_excludes
	load_bookmarks
	load_catalog

	init_term
	refresh_size
	trap 'prog_close; bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	run_job scan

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
	--check)
		shift
		tool_check "$@"
		exit $?
		;;
	-l | --list | --json)
		load_excludes
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	--run-rule)
		if (($# != 2)); then
			printf 'disk: usage: --run-rule NAME\n' >&2
			exit 2
		fi
		load_excludes
		run_rule "$2"
		exit $?
		;;
	"") ;;
	*)
		if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
			printf 'disk: unknown argument "%s" (see --help)\n' "$1" >&2
			exit 2
		fi
		act_cli disk "$@"
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		load_excludes
		print_plain
		exit $?
	fi
	main
fi
