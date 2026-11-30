#!/usr/bin/env bash
# usage: set2run.sh <tag> <T> prog...   (bitstream already loaded)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
tag=$1; T=$2; shift 2; A=$ARTY_WORK; O=$A/board/set2_$tag; mkdir -p $O
board_lock
for p in "$@"; do
  case $p in uart_hello|uart_linux|periph_access|syscon_reboot) b=96747;; *) b=113430;; esac
  $ARTY_PY $ARTY_TOOLS/flash.py -p $ARTY_TTY --no-verify --soc-baud $b --capture $O/$p.raw --cap-until ZZZZ --cap-timeout $T $A/set2/hex/$p.bin > $O/$p.log 2>&1
  r=$($ARTY_PY $ARTY_TOOLS/mbterm.py --file $O/$p.raw --prog $p 2>&1 | tail -1)
  echo "$p: $r"
done
