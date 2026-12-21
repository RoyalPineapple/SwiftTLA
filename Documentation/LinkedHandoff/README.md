# SwiftTLA integration handoff

21 December 2026 · Compiler, composition and linked checking

**Start with the compiler snapshot. Bring over the configured-process fixes and their test models first. Keep the remaining search changes together for the second PR.** Both code snapshots are on GitHub. Neither snapshot has qualified the combined product. This branch is a recovery copy of the composition code plus the coordinator's working materials. It needs no separate product PR.

## Recover the work

| Owner | Published branch | Code inspected here | Purpose |
| --- | --- | --- | --- |
| Compiler | [codex/compiler-handoff](https://github.com/RoyalPineapple/SwiftTLA/tree/codex/compiler-handoff) | [e6e4f2fb](https://github.com/RoyalPineapple/SwiftTLA/commit/e6e4f2fbb6ed0e7658d6bd5df9416a8a42e867e0) | Compiler consolidation, checked turns, typed state queries, native and formal output, regenerated engines |
| Composition | [codex/store-fixes](https://github.com/RoyalPineapple/SwiftTLA/tree/codex/store-fixes) | [0747bbdb](https://github.com/RoyalPineapple/SwiftTLA/commit/0747bbdb03a108ce05bcc425198a7d551d85628c) | Configured callers, linked budgets, partition model, parallel root search, tests and timings |
| Coordination | [codex/linked-handoff](https://github.com/RoyalPineapple/SwiftTLA/tree/codex/linked-handoff/Documentation/LinkedHandoff) | Based on 0747bbdb | This plan, designs, evidence, client examples and analysis tools |

Read the [composition owner’s validation and release pilot instructions](https://github.com/RoyalPineapple/SwiftTLA/blob/codex/store-fixes/Documentation/CompositionHandoff.md) for the configured caller issue, latest logs and guarded test filters. Use the compiler base for the first PR and the composition base to reproduce its focused checks.

Read the [compiler owner’s remaining migration tasks and validation record](https://github.com/RoyalPineapple/SwiftTLA/blob/5d33c06185d8cf0eb4c1ebbc24e0d783f9040d4f/Documentation/CompilerHandoff.md) before picking up Step 3. Start with `StructModelSyntax.needsLowering` and preserve the diagnostic locations of choices, assertions and effects as the remaining duplicated reads are removed.

The two code histories share `0968582b88aee39ab32a1429459f4f1ed9bfce05`. This ancestor already includes shared Inventory, scoped reduction, caching and parallel leaf preparation. Preserve it once. Start from the published branches, since the local working branches were named `codex/gate-turn-contract` and `codex/store-fixes`. The branch tips can advance to add their own handoffs and corrections. Check the deltas before choosing integration commits.

Run from a SwiftTLA checkout. The parent of the worktrees on the original Mac is a workspace directory.

```sh
git fetch origin main codex/one-gate-native codex/compiler-handoff codex/store-fixes codex/linked-handoff
git log --oneline e6e4f2fb..origin/codex/compiler-handoff
git log --oneline 0747bbdb..origin/codex/store-fixes
git merge-base origin/codex/compiler-handoff origin/codex/store-fixes
git log --reverse --oneline 0968582b..origin/codex/store-fixes
git merge-tree --write-tree --name-only --no-messages origin/codex/compiler-handoff origin/codex/store-fixes
```

The last command returns status 1 when it reports conflicts. It leaves the working tree alone. Use a fresh integration worktree. Leave the agents' validation worktrees and any running guarded jobs alone.

## Land the work in two PRs

At handoff, [#547 through #553](https://github.com/RoyalPineapple/SwiftTLA/pull/553) were merged on main at `eaa3198b`. [#554](https://github.com/RoyalPineapple/SwiftTLA/pull/554) was a draft on `codex/one-gate-native` at `36383956`. Its eight successes, three failures and one skip belong to that older revision. Ordinary Swift tests and engine regeneration failed, and the aggregate Swift check failed. Recheck the live PR before updating it. The eight older example-port drafts [#534](https://github.com/RoyalPineapple/SwiftTLA/pull/534) through [#541](https://github.com/RoyalPineapple/SwiftTLA/pull/541) target main independently. Keep them out of this integration and revalidate them against the merged compiler separately.

### 1. Complete #554 with the compiler and shared Inventory

1. Start a fresh branch at the compiler handoff. Review its remaining compiler retirement and naming work. Keep one resolved representation for Swift and TLA+, implicit turns at suspension, optional `@Step`, typed `satisfies` access, linked calls and directed replies. Verify the public client and exported behavior together.
2. Port the configured-start requirement in `eee9ae7e`, process configuration and restoration in `284eb58a` and the single system configuration and constructor fix in `0747bbdb`. Review the final composition diff from `22d25f16` through `0747bbdb`. A blind cherry-pick of that range brings in edits to benchmark files missing from the compiler branch.
3. Bring [ConfiguredWriterTests](../../Tests/TestingTests/ConfiguredWriterTests.swift) and [ConfiguredLocalProcessTests](../../Tests/TestingTests/ConfiguredLocalProcessTests.swift) with their shared journal, writer and root declarations from [RootSearchBenchmarkFixtures](../../Tests/TestingTests/RootSearchBenchmarkFixtures.swift). Both tests depend on `BenchmarkProtocolJournal`. Keep one copy of each definition across the two PRs. Keep the `LinkedBudgetTests` hunk of `284eb58a` with that file in PR 2.
4. In [WiredSystemSyntax.swift](../../Sources/Compiler/Frontend/WiredSystemSyntax.swift), preserve the compiler's `Gate.isStructModel(view)` check and the composition side's `carriesConfiguration` and `loadsWholeSystem` behavior. Use the existing system Configuration, restore the process position and configured fields, and avoid constructing a linked service again during restore. Check both injected and locally constructed journals through delivery and resume in both FIFO orders.
5. Regenerate engines from the reconciled compiler and the models present in this PR. Run the fixed-point check. Exercise ordinary clients, rejection diagnostics, replay and the generated TLA+ cases before seeking merge. Update the existing draft only with authorization. Verify its exact published head and hosted CI.

### 2. Land the remaining checker and performance changes on the merged compiler

1. Carry the remaining composition diff from `0968582b` through the final composition head, accounting for everything already brought into #554. If #554 was squash-merged, apply the remaining changes against the new main. Avoid merging the entire old ancestry back into main. Compare the resulting checker, tests and scripts to the composition snapshot path by path.
2. Keep the ordinary state budget in place of the old 64-state and 1,024-work cutoffs (`7615d4d4`). Check cancellation, partial admissions, cold and restored caches, exact dense edge sets, ordered breadth-first admission, shortest failures, serial recovery from speculative traps and concrete witness replay. Preserve the step index built once per source. Review the execution inventory update in `23b3be5c`.
3. The second conflict in a trial merge is [generated LinkedPartition.swift](../../Sources/SwiftTLA/Engine/LinkedPartition.swift). Take the algorithm from [the authored engine model](../../Sources/EngineModels/LinkedPartition.swift) in `afa8d91a` and regenerate using the integrated compiler. Never splice generated code or choose a stale engine hash. Check that regeneration produces no subsequent difference.
4. Measure release performance on the same revision that passes correctness checks. Include regressions and workloads with no reduction. Publish the exact sample grid, raw results, environment and commands with the PR. Start it as a draft against main. Verify hosted checks on that exact head before merge.

**Already integrated contributions.** Capture cleanup and partial-row accounting are in `6593cc56`, dense graph and cache recovery checks in `121b6f80`, and the isolated child-process benchmark in `863f60b9`. The detached review copies are patch-equivalent. Applying those patches again would duplicate work.

## What must stay true

- A developer writes one Swift model. The checked machine is the machine they run. Keep compiler proofs shelved. Check supported behavior independently through finite examples, mutations, graph comparison and replay.
- `@Owned` incorporates the member's spec. `@Linked` exposes only wired inputs and outputs. A declaration creates an instance and an injected projection binds to that same instance. Preserve the caller, request, ordered delivery, resume and subsequent behavior. No synthetic reads into private linked state.
- Follow actual wiring from the root, then prepare leaves first. Reuse an explored graph only for compatible semantics, configuration and domains. Derive a reduction per distinct observed scope. Share identical scopes. For one shared instance include all wired callers and their interactions in one history. Independent instances keep separate state. Revalidate cached artifacts before use. Fall back to the concrete search when eligibility or completeness is uncertain.
- A smaller graph alone cannot establish correctness. Compare projected starts and every labeled row, refused requests, reply destinations, reachable goals and replay. Preserve separate checks for fairness and completion.

## Evidence and remaining validation

The [earlier integration record](SwiftTLA-Inventory-integration.md) identifies which revisions produced each result and which broader runs failed. In the bounded Store example the independent expectation is **31 states, 44 labeled non-stuttering edges and 38 complete schedules**. Either caller can win. The loser finishes first in 10 schedules. The terminal self-loop is checked separately. In a separate variant a private bit reduces 57 concrete states to 31 keys. When the bit can cause double allocation, the checker must keep it and reproduce the violation. Rerun after integration.

The configured writer uncovered a real compiler problem. The earlier loader dropped configuration, and the next attempt introduced a circular type resolution failure during expansion. The composition snapshot includes a fix. The composition static checks and engine regeneration fixed-point check passed separately. The focused build was still running when this record was written. On the original machine check `/tmp/swifttla-root/integration56.log` and its adjacent `.sha` file for the result on `0747bbdb`. The previous failure is in `integration55.log` and the successful regeneration is in `fixed-point3.log` in the same directory. Do not count the previous failed builds or interrupted release pilots as benchmark samples. Inspect the latest composition report and recheck any changes since this snapshot.

Read [AGENTS.md](../../AGENTS.md) before execution. Use the guarded commands from the repository root. Respect the shared machine's queue and check for running jobs first. TLC needs the owner's explicit authorization. For changes to lowering and emission, run the repository comparison script on several applicable cases with that authorization and record the actual cases and results. Hosted CI decides admission.

```sh
scripts/local-validation.sh static
scripts/local-validation.sh swiftpm-test 'ConfiguredWriterTests|ConfiguredLocalProcessTests' 4
scripts/local-validation.sh swiftpm-test 'DirectedScheduleTests|DirectedReplayTests|ReducedInventoryTests' 4
scripts/generate-engine-machines.sh --check
scripts/local-validation.sh swiftpm-test 'LinkedBudgetTests|LinkedPartitionTests|LinkedPreparationTests' 4
scripts/local-validation.sh swiftpm-test 'RootSearchTests|RootShortestStopTests|RootTrapRecoveryTests|WorkerCancellationTests' 4
```

Confirm each filter selected the expected tests. Keep the [directed graph comparison](../../Tests/GateTests/DirectedStoreGraphTests.swift) and its mutations in the authorized formal comparison run. Check the final combined revision even when both branches passed independently.

## Finish the performance experiment

The [older preparation measurements](SwiftTLA-parallel-benchmarks.md) and [280 samples](SwiftTLA-linked-preparation-8134e54d.jsonl) cover `8134e54d`. Eight workers gave 2.15× on four leaves with sixteen reductions, 0.78× on the combined root and 0.98× on shared Inventory in those cold measurements. The subsequent root algorithm and larger workloads need their own results.

First run the two-scenario pilot in the composition owner’s handoff. The full run below uses three repetitions for each scenario and worker count. Preparation stays serial while the root worker count changes. Capture each process separately. Run from a checkout containing the checker tests. Point `tools` at this directory in the handoff checkout if it is separate. Use fresh output filenames for repeats. Only analyze successful runs with a complete grid.

```sh
set -e
tools=Documentation/LinkedHandoff
out=$(mktemp -d)
git rev-parse HEAD > "$out/revision"
SWIFTTLA_ROOT_BENCH=1 SWIFTTLA_ROOT_BENCH_WORKERS=1,2,4,8 \
  SWIFTTLA_ROOT_BENCH_SKUS=8 SWIFTTLA_ROOT_BENCH_SEED_SKUS=4 \
  SWIFTTLA_ROOT_BENCH_DEPTH=9 SWIFTTLA_ROOT_BENCH_REPETITIONS=3 \
  scripts/local-validation.sh swiftpm-test RootSearchBenchmarkTests 4 --release > "$out/root.log" 2>&1
python3 scripts/summarize-root-search.py --repetitions 3 "$out/root.log"
python3 "$tools/swifttla-root-crosscheck.py" --repetitions 3 "$out/root.log"
python3 "$tools/swifttla-root-chart.py" "$out/root.log" > "$out/root.html"
SWIFTTLA_LINKED_CHILD_BENCH=1 SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0 \
  scripts/local-validation.sh swiftpm-test LinkedChildBenchmarkTests 4 --release > "$out/child.log" 2>&1
grep 'LINKED_CHILD ' "$out/child.log"
```

Repeat in fresh processes for a distribution. Increase SKU and journal depth after the first complete run. Compare concrete, cold and warm totals, plus preparation and root times separately. Report peak RSS per process. Report root keys, concrete states, edges, preparation work, worker counts and equivalent outcomes. The journal intentionally admits little reduction. Treat the independent Python predictions as checks on the benchmark assumptions and investigate disagreements. The isolated child test includes launch, report and replay costs.

## Working materials

- [Compiler scope](SwiftTLA-one-gate-handoff.md), [typed invariant queries](SwiftTLA-state-satisfies-design.md), [linked abstraction design](SwiftTLA-linked-abstraction-design-0.3.md) and [Inventory client](SwiftTLA-SharedInventoryAsync.swift) with its [test](SwiftTLA-SharedInventoryAsyncTests.swift). These are design and historical records. The shipping tests determine implemented coverage.
- [Research index](SwiftTLA-research.md), [composition](SwiftTLA-research-composition.md), [scaling](SwiftTLA-research-scaling.md), [specification quality](SwiftTLA-research-spec-quality.md) and [upstream port comparisons](SwiftTLA-port-comparisons.md).
- Open the local HTML files in a browser for the [compiler sketch](swift-machine.html), [requirement coverage](ticket-coverage.html), [composition walkthrough](where-composition-lives.html) and [shared-instance experiment](SwiftTLA-scope-experiment.html). These illustrate earlier designs. They are separate from measurements.
