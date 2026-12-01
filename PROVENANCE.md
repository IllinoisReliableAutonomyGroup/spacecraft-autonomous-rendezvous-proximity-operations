# Provenance of the vendored code

The two libraries this artifact runs on are git submodules of this repository; the Zenodo archive vendors their working trees
without `.git` directories, so the files under `provenance/` let either copy be checked against the public tags.

| component | repository | pinned commit | checked how |
|---|---|---|---|
| Verse (reachability library with observation-guarded transitions and the sensor parser) | [AutoVerse-ai/Verse-library](https://github.com/AutoVerse-ai/Verse-library), branch `satellite_models`, tag `tacas27-sensor-programs` | `6a6c87a7d227d0ea3ab997ab624ce305f2c5e9d8` | `git -C verse rev-parse HEAD` in a clone; `shasum -a 256 -c provenance/verse-sha256.txt` (run inside `verse/`) in the archive |
| auto_LiRPA (CROWN bound propagation), Alex Yuan's fork with the Verse bridge | [IllinoisReliableAutonomyGroup/auto_LiRPA](https://github.com/IllinoisReliableAutonomyGroup/auto_LiRPA) | `711153a6e9253bd996f80d467c081314469f4e34` (2025-08-28) | `git -C auto_LiRPA rev-parse HEAD`; `shasum -a 256 -c provenance/auto_LiRPA-sha256.txt` inside `auto_LiRPA/` |

The archive leaves out Verse's documentation, tutorial, and unrelated demos to save space, so a check of the manifest inside
the archive reports those files as missing and must report no file as changed.

## What the Verse branch changes

The branch `satellite_models` leaves upstream `main` at commit `4c958266` (the merge base with `main` as of 2026-12-01) and adds
81 commits, listed in `provenance/verse-branch-log.txt`. The spacecraft scenarios, their sensor programs, controllers, and run
scripts are additions under `verse/demo/aprod/`. The changes to the library itself are in `provenance/verse-library-changes.patch`
(`git diff 4c958266 6a6c87a -- verse/`, 13 files, 583 insertions, 35 deletions; summary in `verse-library-changes.stat`):

* `verse/scenario/scenario.py`, `verse/analysis/verifier.py`, `verse/analysis/simulator.py`: the sensor function is evaluated on
  the joint state before guards are checked, in simulation and in verification (observation-guarded transitions), and
  `verify_partitioned` runs the discrete post on a partition of the reachable box.
* `verse/analysis/dryvr.py`, `verse/analysis/dryvr_disc.py`: continuous post hooks used by the partitioned verifier.
* `verse/automaton/guard.py`, `verse/parser/parser.py`: guards may read the sensor's outputs.
* `verse/utils/star_diams.py`: the A/I and F/I diameters the scripts print.
* `verse/analysis/analysis_tree.py`, `verse/stars/starset.py`, `verse/utils/fixed_points.py`, `verse/plotter/plotter3D_new.py`,
  `verse/scenario/__init__.py`: supporting changes.

The sensor parser (`parsed_wrap`, CROWN relaxations, angular primitives, Z3 for piecewise programs) lives with the scenarios
under `verse/demo/aprod/`, not in the library.

GitHub shows the same comparison at
<https://github.com/AutoVerse-ai/Verse-library/compare/4c958266...6a6c87a7>.
