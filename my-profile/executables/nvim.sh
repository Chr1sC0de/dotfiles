#!/usr/bin/env bash

export NVIM_CONFIG=$HOME/.config/nvim

if [[ $IN_NEOVIM_TERMINAL ]]; then
    if ! (type nvr &>/dev/null); then
        # https://github.com/mhinz/neovim-remote
        if (type uv &>/dev/null); then
            uv tool install neovim-remote
        fi
    fi
    alias nvim="nvr"
fi

if type direnv &>/dev/null; then
    eval "$(direnv hook bash)"
fi
