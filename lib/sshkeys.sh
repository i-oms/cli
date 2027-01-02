#!/usr/bin/env bash
# ============================================================================
#  lib/sshkeys.sh — SSH public-key helpers shared by the ssh and users tools
#
#  A data library (no UI): sourcing it only defines `sk_*` functions; it
#  never draws, reads input or writes files outside a private temp file, and
#  it does not need lib/tui.sh (the users tool's --list scan uses it).
#
#    sk_ktype TOKEN          0 when TOKEN is an SSH public key type
#    sk_ksplit LINE          authorized_keys / .pub line -> KO options,
#                            KT type, KB base64 key, KC comment
#    sk_kshort TYPE [BITS]   -> KS, a short name with size ("rsa 4096")
#    sk_short TYPE           -> ST, a name that fits a 7-cell column; also
#                            takes ssh-keygen -l's (RSA), (ED25519-SK) names
#    sk_kweak TYPE BITS      0 bad (DSA, RSA < 2048), 1 weak (RSA < 3072),
#                            2 ok; TYPE as in a key line or as ssh-keygen -l
#                            prints it (ssh-rsa / RSA, ssh-dss / DSA)
#    sk_fp_batch FILE N      FILE holds N "type base64" lines -> SK_BITS /
#                            SK_FPS (one entry per line): one `ssh-keygen -l`
#                            for all of them, one per key only when the
#                            counts differ (a key ssh-keygen rejects);
#                            nothing when ssh-keygen is missing
#
#    sk_hosts FILE           -> SK_HOSTS, the Host names of an ssh config and
#                            its Include files, without patterns; and
#                            SK_TAGGED, "names|tags" per Host line with a tags
#                            comment above it
#    sk_tags_line LINE       0 for a "# tags: web prod" comment -> SK_TL "web prod"
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_SK_LIB_LOADED:-} ]]; then return 0; fi
_SK_LIB_LOADED=1

SK_BITS=() SK_FPS=()

sk_ktype() { # token : 0 when it is an SSH public key type
	case $1 in
	ssh-ed25519 | ssh-rsa | ssh-dss | ecdsa-sha2-nistp256 | ecdsa-sha2-nistp384 | ecdsa-sha2-nistp521 | \
		sk-ssh-ed25519@openssh.com | sk-ecdsa-sha2-nistp256@openssh.com | *-cert-v01@openssh.com) return 0 ;;
	esac
	return 1
}

sk_ksplit() { # authorized_keys line (no marker) -> KO options, KT type, KB key, KC comment
	local l=${1//$'\t'/ } rest i n q=0 ch
	KO="" KT="" KB="" KC=""
	l=${l#"${l%%[! ]*}"}
	if sk_ktype "${l%% *}"; then
		rest=$l
	else
		# Options come first; quoted values may hold spaces.
		n=${#l}
		for ((i = 0; i < n; i++)); do
			ch=${l:i:1}
			if [[ $ch == '\' ]] && ((q)); then
				i=$((i + 1)) # \" inside a quoted value, as sshd reads it
			elif [[ $ch == '"' ]]; then
				q=$((1 - q))
			elif [[ $ch == ' ' ]] && ((q == 0)); then
				break
			fi
		done
		KO=${l:0:i}
		rest=${l:i}
		rest=${rest#"${rest%%[! ]*}"}
	fi
	KT=${rest%% *}
	rest=${rest#"$KT"}
	rest=${rest#"${rest%%[! ]*}"}
	KB=${rest%% *}
	KC=${rest#"$KB"}
	KC=${KC#"${KC%%[! ]*}"}
}

sk_kshort() { # type bits -> KS, e.g. "ed25519", "rsa 4096"
	case $1 in
	ssh-ed25519) KS=ed25519 ;;
	sk-ssh-ed25519*) KS=sk-ed25519 ;;
	sk-ecdsa*) KS=sk-ecdsa ;;
	ssh-rsa) KS="rsa${2:+ $2}" ;;
	ssh-dss) KS="dsa${2:+ $2}" ;;
	ecdsa-*) KS="ecdsa${2:+ $2}" ;;
	*-cert-v01*) KS=cert ;;
	*) KS=${1:-?} ;;
	esac
}

sk_short() { # ssh key type -> ST (fits a 7-cell column)
	case $1 in
	ssh-ed25519 | ED25519) ST=ed25519 ;;
	sk-ssh-ed25519* | ED25519-SK) ST=ed-sk ;;
	ssh-rsa | rsa-sha2-* | RSA) ST=rsa ;;
	ecdsa-sha2-* | ECDSA) ST=ecdsa ;;
	sk-ecdsa-* | ECDSA-SK) ST=ec-sk ;;
	ssh-dss | DSA) ST=dsa ;;
	*) ST=${1:0:7} ;;
	esac
}

sk_kweak() { # type bits -> 0 bad (dsa, rsa < 2048), 1 weak (rsa < 3072), 2 ok
	case $1 in
	ssh-dss | DSA) return 0 ;;
	ssh-rsa | RSA)
		[[ $2 =~ ^[0-9]+$ ]] || return 2
		(($2 < 2048)) && return 0
		(($2 < 3072)) && return 1
		;;
	esac
	return 2
}

sk_fp_batch() { # file n -> SK_BITS / SK_FPS for the file's "type base64" lines
	local list=$1 n=$2 tmp v f line i
	SK_BITS=() SK_FPS=()
	command -v ssh-keygen >/dev/null 2>&1 || return 0
	while read -r v f _; do
		SK_BITS+=("$v")
		SK_FPS+=("$f")
	done < <(ssh-keygen -l -f "$list" 2>/dev/null)
	((${#SK_FPS[@]} == n)) && return 0
	SK_BITS=() SK_FPS=()
	tmp=$(mktemp "${TMPDIR:-/tmp}/sk-key.XXXXXX" 2>/dev/null) || return 0
	i=0
	while IFS= read -r line && ((i < n)); do
		printf '%s\n' "$line" >"$tmp"
		v="" f=""
		read -r v f _ < <(ssh-keygen -l -f "$tmp" 2>/dev/null)
		SK_BITS+=("$v")
		SK_FPS+=("$f")
		i=$((i + 1))
	done <"$list"
	rm -f -- "$tmp"
}

sk_tags_line() { # line -> SK_TL, the tags of a "# tags: web prod" comment; 1 when it is none
	local l=${1%$'\r'} w
	local -a ws=()
	l=${l#"${l%%[![:space:]#]*}"}
	case $l in [Tt][Aa][Gg][Ss]:*) ;; *) return 1 ;; esac
	SK_TL=""
	IFS=$' \t,' read -r -a ws <<<"${l#*:}"
	for w in ${ws[@]+"${ws[@]}"}; do
		[[ $w =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ && " $SK_TL " != *" $w "* ]] && SK_TL+="${SK_TL:+ }$w"
	done
	return 0
}

sk_hosts() { # config [depth] -> SK_HOSTS SK_TAGGED (fork-free)
	local f=$1 d=${2:-0} raw k v w nc=0 tg="" ns
	((d)) || SK_HOSTS=() SK_TAGGED=()
	[[ -r $f && $d -lt 5 ]] || return 0
	shopt -q nocasematch || nc=1
	shopt -s nocasematch
	while IFS= read -r raw || [[ -n $raw ]]; do
		raw=${raw%$'\r'}
		raw=${raw#"${raw%%[![:space:]]*}"}
		if [[ $raw == \#* ]]; then # the tags stand among the comments right above a Host
			sk_tags_line "$raw" && tg=$SK_TL
			continue
		fi
		k=${raw%%[[:space:]=]*}
		[[ $k == host ]] || tg=""
		[[ $k == host || $k == include ]] || continue
		v=${raw#"$k"}
		v=${v/=/ }
		set -f
		if [[ $k == include ]]; then
			for w in ${v//\"/}; do
				case $w in
				"~/"*) w="$HOME/${w#\~/}" ;;
				/* | [A-Za-z]:*) ;;
				*) w="$HOME/.ssh/$w" ;;
				esac
				set +f # the name may be a glob
				for w in $w; do [[ -f $w ]] && sk_hosts "$w" $((d + 1)); done
				set -f
			done
			set +f
			continue
		fi
		ns=""
		for w in ${v//\"/}; do
			[[ $w == *[*?!%]* || $w == -* ]] || SK_HOSTS+=("$w") ns+="${ns:+ }$w"
		done
		set +f
		[[ -z $ns || -z $tg ]] || SK_TAGGED+=("$ns|$tg")
		tg=""
	done <"$f"
	((nc)) && shopt -u nocasematch
	return 0
}
