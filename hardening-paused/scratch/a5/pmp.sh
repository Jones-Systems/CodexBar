#!/bin/bash
# pmp.sh N INTERVAL -- cmd... : sample stacks of the busiest thread via /proc + gdb attach
N=$1; I=$2; shift 3
OUT=$(mktemp -d /tmp/claude-0/s/709415252679/scratchpad/n5/pmp.XXXX)
"$@" > $OUT/stdout 2>&1 &
P=$!
sleep 0.15
for i in $(seq 1 $N); do
  kill -0 $P 2>/dev/null || break
  gdb -nx -batch -p $P -ex "set print frame-arguments none" -ex "thread apply all bt 45" > $OUT/s$i 2>/dev/null
  sleep $I
done
wait $P
echo $OUT
