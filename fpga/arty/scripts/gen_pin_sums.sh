#!/usr/bin/env bash
# Local (git host): pin.sums = sha256 of each pin file in srclist.txt as committed at $PIN.
set -eu
cd "$(dirname "$0")/.."; PIN=$(cat PIN)
for f in $(grep -hv '^#' srclist.txt) tb/qspi_pmod_model.v tb/rp2350_uart_model.v; do
    echo "$(git show "$PIN:$f" | sha256sum | cut -d' ' -f1) $f"
done > pin.sums
