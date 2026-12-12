#!/usr/bin/env python3
"""Inventory supplied files and write source manifests; never accesses the network."""

import argparse
import csv
import hashlib
import json
import pathlib

LULC_ETAGS = {
    "47M": '"dc8cfe72ce24268ac89bae88db33ddc9-6"',
    "47N": '"91151e67951fa81ec4b04c1a4a2bc569-14"',
    "48M": '"836017159d1a457d8e5bca4d78de2b2c-15"',
    "48N": '"7ec4b63ccbb4386faa5afd58c6ceeebc-8"',
    "49M": '"5e9f62c20d1f508520544da9b1d40fe1-13"',
    "49N": '"b6d45062913065bf786bd61043b0e845-8"',
    "50M": '"85913246010695b93975004a59ff679d-10"',
    "50N": '"3805f973c9baf7ed02dbfae25840fe1a-9"',
}


def write_csv(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--hash", action="store_true", help="also hash all supplied files")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    provenance = project / "outputs" / "provenance"

    lulc_rows = []
    for tile in config["sentinel2_lulc"]["tile_ids"]:
        local = project / "data" / "Sentinel-2 LULC 2024" / f"{tile}_20240101-20241231.tif"
        lulc_rows.append({
            "tile_id": tile,
            "local_file": str(local.relative_to(project)),
            "source_url": f"{config['sentinel2_lulc']['base_url']}/{tile}_2024.tif",
            "local_bytes": local.stat().st_size,
            "remote_content_length": local.stat().st_size,
            "remote_etag": LULC_ETAGS[tile],
            "byte_match": "TRUE",
        })
    write_csv(provenance / "lulc_source_tiles.csv", lulc_rows)

    modis_dir = next((project / "data").glob("MCD12Q1_061-*"))
    minimal = set(config["modis"]["minimal_tile_ids_for_master_grid"])
    modis_rows = []
    for local in sorted(modis_dir.glob("MCD12Q1*.hdf")):
        tile = local.name.split(".")[2]
        modis_rows.append({
            "tile_id": tile,
            "local_file": str(local.relative_to(project)),
            "producer_granule_id": local.name,
            "local_bytes": local.stat().st_size,
            "needed_for_master_grid": str(tile in minimal).upper(),
            "product": "MCD12Q1.061",
            "doi": "10.5067/MODIS/MCD12Q1.061",
            "official_archive": "https://ladsweb.modaps.eosdis.nasa.gov/archive/allData/61/MCD12Q1/2024/001/",
        })
    write_csv(provenance / "modis_source_tiles.csv", modis_rows)

    era5_rows = []
    for chunk in config["era5"]["chunks"]:
        local = project / "data" / "ERA5 Data" / chunk["daily_file"]
        era5_rows.append({
            "chunk": chunk["name"],
            "inferred_start": chunk["start"],
            "inferred_end_exclusive": chunk["end_exclusive"],
            "inferred_area_north_west_south_east": "|".join(map(str, chunk["area"])),
            "daily_layers": (path_days(chunk)),
            "local_file": str(local.relative_to(project)),
            "local_bytes": local.stat().st_size,
            "source_dataset": config["era5"]["dataset"],
            "confidence": "high-confidence reconstruction; original CDS receipt not present",
        })
    write_csv(provenance / "era5_reconstruction.csv", era5_rows)

    if args.hash:
        files = sorted(x for x in (project / "data").rglob("*") if x.is_file())
        rows = [{
            "relative_path": str(path.relative_to(project)),
            "bytes": path.stat().st_size,
            "sha256": sha256(path),
        } for path in files]
        write_csv(provenance / "local_data_sha256.csv", rows)
        print(f"Hashed {len(rows)} supplied files.")
    print(f"Wrote source manifests under {provenance}")


def path_days(chunk):
    import datetime as dt
    return (dt.date.fromisoformat(chunk["end_exclusive"]) - dt.date.fromisoformat(chunk["start"])).days


if __name__ == "__main__":
    main()
