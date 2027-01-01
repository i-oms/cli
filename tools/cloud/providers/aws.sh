# AWS, through `aws` (CLI v2). Sourced by ../run.sh, which explains the hooks.

aws_meta() {
	PV_T=AWS PV_B=aws PV_RGN=1 PV_AGE=started PV_URL="https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
	PV_ENV="AWS_PROFILE AWS_DEFAULT_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN"
	PV_BILL="A stopped instance costs nothing itself; its volumes and Elastic IP addresses are still billed."
	PV_PAID="AWS bills each request to Cost Explorer (0.01 USD); this asks two or more."
}
aws_args() {
	CA=(--region "$RGI" --output json --no-cli-pager --cli-connect-timeout 10 --cli-read-timeout 50)
	[[ $PF == "$ENVP" ]] || CA=(--profile "$PF" "${CA[@]}")
}

aws_local() { # ~/.aws: names of profiles and how they sign in
	local c=${AWS_CONFIG_FILE:-$HOME/.aws/config} k=${AWS_SHARED_CREDENTIALS_FILE:-$HOME/.aws/credentials} cur=${AWS_PROFILE:-${AWS_DEFAULT_PROFILE:-default}} env=${AWS_REGION:-${AWS_DEFAULT_REGION:-}} n r l s
	if [[ -n ${AWS_ACCESS_KEY_ID:-} ]]; then
		cl_tgt "$ENVP" "$env" "access key" "from AWS_ACCESS_KEY_ID" "$([[ -z ${AWS_PROFILE:-} ]] && echo 1 || echo 0)"
		[[ -n ${AWS_PROFILE:-} ]] || cur=""
	fi
	{
		cl_ini "$c" "region source_profile" "sso_session sso_start_url role_arn credential_process aws_access_key_id login_session web_identity_token_file" | sed 's/^/c/'
		cl_ini "$k" "" "aws_access_key_id credential_process" | sed 's/^/k/'
	} | LC_ALL=C awk -F"$U" '
		{ f = substr($1, 1, 1); s = substr($1, 2) }
		f == "c" { if (s ~ /^profile[ \t]/) { sub(/^profile[ \t]+/, "", s); gsub(/^"|"$/, "", s) } else if (s != "default") next }
		!(s in n) { n[s] = ++c; o[c] = s }
		$2 == "region" { r[s] = $3; next }
		$2 ~ /^sso/ { l[s] = "SSO" } $2 == "role_arn" { l[s] = "role" } $2 == "login_session" { l[s] = "aws login" }
		$2 == "credential_process" && l[s] == "" { l[s] = "program" } $2 == "web_identity_token_file" { l[s] = "web identity" }
		$2 == "aws_access_key_id" && l[s] == "" { l[s] = "access key" }
		END { for (i = 1; i <= c; i++) print o[i] "\037" r[o[i]] "\037" l[o[i]] }' | while IFS= read -r l; do
		xsplit "$l"
		n=${X[0]} r=${X[1]:-} s=${X[2]:-}
		[[ -n $r ]] || r=$env
		if [[ -z $s ]]; then cl_tgt "$n" "$r" "none found" "no key and no sign-in stands in the profile" "$([[ $n == "$cur" ]] && echo 1 || echo 0)" "" y "no login"; else
			cl_tgt "$n" "$r" "$s" "" "$([[ $n == "$cur" ]] && echo 1 || echo 0)"
		fi
	done
}

aws_regions() { # those the account has switched on
	cl_cap regions ec2 describe-regions --query "Regions[].RegionName"
	wait
	cl_map regions "${1:-1}" "the list of regions" raw "#" "r=" 'raw("region", F["r"]); skip = 1' || return
	REGIONS=$(cl_raw region | sed 's/|.*//' | tr '\n' ' ')
}

AWS_Q='Reservations[].Instances[].{id:InstanceId,name:Tags[?Key==`Name`]|[0].Value,st:State.Name,ty:InstanceType,z:Placement.AvailabilityZone,pub:NetworkInterfaces[].PrivateIpAddresses[].Association.PublicIp,pu1:PublicIpAddress,priv:NetworkInterfaces[].PrivateIpAddresses[].PrivateIpAddress,own:NetworkInterfaces[].PrivateIpAddresses[].Association.IpOwnerId,at:LaunchTime,sg:SecurityGroups[].GroupId,tags:Tags[].join(`=`,[Key,Value]),asg:Tags[?Key==`aws:autoscaling:groupName`]|[0].Value,root:RootDeviceType,life:InstanceLifecycle}'
aws_imap() {
	cl_map "$1" 1 instances inst "#" "id=id name=name state=st type=ty zone=z pub=pub.# p1=pu1 priv=priv.# own=own.# at=at fws=sg.# tags=tags.# asg=asg root=root life=life" '
		if (F["state"] == "terminated") F["run"] = "gone"
		if (F["state"] == "stopping" || F["state"] == "pending" || F["state"] == "shutting-down") F["run"] = "busy"
		F["pub"] = F["pub"] " " F["p1"]; n_ = split(F["own"], o_, " "); split(F["pub"], p_, " ")
		for (z_ = 1; z_ <= n_; z_++) if (o_[z_] == "amazon") F["eph"] = F["eph"] (F["eph"] == "" ? "" : " ") p_[z_]
		if (F["asg"] != "") F["note"] = "in the auto scaling group " F["asg"]
		if (F["life"] != "") F["note"] = add(F["note"], F["life"])
		if (F["root"] == "instance-store") F["note"] = add(F["note"], "its root disk is an instance store")'
}
aws_inst() {
	for RGI in $REGIONS; do cl_cap "inst.$RGI" ec2 describe-instances --query "$AWS_Q"; done
	wait
	for RGI in $REGIONS; do RGN_W=" in $RGI" aws_imap "inst.$RGI"; done
}
aws_one() {
	cl_cap one ec2 describe-instances --instance-ids "$IN_ID" --query "$AWS_Q"
	wait
	aws_imap one
}
aws_warn() {
	local t=${X[2]}
	[[ $FR_N == *"auto scaling group"* ]] && WARN+=("Its auto scaling group will take it for broken, end it for good and start another one.")
	[[ $FR_N == *"its root disk is an instance store"* ]] && STOP_NO="not stopped: AWS cannot stop an instance whose root disk is an instance store"
	id_ok "$t" || return 0
	t=$(ut_tmo 30 cl ec2 describe-instance-types --instance-types "$t" --query "InstanceTypes[0].InstanceStorageSupported" </dev/null 2>/dev/null)
	case $t in
	*true*) WARN+=("This type has instance store disks: what is on them is lost (EBS volumes stay).") ;;
	*false*) ;;
	*) WARN+=("Whether it has instance store disks could not be read; what is on such a disk is lost.") ;;
	esac
}
aws_power() { CP=(ec2 "$1-instances" --instance-ids "$IN_ID"); }

aws_net() {
	for RGI in $REGIONS; do cl_cap "net.$RGI" ec2 describe-security-groups --query "SecurityGroups[].{id:GroupId,name:GroupName,vpc:VpcId,p:IpPermissions}"; done
	wait
	for RGI in $REGIONS; do
		RGN_W=" in $RGI" cl_map "net.$RGI" 2 "security groups" rule "#.p.#" "id=^1:id name=^1:name used=^1:vpc proto=IpProtocol from=FromPort to=ToPort src=IpRanges.#.CidrIp s6=Ipv6Ranges.#.CidrIpv6 sg=UserIdGroupPairs.#.GroupId pl=PrefixListIds.#.PrefixListId" '
			F["src"] = F["src"] " " F["s6"] " " F["sg"] " " F["pl"]; gsub(/ +/, " ", F["src"]); sub(/^ /, "", F["src"]); sub(/ $/, "", F["src"]); F["on"] = F["id"]'
	done
}

aws_stor() {
	local i n=0 a r b v e pub why max=${CLOUD_BUCKETS:-25} lb=""
	[[ $max =~ ^[0-9]{1,4}$ ]] || max=25
	RGI=$RG
	cl_cap buckets s3api list-buckets --query "Buckets[].{n:Name,at:CreationDate,r:BucketRegion}"
	for RGI in $REGIONS; do
		cl_cap "vol.$RGI" ec2 describe-volumes --query "Volumes[].{id:VolumeId,name:Tags[?Key==\`Name\`]|[0].Value,sz:Size,st:State,z:AvailabilityZone,ty:VolumeType,to:Attachments[].InstanceId,at:CreateTime,enc:Encrypted}"
		cl_cap "snap.$RGI" ec2 describe-snapshots --owner-ids self --query "Snapshots[].{id:SnapshotId,name:Tags[?Key==\`Name\`]|[0].Value,sz:VolumeSize,st:State,of:VolumeId,at:StartTime}"
	done
	wait
	for RGI in $REGIONS; do
		RGN_W=" in $RGI" cl_map "vol.$RGI" 3 volumes vol "#" "id=id name=name size=sz state=st zone=z type=ty to=to.# at=at enc=enc"
		RGN_W=" in $RGI" cl_map "snap.$RGI" 3 snapshots snap "#" "id=id name=name size=sz state=st of=of at=at"
	done
	RGI=$RG
	cl_map buckets 3 buckets raw "#" "n=n at=at r=r" 'raw("bucket", F["n"], age(F["at"]), F["r"]); skip = 1'
	lb=$(cl_raw bucket)
	while IFS='|' read -r b a r; do
		[[ -n $b ]] && ((n < max)) && id_ok "$b" || continue
		n=$((n + 1))
		cl_cap "b.$b.pab" s3api get-public-access-block --bucket "$b" --query "PublicAccessBlockConfiguration.[IgnorePublicAcls,RestrictPublicBuckets]"
		cl_cap "b.$b.pol" s3api get-bucket-policy-status --bucket "$b" --query "PolicyStatus.IsPublic"
		cl_cap "b.$b.acl" s3api get-bucket-acl --bucket "$b" --query "Grants[].Grantee.URI"
		cl_cap "b.$b.ver" s3api get-bucket-versioning --bucket "$b" --query "Status"
		cl_cap "b.$b.enc" s3api get-bucket-encryption --bucket "$b" --query "ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm"
	done <<<"$lb"
	wait
	while IFS='|' read -r b a r; do
		[[ -n $b ]] || continue
		[[ -e $D/b.$b.pab ]] || {
			cl_bucket "$b" "$a" "$r" - "" "" "" "only the first $max are looked at (CLOUD_BUCKETS)"
			continue
		}
		pub=no v="?" e="?" i="" why=""
		if cl_out "b.$b.pab"; then i=$CO; elif [[ $CO != *NoSuchPublicAccessBlock* ]]; then pub="?" why=$ES; fi
		if [[ $i != "[true,"* ]]; then
			if cl_out "b.$b.acl"; then [[ $CO == *AllUsers* || $CO == *AuthenticatedUsers* ]] && pub=yes; elif [[ $pub == no ]]; then pub="?" why=$ES; fi
		fi
		if [[ $i != *",true]" && $pub != yes ]]; then
			if cl_out "b.$b.pol"; then [[ $CO == true ]] && pub=yes; elif [[ $CO != *NoSuchBucketPolicy* ]]; then pub="?" why=$ES; fi
		fi
		cl_out "b.$b.ver" && { v=${CO:-off}; }
		if cl_out "b.$b.enc"; then e=$CO; elif [[ $CO == *EncryptionConfigurationNotFound* ]]; then e=none; fi
		i=""
		[[ $pub == yes ]] && i="by its policy or ACL; only a block for the whole account could still stop it"
		[[ $pub == "?" ]] && i=$why
		cl_bucket "$b" "$a" "$r" "$pub" "versioning ${v//[^A-Za-z]/?}" "$e" "" "$i"
	done <<<"$lb"
}

aws_cost() {
	month_span
	RGI=us-east-1 # Cost Explorer has one address
	cl_cap cost ce get-cost-and-usage --time-period "Start=$MS,End=$MT" --granularity MONTHLY --metrics UnblendedCost --group-by Type=DIMENSION,Key=SERVICE
	[[ $MT == "$ME" ]] || cl_cap fore ce get-cost-forecast --time-period "Start=$MT,End=$ME" --granularity MONTHLY --metric UNBLENDED_COST
	wait
	cl_map cost 4 "month to date" cost "ResultsByTime.#.Groups.#" "k=Keys.# v=Metrics.UnblendedCost.Amount c=Metrics.UnblendedCost.Unit next_=^0:NextPageToken" '
		t_ += num(F["v"]); cu_ = F["c"]; if (num(F["v"]) >= 0.005) { sn_[++sc_] = F["k"]; sv_[sc_] = num(F["v"]) }; t_note = "since '"$MS"', before credits and tax are settled"' "$AWK_COST"
	if [[ $MT != "$ME" ]]; then
		cl_map fore 4 "forecast" cost "" "v=Total.Amount c=Total.Unit" 'cost("rest of the month", "forecast", F["v"], F["c"], "a forecast of AWS, on top of what stands above")'
	fi
}
aws_ident() {
	local user=0
	RGI=$RG
	cl_cap me sts get-caller-identity
	cl_cap sum iam get-account-summary --query "SummaryMap.{mfa:AccountMFAEnabled,keys:AccountAccessKeysPresent}"
	wait
	cl_map me 5 "who am I" who "" "a=Account arn=Arn" 'raw("arn", F["arn"]); who("signed in as", F["arn"], F["arn"] ~ /:root$/ ? "y" : "g", F["arn"] ~ /:root$/ ? "the root user: use an IAM user or SSO for daily work" : ""); who("account", F["a"])' || return
	[[ $(cl_raw arn) == *:user/* ]] && user=1
	if ((user)); then
		cl_cap keys iam list-access-keys --query "AccessKeyMetadata[].{id:AccessKeyId,st:Status,at:CreateDate}"
		cl_cap mfa iam list-mfa-devices --query "length(MFADevices)"
		wait
		cl_map keys 5 "access keys" key "#" "id=id st=st at=at" 'key("access key …" substr(F["id"], length(F["id"]) - 3), F["at"], F["st"] == "Active" ? "" : "switched off")'
		if cl_out mfa; then
			if [[ $CO == 0 ]]; then cl_who MFA none y "a password alone opens this user"; else cl_who MFA on g ""; fi
		else
			err_text "$D/mfa" "$RCN"
			cl_err 5 MFA "$ES" "$ET"
		fi
	else cl_who MFA "not told" d "a role or SSO login: its provider decides about MFA"; fi
	cl_map sum 5 "the root user" who "" "m=mfa k=keys" 'who("root user MFA", F["m"] == "1" ? "on" : "off", F["m"] == "1" ? "g" : "r", F["m"] == "1" ? "" : "whoever has the root password has the account"); if (F["k"] + 0 > 0) who("root user keys", "there are some", "r", "delete them: a root key can do everything")'
}
