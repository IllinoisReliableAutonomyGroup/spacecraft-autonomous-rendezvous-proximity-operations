# Cross-tool comparison of Section 5.4: the simplified docking benchmark

Section 5.4 of the paper compares Verse with JuliaReach and CORA on a simplified version of `apo-dock` in which the
sensor-triggered transitions are replaced by time-triggered ones. This directory holds the specification of that benchmark,
the Verse driver that produces the reference traces and the per-step metric, the JuliaReach model, and the CORA model with
the outputs of its recorded run (CORA needs MATLAB, which the Docker image does not contain).

```
README.md             this specification
verse/                crosstool_verse.py: simulations, verification and metric with the artifact's Verse (same model as the row tools-baseline)
juliareach/           model.jl, simulate.jl, verify.jl and the Julia project environment (ReachabilityAnalysis.jl)
cora/                 docking_simple_model.m, docking_simple_sim.m, docking_simple_verify.m, run_cora.sh (CORA v2026.1.0, MATLAB R2026a);
                      results-2026-12-22/ holds result.json, diam.csv, reach_hull.csv and the logs of the recorded run
```

The source of truth is the Verse scenario at tag `tacas27-sensor-programs` (commit 6a6c87a), vendored in this artifact under
`verse/demo/aprod/`: `orbital_docking_demo_ver_simple_same_real.py` (driver), `orbital_docking_agent_simple_same_real.py`
(dynamics, `OrbitalAgent.TC_simulate`), `orbital_docking_controller_simple_same_real.py` (discrete logic) and
`orbital_docking_sensor_simple_same_real.py` (resets). The summary below is derived from them; the row `tools-baseline` of
`run_row.sh` runs the same driver.

## Continuous state (18 + 2 clocks), in the order of the Verse trace columns after the time column

x = (x, y, z, vx, vy, vz): true relative state of the deputy in the chief's LVLH frame (km, km/s);
r = (rx, ry, rz, rvx, rvy, rvz): reference state the deputy tracks (same units);
e = (ex, ey, ez, evx, evy, evz): estimation error, estimate = x + e;
timer, time: clocks (s). Verse trace rows are [t, x(6), r(6), e(6), timer, time].
Inside `TC_simulate` the local variable names `e` and `x_ref` are swapped relative to the slices; the net effect is the
layout above (slice 6:12 is the reference, 12:18 the error).

## Constants

n = 0.0012 (mean motion, rad/s), m = 10000 (kg), u_limit = 25.
A = [0 0 0 1 0 0; 0 0 0 0 1 0; 0 0 0 0 0 1; 3n^2 0 0 0 2n 0; 0 0 0 -2n 0 0; 0 0 -n^2 0 0 0]; B = [0_{3x3}; I_3/m].
Q = diag(100,100,100,1,1,1), R = 100 I_3, S = continuous algebraic Riccati solution of (A,B,Q,R), g = R^{-1} B^T S (3x6).
Each tool computes g with its own CARE solver and records it to 12 digits in its `result.json`; the Verse value comes from
`scipy.linalg.solve_continuous_are`. The values agree to about 1e-9.

## Flow

Control u = g (target - (x + e)), then clamped in 2-norm: if ||u||_2 > u_limit, u := u * u_limit/||u||_2.
dx/dt = A x + B u; de/dt = A e; dtimer/dt = 1; dtime/dt = 1.
Mode NMT: target = r, dr/dt = A r. Mode Docking: target = 0, dr/dt = 0.
Where the clamp is inactive on the reachable set, the closed loop is linear:
d/dt [x; r; e] = [[A - B g, B g, -B g]; [0, A, 0]; [0, 0, A]] [x; r; e] in NMT; in Docking the target is 0, so the middle
block column of the first row becomes 0 and the r-row becomes 0. The clamp is active during the first part of Docking, so
every tool has to bound ||g (target - x - e)||_2 over its reach set at every step and treat the saturated steps soundly;
`diam.csv` of each tool records the bound per step.

## Initial set (mode NMT; timer = time = 0)

x(0) = (0, 85, 0, 0.0405, 0, 0) exactly (0.0405 = n/2 * 75 * 0.9); r(0) = (0, 75, 0, 0.045, 0, 0) exactly;
ex, ey, ez each in [-2.5, 2.5]; evx = evy = evz = 0.
Initial L1 diameter: 15 (three coordinates of width 5).

## Discrete logic, as Verse executes it with step 1 s (guards are checked once per step)

The controller keeps a flag go_mode in {Passive, Active}.
1. When timer >= 900 and go_mode = Passive: go_mode := Active, timer := 0; and if also time >= 1780 and the mode is
   NMT: mode := Docking.
2. When go_mode = Active (at the next step, 1 s later): the sensor resets the error, ex, ey, ez each to a fresh value in
   [-0.5, 0.5] and evx, evy, evz each to a fresh value in [-1e-5, 1e-5] (boxes in verification; in simulation a random point
   uniformly in the ball of radius 0.5, and 1e-5 for velocity); then go_mode := Passive.
The ground updates are therefore at t = 900/901, 1800/1801 (with the switch to Docking at 1800), 2700/2701, and the horizon
ends at 3600. The Verse driver extracts the actual transition times and modes from the reach tree into
`verse/out/transitions.json`; the other tools use those times.
Horizon T = 3600 s, step 1 s.

## Metric (Verse `verse/utils/star_diams.py::time_step_diameter_rect`)

At each step, for each tree node alive at that step, take the axis-aligned bounding box of the node's reach set over all
state coordinates and its L1 diameter, the sum over coordinates of the box widths. The step's diameter is the maximum over
nodes. F/I = final-step diameter / 15; A/I = mean over steps / 15. The Verse demo includes the two clock coordinates in the
sum (the values the paper prints); every tool also reports the 18-state values, which exclude the clocks and are the ones to
compare across tools. Each tool also records the infinity-norm width (maximum coordinate width) per step.

## Outputs, one directory per tool (`<tool>/out/`, not committed)

* `sim_k.csv` for k = 1..5: columns `t,x,y,z,vx,vy,vz,rx,ry,rz,rvx,rvy,rvz,ex,ey,ez,evx,evy,evz` at t = 0, 1, ..., 3600,
  for the initial position errors k=1: (2.5, 2.5, 2.5); k=2: (-2.5, -2.5, -2.5); k=3: (2.5, -2.5, 0); k=4: (0, 0, 0);
  k=5: (-1.25, 2.5, -0.5). The Verse driver runs these with numpy seeded (seed 0 before each run), so the random reset
  values appear in its CSV (the e columns at the first row after each reset). The Julia simulator takes the Verse output
  directory as an optional argument and, when given, applies exactly those reset values at the same times and reports the
  maximum difference per coordinate; without it, it resets the error to 0.
* `reach_hull.csv`: per step t, lower and upper bound of each of the 18 state coordinates, hull over all nodes alive at t.
* `diam.csv`: per step t, the L1 diameter and the infinity-norm width as defined above, and the bound on ||u||.
* `result.json`: tool and version, hostname and CPU model, runtime of the verification call alone in seconds (for Julia
  both the first call, which includes compilation, and a second call), F/I, A/I, diam_0 = 15, the maximum ||u|| bound over
  the reach set, the gain g, and any deviation from this specification with the reason.
