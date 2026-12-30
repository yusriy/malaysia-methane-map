#!/usr/bin/env python3
"""Local concentration clusters, agreement and descriptive factor associations.

Run after r/13_prepare_hotspots.R. No network access or data downloads.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.metadata
import json
import platform
from pathlib import Path

import numpy as np
import pandas as pd
from esda import G_Local, Moran, Moran_Local
from libpysal.weights import W, lag_spatial
from scipy.sparse.csgraph import connected_components
from scipy.stats import false_discovery_control, rankdata
from sklearn.neighbors import BallTree

WEATHER = ["WS10", "T2M", "BLH", "SP", "SWVL1", "TCC", "TP"]


def distance_neighbors(xy, radius_km):
    """Spherical great-circle distances; no long-range fallback for islands."""
    latlon = np.radians(np.asarray(xy)[:, [1, 0]])
    ids = BallTree(latlon, metric="haversine").query_radius(latlon, radius_km / 6371.0088)
    return {i: sorted(int(j) for j in row if j != i) for i, row in enumerate(ids)}


def adjusted(p, method):
    p = np.asarray(p, dtype=float)
    q = np.full(p.size, np.nan)
    ok = np.isfinite(p)
    if ok.any():
        q[ok] = false_discovery_control(p[ok], method=method.lower())
    return q


def local_tests(y, neighbors, settings):
    y = np.asarray(y, dtype=float)
    if not np.isfinite(y).all() or np.std(y) == 0:
        raise ValueError("Hotspot input must be finite and nonconstant")
    degree = np.array([len(neighbors[i]) for i in range(len(y))])
    common = dict(permutations=settings["permutations"], seed=settings["seed"],
                  n_jobs=settings["n_jobs"], keep_simulations=False,
                  alternative=settings["alternative"])
    gi = G_Local(y, W(neighbors, silence_warnings=True), transform="B", star=True, **common)
    moran = Moran_Local(y, W(neighbors, silence_warnings=True), transformation="r", **common)
    w = W(neighbors, silence_warnings=True); w.transform = "r"
    centered = y - y.mean()
    d = pd.DataFrame({"neighbor_count": degree, "gi_z": gi.Zs,
                      "gi_p": np.clip(gi.p_sim, 0, 1), "local_I": moran.Is,
                      "moran_p": np.clip(moran.p_sim, 0, 1), "moran_quadrant": moran.q,
                      "centered_xch4": centered, "neighbor_centered_mean": lag_spatial(w, centered)})
    # A self-only Gi* score is not evidence of a spatial cluster.
    d.loc[degree == 0, ["gi_z", "gi_p", "local_I", "moran_p", "moran_quadrant"]] = np.nan
    return d


def classify(d, settings):
    d = d.copy(); alpha = settings["alpha"]
    for method in ("BH", "BY"):
        suffix = method.lower()
        d[f"gi_q_{suffix}"] = adjusted(d.gi_p, method)
        d[f"moran_q_{suffix}"] = adjusted(d.moran_p, method)
        d[f"gi_hot_{suffix}"] = ((d[f"gi_q_{suffix}"] <= alpha) & (d.gi_z > 0)).astype(int)
        d[f"moran_hh_{suffix}"] = ((d[f"moran_q_{suffix}"] <= alpha) &
                                   (d.centered_xch4 > 0) & (d.neighbor_centered_mean > 0)).astype(int)
        d[f"agreed_hot_{suffix}"] = (d[f"gi_hot_{suffix}"] & d[f"moran_hh_{suffix}"]).astype(int)
    # 0 neither, 1 both, 2 Gi* only, 3 Local Moran HH only, 4 untestable.
    d["agreement_code"] = np.select([d.neighbor_count == 0, d.agreed_hot_bh == 1,
                                     d.gi_hot_bh == 1, d.moran_hh_bh == 1], [4, 1, 2, 3], default=0)
    return d


def agreement(d, area, label):
    valid = d.neighbor_count.to_numpy() > 0
    a = d.gi_hot_bh.to_numpy()[valid].astype(bool)
    b = d.moran_hh_bh.to_numpy()[valid].astype(bool)
    weights = np.asarray(area)[valid]
    both = a & b; union = a | b
    po = np.mean(a == b); pe = a.mean() * b.mean() + (1-a.mean()) * (1-b.mean())
    return dict(analysis=label, tested_cells=int(valid.sum()), untestable_cells=int((~valid).sum()),
                gi_hot_cells=int(a.sum()), moran_hh_cells=int(b.sum()), agreed_hot_cells=int(both.sum()),
                gi_only_cells=int((a & ~b).sum()), moran_only_cells=int((b & ~a).sum()),
                agreed_hot_area_km2=float(weights[both].sum()),
                agreed_hot_percent_total_Malaysia_area=float(100*weights[both].sum()/np.sum(area)),
                total_binary_agreement=float(po), kappa=float((po-pe)/(1-pe)) if pe < 1 else None,
                hotspot_jaccard=float(both.sum()/union.sum()) if union.any() else None,
                area_weighted_hotspot_jaccard=float(weights[both].sum()/weights[union].sum()) if union.any() else None,
                by_agreed_hot_cells=int(d.agreed_hot_by.sum()))


def bootstrap_counts(frame, settings):
    """Resample whole 2-degree blocks within each geographic region."""
    blocks = frame[["block", "region"]].drop_duplicates().sort_values("block")
    if blocks.block.duplicated().any():
        raise ValueError("A block spans resampling strata")
    names = blocks.block.tolist(); lookup = {b: i for i, b in enumerate(names)}
    index = frame.block.map(lookup).to_numpy()
    counts = np.zeros((settings["bootstrap_replicates"], len(names)), dtype=int)
    rng = np.random.default_rng(settings["seed"])
    for region in sorted(blocks.region.unique()):
        cols = np.where(blocks.region.to_numpy() == region)[0]
        counts[:, cols] = rng.multinomial(len(cols), np.repeat(1/len(cols), len(cols)), size=len(counts))
    return index, counts


def simultaneous_intervals(points, replicates):
    """Exploratory block-bootstrap bands accounting for the predictor family."""
    points = np.asarray(points); replicates = np.asarray(replicates)
    se = np.nanstd(replicates, axis=0, ddof=1)
    usable = np.isfinite(points) & (se > 1e-12)
    low = high = np.full(len(points), np.nan)
    low = low.copy(); high = high.copy()
    if usable.any():
        complete = np.isfinite(replicates[:, usable]).all(axis=1)
        if complete.sum() < .8 * len(replicates):
            raise ValueError("Too many unsupported block-bootstrap replicates")
        maximum = np.max(np.abs((replicates[complete][:, usable] - points[usable])/se[usable]), axis=1)
        critical = np.quantile(maximum, .95)
        low[usable] = points[usable] - critical * se[usable]
        high[usable] = points[usable] + critical * se[usable]
    return low, high


def factor_contrasts(cells, primary, predictors, settings):
    """Area-weighted descriptive differences, with block-resampling bands."""
    records = []
    usable = primary.neighbor_count.to_numpy() > 0
    hot = primary.agreed_hot_bh.to_numpy().astype(bool)
    for region in ("All", "Peninsular", "Borneo"):
        mask = usable & (True if region == "All" else cells.region.to_numpy() == region)
        frame = cells.loc[mask].reset_index(drop=True); h = hot[mask]
        if h.sum() < 2 or (~h).sum() < 2:
            continue
        block, counts = bootstrap_counts(frame, settings)
        weights = frame.area_km2.to_numpy(); k = counts.shape[1]
        region_records = []; region_boot = []
        for predictor in predictors:
            x = frame[predictor].to_numpy(dtype=float); finite = np.isfinite(x)
            if finite.sum() < 10:
                continue
            w = weights * finite; x = np.nan_to_num(x)
            mean = np.sum(w*x)/w.sum(); sd = np.sqrt(np.sum(w*(x-mean)**2)/w.sum())
            if sd < 1e-10:
                continue
            wh, wc = w*h, w*(~h)
            if min(wh.sum(), wc.sum()) == 0:
                continue
            mh, mc = np.sum(wh*x)/wh.sum(), np.sum(wc*x)/wc.sum()
            sum_h = np.bincount(block, weights=wh*x, minlength=k)
            sum_c = np.bincount(block, weights=wc*x, minlength=k)
            area_h = np.bincount(block, weights=wh, minlength=k)
            area_c = np.bincount(block, weights=wc, minlength=k)
            with np.errstate(divide="ignore", invalid="ignore"):
                boot = (counts@sum_h/(counts@area_h) - counts@sum_c/(counts@area_c))/sd
            region_records.append(dict(region=region, predictor=predictor, hotspot_mean=mh,
                other_mean=mc, difference=mh-mc, standardized_difference=(mh-mc)/sd,
                resampling_blocks=k, hotspot_cells=int(h.sum()), other_cells=int((~h).sum())))
            region_boot.append(boot)
        if region_records:
            array = np.column_stack(region_boot)
            lo, hi = simultaneous_intervals([r["standardized_difference"] for r in region_records], array)
            for j, rec in enumerate(region_records):
                rec["simultaneous_95_lower"] = lo[j]; rec["simultaneous_95_upper"] = hi[j]
            records.extend(region_records)
    return pd.DataFrame(records)


def observed_associations(observed, predictors, settings):
    """Partial rank associations controlling region x season; measured XCH4 only.

    Fixed rank scores, with nuisance stratum means refitted in each weighted
    whole-block bootstrap. All dates in a block are resampled together.
    """
    observed = observed.reset_index(drop=True)
    block, counts = bootstrap_counts(observed, settings)
    stratum = pd.Categorical(observed.region + "_" + observed.season).codes
    nstrata = int(stratum.max()+1); k = counts.shape[1]
    flat = block*nstrata + stratum
    y = rankdata(observed.xch4_observed_ppb.to_numpy())
    records = []; samples = []
    for predictor in predictors:
        xraw = observed[predictor].to_numpy(dtype=float)
        good = np.isfinite(xraw)
        if good.sum() < 10 or np.std(xraw[good]) < 1e-10:
            continue
        x = np.zeros(len(y)); x[good] = rankdata(xraw[good])
        yg = np.zeros(len(y)); yg[good] = rankdata(observed.xch4_observed_ppb.to_numpy()[good])
        moments = [good.astype(float), good*x, good*yg, good*x*x, good*yg*yg, good*x*yg]
        aggregate = [np.bincount(flat, weights=v, minlength=k*nstrata).reshape(k, nstrata) for v in moments]
        def partial(c):
            n, sx, sy, sxx, syy, sxy = [c@v for v in aggregate]
            with np.errstate(divide="ignore", invalid="ignore"):
                cov = np.nansum(sxy-sx*sy/n, axis=1)
                vx = np.nansum(sxx-sx*sx/n, axis=1); vy = np.nansum(syy-sy*sy/n, axis=1)
                return cov/np.sqrt(vx*vy)
        point = partial(np.ones((1, k)))[0]; boot = partial(counts)
        records.append(dict(predictor=predictor, observed_cell_days=int(good.sum()), resampling_blocks=k,
            raw_spearman=float(np.corrcoef(x[good], yg[good])[0, 1]), adjusted_rank_correlation=float(point)))
        samples.append(boot)
    array = np.column_stack(samples)
    lo, hi = simultaneous_intervals([r["adjusted_rank_correlation"] for r in records], array)
    for i, rec in enumerate(records):
        rec["simultaneous_95_lower"] = max(-1, lo[i]); rec["simultaneous_95_upper"] = min(1, hi[i])
    return pd.DataFrame(records)


def cluster_table(cells, result, neighbors):
    w = W(neighbors, silence_warnings=True)
    hot = np.where(result.agreed_hot_bh.to_numpy() == 1)[0]
    if not len(hot):
        return pd.DataFrame(columns=["cluster", "cells", "area_km2"])
    _, labels = connected_components(w.sparse[hot][:, hot], directed=False)
    rows = []
    for label in np.unique(labels):
        d = cells.iloc[hot[labels == label]]; weights = d.area_km2
        rows.append(dict(cluster=int(label+1), region=d.region.mode()[0], cells=len(d), area_km2=weights.sum(),
            centroid_lon=np.average(d.x, weights=weights), centroid_lat=np.average(d.y, weights=weights),
            xmin=d.x.min(), xmax=d.x.max(), ymin=d.y.min(), ymax=d.y.max(),
            mean_xch4_ppb=np.average(d.XCH4_study_mean_ppb, weights=weights),
            mean_daily_PI90_width_ppb=np.average(d.mean_daily_prediction_PI90_width_ppb, weights=weights),
            observed_cell_day_percent=100*np.average(d.observed_day_fraction, weights=weights)))
    return pd.DataFrame(rows).sort_values("area_km2", ascending=False)


def validate_run(out, settings):
    provenance = json.loads((out/"analysis_provenance.json").read_text())
    if provenance["settings"] != settings:
        raise ValueError("Hotspot settings changed since execution")
    for name, expected in {**provenance["files"], **provenance["outputs"]}.items():
        if hashlib.sha256(Path(name).read_bytes()).hexdigest() != expected:
            raise ValueError(f"Changed hotspot input, code or output: {name}")
    cells = pd.read_csv(out/"input_cells.csv"); summaries = pd.read_csv(out/"agreement_summary.csv")
    radii = [settings["primary_radius_km"], *settings["sensitivity_radii_km"]]
    counts = np.zeros(len(cells), dtype=int)
    for radius in radii:
        d = pd.read_csv(out/f"local_statistics_{radius}km.csv")
        if not np.array_equal(d.cell, cells.cell):
            raise ValueError("Hotspot cell alignment failed")
        expected = classify(d, settings)
        for column in ["gi_q_bh", "moran_q_bh", "gi_q_by", "moran_q_by", "agreement_code", "agreed_hot_bh", "agreed_hot_by"]:
            np.testing.assert_allclose(d[column], expected[column], equal_nan=True, atol=1e-12)
        row = summaries.loc[summaries.analysis == f"national_{radius}km"].iloc[0]
        area = cells.loc[d.agreed_hot_bh == 1, "area_km2"].sum()
        if int(d.agreed_hot_bh.sum()) != row.agreed_hot_cells or abs(area-row.agreed_hot_area_km2) > 1e-6:
            raise ValueError("Hotspot counts/area validation failed")
        counts += d.agreed_hot_bh.to_numpy()
    sensitivity = pd.read_csv(out/"sensitivity_cells.csv")
    np.testing.assert_array_equal(counts, sensitivity.agreed_hot_radius_count)
    primary = pd.read_csv(out/f"local_statistics_{radii[0]}km.csv")
    regional = pd.read_csv(out/"local_statistics_regional_reference.csv")
    np.testing.assert_array_equal(primary.agreed_hot_bh & regional.agreed_hot_bh,
                                  sensitivity.national_and_regional_reference_agree_hot)
    clusters = pd.read_csv(out/"agreed_hotspot_clusters.csv")
    if clusters.cells.sum() != primary.agreed_hot_bh.sum():
        raise ValueError("Cluster counts disagree with consensus mask")
    report = dict(status="passed", checked_cells=len(cells), checks=["input/code/output SHA-256",
        "settings", "cell alignment", "BH/BY corrections", "classifications", "area/count summaries",
        "radius/reference sensitivity", "connected-component membership"])
    (out/"validation.json").write_text(json.dumps(report, indent=2)+"\n")
    print("Hotspot output validation passed.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default="config/study.json")
    parser.add_argument("--hotspot-config", default="config/hotspots.json")
    parser.add_argument("--validate-only", action="store_true")
    args = parser.parse_args()
    cfg = json.loads(Path(args.config).read_text()); settings = json.loads(Path(args.hotspot_config).read_text())
    if settings["alternative"] != "two-sided" or settings["primary_adjustment"] != "BH":
        raise ValueError("This workflow prespecifies two-sided permutation tests and BH primary correction")
    out = Path(cfg["paths"]["outputs"])/"hotspots"; out.mkdir(parents=True, exist_ok=True)
    if args.validate_only:
        validate_run(out, settings)
        return
    cells = pd.read_csv(out/"input_cells.csv"); observed = pd.read_csv(out/"input_observed_cell_days.csv")
    if cells.cell.duplicated().any() or observed.duplicated(["cell", "date"]).any():
        raise ValueError("Duplicate analysis records")
    if not set(observed.cell).issubset(cells.cell):
        raise ValueError("Observed records outside analysis domain")
    xy = cells[["x", "y"]].to_numpy(); y = cells.XCH4_study_mean_ppb.to_numpy()
    results = {}; summaries = []; neighbors_all = {}
    radii = [settings["primary_radius_km"], *settings["sensitivity_radii_km"]]
    for radius in radii:
        print(f"Hotspot permutations: {radius} km, {settings['permutations']} simulations", flush=True)
        neighbors = distance_neighbors(xy, radius); neighbors_all[radius] = neighbors
        d = classify(local_tests(y, neighbors, settings), settings)
        d.insert(0, "cell", cells.cell.to_numpy()); results[radius] = d
        d.to_csv(out/f"local_statistics_{radius}km.csv", index=False)
        summaries.append(agreement(d, cells.area_km2, f"national_{radius}km"))
        print(summaries[-1], flush=True)
    primary = results[settings["primary_radius_km"]]
    # Regional reference distributions are a separate, predeclared sensitivity.
    regional_parts = []
    for region in sorted(cells.region.unique()):
        idx = np.where(cells.region.to_numpy() == region)[0]
        print(f"Reference-distribution sensitivity: {region}", flush=True)
        part = local_tests(y[idx], distance_neighbors(xy[idx], settings["primary_radius_km"]), settings)
        part.index = idx; regional_parts.append(part)
    regional = classify(pd.concat(regional_parts).sort_index(), settings)
    regional.insert(0, "cell", cells.cell.to_numpy()); regional.to_csv(out/"local_statistics_regional_reference.csv", index=False)
    summaries.append(agreement(regional, cells.area_km2, "regional_reference_10km"))
    pd.DataFrame(summaries).to_csv(out/"agreement_summary.csv", index=False)
    sensitivity = pd.DataFrame({"cell": cells.cell, "agreed_hot_radius_count": sum(d.agreed_hot_bh.to_numpy() for d in results.values()),
        "national_and_regional_reference_agree_hot": primary.agreed_hot_bh.to_numpy() & regional.agreed_hot_bh.to_numpy()})
    comparisons = []
    for label, d in [(f"{r}km", results[r]) for r in radii[1:]] + [("regional_reference", regional)]:
        valid = (primary.neighbor_count.to_numpy() > 0) & (d.neighbor_count.to_numpy() > 0)
        a = primary.agreed_hot_bh.to_numpy()[valid].astype(bool); b = d.agreed_hot_bh.to_numpy()[valid].astype(bool)
        comparisons.append(dict(comparison=f"primary_vs_{label}", common_testable_cells=int(valid.sum()),
            both_hot=int((a & b).sum()), either_hot=int((a | b).sum()), jaccard=float((a & b).sum()/(a | b).sum()) if (a | b).any() else None))
    sensitivity.to_csv(out/"sensitivity_cells.csv", index=False)
    pd.DataFrame(comparisons).to_csv(out/"sensitivity_summary.csv", index=False)
    cluster_table(cells, primary, neighbors_all[settings["primary_radius_km"]]).to_csv(out/"agreed_hotspot_clusters.csv", index=False)
    predictors = WEATHER + [c for c in cells.columns if c.startswith(("MODIS_frac_", "LULC10_frac_"))]
    print("Estimating area-weighted factor contrasts and spatial block uncertainty", flush=True)
    contrasts = factor_contrasts(cells, primary, predictors, settings)
    contrasts.to_csv(out/"factor_contrasts.csv", index=False)
    regional_contrasts = factor_contrasts(cells, regional, predictors, settings)
    regional_contrasts.to_csv(out/"factor_contrasts_regional_reference.csv", index=False)
    associations = observed_associations(observed, predictors, settings)
    associations.to_csv(out/"observed_only_associations.csv", index=False)
    # Independent observed-target diagnostic: spatial CV residuals at observed locations.
    cv = pd.read_csv(Path(cfg["paths"]["outputs"])/"daily"/"spatial_cv_predictions.csv")
    cv["residual"] = cv.observed_ppb-cv.predicted_ppb
    residual = cv.groupby("cell", sort=True).residual.mean().reset_index().merge(cells[["cell", "x", "y"]], on="cell", validate="one_to_one")
    nb = distance_neighbors(residual[["x", "y"]], settings["primary_radius_km"])
    connected = np.array([len(nb[i]) > 0 for i in range(len(residual))])
    residual = residual.loc[connected].reset_index(drop=True)
    nb = distance_neighbors(residual[["x", "y"]], settings["primary_radius_km"])
    np.random.seed(settings["seed"])
    gm = Moran(residual.residual.to_numpy(), W(nb, silence_warnings=True), permutations=settings["permutations"], two_tailed=True)
    residual_test = dict(observed_locations_tested=len(residual), locations_without_neighbors=int((~connected).sum()),
        Moran_I=float(gm.I), expected_I=float(gm.EI),
        two_sided_permutation_p=float((1+np.sum(np.abs(gm.sim-gm.EI) >= abs(gm.I-gm.EI)))/(settings["permutations"]+1)))
    (out/"held_out_residual_spatial_dependence.json").write_text(json.dumps(residual_test, indent=2)+"\n")
    families = contrasts.loc[contrasts.region == "All"].merge(associations, on="predictor", suffixes=("_map", "_observed"))
    families["same_direction"] = np.sign(families.standardized_difference) == np.sign(families.adjusted_rank_correlation)
    families["map_band_excludes_zero"] = (families.simultaneous_95_lower_map > 0) | (families.simultaneous_95_upper_map < 0)
    families["observed_band_excludes_zero"] = (families.simultaneous_95_lower_observed > 0) | (families.simultaneous_95_upper_observed < 0)
    families.to_csv(out/"factor_evidence_comparison.csv", index=False)
    sources = [Path(args.config), Path(args.hotspot_config), out/"input_cells.csv", out/"input_observed_cell_days.csv",
               out/"input_fingerprints.csv", Path(__file__), Path(cfg["paths"]["outputs"])/"daily"/"spatial_cv_predictions.csv"]
    provenance = dict(settings=settings, software={p: importlib.metadata.version(p) for p in
        ["esda", "libpysal", "numpy", "pandas", "scipy", "numba", "scikit-learn"]},
        python=platform.python_version(), files={str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources},
        map_resampling_blocks=int(cells.block.nunique()), observed_resampling_blocks=int(observed.block.nunique()),
        interpretation=settings["interpretation"])
    generated = [out/f"local_statistics_{r}km.csv" for r in radii] + [out/name for name in [
        "local_statistics_regional_reference.csv", "agreement_summary.csv", "sensitivity_cells.csv",
        "sensitivity_summary.csv", "agreed_hotspot_clusters.csv", "factor_contrasts.csv",
        "factor_contrasts_regional_reference.csv", "observed_only_associations.csv",
        "factor_evidence_comparison.csv", "held_out_residual_spatial_dependence.json"]]
    provenance["outputs"] = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in generated}
    (out/"analysis_provenance.json").write_text(json.dumps(provenance, indent=2)+"\n")
    validate_run(out, settings)
    print("Hotspot analysis complete.", residual_test, flush=True)


if __name__ == "__main__":
    main()
