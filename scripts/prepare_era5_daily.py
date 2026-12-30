#!/usr/bin/env python3
"""Convert downloaded ERA5 hourly GRIB files to date-bearing daily NetCDFs."""

import argparse
import calendar
import datetime as dt
import json
import pathlib

try:
    from .download_era5 import request_chunks
except ImportError:  # Direct execution: python scripts/prepare_era5_daily.py
    from download_era5 import request_chunks


def normalize_time(array):
    import numpy as np

    array = array.squeeze(drop=True)
    if "valid_time" in array.coords:
        valid = array["valid_time"]
        if valid.ndim == 1 and valid.dims == ("time",):
            array = array.assign_coords(time=valid.values)
        elif valid.ndim > 1:
            dims = list(valid.dims)
            times = valid.stack(observation=dims).values
            array = array.stack(observation=dims)
            for coordinate in set(dims + ["valid_time"]):
                if coordinate in array.coords:
                    array = array.drop_vars(coordinate)
            array = array.assign_coords(observation=times).rename(observation="time")
    if "time" not in array.dims:
        candidates = [name for name in array.dims if np.issubdtype(array[name].dtype, np.datetime64)]
        if len(candidates) != 1:
            raise ValueError(f"Cannot identify time dimension for {array.name}; dimensions={array.dims}")
        array = array.rename({candidates[0]: "time"})
    array = array.sortby("time")
    _, indices = np.unique(array["time"].values, return_index=True)
    return array.isel(time=sorted(indices))


def open_grib_variables(path, variable_map):
    import cfgrib

    datasets = cfgrib.open_datasets(str(path), backend_kwargs={"indexpath": ""})
    available = {}
    for dataset in datasets:
        for name in dataset.data_vars:
            available[name] = dataset[name]
    missing = [alias for alias in variable_map.values() if alias not in available]
    if missing:
        raise KeyError(f"Missing GRIB variable(s) {missing} in {path}; available={sorted(available)}")
    return {output: normalize_time(available[alias]) for output, alias in variable_map.items()}


def aggregate_daily(array, operation):
    if operation == "sum":
        return array.resample(time="1D").sum(skipna=True, min_count=1)
    return array.resample(time="1D").mean(skipna=True)


def source_interval(source, chunk):
    """Return the exact requested interval represented by a monthly target."""
    month = dt.datetime.strptime(source.stem, "%Y-%m").date()
    month_end = dt.date(month.year, month.month, calendar.monthrange(month.year, month.month)[1]) + dt.timedelta(days=1)
    start = max(month, dt.date.fromisoformat(chunk["start"]))
    end = min(month_end, dt.date.fromisoformat(chunk["end_exclusive"]))
    if start >= end:
        raise ValueError(f"{source.name} does not overlap chunk {chunk['name']}")
    return start, end


def clip_hourly(array, start, end, shift_hours=0):
    """Shift interval-ending accumulations, then clip to exact calendar hours."""
    import numpy as np

    if shift_hours:
        array = array.assign_coords(time=array["time"].values + np.timedelta64(shift_hours, "h"))
    lower = np.datetime64(start.isoformat())
    upper = np.datetime64(end.isoformat())
    keep = (array["time"].values >= lower) & (array["time"].values < upper)
    clipped = array.isel(time=keep)
    expected = (end - start).days * 24
    if clipped.sizes.get("time", 0) != expected:
        raise ValueError(
            f"Expected {expected} hourly values for {array.name} in [{start}, {end}), "
            f"found {clipped.sizes.get('time', 0)}"
        )
    return clipped


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--mode", choices=("corrected", "legacy"), default="corrected")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()
    config_path = pathlib.Path(args.config).resolve()
    project = config_path.parent.parent
    config = json.loads(config_path.read_text())
    era5 = config["era5"]
    source_root = project / config["paths"]["raw"] / "era5_hourly" / args.mode
    output_root = project / config["paths"]["interim"] / "era5_daily" / args.mode
    if not source_root.exists():
        raise SystemExit(f"Missing {source_root}; render/download ERA5 first")
    try:
        import xarray as xr
    except ImportError as error:
        raise SystemExit("Install requirements.txt before preprocessing ERA5") from error
    mean_names = set(era5["daily_processing"]["daily_mean"])
    sum_names = set(era5["daily_processing"]["daily_sum"])
    variable_map = era5["cfgrib_variable_map"]
    accumulation_shifts = era5["daily_processing"].get("accumulation_timestamp_shift_hours", {})
    count = 0
    for chunk in request_chunks(config, args.mode):
        source_dir = source_root / chunk["name"]
        files = sorted(source_dir.glob("*.grib"))
        if not files:
            raise RuntimeError(f"No GRIB files found for {chunk['name']} in {source_dir}")
        for source in files:
            interval_start, interval_end = source_interval(source, chunk)
            target = output_root / chunk["name"] / f"{source.stem}_daily.nc"
            if target.exists() and not args.overwrite:
                print(f"SKIP existing {target}")
                continue
            arrays = open_grib_variables(source, variable_map)
            daily = {}
            for name, array in arrays.items():
                array = clip_hourly(
                    array, interval_start, interval_end,
                    shift_hours=int(accumulation_shifts.get(name, 0)),
                )
                operation = "sum" if name in sum_names else "mean"
                if name not in mean_names | sum_names:
                    raise RuntimeError(f"No daily operation configured for {name}")
                result = aggregate_daily(array, operation)
                if name == "2T":
                    result = result - 273.15
                    result.attrs.update(units="degree_Celsius", long_name="2 metre temperature daily mean")
                elif name == "SP":
                    result = result / 100
                    result.attrs.update(units="hPa", long_name="surface pressure daily mean")
                elif name == "TP":
                    result = result * 1000
                    result.attrs.update(units="mm", long_name="total precipitation daily sum")
                else:
                    result.attrs["daily_operation"] = operation
                daily[name] = result.astype("float32")
            dataset = xr.Dataset(daily)
            dataset.attrs.update(
                source_dataset=era5["dataset"],
                source_file=source.name,
                acquisition_mode=args.mode,
                daily_time_zone="UTC",
                interval_start=interval_start.isoformat(),
                interval_end_exclusive=interval_end.isoformat(),
                accumulated_variable_time_policy="interval-ending timestamps shifted to interval start",
                provenance="Generated by scripts/prepare_era5_daily.py",
            )
            target.parent.mkdir(parents=True, exist_ok=True)
            temporary = target.with_suffix(target.suffix + ".part")
            encoding = {name: {"zlib": True, "complevel": 4} for name in dataset.data_vars}
            dataset.to_netcdf(temporary, engine="h5netcdf", encoding=encoding)
            temporary.replace(target)
            count += 1
            print(f"Wrote {target}")
    print(f"Prepared {count} ERA5 daily NetCDF file(s).")


if __name__ == "__main__":
    main()
