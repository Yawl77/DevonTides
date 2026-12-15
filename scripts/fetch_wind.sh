#!/usr/bin/env bash
# 10 m wind from the UK Met Office model (UKV 2 km + Global 10 km) via the free
# Open-Meteo API, sampled on a 0.06 degree grid and written as GRIB1 for OpenCPN.
set -euo pipefail
OUT="${1:-out/south-devon-wind.grb}"
mkdir -p work "$(dirname "$OUT")"

python - <<'EOF'
import json, math, os, time, urllib.request
from datetime import datetime, timedelta, timezone
import numpy as np
import xarray as xr

STEP = 0.06   # whole thousandths of a degree, so GRIB1 headers are exact
def axis(lo, hi):
    a = math.ceil(lo / STEP - 1e-9)
    b = math.floor(hi / STEP + 1e-9)
    return [round(k * STEP, 3) for k in range(a, b + 1)]
lons = axis(float(os.environ["LON_MIN"]), float(os.environ["LON_MAX"]))
lats = axis(float(os.environ["LAT_MIN"]), float(os.environ["LAT_MAX"]))
points = [(la, lo) for la in lats for lo in lons]
print(f"Grid {len(lons)} x {len(lats)} = {len(points)} points")

hours = int(os.environ.get("FORECAST_HOURS", "120"))
start = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
end = start + timedelta(hours=hours)

results = []
BATCH = 150
for n in range(0, len(points), BATCH):
    chunk = points[n:n + BATCH]
    url = ("https://api.open-meteo.com/v1/forecast?"
           "latitude=" + ",".join(f"{p[0]:.3f}" for p in chunk) +
           "&longitude=" + ",".join(f"{p[1]:.3f}" for p in chunk) +
           "&hourly=wind_speed_10m,wind_direction_10m&wind_speed_unit=ms"
           "&models=ukmo_seamless&timezone=GMT&forecast_days=7")
    for attempt in range(4):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                data = json.load(r)
            break
        except Exception as e:
            print("Retrying after error:", e)
            time.sleep(30)
    else:
        raise SystemExit("Open-Meteo request failed")
    if isinstance(data, dict):
        data = [data]
    results.extend(data)
    print(f"Fetched {len(results)}/{len(points)} points")
    if n + BATCH < len(points):
        time.sleep(20)   # stay well inside the free per-minute limit

times = [datetime.fromisoformat(t).replace(tzinfo=timezone.utc)
         for t in results[0]["hourly"]["time"]]
keep = [i for i, t in enumerate(times) if start <= t <= end]
nt, ny, nx = len(keep), len(lats), len(lons)
u = np.full((nt, ny, nx), np.nan, dtype="float32")
v = np.full((nt, ny, nx), np.nan, dtype="float32")
for k, res in enumerate(results):
    j, i = divmod(k, nx)
    spd = np.array([res["hourly"]["wind_speed_10m"][t] for t in keep], dtype="float64")
    dirn = np.radians(np.array([res["hourly"]["wind_direction_10m"][t] for t in keep], dtype="float64"))
    # Direction is where the wind blows FROM.
    u[:, j, i] = -spd * np.sin(dirn)
    v[:, j, i] = -spd * np.cos(dirn)

ds = xr.Dataset(
    {"u10": (("time", "lat", "lon"), u), "v10": (("time", "lat", "lon"), v)},
    coords={"time": np.array([times[t].replace(tzinfo=None) for t in keep], dtype="datetime64[ns]"),
            "lat": ("lat", np.array(lats), {"units": "degrees_north", "standard_name": "latitude"}),
            "lon": ("lon", np.array(lons), {"units": "degrees_east", "standard_name": "longitude"})})
fill = np.float32(-9.0e33)
ds.to_netcdf("work/wind.nc", encoding={x: {"_FillValue": fill} for x in ("u10", "v10")})
print(f"Wrote {nt} hourly steps, {str(ds.time.values[0])[:16]} to {str(ds.time.values[-1])[:16]} UTC")
EOF

cdo -s -f grb1 -b P12 -setltype,105 -setlevel,10 -setparam,33.2 -selname,u10 work/wind.nc work/wu.grb
cdo -s -f grb1 -b P12 -setltype,105 -setlevel,10 -setparam,34.2 -selname,v10 work/wind.nc work/wv.grb
cdo -s merge work/wu.grb work/wv.grb work/wind_merged.grb 2>/dev/null || cat work/wu.grb work/wv.grb > work/wind_merged.grb

# Every record is an instant: set the time unit to hours, which OpenCPN understands.
python - "$OUT" <<'EOF'
import sys
d = bytearray(open("work/wind_merged.grb", "rb").read())
if not d:
    raise SystemExit("Wind GRIB is empty")
pos = n = 0
while (i := d.find(b"GRIB", pos)) >= 0:
    length = int.from_bytes(d[i+4:i+7], "big")
    if d[i+8+18] == 0 and d[i+8+19] == 0:
        d[i+8+17] = 1
    n += 1
    pos = i + length
open(sys.argv[1], "wb").write(d)
print(f"{n} wind records written")
EOF

echo "---- WIND GRIB summary ----"
cdo sinfon "$OUT" | head -30
ls -lh "$OUT"
