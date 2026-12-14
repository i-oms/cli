# frames.sh — the nginx tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run nginx, sudo or any other command, and nothing may write outside the
# harness scratch folder. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="NGINX MANAGER"
	TUI_DWG="NGX-003"
	SUDO=""
	return 0
}

# The fixture data set. Every state starts from it, because a few states
# (empty, pending, missing) deliberately clear or replace parts of it.
fr_nginx_fixture() {
	NGX=ok
	NGX_ERR=""
	LOADED=1
	JOB=""
	NGINX_BIN=/usr/sbin/nginx
	NVER=1.27.3
	CONF=/etc/nginx/nginx.conf
	CD=/etc/nginx
	PREFIX=/usr
	PIDF=/run/nginx.pid
	SVC=systemd
	RUNNING=running
	NPID=4242
	TEST=ok
	TEST_MSG=""
	LAYOUT=sites-available
	SITE_DIR=/etc/nginx/sites-available

	S_KIND=(enabled disabled broken linked main enabled-only enabled enabled)
	S_STATE=(enabled disabled broken linked enabled main enabled enabled)
	S_PATH=(/etc/nginx/sites-available/example.com /etc/nginx/sites-available/api.example.com /etc/nginx/sites-available/old.example.com /etc/nginx/sites-available/legacy.example.com /etc/nginx/nginx.conf /etc/nginx/conf.d/static.conf /etc/nginx/sites-available/frame-fixture-a-very-long-domain-name-that-must-clip.example.com /etc/nginx/sites-available/日本語.example)
	S_NAME=(example.com api.example.com old.example.com legacy.example.com nginx.conf static.example.com frame-fixture-a-very-long-domain-name-that-must-clip.example.com 日本語.example)
	S_NAMES=("example.com www.example.com" "api.example.com" "old.example.com" "legacy.example.com" "nginx.conf" "static.example.com static2.example.com" "frame-fixture-a-very-long-domain-name-that-must-clip.example.com www.frame-fixture-a-very-long-domain-name-that-must-clip.example.com" "日本語.example www.日本語.example")
	S_LISTEN=("80 443" "80" "80" "80" "-" "443 ssl" "80 443" "80")
	S_SSL=(1 0 0 0 0 1 1 0)
	S_ROOT=("/var/www/example /var/www/example/static" /var/www/api /var/www/old "" "" /var/www/static /var/www/frame /var/www/cjk)
	S_PROXY=("http://127.0.0.1:8080 http://127.0.0.1:8081" "http://127.0.0.1:3000" "" "" "" "" "" "")
	S_CERT=(/etc/letsencrypt/live/example.com/fullchain.pem "" "" "" "" /etc/letsencrypt/live/static.example.com/fullchain.pem /etc/letsencrypt/live/frame.example.com/fullchain.pem "")
	S_ALOG=(/var/log/nginx/example.access.log /var/log/nginx/api.access.log "" "" "" /var/log/nginx/static.access.log /var/log/nginx/example.access.log "")
	S_ELOG=(/var/log/nginx/example.error.log "" "" "" "" "/var/log/nginx/static.error.log" "" "")
	S_BLOCKS=(2 1 1 1 1 1 2 1)
	S_LINK=("" "" "/etc/nginx/sites-available/gone.conf" "" "" "" "" "")
	S_LOCS=(4 2 0 1 0 1 3 1)
	S_RET=("" "" "" "https://legacy.example.com\$request_uri" "" "" "" "")

	C_KIND=(main included included)
	C_PATH=(/etc/nginx/nginx.conf /etc/nginx/conf.d/upstream.conf /etc/nginx/snippets/ssl.conf)
	C_NAME=(nginx.conf upstream.conf ssl.conf)
	C_KB=(4096 512 128)

	G_KIND=(access error access access error)
	G_PATH=(/var/log/nginx/access.log /var/log/nginx/error.log /var/log/nginx/old.access.log /var/log/nginx/example.access.log /var/log/nginx/example.error.log)
	G_KB=(204800 -1 "" 51200 900)

	return 0
}

frames_states() {
	# Every state also renders in compact mode at the small grid sizes
	# (DENSITY=auto), so the explicit compact and smallfull rows cover the
	# forced cases: a compact frame at 120x40 and the full-layout notice.
	printf '%s\n' sites config logs server search noresults help settings pending missing empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' broken longname end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. sites carries both layouts (auto switches
	# at 64x16), the help overlay has to fit at every size.
	printf '%s\n' sites help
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	fr_nginx_fixture

	case $st in
	sites) SHEET=0 ;;
	config) SHEET=1 ;;
	logs) SHEET=2 ;;
	server) SHEET=3 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="example"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-site"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		NGX=pending
		LOADED=0
		S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
		S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		;;
	missing)
		NGX=missing
		NGX_ERR="nginx is not installed"
		LOADED=1
		S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
		S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		;;
	empty)
		S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
		S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		;;
	toast)
		TOAST="✔ config test passed"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		BUSY_MSG="reading nginx config…"
		JOB=scan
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
	broken)
		SHEET=0
		;;
	longname)
		SHEET=0
		;;
	end)
		SHEET=0
		;;
	esac

	build_list
	case $st in
	broken) SEL=2 ;;
	longname) SEL=6 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
