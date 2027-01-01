#!/usr/bin/env bash
# scripts/ask.sh without a lab: a small stand-in site on 127.0.0.1 answers in
# place of the web server. Four cases:
#   1. every request is answered: "other: 0", the server's name is counted, exit 0,
#      and the output is that one line
#   2. nothing listens on the port: every request is counted as "other", exit 1
#   3. stopped in the middle of a request, the way Ctrl-C stops it (the signal
#      reaches curl as well as the script): the request that was cut off is not
#      counted as a failure, exit 0
#   4. --slowest adds a second line with the longest time one request took: a
#      site that answers after 0.4 s gives a figure between 0.40 and 0.99 s
set -u
cd "$(dirname "$0")/.." || exit 2
tmp=$(mktemp -d); site_pid=""
trap '[ -n "$site_pid" ] && kill "$site_pid" 2>/dev/null; rm -rf "$tmp"' EXIT
rc=0
ok()   { echo "ok   $*"; }
fail() { echo "FAIL $*"; rc=1; }

# The stand-in site answers every GET with a page that has the app's "server:"
# line. The path says how long it waits first: /0 answers at once, /2 after 2 s.
cat > "$tmp/site.py" <<'SITE'
import http.server, os, sys, time

class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        time.sleep(float(self.path.strip("/") or 0))
        body = b"visits, release 1\nserver: stand-in\nvisits: 1\n"
        try:
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError:
            pass    # case 3 cuts a request off: nobody is left to answer

    def log_message(self, *args):
        pass

site = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(site.server_address[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
site.serve_forever()
SITE
python3 "$tmp/site.py" "$tmp/port" & site_pid=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || { echo "FAIL the stand-in site did not start"; exit 1; }
port=$(cat "$tmp/port")

out=$(scripts/ask.sh "http://127.0.0.1:$port/0" 2); code=$?
if [ "$code" = 0 ] && [ "$(printf '%s\n' "$out" | wc -l)" = 1 ] && printf '%s\n' "$out" | grep -Eq '^200: [1-9][0-9]*   other: 0   servers: stand-in [1-9][0-9]*$'; then
  ok "every request answered: $out"
else
  fail "every request answered: exit $code, output: $out"
fi

# Port 1 is a port nothing listens on.
out=$(scripts/ask.sh "http://127.0.0.1:1/" 1); code=$?
if [ "$code" = 1 ] && printf '%s\n' "$out" | grep -Eq '^200: 0   other: [1-9][0-9]*   servers: none$'; then
  ok "nothing answers: $out"
else
  fail "nothing answers: exit $code, output: $out"
fi

# Each request takes 2 s here, so a signal after 1 s arrives in the middle of
# the first one. Ctrl-C in a terminal sends INT to the script and to the curl
# it is waiting for. "set -m" makes that possible here: it gives the background
# job a process group of its own and leaves INT switched on for it.
set -m
scripts/ask.sh "http://127.0.0.1:$port/2" 60 > "$tmp/out" 2>&1 & ask_pid=$!
set +m
sleep 1
kill -INT -- "-$ask_pid"
wait "$ask_pid"; code=$?
out=$(grep '^200: ' "$tmp/out")
if [ "$code" = 0 ] && [ "$out" = "200: 0   other: 0   servers: none" ]; then
  ok "stopped in the middle of a request: the request that was cut off is not counted"
else
  fail "stopped in the middle of a request: exit $code, output: $(cat "$tmp/out")"
fi

# The site waits 0.4 s before each answer here. The line about the count stays
# as it is, and a second line names the longest time one request took.
out=$(scripts/ask.sh --slowest "http://127.0.0.1:$port/0.4" 2); code=$?
first=$(printf '%s\n' "$out" | sed -n 1p); second=$(printf '%s\n' "$out" | sed -n 2p)
if [ "$code" = 0 ] && [ "$(printf '%s\n' "$out" | wc -l)" = 2 ] \
   && printf '%s\n' "$first" | grep -Eq '^200: [1-9][0-9]*   other: 0   servers: stand-in [1-9][0-9]*$' \
   && printf '%s\n' "$second" | grep -Eq '^slowest: 0\.[4-9][0-9] s$'; then
  ok "--slowest: $second"
else
  fail "--slowest: exit $code, output: $out"
fi

# No request at all is not "0.00 s": with --slowest and nothing measured, the
# second line says so.
out=$(scripts/ask.sh --slowest "http://127.0.0.1:$port/0" 0); code=$?
if [ "$code" = 0 ] && [ "$(printf '%s\n' "$out" | sed -n 2p)" = "slowest: no request was made" ]; then
  ok "--slowest with no request: says so"
else
  fail "--slowest with no request: exit $code, output: $out"
fi

[ "$rc" -eq 0 ] && echo "ask: PASS" || echo "ask: FAIL"
exit "$rc"
