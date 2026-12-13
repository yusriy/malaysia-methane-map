import csv
import json
import pathlib
import subprocess
import sys
import unittest

from scripts.earthdata_ids import producer_granule_id

PROJECT = pathlib.Path(__file__).resolve().parent.parent


class WorkflowTests(unittest.TestCase):
    def test_earthaccess_collection_prefix_is_normalized(self):
        result = {"umm": {"GranuleUR": "S5P_L2__CH4____HiR.2:S5P_OFFL_example.nc"}}
        self.assertEqual(producer_granule_id(result), "S5P_OFFL_example.nc")

    def test_config_and_seasons(self):
        config = json.loads((PROJECT / "config/study.json").read_text())
        self.assertEqual([x["name"] for x in config["study"]["seasons"]], ["NEM", "TRANS1", "SWM", "TRANS2"])
        self.assertEqual(config["tropomi"]["xch4_variable"], "methane_mixing_ratio_bias_corrected")

    def test_exact_tropomi_manifest(self):
        with (PROJECT / "outputs/provenance/tropomi_source_granules.csv").open(newline="") as handle:
            rows = list(csv.DictReader(handle))
        self.assertEqual(len(rows), 324)
        self.assertEqual(len({row["producer_granule_id"] for row in rows}), 324)
        self.assertEqual(sum(int(row["xlsx_rows"]) for row in rows), 26959)

    def test_era5_plan_is_offline_jsonl(self):
        result = subprocess.run(
            [sys.executable, "scripts/download_era5.py", "--config", "config/study.json"],
            cwd=PROJECT, text=True, capture_output=True, check=True,
        )
        requests = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(requests), 16)
        self.assertTrue(all(item["mode"] == "corrected" for item in requests))
        self.assertTrue(all(item["request"]["area"] == [10, 95, -1, 120] for item in requests))
        self.assertIn("PLAN ONLY", result.stderr)

    def test_era5_legacy_plan_preserves_recovered_anomaly(self):
        result = subprocess.run(
            [sys.executable, "scripts/download_era5.py", "--mode", "legacy"],
            cwd=PROJECT, text=True, capture_output=True, check=True,
        )
        requests = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(requests), 16)
        self.assertTrue(any(item["request"]["area"] == [10, 92, -1, 180] for item in requests))

    def test_full_tropomi_downloader_is_guarded(self):
        result = subprocess.run(
            [sys.executable, "scripts/download_tropomi_granules.py"], cwd=PROJECT,
            text=True, capture_output=True, check=True,
        )
        self.assertIn("324 exact granules", result.stdout)
        self.assertIn("PLAN ONLY", result.stdout)

    def test_consolidated_observed_plan_is_offline(self):
        result = subprocess.run(
            [sys.executable, "scripts/acquire_authoritative.py", "--profile", "observed"],
            cwd=PROJECT, text=True, capture_output=True, check=True,
        )
        self.assertIn("PLAN ONLY", result.stdout)
        self.assertIn("324 exact manifest granules", result.stdout)

    def test_invalid_smoke_test_limit_is_rejected(self):
        result = subprocess.run(
            [sys.executable, "scripts/stream_tropomi_to_csv.py", "--max-granules", "0"],
            cwd=PROJECT, text=True, capture_output=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must be at least 1", result.stderr)

    def test_downloaders_default_to_plan_only(self):
        for script in ("download_modis.py", "download_lulc.py", "download_tidbrepo.py", "stream_tropomi_to_csv.py"):
            result = subprocess.run(
                [sys.executable, f"scripts/{script}"], cwd=PROJECT,
                text=True, capture_output=True, check=True,
            )
            self.assertIn("PLAN ONLY", result.stdout)


if __name__ == "__main__":
    unittest.main()
