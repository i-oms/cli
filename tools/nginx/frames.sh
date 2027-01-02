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

	DCONF=/etc/nginx/nginx.conf
	ERRLOG=/var/log/nginx/error.log
	LINT=ok
	T_SITE=(0 5 6)
	T_PATH=(/etc/letsencrypt/live/example.com/fullchain.pem /etc/letsencrypt/live/static.example.com/fullchain.pem /etc/letsencrypt/live/frame.example.com/fullchain.pem)
	T_ST=(soon missing ok)
	T_DAYS=(12 "" 61)
	W_CODE=(duplicate unused default tokens alias)
	W_SITE=(0 7 "" 0 6)
	W_AT=(sites-enabled/example.com:3 sites-enabled/日本語.example:1 conf.d/static.conf:1 sites-enabled/example.com:1 sites-enabled/frame-fixture-a-very-long-domain-name-that-must-clip.example.com:14)
	W_TEXT=("www.example.com on *:80 is already served by conf.d/static.conf:2: this block never gets it" "never gets a request: its names (日本語.example) belong to a block that is read earlier" "no default_server on *:443: unknown names go to this block" "server_tokens is on for 8 of 8 server block(s)" "location /static/ looks for its files in /var/www/static/static/, which is not there")
	H_KEY=(/etc/nginx/sites-available/example.com /etc/nginx/conf.d/upstream.conf)
	H_TEXT=("2027-01-02 10:11:12  https: tested and reloaded" "2027-01-01 09:00:00  edit: taken back: the config test fails with this change")

	local m='# >>> toolbox'
	S_SET=("$m settings id=0a1b2c3d headers=y hsts=1y gzip=y rate=10 body=50m allow=10.0.0.0/8,192.0.2.7 deny=10.9.0.0/16,2001:db8:bad::/48 cache=30d login=toolbox-example.com-0a1b2c3d.htpasswd" "" "" "" "" "" "$m settings id=1a2b3c4d headers=y hsts=off gzip=n rate= body= allow= cache= login=" "")
	S_MNT=("" "" "" "" "" "" "" "")
	B_UP=(app app 日本語の上流サーバー frame_fixture_a_very_long_upstream_name_that_must_clip "" "")
	B_ADDR=(127.0.0.1:3000 127.0.0.1:3001 unix:/run/a/very/long/folder/for/the/socket/of/the/application.sock "[2001:db8:0:1:2:3:4:5]:8443" 127.0.0.1:9000 192.0.2.9:5432)
	B_OPTS=("weight=3 max_fails=2 fail_timeout=30s" "" "" "backup resolve" "" "")
	B_FILE=(/etc/nginx/sites-enabled/example.com /etc/nginx/sites-enabled/example.com /etc/nginx/conf.d/upstream.conf /etc/nginx/conf.d/upstream.conf /etc/nginx/sites-enabled/日本語.example /etc/nginx/stream.d/pg.conf)
	B_LINE=(2 3 2 9 14 4)
	B_CTX=(http http http http http stream)
	B_DOWN=(0 1 0 0 0 0)
	B_ANS=(up up up "no answer" up "not asked")
	O_ZONE=(shop frame_fixture_a_very_long_zone_name_that_must_clip)
	O_PATH=(/var/cache/nginx/shop /var/cache/nginx/frame)
	O_KB=(204800 "")
	V_ROWS=("${V_BASE[@]}" "Cache ${O_ZONE[0]}" "Cache ${O_ZONE[1]}")
	Y_URL=http://127.0.0.1:18080/nginx_status Y_HOST=localhost Y_ERR="" Y_T=1 Y_REQ=123456 Y_LOST=3
	Y_ACT=42 Y_RD=1 Y_WR=9 Y_WA=32 Y_RATE=12.5 Y_H="1 4 9 12 30 12" Y_HC="10 12 40 41 42 42"
	NGX_SMOD=1 NGX_SDIR=/etc/nginx/stream.d NGX_SHAS=1 NGX_BR=1 NGX_GRP=www-data NGX_STUB=1
	MAINLOG=/var/log/nginx/access.log
	TR_STATE=done
	traffic_apply < <(al_scan 1000000 0 0 0 20 <<'EOT'
192.0.2.1 - - [12/Jan/1970:13:00:00 +0000] "GET /日本語/a/very/long/path/that/must/clip/in/every/bar/of/the/detail?token=1 HTTP/1.1" 500 120 "-" "Mozilla/5.0 (a very long user agent that must clip 日本語)" 1.234
192.0.2.1 - - [12/Jan/1970:13:10:00 +0000] "GET / HTTP/1.1" 200 120 "-" "curl/8" 0.020
2001:db8:1111:2222:3333:4444:5555:6666 - - [12/Jan/1970:08:10:00 +0000] "GET /wp-login.php HTTP/1.1" 404 120 "-" "bot" 0.020
192.0.2.3 - - [12/Jan/1970:02:10:00 +0000] "GET /old HTTP/1.1" 301 120 "-" "curl/8" 0.020
what is this line
EOT
	)
	return 0
}
# A setup without any of it.
fr_nginx_none() {
	S_SET=() S_MNT=() B_UP=() B_ADDR=() B_OPTS=() B_FILE=() B_LINE=() B_CTX=() B_DOWN=() B_ANS=()
	O_ZONE=() O_PATH=() O_KB=() V_ROWS=("${V_BASE[@]}")
	Y_URL="" Y_HOST="" Y_T=0 MAINLOG="" TR_STATE="" TR_N=() NGX_SHAS=0 NGX_SDIR=""
}

frames_states() {
	# Every state also renders in compact mode at the small grid sizes
	# (DENSITY=auto), so the explicit compact and smallfull rows cover the
	# forced cases: a compact frame at 120x40 and the full-layout notice.
	printf '%s\n' sites config logs server search noresults help settings pending missing empty toast busy lint partly closed upstreams upone upnone traffic unread status nostatus cache compact smallfull tiny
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
	closed) S_MNT[0]='# >>> toolbox maintenance id=deadbeef allow=192.0.2.7' ;;
	upstreams | upone) SHEET=4 ;;
	upnone)
		SHEET=4
		fr_nginx_none
		S_SET=("" "" "" "" "" "" "" "") S_MNT=("" "" "" "" "" "" "" "")
		;;
	traffic) SHEET=2 ;;
	unread) SHEET=2 TR_STATE="" TR_N=() ;;
	status | cache) SHEET=3 ;;
	nostatus) SHEET=3 Y_URL="" Y_T=0 NGX_STUB=0 ;;
	sites) SHEET=0 ;;
	config) SHEET=1 ;;
	logs) SHEET=2 ;;
	server | lint) SHEET=3 ;;
	partly)
		SHEET=3
		LINT=partly
		W_CODE=() W_SITE=() W_AT=() W_TEXT=()
		;;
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
		T_SITE=() T_PATH=() T_ST=() T_DAYS=() W_CODE=() W_SITE=() W_AT=() W_TEXT=() H_KEY=() H_TEXT=() LINT=""
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		fr_nginx_none
		;;
	missing)
		NGX=missing
		NGX_ERR="nginx is not installed"
		LOADED=1
		S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
		S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
		T_SITE=() T_PATH=() T_ST=() T_DAYS=() W_CODE=() W_SITE=() W_AT=() W_TEXT=() H_KEY=() H_TEXT=() LINT=""
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		fr_nginx_none
		;;
	empty)
		S_KIND=() S_STATE=() S_PATH=() S_NAME=() S_NAMES=() S_LISTEN=() S_SSL=()
		S_ROOT=() S_PROXY=() S_CERT=() S_ALOG=() S_ELOG=() S_BLOCKS=() S_LINK=() S_LOCS=() S_RET=()
		T_SITE=() T_PATH=() T_ST=() T_DAYS=() W_CODE=() W_SITE=() W_AT=() W_TEXT=() H_KEY=() H_TEXT=() LINT=""
		C_KIND=() C_PATH=() C_NAME=() C_KB=()
		G_KIND=() G_PATH=() G_KB=()
		fr_nginx_none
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
	lint | partly) SEL=5 ;;
	status | nostatus) SEL=6 ;;
	cache) SEL=7 ;;
	upone) SEL=3 ;;
	longname) SEL=6 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
