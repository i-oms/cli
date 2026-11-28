#!/usr/bin/env bash
# ============================================================================
#  check-theme.sh — keep the TUI runtime shared instead of copied.
#
#  lib/tui.sh is the only place the palette, text helpers, settings contract,
#  overlay box, key decoder and terminal lifecycle may be defined. This guard
#  fails when an entry script
#    · does not source lib/tui.sh, or
#    · defines a function the library already owns (the old copy-paste drift).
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

# Every function the library exports, as a space-padded list for case matching.
NAMES=" "
while IFS= read -r fn; do
  NAMES+="$fn "
done < <(grep -oE '^[a-z_][a-z0-9_]*\(\)' "$LIB" | sed 's/()$//' | sort -u)

lib_count=0
for fn in $NAMES; do lib_count=$((lib_count + 1)); done
if (( lib_count == 0 )); then
  printf 'check-theme: %s exports no functions — is it empty?\n' "$LIB" >&2
  exit 1
fi

check_entry() { # path
  local s=$1 rel=${1#"$ROOT"/} fn
  if ! grep -q 'lib/tui.sh' "$s"; then
    printf 'check-theme: %s does not source lib/tui.sh\n' "$rel" >&2
    fail=1
  fi
  while IFS= read -r fn; do
    case "$NAMES" in
      *" $fn "*)
        printf 'check-theme: %s redefines %s — it belongs in lib/tui.sh\n' "$rel" "$fn" >&2
        fail=1
        ;;
    esac
  done < <(grep -oE '^[a-z_][a-z0-9_]*\(\)' "$s" | sed 's/()$//')
}

entries=0
for s in "$ROOT/cli.sh" "$ROOT"/tools/*/*.sh; do
  [[ -f $s ]] || continue
  entries=$((entries + 1))
  check_entry "$s"
done

if (( fail )); then
  printf 'check-theme: fix the entries above; the theme stays in lib/tui.sh.\n' >&2
  exit 1
fi
printf 'check-theme: ok — %d shared functions, %d entry script(s)\n' "$lib_count" "$entries"
