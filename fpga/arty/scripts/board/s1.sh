#!/usr/bin/env bash
# usage: s1.sh <bitname> [cfgs...]  : program bits/<bit>.bit, run Set 1 cfgs, diff vs golden
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
b=$1; shift; cfgs=${*:-0 1 2 3}; A=$ARTY_WORK; O=$A/board/s1_$b; mkdir -p $O
board_lock
ofl $A/bits/$b.bit 2>&1 | tail -1 > /dev/null
for c in $cfgs; do
  $ARTY_PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --no-verify --capture $O/cfg$c.txt --soc-baud ${BAUD:-113430} --cap-timeout ${T:-20} $A/fw/${FWDIR:-52}/fw$c.bin > $O/cfg$c.log 2>&1
  tr -d '\r' < $O/cfg$c.txt > $O/cfg$c.clean
  nd=$(diff <(grep -v '^INFO' $A/golden/cfg$c.txt) <(grep -v '^INFO' $O/cfg$c.clean) | wc -l)
  echo "[$b cfg$c] $(grep -a -c '^PASS' $O/cfg$c.clean) PASS, last: $(tail -1 $O/cfg$c.clean), non-INFO diff lines vs golden: $nd | $(grep -a 'flash ddr cfg=2' $O/cfg$c.clean) | $(grep -a 'banner pin' $O/cfg$c.clean | sed 's/.*div=/div=/')"
done
