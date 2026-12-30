# Small offline checks for scientific invariants; no source downloads or model run.
source("r/daily_common.R")
cfg <- jsonlite::fromJSON("config/study.json", simplifyVector = FALSE)
cal <- daily_calendar(cfg)
stopifnot(nrow(cal) == 360, !anyDuplicated(cal$date))
for (pair in list(c("2024-03-28", "NEM"), c("2024-03-29", "TRANS1"),
  c("2024-05-16", "TRANS1"), c("2024-05-17", "SWM"),
  c("2024-09-23", "SWM"), c("2024-09-24", "TRANS2"), c("2024-11-04", "TRANS2"))) {
  stopifnot(cal$season[match(pair[1], cal$date)] == pair[2])
}
bad <- cfg; bad$study$seasons[[2]]$start <- "2024-03-28"
stopifnot(inherits(try(daily_calendar(bad), silent = TRUE), "try-error"))

# Test-only extremes cannot alter the training imputer or active predictors.
train <- data.frame(a = c(1, 3, NA), b = c(2, 2, 2), c = c(NA, NA, NA))
recipe <- daily_prepare_recipe(train, names(train))
stopifnot(identical(recipe$predictors, "a"), recipe$medians[["a"]] == 2)
test <- data.frame(a = c(NA, 10000), b = c(3, 4), c = c(5, 6))
stopifnot(identical(daily_apply_recipe(test, recipe)$a, c(2, 10000)))

# Repeated days at a location must never cross spatial folds.
d <- expand.grid(x = seq(100, 118, by = 2), y = c(2, 6), date = c("2024-01-01", "2024-06-01"))
folds <- daily_spatial_folds(d, cfg)
stopifnot(all(tapply(folds$fold, paste(d$x, d$y), function(x) length(unique(x))) == 1))
stopifnot(length(unique(folds$fold)) == 5)

# A wholly missing day gets predictions; real observations cannot be overwritten.
a <- daily_combine(c(1800, NA, NA), c(1900, 1910, NA))
stopifnot(identical(a$source, c(1L, 2L, 0L)), a$value[1] == 1800, a$value[2] == 1910)
stopifnot(all(daily_combine(c(NA, NA), c(1900, 1910))$source == 2))
m <- daily_metrics(c(1,2,3), c(1,2,4), rep(2,3), c(0,1,3.5), c(2,3,5))
stopifnot(abs(m$RMSE_ppb-sqrt(1/3)) < 1e-12, abs(m$PI90_coverage-2/3) < 1e-12)

# Float32 outputs preserve observed values when read back and have exact grid geometry.
tmp <- tempfile(fileext = ".tif")
grid <- terra::rast(nrows=2, ncols=2, xmin=0, xmax=2, ymin=0, ymax=2, crs="EPSG:4326")
daily_write_grid(grid, c(1,3), data.frame(observed=c(1800,1900), code=c(1,2)), tmp)
r <- terra::rast(tmp); daily_same_grid(grid,r,"test")
stopifnot(identical(names(r),c("observed","code")), terra::values(r)[1,1]==1800,
  all(is.na(terra::values(r)[c(2,4),])))
unlink(tmp)

# Preserve an unmapped remainder without inflating the known fractions; ignore
# floating-point noise, and retain an entirely missing vector as missing.
directory <- tempfile(); dir.create(directory)
small <- cfg; small$paths$processed <- directory
small$study$bbox <- list(west=0,east=2,south=0,north=2)
small$study$grid_resolution_degrees <- 1
terra::values(grid) <- 1
terra::writeRaster(grid,file.path(directory,"Malaysia_005deg_mask.tif"))
for(item in list(c("MODIS_frac_","MODIS_005deg_Fractional_LULC.tif"),
                 c("LULC10_frac_","AnnualLULC10m_005deg_Fractional_LULC.tif"))) {
  r <- terra::rast(grid,nlyrs=7)
  x <- matrix(0,4,7); x[,1] <- c(.7,1-1e-8,1,NA); x[4,] <- NA
  terra::values(r) <- x
  names(r) <- paste0(item[1],c("forest","shrub_grass","wetland","cropland","urban","barren","water"))
  terra::writeRaster(r,file.path(directory,item[2]))
}
st <- daily_static(small)$table
stopifnot(abs(st$LULC10_frac_forest[1]-.7)<1e-6,
  abs(st$LULC10_frac_unmapped[1]-.3)<1e-6,
  st$MODIS_frac_unmapped[2]==0,is.na(st$MODIS_frac_unmapped[4]))
unlink(directory,recursive=TRUE)
cat("Daily scientific invariant checks passed\n")
