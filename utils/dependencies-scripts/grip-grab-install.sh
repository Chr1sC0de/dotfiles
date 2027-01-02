#!/usr/bin/env bash

set -euo pipefail
. "${CARGO_HOME:-$HOME/.cargo}/env"

version=0.6.7
bin="${CARGO_HOME:-$HOME/.cargo}/bin/gg"
if [[ ! -x $bin || $("$bin" --version) != "grip-grab $version" ]]; then
	cargo binstall grip-grab --version "=$version" --no-confirm --force
fi
