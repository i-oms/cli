# frames.sh — the mail tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: rows as scan_job,
# auth_job and bl_job print them go through the real merge; no mail program is
# started and no DNS question is asked. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="MAIL"
	TUI_DWG="MAL-036"
	return 0
}

fr_rows() {
	local u=$U
	P_SCAN="F|mta|postfix
F|ver|Postfix 3.7.11
F|down|0
F|total|1234
F|held|1
F|active|1
F|deferred|1232
F|oldest|432000
F|relay|ok
F|relaytxt|recipients elsewhere are refused for strangers
F|log|/var/log/mail.log
F|logfrom|2026-12-31 08h
F|doms|example.com
F|sels|mail
F|ip|203.0.113.7
F|host|mail.example.com
Y|0|group|451 4.7.1 <>: Greylisted, please come back in a while, and a reason that is longer than any column of the list|||h||
Y|0|msg|news@shop.example|4k0wgb6ykcz4x21B|deferred|y|1798789000${u}7200${u}4096${u}1${u}a@later.example${u}later.example${u}0|host mx.later.example[192.0.2.25] said: 451 4.7.1 <a@later.example>: Greylisted, ?[31mplease come back (in reply to RCPT TO command)
Y|0|msg|a-very-long-sender-name-that-does-not-fit-its-column+with-a-tag@newsletter.shop.example|5FE6D200F8A9|deferred|y|1798700000${u}432000${u}20971520${u}312${u}first-of-many-recipients@a-long-domain-name.example, second@later.example${u}a-long-domain-name.example${u}0|connect to mx.a-long-domain-name.example[2001:db8:85a3::8a2e:370:7334]:25: Connection timed out
Y|0|group|ON HOLD|||h||
Y|0|msg|<>|82101200308D|hold|d|1798789000${u}60${u}300${u}1${u}日本語 | x@later.example${u}later.example${u}1|
Y|0|group|ON ITS WAY|||h||
Y|0|msg|ok@good.example|888A620036A5|active|g|1798789000${u}2${u}286${u}1${u}s@slow.example${u}slow.example${u}0|
Y|0|more|1230 more||not shown|d||they are left out to keep the list short; --list shows all
Y|1|group|WHO MAY SEND THROUGH IT|||h||
Y|1|relay|open relay||refused|g||recipients elsewhere are refused for strangers
Y|1|set|mynetworks||set|d|127.0.0.0/8 [::ffff:127.0.0.0]/104 [::1]/128 10.0.0.0/8 192.168.0.0/16 198.51.100.0/24|
Y|1|set|relayhost||set|d|(none)|
Y|1|group|TLS|||h||
Y|1|set|smtpd_tls_security_level||check|y|(empty)|mail is taken without TLS
Y|1|set|smtp_sasl_password_maps||set|d|hash:/etc/postfix/sasl_passwd|
Y|2|group|SIGNING (DKIM)|||h||
Y|2|dk|OpenDKIM||running|g||/etc/opendkim.conf, socket local:/run/opendkim/opendkim.sock
Y|2|key|example.com|mail|key is there|g|mail${u}/etc/opendkim/keys/example.com.private|/etc/opendkim/keys/example.com.private
Y|3|group|PER HOUR|||h||
Y|3|hour|2026-12-31 09h||21 not sent|y|1200${u}12${u}2${u}7|
Y|3|hour|2026-12-31 08h||fine|g|3${u}0${u}0${u}0|
Y|3|group|TOP SENDERS|||h||
Y|3|from|a-very-long-sender-name-that-does-not-fit-its-column+with-a-tag@newsletter.shop.example||1100 mails|d|1100|
Y|3|from|<>||1 mail|d|1|
END"
	P_DNS="Y|2|group|THIS SERVER'S ADDRESS|||h||
Y|2|ptr|203.0.113.7||no match|y||its name is a-generic-name-of-the-hoster.example.net, but that name does not lead back to it
Y|2|group|example.com|||h||
Y|2|dom|MX|example.com|ok|g|mx|10 mail.example.com
Y|2|dom|SPF|example.com|broken|r|spf|v=spf1 +all (it allows every server)
Y|2|dom|DKIM|example.com|not found|y|dkim|no key in DNS under the selectors that were tried: mail. Name others in MAIL_SELECTORS
END"
	P_BL="Y|2|group|BLACKLISTS|||h||
Y|2|bl|zen.spamhaus.org|203.0.113.7|LISTED|r|zen.spamhaus.org|203.0.113.7 is listed (code 127.0.0.4); x shows where to have it removed
Y|2|bl|bl.spamcop.net|203.0.113.7|not listed|g|bl.spamcop.net|
END"
}

frames_states() {
	printf '%s\n' queue longmail held settings auth log marked search noresults help setbox empty noread nomta busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' more relay openrelay set key ptr broken listed unasked sender down nolog loading toast
}

frames_deep() { printf '%s\n' queue auth log help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0 LOADED=1 MARKS=" "
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	ROOT_ON=0 AUTH_ON=1
	fr_rows
	case $st in
	longmail) SEL=1 ;;
	held) SEL=2 ;;
	more) SEL=4 ;;
	settings) SHEET=1 SEL=3 ;;
	relay) SHEET=1 ;;
	openrelay)
		SHEET=1
		P_SCAN=${P_SCAN/"||refused|g||recipients elsewhere are refused for strangers"/"||looks open|r||mynetworks holds 0.0.0.0/0, and permit_mynetworks lets it send anywhere"}
		;;
	set) SHEET=1 SEL=1 ;;
	auth) SHEET=2 SEL=1 ;;
	ptr) SHEET=2 SEL=2 ;;
	key) SHEET=2 SEL=1 ;;
	broken) SHEET=2 SEL=4 ;;
	listed) SHEET=2 SEL=6 ;;
	unasked) SHEET=2 P_DNS="" P_BL="" ;;
	log) SHEET=3 ;;
	sender) SHEET=3 SEL=2 ;;
	marked) MARKS=" 5FE6D200F8A9 82101200308D " SEL=1 ;;
	empty) P_SCAN=$'F|mta|postfix\nF|ver|Postfix 3.7.11\nF|total|0\nF|held|0\nF|deferred|0\nEND' ;;
	down) P_SCAN=$'F|mta|postfix\nF|ver|Postfix 3.7.11\nF|down|1\nF|total|0\nEND' ;;
	noread) P_SCAN=$'F|mta|exim\nF|ver|Exim 4.96\nF|qerr|exim: permission denied\nEND' ;;
	nolog) SHEET=3 P_SCAN=$'F|mta|postfix\nF|log|/var/log/mail.log\nF|logerr|it can only be read as root\nEND' ;;
	nomta) P_SCAN=$'F|mta|\nEND' P_DNS="" P_BL="" ;;
	loading) LOADED=0 P_SCAN="" P_DNS="" P_BL="" ;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="reading the queue, the settings and the log…" ;;
	search) SEARCHING=1 QUERY="later" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	setbox) SETTINGS=1 SET_ROW=1 ;;
	compact) SEL=1 DENSITY=compact ;;
	toast) TOAST="grouped by domain" TOASTC=$GR ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	merge
	[[ $st != loading ]] || LOADED=0
	build_list
	return 0
}
