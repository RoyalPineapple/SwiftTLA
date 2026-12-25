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
- Head `96b5077511` (merge `b48e24f` plus fixes). Pushed as branch `claude/project-thread-o53tkt-owned-copies-wip` (kept off the shapes line until the 7 shapes below match TLC). It is in the bundle `copies-hold-members/owned-copies-merge.bundle` (project files). It needs `66c82c9` (the shapes head):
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

What is known about the PLA shapes (T_OC_PLA): Swift reaches 110 of TLC's 169 states. Comparing states by their fields, every state Swift is missing has two or three mailboxes holding a message at once while `asked=FALSE`. So in Swift a copy's ask (or its Bell's message) is held back while another message waits, which TLC allows. That matches the problem `57296af` fixed ("held back a copy's ask while its holder's outbox was full"). The merge may have weakened that fix.

## Next step
1. Get the code: `git fetch origin claude/project-thread-o53tkt-owned-copies-wip && git checkout FETCH_HEAD` (head `96b5077`).
2. TRIED 25 Dec 13:00 UTC, NO EFFECT (reverted): checking `turn.inner` before `turn.member` in `_turnSaid` left all 7 counts unchanged, so the order of those checks is not the cause. The idea was: in `Sources/SwiftTLA/Runtime/Links/OwnedHolding.swift`, `_turnSaid`, check `turn.inner` (`Model._heldTurnSaid`) before `turn.member`. The merge put the shapes line's `turn.member` first, so a copy's turn may be counted as the holder's whole send count. Then rebuild and rerun:
   `SWIFTTLA_PARITY_TESTS_ONLY=1 swift build --build-tests` (with the local Package.swift edit, see Traps), then
   `.build/debug/CompositionShapeTests-test-runner --testing-library swift-testing --filter OneModelProtocolTests`
3. DONE 25 Dec 13:10 UTC, comparing the generated send counts (no build). The emitter text that writes `_sends` for an owned copy's turn (`case .ms(let _turn): LinkSlots([_ownedTurnSaid(M.self, _turn), 0])`) is the same at `57296af` and at this head. Neither line counts what a copy sends on a link it is given; only the holder's port 0 is counted. M_PLA's own counts at this head are process turns [0,0,1], [1,0,0], [0,0,0] and inputs [0,1,0], as `57296af` intended. So the difference is most likely not in the generated code. It is more likely in the composer (`LinkedComposition.successors`): the busy-receiver guard kept from the shapes line, which `57296af`'s line had removed (85f8bc56, "let a held model take its mailbox while its copies' turns run"). The missing states, with several mailboxes full while a copy waits, fit that. To test this: drop `|| !busy.contains(front.receiver)` from the guard in `LinkedComposition.swift` (~line 318) locally, and count T_OC_PLA once. If it matches, the PLA shapes, like WL_OC_PNN/PON/PLN/PLS, wait on the review of that guard and the export's idle guard.
   Original step (kept for reference): if PLA still differs, compare the generated `_sends` / `_linkMost` for `M_PLA` and `T_OC_PLA` (macro output under `/tmp/swift-generated-sources`) between this head and `57296af`.
4. WL_OC_PNN/PON/PLN/PLS: leave them until the busy-receiver guard is judged (the other line matched them only without it).

## Guard test (25 Dec 14:40 UTC, local only, reverted, NOT to land)
With the busy-receiver guard dropped (`LinkedComposition.swift` ~337: `guard let front = queue.first, box % 2 == 1 || !busy.contains(front.receiver)` replaced by `guard let front = queue.first`), the 27 owned-copy shapes give:
- Fixed, now equal to TLC: WL_OC_PNN, WL_OC_PON, WL_OC_PLN, WL_OC_PLS.
- Broken: none.
- Still different: T_OC_PLA and WO_OC_PLA 110/196 (TLC 169/398), WL_OC_PLA 164/321 (TLC 235/567). So PLA is a SEPARATE loss in the merge, not the guard. Still open.
States the guard hides, with the one TLC trace in WL_OC_PNN (Swift 21 states, TLC 22) that needs them:
1. start: `sentIDs={}`
2. the top sends `add(M_PNN1)` to the linked holder P: `queue=1`
3. P takes it: it inserts copy 1, which rings (`rung=TRUE`). Copy 1 still has a turn to run (its `done`).
4. the top sends `add(M_PNN2)`: `queue=1`
5. P takes add(M_PNN2) BEFORE copy 1's turn runs: `rung=TRUE, rung=TRUE, heard={}`. TLC reaches this state. Swift with the guard does not, because P counts as busy while one of its copies can still take a turn.
Question sent to "Prove our checks are sound": when may a receiver that is waiting take its next message?
RULING (15:13 UTC): the guard is right and STAYS. Alone, P's export guards its own inputs with `~ENABLED ms_finish`; linked, taking a message from the mailbox is that same input (export guard 63d24136 / 52febd4f on the shapes line, reviewed). Only owned members' turns hold deliveries, never the receiver's own process turns. The TLC graphs for WL_OC_PNN/PON/PLN/PLS in Fixtures/CompositionShapes are STALE (recorded before that export guard): re-record them with TLC on the current export (`COMPOSITION_SHAPES_RECORD=1` with CompositionShapeTLCTests). A twin from the authored Swift gives 21/27 for WL_OC_PNN, as Swift does. Expect those 4 to match after re-recording ("Run every model on one machine" re-records them on merge2). WL_OC_PLA's recorded graph is stale for the same reason.
STATUS: 24 of 27 owned-copy shapes are right (20 equal TLC, plus the 4 WL shapes whose TLC graphs predate the export's guard). The open gap is T_OC_PLA and WO_OC_PLA (110/196 vs TLC 169/398), a loss in this merge where a copy's process awaits an answer. WL_OC_PLA needs a fresh TLC graph before it can be judged.
WHEN RESUMING: first merge `claude/project-thread-o53tkt-merge2` (or main, if it has landed) into this branch, then chase T_OC_PLA.

## Traps
- The local `Package.swift` edit: copy the CURRENT `Package.swift` and change only the `removeAll` line (~257) to keep CompositionShapeTests and SwiftTLAGateTests. An older copy drops the gate plugin, and every shape then fails with "The macro cannot judge this model alone".
- `SWIFTTLA_PARITY_TESTS_ONLY=1` removes every test target except SwiftTLAParityTests unless you edit `Package.swift`. Otherwise an old test runner silently stays in place.
- TLC prints record fields in the order the names first appear in the text. Compare graphs with record fields sorted, or by isomorphism as `ShapeGraph` does.
- A full `swift build --build-tests` takes 60+ minutes on 4 cores (SwiftTLATests is the slow target).
- Never bring back undo or rollback (project rule: checks before writes).
