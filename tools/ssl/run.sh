#!/usr/bin/env bash
# ============================================================================
#  SSL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Let's Encrypt certificates through certbot and acme.sh, wildcards included.
#  Sheets 01 certs (every Let's Encrypt certificate)  02 dns (provider API keys)
#         03 setup (certbot, acme.sh, their renewal jobs)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  details · set the key · run the setup step
#         i new certificate (wildcard: DNS API key or manual TXT records)
#         R renew  E change domains  I install + reload hook  A auto-renew
#         T dry run / test the API key  X revoke  d delete / forget the key
#         r refresh  / find  ? help  s settings  1-3 sheets
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  plain tables, or JSON; --check; -h / --help
#  Needs  certbot (via sudo) or acme.sh (as you); openssl for dates; curl
#  Store  API keys: ~/.acme.sh/account.conf, /etc/letsencrypt/<provider>.ini
#  CA     always Let's Encrypt (acme.sh gets --server letsencrypt); staging on request
#  Env    CERTBOT_DIR (default /etc/letsencrypt)  ACME_HOME (default ~/.acme.sh)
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
ACCT="$ACME_HOME/account.conf"

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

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

# --- openssl access (expiry dates only) --------------------------------------
# In Git Bash `openssl` is usually the native /mingw64/bin/openssl.exe: it
# cannot read /c/... paths, so path conversion is off and files go in on stdin.
ossl() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' openssl "$@"; }
# needs_sudo / as_root come from lib/tui.sh ("Privilege helpers"); main
# calls pick_sudo. Nothing on the --list path elevates.

# --- DNS providers -------------------------------------------------------------
# One provider per line:
#   id | name | acme.sh dnsapi | acme.sh variables | certbot plugin | certbot ini | test | how to get a key
# Variables: a leading + = not secret (typed visibly), a trailing ? = optional.
# certbot ini: "ini_key=VARIABLE …" (the same values, certbot's names); "-" =
# no credentials file (route53 reads the AWS credentials of root). certbot
# plugin "-" = this tool knows no certbot plugin for it (acme.sh only).
# test: gd / cf = T can check the key with one HTTPS request.
PV_ID=() PV_NAME=() PV_API=() PV_VARS=() PV_CB=() PV_INI=() PV_TEST=() PV_HELP=()
while IFS='|' read -r _a _b _c _d _e _f _g _h; do
	[[ -z $_a || $_a == \#* ]] && continue
	PV_ID+=("$_a") PV_NAME+=("$_b") PV_API+=("$_c") PV_VARS+=("$_d")
	PV_CB+=("$_e") PV_INI+=("$_f") PV_TEST+=("$_g") PV_HELP+=("$_h")
done <<'EOF_PROVIDERS'
godaddy|GoDaddy|dns_gd|GD_Key GD_Secret|dns-godaddy|dns_godaddy_key=GD_Key dns_godaddy_secret=GD_Secret|gd|developer.godaddy.com/keys: create a Production key (not Test). GoDaddy limits who may use its DNS API (it has asked for 10 or more domains or a Domain Pro plan); T tests the key. certbot needs the third-party certbot-dns-godaddy plugin.
cloudflare|Cloudflare|dns_cf|CF_Token +CF_Account_ID? +CF_Zone_ID?|dns-cloudflare|dns_cloudflare_api_token=CF_Token|cf|dash.cloudflare.com, My Profile, API Tokens: a token with Zone DNS Edit for the zone. Account or zone id only when the token is limited to one zone.
digitalocean|DigitalOcean|dns_dgon|DO_API_KEY|dns-digitalocean|dns_digitalocean_token=DO_API_KEY||cloud.digitalocean.com, API: a personal access token with write scope.
route53|AWS Route 53|dns_aws|+AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY|dns-route53|-||An IAM user allowed route53:ListHostedZones, GetChange and ChangeResourceRecordSets. certbot reads root's AWS credentials (/root/.aws), not a file from here.
namecheap|Namecheap|dns_namecheap|+NAMECHEAP_USERNAME NAMECHEAP_API_KEY +NAMECHEAP_SOURCEIP|-|-||Profile, Tools, API Access: enable it and whitelist this server's public IP (the source IP asked here).
linode|Linode / Akamai|dns_linode_v4|LINODE_V4_API_KEY|dns-linode|dns_linode_key=LINODE_V4_API_KEY||cloud.linode.com, API Tokens: Domains read/write.
ovh|OVH|dns_ovh|+OVH_END_POINT OVH_AK OVH_AS OVH_CK|dns-ovh|dns_ovh_endpoint=OVH_END_POINT dns_ovh_application_key=OVH_AK dns_ovh_application_secret=OVH_AS dns_ovh_consumer_key=OVH_CK||Create an application token at the endpoint's /createToken page; end point e.g. ovh-eu.
porkbun|Porkbun|dns_porkbun|PORKBUN_API_KEY PORKBUN_SECRET_API_KEY|-|-||porkbun.com/account/api, then turn on API access for the domain.
namesilo|NameSilo|dns_namesilo|Namesilo_Key|-|-||namesilo.com, API Manager.
vultr|Vultr|dns_vultr|VULTR_API_KEY|-|-||my.vultr.com, Account, API.
duckdns|DuckDNS|dns_duckdns|DuckDNS_Token|-|-||The token shown on duckdns.org after signing in.
EOF_PROVIDERS
unset _a _b _c _d _e _f _g _h

# --- State ------------------------------------------------------------------
SHEETS=3 # 0 certs  1 dns  2 setup
SHEET=0
SEL_MEM=(0 0 0)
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
SHEET_FULL=(CERTS DNS SETUP)
SHEET_ABBR=(CERT DNS SET)
SHEET_COUNTED=(1 1 0)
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
CNT=(0 0 0)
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
	local s=$1 v=""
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
parse_x509() { # today-days
	local line next="" subj="" iss="" nb="" na="" alg="" bits="" ca=0 fp="" sans="" self=0
	local from="" until="" days=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		if [[ $next == san ]]; then
			sans=$line
			next=""
			continue
		fi
		case $line in
		*Fingerprint=*) fp=${line#*=} ;;
		*"Issuer:"*) [[ -z $iss ]] && iss=${line#*Issuer:} ;;
		*"Subject:"*) [[ -z $subj ]] && subj=${line#*Subject:} ;;
		*"Not Before"*) nb=${line#*: } ;;
		*"Not After"*) na=${line#*: } ;;
		*"Public Key Algorithm:"*) [[ -z $alg ]] && alg=${line#*: } ;;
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

pv_of_api() { # acme.sh dnsapi (dns_gd) -> PVI (provider index) ; 1 when unknown
	local i
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		[[ ${PV_API[$i]} == "$1" ]] && PVI=$i && return 0
	done
	return 1
}

pv_of_id() { # id or number (1-based) -> PVI ; 1 when unknown
	local i
	if [[ $1 =~ ^[0-9]+$ ]] && (($1 >= 1 && $1 <= ${#PV_ID[@]})); then
		PVI=$(($1 - 1))
		return 0
	fi
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		[[ ${PV_ID[$i]} == "$1" ]] && PVI=$i && return 0
	done
	return 1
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
scan_job() {
	prog_total 3
	local have=1 v t nm f k line inmap st auto cert auth inst doms pref srv hook ecc d base
	local w alt api keyl nxt rk rf rl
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
		printf 'B|%s\n' "${v##* }"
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
		cert="" auth="" inst="" doms="" inmap=0 auto=1 pref="" srv="" hook=""
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			"[[webroot_map]]") inmap=1 ;;
			"["*) inmap=0 ;;
			*" = "*)
				k=${line%% = *}
				v=${line#* = }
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
		printf 'X|certbot|%s||0|%s|%s|%s|%s|%s|%s|%s||%s|%s|%s\n' "$nm" "$MT" "${inst//|/!}" "${cert//|/!}" \
			"$doms" "$st" "$auto" "$srv" "${hook//|/!}" "${cert%/*}/privkey.pem" "$CF"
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

# --- acme.sh account.conf (credentials) ---------------------------------------
# acme.sh keeps DNS API credentials in account.conf: SAVED_<VAR>='value'
# (older providers: <VAR>='value'). Values are read only when the tool runs
# acme.sh or certbot's ini is written; they are never shown or put in argv.
acct_get() { # VAR -> AGV ; 1 when unset or empty
	local line s="" p=""
	AGV=""
	[[ -r $ACCT ]] || return 1
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line#export }
		case $line in
		"SAVED_$1="*) s=${line#*=} ;;
		"$1="*) p=${line#*=} ;;
		esac
	done <"$ACCT"
	AGV=${s:-$p}
	AGV=${AGV#\'}
	AGV=${AGV%\'}
	AGV=${AGV#\"}
	AGV=${AGV%\"}
	[[ -n $AGV ]]
}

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
	local tag line i got=0
	local -a f=()
	LE_ENG=() LE_NAME=() LE_DIRN=() LE_ECC=() LE_METH=() LE_INST=() LE_CERT=()
	LE_DOMS=() LE_ST=() LE_AUTO=() LE_CA=() LE_NEXT=() LE_HOOK=() LE_KEYF=() LE_REC=()
	PV_SAVED=() PV_HASINI=() ACCT_NAMES=" "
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
			;;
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
	CNT=("${#LE_NAME[@]}" "${#PV_ID[@]}" 0)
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
	esac
}

sort_key() { # DAYS LEFT: "expired" comes before 0 days (list_sort)
	((SHEET == 0 && $1 == 2)) && [[ ${LE_ST[$2]} == ok ]] || return 0
	rec_split "${LE_REC[$2]}"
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
	esac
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
		*) PRIM=refresh ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM=details ;;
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
	[[ -n ${LE_NEXT[$i]} ]] && det_field next "${LE_NEXT[$i]}"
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
		dl_keys "R|renew" "E|domains" "I|install" "A|auto" "T|dry run" "X|revoke" "d|delete" "i|new"
	else
		dl_keys "R|renew" "E|domains" "I|install" "X|revoke" "d|delete" "i|new"
	fi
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
	if [[ -n ${PV_TEST[$i]} ]]; then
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
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() { # -> KK, this sheet's footer keys by priority
	case $SHEET in
	0) KK=("i|new" "R|renew" "E|domains" "I|install" "d|delete" "A|auto" "X|revoke" "T|dry run") ;;
	1) KK=("T|test" "d|forget" "i|new cert") ;;
	2) KK=() ;;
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
	*)
		ST_C="  ${GR}●${R}${DI} valid  ${R}${YE}●${R}${DI} ≤ 30 days  ${R}${RE}●${R}${DI} expired${R}"
		ST_P="  ● valid  ● ≤ 30 days  ● expired"
		;;
	esac
}

sheet_counts() { CNP="${COUNT} shown  ·  ${NEXP} expiring"; }

empty_msg() { # -> EMSG
	if ((! LOADED)); then
		EMSG="reading certificates…"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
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
		QA="'${1//\'/\'\\\'\'}'"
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}-${B}3${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              re-read everything"
		""
		"${A}certs${R}          ${B}Enter${R} details ${DI}·${R} ${B}i${R} new ${DI}(wildcards too)${R}"
		"               ${B}R${R} renew ${DI}·${R} ${B}E${R} change domains ${DI}·${R} ${B}I${R} install + reload"
		"               ${B}A${R} auto-renew ${DI}·${R} ${B}T${R} dry run ${DI}·${R} ${B}X${R} revoke ${DI}·${R} ${B}d${R} delete"
		"${A}dns${R}            ${B}Enter${R} set the API key ${DI}·${R} ${B}T${R} test ${DI}·${R} ${B}d${R} forget"
		"${A}setup${R}          ${B}Enter${R} install / upgrade / renewal job on-off"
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
	if [[ -n ${PV_TEST[$i]} ]]; then
		ask a "  Test the key now? [Y/n] "
		[[ $a == [nN]* ]] || pv_test_run "${PV_TEST[$i]}"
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
pv_test_run() { # gd | cf : uses EXP_N/EXP_V
	local kind=$1 hdr body code url j k="" s="" t=""
	if ! command -v curl >/dev/null 2>&1; then
		printf '  %scurl is not installed — cannot test.%s\n' "$YE" "$R"
		return 1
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

pv_test() { # T on the DNS sheet
	sel_gi || return
	action_busy && return
	local i=$GI
	if [[ -z ${PV_TEST[$i]} ]]; then
		toast "T: no key test for ${PV_NAME[$i]} — a real request (i) will tell" "$YE"
		return
	fi
	term_open "Test the key — ${PV_NAME[$i]}"
	if ! cred_collect "$i" keep; then
		term_close "test cancelled" "$RE"
		return
	fi
	if pv_test_run "${PV_TEST[$i]}"; then term_close "test done"; else term_close "test failed" "$RE"; fi
}

# --- New certificate (also E: change the domains of one) ------------------------
dom_ok() { [[ $1 =~ ^(\*\.)?([A-Za-z0-9]([-A-Za-z0-9]*[A-Za-z0-9])?\.)+[A-Za-z0-9][-A-Za-z0-9]*$ ]]; }

le_prov_ready() { # provider-index : its key is saved for the engine in use (or either one)
	[[ $eng != certbot && ${PV_SAVED[$1]} == 2 ]] || [[ $eng != acme && ${PV_HASINI[$1]} == 1 ]]
}

le_new_live() { # form hook: the fields the method and engine use
	local f e=${eng:-${eng_f%.sh}} PVI=-1
	local -a dl=()
	for f in prov api_o w em ksc ksr cn_f dw al pc; do form_off "$f" 1; done
	FORM_NOTES=()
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
	form_off pc 0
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
	[[ $more == y ]] || return 0
	if [[ -n $em && ! $em =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
		form_bad em "\"$em\" is not an e-mail address"
		return 1
	fi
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
	local ei=${1:--} eng="" doms="" d m mdef p pdef="" pch="" w kt="" st a cname="" oecc=0 srv=letsencrypt
	local eng_f=acme.sh prov api_o="" more em ks="" ksc ksr cn_f dw al pc
	local -a dl=() args=()
	[[ $ei != - ]] && oecc=${LE_ECC[$ei]}
	need_engine || return
	action_busy && return
	if [[ $ei != - ]]; then
		eng=${LE_ENG[$ei]}
		cname=${LE_NAME[$ei]}
		doms=${LE_DOMS[$ei]}
		[[ ${LE_ST[$ei]} == ok ]] && rec_split "${LE_REC[$ei]}" && [[ -n $CUR_SANS ]] && doms=$CUR_SANS
		doms=${doms//,/ }
		term_open "Change domains — $cname"
	else
		term_open "New Let's Encrypt certificate"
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
	form_add ksc curve pick 256 "" "256|384"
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
	[[ $st == y ]] && srv=letsencrypt_test
	if [[ $st == y ]]; then st=1; else st=0; fi
	if [[ $more == y ]]; then
		[[ $kt == ec ]] && ks=$ksc
		[[ $kt == rsa ]] && ks=$ksr
		[[ $eng == certbot && $ei == - ]] && cname=$cn_f
		if [[ $m == api && -n $dw ]]; then dw=$((10#$dw)); else dw=""; fi
		[[ $eng == acme && ($m == api || $m == manual) ]] || al=""
	else
		em="" dw="" al="" pc=""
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
		if [[ $kt == ec ]]; then args+=(--keylength "ec-${ks:-256}"); else args+=(--keylength "${ks:-2048}"); fi
	elif ((oecc)); then
		args+=(--keylength ec-256)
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

# --- Certificate actions -------------------------------------------------------
activate() { # Enter / o
	if ! sel_gi; then
		case $SHEET in
		0) le_new ;;
		*) start_scan "refreshed" ;;
		esac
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
		not_here I "install works on the certs sheet"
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
	ask t "  Type ${B}$1${R} to confirm: "
	[[ $t == "$1" ]]
}

le_revoke() { # X
	((SHEET == 0)) || {
		not_here X "revoke works on the certs sheet"
		return
	}
	sel_gi || return
	action_busy && return
	local i=$GI nm=${LE_NAME[$GI]} a del=0
	need_eng_of "$i" || return
	term_open "Revoke — $nm"
	printf '  %sRevoking tells Let'"'"'s Encrypt the certificate must no longer be trusted\n  (e.g. the private key leaked). Browsers then refuse it: a site still\n  using it breaks. This cannot be undone.%s\n\n' "$YE" "$R"
	if ! typed_name "$nm"; then
		printf '  cancelled — nothing revoked.\n'
		term_close "cancelled"
		return
	fi
	ask a "  Also delete its files and renewal settings afterwards? [y/N] "
	[[ $a == [yY]* ]] && del=1
	printf '\n'
	if [[ ${LE_ENG[$i]} == certbot ]]; then
		local -a args=(revoke --cert-name "$nm" --non-interactive)
		if ((del)); then args+=(--delete-after-revoke); else args+=(--no-delete-after-revoke); fi
		if run_shown as_root certbot "${args[@]}"; then term_close "$nm revoked" "$GR"; else term_close "revoke failed" "$RE"; fi
		return
	fi
	ecc_flag "$i"
	if ! run_shown acme_cmd --revoke -d "$nm" ${ECCF[@]+"${ECCF[@]}"}; then
		term_close "revoke failed" "$RE"
		return
	fi
	((del)) && acme_delete_body "$i"
	term_close "$nm revoked" "$GR"
}

acme_delete_body() { # index : stop renewing, then remove the folder (prints)
	local i=$1 a
	ecc_flag "$i"
	run_shown acme_cmd --remove -d "${LE_NAME[$i]}" ${ECCF[@]+"${ECCF[@]}"} || return 1
	if [[ -n ${LE_DIRN[$i]} && -d $ACME_HOME/${LE_DIRN[$i]} ]]; then
		ask a "  Delete the folder $ACME_HOME/${LE_DIRN[$i]} too (key and certificate)? [y/N] "
		[[ $a == [yY]* ]] && run_shown rm -rf -- "$ACME_HOME/${LE_DIRN[$i]}"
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
	if ! confirm_yes "  Delete $nm? [y/N] "; then
		printf '  cancelled — nothing deleted.\n'
		term_close "delete cancelled"
		return
	fi
	printf '\n'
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
	2) sel_gi && setup_run "${SU_ID[$GI]}" ;;
	esac
}

do_remove() { # d
	action_busy && return
	case $SHEET in
	0) le_delete ;;
	1) pv_forget ;;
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
	KEY:R) le_renew ;;
	KEY:E) le_domains ;;
	KEY:I) le_install ;;
	KEY:A) le_auto ;;
	KEY:T) le_dry ;;
	KEY:X) le_revoke ;;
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

cli_verb() { # renew certificate : (act_cli, lib/tui.sh)
	local n=$2 i hits=0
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
	local i warn crit n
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
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i au days until sans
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
		js_row name "${LE_NAME[$i]}" state "${LE_ST[$i]}" days_left# "$days" until "$until" \
			engine "${LE_ENG[$i]/acme/acme.sh}" domains "${LE_DOMS[$i]}" names_in_certificate "$sans" renewal "$au" \
			certificate "${LE_CERT[$i]}"
	done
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

usage() { # header lines 5-20 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 20)) && break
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
