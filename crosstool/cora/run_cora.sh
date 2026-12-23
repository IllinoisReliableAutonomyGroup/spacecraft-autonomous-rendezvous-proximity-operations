#!/bin/bash
# CORA side of the cross-tool comparison (Section 5.4): the simulation check against the Verse traces, then the
# verification. Writes to ./out (sim_1..5.csv, reach_hull.csv, diam.csv, result.json, sim.log, verify.log).
#
# usage: [MATLAB=...] [MATLAB_FLAGS=...] [CORA_ROOT=...] [VERSE_OUT=...] bash run_cora.sh
#   MATLAB        MATLAB executable (default: matlab on PATH). The recorded run used R2026a.
#   MATLAB_FLAGS  extra launch flags, e.g. "-licmode onlinelicensing" for a sign-in (Individual) license.
#   CORA_ROOT     CORA checkout at tag v2026.1.0 (default: ./CORA next to this script):
#                 git clone --branch v2026.1.0 --depth 1 https://github.com/TUMcps/CORA "$CORA_ROOT"
#   VERSE_OUT     output directory of ../verse/crosstool_verse.py (default: ../verse/out). When its sim_resets.json
#                 exists, the simulation check replays the Verse reset values and prints the differences; otherwise
#                 the error is reset to 0 and nothing is compared.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MATLAB="${MATLAB:-matlab}"
MATLAB_FLAGS="${MATLAB_FLAGS:-}"
CORA_ROOT="${CORA_ROOT:-$HERE/CORA}"
VERSE_OUT="${VERSE_OUT:-$HERE/../verse/out}"
OUT="$HERE/out"
mkdir -p "$OUT"
if [ ! -d "$CORA_ROOT/contDynamics" ]; then
    echo "CORA not found at $CORA_ROOT; clone it there (git clone --branch v2026.1.0 --depth 1 https://github.com/TUMcps/CORA \"$CORA_ROOT\") or set CORA_ROOT" >&2
    exit 1
fi
if [ -f "$VERSE_OUT/sim_resets.json" ]; then
    SIM_CALL="docking_simple_sim('$OUT', '$VERSE_OUT')"
else
    echo "note: $VERSE_OUT/sim_resets.json not found; the simulation check resets the error to 0 and skips the comparison"
    SIM_CALL="docking_simple_sim('$OUT')"
fi
echo "== MATLAB version =="
$MATLAB $MATLAB_FLAGS -nodisplay -nosplash -batch "disp(version)"
echo "== simulation check =="
$MATLAB $MATLAB_FLAGS -nodisplay -nosplash -batch "addpath('$HERE'); $SIM_CALL" 2>&1 | tee "$OUT/sim.log"
echo "== verification =="
$MATLAB $MATLAB_FLAGS -nodisplay -nosplash -batch "addpath(genpath('$CORA_ROOT')); addpath('$HERE'); res = docking_simple_verify('$OUT'); disp(res)" 2>&1 | tee "$OUT/verify.log"
echo "== done =="
ls -l "$OUT"/reach_hull.csv "$OUT"/diam.csv "$OUT"/result.json
