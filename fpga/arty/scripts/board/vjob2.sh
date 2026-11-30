#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
T=$1; R=$2; tag=$3; mkdir -p $ARTY_WORK/bits
ps -o sid= -p $$ | tr -d ' ' > $R/driver.sid
vivado_env
cd $T/fpga/arty
make check-xdc && make bit BOARD=100t F_MHZ=${F:-52.63} FORCE_RDLATE=${RL:-0} FORCE_NOSTREAM=${NS:-0} IN_DELAY=${ID:-0} PINDIR=$ARTY_PIN
rc=$?; echo $rc > $R/rc
if [ $rc = 0 ]; then cp build/arty.bit $ARTY_WORK/bits/$tag.bit; mkdir -p $R/rpt; cp build/*.rpt build/vivado.log $R/rpt/; grep "^arty:" build/vivado.log | head -1 > $ARTY_WORK/bits/$tag.txt; fi
