# frames.sh — the k8s tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: rows as scan_job
# prints them go through the real take and merge; kubectl is never started.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="KUBERNETES"
	TUI_DWG="K8S-023"
	have_kb() { return 0; }
	return 0
}

fr_rows() { # context
	local u=$U
	CTX="" NS="" K8S_CONTEXT="" K8S_NAMESPACE=""
	FR_LOC="F|cur|dev
Y|0|group|CONTEXTS|||h||
Y|0|ctx|dev|||g|dev${u}https://127.0.0.1:6443${u}admin${u}certificate${u}shop|
Y|0|ctx|arn:aws:eks:eu-central-1:123456789012:cluster/a-rather-long-cluster-name|||y|eks${u}https://0123456789ABCDEF.gr7.eu-central-1.eks.example.com${u}eks${u}program aws${u}|TLS certificate checks are off
Y|0|ctx|shop-production|||g|prod${u}https://192.0.2.10:6443${u}me${u}token${u}|
Y|6|fwd|127.0.0.1:8080|shop|running|g|8080${u}dev${u}svc/web${u}80${u}4242${u}2026-12-31 10:00|
Y|6|fwd|127.0.0.1:5432|a-long-namespace-name|ended|d|5432${u}arn:aws:eks:eu-central-1:123456789012:cluster/a-rather-long-cluster-name${u}sts/a-database-with-a-long-name${u}5432${u}4243${u}2026-12-31 09:00|
"
	FR_CL="Y|0|group|NAMESPACES|||h||
Y|0|ns|default||Active|g|u1${u}86400|
Y|0|ns|a-namespace-that-is-going-away||Terminating|y|u2${u}864000|being deleted
Y|1|group|DEPLOYMENTS|||h||
Y|1|deploy|web-front-end-with-a-name-longer-than-its-column|shop|1/3|y|w1${u}90000${u}3${u}1${u}3${u}registry.example.com/a/very/long/path/to/an/image:v1.2.3-with-a-tag nginx:alpine${u}web side${u}80 443${u}${u}0|2 of 3 not ready
Y|1|deploy|api|shop|0/2|r|w2${u}90000${u}2${u}0${u}2${u}api:1${u}api${u}${u}${u}0|pods cannot be made (see the events)
Y|1|group|STATEFUL SETS|||h||
Y|1|sts|db|shop|1/1|g|w3${u}9000${u}1${u}1${u}1${u}postgres:17${u}db${u}5432${u}Delete,Delete${u}0|
Y|2|pod|api-7c5ddbdf54-abcde|shop|CrashLoopBackOff|r|p1${u}3600${u}0/1${u}1234${u}10.42.0.7${u}node-1${u}deploy/api${u}api${u}8080${u}${u}0${u}api:1${u}0${u}init|last end of api: OOMKilled (137)
Y|2|pod|web-front-end-with-a-name-longer-than-its-column-6f9-x1|shop|Running|g|p2${u}3600${u}2/2${u}0${u}2001:db8:85a3::8a2e:370:7334${u}a-node-with-a-long-name.example.com${u}deploy/web-front-end-with-a-name-longer-than-its-column${u}web side${u}80 443${u}cache tmp${u}0${u}nginx:alpine${u}0${u}|
Y|2|pod|lone|default|Completed|d|p3${u}60${u}0/1${u}0${u}${u}node-1${u}${u}c${u}${u}${u}0${u}busybox${u}1${u}|
Y|3|group|SERVICES|||h||
Y|3|svc|web|shop|LoadBalancer|y|s1${u}9000${u}10.43.1.2${u}http 80→http/TCP node 30080, https 443→https/TCP node 30443, metrics 9153→9153/TCP${u}${u}80 443 9153${u}app=web|no address from a load balancer
Y|3|group|INGRESSES|||h||
Y|3|ing|web|shop|nginx|g|i1${u}9000${u}shop.example.com${u}shop.example.com/ → web:80, a-very-long-host-name.shop.example.com/with/a/long/path → web:443${u}192.0.2.10${u}shop.example.com${u} web  web |
Y|4|node|node-1||Ready|g|n1${u}864000${u}control-plane${u}v1.36.1${u}192.0.2.10${u}Debian GNU/Linux 13 (trixie)${u}8${u}31.2G${u}110${u}node-role.kubernetes.io/control-plane:NoSchedule${u}containerd://2.1.0${u}0|
Y|4|node|a-node-with-a-long-name.example.com||cordoned|y|n2${u}864000${u}${u}v1.35.9${u}192.0.2.11${u}Talos${u}8${u}31.2G${u}110${u}${u}containerd://2.1.0${u}1|DiskPressure, takes no new pods
Y|5|event|pod/api-7c5ddbdf54-abcde|shop|BackOff|y|e1${u}30${u}421${u}Warning${u}kubelet|Back-off restarting failed container api in pod api-7c5ddbdf54-abcde_shop
Y|5|event|pod/web|shop|Pulled|d|e2${u}90${u}1${u}Normal${u}kubelet|a ! pipe and 日本語 in a message that is much longer than the column it has to stand in
"
	fr_take "$1"
}
fr_take() { # context
	set_ctx "$1"
	take "$FR_LOC"$'== cluster\n'"$FR_CL"$'F|end|1' 1
	set_ctx "$1"
	P_CL=$FR_CL CL_READ=1
	NS=""
	merge
}

frames_states() {
	printf '%s\n' contexts longctx workloads pods services nodes events forwards prod denied search noresults help settings nocontext empty busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' ns sts lone ingress cordoned wide ended nsempty loading nokubectl badconfig toast
}

frames_deep() { printf '%s\n' contexts workloads pods help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0 LOADED=1
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	have_kb() { return 0; }
	if [[ $st == prod ]]; then fr_rows shop-production; elif [[ $st == longctx ]]; then
		fr_rows arn:aws:eks:eu-central-1:123456789012:cluster/a-rather-long-cluster-name
	else fr_rows dev; fi
	case $st in
	longctx) SEL=1 ;;
	ns) SEL=4 ;;
	workloads) SHEET=1 ;;
	sts) SHEET=1 SEL=2 ;;
	pods | prod) SHEET=2 SEL=1 ;;
	lone) SHEET=2 SEL=2 ;;
	services) SHEET=3 ;;
	ingress) SHEET=3 SEL=1 ;;
	nodes) SHEET=4 ;;
	cordoned) SHEET=4 SEL=1 ;;
	events) SHEET=5 ;;
	wide) SHEET=5 SEL=1 ;;
	forwards) SHEET=6 ;;
	ended) SHEET=6 SEL=1 ;;
	denied)
		SHEET=1
		FR_CL=""
		local k
		for k in deployments "stateful sets" "daemon sets"; do
			FR_CL+="Y|1|err|$k|deploy|not allowed|r||Error from server (Forbidden): deployments.apps is forbidden: User \"system:serviceaccount:shop:limited\" cannot list resource \"deployments\" in API group \"apps\" at the cluster scope"$'\n'
		done
		fr_take dev
		;;
	nsempty)
		SHEET=2 FR_CL=""
		fr_take dev
		NS=shop
		;;
	nocontext)
		FR_LOC="" FR_CL="" F_cur=""
		fr_take ""
		;;
	badconfig)
		FR_LOC=$'F|cfg|error: error loading config file "/home/me/.kube/config": yaml: line 1: did not find expected node content\n' FR_CL=""
		fr_take ""
		;;
	nokubectl)
		have_kb() { return 1; }
		FR_LOC="" FR_CL=""
		fr_take ""
		;;
	empty) SHEET=6 FR_LOC="" FR_CL="" && fr_take dev ;;
	loading) LOADED=0 Y_KIND=() P_LOC="" P_CL="" && merge ;;
	busy) SHEET=2 BG_PID=$$ JOB=scan BUSY_MSG="asking dev…" ;;
	search) SHEET=2 SEARCHING=1 QUERY="api" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	toast) SHEET=2 TOAST="a name this tool does not pass on" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
