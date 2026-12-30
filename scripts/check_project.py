#!/usr/bin/env python3
"""Run offline structural and provenance checks for the repository."""

import argparse
import csv
import json
import pathlib


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    bbox = config["study"]["bbox"]
    assert bbox["west"] < bbox["east"] and bbox["south"] < bbox["north"]
    assert config["tropomi"]["qa_min_exclusive"] == 0.5
    assert config["tropomi"]["xch4_variable"] == "methane_mixing_ratio_bias_corrected"
    assert len(config["study"]["seasons"]) == 4
    assert len(config["era5"]["variables"]) == 8
    assert len(config["sentinel2_lulc"]["tile_ids"]) == 8
    assert config["boundary"]["boundary_id"] == "MYS-ADM0-2036411"
    assert config["gapfill"]["cv_folds"] >= 3
    manifest = project / "outputs/provenance/tropomi_source_granules.csv"
    if manifest.exists():
        with manifest.open(newline="") as handle:
            rows = list(csv.DictReader(handle))
        assert len(rows) == 324, f"Expected 324 exact TROPOMI granules, found {len(rows)}"
        assert len({row["producer_granule_id"] for row in rows}) == 324
    required = [
        "README.md", "DATA_ACQUISITION.md", "REPRODUCIBLE_WORKFLOW.md", "SOURCE_PROVENANCE.md",
        "GAP_FILLING.md",
        "DAILY_WORKFLOW.md", "r/daily_common.R", "r/07_prepare_daily.R",
        "r/08_gapfill_daily.R", "r/11_validate_daily.R", "tests/test_daily.R",
        "LICENSE", "CITATION.cff", "Makefile", ".gitignore",
        "scripts/acquisition_preflight.py", "scripts/acquisition_status.py",
        "scripts/download_boundary.py", "r/05_gapfill_rf.R", "r/06_plot_gapfilled.R",
        ".github/workflows/check.yml", "requirements-download-lock.txt",
    ]
    missing = [name for name in required if not (project / name).exists()]
    assert not missing, f"Missing repository files: {missing}"
    print("Offline project checks passed.")


if __name__ == "__main__":
    main()
