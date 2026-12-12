#!/usr/bin/env python3
"""Render ERA5 requests; submit them only when --execute is supplied."""

import argparse
import calendar
import datetime as dt
import json
import pathlib
import sys


def month_groups(start, end_exclusive):
    current = start
    while current < end_exclusive:
        last_day = calendar.monthrange(current.year, current.month)[1]
        month_end = min(dt.date(current.year, current.month, last_day) + dt.timedelta(days=1), end_exclusive)
        yield current, month_end
        current = month_end


def request_chunks(config, mode):
    """Return exact-season chunks or the reconstructed legacy chunks."""
    if mode == "legacy":
        return config["era5"]["chunks"]
    area = config["era5"]["corrected_area"]
    return [
        {
            "name": season["name"],
            "start": season["start"],
            "end_exclusive": season["end_exclusive"],
            "area": area,
        }
        for season in config["study"]["seasons"]
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument(
        "--mode", choices=("corrected", "legacy"), default="corrected",
        help="corrected uses exact seasonal dates and the reviewed area; legacy preserves recovered student chunks",
    )
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project_dir = config_path.parent.parent
    config = json.loads(config_path.read_text())
    era5 = config["era5"]

    client = None
    if args.execute:
        try:
            import cdsapi
        except ImportError as error:
            raise SystemExit("Install requirements-download.txt before using --execute") from error
        client = cdsapi.Client()

    for chunk in request_chunks(config, args.mode):
        start = dt.date.fromisoformat(chunk["start"])
        end = dt.date.fromisoformat(chunk["end_exclusive"])
        for month_start, month_end in month_groups(start, end):
            days = []
            day = month_start
            while day < month_end:
                days.append(f"{day.day:02d}")
                day += dt.timedelta(days=1)
            request = {
                "product_type": era5["product_type"],
                "variable": era5["variables"],
                "year": f"{month_start.year:04d}",
                "month": f"{month_start.month:02d}",
                "day": days,
                "time": era5["hours"],
                "area": chunk["area"],
                "grid": [era5["grid_degrees"], era5["grid_degrees"]],
                "data_format": era5["data_format"],
                "download_format": era5["download_format"],
            }
            target = project_dir / config["paths"]["raw"] / "era5_hourly" / args.mode / chunk["name"] / f"{month_start:%Y-%m}.grib"
            print(json.dumps({"mode": args.mode, "dataset": era5["dataset"], "request": request, "target": str(target)}))
            if client is not None:
                target.parent.mkdir(parents=True, exist_ok=True)
                client.retrieve(era5["dataset"], request, str(target))

    if not args.execute:
        print("PLAN ONLY: no CDS jobs were submitted. Add --execute after reviewing the requests.", file=sys.stderr)


if __name__ == "__main__":
    main()
