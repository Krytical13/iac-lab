#!/usr/bin/env bash
# How tests/app-lab.sh reads the app's page, without a lab: the two functions that
# do the reading (ask, ten_visits) are cut out of that script and run against a
# stand-in curl on PATH. Two cases:
#   1. ten pages from two servers, the count one higher each time: accepted
#   2. a page whose "visits:" line is not a number: the test stops and says so, and
#      nothing written on that line is run. bash does arithmetic on the CONTENT of a
#      variable, so text such as a[$(some command)] in a sum would run the command;
#      what a server answers must be checked before it is counted with.
set -u
cd "$(dirname "$0")/.." || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rc=0
ok()   { echo "ok   $*"; }
fail() { echo "FAIL $*"; rc=1; }

sed -n '/^ask() {/,/^}/p; /^ten_visits() {/,/^}/p' tests/app-lab.sh > "$tmp/functions.sh"
grep -q '^ask() {' "$tmp/functions.sh" && grep -q '^ten_visits() {' "$tmp/functions.sh" \
  || { echo "FAIL tests/app-lab.sh no longer has the functions ask and ten_visits"; echo "app-lab-page: FAIL"; exit 1; }

# Stand-in curl: answers with the next page of $FAKE_PAGES (pages are separated by a
# line holding only ---), then the status code 200 on a line of its own, as
# curl -w '\n%{http_code}' does.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
n=$(cat "$FAKE_COUNTER" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_COUNTER"
awk -v want="$n" 'BEGIN { page = 1 } $0 == "---" { page++; next } page == want { print }' "$FAKE_PAGES"
printf '200'
FAKE
chmod +x "$tmp/bin/curl"

run() { # run PAGES-FILE: sets out and code
  : > "$tmp/counter"
  out=$(cd "$tmp" && PATH="$tmp/bin:$PATH" FAKE_PAGES="$1" FAKE_COUNTER="$tmp/counter" bash -c '
    die() { echo "FAIL: $*"; exit 1; }
    web_ip=198.51.100.10; web=web-01; apps="app-01 app-02"
    . "$1"
    ten_visits && echo "ten visits accepted"
  ' _ "$tmp/functions.sh" 2>&1); code=$?
}

# 1. the pages a healthy stack gives
for i in 1 2 3 4 5 6 7 8 9 10; do
  printf 'server: app-0%s\nvisits: %s\n---\n' "$(( (i % 2) + 1 ))" "$((40 + i))"
done > "$tmp/good.pages"
run "$tmp/good.pages"
if [ "$code" -eq 0 ] && [ "$out" = "ten visits accepted" ]; then ok "ten pages, two servers, the count one higher each time: accepted"
else fail "ten good pages were not accepted (exit $code): $out"; fi

# 2. a count that is not a number, and would run a command if it were added to
printf 'server: app-01\nvisits: x[$(touch %s/ran)]\n---\nserver: app-02\nvisits: 2\n---\n' "$tmp" > "$tmp/bad.pages"
run "$tmp/bad.pages"
if [ -e "$tmp/ran" ]; then fail "text on the visits: line was run as a command"
elif [ "$code" -eq 0 ]; then fail "a count that is not a number was accepted: $out"
elif ! echo "$out" | grep -q 'not a number'; then fail "the test stopped, but not with a message about the number: $out"
else ok "a count that is not a number: stopped with a message, nothing was run"; fi

[ "$rc" -eq 0 ] && echo "app-lab-page: PASS" || echo "app-lab-page: FAIL"
exit $rc
