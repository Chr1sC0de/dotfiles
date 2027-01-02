#!/usr/bin/env bash
# shellcheck disable=SC1091

# Minimal .bashrc files may not initialize the lazy completion loader.
if [[ $- == *i* && -z ${BASH_COMPLETION_VERSINFO-} && -r /usr/share/bash-completion/bash_completion ]]; then
	. /usr/share/bash-completion/bash_completion
fi

. "$HOME/.my-profile/executables/cargo.sh"
. "$HOME/.my-profile/executables/eza.sh"
. "$HOME/.my-profile/executables/fzf.sh"
. "$HOME/.my-profile/executables/mise.sh"
. "$HOME/.my-profile/executables/nvim.sh"
. "$HOME/.my-profile/executables/popos_fast_switching.sh"
. "$HOME/.my-profile/executables/starship.sh"
. "$HOME/.my-profile/executables/texlive.sh"
. "$HOME/.my-profile/executables/zoxide.sh"
