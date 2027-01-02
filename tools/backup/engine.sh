# engine.sh: the restic and borg engines, volume and config jobs, the 3-2-1 report and the
# point-in-time check (sourced by run.sh after store.sh; no lib/tui.sh here).
#
# A repository of restic or borg lies in the job's destination. Its snapshots are no files
# of ours, so their list is kept in state/<id>.snaps, written after every run:
#   <id>-YYYYmmdd-HHMMSS.SHORTID|KB it added|files|bytes of the source|the engine's own id
# In the lists they stand as restic:/NAME and borg:/NAME, which is no path of a file.

EN_KIND="" EN_REPO="" EN_PW="" EN_TAG="" EN_HOST=""

en_conf() { # raw-line id dest -> EN_KIND ("" = no engine) EN_REPO EN_PW EN_TAG EN_HOST EN_GLOB
	EN_KIND=""
	bk_x "$1" engine || {
		el_conf "$1" "$2"
		return
	}
	EN_KIND=$XO EN_REPO=$3
	bk_xp "$1" password
	EN_PW=$XO
	EN_HOST=${HOSTNAME:-host}
	EN_HOST=${EN_HOST//[!A-Za-z0-9._-]/_}
	# The tag and the archive name hold the whole job id: "@" cannot be in one, and the
	# digits have a fixed number, so job "web" never matches job "web-2".
	EN_TAG="toolbox-$2"
	EN_GLOB="$2@$EN_HOST-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]"
}

bk_eng() { # restic|borg args... : the password comes from its file, never from argv
	local k=$1
	shift
	if [[ $k == restic ]]; then
		RESTIC_REPOSITORY="$EN_REPO" RESTIC_PASSWORD_FILE="$EN_PW" restic "$@"
	else BORG_REPO="$EN_REPO" BORG_PASSPHRASE_FD=9 BORG_RELOCATED_REPO_ACCESS_IS_OK=no BORG_UNKNOWN_UNENCRYPTED_REPO_ACCESS_IS_OK=no borg "$@" 9<"$EN_PW"; fi
}

en_ready() { # 1 + BR_MSG when it cannot be used here
	[[ $EN_KIND != elastic ]] || { el_ready && return 0 || return 1; }
	BR_MSG=""
	if ! command -v "$EN_KIND" >/dev/null 2>&1; then
		BR_MSG="$EN_KIND is not installed"
	elif [[ -z ${_UT_LIB_LOADED:-} ]]; then
		BR_MSG="engine= needs lib/util.sh from the toolbox"
	elif ! nt_closed "$EN_PW"; then
		BR_MSG="password file: $NT_ERR"
	elif [[ ! -s $EN_PW ]]; then
		BR_MSG="password file: $EN_PW is empty"
	elif [[ $EN_KIND == borg && $(borg --version 2>/dev/null) != *" 1."* ]]; then BR_MSG="only borg 1.x is known here"; fi
	[[ -z $BR_MSG ]]
}

en_repo() { # errfile id : 0 = the repository is there (made now when this is the job's first run)
	[[ $EN_KIND != elastic ]] || { el_repo "$2" && return 0 || return 1; }
	if [[ -f $EN_REPO/config ]]; then
		# A run that was killed leaves its lock; this takes only those of dead processes
		# (borg does it by itself).
		[[ $EN_KIND != restic ]] || bk_eng restic unlock >/dev/null 2>&1
		return 0
	fi
	if [[ -s $BK_STATE/$2.snaps ]]; then
		BR_MSG="the repository is gone: $EN_REPO (no new one is made over a lost one)"
		return 1
	elif [[ -n $(ls -A -- "$EN_REPO" 2>/dev/null) ]]; then
		BR_MSG="$EN_REPO is not empty and no $EN_KIND repository"
		return 1
	fi
	bk_say "making   a $EN_KIND repository in $EN_REPO"
	if [[ $EN_KIND == restic ]]; then
		bk_eng restic init >/dev/null 2>"$1"
	else bk_eng borg init --encryption=repokey-blake2 >/dev/null 2>"$1"; fi || {
		BR_MSG="$EN_KIND could not make the repository"
		return 1
	}
	[[ -f $EN_REPO/config ]]
}

en_list() { # id : ask the repository, write state/<id>.snaps ; 1 when it does not answer
	[[ $EN_KIND != elastic ]] || { el_list "$1" && return 0 || return 1; }
	local f="$BK_STATE/$1.snaps" old=""
	[[ ! -r $f ]] || old=$(cat -- "$f")
	if [[ $EN_KIND == restic ]]; then
		bk_eng restic snapshots --json --tag "$EN_TAG" --host "$EN_HOST"
	else bk_eng borg list --json --glob-archives "$EN_GLOB"; fi >"$f.json.$$" 2>/dev/null || {
		rm -f -- "${f:?}.json.$$"
		return 1
	}
	LC_ALL=C awk "$UT_FLAT_AWK" "$f.json.$$" | OLD=$old LC_ALL=C awk -F '\t' -v id="$1" -v kind="$EN_KIND" '
		BEGIN { n = split(ENVIRON["OLD"], l, "\n"); for (i = 1; i <= n; i++) { split(l[i], p, "|"); was[p[5]] = l[i] } }
		{
			k = $1; v = $2
			if (kind == "borg") { if (sub(/^archives\./, "", k) != 1) next }
			i = k; sub(/\..*/, "", i); sub(/^[0-9]+\./, "", k)
			if (!(i in seen)) { seen[i] = 1; ord[++m] = i }
			a[i, k] = v
		}
		END {
			for (x = 1; x <= m; x++) {
				i = ord[x]; long = a[i, "id"]
				if (long !~ /^[0-9a-f]+$/) continue
				if (kind == "borg") {
					# The archive name has the local time it was made for.
					t = a[i, "name"]; t = substr(t, length(t) - 14)
					if (long in was) { print was[long]; continue }
					printf "%s-%s.%s||||%s\n", id, t, substr(long, 1, 8), long
					continue
				}
				t = a[i, "time"]
				t = substr(t, 1, 4) substr(t, 6, 2) substr(t, 9, 2) "-" substr(t, 12, 2) substr(t, 15, 2) substr(t, 18, 2)
				b = a[i, "summary.data_added_packed"]; if (b == "") b = a[i, "summary.data_added"]
				printf "%s-%s.%s|%s|%s|%s|%s\n", id, t, substr(long, 1, 8), (b == "" ? "" : int(b / 1024) + 1), a[i, "summary.total_files_processed"], a[i, "summary.total_bytes_processed"], long
			}
		}' | sort >"$f.part.$$" && mv -f -- "$f.part.$$" "$f"
	rm -f -- "${f:?}.json.$$"
}

en_row() { # id name -> ER_KB ER_FILES ER_BYTES ER_ID, a line of state/<id>.snaps
	local n
	ER_KB="" ER_FILES="" ER_BYTES="" ER_ID=""
	[[ -r $BK_STATE/$1.snaps ]] || return 1
	while IFS='|' read -r n ER_KB ER_FILES ER_BYTES ER_ID; do [[ $n == "$2" ]] && return 0; done <"$BK_STATE/$1.snaps"
	return 1
}

bk_list() { # job-index -> BS, its snapshots, oldest first: paths, or restic:/NAME
	local n _
	BS=()
	if ! en_conf "${J_RAW[$1]}" "${J_ID[$1]}" "${J_DEST[$1]}"; then
		bk_snaps "${J_ID[$1]}" "${J_DEST[$1]}"
		return
	fi
	[[ -r $BK_STATE/${J_ID[$1]}.snaps ]] || return 0
	while IFS='|' read -r n _; do [[ -n $n ]] && BS+=("$EN_KIND:/$n"); done <"$BK_STATE/${J_ID[$1]}.snaps"
	return 0
}

en_run() { # id source excludes errfile -> snap, warn, EN_BAD (1 = not every file) ; 1 + BR_MSG
	[[ $EN_KIND != elastic ]] || { el_run "$1" "$3" && return 0 || return 1; }
	local e out="${BK_STATE:?}/.eng.$1.$$" rc name ok=""
	local -a ex=() c=()
	EN_BAD=0
	IFS=';' read -r -a ex <<<"$3"
	if [[ $EN_KIND == restic ]]; then
		c=(backup --json --tag "$EN_TAG" --host "$EN_HOST")
		for e in ${ex[@]+"${ex[@]}"}; do [[ -z $e ]] || c+=(--exclude "$e"); done
		c+=(-- "$2")
	else
		name="$1@$EN_HOST-$BK_TS"
		c=(create --json --compression lz4)
		for e in ${ex[@]+"${ex[@]}"}; do [[ -z $e ]] || c+=(--exclude "sh:**/$e"); done
		c+=("::$name" "$2")
	fi
	bk_say "writing  $EN_KIND backup to $EN_REPO …"
	bk_eng "$EN_KIND" "${c[@]}" >"$out" 2>"$4"
	rc=$?
	# restic 3 and borg 1: the snapshot is there, but some files could not be read.
	case $EN_KIND:$rc in
	*:0) ;;
	restic:3 | borg:1) EN_BAD=1 warn="$EN_KIND: some files changed or could not be read (code $rc)" ;;
	*) BR_MSG="$EN_KIND failed (code $rc)" ;;
	esac
	if [[ -z $BR_MSG ]]; then
		ER_KB="" ER_FILES="" ER_BYTES="" ER_ID=""
		grep -v '"message_type":"status"' "$out" | LC_ALL=C awk "$UT_FLAT_AWK" >"$out.flat"
		while IFS=$'\t' read -r e name; do
			case $e in
			snapshot_id | archive.id) ER_ID=$name ;;
			data_added_packed | archive.stats.deduplicated_size) ER_KB=$((name / 1024 + 1)) ;;
			total_files_processed | archive.stats.nfiles) ER_FILES=$name ;;
			total_bytes_processed | archive.stats.original_size) ER_BYTES=$name ;;
			esac
		done <"$out.flat"
		[[ $ER_ID =~ ^[0-9a-f]{8,}$ ]] || BR_MSG="$EN_KIND did not name the new snapshot"
	fi
	rm -f -- "${out:?}" "${out:?}.flat"
	[[ -z $BR_MSG ]] || return 1
	if [[ $EN_KIND == borg ]]; then # the list has no sizes: written down now
		printf '%s-%s.%s|%s|%s|%s|%s\n' "$1" "$BK_TS" "${ER_ID:0:8}" "$ER_KB" "$ER_FILES" "$ER_BYTES" "$ER_ID" >>"$BK_STATE/$1.snaps"
	fi
	en_list "$1" && snap=$(awk -F '|' -v i="$ER_ID" '$5 == i { print $1 }' "$BK_STATE/$1.snaps") && [[ -n $snap ]] && ok=1
	[[ -n $ok ]] || {
		BR_MSG="$EN_KIND does not list the new snapshot"
		return 1
	}
	snap="$EN_KIND:/$snap"
}

en_keep() { # keep raw-line [dry] : forget what the job's retention lets go, in this job's own group only
	local -a c=() k=()
	local w v
	(($1 > 0)) || return 0
	[[ $EN_KIND != elastic ]] || { el_keep "$@" && return 0 || return 1; }
	k=(--keep-last "$1")
	if bk_classes "$2"; then
		IFS='|' read -r -a c <<<"$GC"
		for w in 0 1 2 3; do
			case $w in 0) v=--keep-daily ;; 1) v=--keep-weekly ;; 2) v=--keep-monthly ;; *) v=--keep-yearly ;; esac
			((c[w] == 0)) || k+=("$v" "${c[w]}")
		done
	fi
	if [[ $EN_KIND == restic ]]; then
		if [[ -n ${3:-} ]]; then c=(--dry-run); else c=(--prune); fi
		bk_eng restic forget --tag "$EN_TAG" --host "$EN_HOST" --group-by host "${k[@]}" "${c[@]}"
	elif [[ -n ${3:-} ]]; then
		bk_eng borg prune --glob-archives "$EN_GLOB" "${k[@]}" --dry-run --list
	else bk_eng borg prune --glob-archives "$EN_GLOB" "${k[@]}" && bk_eng borg compact; fi
}

en_check() { # [data] : is the repository sound ; with "data" every block is read
	if [[ $EN_KIND == elastic ]]; then
		el_req POST "/_snapshot/$EL_REPO/_verify" "" 120
	elif [[ $EN_KIND == restic ]]; then
		if [[ -n ${1:-} ]]; then bk_eng restic check --read-data; else bk_eng restic check; fi
	else if [[ -n ${1:-} ]]; then bk_eng borg check --verify-data; else bk_eng borg check --repository-only; fi; fi
}

en_verify() { # id snapshot -> 0 / 1 / 2 it could not be checked, BV_MSG
	local e
	en_ready || {
		BV_MSG=$BR_MSG
		return 2
	}
	# A repository on a disk that does not open is damage; a server that is away is not.
	if [[ $EN_KIND == elastic ]] && ! en_list "$1"; then
		el_why "cannot ask $EL_URL"
		BV_MSG=$BR_MSG
		el_away && return 2
		return 1
	fi
	en_row "$1" "${2##*/}" && en_list "$1" && en_row "$1" "${2##*/}" || {
		BV_MSG="$EN_KIND does not list this snapshot"
		return 1
	}
	if [[ $EN_KIND == elastic ]]; then
		el_verify "$2"
		return
	fi
	e=$(en_check data 2>&1) && {
		BV_MSG="ok — $EN_KIND read all data of the repository"
		return 0
	}
	e=$(printf '%s\n' "$e" | grep -i -e error -e fatal -e corrupt | head -n 1)
	BV_MSG="$EN_KIND check: ${e:-failed}"
	return 1
}

en_get() { # engine-id archive-time id target [pattern] : restore into an empty or chosen folder
	if [[ $EN_KIND == restic ]]; then
		bk_eng restic restore "$1" --target "$4" ${5:+--include "$5"}
	else (cd -- "$4" && bk_eng borg extract ${5:+--pattern} ${5:+"+sh:**/$5"} ${5:+--pattern} ${5:+"+sh:**/$5/**"} ${5:+--pattern} ${5:+'-sh:**'} "::$3@$EN_HOST-$2"); fi
}

en_time() { # name id -> ET, YYYYMMDD-HHMMSS
	ET=${1#"$2-"}
	ET=${ET:0:15}
}

dr_never() { # elastic|wsl -> DRO, why there is no drill of such a job
	DRO="a restore would put its indices into the live cluster, where a full disk stops every write; U restores some under new names"
	[[ $1 != wsl ]] || DRO="wsl --import would register a real distro; U makes one when you want to try it"
	return 0
}

dr_engine() { # snapshot : a drill of a restic or borg snapshot
	local n
	if [[ $EN_KIND == elastic ]]; then
		dr_never elastic
		dr_say skip "$DRO"
		return
	fi
	en_ready || {
		dr_say skip "$BR_MSG"
		return
	}
	en_row "$BK_ID" "${1##*/}" || {
		dr_say skip "the list of snapshots does not name it"
		return
	}
	if [[ ! $ER_FILES =~ ^[0-9]+$ || ! $ER_BYTES =~ ^[0-9]+$ ]]; then
		dr_say skip "$EN_KIND did not say how many files it holds"
		return
	elif ((ER_FILES == 0)); then
		dr_say skip "nothing to prove: the snapshot holds no file"
		return
	fi
	ut_free "$DR_DEST"
	dr_room $((ER_BYTES / 1024 + ER_FILES * 4)) "$BFREE" "in $DR_DEST" && dr_mkdir || return
	en_time "${1##*/}" "$BK_ID"
	dr_do en_get "$ER_ID" "$ET" "$BK_ID" "$DR_DIR" || {
		dr_err "$EN_KIND cannot restore it"
		return
	}
	dr_do dr_leaves "$DR_DIR"
	dr_out
	n=${DRO//[!0-9]/}
	if ((${n:-0} != ER_FILES)); then
		dr_say bad "${n:-0} files were restored, $EN_KIND counted $ER_FILES"
	else dr_say ok "restored, all $n file(s) there"; fi
}
dr_leaves() { # both count plain files only, no links
	cd -- "$1" && find . -type f | wc -l
}

# --- Docker volumes ------------------------------------------------------------------
# tar in a helper container without a network, which sees the volume read-only. The image
# is pinned by its digest: a tag could be something else tomorrow.
BK_VOL_IMG=busybox@sha256:d08c8fa1bd2ff48a2e28bab531d5076edf66eed42730a526557206210ebe529c # 1.38.0-musl
BK_VCT=""

vol_there() { # volume : 0 = it exists ("run -v" would make a missing one, empty)
	[[ $(bk_dk volume inspect -f '{{.Name}}' "$1" 2>/dev/null) == "$1" ]]
}

vol_name() { # -> BK_VCT, a container name nobody else has
	BK_VCT="toolbox_backup_$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -dc '0-9a-f')"
	[[ $BK_VCT =~ ^toolbox_backup_[0-9a-f]{16}$ ]] || BK_VCT=""
	[[ -n $BK_VCT ]]
}

vol_drop() { # the helper container, when a run is cut short
	[[ $BK_VCT =~ ^toolbox_backup_[0-9a-f]{16}$ ]] && bk_dk rm -f "$BK_VCT" >/dev/null 2>&1
	BK_VCT=""
	return 0
}

vol_tar() { # volume image : its tar, as the folder "v"
	bk_dk run --rm --name "$BK_VCT" --network none --read-only --cap-drop ALL --cap-add DAC_READ_SEARCH \
		-v "$1:/v:ro" --entrypoint tar "$2" -C / -cf - v </dev/null
}

vol_untar() { # volume image : stdin into the volume
	bk_dk run --rm -i --name "$BK_VCT" --network none --read-only --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add FSETID --cap-add MKNOD \
		-v "$1:/v" --entrypoint tar "$2" -C / -xf -
}

vol_image() { # raw-line -> VI
	bk_x "$1" image || XO=$BK_VOL_IMG
	VI=$XO
}

# --- A machine's configuration ----------------------------------------------------------

cfg_stage() { # folder : what a copy of /etc does not say, in DIR/toolbox-config
	local d="$1/toolbox-config" f
	(umask 077 && mkdir -p -- "$d") || return 1
	{
		if command -v dpkg-query >/dev/null 2>&1; then
			dpkg-query -W
		elif command -v rpm >/dev/null 2>&1; then
			rpm -qa | sort
		elif command -v apk >/dev/null 2>&1; then
			apk info -v | sort
		elif command -v pacman >/dev/null 2>&1; then
			pacman -Q
		elif command -v brew >/dev/null 2>&1; then
			brew list --versions
		else echo "no package manager that is known here"; fi
	} >"$d/packages.txt" 2>/dev/null
	uname -a >"$d/system.txt" 2>/dev/null
	command -v crontab >/dev/null 2>&1 && crontab -l >"$d/crontab.txt" 2>/dev/null
	for f in /var/spool/cron/crontabs /var/spool/cron /etc/crontabs; do
		[[ -d $f && -r $f ]] && cp -RP -- "$f" "$d/crontabs" 2>/dev/null && break
	done
	command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files --state=enabled --no-legend --no-pager >"$d/enabled-units.txt" 2>/dev/null
	# The toolbox's own settings, by its own export (never notify.conf or state).
	[[ -r $SCRIPT_DIR/../../cli.sh ]] && bash "$SCRIPT_DIR/../../cli.sh" export "$d/toolbox-settings.tar.gz" --yes >/dev/null 2>&1 </dev/null
	[[ -s $d/packages.txt ]]
}

# --- 3-2-1 ---------------------------------------------------------------------------------

rep_offsite() { # raw-line -> RO (yes | no | unknown) RW (where)
	local t
	RO=no RW=""
	bk_x "$1" copy && co_conf "$XO" || return 0
	RW=$CO_TO
	if [[ $CO_KIND == rsync ]]; then
		t=${CO_HOST#*@}
		case $t in localhost | 127.* | "${HOSTNAME:-}" | "${HOSTNAME%%.*}") ;; *) RO=yes ;; esac
		return 0
	fi
	# What kind of storage it is stands in rclone's own list: no secret, no request.
	t=$(co_rc listremotes --long 2>/dev/null | awk -v n="$CO_HOST:" '$1 == n { print $2 }')
	case $t in local) ;; "" | alias | crypt | union | combine | chunker | compress | hasher) RO=unknown ;; *) RO=yes ;; esac
}

rep_checked() { # id -> CKD, epoch of the newest good check or drill of the job, 0 = never
	CKD=0
	[[ ! -r $BK_STATE/verify.list ]] ||
		CKD=$(LC_ALL=C awk -F '|' -v id="$1-" '($2 == "ok" || ALL && ($2 == "sum" || $2 == "rec")) && index($1, id) == 1 && substr($1, length(id) + 1, 9) ~ /^[0-9]+-$/ && $3 > b { b = $3 } END { print b + 0 }' ALL="${2:-1}" "$BK_STATE/verify.list")
	bk_drill_read "$1"
	((DS_PASS <= CKD)) || CKD=$DS_PASS
}

rep_same() { # i k : does job k keep the source of job i ; a job of every database holds the single ones
	local s=${J_SRC[$1]} t=${J_TYPE[$1]} db p
	local -a skip=()
	[[ ${J_TYPE[$2]} != "$t" || ${J_SRC[$2]} != "$s" ]] || return 0
	case $t:${J_TYPE[$2]} in postgres:postgres-all | mysql:mysql-all | mongodb:mongodb) ;; *) return 1 ;; esac
	bk_dbsrc "$s" "$t"
	db=$BD_DB
	[[ -n $db ]] || return 1
	if [[ $s == */* ]]; then s=${s%/*}; else s=local; fi
	[[ ${J_SRC[$2]%/} == "$s" ]] || return 1
	IFS=';' read -r -a skip <<<"${J_EXCL[$2]}"
	for p in ${skip[@]+"${skip[@]}"}; do
		# shellcheck disable=SC2053
		[[ -z $p || $db != $p ]] || return 1
	done
	return 0
}

rep_rows() { # after scan_apply: one line per source: source|jobs|copies|media|off-site|newest check epoch|verdict|text
	local where="" i k s jobs cp med off best seen=$'\n' m ok text st
	for ((i = 0; i < ${#J_ID[@]}; i++)); do
		[[ -z ${J_BAD[$i]} ]] || continue
		s="${J_TYPE[$i]} ${J_SRC[$i]}"
		[[ $seen != *$'\n'"$s"$'\n'* ]] || continue
		seen+="$s"$'\n'
		jobs="" cp=1 med=" " off=no best=0 text=""
		case ${J_TYPE[$i]} in folder | sqlite | config) # where the original lies counts too
			ut_free "${J_SRC[$i]}" && [[ -n $BMNT ]] && med=" ${BMNT// /?} " ;;
		esac
		for ((k = 0; k < ${#J_ID[@]}; k++)); do
			[[ -z ${J_BAD[$k]} ]] && rep_same "$i" "$k" || continue
			jobs+="${jobs:+, }${J_ID[$k]}"
			if ((J_NSNAP[k] > 0)); then
				cp=$((cp + 1))
				m=""
				[[ -r $BK_STATE/${J_ID[$k]}.mount ]] && IFS='|' read -r _ m <"$BK_STATE/${J_ID[$k]}.mount"
				[[ ${J_TYPE[$k]} != elastic ]] || m=${J_SRC[$k]}
				m=${m:-${J_DEST[$k]}}
				[[ $med == *" ${m// /?} "* ]] || med+="${m// /?} "
			fi
			if [[ ${J_TYPE[$k]} == elastic && $off != yes ]] && ((J_NSNAP[k] > 0)); then
				# What kind of repository it is, the server told the last run.
				m=""
				[[ ! -r $BK_STATE/${J_ID[$k]}.repo ]] || IFS= read -r m <"$BK_STATE/${J_ID[$k]}.repo"
				where="its repository ${J_SRC[$k]##*/}"
				case $m in s3 | gcs | azure | oss | cos) off=yes ;; *) off=unknown ;; esac
			fi
			rep_offsite "${J_RAW[$k]}"
			if [[ -n $RW ]]; then
				st=""
				[[ -r $BK_STATE/${J_ID[$k]}.remote ]] && co_known "${J_ID[$k]}" && ((${#CK[@]})) && st=1
				if [[ -n $st ]]; then
					cp=$((cp + 1))
					med+="$RW "
					[[ $off == yes ]] || { off=$RO && where=$RW; }
				else text+="${text:+; }nothing was copied to $RW yet"; fi
			fi
			rep_checked "${J_ID[$k]}" 0
			((CKD > best)) && best=$CKD
		done
		read -r -a m <<<"$med"
		k=${#m[@]}
		ok=g
		((cp >= 3)) || { ok=y && text+="${text:+; }$cp of 3 copies"; }
		((k >= 2)) || { ok=y && text+="${text:+; }$k of 2 places"; }
		case $off in no) ok=y && text+="${text:+; }none off-site" ;; unknown) ok=y && text+="${text:+; }it is not known where $where really is" ;; esac
		((best > 0)) || { ok=y && text+="${text:+; }none was ever checked"; }
		((cp > 1)) || ok=r
		printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "${s//|/!}" "$jobs" "$cp" "$k" "$off" "$best" "$ok" "${text:-3 copies, 2 places, 1 off-site}"
		unset m
		m=""
	done
}

bk_report() { # --report [--json], after scan_apply
	local s j c m o b v t now
	now=$(date +%s)
	if ((${1:-0})); then
		[[ -n ${_UT_LIB_LOADED:-} ]] || return 1
		js_open backup
		js_table copies
		while IFS='|' read -r s j c m o b v t; do
			[[ -n $s ]] || continue
			case $v in g) v=ok ;; y) v=warning ;; *) v=critical ;; esac
			((b > 0)) && b=$((now - b)) || b=""
			js_row source "$s" jobs "$j" copies# "$c" places# "$m" off_site "$o" checked_seconds_ago# "$b" status "$v" text "$t"
		done <<<"$(rep_rows)"
		js_close
		return
	fi
	printf '\n  3-2-1: three copies (the original counts), in two places, one of them off-site\n'
	while IFS='|' read -r s j c m o b v t; do
		[[ -n $s ]] || continue
		case $v in g) v="ok      " ;; y) v="warning " ;; *) v="critical" ;; esac
		if ((b > 0)); then
			bk_ago $((now - b))
			b="newest good check $BAGO"
		else b="never checked"; fi
		s="$v  $s"
		printf '\n  %s\n            jobs %s · %s copies · %s place(s) · off-site %s · %s\n            %s\n' "${s//[[:cntrl:]]/?}" "$j" "$c" "$m" "$o" "$b" "$t"
	done <<<"$(rep_rows)"
	printf '\n'
}

# --- Point in time (read only) ------------------------------------------------------------

pit_say() { # ok|bad|note text
	case $1 in ok) printf '  ok       %s\n' "$2" ;; bad) PIT=1 && printf '  problem  %s\n' "$2" ;; *) printf '  note     %s\n' "$2" ;; esac
}

pit_row() { # name : its value in $PITV
	PV=$(sed -n "s/^$1=//p" <<<"$PITV" | head -n 1)
	PV=${PV%$'\r'}
}

pit_base() { # the base backup, as far as the server can tell. Two places hold a trace of one that
	# ended: the backup history file in pg_wal (the newest one stays there while archiving is
	# on), and its copy in the archive, where archive_command is a plain cp to a folder that the
	# server itself can read. Neither says where the backup lies or whether it is still there.
	local q f age seg there dir
	q=$(dr_pg psql "${BD_DB:-postgres}" -c "SELECT count(*) FROM pg_stat_progress_basebackup" 2>/dev/null </dev/null)
	[[ ! ${q%$'\r'} =~ ^[1-9] ]] || pit_say note "a base backup is being taken right now"
	q=$(dr_pg psql "${BD_DB:-postgres}" -c "SELECT coalesce((SELECT name || ' ' || greatest(0, extract(epoch FROM now() - modification)::bigint) FROM pg_ls_waldir() WHERE name ~ '^[0-9A-F]{24}\.[0-9A-F]{8}\.backup\$' ORDER BY modification DESC LIMIT 1), 'none')" 2>/dev/null </dev/null)
	q=${q%$'\r'}
	dir="(SELECT substring(setting FROM '(?:^|&& *)cp +(?:-[a-z]+ +)*\"?%p\"? +\"?(/[A-Za-z0-9._/-]+)/%f\"? *\$') FROM pg_settings WHERE name = 'archive_command')"
	if [[ -z $q || $q == none ]]; then
		f=$(dr_pg psql "${BD_DB:-postgres}" -c "SELECT f || ' ' || greatest(0, extract(epoch FROM now() - (pg_stat_file($dir || '/' || f)).modification)::bigint) FROM pg_ls_dir($dir) f WHERE f ~ '^[0-9A-F]{24}\.[0-9A-F]{8}\.backup\$' ORDER BY (pg_stat_file($dir || '/' || f)).modification DESC LIMIT 1" 2>/dev/null </dev/null)
		f=${f%$'\r'}
		[[ -z $f ]] || q=$f
	fi
	case $q in
	"")
		pit_say note "whether a base backup exists is unknown: this login may not look (role pg_monitor)"
		return 0
		;;
	none)
		pit_say note "whether a base backup exists is unknown: this server has no record of one (one taken from a standby or as a copy of the disk leaves none)"
		return 0
		;;
	esac
	age=${q#* } f=${q%% *}
	seg=${f%%.*}
	[[ $age =~ ^[0-9]+$ ]] || return 0
	bk_ago "$age"
	pit_say ok "a base backup ended $BAGO by the server's own record; where it lies, and whether it is still there, the server does not know"
	# It is of use only with every segment from its first one on.
	there=$(dr_pg psql "${BD_DB:-postgres}" -c "SELECT count(*) FROM pg_ls_dir($dir) f WHERE f ~ '^$seg(\.(gz|bz2|zst|lz4))?\$'" 2>/dev/null </dev/null)
	case ${there%$'\r'} in
	"") pit_say note "it needs every archived segment from $seg on; the archive cannot be looked into from here" ;;
	0) pit_say bad "it needs every archived segment from $seg on, and that one is not in the archive" ;;
	*) pit_say ok "its first segment $seg is in the archive" ;;
	esac
}

bk_pitr() { # --pitr id -> 0 set up, 1 not (or a problem), 2 no such job, 5 cannot tell
	local type DR_NAME=toolbox_pitr DR_T PIT=0 PITV PV now a
	bk_job_open "$1" || return
	type=${J_TYPE[$BI]}
	ty_sql "$type" || {
		printf '%s: the point-in-time check is for postgres and mysql jobs\n' "$1"
		return 2
	}
	bk_dbsrc "${J_SRC[$BI]}" "$type"
	type=$KIND
	bk_opt "${J_OPT[$BI]}" user && BD_USER=$BO
	printf '%s: can %s go back to any moment? (only looked at, nothing is changed)\n' "$1" "${BD_DB:-this server}"
	now=$(date +%s)
	if [[ $type == postgres ]]; then
		PITV=$(dr_pg psql "${BD_DB:-postgres}" -c "SELECT name || '=' || CASE WHEN name IN ('archive_command', 'archive_library') THEN CASE WHEN btrim(setting) = '' THEN '' WHEN btrim(setting) ~ '^(/[a-z/]*/)?(true|:|exit 0|cd \\.)\$' THEN 'nothing' ELSE 'set' END ELSE setting END FROM pg_settings WHERE name IN ('wal_level', 'archive_mode', 'archive_command', 'archive_library', 'archive_timeout')" \
			-c "SELECT 'recovery=' || pg_is_in_recovery()" \
			-c "SELECT 'archived=' || archived_count || E'\nfailed=' || failed_count || E'\nlast=' || coalesce(extract(epoch FROM now() - last_archived_time)::bigint::text, '') || E'\nlastfail=' || coalesce(extract(epoch FROM now() - last_failed_time)::bigint::text, '') || E'\nsegment=' || coalesce(last_archived_wal, '') FROM pg_stat_archiver" 2>/dev/null </dev/null)
		pit_row wal_level
		if [[ -z $PV ]]; then
			printf '  cannot ask the server\n'
			return 5
		elif [[ $PV == minimal ]]; then
			pit_say bad "wal_level is minimal: the log does not hold enough to replay (set replica, restart)"
		else pit_say ok "wal_level is $PV"; fi
		pit_row archive_mode
		if [[ $PV == off ]]; then
			pit_say bad "archive_mode is off: the write-ahead log is thrown away (set on, restart)"
		else
			pit_say ok "archive_mode is $PV"
			pit_row archive_command
			a=$PV
			pit_row archive_library
			if [[ $PV == set ]]; then
				pit_say ok "archive_library is set"
			elif [[ $a == set ]]; then
				pit_say ok "archive_command is set"
			elif [[ $a == nothing ]]; then
				pit_say bad "archive_command does nothing: segments count as saved and are lost"
			else pit_say bad "archive_command is empty: segments pile up in pg_wal and are not saved"; fi
			pit_row last
			a=$PV
			if [[ -z $a ]]; then
				pit_say bad "no segment was archived yet"
			else
				bk_ago "$a"
				pit_row segment
				pit_say ok "last archived segment $PV, $BAGO"
				pit_row archive_timeout
				if [[ $PV == 0 ]]; then
					pit_say note "archive_timeout is 0: on a quiet server the last segment may wait for hours"
				elif ((a > 2 * PV + 300)); then pit_say note "older than archive_timeout (${PV}s): nothing was written since, or archiving is stuck"; fi
			fi
			pit_row lastfail
			if [[ -n $PV ]] && { [[ -z $a ]] || ((PV < a)); }; then
				bk_ago "$PV"
				pit_row failed
				pit_say bad "the last try to archive failed, $BAGO ($PV failed in all)"
			fi
		fi
		pit_row recovery
		[[ $PV != true ]] || pit_say note "this is a standby: look at the primary as well"
		pit_say note "replaying the log starts from a base backup (pg_basebackup). The dumps of this job are none: they restore to their own time only"
		pit_base
	else
		PITV=$(dr_my "" -e "SELECT concat('log_bin=', @@log_bin); SELECT concat('format=', @@binlog_format); SELECT concat('now=', unix_timestamp())" 2>/dev/null </dev/null)
		PITV+=$'\n'$(dr_my "" -e "SELECT concat('expire=', @@binlog_expire_logs_seconds)" 2>/dev/null </dev/null)
		pit_row expire
		[[ -n $PV ]] || PITV+=$'\n'$(dr_my "" -e "SELECT concat('expire=', @@expire_logs_days * 86400)" 2>/dev/null </dev/null)
		pit_row log_bin
		if [[ -z $PV ]]; then
			printf '  cannot ask the server\n'
			return 5
		elif [[ $PV == 0 || $PV == OFF ]]; then
			pit_say bad "the binary log is off: only the time of a dump can be restored (log_bin, restart)"
		else
			pit_say ok "the binary log is on"
			pit_row format
			[[ $PV != STATEMENT ]] || pit_say note "binlog_format is STATEMENT: some statements replay differently, ROW is safe"
			pit_row expire
			a=${PV%%.*}
			bk_list "$BI"
			if [[ ! $a =~ ^[0-9]+$ || $a == 0 ]]; then
				pit_say ok "binary logs are never removed by age (watch the disk)"
			else
				pit_say ok "binary logs are kept for $((a / 86400)) day(s) $((a % 86400 / 3600)) hour(s)"
				if ((${#BS[@]} == 0)); then
					pit_say bad "there is no dump to start from"
				else
					now=""
					[[ -r $BK_STATE/$1.last ]] && IFS='|' read -r _ now _ <"$BK_STATE/$1.last"
					now=$(($(date +%s) - ${now:-0}))
					if ((now > a)); then
						pit_say bad "the last run is older than that: there is a gap between the dump and the logs"
					else pit_say ok "the last run is newer than the oldest log"; fi
				fi
			fi
			a=$(dr_my "" -e "SHOW BINARY LOGS" 2>/dev/null </dev/null | wc -l)
			((a == 0)) || pit_say note "$((a)) binary log file(s) on the server; copy them elsewhere as well, a lost disk takes both"
		fi
		pit_say note "the dumps of this job do not note the log position: replay from their start time and check where it meets"
	fi
	return "$PIT"
}
