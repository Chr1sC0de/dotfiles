#!/usr/bin/env bash
# shellcheck disable=SC1091

: '
Source this from the .bashrc file not the .profile file
as it will cause an error
'

# ---------------------------------------------------------------------------- #
#                             initial setup                                    #
# ---------------------------------------------------------------------------- #

# shellcheck disable=SC1091
. "$HOME/.my-profile/variables.sh"
. "$HOME/.my-profile/aliases.sh"
. "$HOME/.my-profile/utils/__init__.sh"
. "$HOME/.my-profile/paths.sh"
. "$HOME/.my-profile/executables/__init__.sh"

# disable ctrl+s in terminal
if [[ $- == *i* ]]; then
	stty -ixon
fi
