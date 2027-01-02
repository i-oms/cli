# frames.sh — the cloud tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: rows as scan_job
# prints them go through the real take and merge; no provider's program is started.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="CLOUD"
	TUI_DWG="CLD-034"
	start_scan() { return 0; } # nothing is asked while frames are drawn
	return 0
}

fr_rows() { # target
	local u=$U
	CLOUD_TARGET=""
	FR_0="Y|0|group|AWS|||h||
Y|0|tgt|aws:dev|dev|set up|g|aws${u}eu-central-1${u}access key${u}1${u}|
Y|0|tgt|aws:a-profile-with-a-name-that-is-longer-than-its-column|a-profile-with-a-name-that-is-longer-than-its-column|set up|g|aws${u}ap-southeast-1${u}web identity${u}0${u}|
Y|0|tgt|aws:shop-production|shop-production|set up|g|aws${u}us-east-1${u}role${u}0${u}|
Y|0|tgt|aws:bare|bare|no login|y|aws${u}${u}none found${u}0${u}|no key and no sign-in stands in the profile
Y|0|group|Google Cloud|||h||
Y|0|tgt|gcloud:work|work|set up|g|gcloud${u}${u}account${u}1${u}shop-dev me@example.com|
Y|0|group|Azure|||h||
Y|0|none|azure||not installed|d|azure|az: https://learn.microsoft.com/cli/azure/install-azure-cli
"
	FR_1="Y|1|inst|web-1|i-0123456789abcdef0|running|g|i-0123456789abcdef0${u}7776000${u}t3.medium${u}eu-central-1a${u}eu-central-1${u}198.51.100.7${u}10.0.1.5${u}Name=web-1 env=dev team=a-team-with-a-long-name${u}sg-0123${u}198.51.100.7${u}on${u}${u}1${u}1${u}web-1|this machine, your SSH session comes from it
Y|1|inst|a-worker-with-a-name-that-is-longer-than-its-column|i-0fedcba9876543210|stopping|y|i-0fedcba9876543210${u}60${u}m7i-flex.8xlarge${u}eu-central-1b${u}eu-central-1${u}2001:db8:85a3::8a2e:370:7334 203.0.113.9${u}10.0.1.6${u}${u}sg-1 sg-2 sg-3${u}${u}busy${u}${u}0${u}0${u}worker|in the auto scaling group a-group-with-a-long-name, spot
Y|1|inst|i-0aaaaaaaaaaaaaaaa|i-0aaaaaaaaaaaaaaaa|stopped|d|i-0aaaaaaaaaaaaaaaa${u}864000${u}t3.nano${u}eu-central-1c${u}eu-central-1${u}${u}10.0.1.7${u}${u}${u}${u}off${u}${u}0${u}0${u}|
"
	FR_2="Y|2|rule|db|sg-0123|tcp 5432 6379|r|sg-0123${u}tcp${u}5432 6379${u}0.0.0.0/0 ::/0${u}eu-central-1${u}allow${u}sg-0123${u}5432 6379${u}vpc-1|open to the whole internet: PostgreSQL 5432, Redis 6379, and the firewall of this machine lets it in: postgres 5432
Y|2|rule|a-security-group-with-a-name-longer-than-its-column|sg-4|all ports|r|sg-4${u}all${u}all ports${u}0.0.0.0/0${u}eu-central-1${u}allow${u}sg-4${u}1-65535${u}vpc-1|open to the whole internet: all ports
Y|2|rule|ssh|sg-5|tcp 22|y|sg-5${u}tcp${u}22${u}0.0.0.0/0${u}eu-central-1${u}allow${u}sg-5${u}22${u}|open to the whole internet: SSH 22
Y|2|rule|old|9|switched off: tcp 3306|d|9${u}tcp${u}3306${u}0.0.0.0/0${u}global${u}switched off:${u}${u}${u}all of default|network default, priority 1000
"
	FR_3="Y|3|group|BUCKETS|||h||
Y|3|bucket|a-public-bucket.example.com-with-a-long-name-that-does-not-fit|a|public|r|a${u}9000000${u}eu-central-1${u}yes${u}versioning off${u}AES256${u}12.4|open to the public
Y|3|bucket|backups|backups|private|g|backups${u}9000000${u}eu-central-1${u}no${u}versioning on${u}aws:kms${u}|
Y|3|group|VOLUMES|||h||
Y|3|vol|vol-0123456789abcdef0|vol-0123456789abcdef0|unattached|y|vol-0123456789abcdef0${u}900000${u}500${u}eu-central-1a${u}gp3${u}${u}no|nothing uses it, and it is billed
Y|3|group|SNAPSHOTS|||h||
Y|3|snap|before the upgrade|snap-1|completed|d|snap-1${u}900000${u}500${u}eu-central-1${u}vol-1|
Y|3|err|volumes in eu-west-1|volumes|not allowed|r||An error occurred (UnauthorizedOperation) when calling the DescribeVolumes operation: You are not authorized to perform this operation.
Y|3|na|backups of 12 Linodes||switched off|d||nobody can go back to an earlier state of them.
"
	FR_4="Y|4|total|month to date||1234.56 USD|g|1234.56${u}${u}USD|since 2026-12-01, before credits and tax are settled
Y|4|forecast|until the end of the month||2345.67 USD|d|2345.67${u}${u}USD|
Y|4|service|Amazon Elastic Compute Cloud - Compute||1000.00 USD|d|1000${u}${u}USD|
"
	FR_5="Y|5|who|signed in as||arn:aws:iam::123456789012:user/a-user-with-a-long-name|g||
Y|5|who|MFA||off|y||no second factor for the sign-in
Y|5|key|key …AB12||912 days|y|${u}78796800|older than 365 days: make a new one
Y|5|na|owner, age and MFA||not told|d||the provider does not tell whose token it is
"
	PARTS=("" "" "" "" "" "") RD=(0 0 0 0 0 0) TG="" PV="" PF="" RG="" PX="" PAID_OK=0
	take "$FR_0"'F|end|1' 0
	find_tgt "$1"
	take "$FR_0"'F|end|1' 0
}
fr_part() { # sheet
	local v=FR_$1
	SHEET=$1
	take "${!v}"'F|end|1' "$1"
}

frames_states() {
	printf '%s\n' providers longtgt instances network storage cost costask identity prod region search noresults help settings notarget empty busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' nologin notinst worker off rulessh bucket snap denied key allregions noregion loading toast
}

frames_deep() { printf '%s\n' providers instances storage help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0 LOADED=1
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	case $st in
	prod) fr_rows aws:shop-production ;;
	longtgt) fr_rows aws:a-profile-with-a-name-that-is-longer-than-its-column ;;
	noregion) fr_rows aws:bare ;;
	notarget) fr_rows none ;;
	*) fr_rows aws:dev ;;
	esac
	case $st in
	longtgt) SEL=2 ;;
	nologin) SEL=4 ;;
	notinst) SEL=8 ;;
	instances | prod | region | search | noresults | compact | tiny) fr_part 1 ;;
	worker) fr_part 1 && SEL=1 ;;
	off) fr_part 1 && SEL=2 ;;
	network) fr_part 2 ;;
	rulessh) fr_part 2 && SEL=2 ;;
	storage) fr_part 3 && SEL=1 ;;
	bucket) fr_part 3 && SEL=2 ;;
	snap) fr_part 3 && SEL=6 ;;
	denied) fr_part 3 && SEL=7 ;;
	cost) fr_part 4 ;;
	costask) SHEET=4 ;;
	identity) fr_part 5 ;;
	key) fr_part 5 && SEL=2 ;;
	allregions) fr_part 1 && RALL=1 ;;
	notarget | noregion) SHEET=1 ;;
	empty) SHEET=1 && take 'F|end|1' 1 ;;
	esac
	case $st in
	search) QUERY=web SEARCHING=1 ;;
	noresults) QUERY=zzz ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 ;;
	busy) SHEET=2 BG_PID=$$ JOB=scan JOB_SH=2 BUSY_MSG="asking AWS for its firewall rules…" ;;
	loading) LOADED=0 PARTS=("" "" "" "" "" "") TG="" && merge ;;
	toast) TOAST="web-1: stop was asked for; r shows how far it is" TOASTC=$GR ;;
	compact) DENSITY=compact ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
