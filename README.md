# SwiftTLA

SwiftTLA turns a Swift `#spec` declaration into a machine your app can run.
You declare its `State`, its `Action` cases, and the rules for each step. Your
app calls `send` with a typed action. The native checker explores the same
generated machine. The compiler can also export a TLA+ module and a TLC
configuration so you can check the model independently.

In an editor, a save for revision 1 can finish after the user edits revision 2.
If its acknowledgment clears the badge, the editor appears saved while the
newer edit is still dirty. Give SwiftTLA the start and an invariant. The
checker can discover the action order and replay it through public `send`.

## Install

For the APIs on the published pre-9S baseline, pin this revision in your
application package.

```swift
.package(
    url: "https://github.com/RoyalPineapple/SwiftTLA.git",
    revision: "19f22fad7ad87a6f4c8cddc18ebd9f96f7e9f2e7"
)
```

In the feature target, select these library products.

```swift
.product(name: "SwiftTLA", package: "SwiftTLA"),
.product(name: "SwiftTLAMacros", package: "SwiftTLA")
```

The Draft Save walkthrough uses direct public replay and
`Coverage.oneLineSummary` from 9S. Use the published revision containing
those APIs for the [iOS rehearsal](Examples/DraftSaveiOS/README.md).
The older SwiftTLA `0.1.0` tag predates the checking report API.

## Find the stale acknowledgment

[DraftSave.swift](Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)
declares `State`, typed `Action` cases and the guarded `Do` steps. Each
step can run when its guard holds. The app checks whether a send is enabled
and handles a refusal. A separate `checkReport` call evaluates the selected
invariant over the reached snapshots.

The walkthrough prints the coverage summary, the action sequence and the
state reached by a successful public replay.

**Example ID:** `readme-draft-save-walkthrough`

```swift
import SwiftTLA

public enum DraftSaveWalkthrough {
    public static func run(repaired: Bool) throws -> String {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            let steps = describe(witness.trace.compactMap(\.action))
            return "\(scope)\n\(steps)\nPublic replay reached revision \(replay.machine.state.revision)"
                + " with saved revision \(replay.machine.state.savedRevision)."
        }
        if repaired, case .exhausted = report.outcome,
           report.coverage.searchIdentity == .fullSnapshot,
           report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied {
            var editor = start
            let steps: [DraftSave.Action] = [.edit, .save, .edit, .acknowledged(request: 1)]
            for step in steps {
                try editor.send(step)
            }
            if !editor.state.looksSaved {
                return "\(scope)\n\(describe(steps))\nThe old acknowledgment leaves the newer edit unsaved."
            }
        }
        return "\(scope)\nThe expected outcome was unavailable."
    }

    private static func describe(_ actions: [DraftSave.Action]) -> String {
        actions.map { String(describing: $0) }.joined(separator: " → ")
    }
}
```

Call `try DraftSaveWalkthrough.run(repaired: false)` to find the defect.
`repaired: true` checks the same finite scope with the fixed acknowledgment
and runs the failing sequence as a regression. The
[walkthrough](Documentation/DraftSaveWalkthrough.md#run-the-checked-example)
gives the two source files and commands to run it and explains how to read
a counterexample, an exhausted check and a capped check. The
[adoption guide](Documentation/Adoption.md) covers a shadow pilot,
migration and support.

## Write and run your first action

Start with an independent `Do`. The counter starts at zero and `.advance`
adds one whenever `value < 5`. Sending it five times reaches five.

**Example ID:** `readme-independent-counter`

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum IndependentCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Do(Action.advance, when: state.value < 5) {
            state.value += 1
        }
    }
}
```

Put the same increment in an `Algorithm` when its control position also
decides whether it can run. Here `Stop()` finishes the algorithm after the
first increment.

<!-- **Example ID:** `readme-sequential-counter` -->

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SequentialCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
        Algorithm("counter") {
            Do(Action.advance, when: state.value < 5) {
                state.value += 1
                Stop()
            }
        }
    }
}
```

In a throwing function, create the machine and send the action.

```swift
var counter = try SequentialCounter.Machine.makeMachine()
try counter.send(.advance)
print(counter.state.value)  // 1
```

After that call, `value < 5` still holds. A second `send(.advance)` throws
`GeneratedMachineError.noMatchingSuccessor` because `Stop()` finished the
algorithm. The value stays at one.

SwiftTLA adds the `.Terminating` case to this enum. After the algorithm finishes,
sending `.Terminating` leaves the entire snapshot unchanged. A switch over
`SequentialCounter.Action` that lists each case needs a `.Terminating` branch
too. An existing model can keep its explicit terminal case.

## Write the system rules

For a rule that repeats, consider a clock. Each tick adds a second. At
23:59:59 it rolls over to midnight. Select `validTime` to check the hour,
minute, and second in the starting state and in each state the checker reaches.

**Example ID:** `readme-clock-model`

```swift
import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel
public enum ClockModel {
    public struct State {
        public var hour: Int
        public var minute: Int
        public var second: Int

        public static var initial: Self { .init(hour: 0, minute: 0, second: 0) }
    }

    public enum Action: String, CaseIterable, Sendable {
        case tick
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Clock",
              initially: .init(hour: 0...23, minute: 0...59, second: 0...59)) { state in
            Algorithm("clock", label: "Clock") {
                Loop(Action.tick) {
                    Either {
                        When(state.second < 59) {
                            state.second += 1
                        }
                        When(state.second == 59, state.minute < 59) {
                            state.second.set(0)
                            state.minute += 1
                        }
                        When(state.second == 59, state.minute == 59, state.hour < 23) {
                            state.second.set(0)
                            state.minute.set(0)
                            state.hour += 1
                        }
                        When(state.second == 59, state.minute == 59, state.hour == 23) {
                            state.second.set(0)
                            state.minute.set(0)
                            state.hour.set(0)
                        }
                    }
                }
            }

            Invariant("validTime") {
                (0...23).contains(state.hour)
                (0...59).contains(state.minute)
                (0...59).contains(state.second)
            }
        }
    }
}

public enum ClockChecks {
    public static let clockSafety = ClockModel.Machine.ValidationScenario.run(
        "clockSafety", checking: [.validTime]
    )
    public static let midnightRollover = ClockModel.Machine.Expect(
        "midnightRollover", sending: .tick,
        from: .init(hour: 23, minute: 59, second: 59),
        toProduce: .init(hour: 0, minute: 0, second: 0)
    )
    public static let clockCorrectness = ClockModel.Machine.ValidationScenario.run(
        "clockCorrectness", checking: [.validTime], expectations: [midnightRollover]
    )
}
```

Three declarations describe the clock.

- **Where can it start?** `initially:` admits every combination of the three ranges. `State.initial` picks midnight for a call to `makeMachine()` with no arguments.
- **What must stay true?** `validTime` checks the reached state after each tick as well as the initial state. If the midnight branch writes hour 24, the invariant catches it.
- **What should a caller see?** `midnightRollover` sends one public `.tick` from 23:59:59 and expects 00:00:00. `ClockChecks.clockCorrectness.checkPublicActions()` runs that interaction.

## Run the generated machine

`ClockModel` is a case-less enum that declares the model. Each `ClockModel.Machine` instance has its own state and accepts the clock’s actions.

```swift
var clock = try ClockModel.Machine.makeMachine(
    .init(hour: 16, minute: 19, second: 59)
)
try clock.send(.tick)
print(clock.state)
// State(hour: 16, minute: 20, second: 0)
```

## Check and replay a midnight tick

Start the clock at 23:59:59 and select its `validTime` invariant. This check
explores up to ten states from that one start. A counterexample contains the
initial snapshot and the action and snapshot for each step that follows.
Replay follows those steps and returns a clock at the failure. The starting clock stays at 23:59:59.

```swift
let start = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
let report = try start.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 10)
print(report)
if case .counterexample(let witness) = report.outcome {
    let failedClock = try start.replay(witness)
    print(failedClock.state)
}
```

To see a failure, change the midnight branch's `hour.set(0)` to
`hour += 1`. One `.tick` now takes the clock to hour 24,
minute 0, second 0. Restore the reset and the same tick reaches 00:00:00.
The fixed clock continues ticking, so the ten-state check reaches its limit.

## Use the machine in SwiftUI

The generated state is ordinary Swift value state. A view renders it and sends
typed actions. The machine keeps each transition atomic.

**Example ID:** `readme-clock-swiftui`

```swift
import SwiftUI

struct ClockView: View {
    @State private var machine: ClockModel.Machine?
    @State private var diagnostic = ""

    var body: some View {
        VStack {
            if let machine {
                Text("Time: \(machine.state.hour):\(machine.state.minute):\(machine.state.second)")
                Button("Tick") {
                    do {
                        var machine = machine
                        try machine.send(.tick)
                        self.machine = machine
                        diagnostic = ""
                    } catch {
                        diagnostic = String(describing: error)
                    }
                }
            } else {
                ProgressView()
            }

            if diagnostic.isEmpty == false {
                Text(diagnostic)
            }
        }
        .task {
            guard machine == nil else { return }
            do {
                machine = try ClockModel.Machine.makeMachine(
                    .init(hour: 16, minute: 19, second: 59)
                )
            } catch {
                diagnostic = String(describing: error)
            }
        }
    }
}
```

`machine` is the generated machine stored by the view. A failed action throws and
leaves the machine state unchanged. This view stores the diagnostic for display.
Use the generated actor for shared asynchronous state. It stores the same
generated machine behind actor isolation.

## Check the exported model with TLC

In a verification tool that depends on `SwiftTLANativeCompiler`, pass the
clock’s source file and the same typed validation selection to the compiler.

```swift
import SwiftTLANativeCompiler

let compiled = try CompiledModel(contentsOf: clockSourceURL, declarationNamed: "ClockModel")
let bundle = try compiled.render(validation: ClockChecks.clockSafety).tlaBundle
```

Here `clockSourceURL` points to the file containing `ClockModel`. The module
defines the clock’s transitions, and its CFG selects `validTime`. The app can
keep using `clock.send(.tick)` without loading either file.
[Formal export guide](Documentation/GeneratedMachines.md#export-formal-artifacts)

For finite corpus cases, the validation pipeline compares initial states and
labeled transitions from the native machine and TLC. Each result applies to
the configuration and properties checked. The proof that every accepted
`#spec` preserves its meaning across both backends remains open.
[Graph comparisons](Documentation/FiniteGraphComparison.md)

## Use it where state order matters

In the Bluetooth browser, a device row asks its machine whether to enable
Discover Services. Tapping the button sends that same action before calling
CoreBluetooth. In the camera, Stop and Cancel both finish a recording, but
only Stop keeps the resulting clip. Run the
[Apple example apps](Examples/ApplePlatformExamples/README.md) to try both flows.

The Apple examples use `@TLAEffects` to describe work the app performs after a transition. See [Generated Machines](Documentation/GeneratedMachines.md) for effects and actor isolation.

## Learn more

- [Language design rules](Documentation/DSLDesign.md#language-design-rules)
- [Compiler design](Documentation/Design.md)
- [Production readiness](Documentation/ProductionReadiness.md)
- [Finite graph comparison](Documentation/FiniteGraphComparison.md)
- [Temporal and symmetry conformance](Documentation/TemporalSymmetryConformance.md)
- [SwiftTLA DocC](Sources/SwiftTLA/SwiftTLA.docc/SwiftTLA.md)
- [Validated upstream ports](Ports/)

## Requirements

- **Linux.** The portable Swift package and its macro client build on Ubuntu 24.04 with the runner’s installed Swift toolchain. SwiftPM resolves SwiftSyntax and swift-crypto.
- **macOS.** The package declares macOS 14 or later. CI runs the SwiftUI client and Apple framework examples with Xcode 27.2.
