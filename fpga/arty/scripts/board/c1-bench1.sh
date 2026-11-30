#!/bin/bash
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
A=$ARTY_WORK; C=$A/c1
board_lock
ofl $A/bits/fA.bit 2>&1 | tail -1
timeout 1700 $ARTY_PY "$(dirname "$0")"/benchrun.py --out $C/$1 --timeout 90 --idle ${IDLE:-3} "${@:2}"
echo EXIT $?
