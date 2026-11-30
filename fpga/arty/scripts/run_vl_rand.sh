#!/usr/bin/env bash
# Sandbox: random-power-up check. The FPGA starts every flop at 0, the ASIC starts random. Build the bench with
# Verilator --x-assign unique --x-initial unique and run cfg1 with random reset values for each seed; pass = ALL PASS
# and non-INFO lines identical to golden/cfg1.txt.   usage: scripts/run_vl_rand.sh [seed ...]  (default: 1 2)
# Output: build/vlr/seed$S/{golden.txt,sim.log,verdict.txt}. Heavy: run it through your batch gate, if any.
set -eu
cd "$(dirname "$0")/.."
if [ -n "${OSS_CAD:-}" ]; then export PATH=$OSS_CAD/bin:$PATH; fi   # OSS_CAD = an oss-cad-suite install; empty: tools on PATH
SEEDS=${*:-1 2}
CFG=1
F_HZ=${F_HZ:-52631579}
PINDIR=${PINDIR:-../pin}
D=build/vlr; mkdir -p $D
make -s -C fw F_CLK=$F_HZ CFG=$CFG OUT=$PWD/$D/fw > $D/fw.log 2>&1
SRC="$(for f in $(grep -hv '^#' srclist.txt); do printf '%s/%s ' $PINDIR $f; done)"
OBJ=$D/obj
verilator --binary --timing -j 2 -Wno-fatal -Wno-lint --x-assign unique --x-initial unique \
    --top-module tb_arty -DSIM -DF_HZ=$F_HZ --Mdir $OBJ -o tb_vl $SRC \
    rtl/arty_clk.v rtl/flash_bridge.v rtl/rf_top_fpga.v rtl/arty_top.v \
    $PINDIR/tb/qspi_pmod_model.v $PINDIR/tb/rp2350_uart_model.v sim/tb_arty.v > $D/compile.log 2>&1
for S in $SEEDS; do
    R=$D/seed$S; mkdir -p $R
    $OBJ/tb_vl +FLASH_FILE=$PWD/$D/fw.hex +GOLDEN=$R/golden.txt +MAXCYC=${MAXCYC:-300000000} \
        +verilator+rand+reset+2 +verilator+seed+$S > $R/sim.log 2>&1 || true
    {
      grep -E "SIM DONE|SIM TIMEOUT" $R/sim.log || echo "no SIM DONE line"
      echo "ALL PASS lines: $(grep -c 'ALL PASS' $R/golden.txt)"
      echo "assertions/errors: $(grep -cE 'ASSERT|ERROR|FAIL ' $R/sim.log)"
      if diff <(grep -v '^INFO' golden/cfg$CFG.txt) <(grep -v '^INFO' $R/golden.txt) > $R/diff.txt; then
          echo "non-INFO diff vs golden/cfg$CFG.txt: identical"
      else echo "non-INFO diff vs golden/cfg$CFG.txt: DIFFERS (see diff.txt)"; fi
    } > $R/verdict.txt
    cat $R/verdict.txt
done
