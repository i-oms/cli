# Oracle Cloud, through `oci`. Sourced by ../run.sh, which explains the hooks.
# Everything there lives in compartments: each is asked for, one by one.

oracle_meta() {
	PV_T="Oracle Cloud" PV_B=oci PV_RGN=1 PV_EMPTY=1 PV_URL="https://docs.oracle.com/iaas/Content/API/SDKDocs/cliinstall.htm"
	PV_ENV="OCI_CLI_PROFILE OCI_CLI_REGION OCI_CLI_TENANCY OCI_CLI_USER OCI_CLI_AUTH OCI_CLI_KEY_FILE OCI_CLI_FINGERPRINT OCI_CLI_KEY_CONTENT"
	PV_BILL="Oracle calls it soft stop: after 15 minutes the power is cut. Standard shapes are not billed while stopped; Dense I/O, HPC, most GPU and optimized bare metal shapes still are. Volumes are billed always."
}
oracle_args() { # PX = "tenancy user" ; "-" as user = a session token
	export OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True
	CA=(--profile "$PF" --region "$RGI" --output json --max-retries 2 --connection-timeout 10 --read-timeout 50)
	[[ ${PX##* } != - ]] || CA+=(--auth security_token)
}

oracle_local() {
	local f=${OCI_CLI_CONFIG_FILE:-$HOME/.oci/config} n t u r l
	cl_ini "$f" "tenancy user region" "security_token_file" | LC_ALL=C awk -F"$U" -v U="$U" '
		!($1 in h) { h[$1] = 1; o[++c] = $1 } $2 != "" { v[$1, $2] = $3 }
		function g(s, k) { return (s, k) in v ? v[s, k] : v["DEFAULT", k] }
		END { for (i = 1; i <= c; i++) print o[i] U g(o[i], "tenancy") U g(o[i], "user") U g(o[i], "region") U g(o[i], "security_token_file") }' | while IFS= read -r l; do
		xsplit "$l"
		n=${X[0]} t=${X[1]:-} u=${X[2]:-} r=${X[3]:-} l="API key"
		[[ -z ${X[4]:-} ]] || u=- l="session"
		rg_ok "$r" || r=""
		if ! id_ok "$t" || [[ -z $u || $u == *[[:space:]]* ]]; then cl_tgt "$n" "$r" "none found" "the profile names no tenancy or no user" 0 "" y "no login"; else
			cl_tgt "$n" "$r" "$l" "" "$([[ $n == "${OCI_CLI_PROFILE:-DEFAULT}" ]] && echo 1 || echo 0)" "$t $u"
		fi
	done
}
oracle_regions() {
	cl_cap regions iam region-subscription list
	wait
	cl_map regions "${1:-1}" "the list of regions" raw "data.#" "r=region-name s=status" 'if (F["s"] == "READY") raw("region", F["r"]); skip = 1' || return
	REGIONS=$(cl_raw region | sed 's/|.*//' | tr '\n' ' ')
}

oracle_comps() { # sheet -> COMPS, the compartments that can be seen, the root with them
	local l n=0
	COMPS=""
	cl_cap comps iam compartment list --compartment-id "${PX%% *}" --compartment-id-in-subtree true --access-level ACCESSIBLE --include-root --all
	wait
	cl_map comps "$1" "the list of compartments" raw "data.#" "id=id s=lifecycle-state" 'if (F["s"] == "ACTIVE" || F["s"] == "") raw("comp", F["id"]); skip = 1' || return
	for l in $(cl_raw comp | sed 's/|.*//'); do
		id_ok "$l" || continue
		((n++ < 50)) || {
			cl_err "$1" compartments "partly read" "only the first 50 compartments are read"
			break
		}
		COMPS+="$l "
	done
}
oracle_each() { # name command… : asks it in every region and compartment, as name.region.number
	local n=$1 c i
	shift
	for RGI in $REGIONS; do
		i=0
		for c in $COMPS; do i=$((i + 1)) && cl_cap "$n.$RGI.$i" "$@" --compartment-id "$c" --all; done
	done
}
oracle_map() { # name sheet what … : cl_map for each of them
	local n=$1 c i rc=0
	shift
	for RGI in $REGIONS; do
		i=0
		for c in $COMPS; do i=$((i + 1)) && RGN_W=" in $RGI" && { cl_map "$n.$RGI.$i" "$@" || rc=1; }; done
	done
	RGN_W=""
	return "$rc"
}

OCI_INST='id=id name=display-name state=lifecycle-state type=shape zone=availability-domain at=time-created tags=freeform-tags.*'
oracle_inst() {
	oracle_comps 1
	oracle_each inst compute instance list
	oracle_each att compute vnic-attachment list
	oracle_each vn compute instance list-vnics
	wait
	oracle_map att 1 "attachments of addresses" raw "data.#" "i=instance-id v=vnic-id" 'raw("att", F["i"], F["v"]); skip = 1'
	oracle_map vn 1 addresses raw "data.#" "v=id p=public-ip q=private-ip g=nsg-ids.#" 'raw("vnic", F["v"], F["p"] " " F["q"], F["g"]); skip = 1'
	MAPV=$({ cl_raw att | sed 's/^/A|/' && cl_raw vnic | sed 's/^/V|/'; } | sort -u | tr '\n' "$U")
	oracle_map inst 1 instances inst "data.#" "$OCI_INST" '
		if (!q_) { q_ = split(m, a_, U); for (z_ = 1; z_ <= q_; z_++) { split(a_[z_], b_, "|"); if (b_[1] == "V") { ip_[b_[2]] = b_[3]; ns_[b_[2]] = b_[4] } else at2_[++w_] = b_[2] "|" b_[3] } }
		for (z_ = 1; z_ <= w_; z_++) { split(at2_[z_], b_, "|"); if (b_[1] == F["id"]) { F["ip"] = F["ip"] " " ip_[b_[2]]; F["fws"] = F["fws"] (F["fws"] == "" ? "" : " ") ns_[b_[2]] } }
		'"$OCI_ST"
	MAPV=""
}
OCI_ST='k_ = split(F["ip"], a_, " "); for (z_ = 1; z_ <= k_; z_++) if (inner(a_[z_])) F["priv"] = F["priv"] " " a_[z_]; else F["pub"] = F["pub"] " " a_[z_]
	F["rg"] = rg; if (F["state"] == "TERMINATED") F["run"] = "gone"; sub(/^.*:/, "", F["zone"])'
oracle_one() {
	cl_cap one compute instance get --instance-id "$IN_ID"
	cl_cap vn compute instance list-vnics --instance-id "$IN_ID"
	wait
	cl_map vn 1 addresses raw "data.#" "p=public-ip q=private-ip g=nsg-ids.#" 'raw("net", F["p"] " " F["q"], F["g"]); skip = 1' || return
	MAPV=$(cl_raw net | tr '\n' "$U")
	cl_map one 1 instances inst data "$OCI_INST" 'q_ = split(m, d_, U); for (w_ = 1; w_ <= q_; w_++) { split(d_[w_], b_, "|"); F["ip"] = F["ip"] " " b_[1] }
		'"$OCI_ST"
	MAPV=""
}
oracle_power() {
	local v=SOFTSTOP
	case $1 in start) v=START ;; reboot) v=SOFTRESET ;; esac
	CP=(compute instance action --instance-id "$IN_ID" --action "$v" --query 'data."lifecycle-state"')
}

oracle_net() {
	local p='src=source t1=tcp-options.destination-port-range.min t2=tcp-options.destination-port-range.max u1=udp-options.destination-port-range.min u2=udp-options.destination-port-range.max proto=protocol note=description' g n r m=0 lg
	local e='F["from"] = F["t1"] F["u1"]; F["to"] = F["t2"] F["u2"]; F["rg"] = rg'
	oracle_comps 2
	oracle_each sl network security-list list
	oracle_each nsg network nsg list
	wait
	oracle_map sl 2 "security lists" rule "data.#.ingress-security-rules.#" "id=^1:id name=^1:display-name vcn=^1:vcn-id $p" "$e"'; F["used"] = "the subnets that name it"'
	oracle_map nsg 2 "network security groups" raw "data.#" "id=id n=display-name" 'raw("nsg", F["id"], F["n"], rg); skip = 1'
	lg=$(cl_raw nsg)
	while IFS='|' read -r g n r; do
		RGI=$r
		id_ok "$g" && rg_ok "$r" && ((m++ < 100)) && cl_cap "g.$g" network nsg rules list --nsg-id "$g" --direction INGRESS --all
	done <<<"$lg"
	wait
	while IFS='|' read -r g n RGI; do
		[[ -e $D/g.$g.rc ]] || { [[ -z $g ]] || cl_err 2 "the rules of ${n:-$g}" "not read" "only the first 100 groups are read"; continue; }
		MAPV=$g$U$n cl_map "g.$g" 2 "the rules of ${n:-$g}" rule "data.#" "$p" 'split(m, a_, U); F["id"] = F["on"] = a_[1]; F["name"] = a_[2]; '"$e"
	done <<<"$lg"
}

oracle_stor() {
	local b r n=0 max pub v e a ns="" lb
	ck_num CLOUD_BUCKETS 25
	max=$CK_N
	oracle_comps 3
	RGI=$RG cl_cap ns os ns get
	wait
	cl_map ns 3 "the name space of the buckets" raw "" "n=data" 'raw("ns", F["n"])' && ns=$(cl_raw ns) ns=${ns%%|*}
	oracle_each vol bv volume list
	oracle_each vat compute volume-attachment list
	oracle_each snap bv backup list
	[[ -z $ns ]] || oracle_each bk os bucket list --namespace-name "$ns"
	wait
	oracle_map vat 3 "attachments of volumes" raw "data.#" "v=volume-id i=instance-id s=lifecycle-state" 'if (F["s"] ~ /ATTACH(ED|ING)/ && F["s"] !~ /DETACH/) raw("vat", F["v"], F["i"]); skip = 1'
	MAPV=$(cl_raw vat | tr '\n' "$U")
	oracle_map vol 3 "block volumes" vol "data.#" "id=id name=display-name size=size-in-gbs s=lifecycle-state zone=availability-domain at=time-created kms=kms-key-id" '
		if (F["s"] ~ /^TERMINAT/) skip = 1; k_ = split(m, a_, U); for (z_ = 1; z_ <= k_; z_++) { split(a_[z_], b_, "|"); if (b_[1] == F["id"]) F["to"] = b_[2] }
		sub(/^.*:/, "", F["zone"]); F["enc"] = F["kms"] != "" ? "own key" : "by Oracle"'
	MAPV=""
	oracle_map snap 3 "volume backups" snap "data.#" "id=id name=display-name size=size-in-gbs state=lifecycle-state of=volume-id at=time-created" 'if (F["state"] ~ /^TERMINAT/) skip = 1; F["rg"] = rg'
	cl_na 3 "boot volumes" "this tool does not read them: see the console." "not looked at"
	[[ -n $ns ]] || return 0
	oracle_map bk 3 buckets raw "data.#" "n=name at=time-created" 'print "Q|bucket|" clean(F["n"]) "|" age(F["at"]) "|" rg; skip = 1'
	lb=$(cl_raw bucket)
	while IFS='|' read -r b a r; do
		RGI=$r
		id_ok "$b" && ((n++ < max)) && cl_cap "b.$r.$b" os bucket get --namespace-name "$ns" --bucket-name "$b"
	done <<<"$lb"
	wait
	while IFS='|' read -r b a RGI; do
		[[ -n $b ]] || continue
		pub="?" v="?" e="" ES=""
		if [[ ! -e $D/b.$RGI.$b.rc ]]; then pub=- ES="only the first $max are looked at (CLOUD_BUCKETS)"; elif cl_out "b.$RGI.$b"; then
			case $CO in *public-access-type:NoPublicAccess*) pub=no ;; *public-access-type:ObjectRead*) pub=yes ;; esac
			case $CO in *versioning:Enabled*) v="versioning on" ;; *versioning:Disabled*) v="versioning off" ;; *versioning:Suspended*) v="versioning paused" ;; esac
			case $CO in *kms-key-id:null*) e="by Oracle" ;; *kms-key-id:ocid*) e="own key" ;; esac
		fi
		cl_bucket "$b" "$a" "$RGI" "$pub" "$v" "$e" "" "$ES"
	done <<<"$lb"
}

oracle_cost() {
	RGI=$RG
	month_span
	cl_cap cost usage-api usage-summary request-summarized-usages --tenant-id "${PX%% *}" --granularity MONTHLY --query-type COST \
		--time-usage-started "${MS}T00:00:00.000Z" --time-usage-ended "${MT}T00:00:00.000Z" --group-by '["service"]'
	wait
	cl_map cost 4 "month to date" cost "data.items.#" "k=service v=computed-amount c=currency" '
		v_ = num(F["v"]); t_ += v_; if (F["c"] ~ /[A-Z]/) cu_ = F["c"]; if (v_ >= 0.005) { sn_[++sc_] = F["k"]; sv_[sc_] = v_ }' "$AWK_COST"
}

oracle_ident() {
	local u=${PX##* }
	RGI=$RG
	if [[ $u == - ]]; then
		cl_who "signed in with" "a session" g "the token does not say whose it is"
		return
	fi
	cl_cap me iam user get --user-id "$u"
	cl_cap keys iam user api-key list --user-id "$u" --all
	wait
	cl_map me 5 "who am I" who data "n=name d=description m=is-mfa-activated" '
		who("signed in as", F["n"], "g", F["d"]); who("MFA", F["m"] == "true" ? "on" : "off", F["m"] == "true" ? "g" : "y", F["m"] == "true" ? "" : "no second factor for the sign-in")'
	cl_map keys 5 "API keys" key "data.#" "f=fingerprint at=time-created s=lifecycle-state" 'key("key …" substr(F["f"], length(F["f"]) - 4), F["at"], tolower(F["s"]))'
}
