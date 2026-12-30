#!/usr/bin/env python3
"""Report local acquisition completeness and optionally write SHA-256 records.

This command is offline: it reads configuration, compact source manifests and
local files only. It never contacts a provider or modifies downloaded data.
"""

import argparse
import csv
import hashlib
import json
import pathlib
import sys

try:
    from download_era5 import request_records
except ModuleNotFoundError:  # Imported as scripts.acquisition_status in tests.
    from scripts.download_era5 import request_records


DATASETS = ("tropomi", "era5", "modis", "lulc", "boundary")


def human_size(value):
    size = float(value)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if size < 1024 or unit == "TiB":
            return f"{size:.1f} {unit}"
        size /= 1024


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(8 * 1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def check_magic(path, signatures):
    if not path.is_file() or path.stat().st_size == 0:
        return False, "missing or empty"
    with path.open("rb") as handle:
        header = handle.read(max(len(item) for item in signatures))
    if not any(header.startswith(item) for item in signatures):
        return False, "unexpected file signature"
    return True, "format signature OK"


def check_csv(path):
    if not path.is_file() or path.stat().st_size == 0:
        return False, "missing or empty"
    required = {"lon", "lat", "xch4_ppb", "qa_value", "acquisition_date", "source_file"}
    with path.open(newline="") as handle:
        reader = csv.reader(handle)
        header = set(next(reader, []))
        first = next(reader, None)
    if not required.issubset(header) or first is None:
        return False, "missing required columns or rows"
    return True, "columns and rows OK"


def check_geojson(path):
    if not path.is_file() or path.stat().st_size == 0:
        return False, "missing or empty"
    try:
        value = json.loads(path.read_text())
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return False, "invalid JSON"
    if value.get("type") not in {"Feature", "FeatureCollection"}:
        return False, "not a GeoJSON feature collection"
    return True, "GeoJSON structure OK"


def expected_items(project, config):
    items = []
    interim = project / config["paths"]["interim"] / "tropomi_csv"
    for season in config["study"]["seasons"]:
        name = season["name"]
        items.append(
            {
                "dataset": "tropomi",
                "item_id": name,
                "path": interim / f"TROPOMI_XCH4_{name}_Malaysia_Only.csv",
                "expected_bytes": None,
                "source_identifier": "NASA GES DISC exact 324-granule manifest",
                "check": check_csv,
                "role": "filtered_authoritative_observations",
            }
        )

    for record in request_records(config, "corrected", project):
        items.append(
            {
                "dataset": "era5",
                "item_id": f"{record['season']}:{record['start']}:{record['end_exclusive']}",
                "path": pathlib.Path(record["target"]),
                "expected_bytes": None,
                "source_identifier": record["dataset"],
                "check": lambda path: check_magic(path, (b"GRIB",)),
                "role": "raw_authoritative_source",
            }
        )

    modis_manifest = project / "outputs/provenance/modis_source_tiles.csv"
    modis_rows = {}
    if modis_manifest.exists():
        with modis_manifest.open(newline="") as handle:
            modis_rows = {row["tile_id"]: row for row in csv.DictReader(handle)}
    raw_modis = project / config["paths"]["raw"] / "modis"
    modis_cfg = config["modis"]
    for tile in modis_cfg["minimal_tile_ids_for_master_grid"]:
        row = modis_rows.get(tile, {})
        name = row.get("producer_granule_id")
        if name:
            path = raw_modis / name
        else:
            matches = sorted(raw_modis.glob(f"MCD12Q1.A{modis_cfg['year']}001.{tile}.{modis_cfg['version']}.*.hdf"))
            path = matches[0] if len(matches) == 1 else raw_modis / f"MISSING_{tile}.hdf"
        items.append(
            {
                "dataset": "modis",
                "item_id": tile,
                "path": path,
                "expected_bytes": int(row["local_bytes"]) if row.get("local_bytes") else None,
                "source_identifier": name or f"MCD12Q1.{modis_cfg['version']}:{tile}",
                "check": lambda path: check_magic(path, (b"\x0e\x03\x13\x01",)),
                "role": "raw_authoritative_source",
            }
        )

    lulc_manifest = project / "outputs/provenance/lulc_source_tiles.csv"
    lulc_rows = {}
    if lulc_manifest.exists():
        with lulc_manifest.open(newline="") as handle:
            lulc_rows = {row["tile_id"]: row for row in csv.DictReader(handle)}
    raw_lulc = project / config["paths"]["raw"] / "sentinel2_lulc"
    lulc_cfg = config["sentinel2_lulc"]
    for tile in lulc_cfg["tile_ids"]:
        row = lulc_rows.get(tile, {})
        source = row.get("source_url") or f"{lulc_cfg['base_url']}/{tile}_{lulc_cfg['year']}.tif"
        items.append(
            {
                "dataset": "lulc",
                "item_id": tile,
                "path": raw_lulc / f"{tile}_{lulc_cfg['year']}.tif",
                "expected_bytes": int(row["remote_content_length"]) if row.get("remote_content_length") else None,
                "source_identifier": source,
                "check": lambda path: check_magic(
                    path, (b"II*\x00", b"MM\x00*", b"II+\x00", b"MM\x00+")
                ),
                "role": "raw_authoritative_source",
            }
        )

    boundary = config["boundary"]
    items.append(
        {
            "dataset": "boundary",
            "item_id": boundary["boundary_id"],
            "path": project / boundary["local_file"],
            "expected_bytes": None,
            "source_identifier": boundary["source_url"],
            "check": check_geojson,
            "role": "raw_authoritative_boundary",
        }
    )
    return items


def inspect(item):
    path = item["path"]
    valid, detail = item["check"](path)
    size = path.stat().st_size if path.is_file() else 0
    expected = item["expected_bytes"]
    if valid and expected is not None and size != expected:
        valid = False
        detail = f"size mismatch: {size} != {expected}"
    return valid, size, detail


def write_manifest(project, completed):
    target = project / "outputs/provenance/acquired_files_sha256.csv"
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(".csv.part")
    fields = [
        "dataset", "item_id", "role", "relative_path", "bytes", "sha256",
        "source_identifier", "validation",
    ]
    with temporary.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        for item, size, detail in completed:
            writer.writerow(
                {
                    "dataset": item["dataset"],
                    "item_id": item["item_id"],
                    "role": item["role"],
                    "relative_path": item["path"].relative_to(project),
                    "bytes": size,
                    "sha256": sha256(item["path"]),
                    "source_identifier": item["source_identifier"],
                    "validation": detail,
                }
            )
    temporary.replace(target)
    print(f"Wrote deterministic checksum manifest: {target.relative_to(project)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--dataset", choices=("all",) + DATASETS, default="all")
    parser.add_argument("--write-manifest", action="store_true")
    parser.add_argument("--require-complete", action="store_true")
    args = parser.parse_args()
    if args.write_manifest and args.dataset != "all":
        parser.error("--write-manifest requires --dataset all")

    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    items = expected_items(project, config)
    if args.dataset != "all":
        items = [item for item in items if item["dataset"] == args.dataset]

    completed = []
    failures = []
    for dataset in DATASETS:
        subset = [item for item in items if item["dataset"] == dataset]
        if not subset:
            continue
        total_bytes = 0
        good = 0
        for item in subset:
            valid, size, detail = inspect(item)
            total_bytes += size
            if valid:
                good += 1
                completed.append((item, size, detail))
            else:
                failures.append((item, detail))
        state = "COMPLETE" if good == len(subset) else "INCOMPLETE"
        print(f"{dataset:8} {state:10} {good:2}/{len(subset):2}  {human_size(total_bytes):>10}")

    for item, detail in failures:
        try:
            path = item["path"].relative_to(project)
        except ValueError:
            path = item["path"]
        print(f"MISSING/INVALID {item['dataset']} {item['item_id']}: {path} ({detail})")

    if args.write_manifest and failures:
        print("Checksum manifest was not written because the acquisition is incomplete.")
        raise SystemExit(1)
    if args.write_manifest:
        write_manifest(project, completed)
    if args.require_complete and failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
