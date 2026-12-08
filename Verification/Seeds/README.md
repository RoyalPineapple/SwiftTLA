# Seeded bugs

A seed is a deliberate bug: one exact text replacement in one product file. The
seeds measure the checks, not the product. If a seed is applied and the tests
still pass, the checks have a hole, and it has a name.

- `seeds.json` lists the seeds. `find` must occur exactly once in `file`; a seed
  whose text no longer matches is an error, never a skip.
- `python3 scripts/seeds.py check` verifies that. `run ID` applies one seed,
  runs the pull-request test leg, restores the file, and reports whether the
  tests failed and which ones. `report DIR` turns result files into a table.
- `.github/workflows/seeds.yml` runs every seed nightly on `main`, on demand,
  and on pull requests that change the seeds.

`expect_layer` names the layer that must catch the seed. Today only `tests` is
run. `expect_test`, when set, narrows the run to one test; when empty, the whole
pull-request test leg runs and the result records the tests that failed.

Outcomes: `caught` (tests ran and failed), `caught-at-build` (the build refused
the seeded code with a compiler error, so a check inside the build caught it
before any test ran; the result records the errors), `caught-by-timeout` (the seeded
bug made the run hang; it is stopped after 90 minutes), `survived`, and `not-run`
(nothing ran and no compiler error was reported; this is red).

Use the seed table before deleting any check: a deletion must not turn a
caught seed into a survivor. Never commit an applied seed.
