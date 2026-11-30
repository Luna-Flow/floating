#!/bin/sh
# usage: rundiff.sh <filter> <cases> <seed>   (rebuilds the workspace, runs the differential)
cd "$(dirname "$0")"
./mkdiff.sh >/dev/null 2>&1
(cd ws && moon build --target native --release 2>&1 | grep -E "^Error" -A8)
ws/_build/native/release/build/difftest/difftest.exe "$@" 2>&1
