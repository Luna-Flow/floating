#!/bin/sh
# usage: diffall.sh <cases> <seed> ; rebuilds the workspace once and runs every group
cd "$(dirname "$0")"
./mkdiff.sh >/dev/null 2>&1
(cd ws && moon build --target native --release 2>&1 | grep -E "^Error" -A8)
E=ws/_build/native/release/build/difftest/difftest.exe
for f in "sin_rev" "cos_rev" "tan_rev" "sqr_rev" "abs_rev" "cosh_rev" "pown_rev" "rootn" "try_pow" "pow(" "pow_rev1" "pow_rev2" "atan2_rev1" "atan2_rev2" "mul_rev" "mul" "pown(" "fma" "to_string" "sin" "cos" "tan" "sqr" "atan2" "hypot" "exp" "ln"; do
  echo "== $f"
  $E "$f" $1 $2 2>&1 | grep -v "^op "
done
