#!/bin/bash
# run.sh NAME CMDS [lxrun args]   board session for Linux: lock, bitstream fA, then lxrun.py ($ARTY_WORK/c1)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
A=$ARTY_WORK; C=$A/c1; n=$1; cm=$2; shift 2
board_lock
ofl ${BIT:-$A/bits/fA.bit} 2>&1 | tail -1
timeout ${TMO:-1700} $ARTY_PY "$(dirname "$0")"/lxrun.py --log $C/$n.txt --cmds $cm "$@"
echo EXIT $?
