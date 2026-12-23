# Changes

## main after v1.0.2-ae (unreleased)

* **Cross-tool comparison (Section 5.4).** `crosstool/` holds the specification of the simplified docking benchmark
  (`crosstool/README.md`), the Verse driver that produces the reference traces and the per-step metric
  (`crosstool/verse/crosstool_verse.py`, the model of the row `tools-baseline`), and the JuliaReach model and scripts with their
  Julia project environment (`crosstool/juliareach/`, ReachabilityAnalysis.jl), and the CORA model (`crosstool/cora/`:
  MATLAB scripts for CORA v2026.1.0, a run script, and under `results-2026-12-22/` the result.json, diam.csv, reach_hull.csv and
  logs of the run on the same machine as the Verse and JuliaReach reference runs; MATLAB R2026a). All three tools report the
  18-state metric: Verse F/I 0.678, JuliaReach 0.710, CORA 0.710.

## v1.0.2-ae (2026-12-03): response to the TACAS 2027 artifact evaluation

GitHub tag; the Zenodo record stays at v1.0.1-ae, the evaluated version, until the camera-ready deposit.

* **rdv rows.** `scripts/pair_separation.py` takes the position columns as `--pos` with any count; `run_row.sh` passes `--pos 1 2`
  for the planar rendezvous agents (column 3 is the heading) and `--leaves`, which reports the separation bounds and the modes at
  every leaf. The rdv-2 row now prints the two numbers the paper states, an upper bound of 3.05 m at the leaves (ε_R = 3.1 m) and
  a lower bound of 1.05 m over the run (d_min = 1 m); v1.0.1 printed 3.029 m because the heading entered the distance.
* **rdv-3.** `prepare.sh` enables the timer the script's print needs and sets the initial width to 0.04, so the row prints the
  paper's 286.40 / 1248.03 instead of raising `NameError: name 'start' is not defined` after verification.
* **Failures are visible.** `run_row.sh` exits non-zero when the scenario script raises or produces no tree (v1.0.1 masked this
  with `|| true`), records the constants in effect in `out/<row>/config.txt`, and writes the property check as JSON.
* **Constants per row.** The four Verse files that carry the scenario constants (docking and reach-avoid sensor and controller)
  are regenerated from the pristine copies in `config/` at the start of every row, each edit is checked, and the copies are put
  back on exit. v1.0.1 edited the files in place and restored them with `git checkout`, which does nothing in the archive, so
  under `make all` the apo-avoid-T10 row ran with the 0.25 km noise left by apo-avoid-eps025.
* **Section 5.3 probe.** `scripts/sim_docking_terminal.py` seeds numpy and Verse's `simulate_multi` (`--seed`, default 0),
  counts the runs that enter Docking with the estimate outside B (`--box`), and writes `sim_summary.json`; `run_row.sh` runs it
  after each docking sensitivity row (`SIM` runs, seed `SEED`; `SIM_ONLY=1` runs it alone), so the count is tied to the row's
  constants and reproduces. With seed 0 and 20 runs: 5 witnesses at 1.25 km and 20 min, 0 at 0.75 km, 3 at 1.0 km, 0 at 20 min;
  with seed 100 and 100 runs: 3 at 0.75 km and 0 at 20 min. The v1.0.1 probe was unseeded and imported whatever constants the
  previous row had left in place, which can produce the 4 of 20 a reviewer saw.
* **Full reproduction, 2026-12-01.** `make all` and `make sensitivity` on an Apple M2: every row within tolerance; the runtimes in
  `expected_results.json` and the small outputs under `results/2026-12-01/` are from this run.
* **Results table.** `scripts/collect_results.py` tabulates every row under `out/` against `expected_results.json` (verdict and
  constants exactly, A/I and F/I and certified separations within stated tolerances) and exits non-zero on a mismatch;
  `make smoke`, `make all`, and `make sensitivity` end with it, and the CI smoke workflow checks the two smoke rows with it.
* **Docker.** The image contains the Makefile and `config/`, and `make` uses the system python when `./venv` is absent, so
  `docker run --rm -v "$PWD/out:/workspace/out" sensor-programs make all` reproduces the table inside the container. The base
  image is Debian trixie (`python:3.11.18-slim-trixie`): the arm64 wheel of the pinned z3-solver needs glibc 2.38, and on the
  bookworm image (glibc 2.36) pip fell back to a source build that fails, so the v1.0.1 image did not build on arm64 hosts.
  `.dockerignore` keeps `venv/` and `out/` out of the build context.
* **Provenance.** `PROVENANCE.md` and `provenance/`: the Verse branch log, the diff of the library against its upstream branch
  point, and SHA-256 manifests of both vendored trees.
* **apo-track-2.** `expected_results.md` and the README carry the reproduced A/I 0.68 and F/I 0.55, which this artifact and both
  AE reviewers obtained; the submission's 0.75 and 0.79 did not reproduce, and the camera-ready uses the reproduced values.

## v1.0.1-ae (2026-10-18)

Zenodo DOI in the README and CITATION.cff. Evaluated by the TACAS 2027 artifact evaluation committee.

## v1.0-ae (2026-10-11)

First archived version: submodules pinned, Docker image, `run_row.sh`, `expected_results.md`, saved trees under `results/`.
