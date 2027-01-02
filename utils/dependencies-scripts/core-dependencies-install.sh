#!/usr/bin/env bash
set -euo pipefail

dependencies=(bash-completion git curl ca-certificates build-essential cmake python3 python3-venv tmux unzip)
case ${DOTFILES_CORE_SOURCE:-binaries} in
apt) dependencies+=(jq bat ripgrep fd-find) ;;
binaries) ;;
*)
	echo 'DOTFILES_CORE_SOURCE must be apt or binaries' >&2
	exit 2
	;;
esac
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
bash "$script_dir/../apt-install-missing.sh" "${dependencies[@]}"
mkdir -p "$HOME/.local/bin"
if [[ ${DOTFILES_CORE_SOURCE:-binaries} == binaries ]]; then
	bash "$script_dir/core-binaries-install.sh"
else
	if type fdfind &>/dev/null; then
		ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
	fi
	if type batcat &>/dev/null; then
		ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
	fi
fi
fzf_version=0.77.0
fzf_dir="$HOME/.fzf"
if [[ ! -d $fzf_dir/.git ]]; then
	git clone --depth 1 --branch "v$fzf_version" https://github.com/junegunn/fzf.git "$fzf_dir"
elif ! git -C "$fzf_dir" tag --points-at HEAD | grep -Fx "v$fzf_version" >/dev/null; then
	git -C "$fzf_dir" fetch --depth 1 origin tag "v$fzf_version"
	git -C "$fzf_dir" checkout --detach "v$fzf_version"
fi
if [[ ! -x $fzf_dir/bin/fzf || $("$fzf_dir/bin/fzf" --version) != "$fzf_version "* ]]; then
	"$fzf_dir/install" --all --no-bash
fi
if [[ ! -d $HOME/.tmux/plugins/tpm/.git ]]; then
	git clone --depth 1 https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
fi
