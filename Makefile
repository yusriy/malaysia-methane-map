PYTHON ?= python3
RSCRIPT ?= Rscript
CONFIG ?= config/study.json
DATASET ?= all

.PHONY: help setup setup-download setup-download-locked check acquisition-plan acquisition-gapfill-plan acquisition-preflight acquisition-status acquisition-manifest plan era5-plan era5-legacy-plan import-supplied download-tropomi download-era5 download-modis download-lulc download-tidbrepo prepare-era5 harmonize harmonize-tropomi plot validate reproduce-supplied pipeline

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
	@echo "  make download-tropomi | download-era5 | download-modis | download-lulc"
	@echo "Processing targets:"
	@echo "  make prepare-era5 | harmonize | plot | validate | pipeline"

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

download-tidbrepo:
	$(PYTHON) scripts/download_tidbrepo.py --execute

prepare-era5:
	$(PYTHON) scripts/prepare_era5_daily.py --config $(CONFIG) --mode corrected

harmonize:
	$(RSCRIPT) r/02_harmonize.R $(CONFIG) all

harmonize-tropomi:
	$(RSCRIPT) r/02_harmonize.R $(CONFIG) tropomi

plot:
	$(RSCRIPT) r/04_plot_maps.R $(CONFIG)

validate:
	$(RSCRIPT) r/03_validate_outputs.R $(CONFIG)

reproduce-supplied: import-supplied harmonize-tropomi plot

pipeline: prepare-era5 harmonize plot validate
