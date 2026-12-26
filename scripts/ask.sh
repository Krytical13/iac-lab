#!/usr/bin/env bash
# ask.sh — ask a URL again and again and count the answers.
#
#   scripts/ask.sh <url> <seconds>
#   e.g. scripts/ask.sh https://192.168.1.101/ 30
#
# One request every 0.2 s for <seconds> seconds (or until Ctrl-C), then one line:
#   200: 148   other: 0   servers: app-lab-01 74, app-lab-02 74
# "other" counts every answer that was not 200, and every request that got no
# answer at all. The server names are read from the page's "server:" line.
# -k: the lab's certificate is self-signed. Exit code 1 if "other" is not 0,
# so a script can tell whether every visitor was served.
set -u
[ $# -eq 2 ] || { sed -n '2,12p' "$0" >&2; exit 2; }
url=$1; seconds=$2
case "$seconds" in ''|*[!0-9]*) echo "seconds must be a whole number" >&2; exit 2 ;; esac

ok=0; other=0; stop=0
declare -A by_server
trap 'stop=1' INT TERM

end=$((SECONDS + seconds))
while [ "$stop" -eq 0 ] && [ "$SECONDS" -lt "$end" ]; do
  answer=$(curl -sk -m 3 -w '\n%{http_code}' "$url" 2>/dev/null); curl_exit=$?
  # Ctrl-C and kill reach curl as well as this script (an exit code above 128
  # means a signal ended it). A request they cut off is not an answer.
  [ "$stop" -eq 1 ] && [ "$curl_exit" -gt 128 ] && break
  code=${answer##*$'\n'}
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
[ "$other" -eq 0 ]
