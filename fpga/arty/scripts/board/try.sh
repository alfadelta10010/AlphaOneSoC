#!/usr/bin/env bash
# usage: try.sh <bitname> <cfg> <n>  : program bits/<bitname>.bit, then n x (flash cfg, capture, post-status)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
b=$1; cfg=${2:-1}; n=${3:-2}; A=$ARTY_WORK; mkdir -p $A/board/$b
board_lock
ofl $A/bits/$b.bit 2>&1 | tail -1
for i in $(seq 1 $n); do
  $ARTY_PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --no-verify --post-status --capture $A/board/$b/c${cfg}_$i.txt --cap-timeout ${T:-8} ${FWD:-$A/fw/52}/fw$cfg.bin > $A/board/$b/c${cfg}_$i.log 2>&1
  echo "[$b cfg$cfg run $i] $(grep -a 'capture' $A/board/$b/c${cfg}_$i.log) | $(tr -d '\r' < $A/board/$b/c${cfg}_$i.txt | grep -a -E 'ALL PASS|FAILED|FAIL ' | head -2 | tr '\n' ' ')"
  grep -a "run monitor" $A/board/$b/c${cfg}_$i.log | cut -c1-200
done
