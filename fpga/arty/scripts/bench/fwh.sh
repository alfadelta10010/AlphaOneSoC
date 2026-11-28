#!/usr/bin/env bash
# WO-A2 C2 headroom: Set 1 firmware for the clocks of the headroom builds (UART divisor = F / (16 * 115200), rounded: 30 / 32 / 34).
#   usage: fwh.sh <repo tree with up5k/ and fpga/arty/fw> <outroot>
T=$1; O=$2
for p in "55 55555556" "58 58823529" "62 62500000"; do set -- $p; for c in 0 1 2 3; do make -s -C $T/fpga/arty/fw F_CLK=$2 CFG=$c OUT=$O/$1/fw$c; done; done
echo done > $O/done
