# Data directory

No research data are committed to Git. The acquisition scripts populate this directory only after an explicit `--execute` flag.

```text
data/
├── raw/
│   ├── tropomi/                 optional complete S5P orbit files
│   ├── era5_hourly/<MODE>/<CHUNK>/ monthly ERA5 GRIB files
│   ├── modis/                   MCD12Q1.061 HDF tiles
│   └── sentinel2_lulc/          Impact Observatory annual COGs
├── interim/
│   ├── tropomi_csv/             filtered point observations
│   └── era5_daily/<MODE>/<CHUNK>/ daily NetCDF files
└── processed/                   harmonised 0.05-degree GeoTIFFs
```

The original files supplied by Zarifah are intentionally excluded by `.gitignore`. Their paths, sizes and SHA-256 hashes are preserved in `outputs/provenance/local_data_sha256.csv`.

Inspect local acquisition completeness without contacting any provider:

```bash
make acquisition-status
```

After all expected inputs are present, `make acquisition-manifest` writes the
Git-safe verification record `outputs/provenance/acquired_files_sha256.csv`.

Do not redistribute NASA, ECMWF, or derived third-party data merely because it is present locally. Follow each provider's licence and citation requirements.
