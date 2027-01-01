#!/usr/bin/env bash
# ============================================================================
#  lib/files.sh — changing a system file safely
#
#  Shared by system, storage, security, proxy and others (/etc/fstab, sysctl and
#  limits drop-ins, sites). It uses lib/tui.sh to ask and to run commands;
#  sourcing it only defines functions.
#
#    WF_DIR, WF_KEEP      the tool's backup folder, copies kept per file (10)
#    wf_stamp             -> STAMP, unique for this moment and process
#    wf_may FILE          may it be written, by the rule below? Asks for no
#                         password and changes nothing. 1 = no, WF_WHY
#    wf_get FILE          -> WF_OLD, the whole text ("" = there is no such file).
#                         1 = it is there and cannot be read (said): stop, else a
#                         new text made from it would lose the rest
#    wf_new < CONTENT     -> TMPF, a temporary file with the whole new content,
#                         read back and compared. 1 = it could not be written
#                         (said on screen; TMPF is empty then and wf_put refuses)
#    wf_put NEW TARGET    copy TARGET to WF_DIR (-> WF_MADE), then replace it as
#                         root: a full disk or a stop leaves the old file whole.
#                         1 = nothing was written, or the command failed
#    wf_save FILE         only the copy of wf_put (-> WF_MADE), before a file is removed.
#                         Its mode and owner are kept beside it (.NAME.STAMP.own)
#    wf_set NEW TARGET    only the write of wf_put. A copy of wf_save as NEW is the undo
#    wf_trim TARGET NEW   only the last step of wf_put: copies beyond WF_KEEP go
#    wf_rm FILE           remove it (a link: the link)
#    wf_mv FILE NAME      a new name in the same folder; refused when that is taken
#    wf_ln DEST LINK      a symbolic link; refused when LINK is there
#    wf_empty FILE        a log: emptied in place
#    wf_there FILE        is it there, also in a folder only root may enter
#    wf_open BACKUP       -> TMPF, a readable copy of one of our backups, also when
#                         root made it. 1 = not readable (said): never guess then.
#                         wf_put of that TMPF gives a target that is gone its old
#                         mode and owner back
#    wf_diff OLD NEW      print what changes, as - and + lines
#    wf_backups GLOB…     -> WF_LIST, the backups whose file name matches, newest
#                         first, separated by | (for a form's pick)
#
#  The rule: as root, only where nobody but root can change the way to the file.
#  Every folder on it, also those that a link leads through, must belong to root and
#  not be writable by others (a group other than 0, an access list, everybody; in a
#  sticky folder such as /tmp an entry of root is safe). Else the operation is refused
#  and says which folder: whoever controls it could send root to any file. This holds
#  for /etc/caddy when it belongs to caddy. The file itself may belong to anybody.
#  What the user can write himself is written without root, wherever it is.
#  One exception, for wf_empty: /var/log of Ubuntu can be written by the group syslog.
#  A log in a folder of root below it is emptied when no link is on the way: we enter
#  that folder, the kernel says where it is, and only root can change what is in it.
#
#  Links are followed (a link stays one). Owner, mode and what else "cp -p" copies
#  stay; an SELinux label becomes the one its folder gives. The new file is made beside
#  the target and renamed over it. A mounted file is filled in place, and gets its old
#  text back when that fails. Access lists of macOS are not looked at.
# ============================================================================

if [[ -n ${_FILES_LIB_LOADED:-} ]]; then return 0; fi
_FILES_LIB_LOADED=1

WF_DIR="" WF_KEEP=10 WF_MADE="" WF_LIST="" WF_FROM="" WF_FTMP="" WF_OLD="" WF_WHY=""

# sh, also as root: OP FILE [ARGS]. No single quote may stand in it. Exit 3: refused, 4: no such file.
# shellcheck disable=SC2016
WF_SH='
umask 022
set -f
me=$(id -u) op=$1 T= O=
[ "$op" != may ] || me=0 # asked before root is needed
no() { echo "refused: $1" >&2; exit 3; }
safe() { # folder name [loose] : nobody but root can change that entry of it
	[ "$me" = 0 ] || return 0
	d=${1:-/} e=$1/$2 w= l=${3:-}
	set -- $(ls -ldn "$d/.")
	if [ -z "$4" ]; then
		[ "$op" != may ] || exit 0 # not for us: the operation itself will tell
		no "$d cannot be looked at"
	fi
	if [ "$3" != 0 ]; then
		set -- $(ls -ld "$d/.") # with names
		no "$d belongs to $3, who could send root elsewhere: give it to root, or run this as $3"
	fi
	case $1 in
	????????w*) w="can be written by everybody" ;;
	?????w????+*) w="can be written by others (see getfacl)" ;;
	?????w*) [ "$4" = 0 ] || [ -n "$l" ] || w="can be written by the group $(set -- $(ls -ld "$d/."); echo "$4")" ;;
	esac
	[ -n "$w" ] || return 0
	case $1 in ?????????[tT]*)
		set -- $(ls -ldn "$e" 2>/dev/null)
		[ "$3" != 0 ] || return 0
		;;
	esac
	no "$d $w, who could send root elsewhere: chmod go-w it"
}
resolve() { # path follow-the-last-link make-folders -> D B
	r=$1 D= n=0
	case $r in /*) ;; [A-Za-z]:*) D=${r%%:*}: r=${r#*:} ;; *) r=$PWD/$r ;; esac
	while :; do
		r=${r#/}
		case $r in */*) b=${r%%/*} r=${r#*/} ;; *) b=$r r= ;; esac
		case $b in
		"" | . | ..)
			[ "$b" != .. ] || D=${D%/*}
			[ -n "$r" ] || no "$1 is no file"
			continue
			;;
		esac
		if [ -L "$D/$b" ] && { [ -n "$r" ] || [ "$2" = 1 ]; }; then
			safe "$D" "$b"
			n=$((n + 1))
			[ $n -le 20 ] || no "$1: too many links"
			t=$(readlink "$D/$b") || exit 1
			case $t in /*) D= ;; esac
			r=$t${r:+/$r}
			continue
		fi
		[ -n "$r" ] || break
		if [ "$op" = empty ]; then safe "$D" "$b" loose; else safe "$D" "$b"; fi
		if [ ! -e "$D/$b" ]; then
			[ "$op" != read ] || exit 4
			[ "$op" != may ] || exit 0
			[ "$3" = 1 ] && mkdir "$D/$b" || no "there is no folder $D/$b"
		fi
		[ -d "$D/$b" ] || no "$D/$b is no folder"
		D=$D/$b
	done
	B=$b
	safe "$D" "$B"
}
vacant() { if [ -e "$1" ] || [ -L "$1" ]; then no "$1 is already there"; fi; }
temp() { # -> V, a new file beside the target
	trap "" HUP INT TERM
	V=$(mktemp "$D/.toolbox.XXXXXX") || exit 1
}
finish() { trap "" HUP INT TERM; rm -f ${T:+"$T"} ${O:+"$O"}; }
over() { # from to : write into the very file, at last cut to the length
	cat "$1" 1<>"$2" && dd if=/dev/null of="$2" bs=1 count=0 seek=$(($(wc -c <"$1"))) 2>/dev/null && cmp -s "$1" "$2"
}
case $op in
may) resolve "$2" 1 0 ;;
put) # new-content mode owner
	exec 3<"$3" || exit 1
	resolve "$2" 1 1
	f=$D/$B
	[ ! -e "$f" ] || [ -f "$f" ] || no "$f is no plain file"
	trap finish EXIT
	temp
	T=$V
	trap "exit 1" HUP INT TERM
	if [ -e "$f" ]; then
		cp -p "$f" "$T" && cat <&3 >"$T" || exit 1
	else
		cat <&3 >"$T" || exit 1
		if [ -n "$5" ] && [ "$me" = 0 ]; then chown "$5" "$T" || exit 1; fi
		chmod "$4" "$T" || exit 1
	fi
	mv -f "$T" "$f" 2>/dev/null && exit 0
	[ -e "$f" ] || exit 1
	temp # it is mounted. No signal from here on
	O=$V
	cat "$f" >"$O" || exit 1
	over "$T" "$f" && exit 0
	over "$O" "$f" || { echo "$f IS DAMAGED. Its old text is in $O" >&2; O=; exit 1; }
	echo "$f has its old text again" >&2
	exit 1
	;;
read)
	resolve "$2" 1 0
	[ -e "$D/$B" ] || exit 4
	cat "$D/$B"
	;;
rm)
	resolve "$2" 0 0
	rm -f "$D/$B"
	;;
mv) # new-name
	resolve "$2" 0 0
	vacant "$D/$3"
	mv "$D/$B" "$D/$3"
	;;
ln) # where-to
	resolve "$2" 0 0
	vacant "$D/$B"
	ln -s "$3" "$D/$B"
	;;
empty)
	resolve "$2" 1 0
	cd -P "$D/" || exit 1
	if [ "$me" = 0 ]; then
		# Not the shell, which may only remember: the folder that we are in now.
		[ "$(env pwd -P)" = "${D:-/}" ] || no "$D changes right now"
		safe . "$B"
	fi
	[ -f "./$B" ] && [ ! -L "./$B" ] || no "$D/$B is no plain file"
	: >"./$B"
	;;
esac
'

wf_mine() { # file : we may write it and its folder without root
	local d=${1%/*}
	[[ $1 == */* ]] || d=.
	[[ -n ${SUDO:-} && -w ${d:-/} ]] && [[ (! -e $1 && ! -L $1) || (-O $1 && -w $1) ]]
}
wf_sh() { # op file args… : WF_SH, as root unless that is not needed
	if wf_mine "$2"; then sh -c "$WF_SH" sh "$@"; else as_root sh -c "$WF_SH" sh "$@"; fi
}
wf_do() { # text op file args… : wf_sh on the action screen, shown as that text
	SHOWN_AS=$1
	[[ -z ${SUDO:-} ]] || wf_mine "$3" || SHOWN_AS="sudo $1"
	shift
	run_shown wf_sh "$@"
}
wf_may() { # file
	if wf_mine "$1" || [[ -z ${SUDO:-} && ${EUID:-0} != 0 ]]; then return 0; fi
	WF_WHY=$(sh -c "$WF_SH" sh may "$1" 2>&1) && return 0
	WF_WHY=${WF_WHY#refused: }
	return 1
}
wf_in() { # file : print it ; 4 = there is none
	# What we can read ourselves needs no root, so nobody can send root elsewhere.
	if [[ -n ${SUDO:-} && -r $1 ]]; then cat -- "$1"; else wf_sh read "$1"; fi
}
wf_get() { # file -> WF_OLD
	local rc=0
	WF_OLD=""
	if [[ ! -e $1 && ! -L $1 && -x ${1%/*}/ ]]; then return 0; fi
	WF_OLD=$(wf_in "$1" && printf x) || rc=$?
	WF_OLD=${WF_OLD%x}
	((rc == 0 || rc == 4)) && return 0
	WF_OLD=""
	if ((CLI_ON || ${ACT_ON:-0})); then
		printf '  %s✖ %s cannot be read: nothing was written%s\n' "$RE" "$1" "$R"
	else toast "$1 cannot be read: nothing was written" "$RE"; fi
	cli_done 1
	return 1
}

wf_stamp() { STAMP="$(date +%Y%m%d-%H%M%S)-$$"; } # one fork, action paths only

wf_new() { # stdin: the new content -> TMPF
	local t=""
	# In memory first: on a full /tmp only some writes fail, and half a file
	# must never replace a system file.
	IFS= read -r -d '' t
	TMPF=$(mktemp "${TMPDIR:-/tmp}/toolbox-file.XXXXXX" 2>/dev/null)
	if [[ -n $TMPF ]] && printf '%s' "$t" 2>/dev/null >"$TMPF" && [[ $(cat -- "$TMPF" && printf x) == "${t}x" ]]; then return 0; fi
	[[ -n $TMPF ]] && rm -f -- "$TMPF"
	TMPF=""
	printf '  %s✖ no temporary file could be written (%s): is the disk full?%s\n' "$RE" "${TMPDIR:-/tmp}" "$R"
	cli_done 1
	return 1
}

wf_there() { [[ -e $1 ]] || { [[ -n ${SUDO:-} ]] && as_root test -e "$1" 2>/dev/null; }; } # file : also in a folder only root may enter

wf_own() { # file -> WF_OWN "mode uid:gid" ("" = not known)
	local l p u g _ i n=0
	WF_OWN=""
	l=$(LC_ALL=C ls -ldnL "$1" 2>/dev/null) || l=$(as_root ls -ldnL "$1" 2>/dev/null)
	read -r p _ u g _ <<<"$l"
	[[ $p == -????????* && $u =~ ^[0-9]+$ && $g =~ ^[0-9]+$ ]] || return 1
	for ((i = 1; i < 10; i++)); do
		n=$((n * 2))
		[[ ${p:i:1} == [rwxst] ]] && n=$((n + 1))
	done
	printf -v WF_OWN '%o %s:%s' "$n" "$u" "$g"
}

wf_save() { # file : copy it to WF_DIR -> WF_MADE ; 1 = it could not be (said)
	local f o rc=0
	WF_MADE=""
	wf_stamp
	f="${WF_DIR:?}/${1##*/}.$STAMP"
	# Written and taken back within one second: never over the first backup.
	while [[ -e $f ]]; do f=$f-2; done
	o="$WF_DIR/.${f##*/}.own"
	wf_own "$1"
	# Only for its owner: a config may hold passwords.
	[[ -d $WF_DIR ]] || mkdir -p "$WF_DIR" 2>/dev/null || rc=1
	if ((rc)); then
		:
	elif [[ -w $WF_DIR ]]; then
		(umask 077 && set -C && wf_in "$1" >"$f" && printf '%s\n' "$WF_OWN" >"$o") || rc=1
	else # root made the folder
		# shellcheck disable=SC2016
		wf_in "$1" | as_root sh -c 'umask 077; set -C; cat >"$1" && printf "%s\n" "$3" >"$2"' sh "$f" "$o" "$WF_OWN"
		[[ ${PIPESTATUS[*]} == "0 0" ]] || rc=1
	fi
	if ((rc)); then
		w_root "$WF_DIR/." rm -f -- "$f" "$o" 2>/dev/null
		printf '  %s✖ %s could not be backed up to %s: nothing was written%s\n' "$RE" "$1" "$WF_DIR" "$R"
		cli_done 1
		return 1
	fi
	WF_MADE=$f
}

wf_set() { # new-content target
	local src=$1 o="" m=644
	if [[ ! -f $1 ]]; then
		cli_done 1
		return 1
	fi
	[[ $1 == "$WF_FTMP" ]] && src=$WF_FROM
	if [[ -n $WF_DIR && $src == "$WF_DIR"/* ]]; then
		o="$WF_DIR/.${src##*/}.own"
		o=$(r_root "$o" cat -- "$o" 2>/dev/null)
		m=${o%% *} o=${o#* }
		if [[ ! $m =~ ^[0-7]{1,3}$ || ! $o =~ ^[0-9]+:[0-9]+$ ]]; then
			m=600 o=""
			[[ -n $GATE ]] || wf_there "$2" || printf '  %sWho could read it is not known any more: only its owner can now.%s\n' "$YE" "$R"
		fi
	fi
	wf_do "write $2" put "$2" "$1" "$m" "$o"
}
wf_rm() { wf_do "rm $1" rm "$1"; }                     # file
wf_mv() { wf_do "mv $1 ${1%/*}/$2" mv "$1" "$2"; } # file new-name
wf_ln() { wf_do "ln -s $1 $2" ln "$2" "$1"; }          # destination link
wf_empty() { wf_do ": > $1" empty "$1"; }              # file

wf_put() { # new-content target
	local r=0
	if [[ ! -f $1 ]]; then
		cli_done 1
		return 1
	fi
	WF_MADE=""
	if [[ $GATE == "" ]] && wf_there "$2"; then
		wf_save "$2" || return 1
	fi
	wf_set "$1" "$2" || r=1
	wf_trim "$2" "$1"
	return $r
}

wf_trim() { # target new-content
	local n k=0 from=""
	[[ $2 == "$WF_FTMP" ]] && from=$WF_FROM
	# After the write, and never the new copy (the clock may be behind the others)
	# or the one that was just put back.
	[[ -n $WF_MADE ]] && for n in $(ls -1r "$WF_DIR" 2>/dev/null); do # names without blanks: ours
		[[ $n == "${1##*/}".[0-9]* && $WF_DIR/$n != "$WF_MADE" && $WF_DIR/$n != "$2" && $WF_DIR/$n != "$from" ]] || continue
		k=$((k + 1))
		((k >= WF_KEEP)) && w_root "$WF_DIR/." rm -f -- "${WF_DIR:?}/${n:?}" "$WF_DIR/.$n.own"
	done
	return 0
}

wf_open() { # backup -> TMPF
	if ! r_root "$1" test -r "$1" 2>/dev/null || ! wf_new < <(r_root "$1" cat -- "$1"); then
		printf '  %s✖ %s cannot be read%s\n' "$RE" "$1" "$R"
		cli_done 1
		TMPF=""
		return 1
	fi
	WF_FROM=$1 WF_FTMP=$TMPF
}

wf_diff() { # old new
	local l n=0 u=0
	printf '\n'
	while IFS= read -r l; do
		# busybox diff knows only the unified form: two header lines, then -old and +new.
		n=$((n + 1))
		((n == 1)) && [[ $l == '--- '* ]] && u=1
		if ((u)); then
			((n > 2)) || continue
			case $l in -*) l="< ${l#-}" ;; +*) l="> ${l#+}" ;; *) continue ;; esac
		fi
		case $l in
		'< '*) printf '  %s- %s%s\n' "$RE" "${l#< }" "$R" ;;
		'> '*) printf '  %s+ %s%s\n' "$GR" "${l#> }" "$R" ;;
		esac
	done < <(if [[ -r $1 && -r $2 ]]; then diff "$1" "$2"; else as_root diff "$1" "$2"; fi 2>/dev/null)
	printf '\n'
}

wf_backups() { # name-glob…
	local n g
	WF_LIST=""
	for n in $(ls -1r "$WF_DIR" 2>/dev/null); do
		# shellcheck disable=SC2053
		for g; do [[ $n == $g && $n != .* ]] && WF_LIST+="${WF_LIST:+|}$n" && break; done
	done
}
