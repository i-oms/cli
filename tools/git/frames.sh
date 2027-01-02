# frames.sh — the git tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: discovery
# through find_apply, probes through scan_apply and the picked repo's
# detail through detail_apply, exactly as the jobs emit them (gt_derive
# then classifies and orders for real). Nothing here runs git, reads a
# repository or writes a file. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="REPOS"
	TUI_DWG="GIT-015"
	SUDO=""
	return 0
}

fr_git_seed() {
	# find_apply copies every R_* array wholesale; expanding an empty one is
	# fatal under the harness's set -u on bash 3.2. One dummy row, which
	# find_apply truncates away, keeps it dormant.
	local v
	for v in R_PATH R_NAME R_ST R_BR R_DET R_OID R_UP R_AH R_BH R_GONE R_STG R_UNS \
		R_UNT R_CON R_STASH R_OP R_CT R_AU R_SUB R_URL R_NREM R_DEF R_NBR \
		R_NGONE R_ERR R_FETCH R_BARE; do
		eval "$v=(x)"
	done
}

fr_git_reset() {
	R_PATH=() R_NAME=() R_ST=() R_BR=() R_DET=() R_OID=() R_UP=() R_AH=() R_BH=()
	R_GONE=() R_STG=() R_UNS=() R_UNT=() R_CON=() R_STASH=() R_OP=() R_CT=()
	R_AU=() R_SUB=() R_URL=() R_NREM=() R_DEF=() R_NBR=() R_NGONE=() R_ERR=() R_FETCH=() R_BARE=()
	R_CODE=() R_WORD=() R_SYNC=()
	ORD=()
	C_XY=() C_PATH=() C_ORIG=() C_KIND=() C_ADD=() C_DEL=()
	B_NAME=() B_OID=() B_CT=() B_UP=() B_TRACK=() B_AU=() B_SUB=() B_HEAD=() B_MERGED=()
	S_REF=() S_CT=() S_MSG=()
	T_NAME=() T_OID=() T_PEEL=() T_TYPE=() T_CT=() T_AU=() T_SUB=() T_HEAD=()
	W_PATH=() W_OID=() W_BR=() W_FLAGS=()
	SUB_ST=() SUB_OID=() SUB_PATH=()
	H_OID=() H_CT=() H_AU=() H_SUB=() H_DEC=() H_PAR=()
	RMT_NAME=() RMT_URL=() RMT_PUSH=() RMT_SPEC=() RMT_NBR=()
	CUR="" CURI=-1 DCUR="" DSTATE="" D_GITKB=""
	HCUR="" HSTATE="" REMCUR="" REMSTATE=""
	XCUR="" XSTATE="" XROWS="" ZCUR="" ZSTATE="" ZROWS="" PCUR="" PSTATE="" PROWS=""
	Q_GRP=() Q_NAME=() Q_ST=() Q_CODE=() Q_SIZE=() Q_VAL=() Q_NOTE=() Q_ACT=()
	D_WEEKS="" D_WKSUM=0 D_WKLAST=0
	ROOT_PATH=(/home/dev/projects)
	ROOT_HERE=1
	MISSING_ROOTS=()
	GITOK=ok
	NOW=1797163200
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	DEF_DEPTH=3
	return 0
}

# Discovery (D lines) plus one probe per repo (R lines) and the fetch
# buckets (A lines): a dirty shop-api ahead 2 (the picked repo), a clean
# toolbox clone, a behind one, a detached experiment, a diverged fork, a
# local-only notes repo with 250 untracked files, a broken clone, an
# unsafe-owner repo, a not-yet-probed long-named one, a merge conflict, a
# gone upstream and a no-upstream branch.
fr_git_linux() {
	fr_git_reset
	fr_git_seed
	find_apply <<'EOF'
D|/home/dev/projects/shop-api|shop-api
D|/home/dev/projects/cli-toolbox|cli-toolbox
D|/home/dev/projects/old-website|old-website
D|/home/dev/projects/experiment|experiment
D|/home/dev/projects/fork-me|fork-me
D|/home/dev/projects/local-notes|local-notes
D|/home/dev/projects/broken-clone|broken-clone
D|/home/dev/projects/unsafe-repo|unsafe-repo
D|/home/dev/very-long-repository-name-that-must-clip-in-the-row|very-long-repository-name-that-must-clip-in-the-row
D|/home/dev/projects/merge-conflict|merge-conflict
D|/home/dev/projects/gone-upstream|gone-upstream
D|/home/dev/projects/no-upstream|no-upstream
D|/srv/git/app.git|app.git
EOF
	scan_apply <<'EOF'
T|1797163200
A|/home/dev/projects/shop-api|1h
A|/home/dev/projects/cli-toolbox|1d
A|/home/dev/projects/old-website|old
A|/home/dev/projects/fork-me|never
A|/home/dev/projects/merge-conflict|7d
R|/home/dev/projects/shop-api|ok|main|0|abc1234|origin/main|2|0|0|3|5|12|0|2||1797162000|Dev|feat: checkout flow|https://github.com/acme/shop-api.git|1|main|6|1|
R|/home/dev/projects/cli-toolbox|ok|main|0|def9999|origin/main|0|0|0|0|0|0|0|0||1797160000|Dev|release 1.2.6|https://github.com/acme/cli-toolbox.git|1|main|4|0|
R|/home/dev/projects/old-website|ok|main|0|aaa1111|origin/main|0|4|0|0|0|0|0|0||1796000000|Dev|redesign landing page|https://github.com/acme/old-website.git|1|main|3|0|
R|/home/dev/projects/experiment|ok||1|def5678|||0|0|0|0|1|0|0||1797100000|Dev|spike: try rss|https://github.com/acme/experiment.git|1|main|2|0|
R|/home/dev/projects/fork-me|ok|feature-x|0|bbb2222|origin/feature-x|2|3|0|0|0|0|0|1||1796900000|Dev|upstream work|https://github.com/me/fork-me.git|2|main|5|0|
R|/home/dev/projects/local-notes|ok|main|0|ccc3333|||0|0|0|0|250|0|0||1797150000|Dev|journal|secret|0|main|1|0|
R|/home/dev/projects/broken-clone|error||||||||||||||||||||||fatal: not a git repository (or any of the parent directories): .git
R|/home/dev/projects/unsafe-repo|unsafe||||||||||||||||||||||
R|/home/dev/projects/merge-conflict|ok|main|0|ddd4444|origin/main|0|1|0|1|2|3|2|0|merge|1797158000|Dev|merge feature into main|https://github.com/acme/merge-conflict.git|1|main|4|0|
R|/home/dev/projects/gone-upstream|ok|feature-x|0|eee5555|origin/feature-x|0|0|1|0|0|0|0|0||1796800000|Dev|old feature work|https://github.com/acme/gone-upstream.git|1|main|3|2|
R|/home/dev/projects/no-upstream|ok|scratch|0|fff6666||0|0|0|0|0|0|0|0||1797140000|Dev|scratch branch|https://github.com/acme/no-upstream.git|1|main|2|0|
R|/srv/git/app.git|ok|main|0|abc1234||0|0|0|0|0|0|0|0||1797162000|Dev|feat: checkout flow||0|main|6|0||1
EOF

	CUR=/home/dev/projects/shop-api
	gt_find_idx "$CUR" && CURI=$FI
	DCUR="$CUR"
	DSTATE=ok
	D_GITKB=214848
	detail_apply <<'EOF'
C|.M|src/api/orders.ts||1
C|M.|src/api/cart.ts||1
C|A.|src/api/checkout.ts||1
C|.D|src/old/legacy.ts||1
C|MM|src/api/pricing.ts||1
C|R.|src/api/new-name.ts|src/api/old-name.ts|2
C|??|notes/todo.md||?
C|UU|src/api/conflict.ts||u
C|MM|src/api/binary.dat||1
N|w|12|3|src/api/orders.ts
N|i|40|2|src/api/cart.ts
N|w|-|-|src/api/binary.dat
B|main|abc1234|1797162000|origin/main|[ahead 2]|Dev|feat: checkout flow|*
B|feature/checkout|def2345|1797150000|origin/feature/checkout||Dev|wip checkout|
B|old-experiment|9999999|1790000000|origin/old-experiment|[gone]|Dev|try thing|
B|merged-fix|1111111|1789000000|origin/merged-fix||Dev|fix the thing|
M|merged-fix
B|local-only|2222222|1797100000|||Dev|scratch work|
B|hotfix/v1.2-behind|3333333|1797000000|origin/hotfix|[behind 3]|Dev|backport fix|
S|stash@{0}|1797155000|WIP on main: abc1234 feat: checkout flow
S|stash@{1}|1796000000|On feature/checkout: pricing tweak
T|v1.2.0|aaa1111|abc1234|tag|1797162000|Dev|release 1.2.0|1
T|v1.1.0|def2345||commit|1796000000|Dev|release 1.1.0|0
T|v0.9.0|9999999|8888888|tag|1789000000|Dev|old release|0
W|/home/dev/projects/shop-api|abc1234|main|
W|/home/dev/projects/shop-api-wt|def2345|feature/checkout|locked
SUB| |abc1234|libs/api-client
SUB|-|9999999|libs/unused
K|214848
G|0 0 3 5 2 0 0 1 8 13 2 4 0 0 0 1 2 6 7 3 9 12 4 6|88|6
EOF
	HCUR="$CUR"
	HSTATE=ok
	hist_apply <<'EOF'
H|abc1234|1797162000|Dev|feat: checkout flow|HEAD -> main, origin/main, tag: v1.2.0|9990000
H|def2345|1797150000|Dev|wip checkout: refactor the entire cart pricing pipeline for the new tax rules and the spring promotion engine|origin/feature/checkout|abc1234
H|1111111|1789000000|Dev A. Uthor With A Very Long Name Indeed|fix the thing||1111111 2222222
EOF
	REMCUR="$CUR"
	REMSTATE=ok
	remt_apply <<'EOF'
RMT|origin|https://github.com/acme/shop-api.git|https://github.com/acme/shop-api.git|+refs/heads/*:refs/remotes/origin/*|6
RMT|upstream|https://***@github.com/acme/shop-api.git|https://***@github.com/acme/shop-api.git|+refs/heads/*:refs/remotes/upstream/*|3
EOF
	XCUR="$CUR"
	XSTATE=ok
	rep_apply insp <<'EOF'
Q|signing|commit signing|on|g||ssh|Every commit made here is signed (commit.gpgsign).|
Q|signing|tag signing|off|d|||tag.gpgsign is not on: a tag is signed only with git tag -s.|
Q|signing|signing key|missing|r||~/.ssh/id_sign.pub|user.signingkey names a file that is not there: signing fails.|
Q|signing|signed commits|unsigned|y|12|12 of the last 200 on origin/main have no signature|Newest without: 9999999 try thing. Looks for a signature, does not verify it.|
Q|server side|repository|normal|d||/home/dev/projects/shop-api/.git|With a working tree.|
Q|server side|hook pre-commit|runs|g||/home/dev/projects/shop-api/.git/hooks/pre-commit||
Q|server side|hook pre-push|skipped|y||/home/dev/projects/shop-api/.git/hooks/pre-push|Not executable: git ignores this hook. chmod +x turns it on.|
Q|server side|ssh command|set|d||ssh -i ~/.ssh/deploy_shop -o IdentitiesOnly=yes|core.sshCommand: what git connects with.|
Q|server side|deploy key|too open|y||~/.ssh/deploy_shop|Others may read this key, so ssh refuses it: chmod 600.|
Q|safe.directory|/home/dev/a-very-long-folder-name/that/does-not-fit/in-the-list|trusted|d||global config|Git reads this repository whoever owns it (git config --global).|
Q|safe.directory|*|all|y||global config|Git reads every repository whoever owns it (git config --global).|
EOF
	return 0
}

frames_states() {
	printf '%s\n' repos changes branches stashes tags hist histempty remotes report reportall reportbusy search noresults help \
		settings pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' repbehind repdetached repdiverged replocal repgone \
		repconflict reperror repunsafe reppending repuntracked repbare reportempty reportfail rptfile rptpr chnew \
		chconflict chrename chbinary chstaged brgone brmerged brlocal \
		brbehind stashold tagold tagempty missroot nogit end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. repos carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' repos help
}

fr_git_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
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
	fr_git_linux

	case $st in
	repos | repbehind | repdetached | repdiverged | replocal | repgone | \
		repconflict | reperror | repunsafe | reppending | repuntracked | repbare) SHEET=0 ;;
	changes | chnew | chconflict | chrename | chbinary | chstaged) SHEET=1 ;;
	branches | brgone | brmerged | brlocal | brbehind) SHEET=2 ;;
	stashes | stashold) SHEET=3 ;;
	tags | tagold) SHEET=4 ;;
	tagempty)
		SHEET=4
		T_NAME=() T_OID=() T_PEEL=() T_TYPE=() T_CT=() T_AU=() T_SUB=() T_HEAD=()
		;;
	hist) SHEET=5 ;;
	histempty)
		SHEET=5
		H_OID=() H_CT=() H_AU=() H_SUB=() H_DEC=() H_PAR=()
		;;
	remotes) SHEET=6 ;;
	report) SHEET=7 ;;
	reportbusy)
		SHEET=7
		ZCUR=$CUR ZSTATE=pending
		BG_PID=$$
		JOB=size
		BUSY_MSG="measuring shop-api…"
		;;
	reportempty)
		SHEET=7
		CUR="" XCUR=""
		;;
	reportfail)
		SHEET=7
		XCUR="" XSTATE=failed
		;;
	reportall | rptfile | rptpr)
		SHEET=7
		ZCUR=$CUR ZSTATE=ok PCUR=$CUR PSTATE=ok
		rep_apply size <<'EOF'
Q|size|git folder|big|y|1.2G|/home/dev/projects/shop-api/.git|More than 500 MB (GIT_TOOL_BIG_MB): every full clone downloads most of it.|size
Q|size|packs|ok|g|1.1G|3 with 48210 objects||
Q|size|LFS|no git-lfs|y|210M|files of this checkout: 14|git-lfs is not installed here: these files are small pointers, not their content.|
Q|size|assets/video/introduction-with-a-long-name-2023-final.mp4|deleted|y|480M|3 versions, the largest 210M unpacked|Not in the current commit, but every full clone still downloads it. Only rewriting the history (git filter-repo) removes it. 50 MB or more: GitHub warns about such a file, from 100 MB it refuses the push.|path
EOF
		rep_apply pr <<'EOF'
Q|pull request|#128 Checkout: split the payment step and show taxes before the address|open|g||https://github.com/acme/shop-api/pull/128|By dev. Review: review required. Merge: behind.|pr
Q|pull request|checks|failed|r|7/9|failed: lint, e2e (chromium)|Passed or skipped / all checks of the pull request.|
Q|pull request|run: CI|running|y||Checkout: split the payment step|https://github.com/acme/shop-api/actions/runs/1|
EOF
		;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="shop"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-repo"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_git_reset
		LOADED=0
		;;
	empty)
		fr_git_reset
		fr_git_seed
		find_apply <<'EOF'
EOF
		;;
	missroot)
		fr_git_reset
		fr_git_seed
		find_apply <<'EOF'
X|/home/dev/old-drive
EOF
		;;
	nogit)
		fr_git_reset
		GITOK=missing
		;;
	toast)
		TOAST="✔ fetched shop-api (2 new commits)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="probing repositories…"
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
	end) SHEET=0 ;;
	esac

	build_list

	case $st in
	repbehind) fr_git_pick 2 ;;
	repdetached) fr_git_pick 3 ;;
	repdiverged) fr_git_pick 4 ;;
	replocal) fr_git_pick 11 ;;
	repgone) fr_git_pick 10 ;;
	repconflict) fr_git_pick 9 ;;
	reperror) fr_git_pick 6 ;;
	repunsafe) fr_git_pick 7 ;;
	reppending) fr_git_pick 8 ;;
	repuntracked) fr_git_pick 5 ;;
	repbare) fr_git_pick 12 ;;
	rptfile) fr_git_pick 3 ;;
	rptpr) fr_git_pick 4 ;;
	chnew) fr_git_pick 6 ;;
	chconflict) fr_git_pick 7 ;;
	chrename) fr_git_pick 5 ;;
	chbinary) fr_git_pick 8 ;;
	chstaged) fr_git_pick 1 ;;
	brgone) fr_git_pick 2 ;;
	brmerged) fr_git_pick 3 ;;
	brlocal) fr_git_pick 4 ;;
	brbehind) fr_git_pick 5 ;;
	stashold) fr_git_pick 1 ;;
	tagold) fr_git_pick 2 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
