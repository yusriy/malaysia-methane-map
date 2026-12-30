# Corrected methane gap-filling workflow

## What Zarifah's latest script established

`Random Forest Training.R` confirmed that the two missing intermediate CSV files were intended to be created by harmonising the seasonal TROPOMI, ERA5 and land-cover layers into one cell-by-season table. It also confirmed the intended Random-Forest family of models and the use of land cover and ERA5 as predictors. The CSV files are therefore derived data, not separately procured inputs.

The script was not a complete reproducible pipeline by itself: it depended on local absolute paths and preprocessed rasters, used ERA5 names that did not match the current harmonised files, installed packages at runtime, evaluated a random row split that leaked nearby cells and repeated locations across train/test sets, did not apply a reproducible Malaysia boundary, and did not quantify predictive uncertainty.

## Implemented corrected method

The repository now creates the missing tables and maps with `r/05_gapfill_rf.R`:

1. Read the four seasonal TROPOMI rasters, seasonal ERA5 rasters, MODIS fractions, annual 10 m LULC fractions and the Malaysia mask.
2. Verify that every layer has the same CRS, extent, resolution and dimensions.
3. Build one row per Malaysia grid-cell and season. Preserve `WS10` for comparison, but model with `U10` and `V10` to avoid deterministic redundancy.
4. Remove the water fraction from each seven-part land-cover composition before modelling. This avoids perfect collinearity because each product's fractions sum to approximately one.
5. Assign whole 2° geographic blocks to five folds. Every season at the same location stays in one fold.
6. Use nested spatial cross-validation. For each outer fold, calculate imputation medians and choose `mtry`/minimum node size using only the remaining inner geographic folds; then assess once on the untouched outer fold and compare with a training-mean baseline.
7. Tune the final-model settings across the full set of spatial folds only after the nested assessment, then report the independent outer-fold metrics plus a leave-one-season-out diagnostic.
8. Fit the final quantile Random Forest to all observed grid-season cells. Predict P10, P50, P90, interval width, predictor-imputation count and an outside-training-range flag for every Malaysia cell.
9. Retain observed TROPOMI XCH4 where available; use the Random-Forest prediction only where TROPOMI is missing.
10. Calculate TreeSHAP only after model validation. Interpret it as predictive attribution, not a physical or causal contribution.

## Run it

After authoritative acquisition is complete:

```bash
make prepare-era5
make harmonize
make gapfill
make plot-gapfill
make validate
```

Or run the same sequence with:

```bash
make pipeline
```

The `gapfill` settings—including seed, block size, fold count, tree counts and quantiles—are frozen in `config/study.json`.

## Outputs and how to read them

Each `data/processed/gapfilled/TROPOMI_GapFilled_005deg_<SEASON>.tif` has seven bands:

| Band | Meaning |
|---|---|
| `XCH4_gapfilled_ppb` | Observed XCH4 where present, otherwise model reconstruction |
| `RF_prediction_ppb` | Random-Forest point prediction at every Malaysia cell |
| `RF_p10_ppb` / `RF_p90_ppb` | Quantile-forest interval endpoints |
| `RF_interval_width_ppb` | P90 minus P10; a model uncertainty indicator |
| `data_source_code` | 1 = observed TROPOMI, 2 = reconstructed |
| `extrapolation_flag` | 1 when any predictor is outside its observed-training range |

Validation tables are written under `outputs/gapfill/`. The most important are `rf_spatial_cv_metrics.csv`, `rf_nested_spatial_hyperparameters.csv`, `rf_leave_one_season_out_metrics.csv`, and `gapfill_completeness_uncertainty.csv`. The fitted model and preprocessing recipe are stored under `outputs/models/`.

## Interpretation limit

This procedure reconstructs spatially complete seasonal surfaces conditional on the selected covariates and the available TROPOMI observations. It does not create new satellite measurements, and its interval is a quantile-forest predictive interval rather than a full propagation of satellite, meteorological and land-cover measurement errors.

In the verified 15 December 2026 run, only 3.99–9.44% of Malaysia grid cells had an observed seasonal TROPOMI value. Overall five-fold nested spatial-block validation gave RMSE 24.45 ppb and R² 0.287, compared with 29.33 ppb RMSE for the training-mean baseline. Leave-one-season-out R² ranged from −0.131 for SWM to 0.262 for TRANS1. These diagnostics support using the output as an explicitly uncertain reconstruction, but not presenting the reconstructed cells as satellite observations or claiming strong transfer to an unseen season.
