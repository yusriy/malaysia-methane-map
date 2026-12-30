#!/usr/bin/env Rscript

# Harmonise TROPOMI, ERA5 and two land-cover products to the configured grid.
# Usage: Rscript r/02_harmonize.R config/study.json [all|tropomi|era5|modis|lulc]

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args) >= 1) args[[1]] else "config/study.json"
component <- if (length(args) >= 2) tolower(args[[2]]) else "all"
valid_components <- c("all", "tropomi", "era5", "modis", "lulc")
if (!component %in% valid_components) stop("Component must be one of: ", paste(valid_components, collapse = ", "))
for (pkg in c("jsonlite", "terra")) {
  if (!requireNamespace(pkg, quietly = TRUE)) stop("Install R package: ", pkg)
}
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
run_component <- function(name) identical(component, "all") || identical(component, name)

dir.create(cfg$paths$processed, recursive = TRUE, showWarnings = FALSE)
dir.create(cfg$paths$temp, recursive = TRUE, showWarnings = FALSE)
terra::terraOptions(tempdir = cfg$paths$temp, memfrac = 0.6, progress = 1)

bbox <- cfg$study$bbox
resolution <- cfg$study$grid_resolution_degrees
master_grid <- terra::rast(
  xmin = bbox$west, xmax = bbox$east,
  ymin = bbox$south, ymax = bbox$north,
  resolution = resolution, crs = cfg$study$crs
)
boundary_file <- cfg$boundary$local_file
if (!file.exists(boundary_file)) stop("Missing Malaysia boundary: ", boundary_file, "; run make download-boundary")
malaysia <- terra::vect(boundary_file)
malaysia <- terra::project(malaysia, terra::crs(master_grid))
malaysia_mask <- terra::rasterize(malaysia, master_grid, field = 1, background = NA)
names(malaysia_mask) <- "Malaysia_ADM0_mask"
terra::writeRaster(
  malaysia_mask, file.path(cfg$paths$processed, "Malaysia_005deg_mask.tif"),
  overwrite = TRUE, datatype = "INT1U",
  gdal = c("COMPRESS=DEFLATE", "TILED=YES")
)
mask_malaysia <- function(x) terra::mask(x, malaysia_mask)
season_names <- vapply(cfg$study$seasons, `[[`, "", "name")
write_opts <- list(
  datatype = "FLT4S",
  gdal = c("COMPRESS=DEFLATE", "PREDICTOR=3", "TILED=YES", "BIGTIFF=IF_SAFER")
)

if (run_component("tropomi")) {
  message("[TROPOMI] Rasterising filtered observations")
  tropomi_dir <- file.path(cfg$paths$interim, "tropomi_csv")
  for (season in season_names) {
    source <- file.path(tropomi_dir, paste0("TROPOMI_XCH4_", season, "_Malaysia_Only.csv"))
    if (!file.exists(source)) stop("Missing TROPOMI CSV: ", source)
    values <- read.csv(source)
    required <- c("lon", "lat", "xch4_ppb")
    if (!all(required %in% names(values))) stop("Required columns missing in ", source)
    points <- terra::vect(values, geom = c("lon", "lat"), crs = cfg$study$crs)
    layer <- terra::rasterize(points, master_grid, field = "xch4_ppb", fun = mean, na.rm = TRUE)
    layer <- mask_malaysia(layer)
    names(layer) <- paste0("XCH4_", season)
    terra::writeRaster(
      layer, file.path(cfg$paths$processed, paste0("TROPOMI_005deg_", season, ".tif")),
      overwrite = TRUE, wopt = write_opts
    )
  }
}

read_variable <- function(file, variable) {
  tryCatch(terra::rast(file, subds = variable), error = function(error) NULL)
}

if (run_component("era5")) {
  message("[ERA5] Computing exact-date, day-weighted seasonal means")
  era5_root <- file.path(cfg$paths$interim, "era5_daily", cfg$processing$mode)
  files <- sort(list.files(era5_root, pattern = "\\.nc$", recursive = TRUE, full.names = TRUE))
  if (!length(files)) stop("No date-bearing ERA5 daily NetCDF files found in ", era5_root)
  variables <- names(cfg$era5$cfgrib_variable_map)
  for (season in cfg$study$seasons) {
    start <- as.Date(season$start)
    end <- as.Date(season$end_exclusive)
    season_layers <- lapply(variables, function(variable) {
      parts <- Filter(Negate(is.null), lapply(files, read_variable, variable = variable))
      if (!length(parts)) stop("ERA5 variable not found: ", variable)
      all_days <- do.call(c, parts)
      dates <- as.Date(terra::time(all_days))
      if (anyNA(dates)) stop("Missing ERA5 time coordinates for ", variable)
      selected <- which(dates >= start & dates < end)
      if (!length(selected)) stop("No ERA5 days for ", variable, " in ", season$name)
      if (isTRUE(cfg$processing$deduplicate_era5_dates)) {
        selected <- selected[!duplicated(dates[selected])]
      }
      daily <- all_days[[selected]]
      seasonal_mean <- terra::mean(daily, na.rm = TRUE)
      if (!nzchar(terra::crs(seasonal_mean))) terra::crs(seasonal_mean) <- cfg$study$crs
      aligned <- mask_malaysia(terra::resample(seasonal_mean, master_grid, method = "bilinear"))
      names(aligned) <- paste0(variable, "_", season$name)
      aligned
    })
    stack <- terra::rast(season_layers)
    terra::writeRaster(
      stack, file.path(cfg$paths$processed, paste0("ERA5_005deg_", season$name, ".tif")),
      overwrite = TRUE, wopt = write_opts
    )
  }
}

fractional_cover <- function(sources, classes, prefix, subdataset = NULL) {
  aoi <- terra::as.polygons(terra::ext(master_grid), crs = terra::crs(master_grid))
  output <- lapply(names(classes), function(class_name) {
    projected_tiles <- lapply(sources, function(source) {
      raster <- if (is.null(subdataset)) terra::rast(source) else terra::rast(source, subds = subdataset)
      local_aoi <- terra::project(aoi, terra::crs(raster))
      raster <- tryCatch(
        terra::crop(raster, local_aoi, snap = "out"),
        error = function(error) NULL
      )
      if (is.null(raster)) return(NULL)
      codes <- classes[[class_name]]
      class_test <- raster == codes[[1]]
      if (length(codes) > 1) {
        for (code in codes[-1]) class_test <- class_test | (raster == code)
      }
      mask <- terra::ifel(class_test, 1, 0)
      terra::project(mask, master_grid, method = "average")
    })
    projected_tiles <- Filter(Negate(is.null), projected_tiles)
    if (!length(projected_tiles)) stop("No source tile overlaps the analysis grid for class ", class_name)
    merged <- if (length(projected_tiles) == 1) {
      projected_tiles[[1]]
    } else {
      terra::mosaic(terra::sprc(projected_tiles), fun = "mean")
    }
    names(merged) <- paste0(prefix, class_name)
    merged
  })
  terra::rast(output)
}

land_classes <- list(
  forest = c(1, 2, 3, 4, 5), shrub_grass = c(6, 7, 8, 9, 10),
  wetland = 11, cropland = c(12, 14), urban = 13,
  barren = c(15, 16), water = 17
)

if (run_component("modis")) {
  message("[MODIS] Aggregating MCD12Q1 fractional cover")
  modis_files <- sort(list.files(file.path(cfg$paths$raw, "modis"), pattern = "\\.hdf$", full.names = TRUE))
  if (!length(modis_files)) stop("No MODIS HDF files found")
  modis <- mask_malaysia(fractional_cover(modis_files, land_classes, "MODIS_frac_", cfg$modis$subdataset))
  terra::writeRaster(
    modis, file.path(cfg$paths$processed, "MODIS_005deg_Fractional_LULC.tif"),
    overwrite = TRUE, wopt = write_opts
  )
}

if (run_component("lulc")) {
  message("[Annual LULC] Aggregating 10 m fractional cover")
  lulc_classes <- list(
    water = 1, forest = 2, wetland = 4, cropland = 5,
    urban = 7, barren = 8, shrub_grass = 11
  )
  lulc_files <- sort(list.files(file.path(cfg$paths$raw, "sentinel2_lulc"), pattern = "_2024\\.tif$", full.names = TRUE))
  if (!length(lulc_files) && identical(cfg$sentinel2_lulc$access_mode, "remote_cog")) {
    lulc_files <- vapply(
      cfg$sentinel2_lulc$tile_ids,
      function(tile) paste0("/vsicurl/", cfg$sentinel2_lulc$base_url, "/", tile, "_", cfg$sentinel2_lulc$year, ".tif"),
      ""
    )
  }
  if (!length(lulc_files)) stop("No 2024 annual LULC GeoTIFF files found")
  lulc <- mask_malaysia(fractional_cover(lulc_files, lulc_classes, "LULC10_frac_"))
  terra::writeRaster(
    lulc, file.path(cfg$paths$processed, "AnnualLULC10m_005deg_Fractional_LULC.tif"),
    overwrite = TRUE, wopt = write_opts
  )
}

cat("Completed component:", component, "\n")
cat("Master grid:", terra::nrow(master_grid), "rows x", terra::ncol(master_grid), "columns\n")
