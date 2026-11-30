#!/usr/bin/env bash
# WO-A2 C2: one Vivado build of a bench variant. Run through the batch gate, $ARTY_SLOT --big (see vchain.sh).
#   env: F (MHz, default 52.63), BENCH (default 1), PLACE_DIR; IO_CONSTR=1 always (arty_io.xdc, bounds rescaled with the clock)
#   usage: vjob.sh <tree> <rundir> <tag>      -> $ARTY_WORK/bits/<tag>.bit (+ .txt WNS/WHS, .md5), reports in <rundir>/rpt
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
T=$1; R=$2; tag=$3; A=$ARTY_WORK; mkdir -p $A/bits $R
ps -o sid= -p $$ | tr -d ' ' > $R/driver.sid
export IO_CONSTR=1; vivado_env
cd $T/fpga/arty && rm -rf build && mkdir -p build
make check-xdc && make bit BOARD=100t F_MHZ=${F:-52.63} BENCH=${BENCH:-1} PINDIR=$ARTY_PIN
rc=$?; echo $rc > $R/rc
mkdir -p $R/rpt; cp build/*.rpt build/vivado.log $R/rpt/ 2>/dev/null
grep "^arty:" build/vivado.log | head -2 > $A/bits/$tag.txt
if [ $rc = 0 ]; then cp build/arty.bit $A/bits/$tag.bit; md5sum $A/bits/$tag.bit | cut -c1-32 > $A/bits/$tag.md5; fi
