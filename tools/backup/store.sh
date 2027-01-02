# store.sh: what a job's own options add (sourced by run.sh; no lib/tui.sh here).
#
# jobs.conf has 8 fields. Anything after them is "key=value", one per field, in
# any order. These are strict: a job with one that is unknown, doubled, empty or
# not usable does not run at all, because a backup without its encryption or its
# copy is not the backup that was asked for. Field 8 keeps its old, lenient reading.
#
#   encrypt= identity=                 bk_enc / bk_dec, .age and .gpg files
#   copy= copy_keep= bwlimit=          a copy on another machine (co_*)
#   keep_daily= … keep_yearly=         retention by age classes (BK_KEEP_AWK)
#   engine= password=                  restic / borg (engine.sh)
#   password= ca=                      the login of elastic and mongodb jobs (types.sh)
#   notify= notify_when= ping=         bk_tell, bk_ping
#   timeout= window= outside= nice= ionice=
#   image=                             the helper image of volume jobs

NT_LIB="${SCRIPT_DIR}/../../lib/notify.sh"
# shellcheck source=../../lib/notify.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
# A lone copy cannot judge who may read a secret, so it uses none.
[[ -n ${_NOTIFY_LIB_LOADED:-} ]] || nt_closed() { NT_ERR="lib/notify.sh from the toolbox is needed to check $1" && return 1; }

BK_XKEYS=" encrypt identity copy copy_keep bwlimit keep_daily keep_weekly keep_monthly keep_yearly engine password ca notify notify_when ping timeout window outside nice ionice image "
BK_OKEYS=" mode level min_free user pre post drill drill_query drill_space mount "
BK_LOSS="without the private key (or the passphrase file) these backups are lost: keep a second copy of it away from this machine"

bk_trim() { # var text
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	printf -v "$1" '%s' "${_t%"${_t##*[![:space:]]}"}"
}

bk_xrest() { # raw-line -> XR, what stands after the 8 fields
	local i
	XR=${1%$'\r'}
	for ((i = 0; i < 8; i++)); do
		[[ $XR == *"|"* ]] || { XR="" && return 1; }
		XR=${XR#*|}
	done
	[[ -n $XR ]]
}

bk_x() { # raw-line key -> XO ("" + 1 when it is not set)
	local p
	XO=""
	bk_xrest "$1" || return 1
	XR+="|"
	while [[ -n $XR ]]; do
		bk_trim p "${XR%%|*}"
		XR=${XR#*|}
		[[ $p == "$2="* ]] && XO=${p#"$2="} && return 0
	done
	return 1
}

bk_xp() { # raw-line key -> XO, a path (C:\x as /c/x)
	bk_x "$1" "$2" || return 1
	bk_unwin "$XO"
	XO=$BU
}

bk_xtail() { # raw-line -> XT, its options after field 8 as " | k=v | k=v"
	local p
	XT=""
	bk_xrest "$1" || return 0
	XR+="|"
	while [[ -n $XR ]]; do
		bk_trim p "${XR%%|*}"
		XR=${XR#*|}
		[[ -z $p ]] || XT+=" | $p"
	done
}

bk_old_unknown() { # options (field 8) -> OU, the keys nobody reads there
	local p k rest="$1;"
	OU=""
	while [[ -n $rest ]]; do
		bk_trim p "${rest%%;*}"
		rest=${rest#*;}
		k=${p%%=*}
		[[ -z $p || ($k =~ ^[a-z_]+$ && $BK_OKEYS == *" $k "*) ]] || OU+="${OU:+, }${k:0:30}"
	done
	[[ -n $OU ]]
}

bk_hhmm() { # HH:MM -> HM, minutes of the day
	[[ $1 =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || return 1
	HM=$((10#${BASH_REMATCH[1]} * 60 + 10#${BASH_REMATCH[2]}))
}

bk_xcheck() { # raw-line, after BJ_* are set -> BJ_BAD
	local rest p k v seen=" " i
	local encrypt="" identity="" copy="" copy_keep="" bwlimit="" keep_daily="" keep_weekly="" keep_monthly="" keep_yearly=""
	local engine="" password="" ca="" notify="" notify_when="" ping="" timeout="" window="" outside="" nice="" ionice="" image=""
	# One of the new names in the old field: taken for an unknown word it would be ignored.
	rest="$BJ_OPT;"
	while [[ -n $rest ]]; do
		bk_trim p "${rest%%;*}"
		rest=${rest#*;}
		k=${p%%=*}
		[[ $k =~ ^[a-z_]+$ && $BK_XKEYS == *" $k "* ]] || continue
		BJ_BAD="$k= needs a field of its own, after the options ( | $k=… )"
		return 1
	done
	# These two can be wrong by what is not there: user= without its password file.
	bk_xrest "$1" || [[ $BJ_TYPE == elastic || $BJ_TYPE == mongodb ]] || return 0
	rest="${XR:-}|"
	while [[ -n $rest ]]; do
		bk_trim p "${rest%%|*}"
		rest=${rest#*|}
		[[ -n $p ]] || continue
		k=${p%%=*} v=${p#*=}
		if [[ ! $k =~ ^[a-z_]+$ || $BK_XKEYS != *" $k "* || $p != *=* ]]; then
			BJ_BAD="unknown option \"${k:0:30}\" after the options field"
			[[ $k =~ ^[a-z_]+$ && $BK_OKEYS == *" $k "* ]] && BJ_BAD="$k= belongs in field 8, the options"
		elif [[ $seen == *" $k "* ]]; then
			BJ_BAD="$k= is there twice"
		elif [[ -z $v || $v == *[[:cntrl:]]* ]]; then
			BJ_BAD="$k= has no usable value"
		else
			seen+="$k "
			printf -v "$k" '%s' "$v" # one of BK_XKEYS: a local of this function
			continue
		fi
		return 1
	done
	for k in identity password ca; do
		bk_unwin "${!k}"
		[[ -z ${!k} || $BU == /?* ]] || BJ_BAD="$k= needs the full path of a file"
	done
	if [[ -n $encrypt ]]; then
		bk_unwin "${encrypt#*:}"
		case $encrypt in
		age:age1* | gpg:*) [[ $encrypt =~ ^age:age1[a-z0-9]+$ || $encrypt =~ ^gpg:([0-9A-Fa-f]{40}|[0-9A-Fa-f]{64})$ || $BU == /?* ]] || BJ_BAD="encrypt=gpg: a full fingerprint (40 hex digits) or the path of a public key file" ;;
		age:* | pass:*) [[ $BU == /?* ]] || BJ_BAD="encrypt=${encrypt%%:*}: the full path of a file" ;;
		*) BJ_BAD="encrypt= is age:FILE, age:age1…, gpg:FINGERPRINT, gpg:FILE or pass:FILE" ;;
		esac
	fi
	[[ -z $copy ]] || co_conf "$copy" || BJ_BAD="copy= is rsync:[user@]host:/folder or rclone:remote:folder (letters, digits, . _ / - only)"
	case $engine in
	"")
		case $BJ_TYPE in
		elastic)
			[[ -z $encrypt$identity$copy ]] || BJ_BAD="encrypt= and copy= are not for elastic jobs: the server writes straight into its repository"
			if bk_opt "$BJ_OPT" user && [[ -n $BO && -z $password ]]; then BJ_BAD="user= needs password=FILE"; fi
			;;
		mongodb)
			bk_opt "$BJ_OPT" user || BO=""
			if [[ -n $BO$password && $BJ_SRC == docker:* ]]; then
				BJ_BAD="password= and user= are not for docker: sources of mongodb, the container's own environment has the login"
			elif [[ -n $BO && -z $password || -z $BO && -n $password ]]; then BJ_BAD="password=FILE and user= go together"; fi
			;;
		*) [[ -z $password ]] || BJ_BAD="password= is for engine=restic or engine=borg, and for elastic and mongodb jobs" ;;
		esac
		[[ -z $ca || $BJ_TYPE == elastic ]] || BJ_BAD="ca= is for elastic jobs"
		;;
	restic | borg)
		if [[ $BJ_TYPE != folder ]]; then
			BJ_BAD="engine= is for folder jobs"
		elif [[ -z $password ]]; then
			BJ_BAD="engine=$engine needs password=FILE"
		elif [[ -n $encrypt$copy ]]; then
			BJ_BAD="engine=$engine encrypts by itself and makes no copies: leave encrypt= and copy= out"
		elif bk_opt "$BJ_OPT" mode; then
			BJ_BAD="mode= and engine= do not go together"
		fi
		;;
	*) BJ_BAD="engine= is restic or borg" ;;
	esac
	if [[ -n $encrypt$copy && $BJ_TYPE == folder ]] && bk_opt "$BJ_OPT" mode && [[ $BO == rsync ]]; then
		BJ_BAD="mode=rsync makes a folder: encrypt= and copy= need tar archives"
	fi
	for k in copy_keep keep_daily keep_weekly keep_monthly keep_yearly timeout nice bwlimit; do
		[[ -z ${!k} || ${!k} =~ ^[0-9]{1,5}$ ]] || BJ_BAD="$k= is a number"
	done
	if [[ -n $keep_daily$keep_weekly$keep_monthly$keep_yearly && $BJ_KEEP =~ ^0*$ ]]; then
		BJ_BAD="keep 0 keeps every snapshot: with keep_daily= and the like it has to be 1 or more"
	fi
	[[ -z $copy_keep$bwlimit || -n $copy ]] || BJ_BAD="copy_keep= and bwlimit= need copy="
	[[ -z $bwlimit || $bwlimit =~ [1-9] ]] || BJ_BAD="bwlimit= is a number of KB per second"
	[[ -z $timeout || $timeout =~ [1-9] ]] || BJ_BAD="timeout= is a number of minutes"
	[[ -z $nice || ! $nice =~ ^[0-9]+$ ]] || ((10#$nice <= 19)) || BJ_BAD="nice= is 0 to 19"
	case $ionice in "" | idle | low) ;; *) BJ_BAD="ionice= is idle or low" ;; esac
	if [[ -n $window ]]; then
		bk_hhmm "${window%%-*}" && i=$HM && bk_hhmm "${window#*-}" && [[ $i != "$HM" ]] || BJ_BAD="window= is HH:MM-HH:MM"
	fi
	case $outside in "" | skip | wait) [[ -z $outside || -n $window ]] || BJ_BAD="outside= needs window=" ;; *) BJ_BAD="outside= is skip or wait" ;; esac
	[[ -z $notify || $notify =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || BJ_BAD="notify= is the name of a channel (toolbox notify)"
	case $notify_when in "" | problem | always) [[ -z $notify_when || -n $notify ]] || BJ_BAD="notify_when= needs notify=" ;; *) BJ_BAD="notify_when= is problem or always" ;; esac
	case $ping in "" | yes) ;; *) BJ_BAD="ping= is yes; the address itself is kept apart (P, or --ping $BJ_ID)" ;; esac
	if [[ -n $image ]]; then
		[[ $BJ_TYPE == volume ]] || BJ_BAD="image= is for volume jobs"
		[[ $image =~ ^[a-z0-9][A-Za-z0-9._/:@-]*$ ]] || BJ_BAD="image= is not an image name"
	fi
	[[ -z $BJ_BAD ]]
}

# --- Encryption -----------------------------------------------------------------
# The stream is encrypted before it reaches the disk. age and gpg need only a public
# key for that, so a scheduled run holds no secret; pass:FILE is the second choice.

bk_crypt_conf() { # raw-line -> CR_KIND (age | gpg | pass | "") CR_TO CR_ID (age's private key file) CR_X (suffix)
	CR_KIND="" CR_TO="" CR_X="" CR_ID="" CR_ASK=0
	bk_xp "$1" identity && CR_ID=$XO
	bk_x "$1" encrypt || return 0
	CR_KIND=${XO%%:*}
	CR_TO=${XO#*:}
	[[ $CR_TO == age1* || $CR_TO != *[/\\]* ]] || { bk_unwin "$CR_TO" && CR_TO=$BU; }
	CR_X=.gpg
	[[ $CR_KIND != age ]] || CR_X=.age
}

bk_enc() { # stdin -> stdout, encrypted as the job asks (plain when it does not)
	case $CR_KIND in
	"") cat ;;
	age) if [[ $CR_TO == age1* ]]; then age -r "$CR_TO"; else age -R "$CR_TO"; fi ;;
	gpg)
		if [[ $CR_TO == /* ]]; then
			gpg --batch --no-tty --quiet --compress-algo none --trust-model always --recipient-file "$CR_TO" --encrypt
		else gpg --batch --no-tty --quiet --compress-algo none --trust-model always -r "$CR_TO" --encrypt; fi
		;;
	pass) gpg --batch --no-tty --quiet --compress-algo none --pinentry-mode loopback --passphrase-file "$CR_TO" --cipher-algo AES256 --symmetric ;;
	*) return 1 ;;
	esac
}

bk_enc_ready() { # 0 = this job can encrypt now ; 1 + BR_MSG. Tried out, before anything is read.
	local p=gpg m e
	[[ -n $CR_KIND ]] || return 0
	[[ $CR_KIND != age ]] || p=age
	command -v "$p" >/dev/null 2>&1 || {
		BR_MSG="$p is not installed, and the job asks for encryption: nothing was written"
		return 1
	}
	if [[ $CR_KIND == pass ]]; then
		nt_closed "$CR_TO" && [[ -s $CR_TO ]] || {
			BR_MSG="passphrase file: ${NT_ERR:-$CR_TO is empty}"
			return 1
		}
	elif [[ $CR_TO == /* ]]; then
		[[ -f $CR_TO && -r $CR_TO ]] || {
			BR_MSG="public key file not found: $CR_TO"
			return 1
		}
		# Who can change this file decides who can read the backups.
		case ${OSTYPE:-} in msys* | cygwin*) m=----------- ;; *) m=$(LC_ALL=C ls -ldL "$CR_TO" 2>/dev/null) ;; esac
		case $m in ?????w* | ????????w*)
			BR_MSG="other users can change $CR_TO: chmod go-w it"
			return 1
			;;
		esac
	fi
	e=$(printf 'toolbox' | bk_enc 2>&1 >/dev/null | tail -n 1)
	[[ $(printf 'toolbox' | bk_enc 2>/dev/null | wc -c) -gt 50 ]] || {
		BR_MSG="$p cannot encrypt for $CR_TO${e:+: $e}"
		return 1
	}
}

bk_dec() { # snapshot (or its .part) : the content, decrypted ; fails when it was changed
	local -a g=(gpg --batch --quiet --no-tty --pinentry-mode error)
	case ${1%.part} in
	*.age) age -d -i "$CR_ID" "$1" ;;
	*.gpg)
		((!CR_ASK)) || g=(gpg --quiet)
		[[ $CR_KIND != pass ]] || g=(gpg --batch --quiet --no-tty --pinentry-mode loopback --passphrase-file "$CR_TO")
		"${g[@]}" --decrypt "$1"
		;;
	*) cat -- "$1" ;;
	esac
}

bk_unz() { # snapshot : its unpacked content ; fails when a step does
	local -a p
	case ${1%.part} in
	*.age | *.gpg)
		bk_dec "$1" | gzip -dc
		p=("${PIPESTATUS[@]}")
		((p[0] == 0 && p[1] == 0))
		;;
	*) gzip -dc "$1" ;;
	esac
}

bk_key_ok() { # snapshot : 0 = it can be read here ; 1 + KEY_WHY. Call it with the checksum compared already.
	local l=""
	KEY_WHY=""
	case ${1%.part} in
	*.age)
		if ! command -v age >/dev/null 2>&1; then
			KEY_WHY="age is not installed"
		elif [[ -z $CR_ID ]]; then
			KEY_WHY="no private key here (identity=FILE)"
		elif ! nt_closed "$CR_ID"; then
			KEY_WHY=$NT_ERR
		elif ((!CR_ASK)); then
			# Any other kind of key may ask for a passphrase on the terminal, and hang.
			while IFS= read -r l || [[ -n $l ]]; do [[ -z $l || $l == \#* ]] || break; done <"$CR_ID"
			[[ $l == AGE-SECRET-KEY-* ]] || KEY_WHY="the key in $CR_ID may ask for a passphrase"
		fi
		;;
	*.gpg)
		if ! command -v gpg >/dev/null 2>&1; then
			KEY_WHY="gpg is not installed"
		elif [[ $CR_KIND == pass ]] && ! nt_closed "$CR_TO"; then KEY_WHY=$NT_ERR; fi
		;;
	*) return 0 ;;
	esac
	[[ -z $KEY_WHY ]] || return 1
	[[ $(bk_dec "$1" 2>/dev/null | head -c 1 | wc -c) -eq 1 ]] && return 0
	KEY_WHY="the key that is here does not open it"
	return 1
}

# --- Retention by age classes -----------------------------------------------------
# in:  C|last|daily|weekly|monthly|yearly|YYYYMMDD (the last day that is not "future"),
#      then the snapshots, oldest first: name|YYYYMMDD-HHMMSS|1 (checked good) or 0
# out: K|name|why   kept          D|name|why   goes
#      U|name|why   left alone: not checked, damaged, far too small or from the future.
#                   It fills no slot, and only a person deletes it.
# A class counts periods that have a good snapshot, newest first, and keeps the newest
# of each. Days come from the name, local time as it was: a clock change moves nothing.
BK_KEEP_AWK='
function week(s,   y, m, d, era, yoe, doy) { # weeks since 1970, Monday first
	y = substr(s, 1, 4) + 0; m = substr(s, 5, 2) + 0; d = substr(s, 7, 2) + 0
	if (m <= 2) y--
	era = int(y / 400); yoe = y - era * 400
	doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return int((era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468 + 3) / 7)
}
BEGIN { FS = "|" }
$1 == "C" { for (i = 1; i <= 5; i++) lim[i] = $(i + 1) + 0; if (lim[1] < 1) lim[1] = 1; until = $7 + 0; next }
NF >= 3 { n++; name[n] = $1; ts[n] = $2; good[n] = $3 }
END {
	split("newest daily weekly monthly yearly", word, " ")
	for (i = n; i > 0; i--) {
		day = substr(ts[i], 1, 8)
		if (good[i] != 1) { out[i] = "U|" name[i] "|no good check, it does not count"; continue }
		if (day + 0 > until) { out[i] = "U|" name[i] "|its date is in the future"; continue }
		p[1] = i; p[2] = day; p[3] = week(day); p[4] = substr(day, 1, 6); p[5] = substr(day, 1, 4)
		why = ""
		for (c = 1; c <= 5; c++) {
			if (cnt[c] >= lim[c] || (cnt[c] && last[c] == p[c])) continue
			cnt[c]++; last[c] = p[c]
			why = why (why == "" ? "" : ", ") word[c]
		}
		out[i] = (why != "" ? "K|" name[i] "|" why : "D|" name[i] "|not needed by any class")
	}
	for (i = 1; i <= n; i++) print out[i]
}'

bk_classes() { # raw-line -> GC ("daily|weekly|monthly|yearly") ; 1 when none is set
	local k a=0
	GC=""
	for k in keep_daily keep_weekly keep_monthly keep_yearly; do
		bk_x "$1" "$k" && a=1
		XO=${XO:-0}
		GC+="${GC:+|}$((10#$XO))"
	done
	((a))
}

bk_good() { # job-id : names with the last check "ok", one per line, without the far too small ones
	{
		[[ ! -r $BK_STATE/$1.small ]] || sed 's/^/S|/' "$BK_STATE/$1.small"
		[[ ! -r $BK_STATE/verify.list ]] || cat -- "$BK_STATE/verify.list"
	} | LC_ALL=C awk -F '|' '$1 == "S" { s[$2] = 1; next } { v[$1] = $2 } END { for (n in v) if ((v[n] == "ok" || v[n] == "sum") && !(n in s)) print n }'
}

bk_plan_of() { # id keep good-names snapshots... (oldest first) : after bk_classes -> PLAN, lines of BK_KEEP_AWK
	local id=$1 keep=$2 good=$'\n'$3$'\n' n day
	shift 3
	day=$(date '+%Y%m%d')
	PLAN=$({
		# One day on: a machine one time zone ahead may write here too.
		printf 'C|%s|%s|%s\n' "$((10#$keep))" "$GC" "$((day + 1))"
		for n in "$@"; do
			n=${n##*/}
			day=${n#"$id-"}
			if [[ $good == *$'\n'"$n"$'\n'* ]]; then printf '%s|%s|1\n' "$n" "${day:0:15}"; else printf '%s|%s|0\n' "$n" "${day:0:15}"; fi
		done
	} | LC_ALL=C awk "$BK_KEEP_AWK")
}

bk_plan_gone() { # -> PG, the names PLAN lets go ; none unless a good one stays
	local l k=0
	PG=()
	while IFS= read -r l; do
		case $l in K\|*) k=1 ;; D\|*) l=${l#D|} && PG+=("${l%%|*}") ;; esac
	done <<<"$PLAN"
	((k)) || PG=()
}

# --- Copies on another machine -----------------------------------------------------
# state/<id>.remote   target|name|crc size|epoch, one line per copy that arrived whole.
#                     Retention there looks at these names only, so what somebody else,
#                     or another machine, keeps in the same folder is never touched.
# state/<id>.up       target|name while an upload runs: its rest is removed next time.
# state/<id>.copy     rc|epoch|when|secs|name|msg, the last copy

co_conf() { # copy= value -> CO_KIND CO_HOST CO_DIR CO_TO ; 1 when it is not one
	local re='^rsync:(([A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*):(/[A-Za-z0-9._/-]*[A-Za-z0-9._-])/*$'
	# No ":" in front and no "," in it: rclone reads those as a remote made up on the
	# spot, which can name a command to run.
	local rc='^rclone:([A-Za-z0-9_][A-Za-z0-9_.-]*):([A-Za-z0-9._/-]*[A-Za-z0-9._-])/*$'
	CO_TO=$1 CO_KIND="" CO_HOST="" CO_DIR=""
	[[ ${1#*:}/ != *../* ]] || return 1
	if [[ $1 =~ $re ]]; then
		CO_KIND=rsync CO_HOST=${BASH_REMATCH[1]} CO_DIR=${BASH_REMATCH[3]}
	elif [[ $1 =~ $rc ]]; then
		CO_KIND=rclone CO_HOST=${BASH_REMATCH[1]} CO_DIR=${BASH_REMATCH[2]}
	else return 1; fi
}

co_ssh() { ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "$CO_HOST" "$1" </dev/null; }
co_rc() { rclone --ask-password=false --contimeout 15s "$@" </dev/null; }

co_ready() { # 1 + CO_ERR when the programs are not here
	local p w="rsync ssh"
	CO_ERR=""
	[[ $CO_KIND == rsync ]] || w=rclone
	for p in $w; do command -v "$p" >/dev/null 2>&1 || CO_ERR="$p is not installed"; done
	[[ -z $CO_ERR ]]
}

co_fail() { # what errfile -> CO_ERR ; 1
	local l
	l=$(grep -v '^[[:space:]]*$' "$2" 2>/dev/null | tail -n 1)
	CO_ERR="$1${l:+: ${l:0:200}}"
	return 1
}

co_ls() { # names in the folder there, one per line
	if [[ $CO_KIND == rsync ]]; then
		co_ssh "[ -d '$CO_DIR' ] || exit 0; ls -1A '$CO_DIR'"
	else
		co_rc lsf --max-depth 1 --files-only "$CO_HOST:$CO_DIR"
		case $? in 0 | 3) ;; *) return 1 ;; esac # 3: there is no such folder yet
	fi
}

co_send() { # local-file remote-name bwlimit
	if [[ $CO_KIND == rsync ]]; then
		rsync -t --partial ${3:+"--bwlimit=$3"} -e 'ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4' -- "$1" "$CO_HOST:$CO_DIR/$2" </dev/null
	else co_rc copyto --retries 2 ${3:+--bwlimit "${3}K"} -- "$1" "$CO_HOST:$CO_DIR/$2"; fi
}

co_sum() { # remote-name "crc size" local-file : 0 = what lies there is the local file
	local h a b
	if [[ $CO_KIND == rsync ]]; then
		read -r a b _ <<<"$(co_ssh "cksum <'$CO_DIR/$1'")"
		[[ "$a $b" == "$2" ]]
		return
	fi
	# A hash the storage keeps by itself, else the file is read back.
	for h in MD5 SHA1 SHA256; do
		a=$(co_rc hashsum "$h" "$CO_HOST:$CO_DIR/$1" 2>/dev/null) || continue
		a=${a%% *}
		[[ $a =~ ^[0-9a-f]{32,64}$ ]] || continue
		b=$(co_rc hashsum "$h" "$3" 2>/dev/null)
		[[ ${b%% *} == "$a" ]]
		return
	done
	read -r a b _ <<<"$(co_rc cat "$CO_HOST:$CO_DIR/$1" | cksum)"
	[[ "$a $b" == "$2" ]]
}

co_mv() { # from to
	if [[ $CO_KIND == rsync ]]; then co_ssh "mv -f '$CO_DIR/$1' '$CO_DIR/$2'"; else co_rc moveto -- "$CO_HOST:$CO_DIR/$1" "$CO_HOST:$CO_DIR/$2"; fi
}

co_del() { # names... : each was checked with bk_is_snap by the caller
	local n
	for n in "$@"; do
		if [[ $CO_KIND == rsync ]]; then
			co_ssh "cd '${CO_DIR:?}' && rm -f './${n:?}'" || return 1
		else co_rc deletefile -- "$CO_HOST:${CO_DIR:?}/${n:?}" || return 1; fi
	done
}

co_unfinished() { # id : remove what an upload of ours left half done
	local t n f="${BK_STATE:?}/$1.up"
	[[ -r $f ]] || return 0
	IFS='|' read -r t n <"$f" || true
	if [[ $t == "$CO_TO" ]] && bk_is_snap "$n" "$1"; then
		co_del ".$n.part" 2>/dev/null || [[ $CO_KIND == rclone ]] || return 0
		co_del ".$n.manifest.part" 2>/dev/null
	fi
	rm -f -- "${f:?}"
}

co_put() { # id snapshot bwlimit errfile -> 0 it is there, whole ; 1 + CO_ERR
	local n=${2##*/} ls mc up="${BK_STATE:?}/$1.up"
	bk_is_snap "$n" "$1" && [[ -f $2 && -f $2.manifest ]] && bk_mf_read "$2.manifest" && [[ $BMF_CK == *" "* ]] || {
		CO_ERR="$n has no manifest to compare the copy with"
		return 1
	}
	bk_cksum "$2"
	[[ $BCK == "$BMF_CK" ]] || {
		CO_ERR="$n is damaged here: not copied"
		return 1
	}
	: >"$4"
	ls=$(co_ls 2>"$4") || {
		co_fail "cannot look into $CO_TO" "$4"
		return 1
	}
	if [[ $'\n'$ls$'\n' == *$'\n'"$n"$'\n'* ]]; then
		co_sum "$n" "$BMF_CK" "$2" 2>>"$4" && return 0
		CO_ERR="another $n is there already: left alone"
		return 1
	fi
	co_unfinished "$1"
	printf '%s|%s\n' "$CO_TO" "$n" >"$up"
	if [[ $CO_KIND == rsync ]]; then
		# Made here with our mode: rsync keeps that of a file that is there.
		co_ssh "umask 077; mkdir -p '$CO_DIR' && : >'$CO_DIR/.$n.part' && : >'$CO_DIR/.$n.manifest.part'" 2>"$4" || {
			co_fail "cannot write to $CO_DIR there" "$4"
			return 1
		}
	fi
	co_send "$2" ".$n.part" "$3" >/dev/null 2>"$4" && co_send "$2.manifest" ".$n.manifest.part" "$3" >/dev/null 2>"$4" || {
		co_fail "the upload failed" "$4"
		return 1
	}
	bk_cksum "$2.manifest"
	mc=$BCK
	co_sum ".$n.part" "$BMF_CK" "$2" 2>"$4" && co_sum ".$n.manifest.part" "$mc" "$2.manifest" 2>"$4" || {
		co_fail "what arrived is not what was sent" "$4"
		return 1
	}
	# The manifest first: a snapshot is never there without it.
	co_mv ".$n.manifest.part" "$n.manifest" 2>"$4" && co_mv ".$n.part" "$n" 2>"$4" && co_sum "$n" "$BMF_CK" "$2" 2>"$4" || {
		co_fail "the copy could not get its name" "$4"
		return 1
	}
	rm -f -- "${up:?}"
	printf '%s|%s|%s|%s\n' "$CO_TO" "$n" "$BMF_CK" "$(date +%s)" >>"$BK_STATE/$1.remote"
}

co_known() { # id -> CK, names this machine copied to CO_TO, oldest first
	local t n _
	CK=()
	[[ -r $BK_STATE/$1.remote ]] || return 0
	while IFS='|' read -r t n _; do
		[[ $t == "$CO_TO" ]] && bk_is_snap "$n" "$1" && CK+=("$n")
	done <<<"$(LC_ALL=C sort -t '|' -k 2,2 "$BK_STATE/$1.remote")"
	return 0
}

co_plan() { # id keep raw-line -> CG, copies to remove ; 1 + CO_ERR when the folder cannot be read
	local ls n i good="" keep=$2
	local -a have=()
	CG=()
	co_known "$1"
	((${#CK[@]})) || return 0
	ls=$(co_ls 2>/dev/null) || {
		CO_ERR="cannot look into $CO_TO"
		return 1
	}
	for n in "${CK[@]}"; do [[ $'\n'$ls$'\n' == *$'\n'"$n"$'\n'* ]] && have+=("$n"); done
	((${#have[@]} > 1)) || return 0
	if bk_x "$3" copy_keep; then
		keep=$((10#$XO))
	elif bk_classes "$3"; then
		# Each was compared after its upload: all count as good here, but for the far
		# too small ones.
		for n in "${have[@]}"; do
			[[ -r $BK_STATE/$1.small ]] && grep -qxF -- "$n" "$BK_STATE/$1.small" || good+="$n"$'\n'
		done
		bk_plan_of "$1" "$keep" "$good" "${have[@]}"
		bk_plan_gone
		CG=(${PG[@]+"${PG[@]}"})
		return 0
	fi
	((keep > 0)) || return 0
	for ((i = 0; i < ${#have[@]} - keep; i++)); do CG+=("${have[i]}"); done
	return 0
}

co_prune() { # id : remove CG there and forget them here -> CGN, how many
	local n f="$BK_STATE/$1.remote" a b r
	CGN=0
	for n in ${CG[@]+"${CG[@]}"}; do
		bk_is_snap "$n" "$1" || continue
		# The snapshot before its manifest: one without a manifest would look damaged.
		co_del "$n" "$n.manifest" 2>/dev/null || {
			CO_ERR="could not remove $n there"
			return 1
		}
		CGN=$((CGN + 1))
		while IFS='|' read -r a b r; do [[ $a == "$CO_TO" && $b == "$n" ]] || printf '%s|%s|%s\n' "$a" "$b" "$r"; done <"$f" >"$f.part.$$" &&
			mv -f -- "$f.part.$$" "$f"
	done
	return 0
}

bk_copy() { # id snapshot keep raw-line small(0|1) -> 0 ; 1 + CO_ERR ; writes state/<id>.copy
	local t0 rc=0 err="${BK_STATE:?}/.copy.$1.$$" m="" bw=""
	bk_x "$4" copy && co_conf "$XO" || return 0
	bk_x "$4" bwlimit && bw=$((10#$XO))
	t0=$(date +%s)
	bk_say "copy     ${2##*/} → $CO_TO …"
	if co_ready && co_put "$1" "$2" "$bw" "$err"; then
		m="copied to $CO_TO"
		if [[ $5 == 1 ]]; then
			m+=", the old copies stay"
		elif co_plan "$1" "$3" "$4" && co_prune "$1"; then
			((CGN == 0)) || m+=", $CGN old one(s) removed there"
		else m+=" ($CO_ERR)"; fi
		bk_log "$1" copy "${2##*/}: $m"
	else
		rc=1 m=$CO_ERR
		bk_log "$1" failed "copy of ${2##*/}: $m"
	fi
	rm -f -- "${err:?}"
	printf '%s|%s|%s|%s|%s|%s\n' "$rc" "$t0" "$(date '+%Y-%m-%d %H:%M:%S')" "$(($(date +%s) - t0))" "${2##*/}" "${m//|/!}" >"$BK_STATE/$1.copy"
	return "$rc"
}

bk_job_open() { # id -> BI, a job that is usable ; 2 + a message
	bk_path_fix
	bk_load && bk_find "$1" || {
		printf '%s: no such job in %s\n' "$1" "$BK_JOBS"
		return 2
	}
	BK_ID=$1
	[[ -z ${J_BAD[$BI]} ]] || {
		printf '%s: bad job line: %s\n' "$1" "${J_BAD[$BI]}"
		return 2
	}
	mkdir -p -- "$BK_STATE" 2>/dev/null
	bk_stamp
}

bk_copy_by_hand() { # --copy id [name] : bring the newest (or that) snapshot to the other machine
	local f
	bk_job_open "$1" || return
	bk_x "${J_RAW[$BI]}" copy || {
		printf '%s: the job has no copy= option\n' "$1"
		return 2
	}
	bk_unc_load
	bk_blocked "${J_OPT[$BI]}" "${J_RAW[$BI]}" && {
		printf '%s: not copied, imported and not confirmed: %s (toolbox backup --trust)\n' "$1" "$UNC_BAD"
		return 1
	}
	bk_snaps "$1" "${J_DEST[$BI]}"
	((${#BS[@]})) || {
		printf '%s: no snapshots yet\n' "$1"
		return 1
	}
	f=${BS[${#BS[@]} - 1]}
	[[ -z ${2:-} ]] || f="${J_DEST[$BI]}/${2##*/}"
	bk_is_snap "${f##*/}" "$1" && [[ -f $f ]] || {
		printf '%s: no snapshot named %s\n' "$1" "${2:-}"
		return 2
	}
	bk_gate "copy ${f##*/} to $XO" || return 1
	bk_lock "$1" || {
		printf '%s: the job is running (pid %s)\n' "$1" "$BK_LOCKPID"
		return 3
	}
	trap 'bk_unlock' EXIT
	# An old snapshot by hand: no clean-up there, which is the runs' business.
	if bk_copy "$1" "$f" 0 "${J_RAW[$BI]}" 1; then
		printf '%s: %s is at %s\n' "$1" "${f##*/}" "$CO_TO"
	else
		printf '%s: not copied: %s\n' "$1" "$CO_ERR"
		return 1
	fi
}

co_get() { # remote-name local-file
	if [[ $CO_KIND == rsync ]]; then
		rsync -t -e 'ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4' -- "$CO_HOST:$CO_DIR/$1" "$2" </dev/null
	else co_rc copyto -- "$CO_HOST:$CO_DIR/$1" "$2"; fi
}

bk_fetch() { # --fetch id [name] : list the copies, or bring one back beside the local snapshots
	local n=${2:-} ls l k=0 dest part
	bk_job_open "$1" || return
	bk_x "${J_RAW[$BI]}" copy && co_conf "$XO" || {
		printf '%s: the job has no copy= option\n' "$1"
		return 2
	}
	co_ready || {
		printf '%s: %s\n' "$1" "$CO_ERR"
		return 1
	}
	ls=$(co_ls) || {
		printf '%s: cannot look into %s\n' "$1" "$CO_TO"
		return 1
	}
	if [[ -z $n ]]; then
		printf '%s, at %s:\n' "$1" "$CO_TO"
		while IFS= read -r l; do bk_is_snap "$l" "$1" && printf '  %s\n' "$l" && k=$((k + 1)); done <<<"$ls"
		((k)) || printf '  no snapshot of this job\n'
		return 0
	fi
	bk_is_snap "$n" "$1" && [[ $'\n'$ls$'\n' == *$'\n'"$n"$'\n'* ]] || {
		printf '%s: no copy named %s (--fetch %s lists them)\n' "$1" "$n" "$1"
		return 2
	}
	dest=${J_DEST[$BI]} part="${J_DEST[$BI]}/.$n.part"
	[[ ! -e $dest/$n ]] || {
		printf '%s: %s is here already\n' "$1" "$n"
		return 1
	}
	bk_gate "fetch $n from $CO_TO into $dest" || return 1
	if bk_mount_gone "$1" "$dest" "${J_OPT[$BI]}"; then
		printf '%s: the destination is not mounted: %s\n' "$1" "$BMG"
		return 1
	fi
	mkdir -p -- "$dest" && bk_lock "$1" || {
		printf '%s: the job is running, or %s cannot be made\n' "$1" "$dest"
		return 3
	}
	BK_PART=$part
	trap 'bk_unlock' EXIT
	trap 'rm -f -- "${BK_PART:?}" "${BK_PART:?}.manifest"; bk_unlock; exit 130' INT TERM HUP
	(umask 077 && co_get "$n.manifest" "$part.manifest" && co_get "$n" "$part") && bk_mf_read "$part.manifest" && bk_cksum "$part" && [[ $BCK == *" "* && $BCK == "$BMF_CK" ]] || {
		rm -f -- "${part:?}" "${part:?}.manifest"
		printf '%s: %s did not arrive whole: nothing was kept\n' "$1" "$n"
		return 1
	}
	mv -f -- "$part.manifest" "$dest/$n.manifest" && mv -f -- "$part" "$dest/$n" || return 1
	bk_log "$1" copy "$n fetched from $CO_TO"
	printf '%s: %s is in %s, its checksum fits\n' "$1" "$n" "$dest"
}

# --- Time window, time limit, priority ------------------------------------------------

bk_in_window() { # "HH:MM-HH:MM" now-HH:MM
	local a b
	bk_hhmm "${1%%-*}" && a=$HM && bk_hhmm "${1#*-}" && b=$HM && bk_hhmm "$2" || return 1
	if ((a < b)); then ((HM >= a && HM < b)); else ((HM >= a || HM < b)); fi
}

bk_limit_on() { # seconds : end the run when they are over
	local n=$((($1 + 4) / 5))
	BK_LATE="${BK_STATE:?}/.late.$BK_ID.$$"
	rm -f -- "${BK_LATE:?}"
	set -m
	(
		for ((; n > 0; n--)); do
			sleep 5
			kill -0 $$ 2>/dev/null || exit 0
		done
		: >"$BK_LATE"
		# The shell first: it acts as soon as the program it waits for is gone.
		kill -TERM $$
		me=$(exec sh -c 'echo $PPID')
		for n in TERM TERM KILL KILL; do
			ut_kids "$$"
			all=$KIDS
			ut_kids "$me"
			for p in $all; do [[ " $me $KIDS " == *" $p "* ]] || kill -"$n" "$p" 2>/dev/null; done
			sleep 5
		done
	) >/dev/null 2>&1 </dev/null &
	BK_DOG=$!
	set +m
}

bk_limit_off() {
	[[ -n ${BK_DOG:-} ]] && kill -TERM -- "-$BK_DOG" 2>/dev/null
	BK_DOG=""
	return 0
}

bk_be_nice() { # raw-line -> BN_MSG, what this system could not do ; for this process and what it starts
	BN_MSG=""
	if bk_x "$1" nice; then
		if ! command -v renice >/dev/null 2>&1; then
			BN_MSG="nice= not done: no renice here"
		else renice -n "$((10#$XO))" -p $$ >/dev/null 2>&1 || BN_MSG="nice= not done: renice refused"; fi
	fi
	bk_x "$1" ionice || return 0
	if ! command -v ionice >/dev/null 2>&1; then
		BN_MSG+="${BN_MSG:+; }ionice= not done: Linux only"
	elif [[ $XO == idle ]]; then
		ionice -c 3 -p $$ >/dev/null 2>&1 || BN_MSG+="${BN_MSG:+; }ionice= refused"
	else ionice -c 2 -n 7 -p $$ >/dev/null 2>&1 || BN_MSG+="${BN_MSG:+; }ionice= refused"; fi
	return 0
}

# --- Telling somebody -----------------------------------------------------------------

bk_tell() { # id ok|warn|crit text : the job's channel (lib/notify.sh), and the dead-man ping when all is well
	local raw=${BK_RAWL:-} ch w=failed
	[[ -n $raw && -z ${BK_TOLD:-} ]] || return 0
	BK_TOLD=1
	case $2 in ok) w=ok ;; warn) w="has warnings" ;; esac
	if bk_x "$raw" notify; then
		ch=$XO
		bk_x "$raw" notify_when || XO=problem
		if [[ $2 != ok || $XO == always ]]; then
			NT_ERR="lib/notify.sh is missing"
			[[ -n ${_NOTIFY_LIB_LOADED:-} ]] && nt_init "$SCRIPT_DIR/../.." && nt_load && nt_send "$ch" "${HOSTNAME:-host}: backup $1 $w" "$3" "$2"
			case $? in
			0 | 3) ;;
			*)
				bk_log "$1" warn "not told to $ch: $NT_ERR"
				printf '%s: not told to %s: %s\n' "$1" "$ch" "$NT_ERR"
				;;
			esac
		fi
	fi
	[[ $2 != crit && -z ${BK_NOPING:-} ]] && bk_x "$raw" ping || return 0
	bk_ping "$1" || {
		bk_log "$1" warn "ping: $NT_ERR"
		printf '%s: ping: %s\n' "$1" "$NT_ERR"
	}
	return 0
}

bk_ping() { # id : the address stays in its file, curl reads it there
	NT_ERR="no address is set (P, or --ping $1)"
	[[ -e $BK_STATE/$1.ping ]] && nt_closed "$BK_STATE/$1.ping" || return 1
	curl -q -K "$BK_STATE/$1.ping" </dev/null >/dev/null 2>&1 && return 0
	NT_ERR="it did not get through (curl code $?)"
	return 1
}

bk_ping_put() { # id url : "" removes it ; 1 + NT_ERR
	local f="${BK_STATE:?}/$1.ping"
	if [[ -z $2 ]]; then
		rm -f -- "${f:?}"
		return
	fi
	NT_ERR="needs lib/notify.sh from the toolbox"
	[[ -n ${_NOTIFY_LIB_LOADED:-} ]] || return 1
	NT_ERR="needs an https:// address (http:// only for localhost)"
	nt_url "$2" || return 1
	nt_cq "$2"
	mkdir -p -- "$BK_STATE"
	printf 'url = %s\ngloboff\nsilent\nfail\nmax-time = 10\nretry = 2\noutput = "/dev/null"\n' "$NT_CQ" | nt_put "$f"
}

bk_ping_set() { # --ping id : asks for the address, or reads it from stdin
	local u=""
	bk_job_open "$1" || return
	bk_gate "keep a ping address for $1" || return 1
	[[ ! -t 0 ]] || printf 'Ping address of %s (https://…, hidden, empty removes it): ' "$1"
	IFS= read -rs u || true
	[[ ! -t 0 ]] || printf '\n'
	bk_ping_put "$1" "${u%$'\r'}" || {
		printf '%s: %s\n' "$1" "$NT_ERR"
		return 1
	}
	if [[ -n $u ]]; then
		printf '%s: the address is kept in a file only you can read; it is called after each good run\n' "$1"
		bk_x "${J_RAW[$BI]}" ping || printf '%s: the job does not use it yet: add  | ping=yes  to its line\n' "$1"
	else printf '%s: the address is removed\n' "$1"; fi
}
