#!/usr/bin/env bash

set -euo pipefail
version=0.11.0
bin="$HOME/.local/bin"
if [[ -x $bin/zoxide && $("$bin/zoxide" --version) == "zoxide $version" ]]; then
	exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/ajeetdsouza/zoxide/releases/download/v$version/zoxide-$version-$(uname -m)-unknown-linux-musl.tar.gz" -o "$tmp/zoxide.tar.gz"
tar -xzf "$tmp/zoxide.tar.gz" -C "$tmp"
install -Dm755 "$tmp/zoxide" "$bin/zoxide"
