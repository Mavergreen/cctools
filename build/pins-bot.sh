#!/bin/sh
# platform: host-agnostic
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
NAMES="cctools-port libdispatch"
USAGE="usage: sh build/pins-bot.sh moved <base-ref> | apply NAME=<64 hex>... | fill <base-ref> -- NAME is one of: $NAMES. moved: exit 0 printing, one per line, each NAME whose components/NAME/version differs from where the branch left <base-ref>, else 1. apply: writes components/NAME/sha256 for each, refusing any other NAME, a value that is not 64 hex digits or a NAME given twice (writing nothing then), printing changed or unchanged. fill: for each moved NAME whose build/pin-source-tarball.sh --check NAME exits 3, writes it; prints NAME=<hash> for those, space-separated, or nothing; any other status exits 1 having printed nothing"
hex64() { case "$1" in *[!0-9a-f]*|'') return 1 ;; esac; [ "${#1}" -eq 64 ]; }
case "${1:-}" in
  moved)
    [ $# -eq 2 ] || { echo "$USAGE" >&2; exit 2; }
    base="$(git -C "$HERE" merge-base "$2" HEAD)" || { echo "pins-bot: no merge base with $2" >&2; exit 2; }
    found=1
    for n in $NAMES; do
      git -C "$HERE" diff --quiet "$base" HEAD -- "components/$n/version" || { echo "$n"; found=0; }
    done
    exit "$found" ;;
  apply)
    shift; [ $# -gt 0 ] || { echo "$USAGE" >&2; exit 2; }
    seen=" "
    for kv in "$@"; do
      case "$kv" in *=*) ;; *) echo "pins-bot: '$kv' is not NAME=<sha256>" >&2; exit 1 ;; esac
      k="${kv%%=*}"; v="${kv#*=}"
      case " $NAMES " in *" $k "*) ;; *) echo "pins-bot: '$k' is not a tarball pin ($NAMES)" >&2; exit 1 ;; esac
      case "$seen" in *" $k "*) echo "pins-bot: $k given twice" >&2; exit 1 ;; esac
      hex64 "$v" || { echo "pins-bot: $k's value '$v' is not a SHA-256" >&2; exit 1; }
      seen="$seen$k "
    done
    result=unchanged
    for kv in "$@"; do
      f="$HERE/components/${kv%%=*}/sha256"
      [ "$(tr -d '[:space:]' < "$f")" = "${kv#*=}" ] && continue
      echo "${kv#*=}" > "$f"; result=changed
    done
    echo "$result" ;;
  fill)
    [ $# -eq 2 ] || { echo "$USAGE" >&2; exit 2; }
    rc=0; moved="$(sh "$HERE/build/pins-bot.sh" moved "$2")" || rc=$?
    case "$rc" in
      0) ;;
      1) echo "pins-bot: no tarball pin moved: nothing to do" >&2; exit 0 ;;
      *) echo "pins-bot: could not tell whether a tarball pin moved (moved exited $rc)" >&2; exit 1 ;;
    esac
    out=""
    for n in $moved; do
      rc=0; (cd "$HERE" && sh build/pin-source-tarball.sh --check "$n") >&2 || rc=$?
      case "$rc" in
        0) echo "pins-bot: $n's pin is current" >&2; continue ;;
        3) echo "pins-bot: $n's pin is stale: writing it" >&2 ;;
        *) echo "pins-bot: pin-source-tarball.sh --check $n exited $rc, an error rather than a stale pin: writing nothing" >&2; exit 1 ;;
      esac
      (cd "$HERE" && sh build/pin-source-tarball.sh "$n") >&2 || { echo "pins-bot: pin-source-tarball.sh could not write $n's pin" >&2; exit 1; }
      v="$(tr -d '[:space:]' < "$HERE/components/$n/sha256")"
      hex64 "$v" || { echo "pins-bot: components/$n/sha256 is '$v', not a SHA-256" >&2; exit 1; }
      out="$out${out:+ }$n=$v"
    done
    [ -z "$out" ] || echo "$out" ;;
  *) echo "$USAGE" >&2; exit 2 ;;
esac
