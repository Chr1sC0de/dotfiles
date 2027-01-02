#!/usr/bin/env bash

set -euo pipefail
# Bootstrap only; leave the user's rustup toolchain selection intact.
if [[ -x ${CARGO_HOME:-$HOME/.cargo}/bin/rustup ]] && "${CARGO_HOME:-$HOME/.cargo}/bin/rustup" which cargo >/dev/null 2>&1; then
	exit 0
fi
curl --proto '=https' --tlsv1.2 https://sh.rustup.rs -sSf | sh -s -- -y
