#!/usr/bin/env bash
# WO-A2 C2 headroom: Set 1 cfg0..3 on a bitstream at another clock, diff vs golden (same procedure as scripts/board/s1.sh, own lock slice).
#   usage: s1h.sh <bit tag> <fw dir with fw0..3.bin> <soc baud> [cfgs...]     env T = capture timeout (s)
b=$1; FW=$2; BAUD=$3; shift 3; cfgs=${*:-0 1 2 3}; A=~/regr/fpga-arty/a1; O=$A/c2/board/s1_$b; mkdir -p $O
G=$A/c2/tree2/fpga/arty/golden
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/$b.bit 2>&1 | tail -1 > /dev/null
for c in $cfgs; do
  timeout 120 ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --no-verify --capture $O/cfg$c.txt --soc-baud $BAUD --cap-timeout ${T:-20} $FW/fw$c.bin > $O/cfg$c.log 2>&1
  tr -d '\r' < $O/cfg$c.txt > $O/cfg$c.clean
  nd=$(diff <(grep -v '^INFO' $G/cfg$c.txt) <(grep -v '^INFO' $O/cfg$c.clean) | wc -l)
  echo "[$b cfg$c] $(grep -a -c '^PASS' $O/cfg$c.clean) PASS, last: $(tail -1 $O/cfg$c.clean), non-INFO diff lines vs golden: $nd | $(grep -a 'flash ddr cfg=2' $O/cfg$c.clean) | $(grep -a 'banner pin' $O/cfg$c.clean | sed 's/.*div=/div=/')"
done
