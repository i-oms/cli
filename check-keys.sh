#!/usr/bin/env bash
# ============================================================================
#  check-keys.sh — no shortcut key may be dead.
#
#  sheet_ev (lib/tui.sh) handles the shared keys before a tool sees them, so a
#  tool that binds one of them again never gets the key; the same goes for the
#  second arm when one `case "$EV"` lists a key twice. This guard fails on
#  both. Which key a task gets: DESIGN.md §6 "One key per task".
#
#  It reads the KEY: arms of handle_ev only. Keys passed on to another function
#  (do_key in users, sr_act in db) are checked where handle_ev lists them.
#
#  Run it from anywhere; paths resolve from this script. Exit 0 = clean.
# ============================================================================
set -u

ROOT=${BASH_SOURCE[0]%/*}
[[ $ROOT == "${BASH_SOURCE[0]}" ]] && ROOT=.
cd "$ROOT" || exit 1

awk '
function arm(line,   pat, n, i, p, k, c) {
	pat = line
	sub(/\).*/, "", pat)
	n = split(pat, p, "|")
	for (i = 1; i <= n; i++) {
		k = p[i]
		gsub(/^[ \t]+/, "", k)
		if (k ~ /^"/) sub(/"[ \t]+$/, "\"", k) # "KEY: " keeps its space
		else sub(/[ \t]+$/, "", k)
		gsub(/["\\]/, "", k)
		if (substr(k, 1, 4) != "KEY:") continue
		k = substr(k, 5)
		if (k == "*") continue
		if (length(k) > 2 && substr(k, 1, 1) == "[") {
			k = substr(k, 2, length(k) - 2)
			if (k == "1-9") k = "123456789"
		}
		for (c = 1; c <= length(k); c++) key(substr(k, c, 1))
	}
}
function key(c) {
	if (lib) { shared[c] = 1; nshared++; return }
	nkeys++
	if (seen[depth, block[depth], c]++) {
		printf "check-keys: %s:%d binds \"%s\" twice — the second never runs\n", FILENAME, FNR, c
		bad = 1
	}
	if (after && (c in shared)) {
		printf "check-keys: %s:%d binds \"%s\", a shared key sheet_ev takes first\n", FILENAME, FNR, c
		bad = 1
	}
}
function done_file() {
	if (name != "" && !lib && !nkeys) {
		printf "check-keys: no keys found in handle_ev of %s\n", name
		bad = 1
	}
}
FNR == 1 {
	done_file()
	name = FILENAME; lib = (name == "lib/tui.sh")
	infn = after = depth = nkeys = 0
	files += !lib
	split("", seen)
}
(lib && /^sheet_ev\(\)/) || (!lib && /^handle_ev\(\)/) { infn = 1; next }
!infn { next }
/^}/ { infn = 0; next }
/^[ \t]*sheet_ev( |$)/ { after = 1 }
/(^|[ \t])case .* in$/ { depth++; block[depth] = ++blocks; ev[depth] = /"\$EV"/; next }
/^[ \t]*esac/ { depth--; next }
depth && ev[depth] && /^[ \t]*[^ \t#].*\)/ && /KEY:/ { arm($0) }
END {
	done_file()
	if (nshared < 15) { print "check-keys: the shared keys of sheet_ev were not found"; bad = 1 }
	if (bad) exit 1
	printf "check-keys: ok — %d scripts, no key is bound twice or hidden by a shared one\n", files
}' lib/tui.sh cli.sh tools/*/run.sh
