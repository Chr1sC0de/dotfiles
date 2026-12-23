#!/usr/bin/env bash
set -euo pipefail

version=0.25.0
bin="$HOME/.local/bin"
if [[ -x $bin/delta ]] && [[ $("$bin/delta" --version) == "delta $version" ]]; then
	printf 'delta %s already installed\n' "$version"
	exit 0
fi

case $(uname -m) in
x86_64) target=x86_64-unknown-linux-musl ;;
aarch64 | arm64) target=aarch64-unknown-linux-gnu ;;
*)
	echo 'Unsupported architecture for Delta release binary' >&2
	exit 1
	;;
esac

release="delta-$version-$target"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 "https://github.com/dandavison/delta/releases/download/$version/$release.tar.gz" -o "$tmp/$release.tar.gz"
tar -xzf "$tmp/$release.tar.gz" -C "$tmp" "$release/delta"
"$tmp/$release/delta" --version
mkdir -p "$bin"
install -m 755 "$tmp/$release/delta" "$bin/delta"
