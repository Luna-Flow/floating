"""Exercise the nightly MPFR setup offline, without invoking APT or compiling."""

import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().with_name("ci_mpfr.sh")
DIGEST = hashlib.sha256(b"verified").hexdigest()
STUBS = r"""
dpkg() { echo amd64; }
dpkg-query() {
  case "$*" in
    *Status-Status*) echo installed ;;
    -L*) echo /usr/lib/x86_64-linux-gnu/libmpfr.so.6 ;;
    *) echo 4.2.2-1 ;;
  esac
}
grep() { command grep "$@" >/dev/null && echo "$RUNNER_TEMP/runtime"; }
apt-cache() { [[ $* == 'show libmpfr-dev:amd64=4.2.2-1' ]] && echo "SHA256: $INDEX"; }
apt-get() {
  [[ $* == 'download libmpfr-dev:amd64=4.2.2-1' ]] || exit 2
  echo download >&2
  printf '%s' "$BODY" > libmpfr-dev_4.2.2-1_amd64.deb
}
dpkg-deb() {
  echo extract >&2
  mkdir -p "$3/usr/include"
  touch "$3/usr/include/mpfr.h"
}
cc() {
  [[ -f ${CPATH:-}/mpfr.h && -f ${LIBRARY_PATH:-}/libmpfr.so ]] || return 1
  ln -s "$(type -P "$PROBE")" "$work/probe"
}
source "$0"
"""


@unittest.skipUnless(sys.platform == "linux" and shutil.which("bash"), "needs Linux and Bash")
class MpfrSetupTests(unittest.TestCase):
    def invoke(self, cached: bytes = b"", index: str = DIGEST, body: str = "verified", probe: str = "true"):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "runtime").touch()
            archive = root / "libmpfr-dev_4.2.2-1_amd64.deb"
            if cached:
                archive.write_bytes(cached)
            env = dict(PATH=os.environ["PATH"], RUNNER_TEMP=directory, GITHUB_ENV="env",
                       INDEX=index, BODY=body, PROBE=probe)
            result = subprocess.run(
                ["bash", "-c", STUBS, str(SCRIPT), directory], cwd=root, env=env, capture_output=True, text=True
            )
            self.assertEqual(archive.read_bytes() if archive.exists() else b"", cached)
            self.assertEqual((root / "env").exists(), result.returncode == 0)
            if result.returncode == 0:
                values = dict(line.split("=", 1) for line in (root / "env").read_text().splitlines())
                self.assertEqual(values["EXTBENCH_PREFIX"], values["MPFR_PREFIX"])
                self.assertEqual(values["CPATH"], values["MPFR_PREFIX"] + "/include")
                self.assertEqual(values["LIBRARY_PATH"], values["MPFR_PREFIX"] + "/lib")
            return result

    def test_reuse_only_the_matching_archive(self) -> None:
        for cached, requests in ((b"", 1), (b"verified", 0), (b"damaged", 1)):
            with self.subTest(cached=cached):
                result = self.invoke(cached=cached)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stderr.count("download"), requests)
                self.assertEqual(result.stderr.count("extract"), 1)

    def test_untrusted_input_cannot_be_extracted(self) -> None:
        for options in ({"index": ""}, {"index": DIGEST + "\nSHA256: " + "0" * 64}, {"body": "tampered"}):
            with self.subTest(options=options):
                result = self.invoke(**options)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("extract", result.stderr)
                self.assertEqual(result.stderr.count("download"), int("body" in options))

    def test_failed_probe_does_not_export_a_prefix(self) -> None:
        result = self.invoke(cached=b"verified", probe="false")
        self.assertIn("extract", result.stderr)
        self.assertNotEqual(result.returncode, 0)
