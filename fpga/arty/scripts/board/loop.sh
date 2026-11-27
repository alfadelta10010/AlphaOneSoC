#!/usr/bin/env bash
# usage: loop.sh <cfg> <n> <tag>
cfg=$1; n=$2; tag=$3; A=~/regr/fpga-arty/a1; mkdir -p $A/board/$tag
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
for i in $(seq 1 $n); do
  ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --no-verify --capture $A/board/$tag/c${cfg}_$i.txt --cap-timeout ${T:-15} $A/tree-a3b4300/fpga/arty/build/fw$cfg.bin > $A/board/$tag/c${cfg}_$i.log 2>&1
  echo "run $i: $(tail -1 $A/board/$tag/c${cfg}_$i.log) | $(tr -d '\r' < $A/board/$tag/c${cfg}_$i.txt | grep -a -E 'ALL PASS|FAILED|FAIL ' | head -2 | tr '\n' ' ')"
done
