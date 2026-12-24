# completions/toolbox.bash — Tab completion for the toolbox command.
#
# Sourced by the user's shell, never run: `cli.sh install` adds the line
#     . "<toolbox>/completions/toolbox.bash" <command name> "<toolbox>"
# to the shell profile, and `cli.sh completion bash|zsh` prints it.
# Nothing here forks, at shell start or on Tab: tool names are globbed from
# tools/*/tool.conf when Tab is pressed, so a new tool needs no reinstall.
# bash 3.2 and zsh (through bashcompinit) both read this file.

if [ -n "${1:-}" ] && [ -n "${2:-}" ]; then
	_toolbox_root=$2

	_toolbox_words() { # subcommand -> TBW: what may follow it ("" = the first word)
		local f
		case $1 in
		"")
			TBW="list doctor notify log completion install uninstall update version help --dry-run --read-only"
			for f in "$_toolbox_root"/tools/*/tool.conf; do
				[ -r "$f" ] || continue
				f=${f%/tool.conf}
				TBW="$TBW ${f##*/}"
			done
			;;
		list | ls) TBW="--json" ;;
		log | version | help) TBW="" ;;
		notify) TBW="list add test send remove" ;;
		doctor)
			_toolbox_words ""
			TBW=${TBW#* --read-only}
			;;
		completion) TBW="bash zsh" ;;
		install) TBW="--name --bin --help" ;;
		uninstall) TBW="--name --bin --yes --help" ;;
		update) TBW="--check --force --help" ;;
		backup) TBW="--list --json --check --quiet --notify --run --verify --jobs --state --help" ;;
		health) TBW="--list --json --check --quiet --report --md --trust --conf --custom --state --help" ;;
		logs) TBW="--list --json --check --help" ;;
		agents | env | git | hosts | proc | ssh | wsl) TBW="--list --json --help" ;;
		*) TBW="--list --json --check --quiet --notify --help" ;;
		esac
	}

	_toolbox_complete() {
		local cur="${COMP_WORDS[COMP_CWORD]}" TBW="" w IFS=' '
		COMPREPLY=()
		if [ "$COMP_CWORD" -eq 1 ]; then
			_toolbox_words ""
		else
			case ${COMP_WORDS[COMP_CWORD - 1]} in
			# These take a path: leave it to the shell (-o default).
			--bin | --jobs | --state | --conf | --custom) return 0 ;;
			esac
			_toolbox_words "${COMP_WORDS[1]}"
		fi
		for w in $TBW; do
			case $w in "$cur"*) COMPREPLY+=("$w") ;; esac
		done
	}

	if [ -n "${ZSH_VERSION:-}" ]; then
		autoload -Uz compinit bashcompinit
		command -v compdef >/dev/null 2>&1 || compinit
		bashcompinit
	fi
	complete -o default -F _toolbox_complete "$1"
fi
