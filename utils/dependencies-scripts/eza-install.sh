#!/usr/bin/env bash
set -euo pipefail
version=0.23.5
bin="$HOME/.local/bin/eza"
if [[ -x $bin && $("$bin" --version) == *$'\n'"v$version "* ]]; then
	exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/eza-community/eza/releases/download/v$version/eza_x86_64-unknown-linux-gnu.tar.gz" -o "$tmp/eza.tar.gz"
tar -xzf "$tmp/eza.tar.gz" -C "$tmp"
mkdir -p "$HOME/.local/bin"
install -m 755 "$tmp/eza" "$HOME/.local/bin/eza"
