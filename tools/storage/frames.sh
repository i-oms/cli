# frames.sh — the storage tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; nothing is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="STORAGE"
	TUI_DWG="STO-027"
	SUDO=sudo
	return 0
}

fr_rows() {
	scan_apply <<EOF
F|bad|crit sdb: it says that it fails
F|host|web1
F|root|yes
Y|0|disk|sda|/dev/sda|3.6T|g||disk · WDC WD40EFRX-68N32N0 · sata · SMART passed · 35 °C · serial WD-WCC7K0123456
Y|0|part|  sda1|/dev/sda1|3.6T|g|sda|part · linux_raid_member
Y|0|raid1|    md0|/dev/md0|3.6T|g|sda1|raid1 · ext4 "my data" · on /srv/my data, 10% of 3.6T used
Y|0|disk|日本語ディスク|/dev/sdb|59.6G|r||disk · USB · SMART FAILING · not mounted
Y|1|group|sda · WDC WD40EFRX-68N32N0|||h||
Y|1|smart|Health|/dev/sda|passed|g|WD-1|the disk's own verdict; it misses many failures, so look at the counters too
Y|1|smart|Reallocated_Sector_Ct|/dev/sda|20|r||sectors replaced by spare ones; rose from 12 to 20 (3 days ago)
Y|1|smart|Temperature|/dev/sda|35 °C|d||
Y|2|md|md0|md0|degraded|r|recover|1 of its disks missing · raid1, 2 disks · recover 25% at 100.0M/s
Y|2|none|  sdb1||faulty|r||member of md0
Y|2|zfs|tank|tank|ONLINE|y|idle|ZFS · 3.6T, 85% used (ZFS gets slow from 80%) · last scrub 78 days ago
Y|3|group|VOLUME GROUPS|||h||
Y|3|vg|vg0|vg0|10.0G free|g|10737418240|of 475.9G · 1 disk, 3 volumes
Y|3|group|VOLUMES|||h||
Y|3|lv|root|vg0/root|50.0G|g|53687091200:|vg0 · in use
Y|3|pool|pool|vg0/pool|100.0G|y|107374182400:|vg0 · thin pool · 85% full, metadata 10.50%
Y|3|snap|a-very-long-snapshot-name-of-a-volume|vg0/snap|1.0G|r|1073741824:|vg0 · snapshot of root · 96% full
Y|4|group|/ETC/FSTAB|||h||
Y|4|fst|/|/|READ-ONLY|r|UUID=u-root / ext4 errors=remount-ro 0 1|it should be writable: the kernel switches a disk with errors to read-only (dmesg)
Y|4|fst|/srv/a/very/long/path/to/some/data|/srv/a|mounted|g|UUID=0123 /srv/a ext4 defaults 0 2|10% of 3.6T used · UUID=0123 · ext4 · defaults
Y|4|fst|/data|/data|not mounted|r|UUID=gone /data ext4 defaults 0 2|its device is not here · UUID=gone · ext4
Y|4|group|MOUNTED, NOT IN FSTAB|||h||
Y|4|mnt|/media/usb|/media/usb|mounted|d|/dev/sdq1|/dev/sdq1 · vfat · gone after a restart, unless a service mounts it
Y|5|io|sda||95% busy|r||read 10.0M/s (100/s) · write 2.0M/s (200/s) · 4 ms each
Y|5|io|nvme0n1||0% busy|g||read 0K/s (0/s) · write 0K/s (0/s)
Y|6|group|MOUNTED FROM ELSEWHERE|||h||
Y|6|net|/mnt/nas|/mnt/nas|no answer|r|nas:/v3|nas:/v3 · nfs4
EOF
}

frames_states() {
	printf '%s\n' devices smart raid lvm mounts io shares search noresults help settings empty loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' mountsend toast snapshot
}

frames_deep() { printf '%s\n' mounts smart help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_rows
	case $st in
	smart) SHEET=1 SEL=2 ;;
	raid) SHEET=2 ;;
	lvm | snapshot) SHEET=3 SEL=3 ;;
	mounts | mountsend) SHEET=4 SEL=2 ;;
	compact) SHEET=4 SEL=2 DENSITY=compact ;;
	io) SHEET=5 ;;
	shares) SHEET=6 SEL=1 ;;
	search) SHEET=4 SEARCHING=1 QUERY="usb" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) scan_apply </dev/null ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="reading disks and mounts…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="reading disks and mounts…" ;;
	toast) TOAST="/srv/a stays: the system, this toolbox or this session runs on it, unmount something else" TOASTC=$RE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	case $st in mountsend | snapshot) SEL=$((COUNT - 1)) ;; esac
	return 0
}
