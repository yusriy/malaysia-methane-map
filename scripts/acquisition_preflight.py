#!/usr/bin/env python3
"""Run local, non-secret checks before authoritative data acquisition."""

import argparse
import importlib.util
import json
import pathlib
import shutil


REQUIRED_PACKAGES = {
    "tropomi": ("earthaccess", "numpy", "pandas", "xarray", "h5netcdf", "h5py"),
    "era5": ("cdsapi",),
    "modis": ("earthaccess",),
    "lulc": (),
    "boundary": (),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument(
        "--dataset", choices=("all", "tropomi", "era5", "modis", "lulc", "boundary"), default="all"
    )
    args = parser.parse_args()

    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    selected = tuple(REQUIRED_PACKAGES) if args.dataset == "all" else (args.dataset,)
    failures = []
    warnings = []

    packages = sorted({name for dataset in selected for name in REQUIRED_PACKAGES[dataset]})
    missing_packages = [name for name in packages if importlib.util.find_spec(name) is None]
    if missing_packages:
        failures.append(
            "missing Python packages: " + ", ".join(missing_packages)
            + " (install requirements-download.txt)"
        )
    else:
        print(f"PASS Python acquisition packages ({len(packages)} checked)")

    if "tropomi" in selected:
        manifest = project / "outputs/provenance/tropomi_source_granules.csv"
        if not manifest.is_file():
            failures.append(f"missing exact TROPOMI manifest: {manifest}")
        else:
            with manifest.open() as handle:
                records = sum(1 for _ in handle) - 1
            if records != 324:
                failures.append(f"TROPOMI manifest has {records} records; expected 324")
            else:
                print("PASS exact TROPOMI source manifest (324 granules)")
        warnings.append(
            "NASA authentication is verified interactively by earthaccess; "
            "authorize the GES DISC application before the first transfer"
        )

    if "modis" in selected:
        manifest = project / "outputs/provenance/modis_source_tiles.csv"
        if not manifest.is_file():
            failures.append(f"missing MODIS source manifest: {manifest}")
        else:
            print("PASS MODIS tile manifest")
        warnings.append("NASA LP DAAC access may request Earthdata authorization on first use")

    if "era5" in selected:
        credentials = pathlib.Path.home() / ".cdsapirc"
        if not credentials.is_file():
            failures.append(f"missing CDS credentials file: {credentials}")
        else:
            values = {
                line.split(":", 1)[0].strip(): line.split(":", 1)[1].strip()
                for line in credentials.read_text().splitlines()
                if ":" in line and not line.lstrip().startswith("#")
            }
            if not all(values.get(name) for name in ("url", "key")):
                failures.append(f"incomplete CDS credentials file: {credentials}")
            else:
                print(f"PASS CDS credential structure ({credentials}; secret not displayed)")
        if config["era5"]["dataset"] != "reanalysis-era5-single-levels":
            failures.append("unexpected ERA5 dataset identifier in config")

    if "lulc" in selected:
        manifest = project / "outputs/provenance/lulc_source_tiles.csv"
        if not manifest.is_file():
            failures.append(f"missing annual-LULC source manifest: {manifest}")
        else:
            print("PASS annual-LULC source manifest (public, no account required)")

    if "boundary" in selected:
        boundary = config.get("boundary", {})
        if not boundary.get("source_url") or not boundary.get("release_snapshot"):
            failures.append("missing frozen Malaysia boundary metadata in config")
        else:
            print("PASS frozen Malaysia ADM0 boundary metadata (public, no account required)")

    free = shutil.disk_usage(project).free
    print(f"PASS writable workspace with {free / 1024**3:.1f} GiB free")
    for warning in warnings:
        print(f"NOTE {warning}")
    for failure in failures:
        print(f"FAIL {failure}")
    if failures:
        raise SystemExit(1)
    print("Preflight passed. No network request was made.")


if __name__ == "__main__":
    main()
