# Composed runtime: handoff (read this page first)

Last updated 25 Dec 2026 ~11:00 UTC by thread "Build the composed runtime". Everything below the line is the detailed log.

## Where the work is
- Repo RoyalPineapple/SwiftTLA, branch **`claude/project-thread-zkwr8r-driver-reply`**, head **`e0d639485`**. It is the combined second-merge branch (`claude/project-thread-o53tkt-merge2` de72e37) plus this work plus the scheduler reply (e176a5d2, cherry-picked, not landed). Not a PR yet, and not landed. The older `claude/project-thread-zkwr8r-driver-picks` (b3ed1d9c8, on actor-picks) is superseded.
- The older branch `claude/project-thread-zkwr8r-driver` holds the same work on PR 690's base without in-place `#oneOf`. It is superseded: don't build on it.

## What works (all measured)
- An author writes a generic driver: Tests/GenericModelFixtures/AuthoredDriverFixtures.swift, `@TLAModel struct AuthoredDriver<Model: LinkedModel>`.
  - It holds `@Owned model: Model` and `inbox: [Model._Input]`, and has a `send` action.
  - It has two process loops: `deliver` calls `model.take(inbox[0])`, and `runTurn` calls `#oneOf(model.turns)` and then `model.run(turn)`.
  - It states `@Invariant frontIsAccepted` using `model.accepts(...)`.
- The macro writes the one model protocol straight onto that struct, with no machine and no second state type. Code: Sources/ModelExpansion/SlotHolderExpansion.swift.
- The gate reads it where `typealias DrivenBell = AuthoredDriver<FadingBell>` names a model. The trigger is in Gate.swift (alias loop); the reader pieces are `ModelReader.modelArguments`, `MemberReader.take/run/accepts` and `Gate.drivenMembers`. The gate exports DrivenBell.tla.
- The rule, ruled on by the coordinator and backed by the owner ("concurrency and actors... a primary reason you'd use this product"): a member that the holder runs itself with `model.run(turn)` has no turns of its own, so messages arrive at any time. Every other owned member keeps the old rule, where an input waits until the members are idle.
- Results:
  - TLC on DrivenBell finds 12 states. The composer's graph equals TLC's whole graph: 12 states and 15 labelled steps (Tests/GenericModelTests/DriverExpansionTests.swift and DrivenBellTLCFixtures.swift).
  - `frontIsAccepted` fails exactly where a third ring waits. TLC reports the violation, and the Swift test agrees.
  - The Driver runs on `LinkedActor`: AuthoredDriverRunTests, 100 of 100 runs.
  - The gate suite (SwiftTLAGateTests) passed 596 of 596 at 6a1ff30.

## Build and test (Linux container)
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
# Trim Package.swift to the test targets you need (never commit the trimmed file): keep GenericModelTests
swift build --product SwiftTLAPackageTests          # ~2-4 min incremental, 25+ min cold
swift test --skip-build --filter "DriverExpansionTests|AuthoredDriverRunTests|BellDriverTests"
# TLC on the export the gate plugin writes:
#   .build/plugins/outputs/swifttla/GenericModelFixtures/destination/SwiftTLAGate/Exported/DrivenBell.{tla,cfg}
java -cp .build/finite-graph-tools/downloads/stock-tlc/tla2tools.jar tlc2.TLC -config DrivenBell.cfg DrivenBell.tla
```
SwiftLint runs as the commit hook (`.githooks`). Lines must be 150 characters or fewer.

## Next three steps
1. **Scheduler reply in the Driver.** Replace `#oneOf(model.turns)` with the `@Service` scheduler (`scheduler.next(of: ready)`). It is built and working on BellDriver on branch `claude/service-reply-from-argument` at e176a5d2; see handoff/services.md. It is in outside review, so build on it but don't land it.
2. **Outside review and landing.** The rule changes what a check claims. Review is queued with "Break-test three waiting changes". Before then, run the wider suites (SwiftTLATests, CompositionShapeTests) on the branch, then open a draft PR.
3. **Move every owned holder onto the direct emission.** Go kind by kind, and delete `SwiftBackend.linkedModelSource` and `_OwnedHolding` for each kind in the same commit. Every TLC shape that matches today must still match. Carry over the speed fixes that "Finish the composed Checker's temporal claims" lands in the old emitter.

## Known gaps
- `model.turns` lists every step of the process, and `run` refuses one that can't go. That gives the same check graph, but runtime fairness needs ready turns (`_canTake`).
- Inputs with payloads are refused when sent through a slot.
- A slot holder's own state is formalised for the composer as strings, not a real export.
- A slot holder has no judged gate record; the macro skips `_swiftTLANeedsTheSwiftTLAGatePlugin`.
- Member outputs trap; the Driver's model must say nothing.

---

# Handoff: composed runtime (linked holders running in an app)

## Where
- Repo: RoyalPineapple/SwiftTLA. Branch `claude/project-thread-zkwr8r-app-wiring`, commit `9bfc17a0e`. It is one commit on top of the shapes line `claude/project-thread-o53tkt-shapes` (`7372acea`).
- Already merged into the shapes line: `b9c2f598` (copies get the links their holder gives them, `LinkCopies(given:)`) and `ebb98c01` (the gate refuses `@Fair(.strong)` on `$copies[id]?.send`).
- On hold: `66cd1e467` (branch `claude/project-thread-zkwr8r-room-circle`) treats a send to a full copy from a handler as a refusal. It waits on a ruling about room waits. Copies and plain links currently treat a circle of room waits differently. Details are in `soundness/review-linked-copies/RECHECK-66cd1e467.md` in the project files.

## What the commit does
- `Sources/SwiftTLA/Runtime/Links/LinkedApp.swift` (`LinkedApp.wire(top, in: system)`) builds one `LinkedActor` per model. It wires them from the same `_compose` that the checker's composer reads. `_LinkWiring` now also records `app: [LinkAppLink]`, so no new generated code is needed. A link the app can't wire yet appears in `appUnwired`, and `wire` returns `.failure(LinkAppUnwired)` for it.
- `LinkRequests.swift`:
  - A member's inbox carries `LinkIncoming` (a message, or a request with a return route).
  - Its outbox carries `LinkOutgoing` (an output for the holder, number 0, or an answer for the caller's own number).
- `LinkedActor` has a new delivery kind, `requests`. It runs `_answer` and puts the answer in the outbox after what the step said, so the step needs room for one more message there.
- The closures in `_LinkWiring.link/given/copies` are now `@Sendable`.
- `LinkCopies(given:)` now takes `(id, copy value)`, so that a copy's own `_compose` can be read.

## Tested, and how
- `Tests/CompositionShapeTests/LinkedAppRunTests.swift` covers the 10 `T_L1_*` shapes, awaited answers included (PNA, PLA).
  - Each shape runs 100 times with an observer. Each round sends one input that the composer can take, then waits until the system settles.
  - Every observed step must be a composer step by the same model, with the same mailbox contents. Messages are compared by `String(describing:)`, because model inputs aren't `Hashable`.
  - The final values must be ones the check reaches.
  - All 10 pass. A planted fault in the replay (keeping a message that was taken) failed every shape at step 2.
  - The plant was then removed. That last edit was not rebuilt: rebuild once.
- `Tests/LinkedCompositionTests/LinkedCopiesGivenRunTests.swift` covers hand-wired copies given a link.

## Not done
- Copies shapes (`T_LC_*`, `WL_LC_*`) through `LinkedApp`: they are wired but not replayed. To replay them, map each copy's mailboxes (`LinkCopies.mailboxes()`, by id) to the composer's copy numbering (`LinkedCopyNumbering.number(LinkedCopyAddress(family:id:))`; the boxes are `2(n-1)` and `2(n-1)+1`). Then expose the families from `LinkAppBuild`. Copy mailboxes carry plain inputs, so classify each message by whether its box number is even or odd.
- Owned members that have links of their own (WO shapes), and copies that hold members: these are `appUnwired`.
- A removed copy's pending answer sits at the front of the service's outbox and blocks it. The composer drops it (`retireCalls`).
- When the top model refuses an input in its input mailbox, the app stops with `unacceptedMessage`. An app should hand the refusal back to the sender instead.
- Driver (approved runtime design `Driver<Model>`) is not started.

## Next step: commands, in a Linux container
```
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
# Trim Package.swift to the test targets you need (keep CompositionShapeTests, LinkedCompositionTests); do not commit it.
swift build --product SwiftTLAPackageTests          # 25-35 min; run in the background with nohup
FINITE_GRAPH_TOOL_ROOT=$PWD/.build/finite-graph-tools swift test --skip-build --filter "LinkedAppRunTests|OneModelProtocolTests"
```

## Traps
- `-warnings-as-errors` fails on the shapes base because of an unused `method` at `SwiftEmitter+Machine.swift:343`. The problem comes from the base, not from this commit.
- The gate suite has 4 failures that also happen without these commits: `GuardThrowGateTests`, a `TurnReadingTests` placeholder case, and `CopyReplacementRefusalTests`.
- Never hand-edit `Sources/SwiftTLA/Engine`. No `@unchecked Sendable`.
- If you copy `.build` to a new worktree, delete `.build/out/ModuleCache.noindex` first.

## Driver (started 25 Dec ~09:30 UTC)
- Branch `claude/project-thread-zkwr8r-driver`, commit `ff0ba4469`, based on the PR 690 head `8249d6b25` (generic `Mailbox<Message>` in `Tests/GenericModelFixtures`).
- `Tests/GenericModelFixtures/BellDriverFixtures.swift` is the smallest driver: it holds an owned `Bell`, an owned `Mailbox<Message>(capacity: 1)` and one `@Fair` step.
  - The step picks with `#oneOf` between delivering the inbox's front and running the bell's own work. The check tries every pick.
  - The app is meant to pick oldest first with the `Scheduler` engine model, which is checked alone.
- The design's `@Service var scheduler: any TurnOrder` needs a service whose reply is drawn from one of its arguments (`next(of: ready) -> Int`). That isn't supported yet. Until it is, the driver uses `#oneOf`.
- `Tests/GenericModelTests/BellDriverTests.swift` passes: SwiftTLA finds the 12 states counted by hand, and one app run goes through today's `Machine.Actor`.
- TLC on the export (`.build/plugins/outputs/swifttla/GenericModelFixtures/destination/SwiftTLAGate/Exported/BellDriver.tla`, together with `Bell.tla` and `Mailbox.tla`): 12 distinct states, no error. Run it with `java -cp .build/finite-graph-tools/downloads/stock-tlc/tla2tools.jar tlc2.TLC -config BellDriver.cfg BellDriver.tla`.
- Trap: the gate refuses a member call that can say no after an earlier write. In each branch, test again at its top whatever the later calls need (`try #when(!inbox.messages.isEmpty)`).
- Next steps:
  1. In the app, let `#oneOf` be picked by the `Scheduler` rule, oldest first, instead of at random. A picker is already wired for `LinkedActor` (`_picking(with:)`).
  2. Drive the real `LinkedActor` loop from this model's decisions.
  3. Language: a `@Service` scheduler needs a reply drawn from an argument.
- Build: trim Package.swift to GenericModelTests, then `swift build --product SwiftTLAPackageTests`.

## Open decisions (25 Dec ~09:30 UTC)
- Oldest-first picks in the app: `ChoicePicker` hands `ChoiceScript` an order of indices and never sees the values. A Scheduler rule over turns needs the values, so a hook here would be thrown away once the scheduler service exists (the reply-from-argument work in "Design the pure and impure boundary"). The app keeps random picks until then. That is sound, because the check tries every pick.
- A Driver for any app model: an author model can't call another model's inputs generically. `Driver<Model>` would need `model._apply(input)`, which the language can't spell. There are two ways forward:
  - (a) An owned member of a type parameter, plus a language word for "apply this model's input".
  - (b) A generated driver per model (the design's R3, "the product of Drivers as a generated model").
  This needs a decision before the step "a real app model on the Driver beside today's runtime".
- Decision (coordinator, 09:16 UTC): option (a), `Driver<Model>` with an owned member of a type parameter. Blocker reported at 09:25 UTC: `Gate.keyParameters` accepts only `<Name: TLAKey>`. Building (a) needs four things:
  1. A model-slot type parameter.
  2. `#check` on a concrete instantiation of the root model, which today only members get, through `reader.specialize` in Gate.swift.
  3. A public input type and a spelling to hand it over.
  4. Macro emission through the protocol.
  These are waiting on the coordinator's answer about where to start.
- Scheduler reply: "Design the pure and impure boundary" is building `let turn = scheduler.next(of: ready)` (the reply comes from the one collection argument). Spelling agreed.

## Driver spelling (pick shown to the owner through the coordinator, 25 Dec ~09:20 UTC)
`Driver<Model: LinkedModel>` holds `@Owned model: Model`, `@Owned inbox: Mailbox<Model.Input>` and `@Service scheduler: any TurnOrder`. The new public names on the model protocol are `Input`, `readyTurns`, `accepts(_:)`, `take(_:)` and `run(_:)`. Corrected step: every check comes before the first write, and a refused front message is a finding, not a retry.
```swift
@Fair @Action mutating func step() throws {
    let ready = (inbox.messages.isEmpty ? [] : [0]) + model.readyTurns
    let turn = scheduler.next(of: ready)
    if turn == 0 {
        let front = inbox.messages[0]
        try #when(model.accepts(front))   // before any write; tests the model's own condition
        try model.take(front)             // first write: only the model changes
        try inbox.take()                  // known to hold: the inbox was not empty and the model's step did not touch it
    } else {
        try model.run(turn)
    }
}
/// A front message the model refuses waits forever: the check reports it, as NoUnacceptedMessage does today.
@Invariant var frontIsAccepted: Bool { inbox.messages.isEmpty || model.accepts(inbox.messages[0]) }
```
`accepts(_:)` is the runtime design's `_accepts(_Input)`. It comes from the soundness review, and it means `take` would not say no. The gate must also prove that `take` says no only where `accepts` is false.
- Finding (09:35 UTC): `#check` explores the machine the macro generates, so a model-slot type parameter needs the gate and the macro together. The smallest piece that can land is one instantiation named by `typealias BellDriver = Driver<Bell>`:
  - The gate reads Driver specialized with Model = Bell, through `reader.specialize` as members already are, and writes a record and an export under that name.
  - The macro emits Driver's machine generic over Model, reaching the owned member through the model protocol. Today's owned-holding emission names each member's concrete `Member.Machine`.
  - Code pointers: `Sources/GateCore/Gate+KeyParameters.swift` (accepts only TLAKey), `Sources/GateCore/Gate.swift` around line 200 (`reader.specialize`), and the owned-holding emission in `Sources/Compiler/Backends/Swift/SwiftBackend+System.swift`.
  - Waiting on the coordinator: who leads the macro and gate change.

## Driver<Model>, owned end to end by this thread (coordinator, 09:18 UTC)
- Constraint: emit only for the new path, where the member's steps run on the author's struct through `_LinkedModel`. Don't make `Member.Machine` generic, because it is being deleted. Check the driver through the composer (`LinkedComposition`), the way linked holders are checked.
- Done, commit `431a3a9e4` on `claude/project-thread-zkwr8r-driver`:
  - `Tests/GenericModelTests/DriverExpansion.swift` is `Driver<Model: _LinkedComposable>` written by hand as the macro should expand it.
  - `DriverExpansionTests`: `Driver<FadingBell>` (`FadingBell` is Bell with `fade` as a process step) has 12 composer states. That is BellDriver's count by hand, by SwiftTLA and by TLC, with no unaccepted or stuck state.
  - So the composer path can check a generic driver.
  - Caveat: only the state count is compared, not a graph isomorphism with TLC's graph.
- Next: make `@TLAModel struct Driver<Model: LinkedModel>` expand to that.
  - Gate: accept a model-slot parameter in `Gate+KeyParameters.swift`, and read the body against the protocol.
  - Macro: emit the `_LinkedModel`/`_LinkedComposable` conformance generically, as in DriverExpansion.swift.
  - Then compare `Driver<FadingBell>`'s graph with TLC's graph of BellDriver.
- Finding, 25 Dec (after 431a3a9e4): the macro cannot produce that expansion by reusing today's owned-holder emission.
  - `SwiftBackend.linkedModelSource` (SwiftBackend+System.swift ~948) builds the owned holder's conformance on `_OwnedHolding<Spec>`, `Machine.Action` and member `Machine._authoredTurn`. That is the system machine that is being deleted, and a generic Driver would need it generic, which the coordinator ruled out.
  - Owned holders also set `_inputsWaitForIdle = true`. That would make a Driver take no `send` while the model can turn, which is not the 12-state BellDriver. A Driver must say false.
  - Proposed authored spelling, which needs only one new primitive (`model.take(_:)`, apply an input to a type-parameter member):
    ```swift
    @TLAModel struct Driver<Model: LinkedModel> {
        @Owned private(set) var model: Model
        @Owned private(set) var inbox: Mailbox<Model.Input>
        @Action mutating func send(_ m: Model.Input) throws { try inbox.put(m) }
        @Process private static func run() async throws { while true { try await deliver() } }
        @Step private mutating func deliver() throws {
            try #when(!inbox.messages.isEmpty); try model.take(inbox.messages[0]); try inbox.take() }
    }
    ```
    The model's own turns come through as member turns, the way an owned member's turns do today. Its expansion is DriverExpansion.swift.
  - What's needed, in order:
    1. The struct-is-the-state owned-holder emission, a direct conformance with no `_OwnedHolding`. Owner: "Run composed models without any penalty" / "Trim the cost of every checked state".
    2. A type-parameter member emitted as `model._turns` / `model._take` / `model._apply`.
    3. The gate: a `<Model: LinkedModel>` parameter, the member found from the typealias argument instead of an initializer (ModelReader ~226 needs `Model()` today), and `model.take(x)` read as the member's inputs.
    4. `#check(BellDriver.self)` with `typealias BellDriver = Driver<FadingBell>`, compared with TLC.
- 25 Dec ~10:20 UTC, branch claude/project-thread-zkwr8r-driver:
  - `751755dbf`: the gate accepts `<Model: LinkedModel>` (Gate+KeyParameters `typeParameters`, `ModelHeader.modelParameters`). Such a model is skipped in the standalone read; it is to be read where a holder names the type.
  - Same commit, in the library: `public typealias LinkedModel = _LinkedComposable` (one line, easy to rename) and `_LinkedModel.take(_:)`, which applies an input in place or throws Refused.
  - `8c8df5b60`: the macro's direct emission for holders of type-parameter members, in Sources/ModelExpansion/SlotHolderExpansion.swift, hooked early in ModelExpansion (members, extensions, member attributes).
    - It supports `@Owned` slot members, stored fields, `@Action`s, and one static `@Process` with `while true { try await step() ... }`. Anything else is refused at the line.
    - Member outputs trap for now.
    - Test: `AuthoredDriver<FadingBell>` (Tests/GenericModelFixtures/AuthoredDriverFixtures.swift) through LinkedComposition gives 12 states, with the same edge count as the hand-written Driver.
  - Gaps:
    - No judged gate record for a slot holder: the macro skips `_swiftTLANeedsTheSwiftTLAGatePlugin`.
    - `_linkedFormal` for plain fields is a string description. That is fine for the composer, but it is not a TLA+ export.
    - The inbox is a plain array, not `Mailbox`, because `Mailbox` needs `TLAKey` messages.
    - Not yet built with `-warnings-as-errors`.
  - Next:
    1. Gate: read the model at `typealias BellDriver = AuthoredDriver<FadingBell>`. That means a slot member found from the type argument, `model.take(x)` read as the member's inputs, and an export.
    2. TLC on that export.
    3. Run it in today's app.
    4. Extend the direct emission to owned holders, deleting `linkedModelSource`/`_OwnedHolding` kind by kind.
  - `253d63c87`: AuthoredDriver<FadingBell> runs on a LinkedActor (AuthoredDriverRunTests, 100 runs, end state rings 1 faded 1 inbox empty).
- Gate plan for the Driver (not started; this is the next piece):
  - Trigger: `typealias BellDriver = AuthoredDriver<FadingBell>`. Gate.swift reads the generic declaration with `typeArguments` for keys plus new `modelArguments: [slot: MemberModel]`, and exports it under the alias name. No `#check`: it is checked as linked holders are today, by a composer graph against the TLC graph of the export (OneModelProtocolTests style).
  - ModelReader ~226: an `@Owned var model: Model` with no initializer, whose type is a slot, is the argument's member, starting at its `init()`.
  - `Model._Input` as a ModelType: a synthesized `.enumeration` with one case per member action and the action's parameters as payloads.
  - `try model.take(e)` desugars in the gate to `switch e { case .ring: try model.ring() ... }`, the existing member action call, so the checks-before-writes rule and the export come for free.
  - Then compare the Driver's composer graph with TLC on BellDriver.tla. Delete the hand-written `BellDriver` fixture once the alias export matches.
- 25 Dec ~10:50 UTC, `7e0977c14`: the gate reads the Driver at `typealias DrivenBell = AuthoredDriver<FadingBell>` and exports DrivenBell.tla.
  - What changed:
    - Gate.swift reads aliases after the main loop.
    - `ModelReader.modelArguments`.
    - `Model._Input` is an alias for the member's inputs.
    - An action parameter of that type has a domain of every payload-free case. Payloads are refused for now.
    - `MemberReader.take` desugars `model.take(e)` into isCase branches over the member's actions.
    - `Record(alias, of:)`.
  - TLC on DrivenBell: 8 distinct states. The composer on the macro's AuthoredDriver: 8. Only the counts are compared, not the graphs.
  - SEMANTICS FINDING, needs a ruling:
    - The gate reads every owned holder with "inputs wait until no member turn can run" (`~ENABLED model_fade` on `send`). So DrivenBell has 8 states, not BellDriver's 12: a ring is never sent while the bell fades.
    - I made the macro's driver agree (`_inputsWaitForIdle = true`).
    - For a runtime Driver, the design wanted senders to put messages at any time and delivery to happen when quiet. Today's owned rule gives the opposite: senders wait and delivery happens at any time. Decide before the Driver is used for real.
  - CHECK_DEADLOCK TRUE finds a real deadlock in DrivenBell: a third ring sits in the inbox forever because the bell refuses it. That is the "front is accepted" invariant from the spelling pick.
  - Not done:
    - Full gate suite run (KeyTypeParameterTests and others).
    - A graph comparison, beyond counts.
    - The scheduler service. Its reply now works in BellDriver on claude/service-reply-from-argument e176a5d2, from "Design the pure and impure boundary"; see handoff/services.md.
- 25 Dec ~10:10 UTC. The coordinator ruled for (a), tied to who runs the member's turns.
  - Built: `f9af9c95c` on `...-driver`. Then the shared-line version on NEW branch `claude/project-thread-zkwr8r-driver-picks`, head `949842cae`. That branch is claude/actor-picks with the driver branch merged in; it had one conflict, in SwiftEmitter+Machine.swift's domain code.
  - The rule, read in one place (`Gate.drivenMembers`, Sources/GateCore/Gate+DrivenMembers.swift):
    - A member whose turns the holder runs itself, `try model.run(turn)` on a turn of `model.turns`, has no turns of its own.
    - Gate: such a member's process steps are not holder steps, and `run(t)` is read as isCase branches over the member's process steps (MemberReader.run).
    - Macro: SlotHolder leaves its turns out of `_turns`, and sets `_inputsWaitForIdle` to false when every member is driven.
    - Every other member keeps the owned rule.
    - Library: `_LinkedModel.turns` (= `_turnList`) and `run(_:)`, beside `take(_:)`.
  - "A LinkedModel member that is never run" is not a compile error, and needs none: a member that is never `run` simply keeps the owned rule, and the library runs its turns. No turn is left unrun.
  - AuthoredDriver now has two processes: `deliverAll` (deliver) and `work` (runTurn = `#oneOf(model.turns)` + `run`). SlotHolder supports several static process loops.
  - Results:
    - TLC on DrivenBell finds 12 states, with no `~ENABLED` on send.
    - The composer gives TLC's WHOLE graph: 12 states and the same 15 labelled steps (DriverExpansionTests + DrivenBellTLCFixtures, written down from TLC's dot dump).
    - The stuck third ring is the only state with no step. It is kept as the failing twin, so a frontIsAccepted claim must catch it. That claim still needs a gate primitive `model.accepts(input)`.
    - The actor run passes, through `_pickInPlace`.
  - Still open:
    - The full gate suite has not run on this branch.
    - Outside review of the rule, which is due before landing.
    - The scheduler reply (e176a5d2) in place of `#oneOf`.
    - `turns` lists every process step: `run` refuses one that can't go. For runtime fairness this should become ready turns (`_canTake`).
- 25 Dec 11:02 UTC: speed fix to carry over when owned holders move. It is the admit check before `_stepInPlace` in SwiftBackend+System and SwiftEmitter+Held, on claude/project-thread-if4ssk-speed at 117413574 (WIP, not measured). See handoff/temporal-claims-and-speed.md.
- 25 Dec 12:35 UTC: wider suites at b3ed1d9c8 (Linux). CompositionShapeTests passed 25 of 25. SwiftTLATests passed 2,662 of 2,664. The 2 failures are in DictionaryKeyIdentityTests and DictionaryKeyExtensionTests, which expect a "`Key` keeps the ..." diagnostic. No source on claude/actor-picks writes that text, so they also fail on the base. Note: the runner needs swiftc on PATH, or about 80 tests that compile Swift fail with status 127.
- 25 Dec 12:35 UTC: the scheduler reply (e176a5d2: 94d19c0, 3fb09b6, ba8ce48, e176a5d) is cherry-picked onto the Driver as branch claude/project-thread-zkwr8r-driver-reply (head cac23beee). One conflict, in StmtReader.lateWhen's branch case: kept `inThen.entered(test)` plus actor-picks' `allowingPicks`. Not landed. Coordinator 12:07: move the Driver onto the combined second-merge branch once it compiles; until then don't touch LiveMachine, MachineActor, HeldModel, LinkedComposition, or the system and held emitters.
- Next for the reply in AuthoredDriver: Swift does not allow a protocol nested in a generic struct, so `TurnOrder` must be top level, and the gate must read it there. `next(of: [Int])` needs turn numbers: either `model.turns.indices` or make `_Turn` the reply type.
- 25 Dec 14:30 UTC: merged merge2 de72e37 into the Driver, giving e0d639485 on claude/project-thread-zkwr8r-driver-reply.
  - Conflicts: ModelReader (kept merge2's `busy` list and my driven-member `where`) and LinkedComposable (kept both typealias blocks).
  - `_inputsWaitForIdle` is gone. The slot holder now emits `_holdsActions`: true for free members' turns, false for `.own`.
  - DrivenBell: TLC finds 12 states, and GenericModelTests pass 12 of 12.
  - Gate suite: 603 of 607 pass. The 4 failures look like merge2's own, but I haven't run merge2 by itself to confirm. OwnStepTLCTests reads Tests/Fixtures/OwnStepShapes, which merge2 doesn't have. CompositionShapeTLCTests: 7 WL_OC shapes have held-graph edges that TLC lacks; none of them uses run or accepts. The fourth is "owned copy with a linked service is refused".
- 25 Dec 14:20 UTC, BLOCKER for "the scheduler chooses the Driver's turns". Swift doesn't allow a protocol nested in a generic struct ("protocol cannot be nested in a generic context"). So `AuthoredDriver<Model>` can't declare `protocol TurnOrder` the way BellDriver does. A top-level protocol doesn't fix it either: the gate and the macro only read protocols nested in the model (Gate+Service.swift: `model.memberBlock.members ... ProtocolDeclSyntax`), and a macro can't see declarations outside the struct it is attached to.
  - Proposed fix: the library ships the runtime's own service protocol, `public protocol TurnOrder: Sendable { func next(of ready: [Int]) -> Int }`. The gate and the macro know its one requirement by name, the way they know Mailbox. The Driver writes `@Service var scheduler: any TurnOrder` and `let pick = scheduler.next(of: Array(model.turns.indices))`, then `try model.run(model.turns[pick])`. The gate already reads `xs.indices` as `0..<xs.count`. It also needs `Array(range)` as a local array, because reply-from-argument requires a `.local` array argument.
  - Other options: make the scheduler an owned member model (the engine `Scheduler` from PR 684), which is checked with the Driver rather than alone; or keep `#oneOf(model.turns)`, which is what the check does anyway, and wire the scheduler only in the app.
- 25 Dec ~14:50 UTC: b983bcb5d (driver-reply) adds the library `TurnOrder` (Sources/SwiftTLA/Runtime/Links/TurnOrder.swift). The gate and the macro read it from `Gate.libraryServices` (Gate+LibraryServices.swift), and a test checks that it matches the library file word for word. A model's own protocol of that name stays its own; otherwise the generated code writes `SwiftTLA.TurnOrder`. Every protocol lookup goes through `ServiceProperty.declared(in:)`. Slot holders accept `@Service` and emit gateways through `StructModelSyntax.serviceDeclarations` (moved out of the struct-model emitter). Gate InPlaceRequestGateTests pass 20 of 20; GenericModelTests pass 12 of 12.
- NEXT, needs a gate rule plus outside review: the Driver's `let pick = scheduler.next(of: Array(model.turns.indices)); try model.run(model.turns[pick])`.
  - Problem: `run` carries the turn's `#when`, so the gate sees "a refusal after a request" (StmtReader.refusalAfterRequest). That's right as things stand, because the app's scheduler has already recorded its pick.
  - Fix: (a) `model.turns` becomes the READY turns. In the gate, build it as a concatenation of `enabled(before: carried step) ? [case] : []`. In the runtime, use a generated `_canTake(turn)`, not `_take` on a copy, since a copy's `_take` would use up picks. (b) `run(turns[i])`, where the list is the ready list read at the same state with nothing written since, drops the step's whens; readiness proves them. Rule (b) needs the outside review the coordinator asked for ("Break-test three waiting changes").
  - The app test for condition 2 (a reply outside `ready` stops the app) can reuse e176a5d's `_inPlaceReply` path once the Driver compiles with the scheduler.
- 25 Dec ~14:45 UTC: e09d20d0b on driver-reply fixes the outside review's block (an empty handed collection; see handoff/ready-turn-rule.md, Review answers). The ready-turn rule is designed but not built. Its review found it not sound as written, and the fixes are listed on the page: turn ids not indices, `_canTake` as the whole refusal condition, and labels checked against TLC. PAUSED until the usage reset.
