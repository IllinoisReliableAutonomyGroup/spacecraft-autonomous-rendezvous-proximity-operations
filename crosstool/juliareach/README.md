# JuliaReach side of the cross-tool comparison (Section 5.4)

The simplified docking benchmark of `../README.md` in JuliaReach, with ReachabilityAnalysis.jl 0.33.2 on Julia 1.13.

## Files

* `model.jl`: constants A, B, Q, R, the LQR gain g = R^{-1} B' S (S from `MatrixEquations.arec`), the closed-loop matrices
  M_nmt and M_dock over z = [x; r; e] in R^18, the control matrices C with w = C z, the initial zonotope, the reset
  (e := fresh box), and the time-triggered schedule (resets in force at t = 900, 1800, 2700; Docking from 1800, as Verse
  executes it). Running it prints g to 12 digits.
* `simulate.jl`: nonlinear closed loop with the 2-norm clamp, `RadauIIA5` with reltol 1e-9, abstol 1e-12 (the Verse agent
  uses scipy's Radau with the same tolerances), from the five initial errors of `../README.md`. With `--verse DIR` it reads
  `DIR/sim_k.csv`, detects the resets (jumps in the error columns) and the Docking switch (reference frozen), applies the
  same error values at the same times, and reports the maximum absolute difference per coordinate; without it the error
  is reset to 0. Writes `sim_k.csv` (k = 1..5) and `sim_summary.json` (clamp windows, maximum unclamped ||u||, differences).
* `verify.jl`: the reachability computation (see "Method"). Writes `reach_hull.csv`, `reach_points.csv`, `diam.csv`,
  `result.json`.
* `Project.toml`, `Manifest.toml`: the project environment (ReachabilityAnalysis 0.33.2, LazySets 7.2.2,
  MatrixEquations 3.0.1, OrdinaryDiffEq 7.8.1, OrdinaryDiffEqFIRK, JSON, IntervalArithmetic).

## How to run

```sh
# Julia 1.13 (https://julialang.org/install/ installs juliaup; `juliaup add 1.13`)
cd crosstool/juliareach
julia --project=. -e 'using Pkg; Pkg.instantiate()'      # one-time, from Project.toml and Manifest.toml (a few minutes)

julia --project=. model.jl                               # prints g
julia --project=. simulate.jl --verse ../verse/out --out out    # sim_k.csv with the Verse reset values; omit --verse to reset to 0
julia --project=. verify.jl   --verse ../verse/out --out out    # reach_hull.csv, reach_points.csv, diam.csv, result.json
```

`../verse/out` is the output of `../verse/crosstool_verse.py`. Both scripts accept `--out DIR` (default: the script's
directory). `verify.jl --verse DIR` only adds the containment check of `DIR/sim_k.csv` in the computed hulls;
`--transitions FILE` takes `{"switch_time": 1800, "reset_times": [900, 1800, 2700]}` to change the schedule. Everything runs
single-threaded. `result.json` records both the first call of `verify(...)`, which includes compilation, and a second call.

## Method

The transitions are time-triggered, so the computation is sequential over the segments [0, 900], [900, 1800] (NMT) and
[1800, 2700], [2700, 3600] (Docking): a flowpipe on each segment, the exact time-point set at the segment end, and the
reset e := fresh box as the linear projection zeroing the e block plus the Minkowski sum with the box (on a zonotope: zero
the e rows of the generators and append the six box generators). The clocks are not part of the state.

The control is u = sat_25(w), w = g (target - (x + e)). Each 1 s step is certified in one of three regimes from sound
bounds on ||w||_2 over the step's time-interval reach set (zonotope (c, G): ||C c|| + sum_j ||C g_j|| above and
||C c|| - sum_j ||C g_j|| below):

* linear (upper bound <= 25): the linear closed loop z' = M z, `GLGM06(δ = 1, Forward(setops = :zono), max_order = 20)`;
* saturated (lower bound > 25): u = 25 w/||w|| on the 12-dimensional (x, e) subsystem (r is a point, constant in
  Docking), `TMJets21a(orderQ = 2, orderT = 8, abstol = 1e-12)` from the time-point zonotope, one Taylor variable per
  generator (the state is padded with constant variables when the zonotope has more generators than dimensions); the
  per-step hulls are the Taylor models evaluated on [t, t+1]; the Taylor-model flowpipe is kept only up to the first
  step whose lower bound is not above 25;
* straddle (otherwise): z' = M_dock z + Bw d with ||d||_2 <= rho = (upper bound of ||w|| over the step) - 25, which
  covers d = sat(w) - w; one 1 s step at a time with the Forward discretization (time-interval set
  CH(Z, Phi Z (+) V (+) E+), time-point set Phi Z (+) V), rho iterated to consistency with the step's reach set.

NMT is linear throughout; Docking starts saturated, passes through a short straddle window and is linear from then on. The
exact windows, the per-step bounds and the regime of every step are in `diam.csv`. `result.json` also lists the alternative
settings the script evaluates for reference (GLGM06 with δ = 0.1, BOX with δ = 1, a cheaper TMJets, and the unsound run
that ignores the clamp), each with its runtime.

The default approximation model of GLGM06 (`FirstOrderZonotope`) bloats the first set by
(e^{||M||δ} - 1 - ||M||δ) ||X0||_inf, about 60 km here (||X0||_inf = 85), which makes the result useless at δ = 1; the
`Forward` model of Frehse et al. 2011 is used instead.

## Output formats

* `sim_k.csv`: `t,x,y,z,vx,vy,vz,rx,ry,rz,rvx,rvy,rvz,ex,ey,ez,evx,evy,evz`, t = 0..3600; the row at a reset time holds
  the post-reset state (as Verse's CSV does).
* `reach_hull.csv`: row t = 0..3599 is the step [t, t+1] (`t,t_end`, then `<name>_lo,<name>_hi` for the 18 states), the
  same windows as Verse's `time_step_diameter_rect`.
* `reach_points.csv`: time-point sets at t = 0..3600 (post-reset at 900, 1800, 2700).
* `diam.csv`: `t,t_end,diam_L1_state18,width_inf_state18,u_bound,u_lower_bound,disturbance_radius,regime` per step.
* `result.json`: machine and versions, runtimes (first call with compilation and second call, `verify(...)` only), F/I and
  A/I on the 18 states (`F_I_state18`, `A_I_state18`, and the same numbers under `F_I`, `A_I`), the ||w|| bounds, the
  regime windows, g, every setting tried, the containment check of the simulations, and any deviation from `../README.md`.
