#!/usr/bin/env bash
# ============================================================================
#  check-theme.sh — keep the TUI runtime shared instead of copied.
#
#  lib/tui.sh is the only place the palette, text helpers, settings contract,
#  overlay box, key decoder and terminal lifecycle may be defined. This guard
#  fails when an entry script
#    · does not source lib/tui.sh, or
#    · defines a function the library already owns (the old copy-paste drift);
#      data libraries next to it (lib/ports.sh, …) are guarded the same way.
#
#  Run it from anywhere; paths resolve from this script. Exit 0 = clean.
# ============================================================================
set -u

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LIB="$ROOT/lib/tui.sh"
fail=0

if [[ ! -r $LIB ]]; then
	printf 'check-theme: missing %s\n' "$LIB" >&2
	exit 1
fi

# Every function the libraries export (lib/tui.sh and the data libraries next
# to it, e.g. lib/ports.sh), as a space-padded list for case matching.
NAMES=" "
while IFS= read -r fn; do
	NAMES+="$fn "
done < <(grep -ohE '^[a-z_][a-z0-9_]*\(\)' "$ROOT"/lib/*.sh | sed 's/()$//' | sort -u)

lib_count=0
for fn in $NAMES; do lib_count=$((lib_count + 1)); done
if ((lib_count == 0)); then
	printf 'check-theme: %s exports no functions — is it empty?\n' "$LIB" >&2
	exit 1
fi

check_entry() { # path [part] : a part (a file the entry sources) needs no lib/tui.sh line of its own
	local s=$1 rel=${1#"$ROOT"/} fn
	if [[ -z ${2:-} ]] && ! grep -q 'lib/tui.sh' "$s"; then
		printf 'check-theme: %s does not source lib/tui.sh\n' "$rel" >&2
		fail=1
	fi
	while IFS= read -r fn; do
		case "$NAMES" in
		*" $fn "*)
			printf 'check-theme: %s redefines %s — it belongs in lib/\n' "$rel" "$fn" >&2
			fail=1
			;;
		esac
	done < <(grep -oE '^[a-z_][a-z0-9_]*\(\)' "$s" | sed 's/()$//')
}

entries=0
for s in "$ROOT/cli.sh" "$ROOT"/tools/*/*.sh "$ROOT"/tools/*/providers/*.sh; do
	[[ -f $s ]] || continue
	# frames.sh is the frame harness's fixture: check-frames.sh sources it
	# after the entry script. It is not an entry and draws no theme itself.
	[[ ${s##*/} == frames.sh ]] && continue
	# A tool's other .sh files are parts its entry sources (tools/db/search.sh):
	# they draw through the entry's library, but may not redefine it either.
	part=""
	if [[ $s != "$ROOT/cli.sh" ]]; then
		ent=$(sed -n 's/^entry=//p' "${s%/*}/tool.conf" 2>/dev/null)
		ent=${ent%$'\r'}
		[[ ${s##*/} == "${ent:-run.sh}" ]] || part=1
	fi
	[[ -n $part ]] || entries=$((entries + 1))
	check_entry "$s" "$part"
done

if ((fail)); then
	printf 'check-theme: fix the entries above; the theme stays in lib/tui.sh.\n' >&2
	exit 1
fi
printf 'check-theme: ok — %d shared functions, %d entry script(s)\n' "$lib_count" "$entries"
