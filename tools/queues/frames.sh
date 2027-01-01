# frames.sh — the queues tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: rows as scan_job
# prints them go through the real take; no broker and no docker is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="QUEUES"
	TUI_DWG="QUE-035"
	unset QUEUES_CONTAINERS QUEUES_HOST
	RATED=1
	have() { return 0; }
	return 0
}

fr_rows() {
	local u=$U
	printf '%s\n' "Y|0|broker|a-container-with-a-rather-long-name-nats-1|a-container-with-a-rather-long-name-nats-1|no program|y|nats$u$u-$u$u$u${u}0${u}0${u}container a-container-with-a-rather-long-name-nats-1${u}a-container-with-a-rather-long-name-nats-1$u|nats, and a published port or a nats-box container to use it from, was not found on this machine
Y|0|broker|sessions|sessions|login refused|r|redis${u}sessions$u$u$u$u${u}0${u}0${u}container sessions${u}sessions$u|NOAUTH Authentication required.
Y|0|broker|shop-rabbit|shop-rabbit|alarm|r|rabbitmq${u}shop-rabbit$u$u$u${u}4.4.2${u}5${u}2${u}container shop-rabbit${u}shop-rabbit${u}200|an alarm is on, publishers are blocked: [\"disk_free_limit\"]
Y|0|broker|shop-kafka|shop-kafka|up|g|kafka${u}shop-kafka${u}localhost:9092${u}/opt/kafka/bin/${u}.sh${u}4.4.0${u}4${u}3${u}container shop-kafka${u}shop-kafka$u|
Y|0|broker|local:redis|local:redis|up|d|redis$u${u}127.0.0.1${u}redis-cli$u${u}7.4.12${u}0${u}0${u}this machine$u$u|no streams in it
Y|1|group|shop-rabbit|||h||
Y|1|queue|orders|shop-rabbit|123456|r|/${u}993001${u}869545${u}12${u}8.5${u}classic${u}0$u${u}0${u}734003200${u}123400${u}56${u}dead-letters${u}0${u}0$u|nobody reads it: more than 100000 messages wait
Y|1|queue|a-queue-with-a-name-that-is-longer-than-the-column-has-room.for|shop-rabbit|0|y|shop${u}12${u}12$u$u${u}quorum${u}2$u${u}1${u}0${u}0${u}0$u${u}0${u}0$u|1 of 3 members are offline
Y|1|queue|we?ird!name|shop-rabbit|4|g|/${u}4${u}0${u}0${u}0${u}classic${u}1$u${u}0${u}40${u}4${u}0$u${u}1${u}0$u|
Y|1|queue|amq.gen-JzTY20BRgKO|shop-rabbit|0|d|/${u}0${u}0${u}0${u}0${u}classic${u}0$u${u}0${u}0${u}0${u}0$u${u}0${u}1$u|
Y|1|err|queues of billing|shop-rabbit|no answer|r||timed out: 
Y|1|group|shop-kafka|||h||
Y|1|queue|orders.v1|shop-kafka|1048576|r|${u}1048576$u${u}250$u${u}topic${u}2${u}12${u}3$u$u$u${u}replicas 3${u}0${u}0$u|1 of 12 partitions have no leader
Y|1|queue|__consumer_offsets|shop-kafka|198|d|${u}198$u$u$u${u}compacted${u}0${u}50${u}0$u$u$u${u}replicas 1${u}0${u}1$u|
Y|2|group|shop-rabbit|||h||
Y|2|reader|amq.ctag-5cRzBd0c0e1|shop-rabbit|active|g|orders$u$u$u$u${u}consumer${u}1$u$u${u}1${u}active${u}/${u}20${u}1|
Y|2|group|shop-kafka|||h||
Y|2|cg|billing|shop-kafka|15000|y|orders.v1$u${u}90$u${u}0${u}group${u}0${u}0: at 5 of 5;1: at 0 of 9000, lag 9000;2: at 85 of 6085, lag 6000$u${u}0${u}Empty$u|nobody reads: the lag is over 10000
Y|2|cg|a group with blanks|shop-kafka|0|g|orders.v1$u${u}90$u${u}12.5${u}group${u}2${u}0: at 5 of 5, read$u${u}0${u}Stable$u|
Y|3|group|shop-rabbit|||h||
Y|3|vhost|/|shop-rabbit|vhost|g|vhost${u}Default virtual host${u}0|
Y|3|user|guest|shop-rabbit|user|g|user${u}administrator${u}0|
F|end|1"
}

frames_states() {
	printf '%s\n' brokers norunner login queues orders topic groups reader users err search noresults help settings none empty busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' up idle odd quorum inner fine dockerr loading scoped toast
}

frames_deep() { printf '%s\n' brokers queues groups users help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0 LOADED=1
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	unset QUEUES_CONTAINERS
	take "$(fr_rows)"
	case $st in
	login) SEL=1 ;;
	brokers) SEL=2 ;;
	up) SEL=3 ;;
	idle) SEL=4 ;;
	queues) SHEET=1 SEL=1 ;;
	orders) SHEET=1 SEL=1 DENSITY=comfortable ;;
	quorum) SHEET=1 SEL=2 ;;
	odd) SHEET=1 SEL=3 ;;
	err) SHEET=1 SEL=5 ;;
	topic) SHEET=1 SEL=7 ;;
	inner) SHEET=1 SEL=8 ;;
	reader) SHEET=2 SEL=1 ;;
	groups) SHEET=2 SEL=3 ;;
	fine) SHEET=2 SEL=4 ;;
	users) SHEET=3 SEL=2 ;;
	none) take 'F|end|1' ;;
	scoped) take 'F|end|1' && QUEUES_CONTAINERS="shop-* stage-*" ;;
	dockerr) take $'F|docker|failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running\nF|end|1' ;;
	empty) take $'Y|0|broker|local:redis|local:redis|up|d|redis|no streams in it\nF|end|1' && SHEET=1 ;;
	loading) take 'F|end|1' && LOADED=0 ;;
	busy) SHEET=1 SEL=1 BG_PID=$$ JOB=scan BUSY_MSG="reading once more, for the rates…" ;;
	search) SHEET=1 SEARCHING=1 QUERY="orders" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	toast) SHEET=1 SEL=3 TOAST="a name this tool does not pass on" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
