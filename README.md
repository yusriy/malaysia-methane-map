# Reproducible daily and seasonal methane mapping over Malaysia

This repository builds Malaysia methane concentration maps from authoritative source data. It acquires Sentinel-5P/TROPOMI methane, ERA5 meteorology, MODIS land cover, annual 10 m land cover derived from Sentinel-2, and a fixed Malaysia boundary. It harmonises these inputs, evaluates a Random Forest model, fills daily gaps, and calculates seasonal maps.

**The main workflow is `make daily-pipeline`.** It produces **360 daily maps and four seasonal means**, using fractional land cover and exact seasonal dates. Student scripts, spreadsheets and result maps are not required. The earlier seasonal-first method remains available for comparison.

A verified local run preserved every observed cell, reproduced its model exactly on a clean refit, and retained identical checksums for all 364 rasters on an unchanged-input rerun. Predictive skill was modest and transfer to an unseen southwest-monsoon season was weak. Reproducibility and prediction quality are both documented in the [verified run report](reviews/daily_workflow_verified_run.md).

**Published maps and analyses:** browse the [results gallery](results/README.md)
and [interpretation report](results/REPORT.md) for the full-period methane map,
daily uncertainty, hotspot agreement/sensitivity and weather/land-cover associations.
The hotspot extension uses hourly-derived scalar wind speed for its factor checks.

![Full-period methane reconstruction](results/study_period/malaysia_study_period_mean.png)

![Hotspot agreement](results/hotspots/hotspot_agreement.png)

At the primary 10 km neighbourhood, Gi* and Local Moran's I jointly identify
1,323 cells (12.31% of mapped land area), with 99.03% hotspot-set overlap.
Results are sensitive to neighbourhood scale, geographic reference and correction
for multiple tests. These are concentration clusters on a predominantly reconstructed
surface; factor associations are exploratory rather than causal attribution.

## Contents

- [Study definition and workflow](#study-definition-and-workflow)
- [Data sources and storage](#data-sources-and-storage)
- [Install and check the repository](#install-and-check-the-repository)
- [Acquire the source data](#acquire-the-source-data)
- [Run the daily analysis](#run-the-daily-analysis)
- [How the analysis works](#how-the-analysis-works)
- [Outputs and interpretation](#outputs-and-interpretation)
- [Validation and reproducibility](#validation-and-reproducibility)
- [Compare with other results](#compare-with-other-results)
- [Hotspots and factor associations](#hotspots-and-factor-associations)
- [Troubleshooting](#troubleshooting)
- [Repository organisation](#repository-organisation)
- [Scientific limitations](#scientific-limitations)
- [References and licences](#references-and-licences)

Detailed references: [acquisition instructions](DATA_ACQUISITION.md), [daily methodology](DAILY_WORKFLOW.md), [source reconstruction](SOURCE_PROVENANCE.md), [earlier seasonal workflow](REPRODUCIBLE_WORKFLOW.md), and [seasonal-first RF methodology](GAP_FILLING.md).

## Study definition and workflow

All settings are recorded in [`config/study.json`](config/study.json).

| Setting | Definition |
|---|---|
| Region | Malaysia, including Peninsular Malaysia, Sabah and Sarawak |
| Grid | EPSG:4326; 0.05°; 400 columns × 134 rows |
| Grid extent | 99.5–119.5°E, 0.8–7.5°N |
| Country mask | Frozen geoBoundaries gbOpen Malaysia ADM0 snapshot |
| Methane variable | `methane_mixing_ratio_bias_corrected`, ppb |
| Quality filter | `qa_value > 0.5` |
| Time convention | UTC; start-inclusive, end-exclusive intervals |
| Land cover | Annual 2024 fractional cover, held fixed across days |

| Season | First included day | Last included day | Days |
|---|---|---|---:|
| Northeast monsoon — NEM | 2023-11-11 | 2024-03-28 | 139 |
| Inter-monsoon 1 — TRANS1 | 2024-03-29 | 2024-05-16 | 49 |
| Southwest monsoon — SWM | 2024-05-17 | 2024-09-23 | 130 |
| Inter-monsoon 2 — TRANS2 | 2024-09-24 | 2024-11-04 | 42 |

These are explicit study windows, not calendar-month groups. The configuration stores the following day as each `end_exclusive` value.

```mermaid
flowchart LR
    A["NASA TROPOMI<br/>324 frozen source granules"] --> B["QA filter and daily<br/>observed cell means"]
    C["CDS hourly ERA5"] --> D["UTC daily weather<br/>correct precipitation timing"]
    E["MODIS and annual<br/>10 m land cover"] --> F["Fractional land cover"]
    G["Frozen Malaysia boundary"] --> H["Common 0.05-degree grid"]
    B --> H
    D --> H
    F --> H
    H --> I["Spatial and temporal<br/>held-out evaluation"]
    I --> J["Refit using all observations"]
    J --> K["Fill missing cells<br/>on every study day"]
    B --> K
    K --> L["360 daily maps<br/>coverage and uncertainty"]
    K --> M["Four exact-season<br/>equal-day means"]
```

## Data sources and storage

| Input | Authoritative source and frozen selection | Storage/transfer indication |
|---|---|---:|
| TROPOMI | [NASA GES DISC](https://cmr.earthdata.nasa.gov/search/concepts/C2087216530-GES_DISC.html), `S5P_L2__CH4____HiR` v2; [324-granule manifest](outputs/provenance/tropomi_source_granules.csv) | Full orbits total approximately **20.70 GiB**; default route streams selected arrays and keeps filtered CSVs |
| ERA5 | [Copernicus CDS](https://cds.climate.copernicus.eu/datasets/reanalysis-era5-single-levels), eight hourly single-level variables at 0.25° | **606 MiB** of GRIB in the verified retrieval; 16 monthly/partial-month requests |
| MODIS | [MCD12Q1.061](https://lpdaac.usgs.gov/products/mcd12q1v061/), 2024 `LC_Type1`; `h27v08`, `h28v08`, `h29v08` | **11.26 MiB** for three analysis tiles |
| Annual 10 m LULC | [Impact Observatory/Esri](https://registry.opendata.aws/io-lulc/), 2024, eight Sentinel-2-derived classification tiles | **0.610 GiB** |
| Malaysia boundary | [geoBoundaries gbOpen](https://www.geoboundaries.org/api.html), fixed snapshot and boundary ID | Small GeoJSON; URL recorded in the configuration |

Sizes are recorded procurement estimates or measurements, not guarantees of future transfer volume. Streaming avoids retaining full TROPOMI orbits; network traffic depends on remote chunking. The manifest identifies the study selection and does not claim to exhaust every available orbit.

Allow approximately **4 GiB of persistent working space**, plus **at least 20 GiB of free temporary space** for the initial 10 m fractional aggregation. The verified daily extension added about 97 MiB of aligned inputs, 75 MiB of reconstructions, 18 MiB of figures and 17 MiB of model files.

The daily pipeline requires local annual-LULC tiles so processing can run offline. Remote COG access remains an option in the earlier harmonisation route. Eight-tile MODIS and legacy ERA5 selections are documented for historical comparisons in [SOURCE_PROVENANCE.md](SOURCE_PROVENANCE.md).

**No scientific data are downloaded by the plan commands.** A `download-*` target explicitly enables transfer. Package installation downloads software; `make plan` queries network metadata only.

## Install and check the repository

Commands assume a POSIX shell on macOS, Linux or WSL and run from the repository root. Required software is Python 3.10+, R 4.3+, and `make`. R processing uses `terra`, `jsonlite`, `ggplot2`, `viridisLite`, `ranger` and, for the earlier seasonal route, `treeshap`.

```bash
git clone https://github.com/yusriy/malaysia-methane-map.git
cd malaysia-methane-map

python3 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
make setup
make check
```

Install R separately before `make setup`. If `terra` must compile from source, the system also needs its GDAL/PROJ/GEOS development dependencies. Alternatively, use the provided Conda environment:

```bash
conda env create -f environment.yml
conda activate malaysia-methane-map
make check
```

For acquisition only, use `make setup-download`. [`requirements-download-lock.txt`](requirements-download-lock.txt) records the tested Python 3.13 acquisition environment; `make setup-download-locked` installs that snapshot. The general dependency files and Conda environment use version ranges rather than a complete frozen environment. Archive each run's R `sessionInfo.txt` and environment details when exact repeatability matters.

Without activating the virtual environment, select it explicitly:

```bash
make check PYTHON=.venv/bin/python
```

## Acquire the source data

### 1. Inspect the plan before downloading

```bash
make acquisition-gapfill-plan
make acquisition-preflight DATASET=all
make acquisition-status
make era5-plan
```

These inspect local records or render requests; they do not transfer satellite or reanalysis arrays. `make era5-plan` writes `outputs/metadata/era5_request_plan.jsonl`. To refresh availability and size metadata from providers, use `make plan`.

`make` reads named recipes from the [`Makefile`](Makefile). A target such as `acquisition-status` does not need a file with that name. Run `make help` to list the principal targets.

### 2. Configure provider access

- **NASA:** create an [Earthdata Login](https://urs.earthdata.nasa.gov/). [Authorize NASA GESDISC DATA ARCHIVE](https://urs.earthdata.nasa.gov/approve_app?client_id=e2WVk8Pw6weeLUKZYOxvTQ) for TROPOMI, and authorize LP DAAC when prompted for MODIS. `earthaccess` handles login. Successful catalogue searches alone do not prove access to protected file bytes.
- **CDS:** create a Copernicus CDS account, accept the ERA5 single-level dataset licence, and configure `~/.cdsapirc` using the [CDS API instructions](https://cds.climate.copernicus.eu/en/how-to-api).
- Annual LULC and geoBoundaries are public and need no account.

Credentials belong outside Git. They are not supplied by this repository or required from the original student.

### 3. Download the reviewed selections

Each command below **performs a transfer**:

```bash
make download-tropomi
make download-era5
make download-modis
make download-lulc
make download-boundary

make acquisition-status
make acquisition-manifest
```

TROPOMI processing retains longitude, latitude, bias-corrected XCH4, QA, acquisition date and source-granule ID inside the 99–120°E, 0–8°N procurement rectangle. Four CSVs are stored in `data/interim/tropomi_csv/`; their seasonal filenames are containers for dated observations, not pre-averaged seasonal data.

ERA5 uses the corrected area `[10, 95, -1, 120]` in north-west-south-east order and the exact configured intervals. Monthly files are download chunks; they do not define the analysis seasons.

Completed valid acquisitions can be reused; ERA5 and LULC transfers use `.part` files before finalisation. `acquisition-manifest` records relative paths, source identifiers, byte sizes and SHA-256 hashes. See [DATA_ACQUISITION.md](DATA_ACQUISITION.md) for recovery instructions and the guarded full-orbit alternative.

An optional one-granule access test is available before the complete TROPOMI transfer:

```bash
python scripts/stream_tropomi_to_csv.py --execute --max-granules 1
```

Its output is isolated under `data/interim/tropomi_smoke_test/`.

## Run the daily analysis

After all five source acquisitions are present:

```bash
make daily-pipeline
make verify-daily-refit
```

The first target runs these stages sequentially, including when invoked with `make -j`:

| Order | Target | What it does |
|---:|---|---|
| 1 | `prepare-era5` | Converts hourly GRIB to dated UTC daily NetCDF files |
| 2 | `harmonize-static` | Creates/reuses the fixed mask and fractional land-cover layers |
| 3 | `prepare-daily` | Builds every expected daily grid and the observed cell-day training table |
| 4 | `gapfill-daily` | Evaluates the model, refits it, fills daily gaps and averages exact seasons |
| 5 | `validate-daily` | Checks the complete calendar, observations, model records and seasonal means |
| 6 | `compare-daily` | Compares with existing seasonal-first maps, if available |
| 7 | `plot-daily` | Creates daily maps, seasonal panels and coverage/uncertainty figures |

No scientific data are downloaded during these stages when the required local inputs are present. Static aggregation is expensive on its first run. `harmonize-static` fingerprints raw inputs and rebuilds once if it only finds older, unfingerprinted outputs.

For existing source-derived static layers and prepared daily ERA5, start with `make prepare-daily`. Daily preparation and modelling reuse matching fingerprints and completed outputs. Do not run two instances against the same output directories.

If hourly ERA5 processing code or settings change, rebuild that cache explicitly:

```bash
python scripts/prepare_era5_daily.py --config config/study.json --mode corrected --overwrite
make daily-pipeline
```

## How the analysis works

For one map covering the entire configured study period, run `make study-period-map`
after completing the daily pipeline. This averages all 360 daily reconstructions
with equal day weights and exports a GeoTIFF, PNG/PDF, observational-support map,
and a paired concentration/daily-uncertainty figure. The uncertainty panel shows
average daily P5–P95 interval width on predicted days, not an interval for the period mean.
It retains the daily model's temporal limitations; full-period accuracy has not
been independently established. See [STUDY_PERIOD.md](STUDY_PERIOD.md) for weighting,
coverage, validation scope and output paths.

1. **Daily methane:** source observations are assigned directly to the fixed grid; multiple valid pixels in a cell/day are averaged and counted. Observed methane is not interpolated before fitting.
2. **Daily weather:** seven ERA5 fields use daily means; precipitation uses a daily sum. Interval-ending precipitation timestamps are shifted back one hour for date grouping. Expected hourly counts, units and requested intervals are checked. Native daily ERA5 is interpolated bilinearly to the analysis grid once.
3. **Fractional land cover:** each product supplies seven known fractions: forest, shrub/grass, wetland, cropland, urban, barren and water. The daily workflow retains an unmapped remainder explicitly instead of redistributing it. Water is the omitted compositional reference; constant/unusable predictors are removed within each training partition.
4. **Observed training records:** each row is one observed cell-day paired with that day's weather and annual land-cover fractions. Coordinates and dates identify records but are not predictors.
5. **Evaluation:** all five geographic folds and four whole-season holdouts are assessed. Every date at one location stays in the same spatial fold. Imputation and predictor usability are fitted using training data only.
6. **Production model:** a quantile Random Forest is refitted using all observed cell-days. Prespecified daily settings are 500 trees, minimum node size 5, `mtry = floor(p/3)` with a minimum of one, and seed 42. Missing methane receives the model median; observations are preserved.
7. **Seasonal means:** completed daily maps are averaged with equal weight for every configured day, including entirely unobserved days requiring predictions.

The daily baseline does not tune parameters or select features using reported test scores. Its P5/P50/P95 outputs differ from the earlier seasonal-first workflow's mean predictions and P10/P90 intervals. Full details are in [DAILY_WORKFLOW.md](DAILY_WORKFLOW.md).

## Outputs and interpretation

| Output | Location |
|---|---|
| Daily aligned inputs and observed training table | `data/processed/daily_inputs/` |
| 360 daily methane/uncertainty GeoTIFFs | `data/processed/daily_gapfilled/YYYY-MM-DD.tif` |
| Four seasonal GeoTIFFs | `data/processed/daily_to_seasonal/<SEASON>.tif` |
| Daily PNG maps with a shared colour scale | `outputs/figures/daily/dates/YYYY-MM-DD.png` |
| Four-season methane figure | `outputs/figures/daily/daily_to_seasonal_xch4.png` and `.pdf` |
| Coverage and uncertainty figures | `outputs/figures/daily/` |
| Validation predictions, metrics, coverage and comparisons | `outputs/daily/` |
| Saved model, recipe and configuration | `outputs/models/daily/` |

Daily GeoTIFF bands contain filled methane, observed methane, P5/P50/P95, prediction-interval width, observed-pixel count, predictor-imputation count, extrapolation count and `data_source_code`:

| Code | Meaning |
|---:|---|
| 1 | Observed daily gridded methane |
| 2 | Random Forest reconstruction |
| 0 | Unfilled; a successful complete-calendar run has none inside the mask |

Prediction intervals are missing on observed cells; model uncertainty is not substituted for measurement uncertainty. Seasonal files include observed/predicted/contributing-day counts and observed-day fraction. Mean daily P95–P5 width summarises daily uncertainty; **it is not an interval for the seasonal mean**.

Generated working data, models and figures under `data/` and `outputs/` are excluded
from Git. A reviewed, compact [results snapshot](results/README.md) is intentionally
tracked under `results/`, including the full-period and hotspot maps, selected
GeoTIFFs, diagnostics and checksums. Raw acquisitions remain local.

## Validation and reproducibility

```bash
make check                # Offline Python checks and R scientific invariants
make validate-daily       # Checks generated full daily/seasonal products
make verify-daily-refit   # Rebuilds the model and checks exact equality
```

GitHub Actions runs repository/Python checks and separate R invariant checks without credentials or research data. Full source acquisition, fitting and output validation run locally with the acquired inputs.

Retain the Git commit, `config/study.json`, source manifests, provider receipts, acquisition SHA-256 hashes, generated input fingerprints, saved model/recipe, validation records and `outputs/daily/sessionInfo.txt`. Exact model equality was tested within the recorded local environment; changing R, packages or provider data requires a new assessment.

The verified run used existing downloaded source inputs and existing source-derived fractional layers. It produced all 360 daily maps and four seasonal means. Every observation was preserved, a clean refit matched exactly, and all 364 raster SHA-256 hashes were unchanged after a resumed run. It did not repeat a complete fresh-machine download or expensive static aggregation in that run.

| Verified assessment | RMSE (ppb) | Training-mean baseline RMSE (ppb) | R² |
|---|---:|---:|---:|
| Five spatial folds, pooled | 26.90 | 30.81 | 0.218 |
| Four whole-season holdouts, pooled | 29.10 | 32.33 | 0.086 |
| Southwest monsoon held out | 31.21 | 33.94 | −0.572 |

The selection contained 3,863 observed cell-days across 10,743 Malaysia cells; 173 of 360 days had no usable Malaysia observations in those inputs. Spatial completeness therefore does not imply strong observational support. See [the run report](reviews/daily_workflow_verified_run.md) for coverage and prediction-interval calibration.

## Compare with other results

`make compare-daily` compares the new seasonal means with existing seasonal-first products. A fresh daily-only run reports those references as unavailable; this does not block production.

To generate the earlier seasonal-first route from acquired inputs:

```bash
make pipeline
make compare-daily
```

That route averages before gap filling and has its own settings and validation. Differences between maps are not accuracy scores and cannot all be attributed to daily resolution.

For external maps, create a manifest following [`config/comparison_references.example.csv`](config/comparison_references.example.csv):

```bash
make compare-daily REFERENCE=config/comparison_references.csv
```

The comparator checks units, dates, band names and grid compatibility. It reports common-cell counts, mean differences, RMSE/MAE of differences and correlation. It does not silently resample or relabel incompatible references. External results never enter the production model.

The historical `make reproduce-supplied` command remains available, but **overwrites `data/interim/tropomi_csv/` with workbook imports**. Do not use it in a source-based working directory without preserving the authoritative CSVs. The daily route rejects those imports because they lack source-granule identifiers. TIDBRepo is also an optional processed comparison source, rather than the primary acquisition source.

## Hotspots and factor associations

After `make daily-pipeline`, generate the full-period map and optional hotspot analysis:

```bash
make study-period-map
make setup-hotspots PYTHON=python3.13
make hotspots PYTHON=.venv/bin/python
make check-hotspots
make validate-hotspots
```

The separate `.venv-hotspot` environment uses the tested spatial-statistics
versions in `requirements-hotspots-lock.txt`. Hourly wind-speed processing uses
the main acquisition environment; no new source data are downloaded.

The extension applies Gi* and Local Moran's I, 9,999 two-sided conditional
permutations, multiple-testing corrections, neighbourhood/reference sensitivity,
and area-weighted agreement summaries. It assesses weather and fractional land
cover through map contrasts and measured-methane checks with spatial resampling.
Wind speed is computed at each hour before daily averaging. See [HOTSPOTS.md](HOTSPOTS.md)
for statistical definitions, assumptions, output codes and interpretation limits.

`make export-results PYTHON=.venv/bin/python` refreshes the local publication
snapshot after validation; it does not commit or push. Update the interpretation
report when inputs or results change and review the snapshot before publication.

## Troubleshooting

| Symptom | Next step |
|---|---|
| Earthdata catalogue works but file access returns HTTP 403 | Authorize NASA GESDISC DATA ARCHIVE, then repeat the one-granule test |
| Missing `h5py` or another Python package | Activate `.venv`, run `make setup-download`, and ensure `make` uses that Python |
| Missing/incomplete `.cdsapirc` | Configure the CDS token outside the repository and accept the dataset licence |
| Manifest granules missing from catalogue results | Use current code; retain frozen IDs. Investigate availability rather than silently selecting replacements |
| Missing boundary or predictor inputs | Run `make acquisition-status`, then the specific missing `download-*` target |
| Daily route rejects TROPOMI CSVs | Check for incomplete acquisition or workbook imports; restore the authoritative CSV set |
| Missing ERA5 dates or conflicting duplicates | Recheck corrected-mode requests and regenerate daily ERA5 if needed; do not guess dates |
| Input/configuration/software fingerprint changed | Re-run preparation and modelling rather than relabelling stale results |
| Initial land-cover processing is slow or runs out of space | Keep at least 20 GiB free for temporary files; completed static layers are cached |
| Comparison reports missing references or incompatible grids/dates | Supply a compatible reference manifest; production does not depend on it |

## Repository organisation

```text
config/                     study settings and example comparison manifest
scripts/                    guarded acquisition, daily ERA5 and provenance utilities
r/00_harmonize_static.R     cached source-based mask and fractional land cover
r/07_prepare_daily.R        complete-calendar daily harmonisation
r/08_gapfill_daily.R        evaluation, production refit and daily/seasonal outputs
r/09_compare_daily.R        optional numerical comparisons
r/10_plot_daily.R           daily and seasonal figures
r/11_validate_daily.R       full-output scientific checks
r/daily_common.R            shared calendar, geometry and model-preparation helpers
r/01_... to r/06_...        earlier extraction/seasonal-first route
tests/                      offline invariants and data-dependent refit check
data/raw/                   downloaded sources; excluded from Git
data/interim/               derived tables and ERA5; excluded from Git
data/processed/             derived rasters; excluded from Git
outputs/provenance/         small versioned source/checksum manifests
outputs/daily/              generated diagnostics and runtime provenance
outputs/hotspots/           generated local statistics, associations and provenance
results/                    reviewed maps, GeoTIFFs, tables and interpretation for GitHub
reviews/                    published run summary; private correspondence excluded
```

To update a checkout, retain local data and run `git pull --ff-only`. Review changes to acquisition, settings and preprocessing before reusing caches. Avoid mixing corrected and legacy ERA5 directories. For publication/archive, commit code and compact provenance records and retain generated run artefacts separately under the source-data licence terms.

## Scientific limitations

- XCH4 is a column-averaged dry-air mole fraction in ppb, not an emission flux or direct proof of an emission source.
- The manifest is a reproducible 324-granule selection, not an exhaustive archive search. Zero usable observations in this selection does not prove there were none elsewhere in the archive.
- Study windows include late 2023; annual 2024 land cover is applied throughout. Seasonal land-cover change is not measured.
- Grid-cell methane uses observation centres and arithmetic means. Footprint/area weighting and boundary sensitivity remain useful further analyses. ERA5 interpolation does not create new meteorological resolution.
- Gap-filled cells are predictions. Cloud-related sampling, spatial dependence and limited seasonal transfer remain important uncertainties.
- Weather and land cover used to predict methane cannot subsequently provide independent causal validation of those predictions. Feature importance describes predictive association.
- Daily interval widths do not provide propagated seasonal-mean uncertainty. That requires an additional method.
- Numerical agreement with student results is unconfirmed without their outputs. The source workflow is complete independently; historical processing records remain relevant to auditing an earlier run.

## References and licences

- [NASA GES DISC TROPOMI collection](https://cmr.earthdata.nasa.gov/search/concepts/C2087216530-GES_DISC.html) and [methane product documentation](https://www.tropomi.eu/data-products/methane).
- [Copernicus ERA5 single-level data](https://cds.climate.copernicus.eu/datasets/reanalysis-era5-single-levels) and [CDS API setup](https://cds.climate.copernicus.eu/en/how-to-api).
- [NASA MODIS MCD12Q1.061](https://lpdaac.usgs.gov/products/mcd12q1v061/).
- [Impact Observatory annual LULC open-data record](https://registry.opendata.aws/io-lulc/).
- [geoBoundaries API and licence information](https://www.geoboundaries.org/api.html).

The [MIT licence](LICENSE) covers repository code and documentation. Upstream data retain their own terms, attribution and licences. Cite the repository revision and upstream products; [`CITATION.cff`](CITATION.cff) supplies repository citation metadata.
