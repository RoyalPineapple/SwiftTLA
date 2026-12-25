# Handoff: the composed Checker (25 Dec 2026)

**Branch:** `claude/composed-checker`, head `de511e99`, draft PR 672. Everything is committed and pushed.

**What it is:** the checker written as composed SwiftTLA models: `Checker` holds `Explore` (ExplorationControl + ArrivalReview), `PathSearch`, `Replay` and `TemporalCheck`. The sources are in `Sources/EngineModels/`, and the generated code is in `Sources/SwiftTLA/Engine/`. Never edit the generated files by hand: run `scripts/generate-engine-machines.sh` (about 20 min; it must end with "fixed point"). The outer edge that answers the Checker's questions from an author's model is `ComposedRun` in `Scratch/Composed/body.swift`. It is scratch code that becomes the loop behind `#check` (see "Support owners with their own process", type `LinkedCheck`).

Setup: `export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH` (or any Swift 6.4). Add `SWIFTTLA_UPSTREAM_EXAMPLES=1` to build the upstream ports.

## Tested, and how
- **Whole Checker on every small graph:** `swift build --product composed-scratch && SELFCHECK=1 SIZE=2 .build/debug/composed-scratch`. Size 1: 32 inputs, 300 states. Size 2: 4,096 inputs, 94,992 states (about 20 min in debug). Every claim holds. The harness (`Scratch/Composed/CheckerSelfCheck.swift`) leaves out parallel edges, action names, views, freezes, constraints and temporal claims. Its liveness claim `answers` is not run in Swift.
- **Side by side with today's checker** (claim by claim, views/fairness/temporal included): `SWIFTTLA_UPSTREAM_EXAMPLES=1 swift build --product composed-scratch`, then `ulimit -s unlimited; BUDGET=5000 STRICT=1 VERBOSE=1 DIRECT=1 PORTS=all SKIPPED=1 stdbuf -oL .build/debug/composed-scratch`. `AFTER=<port-id>` resumes after a port. Result for 360 scenarios: 217 match exactly, 30 composed decides more, 74 both leave a claim undecided (the 5,000 budget), 39 differ. Of the 39, 36 are refinement claims (below), 2 were print order (fixed), and 1 is composed deciding a liveness claim that today leaves open. None shows a wrong side.
- **Speed (callgrind, release, ComposedGrid):** composed 4.75e9 instructions vs today 2.37e9. About 60% is the edge's turn polling (a Checker copy per poll, a runtime key path, the turn array); a fix is on `claude/project-thread-if4ssk-refinement` (DirectDrive). After it (PR 711 head 75c6d929a): 4.22e9 vs 2.35e9. The rest is mostly the generated engine steps: Checker `_apply` is 29% inclusive and `_take` is 22%. Rerun with `SPREAD=1 ONLY=ComposedGrid REPS=1 SIDE=composed DIRECT=1 valgrind --tool=callgrind <release binary>`. PR 711 also carries `_applyBeyondCheckedSizes` (Runtime/Links/BeyondCheckedSizes.swift). Its review is still owed: can a public app reach it, and does any holder-sent value escape every check?

## Not tested
- TLC on the whole Checker. The export works, but TLC stalls after 161 states because the harness's `answer` step exports as a 1.7 MB expression (owned calls are inlined with all their handlers). Files: project files `engine-composition/self-check/checker-whole/`.
- 3-state graphs, runs at full budgets, models that exist only in test targets, and random-run (simulation) checks.

## Missing before it can replace today's checker
1. Refinement claims: PR 696 (`claude/project-thread-if4ssk-refinement`), 36 scenarios.
2. `TemporalCheck.reach` recurses once per graph state: stack overflow at about 50,000 states and O(n²) below that. ewd998, mc-internal-memory, chang-roberts and readers-writers/UnfairTwoActors don't finish. The fix is to stop when a round adds nothing, or to loop.
3. The edge's entry for inputs beyond the checked sizes (`_applyBeyondCheckedSizes`, package only). The runtime on the split line refuses an input outside `@In`. Engine `@In` lists are checking samples only; don't widen them.
4. TLC export size (above), then TLC on the 1- and 2-state graphs.
5. Speed equal to today's; random runs; the edge moved into the library behind `#check`; today's checker deleted.

## Next step
Merge PR 696's branch into `claude/composed-checker`. For generated engine files, take one side, then run `scripts/generate-engine-machines.sh`. Then rerun the side-by-side command above with `BUDGET=2000000` in release (`-c release`, `.build/release/...`) on Linux, and expect 0 differences.

## Traps
- `git stash` in that worktree has an old stash from 851dc9ed; don't pop it.
- A turn that ends idle restarts the container and kills background jobs; run long jobs with `nohup` and poll.
- Output to a file is buffered: use `stdbuf -oL`.
- The model language refuses `??`, `removeAll`, nested enum patterns in `case`, `return` in handlers, and member output types as state.
- The comparison compares trace states by hash, because equal sets can print in different orders.
