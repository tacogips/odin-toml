#!/bin/sh
set -eu

ODIN="${ODIN:-odin}"
OUT_DIR="${1:-}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

"$ODIN" build bench -o:speed -out:"$work/bench"
"$ODIN" build bench -o:speed -no-bounds-check -define:BENCH_ALL=false -out:"$work/bench_nbc"

if [ -n "$OUT_DIR" ]; then
  "$work/bench" "$OUT_DIR"
else
  "$work/bench"
fi

echo ""
"$work/bench_nbc"
