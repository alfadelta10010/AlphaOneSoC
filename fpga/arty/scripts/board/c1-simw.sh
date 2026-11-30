#!/bin/bash
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
C=$ARTY_WORK/c1; SIM=${ARTY_SIM:?ARTY_SIM = the bench-pins sim binary of the shipped tree}; cd $C/simref
for n in $(cd $C/repo/build/sw; ls -d embench-*); do
  mkdir simref/claim/$n 2>/dev/null || mkdir claim/$n 2>/dev/null || continue
  slot timeout 3000 $SIM +FLASH_FILE=$C/repo/build/sw/$n/flash.hex +UART_DIV=29 +MAX_CYCLES=4000000000 > $n.log 2>&1
  echo "$n $(grep -a SW-RESULT $n.log)" >> summary.txt
done
