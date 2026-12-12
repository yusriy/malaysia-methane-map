#!/usr/bin/env python3
"""Create a metadata-only storage plan. This script never downloads raster data."""

import argparse
import csv
import datetime as dt
import json
import pathlib
import urllib.parse
import urllib.request

USER_AGENT = "methane-map-reproducibility-planner/1.0"


def read_json(url, timeout=90):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.load(response)


def cmr_granules(collection_id, bbox, start, end_exclusive):
    params = urllib.parse.urlencode(
        {
            "collection_concept_id": collection_id,
            "bounding_box": ",".join(str(x) for x in bbox),
            "temporal": f"{start}T00:00:00Z,{end_exclusive}T00:00:00Z",
            "page_size": 2000,
        }
    )
    url = f"https://cmr.earthdata.nasa.gov/search/granules.json?{params}"
    return read_json(url)["feed"].get("entry", [])


def head_metadata(url, timeout=60):
    request = urllib.request.Request(
        url, method="HEAD", headers={"User-Agent": USER_AGENT}
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return {
            "bytes": int(response.headers["Content-Length"]),
            "etag": response.headers.get("ETag", ""),
        }


def date_in_season(value, season):
    observed = dt.date.fromisoformat(value[:10])
    return (
        dt.date.fromisoformat(season["start"])
        <= observed
        < dt.date.fromisoformat(season["end_exclusive"])
    )


def reported_mb_to_gib(items):
    # CMR's granule_size field is reported in MB; retain it as an estimate.
    return sum(float(item.get("granule_size", 0)) for item in items) / 1024


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--output-dir", default="outputs/metadata")
    args = parser.parse_args()

    config_path = pathlib.Path(args.config).resolve()
    project_dir = config_path.parent.parent
    config = json.loads(config_path.read_text())
    output_dir = (project_dir / args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    bbox_cfg = config["study"]["bbox"]
    bbox = [bbox_cfg["west"], bbox_cfg["south"], bbox_cfg["east"], bbox_cfg["north"]]
    tropomi_bbox_cfg = config["tropomi"].get("procurement_bbox", bbox_cfg)
    tropomi_bbox = [
        tropomi_bbox_cfg["west"], tropomi_bbox_cfg["south"],
        tropomi_bbox_cfg["east"], tropomi_bbox_cfg["north"],
    ]
    seasons = config["study"]["seasons"]
    all_start = min(x["start"] for x in seasons)
    all_end = max(x["end_exclusive"] for x in seasons)
    rows = []
    details = {"generated_utc": dt.datetime.now(dt.timezone.utc).isoformat(), "datasets": {}}

    tropomi_catalog = cmr_granules(
        config["tropomi"]["collection_concept_id"], tropomi_bbox, all_start, all_end
    )
    manifest_path = project_dir / "outputs/provenance/tropomi_source_granules.csv"
    if manifest_path.exists():
        with manifest_path.open(newline="") as handle:
            exact_ids = {row["producer_granule_id"] for row in csv.DictReader(handle)}
        tropomi = [item for item in tropomi_catalog if item.get("producer_granule_id") in exact_ids]
        missing_ids = exact_ids - {item.get("producer_granule_id") for item in tropomi}
        if missing_ids:
            raise RuntimeError(f"CMR did not return {len(missing_ids)} exact TROPOMI manifest granule(s)")
    else:
        tropomi = tropomi_catalog
    details["datasets"]["tropomi_catalog"] = tropomi_catalog
    details["datasets"]["tropomi_exact_selection"] = tropomi
    for season in seasons:
        selected = [x for x in tropomi if date_in_season(x["time_start"], season)]
        rows.append(
            {
                "dataset": "TROPOMI CH4 full orbit files",
                "segment": season["name"],
                "items": len(selected),
                "estimated_gib": f"{reported_mb_to_gib(selected):.3f}",
                "exact_bytes": "",
                "status": "PLAN_ONLY",
                "note": "Avoid full download; stream selected variables or use server-side processing.",
            }
        )

    modis_cfg = config["modis"]
    modis = cmr_granules(
        modis_cfg["collection_concept_id"],
        bbox,
        f"{modis_cfg['year']}-01-01",
        f"{modis_cfg['year'] + 1}-01-01",
    )
    # Annual CMR extents touch at midnight; the temporal query can therefore
    # include both adjacent years. Select the MODIS acquisition-year tag.
    modis_year_tag = f".A{modis_cfg['year']}001."
    modis = [x for x in modis if modis_year_tag in x.get("producer_granule_id", "")]
    supplied_bbox_cfg = modis_cfg["supplied_mosaic_bbox"]
    supplied_bbox = [
        supplied_bbox_cfg["west"], supplied_bbox_cfg["south"],
        supplied_bbox_cfg["east"], supplied_bbox_cfg["north"],
    ]
    modis_supplied = cmr_granules(
        modis_cfg["collection_concept_id"], supplied_bbox,
        f"{modis_cfg['year']}-01-01", f"{modis_cfg['year'] + 1}-01-01",
    )
    modis_supplied = [x for x in modis_supplied if modis_year_tag in x.get("producer_granule_id", "")]
    details["datasets"]["modis_master_grid"] = modis
    details["datasets"]["modis_supplied_mosaic"] = modis_supplied
    by_tile = {
        item.get("producer_granule_id", "").split(".")[2]: item for item in modis_supplied
        if len(item.get("producer_granule_id", "").split(".")) > 2
    }
    for label, tile_ids in (
        ("exact supplied footprint", modis_cfg["exact_supplied_tile_ids"]),
        ("minimal master-grid footprint", modis_cfg["minimal_tile_ids_for_master_grid"]),
    ):
        selected = [by_tile[x] for x in tile_ids if x in by_tile]
        rows.append(
            {
                "dataset": "MODIS MCD12Q1.061",
                "segment": f"{modis_cfg['year']} — {label}",
                "items": len(selected),
                "estimated_gib": f"{reported_mb_to_gib(selected):.3f}",
                "exact_bytes": "",
                "status": "PLAN_ONLY",
                "note": "Use the three-tile option for the configured master grid; eight tiles reproduce the supplied broad mosaic.",
            }
        )

    s2_cfg = config["sentinel2_lulc"]
    s2_items = []
    for tile_id in s2_cfg["tile_ids"]:
        url = f"{s2_cfg['base_url']}/{tile_id}_{s2_cfg['year']}.tif"
        remote = head_metadata(url)
        s2_items.append({"tile_id": tile_id, "url": url, **remote})
    details["datasets"]["sentinel2_lulc"] = s2_items
    s2_bytes = sum(x["bytes"] for x in s2_items)
    rows.append(
        {
            "dataset": "Impact Observatory 10m annual LULC",
            "segment": str(s2_cfg["year"]),
            "items": len(s2_items),
            "estimated_gib": f"{s2_bytes / 1024**3:.3f}",
            "exact_bytes": s2_bytes,
            "status": "PLAN_ONLY",
            "note": "Public COGs; can be read remotely by range request.",
        }
    )

    era5_cfg = config["era5"]
    corrected_chunks = [
        {
            "start": season["start"], "end_exclusive": season["end_exclusive"],
            "area": era5_cfg["corrected_area"],
        }
        for season in seasons
    ]
    for label, chunks, status, note in (
        (
            "corrected exact-season requests", corrected_chunks, "CORRECTED_REQUEST",
            "Recommended route; exact seasonal days and reviewed regional area.",
        ),
        (
            "six reconstructed legacy chunks", era5_cfg["chunks"], "RECONSTRUCTED_REQUEST",
            "Legacy comparison only; includes the anomalously broad NEM_part1 area.",
        ),
    ):
        estimate_bytes = 0
        total_fields = 0
        for chunk in chunks:
            days = (dt.date.fromisoformat(chunk["end_exclusive"]) - dt.date.fromisoformat(chunk["start"])).days
            north, west, south, east = chunk["area"]
            nlon = int(round((east - west) / era5_cfg["grid_degrees"])) + 1
            nlat = int(round((north - south) / era5_cfg["grid_degrees"])) + 1
            fields = days * len(era5_cfg["hours"]) * len(era5_cfg["variables"])
            estimate_bytes += nlon * nlat * fields * 4
            total_fields += fields
        rows.append(
            {
                "dataset": "ERA5 hourly source fields",
                "segment": label,
                "items": total_fields,
                "estimated_gib": f"{estimate_bytes / 1024**3:.3f}",
                "exact_bytes": "",
                "status": status,
                "note": f"Uncompressed float32 estimate before GRIB compression. {note}",
            }
        )

    csv_path = output_dir / "download_plan.csv"
    with csv_path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)
    json_path = output_dir / "catalog_inventory.json"
    json_path.write_text(json.dumps(details, indent=2))

    print("Metadata only: no satellite or reanalysis arrays were downloaded.")
    for row in rows:
        size = f"{row['estimated_gib']} GiB" if row["estimated_gib"] else "unknown"
        print(f"{row['dataset']} | {row['segment']} | {row['items']} item(s) | {size} | {row['status']}")
    print(f"Wrote {csv_path}")
    print(f"Wrote {json_path}")


if __name__ == "__main__":
    main()
