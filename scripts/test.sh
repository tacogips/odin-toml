#!/bin/sh
set -eu

ODIN="${ODIN:-odin}"
SUITE_DIR="${1:-${TOML_TEST_DIR:-}}"

if [ -z "$SUITE_DIR" ] || [ ! -f "$SUITE_DIR/tests/files-toml-1.1.0" ]; then
  echo "Set TOML_TEST_DIR or pass the toml-test directory (commit 96fd088448ec0f4d9f061c730ed7854399c46faf) as the first argument." >&2
  exit 2
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

wait_all() {
  rc=0
  for pid in "$@"; do
    wait "$pid" || rc=1
  done
  return "$rc"
}

# Compile each package once per flag set (up to 4 builds in parallel).
"$ODIN" build . -build-mode:test -o:none -vet -vet-nil-deref -vet-uninitialized -vet-atomic-access \
  -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:"$work/unit_tests" &
p0=$!
"$ODIN" build . -build-mode:test -o:none -sanitize:address \
  -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:"$work/unit_asan" &
p1=$!
"$ODIN" build tests/suite -o:none -out:"$work/suite" &
p2=$!
"$ODIN" build tests/fuzz -o:none -sanitize:address -out:"$work/fuzz" &
p3=$!
wait_all "$p0" "$p1" "$p2" "$p3"

"$ODIN" build tests/flood -o:speed -out:"$work/flood"

# Run test binaries (bounded to 4 concurrent jobs).
"$work/unit_tests" &
r1=$!
"$work/unit_asan" &
r2=$!
"$work/suite" "$SUITE_DIR" &
r3=$!
"$work/flood" &
r4=$!
wait_all "$r1" "$r2" "$r3" "$r4"

"$work/fuzz" 1000000
