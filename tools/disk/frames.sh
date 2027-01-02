# frames.sh — the disk tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# below are filled exactly as the job applies fill them (volumes by
# scan_apply, children by x_line, caches by kb_add) and nothing here runs
# du, find, ls or writes a file. The fake paths never touch the disk —
# volumes are set directly because scan_apply would mark a mount that does
# not exist here as pseudo. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="DISK MANAGER"
	TUI_DWG="DSK-009"
	SUDO=""
	return 0
}

fr_disk_reset() {
	V_DEV=() V_MNT=() V_GO=() V_SHOW=() V_KB=() V_USED=() V_FREE=() V_PCT=()
	V_FS=() V_OPT=() V_INO=() V_PSEUDO=()
	X_DIR="" X_NAME=() X_TYPE=() X_BYTES=() X_MT=() X_LINK=() X_KB=() X_PART=() X_EXCL=()
	X_ORD=() X_STATE=none X_ERR="" X_TOTAL=-1 X_TARGET=/home/dev
	K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
	G_PATH=() G_BYTES=() G_MT=() G_GONE=() LG_ROOT="" LG_STATE=none LG_FOUND=0
	D_BYTES=() D_N=() D_PATHS=() D_WASTE=() D_GONE=() DP_ROOT="" DP_STATE=none DP_STAGE=""
	FM_DIR="" FM_TARGET="" FM_NAME=() FM_TYPE=() FM_MODE=() FM_UID=() FM_GID=()
	FM_BYTES=() FM_MT=() FM_LINK=() FM_ISDIR=() FM_HID=() FM_ORD=()
	FM_STATE=none FM_ERR="" FM_HIDDEN=0
	EX_LIST=()
	CLIP=() CLIP_MODE=""
	V_DAYS=() V_RATE=() V_QUOTA=() X_GROW=() X_GSEC=()
	HO_KB=() HO_BYTES=() HO_BY=() HO_PATH=() HELD_STATE=done HELD_WHY="" HELD_AS=""
	EN_N=() EN_PATH=() EN_ROOT=/home/dev EN_WANT="" EN_TOTAL=0 EN_STATE=done
	RU_NAME=() RU_DAYS=() RU_PAT=() RU_MAXN=() RU_MAXS=() RU_DIR=() RU_LINE=() RU_BAD=()
	RU_SC=() RU_TR=() RU_AGE=() RU_RC=() RU_RN=() RU_RK=() RU_TXT=() RU_WHY=()
	RULES_STATE=done RULES_OLD=""
	LG_AGE="" LG_BY="last change" LG_EXT=""
	SHOW_PSEUDO=0
	SHOW_EX=0
	HIDE_DOT=0
	LG_ENT=0
	LOADED=1
	CACHES_STATE=done
	JOB=""
	JOBQ=" "
	BUSY_MSG=""
	LARGE_KB=102400
	DUPE_KB=1024
	_UN_1000=dev _GN_1000=staff _UN_0=root _GN_0=wheel
	return 0
}

fr_vol_add() { # dev mnt show kb used free pct fs opt ino pseudo
	local i=${#V_MNT[@]}
	V_DEV[i]=$1 V_MNT[i]=$2 V_GO[i]=$2 V_SHOW[i]=$3 V_KB[i]=$4 V_USED[i]=$5
	V_FREE[i]=$6 V_PCT[i]=$7 V_FS[i]=$8 V_OPT[i]=$9 V_INO[i]=${10} V_PSEUDO[i]=${11}
}

fr_x_add() { # type bytes mt link name kb part excl
	local i=${#X_NAME[@]}
	X_TYPE[i]=$1 X_BYTES[i]=$2 X_MT[i]=$3 X_LINK[i]=$4 X_NAME[i]=$5 X_KB[i]=$6
	X_PART[i]=$7 X_EXCL[i]=$8
}

fr_k_add() { # id label kind clean paths pkb kb
	local i=${#K_ID[@]}
	K_ID[i]=$1 K_LABEL[i]=$2 K_KIND[i]=$3 K_CLEAN[i]=$4 K_PATHS[i]=$5 K_PKB[i]=$6 K_KB[i]=$7
	K_NOTE[i]=""
}

fr_rule_add() { # name days pattern files size dir bad sched trust age rc n kb text why
	local i=${#RU_NAME[@]}
	RU_NAME[i]=$1 RU_DAYS[i]=$2 RU_PAT[i]=$3 RU_MAXN[i]=$4 RU_MAXS[i]=$5 RU_DIR[i]=$6 RU_BAD[i]=$7
	RU_LINE[i]="$1|$2|$3|$4|$5|$6"
	RU_SC[i]=$8 RU_TR[i]=$9 RU_AGE[i]=${10} RU_RC[i]=${11} RU_RN[i]=${12} RU_RK[i]=${13} RU_TXT[i]=${14} RU_WHY[i]=${15}
}

# One Linux host: four real volumes (one at 88%, one at 97%) and two pseudo
# ones, an explore folder mid-measure with a partial and an excluded child,
# nine known caches in every state, large files and duplicate groups.
fr_disk_linux() {
	fr_disk_reset

	fr_vol_add /dev/sda2 / / 524288000 272629760 251658240 52 ext4 "rw,relatime" 38 0
	fr_vol_add /dev/sda3 /home /home 314572800 276824064 37748736 88 ext4 "rw,relatime" 71 0
	fr_vol_add /dev/sdb1 /data /data 1099511627 1063004405 26507222 97 xfs "rw,noatime" 12 0
	fr_vol_add /dev/sda1 /boot/efi /boot/efi 523776 62464 461312 12 vfat "rw,relatime,fmask=0077" "" 0
	fr_vol_add tmpfs /run/user/1000 /run/user/1000 2097152 102400 1994752 5 tmpfs "rw,nosuid,nodev" "" 1
	fr_vol_add overlay /var/lib/docker /var/lib/docker 524288000 272629760 251658240 52 overlay "rw,relatime" 54 1

	X_DIR=/home/dev
	X_STATE=done
	X_TOTAL=24695295
	fr_x_add d 4096 "2026-12-13 11:58" "" Documents 8420000 0 0
	fr_x_add d 4096 "2026-12-13 10:20" "" projects 15200000 1 0
	fr_x_add d 4096 "2026-12-12 22:41" "" .cache -2 0 1
	fr_x_add d 4096 "2026-12-13 09:03" "" pictures "" 0 0
	fr_x_add f 4812 "2026-12-13 08:15" "" notes.txt 5 0 0
	fr_x_add l 12 "2026-12-11 17:44" /srv/dev dev-link 1 0 0
	fr_x_add f 90210 "2026-12-13 07:30" "" run-build.sh 89 0 0
	fr_x_add d 4096 "2026-12-13 06:12" "" "日本語フォルダ" 640000 0 0
	fr_x_add d 4096 "2026-12-10 20:00" "" app-server-logs-very-long-name-that-clips 128000 0 0
	fr_x_add f 314572800 "2026-12-10 03:12" "" backup-2026-12-13.tar.gz 307200 0 0
	X_ORD=(1 0 9 7 8 4 6 5 3 2)

	fr_k_add npm-cache "npm cache" cache "cmd:npm cache clean --force" "~/.npm/_cacache" 1450000 1450000
	fr_k_add pip-cache "pip cache" dl rm "~/.cache/pip" 640000 640000
	fr_k_add apt-cache "apt archives" sys "cmd:apt-get clean" "/var/cache/apt/archives" 2100000 2100000
	fr_k_add browser-cache "Browser cache" browser rm "~/.cache/mozilla" "" ""
	fr_k_add trash "Trash" trash rm "~/.local/share/Trash" 512000 -1
	fr_k_add docker-cache "Docker build cache" docker "cmd:docker builder prune -f" "@docker" -1 -1
	fr_k_add journal "systemd journal" journal "cmd:journalctl --vacuum-time=7d" "@journal" 348000 348000
	fr_k_add temp "Temporary files" temp "old:7" "/tmp" 0 0
	fr_k_add go-cache "Go module cache" dl rm "~/go/pkg/mod/cache/download" 1500000 1500000

	LG_ROOT=/home/dev
	LG_STATE=done
	G_PATH=(/home/dev/backups/vm-disk-2026.img /home/dev/projects/game/build/engine.pak
		/srv/media/film-日本語.mkv /home/dev/.cache/bigfile.bin /var/log/app-access.log
		/home/dev/very-long-file-name-that-will-clip-in-the-row-2026-12-13.log
		/home/dev/gone-long-ago.bin)
	G_BYTES=(8589934592 2147483648 1503238553 524288000 251658240 104857600 73400320)
	G_MT=("2026-12-10 03:12" "2026-12-09 18:40" "2026-11-30 21:05" "2026-12-13 11:00"
		"2026-12-13 11:59" "2026-12-13 10:31" "2026-12-01 09:00")
	G_GONE=(0 0 0 0 0 0 1)

	DP_ROOT=/home/dev
	DP_STATE=done
	D_WASTE=(3221225 512000 8192)
	D_BYTES=(1073741824 262144000 4194304)
	D_N=(4 3 3)
	D_PATHS=("/home/dev/backups/vm-disk-2026.img${US}/home/dev/projects/vm-disk-2026.img${US}/srv/backup/vm-disk-2026.img${US}/home/dev/old/vm-disk-2026.img"
		"/home/dev/media/film.mkv${US}/srv/media/film.mkv${US}/home/dev/Downloads/film.mkv"
		"/home/dev/a/report.pdf${US}/home/dev/b/report.pdf${US}/home/dev/c/report.pdf")
	D_GONE=(0 0 0)

	V_DAYS=("" 12 0 "" "" "") V_RATE=("" 1.5 4 "" "" "") V_QUOTA=("" "7340032|10485760" "" "" "" "")
	X_GROW=(1258291 -524288 "" "" "" "" "" 0 2048) X_GSEC=(259200 90000 "" "" "" "" "" 7200 400)

	HO_KB=(6291456 20480 4)
	HO_BYTES=(6442450944 20971520 12)
	HO_BY=("812 java app-svc orders.service${US}1422 java app-svc orders.service" "77 nginx www-data docker:0123456789ab" "4100 python3 dev -")
	HO_PATH=("/var/log/orders/app-2026-12-13 | old.log" /var/log/nginx/access-日本語.log /tmp/tmp.Qx81)
	EN_N=(1204331 88120 300)
	EN_PATH=(/home/dev/projects/shop/var/sessions "/home/dev/.cache/日本語 very long folder name that clips" /home/dev)
	EN_TOTAL=1299021
	fr_rule_add app-logs 30 "*.log" 1000 10G /srv/orders/logs "" on ok 30000 0 41 882000 "removed 41 files, 861.3M" ""
	fr_rule_add exports 90 "export-*.csv.gz" 500 2G /srv/exports "" on changed 86400 0 2 100 "removed 2 files, 100K" ""
	fr_rule_add cores-with-a-very-long-rule-na 7 "core.*" 100 20G /home/dev/projects/game/build "" off new 400000 2 0 0 "1204 files match, over the limit of 100: nothing was removed" ""
	fr_rule_add etc 30 "*" 100 1G /etc "" off new "" "" "" "" "" "/etc is a system folder"
	fr_rule_add Bad 0 "*" 100 1G /srv "the age is a number of days, 1 to 9999" off new "" "" "" "" "" ""
	return 0
}

frames_states() {
	printf '%s\n' volumes explore caches large dupes held entries rules search noresults \
		help settings pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' vol85 vol95 pvol xdir xpart xmeas xexcl xlink cachebig \
		cachemeas cacheunk cachesys nocache large1 largesmall dupe1 dupe2 \
		xerr clip lgrun dprun end xgrow1 dothide filter filternone held2 heldrun heldwin heldnone \
		entrun entnone rulelook rulewhy rulebad ruleconf rulenone
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. volumes carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' volumes help
}

fr_disk_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

frames_apply() { # STATE
	local st=$1
	SHEET=0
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	BUSY_PCT=-1
	MARKS=" "
	NMARK=0
	fr_disk_linux

	case $st in
	volumes) SHEET=0 ;;
	explore | xdir | xpart | xmeas | xlink) SHEET=1 ;;
	xexcl)
		SHEET=1
		SHOW_EX=1
		;;
	caches | cachebig | cachemeas | cacheunk | cachesys) SHEET=2 ;;
	large | large1 | largesmall) SHEET=3 ;;
	dupes | dupe1 | dupe2) SHEET=4 ;;
	held | held2) SHEET=5 ;;
	heldrun | heldwin | heldnone)
		SHEET=5
		HO_KB=() HO_BYTES=() HO_BY=() HO_PATH=()
		[[ $st == heldrun ]] && HELD_STATE=running
		[[ $st == heldwin ]] && HELD_WHY="Windows does not delete a file while a program has it open"
		;;
	entries) SHEET=3 LG_ENT=1 ;;
	entrun | entnone)
		SHEET=3 LG_ENT=1
		EN_N=() EN_PATH=() EN_TOTAL=0
		[[ $st == entrun ]] && EN_STATE=running
		;;
	rules | rulelook | rulewhy | rulebad | ruleconf) SHEET=6 ;;
	rulenone)
		SHEET=6
		RU_NAME=()
		;;
	xgrow1) SHEET=1 ;;
	dothide)
		SHEET=1
		SHOW_EX=1
		HIDE_DOT=1
		;;
	filter | filternone)
		SHEET=3
		LARGE_KB=0 LG_AGE=90 LG_BY="last read" LG_EXT="log,tar.gz"
		[[ $st == filternone ]] && G_PATH=() G_BYTES=() G_MT=() G_GONE=()
		;;
	search)
		SHEET=1
		SEARCHING=1
		QUERY="log"
		;;
	noresults)
		SHEET=1
		SEARCHING=1
		QUERY="zzzz-no-file"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_disk_reset
		LOADED=0
		;;
	empty)
		fr_disk_reset
		;;
	toast)
		TOAST="✔ deleted /home/dev/old-stuff (2.1M freed)"
		TOASTC=$GR
		;;
	busy)
		SHEET=1
		BG_PID=$$
		JOB=explore
		BUSY_MSG="reading /home/dev…"
		;;
	compact) DENSITY=compact ;;
	smallfull)
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	pvol) SHOW_PSEUDO=1 ;;
	xerr)
		SHEET=1
		X_NAME=() X_TYPE=() X_BYTES=() X_MT=() X_LINK=() X_KB=() X_PART=() X_EXCL=() X_ORD=()
		X_STATE=error
		X_ERR="Permission denied"
		X_DIR=/
		X_TARGET=/root/secret
		;;
	lgrun)
		SHEET=3
		G_PATH=() G_BYTES=() G_MT=() G_GONE=()
		LG_STATE=running
		LG_FOUND=37
		;;
	dprun)
		SHEET=4
		D_BYTES=() D_N=() D_PATHS=() D_WASTE=() D_GONE=()
		DP_STATE=running
		DP_STAGE="checksumming files like this one"
		;;
	nocache)
		SHEET=2
		K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
		;;
	clip)
		SHEET=1
		CLIP=(/home/dev/projects/notes.md)
		CLIP_MODE=move
		;;
	end) SHEET=1 ;;
	esac

	build_list

	case $st in
	vol85) fr_disk_pick 1 ;;
	vol95) fr_disk_pick 2 ;;
	pvol) fr_disk_pick 4 ;;
	xdir) fr_disk_pick 0 ;;
	xpart) fr_disk_pick 1 ;;
	xmeas) fr_disk_pick 3 ;;
	xexcl) fr_disk_pick 2 ;;
	xlink) fr_disk_pick 5 ;;
	cachebig) fr_disk_pick 8 ;;
	cachemeas) fr_disk_pick 3 ;;
	cacheunk) fr_disk_pick 4 ;;
	cachesys) fr_disk_pick 2 ;;
	large1) fr_disk_pick 0 ;;
	largesmall) fr_disk_pick 4 ;;
	dupe1) fr_disk_pick 0 ;;
	dupe2) fr_disk_pick 2 ;;
	held2) fr_disk_pick 1 ;;
	xgrow1) fr_disk_pick 1 ;;
	ruleconf) fr_disk_pick 1 ;;
	rulelook) fr_disk_pick 2 ;;
	rulewhy) fr_disk_pick 3 ;;
	rulebad) fr_disk_pick 4 ;;
	clip) fr_disk_pick 3 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
