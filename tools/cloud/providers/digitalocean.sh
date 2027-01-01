# DigitalOcean, through `doctl`. Sourced by ../run.sh, which explains the hooks.

digitalocean_meta() {
	PV_T=DigitalOcean PV_B=doctl PV_OFF=shutdown PV_URL="https://docs.digitalocean.com/reference/doctl/how-to/install/"
	PV_ENV="DIGITALOCEAN_ACCESS_TOKEN DIGITALOCEAN_TOKEN DIGITALOCEAN_CONTEXT"
	PV_BILL="A Droplet that is off is still billed in full; only destroying it ends that. Its address stays."
}
digitalocean_args() {
	CA=(-o json --http-retry-max 1 --interactive=false)
	[[ $PF == "$ENVP" ]] || CA=(--context "$PF" "${CA[@]}")
}

digitalocean_local() {
	local f n cur
	if [[ -n ${DIGITALOCEAN_ACCESS_TOKEN:-} ]]; then cl_tgt "$ENVP" "" "API token" "from DIGITALOCEAN_ACCESS_TOKEN" 1; fi
	cl_cfg
	f=${XDG_CONFIG_HOME:-$CFGD}/doctl/config.yaml
	[[ -r $f ]] || f="$HOME/Library/Application Support/doctl/config.yaml"
	[[ -r $f ]] || return 0
	LC_ALL=C awk '
		{ sub(/\r$/, ""); gsub(/[\001-\037\177]/, " ") }
		/^[^ #]/ { in_ = 0 }
		/^auth-contexts:/ { in_ = 1; next }
		in_ && /^ +[^ ].*:/ { n = $0; v = n; sub(/^ +/, "", n); sub(/: .*$|:$/, "", n); gsub(/^["\047]|["\047]$/, "", n); sub(/^[^:]*: */, "", v); if (v != "" && v != "\"\"") o[++c] = n; next }
		/^access-token: *[^ ]/ { v = $2; gsub(/["\047]/, "", v); if (v != "") d = 1 }
		/^context:/ { cur = $2; gsub(/["\047]/, "", cur) }
		END { if (cur == "") cur = "default"; if (d) print cur == "default" ? 1 : 0, "default"; for (i = 1; i <= c; i++) if (o[i] != "default") print o[i] == cur ? 1 : 0, o[i] }' "$f" | while read -r cur n; do
		[[ -n ${DIGITALOCEAN_ACCESS_TOKEN:-} ]] && cur=0
		cl_tgt "$n" "" "API token" "" "$cur"
	done
}

digitalocean_imap() {
	cl_map "$1" 1 droplets inst "#" "id=id name=name state=status type=size_slug zone=region.slug at=created_at ip=networks.v4.#.ip_address ty=networks.v4.#.type i6=networks.v6.#.ip_address tags=tags.# lock=locked" '
		k_ = split(F["ip"], a_, " "); split(F["ty"], b_, " "); for (z_ = 1; z_ <= k_; z_++) if (b_[z_] == "public") F["pub"] = F["pub"] " " a_[z_]; else F["priv"] = F["priv"] " " a_[z_]
		F["pub"] = F["pub"] " " F["i6"]; F["rg"] = F["zone"]; F["fws"] = "#" F["id"]; k_ = split(F["tags"], a_, " "); for (z_ = 1; z_ <= k_; z_++) F["fws"] = F["fws"] " tag:" a_[z_]
		if (F["lock"] == "true") F["note"] = "an action runs on it"'
}
digitalocean_inst() {
	cl_cap inst compute droplet list
	wait
	digitalocean_imap inst
}
digitalocean_one() {
	cl_cap one compute droplet get "$IN_ID"
	wait
	digitalocean_imap one
}
digitalocean_power() {
	case $1 in
	start) CP=(compute droplet-action power-on "$IN_ID") ;;
	stop) CP=(compute droplet-action shutdown "$IN_ID") ;;
	*) CP=(compute droplet-action reboot "$IN_ID") ;;
	esac
}

digitalocean_net() {
	cl_cap net compute firewall list
	wait
	cl_map net 2 firewalls rule "#.inbound_rules.#" "id=^1:id name=^1:name ids=^1:droplet_ids.# tags=^1:tags.# st=^1:status proto=protocol ports=ports src=sources.addresses.# s2=sources.tags.# s3=sources.droplet_ids.# s4=sources.load_balancer_uids.#" '
		F["src"] = F["src"] " " F["s2"] " " F["s3"] " " F["s4"]; gsub(/ +/, " ", F["src"]); sub(/^ /, "", F["src"]); F["rg"] = "all"
		k_ = split(F["ids"], a_, " "); for (z_ = 1; z_ <= k_; z_++) F["on"] = F["on"] " #" a_[z_]
		q_ = split(F["tags"], a_, " "); for (z_ = 1; z_ <= q_; z_++) F["on"] = F["on"] " tag:" a_[z_]
		sub(/^ /, "", F["on"]); F["used"] = F["on"]; if (k_ + q_ == 0) F["note"] = "on no Droplet"'
}

digitalocean_stor() {
	cl_cap vol compute volume list
	cl_cap snap compute snapshot list
	wait
	cl_na 3 "Spaces buckets" "doctl manages the keys of Spaces, not its buckets: an S3 program lists them."
	cl_map vol 3 volumes vol "#" "id=id name=name size=size_gigabytes zone=region.slug type=filesystem_type to=droplet_ids.# at=created_at"
	cl_map snap 3 snapshots snap "#" "id=id name=name size=size_gigabytes rg=regions.# of=resource_id ty=resource_type at=created_at" 'F["of"] = F["ty"] " " F["of"]'
}

digitalocean_cost() {
	cl_cap cost balance get
	wait
	cl_map cost 4 balance cost "" "u=month_to_date_usage b=account_balance m=month_to_date_balance g=generated_at" '
		cost("month to date", "total", F["u"], "USD", "as of " F["g"]); cost("account balance", "service", F["b"], "USD", "what is open from before"); cost("balance with this month", "service", F["m"], "USD")'
}

digitalocean_ident() {
	cl_cap me account get
	wait
	cl_map me 5 "who am I" who "" "e=email s=status t=team.name v=email_verified l=droplet_limit msg=status_message" '
		who("signed in as", F["e"], "g", F["v"] == "true" ? "" : "the address is not verified"); who("team", F["t"]); who("account", F["s"], F["s"] == "active" ? "g" : "r", F["msg"]); who("Droplet limit", F["l"])'
	cl_who "MFA and token age" "not told" d "doctl does not say: see Settings and API in the control panel"
}
