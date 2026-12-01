#!/usr/bin/env bash

: '
globally shared variables
'

export PROFILE_FOLDER="$HOME/.my-profile"
export DEVELOPMENT_LOCATION="local"
export TMUX=${TMUX:-none}
export SHELL=bash
export EDITOR=nvim
export VISUAL=nvim
export MANPAGER="nvim -c 'Man!' -"
export BINSTALL_DISABLE_TELEMETRY=true

# export TERM=xterm-256color this
case "$TERM" in
xterm-color | *-256color | *ghostty)
	export color_prompt=yes
	;;
esac
