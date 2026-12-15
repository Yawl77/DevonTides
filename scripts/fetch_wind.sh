#!/usr/bin/env bash
# 10 m wind from DWD ICON-EU (free, no account) -> GRIB1 for OpenCPN.
set -euo pipefail
OUT="${1:-out/south-devon-wind.grb}"
BASE="https://opendata.dwd.de/weather/nwp/icon-eu/grib"
PAT="icon-eu_europe_regular-lat-lon_single-level"
mkdir -p work/wind "$(dirname "$OUT")"

# Find the newest run that already has its +120 h file.
best=""
for rr in 00 06 12 18; do
  for f in $(curl -fsSL "$BASE/$rr/u_10m/" | grep -o "${PAT}_[0-9]\{10\}_120_U_10M.grib2.bz2" | sort -u); do
    run=$(echo "$f" | grep -o '_[0-9]\{10\}_' | tr -d _)
    if [[ "$run" > "$best" ]]; then best="$run"; fi
  done
done
if [ -z "$best" ]; then echo "No complete ICON-EU run found"; exit 1; fi
rr="${best:8:2}"
echo "Using ICON-EU run $best UTC"

for h in $(seq 0 78) $(seq 81 3 120); do
  s=$(printf %03d "$h")
  for var in U V; do
    lv=$(echo "$var" | tr UV uv)
    curl -fsSL "$BASE/$rr/${lv}_10m/${PAT}_${best}_${s}_${var}_10M.grib2.bz2" | bunzip2 > "work/wind/${var}_${s}.grib2"
  done
done

# Exact 0.05 degree grid over the area (GRIB1 stores thousandths of a degree).
python - <<'EOF'
import os, math
x0 = math.ceil(float(os.environ["LON_MIN"]) * 20) / 20
x1 = math.floor(float(os.environ["LON_MAX"]) * 20) / 20
y0 = math.ceil(float(os.environ["LAT_MIN"]) * 20) / 20
y1 = math.floor(float(os.environ["LAT_MAX"]) * 20) / 20
nx = round((x1 - x0) / 0.05) + 1
ny = round((y1 - y0) / 0.05) + 1
open("work/windgrid.txt", "w").write(
    f"gridtype = lonlat\nxsize = {nx}\nysize = {ny}\n"
    f"xfirst = {x0:.3f}\nxinc = 0.05\nyfirst = {y0:.3f}\nyinc = 0.05\n")
print(open("work/windgrid.txt").read())
EOF

BOX="$(python -c "import os;print(f\"{float(os.environ['LON_MIN'])-0.3},{float(os.environ['LON_MAX'])+0.3},{float(os.environ['LAT_MIN'])-0.3},{float(os.environ['LAT_MAX'])+0.3}\")")"
cdo -s cat work/wind/U_*.grib2 work/u_all.grib2
cdo -s cat work/wind/V_*.grib2 work/v_all.grib2
cdo -s -f grb1 -b P12 -setltype,105 -setlevel,10 -setparam,33.2 -remapbil,work/windgrid.txt -sellonlatbox,$BOX work/u_all.grib2 work/wu.grb
cdo -s -f grb1 -b P12 -setltype,105 -setlevel,10 -setparam,34.2 -remapbil,work/windgrid.txt -sellonlatbox,$BOX work/v_all.grib2 work/wv.grb
cdo -s merge work/wu.grb work/wv.grb work/wind_merged.grb 2>/dev/null || cat work/wu.grb work/wv.grb > work/wind_merged.grb

# Express forecast times in hours, the unit OpenCPN understands.
python - "$OUT" <<'EOF'
import sys
MIN = {0: 1, 1: 60, 2: 1440, 10: 180, 11: 360, 12: 720, 13: 15, 14: 30}
d = bytearray(open("work/wind_merged.grb", "rb").read())
pos = n = 0
while (i := d.find(b"GRIB", pos)) >= 0:
    length = int.from_bytes(d[i+4:i+7], "big")
    p = i + 8
    unit, tri = d[p+17], d[p+20]
    if unit != 1 and unit in MIN:
        if tri == 10:
            p1, p2 = int.from_bytes(d[p+18:p+20], "big"), 0
        else:
            p1, p2 = d[p+18], d[p+19]
        m1, m2 = p1 * MIN[unit], p2 * MIN[unit]
        if m1 % 60 == 0 and m2 % 60 == 0:
            h1, h2 = m1 // 60, m2 // 60
            if tri == 10 or (tri == 0 and h1 > 255):
                d[p+20] = 10
                d[p+18:p+20] = h1.to_bytes(2, "big")
            else:
                d[p+18], d[p+19] = h1, h2
            d[p+17] = 1
    n += 1
    pos = i + length
open(sys.argv[1], "wb").write(d)
print(f"{n} wind records written")
EOF

echo "---- WIND GRIB summary ----"
cdo sinfon "$OUT" | head -30
ls -lh "$OUT"
