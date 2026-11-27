#!/usr/bin/env bash
# usage: s1.sh <bitname> [cfgs...]  : program bits/<bit>.bit, run Set 1 cfgs, diff vs golden
b=$1; shift; cfgs=${*:-0 1 2 3}; A=~/regr/fpga-arty/a1; O=$A/board/s1_$b; mkdir -p $O
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/$b.bit 2>&1 | tail -1 > /dev/null
for c in $cfgs; do
  ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --no-verify --capture $O/cfg$c.txt --soc-baud ${BAUD:-113430} --cap-timeout ${T:-20} $A/fw/${FWDIR:-52}/fw$c.bin > $O/cfg$c.log 2>&1
  tr -d '\r' < $O/cfg$c.txt > $O/cfg$c.clean
  nd=$(diff <(grep -v '^INFO' $A/golden/cfg$c.txt) <(grep -v '^INFO' $O/cfg$c.clean) | wc -l)
  echo "[$b cfg$c] $(grep -a -c '^PASS' $O/cfg$c.clean) PASS, last: $(tail -1 $O/cfg$c.clean), non-INFO diff lines vs golden: $nd | $(grep -a 'flash ddr cfg=2' $O/cfg$c.clean) | $(grep -a 'banner pin' $O/cfg$c.clean | sed 's/.*div=/div=/')"
done
