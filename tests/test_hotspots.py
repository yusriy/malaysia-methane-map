"""Optional scientific checks: run with the isolated hotspot environment."""
import importlib.util
from pathlib import Path
import unittest

try:
    import numpy as np
    import pandas as pd
    import esda  # noqa: F401
except ImportError as exc:
    raise unittest.SkipTest("Install requirements-hotspots.txt for hotspot checks") from exc

spec = importlib.util.spec_from_file_location("hotspots", Path(__file__).resolve().parents[1]/"scripts/analyze_hotspots.py")
hotspots = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hotspots)


class HotspotTests(unittest.TestCase):
    def settings(self):
        return dict(permutations=199, seed=42, n_jobs=1, alternative="two-sided",
                    alpha=.05, bootstrap_replicates=199)

    def test_radius_excludes_self_and_retains_islands(self):
        nb = hotspots.distance_neighbors(np.array([[100, 0], [100.05, 0], [110, 0]]), 10)
        self.assertEqual(nb, {0: [1], 1: [0], 2: []})

    def test_adjustment_matches_known_bh_values(self):
        p = np.array([.001, .02, .03, .8, np.nan])
        q = hotspots.adjusted(p, "BH")
        np.testing.assert_allclose(q[:4], [.004, .04, .04, .8])
        self.assertTrue(np.isnan(q[-1]))
        self.assertTrue(np.all(hotspots.adjusted(p, "BY")[:4] >= q[:4]))

    def test_library_statistics_match_direct_formulas_and_repeat(self):
        xy = np.array([[100+x*.05, 3+y*.05] for y in range(3) for x in range(4)] + [[110, 0]])
        values = np.array([1800, 1810, 1830, 1820, 1900, 1950, 1930, 1880, 1910, 1860, 1850, 1870, 1840.], dtype=float)
        nb = hotspots.distance_neighbors(xy, 8)
        a = hotspots.local_tests(values, nb, self.settings())
        b = hotspots.local_tests(values, nb, self.settings())
        np.testing.assert_allclose(a.gi_p, b.gi_p, equal_nan=True)
        np.testing.assert_allclose(a.moran_p, b.moran_p, equal_nan=True)
        z = values-values.mean(); n = len(values); sd = np.sqrt(np.mean(z*z))
        for i, ids in nb.items():
            if not ids:
                continue
            selected = [i, *ids]; k = len(selected)
            direct_g = (values[selected].sum()-values.mean()*k)/(sd*np.sqrt((n*k-k*k)/(n-1)))
            direct_i = (n-1)*z[i]*z[ids].mean()/np.sum(z*z)
            self.assertAlmostEqual(a.gi_z[i], direct_g, places=7)
            self.assertAlmostEqual(a.local_I[i], direct_i, places=7)
        classified = hotspots.classify(a, self.settings())
        self.assertEqual(classified.agreement_code.iloc[-1], 4)
        self.assertTrue(np.isnan(classified.gi_q_bh.iloc[-1]))

    def test_agreement_uses_positive_overlap_and_area_weights(self):
        d = pd.DataFrame(dict(neighbor_count=[2, 2, 2, 0], gi_hot_bh=[1, 1, 0, 0],
            moran_hh_bh=[1, 0, 1, 0], agreed_hot_by=[1, 0, 0, 0]))
        r = hotspots.agreement(d, np.array([2, 3, 5, 7]), "test")
        self.assertAlmostEqual(r["hotspot_jaccard"], 1/3)
        self.assertAlmostEqual(r["area_weighted_hotspot_jaccard"], .2)
        self.assertAlmostEqual(r["agreed_hot_percent_total_Malaysia_area"], 200/17)
        self.assertEqual(r["untestable_cells"], 1)

    def test_observed_rank_check_adjusts_for_season_and_region(self):
        rng = np.random.default_rng(10); n = 160
        season = np.tile(np.repeat(["NEM", "SWM"], 10), 8)
        region = np.repeat(["Peninsular", "Borneo"], 80)
        x = rng.normal(size=n)
        d = pd.DataFrame(dict(T2M=x, TP=np.ones(n), season=season, region=region,
            block=np.repeat([f"b{i}" for i in range(8)], 20),
            xch4_observed_ppb=1900+20*x+30*(season == "NEM")+10*(region == "Borneo")+rng.normal(size=n)))
        r = hotspots.observed_associations(d, ["T2M", "TP"], self.settings())
        self.assertEqual(r.predictor.tolist(), ["T2M"])
        self.assertGreater(r.adjusted_rank_correlation.iloc[0], .8)
        self.assertGreater(r.simultaneous_95_lower.iloc[0], 0)
        pd.testing.assert_frame_equal(r, hotspots.observed_associations(d, ["T2M", "TP"], self.settings()))


if __name__ == "__main__":
    unittest.main()
