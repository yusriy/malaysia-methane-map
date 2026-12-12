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
files <- sort(list.files(cfg$paths$processed, pattern = "\\.tif$", full.names = TRUE))
if (!length(files)) stop("No outputs found in ", cfg$paths$processed)

check_one <- function(file) {
  raster <- terra::rast(file)
  same_geometry <- terra::compareGeom(raster[[1]], expected, stopOnError = FALSE)
  finite_cells <- terra::global(!is.na(raster), "sum", na.rm = TRUE)
  data.frame(
    file = basename(file), layers = terra::nlyr(raster), rows = terra::nrow(raster),
    columns = terra::ncol(raster), geometry_ok = same_geometry,
    non_missing_min = min(finite_cells[, 1]), non_missing_max = max(finite_cells[, 1])
  )
}
report <- do.call(rbind, lapply(files, check_one))
dir.create(cfg$paths$outputs, recursive = TRUE, showWarnings = FALSE)
write.csv(report, file.path(cfg$paths$outputs, "validation_report.csv"), row.names = FALSE)
print(report, row.names = FALSE)
if (!all(report$geometry_ok)) stop("At least one output does not match the master grid")
