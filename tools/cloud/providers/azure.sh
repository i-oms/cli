# Azure, through `az`. Sourced by ../run.sh, which explains the hooks.

azure_meta() {
	PV_T=Azure PV_B=az PV_OFF=deallocate PV_URL="https://learn.microsoft.com/cli/azure/install-azure-cli"
	PV_BILL="Azure calls it deallocate: the machine is given back and no longer billed; its disks and reserved addresses still are. (A stop from inside the VM, or az vm stop, goes on being billed.)"
}
azure_args() { # PX = "subscription-id user"
	CZ=(--output json --only-show-errors)
	[[ -z $PX ]] || CZ=(--subscription "${PX%% *}" "${CZ[@]}")
}

azure_local() { # the subscriptions `az login` wrote down ; two of one name go by their id
	local l all n
	all=$(cl_fields "${AZURE_CONFIG_DIR:-$HOME/.azure}/azureProfile.json" "subscriptions.#" "n=name id=id s=state d=isDefault u=user.name t=user.type")
	while IFS= read -r l; do
		xsplit "$l"
		n=${X[0]}
		[[ ${X[1]:-} =~ ^[0-9a-fA-F-]{36}$ ]] || continue
		(($(grep -cF -- "$n$U" <<<"$all") < 2)) || n=${X[1]}
		[[ ${X[3]:-} == true ]] && X[3]=1 || X[3]=0
		if [[ ${X[2]} == Enabled ]]; then cl_tgt "$n" "" "${X[5]:-login}" "" "${X[3]}" "${X[1]} ${X[4]:-}"; else
			cl_tgt "$n" "" "${X[5]:-login}" "the subscription is ${X[2]}" "${X[3]}" "${X[1]} ${X[4]:-}" y "${X[2]}"
		fi
	done <<<"$all"
}

azure_imap() { # name item
	cl_map "$1" 1 "virtual machines" inst "$2" "id=id vmid=vmId name=name more=resourceGroup state=powerState type=hardwareProfile.vmSize loc=location zs=zones.# at=timeCreated pub=publicIps priv=privateIps tags=tags.* nic=networkProfile.networkInterfaces.#.id ps=provisioningState" '
		gsub(/,/, " ", F["pub"]); gsub(/,/, " ", F["priv"]); F["zone"] = F["loc"] (F["zs"] == "" ? "" : "-" F["zs"]); F["rg"] = F["loc"]; gsub(/ /, "-", F["zone"])
		F["fws"] = tolower(F["nic"]); if (F["state"] == "") F["state"] = "unknown"
		if (F["state"] == "VM stopped") { F["run"] = "half"; F["note"] = "off, but still billed: deallocate gives the machine back" }
		if (F["ps"] == "Failed") F["note"] = add(F["note"], "its last change failed")'
}
azure_inst() {
	CL_TMO=150 cl_cap inst vm list --show-details
	wait
	azure_imap inst "#"
}
azure_one() {
	cl_cap one vm show --show-details --resource-group "$IN_MORE" --name "$IN_NAME"
	wait
	azure_imap one ""
}
azure_warn() {
	local a o
	WARN+=("What is on its temporary disk (D: or /mnt, when its size has one) is lost.")
	for a in ${X[5]}; do
		[[ $a =~ ^[0-9a-fA-F.:]+$ ]] || continue
		o=$(ut_tmo 60 cl network public-ip list --query "[?ipAddress=='$a'].publicIPAllocationMethod" </dev/null 2>/dev/null)
		case $o in
		*Static*) ;;
		*Dynamic*) WARN+=("Its public address $a is dynamic: it is given back, and a start brings another one.") ;;
		*) WARN+=("Whether its public address $a is static could not be read; a dynamic one changes.") ;;
		esac
	done
}
azure_power() {
	local v=$1
	case $v in stop) v=deallocate ;; reboot) v=restart ;; esac
	CP=(vm "$v" --resource-group "$IN_MORE" --name "$IN_NAME" --no-wait)
}

azure_net() {
	cl_cap net network nsg list
	wait
	cl_map net 2 "network security groups" rule "#.securityRules.#" "id=^1:id name=^1:name rg=^1:location nics=^1:networkInterfaces.#.id subs=^1:subnets.#.id rule=name act=access dir=direction pr=priority proto=protocol src=sourceAddressPrefix s2=sourceAddressPrefixes.# ports=destinationPortRange p2=destinationPortRanges.#" '
		if (F["dir"] != "Inbound") skip = 1
		F["src"] = F["src"] " " F["s2"]; sub(/^ /, "", F["src"]); F["ports"] = F["ports"] " " F["p2"]; F["on"] = tolower(F["nics"])
		k_ = split(F["nics"] " " F["subs"], a_, " "); for (z_ = 1; z_ <= k_; z_++) F["used"] = F["used"] (z_ > 1 ? " " : "") base(a_[z_])
		F["note"] = F["rule"] ", priority " F["pr"] (k_ ? "" : ", attached to nothing")'
}

azure_stor() {
	cl_cap acc storage account list
	# "az disk list" asks for one resource group since 2.94: the same list for the whole subscription.
	cl_cap vol rest --method get --url "https://management.azure.com/subscriptions/${PX%% *}/providers/Microsoft.Compute/disks?api-version=2025-01-02"
	cl_cap snap snapshot list
	wait
	cl_map acc 3 "storage accounts" raw "#" "n=name at=creationTime r=primaryLocation p=allowBlobPublicAccess k=encryption.keySource" '
		print "Q|bucket|" clean(F["n"]) "|" age(F["at"]) "|" clean(F["r"]) "|" clean(F["p"]) "|" (F["k"] ~ /[Kk]eyvault/ ? "own key" : "by Azure"); skip = 1'
	local n a r p k
	while IFS='|' read -r n a r p k; do
		[[ -n $n ]] && cl_bucket "$n" "$a" "$r" "$([[ $p == false ]] && echo no || echo may)" "a storage account" "$k" "" ""
	done <<<"$(cl_raw bucket)"
	cl_map vol 3 disks vol "value.#" "id=id name=name size=properties.diskSizeGB state=properties.diskState rg=location type=sku.name to=managedBy at=properties.timeCreated enc=properties.encryption.type next_=^0:nextLink" '
		F["to"] = base(F["to"]); if (F["state"] == "Reserved" && F["to"] != "") F["note"] = "its VM is deallocated"'
	cl_map snap 3 snapshots snap "#" "id=id name=name size=diskSizeGB s2=diskSizeGb rg=location of=creationData.sourceResourceId at=timeCreated" 'if (F["size"] == "") F["size"] = F["s2"]; F["of"] = base(F["of"])'
}

azure_cost() {
	cl_cap cost rest --method post --url "https://management.azure.com/subscriptions/${PX%% *}/providers/Microsoft.CostManagement/query?api-version=2025-03-01" \
		--body '{"type":"ActualCost","timeframe":"MonthToDate","dataset":{"granularity":"None","aggregation":{"totalCost":{"name":"Cost","function":"Sum"}},"grouping":[{"type":"Dimension","name":"ServiceName"}]}}'
	wait
	cl_map cost 4 "month to date" cost "properties.rows.#" "a=0 b=1 c=2 cols=^0:properties.columns.#.name next_=^0:properties.nextLink" '
		if (!q_) q_ = split(F["cols"], h_, " ")
		v_[1] = F["a"]; v_[2] = F["b"]; v_[3] = F["c"]; for (z_ = 1; z_ <= 3; z_++) g_[h_[z_]] = v_[z_]
		t_ += num(g_["Cost"]); cu_ = g_["Currency"]; if (num(g_["Cost"]) >= 0.005) { sn_[++sc_] = g_["ServiceName"]; sv_[sc_] = num(g_["Cost"]) }' "$AWK_COST"
}

azure_ident() {
	cl_cap me account show
	wait
	cl_map me 5 "who am I" who "" "u=user.name t=user.type n=name i=id te=tenantId" '
		raw("me", F["u"], F["t"]); who("signed in as", F["u"], "g", F["t"]); who("subscription", F["n"], "d", F["i"]); who("tenant", F["te"])' || return
	local u t
	IFS='|' read -r u t <<<"$(cl_raw me)"
	t=${t%%|*}
	if [[ $t == servicePrincipal && $u =~ ^[0-9a-fA-F-]{36}$ ]]; then # not a managed identity
		PX="" cl_cap keys ad app credential list --id "$u" # Entra ID knows no subscription
		wait
		cl_map keys 5 "its secrets" key "#" "id=displayName at=startDateTime e=endDateTime" 'key("secret " F["id"], F["at"], "ends " substr(F["e"], 1, 10))'
	fi
	cl_who MFA "not told" d "az does not say whether the user has a second factor: see Entra ID"
}
