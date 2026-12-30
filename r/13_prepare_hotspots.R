#!/usr/bin/env Rscript
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg_file <- if (length(args)) args[1] else "config/study.json"
cfg <- jsonlite::fromJSON(cfg_file, simplifyVector = FALSE)
settings <- jsonlite::fromJSON("config/hotspots.json")
paths <- daily_paths(cfg); calendar <- daily_calendar(cfg); static <- daily_static(cfg)
out <- file.path(cfg$paths$outputs, "hotspots")
dir.create(out, recursive = TRUE, showWarnings = FALSE)
period_receipt <- readRDS(daily_require(file.path(cfg$paths$outputs, "study_period", "receipt.rds")))
if (!identical(period_receipt, daily_receipt(cfg, period_receipt$files$path))) stop("Run make study-period-map: its input/code receipt is stale")
period_path <- daily_require(file.path(cfg$paths$processed, "study_period", "malaysia_study_period_mean.tif"))
r <- terra::rast(period_path); daily_same_grid(static$mask, r, "study-period methane")
period <- as.data.frame(terra::values(r))[static$cells, , drop = FALSE]
if (any(!is.finite(period$XCH4_study_mean_ppb)) || any(period$contributing_day_count != nrow(calendar))) stop("Incomplete study-period map")
weather <- c("T2M", "BLH", "SP", "SWVL1", "TCC", "TP")
files <- daily_require(file.path(paths$inputs, paste0(calendar$date, ".tif")))
wind_file <- daily_require(file.path(cfg$paths$interim, "era5_wind_speed", "corrected", "study_daily_wind_speed.nc"))
wind_receipt <- daily_require(file.path(dirname(wind_file), "receipt.json"))
wind <- terra::rast(wind_file, subds = "WS10")
wind_dates <- as.character(as.Date(terra::time(wind)))
wind_index <- match(calendar$date, wind_dates)
if (anyDuplicated(wind_dates) || anyNA(wind_index) || !nzchar(terra::crs(wind))) stop("Invalid scalar wind-speed dates or CRS")
observed_file <- daily_require(file.path(paths$inputs, "observed_training.rds"))
observed <- readRDS(observed_file); observed$WS10 <- NA_real_
observed_cell_index <- match(observed$cell, static$cells)
stopifnot(!anyNA(observed_cell_index))
total <- matrix(0, length(static$cells), length(weather), dimnames = list(NULL, weather))
wind_total <- numeric(length(static$cells))
for (i in seq_along(files)) {
  file <- files[i]
  d <- terra::rast(file); daily_same_grid(static$mask, d, file)
  x <- terra::values(d[[weather]])[static$cells, , drop = FALSE]
  if (any(!is.finite(x))) stop("Missing daily weather: ", file)
  total <- total + x
  aligned_wind <- terra::project(wind[[wind_index[i]]], static$mask, method = "bilinear")
  speed <- terra::values(aligned_wind, mat = FALSE)[static$cells]
  if (any(!is.finite(speed)) || any(speed < 0)) stop("Invalid scalar wind speed on ", calendar$date[i])
  wind_total <- wind_total + speed
  rows <- which(observed$date == calendar$date[i])
  observed$WS10[rows] <- speed[observed_cell_index[rows]]
}
cells <- cbind(static$table, period, as.data.frame(total / nrow(calendar)))
cells$WS10 <- wind_total / nrow(calendar)
cells$area_km2 <- terra::values(terra::cellSize(static$mask, unit = "km"), mat = FALSE)[static$cells]
cells$region <- ifelse(cells$x < settings$region_split_longitude, "Peninsular", "Borneo")
cells$block <- paste(cells$region,
  floor((cells$x - cfg$study$bbox$west) / settings$bootstrap_block_degrees),
  floor((cells$y - cfg$study$bbox$south) / settings$bootstrap_block_degrees), sep = "_")
daily_atomic_csv(cells, file.path(out, "input_cells.csv"))
idx <- match(observed$cell, cells$cell)
stopifnot(!anyNA(idx), !anyDuplicated(observed[c("cell", "date")]), all(observed$date %in% calendar$date))
stopifnot(all(is.finite(observed$WS10)))
observed$U10 <- NULL; observed$V10 <- NULL
observed$region <- cells$region[idx]; observed$block <- cells$block[idx]
daily_atomic_csv(observed, file.path(out, "input_observed_cell_days.csv"))
receipt <- daily_receipt(cfg, c(period_path, files, static$paths, observed_file, wind_file, wind_receipt,
  "scripts/prepare_hotspot_wind.py",
  "config/hotspots.json", cfg_file, "r/13_prepare_hotspots.R", "r/daily_common.R"))
daily_atomic_rds(receipt, file.path(out, "input_receipt.rds"))
daily_atomic_csv(receipt$files, file.path(out, "input_fingerprints.csv"))
cat("Prepared", nrow(cells), "cells and", nrow(observed), "observed cell-days;", length(unique(cells$block)), "spatial resampling blocks.\n")
