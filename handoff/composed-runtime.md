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
