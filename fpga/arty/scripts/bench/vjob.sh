#!/usr/bin/env bash
# WO-A2 C2: one Vivado build of a bench variant. Run through slot.sh --big (see vchain.sh).
#   env: F (MHz, default 52.63), BENCH (default 1), PLACE_DIR; IO_CONSTR=1 always (arty_io.xdc, bounds rescaled with the clock)
#   usage: vjob.sh <tree> <rundir> <tag>      -> ~/regr/fpga-arty/a1/bits/<tag>.bit (+ .txt WNS/WHS, .md5), reports in <rundir>/rpt
T=$1; R=$2; tag=$3; A=~/regr/fpga-arty/a1; mkdir -p $A/bits $R
ps -o sid= -p $$ | tr -d ' ' > $R/driver.sid
export LOCPATH=$HOME/.locale IO_CONSTR=1; source ~/tools/Xilinx/2026.2/Vivado/settings64.sh
cd $T/fpga/arty && rm -rf build && mkdir -p build
make check-xdc && make bit BOARD=100t F_MHZ=${F:-52.63} BENCH=${BENCH:-1} PINDIR=$A/pin
rc=$?; echo $rc > $R/rc
mkdir -p $R/rpt; cp build/*.rpt build/vivado.log $R/rpt/ 2>/dev/null
grep "^arty:" build/vivado.log | head -2 > $A/bits/$tag.txt
if [ $rc = 0 ]; then cp build/arty.bit $A/bits/$tag.bit; md5sum $A/bits/$tag.bit | cut -c1-32 > $A/bits/$tag.md5; fi
