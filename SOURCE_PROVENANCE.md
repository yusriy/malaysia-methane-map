# Source reconstruction for Zarifah's processed data

This report separates what can be proven from the supplied files from what has been inferred. No satellite or reanalysis arrays were downloaded during the investigation.

## Findings at a glance

| Supplied data | Recovered source | Confidence | Reproducible acquisition choice |
|---|---|---|---|
| Four TROPOMI XLSX files | NASA GES DISC `S5P_L2__CH4____HiR`, version 2, collection `C2087216530-GES_DISC` | Exact product; exact 324 source granules matched | Stream four arrays from the exact manifest; do not retain full orbits |
| Six ERA5 daily NetCDFs | CDS `reanalysis-era5-single-levels`, hourly, 0.25°, eight variables, GRIB | High-confidence reconstruction | Render monthly requests first; submit only after reviewing the anomalous NEM area |
| Eight MODIS HDFs | `MCD12Q1.061`, 2024, `LC_Type1`, DOI `10.5067/MODIS/MCD12Q1.061` | Exact filenames/product/tiles | Three tiles for the analysis grid, or all eight to reproduce Zarifah's broad mosaic |
| Eight 10 m GeoTIFFs | Impact Observatory/Esri 2024 Annual LULC public COGs | Exact: local byte sizes match the eight public objects | Read COG ranges remotely or download 654,757,564 bytes (0.610 GiB) |
| Malaysia boundary | geoBoundaries gbOpen ADM0 | Reproducible corrected-analysis choice; not claimed as Zarifah's original file | Download the fixed snapshot and boundary ID recorded in `config/study.json` |

Machine-readable evidence is in [`outputs/provenance/`](outputs/provenance/). `local_data_sha256.csv` freezes all 27 files supplied by Zarifah.

## 1. TROPOMI methane

The folder names identify the collection. More decisively, every distinct acquisition timestamp in the XLSX files was compared with the NASA CMR catalogue:

| Season | Spreadsheet rows | Distinct timestamps / matched granules | Processor versions | Mode |
|---|---:|---:|---|---|
| NEM | 13,037 | 128 | 020500 (10), 020600 (118) | OFFL (122), RPRO (6) |
| TRANS1 | 8,447 | 61 | 020600 (61) | OFFL (61) |
| SWM | 4,033 | 101 | 020600 (85), 020701 (16) | OFFL (101) |
| TRANS2 | 1,442 | 34 | 020701 (34) | OFFL (34) |

All 324 timestamps match one granule interval, with at most a one-second boundary difference. The full result, including HTTPS, S3 and OPeNDAP links, is [`tropomi_source_granules.csv`](outputs/provenance/tropomi_source_granules.csv). The 324 full granules are approximately 20.70 GiB as reported by CMR, so retaining them is unnecessary.

The spreadsheet values prove that Zarifah filtered to approximately 99–120°E and 0–8°N and retained QA values 0.9 or 1.0. The original methane variable name was discarded. `methane_mixing_ratio_bias_corrected` with `qa_value > 0.5` is the product-team recommendation and is the workflow default, but this one field cannot be proven from the XLSX files alone.

Regenerate the exact manifest without network access:

```bash
python3 scripts/reconstruct_tropomi_manifest.py
```

## 2. ERA5

The NetCDF metadata says the files were created in R from GRIB. Their eight short names and recovered CDS variables are:

| NetCDF name | CDS variable | Daily operation | Stored units/conversion |
|---|---|---|---|
| `10U` | 10 m u wind | mean | m s-1 |
| `10V` | 10 m v wind | mean | m s-1 |
| `2T` | 2 m temperature | mean | K minus 273.15 = °C |
| `SP` | surface pressure | mean | Pa divided by 100 = hPa |
| `TP` | total precipitation | sum | m multiplied by 1000 = mm |
| `TCC` | total cloud cover | mean | fraction |
| `SWVL1` | volumetric soil water layer 1 | mean | m3 m-3 |
| `BLH` | boundary-layer height | mean | m |

Layer counts and byte-identical overlapping days recover the six calendar chunks recorded in [`era5_reconstruction.csv`](outputs/provenance/era5_reconstruction.csv). Five use CDS area `[10, 95, -1, 120]` (north, west, south, east). `NEM_part1` unusually uses `[10, 92, -1, 180]`; review this before spending bandwidth. The raw hourly uncompressed-value estimate is about 2.08 GiB before GRIB compression.

Important: these files are calendar-month chunks, not the stated monsoon windows. For example, TRANS1 contains 1 March–31 May, while the TROPOMI TRANS1 window is 29 March–16 May. Zarifah's harmonisation script also averages split files equally, giving unequal day counts equal weight. A scientifically corrected rerun should subset daily ERA5 layers to the exact seasonal dates and then average all days together. Preserve a separate “strict legacy” run only if numerical comparison with the student output is required.

The exact CDS job receipt and original preprocessing script are absent. They remain the only way to upgrade this source reconstruction from high confidence to exact provenance.

## 3. MODIS land cover

The embedded metadata proves `MCD12Q1.061`, year 2024, and the IGBP `LC_Type1` layer. Zarifah downloaded:

`h27v08`, `h27v09`, `h28v08`, `h28v09`, `h29v08`, `h29v09`, `h30v08`, `h30v09`.

Only `h27v08`, `h28v08` and `h29v08` intersect the configured 99.5–119.5°E, 0.8–7.5°N grid. The three files total 11.26 MiB; all eight total 29.69 MiB. Use the three-tile route for an efficient rerun. Use all eight only to reproduce the supplied broad 90–132°E, 10°S–10°N mosaic. Exact filenames and the official archive are in [`modis_source_tiles.csv`](outputs/provenance/modis_source_tiles.csv).

## 4. Impact Observatory/Esri annual LULC

The actual tiles are `47M`, `47N`, `48M`, `48N`, `49M`, `49N`, `50M`, `50N`—not the previously guessed N/P set. Their local sizes exactly equal the public S3 objects. URLs, sizes and remote multipart ETags are in [`lulc_source_tiles.csv`](outputs/provenance/lulc_source_tiles.csv).

These are ready-made annual classifications derived from Sentinel-2. Rebuilding them from raw Sentinel-2 scenes would be much larger and would not improve replication of Zarifah's analysis.

## 5. TIDBRepo relationship

TIDBRepo's public database `analysis_ch4_gosat_tropomi_heng_2026` contains a table named `TROPOMI_2024_Whole_Malaysia`. An in-memory comparison with Zarifah's workbooks found:

- 24,477 public TIDBRepo rows and 26,959 workbook rows;
- 20,885 exact coordinate/timestamp matches;
- identical QA values for every matched observation;
- zero identical XCH4 values among the matches;
- median TIDBRepo minus workbook XCH4 of +7.42 ppb and mean difference of +14.58 ppb.

This is strong evidence that both were derived from the same TROPOMI observations but used different methane fields or corrections. The most plausible interpretation is operational/unadjusted XCH4 in the generic TIDBRepo `ch4_ppb` column and bias-corrected XCH4 in Zarifah's workbooks. TIDBRepo also omits the November–December 2023 part of the NEM workbook and continues beyond the workbook's November 2024 end date, so the current public table cannot be the complete direct source.

Use TIDBRepo as a curated comparison/derived source. Use the exact NASA granules as the authoritative procurement source. The optional `scripts/download_tidbrepo.py` command is guarded by `--execute`.

## Remaining provenance requests for Zarifah

Ask only for these if available:

1. the CDS “Show API request” code or job receipts;
2. the script that converted hourly ERA5 GRIB to daily NetCDF;
3. the TROPOMI extraction line naming the XCH4 variable and QA threshold, for final confirmation of the strongly supported bias-corrected field;
4. any Malaysia administrative-boundary file used in her original result, if an exact legacy mask comparison is required.

Zarifah's latest `Random Forest Training.R` establishes that the two previously missing CSV files were derived by harmonisation rather than downloaded. Its Random-Forest intent is preserved, while the corrected implementation replaces local paths and random row splitting with a configured, spatially validated and uncertainty-aware workflow documented in [`GAP_FILLING.md`](GAP_FILLING.md).

Everything else needed to recreate procurement and the corrected analysis is now recorded locally.

## Official references

- [NASA CMR collection record for `C2087216530-GES_DISC`](https://cmr.earthdata.nasa.gov/search/concepts/C2087216530-GES_DISC.html)
- [TROPOMI methane product readme and quality guidance](https://sentinels.copernicus.eu/documents/d/sentinel/s5p-mpc-sron-prf-ch4_v02-06-00_2-5_20231106_signed)
- [CDS API setup](https://cds.climate.copernicus.eu/en/how-to-api)
- [NASA Earthdata Search guide, including MCD12Q1 V6.1](https://earthdata.nasa.gov/s3fs-public/2024-08/Getting_Started_with_Earthdata_Search.pdf)
- [LAADS MCD12Q1 collection 61 archive](https://ladsweb.modaps.eosdis.nasa.gov/archive/allData/61/MCD12Q1)
- [Impact Observatory annual LULC in the AWS Open Data Registry](https://registry.opendata.aws/io-lulc/)
- [geoBoundaries API](https://www.geoboundaries.org/api.html)
