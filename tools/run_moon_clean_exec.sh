#!/bin/sh
set -eu

TARGET_DIR="${CODEX_MOON_TARGET_DIR:-_build}"

# moonc 59b6157b9 asserts while linking luna-generic as a separate Wasm
# object in both workspace tests and the all-target publish build. Use
# Moon's whole-program path (moonbitlang/moon#2781). An explicit choice
# still wins, so we can test a newer toolchain with separate linking.
export MOON_SEPARATE_COMPILATION="${MOON_SEPARATE_COMPILATION:-0}"

rm -f "$TARGET_DIR/.moon-lock" .mooncakes/.moon-lock
find "$TARGET_DIR" -name 'test.moon_db' -o -name 'test.moon_db-shm' -o -name 'test.moon_db-wal' 2>/dev/null | while IFS= read -r path; do
  rm -f "$path"
done
exec moon --target-dir "$TARGET_DIR" "$@"
