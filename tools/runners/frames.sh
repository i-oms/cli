# frames.sh — the runners tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# below are filled exactly as scan_apply/remote_apply would fill them (the
# U_SHORT column is even computed by rn_scope, like the scan does), and
# nothing here runs rn_scan, the GitHub API, a service command or writes a
# file. The fake paths never touch the disk. See CONTRIBUTING.md
# "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="RUNNERS"
	TUI_DWG="RUN-021"
	SUDO=""
	return 0
}

fr_runners_reset() {
	U_DIR=() U_STATE=() U_NAME=() U_URL=() U_POOL=() U_WORK=() U_ID=() U_EPH=() U_SVC=()
	U_SVST=() U_PID=() U_BUSY=() U_VER=() U_SRC=() U_WP=() U_KB=() U_WKB=() U_SHORT=()
	J_U=() J_START=() J_END=() J_RES=() J_NAME=()
	G_SCOPE=() G_ID=() G_NAME=() G_OS=() G_ST=() G_BUSY=() G_LABELS=() G_KIND=()
	SCOPES=()
	T_URLS=()
	LOADED=1
	SCAN_OK=1
	REMOTE=loaded
	SIZES_KNOWN=1
	PLAT=linux-x64
	GH_MODE=token
	LATEST_VER="2.331.0"
	LATEST_SHA="9f2c41aa07d34e88b5c01d2f6a93b8e4c5d60718293a4b5c6d7e8f90a1b2c3d4e5f"
	CACHE_KB=48234496
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	WANT_REMOTE=0
	WANT_SIZES=0
	RUNNERS_HOME=/home/dev/actions-runners
	CONF_FILE=/home/dev/.config/cli-toolbox-runners.conf
	CACHE_DIR=/home/dev/.cache/cli-toolbox/runners
	CFG_SCRIPT=config.sh
	return 0
}

# dir state name url pool work id eph svc svst pid busy ver src wp kb wkb
fr_rn_add() {
	local i=${#U_DIR[@]}
	U_DIR[i]=$1 U_STATE[i]=$2 U_NAME[i]=${3:-${1##*/}} U_URL[i]=$4 U_POOL[i]=$5
	U_WORK[i]=$6 U_ID[i]=$7 U_EPH[i]=$8 U_SVC[i]=$9 U_SVST[i]=${10} U_PID[i]=${11}
	U_BUSY[i]=${12} U_VER[i]=${13} U_SRC[i]=${14} U_WP[i]=${15} U_KB[i]=${16} U_WKB[i]=${17}
	if [[ -n $4 ]] && rn_scope "$4"; then U_SHORT[i]=$SC_SHORT; else U_SHORT[i]=""; fi
}

fr_gh_add() { # kind scope id name os st busy labels
	local i=${#G_KIND[@]}
	G_KIND[i]=$1 G_SCOPE[i]=$2 G_ID[i]=$3 G_NAME[i]=$4 G_OS[i]=$5 G_ST[i]=$6
	G_BUSY[i]=$7 G_LABELS[i]=$8
}

fr_job_add() { # runner idx start end result name
	local i=${#J_U[@]}
	J_U[i]=$1 J_START[i]=$2 J_END[i]=$3 J_RES[i]=$4 J_NAME[i]=$5
}

# One Linux host: a busy service runner, a long-named hand-started one, a
# stopped orphan registration, a failed service, an unpacked spare, a gone
# folder, a CJK-named one without sizes and an ephemeral one. GitHub knows
# most of them, plus one that lives elsewhere, an unreadable enterprise and
# an empty repository.
fr_runners_linux() {
	fr_runners_reset

	fr_rn_add /home/dev/actions-runners/ci-linux-1 running ci-linux-1 \
		https://github.com/acme/web Default _work 42 0 \
		actions.runner.acme-web.ci-linux-1.service active 4812 1 2.330.0 home "" 412000 180000
	fr_rn_add /home/dev/actions-runners/ci-linux-1-very-long-runner-name-for-clipping running \
		ci-linux-1-very-long-runner-name-for-clipping \
		https://github.com/acme/web Default _work 43 0 "" "" 5120 0 2.330.0 conf "5118" 305000 90000
	fr_rn_add /home/dev/actions-runners/ci-infra-1 stopped ci-infra-1 \
		https://github.com/acme/infra "" _work 99 0 \
		actions.runner.acme-infra.ci-infra-1.service inactive "" 0 2.329.0 home "" 268000 12000
	fr_rn_add /home/dev/actions-runners/ci-failed-web stopped ci-failed-web \
		https://github.com/acme/web Default _work 44 0 \
		actions.runner.acme-web.ci-failed-web.service failed "" 0 2.330.0 home "" 154000 4000
	fr_rn_add /home/dev/actions-runners/ci-spare new ci-spare \
		"" "" "" "" 0 "" "" "" 0 2.330.0 home "" 201000 ""
	fr_rn_add /home/dev/actions-runners/gone-folder broken "" \
		"" "" "" "" 0 "" "" "" 0 "" home "" "" ""
	fr_rn_add /home/dev/actions-runners/runner-jp stopped "runner-日本語-ビルド" \
		https://github.com/acme Default _work 45 0 "" "" "" 0 2.331.0 conf "" "" ""
	fr_rn_add /home/dev/actions-runners/ci-eph-1 stopped ci-eph-1 \
		https://github.com/acme/web Default _work 46 1 "" "" "" 0 2.330.0 home "" 88000 3000

	fr_gh_add runner https://github.com/acme/web 42 ci-linux-1 Linux online true \
		"self-hosted,Linux,X64,web,linux-x64"
	fr_gh_add runner https://github.com/acme/web 43 ci-linux-1-very-long-runner-name-for-clipping \
		Linux online false \
		"self-hosted,Linux,X64,ci,very-long-label-name-for-wrapping-in-the-detail-pane"
	fr_gh_add runner https://github.com/acme/web 44 ci-failed-web Linux offline false \
		"self-hosted,Linux,X64"
	fr_gh_add runner https://github.com/acme/web 46 ci-eph-1 Linux offline false \
		"self-hosted,Linux,X64,ephemeral"
	fr_gh_add runner https://github.com/acme 45 "runner-日本語-ビルド" Linux online false \
		"self-hosted,Linux,X64,jp"
	fr_gh_add runner https://github.com/acme/web 88 ci-elsewhere Linux online false \
		"self-hosted,Linux,X64,elsewhere"
	fr_gh_add err https://ghe.example.com/enterprises/lab "" "HTTP 401 Bad credentials" "" "" "" ""
	fr_gh_add empty https://github.com/acme/emptyrepo "" 0 "" "" "" ""

	T_URLS=(https://github.com/acme https://github.com/acme/emptyrepo \
		https://ghe.example.com/enterprises/lab)
	# scopes_build's result, written out: the harness shell runs with
	# 'set -u', where expanding its still-empty SCOPES is fatal on bash 3.2.
	SCOPES=(https://github.com/acme/web https://github.com/acme/infra \
		https://github.com/acme https://github.com/acme/emptyrepo \
		https://ghe.example.com/enterprises/lab)

	fr_job_add 0 "2026-12-13 11:52:10" "" running "build-and-test"
	fr_job_add 0 "2026-12-13 10:40:03" "2026-12-13 10:43:51" Failed "deploy-staging"
	fr_job_add 1 "2026-12-13 11:05:00" "2026-12-13 11:09:41" Succeeded \
		"integration-tests-very-long-name-that-must-clip-in-the-row"
	fr_job_add 7 "2026-12-13 09:12:00" "2026-12-13 09:12:30" Canceled lint
	fr_job_add 6 "2026-12-12 23:00:00" "" unknown "nightly-backup"
	fr_job_add 2 "2026-12-12 18:20:00" "2026-12-12 18:22:05" Succeeded "docs-build"
	# Older runs of ci-linux-1, so its result strip and duration sparkline
	# (and the job pane's "this job on the runner") have a history.
	fr_job_add 0 "2026-12-12 16:30:00" "2026-12-12 16:36:12" Succeeded "build-and-test"
	fr_job_add 0 "2026-12-12 14:02:00" "2026-12-12 14:09:40" Failed "build-and-test"
	fr_job_add 0 "2026-12-12 11:15:00" "2026-12-12 11:20:05" Succeeded "build-and-test"
	fr_job_add 0 "2026-12-11 23:58:30" "2026-12-12 00:03:10" Succeeded "build-and-test"
	fr_job_add 0 "2026-12-11 17:40:00" "2026-12-11 17:41:30" Succeeded "deploy-staging"
	return 0
}

frames_states() {
	printf '%s\n' runners github jobs setup search noresults help settings \
		pending empty emptygh ghpending toast busy actbusy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' runlong orphan failed new1 broken eph cjk ghbusy ghoff \
		ghelse gherr ghempty ghnone jobrun jobfail jobunk setuplatest \
		setupfolder setupcache setupscopes setupnone end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. runners carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' runners help
}

fr_rn_pick() { # f_idx value : select the row holding it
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
	fr_runners_linux

	case $st in
	runners) SHEET=0 ;;
	github) SHEET=1 ;;
	jobs) SHEET=2 ;;
	setup) SHEET=3 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="linux"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-runner"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_runners_reset
		LOADED=0
		REMOTE=idle
		;;
	empty)
		fr_runners_reset
		REMOTE=idle
		;;
	emptygh)
		SHEET=1
		fr_runners_reset
		REMOTE=idle
		;;
	ghpending)
		SHEET=1
		REMOTE=pending
		;;
	toast)
		TOAST="✔ ci-linux-1 started"
		TOASTC=$GR
		;;
	busy)
		fr_runners_reset
		LOADED=0
		REMOTE=idle
		BG_PID=$$
		JOB=scan
		BUSY_MSG="looking for runners…"
		;;
	actbusy)
		BG_PID=$$
		JOB=act
		BUSY_MSG="starting ci-linux-1…"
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
	setupnone)
		SHEET=3
		GH_MODE=none
		;;
	ghnone)
		SHEET=1
		fr_runners_reset
		# One scope GitHub knows nothing about: the heading is dropped and
		# the loaded-but-empty detail shows.
		SCOPES=(https://github.com/acme/web)
		;;
	esac

	case $st in
	github | ghbusy | ghoff | ghelse | gherr | ghempty) SHEET=1 ;;
	jobs | jobrun | jobfail | jobunk) SHEET=2 ;;
	setup | setuplatest | setupfolder | setupcache | setupscopes | setupnone) SHEET=3 ;;
	*) [[ $SHEET != 1 && $SHEET != 2 && $SHEET != 3 ]] && SHEET=0 ;;
	esac
	build_list

	case $st in
	runlong) fr_rn_pick 1 ;;
	orphan) fr_rn_pick 2 ;;
	failed) fr_rn_pick 3 ;;
	new1) fr_rn_pick 4 ;;
	broken) fr_rn_pick 5 ;;
	cjk) fr_rn_pick 6 ;;
	eph) fr_rn_pick 7 ;;
	ghbusy) fr_rn_pick 0 ;;
	ghoff) fr_rn_pick 2 ;;
	ghelse) fr_rn_pick 5 ;;
	gherr) fr_rn_pick 6 ;;
	ghempty) fr_rn_pick 7 ;;
	jobrun) fr_rn_pick 0 ;;
	jobfail) fr_rn_pick 1 ;;
	jobunk) fr_rn_pick 4 ;;
	setuplatest) fr_rn_pick 1 ;;
	setupfolder) fr_rn_pick 2 ;;
	setupcache) fr_rn_pick 3 ;;
	setupscopes) fr_rn_pick 4 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
