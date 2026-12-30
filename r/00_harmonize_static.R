#!/usr/bin/env Rscript
# Rebuild static fractional inputs only when their local sources/config change.
args <- commandArgs(trailingOnly = TRUE)
config_file <- if(length(args)) args[1] else "config/study.json"
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(config_file,simplifyVector=FALSE)
raw <- cfg$paths$raw
modis <- list.files(file.path(raw,"modis"),"\\.hdf$",full.names=TRUE)
lulc <- list.files(file.path(raw,"sentinel2_lulc"),"_2024\\.tif$",full.names=TRUE)
if(!length(modis)||!length(lulc)) stop("Daily pipeline requires local authoritative MODIS and annual LULC tiles; use the documented acquisition targets first")
inputs <- c(modis,lulc,cfg$boundary$local_file,"r/02_harmonize.R","r/00_harmonize_static.R")
static_cfg <- cfg[c("study","paths","boundary","modis","sentinel2_lulc")]
receipt <- daily_receipt(static_cfg,inputs)
dir.create(cfg$paths$processed,recursive=TRUE,showWarnings=FALSE)
receipt_file <- file.path(cfg$paths$processed,"static_inputs_receipt.rds")
outputs <- file.path(cfg$paths$processed,c("Malaysia_005deg_mask.tif","MODIS_005deg_Fractional_LULC.tif","AnnualLULC10m_005deg_Fractional_LULC.tif"))
if(file.exists(receipt_file)&&all(file.exists(outputs))) {
  old <- readRDS(receipt_file)
  if(identical(old$input,receipt)&&identical(old$output_md5,unname(tools::md5sum(outputs)))) {
    cat("Static fractional inputs are unchanged\n");quit(status=0)
  }
}
for(component in c("modis","lulc")) {
  status <- system2(file.path(R.home("bin"),"Rscript"),shQuote(c("r/02_harmonize.R",config_file,component)))
  if(status!=0L) stop("Static harmonisation failed: ",component)
}
invisible(daily_static(cfg))
daily_atomic_rds(list(input=receipt,output_md5=unname(tools::md5sum(outputs))),receipt_file)
cat("Static fractional inputs prepared and fingerprinted\n")
