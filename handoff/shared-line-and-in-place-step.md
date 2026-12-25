# Handoff: the shared line (PR 704) and the in-place step

Written 25 Dec 2026, ~09:10 UTC.

## Where things are
- **Branch `claude/project-thread-hvng2x`, head `a06ca1f51`** = PR 704 (draft, into `main`): https://github.com/RoyalPineapple/SwiftTLA/pull/704.
  It is the first of three merges: the author's struct is the state (no second state type), steps run in place,
  a refusal after a write is a compile error (no undo), `@In` admits, no hand-written `==`/hash. Only fixes go in now.
- Merge rule: a full green CI run on the final head, plus a review by someone who didn't build it. Then mark it ready
  (`gh api -X POST repos/RoyalPineapple/SwiftTLA/pulls/704/ccr/ready_for_review`) and merge.
- **Second merge (not pushed):** `#oneOf` at random + its recheck fix, as a git bundle in the project files:
  `in-place/oneof-line.bundle`, head `75a7557aa` ("A heard member's turn that refuses a pick tries the next value"),
  based on `96514f79f` of the shared line. 75a7557a is not built.

## CI fixes on the branch, and what is verified
| Commit | Fixes | Verified |
|---|---|---|
| 9029c16d, 699ad4bd | demo/Deli macros outside `@TLAModel` name `_SaysOutputs, _LinkedModel, _LinkedComposable` | CI demo job |
| fe94cf1e (another thread) | Infinite Deli chapter 4 obeys checks-before-writes | not yet |
| 776aa999 (another thread) | `EveryInputLeadsToIdleTests:89/90`: a turn that read a service reply is a step on the run path too | not yet |
| da5f3fd5 | ordinary suite: test clients that call `checkReport` import `@_spi(Checking) SwiftTLA`; `runExternalGeneratedConsumer` runs `swifttla-export --record` and compiles the record in (models with members need the gate's record) | **not compiled** |

Before 68316804 the following passed in CI: docs/ledger, authored Swift on Ubuntu, engine fixed point, SwiftLint,
corpus export. Still to see green on the new head: `swift-test-suites (ordinary, ordinary-testing)`,
`apple-platform-examples`, LinkedRunTests, the Deli chapters.

## Next step
1. Wait for CI on `a06ca1f51` or later. For each failing job:
   `gh api repos/RoyalPineapple/SwiftTLA/actions/jobs/<id>/logs | grep -E "error:|✘"`.
2. If `da5f3fd5` fails because `swifttla-export` isn't next to the test binary (`gateRecord` in
   `Tests/SwiftTLATests/Support/TestSupport.swift` throws), find where the build puts it and use that path.
3. When CI is green: outside review, then mark ready and merge.
4. Second merge: `git fetch <bundle> HEAD:oneof-line`, merge the current shared line, run
   `scripts/generate-engine-machines.sh` (10 to 15 min), build with
   `swift build --build-tests -Xswiftc -warnings-as-errors`, run
   `swift test --filter InPlacePickTests`.

## Still on the old machine (system machine / `_OwnedHolding`)
A holder's own `@Process` turns; holders whose gate read stops at a helper type in another file (CallRouting);
holders whose `@Outputs(of:)` method can refuse (ClaimReview, the composed Checker), which now have to be reordered;
models with `@Linked` members in apps (`LiveMachine.send`, `MachineActor`); `_liveRunDirectly` is still present.
These go in the second merge, together with deleting the system machine.

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine`. Regenerate it. If engine files conflict in a merge, take ours, then regenerate.
- Mac builds treat warnings as errors. Build every target that way before you push.
- `@testable import` does not grant SPI. A file that calls `checkReport` needs `@_spi(Checking)` on its import.
- A test target without the gate plugin lists its member-holding models in `Tests/*/KnownGateGaps.swift`.
- A model macro declared outside `@TLAModel` must list the same conformances `@TLAModel` lists.
- The late-refusal rule skips the `#when` waits that `return .pending` becomes (`StmtReader.Progress.waits`).
- An output in a non-mutating step doesn't compile on this line. Make the step `mutating`.
- SwiftLint: lines are at most 150 characters. Commit as `219578+RoyalPineapple@users.noreply.github.com`.
- A long local build dies if the container restarts. Start it with `setsid nohup … &` and check its log.

## CI on a06ca1f5 (09:14 UTC)
- Infinite Deli: chapter 4 now builds, but its test `earlyPickup()` fails (`Documentation/TheInfiniteDeli/Sources/04/Service.swift:14, 22, 25`):
  an early pickup is no longer refused and changes the deli. The test still expects the old refusal, but fe94cf1e
  queues buzzers at the window. Update the test or the model to match that change.
- Ordinary suite on a06ca1f5: da5f3fd5 fixed every `checkReport` failure and the clients with members in
  NestedWired, SystemInvariantQuery and PendingDeliveries. Five tests still fail with "The macro cannot judge this model
  alone": WiredSystemTests:152 and :260, ProcessClientBoundaryTests:52, PrimitiveTypeOwnershipTests:64 and :113. For
  these, `gateRecord` got no record, so `swifttla-export` either refused the client or failed. Next: make `gateRecord`
  return the exporter's output, run one of these tests, and read why. A test that expects a refusal must keep building
  without the record.
