#!/usr/bin/env bash

set -euo pipefail
version=2.0.1
cli="$HOME/.duckdb/cli/$version/duckdb"
if [[ ! -x $cli ]]; then
	curl -fsSL https://install.duckdb.org | DUCKDB_VERSION="$version" sh
fi
mkdir -p "$HOME/.local/bin"
if [[ ! $HOME/.local/bin/duckdb -ef $cli ]]; then
	ln -sfn "$cli" "$HOME/.local/bin/duckdb"
fi
