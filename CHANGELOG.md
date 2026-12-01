# Changes

## v1.0.2-ae (in preparation, December 2026): response to the TACAS 2027 artifact evaluation

* **rdv rows.** `scripts/pair_separation.py` takes the position columns as `--pos` with any count; `run_row.sh` passes `--pos 1 2`
  for the planar rendezvous agents (column 3 is the heading) and `--leaves`, which reports the separation bounds and the modes at
  every leaf. The rdv-2 row now prints the two numbers the paper states, an upper bound of 3.05 m at the leaves (ε_R = 3.1 m) and
  a lower bound of 1.05 m over the run (d_min = 1 m); v1.0.1 printed 3.029 m because the heading entered the distance.
* **rdv-3.** `prepare.sh` enables the timer the script's print needs and sets the initial width to 0.04, so the row prints the
  paper's 286.40 / 1248.03 instead of raising `NameError: name 'start' is not defined` after verification.
* **Failures are visible.** `run_row.sh` exits non-zero when the scenario script raises or produces no tree (v1.0.1 masked this
  with `|| true`), records the constants in effect in `out/<row>/config.txt`, and writes the property check as JSON.
* **Results table.** `scripts/collect_results.py` tabulates every row under `out/` against `expected_results.json` (verdict and
  constants exactly, A/I and F/I and certified separations within stated tolerances) and exits non-zero on a mismatch;
  `make smoke`, `make all`, and `make sensitivity` end with it, and the CI smoke workflow checks the two smoke rows with it.
* **Docker.** The image contains the Makefile and `make` uses the system python when `./venv` is absent, so
  `docker run --rm -v "$PWD/out:/workspace/out" sensor-programs make all` reproduces the table inside the container.
* **Provenance.** `PROVENANCE.md` and `provenance/`: the Verse branch log, the diff of the library against its upstream branch
  point, and SHA-256 manifests of both vendored trees.
* **apo-track-2.** `expected_results.md` and the README carry the reproduced A/I 0.68 and F/I 0.55, which this artifact and both
  AE reviewers obtained; the submission's 0.75 and 0.79 did not reproduce, and the camera-ready uses the reproduced values.

## v1.0.1-ae (2026-10-18)

Zenodo DOI in the README and CITATION.cff. Evaluated by the TACAS 2027 artifact evaluation committee.

## v1.0-ae (2026-10-11)

First archived version: submodules pinned, Docker image, `run_row.sh`, `expected_results.md`, saved trees under `results/`.
