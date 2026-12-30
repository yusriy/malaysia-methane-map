#!/usr/bin/env Rscript
args <- commandArgs(trailingOnly = TRUE)
source("r/daily_common.R")
cfg <- jsonlite::fromJSON(if (length(args)) args[1] else "config/study.json", simplifyVector = FALSE)
paths <- daily_paths(cfg); seasons <- vapply(cfg$study$seasons, `[[`, "", "name")
dir.create(paths$figures, recursive = TRUE, showWarnings = FALSE)
labels <- c(NEM="Northeast monsoon",TRANS1="Inter-monsoon 1",SWM="Southwest monsoon",TRANS2="Inter-monsoon 2")
data <- do.call(rbind, lapply(seasons, function(s) {
  r <- terra::rast(daily_require(file.path(paths$seasonal, paste0(s,".tif"))))
  d <- terra::as.data.frame(r, xy=TRUE, na.rm=FALSE)
  d <- d[is.finite(d$XCH4_gapfilled_ppb),]; d$season <- s; d
}))
data$season <- factor(labels[data$season], levels = unname(labels[seasons]))
theme <- ggplot2::theme_minimal(base_size=11)+ggplot2::theme(panel.grid=ggplot2::element_blank(),
  axis.title=ggplot2::element_blank(),legend.position="bottom",strip.text=ggplot2::element_text(face="bold"))
legend_guide <- ggplot2::guides(fill=ggplot2::guide_colourbar(barwidth=grid::unit(8,"cm"),barheight=grid::unit(.4,"cm")))
map <- function(column,title,subtitle,legend,option="C",limits=NULL) {
  data$value <- data[[column]]
  ggplot2::ggplot(data,ggplot2::aes(x=x,y=y,fill=value))+
    ggplot2::geom_tile(width=cfg$study$grid_resolution_degrees,height=cfg$study$grid_resolution_degrees)+
    ggplot2::facet_wrap(~season,ncol=2)+ggplot2::coord_equal(expand=FALSE)+
    ggplot2::scale_fill_viridis_c(option=option,direction=-1,name=legend,limits=limits)+
    ggplot2::labs(title=title,subtitle=subtitle)+theme+legend_guide
}
p <- map("XCH4_gapfilled_ppb","Seasonal methane from daily gap filling",
  "Source-based inputs | fractional land cover | all calendar days | exact monsoon dates","XCH4 (ppb)")
ggplot2::ggsave(file.path(paths$figures,"daily_to_seasonal_xch4.png"),p,width=12,height=7.5,dpi=300,bg="white")
ggplot2::ggsave(file.path(paths$figures,"daily_to_seasonal_xch4.pdf"),p,width=12,height=7.5)
p <- map("observed_day_fraction","Observational support for each seasonal cell",
  "Fraction of calendar days with actual TROPOMI observations; remaining days are predictions","Observed-day fraction",limits=c(0,1))
ggplot2::ggsave(file.path(paths$figures,"observed_day_fraction.png"),p,width=12,height=7.5,dpi=300,bg="white")
p <- map("mean_daily_prediction_PI90_width_ppb","Daily prediction uncertainty, averaged within each season",
  "Mean daily P95–P5 width on predicted days; this is NOT an interval for the seasonal mean","Mean daily width (ppb)","magma")
ggplot2::ggsave(file.path(paths$figures,"mean_daily_uncertainty.png"),p,width=12,height=7.5,dpi=300,bg="white")
coverage <- read.csv(daily_require(file.path(paths$reports,"daily_gapfill_coverage.csv")))
coverage$date <- as.Date(coverage$date)
p <- ggplot2::ggplot(coverage,ggplot2::aes(x=date,y=observed_pct))+
  ggplot2::geom_line(colour="#2166AC",linewidth=.4)+ggplot2::theme_minimal(base_size=11)+
  ggplot2::labs(title="Daily observed methane coverage over Malaysia",subtitle="All other Malaysia cells are model predictions",
    x=NULL,y="Observed cells (%)")
ggplot2::ggsave(file.path(paths$figures,"daily_observed_coverage.png"),p,width=12,height=4,dpi=200,bg="white")
# One map per day, with a fixed colour scale across all dates for honest comparison.
daily_dir <- file.path(paths$figures,"dates"); dir.create(daily_dir,showWarnings=FALSE)
colour_limits <- c(Inf,-Inf)
calendar <- daily_calendar(cfg)
for (d in calendar$date) {
  r <- terra::rast(daily_require(file.path(paths$filled,paste0(d,".tif"))))[["XCH4_gapfilled_ppb"]]
  colour_limits <- range(c(colour_limits,terra::values(r)),finite=TRUE)
}
for (i in seq_len(nrow(calendar))) {
  date <- calendar$date[i]; r <- terra::rast(file.path(paths$filled,paste0(date,".tif")))[["XCH4_gapfilled_ppb"]]
  d <- terra::as.data.frame(r,xy=TRUE,na.rm=TRUE); names(d)[3] <- "value"
  observed <- coverage$observed_pct[match(date,as.character(coverage$date))]
  p <- ggplot2::ggplot(d,ggplot2::aes(x=x,y=y,fill=value))+
    ggplot2::geom_tile(width=cfg$study$grid_resolution_degrees,height=cfg$study$grid_resolution_degrees)+ggplot2::coord_equal(expand=FALSE)+
    ggplot2::scale_fill_viridis_c(option="C",direction=-1,limits=colour_limits,name="XCH4 (ppb)")+
    ggplot2::labs(title=paste("Daily methane reconstruction:",date),
      subtitle=sprintf("%.2f%% of Malaysia cells observed; remaining cells predicted",observed))+theme+legend_guide
  ggplot2::ggsave(file.path(daily_dir,paste0(date,".png")),p,width=10,height=4,dpi=120,bg="white")
}
cat("Daily and seasonal figures written to",paths$figures,"\n")
