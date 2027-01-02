# Linode (Akamai Cloud), through `linode-cli`. Sourced by ../run.sh, which explains the hooks.

linode_meta() {
	PV_T=Linode PV_B=linode-cli PV_OFF=shutdown PV_URL="https://techdocs.akamai.com/cloud-computing/docs/install-and-configure-the-cli"
	PV_ENV="LINODE_CLI_TOKEN"
	PV_BILL="A Linode that is off is still billed in full; only deleting it ends that. Its addresses stay."
}
linode_args() {
	CA=(--json --all-rows --no-retry --suppress-warnings)
	[[ $PF == "$ENVP" ]] || CA=(--as-user "$PF" "${CA[@]}")
}

linode_local() { # the users in its file
	local f s k v cur="" on
	cl_cfg
	[[ -n ${LINODE_CLI_TOKEN:-} ]] && cl_tgt "$ENVP" "" "API token" "from LINODE_CLI_TOKEN" 1
	f=${LINODE_CLI_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/linode-cli}
	[[ -r $f ]] || f=$HOME/.linode-cli
	while IFS=$U read -r s k v; do
		case $k in
		default-user) cur=$v ;;
		token)
			on=0
			[[ $s == "$cur" && -z ${LINODE_CLI_TOKEN:-} ]] && on=1
			cl_tgt "$s" "" "API token" "" "$on"
			;;
		esac
	done <<<"$(cl_ini "$f" default-user token)"
}

linode_imap() {
	cl_map "$1" 1 Linodes inst "#" "id=id name=label state=status type=type zone=region at=created ip=ipv4.# p6=ipv6 tags=tags.#" '
		k_ = split(F["ip"], a_, " "); for (z_ = 1; z_ <= k_; z_++) if (inner(a_[z_])) F["priv"] = F["priv"] " " a_[z_]; else F["pub"] = F["pub"] " " a_[z_]
		sub(/\/.*$/, "", F["p6"]); F["pub"] = F["pub"] " " F["p6"]; F["rg"] = F["zone"]; F["fws"] = "#" F["id"]'
}
linode_inst() {
	cl_cap inst linodes list
	wait
	linode_imap inst
}
linode_one() {
	cl_cap one linodes view "$IN_ID"
	wait
	linode_imap one
}
linode_power() {
	local v=$1
	case $v in start) v=boot ;; stop) v=shutdown ;; esac
	CP=(linodes "$v" "$IN_ID")
}

linode_net() {
	local u='id=^1:id name=^1:label st=^1:status typ=^1:entities.#.type ids=^1:entities.#.id ent=^1:entities.#.label' p='
		F["rg"] = "all"; F["used"] = F["ent"]; if (F["st"] != "enabled") { F["act"] = "switched off:"; F["note"] = add(F["note"], "the firewall is " F["st"]) }
		k_ = split(F["typ"], a_, " "); split(F["ids"], b_, " "); for (z_ = 1; z_ <= k_; z_++) if (a_[z_] == "linode") F["on"] = F["on"] " #" b_[z_]
		if (!k_) F["note"] = add(F["note"], "on no Linode")'
	cl_cap net firewalls list
	wait
	cl_map net 2 firewalls rule "#.rules.inbound.#" "$u act=action proto=protocol ports=ports src=addresses.ipv4.# s6=addresses.ipv6.# note=label" 'F["src"] = F["src"] " " F["s6"]; sub(/^ /, "", F["src"]); '"$p" || return
	cl_map net 2 firewalls rule "#" "${u//^1:/} pol=rules.inbound_policy" 'if (F["pol"] != "ACCEPT") skip = 1; F["src"] = "0.0.0.0/0 ::/0"; F["note"] = "what no rule names is let in"; '"$p"
}

linode_stor() {
	local i l on n=0 off=0 more=0 lb
	cl_cap vol volumes list
	cl_cap lin linodes list
	cl_cap snap images list --is_public false
	wait
	cl_na 3 buckets "linode-cli lists buckets only through its obj plugin, which needs more Python packages: see Cloud Manager."
	cl_map vol 3 volumes vol "#" "id=id name=label size=size zone=region type=hardware_type to=linode_label t2=linode_id at=created enc=encryption" 'if (F["to"] == "") F["to"] = F["t2"]'
	cl_map snap 3 images snap "#" "id=id name=label mb=size state=status at=created rg=regions.#.region" 'F["size"] = sprintf("%.1f", num(F["mb"]) / 1024); F["of"] = "image"'
	# The backups of a Linode, the weekly ones and the one made by hand: one call for each.
	cl_map lin 3 "backups of Linodes" raw "#" "id=id n=label on=backups.enabled" 'raw("lin", F["id"], F["n"], F["on"]); skip = 1'
	lb=$(cl_raw lin)
	while IFS='|' read -r i l on; do
		[[ $i =~ ^[0-9]+$ ]] || continue
		if [[ $on != true ]]; then off=$((off + 1)); elif ((n++ < 25)); then cl_cap "bk.$i" linodes backups-list "$i"; else more=$((more + 1)); fi
	done <<<"$lb"
	wait
	while IFS='|' read -r i l on; do
		[[ $i =~ ^[0-9]+$ && -e $D/bk.$i.rc ]] || continue
		MAPV=$l
		cl_map "bk.$i" 3 "backups of $l" snap "#" "id=id name=label typ=type state=status at=created rg=region mb=disks.#.size" '
			if (F["name"] == "") F["name"] = m " " F["typ"]; k_ = split(F["mb"], a_, " "); v_ = 0; for (z_ = 1; z_ <= k_; z_++) v_ += num(a_[z_])
			F["size"] = sprintf("%.1f", v_ / 1024); F["of"] = "Linode " m; F["note"] = F["typ"] == "auto" ? "made by the backup service" : "made by hand"'
	done <<<"$lb"
	MAPV=""
	((more == 0)) || cl_na 3 "backups of $more more Linodes" "only the first 25 are asked: linode-cli linodes backups-list ID shows the others." "not looked at"
	((off == 0)) || cl_na 3 "backups of $off Linode$( ((off == 1)) || echo s)" "nobody can go back to an earlier state of them." "switched off"
}

linode_cost() {
	cl_cap cost account view
	wait
	cl_map cost 4 "the account" cost "#" "u=balance_uninvoiced b=balance" '
		cost("month to date", "total", F["u"], "USD", "what is not on an invoice yet"); cost("open balance", "service", F["b"], "USD", "from earlier invoices")'
}

linode_ident() {
	cl_cap me profile view
	cl_cap keys profile tokens-list
	wait
	cl_map me 5 "who am I" who "#" "u=username e=email m=two_factor_auth r=restricted" '
		who("signed in as", F["u"], "g", F["e"]); who("MFA", F["m"] == "true" ? "on" : "off", F["m"] == "true" ? "g" : "y", F["m"] == "true" ? "" : "no second factor for the sign-in")
		who("rights", F["r"] == "true" ? "restricted" : "everything", F["r"] == "true" ? "d" : "y", F["r"] == "true" ? "" : "the user is not restricted")'
	cl_map keys 5 "API tokens" key "#" "n=label at=created e=expiry" 'key("token " F["n"], F["at"], F["e"] == "" ? "never ends" : "ends " substr(F["e"], 1, 10))'
}
