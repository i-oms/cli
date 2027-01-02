#!/usr/bin/env bash
# ============================================================================
#  FLEET MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  The health of every machine in hosts.conf, asked over SSH.
#  Keys   ↑↓ / j k  move     Enter  open the toolbox on that machine
#         c check this host   R check all (all shown while a search is on)
#         a add a host   e edit its tags and note   d take it off the list
#         r reload the list   / find (also tag:web)   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   the hosts and their last known state; contacts nobody
#         --list --json the same as JSON
#         --check [NAME | tag:TAG]…  ask them now; problems, exit 0-3
#         -h / --help  this
#  Env    FLEET_TMO=90 seconds one host may take   FLEET_STATE=FILE
#         TOOLBOX_HOSTS=FILE instead of hosts.conf
#  Needs  ssh with a key or an agent: a check never asks for a password
#  Config hosts.conf (name|tags|note) in the toolbox folder; for tag:TAG also
#         "# tags:" lines in ~/.ssh/config; the last results in state.conf here
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Fleet Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (a `$(cd "$(dirname …)" && pwd)` costs
# two forks on every start, about a second each on a busy Windows host).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]] && SCRIPT_DIR=.
[[ -n $SCRIPT_DIR ]] || SCRIPT_DIR=/
# Only when the way back exists: from a deleted or closed starting folder the
# shell could not return, so the path is then used as written.
if [[ -d $PWD && -x $PWD ]] && CDPATH='' cd -- "$SCRIPT_DIR" 2>/dev/null; then
	SCRIPT_DIR=$PWD
	CDPATH='' cd -- "$OLDPWD" 2>/dev/null
elif [[ $SCRIPT_DIR != /* ]]; then
	SCRIPT_DIR=$PWD/$SCRIPT_DIR
fi
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
ROOT_DIR="${SCRIPT_DIR%/*/*}"
HOSTS_CONF=${TOOLBOX_HOSTS:-"$ROOT_DIR/hosts.conf"}
STATE_FILE=${FLEET_STATE:-"${SCRIPT_DIR}/state.conf"}
SSH_CONF="${HOME:-}/.ssh/config" # read for its "# tags:" comments and host names, never written
TMO=${FLEET_TMO:-90}
[[ $TMO =~ ^[1-9][0-9]{0,3}$ ]] || TMO=90

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
for _l in util check sshkeys fleet; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=1
SHEET=0
SEL_MEM=(0)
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
TUI_NAME="Fleet Manager"
SUBTITLE="your machines over SSH"
SHEET_FULL=(HOSTS)
SHEET_ABBR=(HOST)
SHEET_COUNTED=(1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()
LOADED=1
JOB="" # check
ASKED=()
BUSY_MSG=""
CNT=(0)

# FL_NAME holds the machines of hosts.conf (FL_SRC empty), then those that only a
# tag in ~/.ssh/config names (FL_SRC "ssh"): these are shown and asked only when
# their tag is asked for.
# Per host of FL_NAME, from state.conf: its state (ok warn crit unknown down,
# "" = never asked), when it was asked and when it last answered (epoch), its
# system, the counts and what is wrong ("level<US>text" lines)
H_ST=() H_AT=() H_SEEN=() H_SYS=() H_NC=() H_NW=() H_NU=() H_NO=() H_TXT=() H_F=()
US=$'\037'
NOW0=0 # epoch when SECONDS was 0
if [[ -n ${EPOCHSECONDS:-} ]]; then NOW0=$((EPOCHSECONDS - SECONDS)); else NOW0=$(($(date +%s) - SECONDS)); fi

# --- Data --------------------------------------------------------------------
load_hosts() { # hosts.conf, the tags of ~/.ssh/config and the last results
	local i
	fl_load "$HOSTS_CONF"
	fl_ssh "$SSH_CONF"
	H_ST=() H_AT=() H_SEEN=() H_SYS=() H_NC=() H_NW=() H_NU=() H_NO=() H_TXT=() H_F=()
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		H_ST+=("") H_AT+=("") H_SEEN+=("") H_SYS+=("") H_NC+=(0) H_NW+=(0) H_NU+=(0) H_NO+=(0) H_TXT+=("") H_F+=("")
	done
	[[ -r $STATE_FILE ]] && res_apply <"$STATE_FILE"
	return 0
}

host_idx() { # name -> HI ; 1 when it is not on the list
	for ((HI = 0; HI < ${#FL_NAME[@]}; HI++)); do [[ ${FL_NAME[$HI]} == "$1" ]] && return 0; done
	return 1
}

on_list() { host_idx "$1" && [[ -z ${FL_SRC[$HI]} ]]; } # name : 0 when hosts.conf has it

cnt() { # array index text : a count a machine sent; "08" or a word is 0
	[[ $3 =~ ^(0|[1-9][0-9]{0,8})$ ]] && eval "$1[$2]=$3" || eval "$1[$2]=0"
}

# H|name|state|asked|answered|crit|warn|unknown|ok|system|text and F|name|level|text
res_apply() { # stdin -> H_*
	local k n a b c d e f g h t i=-1
	while IFS='|' read -r k n a b c d e f g h t || [[ -n $k ]]; do
		case $k in
		H)
			i=-1
			host_idx "$n" || continue
			i=$HI
			case $a in ok | warn | crit | unknown | down) ;; *) a=unknown ;; esac
			H_ST[i]=$a H_F[i]="" H_SYS[i]=${h:-${H_SYS[$i]}} H_TXT[i]=$t
			[[ $b =~ ^[1-9][0-9]{0,11}$ ]] && H_AT[i]=$b
			[[ $c =~ ^[1-9][0-9]{0,11}$ ]] && H_SEEN[i]=$c # no answer: the last contact stays
			cnt H_NC "$i" "$d"
			cnt H_NW "$i" "$e"
			cnt H_NU "$i" "$f"
			cnt H_NO "$i" "$g"
			;;
		F) ((i >= 0)) && [[ ${FL_NAME[$i]} == "$n" ]] && H_F[i]+="$a$US$b"$'\n' ;;
		esac
	done
	return 0
}

save_state() { # [name to forget] : H_* -> state.conf ; the rows of hosts that are not on this list stay
	local i l k n bad=0 tmp="$STATE_FILE.tmp.$$"
	{
		if [[ -r $STATE_FILE ]]; then
			while IFS= read -r l; do
				IFS='|' read -r k n _ <<<"$l"
				[[ $n == "${1:-}" ]] || host_idx "$n" || printf '%s\n' "$l" || bad=1
			done <"$STATE_FILE"
		fi
		for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
			[[ -n ${H_ST[$i]} ]] || continue
			printf 'H|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${FL_NAME[$i]}" "${H_ST[$i]}" "${H_AT[$i]}" "${H_SEEN[$i]}" \
				"${H_NC[$i]}" "${H_NW[$i]}" "${H_NU[$i]}" "${H_NO[$i]}" "${H_SYS[$i]}" "${H_TXT[$i]}" || bad=1
			while IFS= read -r l; do
				[[ -z $l ]] || printf 'F|%s|%s|%s\n' "${FL_NAME[$i]}" "${l%%"$US"*}" "${l#*"$US"}" || bad=1
			done <<<"${H_F[$i]}"
		done
		: # the loop's last status is not the write's
		((!bad)) # a full disk must not cost the old file
	} 2>/dev/null >"$tmp" && mv -f -- "$tmp" "$STATE_FILE" 2>/dev/null || rm -f -- "$tmp" 2>/dev/null
}

# health --check --json, flattened -> one S| line and an F| line per problem
# shellcheck disable=SC2016
PARSE_AWK='
BEGIN { FS = "\t" }
{
	v = substr($0, length($1) + 2)
	if (v == "null") v = ""
	gsub(/\302[\200-\237]/, "", v) # control characters in UTF-8
	gsub(/\\"/, "\"", v); gsub(/\\\\/, "\\", v); gsub(/\|/, "!", v)
	if ($1 !~ /^findings\./) { top[$1] = v; next }
	split($1, p, ".")
	if (p[2] + 1 > n) n = p[2] + 1
	f[p[2] "." p[3]] = v
}
END {
	if (top["tool"] != "health" || top["result"] == "") exit
	print "S|" top["result"] "|" top["critical"] "|" top["warnings"] "|" top["unknown"] "|" top["ok"] "|" top["system"]
	split("critical warn unknown", lv, " ")
	for (l = 1; l <= 3; l++) for (i = 0; i < n; i++) {
		if (f[i ".state"] != lv[l] || f[i ".muted"] == "true") continue
		t = f[i ".text"]; m = f[i ".note"]
		if (t == "") { t = m; m = "" }
		print "F|" (l == 1 ? "crit" : lv[l]) "|" f[i ".check"] (f[i ".instance"] == "" ? "" : " " f[i ".instance"]) ": " t (m == "" ? "" : " (" m ")")
	}
}'

check_one() { # name file : ask one host -> H| and F| lines in the file
	local h=$1 o=$2 rc k a b c d e s why="" txt="" fs="" nf=0 now
	TOOLBOX_RT_BATCH=1 ut_tmo "$TMO" bash "$ROOT_DIR/cli.sh" "@$h" health --check --json </dev/null >"$o.out" 2>"$o.err"
	rc=$?
	now=${EPOCHSECONDS:-$(date +%s)}
	# A login script there may print something first.
	LC_ALL=C sed -n '/^{"tool":/,$p' "$o.out" 2>/dev/null | LC_ALL=C awk "$UT_FLAT_AWK" 2>/dev/null | LC_ALL=C awk "$PARSE_AWK" >"$o.p"
	k=""
	while IFS='|' read -r k a b c d e s; do
		case $k in
		S)
			case $a in OK) a=ok ;; WARNING) a=warn ;; CRITICAL) a=crit ;; *) a=unknown ;; esac
			printf 'H|%s|%s|%s|%s|%s|%s|%s|%s|%s|' "$h" "$a" "$now" "$now" "$b" "$c" "$d" "$e" "$s"
			;;
		F)
			nf=$((nf + 1))
			fs+="F|$h|$a|$b"$'\n'
			((nf <= 3)) && txt+="${txt:+, }${b%% (*}"
			;;
		esac
	done <"$o.p" >"$o.r"
	if [[ -s $o.r ]]; then
		((nf > 3)) && txt+=" (+$((nf - 3)))"
		printf '%s\n%s' "$txt" "$fs" >>"$o.r"
	else
		s="" # the last thing that was said
		while IFS= read -r a; do
			a=${a//[[:cntrl:]]/}
			case $a in
			"cli: @$h: "*) why=${a#"cli: @$h: "} ;; # only when nothing says more
			"sending the toolbox"*) ;;
			*) [[ -n ${a//[[:space:]]/} ]] && s=$a ;;
			esac
		done <"$o.err"
		s=${s:-$why}
		a=unknown
		((rc == 255)) && a=down
		printf 'H|%s|%s|%s||0|0|0|0||%s\n' "$h" "$a" "$now" "${s//|/!}" 2>/dev/null >"$o.r"
	fi
	prog_step
}

check_job() { # name… : H| and F| lines, eight hosts at a time
	local d i=0 h
	d=$(mktemp -d "${TMPDIR:-/tmp}/fleet.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$d'" EXIT
	trap 'exit 130' INT TERM HUP
	prog_total $#
	for h; do
		check_one "$h" "$d/$i" &
		i=$((i + 1))
		((i % 8)) || wait
	done
	wait
	for ((h = 0; h < i; h++)); do cat "$d/$h.r"; done
	rm -rf -- "$d"
}

res_take() { # file name… : results of check_job, over what is on disk now (cron may have written)
	local f=$1 got h lk=0
	shift
	got=$'\n'$(cat -- "$f" 2>/dev/null)
	ut_lock "$STATE_FILE.lock" 10 && lk=1 # a check from cron may end with the one on screen
	load_hosts
	res_apply <<<"${got#?}"
	# Asked, but not one word about it (no room for temporary files): never the old answer.
	for h; do
		[[ $got == *$'\n'"H|$h|"* ]] || res_apply <<<"H|$h|unknown|$((NOW0 + SECONDS))||0|0|0|0||the check could not run (no room for temporary files?)"
	done
	save_state
	((lk)) && ut_unlock "$STATE_FILE.lock"
	return 0
}

start_check() { # name…
	JOB=check
	ASKED=("$@")
	BUSY_MSG="asking $# host$( (($# > 1)) && printf s)…"
	((UI_ACTIVE)) && render # paint before forking
	prog_begin "$#"
	bg_start check_job "$@" && return 0
	JOB=""
	prog_end
	toast "could not start the check (no temporary folder)" "$RE"
}

sel_name() { SK2="" && sel_gi && SK2=${FL_NAME[$GI]}; }

sel_restore() { # name : select its row again
	local r
	for ((r = 0; r < COUNT; r++)); do [[ ${FL_NAME[${F_IDX[$r]}]:-} == "$1" ]] && SEL=$r; done
	return 0
}

job_collect() { # apply a finished check; 0 when the screen changed
	bg_busy || return 1
	local rc=0 i n=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	prog_end
	sel_name
	if ((rc == 0)); then res_take "$BG_OUT" "${ASKED[@]}"; fi
	build_list
	sel_restore "$SK2"
	for ((i = 0; i < ${#H_ST[@]}; i++)); do
		[[ -z ${FL_SRC[$i]} || " ${ASKED[*]} " == *" ${FL_NAME[$i]} "* ]] || continue
		case ${H_ST[$i]} in crit | warn | unknown | down) n=$((n + 1)) ;; esac
	done
	if ((rc)); then
		toast "✖ the check failed" "$RE"
	elif ((n)); then
		toast "checked: $n host$( ((n > 1)) && printf s) with problems" "$YE"
	else toast "✔ checked: no problems" "$GR"; fi
	return 0
}

# --- Rows ---------------------------------------------------------------------
h_state() { # index -> SS / SC2
	case ${H_ST[$1]} in
	ok) SS=ok SC2=g ;;
	warn) SS=warning SC2=y ;;
	crit) SS=critical SC2=r ;;
	down) SS="no contact" SC2=r ;;
	unknown) SS=unknown SC2=y ;;
	*) SS="not asked" SC2=d ;;
	esac
}

ago_of() { # epoch -> AG ("5m", "-" when empty)
	local s
	AG=-
	[[ -n $1 ]] || return 0
	s=$((NOW0 + SECONDS - $1))
	((s < 0)) && s=0
	if ((s < 60)); then AG="${s}s"; elif ((s < 3600)); then AG="$((s / 60))m"; elif ((s < 172800)); then AG="$((s / 3600))h"; else AG="$((s / 86400))d"; fi
}

prob_of() { # index -> PB, e.g. "2 crit 1 warn"
	PB=""
	((H_NC[$1])) && PB="${H_NC[$1]} crit"
	((H_NW[$1])) && PB+="${PB:+ }${H_NW[$1]} warn"
	return 0
}

sheet_columns() { COLH=(HOST STATE PROBLEMS CHECKED:7:r CONTACT:7:r TAGS:18 NOTE:26); }

row_cols() { # item index -> ROWC
	local a
	ago_of "${H_AT[$1]}"
	a=$AG
	ago_of "${H_SEEN[$1]}"
	ROWC=("$a" "$AG" "${FL_TAGS[$1]}" "${FL_NOTE[$1]}")
	[[ -z ${FL_SRC[$1]} ]] || ROWC[3]="tag from ~/.ssh/config"
}

build_list() {
	local i hay nocase=0 n=0 ssh=0
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	[[ $QUERY == *tag:?* ]] && ssh=1
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		[[ -z ${FL_SRC[$i]} ]] || ((ssh)) || continue
		n=$((n + 1))
		h_state "$i"
		prob_of "$i"
		hay="${FL_NAME[$i]} $SS ${FL_NOTE[$i]} ${H_SYS[$i]}"
		hay+=" tag:${FL_TAGS[$i]// / tag:}"
		add_row "$i" "${FL_NAME[$i]}" "$SS" "$SC2" "$PB" "$hay"
	done
	CNT=("$n")
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	((SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	((COUNT)) || OFF=0
	return 0
}

prim_label() { if sel_gi; then PRIM="open toolbox"; else PRIM="add a host"; fi; }

build_details() { # [visible rows]
	local i l c
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_head "no hosts"
		if [[ -n $QUERY ]]; then
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		else
			dl_wrap "$TX" "List the machines you reach with ssh: a adds one from ~/.ssh/config. R then asks every one of them for its health."
			((${#FL_NAME[@]})) && dl_wrap "$DI" "${#FL_NAME[@]} more in ~/.ssh/config have tags (${FL_NAME[0]}: ${FL_TAGS[0]}). Search for tag:NAME to see and ask them."
		fi
		return
	fi
	i=$GI
	h_state "$i"
	det_head "${FL_NAME[$i]}"
	det_state "$SC2" "$SS"
	[[ -n ${FL_TAGS[$i]} ]] && det_field tags "${FL_TAGS[$i]}"
	if [[ -n ${FL_SRC[$i]} ]]; then
		det_field from "~/.ssh/config, not on your list: asked only by its tag"
	elif [[ -n ${FL_STAG[$i]} && ${FL_STAG[$i]} != "${FL_TAGS[$i]}" ]]; then
		det_field unused "${FL_STAG[$i]} (~/.ssh/config; hosts.conf wins)"
	fi
	[[ -n ${FL_NOTE[$i]} ]] && det_field note "${FL_NOTE[$i]}"
	[[ -n ${H_SYS[$i]} ]] && det_field system "${H_SYS[$i]}"
	if [[ -n ${H_AT[$i]} ]]; then
		ago_of "${H_AT[$i]}"
		det_field checked "$AG ago"
		ago_of "${H_SEEN[$i]}"
		if [[ $AG == - ]]; then det_field contact "never"; else det_field contact "$AG ago"; fi
	else
		dl_wrap "$DI" "Not asked yet: c asks this host, R all of them."
	fi
	if [[ -n ${H_F[$i]} ]]; then
		det_sub "problems"
		while IFS= read -r l; do
			[[ -n $l ]] || continue
			case ${l%%"$US"*} in crit) c=$RE ;; *) c=$YE ;; esac
			dl_wrap "$c" "${l#*"$US"}"
		done <<<"${H_F[$i]}"
	elif [[ ${H_ST[$i]} == down || ${H_ST[$i]} == unknown ]]; then
		det_sub "why"
		dl_wrap "$YE" "${H_TXT[$i]:-no answer}"
	fi
	cta_mark
	dl_cta "$SC2" "$SS" "open its toolbox"
	if [[ -z ${FL_SRC[$i]} ]]; then dl_keys "c|check" "R|check all" "e|tags, note" "d|take off"; else dl_keys "c|check" "R|check shown" "a|add to the list"; fi
	det_trim "${1:-0}"
}

sheet_keys() { KK=("R|check all" "c|check" "a|add" "e|edit" "d|take off"); }

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} warning  ${R}${RE}●${R}${DI} critical / no contact${R}"
	ST_P="  ● ok  ● warning  ● critical / no contact"
}

sheet_counts() {
	local i n=0
	for i in ${F_IDX[@]+"${F_IDX[@]}"}; do [[ ${H_ST[$i]} == ok ]] && n=$((n + 1)); done
	CNP="${COUNT} shown  ·  ${n} ok"
}

header_right2() { # cols -> H2 / H2P
	local i m=""
	for ((i = 0; i < ${#H_AT[@]}; i++)); do [[ -n ${H_AT[$i]} ]] && ((H_AT[i] > ${m:-0})) && m=${H_AT[$i]}; done
	ago_of "$m"
	H2P="last check $AG ago"
	[[ $AG == - ]] && H2P="not checked yet"
	((FL_BAD)) && H2P="hosts.conf: $FL_BAD unusable"
	H2="${DI}${H2P}${R}"
}

empty_msg() {
	if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="no hosts yet — a adds one"; fi
}

on_return() {
	load_hosts
	build_list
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
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      open the toolbox on that machine"
		"${B}/${R}              search (name, state, note, tag:web); a tag also"
		"               finds ${DI}# tags:${R} lines of ~/.ssh/config"
		"${B}r${R}              reload the list"
		""
		"${A}health${R}         ${B}c${R} ask this host ${DI}·${R} ${B}R${R} ask all of them"
		"               with a search on, ${B}R${R} asks the shown ones"
		"${A}list${R}           ${B}a${R} add ${DI}·${R} ${B}e${R} tags and note ${DI}·${R} ${B}d${R} take off"
		"${A}scripts${R}        toolbox @tag:web disk --check"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		""
	)
	help_box
}

# --- Actions --------------------------------------------------------------------
activate() { # Enter / o / second click
	if ! sel_gi; then
		[[ -n $QUERY ]] || add_host
		return
	fi
	action_busy && return
	sheet_host "@${FL_NAME[$GI]}" bash "$ROOT_DIR/cli.sh" "@${FL_NAME[$GI]}"
}

do_check() { # c
	action_busy && return
	sel_gi && start_check "${FL_NAME[$GI]}"
}

do_check_all() { # R : the shown ones while a search is on
	local r
	local -a names=()
	action_busy && return
	for ((r = 0; r < COUNT; r++)); do names+=("${FL_NAME[${F_IDX[$r]}]}"); done
	if ((${#names[@]})); then start_check "${names[@]}"; else toast "no hosts to ask" "$YE"; fi
}

conf_put() { # name "name|tags|note" : replace that line, append a new one, or (empty) drop it; comments stay
	local n=$1 new=$2 line k f=$HOSTS_CONF tmp done=0 bad=0
	gate "change $n in $HOSTS_CONF" || return 1
	for k in 1 2 3 4 5; do # a link stays a link
		[[ -L $f ]] || break
		line=$(readlink "$f")
		if [[ $line == /* ]]; then f=$line; else f="${f%/*}/$line"; fi
	done
	tmp="$f.tmp.$$"
	if [[ -e $f ]]; then
		[[ -r $f ]] || return 1       # never replace what cannot be read
		cp -p -- "$f" "$tmp" 2>/dev/null || { # its mode stays
			rm -f -- "$tmp" 2>/dev/null
			return 1
		}
	fi
	{
		if [[ -e $f ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				IFS=$' \t' read -r k <<<"${line%%|*}"
				if [[ $line != \#* && $k == "$n" ]]; then
					[[ -z $new ]] || ((done)) || printf '%s\n' "$new" || bad=1
					done=1
				else printf '%s\n' "$line" || bad=1; fi
			done <"$f"
		else printf '# Your machines, for the fleet tool and @tag:NAME: name|tags|note (name = a Host of ~/.ssh/config)\n' || bad=1; fi
		[[ -z $new ]] || ((done)) || printf '%s\n' "$new" || bad=1
		((!bad)) # a full disk must not cost the list
	} 2>/dev/null >"$tmp" && mv -f -- "$tmp" "$f" && return 0
	rm -f -- "$tmp" 2>/dev/null
	return 1
}

tags_ok() { # text : words of letters, digits, dot, dash, underscore
	local w
	local -a ws=()
	IFS=$' \t,' read -r -a ws <<<"$1"
	for w in ${ws[@]+"${ws[@]}"}; do fl_name_ok "$w" && [[ $w != all ]] || return 1; done
}

hf_live() {
	if [[ $pick == another ]]; then form_off name 0; else form_off name 1; fi
	FORM_NOTES=()
	host_idx "$pick" && form_note "~/.ssh/config gives it: ${FL_TAGS[$HI]}. Once it is on the list, only the tags you type here count."
	return 0
}
hf_check() { # form check of add_host and edit_host
	[[ $pick == another ]] || name=$pick
	fl_name_ok "$name" || {
		form_bad name "a name as in ~/.ssh/config, without user@ or a port"
		return 1
	}
	if [[ $mode == add ]] && on_list "$name"; then
		form_bad "$([[ $pick == another ]] && printf name || printf pick)" "$name is on the list already"
		return 1
	fi
	tags_ok "$tags" || {
		form_bad tags "words of letters, digits, dot, dash or underscore (not \"all\")"
		return 1
	}
}

host_save() { # what : write name|tags|note of the open form and close
	if conf_put "$name" "$name|${tags//,/ }|${note//|/!}"; then
		load_hosts
		build_list
		sel_restore "$name"
		term_close "$name $1" "$GR"
	else term_close "$name not saved" "$RE"; fi
}

add_host() { # a
	local mode=add pick="" name="" tags="" note="" h names=""
	action_busy && return
	term_open "Add a host"
	sk_hosts "$SSH_CONF"
	for h in ${SK_HOSTS[@]+"${SK_HOSTS[@]}"}; do
		fl_name_ok "$h" && ! on_list "$h" && names+="$h|"
	done
	form_new
	form_add pick "host" pick "" "from ~/.ssh/config" "${names}another"
	form_add name "name" text "" "a name ssh can reach without user@ or a port"
	form_add tags "tags" text "" "words, e.g. web prod; toolbox @tag:web reaches them together"
	form_add note "note" text "" "optional"
	if form_run Add hf_check hf_live; then host_save added; else term_close "unchanged"; fi
}

conf_row() { # 0 when the selected host is one of hosts.conf
	sel_gi || return 1
	[[ -n ${FL_SRC[$GI]} ]] || return 0
	toast "its tag is in ~/.ssh/config: t in the ssh tool changes it · a puts the host on this list" "$YE"
	return 1
}

edit_host() { # e
	local mode=edit pick="" name="" tags="" note=""
	action_busy && return
	conf_row || return
	pick=${FL_NAME[$GI]} name=$pick
	term_open "Tags and note — $name"
	form_new
	form_add tags "tags" text "${FL_TAGS[$GI]}" "words, e.g. web prod; toolbox @tag:web reaches them together"
	form_add note "note" text "${FL_NOTE[$GI]}" "optional"
	if form_run Save hf_check; then host_save saved; else term_close "unchanged"; fi
}

drop_host() { # d
	local n
	action_busy && return
	conf_row || return
	n=${FL_NAME[$GI]}
	term_open "Take $n off the list"
	printf '  Only the line in %s goes; nothing on %s changes.\n\n' "$HOSTS_CONF" "$n"
	if ! confirm_yes "  Take it off? [y/N] "; then
		term_close "unchanged"
	elif conf_put "$n" ""; then
		load_hosts
		if ut_lock "$STATE_FILE.lock" 10; then
			save_state "$n"
			ut_unlock "$STATE_FILE.lock"
		fi
		build_list
		term_close "$n is off the list" "$GR"
	else term_close "$n not removed" "$RE"; fi
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:c) do_check ;;
	KEY:R) do_check_all ;;
	KEY:a) add_host ;;
	KEY:e) edit_host ;;
	KEY:d) drop_host ;;
	KEY:r)
		action_busy || {
			on_return
			toast "reloaded" "$GR"
		}
		;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	if [[ -n ${_FLEET_LIB_LOADED:-} && -n ${_SK_LIB_LOADED:-} && -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} ]]; then
		[[ -z ${_TUI_LIB_LOADED:-} ]] || load_settings # prod=, for fl_ssh
		return 0
	fi
	printf 'fleet: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

tool_check() { # --check [NAME | tag:TAG]… : lib/check.sh holds the contract
	local a f i lv t by=" "
	local -a args=() ask=()
	need_libs --check || return 3
	load_hosts
	for a; do
		if [[ $a == tag:* ]] && fl_tag "${a#tag:}"; then
			ask=("${FL_HIT[@]}")
			by+="${FL_HIT[*]} "
		else ask=("$a"); fi
		# Two tags, or a tag and a name, may mean the same host.
		for i in "${ask[@]}"; do [[ " ${args[*]:-} " == *" $i "* ]] || args+=("$i"); done
	done
	ask=()
	ck_begin fleet ${args[@]+"${args[@]}"} || return "$CK_RC"
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		a=${FL_NAME[$i]}
		if [[ -z ${FL_SRC[$i]} || $by == *" $a "* ]]; then
			ck_want "$a" && ask+=("$a")
		elif ((${#args[@]})); then
			ck_add unknown "$a" "only ~/.ssh/config has it: ask for its tag (${FL_TAGS[$i]}), or add it to $HOSTS_CONF"
		fi
	done
	((${#ask[@]})) || [[ -n ${FL_NAME[0]:-} && -z ${FL_SRC[0]} ]] || ck_add unknown - "no hosts in $HOSTS_CONF"
	((FL_BAD)) && ck_add unknown - "$FL_BAD line(s) of $HOSTS_CONF cannot be used"
	if ((${#ask[@]})); then
		f=$(mktemp "${TMPDIR:-/tmp}/fleet.XXXXXX") || return 3
		# shellcheck disable=SC2064
		trap "rm -f -- '$f'" EXIT
		trap 'ut_kids $$; kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
		(check_job "${ask[@]}") >"$f" &
		wait $!
		res_take "$f" "${ask[@]}"
		for a in "${ask[@]}"; do
			host_idx "$a"
			i=$HI lv=${H_ST[$HI]} t=""
			[[ -z ${FL_SRC[$i]} ]] || t=" (tag from ~/.ssh/config)"
			case $lv in
			ok) ck_add ok "$a" "${H_NO[$i]} checks passed$t" ;;
			down) ck_add crit "$a" "no contact: ${H_TXT[$i]:-ssh failed}$t" ;;
			*) ck_add "${lv:-unknown}" "$a" "${H_TXT[$i]:-no answer}$t" ;;
			esac
		done
	fi
	ck_end
}

print_json() { # --list --json : the last known state, nobody is asked
	local i l
	need_libs --json || return 1
	load_hosts
	js_open fleet
	js_val unusable_lines# "$FL_BAD"
	js_table hosts
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		[[ -z ${FL_SRC[$i]} ]] || continue
		js_row name "${FL_NAME[$i]}" tags "${FL_TAGS[$i]}" note "${FL_NOTE[$i]}" state "${H_ST[$i]}" \
			critical# "${H_NC[$i]}" warning# "${H_NW[$i]}" unknown# "${H_NU[$i]}" ok# "${H_NO[$i]}" \
			system "${H_SYS[$i]}" text "${H_TXT[$i]}" checked_at# "${H_AT[$i]}" last_contact# "${H_SEEN[$i]}"
	done
	js_table problems
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		[[ -z ${FL_SRC[$i]} ]] || continue
		while IFS= read -r l; do
			[[ -n $l ]] && js_row host "${FL_NAME[$i]}" level "${l%%"$US"*}" text "${l#*"$US"}"
		done <<<"${H_F[$i]}"
	done
	js_table ssh_config_hosts # asked only by tag
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		[[ -n ${FL_SRC[$i]} ]] || continue
		js_row name "${FL_NAME[$i]}" tags "${FL_TAGS[$i]}" state "${H_ST[$i]}" text "${H_TXT[$i]}" checked_at# "${H_AT[$i]}"
	done
	js_close
}

print_plain() {
	local i a n=0
	need_libs --list || return 1
	load_hosts
	printf '\n  %s %s\n' "FLEET MANAGER" "$TOOLBOX_VERSION"
	while ((n < ${#FL_NAME[@]})) && [[ -z ${FL_SRC[$n]} ]]; do n=$((n + 1)); done # those of hosts.conf
	if ((${#FL_NAME[@]} == 0)); then
		printf '  no hosts yet: add name|tags|note lines to %s\n\n' "$HOSTS_CONF"
		return 0
	fi
	printf '  %s hosts · the last known state, --check asks them now%s\n' "$n" \
		"$( ((FL_BAD)) && printf ' · %s unusable line(s)' "$FL_BAD")"
	printf '\n  %-24s %-11s %8s %8s  %-20s %s\n' HOST STATE CHECKED CONTACT TAGS PROBLEMS
	for ((i = 0; i < ${#FL_NAME[@]}; i++)); do
		((i != n)) || printf '\n  only tagged in ~/.ssh/config: asked by tag (--check tag:NAME), never by a plain --check\n'
		h_state "$i"
		ago_of "${H_AT[$i]}"
		a=$AG
		ago_of "${H_SEEN[$i]}"
		printf '  %-24s %-11s %8s %8s  %-20s %s\n' "${FL_NAME[$i]}" "$SS" "$a" "$AG" "${FL_TAGS[$i]:--}" "${H_TXT[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh fleet in a terminal for the interactive UI."
}

usage() { # header lines 5-19 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 19)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_FLEET_LIB_LOADED:-} || -z ${_SK_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'fleet: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'fleet: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="FLEET MANAGER"
	TUI_DWG="FLT-039"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	load_hosts

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list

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
	--check)
		shift
		tool_check "$@"
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		printf 'fleet: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
