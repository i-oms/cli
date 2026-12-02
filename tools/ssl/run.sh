#!/usr/bin/env bash
# ============================================================================
#  SSL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Certificates on disk, live HTTPS endpoints and Let's Encrypt in one screen.
#  Sheets 01 files (certificate files)   02 hosts (live endpoints)
#         03 certbot (Let's Encrypt)     04 tools (openssl recipes)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  view: certificate · host chain · certbot details · run tool
#         i new: self-signed cert · watch a host · certbot certificate
#         d delete (certs/ only) · unwatch host · certbot delete
#         R re-issue / renew  T certbot dry run  v verify  e export PFX
#         r refresh  / find  ? help  s settings  1-4 sheets
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables of every sheet (also used without a TTY)
#         -h / --help   this text
#  Needs  openssl (OpenSSL or LibreSSL); certbot for sheet 03 (sudo if not root)
#  Files  hosts.conf, paths.conf, certs/ and settings.conf next to this script
#  Env    SSL_TOOL_CERTS (certs dir)  CERTBOT_DIR (default /etc/letsencrypt)
#         Deletes and certbot changes always ask first.
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "SSL Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
HOSTS_FILE="${SCRIPT_DIR}/hosts.conf"
PATHS_FILE="${SCRIPT_DIR}/paths.conf"
CERTS_DIR=${SSL_TOOL_CERTS:-${SCRIPT_DIR}/certs}
LE_DIR=${CERTBOT_DIR:-/etc/letsencrypt}
HOST_TMO=10 # seconds before an endpoint check gives up

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- openssl access ---------------------------------------------------------
# In Git Bash `openssl` is usually the native /mingw64/bin/openssl.exe: it
# cannot read /c/... paths, and MSYS would rewrite "/CN=x" into a path. So
# path conversion is off, input files go in on stdin, and output files are
# written by cd-ing into their directory and naming them bare.
ossl() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' openssl "$@"; }
in_dir() { # dir cmd... : run cmd inside dir (bare output names stay portable)
	local d=$1
	shift
	(cd -- "$d" && "$@")
}
needs_sudo() { ((EUID != 0)) && command -v sudo >/dev/null 2>&1; }
as_root() { if needs_sudo; then sudo "$@"; else "$@"; fi; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 files  1 hosts  2 certbot  3 tools
SHEET=0
SEL_MEM=(0 0 0 0)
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
SUBTITLE="certificates, endpoints, certbot, openssl"
SHEET_FULL=(FILES HOSTS CERTBOT TOOLS)
SHEET_ABBR=(FILE HOST CBOT TOOL)
SHEET_COUNTED=(1 1 1 0)
MARKS=" "
NMARK=0
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="view"

OSSL=pending # pending | ok | missing
OSSL_VER="…"
CERTBOT=0
LOADED=0
HOSTS_PENDING=0
TODAY_UI="" # epoch days, from the scan job (no date fork in the UI process)
JOB="" # scan | hosts | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
NEXP=0
CNT=(0 0 0 0)

# One certificate record = 11 fields joined by "|":
#   cn | issuer cn | from | until | days left | key alg | bits | self | ca | sha256 | sans
FL_PATH=() FL_KEY=() FL_REC=() FL_ALSO=()
HO_HOST=() HO_PORT=() HO_ST=() HO_ERR=() HO_REC=()
CB_NAME=() CB_AUTH=() CB_INST=() CB_CERT=() CB_DOMS=() CB_ST=() CB_REC=()
TL_NAME=("Self-signed certificate" "Private key + CSR" "Inspect a file" "Check a host now" "Export to PFX (PKCS#12)" "DH parameters")
TL_SHORT=(x509 csr inspect check pfx dh)

DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Parsing (job side; forks are fine here) ------------------------------------
civil() { # y m d -> CIV, days since 1970-01-01 (proleptic Gregorian)
	local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy
	((m <= 2)) && y=$((y - 1))
	if ((y >= 0)); then era=$((y / 400)); else era=$(((y - 399) / 400)); fi
	yoe=$((y - era * 400))
	if ((m > 2)); then doy=$(((153 * (m - 3) + 2) / 5 + d - 1)); else doy=$(((153 * (m + 9) + 2) / 5 + d - 1)); fi
	CIV=$((era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468))
}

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
	civil "$yr" "$MN" "$day"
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

first_line() { # file -> FL, its first line without CR
	FL=""
	{ IFS= read -r FL || true; } <"$1" 2>/dev/null
	FL=${FL%$'\r'}
}

today_days() { # -> TODAY (epoch days, UTC)
	local y m d
	read -r y m d <<EOF
$(date -u '+%Y %m %d' 2>/dev/null)
EOF
	TODAY=""
	[[ $y =~ ^[0-9]+$ ]] || return 1
	civil "$y" "$m" "$d"
	TODAY=$CIV
}

work_dir() { # -> WD, a scratch dir for one job (inside the lib's BG_DIR when set)
	if [[ -n ${BG_OUT:-} ]]; then
		WD="$BG_OUT.w"
		mkdir -p -- "$WD" 2>/dev/null && return 0
	fi
	WD=$(mktemp -d "${TMPDIR:-/tmp}/sslm.XXXXXX" 2>/dev/null) || return 1
}

key_for() { # cert path -> KEYF, the private key beside it (or "")
	local d=${1%/*} b=${1##*/}
	b=${b%.*}
	KEYF=""
	if [[ -e $d/$b.key ]]; then
		KEYF="$d/$b.key"
	elif [[ ($b == cert || $b == fullchain) && -e $d/privkey.pem ]]; then
		KEYF="$d/privkey.pem"
	elif [[ -e $d/privkey.pem && -e $d/$b.pem && $b != chain ]]; then
		KEYF="$d/privkey.pem"
	fi
}

cert_dirs() { # -> DIRS, the directories searched for certificate files
	local d line
	DIRS=("$CERTS_DIR")
	for d in "$LE_DIR"/live/*/; do [[ -d $d ]] && DIRS+=("${d%/}"); done
	for d in /etc/nginx/ssl /etc/ssl/localcerts; do
		[[ -d $d ]] && DIRS+=("$d")
		for line in "$d"/*/; do [[ -d $line ]] && DIRS+=("${line%/}"); done
	done
	if [[ -r $PATHS_FILE ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			while [[ $line == " "* || $line == $'\t'* ]]; do line=${line#?}; done
			[[ -z $line || $line == \#* ]] && continue
			[[ $line == "~/"* ]] && line="${HOME:-}/${line#\~/}"
			line=${line%/}
			[[ -d $line ]] || continue
			DIRS+=("$line")
			for d in "$line"/*/; do [[ -d $d ]] && DIRS+=("${d%/}"); done
		done <"$PATHS_FILE"
	fi
}

read_hosts() { # -> HT, "host:port" targets from hosts.conf
	local line h p
	HT=()
	[[ -r $HOSTS_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%%#*}
		line=${line//[[:space:]]/}
		[[ -z $line ]] && continue
		h=${line%%:*}
		p=443
		[[ $line == *:* ]] && p=${line#*:}
		[[ $p =~ ^[0-9]+$ ]] || continue
		HT+=("$h:$p")
	done <"$HOSTS_FILE"
}

# Phase 1 (local, quick). Prints for scan_apply:
#   E|message            openssl missing (files are not parsed then)
#   O|OpenSSL 3.5.7      openssl version     B|1  certbot on PATH
#   F|path|key|<record>  one line per distinct certificate file
#   L|host|port          one line per watched endpoint (checked by host_job)
#   C|name|auth|installer|cert|domains|ok/noread/missing|<record>
scan_job() {
	local have=1 v d f k t nm cert auth inst doms line inmap st
	if ! command -v openssl >/dev/null 2>&1; then
		have=0
		printf 'E|openssl not found on PATH\n'
	else
		v=$(ossl version 2>/dev/null)
		v=${v%$'\r'}
		read -r nm t _ <<EOF
$v
EOF
		printf 'O|%s %s\n' "${nm:-openssl}" "$t"
	fi
	command -v certbot >/dev/null 2>&1 && printf 'B|1\n'
	today_days
	printf 'T|%s\n' "$TODAY"
	local restore=0
	shopt -q nullglob || {
		shopt -s nullglob
		restore=1
	}
	if ((have)); then
		cert_dirs
		local seen=" "
		for d in "${DIRS[@]}"; do
			[[ $seen == *" $d "* ]] && continue
			seen+="$d "
			for f in "$d"/*.pem "$d"/*.crt "$d"/*.cer; do
				[[ -f $f && -r $f ]] || continue
				[[ $d == "$LE_DIR"/live/* && ${f##*/} == chain.pem ]] && continue
				first_line "$f"
				[[ $FL == "-----BEGIN CERTIFICATE-----" ]] || continue
				cert_fields "$f" "$TODAY" || continue
				key_for "$f"
				printf 'F|%s|%s|%s\n' "$f" "$KEYF" "$CF"
			done
		done
	fi
	read_hosts
	for t in ${HT[@]+"${HT[@]}"}; do printf 'L|%s|%s\n' "${t%:*}" "${t##*:}"; done
	for f in "$LE_DIR"/renewal/*.conf; do
		[[ -r $f ]] || continue
		nm=${f##*/}
		nm=${nm%.conf}
		cert="" auth="" inst="" doms="" inmap=0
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
					esac
				fi
				;;
			esac
		done <"$f"
		[[ -z $cert ]] && cert="$LE_DIR/live/$nm/cert.pem"
		st=missing CF=""
		if [[ -r $cert ]]; then
			st=noread
			((have)) && cert_fields "$cert" "$TODAY" && st=ok
		elif [[ -e $cert || -d ${cert%/*} || -d $LE_DIR/live ]]; then
			st=noread
		fi
		printf 'C|%s|%s|%s|%s|%s|%s|%s\n' "$nm" "$auth" "${inst//None/}" "$cert" "$doms" "$st" "$CF"
	done
	((restore)) && shopt -u nullglob
	return 0
}

host_check() { # host port outfile : one H| line, under a watchdog
	local h=$1 p=$2 o=$3 pid w rc line msg=""
	ossl s_client -connect "$h:$p" -servername "$h" </dev/null >"$o.raw" 2>"$o.err" &
	pid=$!
	(
		sleep "$HOST_TMO"
		kill "$pid" 2>/dev/null
	) >/dev/null 2>&1 &
	w=$!
	wait "$pid"
	rc=$?
	kill "$w" 2>/dev/null
	local out=""
	[[ -s $o.raw ]] && out=$(ossl x509 -noout -fingerprint -sha256 -text <"$o.raw" 2>/dev/null)
	if [[ -n $out ]] && parse_x509 "$TODAY" <<EOF
$out
EOF
	then
		printf 'H|%s|%s|ok|%s\n' "$h" "$p" "$CF" >"$o"
		return 0
	fi
	if ((rc > 128)); then
		msg="no answer within ${HOST_TMO}s"
	elif [[ -r $o.err ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			case $line in
			*"Connection refused"* | *BIO_connect*) msg="connection refused" ;;
			*"unexpected eof"*) msg="no TLS on this port" ;;
			*"timed out"* | *"Timed out"*) msg="connection timed out" ;;
			*"not known"* | *"nodename nor servname"* | *"No such host"* | *"getaddrinfo"* | *"BIO_lookup"*) msg="host not found" ;;
			*"wrong version number"* | *"packet length too long"*) msg="no TLS on this port" ;;
			*"alert"*) msg="TLS handshake failed" ;;
			*[Ee]rror* | *errno*)
				if [[ -z $msg ]]; then
					msg=${line#*:error:*:}
					msg=${msg:0:70}
				fi
				;;
			esac
		done <"$o.err"
	fi
	printf 'H|%s|%s|err|%s\n' "$h" "$p" "${msg:-no certificate received}" >"$o"
}

# Phase 2 (network): every endpoint in parallel. Prints H| lines.
host_job() { # today host:port...
	local i=0 j t made=0
	TODAY=$1
	shift
	work_dir || return 0
	[[ $WD == */sslm.* ]] && made=1
	for t in "$@"; do
		host_check "${t%:*}" "${t##*:}" "$WD/h.$i" &
		i=$((i + 1))
	done
	wait
	for ((j = 0; j < i; j++)); do
		[[ -r $WD/h.$j ]] || continue
		IFS= read -r t <"$WD/h.$j"
		printf '%s\n' "$t"
	done
	((made)) && rm -rf -- "$WD"
	return 0
}

# --- Applying job output (fork-free, no lib calls: --list uses it too) ---------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h got=0 i k
	local -a oh=() orec=() ost=() oerr=()
	for ((i = 0; i < ${#HO_HOST[@]}; i++)); do
		oh+=("${HO_HOST[$i]}:${HO_PORT[$i]}")
		orec+=("${HO_REC[$i]}")
		ost+=("${HO_ST[$i]}")
		oerr+=("${HO_ERR[$i]}")
	done
	FL_PATH=() FL_KEY=() FL_REC=() FL_ALSO=()
	HO_HOST=() HO_PORT=() HO_ST=() HO_ERR=() HO_REC=()
	CB_NAME=() CB_AUTH=() CB_INST=() CB_CERT=() CB_DOMS=() CB_ST=() CB_REC=()
	OSSL=ok CERTBOT=0
	while IFS= read -r line; do
		tag=${line%%|*}
		[[ $tag == "$line" ]] && continue
		line=${line#*|}
		case $tag in
		E)
			OSSL=missing OSSL_VER=""
			got=1
			;;
		O)
			OSSL_VER=$line
			got=1
			;;
		B) CERTBOT=1 ;;
		T) TODAY_UI=$line ;;
		F)
			a=${line%%|*}
			line=${line#*|}
			b=${line%%|*}
			line=${line#*|}
			# One row per certificate: the same one under several names
			# (cert.pem / fullchain.pem) is listed once.
			k=-1
			for ((i = 0; i < ${#FL_REC[@]}; i++)); do
				rec_fp "${FL_REC[$i]}"
				g=$FP
				rec_fp "$line"
				if [[ -n $FP && $g == "$FP" ]]; then
					k=$i
					break
				fi
			done
			if ((k >= 0)); then
				FL_ALSO[k]="${FL_ALSO[$k]}${FL_ALSO[$k]:+,}$a"
				[[ -z ${FL_KEY[$k]} ]] && FL_KEY[k]=$b
			else
				FL_PATH+=("$a")
				FL_KEY+=("$b")
				FL_REC+=("$line")
				FL_ALSO+=("")
			fi
			;;
		L)
			a=${line%%|*}
			b=${line#*|}
			HO_HOST+=("$a")
			HO_PORT+=("$b")
			k=-1
			for ((i = 0; i < ${#oh[@]}; i++)); do
				[[ ${oh[$i]} == "$a:$b" ]] && k=$i && break
			done
			if ((k >= 0)); then
				HO_ST+=("${ost[$k]}")
				HO_ERR+=("${oerr[$k]}")
				HO_REC+=("${orec[$k]}")
			else
				HO_ST+=(pending)
				HO_ERR+=("")
				HO_REC+=("")
			fi
			;;
		C)
			IFS='|' read -r a b c d e f h <<EOF
$line
EOF
			# h is only the first record field; the record is whatever follows f.
			g=${line#*|*|*|*|*|*|}
			CB_NAME+=("$a")
			CB_AUTH+=("$b")
			CB_INST+=("$c")
			CB_CERT+=("$d")
			CB_DOMS+=("$e")
			CB_ST+=("$f")
			CB_REC+=("$g")
			;;
		esac
	done
	((got)) || return 1
	recount
	return 0
}

host_apply() { # stdin: host_job output
	local line h p st rest i
	while IFS= read -r line; do
		[[ $line == H\|* ]] || continue
		line=${line#H|}
		h=${line%%|*}
		line=${line#*|}
		p=${line%%|*}
		line=${line#*|}
		st=${line%%|*}
		rest=${line#*|}
		for ((i = 0; i < ${#HO_HOST[@]}; i++)); do
			[[ ${HO_HOST[$i]} == "$h" && ${HO_PORT[$i]} == "$p" ]] || continue
			if [[ $st == ok ]]; then
				HO_ST[i]=ok HO_REC[i]=$rest HO_ERR[i]=""
			else
				HO_ST[i]=err HO_ERR[i]=$rest
			fi
		done
	done
	recount
	return 0
}

rec_fp() { # record -> FP, its fingerprint field
	local s=$1
	s=${s#*|*|*|*|*|*|*|*|*|}
	FP=${s%%|*}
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

recount() { # -> CNT per sheet, NEXP (known certificates with ≤ 30 days left)
	local i
	NEXP=0
	for ((i = 0; i < ${#FL_REC[@]}; i++)); do
		rec_split "${FL_REC[$i]}"
		[[ -n $CUR_DAYS ]] && ((CUR_DAYS <= 30)) && NEXP=$((NEXP + 1))
	done
	for ((i = 0; i < ${#HO_REC[@]}; i++)); do
		[[ ${HO_ST[$i]} == ok ]] || continue
		rec_split "${HO_REC[$i]}"
		[[ -n $CUR_DAYS ]] && ((CUR_DAYS <= 30)) && NEXP=$((NEXP + 1))
	done
	for ((i = 0; i < ${#CB_REC[@]}; i++)); do
		[[ ${CB_ST[$i]} == ok ]] || continue
		rec_split "${CB_REC[$i]}"
		[[ -n $CUR_DAYS ]] && ((CUR_DAYS <= 30)) && NEXP=$((NEXP + 1))
	done
	CNT=("${#FL_PATH[@]}" "${#HO_HOST[@]}" "${#CB_NAME[@]}" "${#TL_NAME[@]}")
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

# --- Job control (main loop side) -----------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading certificates…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job && return 0
	JOB="" # no temp dir for a job: read in the foreground instead
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	build_list
}

start_hosts() {
	local i
	local -a t=()
	((${#HO_HOST[@]} > 0)) && [[ $OSSL == ok ]] || return 0
	for ((i = 0; i < ${#HO_HOST[@]}; i++)); do t+=("${HO_HOST[$i]}:${HO_PORT[$i]}"); done
	HOSTS_PENDING=1
	BUSY_MSG="checking ${#t[@]} endpoint(s)…"
	JOB=hosts
	bg_start host_job "$TODAY_UI" "${t[@]}" || {
		JOB=""
		HOSTS_PENDING=0
	}
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	case $j in
	scan)
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			LOADED=1
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
			start_hosts
		else
			LOADED=1
			build_list
			toast "could not read certificates — press r to retry" "$RE"
		fi
		;;
	hosts)
		((rc == 0)) && host_apply <"$BG_OUT"
		HOSTS_PENDING=0
		build_list
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
issuer_short() { # -> AUXV for a record already split into CUR_*
	if ((CUR_CA)) && ((CUR_SELF)); then
		AUXV=root
	elif ((CUR_SELF)); then
		AUXV=self
	elif ((CUR_CA)); then
		AUXV=CA
	else
		AUXV=$CUR_ISS
	fi
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nm st code nocase=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		for ((i = 0; i < ${#FL_PATH[@]}; i++)); do
			rec_split "${FL_REC[$i]}"
			days_txt "$CUR_DAYS"
			issuer_short
			nm=${CUR_CN:-${FL_PATH[$i]##*/}}
			add_row "$i" "$nm" "$DT" "$DCODE" "$AUXV" \
				"$nm ${FL_PATH[$i]} ${CUR_SANS} ${CUR_ISS} $DT"
		done
		;;
	1)
		for ((i = 0; i < ${#HO_HOST[@]}; i++)); do
			case ${HO_ST[$i]} in
			ok)
				rec_split "${HO_REC[$i]}"
				days_txt "$CUR_DAYS"
				st=$DT code=$DCODE
				;;
			err) st=error code=r ;;
			*) st="…" code=d ;;
			esac
			# A re-check keeps the last answer on screen; only new rows wait.
			add_row "$i" "${HO_HOST[$i]}" "$st" "$code" "${HO_PORT[$i]}" \
				"${HO_HOST[$i]}:${HO_PORT[$i]} $st"
		done
		;;
	2)
		for ((i = 0; i < ${#CB_NAME[@]}; i++)); do
			case ${CB_ST[$i]} in
			ok)
				rec_split "${CB_REC[$i]}"
				days_txt "$CUR_DAYS"
				st=$DT code=$DCODE
				;;
			noread) st="root only" code=d ;;
			*) st=missing code=r ;;
			esac
			add_row "$i" "${CB_NAME[$i]}" "$st" "$code" "${CB_AUTH[$i]:--}" \
				"${CB_NAME[$i]} ${CB_DOMS[$i]} ${CB_AUTH[$i]} $st"
		done
		;;
	3)
		for ((i = 0; i < ${#TL_NAME[@]}; i++)); do
			if [[ $OSSL == ok ]]; then st=ready code=g; else st="no openssl" code=d; fi
			add_row "$i" "${TL_NAME[$i]}" "$st" "$code" "" "${TL_NAME[$i]} ${TL_SHORT[$i]}"
		done
		;;
	esac
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

in_certs() { [[ $1 == "$CERTS_DIR"/* ]]; } # path : 0 when this tool made it

# --- Rendering hooks (fork-free) ---------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	if [[ $OSSL == missing && $SHEET != 2 ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		case $SHEET in
		0) PRIM="new cert" ;;
		1) PRIM="add host" ;;
		2) PRIM="new cert" ;;
		*) PRIM=refresh ;;
		esac
		return
	fi
	case $SHEET in
	0) PRIM=view ;;
	1) PRIM="view chain" ;;
	2) PRIM=details ;;
	3) PRIM=run ;;
	esac
}

det_cert() { # name : the shared certificate fields from CUR_*
	local kind
	det_head "$1"
	det_list names "$CUR_SANS" ","
	det_field issuer "${CUR_ISS:--}"
	det_field from "${CUR_FROM:--}"
	det_field until "${CUR_UNTIL:--}"
	days_txt "$CUR_DAYS"
	det_state "$DCODE" "$DLONG"
	det_field key "${CUR_ALG:-?}${CUR_BITS:+ $CUR_BITS bit}"
	if ((CUR_CA && CUR_SELF)); then
		kind="root CA (self-signed)"
	elif ((CUR_SELF)); then
		kind="self-signed"
	elif ((CUR_CA)); then
		kind="CA certificate"
	else
		kind="issued by a CA"
	fi
	det_field type "$kind"
	if ((${#CUR_FP} > 23)); then det_field sha256 "${CUR_FP:0:23}…"; else det_field sha256 "${CUR_FP:--}"; fi
}

det_missing() {
	if [[ $OSSL == pending ]]; then
		det_head "SSL"
		DL+=("${TX}Reading certificates…${R}")
		return
	fi
	det_head "openssl not found"
	dl_wrap "$TX" "This tool reads and creates certificates with openssl. Install OpenSSL (or use the LibreSSL that ships with macOS), open a new terminal, then press r."
	DL+=("")
	DL+=("${DI}Git Bash includes openssl; on Linux: apt/dnf install openssl${R}")
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no certificate files found${R}")
		DL+=("")
		dl_wrap "$TX" "Searched certs/ next to this tool, /etc/letsencrypt/live, /etc/nginx/ssl, /etc/ssl/localcerts and the folders in paths.conf."
		DL+=("")
		dl_keys "i|create a self-signed one"
		;;
	1)
		DL+=("${DI}no hosts watched${R}")
		DL+=("")
		dl_wrap "$TX" "Add a host (example.com or example.com:8443) and its certificate expiry is checked on every refresh."
		DL+=("")
		dl_keys "i|add a host"
		;;
	2)
		if ((!CERTBOT)); then
			DL+=("${DI}certbot not found${R}")
			DL+=("")
			dl_wrap "$TX" "Let's Encrypt certificates are issued and renewed by certbot (Linux and macOS). Install it from certbot.eff.org, then press r."
		else
			DL+=("${DI}no certbot certificates${R}")
			DL+=("")
			dl_wrap "$TX" "Nothing in ${LE_DIR}/renewal yet."
			DL+=("")
			dl_keys "i|request a certificate"
		fi
		;;
	esac
}

det_file() {
	local i=$1
	rec_split "${FL_REC[$i]}"
	det_cert "${CUR_CN:-${FL_PATH[$i]##*/}}"
	det_field path "${FL_PATH[$i]}"
	[[ -n ${FL_ALSO[$i]} ]] && det_list "also at" "${FL_ALSO[$i]}" ","
	det_field "key file" "${FL_KEY[$i]:-none found}"
	cta_mark
	days_txt "$CUR_DAYS"
	dl_cta "$DCODE" "$DT" "view the certificate"
	if in_certs "${FL_PATH[$i]}"; then
		dl_keys "v|verify" "R|re-issue" "e|export PFX" "d|delete" "i|new"
	else
		dl_keys "v|verify" "e|export PFX" "i|new self-signed"
	fi
}

det_host() {
	local i=$1 hp="${HO_HOST[$i]}:${HO_PORT[$i]}"
	case ${HO_ST[$i]} in
	ok)
		rec_split "${HO_REC[$i]}"
		det_cert "$hp"
		det_field subject "${CUR_CN:--}"
		cta_mark
		days_txt "$CUR_DAYS"
		dl_cta "$DCODE" "$DT" "view the chain"
		;;
	err)
		det_head "$hp"
		det_state r "error"
		dl_wrap "$TX" "${HO_ERR[$i]}"
		cta_mark
		dl_cta r error "try the handshake"
		;;
	*)
		det_head "$hp"
		DL+=("${TX}checking…${R}")
		cta_mark
		dl_cta d pending "view the chain"
		;;
	esac
	dl_keys "i|add host" "d|unwatch" "r|re-check"
}

det_certbot() {
	local i=$1
	if [[ ${CB_ST[$i]} == ok ]]; then
		rec_split "${CB_REC[$i]}"
		det_cert "${CB_NAME[$i]}"
	else
		det_head "${CB_NAME[$i]}"
		det_list domains "${CB_DOMS[$i]}" ","
		if [[ ${CB_ST[$i]} == noread ]]; then
			det_state d "certificate readable by root only"
		else
			det_state r "certificate file missing"
		fi
	fi
	det_field method "${CB_AUTH[$i]:--}${CB_INST[$i]:+ · installs into ${CB_INST[$i]}}"
	det_field cert "${CB_CERT[$i]}"
	cta_mark
	if ((!CERTBOT)); then
		DL+=("${YE}certbot not found${R}${DI} — install it first${R}")
		return
	fi
	dl_cta g certbot "details"
	dl_keys "R|renew" "T|dry run" "d|delete" "i|new"
}

det_tool() {
	local i=$1
	det_head "${TL_NAME[$i]}"
	case $i in
	0) dl_wrap "$TX" "A key and a certificate signed by itself, for local HTTPS and testing. Asks for the name, other names (SANs), validity and key type. The openssl config is kept beside it, so R can re-issue it later." ;;
	1) dl_wrap "$TX" "A private key and a certificate signing request (CSR) to send to a certificate authority. Same questions as the self-signed one." ;;
	2) dl_wrap "$TX" "Show any PEM file in full: certificate, CSR or private key (only its public part)." ;;
	3) dl_wrap "$TX" "Connect to host[:port] once and show who issued its certificate and when it expires; then optionally watch it." ;;
	4) dl_wrap "$TX" "Bundle a certificate and its key into a password-protected .pfx for Windows, IIS or Java. Uses the selected file on sheet 01 when started there (e)." ;;
	5) dl_wrap "$TX" "Diffie-Hellman parameters (dhparam.pem) for older nginx ssl_dhparam setups. Takes a minute or more." ;;
	esac
	DL+=("")
	det_field output "$CERTS_DIR"
	det_field openssl "${OSSL_VER:-not found}"
	cta_mark
	if [[ $OSSL == ok ]]; then dl_cta g ready "start"; else dl_cta d "no openssl" "start"; fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $OSSL != ok && $SHEET != 2 ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_file "$GI" ;;
	1) det_host "$GI" ;;
	2) det_certbot "$GI" ;;
	3) det_tool "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() { # -> KK, this sheet's footer keys by priority
	case $SHEET in
	0) KK=("i|new" "v|verify" "d|delete" "R|re-issue" "e|pfx") ;;
	1) KK=("i|add" "d|unwatch") ;;
	2) KK=("i|new" "R|renew" "T|dry run" "d|delete") ;;
	3) KK=() ;;
	esac
}

sheet_legend() { # -> ST_C / ST_P
	case $SHEET in
	3)
		ST_C="  ${GR}●${R}${DI} ready  ${R}${DI}○ needs openssl${R}"
		ST_P="  ● ready  ○ needs openssl"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} valid  ${R}${YE}●${R}${DI} ≤ 30 days  ${R}${RE}●${R}${DI} expired${R}"
		ST_P="  ● valid  ● ≤ 30 days  ● expired"
		;;
	esac
}

sheet_counts() { CNP="${COUNT} shown  ·  ${NEXP} expiring"; }

empty_msg() { # -> EMSG
	if [[ $OSSL == pending ]]; then
		EMSG="reading certificates…"
	elif [[ $OSSL == missing && $SHEET != 2 ]]; then
		EMSG="openssl not found on PATH"
	elif [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	else
		case $SHEET in
		0) EMSG="no certificate files — i creates one" ;;
		1) EMSG="no hosts watched — i adds one" ;;
		2) if ((CERTBOT)); then EMSG="no certbot certificates"; else EMSG="certbot not found"; fi ;;
		*) EMSG="nothing here" ;;
		esac
	fi
}

header_right2() { # cols -> H2 / H2P
	local cb="certbot"
	((CERTBOT)) || cb="no certbot"
	case $OSSL in
	ok)
		H2P="${OSSL_VER}  ·  ${cb}"
		H2="${DI}${H2P}${R}"
		;;
	pending)
		H2P="openssl …"
		H2="${DI}${H2P}${R}"
		;;
	*)
		H2P="openssl not found"
		H2="${RE}${H2P}${R}"
		;;
	esac
	if ((${#SUBTITLE} + 5 + ${#H2P} > $1)) && [[ $OSSL == ok ]]; then
		H2P=$OSSL_VER
		H2="${DI}${H2P}${R}"
	fi
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, the command as the user would type it
	local pre=""
	while (($#)); do
		case $1 in
		in_dir)
			pre+="cd \"$2\" && "
			shift 2
			;;
		as_root)
			needs_sudo && pre+="sudo "
			shift
			;;
		*) break ;;
		esac
	done
	case $1 in
	ossl) SHOWN="${pre}openssl ${*:2}" ;;
	verify_cert) SHOWN="${pre}openssl verify < \"$2\"" ;;
	*) SHOWN="${pre}$*" ;;
	esac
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}-${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              re-read files, re-check hosts"
		""
		"${A}files${R}          ${B}Enter${R} view ${DI}·${R} ${B}v${R} verify key + chain"
		"               ${B}i${R} new self-signed ${DI}·${R} ${B}e${R} export PFX"
		"               ${B}R${R} re-issue ${DI}·${R} ${B}d${R} delete ${DI}(certs/ only)${R}"
		"${A}hosts${R}          ${B}Enter${R} view chain ${DI}·${R} ${B}i${R} add ${DI}·${R} ${B}d${R} unwatch"
		"${A}certbot${R}        ${B}Enter${R} details ${DI}·${R} ${B}i${R} new ${DI}·${R} ${B}R${R} renew"
		"               ${B}T${R} dry run ${DI}·${R} ${B}d${R} delete"
		"${A}tools${R}          ${B}Enter${R} run the recipe"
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

# --- Actions ----------------------------------------------------------------
need_ossl() { # 0 when openssl is usable, else a toast
	[[ $OSSL == ok ]] && return 0
	if [[ $OSSL == pending ]]; then
		toast "still reading certificates…" "$YE"
	else
		toast "openssl not found — install OpenSSL first" "$RE"
	fi
	return 1
}

need_certbot() {
	((CERTBOT)) && return 0
	toast "certbot not found — see certbot.eff.org" "$RE"
	return 1
}

cert_text() { ossl x509 -noout -text -fingerprint -sha256 <"$1"; }
verify_cert() { ossl verify <"$1"; }
host_chain() { ossl s_client -connect "$1:$2" -servername "$1" -showcerts </dev/null; }

ask_secret() { # var prompt : a line read without echo
	local _ans
	printf '%s' "$2"
	IFS= read -rs _ans || _ans=""
	printf '\n'
	printf -v "$1" '%s' "$_ans"
}

expand_path() { # path -> EP, with a leading ~ expanded
	EP=$1
	[[ $EP == "~/"* ]] && EP="${HOME:-}/${EP#\~/}"
	[[ $EP == "~" ]] && EP=${HOME:-}
}

view_pem() { # file : the right openssl view for its PEM type
	first_line "$1"
	case $FL in
	*"BEGIN CERTIFICATE REQUEST"* | *"BEGIN NEW CERTIFICATE REQUEST"*) page in_stdin "$1" ossl req -noout -text ;;
	*"BEGIN CERTIFICATE"*) page cert_text "$1" ;;
	*"PRIVATE KEY"*)
		printf '  %sShowing the public part only.%s\n\n' "$DI" "$R"
		in_stdin "$1" ossl pkey -pubout
		;;
	*)
		printf '  %s✖ not a PEM certificate, CSR or key (first line: %s)%s\n' "$RE" "${FL:0:40}" "$R"
		return 1
		;;
	esac
}

in_stdin() { # file cmd... : run cmd with file on stdin
	local f=$1
	shift
	"$@" <"$f"
}

activate() { # Enter / o
	if [[ $OSSL == missing && $SHEET != 2 ]]; then
		start_scan "refreshed"
		return
	fi
	[[ $SHEET == 2 ]] || need_ossl || return
	if ! sel_gi; then
		case $SHEET in
		0) make_cert x509 ;;
		1) host_add ;;
		2) cb_new ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	action_busy && return
	case $SHEET in
	0)
		term_open "Certificate — ${FL_PATH[$GI]}"
		page cert_text "${FL_PATH[$GI]}"
		term_close
		;;
	1)
		term_open "Chain — ${HO_HOST[$GI]}:${HO_PORT[$GI]}"
		printf '  %s$ openssl s_client -connect %s:%s -servername %s -showcerts%s\n' \
			"$DI" "${HO_HOST[$GI]}" "${HO_PORT[$GI]}" "${HO_HOST[$GI]}" "$R"
		printf '  %s(Ctrl-C stops a host that does not answer)%s\n\n' "$DI" "$R"
		page host_chain "${HO_HOST[$GI]}" "${HO_PORT[$GI]}"
		term_close
		;;
	2)
		need_certbot || return
		term_open "certbot — ${CB_NAME[$GI]}"
		run_shown as_root certbot certificates --cert-name "${CB_NAME[$GI]}"
		term_close
		;;
	3) run_tool "$GI" ;;
	esac
}

run_tool() { # tools row
	case $1 in
	0) make_cert x509 ;;
	1) make_cert csr ;;
	2) tool_inspect ;;
	3) tool_check ;;
	4) do_pfx tool ;;
	5) tool_dh ;;
	esac
}

# A key plus a self-signed certificate (x509) or a CSR (csr) in CERTS_DIR.
# The answers go into <name>.cnf (prompt = no), so no -subj argument ever
# passes through MSYS path conversion, and R can re-issue from it later.
make_cert() { # x509 | csr
	need_ossl || return
	action_busy && return
	local mode=$1 cn name sans days kt def s re_n='^[-A-Za-z0-9._]+$' re_cn='^[-A-Za-z0-9*._ ]+$'
	local re_s='^[-A-Za-z0-9*.:_]+$' re_ip='^[0-9.]+$' san="" seen=" "
	if [[ $mode == x509 ]]; then term_open "New self-signed certificate"; else term_open "New private key + CSR"; fi
	printf '  %sFiles are written to %s%s\n\n' "$DI" "$CERTS_DIR" "$R"
	ask cn "  common name (CN, e.g. localhost)  "
	if [[ -z $cn ]]; then
		printf '\n  cancelled — no name given.\n'
		term_close "cancelled"
		return
	fi
	if [[ ! $cn =~ $re_cn ]]; then
		printf '\n  %s✖ use letters, digits, * . - _ and spaces only.%s\n' "$RE" "$R"
		term_close "cancelled — invalid name" "$RE"
		return
	fi
	def=${cn//\*/wildcard}
	def=${def// /_}
	ask name "  file name (no extension)           " "$def"
	if [[ ! $name =~ $re_n ]]; then
		printf '\n  %s✖ a file name uses letters, digits, . - _ only.%s\n' "$RE" "$R"
		term_close "cancelled — invalid file name" "$RE"
		return
	fi
	ask sans "  more names (SANs, space-separated)  "
	days=365
	[[ $mode == x509 ]] && ask days "  valid for (days)                   " 365
	if [[ ! $days =~ ^[0-9]+$ ]] || ((days < 1 || days > 36500)); then
		printf '\n  %s✖ days must be a number from 1 to 36500.%s\n' "$RE" "$R"
		term_close "cancelled — invalid days" "$RE"
		return
	fi
	ask kt "  key type (rsa / ec)                " rsa
	case $kt in rsa | RSA) kt=rsa ;; ec | EC) kt=ec ;; *)
		printf '\n  %s✖ key type is rsa or ec.%s\n' "$RE" "$R"
		term_close "cancelled — invalid key type" "$RE"
		return
		;;
	esac
	# read -a splits without globbing, so "*.example.com" stays a name.
	local -a parts=()
	read -ra parts <<EOF
${cn// /_} ${sans//,/ }
EOF
	for s in ${parts[@]+"${parts[@]}"}; do
		[[ $s =~ $re_s ]] || continue
		[[ $seen == *" $s "* ]] && continue
		seen+="$s "
		if [[ $s =~ $re_ip || $s == *:* ]]; then san+="${san:+,}IP:$s"; else san+="${san:+,}DNS:$s"; fi
	done
	local out=crt
	[[ $mode == csr ]] && out=csr
	if [[ -e $CERTS_DIR/$name.key || -e $CERTS_DIR/$name.$out ]]; then
		printf '\n  %s%s.key or %s.%s already exists.%s\n' "$YE" "$name" "$name" "$out" "$R"
		if ! confirm_yes "  Replace them? [y/N] "; then
			printf '  cancelled — nothing written.\n'
			term_close "cancelled"
			return
		fi
	fi
	mkdir -p -- "$CERTS_DIR" || {
		term_close "cannot create $CERTS_DIR" "$RE"
		return
	}
	local ku="digitalSignature, keyEncipherment"
	[[ $kt == ec ]] && ku="digitalSignature"
	{
		printf '[req]\nprompt = no\ndistinguished_name = dn\nx509_extensions = v3\nreq_extensions = v3\n\n'
		printf '[dn]\nCN = %s\n\n[v3]\n' "$cn"
		[[ -n $san ]] && printf 'subjectAltName = %s\n' "$san"
		printf 'basicConstraints = critical, CA:FALSE\nkeyUsage = critical, %s\nextendedKeyUsage = serverAuth\n' "$ku"
	} >"$CERTS_DIR/$name.cnf" || {
		term_close "cannot write $name.cnf" "$RE"
		return
	}
	printf '\n'
	if [[ $kt == rsa ]]; then
		run_shown in_dir "$CERTS_DIR" ossl genrsa -out "$name.key" 2048
	else
		run_shown in_dir "$CERTS_DIR" ossl ecparam -name prime256v1 -genkey -noout -out "$name.key"
	fi
	if ((RC != 0)); then
		term_close "key generation failed" "$RE"
		return
	fi
	chmod 600 "$CERTS_DIR/$name.key" 2>/dev/null
	if [[ $mode == x509 ]]; then
		run_shown in_dir "$CERTS_DIR" ossl req -new -x509 -sha256 -key "$name.key" -config "$name.cnf" -days "$days" -out "$name.crt"
	else
		run_shown in_dir "$CERTS_DIR" ossl req -new -sha256 -key "$name.key" -config "$name.cnf" -out "$name.csr"
	fi
	if ((RC == 0)); then
		term_close "created $name.$out and $name.key" "$GR"
	else
		term_close "openssl req failed (code $RC)" "$RE"
	fi
}

reissue() { # R on a file this tool made: same key and config, new dates
	need_ossl || return
	sel_gi || return
	action_busy && return
	local p=${FL_PATH[$GI]} d b days
	if ! in_certs "$p"; then
		toast "R: only certificates in certs/ can be re-issued here" "$YE"
		return
	fi
	d=${p%/*}
	b=${p##*/}
	b=${b%.*}
	if [[ ! -r $d/$b.cnf || ! -r $d/$b.key ]]; then
		toast "R: $b.cnf or $b.key is missing — create a new one with i" "$YE"
		return
	fi
	term_open "Re-issue — ${p##*/}"
	printf '  Signs a new certificate with the same key, names and settings.\n\n'
	ask days "  valid for (days) " 365
	if [[ ! $days =~ ^[0-9]+$ ]] || ((days < 1 || days > 36500)); then
		printf '\n  %s✖ days must be a number from 1 to 36500.%s\n' "$RE" "$R"
		term_close "cancelled — invalid days" "$RE"
		return
	fi
	if confirm_yes "  Replace ${p##*/}? [y/N] "; then
		printf '\n'
		if run_shown in_dir "$d" ossl req -new -x509 -sha256 -key "$b.key" -config "$b.cnf" -days "$days" -out "${p##*/}"; then
			term_close "${p##*/} re-issued for $days days" "$GR"
		else
			term_close "re-issue failed" "$RE"
		fi
	else
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
	fi
}

do_verify() { # v : key pair match and chain of the selected file
	((SHEET == 0)) || {
		not_here v "verify works on certificate files"
		return
	}
	need_ossl || return
	sel_gi || return
	action_busy && return
	local p=${FL_PATH[$GI]} k=${FL_KEY[$GI]} a b
	term_open "Verify — $p"
	if [[ -z $k ]]; then
		printf '  key   : no key file found beside it\n'
	elif [[ ! -r $k ]]; then
		printf '  key   : %s is not readable (try as root)\n' "$k"
	else
		a=$(ossl x509 -noout -pubkey <"$p" 2>/dev/null)
		b=$(ossl pkey -pubout <"$k" 2>/dev/null)
		if [[ -n $a && $a == "$b" ]]; then
			printf '  %s✔ key   : %s matches%s\n' "$GR" "${k##*/}" "$R"
		else
			printf '  %s✖ key   : %s does NOT match this certificate%s\n' "$RE" "${k##*/}" "$R"
		fi
	fi
	printf '\n  Chain against the system trust store:\n\n'
	run_shown verify_cert "$p"
	rec_split "${FL_REC[$GI]}"
	((CUR_SELF)) && printf '  %s(self-signed: "unable to get local issuer" / "self-signed" is expected)%s\n' "$DI" "$R"
	term_close
}

do_pfx() { # [tool] : export cert + key as PKCS#12
	need_ossl || return
	action_busy && return
	local c="" k="" n pw pw2
	if [[ ${1:-} != tool ]]; then
		((SHEET == 0)) || {
			not_here e "export works on certificate files (or tools → PFX)"
			return
		}
		sel_gi || return
		c=${FL_PATH[$GI]}
		k=${FL_KEY[$GI]}
	fi
	term_open "Export to PFX (PKCS#12)"
	if [[ -z $c ]]; then
		ask c "  certificate file "
		expand_path "$c"
		c=$EP
	fi
	if [[ -z $k ]]; then
		ask k "  private key file "
		expand_path "$k"
		k=$EP
	fi
	if [[ ! -r $c || ! -r $k ]]; then
		printf '\n  %s✖ need a readable certificate and key (%s, %s).%s\n' "$RE" "${c:-?}" "${k:-?}" "$R"
		term_close "export cancelled" "$RE"
		return
	fi
	n=${c##*/}
	n=${n%.*}
	ask n "  output name      " "$n"
	[[ $n =~ ^[-A-Za-z0-9._]+$ ]] || {
		printf '\n  %s✖ a file name uses letters, digits, . - _ only.%s\n' "$RE" "$R"
		term_close "export cancelled" "$RE"
		return
	}
	ask_secret pw "  export password  "
	ask_secret pw2 "  again            "
	if [[ $pw != "$pw2" ]]; then
		printf '\n  %s✖ the passwords differ — nothing written.%s\n' "$RE" "$R"
		term_close "export cancelled" "$RE"
		return
	fi
	mkdir -p -- "$CERTS_DIR"
	# pkcs12 reads its input twice (key, then certificates), so stdin will
	# not do: cert + key go into a private scratch file under a bare name.
	local tmp=".pfx-in.$$.pem" ok=1
	(umask 077 && { cat -- "$c" && printf '\n' && cat -- "$k"; } >"$CERTS_DIR/$tmp") || ok=0
	printf '\n  %s$ openssl pkcs12 -export -in <cert+key> -out %s.pfx -passout env:PFX_PASS%s\n\n' "$DI" "$n" "$R"
	((ok)) && (cd -- "$CERTS_DIR" && export PFX_PASS="$pw" && ossl pkcs12 -export -in "$tmp" -out "$n.pfx" -passout env:PFX_PASS) || ok=0
	rm -f -- "$CERTS_DIR/$tmp"
	if ((ok)); then
		printf '  %s✔ %s/%s.pfx%s\n' "$GR" "$CERTS_DIR" "$n" "$R"
		term_close "exported $n.pfx" "$GR"
	else
		printf '  %s✖ export failed%s\n' "$RE" "$R"
		term_close "export failed" "$RE"
	fi
}

tool_inspect() {
	need_ossl || return
	local f
	term_open "Inspect a file"
	ask f "  file (PEM certificate, CSR or key) "
	expand_path "$f"
	f=$EP
	if [[ -z $f || ! -r $f ]]; then
		printf '\n  %s✖ not a readable file.%s\n' "$RE" "$R"
		term_close "inspect cancelled" "$RE"
		return
	fi
	printf '\n'
	view_pem "$f"
	term_close
}

tool_check() {
	need_ossl || return
	local t h p
	term_open "Check a host"
	ask t "  host[:port] "
	t=${t//[[:space:]]/}
	h=${t%%:*}
	p=443
	[[ $t == *:* ]] && p=${t#*:}
	if [[ -z $h || ! $p =~ ^[0-9]+$ ]]; then
		printf '\n  cancelled.\n'
		term_close "check cancelled"
		return
	fi
	printf '\n  %s$ openssl s_client -connect %s:%s -servername %s | openssl x509 -noout -subject -issuer -dates%s\n' "$DI" "$h" "$p" "$h" "$R"
	printf '  %s(Ctrl-C stops a host that does not answer)%s\n\n' "$DI" "$R"
	host_chain "$h" "$p" 2>/dev/null | ossl x509 -noout -subject -issuer -dates
	printf '\n'
	read_hosts
	case " ${HT[*]-} " in *" $h:$p "*) ;; *)
		if confirm_yes "  Watch $h:$p on the hosts sheet? [y/N] "; then
			t="$h:$p"
			[[ $p == 443 ]] && t=$h
			printf '%s\n' "$t" >>"$HOSTS_FILE" &&
				printf '  %s✔ added to hosts.conf%s\n' "$GR" "$R"
		fi
		;;
	esac
	term_close
}

tool_dh() {
	need_ossl || return
	local bits
	term_open "DH parameters"
	ask bits "  bits (2048 or 4096) " 2048
	case $bits in 2048 | 3072 | 4096) ;; *)
		printf '\n  cancelled — use 2048, 3072 or 4096.\n'
		term_close "cancelled"
		return
		;;
	esac
	if [[ -e $CERTS_DIR/dhparam.pem ]] && ! confirm_yes "  Replace dhparam.pem? [y/N] "; then
		printf '  cancelled — nothing written.\n'
		term_close "cancelled"
		return
	fi
	mkdir -p -- "$CERTS_DIR"
	printf '\n'
	if run_shown in_dir "$CERTS_DIR" ossl dhparam -out dhparam.pem "$bits"; then
		term_close "dhparam.pem written" "$GR"
	else
		term_close "dhparam failed" "$RE"
	fi
}

host_add() {
	local t h p re='^[A-Za-z0-9.-]+$'
	term_open "Watch a host"
	printf '  %sIts certificate expiry is checked on every refresh.%s\n\n' "$DI" "$R"
	ask t "  host[:port] (e.g. example.com or example.com:8443) "
	t=${t//[[:space:]]/}
	t=${t#https://}
	t=${t%%/*}
	h=${t%%:*}
	p=443
	[[ $t == *:* ]] && p=${t#*:}
	if [[ -z $h || ! $h =~ $re || ! $p =~ ^[0-9]+$ ]]; then
		printf '\n  cancelled — not a host name.\n'
		term_close "add cancelled"
		return
	fi
	read_hosts
	case " ${HT[*]-} " in *" $h:$p "*)
		term_close "$h:$p is already watched" "$YE"
		return
		;;
	esac
	if [[ $p == 443 ]]; then t=$h; else t="$h:$p"; fi
	if printf '%s\n' "$t" >>"$HOSTS_FILE"; then
		term_close "watching $t" "$GR"
	else
		term_close "cannot write hosts.conf" "$RE"
	fi
}

host_remove() {
	sel_gi || return
	local h=${HO_HOST[$GI]} p=${HO_PORT[$GI]} line x xh xp tmp="$HOSTS_FILE.tmp"
	term_open "Unwatch — $h:$p"
	if ! confirm_yes "  Stop watching $h:$p? [y/N] "; then
		printf '  cancelled.\n'
		term_close "cancelled"
		return
	fi
	: >"$tmp" || {
		term_close "cannot write hosts.conf" "$RE"
		return
	}
	while IFS= read -r line || [[ -n $line ]]; do
		x=${line%$'\r'}
		x=${x%%#*}
		x=${x//[[:space:]]/}
		xh=${x%%:*}
		xp=443
		[[ $x == *:* ]] && xp=${x#*:}
		[[ -n $x && $xh == "$h" && $xp == "$p" ]] && continue
		printf '%s\n' "${line%$'\r'}" >>"$tmp"
	done <"$HOSTS_FILE"
	mv -f -- "$tmp" "$HOSTS_FILE"
	term_close "stopped watching $h:$p" "$GR"
}

file_remove() { # d on sheet 01: only files this tool created
	sel_gi || return
	local p=${FL_PATH[$GI]} d b e f
	local -a gone=()
	if ! in_certs "$p"; then
		toast "d: only files in certs/ are deleted here — ${p%/*} is not this tool's" "$YE"
		return
	fi
	d=${p%/*}
	b=${p##*/}
	b=${b%.*}
	for e in crt pem cer key csr cnf pfx; do
		[[ -e $d/$b.$e ]] && gone+=("$d/$b.$e")
	done
	term_open "Delete — $b"
	for f in "${gone[@]}"; do printf '    %s\n' "$f"; done
	printf '\n  %sThe private key is deleted for good.%s\n\n' "$YE" "$R"
	if confirm_yes "  Delete these ${#gone[@]} file(s)? [y/N] "; then
		printf '\n'
		if run_shown rm -f -- "${gone[@]}"; then term_close "$b deleted" "$GR"; else term_close "delete failed" "$RE"; fi
	else
		printf '  cancelled — nothing deleted.\n'
		term_close "delete cancelled"
	fi
}

cb_new() {
	need_certbot || return
	action_busy && return
	local doms m w d def=standalone
	local -a args=()
	command -v nginx >/dev/null 2>&1 && def=nginx
	term_open "Request a Let's Encrypt certificate"
	printf '  %sThe domains must point at this machine; port 80 must be reachable.%s\n\n' "$DI" "$R"
	ask doms "  domains (space-separated) "
	if [[ -z ${doms// /} ]]; then
		printf '\n  cancelled — no domain given.\n'
		term_close "cancelled"
		return
	fi
	ask m "  method: nginx, standalone or webroot " "$def"
	case $m in
	nginx) args=(--nginx) ;;
	standalone) args=(certonly --standalone) ;;
	webroot)
		ask w "  webroot folder " /var/www/html
		args=(certonly --webroot -w "$w")
		;;
	*)
		printf '\n  cancelled — unknown method.\n'
		term_close "cancelled"
		return
		;;
	esac
	for d in ${doms//,/ }; do args+=(-d "$d"); done
	printf '\n'
	if run_shown as_root certbot "${args[@]}"; then term_close "certificate issued" "$GR"; else term_close "certbot failed (code $RC)" "$RE"; fi
}

cb_renew() { # R
	need_certbot || return
	sel_gi || return
	action_busy && return
	term_open "Renew — ${CB_NAME[$GI]}"
	if run_shown as_root certbot renew --cert-name "${CB_NAME[$GI]}"; then
		term_close "${CB_NAME[$GI]} renewed (or not yet due)" "$GR"
	else
		term_close "renew failed" "$RE"
	fi
}

cb_dry() { # T
	((SHEET == 2)) || {
		not_here T "the renewal dry run is on the certbot sheet"
		return
	}
	need_certbot || return
	action_busy && return
	term_open "Renewal dry run"
	local -a args=(renew --dry-run)
	sel_gi && args+=(--cert-name "${CB_NAME[$GI]}")
	if run_shown as_root certbot "${args[@]}"; then term_close "dry run passed" "$GR"; else term_close "dry run failed" "$RE"; fi
}

cb_delete() {
	need_certbot || return
	sel_gi || return
	local nm=${CB_NAME[$GI]}
	term_open "Delete certbot certificate — $nm"
	printf '  Removes its live, archive and renewal files. A site still pointing at\n  them will stop loading until it is reconfigured.\n\n'
	if confirm_yes "  Delete $nm? [y/N] "; then
		printf '\n'
		if run_shown as_root certbot delete --cert-name "$nm" --non-interactive; then term_close "$nm deleted" "$GR"; else term_close "delete failed" "$RE"; fi
	else
		printf '  cancelled — nothing deleted.\n'
		term_close "delete cancelled"
	fi
}

new_item() { # i
	case $SHEET in
	0) make_cert x509 ;;
	1)
		action_busy && return
		host_add
		;;
	2) cb_new ;;
	3) sel_gi && run_tool "$GI" ;;
	esac
}

do_remove() { # d
	action_busy && return
	case $SHEET in
	0) file_remove ;;
	1) host_remove ;;
	2) cb_delete ;;
	*) not_here d "delete works on files, hosts and certbot" ;;
	esac
}

do_renew() { # R
	case $SHEET in
	0) reissue ;;
	2) cb_renew ;;
	*) not_here R "re-issue works on files in certs/, renew on certbot" ;;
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
	KEY:R) do_renew ;;
	KEY:T) cb_dry ;;
	KEY:v) do_verify ;;
	KEY:e) do_pfx ;;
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

print_plain() {
	local i a b c d rc=0
	scan_apply <<EOF
$(scan_job)
EOF
	if ((${#HO_HOST[@]})) && [[ $OSSL == ok ]]; then
		local -a t=()
		for ((i = 0; i < ${#HO_HOST[@]}; i++)); do t+=("${HO_HOST[$i]}:${HO_PORT[$i]}"); done
		today_days
		host_apply <<EOF
$(host_job "$TODAY" "${t[@]}")
EOF
	fi
	printf '\n  %s %s\n' "SSL MANAGER" "$TOOLBOX_VERSION"
	if [[ $OSSL != ok ]]; then
		printf '  openssl not found on PATH — install OpenSSL first.\n\n'
		return 1
	fi
	if ((CERTBOT)); then a=found; else a="not found"; fi
	printf '  %s · certbot %s · %s expiring within 30 days\n' "$OSSL_VER" "$a" "$NEXP"

	printf '\n  FILES (%s)\n' "${#FL_PATH[@]}"
	printf '  %-30s %-8s %-11s %-18s %s\n' NAME LEFT UNTIL ISSUER PATH
	for ((i = 0; i < ${#FL_PATH[@]}; i++)); do
		rec_split "${FL_REC[$i]}"
		plain_days "$CUR_DAYS"
		cell a "${CUR_CN:-${FL_PATH[$i]##*/}}" 30
		cell b "$PD" 8
		cell c "$CUR_ISS" 18
		((CUR_SELF)) && cell c "(self-signed)" 18
		printf '  %s %s %-11s %s %s\n' "$a" "$b" "${CUR_UNTIL:--}" "$c" "${FL_PATH[$i]}"
	done

	printf '\n  HOSTS (%s)\n' "${#HO_HOST[@]}"
	printf '  %-36s %-8s %-11s %s\n' HOST LEFT UNTIL ISSUER
	for ((i = 0; i < ${#HO_HOST[@]}; i++)); do
		cell a "${HO_HOST[$i]}:${HO_PORT[$i]}" 36
		if [[ ${HO_ST[$i]} == ok ]]; then
			rec_split "${HO_REC[$i]}"
			plain_days "$CUR_DAYS"
			cell b "$PD" 8
			printf '  %s %s %-11s %s\n' "$a" "$b" "${CUR_UNTIL:--}" "$CUR_ISS"
		else
			printf '  %s %-8s %-11s %s\n' "$a" error - "${HO_ERR[$i]:-not checked}"
		fi
	done

	printf '\n  CERTBOT (%s)\n' "${#CB_NAME[@]}"
	printf '  %-30s %-10s %-11s %s\n' NAME LEFT UNTIL METHOD
	for ((i = 0; i < ${#CB_NAME[@]}; i++)); do
		cell a "${CB_NAME[$i]}" 30
		d="-"
		case ${CB_ST[$i]} in
		ok)
			rec_split "${CB_REC[$i]}"
			plain_days "$CUR_DAYS"
			b=$PD d=${CUR_UNTIL:--}
			;;
		noread) b="root only" ;;
		*) b=missing ;;
		esac
		cell b "$b" 10
		printf '  %s %s %-11s %s\n' "$a" "$b" "$d" "${CB_AUTH[$i]:--}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh ssl in a terminal for the interactive UI."
	return "$rc"
}

usage() {
	sed -n '5,20p' "$SELF" | sed 's/^# \{0,1\}//'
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
	refresh_size
	detect_os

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
	-l | --list)
		print_plain
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
