#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
git --version >/dev/null 2>&1 || { echo "no git that runs -- skipping"; exit 77; }
[ -f "$ROOT/build/pins-bot.sh" ] || fail "build/pins-bot.sh does not exist"
T="$(mktemp -d "${TMPDIR:-/tmp}/pins-bot.XXXXXX")"
trap 'rm -rf "$T"' EXIT
R="$T/repo"
mkdir -p "$R/build"
cp "$ROOT/build/pins-bot.sh" "$R/build/"
for n in cctools-port libdispatch clang22; do
  mkdir -p "$R/components/$n"; cp "$ROOT/components/$n/"* "$R/components/$n/"
done
git -C "$R" init -q; git -C "$R" config user.email t@t; git -C "$R" config user.name t
git -C "$R" add -A; git -C "$R" commit -qm main; git -C "$R" branch -m main
bot() { ( cd "$R" && sh build/pins-bot.sh "$@" ); }
Z=0000000000000000000000000000000000000000000000000000000000000000
E=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
C1=1111111111111111111111111111111111111111

echo "-- moved: another pin is not a tarball pin; a moved cctools-port is, even after main moved on"
git -C "$R" checkout -q -b renovate/clang; echo 22.1.8-mavericks.99 > "$R/components/clang22/version"; git -C "$R" commit -qam clang
if bot moved main > "$T/out"; then fail "a clang22 bump counted as a tarball pin: $(cat "$T/out")"; fi
git -C "$R" checkout -q main; echo "$Z" > "$R/components/libdispatch/sha256"; git -C "$R" commit -qam later
git -C "$R" checkout -q -b renovate/cctools HEAD~1
echo "9999.1.1-ld64-1.1 $C1" > "$R/components/cctools-port/version"; git -C "$R" commit -qam cctools
[ "$(bot moved main)" = cctools-port ] || fail "moved printed [$(bot moved main)], not cctools-port"

echo "-- apply: the named sha256 file, nothing else; unchanged when it holds the value; refusals write nothing"
git -C "$R" status --porcelain > "$T/clean"
[ "$(bot apply cctools-port=$Z)" = changed ] || fail "apply did not say changed"
[ "$(cat "$R/components/cctools-port/sha256")" = "$Z" ] || fail "cctools-port/sha256 not written"
[ "$(git -C "$R" status --porcelain)" = " M components/cctools-port/sha256" ] || fail "apply touched: $(git -C "$R" status --porcelain)"
[ "$(bot apply cctools-port=$Z)" = unchanged ] || fail "a second apply of the same value changed the file"
git -C "$R" checkout -q -- components
for bad in "clang22=$Z" "../x=$Z" "cctools-port=${Z%0}" "cctools-port=$Z cctools-port=$E" "cctools-port=\$(touch $T/pwned)" "cctools-port"; do
  # shellcheck disable=SC2086
  if bot apply $bad > /dev/null 2>&1; then fail "applied [$bad]"; fi
  [ -z "$(git -C "$R" status --porcelain)" ] || fail "a refused [$bad] wrote: $(git -C "$R" status --porcelain)"
done
[ ! -e "$T/pwned" ] || fail "apply ran a value"
if bot apply "cctools-port=$Z" "libdispatch=xyz" > /dev/null 2>&1; then fail "applied a set with one bad value"; fi
[ -z "$(git -C "$R" status --porcelain)" ] || fail "a refused set wrote its good half"

echo "-- fill: nothing moved, nothing; --check 0 nothing; 3 writes and prints NAME=SHA; anything else fails, writing nothing"
cat > "$R/build/pin-source-tarball.sh" <<'STUB'
#!/bin/sh
echo "$*" >> "$STUB_LOG"
case "$1" in --check) exit "$STUB_CHECK" ;; esac
[ "$STUB_WRITE" = 0 ] || exit "$STUB_WRITE"
echo "$STUB_SHA" > "components/$1/sha256"
STUB
export STUB_LOG="$T/log" STUB_SHA="$E"
run_fill() { : > "$STUB_LOG"; STUB_CHECK=$1 STUB_WRITE=$2; export STUB_CHECK STUB_WRITE; bot fill main 2> "$T/err"; }
git -C "$R" checkout -q renovate/clang
[ -z "$(run_fill 3 0)" ] && [ ! -s "$T/log" ] || fail "fill on a clang22 bump ran the pin script or printed"
git -C "$R" checkout -q renovate/cctools
[ -z "$(run_fill 0 0)" ] || fail "fill printed with a current pin"
[ "$(cat "$T/log")" = "--check cctools-port" ] || fail "fill with a current pin ran: $(cat "$T/log")"
[ "$(run_fill 3 0)" = "cctools-port=$E" ] || fail "fill on a stale pin printed [$(run_fill 3 0)]"
[ "$(sed -n 2p "$T/log")" = "cctools-port" ] || fail "fill did not write the stale pin: $(cat "$T/log")"
git -C "$R" checkout -q -- components
if run_fill 1 0 > "$T/out"; then fail "fill succeeded when --check errored"; fi
[ ! -s "$T/out" ] && [ -z "$(git -C "$R" status --porcelain -- components)" ] || fail "fill after a --check error printed or wrote"
if run_fill 3 1 > "$T/out"; then fail "fill succeeded when the write failed"; fi
[ ! -s "$T/out" ] || fail "fill after a failed write printed: $(cat "$T/out")"
git -C "$R" checkout -q -- components

echo "-- fill: both pins moved, both written, in a fixed order"
echo "swift-6.2.4-RELEASE $C1" > "$R/components/libdispatch/version"; git -C "$R" commit -qam libdispatch
[ "$(run_fill 3 0)" = "cctools-port=$E libdispatch=$E" ] || fail "fill on two stale pins printed [$(run_fill 3 0)]"

echo "OK pins-bot-test"
