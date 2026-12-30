#!/usr/bin/env Rscript

# Plot corrected seasonal gap-filled methane, uncertainty and SHAP attribution.
# Usage: Rscript r/06_plot_gapfilled.R config/study.json

args <- commandArgs(trailingOnly = TRUE)
config_file <- if (length(args)) args[[1]] else "config/study.json"
for (pkg in c("jsonlite", "terra", "ggplot2", "viridisLite")) {
  if (!requireNamespace(pkg, quietly = TRUE)) stop("Install R package: ", pkg)
}
cfg <- jsonlite::fromJSON(config_file, simplifyVector = FALSE)
seasons <- vapply(cfg$study$seasons, `[[`, "", "name")
gapfill_dir <- file.path(cfg$paths$processed, "gapfilled")
report_dir <- file.path(cfg$paths$outputs, "gapfill")
figure_dir <- file.path(cfg$paths$outputs, "figures")
dir.create(figure_dir, recursive = TRUE, showWarnings = FALSE)

read_band <- function(season, band) {
  path <- file.path(gapfill_dir, paste0("TROPOMI_GapFilled_005deg_", season, ".tif"))
  if (!file.exists(path)) stop("Missing gap-filled raster: ", path)
  raster <- terra::rast(path)[[band]]
  frame <- terra::as.data.frame(raster, xy = TRUE, na.rm = TRUE)
  names(frame)[[3]] <- "value"
  frame$season <- season
  frame
}

gapfilled <- do.call(rbind, lapply(seasons, read_band, band = "XCH4_gapfilled_ppb"))
uncertainty <- do.call(rbind, lapply(seasons, read_band, band = "RF_interval_width_ppb"))
labels <- c(NEM = "Northeast monsoon", TRANS1 = "Inter-monsoon 1", SWM = "Southwest monsoon", TRANS2 = "Inter-monsoon 2")
for (frame_name in c("gapfilled", "uncertainty")) {
  frame <- get(frame_name)
  frame$season <- factor(labels[frame$season], levels = unname(labels[seasons]))
  assign(frame_name, frame)
}

common_theme <- ggplot2::theme_minimal(base_size = 11) +
  ggplot2::theme(
    panel.grid = ggplot2::element_blank(), axis.title = ggplot2::element_blank(),
    strip.text = ggplot2::element_text(face = "bold"), legend.position = "bottom"
  )
cell_size <- as.numeric(cfg$study$grid_resolution_degrees)

p_gapfilled <- ggplot2::ggplot(gapfilled, ggplot2::aes(x = x, y = y, fill = value)) +
  ggplot2::geom_tile(width = cell_size, height = cell_size) + ggplot2::coord_equal(expand = FALSE) +
  ggplot2::facet_wrap(~season, ncol = 2) +
  ggplot2::scale_fill_viridis_c(option = "C", direction = -1, name = "XCH4 (ppb)") +
  ggplot2::labs(
    title = "Random-Forest reconstructed seasonal column methane over Malaysia",
    subtitle = "Observed TROPOMI cells retained; missing cells reconstructed from physical covariates"
  ) + common_theme

p_uncertainty <- ggplot2::ggplot(uncertainty, ggplot2::aes(x = x, y = y, fill = value)) +
  ggplot2::geom_tile(width = cell_size, height = cell_size) + ggplot2::coord_equal(expand = FALSE) +
  ggplot2::facet_wrap(~season, ncol = 2) +
  ggplot2::scale_fill_viridis_c(option = "magma", direction = -1, name = "P90–P10 (ppb)") +
  ggplot2::labs(
    title = "Random-Forest reconstruction uncertainty",
    subtitle = "Width of the 10th–90th percentile quantile-forest interval"
  ) + common_theme

ggplot2::ggsave(file.path(figure_dir, "gapfilled_xch4_seasonal_map.png"), p_gapfilled, width = 12, height = 7.5, dpi = 300, bg = "white")
ggplot2::ggsave(file.path(figure_dir, "gapfilled_xch4_seasonal_map.pdf"), p_gapfilled, width = 12, height = 7.5)
ggplot2::ggsave(file.path(figure_dir, "gapfill_uncertainty_map.png"), p_uncertainty, width = 12, height = 7.5, dpi = 300, bg = "white")

shap_path <- file.path(report_dir, "rf_predictive_SHAP.csv")
if (file.exists(shap_path)) {
  shap <- read.csv(shap_path)
  shap$variable <- factor(shap$variable, levels = rev(shap$variable))
  p_shap <- ggplot2::ggplot(shap, ggplot2::aes(x = variable, y = predictive_attribution_pct)) +
    ggplot2::geom_col(fill = "#2166AC") + ggplot2::coord_flip() +
    ggplot2::labs(
      title = "Random-Forest predictive attribution",
      subtitle = "Mean absolute TreeSHAP; predictive association, not causal contribution",
      x = NULL, y = "Mean absolute SHAP share (%)"
    ) + ggplot2::theme_minimal(base_size = 11)
  ggplot2::ggsave(file.path(figure_dir, "gapfill_predictive_SHAP.png"), p_shap, width = 8.5, height = 6.5, dpi = 300, bg = "white")
}

cat("Gap-filled figures written to", figure_dir, "\n")
