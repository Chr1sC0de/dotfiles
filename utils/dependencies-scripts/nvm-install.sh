#!/usr/bin/env bash

set -eo pipefail
version=0.42.0
node_version=26.15.1
npm_version=12.2.3
yarn_version=1.22.22
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [[ ! -s $NVM_DIR/nvm.sh ]] || ! (. "$NVM_DIR/nvm.sh" --no-use && [[ $(nvm --version) == "$version" ]]); then
	mkdir -p "$NVM_DIR"
	curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/v$version/install.sh" | bash
fi
. "$NVM_DIR/nvm.sh" --no-use
if [[ $(nvm version "$node_version") == N/A ]]; then
	nvm install "$node_version"
fi
nvm use "$node_version"
if [[ $(nvm version default) != "v$node_version" ]]; then
	nvm alias default "$node_version"
fi
if [[ $(npm --version) != "$npm_version" ]]; then
	npm install --global "npm@$npm_version"
fi
if [[ ! -x $NVM_BIN/yarn || $("$NVM_BIN/yarn" --version) != "$yarn_version" ]]; then
	npm install --global "yarn@$yarn_version"
fi
