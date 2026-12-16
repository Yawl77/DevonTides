"""Download the Copernicus NW Shelf 1.5 km hourly surface currents for the
configured box and time window, and write a clean NetCDF ready for CDO.

Settings come from environment variables (set in the workflow file):
  LON_MIN, LON_MAX, LAT_MIN, LAT_MAX   area in decimal degrees (west = negative)
  FORECAST_HOURS                      hours ahead, e.g. 120 for 5 days
  STEP_HOURS                          1 = every hour, 2 = every 2 hours (half the size)
  COPERNICUSMARINE_SERVICE_USERNAME / _PASSWORD   your Copernicus Marine login
"""
import os
import sys
import warnings
from datetime import datetime, timedelta, timezone

import copernicusmarine
import numpy as np
import xarray as xr

DATASET = "cmems_mod_nws_phy-cur_anfc_1.5km-2D_PT1H-i"

lon_min = float(os.environ["LON_MIN"])
lon_max = float(os.environ["LON_MAX"])
lat_min = float(os.environ["LAT_MIN"])
lat_max = float(os.environ["LAT_MAX"])
hours = int(os.environ.get("FORECAST_HOURS", "120"))
step = int(os.environ.get("STEP_HOURS", "1"))

start = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
end = start + timedelta(hours=hours)
print(f"Requesting {DATASET}")
print(f"  area: lon {lon_min}..{lon_max}, lat {lat_min}..{lat_max}")
print(f"  time: {start:%Y-%m-%d %H:%M} -> {end:%Y-%m-%d %H:%M} UTC, every {step} h")

os.makedirs("work", exist_ok=True)
copernicusmarine.subset(
    dataset_id=DATASET,
    variables=["uo", "vo"],
    minimum_longitude=lon_min,
    maximum_longitude=lon_max,
    minimum_latitude=lat_min,
    maximum_latitude=lat_max,
    start_datetime=start.strftime("%Y-%m-%dT%H:%M:%S"),
    end_datetime=end.strftime("%Y-%m-%dT%H:%M:%S"),
    output_directory="work",
    output_filename="raw.nc",
    overwrite=True,
)

ds = xr.open_dataset("work/raw.nc")
# Drop a single surface depth level if the dataset carries one.
for dim in ("depth", "elevation"):
    if dim in ds.dims and ds.sizes[dim] == 1:
        ds = ds.isel({dim: 0}, drop=True)
if step > 1:
    ds = ds.isel(time=slice(0, None, step))

ds = ds[["uo", "vo"]].astype("float32")

# Extend currents ~6 km onto land so harbour entrances have data for routing.
# (OpenCPN needs most of the 4 surrounding grid points to have a value.)
def fill_coast(a, passes=5):
    for _ in range(passes):
        m = np.isnan(a)
        if not m.any():
            break
        p = np.pad(a, ((0, 0), (1, 1), (1, 1)), constant_values=np.nan)
        H, W = a.shape[1:]
        nb = np.stack([p[:, 1+dy:1+dy+H, 1+dx:1+dx+W]
                       for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dy or dx])
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            mean = np.nanmean(nb, axis=0)
        a = np.where(m & np.isfinite(mean), mean, a)
    return a

ds = ds.transpose("time", "latitude", "longitude")
for v in ("uo", "vo"):
    ds[v].values = fill_coast(ds[v].values)
print("Extended currents onto the coastline for routing")
if ds.sizes.get("time", 0) == 0:
    sys.exit("No forecast times returned - check the dataset and dates.")

t0 = str(ds.time.values[0])[:16]
t1 = str(ds.time.values[-1])[:16]
print(f"Got {ds.sizes['time']} times ({t0} to {t1}), grid {ds.sizes['latitude']} x {ds.sizes['longitude']}")

# GRIB cannot store NaN: write land/missing as a fill value that CDO turns into a bitmap.
fill = np.float32(-9.0e33)
enc = {v: {"_FillValue": fill, "dtype": "float32"} for v in ("uo", "vo")}
for v in ("uo", "vo"):
    ds[v].attrs.pop("missing_value", None)
ds.to_netcdf("work/clean.nc", encoding=enc)
print("Wrote work/clean.nc")
