#!/usr/bin/env bash

bashrc="$HOME/.bashrc"
line='. "$HOME/.my-profile/__init__.sh"'
separator=''

if [[ -e $bashrc ]]; then
    if grep -qxF -- "$line" "$bashrc"; then
        exit 0
    elif [[ $? -ne 1 ]]; then
        exit 1
    fi

    if [[ -s $bashrc ]]; then
        # The sentinel keeps command substitution from stripping a final newline.
        last_byte=$(tail -c 1 -- "$bashrc" && printf '.') || exit 1
        if [[ $last_byte != $'\n.' ]]; then
            separator=$'\n'
        fi
    fi
fi

printf '%s%s\n' "$separator" "$line" >>"$bashrc"
