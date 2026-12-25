# Handoff: owned copies that hold members, and generic models

## 1. Generic models (`@TLAModel` structs with type parameters)
- Branch `claude/project-thread-a8vmva`, head `8249d6b`, PR 690 (draft; base `claude/project-thread-hvng2x`).
- Done: `Mailbox<Message>`, `Driver<Model>`, holding `@Owned var m = Mailbox<Dish>(...)`, TLA+ export with a CONSTANT.
- Tested: `swift build --build-tests` passes. `GenericModelTests` pass 4 of 4. TLC counts equal the hand counts (Mailbox 1/3/15 states for capacity 0/1/3; OrderDesk 105).
- Not done: an outside soundness review before merge (project rule: nothing that changes what a check claims merges without one).

## 2. Gate reads copies that hold members (done, landed on the shapes branch)
- Commits `61ea77e` (owned members) and `c0cdecc` (linked members, links given at insert `ms[id] = M(svc: \Self.$svc)`) are on `claude/project-thread-o53tkt-shapes`.
- The gate accepts 195 of 195 composition shapes. Every TLC graph is in `Tests/Fixtures/CompositionShapes`.

## 3. Owned copies given links in the runtime: merge IN PROGRESS
- Head `96b5077511` (merge `b48e24f` plus fixes). Not pushed, so it is not on any branch. "Merge the open pull requests" takes it onto the shapes line. It is in the bundle `copies-hold-members/owned-copies-merge.bundle` (project files). It needs `66c82c9` (the shapes head):
  `git fetch origin claude/project-thread-o53tkt-shapes && git fetch <bundle> HEAD:owned-copies-merge`
- It is `57296af` (`claude/project-thread-6vefh7-copies-linked-members`, final) merged into shapes `07d1594`, then shapes `66c82c9` merged on top.
- How the conflicts were settled:
  - Kept from the shapes line: nested owned members (`inner`/`drain` in `LinkedComposable.swift`), the busy-receiver guard in `LinkedComposition.swift`, the naming of a holder's own turn, and `LinkedMember.box(of:)`.
  - Ported from theirs: `_LinkWiring.owned` for copies now calls `LinkedComposition.ownedCopies` (`LinkedCopyNumbering.swift`). `LinkedOwnedLinks.door` takes `(_AuthoredRequest, Holder)`.
  - Dropped: their `OwnedCopyBuilds` visitor. The copies' bindings come from `Gate.linkedConstructors`.
  - `WiredSystemSyntax.holdsOnlyLinked` now accepts any owned member.
  - Deleted: `Tests/Fixtures/CompositionShapesFromGate` and the sibling comparison. Their graphs equal the held ones once record fields are in the same order.
- Tested at `07d1594`: the SwiftTLA library and CheckFixtures compile, and the engines are at a fixed point (`scripts/generate-engine-machines.sh`).
- NOT tested: at `b48e24f`, CompositionShapeTests does not compile. About 23 shape files fail (list in `copies-hold-members/owned-copies-merge-build-failures.txt`) with "'subscript(dynamicMember:)' is unavailable: The macro cannot judge this model alone". No shape has been run against TLC yet.

The error, quoted in full (from T_LC_PNA.swift; T_OC_NLN and others are the same):
```
macro expansion @TLAModel:1535:5: error: 'subscript(dynamicMember:)' is unavailable: The macro cannot judge this model alone: it holds members or uses a type from another file.
Add `plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]` to this target, so the gate reads the whole module.
```
Files that failed: Shapes/T_LC_PLS Shapes/T_LC_PNA Shapes/T_LC_PNN Shapes/T_LC_PNS Shapes/T_LC_POA Shapes/T_LC_PON Shapes/T_LC_POS Shapes/T_O Shapes/T_OC_NLN (plus others: 23 files in all; the build log stops listing them).
CAUSE FOUND (09:05 UTC): this was my local build, not the merge. My edited `Package.swift` came from the older shapes head, which still listed `Refused` and had no gate plugin on CompositionShapeTests. Rebuilding with the current `Package.swift` (only the line ~257 edit).

Progress at 09:55 UTC: the shape tests build. First run of OneModelProtocolTests: WL_OC_PNN and WL_OC_PON are at 21/27 (TLC 22/31), as expected while the busy guard stays. T_OC_PLA crashed in `LinkedCopyNumbering.ownedCopies` ("A message is said on its own link"): a copy's awaited request was not routed. Fixed in the head commit; rerun pending.

RESULTS at 96b5077 (10:40 UTC), OneModelProtocolTests: 20 of the 27 owned-copy shapes there equal TLC. 7 differ (Swift vs TLC states/edges):
- WL_OC_PNN 21/27 vs 22/31, WL_OC_PON 21/27 vs 22/31: expected while the busy-receiver guard stays (the other line matched them only without it).
- WL_OC_PLN 46/73 vs 46/75, WL_OC_PLS 155/347 vs 155/351: edges missing, probably the same busy guard (WL only).
- T_OC_PLA 110/196 vs 169/398, WO_OC_PLA the same, WL_OC_PLA 155/283 vs 235/567: states missing. The other line matched all three, so the merge lost something on the path where a copy's process awaits an answer. Suspects: the merged send count in SwiftBackend+System (`call != nil || sendsNothing ? quiet : mostAnyTurn`), or `_turnSaid` checking `turn.member` before `turn.inner`.

## Next step
1. Get the full diagnostic for one failing shape. Set `SWIFTTLA_PARITY_TESTS_ONLY=1` and edit `Package.swift` line ~256 locally to keep `CompositionShapeTests` and `SwiftTLAGateTests`. Do not commit that edit. Then:
   `swift build --build-tests 2>&1 | grep -B30 "T_LC_PNN.swift"`
2. Suspects: the `holdsOnlyLinked` change (compare with both parents), and the hunk merged from `66c82c9` in `SwiftBackend+System.swift`: `_takesMemberTurns` now sits in the `holdsOnlyOwned` block, and so does the `holdsOnlyLinked` block.
3. Run `.build/debug/CompositionShapeTests-test-runner --testing-library swift-testing --filter OneModelProtocolTests`. The expected result is all OC shapes equal to TLC, except WL_OC_PNN and WL_OC_PON at 21/27 states/edges while the busy guard stays.
4. Then hand the result to whoever integrates the shapes branch.

## Traps
- `SWIFTTLA_PARITY_TESTS_ONLY=1` removes every test target except SwiftTLAParityTests unless you edit `Package.swift`. Otherwise an old test runner silently stays in place.
- TLC prints record fields in the order the names first appear in the text. Compare graphs with record fields sorted, or by isomorphism as `ShapeGraph` does.
- A full `swift build --build-tests` takes 60+ minutes on 4 cores (SwiftTLATests is the slow target).
- Never bring back undo or rollback (project rule: checks before writes).
