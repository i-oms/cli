#!/usr/bin/env bash
# ============================================================================
#  DISK MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Where the space went, and getting it back safely.
#  Sheets 01 volumes 02 explore (by size) 03 caches 04 large 05 dupes 06 files
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–6  a sheet
#         Enter  explore a volume · open a folder · clean a cache · view
#         Bksp up  J jump (bookmarks)  B bookmark  M files/sizes  O open
#         d delete (trash first)  c clean a cache  x exclude  X show excluded
#         S min size (large, dupes) or sort  + find more  R re-measure  p all fs
#  Files  i new  n rename  e edit  C duplicate  y copy  m move  P paste
#         Space mark  a all  A chmod  z/Z archive/extract  . hidden  Y path
#         v view  r refresh  / find  ? help  s settings  q quit (toolbox: q b Q)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list  volumes and caches as tables (also no TTY)   -h / --help
#  Env    DISK_ROOT (start folder, ~)  DISK_LARGE (100M)  DISK_DUPE_MIN (1M)
#         DISK_JOBS (parallel du runs, 4)  DISK_BOOKMARKS (bookmarks file)
#  Needs  df, du, find, ls, tar; trash: gio, trash-put, trash or PowerShell
#  Safety never deletes /, ~, mount points, system folders or this toolbox
#  Config settings.conf, excludes.conf, caches.local.conf, bookmarks.conf here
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
# prog_step/prog_total count a background job's units for the busy bar
# (lib/tui.sh); cache_job also runs under --list without the library, where
# counting is a no-op (there is no busy bar outside the main UI).
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 volumes  1 explore  2 caches  3 large  4 dupes  5 files
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
SUBTITLE="volumes, folders, caches, files, cleanup"
SHEET_FULL=(VOLUMES EXPLORE CACHES LARGE DUPES FILES)
SHEET_ABBR=(VOL DIR CACHE BIG DUP FILE)
SHEET_COUNTED=(1 1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" " # marks: FILES only (item_key)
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
CNT=("" "" "" "" "" "")
LOADED=0
JOB=""   # scan | caches | explore | files | large | dupes | act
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
SHOW_EX=0     # X: show excluded rows (dim) so x can bring them back

# Volumes
V_DEV=() V_MNT=() V_GO=() V_SHOW=() V_KB=() V_USED=() V_FREE=() V_PCT=()
V_FS=() V_OPT=() V_INO=() V_PSEUDO=()
# Explore: the children of X_DIR
X_DIR=""
X_NAME=() X_TYPE=() X_BYTES=() X_MT=() X_LINK=() X_KB=() X_PART=() X_EXCL=()
X_ORD=()
X_STATE=none # none | listing | measuring | done | error
X_ERR=""
X_TOTAL=-1
X_WANT="" # select this child once it is listed (after going up)
# Caches (only the entries that exist here)
K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
CP_PATH=() CP_K=() # every existing cache path and its entry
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

# Files (sheet 06): the entries of FM_DIR, read by one ls (no du)
FM_DIR="" FM_TARGET=""
FM_NAME=() FM_TYPE=() FM_MODE=() FM_UID=() FM_GID=() FM_BYTES=() FM_MT=() FM_LINK=() FM_ISDIR=()
FM_HID=() # Windows hidden / system attribute (hidden like dot names until .)
FM_ORD=()
FM_STATE=none # none | listing | done | error
FM_ERR=""
FM_WANT="" # select this entry once it is listed (after going up, a rename, a new file)
FM_SORT=0  # S: 0 name  1 size  2 modified  3 type
FM_SORTS=(name size modified type)
FM_HIDDEN=0  # .: show entries whose name starts with a dot
CLIP=()      # the file clipboard: absolute paths (y copy / m move; P pastes)
CLIP_MODE="" # copy | move
BOOK=()      # bookmarked folders (bookmarks.conf)
BOOK_FILE=${DISK_BOOKMARKS:-"${SCRIPT_DIR}/bookmarks.conf"}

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
	local t=$1 out=$2 pid n=0
	shift 2
	"$@" >"$out" 2>/dev/null &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		((n >= t)) && {
			kill "$pid" 2>/dev/null
			break
		}
		sleep 1
		n=$((n + 1))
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
	printf 'Q|volumes\n'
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
				line=$(du -sk -- "$p" 2>/dev/null)
				kb=${line%%[[:space:]]*}
				[[ $kb =~ ^[0-9]+$ ]] || kb=0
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
	rm -f -- "$zf"
	printf 'O|%s\n' "$line"
	return 0
}

f_entry() { # ls_read callback of files_job (uses its n, s, sf, hs, hp, ids_u, ids_g)
	local e k=""
	nm_enc "$LE_NAME"
	e=$NE
	nm_enc "$LE_LINK"
	local hid=0
	[[ -n $hs && $hs == *"$US$LE_NAME$US"* ]] && hid=1
	if ((! hid && ${#hp[@]})) && [[ $LE_NAME == *[![:print:]]* || $LE_NAME == *[!\ -~]* ]]; then
		local LC_ALL=C pt
		for pt in "${hp[@]}"; do
			# shellcheck disable=SC2053
			[[ $LE_NAME == $pt ]] && hid=1 && break
		done
	fi
	printf 'F|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$LE_TYPE" "$LE_MODE" "$LE_UID" "$LE_GID" \
		"$LE_SIZE" "$LE_DATE" "${NE//|/!}" "$hid" "$e"
	# Sort keys (a "/" cannot be part of a name, so it separates safely)
	case $s in
	1) printf '%s/%s\n' "$LE_SIZE" "$n" ;;
	3)
		[[ $LE_NAME == ?*.* ]] && k=${LE_NAME##*.}
		nm_enc "$k"
		printf '%s/%s/%s\n' "$NE" "$e" "$n"
		;;
	*) printf '%s/%s\n' "$e" "$n" ;;
	esac >>"$sf"
	[[ $ids_u == *" $LE_UID "* ]] || ids_u+="$LE_UID "
	[[ $ids_g == *" $LE_GID "* ]] || ids_g+="$LE_GID "
	n=$((n + 1))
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

fm_ids() { # "uids" "gids" : U| / W| lines naming the ids the UI does not know yet
	local u g k nm id want_u="" want_g="" found=" " n=0 rest
	for u in $1; do
		k=_UN_$u
		[[ -n ${!k:-} ]] || want_u+=" $u"
	done
	for g in $2; do
		k=_GN_$g
		[[ -n ${!k:-} ]] || want_g+=" $g"
	done
	if [[ -n $want_u ]]; then
		nm=${USER:-${USERNAME:-${LOGNAME:-}}}
		if [[ -n $nm && " $want_u " == *" ${UID:-x} "* ]]; then
			printf 'U|%s|%s\n' "$UID" "$nm"
			found+="$UID "
		fi
		rest=""
		if command -v getent >/dev/null 2>&1; then
			# shellcheck disable=SC2086
			rest=$(getent passwd $want_u 2>/dev/null)
		elif [[ -r /etc/passwd ]]; then
			rest=$(<"/etc/passwd")
		fi
		while IFS=: read -r nm k id k; do
			[[ -n $id && " $want_u " == *" $id "* && $found != *" $id "* ]] || continue
			printf 'U|%s|%s\n' "$id" "$nm"
			found+="$id "
		done <<EOF
$rest
EOF
		for u in $want_u; do # macOS directory users, Git Bash accounts: id asks the system
			[[ $found == *" $u "* ]] && continue
			n=$((n + 1))
			((n > 6)) && break
			nm=$(id -un "$u" 2>/dev/null) && [[ -n $nm ]] && printf 'U|%s|%s\n' "$u" "$nm"
		done
	fi
	if [[ -n $want_g ]]; then
		found=" "
		rest=""
		if command -v getent >/dev/null 2>&1; then
			# shellcheck disable=SC2086
			rest=$(getent group $want_g 2>/dev/null)
		elif [[ -r /etc/group ]]; then
			rest=$(<"/etc/group")
		fi
		while IFS=: read -r nm k id k; do
			[[ -n $id && " $want_g " == *" $id "* && $found != *" $id "* ]] || continue
			printf 'W|%s|%s\n' "$id" "$nm"
			found+="$id "
		done <<EOF
$rest
EOF
		if [[ $OSK == win ]] && command -v mkgroup >/dev/null 2>&1; then # Git Bash: no /etc/group
			while IFS=: read -r nm k id k; do
				[[ -n $id && " $want_g " == *" $id "* && $found != *" $id "* ]] || continue
				printf 'W|%s|%s\n' "$id" "$nm"
				found+="$id "
			done <<EOF
$(mkgroup -c 2>/dev/null)
EOF
		fi
		g=${GROUPS[0]:-x}
		if [[ " $want_g " == *" $g "* && $found != *" $g "* ]]; then
			nm=$(id -gn 2>/dev/null) && [[ -n $nm && $nm != *[!A-Za-z0-9._\ -]* ]] && printf 'W|%s|%s\n' "$g" "$nm"
		fi
	fi
	return 0
}

files_job() { # dir sort : one ls of the folder (no du); O| is the order for the sort
	local dir=$1 s=$2 line n=0 sf fl=-lniA k i out hs="" apid="" ids_u=" " ids_g=" "
	local -a hp=()
	[[ -d $dir && -r $dir ]] || {
		printf 'X|cannot read this folder\n'
		return 0
	}
	sf="${BG_OUT:-${TMPDIR:-/tmp}/disk-f.$$}.s"
	: >"$sf"
	((s == 2)) && fl=-lniAt    # newest first: ls orders it, no date parsing here
	if [[ $OSK == win ]]; then # hidden / system attributes, read beside ls
		win_attrib "$dir" >"$sf.a" 2>/dev/null &
		apid=$!
	fi
	out=$(LC_ALL=C ls $fl -- "$dir" 2>/dev/null)
	if [[ -n $apid ]]; then
		wait "$apid"
		while IFS= read -r line; do
			case $line in
			N\|*) hs+="$US${line#N|}" ;;
			P\|*) hp+=("${line#P|}") ;;
			esac
		done <"$sf.a"
		[[ -n $hs ]] && hs+=$US
		rm -f -- "$sf.a"
	fi
	ls_read "$dir" f_entry <<EOF
$out
EOF
	line=""
	case $s in
	2) for ((i = 0; i < n; i++)); do line+="$i "; done ;;
	1)
		while IFS= read -r k; do line+="${k##*/} "; done <<EOF
$(LC_ALL=C sort -t/ -k1,1nr -- "$sf" 2>/dev/null)
EOF
		;;
	*)
		while IFS= read -r k; do line+="${k##*/} "; done <<EOF
$(LC_ALL=C sort -f -- "$sf" 2>/dev/null)
EOF
		;;
	esac
	rm -f -- "$sf"
	printf 'O|%s\n' "$line"
	fm_ids "$ids_u" "$ids_g"
	return 0
}

fm_reset() { # dir : forget the listing (a new folder is being read)
	FM_DIR=$1
	FM_NAME=() FM_TYPE=() FM_MODE=() FM_UID=() FM_GID=() FM_BYTES=() FM_MT=() FM_LINK=() FM_ISDIR=()
	FM_HID=()
	FM_ORD=()
	FM_STATE=listing
	FM_ERR=""
}

fm_apply() { # stdin: files_job output
	local tag a b c d e f g x h p
	while IFS='|' read -r tag a b c d e f g x h; do
		case $tag in
		F)
			FM_TYPE+=("$a")
			FM_MODE+=("$b")
			FM_UID+=("$c")
			FM_GID+=("$d")
			FM_BYTES+=("$e")
			FM_MT+=("$f")
			nm_dec "$g"
			FM_LINK+=("$ND")
			FM_HID+=("$x")
			nm_dec "$h"
			h=$ND
			FM_NAME+=("$h")
			if [[ $a == d ]]; then
				FM_ISDIR+=(1)
			elif [[ $a == l ]]; then # a link to a folder opens like one
				if [[ $FM_DIR == / ]]; then p="/$h"; else p="$FM_DIR/$h"; fi
				if [[ -d $p ]]; then FM_ISDIR+=(1); else FM_ISDIR+=(0); fi
			else
				FM_ISDIR+=(0)
			fi
			;;
		O) read -ra FM_ORD <<<"$a" ;;
		U) [[ $a =~ ^[0-9]+$ ]] && printf -v "_UN_$a" '%s' "$b" ;;
		W) [[ $a =~ ^[0-9]+$ ]] && printf -v "_GN_$a" '%s' "$b" ;;
		X)
			FM_STATE=error
			FM_ERR=$a
			;;
		esac
	done
	[[ $FM_STATE == error ]] || FM_STATE=done
	return 0
}

prune_args() { # -> PA: find arguments that skip excluded folders
	local e
	PA=()
	((${#EX_LIST[@]})) || return 0
	PA=("(")
	for e in "${EX_LIST[@]}"; do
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
	local root=$1 min=$2 line tmp b
	tmp="${BG_OUT:-${TMPDIR:-/tmp}/disk-l.$$}.l"
	: >"$tmp"
	prune_args
	ls_read "" large_entry < <(LC_ALL=C find "$root" -xdev ${PA[@]+"${PA[@]}"} -type f -size +"${min}k" -exec ls -lnid -- {} + 2>/dev/null)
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

# --- Applying job output (fork-free) -------------------------------------------
kb_add() { # cp-index kb : fold one cache path's size into its entry (-1 = unknown)
	local k n
	[[ $1 =~ ^[0-9]+$ ]] && (($1 < ${#CP_PATH[@]})) || return 1
	k=${CP_K[$1]:-}
	[[ -n $k ]] || return 1
	n=$2
	[[ $n =~ ^-?[0-9]+$ ]] || n=-1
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
	local -a mfs=() mopt=() mmp=() ip=() imp=()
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
		Q) got=1 ;;
		esac
	done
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
	files)
		fm_reset "$FM_TARGET"
		home_short "$FM_DIR"
		BUSY_MSG="listing ${HSP}…"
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
	esac
	if ((UI_ACTIVE)); then # paint before forking (a fork is slow on Windows)
		build_list
		render
	fi
	case $j in
	scan) bg_start scan_job ;;
	caches) bg_start cache_job "$CACHE_ONLY" ;;
	explore) bg_start explore_job "$X_DIR" ;;
	files) bg_start files_job "$FM_DIR" "$FM_SORT" ;;
	large) bg_start large_job "$LG_ROOT" "$LARGE_KB" ;;
	dupes) bg_start dupes_job "$DP_ROOT" "$DUPE_KB" ;;
	esac && return 0
	# No temp dir for a background job: run it in the foreground.
	BG_OUT="${TMPDIR:-/tmp}/disk-fg.$$"
	case $j in
	scan) scan_job >"$BG_OUT" ;;
	caches) cache_job "$CACHE_ONLY" >"$BG_OUT" ;;
	explore) explore_job "$X_DIR" >"$BG_OUT" ;;
	files) files_job "$FM_DIR" "$FM_SORT" >"$BG_OUT" ;;
	large) large_job "$LG_ROOT" "$LARGE_KB" >"$BG_OUT" ;;
	dupes) dupes_job "$DP_ROOT" "$DUPE_KB" >"$BG_OUT" ;;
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
	if [[ $1 == files && -n $FM_WANT ]]; then
		((SHEET == 5)) && restore_sel "$FM_WANT"
		FM_WANT=""
	fi
}

want_job() { # job : run it now, or after the current one
	local j=$1 cur=$JOB
	if [[ -z $cur ]]; then
		run_job "$j"
		return 0
	fi
	[[ $cur == "$j" && $j != explore && $j != files ]] && return 0
	# The job the user just asked for pre-empts a background one; a new folder
	# (explore, files) pre-empts everything. The interrupted job is queued to
	# start over.
	if [[ $cur != act ]] && [[ $j == explore || $j == files || ($cur != explore && $cur != files) ]]; then
		bg_stop
		JOB=""
		case $cur in
		large) LG_STATE=none ;;
		dupes) DP_STATE=none ;;
		scan) q_add scan front ;;
		caches)
			CACHES_STATE=none
			CACHE_ONLY=""
			q_add caches front
			;;
		explore) [[ $j == explore ]] || q_add explore front ;;
		files)
			if [[ $j == files ]]; then :; else
				FM_TARGET=$FM_DIR
				q_add files front
			fi
			;;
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
	case $SHEET in
	1) [[ $X_STATE == none ]] || return 1 ;;
	2) [[ $CACHES_STATE == none ]] || return 1 ;;
	3) [[ $LG_STATE == none ]] || return 1 ;;
	4) [[ $DP_STATE == none ]] || return 1 ;;
	5)
		[[ $FM_STATE == none ]] || return 1
		[[ -n $FM_TARGET ]] || FM_TARGET=${X_DIR:-$X_TARGET}
		;;
	*) return 1 ;;
	esac
	case $SHEET in
	1) run_job explore ;;
	2) run_job caches ;;
	5) run_job files ;;
	3) run_job large ;;
	4) run_job dupes ;;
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
	case $SHEET in
	0) SK2=${V_MNT[$GI]} ;;
	1) if ((GI < 0)); then SK2=".."; else SK2=${X_NAME[$GI]}; fi ;;
	2) SK2=${K_ID[$GI]} ;;
	3) SK2=${G_PATH[$GI]} ;;
	4) SK2=${D_PATHS[$GI]%%"$US"*} ;;
	5) if ((GI < 0)); then SK2=".."; else SK2=${FM_NAME[$GI]}; fi ;;
	esac
	return 0
}

restore_sel() { # key : select the row with that identity again
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $SHEET in
		0) [[ ${V_MNT[$i]} == "$k" ]] ;;
		1) if ((i < 0)); then [[ $k == ".." ]]; else [[ ${X_NAME[$i]} == "$k" ]]; fi ;;
		2) [[ ${K_ID[$i]} == "$k" ]] ;;
		3) [[ ${G_PATH[$i]} == "$k" ]] ;;
		5) if ((i < 0)); then [[ $k == ".." ]]; else [[ ${FM_NAME[$i]} == "$k" ]]; fi ;;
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
			case $j in scan) LOADED=1 ;; large) LG_STATE=done ;; dupes) DP_STATE=done ;; explore) X_STATE=done ;; files) FM_STATE=done ;; caches) CACHES_STATE=done CLEAN_ID="" ;; esac
		fi
		job_after "$j" "$k"
		next_job || lazy_job
		return 0
	fi
	next_job && return 0
	lazy_job && return 0
	return 1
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

build_list() {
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
	CNT[5]=""
	[[ $FM_STATE == none ]] || CNT[5]=${#FM_NAME[@]}
	case $SHEET in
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
		if [[ $FM_STATE != none ]] && fm_has_up; then
			add_row -1 ".." up d "" ".."
		fi
		# Folders first, each group in the order of the sort (FM_ORD).
		local pass
		for pass in 1 0; do
			for i in ${FM_ORD[@]+"${FM_ORD[@]}"}; do
				((i < ${#FM_NAME[@]})) || continue
				((FM_ISDIR[i] == pass)) || continue
				nm=${FM_NAME[$i]}
				((FM_HIDDEN)) || [[ $nm != .* && ${FM_HID[$i]:-0} != 1 ]] || continue
				vis_name "$nm"
				nm=$VN
				fm_row "$i"
				((FM_ISDIR[i])) && nm+=/
				add_row "$i" "$nm" "$XS" "$XC" "$XA" "${FM_NAME[$i]}"
			done
		done
		;;
	esac
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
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

fm_has_up() { # 0 when the files folder has a parent worth showing
	[[ $FM_DIR == / ]] && return 1
	[[ $OSK == win && $FM_DIR =~ ^/[a-z]$ ]] && return 1
	return 0
}

fm_path() { # entry index -> FP, its full path
	if [[ $FM_DIR == / ]]; then FP="/${FM_NAME[$1]}"; else FP="${FM_DIR}/${FM_NAME[$1]}"; fi
}

fm_row() { # entry index -> XS (status) XC (dot code) XA (aux)
	local i=$1
	XA=""
	XC=d
	if ((FM_ISDIR[i])); then
		XS=dir
		XC=g
		[[ ${FM_TYPE[$i]} == l ]] && XS="dir →"
	else
		kb_human $(((FM_BYTES[i] + 1023) / 1024))
		XS=$KBH
		((FM_BYTES[i] < 1024)) && XS="${FM_BYTES[$i]}B"
		[[ ${FM_TYPE[$i]} == l ]] && XS="link"
		[[ ${FM_TYPE[$i]} == o ]] && XS="special"
		[[ ${FM_MODE[$i]} == -??x* ]] && XC=y # executable
		ext_of "${FM_NAME[$i]}"
		XA=$EXT
	fi
	if [[ ${CLIP_MODE} == move ]] && clip_has "${FM_NAME[$i]}"; then XA=cut; fi
	return 0
}

clip_has() { # name : 0 when FM_DIR/name is on the clipboard
	local p c
	if [[ $FM_DIR == / ]]; then p="/$1"; else p="$FM_DIR/$1"; fi
	for c in ${CLIP[@]+"${CLIP[@]}"}; do [[ $c == "$p" ]] && return 0; done
	return 1
}

item_key() { # sheet index -> IK, the item's identity for marks (FILES only)
	IK=""
	(($1 == 5 && $2 >= 0)) || return 0
	IK=${FM_NAME[$2]:-}
	IK=${IK// /$US} # marks are kept space-separated
}

# --- Detail pane ---------------------------------------------------------------
fm_parent() { # -> FPA, the files folder's parent
	FPA=${FM_DIR%/*}
	[[ -z $FPA ]] && FPA=/
}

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
		((cnt == n && v <= tv[cnt - 1])) && continue
		j=$cnt
		((cnt < n)) && cnt=$((cnt + 1))
		((j >= n)) && j=$((n - 1))
		while ((j > 0 && tv[j - 1] < v)); do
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
	local i=$1 code=g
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
	[[ -n ${V_OPT[$i]} ]] && det_field options "${V_OPT[$i]}"
	((V_PCT[i] >= 95)) && DL+=("${RE}almost full — see CACHES and LARGE${R}")
	local uh fh k vc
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
	dl_keys "p|all filesystems" "J|jump" "R|re-measure"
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
	dl_keys "d|delete" "x|exclude" "M|files" "O|file manager" "Bksp|up"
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

det_file() {
	local i=$1 what
	if ((i < 0)); then
		fm_parent
		home_short "$FPA"
		det_head ".."
		dl_wrap "$TX" "Up to $HSP"
		cta_mark
		dl_cta d "parent" "go up"
		dl_keys "Bksp|up" "J|jump" "i|new"
		return
	fi
	fm_row "$i"
	fm_path "$i"
	case ${FM_TYPE[$i]} in d) what=folder ;; f) what=file ;; l) what=link ;; *) what=special ;; esac
	[[ ${FM_TYPE[$i]} == l ]] && ((FM_ISDIR[i])) && what="link to a folder"
	vis_name "${FM_NAME[$i]}"
	det_head "$VN"
	det_state "$XC" "$what"
	((FM_ISDIR[i])) || det_field size "${FM_BYTES[$i]} bytes"
	det_field modified "${FM_MT[$i]}"
	det_field mode "${FM_MODE[$i]}"
	local un=_UN_${FM_UID[$i]} gn=_GN_${FM_GID[$i]}
	det_field owner "${!un:-uid ${FM_UID[$i]}} · ${!gn:-gid ${FM_GID[$i]}}"
	((${FM_HID[$i]:-0})) && det_field attrib "hidden (Windows)"
	vis_name "${FM_LINK[$i]}"
	[[ -n $VN ]] && det_field target "$VN"
	home_short "$FP"
	vis_name "$HSP"
	det_long path "$VN" 2
	if ((${#CLIP[@]})); then
		DL+=("${DI}clipboard: ${#CLIP[@]} to ${CLIP_MODE} — P pastes here${R}")
	fi
	cta_mark
	if ((FM_ISDIR[i])); then
		dl_cta "$XC" "$what" "open"
		dl_keys "n|rename" "y|copy" "m|move" "d|delete" "z|archive" "M|sizes"
	elif is_archive "${FM_NAME[$i]}"; then
		dl_cta "$XC" "archive" "list"
		dl_keys "Z|extract" "n|rename" "y|copy" "m|move" "d|delete"
	else
		dl_cta "$XC" "$what" "view"
		dl_keys "e|edit" "n|rename" "y|copy" "m|move" "d|delete" "O|open"
	fi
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
	det_field modified "${G_MT[$i]}"
	home_short "${G_PATH[$i]%/*}"
	det_field folder "$HSP"
	local sz=$KBH
	top_bars "largest files" G_BYTES "$i" g
	cta_mark
	dl_cta "$code" "$sz" "view"
	dl_keys "d|delete" "x|exclude" "O|file manager" "S|min size"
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

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	local t
	case $SHEET in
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
		hum "$LARGE_KB"
		home_short "${LG_ROOT:-$X_TARGET}"
		t=$HSP
		case $LG_STATE in
		running) dl_wrap "$TX" "Searching $t for files over ${HU}… found $LG_FOUND so far." ;;
		*) dl_wrap "$TX" "No files over $HU under $t." ;;
		esac
		DL+=("")
		dl_keys "S|min size" "R|search again" "J|other folder"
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
		home_short "${FM_TARGET:-$X_TARGET}"
		case $FM_STATE in
		none | listing) DL+=("${DI}listing ${HSP}…${R}") ;;
		error) dl_wrap "$RE" "$FM_ERR: $HSP" ;;
		*)
			if ((${#FM_NAME[@]})); then
				DL+=("${DI}only hidden entries — . shows them${R}")
			else
				DL+=("${DI}empty folder${R}")
			fi
			;;
		esac
		DL+=("")
		((${#CLIP[@]})) && DL+=("${DI}clipboard: ${#CLIP[@]} to ${CLIP_MODE} — P pastes here${R}")
		dl_keys "i|new" "P|paste" "J|jump" "Bksp|up"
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
	case $SHEET in
	0) det_volume "$GI" ;;
	1) det_child "$GI" ;;
	2) det_cache "$GI" ;;
	3) det_large "$GI" ;;
	4) det_dupe "$GI" ;;
	5) det_file "$GI" ;;
	esac
	det_trim "${1:-0}"
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=open
	if ! sel_gi; then
		PRIM=refresh
		return
	fi
	case $SHEET in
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
		if ((GI < 0)); then
			PRIM=up
		elif ((FM_ISDIR[GI])); then
			PRIM=open
		elif is_archive "${FM_NAME[$GI]}"; then
			PRIM=list
		else
			PRIM=view
		fi
		;;
	esac
}

# --- Sheet-layer hooks ----------------------------------------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("p|all fs" "J|jump" "R|re-measure") ;;
	1) KK=("d|delete" "Bksp|up" "J|jump" "M|files" "x|exclude" "O|open" "v|view" "B|bookmark" "R|re-measure" "X|excluded") ;;
	2) KK=("c|clean" "v|view" "R|re-measure") ;;
	3) KK=("d|delete" "S|min size" "x|exclude" "R|search" "O|open" "v|view") ;;
	4) KK=("d|keep one" "S|min size" "R|search" "v|view") ;;
	5)
		KK=()
		((${#CLIP[@]})) && KK=("P|paste")
		KK+=("Bksp|up" "i|new" "n|rename" "d|delete" "y|copy" "m|move" "e|edit" "Space|mark"
			"S|sort" ".|hidden" "J|jump" "z|archive" "M|sizes" "C|duplicate" "A|mode" "O|open")
		;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} over 85%  ${R}${RE}●${R}${DI} over 95%${R}"
		ST_P="  ● ok  ● over 85%  ● over 95%"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} folder  ${R}${DI}○ file  ${R}${YE}●${R}${DI} partly unreadable${R}"
		ST_P="  ● folder  ○ file  ● partly unreadable"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} folder  ${R}${DI}○ file  ${R}${YE}●${R}${DI} executable${R}"
		ST_P="  ● folder  ○ file  ● executable"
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
	case $SHEET in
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
		CNP="${#FM_NAME[@]} items  ·  by ${FM_SORTS[$FM_SORT]}"
		((FM_HIDDEN)) && CNP+=" + hidden"
		((${#CLIP[@]})) && CNP+="  ·  ${#CLIP[@]} to ${CLIP_MODE}"
		;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local p=$X_TARGET m
	case $SHEET in
	3) p=${LG_ROOT:-$X_TARGET} ;;
	4) p=${DP_ROOT:-$X_TARGET} ;;
	5) p=${FM_DIR:-${FM_TARGET:-$X_TARGET}} ;;
	esac
	home_short "$p"
	p=$HSP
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
	case $SHEET in
	0) EMSG="reading volumes…" ;;
	1) if [[ $X_STATE == done ]]; then EMSG="empty folder — Bksp goes up"; else EMSG="reading the folder…"; fi ;;
	2) EMSG="no known caches here" ;;
	3) if [[ $LG_STATE == running ]]; then EMSG="searching for large files…"; else EMSG="no large files — S lowers the bar"; fi ;;
	4) if [[ $DP_STATE == running ]]; then EMSG="looking for duplicates…"; else EMSG="no duplicates found"; fi ;;
	5) if [[ $FM_STATE == done ]]; then EMSG="empty folder — i new · Bksp up"; else EMSG="listing the folder…"; fi ;;
	esac
}

NEXT_DIR=""
on_return() { # after term_close: open a folder, or rerun what an action changed
	local d j
	if [[ -n $NEXT_DIR ]]; then
		d=$NEXT_DIR
		NEXT_DIR=""
		if ((SHEET == 5)); then
			fm_go "$d"
		else
			((SHEET == 1)) || set_sheet 1
			go_dir "$d"
		fi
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
		*[[:space:]\"\'\$\>\<\|\;\&\(\)]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}6${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R} ${DI}/${R} ${B}R${R}          refresh / measure again"
		""
		"${A}volumes${R}        ${B}Enter${R} explore ${DI}·${R} ${B}p${R} all filesystems"
		"${A}explore${R}        ${B}Enter${R} open ${DI}·${R} ${B}Bksp${R} up ${DI}·${R} ${B}J${R} jump to a path"
		"               ${B}d${R} delete ${DI}(trash first)${R} ${DI}·${R} ${B}x${R} exclude ${DI}·${R} ${B}X${R} show excluded"
		"               ${B}O${R} file manager ${DI}·${R} ${B}v${R} view"
		"${A}caches${R}         ${B}c${R} ${DI}/${R} ${B}Enter${R} clean with the tool's own command"
		"${A}large${R} ${DI}·${R} ${A}dupes${R}  search the EXPLORE folder ${DI}·${R} ${B}S${R} min size ${DI}·${R} ${B}+${R} find more"
		"               ${B}d${R} delete ${DI}/${R} keep one copy (checked with cmp)"
		"${A}files${R}          ${B}Enter${R} open ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}C${R} duplicate"
		"               ${B}Space${R} mark ${DI}·${R} ${B}a${R} all ${DI}·${R} ${B}y${R} copy ${DI}·${R} ${B}m${R} move ${DI}·${R} ${B}P${R} paste here"
		"               ${B}d${R} delete ${DI}·${R} ${B}A${R} chmod ${DI}·${R} ${B}z${R} archive ${DI}·${R} ${B}Z${R} extract"
		"               ${B}S${R} sort ${DI}·${R} ${B}.${R} hidden ${DI}·${R} ${B}O${R} open with app ${DI}·${R} ${B}Y${R} copy path"
		"${A}folders${R}        ${B}J${R} jump ${DI}(bookmark numbers)${R} ${DI}·${R} ${B}B${R} bookmark ${DI}·${R} ${B}M${R} explore ${DI}↔${R} files"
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
	if [[ -n $h ]] && [[ $r == "$h" || $h == "$r"/* ]]; then
		GUARD_WHY="that is your home folder (or above it)"
		return 1
	fi
	if [[ -n $TOOLBOX_ROOT ]] && [[ $r == "$TOOLBOX_ROOT" || $r == "$TOOLBOX_ROOT"/* || $TOOLBOX_ROOT == "$r"/* ]]; then
		GUARD_WHY="that is (or holds) this toolbox"
		return 1
	fi
	if [[ -n $h ]]; then
		for e in Desktop Documents Downloads Pictures Music Videos Movies Library AppData OneDrive \
			Applications Public .config .local .cache; do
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
fm_need() { # key : 0 when FILES is showing a listed folder
	if ((SHEET != 5)); then
		not_here "$1" "file operations work on FILES (sheet 6)"
		return 1
	fi
	[[ $FM_STATE == done && -n $FM_DIR ]] && return 0
	toast "$1: the folder is still being read" "$YE"
	return 1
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

fm_done() { # [name to select] : after a change, read FILES again
	dir_changed "$FM_DIR"
	FM_WANT=${1:-}
	[[ -z $FM_WANT ]] && sel_key && FM_WANT=$SK2
	FM_TARGET=$FM_DIR
	MARKS=" "
	RET_JOB=files
}

fm_join() { # dir name -> FJ
	if [[ $1 == / ]]; then FJ="/$2"; else FJ="$1/$2"; fi
}

new_live() { # form hook
	form_off ed 1
	[[ $k == file ]] && form_off ed 0
	return 0
}

new_check() { # form check -> p
	ok_fname "$n" || {
		form_bad n "$FNW"
		return 1
	}
	fm_join "$FM_DIR" "$n"
	p=$FJ
	if [[ -e $p || -L $p ]]; then
		form_bad n "$n already exists"
		return 1
	fi
}

do_new() { # i : a new folder or an empty file here
	local k n p="" ed
	fm_need i || return
	home_short "$FM_DIR"
	t_open "New — in $HSP"
	form_new
	form_add k create pick folder "" "folder|file"
	form_add n name text
	form_add ed "open in editor" yn n
	form_run Create new_check new_live || {
		term_close "nothing created"
		return
	}
	if [[ $k == folder ]]; then
		run_shown w_root "$FM_DIR" mkdir -- "$p"
	else
		run_shown w_root "$FM_DIR" touch -- "$p"
	fi
	fm_done "$n"
	if [[ ! -e $p ]]; then
		term_close "could not create $n" "$RE"
		return
	fi
	[[ $k == file && $ed == y ]] && edit_file "$p"
	term_close "✔ created $k $n" "$GR"
}

do_rename() { # n : rename the selected entry
	local old new p q
	fm_need n || return
	sel_gi && ((GI >= 0)) || return
	old=${FM_NAME[$GI]}
	fm_path "$GI"
	p=$FP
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
	fm_join "$FM_DIR" "$new"
	q=$FJ
	# On a case-insensitive disk "a" -> "A" is the same file: that rename is fine.
	if [[ -e $q || -L $q ]] && ! [[ $q -ef $p ]]; then
		printf '\n  %s%s already exists — not renamed.%s\n' "$YE" "$new" "$R"
		term_close "$new already exists" "$YE"
		return
	fi
	printf '\n'
	run_shown w_root "$FM_DIR" mv -- "$p" "$q"
	memo_drop_down "$p"
	if [[ -e $q || -L $q ]] && ((RC == 0)); then
		fm_done "$new"
		term_close "✔ renamed to $new" "$GR"
	else
		fm_done "$old"
		term_close "could not rename $old" "$RE"
	fi
}

do_edit() { # e : open the selected file in the editor
	local p a
	fm_need e || return
	sel_gi && ((GI >= 0)) || return
	if ((FM_ISDIR[GI])); then
		toast "e edits files — Enter opens a folder" "$YE"
		return
	fi
	fm_path "$GI"
	p=$FP
	t_open "Edit — ${FM_NAME[$GI]}"
	if ((FM_BYTES[GI] > 10485760)); then
		kb_human $((FM_BYTES[GI] / 1024))
		ask a "  It is $KBH — open it in the editor anyway? [y/N] "
		if [[ $a != [yY]* ]]; then
			term_close "not opened"
			return
		fi
	fi
	edit_file "$p"
	case $? in
	0)
		fm_done "${FM_NAME[$GI]}"
		term_close "✔ ${FM_NAME[$GI]} saved" "$GR"
		;;
	1) term_close "${FM_NAME[$GI]} unchanged" ;;
	*) term_close "could not open ${FM_NAME[$GI]}" "$RE" ;;
	esac
}

do_duplicate() { # C : a copy next to each target ("name (copy).ext")
	local i n=0 bad=0 last=""
	fm_need C || return
	fm_targets || return
	home_short "$FM_DIR"
	t_open "Duplicate — ${#FT[@]} item(s) in $HSP"
	for i in "${FT[@]}"; do
		fm_path "$i"
		keep_both "$FM_DIR" "${FM_NAME[$i]}"
		fm_join "$FM_DIR" "$KBN"
		if fm_xfer cp "$FP" "$FJ" 0; then
			n=$((n + 1))
			last=$KBN
		else
			bad=$((bad + 1))
		fi
	done
	fm_done "$last"
	if ((bad)); then term_close "$n copied, $bad failed" "$RE"; else term_close "✔ $n copied" "$GR"; fi
}

do_clip() { # copy|move : put the targets on the file clipboard
	local i mode=$1 bad="" w=y
	[[ $mode == move ]] && w=m
	fm_need "$w" || return
	fm_targets || return
	CLIP=()
	for i in "${FT[@]}"; do
		fm_path "$i"
		if [[ $mode == move ]] && ! guard_path "$FP"; then
			bad="${FM_NAME[$i]}: $GUARD_WHY"
			continue
		fi
		CLIP+=("$FP")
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
	if ! writable "$FM_DIR" || { [[ $op == mv ]] && ! writable "$sd"; } || { ((merge)) && ! writable "$dst"; }; then
		run_shown as_root "${cmd[@]}"
		if ((RC == 0 && merge)) && [[ $op == mv ]]; then run_shown as_root rm -rf -- "$src"; fi
		return "$RC"
	fi
	cmd_label "${cmd[@]}"
	printf '  %s$ %s%s\n\n' "$DI" "$SHOWN" "$R"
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
	fm_need P || return
	if ((${#CLIP[@]} == 0)); then
		toast "the clipboard is empty — y copies, m moves" "$YE"
		return
	fi
	home_short "$FM_DIR"
	t_open "Paste — ${#CLIP[@]} item(s) to ${CLIP_MODE} into $HSP"
	real_dir "$FM_DIR" && rd=$RD || rd=$FM_DIR
	for src in "${CLIP[@]}"; do
		name=${src##*/}
		fm_join "$FM_DIR" "$name"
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
					run_shown w_root "$FM_DIR" rm -f -- "$dst" || {
						bad=$((bad + 1))
						continue
					}
				fi
				;;
			*)
				keep_both "$FM_DIR" "$name"
				fm_join "$FM_DIR" "$KBN"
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
	fm_done "$last"
	if ((bad)); then
		term_close "$n pasted, $bad failed, $skip skipped" "$RE"
	elif ((skip)); then
		term_close "$n pasted, $skip skipped" "$YE"
	else
		term_close "✔ $n pasted" "$GR"
	fi
}

fm_delete() { # d on FILES : the marks or the selection (trash first)
	local i p big=0 kb=0 n=0 bad=0 refused=0
	local -a ok=()
	fm_need d || return
	fm_targets || return
	if ((${#FT[@]} == 1)); then
		i=${FT[0]}
		fm_path "$i"
		guard_path "$FP" || {
			toast "refused: $GUARD_WHY" "$RE"
			return
		}
	fi
	home_short "$FM_DIR"
	t_open "Delete — ${#FT[@]} item(s) in $HSP"
	for i in "${FT[@]}"; do
		fm_path "$i"
		p=$FP
		if ! guard_path "$p"; then
			printf '  %s✖ %s — %s%s\n' "$RE" "${FM_NAME[$i]}" "$GUARD_WHY" "$R"
			refused=$((refused + 1))
			continue
		fi
		ok+=("$p")
		if ((FM_ISDIR[i])) && [[ ${FM_TYPE[$i]} != l ]]; then
			big=1 # a folder is not measured here
			printf '  %s/\n' "${FM_NAME[$i]}"
		else
			kb=$((kb + (FM_BYTES[i] + 1023) / 1024))
			kb_human $(((FM_BYTES[i] + 1023) / 1024))
			printf '  %s  %s(%s)%s\n' "${FM_NAME[$i]}" "$DI" "$KBH" "$R"
		fi
	done
	((kb >= 1048576)) && big=1
	printf '\n'
	if ((${#ok[@]} == 0)); then
		term_close "refused: nothing here may be deleted" "$RE"
		return
	fi
	if ! choose_removal "${ok[0]}" "$big"; then
		printf '\n  cancelled — nothing removed.\n'
		term_close "delete cancelled"
		return
	fi
	printf '\n'
	for p in "${ok[@]}"; do
		if remove_path "$p" "$CH"; then
			n=$((n + 1))
			memo_drop_down "$p"
			CLIP_drop "$p"
		else
			bad=$((bad + 1))
		fi
	done
	fm_done ""
	FM_WANT=""
	if ((bad)); then
		term_close "$n removed, $bad failed" "$RE"
	elif [[ $CH == t ]]; then
		term_close "✔ $n moved to $TN" "$GR"
	else
		term_close "✔ $n deleted" "$GR"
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
	fm_need A || return
	if [[ $OSK == win ]]; then
		toast "Windows keeps permissions in ACLs — chmod does not change them here" "$YE"
		return
	fi
	fm_targets || return
	t_open "Permissions — ${#FT[@]} item(s)"
	for i in "${FT[@]}"; do
		printf '  %s  %s\n' "${FM_MODE[$i]}" "${FM_NAME[$i]}"
		((FM_ISDIR[i])) && [[ ${FM_TYPE[$i]} != l ]] && dirs=1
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
		fm_path "$i"
		if [[ -n $r ]] && ! guard_path "$FP"; then
			printf '  %s✖ %s — %s%s\n' "$RE" "${FM_NAME[$i]}" "$GUARD_WHY" "$R"
			bad=$((bad + 1))
			continue
		fi
		if [[ -O $FP ]]; then
			run_shown chmod $r "$m" -- "$FP"
		else
			run_shown as_root chmod $r "$m" -- "$FP"
		fi
		if ((RC == 0)); then n=$((n + 1)); else bad=$((bad + 1)); fi
	done
	fm_done ""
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
		run_shown w_root "$FM_DIR" "$BT" "$@"
	fi
}

do_archive() { # z : pack the targets into one archive here
	local i n def out p kind
	local -a names=()
	fm_need z || return
	fm_targets || return
	for i in "${FT[@]}"; do names+=("./${FM_NAME[$i]}"); done
	if ((${#FT[@]} == 1)); then
		def="${FM_NAME[${FT[0]}]}.tar.gz"
	else
		def="${FM_DIR##*/}.tar.gz"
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
	fm_join "$FM_DIR" "$n"
	out=$FJ
	if [[ -e $out || -L $out ]]; then
		printf '\n  %s%s already exists — nothing packed.%s\n' "$YE" "$n" "$R"
		term_close "$n already exists" "$YE"
		return
	fi
	printf '\n'
	case $kind in
	tgz) run_shown w_root "$FM_DIR" tar -czf "$out" -C "$FM_DIR" "${names[@]}" ;;
	tar) run_shown w_root "$FM_DIR" tar -cf "$out" -C "$FM_DIR" "${names[@]}" ;;
	zip)
		if ! command -v zip >/dev/null 2>&1; then
			if bt_find; then
				bt_run -a -cf "$out" -C "$FM_DIR" "${names[@]}"
			else
				printf '  %sNeither zip nor bsdtar is installed — use .tar.gz instead.%s\n' "$YE" "$R"
				term_close "no zip tool" "$YE"
				return
			fi
		elif ! writable "$FM_DIR"; then
			printf '  %sThis folder is not writable — a zip is made only where you can write.%s\n' "$YE" "$R"
			term_close "not writable" "$YE"
			return
		else
			run_shown sh -c "$ZIPC" sh "$FM_DIR" "$out" "${names[@]}"
		fi
		;;
	esac
	p=$RC
	if ((p)); then
		[[ -f $out ]] && rm -f -- "$out" 2>/dev/null # no half archive left behind
		fm_done ""
		term_close "could not pack $n" "$RE"
		return
	fi
	fm_done "$n"
	term_close "✔ packed ${#FT[@]} item(s) into $n" "$GR"
}

do_extract() { # Z : unpack the selected archive into a new folder (or file, for .gz)
	local p n base dest a
	fm_need Z || return
	sel_gi && ((GI >= 0)) || return
	fm_path "$GI"
	p=$FP
	n=${FM_NAME[$GI]}
	if ! is_archive "$n" || ((FM_ISDIR[GI])); then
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
	fm_join "$FM_DIR" "$base"
	if [[ -e $FJ || -L $FJ ]]; then
		keep_both "$FM_DIR" "$base"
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
	fm_join "$FM_DIR" "$dest"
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
		if writable "$FM_DIR"; then
			run_shown sh -c 'gzip -dc -- "$1" > "$2"' sh "$p" "$dest"
		else
			run_shown as_root sh -c 'gzip -dc -- "$1" > "$2"' sh "$p" "$dest"
		fi
	else
		run_shown w_root "$FM_DIR" mkdir -- "$dest" && case $AK in
		tgz) run_shown w_root "$FM_DIR" tar -xzf "$p" -C "$dest" ;;
		tar) run_shown w_root "$FM_DIR" tar -xf "$p" -C "$dest" ;;
		zip)
			if command -v unzip >/dev/null 2>&1; then
				run_shown w_root "$FM_DIR" unzip -q "$p" -d "$dest"
			else
				bt_find && bt_run -xf "$p" -C "$dest"
			fi
			;;
		esac
	fi
	a=$RC
	fm_done "${dest##*/}"
	if ((a)); then
		term_close "unpacking ${n} failed (exit $a)" "$RE"
	else
		term_close "✔ unpacked into ${dest##*/}" "$GR"
	fi
}

do_copy_path() { # Y : the selected entry's path on the clipboard
	local p
	if ((SHEET == 5)); then
		sel_gi && ((GI >= 0)) || return
		fm_path "$GI"
		p=$FP
	else
		sel_folder
		p=$SFD
	fi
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

fm_go() { # folder : list it on FILES
	local d=$1
	[[ $d != / ]] && d=${d%/}
	FM_TARGET=$d
	SEL=0
	OFF=0
	MARKS=" "
	want_job files
	build_list
}

fm_up() {
	fm_has_up || {
		toast "top of this drive — J jumps anywhere" "$YE"
		return
	}
	fm_parent
	FM_WANT=${FM_DIR##*/}
	fm_go "$FPA"
}

fm_reload() { # [name] : read the files folder again, keeping (or moving) the selection
	local k=${1:-}
	if [[ -z $k ]]; then
		sel_key
		k=$SK2
	fi
	FM_WANT=$k
	FM_TARGET=$FM_DIR
	want_job files
}

cur_dir() { # -> CD_, the folder the visible sheet is in (EXPLORE or FILES)
	if ((SHEET == 5)); then CD_=${FM_DIR:-${FM_TARGET:-$X_TARGET}}; else CD_=${X_DIR:-$X_TARGET}; fi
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
	{
		printf '# Folders bookmarked in the disk tool (B adds / removes, J lists them).\n'
		for b in ${BOOK[@]+"${BOOK[@]}"}; do printf '%s\n' "$b"; done
	} >"$BOOK_FILE"
}

do_bookmark() { # B : bookmark the current folder, or forget it
	local b found=0
	local -a keep=()
	((SHEET == 1 || SHEET == 5)) || {
		not_here B "bookmarks are for EXPLORE and FILES folders"
		return
	}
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

do_other_sheet() { # M : the same folder on the other sheet (FILES <-> EXPLORE)
	case $SHEET in
	5)
		[[ -n $FM_DIR ]] || return
		X_WANT=""
		sel_gi && ((GI >= 0)) && X_WANT=${FM_NAME[$GI]}
		set_sheet 1
		go_dir "$FM_DIR"
		;;
	1)
		FM_WANT=""
		sel_gi && ((GI >= 0)) && FM_WANT=${X_NAME[$GI]}
		set_sheet 5
		fm_go "${X_DIR:-$X_TARGET}"
		;;
	*) not_here M "M switches a folder between EXPLORE (sizes) and FILES" ;;
	esac
}

do_sort() { # S on FILES : name -> size -> modified -> type
	FM_SORT=$(((FM_SORT + 1) % 4))
	fm_reload
	toast "sorted by ${FM_SORTS[$FM_SORT]} (folders first)"
}

do_hidden() { # . on FILES
	((SHEET == 5)) || {
		not_here . "hidden entries are a FILES option"
		return
	}
	FM_HIDDEN=$((! FM_HIDDEN))
	build_list
	if ((FM_HIDDEN)); then toast "showing hidden entries"; else toast "hidden entries hidden"; fi
}

toggle_mark() { # Space : mark / unmark the selection, then move down
	((SHEET == 5)) || {
		not_here Space "marking works on FILES"
		return
	}
	sel_gi && ((GI >= 0)) || return
	item_key 5 "$GI"
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/" $IK "/ }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a : mark every shown entry, or none when all are marked
	local k all=1
	((SHEET == 5)) || {
		not_here a "marking works on FILES"
		return
	}
	for ((k = 0; k < COUNT; k++)); do
		item_key 5 "${F_IDX[$k]}"
		[[ -z $IK || $MARKS == *" $IK "* ]] || {
			all=0
			break
		}
	done
	if ((all)); then
		MARKS=" "
	else
		for ((k = 0; k < COUNT; k++)); do
			item_key 5 "${F_IDX[$k]}"
			[[ -z $IK || $MARKS == *" $IK "* ]] || MARKS+="$IK "
		done
	fi
	build_list
}

fm_targets() { # -> FT (indices): the marked entries, else the selection; 1 when none
	local i
	FT=()
	if [[ $MARKS != " " ]]; then
		for ((i = 0; i < ${#FM_NAME[@]}; i++)); do
			item_key 5 "$i"
			[[ $MARKS == *" $IK "* ]] && FT+=("$i")
		done
	fi
	if ((${#FT[@]} == 0)); then
		sel_gi && ((GI >= 0)) && FT=("$GI")
	fi
	((${#FT[@]} > 0))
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

do_view() { # v (and Enter on files, large files and duplicate groups)
	sel_gi || return
	case $SHEET in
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
		((GI < 0)) && return
		fm_path "$GI"
		t_open "View — ${FM_NAME[$GI]}"
		if [[ -d $FP ]]; then
			page ls -la -- "$FP"
		elif is_archive "$FP"; then
			page archive_list "$FP"
		else
			view_file "$FP"
		fi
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
	case $SHEET in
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
	5)
		SFD=$FM_DIR
		if ((GI >= 0)); then
			fm_path "$GI"
			[[ -d $FP ]] && SFD=$FP
		fi
		;;
	esac
	[[ -z $SFD || $SFD == @* ]] && SFD=$X_DIR
	return 0
}

do_open_fm() { # O : show the folder in the system file manager (FILES: open a file too)
	local w
	sel_folder
	if ((SHEET == 5)) && sel_gi && ((GI >= 0)); then
		fm_path "$GI"
		[[ -f $FP ]] && SFD=$FP
	fi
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

do_delete() { # d on EXPLORE and LARGE (DUPES: keep one copy)
	local p kb gi what=file big=0
	sel_gi || return
	gi=$GI
	case $SHEET in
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
	5)
		fm_delete
		return
		;;
	*)
		not_here d "delete works on EXPLORE, LARGE and FILES (DUPES: keep one copy)"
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

do_clean() { # c / Enter on CACHES
	((SHEET == 2)) || {
		not_here c "clean works on the CACHES sheet"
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
	{
		printf '# Paths the disk tool skips (EXPLORE hides them, LARGE and DUPES do not search them).\n'
		for e in ${EX_LIST[@]+"${EX_LIST[@]}"}; do printf '%s\n' "$e"; done
	} >"$EXCL_FILE"
}

do_exclude() { # x : exclude a path from listings and searches, or include it again
	local p e i found=0
	local -a keep=()
	sel_gi || return
	case $SHEET in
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

do_size() { # S : the minimum size on LARGE / DUPES
	local v cur what
	case $SHEET in
	3)
		cur=$LARGE_KB
		what="Large files: list files over"
		;;
	4)
		cur=$DUPE_KB
		what="Duplicates: compare files over"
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

do_more() { # + : the same search again, keeping twice as many rows
	if ((SHEET == 3 && ${#G_PATH[@]} >= LG_CAP)); then
		LG_CAP=$((LG_CAP * 2))
	elif ((SHEET == 4 && ${#D_N[@]} >= DP_CAP)); then
		DP_CAP=$((DP_CAP * 2))
	elif ((SHEET == 3 || SHEET == 4)); then
		toast "everything that was found is in the list"
		return
	else
		not_here + "find more works on LARGE and DUPES"
		return
	fi
	do_remeasure
}

do_remeasure() { # R : measure the visible sheet again (memoised sizes dropped)
	case $SHEET in
	5) fm_reload ;;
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
	((SHEET == 5)) && [[ -n $FM_DIR ]] && fm_reload
	build_list
}

activate() { # Enter / o / second click
	if ! sel_gi; then
		do_refresh
		return
	fi
	case $SHEET in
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
	5)
		if ((GI < 0)); then
			fm_up
			return
		fi
		fm_path "$GI"
		if ((FM_ISDIR[GI])); then fm_go "$FP"; else do_view; fi
		;;
	2) do_clean ;;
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
		case $SHEET in
		1) go_up ;;
		5) fm_up ;;
		*) not_here Bksp "up one folder works on EXPLORE and FILES" ;;
		esac
		;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:.) do_hidden ;;
	KEY:B) do_bookmark ;;
	KEY:M) do_other_sheet ;;
	KEY:i) do_new ;;
	KEY:n) do_rename ;;
	KEY:e) do_edit ;;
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
	KEY:O) do_open_fm ;;
	KEY:S) if ((SHEET == 5)); then do_sort; else do_size; fi ;;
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
print_plain() {
	local i n t=0 nm rest p more
	load_catalog
	scan_apply <<EOF
$(scan_job)
EOF
	# Caches are measured separately in the TUI; --list wants all of them.
	PROG_N=0
	caches_apply <<EOF
$(cache_job)
EOF
	printf '\n  %s %s\n' "DISK MANAGER" "$TOOLBOX_VERSION"
	printf '\n  VOLUMES\n'
	printf '  %-26s %-8s %8s %8s %8s %5s\n' MOUNT TYPE SIZE USED FREE USE%
	for ((i = 0; i < ${#V_MNT[@]}; i++)); do
		((V_PSEUDO[i])) && continue
		nm=${V_SHOW[$i]}
		((${#nm} > 26)) && nm="${nm:0:25}~"
		hum "${V_KB[$i]}"
		n=$HU
		hum "${V_USED[$i]}"
		p=$HU
		hum "${V_FREE[$i]}"
		printf '  %-26s %-8s %8s %8s %8s %4s%%\n' "$nm" "${V_FS[$i]:--}" "$n" "$p" "$HU" "${V_PCT[$i]}"
	done
	printf '\n  CACHES\n'
	printf '  %-28s %8s %-8s %s\n' NAME SIZE KIND PATH
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		n=${K_KB[$i]:--1}
		if ((n >= 0)); then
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
		printf '  %-28s %8s %-8s %s%s\n' "$nm" "$HU" "$KS" "$HSP" "$more"
	done
	hum "$t"
	printf '\n  up to %s in %s caches can be reclaimed (toolbox disk, sheet 3).\n\n' "$HU" "${#K_ID[@]}"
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
	-l | --list)
		load_excludes
		print_plain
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
