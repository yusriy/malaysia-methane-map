#!/usr/bin/env Rscript
# Compare reconstructions on identical grids and temporal windows, never silently
# resample a reference. Optional CSV references are independent of production.
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if (length(args)) args[1] else "config/study.json", simplifyVector = FALSE)
paths <- daily_paths(cfg); calendar <- daily_calendar(cfg); static <- daily_static(cfg)
seasons <- vapply(cfg$study$seasons, `[[`, "", "name")
references <- do.call(rbind, lapply(cfg$study$seasons, function(s) {
  data.frame(label = "existing_seasonal_first_workflow", scope = "seasonal", date = "", season = s$name,
    start = s$start, end_exclusive = s$end_exclusive,
    path = file.path(cfg$paths$processed, "gapfilled", paste0("TROPOMI_GapFilled_005deg_", s$name, ".tif")),
    band = "XCH4_gapfilled_ppb", units = "ppb")
}))
if (length(args) >= 2 && nzchar(args[2])) {
  external <- read.csv(daily_require(args[2]), colClasses = "character", na.strings = character())
  if (!all(names(references) %in% names(external))) stop("Reference manifest must match config/comparison_references.example.csv")
  references <- rbind(references, external[names(references)])
}
rows <- list()
for (i in seq_len(nrow(references))) {
  ref <- references[i, ]; scope <- ref$scope
  status <- "compared"; candidate_file <- NA_character_
  if (scope == "daily" && ref$date %in% calendar$date) {
    candidate_file <- file.path(paths$filled, paste0(ref$date, ".tif"))
    if (nzchar(ref$season) && ref$season != calendar$season[match(ref$date, calendar$date)]) status <- "incompatible_dates"
  } else if (scope == "seasonal" && ref$season %in% seasons) {
    s <- cfg$study$seasons[[match(ref$season, seasons)]]
    candidate_file <- file.path(paths$seasonal, paste0(ref$season, ".tif"))
    if (ref$start != s$start || ref$end_exclusive != s$end_exclusive) status <- "incompatible_dates"
  } else status <- "invalid_scope_or_date"
  if (status == "compared" && ref$units != "ppb") status <- "incompatible_units"
  if (status == "compared" && !file.exists(ref$path)) status <- "reference_not_available"
  if (status == "compared" && !file.exists(candidate_file)) status <- "candidate_not_available"
  row <- data.frame(label = ref$label, scope = scope, date = ref$date, season = ref$season,
    reference_path = ref$path, status = status, common_cells = NA_integer_,
    candidate_only_cells = NA_integer_, reference_only_cells = NA_integer_,
    mean_difference_ppb = NA_real_, RMSE_difference_ppb = NA_real_, MAE_difference_ppb = NA_real_,
    maximum_absolute_difference_ppb = NA_real_, correlation = NA_real_, within_0_01_ppb_pct = NA_real_)
  if (status == "compared") {
    reference <- terra::rast(ref$path)
    candidate <- terra::rast(candidate_file)[["XCH4_gapfilled_ppb"]]
    if (!ref$band %in% names(reference)) row$status <- "reference_band_missing"
    else if (!isTRUE(terra::compareGeom(candidate, reference, stopOnError = FALSE))) row$status <- "incompatible_grid"
    else {
      x <- terra::values(candidate, mat = FALSE)[static$cells]
      y <- terra::values(reference[[ref$band]], mat = FALSE)[static$cells]
      keep <- is.finite(x) & is.finite(y)
      row$common_cells <- sum(keep); row$candidate_only_cells <- sum(is.finite(x) & !is.finite(y))
      row$reference_only_cells <- sum(!is.finite(x) & is.finite(y))
      if (!any(keep)) row$status <- "no_common_cells" else {
        delta <- x[keep]-y[keep]
        row$mean_difference_ppb <- mean(delta); row$RMSE_difference_ppb <- sqrt(mean(delta^2))
        row$MAE_difference_ppb <- mean(abs(delta)); row$maximum_absolute_difference_ppb <- max(abs(delta))
        row$correlation <- if (sum(keep)>1 && sd(x[keep])>0 && sd(y[keep])>0) cor(x[keep],y[keep]) else NA_real_
        row$within_0_01_ppb_pct <- 100*mean(abs(delta)<=.01)
      }
    }
  }
  rows[[i]] <- row
}
daily_atomic_csv(do.call(rbind, rows), file.path(paths$reports, "reconstruction_comparisons.csv"))
cat("Comparison report written. Differences between reconstructions are not independent accuracy estimates.\n")
