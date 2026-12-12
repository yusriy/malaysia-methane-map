#!/usr/bin/env python3
"""Map timestamps in supplied XLSX files to CMR granules without downloading arrays."""

import argparse
import collections
import csv
import datetime as dt
import json
import pathlib
import re
import xml.etree.ElementTree as ET
import zipfile

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
EXCEL_EPOCH = dt.datetime(1899, 12, 30, tzinfo=dt.timezone.utc)


def timestamps_and_counts(path):
    counts = collections.Counter()
    with zipfile.ZipFile(path) as archive:
        root = ET.fromstring(archive.read("xl/worksheets/sheet1.xml"))
    for row in root.iter(NS + "row"):
        if row.attrib.get("r") == "1":
            continue
        for cell in row.findall(NS + "c"):
            if re.match(r"E\d+$", cell.attrib.get("r", "")):
                value = cell.find(NS + "v")
                if value is not None:
                    stamp = EXCEL_EPOCH + dt.timedelta(days=float(value.text))
                    counts[stamp] += 1
                break
    return counts


def parse_utc(value):
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))


def interval_distance(stamp, item):
    start, end = parse_utc(item["time_start"]), parse_utc(item["time_end"])
    if start <= stamp <= end:
        return 0.0
    return min(abs((stamp - start).total_seconds()), abs((stamp - end).total_seconds()))


def link(item, token):
    for candidate in item.get("links", []):
        if token in candidate.get("rel", "") and not candidate.get("inherited"):
            return candidate.get("href", "")
    return ""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--catalog", default="outputs/metadata/catalog_inventory.json")
    parser.add_argument("--data-dir", default="data")
    parser.add_argument("--output", default="outputs/provenance/tropomi_source_granules.csv")
    args = parser.parse_args()
    project = pathlib.Path(__file__).resolve().parent.parent
    catalog = json.loads((project / args.catalog).read_text())["datasets"]["tropomi"]
    workbooks = sorted((project / args.data_dir).glob("S5P*/*.xlsx"))
    rows = []
    for workbook in workbooks:
        folder = workbook.parent.name
        season = next(x for x in ("NEM", "TRANS1", "SWM", "TRANS2") if x in folder)
        for stamp, count in sorted(timestamps_and_counts(workbook).items()):
            candidate = min(catalog, key=lambda x: interval_distance(stamp, x))
            offset = interval_distance(stamp, candidate)
            if offset > 1.1:
                raise RuntimeError(f"No granule match within 1.1 seconds for {stamp.isoformat()}")
            granule = candidate["producer_granule_id"]
            parts = granule.split("_")
            rows.append({
                "season": season,
                "workbook": workbook.name,
                "xlsx_timestamp_utc": stamp.isoformat().replace("+00:00", "Z"),
                "xlsx_rows": count,
                "producer_granule_id": granule,
                "cmr_concept_id": candidate["id"],
                "cmr_time_start": candidate["time_start"],
                "cmr_time_end": candidate["time_end"],
                "match_offset_seconds": f"{offset:.6f}",
                "processing_mode": parts[1] if len(parts) > 1 else "",
                "processor_version": parts[-2] if len(parts) > 2 else "",
                "granule_size_mb_reported": candidate.get("granule_size", ""),
                "https_url": link(candidate, "/data#"),
                "s3_url": link(candidate, "/s3#"),
                "opendap_url": link(candidate, "/service#"),
            })
    output = project / args.output
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=rows[0])
        writer.writeheader()
        writer.writerows(rows)
    print(f"Mapped {len(rows)} workbook timestamps to {len({x['producer_granule_id'] for x in rows})} granules.")
    print(f"Wrote {output}")


if __name__ == "__main__":
    main()
