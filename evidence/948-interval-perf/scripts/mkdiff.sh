#!/bin/sh
# builds ws/ : current library of the worktree (new) + verbatim ${BASE:-origin/main} interval as interval_old + diff main
set -e
W=${W:?set W to a checkout of the PR head}
cd "$(dirname "$0")"
mkdir -p ws
rsync -a --delete --exclude _build --exclude .mooncakes --exclude '*_wbtest.mbt' --exclude '*_test.mbt' --exclude '*.mbt.md' --exclude src/interval_old --exclude src/difftest $W/library/ ws/
rm -rf ws/src/interval_old; mkdir ws/src/interval_old
(cd $W && git archive ${BASE:-origin/main} library/src/interval) | tar -x -C ws/src/interval_old --strip-components=3
rm -f ws/src/interval_old/*_wbtest.mbt ws/src/interval_old/*_test.mbt ws/src/interval_old/*.mbt.md
mkdir -p ws/src/difftest
cp ../difftest/* ws/src/difftest/

python3 - <<'PY'
import glob
for f in glob.glob('ws/src/interval_old/*.mbt'):
    s=open(f).read().replace('```mbt check','```text')
    open(f,'w').write(s)
PY
