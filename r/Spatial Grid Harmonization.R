# ==============================================================================
# PHASE 2: SPATIAL GRID HARMONIZATION & RESAMPLING (0.05° MASTER GRID, EPSG:4326)
# ==============================================================================
# Inputs:
#   - Filtered TROPOMI XCH4 CSVs (4 seasons: NEM, TRANS1, SWM, TRANS2)
#   - ERA5 Daily Meteorological NetCDFs (4 seasons)
#   - MODIS MCD12Q1 2024 Land Cover (8 raw .hdf tiles covering Malaysia)
#   - Sentinel-2 2024 10m LULC (8 GeoTIFF tiles spanning UTM Zones 47N–50N)
# Outputs (saved to Phase 2 - Harmonized Grids):
#   - TROPOMI_005deg_<SEASON>.tif (4 files)
#   - ERA5_005deg_<SEASON>.tif (4 files)
#   - MODIS_005deg_Fractional_LULC.tif (7 fractional cover bands)
#   - Sentinel2_005deg_Fractional_LULC.tif (7 fractional cover bands)
# ==============================================================================

library(terra)
library(dplyr)

# ------------------------------------------------------------------------------
# 1. DEFINE INPUT & OUTPUT DIRECTORIES
# ------------------------------------------------------------------------------
base_dir       <- "C:/Users/ifahl/OneDrive - Universiti Sains Malaysia/Documents/FYP/Phase 1 - Data Acquisition"
era5_daily_dir <- file.path(base_dir, "ERA5 Data/Daily_Output_v2")
modis_dir      <- file.path(base_dir, "MCD12Q1_061-20261108_160304")
s2_dir         <- file.path(base_dir, "Sentinel-2 LULC 2024")

tropomi_files <- list(
  NEM    = file.path(base_dir, "S5P_L2__CH4____HiR_2-20231111-20240328 (NEM2024 FINAL)/NEM_2024_Maps/TROPOMI_XCH4_NEM_2024_Malaysia_Only.csv"),
  TRANS1 = file.path(base_dir, "S5P_L2__CH4____HiR_2-20240329-20240516 (TRANS1 2024 FINAL)/TRANS1_2024_Maps/TROPOMI_XCH4_TRANS1_2024_Malaysia_Only.csv"),
  SWM    = file.path(base_dir, "S5P_L2__CH4____HiR_2-20240517-20240923 (SWM2024 FINAL)/SWM_2024_Maps/TROPOMI_XCH4_SWM_2024_Malaysia_Only.csv"),
  TRANS2 = file.path(base_dir, "S5P_L2__CH4____HiR_2-20240924-20241104 (TRANS2 2024 FINAL)/TRANS2_2024_Maps/TROPOMI_XCH4_TRANS2_2024_Malaysia_Only.csv")
)

out_dir <- file.path(dirname(base_dir), "Phase 2 - Harmonized Grids")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

# ------------------------------------------------------------------------------
# 2. CREATE MASTER 0.05° TARGET GRID FOR MALAYSIA (EPSG:4326)
# ------------------------------------------------------------------------------
master_grid <- rast(
  xmin = 99.5, xmax = 119.5,
  ymin = 0.8,  ymax = 7.5,
  resolution = 0.05,
  crs = "EPSG:4326"
)

# ------------------------------------------------------------------------------
# 3. RASTERIZE TROPOMI XCH4 CSVs TO 0.05° GRID
# ------------------------------------------------------------------------------
tropomi_rasters <- list()

for (season in names(tropomi_files)) {
  df  <- read.csv(tropomi_files[[season]])
  pts <- vect(df, geom = c("lon", "lat"), crs = "EPSG:4326")
  
  r_xch4 <- rasterize(pts, master_grid, field = "xch4_ppb", fun = mean, na.rm = TRUE)
  names(r_xch4) <- paste0("XCH4_", season)
  
  tropomi_rasters[[season]] <- r_xch4
  writeRaster(r_xch4, file.path(out_dir, paste0("TROPOMI_005deg_", season, ".tif")), overwrite = TRUE)
}
cat("[1/4] TROPOMI rasterization complete.\n")

# ------------------------------------------------------------------------------
# 4. RESAMPLE ERA5 DAILY NETCDFs BY SEASON (BILINEAR INTERPOLATION)
# ------------------------------------------------------------------------------
era5_season_files <- list(
  NEM    = file.path(era5_daily_dir, c("ERA5 Data NEM2024_DAILY.nc", "ERA5 Data NEM2024 2_DAILY.nc")),
  TRANS1 = file.path(era5_daily_dir, "ERA5 Data TRANS2024 Phase 1 _DAILY.nc"),
  SWM    = file.path(era5_daily_dir, c("ERA5 Data SWM2024_DAILY.nc", "ERA5 Data SWM2024 2_DAILY.nc")),
  TRANS2 = file.path(era5_daily_dir, "ERA5 Data TRANS2024 Phase 2_DAILY.nc")
)

for (season in names(era5_season_files)) {
  files <- era5_season_files[[season]]
  vars  <- varnames(rast(files[1]))
  
  season_var_means <- list()
  for (v in vars) {
    aligned_parts <- lapply(files, function(f) {
      r_part <- rast(f, subds = v)
      r_part_mean <- mean(r_part, na.rm = TRUE)
      if (crs(r_part_mean) == "") crs(r_part_mean) <- "EPSG:4326"
      resample(r_part_mean, master_grid, method = "bilinear")
    })
    
    r_aligned <- if (length(aligned_parts) > 1) mean(rast(aligned_parts), na.rm = TRUE) else aligned_parts[[1]]
    names(r_aligned) <- paste0(v, "_", season)
    season_var_means[[v]] <- r_aligned
  }
  
  era5_season_stack <- rast(season_var_means)
  writeRaster(era5_season_stack, file.path(out_dir, paste0("ERA5_005deg_", season, ".tif")), overwrite = TRUE)
}
cat("[2/4] ERA5 seasonal alignment complete.\n")

# ------------------------------------------------------------------------------
# 5. AGGREGATE MODIS MCD12Q1 (8 .HDF TILES, 500m) TO FRACTIONAL COVER (0.05°)
# ------------------------------------------------------------------------------
hdf_files <- list.files(modis_dir, pattern = "\\.hdf$", full.names = TRUE)

tile_list <- lapply(hdf_files, function(f) {
  r_sub <- rast(f, subds = 1)  # Subdataset 1 = LC_Type1 (IGBP Land Cover)
  project(r_sub, "EPSG:4326", method = "near")
})

modis_full_mosaic <- do.call(mosaic, c(tile_list, list(fun = "first")))
modis_cropped     <- crop(modis_full_mosaic, ext(master_grid))

modis_classes <- list(
  forest      = c(1, 2, 3, 4, 5),
  shrub_grass = c(6, 7, 8, 9, 10),
  wetland     = c(11),
  cropland    = c(12, 14),
  urban       = c(13),
  barren      = c(15, 16),
  water       = c(17)
)

modis_frac_list <- list()
for (cname in names(modis_classes)) {
  b_mask <- ifel(modis_cropped %in% modis_classes[[cname]], 1, 0)
  frac_r <- resample(b_mask, master_grid, method = "average")
  names(frac_r) <- paste0("MODIS_frac_", cname)
  modis_frac_list[[cname]] <- frac_r
}

modis_frac <- rast(modis_frac_list)
writeRaster(modis_frac, file.path(out_dir, "MODIS_005deg_Fractional_LULC.tif"), overwrite = TRUE)
cat("[3/4] MODIS fractional cover complete.\n")

# ------------------------------------------------------------------------------
# 6. AGGREGATE SENTINEL-2 LULC (8 TILES, 10m) TO FRACTIONAL COVER (0.05°)
# ------------------------------------------------------------------------------
s2_files <- list.files(s2_dir, pattern = "^[0-9]{2}[MN]_20240101-20241231\\.tif$", full.names = TRUE)

# ESRI 10m Annual Land Cover codes
s2_classes <- list(
  water       = c(1),
  forest      = c(2),
  wetland     = c(4),
  cropland    = c(5),
  urban       = c(7),
  barren      = c(8),
  shrub_grass = c(11)
)

s2_frac_list <- list()
for (cname in names(s2_classes)) {
  tile_fracs <- lapply(s2_files, function(f) {
    r <- rast(f)
    b_mask <- ifel(r %in% s2_classes[[cname]], 1, 0)
    project(b_mask, master_grid, method = "average")
  })
  
  merged_frac <- merge(sprc(tile_fracs))
  names(merged_frac) <- paste0("S2_frac_", cname)
  s2_frac_list[[cname]] <- merged_frac
}

s2_frac <- rast(s2_frac_list)
writeRaster(s2_frac, file.path(out_dir, "Sentinel2_005deg_Fractional_LULC.tif"), overwrite = TRUE)
cat("[4/4] Sentinel-2 fractional cover complete.\n")

# ------------------------------------------------------------------------------
# 7. VERIFICATION SUMMARY
# ------------------------------------------------------------------------------
cat("\n--- PHASE 2 GRID ALIGNMENT VERIFICATION ---\n")
cat("Master Grid Dim (nrow, ncol):", dim(master_grid)[1:2], "\n")
cat("TROPOMI NEM Dim:             ", dim(tropomi_rasters$NEM)[1:2], "\n")
cat("MODIS Frac Dim:              ", dim(modis_frac)[1:2], "\n")
cat("Sentinel-2 Frac Dim:         ", dim(s2_frac)[1:2], "\n")
cat("MODIS Fraction Sum Range:    ", minmax(sum(modis_frac, na.rm = TRUE)), "\n")
cat("Sentinel-2 Fraction Sum Range:", minmax(sum(s2_frac, na.rm = TRUE)), "\n")