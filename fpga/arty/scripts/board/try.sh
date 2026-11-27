#!/usr/bin/env bash
# usage: try.sh <bitname> <cfg> <n>  : program bits/<bitname>.bit, then n x (flash cfg, capture, post-status)
b=$1; cfg=${2:-1}; n=${3:-2}; A=~/regr/fpga-arty/a1; mkdir -p $A/board/$b
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/$b.bit 2>&1 | tail -1
for i in $(seq 1 $n); do
  ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --no-verify --post-status --capture $A/board/$b/c${cfg}_$i.txt --cap-timeout ${T:-8} $A/tree-a3b4300/fpga/arty/build/fw$cfg.bin > $A/board/$b/c${cfg}_$i.log 2>&1
  echo "[$b cfg$cfg run $i] $(grep -a 'capture' $A/board/$b/c${cfg}_$i.log) | $(tr -d '\r' < $A/board/$b/c${cfg}_$i.txt | grep -a -E 'ALL PASS|FAILED|FAIL ' | head -2 | tr '\n' ' ')"
  grep -a "run monitor" $A/board/$b/c${cfg}_$i.log | cut -c1-200
done
