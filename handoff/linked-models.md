# Handoff: linked models (idle guard, kept locals)

Updated 2026-12-25 09:05 UTC. Swift 6.4.3 (`/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin`). TLC tools: `FINITE_GRAPH_TOOL_ROOT` (java + bridge.jar + stock tla2tools.jar).

## 1. Idle guard (needed by the second merge; do this first)
Branch `claude/links-generated-candidate-idle-shapes` = `04dd7baf`, on the shapes branch `claude/project-thread-o53tkt-shapes` at `7372acea`.
- `3bfea1a2` export: a linked member's `p_receive` is guarded by its owned members' idle guard (`~ENABLED owned turn`), as the member's own export guards its actions. Re-recorded graphs: WL_O1_PLA 19/27, WL_O1_PNA 13/17, WL_O1_POA 13/17, WL_OC_PNN 21/27.
- `6cf43c81` WL_OC_PON graph 21/27 with the guard.
- `9af3d449` NoUnacceptedMessage false alarm fix: `CheckedModel.Model.Take.idle`; Export writes `q = <<>> \/ ~ENABLED idle \/ ENABLED take`. New test `Tests/GateTests/BusyMemberTLCTests.swift` (probe: `after` waits on `heard` → holds; `!heard`, `second` → violated). `04dd7baf` names the idle guard `<take>_idle` (inline it failed to parse). TLC by hand on the probe export: `heard` passes (7 states), `!heard`/`second` violate. Shapes WL_OC_PNN, WL_O1_PNA, WL_O1_PLA listed as gap `deliversToABusyMember` in `scripts/composition-shapes.py` (the old system machine still delivers to a busy member; it keeps that meaning until deleted).

Tested: reviewer ("Prove our checks are sound", soundness/review-export-idle/REPORT.md) passed the guard and graphs; our composer equals the guarded TLC graph edge for edge on all 5 shapes. NOT yet tested at 04dd7baf: build, the probe test, re-recording all graphs, CompositionShapeTests.

Next step (in a worktree at 04dd7baf; to save time strip Package.swift to the `SwiftTLAGateTests` and `CompositionShapeTests` test targets, do not commit that):
```
swift build --build-tests
FINITE_GRAPH_TOOL_ROOT=... swift test --skip-build --filter aBusyMemberHoldsAMessageBack
FINITE_GRAPH_TOOL_ROOT=... COMPOSITION_SHAPES_RECORD=1 swift test --skip-build --filter CompositionShapeTLC
git status Tests/Fixtures   # expect no change
swift test --skip-build --filter CompositionShapeTests
```
If green: hand to the shapes branch owner; soundness rechecks only 9af3d449. Then tell the author of F1 (room guard per receive branch, branch `claude/project-thread-6vefh7-receive-guard`) to rebase on it.
Trap: if `aBusyMemberHoldsAMessageBack` fails to read `Top`, check the gate diagnostics in the message first (the probe source is inline in the test). Copies: the idle antecedent is refused for a take with an address (`ExportDefect`); the gate refuses linked copies that hold members, so that path is dead today.
Trap: a recording at an old head deletes graphs the gate refuses there; compare `git status Tests/Fixtures` before committing.

## 2. Kept locals (after 1)
Branch `claude/links-generated-candidate-kept-locals` = `994ea84a`, on the shared line `claude/project-thread-hvng2x` at `96514f79`.
- A process's kept values live on the struct as `_swiftTLAKept_<name>` (machine representation); `SwiftEmitter.keptFields`, `keptArguments`, `InPlaceTurn.keeps`.
- `loadsFromStruct` (WiredSystemSyntax.swift) accepts `.carried` fields that are exactly the one process's locals (no waiting flag, forwarded result, frames or family).
- `ad84d825` `_heldFields` reads a kept value from its property (it read it as the outputs before).
- `994ea84a` (from the service-boundary work) takes a service call's turn on the struct, keeping its reply. Models: `NarrowedReply`, `ServicePayment`, `FailingPayment` in Tests/CheckFixtures.

Tested: `swift build --target CheckFixtures` builds. NOT yet: full test build and `swift test --filter Service`. Graphs are unchanged by design (a dead kept value stays in state, as PlusCal keeps it; resetting it was dropped because it would change Bakery/Boulanger's published counts).
Follow-up `bcf0da03` (branch `claude/links-generated-candidate-caught-service`, on `claude/held-step-delete-wip` 00071ba95, NOT built): a service request whose error a `catch` reads runs on the struct (`InPlaceTurn.catches`, FailingPayment).
Next step: `swift build --build-tests && swift test --skip-build --filter Service`; then hand 994ea84a for review; it lands with the app entry points (`claude/actor-picks`), which wants it to delete single models' `_heldStep`.

## 3. Other
- Build break on PR 704: model macros declared outside the library must list `_SaysOutputs, _LinkedModel, _LinkedComposable` in `@attached(extension, conformances:)`. Demo fixed (`9029c16d`); Infinite Deli chapters 2-4 fixed on `claude/links-generated-candidate-deli-macro` = `699ad4bd` (not built).
- Open: count finite output chains (OwnedOutputGraph) instead of `LinkSlots.uncountable` + the stop `.uncountableSends` (branch `claude/links-generated-candidate-awaits`, `ed74b79e`).
