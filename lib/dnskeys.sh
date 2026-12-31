#!/usr/bin/env bash
# ============================================================================
#  lib/dnskeys.sh — the DNS providers and the API keys saved for them
#
#  Shared by ssl (certificates over DNS) and dns (zones and records). The keys
#  are the ones acme.sh keeps in its account.conf; the ssl tool saves and forgets
#  them, nothing else writes them. A data library: it draws nothing, needs no
#  other library, and sourcing it only fills the table and defines functions.
#
#    ACCT              the file with the keys ($ACME_HOME/account.conf)
#    PV_*              the table below, one index per provider
#    pv_of_api DNSAPI  acme.sh's name (dns_gd) -> PVI, the index ; 1 = unknown
#    pv_of_id ID       id or number (1-based) -> PVI ; 1 = unknown
#    acct_get VAR      -> AGV, a saved value ; 1 = unset or empty. Never print it,
#                      log it or put it in the arguments of a program.
#
#  Bash 3.2-safe.
# ============================================================================

if [[ -n ${_DNSKEYS_LIB_LOADED:-} ]]; then return 0; fi
_DNSKEYS_LIB_LOADED=1

ACCT=${ACME_HOME:-${LE_WORKING_DIR:-${HOME:-}/.acme.sh}}
ACCT=${ACCT%/}/account.conf

# One provider per line:
#   id | name | acme.sh dnsapi | acme.sh variables | certbot plugin | certbot ini | test | how to get a key
# Variables: a leading + = not secret (typed visibly), a trailing ? = optional.
# certbot ini: "ini_key=VARIABLE …" (the same values, certbot's names); "-" =
# no credentials file (route53 reads the AWS credentials of root). certbot
# plugin "-" = this tool knows no certbot plugin for it (acme.sh only).
# test: gd / cf = T can check the key with one HTTPS request.
PV_ID=() PV_NAME=() PV_API=() PV_VARS=() PV_CB=() PV_INI=() PV_TEST=() PV_HELP=()
while IFS='|' read -r _a _b _c _d _e _f _g _h; do
	[[ -z $_a || $_a == \#* ]] && continue
	PV_ID+=("$_a") PV_NAME+=("$_b") PV_API+=("$_c") PV_VARS+=("$_d")
	PV_CB+=("$_e") PV_INI+=("$_f") PV_TEST+=("$_g") PV_HELP+=("$_h")
done <<'EOF_PROVIDERS'
godaddy|GoDaddy|dns_gd|GD_Key GD_Secret|dns-godaddy|dns_godaddy_key=GD_Key dns_godaddy_secret=GD_Secret|gd|developer.godaddy.com/keys: create a Production key (not Test). GoDaddy limits who may use its DNS API (it has asked for 10 or more domains or a Domain Pro plan); T tests the key. certbot needs the third-party certbot-dns-godaddy plugin.
cloudflare|Cloudflare|dns_cf|CF_Token +CF_Account_ID? +CF_Zone_ID?|dns-cloudflare|dns_cloudflare_api_token=CF_Token|cf|dash.cloudflare.com, My Profile, API Tokens: a token with Zone DNS Edit for the zone. Account or zone id only when the token is limited to one zone.
digitalocean|DigitalOcean|dns_dgon|DO_API_KEY|dns-digitalocean|dns_digitalocean_token=DO_API_KEY||cloud.digitalocean.com, API: a personal access token with write scope.
route53|AWS Route 53|dns_aws|+AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY|dns-route53|-||An IAM user allowed route53:ListHostedZones, GetChange and ChangeResourceRecordSets. certbot reads root's AWS credentials (/root/.aws), not a file from here.
namecheap|Namecheap|dns_namecheap|+NAMECHEAP_USERNAME NAMECHEAP_API_KEY +NAMECHEAP_SOURCEIP|-|-||Profile, Tools, API Access: enable it and whitelist this server's public IP (the source IP asked here).
linode|Linode / Akamai|dns_linode_v4|LINODE_V4_API_KEY|dns-linode|dns_linode_key=LINODE_V4_API_KEY||cloud.linode.com, API Tokens: Domains read/write.
ovh|OVH|dns_ovh|+OVH_END_POINT OVH_AK OVH_AS OVH_CK|dns-ovh|dns_ovh_endpoint=OVH_END_POINT dns_ovh_application_key=OVH_AK dns_ovh_application_secret=OVH_AS dns_ovh_consumer_key=OVH_CK||Create an application token at the endpoint's /createToken page; end point e.g. ovh-eu.
porkbun|Porkbun|dns_porkbun|PORKBUN_API_KEY PORKBUN_SECRET_API_KEY|-|-||porkbun.com/account/api, then turn on API access for the domain.
namesilo|NameSilo|dns_namesilo|Namesilo_Key|-|-||namesilo.com, API Manager.
vultr|Vultr|dns_vultr|VULTR_API_KEY|-|-||my.vultr.com, Account, API.
duckdns|DuckDNS|dns_duckdns|DuckDNS_Token|-|-||The token shown on duckdns.org after signing in.
EOF_PROVIDERS
unset _a _b _c _d _e _f _g _h

pv_of_api() { # acme.sh dnsapi (dns_gd) -> PVI (provider index) ; 1 when unknown
	local i
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		[[ ${PV_API[$i]} == "$1" ]] && PVI=$i && return 0
	done
	return 1
}

pv_of_id() { # id or number (1-based) -> PVI ; 1 when unknown
	local i
	if [[ $1 =~ ^[0-9]+$ ]] && (($1 >= 1 && $1 <= ${#PV_ID[@]})); then
		PVI=$(($1 - 1))
		return 0
	fi
	for ((i = 0; i < ${#PV_ID[@]}; i++)); do
		[[ ${PV_ID[$i]} == "$1" ]] && PVI=$i && return 0
	done
	return 1
}

# acme.sh writes SAVED_<VAR>='value' (older providers: <VAR>='value').
acct_get() { # VAR -> AGV ; 1 when unset or empty
	local line s="" p=""
	AGV=""
	[[ -r $ACCT ]] || return 1
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line#export }
		case $line in
		"SAVED_$1="*) s=${line#*=} ;;
		"$1="*) p=${line#*=} ;;
		esac
	done <"$ACCT"
	AGV=${s:-$p}
	AGV=${AGV#\'}
	AGV=${AGV%\'}
	AGV=${AGV#\"}
	AGV=${AGV%\"}
	[[ -n $AGV ]]
}
