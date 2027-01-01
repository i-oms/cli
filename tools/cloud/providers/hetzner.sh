# Hetzner Cloud, through `hcloud`. Sourced by ../run.sh, which explains the hooks.

hetzner_meta() {
	PV_T=Hetzner PV_B=hcloud PV_OFF=shutdown PV_URL="https://github.com/hetznercloud/cli"
	PV_ENV="HCLOUD_TOKEN HCLOUD_CONTEXT"
	PV_BILL="A server that is off is still billed in full; only deleting it ends that. Its addresses stay. The system inside has to react to the shutdown."
}
hetzner_args() {
	CA=(--http-timeout 40s)
	[[ $PF == "$ENVP" ]] || CA=(--context "$PF" "${CA[@]}")
}

hetzner_local() {
	local f n cur
	[[ -n ${HCLOUD_TOKEN:-} ]] && cl_tgt "$ENVP" "" "API token" "from HCLOUD_TOKEN" 1
	cl_cfg
	f=${HCLOUD_CONFIG:-$CFGD/hcloud/cli.toml}
	[[ -r $f ]] || return 0
	LC_ALL=C awk -v e="${HCLOUD_CONTEXT:-}" '
		function val(s) { sub(/^[^=]*=[ \t]*/, "", s); if (s ~ /^"/) { s = substr(s, 2); sub(/".*$/, "", s) } else if (s ~ /^\047/) { s = substr(s, 2); sub(/\047.*$/, "", s) } return s }
		{ sub(/\r$/, ""); gsub(/[\001-\010\013-\037\177]/, "?") }
		/^[ \t]*\[\[contexts\]\]/ { in_ = 1; next } /^[ \t]*\[/ { if ($0 !~ /contexts\./) in_ = 0; next }
		/^[ \t]*active_context[ \t]*=/ { cur = val($0) }
		in_ && /^[ \t]*name[ \t]*=/ { o[++c] = val($0) }
		END { if (e != "") cur = e; for (i = 1; i <= c; i++) print (o[i] == cur ? 1 : 0), o[i] }' "$f" | while read -r cur n; do
		[[ -n ${HCLOUD_TOKEN:-} ]] && cur=0
		cl_tgt "$n" "" "API token" "" "$cur"
	done
}

hetzner_imap() { # name item
	cl_map "$1" 1 servers inst "$2" "id=id name=name state=status type=server_type.name zone=location.name z2=datacenter.location.name at=created pub=public_net.ipv4.ip p6=public_net.ipv6.ip priv=private_net.#.ip tags=labels.* fws=public_net.firewalls.#.id lock=locked" '
		if (F["zone"] == "") F["zone"] = F["z2"]; F["rg"] = F["zone"]; F["pub"] = F["pub"] " " F["p6"]; if (F["lock"] == "true") F["note"] = "an action runs on it"'
}
hetzner_inst() {
	cl_cap inst server list -o json
	wait
	hetzner_imap inst "#"
}
hetzner_one() {
	cl_cap one server describe "$IN_ID" -o json
	wait
	hetzner_imap one ""
}
hetzner_power() {
	case $1 in
	start) CP=(server poweron "$IN_ID") ;;
	stop) CP=(server shutdown "$IN_ID") ;;
	*) CP=(server reboot "$IN_ID") ;;
	esac
}

hetzner_net() {
	cl_cap net firewall list -o json
	wait
	cl_map net 2 firewalls rule "#.rules.#" "id=^1:id name=^1:name on=^1:id srv=^1:applied_to.#.server.id lab=^1:applied_to.#.label_selector.selector dir=direction proto=protocol ports=port src=source_ips.# note=description" '
		if (F["dir"] != "in") skip = 1
		F["rg"] = "all"; F["used"] = F["srv"] (F["lab"] == "" ? "" : " label " F["lab"]); if (F["used"] == "") F["note"] = add(F["note"], "on no server")'
}

hetzner_stor() {
	cl_cap vol volume list -o json
	cl_cap snap image list --type snapshot -o json
	wait
	cl_na 3 buckets "hcloud does not know Object Storage: an S3 program lists its buckets."
	cl_map vol 3 volumes vol "#" "id=id name=name size=size zone=location.name type=format to=server t2=server.id at=created" 'F["to"] = F["to"] F["t2"]; if (F["to"] == "0") F["to"] = ""'
	cl_map snap 3 snapshots snap "#" "id=id name=description size=image_size state=status of=created_from.name at=created" 'F["rg"] = "all"'
}

hetzner_cost() { cl_na 4 "month to date" "Hetzner has no command for the cost: see the invoices in the console."; }
hetzner_ident() {
	cl_who "signed in with" "$PF" g "an API token of one project"
	cl_na 5 "owner, age and MFA" "Hetzner does not tell whose token it is or how old: see Security in the project." "not told"
}
