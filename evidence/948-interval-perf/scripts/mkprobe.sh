#!/bin/sh
# usage: mkprobe.sh old|new  -> builds probe-<tag>/ws with the allocation-counting probe (same probe source for both)
set -e
TAG=$1
cd "$(dirname "$0")"
D=probe-$TAG
mkdir -p $D/ws
if [ "$TAG" = old ]; then
  rm -rf $D/lib; mkdir -p $D/lib
  (cd $W && git archive ${BASE:-origin/main} library) | tar -x -C $D/lib
  SRC=$D/lib/library/
else
  SRC=$W/library/
fi
rsync -a --delete --exclude _build --exclude .mooncakes --exclude '*_wbtest.mbt' --exclude '*_test.mbt' --exclude '*.mbt.md' --exclude src/probe $SRC $D/ws/
mkdir -p $D/ws/src/probe
cp ../probe/*.mbt ../probe/moon.pkg ../probe/probe_stub.c $D/ws/src/probe/ 2>/dev/null || cp ../probe/*.mbt ../probe/moon.pkg* ../probe/probe_stub.c $D/ws/src/probe/
cd $D/ws
moon build --target native --release 2>&1 | grep -E "^Error" -A8 || true
B=_build/native/release/build/probe
DD="-Dmoonbit_make_int64_array=mbw_i64 -Dmoonbit_make_int64_array_raw=mbw_i64_raw -Dmoonbit_make_int32_array=mbw_i32 -Dmoonbit_make_int32_array_raw=mbw_i32_raw -Dmoonbit_make_ref_array=mbw_ref -Dmoonbit_make_ref_array_raw=mbw_ref_raw -Dmoonbit_make_string=mbw_str -Dmoonbit_make_string_raw=mbw_str_raw -Dmoonbit_make_bytes=mbw_bytes_ -Dmoonbit_make_ref_array_with_blit=mbw_blit"
sed -e "s/^#define moonbit_malloc(obj) moonbit_malloc_inlined(obj)/#define moonbit_malloc(obj) mbw_malloc(obj)/" -e "s/^MOONBIT_EXPORT void \\*moonbit_malloc_array/void *mbw_malloc(size_t);\nMOONBIT_EXPORT void *moonbit_malloc_array/" $B/probe.c > $B/probe_ren.c
cc -o $B/probe_ren.o -I$HOME/.moon/include -c -fwrapv -fno-strict-aliasing -ffp-contract=off -Wno-unused-value -O2 -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_MIMALLOC $DD $B/probe_ren.c
moon build --target native --release --dry-run 2>&1 | grep -E "^/usr/bin/cc -o \./_build/native/release/build/probe/probe.exe" | head -1 > $B/link.txt
sed -e "s#__moonbit_link_core__/probe.o#probe_ren.o#" $B/link.txt > $B/link2.sh
sh -c "$(sed -e 's#\$MOON_HOME#'$HOME/.moon'#g' $B/link2.sh)"
echo built $D
