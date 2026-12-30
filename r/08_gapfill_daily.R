#!/usr/bin/env Rscript
# Daily quantile forest: spatial and temporal assessment, all-observation refit,
# then complete-calendar prediction. No downloads or student files are used.
args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args)) args[1] else "config/study.json"
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
paths <- daily_paths(cfg); calendar <- daily_calendar(cfg); settings <- cfg$daily_gapfill
if (is.null(settings) || settings$point_estimate != "median" ||
    !identical(as.numeric(unlist(settings$prediction_quantiles)), c(.05, .5, .95))) {
  stop("Daily implementation requires median predictions and P5/P50/P95")
}
for (d in c(paths$filled, paths$seasonal, paths$reports, paths$model, cfg$paths$temp)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
terra::terraOptions(tempdir = cfg$paths$temp, memfrac = 0.5, progress = 0)
static <- daily_static(cfg)
input_receipt_file <- daily_require(file.path(paths$inputs, "receipt.rds"))
input_receipt <- readRDS(input_receipt_file)
if (!identical(input_receipt, daily_receipt(cfg, input_receipt$files$path))) stop("Daily inputs changed; run make prepare-daily")
inputs <- daily_require(file.path(paths$inputs, paste0(calendar$date, ".tif")))
observed_file <- daily_require(file.path(paths$inputs, "observed_training.rds"))
observed <- readRDS(observed_file)
if (nrow(observed) < 100 || anyDuplicated(observed[c("cell", "date")])) stop("Insufficient or duplicate training records")
weather <- c("U10", "V10", "T2M", "BLH", "SP", "SWVL1", "TCC", "TP")
fractions <- grep("^(MODIS|LULC10)_frac_", names(observed), value = TRUE)
fractions <- fractions[!endsWith(fractions, paste0("_", cfg$gapfill$exclude_compositional_reference))]
predictors <- c(weather, fractions)
if (length(fractions) != 14L) stop("Expected six known modelled fractions plus unmapped remainder per product")
receipt <- daily_receipt(cfg, c(input_receipt_file, observed_file, "r/daily_common.R", "r/08_gapfill_daily.R"))
bundle_file <- file.path(paths$model, "model_and_recipe.rds")
receipt_file <- file.path(paths$model, "receipt.rds")
seed <- as.integer(cfg$gapfill$seed)

fit_model <- function(train) {
  recipe <- daily_prepare_recipe(train, predictors)
  x <- daily_apply_recipe(train, recipe)
  model <- ranger::ranger(x = x, y = train$xch4_observed_ppb,
    num.trees = as.integer(settings$trees), min.node.size = as.integer(settings$min_node_size),
    mtry = max(1L, as.integer(floor(length(recipe$predictors)*settings$mtry_fraction))),
    num.threads = as.integer(settings$threads), seed = seed, quantreg = TRUE,
    keep.inbag = TRUE, importance = "permutation")
  list(model = model, recipe = recipe)
}

predict_model <- function(bundle, data) {
  x <- daily_apply_recipe(data, bundle$recipe)
  q <- predict(bundle$model, data = x, type = "quantiles", quantiles = c(.05, .5, .95),
    num.threads = as.integer(settings$threads))$predictions
  if (!is.matrix(q)) q <- matrix(q, ncol = 3)
  if (any(!is.finite(q)) || any(q[, 1] > q[, 2]) || any(q[, 2] > q[, 3])) stop("Invalid model quantiles")
  q
}

validation_files <- file.path(paths$reports, c("spatial_cv_predictions.csv", "spatial_cv_metrics.csv",
  "temporal_cv_predictions.csv", "temporal_cv_metrics.csv", "spatial_cv_season_metrics.csv", "fold_assignments.csv"))
if (file.exists(bundle_file) && file.exists(receipt_file) && all(file.exists(validation_files)) &&
    identical(readRDS(receipt_file), receipt)) {
  bundle <- readRDS(bundle_file)
  cat("Reusing unchanged, validated daily model\n")
} else {
  if (file.exists(receipt_file)) unlink(receipt_file)
  split <- daily_spatial_folds(observed, cfg)
  observed <- cbind(observed, split)
  daily_atomic_csv(observed[c("cell", "x", "y", "date", "season", "block_id", "fold")], validation_files[6])
  assess <- function(train, test, label) {
    if (nrow(train) < 50 || nrow(test) < 2) stop("Insufficient records in validation partition ", label)
    fitted <- fit_model(train); q <- predict_model(fitted, test)
    data.frame(test[c("cell", "date", "season")], partition = label,
      observed_ppb = test$xch4_observed_ppb, predicted_ppb = q[, 2], p05_ppb = q[, 1], p95_ppb = q[, 3],
      baseline_ppb = mean(train$xch4_observed_ppb))
  }
  metrics <- function(d, label) cbind(partition = label,
    daily_metrics(d$observed_ppb, d$predicted_ppb, d$baseline_ppb, d$p05_ppb, d$p95_ppb))
  spatial <- list()
  for (f in sort(unique(observed$fold))) {
    cat("Spatial validation fold", f, "/", cfg$gapfill$cv_folds, "\n")
    spatial[[as.character(f)]] <- assess(observed[observed$fold != f, ], observed[observed$fold == f, ], as.character(f))
  }
  spatial_metrics <- do.call(rbind, lapply(names(spatial), function(f) metrics(spatial[[f]], f)))
  spatial <- do.call(rbind, spatial)
  daily_atomic_csv(spatial, validation_files[1])
  daily_atomic_csv(rbind(spatial_metrics, metrics(spatial, "overall")), validation_files[2])
  seasons <- vapply(cfg$study$seasons, `[[`, "", "name")
  daily_atomic_csv(do.call(rbind, lapply(seasons, function(s) metrics(spatial[spatial$season == s, ], s))), validation_files[5])
  temporal <- list()
  for (s in seasons) {
    cat("Temporal validation: holding out", s, "\n")
    temporal[[s]] <- assess(observed[observed$season != s, ], observed[observed$season == s, ], s)
  }
  temporal_metrics <- do.call(rbind, lapply(names(temporal), function(s) metrics(temporal[[s]], s)))
  temporal <- do.call(rbind, temporal)
  daily_atomic_csv(temporal, validation_files[3])
  daily_atomic_csv(rbind(temporal_metrics, metrics(temporal, "overall")), validation_files[4])
  cat("Fitting production model using all", nrow(observed), "observed cell-days\n")
  bundle <- fit_model(observed)
  bundle$training_rows <- nrow(observed); bundle$config <- cfg
  bundle$validation <- "Fixed settings; all spatial folds and whole-season holdouts; preprocessing fitted within each training partition"
  bundle$receipt <- receipt
  daily_atomic_rds(bundle, bundle_file)
  daily_atomic_rds(receipt, receipt_file)
  imp <- bundle$model$variable.importance
  daily_atomic_csv(data.frame(predictor = names(imp), OOB_permutation_importance = unname(imp)),
    file.path(paths$reports, "predictive_importance.csv"))
  capture.output(sessionInfo(), file = file.path(paths$reports, "sessionInfo.txt"))
}

model_hash <- unname(tools::md5sum(bundle_file))
input_hashes <- unname(tools::md5sum(inputs))
log <- list(); accum <- list()
for (s in unique(calendar$season)) {
  n <- length(static$cells)
  accum[[s]] <- list(sum = numeric(n), count = integer(n), obs_sum = numeric(n), obs_count = integer(n),
    pred_count = integer(n), extrap_count = integer(n), width_sum = numeric(n), width_count = integer(n))
}
for (i in seq_len(nrow(calendar))) {
  date <- calendar$date[i]; season <- calendar$season[i]
  output_file <- file.path(paths$filled, paste0(date, ".tif"))
  cache_file <- paste0(output_file, ".rds")
  cache_key <- list(model_md5 = model_hash, input_md5 = input_hashes[i])
  input_raster <- terra::rast(inputs[i]); daily_same_grid(static$mask, input_raster, date)
  input <- as.data.frame(terra::values(input_raster))[static$cells, , drop = FALSE]
  if (file.exists(output_file) && file.exists(cache_file) && identical(readRDS(cache_file), cache_key)) {
    result <- as.data.frame(terra::values(terra::rast(output_file)))[static$cells, , drop = FALSE]
  } else {
    data <- cbind(static$table, input)
    missing <- !is.finite(data$xch4_observed_ppb)
    prediction <- low <- high <- width <- rep(NA_real_, nrow(data))
    imputed <- extrap <- rep(NA_real_, nrow(data))
    if (any(missing)) {
      q <- predict_model(bundle, data[missing, , drop = FALSE])
      prediction[missing] <- q[, 2]; low[missing] <- q[, 1]; high[missing] <- q[, 3]; width[missing] <- q[, 3]-q[, 1]
      raw <- data[missing, bundle$recipe$predictors, drop = FALSE]
      imputed[missing] <- rowSums(!is.finite(as.matrix(raw)))
      outside <- sapply(names(raw), function(v) is.finite(raw[[v]]) &
        (raw[[v]] < bundle$recipe$ranges[v, 1] | raw[[v]] > bundle$recipe$ranges[v, 2]))
      extrap[missing] <- rowSums(as.matrix(outside))
    }
    combined <- daily_combine(data$xch4_observed_ppb, prediction)
    result <- data.frame(XCH4_gapfilled_ppb = combined$value, XCH4_observed_ppb = data$xch4_observed_ppb,
      RF_p05_ppb = low, RF_p50_ppb = prediction, RF_p95_ppb = high, RF_PI90_width_ppb = width,
      data_source_code = combined$source, observation_count = input$observation_count,
      predictor_imputed_count = imputed, extrapolation_variable_count = extrap)
    daily_write_grid(static$mask, static$cells, result, output_file)
    daily_atomic_rds(cache_key, cache_file)
    # Use exactly the stored float32 values in seasonal aggregation on every run.
    result <- as.data.frame(terra::values(terra::rast(output_file)))[static$cells, , drop = FALSE]
  }
  obs <- is.finite(input$xch4_observed_ppb); predicted <- result$data_source_code == 2
  if (any(!is.finite(result$XCH4_gapfilled_ppb)) || any(result$data_source_code[obs] != 1) ||
      any(result$XCH4_gapfilled_ppb[obs] != input$xch4_observed_ppb[obs])) stop("Observation preservation/completeness failed: ", date)
  a <- accum[[season]]
  a$sum <- a$sum + result$XCH4_gapfilled_ppb; a$count <- a$count+1L
  a$obs_sum[obs] <- a$obs_sum[obs]+input$xch4_observed_ppb[obs]; a$obs_count <- a$obs_count+obs
  a$pred_count <- a$pred_count+predicted
  a$extrap_count <- a$extrap_count+as.integer(predicted & !is.na(result$extrapolation_variable_count) & result$extrapolation_variable_count > 0)
  a$width_sum[predicted] <- a$width_sum[predicted]+result$RF_PI90_width_ppb[predicted]
  a$width_count <- a$width_count+predicted
  accum[[season]] <- a
  log[[i]] <- data.frame(date = date, season = season, Malaysia_cells = length(obs), observed_cells = sum(obs),
    predicted_cells = sum(predicted), observed_pct = 100*mean(obs), predicted_pct = 100*mean(predicted),
    extrapolated_predicted_cells = sum(result$extrapolation_variable_count > 0, na.rm = TRUE),
    mean_prediction_PI90_width_ppb = mean(result$RF_PI90_width_ppb[predicted]),
    mean_gapfilled_ppb = mean(result$XCH4_gapfilled_ppb))
  if (i %% 15 == 0 || i == nrow(calendar)) cat("Filled", i, "/", nrow(calendar), "days; latest", date, "\n")
}
summaries <- list()
for (s in names(accum)) {
  a <- accum[[s]]; expected <- sum(calendar$season == s)
  if (any(a$count != expected) || any(a$obs_count+a$pred_count != expected)) stop("Incomplete seasonal aggregation: ", s)
  ratio <- function(x, n) ifelse(n > 0, x/n, NA_real_)
  result <- data.frame(XCH4_gapfilled_ppb = a$sum/a$count, observed_daily_mean_ppb = ratio(a$obs_sum, a$obs_count),
    observed_day_count = a$obs_count, predicted_day_count = a$pred_count, contributing_day_count = a$count,
    observed_day_fraction = a$obs_count/a$count, extrapolated_day_fraction = a$extrap_count/a$count,
    mean_daily_prediction_PI90_width_ppb = ratio(a$width_sum, a$width_count))
  daily_write_grid(static$mask, static$cells, result, file.path(paths$seasonal, paste0(s, ".tif")))
  summaries[[s]] <- data.frame(season = s, expected_days = expected, Malaysia_cells = nrow(result),
    mean_XCH4_ppb = mean(result$XCH4_gapfilled_ppb), observed_cell_day_pct = 100*mean(result$observed_day_fraction),
    all_calendar_days_filled = TRUE)
}
daily_atomic_csv(do.call(rbind, log), file.path(paths$reports, "daily_gapfill_coverage.csv"))
daily_atomic_csv(do.call(rbind, summaries), file.path(paths$reports, "seasonal_summary.csv"))
cat("Daily gap filling and exact-season aggregation complete.\n")
