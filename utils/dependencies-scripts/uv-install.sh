#!/usr/bin/env bash

set -euo pipefail
version=0.14.0
uv="$HOME/.local/bin/uv"
if [[ ! -x $uv || $("$uv" --version) != "uv $version "* ]]; then
	curl -fsSL "https://astral.sh/uv/$version/install.sh" | UV_INSTALL_DIR="$HOME/.local/bin" sh
fi
installed=$("$uv" tool list)
for spec in prek==0.6.2 commitizen==4.21.3 toml2json==1.4.0 neovim-remote==2.5.1; do
	if ! grep -Fxq "${spec/==/ v}" <<<"$installed"; then
		"$uv" tool install "$spec"
	fi
done
