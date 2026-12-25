for id in Asia/Kolkata Asia/Calcutta Europe/Kiev US/Pacific America/Buenos_Aires EST5EDT EST PST GMT UTC Etc/UTC GMT+2 "GMT+0530" Nope/Zone "Pacific Time" "America/New_York" "PDT" "+05:30" "JST" "Z" "Africa/Asmera" "Asia/Katmandu"; do
  printf '%-22s ' "$id"; ./m explicit "$id" 2>&1 | grep -m1 -E "^ok|^nil|Fatal|crashed" | cut -c1-140
done
echo "== current/default with TZ"
for id in Asia/Calcutta US/Pacific Asia/Kolkata "" ":/etc/localtime" Nope/Zone EST5EDT "UTC0"; do
  for mode in current default; do printf '%-9s TZ=%-18s ' $mode "$id"; TZ="$id" ./m $mode 2>&1 | grep -E "^string|Fatal|crashed|current" | tr '\n' ' ' | cut -c1-200; echo; done
done
echo "== iso/calendar"; ./m calendar Asia/Calcutta 2>&1 | head -3 | cut -c1-200; ./m iso Asia/Calcutta 2>&1 | grep -E "^iso|Fatal|crashed" | head -2| cut -c1-200
