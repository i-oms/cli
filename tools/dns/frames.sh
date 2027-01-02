# frames.sh — the dns tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: rows as the jobs
# print them go through the real merge; no provider, resolver or key file is read.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="DNS"
	TUI_DWG="DNS-032"
	return 0
}

fr_rows() {
	local o
	Z_P=cloudflare Z_ID=abc Z_N=example.com ZP=cloudflare
	P_ZONES="Y|0|group|Cloudflare|||h||
Y|0|zone|example.com|cloudflare/abc|delegated|g|ada.ns.cloudflare.com bob.ns.cloudflare.com¦signed¦ada.ns.cloudflare.com bob.ns.cloudflare.com¦active|
Y|0|zone|a-rather-long-zone-name-for-this-column.example.org|cloudflare/abd|served elsewhere|y|ns1.a-registrar-with-a-long-name.example¦signed, not validated¦ada.ns.cloudflare.com¦active|changes here have no effect: the name servers are ns1.a-registrar-with-a-long-name.example
Y|0|provbad|Vultr|vultr|not read|r||Vultr refused the key (HTTP 401): Invalid API token.
"
	P_ACCT="Y|0|group|PROVIDERS NOT READ||||
Y|0|prov|DigitalOcean|digitalocean|key found|g||Enter reads its zones
Y|0|nokey|GoDaddy|godaddy|no key|d||the ssl tool adds one: GD_Key GD_Secret
"
	R_L=(
		"1${S}A${S}@${S}1${S}${S}1${S}203.0.113.7${S}${S}"
		"2${S}MX${S}@${S}3600${S}10${S}0${S}mail.example.com${S}${S}"
		"3${S}TXT${S}selector1._domainkey${S}3600${S}${S}0${S}v=DKIM1; k=rsa; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDwIRP/UC3SBsEmGqZ9ZJW3/DkMoGeLnQg1fWn7/zYtIxN2SnFCjxOCKG9v3b4jYfcTNh5ijSsq631uBItLa7od+v/RtdC2UzJ1lWT947qR+Rcac2gbto/NMqJ0fzfVjH4OuKhitdY9tf6mcwGjaNBcWToIMmPSPDdQPNUYckcQ2QIDAQAB${S}${S}"
		"4${S}SOA${S}@${S}3600${S}${S}0${S}ada.ns.cloudflare.com dns.cloudflare.com 1 2 3 4 5${S}${S}this tool does not change SOA records"
		"5${S}TXT${S}note${S}300${S}${S}0${S}a | pipe ¦ and 日本語${S}${S}"
	)
	P_CHECKS="Y|2|group|A example.com|||h||
Y|2|ans|ada.ns.cloudflare.com|A|203.0.113.7|g||
Y|2|ans|Google 8.8.8.8|A|198.51.100.9|y||not there yet: the old answer stays until its TTL is over
Y|2|group|MAIL OF example.com|||h||
Y|2|chk|SPF|spf|none|y||anybody can send in the name of example.com
Y|2|chk|MX mail.a-long-host-name.example.com|mx|2001:db8:85a3::8a2e:370:7334, 203.0.113.77|y||203.0.113.77 has no PTR name; many mail servers refuse it
Y|2|chk|port 25 mail.a-long-host-name.example.com|mx|not reachable from here|d||203.0.113.77: no answer in 5 seconds; many networks block outgoing port 25, so this does not say that the server is down
"
	P_LOCAL="Y|3|group|UNBOUND|||h||
Y|3|svc|unbound||running|g||
Y|3|cfg|unbound-checkconf||config has an error|r||/etc/unbound/unbound.conf:12: error: syntax error
Y|3|fwd|forward .||9.9.9.9 2620:fe::fe|g||
Y|3|group|BIND|||h||
Y|3|lzone|a-long-zone-name.example.test|_default|master|r||class IN, view _default · dns_rdata_fromtext: /etc/bind/db.bad:4: near '192.0.2.999': bad dotted quad
"
	o="203.0.113.6, TTL 300"
	P_HIST="Y|4|hist|2026-12-31 10:00:01|0|done|g|edit¦A www.example.com¦Cloudflare¦$o¦203.0.113.7, TTL 300|$o → 203.0.113.7, TTL 300
Y|4|hist|2026-12-31 09:00:01|1|not confirmed|y|add¦TXT a-long-name-in-the-zone.example.com¦DigitalOcean¦¦v=spf1 -all, TTL 3600|nothing → v=spf1 -all, TTL 3600
"
	merge
}

frames_states() {
	printf '%s\n' zones elsewhere records longtxt checks local history search noresults help settings empty nozone busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' refused nokey readonly pipe unconfirmed toast noreslv
}

frames_deep() { printf '%s\n' zones records checks help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_rows
	case $st in
	elsewhere) SEL=1 ;;
	refused) SEL=2 ;;
	nokey) SEL=4 ;;
	records) SHEET=1 ;;
	longtxt) SHEET=1 SEL=2 ;;
	readonly) SHEET=1 SEL=3 ;;
	pipe) SHEET=1 SEL=4 ;;
	checks) SHEET=2 SEL=1 ;;
	local) SHEET=3 SEL=1 ;;
	history) SHEET=4 ;;
	unconfirmed) SHEET=4 SEL=1 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	search) SHEET=1 SEARCHING=1 QUERY="mail" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty | noreslv | nozone)
		P_ZONES="" P_ACCT="" P_CHECKS="" P_LOCAL="" P_HIST="" R_L=() Z_N=""
		case $st in empty) SHEET=2 ;; nozone) SHEET=1 ;; *) SHEET=3 ;; esac
		merge
		;;
	busy) SHEET=1 BG_PID=$$ JOB=records BUSY_MSG="reading example.com…" ;;
	toast) TOAST="Namecheap replaces all records of a zone at once: this tool only shows them" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
