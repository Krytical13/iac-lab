#!/usr/bin/env bash
# ask.sh — ask a URL again and again and count the answers.
#
#   scripts/ask.sh [--slowest] <url> <seconds>
#   e.g. scripts/ask.sh https://192.168.1.101/ 30
#
# One request every 0.2 s for <seconds> seconds (or until Ctrl-C), then one line:
#   200: 148   other: 0   servers: app-lab-01 74, app-lab-02 74
# "other" counts every answer that was not 200, and every request that got no
# answer at all. The server names are read from the page's "server:" line.
# -k: the lab's certificate is self-signed. Exit code 1 if "other" is not 0,
# so a script can tell whether every visitor was served.
# --slowest adds a second line: the longest time one request took, answered or
# not. A visitor who waited a second for the page was served, so "other" does
# not count them. This line does:
#   slowest: 1.04 s
set -u
slowest=0
[ "${1:-}" = --slowest ] && { slowest=1; shift; }
[ $# -eq 2 ] || { sed -n '2,16p' "$0" >&2; exit 2; }
url=$1; seconds=$2
case "$seconds" in ''|*[!0-9]*) echo "seconds must be a whole number" >&2; exit 2 ;; esac

ok=0; other=0; stop=0; longest=0
declare -A by_server
trap 'stop=1' INT TERM

end=$((SECONDS + seconds))
while [ "$stop" -eq 0 ] && [ "$SECONDS" -lt "$end" ]; do
  answer=$(curl -sk -m 3 -w '\n%{http_code} %{time_total}' "$url" 2>/dev/null); curl_exit=$?
  # Ctrl-C and kill reach curl as well as this script (an exit code above 128
  # means a signal ended it). A request they cut off is not an answer.
  [ "$stop" -eq 1 ] && [ "$curl_exit" -gt 128 ] && break
  last=${answer##*$'\n'}; code=${last%% *}; took=${last##* }
  # curl reports seconds with six decimals (1.040379). Kept here as whole
  # milliseconds, because the shell only counts in whole numbers.
  if [[ "$took" =~ ^([0-9]+)\.([0-9]{3}) ]]; then
    ms=$(( 10#${BASH_REMATCH[1]} * 1000 + 10#${BASH_REMATCH[2]} ))
    [ "$ms" -gt "$longest" ] && longest=$ms
  fi
  if [ "$code" = 200 ]; then
    ok=$((ok + 1))
    server=$(printf '%s\n' "$answer" | sed -n 's/^server: //p' | head -1)
    [ -n "$server" ] && by_server[$server]=$(( ${by_server[$server]:-0} + 1 ))
  else
    other=$((other + 1))
  fi
  sleep 0.2
done

servers=""
for name in $(printf '%s\n' "${!by_server[@]}" | sort); do
  servers="$servers${servers:+, }$name ${by_server[$name]}"
done
echo "200: $ok   other: $other   servers: ${servers:-none}"
if [ "$slowest" -eq 1 ]; then
  if [ $((ok + other)) -eq 0 ]; then
    echo "slowest: no request was made"
  else
    printf 'slowest: %d.%02d s\n' $((longest / 1000)) $((longest % 1000 / 10))
  fi
fi
[ "$other" -eq 0 ]
