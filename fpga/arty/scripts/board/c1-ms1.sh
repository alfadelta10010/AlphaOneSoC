#!/bin/bash
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
A=$ARTY_WORK; C=$A/c1
board_lock
ofl $A/bits/fA.bit 2>&1 | tail -1
timeout 1750 $ARTY_PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --capture $C/ms$1.txt --cap-timeout ${2:-1560} --cap-until NEVER $C/ms/flash.bin
echo EXIT $?
