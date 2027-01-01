# OpenStack (OVHcloud and other clouds that run it), through `openstack`. Sourced by
# ../run.sh, which explains the hooks. Columns with a blank in the name: "~" in a path.

openstack_meta() {
	PV_T=OpenStack PV_B=openstack PV_RGN=2 PV_URL="https://docs.openstack.org/python-openstackclient/latest/"
	PV_ENV="OS_CLOUD OS_AUTH_URL OS_TOKEN OS_PASSWORD OS_USERNAME OS_PROJECT_NAME OS_PROJECT_ID OS_TENANT_ID OS_TENANT_NAME OS_REGION_NAME OS_AUTH_TYPE OS_APPLICATION_CREDENTIAL_ID OS_APPLICATION_CREDENTIAL_SECRET"
	PV_BILL="It keeps its place and its addresses. Whether it is still billed is up to the operator; most do, until it is shelved or deleted."
}
openstack_args() {
	CA=()
	[[ $PF == "$ENVP" ]] || {
		CA=(--os-cloud "$PF")
		openstack_file
		export OS_CLIENT_CONFIG_FILE=$OS_F # the program would look into the current folder first
	}
	[[ -z $RGI ]] || CA+=(--os-region-name "$RGI")
}
openstack_file() { # -> OS_F
	OS_F=${OS_CLIENT_CONFIG_FILE:-}
	[[ -n $OS_F ]] || for OS_F in "$HOME/.config/openstack/clouds.yaml" "$HOME/Library/Application Support/openstack/clouds.yaml" /etc/openstack/clouds.yaml; do [[ -r $OS_F ]] && break; done
}

openstack_local() {
	local n r p
	if [[ -n ${OS_AUTH_URL:-} ]]; then cl_tgt "$ENVP" "${OS_REGION_NAME:-}" "${OS_AUTH_TYPE:-password}" "from OS_AUTH_URL" "$([[ -z ${OS_CLOUD:-} ]] && echo 1 || echo 0)" "${OS_PROJECT_NAME:-${OS_PROJECT_ID:-}}"; fi
	openstack_file
	[[ -r $OS_F ]] || return 0
	LC_ALL=C awk -v U="$U" '
		function val(s) { sub(/^[^:]*:[ \t]*/, "", s); sub(/[ \t]+#.*$/, "", s); gsub(/["\047]/, "", s); return s }
		{ sub(/\r$/, ""); gsub(/[\001-\010\013-\037\177]/, "?") }
		/^[ \t]*(#|$)/ { next }
		/^[^ \t]/ { in_ = /^clouds:/; ind = 0; next }
		in_ { match($0, /^[ \t]*/); if (!ind) ind = RLENGTH; if (RLENGTH == ind) { p = $0; sub(/^[ \t]*/, "", p); sub(/:[ \t]*$/, "", p); gsub(/["\047]/, "", p); o[++c] = p; next } }
		in_ && /^[ \t]*region_name:/ { r[p] = val($0) }
		in_ && /^[ \t]*project_(name|id):/ { j[p] = val($0); gsub(/ /, "_", j[p]) }
		END { for (i = 1; i <= c; i++) print o[i] U r[o[i]] U j[o[i]] }' "$OS_F" | while IFS= read -r p; do
		xsplit "$p"
		n=${X[0]} r=${X[1]:-} p=${X[2]:-}
		rg_ok "$r" || r=""
		cl_tgt "$n" "$r" clouds.yaml "" "$([[ $n == "${OS_CLOUD:-}" ]] && echo 1 || echo 0)" "$p"
	done
}
openstack_regions() {
	RGI="" cl_cap regions region list -f json
	wait
	cl_map regions "${1:-1}" "the list of regions" raw "#" "r=Region" 'raw("region", F["r"]); skip = 1' || return
	REGIONS=$(cl_raw region | sed 's/|.*//' | tr '\n' ' ')
}

OS_ST='
	s_ = F["state"]; F["run"] = s_ == "ACTIVE" ? "on" : s_ == "SHUTOFF" ? "off" : s_ == "ERROR" ? "bad" : "busy"; F["rg"] = rg
	k_ = split(F["ip"], a_, " "); for (z_ = 1; z_ <= k_; z_++) { if (inner(a_[z_])) F["priv"] = F["priv"] " " a_[z_]; else F["pub"] = F["pub"] " " a_[z_] }
	if (s_ ~ /^(PAUSED|SUSPENDED|SHELVED)/) F["note"] = tolower(s_) ": this tool does not wake it up"'
openstack_inst() { # without --long: with it, client 10.8 puts Properties in twice and the columns shift
	for RGI in ${REGIONS:-""}; do cl_cap "inst.$RGI" server list -f json -c ID -c Name -c Status -c Networks -c Flavor -c "Availability Zone" -c Properties -c "Created At" -c "Security Groups"; done
	wait
	for RGI in ${REGIONS:-""}; do
		RGN_W=${RGI:+ in $RGI} cl_map "inst.$RGI" 1 servers inst "#" "id=ID name=Name state=Status ip=Networks.* type=Flavor zone=Availability~Zone tags=Properties.* at=Created~At fws=Security~Groups.#" '
			gsub(/[^ =]*=/, "", F["ip"]); '"$OS_ST"
	done
}
openstack_one() {
	cl_cap one server show "$IN_ID" -f json
	wait
	cl_map one 1 servers inst "" "id=id name=name state=status ip=addresses.* type=flavor.name zone=OS-EXT-AZ:availability_zone at=created fws=security_groups.#.name" '
		gsub(/[^ =]*=/, "", F["ip"]); '"$OS_ST"
}
openstack_power() {
	case $1 in
	reboot) CP=(server reboot --soft "$IN_ID") ;;
	*) CP=(server "$1" "$IN_ID") ;;
	esac
}

openstack_net() {
	for RGI in ${REGIONS:-""}; do
		cl_cap "sg.$RGI" security group list -f json
		cl_cap "net.$RGI" security group rule list -f json
	done
	wait
	for RGI in ${REGIONS:-""}; do
		RGN_W=${RGI:+ in $RGI}
		cl_map "sg.$RGI" 2 "security groups" raw "#" "id=ID n=Name" 'raw("sg", F["id"], F["n"]); skip = 1' || continue
		MAPV=$(cl_raw sg | tr '\n' "$U")
		cl_map "net.$RGI" 2 "the rules of security groups" rule "#" "id=ID proto=IP~Protocol src=IP~Range ports=Port~Range dir=Direction g=Remote~Security~Group ag=Remote~Address~Group sg=Security~Group" '
			if (F["dir"] != "ingress") skip = 1
			k_ = split(m, a_, U); for (z_ = 1; z_ <= k_; z_++) { split(a_[z_], b_, "|"); nm_[b_[1]] = b_[2] }
			F["name"] = nm_[F["sg"]] != "" ? nm_[F["sg"]] : F["sg"]; F["on"] = F["name"]; F["used"] = F["sg"]; F["rg"] = rg
			if (F["g"] != "") F["src"] = "group " (nm_[F["g"]] != "" ? nm_[F["g"]] : F["g"]); else if (F["ag"] != "") F["src"] = "address group " F["ag"]'
	done
	RGN_W="" MAPV=""
}

openstack_stor() {
	local r lb c m=0 max pub
	ck_num CLOUD_BUCKETS 25
	max=$CK_N
	for RGI in ${REGIONS:-""}; do
		cl_cap "c.$RGI" container list -f json --all
		cl_cap "vol.$RGI" volume list --long -f json
		cl_cap "snap.$RGI" volume snapshot list --long -f json
	done
	wait
	for RGI in ${REGIONS:-""}; do
		RGN_W=${RGI:+ in $RGI}
		ut_rc "$D" "c.$RGI"
		if ((RCN)) && grep -qiE 'object-store.*not found|no object-store|public endpoint for object-store' "$D/c.$RGI.err"; then cl_na 3 "containers$RGN_W" "this cloud has no object store"; else
			cl_map "c.$RGI" 3 containers raw "#" "n=Name" 'raw("bucket", F["n"], rg); skip = 1'
		fi
		cl_map "vol.$RGI" 3 volumes vol "#" "id=ID name=Name size=Size state=Status type=Type to=Attached~to.#.server_id" 'F["rg"] = rg'
		cl_map "snap.$RGI" 3 snapshots snap "#" "id=ID name=Name size=Size state=Status of=Volume at=Created~At" 'F["rg"] = rg'
	done
	RGN_W="" lb=$(cl_raw bucket)
	while IFS='|' read -r c RGI r; do
		[[ -n $c ]] && ((m < max)) && id_ok "$c" || continue
		m=$((m + 1))
		cl_cap "b.$m" container show "$c" -f json -c read_acl
	done <<<"$lb"
	wait
	m=0
	while IFS='|' read -r c RGI r; do
		[[ -n $c ]] || continue
		pub=- r="only the first $max are looked at (CLOUD_BUCKETS)"
		if ((m < max)) && id_ok "$c"; then
			m=$((m + 1)) r=""
			if cl_out "b.$m"; then
				pub=no
				[[ $CO == *.r:\** || $CO == *'*:*'* ]] && pub=yes
			else pub="?" r=$ES; fi
		fi
		cl_bucket "$c" "" "$RGI" "$pub" "?" "" "" "$r"
	done <<<"$lb"
}

openstack_cost() { cl_na 4 "month to date" "OpenStack has no common command for the cost: see the bills of the operator."; }

openstack_ident() {
	cl_cap me token issue -f json -c user_id -c project_id -c expires
	cl_cap keys application credential list -f json
	wait
	cl_map me 5 "who am I" who "" "u=user_id p=project_id e=expires" 'who("signed in as", F["u"], "g", "the id of the user"); who("project", F["p"]); who("session ends", F["e"])'
	cl_map keys 5 "application credentials" who "#" "n=Name e=Expires~At x=Unrestricted" 'who("credential " F["n"], F["e"] == "" ? "never ends" : "ends " substr(F["e"], 1, 10), F["x"] == "true" ? "y" : "d", F["x"] == "true" ? "unrestricted: it can make more credentials" : "")'
	cl_who "MFA and key age" "not told" d "openstack does not say"
}
