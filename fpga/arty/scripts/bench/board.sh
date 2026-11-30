#!/usr/bin/env bash
# WO-A2 C2 board session: takes the board lock, programs <bit>, runs the listed class C programs through tools/bench.py.
#   usage: board.sh <bit tag> <treeroot> prog ...        (logs in $ARTY_WORK/c2/board/<bit>/<prog>.log)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
b=$1; T=$2; shift 2; A=$ARTY_WORK; O=$A/c2/board/$b; mkdir -p $O
board_lock
ofl $A/bits/$b.bit 2>&1 | tail -1
for p in "$@"; do
  timeout 300 $ARTY_PY $T/fpga/arty/tools/bench.py run $p -p $ARTY_TTY --fw $A/c2/fw/hex --json $O/$p.json > $O/$p.log 2>&1
  echo "$p rc=$? $(head -1 $O/$p.log)"
done
