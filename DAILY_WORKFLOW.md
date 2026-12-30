# Reproducible daily methane reconstruction

This is an independent extension of the source-based Malaysia methane workflow. It requires no student spreadsheets, training tables, scripts or result maps. It uses the frozen NASA TROPOMI granule manifest, downloaded CDS ERA5, MODIS and annual 10 m land cover, and the configured Malaysia boundary. Student outputs can be compared later, but are not inputs to production.

## Scientific specification

```mermaid
flowchart LR
  A[NASA TROPOMI observations] --> D[Daily observed methane and pixel counts]
  B[CDS hourly ERA5] --> E[UTC daily weather with corrected precipitation timing]
  C[MODIS and annual 10 m land cover] --> F[Fixed fractional land-cover layers]
  D --> G[Match observed cell-days to daily weather and land fractions]
  E --> G
  F --> G
  G --> H[Spatial and whole-season held-out evaluation]
  H --> I[Refit using all observed cell-days]
  I --> J[Predict missing cells on every study day]
  D --> J
  J --> K[Equal-day means within exact seasonal windows]
  J --> L[Daily coverage, prediction intervals and flags]
```

The grid remains EPSG:4326, 0.05°, 400 × 134 cells, with the frozen Malaysia mask. The four configured intervals are start-inclusive/end-exclusive:

| Season | Start | End, excluded | Calendar days |
|---|---|---|---:|
| NEM | 2023-11-11 | 2024-03-29 | 139 |
| TRANS1 | 2024-03-29 | 2024-05-17 | 49 |
| SWM | 2024-05-17 | 2024-09-24 | 130 |
| TRANS2 | 2024-09-24 | 2024-11-05 | 42 |

All **360 days** are represented, including dates with no usable methane observations. Daily source pixels are assigned directly to grid cells and averaged within cell/day; source-pixel counts are retained. No methane interpolation occurs before RF fitting. Each native daily ERA5 field is interpolated bilinearly to the fixed grid once. ERA5 timestamps, complete expected dates and conflicting duplicates are checked. The existing daily ERA5 preparation handles interval-ending precipitation timestamps, complete hourly intervals and unit conversions.

The source CSVs must include `source_file` identifiers matching all 324 frozen granules. Workbooks imported by `make import-supplied` lack that authoritative-file field and are rejected by the daily route. If that command has replaced the production CSVs, restore the authoritative CSVs through the documented acquisition procedure before running this workflow.

The frozen manifest is an explicit, reproducible source selection recovered during the original procurement investigation. It is not a claim to exhaust every potentially available TROPOMI orbit. A day with zero observations means zero usable Malaysia observations in this selected input set, not proof that the satellite/archive contains none. Expanding that selection would be a separate acquisition change with its own manifest and size review.

## Land-cover representation

The seven known fractions from each land-cover product remain unchanged: forest, shrub/grass, wetland, cropland, urban, barren and water. They are not reduced to a dominant class. Annual land cover is held fixed across all study days.

When the seven fractions sum to less than one, the daily model records `unmapped = 1 − sum(known fractions)`. This is the portion not represented by the configured class crosswalk, not an additional physical land-cover class; excluded cloud/other codes may contribute. Fractions are not rescaled to conceal this portion. Remainders below 1e-6 are set to zero to avoid treating float32 rounding as land-cover information. Missing entire land-cover vectors remain missing and are handled by the training imputer.

Water is omitted from the model as the compositional reference. The other fractions and unmapped remainder are retained, subject to removal of constant/all-missing predictors within each training partition. Both products are used as predictors; their inclusion does not independently validate each other.

## Model and evaluation

The daily baseline uses eight ERA5 predictors: U10, V10, T2M, BLH, SP, SWVL1, TCC and daily total precipitation, together with land-cover fractions. Coordinates and dates are identifiers, not predictors. It does not introduce the magnitude of daily mean U/V as if it were daily mean hourly wind speed.

Settings are prespecified in `daily_gapfill` in `config/study.json`: 500 trees, minimum node size 5, `mtry = floor(p/3)` with a minimum of one, seed 42, and median predictions from a quantile Random Forest. There is no feature-importance selection or hyperparameter search in this daily baseline. Changing these settings after inspecting scores constitutes model development and requires a fresh honest assessment.

- Five geographic folds use the existing configured 2° block layout. Every date at a location belongs to the same fold. All five folds are evaluated.
- Four whole-season holdouts assess temporal transfer. The fixed settings are not selected using the held-out season.
- Each training partition independently determines usable predictors and numeric imputation medians. Test values cannot affect those choices.
- Both assessments save every held-out observed/predicted cell-day, RMSE, MAE, bias, R², correlation, a training-mean baseline, and actual coverage/width of P5–P95 intervals.
- After assessment, the production model is refitted to all observed cell-days. Only missing methane cells receive predictions; observed cells are preserved.

P5–P95 is a nominal 90% predictive interval for a daily model prediction. Its empirical held-out coverage is reported; it is not a guarantee of coverage in persistent cloud gaps. Extrapolation flags count predictors outside their training ranges, and imputation counts identify missing predictors. These flags do not capture every form of joint-distribution shift.

Predictions are not additional independent observations. Sparse clear-sky training data, spatial dependence, seasonal transfer and missing-not-at-random sampling remain scientific limitations. Permutation importance describes predictive association, not the causal effect of weather or land use. A reconstruction may be spatially complete while its observational support is weak.

## Run from source inputs

From the repository root, first follow [DATA_ACQUISITION.md](DATA_ACQUISITION.md) to review sizes, configure credentials and acquire the authoritative inputs. Downloads are separate explicit targets; the processing command below does not download satellite or reanalysis data. Install dependencies with the repository setup instructions.

```bash
make acquisition-status
make check
make daily-pipeline
```

`daily-pipeline` runs these stages sequentially, including under `make -j`:

```bash
make prepare-era5
make harmonize-static
make prepare-daily
make gapfill-daily
make validate-daily
make compare-daily
make plot-daily
```

`harmonize-static` creates/reuses the boundary mask and fractional layers from local raw tiles. Its first run under this new target fingerprints and rebuilds the layers, even if older files already exist. Exact 10 m aggregation is the expensive step: retain the previously documented temporary free-space allowance of at least 20 GiB. Subsequent unchanged runs reuse the fingerprinted static products.

`prepare-daily` checks source/configuration/software fingerprints and reuses complete unchanged inputs. `gapfill-daily` saves the evaluated model/recipe and resumes completed daily predictions only when both the model and that day's input fingerprints match. Temporary files are finalized atomically. Do not run two copies against the same output directories. The MD5 fingerprints detect accidental changes locally; the acquisition workflow separately retains SHA-256 source manifests.

For already prepared static layers and daily ERA5 files, `make prepare-daily` is a valid starting point. When changing raw inputs, source settings, dates or grid, use the full pipeline. If hourly ERA5 processing code or settings change, explicitly regenerate its daily cache with `scripts/prepare_era5_daily.py --overwrite` before proceeding; existing hourly-to-daily files are otherwise reused by that established acquisition stage.

## Outputs

| Location | Contents |
|---|---|
| `data/processed/daily_inputs/YYYY-MM-DD.tif` | Observed daily methane, source-pixel counts and eight aligned weather fields |
| `data/processed/daily_inputs/observed_training.rds` | Only observed cell-days, with dates, cell IDs and fractional predictors |
| `data/processed/daily_gapfilled/YYYY-MM-DD.tif` | Filled methane, observations, P5/P50/P95, PI width, source code, counts and flags |
| `data/processed/daily_to_seasonal/<SEASON>.tif` | Equal-calendar-day methane mean and observation/prediction/day counts |
| `outputs/models/daily/model_and_recipe.rds` | Full-observation final model, training recipe, configuration and fingerprints |
| `outputs/daily/` | Validation predictions/metrics, coverage, input fingerprints, configuration snapshot, comparisons and session information |
| `outputs/figures/daily/` | Four seasonal panels, observed-day fraction, daily uncertainty and coverage plots |
| `outputs/figures/daily/dates/YYYY-MM-DD.png` | Daily maps with a common colour scale across all dates |

Daily `data_source_code` is 1 for an observation, 2 for an RF prediction, and 0 for an unfilled cell. A successful complete-calendar production run has no code-0 cells inside the Malaysia mask. Prediction quantiles are NA on observed cells: the model's prediction interval is not presented as measurement uncertainty.

Seasonal methane is the arithmetic mean of completed daily methane across every configured day. `observed_day_fraction` is the number of observed days at that cell divided by the season's expected days, not the fraction of cells with at least one observation. `mean_daily_prediction_PI90_width_ppb` is a descriptive mean of daily widths on predicted days; **it is not an uncertainty interval for the seasonal mean**. Seasonal uncertainty propagation remains separate work.

## Independent verification and later comparisons

`make validate-daily` reads all daily products, verifies original observations are unchanged, checks quantile ordering and completeness, recalculates seasonal means from the stored daily values, verifies every observation has one spatial and one temporal held-out prediction, and checks the production refit includes all observations.

`make check` also runs offline scientific invariant tests for exact season boundaries, overlapping-season rejection, training-only imputation, spatial fold separation across dates, wholly missing days, interval coverage calculation and raster geometry. GitHub Actions runs these R checks separately from the existing Python/provenance checks.

After a successful run, `make verify-daily-refit` independently repeats the model-fitting sequence from the observed cell-day table and checks exact equality of the saved forest, quantile samples and preprocessing recipe. It leaves production maps/models untouched. Exact equality is tested within the recorded software environment; changing R or package versions requires a new run and assessment.

By default, `make compare-daily` compares the new seasonal means with any existing seasonal-first RF outputs on the identical grid. These are **differences between reconstruction methods, not accuracy scores against truth**. Differences may include training population, median versus mean prediction, model settings, land-cover remainder handling, observed-cell preservation policy and aggregation order. Do not attribute all differences solely to temporal resolution.

Later, describe external result maps in a CSV following `config/comparison_references.example.csv`:

```bash
make compare-daily REFERENCE=config/comparison_references.csv
```

Reference units must be ppb, and seasonal start/end dates must match the configuration. Mismatched grids, dates or missing files are recorded rather than silently resampled or relabelled. The report records common-cell counts, mean difference, RMSE/MAE of differences, maximum absolute difference, correlation and the percentage within 0.01 ppb. A matching map alone does not establish scientific accuracy; held-out observational assessment remains essential.

No external results are bundled or required. This workflow stands on its own, and can subsequently provide a transparent benchmark for assessing student work.

## Repository policy

Commit the code, configuration, tests and documentation. Keep credentials, raw data, daily rasters, models and generated figures out of Git; existing ignore rules cover these outputs. Preserve source manifests and the generated configuration/software/fingerprint records with any archived run. The original seasonal-first targets remain available for comparison.
