#!/usr/bin/env python3
"""Plan or download exact MCD12Q1.061 tiles; transfer requires --execute."""

import argparse
import json
import pathlib

from earthdata_ids import producer_granule_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--scope", choices=("minimal", "legacy"), default="minimal")
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    product = config["modis"]
    tiles = product["minimal_tile_ids_for_master_grid"] if args.scope == "minimal" else product["exact_supplied_tile_ids"]
    target = project / config["paths"]["raw"] / "modis"
    print(f"Product: {product['product']}.{product['version']} year {product['year']}")
    print(f"Scope: {args.scope}; tiles ({len(tiles)}): {', '.join(tiles)}")
    print(f"Target: {target}")
    if not args.execute:
        print("PLAN ONLY: no Earthdata search or download was performed. Add --execute after review.")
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
        if year_tag in name and len(parts) > 2 and parts[2] in tiles:
            selected.append(result)
    found = {producer_granule_id(result).split(".")[2] for result in selected}
    missing = set(tiles) - found
    if missing:
        raise RuntimeError(f"Earthdata search did not return tile(s): {sorted(missing)}")
    target.mkdir(parents=True, exist_ok=True)
    earthaccess.download(selected, local_path=str(target))
    print(f"Downloaded {len(selected)} MODIS tile(s) to {target}")


if __name__ == "__main__":
    main()
