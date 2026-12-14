# Reproducible seasonal methane mapping over Malaysia

This repository reconstructs the acquisition and processing workflow behind Zarifah's 2023–2024 Malaysia methane maps. It retrieves Sentinel-5P/TROPOMI XCH4, ERA5 meteorology, MODIS MCD12Q1 land cover and the Impact Observatory/Esri annual 10 m land-cover product; harmonises them to a 0.05° grid; validates the outputs; and produces a four-panel seasonal methane map.

Large transfers are deliberately disabled by default. Every acquisition program prints a plan unless `--execute` is supplied.

## What was recovered

- All **324 exact NASA TROPOMI source granules** represented in the four supplied workbooks.
- The TROPOMI procurement rectangle, seasonal dates, processor versions and QA values.
- The eight ERA5 variables, hourly source frequency, 0.25° grid, six request chunks, daily operations and unit conversions.
- Exact 2024 MODIS and annual-LULC product/tile identifiers.
- SHA-256 hashes for all 27 files originally supplied by Zarifah.

Read [SOURCE_PROVENANCE.md](SOURCE_PROVENANCE.md) for the evidence and [REPRODUCIBLE_WORKFLOW.md](REPRODUCIBLE_WORKFLOW.md) for the methodological discussion.

For the exact no-download-first procurement commands, read [DATA_ACQUISITION.md](DATA_ACQUISITION.md).

## Workflow

```mermaid
flowchart LR
    A["NASA TROPOMI L2 CH4<br/>exact 324-granule manifest"] --> E["Filter XCH4 + QA<br/>99–120 E, 0–8 N"]
    B["CDS ERA5 hourly<br/>8 variables"] --> F["UTC daily statistics<br/>and unit conversion"]
    C["MODIS MCD12Q1.061<br/>LC_Type1"] --> G["Fractional land cover"]
    D["Impact Observatory<br/>2024 annual LULC COGs"] --> G
    E --> H["0.05-degree EPSG:4326 grid"]
    F --> H
    G --> H
    H --> I["Validation + seasonal XCH4 map"]
```

## Storage decision before downloading

The metadata plan current on 12 December 2026 gives:

| Input | Full-transfer indication | Recommended route |
|---|---:|---|
| Exact 324 TROPOMI orbit files | approximately 20.70 GiB | stream four arrays and retain filtered rows only |
| ERA5 corrected exact-season requests | approximately 1.17 GiB uncompressed; observed transfer 606 MiB | 16 resumable monthly GRIB requests, then daily aggregation |
| ERA5 reconstructed legacy requests | approximately 2.08 GiB uncompressed-value estimate | comparison only; includes anomalous broad NEM extent |
| MODIS three-tile analysis footprint | 11.26 MiB | download locally |
| MODIS eight-tile legacy footprint | 29.69 MiB | only for the original broad mosaic |
| Annual 10 m LULC, eight COGs | 654,757,564 bytes / 0.610 GiB | remote range reads or one local download |

`outputs/metadata/download_plan.csv` records the plan. Refreshing it queries catalogues and HTTP headers only:

```bash
make plan
```

## Requirements

- Python 3.10 or newer is recommended.
- R 4.3 or newer with `terra`, `jsonlite`, `ggplot2` and `scales`.
- NASA Earthdata Login for TROPOMI and MODIS.
- Copernicus Climate Data Store account and accepted ERA5 licence.
- Approximately 4 GiB working space for the recommended route, plus temporary raster space.

Create an environment:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
make setup
make check
```

For acquisition only, `make setup-download` avoids installing the R processing
packages.

An alternative Conda environment is provided in [`environment.yml`](environment.yml).

## Route A — reproduce the supplied TROPOMI plot immediately

If Zarifah's four XLSX files are still present under `data/S5P*`, this route uses them without network access:

```bash
make reproduce-supplied
```

It converts the workbooks, grids XCH4 and writes:

- `outputs/figures/tropomi_xch4_seasonal_map.png`;
- `outputs/figures/tropomi_xch4_seasonal_map.pdf`;
- `outputs/tropomi_seasonal_summary.csv`.

## Route B — acquire everything from the authoritative sources

The consolidated entry point is plan-only unless one dataset is explicitly selected for execution:

```bash
python3 scripts/acquire_authoritative.py --profile observed
python3 scripts/acquire_authoritative.py --profile gapfill
```

The clean acquisition sequence is:

```bash
make setup-download
make acquisition-gapfill-plan
make acquisition-preflight DATASET=all
make acquisition-status
# Run only the individually approved make download-... targets
make acquisition-manifest
```

`acquisition-status` is offline. `acquisition-manifest` additionally validates
all expected local inputs and writes their SHA-256 checksums to a compact Git-safe
CSV. See [DATA_ACQUISITION.md](DATA_ACQUISITION.md) for the complete procedure.

### 1. NASA credentials

Create an [Earthdata Login](https://urs.earthdata.nasa.gov/), [authorize the NASA GESDISC DATA ARCHIVE application](https://urs.earthdata.nasa.gov/approve_app?client_id=e2WVk8Pw6weeLUKZYOxvTQ), authorize LP DAAC when prompted, and test authentication through `earthaccess`.

### 2. Stream the exact TROPOMI observations

Plan-only behavior:

```bash
python3 scripts/stream_tropomi_to_csv.py --config config/study.json
```

The command above exits without network transfer. After reviewing the 324-granule manifest and storage plan:

```bash
make download-tropomi
```

This searches NASA GES DISC collection `C2087216530-GES_DISC`, restricts the result to `outputs/provenance/tropomi_source_granules.csv`, opens the remote NetCDF files, and retains only:

- longitude and latitude;
- `methane_mixing_ratio_bias_corrected`;
- `qa_value > 0.5`;
- observations inside 99–120°E and 0–8°N;
- acquisition date and source-granule identifier.

Complete orbit files are not retained. If strict offline archiving is required, use the HTTPS/S3 URLs in the manifest and expect about 20.70 GiB.

### 3. Render and acquire ERA5

Create a CDS account, accept the ERA5 single-level licence and configure `~/.cdsapirc` following the [CDS API instructions](https://cds.climate.copernicus.eu/how-to-api).

Render all 16 monthly requests without submitting them:

```bash
make era5-plan
```

Review `outputs/metadata/era5_request_plan.jsonl`. The default plan uses corrected mode: exact seasonal dates and `[10, 95, -1, 120]`. Use `make era5-legacy-plan` only to inspect the recovered six legacy chunks, including Zarifah's anomalous `NEM_part1` extent to 180°E.

Submit the requests only after review:

```bash
make download-era5
make prepare-era5
```

The acquisition command is safe to repeat: it skips valid completed GRIBs and
uses `.part` files for new transfers.

`prepare_era5_daily.py` uses UTC days, calculates daily means for wind, temperature, pressure, cloud cover, soil moisture and boundary-layer height, and daily sums for precipitation. It converts temperature to °C, pressure to hPa and precipitation to mm while retaining date coordinates.

Acquisition is complete and verified. ERA5 precipitation uses forecast-step
timestamps that extend across monthly request boundaries; the daily-preparation
boundary clipping is still under review. Do not treat `make prepare-era5` or
`make pipeline` as publication-ready until that check is closed. The raw GRIB
downloads and their checksums are unaffected.

### 4. Download MODIS land cover

The efficient analysis needs only `h27v08`, `h28v08` and `h29v08`:

```bash
python3 scripts/download_modis.py --scope minimal
make download-modis
```

To duplicate Zarifah's broad eight-tile mosaic instead:

```bash
python3 scripts/download_modis.py --scope legacy --execute
```

The layer used is `MCD12Q1.061/LC_Type1`, year 2024.

### 5. Access the annual 10 m land cover

Plan only:

```bash
python3 scripts/download_lulc.py
```

Choose one method:

1. For stable offline processing, download 0.610 GiB with `make download-lulc`.
2. For low persistent storage, change `sentinel2_lulc.access_mode` in `config/study.json` to `remote_cog`. `terra` will use HTTP range requests against the public COGs.

These are ready-made annual classifications derived from Sentinel-2, not raw Sentinel-2 scenes.

### 6. Harmonise, plot and validate

```bash
make harmonize
make plot
make validate
```

Or, after all acquisitions are complete:

```bash
make pipeline
```

The corrected ERA5 path selects daily layers using the same start-inclusive, end-exclusive intervals as TROPOMI, removes duplicated overlap dates and then averages all days. It does not reproduce the student's unequal weighting of calendar chunks.

## TIDBRepo comparison source

TIDBRepo contains a public `TROPOMI_2024_Whole_Malaysia` table. It shares 20,885 coordinate/timestamp/QA combinations with Zarifah's spreadsheets, but none of the matched XCH4 values is identical. It is therefore a useful curated comparison source, not the authoritative source for this plot. Retrieve its approximately 2 MB CSV only if needed:

```bash
python3 scripts/download_tidbrepo.py
make download-tidbrepo
```

The NASA granule manifest remains the primary procurement record.

## Output layout

```text
config/study.json                         frozen study and product settings
data/raw/                                 downloaded source products; ignored by Git
data/interim/tropomi_csv/                 filtered point observations
data/interim/era5_daily/<MODE>/           date-bearing daily meteorology
data/processed/                           harmonised GeoTIFFs
outputs/figures/                          PNG/PDF seasonal map
outputs/metadata/download_plan.csv        storage gate
outputs/provenance/                       exact source and checksum manifests
outputs/provenance/acquired_files_sha256.csv  local acquisition verification
outputs/validation_report.csv             geometry and finite-cell checks
```

## Scientific decisions and limitations

- The four seasons reproduce the dates encoded in Zarifah's folders, not an independently derived Malaysian monsoon climatology.
- The analysis grid is a rectangle. Add an administrative-boundary mask if statistics must exclude sea and neighbouring countries.
- XCH4 cells are arithmetic means of observation centres. A publication-grade sensitivity analysis should test area/footprint weighting.
- The supplied workbooks discarded the original variable name. Comparison with TIDBRepo strongly supports the bias-corrected field used here, but Zarifah's original extraction script would provide final confirmation.
- The original CDS receipt is absent. ERA5 procurement is a high-confidence reconstruction documented in `SOURCE_PROVENANCE.md`.

## Publishing on GitHub

The `.gitignore` excludes all raw, supplied, interim and processed data while retaining small provenance manifests. Before publishing:

1. Run `make check`.
2. Confirm `git status` does not list anything under `data/` except the README and `.gitkeep` files.
3. Create the GitHub repository, optionally add its URL to `CITATION.cff`, and push:

```bash
git add .
git status
git commit -m "Initial reproducible Malaysia methane workflow"
git branch -M main
git remote add origin https://github.com/OWNER/REPOSITORY.git
git push -u origin main
```

## Data sources and licences

- [NASA GES DISC Sentinel-5P TROPOMI CH4 collection](https://cmr.earthdata.nasa.gov/search/concepts/C2087216530-GES_DISC.html)
- [TROPOMI methane product documentation](https://www.tropomi.eu/data-products/methane)
- [ERA5 single-level data and CDS API](https://cds.climate.copernicus.eu/datasets/reanalysis-era5-single-levels)
- [MODIS MCD12Q1.061](https://lpdaac.usgs.gov/products/mcd12q1v061/)
- [Impact Observatory annual LULC Open Data Registry entry](https://registry.opendata.aws/io-lulc/)

The MIT licence covers repository code and documentation only. Upstream data retain their original terms, citations and licences.
