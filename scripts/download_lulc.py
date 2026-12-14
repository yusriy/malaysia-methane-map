#!/usr/bin/env python3
"""Plan or download public 2024 annual LULC COGs; transfer requires --execute."""

import argparse
import csv
import json
import pathlib
import urllib.request


def valid_tiff(path):
    if not path.is_file() or path.stat().st_size < 8:
        return False
    with path.open("rb") as handle:
        return handle.read(4) in (b"II*\x00", b"MM\x00*", b"II+\x00", b"MM\x00+")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    product = config["sentinel2_lulc"]
    manifest = project / "outputs/provenance/lulc_source_tiles.csv"
    expected = {}
    if manifest.exists():
        with manifest.open(newline="") as handle:
            expected = {row["tile_id"]: int(row["remote_content_length"]) for row in csv.DictReader(handle)}
    target = project / config["paths"]["raw"] / "sentinel2_lulc"
    total = sum(expected.values()) if expected else None
    print(f"Tiles ({len(product['tile_ids'])}): {', '.join(product['tile_ids'])}")
    print(f"Expected transfer: {total:,} bytes ({total / 1024**3:.3f} GiB)" if total else "Expected transfer: verify with plan_downloads.py")
    print(f"Target: {target}")
    if not args.execute:
        print("PLAN ONLY: no COG was downloaded. Use remote_cog mode or add --execute after review.")
        return
    target.mkdir(parents=True, exist_ok=True)
    downloaded = 0
    skipped = 0
    for tile in product["tile_ids"]:
        url = f"{product['base_url']}/{tile}_{product['year']}.tif"
        output = target / f"{tile}_{product['year']}.tif"
        temporary = output.with_suffix(".tif.part")
        if output.exists() and not args.overwrite:
            if tile in expected and output.stat().st_size != expected[tile]:
                raise RuntimeError(
                    f"Existing file has the wrong size for {tile}: "
                    f"{output.stat().st_size} != {expected[tile]}. "
                    "Move it aside or rerun with --overwrite."
                )
            if not valid_tiff(output):
                raise RuntimeError(f"Existing file is not a valid TIFF/BigTIFF: {output}")
            print(f"SKIP valid existing file ({output.stat().st_size:,} bytes): {output}")
            skipped += 1
            continue
        print(f"Downloading {url}")
        request = urllib.request.Request(url, headers={"User-Agent": "malaysia-methane-map/1.0"})
        with urllib.request.urlopen(request, timeout=120) as source, temporary.open("wb") as sink:
            while True:
                block = source.read(1024 * 1024)
                if not block:
                    break
                sink.write(block)
        if tile in expected and temporary.stat().st_size != expected[tile]:
            raise RuntimeError(f"Size mismatch for {tile}: {temporary.stat().st_size} != {expected[tile]}")
        if not valid_tiff(temporary):
            raise RuntimeError(f"Downloaded file is not a valid TIFF/BigTIFF: {temporary}")
        temporary.replace(output)
        downloaded += 1
    print(f"Annual LULC complete: downloaded {downloaded}, skipped {skipped}; target={target}")


if __name__ == "__main__":
    main()
