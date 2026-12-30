#!/usr/bin/env python3
"""Compute daily mean scalar wind speed from existing hourly ERA5 U/V.

Speed is calculated at every native-grid hour BEFORE daily averaging. No downloads.
"""
import argparse
import hashlib
import json
from pathlib import Path

from download_era5 import request_chunks
from prepare_era5_daily import clip_hourly, open_grib_variables, source_interval


def daily_scalar_speed(u, v, start, end):
    import numpy as np
    import xarray as xr

    u = clip_hourly(u, start, end); v = clip_hourly(v, start, end)
    u, v = xr.align(u, v, join="exact")
    expected = np.arange(np.datetime64(start), np.datetime64(end), np.timedelta64(1, "h"))
    if not np.array_equal(u.time.values, expected):
        raise ValueError("ERA5 wind timestamps are not the complete expected hourly sequence")
    u = u.load(); v = v.load()
    if not np.isfinite(u.values).all() or not np.isfinite(v.values).all():
        raise ValueError("Missing hourly wind components")
    speed = np.hypot(u, v)
    result = speed.resample(time="1D").mean(skipna=False).rename("WS10")
    result.attrs = dict(units="m s-1", long_name="Daily mean 10 m scalar wind speed",
                        calculation="UTC mean of hourly sqrt(u10**2 + v10**2)",
                        cell_methods="time: mean (interval: 1 hour)")
    return result.astype("float32")


def main():
    import numpy as np
    import xarray as xr

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    args = parser.parse_args()
    cfg_path = Path(args.config); cfg = json.loads(cfg_path.read_text())
    source_root = Path(cfg["paths"]["raw"])/"era5_hourly"/"corrected"
    output = Path(cfg["paths"]["interim"])/"era5_wind_speed"/"corrected"
    output.mkdir(parents=True, exist_ok=True)
    target = output/"study_daily_wind_speed.nc"; receipt = output/"receipt.json"
    tasks = []
    for chunk in request_chunks(cfg, "corrected"):
        files = sorted((source_root/chunk["name"]).glob("*.grib"))
        if not files:
            raise ValueError(f"Missing existing hourly ERA5: {chunk['name']}")
        for path in files:
            start, end = source_interval(path, chunk)
            tasks.append((path, start, end))
    dependencies = [cfg_path, Path(__file__), Path("scripts/prepare_era5_daily.py"),
                    Path("scripts/download_era5.py"), *[t[0] for t in tasks]]
    fingerprint = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in dependencies}
    if receipt.exists() and target.exists():
        old = json.loads(receipt.read_text())
        if old.get("inputs") == fingerprint and old.get("output_sha256") == hashlib.sha256(target.read_bytes()).hexdigest():
            print("Reusing verified hourly-derived daily scalar wind speed", flush=True)
            return
    pieces = []
    for source, start, end in tasks:
        print(f"Calculating hourly scalar wind speed: {source}", flush=True)
        arrays = open_grib_variables(source, {"U10": "u10", "V10": "v10"})
        for a in arrays.values():
            if a.attrs.get("units") not in {"m s**-1", "m s-1", "m/s"}:
                raise ValueError(f"Unexpected wind unit {a.attrs.get('units')}")
        pieces.append(daily_scalar_speed(arrays["U10"], arrays["V10"], start, end).load())
    speed = xr.concat(pieces, dim="time").sortby("time")
    expected = np.concatenate([np.arange(np.datetime64(s["start"]), np.datetime64(s["end_exclusive"]),
        np.timedelta64(1, "D")) for s in cfg["study"]["seasons"]])
    if not np.array_equal(speed.time.values.astype("datetime64[D]"), np.sort(expected)):
        raise ValueError("Wind-speed dates disagree with the complete study calendar")
    dataset = speed.to_dataset()
    dataset.attrs.update(source="Existing authoritative ERA5 hourly GRIBs", time_zone="UTC",
                         provenance="scripts/prepare_hotspot_wind.py",
                         note="Scalar speed before daily mean; distinct from magnitude of daily mean U/V")
    temporary = target.with_suffix(".nc.part")
    dataset.to_netcdf(temporary, engine="h5netcdf", encoding={"WS10": {"zlib": True, "complevel": 4}})
    temporary.replace(target)
    receipt.write_text(json.dumps(dict(inputs=fingerprint, output_sha256=hashlib.sha256(target.read_bytes()).hexdigest(),
        days=len(expected), method="mean_UTC_day(hypot(hourly_u10,hourly_v10))",
        numpy=np.__version__, xarray=xr.__version__), indent=2)+"\n")
    print(f"Wrote {len(expected)} daily scalar wind-speed layers: {target}", flush=True)


if __name__ == "__main__":
    main()
