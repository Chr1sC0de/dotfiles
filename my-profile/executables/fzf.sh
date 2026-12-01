#!/usr/bin/env bash

# source fzf
if [[ ! "$PATH" == *"$HOME/.fzf/bin"* ]]; then
	PATH="${PATH:+${PATH}:}$HOME/.fzf/bin"
fi

if type fzf &>/dev/null; then

	if type fd &>/dev/null; then
		export FZF_DEFAULT_COMMAND="fd --hidden --strip-cwd-prefix --exclude .git"
		export FZF_CTRL_T_COMAND="$FZF_DEFAULT_COMMAND"
		export FZF_ALT_C_COMMAND="fd --type=d --hidden --strip-cwd-prefix --exclude .git"

		_fzf_compgen_path() {
			fd --hidden --exclude .git . "$1"
		}

		_fzf_compgen_dir() {
			fd --type=d --hidden --exclude .git . "$1"
		}

	else
		echo "fd not installed, shortcuts excluded"
	fi

	# shellcheck disable=SC1091
	. "$HOME/.my-profile/executables/fzf-git.sh"

	eval "$(fzf --bash)"
fi
