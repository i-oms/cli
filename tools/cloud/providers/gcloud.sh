# Google Cloud, through `gcloud`. Sourced by ../run.sh, which explains the hooks.

gcloud_meta() {
	PV_T="Google Cloud" PV_B=gcloud PV_URL="https://cloud.google.com/sdk/docs/install"
	PV_ENV="CLOUDSDK_ACTIVE_CONFIG_NAME CLOUDSDK_CORE_PROJECT CLOUDSDK_CORE_ACCOUNT CLOUDSDK_AUTH_ACCESS_TOKEN_FILE CLOUDSDK_AUTH_ACCESS_TOKEN CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT"
	PV_BILL="A stopped instance costs nothing itself; its disks and reserved addresses are still billed."
	PV_RST="Google calls it reset: the power is cut and comes back. Nothing is shut down or written to disk first."
}
gcloud_args() { # PX = "project account"
	export CLOUDSDK_CORE_SHOULD_PROMPT_TO_ENABLE_API=false # it must never offer to switch an API on
	CZ=(--configuration="$PF" --project="${PX%% *}" --account="${PX#* }" --format=json --quiet)
}

gcloud_local() { # the named configurations
	local d=${CLOUDSDK_CONFIG:-} f n cur="" l p a
	cl_cfg
	[[ -n $d ]] || d=$CFGD/gcloud
	rw_rd "$d/active_config"
	cur=${CLOUDSDK_ACTIVE_CONFIG_NAME:-$V}
	for f in "$d"/configurations/config_*; do
		[[ -f $f ]] || continue
		n=${f##*/config_} p="" a=""
		while IFS= read -r l; do
			case $l in "core$U"project"$U"*) p=${l##*"$U"} ;; "core$U"account"$U"*) a=${l##*"$U"} ;; esac
		done <<<"$(cl_ini "$f" "project account" "")"
		if [[ -z $a ]]; then
			cl_tgt "$n" "" "none found" "gcloud auth login signs in" "$([[ $n == "$cur" ]] && echo 1 || echo 0)" "$p" y "no login"
		elif [[ ! $p =~ ^[a-z0-9][a-z0-9:.-]*$ || $a == *[[:space:]]* || $a == -* ]]; then
			cl_tgt "$n" "" account "the configuration names no project" "$([[ $n == "$cur" ]] && echo 1 || echo 0)" "" y "no project"
		else cl_tgt "$n" "" account "" "$([[ $n == "$cur" ]] && echo 1 || echo 0)" "$p $a"; fi
	done
}

gcloud_imap() { # name item
	cl_map "$1" 1 instances inst "$2" "id=id name=name state=status type=machineType zone=zone at=creationTimestamp priv=networkInterfaces.#.networkIP pub=networkInterfaces.#.accessConfigs.#.natIP v6=networkInterfaces.#.ipv6AccessConfigs.#.externalIpv6 tags=labels.* net=networkInterfaces.#.network nt=tags.items.# disk=disks.#.type spot=scheduling.provisioningModel" '
		F["type"] = base(F["type"]); F["zone"] = base(F["zone"]); F["rg"] = F["zone"]; sub(/-[a-z]$/, "", F["rg"])
		F["pub"] = F["pub"] " " F["v6"]; k_ = split(F["net"], a_, " "); q_ = split(F["nt"], b_, " ")
		for (z_ = 1; z_ <= k_; z_++) { F["fws"] = F["fws"] " " base(a_[z_]) "/"; for (w_ = 1; w_ <= q_; w_++) F["fws"] = F["fws"] " " base(a_[z_]) "/" b_[w_] }
		sub(/^ /, "", F["fws"]); if (has(F["disk"], "SCRATCH")) { F["more"] = "scratch"; F["note"] = "has a local SSD" }
		if (F["spot"] == "SPOT") F["note"] = add(F["note"], "spot")'
}
gcloud_inst() {
	cl_cap inst compute instances list
	wait
	gcloud_imap inst "#"
}
gcloud_one() {
	cl_cap one compute instances describe "$IN_NAME" --zone="$IN_ZONE"
	wait
	gcloud_imap one ""
}
gcloud_warn() {
	local a o
	[[ ${X[11]} != scratch ]] || STOP_NO="not stopped: it has a local SSD, and gcloud wants to be told what happens to its data (--discard-local-ssd)"
	for a in ${X[5]}; do
		o=$(ut_tmo 60 cl compute addresses list --filter="address=$a" </dev/null 2>/dev/null)
		o=${o//[[:space:]]/}
		case $o in
		"[]") WARN+=("Its public address $a is not reserved: it is given back, and a start brings another one.") ;;
		"[{"*) ;;
		*) WARN+=("Whether its public address $a is reserved could not be read; if not, it changes.") ;;
		esac
	done
}
gcloud_power() {
	case $1 in
	reboot) CP=(compute instances reset "$IN_NAME" --zone="$IN_ZONE") ;;
	*) CP=(compute instances "$1" "$IN_NAME" --zone="$IN_ZONE" --async) ;;
	esac
}

gcloud_net() {
	local k
	cl_cap net compute firewall-rules list
	wait
	for k in allow:allowed deny:denied; do
		cl_map net 2 "firewall rules" rule "#.${k#*:}.#" "id=^1:name name=^1:name dir=^1:direction off=^1:disabled net=^1:network src=^1:sourceRanges.# st=^1:sourceTags.# ss=^1:sourceServiceAccounts.# tt=^1:targetTags.# ts=^1:targetServiceAccounts.# pr=^1:priority proto=IPProtocol ports=ports.#" '
			if (F["dir"] == "EGRESS") skip = 1
			F["act"] = F["off"] == "true" ? "switched off:" : "'"${k%%:*}"'"; F["src"] = F["src"] " " F["st"] " " F["ss"]; F["rg"] = "global"
			n_ = base(F["net"]); F["used"] = F["ts"] != "" ? F["ts"] : F["tt"] != "" ? "tags " F["tt"] : "all of " n_
			if (F["ts"] == "") { if (F["tt"] == "") F["on"] = n_ "/"; else { k_ = split(F["tt"], a_, " "); for (z_ = 1; z_ <= k_; z_++) F["on"] = F["on"] " " n_ "/" a_[z_] } }
			F["note"] = "network " n_ ", priority " F["pr"]' || return
	done
}

gcloud_stor() {
	local b a r p v e m n=0 max pub lb
	ck_num CLOUD_BUCKETS 25
	max=$CK_N
	cl_cap buckets storage buckets list
	cl_cap vol compute disks list
	cl_cap snap compute snapshots list
	wait
	cl_map vol 3 disks vol "#" "id=id name=name size=sizeGb state=status zone=zone region=region type=type to=users.# at=creationTimestamp" '
		F["type"] = base(F["type"]); F["zone"] = F["zone"] != "" ? base(F["zone"]) : base(F["region"]); k_ = split(F["to"], a_, " "); F["to"] = ""
		for (z_ = 1; z_ <= k_; z_++) F["to"] = F["to"] (z_ > 1 ? " " : "") base(a_[z_]); F["enc"] = "yes"'
	cl_map snap 3 snapshots snap "#" "id=id name=name size=diskSizeGb state=status of=sourceDisk at=creationTimestamp rg=storageLocations.#" 'F["of"] = base(F["of"])'
	cl_map buckets 3 buckets raw "#" "n=name at=creation_time r=location p=public_access_prevention v=versioning_enabled k=default_kms_key" '
		print "Q|bucket|" clean(F["n"]) "|" age(F["at"]) "|" clean(F["r"]) "|" clean(F["p"]) "|" (F["v"] == "true" ? "on" : "off") "|" (F["k"] != "" ? "own key" : "by Google"); skip = 1'
	lb=$(cl_raw bucket)
	while IFS='|' read -r b a r p v e; do
		[[ -n $b && $p != enforced ]] && ((n < max)) && id_ok "$b" || continue
		n=$((n + 1))
		cl_cap "b.$b" storage buckets get-iam-policy "gs://$b"
	done <<<"$lb"
	wait
	while IFS='|' read -r b a r p v e; do
		[[ -n $b ]] || continue
		pub="?" m=""
		if [[ $p == enforced ]]; then pub=no; elif [[ ! -e $D/b.$b.rc ]]; then pub=- m="only the first $max are looked at (CLOUD_BUCKETS)"; elif cl_out "b.$b"; then
			pub=no
			[[ $CO == *allUsers* || $CO == *allAuthenticatedUsers* ]] && pub=yes
		else m=$ES; fi
		cl_bucket "$b" "$a" "$r" "$pub" "versioning $v" "$e" "" "$m"
	done <<<"$lb"
}

gcloud_cost() { cl_na 4 "month to date" "gcloud has no command for what you spent: see Billing in the console, or a billing export to BigQuery."; }

gcloud_ident() {
	local m n=0
	cl_who "signed in as" "${PX#* }" g ""
	cl_cap proj projects describe "${PX%% *}"
	cl_cap sa iam service-accounts list
	wait
	cl_map proj 5 "the project" who "" "n=name p=projectId s=lifecycleState" 'who("project", F["p"], F["s"] == "ACTIVE" ? "g" : "y", F["n"] (F["s"] == "ACTIVE" ? "" : ", " F["s"]))'
	cl_who MFA "not told" d "gcloud does not say whether the account has a second factor"
	cl_map sa 5 "service accounts" raw "#" "e=email d=disabled" 'raw("sa", F["e"], F["d"]); skip = 1' || return
	for m in $(cl_raw sa | sed 's/|.*//'); do
		id_ok "${m/@/.}" || continue
		((n++ < 25)) || {
			cl_err 5 "keys of service accounts" "partly read" "only the keys of the first 25 service accounts were read"
			break
		}
		cl_cap "k.$m" iam service-accounts keys list --iam-account="$m" --managed-by=user
	done
	wait
	for m in "$D"/k.*.rc; do
		[[ -e $m ]] || continue
		m=${m##*/k.} m=${m%.rc}
		cl_map "k.$m" 5 "keys of $m" key "#" "id=name at=validAfterTime" 'i_ = base(F["id"]); key("'"${m%%@*}"' …" substr(i_, length(i_) - 5), F["at"], "")'
	done
}
