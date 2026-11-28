#!/bin/bash
A=~/regr/fpga-arty/a1; C=$A/c1
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/fA.bit 2>&1 | tail -1
timeout 1700 ~/regr/fpga-arty/venv/bin/python -I $C/scripts/board/benchrun.py --out $C/$1 --timeout 90 --idle ${IDLE:-3} "${@:2}"
echo EXIT $?
