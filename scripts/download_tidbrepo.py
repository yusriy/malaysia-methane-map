#!/usr/bin/env python3
"""Optionally download the public TIDBRepo 2024 TROPOMI table for comparison."""

import argparse
import pathlib
import urllib.request

DATABASE_ID = "bdb03710-4c1c-46b2-9b24-122d6bf794be"
TABLE_ID = "44baa187-dac0-4b29-b185-27d2e2fd8d83"
URL = f"https://tidbrepo.usm.my/api/v1/database/{DATABASE_ID}/table/{TABLE_ID}/data"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--output", default="data/external/tidbrepo/TROPOMI_2024_Whole_Malaysia.csv")
    args = parser.parse_args()
    print(f"Public table: {URL}")
    print("Expected size: approximately 2 MB; 24,477 rows at last provenance check.")
    print("This is a derived comparison dataset, not the authoritative satellite source.")
    if not args.execute:
        print("PLAN ONLY: nothing downloaded. Add --execute to retrieve the public CSV.")
        return
    output = pathlib.Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    request = urllib.request.Request(URL, headers={"Accept": "text/csv", "User-Agent": "malaysia-methane-map/1.0"})
    with urllib.request.urlopen(request, timeout=120) as source, output.open("wb") as sink:
        while True:
            block = source.read(1024 * 1024)
            if not block:
                break
            sink.write(block)
    print(f"Wrote {output} ({output.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
