#!/usr/bin/env python3
"""Copy a reviewed, validated result snapshot into the Git-tracked results folder.

This writes local files only; it never commits, pushes or downloads data.
"""
import hashlib
import json
from pathlib import Path
import shutil


def main():
    root = Path(__file__).resolve().parent.parent
    out = root/"results"; out.mkdir(exist_ok=True)
    provenance = json.loads((root/"outputs/hotspots/analysis_provenance.json").read_text())
    validation = json.loads((root/"outputs/hotspots/validation.json").read_text())
    if validation.get("status") != "passed":
        raise ValueError("Hotspot results must pass validation before export")
    if provenance["settings"] != json.loads((root/"config/hotspots.json").read_text()):
        raise ValueError("Hotspot settings have changed")
    for name, expected in {**provenance["files"], **provenance["outputs"]}.items():
        path = Path(name) if Path(name).is_absolute() else root/name
        if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Changed analysis input/code/output: {name}")
    copies = {}
    for name in ["malaysia_study_period_mean.png", "malaysia_study_period_mean.pdf", "malaysia_study_period_support.png",
                 "malaysia_daily_uncertainty.png", "malaysia_mean_and_uncertainty.png", "malaysia_mean_and_uncertainty.pdf"]:
        copies[f"outputs/figures/study_period/{name}"] = f"study_period/{name}"
    copies["data/processed/study_period/malaysia_study_period_mean.tif"] = "study_period/malaysia_study_period_mean.tif"
    copies["outputs/study_period/summary.json"] = "study_period/summary.json"
    copies["outputs/study_period/spatial_cv_observed_date_cell_mean_metrics.csv"] = "study_period/spatial_cv_observed_date_cell_mean_metrics.csv"
    for name in ["hotspot_agreement.png", "hotspot_agreement.pdf", "hotspot_radius_sensitivity.png", "hotspot_reference_sensitivity.png",
                 "factor_associations.png", "factor_associations.pdf"]:
        copies[f"outputs/figures/hotspots/{name}"] = f"hotspots/{name}"
    for name in ["agreement_summary.csv", "sensitivity_summary.csv", "sensitivity_cells.csv", "local_statistics_10km.csv",
                 "agreed_hotspot_clusters.csv", "factor_contrasts.csv", "factor_contrasts_regional_reference.csv",
                 "observed_only_associations.csv", "factor_evidence_comparison.csv", "held_out_residual_spatial_dependence.json",
                 "input_fingerprints.csv", "validation.json"]:
        copies[f"outputs/hotspots/{name}"] = f"hotspots/{name}"
    copies["data/processed/hotspots/study_period_hotspots.tif"] = "hotspots/study_period_hotspots.tif"
    for src, target in copies.items():
        dest = out/target; dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root/src, dest)
    # Public provenance uses project-relative paths, without workstation paths.
    for field in ("files", "outputs"):
        provenance[field] = {str(Path(k).relative_to(root)) if Path(k).is_absolute() else k: v
                             for k, v in provenance[field].items()}
    (out/"hotspots/analysis_provenance.json").write_text(json.dumps(provenance, indent=2)+"\n")
    wind = json.loads((root/"data/interim/era5_wind_speed/corrected/receipt.json").read_text())
    wind["inputs"] = {str(Path(k).relative_to(root)) if Path(k).is_absolute() else k: v for k, v in wind["inputs"].items()}
    (out/"hotspots/wind_speed_provenance.json").write_text(json.dumps(wind, indent=2)+"\n")
    source_files = ["config/study.json", "config/hotspots.json", "r/daily_common.R", "r/07_prepare_daily.R",
        "r/08_gapfill_daily.R", "r/12_study_period_map.R", "r/13_prepare_hotspots.R", "r/14_plot_hotspots.R",
        "scripts/prepare_era5_daily.py", "scripts/prepare_hotspot_wind.py", "scripts/analyze_hotspots.py",
        "scripts/export_results_snapshot.py", "requirements-hotspots-lock.txt"]
    manifest = dict(note="Reviewed result snapshot; cite the Git commit containing this manifest. Raw inputs are regenerated through the acquisition workflow.",
        source_code_sha256={p: hashlib.sha256((root/p).read_bytes()).hexdigest() for p in source_files},
        files={str(p.relative_to(root)): dict(bytes=p.stat().st_size, sha256=hashlib.sha256(p.read_bytes()).hexdigest())
               for p in sorted(out.rglob("*")) if p.is_file() and p.name != "manifest.json"})
    (out/"manifest.json").write_text(json.dumps(manifest, indent=2)+"\n")
    size = sum(x["bytes"] for x in manifest["files"].values())
    print(f"Exported {len(manifest['files'])} result files ({size/1024**2:.2f} MiB); no Git/network actions performed.")


if __name__ == "__main__":
    main()
