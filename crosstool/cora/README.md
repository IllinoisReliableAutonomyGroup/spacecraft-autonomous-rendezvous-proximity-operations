# CORA side of the cross-tool comparison (Section 5.4)

The simplified docking benchmark of `../README.md` in CORA v2026.1.0 (git tag `v2026.1.0`, commit 904a4442) on MATLAB
R2026a. The scripts were run once, on 2026-12-22, on the machine that produced the Verse and JuliaReach reference runs
(`orange`, AMD Ryzen 9 9950X3D, Linux); `results-2026-12-22/` holds that run's `result.json`, `diam.csv`, `reach_hull.csv`
and logs. MATLAB is not part of the Docker image, so the recorded outputs stand in for a run where no MATLAB is available.

## Files

| file | content |
|---|---|
| `docking_simple_model.m` | constants, LQR gain `g`, the 20-state closed-loop matrices (18 states plus the two clocks, derivative 1 through the affine term of `linearSys`), the saturated and the blended Docking dynamics as `nonlinearSys`, initial set, reset box, event schedule |
| `docking_simple_sim.m` | the five simulations of `../README.md` with the 2-norm clamp (ode45, RelTol 1e-9, AbsTol 1e-12); writes `sim_k.csv`; with the Verse output directory as second argument it replays the reset values of `sim_resets.json` and prints the maximum difference per coordinate against the Verse `sim_k.csv` |
| `docking_simple_verify.m` | the reachability computation; writes `reach_hull.csv`, `diam.csv`, `result.json` |
| `run_cora.sh` | runs the simulation check and then the verification into `out/` |
| `results-2026-12-22/` | the recorded run: `result.json`, `diam.csv`, `reach_hull.csv`, `sim.log`, `verify.log` |

## How to run

Requirements: MATLAB (R2026a used) with the Symbolic Math, Optimization and Statistics and Machine Learning toolboxes
(the Control System Toolbox is optional, see "CORA requirements"), and a CORA checkout at tag `v2026.1.0`:

```sh
cd crosstool/cora
git clone --branch v2026.1.0 --depth 1 https://github.com/TUMcps/CORA CORA      # or set CORA_ROOT to an existing checkout
bash run_cora.sh                                                                 # MATLAB=... CORA_ROOT=... VERSE_OUT=... override the defaults
```

`run_cora.sh` prints the MATLAB version, runs `docking_simple_sim` (with the Verse reset values when `../verse/out/sim_resets.json`
exists, the output of `../verse/crosstool_verse.py`) and then `docking_simple_verify`, writing everything to `out/`. With a
sign-in (Individual) license, `MATLAB_FLAGS="-licmode onlinelicensing"` lets a headless `-batch` run use the cached sign-in.
Interactive equivalent:

```matlab
addpath(genpath('CORA')); cd crosstool/cora
out = docking_simple_sim('out', '../verse/out');   % sim_1.csv ... sim_5.csv; omit the second argument to reset the error to 0
res = docking_simple_verify('out');                % reach_hull.csv, diam.csv, result.json
```

Options of `docking_simple_verify` (name-value pairs, defaults shown): `'timeStep',1, 'taylorTerms',4, 'zonotopeOrder',20` for
the linear segments (CORA's `example_linear_reach_01_5dim.m`, `linAlg = 'standard'`, `reductionTechnique` at CORA's default
`girard`); `'nl_zonotopeOrder',50, 'nl_taylorTerms',4, 'nl_tensorOrder',2` for the `nonlinearSys` steps (CORA's
`example_nonlinear_reach_01_tank.m`, `alg = 'lin'`); `'nl_block',10` steps per `reach` call of the saturated model;
`'nl_simplify','none'` (`options.lagrangeRem.simplify`). The recorded run used the defaults.

MATLAB Online works as well: upload the CORA checkout and this directory to MATLAB Drive and run the interactive commands.
For a Docker route, the CORA repeatability template (`unitTests/ci/repeatability-template` in the CORA repository) wraps a
MATLAB image with a user-supplied license server or license file; it was not used here.

## Model and schedule

State `z = [x; r; e; timer; time]` (20), `w = g (target - (x + e))` with `target = r` in NMT and `0` in Docking, thrust
`u = w` if `||w|| <= 25` and `u = 25 w/||w||` otherwise; `x' = A x + B u`, `e' = A e`, `r' = A r` (NMT) or `0` (Docking),
clocks with derivative 1. Ground updates in force at t = 900, 1800 (NMT to Docking) and 2700, the times of the Verse
`transitions.json`: `timer := 0`, `e :=` box `[-0.5,0.5]^3 x [-1e-5,1e-5]^3` (verification) or the value of the Verse
`sim_resets.json` (simulation). Rows at an update time hold the post-update state, as the Verse `sim_k.csv` do. Initial set:
`x(0)`, `r(0)` as in `../README.md`, `ex, ey, ez` in `[-2.5, 2.5]`, velocities of `e` zero; horizon 3600, step 1. The
`deviations` field of `result.json` lists the departures from the specification (which it calls `MODEL.md`, the file name
of the specification when the scripts were written): the guard `timer >= 900` is not evaluated and the updates are applied
at 900, 1800, 2700 as Verse executes them, not one step later; the clamp is active on the Docking phase; at an update time
the sets before and after the update are both counted as alive; the metric is over the 18 physical states.

## What the verification does

Every transition is time-triggered at a step boundary, so the script does not build a `hybridAutomaton`: it calls `reach`
on each of the four segments `[0,900]`, `[900,1800]`, `[1800,2700]`, `[2700,3600]`, takes the final time-point zonotope and
applies the update to it, `M_zero_timer * (M_zero_e * Z) + reset_box_z` (`mtimes` and `plus` of `@zonotope`). This is the
Verse semantics at the update instant. `hybridAutomaton/reach` would instead detect the guard `timer >= 900` on the
time-interval sets and enclose the intersection with the guard hyperplane (`options.guardIntersect`, `enclose`,
`guardOrder`), inflating the successor by one step of flow and making the jump time an interval; the fresh error would have
to enter through the `B u` term of `linearReset(A,B,c)`, where `u` is the location's flow input.

NMT phase `[0, 1800]`: `linearSys` of the unclamped loop. The sound bound on `||w||` over every time-interval set
(`|Gw c| + sum_j |Gw g_j|` for the zonotope `(c, G)`) is checked against 25; the value is 17.71 at t = 0 and below 0.03
before each update, so the linear model is the Verse model there. (The Verse bound of 31.9 at t = 900 comes from its
rectangles, which lose the correlation between `x` and `e`; the zonotope keeps it.)

Docking phase `[1800, 3600]`: the clamp is active from the switch (the deputy is about (32, -42, 0) km from the chief,
`||w||` is 54 to 62 over the post-update set). Each step `[t, t+1]` from the current zonotope `Z` is computed with the model
that is valid on the whole set, chosen from the sound bounds `[w_lo, w_hi]` on `||w||` over `Z`:

* `sat` (`w_lo >= 25`): `nonlinearSys` `docking_sat`, `u = 25 w/||w||` (`M.f_sat`), `alg = 'lin'`, `tensorOrder = 2`; run
  `nl_block` steps per call;
* `lin` (`w_hi <= 25`): `linearSys` `docking_Docking`, run to the end of the segment;
* `blend` (otherwise): `nonlinearSys` `docking_blend`, `u = kappa w` with `kappa = u(1)` a time-varying input in
  `[kappa_lo, 1]` (`params.U = zonotope(interval(kappa_lo,1))`), one step.

A step is accepted only after the computed time-interval set `R` confirms the model on all of `R`: `w_lo(R) >= 25` for
`sat`, `w_hi(R) <= 25` for `lin`, `w_hi(R) <= 25/kappa_lo` for `blend` (then `kappa(x) = min(1, 25/||w(x)||)` lies in
`[kappa_lo, 1]` for every `x` in `R`, so the blended differential inclusion contains the Verse vector field on `R`). Because
the model coincides with or contains the Verse dynamics on `R`, and a Verse trajectory cannot leave `R` without passing
through points of `R` where this holds, `R` over-approximates the Verse reachable set of the step. Rejected `sat`/`lin`
steps are recomputed as `blend`; a rejected `blend` step lowers `kappa_lo` (`kappa_lo = 0` is always sound) and repeats.
For `lin` and `sat` the accepted prefix of a multi-step call is kept and the computation resumes from the first rejected
step. The blended steps add the uncertainty `B (1 - kappa_lo) w`; the LQR contracts it afterwards (closed-loop time
constant about 140 s), so the final diameter is governed by the `e` block (linear, reset at 2700) and the `x` block that
tracks `-e`.

The symbolic derivative files of the two `nonlinearSys` (`CORAROOT/models/auxiliary/docking_sat/`, `docking_blend/`) are
generated by a one-step warm-up `reach` of each model before the timed computation and reused by all later calls (CORA
compares the stored dynamics and settings); `result.json` reports the warm-up time separately (`derivatives_warmup_s`).
`runtime_s` is the sum of the `reach` calls only, including rejected steps.

Metric (18 physical states, clocks excluded, as the `*_state18` values of the Verse `result.json`): at each t the L1
diameter of the interval hull of each time-point set alive at t (at an update time the set before and the set after the
update), the step value is the maximum over these sets; F/I = value at 3600 / 15, A/I = mean over t = 0 ... 3600 / 15.
`diam.csv` also holds the time-interval values of the step `[t, t+1]` (`*_timeint`, what the Verse rectangles report), the
`||w||` bounds and the model per step; `reach_hull.csv` the hull over the sets alive at t.

## Run record (2026-12-22, `results-2026-12-22/`)

MATLAB 26.1.0.3346908 (R2026a) Update 5, CORA v2026.1.0, `orange` (AMD Ryzen 9 9950X3D, Linux), default options, scripts as
committed. The Verse and JuliaReach reference runs (`../verse/`, `../juliareach/`) are from the same machine.

| quantity | CORA | JuliaReach | Verse |
|---|---|---|---|
| F/I, 18 states (time-interval sets) | 0.7103 | 0.7103 | 0.678 |
| F/I, 18 states (time-point sets) | 0.71013 | 0.71013 | |
| A/I, 18 states | 1.058 | 1.065 | 1.014 |
| final L1 diameter (initial 15) | 10.652 | 10.654 | 10.172 |
| final infinity-norm width | 2.621 | 2.621 | 2.470 |
| verification runtime | 174.8 s (`reach` calls), 188.3 s with the 13.1 s warm-up | 14.1 s first call (with compilation), 3.5 s second | 8.5 s |

Of the 174.8 s, 172.8 s are the 9 `reach` calls of the saturated model (zonotope order 50 on 20 states, 1000 generators
after reduction), 0.6 s the 19 blended steps and 1.4 s the four linear segments (3600 steps). Models per step: `lin` on
[0, 1799], `sat` on [1800, 1871], `blend` on [1872, 1890], `lin` on [1891, 3599]; 32 `reach` calls, 18 rejected steps
(the tail of two saturated calls at the end of the saturated window, recomputed as `blend`), every blended step accepted at
its first `kappa_lo` (0.70 rising to 0.94). The bound on `||w||` is above 25 on t = 1800 ... 1890 (maximum 62.39 at 1800);
the lower bound is above 25 on 1800 ... 1871. Both nonlinear runs stayed within the reduction limit (at most 4591
generators in a blended step); the logs contain no warnings.

L1 diameter at the update times, before the update (`diam.csv`): 52.5177 at 900, 10.6883 at 1800, 10.6568 at 2700; these
are the values of the linear NMT phase and of the linear tail of Docking, exact up to the zonotope-order reduction;
JuliaReach's time-point F/I agrees with CORA's to six digits. The Verse (DryVR) value 0.678 lies below the two sound values: its final `e` widths 2.470, 1.875,
0.469 are smaller than the exact propagation of the reset box over 900 s (2.618, 2.211, 0.486), so the Verse reach set
under-approximates the `e` block in the final phase by 5 to 15 percent.

Simulation check (`sim.log`): with the Verse reset values, the ode45 trajectories match the Verse `sim_k.csv` (k = 1 ... 5)
to 1.6e-7 km in position, 3.0e-9 km/s in velocity, 1.6e-9 km in the reference and 6e-10 km in the error, over all rows.
Peak unclamped `||w||` 59.70 to 59.73 at t = 1800, clamp active on t = 1800 ... 1883 (84 steps) in every run, as in the Verse
`sim_resets.json`. The warning "CORA is not on the MATLAB path" in `sim.log` is expected: the simulation does not use CORA
and `run_cora.sh` runs it without CORA on the path.

The LQR gain from `icare` plus one Newton refinement agrees with the Verse value (`scipy.linalg.solve_continuous_are`) to
12 digits (`result.json: g_12digits`); CARE residual 2.7e-8 in the Frobenius norm (entries of S of order 1e6).

## CORA requirements

From `installCORA.m` and `unitTests/unitTests/test_requiredToolboxes.m` of v2026.1.0, CORA requires

* Symbolic Math Toolbox: needed here, `nonlinearSys/reach` computes the Jacobian and Hessian of the Docking dynamics
  symbolically (`contDynamics/derivatives.m`);
* Optimization Toolbox;
* Statistics and Machine Learning Toolbox;
* YALMIP and an SDP solver (SeDuMi), installed by `installCORA` through `tbxmanager`; `test_requiredToolboxes` asserts them,
  the code path used here does not call them, and the recorded run did not install them.

Optional for the neural-network part only: Deep Learning Toolbox, its ONNX converter, Parallel Computing Toolbox. The
Control System Toolbox is not required: the model uses `icare` when present (as in the recorded run) and falls back to base
MATLAB (`schur`, `ordschur`, `sylvester`). The scripts use base MATLAB otherwise (`ode45`, `expm`,
`jsonencode`, `jsondecode`, `readmatrix`, `fprintf`). CORA writes the generated derivative files into its own tree
(`models/auxiliary/`), so the CORA clone must be writable. CORA asks for `git lfs pull` after cloning; the file it checks
(`models/Cora/gitlfs.mat`) is only needed by the unit tests.

## CORA API used

`linearSys(name,A,B,c)` with `B = zeros(20,1)` (one dummy input, `params.U` a point); `nonlinearSys(name,fun,states,inputs)`
with the dynamics as function handles of two arguments that CORA differentiates symbolically; `reach(sys,params,options)`
with `params.R0`, `tStart`, `tFinal` and the options listed above; `reachSet.timePoint.set/time`,
`reachSet.timeInterval.set/time`; `zonotope`, `interval`, `mtimes`, `plus`, `center`, `generators`; `CORAVERSION`, `CORAROOT`.
Distinct model names `docking_sat` and `docking_blend` keep the derivative files apart.
