"""Checks order of operations and completeness for scalar wind speed."""
import datetime as dt
from pathlib import Path
import sys
import unittest

try:
    import numpy as np
    import xarray as xr
except ImportError as exc:
    raise unittest.SkipTest("Wind-speed checks require numpy and xarray") from exc

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"scripts"))
from prepare_hotspot_wind import daily_scalar_speed


class WindSpeedTests(unittest.TestCase):
    def components(self):
        time = np.arange(np.datetime64("2024-01-01"), np.datetime64("2024-01-02"), np.timedelta64(1, "h"))
        u = xr.DataArray(np.r_[np.full(12, 3.), np.full(12, -3.)], dims="time", coords={"time": time})
        v = xr.DataArray(np.r_[np.full(12, 4.), np.full(12, -4.)], dims="time", coords={"time": time})
        return u, v

    def test_opposing_winds_retain_scalar_speed(self):
        u, v = self.components()
        speed = daily_scalar_speed(u, v, dt.date(2024, 1, 1), dt.date(2024, 1, 2))
        self.assertEqual(float(speed.values[0]), 5.)
        self.assertEqual(float(np.hypot(u.mean(), v.mean())), 0.)
        self.assertEqual(speed.attrs["units"], "m s-1")

    def test_missing_hours_are_rejected(self):
        u, v = self.components()
        with self.assertRaisesRegex(ValueError, "Expected 24 hourly"):
            daily_scalar_speed(u.isel(time=slice(1, None)), v, dt.date(2024, 1, 1), dt.date(2024, 1, 2))

    def test_missing_values_are_rejected(self):
        u, v = self.components(); u.values[2] = np.nan
        with self.assertRaisesRegex(ValueError, "Missing hourly wind"):
            daily_scalar_speed(u, v, dt.date(2024, 1, 1), dt.date(2024, 1, 2))


if __name__ == "__main__":
    unittest.main()
