# Seeded bugs

A seed is a deliberate bug: one exact text replacement in one product file. The
seeds measure the checks, not the product. If a seed is applied and the tests
still pass, the checks have a hole, and it has a name.

- `seeds.json` lists the seeds. `find` must occur exactly once in `file`; a seed
  whose text no longer matches is an error, never a skip.
- `python3 scripts/seeds.py check` verifies that. `run ID` applies one seed,
  runs the pull-request test leg, restores the file, and reports whether the
  tests failed and which ones. `report DIR` turns result files into a table.
- `.github/workflows/seeds.yml` runs every seed when it is started by hand.
- `python3 scripts/seeds.py selftest` checks the script's own schema and outcome
  rules. It runs no build.

`expect_layer` names the layer that must catch the seed. `run` runs two layers:

- `tests`: a bug in a product file under `Sources/`, run against the main
  package. `expect_test`, when set, narrows the run to one test; when empty, the
  whole pull-request test leg runs and the result records the tests that failed.
- `example-tests`: a bug in an example package that builds on macOS only. Such a
  seed has two more fields. `package` is the package directory, and `file` is
  under its `Sources/`. `expect_test` is the `xcodebuild -only-testing`
  identifier to run, for example `ApplePlatformExamplesTests/GeneratedAppleModelTests`.
  `expect_only`, when set, is the one test that must fail; if a different test
  fails, or more than one, the outcome is `caught-by-wrong-tests`. Use it for a
  bug that a check of two machines together must find and the tests of each
  machine alone must miss.

On macOS an `example-tests` seed runs through
`scripts/local-validation.sh xcode-test` from the package directory, which is the
only way a local test may run on the owner's Mac. Run it from the repository
root, on a clean checkout:

    python3 scripts/seeds.py run bluetooth-central-reset-keeps-connections

On any other system the seed is not applied; the result is `not-run` with a
`reason`. The hosted workflow runs on Linux, so its table shows such a seed as
not run. It is not counted as caught and it is not counted as a hole.

Outcomes: `caught` (tests ran and failed), `caught-at-build` (the build refused
the seeded code with a compiler error, so a check inside the build caught it
before any test ran; the result records the errors), `caught-by-timeout` (the seeded
bug made the run hang; it is stopped after 90 minutes), `survived`,
`caught-by-wrong-tests` (the tests failed, but not exactly the test in
`expect_only`; this is red), and `not-run` (nothing ran and no compiler error was
reported; this is red, except with a `reason` for a seed that cannot run on this
platform).

Use the seed table before deleting any check: a deletion must not turn a
caught seed into a survivor. A seed that mutates code being deleted goes in the
same change, and the pull request names it. Never commit an applied seed.
