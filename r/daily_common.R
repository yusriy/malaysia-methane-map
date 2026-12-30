# Shared functions for the independent, source-based daily workflow.
# Sourcing this file performs no processing or downloads.

daily_calendar <- function(cfg) {
  result <- do.call(rbind, lapply(cfg$study$seasons, function(s) {
    start <- as.Date(s$start); end <- as.Date(s$end_exclusive)
    if (is.na(start) || is.na(end) || start >= end) stop("Invalid season dates")
    data.frame(date = as.character(seq(start, end - 1, by = "day")), season = s$name)
  }))
  if (anyDuplicated(result$date)) stop("Overlapping season dates")
  result[order(result$date), , drop = FALSE]
}

daily_paths <- function(cfg) {
  list(inputs = file.path(cfg$paths$processed, "daily_inputs"),
       filled = file.path(cfg$paths$processed, "daily_gapfilled"),
       seasonal = file.path(cfg$paths$processed, "daily_to_seasonal"),
       reports = file.path(cfg$paths$outputs, "daily"),
       figures = file.path(cfg$paths$outputs, "figures", "daily"),
       model = file.path(cfg$paths$outputs, "models", "daily"))
}

daily_require <- function(paths) {
  if (any(!file.exists(paths))) stop("Missing input: ", paste(paths[!file.exists(paths)], collapse = ", "))
  paths
}

daily_same_grid <- function(a, b, label) {
  if (!nzchar(terra::crs(b)) || !isTRUE(terra::compareGeom(a, b, stopOnError = FALSE))) {
    stop("Missing CRS or mismatched grid: ", label)
  }
}

daily_grid <- function(cfg) {
  b <- cfg$study$bbox
  terra::rast(xmin = b$west, xmax = b$east, ymin = b$south, ymax = b$north,
              resolution = cfg$study$grid_resolution_degrees, crs = cfg$study$crs)
}

daily_static <- function(cfg) {
  paths <- file.path(cfg$paths$processed, c("Malaysia_005deg_mask.tif",
    "MODIS_005deg_Fractional_LULC.tif", "AnnualLULC10m_005deg_Fractional_LULC.tif"))
  daily_require(paths)
  mask <- terra::rast(paths[1]); modis <- terra::rast(paths[2]); lulc <- terra::rast(paths[3])
  daily_same_grid(daily_grid(cfg), mask, "configured mask")
  daily_same_grid(mask, modis, "MODIS fractions"); daily_same_grid(mask, lulc, "annual LULC fractions")
  cells <- which(is.finite(terra::values(mask, mat = FALSE)))
  if (!length(cells)) stop("Empty Malaysia mask")
  values <- as.data.frame(terra::values(c(modis, lulc)))[cells, , drop = FALSE]
  for (prefix in c("MODIS_frac_", "LULC10_frac_")) {
    cols <- grep(paste0("^", prefix), names(values), value = TRUE)
    if (length(cols) != 7L) stop("Expected seven fractional bands for ", prefix)
    x <- as.matrix(values[cols])
    if (any(is.finite(x) & (x < -1e-5 | x > 1.00001))) stop("Invalid land-cover fraction")
    complete <- rowSums(is.finite(x)) == 7L
    totals <- rowSums(x)
    if (any(totals[complete] > 1.0001)) stop("Land fractions exceed one")
    # Preserve the seven source-derived fractions without redistributing excluded
    # or unmapped codes (e.g. cloud) among known land classes.
    remainder <- pmax(0, 1-totals)
    remainder[remainder < 1e-6] <- 0 # Do not model float32 rounding as real cover.
    values[[paste0(prefix, "unmapped")]] <- ifelse(complete, remainder, NA_real_)
  }
  xy <- terra::xyFromCell(mask, cells)
  list(mask = mask, cells = cells, table = cbind(data.frame(cell = cells, x = xy[, 1], y = xy[, 2]), values), paths = paths)
}

daily_atomic_csv <- function(x, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  write.csv(x, paste0(path, ".part"), row.names = FALSE)
  if (!file.rename(paste0(path, ".part"), path)) stop("Cannot finalize ", path)
}

daily_atomic_rds <- function(x, path) {
  saveRDS(x, paste0(path, ".part"))
  if (!file.rename(paste0(path, ".part"), path)) stop("Cannot finalize ", path)
}

daily_write_grid <- function(mask, cells, values, path) {
  values <- as.matrix(values)
  r <- terra::rast(mask, nlyrs = ncol(values))
  full <- matrix(NA_real_, terra::ncell(mask), ncol(values))
  full[cells, ] <- values
  terra::values(r) <- full; names(r) <- colnames(values)
  temporary <- paste0(path, ".part.tif")
  terra::writeRaster(r, temporary, overwrite = TRUE, datatype = "FLT4S",
    gdal = c("COMPRESS=DEFLATE", "PREDICTOR=3", "TILED=YES"))
  if (!file.rename(temporary, path)) stop("Cannot finalize ", path)
  invisible(path)
}

daily_receipt <- function(cfg, paths) {
  paths <- sort(unique(daily_require(paths)))
  list(config = cfg, software = list(R = R.version.string,
    terra = as.character(utils::packageVersion("terra")),
    jsonlite = as.character(utils::packageVersion("jsonlite")),
    ranger = if (requireNamespace("ranger", quietly = TRUE)) as.character(utils::packageVersion("ranger")) else NA_character_),
    files = data.frame(path = paths,
    bytes = file.info(paths)$size, md5 = unname(tools::md5sum(paths))))
}

daily_prepare_recipe <- function(train, predictors) {
  active <- predictors[vapply(train[predictors], function(x) {
    x <- x[is.finite(x)]; length(x) > 1L && stats::sd(x) > 0
  }, logical(1))]
  if (!length(active)) stop("No varying finite training predictors")
  list(predictors = active,
       medians = vapply(train[active], function(x) stats::median(x[is.finite(x)]), numeric(1)),
       ranges = t(vapply(train[active], function(x) range(x[is.finite(x)]), numeric(2))))
}

daily_apply_recipe <- function(data, recipe) {
  x <- data[recipe$predictors]
  for (v in names(x)) x[[v]][!is.finite(x[[v]])] <- recipe$medians[[v]]
  x
}

daily_metrics <- function(y, p, baseline = NULL, lower = NULL, upper = NULL) {
  keep <- is.finite(y) & is.finite(p); y <- y[keep]; p <- p[keep]
  if (!length(y)) stop("No paired values for evaluation")
  denominator <- sum((y - mean(y))^2)
  data.frame(n = length(y), RMSE_ppb = sqrt(mean((p-y)^2)), MAE_ppb = mean(abs(p-y)),
    Bias_ppb = mean(p-y), R2 = if (denominator > 0) 1-sum((p-y)^2)/denominator else NA_real_,
    r = if (length(y)>1 && sd(y)>0 && sd(p)>0) cor(y,p) else NA_real_,
    Baseline_RMSE_ppb = if (is.null(baseline)) NA_real_ else sqrt(mean((baseline[keep]-y)^2)),
    PI90_coverage = if (is.null(lower)) NA_real_ else mean(y >= lower[keep] & y <= upper[keep]),
    PI90_mean_width_ppb = if (is.null(lower)) NA_real_ else mean(upper[keep]-lower[keep]))
}

daily_spatial_folds <- function(data, cfg) {
  size <- cfg$gapfill$spatial_block_degrees; k <- as.integer(cfg$gapfill$cv_folds)
  block <- paste(floor((data$x-cfg$study$bbox$west)/size), floor((data$y-cfg$study$bbox$south)/size), sep = "_")
  counts <- table(block)
  if (length(counts) < k) stop("Too few occupied spatial blocks")
  set.seed(as.integer(cfg$gapfill$seed))
  order <- names(counts)[order(-as.numeric(counts), runif(length(counts)))]
  loads <- numeric(k); assignments <- setNames(integer(length(counts)), names(counts))
  for (b in order) { f <- which.min(loads); assignments[[b]] <- f; loads[f] <- loads[f]+counts[[b]] }
  data.frame(block_id = block, fold = unname(assignments[block]))
}

# Preserve observations; flag predictions even on completely unobserved dates.
daily_combine <- function(observed, prediction) {
  observed_ok <- is.finite(observed); predicted_ok <- !observed_ok & is.finite(prediction)
  result <- observed; result[predicted_ok] <- prediction[predicted_ok]
  list(value = result, source = ifelse(observed_ok, 1L, ifelse(predicted_ok, 2L, 0L)))
}
