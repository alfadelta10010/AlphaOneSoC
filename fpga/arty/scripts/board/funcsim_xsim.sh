#!/usr/bin/env bash
# usage: funcsim.sh <routed.dcp> <outdir> [tree] : funcsim netlist + xsim of tb_arty up to MAXCYC (boot + first PSRAM stores)
D=$1; O=$2; T=${3:-$HOME/regr/fpga-arty/a1/tree-45b6471}; mkdir -p $O; cd $O
export LOCPATH=$HOME/.locale; source ~/tools/Xilinx/2026.2/Vivado/settings64.sh
cat > fs.tcl <<TCL
open_checkpoint $D
write_verilog -mode funcsim -force $O/net.v
TCL
vivado -mode batch -nojournal -log fs.log -source fs.tcl > /dev/null 2>&1
P=$HOME/regr/fpga-arty/a1/pin
cp ~/regr/fpga-arty/a1/tb_fs.v tb_fs.v
xvlog -sv net.v $P/tb/qspi_pmod_model.v $P/tb/rp2350_uart_model.v tb_fs.v -d F_HZ=52631579 > xvlog.log 2>&1
xvlog -sv $XILINX_VIVADO/data/verilog/src/glbl.v >> xvlog.log 2>&1
xelab -L unisims_ver -debug off tb_arty glbl -s fs_sim >> xvlog.log 2>&1
xsim fs_sim -runall -testplusarg FLASH_FILE=$FLASH -testplusarg MAXCYC=${MAXCYC:-120000} > xsim.log 2>&1
echo done >> xsim.log
