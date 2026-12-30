PYTHON ?= python3
RSCRIPT ?= Rscript
CONFIG ?= config/study.json
DATASET ?= all
REFERENCE ?=
HOTSPOT_PYTHON ?= .venv-hotspot/bin/python

.PHONY: help setup setup-download setup-download-locked check acquisition-plan acquisition-gapfill-plan acquisition-preflight acquisition-status acquisition-manifest plan era5-plan era5-legacy-plan import-supplied download-tropomi download-era5 download-modis download-lulc download-boundary download-tidbrepo prepare-era5 harmonize harmonize-tropomi gapfill plot plot-gapfill validate reproduce-supplied pipeline

help:
	@echo "Safe targets (no large downloads):"
	@echo "  make setup-download     install acquisition-only Python dependencies"
	@echo "  make setup-download-locked  recreate the December 2026 tested versions"
	@echo "  make setup              install all Python/R dependencies"
	@echo "  make check              validate config, manifests and code syntax"
	@echo "  make acquisition-plan   offline plan for observed TROPOMI maps"
	@echo "  make acquisition-gapfill-plan  offline plan including optional predictors"
	@echo "  make acquisition-preflight [DATASET=era5]  check local readiness"
	@echo "  make acquisition-status [DATASET=era5]     inspect local completeness"
	@echo "  make acquisition-manifest  validate all inputs and record SHA-256 hashes"
	@echo "  make plan               refresh metadata-only sizes (network metadata)"
	@echo "  make era5-plan          render CDS request JSON without submitting"
	@echo "  make reproduce-supplied build the methane plot from Zarifah's local XLSX files"
	@echo "Download targets (explicit network transfer):"
	@echo "  make download-tropomi | download-era5 | download-modis | download-lulc | download-boundary"
	@echo "Processing targets:"
	@echo "  make prepare-era5 | harmonize | gapfill | plot | validate | pipeline"
	@echo "  make daily-pipeline     complete offline daily-to-seasonal workflow"
	@echo "  make study-period-map   one equal-day mean map of the complete study period"
	@echo "  make setup-hotspots     install optional spatial-statistics environment"
	@echo "  make hotspots           hotspot tests, agreement, factor associations and figures"
	@echo "  make prepare-daily | gapfill-daily | validate-daily | compare-daily | plot-daily"

setup:
	$(PYTHON) -m pip install -r requirements.txt -r requirements-download.txt
	$(RSCRIPT) r/install_packages.R

setup-download:
	$(PYTHON) -m pip install -r requirements-download.txt

setup-download-locked:
	$(PYTHON) -m pip install -r requirements-download-lock.txt

check:
	$(PYTHON) scripts/check_project.py --config $(CONFIG)
	PYTHONPYCACHEPREFIX=/tmp/methane-map-pycache $(PYTHON) -m py_compile scripts/*.py tests/*.py
	$(RSCRIPT) -e 'for (f in list.files("r", "[.]R$$", full.names=TRUE)) parse(file=f); cat("R syntax OK\n")'
	$(PYTHON) -m unittest discover -s tests -v
	$(RSCRIPT) tests/test_daily.R

.PHONY: harmonize-static prepare-daily gapfill-daily validate-daily verify-daily-refit compare-daily plot-daily daily-pipeline

.PHONY: study-period-map
study-period-map:
	$(RSCRIPT) r/12_study_period_map.R $(CONFIG)

.PHONY: setup-hotspots hotspots check-hotspots validate-hotspots export-results
setup-hotspots:
	$(PYTHON) -m venv .venv-hotspot
	$(HOTSPOT_PYTHON) -m pip install -r requirements-hotspots-lock.txt

hotspots:
	$(PYTHON) scripts/prepare_hotspot_wind.py --config $(CONFIG)
	$(RSCRIPT) r/13_prepare_hotspots.R $(CONFIG)
	NUMBA_NUM_THREADS=1 $(HOTSPOT_PYTHON) scripts/analyze_hotspots.py --config $(CONFIG)
	$(RSCRIPT) r/14_plot_hotspots.R $(CONFIG)

check-hotspots:
	NUMBA_NUM_THREADS=1 $(HOTSPOT_PYTHON) -m unittest discover -s tests -p test_hotspots.py -v

validate-hotspots:
	NUMBA_NUM_THREADS=1 $(HOTSPOT_PYTHON) scripts/analyze_hotspots.py --config $(CONFIG) --validate-only

export-results:
	$(PYTHON) scripts/export_results_snapshot.py

harmonize-static:
	$(RSCRIPT) r/00_harmonize_static.R $(CONFIG)

prepare-daily:
	$(RSCRIPT) r/07_prepare_daily.R $(CONFIG)

gapfill-daily:
	$(RSCRIPT) r/08_gapfill_daily.R $(CONFIG)

validate-daily:
	$(RSCRIPT) r/11_validate_daily.R $(CONFIG)

verify-daily-refit:
	$(RSCRIPT) tests/test_daily_refit.R $(CONFIG)

compare-daily:
	$(RSCRIPT) r/09_compare_daily.R $(CONFIG) $(REFERENCE)

plot-daily:
	$(RSCRIPT) r/10_plot_daily.R $(CONFIG)

# Explicit sequential sub-makes also preserve the order when invoked with -j.
daily-pipeline:
	$(MAKE) prepare-era5
	$(MAKE) harmonize-static
	$(MAKE) prepare-daily
	$(MAKE) gapfill-daily
	$(MAKE) validate-daily
	$(MAKE) compare-daily
	$(MAKE) plot-daily

acquisition-plan:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --profile observed

acquisition-gapfill-plan:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --profile gapfill

acquisition-preflight:
	$(PYTHON) scripts/acquisition_preflight.py --config $(CONFIG) --dataset $(DATASET)

acquisition-status:
	$(PYTHON) scripts/acquisition_status.py --config $(CONFIG) --dataset $(DATASET)

acquisition-manifest:
	$(PYTHON) scripts/acquisition_status.py --config $(CONFIG) --require-complete --write-manifest

plan:
	$(PYTHON) scripts/plan_downloads.py --config $(CONFIG) --output-dir outputs/metadata

era5-plan:
	mkdir -p outputs/metadata
	$(PYTHON) scripts/download_era5.py --config $(CONFIG) --mode corrected > outputs/metadata/era5_request_plan.jsonl

era5-legacy-plan:
	mkdir -p outputs/metadata
	$(PYTHON) scripts/download_era5.py --config $(CONFIG) --mode legacy > outputs/metadata/era5_legacy_request_plan.jsonl

import-supplied:
	$(PYTHON) scripts/import_supplied_tropomi.py

download-tropomi:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --execute-dataset tropomi

download-era5:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --execute-dataset era5

download-modis:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --execute-dataset modis

download-lulc:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --execute-dataset lulc

download-boundary:
	$(PYTHON) scripts/acquire_authoritative.py --config $(CONFIG) --execute-dataset boundary

download-tidbrepo:
	$(PYTHON) scripts/download_tidbrepo.py --execute

prepare-era5:
	$(PYTHON) scripts/prepare_era5_daily.py --config $(CONFIG) --mode corrected

harmonize:
	$(RSCRIPT) r/02_harmonize.R $(CONFIG) all

harmonize-tropomi:
	$(RSCRIPT) r/02_harmonize.R $(CONFIG) tropomi

gapfill:
	$(RSCRIPT) r/05_gapfill_rf.R $(CONFIG)

plot-gapfill:
	$(RSCRIPT) r/06_plot_gapfilled.R $(CONFIG)

plot:
	$(RSCRIPT) r/04_plot_maps.R $(CONFIG)

validate:
	$(RSCRIPT) r/03_validate_outputs.R $(CONFIG)

reproduce-supplied: import-supplied harmonize-tropomi plot

pipeline: prepare-era5 harmonize gapfill plot-gapfill validate
