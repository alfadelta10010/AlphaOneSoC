#!/usr/bin/env bash
# WO-A2 C2 board session: takes the board lock, programs <bit>, runs the listed class C programs through tools/bench.py.
#   usage: board.sh <bit tag> <treeroot> prog ...        (logs in ~/regr/fpga-arty/a1/c2/board/<bit>/<prog>.log)
b=$1; T=$2; shift 2; A=~/regr/fpga-arty/a1; O=$A/c2/board/$b; mkdir -p $O
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/$b.bit 2>&1 | tail -1
for p in "$@"; do
  timeout 300 ~/regr/fpga-arty/venv/bin/python -I $T/fpga/arty/tools/bench.py run $p -p /dev/ttyUSB1 --fw $A/c2/fw/hex --json $O/$p.json > $O/$p.log 2>&1
  echo "$p rc=$? $(head -1 $O/$p.log)"
done
