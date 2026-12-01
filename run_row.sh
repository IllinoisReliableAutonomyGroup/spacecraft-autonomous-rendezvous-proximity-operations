#!/bin/bash
# Run one row of Table 2 (or a sensitivity configuration) end to end: configure the scenario's constants, verify, save the
# reachable-set tree under out/<row>/, and evaluate the row's property.
#   usage: VENV=./venv bash run_row.sh <row>      (inside the Docker image VENV is unset and the system python is used)
#   rows:  apo-dock apo-dock-T10 apo-dock-eps075 apo-dock-eps100 apo-dock-T20 apo-dock-degraded
#          apo-avoid apo-avoid-eps025 apo-avoid-T10 apo-avoid-eps075 apo-avoid-eps100
#          apo-track-2 apo-track-2-e1 apo-track-3 apo-track-3-e1  rdv-2 rdv-3  tools-baseline
#   outputs in out/<row>/: run.log (the scenario script's output), tree_0.json and tree_runs.jsonl (the verified tree, its
#          runtime and node count), config.txt (the constants in effect), verdict.json or separation.json (the property check).
#   Exits non-zero if the scenario script raises or produces no tree. `python scripts/collect_results.py out` tabulates the rows.
#   Configuration: the four Verse files that carry the scenario constants (docking and reach-avoid sensor and controller) are
#          regenerated from the pristine copies in config/ at the start of every row, each edit is checked, and the pristine
#          copies are put back on exit, so no row inherits the constants of the previous one. The docking sensitivity rows end
#          with the Section 5.3 simulation probe (SIM runs, seed SEED, default 20 and 0), whose witness count is in sim_summary.json.
#   SIM_ONLY=1 SIM=100 SEED=100 bash run_row.sh apo-dock-eps075   runs only the probe, with that row's constants, into
#          out/<row>/sim_summary_s100_n100.json (more seeds and runs for a configuration whose witness count is in question).
set -e
cd "$(dirname "$0")"; ROOT=$PWD; V=$ROOT/verse; A=$V/demo/aprod
if [ -n "$VENV" ]; then VENV=$(cd "$VENV" && pwd) || { echo "VENV=$VENV not found"; exit 1; }; PY=$VENV/bin/python; else PY=python; fi   # absolute: the run below changes directory
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-2} MKL_NUM_THREADS=${MKL_NUM_THREADS:-2} PYTHONWARNINGS=ignore
row=$1; [ -n "$row" ] || { sed -n 2,10p "$0"; exit 1; }
OUT=$ROOT/out/$row; mkdir -p "$OUT"
DOCK_S=$A/orbital_docking_sensor_gpa_parser_wrapper_freq.py; DOCK_C=$A/orbital_docking_controller_gpa_parser_freq.py
RA_S=$A/orbital_ra_sensor_gpa.py; RA_C=$A/orbital_ra_controller_gpa.py
PRISTINE=$ROOT/config    # the four files as committed at the Verse tag; every row starts from them
for f in "$DOCK_S" "$DOCK_C" "$RA_S" "$RA_C"; do [ -f "$PRISTINE/$(basename "$f")" ] || { echo "missing $PRISTINE/$(basename "$f")"; exit 1; }; done
restore() { for f in "$DOCK_S" "$DOCK_C" "$RA_S" "$RA_C"; do cp -f "$PRISTINE/$(basename "$f")" "$f"; done; }
trap restore EXIT
DOCK=$A/orbital_docking_demo_ver_gpa_parser_wrapper_freq.py; RA=$A/paper/orbital_ra_demo_ver_gpa.py
DOCK_EPS=0.5; DOCK_T=900; RA_EPS=0.5; RA_T=900; SIM=${SIM-}   # ground-noise radius (km) and update period (s) of each family
case $row in
  apo-dock)          script=$DOCK ;;
  apo-dock-T10)      script=$DOCK; DOCK_T=600 ;;
  apo-dock-T20)      script=$DOCK; DOCK_T=1200;  SIM=${SIM:-20} ;;
  apo-dock-eps075)   script=$DOCK; DOCK_EPS=0.75; SIM=${SIM:-20} ;;
  apo-dock-eps100)   script=$DOCK; DOCK_EPS=1.0;  SIM=${SIM:-20} ;;
  apo-dock-degraded) script=$DOCK; DOCK_EPS=1.25; DOCK_T=1200; SIM=${SIM:-20} ;;
  apo-avoid)         script=$RA ;;
  apo-avoid-eps025)  script=$RA; RA_EPS=0.25 ;;
  apo-avoid-eps075)  script=$RA; RA_EPS=0.75 ;;
  apo-avoid-eps100)  script=$RA; RA_EPS=1.0 ;;
  apo-avoid-T10)     script=$RA; RA_T=600 ;;
  apo-track-2)       script=$A/paper/orbital_true_multi_switch_ver_gpa.py ;;
  apo-track-2-e1)    script=$A/paper/var_switch2_ie10.py ;;
  apo-track-3)       script=$A/paper/orbital_true_multi_switch_ver_gpa_3dep_fix.py ;;
  apo-track-3-e1)    script=$A/paper/var_switch3_ie10.py ;;
  rdv-2)             script=$A/vis_dubins_rdvz/1c1n_ver_parser.py ;;
  rdv-3)             script=$A/vis_dubins_rdvz/1c1n_ver_parser_3.py ;;
  tools-baseline)    script=$A/orbital_docking_demo_ver_simple_same_real.py ;;
  *) echo "unknown row $row"; exit 1 ;;
esac
configure() {  # $1 pristine file name, $2 target, $3 sed expression, $4 pattern that must be present afterwards
  sed -e "$3" "$PRISTINE/$1" > "$2"
  grep -q -- "$4" "$2" || { echo "!! $row: configuring $1 failed, '$4' absent"; exit 1; }
}
configure orbital_docking_sensor_gpa_parser_wrapper_freq.py "$DOCK_S" "s/^epsilon = 0.5$/epsilon = $DOCK_EPS/" "^epsilon = $DOCK_EPS$"
configure orbital_docking_controller_gpa_parser_freq.py "$DOCK_C" "s/if ego.timer >= 900 and ego.go_mode/if ego.timer >= $DOCK_T and ego.go_mode/" "if ego.timer >= $DOCK_T and ego.go_mode"
configure orbital_ra_sensor_gpa.py "$RA_S" "s/^epsilon = 0.5$/epsilon = $RA_EPS/" "^epsilon = $RA_EPS$"
configure orbital_ra_controller_gpa.py "$RA_C" "s/if ego.timer >= 900:/if ego.timer >= $RA_T:/" "if ego.timer >= $RA_T:"
# the constants in effect for this run, read back from the files the scenario imports
{ echo "# $row  $(date -u +%FT%TZ)"; grep -H '^epsilon = ' "$DOCK_S" "$RA_S"; grep -H 'ego.timer >= ' "$DOCK_C" "$RA_C"; } | sed "s|$V/||" > "$OUT/config.txt"
probe() {  # the Section 5.3 simulation probe with the constants in effect; files carry seed and N when run alone
  tag=""; [ -n "$SIM_ONLY" ] && tag="_s${SEED:-0}_n$SIM"
  echo "== $row: $SIM simulated runs (seed ${SEED:-0}): entries into Docking against B =="
  ( cd "$V" && PYTHONPATH="$V:$A" "$PY" "$ROOT/scripts/sim_docking_terminal.py" "$V" "$SIM" "$OUT/sim_terminal$tag.json" --seed "${SEED:-0}" --box 8.5 -73 2.5 2 --summary "$OUT/sim_summary$tag.json" ) > "$OUT/sim$tag.log" 2>&1 \
    || { echo "!! $row: the simulation probe failed; last lines of $OUT/sim$tag.log:"; tail -15 "$OUT/sim$tag.log"; exit 1; }
  grep '\[sim\]' "$OUT/sim$tag.log" | tee "$OUT/sim_terminal$tag.txt"
}
if [ -n "$SIM_ONLY" ]; then
  [ -n "$SIM" ] && [ "$SIM" -gt 0 ] || { echo "SIM_ONLY needs a docking row with a probe, or SIM=<runs>"; exit 1; }
  probe; exit 0
fi
echo "== $row: verifying ($script) =="
rm -f "$OUT"/tree_0.json "$OUT"/tree_0.pkl "$OUT"/tree_runs.jsonl
set +e
( cd "$V" && PYTHONPATH="$V:$A" "$PY" "$ROOT/scripts/run_verse_headless.py" "$V" "$script" "$OUT/tree" ) > "$OUT/run.log" 2>&1
status=$?
set -e
grep -v 'ImportWarning\|_SixMeta\|^$\|polytope\|linprog' "$OUT/run.log" | grep '\[runner\]\|F/I\|Sim results\|Traceback\|Error\|No such file\|not found' || true
if [ $status -ne 0 ] || grep -q 'Traceback' "$OUT/run.log"; then
  echo "!! $row: the scenario script failed (exit $status); last lines of $OUT/run.log:"; tail -15 "$OUT/run.log"; exit 1
fi
tree=$(ls "$OUT"/tree_0.json 2>/dev/null || ls "$OUT"/tree_0.pkl 2>/dev/null) || { echo "!! $row: no tree produced; see $OUT/run.log (last lines follow)"; tail -5 "$OUT/run.log"; exit 1; }
echo "== $row: property check =="
case $row in
  apo-dock*)   $PY scripts/verdicts.py "$V" "$tree" --eps-g 10 --v-g 1e9 --box 8.5 -73 2.5 2 --json "$OUT/verdict.json" | grep 'MISSION\|MODE-ENTRY\|entry into' ;;
  apo-avoid*)  $PY scripts/pair_separation.py "$V" "$tree" --json "$OUT/separation.json" | tee "$OUT/separation.txt"
               echo "property: deputy stays >= 2.5 km from the obstacle (verified iff the certified separation above is >= 2.5)" ;;
  apo-track*)  $PY scripts/pair_separation.py "$V" "$tree" --json "$OUT/separation.json" | tee "$OUT/separation.txt"
               echo "property: deputies stay >= 5 km apart (verified iff every certified separation above is >= 5)" ;;
  rdv-*)       $PY scripts/pair_separation.py "$V" "$tree" --pos 1 2 --unit m --leaves --leaf-mode Complete --json "$OUT/separation.json" | tee "$OUT/separation.txt"
               echo "property: every agent in Complete at every leaf, largest leaf upper bound <= 3.1 m (eps_R), smallest lower bound over the run >= 1 m (d_min)" ;;
  tools-baseline) echo "cross-tool baseline: compare runtime and F/I with expected_results.md" ;;
esac
if [ -n "$SIM" ] && [ "$SIM" -gt 0 ]; then probe; fi
echo "== $row: outputs in $OUT =="
