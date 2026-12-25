echo "no zoneinfo at all"; ls /usr/share/zoneinfo | head -2
for id in America/New_York UTC Asia/Kolkata; do
  for mode in current default; do printf '%-9s TZ=%-18s ' $mode "$id"; TZ="$id" ./m $mode 2>&1 | grep -E "^string|Fatal|crashed|current" | tr '\n' ' ' | cut -c1-200; echo; done
done
printf 'unset '; env -u TZ ./m current 2>&1 | grep -E "^string|crashed|current" | tr '\n' ' ' | cut -c1-200; echo
printf 'explicit GMT '; ./m explicit GMT 2>&1 | grep -m1 -E "^ok|^nil|crashed"
printf 'explicit NY '; ./m explicit America/New_York 2>&1 | grep -m1 -E "^ok|^nil|crashed"
