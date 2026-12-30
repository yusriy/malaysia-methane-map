#!/usr/bin/env python3
"""Plan or download the frozen Malaysia ADM0 boundary; transfer requires --execute."""

import argparse
import json
import pathlib
import urllib.request


def valid_geojson(path):
    if not path.is_file() or path.stat().st_size == 0:
        return False
    try:
        value = json.loads(path.read_text())
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return False
    return value.get("type") in {"Feature", "FeatureCollection"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()

    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    boundary = config["boundary"]
    target = project / boundary["local_file"]

    print(f"Boundary: {boundary['boundary_id']} ({boundary['source']})")
    print(f"Snapshot: {boundary['release_snapshot']}")
    print(f"Licence: {boundary['license']}")
    print(f"Source: {boundary['source_url']}")
    print(f"Target: {target.relative_to(project)}")
    if not args.execute:
        print("PLAN ONLY: no boundary was downloaded. Add --execute after review.")
        return
    if target.exists() and not args.overwrite:
        if not valid_geojson(target):
            raise RuntimeError(f"Existing boundary is not valid GeoJSON: {target}")
        print(f"SKIP valid existing boundary ({target.stat().st_size:,} bytes): {target}")
        return

    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(target.suffix + ".part")
    request = urllib.request.Request(
        boundary["source_url"], headers={"User-Agent": "malaysia-methane-map/1.0"}
    )
    with urllib.request.urlopen(request, timeout=120) as source, temporary.open("wb") as sink:
        while True:
            block = source.read(1024 * 1024)
            if not block:
                break
            sink.write(block)
    if not valid_geojson(temporary):
        raise RuntimeError(f"Downloaded boundary is not valid GeoJSON: {temporary}")
    temporary.replace(target)
    print(f"Downloaded {target.stat().st_size:,} bytes to {target}")


if __name__ == "__main__":
    main()
