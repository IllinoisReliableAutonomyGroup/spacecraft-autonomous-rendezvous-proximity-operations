# Expected results

Numbers the paper reports (Table 2 and Section 5.3) and what a reproduction run should give. Verification in Verse uses
DryVR-style sampled bloating, so repetitions are not bit-identical, but A/I and F/I reproduce to the two decimals printed
(repetitions on different machines differed below 0.1%, e.g. apo-avoid F/I 0.57524 and 0.57509); verdicts and certified
separations were stable across every repetition we made. The one row whose submitted ratios no later run reproduced,
apo-track-2, is noted below. "Paper" = values printed in the submission; "Repro" = `make all` and `make sensitivity` of this
version on 2026-12-01 (Apple M2, CPU-only CROWN, Python 3.10). The small outputs of that run are under `results/2026-12-01/`,
the trees of the October 2026 runs behind the submission under `results/`. Runtimes are wall-clock. The October run of the same
rows on the same machine was 1.0 to 1.4 times slower, so runtime differences below 40% are noise; Alex Yuan's workstation runs,
which the submission's runtime column reports for the base rows, were 1.6 to 5.6 times slower than the M2 (apo-dock 4455 s
against 795 s) except on rdv-2.

| row (`run_row.sh` id) | n | Runtime paper / repro | A/I paper / repro | F/I paper / repro | A/I Sim, F/I Sim (paper) | Verdict and check |
|---|---|---|---|---|---|---|
| `apo-dock` | 18 | 4455 s / 795 s | 0.70 / 0.70 | 0.73 / 0.73 | 0.30, 0.04 | verified: goal containment at ε_G = 10 km (leaf max ‖r‖ 8.92 km) and entry box [6.45,10.15]×[−74.36,−71.98] km ⊂ B = [6,11]×[−75,−71] |
| `apo-dock-T10` | 18 | – / 470 s | – / 0.63 | – / 0.81 | 0.22, 0.00 (repro) | verified: entry box [6.88,8.93]×[−74.35,−72.34] ⊂ B |
| `apo-avoid` | 24 | 125 s / 78 s | 0.66 / 0.66 | 0.58 / 0.58 | 0.53, 0.11 | verified: certified deputy–obstacle separation 2.75 km ≥ 2.5 |
| `apo-avoid-eps025` | 24 | – / 72 s | – / 0.60 | – / 0.50 | 0.39, 0.05 (repro) | verified: 3.87 km |
| `apo-avoid-T10` | 24 | – / 71 s | – / 0.59 | – / 0.62 | 0.43, 0.00 (repro) | verified: 3.82 km |
| `apo-track-2` | 36 | 279 s / 116 s | 0.68 / 0.68 (submission: 0.75) | 0.55 / 0.55 (submission: 0.79) | 0.35, 0.15 | inconclusive: certified separation 0.94 km < 5 km (boxes of the two leading deputies nearly meet at t = 241 s). The submission's 0.75 / 0.79 were not reproduced by this artifact or by the AE reviewers (0.68 / 0.55 on three machines); the camera-ready carries 0.68 / 0.55 |
| `apo-track-2-e1` | 36 | – / 105 s | – / 0.47 | – / 0.55 | 0.23, 0.14 (repro) | verified: 5.40 km |
| `apo-track-3` | 54 | 670 s / 348 s | 0.87 / 0.87 | 0.82 / 0.82 | 0.43, 0.14 | inconclusive: 0.94 km (first pair); other pairs ≥ 31.7 km |
| `apo-track-3-e1` | 54 | – / 339 s | – / 0.75 | – / 0.82 | 0.32, 0.14 (repro) | verified: 5.40 km |
| `rdv-2` | 8 | 4.57 s / 5.7 s | 4.76 / 4.76 | 24.12 / 24.12 | 1.76, 1.31 | verified: all 8 leaves Complete at t = 7.3 s; distance between the two position boxes (x, y; `--pos 1 2`) at the leaves: lower bounds 1.09–1.76 m, upper bounds 2.55–3.05 m, so ε_R = 3.1 m; the lower bound over the whole run is 1.05 m (t = 7.2 s), so d_min = 1 m |
| `rdv-3` | 12 | 215.9 s / 132 s | 286.40 / 286.40 | 1248.03 / 1248.03 | 1.039, 0.00 | inconclusive: 4 of 25 leaves not all Complete; car1/car2 boxes overlap at t = 13.65 s (lower bound 0). `prepare.sh` sets the initial width diam_0 = 0.04 the paper's row uses (raw final 49.92, raw average 11.46) |
| `tools-baseline` | 18 | 26.74 s / 11.7 s | – / 1.32 | 1.18 / 1.18 | – | Verse side of the CORA/JuliaReach comparison (simplified docking, time-based guards). JuliaReach (43.71 s) and CORA (716.49 s) models are not in this artifact. |

Sensitivity configurations (Section 5.3), docking unless noted. The simulation probe (`scripts/sim_docking_terminal.py`, run by
`run_row.sh` after each docking sensitivity row) draws the initial states and the sensor noise from numpy seeded with `SEED`
(default 0) over `SIM` runs (default 20), so its witness count reproduces; `SIM_ONLY=1 SIM=100 SEED=100 bash run_row.sh <row>` runs
a 100-run probe alone with the row's constants (`out/<row>/sim_summary_s100_n100.json`). The collector checks the counts within ±1,
since a run whose entry estimate lies within a few metres of the boundary of B can fall on the other side on another platform.
The submission's counts came from an unseeded probe (October 2026, `results/variants/*_sim_terminal.json`).

| id | change | Repro runtime | A/I, F/I | result |
|---|---|---|---|---|
| `apo-dock-degraded` | ε_g,max = 1.25 km and T_g = 20 min | 1301 s | 1.04, 0.80 | goal verified (leaf max ‖r‖ 8.49 km); entry boxes up to x ∈ [0.6, 20.4], y ∈ [−80.6, −63.8] km leave B; 5 of 20 simulated runs (seed 0) enter Docking outside B, estimate errors 0.7 to 1.05 km, e.g. sim 15 with estimate (7.36, −75.57) km against true (7.45, −74.53) km → violated with witness. The October probe also gave 5 of 20; its witness quoted in the paper, estimate (3.0, −65.7) against true (6.9, −68.8) km, is sim 13 of `results/docking_degraded_sim_terminal.json` |
| `apo-dock-eps075` | ε = 0.75 km | 609 s | 0.79, 0.80 | entry box x up to 11.47 km leaves B by < 0.5 km; goal not certified (leaf set reaches 10.8 km); 0 of 20 simulated runs (seed 0) and 3 of 100 (seed 100) enter Docking outside B, the first with estimate (8.11, −75.15) km against true (7.47, −74.46) km at t = 2465 s. The submission reports 0 of 20 and inconclusive; the 100-run probe exhibits a witness |
| `apo-dock-eps100` | ε = 1.0 km | 394 s | 0.87, 0.86 | entry box x up to 12.75 km; goal not certified (leaf set reaches 12.6 km); 3 of 20 simulated runs (seed 0) enter outside B (5 of 20 in the October probe) → violated |
| `apo-dock-T20` | T_g = 20 min | 598 s | 0.84, 0.60 | goal verified; entry box x up to 11.32, y up to −70.76 km; 0 of 20 (seed 0) and 0 of 100 (seed 100) witnesses → inconclusive |
| `apo-avoid-eps075` / `apo-avoid-eps100` | ε = 0.75 / 1.0 km | 83 s / 90 s | 0.73, 0.65 / 0.80, 0.72 | certified separation 1.62 km / 0.37 km < 2.5 → inconclusive |

Leaf and entry checks: `scripts/verdicts.py` (docking: goal containment on every leaf, entry box vs B), `scripts/pair_separation.py`
(minimum over time of the box-to-box distance between two agents; `--leaves` adds the bounds and modes at the leaves, used for the
rendezvous rows). `python scripts/collect_results.py out` prints every row under `out/` next to the values in
`expected_results.json` and flags a row whose verdict or constants differ, whose A/I or F/I is off by more than 10% (or 0.03), or
whose certified separation is off by more than 10% (or 0.05); `make all`, `make sensitivity`, and `make smoke` end with it. Simulation baselines: `scripts/sim_docking_baseline.py`,
`scripts/sim_ra_baseline.py` (N = 25), and the switch-track scripts' own simulation blocks.
