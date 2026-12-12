#!/usr/bin/env Rscript

# Convert locally available S5P L2 CH4 orbit files into the four filtered CSVs
# expected by the harmonisation stage. This script performs no downloads.

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args) >= 1) args[[1]] else "config/study.json"
input_dir <- if (length(args) >= 2) args[[2]] else "data/raw/tropomi"

required <- c("jsonlite", "ncdf4")
missing <- required[!vapply(required, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) {
  stop("Install required R package(s): ", paste(missing, collapse = ", "))
}

cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
bbox <- if (!is.null(cfg$tropomi$procurement_bbox)) cfg$tropomi$procurement_bbox else cfg$study$bbox
seasons <- cfg$study$seasons
qa_min <- cfg$tropomi$qa_min_exclusive
out_dir <- file.path(cfg$paths$interim, "tropomi_csv")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

output_files <- setNames(
  file.path(out_dir, paste0("TROPOMI_XCH4_", vapply(seasons, `[[`, "", "name"), "_Malaysia_Only.csv")),
  vapply(seasons, `[[`, "", "name")
)
unlink(output_files)

find_var <- function(nc, leaf_name) {
  available <- names(nc$var)
  exact <- available[available == leaf_name]
  grouped <- available[endsWith(available, paste0("/", leaf_name))]
  hit <- c(exact, grouped)
  if (!length(hit)) stop("Variable not found: ", leaf_name)
  hit[[1]]
}

season_for_date <- function(value) {
  observed <- as.Date(value)
  for (season in seasons) {
    if (observed >= as.Date(season$start) && observed < as.Date(season$end_exclusive)) {
      return(season$name)
    }
  }
  NA_character_
}

date_from_filename <- function(path) {
  name <- basename(path)
  match <- regexec("CH4____([0-9]{8})T", name)
  parts <- regmatches(name, match)[[1]]
  if (length(parts) != 2) stop("Cannot parse acquisition date from ", name)
  as.Date(parts[[2]], "%Y%m%d")
}

files <- sort(list.files(input_dir, pattern = "\\.nc$", full.names = TRUE))
if (!length(files)) stop("No .nc files found in ", input_dir)

counts <- setNames(integer(length(output_files)), names(output_files))
for (file in files) {
  acquisition_date <- date_from_filename(file)
  season <- season_for_date(acquisition_date)
  if (is.na(season)) next

  nc <- ncdf4::nc_open(file)
  arrays <- tryCatch(
    list(
      lon = as.vector(ncdf4::ncvar_get(nc, find_var(nc, "longitude"))),
      lat = as.vector(ncdf4::ncvar_get(nc, find_var(nc, "latitude"))),
      xch4 = as.vector(ncdf4::ncvar_get(nc, find_var(nc, cfg$tropomi$xch4_variable))),
      qa = as.vector(ncdf4::ncvar_get(nc, find_var(nc, cfg$tropomi$qa_variable)))
    ),
    finally = ncdf4::nc_close(nc)
  )
  lon <- arrays$lon
  lat <- arrays$lat
  xch4 <- arrays$xch4
  qa <- arrays$qa

  if (length(unique(c(length(lon), length(lat), length(xch4), length(qa)))) != 1) {
    stop("Coordinate/data length mismatch in ", basename(file))
  }
  keep <- is.finite(lon) & is.finite(lat) & is.finite(xch4) & is.finite(qa) &
    lon >= bbox$west & lon <= bbox$east & lat >= bbox$south & lat <= bbox$north &
    qa > qa_min
  if (!any(keep)) next

  result <- data.frame(
    lon = lon[keep],
    lat = lat[keep],
    xch4_ppb = xch4[keep],
    qa_value = qa[keep],
    acquisition_date = format(acquisition_date),
    source_file = basename(file),
    stringsAsFactors = FALSE
  )
  destination <- output_files[[season]]
  write.table(
    result,
    destination,
    sep = ",",
    row.names = FALSE,
    col.names = !file.exists(destination),
    append = file.exists(destination),
    quote = TRUE
  )
  counts[[season]] <- counts[[season]] + nrow(result)
}

cat("Filtered TROPOMI rows written:\n")
for (season in names(counts)) cat(sprintf("  %-6s %d\n", season, counts[[season]]))
