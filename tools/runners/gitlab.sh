#!/usr/bin/env bash
# ============================================================================
#  tools/runners/gitlab.sh — the runners of GitLab's own program on this
#  machine: the GITLAB sheet, there only when gitlab-runner is (AGENTS.md §5u
#  "GitLab"). Sourced by run.sh, never run.
#
#  config.toml is read here, not `gitlab-runner list`: that one prints every
#  token. Only the keys GL_AWK names leave the file. A new token goes to the
#  program through stdin and its environment: never an argument, never a log.
# ============================================================================

GL_ON=0 GL_CFG="" GL_RUN="" GL_VER="" GL_OK=0 GL_CONC=""
GL_NAME=() GL_URL=() GL_ID=() GL_EXE=() GL_IMG=() GL_PRIV=() GL_LIM=() GL_EXP=() GL_V=()
GL_TOK="" # a token, only while its command runs

GL_AWK='
function val(s) { # the value of key = value
	sub(/^[^=]*=[ \t]*/, "", s); sub(/[ \t\r]+$/, "", s)
	if (s ~ /^".*"$/) { s = substr(s, 2, length(s) - 2); gsub(/\\"/, "\"", s); gsub(/\\\\/, "\\", s) }
	gsub(/\|/, "!", s); gsub(/[\001-\037\177]/, "?", s)
	return s
}
function put() { if (n) print "L|" nm "|" url "|" id "|" ex "|" img "|" priv "|" lim "|" exp_ }
/^[ \t]*#/ { next }
/^[ \t]*\[\[runners\]\]/ { put(); n++; sec = "r"; nm = url = id = ex = img = lim = exp_ = ""; priv = "false"; next }
/^[ \t]*\[/ { sec = ($0 ~ /^[ \t]*\[runners\.docker\]/) ? "d" : "x"; next }
!n && /^[ \t]*concurrent[ \t]*=/ { print "C|" val($0); next }
sec == "r" && /^[ \t]*name[ \t]*=/ { nm = val($0) }
sec == "r" && /^[ \t]*url[ \t]*=/ { url = val($0) }
sec == "r" && /^[ \t]*id[ \t]*=/ { id = val($0) }
sec == "r" && /^[ \t]*executor[ \t]*=/ { ex = val($0) }
sec == "r" && /^[ \t]*limit[ \t]*=/ { lim = val($0) }
sec == "r" && /^[ \t]*token_expires_at[ \t]*=/ { exp_ = substr(val($0), 1, 10); if (exp_ ~ /^0001/) exp_ = "" }
sec == "d" && /^[ \t]*image[ \t]*=/ { img = val($0) }
sec == "d" && /^[ \t]*privileged[ \t]*=/ { priv = val($0) }
END { put() }
'

gl_find() { # -> GL_CFG, the config file in use; 1 without gitlab-runner
	local u=${HOME:-/}/.gitlab-runner/config.toml s=/etc/gitlab-runner/config.toml
	command -v gitlab-runner >/dev/null 2>&1 || return 1
	GL_CFG=${GITLAB_RUNNER_CONFIG:-}
	[[ -z $GL_CFG ]] || return 0
	# As root, and for the service of the Linux packages, it is the one in /etc.
	GL_CFG=$s
	((${EUID:-1} == 0)) && return 0
	[[ -e $u || $RN_OS != linux ]] && GL_CFG=$u
	return 0
}

gl_scan() { # A|config|run state|version|readable 0/1 ; C|concurrent ; L|name|url|id|executor|image|privileged|limit|token expires
	local v="" l st=stopped ok=0
	gl_find || return 0
	while IFS= read -r l; do [[ $l == Version:* ]] && v=${l##*[[:space:]]} && break; done <<EOT
$(gitlab-runner --version 2>/dev/null)
EOT
	while IFS= read -r l; do
		[[ $l =~ ^([^[:space:]]*/)?gitlab-runner(.exe)?[[:space:]]+(.*[[:space:]])?run([[:space:]]|$) ]] && st=running && break
	done <<EOT
$(ps -ww -eo args= 2>/dev/null || ps -eo args= 2>/dev/null || ps -o args 2>/dev/null)
EOT
	if [[ $st == stopped ]] && command -v systemctl >/dev/null 2>&1; then
		[[ $(systemctl is-enabled gitlab-runner 2>/dev/null) == enabled ]] && st=down
	fi
	if [[ -r $GL_CFG ]]; then ok=1; elif [[ -x ${GL_CFG%/*} && ! -e $GL_CFG ]]; then ok=1; fi
	rn_win && st=unknown # ps shows no Windows programs here
	printf 'A|%s|%s|%s|%s\n' "${GL_CFG//|/!}" "$st" "${v//[|[:cntrl:]]/?}" "$ok"
	[[ ! -r $GL_CFG ]] || LC_ALL=C awk "$GL_AWK" "$GL_CFG"
	return 0
}

gl_reset() {
	GL_ON=0 GL_CFG="" GL_RUN="" GL_VER="" GL_OK=0 GL_CONC=""
	GL_NAME=() GL_URL=() GL_ID=() GL_EXE=() GL_IMG=() GL_PRIV=() GL_LIM=() GL_EXP=()
}

gl_line() { # tag and fields of one gl_scan line
	case $1 in
	A) GL_ON=1 GL_CFG=$2 GL_RUN=$3 GL_VER=$4 GL_OK=$5 ;;
	C) GL_CONC=$2 ;;
	L)
		GL_NAME+=("$2") GL_URL+=("$3") GL_ID+=("$4") GL_EXE+=("$5") GL_IMG+=("$6")
		GL_PRIV+=("$7") GL_LIM+=("$8") GL_EXP+=("$9")
		;;
	esac
}

gl_state() { # index -> SW SWC
	local x
	for x in ${GL_V[@]+"${GL_V[@]}"}; do
		[[ $x == "bad ${GL_NAME[$1]}" ]] || continue
		SW=rejected SWC=r
		return
	done
	case $GL_RUN in
	running) SW=running SWC=g ;;
	down) SW=down SWC=r ;;
	unknown) SW=registered SWC=d ;;
	*) SW=stopped SWC=d ;;
	esac
}

gl_own() { # cmd... : as the account the config belongs to (root for the one in /etc)
	if [[ $GL_CFG == /etc/* ]]; then as_root "$@"; else "$@"; fi
}

gl_clean() { # its output without colors, the platform lines and every token
	LC_ALL=C sed $'s/\033\\[[0-9;]*m//g' | LC_ALL=C sed -e '/^Runtime platform/d' -e '/^Running in /d' -e '/^[[:space:]]*$/d' \
		-e 's/[[:space:]]*correlation_id=[^[:space:]]*//' -e 's/\([Tt]oken\|runner\)=[^[:space:]]*/\1=***/g' \
		-e 's/gl[a-z]*-[A-Za-z0-9_.=-]\{6,\}/***/g' | rn_clean
}

gl_reg() { # args for register ; the token comes from GL_TOK
	local rc
	printf '%s\n' "$GL_TOK" | gl_own sh -c \
		'IFS= read -r CI_SERVER_TOKEN; export CI_SERVER_TOKEN; c=$1; shift; exec gitlab-runner register --non-interactive --config "$c" "$@"' \
		sh "$GL_CFG" "$@" 2>&1 | gl_clean
	rc=${PIPESTATUS[1]}
	return "$rc"
}

gl_unreg() { # name
	gl_own gitlab-runner unregister --config "$GL_CFG" --name "$1" </dev/null 2>&1 | gl_clean
	return "${PIPESTATUS[0]}"
}

gl_verify() { # asks the server about every runner -> GL_V
	local l n rc
	n=$(gl_own gitlab-runner verify --config "$GL_CFG" </dev/null 2>&1)
	rc=$?
	GL_V=()
	while IFS= read -r l; do
		printf '%s\n' "$l"
		[[ $l == *runner_name=* ]] || continue
		n=${l##*runner_name=}
		case $l in
		*"is not valid"* | *"is removed"*) GL_V+=("bad $n") ;;
		*"is valid"* | *"is alive"*) GL_V+=("ok $n") ;;
		esac
	done < <(printf '%s\n' "$n" | gl_clean)
	return "$rc"
}

gl_ready() { # the sheet's actions: loaded, nothing running, readable
	need_loaded || return 1
	action_busy && return 1
	((GL_OK)) && return 0
	toast "$GL_CFG is for root: start the toolbox with sudo" "$YE"
	return 1
}

do_gl_verify() { # T / Enter on GITLAB
	gl_ready || return
	term_open "Verify the GitLab runners"
	printf '  Asks each server whether it still knows the runner.\n\n'
	if run_read gl_verify; then term_close "every runner is known to its server" "$GR"; else term_close "a runner was not accepted" "$RE"; fi
}

gl_form_ok() { # form check
	[[ $url =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] || {
		form_bad url "like https://gitlab.com"
		return 1
	}
	[[ $tok =~ ^[A-Za-z0-9._=-]{8,}$ ]] || {
		form_bad tok "paste the token GitLab shows, it starts with glrt-"
		return 1
	}
	[[ $name != -* && $name =~ ^[A-Za-z0-9\ ._-]{1,64}$ ]] || {
		form_bad name "letters, digits, blanks, dot, dash and underscore"
		return 1
	}
	[[ $exe != docker || $img =~ ^[A-Za-z0-9][A-Za-z0-9./:@_-]*$ ]] && return 0
	form_bad img "an image name like alpine:3"
	return 1
}

gl_form_live() {
	form_off img 1
	FORM_NOTES=()
	form_note "In GitLab: the project or group, Settings, CI/CD, Runners, New runner. The tags are chosen there; it then shows a token once."
	if [[ $exe == docker ]]; then form_off img 0; else
		form_note "shell runs the jobs directly on this machine, as the service's account."
	fi
	[[ $url != http://* ]] || form_note "http: the token and the jobs travel unencrypted."
}

do_gl_new() { # i on GITLAB
	local url="" tok="" name exe=docker img="alpine:latest" k
	local -a a=()
	gl_ready || return
	url=${GL_URL[0]:-https://gitlab.com}
	name=${HOSTNAME:-runner}
	term_open "Register a GitLab runner"
	form_new
	form_add url "GitLab address" text "$url"
	form_add tok token secret "" "hidden; starts with glrt-"
	form_add name name text "${name%%.*}"
	form_add exe executor pick docker "" "docker|shell"
	form_add img "default image" text "$img" "for jobs that name none"
	if ! form_run Continue gl_form_ok gl_form_live; then
		tok=""
		term_close "nothing changed"
		return
	fi
	for k in ${GL_NAME[@]+"${GL_NAME[@]}"}; do
		[[ $k == "$name" ]] || continue
		tok=""
		printf '  There is a runner called %s already.\n' "$name"
		term_close "choose another name" "$YE"
		return
	done
	printf '  server   : %s\n  name     : %s\n  executor : %s%s\n  written  : %s\n\n' "$url" "$name" "$exe" \
		"$([[ $exe == docker ]] && printf ' (%s)' "$img")" "$GL_CFG"
	if ! confirm_yes "  Register it? [y/N] "; then
		tok=""
		term_close "nothing changed"
		return
	fi
	a=(--url "$url" --name "$name" --executor "$exe")
	[[ $exe == docker ]] && a+=(--docker-image "$img")
	GL_TOK=$tok tok=""
	run_shown gl_reg "${a[@]}"
	k=$?
	GL_TOK=""
	if ((k)); then term_close "not registered" "$RE"; else term_close "$name is registered" "$GR"; fi
}

do_gl_remove() { # d on GITLAB
	local i k n ans c=0
	gl_ready || return
	sel_gi || return
	i=$GI n=${GL_NAME[$GI]}
	for k in "${GL_NAME[@]}"; do [[ $k == "$n" ]] && c=$((c + 1)); done
	if ((c > 1)) || [[ -z $n || $n == -* ]]; then
		toast "its name is not unique: remove it in $GL_CFG" "$YE"
		return
	fi
	term_open "Unregister — ${n//[[:cntrl:]]/?}"
	printf '  server : %s\n  This machine no longer takes jobs as this runner, and its entry in\n  %s goes, token included. In GitLab the runner\n  stays in the list until somebody deletes it there.\n' "${GL_URL[$i]}" "$GL_CFG"
	[[ $GL_RUN == running ]] && printf '  A job it is running is not waited for.\n'
	printf '\n'
	ask_name ans "  Type the runner's name to remove it: " "$n"
	if [[ $ans != "$n" ]]; then
		printf '  not the same — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n'
	if run_shown gl_unreg "$n"; then term_close "$n: unregistered" "$GR"; else term_close "$n: not unregistered" "$RE"; fi
}

gl_rows() { # build_list, sheet 06
	local i
	for ((i = 0; i < ${#GL_NAME[@]}; i++)); do
		gl_state "$i"
		add_row "$i" "${GL_NAME[$i]:-(no name)}" "$SW" "$SWC" "${GL_EXE[$i]}" \
			"${GL_NAME[$i]} $SW ${GL_EXE[$i]} ${GL_URL[$i]} ${GL_IMG[$i]}"
	done
}

det_gitlab() { # index
	local i=$1 x
	det_head "${GL_NAME[$i]:-(no name)}"
	gl_state "$i"
	det_state "$SWC" "$SW"
	case $SW in
	down) dl_wrap "$RE" "The gitlab-runner service is enabled and does not run: no job starts." ;;
	rejected) dl_wrap "$RE" "The server does not accept it any more: it was removed there, or its token is no longer valid." ;;
	esac
	det_field server "${GL_URL[$i]}"
	[[ -n ${GL_ID[$i]} ]] && det_field id "${GL_ID[$i]}"
	det_field executor "${GL_EXE[$i]}"
	[[ -n ${GL_IMG[$i]} ]] && det_field image "${GL_IMG[$i]}"
	[[ ${GL_PRIV[$i]} == true ]] && dl_wrap "$YE" "privileged: a job can take over this machine."
	x="${GL_LIM[$i]:-0}"
	[[ $x == 0 ]] && x=none
	det_field limit "$x · all runners together ${GL_CONC:-1}"
	[[ -n ${GL_EXP[$i]} ]] && det_field expires "${GL_EXP[$i]} (the token)"
	for x in ${GL_V[@]+"${GL_V[@]}"}; do [[ $x == "ok ${GL_NAME[$i]}" ]] && det_field verified "the server knows it"; done
	det_field config "$GL_CFG"
	det_field program "gitlab-runner ${GL_VER:-?}"
	cta_mark
	dl_cta "$SWC" "$SW" verify
	dl_keys "T|verify all" "i|register" "d|unregister"
}

det_gl_empty() {
	det_head "gitlab"
	if ((GL_OK)); then
		dl_wrap "$TX" "gitlab-runner is installed and has no runner yet."
		DL+=("")
		dl_keys "i|register"
	else
		dl_wrap "$TX" "$GL_CFG can only be read by root. Start the toolbox with sudo to see its runners."
	fi
}
