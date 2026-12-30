# Full-period methane hotspots and associated factors

The analysis identifies coherent elevated-concentration clusters, particularly
in Peninsular Malaysia. **Urban and cropland fractions have the clearest supporting
associations in the measured methane data.** Hotspot boundaries depend on the
chosen spatial reference and neighbourhood, and weather relationships are less
consistent. The results support targeted investigation rather than causal source
attribution.

## Study-period map and uncertainty

The map covers 11 November 2023–4 November 2024 and averages 360 daily
reconstructions with equal day weights. Its cell-area-weighted Malaysia mean is
approximately **1,898.24 ppb**, with cell means ranging from 1,852.86 to 1,950.00 ppb.

The uncertainty panel summarizes the daily P5–P95 interval widths on predicted
days: approximately **70.74–217.28 ppb** across cells, with a median of 99.54 ppb.
It does not supply an uncertainty interval for the 360-day mean. Daily interval
coverage on held-out observations was 89.5% spatially and 83.8% temporally, against
nominal 90% coverage.

Only 3,863 of 3,867,480 possible cell-days (0.0999%) were observed in the frozen
source selection. Of 10,743 grid cells, 2,152 were observed at least once, with
only 1–10 observed days each. The model's modest spatial skill and weak seasonal
transfer remain limitations of all derived analyses.

## Hotspot tests and method agreement

The primary analysis uses **10 km** neighbourhoods, **9,999 two-sided conditional
permutations**, and **BH-adjusted p <= 0.05**, separately for Gi* and Local Moran's I.
Four isolated cells are untestable. Gi* includes the focal cell; Local Moran uses
other neighbours and the high–high classification.

| Primary result | Value |
|---|---:|
| Gi* hotspot cells | 1,336 |
| Local Moran high–high cells | 1,323 |
| Cells identified by both | 1,323 |
| Gi* only / Local Moran HH only | 13 / 0 |
| Jointly identified mapped area | 40,603 km²; 12.31% |
| Hotspot-set overlap, Jaccard | 99.03% |
| Total binary agreement | 99.88% |
| Cohen's kappa | 0.994 |

Most jointly identified cells are in Peninsular Malaysia: **1,226**, compared with
**97** in Borneo. The main patterns are along the western/southern peninsula,
the northwest and northeast coastal areas, with smaller Borneo clusters.
These geographic descriptions are approximate; the [cluster table](hotspots/agreed_hotspot_clusters.csv)
provides coordinates and areas rather than administrative-state assignments.

The agreement is largely expected from related local statistics applied to the
same surface and neighbours. In conditional permutations both tests depend on
related neighbour sums. Their agreement does not independently establish methane
accuracy, a facility location or an emission flux.

## How sensitive are the clusters?

| Analysis | Cells identified by both | Mapped-area share | Between-method Jaccard |
|---|---:|---:|---:|
| National reference, 10 km | 1,323 | 12.31% | 99.03% |
| National reference, 20 km | 2,539 | 23.63% | 90.16% |
| National reference, 30 km | 2,769 | 25.77% | 82.81% |
| Separate Peninsular/Borneo references, 10 km | 1,429 | 13.29% | 96.68% |

There are **1,285 cells** jointly classified at all three radii (11.96% of mapped
area), so most primary hotspots persist while larger neighbourhoods add broader
clusters. However, changing from the national reference to regional references
produces only **614 shared hotspot cells** and a hotspot-set Jaccard of **28.72%**.
The similar total areas therefore conceal substantial geographic redistribution.

Using the more conservative **BY correction** at 10 km leaves **563** jointly
identified cells, covering **5.23%** of mapped area. This sensitivity should
accompany the primary BH map. The analysis does not select whichever definition
produces the most hotspots.

## Land-cover associations

The following are area-weighted means of the **10 m LULC fractions** under the
primary hotspot definition. Other cells means testable cells outside the jointly
identified set.

| Fraction | Hotspot cells | Other cells | Observed-methane adjusted rank correlation |
|---|---:|---:|---:|
| Urban | 20.12% | 1.56% | +0.233 |
| Cropland | 14.52% | 1.36% | +0.284 |
| Forest | 54.96% | 91.15% | −0.202 |

The observed-data correlations use same-date measured methane and adjust for
region-by-season differences. Urban and cropland relationships are also positive
with MODIS fractions (+0.170 and +0.240 respectively). The same broad map-contrast
directions persist under the regional-reference hotspot definition.

These are the most useful associations for planning follow-up observations.
They are not independent predictor contributions: cover fractions sum to one,
the two products are correlated and several unmeasured geographic factors remain.
Lower forest fraction does not demonstrate that forest removal caused the
concentration increase.

## ERA5 associations

Hotspot cells have higher mean temperature (27.74 versus 26.29 °C), higher
boundary-layer height (368.41 versus 313.82 m), higher surface pressure
(1,001.44 versus 976.38 hPa), and lower surface soil moisture (0.359 versus 0.398 m³/m³).
Those map contrasts must be interpreted alongside measured-data checks.

After adjusting the observed methane associations for region and season,
temperature has a weak association (+0.034), whereas boundary-layer height is
negative (−0.183), opposite to its map contrast. Cloud cover, precipitation and
soil moisture have weak observed-data associations in this assessment. Thus these
map patterns provide limited evidence for a simple meteorological explanation of
hotspot membership.

Wind is assessed using **scalar 10 m wind speed**, calculated as
`sqrt(U10² + V10²)` at each hourly ERA5 time before averaging by UTC day.
The map contrasts use the mean over all 360 days; the observed-data check uses
each observation's corresponding daily speed. Separate U10/V10 associations
are excluded. Hotspot cells have mean wind speed **1.87 m/s**, compared with
**1.35 m/s** elsewhere. However, the measured-data adjusted rank correlation is
**−0.085**, with a simultaneous spatial-bootstrap band of **−0.244 to +0.075**.
This supports a geographic contrast in the reconstructed map, but provides weak
evidence for a consistent wind-speed association in the observations. Exact
results are in the [factor evidence table](hotspots/factor_evidence_comparison.csv).

## Strength and limits of the factor evidence

Spatial block resampling preserves all records within 2-degree blocks and is
stratified by geographic region. Simultaneous exploratory 95% bands account for
the predictor family in each assessment. There are only **19 map blocks and 18
observed-data blocks**, so the bands remain approximate. The observed check uses
the same measured records that trained the reconstruction, not a new independent
validation dataset. The association targets and time support also differ between
the full-period map and the observed-day records.

Spatially held-out residuals retain strong dependence: **Moran's I = 0.416**,
two-sided permutation **p = 0.0001**, based on 2,050 connected observed locations
and 9,999 permutations. A further 102 observed locations have no 10 km neighbour.
This indicates spatially structured model error and is another reason to treat
hotspot boundaries and factor explanations cautiously.

## Plausible mechanisms to investigate

Urban associations motivate checking waste disposal, wastewater and relevant fuel
infrastructure; cropland associations motivate checking crop types and agricultural
activities, including rice where present. Agriculture, waste and fossil fuels are
established methane-source sectors, but a generic land-cover class cannot identify
which source produced these particular concentrations. See [UNEP's methane source overview](https://www.unep.org/en/explore-topics/energy/facts-about-methane)
and [ESA's discussion of methane sources and wind transport](https://www.esa.int/Applications/Observing_the_Earth/Copernicus/Sentinel-5P/Methane_and_ozone_data_products_from_Copernicus_Sentinel-5P).

Prioritise independent source inventories, facility/activity locations, additional
observations and temporally matched wind/transport analysis. The current weather
and land-cover variables helped produce the reconstructed surface, so those
surface associations alone cannot establish causal drivers.

## Reproducibility

The [method](../HOTSPOTS.md), [settings](../config/hotspots.json),
[validated outputs](hotspots/validation.json), [software/input provenance](hotspots/analysis_provenance.json)
and [snapshot checksums](manifest.json) are provided. All source downloads remain
reproducible through the main workflow. The published results include no private
correspondence or student-specific processed input files.
