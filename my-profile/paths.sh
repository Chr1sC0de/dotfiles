#!/usr/bin/env bash

# set PATH so it includes user's private bin if it exists
if [[ $PATH != *"$HOME/.local/bin"* ]]; then
	PATH="$PATH:$HOME/.local/bin"
fi

# set PATH so it includes user's private bin if it exists
if [[ $PATH != *"$HOME/bin"* ]]; then
	PATH="$HOME/bin:$PATH"
fi

# set LD_LIBRARY_PATH so it includes user's private lib if it exists
if [[ $LD_LIBRARY_PATH != *"$HOME/.local/lib"* ]]; then
	LD_LIBRARY_PATH="$HOME/.local/lib:$LD_LIBRARY_PATH"
fi

if [[ -d $HOME/.my-profile/private-variables ]]; then
	# shellcheck disable=SC1091
	. "$HOME/.my-profile/private-variables/__init__.sh"
fi
