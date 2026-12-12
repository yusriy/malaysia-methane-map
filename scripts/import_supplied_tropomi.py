#!/usr/bin/env python3
"""Convert Zarifah's four supplied XLSX files into pipeline CSVs without pandas."""

import csv
import datetime as dt
import json
import pathlib
import re
import xml.etree.ElementTree as ET
import zipfile

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
EPOCH = dt.datetime(1899, 12, 30)


def rows(path):
    with zipfile.ZipFile(path) as archive:
        root = ET.fromstring(archive.read("xl/worksheets/sheet1.xml"))
    header = {}
    for row in root.iter(NS + "row"):
        values = {}
        for cell in row.findall(NS + "c"):
            column = re.match(r"[A-Z]+", cell.attrib["r"]).group()
            inline = cell.find(NS + "is/" + NS + "t")
            number = cell.find(NS + "v")
            values[column] = inline.text if inline is not None else (number.text if number is not None else "")
        if row.attrib.get("r") == "1":
            header = {column: value for column, value in values.items()}
            continue
        record = {header[column]: value for column, value in values.items() if column in header}
        serial = float(record["date"])
        stamp = EPOCH + dt.timedelta(days=serial)
        yield {
            "lat": record["lat"],
            "lon": record["lon"],
            "xch4_ppb": record["xch4_ppb"],
            "qa_value": record["qa"],
            "acquisition_datetime_utc": stamp.isoformat(timespec="seconds") + "Z",
            "acquisition_date": stamp.date().isoformat(),
            "source_workbook": path.name,
        }


def main():
    project = pathlib.Path(__file__).resolve().parent.parent
    config = json.loads((project / "config/study.json").read_text())
    destination = project / config["paths"]["interim"] / "tropomi_csv"
    destination.mkdir(parents=True, exist_ok=True)
    sources = sorted((project / "data").glob("S5P*/*.xlsx"))
    if len(sources) != 4:
        raise SystemExit(f"Expected four supplied TROPOMI workbooks; found {len(sources)}")
    mapping = {"NEM2024": "NEM", "TRANS1": "TRANS1", "SWM2024": "SWM", "TRANS2": "TRANS2"}
    total = 0
    for source in sources:
        season = next(value for token, value in mapping.items() if token in source.parent.name)
        output = destination / f"TROPOMI_XCH4_{season}_Malaysia_Only.csv"
        records = list(rows(source))
        with output.open("w", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=records[0].keys())
            writer.writeheader()
            writer.writerows(records)
        total += len(records)
        print(f"{season}: {len(records):,} rows -> {output}")
    print(f"Imported {total:,} supplied rows. No network access used.")


if __name__ == "__main__":
    main()
