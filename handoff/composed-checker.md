# Handoff: the composed Checker (26 Dec 2026, ~10:00 UTC)

## Current state
- **Branch:** `claude/composed-checker`, head **`838c700f7`**, draft **PR 672**, base
  `claude/links-generated-1798115914` (head `913b874cb`, the shared line; 137 commits ahead of it). Everything is
  committed and pushed. Nothing is uncommitted.
- **Stacked PRs, all merged into `claude/composed-checker`:** PR 696 refinement claims (head 6fdd0f418), PR 711 speed
  + recheck fixes + `_applyBeyondCheckedSizes` (head 5d60da6ca), PR 718 fairness marks on the author's struct (head
  838c700f7, merged by fast-forward). Their branches (`claude/project-thread-if4ssk-refinement`, `-speed`,
  `-fairness`) are spent; work goes on `claude/composed-checker` or a new branch stacked on it.
- **In the middle of (unfinished, UNVERIFIED):** commit `2688feb3d` on `claude/project-thread-if4ssk-fairness`
  (one commit on top of 838c700f7; NOT on `claude/composed-checker`; PR 718 is already merged, so no open PR carries
  it). It adds `CompositionSide.single` (CompositionSide.swift), which opens a single model at its one start (the
  author's struct from `_HeldRunning._heldLoaded`, inputs = the machine's `actionCandidates()` filtered by
  `LiveMachine._isInput`), and makes `STRUCTSIDE=1` in Scratch/Composed/Reports.swift fall back to it. It has not
  been compiled or run. Next: `SWIFTTLA_UPSTREAM_EXAMPLES=1 swift build --product composed-scratch`, then
  `ulimit -s unlimited; STRUCTSIDE=1 BUDGET=5000 PORTS=all SWIFTTLA_UPSTREAM_EXAMPLES=1 .build/debug/composed-scratch`;
  every port the composer reads must match the machine side (verdict, states, edges, violated, trace length). If
  it holds, merge it into `claude/composed-checker`; if not, drop it.
- Nothing else exists only on the container: everything else is pushed.
- **What it is:** the checker written as composed SwiftTLA models: `Checker` holds `Explore` (ExplorationControl +
  ArrivalReview), `PathSearch`, `Replay` and `TemporalCheck`. Sources: `Sources/EngineModels/`. Generated code:
  `Sources/SwiftTLA/Engine/` (never edit by hand; see Build). Outer edge: `ComposedCheck<Side>`
  (`Sources/SwiftTLA/Checker/ComposedCheck.swift`), one loop that drives the Checker's struct in place and asks a
  `ComposedSide` about the model. Two sides:
  - `CompositionSide` (`Checker/Links/CompositionSide.swift`): the target. Reads the author's structs through
    `LinkedComposition` (`Checker/Links/LinkedComposition.swift`). No system machine.
  - `MachineSide` (`Checker/ComposedMachineSide.swift`): scaffolding. Reads the generated `StateMachine`; still the
    only side with views, freeze, refinement, several starts. Delete it when nothing needs it.
- `#check` does NOT call the composed Checker yet. `Sources/Testing/ComposedCheckReport.swift` builds `#check`'s
  `CheckReport` from a MachineSide run (`composedCheckReport`, package `_runComposedCheckInChild`).

## Fairness on CompositionSide (done 26 Dec)
- Each model gets `_LinkedComposable._linkedFairness: [_LinkedFairness<Self>]?` (`Checker/Links/LinkedFairness.swift`).
  Nil = marks not written; then every temporal claim of the composition is `.unavailable`, never judged unfairly.
- Written by one emitter, `SwiftBackend.linkedFairness` / `fairnessConditions`
  (`Sources/Compiler/Backends/Swift/SwiftBackend+LinkedFairness.swift`), from the gate's resolved model, the same
  marks the TLA+ export writes: `.next` for `@Fair` on the model; one condition per process over all its steps
  (`WF(m_a \/ m_b)`); each input action's mark, `.each` per input value. Writes nil for `@Fairness` groups, `on:`
  projections, families, or a process whose steps are marked unevenly.
- Rule, exactly as the export (checked on T_L1_PNA.tla, T_OC_PNN.tla): the top's `.next` covers every move; a turn
  takes its member's process conditions; an outside input takes the top's action marks; a mailbox delivery takes ONE
  weak condition per box (`LinkedFairnessCondition.delivery`); a member's own `@Fair` and input marks promise
  nothing inside a holder. Stutters neither take nor enable (TLC's `<<A>>_vars`).
- Holders: linked (`linkedHolderSource`) and owned (`ownedHolderFairness`, SwiftBackend+System.swift) read their own
  marks from `Gate.check(own.view)` (the gate can't read a holder whole at macro time). Owned box 0 = own part, whose
  inside steps are exactly its process turns. Members by box (`_ownedMemberFairness` overloads, one helper
  `_LinkedFairness.owned`): single model by turn number; nested holder by the wrapped turn (`inner`) or by number in
  the member's `_fixedTurns`; copies keep each copy apart (`\A copyID : WF(ms_finish(copyID))`). Copies that hold
  members of their own: nil (undecided).

## Tested, and how
- **Shape tests** (`Tests/CompositionShapeTests/AuthorModelCheckTests.swift`, 5 tests, all pass at 838c700f7): 30
  shapes (linked, owned, nested, 4 with copies) decide `settles` and hold, graph = composer = today's #check = TLC
  golden (`Tests/Fixtures/CompositionShapes/*.graph`); 13 broken invariant twins break with today's trace length; 3
  unfair-member twins (`UnfairMemberFixtures.swift`) break `settles` in the Checker, today's #check and TLC; 10 shapes
  the composer can't read are refused. Run: `swift build --target CompositionShapeTests` (15-30 min after a library
  change), then the runner below with `--filter AuthorModelCheckTests`.
- **Random fairness graphs:** 300 random graphs x 4 temporal claims = 1,200 of 1,200 the same as TLC; planted
  strong-read-as-weak, stutter-takes, stutter-enables all caught. Files: project folder `fairness/random/`
  (gen.py, tlc.sh, README.md), model `Scratch/Composed/RandomFairness.swift` (`RANDOMFAIR=<dir>`).
- **Whole Checker on every small graph:** `swift build --product composed-scratch && SELFCHECK=1 SIZE=2
  .build/debug/composed-scratch`: size 1 = 32 inputs/300 states, size 2 = 4,096 inputs/94,992 states, every claim
  holds. Leaves out parallel edges, action names, views, freezes, constraints, temporal claims.
- **Side by side with today's checker** (MachineSide, 25 Dec): `SWIFTTLA_UPSTREAM_EXAMPLES=1 swift build --product
  composed-scratch`, then `ulimit -s unlimited; BUDGET=5000 STRICT=1 VERBOSE=1 DIRECT=1 PORTS=all SKIPPED=1 stdbuf -oL
  .build/debug/composed-scratch` (`AFTER=<port-id>` resumes). 360 scenarios: 0 show a wrong side; differences were
  refinement (now done in 696) and composed deciding more. `REPORTS=1` prints today's #check report beside the
  composed one; `STRUCTSIDE=1` runs both sides on every model the composer reads (it returns before REPORTS when
  both are set, and STRICT takes over both: run each alone).
- **Reports on 838c700f7** (26 Dec, debug, `ulimit -s unlimited; REPORTS=1 BUDGET=5000 PORTS=all
  SWIFTTLA_UPSTREAM_EXAMPLES=1 .build/debug/composed-scratch`, ~45 min; log: project folder
  `handoff/ports-compare-838c700f7/reports.log`): 214 scenarios: 158 the same, 28 composed decides more, 27 differ,
  1 unavailable (UnselectedPredicateModel/graphOnly: its claim traps). No claim verdict differs. The 27: 22 are
  value swaps (today searches with swaps, the composed Checker without: item 8), 4 miss today's note "a #choose had
  more than one value ... follows the order of the values" (bounded-btree, simplifiedfastpaxos symmetricSafety,
  two more), 1 is the composed Checker printing a lasso trace today leaves out (specification-refinement-bad).
- **STRUCTSIDE on the ports reads none of them** (395 "not read by the composer"): only `SystemMachine` (models with
  members) conforms to `_CompositionChecked` (CompositionSide.swift:129). Single models need an opener before the
  ports can be compared on CompositionSide (item 9).

## Speed
- callgrind, release, ComposedGrid (`SPREAD=1 ONLY=ComposedGrid REPS=1 SIDE=composed DIRECT=1 valgrind
  --tool=callgrind <release composed-scratch>`): composed **2.86e9** instructions vs today **2.35e9** (after PR 711).
  Rest is mostly the generated engine steps (Checker `_apply` 29% inclusive, `_take` 22%). Target: equal.

## Ordered list before #check can switch (each item: what CompositionSide lacks)
1. **OS_Desk, OS_Hall** (a process turn that calls a member with outputs): the composer finds 1 state; TLC and
   today's #check find the whole graph. Must be handled or refused by name. Owner: "Run every model on one machine",
   after PR 717. Add both to the comparison.
2. **Members the composer can't read**: 10 shapes that await or both say and send (`AuthorModelCheckTests.unread`).
3. **Owned holders' key and formal record** still go through `_OwnedHolding`; **inputs** are listed through the
   system machine (`inputCandidates`, `_systemModel`): the macro should write a static list.
4. **Several starts** (`#anyOf`): `LinkedComposition` has one initial state.
5. **Refinement claims** (`_visitRefinements`) and `@Temporal` / per-id temporal claims are not on the protocol.
6. **Fairness gaps** (undecided, never wrong): `@Fairness` groups, `on:` projections, families, unevenly marked
   processes, copies that hold members.
7. **Report text**: trace fields come from the machine's `describeFieldsForReport`; `CompositionSide.fields(of:)`
   gives the export's record. Report dents: no swaps, linked reduction, recovery, linked witness replay,
   `violatedId`, TraceLog.
8. **Value swaps (symmetry) on the composed Checker**, required before the switch (coordinator's decision, 26 Dec
   10:07 UTC, reported to the owner): #check has them today and reduction is a core job. Owner: nobody yet. Needs: the
   composed Checker to store and compare states by a canonical swapped form (today: `ValueSymmetryGroup.canonical`
   over the formal projection, `MachineValidator.symmetricSearch`), on CompositionSide too, with only claims every
   swap leaves unchanged. Measured case: 2-filling deli, 197,056 states with swaps against 393,992 without.
   Views and freeze: only validation scenarios use them, through MachineSide.
9. Ports comparison on CompositionSide: give single models a `_CompositionChecked` opener (today only
   `SystemMachine` has one), then STRUCTSIDE=1 PORTS=all plus OS_Desk/OS_Hall: 0 wrong sides. Report text: carry
   today's `#choose` order note (4 scenarios).
10. Speed equal to today's; then point `#check` at `ComposedCheck(CompositionSide(...))`, an outside soundness
    review ("Prove our checks are sound"), delete MachineSide and today's checker. When branch
    `claude/project-thread-2pr0l5-composed-checker-own` (ceee2fca) merges, delete its `LinkedCheck.swift` loop and
    point its `ComposedCheckChild.swift` at `ComposedCheck(CompositionSide(...))`.

## Owed to "Prove our checks are sound"
- Its planted mistake "a delivery without the receiver's guard": a refused delivery is already a finding
  (`NoUnacceptedMessage`), so the guard that matters is room-first (`roomy` in `LinkedComposition.moves`). Needs a
  shape where a delivery waits for room inside a fair loop. Not built.
- Random marks per member and action against TLC on the export (the random harness covers single models only).
- TLC on the whole Checker: TLC stalls after 161 states (the harness's `answer` step exports as a 1.7 MB
  expression). Files: project folder `engine-composition/self-check/checker-whole/`.

## Build and traps
- `export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH`. "Corrupted JSON" lines in build logs are
  harmless.
- Engine: `scripts/generate-engine-machines.sh` (~20 min, must end "fixed point"), then the gate `swift build
  --target SwiftTLAEngineModels`. Don't edit Sources while the script runs (it rebuilds midway). Bootstrap when a
  library symbol the generated files use is removed or renamed: sed-patch the generated files so the library
  compiles, then run the script.
- Every library change rebuilds SwiftTLAEngineModels (10-15 min). One build at a time on 4 cores. Foreground
  commands time out at 10 min: run builds with `nohup ... &` and poll a log.
- Runner for one test target (exit tests fail under it): `main.swift` =
  `import Foundation; import Testing; guard dlopen(CommandLine.arguments[1], RTLD_NOW | RTLD_GLOBAL) != nil else {
  exit(1) }; await Testing.__swiftPMEntryPoint() as Never`, built once with `swiftc`; run
  `runner .build/out/Products/Debug-linux-x86_64/CompositionShapeTests.so --filter AuthorModelCheckTests`.
- Today's #check per claim: read `CheckReport.propertyResults[...].observed`; `outcome` is `exhausted` even when a
  temporal claim is violated.
- Export one shape to TLA+: `.build/out/Products/Release-linux-x86_64/swifttla-export --output out [--copies ms=2]
  M.swift T.swift` (strip `import` lines). TLC jar: project folder `soundness/tools/tla2tools.jar`.
- SwiftLint hook stays on (lines <= 150). No force-push. Commit as RoyalPineapple
  (219578+RoyalPineapple@users.noreply.github.com).
- The model language refuses `??`, `removeAll`, nested enum patterns in `case`, `return` in handlers, member output
  types as state. A gate-checked model can't call another model's statics.
