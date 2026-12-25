# Handoff: services in SwiftTLA models

The repo is RoyalPineapple/SwiftTLA. The thread that owns this work is "Design the pure and impure boundary".

## What exists
- Awaited services. A `@Service var p: any P`, where P is a protocol the model declares. A `@Process` awaits `async` requirements. The check tries every reply (Bool, Void, a CaseIterable enum the model declares, typed errors). The app asks the gateway passed as `services:`. Runtime: `Sources/SwiftTLA/Runtime/ServiceCalls.swift`.
- Requests answered in place (PR 677, merged into the shared line `claude/project-thread-hvng2x`). A requirement without `async` is called inside an `@Action` with no `await`. The check reads it as `#oneOf` of its replies (macro: `InPlaceRequestRewriter` in `Sources/Compiler/Frontend/StructModelSyntax.swift`; gate: `Stmt.request` in `Sources/GateCore/StmtReader.swift`). The app calls the gateway, which is stored on the struct (`_swiftTLAGateway_<p>`, set by `_swiftTLAConnect`). The rules: no refusal after a request, the step returns nothing, and a model's services are either all in place or all awaited.
- Awaiting models on the struct run. The macro writes `_liveRunOnModel` for them (branch `claude/actor-picks`). Reply bookkeeping is in `_ModelRun` (`Sources/SwiftTLA/Runtime/HeldModel.swift`). Service turns that keep a reply for a later step run in place through kept locals (`_swiftTLAKept_<name>`). That is on `claude/links-generated-candidate-kept-locals` (994ea84a).

## In progress: a reply drawn from the values handed (for the composed runtime's Driver)
- Branch `claude/service-reply-from-argument`. It is based on the Driver branch `claude/project-thread-zkwr8r-driver` (ff0ba44), with the shared line merged in.
- Spelling, agreed with "Build the composed runtime":
  - `protocol TurnOrder: Sendable { func next(of ready: [Int]) -> Int }`
  - `@Service var scheduler: any TurnOrder`
  - `let turn = scheduler.next(of: ready)`
- The rule: a reply type that a check cannot list must come from the one parameter that is `[T]` or `Set<T>` of that type. If there are none, or several, it is a compile error at the requirement.
- Check: `#oneOf(<argument>)`, in the order handed. An empty argument refuses the step.
- Export: `\E reply \in argument`.
- App: the connected gateway is wrapped (`_SwiftTLAChecked_<p>`). A reply outside the handed values traps with `_inPlaceReply`, which names the call.
- Also in that commit:
  - A `@Fair` step may make such a request. The promise is the same as a fair `#oneOf`. The service's own fairness is checked where the service lives (the `Scheduler` engine model).
  - A holder may make its own requests answered in place.
  - A `#when` that a branch condition or an earlier test proves may follow a request or a write. The proof only holds on fields that nothing wrote since (`Progress.entered`, `proves`).
- Test: `Tests/GenericModelFixtures/BellDriverFixtures.swift` and `Tests/GenericModelTests/BellDriverTests.swift`.
  - The check must still find the 12 states counted by hand.
  - The app's `OldestFirst` scheduler must be asked `[[1], [2]]`.
- Results at this head: SwiftTLA and TLC both find 12 states on BellDriver (hand count 12). GenericModelTests 6/6, SwiftTLAGateTests 597 pass on Linux.
- Open:

  - Compare with TLC on the export:
    `java -cp .build/finite-graph-tools/downloads/stock-tlc/tla2tools.jar tlc2.TLC -config BellDriver.cfg BellDriver.tla`
    in `.build/plugins/outputs/.../GenericModelFixtures/destination/SwiftTLAGate/Exported/`. The expected count is 12 states.
  - An outside soundness review: the proof rule and `@Fair` with requests drawn from arguments.

## Next, design only
- Replies a type cannot list (for example `[Arrival]`): generate every reply from the type.
  - A Set of finite values: every subset.
  - A list read only in ways that ignore order and repeats: treat it as a set.
  - A list read by position or count: a length limit, reported as "bounded".
- The owner rejected hand-written stand-ins ("a mock").

## Building in a Linux container
- `export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH`
- Trim `.testTarget`s in Package.swift to the ones you need (do not commit it). Then run `swift build --product SwiftTLAPackageTests`. It takes 30-40 minutes, so run it in the background.
- Run the tests with `.build/out/Products/Debug-linux-x86_64/<Target>-test-runner --testing-library swift-testing --filter ...`.
- Do not use `@unchecked Sendable`. Do not hand-edit `Sources/SwiftTLA/Engine`. The Mac builds with warnings as errors.
