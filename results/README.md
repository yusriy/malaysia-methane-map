# Published maps and analysis results

This snapshot covers **11 November 2023–4 November 2024** on the fixed Malaysia
0.05-degree grid. The methane map averages 360 daily reconstructions equally.
Hotspots are relative concentration clusters on that model-assisted surface.

Read the [results and interpretation](REPORT.md), [full-period method](../STUDY_PERIOD.md)
and [hotspot/association method](../HOTSPOTS.md) before using these maps.

## Methane and uncertainty

![Study-period methane and daily prediction uncertainty](study_period/malaysia_mean_and_uncertainty.png)

[PDF](study_period/malaysia_mean_and_uncertainty.pdf) ·
[GeoTIFF](study_period/malaysia_study_period_mean.tif) ·
[Observed-day coverage](study_period/malaysia_study_period_support.png) ·
[Summary](study_period/summary.json)

The lower panel shows **average daily P5–P95 interval width on predicted days**.
It is not a confidence interval for the 360-day mean. Only 0.0999% of possible
cell-days were observed in this frozen source selection; the map is predominantly
a reconstruction and retains the model's temporal limitations.

## Hotspots and method agreement

![Hotspot method agreement](hotspots/hotspot_agreement.png)

[PDF](hotspots/hotspot_agreement.pdf) · [GeoTIFF](hotspots/study_period_hotspots.tif) ·
[Agreement table](hotspots/agreement_summary.csv) ·
[10 km per-cell statistics](hotspots/local_statistics_10km.csv) ·
[Cluster locations and areas](hotspots/agreed_hotspot_clusters.csv)

![Neighbourhood sensitivity](hotspots/hotspot_radius_sensitivity.png)

![Reference-area sensitivity](hotspots/hotspot_reference_sensitivity.png)

The primary analysis uses 10 km neighbours, 9,999 conditional permutations and
BH-adjusted p <= 0.05. Sensitivity checks use 20/30 km, a stricter BY correction,
and separate Peninsular/Borneo reference distributions. High agreement between
Gi* and Local Moran's I is not independent validation because the methods share
the same surface and related statistics.

## Weather and land cover

![Factor associations](hotspots/factor_associations.png)

[PDF](hotspots/factor_associations.pdf) ·
[Map contrasts](hotspots/factor_contrasts.csv) ·
[Measured-methane checks](hotspots/observed_only_associations.csv) ·
[Combined evidence](hotspots/factor_evidence_comparison.csv)

Wind speed is calculated from hourly U10/V10 **before** daily averaging. The
association assessment uses scalar speed instead of separate wind components.
The original reconstruction model and methane maps are retained.

## Recreate and update this snapshot

```bash
make study-period-map
make setup-hotspots PYTHON=python3.13
make hotspots PYTHON=.venv/bin/python
make check-hotspots
make validate-hotspots
make export-results PYTHON=.venv/bin/python
```

The source acquisitions and daily products must already exist; see the
[main README](../README.md). Exporting writes a local snapshot only. Review the
figures, report and changed results before committing or publishing updates.

[manifest.json](manifest.json) records source-code and result checksums.
[Analysis provenance](hotspots/analysis_provenance.json),
[wind-speed provenance](hotspots/wind_speed_provenance.json), and
[validation record](hotspots/validation.json) accompany the snapshot. Full
generated data remain outside Git; compact results here are intentionally tracked.

Data attribution: NASA GES DISC TROPOMI, Copernicus/ECMWF ERA5, NASA LP DAAC MODIS
MCD12Q1.061, Impact Observatory/Esri annual LULC, and geoBoundaries gbOpen Malaysia
ADM0 (ODbL). Code/documentation use the repository's MIT licence; upstream data
retain their own licence and attribution requirements. See [source references](../README.md#references-and-licences).
