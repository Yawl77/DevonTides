#!/usr/bin/env bash
# Convert work/clean.nc (uo/vo surface currents) into a GRIB1 file that the
# OpenCPN GRIB plugin reads as ocean current:
#   uo -> parameter 49 (UOGRD, u-component of current), WMO table 2
#   vo -> parameter 50 (VOGRD, v-component of current), WMO table 2
# Level type 1 = surface. 12-bit packing keeps the file small (~1.5 mm/s steps).
set -euo pipefail
OUT="${1:-out/south-devon-currents.grb}"
mkdir -p "$(dirname "$OUT")"

cdo -s -f grb1 -b P12 -setltype,1 -setparam,49.2 -selname,uo work/clean.nc work/u.grb
cdo -s -f grb1 -b P12 -setltype,1 -setparam,50.2 -selname,vo work/clean.nc work/v.grb
# Interleave U and V per time step (OpenCPN is happy either way, but this is tidier).
cdo -s merge work/u.grb work/v.grb "$OUT" 2>/dev/null || cat work/u.grb work/v.grb > "$OUT"

echo "---- GRIB summary ----"
cdo sinfon "$OUT" | head -40
ls -lh "$OUT"
