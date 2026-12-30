"""Offline integrity checks for the compact published research snapshot."""
import hashlib
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ResultsSnapshotTests(unittest.TestCase):
    def test_published_files_and_source_code_match_manifest(self):
        path = ROOT/"results/manifest.json"
        if not path.exists():
            self.skipTest("No published snapshot in this checkout")
        manifest = json.loads(path.read_text())
        self.assertGreater(len(manifest["files"]), 10)
        for name, record in manifest["files"].items():
            with self.subTest(file=name):
                content = (ROOT/name).read_bytes()
                self.assertEqual(len(content), record["bytes"])
                self.assertEqual(hashlib.sha256(content).hexdigest(), record["sha256"])
        for name, digest in manifest["source_code_sha256"].items():
            with self.subTest(source=name):
                self.assertEqual(hashlib.sha256((ROOT/name).read_bytes()).hexdigest(), digest)


if __name__ == "__main__":
    unittest.main()
