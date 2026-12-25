cd /tmp/claude-0/s/709415252679/scratchpad/n6
for m in install2 prune restore install2prune; do
  for s in 0 1 2; do SHARD=$s/3 timeout 400 python3 -B fault2.py $m > fault-$m-$s.log 2>&1 & done; wait
  echo "$m done"
done
