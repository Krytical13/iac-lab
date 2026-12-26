#!/usr/bin/env bash
# scripts/push-images.sh without a host: ssh and scp are replaced by stand-ins on PATH,
# so this runs anywhere and copies nothing. Three cases:
#   1. a file the host does not have yet is copied (the stand-in ssh exits 1 with no
#      output, which is what a host answers when asked for the checksum of a missing file)
#   2. a file the host already has, with the same checksum, is skipped
#   3. a host that cannot be reached stops the script with a message and copies nothing
set -u
cd "$(dirname "$0")/.." || exit 2
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rc=0
ok()   { echo "ok   $*"; }
fail() { echo "FAIL $*"; rc=1; }

mkdir -p "$tmp/bin" "$tmp/cache/seeds"
printf 'image' > "$tmp/cache/test.vhdx"
printf 'seed'  > "$tmp/cache/seeds/test-seed.iso"

# Stand-in ssh: behaves as $FAKE_SSH says. Stand-in scp: writes one line per call.
cat > "$tmp/bin/ssh" <<'FAKE'
#!/usr/bin/env bash
case "$FAKE_SSH" in
  missing)     exit 1 ;;                       # the file is not on the host
  unreachable) echo "ssh: connect to host: timed out" >&2; exit 255 ;;
  present)     # answer with the checksum of the local file of the same name
    cmd=$(printf '%s' "${@: -1}" | base64 -d | iconv -f UTF-16LE -t UTF-8)
    name=$(printf '%s' "$cmd" | grep -o "[A-Za-z0-9._-]*\.\(vhdx\|iso\)" | head -1)
    f=$(find "$FAKE_CACHE" -name "$name" | head -1)
    sha256sum "$f" | cut -d' ' -f1 | tr 'a-f' 'A-F' | tr 'A-F' 'a-f'; exit 0 ;;
esac
FAKE
cat > "$tmp/bin/scp" <<'FAKE'
#!/usr/bin/env bash
echo "${@: -1}" >> "$FAKE_SCP_LOG"
FAKE
chmod +x "$tmp/bin/ssh" "$tmp/bin/scp"

run() { # run CASE: sets out, code, copies
  : > "$tmp/scp.log"
  out=$(PATH="$tmp/bin:$PATH" FAKE_SSH="$1" FAKE_CACHE="$tmp/cache" FAKE_SCP_LOG="$tmp/scp.log" \
        scripts/push-images.sh admin@hyperv-host --cache "$tmp/cache" 2>&1); code=$?
  copies=$(wc -l < "$tmp/scp.log")
}

run missing
[ "$code" = 0 ] && ok "new files: exit 0" || fail "new files: exit $code (expected 0). Output: $out"
[ "$copies" = 2 ] && ok "new files: both copied" || fail "new files: $copies copied (expected 2)"
case "$out" in *"done: "*"1 image(s) and 1 seed(s)"*) ok "new files: the closing line counts 1 image and 1 seed" ;; *) fail "new files: no closing line. Output: $out" ;; esac
grep -q 'C:/HyperV/Images/seeds/test-seed.iso$' "$tmp/scp.log" && ok "new files: the seed goes to Images/seeds" || fail "new files: seed target is $(tail -1 "$tmp/scp.log")"

run present
[ "$code" = 0 ] && [ "$copies" = 0 ] && ok "files the host has: nothing copied, exit 0" || fail "files the host has: exit $code, $copies copied (expected 0 and 0). Output: $out"
[ "$(printf '%s\n' "$out" | grep -c '^have ')" = 2 ] && ok "files the host has: two 'have' lines" || fail "files the host has: output was: $out"

run unreachable
[ "$code" != 0 ] && [ "$copies" = 0 ] && ok "unreachable host: stops, nothing copied" || fail "unreachable host: exit $code, $copies copied (expected a failure and 0)"
case "$out" in *"SSH"*) ok "unreachable host: the message names SSH" ;; *) fail "unreachable host: no message about SSH. Output: $out" ;; esac

[ "$rc" -eq 0 ] && echo "push-images: PASS" || echo "push-images: FAIL"
exit "$rc"
