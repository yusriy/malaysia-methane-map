#!/usr/bin/env Rscript
# Offline daily harmonisation from authoritative TROPOMI CSVs and dated ERA5.
args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args)) args[1] else "config/study.json"
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
if (cfg$processing$mode != "corrected") stop("Daily workflow requires corrected acquisition mode")
calendar <- daily_calendar(cfg); paths <- daily_paths(cfg)
for (d in c(paths$inputs, paths$reports, cfg$paths$temp)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
terra::terraOptions(tempdir = cfg$paths$temp, memfrac = 0.5, progress = 0)
static <- daily_static(cfg)
csv_files <- file.path(cfg$paths$interim, "tropomi_csv",
  paste0("TROPOMI_XCH4_", vapply(cfg$study$seasons, `[[`, "", "name"), "_Malaysia_Only.csv"))
era_files <- sort(list.files(file.path(cfg$paths$interim, "era5_daily", "corrected"), "\\.nc$", recursive = TRUE, full.names = TRUE))
if (!length(era_files)) stop("Run make prepare-era5 first")
receipt <- daily_receipt(cfg, c(csv_files, era_files, static$paths,
  "r/daily_common.R", "r/07_prepare_daily.R", "scripts/prepare_era5_daily.py",
  "outputs/provenance/tropomi_source_granules.csv"))
receipt_path <- file.path(paths$inputs, "receipt.rds")
expected <- file.path(paths$inputs, paste0(calendar$date, ".tif"))
if (file.exists(receipt_path) && identical(readRDS(receipt_path), receipt) &&
    all(file.exists(expected)) && file.exists(file.path(paths$inputs, "observed_training.rds"))) {
  cat("Daily inputs already complete and unchanged:", nrow(calendar), "days\n"); quit(status = 0)
}
# A partial run must never retain a successful completion receipt.
if (file.exists(receipt_path)) unlink(receipt_path)
observations <- do.call(rbind, lapply(csv_files, function(f) {
  d <- read.csv(daily_require(f))
  required <- c("lon", "lat", "xch4_ppb", "qa_value", "acquisition_date", "source_file")
  if (!all(required %in% names(d))) stop("Authoritative CSV required (not a supplied-workbook import): ", f)
  d[required]
}))
if (anyDuplicated(observations[c("source_file", "lon", "lat")])) stop("Duplicate TROPOMI source pixels")
manifest <- read.csv("outputs/provenance/tropomi_source_granules.csv")
if (any(!observations$source_file %in% manifest$producer_granule_id)) stop("TROPOMI source not in frozen manifest")
if (!setequal(observations$source_file, manifest$producer_granule_id)) stop("TROPOMI CSV set is incomplete relative to the frozen source manifest")
if (any(!observations$acquisition_date %in% calendar$date)) stop("TROPOMI dates outside study windows")
if (any(!is.finite(observations$qa_value) | observations$qa_value <= cfg$tropomi$qa_min_exclusive)) stop("TROPOMI QA mismatch")
if (any(!is.finite(as.matrix(observations[c("lon", "lat", "xch4_ppb")])))) stop("Nonfinite source pixels")
observations$cell <- terra::cellFromXY(static$mask, observations[c("lon", "lat")])
observations <- observations[observations$cell %in% static$cells, , drop = FALSE]

variables <- names(cfg$era5$cfgrib_variable_map)
aliases <- setNames(variables, variables); aliases[c("10U", "10V", "2T")] <- c("U10", "V10", "T2M")
era <- list()
for (v in variables) {
  parts <- lapply(era_files, function(f) terra::rast(f, subds = v))
  r <- do.call(c, parts); dates <- as.character(as.Date(terra::time(r)))
  if (anyNA(dates) || any(!nzchar(vapply(parts, terra::crs, "")))) stop("Missing ERA5 dates or CRS: ", v)
  # A conflicting duplicate cannot be silently selected.
  for (date in unique(dates[duplicated(dates)])) {
    idx <- which(dates == date)
    a <- terra::values(r[[idx[1]]])
    for (j in idx[-1]) if (!isTRUE(all.equal(a, terra::values(r[[j]]), tolerance = 1e-6))) stop("Conflicting ERA5 date: ", date)
  }
  indices <- match(calendar$date, dates)
  if (anyNA(indices)) stop("ERA5 days missing for ", v, ": ", paste(calendar$date[is.na(indices)], collapse = ", "))
  era[[v]] <- r[[indices]]
}

training <- list(); reports <- list()
for (i in seq_len(nrow(calendar))) {
  date <- calendar$date[i]; obs <- observations[observations$acquisition_date == date, , drop = FALSE]
  daily_mean <- rep(NA_real_, length(static$cells)); counts <- integer(length(static$cells))
  if (nrow(obs)) {
    means <- tapply(obs$xch4_ppb, obs$cell, mean); n <- table(obs$cell)
    daily_mean[match(names(means), static$cells)] <- as.numeric(means)
    counts[match(names(n), static$cells)] <- as.integer(n)
  }
  aligned <- lapply(variables, function(v) {
    r <- era[[v]][[i]]
    # Exactly one interpolation from the native daily ERA5 grid to the fixed grid.
    out <- terra::project(r, static$mask, method = "bilinear")
    terra::values(out, mat = FALSE)[static$cells]
  })
  weather <- as.data.frame(setNames(aligned, unname(aliases[variables])))
  if (any(!is.finite(as.matrix(weather)))) stop("Incomplete daily ERA5 coverage on ", date)
  values <- cbind(xch4_observed_ppb = daily_mean, observation_count = counts, weather)
  daily_write_grid(static$mask, static$cells, values, expected[i])
  has_obs <- is.finite(daily_mean)
  training[[i]] <- cbind(static$table[has_obs, , drop = FALSE],
    data.frame(date = rep(date, sum(has_obs)), season = rep(calendar$season[i], sum(has_obs))),
    values[has_obs, , drop = FALSE])
  reports[[i]] <- data.frame(date = date, season = calendar$season[i], Malaysia_cells = length(static$cells),
    source_pixels_inside_Malaysia = nrow(obs), observed_cells = sum(has_obs),
    observed_pct = 100*mean(has_obs), has_Malaysia_observations = any(has_obs))
  if (i %% 30 == 0 || i == nrow(calendar)) cat("Prepared", i, "/", nrow(calendar), "days\n")
}
observed <- do.call(rbind, training)
if (anyDuplicated(observed[c("cell", "date")])) stop("Duplicate cell-day training rows")
daily_atomic_rds(observed, file.path(paths$inputs, "observed_training.rds"))
daily_atomic_csv(do.call(rbind, reports), file.path(paths$reports, "daily_input_coverage.csv"))
daily_atomic_csv(receipt$files, file.path(paths$reports, "input_fingerprints.csv"))
jsonlite::write_json(cfg, file.path(paths$reports, "study_config_snapshot.json"), auto_unbox = TRUE, pretty = TRUE)
daily_atomic_rds(receipt, receipt_path)
cat("Prepared", nrow(observed), "observed cell-days on", nrow(calendar), "calendar days.\n")
