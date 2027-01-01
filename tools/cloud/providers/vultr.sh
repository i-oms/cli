# Vultr, through `vultr-cli`. Sourced by ../run.sh, which explains the hooks.

vultr_meta() {
	PV_T=Vultr PV_B=vultr-cli PV_URL="https://github.com/vultr/vultr-cli"
	PV_ENV="VULTR_API_KEY"
	PV_BILL="A stopped instance is still billed in full; only destroying it ends that. Its address stays."
}
vultr_args() { CA=(--output json); }

vultr_local() { # one key; the variable wins over the file
	local f=$HOME/.vultr-cli.yaml
	if [[ -n ${VULTR_API_KEY:-} ]]; then cl_tgt "$ENVP" "" "API key" "from VULTR_API_KEY" 1; fi
	[[ -r $f ]] && grep -qE '^api-key: *[^ ]' "$f" && cl_tgt default "" "API key" "" "$([[ -z ${VULTR_API_KEY:-} ]] && echo 1 || echo 0)"
	return 0
}

vultr_imap() { # name item
	cl_map "$1" 1 instances inst "$2" "id=id name=label host=hostname st=status state=power_status type=plan zone=region at=date_created pub=main_ip p6=v6_main_ip priv=internal_ip tags=tags.# fws=firewall_group_id next_=^0:meta.links.next" '
		if (F["st"] != "active") { F["state"] = F["st"]; F["run"] = F["st"] == "suspended" ? "bad" : "busy" }
		if (F["name"] == "") F["name"] = F["host"]; F["rg"] = F["zone"]; F["pub"] = F["pub"] " " F["p6"]'
}
vultr_inst() {
	cl_cap inst instance list --per-page 500
	wait
	vultr_imap inst "instances.#"
}
vultr_one() {
	cl_cap one instance get "$IN_ID"
	wait
	vultr_imap one instance
}
vultr_power() {
	local v=$1
	[[ $v != reboot ]] || v=restart
	CP=(instance "$v" "$IN_ID")
}

vultr_net() {
	local g n c m=0 lg
	cl_cap net firewall group list --per-page 500
	wait
	cl_map net 2 "firewall groups" raw "firewall_groups.#" "id=id n=description c=instance_count next_=^0:meta.links.next" 'raw("group", F["id"], F["n"], F["c"]); skip = 1' || return
	lg=$(cl_raw group)
	while IFS='|' read -r g n c; do
		id_ok "$g" && ((m++ < 100)) && cl_cap "g.$g" firewall rule list "$g" --per-page 500
	done <<<"$lg"
	wait
	while IFS='|' read -r g n c; do
		[[ -e $D/g.$g.rc ]] || { [[ -z $g ]] || cl_err 2 "the rules of ${n:-$g}" "not read" "only the first 100 groups are read"; continue; }
		MAPV=$g$U$n$U$c cl_map "g.$g" 2 "the rules of ${n:-$g}" rule "firewall_rules.#" "act=action proto=protocol ports=port net=subnet bits=subnet_size s=source note=notes next_=^0:meta.links.next" '
			split(m, a_, U); F["id"] = a_[1]; F["name"] = a_[2]; F["on"] = a_[1]; F["used"] = a_[3] " instances"; F["rg"] = "all"
			F["src"] = F["s"] != "" ? F["s"] : F["net"] "/" F["bits"]; if (a_[3] + 0 == 0) F["note"] = add(F["note"], "on no instance")'
	done <<<"$lg"
}

vultr_stor() {
	cl_cap vol block-storage list --per-page 500
	cl_cap snap snapshot list
	wait
	cl_na 3 buckets "vultr-cli knows subscriptions to Object Storage, not the buckets in them: an S3 program lists those."
	cl_map vol 3 "block storage" vol "blocks.#" "id=id name=label size=size_gb zone=region type=block_type to=attached_to_instance_label t2=attached_to_instance at=date_created next_=^0:meta.links.next" 'if (F["to"] == "") F["to"] = F["t2"]'
	cl_map snap 3 snapshots snap "snapshots.#" "id=id name=description b=size state=status at=date_created next_=^0:meta.links.next" 'F["size"] = int(num(F["b"]) / 1e9 + 0.5); F["rg"] = "all"'
}

vultr_cost() {
	cl_cap cost account info
	wait
	cl_map cost 4 "the account" cost account "p=pending_charges b=balance" '
		cost("month to date", "total", F["p"], "USD", "pending charges"); cost("balance", "service", F["b"], "USD", "less than 0 is credit")'
}

vultr_ident() {
	cl_cap me account info
	wait
	cl_map me 5 "who am I" who account "n=name e=email r=acls.#" '
		who("signed in as", F["e"], "g", F["n"]); who("rights of the key", F["r"] == "" ? "none told" : F["r"])'
	cl_who "MFA and key age" "not told" d "vultr-cli does not say: see Account, API in the console"
}
