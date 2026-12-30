# Verified independent daily workflow run

The new daily workflow was executed using the authoritative-source CSVs and ERA5 daily files already downloaded/prepared in this repository, and its existing source-derived fractional land-cover layers. No new satellite/reanalysis arrays were downloaded. This run did not repeat the expensive static land-cover aggregation; `make harmonize-static` supplies a fingerprinted rebuild route for a fresh checkout. The original seasonal-first products were retained.

## Produced and verified

- 360 daily input grids and 360 completed daily methane grids, covering the exact configured intervals.
- Four seasonal means calculated from all expected days: NEM 139, TRANS1 49, SWM 130, TRANS2 42.
- 10,743 Malaysia grid cells; 3,863 observed cell-days available for model fitting.
- 173 study days with no usable Malaysia observations in the frozen TROPOMI input selection. These days are entirely predicted. This is not a statement that the whole satellite archive contains no observations on those dates.
- One spatial held-out prediction and one whole-season held-out prediction for every observed cell-day.
- Daily and seasonal GeoTIFFs, 360 daily PNGs, seasonal panels, uncertainty/coverage figures, source/configuration fingerprints, fitted model/recipe and diagnostic CSVs.

All six full-output validation checks passed: complete calendar, preserved observations, correct seasonal means, complete spatial/temporal validation records, spatial fold separation across dates, and final refit using every observed cell-day. A separate clean model refit exactly matched the saved forest, quantile samples and preprocessing recipe in the recorded software environment. The 13 Python checks and the R scientific invariant tests passed. Comparison checks also verified exact self-agreement, a single-cell reference, and rejection/reporting of incompatible dates, grids and units.

Runtime records live in `outputs/daily/`; the exact inputs/configuration/software used are recorded there and in `outputs/models/daily/`. Generated data/models/figures remain excluded from Git. GitHub Actions has been extended with offline R checks; remote CI has not been executed as part of this local run.

An unchanged-input resume also passed: SHA-256 hashes of all **364 daily and seasonal rasters** were identical before and after rerunning `make gapfill-daily`. This checks the actual resume/aggregation route as well as the separate clean-refit check. Approximate generated sizes were 97 MiB for daily inputs, 75 MiB for daily reconstructions, 18 MiB for figures and 17 MiB for the model directory.

## Predictive performance

| Assessment | RMSE (ppb) | Training-mean baseline RMSE (ppb) | R² | Empirical P5–P95 coverage |
|---|---:|---:|---:|---:|
| Five spatial folds, pooled | 26.90 | 30.81 | 0.218 | 89.54% |
| Four whole-season holdouts, pooled | 29.10 | 32.33 | 0.086 | 83.79% |
| SWM held out | 31.21 | 33.94 | −0.572 | 86.77% |

The model improves on its training-mean baseline overall but has weak temporal transfer, particularly for SWM. Its spatially complete maps are reconstructions, and cannot be described as uniformly supported satellite observations. The two R² summaries are computed on daily observations; they should not be directly ranked against earlier seasonal-target R² values.

## Seasonal output summary

The methane means below are unweighted averages of the Malaysia grid-cell seasonal means, not area-weighted national estimates. Observed support is the fraction of all cell-days that contains actual gridded TROPOMI observations, not the fraction of cells observed at least once.

| Season | Mean grid-cell XCH4 (ppb) | Observed cell-days (%) | New minus existing seasonal-first mean (ppb) | RMSE between the two maps (ppb) |
|---|---:|---:|---:|---:|
| NEM | 1901.31 | 0.1053 | −6.20 | 11.42 |
| TRANS1 | 1899.46 | 0.1723 | −6.82 | 11.56 |
| SWM | 1894.76 | 0.0671 | +2.08 | 9.11 |
| TRANS2 | 1897.45 | 0.0991 | −3.70 | 9.58 |

All comparisons used the same 10,743 cells. These differences reflect multiple documented method changes, including aggregation order, training population and mean/median prediction; they are not accuracy scores or an isolated estimate of the effect of daily resolution.

The new workflow is independent of Zarifah’s scripts and outputs. Her numerical results were not supplied, so agreement with her results has not been assessed. The optional reference-manifest comparison route is available for that later assessment.

See [DAILY_WORKFLOW.md](../DAILY_WORKFLOW.md) for the complete procedure, assumptions, output-band definitions and commands.
