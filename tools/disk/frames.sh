# frames.sh — the disk tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# below are filled exactly as the job applies fill them (volumes by
# scan_apply, children by x_line, caches by kb_add, files by fm_apply) and
# nothing here runs du, find, ls or writes a file. The fake paths never
# touch the disk — volumes are set directly because scan_apply would mark
# a mount that does not exist here as pseudo. See CONTRIBUTING.md
# "Frame check".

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
	SHOW_PSEUDO=0
	SHOW_EX=0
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

fr_fm_add() { # type mode uid gid bytes mt link isdir hid name
	local i=${#FM_NAME[@]}
	FM_TYPE[i]=$1 FM_MODE[i]=$2 FM_UID[i]=$3 FM_GID[i]=$4 FM_BYTES[i]=$5 FM_MT[i]=$6
	FM_LINK[i]=$7 FM_ISDIR[i]=$8 FM_HID[i]=$9 FM_NAME[i]=${10}
}

# One Linux host: four real volumes (one at 88%, one at 97%) and two pseudo
# ones, an explore folder mid-measure with a partial and an excluded child,
# nine known caches in every state, large files, duplicate groups and a
# files folder with every entry kind.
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
	G_PATH=(/home/dev/backups/vm-disk-2026.img /home/dev/projects/game/build/engine.pak \
		/srv/media/film-日本語.mkv /home/dev/.cache/bigfile.bin /var/log/app-access.log \
		/home/dev/very-long-file-name-that-will-clip-in-the-row-2026-12-13.log \
		/home/dev/gone-long-ago.bin)
	G_BYTES=(8589934592 2147483648 1503238553 524288000 251658240 104857600 73400320)
	G_MT=("2026-12-10 03:12" "2026-12-09 18:40" "2026-11-30 21:05" "2026-12-13 11:00" \
		"2026-12-13 11:59" "2026-12-13 10:31" "2026-12-01 09:00")
	G_GONE=(0 0 0 0 0 0 1)

	DP_ROOT=/home/dev
	DP_STATE=done
	D_WASTE=(3221225 512000 8192)
	D_BYTES=(1073741824 262144000 4194304)
	D_N=(4 3 3)
	D_PATHS=("/home/dev/backups/vm-disk-2026.img${US}/home/dev/projects/vm-disk-2026.img${US}/srv/backup/vm-disk-2026.img${US}/home/dev/old/vm-disk-2026.img" \
		"/home/dev/media/film.mkv${US}/srv/media/film.mkv${US}/home/dev/Downloads/film.mkv" \
		"/home/dev/a/report.pdf${US}/home/dev/b/report.pdf${US}/home/dev/c/report.pdf")
	D_GONE=(0 0 0)

	FM_DIR=/home/dev/projects
	FM_TARGET=/home/dev/projects
	FM_STATE=done
	fr_fm_add d drwxr-xr-x 1000 1000 4096 "2026-12-13 11:58" "" 1 0 src
	fr_fm_add d drwxr-xr-x 1000 1000 4096 "2026-12-13 10:02" "" 1 0 node_modules
	fr_fm_add l lrwxrwxrwx 1000 1000 24 "2026-12-12 19:20" "releases/v42" 1 0 current
	fr_fm_add f -rw-r--r-- 1000 1000 4812 "2026-12-13 08:15" "" 0 0 notes.md
	fr_fm_add f -rwxr-xr-x 1000 1000 90210 "2026-12-13 07:30" "" 0 0 build.sh
	fr_fm_add f -rw-r--r-- 1000 1000 314572800 "2026-12-10 03:12" "" 0 0 archive.tar.gz
	fr_fm_add f -rw------- 1000 1000 812 "2026-12-13 06:40" "" 0 0 .env
	fr_fm_add f -rw-r--r-- 0 0 12040 "2026-12-11 12:00" "" 0 0 "日本語メモ.txt"
	fr_fm_add f -rw-r--r-- 1000 1000 65536 "2026-12-13 11:20" "" 0 0 very-long-file-name-that-must-clip.txt
	fr_fm_add l lrwxrwxrwx 1000 1000 14 "2026-12-09 09:09" /etc/hostname 0 0 plain-link
	fr_fm_add f -rw-r--r-- 1000 1000 0 "2026-12-13 11:59" "" 0 0 data.bin
	FM_ORD=(0 1 2 3 4 5 6 7 8 9 10)
	return 0
}

frames_states() {
	printf '%s\n' volumes explore caches large dupes files search noresults \
		help settings pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' vol85 vol95 pvol xdir xpart xmeas xexcl xlink cachebig \
		cachemeas cacheunk cachesys nocache large1 largesmall dupe1 dupe2 \
		fmdir fmexe fmarch fmlinkdir fmlink fmdot clip xerr lgrun dprun fmerr end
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
	files | fmdir | fmexe | fmarch | fmlinkdir | fmlink) SHEET=5 ;;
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
	fmerr)
		SHEET=5
		FM_NAME=() FM_TYPE=() FM_MODE=() FM_UID=() FM_GID=() FM_BYTES=() FM_MT=()
		FM_LINK=() FM_ISDIR=() FM_HID=() FM_ORD=()
		FM_STATE=error
		FM_ERR="cannot list the folder"
		FM_DIR=/
		;;
	nocache)
		SHEET=2
		K_ID=() K_LABEL=() K_KIND=() K_CLEAN=() K_PATHS=() K_KB=() K_PKB=() K_NOTE=()
		;;
	fmdot)
		SHEET=5
		FM_HIDDEN=1
		;;
	clip)
		SHEET=5
		CLIP=(/home/dev/projects/notes.md)
		CLIP_MODE=move
		;;
	end) SHEET=5 ;;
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
	fmdir) fr_disk_pick 0 ;;
	fmexe) fr_disk_pick 4 ;;
	fmarch) fr_disk_pick 5 ;;
	fmlinkdir) fr_disk_pick 2 ;;
	fmlink) fr_disk_pick 9 ;;
	fmdot) fr_disk_pick 6 ;;
	clip) fr_disk_pick 3 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
