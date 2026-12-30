import csv
import datetime as dt
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

from scripts.acquisition_status import check_magic
from scripts.download_era5 import request_records
from scripts.earthdata_ids import producer_granule_id
from scripts.prepare_era5_daily import source_interval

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

    def test_era5_targets_are_unique_and_date_bounded(self):
        config = json.loads((PROJECT / "config/study.json").read_text())
        records = list(request_records(config, "corrected", PROJECT))
        self.assertEqual(len(records), 16)
        self.assertEqual(len({record["target"] for record in records}), 16)
        self.assertTrue(all(record["start"] < record["end_exclusive"] for record in records))

    def test_era5_daily_interval_is_exact_for_partial_months(self):
        chunk = {"name": "TRANS1", "start": "2024-03-29", "end_exclusive": "2024-05-17"}
        self.assertEqual(
            source_interval(pathlib.Path("2024-03.grib"), chunk),
            (dt.date(2024, 3, 29), dt.date(2024, 4, 1)),
        )
        self.assertEqual(
            source_interval(pathlib.Path("2024-05.grib"), chunk),
            (dt.date(2024, 5, 1), dt.date(2024, 5, 17)),
        )

    def test_tiff_validator_accepts_classic_and_bigtiff(self):
        with tempfile.TemporaryDirectory() as directory:
            for index, signature in enumerate((b"II*\x00", b"MM\x00*", b"II+\x00", b"MM\x00+")):
                path = pathlib.Path(directory) / f"{index}.tif"
                path.write_bytes(signature + b"test")
                self.assertTrue(check_magic(path, (b"II*\x00", b"MM\x00*", b"II+\x00", b"MM\x00+"))[0])

    def test_acquisition_status_is_offline_and_read_only(self):
        result = subprocess.run(
            [sys.executable, "scripts/acquisition_status.py", "--dataset", "era5"],
            cwd=PROJECT, text=True, capture_output=True, check=True,
        )
        self.assertIn("era5", result.stdout)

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
        for script in ("download_modis.py", "download_lulc.py", "download_boundary.py", "download_tidbrepo.py", "stream_tropomi_to_csv.py"):
            result = subprocess.run(
                [sys.executable, f"scripts/{script}"], cwd=PROJECT,
                text=True, capture_output=True, check=True,
            )
            self.assertIn("PLAN ONLY", result.stdout)


if __name__ == "__main__":
    unittest.main()
