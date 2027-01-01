# Alibaba Cloud, through `aliyun`. Sourced by ../run.sh, which explains the hooks.

alibaba_meta() {
	PV_T="Alibaba Cloud" PV_B=aliyun PV_RGN=1 PV_URL="https://www.alibabacloud.com/help/en/cli/installation-guide"
	PV_ENV="ALIBABA_CLOUD_PROFILE ALIBABA_CLOUD_ACCESS_KEY_ID ALIBABA_CLOUD_ACCESS_KEY_SECRET ALIBABA_CLOUD_SECURITY_TOKEN ALIBABA_CLOUD_REGION_ID"
	PV_BILL="This tool asks for standard mode (KeepCharging): a pay-as-you-go instance stays billed in full and keeps its machine and its address. Economical mode is in the console."
}
alibaba_args() {
	CA=(--region "$RGI")
	[[ $PF == "$ENVP" ]] || CA=(--profile "$PF" "${CA[@]}")
}

alibaba_local() {
	local f=$HOME/.aliyun/config.json r on=0 m
	if [[ -n ${ALIBABA_CLOUD_ACCESS_KEY_ID:-} ]]; then cl_tgt "$ENVP" "${ALIBABA_CLOUD_REGION_ID:-}" "access key" "from ALIBABA_CLOUD_ACCESS_KEY_ID" "$([[ -z ${ALIBABA_CLOUD_PROFILE:-} ]] && echo 1 || echo 0)"; fi
	cl_fields "$f" "profiles.#" "n=name m=mode r=region_id c=^0:current" | while IFS= read -r r; do
		xsplit "$r"
		m=${X[1]:-} on=0
		[[ ${X[0]} == "${ALIBABA_CLOUD_PROFILE:-${X[3]:-}}" ]] && on=1
		[[ -n $m ]] || { [[ ${X[0]} == default ]] && continue; }
		rg_ok "${X[2]:-}" || X[2]=""
		cl_tgt "${X[0]}" "${X[2]}" "${m:-none found}" "" "$on"
	done
}
ali_list() { # capture name, command, path of the list : every page
	local n=$1 c=$2 p=$3
	shift 3
	cl_cap "$n" ecs "$c" --RegionId "$RGI" --PageSize "${ALI_PS:-100}" "$@" --pager "path=$p" PageNumber=PageNumber PageSize=PageSize TotalCount=TotalCount
}
alibaba_regions() {
	cl_cap regions ecs DescribeRegions
	wait
	cl_map regions "${1:-1}" "the list of regions" raw "Regions.Region.#" "r=RegionId" 'raw("region", F["r"]); skip = 1' || return
	REGIONS=$(cl_raw region | sed 's/|.*//' | tr '\n' ' ')
}

alibaba_imap() {
	cl_map "$1" 1 instances inst "Instances.Instance.#" "id=InstanceId name=InstanceName state=Status type=InstanceType zone=ZoneId at=CreationTime pub=PublicIpAddress.IpAddress.# eip=EipAddress.IpAddress priv=VpcAttributes.PrivateIpAddress.IpAddress.# in=InnerIpAddress.IpAddress.# tk=Tags.Tag.#.TagKey tv=Tags.Tag.#.TagValue fws=SecurityGroupIds.SecurityGroupId.# mode=StoppedMode pay=InstanceChargeType loc=LocalStorageAmount spot=SpotStrategy" '
		F["pub"] = F["pub"] " " F["eip"]; F["priv"] = F["priv"] " " F["in"]; k_ = split(F["tk"], a_, " "); split(F["tv"], b_, " ")
		if (k_ == split(F["tv"], b_, " ")) for (z_ = 1; z_ <= k_; z_++) F["tags"] = F["tags"] (z_ > 1 ? " " : "") a_[z_] "=" b_[z_]; else F["tags"] = F["tk"]
		if (F["state"] == "Stopped") F["note"] = F["mode"] == "StopCharging" ? "economical mode: only disks and addresses are billed" : F["pay"] == "PrePaid" ? "" : "off, but still billed"
		if (F["pay"] == "PrePaid") F["note"] = add(F["note"], "subscription")
		if (F["spot"] != "" && F["spot"] != "NoSpot") F["note"] = add(F["note"], "spot")'
}
alibaba_inst() {
	for RGI in $REGIONS; do ali_list "inst.$RGI" DescribeInstances Instances.Instance; done
	wait
	for RGI in $REGIONS; do RGN_W=" in $RGI" alibaba_imap "inst.$RGI"; done
}
alibaba_one() {
	cl_cap one ecs DescribeInstances --RegionId "$RGI" --InstanceIds "[\"$IN_ID\"]"
	wait
	alibaba_imap one
}
alibaba_power() {
	case $1 in
	start) CP=(ecs StartInstance --InstanceId "$IN_ID") ;;
	stop) CP=(ecs StopInstance --InstanceId "$IN_ID" --StoppedMode KeepCharging) ;;
	*) CP=(ecs RebootInstance --InstanceId "$IN_ID") ;;
	esac
}

alibaba_net() {
	local g n c r m=0 lg
	for RGI in $REGIONS; do ali_list "sg.$RGI" DescribeSecurityGroups SecurityGroups.SecurityGroup; done
	wait
	for RGI in $REGIONS; do
		RGN_W=" in $RGI" cl_map "sg.$RGI" 2 "security groups" raw "SecurityGroups.SecurityGroup.#" "id=SecurityGroupId n=SecurityGroupName" 'raw("sg", F["id"], F["n"], rg); skip = 1'
	done
	lg=$(cl_raw sg)
	while IFS='|' read -r g n r; do
		RGI=$r
		id_ok "$g" && rg_ok "$r" && ((m++ < 200)) && cl_cap "g.$g" ecs DescribeSecurityGroupAttribute --RegionId "$r" --SecurityGroupId "$g" --Direction ingress
	done <<<"$lg"
	wait
	while IFS='|' read -r g n RGI; do
		[[ -e $D/g.$g.rc ]] || { [[ -z $g ]] || cl_err 2 "the rules of ${n:-$g}" "not read" "only the first 200 groups are read"; continue; }
		cl_map "g.$g" 2 "the rules of ${n:-$g}" rule "Permissions.Permission.#" "id=^0:SecurityGroupId name=^0:SecurityGroupName act=Policy proto=IpProtocol p=PortRange src=SourceCidrIp s6=Ipv6SourceCidrIp sg=SourceGroupId pl=SourcePrefixListId note=Description next_=^0:NextToken" '
			if (F["name"] == "") F["name"] = F["id"]; F["on"] = F["id"]; if (F["p"] !~ /^-1/) { sub(/\//, "-", F["p"]); F["ports"] = F["p"] }
			F["src"] = F["src"] " " F["s6"] " " F["sg"] " " F["pl"]; gsub(/ +/, " ", F["src"]); sub(/^ /, "", F["src"]); sub(/ $/, "", F["src"]); F["rg"] = rg'
	done <<<"$lg"
}

alibaba_stor() {
	for RGI in $REGIONS; do
		ali_list "vol.$RGI" DescribeDisks Disks.Disk
		ali_list "snap.$RGI" DescribeSnapshots Snapshots.Snapshot
	done
	wait
	cl_na 3 "OSS buckets" "this tool does not read them: aliyun ossutil ls does." "not looked at"
	for RGI in $REGIONS; do
		RGN_W=" in $RGI"
		cl_map "vol.$RGI" 3 disks vol "Disks.Disk.#" "id=DiskId name=DiskName size=Size state=Status zone=ZoneId type=Category to=InstanceId enc=Encrypted at=CreationTime"
		cl_map "snap.$RGI" 3 snapshots snap "Snapshots.Snapshot.#" "id=SnapshotId name=SnapshotName size=SourceDiskSize state=Status of=SourceDiskId at=CreationTime"
	done
	RGN_W=""
}

alibaba_cost() {
	RGI=$RG
	month_span
	cl_cap cost bssopenapi QueryBillOverview --BillingCycle "${MS%-*}"
	wait
	cl_map cost 4 "month to date" cost "Data.Items.Item.#" "k=ProductName v=PretaxAmount c=Currency ok=^0:Success msg=^0:Message" '
		v_ = num(F["v"]); t_ += v_; cu_ = F["c"]; if (!(F["k"] in s_)) { s_[F["k"]] = ++sc_; sn_[sc_] = F["k"] } sv_[s_[F["k"]]] += v_; t_note = "before tax"' "$AWK_COST"
}

alibaba_ident() {
	local u
	RGI=$RG
	cl_cap me sts GetCallerIdentity
	wait
	cl_map me 5 "who am I" who "" "a=Arn t=IdentityType n=AccountId" 'raw("arn", F["a"]); who("signed in as", F["a"], "g", F["t"]); who("account", F["n"])' || return
	u=$(cl_raw arn) u=${u%%|*}
	if [[ $u != *:user/* ]] || ! id_ok "${u##*/}"; then
		cl_who "MFA and key age" "not told" d "only a RAM user can ask for its own"
		return
	fi
	cl_cap keys ram ListAccessKeys --UserName "${u##*/}"
	cl_cap mfa ram GetUserMFAInfo --UserName "${u##*/}"
	wait
	cl_map keys 5 "access keys" key "AccessKeys.AccessKey.#" "k=AccessKeyId s=Status at=CreateDate" 'key("key …" substr(F["k"], length(F["k"]) - 3), F["at"], tolower(F["s"]))'
	if grep -q 'EntityNotExist.User.MFADevice' "$D/mfa.err" "$D/mfa" 2>/dev/null; then cl_who MFA off y "no second factor for the sign-in"; else
		cl_map mfa 5 MFA who "" "t=MFADevice.Type" 'who("MFA", "on", "g", F["t"])'
	fi
}
