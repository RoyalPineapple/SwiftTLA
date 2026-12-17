# Train 11 delivery plan

**Scope frozen · Five pull requests · 17 December 2026**

[Acceptance gates](0011-gates.md) · [Checking design](0011-language-and-checking-integrity.md) · [Retirement register](0011a-semantic-core.md#retirement-register) · [Runtime experiments](0011b-generated-runtime.md)

The goal is a supported Swift model that can be checked during a build, diagnosed at the authored operation and executed through the same generated machine. This page sets the work order. The acceptance gates define completion. The designs remain open to evidence.

## Scoreboard

**Paused on 17 December 2026** while a design for running the authored Swift directly is written. That design may change 11C and rows R07 to R09. 11B was merged during the pause. 11C, 11D and 11E wait until the pause ends.

11A landed on 17 December 2026 as [`e30e9d5b`](https://github.com/RoyalPineapple/SwiftTLA/commit/e30e9d5b2311c65d6b87fb16ef09bd7e3780648b), with a tree identical to the tested head. 11B landed the same day as [`33237be1`](https://github.com/RoyalPineapple/SwiftTLA/commit/33237be1e8b685e5136fcf749812a7a7ca09c59f), also with a tree identical to the tested head.

| PR | Implementation | Validation | Merged | Remaining decision |
|---|---|---|---|---|
| 11A · Integrity | [#504](https://github.com/RoyalPineapple/SwiftTLA/pull/504) at `974a1b11` | [Product CI passed](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50010149725). Five native and TLC comparisons matched in a local run, [recorded in the pull request](https://github.com/RoyalPineapple/SwiftTLA/pull/504). | [`e30e9d5b`](https://github.com/RoyalPineapple/SwiftTLA/commit/e30e9d5b2311c65d6b87fb16ef09bd7e3780648b) | None. |
| 11B · Simplification | [#505](https://github.com/RoyalPineapple/SwiftTLA/pull/505) at `59d004de`. Direct iteration chosen for the traversal. | [Product CI passed](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50079317187). Locally, 2,624 tests in 464 suites, the engine check and five TLC comparisons pass. | [`33237be1`](https://github.com/RoyalPineapple/SwiftTLA/commit/33237be1e8b685e5136fcf749812a7a7ca09c59f) | None. |
| 11C · Runtime | Stacked on 11B at `088729dd`, backed up on `codex/train-11-runtime`. Sharing experiments 7 and 8 rejected. | 341 focused tests and five local TLC comparisons passed before the last two rebases. The current stack has not been built. | No | Paused. The native runtime design may change its scope. No release measurements have been taken. |
| 11D · Evidence | Stacked on 11C at `44e32323`, backed up on `train-11d/evidence`. | 189 focused tests passed for 11D and 11E together before the last rebases. The current stack has not been built. | No | Paused. Measure on macOS and Ubuntu against the locked 1.20 ratio. Nano Medium is now a correctness check only. |
| 11E · Verification | Stacked on 11D at `1edde368`, backed up on `train-11e/build-checks`. Second round of review findings fixed. | Both demonstrations passed before the review fixes. The Python tests pass with them. The Swift changes have not been built. | No | Paused. Build the fixes and repeat both demonstrations. |

The [11A Ubuntu job](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50010149725/job/154157572530) recorded 2,563 tests in 456 suites and 93 required semantic observations. Both Apple jobs passed. The separate remote-client dispatch was skipped. This is product CI evidence only. Separately, in a local run at the same head with no hosted job or published log, native search and pinned TLC on the generated TLA+ matched on complete graphs for hour-clock, binary-search, token-ring and bakery. die-hardest-global-freeze matched its expected violation and stopped there. Seeded bugs are a known gap: 23 rows no longer match the source, 16 of them from before #504. #505 repairs them. The anchor check is manual, so it can go stale again until ordinary CI runs it.

The local 11C experiment at `91697497` relative to `974a1b11` removed 828 lines net from 11 generated engines and added 117 net in five compiler files. Local runs reported 13 focused tests and 51 probe tests. Reconcile this work before editing. Repeat affected checks on the assembled candidate before counting it as qualified.

## Landing order

### 11A · Establish the integrity baseline

Keep #504 focused on its existing changes to binding, scheduled writes, typed turns, atomic effect publication and checking evidence. Confirm the empty-set diagnostic, same-valued stale binder, overflow prefix, paired refusal and projected-search controls on the candidate. Require green product CI and targeted regressions. Record the merge SHA. Keep unrelated optimization work out of this PR.

### 11B · Simplify the compiler

Own 11.2–11.4, the compiler fixtures from 11.7, and R01–R11. Reconcile each row against 11A before adding code. Keep checked stage boundaries, stable semantic dumps, source diagnostics and independent output checks. Compare the current structural walk, direct iteration and a generated description on the same small subset. Resolve the traversal decision below. Delete superseded inventories with their consumers.

Omit unused update structures first. Preserve enabled-only and mixed visitors and branch metadata. Record the result of regenerating the engines. Exit when the compiler rows have candidate evidence, including the four [model controls](0011a-semantic-core.md#four-models-to-keep-the-design-honest). General expansion of process continuations stays outside this train.

### 11C · Reduce generated runtime work

Own the runtime portions of 11.4–11.5. Integrate the existing write-history work first. Remove unobservable initialization projections and repeated prefixes. Reuse collection operations while preserving snapshots and exclusive access. Test a shared throwing helper, the inner deterministic visitor and the eight [sharing experiments](0011b-generated-runtime.md#priority-order) in their listed order. Keep the public calling convention stable.

Exit with a decision for each experiment, regeneration to a fixed point, a clean external client, matched performance results and a ledger of actual generated, compiler and library deltas. A rejected optimization gets removed before landing.

### 11D · Qualify checking evidence

Own 11.1, the public behavior of 11.5, 11.6, the remaining 11.7 comparisons, the reporting portion of 11.9 and R12. Run the forced collision, reduced VIEW, missing refinement edge, fair-cycle replay and mislabeled sample controls. Confirm the same scope, stopping reason, observation and expectation through the report, CLI and XCTest. Settle the default using the [comparison rule](0011-language-and-checking-integrity.md#choosing-the-default). Record benchmark inputs and the chosen policy. A strict exact request always requires exact evidence.

### 11E · Deliver build verification

Own 11.10–11.11, remaining 11.9 client guidance and R13–R14. Demonstrate Ticket Office in a clean external SwiftPM client and Xcode. With verification disabled, launch no checker. With it enabled, show the authored failure and public replay, repair the model, then show an unchanged build reusing complete evidence. Reintroduce the defect through a transitive input and require a fresh failure. Exercise interrupted writes, invalidation and strict insufficient-evidence behavior.

Exit only after all five PRs land and all 14 retirement rows have matching evidence on the final integrated revision. A prior green SHA alone cannot close a row. Record limitations and the actual final candidate in the [gates](0011-gates.md).

## Decisions with stopping rules

| Question | Decision |
|---|---|
| Which traversal? | Require equivalent ordered visits, scope, errors and stack safety. Prefer direct iteration on a tie. Generate only if the schema replaces handwritten descriptions and lowers maintenance cost. Keep the existing driver if neither alternative qualifies. |
| Which Swift witnesses? | Keep markers that independently catch a demonstrated mutation. Prefer a simpler compiler check when it catches the same errors with better diagnostics and lower measured cost. |
| Which shared helpers? | Require ordinary client imports, identical results, no new unreviewed API and passing performance gates. Keep specialized emission if a helper fails. |
| Which actor? | Require Swift 6 language-mode clients, unchanged initialization and isolation. Retain the current actor if any condition fails. |
| Which search default? | Lock the comparison budget before measuring. Apply the published rule without changing the threshold after seeing results. Missing evidence leaves the decision open. |

## Working agreement

- Freeze the five-PR scope. A reproduced correctness defect may reopen its owning increment. Record the failing example and fix in that increment. Put other ideas in a backlog for later review. No automatic sixth PR.
- Prepare independent work on isolated branches while CI runs. Assemble compatible changes before running the integrated suite. Keep benchmarks isolated enough to attribute costs. Recheck affected consumers after stacking.
- Each change records the mistake it prevents, the last duplicate removed, the user-visible effect and the measured cost. Keep independent controls. Count moved code once.
- Update the scoreboard at each landing with the exact revision, evidence links and remaining blockers. A rejected experiment counts as decided when the comparison is recorded and the unused code is gone. It cannot waive a correctness gate.
- Defer 11.8 beyond the current process pilot, new language features, action-contract syntax, SIL integration and universal verification. Full release admission is a separate decision.
