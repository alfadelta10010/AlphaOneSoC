#!/usr/bin/env bash
R=$1; while [ ! -s $R/driver.sid ]; do sleep 2; done; sid=$(cat $R/driver.sid)
while ps -eo sid= | grep -qw "$sid"; do
  mb=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  if [ $mb -lt 3072 ]; then echo "$(date -Is) kill sid=$sid avail=${mb}MB" >> $R/guard.log; pkill -9 -s $sid; break; fi
  r=$(ps -s $sid -o rss= | awk '{t+=$1} END{print t+0}'); [ $r -gt ${pk:-0} ] && { pk=$r; echo $pk > $R/peak_rss_kb; }
  sleep 5
done
