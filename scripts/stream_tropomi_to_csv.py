#!/usr/bin/env python3
"""Stream four TROPOMI variables and write filtered CSVs; requires --execute."""

import argparse
import csv
import datetime as dt
import json
import pathlib
import re

from earthdata_ids import producer_granule_id

GES_DISC_AUTHORIZATION_URL = (
    "https://urs.earthdata.nasa.gov/approve_app?client_id=e2WVk8Pw6weeLUKZYOxvTQ"
)
OUTPUT_COLUMNS = {"lon", "lat", "xch4_ppb", "qa_value", "acquisition_date", "source_file"}


def valid_output_csv(path):
    if not path.is_file() or path.stat().st_size == 0:
        return False
    with path.open(newline="") as handle:
        reader = csv.reader(handle)
        header = set(next(reader, []))
        return OUTPUT_COLUMNS.issubset(header) and next(reader, None) is not None


def season_name(value, seasons):
    observed = dt.date.fromisoformat(value)
    for season in seasons:
        if dt.date.fromisoformat(season["start"]) <= observed < dt.date.fromisoformat(season["end_exclusive"]):
            return season["name"]
    return None


def granule_name(result, handle):
    try:
        return producer_granule_id(result)
    except (KeyError, TypeError):
        return pathlib.Path(getattr(handle, "path", "unknown.nc")).name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument(
        "--manifest", default="outputs/provenance/tropomi_source_granules.csv",
        help="Exact source manifest; used when the file exists",
    )
    parser.add_argument(
        "--max-granules", type=int,
        help="process only the first N exact granules as a smoke test",
    )
    parser.add_argument(
        "--output-dir",
        help="override the output directory; smoke tests default to data/interim/tropomi_smoke_test",
    )
    parser.add_argument("--execute", action="store_true")
    parser.add_argument(
        "--overwrite", action="store_true",
        help="replace completed production CSVs instead of skipping them",
    )
    args = parser.parse_args()
    if args.max_granules is not None and args.max_granules < 1:
        parser.error("--max-granules must be at least 1")
    config_path = pathlib.Path(args.config).resolve()
    project_dir = config_path.parent.parent
    config = json.loads(config_path.read_text())
    product = config["tropomi"]
    manifest_path = pathlib.Path(args.manifest)
    if not manifest_path.is_absolute():
        manifest_path = project_dir / manifest_path
    if not args.execute:
        count = "catalogue selection"
        size = "unknown"
        if manifest_path.exists():
            with manifest_path.open(newline="") as handle:
                rows = list(csv.DictReader(handle))
            count = f"{len(rows)} exact manifest granules"
            size = f"{sum(float(row['granule_size_mb_reported']) for row in rows) / 1024:.2f} GiB full-file equivalent"
        b = product.get("procurement_bbox", config["study"]["bbox"])
        print(f"Authority: {product['source']}")
        print(f"Collection: {product['short_name']} version {product['version']} ({count}; {size})")
        print(f"Selection: {product['xch4_variable']}; {product['qa_variable']} > {product['qa_min_exclusive']}; "
              f"bbox {b['west']},{b['south']},{b['east']},{b['north']}")
        print("PLAN ONLY: this command would stream selected array chunks and retain filtered rows only. Add --execute after review.")
        return

    try:
        import earthaccess
        import numpy as np
        import pandas as pd
        import xarray as xr
    except ImportError as error:
        raise SystemExit("Install requirements-download.txt before using --execute") from error

    seasons = config["study"]["seasons"]
    first_day = min(x["start"] for x in seasons)
    last_day = (
        dt.date.fromisoformat(max(x["end_exclusive"] for x in seasons)) - dt.timedelta(days=1)
    ).isoformat()
    b = product.get("procurement_bbox", config["study"]["bbox"])
    if args.output_dir:
        destination = project_dir / args.output_dir
    elif args.max_granules:
        destination = project_dir / config["paths"]["interim"] / "tropomi_smoke_test"
    else:
        destination = project_dir / config["paths"]["interim"] / "tropomi_csv"
    destination.mkdir(parents=True, exist_ok=True)
    outputs = {
        x["name"]: destination / f"TROPOMI_XCH4_{x['name']}_Malaysia_Only.csv"
        for x in seasons
    }
    temporary_outputs = {
        name: output.with_suffix(".csv.part") for name, output in outputs.items()
    }

    if not args.max_granules:
        existing = [name for name, output in outputs.items() if valid_output_csv(output)]
        invalid = [name for name, output in outputs.items() if output.exists() and not valid_output_csv(output)]
        if invalid and not args.overwrite:
            raise RuntimeError(
                f"Invalid production CSV(s): {', '.join(invalid)}. "
                "Move them aside or rerun with --overwrite."
            )
        if existing and not args.overwrite:
            if len(existing) == len(outputs):
                print(f"SKIP four completed seasonal CSVs in {destination}")
                return
            raise RuntimeError(
                f"Incomplete production output set ({', '.join(existing)} present). "
                "Move it aside or rerun with --overwrite."
            )

    earthaccess.login()
    results = earthaccess.search_data(
        short_name=product["short_name"],
        version=product["version"],
        bounding_box=(b["west"], b["south"], b["east"], b["north"]),
        temporal=(first_day, last_day),
    )
    if manifest_path.exists():
        with manifest_path.open(newline="") as handle:
            exact_ids = {row["producer_granule_id"] for row in csv.DictReader(handle)}
        results = [result for result in results if producer_granule_id(result) in exact_ids]
        found = {producer_granule_id(result) for result in results}
        missing = exact_ids - found
        if missing:
            raise RuntimeError(f"Catalogue did not return {len(missing)} manifest granule(s)")
        print(f"Using exact manifest: {len(results)} granules")
    if args.max_granules:
        results = results[: args.max_granules]
        print(f"Smoke test selection: first {len(results)} granule(s); output={destination}")
    for output in temporary_outputs.values():
        output.unlink(missing_ok=True)
    handles = earthaccess.open(results)
    counts = {name: 0 for name in outputs}
    variables = ["longitude", "latitude", product["xch4_variable"], product["qa_variable"]]

    for result, handle in zip(results, handles):
        name = granule_name(result, handle)
        match = re.search(r"CH4____(\d{8})T", name)
        if not match:
            raise RuntimeError(f"Cannot parse acquisition date from {name}")
        date = dt.datetime.strptime(match.group(1), "%Y%m%d").date().isoformat()
        season = season_name(date, seasons)
        if season is None:
            continue
        try:
            with xr.open_dataset(handle, group="PRODUCT", engine="h5netcdf") as dataset:
                missing = [x for x in variables if x not in dataset]
                if missing:
                    raise RuntimeError(f"Missing {missing} in {name}")
                lon, lat, xch4, qa = [np.asarray(dataset[x].values).ravel() for x in variables]
        except Exception as error:
            if getattr(error, "status", None) == 403 or "403" in str(error):
                raise RuntimeError(
                    "NASA GES DISC denied access to the protected file (HTTP 403). "
                    "Authorize the 'NASA GESDISC DATA ARCHIVE' application for this "
                    f"Earthdata account, then rerun: {GES_DISC_AUTHORIZATION_URL}"
                ) from error
            raise
        keep = (
            np.isfinite(lon) & np.isfinite(lat) & np.isfinite(xch4) & np.isfinite(qa)
            & (lon >= b["west"]) & (lon <= b["east"])
            & (lat >= b["south"]) & (lat <= b["north"])
            & (qa > product["qa_min_exclusive"])
        )
        if not keep.any():
            continue
        frame = pd.DataFrame(
            {
                "lon": lon[keep], "lat": lat[keep], "xch4_ppb": xch4[keep],
                "qa_value": qa[keep], "acquisition_date": date, "source_file": name,
            }
        )
        output = temporary_outputs[season]
        frame.to_csv(output, mode="a", header=not output.exists(), index=False)
        counts[season] += len(frame)
    completed = [name for name, output in temporary_outputs.items() if output.exists()]
    if not completed:
        raise RuntimeError("No filtered observations were written")
    if not args.max_granules:
        missing_outputs = sorted(set(outputs) - set(completed))
        if missing_outputs:
            raise RuntimeError(f"No filtered observations were written for season(s): {missing_outputs}")
    for name in completed:
        temporary_outputs[name].replace(outputs[name])
    print(json.dumps(counts, indent=2))


if __name__ == "__main__":
    main()
