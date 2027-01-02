#!/usr/bin/env bash
set -euo pipefail
version=0.13.0
bin="$HOME/.local/bin/nvim"
if ((EUID == 0)); then
    bin=/opt/nvim-linux-x86_64/bin/nvim
fi
if [[ -x $bin && $("$bin" --version) == "NVIM v$version"$'\n'* ]]; then
    exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/neovim/neovim/releases/download/v$version/nvim-linux-x86_64.tar.gz" -o "$tmp/nvim.tar.gz"
tar -xzf "$tmp/nvim.tar.gz" -C "$tmp"
if ((EUID == 0)); then
    rm -rf /opt/nvim-linux-x86_64
    mv "$tmp/nvim-linux-x86_64" /opt/nvim-linux-x86_64
else
    mkdir -p "$HOME/.local"
    cp -a "$tmp/nvim-linux-x86_64/." "$HOME/.local/"
fi
