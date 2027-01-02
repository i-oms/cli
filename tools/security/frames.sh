# frames.sh — the security tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; nothing is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SECURITY"
	TUI_DWG="SEC-028"
	SUDO=sudo
	return 0
}

fr_rows() {
	scan_apply <<EOF
F|bad|crit the jail recidive does not run
F|score|58
F|root|no
Y|0|group|ACCOUNTS|||h||
Y|0|none|Second root account||none|g||only root has user number 0
Y|0|owner|Empty passwords|users|al, a-second-account-with-a-long-name|r||set a password or lock the account
Y|0|group|SSH AND NETWORK|||h||
Y|0|sshd|sshd permitrootlogin|permitrootlogin|yes|r|yes|root with a password is what every bot tries first · x sets prohibit-password
Y|0|sshd|sshd ciphers|ciphers|has aes128-cbc, aes192-cbc, aes256-cbc|y|aes128-ctr,aes128-cbc,aes192-cbc,aes256-cbc,chacha20-poly1305@openssh.com|old ciphers that can be broken
Y|0|group|KERNEL|||h||
Y|0|sysctl|net.ipv6.conf.all.accept_source_route|net.ipv6.conf.all.accept_source_route|1|y|0|the sender should not pick the way · 0 is better
Y|0|none|Password hashes||needs root|d||/etc/shadow could not be read
Y|0|mode|/usr/local/bin/日本語|/usr/local/bin|drwxrwxrwx|r|o-w|everybody can put a program into root's PATH · x runs chmod o-w
Y|1|group|FAIL2BAN JAILS|||h||
Y|1|jail|sshd|sshd|on|g||1 banned now, 12 since the start
Y|1|jail|recidive|recidive|down|r||it should run: T shows why it does not
Y|1|group|BANNED BY FAIL2BAN|||h||
Y|1|ban|2001:db8:1234:5678:9abc:def0:1234:5678|2001:db8::1|sshd|d|sshd|until 2026-12-29 05:01:29 · since 2026-12-29 04:51:29
Y|1|group|BANNED BY CROWDSEC|||h||
Y|1|csban|203.0.113.9|203.0.113.9|crowdsecurity/ssh-bf|d||from DE · for 3h59m2s · since 2026-12-29 04:51 UTC · crowdsec
Y|2|group|SET BY THE TOOLBOX|||h||
Y|2|mysshd|x11forwarding|x11forwarding|no|d|no|in /etc/ssh/sshd_config.d/00-toolbox.conf; d takes it out
Y|2|group|IN USE (sshd -T)|||h||
Y|2|sshd|kbdinteractiveauthentication|kbdinteractiveauthentication|yes|y|yes|PAM asks for the password here too, unless it is used for a second factor · x sets no
Y|2|sshd|macs|macs|has umac-64@openssh.com|y|umac-64@openssh.com,hmac-sha2-256,hmac-sha2-512|old checksums
Y|2|group|MATCH User bob Address 10.0.0.0/8|||h||
Y|2|match|permitrootlogin|permitrootlogin|yes|r|User bob Address 10.0.0.0/8|root with a password is what every bot tries first · set by a Match block: edit that by hand
Y|3|selinux|SELinux|Permissive|Permissive|y|enforcing|after a restart: enforcing · t switches enforcing and permissive
Y|3|group|DENIED IN THE LAST 24 HOURS|||h||
Y|3|none|httpd (httpd_t)||80×|y||read on file /var/www/html/uploads/a-long-name.txt (user_home_t)
Y|3|group|APPARMOR PROFILES|||h||
Y|3|aap|/usr/lib/NetworkManager/nm-dhcp-client.action|/usr/lib/x|enforce|g||
Y|4|none|File scan||2026-12-29 05:41|d||R scans again, A accepts the SUID programs below as known
Y|4|group|SUID AND SGID PROGRAMS|||h||
Y|4|suid|/usr/bin/su|/usr/bin/su|known|g|-rwsr-xr-x|-rwsr-xr-x · from a package
Y|4|suid|/tmp/evil|/tmp/evil|new|r|-rwsr-xr-x|NEW since the accepted list · no package owns it: it runs with the rights of its owner, find out where it is from
Y|4|group|OTHER SCANNERS|||h||
Y|4|none|aide||look at it|r||2026-12-29 05:41 · Changed entries: 3
Y|5|owner|auditd|services|not running|y||the kernel records, but nobody writes it to /var/log/audit
Y|5|group|RULES|||h||
Y|5|none|-a always,exit -F arch=b64 -S adjtimex,settimeofday -F key=time-change||time-change|d||
EOF
}

frames_states() {
	printf '%s\n' score bans sshd mac files audit search noresults help settings empty loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' sshdend toast
}

frames_deep() { printf '%s\n' bans sshd help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_rows
	case $st in
	score) SEL=5 ;;
	bans) SHEET=1 SEL=4 ;;
	sshd | sshdend) SHEET=2 SEL=4 ;;
	compact) SHEET=2 SEL=1 DENSITY=compact ;;
	mac) SHEET=3 SEL=2 ;;
	files) SHEET=4 SEL=3 ;;
	audit) SHEET=5 ;;
	search) SHEET=1 SEARCHING=1 QUERY="203" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) scan_apply </dev/null ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="checking this machine…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="checking this machine…" ;;
	toast) TOAST="not banned: 198.51.100.0/24 is where you are logged in from (198.51.100.9), try another one" TOASTC=$RE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	case $st in sshdend) SEL=$((COUNT - 1)) ;; esac
	return 0
}
