#!/usr/bin/env Rscript

# Corrected covariate-based Random Forest reconstruction of missing seasonal XCH4.
# Usage: Rscript r/05_gapfill_rf.R config/study.json

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args)) args[[1]] else "config/study.json"
required_packages <- c("jsonlite", "terra", "ranger", "treeshap")
missing_packages <- required_packages[!vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_packages)) stop("Install R package(s): ", paste(missing_packages, collapse = ", "))

cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
seed <- as.integer(cfg$gapfill$seed)
set.seed(seed)
terra::terraOptions(tempdir = cfg$paths$temp, memfrac = 0.6, progress = 1)

interim_dir <- file.path(cfg$paths$interim, "gapfill")
gapfill_dir <- file.path(cfg$paths$processed, "gapfilled")
report_dir <- file.path(cfg$paths$outputs, "gapfill")
model_dir <- file.path(cfg$paths$outputs, "models")
for (path in c(interim_dir, gapfill_dir, report_dir, model_dir, cfg$paths$temp)) {
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
}

write_csv_atomic <- function(value, path) {
  temporary <- paste0(path, ".part")
  write.csv(value, temporary, row.names = FALSE)
  if (!file.rename(temporary, path)) stop("Could not finalize ", path)
}

require_file <- function(path) {
  if (!file.exists(path)) stop("Missing required input: ", path)
  path
}

same_geometry <- function(reference, candidate, label) {
  ok <- terra::compareGeom(reference, candidate, crs = TRUE, ext = TRUE, rowcol = TRUE, res = TRUE, stopOnError = FALSE)
  if (!isTRUE(ok)) stop("Grid geometry mismatch for ", label)
}

processed <- cfg$paths$processed
season_names <- vapply(cfg$study$seasons, `[[`, "", "name")
mask <- terra::rast(require_file(file.path(processed, "Malaysia_005deg_mask.tif")))
modis <- terra::rast(require_file(file.path(processed, "MODIS_005deg_Fractional_LULC.tif")))
lulc10 <- terra::rast(require_file(file.path(processed, "AnnualLULC10m_005deg_Fractional_LULC.tif")))
same_geometry(mask, modis, "MODIS")
same_geometry(mask, lulc10, "annual 10 m LULC")

era5_name_map <- c("10U" = "U10", "10V" = "V10", "2T" = "T2M")
season_tables <- vector("list", length(season_names))
names(season_tables) <- season_names

for (season in season_names) {
  tropomi <- terra::rast(require_file(file.path(processed, paste0("TROPOMI_005deg_", season, ".tif"))))
  era5 <- terra::rast(require_file(file.path(processed, paste0("ERA5_005deg_", season, ".tif"))))
  for (candidate in list(tropomi, era5)) same_geometry(mask, candidate, season)

  names(tropomi) <- "xch4_ppb"
  clean_names <- sub(paste0("_", season, "$"), "", names(era5))
  mapped <- unname(era5_name_map[clean_names])
  mapped[is.na(mapped)] <- clean_names[is.na(mapped)]
  names(era5) <- mapped
  expected_era5 <- c("U10", "V10", "T2M", "BLH", "SP", "SWVL1", "TCC", "TP")
  if (!all(expected_era5 %in% names(era5))) {
    stop("ERA5 predictors missing for ", season, ": ", paste(setdiff(expected_era5, names(era5)), collapse = ", "))
  }
  era5$WS10 <- sqrt(era5$U10^2 + era5$V10^2)

  stack <- c(tropomi, era5[[c(expected_era5, "WS10")]], modis, lulc10)
  values <- terra::as.data.frame(stack, xy = TRUE, cells = TRUE, na.rm = FALSE)
  inside <- !is.na(terra::values(mask, mat = FALSE))
  values <- values[inside, , drop = FALSE]
  values$season <- season
  season_tables[[season]] <- values
}

master <- do.call(rbind, season_tables)
rownames(master) <- NULL
if (anyDuplicated(master[c("cell", "season")])) stop("Duplicate cell-season rows in master table")
expected_rows <- sum(!is.na(terra::values(mask, mat = FALSE))) * length(season_names)
if (nrow(master) != expected_rows) stop("Expected ", expected_rows, " master rows, found ", nrow(master))
write_csv_atomic(master, file.path(interim_dir, "Master_Spatiotemporal_Table.csv"))

# Use U/V rather than the deterministically redundant WS10 in the model. Retain
# WS10 in the master table for comparison with Zarifah's legacy analysis.
era5_predictors <- c("U10", "V10", "T2M", "BLH", "SP", "SWVL1", "TCC", "TP")
reference <- cfg$gapfill$exclude_compositional_reference
modis_predictors <- grep("^MODIS_frac_", names(master), value = TRUE)
lulc_predictors <- grep("^LULC10_frac_", names(master), value = TRUE)
modis_predictors <- modis_predictors[!grepl(paste0("_", reference, "$"), modis_predictors)]
lulc_predictors <- lulc_predictors[!grepl(paste0("_", reference, "$"), lulc_predictors)]
predictors <- c(era5_predictors, modis_predictors, lulc_predictors)
if (!all(predictors %in% names(master))) stop("Predictor construction failed")

observed <- master[is.finite(master$xch4_ppb), , drop = FALSE]
if (nrow(observed) < 100) stop("Too few observed grid-season cells for model training: ", nrow(observed))
usable <- vapply(predictors, function(name) {
  values <- observed[[name]]
  sum(is.finite(values)) > 1 && stats::sd(values, na.rm = TRUE) > 0
}, logical(1))
if (any(!usable)) message("Dropping unusable predictors: ", paste(predictors[!usable], collapse = ", "))
predictors <- predictors[usable]

training_medians <- function(data, variables) {
  values <- vapply(variables, function(name) stats::median(data[[name]], na.rm = TRUE), numeric(1))
  if (any(!is.finite(values))) stop("Cannot impute predictor(s): ", paste(names(values)[!is.finite(values)], collapse = ", "))
  values
}

apply_medians <- function(data, medians) {
  result <- data
  for (name in names(medians)) {
    missing <- !is.finite(result[[name]])
    if (any(missing)) result[[name]][missing] <- medians[[name]]
  }
  result
}

metric_row <- function(observed_values, predicted_values, baseline_values = NULL) {
  residual <- predicted_values - observed_values
  data.frame(
    n = length(observed_values),
    r = suppressWarnings(stats::cor(observed_values, predicted_values)),
    R2 = 1 - sum(residual^2) / sum((observed_values - mean(observed_values))^2),
    RMSE_ppb = sqrt(mean(residual^2)),
    MAE_ppb = mean(abs(residual)),
    Bias_ppb = mean(residual),
    Baseline_RMSE_ppb = if (is.null(baseline_values)) NA_real_ else sqrt(mean((baseline_values - observed_values)^2))
  )
}

# Assign complete geographic blocks—not individual rows—to folds. Because block
# ID depends only on x/y, all seasons for one cell remain in the same fold.
block_size <- as.numeric(cfg$gapfill$spatial_block_degrees)
observed$block_id <- paste(
  floor((observed$x - cfg$study$bbox$west) / block_size),
  floor((observed$y - cfg$study$bbox$south) / block_size), sep = "_"
)
block_counts <- sort(table(observed$block_id), decreasing = TRUE)
if (length(block_counts) < as.integer(cfg$gapfill$cv_folds)) stop("Too few occupied spatial blocks")
set.seed(seed)
ordered_blocks <- names(block_counts)[order(-as.numeric(block_counts), runif(length(block_counts)))]
fold_load <- rep(0, as.integer(cfg$gapfill$cv_folds))
block_fold <- setNames(integer(length(ordered_blocks)), ordered_blocks)
for (block in ordered_blocks) {
  fold <- which.min(fold_load)
  block_fold[[block]] <- fold
  fold_load[[fold]] <- fold_load[[fold]] + block_counts[[block]]
}
observed$spatial_fold <- unname(block_fold[observed$block_id])

p <- length(predictors)
mtry_values <- unique(pmax(1, pmin(p, round(c(sqrt(p), p / 3, p / 2)))))
tuning_grid <- expand.grid(
  mtry = mtry_values,
  min_node_size = as.integer(unlist(cfg$gapfill$min_node_sizes)),
  stringsAsFactors = FALSE
)

fit_rf <- function(data, mtry, min_node_size, trees, quantreg = FALSE) {
  ranger::ranger(
    dependent.variable.name = "xch4_ppb", data = data[c("xch4_ppb", predictors)],
    num.trees = trees, mtry = mtry, min.node.size = min_node_size,
    seed = seed, num.threads = 1, quantreg = quantreg,
    keep.inbag = quantreg, importance = "permutation"
  )
}

tuning_rows <- list()
index <- 1L
for (candidate in seq_len(nrow(tuning_grid))) {
  for (fold in sort(unique(observed$spatial_fold))) {
    train <- observed[observed$spatial_fold != fold, , drop = FALSE]
    test <- observed[observed$spatial_fold == fold, , drop = FALSE]
    medians <- training_medians(train, predictors)
    train <- apply_medians(train, medians)
    test <- apply_medians(test, medians)
    model <- fit_rf(
      train, tuning_grid$mtry[[candidate]], tuning_grid$min_node_size[[candidate]],
      as.integer(cfg$gapfill$tuning_trees)
    )
    prediction <- predict(model, data = test[predictors])$predictions
    metrics <- metric_row(test$xch4_ppb, prediction, rep(mean(train$xch4_ppb), nrow(test)))
    tuning_rows[[index]] <- cbind(tuning_grid[candidate, ], fold = fold, metrics)
    index <- index + 1L
  }
}
tuning <- do.call(rbind, tuning_rows)
write_csv_atomic(tuning, file.path(report_dir, "rf_spatial_tuning.csv"))
tuning_summary <- aggregate(
  cbind(RMSE_ppb, MAE_ppb, Bias_ppb, Baseline_RMSE_ppb) ~ mtry + min_node_size,
  data = tuning, FUN = mean
)
tuning_summary <- tuning_summary[order(tuning_summary$RMSE_ppb), ]
write_csv_atomic(tuning_summary, file.path(report_dir, "rf_spatial_tuning_summary.csv"))
best <- tuning_summary[1, ]

cv_predictions <- list()
cv_metrics <- list()
nested_selections <- list()
all_folds <- sort(unique(observed$spatial_fold))
for (fold in all_folds) {
  # Nested spatial validation: choose hyperparameters using only the remaining
  # geographic folds, then assess once on the untouched outer fold.
  inner_rows <- list()
  inner_index <- 1L
  for (candidate in seq_len(nrow(tuning_grid))) {
    for (inner_fold in setdiff(all_folds, fold)) {
      inner_train <- observed[
        observed$spatial_fold != fold & observed$spatial_fold != inner_fold, , drop = FALSE
      ]
      inner_test <- observed[observed$spatial_fold == inner_fold, , drop = FALSE]
      inner_medians <- training_medians(inner_train, predictors)
      inner_train <- apply_medians(inner_train, inner_medians)
      inner_test <- apply_medians(inner_test, inner_medians)
      inner_model <- fit_rf(
        inner_train, tuning_grid$mtry[[candidate]], tuning_grid$min_node_size[[candidate]],
        as.integer(cfg$gapfill$tuning_trees)
      )
      inner_prediction <- predict(inner_model, data = inner_test[predictors])$predictions
      inner_rows[[inner_index]] <- cbind(
        tuning_grid[candidate, ], outer_fold = fold, inner_fold = inner_fold,
        metric_row(inner_test$xch4_ppb, inner_prediction)
      )
      inner_index <- inner_index + 1L
    }
  }
  inner_results <- do.call(rbind, inner_rows)
  inner_summary <- aggregate(
    cbind(RMSE_ppb, MAE_ppb) ~ mtry + min_node_size,
    data = inner_results, FUN = mean
  )
  inner_best <- inner_summary[order(inner_summary$RMSE_ppb), ][1, ]
  nested_selections[[as.character(fold)]] <- data.frame(
    outer_fold = fold, mtry = inner_best$mtry,
    min_node_size = inner_best$min_node_size,
    inner_RMSE_ppb = inner_best$RMSE_ppb,
    inner_MAE_ppb = inner_best$MAE_ppb
  )

  train <- observed[observed$spatial_fold != fold, , drop = FALSE]
  test <- observed[observed$spatial_fold == fold, , drop = FALSE]
  medians <- training_medians(train, predictors)
  train <- apply_medians(train, medians)
  test <- apply_medians(test, medians)
  model <- fit_rf(
    train, inner_best$mtry, inner_best$min_node_size,
    as.integer(cfg$gapfill$final_trees)
  )
  prediction <- predict(model, data = test[predictors])$predictions
  baseline <- rep(mean(train$xch4_ppb), nrow(test))
  cv_predictions[[as.character(fold)]] <- data.frame(
    cell = test$cell, x = test$x, y = test$y, season = test$season,
    spatial_fold = fold, observed_ppb = test$xch4_ppb,
    predicted_ppb = prediction, baseline_ppb = baseline,
    selected_mtry = inner_best$mtry,
    selected_min_node_size = inner_best$min_node_size
  )
  cv_metrics[[as.character(fold)]] <- cbind(
    fold = as.character(fold), selected_mtry = inner_best$mtry,
    selected_min_node_size = inner_best$min_node_size,
    metric_row(test$xch4_ppb, prediction, baseline)
  )
}
cv_predictions <- do.call(rbind, cv_predictions)
cv_metrics <- do.call(rbind, cv_metrics)
cv_metrics <- rbind(cv_metrics, cbind(
  fold = "overall", selected_mtry = NA, selected_min_node_size = NA,
  metric_row(cv_predictions$observed_ppb, cv_predictions$predicted_ppb, cv_predictions$baseline_ppb)
))
write_csv_atomic(cv_predictions, file.path(report_dir, "rf_spatial_cv_predictions.csv"))
write_csv_atomic(cv_metrics, file.path(report_dir, "rf_spatial_cv_metrics.csv"))
write_csv_atomic(
  do.call(rbind, nested_selections),
  file.path(report_dir, "rf_nested_spatial_hyperparameters.csv")
)

# A second diagnostic tests transfer to an entirely unseen season.
season_rows <- list()
for (season in season_names) {
  train <- observed[observed$season != season, , drop = FALSE]
  test <- observed[observed$season == season, , drop = FALSE]
  medians <- training_medians(train, predictors)
  train <- apply_medians(train, medians)
  test <- apply_medians(test, medians)
  model <- fit_rf(train, best$mtry, best$min_node_size, as.integer(cfg$gapfill$final_trees))
  prediction <- predict(model, data = test[predictors])$predictions
  season_rows[[season]] <- cbind(
    held_out_season = season,
    metric_row(test$xch4_ppb, prediction, rep(mean(train$xch4_ppb), nrow(test)))
  )
}
write_csv_atomic(do.call(rbind, season_rows), file.path(report_dir, "rf_leave_one_season_out_metrics.csv"))

# Final model and quantile predictions. Imputation statistics now use the full
# observed training set, after all honest validation has finished.
final_medians <- training_medians(observed, predictors)
observed_final <- apply_medians(observed, final_medians)
missing_predictor_count <- rowSums(!is.finite(as.matrix(master[predictors])))
master_final <- apply_medians(master, final_medians)
final_model <- fit_rf(
  observed_final, best$mtry, best$min_node_size,
  as.integer(cfg$gapfill$final_trees), quantreg = TRUE
)
point_prediction <- predict(final_model, data = master_final[predictors])$predictions
quantiles <- as.numeric(unlist(cfg$gapfill$prediction_quantiles))
quantile_prediction <- predict(
  final_model, data = master_final[predictors], type = "quantiles", quantiles = quantiles
)$predictions

training_ranges <- t(vapply(predictors, function(name) {
  c(min = min(observed_final[[name]]), max = max(observed_final[[name]]))
}, numeric(2)))
outside <- rep(FALSE, nrow(master_final))
for (name in predictors) {
  outside <- outside | master_final[[name]] < training_ranges[name, "min"] |
    master_final[[name]] > training_ranges[name, "max"]
}

master$rf_predicted_ppb <- point_prediction
master$rf_p10_ppb <- quantile_prediction[, 1]
master$rf_p50_ppb <- quantile_prediction[, 2]
master$rf_p90_ppb <- quantile_prediction[, 3]
master$rf_interval_width_ppb <- master$rf_p90_ppb - master$rf_p10_ppb
master$predictor_imputed_count <- missing_predictor_count
master$extrapolation_flag <- outside
master$xch4_gapfilled_ppb <- ifelse(is.finite(master$xch4_ppb), master$xch4_ppb, master$rf_predicted_ppb)
master$data_source <- ifelse(is.finite(master$xch4_ppb), "TROPOMI_observed", "RF_reconstructed")
write_csv_atomic(master, file.path(interim_dir, "GapFilled_Master_Table_2024.csv"))

saveRDS(final_model, file.path(model_dir, "rf_gapfill_model.rds"))
saveRDS(
  list(
    predictors = predictors, medians = final_medians, training_ranges = training_ranges,
    mtry = best$mtry, min_node_size = best$min_node_size, seed = seed,
    block_degrees = block_size, boundary_id = cfg$boundary$boundary_id
  ),
  file.path(model_dir, "rf_gapfill_recipe.rds")
)

# SHAP is calculated only after validation and is labelled as predictive
# attribution, not physical causation.
set.seed(seed)
shap_rows <- sample(seq_len(nrow(observed_final)), min(as.integer(cfg$gapfill$shap_sample_n), nrow(observed_final)))
shap_data <- observed_final[shap_rows, predictors, drop = FALSE]
unified <- treeshap::ranger.unify(final_model, shap_data)
shap <- treeshap::treeshap(unified, shap_data, verbose = FALSE)$shaps
mean_abs_shap <- colMeans(abs(shap))
shap_table <- data.frame(
  variable = names(mean_abs_shap), mean_abs_SHAP_ppb = as.numeric(mean_abs_shap),
  predictive_attribution_pct = 100 * as.numeric(mean_abs_shap) / sum(mean_abs_shap)
)
shap_table <- shap_table[order(-shap_table$mean_abs_SHAP_ppb), ]
write_csv_atomic(shap_table, file.path(report_dir, "rf_predictive_SHAP.csv"))

summary_rows <- list()
write_options <- list(datatype = "FLT4S", gdal = c("COMPRESS=DEFLATE", "PREDICTOR=3", "TILED=YES"))
for (season in season_names) {
  rows <- master[master$season == season, , drop = FALSE]
  template <- terra::rast(require_file(file.path(processed, paste0("TROPOMI_005deg_", season, ".tif"))))
  output <- terra::rast(template, nlyrs = 7)
  terra::values(output) <- NA_real_
  output[rows$cell] <- cbind(
    rows$xch4_gapfilled_ppb, rows$rf_predicted_ppb, rows$rf_p10_ppb,
    rows$rf_p90_ppb, rows$rf_interval_width_ppb,
    ifelse(rows$data_source == "TROPOMI_observed", 1, 2), as.numeric(rows$extrapolation_flag)
  )
  names(output) <- c(
    "XCH4_gapfilled_ppb", "RF_prediction_ppb", "RF_p10_ppb", "RF_p90_ppb",
    "RF_interval_width_ppb", "data_source_code", "extrapolation_flag"
  )
  terra::writeRaster(
    output, file.path(gapfill_dir, paste0("TROPOMI_GapFilled_005deg_", season, ".tif")),
    overwrite = TRUE, wopt = write_options
  )
  summary_rows[[season]] <- data.frame(
    season = season, total_Malaysia_cells = nrow(rows),
    observed_cells = sum(rows$data_source == "TROPOMI_observed"),
    reconstructed_cells = sum(rows$data_source == "RF_reconstructed"),
    observed_coverage_pct = 100 * mean(rows$data_source == "TROPOMI_observed"),
    extrapolation_flagged_cells = sum(rows$extrapolation_flag),
    median_uncertainty_width_ppb = stats::median(rows$rf_interval_width_ppb)
  )
}
write_csv_atomic(do.call(rbind, summary_rows), file.path(report_dir, "gapfill_completeness_uncertainty.csv"))

cat("Gap filling complete.\n")
cat("Observed training rows:", nrow(observed), "\n")
cat("Predictors:", length(predictors), "\n")
cat("Selected mtry/min.node.size:", best$mtry, "/", best$min_node_size, "\n")
cat("Outputs:", gapfill_dir, "\n")
