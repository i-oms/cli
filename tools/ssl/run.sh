#!/usr/bin/env bash
# ============================================================================
#  SSL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Let's Encrypt (acme.sh: ZeroSSL too), certificates of other CAs, and your own CA.
#  Sheets 01 certs (certbot, acme.sh)  02 dns (provider API keys)  03 setup (renewal)
#         04 inventory (every other certificate and request)  05 ca (your own CA)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  details · set the key · run the setup step · inspect
#         i new certificate (wildcard: DNS API key or manual TXT records)
#         R renew  E change domains  I install + reload hook  A auto-renew
#         T dry run / test the API key  X revoke  d delete / forget the key
#         C request (CSR) for a commercial CA  I install what it sent (inventory)
#         F other format: PFX, PEM, DER  ca sheet: i new, X revoke, R write the CRL
#         v inspect the row  V inspect a file or host:port  L renewal history
#         r refresh  / find  ? help  s settings  1-5 sheets  q quit (toolbox: q / b back)
#  Flags  -l / --list [--json]  plain tables, or JSON; --check; -h / --help
#  Needs  certbot (via sudo) or acme.sh (as you); openssl to read certificates; curl
#  Store  API keys: ~/.acme.sh/account.conf, /etc/letsencrypt/<provider>.ini
#         your own CA: certs/ca beside this script (SSL_CA_DIR)
#  Env    CERTBOT_DIR (default /etc/letsencrypt)  ACME_HOME (default ~/.acme.sh)
#         SSL_ROOTS (your folders, default roots.conf)  SSL_ETC (default /etc)
#         Deletes, revokes and every certbot / acme.sh change ask first.
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "SSL Manager needs bash."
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
LE_DIR=${CERTBOT_DIR:-/etc/letsencrypt}
ACME_HOME=${ACME_HOME:-${LE_WORKING_DIR:-${HOME:-}/.acme.sh}}
ACME_HOME=${ACME_HOME%/}
ACCT="" # lib/dnskeys.sh
CB_LOG_DIR=${CERTBOT_LOGS:-/var/log/letsencrypt}
CA_HOME=${SSL_CA_DIR:-$SCRIPT_DIR/certs/ca} # the own CA; git-ignored with the rest of certs/
CA_HOME=${CA_HOME%/}
ROOTS_FILE=${SSL_ROOTS:-$SCRIPT_DIR/roots.conf} # folders the user added to the inventory
# Where the configuration of the web servers and the usual certificate folders are.
ETCS=(/etc /usr/local/etc /opt/homebrew/etc)
[[ -n ${SSL_ETC:-} ]] && ETCS=("${SSL_ETC%/}")
# The inventory stops there and says so.
INV_MAX=300 INV_SECS=15 X_SECS=10
[[ ${SSL_INV_MAX:-} =~ ^[0-9]{1,5}$ ]] && INV_MAX=$((10#$SSL_INV_MAX))
[[ ${SSL_INV_SECS:-} =~ ^[0-9]{1,4}$ ]] && INV_SECS=$((10#$SSL_INV_SECS))

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() { shift && "$@"; }
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh" # nt_ip4 / nt_ip6, for inspect
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
WF_LIB="${SCRIPT_DIR}/../../lib/files.sh" # backup and replace, for an installed certificate
# shellcheck source=../../lib/files.sh
[[ -r $WF_LIB ]] && . "$WF_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

# The DNS providers and their saved keys (lib/dnskeys.sh, shared with the dns
# tool). A lone copy of this folder lists its certificates without them.
DN_LIB="${SCRIPT_DIR}/../../lib/dnskeys.sh"
# shellcheck source=../../lib/dnskeys.sh
if [[ -r $DN_LIB ]]; then . "$DN_LIB"; else PV_ID=(); fi
[[ -n ${_DNSKEYS_LIB_LOADED:-} ]] || pv_of_api() { return 1; }

TOOLBOX_VERSION=dev
# Scheduler helpers (lib/sched.sh): only to find and remove the daily job the
# old self-signed auto-renew installed (SETUP sheet).
SC_LIB="${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/sched.sh
[[ -r $SC_LIB ]] && . "$SC_LIB"
# Calendar arithmetic (lib/dates.sh, shared with the users tool). The scan
# needs it even in a lone copy of this folder, so a copy of dt_civil is
# defined only when the library is missing (the `[[` prefix keeps
# check-theme from counting it, like the agents tool's on_windows fallback).
DT_LIB="${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/dates.sh
[[ -r $DT_LIB ]] && . "$DT_LIB"
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_civil() { # y m d -> CIV (lone-folder fallback; lib/dates.sh is the source)
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy
	((m <= 2)) && y=$((y - 1))
	if ((y >= 0)); then era=$((y / 400)); else era=$(((y - 399) / 400)); fi
	yoe=$((y - era * 400))
	if ((m > 2)); then doy=$(((153 * (m - 3) + 2) / 5 + d - 1)); else doy=$(((153 * (m + 9) + 2) / 5 + d - 1)); fi
	CIV=$((era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468))
}
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- openssl access ------------------------------------------------------------
# In Git Bash `openssl` is usually the native /mingw64/bin/openssl.exe: it
# cannot read /c/... paths, so path conversion is off and files go in on stdin.
ossl() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' openssl "$@"; }
# needs_sudo / as_root come from lib/tui.sh ("Privilege helpers"); main
# calls pick_sudo. Nothing on the --list path elevates.

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 certs  1 dns  2 setup  3 inventory  4 ca
SHEET=0
SEL_MEM=(0 0 0 0 0)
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
TUI_NAME="SSL Manager"
SUBTITLE="Let's Encrypt: certbot, acme.sh, DNS API keys"
SHEET_FULL=(CERTS DNS SETUP INVENTORY CA)
SHEET_ABBR=(CERT DNS SET INV CA)
SHEET_COUNTED=(1 1 0 1 1)
MARKS=" "
NMARK=0
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="details"

LOADED=0
OSSL=pending # pending | ok | missing
OSSL_VER=""
CB_VER="" # certbot version; "" = not installed
AC_BIN="" # acme.sh path; "" = not installed
AC_VER=""
TODAY_UI=""
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
NEXP=0
CNT=(0 0 0 0 0)
SCHED="" SCHED_UNIT="" # certbot's renewal scheduler
AC_CRON=off            # acme.sh's cron job: on | off | na
LEGACY=off             # the old self-signed daily job: on | off
AR_TASK=cli-toolbox-ssl-autorenew
LE_WORD="Let's Encrypt"

# One certificate record = 11 fields joined by "|":
#   cn | issuer cn | from | until | days left | key alg | bits | self | ca | sha256 | sans
# One certificate row (both engines):
LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
LE_USE=() LE_HT=() LE_HS=() LE_HR=() # configurations that name it; its newest event in the log: time, ok|fail, reason
IV_PATH=() IV_ST=() IV_FMT=() IV_KEY=() IV_KEYF=() IV_USE=() IV_REC=() INV_W=()
# The own CA: a CA, then what it issued. CR_CRL.. (until, days), CR_LIM: of a CA only.
CR_T=() CR_CA=() CR_SER=() CR_NAME=() CR_FILE=() CR_ST=() CR_RV=() CR_WHY=()
CR_KEY=() CR_KEYF=() CR_CRL=() CR_CRLD=() CR_LIM=() CR_REC=()
PV_SAVED=()  # per provider: 2 all required variables saved for acme.sh, 1 some, 0 none
PV_HASINI=() # per provider: 1 when the certbot credentials file exists
SU_ID=()     # setup rows: certbot cbsched acme accron legacy

DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Parsing (job side; forks are fine here) ------------------------------------
month_no() { # Jan..Dec -> MN; 1 when unknown
	case $1 in
	Jan) MN=1 ;; Feb) MN=2 ;; Mar) MN=3 ;; Apr) MN=4 ;; May) MN=5 ;; Jun) MN=6 ;;
	Jul) MN=7 ;; Aug) MN=8 ;; Sep) MN=9 ;; Oct) MN=10 ;; Nov) MN=11 ;; Dec) MN=12 ;;
	*) return 1 ;;
	esac
}

cert_date() { # "Jan  2 03:04:05 2027 GMT" -> DAYN (epoch days), ISO (2027-01-02)
	local mon day t yr
	read -r mon day t yr _ <<<"$1"
	month_no "$mon" || return 1
	[[ $day =~ ^[0-9]+$ && $yr =~ ^[0-9][0-9][0-9][0-9]$ ]] || return 1
	dt_civil "$yr" "$MN" "$day"
	DAYN=$CIV
	printf -v ISO '%04d-%02d-%02d' "$((10#$yr))" "$MN" "$((10#$day))"
}

cn_of() { # DN text -> CNV (CN, else O, else the text), both "CN = x" and "CN=x"
	local s=$1 v="" re='(^|[,+/])[[:space:]]*CN ?= ?([^,]*)'
	if [[ $s =~ $re ]]; then
		CNV=${BASH_REMATCH[2]//|/}
		CNV=${CNV%%/*}
		return
	fi
	case $s in
	*"CN = "*) v=${s##*CN = } ;;
	*"CN="*) v=${s##*CN=} ;;
	*"O = "*) v=${s##*O = } ;;
	*"O="*) v=${s##*O=} ;;
	*) v=$s ;;
	esac
	v=${v%%,*}
	v=${v%%/*}
	while [[ $v == " "* ]]; do v=${v# }; done
	CNV=${v//|/}
}

# Parse `openssl x509 -noout -fingerprint -sha256 -text` (stdin) -> CF, the
# 11-field record. The markers are shared by OpenSSL 1.1/3.x and LibreSSL.
# The first match counts: an extension further down may hold any text at all.
# What the record has no room for goes to PX_*.
parse_x509() { # today-days
	local line next="" subj="" iss="" nb="" na="" alg="" bits="" ca=0 fp="" sans="" self=0
	local from="" until="" days=""
	PX_SIG="" PX_SER="" PX_SKI="" PX_AKI="" PX_OCSP="" PX_AIA="" PX_MUST=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $next in
		san) [[ -n $sans ]] || sans=$line ;;
		ski) [[ -n $PX_SKI ]] || PX_SKI=${line//[!0-9A-Fa-f]/} ;;
		aki)
			line=${line#*keyid:}
			[[ -n $PX_AKI || $line == *[!0-9A-Fa-f:\ ]* ]] || PX_AKI=${line//[!0-9A-Fa-f]/}
			;;
		esac
		[[ -n $next ]] && next="" && continue
		case $line in
		*Fingerprint=*) [[ -n $fp ]] || fp=${line#*=} ;;
		serial=*) [[ -n $PX_SER ]] || PX_SER=${line#serial=} ;;
		*"Public Key Algorithm:"*) [[ -z $alg ]] && alg=${line#*: } ;;
		*"Signature Algorithm:"*) [[ -n $PX_SIG ]] || PX_SIG=${line#*: } ;;
		*"Subject Key Identifier"*) next=ski ;;
		*"Authority Key Identifier"*) next=aki ;;
		*"OCSP - URI:"*) [[ -n $PX_OCSP ]] || PX_OCSP=${line#*URI:} ;;
		*"CA Issuers - URI:"*) [[ -n $PX_AIA ]] || PX_AIA=${line#*URI:} ;;
		*status_request*) PX_MUST=1 ;;
		*"Issuer:"*) [[ -z $iss ]] && iss=${line#*Issuer:} ;;
		*"Subject:"*) [[ -z $subj ]] && subj=${line#*Subject:} ;;
		*"Not Before"*) [[ -z $nb ]] && nb=${line#*: } ;;
		*"Not After"*) [[ -z $na ]] && na=${line#*: } ;;
		*" bit)"*)
			if [[ -z $bits ]]; then
				bits=${line##*(}
				bits=${bits%% bit)*}
			fi
			;;
		*"Subject Alternative Name"*) next=san ;;
		*"CA:TRUE"*) ca=1 ;;
		esac
	done
	[[ -n $na || -n $subj ]] || return 1
	[[ $subj == "$iss" ]] && self=1
	PX_SUBJ=${subj# } PX_ISS=${iss# }
	cn_of "$subj"
	local cn=$CNV
	cn_of "$iss"
	local icn=$CNV
	if cert_date "$nb"; then from=$ISO; fi
	if cert_date "$na"; then
		until=$ISO
		[[ -n ${1:-} ]] && days=$((DAYN - $1))
	fi
	case $alg in
	rsaEncryption) alg=RSA ;;
	id-ecPublicKey) alg=EC ;;
	ED25519) alg=Ed25519 ;;
	ED448) alg=Ed448 ;;
	esac
	while [[ $sans == " "* ]]; do sans=${sans# }; done
	sans=${sans//DNS:/}
	sans=${sans//IP Address:/}
	sans=${sans//, /,}
	sans=${sans//|/}
	fp=${fp//|/}
	sans=${sans//[[:cntrl:]]/?} cn=${cn//[[:cntrl:]]/?} icn=${icn//[[:cntrl:]]/?}
	CF="${cn}|${icn}|${from}|${until}|${days}|${alg//|/}|${bits}|${self}|${ca}|${fp}|${sans}"
}

cert_fields() { # file today-days -> CF; 1 when not a readable certificate
	local out
	out=$(ossl x509 -noout -fingerprint -sha256 -text <"$1" 2>/dev/null) || return 1
	parse_x509 "$2" <<EOF
$out
EOF
}

today_days() { # -> TODAY (epoch days, UTC)
	local y m d
	read -r y m d <<EOF
$(date -u '+%Y %m %d' 2>/dev/null)
EOF
	TODAY=""
	[[ $y =~ ^[0-9]+$ ]] || return 1
	dt_civil "$y" "$m" "$d"
	TODAY=$CIV
}

is_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

acme_find() { # -> AC_BIN ("" when acme.sh is not installed)
	AC_BIN=""
	if [[ -f $ACME_HOME/acme.sh ]]; then
		AC_BIN="$ACME_HOME/acme.sh"
	elif command -v acme.sh >/dev/null 2>&1; then
		AC_BIN=$(command -v acme.sh)
	fi
}

meth_acme() { # Le_Webroot value -> MT (method words)
	local w=${1%%,*}
	case $w in
	dns) MT="dns:manual" ;;
	dns_*)
		if pv_of_api "$w"; then MT="dns:${PV_ID[$PVI]}"; else MT="dns:${w#dns_}"; fi
		;;
	no) MT=standalone ;;
	nginx*) MT=nginx ;;
	apache*) MT=apache ;;
	"") MT="?" ;;
	*) MT=webroot ;;
	esac
}

b64_dec() { # acme.sh's __ACME_BASE64__START_…_END_ -> B64 (plain when not encoded)
	B64=$1
	case $1 in
	__ACME_BASE64__START_*__ACME_BASE64__END_)
		B64=${1#__ACME_BASE64__START_}
		B64=${B64%__ACME_BASE64__END_}
		B64=$(printf '%s' "$B64" | ossl base64 -d -A 2>/dev/null)
		;;
	esac
}

# Phase 1 (one background job). Prints for scan_apply:
#   O|OpenSSL 3.5.7  or  E|        openssl (only for expiry dates)
#   B|2.11.0                       certbot found
#   Z|/path/acme.sh|v3.1.1         acme.sh found
#   T|<epoch days>
#   X|eng|name|dir|ecc|method|installed|cert|domains|st|auto|ca|next|hook|keyfile|<record>
#   P|index|saved|ini              provider credentials (no values)
#   S|sched|unit  Y|on/off/na  J|on/off
#   G| I| W|                       inv_scan (not with SCAN_LITE=1)
#   C|ca/server/client|ca id|serial|name|file|ok/revoked|date|reason|key state|key file|crl until|crl days|limits|<record>
#   H|name|time|ok/fail|reason     newest renewal in an engine's log, after K|certbot or K|acme
SCAN_LITE=0
scan_job() {
	prog_total 4
	J_D1=() J_D2=() J_IN=() J_FP=() # cert_facts may have left its own entry
	local have=1 v t nm f k line inmap st auto cert auth inst doms pref srv hook ecc d base
	local w alt api keyl nxt rk rf rl cbv="" rbe
	if ! command -v openssl >/dev/null 2>&1; then
		have=0
		printf 'E|\n'
	else
		v=$(ossl version 2>/dev/null)
		v=${v%$'\r'}
		read -r nm t _ <<EOF
$v
EOF
		printf 'O|%s %s\n' "${nm:-openssl}" "$t"
	fi
	if command -v certbot >/dev/null 2>&1; then
		v=$(certbot --version 2>&1)
		v=${v%%$'\n'*}
		v=${v%$'\r'}
		cbv=${v##* }
		printf 'B|%s\n' "$cbv"
	fi
	acme_find
	if [[ -n $AC_BIN ]]; then
		v=""
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ $line == v[0-9]* ]] && v=$line
		done <<EOF
$("$AC_BIN" --version 2>/dev/null)
EOF
		printf 'Z|%s|%s\n' "$AC_BIN" "${v:-?}"
	fi
	today_days
	printf 'T|%s\n' "$TODAY"
	local restore=0
	shopt -q nullglob || {
		shopt -s nullglob
		restore=1
	}
	# certbot: one renewal conf per certificate.
	prog_step
	for f in "$LE_DIR"/renewal/*.conf; do
		[[ -r $f ]] || continue
		nm=${f##*/}
		nm=${nm%.conf}
		cert="" auth="" inst="" doms="" inmap=0 auto=1 pref="" srv="" hook="" rbe="" NX=""
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			"[[webroot_map]]") inmap=1 ;;
			"["*) inmap=0 ;;
			*" = "*)
				k=${line%% = *}
				v=${line#* = }
				[[ $k == renew_before_expiry ]] && rbe=$v # stands above [renewalparams]
				if ((inmap)); then
					doms+="${doms:+,}$k"
				else
					case $k in
					cert) cert=$v ;;
					authenticator) auth=$v ;;
					installer) inst=$v ;;
					pref_challs) pref=$v ;;
					server) srv=$v ;;
					renew_hook) hook=$v ;;
					autorenew) case $v in [Ff]alse | 0 | [Nn]o | [Oo]ff) auto=0 ;; esac ;;
					esac
				fi
				;;
			esac
		done <"$f"
		case $auth in
		manual) if [[ $pref == *http* ]]; then MT="manual http"; else MT="dns:manual"; fi ;;
		dns-*) MT="dns:${auth#dns-}" ;;
		"") MT="?" ;;
		*) MT=$auth ;;
		esac
		[[ $MT == "dns:manual" || $MT == "manual http" ]] && ((auto)) && auto=2
		case $srv in
		*staging*) srv=staging ;;
		"" | *letsencrypt*) srv="Let's Encrypt" ;;
		*) srv=${srv#*://} srv=${srv%%/*} ;;
		esac
		[[ -z $cert ]] && cert="$LE_DIR/live/$nm/cert.pem"
		st=missing CF=""
		if [[ -r $cert ]]; then
			st=noread
			((have)) && cert_fields "$cert" "$TODAY" && st=ok
		elif [[ -e $cert || -d ${cert%/*} || -d $LE_DIR/live ]]; then
			st=noread
		fi
		[[ $inst == None ]] && inst=""
		[[ -n $inst ]] && inst="$inst (certbot)"
		if [[ -n $cbv && $st == ok && $auto == 1 ]]; then
			rec_split "$CF"
			cb_next "$cbv" "$CUR_FROM" "$CUR_UNTIL" "$rbe"
		fi
		j_add certbot "$nm" "" "" "$CF"
		printf 'X|certbot|%s||0|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$nm" "$MT" "${inst//|/!}" "${cert//|/!}" \
			"$doms" "$st" "$auto" "$srv" "$NX" "${hook//|/!}" "${cert%/*}/privkey.pem" "$CF"
	done
	# acme.sh: <home>/<domain>[_ecc]/<domain>.conf per certificate.
	prog_step
	if [[ -n $ACME_HOME && -d $ACME_HOME ]]; then
		for d in "$ACME_HOME"/*/; do
			base=${d%/}
			base=${base##*/}
			case $base in ca | deploy | dnsapi | notify | http.header) continue ;; esac
			ecc=0
			nm=$base
			if [[ $nm == *_ecc ]]; then
				ecc=1
				nm=${nm%_ecc}
			fi
			f="$d$nm.conf"
			[[ -f $f && -r $f ]] || continue
			w="" alt="" api="" keyl="" nxt="" rk="" rf="" rl=""
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				[[ $line == Le_*=* ]] || continue
				k=${line%%=*}
				v=${line#*=}
				v=${v#\'}
				v=${v%\'}
				case $k in
				Le_Alt) alt=$v ;;
				Le_Webroot) w=$v ;;
				Le_API) api=$v ;;
				Le_Keylength) keyl=$v ;;
				Le_NextRenewTimeStr) nxt=$v ;;
				Le_RealFullChainPath) rf=$v ;;
				Le_RealKeyPath) rk=$v ;;
				Le_ReloadCmd) rl=$v ;;
				esac
			done <"$f"
			[[ $keyl == ec-* ]] && ecc=1
			meth_acme "$w"
			auto=1
			[[ $MT == "dns:manual" ]] && auto=2
			doms=$nm
			[[ -n $alt && $alt != no ]] && doms+=",$alt"
			case $api in
			*staging*) api=staging ;;
			"" | *letsencrypt*) api="Let's Encrypt" ;;
			*) api=${api#*://} api=${api%%/*} ;;
			esac
			[[ -n $rl ]] && b64_dec "$rl" && rl=$B64
			[[ $nxt == *T* ]] && nxt=${nxt%%T*}
			cert="$d$nm.cer"
			st=missing CF=""
			if [[ -r $cert ]]; then
				st=noread
				((have)) && cert_fields "$cert" "$TODAY" && st=ok
			fi
			j_add acme "$nm" "$base" "$rf" "$CF"
			printf 'X|acme|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$nm" "$base" "$ecc" "$MT" "${rf//|/!}" \
				"${cert//|/!}" "$doms" "$st" "$auto" "$api" "$nxt" "${rl//|/!}" "${rk:-$d$nm.key}" "$CF"
		done
	fi
	# Provider credentials: names only, never values.
	local i n req got ini x
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		req=0 got=0
		for x in ${PV_VARS[$i]}; do
			[[ $x == *\? ]] && continue
			x=${x#+}
			req=$((req + 1))
			acct_get "$x" && got=$((got + 1))
		done
		for x in ${PV_VARS[$i]}; do
			x=${x#+}
			x=${x%\?}
			acct_get "$x" && printf 'N|%s\n' "$x"
		done
		n=0
		((got > 0)) && n=1
		((req > 0 && got == req)) && n=2
		ini=0
		[[ ${PV_CB[$i]} != - && -e $LE_DIR/${PV_ID[$i]}.ini ]] && ini=1
		printf 'P|%s|%s|%s\n' "$i" "$n" "$ini"
	done
	((restore)) && shopt -u nullglob
	# Renewal schedulers.
	if command -v certbot >/dev/null 2>&1; then
		cb_sched
		printf 'S|%s|%s\n' "$SCHED" "$SCHED_UNIT"
	fi
	if [[ -n $AC_BIN ]]; then
		if is_win || ! command -v crontab >/dev/null 2>&1; then
			printf 'Y|na\n'
		else
			case $(crontab -l 2>/dev/null) in *acme.sh*--cron*) printf 'Y|on\n' ;; *) printf 'Y|off\n' ;; esac
		fi
	fi
	if declare -F sc_state >/dev/null; then
		sc_state "$AR_TASK"
		[[ $SC_ST == on ]] && printf 'J|on\n'
	fi
	prog_step
	((SCAN_LITE)) && return 0
	if [[ -n $cbv ]]; then
		printf 'K|certbot\n'
		hist_read certbot 1
		[[ -d $CB_LOG_DIR && ! (-r $CB_LOG_DIR && -x $CB_LOG_DIR) ]] && printf 'W|%s cannot be read: the last renewals of certbot are not known\n' "$CB_LOG_DIR"
	fi
	if [[ -n $AC_BIN ]]; then
		printf 'K|acme\n'
		hist_read acme 1
	fi
	inv_scan "$TODAY" "$have"
	ca_scan "$TODAY" "$have"
	prog_step
	return 0
}

cb_sched() { # -> SCHED (words) and SCHED_UNIT (a disabled systemd timer, or "")
	local u s
	SCHED="none found" SCHED_UNIT=""
	if command -v systemctl >/dev/null 2>&1; then
		for u in certbot.timer snap.certbot.renew.timer; do
			s=$(systemctl is-enabled "$u" 2>/dev/null)
			case $s in
			enabled)
				SCHED="$u enabled"
				SCHED_UNIT=""
				return 0
				;;
			disabled)
				SCHED="$u disabled"
				SCHED_UNIT=$u
				;;
			esac
		done
		[[ -n $SCHED_UNIT ]] && return 0
	fi
	if [[ -e /etc/cron.d/certbot ]]; then
		SCHED="cron (/etc/cron.d/certbot)"
	else
		case $(crontab -l 2>/dev/null) in *"certbot renew"*) SCHED="cron (your crontab)" ;; esac
	fi
	return 0
}

# --- Renewal history, from the engines' own logs --------------------------------
# The logs hold tokens and signed requests: awk takes the outcome and the reason
# out and nothing else, "H|name|time|ok or fail|reason", with long tokens as
# ***. LAST=1 prints the newest event of each name only.
HIST_LIB='
function mask(s,   r, t) {
	gsub(/[[:cntrl:]]/, " ", s); gsub(/\|/, "!", s); gsub(/\\"/, "\"", s)
	gsub(/acme-challenge\/[^ "]*/, "acme-challenge/***", s)
	while (match(s, /[A-Za-z0-9_+=-]+/)) {
		t = substr(s, RSTART, RLENGTH)
		if (length(t) > 19 && t ~ /[0-9]/ && t ~ /[A-Za-z]/) t = "***"
		r = r substr(s, 1, RSTART - 1) t; s = substr(s, RSTART + RLENGTH)
	}
	return substr(r s, 1, 300)
}
function ev(n, t, st, why) {
	if (n == "" || n ~ /[|[:cntrl:]]/) return
	if (!LAST) { print "H|" n "|" t "|" st "|" mask(why); return }
	if (!(n in at) || t >= at[n]) { at[n] = t; rec[n] = st "|" mask(why) }
}
END { for (n in at) print "H|" n "|" at[n] "|" rec[n] }
'
CB_HIST='
function part(s, a, b,   i) { # the text between a and b
	if (!(i = index(s, a))) return ""
	s = substr(s, i + length(a))
	return (i = index(s, b)) ? substr(s, 1, i - 1) : ""
}
{ sub(/\r$/, "") }
/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9:]+,/ { ts = substr($0, 1, 19) }
/:Arguments: \[/ { dry = /--dry-run/; det = "" }
/Notifying user: Processing / { det = "" }
/^  Detail: / { if (det == "") det = substr($0, 11) }
dry { next }
/:Writing certificate to .*\/cert[0-9]*\.pem/ {
	n = $0; sub(/\/cert[0-9]*\.pem.*/, "", n); sub(/.*\//, "", n); ev(n, ts, "ok", "")
}
/:Failed to renew certificate .* with error: / {
	w = $0; sub(/.* with error: /, "", w)
	ev(part($0, "Failed to renew certificate ", " with error: "), ts, "fail", det == "" ? w : det)
}
/:Attempting to renew cert \(.* produced an unexpected error: / { # older versions
	w = $0; sub(/.* produced an unexpected error: /, "", w)
	ev(part($0, "Attempting to renew cert (", ")"), ts, "fail", det == "" ? w : det)
}
'
AC_HIST='
BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " "); for (i in m) mon[m[i]] = i }
function when(s,   n, a, i, y, o, d, t, pm) { # [Fri Jan  1 18:37:51 UTC 2027], also with the day before the month
	n = split(s, a, /[ ,]+/)
	for (i = 1; i <= n; i++) {
		if (a[i] in mon) o = mon[a[i]]
		else if (a[i] ~ /^[0-9][0-9]?$/) d = a[i]
		else if (a[i] ~ /^[0-9][0-9][0-9][0-9]$/) y = a[i]
		else if (a[i] ~ /^[0-9][0-9]?:[0-9][0-9]:[0-9][0-9]$/) t = a[i]
		else if (a[i] == "PM") pm = 1; else if (a[i] == "AM") pm = -1
	}
	if (!y || !o || !d || t == "") return ""
	i = t; sub(/:.*/, "", i); sub(/^[^:]*/, "", t); i += 0
	if (pm > 0 && i < 12) i += 12; else if (pm < 0 && i == 12) i = 0
	return sprintf("%04d-%02d-%02d %02d%s", y, o, d, i, t)
}
{ sub(/\r$/, "") }
!/^\[[^]]*[0-9][0-9][0-9][0-9][^]]*\] / { next } # an answer of the CA, line by line
{ i = index($0, "] "); ts = when(substr($0, 2, i - 2)); s = substr($0, i + 2) }
s ~ /^(Renewing: |Single domain=|Multi domain=)\047/ {
	n = s; sub(/^[^\047]*\047/, "", n); sub(/^DNS:/, "", n); sub(/[\047,].*/, "", n)
	if (n != cur || s ~ /^Renewing/) why = det = ""
	cur = n; next
}
s ~ /^error=.*"detail" *: *"/ { det = s; sub(/.*"detail" *: *"/, "", det); sub(/", *"(status|url|type)".*/, "", det); next }
s ~ /^[A-Za-z_][A-Za-z_0-9]*=\047/ { next }
s ~ /^Cert success/ { ev(cur, ts, "ok", ""); cur = ""; next }
s ~ /^(Please check log file for more details|Error renewing )/ { ev(cur, ts, "fail", det != "" ? det : (why != "" ? why : "no reason in the log")); cur = ""; next }
s ~ /[Ee]rror|[Ii]nvalid|[Ff]ail|[Cc]annot|[Tt]imeout|not verified/ { why = s; sub(/[{].*/, "", why) }
'
# Every run of certbot starts a new log, so the newest 400 files are read.
CB_LOGS='cd -- "$1" || exit 3
set --; n=0; f=letsencrypt.log
while [ "$n" -le 400 ]; do
	if [ -f "$f" ]; then set -- "$@" "$f"; elif [ -f "$f.gz" ]; then gzip -dc "$f.gz"; fi
	n=$((n + 1)); f=letsencrypt.log.$n
done
[ $# = 0 ] || cat -- "$@"'

acme_log() { # -> ACL, the log acme.sh writes; 1 when it keeps none
	local l
	ACL=""
	[[ -r $ACME_HOME/account.conf ]] || return 1
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ $l == LOG_FILE=* ]] || continue
		l=${l#LOG_FILE=}
		l=${l#[\"\']}
		ACL=${l%[\"\']}
	done <"$ACME_HOME/account.conf"
	[[ $ACL == /* && -f $ACL ]]
}

hist_read() { # certbot|acme 0|1(newest only) [as_root] : H| lines
	local tool=$1 last=$2
	shift 2
	if [[ $tool == certbot ]]; then
		ut_tmo 20 "$@" sh -c "$CB_LOGS" sh "$CB_LOG_DIR" 2>/dev/null | LC_ALL=C awk -v LAST="$last" "$CB_HIST$HIST_LIB"
	else
		acme_log || return 0
		ut_tmo 20 tail -c 8388608 "$ACL" 2>/dev/null | LC_ALL=C awk -v LAST="$last" "$AC_HIST$HIST_LIB"
	fi
}

cb_next() { # certbot-version from until "renew_before_expiry" -> NX, the day its own rule makes it due ("" unknown)
	local f u n=""
	NX=""
	declare -F dt_to_iso >/dev/null && iso_days "$2" && f=$ISD && iso_days "$3" && u=$ISD || return 1
	if [[ -n $4 ]]; then
		[[ $4 =~ ^([0-9]{1,4})[[:space:]]*(day|week)s?$ ]] || return 1
		n=$((10#${BASH_REMATCH[1]}))
		[[ ${BASH_REMATCH[2]} == week ]] && n=$((n * 7))
	elif [[ $1 =~ ^[0-3]\. ]]; then
		n=30 # fixed before certbot 4.0
	elif ((u - f < 10)); then
		n=$(((u - f) / 2))
	else
		n=$(((u - f) / 3))
	fi
	dt_to_iso $((u - n))
	NX=$DT
}

# --- Certificates no engine holds: the inventory (job side) -----------------------
# Who uses a file is read from the configuration of nginx, Apache, HAProxy, Caddy
# and Traefik, following their includes; no program is asked. awk prints
# "R|file|certificate|key", "I|pattern to read next", "B|new base folder".
REF_AWK='
function rel(p) {
	if (p == "" || p ~ /[$|[:cntrl:]]/ || p ~ /^(data|engine|store):/) return ""
	return p ~ /^\// ? p : BASE "/" p
}
function word(s,   q) {
	sub(/^[ \t]+/, "", s); q = substr(s, 1, 1)
	if (q == "\"" || q == "\047") { s = substr(s, 2); sub(q ".*", "", s) } else sub(/[ \t,}].*/, "", s)
	return s
}
function flush(   i) {
	for (i = 1; i <= nc; i++) if (c[i] != "") print "R|" file "|" c[i] "|" k[i]
	nc = nk = 0; split("", c); split("", k)
}
function stmt(s,   d, v) {
	sub(/^[ \t]+/, "", s); d = s; sub(/[ \t].*/, "", d); v = word(substr(s, length(d) + 1))
	if (d == "ssl_certificate") c[++nc] = rel(v)
	else if (d == "ssl_certificate_key") k[++nk] = rel(v)
	else if (d == "include" && rel(v) != "") print "I|" rel(v)
}
FNR == 1 { flush(); file = FILENAME; gsub(/[|[:cntrl:]]/, "?", file); buf = ""; depth = sd = 0; crtb = "" }
{ sub(/\r$/, "") }
/^[ \t]*#/ { next }
KIND == "nginx" {
	l = $0; sub(/[ \t]#.*/, "", l); buf = buf " " l
	while (match(buf, /[;{}]/)) {
		ch = substr(buf, RSTART, 1); s = substr(buf, 1, RSTART - 1); buf = substr(buf, RSTART + 1)
		if (ch == ";") stmt(s)
		else if (ch == "{") { depth++; if (s ~ /^[ \t]*server[ \t]*$/) { flush(); sd = depth } }
		else { if (depth == sd) { flush(); sd = 0 } depth-- }
	}
	if (length(buf) > 20000) buf = ""
	next
}
KIND == "apache" {
	d = tolower($1); l = $0; sub(/^[ \t]*[^ \t]+/, "", l); v = word(l)
	if (d ~ /^<\/?virtualhost/) flush()
	else if (d == "serverroot" && v ~ /^\//) { BASE = v; print "B|" v }
	else if (d == "sslcertificatefile") c[++nc] = rel(v)
	else if (d == "sslcertificatekeyfile") k[++nk] = rel(v)
	else if ((d == "include" || d == "includeoptional") && rel(v) != "") print "I|" rel(v)
	next
}
KIND == "haproxy" {
	if ($1 == "crt-base") { crtb = word($2); next }
	if ($1 != "bind" && $1 != "server" && $1 != "default-server" && $1 != "load") next
	for (i = 2; i < NF; i++) {
		v = word($(i + 1))
		if (crtb != "" && v !~ /^\//) v = crtb "/" v
		if ($i == "crt") c[++nc] = rel(v)
		else if ($i == "key" && $1 == "load") k[nc] = rel(v)
	}
	next
}
KIND == "caddy" {
	if ($1 == "tls" && NF > 2 && $2 !~ /^[{]/ && $3 !~ /^[{]/) { c[++nc] = rel(word($2)); k[++nk] = rel(word($3)) }
	else if ($1 == "import" && rel(word($2)) != "") print "I|" rel(word($2))
	next
}
KIND == "traefik" && /^[ \t-]*"?(cert|key)File"?[ \t]*[:=]/ {
	l = $0; sub(/^[^:=]*[:=]/, "", l)
	if ($0 ~ /^[ \t-]*"?cert/) c[++nc] = rel(word(l)); else k[++nk] = rel(word(l))
}
END { flush() }
'
REF_C=() REF_K=() REF_W=() REF_BAD=()

refs_one() { # kind base-folder file... : follow one configuration
	local kind=$1 base=$2 f l seen=$'\n' deep=0 n=0 IFS=$' \t\n'
	local -a now=() ok=()
	shift 2
	now=("$@")
	while ((${#now[@]} && deep < 8)); do
		deep=$((deep + 1))
		ok=()
		for f in "${now[@]}"; do
			[[ -e $f && $seen != *$'\n'"$f"$'\n'* ]] && ((n < 2000)) || continue
			n=$((n + 1)) seen+="$f"$'\n'
			if [[ -f $f && -r $f ]]; then ok+=("$f"); else REF_BAD+=("$f"); fi
		done
		((${#ok[@]})) || break
		now=()
		while IFS= read -r l; do
			case $l in
			"B|"*) base=${l#??} ;;
			"R|"*)
				l=${l#??}
				REF_W+=("$kind ${l%%|*}")
				l=${l#*|}
				REF_C+=("${l%%|*}") REF_K+=("${l#*|}")
				;;
			"I|"*)
				l=${l#??}
				if [[ $l == *[*?[]* ]]; then
					f=${l%/*}
					[[ -d $f && ! (-r $f && -x $f) ]] && REF_BAD+=("$f")
					IFS="" # the pattern is matched, never split
					# shellcheck disable=SC2206
					now+=($l)
					IFS=$' \t\n'
				else now+=("$l"); fi
				;;
			esac
		done <<EOF
$(LC_ALL=C awk -v KIND="$kind" -v BASE="$base" "$REF_AWK" "${ok[@]}" 2>/dev/null)
EOF
	done
}

refs_read() { # -> REF_C REF_K REF_W (certificate, key, "program file"), REF_BAD (not readable)
	local e f i n ng=0
	REF_C=() REF_K=() REF_W=() REF_BAD=()
	shopt -q nullglob || {
		shopt -s nullglob
		ng=1
	}
	for e in "${ETCS[@]}"; do
		for f in nginx apache2 httpd haproxy caddy traefik; do
			[[ -d $e/$f && ! -x $e/$f ]] && REF_BAD+=("$e/$f")
		done
		refs_one nginx "$e/nginx" "$e/nginx/nginx.conf"
		for f in apache2/apache2.conf apache2/httpd.conf httpd/conf/httpd.conf; do
			refs_one apache "$e/${f%%/*}" "$e/$f"
		done
		refs_one haproxy "$e/haproxy" "$e/haproxy/haproxy.cfg" "$e"/haproxy/conf.d/*.cfg
		refs_one caddy "$e/caddy" "$e/caddy/Caddyfile"
		refs_one traefik "$e/traefik" "$e"/traefik/*.y*ml "$e"/traefik/*.toml "$e"/traefik/*/*.y*ml "$e"/traefik/*/*.toml
	done
	# HAProxy may name a folder: every certificate in it is in use.
	n=${#REF_C[@]}
	for ((i = 0; i < n; i++)); do
		[[ -d ${REF_C[i]} ]] || continue
		[[ -r ${REF_C[i]} ]] || REF_BAD+=("${REF_C[i]}")
		for f in "${REF_C[i]%/}"/*; do
			case $f in *.key | *.ocsp | *.issuer | *.sctl | *.dh | *"|"*) continue ;; esac
			[[ -f $f ]] && REF_C+=("$f") REF_K+=("") REF_W+=("${REF_W[i]}")
		done
		REF_C[i]=""
	done
	((ng)) && shopt -u nullglob
	return 0
}

# Which engine certificate a path or a fingerprint belongs to.
J_D1=() J_D2=() J_IN=() J_FP=()
j_add() { # eng name folder installed-chain record
	if [[ $1 == certbot ]]; then
		J_D1+=("$LE_DIR/live/$2/") J_D2+=("$LE_DIR/archive/$2/") J_IN+=("")
	else
		J_D1+=("$ACME_HOME/$3/") J_D2+=("$ACME_HOME/$3/") J_IN+=("$4")
	fi
	rec_split "$5"
	J_FP+=("$CUR_FP")
}
le_hit() { # path fingerprint -> LI ; 1 when no engine holds it
	for ((LI = 0; LI < ${#J_FP[@]}; LI++)); do
		[[ -n $2 && $2 == "${J_FP[LI]}" ]] && return 0
		[[ $1 == "${J_D1[LI]}"* || $1 == "${J_D2[LI]}"* ]] && return 0
		[[ -n ${J_IN[LI]} && $1 == "${J_IN[LI]}" ]] && return 0
	done
	return 1
}

load_roots() { # -> RT_P, the folders the user added; RT_BAD lines that are no full path
	local l
	RT_P=() RT_BAD=0
	[[ -f $ROOTS_FILE && -r $ROOTS_FILE ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -z $l || $l == \#* ]] && continue
		if [[ $l == /* && $l != *[[:cntrl:]]* ]]; then RT_P+=("$l"); else RT_BAD=$((RT_BAD + 1)); fi
	done <"$ROOTS_FILE"
}

key_near() { # certificate -> KF, the key file beside it by the usual names; KG=1: by its folder only
	local d=${1%/*} b=${1##*/} f
	b=${b%.*}
	KF="" KG=0
	for f in "$d/$b.key" "$d/$b-key.pem" "$d/../private/$b.key" "$d/private/$b.key" - "$d/privkey.pem" "$d/key.pem"; do
		[[ $f == - ]] && KG=1 && continue
		[[ -f $f && ! $f -ef $1 ]] || continue
		KF=$f
		return 0
	done
	return 1
}

key_cmp() { # key-file public-key-of-the-certificate [as_root] -> KST match differs encrypted noread none
	# openssl derives the public half and only that is compared. The key itself
	# goes from the file to openssl: never stored, shown or put in argv.
	local f=$1 want=$2 got
	shift 2
	KST=noread
	(($#)) || [[ -r $f ]] || return 0
	[[ ! -e $f || -f $f ]] || return 0
	KST=$("$@" cat -- "$f" 2>/dev/null | LC_ALL=C awk '/^Proc-Type:.*ENCRYPTED|^-----BEGIN ENCRYPTED/ { e = 1 } /^-----BEGIN [A-Z ]*PRIVATE KEY-----/ { k = 1 } END { print !k ? "none" : (e ? "encrypted" : "plain") }')
	[[ $KST == plain ]] || return 0
	# A password is given, so that openssl never stops to ask for one.
	got=$("$@" cat -- "$f" 2>/dev/null | ossl pkey -pubout -passin pass:x 2>/dev/null)
	got=${got//$'\r'/}
	if [[ $got != *"BEGIN PUBLIC KEY"* || $want != *"BEGIN PUBLIC KEY"* ]]; then
		KST=noread
	elif [[ $got == "$want" ]]; then KST=match; else KST=differs; fi
}

# A file's first certificate alone goes to openssl: a key in the same file is
# left out, or openssl could stop and ask for its password.
PEM_AWK='{ sub(/\r$/, "") }
/^-----BEGIN / { on = 0 }
/^-----BEGIN (TRUSTED |X509 )?CERTIFICATE-----$/ { n++; on = 1 }
/^-----BEGIN [A-Z ]*PRIVATE KEY-----/ { k = 1 }
on && n == 1 { p = p $0 "\n" }
/^-----END / { on = 0 }
END { print n + 0, k + 0; printf "%s", p }'
X5=(-noout -serial -nameopt RFC2253 -fingerprint -sha256 -pubkey -text)

cert_open() { # file -> OUT (openssl's text), PN certificates, PK=1 a key too, FMT pem der pfx ; 1 none, 2 needs a password
	local p l
	p=$(LC_ALL=C awk "$PEM_AWK" <"$1" 2>/dev/null)
	read -r PN PK <<<"${p%%$'\n'*}"
	if ((PN)); then
		FMT=pem
		OUT=$(ossl x509 "${X5[@]}" <<<"${p#*$'\n'}" 2>/dev/null)
		return
	fi
	((PK)) && return 1
	PN=1 FMT=der
	case $1 in *.p12 | *.pfx | *.P12 | *.PFX) ;; *)
		OUT=$(ossl x509 -inform DER "${X5[@]}" <"$1" 2>/dev/null)
		return
		;;
	esac
	FMT=pfx
	for l in "" -legacy; do # -legacy: the old ciphers, OpenSSL 3 only
		OUT=$(ossl pkcs12 $l -nokeys -clcerts -passin pass: <"$1" 2>/dev/null | ossl x509 "${X5[@]}" 2>/dev/null) && return 0
	done
	return 2
}

pub_of() { # openssl text -> PUB
	PUB=""
	[[ $1 == *"-----BEGIN PUBLIC KEY-----"*"-----END PUBLIC KEY-----"* ]] || return 0
	PUB="-----BEGIN PUBLIC KEY-----${1#*-----BEGIN PUBLIC KEY-----}"
	PUB="${PUB%%-----END PUBLIC KEY-----*}-----END PUBLIC KEY-----"
	PUB=${PUB//$'\r'/}
}

inv_skip() { # file : one of the system's own CA files
	[[ -L $1 ]] && case $1 in */ssl/* | */pki/tls/*) return 0 ;; esac
	case ${1##*/} in ca-certificates.crt | ca-bundle*.crt | tls-ca-bundle.pem) return 0 ;; esac
	return 1
}

# Prints  G|certificate index|users  an engine's certificate named by a configuration
#         I|path|state|format|key state|key file|users (a tab between them)|<record>
#         W|text                     what could not be read or was left out
inv_scan() { # today openssl(0/1)
	local t0 i j d f l n=0 st use late=0 errs="" err=0 bad=0
	local -a files=() dirs=() look=() uses=() keys=()
	refs_read
	for ((i = 0; i < ${#REF_C[@]}; i++)); do
		f=${REF_C[i]}
		[[ -n $f ]] || continue
		for ((j = 0; j < ${#files[@]}; j++)); do [[ ${files[j]} == "$f" || ${files[j]} -ef $f ]] && break; done
		((j == ${#files[@]})) && files+=("$f") uses+=("") keys+=("")
		[[ -n ${keys[j]} ]] || keys[j]=${REF_K[i]}
		[[ $'\t'${uses[j]}$'\t' == *$'\t'"${REF_W[i]}"$'\t'* ]] || uses[j]+="${uses[j]:+$'\t'}${REF_W[i]}"
	done
	n=${#files[@]}
	load_roots
	for d in "${ETCS[@]}"; do dirs+=("$d"/ssl "$d"/pki/tls "$d"/nginx "$d"/apache2 "$d"/httpd "$d"/haproxy "$d"/caddy "$d"/traefik); done
	for d in "${dirs[@]}" ${RT_P[@]+"${RT_P[@]}"}; do [[ -d $d ]] && look+=("${d%/}/"); done
	if ((${#look[@]})); then
		while IFS= read -r l; do
			case $l in
			"!"*)
				l=${l#!}
				err=$((err + 1))
				((err <= 3)) && errs+="${errs:+, }${l:-the rest (it took too long)}"
				continue
				;;
			/*) ;;
			*) continue ;;
			esac
			if [[ $l == *"|"* || $l == *[[:cntrl:]]* ]]; then
				bad=$((bad + 1))
				continue
			fi
			[[ $l == "$LE_DIR"/* || $l == "$ACME_HOME"/* || ! -f $l ]] && continue
			inv_skip "$l" && continue
			for ((j = 0; j < ${#files[@]}; j++)); do
				[[ ${files[j]} == "$l" ]] && break
				((j < n)) && [[ ${files[j]} -ef $l ]] && break
			done
			((j < ${#files[@]})) && continue
			if ((${#files[@]} >= INV_MAX)); then
				late=1
				break
			fi
			files+=("$l") uses+=("") keys+=("")
		done <<EOF
$(LC_ALL=C ut_tmo "$INV_SECS" find "${look[@]}" -maxdepth 6 \( -name .git -o -name node_modules \) -prune -o \
			\( -type f -o -type l \) -size -2048 \( -name '*.pem' -o -name '*.crt' -o -name '*.cer' -o -name '*.cert' -o -name '*.der' -o -name '*.p12' -o -name '*.pfx' -o -name '*.csr' \) -print 2>&1 |
			LC_ALL=C awk '/^\// { print; next } /^timed out/ { print "!"; next } /[Pp]ermission denied/ { sub(/^[^:]*: */, ""); sub(/: *[Pp]ermission denied.*/, ""); gsub(/\047/, ""); gsub(/\|/, "!"); print "!" $0 " (no permission)" }' | LC_ALL=C sort)
EOF
	fi
	t0=$SECONDS
	for ((i = 0; i < ${#files[@]}; i++)); do
		# What a configuration names is always looked at: --check judges it.
		if ((i >= n && SECONDS - t0 > INV_SECS)); then
			late=1
			break
		fi
		f=${files[i]} use=${uses[i]} CF="" KST="" FMT="" PUB="" KF=${keys[i]} KG=0 st=noread
		if [[ $f == *.csr && -z $use ]]; then
			# A request waits until the certificate stands beside it.
			[[ -e ${f%.*}.crt || -e ${f%.*}.pem || -e ${f%.*}.cer || ! -r $f ]] && continue
			(($2)) || continue
			OUT=$(ossl req -noout -nameopt RFC2253 -pubkey -text <"$f" 2>/dev/null)
			parse_x509 "" <<<"$OUT" || continue
			pub_of "$OUT"
			KST=none
			key_near "$f" && key_cmp "$KF" "$PUB"
			((KG)) && [[ $KST != match ]] && KST=none KF=""
			printf 'I|%s|request|csr|%s|%s||%s\n' "$f" "$KST" "${KF//|/!}" "$CF"
			continue
		fi
		if [[ ! -e $f ]]; then
			# A folder we may not enter hides the file: that is not "missing".
			d=${f%/*}
			while [[ -n $d && ! -d $d ]]; do d=${d%/*}; done
			[[ -x ${d:-/} ]] && st=missing
		elif [[ -f $f && -r $f ]] && (($2)); then
			if [[ -L $f || -n $use ]] && (($(wc -c <"$f") > 1048576)); then
				st=none
			else
				cert_open "$f"
				case $? in
				0)
					st=none
					parse_x509 "$1" <<<"$OUT" && st=ok
					pub_of "$OUT"
					;;
				2) st=locked ;;
				*) st=none ;;
				esac
			fi
		fi
		rec_split "$CF"
		if le_hit "$f" "$CUR_FP"; then
			[[ -n $use ]] && printf 'G|%s|%s\n' "$LI" "$use"
			continue
		fi
		[[ $st == none && -z $use ]] && continue # a key, a request, DH parameters
		if [[ $st == ok ]]; then
			# More than 20 in one file is a list of trusted CAs, no site's chain.
			[[ -z $use ]] && ((CUR_CA && PN > 20)) && continue
			if [[ $FMT == pfx ]]; then
				KST=inside
			elif [[ -z $KF ]] && ((PK)); then
				KF=$f
				key_cmp "$f" "$PUB"
			elif [[ -n $KF ]] || key_near "$f"; then
				KST=missing
				[[ -e $KF || ! -x ${KF%/*} ]] && key_cmp "$KF" "$PUB"
				# A guess by the folder that does not fit is another certificate's key.
				((KG)) && [[ $KST != match ]] && KST=none KF=""
			else KST=none; fi
		fi
		printf 'I|%s|%s|%s|%s|%s|%s|%s\n' "$f" "$st" "$FMT" "$KST" "${KF//|/!}" "${use//|/!}" "$CF"
	done
	for f in ${REF_BAD[@]+"${REF_BAD[@]}"}; do printf 'W|%s cannot be read: who uses a certificate may be incomplete\n' "${f//[|[:cntrl:]]/?}"; done
	((err > 3)) && errs+=" and $((err - 3)) more"
	((err)) && printf 'W|not searched: %s\n' "$errs"
	((bad)) && printf 'W|skipped, a "|" or a control character in the name: %s\n' "$bad"
	((late)) && printf 'W|stopped after %s files or %s seconds: some certificates are not listed (SSL_INV_MAX, SSL_INV_SECS)\n' "$INV_MAX" "$INV_SECS"
	((RT_BAD)) && printf 'W|%s: lines that are no full path: %s\n' "${ROOTS_FILE##*/}" "$RT_BAD"
	return 0
}

# --- acme.sh account.conf (credentials) ---------------------------------------
# Read with acct_get (lib/dnskeys.sh), only when the tool runs acme.sh or writes
# certbot's ini; never shown or put in argv.
acct_put() { # VAR VALUE : SAVED_VAR='VALUE' in account.conf ("" removes both forms)
	local n=$1 v=$2 line x put=0 tmp
	gate "write $ACCT" || return 1
	mkdir -p -- "$ACME_HOME" 2>/dev/null || return 1
	tmp="$ACCT.tmp.$$"
	(umask 077 && : >"$tmp") || return 1
	if [[ -r $ACCT ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			x=${line%$'\r'}
			x=${x#export }
			case $x in
			"SAVED_$n="*)
				if [[ -n $v ]] && ((! put)); then
					printf "SAVED_%s='%s'\n" "$n" "$v" >>"$tmp"
					put=1
				fi
				continue
				;;
			"$n="*)
				# An older provider reads the plain name: keep it in step.
				[[ -n $v ]] && printf "%s='%s'\n" "$n" "$v" >>"$tmp"
				continue
				;;
			esac
			printf '%s\n' "$line" >>"$tmp"
		done <"$ACCT"
	fi
	[[ -n $v ]] && ((! put)) && printf "SAVED_%s='%s'\n" "$n" "$v" >>"$tmp"
	if [[ -e $ACCT ]]; then
		cat -- "$tmp" >"$ACCT" && rm -f -- "$tmp"
	else
		mv -f -- "$tmp" "$ACCT"
	fi
}

cred_ok() { # value : 0 when it can be stored (no quote, no newline, not empty)
	[[ -n $1 && $1 != *"'"* && $1 != *$'\n'* && $1 != *'"'* && $1 != *'\'* ]]
}

# --- Applying job output (fork-free, no lib calls: --list uses it too) ---------
scan_apply() { # stdin: scan_job output
	local tag line i got=0 eng=""
	local -a f=()
	LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
	LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
	CR_T=() CR_CA=() CR_SER=() CR_NAME=() CR_FILE=() CR_ST=() CR_RV=() CR_WHY=()
	CR_KEY=() CR_KEYF=() CR_CRL=() CR_CRLD=() CR_LIM=() CR_REC=()
	PV_SAVED=() PV_HASINI=() ACCT_NAMES=" "
	LE_USE=() LE_HT=() LE_HS=() LE_HR=()
	IV_PATH=() IV_ST=() IV_FMT=() IV_KEY=() IV_KEYF=() IV_USE=() IV_REC=() INV_W=()
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do PV_SAVED+=(0) PV_HASINI+=(0); done
	OSSL=ok OSSL_VER="" CB_VER="" AC_BIN="" AC_VER="" SCHED="" SCHED_UNIT="" AC_CRON=off LEGACY=off
	while IFS= read -r line; do
		tag=${line%%|*}
		[[ $tag == "$line" ]] && continue
		line=${line#*|}
		case $tag in
		E) OSSL=missing got=1 ;;
		O) OSSL_VER=$line got=1 ;;
		B) CB_VER=${line:-?} ;;
		Z)
			AC_BIN=${line%|*}
			AC_VER=${line##*|}
			;;
		T) TODAY_UI=$line ;;
		X)
			f=()
			for ((i = 0; i < 14; i++)); do
				f[i]=${line%%|*}
				line=${line#*|}
			done
			LE_ENG+=("${f[0]}") LE_NAME+=("${f[1]}") LE_DIRN+=("${f[2]}") LE_ECC+=("${f[3]}")
			LE_METH+=("${f[4]}") LE_INST+=("${f[5]}") LE_CERT+=("${f[6]}") LE_DOMS+=("${f[7]}")
			LE_ST+=("${f[8]}") LE_AUTO+=("${f[9]}") LE_CA+=("${f[10]}") LE_NEXT+=("${f[11]}")
			LE_HOOK+=("${f[12]}") LE_KEYF+=("${f[13]}") LE_REC+=("$line")
			LE_USE+=("") LE_HT+=("") LE_HS+=("") LE_HR+=("")
			;;
		G)
			i=${line%%|*}
			[[ $i =~ ^[0-9]{1,5}$ ]] && ((i < ${#LE_USE[@]})) && LE_USE[i]+="${LE_USE[i]:+$'\t'}${line#*|}"
			;;
		K) eng=$line ;;
		H)
			f=()
			for ((i = 0; i < 3; i++)); do
				f[i]=${line%%|*}
				line=${line#*|}
			done
			for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
				[[ ${LE_NAME[i]} == "${f[0]}" && ${LE_ENG[i]} == "$eng" ]] || continue
				LE_HT[i]=${f[1]} LE_HS[i]=${f[2]} LE_HR[i]=$line
			done
			;;
		I)
			f=()
			for ((i = 0; i < 6; i++)); do
				f[i]=${line%%|*}
				line=${line#*|}
			done
			IV_PATH+=("${f[0]}") IV_ST+=("${f[1]}") IV_FMT+=("${f[2]}") IV_KEY+=("${f[3]}")
			IV_KEYF+=("${f[4]}") IV_USE+=("${f[5]}") IV_REC+=("$line")
			;;
		C)
			f=()
			for ((i = 0; i < 13; i++)); do
				f[i]=${line%%|*}
				line=${line#*|}
			done
			# What is issued has no key state: its key file is there, or the field is empty.
			CR_T+=("${f[0]}") CR_CA+=("${f[1]}") CR_SER+=("${f[2]}") CR_NAME+=("${f[3]}") CR_FILE+=("${f[4]}")
			CR_ST+=("${f[5]}") CR_RV+=("${f[6]}") CR_WHY+=("${f[7]}") CR_KEY+=("${f[8]}") CR_KEYF+=("${f[9]}")
			CR_CRL+=("${f[10]}") CR_CRLD+=("${f[11]}") CR_LIM+=("${f[12]}") CR_REC+=("$line")
			;;
		W) INV_W+=("$line") ;;
		P)
			IFS='|' read -r i f[0] f[1] <<EOF
$line
EOF
			PV_SAVED[i]=${f[0]}
			PV_HASINI[i]=${f[1]}
			;;
		S)
			SCHED=${line%%|*}
			SCHED_UNIT=${line#*|}
			;;
		Y) AC_CRON=$line ;;
		J) LEGACY=$line ;;
		N) ACCT_NAMES+="$line " ;;
		esac
	done
	((got)) || return 1
	recount
	return 0
}

rec_split() { # record -> CUR_CN CUR_ISS CUR_FROM CUR_UNTIL CUR_DAYS CUR_ALG CUR_BITS CUR_SELF CUR_CA CUR_FP CUR_SANS
	local s=$1 i v
	local -a f=()
	for ((i = 0; i < 11; i++)); do
		v=${s%%|*}
		f[i]=$v
		if [[ $v == "$s" ]]; then s=""; else s=${s#*|}; fi
	done
	CUR_CN=${f[0]} CUR_ISS=${f[1]} CUR_FROM=${f[2]} CUR_UNTIL=${f[3]} CUR_DAYS=${f[4]}
	CUR_ALG=${f[5]} CUR_BITS=${f[6]} CUR_SELF=${f[7]:-0} CUR_CA=${f[8]:-0} CUR_FP=${f[9]} CUR_SANS=${f[10]}
}

recount() { # -> CNT per sheet, NEXP (certificates with ≤ 30 days left)
	local i
	NEXP=0
	for ((i = 0; i < ${#LE_REC[@]}; i++)); do
		[[ ${LE_ST[$i]} == ok ]] || continue
		rec_split "${LE_REC[$i]}"
		[[ -n $CUR_DAYS ]] && ((CUR_DAYS <= 30)) && NEXP=$((NEXP + 1))
	done
	CNT=("${#LE_NAME[@]}" "${#PV_ID[@]}" 0 "${#IV_PATH[@]}" "${#CR_T[@]}")
}

days_txt() { # days -> DT (10-cell status), DCODE (g y r d), DLONG
	local d=$1
	if [[ -z $d ]]; then
		DT="?" DCODE=d DLONG="expiry unknown"
	elif ((d < 0)); then
		DT=expired DCODE=r DLONG="expired $((-d)) days ago"
	elif ((d == 0)); then
		DT="0d" DCODE=r DLONG="expires today"
	elif ((d <= 30)); then
		DT="${d}d" DCODE=y DLONG="expires in $d days"
	else
		DT="${d}d" DCODE=g DLONG="valid · $d days left"
	fi
}

meth_short() { # method -> MS, the list's aux column
	case $1 in
	dns:manual) MS="manual dns" ;;
	dns:*) MS=${1#dns:} ;;
	*) MS=$1 ;;
	esac
}

# --- Job control (main loop side) -----------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading certificates…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job && return 0
	JOB="" # no temp dir for a job: read in the foreground instead
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	build_list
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
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read certificates — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
setup_rows() { # -> SU_ID, the SETUP sheet's rows
	SU_ID=(certbot cbsched acme accron)
	[[ $LEGACY == on ]] && SU_ID+=(legacy)
	CNT[2]=${#SU_ID[@]}
}

su_state() { # row id -> SUN (name) SUS (status) SUC (code) SUA (aux)
	SUA=""
	case $1 in
	certbot)
		SUN="certbot"
		if [[ -n $CB_VER ]]; then SUS=$CB_VER SUC=g SUA="sudo"; else SUS=missing SUC=d; fi
		;;
	cbsched)
		SUN="certbot renewal"
		if [[ -z $CB_VER ]]; then
			SUS="-" SUC=d
		else
			case $SCHED in
			*enabled | cron*) SUS=on SUC=g ;;
			*disabled) SUS=off SUC=y ;;
			*) SUS=none SUC=y ;;
			esac
			[[ $SUS != none ]] && SUA=${SCHED%% *}
		fi
		;;
	acme)
		SUN="acme.sh"
		if [[ -n $AC_BIN ]]; then SUS=$AC_VER SUC=g SUA="you"; else SUS=missing SUC=d; fi
		;;
	accron)
		SUN="acme.sh renewal"
		if [[ -z $AC_BIN ]]; then
			SUS="-" SUC=d
		else
			case $AC_CRON in on) SUS=on SUC=g SUA=cron ;; na) SUS="no cron" SUC=y ;; *) SUS=off SUC=y SUA=cron ;; esac
		fi
		;;
	legacy)
		SUN="old self-signed job"
		SUS=installed SUC=y SUA=remove
		;;
	esac
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(CERTIFICATE "DAYS LEFT" METHOD UNTIL:16 RENEWS:16 NAMES:36 CA:16 "KEY:10" "USED AT:28") ;;
	1) COLH=(PROVIDER STATE FOR "ACME.SH:12" "CERTBOT:28") ;;
	2) COLH=(ITEM STATE INFO) ;;
	3) COLH=(CERTIFICATE "DAYS LEFT" KEY FILE:44 "USED BY:36" UNTIL:12 ISSUER:24) ;;
	4) COLH=(NAME "DAYS LEFT" KIND UNTIL:12 CA:20 NAMES:36 KEY:10 SERIAL:34) ;;
	esac
}

sort_key() { # DAYS LEFT: "expired" comes before 0 days (list_sort)
	(($1 == 2)) || return 0
	case $SHEET in
	0) [[ ${LE_ST[$2]} == ok ]] && rec_split "${LE_REC[$2]}" || return 0 ;;
	3) [[ ${IV_ST[$2]} == ok ]] && rec_split "${IV_REC[$2]}" || return 0 ;;
	4) rec_split "${CR_REC[$2]}" ;;
	*) return 0 ;;
	esac
	SKEY=$CUR_DAYS
}

row_cols() { # item index -> ROWC
	local i=$1 u="" k=""
	case $SHEET in
	0)
		if [[ ${LE_ST[i]} == ok ]]; then
			rec_split "${LE_REC[i]}"
			u=$CUR_UNTIL k="$CUR_ALG${CUR_BITS:+ $CUR_BITS}"
		fi
		auto_word "$i"
		ROWC=("$u" "$AW" "${LE_DOMS[i]//,/, }" "${LE_CA[i]:-$LE_WORD}" "$k" "${LE_INST[i]}")
		;;
	1) ROWC=("${PV_API[i]}" "${PV_CB[i]}") ;;
	3)
		rec_split "${IV_REC[i]}"
		k=$CUR_ISS
		((CUR_SELF)) && k="self-signed"
		ROWC=("${IV_PATH[i]}" "${IV_USE[i]//$'\t'/, }" "$CUR_UNTIL" "$k")
		;;
	4)
		rec_split "${CR_REC[i]}"
		ROWC=("$CUR_UNTIL" "${CR_CA[i]}" "${CUR_SANS//,/, }" "$CUR_ALG${CUR_BITS:+ $CUR_BITS}" "${CR_SER[i]}")
		;;
	esac
}

iv_words() { # index -> IVN (name) IVS (status) IVC (code) IVK (key, in the list's words)
	local i=$1
	rec_split "${IV_REC[i]}"
	IVN=$CUR_CN
	[[ -n $IVN ]] || IVN=${CUR_SANS%%,*}
	[[ -n $IVN ]] || IVN=${IV_PATH[i]##*/}
	IVK=${IV_KEY[i]}
	case $IVK in
	encrypted) IVK=locked ;;
	noread) IVK="?" ;;
	none | "") IVK="-" ;;
	esac
	case ${IV_ST[i]} in
	ok)
		days_txt "$CUR_DAYS"
		IVS=$DT IVC=$DCODE
		case ${IV_KEY[i]} in differs | missing) IVC=r ;; esac
		;;
	noread) IVS="no access" IVC=d ;;
	locked) IVS=password IVC=d ;;
	request) IVS=request IVC=d ;;
	missing) IVS=missing IVC=r ;;
	*) IVS=unreadable IVC=r ;;
	esac
	# In no configuration read here: whatever is wrong with it is no alarm.
	[[ -z ${IV_USE[i]} ]] && IVC=d
	return 0
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i st code nocase=0 eng aux
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	setup_rows
	case $SHEET in
	0)
		for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
			case ${LE_ST[$i]} in
			ok)
				rec_split "${LE_REC[$i]}"
				days_txt "$CUR_DAYS"
				st=$DT code=$DCODE
				;;
			noread) st="root only" code=d ;;
			*) st=missing code=r ;;
			esac
			meth_short "${LE_METH[$i]}"
			eng=${LE_ENG[$i]}
			[[ $eng == acme ]] && eng=acme.sh
			add_row "$i" "${LE_NAME[$i]}" "$st" "$code" "$MS" \
				"${LE_NAME[$i]} ${LE_DOMS[$i]} ${LE_METH[$i]} $eng ${LE_CA[$i]} $st"
		done
		;;
	1)
		for ((i = 0; i < ${#PV_ID[@]}; i++)); do
			case ${PV_SAVED[$i]:-0}${PV_HASINI[$i]:-0} in
			2?) st=saved code=g ;;
			?1) st=saved code=g ;;
			1?) st=partial code=y ;;
			*) st="not set" code=d ;;
			esac
			aux=""
			[[ ${PV_SAVED[$i]:-0} != 0 ]] && aux=acme
			((${PV_HASINI[$i]:-0})) && aux+="${aux:++}cb"
			add_row "$i" "${PV_NAME[$i]}" "$st" "$code" "$aux" \
				"${PV_NAME[$i]} ${PV_ID[$i]} ${PV_API[$i]} ${PV_CB[$i]} $st"
		done
		;;
	2)
		for ((i = 0; i < ${#SU_ID[@]}; i++)); do
			su_state "${SU_ID[$i]}"
			add_row "$i" "$SUN" "$SUS" "$SUC" "$SUA" "$SUN $SUS $SUA"
		done
		;;
	3)
		for ((i = 0; i < ${#IV_PATH[@]}; i++)); do
			iv_words "$i"
			add_row "$i" "$IVN" "$IVS" "$IVC" "$IVK" "$IVN ${IV_PATH[i]} $CUR_SANS $CUR_ISS ${IV_USE[i]} $IVS $IVK"
		done
		;;
	4)
		for ((i = 0; i < ${#CR_T[@]}; i++)); do
			cr_words "$i"
			st=${CR_NAME[i]}
			[[ ${CR_T[i]} == ca ]] || st="  $st"
			add_row "$i" "$st" "$CRS" "$CRC" "${CR_T[i]}" "${CR_NAME[i]} ${CR_CA[i]} ${CR_T[i]} $CUR_SANS ${CR_SER[i]} $CRS"
		done
		;;
	esac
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

# --- Rendering hooks (fork-free) ---------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	if ! sel_gi; then
		case $SHEET in
		0) PRIM="new cert" ;;
		4) PRIM="new CA" ;;
		*) PRIM=refresh ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM=details ;;
	3 | 4) PRIM=inspect ;;
	1) PRIM="set key" ;;
	2)
		case ${SU_ID[$GI]} in
		certbot) if [[ -n $CB_VER ]]; then PRIM=plugins; else PRIM="how to install"; fi ;;
		acme) if [[ -n $AC_BIN ]]; then PRIM=upgrade; else PRIM=install; fi ;;
		legacy) PRIM=remove ;;
		*) PRIM="on / off" ;;
		esac
		;;
	esac
}

eng_word() { # eng -> EW
	if [[ $1 == acme ]]; then EW=acme.sh; else EW=certbot; fi
}

auto_word() { # index -> AW (renewal in words), AWC (code)
	local i=$1
	case ${LE_AUTO[$i]} in
	2) AW="by hand (manual DNS: R)" AWC=y ;;
	0) AW="off (autorenew = False)" AWC=y ;;
	*)
		if [[ ${LE_ENG[$i]} == acme ]]; then
			case $AC_CRON in on) AW="auto (acme.sh cron)" AWC=g ;; *) AW="auto, but no acme.sh cron job" AWC=y ;; esac
		else
			case $SCHED in
			*enabled | cron*) AW="auto (${SCHED%% *})" AWC=g ;;
			"") AW=auto AWC=g ;;
			*) AW="auto, but no timer (${SCHED})" AWC=y ;;
			esac
		fi
		;;
	esac
}

iso_days() { # YYYY-MM-DD -> ISD (epoch days); 1 when not a date
	ISD=""
	[[ $1 =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]] || return 1
	dt_civil "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
	ISD=$CIV
}

det_life() { # the selected cert's validity: a ruler of days left on its lifetime
	# Uses CUR_* (rec_split) and DCODE/DLONG (days_txt). The scale runs from
	# expiry (left) to the full lifetime (right); amber ┼ at 30 days (when
	# the row turns amber and certbot renews), coral ┼ at 0.
	local life=90 d=${CUR_DAYS:-} f
	if iso_days "$CUR_FROM"; then
		f=$ISD
		iso_days "$CUR_UNTIL" && ((ISD > f)) && life=$((ISD - f))
	fi
	det_sub "validity"
	det_field issued "${CUR_FROM:--}"
	det_field until "${CUR_UNTIL:--}"
	if [[ $d =~ ^-?[0-9]+$ ]]; then
		((d < 0)) && d=0
		det_ruler_row left "$d" 30 0 "$life" "${CUR_DAYS}d of ${life}d" "$DCODE"
	fi
}

det_expiry_bars() { # index : days left of every readable cert, soonest first, this one in accent
	# A short list (one row per certificate), ranked per frame. rec_split
	# rewrites CUR_*: call this after the pane is done with them.
	local i=$1 k j top n=${#LE_REC[@]} have=0 v
	local -a dd=() order=() items=()
	for ((k = 0; k < n; k++)); do
		dd[k]=""
		[[ ${LE_ST[$k]} == ok ]] || continue
		rec_split "${LE_REC[$k]}"
		[[ $CUR_DAYS =~ ^-?[0-9]+$ ]] || continue
		dd[k]=$CUR_DAYS
		have=$((have + 1))
	done
	((have > 1)) && [[ -n ${dd[i]} ]] || return 0
	for ((j = 0; j < 6 && j < have; j++)); do
		top=-1
		for ((k = 0; k < n; k++)); do
			[[ -n ${dd[k]} ]] || continue
			[[ " ${order[*]-} " == *" $k "* ]] && continue
			if ((top < 0)); then top=$k; elif ((dd[k] < dd[top])); then top=$k; fi
		done
		order+=("$top")
	done
	[[ " ${order[*]} " == *" $i "* ]] || order[${#order[@]} - 1]=$i
	det_sub "expiry order"
	for k in "${order[@]}"; do
		days_txt "${dd[k]}"
		v=${dd[k]}
		((v < 0)) && v=0
		((k == i)) && DCODE=a
		items+=("${LE_NAME[$k]//|/}|$v|$DT|$DCODE")
	done
	det_bars 0 "${items[@]}"
}

det_le() {
	local i=$1 nn=0 x
	eng_word "${LE_ENG[$i]}"
	if [[ ${LE_ST[$i]} == ok ]]; then
		rec_split "${LE_REC[$i]}"
		det_head "${LE_NAME[$i]}"
		days_txt "$CUR_DAYS"
		det_state "$DCODE" "$DLONG"
		x=${CUR_SANS:-${LE_DOMS[$i]}}
		x=${x//[!,]/}
		nn=$((${#x} + 1))
		det_sub "names ($nn)"
		det_list "" "${CUR_SANS:-${LE_DOMS[$i]}}" ","
		det_life
	else
		det_head "${LE_NAME[$i]}"
		det_list names "${LE_DOMS[$i]}" ","
		if [[ ${LE_ST[$i]} == noread ]]; then
			det_state d "certificate readable by root only"
		else
			det_state r "certificate file missing"
		fi
	fi
	det_sub "renewal"
	auto_word "$i"
	det_field renew "$AW"
	next_words "$i"
	[[ -n $NW ]] && det_field next "$NW"
	case ${LE_HS[$i]:-} in
	ok) det_field last "issued ${LE_HT[$i]}" ;;
	fail)
		det_state r "last renewal failed ${LE_HT[$i]}"
		det_long why "${LE_HR[$i]}" 4
		;;
	esac
	det_field engine "$EW"
	meth_short "${LE_METH[$i]}"
	case ${LE_METH[$i]} in
	dns:manual) det_field method "DNS, TXT records by hand" ;;
	dns:*) det_field method "DNS API · $MS" ;;
	*) det_field method "HTTP · $MS" ;;
	esac
	det_field CA "${LE_CA[$i]:-$LE_WORD}"
	if [[ ${LE_ST[$i]} == ok ]]; then
		[[ -n $CUR_ISS ]] && det_field issuer "$CUR_ISS"
		det_field key "${CUR_ALG:-?}${CUR_BITS:+ $CUR_BITS bit}"
	fi
	det_sub "files"
	det_field "used at" "${LE_INST[$i]:-not installed (I)}"
	[[ -n ${LE_USE[$i]:-} ]] && det_list "named in" "${LE_USE[$i]}" $'\t'
	[[ -n ${LE_HOOK[$i]} ]] && det_long reload "${LE_HOOK[$i]}" 2
	det_long cert "${LE_CERT[$i]}" 2
	[[ -n ${LE_KEYF[$i]} ]] && det_long "key file" "${LE_KEYF[$i]}" 2
	[[ ${LE_ST[$i]} == ok && -n $CUR_FP ]] && det_long sha256 "$CUR_FP" 3
	[[ ${LE_ST[$i]} == ok ]] && det_expiry_bars "$i"
	cta_mark
	if [[ ${LE_ENG[$i]} == acme && -z $AC_BIN ]] || [[ ${LE_ENG[$i]} == certbot && -z $CB_VER ]]; then
		DL+=("${YE}${EW} not found${R}${DI} — SETUP (3)${R}")
		return
	fi
	auto_word "$i"
	dl_cta "$AWC" "$EW" "details"
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		dl_keys "R|renew" "E|domains" "I|install" "A|auto" "T|dry run" "L|history" "v|inspect" "X|revoke" "d|delete" "i|new"
	else
		dl_keys "R|renew" "E|domains" "I|install" "L|history" "v|inspect" "X|revoke" "d|delete" "i|new"
	fi
}

det_inv() {
	local i=$1 x
	iv_words "$i"
	det_head "$IVN"
	case ${IV_ST[i]} in
	ok) det_state "$DCODE" "$DLONG" ;;
	noread) det_state d "not readable by you" ;;
	locked) det_state d "a PFX file with a password" ;;
	request) det_state d "a request (CSR): waits for the certificate" ;;
	missing) det_state r "named by a configuration, but there is no such file" ;;
	*) det_state r "no certificate in it" ;;
	esac
	det_long file "${IV_PATH[i]}" 3
	if [[ ${IV_ST[i]} == ok ]]; then
		((CUR_SELF)) && det_field issuer "self-signed" || det_field issuer "$CUR_ISS"
		det_field "key type" "${CUR_ALG:-?}${CUR_BITS:+ $CUR_BITS bit}"
		((CUR_CA)) && det_field use "a CA certificate"
	fi
	det_sub "private key"
	case ${IV_KEY[i]} in
	match) det_state g "belongs to it" ;;
	differs) det_state r "does NOT belong to it" ;;
	missing) det_state r "named, but there is no such file" ;;
	encrypted) det_state d "encrypted, not compared" ;;
	noread) det_state d "not readable by you, not compared" ;;
	inside) det_state d "in the PFX file, not compared" ;;
	*) det_state d "none found beside it" ;;
	esac
	[[ -n ${IV_KEYF[i]} ]] && det_long "" "${IV_KEYF[i]}" 2
	if [[ ${IV_ST[i]} == request ]]; then
		x=${CUR_SANS//[!,]/}
		[[ -n $CUR_SANS ]] && x+=,
		det_sub "names (${#x})"
		det_list "" "$CUR_SANS" ","
		det_field "key type" "${CUR_ALG:-?}${CUR_BITS:+ $CUR_BITS bit}"
		cta_mark
		dl_cta d request inspect
		dl_keys "I|install what the CA sent" "C|new request"
		return
	fi
	det_sub "used by"
	if [[ -n ${IV_USE[i]} ]]; then
		det_list "" "${IV_USE[i]}" $'\t'
	else
		dl_wrap "$DI" "No configuration of nginx, Apache, HAProxy, Caddy or Traefik read here names it. Another program may."
	fi
	if [[ ${IV_ST[i]} == ok ]]; then
		x=${CUR_SANS//[!,]/}
		[[ -n $CUR_SANS ]] && x+=,
		det_sub "names (${#x})"
		det_list "" "$CUR_SANS" ","
		det_life
		[[ -n $CUR_FP ]] && det_long sha256 "$CUR_FP" 3
	fi
	for x in ${INV_W[@]+"${INV_W[@]}"}; do dl_wrap "$YE" "$x"; done
	cta_mark
	iv_words "$i"
	dl_cta "$IVC" "$IVS" inspect
	dl_keys "I|install a new one" "F|other format" "C|new request" "V|any file or server" "i|add a folder" "d|take a folder off"
}

det_pv() {
	local i=$1 x n plain opt
	det_head "${PV_NAME[$i]}"
	case ${PV_SAVED[$i]} in
	2) det_state g "saved for acme.sh" ;;
	1) det_state y "partly saved for acme.sh" ;;
	*) det_state d "no key saved for acme.sh" ;;
	esac
	for x in ${PV_VARS[$i]}; do
		n=${x#+}
		n=${n%\?}
		opt=""
		[[ $x == *\? ]] && opt=" (optional)"
		if acct_saved "$n"; then det_field "" "✔ $n$opt"; else det_field "" "· $n$opt"; fi
	done
	det_field acme.sh "--dns ${PV_API[$i]}"
	if [[ ${PV_CB[$i]} == - ]]; then
		det_field certbot "no plugin known here"
	else
		det_field certbot "${PV_CB[$i]}"
		if [[ ${PV_INI[$i]} == - ]]; then
			det_field "" "root's AWS credentials"
		elif ((PV_HASINI[i])); then
			det_field "" "✔ ${LE_DIR}/${PV_ID[$i]}.ini"
		else
			det_field "" "· ${PV_ID[$i]}.ini not written"
		fi
	fi
	local k used="" nl=$'\n'
	for ((k = 0; k < ${#LE_METH[@]}; k++)); do
		[[ ${LE_METH[$k]} == "dns:${PV_ID[$i]}" ]] && used+="${used:+$nl}${LE_NAME[$k]}"
	done
	if [[ -n $used ]]; then
		det_sub "used by"
		det_list "" "$used" "$nl"
	fi
	DL+=("")
	dl_wrap "$TX" "${PV_HELP[$i]}"
	cta_mark
	if [[ ${PV_SAVED[$i]} == 2 ]] || ((PV_HASINI[i])); then dl_cta g saved "change the key"; else dl_cta d "not set" "set the key"; fi
	pv_tester "$i"
	if [[ -n $PT ]]; then
		dl_keys "T|test the key" "d|forget it" "i|new cert"
	else
		dl_keys "d|forget it" "i|new cert"
	fi
}

det_eng_certs() { # eng [auto] : that engine's certificates as one state stack (auto: renewal split)
	local k ok=0 soon=0 bad=0 unk=0 on=0 hand=0 off=0
	for ((k = 0; k < ${#LE_ENG[@]}; k++)); do
		[[ ${LE_ENG[$k]} == "$1" ]] || continue
		case ${LE_AUTO[$k]} in 2) hand=$((hand + 1)) ;; 0) off=$((off + 1)) ;; *) on=$((on + 1)) ;; esac
		if [[ ${LE_ST[$k]} != ok ]]; then
			unk=$((unk + 1))
			continue
		fi
		rec_split "${LE_REC[$k]}"
		days_txt "$CUR_DAYS"
		case $DCODE in g) ok=$((ok + 1)) ;; y) soon=$((soon + 1)) ;; r) bad=$((bad + 1)) ;; *) unk=$((unk + 1)) ;; esac
	done
	((ok + soon + bad + unk)) || return 0
	det_sub "certificates"
	if [[ -n ${2:-} ]]; then
		det_stack renews "auto|$on|g|$on" "by hand|$hand|y|$hand" "off|$off|d|$off"
	else
		det_stack expiry "valid|$ok|g|$ok" "soon|$soon|y|$soon" "expired|$bad|r|$bad" "unknown|$unk|d|$unk"
	fi
}

acct_saved() { [[ $ACCT_NAMES == *" $1 "* ]]; } # VAR : saved in account.conf (the scan's N| lines)
ACCT_NAMES=" "

det_setup() {
	local id=${SU_ID[$1]}
	prim_label
	su_state "$id"
	det_head "$SUN"
	case $id in
	certbot)
		if [[ -n $CB_VER ]]; then
			det_state g "certbot $CB_VER"
			det_field folder "$LE_DIR"
			det_field runs "as root (sudo)"
			det_eng_certs certbot
			DL+=("")
			dl_wrap "$TX" "Enter lists the installed plugins: nginx, webroot, and DNS plugins such as dns-cloudflare or dns-godaddy."
		else
			det_state d "not installed"
			DL+=("")
			dl_wrap "$TX" "Linux: apt install certbot python3-certbot-nginx (or snap install --classic certbot). macOS: brew install certbot. Windows: use acme.sh."
		fi
		;;
	cbsched)
		det_state "$SUC" "${SCHED:-certbot not installed}"
		det_eng_certs certbot auto
		DL+=("")
		dl_wrap "$TX" "certbot renews from a systemd timer (certbot.timer) or a cron line running certbot renew twice a day. Enter turns a disabled timer on, or adds a root cron line when there is none."
		;;
	acme)
		if [[ -n $AC_BIN ]]; then
			det_state g "acme.sh $AC_VER"
			det_field path "$AC_BIN"
			det_field home "$ACME_HOME"
			det_field CA "Let's Encrypt (--server letsencrypt)"
			det_field runs "as you (no sudo)"
			det_eng_certs acme
		else
			det_state d "not installed"
			det_field home "$ACME_HOME"
			DL+=("")
			dl_wrap "$TX" "A shell script (no Python) with ~150 DNS APIs, GoDaddy included. Enter installs it from get.acme.sh into your home folder and adds its daily cron job."
		fi
		;;
	accron)
		det_state "$SUC" "$SUS"
		det_eng_certs acme auto
		DL+=("")
		dl_wrap "$TX" "acme.sh renews every certificate it holds from one daily cron line (acme.sh --cron). Enter installs or removes that line."
		;;
	legacy)
		det_state y "still installed"
		DL+=("")
		dl_wrap "$TX" "The old self-signed auto-renew job ($AR_TASK) is no longer needed: self-signed certificates were removed from this tool. Enter removes the job; files in tools/ssl/certs stay."
		;;
	esac
	cta_mark
	dl_cta "$SUC" "$SUS" "$PRIM"
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if ((! LOADED)); then
		DL+=("${TX}Reading certificates…${R}")
		return
	fi
	if ((SHEET == 3)); then
		DL+=("${DI}no other certificates found${R}")
		DL+=("")
		dl_wrap "$TX" "Looked in /etc/ssl, /etc/pki/tls and the folders of nginx, Apache, HAProxy, Caddy and Traefik. The system's own CA files are left out."
		local x
		for x in ${INV_W[@]+"${INV_W[@]}"}; do dl_wrap "$YE" "$x"; done
		DL+=("")
		dl_keys "i|add a folder" "V|inspect a file or server"
		return
	fi
	if ((SHEET == 4)); then
		DL+=("${DI}no CA of your own${R}")
		DL+=("")
		dl_wrap "$TX" "For names no public CA signs (example.internal, 10.0.0.5) and for client certificates (mTLS). Whoever has the key of a CA can impersonate any site on machines that trust it, so it gets a passphrase and, better, limits. No trust store is changed here."
		DL+=("")
		dl_keys "i|new CA"
		return
	fi
	if [[ -z $CB_VER && -z $AC_BIN ]]; then
		DL+=("${DI}no certbot and no acme.sh${R}")
		DL+=("")
		dl_wrap "$TX" "Let's Encrypt certificates are issued by certbot or acme.sh. Open SETUP (3) to install one; acme.sh needs no root and has GoDaddy built in."
		return
	fi
	DL+=("${DI}no Let's Encrypt certificates yet${R}")
	DL+=("")
	dl_wrap "$TX" "i requests one. A wildcard (*.example.com) is proven over DNS: with a provider API key (DNS sheet, renews on its own) or with TXT records you add by hand."
	DL+=("")
	dl_keys "i|new certificate"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_le "$GI" ;;
	1) det_pv "$GI" ;;
	2) det_setup "$GI" ;;
	3) det_inv "$GI" ;;
	4) det_ca "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() { # -> KK, this sheet's footer keys by priority
	case $SHEET in
	0) KK=("i|new" "R|renew" "E|domains" "I|install" "d|delete" "A|auto" "X|revoke" "T|dry run" "L|history" "v|inspect") ;;
	1) KK=("T|test" "d|forget" "i|new cert") ;;
	2) KK=() ;;
	3) KK=("I|install" "C|request" "F|format" "V|any file or server" "i|add a folder" "d|take one off") ;;
	4) KK=("i|new" "X|revoke" "R|CRL" "F|format" "v|inspect") ;;
	esac
}

sheet_legend() { # -> ST_C / ST_P
	case $SHEET in
	1)
		ST_C="  ${GR}●${R}${DI} saved  ${R}${YE}●${R}${DI} partial  ${R}${DI}○ not set${R}"
		ST_P="  ● saved  ● partial  ○ not set"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} ready  ${R}${YE}●${R}${DI} needs a step  ${R}${DI}○ missing${R}"
		ST_P="  ● ready  ● needs a step  ○ missing"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} ≤ 30 days  ${R}${RE}●${R}${DI} broken  ${R}${DI}○ in no config${R}"
		ST_P="  ● fine  ● ≤ 30 days  ● broken  ○ in no config"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} valid  ${R}${YE}●${R}${DI} ends soon  ${R}${RE}●${R}${DI} expired  ${R}${DI}○ revoked, replaced${R}"
		ST_P="  ● valid  ● ends soon  ● expired  ○ revoked, replaced"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} valid  ${R}${YE}●${R}${DI} ≤ 30 days  ${R}${RE}●${R}${DI} expired${R}"
		ST_P="  ● valid  ● ≤ 30 days  ● expired"
		;;
	esac
}

sheet_counts() {
	CNP="${COUNT} shown  ·  ${NEXP} expiring"
	((SHEET >= 3)) && CNP="${COUNT} shown"
	return 0
}

empty_msg() { # -> EMSG
	if ((! LOADED)); then
		EMSG="reading certificates…"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((SHEET == 3)); then
		EMSG="no other certificates — i adds a folder"
	elif ((SHEET == 4)); then
		EMSG="no CA of your own — i makes one"
	elif [[ -z $CB_VER && -z $AC_BIN ]]; then
		EMSG="no certbot or acme.sh — see SETUP (3)"
	else
		EMSG="no certificates — i requests one"
	fi
}

header_right2() { # cols -> H2 / H2P
	local a b
	if ((! LOADED)); then
		H2P="reading…"
		H2="${DI}${H2P}${R}"
		return
	fi
	if [[ -n $CB_VER ]]; then a="certbot $CB_VER"; else a="no certbot"; fi
	if [[ -n $AC_BIN ]]; then b="acme.sh $AC_VER"; else b="no acme.sh"; fi
	H2P="$a  ·  $b"
	((${#SUBTITLE} + 5 + ${#H2P} > $1)) && H2P="$a · $b"
	((${#SUBTITLE} + 5 + ${#H2P} > $1)) && H2P=""
	if [[ -z $CB_VER && -z $AC_BIN ]]; then H2="${YE}${H2P}${R}"; else H2="${DI}${H2P}${R}"; fi
}

on_return() { start_scan; }

q_arg() { # word -> QA, quoted for display when it needs it
	if [[ $1 =~ ^[-A-Za-z0-9_./:=@%+,]+$ ]]; then
		QA=$1
	else
		QA=\'${1//\'/\'\\\'\'}\'
	fi
}

cmd_label() { # cmd... -> SHOWN, the command as the user would type it
	local pre="" a out=""
	while (($#)); do
		case $1 in
		as_root)
			needs_sudo && pre+="sudo "
			shift
			;;
		*) break ;;
		esac
	done
	case $1 in
	acme_cmd | acme_tee | acme_env)
		[[ $1 == acme_tee ]] && shift
		if [[ $1 == acme_env ]]; then
			local i
			for ((i = 0; i < ${#EXP_N[@]}; i++)); do pre+="${EXP_N[$i]}=*** "; done
		fi
		shift
		set -- acme.sh "$@"
		;;
	x_copy)
		SHOWN="write $3 (the certificates in the right order)"
		return
		;;
	ini_write)
		SHOWN="${pre}write $3 (mode 0600, the values are not shown)"
		return
		;;
	esac
	for a in "$@"; do
		q_arg "$a"
		out+="${out:+ }$QA"
	done
	SHOWN="${pre}${out}"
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}-${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              re-read everything"
		""
		"${A}certs${R}          ${B}Enter${R} details ${DI}·${R} ${B}i${R} new ${DI}(wildcards too)${R}"
		"               ${B}R${R} renew ${DI}·${R} ${B}E${R} change domains ${DI}·${R} ${B}I${R} install + reload"
		"               ${B}A${R} auto-renew ${DI}·${R} ${B}T${R} dry run ${DI}·${R} ${B}X${R} revoke ${DI}·${R} ${B}d${R} delete"
		"               ${B}L${R} renewal history ${DI}·${R} ${B}v${R} inspect the chain and the key"
		"${A}dns${R}            ${B}Enter${R} set the API key ${DI}·${R} ${B}T${R} test ${DI}·${R} ${B}d${R} forget"
		"${A}setup${R}          ${B}Enter${R} install / upgrade / renewal job on-off"
		"${A}inventory${R}      ${B}Enter${R} inspect ${DI}·${R} ${B}i${R} add a folder ${DI}·${R} ${B}d${R} take it off"
		"               ${B}I${R} install the signed certificate a CA sent"
		"${A}ca${R}             ${B}i${R} new CA or certificate ${DI}·${R} ${B}X${R} revoke ${DI}·${R} ${B}R${R} write the CRL"
		"${A}anywhere${R}       ${B}V${R} inspect a file or host:port ${DI}·${R} ${B}C${R} request (CSR)"
		"               ${B}F${R} another format: PFX, PEM, DER"
		"${A}status${R}         ${GR}●${R} valid  ${YE}●${R} ≤ 30 days  ${RE}●${R} expired"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch"
		""
	)
	help_box
}

# --- Engines ----------------------------------------------------------------
acme_cmd() { "$AC_BIN" --home "$ACME_HOME" "$@"; }
acme_tee() { # file args... : acme.sh, its output also kept in file
	local f=$1
	shift
	acme_cmd "$@" 2>&1 | tee "$f"
	return "${PIPESTATUS[0]}"
}
EXP_N=() EXP_V=()
acme_env() { # args... : acme.sh with EXP_N/EXP_V exported (a subshell: never in argv)
	(
		local i
		for ((i = 0; i < ${#EXP_N[@]}; i++)); do export "${EXP_N[$i]}=${EXP_V[$i]}"; done
		acme_cmd "$@"
	)
}

ini_write() { # tmpfile target : root-owned 0600 copy of a credentials file
	as_root sh -c 'umask 077 && cat > "$1" && chmod 600 "$1"' sh "$2" <"$1"
}

need_engine() {
	[[ -n $CB_VER || -n $AC_BIN ]] && return 0
	if ((! LOADED)); then
		toast "still reading…" "$YE"
	else
		toast "no certbot or acme.sh — install one on SETUP (3)" "$RE"
	fi
	return 1
}

need_eng_of() { # index : 0 when the certificate's engine is installed
	if [[ ${LE_ENG[$1]} == acme ]]; then
		[[ -n $AC_BIN ]] && return 0
		toast "acme.sh not found — SETUP (3)" "$RE"
	else
		[[ -n $CB_VER ]] && return 0
		toast "certbot not found — SETUP (3)" "$RE"
	fi
	return 1
}

ecc_flag() { # index -> ECCF (array: --ecc or nothing)
	ECCF=()
	[[ ${LE_ECC[$1]} == 1 ]] && ECCF=(--ecc)
}

cert_text() { ossl x509 -noout -text -fingerprint -sha256 <"$1"; }

# --- Credentials ---------------------------------------------------------------
cred_check() { # form check: what is required, and storable
	local j
	for ((j = 0; j < ${#CN[@]}; j++)); do
		v=${!CW[j]}
		[[ -n $v ]] || v=${CS[j]}
		if [[ -z $v ]]; then
			((CO[j])) && continue
			form_bad "${CW[j]}" "${CN[j]} is required"
			return 1
		fi
		cred_ok "$v" || {
			form_bad "${CW[j]}" "a quote, backslash or newline cannot be stored"
			return 1
		}
	done
	return 0
}

cred_collect() { # provider-index mode : fill EXP_N/EXP_V; mode ask = type them now
	# mode keep: saved values only, missing ones asked. Typed values are
	# offered for saving (CRED_TYPED). 1 when cancelled.
	local i=$1 x n v hint j need=0 c0="" c1="" c2="" c3="" c4="" c5="" c6="" c7=""
	local -a CN=() CW=() CS=() CO=()
	EXP_N=() EXP_V=() CRED_TYPED=0
	form_new
	form_note "${PV_HELP[$i]}"
	form_note "Typed secrets are not shown. They are kept for renewals only (mode 0600)."
	for x in ${PV_VARS[$i]}; do
		n=${x#+}
		n=${n%\?}
		v=""
		acct_get "$n" && v=$AGV
		CN+=("$n") CW+=("c${#CW[@]}") CS+=("$v")
		if [[ $x == *\? ]]; then CO+=(1); else CO+=(0); fi
		j=$((${#CN[@]} - 1))
		[[ $2 != ask && -n $v ]] && continue
		((CO[j])) || need=1
		hint="required"
		((CO[j])) && hint="optional"
		[[ -n $v ]] && hint="empty keeps the saved one"
		if [[ $x == +* ]]; then form_add "${CW[j]}" "$n" text "$v" "$hint"; else form_add "${CW[j]}" "$n" secret "" "$hint"; fi
	done
	if [[ $2 == ask ]] || ((need)); then
		((${#FF_VAR[@]} == 0)) || form_run Continue cred_check || return 1
	fi
	for ((j = 0; j < ${#CN[@]}; j++)); do
		v=${!CW[j]}
		[[ -n $v && $v != "${CS[j]}" ]] && CRED_TYPED=1
		v=${v:-${CS[j]}}
		[[ -n $v ]] || continue
		cred_ok "$v" || {
			printf '\n  %s✖ the saved %s contains a quote or backslash; type it again (Enter on DNS).%s\n' "$RE" "${CN[j]}" "$R"
			return 1
		}
		EXP_N+=("${CN[j]}")
		EXP_V+=("$v")
	done
	return 0
}

cred_save_acme() { # EXP_N/EXP_V -> account.conf
	local i
	gate "write $ACCT" || return 1
	for ((i = 0; i < ${#EXP_N[@]}; i++)); do
		acct_put "${EXP_N[$i]}" "${EXP_V[$i]}" || {
			act_log 1 "write $ACCT"
			return 1
		}
	done
	act_log 0 "write $ACCT   # ${EXP_N[*]-}" # the names, never a value
	chmod 600 "$ACCT" 2>/dev/null
	return 0
}

cred_save_ini() { # provider-index : EXP_N/EXP_V -> /etc/letsencrypt/<id>.ini (0600, root)
	local i=$1 tmp p k vn j v ini="$LE_DIR/${PV_ID[$1]}.ini"
	tmp=$(mktemp "${TMPDIR:-/tmp}/sslm-ini.XXXXXX") || return 1
	chmod 600 "$tmp"
	{
		printf '# %s API credentials for certbot (%s), written by the toolbox SSL manager\n' "${PV_NAME[$i]}" "${PV_CB[$i]}"
		for p in ${PV_INI[$i]}; do
			k=${p%%=*}
			vn=${p#*=}
			v=""
			for ((j = 0; j < ${#EXP_N[@]}; j++)); do [[ ${EXP_N[$j]} == "$vn" ]] && v=${EXP_V[$j]}; done
			[[ -n $v ]] && printf '%s = %s\n' "$k" "$v"
		done
	} >"$tmp"
	run_shown ini_write "$tmp" "$ini"
	local rc=$RC
	rm -f -- "$tmp"
	return "$rc"
}

pv_set() { # Enter / i on the DNS sheet
	sel_gi || return
	action_busy && return
	local i=$GI a
	if [[ -z $AC_BIN && (-z $CB_VER || ${PV_CB[$i]} == -) ]]; then
		toast "install acme.sh (or certbot with a ${PV_ID[$i]} plugin) first — SETUP (3)" "$YE"
		return
	fi
	term_open "API key — ${PV_NAME[$i]}"
	if ! cred_collect "$i" ask; then
		term_close "nothing saved" "$RE"
		return
	fi
	if ((${#EXP_N[@]} == 0)); then
		term_close "nothing to save"
		return
	fi
	printf '\n'
	if [[ -n $AC_BIN ]]; then
		if cred_save_acme; then
			printf '  %s✔ saved for acme.sh in %s%s\n' "$GR" "$ACCT" "$R"
		else
			printf '  %s✖ could not write %s%s\n' "$RE" "$ACCT" "$R"
		fi
	fi
	if [[ -n $CB_VER && ${PV_CB[$i]} != - && ${PV_INI[$i]} != - ]]; then
		ask a "  Also write certbot's ${LE_DIR}/${PV_ID[$i]}.ini? [Y/n] "
		[[ $a == [nN]* ]] || cred_save_ini "$i"
	fi
	pv_tester "$i"
	if [[ -n $PT ]]; then
		ask a "  Test the key now? [Y/n] "
		[[ $a == [nN]* ]] || pv_test_run "$PT"
	fi
	term_close "${PV_NAME[$i]} key saved" "$GR"
}

pv_forget() { # d on the DNS sheet
	sel_gi || return
	action_busy && return
	local i=$GI x n a any=0
	term_open "Forget the key — ${PV_NAME[$i]}"
	printf '  Removes the saved values from %s' "$ACCT"
	((PV_HASINI[i])) && printf '\n  and %s' "$LE_DIR/${PV_ID[$i]}.ini"
	printf '.\n  %sCertificates that use %s then cannot renew on their own.%s\n\n' "$YE" "${PV_NAME[$i]}" "$R"
	if ! { confirm_yes "  Forget it? [y/N] " && gate "remove the ${PV_NAME[$i]} key from $ACCT"; }; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	for x in ${PV_VARS[$i]}; do
		n=${x#+}
		n=${n%\?}
		if acct_get "$n"; then
			acct_put "$n" "" && any=1
		fi
	done
	((any)) && act_log 0 "write $ACCT   # ${PV_NAME[$i]} key removed"
	((any)) && printf '  %s✔ removed from account.conf%s\n' "$GR" "$R"
	if ((PV_HASINI[i])); then
		printf '\n'
		run_shown as_root rm -f -- "$LE_DIR/${PV_ID[$i]}.ini"
	fi
	term_close "${PV_NAME[$i]} key forgotten" "$GR"
}

# A key check without the secret in argv: the header goes in a 0600 file
# that curl reads with -H @file (curl 7.55+).
pv_test_run() { # gd | cf | dns:PROVIDER : uses EXP_N/EXP_V
	local kind=$1 hdr body code url j k="" s="" t=""
	if ! command -v curl >/dev/null 2>&1 && [[ $kind != dns:route53 ]]; then
		printf '  %scurl is not installed — cannot test.%s\n' "$YE" "$R"
		return 1
	fi
	if [[ $kind == dns:* ]]; then
		printf '\n'
		((ACT_ON)) && act_status "asking ${kind#dns:}…"
		pv_test_zones "${kind#dns:}"
		return
	fi
	for ((j = 0; j < ${#EXP_N[@]}; j++)); do
		case ${EXP_N[$j]} in
		GD_Key) k=${EXP_V[$j]} ;;
		GD_Secret) s=${EXP_V[$j]} ;;
		CF_Token) t=${EXP_V[$j]} ;;
		esac
	done
	hdr=$(mktemp "${TMPDIR:-/tmp}/sslm-h.XXXXXX") || return 1
	body="$hdr.body"
	chmod 600 "$hdr"
	if [[ $kind == gd ]]; then
		printf 'Authorization: sso-key %s:%s\nAccept: application/json\n' "$k" "$s" >"$hdr"
		url="https://api.godaddy.com/v1/domains?limit=20"
	else
		printf 'Authorization: Bearer %s\n' "$t" >"$hdr"
		url="https://api.cloudflare.com/client/v4/user/tokens/verify"
	fi
	printf '\n  %s$ curl -H @<header file> %s%s\n' "$DI" "$url" "$R"
	code=$(curl -sS -m 20 -o "$body" -w '%{http_code}' -H "@$hdr" "$url" 2>&1)
	rm -f -- "$hdr"
	local txt=""
	[[ -r $body ]] && txt=$(<"$body")
	rm -f -- "$body"
	case $kind:$code in
	gd:200)
		local n=0 rest=$txt
		while [[ $rest == *'"domain":'* ]]; do
			rest=${rest#*'"domain":'}
			n=$((n + 1))
		done
		printf '  %s✔ the key works — %s domain(s) visible to it.%s\n' "$GR" "$n" "$R"
		;;
	gd:401) printf '  %s✖ 401: the key or secret is wrong (or a Test key: use a Production key).%s\n' "$RE" "$R" ;;
	gd:403)
		printf '  %s✖ 403: GoDaddy refuses DNS API access for this account.%s\n' "$RE" "$R"
		printf '  %sGoDaddy restricts its API (it has required 10+ domains or a Domain Pro\n  plan). Use manual DNS, or move the DNS to a provider with an open API\n  (e.g. Cloudflare) while keeping the domain at GoDaddy.%s\n' "$YE" "$R"
		;;
	cf:200)
		if [[ $txt == *'"active"'* ]]; then
			printf '  %s✔ the token is valid and active.%s\n' "$GR" "$R"
		else
			printf '  %s● the token answered, but is not active.%s\n' "$YE" "$R"
		fi
		;;
	*)
		printf '  %s✖ HTTP %s%s\n' "$RE" "${code:-no answer}" "$R"
		[[ -n $txt ]] && printf '  %s%s%s\n' "$DI" "${txt:0:200}" "$R"
		;;
	esac
}

# The other providers: the key is good when it lists the zones. The dns tool has
# the requests and hands the key to curl through stdin; its code is loaded in a
# subshell instead of being copied here.
DNS_RUN="$SCRIPT_DIR/../dns/run.sh"
pv_tester() { # provider-index -> PT ("" = no test)
	PT=${PV_TEST[$1]}
	[[ -z $PT && -r $DNS_RUN ]] || return 0
	case ${PV_ID[$1]} in digitalocean | linode | vultr | porkbun | namecheap | route53) PT="dns:${PV_ID[$1]}" ;; esac
}
pv_test_zones() ( # provider
	# shellcheck source=../dns/run.sh
	. "$DNS_RUN"
	prov_keys() { # the values typed or saved here, not only those in account.conf
		local v n=0 j
		K1="" K2="" K3=""
		prov_vars "$1"
		for v in $PVV; do
			n=$((n + 1))
			for ((j = 0; j < ${#EXP_N[@]}; j++)); do [[ ${EXP_N[j]} == "$v" ]] && printf -v "K$n" '%s' "${EXP_V[j]}"; done
			v=K$n
			[[ -n ${!v} ]] || return 1
		done
	}
	bg_dir && TD=$BG_DIR
	if ! read_pages zones "$1" "" ""; then
		ctl_clean AE "$AE"
		printf '  %s✖ %s%s\n' "$RE" "$AE" "$R"
		exit 1
	fi
	printf '  %s✔ the key works: it lists %s zone(s).%s\n' "$GR" "${#RP_L[@]}" "$R"
	printf '  %sWhether it may change records too is not tested.%s\n' "$DI" "$R"
)

pv_test() { # T on the DNS sheet
	sel_gi || return
	action_busy && return
	local i=$GI
	pv_tester "$i"
	if [[ -z $PT ]]; then
		toast "T: no key test for ${PV_NAME[$i]} — a real request (i) will tell" "$YE"
		return
	fi
	term_open "Test the key — ${PV_NAME[$i]}"
	if ! cred_collect "$i" keep; then
		term_close "test cancelled" "$RE"
		return
	fi
	if pv_test_run "$PT"; then term_close "test done"; else term_close "test failed" "$RE"; fi
}

# --- New certificate (also E: change the domains of one) ------------------------
dom_ok() { [[ $1 =~ ^(\*\.)?([A-Za-z0-9]([-A-Za-z0-9]*[A-Za-z0-9])?\.)+[A-Za-z0-9][-A-Za-z0-9]*$ ]]; }

le_prov_ready() { # provider-index : its key is saved for the engine in use (or either one)
	[[ $eng != certbot && ${PV_SAVED[$1]} == 2 ]] || [[ $eng != acme && ${PV_HASINI[$1]} == 1 ]]
}

ca_pick() { # certificate-index|- -> CAW, acme.sh's name of its CA ; CAL, those to choose from
	# The names are acme.sh's (wiki "Server"). Buypass is not among them: it issues
	# no certificates since 2025-10-31 (buypass.com).
	CAW=letsencrypt CAL="letsencrypt|zerossl"
	[[ $1 != - ]] || return 0
	case ${LE_CA[$1]} in
	*zerossl.com) CAW=zerossl ;;
	dv.acme-v02.api.pki.goog) CAW=google ;;
	acme.ssl.com) CAW=sslcom ;;
	*actalis.com) CAW=actalis ;;
	esac
	case "|$CAL|" in *"|$CAW|"*) ;; *) CAL+="|$CAW" ;; esac
}
zs_account() { [[ -s $ACME_HOME/ca/acme.zerossl.com/v2/DV90/account.json ]]; } # acme.sh has an account at ZeroSSL

le_new_live() { # form hook: the fields the method and engine use
	local f e=${eng:-${eng_f%.sh}} PVI=-1
	local -a dl=()
	for f in prov api_o w em ksc ksr cn_f dw al pc cas; do form_off "$f" 1; done
	form_off st 0
	FORM_NOTES=()
	if [[ $e == acme ]]; then
		form_off cas 0
		[[ $cas == letsencrypt ]] || form_off st 1
		if [[ $cas == zerossl ]]; then
			form_off em 0
			if zs_account; then f="Leave the e-mail empty to keep the account."; else f="acme.sh makes an account there with your e-mail address first."; fi
			form_note "ZeroSSL: free, 90 days, no test CA. $f"
		fi
		[[ $ei == - || $cas == "$CAW" ]] || form_note "It comes from $CAW now: with this request it moves to $cas."
	fi
	case $m in
	api)
		form_off prov 0
		form_note "DNS, automatic with the provider's API key; it renews on its own."
		if [[ $prov == other ]]; then
			form_off api_o 0
		elif pv_of_id "$prov"; then
			f="no key saved yet"
			[[ $e == acme && ${PV_SAVED[$PVI]} == 2 ]] && f="key saved"
			[[ $e == certbot && ${PV_HASINI[$PVI]} == 1 ]] && f="key saved"
			[[ $e == certbot && ${PV_CB[$PVI]} == - ]] && f="no certbot plugin — use acme.sh"
			form_note "${PV_NAME[$PVI]}: $f"
		fi
		;;
	manual) form_note "DNS: you add TXT records by hand, at every renewal too." ;;
	nginx) form_note "HTTP, through the nginx running here. The names must point at this machine (port 80)." ;;
	webroot)
		form_off w 0
		form_note "HTTP, a file in the site's folder. The names must point at this machine (port 80)."
		;;
	standalone) form_note "HTTP, a short-lived server on port 80. The names must point at this machine." ;;
	esac
	if [[ $doms == *"*."* ]]; then
		[[ $m == api || $m == manual ]] || form_note "A wildcard can only be proven over DNS: choose api or manual."
		read -ra dl <<<"${doms//,/ }"
		for f in "${dl[@]}"; do
			[[ $f == "*."?* && " ${dl[*]} " != *" ${f#\*.} "* ]] &&
				form_note "$f does not cover ${f#\*.} itself — add it to the list if needed."
		done
	fi
	[[ $more == y ]] || return 0
	form_off em 0
	[[ $e == certbot || $cas == letsencrypt ]] && form_off pc 0
	[[ $kt == ec ]] && form_off ksc 0
	[[ $kt == rsa ]] && form_off ksr 0
	[[ $e == certbot && $ei == - ]] && form_off cn_f 0
	[[ $m == api ]] && form_off dw 0
	[[ $e == acme && ($m == api || $m == manual) ]] && form_off al 0
	return 0
}

le_new_check() { # form check
	local d e=${eng:-${eng_f%.sh}} PVI=-1 wild=0
	local pcre='^[A-Za-z0-9][A-Za-z0-9 ._-]*$' # in a variable: a space in an inline regex needs quoting bash 3.2 reads differently
	local -a dl=()
	read -ra dl <<EOF2
${doms//,/ }
EOF2
	((${#dl[@]})) || {
		form_bad doms "which domains?"
		return 1
	}
	for d in "${dl[@]}"; do
		dom_ok "$d" || {
			form_bad doms "\"$d\" is not a domain name"
			return 1
		}
		[[ $d == "*."* ]] && wild=1
	done
	if ((wild)) && [[ $m != api && $m != manual ]]; then
		form_bad m "a wildcard can only be proven over DNS: api or manual"
		return 1
	fi
	if [[ $m == api && $prov == other ]]; then
		if [[ $e == certbot || ! $api_o =~ ^dns_[a-z0-9_]+$ ]]; then
			form_bad api_o "an acme.sh DNS API name, dns_xxx (acme.sh only)"
			return 1
		fi
	elif [[ $m == api && $e == certbot ]]; then
		pv_of_id "$prov" && [[ ${PV_CB[$PVI]} != - ]] || {
			form_bad prov "no certbot plugin is known for $prov — use acme.sh"
			return 1
		}
	fi
	if [[ $m == webroot && $w != /* ]]; then
		form_bad w "an absolute path"
		return 1
	fi
	if [[ $e == acme && $cas == zerossl && -z $em ]] && ! zs_account; then
		form_bad em "ZeroSSL needs an e-mail address for the account"
		return 1
	fi
	[[ $more == y || ($e == acme && $cas == zerossl) ]] || return 0
	if [[ -n $em && ! $em =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
		form_bad em "\"$em\" is not an e-mail address"
		return 1
	fi
	[[ $more == y ]] || return 0
	if [[ $e == certbot && -n $cn_f && ! $cn_f =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
		form_bad cn_f "letters, digits, dot, dash and underscore"
		return 1
	fi
	if [[ $m == api && -n $dw ]] && { [[ ! $dw =~ ^[0-9]{1,4}$ ]] || ((10#$dw > 3600)); }; then
		form_bad dw "a number of seconds up to 3600"
		return 1
	fi
	if [[ $e == acme && ($m == api || $m == manual) && -n $al ]] && { [[ $al == "*."* ]] || ! dom_ok "$al"; }; then
		form_bad al "\"$al\" is not a domain name"
		return 1
	fi
	if [[ -n $pc && ! $pc =~ $pcre ]]; then
		form_bad pc "letters, digits, spaces, dot and dash"
		return 1
	fi
	return 0
}

le_new() { # [index to change] : the request wizard
	local ei=${1:--} eng="" doms="" d m mdef p pdef="" pch="" w kt="" st a cname="" oecc=0 obits="" curve srv=letsencrypt
	local eng_f=acme.sh prov api_o="" more em ks="" ksc ksr cn_f dw al pc cas=letsencrypt CAW CAL
	local -a dl=() args=()
	[[ $ei != - ]] && oecc=${LE_ECC[$ei]}
	need_engine || return
	action_busy && return
	if [[ $ei != - ]]; then
		eng=${LE_ENG[$ei]}
		cname=${LE_NAME[$ei]}
		doms=${LE_DOMS[$ei]}
		[[ ${LE_ST[$ei]} == ok ]] && rec_split "${LE_REC[$ei]}" && obits=$CUR_BITS && [[ -n $CUR_SANS ]] && doms=$CUR_SANS
		doms=${doms//,/ }
		term_open "Change domains — $cname"
	else
		term_open "New certificate"
		if [[ -z $AC_BIN ]]; then eng=certbot; elif [[ -z $CB_VER ]]; then eng=acme; fi
	fi
	# The default method: what it uses now, else what this machine can do.
	mdef=standalone
	command -v nginx >/dev/null 2>&1 && mdef=nginx
	[[ $doms == *"*."* ]] && mdef=manual
	if [[ $ei != - ]]; then
		case ${LE_METH[$ei]} in
		dns:manual) mdef=manual ;;
		dns:*) mdef=api pdef=${LE_METH[$ei]#dns:} ;;
		nginx | webroot | standalone) mdef=${LE_METH[$ei]} ;;
		esac
	fi
	for ((p = 0; p < ${#PV_ID[@]}; p++)); do
		[[ $eng == certbot && ${PV_CB[$p]} == - ]] && continue
		pch+="${pch:+|}${PV_ID[$p]}"
		[[ -z $pdef ]] && le_prov_ready "$p" && pdef=${PV_ID[$p]}
	done
	[[ $eng != certbot ]] && pch+="|other"
	case "|$pch|" in *"|${pdef:-godaddy}|"*) ;; *) api_o=dns_${pdef#dns_} pdef=other ;; esac
	form_new
	form_add doms domains text "$doms" "space-separated, e.g. example.com *.example.com"
	[[ -n $eng ]] || form_add eng_f engine pick acme.sh "" "acme.sh|certbot"
	ca_pick "$ei"
	form_add cas CA pick "$CAW" "Let's Encrypt unless you have a reason" "$CAL"
	form_add m "prove by" pick "$mdef" "" "api|manual|nginx|webroot|standalone"
	form_add prov "DNS provider" pick "${pdef:-godaddy}" "its API key is asked next when it is not saved" "$pch"
	form_add api_o "acme.sh DNS API" text "$api_o" "its name in the acme.sh wiki: dns_xxx"
	form_add w "site folder" text /var/www/html "the webroot, an absolute path"
	[[ $ei == - ]] && form_add kt "key type" pick ec "" "ec|rsa"
	form_add st "staging test" yn n "against the test CA first: no rate limits, untrusted certificate"
	# There is no company / organization field on purpose: Let's Encrypt
	# certifies domain names only and drops every other subject field.
	form_add more "more options" yn n "e-mail, key size, DNS wait, chain"
	form_add em "account e-mail" text "" "empty = keep the current one"
	curve=384
	[[ $eng == certbot ]] && curve=256 # its own default
	form_add ksc curve pick "$curve" "" "256|384"
	form_add ksr "RSA key size" pick 2048 "" "2048|3072|4096"
	form_add cn_f "certificate name" text "" "empty = the first domain"
	form_add dw "DNS wait" text "" "seconds for the record to spread; empty = the default"
	form_add al "alias domain" text "" "prove through a CNAME _acme-challenge.<name> → _acme-challenge.<alias>"
	form_add pc "preferred chain" text "" "its root's name; empty = Let's Encrypt's default"
	form_run Continue le_new_check le_new_live || {
		term_close "cancelled"
		return
	}
	[[ -n $eng ]] || eng=${eng_f%.sh}
	# read -a splits without globbing: "*.example.com" stays a name.
	read -ra dl <<EOF2
${doms//,/ }
EOF2
	# acme.sh names the certificate after its first domain: keep it first.
	if [[ $ei != - && $eng == acme && ${dl[0]} != "$cname" ]]; then
		local -a re=("$cname")
		for d in "${dl[@]}"; do [[ $d == "$cname" ]] || re+=("$d"); done
		dl=("${re[@]}")
		printf '  %s(%s stays first: acme.sh names the certificate after it)%s\n' "$DI" "$cname" "$R"
	fi
	[[ $eng == acme ]] || cas=letsencrypt
	srv=$cas
	[[ $cas == letsencrypt ]] || st=n pc=""
	[[ $st == y ]] && srv=letsencrypt_test
	if [[ $st == y ]]; then st=1; else st=0; fi
	if [[ $more == y ]]; then
		[[ $kt == ec ]] && ks=$ksc
		[[ $kt == rsa ]] && ks=$ksr
		[[ $eng == certbot && $ei == - ]] && cname=$cn_f
		if [[ $m == api && -n $dw ]]; then dw=$((10#$dw)); else dw=""; fi
		[[ $eng == acme && ($m == api || $m == manual) ]] || al=""
	else
		[[ $cas == zerossl ]] || em=""
		dw="" al="" pc=""
	fi
	local pvi=-1 api="" ini=""
	if [[ $m == api ]]; then
		if [[ $prov == other ]]; then
			api=$api_o
		else
			pv_of_id "$prov"
			pvi=$PVI
			api=${PV_API[$pvi]}
		fi
		if [[ $eng == certbot ]]; then
			[[ ${PV_ID[$pvi]} == godaddy ]] && printf '  %scertbot needs the third-party plugin: pip install certbot-dns-godaddy\n  (in certbot'"'"'s own Python; SETUP → certbot lists the installed plugins).%s\n' "$DI" "$R"
			if [[ ${PV_INI[$pvi]} != - ]]; then
				ini="$LE_DIR/${PV_ID[$pvi]}.ini"
				if ((! PV_HASINI[pvi])); then
					if ! cred_collect "$pvi" keep || ! cred_save_ini "$pvi"; then
						term_close "cancelled — no credentials" "$RE"
						return
					fi
				fi
			fi
		else
			EXP_N=() EXP_V=()
			if ((pvi >= 0)); then
				if ! cred_collect "$pvi" keep; then
					term_close "cancelled — no credentials" "$RE"
					return
				fi
				if ((CRED_TYPED)); then
					ask a "  Save it for renewals (account.conf)? [Y/n] "
					[[ $a == [nN]* ]] || { cred_save_acme && printf '  %s✔ saved%s\n' "$GR" "$R"; }
				fi
			else
				local names nm v
				printf '\n  %sThe variables %s needs are listed in the acme.sh wiki (dnsapi).%s\n' "$DI" "$api" "$R"
				ask names "  variable names (space-separated) "
				for nm in $names; do
					if [[ ! $nm =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
						printf '\n  %s✖ "%s" is not a variable name.%s\n' "$RE" "$nm" "$R"
						term_close "cancelled" "$RE"
						return
					fi
					ask_secret v "  $nm "
					EXP_N+=("$nm")
					EXP_V+=("$v")
				done
				printf '  %sacme.sh saves them in account.conf after the first success.%s\n' "$DI" "$R"
			fi
		fi
	fi

	# The command.
	if [[ $eng == certbot ]]; then
		case $m in
		nginx) args=(--nginx) ;;
		standalone) args=(certonly --standalone) ;;
		webroot) args=(certonly --webroot -w "$w") ;;
		manual) args=(certonly --manual --preferred-challenges dns) ;;
		api)
			args=(certonly --authenticator "${PV_CB[$pvi]}")
			[[ -n $ini ]] && args+=("--${PV_CB[$pvi]}-credentials" "$ini")
			;;
		esac
		[[ -n $kt ]] && { if [[ $kt == ec ]]; then args+=(--key-type ecdsa); else args+=(--key-type rsa); fi; }
		if [[ -n $ks ]]; then
			if [[ $kt == ec ]]; then args+=(--elliptic-curve "secp${ks}r1"); else args+=(--rsa-key-size "$ks"); fi
		fi
		((st)) && args+=(--staging)
		[[ -n $cname ]] && args+=(--cert-name "$cname")
		# --email is used when certbot registers its account (the first
		# request); a registered account keeps its address.
		[[ -n $em ]] && args+=(--email "$em")
		[[ -n $dw && $m == api ]] && args+=("--${PV_CB[$pvi]}-propagation-seconds" "$dw")
		[[ -n $pc ]] && args+=(--preferred-chain "$pc")
		for d in "${dl[@]}"; do args+=(-d "$d"); done
		printf '\n'
		cmd_label as_root certbot "${args[@]}"
		printf '  %s\n\n' "$SHOWN"
		[[ -n $em ]] && printf '  %sAn account certbot already registered keeps its e-mail; change that one\n  with: certbot update_account --email %s%s\n\n' "$DI" "$em" "$R"
		if ! confirm_yes "  Request it? [y/N] "; then
			printf '  cancelled — nothing requested.\n'
			term_close "cancelled"
			return
		fi
		[[ $m == manual ]] && printf '\n  %scertbot shows each TXT record and waits: add it at your DNS provider,\n  wait a minute, then press Enter in certbot.%s\n' "$YE" "$R"
		printf '\n'
		if ! run_shown as_root certbot "${args[@]}"; then
			term_close "certbot failed (code $RC)" "$RE"
			return
		fi
		[[ $m == manual ]] && printf '\n  %sManual DNS certificates do not renew on their own: R repeats the TXT steps.%s\n' "$YE" "$R"
		if [[ $m != nginx ]]; then
			ask a "  Set a command to run after each renewal (e.g. reload nginx)? [y/N] "
			[[ $a == [yY]* ]] && cb_hook_body "${cname:-${dl[0]#\*.}}"
		fi
		term_close "certificate issued" "$GR"
		return
	fi
	# acme.sh
	args=(--issue --server "$srv")
	for d in "${dl[@]}"; do args+=(-d "$d"); done
	case $m in
	nginx) args+=(--nginx) ;;
	standalone) args+=(--standalone) ;;
	webroot) args+=(-w "$w") ;;
	manual) args+=(--dns --yes-I-know-dns-manual-mode-enough-go-ahead-please) ;;
	api) args+=(--dns "$api") ;;
	esac
	if [[ -n $kt ]]; then
		if [[ $kt == ec ]]; then args+=(--keylength "ec-${ks:-384}"); else args+=(--keylength "${ks:-2048}"); fi
		# Since 3.1.8 acme.sh takes ec-256 only with --force; here it was picked by hand.
		[[ $kt$ks == ec256 ]] && args+=(--force)
	elif ((oecc)); then # other domains, the same kind of key
		case $obits in 256 | 384 | 521) ;; *) obits=384 ;; esac
		args+=(--keylength "ec-$obits")
	fi
	[[ -n $dw && $m == api ]] && args+=(--dnssleep "$dw")
	[[ -n $al ]] && args+=(--challenge-alias "$al")
	[[ -n $pc ]] && args+=(--preferred-chain "$pc")
	[[ $ei != - ]] && args+=(--force)
	printf '\n'
	# acme.sh keeps the e-mail on its CA account, not on a request: it is
	# registered (a new account) and updated (an existing one) first.
	if [[ -n $em ]]; then
		cmd_label acme_cmd --register-account -m "$em" --server "$srv"
		printf '  %s\n' "$SHOWN"
		cmd_label acme_cmd --update-account -m "$em" --server "$srv"
		printf '  %s\n' "$SHOWN"
	fi
	if [[ $m == api ]]; then cmd_label acme_env "${args[@]}"; else cmd_label acme_cmd "${args[@]}"; fi
	printf '  %s\n\n' "$SHOWN"
	if ! confirm_yes "  Request it? [y/N] "; then
		printf '  cancelled — nothing requested.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	if [[ -n $em ]]; then
		if ! run_shown acme_cmd --register-account -m "$em" --server "$srv"; then
			term_close "acme.sh could not register the account (code $RC)" "$RE"
			return
		fi
		run_shown acme_cmd --update-account -m "$em" --server "$srv" ||
			printf '  %s(the e-mail of the existing account was not changed — the request goes on)%s\n' "$YE" "$R"
		printf '\n'
	fi
	local ecc=0
	[[ $kt == ec ]] && ecc=1
	((oecc)) && ecc=1
	if [[ $m == manual ]]; then
		acme_manual "${dl[0]}" "$ecc" "$st" "${args[@]}"
		return
	fi
	if [[ $m == api ]]; then run_shown acme_env "${args[@]}"; else run_shown acme_cmd "${args[@]}"; fi
	if ((RC != 0 && RC != 2)); then
		term_close "acme.sh failed (code $RC)" "$RE"
		return
	fi
	ask a "  Install it now (copy to a folder + reload command)? [Y/n] "
	[[ $a == [nN]* ]] || acme_install_body "${dl[0]}" "$ecc" "" ""
	term_close "certificate issued" "$GR"
}

# Manual DNS on acme.sh is two runs: the first prints the TXT records and
# stops, the second (--renew) asks Let's Encrypt to check them.
acme_manual() { # main-domain ecc staging issue-args... (prints; ends with term_close)
	local main=$1 ecc=$2 st=$3 out a n=0 line dom="" val
	shift 3
	local -a tn=() tv=() rargs=(--renew -d "$main" --force --yes-I-know-dns-manual-mode-enough-go-ahead-please)
	((ecc)) && rargs+=(--ecc)
	out=$(mktemp "${TMPDIR:-/tmp}/sslm-acme.XXXXXX") || {
		term_close "no temp file" "$RE"
		return
	}
	run_shown acme_tee "$out" "$@"
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in
		*"Domain: '"*)
			dom=${line#*Domain: \'}
			dom=${dom%%\'*}
			;;
		*"TXT value: '"*)
			val=${line#*TXT value: \'}
			val=${val%%\'*}
			[[ -n $dom ]] && tn+=("$dom") tv+=("$val")
			dom=""
			;;
		esac
	done <"$out"
	rm -f -- "$out"
	if ((${#tn[@]} == 0)); then
		if ((RC == 0)); then
			ask a "  Install it now (copy to a folder + reload command)? [Y/n] "
			[[ $a == [nN]* ]] || acme_install_body "$main" "$ecc" "" ""
			term_close "certificate issued" "$GR"
		else
			term_close "acme.sh failed (code $RC) — no TXT records were given" "$RE"
		fi
		return
	fi
	((RC != 0)) && printf '  %s(acme.sh stops here on purpose in manual mode: the records come next)%s\n' "$DI" "$R"
	printf '\n  %sAdd these TXT records at your DNS provider (GoDaddy: Domain → DNS →\n  Add record, type TXT, name without the domain part):%s\n\n' "$B" "$R"
	for ((n = 0; n < ${#tn[@]}; n++)); do
		printf '    %s%-40s%s TXT  %s%s%s\n' "$A" "${tn[$n]}" "$R" "$GR" "${tv[$n]}" "$R"
	done
	((${#tn[@]} > 1)) && printf '\n  %sThe same name can need two values (wildcard + bare domain): add both,\n  do not replace one with the other.%s\n' "$DI" "$R"
	while :; do
		printf '\n'
		ask a "  Enter = verify now · c = check DNS first · q = stop (records stay valid for a while) "
		case $a in
		q | Q)
			printf '\n  %sLater: the same R on this certificate continues where this stopped.%s\n' "$DI" "$R"
			term_close "stopped — TXT records pending" "$YE"
			return
			;;
		c | C)
			for ((n = 0; n < ${#tn[@]}; n++)); do txt_check "${tn[$n]}" "${tv[$n]}"; done
			;;
		*) break ;;
		esac
	done
	printf '\n'
	if run_shown acme_cmd "${rargs[@]}"; then
		printf '\n  %sYou can delete the TXT records now. Renewal is by hand: R in ~60 days.%s\n' "$DI" "$R"
		ask a "  Install it now (copy to a folder + reload command)? [Y/n] "
		[[ $a == [nN]* ]] || acme_install_body "$main" "$ecc" "" ""
		term_close "certificate issued" "$GR"
	else
		printf '\n  %sThe DNS may not have spread yet: wait a few minutes, then R on this\n  certificate tries again with the same records.%s\n' "$YE" "$R"
		term_close "verification failed (code $RC)" "$RE"
	fi
}

txt_check() { # name value : is the TXT record visible at a public resolver?
	local out=""
	if command -v dig >/dev/null 2>&1; then
		out=$(dig +short TXT "$1" @8.8.8.8 2>/dev/null)
	elif command -v nslookup >/dev/null 2>&1; then
		out=$(MSYS_NO_PATHCONV=1 nslookup -type=TXT "$1" 8.8.8.8 2>/dev/null)
	else
		printf '  %sno dig or nslookup here — cannot check.%s\n' "$YE" "$R"
		return
	fi
	if [[ $out == *"$2"* ]]; then
		printf '  %s✔ %s has the value%s\n' "$GR" "$1" "$R"
	else
		printf '  %s● %s: not visible yet at 8.8.8.8%s\n' "$YE" "$1" "$R"
	fi
}

# --- Inspect: any certificate file, or a server the user names --------------------
# Everything in a certificate is chosen by whoever made it: names reach the
# screen through ctl_clean only, and never a command line or arithmetic.
# x_load fills X_* (one entry per certificate, from 1) and leaves them as
# c<N>.pem in TMPD; x_chain works out the order; x_report fills XL, the text.
SPLIT_AWK='{ sub(/\r$/, "") }
/^-----BEGIN / { on = 0 }
/^-----BEGIN (TRUSTED |X509 )?CERTIFICATE-----$/ { n++; on = (n <= MAX) }
on { print > ("c" n ".pem") }
/^-----END / { if (on) close("c" n ".pem"); on = 0 }
END { print n + 0 }'
X_MAX=12
X_SEQ=0

x_begin() { # a fresh folder of this process for the public certificates
	bg_dir || return 1
	X_SEQ=$((X_SEQ + 1))
	TMPD="$BG_DIR/x.$X_SEQ"
	(umask 077 && mkdir -- "$TMPD") || return 1
	XN=0 XTOTAL=0 X_KEY=0 X_KIND="" X_ERR="" X_ORD=() X_EXTRA=() X_CHAIN="" XL=() X_BAD=0
	X_REC=("") X_SUBJ=("") X_ISSU=("") X_SKI=("") X_AKI=("") X_SER=("") X_SIG=("") X_OCSP=("") X_AIA=("") X_MUST=("") X_PUB=("")
}
# openssl on Windows cannot open /tmp/…: it runs inside TMPD with plain names.
x_ossl() { (cd -- "$TMPD" && ossl "$@"); }
x_read() { r_root "$1" head -c 1048576 -- "$1" 2>/dev/null; }

x_split() { # stdin: PEM text -> XTOTAL, XN and the c<N>.pem files
	XTOTAL=$(cd -- "$TMPD" && umask 077 && LC_ALL=C awk -v MAX="$X_MAX" "$SPLIT_AWK")
	[[ $XTOTAL =~ ^[0-9]+$ ]] || XTOTAL=0
	XN=$((XTOTAL > X_MAX ? X_MAX : XTOTAL))
}

x_parse() { # the c<N>.pem files -> X_*
	local i out
	today_days
	for ((i = 1; i <= XN; i++)); do
		out=$(x_ossl x509 "${X5[@]}" <"$TMPD/c$i.pem" 2>/dev/null)
		CF=""
		if [[ -z $out ]] || ! parse_x509 "$TODAY" <<<"$out"; then X_BAD=$((X_BAD + 1)) PX_SUBJ="?$i" PX_ISS="??$i" PX_SKI="" PX_AKI="" PX_SER="" PX_SIG="" PX_OCSP="" PX_AIA="" PX_MUST=0; fi
		X_REC[i]=$CF X_SUBJ[i]=$PX_SUBJ X_ISSU[i]=$PX_ISS X_SKI[i]=$PX_SKI X_AKI[i]=$PX_AKI X_SER[i]=$PX_SER
		X_SIG[i]=$PX_SIG X_OCSP[i]=$PX_OCSP X_AIA[i]=$PX_AIA X_MUST[i]=$PX_MUST
		pub_of "$out"
		X_PUB[i]=$PUB
	done
	((XN > X_BAD))
}

x_file() { # file -> X_* ; 1 with X_ERR
	local e l
	[[ -d $1 ]] && X_ERR="$1 is a folder" && return 1
	[[ -e $1 && ! -f $1 ]] && X_ERR="$1 is no regular file" && return 1
	if [[ ! -r $1 ]] && needs_sudo; then as_root true || {
		X_ERR="$1 cannot be read"
		return 1
	}; fi
	x_split < <(x_read "$1")
	X_KIND=PEM
	l=$(x_read "$1" | LC_ALL=C awk '/^-----BEGIN [A-Z ]*PRIVATE KEY-----/ { k = 1 } /^-----BEGIN [A-Z0-9 ]*-----/ { t = $0 } END { gsub(/-----(BEGIN )?/, "", t); print k + 0, t }')
	X_KEY=${l%% *}
	if ((XN == 0)) && [[ ${l#* } == PKCS*7* ]]; then
		X_KIND=P7B
		x_split < <(x_read "$1" | ossl pkcs7 -print_certs 2>/dev/null)
	fi
	if ((XN == 0)) && [[ -z ${l#* } ]]; then
		# PFX first: OpenSSL 3 reads one as "DER" too, but only its first certificate.
		X_KIND=PFX e=""
		for l in "" -legacy; do
			l=$(x_read "$1" | ossl pkcs12 $l -nokeys -passin pass: 2>&1)
			x_split <<<"$l"
			((XN)) && break
			e+=$l
		done
		if ((XN == 0)); then
			case $e in *[Mm]"ac verify"* | *"invalid password"*)
				X_ERR="a PFX / PKCS#12 file with a password: not opened"
				return 1
				;;
			esac
			X_KIND=DER
			x_split < <(x_read "$1" | ossl x509 -inform DER 2>/dev/null)
		fi
		if ((XN == 0)); then
			X_KIND=P7B
			x_split < <(x_read "$1" | ossl pkcs7 -inform DER -print_certs 2>/dev/null)
		fi
		if ((XN == 0)); then
			X_ERR="no certificate in $1 (not PEM, DER, PFX or P7B)"
			[[ -s $1 || ! -r $1 ]] || X_ERR="$1 is empty"
			x_read "$1" >/dev/null || X_ERR="$1 cannot be read"
			return 1
		fi
	fi
	if ((XN == 0)); then
		X_ERR="no certificate in $1: it holds a ${l#* }"
		return 1
	fi
	x_parse || {
		X_ERR="openssl cannot read the certificate in $1"
		return 1
	}
}

x_target() { # text -> X_HOST X_PORT X_CONN ; 1 when it names no server
	# A name without a port is taken for a file: no host is contacted by accident.
	local t=$1 p=""
	case $t in
	https://*)
		t=${t#https://}
		t=${t%%[/?#]*}
		[[ $t == *:* && $t != *"]" ]] || t+=":443"
		;;
	esac
	if [[ $t =~ ^\[([0-9A-Fa-f:.]+)\](:([0-9]{1,5}))?$ ]]; then
		X_HOST=${BASH_REMATCH[1]} p=${BASH_REMATCH[3]:-443}
		nt_ip6 "$X_HOST" || return 1
		X_CONN="[$X_HOST]"
	elif nt_ip6 "$t"; then
		X_HOST=$t p=443 X_CONN="[$t]"
	elif [[ $t =~ ^([A-Za-z0-9_]([A-Za-z0-9._-]*[A-Za-z0-9])?\.?):([0-9]{1,5})$ ]]; then
		X_HOST=${BASH_REMATCH[1]} p=${BASH_REMATCH[3]}
		X_CONN=$X_HOST
	else return 1; fi
	X_PORT=$((10#$p))
	((X_PORT > 0 && X_PORT < 65536)) || return 1
	X_CONN+=":$X_PORT"
}

x_client() { # s_client options -> OUT
	# shellcheck disable=SC2086
	OUT=$(ut_tmo "$X_SECS" ossl s_client -connect "$X_CONN" ${X_SNI:+-servername "$X_SNI"} ${X_TLS:+-starttls $X_TLS} "$@" </dev/null 2>&1 | head -c 1048576)
	OUT=${OUT//$'\r'/}
	# A name in the certificate may read like one of these lines, so each one
	# counts only from the start of a line; openssl puts something before names.
	local l
	XC_ON=0 XC_GOT=0 XC_SENT=0 XC_OCSP="" XC_CODE="" XC_WHY=""
	while IFS= read -r l; do
		l=${l#"${l%%[! ]*}"}
		case $l in
		"New, "*" Cipher is "*)
			l=${l##* Cipher is }
			case $l in "(NONE)" | NONE | 0000) ;; *) XC_ON=1 ;; esac
			;;
		"SSL handshake has read "*) [[ $l =~ ^SSL\ handshake\ has\ read\ ([0-9]{1,9})\ bytes\ and\ written\ ([0-9]{1,9}) ]] && XC_GOT=$((10#${BASH_REMATCH[1]})) XC_SENT=$((10#${BASH_REMATCH[2]})) ;;
		"OCSP response: no response sent"*) XC_OCSP=no ;;
		"OCSP Response Status: successful"*) XC_OCSP=yes ;;
		"Cert Status: "*) [[ $XC_OCSP == yes ]] && XC_OCSP=${l#Cert Status: } ;;
		"Verify return code: "*) [[ $l =~ ^Verify\ return\ code:\ ([0-9]{1,4})\ \((.*)\) ]] && XC_CODE=${BASH_REMATCH[1]} XC_WHY=${BASH_REMATCH[2]} ;;
		esac
	done <<<"$OUT"
}

x_proto() { # option -> PRW, whether the server takes this version
	local ca='ALL:@SECLEVEL=0'
	ossl ciphers "$ca" >/dev/null 2>&1 || ca=ALL
	x_client "-$1" -cipher "$ca" -showcerts
	if ((XC_ON)); then
		PRW=offered
	elif ((XC_SENT == 0)); then
		# Nothing left this machine: its own openssl cannot speak that version.
		case $OUT in
		*"timed out after"*) PRW="no answer" ;;
		*"onnection refused"* | *"onnection reset"*) PRW="no connection" ;;
		*) PRW="cannot be tested here" ;;
		esac
	elif [[ $OUT == *"timed out after"* ]]; then
		PRW="no answer"
	elif ((XC_GOT < 100)) || [[ $OUT == *"unsupported protocol"* || $OUT == *"wrong version"* || $OUT == *"wrong ssl version"* ]]; then
		PRW="not offered"
	else PRW="cannot be told, the handshake failed here"; fi
}

x_sent() { # the certificates the server sent; an OCSP answer above them holds its signer's too
	[[ $OUT != *$'\nCertificate chain\n'* ]] || x_split <<<"${OUT#*$'\nCertificate chain\n'}"
}
x_trust() { # openssl's verdict, once a certificate came
	((XN)) && [[ -n $XC_CODE ]] && X_TRUST="$XC_CODE $XC_WHY"
	return 0
}

x_server() { # X_HOST … -> X_*, X_NET (lines for the report) ; 1 with X_ERR
	local v w main
	X_KIND=server X_NET=() X_SNI="" X_TLS="" X_STAPLE="" X_TRUST="" X_OLD=""
	if ! nt_ip4 "$X_HOST" && ! nt_ip6 "$X_HOST"; then X_SNI=${X_HOST%.}; fi
	case $X_PORT in # the services that start in plain text
	25 | 587) X_TLS=smtp ;; 110) X_TLS=pop3 ;; 143) X_TLS=imap ;; 21) X_TLS=ftp ;;
	3306) X_TLS=mysql ;; 5432) X_TLS=postgres ;; 389) X_TLS=ldap ;;
	esac
	x_client -showcerts -status
	main=$OUT
	x_sent
	((XN)) && X_STAPLE=$XC_OCSP
	x_trust
	((XN)) || case $main in
	*"timed out after"*)
		X_ERR="no answer from $X_CONN within $X_SECS seconds"
		return 1
		;;
	*"onnection refused"*)
		X_ERR="$X_CONN refused the connection"
		return 1
		;;
	*"not known"* | *"does not resolve"* | *"o address associated"* | *"emporary failure in name"* | *"nodename nor servname"*)
		X_ERR="$X_HOST has no address"
		return 1
		;;
	esac
	for v in tls1:1.0 tls1_1:1.1 tls1_2:1.2 tls1_3:1.3; do
		x_proto "${v%%:*}"
		X_NET+=("TLS ${v#*:} $PRW")
		[[ $PRW == offered && ${v#*:} == 1.[01] ]] && X_OLD+="${X_OLD:+ and }${v#*:}"
		# A server with old versions only answers nothing but these probes.
		((XN)) && continue
		x_sent
		x_trust
	done
	if ((XN == 0)); then
		w=${main%%$'\n---'*}
		w=${w##*$'\n'}
		w=${w##*routines:}
		[[ $main == *"alert protocol version"* ]] && w="it takes no TLS version that this machine's openssl can speak"
		[[ -n $X_TLS && $main == *"-starttls"* ]] && w="this machine's openssl cannot start TLS for $X_TLS"
		ctl_clean w "${w:0:160}"
		X_ERR="no certificate from $X_CONN${X_TLS:+ (STARTTLS $X_TLS)}: ${w:-the handshake failed}"
		return 1
	fi
	x_parse || {
		X_ERR="openssl cannot read the certificate $X_CONN sent"
		return 1
	}
}

x_signed() { # child parent -> 0 the parent issued it ; SGN=name when only names and key ids could be compared
	local o
	[[ ${X_ISSU[$1]} == "${X_SUBJ[$2]}" ]] || return 1
	o=$(x_ossl verify -partial_chain -no_check_time -trusted "c$2.pem" "c$1.pem" 2>&1)
	o=$'\n'${o//$'\r'/} # only from the start of a line: a subject can hold this text too
	case $o in
	*$'\n'"c$1.pem: OK"*) return 0 ;;
	*$'\n'"error "[0-9]*) return 1 ;;
	*) # LibreSSL and very old versions have no -partial_chain
		SGN=name
		[[ -z ${X_AKI[$1]} || -z ${X_SKI[$2]} || ${X_AKI[$1]} == "${X_SKI[$2]}" ]]
		;;
	esac
}

x_chain() { # -> X_ORD (the chain from the server certificate up), X_EXTRA, X_CHAIN ok | order, X_LEAFS
	local i j cur used=" "
	X_ORD=() X_EXTRA=() X_CHAIN=ok X_LEAFS=0 SGN="" X_DUP=""
	cur=0
	for ((i = 1; i <= XN; i++)); do
		rec_split "${X_REC[i]}"
		for ((j = 1; j < i; j++)); do
			[[ -n $CUR_FP && ${X_REC[j]} == "${X_REC[i]}" ]] && X_DUP+="${X_DUP:+, }$i is the same as $j" && continue 2
		done
		((CUR_CA)) && continue
		X_LEAFS=$((X_LEAFS + 1))
		((cur)) || cur=$i
	done
	if ((cur == 0)); then # CA certificates only: start at the one that issued no other
		for ((i = 1; i <= XN && cur == 0; i++)); do
			for ((j = 1; j <= XN; j++)); do
				((i != j)) && [[ ${X_ISSU[j]} == "${X_SUBJ[i]}" && ${X_SUBJ[j]} != "${X_SUBJ[i]}" ]] && break
			done
			((j > XN)) && cur=$i
		done
		((cur)) || cur=1
	fi
	while ((cur)); do
		X_ORD+=("$cur")
		used+="$cur "
		[[ ${X_SUBJ[cur]} == "${X_ISSU[cur]}" ]] && break
		i=$cur cur=0
		# The next one in the file first, so that a right order stays as it is.
		for ((j = i + 1; j <= i + XN; j++)); do
			local k=$((j > XN ? j - XN : j))
			[[ $used == *" $k "* ]] && continue
			if x_signed "$i" "$k"; then
				cur=$k
				break
			fi
		done
	done
	# Something else in between is reported as extra; the order is a matter of its own.
	((X_ORD[0] == 1)) || X_CHAIN=order
	for ((i = 1; i < ${#X_ORD[@]}; i++)); do ((X_ORD[i] > X_ORD[i - 1])) || X_CHAIN=order; done
	for ((i = 1; i <= XN; i++)); do [[ $used == *" $i "* ]] || X_EXTRA+=("$i"); done
}

name_covers() { # name "san,san" : also through a wildcard, one label deep
	local n=$1 s=$2 e rc=1 nc=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	while [[ -n $s ]]; do
		e=${s%%,*}
		if [[ $e == "$s" ]]; then s=""; else s=${s#*,}; fi
		if [[ $e == "$n" ]] || [[ $e == "*."?* && $n == ?*.* && ${n#*.} == "${e#\*.}" ]]; then rc=0; fi
		if nt_ip6 "$n" && { local a=$I6; nt_ip6 "$e"; } && [[ $a == "$I6" ]]; then rc=0; fi
	done
	((nc)) && shopt -u nocasematch
	return $rc
}

x_line() { # code label text : one line of the report ; y and r count as findings
	local t w
	dot_of "$1"
	ctl_clean t "$3"
	printf -v w '%-10s' "$2"
	case $1 in
	g) XL+=("  ${DC}✔${R} $w $t") ;;
	r) XL+=("  ${DC}✖${R} $w $t") X_RC=1 ;;
	y) XL+=("  ${DC}●${R} $w $t") X_WARN=1 ;;
	*) XL+=("  ${DI}·${R} $w $t") ;;
	esac
}
x_field() { # label text
	local t w
	ctl_clean t "$2"
	printf -v w '%-10s' "$1"
	XL+=("       ${DI}$w${R}$t")
}

x_report() { # title key-file : -> XL, X_RC (1 = something is wrong)
	local i n=${#X_ORD[@]} t l k lst=${X_ORD[${#X_ORD[@]} - 1]} leaf=${X_ORD[0]} o
	X_RC=0 X_WARN=0
	ctl_clean t "$1"
	XL=("" "  ${B}$t${R}  ${DI}$X_KIND, $XTOTAL certificate$( ((XTOTAL == 1)) || printf s)${R}" "")
	for ((i = 1; i <= XN; i++)); do
		rec_split "${X_REC[i]}"
		days_txt "$CUR_DAYS"
		t=$CUR_CN
		[[ -n $t ]] || t=${CUR_SANS%%,*}
		ctl_clean t "${t:-(no name)}"
		if ((CUR_SELF)); then l="self-signed"; ((CUR_CA)) && l="root CA"; elif ((CUR_CA)); then l="intermediate CA"; else l="server certificate"; fi
		dot_of "$DCODE"
		XL+=("  ${A}$i${R}  ${B}$t${R}  ${DI}$l${R}")
		if ((! CUR_CA || XN == 1)); then
			x_field names "${CUR_SANS:+${CUR_SANS//,/, }}$([[ -n $CUR_SANS ]] || printf 'none (browsers need a SAN)')"
		fi
		x_field issuer "${X_ISSU[i]}"
		x_field valid "$CUR_FROM to $CUR_UNTIL · $DLONG"
		x_field key "$CUR_ALG${CUR_BITS:+ $CUR_BITS bit} · signed with ${X_SIG[i]:-?}"
		x_field serial "${X_SER[i]:--}"
		x_field sha256 "$CUR_FP"
		XL+=("")
	done
	((XTOTAL > XN)) && XL+=("  ${DI}… and $((XTOTAL - XN)) more certificates, not read${R}" "")

	rec_split "${X_REC[leaf]}"
	days_txt "$CUR_DAYS"
	case $DCODE in g) x_line g expiry "$DLONG" ;; r) x_line r expiry "$DLONG" ;; *) x_line y expiry "$DLONG" ;; esac
	t=""
	for i in "${X_ORD[@]}"; do t+="${t:+ → }$i"; done
	if [[ $X_CHAIN == order ]]; then
		x_line r chain "out of order: the right order is $t"
	elif ((n > 1)); then
		x_line g chain "in order: $t${SGN:+ (by names and key ids: this openssl cannot check one signature alone)}"
	fi
	if [[ ${X_SUBJ[lst]} == "${X_ISSU[lst]}" ]]; then
		if ((n == 1)); then
			x_line y issuer "self-signed: nobody else vouches for it"
		else
			x_line d root "the root is included; clients do not need it"
		fi
	else
		# Is the chain complete? Its last issuer has to be a root this machine knows.
		o=$(x_ossl verify "c$lst.pem" 2>&1)
		rec_split "${X_REC[lst]}"
		o=$'\n'${o//$'\r'/} l=""
		[[ $o =~ $'\n'"error "([0-9]{1,3})\  ]] && l=${BASH_REMATCH[1]}
		[[ $o == *$'\n'"c$lst.pem: OK"* ]] && l=0
		case $l in
		2 | 20 | 21)
			x_line y issuer "\"$CUR_ISS\" is not here and no root this machine knows: an intermediate is missing, or its CA is a private one"
			[[ -n ${X_AIA[lst]} ]] && x_line d "" "its issuer offers it at ${X_AIA[lst]} (not downloaded)"
			;;
		0 | 10) x_line g issuer "ends at \"$CUR_ISS\", a root this machine knows" ;;
		*) x_line d issuer "\"$CUR_ISS\" is not in the file; this openssl could not say more" ;;
		esac
	fi
	[[ -n $X_DUP ]] && x_line y twice "$X_DUP"
	((${#X_EXTRA[@]})) && x_line y extra "not part of this chain: ${X_EXTRA[*]}"
	((X_LEAFS > 1)) && x_line y extra "$X_LEAFS server certificates in one place; only the first is checked"
	((X_BAD)) && x_line r unread "$X_BAD certificates could not be read"
	rec_split "${X_REC[leaf]}"
	case ${X_SIG[leaf]} in *[mM][dD]5* | *[sS][hH][aA]1*) x_line r signature "${X_SIG[leaf]} is no longer accepted" ;; esac
	[[ $CUR_ALG == RSA && $CUR_BITS =~ ^[0-9]{1,5}$ ]] && ((CUR_BITS < 2048)) && x_line r key "RSA $CUR_BITS bit is too short"

	if [[ $X_KIND == server ]]; then
		if name_covers "${X_HOST%.}" "$CUR_SANS"; then x_line g name "covers $X_HOST"; else x_line r name "does not cover $X_HOST"; fi
		case $X_TRUST in
		"0 "*) x_line g trust "this machine trusts it" ;;
		"") ;;
		*) x_line y trust "this machine does not trust it: ${X_TRUST#* }" ;;
		esac
		case $X_STAPLE in
		good) x_line g stapling "an OCSP answer comes with it: good" ;;
		"") x_line d stapling "could not be asked" ;;
		yes | no)
			if [[ ${X_MUST[leaf]} == 1 ]]; then
				x_line r stapling "none, but the certificate demands one (must-staple)"
			elif [[ -z ${X_OCSP[leaf]} ]]; then
				x_line d stapling "none; the certificate names no OCSP server, so there is nothing to staple"
			else x_line d stapling "none sent"; fi
			;;
		*) x_line r stapling "the OCSP answer says: $X_STAPLE" ;;
		esac
		t=""
		for l in "${X_NET[@]}"; do t+="${t:+ · }$l"; done
		if [[ -n $X_OLD ]]; then x_line y protocols "$t"; else x_line d protocols "$t"; fi
		[[ -n $X_TLS ]] && x_line d starttls "$X_TLS"
	fi
	[[ -n $2 ]] && x_key "$2"
	XL+=("")
}

x_key() { # key-file : does it belong to a certificate here? (the public halves are compared)
	local i leaf=${X_ORD[0]}
	if [[ ! -e $1 && -r ${1%/*} ]]; then
		x_line r key "$1 does not exist"
		return
	fi
	if [[ -r $1 ]]; then key_cmp "$1" "${X_PUB[leaf]}"; else key_cmp "$1" "${X_PUB[leaf]}" as_root; fi
	case $KST in
	match) x_line g key "$1 belongs to it" ;;
	encrypted) x_line y key "$1 is encrypted, not compared" ;;
	none) x_line y key "no private key in $1 (PEM)" ;;
	noread) x_line y key "$1 could not be read" ;;
	differs)
		for ((i = 1; i <= XN; i++)); do
			((i == leaf)) && continue
			if [[ -r $1 ]]; then key_cmp "$1" "${X_PUB[i]}"; else key_cmp "$1" "${X_PUB[i]}" as_root; fi
			[[ $KST == match ]] && x_line r key "$1 belongs to certificate $i, not to the server certificate" && return
		done
		x_line r key "$1 does NOT belong to this certificate"
		;;
	esac
}

x_show() { printf '%s\n' "${XL[@]}"; }

x_run() { # target key-file("" = look beside it) : load, judge, print ; 1 with X_ERR
	local f k=$2 what=$1
	OSSL=ok
	command -v openssl >/dev/null 2>&1 || {
		X_ERR="openssl is not installed"
		return 1
	}
	x_begin || {
		X_ERR="no folder for temporary files"
		return 1
	}
	pf_typed f "$1" "$PWD"
	if [[ -e $f || -L $f ]] || { [[ $1 == */* && $1 != https://* ]]; }; then
		[[ -e $f ]] || needs_sudo || {
			X_ERR="$f does not exist"
			return 1
		}
		what=$f
		x_file "$f" || return 1
		if [[ -z $k ]]; then
			if ((X_KEY)); then k=$f; elif key_near "$f" && ((! KG)); then k=$KF; fi
		fi
	elif x_target "$1"; then
		((ACT_ON)) && act_status "asking $X_CONN…"
		what=$X_CONN
		x_server || return 1
	else
		X_ERR="no file \"$1\"; a server needs its port: example.com:443, [2001:db8::1]:443"
		return 1
	fi
	[[ -n $k ]] && pf_typed k "$k" "$PWD"
	x_chain
	x_report "$what" "$k"
	page x_show
}

x_put() { # new-file [umask] : stdin into a file that does not exist yet
	gate "write $1" || return 1
	local -a as=(as_root)
	[[ -w ${1%/*} ]] && as=(command)
	"${as[@]}" sh -c 'umask "$2"; set -C; : >"$1" || exit 1; set +C; cat >"$1" && exit; rm -f -- "$1"; exit 1' sh "$1" "${2:-022}"
}
x_copy() { x_put "$2" <"$1"; } # from new-file

x_fix() { # file new("" = ask) : the certificates of x_run's file in the right order, as a new file
	local f=$1 new=$2 def i
	def="${f%.*}.fixed.${f##*.}"
	[[ ${f##*/} == *.* ]] || def=$f.fixed
	if [[ -z $new ]]; then ask new "  new file " "$def"; fi
	[[ -n $new ]] || return 1
	pf_typed new "$new" "${f%/*}"
	if [[ -e $new || -L $new ]]; then
		say "$new is there already: nothing was written"
		return 1
	fi
	if [[ ! -d ${new%/*} ]]; then
		say "${new%/*} is no folder"
		return 1
	fi
	for i in "${X_ORD[@]}" ${X_EXTRA[@]+"${X_EXTRA[@]}"}; do cat -- "$TMPD/c$i.pem" || return 1; done >"$TMPD/new.pem"
	((X_KEY)) && say "The private key stays in $f only; the new file holds the certificates."
	((${#X_EXTRA[@]})) && say "Certificates that are not part of the chain stand at the end."
	run_shown x_copy "$TMPD/new.pem" "$new" || return 1
	[[ -n $GATE ]] || say "$f was not changed. Point the server at the new file, then reload it."
}

x_fixable() { [[ $X_KIND == PEM && $X_CHAIN == order ]] && ((XTOTAL == XN && X_BAD == 0)); }

inspect() { # v: the selected row ; V: ask for a file or host:port
	local t="" key=""
	action_busy && return
	if [[ $1 == row ]]; then
		case $SHEET in
		0)
			sel_gi || return
			t=${LE_CERT[$GI]} key=${LE_KEYF[$GI]}
			# The chain is in the full chain file, not in cert.pem / <name>.cer.
			if [[ ${LE_ENG[$GI]} == certbot ]]; then t=${t%/*}/fullchain.pem; else t=${t%/*}/fullchain.cer; fi
			;;
		3)
			sel_gi || return
			t=${IV_PATH[$GI]} key=${IV_KEYF[$GI]}
			if [[ ${IV_ST[$GI]} == request ]]; then
				term_open "Request — ${t##*/}"
				page csr_text "$t"
				term_close
				return
			fi
			;;
		4)
			sel_gi || return
			t=${CR_FILE[$GI]} key=${CR_KEYF[$GI]}
			;;
		*)
			not_here v "it inspects a certificate: CERTS (1), INVENTORY (4) or CA (5), or V for any file or server"
			return
			;;
		esac
		term_open "Inspect — ${t##*/}"
	else
		term_open "Inspect a certificate"
		form_new
		form_note "Only what you type here is read or contacted. Nothing is changed."
		form_add t "file or server" text "" "/etc/ssl/site.crt, example.com:443 or [2001:db8::1]:443"
		form_add key "private key" text "" "optional: is it the key of that certificate? It is never shown"
		form_run Inspect x_form || {
			term_close "cancelled"
			return
		}
	fi
	if ! x_run "$t" "$key"; then
		say "${RE}✖ $X_ERR$R"
		term_close "nothing to show" "$RE"
		return
	fi
	if x_fixable && confirm_yes "  Write the chain in the right order to a new file? [y/N] "; then
		pf_typed t "$t" "$PWD"
		x_fix "$t" "" || say "nothing was written"
	fi
	if ((X_RC)); then term_close "problems found" "$RE"; elif ((X_WARN)); then term_close "worth a look" "$YE"; else term_close "looks good" "$GR"; fi
}
csr_text() { x_read "$1" | ossl req -noout -text -nameopt RFC2253 2>/dev/null | LC_ALL=C tr -c '\11\12\40-\176' '?'; } # file
x_form() {
	[[ -n $t ]] && return 0
	form_bad t "which file or server?"
	return 1
}

# --- What an action on an engine's certificate touches -------------------------------
cert_facts() { # index : its names, serial and expiry as they are now, and who uses it -> FSER, US
	local i=$1 j k out l seen=""
	FSER="" US=()
	if [[ ! -r ${LE_CERT[$i]} ]] && needs_sudo; then as_root true; fi
	out=$(r_root "${LE_CERT[$i]}" cat -- "${LE_CERT[$i]}" 2>/dev/null | ossl x509 "${X5[@]}" 2>/dev/null)
	CF=""
	today_days
	if [[ -n $out ]] && parse_x509 "$TODAY" <<<"$out"; then
		rec_split "$CF"
		FSER=$PX_SER
		days_txt "$CUR_DAYS"
		det_say names "${CUR_SANS//,/, }"
		det_say serial "$FSER"
		det_say until "$CUR_UNTIL · $DLONG"
		det_say issuer "$CUR_ISS"
	else
		printf '  %sThe certificate itself could not be read: serial and expiry are unknown.%s\n' "$YE" "$R"
		det_say names "${LE_DOMS[$i]//,/, }"
	fi
	refs_read
	J_D1=() J_D2=() J_IN=() J_FP=()
	j_add "${LE_ENG[$i]}" "${LE_NAME[$i]}" "${LE_DIRN[$i]}" "${LE_INST[$i]}" "$CF"
	for ((j = 0; j < ${#REF_C[@]}; j++)); do
		k=${REF_C[j]}
		[[ -n $k && $seen != *$'\n'"$k ${REF_W[j]}"$'\n'* ]] || continue
		seen+=$'\n'"$k ${REF_W[j]}"$'\n'
		out=""
		if [[ -f $k && -r $k ]] && cert_open "$k" && parse_x509 "" <<<"$OUT"; then
			rec_split "$CF"
			out=$CUR_FP
		fi
		le_hit "$k" "$out" && US+=("${REF_W[j]}: $k")
	done
	if ((${#US[@]})); then
		printf '\n  %sStill used by:%s\n' "$YE" "$R"
		for l in "${US[@]}"; do
			ctl_clean l "$l"
			printf '    %s%s%s\n' "$YE" "$l" "$R"
		done
	else
		printf '\n  No configuration of nginx, Apache, HAProxy, Caddy or Traefik read here names its files.\n'
	fi
	[[ -n ${LE_INST[$i]} ]] && det_say copies "${LE_INST[$i]}"
	for l in ${REF_BAD[@]+"${REF_BAD[@]}"}; do
		ctl_clean l "$l"
		printf '  %s%s cannot be read: a use there is not known.%s\n' "$YE" "$l" "$R"
	done
	printf '\n'
}
det_say() { # label text, on an action screen
	local t
	ctl_clean t "$2"
	printf '  %s%-9s%s%s\n' "$DI" "$1" "$R" "$t"
}
same_cert() { # index : still the certificate cert_facts showed
	local s
	[[ -n $FSER ]] || return 0
	s=$(r_root "${LE_CERT[$1]}" cat -- "${LE_CERT[$1]}" 2>/dev/null | ossl x509 -noout -serial 2>/dev/null)
	s=${s%$'\r'}
	[[ ${s#serial=} == "$FSER" ]] && return 0
	printf '  %s✖ %s was renewed or replaced meanwhile: look again first.%s\n' "$RE" "${LE_NAME[$1]}" "$R"
	return 1
}

# --- Renewal history (L) -------------------------------------------------------------
next_words() { # index -> NW : the next renewal in words
	local i=$1
	NW=${LE_NEXT[$i]}
	[[ -n $NW && ${LE_AUTO[$i]} == 1 ]] || {
		NW=""
		return 0
	}
	[[ -n $TODAY_UI ]] && iso_days "$NW" && ((ISD <= TODAY_UI)) && NW+=", due now"
	[[ ${LE_ENG[$i]} == certbot ]] && NW="$NW (estimate)"
	return 0
}
hist_show() { # index lines
	local l t st why n=0 i=$1
	det_say engine "$EW"
	[[ ${LE_ST[$i]} == ok ]] && rec_split "${LE_REC[$i]}" && det_say issued "$CUR_FROM, until $CUR_UNTIL"
	next_words "$i"
	auto_word "$i"
	det_say next "${NW:-$AW}"
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		printf '\n  %sThe date is counted from the certificate by certbot'"'"'s own rule; the next run of its\n  timer renews. Since 4.1 certbot also asks the CA (ARI), which can make it earlier.%s\n' "$DI" "$R"
	else
		printf '\n  %sacme.sh keeps this date itself, the suggestion of the CA (ARI) included; the next\n  run of its cron job after it renews.%s\n' "$DI" "$R"
	fi
	printf '\n'
	while IFS='|' read -r _ _ t st why; do
		[[ -n $st ]] || continue
		n=$((n + 1))
		act_mask "$why"
		if [[ $st == ok ]]; then
			printf '  %s✔%s %-19s  issued\n' "$GR" "$R" "$t"
		else
			printf '  %s✖%s %-19s  failed\n' "$RE" "$R" "$t"
			while [[ -n $ACT_AM ]]; do
				printf '      %s\n' "${ACT_AM:0:72}"
				ACT_AM=${ACT_AM:72}
			done
		fi
	done <<<"$2"
	((n)) || printf '  %s%s%s\n' "$DI" "$HNOTE" "$R"
}
le_history() { # L
	((SHEET == 0)) || {
		not_here L "the renewal history belongs to the certs sheet"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI nm=${LE_NAME[$GI]} ev
	local -a as=()
	term_open "Renewal history — $nm"
	eng_word "${LE_ENG[$i]}"
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		[[ -r $CB_LOG_DIR && -x $CB_LOG_DIR ]] || ! needs_sudo || { as_root true && as=(as_root); }
		HNOTE="nothing about it in $CB_LOG_DIR"
		[[ -d $CB_LOG_DIR ]] || HNOTE="there is no $CB_LOG_DIR"
		((${#as[@]})) || [[ ! -d $CB_LOG_DIR || -r $CB_LOG_DIR ]] || HNOTE="$CB_LOG_DIR cannot be read"
	else
		HNOTE="nothing about it in acme.sh's log"
		acme_log || HNOTE="acme.sh keeps no log here (LOG_FILE in account.conf; acme.sh --cron --log starts one)"
	fi
	ev=$(hist_read "${LE_ENG[$i]}" 0 ${as[@]+"${as[@]}"} | LC_ALL=C awk -F'|' -v N="$nm" '$2 == N' | LC_ALL=C sort -t'|' -k3,3r | head -n 200)
	page hist_show "$i" "$ev"
	term_close
}

# --- The inventory's folders ------------------------------------------------------------
root_add() { # i on the inventory sheet
	local d="" t i
	term_open "Search another folder"
	say "Certificates below it are listed, with the name of their key file. Nothing in it is changed."
	printf '\n'
	ask d "  folder " ""
	[[ -n $d ]] || {
		term_close "cancelled"
		return
	}
	pf_typed t "$d" "$PWD"
	pf_real d "$t/" && [[ $d != *[[:cntrl:]]* ]] || {
		term_close "$t is no folder that can be opened" "$RE"
		return
	}
	load_roots
	for i in ${RT_P[@]+"${RT_P[@]}"}; do
		[[ $i == "$d" ]] || continue
		term_close "$d is on the list already"
		return
	done
	if [[ -n $GATE ]]; then
		gate "add $d to ${ROOTS_FILE##*/}"
		term_close
	elif root_put "$d"; then
		term_close "$d is searched from now on" "$GR"
	else term_close "$ROOTS_FILE cannot be written" "$RE"; fi
}
root_put() { # folder
	local t=""
	gate "add $1 to ${ROOTS_FILE##*/}" || return 1
	[[ -s $ROOTS_FILE && -n $(tail -c 1 "$ROOTS_FILE") ]] && t=$'\n'
	(umask 077 && printf '%s%s\n' "$t" "$1" >>"$ROOTS_FILE") 2>/dev/null || return 1
	act_log 0 "add $1 to ${ROOTS_FILE##*/}"
}
root_remove() { # d on the inventory sheet
	local d="" l t pick=""
	load_roots
	if ((${#RT_P[@]} == 0)); then
		toast "d: takes a folder of yours off the search; there is none (files are never deleted here)" "$YE"
		return
	fi
	for l in "${RT_P[@]}"; do [[ $l == *"|"* ]] || pick+="${pick:+|}$l"; done
	term_open "Stop searching a folder"
	form_new
	form_note "Nothing in the folder is changed."
	form_add d folder pick "" "" "$pick"
	form_run "Take it off the list" || {
		term_close "cancelled"
		return
	}
	if ! gate "take $d off ${ROOTS_FILE##*/}"; then
		term_close
		return
	fi
	t=$ROOTS_FILE.tmp.$$
	if (
		umask 077
		while IFS= read -r l || [[ -n $l ]]; do
			[[ ${l%$'\r'} == "$d" ]] || printf '%s\n' "$l" || exit 1
		done <"$ROOTS_FILE" >"$t"
	) 2>/dev/null && mv -f -- "$t" "$ROOTS_FILE" 2>/dev/null; then
		act_log 0 "take $d off ${ROOTS_FILE##*/}"
		term_close "$d is no longer searched" "$GR"
	else
		rm -f -- "$t" 2>/dev/null
		term_close "$ROOTS_FILE cannot be written" "$RE"
	fi
}

# --- Requests, signed certificates, other formats, and the own CA: what they share ---
# A private key goes from openssl into a file that is 0600 before the first byte,
# and nowhere else. Passwords reach openssl through stdin only: PW_IN opens what is
# there, PW_OUT protects what is made (openssl reads them in this order).
PW_IN="" PW_OUT=""
pw_feed() { printf '%s\n%s\n' "$PW_IN" "$PW_OUT"; }
pw_bad() { # password : why it cannot be used -> QW
	QW=""
	if ((${#1} < 8)); then QW="at least 8 characters"; elif ((${#1} > 200)) || [[ $1 == *[[:cntrl:]]* ]]; then QW="at most 200 characters, no control characters"; fi
	[[ -n $QW ]]
}
op() { # path -> OP, as openssl takes it in an argument (see ossl)
	OP=$1
	if is_win && command -v cygpath >/dev/null 2>&1; then OP=$(cygpath -m -- "$1"); fi
}
k_ossl() { # file args... : openssl, as root only when file is not readable
	local f=$1
	shift
	if [[ -r $f ]]; then ossl "$@"; else as_root openssl "$@"; fi
}
x_make() { # new-file umask cmd... : what cmd prints becomes the file; nothing stays when cmd fails
	local f=$1 m=$2
	local -a ps
	shift 2
	gate "write $f" || return 1
	"$@" | x_put "$f" "$m"
	ps=("${PIPESTATUS[@]}")
	((ps[1])) && return 1
	((ps[0] == 0)) && return 0
	w_root "${f%/*}/." rm -f -- "$f"
	return 1
}
new_ok() { # file : may it be made? Its folder is made when it is missing ; 1 (said)
	local d=${1%/*} p
	if [[ -e $1 || -L $1 ]] || { [[ -d $d && ! -x $d ]] && wf_there "$1"; }; then
		no_say "$1 is there already: nothing was written"
		return 1
	fi
	p=${d:-/}
	while [[ ! -d $p ]]; do
		p=${p%/*}
		p=${p:-/}
	done
	if ! wf_may "${p%/}/x"; then
		no_say "not written there: $WF_WHY"
		return 1
	fi
	[[ -d ${d:-/} ]] || run_shown w_root "${p%/}/." mkdir -p -- "$d"
}
no_say() { # why : on the action screen, or for a script
	if ((CLI_ON)); then cli_bad "$1"; else printf '  %s✖ %s%s\n' "$RE" "$1" "$R"; fi
	return 0
}
key_args() { # ec256 ec384 rsa2048… -> KA, the arguments of genpkey
	case $1 in
	ec256) KA=(-algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -pkeyopt ec_param_enc:named_curve) ;;
	ec384) KA=(-algorithm EC -pkeyopt ec_paramgen_curve:secp384r1 -pkeyopt ec_param_enc:named_curve) ;;
	*) KA=(-algorithm RSA -pkeyopt "rsa_keygen_bits:${1#rsa}") ;;
	esac
}
key_gen() { ossl genpkey "${KA[@]}" 2>/dev/null; }

# openssl reads these texts from a configuration file: what has a meaning there is refused.
cnf_ok() { [[ $1 != *[[:cntrl:]\\\"\'\$\#\;]* && $1 != *"|"* && $1 != " "* && $1 != *" " ]]; }
names_read() { # "a b,c" [loose: names without a dot too] -> QN (names), QB (a file name from the first), QS (subjectAltName) ; 1 with QW
	local d re='^(\*\.)?([A-Za-z0-9_]([-A-Za-z0-9_]*[A-Za-z0-9_])?\.)*[A-Za-z0-9_]([-A-Za-z0-9_]*[A-Za-z0-9_])?$'
	QN=() QB="" QS="" QW=""
	read -ra QN <<<"${1//,/ }"
	((${#QN[@]})) || {
		QW="which names?"
		return 1
	}
	for d in "${QN[@]}"; do
		if nt_ip4 "$d" || nt_ip6 "$d"; then
			QS+="${QS:+,}IP:$d"
		elif ((${#d} <= 253)) && [[ $d =~ $re && ! $d =~ ^[0-9.]+$ ]] && { [[ -n ${2:-} ]] || dom_ok "$d"; }; then
			QS+="${QS:+,}DNS:$d"
		else
			QW="\"$d\" is not a name or address"
			return 1
		fi
	done
	((${#QN[0]} <= 64)) || {
		QW="the first name may have 64 characters at most"
		return 1
	}
	QB=${QN[0]/#\*./wildcard.}
	QB=${QB//:/-}
}
req_cnf() { # file common-name extension-lines [O L ST C] : the configuration of openssl req
	{
		printf '[req]\nprompt = no\nutf8 = yes\nstring_mask = utf8only\ndistinguished_name = dn\n'
		[[ -n $3 ]] && printf 'req_extensions = ext\n'
		printf '[dn]\n'
		[[ -n ${7:-} ]] && printf 'C = %s\n' "$7"
		[[ -n ${6:-} ]] && printf 'ST = %s\n' "$6"
		[[ -n ${5:-} ]] && printf 'L = %s\n' "$5"
		[[ -n ${4:-} ]] && printf 'O = %s\n' "$4"
		printf 'CN = %s\n[ext]\n%s\n' "$2" "$3"
	} >"$TMPD/req.cnf"
}

# --- A request (CSR) for a commercial CA (C), and the signed certificate back (I) -------
csr_make() { # key-kind-or-file folder [O L ST C] ; the names in QN QB QS ; 1 = not made
	local kind=$1 d=$2 key csr cnf made=0
	shift 2
	csr="${d%/}/$QB.csr"
	key="${d%/}/$QB.key"
	[[ $kind == /* ]] && key=$kind
	if [[ $kind != /* ]] && ! new_ok "$key"; then return 1; fi
	new_ok "$csr" || return 1
	x_begin || return 1
	# Without the company fields a CA that checks the domain only ignores the rest.
	req_cnf ignored "${QN[0]}" "subjectAltName = $QS" "$@"
	if [[ $kind != /* ]]; then
		key_args "$kind"
		SHOWN_AS="openssl genpkey … > $key   (mode 0600)"
		run_shown x_make "$key" 077 key_gen || return 1
		[[ -n $GATE ]] || made=1
	fi
	op "$TMPD/req.cnf"
	cnf=$OP
	op "$key"
	SHOWN_AS="openssl req -new -key $key -subj /CN=${QN[0]} -addext subjectAltName=$QS > $csr"
	if ! run_shown x_make "$csr" 022 csr_run "$key" req -new -sha256 -config "$cnf" -key "$OP" -passin stdin; then
		((made)) && w_root "${key%/*}/." rm -f -- "$key" && say "The new key was removed again."
		return 1
	fi
	CSR_F=$csr CSR_K=$key
}
csr_run() { # key args...
	local k=$1
	shift
	pw_feed | k_ossl "$k" "$@"
}
csr_after() { # the request made by csr_make
	[[ -z $GATE ]] || return 0
	say "Key      $CSR_K (never send it to anybody)"
	say "Request  $CSR_F"
	printf '\n  Paste this text into the form of the CA:\n\n'
	page cat -- "$CSR_F"
	printf '\n'
	local d=${CSR_F%/*} x
	load_roots
	for x in ${RT_P[@]+"${RT_P[@]}"}; do [[ $d/ == "${x%/}"/* ]] && return 0; done
	for x in "${ETCS[@]}"; do [[ $d/ == "$x"/ssl/* || $d/ == "$x"/pki/tls/* ]] && return 0; done
	pf_real x "$d/" && root_put "$x" && say "$x is searched from now on: the request stands on INVENTORY (4) until it is signed."
}
csr_live() {
	local f
	FORM_NOTES=()
	form_off kf 1
	[[ $kt == existing ]] && form_off kf 0
	for f in o l st c; do
		form_off "$f" 1
		[[ $more == y ]] && form_off "$f" 0
	done
	names_read "$nms" || return 0
	csr_dir
	if [[ $kt == existing ]]; then
		form_note "writes $dir/$QB.csr, the request; the key stays where it is."
	else
		form_note "writes $dir/$QB.csr, the request, and $QB.key beside it. The key has no passphrase, so that a server can start by itself; only its owner can read it (0600)."
	fi
}
csr_dir() { # -> dir, a full path
	dir=$dirf
	if [[ -z $dir ]]; then
		dir="${HOME:-}/certs/$QB"
		((${EUID:-1} == 0)) && dir="/etc/ssl/$QB"
	fi
	pf_typed dir "$dir" "$PWD"
	dir=${dir%/}
}
csr_check() {
	local f
	names_read "$nms" || {
		form_bad nms "$QW"
		return 1
	}
	if [[ $kt == existing ]]; then
		pf_typed f "$kf" "$PWD"
		[[ -n $kf ]] && { [[ -f $f ]] || wf_there "$f"; } || {
			form_bad kf "no such file"
			return 1
		}
	fi
	[[ $more == y ]] || return 0
	for f in o l st; do
		cnf_ok "${!f}" && ((${#f} <= 64)) || {
			form_bad "$f" "without quotes, \\ \$ # ; | and blanks at the ends"
			return 1
		}
	done
	[[ -z $c || $c =~ ^[A-Za-z][A-Za-z]$ ]] || {
		form_bad c "two letters, such as OM or DE"
		return 1
	}
}
csr_new() { # C
	local nms="" kt kf dirf dir more o l st c a
	action_busy && return
	term_open "Certificate request (CSR)"
	form_new
	form_add nms names text "" "example.com www.example.com; the first is the main one"
	form_add kt key pick rsa2048 "" "rsa2048|rsa3072|rsa4096|ec256|ec384|existing"
	form_add kf "key file" text "" "a private key that is there already"
	form_add dirf folder text "" "empty = the folder below"
	form_add more "company fields" yn n "for a certificate that names your company (OV, EV)"
	form_add o organization text "" "its registered name"
	form_add l city text ""
	form_add st "state or region" text ""
	form_add c country text "" "two letters"
	form_run "Make the request" csr_check csr_live || {
		term_close "cancelled"
		return
	}
	names_read "$nms"
	csr_dir
	[[ $more == y ]] || o="" l="" st="" c=""
	case $c in *[a-z]*) c=$(printf '%s' "$c" | LC_ALL=C tr 'a-z' 'A-Z') ;; esac
	PW_IN="" PW_OUT=""
	if [[ $kt == existing ]]; then
		pf_typed kt "$kf" "$PWD"
		key_pass "$kt" || {
			term_close "nothing was written" "$RE"
			return
		}
	fi
	printf '\n'
	if csr_make "$kt" "$dir" "$o" "$l" "$st" "$c"; then
		csr_after
		term_close "the request is ready: send it to the CA" "$GR"
	else term_close "no request was made" "$RE"; fi
	PW_IN=""
}
key_pass() { # key-file -> PW_IN when it has a passphrase ; 1 = it does not open (said)
	local f=$1 o
	PW_IN=""
	if [[ ! -r $f ]]; then as_root true; fi
	o=$(r_root "$f" cat -- "$f" 2>/dev/null | LC_ALL=C awk '/^Proc-Type:.*ENCRYPTED|^-----BEGIN ENCRYPTED/ { e = 1 } /^-----BEGIN [A-Z ]*PRIVATE KEY-----/ { k = 1 } END { print k + 0, e + 0 }')
	case $o in
	"1 0") return 0 ;;
	"1 1") ;;
	*)
		no_say "$f holds no private key that can be read (PEM)"
		return 1
		;;
	esac
	ask_secret PW_IN "  passphrase of ${f##*/} "
	op "$f"
	pw_feed | k_ossl "$f" pkey -in "$OP" -noout -passin stdin 2>/dev/null && return 0
	PW_IN=""
	no_say "the passphrase does not open $f"
	return 1
}

sg_load() { # certificate chain("" = none) : both files together -> X_* ; 1 with X_ERR
	local f i
	bg_dir || return 1
	(umask 077 && : >"$BG_DIR/signed") || return 1
	for f in "$1" ${2:+"$2"}; do
		x_begin && x_file "$f" || return 1
		for ((i = 1; i <= XN; i++)); do cat -- "$TMPD/c$i.pem"; done >>"$BG_DIR/signed"
	done
	x_begin && x_file "$BG_DIR/signed" && x_chain
}
sg_fits() { # key request : does the key belong to the server certificate? 1 with X_ERR
	local want=${X_PUB[${X_ORD[0]}]} got
	if [[ -r $1 ]]; then key_cmp "$1" "$want"; else key_cmp "$1" "$want" as_root; fi
	case $KST in
	match) return 0 ;;
	differs) X_ERR="the key $1 does not belong to this certificate" ;;
	encrypted) # the request was signed with that key: its public half says the same
		X_ERR="$1 has a passphrase and there is no request beside it: whether it fits cannot be checked"
		[[ -f $2 ]] || return 1
		got=$(x_read "$2" | ossl req -noout -pubkey 2>/dev/null)
		[[ -n $got && ${got//$'\r'/} == "$want" ]] && return 0
		X_ERR="the request $2 is not the one this certificate was made from"
		;;
	*) X_ERR="$1 holds no private key that can be read" ;;
	esac
	return 1
}
sg_install() { # certificate chain key request target ; 1 = not installed
	local key=$3 new=$5 i n old="" q TMPF=""
	if ! sg_load "$1" "$2"; then
		no_say "$X_ERR"
		return 1
	fi
	if ((X_LEAFS == 0)); then
		no_say "there is no server certificate in it, only those of a CA"
		return 1
	fi
	rec_split "${X_REC[${X_ORD[0]}]}"
	if [[ ! $CUR_DAYS =~ ^[0-9]+$ ]]; then
		no_say "the certificate has expired (or its date cannot be read)"
		return 1
	fi
	if ! sg_fits "$key" "$4"; then
		no_say "$X_ERR"
		return 1
	fi
	n=${#X_ORD[@]}
	for ((i = 0; i < n; i++)); do
		((i && i == n - 1)) && [[ ${X_SUBJ[${X_ORD[i]}]} == "${X_ISSU[${X_ORD[i]}]}" ]] && continue # the root: clients have it
		cat -- "$TMPD/c${X_ORD[i]}.pem"
	done >"$BG_DIR/signed"
	# What is judged and shown is the file as it will be written.
	x_begin && x_file "$BG_DIR/signed" && x_chain || return 1
	x_report "$new" "$key"
	page x_show
	wf_get "$new" || return 1
	old=$WF_OLD
	if [[ $old == *"PRIVATE KEY-----"* ]]; then
		no_say "$new holds a private key too: put the certificate in by hand"
		return 1
	fi
	if [[ -n $old && ${old//$'\r'/} == "$(<"$BG_DIR/signed")"$'\n' ]]; then
		cli_same "$new holds this certificate already"
		return 0
	fi
	q="  Write it to $new? [y/N] "
	[[ -n $old ]] && q="  Replace $new (the old file is kept as a copy)? [y/N] "
	confirm_yes "$q" || return 1
	if [[ -z $old ]]; then
		new_ok "$new" || return 1
	else
		wf_get "$new" || return 1
		[[ $WF_OLD == "$old" ]] || {
			no_say "$new was changed meanwhile: nothing was written"
			return 1
		}
	fi
	WF_DIR="$SCRIPT_DIR/certs/backups" # git-ignored with the rest of certs/
	wf_new <"$BG_DIR/signed" || return 1
	wf_put "$TMPF" "$new"
	i=$?
	rm -f -- "$TMPF"
	((i == 0)) || return 1
	[[ -n $GATE ]] && return 0
	[[ -n $WF_MADE ]] && say "The old file: $WF_MADE"
	if [[ -n $old ]]; then
		say "Reload the server that uses it: until then it serves the old certificate."
	else
		say "Point the server at these two files, then reload it:"
		say "  certificate  $new"
		say "  key          $key"
	fi
}
sg_form() { # I on the inventory sheet
	local cf="" ch="" key="" csr="" new="" t=""
	action_busy && return
	if sel_gi; then
		t=${IV_PATH[$GI]} key=${IV_KEYF[$GI]}
		case ${IV_ST[$GI]} in
		request) csr=$t new="${t%.*}.crt" ;;
		ok | missing) [[ ${IV_FMT[$GI]} == pfx || ${IV_FMT[$GI]} == der || $key == "$t" ]] || new=$t ;;
		esac
	fi
	term_open "Install a signed certificate"
	form_new
	form_note "The certificate goes in only when it belongs to the key. The chain is put in the right order; a file that is replaced is copied first."
	form_add cf certificate text "" "the file the CA sent (PEM, DER or P7B)"
	form_add ch "chain file" text "" "the intermediates, when they came apart (ca-bundle)"
	form_add key "private key" text "$key" "the one the request was made with"
	form_add new "write to" text "$new" "empty = beside the key, with .crt"
	form_run Check sg_check || {
		term_close "cancelled"
		return
	}
	pf_typed cf "$cf" "$PWD"
	[[ -n $ch ]] && pf_typed ch "$ch" "$PWD"
	pf_typed key "$key" "$PWD"
	[[ -n $new ]] || new="${key%.*}.crt"
	pf_typed new "$new" "$PWD"
	[[ -n $csr ]] || csr="${key%.*}.csr"
	if sg_install "$cf" "$ch" "$key" "$csr" "$new"; then term_close "${new##*/} is in place" "$GR"; else term_close "nothing was installed" "$RE"; fi
}
sg_check() {
	[[ -n $cf ]] || {
		form_bad cf "which file?"
		return 1
	}
	[[ -n $key ]] || {
		form_bad key "which key?"
		return 1
	}
}

# --- Other formats (F): PEM <-> PFX (PKCS#12), DER ---------------------------------------
# AES and SHA-256 are asked for by name: OpenSSL 1.1 and LibreSSL would still use RC2.
# The old form is the one Windows before Server 2019 / 10 1709 and Java before 8u301 read.
PFX_NEW=(-keypbe AES-256-CBC -certpbe AES-256-CBC -macalg sha256)
PFX_OLD=(-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1)
pfx_make() { # certificate-file key new-file old(0/1) : PW_IN opens the key, PW_OUT protects the file
	local i k c o
	local -a how=("${PFX_NEW[@]}")
	(($4)) && how=("${PFX_OLD[@]}")
	if ! x_begin || ! x_file "$1"; then
		no_say "${X_ERR:-no folder for temporary files}"
		return 1
	fi
	x_chain
	for i in "${X_ORD[@]}"; do cat -- "$TMPD/c$i.pem"; done >"$TMPD/chain.pem"
	new_ok "$3" || return 1
	rec_split "${X_REC[${X_ORD[0]}]}"
	op "$2"
	k=$OP
	op "$TMPD/chain.pem"
	c=$OP
	op "$TMPD/new.pfx"
	o=$OP
	SHOWN_AS="openssl pkcs12 -export -in $1 -inkey $2 -out $3 ${how[*]}   (passwords through stdin)"
	run_shown pfx_run "$2" "$3" pkcs12 -export -in "$c" -inkey "$k" -passin stdin -passout stdin "${how[@]}" -name "${CUR_CN:-certificate}" -out "$o"
}
pfx_run() { # key new-file args… : made in our own folder (it is encrypted), opened once, then put in place
	local k=$1 new=$2 rc=0
	shift 2
	(umask 077 && : >"$TMPD/new.pfx") || return 1
	pw_feed | k_ossl "$k" "$@" || {
		echo "the key does not belong to the certificate, or its passphrase is wrong"
		return 1
	}
	printf '%s\n' "$PW_OUT" | ossl pkcs12 -in "${@: -1}" -noout -passin stdin || {
		echo "the new file could not be opened again: nothing was written"
		return 1
	}
	r_root "$TMPD/new.pfx" cat -- "$TMPD/new.pfx" | x_put "$new" 077 || rc=1
	rm -f -- "$TMPD/new.pfx"
	return $rc
}
pfx_open() { # file : PW_IN -> X_* from a PFX file, PL (-legacy when it needs that) ; 1 with X_ERR
	local o e=""
	op "$1"
	for PL in "" -legacy; do
		o=$(pw_feed | k_ossl "$1" pkcs12 $PL -in "$OP" -nokeys -passin stdin 2>&1)
		x_split <<<"$o"
		((XN)) && X_KIND=PFX && x_parse && return 0
		e+=$o
	done
	X_ERR="no certificate could be read from $1"
	case $e in *[Mm]"ac verify"* | *"invalid password"*) X_ERR="the password does not open $1" ;; esac
	return 1
}
pfx_key() { # file : its private key as PEM, on stdout
	op "$1"
	pw_feed | k_ossl "$1" pkcs12 $PL -in "$OP" -nocerts -nodes -passin stdin 2>/dev/null |
		LC_ALL=C awk '/^-----BEGIN [A-Z ]*PRIVATE KEY-----/ { on = 1 } on { print } /^-----END [A-Z ]*PRIVATE KEY-----/ { if (on) { ok = 1; exit } } END { exit !ok }'
}
cv_cat() { # the chain in order, from X_ORD
	local i
	for i in "${X_ORD[@]}"; do cat -- "$TMPD/c$i.pem"; done
}
cv_der() { x_ossl x509 -outform DER <"$TMPD/c${X_ORD[0]}.pem"; }
cv_run() { # file to new key old(0/1) with-key(0/1) : PW_IN PW_OUT ; 1 = not done (said)
	local f=$1 to=$2 new=$3 k
	if [[ $to == pfx ]]; then
		pfx_make "$f" "$4" "$new" "$5" || return 1
		[[ -n $GATE ]] || say "It holds the private key: only its password protects it on the way."
		return 0
	fi
	x_begin || return 1
	if [[ $f == *.[pP]12 || $f == *.[pP][fF][xX] ]]; then
		pfx_open "$f"
	else x_file "$f"; fi || {
		no_say "$X_ERR"
		return 1
	}
	x_chain
	if [[ $to == der ]]; then
		new_ok "$new" || return 1
		SHOWN_AS="openssl x509 -in $f -outform DER > $new"
		run_shown x_make "$new" 022 cv_der || return 1
		((XN > 1)) && say "A DER file holds one certificate: the chain is not in it."
		return 0
	fi
	if [[ $X_KIND == PEM ]]; then
		no_say "$f is PEM already"
		return 1
	fi
	new_ok "$new" || return 1
	k="${new%.*}.key"
	if (($6)); then new_ok "$k" || return 1; fi
	SHOWN_AS="openssl … -in $f > $new   (${#X_ORD[@]} certificates, no key)"
	run_shown x_make "$new" 022 cv_cat || return 1
	(($6)) || return 0
	SHOWN_AS="openssl pkcs12 -in $f -nocerts -nodes > $k   (mode 0600, password through stdin)"
	if ! run_shown x_make "$k" 077 pfx_key "$f"; then
		say "There is no private key in $f, or it cannot be read."
		return 1
	fi
	[[ -n $GATE ]] && return 0
	say "$k has no passphrase: a server can start with it, and whoever can read it can use it."
}
cv_to() { # -> PFXS=1 when the source is a PFX file ; NEWF, the file it makes
	PFXS=0
	[[ $src == *.[pP]12 || $src == *.[pP][fF][xX] ]] && PFXS=1
	NEWF=$new
	[[ -n $NEWF ]] && return 0
	NEWF=${base:-$src}
	[[ ${NEWF##*/} == *.* && -z $base ]] && NEWF=${NEWF%.*}
	NEWF+=.$to
}
cv_live() {
	local f
	cv_to
	FORM_NOTES=()
	for f in key kp old p1 p2 sp wk; do form_off "$f" 1; done
	if [[ $to == pfx ]]; then
		for f in key kp old p1 p2; do form_off "$f" 0; done
		form_note "A PFX made by OpenSSL 3 (AES, SHA-256) is not read by old Windows (before 10 1709 / Server 2019) and old Java (before 8u301): \"no password matches\" is what they say. Choose \"for old systems\" there; it is the weaker form, so use a long password."
	elif ((PFXS)); then
		form_off sp 0
		[[ $to == pem ]] && form_off wk 0
	fi
	f=""
	[[ $to == pem && $PFXS == 1 && $wk == y ]] && f=" and the key as .key"
	[[ -n $src ]] && form_note "writes $NEWF$f"
	return 0
}
cv_check() {
	local f
	cv_to
	pf_typed f "$src" "$PWD"
	[[ -n $src ]] && { [[ -f $f ]] || wf_there "$f"; } || {
		form_bad src "no such file"
		return 1
	}
	if [[ $to == pfx ]]; then
		((PFXS)) && form_bad to "it is a PFX file already" && return 1
		[[ -n $key ]] || {
			form_bad key "a PFX file needs the private key"
			return 1
		}
		pw_bad "$p1" && form_bad p1 "$QW" && return 1
		[[ $p1 == "$p2" ]] || {
			form_bad p2 "the two passwords differ"
			return 1
		}
	fi
	return 0
}
cv_form() { # F
	local src="" to key="" kp old p1 p2 sp wk new PFXS NEWF rc base=""
	action_busy && return
	if sel_gi; then
		case $SHEET in
		0) # never into the folder of the engine
			src=${LE_CERT[$GI]%/*}/fullchain.pem key=${LE_KEYF[$GI]}
			base="${HOME:-}/${LE_NAME[$GI]/#\*./wildcard.}"
			;;
		3) [[ ${IV_ST[$GI]} == ok || ${IV_ST[$GI]} == locked ]] && src=${IV_PATH[$GI]} key=${IV_KEYF[$GI]} ;;
		4) src=${CR_FILE[$GI]} key=${CR_KEYF[$GI]} ;;
		esac
		((SHEET == 0)) && [[ ${LE_ENG[$GI]} == acme ]] && src=${src%.pem}.cer
		[[ $SHEET == 4 && ${CR_T[$GI]} == ca ]] && key="" # the key of a CA leaves only by hand
	fi
	to=pfx
	[[ $src == *.[pP]12 || $src == *.[pP][fF][xX] || $src == *.der ]] && to=pem
	term_open "Another format"
	form_new
	form_add src file text "$src" "a certificate: PEM, DER, P7B, or a .pfx / .p12"
	form_add to to pick "$to" "" "pfx|pem|der"
	form_add key "private key" text "$key"
	form_add kp "key passphrase" secret "" "only when the key has one"
	form_add old "for old systems" yn n "3DES and SHA-1 instead of AES: old Windows, old Java"
	form_add p1 "new password" secret "" "at least 8 characters"
	form_add p2 "once more" secret ""
	form_add sp "its password" secret "" "empty = it has none"
	form_add wk "the key too" yn y "as a file of its own, 0600 and without a passphrase"
	form_add new "write to" text "" "empty = the name below"
	form_run Convert cv_check cv_live || {
		term_close "cancelled"
		return
	}
	cv_to
	pf_typed src "$src" "$PWD"
	pf_typed NEWF "$NEWF" "$PWD"
	[[ -n $key ]] && pf_typed key "$key" "$PWD"
	PW_IN=$sp PW_OUT=""
	[[ $to == pfx ]] && PW_IN=$kp PW_OUT=$p1
	kp="" p1="" p2="" sp=""
	[[ $old == y ]] && old=1 || old=0
	[[ $wk == y && $PFXS == 1 ]] && wk=1 || wk=0
	if ! { [[ -r $src ]] && { [[ -z $key || -r $key ]] || [[ $to != pfx ]]; }; } && needs_sudo; then as_root true; fi
	printf '\n'
	cv_run "$src" "$to" "$NEWF" "$key" "$old" "$wk"
	rc=$?
	PW_IN="" PW_OUT=""
	if ((rc)); then term_close "nothing was converted" "$RE"; else term_close "${NEWF##*/} is ready" "$GR"; fi
}

# --- The own CA (sheet 5) ------------------------------------------------------------------
# One folder per CA in CA_HOME: ca.key (encrypted unless it was refused), ca.crt, the
# files of "openssl ca" (index.txt, serial, crlnumber, newcerts/), crl.pem, limits (the
# names it may sign), certs/ with what was issued, and "issued", one line each:
# serial|kind|name|file|<record without the days>. No trust store is ever changed.
CA_WARN=90 CRL_DAYS=365
c_ossl() { # ca-id args... : openssl inside the folder of that CA
	local d="$CA_HOME/$1"
	shift
	(cd -- "$d" && ossl "$@")
}
ca_scan() { # today openssl(0/1) : prints C| lines, one per CA, each followed by its certificates
	local d id k crl cd lim l ser kind nm f st rv why rec
	for d in "$CA_HOME"/*/; do
		[[ -d $d ]] || continue
		d=${d%/} id=${d##*/}
		if [[ ! -r $d/ca.crt ]]; then
			printf 'W|the CA in %s cannot be read\n' "${d//[|[:cntrl:]]/?}"
			continue
		fi
		[[ $id =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
		CF=""
		(($2)) && cert_fields "$d/ca.crt" "$1"
		k=missing crl="" cd="" lim=""
		if [[ -e $d/ca.key ]]; then
			k=noread
			{ read -r l <"$d/ca.key"; } 2>/dev/null && k=plain && [[ $l == *ENCRYPTED* ]] && k=locked
		fi
		[[ -r $d/limits ]] && { read -r lim <"$d/limits"; }
		if [[ -r $d/crl.pem ]] && (($2)); then
			l=$(ossl crl -noout -nextupdate <"$d/crl.pem" 2>/dev/null)
			if cert_date "${l#*=}"; then crl=$ISO cd=$((DAYN - $1)); fi
		fi
		rec_split "$CF"
		printf 'C|ca|%s||%s|%s|ok|||%s|%s|%s|%s|%s|%s\n' "$id" "${CUR_CN:-$id}" "$d/ca.crt" "$k" "$d/ca.key" "$crl" "$cd" "${lim//|/ }" "$CF"
		[[ -r $d/issued && -r $d/index.txt ]] || continue
		while IFS='|' read -r ser kind nm f st rv why rec; do
			[[ -n $rec ]] || continue
			rec_split "$rec"
			cd=""
			iso_days "$CUR_UNTIL" && cd=$((ISD - $1))
			rec="$CUR_CN|$CUR_ISS|$CUR_FROM|$CUR_UNTIL|$cd|$CUR_ALG|$CUR_BITS|$CUR_SELF|$CUR_CA|$CUR_FP|$CUR_SANS"
			l=""
			[[ -f $d/certs/$f.key ]] && l="$d/certs/$f.key"
			printf 'C|%s|%s|%s|%s|%s|%s|%s|%s||%s||||%s\n' "$kind" "$id" "$ser" "$nm" "$d/certs/$f.crt" "$st" "$rv" "$why" "$l" "$rec"
		done <<EOF
$(LC_ALL=C awk -F'\t' '{ sub(/\r$/, "") }
			FNR == NR { split($3, r, ","); d = r[1]; S[toupper($4)] = $1; if (d != "") { if (length(d) == 13) d = "20" d; D[toupper($4)] = substr(d, 1, 4) "-" substr(d, 5, 2) "-" substr(d, 7, 2); Y[toupper($4)] = r[2] } next }
			{ split($0, p, "|"); s = toupper(p[1]); i = length(p[1] p[2] p[3] p[4]) + 5; if (s in S) L[++n] = p[1] "|" p[2] "|" p[3] "|" p[4] "|" (S[s] == "R" ? "revoked" : "ok") "|" D[s] "|" Y[s] "|" substr($0, i) }
			END { while (n) print L[n--] }' "$d/index.txt" "$d/issued" 2>/dev/null)
EOF
	done
}
cr_words() { # index -> CRS (status) CRC (code), CUR_* of the row
	local i=$1
	rec_split "${CR_REC[i]}"
	days_txt "$CUR_DAYS"
	CRS=$DT CRC=$DCODE
	if [[ ${CR_ST[i]} == revoked ]]; then CRS=revoked CRC=d
	elif [[ ${CR_T[i]} == ca ]]; then
		[[ $DCODE == g ]] && ((CUR_DAYS <= CA_WARN)) && CRC=y
	elif cr_newer "$i"; then CRC=d; fi
	return 0
}
cr_newer() { # index : a later certificate for the same name took its place ; keeps CUR_*
	local i=$1 j u=$CUR_UNTIL s
	for ((j = 0; j < ${#CR_T[@]}; j++)); do
		((j == i)) && continue
		[[ ${CR_CA[j]} == "${CR_CA[i]}" && ${CR_T[j]} == "${CR_T[i]}" && ${CR_NAME[j]} == "${CR_NAME[i]}" && ${CR_ST[j]} != revoked ]] || continue
		s=${CR_REC[j]#*|*|*|}
		[[ ${s%%|*} > $u ]] && return 0
	done
	return 1
}
det_ca() {
	local i=$1 x n k=0
	cr_words "$i"
	det_head "${CR_NAME[i]}"
	if [[ ${CR_T[i]} == ca ]]; then
		det_state "$CRC" "$DLONG"
		dl_wrap "$YE" "Whoever has its key can impersonate any ${CR_LIM[i]:+of its }site${CR_LIM[i]:+s} on machines that trust it."
		det_sub "private key"
		case ${CR_KEY[i]} in
		locked) det_state g "protected by a passphrase" ;;
		plain) det_state y "without a passphrase" ;;
		missing) det_state d "not here: nothing can be issued or revoked" ;;
		*) det_state d "not readable by you" ;;
		esac
		det_long "" "${CR_KEYF[i]}" 2
		det_sub "signs for"
		if [[ -n ${CR_LIM[i]} ]]; then det_list "" "${CR_LIM[i]}" " "; else dl_wrap "$TX" "any name (no limit was set)"; fi
		det_sub "revocation list (CRL)"
		if [[ -n ${CR_CRL[i]} ]]; then
			n=g
			((CR_CRLD[i] <= 21)) && n=y
			((CR_CRLD[i] < 0)) && n=r
			det_state "$n" "valid until ${CR_CRL[i]}"
			dl_wrap "$TX" "Copy it to every server that checks client certificates. After that date such a server refuses everybody: R writes it again."
		else dl_wrap "$TX" "none yet: it is written after the first revocation, or with R."; fi
		for ((n = 0; n < ${#CR_T[@]}; n++)); do [[ ${CR_T[n]} != ca && ${CR_CA[n]} == "${CR_CA[i]}" ]] && k=$((k + 1)); done
		det_sub "issued ($k)"
	else
		if [[ ${CR_ST[i]} == revoked ]]; then
			det_state d "revoked ${CR_RV[i]}${CR_WHY[i]:+ · ${CR_WHY[i]}}"
		else
			det_state "$DCODE" "$DLONG"
			cr_newer "$i" && det_state d "a newer one took its place"
		fi
		det_field use "${CR_T[i]} certificate"
		det_field serial "${CR_SER[i]}"
		det_sub names
		det_list "" "${CUR_SANS:-$CUR_CN}" ","
	fi
	det_life
	det_field issuer "$CUR_ISS"
	det_field key "${CUR_ALG:-?}${CUR_BITS:+ $CUR_BITS bit}"
	det_sub files
	det_long cert "${CR_FILE[i]}" 3
	[[ ${CR_T[i]} != ca && -n ${CR_KEYF[i]} ]] && det_long key "${CR_KEYF[i]}" 3
	[[ -n $CUR_FP ]] && det_long sha256 "$CUR_FP" 3
	if [[ ${CR_T[i]} == ca ]]; then
		dl_wrap "$TX" "Trusting it is up to you: this tool never changes a trust store. nginx asks for client certificates with ssl_client_certificate ca.crt; ssl_verify_client on; ssl_crl crl.pem;"
	fi
	cta_mark
	dl_cta "$CRC" "$CRS" inspect
	if [[ ${CR_T[i]} == ca ]]; then dl_keys "i|new" "R|write the CRL"; else dl_keys "i|new" "X|revoke" "F|as PFX"; fi
}
ca_slug() { # text -> SL
	local s=$1 re='^[^A-Za-z0-9]*(.*[A-Za-z0-9])'
	s=${s//[!A-Za-z0-9._-]/-}
	[[ $s =~ $re ]] && s=${BASH_REMATCH[1]} || s=ca
	SL=${s:0:60}
}
ca_serial() { # -> SER, 16 random bytes, positive
	local h
	SER=$(ossl rand -hex 16 2>/dev/null)
	SER=${SER%$'\r'}
	[[ $SER =~ ^[0-9a-f]{32}$ ]] || return 1
	h=$(((16#${SER:0:1} & 7) | 4)) # the first bit off (no negative number), the second on (no leading zeros)
	SER=$(printf '%s' "$h${SER:1}" | LC_ALL=C tr 'a-f' 'A-F')
}
ca_limits() { # "example.com 10.0.0.0/8" -> QL, the nameConstraints value ("" = no limit) ; 1 with QW
	local w n=0 ip4=0 ip6=0 a b m i
	local -a ws=()
	QL="" QW=""
	read -ra ws <<<"${1//,/ }"
	((${#ws[@]})) || return 0
	for w in "${ws[@]}"; do
		if [[ $w == */* ]] && nt_ip4 "${w%/*}" && [[ ${w#*/} =~ ^[0-9]{1,2}$ ]] && ((10#${w#*/} <= 32)); then
			a=$((10#${w#*/})) m=""
			for i in 1 2 3 4; do
				b=$((a > 8 ? 8 : (a < 0 ? 0 : a)))
				a=$((a - 8))
				m+="${m:+.}$((256 - (1 << (8 - b))))"
			done
			QL+=",permitted;IP:${w%/*}/$m" ip4=1
		elif names_read "$w" loose && [[ $w != *"*"* && $QS == DNS:* ]]; then
			QL+=",permitted;DNS:$w" n=1
		else
			QW="\"$w\" is no domain and no IPv4 range (10.0.0.0/8)"
			return 1
		fi
	done
	((n)) || {
		QW="a domain is needed beside the address ranges"
		return 1
	}
	# What is not mentioned would stay allowed.
	((ip4)) || QL+=",excluded;IP:0.0.0.0/0.0.0.0"
	QL="critical$QL,excluded;IP:0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0"
}
lim_ok() { # limits : may a CA with these limits sign for every name in QN? 1 with QW
	local d w ok
	[[ -n $1 ]] || return 0
	for d in "${QN[@]}"; do
		ok=0
		for w in $1; do
			if [[ $w == */* ]]; then nt_ip4 "$d" && nt_in_net "$d" "$w" && ok=1
			else [[ ${d#\*.} == "$w" || $d == *".$w" ]] && ok=1; fi
		done
		((ok)) && continue
		QW="this CA may not sign for $d (only $1)"
		return 1
	done
}
ca_make() { # id name org years key-kind limits : PW_OUT is the passphrase ("" = none)
	local id=$1 tmpd
	x_begin && ca_serial && ca_limits "$6" || {
		no_say "${QW:-the CA could not be prepared}"
		return 1
	}
	key_args "$5"
	{
		printf '[req]\nprompt = no\nutf8 = yes\nstring_mask = utf8only\ndistinguished_name = dn\nx509_extensions = ext\n[dn]\n'
		[[ -n $3 ]] && printf 'O = %s\n' "$3"
		printf 'CN = %s\n[ext]\nbasicConstraints = critical,CA:TRUE,pathlen:0\nkeyUsage = critical,keyCertSign,cRLSign\nsubjectKeyIdentifier = hash\n' "$2"
		[[ -n $QL ]] && printf 'nameConstraints = %s\n' "$QL"
	} >"$TMPD/ca.cnf"
	SHOWN_AS="openssl req -x509 …   (a new CA in $CA_HOME/$id; passphrase through stdin)"
	run_shown ca_make_run "$id" "$(($4 * 365))" "$6"
}
ca_make_run() { # id days limits
	local d="$CA_HOME/$1" t="$CA_HOME/.new.$$" rc=1
	gate "make $d" || return 1
	(umask 077 && mkdir -p -- "$CA_HOME" && mkdir -- "$t" "$t/certs" "$t/newcerts") || return 1
	op "$TMPD/ca.cnf"
	PW_IN=$PW_OUT
	if x_make "$t/ca.key" 077 ca_key &&
		pw_feed | (cd -- "$t" && umask 022 && ossl req -x509 -new -sha256 -config "$OP" -key ./ca.key -passin stdin -set_serial "0x$SER" -days "$2" -out ./ca.crt) &&
		[[ -s $t/ca.crt ]] &&
		(umask 077 && : >"$t/index.txt" && : >"$t/issued" && printf 'unique_subject = no\n' >"$t/index.txt.attr" && printf '1000\n' >"$t/crlnumber" && printf '%s\n' "$3" >"$t/limits") &&
		[[ ! -e $d ]] && mv -- "$t" "$d"; then rc=0; fi
	((rc)) && rm -rf -- "$t"
	return $rc
}
ca_key() { # the new key of a CA, encrypted when there is a passphrase
	if [[ -n $PW_OUT ]]; then printf '%s\n' "$PW_OUT" | ossl genpkey "${KA[@]}" -aes-256-cbc -pass stdin 2>/dev/null; else key_gen; fi
}
ca_pass() { # row of the CA -> PW_IN ; 1 (said)
	PW_IN=""
	case ${CR_KEY[$1]} in
	plain) return 0 ;;
	locked) ;;
	*)
		no_say "the key of this CA is not here, or not readable by you: ${CR_KEYF[$1]}"
		return 1
		;;
	esac
	[[ $GATE == "" ]] || return 0
	ask_secret PW_IN "  passphrase of ${CR_NAME[$1]} "
	pw_feed | c_ossl "${CR_CA[$1]}" pkey -in ./ca.key -noout -passin stdin 2>/dev/null && return 0
	PW_IN=""
	no_say "the passphrase does not open the key"
	return 1
}
ca_row() { # ca-id -> CRI ; 1 when there is none
	for ((CRI = 0; CRI < ${#CR_T[@]}; CRI++)); do [[ ${CR_T[CRI]} == ca && ${CR_CA[CRI]} == "$1" ]] && return 0; done
	return 1
}
ca_cnf() { # extension lines : the configuration of openssl ca, paths relative to the folder of the CA
	{
		printf '[ca]\ndefault_ca = d\n[d]\ndatabase = ./index.txt\nserial = ./serial\ncrlnumber = ./crlnumber\nnew_certs_dir = ./newcerts\n'
		printf 'certificate = ./ca.crt\nprivate_key = ./ca.key\ndefault_md = sha256\ndefault_days = 365\ndefault_crl_days = %s\n' "$CRL_DAYS"
		printf 'unique_subject = no\npreserve = yes\npolicy = p\ncopy_extensions = none\nstring_mask = utf8only\nx509_extensions = ext\ncrl_extensions = crlx\n'
		printf '[p]\ncommonName = supplied\n[crlx]\nauthorityKeyIdentifier = keyid:always\n'
		printf '[ext]\nbasicConstraints = critical,CA:FALSE\nsubjectKeyIdentifier = hash\nauthorityKeyIdentifier = keyid\n%s\n' "$1"
	} >"$TMPD/ca.cnf"
	op "$TMPD/ca.cnf"
}
ca_issue() { # row-of-the-CA server|client name san days key-kind -> CI_B, the files' path without extension ; 1 = not done
	local id=${CR_CA[$1]} d="$CA_HOME/${CR_CA[$1]}" kind=$2 nm=$3 san=$4 days=$5 use=serverAuth ku=digitalSignature f
	rec_split "${CR_REC[$1]}"
	[[ $CUR_DAYS =~ ^[0-9]+$ ]] && ((CUR_DAYS > 0)) || {
		no_say "the CA itself has expired"
		return 1
	}
	# A certificate that outlives its CA stops with it, and its date would lie.
	((days > CUR_DAYS)) && days=$CUR_DAYS && say "Valid for $days days only: the CA ends then."
	x_begin && ca_serial || return 1
	ca_slug "$nm"
	f="$SL-${SER:0:8}"
	CI_B="$d/certs/$f"
	[[ $kind == client ]] && use=clientAuth
	[[ $6 == rsa* ]] && ku+=,keyEncipherment
	key_args "$6"
	req_cnf ignored "$nm" ""
	ca_cnf "keyUsage = critical,$ku"$'\n'"extendedKeyUsage = $use${san:+$'\n'subjectAltName = $san}"
	SHOWN_AS="openssl ca -in … -days $days -extensions $use > $CI_B.crt   (the key beside it, mode 0600)"
	run_shown ca_locked "$id" ca_issue_run "$id" "$f" "$kind" "$nm" "$days"
}
ca_locked() { # ca-id cmd... : one at a time, or index.txt could lose a line
	local l="$CA_HOME/$1/.lock" rc
	shift
	gate "write $l" || return 1
	ut_lock "$l" 5 || {
		echo "another run is using this CA"
		return 1
	}
	"$@"
	rc=$?
	ut_unlock "$l"
	return $rc
}
ca_issue_run() { # id file kind name days
	local d="$CA_HOME/$1" b="$CA_HOME/$1/certs/$2" cnf=$OP req purp=sslserver out
	gate "write $b.crt" || return 1
	[[ ! -e $b.key && ! -e $b.crt ]] || return 1
	x_make "$b.key" 077 key_gen || return 1
	op "$TMPD/req.cnf"
	req=$OP
	op "$TMPD/req.csr"
	out=$OP
	if ! (cd -- "$d/certs" && ossl req -new -sha256 -config "$req" -key "./$2.key" -out "$out") ||
		! printf '%s\n' "$SER" >"$d/serial" ||
		! pw_feed | c_ossl "$1" ca -batch -notext -config "$cnf" -in "$out" -days "$5" -passin stdin -out "./certs/$2.new"; then
		rm -f -- "$b.key" "$b.new"
		return 1
	fi
	# The certificate, then its CA: what a server or an application wants in one file.
	(umask 022 && set -C && cat -- "$b.new" "$d/ca.crt" >"$b.crt") || return 1
	rm -f -- "$b.new"
	today_days
	cert_fields "$b.crt" "$TODAY" || return 1
	rec_split "$CF"
	(umask 077 && printf '%s|%s|%s|%s|%s|%s|%s|%s||%s|%s|%s|%s|%s|%s\n' "$SER" "$3" "$4" "$2" "$CUR_CN" "$CUR_ISS" "$CUR_FROM" "$CUR_UNTIL" \
		"$CUR_ALG" "$CUR_BITS" "$CUR_SELF" "$CUR_CA" "$CUR_FP" "$CUR_SANS" >>"$d/issued") || return 1
	[[ $3 == client ]] && purp=sslclient
	c_ossl "$1" verify -CAfile ./ca.crt -purpose "$purp" "./certs/$2.crt" && return 0
	echo "openssl does not accept the new certificate (the limits of this CA?): do not use it, revoke it"
	return 1
}
ca_crl_run() { # id [serial reason] : revoke first, then write the list
	local d="$CA_HOME/$1" cnf=$OP id=$1 rs=${3:-}
	gate "write $d/crl.pem" || return 1
	if [[ -n ${2:-} ]]; then
		pw_feed | c_ossl "$id" ca -batch -config "$cnf" -revoke "./newcerts/$2.pem" ${rs:+-crl_reason "$rs"} -passin stdin || return 1
	fi
	pw_feed | c_ossl "$id" ca -batch -config "$cnf" -gencrl -passin stdin -out ./crl.new && [[ -s $d/crl.new ]] && mv -f -- "$d/crl.new" "$d/crl.pem" && return 0
	rm -f -- "$d/crl.new"
	[[ -n ${2:-} ]] && echo "it is revoked, but the list could not be written: press R on the CA"
	return 1
}
ca_crl_say() { # ca-id
	local l
	[[ -z $GATE ]] || return 0
	l=$(ossl crl -noout -nextupdate <"$CA_HOME/$1/crl.pem" 2>/dev/null)
	cert_date "${l#*=}" && say "The list: $CA_HOME/$1/crl.pem, valid until ${B}$ISO$R"
	say "It counts only on servers that have it: copy it there and reload them. After its"
	say "date they refuse every client; R writes it again, --check warns before."
}
ca_live() {
	local f
	FORM_NOTES=()
	for f in cn org yrs ck lim enc p1 p2 caid nms days lk pfx old q1 q2; do form_off "$f" 1; done
	if [[ $what == "new CA" ]]; then
		for f in cn org yrs ck lim enc; do form_off "$f" 0; done
		form_note "Whoever has the key of a CA can impersonate any site on machines that trust it. Limits make that smaller: outside them its certificates are refused."
		if [[ $enc == y ]]; then
			form_off p1 0
			form_off p2 0
			form_note "Nobody can recover the passphrase. It is asked for every certificate."
		else form_note "Without a passphrase everybody who can read the file is the CA."; fi
		form_note "No machine trusts it until you import its ca.crt there yourself."
		return 0
	fi
	for f in caid nms days lk; do form_off "$f" 0; done
	if [[ $what == client ]]; then
		form_off pfx 0
		form_note "A client certificate proves who connects (mTLS): one name, a person or a device."
		ca_row "$caid" && [[ -n ${CR_LIM[CRI]} ]] && form_note "This CA has limits: take an e-mail address. LibreSSL (macOS) holds a single word against them like a host name."
		if [[ $pfx == y ]]; then
			for f in old q1 q2; do form_off "$f" 0; done
			form_note "A PFX of OpenSSL 3 is not read by old Windows (before 10 1709), old Java (before 8u301) and older macOS: choose \"for old systems\" there, with a long password."
		fi
	else form_note "All names and addresses the server is reached by: example.internal 10.0.0.5"; fi
	return 0
}
ca_check() {
	local re='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
	if [[ $what == "new CA" ]]; then
		[[ -n $cn && $cn != *[,/+=]* ]] && cnf_ok "$cn" && ((${#cn} <= 64)) || {
			form_bad cn "a name without quotes, \\ \$ # ; | , / + = (64 characters)"
			return 1
		}
		ca_slug "$cn"
		[[ ! -e $CA_HOME/$SL ]] || {
			form_bad cn "there is a CA in $CA_HOME/$SL"
			return 1
		}
		cnf_ok "$org" && ((${#org} <= 64)) || {
			form_bad org "without quotes, \\ \$ # ; |"
			return 1
		}
		ca_limits "$lim" || {
			form_bad lim "$QW"
			return 1
		}
		[[ $enc == y ]] || return 0
		pw_bad "$p1" && form_bad p1 "$QW" && return 1
		[[ $p1 == "$p2" ]] && return 0
		form_bad p2 "the two differ"
		return 1
	fi
	ca_row "$caid" || return 1
	[[ $days =~ ^[0-9]{1,3}$ ]] && ((10#$days >= 1 && 10#$days <= 825)) || {
		form_bad days "1 to 825 (Apple refuses more)"
		return 1
	}
	if [[ $what == server ]]; then
		names_read "$nms" loose && lim_ok "${CR_LIM[CRI]}" && return 0
		form_bad nms "$QW"
		return 1
	fi
	[[ -n $nms && $nms != *[,/+=]* ]] && cnf_ok "$nms" && ((${#nms} <= 64)) || {
		form_bad nms "one name without quotes, \\ \$ # ; | , / + = (64 characters)"
		return 1
	}
	if [[ $nms == *@* && ! $nms =~ $re ]]; then
		form_bad nms "not an e-mail address"
		return 1
	fi
	# openssl takes a name with a dot for a host name and holds it against the limits.
	if [[ -n ${CR_LIM[CRI]} && $nms != *@* && $nms != *" "* && $nms == *.* ]]; then
		form_bad nms "without a dot: this CA is limited to host names"
		return 1
	fi
	[[ $pfx == y ]] || return 0
	pw_bad "$q1" && form_bad q1 "$QW" && return 1
	[[ $q1 == "$q2" ]] && return 0
	form_bad q2 "the two passwords differ"
	return 1
}
ca_new() { # i on the ca sheet
	local what="new CA" cn org yrs ck lim enc p1 p2 caid="" nms days lk pfx old q1 q2 ids="" kinds="new CA" i san="" ok=0
	action_busy && return
	if [[ -z ${_FILES_LIB_LOADED:-} || $OSSL != ok ]]; then
		toast "openssl and the shared files of the toolbox are needed" "$RE"
		return
	fi
	for ((i = 0; i < ${#CR_T[@]}; i++)); do [[ ${CR_T[i]} == ca && ${CR_KEY[i]} != missing ]] && ids+="${ids:+|}${CR_CA[i]}"; done
	if [[ -n $ids ]]; then
		what=server kinds="server|client|new CA" caid=${ids%%|*}
		sel_gi && [[ "|$ids|" == *"|${CR_CA[$GI]}|"* ]] && caid=${CR_CA[$GI]}
	fi
	term_open "Own CA"
	form_new
	form_add what make pick "$what" "" "$kinds"
	form_add cn name text "" "such as: Example internal CA"
	form_add org organization text "" "optional"
	form_add yrs years pick 10 "" "10|5|3|15|20"
	form_add ck key pick ec384 "rsa4096 for very old devices" "ec384|ec256|rsa4096|rsa3072"
	form_add lim "only for" text "" "recommended: your domains and ranges, internal.example 10.0.0.0/8; empty = any name"
	form_add enc "lock the key" yn y "with a passphrase, asked for every certificate"
	form_add p1 "passphrase" secret "" "at least 8 characters, better a sentence"
	form_add p2 "once more" secret ""
	form_add caid CA pick "$caid" "" "$ids"
	form_add nms "name" text ""
	form_add days "days valid" text 365 "at most 825"
	form_add lk key pick ec256 "rsa2048 for old programs" "ec256|ec384|rsa2048|rsa3072"
	form_add pfx "PFX file too" yn y "one file with key and certificate, for browsers and phones"
	form_add old "for old systems" yn n "3DES and SHA-1 instead of AES"
	form_add q1 "PFX password" secret "" "at least 8 characters"
	form_add q2 "once more" secret ""
	form_run Make ca_check ca_live || {
		term_close "cancelled"
		return
	}
	printf '\n'
	if [[ $what == "new CA" ]]; then
		ca_slug "$cn"
		PW_IN="" PW_OUT=""
		[[ $enc == y ]] && PW_OUT=$p1
		p1="" p2=""
		read -ra QN <<<"${lim//,/ }"
		ca_make "$SL" "$cn" "$org" "$yrs" "$ck" "${QN[*]-}" && ok=1
		PW_IN="" PW_OUT=""
		if ((ok)) && [[ -z $GATE ]]; then
			say "Its certificate, for the machines that shall trust it: $CA_HOME/$SL/ca.crt"
			say "Keep a copy of $CA_HOME/$SL in a safe place: the key exists only there."
			[[ -n $lim ]] || say "${YE}It has no limits: its key can sign for any site. Guard it.$R"
		fi
	else
		ca_row "$caid"
		if ca_pass "$CRI"; then
			if [[ $what == server ]]; then
				names_read "$nms" loose
				nms=${QN[0]} san=$QS
			elif [[ $nms == *@* ]]; then san="email:$nms"; fi
			printf '\n'
			ca_issue "$CRI" "$what" "$nms" "$san" "$((10#$days))" "$lk" && ok=1
			if ((ok)) && [[ -z $GATE ]]; then
				if [[ $what == client && $pfx == y ]]; then
					PW_IN="" PW_OUT=$q1
					[[ $old == y ]] && i=1 || i=0
					pfx_make "$CI_B.crt" "$CI_B.key" "$CI_B.pfx" "$i" || ok=0
				fi
				say "Certificate  $CI_B.crt"
				say "Key          $CI_B.key"
				[[ -f $CI_B.pfx ]] && say "PFX          $CI_B.pfx"
			fi
		fi
		PW_IN="" PW_OUT="" q1="" q2=""
	fi
	if ((ok)); then term_close "done" "$GR"; else term_close "not made" "$RE"; fi
}
ca_crl() { # R on the ca sheet
	sel_gi || return
	action_busy && return
	ca_row "${CR_CA[$GI]}" || return
	term_open "Revocation list — ${CR_NAME[CRI]}"
	say "Writes the list of revoked certificates again, valid for $CRL_DAYS days from now."
	printf '\n'
	if ! confirm_yes "  Write it? [y/N] " || ! ca_pass "$CRI"; then
		term_close "cancelled"
		return
	fi
	x_begin && ca_cnf "" || return
	printf '\n'
	SHOWN_AS="openssl ca -gencrl -out $CA_HOME/${CR_CA[CRI]}/crl.pem"
	if run_shown ca_locked "${CR_CA[CRI]}" ca_crl_run "${CR_CA[CRI]}"; then
		ca_crl_say "${CR_CA[CRI]}"
		term_close "the list is written" "$GR"
	else term_close "the list was not written" "$RE"; fi
	PW_IN=""
}
ca_revoke() { # X on the ca sheet
	sel_gi || return
	action_busy && return
	local i=$GI why rs
	if [[ ${CR_T[i]} == ca ]]; then
		toast "X: a CA cannot be revoked here; take its ca.crt off the machines that trust it" "$YE"
		return
	fi
	if [[ ${CR_ST[i]} == revoked ]]; then
		toast "it is revoked already" "$YE"
		return
	fi
	ca_row "${CR_CA[i]}" || return
	term_open "Revoke — ${CR_NAME[i]}"
	rec_split "${CR_REC[i]}"
	det_say names "${CUR_SANS:-$CUR_CN}"
	det_say serial "${CR_SER[i]}"
	det_say until "$CUR_UNTIL"
	say ""
	say "${YE}This cannot be undone. It works only where the new list (crl.pem) is used;"
	say "browsers and most programs do not ask for it.$R"
	printf '\n'
	form_new
	form_add why reason pick unspecified "" "unspecified|the key leaked|replaced|no longer used|the person left"
	form_run Continue || {
		term_close "cancelled"
		return
	}
	case $why in "the key leaked") rs=keyCompromise ;; replaced) rs=superseded ;; "no longer used") rs=cessationOfOperation ;; "the person left") rs=affiliationChanged ;; *) rs="" ;; esac
	if ! typed_name "${CR_NAME[i]}"; then
		term_close "nothing was revoked"
		return
	fi
	if ! ca_pass "$CRI" || ! x_begin || ! ca_cnf ""; then
		term_close "nothing was revoked" "$RE"
		return
	fi
	printf '\n'
	SHOWN_AS="openssl ca -revoke ${CR_SER[i]}.pem ${rs:+-crl_reason $rs }&& openssl ca -gencrl"
	if run_shown ca_locked "${CR_CA[i]}" ca_crl_run "${CR_CA[i]}" "${CR_SER[i]}" "$rs"; then
		ca_crl_say "${CR_CA[i]}"
		term_close "${CR_NAME[i]} is revoked" "$GR"
	else term_close "the revocation did not finish" "$RE"; fi
	PW_IN=""
}

# --- Certificate actions -------------------------------------------------------
activate() { # Enter / o
	if ! sel_gi; then
		case $SHEET in
		0) le_new ;;
		4) ca_new ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	if ((SHEET >= 3)); then
		inspect row
		return
	fi
	action_busy && return
	case $SHEET in
	0) le_view "$GI" ;;
	1) pv_set ;;
	2) setup_run "${SU_ID[$GI]}" ;;
	esac
}

le_view() {
	local i=$1
	need_eng_of "$i" || return
	term_open "${LE_NAME[$i]}"
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		run_read as_root certbot certificates --cert-name "${LE_NAME[$i]}"
	else
		ecc_flag "$i"
		run_read acme_cmd --info -d "${LE_NAME[$i]}" ${ECCF[@]+"${ECCF[@]}"}
		if [[ $OSSL == ok && -r ${LE_CERT[$i]} ]] && GATE_READ=1 confirm_yes "  Show the certificate itself? [y/N] "; then
			page cert_text "${LE_CERT[$i]}"
		fi
	fi
	term_close
}

le_renew() { # R
	((SHEET == 0)) || {
		not_here R "renew works on the certs sheet"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI a f=0 nm=${LE_NAME[$GI]}
	need_eng_of "$i" || return
	term_open "Renew — $nm"
	if [[ ${LE_METH[$i]} == dns:manual ]]; then
		if [[ ${LE_ENG[$i]} == acme ]]; then
			printf '  %sManual DNS: acme.sh prints new TXT records, you add them, then it\n  checks them.%s\n\n' "$DI" "$R"
			ecc_flag "$i"
			local ecc=0
			((${#ECCF[@]})) && ecc=1
			local -a args=(--renew -d "$nm" --force --yes-I-know-dns-manual-mode-enough-go-ahead-please ${ECCF[@]+"${ECCF[@]}"})
			acme_manual "$nm" "$ecc" 0 "${args[@]}"
			return
		fi
		# certbot renew cannot answer a manual challenge: request it again.
		local doms=${LE_DOMS[$i]} d
		[[ ${LE_ST[$i]} == ok ]] && rec_split "${LE_REC[$i]}" && [[ -n $CUR_SANS ]] && doms=$CUR_SANS
		printf '  %sManual DNS: certbot asks for the TXT records again and waits for you.%s\n\n' "$DI" "$R"
		ask doms "  domains " "${doms//,/ }"
		local -a dl=() args=(certonly --manual --preferred-challenges dns --cert-name "$nm" --force-renewal)
		read -ra dl <<EOF2
${doms//,/ }
EOF2
		for d in "${dl[@]}"; do args+=(-d "$d"); done
		printf '\n'
		if run_shown as_root certbot "${args[@]}"; then term_close "$nm renewed" "$GR"; else term_close "renew failed" "$RE"; fi
		return
	fi
	confirm_extra "  Force it even when it is not due yet? [y/N] " && f=1
	printf '\n'
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		local -a args=(renew --cert-name "$nm")
		((f)) && args+=(--force-renewal)
		if run_shown as_root certbot "${args[@]}"; then term_close "$nm renewed (or not yet due)" "$GR"; else term_close "renew failed" "$RE"; fi
	else
		ecc_flag "$i"
		local -a args=(--renew -d "$nm" ${ECCF[@]+"${ECCF[@]}"})
		((f)) && args+=(--force)
		run_shown acme_cmd "${args[@]}"
		((RC == 2)) && CLI_RC=0 # not due yet
		if ((RC == 0 || RC == 2)); then term_close "$nm renewed (or not yet due)" "$GR"; else term_close "renew failed" "$RE"; fi
	fi
}

le_domains() { # E
	((SHEET == 0)) || {
		not_here E "change domains works on the certs sheet"
		return
	}
	sel_gi || return
	need_eng_of "$GI" || return
	le_new "$GI"
}

cb_hook_body() { # cert-name : certbot reconfigure --deploy-hook (prints)
	local nm=$1 h def="systemctl reload nginx"
	command -v nginx >/dev/null 2>&1 || def=""
	ask h "  command after each renewal " "$def"
	[[ -n $h ]] || return 0
	printf '\n'
	run_shown as_root certbot reconfigure --cert-name "$nm" --deploy-hook "$h" ||
		printf '  %scertbot older than 2.3 has no reconfigure: add  renew_hook = %s\n  under [renewalparams] in %s/renewal/%s.conf%s\n' "$YE" "$h" "$LE_DIR" "$nm" "$R"
}

acme_install_body() { # main ecc dir reload : acme.sh --install-cert (prints)
	local nm=$1 ecc=$2 dir=$3 rl=$4 def rdef
	local -a args=()
	def="${HOME:-}/certs/${nm#\*.}"
	[[ ${EUID:-1} == 0 ]] && def="/etc/ssl/${nm#\*.}"
	[[ -n $dir ]] && def=$dir
	rdef=""
	if command -v nginx >/dev/null 2>&1; then
		if [[ ${EUID:-1} == 0 ]]; then rdef="systemctl reload nginx"; else rdef="sudo systemctl reload nginx"; fi
	fi
	[[ -n $rl ]] && rdef=$rl
	printf '\n  %sacme.sh copies the key and full chain there now and after every renewal,\n  then runs the reload command. The folder must be writable by you.%s\n' "$DI" "$R"
	ask dir "  folder " "$def"
	if [[ $dir != /* ]]; then
		printf '  cancelled — the folder must be an absolute path.\n'
		return 1
	fi
	ask rl "  reload command (empty: none) " "$rdef"
	[[ -n $GATE ]] || mkdir -p -- "$dir" 2>/dev/null || {
		printf '  %s✖ cannot create %s (run as root, or pick a folder of yours)%s\n' "$RE" "$dir" "$R"
		return 1
	}
	args=(--install-cert -d "$nm" --key-file "$dir/privkey.pem" --fullchain-file "$dir/fullchain.pem" --cert-file "$dir/cert.pem")
	((ecc)) && args+=(--ecc)
	[[ -n $rl ]] && args+=(--reloadcmd "$rl")
	printf '\n'
	run_shown acme_cmd "${args[@]}" || return 1
	printf '\n  %snginx:%s\n    ssl_certificate     %s/fullchain.pem;\n    ssl_certificate_key %s/privkey.pem;\n' "$DI" "$R" "$dir" "$dir"
}

le_install() { # I
	((SHEET == 0)) || {
		not_here I "install works on CERTS (1), and on INVENTORY (4) for what a CA sent"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI nm=${LE_NAME[$GI]} dir=""
	need_eng_of "$i" || return
	term_open "Install — $nm"
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		printf '  certbot keeps the current files here (they follow every renewal):\n'
		printf '    %s/live/%s/fullchain.pem\n    %s/live/%s/privkey.pem\n\n' "$LE_DIR" "$nm" "$LE_DIR" "$nm"
		printf '  %snginx:%s\n    ssl_certificate     %s/live/%s/fullchain.pem;\n    ssl_certificate_key %s/live/%s/privkey.pem;\n\n' "$DI" "$R" "$LE_DIR" "$nm" "$LE_DIR" "$nm"
		[[ ${LE_INST[$i]} == nginx* ]] && printf '  %sAlready installed into nginx by certbot (it reloads nginx itself).%s\n\n' "$DI" "$R"
		[[ -n ${LE_HOOK[$i]} ]] && printf '  current command after renewal: %s\n\n' "${LE_HOOK[$i]}"
		cb_hook_body "$nm"
		term_close "install settings done" "$GR"
		return
	fi
	ecc_flag "$i"
	[[ -n ${LE_INST[$i]} ]] && dir=${LE_INST[$i]%/*}
	if acme_install_body "$nm" "${#ECCF[@]}" "$dir" "${LE_HOOK[$i]}"; then
		term_close "$nm installed" "$GR"
	else
		term_close "install failed" "$RE"
	fi
}

cb_conf_set() { # file True|False -> the renewal conf with autorenew set, on stdout
	local line in=0 set=0
	local -a lines=()
	if [[ -r $1 ]]; then
		while IFS= read -r line || [[ -n $line ]]; do lines+=("${line%$'\r'}"); done <"$1"
	else
		while IFS= read -r line || [[ -n $line ]]; do lines+=("${line%$'\r'}"); done < <(as_root cat -- "$1")
	fi
	((${#lines[@]})) || return 1
	for line in "${lines[@]}"; do
		case $line in
		"[renewalparams]")
			printf '%s\nautorenew = %s\n' "$line" "$2"
			in=1 set=1
			continue
			;;
		"["*) in=0 ;;
		esac
		if ((in)) && [[ $line =~ ^autorenew[[:space:]]*= ]]; then continue; fi
		printf '%s\n' "$line"
	done
	((set)) || printf '\n[renewalparams]\nautorenew = %s\n' "$2"
	return 0
}

le_auto() { # A
	((SHEET == 0)) || {
		not_here A "auto-renew works on the certs sheet"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI nm=${LE_NAME[$GI]} conf to=False word=off tmp a
	need_eng_of "$i" || return
	if [[ ${LE_AUTO[$i]} == 2 ]]; then
		toast "A: manual DNS cannot renew on its own — R renews it, or request it again with an API key (E)" "$YE"
		return
	fi
	if [[ ${LE_ENG[$i]} == acme ]]; then
		toast "A: acme.sh renews all its certificates from one cron job — SETUP (3) turns it on/off" "$YE"
		return
	fi
	conf="$LE_DIR/renewal/$nm.conf"
	[[ ${LE_AUTO[$i]} == 0 ]] && to=True word=on
	term_open "Auto-renew $word — $nm"
	if [[ $to == False ]]; then
		printf '  certbot renew (and its timer) will skip %s; it expires unless you\n  renew it by hand (R). Its files stay.\n\n' "$nm"
	else
		printf '  certbot renew (and its timer) will renew %s again when it is due.\n\n' "$nm"
	fi
	printf '  Sets %sautorenew = %s%s in [renewalparams] of\n  %s\n\n' "$B" "$to" "$R" "$conf"
	if ! confirm_yes "  Change it? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	tmp="${TMPDIR:-/tmp}/sslm-renewal.$$"
	if ! cb_conf_set "$conf" "$to" >"$tmp"; then
		rm -f -- "$tmp"
		printf '  %s✖ could not read %s%s\n' "$RE" "$conf" "$R"
		term_close "could not read the renewal conf" "$RE"
		return
	fi
	printf '\n'
	if ! run_shown as_root cp -- "$tmp" "$conf"; then
		rm -f -- "$tmp"
		term_close "could not change the renewal conf" "$RE"
		return
	fi
	rm -f -- "$tmp"
	if [[ $to == True ]]; then
		if [[ -n $SCHED_UNIT ]]; then
			printf '\n  %sThe renewal timer %s is disabled, so nothing renews on its own.%s\n' "$YE" "$SCHED_UNIT" "$R"
			ask a "  Enable it now? [Y/n] "
			[[ $a == [nN]* ]] || run_shown as_root systemctl enable --now "$SCHED_UNIT"
		elif [[ $SCHED == "none found" ]]; then
			cb_cron_add
		fi
	fi
	term_close "auto-renew $word — $nm" "$GR"
}

cb_cron_add() { # offer root's crontab line for certbot renew (prints)
	local a
	printf '\n  %sNo certbot timer or cron job was found. A daily one as root:%s\n' "$YE" "$R"
	printf '    17 3 * * * certbot renew -q\n'
	ask a "  Add that line to root's crontab now? [y/N] "
	if [[ $a == [yY]* ]]; then
		run_shown as_root sh -c '(crontab -l 2>/dev/null; echo "17 3 * * * certbot renew -q") | crontab -'
	fi
}

le_dry() { # T
	case $SHEET in
	1)
		pv_test
		return
		;;
	0) ;;
	*)
		not_here T "dry run is on the certs sheet, key test on the dns sheet"
		return
		;;
	esac
	sel_gi || return
	action_busy && return
	if [[ ${LE_ENG[$GI]} == acme ]]; then
		toast "T: acme.sh has no dry run — request with staging (i, staging y) to test" "$YE"
		return
	fi
	need_eng_of "$GI" || return
	term_open "Renewal dry run — ${LE_NAME[$GI]}"
	if run_read as_root certbot renew --dry-run --cert-name "${LE_NAME[$GI]}"; then
		term_close "dry run passed" "$GR"
	else
		term_close "dry run failed" "$RE"
	fi
}

typed_name() { # name : 0 when the user types it back
	local t
	ask_name t "  Type ${B}$1${R} to confirm: " "$1"
	[[ $t == "$1" ]] && prod_typed
}

le_revoke() { # X
	((SHEET == 0)) || {
		not_here X "revoke works on the certs sheet"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI nm=${LE_NAME[$GI]} del=0
	need_eng_of "$i" || return
	term_open "Revoke — $nm"
	printf '  %sRevoking tells the CA that the certificate must no longer be trusted\n  (the private key leaked, say). Browsers then refuse it: a site still\n  using it breaks. This cannot be undone.%s\n\n' "$YE" "$R"
	cert_facts "$i"
	if ! typed_name "$nm"; then
		printf '  cancelled — nothing revoked.\n'
		term_close "cancelled"
		return
	fi
	((${#US[@]})) && printf '  %sThe configurations above still name its files: a server cannot start without them.%s\n' "$YE" "$R"
	confirm_extra "  Also delete its files and renewal settings afterwards? [y/N] " && del=1
	printf '\n'
	if ! same_cert "$i"; then
		term_close "nothing was revoked" "$RE"
		return
	fi
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		local -a args=(revoke --cert-name "$nm" --non-interactive)
		if ((del)); then args+=(--delete-after-revoke); else args+=(--no-delete-after-revoke); fi
		if run_shown as_root certbot "${args[@]}"; then
			((del)) || say "Its files stay and so does its renewal: the next one brings a new certificate."
			term_close "$nm revoked" "$GR"
		else term_close "revoke failed" "$RE"; fi
		return
	fi
	ecc_flag "$i"
	if ! run_shown acme_cmd --revoke -d "$nm" ${ECCF[@]+"${ECCF[@]}"}; then
		term_close "revoke failed" "$RE"
		return
	fi
	if ((del)); then acme_delete_body "$i"; else say "Its renewal stays: the next one brings a new certificate."; fi
	term_close "$nm revoked" "$GR"
}

acme_delete_body() { # index : stop renewing, then remove the folder (prints)
	local i=$1
	ecc_flag "$i"
	run_shown acme_cmd --remove -d "${LE_NAME[$i]}" ${ECCF[@]+"${ECCF[@]}"} || return 1
	if [[ -n ${LE_DIRN[$i]} && -d $ACME_HOME/${LE_DIRN[$i]} ]]; then
		confirm_extra "  Delete the folder $ACME_HOME/${LE_DIRN[$i]} too (key and certificate)? [y/N] " && run_shown rm -rf -- "$ACME_HOME/${LE_DIRN[$i]}"
	fi
	[[ -n ${LE_INST[$i]} ]] && printf '  %sThe installed copies (%s) are left alone.%s\n' "$DI" "${LE_INST[$i]%/*}" "$R"
	return 0
}

le_delete() { # d on the certs sheet
	sel_gi || return
	local i=$GI nm=${LE_NAME[$GI]}
	need_eng_of "$i" || return
	term_open "Delete — $nm"
	printf '  Stops renewing %s and removes it from %s.\n  A site still pointing at its files stops loading when they go.\n\n' "$nm" "${LE_ENG[$i]/acme/acme.sh}"
	cert_facts "$i"
	((${#US[@]})) && printf '  %sChange those configurations first, or the server does not start again.%s\n\n' "$YE" "$R"
	if ! typed_name "$nm"; then
		printf '  cancelled — nothing deleted.\n'
		term_close "delete cancelled"
		return
	fi
	printf '\n'
	if ! same_cert "$i"; then
		term_close "nothing was deleted" "$RE"
		return
	fi
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		if run_shown as_root certbot delete --cert-name "$nm" --non-interactive; then term_close "$nm deleted" "$GR"; else term_close "delete failed" "$RE"; fi
	else
		if acme_delete_body "$i"; then term_close "$nm deleted" "$GR"; else term_close "delete failed" "$RE"; fi
	fi
}

# --- Setup sheet ---------------------------------------------------------------
setup_run() { # row id
	local a email
	case $1 in
	certbot)
		term_open "certbot"
		if [[ -n $CB_VER ]]; then
			run_read as_root certbot plugins
			printf '  %sGoDaddy for certbot: pip install certbot-dns-godaddy (into certbot'"'"'s\n  Python). acme.sh has GoDaddy built in.%s\n' "$DI" "$R"
		else
			printf '  certbot is not installed. Install it with the system'"'"'s packages:\n\n'
			printf '    Debian/Ubuntu  sudo apt install certbot python3-certbot-nginx\n'
			printf '    Fedora/RHEL    sudo dnf install certbot python3-certbot-nginx\n'
			printf '    Alpine         sudo apk add certbot certbot-nginx\n'
			printf '    snap           sudo snap install --classic certbot\n'
			printf '    macOS          brew install certbot\n\n'
			printf '  %sOr use acme.sh (next rows): no root, GoDaddy built in.%s\n' "$DI" "$R"
		fi
		term_close
		;;
	cbsched)
		if [[ -z $CB_VER ]]; then
			toast "certbot is not installed" "$YE"
			return
		fi
		term_open "certbot renewal"
		printf '  now: %s\n\n' "${SCHED:-unknown}"
		if [[ -n $SCHED_UNIT ]]; then
			ask a "  Enable $SCHED_UNIT now? [Y/n] "
			[[ $a == [nN]* ]] || run_shown as_root systemctl enable --now "$SCHED_UNIT"
		elif [[ $SCHED == "none found" ]]; then
			cb_cron_add
		else
			printf '  %sRenewal is scheduled; T on a certificate tests it.%s\n' "$GR" "$R"
		fi
		term_close
		;;
	acme)
		if [[ -n $AC_BIN ]]; then
			term_open "acme.sh"
			if confirm_yes "  Upgrade acme.sh to its newest version? [y/N] "; then
				printf '\n'
				run_shown acme_cmd --upgrade
			fi
			term_close
			return
		fi
		term_open "Install acme.sh"
		if ! command -v curl >/dev/null 2>&1; then
			printf '  %scurl is needed to download it.%s\n' "$RE" "$R"
			term_close "install cancelled" "$RE"
			return
		fi
		printf '  Downloads the official installer from get.acme.sh and installs into\n  %s, with a daily cron job for renewals. No root needed.\n\n' "$ACME_HOME"
		ask email "  e-mail for Let's Encrypt notices (optional) "
		if [[ -n $email && ! $email =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
			printf '\n  cancelled — not an e-mail address.\n'
			term_close "cancelled"
			return
		fi
		if ! confirm_yes "  Install it? [y/N] "; then
			printf '  cancelled.\n'
			term_close "cancelled"
			return
		fi
		printf '\n'
		local -a sa=(sh -s)
		[[ -n $email ]] && sa+=("email=$email")
		[[ $ACME_HOME != "${HOME:-}/.acme.sh" ]] && printf '  %sThe installer always uses ~/.acme.sh; ACME_HOME (%s) is not used by it.%s\n\n' "$YE" "$ACME_HOME" "$R"
		if run_shown sh -c 'curl -fsSL https://get.acme.sh | "$@"' sh "${sa[@]}"; then
			acme_find
			[[ -n $AC_BIN ]] && run_shown acme_cmd --set-default-ca --server letsencrypt
			term_close "acme.sh installed" "$GR"
		else
			term_close "install failed" "$RE"
		fi
		;;
	accron)
		if [[ -z $AC_BIN ]]; then
			toast "acme.sh is not installed" "$YE"
			return
		fi
		if [[ $AC_CRON == na ]]; then
			toast "no cron here — run acme.sh --cron daily from your scheduler" "$YE"
			return
		fi
		term_open "acme.sh renewal job"
		if [[ $AC_CRON == on ]]; then
			printf '  %sWithout it no acme.sh certificate renews on its own.%s\n\n' "$YE" "$R"
			confirm_yes "  Remove the daily acme.sh cron job? [y/N] " && run_shown acme_cmd --uninstall-cronjob
		else
			ask a "  Install the daily acme.sh cron job? [Y/n] "
			[[ $a == [nN]* ]] || run_shown acme_cmd --install-cronjob
		fi
		term_close
		;;
	legacy)
		term_open "Old self-signed renewal job"
		if ! declare -F sc_remove >/dev/null; then
			term_close "lib/sched.sh is missing" "$RE"
			return
		fi
		if confirm_yes "  Remove the job $AR_TASK? [y/N] "; then
			printf '\n'
			run_shown sc_remove "$AR_TASK"
			term_close "old job removed" "$GR"
		else
			term_close "cancelled"
		fi
		;;
	esac
}

new_item() { # i
	case $SHEET in
	0 | 1) le_new ;;
	3) root_add ;;
	4) ca_new ;;
	2) sel_gi && setup_run "${SU_ID[$GI]}" ;;
	esac
}

do_remove() { # d
	action_busy && return
	case $SHEET in
	0) le_delete ;;
	1) pv_forget ;;
	3) root_remove ;;
	4) toast "d: nothing is deleted here. X revokes; the files are in $CA_HOME" "$YE" ;;
	*) not_here d "delete works on certificates and saved keys" ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:i) new_item ;;
	KEY:d) do_remove ;;
	KEY:R) if ((SHEET == 4)); then ca_crl; else le_renew; fi ;;
	KEY:E) le_domains ;;
	KEY:I) if ((SHEET == 3)); then sg_form; else le_install; fi ;;
	KEY:C) csr_new ;;
	KEY:F) cv_form ;;
	KEY:A) le_auto ;;
	KEY:T) le_dry ;;
	KEY:X) if ((SHEET == 4)); then ca_revoke; else le_revoke; fi ;;
	KEY:v) inspect row ;;
	KEY:V) inspect any ;;
	KEY:L) le_history ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (no lib/tui.sh needed) ----------------------------
cell() { # var text width : left-aligned, cut to width (ASCII tables only)
	local _t=$2
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%-*s' "$3" "$_t"
}

plain_days() { # days -> PD
	if [[ -z $1 ]]; then
		PD="?"
	elif (($1 < 0)); then
		PD="expired"
	else
		PD="$1d"
	fi
}

cli_inspect() { # file-or-host:port [key-file] : exit 1 when something is wrong with it
	if ! x_run "$1" "${2:-}"; then
		printf 'ssl: %s\n' "$X_ERR" >&2
		cli_done 1
		return
	fi
	cli_done "$X_RC"
}
cli_fix() { # file [new-file]
	local new=${2:-} f
	pf_typed f "$1" "$PWD"
	[[ -n $new ]] || { new="${f%.*}.fixed.${f##*.}" && [[ ${f##*/} == *.* ]] || new=$f.fixed; }
	if ! x_begin || ! x_file "$f"; then
		cli_bad "${X_ERR:-no folder for temporary files}"
		return
	fi
	x_chain
	if [[ $X_CHAIN == ok ]]; then
		cli_same "the chain in $f is in order: nothing to write"
	elif ! x_fixable; then
		cli_bad "$f cannot be rewritten: PEM files with at most $X_MAX readable certificates only"
	elif [[ -e $new || -L $new ]]; then
		cli_bad "$new is there already"
	elif cli_ok "Write its $XTOTAL certificates in the right order to $new?"; then
		x_fix "$f" "$new" || cli_done 1
	fi
}

cli_csr() { # names [folder] [key kind]
	local dirf=${2:-} dir
	case ${3:-rsa2048} in rsa2048 | rsa3072 | rsa4096 | ec256 | ec384) ;; *)
		cli_bad "the key is one of rsa2048 rsa3072 rsa4096 ec256 ec384"
		return
		;;
	esac
	names_read "$1" || {
		cli_bad "$QW"
		return
	}
	csr_dir
	cli_ok "Make a new key and a request for ${QN[*]} in $dir?" || return
	csr_make "${3:-rsa2048}" "$dir" && csr_after
}
cli_install() { # certificate key [chain]
	local c k h=${3:-}
	pf_typed c "$1" "$PWD"
	pf_typed k "$2" "$PWD"
	[[ -n $h ]] && pf_typed h "$h" "$PWD"
	sg_install "$c" "$h" "$k" "${k%.*}.csr" "${k%.*}.crt"
}
cli_convert() { # file new-file [key]
	local f n k=${3:-} to old=0 wk=0 p2
	pf_typed f "$1" "$PWD"
	pf_typed n "$2" "$PWD"
	case $n in
	*.[pP]12 | *.[pP][fF][xX]) to=pfx ;;
	*.der) to=der ;;
	*.pem | *.crt) to=pem ;;
	*)
		cli_bad "the new file ends in .pfx, .p12, .der, .pem or .crt: that says what it becomes"
		return
		;;
	esac
	PW_IN="" PW_OUT=""
	if [[ $to == pfx ]]; then
		[[ -n $k ]] || { key_near "$f" && k=$KF; }
		[[ -n $k ]] || {
			cli_bad "a PFX file needs the private key as the third argument"
			return
		}
		pf_typed k "$k" "$PWD"
		cli_ok "Write $n with the certificate and the key $k?" || return
		if [[ -z $GATE ]]; then
			key_pass "$k" || return
			ask_secret PW_OUT "  password for the new file "
			((CLI_REF)) && return
			pw_bad "$PW_OUT" && cli_bad "the password: $QW" && return
			ask_secret p2 "  once more "
			[[ $PW_OUT == "$p2" ]] || {
				cli_bad "the two passwords differ"
				return
			}
		fi
		confirm_extra "  For old systems (3DES and SHA-1; Windows before 10 1709, Java before 8u301)? [y/N] " && old=1
	else
		cli_ok "Write $n?" || return
		if [[ $f == *.[pP]12 || $f == *.[pP][fF][xX] ]]; then
			x_begin && ! pfx_open "$f" && ask_secret PW_IN "  password of ${f##*/} "
			((CLI_REF)) && return
			[[ $to == pem ]] && confirm_extra "  Write its private key too (${n%.*}.key, no passphrase)? [y/N] " && wk=1
		fi
	fi
	cv_run "$f" "$to" "$n" "$k" "$old" "$wk"
	PW_IN="" PW_OUT=""
}

cli_verb() { # renew certificate | inspect … | fix-chain … : (act_cli, lib/tui.sh)
	local n=$2 i hits=0
	case $1 in
	csr | install | convert)
		if [[ -z ${_FILES_LIB_LOADED:-} ]] || ! command -v openssl >/dev/null 2>&1; then
			cli_bad "openssl and lib/files.sh are needed"
			return
		fi
		"cli_$1" "${@:2}"
		return
		;;
	inspect)
		cli_inspect "$2" "${3:-}"
		return
		;;
	fix-chain)
		cli_fix "$2" "${3:-}"
		return
		;;
	esac
	SCAN_LITE=1
	scan_apply <<EOF
$(scan_job)
EOF
	SHEET=0
	build_list
	# One name can stand for two: acme.sh keeps an RSA and an ECC certificate.
	for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
		[[ $n == "${LE_NAME[$i]}" ]] && cli_sel "$i" || continue
		hits=$((hits + 1))
		if [[ ${LE_METH[$i]} == dns:manual ]]; then
			cli_bad "$n needs new TXT records by hand: renew it in the tool"
		else le_renew; fi
	done
	((hits)) || cli_bad "no certificate named \"$n\" (see --list)"
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i warn crit n use
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'ssl: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin ssl "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	ck_num SSL_WARN 21
	warn=$CK_N
	ck_num SSL_CRIT 7
	crit=$CK_N
	for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
		n=${LE_NAME[$i]}
		CUR_DAYS=""
		[[ ${LE_ST[$i]} == ok ]] && rec_split "${LE_REC[$i]}"
		if [[ ! $CUR_DAYS =~ ^-?[0-9]+$ ]]; then
			ck_add unknown "$n" "its expiry date cannot be read"
		elif ((CUR_DAYS < 0)); then
			ck_add crit "$n" "expired $((-CUR_DAYS)) day(s) ago"
		elif ((CUR_DAYS <= crit)); then
			ck_add crit "$n" "expires in $CUR_DAYS day(s)"
		elif ((CUR_DAYS <= warn)); then
			ck_add warn "$n" "expires in $CUR_DAYS day(s)"
		elif [[ ${LE_HS[$i]} == fail && ${LE_AUTO[$i]} != 0 && ! ${LE_HT[$i]} < $CUR_FROM ]]; then
			ck_add warn "$n" "the renewal of ${LE_HT[$i]} failed: ${LE_HR[$i]} ($CUR_DAYS days left)"
		elif [[ ${LE_AUTO[$i]} == 0 ]]; then
			ck_add warn "$n" "automatic renewal is off ($CUR_DAYS days left)"
		elif [[ ${LE_ENG[$i]} == certbot && ${LE_AUTO[$i]} != 2 && ($SCHED == *disabled || $SCHED == "none found") ]]; then
			ck_add warn "$n" "nothing runs certbot renew (${SCHED:-none found}; $CUR_DAYS days left)"
		elif [[ ${LE_ENG[$i]} == acme && ${LE_AUTO[$i]} != 2 && $AC_CRON == off ]]; then
			ck_add warn "$n" "the acme.sh renewal job is off ($CUR_DAYS days left)"
		else
			ck_add ok "$n" "$CUR_DAYS days left"
		fi
	done
	# Of the others only what a web server or proxy is configured to use: a
	# forgotten file is no reason to call a healthy server broken. Asked for
	# by its path, any file is judged.
	for ((i = 0; i < ${#IV_PATH[@]}; i++)); do
		n=${IV_PATH[$i]}
		[[ -n ${IV_USE[$i]} ]] || { ((${#CK_ONLY[@]})) && ck_want "$n"; } || continue
		rec_split "${IV_REC[$i]}"
		use=${IV_USE[$i]%%$'\t'*}
		[[ -n $use ]] && use=" (used by $use)"
		case ${IV_ST[$i]} in
		missing) ck_add crit "$n" "there is no such file$use" ;;
		none) ck_add crit "$n" "holds no certificate$use" ;;
		ok)
			if [[ ! $CUR_DAYS =~ ^-?[0-9]+$ ]]; then
				ck_add unknown "$n" "its expiry date cannot be read$use"
			elif ((CUR_DAYS < 0)); then
				ck_add crit "$n" "expired $((-CUR_DAYS)) day(s) ago$use"
			elif [[ ${IV_KEY[$i]} == differs ]]; then
				ck_add crit "$n" "the key ${IV_KEYF[$i]} does not belong to it$use"
			elif [[ ${IV_KEY[$i]} == missing ]]; then
				ck_add crit "$n" "its key ${IV_KEYF[$i]} does not exist$use"
			elif ((CUR_DAYS <= crit)); then
				ck_add crit "$n" "expires in $CUR_DAYS day(s)$use"
			elif ((CUR_DAYS <= warn)); then
				ck_add warn "$n" "expires in $CUR_DAYS day(s)$use"
			else ck_add ok "$n" "$CUR_DAYS days left$use"; fi
			;;
		request) ck_add ok "$n" "a request that waits for its certificate" ;;
		*) ck_add unknown "$n" "cannot be read$use" ;;
		esac
	done
	# The own CA, as "ca-id" and "ca-id/name".
	for ((i = 0; i < ${#CR_T[@]}; i++)); do
		cr_words "$i"
		n=${CR_CA[$i]}
		[[ ${CR_T[$i]} == ca ]] || n+="/${CR_NAME[$i]}"
		if [[ ${CR_T[$i]} == ca && -n ${CR_CRLD[$i]} ]]; then
			use="its revocation list ends ${CR_CRL[$i]} (R on the ca sheet writes it again)"
			if ((CR_CRLD[i] < 0)); then
				ck_add crit "$n" "its revocation list ended ${CR_CRL[$i]}: servers that use it refuse every client"
			elif ((CR_CRLD[i] <= crit)); then
				ck_add crit "$n" "$use"
			elif ((CR_CRLD[i] <= warn)); then ck_add warn "$n" "$use"; fi
		fi
		[[ $CRS == revoked ]] && continue
		if [[ ! $CUR_DAYS =~ ^-?[0-9]+$ ]]; then
			ck_add unknown "$n" "its expiry date cannot be read"
		elif [[ ${CR_T[$i]} != ca ]] && { cr_newer "$i" || ((CUR_DAYS < -30)); }; then
			: # replaced, or ended so long ago that nobody waits for it
		elif ((CUR_DAYS < 0)); then
			ck_add crit "$n" "expired $((-CUR_DAYS)) day(s) ago"
		elif ((CUR_DAYS <= crit)); then
			ck_add crit "$n" "expires in $CUR_DAYS day(s)"
		elif ((CUR_DAYS <= warn)) || { [[ ${CR_T[$i]} == ca ]] && ((CUR_DAYS <= CA_WARN)); }; then
			ck_add warn "$n" "expires in $CUR_DAYS day(s)"
		else ck_add ok "$n" "$CUR_DAYS days left"; fi
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i au days until sans hs est
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'ssl: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open ssl
	js_val certbot "$CB_VER" acme_sh "$AC_VER" certbot_renewal "$SCHED" acme_cron "$AC_CRON" expiring_soon# "$NEXP"
	js_table certificates
	for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
		days="" until="" sans=""
		if [[ ${LE_ST[$i]} == ok ]]; then
			rec_split "${LE_REC[$i]}"
			days=$CUR_DAYS until=$CUR_UNTIL sans=$CUR_SANS
		fi
		case ${LE_AUTO[$i]} in 2) au=manual ;; 0) au=off ;; *) au=auto ;; esac
		hs=${LE_HS[$i]}
		[[ $hs == fail ]] && hs=failed
		est=""
		[[ -n ${LE_NEXT[$i]} ]] && est=0 && [[ ${LE_ENG[$i]} == certbot ]] && est=1
		js_row name "${LE_NAME[$i]}" state "${LE_ST[$i]}" days_left# "$days" until "$until" \
			engine "${LE_ENG[$i]/acme/acme.sh}" domains "${LE_DOMS[$i]}" names_in_certificate "$sans" renewal "$au" \
			certificate "${LE_CERT[$i]}" next_renewal "${LE_NEXT[$i]}" next_renewal_estimated? "$est" \
			last_renewal "${LE_HT[$i]}" last_renewal_state "$hs" last_renewal_reason "${LE_HR[$i]}" used_by "${LE_USE[$i]//$'\t'/, }"
	done
	js_table inventory
	for ((i = 0; i < ${#IV_PATH[@]}; i++)); do
		rec_split "${IV_REC[$i]}"
		est=""
		[[ ${IV_ST[$i]} == ok ]] && est=$CUR_SELF
		js_row file "${IV_PATH[$i]}" state "${IV_ST[$i]}" name "$CUR_CN" days_left# "$CUR_DAYS" until "$CUR_UNTIL" \
			names "$CUR_SANS" issuer "$CUR_ISS" self_signed? "$est" \
			key_state "${IV_KEY[$i]}" key_file "${IV_KEYF[$i]}" used_by "${IV_USE[$i]//$'\t'/, }"
	done
	js_table own_ca
	for ((i = 0; i < ${#CR_T[@]}; i++)); do
		rec_split "${CR_REC[$i]}"
		js_row kind "${CR_T[$i]}" ca "${CR_CA[$i]}" name "${CR_NAME[$i]}" state "${CR_ST[$i]}" days_left# "$CUR_DAYS" until "$CUR_UNTIL" \
			names "$CUR_SANS" serial "${CR_SER[$i]}" revoked "${CR_RV[$i]}" reason "${CR_WHY[$i]}" certificate "${CR_FILE[$i]}" \
			limits "${CR_LIM[$i]}" key_state "${CR_KEY[$i]}" crl_until "${CR_CRL[$i]}"
	done
	js_table notes
	for ((i = 0; i < ${#INV_W[@]}; i++)); do js_row text "${INV_W[$i]}"; done
	js_close
}

print_plain() {
	local i a b c d e e2
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "SSL MANAGER" "$TOOLBOX_VERSION"
	if [[ -n $CB_VER ]]; then a="certbot $CB_VER"; else a="certbot not found"; fi
	if [[ -n $AC_BIN ]]; then b="acme.sh $AC_VER"; else b="acme.sh not found"; fi
	printf '  %s · %s · %s expiring within 30 days\n' "$a" "$b" "$NEXP"
	[[ $OSSL == ok ]] || printf '  openssl not found: expiry dates unknown\n'

	printf '\n  CERTIFICATES (%s)\n' "${#LE_NAME[@]}"
	printf '  %-30s %-10s %-11s %-8s %-14s %s\n' NAME LEFT UNTIL ENGINE METHOD RENEW
	for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
		cell a "${LE_NAME[$i]}" 30
		d="-"
		case ${LE_ST[$i]} in
		ok)
			rec_split "${LE_REC[$i]}"
			plain_days "$CUR_DAYS"
			b=$PD d=${CUR_UNTIL:--}
			;;
		noread) b="root only" ;;
		*) b=missing ;;
		esac
		cell b "$b" 10
		e=${LE_ENG[$i]/acme/acme.sh}
		meth_short "${LE_METH[$i]}"
		cell c "$MS" 14
		case ${LE_AUTO[$i]} in 2) e2="by hand" ;; 0) e2=off ;; *) e2=auto ;; esac
		printf '  %s %s %-11s %-8s %s %s\n' "$a" "$b" "$d" "$e" "$c" "$e2"
	done

	a=0
	for ((i = 0; i < ${#LE_NAME[@]}; i++)); do
		[[ ${LE_HS[$i]} == fail ]] || continue
		((a)) || printf '\n  FAILED RENEWALS\n'
		a=1
		printf '  %s  %s: %s\n' "${LE_HT[$i]}" "${LE_NAME[$i]}" "${LE_HR[$i]}"
	done

	printf '\n  OTHER CERTIFICATES (%s)\n' "${#IV_PATH[@]}"
	((${#IV_PATH[@]})) && printf '  %-30s %-10s %-11s %-9s %s\n' NAME LEFT UNTIL KEY "FILE (USED BY)"
	for ((i = 0; i < ${#IV_PATH[@]}; i++)); do
		iv_words "$i"
		cell a "$IVN" 30
		cell b "$IVS" 10
		c=${IV_USE[$i]//$'\t'/, }
		printf '  %s %s %-11s %-9s %s%s\n' "$a" "$b" "${CUR_UNTIL:--}" "$IVK" "${IV_PATH[$i]}" "${c:+ ($c)}"
	done
	for ((i = 0; i < ${#INV_W[@]}; i++)); do printf '  note: %s\n' "${INV_W[$i]}"; done

	((${#CR_T[@]})) && printf '\n  OWN CA\n  %-30s %-10s %-11s %-9s %s\n' NAME LEFT UNTIL KIND FILE
	for ((i = 0; i < ${#CR_T[@]}; i++)); do
		cr_words "$i"
		a=${CR_NAME[$i]}
		[[ ${CR_T[$i]} == ca ]] || a="  $a"
		cell a "$a" 30
		cell b "$CRS" 10
		printf '  %s %s %-11s %-9s %s\n' "$a" "$b" "${CUR_UNTIL:--}" "${CR_T[$i]}" "${CR_FILE[$i]}"
	done

	printf '\n  DNS API KEYS\n'
	printf '  %-18s %-14s %-10s %s\n' PROVIDER ACME.SH CERTBOT PLUGIN
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		case ${PV_SAVED[$i]} in 2) a=saved ;; 1) a=partial ;; *) a="-" ;; esac
		b="-"
		((PV_HASINI[i])) && b=saved
		[[ ${PV_CB[$i]} == - ]] && b="n/a"
		c=${PV_CB[$i]}
		[[ $c == - ]] && c=""
		printf '  %-18s %-14s %-10s %s\n' "${PV_NAME[$i]}" "$a" "$b" "$c"
	done
	printf '\n  RENEWAL\n'
	[[ -n $CB_VER ]] && printf '  certbot: %s\n' "${SCHED:-unknown}"
	[[ -n $AC_BIN ]] && printf '  acme.sh: cron %s\n' "$AC_CRON"
	[[ $LEGACY == on ]] && printf '  old self-signed job %s still installed (SETUP removes it)\n' "$AR_TASK"
	printf '\n  %s\n\n' "Run ./cli.sh ssl in a terminal for the interactive UI."
	return 0
}

usage() { # header lines 5-22 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 22)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'ssl: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'ssl: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'ssl: ./cli.sh ssl --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="SSL MANAGER"
	TUI_DWG="SSL-004"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo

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
	--renew-due)
		# The old self-signed auto-renew job calls this; it was removed.
		printf 'ssl: self-signed auto-renew was removed (Let'"'"'s Encrypt only now).\n'
		printf 'ssl: remove this job on the SETUP sheet of ./cli.sh ssl.\n'
		exit 0
		;;
	--check)
		shift
		tool_check "$@"
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli ssl "$@"
			exit $?
		fi
		printf 'ssl: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
