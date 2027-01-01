# Scaleway, through `scw`. Sourced by ../run.sh, which explains the hooks.

scaleway_meta() {
	PV_T=Scaleway PV_B=scw PV_URL="https://www.scaleway.com/en/docs/scaleway-cli/quickstart/"
	PV_ENV="SCW_ACCESS_KEY SCW_SECRET_KEY SCW_PROFILE SCW_DEFAULT_ORGANIZATION_ID SCW_DEFAULT_PROJECT_ID SCW_DEFAULT_REGION SCW_DEFAULT_ZONE"
	PV_BILL="A stop powers it off and gives the machine back: it is no longer billed, its volumes and addresses are. Local volumes are copied away first, so this takes longer the fuller they are, and a start needs a free machine."
}
scaleway_args() {
	export SCW_DISABLE_CHECK_VERSION=true
	CA=(-o json)
	[[ $PF == "$ENVP" ]] || CA=(-p "$PF" "${CA[@]}")
	[[ -z $PX ]] || export SCW_DEFAULT_PROJECT_ID=${PX%% *}
}

scaleway_local() {
	local f n p cur=""
	if [[ -n ${SCW_ACCESS_KEY:-} ]]; then cl_tgt "$ENVP" "" "API key" "from SCW_ACCESS_KEY" 1 "${SCW_DEFAULT_PROJECT_ID:-}"; cur=" "; fi
	f=${SCW_CONFIG_PATH:-${XDG_CONFIG_HOME:-$HOME/.config}/scw/config.yaml}
	[[ -r $f ]] || return 0
	[[ -n $cur ]] || cur=${SCW_PROFILE:-}
	LC_ALL=C awk -v U="$U" -v cur="$cur" '
		function val(s) { sub(/^[^:]*:[ \t]*/, "", s); sub(/[ \t]+#.*$/, "", s); gsub(/["\047]/, "", s); return s }
		function at(n) { if (!(n in h)) { h[n] = 1; o[++c] = n } }
		{ sub(/\r$/, ""); gsub(/[\001-\010\013-\037\177]/, "?") }
		/^[ \t]*(#|$)/ { next }
		/^[^ \t]/ { in_ = 0; p = "default" }
		/^profiles:/ { in_ = 1; ind = 0; next }
		/^active_profile:/ { if (cur == "") cur = val($0); next }
		in_ { match($0, /^[ \t]*/); if (!ind) ind = RLENGTH; if (RLENGTH == ind) { p = $0; sub(/^[ \t]*/, "", p); sub(/:.*$/, "", p); gsub(/["\047]/, "", p); next } }
		/^[ \t]*access_key:/ { if (val($0) != "") { at(p); k[p] = 1 } }
		/^[ \t]*default_project_id:/ { j[p] = val($0) }
		END { if (cur == "") cur = "default"; for (i = 1; i <= c; i++) print o[i] U j[o[i]] U (o[i] == cur ? 1 : 0) }' "$f" | while IFS=$U read -r n p cur; do
		[[ $p =~ ^[0-9a-f-]{36}$ ]] || p=""
		cl_tgt "$n" "" "API key" "" "$cur" "$p"
	done
}

scaleway_imap() { # name item
	cl_map "$1" 1 instances inst "$2" "id=id name=name state=state type=commercial_type zone=zone at=creation_date ip=public_ips.#.address dy=public_ips.#.dynamic i6=ipv6.address priv=private_ip tags=tags.# fws=security_group.id prot=protected" '
		F["pub"] = F["ip"] " " F["i6"]; F["rg"] = F["zone"]; sub(/-[0-9]$/, "", F["rg"]); k_ = split(F["ip"], a_, " "); split(F["dy"], b_, " ")
		for (z_ = 1; z_ <= k_; z_++) if (b_[z_] == "true") F["eph"] = F["eph"] (F["eph"] == "" ? "" : " ") a_[z_]
		if (F["state"] == "stopped in place") { F["run"] = "half"; F["note"] = "standby: the machine is kept, and may still be billed" }
		if (F["state"] == "locked") F["note"] = "locked by Scaleway"; if (F["prot"] == "true") F["note"] = add(F["note"], "protected")'
}
scaleway_inst() {
	cl_cap inst instance server list zone=all
	wait
	scaleway_imap inst "#"
}
scaleway_one() {
	cl_cap one instance server get "$IN_ID" zone="$IN_ZONE"
	wait
	scaleway_imap one ""
}
scaleway_power() { CP=(instance server "$1" "$IN_ID" zone="$IN_ZONE"); }

scaleway_zones() { # -> ZONES: security groups and local volumes are listed zone by zone ; the program's help names them
	ZONES=$(ut_tmo 20 cl instance security-group list --help </dev/null 2>&1 | grep -oE '[a-z]{2}-[a-z]{3}-[0-9]' | sort -u | tr '\n' ' ')
	[[ -n $ZONES ]] || ZONES="fr-par-1 fr-par-2 nl-ams-1 pl-waw-1"
}
scaleway_net() {
	local z g id n m=0 lg
	scaleway_zones
	for z in $ZONES; do cl_cap "z.$z" instance security-group list zone="$z"; done
	wait
	for z in $ZONES; do
		cl_map "z.$z" 2 "security groups in $z" raw "#" "id=id n=name" 'raw("group", F["id"], F["n"], "'"$z"'"); skip = 1'
	done
	lg=$(cl_raw group)
	while IFS='|' read -r id n z; do
		id_ok "$id" && ((m++ < 100)) && cl_cap "g.$id" instance security-group get "$id" zone="$z"
	done <<<"$lg"
	wait
	while IFS='|' read -r id n z; do
		[[ -e $D/g.$id.rc ]] || { [[ -z $id ]] || cl_err 2 "the rules of ${n:-$id}" "not read" "only the first 100 groups are read"; continue; }
		cl_map "g.$id" 2 "the rules of $n" rule "rules.#" "id=^0:id name=^0:name rg=^0:zone dir=direction act=action proto=protocol src=source_ip_range from=destination_ports.start to=destination_ports.end pr=position" '
			if (F["dir"] != "inbound") skip = 1; if (F["proto"] == "unknown_protocol") F["proto"] = ""; F["on"] = F["id"]
			if (F["from"] == "0" && F["to"] == "0") F["from"] = F["to"] = ""; F["note"] = "position " F["pr"]' &&
			cl_map "g.$id" 2 "the rules of $n" rule "" "id=id name=name rg=zone act=inbound_default_action" '
				if (F["act"] != "accept") skip = 1; F["src"] = "0.0.0.0/0"; F["on"] = F["id"]; F["note"] = "what no rule names is let in"'
	done <<<"$lg"
}

scaleway_stor() {
	local r z
	scaleway_zones
	for r in $(printf '%s\n' $ZONES | sed 's/-[0-9]$//' | sort -u); do cl_cap "b.$r" object bucket list region="$r"; done
	for z in $ZONES; do cl_cap "l.$z" instance volume list zone="$z"; done
	cl_cap vol block volume list zone=all
	cl_cap snap block snapshot list zone=all
	wait
	for r in "$D"/b.*.rc; do
		r=${r##*/b.} r=${r%.rc}
		cl_map "b.$r" 3 "buckets in $r" raw "#" "n=Name at=CreationDate" 'print "Q|bucket|" clean(F["n"]) "|" age(F["at"]) "|'"$r"'"; skip = 1'
	done
	while IFS='|' read -r r z PV_BR; do
		[[ -n $r ]] && cl_bucket "$r" "$z" "$PV_BR" - "" "" "" "scw object bucket get shows who may read it"
	done <<<"$(cl_raw bucket)"
	cl_map vol 3 "block volumes" vol "#" "id=id name=name b=size state=status zone=zone type=type to=references.#.product_resource_id at=created_at" 'F["size"] = num(F["b"]) / 1e9'
	for z in $ZONES; do cl_map "l.$z" 3 "local volumes in $z" vol "#" "id=id name=name b=size zone=zone type=volume_type to=server_id at=created_at" 'F["size"] = num(F["b"]) / 1e9'; done
	cl_map snap 3 snapshots snap "#" "id=id name=name b=size state=status rg=zone of=parent_volume.name at=created_at" 'F["size"] = num(F["b"]) / 1e9'
}

scaleway_cost() {
	cl_cap cost billing consumption list
	wait
	cl_map cost 4 "this month" cost "#" "u=value.units n=value.nanos c=value.currency_code k=category_name" '
		v_ = num(F["u"]) + num(F["n"]) / 1e9; t_ += v_; cu_ = F["c"]; if (!(F["k"] in s_)) { s_[F["k"]] = ++sc_; sn_[sc_] = F["k"] } sv_[s_[F["k"]]] += v_; t_note = "before tax, of this project"' "$AWK_COST"
}

scaleway_ident() {
	local k=${SCW_ACCESS_KEY:-} u
	[[ $PF == "$ENVP" ]] || k=$(ut_tmo 20 cl config get access-key </dev/null 2>/dev/null)
	k=${k//[[:space:]\"]/}
	id_ok "$k" || {
		cl_err 5 "who am I" "not read" "the profile names no access key"
		return
	}
	cl_cap key iam api-key get "$k"
	wait
	cl_map key 5 "the API key" key "APIKey" "k=access_key at=created_at e=expires_at u=user_id a=application_id d=description" '
		raw("user", F["u"]); if (F["a"] != "") who("signed in as", "application", "g", F["a"])
		key("key …" substr(F["k"], length(F["k"]) - 3), F["at"], add(F["d"], F["e"] == "" ? "never ends" : "ends " substr(F["e"], 1, 10)))' || return
	u=$(cl_raw user) u=${u%%|*}
	id_ok "$u" || return 0
	cl_cap me iam user get "$u"
	wait
	cl_map me 5 "the user" who "" "e=email m=mfa t=type" '
		who("signed in as", F["e"], "g", F["t"]); who("MFA", F["m"] == "true" ? "on" : "off", F["m"] == "true" ? "g" : "y", F["m"] == "true" ? "" : "no second factor for the sign-in")'
}
