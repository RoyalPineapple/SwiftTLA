# Test targets

All local test execution goes through `scripts/local-validation.sh`, which
locks the resources each command writes, isolates build artifacts, and stops unsafe
memory pressure. Hosted CI remains the admission authority; local runs are
diagnostic.

`SwiftTLATests` is the fast semantic-core target. Use it for parser, scope, operator, simultaneous-update,
structured-value, runtime, and generated-machine work:

```sh
./scripts/local-validation.sh swiftpm-test "FormalOperatorTests"
```

The filter matches suite and test identifiers the way `swift test --filter`
does. Pass a final `4` to use four compiler jobs on a large build, for example
`./scripts/local-validation.sh swiftpm-test "FormalOperatorTests" 4`. The default
is one compiler job. Both settings use the same cache lock and memory watchdog.
SwiftPM still builds every test target before running the selected
suites. The wrapper keeps SwiftPM's incremental build cache in the worktree’s Git
directory and records a source-content key. Product builds and tests share
that cache lock. Other worktrees and proof jobs can run concurrently within
the host capacity and memory guards. Per-run scratch files stay outside the
working tree.

For independent proof selections on the same retained packet, list each additional
range after `--also` in one `proof-step` command. Two workers take ranges in order
as they become free. Run a parent after its required child proofs pass.

Keep a small model used by one suite private in that suite’s file. Put shared
fixtures in a separate file. Keep a standalone source fixture when a parser,
compiler, or proof check reads that file as an input.

During the corpus migration, build the validation CLI once per batch:

```sh
cli="$(./scripts/local-validation.sh port-build)" || exit 1
"$cli" native list
```

This builds the debug `tlc-validate` product and its dependencies in the
same guarded cache. To trial four compiler jobs on a batch, pass
`port-build 4`. The default is one job. Both use the same lock and memory
watchdog. Before compiling, check each configuration against its pinned TLC
capture. Record its selected properties, expected outcome and deadlock setting.
For an exhaustive graph comparison, the state limit must cover all reachable
states in the original. Build output goes to stderr. Stdout gives the executable
path. Use that executable for each case with separate output directories.
Finish comparisons before another build replaces the executable, or retain a
copy for the batch. Run focused tests before publication. Remove this mode and its documentation when the migration ends.

`SwiftTLAParityTests` contains the slower upstream corpus, finite-graph,
and temporal/symmetry conformance checks:

```sh
./scripts/local-validation.sh swiftpm-test "UpstreamParityTests"
```

## What hosted CI runs

`ci.yml` runs on every pull request into `main`, every push to `main`, and
nightly on `main`. The `swift-tests` job passes only when all of these pass:

- `swift-test-suites (ordinary)`: both test targets in debug, except
  `UpstreamParityTests` and `ScenarioValidationTests`. The same leg then runs
  `TransitionEffectDeliveryTests/cameraRequestParity` against pinned TLC and
  exports the canonical PlusCal corpus.
- `swift-test-suites (upstream)`: `UpstreamParityTests` in release.
- `swift-test-suites (scenarios)`: `ScenarioValidationTests` in release. It runs
  every registered validation scenario through the native checker and has a
  longer time limit than the other legs. It runs on pushes to `main`, nightly
  and on manual runs, not on pull requests.
- `portable-spec`: two tests of `Tests/Fixtures/GeneratedMachineDocumentation` on Ubuntu.
- `apple-client`: the whole `GeneratedMachineDocumentation` package through
  `xcodebuild` on macOS.

Each test leg fails if its filter selects no tests. The suites build the valid
and invalid external-consumer targets that the tests exercise. Tests gated on
`FINITE_GRAPH_TOOL_ROOT` other than `cameraRequestParity` report as skipped in CI.

`ci.yml` also runs `apple-platform-examples` and the corpus export check as
separate jobs, and `build`, which compiles the products only so a compile error
shows early. The TLAPS proof jobs are diagnostics: they run nightly and on manual
runs, never on a pull request or a push.

No Swift test reads prose. `scripts/check-documentation.py` checks that the Swift
examples in `README.md` and `Documentation/GeneratedMachines.md` equal the
sources of `Tests/Fixtures/GeneratedMachineDocumentation`, and that the guide's
local links resolve. The `documentation` job runs it on every change, and
`swift-tests` requires it.

A pull request is prose-only when every file it touches is Markdown outside
`Ports/`, `Tests/` and `.github/`. For a prose-only pull request the `changes`
job reports it, the build and test jobs are skipped, and `swift-tests` passes
only if `documentation` passed and all three suites were skipped for that reason. `validation-pipeline.yml` runs a smoke set
of TLC comparisons on each pull request and the full matrix nightly and per
release (see `Documentation/ProductionReadiness.md`). The `swiftlint` job in `ci.yml`
rejects new SwiftLint violations in `Sources/`, and the required `swift-tests` check depends on it. The same check runs before each commit
once a clone turns the hook on: `git config core.hooksPath .githooks`.

Run focused local diagnosis through the approved wrapper.
