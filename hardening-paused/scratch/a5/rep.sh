#!/bin/bash
# rep.sh HOME N : N times fresh + 3 refreshes; prints totals
S=/tmp/claude-0/s/709415252679/scratchpad/n5
for i in $(seq 1 $2); do rm -rf $1/.cache; o=""; for j in 1 2 3; do o="$o $($S/tools/hb $1 cost --provider codex --days 20 --format json --refresh | python3 -c 'import json,sys; p=json.load(sys.stdin)[0]; print(p["totals"]["totalTokens"],p["coverage"]["unmetered"],p["historyCoverageIsEstablished"],sep="/")')"; done; echo "$o"; done
