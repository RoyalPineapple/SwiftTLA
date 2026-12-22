# SwiftTLA compiler handoff · 21 December 2026

**Start from `origin/codex/compiler-handoff`.** The implementation ends at `e6e4f2fbb6ed0e7658d6bd5df9416a8a42e867e0`. The handoff document follows it. This is a working snapshot. Step 3 and integration with the latest checker are still open.

## First session

1. Read [AGENTS.md](../AGENTS.md), [Compiler.md](Compiler.md) and [the compiler invariants](../Sources/Compiler/README.md). Check the running jobs below before starting another build. Leave the existing worktrees intact.
2. Fetch the handoff branches. The compiler branch descends from the head of [draft #554](https://github.com/RoyalPineapple/SwiftTLA/pull/554) at handoff, `36383956`. The primary [composition branch](https://github.com/RoyalPineapple/SwiftTLA/tree/codex/store-fixes) is `origin/codex/store-fixes`, with code at `0747bbdb` and the [composition handoff](https://github.com/RoyalPineapple/SwiftTLA/blob/ea5946187b24f0fb85133691224388f654026029/Documentation/CompositionHandoff.md) at `ea594618`. It shares `0968582b` with this compiler snapshot. The [coordination handoff](https://github.com/RoyalPineapple/SwiftTLA/blob/a14d8f7afea942700f84b297c4ad43e18ea00c9b/Documentation/LinkedHandoff/README.md) at `a14d8f7a` on `codex/linked-handoff` includes design notes and benchmarks on the same composition code. Use the source branches for integration.
3. Check the last compiler and configured-writer logs. Resolve the first failing diagnostic on the corresponding branch. Use a fresh worktree for integration and keep its commit stable while testing. Record the SHA, filter, log and result together.

```sh
git fetch origin
git worktree add -b codex/compiler-resume ../compiler-resume origin/codex/compiler-handoff
cd ../compiler-resume
git status -sb
git log -2 --oneline
git merge-base HEAD origin/codex/store-fixes
```

On the original Mac the compiler worktree is `gate-turn-contract`, the generator is in `gate-glue` and the focused test job uses `gate-views`. These are siblings under the SwiftTLA workspace. `gate-native` is an older checkout of the PR branch. Its local tip does not contain this handoff. The current subagent changes are already incorporated. Do not replay the older experimental branches.

## Delivery plan

Use two consolidated PRs from here. Keep changes in reviewable commits.

1. **Expand #554** with the compiler, generated clients, `state.satisfies`, process turns, linked calls, configured writers and the working Inventory example. The snapshot already contains the checker, reductions, caching and parallel leaf preparation through `0968582b`. Keep those dependencies. Complete the compiler retirement and naming changes. Regenerate and qualify a single integrated commit before updating the draft.
2. **Follow with the remaining checker and scale changes** from composition. These include root parallel search, removal of arbitrary local graph caps, generated partition changes, cancellation, serial agreement, resource tests and benchmarks. Avoid reapplying configured-writer changes already taken in #554.

The published draft at `36383956` failed ordinary tests and engine regeneration. `bd213bae` corrected the configuration test inventory locally. The engine sources have since been regenerated. The draft has no CI result for this snapshot. Hosted CI decides admission. Preserve code-owner review for protected changes. Do not force-push, merge, change the PR base or add reviewers as part of this handoff.

## Composition overlap

The last inspected composition code was `0747bbdb03a108ce05bcc425198a7d551d85628c`. Run 55 on `284eb58a` failed to compile `BenchmarkProtocolWriter.OwnMachine` and its system configuration. `0747bbdb` revises configuration and restores constructed doors. Check run 56 and any later fixes before taking it.

- For #554, examine `eee9ae7e` for the shared configured-starts requirement and the net changes from `284eb58a` through `0747bbdb` in `WiredSystemSyntax.swift`, `SwiftBackend+System.swift`, `ModelExpansion.swift` and `ModelInitializers.swift`. The earlier commit also changes a budget test. Keep checker-only changes together in the follow-up. Include `ConfiguredWriterTests`, `ConfiguredLocalProcessTests` and their `RootSearchBenchmarkFixtures` dependency. Use the complete fixture files from the tested head, since the latest test commits amend earlier ones. Verify both initialized and injected journals, restore after delivery and before resume, and round-trip both settings.
- A read-only trial merge of `e6e4f2fb` and `0747bbdb` found **two conflicts**. In `Sources/Compiler/Frontend/WiredSystemSyntax.swift`, preserve the `!Gate.isStructModel(view)` handler-only check in `ownPart` and pass `carriesConfiguration: hasProcess && !settings.isEmpty` to `System.Own`. Recheck settings, position and loader logic in the files Git merged automatically.
- The other conflict is generated `Sources/SwiftTLA/Engine/LinkedPartition.swift`. When integrating the new partition model, retain the corresponding composition machine as the bootstrap input, regenerate from `Sources/EngineModels` with the merged compiler, then run `--check`. Never splice generated code or edit its digest by hand.

## What is done and what remains

| Step | Evidence in this snapshot | Next action |
| --- | --- | --- |
| 1. Read and export models | [#547](https://github.com/RoyalPineapple/SwiftTLA/pull/547) merged at `feb70598`. [#553](https://github.com/RoyalPineapple/SwiftTLA/pull/553) added process copies at `eaa3198b`. | Keep initializer syntax for refinement settings and state, and `@Refinement(behavior: .initialAndNext)` for safety without fairness. |
| 2. Macro calls Gate | `ModelExpansion` and `ModelSourceCompiler` call `Gate.check`. The separate production `AuthoringRestrictions` is gone. | Keep negative tests and diagnostics when retiring native parsing. |
| 3. Generate Swift from checked semantics | **Incomplete.** Direct process turns and authored getters have migrated. The old native compiler is still active. | Work through the list below. |
| 4. One TLA+ writer | Registered sources, graph specifications and linked comparisons use Gate and `SwiftTLAExport`. The old production TLA backend is gone. | Re-run the pinned graph comparisons on the final revision. |
| 5. Plugin, records and docs | The package applies `SwiftTLAGate`. `Sources/Testing/ModelCheck.swift` warns when a current record is absent. The authoring guide documents it. | Preserve that warning and verify a public client with and without the plugin. |

### Finish Step 3

The target is one semantic authority, two outputs and one executable machine. Gate reads the supported SwiftTLA language. CheckedModel owns the meaning. The generated Swift machine executes the authored code for apps and `#check`. TLAExport consumes the same checked decisions. Compiler proofs are shelved indefinitely unless Alex reopens them.

1. Every checked process turn now binds to its authored method and checked continuation (`6a1808c5`); `needsLowering` is gone. `MacroCompilation.swift` checks the turn identity. A turn with a choice runs once for each combination of choices. An `assert` in a turn is checked by a generated copy of the step that reports its site before the turn runs. Assertions in an `@Action` still use lowered expressions. Preserve the same-turn body mutation in `OneStepBodyTests`.
2. Move choice branch source locations, assertion evaluation points and output payload layouts into checked facts. Preserve replay and current-value reads after writes. Retire fallback work in `ModelParser+CheckedProcess.swift` and `ModelParser+Process.swift` only as its consumers migrate. `1e374573` types empty procedure stacks from checked frame slots and keeps choice diagnostics. Check `OrderedCallModel`, `DonePositionTests` and `CounterexampleReplayTests` first.
3. Move remaining action bodies, domains, helpers, initializers, unresolved sibling dependencies and refinement/temporal decisions out of the old `ModelParser*` and `TLASpec` to `IRProgram` path. Retain the difference between a single declaration and a module that can resolve siblings. Remove superseded passes and tests comparing retired implementations. Keep independent hand cases, mutations and real replay.
4. Once the old compiler target is free, rename GateCore to Compiler and native generation to SwiftGeneration. Keep CheckedModel, TLAExport, EngineModels and Testing with the existing SwiftTLA prefix convention. Change folders, package targets, imports, tests, generator, scripts and docs together. Keep the public plugin name.

## Regression cases that matter

- The exact Inventory client lives in `Tests/TestingTests/DirectedCallsFixtures.swift`. Exercise Store, MixedStore and TwoCounters. For the one-shot two-caller graph expect 31 states, 44 labeled edges and 38 schedules. Check both winners, refusal, eventual completion with fairness, the double-grant mutation and live replay. Preserve the distinction between public inputs and internal turns.
- A request, service action, reply delivery and resumed turn are distinct. Delivery stores the result without running the continuation. Synchronous writes through a branch join commit together. Check false and zero replies, shadowed locals, repeated waits, forwarding, removal and ID reuse. Keep private linked internals inaccessible. Use one checked call and wire inventory. Preserve configured `@Owned` composition.
- `state.satisfies` uses the real authored getter shared with `#check`. The supported host could not replace a property body. Require actual settings where needed. Keep action-free, illegal-state, selected-trap, aggregate, transitive dependency and predicate mutation cases. Never fabricate a legal initial state or execute the predicate twice.
- A cache key names the running code: the operating system build and the linker identity of every loaded image outside the system, so any rebuild invalidates it. It also holds the generated Swift digest. Across validated linked boundaries use scoped behavior, including refusals and ordered effects. A restored row is explored again and must match its stored observation, refusals and edges. Test both a private bookkeeping change and an altered reply with the same class count. Preserve fresh replay, conservative fallback and independent instance positions.

## Validation ledger

These paths refer to temporary logs on the original Mac. The commands below allow a fresh run elsewhere.

| Revision | Result at handoff | Log under `/tmp` |
| --- | --- | --- |
| `e6e4f2fb` | Static validation, construct ledger (121 rows), documentation (14 examples), seeds (167) and strict source lint passed. 33 regenerated engine files changed only on digest lines. | `gate547-static-handoff.log`, `gate547-turnref2.log` |
| `e6e4f2fb` | Engine `--check` passed. Two clean generations agreed with the committed files and each other. | `gate547-handoffcheck.log` |
| `1e374573` | Focused upstream-enabled build was running in `gate-views` at handoff, before the generated digest commit. Run 17 failed on an untyped procedure stack in `OrderedCallModel`. The new stack fix passed isolated generation. Inspect run 18 for the package result. | `gate547-checkUpstream18.log` |
| `0747bbdb` | Composition reported fixed-point, static and strict source lint passes on its branch. Run 56 was compiling after the configured-writer errors in run 55. Root release and isolated child timings remain open. | `swifttla-root/integration56.log` |
| `0968582b` | Earlier integrated selection passed 499 tests including pinned TLC, with 66 warnings and 6 known issues. | `integration-test47.log` |
| `61e59eb2` | Earlier eight-case generated TLA+ comparison was exact on all eight. This does not qualify subsequent lowering changes. | `gate547-tlc5.log` |

### Reproduce on one frozen integration commit

Alex authorized guarded local TLC. Keep the host limits enabled. Avoid duplicate builds on the same checkout. Use the existing tool root if populated. Run the generator in write mode after compiler or engine model changes, inspect and commit generated files separately, then check the committed result. The focused filter below is a starting point. Add configured-writer and root tests when those fixtures are present.

```sh
git rev-parse HEAD
scripts/local-validation.sh static
scripts/check-construct-ledger.py --check-status
scripts/check-documentation.py
scripts/seeds.py check
scripts/generate-engine-machines.sh --check

export FINITE_GRAPH_TOOL_ROOT="$PWD/.build/finite-graph-tools"
scripts/setup-finite-graph-tools.sh --tool-root "$FINITE_GRAPH_TOOL_ROOT" --skip-inputs
export SWIFTTLA_UPSTREAM_EXAMPLES=1
filter='OneStepBodyTests|ReplyEnabledness|ProcedureLoweringTests|DonePositionTests|CounterexampleReplayTests|MemberCopiesTests|ParameterDeclarationNamesTests'
filter="$filter|InvariantQuery|ClaimDependencyTests|ImplicitTurn|FramedLinkedProcedure|DirectedCallsTests|DirectedScheduleTests|DirectedReplayTests|DirectedStoreGraphTests|StoreNativeGraphTests|InventoryComparisonTests|CheckedOutputTLCTests"
scripts/local-validation.sh swiftpm-test "$filter" 4

scripts/local-tlc-compare.sh hour-clock die-hard specification-refinement-good echo-mc bakery action-references chameneos-0 hanoi-five
```

Record exact case results in the PR before merge. The comparison script checks native graphs against generated TLA+. Agreement with original upstream specifications requires separate upstream evidence. Check actual suite counts, skips and missing-record warnings. Recheck hosted ordinary tests, regeneration and external clients on the published revision.
