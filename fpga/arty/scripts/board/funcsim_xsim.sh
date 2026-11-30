#!/usr/bin/env bash
# usage: funcsim.sh <routed.dcp> <outdir> <tree> : funcsim netlist + xsim of tb_arty up to MAXCYC (boot + first PSRAM stores)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
D=$1; O=$2; T=${3:?tree root (git archive of the netlist commit)}; mkdir -p $O; cd $O
vivado_env
cat > fs.tcl <<TCL
open_checkpoint $D
write_verilog -mode funcsim -force $O/net.v
TCL
vivado -mode batch -nojournal -log fs.log -source fs.tcl > /dev/null 2>&1
P=$ARTY_PIN
cp ${TB_FS:-$ARTY_WORK/tb_fs.v} tb_fs.v
xvlog -sv net.v $P/tb/qspi_pmod_model.v $P/tb/rp2350_uart_model.v tb_fs.v -d F_HZ=52631579 > xvlog.log 2>&1
xvlog -sv $XILINX_VIVADO/data/verilog/src/glbl.v >> xvlog.log 2>&1
xelab -L unisims_ver -debug off tb_arty glbl -s fs_sim >> xvlog.log 2>&1
xsim fs_sim -runall -testplusarg FLASH_FILE=$FLASH -testplusarg MAXCYC=${MAXCYC:-120000} > xsim.log 2>&1
echo done >> xsim.log
