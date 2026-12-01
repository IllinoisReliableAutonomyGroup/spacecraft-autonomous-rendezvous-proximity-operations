| row | n | runtime s (expected) | A/I (expected) | F/I (expected) | verdict (expected) | check | constants | status |
|---|---:|---:|---:|---:|---|---|---|---|
| apo-dock | 18 | 795 (795) | 0.70 (0.70) | 0.73 (0.73) | verified (verified) | goal holds; entry box inside B | dock: eps 0.5 km, T 900 s | ok |
| apo-dock-T10 | 18 | 470 (470) | 0.63 (0.63) | 0.81 (0.81) | verified (verified) | goal holds; entry box inside B | dock: eps 0.5 km, T 600 s | ok |
| apo-avoid | 24 | 78 (78) | 0.66 (0.66) | 0.58 (0.58) | verified (verified) | certified separation 2.75 km (threshold 2.5) | ra: eps 0.5 km, T 900 s | ok |
| apo-avoid-eps025 | 24 | 72 (72) | 0.60 (0.60) | 0.50 (0.50) | verified (verified) | certified separation 3.87 km (threshold 2.5) | ra: eps 0.25 km, T 900 s | ok |
| apo-avoid-T10 | 24 | 71 (71) | 0.59 (0.59) | 0.62 (0.62) | verified (verified) | certified separation 3.82 km (threshold 2.5) | ra: eps 0.5 km, T 600 s | ok |
| apo-track-2 | 36 | 116 (116) | 0.68 (0.68) | 0.55 (0.55) | inconclusive (inconclusive) | certified separation 0.94 km (threshold 5.0) |  | ok |
| apo-track-2-e1 | 36 | 105 (105) | 0.47 (0.47) | 0.55 (0.55) | verified (verified) | certified separation 5.40 km (threshold 5.0) |  | ok |
| apo-track-3 | 54 | 348 (348) | 0.87 (0.87) | 0.82 (0.82) | inconclusive (inconclusive) | certified separation 0.94 km (threshold 5.0) |  | ok |
| apo-track-3-e1 | 54 | 339 (339) | 0.75 (0.75) | 0.82 (0.82) | verified (verified) | certified separation 5.40 km (threshold 5.0) |  | ok |
| rdv-2 | 8 | 6 (6) | 4.76 (4.76) | 24.12 (24.12) | verified (verified) | leaves all Complete; leaf upper bound 3.05 m (eps_R 3.1); lower bound over the run 1.05 m (d_min 1.0) |  | ok |
| rdv-3 | 12 | 132 (132) | 286.40 (286.40) | 1248.03 (1248.03) | inconclusive (inconclusive) | leaves NOT all Complete; leaf upper bound 7.64 m (eps_R 3.1); lower bound over the run 0.00 m (d_min 1.0) |  | ok |
| tools-baseline | 18 | 12 (12) | 1.32 (1.32) | 1.18 (1.18) | – (–) |  |  | ok |
| apo-dock-degraded | 18 | 1301 (1301) | 1.04 (1.04) | 0.80 (0.80) | violated (violated) | goal holds; entry box leaves B; simulation: 5 of 20 runs enter Docking outside B (seed 0) | dock: eps 1.25 km, T 1200 s | ok |
| apo-dock-eps075 | 18 | 609 (609) | 0.79 (0.79) | 0.80 (0.80) | violated (inconclusive) | goal FAILS; entry box leaves B; simulation: 0 of 20 runs enter Docking outside B (seed 0); 100-run probe (seed 100): 3 outside B | dock: eps 0.75 km, T 900 s | ok |
| apo-dock-eps100 | 18 | 394 (394) | 0.87 (0.87) | 0.86 (0.86) | violated (violated) | goal FAILS; entry box leaves B; simulation: 3 of 20 runs enter Docking outside B (seed 0) | dock: eps 1.0 km, T 900 s | ok |
| apo-dock-T20 | 18 | 598 (598) | 0.84 (0.84) | 0.60 (0.60) | inconclusive (inconclusive) | goal holds; entry box leaves B; simulation: 0 of 20 runs enter Docking outside B (seed 0); 100-run probe (seed 100): 0 outside B | dock: eps 0.5 km, T 1200 s | ok |
| apo-avoid-eps075 | 24 | 83 (83) | 0.73 (0.73) | 0.65 (0.65) | inconclusive (inconclusive) | certified separation 1.62 km (threshold 2.5) | ra: eps 0.75 km, T 900 s | ok |
| apo-avoid-eps100 | 24 | 90 (90) | 0.80 (0.80) | 0.72 (0.72) | inconclusive (inconclusive) | certified separation 0.37 km (threshold 2.5) | ra: eps 1.0 km, T 900 s | ok |
