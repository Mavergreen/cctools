#!/bin/sh
# platform: host-agnostic
set -eu
usage() { echo "usage: sh build/pin-source-tarball.sh [--check] NAME -- NAME is cctools-port or libdispatch; --check writes nothing. Exits 0 current or written, 3 --check found it stale, 1 any failure, 2 usage" >&2; exit 2; }
CHECK=0
[ "${1:-}" = --check ] && { CHECK=1; shift; }
[ $# -eq 1 ] || usage
NAME=$1
case "$NAME" in
  cctools-port) repo=https://github.com/tpoechtrager/cctools-port ;;
  libdispatch) repo=https://github.com/swiftlang/swift-corelibs-libdispatch ;;
  *) usage ;;
esac
T=""; want=""
trap 'rc=$?; [ -z "$T" ] || rm -rf "$T"; [ "$rc" = "$want" ] || rc=1; exit "$rc"' EXIT
trap 'want=130; exit 130' INT
trap 'want=143; exit 143' TERM
finish() { want=$1; exit "$1"; }
fail() { echo "FAIL: $*" >&2; finish 1; }
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/lib.sh"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
PINS="$MAVERICKS_ROOT/components/$NAME"
ref="$(awk '{ print $1 }' "$PINS/version")"
digest="$(awk '{ print $2 }' "$PINS/version")"
pinned="$(tr -d '[:space:]' < "$PINS/sha256")"
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-source-tarball.XXXXXX")"
url="$(sh "$SHIPYARD_SCRIPTS/fetch_pinned_source.sh" --url "$repo" "$digest")" || fail "shipyard has no tarball URL for $repo at '$digest'"
echo "==> $NAME: $url"
shipyard_curl "$url" "$T/src.tar.gz" || fail "could not fetch $url"
sha="$(shasum -a 256 < "$T/src.tar.gz" | cut -c1-64)"
mkdir -p "$T/x" && tar xzf "$T/src.tar.gz" -C "$T/x" || fail "could not extract $url"
top="$(ls -A "$T/x")"
[ -d "$T/x/$top" ] && [ "$(printf '%s\n' "$top" | wc -l | tr -d ' ')" = 1 ] || fail "$url holds more than one directory: $top"
tree="$T/x/$top"
# platform: git status never looks at an entry named .git and never reports an empty directory, so a
#           tarball could carry either unseen. Neither is in a commit's tree (neither repository has a
#           submodule, whose gitlink git archive writes as an empty directory).
extra="$(find "$tree" \( -name .git -o -type d -empty \) -print | head -5)"
[ -z "$extra" ] || { printf '%s\n' "$extra" >&2; fail "$url is not commit $digest's tree: it holds the .git or empty directory above"; }
sh "$SHIPYARD_SCRIPTS/clone_pinned.sh" "$repo" "$ref" "$digest" "$T/clone" || fail "could not clone $repo at $digest"
# platform: a macOS clone's core.ignorecase=true would pass a name that differs only in case; these are
#           set rather than left to the host's git, so the comparison is the same on every host.
diffs="$(git -c core.precomposeunicode=false -c core.ignorecase=false -c core.autocrlf=false -c core.fileMode=true \
  -c core.symlinks=true --git-dir="$T/clone/.git" --work-tree="$tree" status --porcelain --untracked-files=all --ignored)" \
  || fail "git could not compare $url with commit $digest"
[ -z "$diffs" ] || { printf '%s\n' "$diffs" | head -20 >&2; fail "$url is not commit $digest's tree (the differences above)"; }
echo "    $sha (the commit's tree, file for file)"
[ "$pinned" = "$sha" ] && { echo "$NAME/sha256: unchanged"; finish 0; }
if [ "$CHECK" = 1 ]; then
  echo "FAIL: components/$NAME/sha256 is $pinned, but $url is $sha -- run sh build/pin-source-tarball.sh $NAME and commit it" >&2
  finish 3
fi
echo "$sha" > "$PINS/sha256" || fail "could not write components/$NAME/sha256"
echo "$NAME/sha256: wrote $sha"
finish 0
