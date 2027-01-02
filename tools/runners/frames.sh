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
	meta_reset
	gh_reset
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
	WANT_QUEUE=0
	QUEUE=loaded
	queue_apply </dev/null
	gl_reset
	GL_V=()
	SHEETS=6
	gl_line A /etc/gitlab-runner/config.toml running 19.6.2 1 "" "" "" ""
	gd_apply "ok|on|85|30m|900|0|removed 3 folders, 12.4G"
	U_VPCT=() U_VFREE=() WE_U=() WE_KB=() WE_KIND=() WE_NAME=()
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

fr_meta() { # job time repo workflow run-id run-number attempt ref sha event actor head-ref base-ref
	local i=$1
	J_MT[i]=$2 J_REPO[i]=$3 J_WF[i]=$4 J_RUN[i]=$5 J_RNO[i]=$6 J_ATT[i]=$7 J_REF[i]=$8
	J_SHA[i]=$9 J_EV[i]=${10} J_ACTOR[i]=${11} J_HREF[i]=${12} J_BREF[i]=${13} J_SRV[i]=https://github.com
}

fr_step() { # job name start end result (a job's steps in a row)
	local i=$1
	[[ -n ${J_PN[i]-} ]] || J_P0[i]=${#P_NAME[@]} J_PN[i]=0
	J_PN[i]=$((J_PN[i] + 1))
	P_NAME+=("$2")
	P_START+=("$3")
	P_END+=("$4")
	P_RES+=("$5")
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

	T_URLS=(https://github.com/acme https://github.com/acme/emptyrepo
		https://ghe.example.com/enterprises/lab)
	# scopes_build's result, written out: the harness shell runs with
	# 'set -u', where expanding its still-empty SCOPES is fatal on bash 3.2.
	SCOPES=(https://github.com/acme/web https://github.com/acme/infra
		https://github.com/acme https://github.com/acme/emptyrepo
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
	# What the worker logs add (meta_apply): repository facts and steps for
	# the running build, the failed deploy and the long-named job; the rest
	# have no worker log left.
	fr_meta 0 "2026-12-13 11:52:12" acme/web CI 9876543210 412 1 main \
		0123456789abcdef0123456789abcdef01234567 push octocat "" ""
	fr_step 0 "Set up runner tools" "2026-12-13 11:52:15" "2026-12-13 11:52:20" Succeeded
	fr_step 0 "Run actions/checkout@v4" "2026-12-13 11:52:20" "2026-12-13 11:52:31" Succeeded
	fr_step 0 "Lint" "2026-12-13 11:52:31" "2026-12-13 11:52:31" Skipped
	fr_step 0 "Build and run the integration test suite with coverage" "2026-12-13 11:52:31" "" running
	U_LN[0]=14 U_LCPU[0]=187.5 U_LRSS[0]=2411520
	fr_meta 1 "2026-12-13 10:40:05" acme/web "Deploy (staging)" 9876500001 98 3 "" \
		fedcba9876543210fedcba9876543210fedcba98 pull_request "dependabot[bot]" feature/very-long-branch-name-for-wrapping main
	J_CODE[1]=102
	fr_step 1 "Run actions/checkout@v4" "2026-12-13 10:40:08" "2026-12-13 10:40:19" Succeeded
	fr_step 1 "Deploy" "2026-12-13 10:40:19" "2026-12-13 10:43:40" Failed
	fr_step 1 "Notify" "2026-12-13 10:43:40" "2026-12-13 10:43:40" Skipped
	fr_meta 2 "2026-12-13 11:05:02" acme/web-platform-with-a-very-long-repository-name \
		"Integration tests across every supported platform" 9876500002 1203 1 release/2026.12 \
		aaaabbbbccccddddeeeeffff0000111122223333 schedule "" "" ""
	W_U=(0 0) W_REPO=(web web-platform-with-a-very-long-repository-name) W_KB=(1843200 524288)
	META_KNOWN=1
	# What the sizes job adds: the volume and the work folder's entries.
	U_VPCT=(91 97 40) U_VFREE=(8400000 1200000 88000000)
	WE_U=(0 0 0 0 1) WE_KB=(90000 70000 15000 5000 90000)
	WE_KIND=(checkout cache actions temp checkout) WE_NAME=(web _tool _actions _temp web)
	queue_apply <<'EOT'
Q|https://github.com/acme/web|build-and-test-a-very-long-job-name-that-must-clip|5400|self-hosted,Linux,X64,gpu,very-long-label-name-for-wrapping|CI|feature/very-long-branch-name-for-wrapping|https://github.com/acme/web/actions/runs/9876543210/job/55512345678|r|no runner|No online runner has: gpu, very-long-label-name-for-wrapping.
Q|https://github.com/acme/web|lint|42|self-hosted,Linux|CI|main|https://github.com/acme/web/actions/runs/1/job/2|y|all busy|1 runner(s) have these labels, every one with a job.
Q|https://github.com/acme/infra|ビルド日本語|190000|self-hosted,jp|Nightly|main|https://github.com/acme/infra/actions/runs/1/job/2|g|can start|1 idle runner(s) have these labels. When it still waits, their group does not admit this repository.
Q|https://github.com/acme/infra|bare||  |||https://github.com/acme/infra/actions/runs/1/job/3|d|by group|It names a runner group and no label; GitHub does not say which one.
X|https://github.com/acme/secret|gh: Must have admin rights to Repository. (HTTP 403)
M|20|3|1
EOT
	gl_line C 4
	gl_line L "docker-box" https://gitlab.com 77 docker alpine:latest true 2 2027-03-01
	gl_line L "shell-runner-with-a-very-long-name-for-clipping" https://gitlab.example.com:8443/sub/path 12345 shell "" false "" ""
	gl_line L "" https://gitlab.com "" docker registry.example.com/group/project/image-with-a-long-name:1.2.3 false 0 ""
	GL_V=("ok docker-box" "bad shell-runner-with-a-very-long-name-for-clipping")
	return 0
}

frames_states() {
	printf '%s\n' runners github jobs setup search noresults help settings \
		pending empty emptygh ghpending toast busy actbusy compact smallfull tiny \
		queue gitlab guard marks
	((FR_QUICK)) && return 0
	printf '%s\n' runlong orphan failed new1 broken eph cjk ghbusy ghoff \
		ghelse gherr ghempty ghnone jobrun jobfail jobunk joblong jobpend jobgh jobgherr setuplatest \
		setupfolder setupcache setupscopes setupnone end queueempty queuehold queueerr queuegrp \
		glbad gldown glempty glroot nogitlab guardoff guardbad guardlate
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. runners carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size, jobs has
	# two-line rows.
	printf '%s\n' runners help jobs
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
	jobpend) meta_reset ;;
	jobgh)
		J_GH[1]=ok J_GCONC[1]=failure J_GWAIT[1]=754
		J_GLAB[1]="self-hosted,Linux,X64,web,linux-x64,very-long-label-name-for-wrapping"
		J_GURL[1]=https://github.com/acme/web/actions/runs/9876500001/job/55512345678
		J_GS0[1]=0 J_GSN[1]=5
		GS_NAME=("Set up job" "Run actions/checkout@v4" Deploy Notify "Complete job")
		GS_RES=(success success failure skipped success)
		GS_START=("2026-12-13 10:40:04" "2026-12-13 10:40:08" "2026-12-13 10:40:19" "2026-12-13 10:43:40" "2026-12-13 10:43:41")
		GS_END=("2026-12-13 10:40:08" "2026-12-13 10:40:19" "2026-12-13 10:43:40" "2026-12-13 10:43:40" "")
		;;
	jobgherr)
		J_GH[1]=err
		J_GERR[1]="HTTP 403: Resource not accessible by integration (a very long reason that wraps)"
		;;
	marks)
		SHEET=1
		MARKS=" https://github.com/acme/web#42 https://github.com/acme/web#88 "
		;;
	queueempty) queue_apply <<<"M|4|0|0" ;;
	queuehold)
		queue_apply </dev/null
		QUEUE=pending
		;;
	gldown) GL_RUN=down GL_V=() ;;
	glempty) GL_NAME=() ;;
	glroot) GL_NAME=() GL_OK=0 ;;
	nogitlab)
		gl_reset
		SHEETS=5
		;;
	guardoff) gd_apply "off|off|||||" ;;
	guardbad) gd_apply "changed|off|85|1d|90000|2|refused: clean.conf changed since it was confirmed" ;;
	guardlate) gd_apply "ok|on|85|30m|90000|1|removed 1 folders, 2.8G (ci-linux-1: not all of web could be removed)" ;;
	ghnone)
		SHEET=1
		fr_runners_reset
		# One scope GitHub knows nothing about: the heading is dropped and
		# the loaded-but-empty detail shows.
		SCOPES=(https://github.com/acme/web)
		;;
	esac

	case $st in
	queue | queueempty | queuehold | queueerr | queuegrp) SHEET=4 ;;
	gitlab | glbad | gldown | glempty | glroot) SHEET=5 ;;
	guard | guardoff | guardbad | guardlate) SHEET=3 ;;
	marks | github | ghbusy | ghoff | ghelse | gherr | ghempty) SHEET=1 ;;
	jobs | jobrun | jobfail | jobunk | joblong | jobpend | jobgh | jobgherr) SHEET=2 ;;
	setup | setuplatest | setupfolder | setupcache | setupscopes | setupnone) SHEET=3 ;;
	*) ((SHEET < SHEETS)) || SHEET=0 ;;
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
	joblong) fr_rn_pick 2 ;;
	jobpend) fr_rn_pick 1 ;;
	jobgh | jobgherr) fr_rn_pick 1 ;;
	setuplatest) fr_rn_pick 1 ;;
	setupfolder) fr_rn_pick 2 ;;
	setupcache) fr_rn_pick 3 ;;
	setupscopes) fr_rn_pick 4 ;;
	guard | guardoff | guardbad | guardlate) fr_rn_pick 5 ;;
	queueerr) fr_rn_pick 4 ;;
	queuegrp) fr_rn_pick 3 ;;
	glbad) fr_rn_pick 1 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
