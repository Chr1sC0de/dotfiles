#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${TANDEM_SOURCE:-}" ]]; then
  cargo install --locked --force --path "$TANDEM_SOURCE"
else
  tandem_ref="${TANDEM_REF:-d8a52d0120d77e732456c20da01101142b954ddc}"
  cargo install --locked --force --git https://github.com/Chr1sC0de/tandem.git --rev "$tandem_ref"
fi
