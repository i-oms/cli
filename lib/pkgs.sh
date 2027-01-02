#!/usr/bin/env bash
# ============================================================================
#  lib/pkgs.sh — what package managers say about pending updates
#
#  A data library (no UI) shared by updates and health: sourcing it only defines
#  the functions below; it never draws, asks, writes files or runs a manager,
#  and it does not need lib/tui.sh. The parsers read a command's saved output on
#  stdin, so fixtures test them directly.
#
#    pk_find          -> PK_BKS, the managers on this machine: one of apt dnf yum
#                        apk pacman zypper, then brew, winget, scoop, choco
#    pk_cmd BK        -> PK_C, the command that lists pending updates without a
#                        download (winget, scoop and choco ask their source)
#    pk_sec_cmd BK    -> PK_C, the command that lists security updates; 1 = none
#    pk_reset         empties the PK_* rows
#    pk_read BK RC    stdin: the output of pk_cmd and its exit code -> one entry
#                        per package appended to PK_BK PK_NAME PK_OLD PK_NEW PK_SRC
#                        PK_SEC (1, 0, "" = the manager does not say) and PK_FLAG
#                        ("kept" = not upgraded with the rest); 1 = no answer
#    pk_read_kept BK  stdin: the output of a full upgrade's simulation (apt) or plan
#                        (apk) -> version and security of kept rows (apt), the kept
#                        flag of rows that are not in the plan (apk)
#    pk_read_sec BK   stdin: the output of pk_sec_cmd -> PK_SEC of BK's entries,
#                        PK_NSEC (zypper: patches, they name no package)
#    pk_reboot FLAG PKGS NEEDS_RC KERNEL MODULES APT
#                     -> PK_RB (1, 0, "" = unknown) and PK_RBT, the reason;
#                        PK_RBF=1: it is unknown because the question failed
#
#  Bash 3.2-safe; the parsers are fork-free.
# ============================================================================

if [[ -n ${_PKGS_LIB_LOADED:-} ]]; then return 0; fi
_PKGS_LIB_LOADED=1

PK_BKS=() PK_C=()
PK_BK=() PK_NAME=() PK_OLD=() PK_NEW=() PK_SRC=() PK_SEC=() PK_FLAG=()
PK_NSEC=0 PK_RB="" PK_RBT="" PK_RBF=""

pk_find() {
	local b
	PK_BKS=()
	for b in apt-get dnf yum apk pacman zypper; do
		command -v "$b" >/dev/null 2>&1 || continue
		PK_BKS+=("${b%-get}")
		break
	done
	for b in brew winget scoop choco; do
		command -v "$b" >/dev/null 2>&1 && PK_BKS+=("$b")
	done
	return 0
}

pk_cmd() { # bk
	case $1 in
	# --with-new-pkgs: what `apt upgrade` does; it never removes a package.
	apt) PK_C=(env LC_ALL=C apt-get -s -o Debug::NoLocking=true --with-new-pkgs upgrade) ;;
	# Not -q: dnf 4 then hides on stderr that it left out a repository.
	dnf | yum) PK_C=(env LC_ALL=C "$1" -C check-update) ;;
	apk) PK_C=(apk version -l '<') ;;
	# Nothing pending and a broken configuration are both exit 1: the text tells.
	pacman) PK_C=(sh -c 'LC_ALL=C exec pacman -Qu 2>&1') ;;
	zypper) PK_C=(env LC_ALL=C ZYPP_LOCK_TIMEOUT=30 zypper -n -q --no-refresh list-updates) ;;
	brew) PK_C=(env HOMEBREW_NO_AUTO_UPDATE=1 brew outdated --verbose) ;;
	winget) PK_C=(winget upgrade --include-unknown --disable-interactivity) ;;
	scoop) PK_C=(scoop status) ;;
	choco) PK_C=(choco outdated -r) ;;
	*) return 1 ;;
	esac
}

# No security advisory at all can also mean that the repositories publish none:
# exit 5 (CentOS and many mirrors), which only matters when updates are pending.
PK_ADV='o=$("$1" -C -q updateinfo list $2) || exit 1
[ -z "$o" ] || { printf "%s\n" "$o"; exit 0; }
o=$("$1" -C -q updateinfo list $3) || exit 1
[ -n "$o" ] || exit 5'

pk_sec_cmd() { # bk
	case $1 in
	dnf) PK_C=(env LC_ALL=C sh -c "$PK_ADV" sh dnf --security --all) ;;
	yum) PK_C=(env LC_ALL=C sh -c "$PK_ADV" sh yum security all) ;;
	zypper) PK_C=(env LC_ALL=C ZYPP_LOCK_TIMEOUT=30 zypper -n -q --no-refresh list-patches --category security) ;;
	*) return 1 ;;
	esac
}

pk_reset() {
	PK_BK=() PK_NAME=() PK_OLD=() PK_NEW=() PK_SRC=() PK_SEC=() PK_FLAG=()
	PK_NSEC=0
}

pk_add() { # bk name old new source sec flag ; output of a program: no control characters, no |
	local a v
	local -a o=()
	[[ $2 != -* ]] || return 0 # it will be an argument
	for a; do
		v=${a//[[:cntrl:]]/}
		o+=("${v//|/!}")
	done
	PK_BK+=("${o[0]}") PK_NAME+=("${o[1]}") PK_OLD+=("${o[2]}") PK_NEW+=("${o[3]}")
	PK_SRC+=("${o[4]:-}") PK_SEC+=("${o[5]:-}") PK_FLAG+=("${o[6]:-}")
}

pk_read() { # bk rc ; stdin
	local bk=$1 rc=${2:-0} l a b c d e f k="" kept="" hdr="" on=0 i
	local -a ks=()
	case $bk in
	apt)
		while IFS= read -r l; do
			l=${l%$'\r'}
			case $l in
			"Inst "*)
				a=${l#Inst }
				# "Inst NAME [OLD] (NEW SOURCE [ARCH])"; without [OLD] it is a new package.
				[[ $a == *" ["*"] ("* ]] || continue
				b=${a#* \[}
				c=${a#*\(}
				d=${c#* }
				d=${d% \[*}
				e=0
				[[ $d == *ecurity* ]] && e=1
				pk_add apt "${a%% *}" "${b%%\]*}" "${c%% *}" "$d" "$e"
				;;
			*"kept back:"*) k=1 ;;
			"  "*) [[ -n $k ]] && kept+=" $l" ;;
			*) k="" ;;
			esac
		done
		((rc == 0)) || return 1
		IFS=$' \t' read -r -a ks <<<"$kept"
		for a in ${ks[@]+"${ks[@]}"}; do pk_add apt "$a" "" "" "" "" kept; done
		;;
	dnf | yum)
		((rc == 0 || rc == 100)) || return 1
		while IFS= read -r l; do
			[[ $l == Obsoleting* ]] && break
			read -r a b c d <<<"$l"
			# yum breaks the line after a long name or version.
			if [[ -z $a || -n $d ]]; then
				hdr=""
				continue
			elif [[ -z $c && -n $hdr ]]; then
				read -r a b c d <<<"$hdr $a $b"
			fi
			hdr=""
			if [[ -z $c ]]; then
				[[ $a == *.* ]] && hdr="$a $b"
			elif [[ -z $d && $a == *.* && $b == *[0-9]* ]]; then pk_add "$bk" "$a" "" "$b" "$c" 0; fi
		done
		;;
	apk)
		((rc == 0)) || return 1
		while read -r a b c d; do
			[[ $b == "<" && -n $c ]] || continue
			e=${a%-*}
			e=${e%-*}
			pk_add apk "$e" "${a#"$e"-}" "$c" "${d#@}"
		done
		;;
	pacman) # exit 1 = nothing to list
		((rc <= 1)) || return 1
		while read -r a b c d e; do
			[[ $a == error: ]] && return 1
			[[ $c == "->" ]] || continue
			f=""
			[[ $e == *ignored* ]] && f=kept
			pk_add pacman "$a" "$b" "$d" "" "" "$f"
		done
		;;
	zypper) # S | Repository | Name | Current Version | Available Version | Arch
		# 100-103 tell about updates and restarts; 105 is an interrupted query.
		((rc == 0 || (rc >= 100 && rc <= 103))) || return 1
		while IFS='|' read -r a b c d e f; do
			[[ -n $f ]] || continue
			for i in b c d e; do
				k=${!i}
				k=${k#"${k%%[! ]*}"}
				printf -v "$i" '%s' "${k%"${k##*[! ]}"}"
			done
			[[ $c == Name && $b == Repository ]] && continue
			pk_add zypper "$c" "$d" "$e" "$b"
		done
		;;
	brew) # name (1.0, 1.1) < 1.2 [pinned at 1.0] ; casks have != instead of <
		((rc == 0)) || return 1
		while IFS= read -r l; do
			[[ $l == *" ("*") "[\<!]* ]] || continue
			a=${l%% *}
			b=${l#*\(}
			b=${b%%\)*}
			c=${l#*\) }
			c=${c#* }
			f=""
			[[ $c == *"[pinned"* ]] && f=kept
			pk_add brew "$a" "${b##*, }" "${c%% *}" "" "" "$f"
		done
		;;
	winget)
		# Name  Id  Version  Available  Source, in the language of Windows. The
		# columns start where the heading above the ----- line has its words.
		while IFS= read -r l; do
			l=${l%$'\r'}
			l=${l##*$'\r'} # the spinner
			if [[ $l == -----* ]]; then
				# The second table: they must be named, "all" skips them.
				((on)) && k=kept
				on=1
				# Narrow columns have one space between them, a translated name can too.
				pk_cols "$hdr" " "
				((${#PC_[@]} == 5)) || pk_cols "$hdr" "  "
				continue
			fi
			hdr=$l
			((on)) || continue
			pk_winget "$l" || continue
			pk_add winget "$PW_ID" "$PW_OLD" "$PW_NEW" "$PW_NAME" "" "$k"
		done
		# Without a heading nothing is pending, if it says so: UPDATE_NOT_APPLICABLE
		# (0x8A15002B) and NO_APPLICATIONS_FOUND (0x8A150014), the last byte of them.
		((on || rc == 0 || rc == 43 || rc == 20)) || return 1
		((rc != 124)) || return 1
		;;
	scoop) # Name  Installed Version  Latest Version  Missing Dependencies  Info
		((rc == 0)) || return 1
		while IFS= read -r l; do
			l=${l%$'\r'}
			if [[ $l == ----* ]]; then
				on=1
				pk_cols "$l" " " # the dashes have the columns
				continue
			fi
			((on && ${#PC_[@]} >= 3)) || continue
			read -r a b _ <<<"$l"
			c=${l:${PC_[2]}} # empty when only a dependency is missing
			c=${c%% *}
			[[ -n $c && -n $b ]] || continue
			f=""
			[[ $l == *"Held package"* ]] && f=kept
			pk_add scoop "$a" "$b" "$c" "" "" "$f"
		done
		;;
	choco) # name|current|available|pinned ; exit 2 = there are some
		((rc == 0 || rc == 2)) || return 1
		while IFS='|' read -r a b c d; do
			d=${d%$'\r'}
			[[ $d == true || $d == false ]] || continue
			f=""
			[[ $d == true ]] && f=kept
			pk_add choco "$a" "$b" "$c" "" "" "$f"
		done
		;;
	*) return 1 ;;
	esac
	return 0
}

pk_cols() { # heading gap -> PC_, the columns where its parts begin ("  " = a part can have spaces)
	local h=$1 g=$2 at=0 w
	PC_=()
	while [[ -n $h ]]; do
		w=${h%%[! ]*}
		at=$((at + ${#w}))
		h=${h#"$w"}
		[[ -n $h ]] || break
		PC_+=("$at")
		w=${h%%"$g"*}
		at=$((at + ${#w}))
		h=${h#"$w"}
	done
}

pk_winget() { # row -> PW_NAME PW_ID PW_OLD PW_NEW ; 1 when it is not one
	local l=$1 i p n=${#PC_[@]} ok=1
	local -a v=() w=()
	((n >= 4)) || return 1
	for ((i = 0; i < n; i++)); do
		p=${PC_[$i]}
		((p == 0)) || [[ ${l:$((p - 1)):1} == " " && ${l:$p:1} != " " ]] || ok=0
	done
	if ((ok)); then
		for ((i = 0; i < n; i++)); do
			p=${l:${PC_[$i]}}
			((i < n - 1)) && p=${p:0:$((PC_[i + 1] - PC_[i]))}
			v+=("${p%"${p##*[! ]}"}")
		done
	else # wide characters in the name move the columns: count from the end
		read -r -a w <<<"$l"
		i=${#w[@]}
		((n == 4)) && i=$((i + 1))
		((i >= 5)) || return 1
		v=("${w[*]:0:$((i - 4))}" "${w[$((i - 4))]}" "${w[$((i - 3))]}" "${w[$((i - 2))]}")
	fi
	PW_NAME=${v[0]} PW_ID=${v[1]} PW_OLD=${v[2]} PW_NEW=${v[3]}
	[[ -n $PW_ID && $PW_ID != *" "* && $PW_NEW == *[0-9]* && $PW_ID == *[A-Za-z0-9]* ]]
}

pk_read_kept() { # bk ; stdin
	local l a b c i all=" "
	while IFS= read -r l; do
		case $1:$l in
		"apt:Inst "*" ["*"] ("*)
			a=${l#Inst }
			b=${a#*\(}
			c=${b#* }
			for ((i = 0; i < ${#PK_NAME[@]}; i++)); do
				[[ ${PK_NAME[$i]} == "${a%% *}" && ${PK_FLAG[$i]} == kept && ${PK_BK[$i]} == apt ]] || continue
				PK_NEW[i]=${b%% *} PK_SRC[i]=${c%% \[*} PK_SEC[i]=0
				PK_OLD[i]=${a#* \[}
				PK_OLD[i]=${PK_OLD[$i]%%\]*}
				[[ $c == *ecurity* ]] && PK_SEC[i]=1
			done
			;;
		"apk:("*") Upgrading "*)
			a=${l#*") Upgrading "}
			all+="${a%% *} "
			;;
		esac
	done
	[[ $1 == apk ]] || return 0
	for ((i = 0; i < ${#PK_NAME[@]}; i++)); do [[ ${PK_BK[$i]} == apk && $all != *" ${PK_NAME[$i]} "* ]] && PK_FLAG[i]=kept; done
	return 0
}

pk_read_sec() { # bk ; stdin
	local bk=$1 l w x set=" " i
	PK_NSEC=0
	if [[ $bk == zypper ]]; then
		while IFS= read -r l; do [[ $l == *"|"*"| security "*"|"*needed* && $l != *"not needed"* ]] && PK_NSEC=$((PK_NSEC + 1)); done
		return 0
	fi
	while IFS= read -r l; do
		# The word that is NAME-[EPOCH:]VERSION-RELEASE.ARCH
		for w in $l; do
			[[ $w == *-*-*.* && $w =~ \.(noarch|x86_64|aarch64|i[3-6]86|ppc64le|s390x|armv7hl|riscv64)$ ]] || continue
			x=${w%-*}
			set+="${x%-*}.${w##*.} "
		done
	done
	for ((i = 0; i < ${#PK_NAME[@]}; i++)); do
		[[ ${PK_BK[$i]} == "$bk" && $set == *" ${PK_NAME[$i]} "* ]] || continue
		PK_SEC[i]=1
		PK_NSEC=$((PK_NSEC + 1))
	done
	return 0
}

pk_reboot() { # flag-file packages-file needs-restarting-rc kernel modules-dir apt(0/1)
	local l p="" d any=0
	PK_RBF="" PK_RB="" PK_RBT="this system leaves no reboot marker (no reboot-required file, no needs-restarting)"
	if [[ -e $1 ]]; then
		if [[ -r $2 ]]; then
			while IFS= read -r l; do [[ ", $p, " == *", $l, "* ]] || p+="${p:+, }$l"; done <"$2"
		fi
		PK_RB=1 PK_RBT="a restart is needed${p:+ for: $p}"
		return
	fi
	case $3 in
	1)
		PK_RB=1 PK_RBT="needs-restarting: core libraries or the kernel were updated"
		return
		;;
	0)
		PK_RB=0 PK_RBT="needs-restarting: no restart needed"
		return
		;;
	esac
	if [[ -n $4 && -d $5 ]]; then
		for d in "$5"/*/; do [[ -d $d ]] && any=1; done
		if ((any)) && [[ ! -d $5/$4 ]]; then
			PK_RB=1 PK_RBT="the running kernel $4 is no longer installed"
			return
		fi
	fi
	case $3 in 124 | 137 | 143) PK_RB="" PK_RBT="needs-restarting gave no answer in time" PK_RBF=1 && return ;; esac
	(($6)) || return 0
	PK_RB=0 PK_RBT="no /var/run/reboot-required"
	# Plain Debian writes no marker: look for a newer kernel of the same flavour (-amd64, -cloud-amd64 …).
	if [[ $4 =~ ^[0-9][0-9.]*([-+][0-9][0-9.]*)?(.*)$ ]]; then
		l=${BASH_REMATCH[2]}
		d=$(for d in "$5"/*/kernel; do
			d=${d%/kernel} && d=${d##*/}
			[[ $d =~ ^[0-9][0-9.]*([-+][0-9][0-9.]*)?(.*)$ && ${BASH_REMATCH[2]} == "$l" ]] && printf '%s\n' "$d"
		done | sort -V 2>/dev/null | tail -n 1)
		[[ -z $d || $d == "$4" ]] || [[ $(printf '%s\n%s\n' "$d" "$4" | sort -V | tail -n 1) == "$4" ]] ||
			PK_RB=1 PK_RBT="kernel $d is installed, $4 still runs"
	fi
	return 0
}
