#!/usr/bin/env Rscript

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args)) args[[1]] else "config/study.json"
for (pkg in c("jsonlite", "terra")) {
  if (!requireNamespace(pkg, quietly = TRUE)) stop("Install R package: ", pkg)
}
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
b <- cfg$study$bbox
expected <- terra::rast(
  xmin = b$west, xmax = b$east, ymin = b$south, ymax = b$north,
  resolution = cfg$study$grid_resolution_degrees, crs = cfg$study$crs
)
files <- sort(list.files(cfg$paths$processed, pattern = "\\.tif$", full.names = TRUE, recursive = TRUE))
if (!length(files)) stop("No outputs found in ", cfg$paths$processed)
processed_root <- normalizePath(cfg$paths$processed)
mask_path <- file.path(cfg$paths$processed, "Malaysia_005deg_mask.tif")
expected_malaysia_cells <- if (file.exists(mask_path)) {
  terra::global(!is.na(terra::rast(mask_path)), "sum", na.rm = TRUE)[1, 1]
} else {
  NA_real_
}

check_one <- function(file) {
  raster <- terra::rast(file)
  same_geometry <- terra::compareGeom(raster[[1]], expected, stopOnError = FALSE)
  finite_cells <- terra::global(!is.na(raster), "sum", na.rm = TRUE)
  relative <- substring(normalizePath(file), nchar(processed_root) + 2)
  gapfilled <- grepl("TROPOMI_GapFilled", basename(file), fixed = TRUE)
  gapfill_bands_ok <- NA
  gapfill_complete <- NA
  quantiles_ordered <- NA
  source_codes_ok <- NA
  if (gapfilled) {
    expected_bands <- c(
      "XCH4_gapfilled_ppb", "RF_prediction_ppb", "RF_p10_ppb", "RF_p90_ppb",
      "RF_interval_width_ppb", "data_source_code", "extrapolation_flag"
    )
    gapfill_bands_ok <- identical(names(raster), expected_bands)
    gapfill_complete <- is.na(expected_malaysia_cells) || all(finite_cells[, 1] == expected_malaysia_cells)
    quantiles_ordered <- terra::global(raster$RF_p90_ppb >= raster$RF_p10_ppb, "min", na.rm = TRUE)[1, 1] == 1
    codes <- unique(terra::values(raster$data_source_code, mat = FALSE, na.rm = TRUE))
    source_codes_ok <- length(codes) > 0 && all(codes %in% c(1, 2))
  }
  data.frame(
    file = relative, layers = terra::nlyr(raster), rows = terra::nrow(raster),
    columns = terra::ncol(raster), geometry_ok = same_geometry,
    non_missing_min = min(finite_cells[, 1]), non_missing_max = max(finite_cells[, 1]),
    gapfill_bands_ok = gapfill_bands_ok, gapfill_complete = gapfill_complete,
    quantiles_ordered = quantiles_ordered, source_codes_ok = source_codes_ok
  )
}
report <- do.call(rbind, lapply(files, check_one))
dir.create(cfg$paths$outputs, recursive = TRUE, showWarnings = FALSE)
write.csv(report, file.path(cfg$paths$outputs, "validation_report.csv"), row.names = FALSE)
print(report, row.names = FALSE)
if (!all(report$geometry_ok)) stop("At least one output does not match the master grid")
gapfill_rows <- grepl("TROPOMI_GapFilled", report$file, fixed = TRUE)
if (any(gapfill_rows)) {
  checks <- report[gapfill_rows, c("gapfill_bands_ok", "gapfill_complete", "quantiles_ordered", "source_codes_ok")]
  if (!all(as.matrix(checks))) stop("At least one gap-filled output failed its scientific integrity checks")
}
