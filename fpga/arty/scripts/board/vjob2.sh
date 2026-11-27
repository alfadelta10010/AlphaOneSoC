#!/usr/bin/env bash
T=$1; R=$2; tag=$3; mkdir -p ~/regr/fpga-arty/a1/bits
ps -o sid= -p $$ | tr -d ' ' > $R/driver.sid
export LOCPATH=$HOME/.locale; source ~/tools/Xilinx/2026.2/Vivado/settings64.sh
cd $T/fpga/arty
make check-xdc && make bit BOARD=100t F_MHZ=${F:-52.63} FORCE_RDLATE=${RL:-0} FORCE_NOSTREAM=${NS:-0} IN_DELAY=${ID:-0} PINDIR=$HOME/regr/fpga-arty/a1/pin
rc=$?; echo $rc > $R/rc
if [ $rc = 0 ]; then cp build/arty.bit ~/regr/fpga-arty/a1/bits/$tag.bit; mkdir -p $R/rpt; cp build/*.rpt build/vivado.log $R/rpt/; grep "^arty:" build/vivado.log | head -1 > ~/regr/fpga-arty/a1/bits/$tag.txt; fi
