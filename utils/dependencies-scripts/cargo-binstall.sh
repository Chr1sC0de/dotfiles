#!/usr/bin/env bash

set -euo pipefail
version=1.31.0
bin="${CARGO_HOME:-$HOME/.cargo}/bin/cargo-binstall"
if [[ ! -x $bin || $("$bin" -V) != "$version" ]]; then
	curl -fsSL "https://raw.githubusercontent.com/cargo-bins/cargo-binstall/v$version/install-from-binstall-release.sh" | BINSTALL_VERSION="$version" bash
fi
