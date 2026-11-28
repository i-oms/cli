#!/usr/bin/env bash
# ============================================================================
#  AGENT LAUNCHER  v2.0
#  Install / open / manage free & paid CLI coding agents from one screen.
#
#  Design notes (per modern TUI practice — lazygit, btop, k9s, Charm apps):
#    · persistent header / content / footer, nothing jumps around
#    · alternate screen, cursor hidden, single buffered repaint (no flicker)
#    · semantic color: green = ready, yellow = action needed, magenta = paid
#    · no painted background, so light and dark terminal themes both work
#    · mouse and keyboard are equal citizens; 3-5 core keys always on screen
#    · catalog is grouped behind filter tabs, details shown on demand
#
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  filter
#         Enter      open (installs first if needed)
#         i install  o open      r refresh      / search
#         ? help     s settings  q quit      PgUp PgDn
#  Mouse  click row = select · click again = open · wheel = scroll
#         click a filter tab = switch
#  Config agents.conf (catalog) · settings.conf (UI prefs, saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || { echo "Agent Launcher needs bash."; exit 1; }

VERSION="2.0"
SELF="${BASH_SOURCE[0]}"

# macOS ships /bin/bash 3.2, which rejects fractional read timeouts. Whole
# seconds are fine there: an escape sequence arrives in one write, so only a
# bare Esc ever waits for the timeout.
if (( BASH_VERSINFO[0] >= 4 )); then READ_TMO=0.04; else READ_TMO=1; fi

# --- Tool Registry ----------------------------------------------------------
# id|display|category|npm_package|binary|description|auth_note
# category: free | paid
TOOLS=(
"opencode|OpenCode|free|opencode-ai|opencode|Open-source, multi-model terminal agent. Works with any provider.|Free + BYO API key"
"gemini|Gemini CLI|free|@google/gemini-cli|gemini|Google's official terminal agent with a generous free tier.|Free Google account"
"qwen|Qwen Code|free|@qwen-code/qwen-code|qwen|Alibaba's Qwen agent, a fork of Gemini CLI with high free limits.|Free + Qwen account"
"codex-free|Muse (Free)|free|@openai/codex|codex|OpenAI's terminal agent, free tier with a ChatGPT login.|ChatGPT account"
"crush|Crush|free|@charmbracelet/crush|crush|Charm's sleek, fast terminal agent.|Free + BYO key"
"aider|Aider|free|aider-chat|aider|Pair-programming in the terminal, git aware.|Free + BYO key (pip)"
"pi|Pi Coding Agent|free|@textcortex/pi|pi|Open-source agent from TextCortex.|Free + BYO key"
"freebuff|FreeBuff|free|freebuff|freebuff|Community free agent launcher / buff-style helper.|Free"
"amazonq|Amazon Q Developer|free|@aws/amazon-q-developer-cli|q|AWS agent, free tier for builders.|AWS Builder ID"
"claude|Claude Code|paid|@anthropic-ai/claude-code|claude|Anthropic's flagship coding agent. Best for large refactors.|Claude Pro / Max / API"
"codex|Muse (Pro)|paid|@openai/codex|codex|OpenAI agent for Plus / Pro / Team users.|ChatGPT Plus / Pro"
"copilot|GitHub Copilot CLI|paid|@github/copilot|copilot|GitHub's agent in your terminal.|Copilot Pro / Business"
"cursor|Cursor Agent|paid|@cursor-ai/cursor-agent|cursor-agent|Cursor's agent, now in the terminal.|Cursor subscription"
"kilocode|Kilo Code CLI|paid|@kilocode/cli|kilocode|VS Code agent, now as a CLI. Pay per use.|Kilo Code account"
"factory|Factory CLI|paid|@factory-ai/factory|factory|Factory (formerly Droid) autonomous agent.|Factory subscription"
"codebuff|Codebuff|paid|codebuff|codebuff|Fast agent built for codebase context.|Codebuff credits"
)

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
CATALOG_FILE="${SCRIPT_DIR}/agents.conf"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# The catalog lives in agents.conf next to this script so it can be edited
# without touching bash. The TOOLS list above is the fallback for a lone script.
load_catalog() {
  local -a builtin=("${TOOLS[@]}") fromfile=()
  local f=$CATALOG_FILE line pipes
  if [[ -r $f ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line%$'\r'}
      line=${line#"${line%%[![:space:]]*}"}
      [[ -z $line || $line == \#* ]] && continue
      pipes=${line//[^|]/}
      (( ${#pipes} >= 6 )) || continue
      fromfile+=("$line")
    done <"$f"
  fi
  if (( ${#fromfile[@]} )); then TOOLS=("${fromfile[@]}"); else TOOLS=("${builtin[@]}"); fi
}
load_catalog

command_exists() { command -v "$1" >/dev/null 2>&1; }
has_npm()  { command_exists npm;  }
has_pipx() { command_exists pipx; }

# --- Palette ----------------------------------------------------------------
# Truecolor when available, then 256-color, then 16-color. Never paint a
# background so the user's terminal theme shows through.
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
    A=$'\e[38;2;122;162;247m'                      # accent blue
    A2=$'\e[38;2;187;154;247m'                     # accent violet
    CY=$'\e[38;2;125;207;255m'                     # cyan
    GR=$'\e[38;2;158;206;106m'                     # green (ready)
    YE=$'\e[38;2;224;175;104m'                     # yellow (needs action)
    RE=$'\e[38;2;247;118;142m'                     # red
    DI=$'\e[38;2;110;119;158m'                     # dim
    TX=$'\e[38;2;200;208;240m'                     # body text
    MU=$'\e[38;2;154;165;206m'                     # muted
    RU=$'\e[38;2;60;68;100m'                       # rules
    SB=$'\e[48;2;39;44;66m'                        # selection bg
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

# Accent overrides the blue defaults above; TITLEG follows the accent.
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
  TITLEG=$(grad "AGENT LAUNCHER" $g1 $g2)
}

# Horizontal gradient string used for the wordmark.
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

# --- Small text helpers -----------------------------------------------------
# Every drawing helper writes into a variable instead of printing. A full
# repaint must not spawn subshells: on Windows/MSYS each fork costs ~10ms.
BLANKS=""
make_blanks() { printf -v BLANKS '%*s' 600 ''; }

spaces_to() { # var width
  local n=$2; (( n < 0 )) && n=0; (( n > 600 )) && n=600
  printf -v "$1" '%s' "${BLANKS:0:$n}"
}

rule_to() { # var width
  local n=$2 _s; (( n < 0 )) && n=0; (( n > 600 )) && n=600
  _s="${BLANKS:0:$n}"
  printf -v "$1" '%s' "${_s// /─}"
}

fit_to() { # var text width : truncate with an ellipsis, then pad to width
  local s="$2" w=$3
  (( w < 1 )) && { printf -v "$1" '%s' ''; return; }
  (( ${#s} > w )) && s="${s:0:$((w - 1))}…"
  printf -v "$1" '%s%s' "$s" "${BLANKS:0:$((w - ${#s}))}"
}

clip_to() { # var colored_text width : clip to display width, keep escape codes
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

strip_to() { # var colored_text : plain text without escape codes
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

# --- State ------------------------------------------------------------------
MODE="all"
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
NINST=0

F_IDX=(); F_ID=(); F_NAME=(); F_CAT=(); F_PKG=(); F_BIN=(); F_DESC=(); F_AUTH=(); F_STATUS=()
INSTALLED=()
DL=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
L=()

toast() { TOAST="${1:-}"; TOASTC="${2:-$MU}"; }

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

refresh_size() {
  local sz
  sz=$(stty size 2>/dev/null)
  if [[ -n $sz ]]; then ROWS=${sz%% *}; COLS=${sz##* }; fi
  [[ $ROWS =~ ^[0-9]+$ ]] || ROWS=24
  [[ $COLS =~ ^[0-9]+$ ]] || COLS=80
}

# Cached size: the loop must not fork just to learn the window shape.
get_size() {
  (( COLS < 1 )) && COLS=80
  (( ROWS < 1 )) && ROWS=24
}

# --- Catalog / install detection -------------------------------------------
detect_installed() {
  local npmout=""
  if has_npm; then
    npmout=$(npm ls -g --depth=0 --parseable 2>/dev/null)
    npmout=$(printf '%s\n' "$npmout" | tr '\\' '/')
    npmout+=$'\n'
  fi
  INSTALLED=()
  local t id name cat pkg bin desc auth ins
  for t in "${TOOLS[@]}"; do
    IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
    ins=0
    if command_exists "$bin"; then
      ins=1
    elif [[ -n $npmout && $npmout == *"/${pkg}"$'\n'* ]]; then
      ins=1
    fi
    INSTALLED+=("$ins")
  done
}

build_list() {
  F_IDX=(); F_ID=(); F_NAME=(); F_CAT=(); F_PKG=(); F_BIN=(); F_DESC=(); F_AUTH=(); F_STATUS=()
  CNT_ALL=0; CNT_FREE=0; CNT_PAID=0; CNT_INS=0; NINST=0
  local i=0 t id name cat pkg bin desc auth ins q hay nocase=0
  # Bash 3.2 has no lowercase expansion; nocasematch gives the same
  # case-insensitive search and is restored right after the loop.
  q=$QUERY
  shopt -q nocasematch || { shopt -s nocasematch; nocase=1; }
  for t in "${TOOLS[@]}"; do
    IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
    ins=${INSTALLED[$i]:-0}
    CNT_ALL=$((CNT_ALL + 1))
    if (( ins )); then CNT_INS=$((CNT_INS + 1)); NINST=$((NINST + 1)); fi
    if [[ $cat == "free" ]]; then CNT_FREE=$((CNT_FREE + 1)); else CNT_PAID=$((CNT_PAID + 1)); fi
    i=$((i + 1))

    case "$MODE" in
      free)      [[ $cat == "free" ]] || continue ;;
      paid)      [[ $cat == "paid" ]] || continue ;;
      installed) (( ins )) || continue ;;
    esac
    if [[ -n $q ]]; then
      hay="${name} ${desc} ${auth} ${id} ${pkg}"
      [[ $hay == *"$q"* ]] || continue
    fi
    F_IDX+=("$((i - 1))"); F_ID+=("$id"); F_NAME+=("$name"); F_CAT+=("$cat")
    F_PKG+=("$pkg"); F_BIN+=("$bin"); F_DESC+=("$desc"); F_AUTH+=("$auth"); F_STATUS+=("$ins")
  done
  (( nocase )) && shopt -u nocasematch
  COUNT=${#F_NAME[@]}
  if (( COUNT == 0 )); then SEL=0; OFF=0
  else
    (( SEL >= COUNT )) && SEL=$((COUNT - 1))
    (( SEL < 0 )) && SEL=0
  fi
}

# --- Rendering --------------------------------------------------------------
LR=""
list_row() { # index in filtered list -> LR is exactly $NAMEW+15 display cells
  local i=$1
  local name="${F_NAME[$i]}" cat="${F_CAT[$i]}" ins="${F_STATUS[$i]}"
  local sel=0; (( i == SEL )) && sel=1
  local nm st status sc dotc dot
  fit_to nm "$name" "$NAMEW"
  if (( ins )); then status="installed"; sc=$GR; else status="install"; sc=$DI; fi
  printf -v st '%*s' 10 "$status"
  dot="●"; dotc=$CY; [[ $cat == "paid" ]] && dotc=$A2
  if (( sel )); then
    LR="${SB}${A}▌${R}${SB} ${dotc}${dot}${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
  else
    LR="  ${dotc}${dot}${R} ${TX}${nm}${R} ${sc}${st}${R}"
  fi
}

det_field() { # label value : one aligned key/value row in the detail panel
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
  local idx=${F_IDX[$SEL]} id name cat pkg bin desc auth _r line word
  IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
  DL+=("${B}${A}${name}${R}")
  rule_to _r "$DET_W"
  DL+=("${RU}${_r}${R}")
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
  det_field category "$cat"
  det_field auth "$auth"
  det_field package "$pkg"
  det_field binary "$bin"
  local lbl
  printf -v lbl '%-9s' "state"
  if [[ ${F_STATUS[$SEL]} == 1 ]]; then
    DL+=("${DI}${lbl}${R}${GR}● installed${R}")
  else
    DL+=("${DI}${lbl}${R}${YE}○ not installed${R}")
  fi
  DL+=("")
  if [[ ${F_STATUS[$SEL]} == 1 ]]; then
    DL+=("${GR}●${R}${TX} ready${R}  ${DI}·${R}  ${B}Enter${R}${DI} to launch${R}")
  else
    DL+=("${YE}○${R}${TX} install${R}  ${DI}·${R}  ${B}Enter${R}${DI} to get + open${R}")
  fi
}

# Filter tabs, shared by both layouts. Sets TB (colored), TBP (plain),
# TAB_HITS and leaves the caller to place the row.
# While typing a search the prompt owns the whole row, so the query can never
# be squeezed out by the tabs. Long queries keep their tail and the cursor.
search_bar() { # cols -> S_BAR
  local cols=$1 q=$QUERY plain="  / ${QUERY}▏"
  if (( ${#plain} >= cols )); then
    local keep=$((cols - 6))
    (( keep < 1 )) && keep=1
    q="${QUERY: -keep}"
    plain="  / …${q}▏"
    S_BAR="  ${A}/${R} ${DI}…${R}${TX}${q}${R}${A}▏${R}"
  else
    S_BAR="  ${A}/${R} ${TX}${QUERY}${R}${A}▏${R}"
  fi
  (( ${#plain} > cols )) && S_BAR="${S_BAR:0:cols}"
}

build_tabs() {
  local -a full=(ALL FREE PAID INSTALLED) abbr=(ALL FREE PAID INST) mmode=(all free paid installed)
  local -a mcnt=("$CNT_ALL" "$CNT_FREE" "$CNT_PAID" "$CNT_INS")
  local style=counts i=0 label x=2
  # Try roomy labels first, then abbreviations, then labels alone, so the tab
  # row never overflows a narrow compact terminal.
  for style in counts abbr bare; do
    TB="  "; TBP="  "; TAB_HITS=(); x=2
    for i in 0 1 2 3; do
      case $style in
        counts) label=" ${full[$i]} ${mcnt[$i]} " ;;
        abbr)   label=" ${abbr[$i]} ${mcnt[$i]} " ;;
        *)      label=" ${abbr[$i]} " ;;
      esac
      TBP+="$label"
      if [[ $MODE == "${mmode[$i]}" ]]; then
        TB+="${TABBG}${TABFG}${B}${label}${R}"
      else
        TB+="${DI}${label}${R}"
      fi
      TAB_HITS+=("$((x + 1)):$((x + ${#label})):${mmode[$i]}")
      x=$((x + ${#label}))
      if (( i < 3 )); then TB+=" "; TBP+=" "; x=$((x + 1)); fi
    done
    (( ${#TBP} <= COLS - 14 )) && return 0
  done
}

# One line per agent: no detail pane, no subtitle. Used on terminals that
# cannot host the two-pane layout, and when the user forces it.
render_compact() {
  get_size
  local cols=$COLS rows=$ROWS
  L=()
  if (( cols < 40 || rows < 8 )); then
    L+=("")
    L+=("  ${YE}Terminal too small${R} — compact mode needs 40×8 (now ${cols}×${rows}).")
    while (( ${#L[@]} < rows )); do L+=(""); done
    draw_frame
    return
  fi

  local _r _s
  spread_to _s "  ${TITLEG}${R}  ${DI}v${VERSION}${R}" "  AGENT LAUNCHER  v${VERSION}" \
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
    TAB_HITS=()
    search_bar "$cols"
    L+=("$S_BAR")
  else
    build_tabs
    local first last tailc tailp
    if (( COUNT == 0 )); then first=0; last=0
    else
      first=$((OFF + 1))
      last=$((OFF + vis)); (( last > COUNT )) && last=$COUNT
    fi
    tailp=" ${first}-${last} / ${COUNT} "
    tailc="${DI}${tailp}${R}"
    spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
    L+=("$_s")
  fi
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  LIST_TOP=5; LIST_BOTTOM=$((rows - 2))
  local k fi name cat ins nm st sc tier tierc dot dotc namew
  namew=$((cols - 21)); (( namew < 8 )) && namew=8
  for ((k = 0; k < vis; k++)); do
    fi=$((OFF + k))
    if (( fi >= COUNT )); then spaces_to _s "$cols"; L+=("$_s"); continue; fi
    name="${F_NAME[$fi]}"; cat="${F_CAT[$fi]}"; ins="${F_STATUS[$fi]}"
    fit_to nm "$name" "$namew"
    if (( ins )); then st="installed"; sc=$GR; else st="install"; sc=$DI; fi
    printf -v st '%*s' 10 "$st"
    tier="$cat"; tierc=$CY; [[ $cat == paid ]] && tierc=$A2
    dot="●"; dotc=$CY; [[ $cat == paid ]] && dotc=$A2
    if (( fi == SEL )); then
      L+=("${SB}${A}▌${R}${SB} ${dotc}${dot}${R}${SB} ${B}${TX}${nm}${R}${SB} ${tierc}${tier}${R}${SB} ${sc}${st}${R}")
    else
      L+=("  ${dotc}${dot}${R} ${TX}${nm}${R} ${tierc}${tier}${R} ${sc}${st}${R}")
    fi
  done

  rule_to _r "$cols"; L+=("${RU}${_r}${R}")
  local keys kp
  if (( cols >= 72 )); then
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}i${R}${DI} install  ${R}${B}/${R}${DI} find  ${R}${B}s${R}${DI} settings  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
    kp="  ↑↓ move  ⏎ open  i install  / find  s settings  ? help  q quit"
  else
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help${R}"
    kp="  ↑↓ move  ⏎ open  / find  ? help"
  fi
  local rinf="" rinfp=""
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
  local cols=$COLS rows=$ROWS
  L=()
  local compact=0
  [[ $DENSITY == compact ]] && compact=1
  [[ $DENSITY == auto ]] && (( cols < 64 || rows < 16 )) && compact=1
  if (( compact )); then render_compact; return; fi
  if (( cols < 64 || rows < 16 )); then
    L+=("")
    L+=("  ${YE}Terminal too small${R} — this UI needs at least 64×16 (now ${cols}×${rows}).")
    while (( ${#L[@]} < rows )); do L+=(""); done
    draw_frame
    return
  fi

  local lw=$((cols * 46 / 100))
  (( lw < 36 )) && lw=36
  (( lw > cols - 26 )) && lw=$((cols - 26))
  local rw=$((cols - lw - 1))
  NAMEW=$((lw - 15))
  (( NAMEW < 10 )) && NAMEW=10
  DET_W=$((rw - 1))

  # 1 header ---------------------------------------------------------------
  local _r _s
  spread_to _s "  ${TITLEG}${R}  ${DI}v${VERSION}${R}" "  AGENT LAUNCHER  v${VERSION}" \
    "${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${OS_NAME} · ${SHELL_NAME}" "$cols"
  L+=("$_s")
  local sub="free & paid CLI coding agents  ·  install, open, manage"
  local rp2="node ${NODE_VER}  ·  npm ${NPM_VER}"
  spread_to _s "  ${DI}${sub}${R}" "  ${sub}" "${DI}${rp2}${R}" "$rp2" "$cols"
  L+=("$_s")
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  # 2 filter tabs ----------------------------------------------------------
  local content_end=$((rows - 3))
  TAB_Y=4; LIST_TOP=6; LIST_BOTTOM=$content_end
  local vis=$((content_end - 6 + 1))
  (( vis < 1 )) && vis=1
  # Keep the selection inside the viewport before anything reads the range.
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
      first=$((OFF + 1))
      last=$((OFF + vis)); (( last > COUNT )) && last=$COUNT
    fi
    tailp=" ${first}-${last} / ${COUNT} "
    tailc="${DI}${tailp}${R}"
    spread_to _s "$TB" "$TBP" "$tailc" "$tailp" "$cols"
    L+=("$_s")
  fi
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")

  # 3 content --------------------------------------------------------------
  build_details
  local k fi right
  for ((k = 0; k < vis; k++)); do
    fi=$((OFF + k))
    if (( fi < COUNT )); then
      list_row "$fi"
    else
      spaces_to LR "$lw"
    fi
    right="${DL[$k]:-}"
    (( ${#right} > DET_W )) && clip_to right "$right" "$DET_W"
    L+=("${LR}${RU}│${R}${right}")
  done

  # 4 footer ---------------------------------------------------------------
  rule_to _r "$cols"; L+=("${RU}${_r}${R}")
  local keys
  if (( cols >= 108 )); then
    keys="  ${B}↑↓${R}${DI} move   ${R}${B}←→${R}${DI} filter   ${R}${B}Enter${R}${DI} open   ${R}${B}i${R}${DI} install   ${R}${B}o${R}${DI} open   ${R}${B}/${R}${DI} search   ${R}${B}r${R}${DI} refresh   ${R}${B}?${R}${DI} help   ${R}${B}q${R}${DI} quit${R}"
  else
    keys="  ${B}↑↓${R}${DI} move  ${R}${B}⏎${R}${DI} open  ${R}${B}i${R}${DI} install  ${R}${B}/${R}${DI} find  ${R}${B}?${R}${DI} help  ${R}${B}q${R}${DI} quit${R}"
  fi
  L+=("$keys")
  local status statusp
  if [[ -n $TOAST ]]; then
    status="${TOASTC}  ${TOAST}${R}"
    statusp="  ${TOAST}"
  elif (( cols >= 106 )); then
    status="  ${DI}${CY}●${R}${DI} free  ${R}${A2}●${R}${DI} paid  ·  ${GR}●${R}${DI} installed  ·  click a row to select, click again to open${R}"
    statusp="  ● free  ● paid  ·  ● installed  ·  click a row to select, click again to open"
  else
    status="  ${CY}●${R}${DI} free  ${R}${A2}●${R}${DI} paid  ·  ${GR}●${R}${DI} installed${R}"
    statusp="  ● free  ● paid  ·  ● installed"
  fi
  local rinf="${DI}${COUNT} shown  ·  ${NINST} installed${R}"
  local rinfp="${COUNT} shown  ·  ${NINST} installed"
  # If the left text leaves no comfortable gap, drop the right-hand counters
  # rather than letting the two run together.
  if (( cols - ${#statusp} - ${#rinfp} < 4 )); then rinf=""; rinfp=""; fi
  spread_to _s "$status" "$statusp" "$rinf" "$rinfp" "$cols"
  L+=("$_s")

  while (( ${#L[@]} < rows )); do L+=(""); done
  draw_frame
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
    "${B}g${R} / ${B}G${R}          first / last agent"
    "${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch filter tab"
    "${B}Enter${R}          open, or install then open"
    "${B}i${R}              install selected agent"
    "${B}o${R}              open selected agent"
    "${B}/${R}              search the catalog"
    "${B}s${R}              settings (accent, colors, layout)"
    "${B}r${R}              refresh installed status"
    "${B}?${R}              toggle this help"
    "${B}q${R}              quit"
    ""
    "${DI}mouse${R}          click to select · click again to open"
    "${DI}               wheel to scroll · click tabs to filter"
    ""
  )
  local w=0 l plain n i line pad pad2 rg
  # Short terminals cannot fit the spaced-out list: fall back to a compact
  # one (no blank separators) so the box never spills past the last row.
  local -a body=("${hl[@]}")
  if (( ${#body[@]} + 3 > ROWS )); then
    local -a compact=()
    for l in "${body[@]}"; do [[ -n $l ]] && compact+=("$l"); done
    body=("${compact[@]}")
  fi
  # Even compact can be too tall on an 8-15 row terminal: truncate, don't spill.
  if (( ${#body[@]} + 3 > ROWS )); then
    local lim=$((ROWS - 3)) i2
    (( lim < 2 )) && lim=2
    local -a short=()
    for ((i2 = 0; i2 < lim - 1 && i2 < ${#body[@]}; i2++)); do short+=("${body[$i2]}"); done
    short+=("${DI}…${R}")
    body=("${short[@]}")
  fi
  for l in "${body[@]}"; do
    strip_to plain "$l"
    n=${#plain}
    (( n > w )) && w=$n
  done
  w=$((w + 6))
  (( w > COLS - 4 )) && w=$((COLS - 4))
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
    pad2=$((w - 4 - ${#plain}))
    (( pad2 < 0 )) && pad2=0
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
    mk=" "
    lbl="${DI}"
    if (( i == SET_ROW )); then mk="${A}▌${R}"; lbl="${B}${TX}"; fi
    spaces_to pad $((9 - ${#labels[$i]}))
    body+=("${mk}${lbl}${labels[$i]}${R}${pad} ${DI}◀${R} ${A}${vals[$i]}${R} ${DI}▶${R}")
  done
  body+=("${DI}←→ change   ·   Esc close${R}")

  local w=0 l n
  for l in "${body[@]}"; do
    strip_to plain "$l"
    n=${#plain}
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
UI_ACTIVE=0
TTY_STATE=""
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
  if (( rc > 128 )); then EV=RESIZE; return 0; fi  # interrupted (e.g. window resize)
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

set_mode() {
  MODE="$1"; SEL=0; OFF=0
  build_list
}

cycle_mode() {
  local -a order=(all free paid installed) i
  local cur=0
  for i in 0 1 2 3; do [[ $MODE == "${order[$i]}" ]] && cur=$i; done
  cur=$(( (cur + $1 + 4) % 4 ))
  set_mode "${order[$cur]}"
}

activate_selected() {
  (( COUNT == 0 )) && { toast "nothing selected" "$YE"; return; }
  local idx=${F_IDX[$SEL]}
  if [[ ${INSTALLED[$idx]:-0} == 1 ]]; then do_open "$idx"; else do_install "$idx"; fi
}

do_install() {
  local idx=$1
  local id name cat pkg bin desc auth
  IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
  restore_term; printf '\n\n'
  printf '  Installing %s  %s\n' "$name" "${DI}(package: $pkg)${R}"
  printf '  %s\n\n' "──────────────────────────────────────────────"
  local ok=0
  if [[ $id == "aider" ]]; then
    if has_pipx; then pipx install aider-chat && ok=1
    elif command_exists pip3; then pip3 install --user aider-chat && ok=1
    fi
  fi
  if (( !ok )) && [[ $id != "aider" ]]; then
    if has_npm; then
      npm install -g "$pkg" && ok=1
      if (( !ok )); then
        printf '\n  npm could not write globally — retrying with sudo...\n'
        sudo npm install -g "$pkg" && ok=1
      fi
    fi
  fi
  printf '\n'
  if (( ok )); then printf '  %s✔ %s installed.%s\n' "$GR" "$name" "$R"
  else printf '  %s✖ Install failed.%s Check npm / network and try again.\n' "$RE" "$R"; fi
  printf '\n  %sPress Enter to return to Agent Launcher…%s' "$DI" "$R"
  read -r _ || true

  init_term
  toast "refreshing…" "$YE"
  render
  detect_installed
  build_list
  if (( ok )); then toast "$name installed — press Enter to launch" "$GR"
  else toast "install of $name failed" "$RE"; fi
}

do_open() {
  local idx=$1
  local id name cat pkg bin desc auth
  IFS='|' read -r id name cat pkg bin desc auth <<<"${TOOLS[$idx]}"
  if [[ ${INSTALLED[$idx]:-0} != 1 ]]; then
    toast "$name is not installed — press i to install" "$YE"
    return
  fi
  restore_term; printf '\n\n'
  printf '  %sLaunching %s%s  %s(%s)%s\n' "$GR" "$B$name$R" "$R" "$DI" "$bin" "$R"
  printf '  %s\n\n' "──────────────────────────────────────────────"
  sleep 0.3
  "$bin"
  local rc=$?
  printf '\n\n  %s exited (code %s).\n' "$name" "$rc"
  printf '  %sPress Enter to return to Agent Launcher…%s' "$DI" "$R"
  read -r _ || true
  init_term
  toast "$name closed" "$MU"
}

handle_mouse() {
  (( SETTINGS )) && return
  local b x y act
  local s="$1"
  act="${s: -1}"; s="${s%?}"
  IFS=';' read -r b x y <<<"$s"
  [[ $b =~ ^[0-9]+$ ]] || return
  # wheel (bit 6 set)
  if (( b >= 64 )); then
    if (( b == 64 )); then move_sel -3; elif (( b == 65 )); then move_sel 3; fi
    return
  fi
  (( b & 32 )) && return              # motion: ignore
  (( (b & 3) != 0 )) && return         # left button only
  [[ $act == "M" ]] || return         # press only
  local h
  for h in "${TAB_HITS[@]}"; do
    local hs=${h%%:*} rest=${h#*:}
    local he=${rest%%:*} hm=${rest#*:}
    if (( y == TAB_Y && x >= hs && x <= he )); then set_mode "$hm"; return; fi
  done
  if (( y >= LIST_TOP && y <= LIST_BOTTOM )); then
    local idx=$((OFF + y - LIST_TOP))
    if (( idx < COUNT )); then
      if (( idx == SEL )); then activate_selected; else SEL=$idx; fi
    fi
  fi
}

handle_ev() {
  EV="${1:-$EV}"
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
    LEFT|KEY:h) cycle_mode -1 ;;
    RIGHT|KEY:l|TAB) cycle_mode 1 ;;
    SHIFTTAB) cycle_mode -1 ;;
    ENTER|KEY:o) activate_selected ;;
    KEY:i) (( COUNT > 0 )) && do_install "${F_IDX[$SEL]}" ;;
    KEY:r)
      toast "refreshing installed status…" "$YE"
      render
      detect_installed; build_list
      toast "status refreshed" "$GR"
      ;;
    KEY:/) SEARCHING=1 ;;
    KEY:s) SETTINGS=1; HELP=0 ;;
    KEY:\?) HELP=$((!HELP)); (( HELP )) && SETTINGS=0 ;;
    KEY:Q) return 1 ;;
    MOUSE:*) handle_mouse "${EV#MOUSE:}" ;;
  esac
  return 0
}

# --- Non-interactive fallback ----------------------------------------------
print_plain() {
  make_blanks
  local t id name cat pkg bin desc auth ins mark
  printf '\n  %s %s\n' "AGENT LAUNCHER" "v$VERSION"
  printf '  %s\n\n' "install / open CLI coding agents"
  printf '  %-20s %-7s %-12s %s\n' "AGENT" "TIER" "STATE" "PACKAGE"
  local _r; rule_to _r 62; printf '  %s\n' "$_r"
  for t in "${TOOLS[@]}"; do
    IFS='|' read -r id name cat pkg bin desc auth <<<"$t"
    ins=0; command_exists "$bin" && ins=1
    if (( ins )); then mark="installed"; else mark="not installed"; fi
    printf '  %-20s %-7s %-14s %s\n' "$name" "$cat" "$mark" "$pkg"
  done
  printf '\n  %s\n' "Run ./cli.sh agents in a terminal for the full interactive UI."
  printf '  %s\n\n' "Non-interactive mode: showing status only."
}

usage() {
  sed -n '5,20p' "$SELF" | sed 's/^# \{0,1\}//'
}

# --- Main -------------------------------------------------------------------
main() {
  shopt -s checkwinsize 2>/dev/null
  load_settings
  detect_colors
  make_blanks
  refresh_size

  case "${OSTYPE:-$(uname -s 2>/dev/null)}" in
    darwin*) OSN="macOS" ;;
    msys* | cygwin* | win32) OSN="Windows" ;;
    linux*) OSN="Linux" ;;
    *) OSN="$(uname -s 2>/dev/null || echo Unix)" ;;
  esac
  OS_NAME="$OSN"
  shell_base="${SHELL##*/}"
  SHELL_NAME="${shell_base:-bash}"
  NODE_VER=$(node -v 2>/dev/null); NODE_VER="${NODE_VER#v}"; NODE_VER="${NODE_VER:-none}"
  NPM_VER=$(npm -v 2>/dev/null); NPM_VER="${NPM_VER:-none}"
  INSTALLED=()
  local i
  for ((i = 0; i < ${#TOOLS[@]}; i++)); do INSTALLED+=(0); done
  build_list

  init_term
  refresh_size
  trap 'restore_term' EXIT
  trap 'restore_term; exit 130' INT TERM HUP
  printf '\e[2J\e[H'

  toast "scanning installed agents…" "$YE"
  render
  detect_installed
  build_list
  toast "" ""

  while :; do
    render
    read_ev || break
    handle_ev || break
  done

  restore_term
  printf '\n  %sBye — happy coding.%s\n\n' "$A" "$R"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    -h | --help) usage; exit 0 ;;
    -l | --list) load_settings; detect_colors; print_plain; exit 0 ;;
  esac
  if [[ ! -t 0 || ! -t 1 ]]; then
    load_settings; detect_colors; print_plain; exit 0
  fi
  main
fi
