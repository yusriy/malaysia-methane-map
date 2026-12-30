#!/usr/bin/env Rscript
# Equal-calendar-day study mean of the existing daily reconstructions.
# This is temporal aggregation, not a newly validated full-period model.
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if (length(args)) args[1] else "config/study.json", simplifyVector = FALSE)
paths <- daily_paths(cfg); calendar <- daily_calendar(cfg); static <- daily_static(cfg)
out <- file.path(cfg$paths$processed, "study_period")
reports <- file.path(cfg$paths$outputs, "study_period")
figures <- file.path(cfg$paths$outputs, "figures", "study_period")
for (p in c(out, reports, figures)) dir.create(p, recursive = TRUE, showWarnings = FALSE)

# Require the same source/configuration/software receipts as daily production.
input_receipt <- readRDS(daily_require(file.path(paths$inputs, "receipt.rds")))
if (!identical(input_receipt, daily_receipt(cfg, input_receipt$files$path))) stop("Daily input receipt is stale")
model_file <- daily_require(file.path(paths$model, "model_and_recipe.rds"))
model_receipt <- readRDS(daily_require(file.path(paths$model, "receipt.rds")))
if (!identical(model_receipt, daily_receipt(cfg, model_receipt$files$path))) stop("Daily model receipt is stale")
model_hash <- unname(tools::md5sum(model_file))
inputs <- daily_require(file.path(paths$inputs, paste0(calendar$date, ".tif")))
files <- daily_require(file.path(paths$filled, paste0(calendar$date, ".tif")))
input_hashes <- unname(tools::md5sum(inputs))
n <- length(static$cells); days <- nrow(calendar)
total <- observed_total <- numeric(n)
daily_width_total <- numeric(n)
observed_days <- predicted_days <- integer(n)
for (i in seq_len(days)) {
  key <- readRDS(daily_require(paste0(files[i], ".rds")))
  if (!identical(key, list(model_md5 = model_hash, input_md5 = input_hashes[i]))) stop("Stale daily map: ", files[i])
  r <- terra::rast(files[i]); daily_same_grid(static$mask, r, files[i])
  d <- as.data.frame(terra::values(r))[static$cells, , drop = FALSE]
  value <- d$XCH4_gapfilled_ppb; observed <- is.finite(d$XCH4_observed_ppb)
  if (any(!is.finite(value)) || any(d$data_source_code != ifelse(observed, 1, 2)) ||
      any(value[observed] != d$XCH4_observed_ppb[observed])) stop("Invalid daily observations/coverage: ", files[i])
  predicted <- !observed
  q <- d[predicted, c("RF_p05_ppb", "RF_p50_ppb", "RF_p95_ppb", "RF_PI90_width_ppb")]
  if (any(!is.finite(as.matrix(q))) || any(q$RF_p05_ppb > q$RF_p50_ppb) ||
      any(q$RF_p50_ppb > q$RF_p95_ppb) || any(q$RF_PI90_width_ppb < 0) ||
      any(abs(q$RF_p95_ppb - q$RF_p05_ppb - q$RF_PI90_width_ppb) > .001) ||
      any(is.finite(d$RF_PI90_width_ppb[observed]))) stop("Invalid daily prediction intervals: ", files[i])
  daily_width_total[predicted] <- daily_width_total[predicted] + q$RF_PI90_width_ppb
  total <- total + value
  observed_total[observed] <- observed_total[observed] + value[observed]
  observed_days <- observed_days + observed
  predicted_days <- predicted_days + !observed
}
stopifnot(all(observed_days + predicted_days == days))
available_mean <- rep(NA_real_, n)
available_mean[observed_days > 0] <- observed_total[observed_days > 0] / observed_days[observed_days > 0]
mean_daily_width <- rep(NA_real_, n)
mean_daily_width[predicted_days > 0] <- daily_width_total[predicted_days > 0] / predicted_days[predicted_days > 0]
result <- data.frame(XCH4_study_mean_ppb = total / days,
  observed_available_day_mean_ppb = available_mean,
  observed_day_count = observed_days, predicted_day_count = predicted_days,
  observed_day_fraction = observed_days / days, contributing_day_count = rep(days, n),
  mean_daily_prediction_PI90_width_ppb = mean_daily_width)

# Independently check aggregation against the saved, day-weighted season means.
season_weighted <- numeric(n)
season_width_total <- numeric(n); season_predicted_days <- integer(n)
for (s in unique(calendar$season)) {
  r <- terra::rast(daily_require(file.path(paths$seasonal, paste0(s, ".tif"))))
  daily_same_grid(static$mask, r, s)
  season_weighted <- season_weighted + terra::values(r[["XCH4_gapfilled_ppb"]], mat = FALSE)[static$cells] * sum(calendar$season == s)
  count <- terra::values(r[["predicted_day_count"]], mat = FALSE)[static$cells]
  width <- terra::values(r[["mean_daily_prediction_PI90_width_ppb"]], mat = FALSE)[static$cells]
  has_predictions <- count > 0
  if (any(!is.finite(width[has_predictions]))) stop("Missing seasonal width: ", s)
  season_width_total[has_predictions] <- season_width_total[has_predictions] + width[has_predictions] * count[has_predictions]
  season_predicted_days <- season_predicted_days + count
}
max_season_difference <- max(abs(result$XCH4_study_mean_ppb - season_weighted / days))
if (!is.finite(max_season_difference) || max_season_difference > .001) stop("Daily/seasonal aggregation disagreement")
stopifnot(all(season_predicted_days == predicted_days))
has_predictions <- predicted_days > 0
max_width_difference <- max(abs(mean_daily_width[has_predictions] -
  season_width_total[has_predictions] / season_predicted_days[has_predictions]))
if (!is.finite(max_width_difference) || max_width_difference > .001) stop("Daily/seasonal uncertainty summary disagreement")
raster_file <- file.path(out, "malaysia_study_period_mean.tif")
daily_write_grid(static$mask, static$cells, result, raster_file)
stored <- as.data.frame(terra::values(terra::rast(raster_file)))[static$cells, , drop = FALSE]
stopifnot(max(abs(stored$XCH4_study_mean_ppb - result$XCH4_study_mean_ppb)) < .001,
          all(stored$observed_day_count + stored$predicted_day_count == days),
          all(stored$contributing_day_count == days),
          identical(is.na(stored$mean_daily_prediction_PI90_width_ppb), is.na(mean_daily_width)),
          max(abs(stored$mean_daily_prediction_PI90_width_ppb[has_predictions] - mean_daily_width[has_predictions])) < .001)

# Supplementary diagnostic ONLY: spatial holdout predictions averaged over each
# cell's OBSERVED dates. These targets are not 360-day observed means.
cv <- read.csv(daily_require(file.path(paths$reports, "spatial_cv_predictions.csv")))
if (anyDuplicated(cv[c("cell", "date")]) || any(!cv$date %in% calendar$date)) stop("Invalid validation records")
cv_groups <- split(cv, cv$cell)
cv_mean <- do.call(rbind, lapply(cv_groups, function(d) {
  stopifnot(length(unique(d$partition)) == 1L)
  data.frame(cell = d$cell[1], partition = d$partition[1], observed_days = nrow(d),
    observed_ppb = mean(d$observed_ppb), predicted_ppb = mean(d$predicted_ppb), baseline_ppb = mean(d$baseline_ppb))
}))
stopifnot(nrow(cv) == sum(observed_days), nrow(cv_mean) == sum(observed_days > 0))
cv_index <- match(cv_mean$cell, static$cells)
stopifnot(!anyNA(cv_index), all(cv_mean$observed_days == observed_days[cv_index]),
  max(abs(cv_mean$observed_ppb - available_mean[cv_index])) < .001)
daily_atomic_csv(cv_mean, file.path(reports, "spatial_cv_observed_date_cell_means.csv"))
metrics <- function(d, label) cbind(partition = label,
  daily_metrics(d$observed_ppb, d$predicted_ppb, d$baseline_ppb))
cv_metrics <- do.call(rbind, lapply(sort(unique(cv_mean$partition)), function(f) metrics(cv_mean[cv_mean$partition == f, ], f)))
daily_atomic_csv(rbind(cv_metrics, metrics(cv_mean, "overall")), file.path(reports, "spatial_cv_observed_date_cell_mean_metrics.csv"))

boundary <- terra::vect(daily_require(cfg$boundary$local_file))
boundary <- terra::project(boundary, terra::crs(static$mask))
xy <- terra::xyFromCell(static$mask, static$cells)
plot_data <- cbind(data.frame(x = xy[, 1], y = xy[, 2]), result)
boundary_lines <- terra::geom(boundary, df = TRUE)
boundary_lines$group <- interaction(boundary_lines$geom, boundary_lines$part, boundary_lines$hole)
date_label <- sprintf("%s to %s | %d daily maps, equally weighted", min(calendar$date), max(calendar$date), days)
support_pct <- 100 * sum(observed_days) / (n * days)
map <- function(column, title, legend, caption, limits = NULL, subtitle = date_label) {
  plot_data$value <- plot_data[[column]]
  ggplot2::ggplot(plot_data, ggplot2::aes(x, y, fill = value)) +
    ggplot2::geom_tile(width = cfg$study$grid_resolution_degrees, height = cfg$study$grid_resolution_degrees) +
    ggplot2::geom_path(data = boundary_lines, ggplot2::aes(x, y, group = group), inherit.aes = FALSE,
      colour = "#475569", linewidth = .15) +
    ggplot2::coord_equal(xlim = c(cfg$study$bbox$west, cfg$study$bbox$east),
      ylim = c(cfg$study$bbox$south, cfg$study$bbox$north), expand = FALSE) +
    ggplot2::scale_fill_viridis_c(option = "C", direction = -1, name = legend, limits = limits) +
    ggplot2::scale_x_continuous(breaks = seq(100, 120, 5), labels = function(x) paste0(x, " E")) +
    ggplot2::scale_y_continuous(breaks = c(1, 3, 5, 7), labels = function(x) paste0(x, " N")) +
    ggplot2::labs(title = title, subtitle = subtitle, caption = caption, x = NULL, y = NULL) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(panel.grid = ggplot2::element_blank(), panel.background = ggplot2::element_rect(fill = "#f1f5f9", colour = NA),
      plot.title = ggplot2::element_text(face = "bold", size = 18), plot.caption = ggplot2::element_text(hjust = 0, size = 10),
      legend.position = "bottom", plot.margin = ggplot2::margin(15, 18, 15, 18)) +
    ggplot2::guides(fill = ggplot2::guide_colourbar(barwidth = grid::unit(10, "cm"), barheight = grid::unit(.45, "cm")))
}
p <- map("XCH4_study_mean_ppb", "Malaysia | Study-period methane reconstruction", "Mean XCH4 (ppb)",
  sprintf("Higher concentrations appear darker. Every cell includes model predictions.\nObserved measurements cover %.3f%% of cell-days; averaging retains the daily model's temporal limitations.", support_pct))
ggplot2::ggsave(file.path(figures, "malaysia_study_period_mean.png"), p, width = 13, height = 6.4, dpi = 200, bg = "white")
ggplot2::ggsave(file.path(figures, "malaysia_study_period_mean.pdf"), p, width = 13, height = 6.4, bg = "white")
concentration_plot <- p
spatial_metrics <- read.csv(daily_require(file.path(paths$reports, "spatial_cv_metrics.csv")))
temporal_metrics <- read.csv(daily_require(file.path(paths$reports, "temporal_cv_metrics.csv")))
spatial_coverage <- spatial_metrics$PI90_coverage[spatial_metrics$partition == "overall"]
temporal_coverage <- temporal_metrics$PI90_coverage[temporal_metrics$partition == "overall"]
stopifnot(length(spatial_coverage) == 1L, length(temporal_coverage) == 1L,
  is.finite(spatial_coverage), is.finite(temporal_coverage))
uncertainty_plot <- map("mean_daily_prediction_PI90_width_ppb", "Malaysia | Daily prediction uncertainty", "Mean daily P95-P5 width (ppb)",
  sprintf("Darker areas have wider daily prediction intervals, averaged over predicted days only.\nThis is not an interval for the 360-day mean. Held-out coverage: spatial %.1f%%; temporal %.1f%% (nominal 90%%).",
    100 * spatial_coverage, 100 * temporal_coverage),
  subtitle = sprintf("%s to %s | Daily intervals averaged over predicted days", min(calendar$date), max(calendar$date)))
ggplot2::ggsave(file.path(figures, "malaysia_daily_uncertainty.png"), uncertainty_plot, width = 13, height = 6.4, dpi = 200, bg = "white")
ggplot2::ggsave(file.path(figures, "malaysia_daily_uncertainty.pdf"), uncertainty_plot, width = 13, height = 6.4, bg = "white")
# Stack complete maps with separate legends; concentration and interval width
# have different meanings even though both are measured in ppb.
draw_pair <- function() {
  grid::grid.newpage()
  grid::pushViewport(grid::viewport(layout = grid::grid.layout(2, 1)))
  print(concentration_plot, vp = grid::viewport(layout.pos.row = 1, layout.pos.col = 1), newpage = FALSE)
  print(uncertainty_plot, vp = grid::viewport(layout.pos.row = 2, layout.pos.col = 1), newpage = FALSE)
  grid::popViewport()
}
grDevices::png(file.path(figures, "malaysia_mean_and_uncertainty.png"), width = 13, height = 12.8, units = "in", res = 180, bg = "white")
draw_pair(); invisible(grDevices::dev.off())
grDevices::pdf(file.path(figures, "malaysia_mean_and_uncertainty.pdf"), width = 13, height = 12.8)
draw_pair(); invisible(grDevices::dev.off())
p <- map("observed_day_count", "Malaysia | Observational support", "Observed days",
  sprintf("%s of %s cells were observed at least once. Yellow cells have zero observed days.\nCounts describe the frozen source selection; each cell contributes %d reconstructed days to the study mean.",
    format(sum(observed_days > 0), big.mark = ","), format(n, big.mark = ","), days), limits = c(0, max(observed_days)))
ggplot2::ggsave(file.path(figures, "malaysia_study_period_support.png"), p, width = 13, height = 6.4, dpi = 200, bg = "white")
summary <- list(start = min(calendar$date), last_included_date = max(calendar$date), expected_days = days,
  Malaysia_cells = n, cells_ever_observed = sum(observed_days > 0), observed_cell_days = sum(observed_days),
  observed_cell_day_percent = support_pct, observed_days_range = range(observed_days),
  methane_range_ppb = range(result$XCH4_study_mean_ppb),
  area_weighted_Malaysia_mean_ppb = weighted.mean(result$XCH4_study_mean_ppb,
    terra::values(terra::cellSize(static$mask, unit = "km"), mat = FALSE)[static$cells]),
  aggregation = "Equal weight per configured calendar day; equivalent to day-weighted seasonal means",
  max_difference_from_day_weighted_seasons_ppb = max_season_difference,
  mean_daily_prediction_PI90_width_range_ppb = range(mean_daily_width, finite = TRUE),
  median_cell_mean_daily_prediction_PI90_width_ppb = stats::median(mean_daily_width, na.rm = TRUE),
  uncertainty_summary = "Average daily P95-P5 interval width over predicted days only; not a study-mean interval",
  daily_PI90_spatial_held_out_coverage = spatial_coverage,
  daily_PI90_temporal_held_out_coverage = temporal_coverage,
  max_width_difference_from_prediction_day_weighted_seasons_ppb = max_width_difference,
  validation_scope = "Held-out cell means use only observed dates; full-calendar mean accuracy remains unverified",
  limitation = "Averaging does not remove daily-model temporal bias; no propagated study-mean prediction interval",
  model_md5 = model_hash)
jsonlite::write_json(summary, file.path(reports, "summary.json"), pretty = TRUE, auto_unbox = TRUE, digits = 10)
daily_atomic_rds(daily_receipt(cfg, c(files, inputs, model_file, static$paths, cfg$boundary$local_file,
  config_file = if (length(args)) args[1] else "config/study.json",
  file.path(paths$reports, "spatial_cv_predictions.csv"),
  file.path(paths$reports, c("spatial_cv_metrics.csv", "temporal_cv_metrics.csv")),
  file.path(paths$seasonal, paste0(unique(calendar$season), ".tif")),
  "r/12_study_period_map.R", "r/daily_common.R")), file.path(reports, "receipt.rds"))
capture.output(sessionInfo(), file = file.path(reports, "sessionInfo.txt"))
cat("Study-period map and coverage written to", figures, "\n")
cat("Validation: full calendar, daily cache provenance, preserved observations, day-weighted seasonal agreement and exported counts passed.\n")
print(summary)
