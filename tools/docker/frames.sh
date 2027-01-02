# frames.sh — the docker tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run docker, compose or any other command, and nothing may write outside
# the harness scratch folder. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="DOCKER MANAGER"
	TUI_DWG="DKR-002"
	SUDO=""
	return 0
}

# The fixture data set: every state starts from it, because a few states
# (empty, pending, missing, offline, emptycompose) deliberately clear or
# replace parts of it. `derive` fills the usage counts and compose projects
# from the container list, exactly as a real scan does.
fr_docker_fixture() {
	local i
	ENGINE=ok
	ENGINE_ERR=""
	ENGINE_VER=27.4.0
	ENGINE_OS=linux/amd64
	CTX=default
	COMPOSE_CMD="docker compose"
	COMPOSE_VER=2.31.0
	LOADED=1
	JOB=""
	EXTRA_PENDING=0
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	MARKS=" "
	NMARK=0
	SEL_MEM=(0 0 0 0 0 0 0)
	CNT=(0 0 0 0 0 0 0)

	C_ID=(a1b2c3d4e5f6 b2c3d4e5f6a1 c3d4e5f6a1b2 d4e5f6a1b2c3 e5f6a1b2c3d4 f6a1b2c3d4e5 0a1b2c3d4e5f 1b2c3d4e5f6a 2c3d4e5f6a1b)
	C_FULL=()
	for i in 0 1 2 3 4 5 6 7 8; do
		C_FULL+=("${C_ID[$i]}0123456789abcdef0123456789abcdef0123456789abcdef0123")
	done
	C_NAME=(web db worker api cache old legacy frame-fixture-a-very-long-container-name-that-must-clip 日本語-web)
	C_STATE=(running running exited running paused dead exited running running)
	C_IMAGE=(nginx:1.27 postgres:16 node:22 node:22 redis:7 hello-world:latest httpd:2.4 node:22 nginx:1.27)
	C_STATUS=("Up 2 hours" "Up 2 hours (healthy)" "Exited (1) 2 hours ago" "Up About an hour" "Up About an hour (Paused)" Dead "Exited (0) 2 days ago" "Up 5 minutes" "Up 3 minutes")
	C_PORTS=("0.0.0.0:80->80/tcp, [::]:80->80/tcp" "0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp" "" "127.0.0.1:3000->3000/tcp" "6379/tcp" "" "" "" "8080/tcp")
	C_PROJ=(shop shop shop blog "" "" legacy "" "")
	C_SVC=(web db worker api "" "" legacy "" "")
	C_WDIR=(/home/dev/shop /home/dev/shop /home/dev/shop /home/dev/blog "" "" /srv/legacy "" "")
	C_CFG=(/home/dev/shop/compose.yaml /home/dev/shop/compose.yaml /home/dev/shop/compose.yaml /home/dev/blog/docker-compose.yml "" "" /srv/legacy/docker-compose.yml "" "")
	C_ENVF=("" "" "" "" "" "" "" "" "")
	C_AGE=("2 hours ago" "2 hours ago" "3 hours ago" "About an hour ago" "About an hour ago" "1 month ago" "3 days ago" "5 minutes ago" "3 minutes ago")
	C_NETS=(shop_default shop_default shop_default blog_default "" "" legacy_default "" "")
	C_MNT=(shop_data shop_data "" "" "" "" legacy_www "" "")
	C_CMD=("nginx -g 'daemon off;'" "postgres" "node worker.js" "node server.js" redis-server /hello httpd-foreground "node app.js" "nginx -g 'daemon off;'")

	I_ID=(3a4b5c6d7e8f 4b5c6d7e8f9a 5c6d7e8f9a0b 6d7e8f9a0b1c 7e8f9a0b1c2d 8f9a0b1c2d3e 9a0b1c2d3e4f 0b1c2d3e4f5a 1c2d3e4f5a6b)
	I_REPO=(nginx postgres node redis hello-world httpd "<none>" frame-fixture-a-very-long-image-repository-name-that-must-clip 日本語)
	I_TAG=(1.27 16 22 7 latest 2.4 "<none>" tagname latest)
	I_SIZE=(192MB 432MB 1.09GB 117MB 13.3kB 148MB 52.1MB 1.02GB 187MB)
	I_AGE=("2 weeks ago" "3 weeks ago" "5 days ago" "2 weeks ago" "1 month ago" "6 days ago" "2 months ago" "1 minute ago" "4 days ago")

	V_NAME=(shop_data app_cache legacy_www frame-fixture-a-very-long-volume-name-that-must-clip 日本語-data)
	V_DRV=(local local local local local)
	V_MP=(/var/lib/docker/volumes/shop_data/_data /var/lib/docker/volumes/app_cache/_data /var/lib/docker/volumes/legacy_www/_data /var/lib/docker/volumes/frame-fixture-a-very-long-volume-name-that-must-clip/_data /var/lib/docker/volumes/日本語-data/_data)
	V_PROJ=(shop "" legacy "" "")

	N_ID=(0b1c2d3e4f5a 1c2d3e4f5a6b 2d3e4f5a6b7c 3e4f5a6b7c8d 4f5a6b7c8d9e 5a6b7c8d9e0f 6b7c8d9e0f1a 7c8d9e0f1a2b)
	N_NAME=(bridge host none shop_default blog_default legacy_default frame-fixture-a-very-long-network-name-that-must-clip 日本語-net)
	N_DRV=(bridge host null bridge bridge bridge bridge bridge)
	N_SCOPE=(local local local local local local local local)
	N_INT=(0 0 0 0 0 0 0 0)

	D_TYPE=(Images Containers "Local Volumes" "Build Cache")
	D_TOTAL=(12 9 5 0)
	D_ACTIVE=(8 3 4 0)
	D_SIZE=(1.94GB 1.95GB 30.9MB 218MB)
	D_RECL=("1.02GB (52%)" "1.95GB (99%)" "0B (0%)" "218MB (100%)")

	# Usage counts and the compose projects come from the container list.
	derive

	C_EV=("" "" "3x exited, last code 137 · 2x out of memory · 1x unhealthy" "" "" "" "" "" "")
	EV_SPAN=24h
	REG_NAME=(docker.io ghcr.io registry.example.com:5000/a-long-name)
	REG_KIND=("kept by docker-credential-desktop" "readable in config.json" "kept by docker-credential-ecr-login")
	REG_STORE=""
	VS_ID=() VS_CNT=() VS_TXT=()

	C_CPU=(0.09% 0.21% "" 0.00% "" "" "" 0.04% 0.01%)
	C_MEM=(24.5MiB 48.2MiB "" 31MiB "" "" "" 22.1MiB 18.7MiB)
	C_MEMP=(0.32% 0.63% "" 0.41% "" "" "" 0.29% 0.24%)
	C_NETIO=(1.2kB 800B "" 0B "" "" "" 0B 0B)
	C_BLK=(0B 12.3MB "" 0B "" "" "" 0B 0B)
	C_PIDS=(5 8 "" 7 "" "" "" 5 4)

	# Inspect cache (D1): containers 0 and 1 loaded, the rest not fetched.
	X_ID=("${C_FULL[0]}" "${C_FULL[1]}")
	X_CREATED=("2026-12-10T09:31:04.123456789Z" "2026-12-10T09:31:05Z")
	X_IMGID=("5c4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3" "8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0")
	X_DRIVER=(overlay2 overlay2)
	X_PLATFORM=(linux/amd64 linux/amd64)
	X_RSTART=(0 1)
	X_SRW=(24576 1048576)
	X_SROOT=(0 0)
	X_STATUS=(running running)
	X_STARTED=("2026-12-13T08:02:11.500000000Z" "2026-12-13T08:02:12Z")
	X_FINISHED=("0001-01-01T00:00:00Z" "0001-01-01T00:00:00Z")
	X_EXIT=(0 0)
	X_ERR=("" "")
	X_OOM=(false false)
	X_PID=(12345 12346)
	X_HEALTH=(healthy "")
	X_FAILS=(0 "")
	X_PROBE=("exit 0"$'\037'"ok" "")
	X_USER=("" postgres)
	X_HOST=(a1b2c3d4e5f6 d4e5f6a1b2c3)
	X_WDIR=("" /var/lib/postgresql/data)
	X_ENTRY=(/docker-entrypoint.sh docker-entrypoint.sh)
	X_CMD=("nginx -g 'daemon off;'" postgres)
	X_MEMLIM=(0 268435456)
	X_NANO=(0 0)
	X_RESTART=(unless-stopped always)
	X_RESTARTN=(0 0)
	X_PRIV=(false false)
	X_NETMODE=(default default)
	X_LOGDRV=(json-file json-file)
	X_PIDMODE=("" "")
	X_IPCMODE=("" "")
	X_SHARES=(0 512)
	X_ENV=("PATH=/usr/local/sbin:/usr/local/bin"$'\037'"MODE=production"$'\037'"DB_PASSWORD=fixture-secret" "POSTGRES_USER=postgres"$'\037'"POSTGRES_DB=shop")
	X_ENVN=(3 2)
	X_LABS=("com.docker.compose.project=shop"$'\037'"com.docker.compose.service=web" "")
	X_LABN=(2 0)
	X_MNTS=("/usr/share/nginx/html <- /var/lib/docker/volumes/shop_data/_data (volume, rw · shop_data)"$'\037'"/tmpfsdir <- tmpfs (size=1m)" "/var/lib/postgresql/data <- /var/lib/docker/volumes/pgdata/_data (volume, rw · pgdata)")
	X_NETS=("shop_default 172.18.0.2 aa:bb:cc:dd:ee:ff (aliases: web)" "shop_default 172.18.0.3 aa:bb:cc:dd:ee:01 (aliases: db)")
	X_IP=("172.18.0.2" "172.18.0.3")
	X_PORTS=("0.0.0.0:80 -> 80/tcp" "127.0.0.1:5432 -> 5432/tcp")
	return 0
}

# The empty data set: no containers, images, volumes, networks or projects.
fr_docker_empty() {
	C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
	C_PROJ=() C_WDIR=() C_CFG=() C_ENVF=() C_EV=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
	C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
	C_HLTH=() HAS_HLTH=0
	X_ID=() X_CREATED=() X_IMGID=() X_DRIVER=() X_PLATFORM=() X_RSTART=()
	X_SRW=() X_SROOT=() X_STATUS=() X_STARTED=() X_FINISHED=() X_EXIT=()
	X_ERR=() X_OOM=() X_PID=() X_HEALTH=() X_FAILS=() X_PROBE=() X_USER=() X_HOST=()
	X_WDIR=() X_ENTRY=() X_CMD=() X_MEMLIM=() X_NANO=() X_RESTART=()
	X_RESTARTN=() X_PRIV=() X_NETMODE=() X_LOGDRV=() X_PIDMODE=() X_IPCMODE=()
	X_SHARES=() X_ENV=() X_ENVN=() X_LABS=() X_LABN=() X_MNTS=() X_NETS=()
	X_IP=() X_PORTS=()
	INSP_ID="" INSP_WANT=""
	I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=() I_USED=() I_USERS=()
	V_NAME=() V_DRV=() V_MP=() V_PROJ=() V_USED=() V_USERS=()
	N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=() N_USED=() N_USERS=()
	P_NAME=() P_WDIR=() P_CFG=() P_ENVF=() P_RUN=() P_TOT=() P_SVCS=()
	REG_NAME=() REG_KIND=()
	D_TYPE=() D_TOTAL=() D_ACTIVE=() D_SIZE=() D_RECL=()
	NRUN=0
}

frames_states() {
	printf '%s\n' containers images volumes networks compose system search noresults help settings measuring pending missing offline empty toast busy marked compact smallfull tiny insp inspwait unhealthy inspprobe swarm swarmnode swarmworker events scanned registry
	((FR_QUICK)) && return 0
	printf '%s\n' longname cjk end dangling stoppedcompose nocompose emptycompose
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. containers carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' containers help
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
	INSP=0
	INSP_OFF=0
	INSP_ID=""
	INSP_WANT=""
	fr_docker_fixture

	case $st in
	containers) SHEET=0 ;;
	images) SHEET=1 ;;
	volumes) SHEET=2 ;;
	networks) SHEET=3 ;;
	compose) SHEET=4 ;;
	system) SHEET=5 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="shop"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-container"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=2
		;;
	measuring)
		SHEET=0
		EXTRA_PENDING=1
		;;
	pending)
		ENGINE=pending
		ENGINE_VER="…"
		LOADED=0
		fr_docker_empty
		;;
	missing)
		ENGINE=missing
		ENGINE_VER="?"
		fr_docker_empty
		;;
	offline)
		ENGINE=down
		ENGINE_VER="?"
		ENGINE_ERR="Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?"
		fr_docker_empty
		;;
	empty)
		fr_docker_empty
		;;
	toast)
		TOAST="✔ removed web"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		BUSY_MSG="reading Docker state…"
		JOB=scan
		;;
	marked)
		SHEET=0
		MARKS=" ${C_FULL[0]} ${C_FULL[1]} "
		;;
	compact) DENSITY=compact ;;
	smallfull)
		# Comfortable at a size below 64x16: the full-layout notice.
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	longname)
		SHEET=0
		SEL=7
		;;
	cjk)
		SHEET=0
		SEL=8
		;;
	end)
		SHEET=0
		;;
	dangling)
		SHEET=1
		SEL=6
		;;
	stoppedcompose)
		SHEET=4
		SEL=2
		;;
	nocompose)
		SHEET=4
		COMPOSE_CMD=""
		COMPOSE_VER=""
		;;
	emptycompose)
		SHEET=4
		P_NAME=() P_WDIR=() P_CFG=() P_RUN=() P_TOT=() P_SVCS=()
		;;
	insp)
		INSP=1
		INSP_ID=${C_FULL[0]}
		;;
	unhealthy | inspprobe)
		C_STATUS[0]="Up 2 hours (unhealthy)"
		C_STATUS[8]="Up 3 seconds (health: starting)"
		derive
		X_ID[0]=${C_FULL[0]} X_CREATED[0]=2026-12-10T09:31:04Z
		X_HEALTH[0]=unhealthy X_FAILS[0]=12 X_ENVN[0]=3
		X_PROBE[0]="exit 7"$'\037'"curl: (7) Failed to connect to localhost port 80 after 0 ms: Could not connect to server"$'\037'$'\e[31m日本語 %s\e[0m'
		if [[ $st == inspprobe ]]; then
			INSP=1
			INSP_ID=${C_FULL[0]}
		fi
		;;
	swarm | swarmnode | swarmworker)
		N_NAME+=(ingress) N_ID+=(8d9e0f1a2b3c) N_DRV+=(overlay) N_SCOPE+=(swarm) N_INT+=(0)
		derive
		SHEET=6
		SV_ID=() SV_NAME=() SV_MODE=() SV_RUN=() SV_WANT=() SV_IMG=() SV_PORTS=()
		ND_ID=() ND_HOST=() ND_ST=() ND_AV=() ND_MGR=() ND_VER=() ND_SELF=()
		TK_NAME=() TK_NODE=() TK_WANT=() TK_ST=() TK_ERR=()
		SW_ERR=""
		if [[ $st == swarmworker ]]; then
			SW_ERR="Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state."
		else
			SV_ID=(a1 b2 c3 d4) SV_NAME=(shop_web shop_api agent a-very-long-service-name-that-has-to-be-cut-somewhere)
			SV_MODE=(replicated replicated global replicated) SV_RUN=(3 1 2 0) SV_WANT=(3 4 2 2)
			SV_IMG=(nginx:1.27 registry.example.com:5000/shop/api:2027-01-02 agent:3 日本語:latest)
			SV_PORTS=("*:80->80/tcp, *:443->443/tcp" "" "" "")
			ND_ID=(u5iceituip2g v6jdfjuvjq3h) ND_HOST=(node-a node-b) ND_ST=(Ready Down) ND_AV=(Active Drain)
			ND_MGR=(Leader "") ND_VER=(29.1.0 27.4.0) ND_SELF=(1 "")
			TK_NAME=(shop_api.1 shop_api.2 shop_api.2) TK_NODE=(node-a node-b node-b) TK_WANT=(Running Ready Shutdown)
			TK_ST=("Running 2 hours ago" "Ready 3 seconds ago" "Failed 9 seconds ago")
			TK_ERR=("" "" '"task: non-zero exit (1): a message that is long enough to need more than one line"')
		fi
		;;
	events) SHEET=0 ;;
	scanned)
		SHEET=1
		VS_ID=("${I_ID[0]}" "${I_ID[2]}") VS_CNT=(2/14 0/0)
		VS_TXT=("2 critical · 14 high · 31 medium · 80 other (trivy, 10:22)" "0 critical · 0 high · 0 medium · 0 other (trivy, 10:25)")
		;;
	registry) SHEET=5 ;;
	inspwait)
		INSP=1
		INSP_ID=${C_FULL[3]}
		JOB=inspect
		INSP_WANT=${C_FULL[3]}
		BUSY_MSG="reading container details…"
		;;
	esac

	build_list
	case $st in
	longname) SEL=7 ;;
	cjk) SEL=8 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	dangling) SEL=6 ;;
	stoppedcompose | events) SEL=2 ;;
	swarm) SEL=2 ;;
	swarmnode) SEL=6 ;;
	registry) SEL=6 ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
