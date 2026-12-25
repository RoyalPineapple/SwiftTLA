# Handoff: linked models (idle guard, kept locals)

Updated 2026-12-25 11:10 UTC. Swift 6.4.3 (`/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin`). TLC tools: `FINITE_GRAPH_TOOL_ROOT` (java + bridge.jar + stock tla2tools.jar).

## 1. Idle guard (needed by the second merge; do this first)
Branch `claude/links-generated-candidate-idle-shapes` = `52febd4f`, on the shapes branch `claude/project-thread-o53tkt-shapes` at `7372acea`.
- `3bfea1a2` export: a linked member's `p_receive` is guarded by its owned members' idle guard (`~ENABLED owned turn`), as the member's own export guards its actions. Graphs: WL_O1_PLA 19/27, WL_O1_PNA 13/17, WL_O1_POA 13/17, WL_OC_PNN 21/27; `6cf43c81` WL_OC_PON 21/27.
- `9af3d449` + `04dd7baf` NoUnacceptedMessage false alarm: `CheckedModel.Model.Take.idle`; Export defines `<take>_idle` and writes `q = <<>> \/ ~ENABLED q_takes_idle \/ ENABLED q_takes`. Test `Tests/GateTests/BusyMemberTLCTests.swift`.
- `9af3d449` + `52febd4f`: WL_OC_PNN, WL_O1_PNA, WL_O1_PLA, WL_O1_POA listed as gap `deliversToABusyMember` (`scripts/composition-shapes.py`, regenerate with `python3 scripts/composition-shapes.py`): the old system machine still delivers to a busy member until it is deleted.

Tested (at 04dd7baf, container, debug): build OK; `swift test --filter aBusyMemberHoldsAMessageBack` with TLC PASSES (heard holds; `!heard` and never are reported). Reviewer passed the guard + 5 graphs; our composer equals the guarded TLC graph edge for edge on all 5.
CompositionShapeTests at 04dd7baf: 39 compiledShape failures; WL_O1_POA was one (fixed by 52febd4f, not rerun). The other 38 (AW_* `memberMismatch`, *_LC_* `copiesNotBuilt`, T/WL/WO_OC_PNA/POA) look unrelated to this change; compare with a run at 7372acea before blaming it.
NOT done: TLC re-record. `CompositionShapeTLCTests` fails at 7372acea itself: it reads `Tests/CompositionShapeTests/Refused`, which no longer exists. Fix that test (or restore the folder), then:
```
FINITE_GRAPH_TOOL_ROOT=<tools> COMPOSITION_SHAPES_RECORD=1 swift test --skip-build --filter CompositionShapeTLC
git status Tests/Fixtures   # expect no change
swift test --skip-build --filter CompositionShapeTests
```
Then hand to the shapes branch owner; soundness rechecks only 9af3d449/04dd7baf; tell the F1 author (`claude/project-thread-6vefh7-receive-guard`) to rebase on it.
Traps: build only the two test targets by stripping Package.swift locally (do not commit it); a full test build takes over an hour in a 4-core container. The idle antecedent throws `ExportDefect` for a take with an address (copies); the gate refuses linked copies that hold members, so that path is dead today.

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
