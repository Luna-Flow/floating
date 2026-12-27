#!/usr/bin/env bash
# Nightly oracle tables. Try the installed toolchain, then a development
# package matching the installed runtime. On failure the workflow uses APT.
set -euo pipefail

work=$(mktemp -d "${RUNNER_TEMP:?}/mpfr.XXXXXXXX")
probe() {
  cc -x c - -o "$work/probe" -lmpfr -lgmp <<'C' || return 1
#include <string.h>
#include <gmp.h>
#include <mpfr.h>
int main(void) {
  mpz_t z;
  mpz_init(z);
  mpz_clear(z);
  mpfr_t x;
  mpfr_init2(x, 53);
  mpfr_set_zero(x, 1);
  mpfr_sinpi(x, x, MPFR_RNDN);
  mpfr_clear(x);
  return strcmp(mpfr_get_version(), MPFR_VERSION_STRING) != 0;
}
C
  "$work/probe"
}

command -v cc >/dev/null
if [[ -f /usr/include/mpfr.h ]] && probe; then
  echo "Using the installed MPFR headers"
  exit 0
fi

arch=$(dpkg --print-architecture)
runtime="libmpfr6:$arch"
for package in "libgmp-dev:$arch" "$runtime"; do
  [[ $(dpkg-query -W -f='${db:Status-Status}' "$package") == installed ]]
done
version=$(dpkg-query -W -f='${Version}' "$runtime")
dev="libmpfr-dev:$arch=$version"
# A missing or ambiguous digest must fall back to normal package installation.
digest=$(apt-cache show "$dev" | awk '/^SHA256: / {print $2}' | sort -u)
[[ $digest =~ ^[a-f0-9]{64}$ ]]

# Verify a private copy. Never change the runner's archive or install it
# with sudo. Tests can supply their own archive directory.
archive="${1:-/var/cache/apt/archives}/libmpfr-dev_${version//:/%3a}_$arch.deb"
deb="$work/cached.deb"
if [[ -f $archive && ! -L $archive ]] && cp "$archive" "$deb" &&
    echo "$digest  $deb" | sha256sum --check --status; then
  echo "Using the verified local archive for $dev"
else
  (cd "$work" && apt-get download "$dev" >&2)
  files=("$work"/libmpfr-dev_*.deb)
  [[ ${#files[@]} == 1 ]]
  deb=${files[0]}
  echo "$digest  $deb" | sha256sum --check --status
fi

# Link against the installed runtime. Only expose the verified header.
so=$(dpkg-query -L "$runtime" | grep -E '^/(usr/)?lib/[^/]+/libmpfr\.so\.6$')
[[ -f $so ]]
dpkg-deb --extract "$deb" "$work/package"
[[ -f $work/package/usr/include/mpfr.h ]]
mkdir "$work/include" "$work/lib"
ln -s "$work/package/usr/include/mpfr.h" "$work/include/mpfr.h"
ln -s "$so" "$work/lib/libmpfr.so"
# A few generators invoke cc directly, others look up one of the prefixes.
export CPATH="$work/include${CPATH:+:$CPATH}"
export LIBRARY_PATH="$work/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
probe
printf 'EXTBENCH_PREFIX=%s\nMPFR_PREFIX=%s\nCPATH=%s\nLIBRARY_PATH=%s\n' \
  "$work" "$work" "$CPATH" "$LIBRARY_PATH" >> "$GITHUB_ENV"
