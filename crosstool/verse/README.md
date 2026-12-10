# Verse side of the cross-tool comparison (Section 5.4)

`crosstool_verse.py` runs the simplified docking benchmark of `../README.md` with the agent, sensor and controller of
`verse/demo/aprod/orbital_docking_demo_ver_simple_same_real.py` (the same model as the row `tools-baseline` of
`run_row.sh`) and writes the reference traces and the per-step metric that the other tools are compared against.

## How to run

From the artifact root, after `bash env/native.sh <python3.10 or 3.11>` has created `./venv` (or with the system python
inside the Docker image):

```sh
PYTHONWARNINGS=ignore ./venv/bin/python crosstool/verse/crosstool_verse.py --out crosstool/verse/out
```

The driver changes into the Verse checkout (the demo names its controller by a repo-relative path), puts `demo/aprod` and
the Verse root on `sys.path` as `run_row.sh` does, and replaces `plotly.graph_objects.Figure.show` by a no-op. Nothing in
the artifact or the Verse checkout is modified. `--verse-root` points at another Verse checkout; `--skip-sim` and
`--skip-verify` run one half only. The run takes under a minute.

## Outputs (`out/`, not committed)

* `sim_k.csv`, k = 1..5: `scenario.simulate(3600, 1)` from the five initial error points of `../README.md`,
  `np.random.seed(0)` before each run; columns `t,x,y,z,vx,vy,vz,rx,ry,rz,rvx,rvy,rvz,ex,ey,ez,evx,evy,evz`, t = 0..3600. At
  t = 900, 1800, 2700 the row is the post-reset state (new error, timer 0); the pre-reset error is in `sim_resets.json`.
* `sim_resets.json`: per run, the time, modes, pre- and post-reset error of each ground update, the maximum unclamped
  ||u||_2 along the run and the steps on which it exceeds 25.
* `reach_hull.csv`: per step t = 0..3599, the hull over all tree nodes alive on the segment [t, t+1] of the 18 state
  coordinates and the two clocks (`<name>_lo`, `<name>_hi`), plus the ids of the nodes alive.
* `diam.csv`: per step, `diam_L1_verse` (what `time_step_diameter_rect` returns: the L1 width over all 20 trace
  coordinates, clocks included, maximum over nodes), `diam_L1_state18` (the 18 state coordinates only), `width_inf_state18`,
  `u_bound` and `u_lower_bound` (sound upper and lower bounds on the unclamped ||u||_2 over the reach set), the clock widths.
* `transitions.json`: every node of the reach tree with mode, parent, start time, first and last segment time, initial
  rectangle; the ground updates and the tube semantics. The JuliaReach `verify.jl` uses this schedule by default (resets in
  force at t = 900, 1800, 2700, Docking from 1800) and takes another one with `--transitions`.
* `result.json`: machine, versions, verify runtime (`scenario.verify` alone), F/I and A/I (demo definition and 18-state
  definition), gain g to 12 digits, A and B, the ||u|| bounds, and notes on every deviation from `../README.md`.
* `tree.json`: the verified AnalysisTree.
