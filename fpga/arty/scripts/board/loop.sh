#!/usr/bin/env bash
# usage: loop.sh <cfg> <n> <tag>
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
cfg=$1; n=$2; tag=$3; A=$ARTY_WORK; mkdir -p $A/board/$tag
board_lock
for i in $(seq 1 $n); do
  $ARTY_PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --no-verify --capture $A/board/$tag/c${cfg}_$i.txt --cap-timeout ${T:-15} ${FWD:-$A/fw/52}/fw$cfg.bin > $A/board/$tag/c${cfg}_$i.log 2>&1
  echo "run $i: $(tail -1 $A/board/$tag/c${cfg}_$i.log) | $(tr -d '\r' < $A/board/$tag/c${cfg}_$i.txt | grep -a -E 'ALL PASS|FAILED|FAIL ' | head -2 | tr '\n' ' ')"
done
