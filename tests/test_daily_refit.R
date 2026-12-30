# Optional data-dependent reproducibility check. Repeats model fitting from the
# saved observed source-derived cell-days; never rewrites production models/maps.
args <- commandArgs(trailingOnly=TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if(length(args)) args[1] else "config/study.json",simplifyVector=FALSE)
paths <- daily_paths(cfg); settings <- cfg$daily_gapfill; seed <- as.integer(cfg$gapfill$seed)
observed <- readRDS(daily_require(file.path(paths$inputs,"observed_training.rds")))
fractions <- grep("^(MODIS|LULC10)_frac_",names(observed),value=TRUE)
fractions <- fractions[!endsWith(fractions,paste0("_",cfg$gapfill$exclude_compositional_reference))]
predictors <- c("U10","V10","T2M","BLH","SP","SWVL1","TCC","TP",fractions)
invisible(loadNamespace("ranger"))
# Reuse only the two production function definitions, not the top-level pipeline.
for(e in parse("r/08_gapfill_daily.R")) {
  if(is.call(e)&&identical(e[[1]],as.name("<-"))&&is.symbol(e[[2]])&&
     as.character(e[[2]]) %in% c("fit_model","predict_model")) eval(e)
}
stopifnot(exists("fit_model"),exists("predict_model"))
observed <- cbind(observed,daily_spatial_folds(observed,cfg))
for(f in sort(unique(observed$fold))) {
  m <- fit_model(observed[observed$fold!=f,])
  invisible(predict_model(m,observed[observed$fold==f,]))
}
for(s in vapply(cfg$study$seasons,`[[`,"","name")) {
  m <- fit_model(observed[observed$season!=s,])
  invisible(predict_model(m,observed[observed$season==s,]))
}
fresh <- fit_model(observed)
saved <- readRDS(daily_require(file.path(paths$model,"model_and_recipe.rds")))
stopifnot(identical(fresh$recipe,saved$recipe),identical(fresh$model$forest,saved$model$forest),
  identical(fresh$model$random.node.values,saved$model$random.node.values))
message <- "PASS: clean refit exactly matches saved forest, quantile samples and preprocessing recipe."
writeLines(message,file.path(paths$reports,"clean_refit_check.txt"))
cat(message,"\n")
