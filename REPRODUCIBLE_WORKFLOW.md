# Reproducible Malaysia methane-map workflow

For the independent daily reconstruction and its aggregation to exact seasonal means, see
[DAILY_WORKFLOW.md](DAILY_WORKFLOW.md) and `make daily-pipeline`. That route retains fractional
land cover, evaluates geographic and temporal holdouts, and includes completely unobserved days.

Start with [`SOURCE_PROVENANCE.md`](SOURCE_PROVENANCE.md). It documents how Zarifah's processed files were traced to their source products, including the exact 324-granule TROPOMI manifest. The workflow below is download-disabled by default.

## Recommended design

Keep two modes:

- **legacy comparison:** reproduce Zarifah's rectangular filters, calendar chunks and processing choices as closely as the surviving evidence permits;
- **corrected analysis:** use the same source products, subset ERA5 to the exact seasonal dates, weight all days equally, and mask every layer to a frozen Malaysia administrative boundary.

The configured analysis grid is EPSG:4326, 0.05°, 400 columns × 134 rows, spanning 99.5–119.5°E and 0.8–7.5°N. The wider TROPOMI procurement/filter rectangle recovered from the XLSX values is 99–120°E and 0–8°N.

## 0. Freeze the supplied evidence

The current hashes have already been generated:

```bash
python3 scripts/build_local_provenance.py --hash
```

This inventories the exact MODIS, annual LULC and inferred ERA5 sources and writes SHA-256 hashes for every supplied file under `outputs/provenance/`.

## 1. Metadata and size gate — no array download

```bash
python3 scripts/plan_downloads.py \
  --config config/study.json \
  --output-dir outputs/metadata
```

This makes NASA CMR catalogue queries and HTTP HEAD requests only. It does not download satellite or reanalysis arrays. Review `download_plan.csv` before enabling any transfer.

Current evidence supports these choices:

| Product | Full/local size evidence | Preferred method |
|---|---:|---|
| Exact 324 TROPOMI source orbits | ~20.70 GiB reported by CMR | stream selected arrays; save filtered rows and source IDs |
| ERA5 reconstructed hourly requests | ~2.08 GiB uncompressed-value estimate before GRIB compression | monthly CDS requests; correct the NEM area first |
| MODIS, minimal three tiles | 11.26 MiB | normal Earthdata download |
| MODIS, exact supplied eight tiles | 29.69 MiB | only for the legacy broad mosaic |
| Annual 10 m LULC, eight tiles | 654,757,564 bytes / 0.610 GiB | remote COG range reads or one local download |

## 2. Credentials

For TROPOMI and MODIS, create a free NASA Earthdata Login and authorize GES DISC/LP DAAC access. For ERA5, create a CDS account, accept the ERA5 licence, and configure the API token described by the CDS. Install the optional acquisition dependencies only when ready:

```bash
python3 -m venv .venv
source .venv/bin/activate
make setup-download
make acquisition-preflight DATASET=all
```

The public annual-LULC S3 bucket needs no account.

## 3. TROPOMI procurement

### Preferred: stream only four arrays

First recreate the exact source manifest from the local XLSX timestamps and the frozen CMR inventory:

```bash
python3 scripts/reconstruct_tropomi_manifest.py
```

After reviewing the manifest and accepting network transfer:

```bash
make download-tropomi
```

The script searches GES DISC collection `C2087216530-GES_DISC`, opens remote files through Earthdata, retains longitude, latitude, recommended bias-corrected XCH4 and QA only, applies the recovered 99–120°E, 0–8°N rectangle and `qa_value > 0.5`, and records the source granule ID. Nothing transfers without `--execute`.

If exact numerical replication is essential, compare the newly generated filtered rows with the supplied XLSX files. The workbooks do not retain the original XCH4 variable name, so that comparison is the practical confirmation step.

### Full-file alternative

Downloading the 324 exact source orbits would use approximately 20.70 GiB. The HTTPS/S3 links are already listed in `outputs/provenance/tropomi_source_granules.csv`; do not search a mutable catalogue again for a strict replication. Full local NetCDFs can be filtered with:

```bash
python3 scripts/download_tropomi_granules.py
python3 scripts/download_tropomi_granules.py --execute --accept-large-download
Rscript r/01_extract_tropomi.R config/study.json data/raw/tropomi
```

## 4. ERA5 procurement

The request renderer contains the recovered dataset, eight variables, all 24 UTC hours, 0.25° grid and source areas. Corrected mode uses the exact four seasonal intervals and the reviewed regional area. Render every request without submitting a job:

```bash
python3 scripts/download_era5.py --config config/study.json --mode corrected > outputs/metadata/era5_request_plan.jsonl
```

For a legacy reconstruction, add `--mode legacy`. Review that output especially carefully: recovered `NEM_part1` reaches 180°E, whereas corrected mode uses `[10, 95, -1, 120]`.

Only when the request and CDS estimate are accepted:

```bash
make download-era5
```

Monthly GRIB files will be written under `data/raw/era5_hourly/<MODE>/<CHUNK>/`. Derive UTC daily means for `10U`, `10V`, `2T`, `SP`, `TCC`, `SWVL1` and `BLH`, and UTC daily sums for `TP`; then apply the unit conversions in `config/study.json`. Keep the original hourly GRIB, daily-processing command/script, CDS request JSON and CDS job receipts together.

The repository implements that conversion:

```bash
python3 scripts/prepare_era5_daily.py --config config/study.json --mode corrected
```

It writes date-bearing, compressed NetCDF files under `data/interim/era5_daily/<MODE>/<CHUNK>/`.

For accumulated precipitation, ERA5 timestamps describe the end of each one-hour accumulation. The implementation shifts those timestamps back one hour, clips all variables to the exact requested interval and asserts the intended number of source hours before calculating daily values.

For the corrected analysis, select daily layers using the four start-inclusive/end-exclusive intervals in the config before calculating seasonal means. Do not average chunk means.

## 5. MODIS MCD12Q1.061

Use the frozen tile list to acquire 2024 `MCD12Q1`, version `061`, layer
`LC_Type1`:

```bash
make download-modis
```

This returns the three required tiles. To duplicate Zarifah's supplied broad mosaic, instead use the eight exact producer filenames in `outputs/provenance/modis_source_tiles.csv`.

## 6. Impact Observatory/Esri 2024 LULC

The eight official COG URLs are in `outputs/provenance/lulc_source_tiles.csv`. For low-storage processing, set `sentinel2_lulc.access_mode` to `remote_cog`; GDAL/terra will request only needed byte ranges. For offline use, after approving the 0.610 GiB transfer:

```bash
make download-lulc
```

Verify byte lengths and, after downloading, SHA-256 hashes. These are annual classifications derived from Sentinel-2, not raw Sentinel-2 imagery.

Finish acquisition with the same offline verification on every machine:

```bash
make acquisition-status
make acquisition-manifest
```

The gap-filling profile also acquires a fixed geoBoundaries Malaysia ADM0 snapshot. It is rasterized directly to the common 0.05° grid and used as the mask for every harmonised product.

## 7. Harmonise and validate

Once the filtered TROPOMI CSVs, date-bearing daily ERA5 files and land-cover tiles are in the paths expected by the config:

```bash
Rscript r/02_harmonize.R config/study.json
Rscript r/05_gapfill_rf.R config/study.json
Rscript r/06_plot_gapfilled.R config/study.json
Rscript r/03_validate_outputs.R config/study.json
```

Keep with every result:

- `config/study.json` and all `outputs/provenance/` manifests;
- NASA CMR inventory, exact source-granule IDs and file hashes;
- CDS request JSON, job IDs and daily-processing code;
- `sessionInfo()`, `python -m pip freeze` and validation output;
- a label identifying the run as `legacy` or `corrected`.

The corrected model uses spatially blocked cross-validation rather than a random row split, training-fold-only predictor imputation, a mean-only baseline, leave-one-season-out diagnostics and quantile-forest uncertainty. It preserves observed TROPOMI cells and reconstructs only missing cells. Full details and output-band meanings are in [`GAP_FILLING.md`](GAP_FILLING.md).

## Known limit on exact replication

The original TROPOMI variable name and CDS request receipt were destroyed during the student processing. The authoritative products and selections can nevertheless be reconstructed very strongly, and the corrected repository now preserves ERA5 timestamps, exact request intervals and model provenance. Zarifah's original extraction/CDS scripts or receipts would still provide the final confirmation described in `SOURCE_PROVENANCE.md`.
