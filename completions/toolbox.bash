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
		local f l v
		case $1 in
		"")
			TBW="list doctor notify find report runbook export import log completion install uninstall update version help --dry-run --read-only"
			for f in "$_toolbox_root"/tools/*/tool.conf; do
				[ -r "$f" ] || continue
				f=${f%/tool.conf}
				TBW="$TBW ${f##*/}"
			done
			;;
		list | ls) TBW="--json" ;;
		log | version | help) TBW="" ;;
		find) TBW="--json --help" ;;
		report) TBW="--md --html --json --out --snapshot --snapshots --accept --diff --help" ;;
		export | import) TBW="--yes --dry-run --help" ;;
		notify) TBW="list add test send remove" ;;
		runbook) TBW="list show run trust --help" ;;
		doctor)
			_toolbox_words ""
			TBW=${TBW#* --read-only}
			;;
		completion) TBW="bash zsh" ;;
		install) TBW="--name --bin --help" ;;
		uninstall) TBW="--name --bin --yes --help" ;;
		update) TBW="--check --force --help" ;;
		backup) TBW="--list --json --check --quiet --notify --run --verify --drill --trust --copy --fetch --ping --report --pitr --now --jobs --state --help" ;;
		health) TBW="--list --json --check --quiet --report --md --trust --conf --custom --state --help" ;;
		logs) TBW="--list --json --check --quiet --notify --help" ;;
		agents | env | git | hosts | proc | ssh | wsl) TBW="--list --json --help" ;;
		*) TBW="--list --json --check --quiet --notify --help" ;;
		esac
		# The tool's actions: the first word of each part of its verbs= line.
		f="$_toolbox_root/tools/$1/tool.conf"
		[ -n "$1" ] && [ -r "$f" ] || return 0
		while IFS= read -r l || [ -n "$l" ]; do
			case $l in verbs=?*) ;; *) continue ;; esac
			l=${l%$'\r'}
			l="${l#verbs=}|"
			TBW="$TBW --yes --confirm --dry-run"
			while [ -n "$l" ]; do
				v=${l%%"|"*}
				TBW="$TBW ${v%% *}"
				l=${l#*"|"}
			done
		done <"$f"
	}

	_toolbox_complete() {
		local cur="${COMP_WORDS[COMP_CWORD]}" TBW="" w IFS=' '
		COMPREPLY=()
		# @host: bash cuts it at @ and : (COMP_WORDBREAKS), zsh does not.
		local at=0 h="" t=""
		case ${COMP_WORDS[1]} in
		@*)
			t=${COMP_LINE#*@}
			t="@${t%% *}"
			while [ "$h" != "$t" ] && [ "$at" -lt "$COMP_CWORD" ]; do
				at=$((at + 1))
				h="$h${COMP_WORDS[at]}"
			done
			[ "$COMP_CWORD" -gt "$at" ] || return 0
			;;
		esac
		if [ "$COMP_CWORD" -eq $((1 + at)) ]; then
			_toolbox_words ""
			# What works on this machine only is no use after @host.
			[ "$at" -eq 0 ] || TBW="--clean ${TBW/export import log completion install uninstall update /log }"
		else
			case ${COMP_WORDS[COMP_CWORD - 1]} in
			# These take a path: leave it to the shell (-o default).
			--bin | --jobs | --state | --conf | --custom | --confirm) return 0 ;;
			esac
			_toolbox_words "${COMP_WORDS[1 + at]}"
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
