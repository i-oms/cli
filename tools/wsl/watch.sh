#!/usr/bin/env bash
# The wsl tool's second file, sourced by run.sh: what WSL may take of this PC
# (.wslconfig against its memory and CPUs), what each distro uses, how its
# disk grew, and the scheduled export.

WS_STATE=${WSL_STATE:-$SCRIPT_DIR/state}
WS_REC=0 # 1 while this run may write the disk history (the TUI, --check, the export)
WS_TAG=cli-toolbox-wsl-export
HOST_KB="" HOST_CPU=""
VM_KB="" VM_AV="" VM_CPU="" # the running WSL 2 VM, seen from inside
WC_MEM="" WC_CPU="" WC_SWAP="" WC_BAD=()
D_EXT=() D_EKB=() D_MEM=() D_IN=() D_GKB=() D_GDAY=() D_HIST=()
D_XST=() D_XSC=() D_XDIR=() D_XKEEP=() D_XEV=() D_XAGE=() D_XRC=() D_XTX=()

# --- What a distro answers ----------------------------------------------------
# One command in a running distro. No dollar sign: wsl.exe would expand it.
WS_PROBE='cat /proc/meminfo; echo @cpu; grep -c ^processor /proc/cpuinfo; echo @mem; cat /proc/[0-9]*/statm; echo @df; df -kP /'

ws_parse() { # file -> PW_KB PW_AV PW_CPU PW_MEM (KB of its own processes) PW_IN (KB in files)
	local l sec="" a b c
	PW_KB="" PW_AV="" PW_CPU="" PW_MEM="" PW_IN=""
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		case $l in @cpu | @mem | @df) sec=$l && continue ;; esac
		read -r a b c _ <<<"$l"
		case $sec in
		"")
			[[ $b =~ ^[0-9]+$ ]] || continue
			case $a in MemTotal:) PW_KB=$b ;; MemAvailable:) PW_AV=$b ;; esac
			;;
		@cpu) [[ $a =~ ^[0-9]+$ ]] && ((a > 0)) && PW_CPU=$a ;;
		# statm counts pages of 4 KB: resident less shared is the process's own.
		@mem) [[ $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ ]] && ((b >= c)) && PW_MEM=$((${PW_MEM:-0} + (b - c) * 4)) ;;
		@df) [[ $c =~ ^[0-9]+$ ]] && PW_IN=$c ;;
		esac
	done <"$1"
	return 0
}

ws_host() { # -> HOST_KB HOST_CPU, this PC's memory and logical processors
	local a b
	HOST_KB="" HOST_CPU=${NUMBER_OF_PROCESSORS:-}
	if [[ -n $FX ]]; then
		HOST_CPU=""
		[[ -r $FX/host ]] && read -r HOST_KB HOST_CPU <"$FX/host"
	else
		while read -r a b _; do
			[[ $a == MemTotal: ]] && HOST_KB=$b && break
		done 2>/dev/null </proc/meminfo
	fi
	[[ $HOST_KB =~ ^[0-9]+$ ]] || HOST_KB=""
	[[ $HOST_CPU =~ ^[0-9]+$ ]] || HOST_CPU=""
}

# --- .wslconfig against this PC -----------------------------------------------
ws_size() { # text -> WZ in KB ; 1 when it is not a size WSL reads
	local re='^([0-9]{1,12})[[:space:]]*([kmgtKMGT]?)[bB]?$' n
	WZ=""
	[[ $1 =~ $re ]] || return 1
	n=$((10#${BASH_REMATCH[1]}))
	case ${BASH_REMATCH[2]} in
	k | K) WZ=$n ;;
	m | M) WZ=$((n * 1024)) ;;
	g | G) WZ=$((n * 1048576)) ;;
	t | T) ((n < 100000)) && WZ=$((n * 1073741824)) ;;
	*) WZ=$((n / 1024)) ;;
	esac
	[[ -n $WZ ]]
}

ws_limits() { # body of .wslconfig -> WC_MEM WC_SWAP (KB) WC_CPU, WC_BAD (what is wrong with them)
	local l sec="" k v h=${HOST_KB:-0} hc=${HOST_CPU:-0} mem="" cpu="" swap="" case_off=0
	WC_MEM="" WC_CPU="" WC_SWAP="" WC_BAD=()
	shopt -q nocasematch || { shopt -s nocasematch && case_off=1; }
	while IFS= read -r l; do
		l=${l%$'\r'}
		l=${l%%#*}
		l=${l#"${l%%[![:space:]]*}"} l=${l%"${l##*[![:space:]]}"}
		if [[ $l == \[*\] ]]; then
			sec=$l
			continue
		fi
		[[ $l == *=* ]] || continue
		k=${l%%=*} v=${l#*=}
		k=${k%"${k##*[![:space:]]}"} v=${v#"${v%%[![:space:]]*}"}
		case $k in memory | processors | swap) ;; *) continue ;; esac
		if [[ $sec != "[wsl2]" ]]; then
			WC_BAD+=("$k is not under [wsl2]: WSL ignores it")
			continue
		fi
		case $k in
		memory) mem=$v ;;
		processors) cpu=$v ;;
		swap) swap=$v ;;
		esac
	done <<<"$1"
	((case_off)) && shopt -u nocasematch

	if [[ -n $mem ]]; then
		if ! ws_size "$mem" || ((WZ == 0)); then
			WC_BAD+=("memory=$mem is not a size: write 8GB or 8192MB")
		else
			WC_MEM=$WZ
			if ((h > 0 && WZ >= h)); then
				WC_BAD+=("memory is all of this PC's memory or more: nothing is left for Windows")
			elif ((h > 0 && (h - WZ) * 4 < h)); then
				kb_human $((h - WZ))
				WC_BAD+=("memory leaves only $KBH for Windows")
			elif ((WZ < 1048576)); then
				WC_BAD+=("memory is under 1 GB: programs in the distros may be killed for lack of it")
			fi
		fi
	fi
	[[ -z $WC_MEM ]] && ((h > 0)) && WC_MEM=$((h / 2))
	if [[ -n $cpu ]]; then
		if [[ ! $cpu =~ ^[0-9]{1,5}$ ]] || ((10#$cpu == 0)); then
			WC_BAD+=("processors=$cpu is not a number of processors")
		else
			WC_CPU=$((10#$cpu))
			((hc > 0 && WC_CPU > hc)) && WC_BAD+=("processors=$WC_CPU, but this PC has $hc")
		fi
	fi
	[[ -z $WC_CPU ]] && WC_CPU=$HOST_CPU
	if [[ -n $swap ]]; then
		if ws_size "$swap"; then WC_SWAP=$WZ; else WC_BAD+=("swap=$swap is not a size: write 4GB, or 0 for none"); fi
	fi
	[[ -z $WC_SWAP ]] && ((h > 0)) && WC_SWAP=$(((h / 4 + 1048575) / 1048576 * 1048576))

	# The running VM keeps what it was started with. Its kernel holds back a few
	# percent, so only a clear difference counts.
	if ((${#WC_BAD[@]} == 0)); then
		if [[ -n $VM_KB && -n $WC_MEM ]] && ((VM_KB * 100 < WC_MEM * 85 || VM_KB * 100 > WC_MEM * 103)); then
			WC_BAD+=("the running VM still has other limits: K applies the file")
		elif [[ -n $VM_CPU && -n $WC_CPU ]] && ((VM_CPU != WC_CPU)); then
			WC_BAD+=("the running VM still has $VM_CPU processors: K applies the file")
		fi
	fi
	return 0
}

det_limits() { # the .wslconfig row: what WSL may take, and takes, of this PC
	local l t
	[[ -n $HOST_KB && -n $WC_MEM ]] || return 0
	kb_human "$HOST_KB"
	det_sub "of this PC's $KBH${HOST_CPU:+ and $HOST_CPU CPUs}"
	kb_human "$WC_MEM"
	det_meter_row memory "$((WC_MEM >= HOST_KB ? 100 : WC_MEM * 100 / HOST_KB))" "up to $KBH" ""
	if [[ -n $HOST_CPU && -n $WC_CPU ]] && ((HOST_CPU > 0)); then
		det_meter_row CPUs "$((WC_CPU >= HOST_CPU ? 100 : WC_CPU * 100 / HOST_CPU))" "up to $WC_CPU" ""
	fi
	if [[ -n $WC_SWAP ]]; then
		kb_human "$WC_SWAP"
		t=$KBH
		((WC_SWAP)) || t=off
		det_field swap "$t"
	fi
	if [[ -n $VM_KB && -n $VM_AV ]] && ((VM_KB > 0 && VM_AV <= VM_KB)); then
		kb_human "$VM_KB"
		t=$KBH
		kb_human $((VM_KB - VM_AV))
		det_meter_row "in use" "$(((VM_KB - VM_AV) * 100 / VM_KB))" "$KBH of $t" ""
	fi
	for l in ${WC_BAD[@]+"${WC_BAD[@]}"}; do
		ctl_clean l "$l"
		dl_wrap "$YE" "$l."
	done
}

# --- Disk history ---------------------------------------------------------------
# state/disks.hist: DAY|KB|NAME, one line per distro and day (days since 1970).
ws_hist() { # "KB|NAME" lines on stdin : add today's sizes; G lines on stdout
	local f=$WS_STATE/disks.hist now=() l today day kb nm i n g d
	local -a nn=() nk=() fk=() fd=() hs=() seen=()
	ut_now
	today=$((UT_AT / 86400))
	while IFS= read -r l; do
		[[ $l =~ ^([0-9]+)\|(.+)$ ]] || continue
		nk+=("${BASH_REMATCH[1]}") nn+=("${BASH_REMATCH[2]}") fk+=("") fd+=("") hs+=("") seen+=(0)
	done
	n=${#nn[@]}
	((n)) || return 0
	if [[ -r $f ]]; then
		while IFS='|' read -r day kb nm; do
			[[ $day =~ ^[0-9]+$ && $kb =~ ^[0-9]+$ ]] || continue
			((today - day > 30)) && continue
			for ((i = 0; i < n; i++)); do
				[[ ${nn[i]} == "$nm" ]] || continue
				((day == today)) && seen[i]=1 && continue
				[[ -n ${fd[i]} ]] || fd[i]=$day fk[i]=$kb
				hs[i]+="$kb "
			done
		done <"$f"
	fi
	if ((WS_REC)) && [[ -z ${GATE:-} ]]; then
		now=()
		for ((i = 0; i < n; i++)); do ((seen[i])) || now+=("$today|${nk[i]}|${nn[i]}"); done
		if ((${#now[@]})) && mkdir -p -- "$WS_STATE" 2>/dev/null; then
			# Once a day, so this is also when a year-old line goes.
			{
				[[ -r $f ]] && awk -F'|' -v d=$((today - 365)) '$1 + 0 >= d' "$f"
				printf '%s\n' "${now[@]}"
			} 2>/dev/null >"$f.$$" && mv -f -- "$f.$$" "$f" 2>/dev/null || rm -f -- "$f.$$"
		fi
	fi
	for ((i = 0; i < n; i++)); do
		[[ -n ${fd[i]} ]] || continue
		g=$((nk[i] - fk[i])) d=$((today - fd[i]))
		printf 'G|%s|%s|%s|%s\n' "${nn[i]}" "$g" "$d" "${hs[i]}${nk[i]}"
	done
}

ws_grown() { # distro index -> WG_T ("+3.2G in 12 days"), "" before the second day
	local g=${D_GKB[$1]} d=${D_GDAY[$1]} s=+
	WG_T=""
	[[ -n $g && -n $d ]] || return 0
	((g < 0)) && s=- g=$((-g))
	kb_human "$g"
	WG_T="$s$KBH"
	((g < 1024)) && WG_T="same size"
	WG_T+=" in $d days"
	((d == 1)) && WG_T=${WG_T%s}
}

det_use() { # distro index : its memory, and its disk over time
	local i=$1 h=${D_HIST[$1]}
	if [[ -n ${D_MEM[$i]} ]]; then
		kb_human "${D_MEM[$i]}"
		det_field memory "$KBH, its own processes"
	fi
	ws_grown "$i"
	[[ -n $WG_T ]] && det_spark_row growth h "$WG_T" 0
	det_export "$i"
}

det_inside() { # distro index : what is in the .vhdx, and what compacting could free
	local i=$1 in=${D_IN[$1]} kb=${D_KB[$1]} a
	if [[ -n $in ]]; then
		kb_human "$in"
		a=$KBH
		if [[ -n $kb ]] && ((kb - in > kb / 5 && kb - in > 1048576)); then
			kb_human $((kb - in))
			a+="; c could free up to $KBH"
		fi
		det_field files "$a"
	fi
	if [[ -n ${D_EKB[$i]} ]]; then
		kb_human "${D_EKB[$i]}"
		det_field data "$KBH · ${D_EXT[$i]##*/}"
		dl_wrap "$DI" "Images, containers and volumes of ${D_OWNER[$i]}: its own clean-up frees them (docker tool)."
	fi
}

# --- Scheduled export -------------------------------------------------------------
# state/export-NAME.conf (dir|, keep|, every|), .ok (ut_trust: as confirmed) and
# .last (when|code|text).
ws_xload() { # distro -> X_DIR X_KEEP X_EVERY ; 1 when there is no usable file
	local k v
	X_DIR="" X_KEEP="" X_EVERY=""
	X_F=$WS_STATE/export-$1
	[[ -r $X_F.conf ]] || return 1
	while IFS='|' read -r k v; do
		v=${v%$'\r'}
		case $k in
		dir) [[ $v == /* && $v != *[[:cntrl:]\|]* ]] && X_DIR=$v ;;
		keep) [[ $v =~ ^[1-9][0-9]?$ ]] && X_KEEP=$v ;;
		every) case $v in day | week) X_EVERY=$v ;; esac ;;
		esac
	done <"$X_F.conf"
	[[ -n $X_DIR && -n $X_KEEP && -n $X_EVERY ]]
}

ws_xjob() { # distro : its P line, nothing without a scheduled export
	local st=bad at="" c="" t="" age=""
	[[ -e $WS_STATE/export-$1.conf && -n ${_SC_LIB_LOADED:-} ]] || return 0
	if ws_xload "$1"; then
		st=changed
		ut_trust_ok "$X_F.conf" "$X_F.ok" && st=ok
	fi
	if [[ -n $FX ]]; then SC_ST=on; else sc_state "$WS_TAG-$1"; fi
	[[ -r $X_F.last ]] && IFS='|' read -r at c t <"$X_F.last"
	ut_now
	[[ $at =~ ^[0-9]+$ ]] && age=$((UT_AT - at))
	printf 'P|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$st" "$SC_ST" "$X_DIR" "$X_KEEP" "$X_EVERY" "$age" "$c" "$t"
}

ws_xword() { # distro index -> XW (how its schedule stands), XC (g y)
	local i=$1 a=${D_XAGE[$1]} max=180000
	XC=y
	[[ ${D_XEV[$i]} == week ]] && max=698400
	case ${D_XST[$i]} in
	"") XW="" XC="" && return ;;
	ok) ;;
	*) XW="its file changed: nothing runs until A confirms it again" && return ;;
	esac
	if [[ ${D_XSC[$i]} != on ]]; then
		XW="its schedule is gone"
	elif [[ -n $a && ${D_XRC[$i]} != 0 ]]; then
		XW=${D_XTX[$i]}
	elif [[ -n $a ]] && ((a > max)); then
		XW="late: the last one was $((a / 86400)) days ago"
	else
		XC=g XW="no run yet"
		[[ -n $a ]] && XW=${D_XTX[$i]}
	fi
}

det_export() { # distro index
	ws_xword "$1"
	[[ -n $XC ]] || return 0
	det_field export "every ${D_XEV[$1]}, keeps ${D_XKEEP[$1]}"
	ctl_clean XW "$XW"
	if [[ $XC == y ]]; then dl_wrap "$YE" "$XW"; else dl_wrap "$DI" "$XW"; fi
}

ws_note() { # code text : how the run went (X_F set)
	[[ -z ${GATE:-} ]] || return 0
	ut_now
	printf '%s|%s|%s\n' "$UT_AT" "$1" "${2//[|[:cntrl:]]/ }" >"$X_F.last"
}

ws_xold() { # dir distro -> XO, this tool's exports of it there, oldest first
	local f b re='^[0-9]{8}-[0-9]{6}[.]tar$'
	XO=()
	for f in "$1/$2"-*.tar; do # the name holds the time: sorted by it
		b=${f##*/}
		b=${b#"$2"-}
		[[ -f $f && ! -L $f && $b =~ $re ]] && XO+=("$f")
	done
}

export_now() { # distro, what the scheduler starts -> 0 done, 1 failed, 2 refused
	local n=${1:-} f l found=0 need kb="" why="" k
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'wsl: --export-now needs lib/ from the toolbox\n' >&2
		return 2
	fi
	load_settings
	if ! ok_distro_name "$n" || ! ws_xload "$n"; then
		printf 'wsl: no scheduled export for "%s" (A on the DISTROS sheet)\n' "${n//[[:cntrl:]]/?}" >&2
		return 2
	fi
	if ! ut_trust_ok "$X_F.conf" "$X_F.ok"; then
		ws_note 2 "refused: ${X_F##*/}.conf changed since it was confirmed"
		printf 'wsl: %s.conf changed since it was confirmed\n' "${X_F##*/}" >&2
		return 2
	fi
	printf -v f '%s/%s-%s.tar' "$X_DIR" "$n" "$(date +%Y%m%d-%H%M%S)"
	if ! gate "export $n to $f"; then
		[[ $GATE == dry ]] && return 0
		return 2
	fi
	while IFS= read -r l || [[ -n $l ]]; do
		[[ ${l%$'\r'} == "$n" ]] && found=1
	done < <(nt_nopc wsl.exe -l -q 2>/dev/null)
	if ((!found)); then
		why="$n is not registered any more"
	elif [[ ! -d $X_DIR ]]; then
		why="$X_DIR is not there"
	elif [[ -e $f || -e $f.part ]]; then
		why="$f already exists"
	else
		# Room for it: as large as the last one, or else as the whole .vhdx.
		ws_xold "$X_DIR" "$n"
		if ((${#XO[@]})); then
			read -r _ _ _ _ kb _ < <(ls -ln -- "${XO[${#XO[@]} - 1]}" 2>/dev/null)
		else
			kb=$(ws_vhd_bytes "$n")
		fi
		if [[ $kb =~ ^[0-9]+$ ]]; then
			need=$((kb / 1024 * 11 / 10))
			ut_free "$X_DIR"
			if [[ -n $BFREE ]] && ((BFREE < need)); then
				kb_human "$need"
				why="not enough room in $X_DIR: needs $KBH"
				kb_human "$BFREE"
				why+=", $KBH free"
			fi
		fi
	fi
	if [[ -z $why ]]; then
		# What a run that was cut off left behind. A day old: nothing writes it.
		for l in "$X_DIR/$n"-[0-9]*.tar.part; do
			[[ -f $l && ! -L $l && -n $(find "$l" -prune -mtime +0 2>/dev/null) ]] && rm -f -- "$l"
		done
		win_path "$f.part"
		if nt_nopc wsl.exe --export "$n" "$WP" </dev/null && [[ -s $f.part ]] && mv -- "$f.part" "$f"; then
			ws_xold "$X_DIR" "$n"
			for ((k = 0; k < ${#XO[@]} - X_KEEP; k++)); do
				[[ ${XO[$k]} == "$f" ]] || rm -f -- "${XO[$k]}"
			done
			read -r _ _ _ _ kb _ < <(ls -ln -- "$f" 2>/dev/null)
			kb_human $((${kb:-0} / 1024))
			ws_note 0 "${f##*/}, $KBH"
			act_log 0 "wsl: scheduled export of $n to $f"
			printf 'wsl: %s exported to %s (%s)\n' "$n" "$f" "$KBH"
			return 0
		fi
		rm -f -- "$f.part"
		why="wsl --export failed"
	fi
	ws_note 1 "$why"
	act_log 1 "wsl: scheduled export of $n: $why"
	printf 'wsl: %s\n' "$why" >&2
	return 1
}

ws_vhd_bytes() { # distro -> stdout: the size of its .vhdx, nothing when unknown
	local i b
	parse_reg <(nt_nopc reg.exe query 'HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss' /s 2>/dev/null)
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		[[ ${RG_NAME[$i]} == "$1" && -n ${RG_BASE[$i]} ]] || continue
		w2u "${RG_BASE[$i]}"
		read -r _ _ _ _ b _ < <(ls -ln -- "$WU/${RG_VHD[$i]:-ext4.vhdx}" 2>/dev/null)
		printf '%s' "${b:-}"
	done
}

ws_form_ok() { # form check
	local d=$xdir
	[[ $d == "~" || $d == "~/"* ]] && d="$HOME${d#\~}"
	sc_unwin "$d"
	d=${SC_UW%/}
	if [[ $d != /* || $d == *[[:cntrl:]\|]* ]]; then
		form_bad xdir "a full path"
	elif [[ ! -d $d ]]; then
		form_bad xdir "no such folder"
	elif [[ ! $keep =~ ^[1-9][0-9]?$ ]]; then
		form_bad keep "1 to 99"
	elif [[ ! $at =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
		form_bad at "HH:MM"
	else
		return 0
	fi
	return 1
}

ws_form_live() {
	FORM_NOTES=()
	form_note "Older exports of this distro in that folder go only after a new one is complete, and only files this schedule named. A running distro is exported as it is at that moment."
}

do_auto() { # A : export this distro on a schedule, or stop that
	need_wsl || return
	action_busy && return
	((SHEET <= 1 || SHEET == 3)) || {
		not_here A "a scheduled export is set up on distros, disks and kali"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} i=$DX xdir every=week keep=3 at="12:30" when body
	if [[ -z ${_SC_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		toast "a scheduled export needs lib/ from the toolbox" "$YE"
		return
	fi
	if [[ -n ${WSL_STATE:-} ]]; then
		toast "WSL_STATE is set: a scheduled run would not see it" "$YE"
		return
	fi
	if [[ -n ${D_OWNER[$i]} ]]; then
		toast "$n belongs to ${D_OWNER[$i]}: its data is not in this distro's export" "$YE"
		return
	fi
	ok_distro_name "$n" || {
		toast "this distro's name cannot be used in a schedule" "$YE"
		return
	}
	X_F=$WS_STATE/export-$n
	term_open "Scheduled export — $n"
	if [[ ${D_XST[$i]} == ok && ${D_XSC[$i]} == on ]]; then
		ws_xword "$i"
		printf '  on: every %s to %s, keeps %s\n  last run: %s\n\n' "${D_XEV[$i]}" "${D_XDIR[$i]}" "${D_XKEEP[$i]}" "${XW//[[:cntrl:]]/?}"
		if ! confirm_yes "  Stop it? The exports stay. [y/N] "; then
			term_close "nothing changed"
		elif run_shown sc_remove "$WS_TAG-$n"; then
			[[ -n $GATE ]] || rm -f -- "$X_F.conf" "$X_F.ok" "$X_F.last"
			term_close "$n is no longer exported on a schedule" "$GR"
			start_scan
		else
			term_close "the schedule could not be removed" "$RE"
		fi
		return
	fi
	[[ -n ${D_KB[$i]} ]] && kb_human "${D_KB[$i]}" && printf '  %sIts disk is %s; an export is about as large as the files in it.%s\n\n' "$DI" "$KBH" "$R"
	xdir=${D_XDIR[$i]:-$HOME}
	form_new
	form_add xdir "into folder" text "$xdir" "best on another drive"
	form_add every "every" pick "$every" "" "day|week"
	form_add at "at" text "$at" "HH:MM; a PC that is off then skips it"
	form_add keep "keep" text "$keep" "this many exports"
	form_run Schedule ws_form_ok ws_form_live || {
		term_close "nothing changed"
		return
	}
	[[ $xdir == "~" || $xdir == "~/"* ]] && xdir="$HOME${xdir#\~}"
	sc_unwin "$xdir"
	xdir=${SC_UW%/}
	when="$((10#${at#*:})) $((10#${at%:*})) * * *"
	[[ $every == week ]] && when="${when%\*}0"
	body="dir|$xdir"$'\n'"keep|$keep"$'\n'"every|$every"
	ws_xput "$n" "$when" "$body"
	if ((RC)); then
		term_close "not scheduled" "$RE"
	else
		term_close "$n is exported every $every; wsl --check tells when that stops" "$GR"
		start_scan
	fi
}

ws_xput() { # distro cron-expression file-content -> RC
	RC=1
	if ! gate "write ${X_F##*/}.conf and schedule the export ($2)"; then
		[[ $GATE == dry ]] && RC=0
		return
	fi
	if ! mkdir -p -- "$WS_STATE" || ! printf '%s\n' "$3" 2>/dev/null >"$X_F.conf" || ! ut_trust_save "$X_F.conf" "$X_F.ok"; then
		printf '  cannot write %s\n' "$WS_STATE"
		return
	fi
	rm -f -- "$X_F.last"
	if sc_win_sched "$2" && sc_win_tr "$X_F.task.sh" "written by the wsl tool for its Task Scheduler entry" "$SCRIPT_DIR/run.sh" --export-now "$1"; then
		run_shown sc_win_put "$WS_TAG-$1" "$SC_WIN" "${SC_WARGS[@]}"
	fi
	((RC)) && rm -f -- "$X_F.conf" "$X_F.ok"
	return 0
}

# --- --check ------------------------------------------------------------------------
tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i t
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'wsl: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin wsl "$@" || return "$CK_RC"
	WS_REC=1
	scan_apply <<EOF2
$(scan_job)
EOF2
	if [[ $WSL != ok ]]; then
		ck_add unknown wsl "${WSL_ERR:-no answer}"
		ck_end
		return
	fi
	if ((${#WC_BAD[@]})); then
		ck_add warn .wslconfig "${WC_BAD[0]}"
	else
		ck_add ok .wslconfig "limits fit this PC"
	fi
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		if [[ -n ${D_KB[$i]} ]]; then
			disk_code "$i"
			kb_human $((D_KB[i] + ${D_EKB[$i]:-0}))
			t="disk $KBH"
			ws_grown "$i"
			[[ -n $WG_T ]] && t+=", $WG_T"
			kb_human "${D_FREE[$i]:--1}"
			t+=", $KBH free on its drive"
			if [[ $SC == y ]]; then ck_add warn "${D_NAME[$i]}" "$t"; else ck_add ok "${D_NAME[$i]}" "$t"; fi
		fi
		ws_xword "$i"
		case $XC in
		g) ck_add ok "export ${D_NAME[$i]}" "$XW" ;;
		y) ck_add warn "export ${D_NAME[$i]}" "$XW" ;;
		esac
	done
	ck_end
}
