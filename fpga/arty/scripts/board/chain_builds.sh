#!/usr/bin/env bash
# "tag|PLACE_DIR|IO_CONSTR|RL|NS|F|IN_DELAY"
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
T=$1; A=$ARTY_WORK; shift
for v in "$@"; do
  IFS='|' read tag pd ioc rl ns f id <<< "$v"; R=$A/vr/$tag; rm -rf $R; mkdir -p $R
  (setsid nohup "$(dirname "$0")"/vguard.sh $R > /dev/null 2>&1 < /dev/null &)
  PLACE_DIR=$pd IO_CONSTR=$ioc RL=$rl NS=$ns F=$f ID=${id:-0} SLOT_NOKILL=1 slot_big "$(dirname "$0")"/vjob2.sh $T $R $tag > $R/job.log 2>&1
done
echo done > $A/vr/chain4_$$.done
