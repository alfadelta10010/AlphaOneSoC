#!/usr/bin/env bash
# Sandbox, no Vivado: yosys synth_xilinx pre-check of arty_top (pin sources + rtl/). Never replaces the Vivado build.
#   PINDIR=... scripts/yosys_check.sh [outdir]
set -eu
cd "$(dirname "$0")/.."
if [ -n "${OSS_CAD:-}" ]; then export PATH=$OSS_CAD/bin:$PATH; fi   # OSS_CAD = an oss-cad-suite install; empty: tools on PATH
PINDIR=${PINDIR:-../pin}; D=${1:-build/yosys}; mkdir -p $D
SRC="$(for f in $(grep -hv '^#' srclist.txt); do printf '%s/%s ' $PINDIR $f; done)"
export PATH; yosys -q -l $D/synth.log -p "read_verilog -sv -DSYNTHESIS scripts/xil_stubs.v $SRC rtl/arty_clk.v rtl/flash_bridge.v rtl/rf_top_fpga.v rtl/arty_top.v; \
  hierarchy -check -top arty_top; synth_xilinx -family xc7 -top arty_top; tee -o $D/stat.txt stat; check -assert" > $D/run.out 2>&1 || true
echo "--- warnings"; grep -iE "latch|multiple driver|logic loop|combinational loop|Warning:" $D/synth.log | sort | uniq -c | sort -rn | head -20
echo "--- check"; tail -5 $D/run.out
echo "--- cells"; grep -E "LUT[1-6]|FD[CPRS]E?|LATCH|LD |RAM32|RAM64|RAMB|DSP|CARRY4|MUXF|BUFG|MMCM|Number of cells|IBUF|OBUF|IOBUF" $D/stat.txt | head -40
