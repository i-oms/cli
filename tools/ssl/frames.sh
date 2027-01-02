# frames.sh — the ssl tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the Linux
# set is fed through scan_apply exactly as scan_job output would be (the
# X/P/S/Y/J/N/B/Z/O/T/K/H/G/I/C/W lines), and nothing here runs certbot, acme.sh,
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
	LE_USE=() LE_HT=() LE_HS=() LE_HR=()
	IV_PATH=() IV_ST=() IV_FMT=() IV_KEY=() IV_KEYF=() IV_USE=() IV_REC=() INV_W=()
	CR_T=() CR_CA=() CR_SER=() CR_NAME=() CR_FILE=() CR_ST=() CR_RV=() CR_WHY=()
	CR_KEY=() CR_KEYF=() CR_CRL=() CR_CRLD=() CR_LIM=() CR_REC=()
	PV_SAVED=() PV_HASINI=()
	ACCT_NAMES=" "
	SU_ID=()
	OSSL=pending OSSL_VER=""
	CB_VER="" AC_BIN="" AC_VER=""
	TODAY_UI=""
	SCHED="" SCHED_UNIT=""
	AC_CRON=off LEGACY=off
	NEXP=0
	CNT=(0 0 0 0 0)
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
K|certbot
H|example.com|2026-12-10 03:12:44|ok|
H|shop.example.net|2026-12-12 03:12:51|fail|203.0.113.9: Fetching http://shop.example.net/.well-known/acme-challenge/***: Timeout during connect (likely firewall problem)
G|0|nginx /etc/nginx/conf.d/example.conf
I|/etc/haproxy/certs/site.pem|ok|pem|match|/etc/haproxy/certs/site.pem|haproxy /etc/haproxy/haproxy.cfg|api.example.com|Sectigo RSA Domain Validation Secure Server CA|2026-01-10|2027-01-10|28|RSA|2048|0|1|aa54f17ff50be31627384902a3b5c6d7|api.example.com, www.api.example.com
I|/etc/nginx/ssl/mail.crt|ok|pem|differs|/etc/nginx/ssl/mail.key|nginx /etc/nginx/conf.d/mail.conf	apache /etc/apache2/sites-enabled/mail.conf|mail.example.com|R11|2026-11-01|2027-06-01|170|EC|256|0|1|bb54f17ff50be31627384902a3b5c6d7|mail.example.com
I|/etc/nginx/ssl/gone.pem|missing|||/etc/nginx/ssl/gone.key|nginx /etc/nginx/conf.d/gone.conf|
I|/etc/ssl/old-internal-name-that-is-rather-long.pem|ok|pem|encrypted|/etc/ssl/private/old-internal-name-that-is-rather-long.key||intranet.example.com|intranet.example.com|2020-01-01|2021-01-01|-2172|RSA|1024|0|1|cc54f17ff50be31627384902a3b5c6d7|
I|/srv/certs/backup.p12|locked|pfx||||
I|/srv/certs/new.example.com.csr|request|csr|match|/srv/certs/new.example.com.key||new.example.com|||||RSA|2048|0|0||new.example.com,www.new.example.com
C|ca|internal||Example internal CA|/srv/cli/tools/ssl/certs/ca/internal/ca.crt|ok|||locked|/srv/cli/tools/ssl/certs/ca/internal/ca.key|2026-12-30|17|internal.example 10.0.0.0/8|Example internal CA|Example internal CA|2026-01-01|2035-12-30|3300|EC|384|1|1|dd54f17ff50be31627384902a3b5c6d7|
C|client|internal|4F1A22B3C4D5E6F708192A3B4C5D6E7F|alice@example.com|/srv/cli/tools/ssl/certs/ca/internal/certs/alice-example.com-4F1A22B3.crt|ok||||/srv/cli/tools/ssl/certs/ca/internal/certs/alice-example.com-4F1A22B3.key||||alice@example.com|Example internal CA|2026-12-01|2027-12-01|353|EC|256|0|0|ee54f17ff50be31627384902a3b5c6d7|email:alice@example.com
C|client|internal|5F1A22B3C4D5E6F708192A3B4C5D6E7F|old laptop of bob|/srv/cli/tools/ssl/certs/ca/internal/certs/old-laptop-of-bob-5F1A22B3.crt|revoked|2026-12-10|keyCompromise|||||||old laptop of bob|Example internal CA|2026-06-01|2027-06-01|170|RSA|2048|0|0|ff54f17ff50be31627384902a3b5c6d7|
C|server|internal|6F1A22B3C4D5E6F708192A3B4C5D6E7F|a-rather-long-host-name-for-clipping.internal.example|/srv/cli/tools/ssl/certs/ca/internal/certs/a-rather-long-host-name-for-clipping.internal.example-6F1A22B3.crt|ok||||/srv/cli/tools/ssl/certs/ca/internal/certs/a-rather-long-host-name-for-clipping.internal.example-6F1A22B3.key||||a-rather-long-host-name-for-clipping.internal.example|Example internal CA|2026-01-01|2026-12-20|7|EC|256|0|0|ab54f17ff50be31627384902a3b5c6d7|a-rather-long-host-name-for-clipping.internal.example,10.0.0.5
C|ca|plain||Lab CA|/srv/cli/tools/ssl/certs/ca/plain/ca.crt|ok|||plain|/srv/cli/tools/ssl/certs/ca/plain/ca.key||||Lab CA|Lab CA|2017-01-01|2027-02-01|50|RSA|3072|1|1|bc54f17ff50be31627384902a3b5c6d7|
W|not searched, no permission: /etc/ssl/private
EOF
	return 0
}

frames_states() {
	printf '%s\n' certs dns setup inventory ca search noresults help settings pending \
		empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' certacme certwarn certsoon certexp certnoread certmissing \
		certlong invdiffers invmissing invunused invlocked invrequest invempty caclient carevoked calong caplain caempty pvsaved pvpart pvini pvroute pvnoplugin setupsched \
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
	inventory | invdiffers | invmissing | invunused | invlocked | invrequest) SHEET=3 ;;
	ca | caclient | carevoked | calong | caplain) SHEET=4 ;;
	caempty)
		SHEET=4
		CR_T=()
		CNT[4]=0
		;;
	invempty)
		SHEET=3
		IV_PATH=()
		CNT[3]=0
		;;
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
		CNT=(0 "${#PV_ID[@]}" "${#SU_ID[@]}" 0 0)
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
	invdiffers) fr_ssl_pick 1 ;;
	invmissing) fr_ssl_pick 2 ;;
	invunused) fr_ssl_pick 3 ;;
	invlocked) fr_ssl_pick 4 ;;
	invrequest) fr_ssl_pick 5 ;;
	caclient) fr_ssl_pick 1 ;;
	carevoked) fr_ssl_pick 2 ;;
	calong) fr_ssl_pick 3 ;;
	caplain) fr_ssl_pick 4 ;;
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
