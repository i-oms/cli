# frames.sh — the backup tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the whole
# host is fed through scan_apply exactly as scan_job output would be
# (J/X/I/T/K/D/P/G/N/S lines), and nothing here runs tar, pg_dump, a
# scheduler install or writes a file. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="BACKUP MANAGER"
	TUI_DWG="BAK-016"
	SUDO=""
	return 0
}

fr_bk_reset() {
	J_LINE=() J_RAW=() J_ID=() J_TYPE=() J_SRC=() J_DEST=() J_SCHED=() J_KEEP=() J_EXCL=() J_OPT=() J_BAD=()
	J_FREE=() J_RC=() J_WHEN=() J_AGO=() J_DUR=() J_LKB=() J_LARCH=() J_LMSG=() J_PID=()
	J_WORDS=() J_NEXT=() J_INST=() J_ISCHED=() J_NSNAP=() J_TOT=()
	J_QC=() J_QN=() J_QW=() J_QT=() J_MNT=() J_MPRE=() J_TR=() J_UKB=() J_USEC=() J_DHIST=() J_FULL=() J_FC=()
	P_JOB=() P_PATH=() P_KB=() P_FILES=() P_VER=() P_VMSG=()
	G_WHEN=() G_ID=() G_ST=() G_MSG=()
	SJ=0
	SCHED_BE=""
	NOW_HUMAN=""
	JOBS_ERR=""
	BK_JOBS=/home/dev/.config/cli-toolbox/jobs.conf
	BK_STATE=/home/dev/.local/state/cli-toolbox-backup
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# Seven jobs: a healthy scheduled folder backup, a postgres-in-docker with
# warnings and keep-all, a sqlite job whose last run failed and whose
# schedule went stale, a redis job running right now, one that never ran,
# a bad line and a long-named folder job. Drills passed, failed, not done and never
# tried; a mount point that is gone; every size trend and a full disk ahead. Snapshots cover ok / damaged /
# no-manifest / unchecked; the log has every status word.
fr_bk_linux() {
	fr_bk_reset
	scan_apply <<'EOF'
N|2026-12-13 12:00:00
S|crontab
J|3|shop-folders|folder|/home/dev/projects|/mnt/backup/shop|30 2 * * *|7|*.log;node_modules|level=6||3¦shop-folders¦folder¦/home/dev/projects¦/mnt/backup/shop¦30 2 * * *¦7¦*.log;node_modules¦level=6¦
J|9|pg-main|postgres|docker:shop-db|/mnt/backup/db|manual|0||user=backup;pre=/usr/local/bin/pre-backup.sh||9¦pg-main¦postgres¦docker:shop-db¦/mnt/backup/db¦manual¦0¦¦user=backup;pre=/usr/local/bin/pre-backup.sh¦
J|14|doorbell-sqlite|sqlite|/home/dev/data/app.db|/mnt/backup/sqlite|@daily|14||||14¦doorbell-sqlite¦sqlite¦/home/dev/data/app.db¦/mnt/backup/sqlite¦@daily¦14¦¦¦
J|20|redis-cache|redis|docker:cache|/mnt/backup/redis|*/30 * * * *|10||||20¦redis-cache¦redis¦docker:cache¦/mnt/backup/redis¦*/30 * * * *¦10¦¦¦
J|25|notes-folder|folder|/home/dev/notes|/mnt/backup/notes|manual|3||||25¦notes-folder¦folder¦/home/dev/notes¦/mnt/backup/notes¦manual¦3¦¦¦
J|31|mysql-old|oracle|/x|/y|manual|3|||unknown type "oracle"|31¦mysql-old¦oracle¦/x¦/y¦manual¦3¦¦¦unknown type "oracle"
J|36|folder-backup-very-long-name-2026|folder|/home/dev/media|/mnt/backup/media|0 4 * * 0|4||mode=rsync||36¦folder-backup-very-long-name-2026¦folder¦/home/dev/media¦/mnt/backup/media¦0 4 * * 0¦4¦¦mode=rsync¦
X|0|daily at 02:30|2026-12-14 02:30
X|1|manual|
X|2|daily at 03:00|2026-12-14 03:00
X|3|every 30 minutes|2026-12-13 12:30
X|4|manual|
X|6|weekly on Sun at 04:00|2026-12-20 04:00
I|0|on|30 2 * * *
I|1|off|
I|2|stale|0 3 * * *
I|3|on|*/30 * * * *
I|4|off|
I|6|off|
T|0|0|2026-12-13 02:30:04|9h ago|42s|482344|shop-folders-20261213-023004.tgz|ok (512 files, 470.9M)
T|1|10|2026-12-12 22:05:11|14h ago|3m 12s|12582912|pg-main-20261212-220511.dump|completed with warnings (2 tables skipped)
T|2|1|2026-12-13 03:00:02|9h ago|1s|0||error: unable to open database file
T|6|0|2026-12-13 04:00:20|8h ago|95s|73400320|folder-backup-very-long-name-2026-20261213-040020|ok (rsync)
Q|0|g|7|ok 3d|shop-folders-20261210-023004.tgz: restored, all 511 entries there
Q|1|y|30|not drilled|the dump uses dblink, which can act outside a scratch database while it is restored (2026-12-12 22:08:40), the last good one 31d ago
Q|2|r|7|failed|doorbell-sqlite-20261212-030001.db.gz does not restore (2026-12-12 03:00:09): integrity_check: *** in database main *** Page 4: btreeInitPage() returns error code 11
Q|4|y|7|not yet|no restore was tried yet
M|2|/mnt/backup|/mnt/backup
M|1|pre|/mnt/backup
Z|0|steady|476800|41|40 41 42 40 41 41 42 
Z|1|smaller|25165824|190|182 190 192 
Z|6|unknown|73400320|95|95 
F|0|
F|0|12
F|6|
K|3|5123
D|0|512000000
D|1|104857600
D|2|204800000
P|0|/mnt/backup/shop/shop-folders-20261206-023001.tgz|470000|510|ok|
P|0|/mnt/backup/shop/shop-folders-20261207-023003.tgz|471200|510|ok|
P|0|/mnt/backup/shop/shop-folders-20261208-023001.tgz|468900|509||
P|0|/mnt/backup/shop/shop-folders-20261209-023002.tgz|474100|510||
P|0|/mnt/backup/shop/shop-folders-20261210-023004.tgz|476800|511||
P|0|/mnt/backup/shop/shop-folders-20261211-023001.tgz|477500|511||
P|0|/mnt/backup/shop/shop-folders-20261212-023002.tgz|479000|511|ok|
P|0|/mnt/backup/shop/shop-folders-20261213-023004.tgz|482344|512|bad|checksum mismatch: manifest says crc 9f2c41aa, archive has 77aa10c9
P|1|/mnt/backup/db/pg-main-20261211-220509.dump|12000000||nomanifest|
P|1|/mnt/backup/db/pg-main-20261212-220511.dump|12582912||ok|
P|2|/mnt/backup/sqlite/doorbell-sqlite-20261212-030001.db.gz|2048|||
G|2026-12-13 11:58:01|shop-folders|ok|snapshot ok (512 files, 470.9M in 42s)
G|2026-12-13 03:00:02|doorbell-sqlite|failed|error: unable to open database file (exit 1)
G|2026-12-12 22:05:11|pg-main|warn|completed with warnings (2 tables skipped)
G|2026-12-12 02:30:00|shop-folders|skipped|destination /mnt/backup/shop is inside the source
G|2026-12-11 22:09:00|pg-main|ok|snapshot ok (12.0M in 3m 02s)
G|2026-12-11 02:30:01|shop-folders|ok|snapshot ok (511 files, 466.3M in 41s)
G|2026-12-10 02:30:04|shop-folders|warn|tar: 2 files changed while reading
G|2026-12-09 02:30:02|shop-folders|ok|snapshot ok (510 files, 463.0M in 40s)
G|2026-12-09 02:30:03|shop-folders|retain|removed 1 old snapshot(s), keep 7
G|2026-12-08 02:30:01|shop-folders|failed|destination not writable: /mnt/backup/shop
G|2026-12-07 02:30:03|shop-folders|ok|snapshot ok (510 files, 460.2M in 40s)
EOF
	return 0
}

frames_states() {
	printf '%s\n' jobs snapshots log search noresults help settings \
		pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' jobunc jobwarn jobfail jobrun jobnever jobbad joblong snapbad \
		snapother logfail end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. jobs carries both layouts (auto switches
	# at 64x16), the help overlay has to fit at every size.
	printf '%s\n' jobs help
}

fr_bk_pick() { # f_idx value : select the row holding it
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
	fr_bk_linux

	case $st in
	jobs | jobunc | jobwarn | jobfail | jobrun | jobnever | jobbad | joblong) SHEET=0 ;;
	snapshots | snapbad | snapother) SHEET=1 ;;
	log | logfail) SHEET=2 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="pg"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-job"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_bk_reset
		LOADED=0
		;;
	empty)
		fr_bk_reset
		scan_apply <<'EOF'
N|2026-12-13 12:00:00
S|crontab
EOF
		;;
	toast)
		TOAST="✔ shop-folders finished (470.9M in 42s)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading backup jobs…"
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
	snapother) SJ=1 ;;
	end) SHEET=2 ;;
	esac

	[[ $st == jobunc ]] && J_UNC[1]="pre /usr/local/bin/pre-backup.sh"
	build_list

	case $st in
	jobunc) fr_bk_pick 1 ;;
	jobwarn) fr_bk_pick 1 ;;
	jobfail) fr_bk_pick 2 ;;
	jobrun) fr_bk_pick 3 ;;
	jobnever) fr_bk_pick 4 ;;
	jobbad) fr_bk_pick 5 ;;
	joblong) fr_bk_pick 6 ;;
	snapbad) fr_bk_pick 1 ;;
	snapother) fr_bk_pick 3 ;;
	logfail) fr_bk_pick 1 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
