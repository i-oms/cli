#!/usr/bin/env bash
# ============================================================================
#  REPOS  (part of CLI TOOLBOX; shows the toolbox release version)
#  Every git repository under your folders: status, branches, stashes, sync.
#  Sheets 01 repos  02 changes  03 branches  04 stashes  05 tags  06 history  07 remotes  08 report
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–8  a sheet
#         Enter  shell in the repo · diff a file · log a branch · show stash · measure / ask about the pull request (08)
#         F fetch  P pull --ff-only  (Space marks, a all: both act on marks)
#         t stage/unstage a file · apply/pop a stash   w switch branch
#         d discard a file · delete a branch · drop a stash   c prune gone (03)
#         v view (status + log / diff)  L log graph  e editor  S sort  p push  C commit  A amend  M merge  R rebase (03)  y/Y pick/revert (06)  X abort  W worktrees  m submodules  c clean  K housekeeping (01)  H/B file history/blame (02)  f search (06)  T push all tags (05)
#         i add a folder or clone a URL · new branch / stash / tag / remote  n rename (03, 07)  E edit roots.conf  r refresh
#         / find  ? help  s settings  q quit (toolbox: q/b back, Q quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         -h / --help   this text
#  Env    GIT_TOOL_ROOTS, GIT_TOOL_DEPTH (3), GIT_TOOL_JOBS (8), GIT_TOOL_HERE=0, GIT_TOOL_BIG_MB (500), GIT_TOOL_TIMEOUT (120 s)
#  Needs  git (gh / glab for pull requests). Scans never take locks or touch the
#         network; only F / P / p / i (clone) and Enter on 08 do, when pressed.
#  Roots  the folder it is opened in (its repo's top) + roots.conf (path|depth)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Repos needs bash."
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
ROOTS_FILE=${GIT_TOOL_ROOTS:-"${SCRIPT_DIR}/roots.conf"}
DEF_DEPTH=${GIT_TOOL_DEPTH:-3}
[[ $DEF_DEPTH =~ ^[0-9]+$ ]] || DEF_DEPTH=3
PAR=${GIT_TOOL_JOBS:-8}
[[ $PAR =~ ^[1-9][0-9]*$ ]] || PAR=8
BIG_MB=${GIT_TOOL_BIG_MB:-500} # a .git above this is "big" on sheet 08
[[ $BIG_MB =~ ^[1-9][0-9]{0,8}$ ]] || BIG_MB=500
GT_TMO=${GIT_TOOL_TIMEOUT:-120} # seconds for reading a whole history
[[ $GT_TMO =~ ^[1-9][0-9]{0,5}$ ]] || GT_TMO=120

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its table with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# prog_step/prog_total count the scan job for the busy bar; no-ops without lib/.
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# Scans read only: no index refresh writes, no lock files, English messages.
export GIT_OPTIONAL_LOCKS=0
# core.fsmonitor can name a program, and a scan must start nothing that an
# unpacked archive with a .git in it asks for. Git before 2.31 ignores this.
[[ ${GIT_CONFIG_COUNT:-0} =~ ^[0-9]+$ ]] || GIT_CONFIG_COUNT=0
export GIT_CONFIG_COUNT=$((${GIT_CONFIG_COUNT:-0} + 1))
export "GIT_CONFIG_KEY_$((GIT_CONFIG_COUNT - 1))=core.fsmonitor" "GIT_CONFIG_VALUE_$((GIT_CONFIG_COUNT - 1))=false"

# --- State ------------------------------------------------------------------
SHEETS=8 # 0 repos  1 changes  2 branches  3 stashes  4 tags  5 history  6 remotes  7 report
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0 0)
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
TUI_NAME="Repos"
SUBTITLE="git repositories: status, branches, sync"
SHEET_FULL=(REPOS CHANGES BRANCHES STASHES TAGS HISTORY REMOTES REPORT)
SHEET_ABBR=(REP CHG BRN STA TAG HIS REM RPT) # 3 chars: 8 tabs must fit 40 cols (db precedent)
SHEET_COUNTED=(1 1 1 1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="shell"
MARKS=" "
NMARK=0
MARK_ACT="F fetch all"
F_MK=()
MG=()

GITOK=pending # pending | ok | missing
LOADED=0
JOB="" # find | scan | detail | hist | remt | insp | size | pr | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
ACT_PATHS=() # repos an action touched: only these are probed again
CNT=(0 0 0 0 0 0 0 0)
NOW=0
SORT=state # state | name | recent

ROOT_PATH=() ROOT_DEPTH=() ROOT_HERE=0 HERE=""
MISSING_ROOTS=()

# One row per repository (scan_apply). R_ST: pending | ok | unsafe | error
R_PATH=() R_NAME=() R_ST=() R_BR=() R_DET=() R_OID=() R_UP=() R_AH=() R_BH=()
R_GONE=() R_STG=() R_UNS=() R_UNT=() R_CON=() R_STASH=() R_OP=() R_CT=()
R_AU=() R_SUB=() R_URL=() R_NREM=() R_DEF=() R_NBR=() R_NGONE=() R_ERR=()
R_FETCH=() R_BARE=() R_CODE=() R_WORD=() R_SYNC=()
ORD=() # display order of R_* (by SORT)

# The picked repo (sheets 02-04) and what the detail job found in it
CUR=""    # its path
CURI=-1   # its R_* index
DCUR=""   # the path the detail arrays belong to
DSTATE="" # "" | pending | ok | failed
D_GITKB=""
D_WEEKS="" D_WKSUM=0 D_WKLAST=0 # commits per week of HEAD, oldest first
C_XY=() C_PATH=() C_ORIG=() C_KIND=() C_ADD=() C_DEL=()
B_NAME=() B_OID=() B_CT=() B_UP=() B_TRACK=() B_AU=() B_SUB=() B_HEAD=() B_MERGED=()
T_NAME=() T_OID=() T_PEEL=() T_TYPE=() T_CT=() T_AU=() T_SUB=() T_HEAD=()
W_PATH=() W_OID=() W_BR=() W_FLAGS=()
SUB_ST=() SUB_OID=() SUB_PATH=()
S_REF=() S_CT=() S_MSG=()
HCUR="" HSTATE=""     # history job state, like DCUR/DSTATE (sheet 06)
REMCUR="" REMSTATE="" # remotes job state, like DCUR/DSTATE (sheet 07)
H_OID=() H_CT=() H_AU=() H_SUB=() H_DEC=() H_PAR=()
RMT_NAME=() RMT_URL=() RMT_PUSH=() RMT_SPEC=() RMT_NBR=() # URLs masked by gt_mask in the job
XCUR="" XSTATE="" XROWS="" # sheet 08: what opens with it (insp job)
ZCUR="" ZSTATE="" ZROWS="" #   sizes, on Enter (size job)
PCUR="" PSTATE="" PROWS="" #   pull request and runs, on Enter (pr job)
Q_GRP=() Q_NAME=() Q_ST=() Q_CODE=() Q_SIZE=() Q_VAL=() Q_NOTE=() Q_ACT=()
D_GEN=0                                                   # bumped by detail_apply: the pane's cached tallies (gt_tally) follow it
GT_TK=""                                                  # the data set GT_* below were counted for
GT_CS=0 GT_CM=0 GT_CN=0 GT_CU=0 GT_TOP=()
GT_BC=0 GT_BS=0 GT_BA=0 GT_BB=0 GT_BG=0 GT_BM=0 GT_BL=0

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# Folders never searched for repositories (dependencies, caches, OS dirs).
PRUNE_NAMES="node_modules vendor .venv venv .tox .cache bower_components Library AppData \$RECYCLE.BIN .Trash"

# --- Plain helpers (no lib: --list and the background jobs use these) ------
gt_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

gt_trim() { # var text : strip surrounding whitespace and a CR
	local _t=${2%$'\r'}
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

gt_here() { # -> HERE: the folder the toolbox was opened in, as a root ("" = none)
	# cli.sh and this script return to the caller's folder after finding
	# their own, so $PWD is where the user stood. Inside a repository (a .git
	# in $PWD or a parent) its top folder is used, so that repository is
	# always listed. / and drive roots (/c) would search a whole disk: skipped.
	local d=${PWD%/}
	HERE=""
	[[ ${GIT_TOOL_HERE:-1} == 0 || -z $d || ! -d $PWD ]] && return 0
	while [[ -n $d ]]; do
		if [[ -e $d/.git ]] || { [[ $d == *.git && $d != */.git ]] && gt_is_bare "$d"; }; then
			HERE=$d
			break
		fi
		[[ $d == */* ]] || break
		d=${d%/*}
	done
	[[ -n $HERE ]] || HERE=${PWD%/}
	case $HERE in "" | /[A-Za-z] | [A-Za-z]: | /cygdrive | /cygdrive/[A-Za-z] | /mnt/[A-Za-z]) HERE="" ;; esac
	return 0
}

gt_roots_load() { # [here] ROOTS_FILE -> ROOT_PATH / ROOT_DEPTH; ROOT_HERE=1 when [0] is HERE
	ROOT_PATH=() ROOT_DEPTH=() ROOT_HERE=0
	gt_here
	if [[ -n $HERE ]]; then
		ROOT_PATH=("$HERE") ROOT_DEPTH=("$DEF_DEPTH") ROOT_HERE=1
	fi
	[[ -r $ROOTS_FILE ]] || return 0
	local line p d
	while IFS= read -r line || [[ -n $line ]]; do
		gt_trim line "$line"
		[[ -z $line || $line == \#* ]] && continue
		p=${line%%|*}
		d=$DEF_DEPTH
		[[ $line == *"|"* ]] && d=${line#*|}
		gt_trim p "$p"
		gt_trim d "$d"
		[[ $d =~ ^[0-9]+$ ]] || d=$DEF_DEPTH
		[[ $p == "~" ]] && p=$HOME
		[[ $p == "~/"* ]] && p="$HOME/${p#\~/}"
		p=${p%/}
		[[ -n $p ]] || p=/
		ROOT_PATH+=("$p")
		ROOT_DEPTH+=("$d")
	done <"$ROOTS_FILE"
}

gt_is_bare() { # folder -> 0 when it is a repository without a working tree
	[[ ! -e $1/.git && -f $1/HEAD && -d $1/objects && -d $1/refs ]]
}

gt_gitdir() { # repo -> GD (its git dir), GC (the common dir) and GBARE; 1 when not a repo
	local l
	GD="$1/.git" GC="" GBARE=0
	if gt_is_bare "$1"; then
		GD=$1 GC=$1 GBARE=1
		return 0
	fi
	if [[ -f $GD ]]; then # a worktree or submodule: ".git" names the real dir
		l=""
		{ IFS= read -r l || true; } <"$GD"
		l=${l%$'\r'}
		[[ $l == gitdir:\ * ]] || return 1
		l=${l#gitdir: }
		[[ $l == /* || $l == [A-Za-z]:* ]] || l="$1/$l"
		GD=$l
	fi
	[[ -d $GD ]] || return 1
	GC=$GD
	if [[ -f $GD/commondir ]]; then
		l=""
		{ IFS= read -r l || true; } <"$GD/commondir"
		l=${l%$'\r'}
		[[ $l == /* || $l == [A-Za-z]:* ]] || l="$GD/$l"
		GC=$l
	fi
	return 0
}

gt_mask() { # url -> MURL: credentials in the URL replaced by ***
	local u=$1 pre rest
	MURL=$u
	case $u in
	*://*@*)
		pre=${u%%://*}
		rest=${u#*://}
		[[ ${rest%%/*} == *@* ]] || return 0
		MURL="${pre}://***@${rest#*@}"
		;;
	esac
}

gt_remotes() { # common dir -> RM_URL (origin's, else the first remote's), RM_N, RM_NAME
	local line sect="" name first="" furl="" ourl=""
	RM_URL="" RM_N=0 RM_NAME=""
	[[ -r $1/config ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		gt_trim line "$line"
		case $line in
		\[remote\ \"*\"\]*)
			name=${line#*\"}
			name=${name%%\"*}
			sect=$name
			RM_N=$((RM_N + 1))
			[[ -z $first ]] && first=$name
			;;
		\[*) sect="" ;;
		url\ =* | url=*)
			[[ -n $sect ]] || continue
			line=${line#url}
			line=${line#*=}
			gt_trim line "$line"
			[[ $sect == origin && -z $ourl ]] && ourl=$line
			[[ $sect == "$first" && -z $furl ]] && furl=$line
			;;
		esac
	done <"$1/config"
	if [[ -n $ourl ]]; then
		RM_URL=$ourl RM_NAME=origin
	else
		RM_URL=$furl RM_NAME=$first
	fi
	gt_mask "$RM_URL"
	RM_URL=$MURL
}

gt_has_ref() { # common dir, full ref name -> 0 when it exists (loose or packed)
	[[ -f $1/$2 ]] && return 0
	[[ -r $1/packed-refs ]] || return 1
	local sha ref
	while read -r sha ref; do
		[[ $ref == "$2" ]] && return 0
	done <"$1/packed-refs"
	return 1
}

gt_default() { # common dir, remote name -> DB, the default branch name ("" unknown)
	local l=""
	DB=""
	if [[ -n $2 && -f $1/refs/remotes/$2/HEAD ]]; then
		{ IFS= read -r l || true; } <"$1/refs/remotes/$2/HEAD"
		l=${l%$'\r'}
		[[ $l == "ref: refs/remotes/$2/"* ]] && DB=${l#"ref: refs/remotes/$2/"} && return 0
	fi
	local b
	for b in main master trunk develop; do
		gt_has_ref "$1" "refs/heads/$b" && DB=$b && return 0
	done
	return 0
}

gt_op() { # git dir -> OP, an operation in progress ("" none)
	OP=""
	if [[ -d $1/rebase-merge || -d $1/rebase-apply ]]; then
		OP=rebase
		[[ -f $1/rebase-apply/applying ]] && OP=am
	elif [[ -f $1/MERGE_HEAD ]]; then
		OP=merge
	elif [[ -f $1/CHERRY_PICK_HEAD ]]; then
		OP=cherry-pick
	elif [[ -f $1/REVERT_HEAD ]]; then
		OP=revert
	elif [[ -f $1/BISECT_LOG ]]; then
		OP=bisect
	fi
}

gt_stashes() { # common dir -> NS, the number of stash entries
	NS=0
	[[ -r $1/logs/refs/stash ]] || return 0
	local l
	while IFS= read -r l || [[ -n $l ]]; do NS=$((NS + 1)); done <"$1/logs/refs/stash"
}

# --- Discovery (background job "find") -----------------------------------------
gt_find_job() { # -> D|path|name for every repo under every root, X|root for missing roots
	local i j dup r d p n seen="|" args a
	gt_roots_load
	for ((i = 0; i < ${#ROOT_PATH[@]}; i++)); do
		r=${ROOT_PATH[$i]}
		d=${ROOT_DEPTH[$i]}
		if [[ ! -d $r ]]; then
			printf 'X|%s\n' "$r"
			continue
		fi
		# The same folder spelled twice (C:/… and /c/…) is searched once.
		dup=0
		for ((j = 0; j < i; j++)); do [[ $r -ef ${ROOT_PATH[$j]} ]] && dup=1; done
		((dup)) && continue
		args=()
		set -f
		for a in $PRUNE_NAMES; do
			((${#args[@]})) && args+=(-o)
			args+=(-name "$a")
		done
		set +f
		# A bare repository (name.git) is found by its objects folder.
		while IFS= read -r p; do
			p=${p%$'\r'}
			if [[ $p == *.git/objects ]]; then
				p=${p%/objects}
				gt_is_bare "$p" || continue
			fi
			p=${p%/.git}
			[[ -n $p ]] || continue
			case $seen in *"|$p|"*) continue ;; esac
			seen+="$p|"
			if [[ $p == "$r" ]]; then
				n=${r##*/}
				[[ -n $n ]] || n=$r
			else
				n=${p#"$r"/}
			fi
			printf 'D|%s|%s\n' "${p//|/!}" "${n//|/!}"
		done < <(find "$r" -maxdepth "$((d + 1))" \( "${args[@]}" \) -prune -o -name .git -print -prune \
			-o -path '*.git/objects' -print -prune -o -path '*.git/refs' -prune 2>/dev/null | LC_ALL=C sort)
	done
	return 0
}

# --- Probing (background job "scan") -------------------------------------------
gt_probe() { # repo -> one R| line (two git processes, run side by side)
	local r=$1 t=$2 line k xy head="" oid="" up="" ab="" ah=0 bh=0 gone=0
	local stg=0 uns=0 unt=0 con=0 st=ok err="" det=0 ct="" au="" sub="" nbr=0 ngone=0
	local ref c tr a s
	if ! gt_gitdir "$r"; then
		printf 'R|%s|error||||||||||||||||||||||not a git directory\n' "$r"
		return 0
	fi
	if ((GBARE)); then # no working tree, so no status: only the commit
		LC_ALL=C git -C "$r" rev-parse -q --verify HEAD >"$t.s" 2>&1 &
	else
		LC_ALL=C git -C "$r" -c core.quotePath=false status --porcelain=v2 --branch >"$t.s" 2>&1 &
	fi
	local p1=$!
	LC_ALL=C git -C "$r" for-each-ref --format='%(refname:short)%1f%(committerdate:unix)%1f%(upstream:track)%1f%(authorname)%1f%(subject)' refs/heads >"$t.r" 2>/dev/null &
	local p2=$!
	local src=0
	wait "$p1" || src=$?
	wait "$p2"
	((GBARE && src == 1)) && src=0 # no commit yet
	if ((src != 0)); then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line ]] || continue
			case $line in hint:* | *"To add an exception"* | *"git config --global"*) continue ;; esac
			err=${line#fatal: }
			break
		done <"$t.s"
		st=error
		case $err in *dubious* | *"unsafe repository"*) st=unsafe err="owned by another user (git safe.directory)" ;; esac
		printf 'R|%s|%s||||||||||||||||||||||%s\n' "$r" "$st" "${err//|/!}"
		return 0
	fi
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		"# branch.oid "*) oid=${line#"# branch.oid "} ;;
		"# branch.head "*) head=${line#"# branch.head "} ;;
		"# branch.upstream "*) up=${line#"# branch.upstream "} ;;
		"# branch.ab "*) ab=${line#"# branch.ab "} ;;
		"1 "* | "2 "*)
			xy=${line:2:2}
			[[ ${xy:0:1} != . ]] && stg=$((stg + 1))
			[[ ${xy:1:1} != . ]] && uns=$((uns + 1))
			;;
		"u "*) con=$((con + 1)) ;;
		"? "*) unt=$((unt + 1)) ;;
		esac
	done <"$t.s"
	if ((GBARE)); then
		{ IFS= read -r oid || true; } <"$t.s"
		oid=${oid%$'\r'}
		{ IFS= read -r head || true; } <"$GD/HEAD"
		head=${head%$'\r'}
		if [[ $head == "ref: refs/heads/"* ]]; then head=${head#"ref: refs/heads/"}; else head="(detached)"; fi
	fi
	if [[ $head == "(detached)" ]]; then
		det=1
		head=""
	fi
	if [[ -n $ab ]]; then
		a=${ab%% *}
		s=${ab#* }
		ah=${a#+}
		bh=${s#-}
	elif [[ -n $up ]]; then
		gone=1
	fi
	[[ $oid == "(initial)" ]] && oid=""
	while IFS=$'\037' read -r ref c tr k s || [[ -n $ref ]]; do
		ref=${ref%$'\r'}
		[[ -n $ref ]] || continue
		nbr=$((nbr + 1))
		[[ $tr == "[gone]" ]] && ngone=$((ngone + 1))
		if [[ $ref == "$head" ]]; then
			ct=$c au=$k sub=${s%$'\r'}
		fi
	done <"$t.r"
	if ((det)) && [[ -n $oid ]]; then
		# A detached HEAD is not a branch tip: one more process, only here.
		IFS=$'\037' read -r ct au sub < <(git -C "$r" log -1 --format='%ct%x1f%an%x1f%s' 2>/dev/null)
	fi
	gt_op "$GD"
	gt_stashes "$GC"
	gt_remotes "$GC"
	gt_default "$GC" "$RM_NAME"
	((GBARE && RM_N == 0)) && [[ -n $head ]] && DB=$head
	printf 'R|%s|ok|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s||%s\n' \
		"$r" "${head//|/!}" "$det" "${oid:0:7}" "${up//|/!}" "$ah" "$bh" "$gone" \
		"$stg" "$uns" "$unt" "$con" "$NS" "$OP" "$ct" "${au//|/!}" "${sub//|/!}" \
		"${RM_URL//|/!}" "$RM_N" "${DB//|/!}" "$nbr" "$ngone" "$GBARE"
}

gt_par_run() { # tmpdir fn item... : fn item tmpdir/N >tmpdir/N.out, PAR at a time
	local tmp=$1 fn=$2 i=0 item
	shift 2
	local -a q=()
	for item in "$@"; do
		"$fn" "$item" "$tmp/$i" >"$tmp/$i.out" 2>/dev/null &
		q+=($!)
		i=$((i + 1))
		if ((${#q[@]} >= PAR)); then
			wait "${q[0]}"
			q=("${q[@]:1}")
		fi
	done
	wait
	return 0
}

gt_tmpdir() { # -> TMPD, a fresh temp dir (1 when none)
	TMPD=$(mktemp -d "${TMPDIR:-/tmp}/repos.XXXXXX" 2>/dev/null) || return 1
}

gt_scan_job() { # repo... -> T|now, R| per repo, A|repo|fetched bucket
	local i n=$# line f b
	printf 'T|%s\n' "${EPOCHSECONDS:-$(date +%s 2>/dev/null)}"
	((n)) || return 0
	gt_tmpdir || return 1
	prog_total "$n"
	gt_par_run "$TMPD" gt_probe "$@"
	for ((i = 0; i < n; i++)); do
		while IFS= read -r line || [[ -n $line ]]; do printf '%s\n' "$line"; done <"$TMPD/$i.out"
		prog_step
	done
	# Fetch age: FETCH_HEAD against four ages, four finds for all repos.
	local -a fh=() fr=()
	local p
	for p in "$@"; do
		gt_gitdir "$p" || continue
		if [[ -f $GD/FETCH_HEAD ]]; then
			fh+=("$GD/FETCH_HEAD")
			fr+=("$p")
		elif [[ -f $GC/FETCH_HEAD ]]; then
			fh+=("$GC/FETCH_HEAD")
			fr+=("$p")
		else
			printf 'A|%s|never\n' "$p"
		fi
	done
	if ((${#fh[@]})); then
		find "${fh[@]}" -maxdepth 0 -mmin -60 >"$TMPD/f1" 2>/dev/null &
		find "${fh[@]}" -maxdepth 0 -mmin -1440 >"$TMPD/f2" 2>/dev/null &
		find "${fh[@]}" -maxdepth 0 -mmin -10080 >"$TMPD/f3" 2>/dev/null &
		find "${fh[@]}" -maxdepth 0 -mmin -43200 >"$TMPD/f4" 2>/dev/null &
		wait
		local s1="|" s2="|" s3="|" s4="|"
		while IFS= read -r line; do s1+="${line%$'\r'}|"; done <"$TMPD/f1"
		while IFS= read -r line; do s2+="${line%$'\r'}|"; done <"$TMPD/f2"
		while IFS= read -r line; do s3+="${line%$'\r'}|"; done <"$TMPD/f3"
		while IFS= read -r line; do s4+="${line%$'\r'}|"; done <"$TMPD/f4"
		for ((i = 0; i < ${#fh[@]}; i++)); do
			f=${fh[$i]}
			b=old
			if [[ $s1 == *"|$f|"* ]]; then
				b=1h
			elif [[ $s2 == *"|$f|"* ]]; then
				b=1d
			elif [[ $s3 == *"|$f|"* ]]; then
				b=7d
			elif [[ $s4 == *"|$f|"* ]]; then
				b=30d
			fi
			printf 'A|%s|%s\n' "${fr[$i]}" "$b"
		done
	fi
	rm -rf -- "$TMPD" 2>/dev/null
	return 0
}

# --- Applying results (fork-free) ----------------------------------------------
gt_find_idx() { # path -> FI, its R_* index (-1 when unknown)
	local i
	FI=-1
	for ((i = 0; i < ${#R_PATH[@]}; i++)); do
		[[ ${R_PATH[$i]} == "$1" ]] && FI=$i && return 0
	done
	return 1
}

gt_row_reset() { # index : an unprobed row
	local i=$1
	R_ST[i]=pending R_BR[i]="" R_DET[i]=0 R_OID[i]="" R_UP[i]="" R_AH[i]=0 R_BH[i]=0
	R_GONE[i]=0 R_STG[i]=0 R_UNS[i]=0 R_UNT[i]=0 R_CON[i]=0 R_STASH[i]=0 R_OP[i]=""
	R_CT[i]="" R_AU[i]="" R_SUB[i]="" R_URL[i]="" R_NREM[i]=0 R_DEF[i]="" R_NBR[i]=0
	R_NGONE[i]=0 R_ERR[i]="" R_FETCH[i]="" R_BARE[i]=0
}

find_apply() { # stdin: gt_find_job output -> R_PATH / R_NAME (known rows keep their data)
	local tag a b i j=0
	local -a op=("${R_PATH[@]}") on=("${R_NAME[@]}") ost=("${R_ST[@]}") obr=("${R_BR[@]}")
	local -a odet=("${R_DET[@]}") ooid=("${R_OID[@]}") oup=("${R_UP[@]}") oah=("${R_AH[@]}")
	local -a obh=("${R_BH[@]}") ogone=("${R_GONE[@]}") ostg=("${R_STG[@]}") ouns=("${R_UNS[@]}")
	local -a ount=("${R_UNT[@]}") ocon=("${R_CON[@]}") ostash=("${R_STASH[@]}") oop=("${R_OP[@]}")
	local -a oct=("${R_CT[@]}") oau=("${R_AU[@]}") osub=("${R_SUB[@]}") ourl=("${R_URL[@]}")
	local -a onrem=("${R_NREM[@]}") odef=("${R_DEF[@]}") onbr=("${R_NBR[@]}") ongone=("${R_NGONE[@]}")
	local -a oerr=("${R_ERR[@]}") ofetch=("${R_FETCH[@]}") obare=("${R_BARE[@]}")
	R_PATH=() R_NAME=()
	MISSING_ROOTS=()
	local n=0
	while IFS='|' read -r tag a b; do
		case $tag in
		X) MISSING_ROOTS+=("$a") ;;
		D)
			R_PATH[n]=$a
			R_NAME[n]=$b
			j=-1
			for ((i = 0; i < ${#op[@]}; i++)); do
				[[ ${op[$i]} == "$a" ]] && j=$i && break
			done
			if ((j < 0)); then
				gt_row_reset "$n"
			else
				R_ST[n]=${ost[$j]} R_BR[n]=${obr[$j]} R_DET[n]=${odet[$j]} R_OID[n]=${ooid[$j]}
				R_UP[n]=${oup[$j]} R_AH[n]=${oah[$j]} R_BH[n]=${obh[$j]} R_GONE[n]=${ogone[$j]}
				R_STG[n]=${ostg[$j]} R_UNS[n]=${ouns[$j]} R_UNT[n]=${ount[$j]} R_CON[n]=${ocon[$j]}
				R_STASH[n]=${ostash[$j]} R_OP[n]=${oop[$j]} R_CT[n]=${oct[$j]} R_AU[n]=${oau[$j]}
				R_SUB[n]=${osub[$j]} R_URL[n]=${ourl[$j]} R_NREM[n]=${onrem[$j]} R_DEF[n]=${odef[$j]}
				R_NBR[n]=${onbr[$j]} R_NGONE[n]=${ongone[$j]} R_ERR[n]=${oerr[$j]} R_FETCH[n]=${ofetch[$j]}
				R_BARE[n]=${obare[$j]}
			fi
			n=$((n + 1))
			;;
		esac
	done
	# Drop leftovers beyond the new count.
	local k
	for k in R_ST R_BR R_DET R_OID R_UP R_AH R_BH R_GONE R_STG R_UNS R_UNT R_CON R_STASH \
		R_OP R_CT R_AU R_SUB R_URL R_NREM R_DEF R_NBR R_NGONE R_ERR R_FETCH R_BARE; do
		eval "$k=(\"\${$k[@]:0:$n}\")"
	done
	gt_derive
	return 0
}

scan_apply() { # stdin: gt_scan_job output -> merged into R_*
	local line i
	local -a f
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		T\|*) NOW=${line#T|} ;;
		A\|*)
			line=${line#A|}
			gt_find_idx "${line%|*}" && R_FETCH[FI]=${line##*|}
			;;
		R\|*)
			IFS='|' read -r -a f <<<"$line"
			gt_find_idx "${f[1]}" || continue
			i=$FI
			R_ST[i]=${f[2]:-error}
			R_BR[i]=${f[3]:-} R_DET[i]=${f[4]:-0} R_OID[i]=${f[5]:-} R_UP[i]=${f[6]:-}
			R_AH[i]=${f[7]:-0} R_BH[i]=${f[8]:-0} R_GONE[i]=${f[9]:-0} R_STG[i]=${f[10]:-0}
			R_UNS[i]=${f[11]:-0} R_UNT[i]=${f[12]:-0} R_CON[i]=${f[13]:-0} R_STASH[i]=${f[14]:-0}
			R_OP[i]=${f[15]:-} R_CT[i]=${f[16]:-} R_AU[i]=${f[17]:-} R_SUB[i]=${f[18]:-}
			R_URL[i]=${f[19]:-} R_NREM[i]=${f[20]:-0} R_DEF[i]=${f[21]:-} R_NBR[i]=${f[22]:-0}
			R_NGONE[i]=${f[23]:-0} R_ERR[i]=${f[24]:-} R_BARE[i]=${f[25]:-0}
			;;
		esac
	done
	[[ $NOW =~ ^[0-9]+$ ]] || NOW=0
	gt_derive
	return 0
}

gt_classify() { # index -> R_CODE / R_WORD / R_SYNC for that row
	local i=$1 w=clean c=g s=""
	case ${R_ST[$i]} in
	pending) w="…" c=d ;;
	error) w=error c=r ;;
	unsafe) w=unsafe c=r ;;
	*)
		if ((R_CON[i] > 0)); then
			w=conflict c=r
		elif [[ -n ${R_OP[$i]} ]]; then
			w=${R_OP[$i]} c=r
			[[ $w == cherry-pick ]] && w=picking
			[[ $w == bisect ]] && c=y
		elif ((R_BARE[i])); then
			w=bare c=g
			[[ -z ${R_OID[$i]} ]] && w=empty c=d
		elif ((R_DET[i])); then
			w=detached c=y
		elif ((R_STG[i] + R_UNS[i] + R_UNT[i] > 0)); then
			w=dirty c=y
		elif ((R_GONE[i])); then
			w=gone c=y
		elif ((R_AH[i] > 0 && R_BH[i] > 0)); then
			w=diverged c=y
		elif ((R_BH[i] > 0)); then
			w=behind c=y
		elif ((R_AH[i] > 0)); then
			w=ahead c=y
		elif [[ -z ${R_OID[$i]} ]]; then
			w=empty c=d
		elif ((R_NREM[i] == 0)); then
			w="no remote" c=y
		elif [[ -z ${R_UP[$i]} ]]; then
			w=local c=y
		fi
		if ((R_GONE[i])); then
			s=gone
		elif [[ -n ${R_UP[$i]} ]]; then
			if ((R_AH[i] > 0 && R_BH[i] > 0)); then
				s="+${R_AH[$i]}/-${R_BH[$i]}"
			elif ((R_AH[i] > 0)); then
				s="+${R_AH[$i]}"
			elif ((R_BH[i] > 0)); then
				s="-${R_BH[$i]}"
			else
				s="="
			fi
			# Ahead/behind is only as fresh as the last fetch: a count from a
			# fetch over a month old (or none at all) is marked as a guess.
			[[ ${R_FETCH[$i]:-} == old || ${R_FETCH[$i]:-} == never ]] && s+="?"
		fi
		;;
	esac
	R_CODE[i]=$c R_WORD[i]=$w R_SYNC[i]=$s
}

gt_rank() { # code -> RK (r first)
	case $1 in r) RK=0 ;; y) RK=1 ;; g) RK=3 ;; *) RK=2 ;; esac
}

gt_derive() { # classify every row and order them by SORT (insertion sort, no forks)
	local i j n=${#R_PATH[@]} k ki kj
	for ((i = 0; i < n; i++)); do gt_classify "$i"; done
	ORD=()
	for ((i = 0; i < n; i++)); do
		j=${#ORD[@]}
		while ((j > 0)); do
			kj=${ORD[$((j - 1))]}
			if gt_before "$i" "$kj"; then
				ORD[j]=$kj
				j=$((j - 1))
			else
				break
			fi
		done
		ORD[j]=$i
	done
	return 0
}

gt_before() { # a b -> 0 when row a sorts before row b
	local ra rb
	case $SORT in
	state)
		gt_rank "${R_CODE[$1]}"
		ra=$RK
		gt_rank "${R_CODE[$2]}"
		rb=$RK
		((ra != rb)) && {
			((ra < rb))
			return
		}
		;;
	recent)
		ra=${R_CT[$1]:-0} rb=${R_CT[$2]:-0}
		((ra != rb)) && {
			((ra > rb))
			return
		}
		;;
	esac
	[[ ${R_NAME[$1]} < "${R_NAME[$2]}" ]]
}

gt_age() { # epoch -> AGE, e.g. 5m 3h 2d 3w 4mo 2y ("-" unknown)
	local t=$1 d
	AGE="-"
	[[ $t =~ ^[0-9]+$ ]] && ((NOW > 0)) || return 0
	d=$((NOW - t))
	((d < 0)) && d=0
	if ((d < 3600)); then
		AGE="$((d / 60))m"
	elif ((d < 86400)); then
		AGE="$((d / 3600))h"
	elif ((d < 1209600)); then
		AGE="$((d / 86400))d"
	elif ((d < 5184000)); then
		AGE="$((d / 604800))w"
	elif ((d < 63072000)); then
		AGE="$((d / 2592000))mo"
	else
		AGE="$((d / 31536000))y"
	fi
}

gt_fetch_word() { # bucket -> FW
	case $1 in
	1h) FW="within the hour" ;;
	1d) FW="today" ;;
	7d) FW="this week" ;;
	30d) FW="this month" ;;
	old) FW="over a month ago" ;;
	never) FW="never" ;;
	*) FW="-" ;;
	esac
}

# --- The picked repo in depth (background job "detail") ----------------------
gt_detail_job() { # repo default-branch upstream-of-default -> C| N| B| M| S| K| lines
	local r=$1 def=$2 base=$3 line xy rest a b c d e f g h p o th tg at wpath woid wbr wflags subst soid spath
	gt_tmpdir || return 1
	gt_gitdir "$r" || return 1
	LC_ALL=C git -C "$r" -c core.quotePath=false status --porcelain=v2 >"$TMPD/s" 2>/dev/null &
	LC_ALL=C git -C "$r" -c core.quotePath=false diff --numstat --no-renames >"$TMPD/w" 2>/dev/null &
	LC_ALL=C git -C "$r" -c core.quotePath=false diff --cached --numstat --no-renames >"$TMPD/i" 2>/dev/null &
	LC_ALL=C git -C "$r" for-each-ref --format='%(refname:short)%1f%(objectname:short)%1f%(committerdate:unix)%1f%(upstream:short)%1f%(upstream:track)%1f%(authorname)%1f%(subject)%1f%(HEAD)' refs/heads >"$TMPD/b" 2>/dev/null &
	if [[ -n $base ]]; then
		LC_ALL=C git -C "$r" branch --merged "$base" --format='%(refname:short)' >"$TMPD/m" 2>/dev/null &
	fi
	if [[ -r $GC/logs/refs/stash ]]; then
		LC_ALL=C git -C "$r" stash list --format='%gd%x1f%ct%x1f%gs' >"$TMPD/t" 2>/dev/null &
	fi
	LC_ALL=C git -C "$r" for-each-ref --sort=-creatordate --format='%(refname:short)%1f%(objectname)%1f%(*objectname)%1f%(objecttype)%1f%(creatordate:unix)%1f%(authorname)%1f%(subject)' refs/tags >"$TMPD/tg" 2>/dev/null &
	LC_ALL=C git -C "$r" tag --points-at HEAD >"$TMPD/pa" 2>/dev/null &
	LC_ALL=C git -C "$r" worktree list --porcelain >"$TMPD/wt" 2>/dev/null &
	LC_ALL=C git -C "$r" submodule status >"$TMPD/sm" 2>/dev/null &
	gt_ro "$r" rev-list --since=24.weeks --format=%ct HEAD -- >"$TMPD/g" 2>/dev/null &
	du -sk "$GC" >"$TMPD/k" 2>/dev/null &
	wait
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		"1 "*)
			read -r a xy b c d e f g p <<<"$line"
			# The path is everything after the 8 fixed fields (spaces allowed).
			rest=${line#* * * * * * * * }
			printf 'C|%s|%s||1\n' "$xy" "${rest//|/!}"
			;;
		"2 "*)
			read -r a xy b c d e f g h p <<<"$line"
			rest=${line#* * * * * * * * * }
			o=${rest#*$'\t'}
			p=${rest%%$'\t'*}
			printf 'C|%s|%s|%s|2\n' "$xy" "${p//|/!}" "${o//|/!}"
			;;
		"u "*)
			read -r a xy <<<"$line"
			rest=${line#* * * * * * * * * * }
			printf 'C|%s|%s||u\n' "$xy" "${rest//|/!}"
			;;
		"? "*) printf 'C|??|%s||?\n' "${line#? }" ;;
		esac
	done <"$TMPD/s"
	for f in w i; do
		while IFS=$'\t' read -r a b p || [[ -n $a ]]; do
			[[ -n $p ]] || continue
			printf 'N|%s|%s|%s|%s\n' "$f" "$a" "$b" "${p%$'\r'}"
		done <"$TMPD/$f"
	done
	while IFS=$'\037' read -r a b c d e f g h || [[ -n $a ]]; do
		[[ -n $a ]] || continue
		printf 'B|%s|%s|%s|%s|%s|%s|%s|%s\n' "${a//|/!}" "$b" "$c" "${d//|/!}" "$e" "${f//|/!}" "${g//|/!}" "${h%$'\r'}"
	done <"$TMPD/b"
	if [[ -r $TMPD/m ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			line=${line#\* }
			gt_trim line "$line"
			[[ -n $line ]] && printf 'M|%s\n' "${line//|/!}"
		done <"$TMPD/m"
	fi
	if [[ -r $TMPD/t ]]; then
		while IFS=$'\037' read -r a b c || [[ -n $a ]]; do
			[[ -n $a ]] && printf 'S|%s|%s|%s\n' "$a" "$b" "${c%$'\r'}"
		done <"$TMPD/t"
	fi
	th=""
	if [[ -r $TMPD/pa ]]; then
		while IFS= read -r tg || [[ -n $tg ]]; do
			tg=${tg%$'\r'}
			[[ -n $tg ]] && th+="|${tg//|/!}|"
		done <"$TMPD/pa"
	fi
	if [[ -r $TMPD/tg ]]; then
		while IFS=$'\037' read -r a b c d e f g || [[ -n $a ]]; do
			[[ -n $a ]] || continue
			g=${g%$'\r'}
			at=0
			[[ $th == *"|${a//|/!}|"* ]] && at=1
			printf 'T|%s|%s|%s|%s|%s|%s|%s|%s\n' "${a//|/!}" "$b" "$c" "$d" "$e" "${f//|/!}" "${g//|/!}" "$at"
		done <"$TMPD/tg"
	fi
	wpath=""
	if [[ -r $TMPD/wt ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			"worktree "*)
				[[ -n $wpath ]] && printf 'W|%s|%s|%s|%s\n' "${wpath//|/!}" "$woid" "${wbr//|/!}" "${wflags%,}"
				wpath=${line#worktree }
				woid=""
				wbr=""
				wflags=""
				;;
			HEAD\ *) woid=${line#HEAD } ;;
			branch\ *) wbr=${line#branch refs/heads/} ;;
			bare) wflags+="bare," ;;
			locked*) wflags+="locked," ;;
			prunable*) wflags+="prunable," ;;
			"")
				if [[ -n $wpath ]]; then
					printf 'W|%s|%s|%s|%s\n' "${wpath//|/!}" "$woid" "${wbr//|/!}" "${wflags%,}"
					wpath=""
				fi
				;;
			esac
		done <"$TMPD/wt"
		[[ -n $wpath ]] && printf 'W|%s|%s|%s|%s\n' "${wpath//|/!}" "$woid" "${wbr//|/!}" "${wflags%,}"
	fi
	if [[ -r $TMPD/sm ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line ]] || continue
			subst=${line:0:1}
			rest=${line#?}
			soid=${rest%% *}
			spath=${rest#"$soid "}
			spath=${spath%% (*}
			printf 'SUB|%s|%s|%s\n' "$subst" "$soid" "${spath//|/!}"
		done <"$TMPD/sm"
	fi
	read -r a b <"$TMPD/k" 2>/dev/null && printf 'K|%s\n' "$a"
	LC_ALL=C awk -v now="${EPOCHSECONDS:-$(date +%s 2>/dev/null)}" '
		/^[0-9]+/ { w = int((now - $1) / 604800); if (w < 0) w = 0; if (w < 24) { n[w]++; sum++ } }
		END { for (w = 23; w >= 0; w--) s = s (w < 23 ? " " : "") (n[w] + 0); printf "G|%s|%d|%d\n", s, sum, n[0] }' "$TMPD/g"
	rm -rf -- "$TMPD" 2>/dev/null
	return 0
}

detail_apply() { # stdin: gt_detail_job output
	local tag a b c d e f g h i
	C_XY=() C_PATH=() C_ORIG=() C_KIND=() C_ADD=() C_DEL=()
	B_NAME=() B_OID=() B_CT=() B_UP=() B_TRACK=() B_AU=() B_SUB=() B_HEAD=() B_MERGED=()
	T_NAME=() T_OID=() T_PEEL=() T_TYPE=() T_CT=() T_AU=() T_SUB=() T_HEAD=()
	W_PATH=() W_OID=() W_BR=() W_FLAGS=()
	SUB_ST=() SUB_OID=() SUB_PATH=()
	S_REF=() S_CT=() S_MSG=()
	D_GITKB="" D_WEEKS="" D_WKSUM=0 D_WKLAST=0
	D_GEN=$((D_GEN + 1))
	local merged="|"
	local -a nw=() ni=()
	while IFS='|' read -r tag a b c d e f g h; do
		case $tag in
		C)
			C_XY+=("$a") C_PATH+=("$b") C_ORIG+=("$c") C_KIND+=("$d") C_ADD+=("") C_DEL+=("")
			;;
		N) nw+=("$a|$b|$c|$d") ;;
		B)
			B_NAME+=("$a") B_OID+=("$b") B_CT+=("$c") B_UP+=("$d") B_TRACK+=("$e")
			B_AU+=("$f") B_SUB+=("$g") B_HEAD+=("$h") B_MERGED+=(0)
			;;
		M) merged+="$a|" ;;
		S) S_REF+=("$a") S_CT+=("$b") S_MSG+=("$c") ;;
		T)
			T_NAME+=("$a") T_OID+=("$b") T_PEEL+=("$c") T_TYPE+=("$d")
			T_CT+=("$e") T_AU+=("$f") T_SUB+=("$g") T_HEAD+=("$h")
			;;
		W)
			W_PATH+=("$a") W_OID+=("$b") W_BR+=("$c") W_FLAGS+=("$d")
			;;
		SUB)
			SUB_ST+=("$a") SUB_OID+=("$b") SUB_PATH+=("$c")
			;;
		K) D_GITKB=$a ;;
		G) D_WEEKS=$a D_WKSUM=${b:-0} D_WKLAST=${c:-0} ;;
		esac
	done
	# Line counts per file: working tree + index, summed; "-" for binary.
	local e2 k p ad de
	for e2 in ${nw[@]+"${nw[@]}"}; do
		IFS='|' read -r k ad de p <<<"$e2"
		for ((i = 0; i < ${#C_PATH[@]}; i++)); do
			[[ ${C_PATH[$i]} == "$p" ]] || continue
			if [[ $ad == - || ${C_ADD[$i]} == - ]]; then
				C_ADD[i]=- C_DEL[i]=-
			else
				C_ADD[i]=$((${C_ADD[$i]:-0} + ad))
				C_DEL[i]=$((${C_DEL[$i]:-0} + de))
			fi
			break
		done
	done
	for ((i = 0; i < ${#B_NAME[@]}; i++)); do
		[[ $merged == *"|${B_NAME[$i]}|"* ]] && B_MERGED[i]=1
	done
	return 0
}

# --- History and remotes (lazy jobs for sheets 06-07, P0 foundation) ------------

gt_hist_job() { # repo -> H|oid|ct|author|subject|decorations|parents lines
	local r=$1 a b c d e f
	gt_tmpdir || return 1
	gt_gitdir "$r" || return 1
	LC_ALL=C git -C "$r" -c core.quotePath=false log --all -1000 --format='%h%x1f%ct%x1f%an%x1f%s%x1f%D%x1f%p' >"$TMPD/h" 2>/dev/null
	while IFS=$'\037' read -r a b c d e f || [[ -n $a ]]; do
		[[ -n $a ]] || continue
		f=${f%$'\r'}
		printf 'H|%s|%s|%s|%s|%s|%s\n' "${a//|/!}" "$b" "${c//|/!}" "${d//|/!}" "${e//|/!}" "${f//|/!}"
	done <"$TMPD/h"
	rm -rf -- "$TMPD" 2>/dev/null
	return 0
}

hist_apply() { # stdin: gt_hist_job output -> H_*
	local tag a b c d e f
	H_OID=() H_CT=() H_AU=() H_SUB=() H_DEC=() H_PAR=()
	while IFS='|' read -r tag a b c d e f; do
		[[ $tag == H ]] || continue
		H_OID+=("$a") H_CT+=("$b") H_AU+=("$c") H_SUB+=("$d") H_DEC+=("$e") H_PAR+=("$f")
	done
	return 0
}

gt_remt_job() { # repo -> RMT|name|url|pushurl|fetchspec|nbranches lines (URLs masked here)
	local r=$1 line sect="" name ref nm fu pu i
	local -a names=() urls=() pushes=() specs=() nbrs=()
	gt_tmpdir || return 1
	gt_gitdir "$r" || return 1
	LC_ALL=C git -C "$r" for-each-ref --format='%(refname)' refs/remotes >"$TMPD/rr" 2>/dev/null &
	local rp=$!
	if [[ -r $GC/config ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			gt_trim line "$line"
			case $line in
			\[remote\ \"*\"\]*)
				name=${line#*\"}
				name=${name%%\"*}
				sect=$name
				names+=("$name") urls+=("") pushes+=("") specs+=("") nbrs+=(0)
				;;
			\[*) sect="" ;;
			url\ =* | url=* | pushurl\ =* | pushurl=* | fetch\ =* | fetch=*)
				[[ -n $sect ]] || continue
				local key=${line%%=*}
				gt_trim key "$key"
				line=${line#*=}
				gt_trim line "$line"
				for ((i = 0; i < ${#names[@]}; i++)); do
					[[ ${names[$i]} == "$sect" ]] || continue
					case $key in
					url) urls[$i]=$line ;;
					pushurl) pushes[$i]=$line ;;
					fetch) [[ -z ${specs[$i]} ]] && specs[$i]=$line ;;
					esac
				done
				;;
			esac
		done <"$GC/config"
	fi
	wait $rp 2>/dev/null
	while IFS= read -r ref || [[ -n $ref ]]; do
		ref=${ref%$'\r'}
		[[ $ref == refs/remotes/* ]] || continue
		nm=${ref#refs/remotes/}
		nm=${nm%%/*}
		for ((i = 0; i < ${#names[@]}; i++)); do
			[[ ${names[$i]} == "$nm" ]] && nbrs[$i]=$((nbrs[$i] + 1))
		done
	done <"$TMPD/rr"
	for ((i = 0; i < ${#names[@]}; i++)); do
		gt_mask "${urls[$i]}"
		fu=$MURL
		gt_mask "${pushes[$i]:-${urls[$i]}}"
		pu=$MURL
		printf 'RMT|%s|%s|%s|%s|%s\n' "${names[$i]//|/!}" "${fu//|/!}" "${pu//|/!}" "${specs[$i]//|/!}" "${nbrs[$i]}"
	done
	rm -rf -- "$TMPD" 2>/dev/null
	return 0
}

remt_apply() { # stdin: gt_remt_job output -> RMT_* (already masked)
	local tag a b c d e
	RMT_NAME=() RMT_URL=() RMT_PUSH=() RMT_SPEC=() RMT_NBR=()
	while IFS='|' read -r tag a b c d e; do
		[[ $tag == RMT ]] || continue
		RMT_NAME+=("$a") RMT_URL+=("$b") RMT_PUSH+=("$c") RMT_SPEC+=("$d") RMT_NBR+=("$e")
	done
	return 0
}

# --- Report (sheet 08): signing, the server side, size, pull request -------------
# Every line is Q|group|name|word|code|size|value|note|action. Three jobs fill
# the sheet: gt_insp_job when it opens; gt_size_job and gt_forge_job only when
# Enter asks for them.

gt_ro() { # repo git-args... : a read that starts no program the repository's config names, and never fetches
	# core.fsmonitor may be a command, and a partial clone fetches missing objects
	# by itself. Only plumbing goes through here: `git log` would start gpg.program
	# when log.showSignature is set.
	local r=$1
	shift
	GIT_ALLOW_PROTOCOL=none GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0 LC_ALL=C \
		git --no-pager --literal-pathspecs -c core.fsmonitor=false -C "$r" "$@"
}

gt_q() { # group name word code size value note action -> one Q| line
	local o="Q" v
	for v in "$@"; do
		v=${v//$'\n'/ }
		o+="|${v//|/!}"
	done
	printf '%s\n' "$o"
}

gt_true() { # git config value -> 0 when it means yes
	case $1 in [Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn] | 1) return 0 ;; esac
	return 1
}

GT_HOOKS=" applypatch-msg pre-applypatch post-applypatch pre-commit pre-merge-commit prepare-commit-msg commit-msg post-commit pre-rebase post-checkout post-merge pre-push pre-receive update proc-receive post-receive post-update reference-transaction push-to-checkout pre-auto-gc post-rewrite sendemail-validate fsmonitor-watchman post-index-change "
GT_SIGN_N=200 # commits of the default branch looked at for a signature

# rev-list --format=raw on stdin -> total|unsigned|newest unsigned commit.
# The message is indented, so a gpgsig line at column 1 is a real header.
# shellcheck disable=SC2016
GT_SIGN_AWK='
function done_one() { if (n && !s) { u++; if (u == 1) first = substr(h, 1, 7) " " m } }
/^commit [0-9a-f]+$/ { done_one(); n++; h = $2; s = 0; m = ""; head = 1; next }
head && /^gpgsig/ { s = 1 }
head && $0 == "" { head = 0; next }
!head && m == "" && /^    ./ { m = substr($0, 5) }
END { done_one(); printf "%d|%d|%s\n", n, u, first }'

gt_sign_rows() { # repo ref : commit and tag signing, the key, commits without a signature
	local r=$1 ref=$2 l k v cs="" ts="" fmt=openpgp key="" w c n u first
	while IFS= read -r -d '' l; do
		k=${l%%$'\n'*}
		v=true # "gpgsign" alone on its line
		[[ $l == *$'\n'* ]] && v=${l#*$'\n'}
		case $k in
		commit.gpgsign) cs=$v ;;
		tag.gpgsign) ts=$v ;;
		gpg.format) fmt=$v ;;
		user.signingkey) key=$v ;;
		esac
	done < <(gt_ro "$r" config -z --get-regexp '^(commit\.gpgsign|tag\.gpgsign|gpg\.format|user\.signingkey)$' 2>/dev/null)
	if gt_true "$cs"; then
		gt_q signing "commit signing" on g "" "$fmt" "Every commit made here is signed (commit.gpgsign)." ""
	else
		gt_q signing "commit signing" off d "" "" "commit.gpgsign is not on: a commit is signed only with git commit -S." ""
	fi
	if gt_true "$ts"; then
		gt_q signing "tag signing" on g "" "$fmt" "Annotated tags are signed (tag.gpgsign)." ""
	else
		gt_q signing "tag signing" off d "" "" "tag.gpgsign is not on: a tag is signed only with git tag -s." ""
	fi
	if [[ -n $key ]]; then
		w=set c=g l="user.signingkey"
		if [[ $fmt == ssh ]]; then
			case $key in
			key::* | ssh-* | ecdsa-* | sk-*) l="The public key itself is in user.signingkey." ;;
			*)
				v=$key
				[[ $v == "~/"* ]] && v="$HOME/${v#\~/}"
				[[ -f $v ]] || w=missing c=r l="user.signingkey names a file that is not there: signing fails."
				;;
			esac
		fi
		gt_q signing "signing key" "$w" "$c" "" "$key" "$l" ""
	elif gt_true "$cs" || gt_true "$ts"; then
		if [[ $fmt == ssh ]]; then
			gt_q signing "signing key" none y "" "" "Signing is on, but user.signingkey is not set. SSH signing then needs gpg.ssh.defaultKeyCommand." ""
		else
			gt_q signing "signing key" default d "" "" "user.signingkey is not set: gpg picks the key of your user.email." ""
		fi
	fi
	[[ -n $ref ]] || return 0
	IFS='|' read -r n u first < <(gt_ro "$r" rev-list --format=raw -n "$GT_SIGN_N" "$ref" -- 2>/dev/null | LC_ALL=C awk "$GT_SIGN_AWK")
	[[ ${n:-0} -gt 0 ]] || return 0
	l="Looks for a signature, does not verify it."
	if ((u == 0)); then
		gt_q signing "signed commits" all g "$n" "the last $n on $ref" "$l" ""
	else
		c=d
		gt_true "$cs" && c=y
		gt_q signing "signed commits" unsigned "$c" "$u" "$u of the last $n on $ref have no signature" "Newest without: $first. $l" ""
	fi
}

gt_ssh_keys() { # ssh command line -> KEYS, the key files it names (-i, IdentityFile)
	# Read as text, never evaluated: git hands this string to a shell.
	local s=" $1" v re
	re="( -i *|[Ii][Dd][Ee][Nn][Tt][Ii][Tt][Yy][Ff][Ii][Ll][Ee][= ]+)(\"([^\"]*)\"|'([^']*)'|([^ \"']+))"
	KEYS=()
	while [[ $s =~ $re ]]; do
		v=${BASH_REMATCH[3]}${BASH_REMATCH[4]}${BASH_REMATCH[5]}
		s=${s#*"${BASH_REMATCH[0]}"}
		[[ -n $v ]] && KEYS+=("$v")
	done
	return 0
}

gt_server_rows() { # repo : bare or not, hooks, the ssh key, passwords in addresses, safe.directory
	local r=$1 d f n w c l v ssh="" any=0 re='^[A-Za-z0-9+.-]+://([^/@:]*)(:[^@]*)?@'
	gt_gitdir "$r" || return 0
	if ((GBARE)); then
		gt_q "server side" repository bare g "" "$GD" "No working tree: people push to it and clone from it." ""
	elif [[ $GD != "$GC" ]]; then
		gt_q "server side" repository worktree d "" "$GC" "A linked worktree: hooks, remotes and config belong to the main repository." ""
	else
		gt_q "server side" repository normal d "" "$GD" "With a working tree." ""
	fi
	d=$(gt_ro "$r" rev-parse --git-path hooks 2>/dev/null)
	d=${d%$'\r'}
	[[ -z $d || $d == /* || $d == [A-Za-z]:* ]] || d="$r/$d"
	if gt_ro "$r" config --get core.hooksPath >/dev/null 2>&1; then
		w=custom c=d l="core.hooksPath: git runs the hooks of this folder."
		[[ -d $d ]] || w=missing c=y l="core.hooksPath names a folder that is not there: no hook runs."
		gt_q "server side" "hooks folder" "$w" "$c" "" "$d" "$l" ""
	fi
	for f in "$d"/*; do
		n=${f##*/}
		[[ -f $f && $GT_HOOKS == *" $n "* ]] || continue
		any=1
		if [[ -x $f ]]; then
			gt_q "server side" "hook $n" runs g "" "$f" "" ""
		else
			gt_q "server side" "hook $n" skipped y "" "$f" "Not executable: git ignores this hook. chmod +x turns it on." ""
		fi
	done
	((any)) || gt_q "server side" hooks none d "" "" "No hook is installed (the .sample files do nothing)." ""
	while IFS= read -r -d '' l; do
		n=${l%%$'\n'*}
		v=""
		[[ $l == *$'\n'* ]] && v=${l#*$'\n'}
		if [[ $n == core.sshcommand ]]; then
			ssh=$v
			continue
		fi
		# A name alone (git@) is no secret, unless it is as long as a token.
		[[ $v =~ $re ]] || continue
		[[ -n ${BASH_REMATCH[2]} ]] || [[ $v == http* && ${#BASH_REMATCH[1]} -ge 20 ]] || continue
		gt_mask "$v"
		act_mask "$MURL"
		n=${n#remote.}
		gt_q "server side" "remote ${n%.*}" password y "" "$ACT_AM" "A password or token is saved in the address, in plain text in the config. A credential helper keeps it out." ""
	done < <(gt_ro "$r" config -z --get-regexp '^(core\.sshcommand|remote\..*\.(url|pushurl))$' 2>/dev/null)
	if [[ -n $ssh ]]; then
		act_mask "$ssh"
		gt_q "server side" "ssh command" set d "" "$ACT_AM" "core.sshCommand: what git connects with." ""
		gt_ssh_keys "$ssh"
		for v in ${KEYS[@]+"${KEYS[@]}"}; do
			f=$v
			[[ $f == "~/"* ]] && f="$HOME/${f#\~/}"
			w=key c=g l="The key git logs in with (core.sshCommand)."
			if [[ ! -e $f ]]; then
				w=missing c=r l="core.sshCommand names a key file that is not there."
			elif ! gt_win; then
				n=$(ls -ldL -- "$f" 2>/dev/null)
				[[ ${n:4:6} == ------ ]] || w="too open" c=y l="Others may read this key, so ssh refuses it: chmod 600."
			fi
			gt_q "server side" "deploy key" "$w" "$c" "" "$v" "$l" ""
		done
	else
		gt_q "server side" "deploy key" none d "" "" "core.sshCommand is not set: ssh takes its key from ~/.ssh/config or the agent (the ssh tool shows both)." ""
	fi
}

gt_safe_rows() { # repo : the safe.directory entries of this machine and this account
	local r=$1 s v w c l i
	local -a sv=() sf=()
	for s in system global; do
		while IFS= read -r -d '' v; do
			if [[ -z $v ]]; then # an empty entry drops those before it
				sv=() sf=()
				continue
			fi
			sv+=("$v")
			sf+=("$s")
		done < <(gt_ro "$r" config "--$s" -z --get-all safe.directory 2>/dev/null)
	done
	for ((i = 0; i < ${#sv[@]}; i++)); do
		v=${sv[$i]}
		w=trusted c=d l="Git reads this repository whoever owns it"
		case $v in
		"*") w="all" c=y l="Git reads every repository whoever owns it: another user can plant one that runs commands" ;;
		*"/*") l="Git reads every repository below this folder whoever owns it" ;;
		"~/"* | %* | .) ;;
		*)
			if [[ $v -ef $r ]]; then
				w="this one" c=g
			elif [[ ! -d $v ]]; then
				w=gone l="This folder is not there any more"
			fi
			;;
		esac
		gt_q safe.directory "$v" "$w" "$c" "" "${sf[$i]} config" "$l (git config --${sf[$i]})." ""
	done
	((${#sv[@]})) || gt_q safe.directory "no entries" none d "" "" "Git reads only repositories that belong to you." ""
}

gt_insp_job() { # repo default-branch-ref -> Q| lines that need no long read
	gt_sign_rows "$1" "$2"
	gt_server_rows "$1"
	gt_safe_rows "$1"
	return 0
}

GT_TOP_N=10
# "type oid size disk path" lines on stdin -> the files that take the most room,
# all their versions added up: packed|versions|largest version|path.
# shellcheck disable=SC2016
GT_TOP_AWK='
$1 == "blob" {
	p = $0
	sub(/^[^ ]+ [^ ]+ [^ ]+ [^ ]+ ?/, "", p)
	d[p] += $4
	c[p]++
	if ($3 + 0 > m[p]) m[p] = $3 + 0
}
END {
	for (p in d) {
		z = d[p]
		if (z < 102400 || (k == N && z <= sz[N])) continue
		if (k < N) k++
		for (i = k; i > 1 && sz[i - 1] < z; i--) { sz[i] = sz[i - 1]; li[i] = li[i - 1] }
		sz[i] = z
		li[i] = p
	}
	for (i = 1; i <= k; i++) printf "%.0f|%d|%.0f|%s\n", sz[i], c[li[i]], m[li[i]], li[i]
}'

gt_size_read() { # repo : everything the size rows need, in files of TMPD
	local r=$1 p
	local -a miss=()
	gt_gitdir "$r" || return 1
	du -sk "$GC" >"$TMPD/k" 2>/dev/null
	[[ -d $GC/lfs ]] && du -sk "$GC/lfs" >"$TMPD/l" 2>/dev/null
	gt_ro "$r" count-objects -v >"$TMPD/c" 2>/dev/null
	if ((GBARE)); then
		gt_ro "$r" cat-file blob HEAD:.gitattributes >"$TMPD/a" 2>/dev/null
	else
		# The attr magic is no literal pathspec, so this one is written out.
		git --no-pager -c core.fsmonitor=false -C "$r" ls-files -z -- ':(attr:filter=lfs)' 2>/dev/null | tr '\0\n' '\n?' >"$TMPD/f"
	fi
	# A partial clone lacks objects; they are not fetched, only left out.
	for p in "$GC"/objects/pack/*.promisor; do [[ -e $p ]] && miss=(--missing=allow-any) && : >"$TMPD/p"; done
	gt_ro "$r" rev-list --objects --all ${miss[@]+"${miss[@]}"} 2>/dev/null |
		gt_ro "$r" cat-file --batch-check='%(objecttype) %(objectname) %(objectsize) %(objectsize:disk) %(rest)' 2>/dev/null |
		LC_ALL=C awk -v N="$GT_TOP_N" "$GT_TOP_AWK" >"$TMPD/o"
	gt_ro "$r" ls-tree -r -z --name-only --full-tree HEAD 2>/dev/null | tr '\0\n' '\n?' |
		LC_ALL=C awk 'NR == FNR { sub(/^[^|]*[|][^|]*[|][^|]*[|]/, ""); w[$0] = 1; next } $0 in w' "$TMPD/o" - >"$TMPD/h"
	: >"$TMPD/done"
}

gt_bytes() { # bytes -> KBH
	kb_human $((($1 + 1023) / 1024))
}

gt_size_job() { # repo -> Q| lines: .git, packs, LFS, the largest files of all commits
	local r=$1 l k=0 v w c n loose=0 lsz=0 pack=0 psz=0 garb=0 heads sz disk p
	gt_tmpdir || return 1
	trap 'rm -rf -- "$TMPD"' EXIT
	trap 'exit 1' TERM
	ut_tmo "$GT_TMO" gt_size_read "$r" 2>/dev/null
	gt_gitdir "$r" || return 1
	[[ -r $TMPD/k ]] && read -r k l <"$TMPD/k"
	[[ $k =~ ^[0-9]+$ ]] || k=0
	if ((k > 0)); then
		kb_human "$k"
		if ((k > BIG_MB * 1024)); then
			gt_q size "git folder" big y "$KBH" "$GC" "More than $BIG_MB MB (GIT_TOOL_BIG_MB): every full clone downloads most of it." size
		else
			gt_q size "git folder" ok g "$KBH" "$GC" "" size
		fi
	fi
	if [[ -r $TMPD/c ]]; then
		while read -r l v; do
			v=${v%$'\r'}
			[[ $v =~ ^[0-9]+$ ]] || continue
			case $l in
			count:) loose=$v ;;
			size:) lsz=$v ;;
			in-pack:) n=$v ;;
			packs:) pack=$v ;;
			size-pack:) psz=$v ;;
			size-garbage:) garb=$v ;;
			esac
		done <"$TMPD/c"
		kb_human "$psz"
		w=ok c=g l=""
		((pack > 50)) && w=many c=y l="Git packs them together above 50: K on 01 runs git gc --auto."
		gt_q size packs "$w" "$c" "$KBH" "$pack with ${n:-0} objects" "$l" ""
		kb_human "$lsz"
		w=ok c=g l=""
		((loose > 6700)) && w=many c=y l="Git packs them above about 6700: K on 01 runs git gc --auto."
		gt_q size "loose objects" "$w" "$c" "$KBH" "$loose" "$l" ""
		if ((garb > 0)); then
			kb_human "$garb"
			gt_q size garbage found y "$KBH" "$GC/objects" "Files git does not know, often from a clone or gc that was cut off." ""
		fi
	fi
	n=0
	if [[ -r $TMPD/a ]]; then
		while IFS= read -r l || [[ -n $l ]]; do [[ $l != \#* && $l == *filter=lfs* ]] && n=$((n + 1)); done <"$TMPD/a"
		v="patterns in .gitattributes: $n"
	else
		[[ -r $TMPD/f ]] && while IFS= read -r l || [[ -n $l ]]; do n=$((n + 1)); done <"$TMPD/f"
		v="files of this checkout: $n"
	fi
	KBH=""
	[[ -r $TMPD/l ]] && read -r k l <"$TMPD/l" && [[ $k =~ ^[0-9]+$ ]] && kb_human "$k"
	if [[ ! -e $TMPD/a && ! -e $TMPD/f ]]; then
		: # the time was up before this was read
	elif ((n == 0)) && [[ -z $KBH ]]; then
		gt_q size LFS off d "" "" "No file goes through Git LFS." ""
	elif ! command -v git-lfs >/dev/null 2>&1; then
		gt_q size LFS "no git-lfs" y "$KBH" "$v" "git-lfs is not installed here: these files are small pointers, not their content." ""
	else
		gt_q size LFS used g "$KBH" "$v" "" ""
	fi
	if [[ ! -e $TMPD/done ]]; then
		gt_q size "largest files" stopped y "" "" "Not finished after $GT_TMO seconds (GIT_TOOL_TIMEOUT)." size
		return 0
	fi
	heads=$'\n'
	while IFS= read -r l; do heads+="$l"$'\n'; done <"$TMPD/h"
	n=0
	while IFS='|' read -r disk v sz p; do
		[[ $sz =~ ^[0-9]+$ ]] || continue
		n=$((n + 1))
		gt_bytes "$sz"
		if ((v == 1)); then v="1 version, $KBH unpacked"; else v="$v versions, the largest $KBH unpacked"; fi
		gt_bytes "$disk"
		w=current c=d l="Packed size of all versions of this file, on every branch."
		[[ $heads == *$'\n'"$p"$'\n'* ]] || w=deleted l="Not in the current commit, but every full clone still downloads it. Only rewriting the history (git filter-repo) removes it."
		((sz >= 52428800)) && c=y l+=" 50 MB or more: GitHub warns about such a file, from 100 MB it refuses the push."
		gt_q size "${p:-(no name)}" "$w" "$c" "$KBH" "$v" "$l" "${p:+path}"
	done <"$TMPD/o"
	if [[ -e $TMPD/p ]]; then
		gt_q size "largest files" partial d "" "a partial clone" "Files that were never fetched are not counted, and nothing was fetched to count them." ""
	elif ((n == 0)); then
		gt_q size "largest files" ok g "" "none above 100 KB" "" ""
	fi
	return 0
}

gt_forge_addr() { # remote address -> FH (host) and FP (owner/name); 1 when it is no server
	local u=$1 h p
	FH="" FP=""
	case $u in
	file://*) return 1 ;;
	*://*/*)
		u=${u#*://}
		h=${u%%/*} p=${u#*/}
		h=${h##*@}
		h=${h%%:*}
		;;
	[A-Za-z]:* | /* | .*) return 1 ;;
	*:*)
		h=${u%%:*} p=${u#*:}
		h=${h##*@}
		;;
	*) return 1 ;;
	esac
	p=${p#/}
	p=${p%/}
	p=${p%.git}
	case $h in # a name without a dot is an alias of ~/.ssh/config
	ssh.github.com | github | github[-_]*) h=github.com ;;
	altssh.gitlab.com | gitlab | gitlab[-_]*) h=gitlab.com ;;
	esac
	[[ $h =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ && $p =~ ^[A-Za-z0-9_.][A-Za-z0-9_.-]*(/[A-Za-z0-9_.][A-Za-z0-9_.-]*)+$ ]] || return 1
	FH=$h FP=$p
}

gt_forge_known() { # host file... : 0 when a CLI's own config lists this host (keys only are looked at)
	local h=${1//./\\.}
	shift
	grep -qsE "^ *\"?$h\"?: *\$" "$@"
}

gt_forge_cli() { # host -> FC (gh | glab); 1 when neither knows this host
	# A host neither CLI was logged in to is never asked: a repository's address
	# could otherwise make gh hand an enterprise token to any server.
	local h=$1 c=${XDG_CONFIG_HOME:-$HOME/.config}
	FC=""
	case $h in
	github.com | *.ghe.com) FC=gh ;;
	gitlab.com) FC=glab ;;
	*)
		if [[ ${GH_HOST:-} == "$h" ]] || gt_forge_known "$h" "${GH_CONFIG_DIR:-$c/gh}/hosts.yml" "${APPDATA:-$c}/GitHub CLI/hosts.yml"; then
			FC=gh
		elif [[ ${GITLAB_HOST:-} == "$h" || ${GITLAB_HOST:-} == "https://$h" ]] ||
			gt_forge_known "$h" "${GLAB_CONFIG_DIR:-$c/glab-cli}/config.yml" "$HOME/Library/Application Support/glab-cli/config.yml"; then
			FC=glab
		fi
		;;
	esac
	[[ -n $FC ]]
}

gt_forge_run() { # out-file cmd... : one question to gh / glab, without prompts, updates or a pager
	local out=$1
	shift
	(
		# An empty folder: neither CLI may pick up this repository's config.
		cd -- "$TMPD" || exit 1
		unset GH_DEBUG GLAB_DEBUG_HTTP DEBUG GH_REPO GITLAB_REPO
		export NO_COLOR=1 PAGER=cat GH_PAGER=cat GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 \
			GLAB_CHECK_UPDATE=false CHECK_UPDATE=false GLAB_SEND_TELEMETRY=false GLAB_NO_PROMPT=1 DO_NOT_TRACK=1
		ut_tmo 30 "$@"
	) >"$out" 2>"$out.err" </dev/null
}

gt_forge_fail() { # exit-code err-file : the row that says why there is no answer
	local l msg="" login="glab auth login"
	[[ $FC == gh ]] && login="gh auth login"
	[[ $FH == github.com || $FH == gitlab.com ]] || login+=" --hostname $FH"
	while IFS= read -r l || [[ -n $l ]]; do
		gt_trim l "$l"
		[[ -z $l || $l == ERROR ]] && continue
		msg+="${msg:+ }$l"
	done <"$2"
	act_mask "${msg:0:300}"
	case "$1 $msg" in
	124*) gt_q "pull request" "no answer" "timed out" r "" "$FH" "$FC gave no answer within 30 seconds." pr ;;
	4\ * | *"auth login"* | *401* | *nauthorized* | *nauthenticated*)
		gt_q "pull request" "not logged in" "no login" y "" "$FC does not have a valid login for $FH" "Log in with: $login" pr
		;;
	*404* | *"not found"* | *"Could not resolve to a Repository"*)
		gt_q "pull request" "not found" "no access" y "" "$FH/$FP" "$FC cannot see this project: it does not exist, or the login has no access ($login)." pr
		;;
	*) gt_q "pull request" "no answer" failed r "" "$FH" "$FC: ${ACT_AM:-exit code $1}" pr ;;
	esac
}

# Flattened JSON (UT_FLAT_AWK) -> Q| lines. OWN is the owner of the branch's
# remote, so that a same-named branch of somebody else's fork is not taken for it.
# shellcheck disable=SC2016
GT_FORGE_AWK='
function un(v) { gsub(/\\"/, "\"", v); gsub(/\\\//, "/", v); gsub(/\\[nrt]/, " ", v); gsub(/\\\\/, "\\", v); gsub(/\|/, "!", v); return v }
function q(a, b, c, d, e, f, g) { printf "Q|pull request|%s|%s|%s|%s|%s|%s|%s\n", a, b, c, d, e, f, g }
function word(s) { # result of a run or pipeline -> W, C
	s = tolower(s)
	if (s ~ /^success/) { W = "passed"; C = "g" }
	else if (s ~ /^(failure|failed|timed_out|startup_failure|error)$/) { W = "failed"; C = "r" }
	else if (s ~ /^(cancelled|canceled|skipped|neutral|stale)$/) { W = s; C = "d" }
	else if (s ~ /^(action_required|manual)$/) { W = "waiting"; C = "y" }
	else { W = "running"; C = "y" }
}
BEGIN { FS = "\t" }
{
	i = $1; sub(/\..*/, "", i)
	k = $1; sub(/^[^.]*\.?/, "", k)
	if (i !~ /^[0-9]+$/) next
	if (i + 0 >= n) n = i + 1
	v = $0; sub(/^[^\t]*\t/, "", v)
	if (v == "null") v = ""
	J[i, k] = un(v)
	if (k ~ /^statusCheckRollup\.[0-9]+\./) { split(k, a, "."); if (a[2] + 1 > nc[i]) nc[i] = a[2] + 1 }
}
function checks(i,   j, r, s, ok, bad, run, names) {
	for (j = 0; j < nc[i]; j++) {
		r = "statusCheckRollup." j "."
		s = J[i, r "conclusion"]
		if (s == "") s = J[i, r "state"]
		word(s)
		if (C == "r") { bad++; if (bad <= 3) names = names "" (names == "" ? "" : ", ") "" (J[i, r "name"] != "" ? J[i, r "name"] : J[i, r "context"]) }
		else if (C == "y") run++
		else ok++
	}
	if (nc[i] == 0) return
	q("checks", bad ? "failed" : run ? "running" : "passed", bad ? "r" : run ? "y" : "g", ok + 0 "/" nc[i], bad ? "failed: " names : run ? run " still running" : "", "Passed or skipped / all checks of the pull request.", "")
}
END {
	if (KIND == "pr" || KIND == "mr") {
		b = -1
		for (i = 0; i < n; i++) {
			if (KIND == "pr" && tolower(J[i, "headRepositoryOwner.login"]) != tolower(OWN)) continue
			if (KIND == "mr" && (J[i, "source_project_id"] == J[i, "target_project_id"]) != (UP == 0)) continue
			if (b < 0 || (tolower(J[i, "state"]) ~ /^open/ && tolower(J[b, "state"]) !~ /^open/)) b = i
		}
		if (b < 0) exit 1
		s = tolower(J[b, "state"]); if (s == "opened") s = "open"
		c = s == "open" ? "g" : "d"
		if (s == "open" && (J[b, "isDraft"] == "true" || J[b, "draft"] == "true")) { s = "draft"; c = "d" }
		if (KIND == "pr") { id = "#" J[b, "number"]; u = J[b, "url"]; who = J[b, "author.login"]; m = J[b, "mergeStateStatus"]; r = J[b, "reviewDecision"] }
		else { id = "!" J[b, "iid"]; u = J[b, "web_url"]; who = J[b, "author.username"]; m = J[b, "detailed_merge_status"]; r = "" }
		gsub(/_/, " ", m); gsub(/_/, " ", r)
		t = "By " who "."
		if (s == "open" || s == "draft") {
			if (r != "") t = t " Review: " tolower(r) "."
			if (m != "") t = t " Merge: " tolower(m) "."
		}
		q(id " " J[b, "title"], s, c, "", u, t, "pr")
		if (KIND == "pr") checks(b)
		exit 0
	}
	for (i = 0; i < n; i++) {
		if (KIND == "run") {
			w = J[i, "workflowName"]; if (w == "") w = "workflow"
			if (seen[w]++) continue
			word(J[i, "conclusion"] != "" ? J[i, "conclusion"] : J[i, "status"])
			q("run: " w, W, C, "", J[i, "displayTitle"], J[i, "url"], "")
		} else if (i < 5) {
			word(J[i, "status"])
			q("pipeline #" J[i, "id"], W, C, "", J[i, "ref"] " " substr(J[i, "sha"], 1, 7), J[i, "web_url"], "")
		}
	}
}'

gt_forge_job() { # repo branch upstream -> Q| lines: the pull / merge request and the last runs
	local r=$1 b=$2 up=$3 rem="" u rc own base hit=0 rn x
	if [[ -z $b ]]; then
		gt_q "pull request" "no branch" none d "" "" "HEAD is detached: a pull request belongs to a branch." pr
		return 0
	fi
	gt_tmpdir || return 1
	trap 'rm -rf -- "$TMPD"' EXIT
	trap 'exit 1' TERM
	gt_gitdir "$r" || return 1
	gt_remotes "$GC"
	rem=$RM_NAME
	if [[ $up == */* ]] && gt_ro "$r" config --get "remote.${up%%/*}.url" >/dev/null 2>&1; then
		rem=${up%%/*}
		b=${up#*/} # its name on the server
	fi
	if [[ -z $rem ]]; then
		gt_q "pull request" "no remote" none d "" "" "This repository has no remote." pr
		return 0
	fi
	u=$(gt_ro "$r" remote get-url "$rem" 2>/dev/null)
	u=${u%$'\r'}
	if ! gt_forge_addr "$u"; then
		gt_q "pull request" "no server" none d "" "remote $rem" "Its address is no GitHub or GitLab project." pr
		return 0
	fi
	if ! gt_forge_cli "$FH"; then
		gt_q "pull request" "not logged in" "no login" y "" "$FH" "Neither gh nor glab is logged in to $FH, so it was not asked. Log in with: gh auth login --hostname $FH, or glab auth login --hostname $FH" pr
		return 0
	fi
	if ! command -v "$FC" >/dev/null 2>&1; then
		x="GitHub CLI, cli.github.com"
		[[ $FC == glab ]] && x="GitLab CLI, gitlab.com/gitlab-org/cli"
		gt_q "pull request" "$FC not installed" missing y "" "$FH" "Needs $FC ($x)." pr
		return 0
	fi
	own=${FP%%/*} base="$FH/$FP"
	# A fork's pull request lives in the project it was forked from.
	for rn in "$rem" upstream; do
		if [[ $rn == upstream ]]; then
			[[ $rem != upstream ]] || continue
			u=$(gt_ro "$r" remote get-url upstream 2>/dev/null) || continue
			x=$FH
			gt_forge_addr "${u%$'\r'}" && [[ $FH == "$x" ]] || {
				FH=$x
				continue
			}
		fi
		rc=0
		if [[ $FC == gh ]]; then
			gt_forge_run "$TMPD/p" gh pr list "--repo=$FH/$FP" "--head=$b" --state=all --limit=20 \
				--json=number,title,state,isDraft,reviewDecision,mergeStateStatus,url,statusCheckRollup,headRepositoryOwner,author || rc=$?
		else
			gt_forge_run "$TMPD/p" glab mr list "--repo=https://$FH/$FP" "--source-branch=$b" --all --per-page=20 --output=json || rc=$?
		fi
		if ((rc)); then
			gt_forge_fail "$rc" "$TMPD/p.err"
			return 0
		fi
		x=pr
		[[ $FC == glab ]] && x=mr
		if LC_ALL=C awk "$UT_FLAT_AWK" "$TMPD/p" | LC_ALL=C awk -v KIND="$x" -v OWN="$own" -v UP="$([[ $rn == "$rem" ]] && echo 0 || echo 1)" "$GT_FORGE_AWK"; then
			hit=1
			break
		fi
	done
	((hit)) || gt_q "pull request" "no pull request" none d "" "branch $b" "$base has none for this branch." pr
	rc=0 FP=${base#*/}
	if [[ $FC == gh ]]; then
		gt_forge_run "$TMPD/c" gh run list "--repo=$base" "--branch=$b" --limit=20 \
			--json=status,conclusion,workflowName,displayTitle,url || rc=$?
		x=run
	else
		gt_forge_run "$TMPD/c" glab ci list "--repo=https://$base" "--ref=$b" --per-page=5 --output=json || rc=$?
		x=ci
	fi
	if ((rc)); then
		gt_forge_fail "$rc" "$TMPD/c.err"
	else LC_ALL=C awk "$UT_FLAT_AWK" "$TMPD/c" | LC_ALL=C awk -v KIND="$x" "$GT_FORGE_AWK"; fi
	return 0
}

rep_apply() { # insp|size|pr, stdin: that job's output -> its part of the sheet
	local l t=""
	while IFS= read -r l || [[ -n $l ]]; do [[ $l == Q\|* ]] && t+="$l"$'\n'; done
	case $1 in
	insp) XROWS=$t ;;
	size) ZROWS=$t ;;
	pr) PROWS=$t ;;
	esac
}

rep_rows() { # the three parts of the picked repo -> Q_* ; what was not asked for yet gets a row that says so
	local t="" tag a b c d e f g h w
	Q_GRP=() Q_NAME=() Q_ST=() Q_CODE=() Q_SIZE=() Q_VAL=() Q_NOTE=() Q_ACT=()
	[[ -n $CUR && $XCUR == "$CUR" ]] || return 0
	if [[ $ZCUR == "$CUR" && $ZSTATE == ok ]]; then
		t+=$ZROWS
	else
		w="not read"
		[[ $ZCUR == "$CUR" && $ZSTATE == pending ]] && w="reading…"
		t+="Q|size|size and largest files|$w|d|||Enter reads the whole history: how big it is, its largest files, Git LFS. This can take a while on a big repository; Esc cancels.|size"$'\n'
	fi
	if [[ $PCUR == "$CUR" && $PSTATE == ok ]]; then
		t+=$PROWS
	else
		w="not asked"
		[[ $PCUR == "$CUR" && $PSTATE == pending ]] && w="asking…"
		t+="Q|pull request|pull request and pipelines|$w|d|||Enter asks GitHub or GitLab about the current branch, through gh or glab and its login. It only reads.|pr"$'\n'
	fi
	t+=$XROWS
	while IFS='|' read -r tag a b c d e f g h; do
		[[ $tag == Q ]] || continue
		Q_GRP+=("$a") Q_NAME+=("$b") Q_ST+=("$c") Q_CODE+=("$d") Q_SIZE+=("$e") Q_VAL+=("$f") Q_NOTE+=("$g") Q_ACT+=("$h")
	done <<<"$t"
	return 0
}

# --- Job control ------------------------------------------------------------------
start_scan() { # [toast when finished] : discovery, then every repo is probed
	SCAN_DONE_MSG=${1:-}
	command -v git >/dev/null 2>&1 || {
		GITOK=missing
		LOADED=1
		build_list
		return
	}
	GITOK=ok
	BUSY_MSG="looking for repositories…"
	JOB=find
	((UI_ACTIVE)) && render # paint before forking: a fork is ~1 s on Windows
	bg_start gt_find_job && return 0
	JOB=""
	find_apply < <(gt_find_job)
	LOADED=1
	build_list
	((${#R_PATH[@]})) && start_probe
}

start_probe() { # repo... : probe these (all when none given)
	local -a ps=("$@")
	((${#ps[@]})) || ps=(${R_PATH[@]+"${R_PATH[@]}"})
	BUSY_MSG="reading ${#ps[@]} repositories…"
	((${#ps[@]} == 1)) && BUSY_MSG="reading ${ps[0]##*/}…"
	JOB=scan
	prog_begin
	bg_start gt_scan_job ${ps[@]+"${ps[@]}"} && return 0
	JOB=""
	scan_apply < <(gt_scan_job ${ps[@]+"${ps[@]}"})
	build_list
}

start_detail() { # the picked repo's files, branches and stashes
	gt_cur || return 1
	local base=""
	local def=${R_DEF[$CURI]}
	if [[ -n $def ]]; then
		gt_gitdir "$CUR"
		gt_remotes "$GC"
		if [[ -n $RM_NAME ]] && gt_has_ref "$GC" "refs/remotes/$RM_NAME/$def"; then
			base="$RM_NAME/$def"
		elif gt_has_ref "$GC" "refs/heads/$def"; then
			base=$def
		fi
	fi
	DSTATE=pending
	DCUR=$CUR
	BUSY_MSG="reading ${R_NAME[$CURI]}…"
	JOB=detail
	bg_start gt_detail_job "$CUR" "$def" "$base" && return 0
	JOB=""
	detail_apply < <(gt_detail_job "$CUR" "$def" "$base")
	DSTATE=ok
	build_list
}

start_history() { # sheet 06 data for the picked repo (lazy; start_detail shape)
	gt_cur || return 1
	HSTATE=pending
	HCUR=$CUR
	BUSY_MSG="reading history…"
	JOB=hist
	bg_start gt_hist_job "$CUR" && return 0
	JOB=""
	hist_apply < <(gt_hist_job "$CUR")
	HSTATE=ok
	build_list
}

start_remotes() { # sheet 07 data for the picked repo (lazy; start_detail shape)
	gt_cur || return 1
	REMSTATE=pending
	REMCUR=$CUR
	BUSY_MSG="reading remotes…"
	JOB=remt
	bg_start gt_remt_job "$CUR" && return 0
	JOB=""
	remt_apply < <(gt_remt_job "$CUR")
	REMSTATE=ok
	build_list
}

start_report() { # sheet 08 data for the picked repo (lazy; start_detail shape)
	gt_cur || return 1
	local base=""
	gt_base && base=$BASE
	XSTATE=pending
	XCUR=$CUR
	BUSY_MSG="reading ${R_NAME[$CURI]}…"
	JOB=insp
	bg_start gt_insp_job "$CUR" "$base" && return 0
	JOB=""
	rep_apply insp < <(gt_insp_job "$CUR" "$base")
	XSTATE=ok
	build_list
}

start_ask() { # size|pr : the two parts of 08 that only Enter starts
	gt_cur || return 1
	if bg_busy; then
		toast "still busy: ${BUSY_MSG%…} — try again in a moment" "$YE"
		return
	fi
	JOB=$1
	if [[ $1 == size ]]; then
		ZSTATE=pending ZCUR=$CUR
		BUSY_MSG="measuring ${R_NAME[$CURI]}…"
		bg_start gt_size_job "$CUR" || JOB=""
	else
		PSTATE=pending PCUR=$CUR
		BUSY_MSG="asking about ${R_BR[$CURI]:-HEAD}…"
		bg_start gt_forge_job "$CUR" "${R_BR[$CURI]}" "${R_UP[$CURI]}" || JOB=""
	fi
	if [[ -z $JOB ]]; then
		ZSTATE="" PSTATE=""
		toast "no temporary folder — nothing was read" "$RE"
	fi
	build_list
}

gt_cur() { # CUR -> CURI, its row; 1 when the picked repo is gone
	if [[ -z $CUR ]] || ! gt_find_idx "$CUR"; then
		CURI=-1
		return 1
	fi
	CURI=$FI
	[[ ${R_ST[$CURI]} == ok ]]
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
	find)
		if ((rc == 0)); then find_apply <"$BG_OUT"; fi
		gt_cur || true
		LOADED=1
		build_list
		if ((${#R_PATH[@]})); then
			start_probe
		else
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		fi
		;;
	scan)
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			gt_cur || true
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
			SCAN_DONE_MSG=""
		else
			build_list
			toast "could not read the repositories — press r to retry" "$RE"
		fi
		case $SHEET in
		5) [[ $HCUR != "$CUR" || $HSTATE != ok ]] && start_history ;;
		6) [[ $REMCUR != "$CUR" || $REMSTATE != ok ]] && start_remotes ;;
		7) [[ $XCUR != "$CUR" || $XSTATE != ok ]] && start_report ;;
		*) ((SHEET > 0)) && [[ $DCUR != "$CUR" || $DSTATE != ok ]] && start_detail ;;
		esac
		;;
	detail)
		# Died or cancelled: DCUR already names the new repo, so the old one's
		# files must go — actions on them would hit the new repo.
		if ((rc == 0)); then
			detail_apply <"$BG_OUT"
			DSTATE=ok
		else
			detail_apply </dev/null
			DSTATE=failed
		fi
		build_list
		;;
	hist)
		# Failure semantics copy detail's: never leave another repo's rows.
		if ((rc == 0)); then
			hist_apply <"$BG_OUT"
			HSTATE=ok
		else
			hist_apply </dev/null
			HSTATE=failed
		fi
		build_list
		;;
	remt)
		if ((rc == 0)); then
			remt_apply <"$BG_OUT"
			REMSTATE=ok
		else
			remt_apply </dev/null
			REMSTATE=failed
		fi
		build_list
		;;
	insp)
		if ((rc == 0)); then
			rep_apply insp <"$BG_OUT"
			XSTATE=ok
		else
			XROWS="" XSTATE=failed
		fi
		build_list
		;;
	size | pr)
		if ((rc == 0)); then
			rep_apply "$j" <"$BG_OUT"
			if [[ $j == size ]]; then ZSTATE=ok; else PSTATE=ok; fi
		elif [[ $j == size ]]; then
			ZSTATE=""
		else
			PSTATE=""
		fi
		build_list
		gt_need_detail # another sheet may have waited for this job
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		after_change ${ACT_PATHS[@]+"${ACT_PATHS[@]}"}
		;;
	esac
	return 0
}

after_change() { # repo... : probe them again (and the picked repo's detail after)
	DSTATE=""
	HSTATE=""
	REMSTATE=""
	XSTATE="" ZSTATE="" PSTATE=""
	start_probe "$@"
}

# --- Lists ------------------------------------------------------------------
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(REPOSITORY STATE SYNC BRANCH:20 COMMIT:6:r AUTHOR:16 "LAST MESSAGE:44" FETCHED:16 STASHES:7:r) ;;
	1) COLH=(FILE CHANGE LINES "RENAMED FROM:40") ;;
	2) COLH=(BRANCH STATE COMMIT AUTHOR:16 UPSTREAM:24 "AHEAD / BEHIND:16" "LAST MESSAGE:44") ;;
	3) COLH=(MESSAGE AGE STASH BRANCH:24) ;;
	4) COLH=(TAG TYPE AGE BY:16 TARGET:7 MESSAGE:44) ;;
	5) COLH=(MESSAGE AGE COMMIT AUTHOR:18 REFS:36) ;;
	6) COLH=(REMOTE STATE BRANCH URL:60) ;;
	7) COLH=(CHECK STATE SIZE VALUE:60) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 b="" m
	case $SHEET in
	0)
		[[ ${R_ST[i]} == ok ]] || return 0
		b=${R_BR[i]}
		[[ -z $b && -n ${R_OID[i]} ]] && b="(${R_OID[i]:0:7})"
		gt_age "${R_CT[i]}"
		gt_fetch_word "${R_FETCH[i]}"
		((R_NREM[i])) || FW="no remote"
		m=${R_STASH[i]}
		[[ $m == 0 ]] && m=""
		ROWC=("$b" "$AGE" "${R_AU[i]}" "${R_SUB[i]}" "$FW" "$m")
		;;
	1) ROWC=("${C_ORIG[i]}") ;;
	2) ROWC=("${B_AU[i]}" "${B_UP[i]}" "${B_TRACK[i]}" "${B_SUB[i]}") ;;
	3)
		m=${S_MSG[i]}
		case $m in
		"WIP on "*:*) b=${m#WIP on } ;;
		"On "*:*) b=${m#On } ;;
		esac
		ROWC=("${b%%:*}")
		;;
	4)
		m=${T_PEEL[i]:-${T_OID[i]}}
		ROWC=("${T_AU[i]}" "${m:0:7}" "${T_SUB[i]}")
		;;
	5) ROWC=("${H_AU[i]}" "${H_DEC[i]}") ;;
	6) ROWC=("${RMT_URL[i]}") ;;
	7) ROWC=("${Q_VAL[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0 NHEAD=0
	local i k st code aux nocase=0 nm
	((SHEET == 7)) && rep_rows
	CNT=("${#R_PATH[@]}" "${#C_PATH[@]}" "${#B_NAME[@]}" "${#S_REF[@]}" "${#T_NAME[@]}" "${#H_OID[@]}" "${#RMT_NAME[@]}" "${#Q_NAME[@]}")
	if [[ $DCUR != "$CUR" || -z $CUR ]]; then CNT[1]="" CNT[2]="" CNT[3]="" CNT[4]=""; fi
	[[ $HCUR == "$CUR" && -n $CUR ]] || CNT[5]=""
	[[ $REMCUR == "$CUR" && -n $CUR ]] || CNT[6]=""
	((SHEET == 7 && ${#Q_NAME[@]})) || CNT[7]=""
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $GITOK == ok ]]; then
		case $SHEET in
		0)
			for k in ${ORD[@]+"${ORD[@]}"}; do
				add_row "$k" "${R_NAME[$k]}" "${R_WORD[$k]}" "${R_CODE[$k]}" "${R_SYNC[$k]}" \
					"${R_NAME[$k]} ${R_PATH[$k]} ${R_BR[$k]} ${R_WORD[$k]} ${R_URL[$k]} ${R_SUB[$k]}"
			done
			;;
		1)
			if [[ $DCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#C_PATH[@]}; i++)); do
					gt_change_word "$i"
					aux=""
					if [[ ${C_ADD[$i]} == - ]]; then
						aux=bin
					elif [[ -n ${C_ADD[$i]} ]]; then
						aux="+${C_ADD[$i]}-${C_DEL[$i]}"
					fi
					add_row "$i" "${C_PATH[$i]}" "$CW" "$CC" "$aux" "${C_PATH[$i]} $CW"
				done
			fi
			;;
		2)
			if [[ $DCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#B_NAME[@]}; i++)); do
					gt_branch_word "$i"
					gt_age "${B_CT[$i]}"
					add_row "$i" "${B_NAME[$i]}" "$BW" "$BC" "$AGE" "${B_NAME[$i]} $BW ${B_SUB[$i]}"
				done
			fi
			;;
		3)
			if [[ $DCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#S_REF[@]}; i++)); do
					gt_age "${S_CT[$i]}"
					nm=${S_MSG[$i]}
					add_row "$i" "$nm" "$AGE" d "${S_REF[$i]#stash}" "$nm ${S_REF[$i]}"
				done
			fi
			;;
		4)
			if [[ $DCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#T_NAME[@]}; i++)); do
					gt_tag_word "$i"
					gt_age "${T_CT[$i]}"
					add_row "$i" "${T_NAME[$i]}" "$TW" "$TC" "$AGE" "${T_NAME[$i]} $TW ${T_SUB[$i]} ${T_PEEL[$i]}"
				done
			fi
			;;
		5)
			if [[ $HCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#H_OID[@]}; i++)); do
					gt_age "${H_CT[$i]}"
					add_row "$i" "${H_SUB[$i]}" "$AGE" d "${H_OID[$i]}" "${H_SUB[$i]} ${H_AU[$i]} ${H_OID[$i]} ${H_DEC[$i]}"
				done
			fi
			;;
		6)
			if [[ $REMCUR == "$CUR" && -n $CUR ]]; then
				for ((i = 0; i < ${#RMT_NAME[@]}; i++)); do
					local st=remote code=d
					[[ ${RMT_NAME[$i]} == origin ]] && st=origin code=g
					add_row "$i" "${RMT_NAME[$i]}" "$st" "$code" "${RMT_NBR[$i]}" "${RMT_NAME[$i]} ${RMT_URL[$i]}"
				done
			fi
			;;
		7)
			nm=""
			for ((i = 0; i < ${#Q_NAME[@]}; i++)); do
				if [[ ${Q_GRP[$i]} != "$nm" ]]; then
					add_head_end
					nm=${Q_GRP[$i]}
					case $nm in
					signing) add_head SIGNING ;;
					"server side") add_head "SERVER SIDE" ;;
					safe.directory) add_head SAFE.DIRECTORY ;;
					size) add_head SIZE ;;
					*) add_head "PULL REQUEST" ;;
					esac
				fi
				add_row "$i" "${Q_NAME[$i]}" "${Q_ST[$i]}" "${Q_CODE[$i]}" "${Q_SIZE[$i]}" "$nm ${Q_NAME[$i]} ${Q_ST[$i]} ${Q_VAL[$i]}"
			done
			add_head_end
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

gt_change_word() { # change index -> CW (word) / CC (code)
	local xy=${C_XY[$1]} x y
	x=${xy:0:1} y=${xy:1:1}
	case ${C_KIND[$1]} in
	u) CW=conflict CC=r ;;
	\?) CW=new CC=y ;;
	*)
		if [[ $x != . && $y != . ]]; then
			CW=partly CC=y
		elif [[ $x != . ]]; then
			CW=staged CC=g
			[[ $x == D ]] && CW="staged del"
			[[ $x == A ]] && CW="staged new"
			[[ $x == R ]] && CW=renamed
		else
			CW=modified CC=y
			[[ $y == D ]] && CW=deleted
		fi
		;;
	esac
}

gt_track_ab() { # "[ahead 1, behind 2]" -> TA / TB
	local t=$1
	TA=0 TB=0
	[[ $t == *ahead\ * ]] && {
		TA=${t#*ahead }
		TA=${TA%%[!0-9]*}
	}
	[[ $t == *behind\ * ]] && {
		TB=${t#*behind }
		TB=${TB%%[!0-9]*}
	}
	[[ $TA =~ ^[0-9]+$ ]] || TA=0
	[[ $TB =~ ^[0-9]+$ ]] || TB=0
}

gt_branch_word() { # branch index -> BW / BC
	local i=$1
	gt_track_ab "${B_TRACK[$i]}"
	if [[ ${B_HEAD[$i]} == "*" ]]; then
		BW=current BC=g
	elif [[ ${B_TRACK[$i]} == "[gone]" ]]; then
		BW=gone BC=y
	elif ((TA > 0 && TB > 0)); then
		BW="+$TA/-$TB" BC=y
	elif ((TA > 0)); then
		BW="+$TA" BC=y
	elif ((TB > 0)); then
		BW="-$TB" BC=d
	elif ((B_MERGED[i])); then
		BW=merged BC=d
	elif [[ -z ${B_UP[$i]} ]]; then
		BW=local BC=y
	else
		BW=synced BC=g
	fi
}

gt_tag_word() { # tag index -> TW / TC
	local i=$1
	if [[ ${T_HEAD[$i]} == 1 ]]; then
		TW="at HEAD" TC=g
	elif [[ ${T_TYPE[$i]} == tag ]]; then
		TW=annotated TC=c
	else
		TW=lightweight TC=d
	fi
}

prim_label() { # -> PRIM
	PRIM=shell
	case $GITOK in missing) PRIM=retry && return ;; esac
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="add folder"
		return
	fi
	case $SHEET in
	0) [[ ${R_ST[$GI]} == unsafe ]] && PRIM=trust ;;
	1) PRIM=diff ;;
	2) PRIM=log ;;
	3) PRIM=show ;;
	4) PRIM=show ;;
	5) PRIM=show ;;
	6) PRIM=view ;;
	7) gt_rep_prim "$GI" ;;
	esac
}

gt_rep_prim() { # report row -> PRIM, what Enter does on it
	case ${Q_ACT[$1]} in
	size) if [[ $ZSTATE == ok ]]; then PRIM="measure again"; else PRIM=measure; fi ;;
	pr) if [[ $PSTATE == ok ]]; then PRIM="ask again"; else PRIM=ask; fi ;;
	path) PRIM=commits ;;
	*) PRIM=show ;;
	esac
}

# --- Detail pane --------------------------------------------------------------
gt_xy_word() { # one status letter -> XW
	case $1 in
	M) XW=modified ;;
	A) XW=added ;;
	D) XW=deleted ;;
	R) XW=renamed ;;
	C) XW=copied ;;
	T) XW="type changed" ;;
	U) XW=unmerged ;;
	\?) XW=untracked ;;
	*) XW=unchanged ;;
	esac
}

gt_tally() { # -> GT_* for the detail arrays: change kinds, the 5 biggest changes, branch states
	# Cached per data set: a repo can have thousands of changed files and the
	# pane is drawn every frame.
	local k="$D_GEN:$DCUR:${#C_PATH[@]}:${#B_NAME[@]}" i j n b t
	[[ $k == "$GT_TK" ]] && return 0
	GT_TK=$k
	GT_CS=0 GT_CM=0 GT_CN=0 GT_CU=0 GT_TOP=()
	for ((i = 0; i < ${#C_PATH[@]}; i++)); do
		gt_change_word "$i"
		case $CW in
		conflict) GT_CU=$((GT_CU + 1)) ;;
		new) GT_CN=$((GT_CN + 1)) ;;
		staged* | renamed) GT_CS=$((GT_CS + 1)) ;;
		*) GT_CM=$((GT_CM + 1)) ;;
		esac
	done
	for ((n = 0; n < 5; n++)); do
		b=-1 t=0
		for ((i = 0; i < ${#C_PATH[@]}; i++)); do
			[[ ${C_ADD[$i]} =~ ^[0-9]+$ ]] || continue
			j=$((C_ADD[i] + C_DEL[i]))
			((j > t)) || continue
			case " ${GT_TOP[*]-} " in *" $i "*) continue ;; esac
			b=$i t=$j
		done
		((b < 0)) && break
		GT_TOP+=("$b")
	done
	GT_BC=0 GT_BS=0 GT_BA=0 GT_BB=0 GT_BG=0 GT_BM=0 GT_BL=0
	for ((i = 0; i < ${#B_NAME[@]}; i++)); do
		gt_branch_word "$i"
		case $BW in
		current) GT_BC=$((GT_BC + 1)) ;;
		synced) GT_BS=$((GT_BS + 1)) ;;
		gone) GT_BG=$((GT_BG + 1)) ;;
		merged) GT_BM=$((GT_BM + 1)) ;;
		local) GT_BL=$((GT_BL + 1)) ;;
		-*) GT_BB=$((GT_BB + 1)) ;;
		*) GT_BA=$((GT_BA + 1)) ;;
		esac
	done
	return 0
}

det_ab_bars() { # ahead behind : the counts against an upstream (bars when diverged)
	if (($1 > 0 && $2 > 0)); then
		det_bars 0 "ahead|$1|$1 to push|y" "behind|$2|$2 to pull|c"
	elif (($1 > 0)); then
		det_field ahead "$1 to push"
	elif (($2 > 0)); then
		det_field behind "$2 to pull"
	fi
	return 0
}

det_missing() {
	det_head "git not found"
	DL+=("")
	dl_wrap "$TX" "Repos needs the git command on PATH. Install Git (git-scm.com, brew install git, apt install git), then press r."
	cta_mark
	dl_keys "r|retry"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		return
	fi
	case $SHEET in
	0)
		if ((${#ROOT_PATH[@]} == 0)); then
			DL+=("${DI}no folders to scan yet${R}")
			DL+=("")
			dl_wrap "$TX" "Tell Repos where your projects live: add a folder (it is searched ${DEF_DEPTH} levels deep) or clone a repository into one."
			DL+=("")
			dl_keys "i|add a folder or clone" "E|edit roots.conf"
		elif ((LOADED == 0)); then
			DL+=("${DI}looking for repositories…${R}")
		else
			DL+=("${DI}no repositories found${R}")
			DL+=("")
			dl_wrap "$TX" "Searched ${#ROOT_PATH[@]} folder(s). Raise the depth or add another folder."
			((ROOT_HERE)) && dl_wrap "$MU" "Opened in: ${ROOT_PATH[0]} (searched ${DEF_DEPTH} levels deep)"
			local m
			for m in ${MISSING_ROOTS[@]+"${MISSING_ROOTS[@]}"}; do DL+=("${YE}missing: ${m}${R}"); done
			DL+=("")
			dl_keys "i|add a folder" "E|edit roots.conf"
		fi
		;;
	*)
		if [[ -z $CUR ]]; then
			DL+=("${DI}no repository picked${R}")
			DL+=("")
			local what=changes
			((SHEET == 2)) && what=branches
			((SHEET == 3)) && what=stashes
			((SHEET == 4)) && what=tags
			((SHEET == 5)) && what=history
			((SHEET == 6)) && what=remotes
			((SHEET == 7)) && what=report
			dl_wrap "$TX" "Select a repository on 01 REPOS, then come back to see its ${what}."
		elif ! gt_cur; then
			DL+=("${DI}${CUR##*/} cannot be read${R}")
		elif [[ $SHEET == 5 && ($HCUR != "$CUR" || $HSTATE == pending) ]]; then
			DL+=("${DI}reading ${R_NAME[$CURI]}…${R}")
		elif [[ $SHEET == 6 && ($REMCUR != "$CUR" || $REMSTATE == pending) ]]; then
			DL+=("${DI}reading ${R_NAME[$CURI]}…${R}")
		elif [[ $SHEET == 7 && $XSTATE != failed ]]; then
			DL+=("${DI}reading ${R_NAME[$CURI]}…${R}")
		elif [[ $SHEET -lt 5 && ($DCUR != "$CUR" || $DSTATE == pending) ]]; then
			DL+=("${DI}reading ${R_NAME[$CURI]}…${R}")
		elif [[ ($SHEET == 5 && $HSTATE == failed) || ($SHEET == 6 && $REMSTATE == failed) || $SHEET == 7 || ($SHEET -lt 5 && $DSTATE == failed) ]]; then
			DL+=("${DI}${R_NAME[$CURI]} was not read${R}")
			DL+=("")
			dl_keys "r|read it again"
		else
			case $SHEET in
			1) DL+=("${GR}●${R}${TX} working tree clean${R}") ;;
			2) DL+=("${DI}no local branches${R}") ;;
			3) DL+=("${DI}no stashes${R}") ;;
			4) DL+=("${DI}no tags${R}") ;;
			5) DL+=("${DI}no commits yet${R}") ;;
			6) DL+=("${DI}no remotes${R}") ;;
			esac
		fi
		;;
	esac
}

det_repo() {
	local i=$1 code=${R_CODE[$1]} t w
	det_head "${R_NAME[$i]}"
	case ${R_ST[$i]} in
	pending)
		det_state d "reading…"
		det_field path "${R_PATH[$i]}"
		return
		;;
	error)
		det_state r "error"
		det_field path "${R_PATH[$i]}"
		dl_wrap "$RE" "${R_ERR[$i]:-git could not read it}"
		cta_mark
		dl_keys "v|view" "r|refresh"
		return
		;;
	unsafe)
		det_state r "unsafe owner"
		det_field path "${R_PATH[$i]}"
		dl_wrap "$YE" "Git refuses to read a repository owned by another user until you trust it (safe.directory)."
		cta_mark
		dl_cta r "unsafe" "trust it"
		return
		;;
	esac
	det_state "$code" "${R_WORD[$i]}"
	det_field path "${R_PATH[$i]}"
	((R_BARE[i])) && det_field kind "bare, no working tree"
	if ((R_DET[i])); then
		det_field branch "detached at ${R_OID[$i]}"
	else
		det_field branch "${R_BR[$i]:-?}"
	fi
	if [[ -n ${R_CT[$i]} ]]; then
		gt_age "${R_CT[$i]}"
		det_field commit "$AGE ago · ${R_AU[$i]}"
		det_field "" "${R_SUB[$i]}"
	else
		det_field commit "none yet"
	fi
	if ((R_BARE[i] == 0)); then det_sub "sync"; fi
	if ((R_BARE[i])); then
		:
	elif ((R_GONE[i])); then
		det_field upstream "${R_UP[$i]} (gone)"
	elif [[ -n ${R_UP[$i]} ]]; then
		t=""
		((R_AH[i] + R_BH[i] == 0)) && t=" · in sync"
		det_field upstream "${R_UP[$i]}$t"
		det_ab_bars "${R_AH[$i]}" "${R_BH[$i]}"
	else
		det_field upstream "none"
		((R_NREM[i] > 0)) && det_field push "p pushes and sets upstream"
	fi
	gt_fetch_word "${R_FETCH[$i]}"
	((R_NREM[i])) && det_field fetched "$FW"
	((R_BARE[i])) || det_sub "working tree"
	if ((R_BARE[i])); then
		:
	elif ((R_STG[i] + R_UNS[i] + R_UNT[i] + R_CON[i] > 0)); then
		det_stack files "staged|${R_STG[$i]}|g|${R_STG[$i]}" "changed|${R_UNS[$i]}|y|${R_UNS[$i]}" \
			"new|${R_UNT[$i]}|c|${R_UNT[$i]}" "conflict|${R_CON[$i]}|r|${R_CON[$i]}"
	else
		det_field changes "clean"
	fi
	((R_STASH[i])) && det_field stashes "${R_STASH[$i]}"
	det_sub "remote"
	if ((R_NREM[i] > 1)); then
		det_field remote "${R_URL[$i]} (+$((R_NREM[i] - 1)))"
	else
		det_field remote "${R_URL[$i]:-none}"
	fi
	[[ -n ${R_DEF[$i]} ]] && det_field default "${R_DEF[$i]}"
	t="${R_NBR[$i]} local"
	((R_NGONE[i])) && t+=" · ${R_NGONE[$i]} gone"
	det_field branches "$t"
	if [[ $DCUR == "${R_PATH[$i]}" && -n $D_GITKB ]]; then
		kb_human "$D_GITKB"
		det_field ".git" "$KBH"
	fi
	if [[ $DCUR == "${R_PATH[$i]}" && -n $D_WEEKS && -n ${R_CT[$i]} ]]; then
		det_sub "activity"
		det_spark_row "per week" D_WEEKS "$D_WKLAST in 7 days" 0
		det_field commits "$D_WKSUM in 24 weeks"
	fi
	# Read on 02-04 for this repo already: every branch and stash.
	if [[ $DCUR == "${R_PATH[$i]}" && $DSTATE != pending && $DSTATE != failed ]]; then
		local k
		if ((${#B_NAME[@]})); then
			det_sub "branches (${#B_NAME[@]})"
			for ((k = 0; k < ${#B_NAME[@]} && k < DET_LIST_MAX; k++)); do
				gt_branch_word "$k"
				det_field "$BW" "${B_NAME[$k]}"
			done
			((k < ${#B_NAME[@]})) && det_field "" "(+$((${#B_NAME[@]} - k)) more)"
		fi
		if ((${#S_REF[@]})); then
			det_sub "stashes (${#S_REF[@]})"
			for ((k = 0; k < ${#S_REF[@]} && k < DET_LIST_MAX; k++)); do
				gt_age "${S_CT[$k]}"
				det_field "$AGE" "${S_MSG[$k]}"
			done
			((k < ${#S_REF[@]})) && det_field "" "(+$((${#S_REF[@]} - k)) more)"
		fi
		if ((${#W_PATH[@]})); then
			det_sub "worktrees (${#W_PATH[@]})"
			for ((k = 0; k < ${#W_PATH[@]} && k < DET_LIST_MAX; k++)); do
				det_field "${W_BR[$k]:-detached}${W_FLAGS[$k]:+, ${W_FLAGS[$k]}}" "${W_PATH[$k]}"
			done
			((k < ${#W_PATH[@]})) && det_field "" "(+$((${#W_PATH[@]} - k)) more)"
		fi
		if ((${#SUB_PATH[@]})); then
			det_sub "submodules (${#SUB_PATH[@]})"
			for ((k = 0; k < ${#SUB_PATH[@]} && k < DET_LIST_MAX; k++)); do
				det_field "${SUB_ST[$k]} ${SUB_OID[$k]:0:7}" "${SUB_PATH[$k]}"
			done
			((k < ${#SUB_PATH[@]})) && det_field "" "(+$((${#SUB_PATH[@]} - k)) more)"
		fi
	fi
	# What needs attention, worst first.
	[[ -n ${R_OP[$i]} ]] && dl_wrap "$RE" "${R_OP[$i]} in progress — finish it, or X aborts it."
	((R_CON[i])) && dl_wrap "$RE" "${R_CON[$i]} conflicted file(s) — resolve, then t on 02 CHANGES."
	((R_DET[i])) && dl_wrap "$YE" "Detached HEAD: new commits here belong to no branch."
	((R_GONE[i])) && dl_wrap "$YE" "The upstream branch was deleted on the remote."
	((R_NREM[i] == 0 && R_BARE[i] == 0)) && [[ -n ${R_OID[$i]} ]] && dl_wrap "$YE" "No remote: nothing here is backed up anywhere."
	((R_NREM[i] > 0 && R_DET[i] == 0 && R_GONE[i] == 0 && R_BARE[i] == 0)) && [[ -z ${R_UP[$i]} && -n ${R_OID[$i]} ]] &&
		dl_wrap "$YE" "Branch has no upstream: its commits are only local (push -u)."
	((R_UNT[i] > 200)) && dl_wrap "$YE" "${R_UNT[$i]} untracked entries — a .gitignore may be missing."
	[[ ${R_FETCH[$i]} == old || ${R_FETCH[$i]} == never ]] && ((R_NREM[i])) && dl_wrap "$DI" "Ahead/behind is from the last fetch (the ? in the list) — F fetches."
	cta_mark
	dl_cta "$code" "${R_WORD[$i]}" "shell here"
	dl_keys "F|fetch" "P|pull" "p|push" "A|amend" "X|abort" "W|worktrees" "c|clean" "v|status+log" "L|graph" "e|editor" "2|changes" "8|report" "Space|mark"
}

det_change() {
	local i=$1 xy=${C_XY[$1]}
	gt_change_word "$i"
	det_head "${C_PATH[$i]##*/}"
	det_state "$CC" "$CW"
	det_field file "${C_PATH[$i]}"
	if [[ ${C_KIND[$i]} == \? ]]; then
		det_field status "untracked (not in git yet)"
	else
		gt_xy_word "${xy:0:1}"
		det_field index "$XW"
		gt_xy_word "${xy:1:1}"
		det_field worktree "$XW"
	fi
	[[ -n ${C_ORIG[$i]} ]] && det_field from "${C_ORIG[$i]}"
	if [[ ${C_ADD[$i]} == - ]]; then
		det_field lines "binary"
	elif [[ -n ${C_ADD[$i]} ]]; then
		det_field lines "+${C_ADD[$i]} -${C_DEL[$i]}"
	fi
	det_field repo "${R_NAME[$CURI]:-${CUR##*/}}"
	if ((${#C_PATH[@]} > 1)); then
		local cw=$CW cc=$CC k c
		local -a bars=()
		gt_tally
		det_sub "all changes (${#C_PATH[@]})"
		det_stack files "staged|$GT_CS|g|$GT_CS" "modified|$GT_CM|y|$GT_CM" "new|$GT_CN|c|$GT_CN" "conflict|$GT_CU|r|$GT_CU"
		if ((${#GT_TOP[@]} > 1)); then
			for k in "${GT_TOP[@]}"; do
				c=""
				((k == i)) && c=a
				bars+=("${C_PATH[$k]##*/}|$((C_ADD[k] + C_DEL[k]))|+${C_ADD[$k]} -${C_DEL[$k]}|$c")
			done
			det_sub "most lines changed"
			det_bars 0 "${bars[@]}"
		fi
		CW=$cw CC=$cc
	fi
	cta_mark
	dl_cta "$CC" "$CW" "diff"
	case ${C_KIND[$i]} in
	u) dl_keys "e|edit" "t|mark resolved" "v|diff" ;;
	*)
		if [[ ${xy:0:1} != . && ${xy:1:1} == . && ${C_KIND[$i]} != \? ]]; then
			dl_keys "t|unstage" "C|commit" "H|history" "B|blame" "v|diff" "e|edit" "d|discard" "c|clean"
		else
			dl_keys "t|stage" "C|commit" "H|history" "B|blame" "v|diff" "e|edit" "d|discard" "c|clean"
		fi
		;;
	esac
}

det_branch() {
	local i=$1
	gt_branch_word "$i"
	det_head "${B_NAME[$i]}"
	det_state "$BC" "$BW"
	if [[ -n ${B_UP[$i]} ]]; then
		det_field upstream "${B_UP[$i]}${B_TRACK[$i]:+ ${B_TRACK[$i]}}"
	else
		det_field upstream "none"
	fi
	gt_age "${B_CT[$i]}"
	det_field commit "$AGE ago · ${B_AU[$i]}"
	det_field "" "${B_SUB[$i]}"
	det_field tip "${B_OID[$i]}"
	if [[ -n ${R_DEF[$CURI]:-} ]]; then
		if ((B_MERGED[i])); then
			det_field merged "yes, into ${R_DEF[$CURI]}"
		else
			det_field merged "no (not in ${R_DEF[$CURI]})"
		fi
	fi
	gt_track_ab "${B_TRACK[$i]}"
	det_ab_bars "$TA" "$TB"
	if ((${#B_NAME[@]} > 1)); then
		local bw=$BW bc=$BC
		gt_tally
		det_sub "all branches (${#B_NAME[@]})"
		det_stack states "current|$GT_BC|g|$GT_BC" "synced|$GT_BS|g|$GT_BS" "ahead|$GT_BA|y|$GT_BA" \
			"behind|$GT_BB|c|$GT_BB" "local|$GT_BL|y|$GT_BL" "gone|$GT_BG|r|$GT_BG" "merged|$GT_BM|d|$GT_BM"
		BW=$bw BC=$bc
	fi
	cta_mark
	dl_cta "$BC" "$BW" "log"
	if [[ ${B_HEAD[$i]} == "*" ]]; then
		dl_keys "p|push" "A|amend" "i|new" "X|abort" "v|log" "c|prune gone" "D|del remote"
	else
		dl_keys "w|switch" "M|merge" "R|rebase" "i|new" "n|rename" "X|abort" "v|log" "d|delete" "c|prune gone" "D|del remote"
	fi
}

det_stash() {
	local i=$1 m=${S_MSG[$1]} b=""
	det_head "${S_REF[$i]}"
	gt_age "${S_CT[$i]}"
	det_state d "$AGE old"
	case $m in
	"WIP on "*:*) b=${m#WIP on } b=${b%%:*} ;;
	"On "*:*) b=${m#On } b=${b%%:*} ;;
	esac
	[[ -n $b ]] && det_field branch "$b"
	det_field stash "$((i + 1)) of ${#S_REF[@]}"
	det_field message ""
	dl_wrap "$TX" "$m"
	cta_mark
	dl_cta d "stash" "show"
	dl_keys "i|new" "t|apply / pop" "v|show" "d|drop"
}

det_tag() {
	local i=$1 tgt
	gt_tag_word "$i"
	det_head "${T_NAME[$i]}"
	det_state "$TC" "$TW"
	gt_age "${T_CT[$i]}"
	det_field created "$AGE ago · ${T_AU[$i]}"
	[[ -n ${T_SUB[$i]} ]] && det_field "" "${T_SUB[$i]}"
	tgt=${T_PEEL[$i]:-${T_OID[$i]}}
	det_field target "${tgt:0:7}"
	det_field repo "${R_NAME[$CURI]:-${CUR##*/}}"
	cta_mark
	dl_cta "$TC" "$TW" "show"
	dl_keys "i|new" "p|push" "v|show" "d|delete" "D|del remote"
}

det_hist() {
	local i=$1
	gt_age "${H_CT[$i]}"
	det_head "${H_SUB[$i]}"
	det_state d "$AGE old"
	det_field commit "${H_OID[$i]}"
	det_field author "${H_AU[$i]}"
	det_field parents "${H_PAR[$i]}"
	[[ -n ${H_DEC[$i]} ]] && det_field refs "${H_DEC[$i]}"
	det_field repo "${R_NAME[$CURI]:-${CUR##*/}}"
	cta_mark
	dl_cta d "commit" "show"
	dl_keys "v|show" "y|cherry-pick" "Y|revert" "f|search" "X|abort" "L|graph"
}

det_remt() {
	local i=$1 st=remote code=d
	[[ ${RMT_NAME[$i]} == origin ]] && st=origin code=g
	det_head "${RMT_NAME[$i]}"
	det_state "$code" "$st"
	det_field fetch "${RMT_URL[$i]}"
	det_field push "${RMT_PUSH[$i]}"
	[[ -n ${RMT_SPEC[$i]} ]] && det_field refspec "${RMT_SPEC[$i]}"
	det_field branches "${RMT_NBR[$i]}"
	det_field repo "${R_NAME[$CURI]:-${CUR##*/}}"
	cta_mark
	dl_cta "$code" "$st" "view"
	dl_keys "i|add" "n|rename" "e|set-url" "d|delete" "F|fetch" "p|push" "v|view"
}

det_rep() {
	local i=$1 act=show
	det_head "${Q_NAME[$i]}"
	det_state "${Q_CODE[$i]}" "${Q_ST[$i]}"
	[[ -n ${Q_SIZE[$i]} ]] && case ${Q_NAME[$i]} in
	"signed commits") ;;
	checks) det_field passed "${Q_SIZE[$i]}" ;;
	*) det_field size "${Q_SIZE[$i]}" ;;
	esac
	[[ -n ${Q_VAL[$i]} ]] && det_long value "${Q_VAL[$i]}" 4
	det_field repo "${R_NAME[$CURI]:-${CUR##*/}}"
	if [[ -n ${Q_NOTE[$i]} ]]; then
		DL+=("")
		dl_wrap "$TX" "${Q_NOTE[$i]}"
	fi
	gt_rep_prim "$i"
	act=$PRIM
	cta_mark
	dl_cta "${Q_CODE[$i]}" "${Q_ST[$i]}" "$act"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $GITOK == missing ]]; then
		det_missing
	elif ! sel_gi; then
		det_empty
	else
		case $SHEET in
		0) det_repo "$GI" ;;
		1) det_change "$GI" ;;
		2) det_branch "$GI" ;;
		3) det_stash "$GI" ;;
		4) det_tag "$GI" ;;
		5) det_hist "$GI" ;;
		6) det_remt "$GI" ;;
		7) det_rep "$GI" ;;
		esac
	fi
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("F|fetch" "P|pull" "p|push" "A|amend" "X|abort" "W|worktrees" "m|submodules" "c|clean" "K|housekeeping" "v|view" "L|graph" "e|editor" "i|add" "S|sort" "E|roots") ;;
	1) KK=("t|stage" "C|commit" "H|history" "B|blame" "v|diff" "e|edit" "d|discard" "c|clean" "L|graph") ;;
	2) KK=("w|switch" "M|merge" "R|rebase" "i|new" "n|rename" "X|abort" "p|push" "A|amend" "v|log" "d|delete" "c|prune gone" "L|graph") ;;
	3) KK=("i|new" "t|apply/pop" "v|show" "d|drop" "L|graph") ;;
	4) KK=("i|new" "p|push" "v|show" "d|delete") ;;
	5) KK=("v|show" "y|cherry-pick" "Y|revert" "f|search" "X|abort" "L|graph") ;;
	6) KK=("i|add" "n|rename" "e|set-url" "d|delete" "F|fetch" "p|push" "v|view") ;;
	7) KK=("v|show" "L|graph" "F|fetch") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} clean  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} blocked${R}"
		ST_P="  ● clean  ● attention  ● blocked"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} staged  ${R}${YE}●${R}${DI} changed  ${R}${RE}●${R}${DI} conflict${R}"
		ST_P="  ● staged  ● changed  ● conflict"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} current/synced  ${R}${YE}●${R}${DI} ahead/local/gone  ${R}${DI}○ merged/behind${R}"
		ST_P="  ● current/synced  ● ahead/local/gone  ○ merged/behind"
		;;
	3)
		ST_C="  ${DI}○ stash · newest first${R}"
		ST_P="  ○ stash · newest first"
		;;
	4)
		ST_C="  ${DI}○ tag · newest first${R}"
		ST_P="  ○ tag · newest first"
		;;
	5)
		ST_C="  ${DI}○ commit · newest first${R}"
		ST_P="  ○ commit · newest first"
		;;
	7)
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} look at it  ${R}${RE}●${R}${DI} broken  ○ for information${R}"
		ST_P="  ● fine  ● look at it  ● broken  ○ for information"
		;;
	*)
		ST_C="  ${DI}○ remote${R}"
		ST_P="  ○ remote"
		;;
	esac
}

sheet_counts() {
	local i a=0 b=0
	case $SHEET in
	0)
		for ((i = 0; i < ${#R_PATH[@]}; i++)); do
			[[ ${R_WORD[$i]} == dirty ]] && a=$((a + 1))
			((R_BH[i] > 0)) && b=$((b + 1))
		done
		CNP="${COUNT} shown  ·  ${a} dirty  ·  ${b} behind"
		;;
	1)
		for ((i = 0; i < ${#C_XY[@]}; i++)); do
			[[ ${C_KIND[$i]} != \? && ${C_XY[$i]:0:1} != . ]] && a=$((a + 1))
		done
		CNP="${COUNT} files  ·  ${a} staged"
		;;
	2)
		for ((i = 0; i < ${#B_TRACK[@]}; i++)); do [[ ${B_TRACK[$i]} == "[gone]" ]] && a=$((a + 1)); done
		CNP="${COUNT} branches  ·  ${a} gone"
		;;
	3) CNP="${COUNT} stashes" ;;
	4) CNP="${COUNT} tags" ;;
	5) CNP="${COUNT} commits" ;;
	7)
		for ((i = 0; i < ${#Q_CODE[@]}; i++)); do [[ ${Q_CODE[$i]} == [ry] ]] && a=$((a + 1)); done
		CNP="$((COUNT - NHEAD)) rows  ·  ${a} to look at"
		;;
	*) CNP="${COUNT} remotes" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local i n=0
	case $GITOK in
	missing)
		H2P="git not found"
		H2="${RE}${H2P}${R}"
		return
		;;
	esac
	if ((SHEET == 0)); then
		for ((i = 0; i < ${#R_CODE[@]}; i++)); do [[ ${R_CODE[$i]} == [ry] ]] && n=$((n + 1)); done
		H2P="${#R_PATH[@]} repos  ·  ${n} need attention"
		H2="${DI}${#R_PATH[@]} repos  ·  ${R}"
		if ((n)); then H2+="${YE}${n} need attention${R}"; else H2+="${GR}all clean${R}" H2P="${#R_PATH[@]} repos  ·  all clean"; fi
	elif ((CURI >= 0)) && [[ -n $CUR ]]; then
		H2P="${R_NAME[$CURI]}  ·  ${R_BR[$CURI]:-detached}"
		((${#H2P} > $1 / 2)) && H2P="${H2P:0:$(($1 / 2 - 1))}…"
		H2="${A}${H2P}${R}"
	else
		H2P="no repository picked"
		H2="${DI}${H2P}${R}"
	fi
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif [[ $GITOK == missing ]]; then
		EMSG="git not found — install it, then press r"
	elif ((SHEET == 0)); then
		if ((${#ROOT_PATH[@]} == 0)); then EMSG="no folders yet — i adds one"; else EMSG="no repositories found"; fi
	elif [[ -z $CUR ]]; then
		EMSG="pick a repository on 01 REPOS"
	elif ((SHEET == 7)); then
		if [[ $XSTATE == failed ]]; then EMSG="not read — r tries again"; else EMSG="reading…"; fi
	elif [[ $DCUR != "$CUR" || $DSTATE == pending ]]; then
		EMSG="reading…"
	elif [[ $DSTATE == failed ]]; then
		EMSG="not read — r tries again"
	else
		EMSG="nothing here"
	fi
}

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local w
	SHOWN=""
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\*\?]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}8${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search  ${DI}·${R}  ${B}r${R} rescan  ${DI}·${R}  ${B}S${R} sort"
		""
		"${A}repos${R}          ${B}Enter${R} shell ${DI}·${R} ${B}F${R} fetch ${DI}·${R} ${B}P${R} pull --ff-only"
		"               ${B}Space${R} mark ${DI}·${R} ${B}a${R} all ${DI}(F / P act on marks)${R}"
		"               ${B}v${R} status + log ${DI}·${R} ${B}L${R} graph ${DI}·${R} ${B}e${R} editor ${DI}·${R} ${B}p${R} push ${DI}·${R} ${B}A${R} amend"
		"               ${B}W${R} worktrees ${DI}·${R} ${B}m${R} submodules ${DI}·${R} ${B}c${R} clean ${DI}·${R} ${B}K${R} housekeeping"
		"               ${B}i${R} add a folder / clone ${DI}·${R} ${B}E${R} roots.conf"
		"${A}changes${R}        ${B}t${R} stage/unstage ${DI}·${R} ${B}C${R} commit ${DI}·${R} ${B}H${R} history ${DI}·${R} ${B}B${R} blame ${DI}·${R} ${B}v${R} diff ${DI}·${R} ${B}d${R} discard"
		"${A}branches${R}       ${B}w${R} switch ${DI}·${R} ${B}M${R} merge ${DI}·${R} ${B}R${R} rebase ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} delete ${DI}·${R} ${B}c${R} prune gone"
		"${A}stashes${R}        ${B}i${R} new ${DI}·${R} ${B}t${R} apply / pop ${DI}·${R} ${B}v${R} show ${DI}·${R} ${B}d${R} drop"
		"${A}tags${R}           ${B}i${R} new ${DI}·${R} ${B}p${R} push ${DI}·${R} ${B}T${R} push all ${DI}·${R} ${B}d${R} delete"
		"${A}history${R}        ${B}v${R} show commit ${DI}·${R} ${B}y${R} cherry-pick ${DI}·${R} ${B}Y${R} revert ${DI}·${R} ${B}f${R} search history ${DI}·${R} ${B}L${R} graph"
		"${A}remotes${R}        ${B}v${R} view remotes (credentials masked)"
		"${A}report${R}         ${B}Enter${R} measure the history ${DI}·${R} ask about the pull request"
		"${A}safety${R}         scans never lock or fetch; pulls are fast-forward only"
		""
		"${B}s${R}              settings ${DI}·${R} ${B}?${R} toggle this help"
		"${leave[@]}"
		""
	)
	help_box
}

# --- Marks (01 REPOS only): F and P act on every marked repo ----------------
item_key() { # sheet index -> IK
	IK=""
	(($1 == 0)) && IK=${R_PATH[$2]:-}
	IK=${IK// /%20} # marks are space-separated
}

marked_list() { # -> MG, R_* indices of marked repos; 1 when none
	MG=()
	[[ $MARKS == " " ]] && return 1
	local i
	for ((i = 0; i < ${#R_PATH[@]}; i++)); do
		item_key 0 "$i"
		[[ -n $IK && $MARKS == *" $IK "* ]] && MG+=("$i")
	done
	((${#MG[@]} > 0))
}

toggle_mark() { # Space
	((SHEET == 0)) || {
		not_here Space "marking works on 01 REPOS"
		return
	}
	sel_gi || return
	item_key 0 "$GI"
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a : every shown repo, or none when all are marked
	((SHEET == 0)) || {
		not_here a "marking works on 01 REPOS"
		return
	}
	local k all=1
	for ((k = 0; k < COUNT; k++)); do
		item_key 0 "${F_IDX[$k]}"
		[[ $MARKS == *" $IK "* ]] || {
			all=0
			break
		}
	done
	if ((all)); then
		MARKS=" "
	else
		for ((k = 0; k < COUNT; k++)); do
			item_key 0 "${F_IDX[$k]}"
			[[ $MARKS == *" $IK "* ]] || MARKS+="$IK "
		done
	fi
	build_list
}

# --- Actions ----------------------------------------------------------------
RET_MODE=probe # what term_close's rescan does: probe (ACT_PATHS) | all | none

on_return() {
	local m=$RET_MODE
	RET_MODE=probe
	case $m in
	none) return 0 ;;
	all) start_scan ;;
	*) after_change ${ACT_PATHS[@]+"${ACT_PATHS[@]}"} ;;
	esac
}

need_git() {
	[[ $GITOK == ok ]] && return 0
	toast "git not found — install it, then press r" "$RE"
	return 1
}

gt_bare_stop() { # 0 (and a toast) when the picked repository has no working tree
	((R_BARE[CURI])) || return 1
	toast "${R_NAME[$CURI]} is bare: there is no working tree" "$YE"
}

gt_targets() { # -> TG, R_* indices to act on: the marks, else the selected / picked repo
	TG=()
	if ((SHEET == 0)) && marked_list; then
		TG=("${MG[@]}")
		return 0
	fi
	if ((SHEET == 0)); then
		sel_gi || return 1
		TG=("$GI")
		return 0
	fi
	gt_cur || {
		toast "pick a readable repository on 01 REPOS first" "$YE"
		return 1
	}
	TG=("$CURI")
}

gt_net_one() { # repo tmpbase : NET_OP (fetch | pull | push) without prompts -> $t.rc
	local r=$1 t=$2 cfg rc rest=""
	if [[ $NET_OP == push && $r == *$'\037'* ]]; then
		# Composite item from do_push: path US remote US spec US uflag.
		rest=${r#*$'\037'}
		r=${r%%$'\037'*}
		NET_REMOTE=${rest%%$'\037'*}
		rest=${rest#*$'\037'}
		GT_PUSH_SPEC=${rest%%$'\037'*}
		GT_PUSH_U=${rest##*$'\037'}
	fi
	export GIT_TERMINAL_PROMPT=0
	if [[ -z ${GIT_SSH_COMMAND:-} && -z ${GIT_SSH:-} ]]; then
		# Never let ssh ask for a passphrase in the background: it would
		# read from the TUI's terminal.
		cfg=$(git -C "$r" config core.sshCommand 2>/dev/null)
		export GIT_SSH_COMMAND="${cfg:-ssh} -o BatchMode=yes"
	fi
	case $NET_OP in
	pull)
		LC_ALL=C git -C "$r" pull --ff-only --quiet 2>&1
		;;
	push)
		# GT_PUSH_SPEC + NET_REMOTE global, or per-repo composite items.
		# shellcheck disable=SC2086
		if [[ ${GT_PUSH_U:-} == y ]]; then
			LC_ALL=C git -C "$r" push -u --quiet "${NET_REMOTE:-origin}" ${GT_PUSH_SPEC:-} 2>&1
		else
			LC_ALL=C git -C "$r" push --quiet "${NET_REMOTE:-origin}" ${GT_PUSH_SPEC:-} 2>&1
		fi
		;;
	fetch)
		if [[ -n ${NET_REMOTE:-} ]]; then
			LC_ALL=C git -C "$r" fetch --prune --quiet "$NET_REMOTE" 2>&1
		else
			LC_ALL=C git -C "$r" fetch --all --prune --quiet 2>&1
		fi
		;;
	*)
		LC_ALL=C git -C "$r" fetch --all --prune --quiet 2>&1
		;;
	esac
	rc=$?
	printf '%s\n' "$rc" >"$t.rc"
}

gt_net_many() { # fetch|pull|push repo... : side by side; a summary line last
	NET_OP=$1
	shift
	local i n=$# bad=0 first="" line last rc dn hint=""
	gt_tmpdir || return 1
	gt_par_run "$TMPD" gt_net_one "$@"
	local -a ps=("$@")
	for ((i = 0; i < n; i++)); do
		rc=1
		[[ -r $TMPD/$i.rc ]] && read -r rc <"$TMPD/$i.rc"
		[[ $rc == 0 ]] && continue
		bad=$((bad + 1))
		last=""
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line ]] && last=${line#fatal: }
		done <"$TMPD/$i.out"
		dn=${ps[$i]%%$'\037'*}
		dn=${dn##*/}
		printf '%s: %s\n' "$dn" "${last:-failed}"
		[[ -z $first ]] && first="$dn: ${last:-failed}"
	done
	rm -rf -- "$TMPD" 2>/dev/null
	if ((bad)); then
		[[ $NET_OP == push ]] && hint=" — pull --ff-only (P) first"
		if ((n == 1)); then
			printf '%s%s\n' "$first" "$hint"
		else
			printf '%s of %s failed — %s%s\n' "$bad" "$n" "$first" "$hint"
		fi
		return 1
	fi
	return 0
}

do_fetch() { # F
	need_git || return
	action_busy && return
	gt_targets || return
	local i skip=0
	local -a ps=()
	for i in "${TG[@]}"; do
		if [[ ${R_ST[$i]} == ok ]] && ((R_NREM[i] > 0)); then ps+=("${R_PATH[$i]}"); else skip=$((skip + 1)); fi
	done
	if ((${#ps[@]} == 0)); then
		toast "nothing to fetch — no remote (or not readable)" "$YE"
		return
	fi
	ACT_PATHS=("${ps[@]}")
	local ok="fetched ${ps[0]##*/}"
	((${#ps[@]} > 1)) && ok="fetched ${#ps[@]} repositories"
	((skip)) && ok+=" · skipped $skip without a remote"
	quick "fetching ${#ps[@]}…" "$ok" gt_net_many fetch "${ps[@]}"
	MARKS=" "
	build_list
}

gt_pull_block() { # index -> PB, why a fast-forward pull is refused ("" = allowed)
	local i=$1
	PB=""
	if [[ ${R_ST[$i]} != ok ]]; then
		PB="not readable"
	elif ((R_BARE[i])); then
		PB="a bare repository has no working tree"
	elif ((R_CON[i])) || [[ -n ${R_OP[$i]} ]]; then
		PB="${R_OP[$i]:-conflicts} in progress"
	elif ((R_DET[i])); then
		PB="detached HEAD"
	elif ((R_STG[i] + R_UNS[i] > 0)); then
		PB="uncommitted changes"
	elif [[ -z ${R_UP[$i]} ]]; then
		PB="no upstream"
	elif ((R_GONE[i])); then
		PB="upstream is gone"
	elif ((R_AH[i] > 0 && R_BH[i] > 0)); then
		PB="diverged — merge or rebase it in a shell"
	fi
}

do_pull() { # P : fast-forward only, never on a dirty tree
	need_git || return
	action_busy && return
	gt_targets || return
	local i skip=0 why=""
	local -a ps=()
	for i in "${TG[@]}"; do
		gt_pull_block "$i"
		if [[ -z $PB ]]; then
			ps+=("${R_PATH[$i]}")
		else
			skip=$((skip + 1))
			[[ -z $why ]] && why="${R_NAME[$i]}: $PB"
		fi
	done
	if ((${#ps[@]} == 0)); then
		toast "not pulled — $why" "$YE"
		return
	fi
	ACT_PATHS=("${ps[@]}")
	local ok="pulled ${ps[0]##*/} (fast-forward)"
	((${#ps[@]} > 1)) && ok="pulled ${#ps[@]} repositories"
	((skip)) && ok+=" · skipped $skip ($why)"
	quick "pulling ${#ps[@]}…" "$ok" gt_net_many pull "${ps[@]}"
	MARKS=" "
	build_list
}

gt_push_block() { # index -> PB, why a push is refused ("" = allowed)
	local i=$1
	PB=""
	if [[ ${R_ST[$i]} != ok ]]; then
		PB="not readable"
	elif ((R_BARE[i])); then
		PB="a bare repository has no working tree"
	elif ((R_CON[i])) || [[ -n ${R_OP[$i]} ]]; then
		PB="${R_OP[$i]:-conflicts} in progress"
	elif ((R_DET[i])); then
		PB="detached HEAD"
	elif [[ -z ${R_OID[$i]} ]]; then
		PB="no commits yet"
	elif ((R_NREM[i] == 0)); then
		PB="no remote"
	fi
}

do_push() { # p on 01/03 : push the current branch (marks: each repo's own)
	need_git || return
	action_busy && return
	gt_targets || return
	local i skip=0 why="" dirty=0 remote spec uflag upn xa line
	local -a items=() paths=() disp=()
	for i in "${TG[@]}"; do
		gt_push_block "$i"
		if [[ -n $PB ]]; then
			skip=$((skip + 1))
			[[ -z $why ]] && why="${R_NAME[$i]}: $PB"
			continue
		fi
		if [[ -n ${R_UP[$i]} ]]; then
			if [[ ${R_UP[$i]} == */* ]]; then
				remote=${R_UP[$i]%%/*}
				upn=${R_UP[$i]#*/}
			else
				gt_gitdir "${R_PATH[$i]}" && gt_remotes "$GC"
				remote=${RM_NAME:-origin}
				upn=${R_UP[$i]}
			fi
			spec="${R_BR[$i]}:$upn"
			uflag=n
			xa=""
			((R_AH[i] > 0)) && xa=" +${R_AH[$i]}"
		else
			gt_gitdir "${R_PATH[$i]}" && gt_remotes "$GC"
			remote=${RM_NAME:-origin}
			spec=${R_BR[$i]}
			upn=$spec
			uflag=y
			xa=" (sets upstream)"
		fi
		((R_STG[i] + R_UNS[i] > 0)) && dirty=1
		items+=("${R_PATH[$i]}"$'\037'"$remote"$'\037'"$spec"$'\037'"$uflag")
		paths+=("${R_PATH[$i]}")
		disp+=("  ${R_NAME[$i]}: ${R_BR[$i]} -> $remote/$upn$xa")
	done
	if ((${#items[@]} == 0)); then
		toast "not pushed — $why" "$YE"
		return
	fi
	ACT_PATHS=("${paths[@]}")
	term_open "Push current branch"
	for line in "${disp[@]}"; do printf '%s\n' "$line"; done
	((dirty)) && printf '  %sUncommitted changes are not pushed.%s\n' "$YE" "$R"
	((skip)) && printf '  Skipped %s (%s)\n' "$skip" "$why"
	printf '\n'
	confirm_yes "  Push? [y/N] " || {
		term_close "not pushed"
		return
	}
	term_close
	local ok="pushed ${paths[0]##*/}"
	((${#paths[@]} > 1)) && ok="pushed ${#paths[@]} repositories"
	((skip)) && ok+=" · skipped $skip ($why)"
	quick "pushing ${#paths[@]}…" "$ok" gt_net_many push "${items[@]}"
	build_list
}

do_commit() { # C on 02 : commit the staged changes (message in the editor)
	need_git || return
	action_busy && return
	gt_cur || return
	local i staged=0 msgf="" mtext="" tmpd="" rc=0 first="" subj=""
	for ((i = 0; i < ${#C_XY[@]}; i++)); do
		case ${C_XY[$i]} in
		[.\?]*) ;;
		*) staged=$((staged + 1)) ;;
		esac
	done
	if ((staged == 0)); then
		toast "nothing staged — t stages a file first" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Commit — ${R_NAME[$CURI]}"
	printf '  %s staged file(s). Unstaged and untracked files stay.\n\n' "$staged"
	confirm_yes "  Commit staged changes? [y/N] " || {
		term_close "not committed"
		return
	}
	gt_tmpdir || {
		term_close "no temp directory" "$RE"
		return
	}
	tmpd=$TMPD
	msgf=$TMPD/commitmsg
	printf '# Commit message. Lines starting with # are comments.\n#\n# Subject, blank line, body.\n' >"$msgf"
	gt_edit_msg "$msgf" || rc=$?
	if ((rc == 2)); then
		ask mtext "  Commit message (subject): "
		if [[ -z $mtext ]]; then
			rm -rf -- "$tmpd" 2>/dev/null
			term_close "cancelled — no commit message"
			return
		fi
		run_shown git -C "$CUR" commit -m "$mtext"
		first=$mtext
	elif ((rc == 0)); then
		IFS= read -r first <"$msgf" || first=""
		run_shown git -C "$CUR" commit -F "$msgf"
	else
		rm -rf -- "$tmpd" 2>/dev/null
		term_close "cancelled — no commit message"
		return
	fi
	rm -rf -- "$tmpd" 2>/dev/null
	ctl_clean subj "$first"
	if ((RC == 0)); then term_close "committed: $subj" "$GR"; else term_close "commit failed — see output above" "$RE"; fi
}

do_amend() { # A on 01/03 : rewrite HEAD (tier3; never a pushed HEAD)
	need_git || return
	action_busy && return
	gt_cur || return
	gt_bare_stop && return
	if ((R_DET[CURI])); then
		toast "detached HEAD — amend it in a shell (Enter on 01)" "$YE"
		return
	fi
	if ((R_CON[CURI])) || [[ -n ${R_OP[$CURI]} ]]; then
		toast "${R_OP[CURI]:-conflicts} in progress — finish it first" "$YE"
		return
	fi
	if [[ -z ${R_OID[$CURI]:-} ]]; then
		toast "${R_NAME[$CURI]} has no commits yet" "$YE"
		return
	fi
	local upref=""
	if [[ -n ${R_UP[$CURI]} ]]; then
		if [[ ${R_UP[$CURI]} == */* ]]; then
			upref="refs/remotes/${R_UP[$CURI]}"
		else
			upref="refs/heads/${R_UP[$CURI]}"
		fi
		if git -C "$CUR" merge-base --is-ancestor HEAD "$upref" 2>/dev/null; then
			toast "HEAD is already pushed (${R_UP[$CURI]}) — amend it in a shell" "$YE"
			return
		fi
	fi
	local a m cur="" subj="" msgf="" mtext="" tmpd="" rc=0
	ACT_PATHS=("$CUR")
	term_open "Amend HEAD — ${R_NAME[$CURI]}"
	gt_age "${R_CT[$CURI]:-0}"
	printf '  HEAD %s ago: %s\n\n' "$AGE" "${R_SUB[$CURI]}"
	ask a "  Type amend to rewrite HEAD, Enter cancels: "
	if [[ $a != amend ]]; then
		term_close "not amended"
		return
	fi
	ask m "  (k)eep message or (e)dit it? Enter = keep: "
	case $m in
	[eE]*)
		cur=$(git -C "$CUR" log -1 --format=%B)
		gt_tmpdir || {
			term_close "no temp directory" "$RE"
			return
		}
		tmpd=$TMPD
		msgf=$TMPD/amendmsg
		printf '%s\n' "$cur" >"$msgf"
		gt_edit_msg "$msgf" || rc=$?
		case $rc in
		0)
			run_shown git -C "$CUR" commit --amend -F "$msgf"
			;;
		2)
			subj=${cur%%$'\n'*}
			printf '  No editor found: a one-line subject only (body dropped).\n\n'
			ask mtext "  New subject: " "$subj"
			if [[ -z $mtext ]]; then
				rm -rf -- "$tmpd" 2>/dev/null
				term_close "cancelled"
				return
			fi
			run_shown git -C "$CUR" commit --amend -m "$mtext"
			;;
		*)
			rm -rf -- "$tmpd" 2>/dev/null
			term_close "cancelled"
			return
			;;
		esac
		;;
	*)
		run_shown git -C "$CUR" commit --amend --no-edit
		;;
	esac
	[[ -n $tmpd ]] && rm -rf -- "$tmpd" 2>/dev/null
	if ((RC == 0)); then term_close "HEAD amended" "$GR"; else term_close "amend failed — see output above" "$RE"; fi
}

do_file_history() { # H on 02 : paged history of the selected file
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	if [[ ${C_KIND[$GI]} == \? ]]; then
		toast "${C_PATH[$GI]##*/} is untracked — no history yet" "$YE"
		return
	fi
	RET_MODE=none
	term_open "File history — ${C_PATH[$GI]}"
	page git -C "$CUR" log --follow --color=always --oneline --decorate -- "${C_PATH[$GI]}"
	term_close
}

do_blame() { # B on 02 : paged blame of the selected file
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	if [[ ${C_KIND[$GI]} == \? ]]; then
		toast "${C_PATH[$GI]##*/} is untracked — blame needs a tracked file" "$YE"
		return
	fi
	RET_MODE=none
	term_open "Blame — ${C_PATH[$GI]}"
	page git -C "$CUR" blame -- "${C_PATH[$GI]}"
	term_close
}

do_pickaxe() { # f on 06 : paged log -S search over all history
	need_git || return
	action_busy && return
	gt_cur || return
	local pat=""
	RET_MODE=none
	term_open "Search history — ${R_NAME[$CURI]}"
	ask pat "  Search commits for text: "
	[[ -n $pat ]] || {
		term_close "cancelled"
		return
	}
	page git -C "$CUR" log --color=always --oneline --decorate -S "$pat" -- .
	term_close
}

do_shell() { # Enter on 01 : a shell in the repo
	local p=${R_PATH[$1]} sh=${SHELL:-bash}
	command -v "$sh" >/dev/null 2>&1 || sh=bash
	ACT_PATHS=("$p")
	term_open "Shell — ${R_NAME[$1]}"
	printf '  %s%s · type exit to return to Repos%s\n\n' "$DI" "$p" "$R"
	(cd -- "$p" && run_tty "$sh" -i)
	TERM_NOWAIT=1 # the user left the shell; run_tty already held an error
	term_close
}

do_trust() { # Enter on an unsafe repo : git config --global --add safe.directory
	local p=${R_PATH[$1]} sp
	sp=$p
	ACT_PATHS=("$p")
	term_open "Trust — ${R_NAME[$1]}" # first: cygpath is a fork
	gt_win && command -v cygpath >/dev/null 2>&1 && sp=$(cygpath -m "$p")
	printf '  Git will not read a repository owned by another user (CVE-2022-24765)\n'
	printf '  until you list it in safe.directory. Only trust folders you know.\n\n'
	if ! confirm_yes "  Trust $sp? [y/N] "; then
		term_close "not trusted"
		return
	fi
	if run_shown git config --global --add safe.directory "$sp"; then
		term_close "${R_NAME[$1]} trusted" "$GR"
	else
		term_close "could not change the git config" "$RE"
	fi
}

gt_edit_msg() { # file : edit in $VISUAL/$EDITOR, strip # comments -> 0 ready, 1 cancelled/empty, 2 no editor
	local f=$1 line out="" have=0 rc=0
	pick_editor
	command -v "${ED%% *}" >/dev/null 2>&1 || return 2
	edit_file "$f" || rc=$?
	((rc == 2)) && return 2
	((rc == 0)) || return 1
	while IFS= read -r line || [[ -n $line ]]; do
		[[ $line == \#* ]] && continue
		case $line in *[![:space:]]*) have=1 ;; esac
		out+="$line"$'\n'
	done <"$f"
	((have)) || return 1
	printf '%s' "$out" >"$f"
	return 0
}

do_tag_new() { # i on 05 : lightweight or annotated tag on HEAD (tier1 confirm)
	need_git || return
	action_busy && return
	gt_cur || return
	if [[ -z ${R_OID[$CURI]:-} ]]; then
		toast "${R_NAME[$CURI]} has no commits yet" "$YE"
		return
	fi
	local name a mtext="" msgf="" tmpd="" detstr="" rc=0
	((R_DET[CURI])) && detstr=" (detached)"
	ACT_PATHS=("$CUR")
	term_open "New tag — ${R_NAME[$CURI]}"
	printf '  On HEAD %s%s\n\n' "${R_OID[$CURI]:0:7}" "$detstr"
	ask name "  Tag name: "
	[[ -n $name ]] || {
		term_close "cancelled"
		return
	}
	case $name in
	-* | *[[:space:]]*)
		term_close "'$name' is not a valid tag name" "$RE"
		return
		;;
	esac
	if ! git -C "$CUR" check-ref-format "refs/tags/$name" 2>/dev/null; then
		term_close "'$name' is not a valid tag name" "$RE"
		return
	fi
	if git -C "$CUR" rev-parse -q --verify "refs/tags/$name" >/dev/null 2>&1; then
		term_close "tag $name already exists" "$RE"
		return
	fi
	ask a "  (l)ightweight or (a)nnotated tag? Enter = lightweight: "
	case $a in
	[aA]*)
		gt_tmpdir || {
			term_close "no temp directory" "$RE"
			return
		}
		tmpd=$TMPD
		msgf=$TMPD/tagmsg
		printf '# Tag message. Lines starting with # are comments.\n' >"$msgf"
		gt_edit_msg "$msgf" || rc=$?
		if ((rc == 2)); then
			ask mtext "  Tag message: "
			[[ -n $mtext ]] || {
				rm -rf -- "$tmpd" 2>/dev/null
				term_close "cancelled"
				return
			}
			msgf=""
		elif ((rc == 0)); then
			mtext=""
		else
			rm -rf -- "$tmpd" 2>/dev/null
			term_close "cancelled — no tag message"
			return
		fi
		confirm_yes "  Create annotated tag $name? [y/N] " || {
			rm -rf -- "$tmpd" 2>/dev/null
			term_close "not created"
			return
		}
		if [[ -n $msgf ]]; then
			run_shown git -C "$CUR" tag -a -F "$msgf" -- "$name"
		else
			run_shown git -C "$CUR" tag -a -m "$mtext" -- "$name"
		fi
		;;
	*)
		confirm_yes "  Create lightweight tag $name? [y/N] " || {
			term_close "not created"
			return
		}
		run_shown git -C "$CUR" tag -- "$name"
		;;
	esac
	[[ -n $tmpd ]] && rm -rf -- "$tmpd" 2>/dev/null
	if ((RC == 0)); then term_close "tag $name created" "$GR"; else term_close "could not create tag $name" "$RE"; fi
}

gt_tag_delete() { # d on 05 : delete a local tag (tier2: type its name)
	sel_gi || return
	local n=${T_NAME[$GI]} a
	ACT_PATHS=("$CUR")
	term_open "Delete tag — $n"
	printf '  %sLocal only: a pushed copy on the remote survives.%s\n\n' "$YE" "$R"
	ask a "  Type the tag name ($n) to delete it: "
	if [[ $a != "$n" ]]; then
		term_close "not deleted"
		return
	fi
	run_shown git -C "$CUR" tag -d -- "$n"
	if ((RC == 0)); then term_close "tag $n deleted" "$GR"; else term_close "could not delete tag $n" "$RE"; fi
}

gt_tag_remote() { # picked repo -> TRM (origin else first remote); 1 when none
	TRM=""
	gt_gitdir "$CUR" || return 1
	gt_remotes "$GC"
	TRM=$RM_NAME
	[[ -n $TRM ]]
}

do_tag_push() { # p on 05 : push the selected tag (tier1 confirm, background)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local n=${T_NAME[$GI]} remote
	gt_tag_remote || {
		toast "${R_NAME[$CURI]} has no remote" "$YE"
		return
	}
	remote=$TRM
	ACT_PATHS=("$CUR")
	term_open "Push tag — ${R_NAME[$CURI]}"
	printf '  Push tag %s to %s?\n\n' "$n" "$remote"
	confirm_yes "  Push? [y/N] " || {
		term_close "not pushed"
		return
	}
	term_close
	NET_REMOTE=$remote GT_PUSH_SPEC="refs/tags/$n" quick "pushing tag $n…" "pushed tag $n to $remote" gt_net_many push "$CUR"
	NET_REMOTE=""
	GT_PUSH_SPEC=""
}

do_tag_push_all() { # T on 05 : push all tags (tier2: type "tags")
	need_git || return
	action_busy && return
	gt_cur || return
	local remote a
	gt_tag_remote || {
		toast "${R_NAME[$CURI]} has no remote" "$YE"
		return
	}
	remote=$TRM
	ACT_PATHS=("$CUR")
	term_open "Push all tags — ${R_NAME[$CURI]}"
	printf '  Push all tags to %s?\n\n' "$remote"
	ask a "  Type tags to push all tags: "
	if [[ $a != tags ]]; then
		term_close "not pushed"
		return
	fi
	term_close
	NET_REMOTE=$remote GT_PUSH_SPEC="--tags" quick "pushing all tags…" "pushed all tags to $remote" gt_net_many push "$CUR"
	NET_REMOTE=""
	GT_PUSH_SPEC=""
}

gt_remote_name_ok() { # name -> 0 when usable as a remote name
	case $1 in
	'' | *[!A-Za-z0-9._-]*) return 1 ;;
	esac
	return 0
}

add_remote_check() { # form_run check hook for do_remote_add -> form_bad on error
	if ! gt_remote_name_ok "$rn"; then
		form_bad rn "letters, digits, . _ - only"
		return 1
	fi
	local i
	for ((i = 0; i < ${#RMT_NAME[@]}; i++)); do
		if [[ ${RMT_NAME[$i]} == "$rn" ]]; then
			form_bad rn "remote $rn already exists"
			return 1
		fi
	done
	case $ru in
	'' | -*)
		form_bad ru "URL required, must not start with -"
		return 1
		;;
	esac
	return 0
}

do_remote_add() { # i on 07 : add a remote (form; duplicate/invalid refused inline)
	need_git || return
	action_busy && return
	gt_cur || return
	local rn="" ru=""
	ACT_PATHS=("$CUR")
	term_open "Add remote — ${R_NAME[$CURI]}"
	form_new
	form_add rn "remote name" text "" "letters, digits, . _ -"
	form_add ru URL text "" "the remote's address"
	form_run "Add remote" add_remote_check || {
		term_close "cancelled"
		return
	}
	run_shown git -C "$CUR" remote add -- "$rn" "$ru"
	if ((RC == 0)); then term_close "remote $rn added" "$GR"; else term_close "could not add remote $rn" "$RE"; fi
}

do_remote_rename() { # n on 07 : rename a remote (tier1 confirm)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local old=${RMT_NAME[$GI]} nn="" i
	ACT_PATHS=("$CUR")
	term_open "Rename remote — $old"
	printf '  %s\n\n' "${RMT_URL[$GI]}"
	ask nn "  New name: "
	[[ -n $nn ]] || {
		term_close "cancelled"
		return
	}
	if ! gt_remote_name_ok "$nn"; then
		term_close "'$nn' is not a valid remote name" "$RE"
		return
	fi
	for ((i = 0; i < ${#RMT_NAME[@]}; i++)); do
		if ((i != GI)) && [[ ${RMT_NAME[$i]} == "$nn" ]]; then
			term_close "remote $nn already exists" "$RE"
			return
		fi
	done
	confirm_yes "  Rename $old to $nn? [y/N] " || {
		term_close "not renamed"
		return
	}
	run_shown git -C "$CUR" remote rename -- "$old" "$nn"
	if ((RC == 0)); then term_close "remote $old renamed to $nn" "$GR"; else term_close "could not rename remote $old" "$RE"; fi
}

do_remote_seturl() { # e on 07 : set a remote's fetch or push URL (masked *** refused)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local rn=${RMT_NAME[$GI]} which="" ru="" mode=""
	ACT_PATHS=("$CUR")
	term_open "Edit remote — $rn"
	printf '  fetch %s\n  push  %s\n\n' "${RMT_URL[$GI]}" "${RMT_PUSH[$GI]}"
	ask which "  Edit (f)etch or (p)ush URL? Enter cancels: "
	case $which in
	[pP]*) mode=push ;;
	[fF]*) mode=fetch ;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	if [[ $mode == push ]]; then
		ask ru "  New push URL: "
	else
		ask ru "  New fetch URL: "
	fi
	[[ -n $ru ]] || {
		term_close "cancelled"
		return
	}
	case $ru in
	*'***'*)
		term_close "refused: masked URL — edit credentialed URLs in a shell (Enter on 01)" "$RE"
		return
		;;
	esac
	case $ru in
	-*)
		term_close "URL must not start with -" "$RE"
		return
		;;
	esac
	if [[ $mode == push ]]; then
		run_shown git -C "$CUR" remote set-url --push -- "$rn" "$ru"
	else
		run_shown git -C "$CUR" remote set-url -- "$rn" "$ru"
	fi
	if ((RC == 0)); then term_close "remote $rn updated" "$GR"; else term_close "could not update remote $rn" "$RE"; fi
}

gt_remote_delete() { # d on 07 : delete a remote (tier2: type its name)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local rn=${RMT_NAME[$GI]} a
	ACT_PATHS=("$CUR")
	term_open "Delete remote — $rn"
	printf '  %sIts %s tracking branch(es) are deleted too.%s\n' "$YE" "${RMT_NBR[$GI]}" "$R"
	printf '  Local branches keep their upstream setting and then show as gone.\n\n'
	ask a "  Type the remote name ($rn) to delete it: "
	if [[ $a != "$rn" ]]; then
		term_close "not deleted"
		return
	fi
	run_shown git -C "$CUR" remote remove -- "$rn"
	if ((RC == 0)); then term_close "remote $rn deleted" "$GR"; else term_close "could not delete remote $rn" "$RE"; fi
}

do_remote_fetch() { # F on 07 : fetch (and prune) only the selected remote
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local rn=${RMT_NAME[$GI]}
	ACT_PATHS=("$CUR")
	NET_REMOTE=$rn quick "fetching $rn…" "fetched $rn" gt_net_many fetch "$CUR"
	NET_REMOTE=""
}

do_remote_push() { # p on 07 : push the current branch to the selected remote
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	if ((R_DET[CURI])); then
		toast "detached HEAD — push a branch from 01/03 (p)" "$YE"
		return
	fi
	if [[ -z ${R_OID[$CURI]:-} ]]; then
		toast "${R_NAME[$CURI]} has no commits yet" "$YE"
		return
	fi
	local rn=${RMT_NAME[$GI]} uflag=y xa=" (sets upstream)"
	case ${R_UP[$CURI]} in
	"$rn"/*) uflag=n xa="" ;;
	esac
	ACT_PATHS=("$CUR")
	term_open "Push to $rn — ${R_NAME[$CURI]}"
	printf '  %s -> %s/%s%s\n' "${R_BR[$CURI]}" "$rn" "${R_BR[$CURI]}" "$xa"
	((R_STG[CURI] + R_UNS[CURI] > 0)) && printf '  %sUncommitted changes are not pushed.%s\n' "$YE" "$R"
	printf '\n'
	confirm_yes "  Push? [y/N] " || {
		term_close "not pushed"
		return
	}
	term_close
	NET_REMOTE=$rn GT_PUSH_SPEC=${R_BR[$CURI]} GT_PUSH_U=$uflag quick "pushing ${R_BR[$CURI]} to $rn…" "pushed ${R_BR[$CURI]} to $rn" gt_net_many push "$CUR"
	NET_REMOTE=""
	GT_PUSH_SPEC=""
	GT_PUSH_U=""
}

gt_remote_branch_delete() { # D on 03 : delete the selected branch on its remote (tier2)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local b=${B_NAME[$GI]} remote="" a
	if [[ $b == "${R_DEF[$CURI]:-}" ]]; then
		toast "$b is the default branch — not deleted here" "$YE"
		return
	fi
	if [[ ${B_UP[$GI]} == */* ]]; then
		remote=${B_UP[$GI]%%/*}
	else
		gt_tag_remote || {
			toast "${R_NAME[$CURI]} has no remote" "$YE"
			return
		}
		remote=$TRM
	fi
	ACT_PATHS=("$CUR")
	term_open "Delete remote branch — $b"
	printf '  Deletes %s/%s on the server. The local branch stays.\n\n' "$remote" "$b"
	ask a "  Type the branch name ($b) to delete the remote branch: "
	if [[ $a != "$b" ]]; then
		term_close "not deleted"
		return
	fi
	term_close
	NET_REMOTE=$remote GT_PUSH_SPEC="--delete refs/heads/$b" quick "deleting remote branch $b…" "deleted $remote/$b" gt_net_many push "$CUR"
	NET_REMOTE=""
	GT_PUSH_SPEC=""
	GT_PUSH_U=""
}

gt_remote_tag_delete() { # D on 05 : delete the selected tag on the remote (tier2)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local n=${T_NAME[$GI]} remote a
	gt_tag_remote || {
		toast "${R_NAME[$CURI]} has no remote" "$YE"
		return
	}
	remote=$TRM
	ACT_PATHS=("$CUR")
	term_open "Delete remote tag — $n"
	printf '  Deletes %s refs/tags/%s on the server. The local tag stays.\n\n' "$remote" "$n"
	ask a "  Type the tag name ($n) to delete the remote tag: "
	if [[ $a != "$n" ]]; then
		term_close "not deleted"
		return
	fi
	term_close
	NET_REMOTE=$remote GT_PUSH_SPEC="--delete refs/tags/$n" quick "deleting remote tag $n…" "deleted remote tag $n" gt_net_many push "$CUR"
	NET_REMOTE=""
	GT_PUSH_SPEC=""
	GT_PUSH_U=""
}

gt_view_remotes() { # repo : remotes with credentials masked (never raw remote -v)
	local line nm u rest
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		nm=${line%%[[:space:]]*}
		rest=${line#"$nm"}
		gt_trim rest "$rest"
		u=${rest%%[[:space:]]*}
		gt_mask "$u"
		printf '%s %s %s\n' "$nm" "$MURL" "${rest#"$u"}"
	done < <(git -C "$1" remote -v 2>&1)
}

gt_view_path() { # repo path : every commit that touched it, on any branch
	gt_ro "$1" rev-list --all --pretty=format:'%h  %cd  %an  %s' --date=short -- "$2" 2>&1 | LC_ALL=C grep -v '^commit [0-9a-f]*$'
}

gt_view_report() { # report row : its texts in full
	printf '%s: %s %s\n\n' "${Q_NAME[$1]}" "${Q_ST[$1]}" "${Q_SIZE[$1]}"
	[[ -n ${Q_VAL[$1]} ]] && printf '%s\n\n' "${Q_VAL[$1]}"
	printf '%s\n' "${Q_NOTE[$1]}"
}

gt_view_repo() { # repo : status and recent history (for the pager)
	if ! gt_is_bare "$1"; then
		git -C "$1" -c color.ui=always status 2>&1
		printf '\n'
	fi
	git -C "$1" log --color=always --oneline --graph --decorate -40 2>&1
}

gt_view_file() { # repo path kind : the file's diff against HEAD (or its text)
	if [[ $3 == \? ]]; then
		if [[ -d $1/$2 ]]; then
			ls -la -- "$1/$2"
		else
			git -C "$1" diff --color=always --no-index -- /dev/null "$2" 2>&1
		fi
	elif git -C "$1" rev-parse -q --verify HEAD >/dev/null 2>&1; then
		git -C "$1" diff --color=always HEAD -- "$2" 2>&1
	else
		git -C "$1" diff --color=always --cached -- "$2" 2>&1
	fi
}

gt_base() { # -> BASE, the default branch the picked repo compares against
	BASE=""
	local def=${R_DEF[$CURI]:-}
	[[ -n $def ]] || return 1
	gt_gitdir "$CUR" || return 1
	gt_remotes "$GC"
	if [[ -n $RM_NAME ]] && gt_has_ref "$GC" "refs/remotes/$RM_NAME/$def"; then
		BASE="$RM_NAME/$def"
	elif gt_has_ref "$GC" "refs/heads/$def"; then
		BASE=$def
	fi
	[[ -n $BASE ]]
}

do_view() { # v / Enter on 02-04
	need_git || return
	action_busy && return
	sel_gi || return
	if ((SHEET == 7)) && [[ ${Q_ACT[$GI]} == size || ${Q_ACT[$GI]} == pr ]]; then
		start_ask "${Q_ACT[$GI]}"
		return
	fi
	RET_MODE=none
	case $SHEET in
	0)
		[[ ${R_ST[$GI]} == ok ]] || {
			toast "${R_NAME[$GI]}: ${R_ERR[$GI]:-not readable}" "$YE"
			return
		}
		term_open "Status and log — ${R_NAME[$GI]}"
		page gt_view_repo "${R_PATH[$GI]}"
		;;
	1)
		term_open "Diff — ${C_PATH[$GI]}"
		page gt_view_file "$CUR" "${C_PATH[$GI]}" "${C_KIND[$GI]}"
		;;
	2)
		term_open "Log — ${B_NAME[$GI]}"
		if gt_base && [[ ${B_NAME[$GI]} != "${R_DEF[$CURI]}" ]]; then
			printf '  %scommits on %s that are not in %s:%s\n\n' "$DI" "${B_NAME[$GI]}" "$BASE" "$R"
			page git -C "$CUR" log --color=always --oneline --graph --decorate -20000 "$BASE..${B_NAME[$GI]}" --
		else
			page git -C "$CUR" log --color=always --oneline --graph --decorate -20000 "${B_NAME[$GI]}" --
		fi
		;;
	3)
		term_open "Stash — ${S_REF[$GI]}"
		page git -C "$CUR" stash show -p --stat --color=always "${S_REF[$GI]}"
		;;
	4)
		term_open "Tag — ${T_NAME[$GI]}"
		page git -C "$CUR" show --stat --color=always "refs/tags/${T_NAME[$GI]}"
		;;
	5)
		term_open "Commit — ${H_OID[$GI]}"
		page git -C "$CUR" show --stat --color=always "${H_OID[$GI]}"
		;;
	6)
		term_open "Remotes — ${R_NAME[$CURI]}"
		page gt_view_remotes "$CUR"
		;;
	7)
		term_open "Report — ${Q_NAME[$GI]}"
		if [[ ${Q_ACT[$GI]} == path ]]; then
			page gt_view_path "$CUR" "${Q_NAME[$GI]}"
		else page gt_view_report "$GI"; fi
		;;
	esac
	term_close
}

do_log() { # L : the whole graph
	need_git || return
	action_busy && return
	local p
	if ((SHEET == 0)); then
		sel_gi || return
		[[ ${R_ST[$GI]} == ok ]] || return
		p=${R_PATH[$GI]}
	else
		gt_cur || return
		p=$CUR
	fi
	RET_MODE=none
	term_open "Graph — ${p##*/}"
	page git -C "$p" log --color=always --graph --oneline --decorate --all -20000
	term_close
}

do_edit() { # e : the repo in VS Code / $EDITOR, or one changed file
	need_git || return
	action_busy && return
	sel_gi || return
	if ((SHEET == 1)); then
		local f="$CUR/${C_PATH[$GI]}"
		[[ -d $f ]] && {
			toast "${C_PATH[$GI]} is a folder" "$YE"
			return
		}
		ACT_PATHS=("$CUR")
		term_open "Edit — ${C_PATH[$GI]}"
		edit_file "$f"
		term_close
		return
	fi
	local p
	if ((SHEET == 0)); then p=${R_PATH[$GI]}; else p=$CUR; fi
	[[ -n $p ]] || return
	if command -v code >/dev/null 2>&1; then
		code "$p" >/dev/null 2>&1 &
		toast "opened ${p##*/} in VS Code" "$GR"
		return
	fi
	pick_editor
	RET_MODE=probe
	ACT_PATHS=("$p")
	term_open "Editor — ${p##*/}"
	# The editor may carry flags ("subl -w"), so it is split on spaces.
	# shellcheck disable=SC2086
	(cd -- "$p" && run_tty $ED .)
	term_close
}

do_toggle() { # t : stage / unstage a file, apply / pop a stash
	need_git || return
	action_busy && return
	case $SHEET in
	1) gt_stage ;;
	3) gt_stash_apply ;;
	*) not_here t "stage/unstage on 02 CHANGES, apply/pop on 04 STASHES" ;;
	esac
}

gt_stage() {
	sel_gi || return
	local f=${C_PATH[$GI]} xy=${C_XY[$GI]} k=${C_KIND[$GI]}
	ACT_PATHS=("$CUR")
	if [[ $k == u ]]; then
		quick "marking ${f##*/} resolved…" "${f##*/} marked resolved" git -C "$CUR" add -- "$f"
	elif [[ $k != \? && ${xy:0:1} != . && ${xy:1:1} == . ]]; then
		if [[ -z ${R_OID[$CURI]} ]]; then
			quick "unstaging…" "${f##*/} unstaged" git -C "$CUR" rm -q --cached -- "$f"
		elif [[ -n ${C_ORIG[$GI]} ]]; then # a rename: both sides
			quick "unstaging…" "${f##*/} unstaged" git -C "$CUR" reset -q -- "$f" "${C_ORIG[$GI]}"
		else
			quick "unstaging…" "${f##*/} unstaged" git -C "$CUR" reset -q -- "$f"
		fi
	else
		quick "staging…" "${f##*/} staged" git -C "$CUR" add -A -- "$f"
	fi
}

gt_stash_apply() {
	sel_gi || return
	local ref=${S_REF[$GI]} a
	if ((R_CON[CURI])) || [[ -n ${R_OP[$CURI]} ]]; then
		toast "finish the ${R_OP[$CURI]:-conflict resolution} first" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Stash — $ref"
	printf '  %s%s%s\n\n' "$DI" "${S_MSG[$GI]}" "$R"
	ask a "  (a)pply and keep it, (p)op it, or Enter to cancel: "
	case $a in
	[aA]*) run_shown git -C "$CUR" stash apply "$ref" ;;
	[pP]*) run_shown git -C "$CUR" stash pop "$ref" ;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	if ((RC == 0)); then term_close "$ref applied" "$GR"; else term_close "stash did not apply cleanly — see 02 CHANGES" "$YE"; fi
}

do_remove() { # d : discard a file, delete a branch, drop a stash
	need_git || return
	action_busy && return
	case $SHEET in
	1) gt_discard ;;
	2) gt_branch_delete ;;
	3) gt_stash_drop ;;
	4) gt_tag_delete ;;
	6) gt_remote_delete ;;
	*) not_here d "discard / delete / drop work on sheets 02-05, 07" ;;
	esac
}

gt_discard() {
	sel_gi || return
	local f=${C_PATH[$GI]} xy=${C_XY[$GI]} k=${C_KIND[$GI]} a
	case $k in
	u)
		toast "${f##*/} is in conflict — resolve it (e) instead" "$YE"
		return
		;;
	2)
		toast "${f##*/} was renamed — undo that in a shell (Enter on 01)" "$YE"
		return
		;;
	esac
	ACT_PATHS=("$CUR")
	term_open "Discard — $f"
	if [[ $k == \? ]]; then
		printf '  %s is untracked: git has no copy of it. Deleting it is final.\n\n' "$f"
		if [[ $f == */ || -d $CUR/$f ]]; then
			ls -la -- "$CUR/$f" 2>/dev/null | head -n 12
			printf '\n'
			ask a "  Type the folder name (${f%/}) to delete it: "
			if [[ $a != "${f%/}" ]]; then
				term_close "not deleted"
				return
			fi
		elif ! confirm_yes "  Delete $f? [y/N] "; then
			term_close "not deleted"
			return
		fi
		run_shown rm -rf -- "$CUR/${f%/}"
		if ((RC == 0)); then term_close "${f##*/} deleted" "$GR"; else term_close "could not delete $f" "$RE"; fi
		return
	fi
	if [[ ${xy:0:1} == A ]]; then
		printf '  %s is new in the index: it is unstaged, the file itself is kept.\n\n' "$f"
		confirm_yes "  Unstage $f? [y/N] " || {
			term_close "nothing changed"
			return
		}
		run_shown git -C "$CUR" rm -q --cached -- "$f"
		if ((RC == 0)); then term_close "${f##*/} unstaged" "$GR"; else term_close "could not unstage $f" "$RE"; fi
		return
	fi
	git -C "$CUR" --no-pager diff --stat HEAD -- "$f" 2>/dev/null
	printf '\n  %sThe staged and unstaged changes to this file are lost for good.%s\n\n' "$YE" "$R"
	confirm_yes "  Discard every change to $f? [y/N] " || {
		term_close "nothing discarded"
		return
	}
	run_shown git -C "$CUR" checkout HEAD -- "$f"
	if ((RC == 0)); then term_close "${f##*/} restored to HEAD" "$GR"; else term_close "could not restore $f" "$RE"; fi
}

gt_branch_delete() {
	sel_gi || return
	local b=${B_NAME[$GI]} a
	if [[ ${B_HEAD[$GI]} == "*" ]]; then
		toast "$b is checked out — switch to another branch first (w)" "$YE"
		return
	fi
	if [[ $b == "${R_DEF[$CURI]:-}" ]]; then
		toast "$b is the default branch — not deleted here" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Delete branch — $b"
	gt_age "${B_CT[$GI]}"
	printf '  last commit %s ago: %s\n' "$AGE" "${B_SUB[$GI]}"
	printf '  upstream   %s\n\n' "${B_UP[$GI]:-none}${B_TRACK[$GI]:+ ${B_TRACK[$GI]}}"
	if ((B_MERGED[GI])); then
		printf '  %sMerged into %s: nothing is lost.%s\n\n' "$GR" "${R_DEF[$CURI]}" "$R"
		confirm_yes "  Delete $b? [y/N] " || {
			term_close "not deleted"
			return
		}
		run_shown git -C "$CUR" branch -d -- "$b"
	else
		printf '  %sNot merged into %s. Its unmerged commits survive only in the reflog.%s\n\n' "$YE" "${R_DEF[$CURI]:-the default branch}" "$R"
		ask a "  Type the branch name ($b) to force-delete it: "
		if [[ $a != "$b" ]]; then
			term_close "not deleted"
			return
		fi
		run_shown git -C "$CUR" branch -D -- "$b"
	fi
	if ((RC == 0)); then term_close "branch $b deleted" "$GR"; else term_close "could not delete $b" "$RE"; fi
}

gt_stash_drop() {
	sel_gi || return
	local ref=${S_REF[$GI]}
	ACT_PATHS=("$CUR")
	term_open "Drop stash — $ref"
	printf '  %s\n\n' "${S_MSG[$GI]}"
	git -C "$CUR" --no-pager stash show --stat "$ref" 2>/dev/null
	printf '\n'
	confirm_yes "  Drop $ref? It can only be recovered by its hash. [y/N] " || {
		term_close "kept"
		return
	}
	run_shown git -C "$CUR" stash drop "$ref"
	if ((RC == 0)); then term_close "$ref dropped" "$GR"; else term_close "could not drop $ref" "$RE"; fi
}

gt_op_block() { # index -> PB, why a merge-family action is refused ("" = allowed)
	local i=$1
	PB=""
	if [[ ${R_ST[$i]} != ok ]]; then
		PB="not readable"
	elif ((R_BARE[i])); then
		PB="a bare repository has no working tree"
	elif ((R_CON[i])); then
		PB="conflicts present"
	elif [[ -n ${R_OP[$i]} ]]; then
		PB="${R_OP[$i]} in progress"
	fi
}

gt_clean_block() { # index -> PB when tracked changes block merge/rebase ("" = clean)
	local i=$1
	gt_op_block "$i"
	[[ -n $PB ]] && return
	((R_STG[i] + R_UNS[i] > 0)) && PB="uncommitted changes"
}

do_merge() { # M on 03 : merge the selected branch into the current one
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local src=${B_NAME[$GI]}
	if [[ ${B_HEAD[$GI]} == "*" ]]; then
		toast "$src is already checked out" "$MU"
		return
	fi
	if ((R_DET[CURI])); then
		toast "detached HEAD — merge in a shell (Enter on 01)" "$YE"
		return
	fi
	gt_clean_block "$CURI"
	if [[ -n $PB ]]; then
		toast "not merged — $PB (commit or discard first)" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Merge — $src"
	gt_age "${B_CT[$GI]}"
	printf '  %s into %s\n' "$src" "${R_BR[$CURI]}"
	printf '  tip %s ago: %s\n\n' "$AGE" "${B_SUB[$GI]}"
	confirm_yes "  Merge $src? [y/N] " || {
		term_close "not merged"
		return
	}
	run_shown git -C "$CUR" merge --no-edit "$src"
	if ((RC == 0)); then term_close "merged $src" "$GR"; else term_close "merge stopped — resolve on 02 CHANGES, X aborts" "$RE"; fi
}

do_rebase() { # R on 03 : rebase the selected branch onto the default base (tier2)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local src=${B_NAME[$GI]} a
	if [[ ${B_HEAD[$GI]} == "*" && ${B_NAME[$GI]} == "${R_DEF[$CURI]:-}" ]]; then
		toast "$src is the default branch — nothing to rebase onto" "$YE"
		return
	fi
	if [[ $src == "${R_DEF[$CURI]:-}" ]]; then
		toast "$src is the default branch — nothing to rebase onto" "$YE"
		return
	fi
	gt_clean_block "$CURI"
	if [[ -n $PB ]]; then
		toast "not rebased — $PB (commit or discard first)" "$YE"
		return
	fi
	local upref=""
	if [[ -n ${B_UP[$GI]} ]]; then
		if [[ ${B_UP[$GI]} == */* ]]; then
			upref="refs/remotes/${B_UP[$GI]}"
		else
			upref="refs/heads/${B_UP[$GI]}"
		fi
		if git -C "$CUR" merge-base --is-ancestor "refs/heads/$src" "$upref" 2>/dev/null; then
			toast "$src is already pushed (${B_UP[$GI]}) — rebase it in a shell" "$YE"
			return
		fi
	fi
	gt_base || {
		toast "no default-branch base found — fetch first (F)" "$YE"
		return
	}
	local base=$BASE
	ACT_PATHS=("$CUR")
	term_open "Rebase — $src"
	if [[ ${B_HEAD[$GI]} != "*" ]]; then
		printf '  Switch to %s, then rebase onto %s.\n\n' "$src" "$base"
	else
		printf '  Rebase %s onto %s.\n\n' "$src" "$base"
	fi
	ask a "  Type the branch name ($src) to rebase it: "
	if [[ $a != "$src" ]]; then
		term_close "not rebased"
		return
	fi
	if [[ ${B_HEAD[$GI]} != "*" ]]; then
		run_shown git -C "$CUR" checkout "$src" --
		if ((RC != 0)); then
			term_close "switch failed — see output above" "$RE"
			return
		fi
	fi
	run_shown git -C "$CUR" rebase "$base"
	if ((RC == 0)); then term_close "rebased $src onto $base" "$GR"; else term_close "rebase stopped — resolve on 02 CHANGES, X aborts, or Enter shell" "$RE"; fi
}

do_abort() { # X : abort the operation in progress on the picked repo
	need_git || return
	action_busy && return
	gt_cur || return
	local op=${R_OP[$CURI]:-}
	if [[ -z $op ]]; then
		toast "nothing to abort — no operation in progress" "$MU"
		return
	fi
	local cmd=""
	case $op in
	merge) cmd="merge" ;;
	rebase | am) cmd="rebase" ;;
	cherry-pick) cmd="cherry-pick" ;;
	revert) cmd="revert" ;;
	bisect)
		toast "bisect — end it in a shell (Enter on 01)" "$YE"
		return
		;;
	*)
		toast "no abort for $op here — use a shell (Enter on 01)" "$YE"
		return
		;;
	esac
	ACT_PATHS=("$CUR")
	term_open "Abort $op — ${R_NAME[$CURI]}"
	printf '  This discards the in-progress %s and restores the pre-operation state.\n\n' "$op"
	confirm_yes "  Abort $op? [y/N] " || {
		term_close "not aborted"
		return
	}
	run_shown git -C "$CUR" "$cmd" --abort
	if ((RC == 0)); then term_close "$op aborted" "$GR"; else term_close "abort failed — see output above" "$RE"; fi
}

do_cherry_pick() { # y on 06 : cherry-pick the selected commit
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	gt_op_block "$CURI"
	if [[ -n $PB ]]; then
		toast "not cherry-picked — $PB" "$YE"
		return
	fi
	local oid=${H_OID[$GI]} subj=""
	ctl_clean subj "${H_SUB[$GI]}"
	ACT_PATHS=("$CUR")
	term_open "Cherry-pick — $oid"
	printf '  %s\n\n' "$subj"
	confirm_yes "  Cherry-pick $oid? [y/N] " || {
		term_close "not cherry-picked"
		return
	}
	run_shown git -C "$CUR" cherry-pick --no-edit "$oid"
	if ((RC == 0)); then term_close "cherry-picked $oid" "$GR"; else term_close "cherry-pick stopped — resolve on 02, X aborts" "$RE"; fi
}

do_revert() { # Y on 06 : revert the selected commit (editor message, then commit)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	gt_op_block "$CURI"
	if [[ -n $PB ]]; then
		toast "not reverted — $PB" "$YE"
		return
	fi
	case ${H_PAR[$GI]} in
	*" "*)
		toast "merge commit — revert it in a shell (needs -m 1)" "$YE"
		return
		;;
	esac
	local oid=${H_OID[$GI]} subj="" tmpd="" msgf="" rc=0
	ctl_clean subj "${H_SUB[$GI]}"
	ACT_PATHS=("$CUR")
	term_open "Revert — $oid"
	printf '  %s\n\n' "$subj"
	confirm_yes "  Revert $oid? [y/N] " || {
		term_close "not reverted"
		return
	}
	gt_tmpdir || {
		term_close "no temp directory" "$RE"
		return
	}
	tmpd=$TMPD
	msgf=$TMPD/revertmsg
	printf 'Revert "%s"\n\nThis reverts commit %s.\n# Lines starting with # are comments.\n' "$subj" "$oid" >"$msgf"
	gt_edit_msg "$msgf" || rc=$?
	if ((rc != 0)); then
		rm -rf -- "$tmpd" 2>/dev/null
		if ((rc == 2)); then term_close "no editor — revert it in a shell" "$RE"; else term_close "cancelled"; fi
		return
	fi
	run_shown git -C "$CUR" revert --no-commit "$oid"
	if ((RC != 0)); then
		rm -rf -- "$tmpd" 2>/dev/null
		term_close "revert stopped — resolve on 02, X aborts" "$RE"
		return
	fi
	run_shown git -C "$CUR" commit -F "$msgf"
	rm -rf -- "$tmpd" 2>/dev/null
	if ((RC == 0)); then term_close "reverted $oid" "$GR"; else term_close "revert staged but commit failed — C on 02 commits it" "$RE"; fi
}

do_branch_new() { # i on 03 : create a branch from HEAD or the selected branch
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local src=${B_NAME[$GI]} nb=""
	ACT_PATHS=("$CUR")
	term_open "New branch — ${R_NAME[$CURI]}"
	printf '  From %s (no switch).\n\n' "$src"
	ask nb "  New branch name: "
	[[ -n $nb ]] || {
		term_close "cancelled"
		return
	}
	case $nb in
	-* | *[[:space:]]*)
		term_close "'$nb' is not a valid branch name" "$RE"
		return
		;;
	esac
	if ! git -C "$CUR" check-ref-format "refs/heads/$nb" 2>/dev/null; then
		term_close "'$nb' is not a valid branch name" "$RE"
		return
	fi
	if git -C "$CUR" rev-parse -q --verify "refs/heads/$nb" >/dev/null 2>&1; then
		term_close "branch $nb already exists" "$RE"
		return
	fi
	confirm_yes "  Create branch $nb from $src? [y/N] " || {
		term_close "not created"
		return
	}
	run_shown git -C "$CUR" branch -- "$nb" "$src"
	if ((RC == 0)); then term_close "branch $nb created" "$GR"; else term_close "could not create branch $nb" "$RE"; fi
}

do_branch_rename() { # n on 03 : rename a branch (tier1; never the checked-out one)
	need_git || return
	action_busy && return
	gt_cur || return
	sel_gi || return
	local b=${B_NAME[$GI]} nn=""
	if [[ ${B_HEAD[$GI]} == "*" ]]; then
		toast "$b is checked out — switch first (w)" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Rename branch — $b"
	[[ $b == "${R_DEF[$CURI]:-}" ]] && printf '  %sThe default branch: the remote HEAD still points at the old name.%s\n' "$YE" "$R"
	printf '\n'
	ask nn "  New name: "
	[[ -n $nn ]] || {
		term_close "cancelled"
		return
	}
	case $nn in
	-* | *[[:space:]]*)
		term_close "'$nn' is not a valid branch name" "$RE"
		return
		;;
	esac
	if ! git -C "$CUR" check-ref-format "refs/heads/$nn" 2>/dev/null; then
		term_close "'$nn' is not a valid branch name" "$RE"
		return
	fi
	if git -C "$CUR" rev-parse -q --verify "refs/heads/$nn" >/dev/null 2>&1; then
		term_close "branch $nn already exists" "$RE"
		return
	fi
	confirm_yes "  Rename $b to $nn? [y/N] " || {
		term_close "not renamed"
		return
	}
	run_shown git -C "$CUR" branch -m -- "$b" "$nn"
	if ((RC == 0)); then term_close "branch $b renamed to $nn" "$GR"; else term_close "could not rename branch $b" "$RE"; fi
}

gt_switch_remote() { # inside do_switch's action screen: create+switch tracking a remote branch
	local rb="" ln=""
	((R_STG[CURI] + R_UNS[CURI] > 0)) &&
		printf '  %sUncommitted changes come along; git stops if they would be overwritten.%s\n' "$YE" "$R"
	act_list < <(git -C "$CUR" for-each-ref --format='%(refname:short)' refs/remotes 2>/dev/null | grep -v '/HEAD$')
	ask rb "  Remote branch (origin/feat): "
	[[ -n $rb ]] || {
		term_close "cancelled"
		return
	}
	case $rb in
	*/*) ;;
	*)
		term_close "'$rb' is not a remote branch (want remote/name)" "$RE"
		return
		;;
	esac
	if ! git -C "$CUR" rev-parse -q --verify "refs/remotes/$rb" >/dev/null 2>&1; then
		term_close "no such remote branch: $rb" "$RE"
		return
	fi
	ln=${rb#*/}
	if git -C "$CUR" rev-parse -q --verify "refs/heads/$ln" >/dev/null 2>&1; then
		printf '  %s is already a local branch — switching to it.\n\n' "$ln"
		run_shown git -C "$CUR" checkout "$ln" --
	else
		confirm_yes "  Create local $ln tracking $rb and switch? [y/N] " || {
			term_close "not switched"
			return
		}
		run_shown git -C "$CUR" checkout --track -b "$ln" "$rb"
	fi
	if ((RC == 0)); then term_close "on $ln (tracking $rb)" "$GR"; else term_close "could not switch — see output above" "$RE"; fi
}

gt_ensure_detail() { # picked repo's detail arrays loaded (foreground; W/Y only)
	[[ $DCUR == "$CUR" && $DSTATE == ok ]] && return 0
	# Same base computation as start_detail, or B_MERGED would read all-zero
	# (verifier finding 1: a failed/empty load must not poison DSTATE=ok).
	local def=${R_DEF[$CURI]:-} base="" td="" rc=0
	gt_base && base=$BASE
	gt_tmpdir || return 1
	td=$TMPD
	gt_detail_job "$CUR" "$def" "$base" >"$td/detail.out" || rc=$?
	DCUR=$CUR
	if ((rc == 0)); then
		detail_apply <"$td/detail.out"
		DSTATE=ok
	else
		detail_apply </dev/null
		DSTATE=failed
	fi
	rm -rf -- "$td" 2>/dev/null
	((rc == 0))
}

wt_add_check() { # form_run check hook for do_worktree_menu's add form
	case $wp in
	'' | -*)
		form_bad wp "a path, not starting with -"
		return 1
		;;
	esac
	[[ -n $wbr ]] || {
		form_bad wbr "a branch name"
		return 1
	}
	case $wbr in
	-* | *[[:space:]]*)
		form_bad wbr "not a valid branch name"
		return 1
		;;
	esac
	if ! git -C "$CUR" check-ref-format "refs/heads/$wbr" 2>/dev/null; then
		form_bad wbr "not a valid branch name"
		return 1
	fi
	if [[ $wnew == y ]]; then
		if git -C "$CUR" rev-parse -q --verify "refs/heads/$wbr" >/dev/null 2>&1; then
			form_bad wbr "branch $wbr already exists"
			return 1
		fi
	else
		git -C "$CUR" rev-parse -q --verify "refs/heads/$wbr" >/dev/null 2>&1 || {
			form_bad wbr "no such local branch (or create it new)"
			return 1
		}
	fi
	gt_abs wp "$wp"
	return 0
}

do_worktree_menu() { # W on 01 : add / remove / prune worktrees of the picked repo
	need_git || return
	action_busy && return
	gt_cur || return
	gt_ensure_detail
	local a="" wp="" wbr="" wnew=n i found=""
	local -a wargs=()
	ACT_PATHS=("$CUR")
	term_open "Worktrees — ${R_NAME[$CURI]}"
	printf '  (a)dd a worktree, (r)emove one, or (p)rune stale registrations.\n\n'
	ask a "  Choice: "
	case $a in
	[aA]*)
		form_new
		form_add wp "worktree path" text "" "a new folder next to this repository works well"
		form_add wbr branch text "${R_BR[$CURI]:-}" "existing branch, or the new branch's name"
		form_add wnew "create new branch" yn n ""
		form_run "Add worktree" wt_add_check || {
			term_close "cancelled"
			return
		}
		wargs=(worktree add)
		if [[ $wnew == y ]]; then
			wargs+=(-b "$wbr" "$wp")
		else
			wargs+=("$wp" "$wbr")
		fi
		run_shown git -C "$CUR" "${wargs[@]}"
		if ((RC == 0)); then term_close "worktree added at $wp" "$GR"; else term_close "could not add worktree — see output above" "$RE"; fi
		;;
	[rR]*)
		for ((i = 0; i < ${#W_PATH[@]}; i++)); do printf '  %s\n' "${W_PATH[$i]}"; done
		printf '\n'
		ask wp "  Worktree path to remove (type it in full): "
		for ((i = 0; i < ${#W_PATH[@]}; i++)); do [[ ${W_PATH[$i]} == "$wp" ]] && found=1; done
		if [[ -z $found ]]; then
			term_close "'$wp' is not a worktree of this repository" "$RE"
			return
		fi
		if [[ $wp == "$CUR" ]]; then
			term_close "the main worktree cannot be removed here" "$RE"
			return
		fi
		run_shown git -C "$CUR" worktree remove -- "$wp"
		if ((RC == 0)); then term_close "worktree removed" "$GR"; else term_close "could not remove — dirty or locked worktrees need a shell" "$RE"; fi
		;;
	[pP]*)
		confirm_yes "  Prune stale worktree registrations? [y/N] " || {
			term_close "not pruned"
			return
		}
		run_shown git -C "$CUR" worktree prune
		if ((RC == 0)); then term_close "pruned" "$GR"; else term_close "prune failed — see output above" "$RE"; fi
		;;
	*)
		term_close "cancelled"
		;;
	esac
}

do_submodule_update() { # m on 01 : update all submodules of the picked repo (tier1)
	need_git || return
	action_busy && return
	gt_cur || return
	gt_ensure_detail
	if ((${#SUB_PATH[@]} == 0)); then
		toast "${R_NAME[$CURI]} has no submodules" "$MU"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Submodules — ${R_NAME[$CURI]}"
	printf '  Update %s submodule(s)? (--init, non-recursive)\n\n' "${#SUB_PATH[@]}"
	confirm_yes "  Update submodules? [y/N] " || {
		term_close "not updated"
		return
	}
	run_shown git -C "$CUR" submodule update --init
	if ((RC == 0)); then term_close "submodules updated" "$GR"; else term_close "submodule update failed — see output above" "$RE"; fi
}

do_clean() { # c on 01/02 : preview, then delete untracked files (never -x)
	need_git || return
	action_busy && return
	gt_cur || return
	gt_op_block "$CURI"
	if [[ -n $PB ]]; then
		toast "not cleaned — $PB" "$YE"
		return
	fi
	local out="" a=""
	out=$(git -C "$CUR" clean -nd 2>/dev/null)
	if [[ -z $out ]]; then
		toast "nothing untracked to clean" "$MU"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Clean untracked — ${R_NAME[$CURI]}"
	printf '%s\n\n' "$out"
	ask a "  Type clean to delete these untracked files: "
	if [[ $a != clean ]]; then
		term_close "not cleaned"
		return
	fi
	run_shown git -C "$CUR" clean -fd
	if ((RC == 0)); then term_close "untracked files removed" "$GR"; else term_close "clean failed — see output above" "$RE"; fi
}

do_housekeeping() { # K on 01 : gc / count-objects / reflog-expire menu
	need_git || return
	action_busy && return
	gt_cur || return
	local a="" a2=""
	ACT_PATHS=("$CUR")
	term_open "Housekeeping — ${R_NAME[$CURI]}"
	printf '  (g)c --auto, (c)ount objects, or (e)xpire all reflogs.\n\n'
	ask a "  Choice: "
	case $a in
	[gG]*)
		confirm_yes "  Run git gc --auto? [y/N] " || {
			term_close "not run"
			return
		}
		run_shown git -C "$CUR" gc --auto
		if ((RC == 0)); then term_close "gc done" "$GR"; else term_close "gc failed — see output above" "$RE"; fi
		;;
	[cC]*)
		run_read git -C "$CUR" count-objects -v
		if ((RC == 0)); then term_close "counted" "$GR"; else term_close "count failed" "$RE"; fi
		;;
	[eE]*)
		printf '  %sDiscards every reflog entry: recovery of lost commits gets much harder.%s\n\n' "$YE" "$R"
		ask a2 "  Type expire to discard all reflogs: "
		if [[ $a2 != expire ]]; then
			term_close "not expired"
			return
		fi
		run_shown git -C "$CUR" reflog expire --expire=now --all
		if ((RC == 0)); then term_close "reflogs expired" "$GR"; else term_close "expire failed — see output above" "$RE"; fi
		;;
	*)
		term_close "cancelled"
		;;
	esac
}

do_stash_new() { # i on 04 : stash current changes (message + untracked choice)
	need_git || return
	action_busy && return
	gt_cur || return
	gt_bare_stop && return
	if ((R_CON[CURI])) || [[ -n ${R_OP[$CURI]} ]]; then
		toast "finish the ${R_OP[CURI]:-conflict resolution} first" "$YE"
		return
	fi
	local msg="" inc=0
	ACT_PATHS=("$CUR")
	term_open "New stash — ${R_NAME[$CURI]}"
	ask msg "  Stash message (Enter = git default): "
	if confirm_yes "  Include untracked files? [y/N] "; then inc=1; fi
	confirm_yes "  Stash current changes? [y/N] " || {
		term_close "not stashed"
		return
	}
	if [[ -n $msg && $inc == 1 ]]; then
		run_shown git -C "$CUR" stash push -m "$msg" --include-untracked
	elif [[ -n $msg ]]; then
		run_shown git -C "$CUR" stash push -m "$msg"
	elif [[ $inc == 1 ]]; then
		run_shown git -C "$CUR" stash push --include-untracked
	else
		run_shown git -C "$CUR" stash push
	fi
	if ((RC == 0)); then term_close "stashed" "$GR"; else term_close "stash failed (no local changes?) — see output above" "$RE"; fi
}

do_switch() { # w : check out another local branch, or track a remote one
	need_git || return
	action_busy && return
	((SHEET == 2)) || {
		not_here w "switch works on 03 BRANCHES"
		return
	}
	gt_cur || return
	sel_gi || return
	gt_bare_stop && return
	local b=${B_NAME[$GI]} which=""
	if [[ -n ${R_OP[$CURI]} ]] || ((R_CON[CURI])); then
		toast "finish the ${R_OP[$CURI]:-conflict resolution} first" "$YE"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Switch branch — ${R_NAME[$CURI]}"
	ask which "  (l)ocal or (r)emote branch? Enter = local: "
	case $which in
	[rR]*)
		gt_switch_remote
		return
		;;
	esac
	if [[ ${B_HEAD[$GI]} == "*" ]]; then
		term_close "$b is already checked out" "$MU"
		return
	fi
	((R_STG[CURI] + R_UNS[CURI] > 0)) &&
		printf '  %sUncommitted changes come along; git stops if they would be overwritten.%s\n\n' "$YE" "$R"
	run_shown git -C "$CUR" checkout "$b" --
	if ((RC == 0)); then term_close "on $b" "$GR"; else term_close "could not switch to $b" "$RE"; fi
}

do_prune() { # c on 03 : delete local branches whose upstream is gone
	need_git || return
	action_busy && return
	local i a
	local -a gone=() failed=()
	for ((i = 0; i < ${#B_NAME[@]}; i++)); do
		[[ ${B_TRACK[$i]} == "[gone]" && ${B_HEAD[$i]} != "*" ]] && gone+=("${B_NAME[$i]}")
	done
	if ((${#gone[@]} == 0)); then
		toast "no branches with a gone upstream (F fetches first)" "$MU"
		return
	fi
	ACT_PATHS=("$CUR")
	term_open "Prune gone branches — ${CUR##*/}"
	printf '  Their upstream was deleted on the remote:\n\n'
	for a in "${gone[@]}"; do printf '    %s\n' "$a"; done
	printf '\n'
	confirm_yes "  Delete these ${#gone[@]} branch(es) (merged ones only)? [y/N] " || {
		term_close "nothing pruned"
		return
	}
	for a in "${gone[@]}"; do
		run_shown git -C "$CUR" branch -d -- "$a" || failed+=("$a")
	done
	if ((${#failed[@]})); then
		printf '\n  %sNot merged, kept: %s%s\n' "$YE" "${failed[*]}" "$R"
		ask a "  Type force to delete them anyway: "
		if [[ $a == force ]]; then
			for a in "${failed[@]}"; do run_shown git -C "$CUR" branch -D -- "$a"; done
			failed=()
		fi
	fi
	if ((${#failed[@]})); then
		term_close "pruned $((${#gone[@]} - ${#failed[@]})), kept ${#failed[@]} unmerged" "$YE"
	else
		term_close "pruned ${#gone[@]} branch(es)" "$GR"
	fi
}

gt_abs() { # var path : ~ expanded, Windows backslashes converted, made absolute
	local _p=$2
	[[ $_p == "~" ]] && _p=$HOME
	[[ $_p == "~/"* ]] && _p="$HOME/${_p#\~/}"
	if gt_win && [[ $_p == *\\* ]] && command -v cygpath >/dev/null 2>&1; then
		_p=$(cygpath -u "$_p")
	fi
	[[ $_p == /* || $_p == [A-Za-z]:[\\/]* ]] || _p="$PWD/$_p"
	[[ $_p == / ]] || _p=${_p%/}
	printf -v "$1" '%s' "$_p"
}

gt_under() { # dir root : 0 when dir is root or inside it (any spelling of root)
	local d=$1
	while [[ -n $d ]]; do
		[[ $d -ef $2 ]] && return 0
		[[ $d == */* ]] || return 1
		d=${d%/*}
	done
	return 1
}

gt_is_url() { # text -> 0 when it looks like something git can clone
	case $1 in
	[A-Za-z]:[\\/]*) return 1 ;; # C:\ or C:/ is a Windows path
	*://* | git@*:* | *@*:*) return 0 ;;
	esac
	return 1
}

gt_roots_header() { # make roots.conf with its schema comment when missing
	[[ -e $ROOTS_FILE ]] && return 0
	gate "create $ROOTS_FILE" || return 1
	printf '%s\n' "# Repos — folders searched for git repositories, one per line:" \
		"#   path|depth     (depth = folder levels searched, default ${DEF_DEPTH})" \
		"# ~ means your home folder. Lines starting with # are ignored." >"$ROOTS_FILE"
}

gt_add_root() { # path depth : append to roots.conf (0 when added)
	local i
	gt_roots_load
	# The opened-in folder (ROOT_PATH[0] when ROOT_HERE) is not saved, so it
	# may still be added to roots.conf for later sessions.
	for ((i = ROOT_HERE; i < ${#ROOT_PATH[@]}; i++)); do
		if [[ ${ROOT_PATH[$i]} == "$1" || ${ROOT_PATH[$i]} -ef $1 ]]; then
			printf '  %s%s is already listed.%s\n' "$YE" "$1" "$R"
			return 1
		fi
	done
	gate "add $1 to $ROOTS_FILE" || return 1
	gt_roots_header || return 1
	printf '%s|%s\n' "$1" "$2" >>"$ROOTS_FILE" || return 1
	printf '  %s✔ added to %s%s\n' "$GR" "$ROOTS_FILE" "$R"
}

add_live() { # form hook of do_add: what a URL needs, or a folder
	local i url=1
	gt_is_url "${v//[\"\']/}" && url=0
	form_off folder "$url"
	form_off name "$url"
	form_off d $((1 - url))
	form_off dep "$url"
	form_off cbr "$url"
	form_off csingle "$url"
	form_off crec "$url"
	FORM_NOTES=()
	((url == 0 && ${#ROOT_PATH[@]} > 1)) || return 0
	form_note "scanned folders:"
	for ((i = 0; i < ${#ROOT_PATH[@]}; i++)); do form_note "${ROOT_PATH[$i]}"; done
}

add_check() { # form check of do_add -> v, and folder + name for a URL
	v=${v#[\"\']}
	v=${v%[\"\']}
	[[ -n $v ]] || {
		form_bad v "a folder or a URL"
		return 1
	}
	if ! gt_is_url "$v"; then
		gt_abs v "$v"
		[[ -d $v ]] || {
			form_bad v "$v is not a folder"
			return 1
		}
		[[ $d =~ ^[0-9]{1,2}$ ]] || {
			form_bad d "a number"
			return 1
		}
		return 0
	fi
	[[ -n $folder ]] || {
		form_bad folder "which folder?"
		return 1
	}
	gt_abs folder "$folder"
	if [[ -z $name ]]; then
		name=${v%/}
		name=${name##*/}
		name=${name##*:}
		name=${name%.git}
	fi
	[[ -n $name && $name != */* && $name != .* ]] || {
		form_bad name "a plain folder name"
		return 1
	}
	[[ ! -e ${folder%/}/$name ]] || {
		form_bad name "${folder%/}/$name already exists"
		return 1
	}
	[[ -z $dep || $dep =~ ^[0-9]+$ ]] || {
		form_bad dep "blank or a number"
		return 1
	}
	[[ $dep != 0 ]] || {
		form_bad dep "depth must be at least 1"
		return 1
	}
	if [[ -n $cbr ]]; then
		git check-ref-format "refs/heads/$cbr" 2>/dev/null || {
			form_bad cbr "not a valid branch name"
			return 1
		}
	fi
}

init_check() { # form check of do_add's new-repository mode -> ip absolute
	[[ -n $ip ]] || {
		form_bad ip "a folder path"
		return 1
	}
	case $ip in
	-*)
		form_bad ip "must not start with -"
		return 1
		;;
	esac
	gt_abs ip "$ip"
	[[ ! -e $ip/.git ]] || {
		form_bad ip "$ip is already a git repository"
		return 1
	}
	return 0
}

do_add() { # i on 01, 02, 06 : add a folder to scan, or clone a URL into one
	need_git || return
	action_busy && return
	local v d dest name folder a i dep="" cbr="" csingle=n crec=n ip=""
	local -a cargs=()
	RET_MODE=all
	term_open "Add a folder or clone a repository"
	gt_roots_load
	ask a "  (a)dd a folder, (c)lone a URL, or (n)ew repository? Enter = add: "
	case $a in
	[nN]*)
		form_new
		form_add ip "repository path" text "" "created with git init (a new folder, or your own)"
		form_run "Create repository" init_check || {
			RET_MODE=none
			term_close "cancelled"
			return
		}
		run_shown git init -- "$ip"
		if ((RC != 0)); then
			term_close "could not init $ip" "$RE"
			return
		fi
		local parent=${ip%/*} inside=0 j
		[[ $parent == "$ip" ]] && parent=.
		gt_roots_load
		for ((j = 0; j < ${#ROOT_PATH[@]}; j++)); do
			gt_under "$parent" "${ROOT_PATH[$j]}" && inside=1
		done
		if ((! inside)); then
			ask a "  Add $parent to the scanned folders? [Y/n] "
			[[ $a == [nN]* ]] || gt_add_root "$parent" "$DEF_DEPTH"
		fi
		term_close "repository created at ${ip##*/}" "$GR"
		return
		;;
	esac
	form_new
	form_add v "folder or URL" text "" "a folder is searched for repositories; a URL is cloned"
	form_add folder "clone into" text "${ROOT_PATH[0]:-$HOME/src}"
	form_add name "folder name" text "" "empty = the repository's name"
	form_add d "search depth" text "$DEF_DEPTH" "how many levels of folders to look through"
	form_add dep "clone depth" text "" "blank = full clone"
	form_add cbr "clone branch" text "" "blank = the remote's default"
	form_add csingle "single branch only" yn n "only the cloned branch is fetched"
	form_add crec "clone submodules" yn n "also clone submodules (recursive)"
	form_run Add add_check add_live || {
		RET_MODE=none
		term_close "cancelled"
		return
	}
	if gt_is_url "$v"; then
		gt_mask "$v"
		dest="${folder%/}/$name"
		[[ -n $GATE ]] || mkdir -p -- "$folder" 2>/dev/null
		printf '\n'
		cargs=(clone)
		[[ $csingle == y ]] && cargs+=(--single-branch)
		[[ -n $cbr ]] && cargs+=(--branch "$cbr")
		[[ -n $dep ]] && cargs+=("--depth=$dep")
		[[ $crec == y ]] && cargs+=(--recurse-submodules)
		cargs+=(-- "$v" "$dest")
		if ! run_shown git "${cargs[@]}"; then
			term_close "clone failed — $MURL" "$RE"
			return
		fi
		local inside=0
		gt_roots_load
		for ((i = 0; i < ${#ROOT_PATH[@]}; i++)); do
			gt_under "$folder" "${ROOT_PATH[$i]}" && inside=1
		done
		if ((! inside)); then
			ask a "  Add ${folder%/} to the scanned folders? [Y/n] "
			[[ $a == [nN]* ]] || gt_add_root "${folder%/}" "$DEF_DEPTH"
		fi
		term_close "cloned $name" "$GR"
		return
	fi
	if gt_add_root "$v" "$d"; then
		term_close "added ${v##*/}" "$GR"
	else
		RET_MODE=none
		term_close "not added" "$YE"
	fi
}

do_roots() { # E : roots.conf in the editor
	action_busy && return
	gt_roots_header
	RET_MODE=all
	term_open "Edit — roots.conf"
	edit_file "$ROOTS_FILE"
	term_close "roots.conf saved"
}

do_sort() { # S : state -> name -> recent
	case $SORT in
	state) SORT=name ;;
	name) SORT=recent ;;
	*) SORT=state ;;
	esac
	gt_derive
	SORT_C[SHEET]=0 # instead of a column sort (=)
	build_list
	case $SORT in
	state) toast "sorted: needs attention first" "$MU" ;;
	name) toast "sorted by name" "$MU" ;;
	*) toast "sorted by last commit" "$MU" ;;
	esac
}

activate() { # Enter / o / a second click
	if [[ $GITOK != ok ]]; then
		start_scan
		return
	fi
	if ! sel_gi; then
		if ((SHEET == 0)); then do_add; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0)
		case ${R_ST[$GI]} in
		unsafe) do_trust "$GI" ;;
		ok) action_busy || do_shell "$GI" ;;
		pending) toast "still reading ${R_NAME[$GI]}…" "$MU" ;;
		*) toast "${R_NAME[$GI]}: ${R_ERR[$GI]:-not readable}" "$YE" ;;
		esac
		;;
	*) do_view ;;
	esac
}

gt_need_detail() { # sheets 02-08 show the picked repo: read it when needed
	# An action screen stops the running job: what it was reading will not come.
	if [[ $XSTATE == pending && $JOB != insp || $ZSTATE == pending && $JOB != size || $PSTATE == pending && $JOB != pr ]]; then
		[[ $XSTATE == pending && $JOB != insp ]] && XSTATE=""
		[[ $ZSTATE == pending && $JOB != size ]] && ZSTATE=""
		[[ $PSTATE == pending && $JOB != pr ]] && PSTATE=""
		build_list
	fi
	((SHEET > 0)) || return 0
	[[ -n $CUR ]] || return 0
	case $SHEET in
	7)
		[[ $XCUR == "$CUR" && -n $XSTATE ]] && return 0
		bg_busy && return 0
		gt_cur || return 0
		start_report
		;;
	5)
		[[ $HCUR == "$CUR" && -n $HSTATE ]] && return 0
		if bg_busy && [[ $JOB != hist ]]; then return 0; fi
		gt_cur || return 0
		start_history
		;;
	6)
		[[ $REMCUR == "$CUR" && -n $REMSTATE ]] && return 0
		if bg_busy && [[ $JOB != remt ]]; then return 0; fi
		gt_cur || return 0
		start_remotes
		;;
	*)
		[[ $DCUR == "$CUR" && -n $DSTATE ]] && return 0
		if bg_busy && [[ $JOB != detail ]]; then return 0; fi
		gt_cur || return 0
		start_detail
		;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	# The repo selected on 01 is the one sheets 02-04 show.
	if ((SHEET == 0)) && sel_gi; then
		CUR=${R_PATH[$GI]}
		CURI=$GI
	fi
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	if ((rc == 2)); then
		case "$EV" in
		KEY:F)
			case $SHEET in
			6) do_remote_fetch ;;
			*) do_fetch ;;
			esac
			;;
		KEY:P) do_pull ;;
		KEY:t) do_toggle ;;
		KEY:w) do_switch ;;
		KEY:d) do_remove ;;
		KEY:v) do_view ;;
		KEY:L) do_log ;;
		KEY:e)
			case $SHEET in
			6) do_remote_seturl ;;
			*) do_edit ;;
			esac
			;;
		KEY:S) do_sort ;;
		KEY:C)
			case $SHEET in
			1) do_commit ;;
			*) not_here C "commit works on 02 CHANGES" ;;
			esac
			;;
		KEY:A)
			case $SHEET in
			0 | 2) do_amend ;;
			*) not_here A "amend works on 01 REPOS / 03 BRANCHES" ;;
			esac
			;;
		KEY:D)
			case $SHEET in
			2) gt_remote_branch_delete ;;
			4) gt_remote_tag_delete ;;
			*) not_here D "delete remote ref works on 03 BRANCHES / 05 TAGS" ;;
			esac
			;;
		KEY:H)
			case $SHEET in
			1) do_file_history ;;
			*) not_here H "file history works on 02 CHANGES" ;;
			esac
			;;
		KEY:B)
			case $SHEET in
			1) do_blame ;;
			*) not_here B "blame works on 02 CHANGES" ;;
			esac
			;;
		KEY:f)
			case $SHEET in
			5) do_pickaxe ;;
			*) not_here f "search history works on 06 HISTORY" ;;
			esac
			;;
		KEY:M)
			case $SHEET in
			2) do_merge ;;
			*) not_here M "merge works on 03 BRANCHES" ;;
			esac
			;;
		KEY:R)
			case $SHEET in
			2) do_rebase ;;
			*) not_here R "rebase works on 03 BRANCHES" ;;
			esac
			;;
		KEY:n)
			case $SHEET in
			2) do_branch_rename ;;
			6) do_remote_rename ;;
			*) not_here n "rename works on 03 BRANCHES, 07 REMOTES" ;;
			esac
			;;
		KEY:y)
			case $SHEET in
			5) do_cherry_pick ;;
			*) not_here y "cherry-pick works on 06 HISTORY" ;;
			esac
			;;
		KEY:Y)
			case $SHEET in
			5) do_revert ;;
			*) not_here Y "revert works on 06 HISTORY" ;;
			esac
			;;
		KEY:X)
			case $SHEET in
			0 | 2 | 5) do_abort ;;
			*) not_here X "abort works on 01 REPOS, 03 BRANCHES, 06 HISTORY" ;;
			esac
			;;
		KEY:W)
			case $SHEET in
			0) do_worktree_menu ;;
			*) not_here W "worktrees work on 01 REPOS" ;;
			esac
			;;
		KEY:m)
			case $SHEET in
			0) do_submodule_update ;;
			*) not_here m "submodule update works on 01 REPOS" ;;
			esac
			;;
		KEY:c)
			case $SHEET in
			0 | 1) do_clean ;;
			2) do_prune ;;
			*) not_here c "clean works on 01 REPOS, 02 CHANGES; prune gone on 03 BRANCHES" ;;
			esac
			;;
		KEY:K)
			case $SHEET in
			0) do_housekeeping ;;
			*) not_here K "housekeeping works on 01 REPOS" ;;
			esac
			;;
		KEY:p)
			case $SHEET in
			0 | 2) do_push ;;
			4) do_tag_push ;;
			6) do_remote_push ;;
			*) not_here p "push works on 01 REPOS, 03 BRANCHES, 05 TAGS" ;;
			esac
			;;
		KEY:T)
			case $SHEET in
			4) do_tag_push_all ;;
			*) not_here T "push all tags works on 05 TAGS" ;;
			esac
			;;
		KEY:i)
			case $SHEET in
			2) do_branch_new ;;
			3) do_stash_new ;;
			4) do_tag_new ;;
			6) do_remote_add ;;
			*) do_add ;;
			esac
			;;
		KEY:E) do_roots ;;
		"KEY: ") toggle_mark ;;
		KEY:a) mark_all ;;
		KEY:r)
			action_busy || {
				toast "" ""
				DSTATE=""
				HSTATE=""
				REMSTATE=""
				XSTATE="" ZSTATE="" PSTATE=""
				start_scan "refreshed"
			}
			;;
		esac
	fi
	gt_need_detail
	return 0
}

# --- Non-interactive table (works without lib/tui.sh) ----------------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local k
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'git: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	js_open git
	if ! command -v git >/dev/null 2>&1; then
		js_val error "git not found"
		js_close
		return 1
	fi
	gt_roots_load
	SORT=name
	if ((${#ROOT_PATH[@]})); then
		find_apply < <(gt_find_job)
		((${#R_PATH[@]})) && scan_apply < <(gt_scan_job "${R_PATH[@]}")
	fi
	js_table repositories
	for k in ${ORD[@]+"${ORD[@]}"}; do
		js_row name "${R_NAME[$k]}" path "${R_PATH[$k]}" state "${R_WORD[$k]}" sync "${R_SYNC[$k]}" branch "${R_BR[$k]}" \
			commit "${R_OID[$k]}" detached? "$((R_DET[k] ? 1 : 0))" bare? "$((R_BARE[k] ? 1 : 0))" last_commit_at# "${R_CT[$k]}" staged# "${R_STG[$k]}" \
			modified# "${R_UNS[$k]}" untracked# "${R_UNT[$k]}" conflicts# "${R_CON[$k]}" error "${R_ERR[$k]}"
	done
	js_close
}

print_plain() {
	local i k nm ch t
	printf '\n  %s %s\n' "REPOS" "$TOOLBOX_VERSION"
	if ! command -v git >/dev/null 2>&1; then
		printf '  git not found\n\n'
		return 1
	fi
	gt_roots_load
	if ((${#ROOT_PATH[@]} == 0)); then
		printf '  No folders to scan. Add one per line to %s\n' "$ROOTS_FILE"
		printf '  ("path|depth", e.g. ~/src|3), or press i in the interactive UI.\n\n'
		return 0
	fi
	SORT=name
	find_apply < <(gt_find_job)
	((${#R_PATH[@]})) && scan_apply < <(gt_scan_job "${R_PATH[@]}")
	printf '  %s repositories under %s folder(s)\n' "${#R_PATH[@]}" "${#ROOT_PATH[@]}"
	((ROOT_HERE)) && printf '  opened in: %s (not saved; GIT_TOOL_HERE=0 turns it off)\n' "${ROOT_PATH[0]}"
	for nm in ${MISSING_ROOTS[@]+"${MISSING_ROOTS[@]}"}; do printf '  missing folder: %s\n' "$nm"; done
	printf '\n  %-32s %-10s %-7s %-20s %-5s %-14s\n' NAME STATE SYNC BRANCH LAST CHANGES
	for k in ${ORD[@]+"${ORD[@]}"}; do
		nm=${R_NAME[$k]}
		((${#nm} > 32)) && nm="~${nm:$((${#nm} - 31))}"
		t=${R_BR[$k]:--}
		((R_DET[k])) && t="(${R_OID[$k]})"
		((${#t} > 20)) && t="${t:0:19}~"
		ch="-"
		if [[ ${R_ST[$k]} == ok ]] && ((R_BARE[k] == 0)); then
			ch="${R_STG[$k]}s ${R_UNS[$k]}m ${R_UNT[$k]}n"
			((R_CON[k])) && ch+=" ${R_CON[$k]}c"
		fi
		gt_age "${R_CT[$k]}"
		printf '  %-32s %-10s %-7s %-20s %-5s %-14s\n' "$nm" "${R_WORD[$k]}" "${R_SYNC[$k]:--}" "$t" "$AGE" "$ch"
		[[ -n ${R_ERR[$k]} ]] && printf '  %-32s %s\n' "" "${R_ERR[$k]}"
	done
	printf '\n  %s\n' "A ? after ahead/behind: the last fetch is over a month old (or there was none)."
	printf '  %s\n\n' "Run ./cli.sh git in a terminal for the interactive UI."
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
		printf 'git: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'git: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'git: ./cli.sh git --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="REPOS"
	TUI_DWG="GIT-015"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	gt_roots_load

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
		printf 'git: nothing to check here (no --check)\n' >&2
		exit 3
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		printf 'git: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
