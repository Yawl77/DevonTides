#!/usr/bin/env bash
# Convert work/waves.nc to GRIB1 on the same grid as the currents.
# 100 = significant height of combined wind waves and swell (HTSGW)
# 101 = wave direction, degrees true, coming FROM (WVDIR)
set -euo pipefail
OUT="${1:-out/south-devon-waves.grb}"
mkdir -p "$(dirname "$OUT")"

cdo -s -f grb1 -b P12 -setltype,1 -setparam,100.2 -remapnn,work/grid.txt -selname,VHM0 work/waves.nc work/hs.grb
cdo -s -f grb1 -b P12 -setltype,1 -setparam,101.2 -remapnn,work/grid.txt -selname,VMDR work/waves.nc work/dir.grb
cdo -s merge work/hs.grb work/dir.grb work/waves_merged.grb 2>/dev/null || cat work/hs.grb work/dir.grb > work/waves_merged.grb

# OpenCPN rejects CDO's time-unit code 13; every record is an instant, so set it to 1 (hours).
python - "$OUT" <<'PY'
import sys
d = bytearray(open("work/waves_merged.grb", "rb").read())
if not d:
    raise SystemExit("Wave GRIB is empty")
pos = n = 0
while (i := d.find(b"GRIB", pos)) >= 0:
    length = int.from_bytes(d[i+4:i+7], "big")
    if d[i+8+18] == 0 and d[i+8+19] == 0:
        d[i+8+17] = 1
    n += 1
    pos = i + length
open(sys.argv[1], "wb").write(d)
print(f"{n} wave records written")
PY

echo "---- WAVE GRIB summary ----"
cdo sinfon "$OUT" | head -20
ls -lh "$OUT"
