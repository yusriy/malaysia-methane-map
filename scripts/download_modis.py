#!/usr/bin/env python3
"""Plan or download exact MCD12Q1.061 tiles; transfer requires --execute."""

import argparse
import csv
import json
import pathlib

from earthdata_ids import producer_granule_id


def valid_hdf4(path):
    if not path.is_file() or path.stat().st_size < 8:
        return False
    with path.open("rb") as handle:
        return handle.read(4) == b"\x0e\x03\x13\x01"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--scope", choices=("minimal", "legacy"), default="minimal")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    product = config["modis"]
    tiles = product["minimal_tile_ids_for_master_grid"] if args.scope == "minimal" else product["exact_supplied_tile_ids"]
    target = project / config["paths"]["raw"] / "modis"
    manifest = project / "outputs/provenance/modis_source_tiles.csv"
    expected = {}
    if manifest.exists():
        with manifest.open(newline="") as handle:
            expected = {row["tile_id"]: row for row in csv.DictReader(handle)}
    print(f"Product: {product['product']}.{product['version']} year {product['year']}")
    print(f"Scope: {args.scope}; tiles ({len(tiles)}): {', '.join(tiles)}")
    print(f"Target: {target}")
    if not args.execute:
        print("PLAN ONLY: no Earthdata search or download was performed. Add --execute after review.")
        return

    missing_tiles = []
    for tile in tiles:
        row = expected.get(tile)
        matches = sorted(target.glob(f"MCD12Q1.A{product['year']}001.{tile}.{product['version']}.*.hdf"))
        output = matches[0] if len(matches) == 1 else None
        if output is not None and not args.overwrite:
            expected_bytes = int(row["local_bytes"]) if row and row.get("local_bytes") else None
            if expected_bytes and output.stat().st_size != expected_bytes:
                raise RuntimeError(
                    f"Existing MODIS tile has the wrong size: {output} "
                    f"({output.stat().st_size} != {expected_bytes}). "
                    "Move it aside or rerun with --overwrite."
                )
            if not valid_hdf4(output):
                raise RuntimeError(f"Existing MODIS tile is not a valid HDF4 file: {output}")
            print(f"SKIP valid existing file ({output.stat().st_size:,} bytes): {output}")
        else:
            missing_tiles.append(tile)
    if not missing_tiles:
        print(f"All {len(tiles)} requested MODIS tiles are already present in {target}")
        return
    try:
        import earthaccess
    except ImportError as error:
        raise SystemExit("Install requirements-download.txt before using --execute") from error
    earthaccess.login()
    bbox = config["study"]["bbox"] if args.scope == "minimal" else product["supplied_mosaic_bbox"]
    results = earthaccess.search_data(
        short_name=product["product"], version=product["version"],
        bounding_box=(bbox["west"], bbox["south"], bbox["east"], bbox["north"]),
        temporal=(f"{product['year']}-01-01", f"{product['year']}-12-31"),
    )
    year_tag = f".A{product['year']}001."
    selected = []
    for result in results:
        name = producer_granule_id(result)
        parts = name.split(".")
        if year_tag in name and len(parts) > 2 and parts[2] in missing_tiles:
            selected.append(result)
    found = {producer_granule_id(result).split(".")[2] for result in selected}
    missing = set(missing_tiles) - found
    if missing:
        raise RuntimeError(f"Earthdata search did not return tile(s): {sorted(missing)}")
    target.mkdir(parents=True, exist_ok=True)
    staging = target / ".partial"
    staging.mkdir(parents=True, exist_ok=True)
    earthaccess.download(selected, local_path=str(staging))
    for result in selected:
        name = producer_granule_id(result)
        tile = name.split(".")[2]
        temporary = staging / name
        if not valid_hdf4(temporary):
            raise RuntimeError(f"Earthdata did not produce a valid local file: {temporary}")
        row = expected.get(tile)
        expected_bytes = int(row["local_bytes"]) if row and row.get("local_bytes") else None
        if expected_bytes and temporary.stat().st_size != expected_bytes:
            raise RuntimeError(
                f"Downloaded MODIS tile has the wrong size: {temporary} "
                f"({temporary.stat().st_size} != {expected_bytes})"
            )
        temporary.replace(target / name)
    print(f"Downloaded {len(selected)} MODIS tile(s) to {target}")


if __name__ == "__main__":
    main()
