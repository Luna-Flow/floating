#!/bin/sh
# usage: runprobe.sh old|new : the interval rows of the probe at every precision (instructions and allocations are counts, not times)
cd "$(dirname "$0")"
T=$1; mkdir -p res-$T
E=probe-$T/ws/_build/native/release/build/probe/probe.exe
for p in 24 53 113 256 1024 8192; do
  $E "" $p ivl > res-$T/ivl-$p.csv 2> res-$T/ivl-$p.err
  echo "$T $p exit=$?"
done
