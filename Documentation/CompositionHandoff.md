# Composition and parallel search handoff

21 December 2026 · [code snapshot 0747bbdb](https://github.com/RoyalPineapple/SwiftTLA/commit/0747bbdb03a108ce05bcc425198a7d551d85628c) · `origin/codex/store-fixes`

**Next driver** — Start from the code snapshot above. Resolve any failures listed below on an isolated integration branch with the compiler owner. Run the release pilot before scaling up. Qualify the combined revision before updating any PR. Alex requested a handoff and a push. No new PR or merge was requested for this snapshot.

## Which revision to drive

- The linked and process copy PRs through #553, including #547, are merged. [#554](https://github.com/RoyalPineapple/SwiftTLA/pull/554) was a blocked draft on `codex/one-gate-native` at `36383956` at 21:09 UTC. This snapshot contains that head plus 427 commits including compiler integrations. The draft still showed eight successful checks, three failures and one skipped check. Recheck GitHub before acting.
- The [ordinary job](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50792753924/job/156746992152) reported missing test classification. See `bd213bae` and `23b3be5c` here for the configuration and managed checker inventory changes. The [regeneration job](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50792753924/job/156746992186) found stale generated machines. The third failure was the aggregate Swift test check. The local generator now reproduces the machines. Use hosted CI for admission. Hosted checks on a combined revision remain outstanding.
- The compiler owner has separate work in `gate-native` and `gate-glue`. Compare current heads and patch equivalence before integrating. Some changes have already been cherry-picked. Preserve their regeneration work. Run the generator again after integrating emitter or engine changes. Never edit generated machines by hand.
- The [coordination handoff](https://github.com/RoyalPineapple/SwiftTLA/tree/a14d8f7afea942700f84b297c4ad43e18ea00c9b/Documentation/LinkedHandoff) on `codex/linked-handoff` contains the design, independent checks and previous benchmark data. Its parent is this same code snapshot. The workspace siblings `SwiftTLA-Inventory-integration.md`, `SwiftTLA-linked-abstraction-design-0.3.md` (§3.3 and §8) and `SwiftTLA-one-gate-handoff.md` contain the longer history. The old `linked-calls` and `linked-boundary` worktrees contain superseded experiments. Leave those intact. Do not revive the special-case process reader.

## Decisions to preserve

1. **One executable machine.** Use the checked process plan for Swift generation and TLA+ export. Keep explicit inputs separate from internal turns. Preserve atomic owned steps. Linked callers use typed messages, never private state reads. Compiler proofs remain shelved. Test against independent graphs, claims, replay and mutations. Remove migration-only copies of old implementations.
2. **One position per real service.** Resolve bindings and producers top down. A shared service owns one inbox and one current state. Preserve the actual route, caller, family, site and lifetime through service and return. A false result completes the call. A refusal, trap and blocked request have different effects. Test two identical requests, stale IDs, alias forwarding, mixed outputs and returns, and reversed delivery versus resume order.
3. **Reduce leaves first.** For compatible cache misses discover one open graph for the union of needed operations. Restrict its edges and refusals per distinct scope, preserve internal steps and effects, recompute reachability, then minimize and validate each scope independently. Identical scopes share analysis. Distinct owners keep independent positions. Two reserve-only owners and one remove-only owner should need one discovery, two partitions and three positions. A single shared owner serving both operations needs the union. See [linked reduction](LinkedReduction.md) and `TripleScopeTests`.
4. **Preserve concrete evidence.** Eligible safety and reachability checks reduce automatically. Keep full temporal Store checks concrete with the reason reported. Validate stored rows and labels, bind current witnesses and replay on original machines. Never publish partial work. An export fixture supplied with block rows alone does not establish automatic end-to-end export selection.
5. **Parallelize expansion and preserve order.** See [managed engine composition](ManagedEngineComposition.md). `008cdc73` integrates owned claim review. The bounded two-worker `LevelCompletion` model exercises scheduling races. The live expansion mechanism is separate. `4f731eb9` expands bounded windows of root sources concurrently. The caller participates. Admission, deduplication and trace decisions consume ordered results. Keep the one-worker path and repeatable shortest safety trace. `fd6ed197` covers a shorter sibling stop outranking a failing outgoing edge. `81a4d102` and `fe8b6d1e` handle speculative traps and failed witness replay with serial concrete recovery in the isolated child. In-process calls lack process isolation. Other specialized searches may remain serial.
6. **Respect the caller’s budget.** `7615d4d4` removed the 64-state and work-count cutoffs in discovery, capture and restoration. `6593cc56` releases invalid capture buffers and charges interrupted discoveries. `fca8c715` forwards cancellation to dispatch workers. `121b6f80` indexes dense validation and `afa8d91a` runs the generated partition algorithm in place. The default state limit is one million. A state limit and bounded concurrency do not bound total bytes across simultaneous graphs.

## Evidence and latest failure history

The earlier public Store run on `f67182a2` matched 31 states and 44 labeled non-stuttering edges. Independent enumeration found 38 complete schedules, ten with the losing caller finishing first. Three exported variants matched pinned TLC and six mutations were detected. The private bookkeeping example projected 57 concrete states to 31 with 44 edges. Keep the altered-reply counterexample and replay. These are historical, focused results. The broader run at that revision also had failures.

The release pilots have **no usable root timing yet**. Pilot 3 exposed an extra position argument in the configured journal writer. Pilots 2 and 4 were retired after compile blockers surfaced. `eee9ae7e` shares configured starts, `284eb58a` preserves process settings, and integration 55 exposed an unavailable own-machine type in configuration expansion. `0747bbdb` keeps one system configuration and restores a constructed send-only door without reinitializing the service. Start diagnostics with `ConfiguredWriterTests`, `ConfiguredLocalProcessTests` and `LinkedStorageExpansionTests`. Keep both injected and constructed roles and verify continuation after delivery in both FIFO orders.

### Local qualification of 0747bbdb

Logs here are local to the original Mac under `/tmp/swifttla-root`. Preserve the logs or copy useful diagnostics into the next run record before cleanup.

- Passed static validation, strict Sources lint with the existing baseline and construct ledger checks (121 rows, 68/68 references). See `static2.log` and `lint2.log`. The separate semantic probe script passed nine tests.
- Passed `scripts/generate-engine-machines.sh --check` in `store-engine`. See `fixed-point3.log` for the fixed point.
- The focused full-checkout run in `store-diagnostic` was still compiling at handoff. Inspect `integration56.log` and the matching `integration56.log.sha` before starting another run. A partial build log is not a pass.

Use the full checkout for the focused run. Follow [AGENTS.md](../AGENTS.md) and [the test guide](../Tests/TESTING.md). Use the guarded wrappers and pinned tools. On this host the existing finite graph tools are in the sibling checkout below. Do not switch a checkout during a build.

```sh
git rev-parse HEAD
scripts/local-validation.sh static &&
  swiftlint lint --quiet --strict --config .swiftlint.yml --baseline .swiftlint-baseline.json Sources &&
  python3 scripts/check-construct-ledger.py --check-status &&
  python3 scripts/test-check-semantic-probes.py
scripts/generate-engine-machines.sh --check
filter='RootSearchTests|LinkedBudgetTests|WorkerCancellationTests|LinkedPreparationTests|ReductionStorageTests|StandaloneReductionTests|LinkedOwnershipEvidenceTests|ReducedInventoryTests|TripleScopeTests|UnionAnalysisTests|ManagedCheckerTests|LevelCompletionTests|LinkedPartitionTests|SystemSchedulingModelTests|ComposedGraphComparisonTests|DirectedScheduleTests|DirectedReplayTests|LinkedOperationScopeTests|InventoryComparisonTests|LinkedBoundaryTests|LinkedReductionTests|CheckedOutputTLCTests|RootTrapRecoveryTests|RootShortestStopTests|WireCapacityTests|CheckingMachinesTogetherTests|GraphEngineTLCTests.linkedPartition|LinkedRelationTests|ComposedCounterexampleTests|StoreNativeGraphTests|SystemFollowsSchedulingModelTests|LinkedScopedGraphTests|GraphEngineTLCTests.witnessSelection|ChildProcessCheckTests|ConfiguredWriterTests|ConfiguredLocalProcessTests|LinkedStorageExpansionTests'
env FINITE_GRAPH_TOOL_ROOT="$PWD/../copy-gate-integration/.build/finite-graph-tools" \
  SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0 \
  scripts/local-validation.sh swiftpm-test "$filter" 4
```

Check the actual suites selected, including pinned TLC and any skips. Cover 63/64/65/81 states, 1,200 edges in two states, cancellation during a held job, cold retry, warm restore, trap recovery and reversed worker order. Check that the selected scope cannot omit a real sent operation that changes only the reply within the same state domain.

## Release measurements still owed

The earlier [preparation dataset](https://github.com/RoyalPineapple/SwiftTLA/blob/a14d8f7afea942700f84b297c4ad43e18ea00c9b/Documentation/LinkedHandoff/SwiftTLA-linked-preparation-8134e54d.jsonl) contains 280 observations on the old scheduler with serial root exploration. It cannot answer how much parallel root expansion helps. The original host was an Apple M2 Max with 12 cores and 96 GiB, macOS 27.3 and Swift 6.4.2. Use one guarded release job at a time on a quiet host. The clean `store-scope` worktree has a warm release cache and excludes `Tests/SwiftTLATests`. Use it for targeted measurements only, after verifying it is idle and switching to the chosen revision.

```sh
export SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0
out="$(mktemp -d -t swifttla-root)"
git rev-parse HEAD > "$out/revision"
scenarios=fulfillment_shared,protocol_queue
SWIFTTLA_ROOT_BENCH=1 SWIFTTLA_ROOT_BENCH_SCENARIOS="$scenarios" \
  SWIFTTLA_ROOT_BENCH_WORKERS=1,8 SWIFTTLA_ROOT_BENCH_SKUS=4 \
  SWIFTTLA_ROOT_BENCH_SEED_SKUS=1 SWIFTTLA_ROOT_BENCH_DEPTH=6 \
  scripts/local-validation.sh swiftpm-test RootSearchBenchmarkTests 4 --release >"$out/pilot.log" 2>&1 &&
  python3 scripts/summarize-root-search.py --scenarios "$scenarios" --workers 1,8 "$out/pilot.log"
```

After the pilot passes, run the default cases including both Inventory controls. Keep the logs and summaries with the revision in durable workspace storage.

```sh
SWIFTTLA_ROOT_BENCH=1 SWIFTTLA_ROOT_BENCH_REPETITIONS=3 \
  scripts/local-validation.sh swiftpm-test RootSearchBenchmarkTests 4 --release >"$out/root.log" 2>&1 &&
  python3 scripts/summarize-root-search.py --repetitions 3 "$out/root.log" >"$out/summary.txt"
for run in 1 2 3; do
  SWIFTTLA_LINKED_CHILD_BENCH=1 \
    scripts/local-validation.sh swiftpm-test LinkedChildBenchmarkTests 4 --release >"$out/child-$run.log" 2>&1 || break
done
```

Default fulfillment uses eight SKUs with four seeded. The journal starts at depth nine. Scale toward depth 13 and 10–12 SKUs as host pressure permits. Record open service states versus states actually reached by callers, installed classes, root keys, labeled edges, work, replay and the planted failure. Report raw samples, medians, regressions and cumulative process peak RSS. The root harness holds preparation serial and compares 1/2/4/8 root workers against a concrete run with no plan. Validation and replay are timed separately. The child benchmark includes startup through report decoding and exercises the real cache and publication path. Keep these timing series separate. No performance claim is warranted until the graph, claims, replay and samples agree.
