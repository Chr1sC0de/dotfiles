#!/usr/bin/env bash

set -euo pipefail
version=1.28.2
bin="$HOME/.local/bin"
mkdir -p "$bin"
if [[ ! -x $bin/starship || $("$bin/starship" --version) != "starship $version"$'\n'* ]]; then
	curl -fsSL https://starship.rs/install.sh | sh -s -- -y --bin-dir "$bin" --version "v$version"
fi
