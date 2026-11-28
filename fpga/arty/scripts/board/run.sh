#!/bin/bash
# run.sh NAME CMDS [lxrun args]   board session for Linux: lock, bitstream fA, then lxrun.py (~/regr/fpga-arty/a1/c1)
A=~/regr/fpga-arty/a1; C=$A/c1; n=$1; cm=$2; shift 2
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 ${BIT:-$A/bits/fA.bit} 2>&1 | tail -1
timeout ${TMO:-1700} ~/regr/fpga-arty/venv/bin/python -I $C/scripts/board/lxrun.py --log $C/$n.txt --cmds $cm "$@"
echo EXIT $?
