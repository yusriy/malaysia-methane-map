#!/usr/bin/env Rscript

packages <- c("jsonlite", "terra", "ggplot2", "scales", "viridisLite", "ranger", "treeshap")
optional <- c("sf", "rnaturalearth")
missing <- packages[!vapply(packages, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) install.packages(missing, repos = "https://cloud.r-project.org")

optional_missing <- optional[!vapply(optional, requireNamespace, logical(1), quietly = TRUE)]
if (length(optional_missing)) {
  message("Optional map-outline packages not installed: ", paste(optional_missing, collapse = ", "))
  message("The plot still works without the outline. Install them if system geospatial libraries are available.")
}
