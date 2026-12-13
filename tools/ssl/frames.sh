# frames.sh — the ssl tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the Linux
# set is fed through scan_apply exactly as scan_job output would be (the
# X/P/S/Y/J/N/B/Z/O/T lines), and nothing here runs certbot, acme.sh,
# openssl or writes a file. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SSL MANAGER"
	TUI_DWG="SSL-004"
	SUDO=""
	return 0
}

fr_ssl_reset() {
	LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
	LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
	PV_SAVED=() PV_HASINI=()
	ACCT_NAMES=" "
	SU_ID=()
	OSSL=pending OSSL_VER=""
	CB_VER="" AC_BIN="" AC_VER=""
	TODAY_UI=""
	SCHED="" SCHED_UNIT=""
	AC_CRON=off LEGACY=off
	NEXP=0
	CNT=(0 0 0)
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# One host with both engines: a certbot site (90d), an acme.sh EC wildcard
# on GoDaddy DNS (83d), a manual-DNS acme.sh cert (12d), a shop cert due in
# 9 days, an expired one with autorenew off, a root-only one, a missing
# one and a long-named one. GoDaddy's key is saved with its certbot ini,
# Cloudflare's token is only partly saved, DigitalOcean's is fully saved.
fr_ssl_linux() {
	fr_ssl_reset
	scan_apply <<'EOF'
O|OpenSSL 3.5.0 8 Jul 2025
B|4.0.0
Z|/home/dev/.acme.sh/acme.sh|3.1.0
T|2026-12-13
X|certbot|example.com|example.com||dns:cloudflare|/etc/nginx/conf.d|/etc/letsencrypt/live/example.com/fullchain.pem|example.com,www.example.com|ok|1|Let's Encrypt|2027-01-11|systemctl reload nginx|/etc/letsencrypt/live/example.com/privkey.pem|example.com|Let's Encrypt Authority X3|2025-12-13|2026-03-13|90|RSA|2048|0|1|9f2c41aa07d34e88b5c01d2f6a93b8e4c5d60718293a4b5c6d7e8f90a1b2c3d4e5f6|example.com, www.example.com
X|acme|*.example.com|example.com|_ecc|dns:godaddy||/home/dev/.acme.sh/example.com_ecc/fullchain.cer|*.example.com,example.com|ok|1|Let's Encrypt|2027-01-05|/usr/local/bin/reload-nginx.sh|/home/dev/.acme.sh/example.com_ecc/example.com.key|*.example.com|Let's Encrypt Authority X3|2025-12-13|2026-03-13|83|EC|256|0|1|aa10c93bb17be4f28d4902a3b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f|*.example.com, example.com
X|acme|manual.example.org|manual.example.org|_ecc|dns:manual||/home/dev/.acme.sh/manual.example.org_ecc/fullchain.cer|manual.example.org|ok|2|Let's Encrypt|2026-12-27||/home/dev/.acme.sh/manual.example.org_ecc/manual.example.org.key|manual.example.org|Let's Encrypt Authority X3|2025-12-13|2025-12-25|12|EC|256|0|1|bb21d84cc28cf503e9a6b7c8d4902a3b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d|manual.example.org
X|certbot|shop.example.net|shop.example.net||webroot|/srv/www/shop|/etc/letsencrypt/live/shop.example.net/fullchain.pem|shop.example.net|ok|1|Let's Encrypt|2026-12-23|systemctl reload nginx|/etc/letsencrypt/live/shop.example.net/privkey.pem|shop.example.net|Let's Encrypt Authority X3|2025-12-13|2025-12-22|9|RSA|2048|0|1|cc32e95dd39d91604f17c8d4902a3b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e|shop.example.net
X|certbot|old.example.com|old.example.com||nginx|/var/www/old|/etc/letsencrypt/live/old.example.com/fullchain.pem|old.example.com|ok|0|Let's Encrypt|||/etc/letsencrypt/live/old.example.com/privkey.pem|old.example.com|Let's Encrypt Authority X3|2025-11-15|2025-11-29|-14|RSA|1024|0|1|dd43f06ee40a27051608293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8|old.example.com
X|acme|rootonly.example.io|rootonly.example.io|_ecc|webroot||/root/.acme.sh/rootonly.example.io_ecc/fullchain.cer|rootonly.example.io,api.rootonly.example.io|noread|1|Let's Encrypt|||/root/.acme.sh/rootonly.example.io_ecc/rootonly.example.io.key|
X|certbot|gone.example.com|gone.example.com|||||missing|1|Let's Encrypt|||/etc/letsencrypt/live/gone.example.com/privkey.pem|
X|certbot|very-long-certificate-name-for-clipping.example.com|very-long-certificate-name-for-clipping.example.com||dns:route53|/srv/www/long|/etc/letsencrypt/live/very-long-certificate-name-for-clipping.example.com/fullchain.pem|very-long-certificate-name-for-clipping.example.com|ok|1|Let's Encrypt|2027-07-01||/etc/letsencrypt/live/very-long-certificate-name-for-clipping.example.com/privkey.pem|very-long-certificate-name-for-clipping.example.com|Let's Encrypt Authority X3|2025-12-13|2027-07-01|200|RSA|3072|0|1|ee54f17ff50be31627384902a3b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f|very-long-certificate-name-for-clipping.example.com
P|0|2|1
P|1|1|0
P|2|2|1
S|timer enabled|certbot.timer
Y|on
J|on
N|GD_Key
N|GD_Secret
N|CF_Token
N|DO_API_KEY
EOF
	return 0
}

frames_states() {
	printf '%s\n' certs dns setup search noresults help settings pending \
		empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' certacme certwarn certsoon certexp certnoread certmissing \
		certlong pvsaved pvpart pvini pvroute pvnoplugin setupsched \
		setupacme setupcron setuplegacy setupnone setupacmiss noeng end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. certs carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' certs help
}

fr_ssl_pick() { # f_idx value : select the row holding it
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
	fr_ssl_linux

	case $st in
	certs | certacme | certwarn | certsoon | certexp | certnoread | certmissing | certlong) SHEET=0 ;;
	dns | pvsaved | pvpart | pvini | pvroute | pvnoplugin) SHEET=1 ;;
	setup | setupsched | setupacme | setupcron | setuplegacy) SHEET=2 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="shop"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-cert"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_ssl_reset
		LOADED=0
		;;
	empty)
		LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
		LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
		NEXP=0
		CNT=(0 "${#PV_ID[@]}" "${#SU_ID[@]}")
		;;
	noeng)
		LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
		LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
		CB_VER="" AC_BIN="" AC_VER=""
		NEXP=0
		;;
	toast)
		TOAST="✔ example.com renewed (91 days)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading certificates…"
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
		SHEET=2
		CB_VER=""
		AC_BIN=""
		AC_VER=""
		SCHED=""
		SCHED_UNIT=""
		AC_CRON=off
		LEGACY=off
		;;
	setupacmiss)
		SHEET=2
		AC_BIN=""
		AC_VER=""
		AC_CRON=off
		;;
	end) SHEET=0 ;;
	esac

	build_list

	case $st in
	certacme) fr_ssl_pick 1 ;;
	certwarn) fr_ssl_pick 2 ;;
	certsoon) fr_ssl_pick 3 ;;
	certexp) fr_ssl_pick 4 ;;
	certnoread) fr_ssl_pick 5 ;;
	certmissing) fr_ssl_pick 6 ;;
	certlong) fr_ssl_pick 7 ;;
	pvsaved) fr_ssl_pick 0 ;;
	pvpart) fr_ssl_pick 1 ;;
	pvini) fr_ssl_pick 2 ;;
	pvroute) fr_ssl_pick 3 ;;
	pvnoplugin) fr_ssl_pick 4 ;;
	setupsched) fr_ssl_pick 1 ;;
	setupacme) fr_ssl_pick 2 ;;
	setupcron) fr_ssl_pick 3 ;;
	setuplegacy) fr_ssl_pick 4 ;;
	setupacmiss) fr_ssl_pick 2 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
