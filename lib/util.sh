#!/usr/bin/env bash
# ============================================================================
#  lib/util.sh — small helpers shared by tools (db, net, ssh, runners, vpn)
#
#  A data library (no UI): sourcing it only defines the functions below; it
#  never draws, reads input or writes files, and it does not need
#  lib/tui.sh, so a tool's --list can use it too.
#
#    ut_tmo SECS CMD…  run CMD (a command or a shell function) with a
#                      watchdog, since macOS has no `timeout`: its status,
#                      or 124 with "timed out after Ns" on stderr when it
#                      had to be killed. stdin is passed through; the
#                      watchdog holds neither stdout nor stderr, so
#                      `x=$(ut_tmo 5 cmd)` returns as soon as cmd ends.
#
#    ut_clip TEXT      put TEXT on the clipboard: clip.exe / pbcopy /
#                      wl-copy / xclip / xsel, else (or when that fails)
#                      OSC 52 to the terminal; UT_CLIPW says where it went
#                      ("clipboard" or "terminal clipboard (OSC 52)"),
#                      status 1 when nothing took it. TUI-only (no fallback).
#
#    ut_cap DIR NAME SECS CMD…  run CMD in the background under ut_tmo: output
#                      in DIR/NAME, errors in NAME.err, exit code in NAME.rc;
#                      the caller waits. ut_rc DIR NAME -> RCN (127 = never
#                      ran). Used by updates and system.
#
#    ut_lock FILE [TRIES]  one writer at a time: 0 when FILE is ours now, 1 when
#                      somebody else has it (after TRIES, a second apart;
#                      default 1 = do not wait), 2 when it cannot be made. A lock
#                      whose owner is gone, or older than UT_LOCK_AGE seconds
#                      (600; a job that may take longer sets it), is taken
#                      over. ut_unlock FILE. Used by fleet and metrics.
#
#    ut_trust_ok FILE RECORD    0 when FILE is what somebody confirmed: its cksum
#                      stands in RECORD. ut_trust_save FILE RECORD confirms it as
#                      it is now (1 = not written). A file that runs commands is
#                      not run after a change from outside until then. It notices a
#                      change; it is no signature. Used by health (custom.conf) and
#                      cli.sh runbook.
#
#    ut_free PATH      BFREE = KB free and BMNT = the mount point of the nearest
#                      existing folder of PATH, "" when unknown; ut_df_read reads
#                      them from the output of `df -kP`. Used by backup and db.
#
#    UT_FLAT_AWK       an awk program (a variable, not a function): any JSON
#                      on stdin -> one "path<TAB>value" line per leaf, the
#                      path dot-joined (runners.0.labels.1.name<TAB>linux).
#                      Strings keep their escapes; control characters
#                      become "?". POSIX awk, no jq. Used by runners (the
#                      GitHub API) and vpn (tailscale status --json):
#                      LC_ALL=C awk "$UT_FLAT_AWK" file
#
#    js_open TOOL      the JSON output of --list --json / --check --json, one
#    js_val KEY VAL…   object per run: {"tool":…,"version":1,…}. js_val adds
#    js_table NAME     top-level values, js_table starts "NAME":[…], js_row
#    js_row KEY VAL…   adds one object to it, js_close ends the document. The
#    js_close          key says the type: "name" string, "pid#" number, "up?"
#                      1/0 -> true/false; an empty value, or one that is not a
#                      number, is null. Fork-free. ut_json STR -> UT_JS is the
#                      escaped, quoted string alone.
#
#    UT_ROWS_AWK       awk functions that read js_* output back, line by line:
#                      ut_row($0) is 1 for a row, 2 for the first line; then
#                      UTT is the tool, UTB the table ("" = the top) and J[key]
#                      the values as text (null = "", control characters = " ");
#                      UTK[1..UTN] are the keys in order, UTS[key] = 1 for a string.
#                      Only for this layout, but linear, also in the awk of
#                      macOS, where UT_FLAT_AWK gets slow on 100 KB. Used by map
#                      and cli.sh find:
#                      LC_ALL=C awk "$UT_ROWS_AWK"'ut_row($0) == 1 { … }' file
#
#  A lone copy of a tool folder (no lib/) defines a one-line fallback that
#  runs CMD without a watchdog (see the tool's header): --list still works,
#  it just cannot give up on a hung command.
#
#  Bash 3.2-safe; BSD and busybox userland.
# ============================================================================

if [[ -n ${_UT_LIB_LOADED:-} ]]; then return 0; fi
_UT_LIB_LOADED=1

ut_cap() { # dir name seconds cmd…
	local f=$1/$2 n=$3
	shift 3
	{
		LC_ALL=C.UTF-8 ut_tmo "$n" "$@" </dev/null >"$f" 2>"$f.err"
		printf '%s\n' "$?" >"$f.rc"
	} 2>/dev/null &
}

ut_rc() { # dir name -> RCN ; saved output without a code counts as 0
	RCN=127
	if [[ -r $1/$2.rc ]]; then read -r RCN <"$1/$2.rc"; elif [[ -r $1/$2 && ! -e $1/$2.err ]]; then RCN=0; fi
	return 0
}

ut_json() { # string -> UT_JS: a JSON string, quotes included
	local s=$1 bs='\' qt='"' c h i
	# Quoted on both sides: bash 5.2 gives "&" and "\" in a replacement a meaning.
	s=${s//"$bs"/"$bs$bs"}
	s=${s//"$qt"/"$bs$qt"}
	if [[ $s == *[[:cntrl:]]* ]]; then
		s=${s//$'\n'/"${bs}n"}
		s=${s//$'\t'/"${bs}t"}
		s=${s//$'\r'/"${bs}r"}
		if [[ $s == *[[:cntrl:]]* ]]; then
			for ((i = 1; i < 32; i++)); do
				printf -v h '%02x' "$i"
				printf -v c "${bs}x$h"
				s=${s//"$c"/"${bs}u00$h"}
			done
		fi
	fi
	UT_JS=$qt$s$qt
}

JS_T=0       # inside a table
JS_N=0       # rows written to it
js_pairs() { # KEY VAL… -> JS_P: "key":value,…
	local k v
	JS_P=""
	while (($# > 1)); do
		k=$1 v=$2
		shift 2
		case $k in
		*\#)
			k=${k%?}
			[[ $v =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?$ ]] || v=null
			;;
		*\?)
			k=${k%?}
			case $v in 1) v=true ;; 0) v=false ;; *) v=null ;; esac
			;;
		*) if [[ -n $v ]]; then ut_json "$v" && v=$UT_JS; else v=null; fi ;;
		esac
		JS_P+="${JS_P:+,}\"$k\":$v"
	done
}

js_open() { # tool
	JS_T=0 JS_N=0
	ut_json "$1"
	printf '{"tool":%s,"version":1' "$UT_JS"
}

js_end_table() {
	((JS_T)) && printf '\n]'
	JS_T=0
}

js_val() { # KEY VAL…
	js_end_table
	js_pairs "$@"
	printf ',%s' "$JS_P"
}

js_table() { # name
	js_end_table
	printf ',\n"%s":[' "$1"
	JS_T=1 JS_N=0
}

js_row() { # KEY VAL…
	js_pairs "$@"
	((JS_N)) && printf ','
	JS_N=1
	printf '\n{%s}' "$JS_P"
}

js_close() {
	js_end_table
	printf '\n}\n'
}

UT_ROWS_AWK='
function ut_text(v,   o, i, c) { # the inside of a JSON string
	if (!index(v, "\\")) return v
	o = ""
	while ((i = index(v, "\\"))) {
		o = o substr(v, 1, i - 1); c = substr(v, i + 1, 1); v = substr(v, i + 2)
		if (c == "u") { v = substr(v, 5); c = " " } else if (c ~ /[bfnrt]/) c = " "
		o = o c
	}
	return o v
}
function ut_row(s,   k, v, top) {
	if (match(s, /^"[^"]*":\[/)) { UTB = substr(s, 2, RLENGTH - 4); return 0 }
	if (substr(s, 1, 1) != "{") return 0
	top = index(s, "{\"tool\":") == 1
	split("", J); split("", UTS); UTN = 0
	s = substr(s, 2)
	while (match(s, /^"[^"]*":/)) {
		k = substr(s, 2, RLENGTH - 3); s = substr(s, RLENGTH + 1)
		if (substr(s, 1, 1) == "\"") {
			if (!match(s, /^"([^"\\]|\\.)*"/)) return 0
			v = ut_text(substr(s, 2, RLENGTH - 2)); UTS[k] = 1
		} else {
			match(s, /^[^,}]*/)
			v = substr(s, 1, RLENGTH)
			if (v == "null") v = ""
		}
		J[k] = v; UTK[++UTN] = k; s = substr(s, RLENGTH + 1); sub(/^,/, "", s)
	}
	if (top) { UTT = J["tool"]; UTB = ""; return 2 }
	return 1
}
'

ut_now() { # -> UT_AT, seconds since 1970 (a fork only before bash 4.2)
	UT_AT=${EPOCHSECONDS:-}
	[[ -n $UT_AT ]] || printf -v UT_AT '%(%s)T' -1 2>/dev/null || UT_AT=$(date +%s)
}

ut_lock() { # file [tries]
	local l=$1 n=${2:-1} p t k=0 gone
	while :; do
		ut_now
		if (set -C && : >"$l") 2>/dev/null; then
			printf '%s %s\n' "$$" "$UT_AT" 2>/dev/null >"$l" && return 0
			rm -f -- "$l" # a full disk: an empty lock would stay for good
			return 2
		fi
		if [[ ! -e $l ]]; then # released just now, or it cannot be made
			((k++ < 20)) && continue
			return 2
		fi
		p="" t="" gone=0
		{ read -r p t <"$l"; } 2>/dev/null
		if [[ -z $p ]]; then # left empty by a crash right after it was made
			[[ -n $(find "$l" -prune -mmin +10 2>/dev/null) ]] && gone=1
		elif [[ $p =~ ^[0-9]+$ ]]; then
			# kill -0 also fails for another user's process. And a number may belong
			# to another program after a restart: hence the age.
			kill -0 "$p" 2>/dev/null || [[ -d /proc/$p ]] || ps -p "$p" >/dev/null 2>&1 || gone=1
			[[ $t =~ ^[0-9]+$ ]] && ((UT_AT - t > ${UT_LOCK_AGE:-600} || t - UT_AT > 600)) && gone=1
		fi
		if ((gone)); then
			# One process at a time may clear it, and only while it is still the same
			# one: a new owner's lock must not go with it.
			if (set -C && : >"$l.take") 2>/dev/null; then # not mkdir: see check-frames.sh
				if [[ $(cat "$l" 2>/dev/null) == "$p${t:+ $t}" ]] && [[ -n $p || -n $(find "$l" -prune -mmin +10 2>/dev/null) ]]; then rm -f -- "$l"; fi
				rm -f -- "$l.take"
				[[ -e $l ]] || continue
				((n > 1)) || return 1 # somebody was faster
			elif [[ -n $(find "$l.take" -prune -mmin +10 2>/dev/null) ]]; then
				rm -f -- "$l.take" 2>/dev/null || return 1 # left by a crash
				continue
			elif [[ ! -w ${l%/*} && $l == */* ]]; then return 1; fi
		fi
		n=$((n - 1))
		((n > 0)) || return 1
		sleep 1
	done
}
ut_unlock() { # file
	local p=""
	{ read -r p _ <"$1"; } 2>/dev/null
	[[ $p == "$$" ]] && rm -f -- "$1"
}

ut_trust_sum() { # file -> UT_SUM ("crc size") ; 1 when unreadable
	local a b _
	UT_SUM=""
	[[ -r $1 ]] || return 1
	read -r a b _ <<EOF
$(cksum <"$1" 2>/dev/null)
EOF
	[[ -n $a ]] && UT_SUM="$a $b"
}

ut_trust_ok() { # file record
	[[ -r $2 ]] && ut_trust_sum "$1" && [[ $UT_SUM == "$(<"$2")" ]]
}

ut_trust_save() { # file record
	ut_trust_sum "$1" || return 1
	[[ -d ${2%/*} ]] || mkdir -p -- "${2%/*}" 2>/dev/null || return 1
	{ printf '%s\n' "$UT_SUM" >"$2"; } 2>/dev/null
}

ut_df_read() { # df -kP on stdin -> BFREE (KB available) BMNT (the mount point), "" when unknown
	# From the right: a device name may hold spaces ("C:/Program Files/Git").
	local line re='[[:space:]]([0-9]+)[[:space:]]+(-|[0-9]+%)[[:space:]]+(/.*)$'
	BFREE="" BMNT=""
	while IFS= read -r line; do
		[[ ${line%$'\r'} =~ $re ]] && BFREE=${BASH_REMATCH[1]} BMNT=${BASH_REMATCH[3]}
	done
	return 0
}

ut_free() { # path -> BFREE BMNT of the nearest existing folder
	local p=$1
	while [[ ! -d $p && $p == /?* ]]; do
		p=${p%/*}
		[[ -z $p ]] && p=/
	done
	ut_df_read <<EOF
$(df -kP "$p" 2>/dev/null)
EOF
}

ut_kids() { # pid -> KIDS, its descendants
	KIDS=$(ps -ef 2>/dev/null | ut_kids_of "$1")
	# No ps, or one that shows no parents (busybox): Linux has them in /proc.
	# "pid (name) state ppid ...", and the name may hold spaces.
	[[ -n $KIDS ]] || KIDS=$(cat /proc/[0-9]*/stat 2>/dev/null | awk '{ p = $1; sub(/^.*\) /, ""); print "-", p, $2 }' | ut_kids_of "$1")
}

ut_kids_of() { # pid : the descendants in a process list on stdin
	# pid and ppid are the first two numbers side by side: a Windows user name
	# may hold spaces, so their column is not fixed.
	awk -v root="$1" '
		{ for (i = 2; i < NF; i++) if ($i ~ /^[0-9]+$/ && $(i + 1) ~ /^[0-9]+$/) { par[$i] = $(i + 1); break } }
		END {
			want[root] = 1
			do {
				more = 0
				for (c in par) if (!(c in want) && (par[c] in want)) { want[c] = 1; more = 1; printf "%s ", c }
			} while (more)
		}'
}

ut_tmo() { # secs cmd... : run with a watchdog (macOS has no timeout); 124 on timeout
	local t=$1 p w rc
	shift
	"$@" 0<&0 &
	p=$!
	# The watchdog must not hold stdout/stderr: a $(…) around ut_tmo would
	# otherwise wait for its sleep to end, i.e. always the full timeout.
	# TERM (the command finished) also ends the sleep. On a timeout the
	# command goes with everything it started: a killed function would leave
	# its docker or curl running.
	# The loop: a TERM that reaches the sleep before its exec is lost.
	(
		IFS=$' \t\n'
		trap 'n=0; while kill "$!" && ((n++ < 5000)); do :; done; exit 0' TERM
		sleep "$t" &
		wait "$!"
		ut_kids "$p"
		kill "$p" $KIDS
	) >/dev/null 2>&1 &
	w=$!
	wait "$p"
	rc=$?
	kill "$w" 2>/dev/null
	wait "$w" 2>/dev/null
	if ((rc == 143)); then
		echo "timed out after ${t}s" >&2
		return 124
	fi
	return $rc
}

ut_clip() { # text -> UT_CLIPW (where it went); 1 when nothing took it
	# A clipboard command when one is there (clip.exe on Windows and WSL,
	# pbcopy, wl-copy under Wayland, xclip or xsel under X11); when none is
	# there or it fails, OSC 52, which the terminal itself puts on the
	# clipboard (works over ssh). UT_CLIP_TTY overrides /dev/tty for tests.
	local -a c=()
	UT_CLIPW=clipboard
	if command -v clip.exe >/dev/null 2>&1; then
		c=(clip.exe)
	elif command -v pbcopy >/dev/null 2>&1; then
		c=(pbcopy)
	elif [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v wl-copy >/dev/null 2>&1; then
		c=(wl-copy)
	elif [[ -n ${DISPLAY:-} ]] && command -v xclip >/dev/null 2>&1; then
		c=(xclip -selection clipboard)
	elif [[ -n ${DISPLAY:-} ]] && command -v xsel >/dev/null 2>&1; then
		c=(xsel -b -i)
	fi
	if ((${#c[@]})) && printf '%s' "$1" | "${c[@]}" 2>/dev/null; then
		return 0
	fi
	command -v base64 >/dev/null 2>&1 || return 1
	UT_CLIPW="terminal clipboard (OSC 52)"
	{ printf '\e]52;c;%s\a' "$(printf '%s' "$1" | base64 | tr -d '\r\n')" >"${UT_CLIP_TTY:-/dev/tty}"; } 2>/dev/null
}

# Any JSON -> "path<TAB>value" lines. POSIX awk; it holds the whole input
# in memory, so it is meant for API answers, not for big files.
UT_FLAT_AWK='
function after() { if (d > 0) { if (typ[d] == "o") want[d] = 1; else key[d]++ } }
function emit(v,   i, path) {
	path = ""
	for (i = 1; i <= d; i++) path = path (i > 1 ? "." : "") key[i]
	gsub(/[\001-\037\177]/, "?", v)
	print path "\t" v
	after()
}
{ s = s $0 "\n" }
END {
	n = length(s); p = 1; d = 0
	while (p <= n) {
		c = substr(s, p, 1)
		if (c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," || c == ":") { p++; continue }
		if (c == "{") { d++; typ[d] = "o"; key[d] = ""; want[d] = 1; p++; continue }
		if (c == "[") { d++; typ[d] = "a"; key[d] = 0; p++; continue }
		if (c == "}" || c == "]") { d--; p++; after(); continue }
		if (c == "\"") {
			q = p + 1; v = ""
			while (q <= n) {
				ch = substr(s, q, 1)
				if (ch == "\\") { v = v substr(s, q, 2); q += 2; continue }
				if (ch == "\"") break
				v = v ch; q++
			}
			p = q + 1
			if (d > 0 && typ[d] == "o" && want[d]) { key[d] = v; want[d] = 0; continue }
			emit(v); continue
		}
		q = p
		while (q <= n && index(" \t\r\n,}]", substr(s, q, 1)) == 0) q++
		emit(substr(s, p, q - p)); p = q
	}
}
'
