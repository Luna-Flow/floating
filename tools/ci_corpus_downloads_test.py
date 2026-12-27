import hashlib
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

import ci_corpus_downloads as cache


class CorpusDownloadTests(unittest.TestCase):
    def test_cache_paths_are_only_the_downloads_for_this_scope(self) -> None:
        expected = {
            "binary": {
                ".tmp/binary-conformance/downloads/SoftFloat-3e.zip",
                ".tmp/binary-conformance/downloads/TestFloat-3e.zip",
                ".tmp/binary-conformance/mpfr-4.2.2/sqrt",
            },
            "decimal_gda": {"testdata/decimal_gda/dectest.zip", "testdata/decimal_gda/dectest0.zip"},
            "interval": {"testdata/interval/itf1788.zip"},
        }
        for scope, paths in expected.items():
            with self.subTest(scope), redirect_stdout(io.StringIO()) as output:
                cache.main([scope, "--plan"])
                prefix, begin, *files, end = output.getvalue().splitlines()
                manifest = cache.REPO_ROOT / "testdata" / scope / "corpora.json"
                self.assertEqual(prefix, f"prefix=corpora-v2-{scope}-{hashlib.sha256(manifest.read_bytes()).hexdigest()}-")
                self.assertEqual((begin, end), ("paths<<END_PATHS", "END_PATHS"))
                self.assertCountEqual(files, paths)

    def test_only_missing_or_damaged_files_are_replaced(self) -> None:
        with tempfile.TemporaryDirectory() as directory, redirect_stderr(io.StringIO()):
            root = Path(directory)
            good, missing, bad = root / "good", root / "missing", root / "bad"
            good.write_bytes(b"good")
            bad.write_bytes(b"damaged")
            files = {
                path: {"sha256": hashlib.sha256(path.name.encode()).hexdigest(), "url": path.name}
                for path in (good, missing, bad)
            }
            with patch("urllib.request.urlopen", side_effect=lambda url: io.BytesIO(url.encode())) as get:
                self.assertTrue(cache.refresh(files))
                self.assertFalse(cache.refresh(files))
                self.assertEqual([call.args[0] for call in get.call_args_list], ["missing", "bad"])

    def test_failed_download_is_never_saved(self) -> None:
        with tempfile.TemporaryDirectory() as directory, redirect_stderr(io.StringIO()):
            path = Path(directory) / "file"
            path.write_bytes(b"damaged")
            with patch("urllib.request.urlopen", return_value=io.BytesIO(b"wrong response")) as get:
                with self.assertRaisesRegex(ValueError, "downloaded checksum mismatch"):
                    cache.refresh({path: {"sha256": "0" * 64, "url": "test"}})
                get.assert_called_once()
            self.assertEqual(path.read_bytes(), b"damaged")

    def test_rejects_globs_and_output_injection(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            manifest = root / "testdata/interval/corpora.json"
            manifest.parent.mkdir(parents=True)
            for name in ("../archive.zip", "*.zip", "data\nEND_PATHS\nother"):
                with self.subTest(name=name):
                    manifest.write_text(json.dumps({"schemaVersion": 1, "corpora": {"a": {"archive": name}}}))
                    with self.assertRaises(ValueError):
                        cache.inputs(root, "interval")


if __name__ == "__main__":
    unittest.main()
