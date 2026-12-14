# Authoritative data acquisition

This procedure acquires the inputs behind the four seasonal TROPOMI methane maps. All commands are **plan-only by default**. Nothing transfers until a command is given an explicit execution option.

## The reproducible acquisition sequence

From a fresh clone, use this order:

```bash
python3 -m venv .venv
source .venv/bin/activate
make setup-download

# 1. Read the frozen, offline plan
make acquisition-gapfill-plan

# 2. Check packages, manifests, credentials and free disk space
make acquisition-preflight DATASET=all

# 3. See what is already present
make acquisition-status

# 4. Transfer one explicitly selected dataset at a time
make download-tropomi
make download-era5
make download-modis
make download-lulc

# 5. Validate completeness and record deterministic checksums
make acquisition-status
make acquisition-manifest
```

The four download targets are deliberately separate; there is no `download-all`
target. Repeating a target skips valid completed files. ERA5 and annual-LULC
downloads are written to `.part` files and renamed only after validation.
`--overwrite` is available on the underlying programs when replacement is
intentional.

`make` targets such as `acquisition-status` are named recipes in the
`Makefile`; they do not require a file with the same name.

`requirements-download-lock.txt` records the exact Python 3.13 acquisition
environment tested in December 2026. Use `make setup-download-locked` for that
snapshot, or `make setup-download` for compatible current versions.

## What is required

| Map stage | Input | Authoritative provider | Frozen selection |
|---|---|---|---|
| Observed seasonal XCH4 maps | Sentinel-5P/TROPOMI L2 CH4 | [NASA GES DISC](https://cmr.earthdata.nasa.gov/search/concepts/C2087216530-GES_DISC.html) | Exact 324-granule manifest, product `S5P_L2__CH4____HiR` v2 |
| Optional meteorological gap-filling predictors | ERA5 single levels | [Copernicus Climate Data Store](https://cds.climate.copernicus.eu/datasets/reanalysis-era5-single-levels) | Eight variables, 24 UTC hours, 0.25-degree grid |
| Optional land-cover predictors | MCD12Q1.061 `LC_Type1` | [NASA LP DAAC](https://lpdaac.usgs.gov/products/mcd12q1v061/) | 2024, three tiles needed for the analysis grid |
| Optional land-cover predictors | Impact Observatory/Esri Annual LULC | [AWS Open Data Registry](https://registry.opendata.aws/io-lulc/) | 2024, eight public COGs |

TIDBRepo contains processed research tables and is not an upstream acquisition source for these maps.

## 1. Inspect the offline acquisition plan

For the observed maps, only TROPOMI is required:

```bash
python3 scripts/acquire_authoritative.py --profile observed
```

For a future gap-filling workflow, inspect all predictor acquisitions:

```bash
python3 scripts/acquire_authoritative.py --profile gapfill
```

These commands read local configuration and manifests only. To refresh catalogue sizes and availability using metadata requests, run:

```bash
make plan
```

Review `outputs/metadata/download_plan.csv` before authorizing any transfer.

## 2. Configure provider accounts

### NASA Earthdata

Create an [Earthdata Login](https://urs.earthdata.nasa.gov/). Before accessing TROPOMI file bytes, explicitly [authorize the NASA GESDISC DATA ARCHIVE application](https://urs.earthdata.nasa.gov/approve_app?client_id=e2WVk8Pw6weeLUKZYOxvTQ). Catalogue search may work without this approval, but protected downloads return HTTP 403. The `earthaccess` package prompts for authentication and can store a token in the normal Earthdata credentials location. Do not commit credentials.

### Copernicus CDS

Create a CDS account, accept the ERA5 single-level licence and configure the token described in the [CDS API instructions](https://cds.climate.copernicus.eu/en/how-to-api). Do not commit the token file.

The annual 10 m land-cover COGs are public and need no account.

Install acquisition dependencies only when ready:

```bash
python3 -m venv .venv
source .venv/bin/activate
make setup-download
```

## 3. Acquire TROPOMI — recommended low-storage route

The exact source list is frozen in `outputs/provenance/tropomi_source_granules.csv`. It contains source granule IDs, processor versions, acquisition times, sizes and NASA links.

Plan:

```bash
python3 scripts/stream_tropomi_to_csv.py --config config/study.json
```

Before the complete run, test the full access and parsing path with one exact granule:

```bash
python3 scripts/stream_tropomi_to_csv.py --execute --max-granules 1
```

This writes only under `data/interim/tropomi_smoke_test/`; it does not replace the four production CSVs.

Execute later, after reviewing the plan:

```bash
python3 scripts/acquire_authoritative.py --execute-dataset tropomi
```

The program queries the authoritative NASA collection but accepts only the 324 manifest identifiers. It opens the remote products and retains:

- `longitude` and `latitude`;
- `methane_mixing_ratio_bias_corrected`;
- `qa_value > 0.5`;
- observations inside 99–120 degrees east and 0–8 degrees north;
- acquisition date and source-granule identifier.

Filtered seasonal CSVs are written to `data/interim/tropomi_csv/`. Complete orbit files are not retained.

### Full-orbit alternative

Use this only when an offline raw archive is required. The 324 files total approximately 20.70 GiB.

```bash
# Plan only
python3 scripts/download_tropomi_granules.py

# Later execution requires both safeguards
python3 scripts/acquire_authoritative.py \
  --execute-dataset tropomi-full \
  --accept-large-download
```

The full files are written under `data/raw/tropomi/`, which is ignored by Git.

## 4. Acquire optional ERA5 predictors

The default `corrected` mode requests the exact four seasonal date intervals and uses the reviewed regional area `[10, 95, -1, 120]` in CDS north-west-south-east order.

This corrected request represents approximately 1.17 GiB of uncompressed
float32 values before GRIB compression. The completed December 2026 retrieval
contains 16 GRIB files totalling approximately 606 MiB; future CDS encodings
may differ slightly.

```bash
# Render 16 monthly requests without submission
python3 scripts/download_era5.py --mode corrected \
  > outputs/metadata/era5_request_plan.jsonl

# Later, submit the reviewed jobs
python3 scripts/acquire_authoritative.py --execute-dataset era5

# Convert hourly GRIB fields to date-bearing daily NetCDF
python3 scripts/prepare_era5_daily.py --mode corrected
```

The eight requested variables are 10 m wind components, 2 m temperature, surface pressure, total precipitation, total cloud cover, top-layer soil moisture and boundary-layer height.

The downloader validates the GRIB signature, skips valid existing files and
uses `*.grib.part` during transfer. An interrupted run can therefore be invoked
again without re-downloading completed months.

The raw acquisition is verified. Precipitation is encoded with forecast-step
times that cross monthly boundaries, so daily preprocessing remains a separate
review item; this does not require downloading ERA5 again.

For strict reconstruction of the student's recovered calendar chunks—including the anomalous first NEM request extending to 180 degrees east—use `--mode legacy` with both ERA5 programs. Do not mix corrected and legacy directories in one analysis.

## 5. Acquire optional land-cover predictors

Only three MCD12Q1 tiles intersect the configured master grid:

```bash
# Plan
python3 scripts/download_modis.py --scope minimal

# Later execution
python3 scripts/acquire_authoritative.py --execute-dataset modis
```

For the annual 10 m product:

```bash
# Plan
python3 scripts/download_lulc.py

# Later execution of the approximately 0.610 GiB transfer
python3 scripts/acquire_authoritative.py --execute-dataset lulc
```

Alternatively set `sentinel2_lulc.access_mode` to `remote_cog` in `config/study.json`; the harmonisation code can then use HTTP range reads without retaining all eight files.

## 6. Process and verify

For observed TROPOMI maps:

```bash
make harmonize-tropomi
make plot
make validate
```

For all acquired predictors:

```bash
make prepare-era5
make harmonize
make plot
make validate
```

The resulting map remains an observed-cell seasonal composite. The supplied student code did not contain the later model or interpolation required to fill missing XCH4 cells. ERA5 and land-cover acquisition is included so that a documented gap-filling method can be added without changing the source-data provenance.

## Reproducibility records to retain

- `config/study.json` and the exact source manifests under `outputs/provenance/`;
- the generated ERA5 request JSONL and CDS job receipts;
- provider product versions and source-granule identifiers;
- checksums of any complete files retained locally;
- Python/R environment versions and the final validation report.

After all four recommended acquisitions are present, run:

```bash
make acquisition-manifest
```

This writes `outputs/provenance/acquired_files_sha256.csv`, containing relative
paths, byte counts, source identifiers and SHA-256 checksums. It is small enough
for Git and allows collaborators to verify their local data without publishing
the data themselves.

Raw and interim data remain excluded by `.gitignore`; only code, configuration and compact provenance records belong in Git.
