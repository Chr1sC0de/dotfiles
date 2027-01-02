#!/usr/bin/env bash

set -euo pipefail
version=2.38.2
bin="$HOME/.local/bin"
mkdir -p "$bin"
if [[ ! -x $bin/direnv || $("$bin/direnv" --version) != "$version" ]]; then
	curl -fsSL https://direnv.net/install.sh | version="v$version" bin_path="$bin" bash
fi
