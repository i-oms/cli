# frames.sh — the vm tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: lines as the scan
# prints them go through the real reader; no hypervisor is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="VM MANAGER"
	TUI_DWG="VMS-031"
	LV_URI=qemu:///system
	return 0
}

fr_scan() {
	local u=aaaaaaaa-1111-2222-3333-444444444444 p
	p=$(printf '%064d' 7)
	cat <<EOT
H|8|16777216
B|libvirt|QEMU 9.2.0|up|1|8|16777216|
B|proxmox|8.4.1|partial|1|||storage not read: cfs-lock timed out while it waited for a very slow cluster file system
B|incus|6.0.4|up|0|32|134217728|
B|podman|6.2.1|up|1|8|16777216|only the containers of this user, root has its own
B|multipass||denied|1|||list failed: The client is not authenticated with the Multipass service
G|libvirt|$u|web|vm|running|400|8388608|1|192.168.122.10 2001:db8:85a3::8a2e:370:7334 10.0.0.5|debian.org/debian/12|| nvram agent
G|libvirt|bbbbbbbb-1111-2222-3333-444444444444|a-rather-long-guest-name-that-does-not-fit-the-column-at-all|vm|crashed|800|12582912|0|||| transient
G|proxmox|101|db|vm|running|400|4194304|1|192.168.1.50|l26|| pending lock:backup
G|proxmox|9000|template-deb12|vm|stopped|100|2097152|0||l26|| template
G|proxmox|200|日本語のコンテナ|ct|stopped||524288|1||debian||
G|incus|shop/cache|cache|ct|paused|150|262144|0|10.10.10.5|Debian trixie amd64 (20261230)|shop| ephemeral
G|podman|$p|db|ct|running|150|262144|1|10.88.0.3|docker.io/library/postgres:17|abc|
G|podman|abc|pg|pod|degraded||||||||
D|libvirt|$u|vda|disk|/var/lib/libvirt/images/web.qcow2|33554432|
D|libvirt|$u|vdb|disk|/var/lib/libvirt/images/a/very/long/path/that/goes/on/and/on/data.qcow2|1073741824|
D|libvirt|$u|sda|cdrom||| kept
D|podman|$p|0|mount|/var/lib/postgresql/data||
S|libvirt|$u|before-upgrade|before-upgrade|2026-12-30 10:00||running|0|
S|libvirt|$u|after-the-upgrade-of-everything-there-was|after-the-upgrade-of-everything-there-was|2026-12-31 10:00|before-upgrade|shutoff|1|
S|proxmox|101|nightly|nightly|2026-12-31 02:00 UTC||with memory|0|a note with a ! pipe and 日本語 that is long enough to need more than a line
P|libvirt|pool|default|default|running|104857600|99614720|/var/lib/libvirt/images|dir
P|libvirt|pool|iso|iso|inactive|||/srv/iso|dir
P|libvirt|volume|default|web.qcow2||33554432|8388608|/var/lib/libvirt/images/web.qcow2|file
P|libvirt|volume|default|old.qcow2||1073741824|8388608|/var/lib/libvirt/images/old.qcow2|file
P|podman|volume|volumes|${p}|anonymous|||/home/user/.local/share/containers/storage/volumes/${p}/_data|local
N|libvirt|default|active|nat|virbr0|192.168.122.1/255.255.255.0|x
N|libvirt|lab|inactive|isolated|virbr1||y
N|incus|incusbr0|managed|bridge||10.10.10.1/24 fd42:1234:5678:9abc::1/64|incusbr0
Z|
EOT
}

frames_states() {
	printf '%s\n' guests crashed locked podman snaps storage networks host backend search noresults help settings empty none busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' wide template paused pod longsnap badpool volume anonvol inactive remotehost denied missing toast loading
}

frames_deep() { printf '%s\n' guests snaps storage host help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1 LOADED=1
	scan_apply < <(fr_scan)
	case $st in
	guests) SEL=1 ;;
	crashed) SEL=2 ;;
	locked) SEL=4 ;;
	template) SEL=5 ;;
	wide) SEL=6 ;;
	paused) SEL=8 ;;
	podman) SEL=10 ;;
	pod) SEL=11 ;;
	snaps) SHEET=1 SEL=1 ;;
	longsnap) SHEET=1 SEL=2 ;;
	storage) SHEET=2 SEL=1 ;;
	badpool) SHEET=2 SEL=2 ;;
	volume) SHEET=2 SEL=4 ;;
	anonvol) SHEET=2 SEL=7 ;;
	networks) SHEET=3 SEL=1 ;;
	inactive) SHEET=3 SEL=2 ;;
	host) SHEET=4 SEL=1 ;;
	remotehost) SHEET=4 SEL=4 ;;
	backend) SHEET=4 SEL=8 ;;
	missing) SHEET=4 SEL=9 ;;
	denied) SHEET=4 SEL=12 ;;
	compact) SEL=1 DENSITY=compact ;;
	search) SEARCHING=1 QUERY="db" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty)
		scan_apply <<<$'H|8|16777216\nB|podman|6.2.1|up|1|8|16777216|\nZ|'
		SHEET=1
		;;
	none) scan_apply <<<$'H|8|16777216\nZ|' ;;
	loading)
		scan_apply <<<$'Z|'
		LOADED=0
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="asking the hypervisors…" ;;
	toast) TOAST="Multipass changes the size of a stopped guest only: t shuts it down" TOASTC=$YE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
