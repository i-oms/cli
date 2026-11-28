#!/usr/bin/env bash
# ============================================================================
#  CLI TOOLBOX — bootstrap installer
#
#  One command, no manual clone:
#    curl -fsSL https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh | bash
#
#  Prefer to read it first:
#    curl -fsSLO https://raw.githubusercontent.com/i-oms/cli/main/bootstrap.sh
#    less bootstrap.sh && bash bootstrap.sh
#
#  It keeps the toolbox in --dir (default ~/.local/share/cli-toolbox), then
#  runs `cli.sh install` to put a `toolbox` command on PATH. git is used when
#  present, so `toolbox update` works afterwards; without git it downloads the
#  release tarball instead, which cannot self-update.
#
#  Options
#    --dir DIR      where the toolbox lives (default ~/.local/share/cli-toolbox)
#    --name NAME    command name to create (default: toolbox)
#    --bin DIR      where to write that command (default: first PATH dir)
#    --ref REF      branch or tag to install (default: main)
#    --no-install   fetch only, add no command
#    -h, --help     this help
#
#  Environment: TOOLBOX_DIR, TOOLBOX_REF, TOOLBOX_REPO (git URL) and
#  TOOLBOX_TARBALL (archive base URL) override the defaults.
# ============================================================================
set -uo pipefail

REPO_SLUG="i-oms/cli"
DEFAULT_REF="main"
DEFAULT_DIR="${HOME:-/tmp}/.local/share/cli-toolbox"

DIR=${TOOLBOX_DIR:-$DEFAULT_DIR}
REF=${TOOLBOX_REF:-$DEFAULT_REF}
NAME=""
BIN=""
DO_INSTALL=1

say() { printf '%s\n' "$*"; }
err() { printf 'bootstrap: %s\n' "$*" >&2; }

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [--dir DIR] [--name NAME] [--bin DIR] [--ref REF] [--no-install]

  Fetches the CLI Toolbox (git clone --depth 1 when git is available, the
  release tarball otherwise) and runs `cli.sh install` so `toolbox` works from
  any directory.

  --dir DIR      where the toolbox lives (default ~/.local/share/cli-toolbox)
  --name NAME    command name to create (default: toolbox)
  --bin DIR      where to write that command (default: first PATH dir)
  --ref REF      branch or tag to install (default: main)
  --no-install   fetch only, add no command
  -h, --help     this help
EOF
}

while (( $# )); do
  case $1 in
    --dir) shift; DIR=${1:-}; [[ -n $DIR ]] || { err "--dir needs a value"; exit 2; } ;;
    --name) shift; NAME=${1:-}; [[ -n $NAME ]] || { err "--name needs a value"; exit 2; } ;;
    --bin) shift; BIN=${1:-}; [[ -n $BIN ]] || { err "--bin needs a value"; exit 2; } ;;
    --ref) shift; REF=${1:-}; [[ -n $REF ]] || { err "--ref needs a value"; exit 2; } ;;
    --no-install) DO_INSTALL=0 ;;
    -h | --help) usage; exit 0 ;;
    *) err "unknown option \"$1\" (try --help)"; exit 2 ;;
  esac
  shift
done

# Forward the optional install flags. Kept as branches (not an array) because
# an empty "${arr[@]}" is an error under set -u on macOS's bash 3.2.
add_command() { # script
  local c=$1 runner=""
  [[ -x $c ]] || runner="bash"
  if [[ -n $NAME && -n $BIN ]]; then $runner "$c" install --name "$NAME" --bin "$BIN"
  elif [[ -n $NAME ]]; then $runner "$c" install --name "$NAME"
  elif [[ -n $BIN ]]; then $runner "$c" install --bin "$BIN"
  else $runner "$c" install
  fi
}

if [[ -e $DIR && ! -f $DIR/cli.sh ]]; then
  err "$DIR already exists and is not a toolbox; remove it or pass --dir"
  exit 1
fi

if [[ -f $DIR/cli.sh ]]; then
  say "  Toolbox already present in $DIR"
  if (( DO_INSTALL )); then
    add_command "$DIR/cli.sh" || exit 1
  fi
  if [[ $REF != "$DEFAULT_REF" ]]; then
    say "  Switch it to $REF: $DIR/cli.sh update $REF"
  else
    say "  New versions: $DIR/cli.sh update"
  fi
  exit 0
fi

mkdir -p -- "$(dirname -- "$DIR")" 2>/dev/null || { err "cannot create the parent of $DIR"; exit 1; }

if command -v git >/dev/null 2>&1; then
  say "  fetching ${TOOLBOX_REPO:-https://github.com/${REPO_SLUG}.git} ($REF)…"
  if ! git clone --quiet --depth 1 --branch "$REF" "${TOOLBOX_REPO:-https://github.com/${REPO_SLUG}.git}" "$DIR"; then
    err "git clone failed: unknown ref \"$REF\", or the remote is unreachable"
    exit 1
  fi
else
  say "  git not found — downloading the $REF archive instead"
  command -v curl >/dev/null 2>&1 || { err "need git or curl to fetch the toolbox"; exit 1; }
  command -v tar >/dev/null 2>&1 || { err "need tar to unpack the download"; exit 1; }

  tmp=$(mktemp -d 2>/dev/null || mktemp -d -t toolbox) || { err "cannot create a temporary directory"; exit 1; }
  trap 'rm -rf "$tmp"' EXIT HUP INT TERM

  base=${TOOLBOX_TARBALL:-https://codeload.github.com/${REPO_SLUG}/tar.gz/refs}
  got=0
  for kind in heads tags; do
    if curl -fsSL "${base}/${kind}/${REF}" | tar -xz -C "$tmp" 2>/dev/null; then
      got=1
      break
    fi
  done
  (( got )) || { err "could not download ref \"$REF\""; exit 1; }

  src=""
  for d in "$tmp"/*/; do
    [[ -f ${d}cli.sh ]] && { src=$d; break; }
  done
  [[ -n $src ]] || { err "the downloaded archive does not contain cli.sh"; exit 1; }

  mkdir -p -- "$DIR" && cp -R "${src}." "$DIR/" || { err "cannot copy into $DIR"; exit 1; }
  say "  note: this copy has no .git, so 'update' needs a fresh download"
fi

[[ -f $DIR/cli.sh ]] || { err "$DIR/cli.sh is missing after fetching"; exit 1; }
[[ -x $DIR/cli.sh ]] || chmod +x "$DIR/cli.sh" 2>/dev/null

say "  fetched into $DIR"
if (( DO_INSTALL )); then
  add_command "$DIR/cli.sh" || exit 1
else
  say "  run it with: $DIR/cli.sh"
fi
exit 0
