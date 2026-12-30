#!/usr/bin/env Rscript
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if(length(args)) args[1] else "config/study.json",simplifyVector=FALSE)
paths <- daily_paths(cfg); calendar <- daily_calendar(cfg); static <- daily_static(cfg)
receipt <- readRDS(daily_require(file.path(paths$inputs,"receipt.rds")))
stopifnot(identical(receipt,daily_receipt(cfg,receipt$files$path)))
counts <- setNames(integer(length(unique(calendar$season))), unique(calendar$season))
sums <- lapply(counts,function(x) numeric(length(static$cells)))
for (i in seq_len(nrow(calendar))) {
  date <- calendar$date[i]; s <- calendar$season[i]
  input <- terra::rast(daily_require(file.path(paths$inputs,paste0(date,".tif"))))
  output <- terra::rast(daily_require(file.path(paths$filled,paste0(date,".tif"))))
  daily_same_grid(static$mask,input,date); daily_same_grid(static$mask,output,date)
  x <- as.data.frame(terra::values(input))[static$cells,]
  y <- as.data.frame(terra::values(output))[static$cells,]
  obs <- is.finite(x$xch4_observed_ppb); pred <- !obs
  stopifnot(all(is.finite(y$XCH4_gapfilled_ppb)),all(y$data_source_code[obs]==1),all(y$data_source_code[pred]==2),
    all(y$XCH4_gapfilled_ppb[obs]==x$xch4_observed_ppb[obs]),
    all(y$RF_p05_ppb[pred]<=y$RF_p50_ppb[pred]), all(y$RF_p50_ppb[pred]<=y$RF_p95_ppb[pred]))
  sums[[s]] <- sums[[s]]+y$XCH4_gapfilled_ppb; counts[s] <- counts[s]+1L
}
for(s in names(counts)) {
  r <- terra::rast(daily_require(file.path(paths$seasonal,paste0(s,".tif"))))
  daily_same_grid(static$mask,r,s); x <- as.data.frame(terra::values(r))[static$cells,]
  stopifnot(all(x$contributing_day_count==counts[s]),
    all(x$observed_day_count+x$predicted_day_count==counts[s]),
    max(abs(x$XCH4_gapfilled_ppb-sums[[s]]/counts[s]))<.001)
}
training <- readRDS(file.path(paths$inputs,"observed_training.rds"))
key <- function(x) paste(x$cell,x$date)
for(f in c("spatial_cv_predictions.csv","temporal_cv_predictions.csv")) {
  p <- read.csv(daily_require(file.path(paths$reports,f)))
  stopifnot(!anyDuplicated(key(p)),setequal(key(p),key(training)),all(is.finite(p$predicted_ppb)))
}
folds <- read.csv(daily_require(file.path(paths$reports,"fold_assignments.csv")))
stopifnot(all(tapply(folds$fold,folds$cell,function(x) length(unique(x)))==1L))
bundle <- readRDS(daily_require(file.path(paths$model,"model_and_recipe.rds")))
stopifnot(bundle$training_rows==nrow(training),identical(bundle$config,cfg))
model_receipt <- readRDS(daily_require(file.path(paths$model,"receipt.rds")))
stopifnot(identical(model_receipt,daily_receipt(cfg,model_receipt$files$path)))
daily_atomic_csv(data.frame(check=c("all_calendar_days","observations_preserved","complete_seasonal_means",
  "spatial_and_temporal_predictions_complete","locations_exclusive_to_spatial_folds","final_refit_uses_all_observations"),
  passed=TRUE),file.path(paths$reports,"validation_checks.csv"))
cat("Validated",nrow(calendar),"daily maps and",length(counts),"exact-season means.\n")
