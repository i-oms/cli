#!/usr/bin/env bash
# ============================================================================
#  CLI TOOLBOX
#  One entry point for every tool under tools/.
#
#  Adding a tool:
#    tools/<name>/tool.conf   name=…  desc=…  entry=run.sh
#    tools/<name>/<entry>     executable (any language)
#  It then shows up in `./cli.sh list` and runs as `./cli.sh <name> [args…]`.
#
#  Each tool is self-contained: its config and data sit next to its entry
#  script, so a folder can be copied in or out without touching this file.
# ============================================================================
set -u

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TOOLS_DIR="$ROOT/tools"

usage() {
  cat <<'EOF'
Usage: ./cli.sh <command> [args...]

  list              list the available tools
  <tool> [args...]  run a tool, passing all arguments through
  help              show this help

Tools live in tools/<name>/ and are described by tool.conf.
EOF
}

# Read one key from a tool.conf without executing it.
conf_get() { # file key
  local f=$1 key=$2 k v
  [[ -r $f ]] || return 0
  while IFS='=' read -r k v || [[ -n ${k:-} ]]; do
    k=${k%$'\r'}; v=${v%$'\r'}
    if [[ $k == "$key" ]]; then printf '%s' "$v"; return 0; fi
  done <"$f"
}

load_tools() {
  TOOL_NAMES=(); TOOL_LABELS=(); TOOL_DESCS=(); TOOL_DIRS=()
  local d n
  for d in "$TOOLS_DIR"/*/; do
    [[ -f ${d}tool.conf ]] || continue
    d=${d%/}
    n=$(basename "$d")
    TOOL_NAMES+=("$n")
    TOOL_DIRS+=("$d")
    TOOL_LABELS+=("$(conf_get "$d/tool.conf" name)")
    TOOL_DESCS+=("$(conf_get "$d/tool.conf" desc)")
  done
}

cmd_list() {
  local i nw=4 lw=4
  if (( ${#TOOL_NAMES[@]} == 0 )); then
    printf '\n  No tools yet.\n'
    printf '  Create tools/<name>/tool.conf (name, desc, entry) and its entry script.\n\n'
    return 0
  fi
  for i in "${!TOOL_NAMES[@]}"; do
    (( ${#TOOL_NAMES[$i]} > nw )) && nw=${#TOOL_NAMES[$i]}
    (( ${#TOOL_LABELS[$i]} > lw )) && lw=${#TOOL_LABELS[$i]}
  done
  printf '\n  CLI TOOLBOX   %s\n\n' "$ROOT"
  printf '  %-*s  %-*s  %s\n' "$nw" "TOOL" "$lw" "NAME" "DESCRIPTION"
  printf '  %-*s  %-*s  %s\n' "$nw" "----" "$lw" "----" "-----------"
  for i in "${!TOOL_NAMES[@]}"; do
    printf '  %-*s  %-*s  %s\n' "$nw" "${TOOL_NAMES[$i]}" "$lw" "${TOOL_LABELS[$i]}" "${TOOL_DESCS[$i]}"
  done
  printf '\n  Run one with: ./cli.sh <tool> [args...]\n\n'
}

run_tool() {
  local want=$1 i entry path
  shift
  for i in "${!TOOL_NAMES[@]}"; do
    [[ ${TOOL_NAMES[$i]} == "$want" ]] || continue
    entry=$(conf_get "${TOOL_DIRS[$i]}/tool.conf" entry)
    entry=${entry:-run.sh}
    path="${TOOL_DIRS[$i]}/$entry"
    if [[ ! -f $path ]]; then
      printf 'cli: tool "%s" has no entry file: %s\n' "$want" "$entry" >&2
      return 1
    fi
    if [[ -x $path ]]; then
      exec "$path" "$@"
    fi
    case $path in
      *.sh) exec bash "$path" "$@" ;;
      *) printf 'cli: %s is not executable: %s\n' "$want" "$path" >&2; return 1 ;;
    esac
  done
  printf 'cli: unknown tool "%s"\n' "$want" >&2
  cmd_list >&2
  return 2
}

load_tools
case ${1:-} in
  "") usage; cmd_list; exit 0 ;;
  list | ls) cmd_list; exit 0 ;;
  help | -h | --help) usage; exit 0 ;;
esac
run_tool "$@"
exit $?
