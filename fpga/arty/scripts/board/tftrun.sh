#!/usr/bin/env bash
# Board session for the TFT/SD wiring (sandbox). Takes the board lock, loads a bitstream, runs one image.
#   tftrun.sh <bit tag> show <image.bin>                    flash + release + leave it running (tft_bars: no capture)
#   tftrun.sh <bit tag> cap <T> <image.bin> <out.txt> [baud]  flash + release + capture the SoC UART for <= T s (default 113430 baud)
#   tftrun.sh <bit tag> bench <prog>                          bench.py run <prog> with the c2 images (needs a BENCH=1 bit: b52b)
# Images: ~/regr/fpga-arty/a1/tft/{tft_bars.bin, set2/hex/<prog>.bin, repo/build/sw/<sdtest|sdmulti|fatfs>/flash.bin}
set -u
b=$1; m=$2; shift 2; A=~/regr/fpga-arty/a1; PY="$HOME/regr/fpga-arty/venv/bin/python -I"
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/$b.bit 2>&1 | tail -1
case $m in
  show)  timeout 300 $PY $A/flash.py -p /dev/ttyUSB1 "$1";;
  cap)   T=$1; img=$2; out=$3; baud=${4:-113430}
         timeout $((T + 120)) $PY $A/flash.py -p /dev/ttyUSB1 --no-verify --soc-baud $baud --capture "$out" --cap-until ZZZZ --cap-timeout $T "$img";;
  bench) timeout 300 $PY $A/tft/repo/fpga/arty/tools/bench.py run "$1" -p /dev/ttyUSB1 --fw $A/c2/fw/hex;;
esac
echo EXIT $?
