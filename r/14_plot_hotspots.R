#!/usr/bin/env Rscript
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if (length(args)) args[1] else "config/study.json", simplifyVector = FALSE)
settings <- jsonlite::fromJSON("config/hotspots.json")
static <- daily_static(cfg)
out <- file.path(cfg$paths$outputs, "hotspots")
figures <- file.path(cfg$paths$outputs, "figures", "hotspots")
processed <- file.path(cfg$paths$processed, "hotspots")
for (p in c(figures, processed)) dir.create(p, recursive = TRUE, showWarnings = FALSE)
receipt <- readRDS(daily_require(file.path(out, "input_receipt.rds")))
if (!identical(receipt, daily_receipt(cfg, receipt$files$path))) stop("Stale hotspot inputs; rerun preparation")
cells <- read.csv(file.path(out, "input_cells.csv"))
primary <- read.csv(file.path(out, paste0("local_statistics_", settings$primary_radius_km, "km.csv")))
regional <- read.csv(file.path(out, "local_statistics_regional_reference.csv"))
sensitivity <- read.csv(file.path(out, "sensitivity_cells.csv"))
agreement <- read.csv(file.path(out, "agreement_summary.csv"))
stopifnot(identical(as.integer(cells$cell), as.integer(static$cells)), identical(cells$cell, primary$cell),
  identical(cells$cell, regional$cell), identical(cells$cell, sensitivity$cell),
  all(primary$agreed_hot_bh == (primary$gi_hot_bh == 1 & primary$moran_hh_bh == 1)),
  all(primary$agreement_code[primary$neighbor_count == 0] == 4))
main <- agreement[agreement$analysis == paste0("national_", settings$primary_radius_km, "km"), ]
stopifnot(nrow(main) == 1, main$agreed_hot_cells == sum(primary$agreed_hot_bh),
  abs(main$agreed_hot_area_km2 - sum(cells$area_km2[primary$agreed_hot_bh == 1])) < .001)
bands <- primary[c("gi_z", "gi_p", "gi_q_bh", "gi_q_by", "local_I", "moran_p", "moran_q_bh", "moran_q_by",
  "neighbor_count", "gi_hot_bh", "moran_hh_bh", "agreed_hot_bh", "agreed_hot_by", "agreement_code")]
bands$agreed_hot_radius_count <- sensitivity$agreed_hot_radius_count
bands$agreed_hot_regional_reference <- regional$agreed_hot_bh
daily_write_grid(static$mask, static$cells, bands, file.path(processed, "study_period_hotspots.tif"))
boundary <- terra::project(terra::vect(cfg$boundary$local_file), terra::crs(static$mask))
lines <- terra::geom(boundary, df = TRUE)
lines$group <- interaction(lines$geom, lines$part, lines$hole)
base <- function(data, title, subtitle, caption) {
  ggplot2::ggplot(data, ggplot2::aes(x, y, fill = class)) +
    ggplot2::geom_tile(width = cfg$study$grid_resolution_degrees, height = cfg$study$grid_resolution_degrees, show.legend = TRUE) +
    ggplot2::geom_path(data = lines, ggplot2::aes(x, y, group = group), inherit.aes = FALSE, colour = "#475569", linewidth = .15) +
    ggplot2::coord_equal(xlim = c(cfg$study$bbox$west, cfg$study$bbox$east), ylim = c(cfg$study$bbox$south, cfg$study$bbox$north), expand = FALSE) +
    ggplot2::scale_x_continuous(breaks = seq(100, 120, 5), labels = function(x) paste0(x, " E")) +
    ggplot2::scale_y_continuous(breaks = c(1, 3, 5, 7), labels = function(x) paste0(x, " N")) +
    ggplot2::labs(title = title, subtitle = subtitle, caption = caption, x = NULL, y = NULL, fill = NULL) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(panel.grid = ggplot2::element_blank(), panel.background = ggplot2::element_rect(fill = "#f1f5f9", colour = NA),
      legend.position = "bottom", plot.title = ggplot2::element_text(face = "bold", size = 18),
      plot.caption = ggplot2::element_text(hjust = 0, size = 10), plot.margin = ggplot2::margin(15, 18, 15, 18))
}
labels <- c("Neither", "Both methods", "Gi* only", "Local Moran HH only", "No neighbours")
colours <- setNames(c("#dce1e6", "#3b0f70", "#f39c34", "#008b8b", "#575757"), labels)
d <- cells; d$class <- factor(labels[primary$agreement_code+1], levels = labels)
p <- base(d, "Malaysia | Methane hotspot agreement",
  "2023-11-11 to 2024-11-04 | Full-period reconstruction | 10 km | BH-adjusted p <= 0.05",
  sprintf("Both methods: %s cells, %.2f%% of mapped land area. Hotspot overlap (Jaccard): %.1f%%.\nStatistical concentration clusters on a model-assisted surface; agreement is not independent validation of emission sources.",
    format(main$agreed_hot_cells, big.mark = ","), main$agreed_hot_percent_total_Malaysia_area, 100*main$hotspot_jaccard)) +
  ggplot2::scale_fill_manual(values = colours, drop = FALSE)
ggplot2::ggsave(file.path(figures, "hotspot_agreement.png"), p, width = 13, height = 6.4, dpi = 200, bg = "white")
ggplot2::ggsave(file.path(figures, "hotspot_agreement.pdf"), p, width = 13, height = 6.4, bg = "white")
d$class <- factor(sensitivity$agreed_hot_radius_count, levels = 0:3, labels = c("0 radii", "1 radius", "2 radii", "All 3 radii"))
p <- base(d, "Malaysia | Hotspot neighbourhood sensitivity", "Agreement between both methods at 10, 20 and 30 km",
  "Counts show the number of neighbourhood sizes classifying a cell as a hotspot under both methods.\nEach radius uses its own BH correction; this is sensitivity analysis, not a confidence or probability map.") +
  ggplot2::scale_fill_manual(values = c("#dce1e6", "#c9b3e6", "#8865ba", "#3b0f70"), drop = FALSE)
ggplot2::ggsave(file.path(figures, "hotspot_radius_sensitivity.png"), p, width = 13, height = 6.4, dpi = 200, bg = "white")
reg_code <- ifelse(primary$agreed_hot_bh == 1 & regional$agreed_hot_bh == 1, "Both references",
  ifelse(primary$agreed_hot_bh == 1, "National reference only", ifelse(regional$agreed_hot_bh == 1, "Regional reference only", "Neither")))
d$class <- factor(reg_code, levels = c("Neither", "Both references", "National reference only", "Regional reference only"))
p <- base(d, "Malaysia | Hotspot reference-area sensitivity", "10 km | National reference versus separate Peninsular and Borneo references",
  "Regional tests compare each cell with its own region; BH correction is then applied across all testable cells.\nChanging the geographic reference changes the meaning of 'relatively high'.") +
  ggplot2::scale_fill_manual(values = c("#dce1e6", "#3b0f70", "#f39c34", "#008b8b"), drop = FALSE)
ggplot2::ggsave(file.path(figures, "hotspot_reference_sensitivity.png"), p, width = 13, height = 6.4, dpi = 200, bg = "white")

evidence <- read.csv(file.path(out, "factor_evidence_comparison.csv"))
display <- c("LULC10_frac_urban", "MODIS_frac_urban", "LULC10_frac_cropland", "MODIS_frac_cropland",
  "LULC10_frac_forest", "MODIS_frac_forest", "T2M", "BLH", "SP", "SWVL1", "TCC", "TP", "WS10")
names_display <- c("10 m LULC: urban", "MODIS: urban", "10 m LULC: cropland", "MODIS: cropland",
  "10 m LULC: forest", "MODIS: forest", "Temperature", "Boundary-layer height", "Surface pressure",
  "Soil moisture", "Cloud cover", "Precipitation", "10 m wind speed")
e <- evidence[match(display, evidence$predictor), ]; stopifnot(!anyNA(e$predictor))
plot <- rbind(data.frame(predictor = names_display, metric = "Hotspot vs other cells\nStandardised mean difference",
  value = e$standardized_difference, lower = e$simultaneous_95_lower_map, upper = e$simultaneous_95_upper_map),
  data.frame(predictor = names_display, metric = "Measured methane only\nRegion/season-adjusted rank correlation",
  value = e$adjusted_rank_correlation, lower = e$simultaneous_95_lower_observed, upper = e$simultaneous_95_upper_observed))
plot$predictor <- factor(plot$predictor, levels = rev(names_display))
p <- ggplot2::ggplot(plot, ggplot2::aes(value, predictor)) +
  ggplot2::geom_vline(xintercept = 0, colour = "#94a3b8", linetype = 2) +
  ggplot2::geom_errorbar(ggplot2::aes(xmin = lower, xmax = upper), orientation = "y", width = .2, colour = "#8865ba") +
  ggplot2::geom_point(colour = "#3b0f70", size = 2) + ggplot2::facet_wrap(~metric, scales = "free_x", ncol = 2) +
  ggplot2::theme_minimal(base_size = 12) +
  ggplot2::theme(panel.grid.minor = ggplot2::element_blank(), plot.title = ggplot2::element_text(face = "bold"), plot.caption = ggplot2::element_text(hjust = 0)) +
  ggplot2::labs(title = "Weather and land-cover associations with methane", x = "Association estimate (different scales by panel)", y = NULL,
    subtitle = "Primary 10 km hotspots | Fixed annual land-cover fractions | Source-derived ERA5",
    caption = "Bars: exploratory simultaneous 95% spatial-block bootstrap bands across all tested predictors.\nLeft: area-weighted map contrasts. Right: actual observed cell-days, adjusted for region x season. Associations do not establish causes.")
ggplot2::ggsave(file.path(figures, "factor_associations.png"), p, width = 13, height = 8, dpi = 200, bg = "white")
ggplot2::ggsave(file.path(figures, "factor_associations.pdf"), p, width = 13, height = 8, bg = "white")
capture.output(sessionInfo(), file = file.path(out, "R_sessionInfo.txt"))
cat("Validated classifications and area counts; hotspot rasters and figures written to", figures, "\n")
