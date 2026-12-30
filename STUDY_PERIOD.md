# One methane map for the complete study period

Run from the repository root after the daily pipeline:

```bash
make study-period-map
```

This uses the existing source-based daily products and downloads nothing. It
creates one Malaysia XCH4 map for **11 November 2023–4 November 2024**, with all
**360 days** contributing equally at every cell. Higher concentrations have
darker colours, following the other methane figures.

## Meaning and choice of estimator

The map is the arithmetic mean of each cell's 360 reconstructed daily methane
values. Daily observed values were preserved before averaging. Equivalently,
combine the four seasonal means using weights **139, 49, 130 and 42 days**.
A simple average of four seasons would over-weight the shorter seasons.

This is a summary of the existing reconstruction, not a new fitted model or a
demonstrated improvement in predictive accuracy. Temporal holdout performance
remains weak, especially for SWM, and averaging can retain systematic bias.
We therefore do not label this the objectively best or independently validated
full-period mean. No propagated uncertainty interval for the period mean is
available; daily intervals cannot be averaged to obtain one.

Directly training a spatial model on observed cell averages was considered.
In the frozen input selection, the 2,152 observed cells have only **1–10 observed
days each**, and 1,267 have only one. Those averages have different date coverage
and cannot serve as observed 360-day means. Such a model would estimate a
different, sampling-dependent quantity. The equal-day reconstruction keeps the
requested temporal support explicit.

## Generated files

| File | Contents |
|---|---|
| `data/processed/study_period/malaysia_study_period_mean.tif` | Full-period mean and observational support |
| `outputs/figures/study_period/malaysia_study_period_mean.png` | Main map |
| `outputs/figures/study_period/malaysia_study_period_mean.pdf` | Vector-label PDF map |
| `outputs/figures/study_period/malaysia_study_period_support.png` | Observed days per cell |
| `outputs/figures/study_period/malaysia_daily_uncertainty.png` and `.pdf` | Average daily prediction-interval width |
| `outputs/figures/study_period/malaysia_mean_and_uncertainty.png` and `.pdf` | Paired concentration and daily-uncertainty maps |
| `outputs/study_period/summary.json` | Dates, counts, mean/range and validation scope |
| `outputs/study_period/receipt.rds` | Input/code/configuration hashes and software versions |
| `outputs/study_period/spatial_cv_observed_date_cell_mean_metrics.csv` | Supplementary held-out diagnostic on observed-date cell means |

GeoTIFF bands:

- `XCH4_study_mean_ppb`: mean of all configured reconstructed days.
- `observed_available_day_mean_ppb`: mean of observed days only, or missing where
  there were none; this is a coverage diagnostic with different temporal support.
- `observed_day_count`, `predicted_day_count`: contributions to the study mean.
- `observed_day_fraction`: observed days divided by 360.
- `contributing_day_count`: 360 everywhere inside the Malaysia mask.
- `mean_daily_prediction_PI90_width_ppb`: average P95 minus P5 on predicted
  days only; a descriptive uncertainty indicator, not a period-mean interval.

The run checks the input and model receipts, daily cache keys, calendar
completeness, preservation of observations, counts in the exported raster,
and agreement with the independently day-weighted seasonal rasters.

## Reading the uncertainty panel

At each cell, the script averages the daily **P95 minus P5** widths across days
where methane was predicted. A width of 80 ppb means the daily interval spans
80 ppb on average; it does not imply a symmetric interval of plus/minus 40 ppb
around the study-period mean. Darker cells have wider daily intervals.
In this run, cell-average daily widths range from 70.74 to 217.28 ppb; their
median across Malaysia cells is 99.54 ppb.

Observed days are excluded from this average because the daily model interval
does not represent satellite measurement uncertainty. They are not assigned
zero uncertainty. The observed-day map shows the complementary data support.

The daily intervals have nominal 90% coverage. Actual coverage of held-out daily
observations was 89.5% in spatial evaluation and 83.8% in temporal evaluation.
These figures describe the model-wide evaluations, not cell-specific calibration
or accuracy on unobserved/cloudy days. Interval width also does not fully quantify
systematic temporal bias, input uncertainty, or model-structure uncertainty.

The panel deliberately reports **daily prediction spread**, while the methane
panel shows the **360-day mean**. A defensible uncertainty interval for that mean
requires an additional method that accounts for dependence between daily errors
and is evaluated against suitable reference data. Neither dividing these widths
by the square root of 360 nor averaging their endpoints establishes such an
interval.

The code checks finite, ordered daily quantiles and their widths, and independently
checks the average width against seasonal summaries weighted by each cell's
number of predicted days. The main methane estimate is unchanged.

## Results from the current source selection

- 10,743 Malaysia cells; 2,152 have at least one observed day (20.03%).
- 3,863 observed cell-days out of 3,867,480 possible cell-days (0.0999%).
- Every cell's full-period mean includes model predictions.
- Cell means range from approximately 1,852.86 to 1,950.00 ppb.
- The cell-area-weighted Malaysia mean is approximately 1,898.24 ppb. This is an
  estimate from the reconstructed surface, not an independently measured value.
- Agreement between daily aggregation and day-weighted seasonal aggregation is
  within 0.000055 ppb, before the final float32 raster export.

An additional diagnostic averages the existing spatial held-out predictions and
observations over the **same observed dates at each cell**. Across 2,152 cells,
RMSE is 23.89 ppb (training-mean baseline 27.66 ppb), MAE 17.29 ppb and R² 0.228.
Each cell remains entirely withheld in its original spatial fold. This diagnostic
uses sparse observed-date targets and does **not** measure accuracy of the full
360-day mean. Its scores are not directly comparable to the daily scores because
the aggregation and weights differ.

Generated data and figures remain outside Git; the code and these instructions
allow regeneration. No hotspot tests are performed by this target.
