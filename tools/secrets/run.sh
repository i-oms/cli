#!/usr/bin/env bash
# ============================================================================
#  SECRETS  (part of CLI TOOLBOX; shows the toolbox release version)
#  Env files, keys and credential files under your folders: names, modes, git, leaks, age
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-5  sheet     Enter  open an env file / edit a value
#         i add a folder / a key   e edit a value   d remove a key / a folder   U restore
#         v reveal one value   y copy it   m rotated today   x fix the mode   c clean backups
#         z encrypt / decrypt   T search the commits for leaks   r read again   / find
#         ? help   s settings   q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  files, names, leaks, age, stores: never a value
#         --check [NAME]…   tracked, mode, leaks, age, vault, scan; exit 0-3
#         -h / --help  this
#  Values add and edit read the value from a hidden prompt or from stdin, never from an
#         argument:  pass show db | toolbox secrets edit .env DB_PASSWORD --yes
#  Env    SECRETS_ROOTS=FILE     the list of folders (default: roots.conf beside this file)
#         SECRETS_HISTORY="A|B"  shell history files to search; "none" = none
#         SECRETS_DAYS=90 (old)   SECRETS_TIMEOUT=60 (s per step)   SECRETS_MAX=2000 (files)
#         SECRETS_IDENTITY=FILE   the age identity that decrypts and verifies
#  Needs  awk; nothing is read before you add a folder
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Secrets needs bash."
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
ROOTS_FILE="${SECRETS_ROOTS:-$SCRIPT_DIR/roots.conf}"
BK_ROOT="${SECRETS_BACKUPS:-$SCRIPT_DIR/backups}"

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
for _l in tui util check rows files dates; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

[[ ${SECRETS_TIMEOUT:-} =~ ^[1-9][0-9]{0,3}$ ]] || SECRETS_TIMEOUT=60
[[ ${SECRETS_MAX:-} =~ ^[1-9][0-9]{0,4}$ ]] || SECRETS_MAX=2000
[[ ${SECRETS_DAYS:-} =~ ^[1-9][0-9]{0,4}$ ]] || SECRETS_DAYS=90
WF_KEEP=5 # copies of an env file
# Names that hold a value for a moment. Exported from outside, each child would see it.
export -n V NV QV v l s t txt AE_VAL _ans _v _d _t 2>/dev/null

# --- State ------------------------------------------------------------------
SHEETS=5
SHEET=0
SEL_MEM=(0 0 0 0 0)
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
TUI_NAME="Secrets"
SUBTITLE="names, modes, leaks and age; values stay hidden"
SHEET_FULL=(FILES KEYS LEAKS AGE STORES)
SHEET_ABBR=(FILE KEYS LEAK AGE STOR)
SHEET_COUNTED=(1 1 1 1 0)
COUNT=0
MARKS=" " # no marks here
NMARK=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
LOADED=0
JOB="" # scan | deep
BUSY_MSG=""
CNT=(0 0 0 0 0)
FACTS="end"
DIRTY=0   # a change was made: read again when the screen comes back
GO_FILE="" # show the keys of this file when the scan is there
P_SCAN="" P_DEEP=""
S=$'\037'
LF=$'\n'
RT_P=() RT_D=() RT_BAD=0 # the folders and how deep each is searched
# Every file found: the same index in all of these.
SF_PATH=() SF_TYPE=() SF_MODE=() SF_OWN=() SF_TIME=() SF_GIT=() SF_SUM=() SF_SEC=() SF_WHAT=() SF_ROOT=()

# --- What is read -------------------------------------------------------------
# Every program below takes file names on stdin and prints names, numbers and kinds.
# A value never leaves awk's memory, except through `take` (v, y and the check after
# an edit), which reads it into a shell variable.

# A leaked token: is there one in this text? Written without {n,m}, which older awks lack.
LEAK_AWK='
function plain(t,   i, c, n) { # a made-up example: few different characters, or it says so
	if (index(t, "EXAMPLE") || index(tolower(t), "xxxxx") || index(t, "00000000")) return 1
	split("", _c); n = 0
	for (i = 1; i <= length(t) && n < 7; i++) { c = substr(t, i, 1); if (!(c in _c)) { _c[c] = 1; n++ } }
	return n < 7
}
function tok(s, pre, cls, min, loose,   b, n) { # pre, then at least min characters of cls
	while (match(s, pre)) {
		b = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
		s = substr(s, RSTART + RLENGTH)
		n = match(s, "^" cls "+") ? RLENGTH : 0
		if (n >= min && (loose || b !~ /[A-Za-z0-9]/) && !plain(substr(s, 1, n))) return 1
	}
	return 0
}
function leak(s,   l) { # -> its kind, or ""
	if (index(s, "gitleaks:allow")) return ""
	if (s ~ /(AKIA|ASIA|ABIA|ACCA)/ && tok(s, "(AKIA|ASIA|ABIA|ACCA)", "[A-Z0-9]", 16)) return "AWS access key"
	l = tolower(s)
	if (index(l, "aws_secret_access_key") && tok(substr(s, index(l, "aws_secret_access_key") + 21), "^[\"\047]?[ \t]*[=:][ \t]*[\"\047]?", "[A-Za-z0-9/+=]", 40, 1)) return "AWS secret key"
	if (s ~ /gh[pousr]_/ && tok(s, "gh[pousr]_", "[A-Za-z0-9]", 36)) return "GitHub token"
	if (index(s, "github_pat_") && tok(s, "github_pat_", "[A-Za-z0-9_]", 40)) return "GitHub token"
	if (index(s, "glpat-") && tok(s, "glpat-", "[A-Za-z0-9_-]", 20)) return "GitLab token"
	if (s ~ /xox[abeoprs]-/ && tok(s, "xox[abeoprs]-", "[A-Za-z0-9-]", 10)) return "Slack token"
	if (index(s, "hooks.slack.com/") && tok(s, "hooks[.]slack[.]com/services/", "[A-Za-z0-9/]", 20, 1)) return "Slack webhook"
	if (s ~ /[sr]k_(live|prod)_/ && tok(s, "[sr]k_(live|prod)_", "[A-Za-z0-9]", 10)) return "Stripe key"
	if (s ~ /[sr]k_test_/ && tok(s, "[sr]k_test_", "[A-Za-z0-9]", 10)) return "Stripe test key"
	if (index(s, "AIza") && tok(s, "AIza", "[A-Za-z0-9_-]", 35)) return "Google API key"
	if (index(s, "npm_") && tok(s, "npm_", "[A-Za-z0-9]", 36)) return "npm token"
	if (index(s, "sk-ant-") && tok(s, "sk-ant-", "[A-Za-z0-9_-]", 20)) return "Anthropic key"
	if (index(s, "AGE-SECRET-KEY-") && tok(s, "AGE-SECRET-KEY-(PQ-)?1", "[A-Z0-9]", 40)) return "age identity"
	if (s ~ /hv[sb][.]/ && tok(s, "hv[sb][.]", "[A-Za-z0-9_-]", 24)) return "Vault token"
	# The header alone stands in every program that reads keys: a key must follow, or the line ends.
	if (s ~ /-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----([\\][nr]|[ \t\r])*($|[A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/][A-Za-z0-9+\/])/) return "private key"
	return ""
}
'
# The same for git grep, which only picks lines for LEAK_AWK.
LEAK_RE='(AKIA|ASIA|ABIA|ACCA)[A-Z0-9]{16}|[Aa][Ww][Ss]_[Ss][Ee][Cc][Rr][Ee][Tt]_[Aa][Cc][Cc][Ee][Ss][Ss]_[Kk][Ee][Yy]|gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40}|glpat-[A-Za-z0-9_-]{20}|xox[abeoprs]-[A-Za-z0-9-]{10}|hooks\.slack\.com/services/|[sr]k_(live|prod|test)_[A-Za-z0-9]{10}|AIza[A-Za-z0-9_-]{35}|npm_[A-Za-z0-9]{36}|sk-ant-[A-Za-z0-9_-]{20}|AGE-SECRET-KEY-|hv[sb]\.[A-Za-z0-9_-]{24}|-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY'

# stdin: "index US type US size US path". Offsets count bytes from 0, so LC_ALL=C.
#   H US index US intact(0/1) US crlf US ends with a line end US lines it cannot read US sops
#   K US index US name US line US start US length US style US line start US next line
#     US rotated US where that date is US its line start US kind US secret(0/1)
#   D US number of the K line US index of the other file US its name US how many others
#   I US index US what it is US secret (0 no, 1 yes, 2 protected by a password)
# style: n plain, s single, d double quotes, o odd: shown, but not changed by this tool.
ENV_AWK='
function load(p,   r, l, t) { # -> N lines in L, their starts in O, INTACT
	N = 0; t = 0
	while ((r = (getline l < p)) > 0) { L[++N] = l; O[N] = t; t += length(l) + 1 }
	close(p)
	O[N + 1] = t
	return r == 0
}
function shut(s, q,   p, i) { # where the closing quote is ; a backslash only hides one in "…"
	if (q != "\"") return index(s, q)
	p = 0
	while ((i = match(s, /["\\]/))) {
		if (substr(s, i, 1) == "\"") return p + i
		p += i + 1; s = substr(s, i + 2)
	}
	return 0
}
function clean_end(s) { return s ~ /^[ \t]*(#.*)?\r?$/ }
function kind(v, nm,   u, l, k) { # -> what it looks like ; SEC
	SEC = 0
	if (v == "") return "empty"
	if (v ~ /^ENC\[/ || v ~ /^encrypted:/) return "encrypted"
	u = toupper(nm); l = tolower(v)
	if (v ~ /^\$\{[A-Za-z_][A-Za-z0-9_]*(:?[-?+][^}]*)?\}$/ || v ~ /^\$[A-Z_][A-Z0-9_]*$/) return "reference"
	if (l ~ /^(change[-_ ]?me.*|xxx+|your[-_ ].*|<.*>|todo|tbd|replace[-_ ]?(me|this|with).*|placeholder.*|example|\*+|[.][.][.])$/) return "placeholder"
	if ((k = leak(v)) != "") { SEC = 1; return k }
	if (v ~ /^[A-Za-z][A-Za-z0-9+.-]*:\/\/[^\/@:]*:[^\/@]+@/) { SEC = 1; return "address with password" }
	if (v ~ /^eyJ[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.]/) { SEC = 1; return "JWT" }
	if (l ~ /^(true|false|yes|no|on|off)$/) return "on / off"
	if (u ~ /(PASS|PWD|SECRET|TOKEN|CREDENTIAL|PRIVATE|APIKEY|_KEY$|^KEY$|SALT|DSN$|AUTH$)/ && u !~ /(PUBLIC|PUBLISHABLE|_URL$|_PATH$|_FILE$|_DIR$|_ID$|TTL|EXPIR|LENGTH|_HOST$|_USER$|_PORT$)/) { SEC = 1; return "secret" }
	if (v ~ /^[0-9]+$/) return "number"
	if (v ~ /^[A-Za-z][A-Za-z0-9+.-]*:\/\//) return "address"
	if (v ~ /^(\/|[.][.]?\/|~\/|[A-Za-z]:[\/\\])/) return "path"
	if (length(v) >= 24 && v ~ /^[A-Za-z0-9+\/=_-]+$/ && v ~ /[0-9]/ && v ~ /[A-Za-z]/ && v !~ /^[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+$/) { SEC = 1; return "random text" }
	return "text"
}
function env(id, size, type,   i, j, s, r, c, h, p, k, v, q, st, ln, rot, ra, rl, bad, crlf, sops, end, b) {
	crlf = (N && L[1] ~ /\r$/); bad = 0; sops = 0; rot = ""; ra = rl = -1; NK = 0
	for (i = 1; i <= N; i++) {
		s = L[i]; b = 0
		if (i == 1 && substr(s, 1, 3) == "\357\273\277") { b = 3; s = substr(s, 4) }
		sub(/\r$/, "", s)
		if (s ~ /^[ \t]*#/) {
			rot = ""
			if (match(s, /^[ \t]*#[ \t]*rotated:[ \t]*/)) {
				r = substr(s, RLENGTH + 1, 10)
				if (r ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) { rot = r; ra = O[i] + b + RLENGTH; rl = O[i] }
			}
			continue
		}
		if (s ~ /^[ \t]*$/) { rot = ""; continue }
		if (!match(s, /^[ \t]*(export[ \t]+)?[A-Za-z_][A-Za-z0-9_.-]*[ \t]*=/)) { bad++; rot = ""; continue }
		p = RLENGTH; h = substr(s, 1, p - 1)
		gsub(/^[ \t]+|[ \t]+$/, "", h); sub(/^export[ \t]+/, "", h)
		r = substr(s, p + 1); end = i; q = "n"
		k = match(r, /^[ \t]+/) ? RLENGTH : 0
		c = substr(r, k + 1, 1)
		if (c == "\"" || c == "\047") {
			q = c == "\"" ? "d" : "s"
			st = O[i] + b + p + k + 1
			v = substr(r, k + 2); j = shut(v, c)
			if (j) {
				if (clean_end(substr(v, j + 1))) { v = substr(v, 1, j - 1); ln = j - 1 } else q = "o"
			} else { # over several lines: only when it closes cleanly
				v = substr(L[i], b + p + k + 2); q = "o"
				for (j = i + 1; j <= N && j < i + 500; j++) {
					if (!(c = shut(L[j], c))) { c = substr(r, k + 1, 1); v = v "\n" L[j]; continue }
					if (clean_end(substr(L[j], c + 1))) {
						v = v "\n" substr(L[j], 1, c - 1); ln = O[j] + c - 1 - st
						q = substr(r, k + 1, 1) == "\"" ? "d" : "s"; end = j
					}
					break
				}
			}
			if (q == "o") { v = substr(r, k + 1); st--; ln = length(v) }
		} else {
			v = substr(r, k + 1)
			if (k && substr(v, 1, 1) == "#") v = ""
			else if (match(v, /[ \t]+#/)) v = substr(v, 1, RSTART - 1)
			sub(/[ \t]+$/, "", v)
			ln = length(v); st = O[i] + b + p + (ln ? k : 0)
			if (v ~ /\\$/ || c == "`") q = "o"
		}
		if (h ~ /^sops_/) sops = 1
		k = kind(v, h)
		NK++; gk++; KN[NK] = h; KA[NK] = st; KZ[NK] = ln; KV[NK] = v
		if (!QUIET) print "K", id, h, i, st, ln, q, O[i] + b, (end == N && size < O[end + 1] ? size : O[end + 1]), rot, ra, rl, k, SEC
		if (type == "env" && SEC && length(v) > 7) {
			if (v in first) { more[v]++; dn++; DI[dn] = id; DN[dn] = h; DK[dn] = gk; DV[dn] = v } else { first[v] = id SUBSEP h SUBSEP gk; more[v] = 0 }
		}
		rot = ""; i = end
	}
	if (!QUIET) print "H", id, (size == O[N + 1] || size == O[N + 1] - 1) ? 1 : 0, crlf, (size == O[N + 1]) ? 1 : 0, bad, sops
}
function probe(id, type, path,   i, s, h, e, pub, r, l) {
	h = e = pub = 0
	r = WHAT[type]
	for (i = 1; i <= N && i <= 2000; i++) {
		s = L[i]; l = tolower(s)
		if (type == "pem") {
			if (s ~ /-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY/) { h = 1; if (s ~ /ENCRYPTED/) e = 1 }
			if (s ~ /ENCRYPTED$|ENCRYPTED\r$/) e = 1
			if (h && s ~ /^b3BlbnNzaC1rZXktdjE/ && s !~ /^b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ/) e = 1
			if (s ~ /^PuTTY-User-Key-File/) h = 1
			if (s ~ /^Encryption: / && s !~ /^Encryption: none/) e = 1
			if (s ~ /-----BEGIN (TRUSTED )?(CERTIFICATE|PUBLIC KEY|RSA PUBLIC|X509 CRL|DH PARAM|EC PARAM)/) pub = 1
		} else if (type == "sops") { if (s ~ /^sops:|"sops"[ \t]*:|^\[sops\]/) h = 1 }
		else if (type == "age") { if (i == 1 && (s ~ /^age-encryption.org\/v1/ || s ~ /^-----BEGIN AGE ENCRYPTED FILE/)) h = 1 }
		else if (l !~ /^[ \t]*[#;]/ && l ~ r && l !~ /[=:][ \t]*["\047]?\$\{/) h = 1
	}
	if (type == "pem") print "I", id, h ? (e ? "private key, passphrase" : "private key") : pub ? "certificate" : "no key in it", h ? 1 + e : 0
	else if (type == "sops") print "I", id, h ? "encrypted with sops" : "not encrypted", h ? 0 : 1
	else if (type == "age") print "I", id, h ? "encrypted with age" : "not an age file", 0
	else print "I", id, h ? LABEL[type] : "nothing secret in it", h
}
BEGIN {
	FS = OFS = "\037"
	WHAT["kube"] = "client-key-data:|token:|password:"; LABEL["kube"] = "kubeconfig"
	WHAT["cloud"] = "aws_secret_access_key|private_key|refresh_token|client_secret|secret_key|access_token|token"; LABEL["cloud"] = "cloud credentials"
	WHAT["token"] = "_authtoken|_password|_auth|password|oauth_token|token"; LABEL["token"] = "login data"
	WHAT["docker"] = "\"(auth|identitytoken|registrytoken)\"[ \t]*:[ \t]*\"[^\"]"; LABEL["docker"] = "docker login"
	WHAT["line"] = "[^ \t\r]"; LABEL["line"] = "login data"
}
{
	id = $1; type = $2; size = $3 + 0
	path = $0; sub(/^[^\037]*\037[^\037]*\037[^\037]*\037/, "", path)
	if (!load(path)) { print "E", id; next }
	if (type == "env" || type == "example") env(id, size, type)
	else probe(id, type, path)
}
END {
	for (i = 1; i <= dn; i++) { split(first[DV[i]], F, SUBSEP); print "D", DK[i], F[1], F[2], more[DV[i]] }
	for (v in first) if (more[v]) { split(first[v], F, SUBSEP); for (i = 1; i <= dn; i++) if (DV[i] == v) { print "D", F[3], DI[i], DN[i], more[v]; break } }
}
'
env_awk() { LC_ALL=C awk -v BINMODE=3 "$LEAK_AWK$ENV_AWK"; }

# --- Folders --------------------------------------------------------------------
show_path() { # path -> SP, with ~ for the home folder
	SP=$1
	[[ -n ${HOME:-} && $HOME != / && $SP == "$HOME"/* ]] && SP="~${SP#"$HOME"}"
	return 0
}
load_roots() { # -> RT_P RT_D ; RT_BAD lines that are no folder
	local l d
	RT_P=() RT_D=() RT_BAD=0
	[[ -r $ROOTS_FILE && -f $ROOTS_FILE ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -z $l || $l == \#* ]] && continue
		d=6
		[[ $l =~ ^(.+)\|([0-9]{1,2})$ ]] && l=${BASH_REMATCH[1]} d=$((10#${BASH_REMATCH[2]}))
		[[ $l == "~" ]] && l=$HOME
		[[ $l == "~/"* ]] && l="$HOME/${l#\~/}"
		[[ $l == /* && $l != *[[:cntrl:]]* ]] && ((d > 0)) || {
			RT_BAD=$((RT_BAD + 1))
			continue
		}
		RT_P+=("$l") RT_D+=("$d")
	done <"$ROOTS_FILE"
}
history_files() { # -> HF
	local f
	local -a w=()
	HF=()
	case ${SECRETS_HISTORY:-} in
	none) return ;;
	"") w=("$HOME/.bash_history" "$HOME/.zsh_history" "$HOME/.local/share/fish/fish_history" "$HOME/.ash_history" "$HOME/AppData/Roaming/Microsoft/Windows/PowerShell/PSReadLine/ConsoleHost_history.txt") ;;
	*) IFS='|' read -r -a w <<<"$SECRETS_HISTORY" ;;
	esac
	for f in ${w[@]+"${w[@]}"}; do [[ -f $f && $f != *[[:cntrl:]]* ]] && HF+=("$f"); done
}
id_file() { # -> IDF, the age identity of this user ("" = none)
	local f
	IDF=""
	if [[ -n ${SECRETS_IDENTITY:-} ]]; then
		[[ -f $SECRETS_IDENTITY ]] && IDF=$SECRETS_IDENTITY
		[[ -n $IDF ]]
		return
	fi
	for f in "${SOPS_AGE_KEY_FILE:-}" "${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/keys.txt" "$HOME/Library/Application Support/sops/age/keys.txt" "$HOME/AppData/Roaming/sops/age/keys.txt"; do
		[[ -n $f && -f $f ]] && IDF=$f && return 0
	done
	return 1
}
have() { command -v "$1" >/dev/null 2>&1; }

type_of() { # path -> FT ("" = not ours)
	local b=${1##*/}
	FT=""
	case $b in
	.sops.yaml) ;;
	.env.example | .env.sample | .env.template | .env.dist | .env.*.example | .env.*.sample | .env.*.template | *.env.example | *.env.sample) FT=example ;;
	*.age) FT=age ;;
	*.gpg) FT=gpg ;;
	.env | .env.* | *.env | .envrc) FT=env ;;
	*.sops.* | *.enc.yaml | *.enc.yml | *.enc.json) FT=sops ;;
	id_*.pub) ;;
	*.pem | *.key | *.ppk | id_*) FT=pem ;;
	*.p12 | *.pfx | *.jks | *.keystore) FT=store ;;
	kubeconfig | *.kubeconfig) FT=kube ;;
	credentials) FT=cloud ;;
	*.json | .terraformrc | .s3cfg | .boto) FT=cloud ;;
	.git-credentials | .vault-token | .pgpass | .htpasswd) FT=line ;;
	.npmrc | .pypirc | .netrc | _netrc | .my.cnf | hosts.yml) FT=token ;;
	config) FT=kube ;;
	esac
	[[ $1 == */.docker/config.json ]] && FT=docker
	return 0
}

# --- The scan (a background job) ------------------------------------------------------
run_git() { # dir args… : reads only ; nothing a repository's own config could start, no network
	local d=$1
	shift
	(
		unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
		GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 GIT_NO_LAZY_FETCH=1 \
			exec git -C "$d" -c core.fsmonitor=false -c core.hooksPath=/dev/null --no-pager "$@"
	)
}
repo_of() { # file -> TOP, the repository it is in ("" = none)
	local d=${1%/*}
	TOP=""
	while :; do
		[[ -e ${d:-/}/.git ]] && TOP=${d:-/} && return 0
		[[ $d == */* ]] || return 1
		d=${d%/*}
	done
}
find_in() { # folder depth : names split by NUL, each from ./
	cd "$1/" 2>/dev/null || return 1
	find . -maxdepth "$2" \
		\( -type d \( -name node_modules -o -name bower_components -o -name .venv -o -name venv -o -name __pycache__ \
		-o -name .cache -o -name .npm -o -name .cargo -o -name .rustup -o -name .nvm -o -name .terraform \
		-o -name site-packages -o -name .password-store \) -prune \) -o \
		\( -name .git -prune -print0 \) -o \
		\( \( -type f -o -type l \) \( -name '.env' -o -name '.env.*' -o -name '*.env' -o -name .envrc \
		-o -name '*.pem' -o -name '*.key' -o -name '*.ppk' -o -name '*.p12' -o -name '*.pfx' -o -name '*.jks' -o -name '*.keystore' -o -name 'id_*' \
		-o -name kubeconfig -o -name '*.kubeconfig' -o -path '*/.kube/config' -o -path '*/.aws/credentials' \
		-o -name application_default_credentials.json -o -name '*service-account*.json' -o -name '*service_account*.json' \
		-o -name credentials.tfrc.json -o -name .terraformrc -o -name .s3cfg -o -name .boto -o -path '*/.azure/msal_token_cache.json' \
		-o -name .npmrc -o -name .pypirc -o -name .netrc -o -name _netrc -o -name .my.cnf -o -name .pgpass -o -name .htpasswd \
		-o -name .git-credentials -o -name .vault-token -o -path '*/.docker/config.json' -o -path '*/gh/hosts.yml' \
		-o -name '*.age' -o -name '*.gpg' -o -name '*.sops.*' -o -name '*.enc.yaml' -o -name '*.enc.yml' -o -name '*.enc.json' \) -print0 \)
}
stat_all() { # stdin: names split by NUL -> mode|number|owner|time|size|name ; links are followed
	if stat -c %Y / >/dev/null 2>&1; then xargs -0 stat -L -c '%a|%u|%U|%Y|%s|%n'; else xargs -0 stat -L -f '%Lp|%u|%Su|%m|%z|%N'; fi 2>/dev/null
}
# stdin: git grep's answer, NUL as \001: file, line and text. Only file, line and kind leave.
GREP_AWK='
{
	if (!(i = index($0, "\001"))) next
	f = substr($0, 1, i - 1); r = substr($0, i + 1)
	if (!match(r, /^[0-9]+[\001:]/)) next
	n = substr(r, 1, RLENGTH - 1)
	k = leak(substr(r, RLENGTH + 1))
	if (k == "" || n + 0 > 999999999) next
	gsub(/[\001-\037\177]/, "?", f)
	if (++c <= 500) print "G\037" n "\037" k "\037" f
}'
leaks_in() { # repository path-in-it
	local -x GIT_LITERAL_PATHSPECS=1
	run_git "$1" grep -z -I -n -E -e "$LEAK_RE" -- "$2" | tr '\000' '\001' | LC_ALL=C awk "$LEAK_AWK$GREP_AWK"
	local -a st=("${PIPESTATUS[@]}")
	((st[0] <= 1 && st[1] == 0 && st[2] == 0))
}
# stdin: names of history files. Also passwords written into a command.
HIST_AWK='
{
	p = $0; n = 0
	while ((r = (getline s < p)) > 0) {
		n++
		k = leak(s)
		if (k == "" && s ~ /(^|[ ;&|])[A-Za-z_]*(PASSWORD|PASSWD|SECRET|TOKEN|API_KEY|ACCESS_KEY|PGPASSWORD|MYSQL_PWD)[A-Za-z_]*=["\047]?[^ "\047$`(<{][^ "\047]/) k = "password in a command"
		if (k == "" && s ~ /(^|[ ;&|])(curl|wget) .*(-u|--user)[ =]?["\047]?[^ :$"\047-][^ :]*:[^ $:"\047\/]/) k = "password in a command"
		if (k == "" && s ~ /(^|[ ;&|])(mysql|mysqldump|mariadb) (.* )?-p[^ $"\047]/) k = "password in a command"
		if (k != "" && ++c <= 500) print "G\037" n "\037" k "\037" p
	}
	if (r < 0) print "X\037\037\037" p
	close(p)
}'

days_of() { # epoch -> DAYS
	DAYS=$(((UT_AT - $1) / 86400))
	((DAYS < 0)) && DAYS=0
	return 0
}
scan_job() { # -> P and Y, F, C lines ; a value never gets here
	local i j k n p l a b c d e f g h t st nt code rel top ctl=0 over=0 why="" TD r bad=0 rc today last="" cnt_t=0 cnt_m=0 cnt_l=0 cnt_a=0 hist=0
	local o UT_AT WHY RP w SP DAYS CIV FT IDF TOP seen=$LF tops=$LF V
	local -a HF=() list=() REPO=() sz=() LNK=() NOTE=() CODE=() STATE=() ISIN=() BADL=() SOPS=() st_l=() KR=() AGED=()
	local -a K_I=() K_N=() K_L=() K_Z=() K_Q=() K_R=() K_K=() K_S=() K_D=()
	TD=$(mktemp -d "${TMPDIR:-/tmp}/secrets.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$TD'" EXIT
	trap 'ut_kids "${BASHPID:-$$}"; [[ -n $KIDS ]] && kill $KIDS 2>/dev/null; exit 130' INT TERM HUP
	ut_now
	today=$((UT_AT / 86400))
	((RT_BAD)) && why+="; $RT_BAD lines of ${ROOTS_FILE##*/} are no full path"
	# 1. The names.
	for ((i = 0; i < ${#RT_P[@]}; i++)); do
		r=${RT_P[$i]%/}
		if [[ ! -d ${r:-/} ]]; then
			why+="; ${RT_P[$i]} is not there"
			continue
		fi
		ut_tmo "$SECRETS_TIMEOUT" find_in "${r:-/}" "${RT_D[$i]}" >"$TD/find" 2>"$TD/err" </dev/null
		rc=$?
		if ((rc == 124)); then why+="; ${RT_P[$i]}: not done after ${SECRETS_TIMEOUT}s"; elif ((rc)) || [[ -s $TD/err ]]; then why+="; ${RT_P[$i]}: some folders could not be read"; fi
		n=0
		while IFS= read -r -d '' p; do
			p="$r/${p#./}"
			if [[ $p == *[[:cntrl:]]* ]]; then
				ctl=$((ctl + 1))
				continue
			fi
			[[ $seen == *"$LF$p$LF"* || $p == "$BK_ROOT"/* ]] && continue
			seen+=$p$LF
			if [[ ${p##*/} == .git ]]; then
				REPO+=("${p%/.git}$S.")
				continue
			fi
			if ((${#list[@]} >= SECRETS_MAX)); then
				over=1
				continue
			fi
			list+=("$i$S$p")
			n=$((n + 1))
		done <"$TD/find"
		st_l+=("$n")
		# The folder itself may be a part of a repository.
		repo_of "${r:-}/x" && [[ $TOP != "${r:-/}" ]] && REPO+=("$TOP$S${r#"${TOP%/}"/}")
	done
	((ctl)) && why+="; $ctl files with control characters in their names were left out"
	((over)) && why+="; more than $SECRETS_MAX files (SECRETS_MAX)"
	if ((${#list[@]})); then
		printf '%s\n' "${list[@]}" | LC_ALL=C sort -t "$S" -k1,1n -k2 >"$TD/list"
		i=0
		while IFS= read -r l; do
			SF_ROOT[i]=${l%%"$S"*} SF_PATH[i]=${l#*"$S"}
			type_of "${SF_PATH[$i]}"
			SF_TYPE[i]=$FT SF_MODE[i]="" SF_OWN[i]="" SF_TIME[i]="" SF_GIT[i]="" SF_SUM[i]="" SF_SEC[i]=0 SF_WHAT[i]="" sz[i]="" LNK[i]=0 BADL[i]=0 SOPS[i]=0 ISIN[i]=""
			if [[ -L ${SF_PATH[$i]} ]]; then
				LNK[i]=1
				goes_to "${SF_PATH[$i]}" || { [[ -n $RP && -e $RP ]] && LNK[i]=2 SF_TYPE[i]=out; }
			fi
			i=$((i + 1))
		done <"$TD/list"
		[[ $i == "${#list[@]}" ]] || why+="; the temporary folder is full"
	fi
	n=${#SF_PATH[@]}
	# 2. Mode, owner, time. One line per file, in order; a file that is gone has none.
	if ((n)); then
		printf '%s\0' "${SF_PATH[@]}" | ut_tmo "$SECRETS_TIMEOUT" stat_all >"$TD/stat"
		i=0
		while IFS= read -r l; do
			IFS='|' read -r a b c d e f <<<"$l"
			f=${l#"$a|$b|$c|$d|$e|"}
			while ((i < n)) && [[ ${SF_PATH[$i]} != "$f" ]]; do i=$((i + 1)); done
			((i < n)) || break
			[[ $a =~ ^[0-7]{1,5}$ && $d =~ ^[0-9]{1,11}$ && $e =~ ^[0-9]{1,15}$ ]] || continue
			SF_MODE[i]=$a SF_OWN[i]=$c SF_TIME[i]=$d sz[i]=$e
			i=$((i + 1))
		done <"$TD/stat"
		for ((i = 0; i < n; i++)); do [[ -n ${SF_TIME[$i]} ]] || bad=1; done
		# 3. What is inside. Nothing larger than 1 MB, no device, nothing we may not read.
		: >"$TD/env"
		for ((i = 0; i < n; i++)); do
			p=${SF_PATH[$i]}
			case ${SF_TYPE[$i]} in
			out) SF_WHAT[i]="link" && continue ;;
			gpg) SF_WHAT[i]="gpg file" && continue ;;
			store) SF_WHAT[i]="key store" SF_SEC[i]=2 && continue ;;
			esac
			[[ -f $p && -r $p && -n ${sz[$i]} ]] || continue
			if ((sz[i] > 1048576)); then
				SF_WHAT[i]="over 1 MB, not read"
				[[ ${SF_TYPE[$i]} == age ]] && SF_WHAT[i]="encrypted with age"
				continue
			fi
			printf '%s%s%s%s%s%s%s\n' "$i" "$S" "${SF_TYPE[$i]}" "$S" "${sz[$i]}" "$S" "$p"
			[[ ${SF_TYPE[$i]} == env ]] && printf '%s\0' "$p" >>"$TD/env"
		done >"$TD/in"
		if [[ -s $TD/env ]]; then
			ut_tmo "$SECRETS_TIMEOUT" xargs -0 cksum <"$TD/env" >"$TD/sum" 2>/dev/null
			i=0
			while read -r a b f; do
				while ((i < n)) && [[ ${SF_PATH[$i]} != "$f" ]]; do i=$((i + 1)); done
				((i < n)) && SF_SUM[i]="$a $b"
			done <"$TD/sum"
		fi
		ut_tmo "$SECRETS_TIMEOUT" env_awk <"$TD/in" >"$TD/awk" 2>/dev/null || why+="; not every file could be read"
		while IFS=$S read -r t i a b c d e f g h j k l o; do
			case $t in
			H)
				BADL[i]=$d SOPS[i]=$e ISIN[i]=1
				[[ $a == 1 ]] || BADL[i]=-1
				;;
			K)
				K_I+=("$i") K_N+=("$a") K_L+=("$b") K_Z+=("$d") K_Q+=("$e") K_R+=("$h") K_K+=("$l") K_S+=("$o") K_D+=("")
				[[ $o == 1 && ${SF_TYPE[$i]} != example ]] && SF_SEC[i]=1
				;;
			D)
				j=$((i - 1))
				rel=${SF_PATH[$a]#"${RT_P[${SF_ROOT[$a]}]%/}"/}
				[[ $a == "${K_I[$j]}" ]] && rel="this file"
				K_D[j]="same value as $b in $rel"
				((c > 1)) && K_D[j]+=" and $((c - 1)) more"
				;;
			I) SF_WHAT[i]=$a SF_SEC[i]=$b ISIN[i]=1 ;;
			esac
		done <"$TD/awk"
		# 4. Git: tracked, ignored, or neither. One question per repository.
		for ((i = 0; i < n; i++)); do
			if repo_of "${SF_PATH[$i]}"; then
				SF_GIT[i]="?"
				[[ $tops == *"$LF$TOP$LF"* ]] || tops+=$TOP$LF
				printf '%s\n' "$TOP$S$i" >>"$TD/repos"
			else SF_GIT[i]="no repo"; fi
		done
		if [[ $tops != "$LF" ]] && ! have git; then why+="; git is not installed: what it tracks is not known"; elif [[ $tops != "$LF" ]]; then
			while IFS= read -r top; do
				[[ -n $top ]] || continue
				st_l=()
				while IFS= read -r l; do [[ ${l%"$S"*} == "$top" ]] && st_l+=("${l##*"$S"}"); done <"$TD/repos"
				for i in "${st_l[@]}"; do printf '%s\0' "${SF_PATH[$i]#"${top%/}"/}"; done >"$TD/names"
				# A name that git does not have makes no line, so the two lists are compared.
				if ! ut_tmo "$SECRETS_TIMEOUT" git_tracked "$top" <"$TD/names" >"$TD/tracked" 2>/dev/null; then
					why+="; git does not answer for $top (is it yours?)"
					continue
				fi
				ut_tmo "$SECRETS_TIMEOUT" run_git "$top" check-ignore -z --stdin <"$TD/names" >"$TD/ignored" 2>/dev/null
				rc=$?
				((rc > 1)) && why+="; git could not say what $top ignores"
				a=$LF b=$LF
				while IFS= read -r -d '' l; do a+=$l$LF; done <"$TD/tracked"
				while IFS= read -r -d '' l; do b+=$l$LF; done <"$TD/ignored"
				for i in "${st_l[@]}"; do
					rel=${SF_PATH[$i]#"${top%/}"/}
					if [[ $a == *"$LF$rel$LF"* ]]; then SF_GIT[i]=tracked; elif [[ $b == *"$LF$rel$LF"* ]]; then SF_GIT[i]=ignored; elif ((rc <= 1)); then SF_GIT[i]="not ignored"; fi
				done
			done <<<"$tops"
		fi
	fi
	# 5. Each file's state: the worst thing about it.
	last=-1
	for ((i = 0; i < n; i++)); do
		p=${SF_PATH[$i]} t=${SF_TYPE[$i]} a=${SF_MODE[$i]} nt="" st=ok code=g
		a=000$a a=${a: -3}
		case $t in
		env)
			SF_WHAT[i]="env file"
			if ((SOPS[i])); then SF_WHAT[i]="encrypted with sops" SF_SEC[i]=0 SF_TYPE[i]=sopsenv t=sopsenv; fi
			;;
		example) SF_WHAT[i]="example" ;;
		esac
		if [[ -z ${SF_TIME[$i]} ]]; then
			st="gone" code=y nt="the file, or what its link points to, is not there"
		elif ((LNK[i] == 2)); then
			st="leads out" code=d nt="to a file outside your folders: it was not read"
		elif [[ ! -r $p ]]; then
			st="not readable" code=d nt="this user may not read it: what is inside is not known"
			SF_SEC[i]=1
		elif [[ -z ${ISIN[$i]} && $t != gpg && $t != store ]]; then
			st="not read" code=y
			[[ ${SF_WHAT[$i]} == *encrypted* ]] && st=encrypted code=g
			[[ -n ${SF_WHAT[$i]} ]] || why+="; $p could not be read"
		elif ((SF_SEC[i] == 0)); then
			code=d
			case ${SF_WHAT[$i]} in
			encrypted*) st=encrypted code=g ;;
			"gpg file") st="gpg" ;;
			example) st=example ;;
			certificate) st=public ;;
			*) st="no secret" ;;
			esac
			[[ $t == env ]] && st="no secret" nt="no value in it looks like a secret"
		fi
		((BADL[i] < 0)) && nt="it holds bytes that are no text: it can be looked at, not changed"
		((BADL[i] > 0)) && nt="${BADL[$i]} lines are no NAME=value: they are left alone"
		if ((SF_SEC[i])) && [[ -n ${SF_TIME[$i]} ]]; then
			if ! on_windows; then
				if [[ ${a:2:1} == [2367] ]]; then
					st="everyone writes" code=r nt="every user of this machine can change it · x sets 600"
					cnt_m=$((cnt_m + 1))
					rw_chk crit mode "$p: every user can write it (mode ${SF_MODE[$i]})"
				elif [[ ${a:2:1} == [4567] ]]; then
					st="everyone reads" code=y nt="every user of this machine can read it, if the folders above let them · x sets 600"
					k=warn
					[[ $t == pem ]] && code=r k=crit
					cnt_m=$((cnt_m + 1))
					rw_chk $k mode "$p: every user can read it (mode ${SF_MODE[$i]})"
				elif [[ $t == pem && ${a:1:1} != 0 ]]; then
					st="group reads" code=y nt="ssh refuses a private key that others can use · x sets 600"
				fi
			fi
			case ${SF_GIT[$i]} in
			tracked)
				st="in git" code=r nt="${nt:+$nt · }git tracks it: everybody with the repository has it, also from old commits. Change the secrets, then: git rm --cached"
				cnt_t=$((cnt_t + 1))
				rw_chk crit tracked "$p: git tracks it"
				;;
			"not ignored")
				[[ $code == r ]] || { st="not ignored" code=y nt="${nt:+$nt · }one git add . puts it into the repository: add it to .gitignore"; }
				cnt_t=$((cnt_t + 1))
				rw_chk warn tracked "$p: git does not ignore it"
				;;
			esac
		fi
		[[ -n ${LNK[$i]} ]] && ((LNK[i])) && nt="a link${nt:+ · $nt}"
		if [[ ${SF_ROOT[$i]} != "$last" ]]; then
			last=${SF_ROOT[$i]}
			show_path "${RT_P[$last]}"
			rw_grp 0 "$SP"
		fi
		rw_row 0 file "${p#"${RT_P[$last]%/}"/}" "$i" "$st" "$code" "" "$nt"
		printf 'P%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "$S" "${SF_TYPE[$i]}" "$S" "${SF_MODE[$i]}" "$S" "${SF_OWN[$i]}" "$S" "${SF_TIME[$i]}" "$S" "${SF_GIT[$i]}" "$S" "${SF_SUM[$i]}" "$S" "${SF_SEC[$i]}" "$S" "${SF_WHAT[$i]}" "$S" "${SF_ROOT[$i]}" "$S" "$p"
	done
	rw_grp 0 "FOLDERS"
	for ((i = 0; i < ${#RT_P[@]}; i++)); do
		show_path "${RT_P[$i]}"
		if [[ -d ${RT_P[$i]} ]]; then rw_row 0 root "$SP" "$i" "depth ${RT_D[$i]}" d "" "searched this many folders deep · d takes it off the list"; else rw_row 0 root "$SP" "$i" "gone" y "" "there is no such folder · d takes it off the list"; fi
	done
	# 6. The keys of each env file, and what its example has more or less.
	j=0
	for ((i = 0; i < n; i++)); do
		t=${SF_TYPE[$i]}
		[[ $t == env || $t == example || $t == sopsenv ]] || continue
		p=${SF_PATH[$i]}
		for ((a = j; a < ${#K_N[@]} && K_I[a] < i; a++)); do :; done
		j=$a
		l=" " c=" "
		for (( ; a < ${#K_N[@]} && K_I[a] == i; a++)); do
			[[ $l == *" ${K_N[$a]} "* ]] && c+="${K_N[$a]} "
			l+="${K_N[$a]} "
		done
		e=-1 h=" "
		if [[ $t == env ]]; then
			for ((f = 0; f < n; f++)); do
				[[ ${SF_TYPE[$f]} == example && ${SF_PATH[$f]%/*} == "${p%/*}" && ${SF_PATH[$f]} == "$p".* ]] && e=$f && break
			done
			((e >= 0)) && for ((f = 0; f < ${#K_N[@]}; f++)); do ((K_I[f] == e)) && h+="${K_N[$f]} "; done
		fi
		rw_grp 1 "${p#"${RT_P[${SF_ROOT[$i]}]%/}"/}"
		for ((a = j; a < ${#K_N[@]} && K_I[a] == i; a++)); do
			k=${K_K[$a]} nt="" code=d
			((K_S[a])) && [[ $t != example ]] && code=g
			if [[ $t == example && ${K_S[$a]} == 1 && $k != secret && $k != "random text" ]]; then
				code=r nt="a real looking $k in an example file"
			fi
			[[ $k == placeholder && $t == env ]] && code=y nt="still the placeholder"
			[[ $k == encrypted ]] && code=g
			[[ -n ${K_D[$a]} ]] && nt=${K_D[$a]} && { [[ $code == r ]] || code=y; }
			((e >= 0)) && [[ $h != *" ${K_N[$a]} "* ]] && nt+="${nt:+ · }not in ${SF_PATH[$e]##*/}"
			[[ ${K_Q[$a]} == o ]] && nt+="${nt:+ · }an unusual line: this tool only shows it" && [[ $code == r ]] || { [[ ${K_Q[$a]} == o ]] && code=y; }
			[[ $c == *" ${K_N[$a]} "* ]] && code=y nt+="${nt:+ · }it is in this file more than once"
			b=${K_Z[$a]}
			((b > 0 && b < 8)) && b="< 8" # a short length tells too much
			rw_row 1 key "${K_N[$a]}" "$i,${K_L[$a]},${K_N[$a]}" "$k" "$code" "$b" "$nt"
		done
		if ((e >= 0)); then
			for w in $h; do [[ $l == *" $w "* ]] || rw_row 1 miss "$w" "$i,0,$w" "missing" y "" "${SF_PATH[$e]##*/} has it, this file does not · i adds it"; done
		fi
	done
	# 7. Leaks: files git tracks, then the shell history.
	a=$LF
	if have git; then
		for l in ${REPO[@]+"${REPO[@]}"}; do
			top=${l%%"$S"*} rel=${l#*"$S"}
			[[ $a == *"$LF$top$LF"* ]] && continue
			a+=$top$LF
			ut_tmo "$SECRETS_TIMEOUT" leaks_in "$top" "$rel" >"$TD/leaks" 2>/dev/null </dev/null || why+="; the tracked files of $top were not all searched"
			show_path "$top"
			rw_grp 2 "$SP"
			while IFS=$S read -r t b k f; do
				code=r g=crit
				[[ $k == *test* ]] && code=y g=warn
				rw_row 2 leak "$f:$b" "$top/$f" "$k" "$code" "git" "in a file git tracks: change the secret first, then take it out"
				rw_chk $g leaks "$top/$f:$b: $k"
				cnt_l=$((cnt_l + 1))
			done <"$TD/leaks"
		done
	fi
	history_files
	if ((${#RT_P[@]} && ${#HF[@]})); then
		printf '%s\n' "${HF[@]}" | ut_tmo "$SECRETS_TIMEOUT" env LC_ALL=C awk "$LEAK_AWK$HIST_AWK" >"$TD/leaks" 2>/dev/null || why+="; the shell history was not all searched"
		rw_grp 2 "SHELL HISTORY"
		while IFS=$S read -r t b k f; do
			show_path "$f"
			if [[ $t == X ]]; then
				why+="; $SP cannot be read"
				continue
			fi
			rw_row 2 leak "$SP:$b" "$f" "$k" y "history" "typed into a shell: change the secret, then delete this line of the file"
			hist=$((hist + 1))
		done <"$TD/leaks"
		((hist)) && rw_chk warn leaks "lines with a secret in the shell history: $hist"
	fi
	# 8. Age: keys with a date of their own, then the files by their time.
	for ((i = 0; i < n; i++)); do
		((SF_SEC[i])) && [[ -n ${SF_TIME[$i]} ]] || continue
		p=${SF_PATH[$i]} rel=${SF_PATH[$i]#"${RT_P[${SF_ROOT[$i]}]%/}"/} c=0
		if [[ ${SF_TYPE[$i]} == env ]]; then
			for ((a = 0; a < ${#K_N[@]}; a++)); do
				((K_I[a] == i && K_S[a])) || continue
				if [[ -n ${K_R[$a]} ]] && dt_from_iso "${K_R[$a]}"; then
					DAYS=$((today - CIV))
					((DAYS < 0)) && DAYS=0
					printf -v l '%06d%s%s%s%s%s%s%s%s' "$DAYS" "$S" "$rel ${K_N[$a]}" "$S" "$i,${K_L[$a]},${K_N[$a]}" "$S" "${K_R[$a]}" "$S" "its comment"
					AGED+=("$l")
				else c=$((c + 1)); fi
			done
			((c)) || continue
			if ((c > 1)); then rel+=" ($c keys)"; else rel+=" (1 key)"; fi
		fi
		days_of "${SF_TIME[$i]}"
		dt_to_iso $((SF_TIME[i] / 86400))
		printf -v l '%06d%s%s%s%s%s%s%s%s' "$DAYS" "$S" "$rel" "$S" "$i" "$S" "$DT" "$S" "the file's time"
		AGED+=("$l")
	done
	if ((${#AGED[@]})); then
		printf '%s\n' "${AGED[@]}" | LC_ALL=C sort -r >"$TD/age"
		while IFS=$S read -r a b c d e; do
			a=$((10#$a)) code=g
			((a >= SECRETS_DAYS)) && code=y && cnt_a=$((cnt_a + 1))
			t=afile
			[[ $c == *,* ]] && t=key
			rw_row 3 $t "$b" "$c" "$a days" "$code" "$d" "$e"
		done <"$TD/age"
		((cnt_a)) && rw_chk warn age "older than $SECRETS_DAYS days: $cnt_a"
	fi
	stores_rows
	# 9. The findings that are fine, and what could not be looked at.
	if ((${#RT_P[@]} == 0)); then
		rw_chk unknown scan "no folder is set, so nothing was looked at (folder-add)"
	else
		((cnt_t)) || rw_chk ok tracked "no secret file is in git"
		((cnt_m)) || on_windows || rw_chk ok mode "no secret file is open to everybody"
		on_windows && rw_chk na mode "Windows access lists are not looked at"
		((cnt_l || hist)) || rw_chk ok leaks "nothing found"
		((cnt_a)) || rw_chk ok age "nothing older than $SECRETS_DAYS days"
		if [[ -n $why ]]; then rw_chk unknown scan "${why#; }"; else rw_chk ok scan "folders: ${#RT_P[@]}, files: $n"; fi
	fi
	why=${why//[[:cntrl:]]/ }
	printf 'W%s%s\n' "$S" "${why#; }"
	rw_fact end 1
}
git_tracked() { # repository ; stdin: names split by NUL
	xargs -0 env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE GIT_LITERAL_PATHSPECS=1 GIT_OPTIONAL_LOCKS=0 git -C "$1" -c core.fsmonitor=false ls-files -z --
}
stores_rows() { # programs, the identity, encrypted files, our own copies (in scan_job)
	local a b c i f
	rw_grp 4 "PROGRAMS"
	for a in age sops; do
		if have $a; then rw_row 4 prog $a $a installed g "" "z encrypts a file with it"; else rw_row 4 prog $a $a "not installed" d "" "install the package $a to encrypt files (z)"; fi
	done
	for a in gitleaks trufflehog; do
		if have $a; then rw_row 4 prog $a $a installed g "" "T on LEAKS searches all commits with it"; else rw_row 4 prog $a $a "not installed" d "" "searches all commits for leaks (T on LEAKS); one of the two is enough"; fi
	done
	if have pass; then
		a=${PASSWORD_STORE_DIR:-$HOME/.password-store}
		if [[ -d $a ]]; then
			b=$(ut_tmo 10 find "$a/" -name .git -prune -o -type f -name '*.gpg' -print 2>/dev/null </dev/null | wc -l)
			rw_row 4 prog pass pass "$((b)) entries" g "" "$a"
		else rw_row 4 prog pass pass "no store" d "" "pass init makes one"; fi
	else rw_row 4 prog pass pass "not installed" d "" "the standard unix password manager"; fi
	if ! have vault; then rw_row 4 prog vault vault "not installed" d "" "the command line of HashiCorp Vault"; elif [[ -z ${VAULT_ADDR:-} ]]; then
		rw_row 4 prog vault vault "no address" d "" "VAULT_ADDR is not set: no server was asked"
	else
		a=$(ut_tmo 5 vault status -format=json 2>/dev/null </dev/null | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -F '\t' '$1 == "sealed" { print $2 }')
		b=${VAULT_ADDR%%[?#]*}
		[[ $b == *@* ]] && b="${b%%://*}://${b##*@}"
		case $a in
		false)
			rw_row 4 prog vault vault unsealed g "" "$b"
			rw_chk ok vault "unsealed"
			;;
		true)
			rw_row 4 prog vault vault sealed r "" "$b: nobody can read from it until it is unsealed"
			rw_chk crit vault "$b is sealed"
			;;
		*)
			rw_row 4 prog vault vault "no answer" y "" "$b"
			rw_chk unknown vault "$b does not answer"
			;;
		esac
	fi
	rw_grp 4 "WHAT DECRYPTS"
	if id_file; then
		show_path "$IDF"
		a=g b="the age identity: whoever has it can decrypt"
		if ! on_windows; then
			c=$(printf '%s\0' "$IDF" | stat_all)
			c=000${c%%|*}
			[[ ${c: -2} == 00 ]] || a=y b="others can read it (mode ${c: -3}): chmod 600 it"
		fi
		rw_row 4 ident "$SP" "" found $a "" "$b"
	else rw_row 4 ident "age identity" "" none d "" "age-keygen -o FILE makes one; SECRETS_IDENTITY names it"; fi
	rw_grp 4 "ENCRYPTED FILES"
	for ((i = 0; i < ${#SF_PATH[@]}; i++)); do
		[[ ${SF_WHAT[$i]} == encrypted* ]] || continue
		show_path "${SF_PATH[$i]}"
		rw_row 4 file "$SP" "$i" "${SF_WHAT[$i]#encrypted with }" g "" "${SF_WHAT[$i]} · z decrypts it beside itself"
	done
	rw_grp 4 "COPIES OF THIS TOOL"
	a=0
	for f in "$BK_ROOT"/*/* "$BK_ROOT"/*/.[!.]*; do [[ -f $f && $f != *.own ]] && a=$((a + 1)); done
	((a)) && rw_row 4 copies "env files before a change" "" "$a copies" y "" "they hold old secrets in plain text, for U · c deletes them"
}

# T: every commit, with gitleaks or trufflehog. Both print what they found only into the
# pipe, and awk lets file, line, kind and commit through.
deep_one() { # program repository
	if [[ $1 == gitleaks ]]; then
		(cd "$2" && exec gitleaks git --redact --no-banner --log-level error --report-format json --report-path - --exit-code 0 .) |
			LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -F '\t' '
				{ k = $1; sub(/^[0-9]+[.]/, "", k); v = $1 == "" ? "" : substr($0, length($1) + 2) }
				k == "RuleID" { if (n) out(); n = 1; r = v; f = l = c = "" }
				k == "StartLine" { l = v } k == "File" { f = v } k == "Commit" { c = v }
				function out() { if (++m <= 500) print "G\037" l "\037" r "\037" substr(c, 1, 10) "\037" f }
				END { if (n) out() }'
	else
		# --no-verification: else it sends every find to the provider it belongs to.
		(cd "$2" && exec trufflehog git "file://$PWD" --json --no-update --no-verification) |
			LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk -F '\t' '
				{ v = substr($0, length($1) + 2) }
				$1 ~ /[.]commit$/ { c = v } $1 ~ /[.]file$/ { f = v } $1 ~ /[.]line$/ { l = v }
				$1 == "DetectorName" { if (++m <= 500) print "G\037" l "\037" v "\037" substr(c, 1, 10) "\037" f; c = f = l = "" }'
	fi
	local -a st=("${PIPESTATUS[@]}")
	((st[0] == 0 && st[1] == 0 && st[2] == 0))
}
deep_job() { # program repository…
	local p=$1 t l k c f out n SP
	shift
	for t; do
		show_path "$t"
		rw_grp 2 "COMMITS OF $SP ($p)"
		n=0
		out=$(ut_tmo 600 deep_one "$p" "$t" </dev/null 2>/dev/null) || rw_row 2 note "not finished" "" "failed" y "" "$p stopped with an error: what it found until then is below"
		while IFS=$S read -r _ l k c f; do
			[[ -n $k ]] || continue
			[[ $l =~ ^[0-9]{1,9}$ ]] || l=""
			rw_row 2 leak "$f${l:+:$l}" "$t/$f" "$k" r "commit $c" "in commit $c: taking it out of the file does not take it out of git"
			n=$((n + 1))
		done < <(printf '%s\n' "$out")
		((n)) || rw_row 2 note "all commits" "" "nothing" g "" "$p found nothing"
	done
	rw_fact end 1
}

# --- One env file, as it is now ------------------------------------------------------------
say_no() { # why : said where the user looks ; always 1
	WHY=$1
	if ((CLI_ON || ACT_ON)); then
		printf '  %s%s%s\n' "$YE" "$1" "$R"
		cli_done 1
	else toast "$1" "$YE"; fi
	return 1
}
wipe() { # the copies of this step
	[[ -n ${BG_DIR:-} ]] && rm -f -- "$BG_DIR/sk.old" "$BG_DIR/sk.new" "$BG_DIR/sk.now"
	V="" NV=""
	return 0
}
real_of() { # path -> RP, the file itself, inside one of the folders ; 1 = said
	goes_to "$1" && return 0
	say_no "$WHY"
}
goes_to() { # path -> RP ; 1 = WHY
	local p=$1 n=0 t d r
	RP=""
	while [[ -L $p ]]; do
		n=$((n + 1))
		t=$(readlink "$p") && ((n <= 20)) || {
			WHY="$1: this link leads nowhere"
			return 1
		}
		[[ $t == /* ]] || t=${p%/*}/$t
		p=$t
	done
	pf_real d "${p%/*}/" && [[ ${p##*/} != . && ${p##*/} != .. ]] || {
		WHY="$1: its folder cannot be opened"
		return 1
	}
	RP=${d%/}/${p##*/}
	for r in ${RT_P[@]+"${RT_P[@]}"}; do
		pf_real d "$r/" && [[ $RP == "${d%/}"/* ]] && return 0
	done
	WHY="$1 is a link out of your folders, to $RP: this tool leaves it alone"
	return 1
}
parse() { # file -> E_*, its keys ; E_OK 1 = every byte is accounted for
	local t i a b c d e f g h j k l o n
	E_N=() E_L=() E_A=() E_Z=() E_Q=() E_S=() E_E=() E_R=() E_RA=() E_RL=() E_K=()
	E_OK=0 E_CRLF=0 E_END=0
	n=$(($(wc -c <"$1")))
	while IFS=$S read -r t i a b c d e f g h j k l o; do
		case $t in
		K) E_N+=("$a") E_L+=("$b") E_A+=("$c") E_Z+=("$d") E_Q+=("$e") E_S+=("$f") E_E+=("$g") E_R+=("$h") E_RA+=("$j") E_RL+=("$k") E_K+=("$l") ;;
		H) E_OK=$a E_CRLF=$b E_END=$c ;;
		esac
	done < <(printf '0%senv%s%s%s%s\n' "$S" "$S" "$n" "$S" "$1" | env_awk)
	E_SIZE=$n
}
snap() { # file-index : $BG_DIR/sk.old is the file as it is now, RP the file, E_* its keys ; 1 = said
	local p=${SF_PATH[$1]}
	bg_dir || {
		say_no "no temporary folder can be made"
		return 1
	}
	real_of "$p" || return 1
	[[ -f $RP && -r $RP ]] || {
		say_no "$p cannot be read"
		return 1
	}
	(umask 077 && cat -- "$RP" >"$BG_DIR/sk.old") 2>/dev/null && ut_trust_sum "$BG_DIR/sk.old" || {
		say_no "$p could not be read completely: is the temporary folder full?"
		return 1
	}
	[[ -n ${SF_SUM[$1]} && $UT_SUM == "${SF_SUM[$1]}" ]] || {
		say_no "$p changed since it was read: press r and look again"
		return 1
	}
	parse "$BG_DIR/sk.old"
}
key_at() { # line name -> KI in E_* ; 1 = said
	for ((KI = 0; KI < ${#E_N[@]}; KI++)); do [[ ${E_L[$KI]} == "$1" && ${E_N[$KI]} == "$2" ]] && return 0; done
	say_no "$2 is not on line $1 any more: press r"
}
take() { # file key : the text of a value, as it stands between the quotes -> V
	V=""
	((E_Z[$2])) || return 0
	IFS= read -r -d '' V < <(tail -c +$((E_A[$2] + 1)) "$1" | head -c "${E_Z[$2]}")
	return 0
}
blen() { # text -> BL, its bytes
	local LC_ALL=C
	BL=${#1}
}
join_new() { # from to text : sk.new = sk.old with these bytes replaced ; 1 = said
	blen "$3"
	(
		umask 077
		{
			(($1 == 0)) || head -c "$1" "$BG_DIR/sk.old"
			printf '%s' "$3"
			tail -c +$(($2 + 1)) "$BG_DIR/sk.old"
		} >"$BG_DIR/sk.new"
	) 2>/dev/null
	(($(wc -c <"$BG_DIR/sk.new") == $1 + BL + E_SIZE - $2)) && return 0
	say_no "the new file could not be written completely: is the temporary folder full?"
}
quote() { # value old-style -> QV, for an env file ; 1 = said
	local v=$1
	if [[ $v == *[[:cntrl:]]* ]]; then
		say_no "a value of one line, without control characters, please"
	elif [[ $2 == d && $v != *[\"\\\$\`]* ]]; then
		QV="\"$v\""
	elif [[ $2 != s && $v != *[!A-Za-z0-9_./:@%+,=-]* ]]; then
		QV=$v
	elif [[ $v == *\'* ]]; then
		if [[ $v == *[\"\\\$\`]* ]]; then say_no "it holds a single quote beside a \", \$, \\ or \`: programs read that in different ways, so write it in an editor"; else QV="\"$v\""; fi
	elif [[ $v == *'\' || $v == *'\\'* ]]; then
		say_no "it holds backslashes that programs read in different ways: write it in an editor"
	else QV="'$v'"; fi
}
put_new() { # file-index : sk.new becomes the file ; RC
	local n=$1 d=${RP%/*} f k=0
	RC=1
	if [[ -z $GATE ]]; then
		# Somebody may have written it while the question stood.
		ut_trust_sum "$RP"
		if [[ $UT_SUM != "${SF_SUM[$n]}" ]]; then
			say_no "$RP changed meanwhile: nothing was written"
			return 1
		fi
		[[ -d $BK_ROOT/${d//\//%} ]] || (umask 077 && mkdir -p -- "$BK_ROOT/${d//\//%}") 2>/dev/null
		# The copies hold secrets: git must never take them, wherever this folder is.
		[[ -e $BK_ROOT/.gitignore ]] || printf '*\n' >"$BK_ROOT/.gitignore" 2>/dev/null
		if [[ ! -s $BK_ROOT/.gitignore ]]; then
			say_no "$BK_ROOT cannot be written: no copy, so no change"
			return 1
		fi
	fi
	WF_DIR=$BK_ROOT/${d//\//%}
	wf_put "$BG_DIR/sk.new" "$RP"
	RC=$?
	[[ -n $GATE ]] && return $RC
	DIRTY=1
	if ((RC == 0)) && ! cmp -s "$BG_DIR/sk.new" "$RP"; then
		RC=1
		say_no "$RP does not hold what was written: look at it, the old text is in $WF_MADE"
	fi
	# wf_trim does not see names that start with a dot.
	if ((RC == 0)) && [[ ${RP##*/} == .* ]]; then
		for f in "$WF_DIR/${RP##*/}".[0-9]*; do [[ $f == *.own ]] || k=$((k + 1)); done
		for f in "$WF_DIR/${RP##*/}".[0-9]*; do # oldest first
			((k > WF_KEEP)) || break
			[[ $f == *.own || $f == "$WF_MADE" ]] && continue
			rm -f -- "$f" "$WF_DIR/.${f##*/}.own"
			k=$((k - 1))
		done
	fi
	return $RC
}
typed_rest() { # 0 = more was typed or pasted than one line: it is dropped, and must answer nothing
	local s n
	[[ -t 0 ]] || return 1
	s=$(stty -g 2>/dev/null) || return 1
	stty -icanon -echo min 0 time 1 2>/dev/null
	n=$(dd bs=65536 count=1 2>/dev/null | wc -c)
	stty "$s" 2>/dev/null
	((n > 0))
}
ask_value() { # prompt -> NV ; 1 = none (said)
	local l=""
	NV=""
	if ((CLI_ON)) && [[ ! -t 0 ]]; then
		IFS= read -r -t 60 NV || [[ -n $NV ]] || {
			say_no "no value came in: write it to stdin, or run this in a terminal"
			return 1
		}
		NV=${NV%$'\r'}
		if IFS= read -r -t 2 l || [[ -n $l ]]; then
			NV="" l=""
			say_no "more than one line came in: nothing was changed"
			return 1
		fi
	else
		ask_secret NV "$1"
		if typed_rest; then
			NV=""
			say_no "more than one line was pasted: nothing was changed"
			return 1
		fi
	fi
	[[ -n $NV ]] && return 0
	say_no "no value: nothing was changed"
}
finish_up() { # text : after a change of a file
	wipe
	if [[ -n $GATE ]]; then term_close "nothing was changed" "$YE"; elif ((RC == 0)); then term_close "$1" "$GR"; else term_close "${WHY:-nothing was changed}" "$YE"; fi
}

# --- Actions ------------------------------------------------------------------------------
sel_key() { # key-letter -> FI KL KNM from a row ; 1 = said
	local a
	if ! sel_gi; then
		not_here "$1" "nothing is selected"
		return 1
	fi
	a=${Y_ARG[$GI]}
	case ${Y_KIND[$GI]} in
	key | miss)
		FI=${a%%,*} a=${a#*,}
		KL=${a%%,*} KNM=${a#*,}
		;;
	file | afile) FI=$a KL="" KNM="" ;;
	*)
		not_here "$1" "select a key of an env file"
		return 1
		;;
	esac
	[[ $FI =~ ^[0-9]{1,6}$ && -n ${SF_PATH[$FI]:-} ]]
}
need_key() { # key-letter what : a row that is a key
	sel_key "$1" || return 1
	[[ -n $KNM && $KL != 0 ]] && return 0
	not_here "$1" "$2: select a key on the KEYS sheet"
	return 1
}
can_edit() { # file-index
	case ${SF_TYPE[$1]} in
	env | example) return 0 ;;
	sopsenv) say_no "it is encrypted: z decrypts it, or use sops edit" ;;
	*) say_no "only env files are edited here" ;;
	esac
	return 1
}
set_key() { # file-index line name ; line 0 = a new key : asks for the value, writes it
	local i=$1 l=$2 n=$3 st=n from to txt eol=$LF old="" new
	RC=1 WHY=""
	can_edit "$i" && snap "$i" || return 1
	((E_OK)) || {
		say_no "${SF_PATH[$i]} holds bytes that are no text: nothing is changed here"
		return 1
	}
	if ((l)); then
		key_at "$l" "$n" || return 1
		st=${E_Q[$KI]}
		if [[ $st == o ]]; then
			say_no "line $l is written in an unusual way: change it in an editor"
			return 1
		fi
		old="${E_Z[$KI]} bytes"
		((E_Z[KI] < 8)) && old="a short value"
	fi
	if [[ -n $GATE ]]; then # no secret is asked for that will not be used
		gate "write $n in $RP" || RC=0
		return 1
	fi
	printf '  %s%s%s in %s%s\n\n' "$B" "$n" "$R" "$RP" "${l:+$( ((l)) && printf ', line %s' "$l")}"
	ask_value "  New value of $n: " || return 1
	quote "$NV" "$st" || return 1
	if ((l)); then
		from=${E_A[$KI]} to=$((E_A[KI] + E_Z[KI]))
		[[ $st == n ]] || from=$((from - 1)) to=$((to + 1))
		txt=$QV
	else
		((E_CRLF)) && eol=$'\r\n'
		from=$E_SIZE to=$E_SIZE txt="$n=$QV$eol"
		((E_END || E_SIZE == 0)) || txt=$eol$txt
	fi
	join_new "$from" "$to" "$txt" || return 1
	# Read back: the key must hold exactly what was typed, and no other key may have moved.
	new=${#E_N[@]}
	((l)) || new=$((new + 1)) l=-1
	parse "$BG_DIR/sk.new"
	KI=$((${#E_N[@]} - 1))
	((l < 0)) || key_at "$l" "$n" || return 1
	[[ ${#E_N[@]} == "$new" && $KI -ge 0 && ${E_N[$KI]} == "$n" ]] && take "$BG_DIR/sk.new" "$KI" && [[ $V == "$NV" ]] || {
		say_no "the file would not be read back as it was typed: nothing was changed"
		return 1
	}
	blen "$NV"
	V="" NV="" QV="" txt=""
	if ((BL < 8)); then new="a short value"; else new="$BL bytes"; fi
	printf '  %s: %s → %s. A copy of the old file stays in %s.\n\n' "$n" "${old:-new}" "$new" "$BK_ROOT"
	confirm_yes "  Write it? [y/N] " || return 1
	put_new "$i"
}
do_edit() {
	sel_key e || return
	[[ ${Y_KIND[$GI]} == miss ]] && { do_add; return; }
	need_key e "edit a value" || return
	term_open "Edit — $KNM"
	set_key "$FI" "$KL" "$KNM"
	finish_up "$KNM has its new value"
}
good_name() { [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; }
do_add() { # on KEYS a key, elsewhere a folder
	local n="" d=""
	if ((SHEET != 1)); then
		term_open "Add a folder to search"
		printf '  Env files, keys and credential files below it are read: names and kinds are shown,\n  values never. node_modules, caches and virtual environments are skipped.\n\n'
		ask n "  Folder: " "$PWD"
		if [[ -n $n ]]; then
			ask d "  How many folders deep (1-20): " 6
			root_add "$n" "$d"
		fi
		term_close "${WHY:-}" "$YE"
		return
	fi
	sel_key i || return
	term_open "Add a key — ${SF_PATH[$FI]##*/}"
	WHY=""
	if [[ -n $KNM && $KL == 0 ]]; then n=$KNM; else ask n "  Name: "; fi
	RC=1
	if [[ -n $n ]]; then key_new "$FI" "$n"; fi
	finish_up "$n was added"
}
key_new() { # file-index name
	local k
	good_name "$2" || {
		say_no "a name has letters, digits and _, and no digit in front"
		return 1
	}
	can_edit "$1" && snap "$1" || return 1
	for k in ${E_N[@]+"${E_N[@]}"}; do
		[[ $k != "$2" ]] || {
			say_no "$2 is in this file already: edit changes it"
			return 1
		}
	done
	set_key "$1" 0 "$2"
}
do_remove() {
	local i r
	if sel_gi && [[ ${Y_KIND[$GI]} == root ]]; then
		r=${RT_P[${Y_ARG[$GI]}]}
		term_open "Take a folder off the list"
		root_remove "$r"
		term_close
		return
	fi
	need_key d "remove" || return
	term_open "Remove — $KNM"
	WHY=""
	key_remove "$FI" "$KL" "$KNM"
	finish_up "$KNM was removed"
}
key_remove() { # file-index line name
	local i=$1 w="" from
	RC=1
	can_edit "$i" && snap "$i" && key_at "$2" "$3" || return 1
	if ((!E_OK)) || [[ ${E_Q[$KI]} == o ]]; then
		say_no "this line is written in an unusual way: change it in an editor"
		return 1
	fi
	from=${E_S[$KI]}
	# The date of this key would become the date of the next one.
	[[ -n ${E_R[$KI]} ]] && from=${E_RL[$KI]}
	join_new "$from" "${E_E[$KI]}" "" || return 1
	printf '  %s%s%s goes out of %s, line %s%s. A copy of the old file stays in %s.\n\n' "$B" "$3" "$R" "$RP" "$2" "${E_R[$KI]:+, with its \"rotated\" comment}" "$BK_ROOT"
	ask_name w "  Type $3 to remove it: " "$3"
	if [[ $w != "$3" ]]; then
		say_no "not the name: nothing was changed"
		return 1
	fi
	prod_typed && put_new "$i"
}
do_rotated() {
	need_key m "mark as rotated today" || return
	term_open "Rotated today — $KNM"
	WHY=""
	key_rotated "$FI" "$KL" "$KNM"
	finish_up "$KNM is marked as rotated today"
}
key_rotated() { # file-index line name : a comment above the key
	local i=$1 ts eol=$LF
	RC=1
	can_edit "$i" && snap "$i" && key_at "$2" "$3" || return 1
	((E_OK)) || {
		say_no "${SF_PATH[$i]} holds bytes that are no text: nothing is changed here"
		return 1
	}
	now_text ts
	ts=${ts%% *}
	if [[ ${E_R[$KI]} == "$ts" ]]; then
		RC=0
		cli_same "$3 is marked with today's date already"
		return 0
	fi
	((E_CRLF)) && eol=$'\r\n'
	if [[ -n ${E_R[$KI]} ]]; then join_new "${E_RA[$KI]}" $((E_RA[KI] + 10)) "$ts"; else join_new "${E_S[$KI]}" "${E_S[$KI]}" "# rotated: $ts$eol"; fi || return 1
	printf '  The line above %s in %s will say: # rotated: %s\n  It only notes the date: change the secret itself where it is used.\n\n' "$3" "$RP" "$ts"
	confirm_yes "  Write it? [y/N] " && put_new "$i"
}
do_value() { # v | y : one value, after a question
	local r l what="Show it on this screen"
	if [[ $1 == y ]]; then
		if sel_gi && [[ ${Y_KIND[$GI]} != key ]]; then
			r=${Y_KEY[$GI]}
			[[ ${Y_KIND[$GI]} == file || ${Y_KIND[$GI]} == afile ]] && r=${SF_PATH[${Y_ARG[$GI]}]}
			if ut_clip "$r"; then toast "the name was copied to the $UT_CLIPW" "$GR"; else toast "no clipboard was found" "$RE"; fi
			return
		fi
		what="Copy it to the clipboard"
	fi
	need_key "$1" "one value at a time" || return
	term_open "$([[ $1 == v ]] && printf Reveal || printf Copy) — $KNM"
	WHY=""
	printf '  %s%s%s in %s, line %s\n' "$B" "$KNM" "$R" "${SF_PATH[$FI]}" "$KL"
	[[ $1 == y ]] && printf '  Other programs can read the clipboard, and some keep a history of it.\n'
	printf '\n'
	GATE_READ=1 # it changes nothing
	confirm_yes "  $what? [y/N] "
	r=$?
	GATE_READ=0
	if ((r)); then
		wipe
		term_close "not shown" "$DI"
		return
	fi
	if snap "$FI" && key_at "$KL" "$KNM"; then
		take "$BG_DIR/sk.old" "$KI"
		if [[ $1 == y ]]; then
			if ut_clip "$V"; then WHY="copied to the $UT_CLIPW; copy something else when you are done"; else say_no "no clipboard was found"; fi
		else
			printf '\n'
			while IFS= read -r l || [[ -n $l ]]; do
				ctl_clean l "${l%$'\r'}"
				printf '  %s\n' "$A$l$R"
			done < <(printf '%s' "$V")
			printf '\n  %sEnter takes it off the screen. It is written to no log.%s\n' "$DI" "$R"
			[[ $V == *'\'* ]] && printf '  %sAs it stands in the file: programs may read a backslash in their own way.%s\n' "$DI" "$R"
		fi
	fi
	l=""
	wipe
	[[ $1 == y && -n $WHY ]] && TERM_NOWAIT=1
	if [[ $1 == y ]]; then term_close "$WHY" "$GR"; else term_close; fi
}
do_mode() {
	sel_key x || return
	term_open "Fix the mode — ${SF_PATH[$FI]##*/}"
	WHY=""
	mode_fix "$FI"
	term_close "$WHY" "$YE"
}
root_may() { # RP : root makes and changes files only where nobody else can swap them ; 1 = said
	((EUID)) || wf_may "$RP" || say_no "$WF_WHY"
}
mode_fix() { # file-index
	local p m o g w
	if on_windows; then
		say_no "on Windows the access list decides, and chmod would only look as if it had worked: see icacls, or the file's properties"
		return 1
	fi
	p=${SF_PATH[$1]}
	real_of "$p" || return 1
	wf_own "$RP" || {
		say_no "$RP cannot be looked at"
		return 1
	}
	m=${WF_OWN%% *} o=${WF_OWN#* }
	if [[ $m == 600 || $m == 400 ]]; then
		cli_same "the mode of $RP is $m already"
		return 0
	fi
	[[ ! -O $RP && $EUID != 0 ]] && {
		say_no "$RP belongs to ${SF_OWN[$1]}: only that user can change its mode"
		return 1
	}
	root_may || return 1
	printf '  %s: %s → 600, only its owner (%s) reads and writes it.\n' "$RP" "$m" "${SF_OWN[$1]}"
	g=00$m g=${g: -2:1}
	((g & 4)) && printf '  %sIts group can read it now. A service that runs in that group would lose it.%s\n' "$YE" "$R"
	printf '\n'
	confirm_yes "  Change the mode? [y/N] " || return 1
	DIRTY=1
	run_shown chmod 600 "$RP" || return 1
	[[ -z $GATE ]] || return 0
	wf_own "$RP"
	w=${WF_OWN%% *}
	[[ $w == 600 ]] && return 0
	say_no "chmod said yes, but the mode is $w: this file system keeps no modes"
}

# --- Encrypt and decrypt ---------------------------------------------------------------------
recip_ok() { # text -> RECIP[] ; 1 = WHY
	local r IFS=,
	RECIP=()
	WHY=""
	if [[ $1 == *AGE-SECRET-KEY* || $1 == *"PRIVATE KEY"* ]]; then
		WHY="that is the secret half: a recipient is the public key (age1…)"
		return 1
	fi
	set -f
	for r in $1; do
		r=${r#"${r%%[! ]*}"} r=${r%"${r##*[! ]}"}
		if [[ $r =~ ^age1[0-9a-z]+$ || $r =~ ^ssh-(ed25519|rsa)\ [A-Za-z0-9+/=]+(\ [A-Za-z0-9@._-]+)?$ ]]; then RECIP+=("$r"); else WHY="a recipient is a public key: age1…, or ssh-ed25519 / ssh-rsa with its text; several with a comma"; fi
	done
	set +f
	[[ -z $WHY ]] && ((${#RECIP[@]})) || {
		WHY=${WHY:-no recipient}
		return 1
	}
}
own_recip() { # -> OR, the public key of this user's identity
	local l
	OR=""
	id_file || return 1
	while IFS= read -r l; do [[ $l == "# public key: age1"* ]] && OR=${l#"# public key: "} && OR=${OR%$'\r'} && break; done <"$IDF" 2>/dev/null
	l=""
	[[ $OR =~ ^age1[0-9a-z]+$ ]] || OR=""
}
id_usable() { # -> IDF that needs no passphrase ; 1 = WHY
	local l=""
	id_file || {
		WHY="there is no age identity here (SECRETS_IDENTITY names one)"
		return 1
	}
	IFS= read -r l <"$IDF" 2>/dev/null
	[[ $l == age-encryption.org/* || $l == "-----BEGIN AGE"* ]] && l="" && WHY="the identity is protected by a passphrase: this tool does not ask for it" && return 1
	l=""
	[[ -r $IDF ]] || {
		WHY="$IDF cannot be read"
		return 1
	}
}
sops_run() { # args… : age keys only, whatever the environment says
	(
		# shellcheck disable=SC2086
		unset ${!SOPS_@}
		[[ -z ${IDF:-} ]] || export SOPS_AGE_KEY_FILE=$IDF
		exec sops "$@"
	)
}
new_out() { # file : make it, for its owner only ; it goes again unless the step takes the trap away
	[[ -z $GATE ]] || return 1
	umask 077
	(set -C && : >"$1") 2>/dev/null || {
		echo "$1 cannot be made" >&2
		return 1
	}
	OUT_F=$1
	trap 'rm -f -- "$OUT_F"' EXIT
	trap 'exit 143' TERM HUP INT
}
enc_write() { # program in out : a new file, never over another one
	[[ -z $GATE ]] || return 1
	local r
	local -a a=()
	(
		new_out "$3" || exit 1
		if [[ $1 == age ]]; then
			for r in "${RECIP[@]}"; do a+=(-r "$r"); done
			ut_tmo "$SECRETS_TIMEOUT" age "${a[@]}" <"$2" >>"$3"
		else
			r=$(IFS=, && printf '%s' "${RECIP[*]}")
			IDF="" ut_tmo "$SECRETS_TIMEOUT" sops_run encrypt --age "$r" --input-type dotenv --output-type dotenv "$2" >>"$3"
		fi && [[ -s $3 ]] && trap - EXIT
	) </dev/null
}
dec_write() { # program in out
	[[ -z $GATE ]] || return 1
	(
		new_out "$3" || exit 1
		dec_text "$1" "$2" >>"$3" && trap - EXIT
	) </dev/null
}
dec_text() { # program in : the plain text on stdout
	case $1 in
	age) ut_tmo "$SECRETS_TIMEOUT" age -d -i "$IDF" <"$2" ;;
	sopsenv) ut_tmo "$SECRETS_TIMEOUT" sops_run decrypt --input-type dotenv --output-type dotenv "$2" ;;
	*) ut_tmo "$SECRETS_TIMEOUT" sops_run decrypt "$2" ;;
	esac </dev/null
}
enc_verify() { # program plain out : the plain text comes back from it ; 1 = WHY
	local l="" i
	WHY=""
	if [[ $1 == age ]]; then
		IFS= read -r l <"$3" 2>/dev/null
		[[ $l == age-encryption.org/v1* ]] || {
			WHY="$3 is no age file"
			return 1
		}
		id_usable || return 1
		cmp -s <(dec_text age "$3" 2>/dev/null; printf 'end %s' "$?") <(cat -- "$2"; printf 'end 0')
	else
		parse "$3"
		((${#E_N[@]})) || WHY="$3 is empty"
		for ((i = 0; i < ${#E_N[@]}; i++)); do
			[[ ${E_N[$i]} == sops_* || ${E_K[$i]} == encrypted || ${E_K[$i]} == empty ]] || WHY="sops left ${E_N[$i]} in plain text"
		done
		[[ -z $WHY ]] && id_usable || return 1
		# sops drops blank lines of an env file; nothing else may differ.
		cmp -s <(dec_text sopsenv "$3" 2>/dev/null | grep -v '^[[:space:]]*$'; printf 'end %s' "${PIPESTATUS[0]}") <(grep -v '^[[:space:]]*$' "$2"; printf 'end 0')
	fi && return 0
	WHY="the identity here does not give the same text back"
	return 1
}
do_crypt() {
	local prog=age
	sel_key z || return
	WHY=""
	case ${SF_WHAT[$FI]} in
	encrypted*)
		term_open "Decrypt — ${SF_PATH[$FI]##*/}"
		file_decrypt "$FI"
		term_close "$WHY" "$YE"
		return
		;;
	esac
	term_open "Encrypt — ${SF_PATH[$FI]##*/}"
	if ! have age && ! have sops; then say_no "neither age nor sops is installed: install the package age"; else
		own_recip
		have age || prog=sops
		F_OWN="another public key"
		form_new
		[[ -z $OR ]] || form_add F_OWN "For" pick "" "your own key is the one in $IDF" "my own key|another public key"
		form_add F_REC "Public key" text "" "age1… or ssh-ed25519 …; several with a comma"
		if have age && have sops && [[ ${SF_TYPE[$FI]} == env ]]; then form_add F_PRG "With" pick age "sops keeps the names readable, age hides everything" "age|sops"; else F_PRG=$prog; fi
		if form_run "Encrypt" crypt_check crypt_live; then
			[[ $F_OWN != my* ]] || F_REC=$OR
			file_encrypt "$FI" "$F_REC" "$F_PRG"
		fi
	fi
	term_close "$WHY" "$YE"
}
crypt_live() { if [[ $F_OWN == my* ]]; then form_off F_REC 1; else form_off F_REC 0; fi; }
crypt_check() {
	[[ $F_OWN != my* ]] || return 0
	recip_ok "$F_REC" && return 0
	form_bad F_REC "$WHY"
	return 1
}
file_encrypt() { # file-index recipients program
	local i=$1 p=$3 in out w="" sum
	recip_ok "$2" || {
		say_no "$WHY"
		return 1
	}
	case $p in
	age) ;;
	sops)
		if [[ ${SF_TYPE[$i]} != env ]]; then
			say_no "sops is used for env files here; age takes any file"
			return 1
		fi
		[[ $2 != *ssh-* ]] || {
			say_no "give sops an age1… key"
			return 1
		}
		;;
	*)
		say_no "the program is age or sops"
		return 1
		;;
	esac
	have "$p" || {
		say_no "$p is not installed"
		return 1
	}
	case ${SF_WHAT[$i]} in encrypted* | "gpg file")
		say_no "it is encrypted already"
		return 1
		;;
	esac
	real_of "${SF_PATH[$i]}" && root_may || return 1
	in=$RP out=$RP.age
	[[ $p == sops ]] && out=$RP.sops.env
	[[ -f $in && -r $in ]] || {
		say_no "$in cannot be read"
		return 1
	}
	if [[ -e $out || -L $out ]]; then
		say_no "$out is there already: nothing was written"
		return 1
	fi
	printf '  %s\n  → %s\n  for %s recipient%s: ' "$in" "$out" "${#RECIP[@]}" "$( ((${#RECIP[@]} > 1)) && printf s)"
	for w in "${RECIP[@]}"; do if ((${#w} > 40)); then printf '%s…%s  ' "${w:0:20}" "${w: -12}"; else printf '%s  ' "$w"; fi; done
	printf '\n  Only the matching secret key opens it. The plain file stays for now.\n\n'
	confirm_yes "  Encrypt it? [y/N] " || return 1
	ut_trust_sum "$in"
	sum=$UT_SUM DIRTY=1
	SHOWN_AS="$p: $in → $out" run_shown enc_write "$p" "$in" "$out"
	w=$RC
	[[ -z $GATE ]] || return 0
	if ((w)) || [[ ! -s $out ]]; then
		WHY="it was not encrypted"
		cli_done 1
		return 1
	fi
	if ! enc_verify "$p" "$in" "$out"; then
		[[ $WHY == sops\ left* ]] && rm -f -- "$out" && say_no "$WHY: $out was deleted again" && return 1
		[[ $WHY == sops\ left* ]] && return 1
		printf '  %sNot verified: %s.\n  The plain file stays. Decrypt %s where the secret key is before you delete it.%s\n' "$YE" "$WHY" "${out##*/}" "$R"
		WHY="encrypted, but not verified: the plain file stays"
		return 0
	fi
	printf '  %s✔ verified: it decrypts to the same text%s\n\n' "$GR" "$R"
	WHY=""
	[[ ${SF_GIT[$i]} == tracked ]] && printf '  %sOld commits still hold the plain file.%s\n' "$YE" "$R"
	confirm_extra "  Also delete the plain file $in? [y/N] " || return 0
	ask_name w "  Type ${in##*/} to delete it: " "${in##*/}"
	if [[ $w != "${in##*/}" ]]; then
		say_no "not the name: the plain file stays"
		return 1
	fi
	ut_trust_sum "$in"
	if [[ $UT_SUM != "$sum" ]] || ! enc_verify "$p" "$in" "$out"; then
		say_no "$in changed meanwhile: it stays"
		return 1
	fi
	wf_rm "$in" && printf '  %sDeleted, not wiped: a disk or a backup may still hold it.%s\n' "$DI" "$R"
	WHY=""
}
file_decrypt() { # file-index
	local i=$1 p in out b
	case ${SF_WHAT[$i]} in
	"encrypted with age") p=age ;;
	"encrypted with sops")
		p=sops
		[[ ${SF_TYPE[$i]} == sopsenv ]] && p=sopsenv
		;;
	*)
		say_no "it is not encrypted with age or sops"
		return 1
		;;
	esac
	have "${p%env}" || {
		say_no "${p%env} is not installed"
		return 1
	}
	id_usable || {
		say_no "$WHY"
		return 1
	}
	real_of "${SF_PATH[$i]}" && root_may || return 1
	in=$RP b=${RP##*/}
	case $b in
	*.age) b=${b%.age} ;;
	*.sops.env) b=${b%.sops.env} ;;
	*.sops.*) b=${b/.sops./.} ;;
	*.enc.*) b=${b/.enc./.} ;;
	*) b=$b.plain ;;
	esac
	out=${RP%/*}/$b
	if [[ -z $b || -e $out || -L $out ]]; then
		say_no "$out is there already: nothing was written"
		return 1
	fi
	printf '  %s\n  → %s, in plain text, mode 600\n\n' "$in" "$out"
	if have git && repo_of "$out" && ! ut_tmo 10 run_git "$TOP" check-ignore -q -- "${out#"${TOP%/}"/}" </dev/null >/dev/null 2>&1; then
		printf '  %sgit does not ignore %s: it could get into the next commit.%s\n\n' "$YE" "$b" "$R"
	fi
	confirm_yes "  Write the plain file? [y/N] " || return 1
	DIRTY=1
	SHOWN_AS="${p%env}: $in → $out" run_shown dec_write "$p" "$in" "$out"
	i=$RC
	[[ -z $GATE ]] || return 0
	((i == 0)) && return 0
	say_no "it could not be decrypted with $IDF"
}

# --- Copies ---------------------------------------------------------------------------------
do_restore() {
	local f l="" n b m a
	sel_key U || return
	[[ ${SF_TYPE[$FI]} == env || ${SF_TYPE[$FI]} == example ]] || {
		not_here U "it puts an env file back as it was before a change"
		return
	}
	term_open "Restore — ${SF_PATH[$FI]##*/}"
	WHY="" RC=1
	if real_of "${SF_PATH[$FI]}"; then
		f=${RP%/*} b=${RP##*/}
		WF_DIR=$BK_ROOT/${f//\//%}
		for n in "$WF_DIR/$b".[0-9]*; do [[ -f $n && $n != *.own ]] && l="${n#"$WF_DIR/$b".}${l:+|$l}"; done
		if [[ -z $l ]]; then say_no "there is no copy: one is made before every change"; else
			form_new
			form_add F_BK "Copy of" pick "" "date, time and a number" "$l"
			if form_run "Compare" && snap "$FI"; then
				n=$WF_DIR/$b.$F_BK
				# Names only: a diff would show the values.
				while IFS=$S read -r m a; do printf '  %-10s %s\n' "$m" "$a"; done < <(cmp_keys "$BG_DIR/sk.old" "$n") | act_list
				printf '\n'
				if confirm_yes "  Put the copy of $F_BK back? [y/N] "; then
					(umask 077 && cat -- "$n" >"$BG_DIR/sk.new") 2>/dev/null && cmp -s "$n" "$BG_DIR/sk.new" && put_new "$FI"
				fi
			fi
		fi
	fi
	finish_up "the copy of $F_BK is back"
}
cmp_keys() { # now copy : which keys a restore would change ; the values stay in awk
	printf '%s\n' "$1" "$2" | LC_ALL=C awk -v BINMODE=3 "$LEAK_AWK${ENV_AWK%%BEGIN \{*}"'
		BEGIN { OFS = "\037"; QUIET = 1 }
		{
			load($0); env(0, 0, "")
			for (i = 1; i <= NK; i++) if (NR == 1) now[KN[i]] = now[KN[i]] KV[i] "\001"; else old[KN[i]] = old[KN[i]] KV[i] "\001"
		}
		END {
			for (k in old) if (!(k in now)) { print "comes back", k; n++ } else if (now[k] != old[k]) { print "changes", k; n++ }
			for (k in now) if (!(k in old)) { print "goes away", k; n++ }
			if (!n) print "no value", "only comments or other lines differ"
		}'
}
do_clean() {
	local w=""
	if ! sel_gi || [[ ${Y_KIND[$GI]} != copies ]]; then
		not_here c "it deletes the copies of this tool: select them on STORES"
		return
	fi
	term_open "Delete the copies"
	printf '  Every copy of an env file in %s goes. U has nothing to restore then.\n\n' "$BK_ROOT"
	ask_name w "  Type copies to delete them: " copies
	if [[ $w == copies ]] && prod_typed; then
		DIRTY=1
		# Only what this tool put there: folders named after a path, one level deep.
		run_shown rm -rf -- "${BK_ROOT:?}"/%*
	else printf '  nothing was deleted\n'; fi
	term_close
}

# --- The list of folders -----------------------------------------------------------------------
root_add() { # folder depth
	local d t i
	WHY=""
	[[ $2 =~ ^[0-9]{1,2}$ ]] && ((10#$2 >= 1 && 10#$2 <= 20)) || {
		say_no "the depth is a number from 1 to 20"
		return 1
	}
	pf_typed t "$1" "$PWD"
	pf_real d "$t/" && [[ $d != *[[:cntrl:]]* ]] || {
		say_no "$1 is no folder that can be opened"
		return 1
	}
	for i in ${RT_P[@]+"${RT_P[@]}"}; do
		[[ $i == "$d" ]] && cli_same "$d is on the list already" && return 0
	done
	show_path "$d"
	gate "add $d to ${ROOTS_FILE##*/}" || return 0
	confirm_yes "  Search $SP, $((10#$2)) folders deep? [y/N] " || return 1
	[[ -s $ROOTS_FILE && -n $(tail -c 1 "$ROOTS_FILE") ]] && t=$LF || t=""
	if ! (umask 077 && printf '%s%s|%s\n' "$t" "$d" "$((10#$2))" >>"$ROOTS_FILE") 2>/dev/null; then
		say_no "$ROOTS_FILE cannot be written"
		return 1
	fi
	act_log 0 "add $d to ${ROOTS_FILE##*/}"
	printf '  %s✔ %s is searched from now on%s\n' "$GR" "$SP" "$R"
	cli_done 0
	DIRTY=1
}
root_remove() { # folder, as it is in the list
	local l p t
	show_path "$1"
	gate "take $1 off ${ROOTS_FILE##*/}" || return 0
	confirm_yes "  Take $SP off the list? Nothing in it is changed. [y/N] " || return 1
	t=$ROOTS_FILE.tmp.$$
	if (
		umask 077
		while IFS= read -r l || [[ -n $l ]]; do
			p=${l%$'\r'}
			[[ $p =~ ^(.+)\|([0-9]{1,2})$ ]] && p=${BASH_REMATCH[1]}
			[[ $p == "~" ]] && p=$HOME
			[[ $p == "~/"* ]] && p="$HOME/${p#\~/}"
			[[ $p == "$1" ]] || printf '%s\n' "$l" || exit 1
		done <"$ROOTS_FILE" >"$t"
	) 2>/dev/null && mv -f -- "$t" "$ROOTS_FILE" 2>/dev/null; then
		act_log 0 "take $1 off ${ROOTS_FILE##*/}"
		printf '  %s✔ done%s\n' "$GR" "$R"
		cli_done 0
		DIRTY=1
	else
		rm -f -- "$t" 2>/dev/null
		say_no "$ROOTS_FILE cannot be written"
	fi
}

# --- Jobs ---------------------------------------------------------------------------------------
merge() { # the parts -> the rows of all sheets
	rw_apply < <(printf '%s' "$P_SCAN$P_DEEP")
}
start_job() { # name text cmd…
	JOB=$1 BUSY_MSG=$2
	shift 2
	((UI_ACTIVE)) && render # paint before forking
	bg_start "$@" && return 0
	JOB=""
	toast "could not start (no temporary folder)" "$RE"
}
start_scan() {
	DIRTY=0
	load_roots
	start_job scan "reading your folders…" scan_job
}
start_deep() {
	local p="" l t=$LF
	local -a tops=()
	if have gitleaks; then p=gitleaks; elif have trufflehog; then p=trufflehog; else
		toast "T needs gitleaks or trufflehog; the list above is from a small search of the files as they are" "$YE"
		return
	fi
	for ((l = 0; l < ${#SF_PATH[@]}; l++)); do
		repo_of "${SF_PATH[$l]}" && [[ $t != *"$LF$TOP$LF"* ]] && t+=$TOP$LF && tops+=("$TOP")
	done
	for l in ${RT_P[@]+"${RT_P[@]}"}; do
		repo_of "$l/x" && [[ $t != *"$LF$TOP$LF"* ]] && t+=$TOP$LF && tops+=("$TOP")
	done
	((${#tops[@]})) || {
		toast "no git repository holds one of your files" "$YE"
		return
	}
	start_job deep "$p reads every commit…" deep_job "$p" "${tops[@]}"
}
scan_take() { # file -> SF_*, P_SCAN, PARTIAL ; 1 = it was cut short
	local l f=$1 ok=1
	SF_PATH=() SF_TYPE=() SF_MODE=() SF_OWN=() SF_TIME=() SF_GIT=() SF_SUM=() SF_SEC=() SF_WHAT=() SF_ROOT=()
	P_SCAN="" PARTIAL=""
	while IFS= read -r l; do
		case $l in
		P"$S"*)
			# shellcheck disable=SC2086 # split without a fork or a temporary file per line
			{ set -f; IFS=$S; set -- "$f" $l; unset IFS; set +f; }
			SF_TYPE+=("$3") SF_MODE+=("$4") SF_OWN+=("$5") SF_TIME+=("$6") SF_GIT+=("$7") SF_SUM+=("$8") SF_SEC+=("$9") SF_WHAT+=("${10}") SF_ROOT+=("${11}") SF_PATH+=("${12}")
			;;
		W"$S"*) PARTIAL=${l#W"$S"} ;;
		'F|end|1') ok=0 ;;
		*) P_SCAN+=$l$LF ;;
		esac
	done <"$1"
	return $ok
}
job_collect() { # apply a finished job; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j=$JOB i
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	if ((rc)); then
		toast "could not read it — press r to retry" "$RE"
	elif [[ $j == scan ]]; then
		if scan_take "$BG_OUT"; then
			if [[ -n $PARTIAL ]]; then toast "not everything was read: $PARTIAL" "$YE"; fi
		else toast "the answer was cut short: is the temporary folder full?" "$RE"; fi
	else
		P_DEEP=""
		IFS= read -r -d '' P_DEEP <"$BG_OUT"
		[[ $P_DEEP == *'F|end|1'$'\n' ]] || toast "the answer was cut short: is the temporary folder full?" "$RE"
	fi
	merge
	LOADED=1
	build_list
	if [[ -n $GO_FILE ]]; then
		file_keys "$GO_FILE"
		GO_FILE=""
	fi
	return 0
}

# --- Rows ------------------------------------------------------------------------------------------
age_word() { # epoch -> AW
	AW=""
	[[ $1 =~ ^[0-9]{1,11}$ ]] || return 0
	ut_now
	AW="$(((UT_AT - $1) / 86400))d"
	[[ $AW == -* ]] && AW=0d
	return 0
}
sheet_columns() {
	case $SHEET in
	0) COLH=(FILE STATE "" "WHAT:24" "MODE:5" "OWNER:12" "GIT:12" "AGE:6") ;;
	1) COLH=(KEY "LOOKS LIKE" "" "BYTES:6" "NOTE:50") ;;
	2) COLH=("FILE AND LINE" KIND "" "WHERE:18") ;;
	3) COLH=(SECRET AGE "" "SINCE:11" "FROM:16") ;;
	*) COLH=(WHAT STATE "" "NOTE:60") ;;
	esac
}
mode_word() { # file-index -> MW : Git Bash makes the numbers up
	MW=${SF_MODE[$1]}
	on_windows && MW="-"
	return 0
}
row_cols() { # item index -> ROWC
	local i=${Y_ARG[$1]}
	case $SHEET:${Y_KIND[$1]} in
	0:file)
		mode_word "$i"
		age_word "${SF_TIME[$i]}"
		ROWC=("${SF_WHAT[$i]}" "$MW" "${SF_OWN[$i]}" "${SF_GIT[$i]}" "$AW")
		;;
	0:*) ROWC=("${Y_NOTE[$1]}" "" "" "" "") ;;
	1:*) ROWC=("${Y_X[$1]}" "${Y_NOTE[$1]}") ;;
	2:*) ROWC=("${Y_X[$1]}") ;;
	3:*) ROWC=("${Y_X[$1]}" "${Y_NOTE[$1]}") ;;
	*) ROWC=("${Y_NOTE[$1]}") ;;
	esac
}
build_list() { rw_list; }
prim_label() {
	PRIM=""
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	file) case ${SF_TYPE[${Y_ARG[$GI]}]} in env | example | sopsenv) PRIM="see its keys" ;; esac ;;
	key) PRIM="edit the value" ;;
	miss) PRIM="add it" ;;
	esac
}
build_details() { # [visible rows]
	local i a
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		elif ((${#RT_P[@]} == 0)); then
			det_head "no folder yet"
			dl_wrap "$TX" "Nothing was read. Press i and name a folder, such as the one that holds your projects."
		else
			det_head "nothing here"
			case $SHEET in
			2) dl_wrap "$TX" "No leak was found in the files git tracks or in the shell history. T searches every commit." ;;
			*) dl_wrap "$TX" "Nothing of this kind is in your folders." ;;
			esac
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
	a=${Y_ARG[$i]}
	case ${Y_KIND[$i]} in
	file | afile)
		det_long "file" "${SF_PATH[$a]}" 4
		det_field "what" "${SF_WHAT[$a]}"
		mode_word "$a"
		if [[ $MW == - ]]; then det_field "mode" "not known on Windows"; else det_field "mode" "$MW"; fi
		det_field "owner" "${SF_OWN[$a]}"
		det_field "git" "${SF_GIT[$a]}"
		age_word "${SF_TIME[$a]}"
		[[ -n $AW ]] && det_field "changed" "${AW%d} days ago"
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	key | miss)
		a=${a%%,*}
		det_long "file" "${SF_PATH[$a]}" 4
		if [[ ${Y_KIND[$i]} == key ]]; then
			a=${Y_ARG[$i]#*,}
			det_field "line" "${a%%,*}"
			if ((SHEET == 1)); then
				det_field "bytes" "${Y_X[$i]}"
			else det_field "since" "${Y_X[$i]}"; fi
			det_field "value" "hidden"
		fi
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	leak)
		det_long "file" "$a" 4
		det_field "where" "${Y_X[$i]}"
		dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	*) [[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}" ;;
	esac
	cta_mark
	prim_label
	[[ -n $PRIM ]] && dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case ${Y_KIND[$i]} in
	file) dl_keys "x|fix the mode" "z|encrypt" "U|restore" "y|copy its path" ;;
	key) dl_keys "e|edit" "v|reveal" "y|copy" "m|rotated today" "d|remove" "U|restore" ;;
	miss) dl_keys "i|add" ;;
	root) dl_keys "i|add a folder" "d|take it off" ;;
	leak) dl_keys "T|search the commits" "y|copy" ;;
	copies) dl_keys "c|delete them" ;;
	*) dl_keys "y|copy" ;;
	esac
	det_trim "${1:-0}"
}
sheet_keys() {
	case $SHEET in
	0) KK=("i|add a folder" "x|fix mode" "z|encrypt") ;;
	1) KK=("i|add" "e|edit" "v|reveal" "y|copy" "d|remove" "m|rotated") ;;
	2) KK=("T|all commits") ;;
	3) KK=("m|rotated" "e|edit") ;;
	*) KK=("z|decrypt" "c|clean copies") ;;
	esac
}
sheet_legend() {
	case $SHEET in
	1)
		ST_C="  ${GR}●${R}${DI} secret  ${R}${YE}●${R}${DI} look at it  ${R}${DI}● other${R}"
		ST_P="  ● secret  ● look at it  ● other"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} look at it  ${R}${RE}●${R}${DI} exposed${R}"
		ST_P="  ● fine  ● look at it  ● exposed"
		;;
	esac
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }
header_right2() { # cols -> H2 / H2P
	H2P="${#RT_P[@]} folders"
	((${#RT_P[@]} == 1)) && H2P="1 folder"
	H2="$DI$H2P$R"
}
empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif [[ -n $JOB ]]; then
		EMSG="reading…"
	elif ((${#RT_P[@]} == 0)); then
		EMSG="press i and name a folder to search"
	else EMSG="nothing here"; fi
}
on_return() { ((DIRTY)) && start_scan; }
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
		"${B}← →${R}${DI} / ${R}${B}1-5${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      the keys of an env file · edit a value"
		"${B}/${R}              search · ${B}r${R} read again"
		""
		"${A}values${R}         ${B}v${R} reveal one · ${B}y${R} copy one · both ask first"
		"${A}keys${R}           ${B}i${R} add · ${B}e${R} edit · ${B}d${R} remove · ${B}m${R} rotated today"
		"${A}files${R}          ${B}x${R} mode 600 · ${B}z${R} encrypt / decrypt · ${B}U${R} restore"
		"${A}folders${R}        ${B}i${R} add · ${B}d${R} take off the list (FILES)"
		"${A}more${R}           ${B}T${R} search all commits · ${B}c${R} delete our copies"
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
file_keys() { # file-index : its first key on the KEYS sheet
	local i
	SEL_MEM[SHEET]=$SEL
	SHEET=1 SEL=0 OFF=0 QUERY="" SEARCHING=0
	build_list
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 1 && ${Y_ARG[$i]} == "$1",* ]] || continue
		cli_sel "$i"
		return
	done
	toast "it has no keys" "$TX"
}
activate() { # Enter / o / second click
	sel_gi || return
	case ${Y_KIND[$GI]} in
	file)
		case ${SF_TYPE[${Y_ARG[$GI]}]} in
		env | example | sopsenv) file_keys "${Y_ARG[$GI]}" ;;
		*) toast "its text is not shown here" "$TX" ;;
		esac
		;;
	key | miss) do_edit ;;
	*) toast "nothing to open here" ;;
	esac
}
handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) || return 0
	case "$EV" in
	KEY:i) do_add ;;
	KEY:e) do_edit ;;
	KEY:d) do_remove ;;
	KEY:v) do_value v ;;
	KEY:y) do_value y ;;
	KEY:m) do_rotated ;;
	KEY:x) do_mode ;;
	KEY:z) do_crypt ;;
	KEY:U) do_restore ;;
	KEY:c) do_clean ;;
	KEY:T) if ((SHEET == 2)); then start_deep; else not_here T "it searches all commits, on LEAKS"; fi ;;
	KEY:r) start_scan ;;
	esac
	return 0
}

# --- Without the screen --------------------------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_FILES_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_DT_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'secrets: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}
scan_now() { # the scan in the open ; 1 = it was cut short. A signal ends what it started
	local rc
	load_roots
	bg_dir || return 1
	(scan_job) >"$BG_DIR/scan" 2>/dev/null </dev/null &
	trap 'kill '"$!"' 2>/dev/null; exit 143' INT TERM HUP
	wait $!
	trap - INT TERM HUP
	scan_take "$BG_DIR/scan"
	rc=$?
	merge
	return $rc
}
tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	need_libs --check || return 3
	ck_begin secrets "$@" || return "$CK_RC"
	trap bg_cleanup EXIT
	scan_now || ck_add unknown - "the answer was cut short: is the temporary folder full?"
	rw_check
	ck_end
}
list_all() { # [json]
	local i j rc=0 a b AW MW
	need_libs --list || return 1
	trap bg_cleanup EXIT
	scan_now || {
		printf 'secrets: the answer was cut short: is the temporary folder full?\n' >&2
		return 1
	}
	if [[ -n ${1:-} ]]; then
		js_open secrets
		js_val partial "$PARTIAL"
		js_table folders
		for ((i = 0; i < ${#RT_P[@]}; i++)); do js_row folder "${RT_P[$i]}" depth# "${RT_D[$i]}"; done
		js_table files
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == 0 && ${Y_KIND[$i]} == file ]] || continue
			j=${Y_ARG[$i]}
			mode_word "$j"
			age_word "${SF_TIME[$j]}"
			js_row file "${SF_PATH[$j]}" state "${Y_VAL[$i]}" what "${SF_WHAT[$j]}" mode "${MW#-}" owner "${SF_OWN[$j]}" git "${SF_GIT[$j]}" age_days# "${AW%d}" note "${Y_NOTE[$i]}"
		done
		js_table keys
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == 1 && ${Y_KIND[$i]} != group ]] || continue
			a=${Y_ARG[$i]%%,*} b=${Y_ARG[$i]#*,}
			js_row file "${SF_PATH[$a]}" line# "${b%%,*}" name "${Y_KEY[$i]}" looks_like "${Y_VAL[$i]}" bytes# "${Y_X[$i]}" note "${Y_NOTE[$i]}"
		done
		js_table leaks
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_KIND[$i]} == leak ]] && js_row file "${Y_ARG[$i]}" line# "${Y_KEY[$i]##*:}" kind "${Y_VAL[$i]}" where "${Y_X[$i]}"
		done
		js_table ages
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == 3 ]] && js_row secret "${Y_KEY[$i]}" days# "${Y_VAL[$i]% days}" since "${Y_X[$i]}" from "${Y_NOTE[$i]}"
		done
		js_table stores
		for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
			[[ ${Y_SH[$i]} == 4 && ${Y_KIND[$i]} != group ]] && js_row name "${Y_KEY[$i]}" state "${Y_VAL[$i]}" note "${Y_NOTE[$i]}"
		done
		js_close
		return 0
	fi
	printf '\n  SECRETS %s · names only, never a value\n' "$TOOLBOX_VERSION"
	((${#RT_P[@]})) || printf '\n  No folder is set, so nothing was read. Add one: toolbox secrets folder-add FOLDER\n'
	rw_plain
	[[ -z $PARTIAL ]] || printf '\n  Not everything was read: %s\n' "$PARTIAL"
	printf '\n'
}
cli_file() { # path -> FI ; 1 = said
	local i
	for ((i = 0; i < ${#SF_PATH[@]}; i++)); do
		[[ ${SF_PATH[$i]} == "$1" || ${SF_PATH[$i]} -ef $1 ]] && FI=$i && return 0
	done
	cli_bad "no secret file \"$1\" in your folders (see --list; folder-add adds one)"
}
cli_key() { # file-index name -> KL ; 1 = said
	local i n=0 l=""
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do
		[[ ${Y_SH[$i]} == 1 && ${Y_KIND[$i]} == key && ${Y_KEY[$i]} == "$2" && ${Y_ARG[$i]} == "$1",* ]] || continue
		l=${Y_ARG[$i]#*,} l=${l%%,*} n=$((n + 1))
	done
	KL=$l
	((n == 1)) && return 0
	if ((n)); then cli_bad "$2 is in this file $n times: use the screen"; else cli_bad "no key \"$2\" in this file (see --list)"; fi
}
cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 t d i
	shift
	WHY="" RC=1
	if [[ $v == folder-* ]]; then
		load_roots
		if [[ $v == folder-add ]]; then
			root_add "$1" "${2:-6}"
			return
		fi
		pf_typed t "$1" "$PWD"
		t=${t%/}
		pf_real d "$t/" || d=$t # the folder may be gone
		for i in ${RT_P[@]+"${RT_P[@]}"}; do
			[[ $i == "$d" || $i == "$t" ]] && root_remove "$i" && return
			[[ $i == "$d" || $i == "$t" ]] && return
		done
		cli_same "$1 is not on the list"
		return
	fi
	scan_now || {
		cli_bad "the folders could not be read"
		return
	}
	cli_file "$1" || return
	case $v in
	add)
		good_name "$2" || {
			cli_bad "a name has letters, digits and _, and no digit in front"
			return
		}
		key_new "$FI" "$2"
		;;
	edit | remove | rotated)
		cli_key "$FI" "$2" || return
		case $v in
		edit) set_key "$FI" "$KL" "$2" ;;
		remove) key_remove "$FI" "$KL" "$2" ;;
		*) key_rotated "$FI" "$KL" "$2" ;;
		esac
		;;
	fix-mode) mode_fix "$FI" ;;
	encrypt) file_encrypt "$FI" "$2" "${3:-age}" ;;
	decrypt) file_decrypt "$FI" ;;
	esac
	wipe
}
usage() { # the header without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 5)) && [[ $l == *====* ]] && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main ------------------------------------------------------------------------------------------
main() {
	if ! need_libs "the TUI"; then exit 1; fi
	TUI_TITLE="SECRETS"
	TUI_DWG="SCT-033"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	start_scan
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
		_j=""
		[[ "$*" == *--json* ]] && _j=1
		list_all "$_j"
		exit $?
		;;
	"") ;;
	*)
		if need_libs "$1"; then
			act_cli secrets "$@"
			exit $?
		fi
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		list_all
		exit $?
	fi
	main
fi
