#!/usr/bin/env bash
set -euo pipefail
OUT="${1:-out/south-devon-currents.grb}"
mkdir -p "$(dirname "$OUT")"

# Grid with spacing in whole thousandths of a degree, so GRIB1 headers are exact.
python - <<'EOF'
import math
from netCDF4 import Dataset
ds = Dataset("work/clean.nc")
lon = ds["longitude"][:]; lat = ds["latitude"][:]
dx, dy = 0.030, 0.014
x0 = math.ceil(float(lon.min()) * 1000) / 1000
y0 = math.ceil(float(lat.min()) * 1000) / 1000
nx = int((float(lon.max()) - x0) / dx + 1e-9) + 1
ny = int((float(lat.max()) - y0) / dy + 1e-9) + 1
open("work/grid.txt", "w").write(
    f"gridtype = lonlat\nxsize = {nx}\nysize = {ny}\n"
    f"xfirst = {x0:.3f}\nxinc = {dx}\nyfirst = {y0:.3f}\nyinc = {dy}\n")
print(open("work/grid.txt").read())
EOF

cdo -s -f grb1 -b P12 -setltype,1 -setparam,49.2 -remapnn,work/grid.txt -selname,uo work/clean.nc work/u.grb
cdo -s -f grb1 -b P12 -setltype,1 -setparam,50.2 -remapnn,work/grid.txt -selname,vo work/clean.nc work/v.grb
cdo -s merge work/u.grb work/v.grb work/merged.grb 2>/dev/null || cat work/u.grb work/v.grb > work/merged.grb

# OpenCPN rejects CDO's time-unit code 13; every record is an instant, so set it to 1 (hours).
python - "$OUT" <<'EOF'
import sys
d = bytearray(open("work/merged.grb", "rb").read())
pos = n = 0
while (i := d.find(b"GRIB", pos)) >= 0:
    length = int.from_bytes(d[i+4:i+7], "big")
    if d[i+8+18] == 0 and d[i+8+19] == 0:
        d[i+8+17] = 1
    n += 1
    pos = i + length
open(sys.argv[1], "wb").write(d)
print(f"{n} records written, time unit set to hours")
EOF

echo "---- GRIB summary ----"
cdo sinfon "$OUT" | head -40
ls -lh "$OUT"
