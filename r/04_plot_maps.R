#!/usr/bin/env Rscript

# Create the publication-ready four-season TROPOMI XCH4 map.

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args) >= 1) args[[1]] else "config/study.json"
for (pkg in c("jsonlite", "terra", "ggplot2", "scales")) {
  if (!requireNamespace(pkg, quietly = TRUE)) stop("Install R package: ", pkg)
}
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
seasons <- vapply(cfg$study$seasons, `[[`, "", "name")
files <- file.path(cfg$paths$processed, paste0("TROPOMI_005deg_", seasons, ".tif"))
missing <- files[!file.exists(files)]
if (length(missing)) stop("Missing harmonised TROPOMI file(s): ", paste(missing, collapse = ", "))

raster <- terra::rast(files)
names(raster) <- seasons
wide <- terra::as.data.frame(raster, xy = TRUE, na.rm = FALSE)
long <- reshape(
  wide, varying = seasons, v.names = "xch4_ppb", timevar = "season",
  times = seasons, direction = "long"
)
labels <- c(
  NEM = "Northeast monsoon",
  TRANS1 = "Inter-monsoon 1",
  SWM = "Southwest monsoon",
  TRANS2 = "Inter-monsoon 2"
)
long$season <- factor(labels[as.character(long$season)], levels = unname(labels[seasons]))
finite <- long$xch4_ppb[is.finite(long$xch4_ppb)]
if (!length(finite)) stop("No finite XCH4 values found")
limits <- range(finite)

plot <- ggplot2::ggplot(long, ggplot2::aes(x = x, y = y, fill = xch4_ppb)) +
  ggplot2::geom_raster() +
  ggplot2::facet_wrap(~season, ncol = 2) +
  ggplot2::scale_fill_viridis_c(
    option = "C", limits = limits, na.value = "grey92",
    name = expression(XCH[4] ~ "(ppb)"), labels = scales::label_number(accuracy = 1)
  ) +
  ggplot2::labs(
    title = "Seasonal column-averaged methane over Malaysia",
    subtitle = "Sentinel-5P/TROPOMI bias-corrected XCH4, 0.05-degree grid",
    x = "Longitude (degrees east)", y = "Latitude (degrees north)",
    caption = "Cells show the arithmetic mean of valid TROPOMI observations; QA > 0.5."
  ) +
  ggplot2::theme_minimal(base_size = 11) +
  ggplot2::theme(
    panel.grid.minor = ggplot2::element_blank(),
    strip.text = ggplot2::element_text(face = "bold"),
    plot.title = ggplot2::element_text(face = "bold"),
    legend.position = "right"
  )

b <- cfg$study$bbox
if (requireNamespace("sf", quietly = TRUE) && requireNamespace("rnaturalearth", quietly = TRUE)) {
  outline <- rnaturalearth::ne_countries(country = "Malaysia", scale = "medium", returnclass = "sf")
  plot <- plot +
    ggplot2::geom_sf(data = outline, fill = NA, color = "black", linewidth = 0.35, inherit.aes = FALSE) +
    ggplot2::coord_sf(xlim = c(b$west, b$east), ylim = c(b$south, b$north), expand = FALSE)
} else {
  message("Optional sf/rnaturalearth packages unavailable; plotting without national outline")
  plot <- plot + ggplot2::coord_fixed(
    xlim = c(b$west, b$east), ylim = c(b$south, b$north), ratio = 1, expand = FALSE
  )
}

figure_dir <- file.path(cfg$paths$outputs, "figures")
dir.create(figure_dir, recursive = TRUE, showWarnings = FALSE)
png_file <- file.path(figure_dir, "tropomi_xch4_seasonal_map.png")
pdf_file <- file.path(figure_dir, "tropomi_xch4_seasonal_map.pdf")
ggplot2::ggsave(
  png_file, plot, width = cfg$processing$plot_width_in,
  height = cfg$processing$plot_height_in, dpi = cfg$processing$plot_dpi, bg = "white"
)
ggplot2::ggsave(
  pdf_file, plot, width = cfg$processing$plot_width_in,
  height = cfg$processing$plot_height_in, device = "pdf"
)

summary <- do.call(rbind, lapply(seasons, function(season) {
  values <- terra::values(raster[[season]], mat = FALSE)
  values <- values[is.finite(values)]
  data.frame(
    season = season, non_missing_cells = length(values),
    min_ppb = min(values), mean_ppb = mean(values), max_ppb = max(values)
  )
}))
write.csv(summary, file.path(cfg$paths$outputs, "tropomi_seasonal_summary.csv"), row.names = FALSE)
print(summary, row.names = FALSE)
cat("Wrote", png_file, "and", pdf_file, "\n")
