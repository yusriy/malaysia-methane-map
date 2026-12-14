#!/usr/bin/env python3
"""Render ERA5 requests; submit them only when --execute is supplied.

Completed GRIB files are validated and skipped by default. Downloads are first
written to ``.part`` files and atomically renamed, making interrupted runs safe
to repeat.
"""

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


def request_records(config, mode, project_dir):
    """Yield deterministic request/target records for planning and execution."""
    era5 = config["era5"]
    for chunk in request_chunks(config, mode):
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
            target = (
                project_dir / config["paths"]["raw"] / "era5_hourly" / mode
                / chunk["name"] / f"{month_start:%Y-%m}.grib"
            )
            yield {
                "mode": mode,
                "season": chunk["name"],
                "start": month_start.isoformat(),
                "end_exclusive": month_end.isoformat(),
                "dataset": era5["dataset"],
                "request": request,
                "target": str(target),
            }


def valid_grib(path):
    """Use the format signature to reject empty or interrupted targets."""
    if not path.is_file() or path.stat().st_size < 8:
        return False
    with path.open("rb") as handle:
        return handle.read(4) == b"GRIB"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument(
        "--mode", choices=("corrected", "legacy"), default="corrected",
        help="corrected uses exact seasonal dates and the reviewed area; legacy preserves recovered student chunks",
    )
    parser.add_argument("--execute", action="store_true")
    parser.add_argument(
        "--overwrite", action="store_true",
        help="replace valid completed files instead of skipping them",
    )
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project_dir = config_path.parent.parent
    config = json.loads(config_path.read_text())
    era5 = config["era5"]

    records = list(request_records(config, args.mode, project_dir))
    for record in records:
        display = dict(record)
        display["target"] = str(pathlib.Path(record["target"]).relative_to(project_dir))
        print(json.dumps(display))
    if not args.execute:
        print("PLAN ONLY: no CDS jobs were submitted. Add --execute after reviewing the requests.", file=sys.stderr)
        return

    pending = []
    for record in records:
        target = pathlib.Path(record["target"])
        if target.exists() and not args.overwrite:
            if not valid_grib(target):
                raise RuntimeError(
                    f"Existing target is not a valid GRIB: {target}. "
                    "Move it aside or rerun with --overwrite."
                )
            print(f"SKIP valid existing file ({target.stat().st_size:,} bytes): {target}", file=sys.stderr)
            continue
        pending.append(record)

    if not pending:
        print("All requested ERA5 files are already present and valid.", file=sys.stderr)
        return
    try:
        import cdsapi
    except ImportError as error:
        raise SystemExit("Install requirements-download.txt before using --execute") from error
    client = cdsapi.Client()

    for record in pending:
        target = pathlib.Path(record["target"])
        target.parent.mkdir(parents=True, exist_ok=True)
        temporary = target.with_suffix(target.suffix + ".part")
        if temporary.exists():
            temporary.unlink()
        client.retrieve(era5["dataset"], record["request"], str(temporary))
        if not valid_grib(temporary):
            raise RuntimeError(f"CDS returned an invalid or empty GRIB: {temporary}")
        temporary.replace(target)
        print(f"WROTE {target.stat().st_size:,} bytes: {target}", file=sys.stderr)


if __name__ == "__main__":
    main()
