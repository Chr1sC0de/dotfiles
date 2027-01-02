#!/usr/bin/env bash

. "utils/common.sh"

CORE_SCRIPTS=(
    "core-dependencies-install.sh"
    "rust-install.sh"
    "cargo-binstall.sh"
    "nvm-install.sh"
    "uv-install.sh"
    "grip-grab-install.sh"
    "eza-install.sh"
    "neovim-install.sh"
    "direnv-install.sh"
    "lazygit-install.sh"
    "delta-install.sh"
    "starship-install.sh"
    "duckdb-install.sh"
    "treesitter-cli.sh"
    "zoxide.sh"
)

EXTRA_SCRIPTS=(
    "gh-install.sh"
    "ghostty-install.sh"
    "homebrew-install.sh"
)

TO_INSTALL=("${CORE_SCRIPTS[@]}")

while [[ "$#" -gt 0 ]]; do
    case "$1" in
    -h | --help)
        echo "Usage: dependencies-install-all.sh [OPTIONS]"
        echo
        echo "Options:"
        echo "  -h, --help            Show this help"
        echo "  -a, --all             Include all extras"
        echo "  -g, --github          Include github"
        echo "  -G, --ghostty         Include ghostty"
        exit 0
        ;;
    -a | --all)
        TO_INSTALL+=("${EXTRA_SCRIPTS[@]}")
        ;;
    -g | --github)
        TO_INSTALL+=("gh-install.sh")
        ;;
    -G | --ghostty)
        TO_INSTALL+=("ghostty-install.sh")
        ;;
    esac
    shift
done

TO_INSTALL+=("bash-completions-install.sh")

for SCRIPT_FILENAME in "${TO_INSTALL[@]}"; do
    bash "$DEPENDENCIES_SCRIPTS_FOLDER/$SCRIPT_FILENAME" || exit "$?"
done
