#!/usr/bin/env bash

set -euo pipefail
. "${CARGO_HOME:-$HOME/.cargo}/env"

version=0.27.3
bin="${CARGO_HOME:-$HOME/.cargo}/bin/tree-sitter"
if [[ ! -x $bin || $("$bin" --version) != "tree-sitter $version "* ]]; then
	cargo binstall tree-sitter-cli --version "=$version" --no-confirm --force
fi
