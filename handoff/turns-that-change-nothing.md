# Handoff: turns that change nothing (stutter answer) — 25 Dec 2026

## Where the work is
- Branch `claude/actor-picks` (SwiftTLA), head `ceecdec`. My commits on it:
  - `7c913a9`: an app run never makes up a service reply. `_checkTriesEveryReply` in `Sources/SwiftTLA/Runtime/ServiceCalls.swift` throws `ServiceWithoutGateway` when a picker is set (app run); `_runOnModel` (`Runtime/HeldModel.swift`) stops a service model run with no gateway.
  - `9d4b7b3`: member turns that come back to their own place and write an array run in place again (`memberInPlaceTurn` in `Sources/Compiler/Backends/Swift/SwiftEmitter+RunToCompletion.swift`). `_ModelRun.isQuiet` (HeldModel.swift) now compares stored state, read replies and outputs exactly. It is used at the 100,000-step guard and before an input that waits for idle.
  - `cc1dc09`: test `SettleCheckTests.arrayStutterRests` with fixtures `ArrayStutter`/`ArrayStutterHost` (`Tests/SwiftTLATests/Semantics/LiveMachineFixtures.swift`).
- The older branch `claude/stutter-exact-1798200000` is merged in and no longer used.

## Design in one paragraph
An in-place turn answers `Bool?`. `nil` means "take the copy path", `false` means "not taken" (refused, or stuttered: changed nothing and said nothing), `true` means "moved". The stutter test is generated in `inPlaceTake`: still methods, or a compare of the plain fields the turn writes. Turns that write collections can't be compared without copying, so they always answer `true`. A real stutter of that shape is caught at the guard by the exact `isQuiet`. The check itself always takes the copy path and is exact.

## Tested / not tested
- Tested earlier, on the Mac at `3439d67`: SettleCheck and EveryInputLeadsToIdle. Tested here: TLC on CappedHost (33,002 states) and CollectorHost (5).
- NOT run at `ceecdec`: FairGroupSearchTests (the `inPlace > 1_000` count at :174 was the failure being fixed), SettleCheckTests (incl. the new arrayStutterRests), EveryInputLeadsToIdleTests, ServiceCallTests, CompositionShapeTests. The library built after the fix.

## Next step
```
export PATH=<swift 6.4.3>/usr/bin:$PATH
export FINITE_GRAPH_TOOL_ROOT=$PWD/.build/finite-graph-tools   # TLC tests; set up with scripts/setup-finite-graph-tools.sh --skip-inputs
swift build --build-tests --configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors
swift test --skip-build --filter 'FairGroupSearchTests|SettleCheckTests|EveryInputLeadsToIdleTests|ServiceCallTests|CompositionShapeTests|sameValueWritesStutter|aStutteringMemberTurnLeavesItsHolderFree'
```
Fix what fails, then answer the review of `9d4b7b3` by "Break-test three waiting changes".

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine`. After any emitter change run `scripts/generate-engine-machines.sh`; CI runs it with `--check`. After a merge, regenerate even when there are no conflicts.
- Known soundness note: in an app run, a stuttering array-writing loop turn counts as a step (in `committed`, and for the observer) until the guard. The end state matches the check.
- A full test build takes 40–70 minutes in a cloud container. Commit merges with `--no-verify` (the lint hook), and commit as `219578+RoyalPineapple@users.noreply.github.com`.
- Not done: weak fairness that counts a service reply as progress (rule R + export bit) waits for the composed Checker; see `settle/service-reply-options.md` in the project files.
