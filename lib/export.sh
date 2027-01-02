#!/usr/bin/env bash
# ============================================================================
#  lib/export.sh — the user's own settings as one archive, and back
#
#  The body of `cli.sh export` and `cli.sh import`. It uses lib/tui.sh (gate,
#  questions, act_mask, the temporary folder) and cli.sh (ROOT, cli_gate);
#  sourcing it only defines functions.
#
#    EX_SPEC         the allow-list: every file that may be in an archive, for
#                    both directions. A new git-ignored .conf goes here or in
#                    EX_NOT; check.sh fails when it is in neither.
#    ex_export ARG…  write the archive
#    ex_import ARG…  take one in. The archive is treated as hostile: it is
#                    checked as a whole before anything is written, and each
#                    file is shown and asked for.
#
#  Exit codes of both: 0 ok, 1 failed, 2 wrong use or an archive that is refused.
# ============================================================================

if [[ -n ${_EXPORT_LIB_LOADED:-} ]]; then return 0; fi
_EXPORT_LIB_LOADED=1

EX_SPEC=" settings.conf hosts.conf \
tools/backup/jobs.conf tools/db/connections.conf tools/db/queries.conf tools/db/checks.conf \
tools/disk/bookmarks.conf tools/disk/caches.local.conf tools/disk/excludes.conf tools/disk/rules.conf \
tools/firewall/presets.conf tools/git/roots.conf tools/health/checks.conf \
tools/health/custom.conf tools/hosts/profiles/index.conf tools/logs/searches.conf tools/logs/incidents.conf \
tools/logs/watch.conf tools/net/net.conf tools/net/watch.conf tools/ports/watch.conf tools/ports/baseline.conf tools/proc/watch.conf \
tools/runners/runners.conf tools/runners/targets.conf tools/secrets/roots.conf tools/services/watch.conf tools/ssh/tunnels.conf tools/ssl/roots.conf "
# Never exported: secrets, state, and two files of the ssl tool nothing reads any more.
EX_NOT=" notify.conf tools/fleet/state.conf tools/net/state.conf tools/ports/state.conf tools/ssh/facts.conf tools/ssl/hosts.conf tools/ssl/paths.conf "
EX_MAX=67108864      # bytes an archive may unpack to
EX_MAX_FILE=1048576  # bytes of one file; EX_MAX_HOSTS for a hosts profile
EX_MAX_HOSTS=16777216
EX_MAX_N=500 # files
EX_KEEP=10   # imports whose replaced files are kept
EX_LINES=400 # lines shown per file

ex_usage() {
	cat <<'EOT'
Usage: ./cli.sh export FILE.tar.gz [--yes]
       ./cli.sh import FILE.tar.gz [--yes]

export writes your own settings into one file that only you can read: theme,
hosts.conf, backup jobs, database connections and queries, watch lists, checks,
searches, presets, tunnels, bookmarks, hosts profiles. Never state, logs, backups or
keys, and not notify.conf (web addresses and tokens): add those channels again
with "notify add".

import shows what each file would change and asks for each one. What it replaces is
kept in state/replaced (the last 10 imports). Commands in a file (health
checks, backup hooks) are listed; importing does not confirm them.

  --yes      export: replace FILE; import: take every file without asking
  --dry-run  show it and write nothing
EOT
}

ex_err() { # text : to stderr, safe for the terminal
	local m
	ctl_clean m "$1"
	printf 'cli: %s\n' "$m" >&2
}

ex_allowed() { # name in an archive
	[[ $1 =~ ^tools/hosts/profiles/[A-Za-z0-9_][A-Za-z0-9._-]*\.hosts$ ]] && return 0
	[[ $1 != *[[:space:]]* && $EX_SPEC == *" $1 "* ]]
}

ex_linked() { # path below ROOT : 0 when it, or a folder on the way, is a link
	local p=$ROOT rest=$1/ s
	while [[ -n $rest ]]; do
		s=${rest%%/*}
		rest=${rest#*/}
		p+=/$s
		[[ -L $p ]] && return 0
	done
	return 1
}

ex_start() { # program… : they are there; the temporary folder, and its removal
	local p
	for p; do
		command -v "$p" >/dev/null 2>&1 && continue
		ex_err "this needs $p"
		return 1
	done
	EX_TMP=""
	trap '[[ -z $EX_TMP ]] || rm -f -- "$EX_TMP"; bg_cleanup' EXIT
	trap 'exit 130' INT TERM HUP
	umask 077
	bg_dir && return 0
	ex_err "cannot make a temporary folder"
	return 1
}

ex_secret() { # file : 0 when a line looks like it holds a secret
	local l
	while IFS= read -r l || [[ -n $l ]]; do
		[[ $l == \#* && $l != "#~ "* ]] && continue # "#~ " is a line that is switched off
		[[ $l == *'***'* ]] && continue
		act_mask "$l"
		[[ $ACT_AM == *'***'* || $ACT_AM == "(not recorded"* ]] && return 0
	done <"$1"
	return 1
}

ex_unpack() { # archive -> $BG_DIR/in, EX_F (its files) ; 1 = refused, EX_ERR says why
	local tar="$BG_DIR/tar" in="$BG_DIR/in" l n=0 st
	EX_F=() EX_ERR=""
	# Unpacked once, and no further than the limit: the rest reads this copy only.
	gzip -dc <"$1" 2>/dev/null | head -c $((EX_MAX + 1)) >"$tar"
	st=("${PIPESTATUS[@]}")
	EX_ERR="it unpacks to more than $((EX_MAX / 1048576)) MB"
	(($(wc -c <"$tar") <= EX_MAX)) || return 1
	EX_ERR="the temporary folder is full"
	((st[1] == 0)) || return 1
	EX_ERR="it is not a complete .tar.gz"
	((st[0] == 0)) || return 1
	# bsdtar would open a second layer of gzip, or another format, by itself.
	EX_ERR="it is not a .tar.gz made by export"
	[[ $(head -c 262 <"$tar" | LC_ALL=C tail -c 5 | tr -d '\000') == ustar ]] || return 1
	LC_ALL=C tar -tf - <"$tar" >"$BG_DIR/names" 2>"$BG_DIR/said" &&
		LC_ALL=C tar -tvf - <"$tar" >"$BG_DIR/types" 2>/dev/null || return 1
	# busybox lists such a name without its ".." or "/", and says so.
	EX_ERR="a path in it leaves its folder"
	! grep -qi 'removing' "$BG_DIR/said" || return 1
	while IFS= read -r l || [[ -n $l ]]; do
		EX_ERR="it holds more than $EX_MAX_N files"
		((${#EX_F[@]} < EX_MAX_N)) || return 1
		EX_ERR="\"${l:0:120}\" is not a settings file of the toolbox"
		ex_allowed "$l" || return 1
		EX_ERR="\"$l\" is in it twice"
		[[ " ${EX_F[*]:-} " != *" $l "* ]] || return 1
		EX_F+=("$l")
	done <"$BG_DIR/names"
	EX_ERR="it is empty"
	((${#EX_F[@]})) || return 1
	# Plain files only. busybox lists a hard link as a file, with its target behind it.
	EX_ERR="it holds a link or something else that is no plain file"
	while IFS= read -r l || [[ -n $l ]]; do
		[[ $l == -* && $l != *" -> "* && $l != *" link to "* ]] || return 1
		n=$((n + 1))
	done <"$BG_DIR/types"
	((n == ${#EX_F[@]})) || return 1
	mkdir "$in" || return 1
	# ulimit (not on Git Bash): a sparse member can claim any size.
	(ulimit -f $((EX_MAX_HOSTS / 1024 + 1)); cd "$in" && tar -xof -) <"$tar" >/dev/null 2>&1 || {
		EX_ERR="it cannot be unpacked"
		return 1
	}
	# What arrived, not what the list said.
	[[ -z $(find "$in" ! -type d \( ! -type f -o -links +1 \)) ]] || return 1
	EX_ERR="a file in it is too big"
	[[ -z $(find "$in" -type f \( -size +${EX_MAX_HOSTS}c -o ! -name '*.hosts' -size +${EX_MAX_FILE}c \)) ]] || return 1
	EX_ERR="its files are not what its list says"
	(($(find "$in" -type f | wc -l) == ${#EX_F[@]})) || return 1
	for l in "${EX_F[@]}"; do [[ -f $in/$l && -r $in/$l ]] || return 1; done
	# The tools print what these files hold: no escape sequence may arrive in one.
	EX_ERR="a file in it holds control characters"
	(($(cd "$in" && cat -- "${EX_F[@]}" | LC_ALL=C tr -dc '\000-\010\013\014\016-\037\177' | wc -c) == 0)) || return 1
	EX_ERR=""
}

ex_args() { # arg… -> EX_ARG, EX_YES ; 1 = help was shown, 2 = wrong use
	EX_ARG="" EX_YES=0
	while (($#)); do
		case $1 in
		-h | --help)
			ex_usage
			return 1
			;;
		--yes | -y) EX_YES=1 ;;
		*)
			if [[ -z $1 || $1 == -* || -n $EX_ARG ]]; then
				ex_usage >&2
				return 2
			fi
			EX_ARG=$1
			;;
		esac
		shift
	done
	[[ -n $EX_ARG ]] && return 0
	ex_usage >&2
	return 2
}

# --- export -------------------------------------------------------------------
ex_export() {
	local f out tmp rc old=0
	local -a files=() secret=()
	ex_args "$@" || {
		rc=$?
		((rc == 1)) && return 0
		return $rc
	}
	out=$EX_ARG
	if [[ -L $out || (-e $out && ! -f $out) ]]; then
		ex_err "$out is no plain file"
		return 2
	fi
	[[ $out == */* ]] && tmp=${out%/*}/ || tmp=.
	if [[ ! -d $tmp ]]; then
		ex_err "there is no folder $tmp"
		return 1
	fi
	ex_start tar gzip || return 1
	printf '\n  Files to export:\n\n'
	for f in $EX_SPEC "$ROOT"/tools/hosts/profiles/*.hosts; do
		f=${f#"$ROOT/"}
		[[ -e $ROOT/$f || -L $ROOT/$f ]] || continue
		if ex_linked "$f" || [[ ! -f $ROOT/$f ]]; then
			printf '    %-36s left out: a link, or no plain file\n' "$f"
			continue
		fi
		if ! ex_allowed "$f"; then
			ctl_clean f "$f"
			printf '    %s  left out: its name\n' "$f"
			continue
		fi
		[[ -s $ROOT/$f || ! -r $ROOT/$f ]] || continue
		if ! mkdir -p "$BG_DIR/out/${f%"${f##*/}"}" || ! cat -- "$ROOT/$f" >"$BG_DIR/out/$f"; then
			ex_err "$f cannot be read: nothing was exported"
			return 1
		fi
		files+=("$f")
		printf '    %s\n' "$f"
		# A hosts profile has addresses and names only.
		[[ $f == *.hosts ]] || ! ex_secret "$BG_DIR/out/$f" || secret+=("$f")
	done
	if ((${#files[@]} == 0)); then
		printf '    none\n\n'
		ex_err "there are no settings to export yet"
		return 1
	fi
	[[ -e $ROOT/notify.conf ]] && printf '\n  Left out: notify.conf, it holds web addresses and tokens. Add the channels again\n  on the other machine: toolbox notify add NAME KIND\n'
	if ((${#secret[@]})); then
		printf '\n  These may hold a password or a token, and the archive is not encrypted:\n'
		printf '    %s\n' "${secret[@]}"
	fi
	printf '\n'
	cli_gate "write $out" || {
		cli_gate_rc
		return
	}
	[[ -e $out ]] && old=1
	if ((old && !EX_YES)); then
		if [[ ! -t 0 ]]; then
			ex_err "$out exists; add --yes to replace it"
			return 2
		fi
		confirm_yes "  $out exists. Replace it? [y/N] " || return 1
	fi
	# COPYFILE_DISABLE: no ._ files from macOS. Read back before it gets its name.
	if ! EX_TMP=$(mktemp "$out.XXXXXX" 2>/dev/null); then
		ex_err "cannot write $out"
		return 1
	fi
	if ! (cd "$BG_DIR/out" && COPYFILE_DISABLE=1 tar -cf - "${files[@]}") >"$BG_DIR/made" || ! gzip -c <"$BG_DIR/made" >"$EX_TMP" ||
		! ex_unpack "$EX_TMP"; then
		ex_err "nothing was exported${EX_ERR:+: $EX_ERR}"
		return 1
	fi
	if ! mv -f -- "$EX_TMP" "$out"; then
		ex_err "cannot write $out"
		return 1
	fi
	EX_TMP=""
	act_log 0 "export ${#files[@]} files to $out"
	printf '  Written: %s (%s files, readable by you only).\n  There: toolbox import FILE\n\n' "$out" "${#files[@]}"
}

# --- import -------------------------------------------------------------------
ex_plain() { # stdin -> stdout, without what ctl_clean and act_mask let through:
	# two-byte control characters, and invisible or reordering ones (as rb_hidden).
	LC_ALL=C sed -e $'s/\xc2[\x80-\x9f\xad]/?/g' -e $'s/\xe2\x80[\x8b-\x8f\xa8-\xae]/?/g' \
		-e $'s/\xe2\x81[\xa0-\xaf]/?/g' -e $'s/\xef\xbb\xbf/?/g'
}

ex_show() { # name old-file new-file : what changes, as - and + lines ; 1 = it could not be shown
	local l m n=0 k=0 plain=0 max=$EX_LINES
	# Nobody can say yes to a line that is masked or left out: what may run is shown as
	# it is, and before a question all of it.
	case $1 in *.hosts | */custom.conf | */jobs.conf | */caches.local.conf | */queries.conf | */checks.conf) plain=1 ;; esac
	((EX_YES)) || [[ $GATE == dry ]] || max=1000000000
	# -u: busybox knows no other form. Its first two lines name the files.
	while IFS= read -r l; do
		k=$((k + 1))
		((k > 2)) || continue
		case $l in -*) m=- ;; +*) m=+ ;; *) continue ;; esac
		n=$((n + 1))
		((n <= max)) || continue
		l=${l#?}
		if ((plain)) && [[ $m == + ]]; then
			ctl_clean ACT_AM "$l"
		else
			act_mask "$l"
			((${#l} > 2000)) && ACT_AM+=" (a line of ${#l} characters)"
		fi
		printf '    %s %s\n' "$m" "$ACT_AM"
	done < <(LC_ALL=C diff -a -u "$2" "$3" 2>/dev/null | ex_plain)
	((n <= max)) || printf '    … and %s more lines (without --yes all are shown)\n' $((n - max))
	((n))
}

ex_commands() { # name file : the commands in it, and when they would run
	local l a k t n=0 why=""
	case $1 in
	tools/health/custom.conf) why="health runs none of them until you confirm the file: toolbox health --trust" ;;
	tools/backup/jobs.conf) why="A job with one that is new here does not run until you confirm it: toolbox backup --trust" ;;
	tools/disk/caches.local.conf) why="They run when you clean that cache" ;;
	tools/db/checks.conf)
		printf '\n    It holds queries that run as checks: none runs until A on the QUERIES sheet of db confirms them.\n'
		return 0
		;;
	tools/db/queries.conf)
		printf '\n    It holds queries: each runs only when you run it, so read one first.\n'
		return 0
		;;
	settings.conf)
		a=$(grep '^prod=' "$ROOT/settings.conf" 2>/dev/null | tail -n 1) # the last one counts
		[[ -n $a && $a != "$(grep '^prod=' "$2" | tail -n 1)" ]] &&
			printf '\n    This changes which machines count as production (prod=).\n'
		return 0
		;;
	*) return 0 ;;
	esac
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		case $1 in
		*/custom.conf)
			l=${l#"${l%%[![:space:]]*}"}
			l=${l#"#~ "}
			IFS='|' read -r a k _ _ _ t <<<"$l"
			k=${k//[[:space:]]/}
			[[ $k == cmd || $k == notify ]] || continue
			;;
		*/jobs.conf)
			IFS='|' read -r a _ _ _ _ _ _ t <<<"$l"
			[[ $t == *pre=* || $t == *post=* || $t == *drill_query=* ]] || continue
			;;
		*)
			IFS='|' read -r a _ _ _ _ t <<<"$l"
			[[ $t == *cmd:* ]] || continue
			;;
		esac
		[[ $a != \#* ]] || continue
		((n++)) || printf '\n    It holds commands:\n'
		ctl_clean l "$a: $t" # not act_mask: see ex_show
		printf '      %s\n' "$l"
	done < <(ex_plain <"$2")
	((n == 0)) || printf '    %s.\n' "$why"
}

ex_hooks() { # new jobs.conf : hooks, copy targets, encryption keys and logins that are new here wait for `backup --trust` (bk_unc_load there)
	local m=$ROOT/tools/backup/state/hooks.unconfirmed
	grep -Eq '(pre|post|drill_query|copy|encrypt|password)=' "$1" || return 0
	ex_linked tools/backup/state/hooks.unconfirmed && return 1
	# An older one stays: what came with that import is not confirmed yet either.
	[[ ! -e $m ]] || return 0
	[[ -d ${m%/*} ]] || { mkdir "${m%/*}" && own_like "${m%/*}"; } || return 1
	# What it lists may run: the hooks that were here before.
	{
		printf '# imported hooks wait for: toolbox backup --trust. Until then only these run:\n'
		[[ ! -e $ROOT/tools/backup/jobs.conf ]] || tr -d '\r' <"$ROOT/tools/backup/jobs.conf" |
			sed '/^[[:space:]]*#/d' | cut -d'|' -f8 | tr ';' '\n' | sed -n -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*pre=//p' -e 's/^[[:space:]]*post=//p' -e 's/^[[:space:]]*\(drill_query=\)/\1/p'
		[[ ! -e $ROOT/tools/backup/jobs.conf ]] || tr -d '\r' <"$ROOT/tools/backup/jobs.conf" |
			sed '/^[[:space:]]*#/d' | cut -s -d'|' -f9- | tr '|' '\n' | sed -n -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*\(copy=\)/\1/p' -e 's/^[[:space:]]*\(encrypt=\)/\1/p'
		# A password file counts together with the server it is sent to and the CA that vouches for it.
		[[ ! -e $ROOT/tools/backup/jobs.conf ]] || tr -d '\r' <"$ROOT/tools/backup/jobs.conf" | LC_ALL=C awk -F '|' '
			/^[[:space:]]*#/ { next }
			{
				p = c = ""
				for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i)
				for (i = 9; i <= NF; i++) { if (index($i, "password=") == 1) p = substr($i, 10); if (index($i, "ca=") == 1) c = substr($i, 4) }
				if (p != "") print "login=" $3 " " p (c == "" ? "" : " ca=" c)
			}'
	} >"$m" && own_like "$m"
}

ex_put() { # name new-file : keep the old one, then replace it whole ; 1 = EX_ERR
	local t="$ROOT/$1" b="$EX_BAK/$1" trust="$ROOT/tools/health/state/custom.trust"
	EX_ERR="what it replaces could not be kept in state/replaced"
	if [[ -e $t ]]; then
		! ex_linked state/replaced && state_dir && mkdir -p "${b%/*}" && cat -- "$t" >"$b" || return 1
		own_like -R "$ROOT/state/replaced"
	fi
	EX_ERR="it could not be written"
	if [[ $1 == tools/hosts/profiles/* && ! -d $ROOT/tools/hosts/profiles ]]; then
		mkdir "$ROOT/tools/hosts/profiles" || return 1
		own_like "$ROOT/tools/hosts/profiles"
	fi
	EX_TMP=$(mktemp "$t.tmp.XXXXXX" 2>/dev/null) || return 1
	# The mode of the file it replaces stays. A new one is for this account only, but
	# the theme is read by everyone who uses this toolbox.
	if { [[ ! -e $t ]] || cp -p -- "$t" "$EX_TMP"; } && cat -- "$2" >"$EX_TMP" &&
		{ [[ $1 != settings.conf || -e $t ]] || chmod "$EX_MODE" "$EX_TMP"; } &&
		{ [[ -e $t ]] || own_like "$EX_TMP"; }; then
		# health must ask again, whatever was confirmed before.
		if { [[ $1 != tools/health/custom.conf ]] || rm -f -- "$trust"; } &&
			{ [[ $1 != tools/backup/jobs.conf ]] || ex_hooks "$2"; }; then
			! ex_linked "$1" && mv -f -- "$EX_TMP" "$t" && EX_TMP="" && return 0
		fi
	fi
	rm -f -- "$EX_TMP"
	EX_TMP=""
	return 1
}

ex_import() {
	local f t rc=0 n=0 same=0 left=0 i
	local -a old=()
	ex_args "$@" || {
		rc=$?
		((rc == 1)) && return 0
		return $rc
	}
	if [[ ! -f $EX_ARG || ! -r $EX_ARG ]]; then
		ex_err "cannot read $EX_ARG"
		return 2
	fi
	load_settings
	[[ $GATE != ro ]] || {
		cli_gate "import $EX_ARG"
		return 1
	}
	if ((!EX_YES)) && [[ $GATE != dry && ! -t 0 ]]; then
		ex_err "without a terminal nobody can answer: look with --dry-run, then add --yes"
		return 2
	fi
	printf -v EX_MODE '%o' $((0666 & ~$(umask)))
	ex_start tar gzip diff cmp || return 1
	if ! ex_unpack "$EX_ARG"; then
		ex_err "$EX_ARG is refused: $EX_ERR. Nothing was written"
		return 2
	fi
	printf '\n  Files in the archive:\n\n'
	printf '    %s\n' "${EX_F[@]}"
	EX_BAK=$ROOT/state/replaced/$(date +%Y%m%d-%H%M%S)-$$
	for f in "${EX_F[@]}"; do
		t=$ROOT/$f
		printf '\n  %s' "$f"
		i=${f%/*}
		[[ $i != tools/hosts/profiles ]] || i=tools/hosts
		if [[ $f == */* && ! -d $ROOT/$i ]]; then
			printf ': skipped, there is no %s here\n' "$i"
			left=$((left + 1))
			continue
		fi
		if ex_linked "$f" || [[ -e $t && ! (-f $t && -r $t) ]]; then
			printf ': not imported, the file here is a link or cannot be read\n'
			rc=1
			continue
		fi
		if [[ -e $t ]] && cmp -s -- "$t" "$BG_DIR/in/$f"; then
			printf ': the same, nothing to do\n'
			same=$((same + 1))
			continue
		fi
		if [[ -e $t ]]; then
			printf ': changes\n\n'
			i=$t
		else
			printf ': new\n\n'
			i=/dev/null
		fi
		if ! ex_show "$f" "$i" "$BG_DIR/in/$f"; then
			ex_err "$f was not imported: its changes cannot be shown"
			rc=1
			continue
		fi
		ex_commands "$f" "$BG_DIR/in/$f"
		printf '\n'
		gate "import $f" || continue
		if ((!EX_YES)) && ! confirm_yes "  Import $f? [y/N] "; then
			left=$((left + 1))
			continue
		fi
		if ex_put "$f" "$BG_DIR/in/$f"; then
			act_log 0 "import $f"
			printf '  Imported %s\n' "$f"
			n=$((n + 1))
		else
			act_log 1 "import $f"
			ex_err "$f was not imported: $EX_ERR"
			rc=1
		fi
	done
	printf '\n  %s imported, %s the same, %s skipped.\n' "$n" "$same" "$left"
	if [[ -d $EX_BAK ]]; then
		printf '  What was replaced is in %s\n' "$EX_BAK"
		old=("${EX_BAK%/*}"/[0-9]*-[0-9]*-[0-9]*)
		for ((i = 0; i < ${#old[@]} - EX_KEEP; i++)); do
			[[ ${old[$i]} == "$EX_BAK" ]] || rm -rf -- "${old[$i]:?}"
		done
	fi
	printf '\n'
	return $rc
}
