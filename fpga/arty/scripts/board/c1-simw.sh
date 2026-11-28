#!/bin/bash
C=~/regr/fpga-arty/a1/c1; SIM=~/regr/glfr4x4/repo/build/sw/bench-pins/sim; cd $C/simref
for n in $(cd $C/repo/build/sw; ls -d embench-*); do
  mkdir simref/claim/$n 2>/dev/null || mkdir claim/$n 2>/dev/null || continue
  ~/regr/slot.sh timeout 3000 $SIM +FLASH_FILE=$C/repo/build/sw/$n/flash.hex +UART_DIV=29 +MAX_CYCLES=4000000000 > $n.log 2>&1
  echo "$n $(grep -a SW-RESULT $n.log)" >> summary.txt
done
