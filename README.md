# SwiftTLA

Write a state machine once in Swift. Your app sends it typed actions, and the
native checker explores the same generated transitions. SwiftTLA also exports
the model to TLA+ for independent checking.

## Write and run your first action

This counter starts at zero. The `.advance` action adds one and then stops.

<!-- **Example ID:** `readme-sequential-counter` -->

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SequentialCounter {
    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance, Terminating }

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

At one, the guard `value < 5` is still true. A second `send(.advance)` throws
because `Stop()` ended the algorithm. The counter stays at one. The compiler
adds the `Terminating` action so the finished machine can take a step that
leaves its state unchanged. The app only needs to send `.advance`.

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

`State` is the struct you read from `clock.state`. Its fields also name the values the spec reads and writes. `Action` is the enum accepted by `send`. Each successful `send(.tick)` runs the loop body once.

For a machine that requests work from the app, add one `effects:` argument, such as `effects: CameraEffects.self`. Declare it as an `@TLAEffects` protocol for method dispatch or an `@TLAEffects` enum for a closure that switches over requests. The clock needs neither.

The `validTime` claim describes every legal clock state. The `clockSafety` validation selects that claim for a run. Pass the same `ClockChecks.clockSafety` value to native checking and formal export. Below, `makeMachine` chooses a particular starting time.

Calling `ClockModel.Machine.makeMachine()` starts at midnight. The computed `State.initial` returns a memberwise `Self(...)` or `.init(...)` using supported model expressions. The clock’s validation still starts at every legal time.

The ranges in `initially: .init(hour:minute:second:)` describe the allowed **starting values**.
`validTime` asks a separate question about **reached values**. For example,
an incorrect midnight update can write hour 24 even though the author allowed
only hours 0 through 23 at startup. For a model with several processes, see
how [Dijkstra selects safety and liveness separately](Documentation/DSLDesign.md#declaring-and-selecting-an-invariant).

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

## Add bounded assurance

This clock's generated machine supports native exploration. Its compiled model
also renders direct TLA+ and the authored PlusCal algorithm. The independent
validation pipeline compares the generated machine with a pinned TLC run of
the exported TLA+. See
[Finite graph comparison](Documentation/FiniteGraphComparison.md).

## Use it where state order matters

In the Bluetooth browser, a device row asks its machine whether to enable
Discover Services. Tapping the button sends that same action before calling
CoreBluetooth. In the camera, Stop and Cancel both finish a recording, but
only Stop keeps the resulting clip. Run the
[Apple example apps](Examples/ApplePlatformExamples/README.md) to try both flows.

Use generated `State` and action cases for value-based state. For shared
running state, use the generated `Actor`. See
[Generated Machines](Documentation/GeneratedMachines.md).

## Learn more

- [Language design rules](Documentation/DSLDesign.md#language-design-rules)
- [Compiler design](Documentation/Design.md)
- [Production readiness](Documentation/ProductionReadiness.md)
- [Finite graph comparison](Documentation/FiniteGraphComparison.md)
- [Temporal and symmetry conformance](Documentation/TemporalSymmetryConformance.md)
- [SwiftTLA DocC](Sources/SwiftTLA/SwiftTLA.docc/SwiftTLA.md)
- [Validated upstream ports](Ports/)

## Requirements

- Deployment target: macOS 14 or later
- CI toolchain: Xcode 26.3 on macOS 15
