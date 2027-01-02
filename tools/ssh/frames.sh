# frames.sh — the ssh tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# are filled as scan_apply would fill them and then derive() runs for real
# (key use, agent rows, the cfg: tunnel from db-admin's forwards), with
# H_IDOK then set by hand — the fake identity paths do not exist on this
# host, and derive's file test would mark every keyed host "no key".
# Reachability is seeded through reach_set. Nothing here runs ssh, ssh-add
# or writes a file. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SSH MANAGER"
	TUI_DWG="SSH-005"
	SUDO=""
	return 0
}

fr_ssh_reset() {
	H_ALIAS=() H_FILE=() H_LINE=() H_END=() H_HN=() H_USER=() H_PORT=() H_ID=()
	H_JUMP=() H_FWD=() H_FA=() H_OPTS=() H_WILD=() H_KIND=() H_IDOK=()
	K_NAME=() K_PRIV=() K_PUB=() K_TYPE=() K_BITS=() K_FP=() K_CMT=() K_PASS=()
	K_PERM=() K_DATE=() K_STATE=() K_USED=() K_LOADED=()
	A_BITS=() A_FP=() A_CMT=() A_TYPE=()
	G_NAME=() G_KEY=() G_FP=() G_TYPE=() G_ON=()
	N_LINE=() N_MARK=() N_HOSTS=() N_TYPE=() N_FLAG=() N_TAIL=()
	T_NAME=() T_KIND=() T_SPEC=() T_HOST=() T_ALIVE=() T_PID=() T_SRC=() T_SINCE=()
	RC_A=() RC_S=() RC_M=()
	H_TAGS=() H_FTAGS=() H_FACT=() K_EPOCH=() K_CERT=() K_ALL=() K_MAY=() T_BOOT=()
	C_NAME=() C_KIND=() C_ID=() C_SERIAL=() C_FROM=() C_TO=() C_DAYS=() C_ST=() C_WHO=() C_CA=() C_OPT=()
	FT_N=() FT_T=() AU_L=() AU_N=() AU_H=() AU_T=()
	facts_reset
	NOW=1799000000
	OSTYPE=linux-gnu # the words for boot tunnels are the same on every host
	SSHOK=ok
	LOADED=1
	SSH_VER="OpenSSH_10.3p1"
	CFG_ERR=""
	AGENT=on
	WIN_AGENT=""
	DIR_PERM="drwx------"
	CFG_PERM="-rw-------"
	SSH_DIR=/home/dev/.ssh
	KNOWN_FILE=/home/dev/.ssh/known_hosts
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# alias file line end hn user port id jump fwd fa opts wild kind
fr_h_add() {
	local i=${#H_ALIAS[@]}
	H_ALIAS[i]=$1 H_FILE[i]=$2 H_LINE[i]=$3 H_END[i]=$4 H_HN[i]=$5 H_USER[i]=$6
	H_PORT[i]=$7 H_ID[i]=$8 H_JUMP[i]=$9 H_FWD[i]=${10} H_FA[i]=${11} H_OPTS[i]=${12}
	H_WILD[i]=${13} H_KIND[i]=${14} H_TAGS[i]=${15:-}
}

# name priv pub type bits fp comment pass perm date state
fr_k_add() {
	local i=${#K_NAME[@]}
	K_NAME[i]=$1 K_PRIV[i]=$2 K_PUB[i]=$3 K_TYPE[i]=$4 K_BITS[i]=$5 K_FP[i]=$6
	K_CMT[i]=$7 K_PASS[i]=$8 K_PERM[i]=$9 K_DATE[i]=${10} K_STATE[i]=${11}
	K_EPOCH[i]=$((NOW - 86400 * 37 * (i + 1)))
}

fr_a_add() { # bits fp comment type
	local i=${#A_FP[@]}
	A_BITS[i]=$1 A_FP[i]=$2 A_CMT[i]=$3 A_TYPE[i]=$4
}

fr_n_add() { # line mark hosts type flag tail
	local i=${#N_LINE[@]}
	N_LINE[i]=$1 N_MARK[i]=$2 N_HOSTS[i]=$3 N_TYPE[i]=$4 N_FLAG[i]=$5 N_TAIL[i]=$6
}

fr_t_add() { # name kind spec host alive pid src since
	local i=${#T_NAME[@]}
	T_NAME[i]=$1 T_KIND[i]=$2 T_SPEC[i]=$3 T_HOST[i]=$4 T_ALIVE[i]=$5 T_PID[i]=$6
	T_SRC[i]=$7 T_SINCE[i]=$8 T_BOOT[i]=${9:-}
}

FP_ED="SHA256:Ab3dEf6Gh9JkLmNoPqRsTuVwXyZ0123456789abcd"
FP_RSA="SHA256:Zz1Yy2Xx3Ww9Vv8Uu7Tt6Ss5Rr4Qq3Pp2Oo1Nn0Mm"
FP_ECDSA="SHA256:QwErTy123456UiOpAsDfGhJkLzXcVbNm1234567"
FP_FOREIGN="SHA256:ForeignKeyFromAnotherMachine2026xyz"

fr_ssh_linux() {
	fr_ssh_reset
	HOME=/home/dev # derive matches IdentityFile ~ against $HOME

	fr_h_add web-prod /home/dev/.ssh/config 3 9 web.example.com deploy 22 \
		"~/.ssh/id_ed25519" "" "" "" "StrictHostKeyChecking no${SEP}" 0 host "web prod a-rather-long-tag"
	fr_h_add web-staging /home/dev/.ssh/config 11 16 staging.example.com deploy 2222 \
		"~/.ssh/id_rsa" "" "" "" "" 0 host
	fr_h_add db-admin /home/dev/.ssh/config 18 27 db.internal ops "" \
		"~/.ssh/id_ed25519 ~/.ssh/id_ecdsa" web-prod \
		"L 5432 127.0.0.1:5432${SEP}D 1080" yes "ServerAliveInterval 60${SEP}" 0 host
	fr_h_add bastion /home/dev/.ssh/config 29 33 bastion.example.com ec2-user 22 \
		"" "" "" "" "" 0 host
	fr_h_add "*.internal" /home/dev/.ssh/config 35 37 "" "" "" "" "" "" yes "StrictHostKeyChecking no${SEP}" 1 host
	fr_h_add "(top of config)" /home/dev/.ssh/config 1 2 "" "" "" "" "" "" "" \
		"ServerAliveInterval 60${SEP}HashKnownHosts yes${SEP}" 1 global
	fr_h_add long-host-name-very-long-for-clipping.example.com /home/dev/.ssh/config.d/extra.conf 2 8 \
		long-host-name-very-long-for-clipping.example.com dev 22 \
		"~/.ssh/id_ed25519" "" "" "" "" 0 host

	fr_k_add id_ed25519 /home/dev/.ssh/id_ed25519 /home/dev/.ssh/id_ed25519.pub \
		ED25519 "" "$FP_ED" "dev@laptop" yes "-rw-------" "2026-11-02" ""
	fr_k_add id_rsa /home/dev/.ssh/id_rsa /home/dev/.ssh/id_rsa.pub \
		RSA 4096 "$FP_RSA" "dev@laptop" no "-rw-------" "2025-08-19" ""
	fr_k_add id_rsa_weak /home/dev/.ssh/id_rsa_weak /home/dev/.ssh/id_rsa_weak.pub \
		RSA 1024 "SHA256:WeakKeyFingerprintValue1234567890abc" "old machine" yes "-rw-------" "2023-01-15" ""
	fr_k_add id_dsa /home/dev/.ssh/id_dsa /home/dev/.ssh/id_dsa.pub \
		DSA "" "SHA256:DsaKeyFingerprintValue1234567890abcd" "" yes "-rw-------" "2020-05-01" ""
	fr_k_add id_ed25519_backup /home/dev/.ssh/id_ed25519_backup "" \
		ED25519 "" "SHA256:BackupKeyFingerprintValue12345678" "backup" no "-rw-------" "2026-06-30" orphan
	fr_k_add old_key.pub "" /home/dev/.ssh/old_key.pub \
		ED25519 "" "SHA256:PubOnlyKeyFingerprintValue1234567" "imported" "" "-rw-r--r--" "2024-03-11" pubonly
	fr_k_add id_ecdsa /home/dev/.ssh/id_ecdsa /home/dev/.ssh/id_ecdsa.pub \
		ECDSA 384 "$FP_ECDSA" "dev@laptop" yes "-rw-r--r--" "2026-02-14" ""
	fr_k_add id_ed25519-cert.pub "" /home/dev/.ssh/id_ed25519-cert.pub \
		ED25519-CERT 256 "$FP_ED" "dev@laptop" "" "-rw-r--r--" "2026-11-02" cert
	fr_k_add id_rsa-cert.pub "" /home/dev/.ssh/id_rsa-cert.pub \
		RSA-CERT 4096 "$FP_RSA" "" "" "-rw-r--r--" "2025-08-19" cert
	C_NAME=(id_ed25519-cert.pub id_rsa-cert.pub) C_KIND=(user host) C_ID=("dev@laptop 2027" web) C_SERIAL=(1798000000 0)
	C_FROM=("2026-12-31T05:43:00" "2025-01-01T00:00:00") C_TO=("2027-01-08T05:44:17" "2026-01-01T00:00:00")
	C_DAYS=(4 0) C_ST=(ok expired) C_WHO=("deploy, root, a-long-principal-name.example.com" "")
	C_CA=("ED25519 $FP_ED" "RSA $FP_RSA") C_OPT=("permit-pty, permit-port-forwarding" "")
	FT_N=(web-prod bastion) FT_T=("prod eu" "jump")
	facts_add web-prod $((NOW - 7300)) "Debian GNU/Linux 12 (bookworm)" "6.1.0-28-amd64 x86_64" 3900000 0.42 4 8000000 3100000 102400000 91
	facts_add bastion $((NOW - 60)) "FreeBSD 14.1-RELEASE" "14.1-RELEASE amd64" 90 "" "" "" "" "" ""

	fr_a_add 256 "$FP_ED" "dev@laptop" ED25519
	fr_a_add 3072 "$FP_FOREIGN" "deploy@ci-runner" RSA

	fr_n_add 3 "" github.com ssh-ed25519 "" "Ab3dEf"
	fr_n_add 4 "" "gitlab.example.com,git.example.com" ssh-rsa dup "RsA9xK"
	fr_n_add 7 "" "|1|9f8aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789abcd" ssh-ed25519 "" "Xy9ZQw"
	fr_n_add 9 "" old-server.example.com ssh-ed25519 changed "Qw12Er"
	fr_n_add 12 "@revoked" revoked.example.com ssh-ed25519 revoked "Rr34Tt"

	fr_t_add db-tunnel L "5433:127.0.0.1:5432" web-prod alive 5123 saved "10:42" on
	fr_t_add socks-home D "1080" bastion dead "" saved ""
	fr_t_add long-tunnel-name-for-clipping-2026 R "8080:localhost:80" db-admin dead "" saved ""

	reach_set web-prod ok "connected and logged in (key auth)"
	reach_set db-admin auth "server up — key not accepted (K copies a key)"
	reach_set bastion down "connection refused"
	reach_set long-host-name-very-long-for-clipping.example.com hostkey "host key not in known_hosts (KNOWN sheet: i adds it)"

	derive
	# derive tested the fake identity paths against this disk; set the
	# states the fixture means (web-staging's key really is missing).
	H_IDOK=(1 0 1 1 1 1 1)
	return 0
}

frames_states() {
	printf '%s\n' hosts marked keys keycert agent known tunnels search noresults help \
		settings pending empty toast busy compact smallfull tiny missing
	((FR_QUICK)) && return 0
	printf '%s\n' hostauth hostnokey hostdown hostpat hostglobal hostlong \
		keynopass keyweak keydsa keyorphan keypub keyperms agentforeign \
		agentnone knownhashed knownchanged knownrevoked knowndup tunalive \
		tunsocks tuncfg cfgbad end hostfacts keycertold tagsearch
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. hosts carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' hosts help
}

fr_ssh_pick() { # f_idx value : select the row holding it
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
	fr_ssh_linux

	case $st in
	marked)
		MARKS=" h:web-prod h:bastion "
		NMARK=2
		;;
	tagsearch)
		SEARCHING=1
		QUERY="tag:prod"
		;;
	hosts | hostfacts | hostauth | hostnokey | hostdown | hostpat | hostglobal | hostlong) SHEET=0 ;;
	keys | keycert | keycertold | keynopass | keyweak | keydsa | keyorphan | keypub | keyperms) SHEET=1 ;;
	agent | agentforeign | agentnone) SHEET=2 ;;
	known | knownhashed | knownchanged | knownrevoked | knowndup) SHEET=3 ;;
	tunnels | tunalive | tunsocks | tuncfg) SHEET=4 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="web"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-host"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_ssh_reset
		SSHOK=pending
		LOADED=0
		;;
	missing)
		fr_ssh_reset
		SSHOK=missing
		;;
	empty)
		fr_ssh_reset
		;;
	toast)
		TOAST="✔ web-prod: connected and logged in"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading ~/.ssh…"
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
	cfgbad)
		SHEET=0
		CFG_ERR="/home/dev/.ssh/config: line 12: Bad configuration option: BogusOption"
		;;
	agentnone)
		AGENT=none
		A_BITS=() A_FP=() A_CMT=() A_TYPE=()
		T_NAME=("${T_NAME[@]:0:3}") T_KIND=("${T_KIND[@]:0:3}") T_SPEC=("${T_SPEC[@]:0:3}")
		T_HOST=("${T_HOST[@]:0:3}") T_ALIVE=("${T_ALIVE[@]:0:3}") T_PID=("${T_PID[@]:0:3}")
		T_BOOT=("${T_BOOT[@]:0:3}")
		T_SRC=("${T_SRC[@]:0:3}") T_SINCE=("${T_SINCE[@]:0:3}")
		derive
		H_IDOK=(1 0 1 1 1 1 1)
		;;
	end) SHEET=4 ;;
	esac

	build_list

	case $st in
	hostauth) fr_ssh_pick 2 ;;
	hostfacts) fr_ssh_pick 3 ;;
	keycert) fr_ssh_pick 7 ;;
	keycertold) fr_ssh_pick 8 ;;
	hostnokey) fr_ssh_pick 1 ;;
	hostdown) fr_ssh_pick 3 ;;
	hostpat) fr_ssh_pick 4 ;;
	hostglobal) fr_ssh_pick 5 ;;
	hostlong) fr_ssh_pick 6 ;;
	keynopass) fr_ssh_pick 1 ;;
	keyweak) fr_ssh_pick 2 ;;
	keydsa) fr_ssh_pick 3 ;;
	keyorphan) fr_ssh_pick 4 ;;
	keypub) fr_ssh_pick 5 ;;
	keyperms) fr_ssh_pick 6 ;;
	agentforeign) fr_ssh_pick 6 ;;
	agentnone) fr_ssh_pick 0 ;;
	knownhashed) fr_ssh_pick 2 ;;
	knownchanged) fr_ssh_pick 3 ;;
	knownrevoked) fr_ssh_pick 4 ;;
	knowndup) fr_ssh_pick 1 ;;
	tunalive) fr_ssh_pick 0 ;;
	tunsocks) fr_ssh_pick 1 ;;
	tuncfg) fr_ssh_pick 3 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
