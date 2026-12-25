# Handoff: apps stay within the check, and asserts in place (25 Dec 2026)

Rule being enforced: a running app may only take steps its `#check` also takes (the checker may take more).

## 1. Assert work: branch `claude/project-thread-v42a2q`, head 4731d184 (PR 689 was closed unmerged on 25 Dec 10:55 UTC; the branch keeps the work)
- Base line: `claude/project-thread-hvng2x` (merged in up to shared 2ed36a4 at 1690e2a).
- What it does: `assert` is a `ModelDefinition` member. Under a check it records the failure (`_AuthoredAssertions`,
  `.assertionFailed`); in an app (`_AuthoredAssertions.live`) a false assert traps. isEnabled answers in place.
- Release-only compiler crash (Swift 6.4.2, StackNesting) is avoided by `@inline(never)` on the `said:effects:`
  overload of `_forEachAuthoredSuccessor` in `Sources/SwiftTLA/Runtime/AuthoredStep.swift`. Keep it.
- Last review (soundness/review-689/RECHECK-1690e2a.md) BLOCKED: an `assert` declared in an extension hid the
  model's own. Fixed in 9b039a94: `Sources/GateCore/ClosedWorld.swift` refuses any `assert` method or property in
  any extension (3 new cases in `Tests/GateTests/GateTests.swift`, `aFileThatRedefinesAStandardWordIsRefused`).
  The reviewer's cases z3, z5, z6 are now refused by `swifttla-export`. Recheck of 9b039a94 found six more spellings
  (soundness/review-9b039a94/cases); the next commit refuses any declaration, binding or parameter named `assert`
  outside a model's own body (`HidingAssert` visitor in ClosedWorld.swift, 10 cases). All 12 review cases v0-v11 are
  refused; SwiftTLAGateTests 574/574 pass. 4731d184 also refuses a backticked `assert` inside a model's own
  body (the call-site rule looks names up as written); review cases-a95307a4 b1-b8 refused, ok1-ok4 accepted.
- Tested: SwiftTLAGateTests (new cases pass). Not tested: full suite on 9b039a94, release build, TLC rerun.
- Known failures in SwiftTLAGateTests not caused by 9b039a94 (seen on this branch): ProcessGateTests
  Mutex/Handshake export comparison, and 3 tests that read `Demo/ApplePlatformDemo/...` files missing on Linux.
- Recheck of 4731d184: PASS (soundness/review-9b039a94/RECHECK-4731d184.md). NEXT: run the full CI suite; then the owner of
  the shared line takes it. Not guarded yet: the macro alone (without the gate plugin) still accepts `Swift.assert`.

## 2. App-run fix for holders: commit edb34ecd (parent d870a6e4 on `claude/actor-picks`), not yet on a pushed branch
- Bug: `SystemMachine._liveRunOnModel` (`Sources/SwiftTLA/Checker/SystemMachine+RunOnModel.swift`) ran a holder of
  only owned members on its struct even when an owned member holds `@Linked` copies or members (WO_LC_NNN,
  WO_O1_NNS, WO_L1_NON). Their sends had no actor and trapped "Send the action to the machine" (AuthoredStep.swift).
- Fix: also require `Spec.members.allSatisfy { !$0.isLinked && $0.copyRoles.isEmpty && $0.linkedRunners.isEmpty }`.
- Files: project files `runs-within-check/holders-links-app/` (patch, and bundle with branch `holders-links-fix`).
  Apply: `git fetch <bundle> holders-links-fix && git cherry-pick edb34ecd` onto `claude/actor-picks`.
- Tested (Linux debug, with b2318890 merged): whole CompositionShapeTests green. RunsStayInCheck: 113 shapes (every
  shape with no gap = every shape matching its TLC graph on that branch) + 6 single models, all app runs are paths
  of the check, none skipped; planted lost-update runtime caught on 113/113.
- NEXT: get edb34ecd onto `claude/actor-picks`; when a gap closes in `scripts/composition-shapes.py`, the shape joins
  RunsStayInCheck automatically (`compiledShapes.filter { $0.gap == nil }`).

## How to run (Linux, Swift 6.4.3)
    swift build --build-tests --configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors
    .build/out/Products/Debug-linux-x86_64/CompositionShapeTests-test-runner --testing-library swift-testing --filter RunsStayInCheck
    .build/out/Products/Debug-linux-x86_64/SwiftTLAGateTests-test-runner --testing-library swift-testing
More seeds: `SWIFTTLA_RUN_SEEDS=500`.

## Traps
- Always build with the same flags; dropping `-warnings-as-errors` forces a full rebuild (~35-45 min debug).
- A killed or hung `swift build` can leave a stale test runner: kill it and rebuild before trusting results.
- To build faster you can drop test targets from Package.swift locally; restore it before committing.
- Never hand-edit generated engines (`scripts/generate-engine-machines.sh`); no `@unchecked Sendable`.
- swiftlint pre-commit: lines over 150 characters in Sources fail.
