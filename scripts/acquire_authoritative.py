#!/usr/bin/env python3
"""Show or run one authoritative acquisition route. Planning is always the default."""

import argparse
import pathlib
import shlex
import subprocess
import sys


PROFILES = {
    "observed": ("tropomi",),
    "gapfill": ("tropomi", "era5", "modis", "lulc", "boundary"),
    "full-archive": ("tropomi-full", "era5", "modis", "lulc", "boundary"),
}


def command(dataset, config):
    python = sys.executable
    commands = {
        "tropomi": [python, "scripts/stream_tropomi_to_csv.py", "--config", config],
        "tropomi-full": [python, "scripts/download_tropomi_granules.py", "--config", config],
        "era5": [python, "scripts/download_era5.py", "--config", config, "--mode", "corrected"],
        "modis": [python, "scripts/download_modis.py", "--config", config, "--scope", "minimal"],
        "lulc": [python, "scripts/download_lulc.py", "--config", config],
        "boundary": [python, "scripts/download_boundary.py", "--config", config],
    }
    return commands[dataset]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--profile", choices=tuple(PROFILES), default="observed")
    parser.add_argument(
        "--execute-dataset", choices=("tropomi", "tropomi-full", "era5", "modis", "lulc", "boundary"),
        help="execute exactly one named transfer; omit this option for a no-transfer plan",
    )
    parser.add_argument("--accept-large-download", action="store_true")
    parser.add_argument(
        "--overwrite", action="store_true",
        help="replace completed files for the selected dataset",
    )
    args = parser.parse_args()

    project = pathlib.Path(__file__).resolve().parent.parent
    datasets = (args.execute_dataset,) if args.execute_dataset else PROFILES[args.profile]
    print(f"Acquisition profile: {args.profile}")
    if not args.execute_dataset:
        print("PLAN ONLY: the commands below do not transfer research arrays.")
    for dataset in datasets:
        cmd = command(dataset, args.config)
        if args.execute_dataset:
            cmd.append("--execute")
            if args.overwrite and dataset != "tropomi-full":
                cmd.append("--overwrite")
            if dataset == "tropomi-full" and args.accept_large_download:
                cmd.append("--accept-large-download")
        print(f"\n[{dataset}] {shlex.join(cmd)}", flush=True)
        subprocess.run(cmd, cwd=project, check=True)


if __name__ == "__main__":
    main()
