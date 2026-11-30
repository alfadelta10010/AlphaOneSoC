#!/usr/bin/env bash
# Board session for the TFT/SD wiring (sandbox). Takes the board lock, loads a bitstream, runs one image.
#   tftrun.sh <bit tag> show <image.bin>                    flash + release + leave it running (tft_bars: no capture)
#   tftrun.sh <bit tag> cap <T> <image.bin> <out.txt> [baud]  flash + release + capture the SoC UART for <= T s (default 113430 baud)
#   tftrun.sh <bit tag> bench <prog>                          bench.py run <prog> with the c2 images (needs a BENCH=1 bit: b52b)
# Images: $ARTY_WORK/tft/{tft_bars.bin, set2/hex/<prog>.bin, repo/build/sw/<sdtest|sdmulti|fatfs>/flash.bin}
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
set -u
b=$1; m=$2; shift 2; A=$ARTY_WORK; PY=$ARTY_PY
board_lock
ofl $A/bits/$b.bit 2>&1 | tail -1
case $m in
  show)  timeout 300 $PY $ARTY_TOOLS/flash.py -p $ARTY_TTY "$1";;
  cap)   T=$1; img=$2; out=$3; baud=${4:-113430}
         timeout $((T + 120)) $PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --no-verify --soc-baud $baud --capture "$out" --cap-until ZZZZ --cap-timeout $T "$img";;
  bench) timeout 300 $PY $ARTY_TOOLS/bench.py run "$1" -p $ARTY_TTY --fw $A/c2/fw/hex;;
esac
echo EXIT $?
