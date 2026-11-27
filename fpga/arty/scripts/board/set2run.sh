#!/usr/bin/env bash
# usage: set2run.sh <tag> <T> prog...   (bitstream already loaded)
tag=$1; T=$2; shift 2; A=~/regr/fpga-arty/a1; O=$A/board/set2_$tag; mkdir -p $O
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
for p in "$@"; do
  case $p in uart_hello|uart_linux|periph_access|syscon_reboot) b=96747;; *) b=113430;; esac
  ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --no-verify --soc-baud $b --capture $O/$p.raw --cap-until ZZZZ --cap-timeout $T $A/set2/hex/$p.bin > $O/$p.log 2>&1
  r=$(~/regr/fpga-arty/venv/bin/python -I $A/mbterm.py --file $O/$p.raw --prog $p 2>&1 | tail -1)
  echo "$p: $r"
done
