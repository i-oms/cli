#!/usr/bin/env bash
# ============================================================================
#  CLI TOOLBOX  v1.0
#  One entry point for every tool under tools/.
#
#  Adding a tool:
#    tools/<name>/tool.conf   name=…  desc=…  entry=run.sh
#    tools/<name>/<entry>     executable (any language)
#  It then shows up in `./cli.sh list` and runs as `./cli.sh <name> [args…]`.
#
#  Keys   ↑↓ / j k  move      Enter / o  run      /  search
#         s settings        ? help             q  quit
#  Mouse  click row = select · click again = run · wheel = scroll
#  Config tools/<name>/tool.conf · settings.conf (UI prefs, saved by s)
#
#  The TUI follows DESIGN.md (shared theme: palette, glyphs, geometry).
# ============================================================================
set -u

VERSION="1.0"
VERSION_SUFFIX="v${VERSION}"

# macOS ships /bin/bash 3.2, which rejects fractional read timeouts. Whole
# seconds are fine there: an escape sequence arrives in one write, so only a
# bare Esc ever waits for the timeout.
if (( BASH_VERSINFO[0] >= 4 )); then READ_TMO=0.04; else READ_TMO=1; fi

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TOOLS_DIR="$ROOT/tools"
SETTINGS_FILE="$ROOT/settings.conf"

# --- Module metadata --------------------------------------------------------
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
  T_NAMES=(); T_LABELS=(); T_DESCS=(); T_DIRS=(); T_ENTRIES=(); T_OK=()
  local d n entry
  for d in "$TOOLS_DIR"/*/; do
    [[ -f ${d}tool.conf ]] || continue
    d=${d%/}
    n=$(basename "$d")
    entry=$(conf_get "$d/tool.conf" entry)
    entry=${entry:-run.sh}
    T_NAMES+=("$n")
    T_DIRS+=("$d")
    T_LABELS+=("$(conf_get "$d/tool.conf" name)")
    T_DESCS+=("$(conf_get "$d/tool.conf" desc)")
    T_ENTRIES+=("$entry")
    if [[ -f $d/$entry ]]; then T_OK+=(1); else T_OK+=(0); fi
  done
  TOTAL=${#T_NAMES[@]}
}
load_tools

build_list() {
  F_IDX=(); F_NAMES=(); F_LABELS=(); F_DESCS=(); F_OK=()
  local i hay q=$QUERY nocase=0
  # Bash 3.2 treats "${arr[@]}" on an empty array as unbound under set -u.
  if (( TOTAL == 0 )); then COUNT=0; SEL=0; OFF=0; return 0; fi
  # Bash 3.2 has no lowercase expansion; nocasematch gives the same
  # case-insensitive search and is restored right after the loop.
  shopt -q nocasematch || { shopt -s nocasematch; nocase=1; }
  for i in "${!T_NAMES[@]}"; do
    hay="${T_NAMES[$i]} ${T_LABELS[$i]} ${T_DESCS[$i]}"
    [[ -n $q && $hay != *"$q"* ]] && continue
    F_IDX+=("$i"); F_NAMES+=("${T_NAMES[$i]}"); F_LABELS+=("${T_LABELS[$i]}")
    F_DESCS+=("${T_DESCS[$i]}"); F_OK+=("${T_OK[$i]}")
  done
  (( nocase )) && shopt -u nocasematch
  COUNT=${#F_NAMES[@]}
  if (( COUNT == 0 )); then SEL=0; OFF=0
  else
    (( SEL >= COUNT )) && SEL=$((COUNT - 1))
    (( SEL < 0 )) && SEL=0
  fi
}

usage() {
  cat <<'EOF'
Usage: ./cli.sh <command> [args...]

  list              list the available tools
  <tool> [args...]  run a tool, passing all arguments through
  help              show this help

With no arguments in a terminal, the interactive toolbox opens.
Tools live in tools/<name>/ and are described by tool.conf.
EOF
}

cmd_list() {
  local i nw=4 lw=4
  if (( ${#T_NAMES[@]} == 0 )); then
    printf '\n  No tools yet.\n'
    printf '  Create tools/<name>/tool.conf (name, desc, entry) and its entry script.\n\n'
    return 0
  fi
  for i in "${!T_NAMES[@]}"; do
    (( ${#T_NAMES[$i]} > nw )) && nw=${#T_NAMES[$i]}
    (( ${#T_LABELS[$i]} > lw )) && lw=${#T_LABELS[$i]}
  done
  printf '\n  CLI TOOLBOX   %s\n\n' "$ROOT"
  printf '  %-*s  %-*s  %s\n' "$nw" "TOOL" "$lw" "NAME" "DESCRIPTION"
  printf '  %-*s  %-*s  %s\n' "$nw" "----" "$lw" "----" "-----------"
  for i in "${!T_NAMES[@]}"; do
    printf '  %-*s  %-*s  %s\n' "$nw" "${T_NAMES[$i]}" "$lw" "${T_LABELS[$i]}" "${T_DESCS[$i]}"
  done
  printf '\n  Run one with: ./cli.sh <tool> [args...]\n\n'
}

run_tool() {
  local want=$1 i entry path
  shift
  # Same empty-array guard: bash 3.2 errors on "${arr[@]}" under set -u.
  if (( TOTAL == 0 )); then
    printf 'cli: unknown tool "%s"\n' "$want" >&2
    cmd_list >&2
    return 2
  fi
  for i in "${!T_NAMES[@]}"; do
    [[ ${T_NAMES[$i]} == "$want" ]] || continue
    entry=${T_ENTRIES[$i]:-run.sh}
    path="${T_DIRS[$i]}/$entry"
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

# ============================================================================
#  Theme (DESIGN.md) — keep in sync with tools/agents/run.sh
# ============================================================================
ACCENT=blue
COLOR_MODE=auto
DENSITY=auto

detect_colors() {
  TC=0; C256=0
  case ${COLOR_MODE:-auto} in
    truecolor) TC=1 ;;
    256)       C256=1 ;;
    16)        : ;;
    *)
      [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]] && TC=1
      if (( ! TC )); then
        local n; n=$(tput colors 2>/dev/null || echo 8)
        [[ $n =~ ^[0-9]+$ ]] || n=8
        (( n >= 256 )) && C256=1
      fi
      ;;
  esac
  R=$'\e[0m'; B=$'\e[1m'; D=$'\e[2m'
  if (( TC )); then
    A=$'\e[38;2;122;162;247m'
    A2=$'\e[38;2;187;154;247m'
    CY=$'\e[38;2;125;207;255m'
    GR=$'\e[38;2;158;206;106m'
    YE=$'\e[38;2;224;175;104m'
    RE=$'\e[38;2;247;118;142m'
    DI=$'\e[38;2;110;119;158m'
    TX=$'\e[38;2;200;208;240m'
    MU=$'\e[38;2;154;165;206m'
    RU=$'\e[38;2;60;68;100m'
    SB=$'\e[48;2;39;44;66m'
    TABBG=$'\e[48;2;122;162;247m'; TABFG=$'\e[38;2;23;25;38m'
  elif (( C256 )); then
    A=$'\e[38;5;111m'; A2=$'\e[38;5;141m'; CY=$'\e[38;5;117m'
    GR=$'\e[38;5;149m'; YE=$'\e[38;5;179m'; RE=$'\e[38;5;204m'
    DI=$'\e[38;5;243m'; TX=$'\e[38;5;189m'; MU=$'\e[38;5;103m'
    RU=$'\e[38;5;238m'; SB=$'\e[48;5;237m'
    TABBG=$'\e[48;5;111m'; TABFG=$'\e[38;5;16m'
  else
    A=$'\e[36m'; A2=$'\e[35m'; CY=$'\e[36m'
    GR=$'\e[32m'; YE=$'\e[33m'; RE=$'\e[31m'
    DI=$'\e[90m'; TX=$'\e[37m'; MU=$'\e[37m'
    RU=$'\e[90m'; SB=$'\e[44m'
    TABBG=$'\e[46m'; TABFG=$'\e[30m'
  fi
  apply_accent
}

apply_accent() {
  local g1="122 162 247" g2="187 154 247"
  if (( TC )); then
    case $ACCENT in
      violet) A=$'\e[38;2;187;154;247m'; A2=$'\e[38;2;122;162;247m'
              SB=$'\e[48;2;44;39;66m'; TABBG=$'\e[48;2;187;154;247m' ;;
      cyan)   A=$'\e[38;2;125;207;255m'; A2=$'\e[38;2;122;162;247m'
              SB=$'\e[48;2;30;43;61m'; TABBG=$'\e[48;2;125;207;255m'
              g1="125 207 255"; g2="122 162 247" ;;
      green)  A=$'\e[38;2;158;206;106m'; A2=$'\e[38;2;125;207;255m'
              SB=$'\e[48;2;33;45;35m'; TABBG=$'\e[48;2;158;206;106m'
              g1="158 206 106"; g2="125 207 255" ;;
      *)      A=$'\e[38;2;122;162;247m'; A2=$'\e[38;2;187;154;247m'
              SB=$'\e[48;2;39;44;66m'; TABBG=$'\e[48;2;122;162;247m' ;;
    esac
  elif (( C256 )); then
    case $ACCENT in
      violet) A=$'\e[38;5;141m'; A2=$'\e[38;5;111m'; TABBG=$'\e[48;5;141m' ;;
      cyan)   A=$'\e[38;5;117m'; A2=$'\e[38;5;111m'; TABBG=$'\e[48;5;117m' ;;
      green)  A=$'\e[38;5;149m'; A2=$'\e[38;5;117m'; TABBG=$'\e[48;5;149m' ;;
      *)      A=$'\e[38;5;111m'; A2=$'\e[38;5;141m'; TABBG=$'\e[48;5;111m' ;;
    esac
  else
    case $ACCENT in
      violet) A=$'\e[35m'; A2=$'\e[36m'; TABBG=$'\e[45m' ;;
      cyan)   A=$'\e[36m'; A2=$'\e[35m'; TABBG=$'\e[46m' ;;
      green)  A=$'\e[32m'; A2=$'\e[36m'; TABBG=$'\e[42m' ;;
      *)      A=$'\e[36m'; A2=$'\e[35m'; TABBG=$'\e[46m' ;;
    esac
  fi
  TITLEG=$(grad "CLI TOOLBOX" $g1 $g2)
}

grad() {
  local s="$1" r1=$2 g1=$3 b1=$4 r2=$5 g2=$6 b2=$7
  if (( ! TC )); then printf '%s%s%s' "$B" "$A" "$s"; return; fi
  local n=${#s} i ch t out=""
  for ((i = 0; i < n; i++)); do
    ch=${s:i:1}
    (( n > 1 )) && t=$((i * 100 / (n - 1))) || t=0
    out+=$'\e[38;2;'"$((r1 + (r2 - r1) * t / 100));$((g1 + (g2 - g1) * t / 100));$((b1 + (b2 - b1) * t / 100))m$ch"
  done
  printf '%s%s' "$B" "$out"
}

# --- Text helpers (no forks while rendering) --------------------------------
BLANKS=""
make_blanks() { printf -v BLANKS '%*s' 600 ''; }

spaces_to() {
  local n=$2; (( n < 0 )) && n=0; (( n > 600 )) && n=600
  printf -v "$1" '%s' "${BLANKS:0:$n}"
}

rule_to() {
  local n=$2 _s; (( n < 0 )) && n=0; (( n > 600 )) && n=600
  _s="${BLANKS:0:$n}"
  printf -v "$1" '%s' "${_s// /─}"
}

fit_to() {
  local s="$2" w=$3
  (( w < 1 )) && { printf -v "$1" '%s' ''; return; }
  (( ${#s} > w )) && s="${s:0:$((w - 1))}…"
  printf -v "$1" '%s%s' "$s" "${BLANKS:0:$((w - ${#s}))}"
}

clip_to() {
  local s="$2" w=$3 out="" vis=0 i=0 n ch
  n=${#s}
  while (( i < n )); do
    if [[ ${s:i:1} == $'\e' ]]; then
      out+=${s:i:1}; i=$((i + 1))
      if [[ ${s:i:1} == '[' ]]; then
        out+=${s:i:1}; i=$((i + 1))
        while (( i < n )); do
          ch=${s:i:1}; out+=$ch; i=$((i + 1))
          [[ $ch == [A-Za-z] ]] && break
        done
      fi
      continue
    fi
    (( vis >= w )) && break
    out+=${s:i:1}; vis=$((vis + 1)); i=$((i + 1))
  done
  printf -v "$1" '%s%s' "$out" "$R"
}

strip_to() {
  local s="$2" out="" i=0 n ch
  n=${#s}
  while (( i < n )); do
    if [[ ${s:i:1} == $'\e' ]]; then
      i=$((i + 1))
      if [[ ${s:i:1} == '[' ]]; then
        i=$((i + 1))
        while (( i < n )); do
          ch=${s:i:1}; i=$((i + 1))
          [[ $ch == [A-Za-z] ]] && break
        done
      fi
      continue
    fi
    out+=${s:i:1}; i=$((i + 1))
  done
  printf -v "$1" '%s' "$out"
}

spread_to() { # var left_colored left_plain right_colored right_plain width
  local gap=$(( $6 - ${#3} - ${#5} - 1 ))
  (( gap > 600 )) && gap=600
  if (( gap < 1 )); then printf -v "$1" '%s' "$2"; return; fi
  printf -v "$1" '%s%s%s' "$2" "${BLANKS:0:$gap}" "$4"
}

# --- Settings ---------------------------------------------------------------
load_settings() {
  local f=$SETTINGS_FILE k v
  [[ -r $f ]] || return 0
  while IFS='=' read -r k v; do
    v=${v%$'\r'}
    case $k in
      accent) [[ $v =~ ^(blue|violet|cyan|green)$ ]] && ACCENT=$v ;;
      colors) [[ $v =~ ^(auto|truecolor|256|16)$ ]] && COLOR_MODE=$v ;;
      layout) [[ $v =~ ^(auto|comfortable|compact)$ ]] && DENSITY=$v ;;
    esac
  done <"$f"
}

save_settings() {
  printf 'accent=%s\ncolors=%s\nlayout=%s\n' \
    "$ACCENT" "$COLOR_MODE" "$DENSITY" >"$SETTINGS_FILE" 2>/dev/null || true
}

cycle_word() { # current direction items...
  local cur=$1 dir=$2; shift 2
  local -a items=("$@") i idx=0
  for i in "${!items[@]}"; do [[ ${items[$i]} == "$cur" ]] && idx=$i; done
  idx=$(( (idx + dir + ${#items[@]}) % ${#items[@]} ))
  printf '%s' "${items[$idx]}"
}

change_setting() {
  local dir=$1
  case $SET_ROW in
    0) ACCENT=$(cycle_word "$ACCENT" "$dir" blue violet cyan green) ;;
    1) COLOR_MODE=$(cycle_word "$COLOR_MODE" "$dir" auto truecolor 256 16) ;;
    2) DENSITY=$(cycle_word "$DENSITY" "$dir" auto comfortable compact) ;;
  esac
  detect_colors
  save_settings
}

# --- State ------------------------------------------------------------------
SEL=0
OFF=0
QUERY=""
SEARCHING=0
HELP=0
SETTINGS=0
SET_ROW=0
TOAST=""
TOASTC=""
COUNT=0
COLS=80
ROWS=24
NAMEW=18
DET_W=30
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
UI_ACTIVE=0
TTY_STATE=""
L=()
TB=""; TBP=""; TAB_HITS=()
S_BAR=""
DL=()

toast() { TOAST="${1:-}"; TOASTC="${2:-$MU}"; }

refresh_size() {
  local sz
  sz=$(stty size 2>/dev/null)
  if [[ -n $sz ]]; then ROWS=${sz%% *}; COLS=${sz##* }; fi
  [[ $ROWS =~ ^[0-9]+$ ]] || ROWS=24
  [[ $COLS =~ ^[0-9]+$ ]] || COLS=80
}

get_size() {
  (( COLS < 1 )) && COLS=80
  (( ROWS < 1 )) && ROWS=24
}

# --- Render pieces ----------------------------------------------------------
list_row() { # filtered index -> LR is exactly NAMEW+15 cells
  local i=$1 nm st sc dotc
  fit_to nm "${F_NAMES[$i]}" "$NAMEW"
  if (( F_OK[$i] )); then st="ready"; sc=$GR; dotc=$CY; else st="missing"; sc=$RE; dotc=$RE; fi
  printf -v st '%*s' 10 "$st"
  if (( i == SEL )); then
    LR="${SB}${A}▌${R}${SB} ${dotc}●${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
  else
    LR="  ${dotc}●${R} ${TX}${nm}${R} ${sc}${st}${R}"
  fi
}

det_field() {
  local lbl v
  printf -v lbl '%-9s' "$1"
  fit_to v "$2" $((DET_W - 9))
  DL+=("${DI}${lbl}${R}${MU}${v}${R}")
}

build_details() {
  DL=()
  if (( COUNT == 0 )); then
    DL+=("${DI}nothing matches “${QUERY}”${R}")
    DL+=("")
    DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
    DL+=("${TX}to clear the search.${R}")
    return
  fi
  local i=${F_IDX[$SEL]} desc line word _r
  DL+=("${B}${A}${F_LABELS[$SEL]}${R}")
  rule_to _r "$DET_W"
  DL+=("${RU}${_r}${R}")
  desc=${F_DESCS[$SEL]}
  line=""
  for word in $desc; do
    if (( ${#line} == 0 )); then
      line="$word"
    elif (( ${#line} + 1 + ${#word} <= DET_W )); then
      line+=" $word"
    else
      DL+=("${TX}${line}${R}"); line="$word"
    fi
  done
  [[ -n $line ]] && DL+=("${TX}${line}${R}")
  DL+=("")
  det_field command "./cli.sh ${F_NAMES[$SEL]}"
  det_field folder "tools/${F_NAMES[$SEL]}"
  det_field entry "${T_ENTRIES[$i]}"
  if (( F_OK[$SEL] )); then det_field state "ready"; else det_field state "missing entry"; fi
  DL+=("")
  if (( F_OK[$SEL] )); then
    DL+=("${GR}●${R}${TX} ready${R}  ${DI}·${R}  ${B}Enter${R}${DI} to run${R}")
  else
    DL+=("${RE}○${R}${TX} missing entry${R}  ${DI}·${R}  ${TX}check ${B}tool.conf${R}")
  fi
}

search_bar() {
  local cols=$1 q=$QUERY plain="  / ${QUERY}▏"
  if (( ${#plain} >= cols )); then
    local keep=$((cols - 6))
    (( keep < 1 )) && keep=1
    q="${QUERY: -keep}"
    S_BAR="  ${A}/${R} ${DI}…${R}${TX}${q}${R}${A}▏${R}"
  else
    S_BAR="  ${A}/${R} ${TX}${QUERY}${R}${A}▏${R}"
  fi
}

build_tabs() {
  local label=" TOOLS ${TOTAL} "
  (( ${#label} + 2 > COLS - 4 )) && label=" TOOLS "
  TB="  ${TABBG}${TABFG}${B}${label}${R}"
  TBP="  ${label}"
  TAB_HITS=()
}

render_full() {
  local cols=$COLS rows=$ROWS
  local lw=$((cols * 46 / 100))
  (( lw < 36 )) && lw=36
  (( lw > cols - 26 )) && lw=$((cols - 26))
  local rw=$((cols - lw - 1))
  NAMEW=$((lw - 15))
  (( NAMEW < 10 )) && NAMEW=10
  DET_W=$((rw - 1))

  local _r _s
  spread_to _s "  ${TITLEG}${R}  ${DI}${VERSION_SUFFIX}${R}" "  CLI TOOLBOX  ${VERSION_SUFFIX}" \
    "${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${OS_NAME} · ${SHELL_NAME}" "$cols"
  L+=("$_s")
  local sub="one entry point for every terminal tool"
  local rp2="${TOTAL} tools"
  spread_to _s "  ${DI}${sub}${R}" "  ${sub}" "${DI}${rp2}${R}" "$rp2" "$cols"
  L+=("$_s")
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  local content_end=$((rows - 3))
  TAB_Y=4; LIST_TOP=6; LIST_BOTTOM=$content_end
  local vis=$((content_end - 6 + 1))
  (( vis < 1 )) && vis=1
  (( SEL < OFF )) && OFF=$SEL
  (( SEL >= OFF + vis )) && OFF=$((SEL - vis + 1))
  (( OFF < 0 )) && OFF=0

  if (( SEARCHING )); then
    TAB_HITS=()
    search_bar "$cols"
    L+=("$S_BAR")
  else
    build_tabs
    local first last tailc tailp
    if (( COUNT == 0 )); then first=0; last=0
    else
      first=$((OFF + 1)); last=$((OFF + vis))
      (( last > COUNT )) && last=$COUNT
    fi
    tailp=" ${first}-${last} / ${COUNT} "
    tailc="${DI}${tailp}${R}"
    spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
    L+=("$_s")
  fi
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  build_details
  local k fi right
  for ((k = 0; k < vis; k++)); do
    fi=$((OFF + k))
    if (( fi < COUNT )); then list_row "$fi"; else spaces_to LR "$lw"; fi
    right="${DL[$k]:-}"
    (( ${#right} > DET_W )) && clip_to right "$right" "$DET_W"
    L+=("${LR}${RU}│${R}${right}")
  done

  rule_to _r "$cols"; L+=("${RU}${_r}${R}")
  local keys
  if (( cols >= 108 )); then
    keys="  ${B}↑↓${R}${DI} move   ${R}${B}Enter${R}${DI} run   ${R}${B}/${R}${DI} search   ${R}${B}r${R}${DI} rescan   ${R}${B}s${R}${DI} settings   ${R}${B}?${R}${DI} help   ${R}${B}q${R}${DI} quit${R}"
  else
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
  fi
  L+=("$keys")
  local status statusp
  if [[ -n $TOAST ]]; then
    status="${TOASTC}  ${TOAST}${R}"; statusp="  ${TOAST}"
  elif (( cols >= 106 )); then
    status="  ${CY}●${R}${DI} ready  ·  click a row to select, click again to run${R}"
    statusp="  ● ready  ·  click a row to select, click again to run"
  else
    status="  ${CY}●${R}${DI} ready  ·  Enter runs the selected tool${R}"
    statusp="  ● ready  ·  Enter runs the selected tool"
  fi
  local rinf="${DI}${COUNT} shown  ·  ${TOTAL} tools${R}"
  local rinfp="${COUNT} shown  ·  ${TOTAL} tools"
  if (( cols - ${#statusp} - ${#rinfp} < 4 )); then rinf=""; rinfp=""; fi
  spread_to _s "$status" "$statusp" "$rinf" "$rinfp" "$cols"
  L+=("$_s")

  while (( ${#L[@]} < rows )); do L+=(""); done
  draw_frame
}

small_notice() { # message -> one clipped notice line on row 2
  local msg="  ${YE}Terminal too small${R} — $1"
  clip_to msg "$msg" "$COLS"
  L=(""); L+=("$msg")
}

render_compact() {
  local cols=$COLS rows=$ROWS
  if (( cols < 40 || rows < 8 )); then
    small_notice "the toolbox needs at least 40×8 (now ${cols}×${rows})."
    while (( ${#L[@]} < rows )); do L+=(""); done
    draw_frame; return
  fi

  local _r _s
  spread_to _s "  ${TITLEG}${R}  ${DI}${VERSION_SUFFIX}${R}" "  CLI TOOLBOX  ${VERSION_SUFFIX}" \
    "${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
  L+=("$_s")
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  TAB_Y=3
  local vis=$((rows - 6))
  (( vis < 1 )) && vis=1
  (( SEL < OFF )) && OFF=$SEL
  (( SEL >= OFF + vis )) && OFF=$((SEL - vis + 1))
  (( OFF < 0 )) && OFF=0

  if (( SEARCHING )); then
    TAB_HITS=(); search_bar "$cols"; L+=("$S_BAR")
  else
    build_tabs
    local first last tailc tailp
    if (( COUNT == 0 )); then first=0; last=0
    else
      first=$((OFF + 1)); last=$((OFF + vis))
      (( last > COUNT )) && last=$COUNT
    fi
    tailp=" ${first}-${last} / ${COUNT} "
    tailc="${DI}${tailp}${R}"
    spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
    L+=("$_s")
  fi
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  LIST_TOP=5; LIST_BOTTOM=$((rows - 2))
  local k fi namew name label labelw dotc
  namew=$((cols / 3)); (( namew < 8 )) && namew=8; (( namew > 20 )) && namew=20
  labelw=$((cols - namew - 6)); (( labelw < 6 )) && labelw=6
  for ((k = 0; k < vis; k++)); do
    fi=$((OFF + k))
    if (( fi >= COUNT )); then
      spaces_to _s "$cols"; L+=("$_s"); continue
    fi
    fit_to name "${F_NAMES[$fi]}" "$namew"
    fit_to label "${F_LABELS[$fi]}" "$labelw"
    if (( F_OK[$fi] )); then dotc=$CY; else dotc=$RE; fi
    if (( fi == SEL )); then
      L+=("${SB}${A}▌${R}${SB} ${dotc}●${R}${SB} ${B}${TX}${name}${R}${SB} ${DI}${label}${R}")
    else
      L+=("  ${dotc}●${R} ${TX}${name}${R} ${DI}${label}${R}")
    fi
  done

  rule_to _r "$cols"; L+=("${RU}${_r}${R}")
  local keys kp rinf="" rinfp=""
  if (( cols >= 72 )); then
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}/${R}${DI} find  ${R}${B}s${R}${DI} settings  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
    kp="  ↑↓ move  ⏎ run  / find  s settings  ? help  q quit"
  else
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} run  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help${R}"
    kp="  ↑↓ move  ⏎ run  / find  ? help"
  fi
  if (( cols - ${#kp} >= 26 )); then
    rinfp="${COUNT} shown"; rinf="${DI}${rinfp}${R}"
  fi
  spread_to _s "$keys" "$kp" "$rinf" "$rinfp" "$cols"
  L+=("$_s")

  while (( ${#L[@]} < rows )); do L+=(""); done
  draw_frame
}

render() {
  get_size
  L=()
  local compact=0
  [[ $DENSITY == compact ]] && compact=1
  [[ $DENSITY == auto ]] && (( COLS < 64 || ROWS < 16 )) && compact=1
  if (( compact )); then render_compact; return; fi
  if (( COLS < 64 || ROWS < 16 )); then
    small_notice "this UI needs at least 64×16 (now ${COLS}×${ROWS})."
    while (( ${#L[@]} < ROWS )); do L+=(""); done
    draw_frame; return
  fi
  render_full
}

draw_frame() {
  local buf="" i
  for ((i = 0; i < ${#L[@]}; i++)); do
    buf+=$'\e['"$((i + 1));1H${L[$i]}"$'\e[K'
  done
  printf '%s' "$buf"
  if (( HELP )); then draw_help; elif (( SETTINGS )); then draw_settings; fi
}

draw_help() {
  local -a hl=(
    ""
    "${B}↑ ↓${R}${DI} / ${R}${B}j k${R}      move selection"
    "${B}PgUp PgDn${R}      jump one page"
    "${B}g${R} / ${B}G${R}          first / last tool"
    "${B}Enter${R} ${DI}/${R} ${B}o${R}      run the selected tool"
    "${B}/${R}              search tools"
    "${B}s${R}              settings (accent, colors, layout)"
    "${B}r${R}              rescan tools/"
    "${B}?${R}              toggle this help"
    "${B}q${R}              quit"
    ""
    "${DI}mouse${R}          click to select · click again to run"
    "${DI}               wheel to scroll"
    ""
  )
  local w=0 l plain n i line pad pad2 rg
  local -a body=("${hl[@]}")
  if (( ${#body[@]} + 3 > ROWS )); then
    local -a compact=()
    for l in "${body[@]}"; do [[ -n $l ]] && compact+=("$l"); done
    body=("${compact[@]}")
  fi
  if (( ${#body[@]} + 3 > ROWS )); then
    local lim=$((ROWS - 3)) i2
    (( lim < 2 )) && lim=2
    local -a short=()
    for ((i2 = 0; i2 < lim - 1 && i2 < ${#body[@]}; i2++)); do short+=("${body[$i2]}"); done
    short+=("${DI}…${R}")
    body=("${short[@]}")
  fi
  for l in "${body[@]}"; do
    strip_to plain "$l"; n=${#plain}
    (( n > w )) && w=$n
  done
  w=$((w + 6)); (( w > COLS - 4 )) && w=$((COLS - 4))
  local h=$(( ${#body[@]} + 2 ))
  local top=$(( (ROWS - h) / 2 )); (( top < 2 )) && top=2
  local lft=$(( (COLS - w) / 2 )); (( lft < 2 )) && lft=2
  local buf="" title=" HELP "

  rule_to rg $(( w - 3 - ${#title} ))
  buf+=$'\e['"${top};${lft}H${SB}${A}╭─${R}${SB}${B}${TX}${title}${R}${SB}${A}${rg}╮${R}"
  for ((i = 0; i < ${#body[@]}; i++)); do
    line="${body[$i]}"
    strip_to plain "$line"
    (( ${#plain} > w - 4 )) && { clip_to line "$line" $((w - 4)); strip_to plain "$line"; }
    pad2=$((w - 4 - ${#plain})); (( pad2 < 0 )) && pad2=0
    spaces_to pad "$pad2"
    buf+=$'\e['"$((top + 1 + i));${lft}H${SB}${A}│${R}${SB} ${line}${pad}${A} │${R}"
  done
  rule_to rg $((w - 2))
  buf+=$'\e['"$((top + h - 1));${lft}H${SB}${A}╰${rg}╯${R}"
  printf '%s' "$buf"
}

draw_settings() {
  local -a labels=(Accent Colors Layout) vals=("$ACCENT" "$COLOR_MODE" "$DENSITY")
  local -a body=()
  local i line mk lbl pad plain
  for i in 0 1 2; do
    mk=" "; lbl="${DI}"
    if (( i == SET_ROW )); then mk="${A}▌${R}"; lbl="${B}${TX}"; fi
    spaces_to pad $((9 - ${#labels[$i]}))
    body+=("${mk}${lbl}${labels[$i]}${R}${pad} ${DI}◀${R} ${A}${vals[$i]}${R} ${DI}▶${R}")
  done
  body+=("${DI}←→ change   ·   Esc close${R}")

  local w=0 l n
  for l in "${body[@]}"; do
    strip_to plain "$l"; n=${#plain}
    (( n > w )) && w=$n
  done
  w=$((w + 4))
  (( w < 30 )) && w=30
  (( w > COLS - 4 )) && w=$((COLS - 4))
  local h=$(( ${#body[@]} + 2 ))
  local top=$(( (ROWS - h) / 2 )); (( top < 2 )) && top=2
  local lft=$(( (COLS - w) / 2 )); (( lft < 2 )) && lft=2
  local title=" SETTINGS " rg buf=""

  rule_to rg $((w - 3 - ${#title}))
  buf+=$'\e['"${top};${lft}H${SB}${A}╭─${R}${SB}${B}${TX}${title}${R}${SB}${A}${rg}╮${R}"
  for ((i = 0; i < ${#body[@]}; i++)); do
    line=${body[$i]}
    strip_to plain "$line"
    (( ${#plain} > w - 4 )) && { clip_to line "$line" $((w - 4)); strip_to plain "$line"; }
    spaces_to pad $((w - 4 - ${#plain}))
    buf+=$'\e['"$((top + 1 + i));${lft}H${SB}${A}│${R}${SB} ${line}${pad}${A} │${R}"
  done
  rule_to rg $((w - 2))
  buf+=$'\e['"$((top + h - 1));${lft}H${SB}${A}╰${rg}╯${R}"
  printf '%s' "$buf"
}

# --- Terminal lifecycle -----------------------------------------------------
init_term() {
  (( UI_ACTIVE )) && return
  TTY_STATE=$(stty -g 2>/dev/null) || TTY_STATE=""
  stty -echo -icanon min 1 time 0 2>/dev/null
  stty -ixon 2>/dev/null
  printf '\e[?1049h\e[?25l\e[?1000h\e[?1006h'
  UI_ACTIVE=1
}

restore_term() {
  (( UI_ACTIVE )) || return
  printf '\e[?1006l\e[?1000l\e[?25h\e[?1049l'
  if [[ -n $TTY_STATE ]]; then stty "$TTY_STATE" 2>/dev/null; else stty sane 2>/dev/null; fi
  UI_ACTIVE=0
}

# --- Input ------------------------------------------------------------------
read_ev() {
  local c c2 ch seq rc
  IFS= read -rsn1 c; rc=$?
  if (( rc > 128 )); then EV=RESIZE; return 0; fi
  (( rc != 0 )) && { EV=EOF; return 1; }
  case "$c" in
    $'\r' | $'\n') EV=ENTER; return 0 ;;
    $'\t')         EV=TAB; return 0 ;;
    $'\x7f' | $'\b') EV=BACKSPACE; return 0 ;;
    $'\x03')       EV=CTRLC; return 0 ;;
    $'\x1b')
      if IFS= read -rsn1 -t "$READ_TMO" c2; then
        if [[ $c2 == '[' ]]; then
          seq=""
          while IFS= read -rsn1 -t "$READ_TMO" ch; do
            seq+="$ch"
            [[ $ch == [A-Za-z~] ]] && break
          done
          case "$seq" in
            A) EV=UP ;; B) EV=DOWN ;; C) EV=RIGHT ;; D) EV=LEFT ;;
            H | 1~ | 7~) EV=HOME ;; F | 4~ | 8~) EV=END ;;
            5~) EV=PGUP ;; 6~) EV=PGDN ;; Z) EV=SHIFTTAB ;;
            "<"*) EV="MOUSE:${seq#<}" ;;
            *) EV=NONE ;;
          esac
          return 0
        elif [[ $c2 == 'O' ]]; then
          IFS= read -rsn1 -t "$READ_TMO" ch
          case "$ch" in
            A) EV=UP ;; B) EV=DOWN ;; C) EV=RIGHT ;; D) EV=LEFT ;;
            H) EV=HOME ;; F) EV=END ;; *) EV=NONE ;;
          esac
          return 0
        else
          EV=ALT; return 0
        fi
      fi
      EV=ESC; return 0 ;;
    *) EV="KEY:${c}"; return 0 ;;
  esac
}

move_sel() {
  (( COUNT == 0 )) && return
  SEL=$((SEL + $1))
  (( SEL < 0 )) && SEL=0
  (( SEL >= COUNT )) && SEL=$((COUNT - 1))
}

launch_selected() {
  (( COUNT == 0 )) && { toast "nothing selected" "$YE"; return; }
  if (( ! F_OK[$SEL] )); then
    toast "${F_NAMES[$SEL]}: entry file is missing" "$RE"; return
  fi
  local i=${F_IDX[$SEL]}
  local path="${T_DIRS[$i]}/${T_ENTRIES[$i]}"
  if [[ ! -x $path && $path != *.sh ]]; then
    toast "${F_NAMES[$SEL]}: not executable" "$RE"; return
  fi
  restore_term
  printf '\n'
  if [[ -x $path ]]; then exec "$path"; fi
  exec bash "$path"
}

handle_mouse() {
  (( SETTINGS )) && return
  local b x y act s="$1"
  act="${s: -1}"; s="${s%?}"
  IFS=';' read -r b x y <<<"$s"
  [[ $b =~ ^[0-9]+$ ]] || return
  if (( b >= 64 )); then
    if (( b == 64 )); then move_sel -1; elif (( b == 65 )); then move_sel 1; fi
    return
  fi
  (( b & 32 )) && return
  (( (b & 3) != 0 )) && return
  [[ $act == "M" ]] || return
  if (( y >= LIST_TOP && y <= LIST_BOTTOM )); then
    local idx=$((OFF + y - LIST_TOP))
    if (( idx < COUNT )); then
      if (( idx == SEL )); then launch_selected; else SEL=$idx; fi
    fi
  fi
}

handle_ev() {
  EV="${1:-${EV:-}}"
  local k
  if (( SEARCHING )); then
    case "$EV" in
      ENTER)     SEARCHING=0 ;;
      ESC|CTRLC) SEARCHING=0; QUERY=""; SEL=0; OFF=0; build_list ;;
      BACKSPACE) QUERY="${QUERY%?}"; SEL=0; OFF=0; build_list ;;
      UP)        move_sel -1 ;;
      DOWN)      move_sel 1 ;;
      KEY:*)
        k="${EV#KEY:}"
        QUERY+="$k"; SEL=0; OFF=0; build_list
        ;;
    esac
    return
  fi

  if (( SETTINGS )); then
    case "$EV" in
      UP|KEY:k)   (( SET_ROW > 0 )) && SET_ROW=$((SET_ROW - 1)) || SET_ROW=2 ;;
      DOWN|KEY:j) (( SET_ROW < 2 )) && SET_ROW=$((SET_ROW + 1)) || SET_ROW=0 ;;
      LEFT|KEY:h) change_setting -1 ;;
      RIGHT|KEY:l|TAB|ENTER) change_setting 1 ;;
      KEY:s|ESC)  SETTINGS=0 ;;
      EOF|CTRLC)  return 1 ;;
      KEY:Q)      return 1 ;;
    esac
    return 0
  fi

  case "$EV" in
    RESIZE) refresh_size; return 0 ;;
    NONE) return 0 ;;
    EOF|CTRLC) return 1 ;;
    KEY:q) return 1 ;;
    ESC) HELP=0; SETTINGS=0 ;;
    UP|KEY:k) move_sel -1 ;;
    DOWN|KEY:j) move_sel 1 ;;
    PGUP) move_sel -8 ;;
    PGDN) move_sel 8 ;;
    HOME|KEY:g) SEL=0 ;;
    END|KEY:G) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
    ENTER|KEY:o) launch_selected ;;
    KEY:/) SEARCHING=1 ;;
    KEY:s) SETTINGS=1; HELP=0 ;;
    KEY:\?) HELP=$((!HELP)); (( HELP )) && SETTINGS=0 ;;
    KEY:r)
      toast "rescanning tools…" "$YE"
      render
      load_tools; build_list
      toast "tools rescanned" "$GR"
      ;;
    KEY:Q) return 1 ;;
    MOUSE:*) handle_mouse "${EV#MOUSE:}" ;;
  esac
  return 0
}

# --- Interactive loop -------------------------------------------------------
run_tui() {
  shopt -s checkwinsize 2>/dev/null
  load_settings
  detect_colors
  make_blanks
  refresh_size
  build_list

  case "${OSTYPE:-$(uname -s 2>/dev/null)}" in
    darwin*) OSN="macOS" ;;
    msys* | cygwin* | win32) OSN="Windows" ;;
    linux*) OSN="Linux" ;;
    *) OSN="$(uname -s 2>/dev/null || echo Unix)" ;;
  esac
  OS_NAME="$OSN"
  local shell_base="${SHELL:-}"
  shell_base="${shell_base##*/}"
  SHELL_NAME="${shell_base:-bash}"

  init_term
  trap 'restore_term' EXIT
  trap 'restore_term; exit 130' INT TERM HUP
  printf '\e[2J\e[H'

  while :; do
    render
    read_ev || break
    handle_ev || break
  done

  restore_term
  printf '\n  %sBye — happy building.%s\n\n' "$A" "$R"
}

# --- Entry ------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    list | ls) cmd_list; exit 0 ;;
    help | -h | --help) usage; exit 0 ;;
    "") if [[ -t 0 && -t 1 ]]; then
          run_tui
          exit 0
        fi
        usage
        cmd_list
        exit 0
        ;;
  esac
  run_tool "$@"
  exit $?
fi
