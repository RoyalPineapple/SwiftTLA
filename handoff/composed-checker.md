# Handoff: the composed Checker (25 Dec 2026)

**Branch:** `claude/composed-checker` (also `claude/project-thread-if4ssk-speed`), head `3ec58d4e4` or later, draft PR 672. Everything is committed and pushed.

**What it is:** the checker written as composed SwiftTLA models: `Checker` holds `Explore` (ExplorationControl + ArrivalReview), `PathSearch`, `Replay` and `TemporalCheck`. The sources are in `Sources/EngineModels/`, and the generated code is in `Sources/SwiftTLA/Engine/`. Never edit the generated files by hand: run `scripts/generate-engine-machines.sh` (about 20 min; it must end with "fixed point"). The outer edge that answers the Checker's questions is `ComposedCheck<Side>` in `Sources/SwiftTLA/Checker/ComposedCheck.swift`: one loop, which drives the Checker's struct in place (`ComposedDrive`) and asks a `ComposedSide` about the model. Two sides: `CompositionSide` (`Checker/Links/CompositionSide.swift`) reads the author's structs through `LinkedComposition`, the target; `MachineSide` (`Checker/ComposedMachineSide.swift`) reads the generated `StateMachine` and carries views, freeze, fairness, temporal and refinement claims. `MachineSide` is scaffolding for the comparison and is deleted once `CompositionSide` answers everything. `Sources/Testing/ComposedCheckReport.swift` builds `#check`'s `CheckReport` from a `MachineSide` run (`composedCheckReport`, package-only `_runComposedCheckInChild`); `#check` does not call it yet. In composed-scratch, `REPORTS=1` prints today's `#check` report beside the composed one, and `STRUCTSIDE=1` runs both sides on every model the composer reads. When branch `claude/project-thread-2pr0l5-composed-checker-own` (ceee2fca) merges, delete its `LinkedCheck.swift` loop and point its `ComposedCheckChild.swift` at `ComposedCheck(CompositionSide(...))`.

Setup: `export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH` (or any Swift 6.4). Add `SWIFTTLA_UPSTREAM_EXAMPLES=1` to build the upstream ports.

## Tested, and how
- **Whole Checker on every small graph:** `swift build --product composed-scratch && SELFCHECK=1 SIZE=2 .build/debug/composed-scratch`. Size 1: 32 inputs, 300 states. Size 2: 4,096 inputs, 94,992 states (about 20 min in debug). Every claim holds. The harness (`Scratch/Composed/CheckerSelfCheck.swift`) leaves out parallel edges, action names, views, freezes, constraints and temporal claims. Its liveness claim `answers` is not run in Swift.
- **Side by side with today's checker** (claim by claim, views/fairness/temporal included): `SWIFTTLA_UPSTREAM_EXAMPLES=1 swift build --product composed-scratch`, then `ulimit -s unlimited; BUDGET=5000 STRICT=1 VERBOSE=1 DIRECT=1 PORTS=all SKIPPED=1 stdbuf -oL .build/debug/composed-scratch`. `AFTER=<port-id>` resumes after a port. Result for 360 scenarios: 217 match exactly, 30 composed decides more, 74 both leave a claim undecided (the 5,000 budget), 39 differ. Of the 39, 36 are refinement claims (below), 2 were print order (fixed), and 1 is composed deciding a liveness claim that today leaves open. None shows a wrong side.
- **Speed (callgrind, release, ComposedGrid):** composed 4.75e9 instructions vs today 2.37e9. About 60% is the edge's turn polling (a Checker copy per poll, a runtime key path, the turn array); a fix is on `claude/project-thread-if4ssk-refinement` (DirectDrive). After it (PR 711 head 75c6d929a): 4.22e9 vs 2.35e9. The rest is mostly the generated engine steps: Checker `_apply` is 29% inclusive and `_take` is 22%. Rerun with `SPREAD=1 ONLY=ComposedGrid REPS=1 SIDE=composed DIRECT=1 valgrind --tool=callgrind <release binary>`. PR 711 also carries `_applyBeyondCheckedSizes` (Runtime/Links/BeyondCheckedSizes.swift). Its review is still owed: can a public app reach it, and does any holder-sent value escape every check?

## Not tested
- TLC on the whole Checker. The export works, but TLC stalls after 161 states because the harness's `answer` step exports as a 1.7 MB expression (owned calls are inlined with all their handlers). Files: project files `engine-composition/self-check/checker-whole/`.
- 3-state graphs, runs at full budgets, models that exist only in test targets, and random-run (simulation) checks.

## Missing before it can replace today's checker
1-3. DONE on branch `claude/project-thread-if4ssk-speed` (PR 711, stacked on PR 696), not yet merged here:
   - refinement claims;
   - linear `TemporalCheck.reach` (`spread`);
   - `package _applyBeyondCheckedSizes`;
   - the soundness recheck fixes;
   - the speed fixes.
   See handoff/temporal-claims-and-speed.md.
4. TLC export size (above), then TLC on the 1- and 2-state graphs.
5. Speed equal to today's (now 2.86e9 vs 2.35e9 instructions on ComposedGrid); random runs; `#check` switched to `_runComposedCheckInChild`; today's checker deleted.
6. Report dents (ComposedCheckReport.swift): `claims:`-narrowed search is fine but no swaps, linked reduction, recovery, trace replay of linked witnesses, `violatedId` for per-id temporal claims, or TraceLog; reached-goal witnesses come from the edge's parent pointers instead of PathSearch.

## Next step
Owner since 25 Dec: the thread "Finish the composed Checker's temporal claims". Done: speed branch merged; ewd998, mc-internal-memory, chang-roberts and readers-writers match at BUDGET=2000000. Done 25 Dec evening: `ComposedCheck<Side>` with `CompositionSide` and `MachineSide`; the composition-shape tests (`Tests/CompositionShapeTests/AuthorModelCheckTests.swift`) run the library loop over `CompositionSide` and pass (26 shapes = TLC = today, 13 broken twins). To run one test target without building every test: `swift build --target CompositionShapeTests`, then a 6-line runner that `dlopen`s `.build/out/Products/Debug-linux-x86_64/CompositionShapeTests.so` and calls `await Testing.__swiftPMEntryPoint() as Never` (exit tests fail under that runner). Now: make `REPORTS=1 BUDGET=5000` show 0 differences (or only differences where the composed Checker decides more and TLC agrees), then move what only `MachineSide` answers (views, freeze, fairness marks, temporal and refinement claims, several starts) onto `CompositionSide`, build `#check`'s report from a `CompositionSide` run, then selection args, swaps, recovery. Delete `MachineSide` when nothing needs it. The switch of `#check` waits for the full comparison and an outside soundness review.

## Traps
- `git stash` in that worktree has an old stash from 851dc9ed; don't pop it.
- A turn that ends idle restarts the container and kills background jobs; run long jobs with `nohup` and poll.
- Output to a file is buffered: use `stdbuf -oL`.
- The model language refuses `??`, `removeAll`, nested enum patterns in `case`, `return` in handlers, and member output types as state.
- The comparison compares trace states by hash, because equal sets can print in different orders.

## What still needs MachineSide (down to zero, then MachineSide and the old runtime go)
For `#check` parity (25 Dec, 22:45 UTC). Each item names what `CompositionSide` lacks.
1. **Fairness marks** (branch claude/project-thread-if4ssk-fairness, draft PR 718, stacked on composed-checker; keep
   composed-checker clean until single, linked, owned and copies are all in). Built 26 Dec:
   - `_LinkedComposable._linkedFairness: [_LinkedFairness<Self>]?`, one list per model, nil = not written yet, and
     then every temporal claim of the composition stays `.unavailable` (never judged without fairness).
   - Written by `SwiftBackend.linkedFairness` (Compiler/Backends/Swift/SwiftBackend+LinkedFairness.swift) from the
     gate's resolved Model, the same marks the TLA+ export writes: `.next` (`@Fair` on the model), one condition per
     process over all its steps (as the export's `WF(m_a \/ m_b)`), then each input action's mark; `.each` per
     printed input. Nothing for `@Fairness` groups, `on:` projections, families, or a process marked unevenly.
   - Single models: `singleLinkedMembers`. Linked holders: `linkedHolderSource`, from `Gate.check(own.view)` (the gate
     can't read a holder whole at macro time). [dent] holders with their own process write nothing yet.
   - Composer (`LinkedComposition.moves`), as the export promises: the top model's `.next` covers every move; a
     turn takes its member's marks; an outside input the top's; a delivery ONLY one weak condition per mailbox
     (`LinkedFairnessCondition.delivery`, the export's `m_receive` / `memberSaid`), not the receiver's action mark. A
     member's own `.next` promises nothing inside a holder (the gate drops it too).
   - `CompositionSide.promises`: a move takes a condition when it changes the state; a state enables it when such a
     move exists there (stutters neither take nor enable, TLC's `<<A>>_vars`).
   - Evidence: FAIRNESS=1 (two overlapping-fairness models = TLC, both sides, today's #check); RANDOMFAIR (project
     files fairness/random: 300 random graphs x 4 claims = 1,200/1,200 TLC; planted strong-as-weak, stutter-takes,
     stutter-enables all caught); shape tests: 10 linked shapes now judge `settles` and all hold.
   - Owned holders (`ownedHolderFairness` in SwiftBackend+System.swift): own marks from `Gate.check(own.view)`. Box 0
     is the own part; its inside steps are exactly its process turns (`insideTurnActions`), so they take the
     holder's process marks (`turnIs: _turn.box == 0`). Members follow in declaration order, box `offset + 1`
     (`_ownedMemberFairness` overloads in LinkedFairness.swift, all through `_LinkedFairness.owned`):
     a single model by turn number; a nested holder by the turn it wraps (`inner`), or, for a fixed-shape member,
     by its number in the member's `_fixedTurns` (one static that replaced `_swiftTLAFixedShape`); a dictionary of
     copies keeps each copy apart (`each` = copy id), as the export's `\A copyID : WF(ms_finish(copyID))`. Copies
     that hold members of their own still return nil (undecided).
   - Shape tests (`AuthorModelCheckTests`, 30 shapes incl. T_OC_NNN/PNN, WO_OC_NNN/PNN): every shape decides
     `settles` and holds, same graph as today's #check and TLC.
   - Unfair twins (UnfairMemberFixtures: member step `@Unfair`; single, nested, copies): `settles` breaks in the
     composed Checker, today's #check and TLC on each export (TLC run 26 Dec on /tmp exports, `Spec` loses
     `WF_vars(m_finish)`).
   - Left: the soundness thread's mutant "delivery without the receiver's guard" and its random-marks-per-member
     harness; copies that hold members (nil today); then the ports comparison (REPORTS=1 release, PORTS=all) +
     OS_Desk, OS_Hall. Commits: 109a88bbb, 62993de8d, 0f58ac52f, 0a6ccd7ae, e651f2e0d, 8d4fa22c9, bad79f6cd,
     db5170c73 (nested + copies, engine regen), 838c700f7 (tests).
2. **Temporal claims**: done on the fairness branch for `@Eventually`, `@AlwaysEventually`, `@EventuallyAlways`,
   `@LeadsTo` (`CompositionSide.claim`). `@Temporal` (always, all, conditional) and per-id claims are not on the protocol.
3. **Refinement claims** (`_visitRefinements`) are not on the protocol.
4. **Several starts** (`#anyOf`): `LinkedComposition` has one initial state.
5. **Inputs** are listed through the system machine (`inputCandidates`, `_systemModel`). The macro should write a static list.
6. **Owned holders' key and formal record** still go through `_OwnedHolding`.
7. **Members the composer can't read**: 10 shapes, those that await or both say and send.
8. **Report text**: trace fields come from the machine's `describeFieldsForReport`. `CompositionSide.fields(of:)` gives the export's record instead.
9. **Views, freeze, symmetry**: `#check` doesn't use them; only the validation scenarios do.

### Added 26 Dec ~01:45 UTC (from PR 717's work)
- OS_Desk and OS_Hall (a process turn that calls a member with outputs): the composer finds only 1 state, while TLC
  and today's #check find the whole graph. So CompositionSide would say "held" about states it never saw. #check
  can't switch until the composer handles this shape or refuses it by name. Owner: "Run every model on one machine",
  after 717 lands. Add both shapes to the comparison.
