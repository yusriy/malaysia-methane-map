#!/usr/bin/env python3
"""Plan or download the exact TROPOMI orbit files; large transfer requires two flags."""

import argparse
import csv
import datetime as dt
import json
import pathlib

from earthdata_ids import producer_granule_id


def read_manifest(path, season=None):
    with path.open(newline="") as handle:
        rows = list(csv.DictReader(handle))
    if season:
        rows = [row for row in rows if row["season"] == season]
    if not rows:
        raise RuntimeError("No TROPOMI granules matched the requested selection")
    ids = [row["producer_granule_id"] for row in rows]
    if len(ids) != len(set(ids)):
        raise RuntimeError("The TROPOMI manifest contains duplicate granule identifiers")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--manifest", default="outputs/provenance/tropomi_source_granules.csv")
    parser.add_argument("--season", choices=("NEM", "TRANS1", "SWM", "TRANS2"))
    parser.add_argument("--execute", action="store_true")
    parser.add_argument(
        "--accept-large-download", action="store_true",
        help="required with --execute when the reported transfer exceeds the configured guard",
    )
    args = parser.parse_args()

    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    manifest = pathlib.Path(args.manifest)
    if not manifest.is_absolute():
        manifest = project / manifest
    rows = read_manifest(manifest, args.season)
    total_gib = sum(float(row["granule_size_mb_reported"]) for row in rows) / 1024
    target = project / config["paths"]["raw"] / "tropomi"

    print(f"Authority: {config['tropomi']['source']}")
    print(f"Collection: {config['tropomi']['short_name']} version {config['tropomi']['version']}")
    print(f"Manifest: {manifest}")
    print(f"Selection: {args.season or 'all four seasons'}; {len(rows)} exact granules")
    print(f"Reported transfer: {total_gib:.2f} GiB")
    print(f"Target: {target}")
    if not args.execute:
        print("PLAN ONLY: no orbit files were downloaded. Prefer stream_tropomi_to_csv.py unless full offline archives are required.")
        return

    guard = float(config["tropomi"]["download_guard_gib"])
    if total_gib > guard and not args.accept_large_download:
        raise SystemExit(
            f"Refusing {total_gib:.2f} GiB transfer above {guard:.2f} GiB guard. "
            "Review the plan, then add --accept-large-download if full files are required."
        )
    try:
        import earthaccess
    except ImportError as error:
        raise SystemExit("Install requirements-download.txt before using --execute") from error

    first = min(row["cmr_time_start"][:10] for row in rows)
    last = max(row["cmr_time_end"][:10] for row in rows)
    last_inclusive = (dt.date.fromisoformat(last) + dt.timedelta(days=1)).isoformat()
    product = config["tropomi"]
    bbox = product["procurement_bbox"]
    earthaccess.login()
    results = earthaccess.search_data(
        short_name=product["short_name"], version=product["version"],
        bounding_box=(bbox["west"], bbox["south"], bbox["east"], bbox["north"]),
        temporal=(first, last_inclusive),
    )
    exact = {row["producer_granule_id"] for row in rows}
    selected = [result for result in results if producer_granule_id(result) in exact]
    found = {producer_granule_id(result) for result in selected}
    missing = exact - found
    if missing:
        raise RuntimeError(f"Earthdata search did not return {len(missing)} manifest granule(s)")
    target.mkdir(parents=True, exist_ok=True)
    earthaccess.download(selected, local_path=str(target))
    print(f"Downloaded {len(selected)} exact TROPOMI granules to {target}")


if __name__ == "__main__":
    main()
