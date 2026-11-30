#!/usr/bin/env bash
# WO-A2 C2: builds in sequence under the slot gate. usage: vchain.sh <tree> "tag|F|BENCH|PLACE_DIR" ...
# (the RAM guard of scripts/board/vguard.sh is started per build, as chain_builds.sh does)
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
T=$1; shift; A=$ARTY_WORK; C=$A/c2
for v in "$@"; do
  IFS='|' read tag f bench pd <<< "$v"; R=$C/vr/$tag; rm -rf $R; mkdir -p $R
  (setsid nohup $T/fpga/arty/scripts/board/vguard.sh $R > /dev/null 2>&1 < /dev/null &)
  F=$f BENCH=$bench PLACE_DIR=$pd SLOT_NOKILL=1 slot_big $T/fpga/arty/scripts/bench/vjob.sh $T $R $tag > $R/job.log 2>&1
done
echo done > $C/vr/chain_$$.done
