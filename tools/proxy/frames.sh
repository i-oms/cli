# frames.sh — the proxy tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; nothing is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="PROXY"
	TUI_DWG="PRX-029"
	SUDO=sudo
	return 0
}

fr_rows() {
	scan_apply <<EOF
F|usock|socat
F|root|yes
F|avail|apache caddy haproxy traefik
F|apache_bin|/usr/sbin/apache2ctl
F|apache_conf|/etc/apache2/apache2.conf
F|apache_dir|/etc/apache2
F|apache_lay|link
F|apache_site|/etc/apache2/sites-available
F|apache_ver|2.4.72
F|apache_run|running
F|apache_pid|77
F|apache_svc|systemd
F|apache_unit|apache2
F|apache_boot|enabled
F|apache_test|failed
F|apache_msg|AH00526: Syntax error on line 12 of /etc/apache2/sites-enabled/a-very-long-site-name.conf: Invalid command 'ProxyPass', perhaps misspelled or defined by a module not included in the server configuration
F|caddy_ver|2.11.9
F|caddy_run|stopped
F|haproxy_ver|3.4.1
F|haproxy_run|running
F|haproxy_test|ok
F|haproxy_sock|/run/haproxy/admin.sock
F|haproxy_adm|admin
F|haproxy_conf|/etc/haproxy/haproxy.cfg
F|traefik_ver|3.8.3
F|traefik_run|running
F|traefik_api|8080
Y|0|apache:site|shop.example.com|/etc/apache2/sites-available/shop.conf|enabled|g|file=/etc/apache2/sites-available/shop.conf¦at=1¦end=9¦off=0¦how=link¦n=2¦listen=443 8443¦names=shop.example.com www.shop.example.com a-long-alias-of-the-shop.example.com¦target=http://127.0.0.1:9001/¦tls=1¦cert=/etc/letsencrypt/live/shop.example.com/fullchain.pem¦alog=/var/log/apache2/shop.log|http://127.0.0.1:9001/
Y|0|apache:site|日本語サイト.example.com|/etc/apache2/sites-available/ja.conf|disabled|d|file=/etc/apache2/sites-available/ja.conf¦at=1¦end=5¦off=0¦how=link¦n=1¦listen=80¦names=日本語サイト.example.com¦root=/srv/www/日本語/a/very/long/path/to/the/web/root¦php=unix:/run/php/php8.3-fpm.sock|php unix:/run/php/php8.3-fpm.sock
Y|0|apache:site|old|/etc/apache2/sites-enabled/old.conf|broken|r|file=/etc/apache2/sites-enabled/old.conf¦how=dead¦err=the file it links to is gone|../sites-available/old.conf
Y|0|haproxy:site|web|/etc/haproxy/haproxy.cfg|enabled|g|at=30¦end=36¦how=word¦n=1¦listen=80 443¦names=example.com¦target=api app¦tls=1|api app
Y|0|traefik:site|app|/etc/traefik/dynamic/app.yml|error|r|at=3¦how=file¦n=2¦listen=80¦names=app.example.com¦target=nowhere¦err=the service "nowhere@file" does not exist¦rule=Host(\`app.example.com\`) && PathPrefix(\`/api\`)¦provider=file¦ep=web|nowhere
Y|0|traefik:site|blog@docker||enabled|g|how=-¦listen=80¦names=blog.example.com¦target=blog¦rule=Host(\`blog.example.com\`)¦provider=docker|blog
Y|1|haproxy:server|app/a1||UP|g|be=app¦srv=a1¦addr=127.0.0.1:9001¦weight=10¦cur=120¦max=2400¦total=9912331¦check=L7OK 200 in 3ms¦since=93784¦role=active¦live=1|L7OK
Y|1|haproxy:server|app/a-server-with-a-very-long-name-in-it||DOWN|r|be=app¦srv=a-server¦addr=[2001:db8::1234:5678]:9002¦weight=20¦cur=0¦max=2400¦check=L4CON Connection refused¦since=60¦live=1|L4CON Connection refused
Y|1|haproxy:server|app/spare||MAINT|y|be=app¦srv=spare¦addr=127.0.0.1:9003¦weight=100¦role=backup¦live=1|
Y|2|apache:main|apache2.conf|/etc/apache2/apache2.conf|main|g|sum=1 7224¦size=7224|
Y|2|apache:site|shop.conf|/etc/apache2/sites-available/shop.conf|site|d|sum=2 512¦size=512|
Y|2|apache:include|secret.conf|/etc/apache2/conf.d/secret.conf|include|d||not readable without root
Y|3|apache:access|access.log|/var/log/apache2/access.log|200.0M|y|kb=204800|
Y|3|apache:error|error.log|/var/log/apache2/error.log|missing|d||
Y|3|apache:journal|apache2|apache2|journal|g||journalctl -u apache2
Y|5|fpm:master|php-fpm 8.3|/etc/php/8.3/fpm/php-fpm.conf|running|g|ver=8.3¦conf=/etc/php/8.3/fpm/php-fpm.conf¦bin=/usr/sbin/php-fpm8.3¦svc=systemd¦unit=php8.3-fpm¦boot=enabled¦pid=812¦run=running¦test=ok|/etc/php/8.3/fpm/php-fpm.conf
Y|5|fpm:pool|www (8.3)|/etc/php/8.3/fpm/pool.d/www.conf|5 of 5 busy|r|ver=8.3¦file=/etc/php/8.3/fpm/pool.d/www.conf¦pool=www¦user=www-data¦listen=/run/php/php8.3-fpm.sock¦pm=dynamic¦pm.max_children=5¦pm.start_servers=2¦pm.status_path=/status¦slowlog=/var/log/php-slow.log¦accepted_conn=120331¦listen_queue=12¦active_processes=5¦total_processes=5¦max_children_reached=44¦slow_requests=3|dynamic · /run/php/php8.3-fpm.sock
Y|5|fpm:pool|tcp (8.3)|/etc/php/8.3/fpm/pool.d/tcp.conf|status off|d|ver=8.3¦pool=tcp¦listen=127.0.0.1:9100¦pm=ondemand¦pm.max_children=50|ondemand · 127.0.0.1:9100
EOF
}

frames_states() {
	printf '%s\n' sites disabled broken backends down config logs server fpm pool traefik search noresults help settings missing loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' toast empty container journal
}

frames_deep() { printf '%s\n' sites backends pool help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	BK=apache
	case $st in backends | down) BK=haproxy SHEET=1 ;; traefik) BK=traefik ;; empty) BK=caddy ;; esac
	fr_rows
	case $st in
	disabled) SEL=1 ;;
	broken) SEL=2 ;;
	down) SEL=1 ;;
	config | compact) SHEET=2 SEL=1 ;;
	logs) SHEET=3 ;;
	journal) SHEET=3 SEL=2 ;;
	server) SHEET=4 ;;
	fpm) SHEET=5 ;;
	pool) SHEET=5 SEL=1 ;;
	search) SEARCHING=1 QUERY="shop" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	missing) scan_apply </dev/null ;;
	container) scan_apply <<<$'F|traefik_box|1\nF|apache_box|1' ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="reading the proxies…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="reading the proxies…" ;;
	toast) TOAST="nothing changed: the config test fails (it failed before this change too), and the old file is back" TOASTC=$RE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	[[ $st == compact ]] && DENSITY=compact
	build_list
	return 0
}
