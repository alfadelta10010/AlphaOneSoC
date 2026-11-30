#!/usr/bin/env bash
# Sandbox: golden / smoke run of tb_arty (arty_top under SIM, real fyracore). usage: scripts/run_sim.sh <cfg 0..3> [icarus|vl]
# env: PINDIR (the pin's src/ and tb/, default ../pin), F_MHZ (52.631579), MAXCYC, OUT (default build/<tool>)
set -eu
cd "$(dirname "$0")/.."
CFG=${1:?cfg 0..3}; TOOL=${2:-icarus}
F_HZ=${F_HZ:-52631579}
PINDIR=${PINDIR:-../pin}
if [ -n "${OSS_CAD:-}" ]; then export PATH=$OSS_CAD/bin:$PATH; fi   # OSS_CAD = an oss-cad-suite install; empty: tools on PATH
D=${OUT:-build/$TOOL}; mkdir -p $D/cfg$CFG
make -s -C fw F_CLK=$F_HZ CFG=$CFG OUT=$PWD/$D/cfg$CFG/fw > $D/cfg$CFG/fw.log 2>&1
SRC="$(for f in $(grep -hv '^#' srclist.txt); do printf '%s/%s ' $PINDIR $f; done)"
FILES="$SRC rtl/arty_clk.v rtl/flash_bridge.v rtl/rf_top_fpga.v rtl/arty_top.v $PINDIR/tb/qspi_pmod_model.v $PINDIR/tb/rp2350_uart_model.v sim/tb_arty.v"
ARGS="+FLASH_FILE=$PWD/$D/cfg$CFG/fw.hex +GOLDEN=$D/cfg$CFG/golden.txt +MAXCYC=${MAXCYC:-300000000} ${PLUS:-}"
if [ $TOOL = icarus ]; then
    [ -s $D/tb.vvp ] || /usr/bin/iverilog -g2012 -s tb_arty -DSIM -DF_HZ=$F_HZ -o $D/tb.vvp $FILES > $D/compile.log 2>&1
    /usr/bin/vvp -n $D/tb.vvp $ARGS > $D/cfg$CFG/sim.log 2>&1 || true
else
    [ -x $D/obj/tb_vl ] || verilator --binary --timing -j 2 -Wno-fatal -Wno-lint --top-module tb_arty -DSIM -DF_HZ=$F_HZ \
        --Mdir $D/obj -o tb_vl $FILES > $D/compile.log 2>&1
    $D/obj/tb_vl $ARGS > $D/cfg$CFG/sim.log 2>&1 || true
fi
grep -E "SIM DONE|SIM TIMEOUT" $D/cfg$CFG/sim.log || echo "no SIM DONE line"
echo "assertions/errors: $(grep -cE 'ASSERT|ERROR|FAIL ' $D/cfg$CFG/sim.log)"
