#!/bin/sh
# usage: diffgrp.sh <cases> <seed> <filter>... : runs the built differential for each filter (no rebuild)
cd "$(dirname "$0")"
E=ws/_build/native/release/build/difftest/difftest.exe
C=$1; S=$2; X=$3; shift; shift; shift
for f in "$@"; do echo "== $f (cases $C seed $S)"; $E "$f" $C $S $X 2>&1 | grep -v "^op "; done
