"""Download Copernicus NW Shelf hourly wave forecast (significant wave height
VHM0 and mean wave direction VMDR) for the same box and times as the currents,
and write work/waves.nc ready for CDO.

Uses the same environment variables as fetch_subset.py.
"""
import os
import sys
from datetime import datetime, timedelta, timezone

import copernicusmarine
import numpy as np
import xarray as xr

PRODUCT = "NWSHELF_ANALYSISFORECAST_WAV_004_014"
# Known dataset names; the newest one listed by Copernicus is tried first.
CANDIDATES = [
    "cmems_mod_nws_wav_anfc_0.027deg_PT1H-i",
    "cmems_mod_nws_wav_anfc_0.05deg_PT1H-i",
]

lon_min = float(os.environ["LON_MIN"])
lon_max = float(os.environ["LON_MAX"])
lat_min = float(os.environ["LAT_MIN"])
lat_max = float(os.environ["LAT_MAX"])
hours = int(os.environ.get("FORECAST_HOURS", "120"))
step = int(os.environ.get("STEP_HOURS", "1"))

start = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
end = start + timedelta(hours=hours)

# Ask the catalogue which hourly wave datasets exist, so a renamed dataset still works.
ids = []
try:
    cat = copernicusmarine.describe(product_id=PRODUCT)
    for prod in cat.products:
        for d in prod.datasets:
            if "wav_anfc" in d.dataset_id and "PT1H-i" in d.dataset_id:
                ids.append(d.dataset_id)
    print("Catalogue lists:", ids)
except Exception as e:
    print("Catalogue lookup failed, using known names:", e)
ids += [c for c in CANDIDATES if c not in ids]

os.makedirs("work", exist_ok=True)
for dataset in ids:
    try:
        print(f"Requesting {dataset}  {start:%Y-%m-%d %H:%M} -> {end:%Y-%m-%d %H:%M} UTC")
        copernicusmarine.subset(
            dataset_id=dataset,
            variables=["VHM0", "VMDR"],
            minimum_longitude=lon_min,
            maximum_longitude=lon_max,
            minimum_latitude=lat_min,
            maximum_latitude=lat_max,
            start_datetime=start.strftime("%Y-%m-%dT%H:%M:%S"),
            end_datetime=end.strftime("%Y-%m-%dT%H:%M:%S"),
            output_directory="work",
            output_filename="waves_raw.nc",
            overwrite=True,
        )
        break
    except Exception as e:
        print(f"  {dataset} failed: {e}")
else:
    sys.exit("No wave dataset could be downloaded.")

ds = xr.open_dataset("work/waves_raw.nc")
for dim in ("depth", "elevation"):
    if dim in ds.dims and ds.sizes[dim] == 1:
        ds = ds.isel({dim: 0}, drop=True)
if step > 1:
    ds = ds.isel(time=slice(0, None, step))
ds = ds[["VHM0", "VMDR"]].astype("float32")
if ds.sizes.get("time", 0) == 0:
    sys.exit("No wave forecast times returned.")

print(f"Got {ds.sizes['time']} wave times "
      f"({str(ds.time.values[0])[:16]} to {str(ds.time.values[-1])[:16]})")

# Rebuild a plain dataset (time, latitude, longitude only). The Copernicus file
# carries extra time coordinates (forecast_period) that make CDO lose the dates.
ds = ds.transpose("time", "latitude", "longitude")
ds = xr.Dataset(
    {v: (("time", "latitude", "longitude"), ds[v].values) for v in ("VHM0", "VMDR")},
    coords={
        "time": ("time", ds.time.values.astype("datetime64[ns]")),
        "latitude": ("latitude", ds.latitude.values.astype("float64"),
                     {"units": "degrees_north", "standard_name": "latitude"}),
        "longitude": ("longitude", ds.longitude.values.astype("float64"),
                      {"units": "degrees_east", "standard_name": "longitude"}),
    },
)

fill = np.float32(-9.0e33)
enc = {v: {"_FillValue": fill, "dtype": "float32"} for v in ("VHM0", "VMDR")}
enc["time"] = {"units": "hours since 1970-01-01 00:00:00", "calendar": "standard", "dtype": "float64"}
ds.to_netcdf("work/waves.nc", encoding=enc)
print("Wrote work/waves.nc")
