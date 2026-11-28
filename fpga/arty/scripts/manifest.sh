#!/usr/bin/env bash
# Extract the pin's src/ and tb/ into build/pin (git archive $PIN, never the working tree), write build/MANIFEST
# (PIN + sha256 of every file used) and fail if a file used differs from git's blob. Needs the git repo ($REPO,
# default the repo containing this tree) or, on the sandbox, a pre-extracted pin dir (PINDIR) checked against pin.sums.
set -eu
cd "$(dirname "$0")/.."
PIN=$(cat PIN); mkdir -p build
M=build/MANIFEST; echo "PIN $PIN" > $M
if [ -n "${PINDIR:-}" ]; then
    # sandbox: pin.sums (from `scripts/gen_pin_sums.sh` on a git host) lists sha256 of every pin file used
    bad=0
    while read -r sum f; do
        got=$(sha256sum "$PINDIR/$f" | cut -d' ' -f1)
        if [ "$got" = "$sum" ]; then echo "pin  $got  $f" >> $M; else echo "MISMATCH $f" | tee -a $M >&2; bad=1; fi
    done < pin.sums
else
    rm -rf build/pin; mkdir -p build/pin
    git archive "$PIN" src tb | tar -x -C build/pin
    for f in $(grep -hv '^#' srclist.txt); do
        want=$(git show "$PIN:$f" | sha256sum | cut -d' ' -f1); got=$(sha256sum build/pin/$f | cut -d' ' -f1)
        [ "$want" = "$got" ] || { echo "MISMATCH $f" >&2; exit 1; }
        echo "pin  $got  $f" >> $M
    done
    bad=0
fi
for f in rtl/rf_top_fpga.v rtl/arty_top.v rtl/arty_clk.v rtl/flash_bridge.v rtl/bench_actor.v; do echo "own  $(sha256sum $f | cut -d' ' -f1)  $f" >> $M; done
echo "manifest ok: $(grep -c '^pin ' $M) pin files == $PIN; own: rf_top_fpga.v arty_top.v arty_clk.v flash_bridge.v bench_actor.v"
exit $bad
