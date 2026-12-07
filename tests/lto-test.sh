#!/bin/sh
# platform: macOS-only -- runs the tree's ld64 on bitcode from clang22; on Mac OS X 10.9 (the mac-x86_64 slice)
#   usage: CCT_STAGE=DIR [CLANG22=DIR] sh tests/lto-test.sh
#          Proves the tree's ld64 links -flto output through clang22's libLTO.dylib (patch 0004): ld -v names
#          it; C and C++ built with -flto link and run; libLTO is found beside ld's own install before the
#          installed root (a tree laid out as ROOT/cctools beside ROOT/clang22); and an explicit -lto_library
#          is used as given, with no fallback. CLANG22 defaults to /usr/local/mavergreen/clang22. Exit 77
#          unless CCT_STAGE is set, the host is 10.9 and CLANG22 holds clang and lib/libLTO.dylib.
set -eu
[ -n "${CCT_STAGE:-}" ] || { echo "CCT_STAGE unset, skipping"; exit 77; }
[ "$(uname -s)/$(uname -r | cut -d. -f1)" = Darwin/13 ] || { echo "not Mac OS X 10.9, skipping"; exit 77; }
C="${CLANG22:-/usr/local/mavergreen/clang22}"
[ -x "$C/bin/clang" ] && [ -f "$C/lib/libLTO.dylib" ] || { echo "no clang22 with libLTO at $C, skipping"; exit 77; }
fail() { echo "FAIL: $*"; exit 1; }
T="$CCT_STAGE/usr/local/mavergreen/cctools"
w="$(mktemp -d "${TMPDIR:-/tmp}/cct-lto.XXXXXX")"; trap 'rm -rf "$w"' EXIT

"$T/bin/ld" -v > "$w/v" 2>&1 || true
grep -q '^LTO support using: LLVM version' "$w/v" || { cat "$w/v"; fail "ld -v names no libLTO"; }
echo "PASS ld -v: $(grep '^LTO support' "$w/v")"

printf 'static int sq(int x) { return x * x; }\nint helper(int);\nint main(void) { return helper(sq(3)) == 10 ? 0 : 1; }\n' > "$w/a.c"
printf 'int helper(int x) { return x + 1; }\n' > "$w/b.c"
"$C/bin/clang" -flto -c "$w/a.c" -o "$w/a.o" && "$C/bin/clang" -flto -c "$w/b.c" -o "$w/b.o" || fail "clang -flto -c"
# platform: 10.9's file(1) says "bit-code", newer ones "bitcode"; the bitcode wrapper's magic, 0x0B17C0DE, is neither
[ "$(od -An -tx1 -N4 "$w/a.o" | tr -d ' \n')" = dec0170b ] || fail "clang -flto made no bitcode"
"$C/bin/clang" -flto --ld-path="$T/bin/ld" "$w/a.o" "$w/b.o" -o "$w/c" || fail "ld64 could not link C bitcode"
"$w/c" || fail "the C program linked from bitcode did not exit 0"
echo "PASS C -flto"

# platform: with --ld-path clang22's driver bypasses portable-ld, which is what brings its own libc++
printf '#include <string>\n#include <iostream>\nstd::string g();\nint main() { std::cout << g() << "\\n"; return g() == "lto" ? 0 : 1; }\n' > "$w/m.cc"
printf '#include <string>\nstd::string g() { return "lto"; }\n' > "$w/g.cc"
"$C/bin/clang++" -flto -c "$w/m.cc" -o "$w/m.o" && "$C/bin/clang++" -flto -c "$w/g.cc" -o "$w/g.o" || fail "clang++ -flto -c"
"$C/bin/clang++" -flto --ld-path="$T/bin/ld" "$w/m.o" "$w/g.o" -Wl,-load_hidden,"$C/lib/libc++.a" -lc++abi -o "$w/cpp" \
  || fail "ld64 could not link C++ bitcode"
[ "$("$w/cpp")" = lto ] || fail "the C++ program linked from bitcode did not print lto"
echo "PASS C++ -flto"

mkdir -p "$w/root/clang22/lib"
cp -R "$T" "$w/root/cctools"
cp "$C/lib/libLTO.dylib" "$w/root/clang22/lib/libLTO.dylib"
DYLD_PRINT_LIBRARIES=1 "$w/root/cctools/bin/ld" -v > "$w/sib" 2>&1 || true
grep -q "$w/root/clang22/lib/libLTO.dylib" "$w/sib" || { grep -i lto "$w/sib"; fail "ld did not load the libLTO beside its own install"; }
echo "PASS libLTO beside ld's install"

if "$C/bin/clang" -flto --ld-path="$T/bin/ld" -Wl,-lto_library,"$w/none/libLTO.dylib" "$w/a.o" "$w/b.o" -o "$w/c2" > "$w/e" 2>&1; then
  fail "ld linked bitcode with -lto_library naming no file"
fi
grep -q "$w/none/libLTO.dylib" "$w/e" || { cat "$w/e"; fail "ld did not report the -lto_library it was given"; }
echo "PASS -lto_library is used as given"
