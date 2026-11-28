#!/bin/bash
A=~/regr/fpga-arty/a1; C=$A/c1
exec 9>~/regr/fpga-arty/locks/210319B9B2B6.lock; flock 9
~/tools/oss-cad-suite/bin/openFPGALoader -b arty_a7_100t --ftdi-serial 210319B9B2B6 $A/bits/fA.bit 2>&1 | tail -1
timeout 1750 ~/regr/fpga-arty/venv/bin/python -I $A/flash.py -p /dev/ttyUSB1 --capture $C/ms$1.txt --cap-timeout ${2:-1560} --cap-until NEVER $C/ms/flash.bin
echo EXIT $?
