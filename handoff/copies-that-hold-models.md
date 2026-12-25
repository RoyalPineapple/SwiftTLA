# Handoff: copies that hold other models (25 Dec)

Everything below is pushed. The base is the shared line `claude/project-thread-o53tkt-shapes` ("shapes branch").

## Branches

| Branch | Head | What | State |
|---|---|---|---|
| `claude/project-thread-6vefh7-copies-linked-members` | 57296afc | Owned copies whose member holds a linked member (OC x NLN/NLS/PLN/PLS/PLA, 15 shapes) run in place on `_LinkedModel` | All 15 equal TLC. Being merged into the shapes branch by its owner. Don't merge it again. |
| `claude/project-thread-6vefh7-copies-mixed` | d1e6bf02 | OC x NNS/PNS/NOS/POS, owned copies given a link at insert | Matches hand counts (`handcount-shapes.py`). **Not to merge**: the shapes branch uses its own link-at-insert route (8a16cfe), which also does PNA/POA. Reference only. |
| `claude/project-thread-6vefh7-receive-guard` | 2a9cdfa8b | Export fix F1 (below) + shape T_LC_Uneven | Passes on Linux with pinned TLC. Awaiting soundness recheck, then merge. |
| `claude/project-thread-6vefh7-owned-removal` | a199d0ec5 | F3: two shapes that remove an owned copy given a link. Includes the receive-guard branch merged onto shapes 66c82c9e5 | Tests written, **not run**, no TLC graphs yet, no fix yet. |
| `claude/project-thread-6vefh7-test-runs` | cf0ac8fc2 | 16 old-machine test files moved to `ModelRun` | Already merged into `claude/project-thread-n0v5t2-test-runs` (draft PR 709). Nothing left here. |

## F1: one room guard per message (receive-guard)
- Bug: `Sources/GateCore/ModelReader.swift`, the `admitted` block. The export put one room-first guard, for the most sends of any message, in front of a whole `*_receive` step. So TLC refused a message whose action sends nothing while the target queue was full, and the app took steps outside TLC's graph.
- Fix (c12d48d7c): `receiveChains` records each receive step's branch depth (the member's action count minus 1), and `branchWaits` puts `roomWaits` inside each message branch. A member with one action keeps the guard in front.
- Tests: `Tests/CompositionShapeTests/UnevenSends.swift` + `UnevenSendsTests` (composer graph == TLC, strict; recorded app runs inside `#check`). TLC graph: `Tests/Fixtures/LinkedCopies/T_LC_Uneven.graph`, checked by GateTests `LinkedCopiesTLCTests`. `CopyReplacementRefusalTests` now expects owned copies with a linked service to be **accepted**.
- Four held graphs were re-recorded (T_LC_PLA, WL_LC_PLA, WL_OC_PLA, WO_LC_PLA). They have the same states and edges, and only the field order of the caller record changed in TLC's text.
- **Recheck at 2a9cdfa8b: BLOCK (MEDIUM)**, see project files `soundness/review-copies-hold-members/RECHECK-2a9cdfa8b.md`. The fix is right for the holder's own inbox, but two other delivery kinds still get the whole-step guard: a delivery carried up from a member's own linked member (ModelReader.swift ~:1413) and `answer()` (~:1575). Only the own-inbox takes are marked in `receiveChains` (~:1529). The rule: every delivery kind waits per message, and each message waits for the most its own handler can send over its branches. Repros GOwnHold, GLinkHold and GHandler are in that report. Next: generalize `receiveChains` to every take that dispatches by message, and add those three as tests.
- Trap: another change to the export's idle guard and NoUnacceptedMessage (9af3d449) lands first and touches the `ownTakes` loop next to `receiveChains`. Rebase onto the shapes head and keep both.

## F3: removing an owned copy given a link (owned-removal), the next step
- Finding: owned copies given a link at insertion and later removed (`ms[id] = nil`). The gate accepts this and TLC handles it, but the old system machine throws `memberMismatch`. Fix it on the **new path only** (the composer and in-place `_OwnedHolding`), and leave the system machine alone.
- Shapes in `Tests/CompositionShapeTests/OwnedRemoval.swift`: `T_OC_CloseNNS` (M_NNS, ping may wait in svc's inbox) and `T_OC_ClosePNA` (M_PNA, an awaited `svc.ask()` answer must be retired). `close(_ id:)` removes, and a closed id is not reused.
- Next, on Linux with TLC (`FINITE_GRAPH_TOOL_ROOT` set; CI flags `--configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors`):
  1. `COMPOSITION_SHAPES_RECORD=1 swift test --filter LinkedCopiesTLCTests` records `Tests/Fixtures/LinkedCopies/T_OC_Close{NNS,PNA}.graph`. If the gate refuses one, that refusal is the finding.
  2. `swift test --filter OwnedRemovalTests`: the composer must equal TLC with 0 fallbacks. Fix where it fails, likely in removal handling in `Sources/SwiftTLA/Runtime/Links/OwnedHolding.swift` or the generator `Sources/Compiler/Backends/Swift/SwiftBackend+System.swift`.
- Not covered: the app side for these shapes. No generic runner puts a generated holder plus its linked members on actors yet (`LinkedActor` wiring is hand-written per test). Add the app comparison when that runner exists.

## Other open items
- WL_OC_PNN/PON: 21/27 against TLC's 22/31. The cause is the export dropping the member's idle guard when it inlines `p_receive`. It's being fixed in the export (idle-guard change above), and the busy guard stays.
- The engine is not regenerated on these branches. Regenerate with `scripts/generate-engine-machines.sh` if a merge touches engine models.
- Builds in a 4-core container take 30 to 120 minutes. Test one target with `swift build --target <Target>`.
