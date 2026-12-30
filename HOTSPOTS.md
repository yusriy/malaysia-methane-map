# Hotspots, method agreement and associated factors

This extension analyses the **full-period methane reconstruction** for
11 November 2023–4 November 2024. It identifies relative concentration clusters
and describes their weather and land cover. It does not estimate emission fluxes
or establish causal drivers.

See the [published results](results/README.md) and [interpretation](results/REPORT.md).

## Reproduce

Complete the source-based daily pipeline first. Using Python 3.13 for the optional
isolated spatial-statistics environment:

```bash
make study-period-map
make setup-hotspots PYTHON=python3.13
make check-hotspots
make hotspots PYTHON=.venv/bin/python
make validate-hotspots
```

`setup-hotspots` downloads software into `.venv-hotspot/`, separate from the
acquisition environment. The other targets use existing local data. The exact
tested Python dependency versions are in `requirements-hotspots-lock.txt`.
R plotting uses the existing `terra`, `jsonlite` and `ggplot2` installation.

The pipeline first derives scalar wind speed from the existing hourly ERA5
GRIB files, then prepares complete-calendar weather averages and static fractions,
performs the tests and association assessments, validates the outputs, and writes
figures and a GeoTIFF. Parameters are fixed in `config/hotspots.json`. Changes to
these parameters require a complete rerun; choose them before inspecting results.
Run one instance at a time against the output directories.

## Hotspot definition

- **Domain:** the fixed 0.05-degree Malaysia mask, with 10,743 cell centres.
- **Primary neighbourhood:** other cell centres within a 10 km great-circle
  distance, using a spherical Earth radius of 6,371.0088 km.
- **Getis–Ord Gi\*:** binary weights, including the focal cell; a positive
  standardized statistic and an adjusted significant permutation test.
- **Local Moran's I:** row-standardized neighbour weights, excluding self;
  a significant high–high classification, with both the focal value and the
  neighbour mean above the reference-domain mean.
- **Inference:** 9,999 conditional permutations, two-sided tests, seed 42 and
  one numerical worker. The focal value is fixed during conditional permutation.
- **Multiplicity:** Benjamini–Hochberg (BH) adjustment across all testable cells,
  separately for each statistic and analysis; adjusted p <= 0.05. Their overlap
  is reported as agreement, not as a separately calibrated joint test.
- **Islands:** cells with no other centre inside the radius are untestable. No
  distant nearest-neighbour substitute is introduced.

The implementation uses [PySAL Gi\*](https://pysal.org/esda/stable/generated/esda.G_Local.html)
and [Local Moran](https://pysal.org/esda/stable/generated/esda.Moran_Local.html).
The two tests share a surface, neighbours and related local sums. Under the
conditional permutation design their significance rankings can be very similar;
high agreement is therefore not independent confirmation of the reconstructed
concentrations or their sources.

## Sensitivity and agreement

Repeat the analysis at **20 and 30 km**, each with its own multiple-testing
family. These are sensitivity checks, not alternatives selected to maximize
hotspot area. Report the common hotspot cells, union, Jaccard overlap, total
binary agreement and Cohen's kappa. Area summaries use geodesic grid-cell area,
with the full mask area as denominator; this is mapped land area rather than
an exact administrative-area measurement.

Two additional checks are provided:

1. **BY correction:** Benjamini–Yekutieli accounts for more general dependence
   among tests and is more conservative. Both BH and BY corrected values are
   exported. See the [R statistical reference](https://stat.ethz.ch/R-manual/R-devel/library/stats/html/p.adjust.html)
   for the distinction.
2. **Regional reference distributions:** recompute the 10 km statistics within
   Peninsular Malaysia and Borneo separately, then adjust their combined p-value
   vectors across all testable cells. The split is longitude 107°E, in the sea
   between these two parts of the mask. This changes what counts as relatively
   high and is explicitly separate from the national-reference analysis.

Connected components of the primary jointly identified cells supply cluster
areas, centroids, coordinate bounds, mean XCH4, daily prediction spread and
observed support. No state boundaries or administrative labels are inferred.

## Factor assessment

### Reconstructed-map contrasts

Compare jointly identified primary hotspots with all other testable cells.
Use cell-area-weighted means for each ERA5 field and land-cover fraction.
Standardized differences divide the difference in means by the weighted standard
deviation over the comparison domain. Positive values indicate higher values in
hotspots. Repeat contrasts within Peninsular Malaysia and Borneo, and with the
regional-reference hotspot classification.

Weather represents the mean of all 360 aligned daily fields. Precipitation is
mean daily accumulated precipitation (mm/day), not a period sum. Other units are
temperature in degrees Celsius, boundary-layer height in metres, pressure in hPa,
soil moisture in m³/m³, cloud cover as a fraction, and 10 m scalar wind speed in m/s.
Wind speed is computed as `sqrt(U10^2 + V10^2)` **at every hourly native-grid time**,
then averaged over each UTC day, bilinearly aligned once, and averaged over the
360 study days. The measured-methane check uses the speed for that observation's
date. This avoids cancellation from taking the magnitude of already averaged
components. Separate U10 and V10 associations are excluded. The existing methane
reconstruction still uses its documented original predictors; this change is to
the factor assessment and does not refit or alter the methane surface.
Annual 2024 MODIS and 10 m LULC fractions remain fixed. Water and unmapped fractions
are included descriptively; constant fractions are excluded from correlations.

### Measured-methane check

Use all 3,863 observed cell-days with their **same-date** weather and static land
cover. Export raw Spearman associations and partial rank correlations after
removing region-by-season stratum means from ranked methane and each ranked
predictor. This adjusts broad regional and seasonal differences, but does not
control every correlated predictor, topography or transport process.

These targets are measured rather than gap-filled, but they are the same
observations used to train the reconstruction. This is an observational
cross-check, not independent external validation. No correlations between the
gap-filled methane values and their own predictors are presented as causal proof.

### Spatial uncertainty

Use 1,999 whole-block bootstrap replicates, with fixed 2-degree blocks resampled
within each geographic region. All cells and dates in a selected block move
together. The map has 19 blocks; the observed records occupy 18. Rank scores are
fixed and region-by-season nuisance means are refitted in each weighted replicate.

Export exploratory simultaneous 95% bands using the maximum standardized
bootstrap deviation across the varying predictors in each analysis family.
Map contrasts and observed associations have separate families; each regional
contrast also has its own family. These bands account for the predictor family
within those definitions, but finite blocks, spatial dependence beyond blocks,
unequal data coverage and model uncertainty limit their interpretation.

Finally, test global Moran's I on **spatially held-out prediction residuals**
averaged over observed dates at each observed cell. Use 10 km neighbours and
9,999 full permutations, excluding isolated observed locations. This is a model
diagnostic on sparse observed-date averages, not a full-period error map.

## Outputs and checks

`outputs/hotspots/` contains per-cell statistics and adjusted p-values for every
radius/reference, agreement and sensitivity tables, component descriptions,
factor contrasts, observed associations, residual diagnostics, input fingerprints,
software versions and SHA-256 provenance. `outputs/figures/hotspots/` contains PNG
maps, PDF agreement/factor figures and a factor comparison chart.

`data/processed/hotspots/study_period_hotspots.tif` contains primary Gi\* and Local
Moran statistics and p/q-values, neighbour counts, BH/BY classifications, the
agreement code, radius agreement count and regional-reference classification.
Agreement codes are 0 neither, 1 both, 2 Gi\* only, 3 Local Moran HH only, 4 untestable.

`make validate-hotspots` checks input/code/output hashes, settings, cell alignment,
multiple-testing corrections, class logic, counts/areas, sensitivity intersections
and cluster membership. `make check-hotspots` independently checks distances,
known BH values, the two statistics against their direct formulas, reproducible
permutation results, agreement calculations and the measured-target adjustment.
The main Python checks also test hourly-before-daily wind speed with opposing
winds, missing hours and missing values.
Warnings about disconnected neighbour components are expected for this domain.

## Interpretation limits

Tests are conditional on a predominantly model-generated concentration surface.
They do not propagate retrieval uncertainty, daily-model error or temporal bias
into hotspot membership. Only 0.0999% of possible cell-days in the frozen input
selection were observed. Local smoothing can itself create spatial clustering.

Land-cover fractions are compositional and correlated across products. Urban or
cropland associations identify settings for further investigation, not particular
facilities or methane source types. Meteorological fields influence transport and
mixing as well as retrieval conditions. Source attribution would require independent
emission information, temporally matched wind/transport analysis and suitable
measurements. The actual findings and hypotheses are separated in the results report.
