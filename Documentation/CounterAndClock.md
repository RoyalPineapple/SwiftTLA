# A counter and a clock in SwiftUI

To use SwiftTLA, add the `SwiftTLA` and `SwiftTLAMacros` library products to
your SwiftPM target. The [external example package](../Tests/Fixtures/GeneratedMachineDocumentation/Package.swift)
shows the dependencies for an app and its tests.

## Write and run your first action

Start with an independent `@Action`. The counter starts at zero and `.advance`
adds one whenever `value < 5`. Sending it five times reaches five.

<!-- **Example ID:** `independent-counter` -->

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct IndependentCounter {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value < 5)
        value += 1
    }
}
```

Use an async `@Process` when the next action depends on where the process
has reached. Each awaited method is one atomic turn. This process finishes
when the first increment returns.

<!-- **Example ID:** `sequential-counter` -->

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SequentialCounter {
    private(set) var value = 0

    @Process("counter") private static func count() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(value < 5)
        value += 1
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
`GeneratedMachineError.noMatchingSuccessor` because the process has finished. The value stays at one.

SwiftTLA adds `.Terminating` to the generated `Action` enum. After the algorithm finishes,
sending `.Terminating` leaves the entire snapshot unchanged. A switch over
`SequentialCounter.Action` that lists each case needs a `.Terminating` branch
too.

## Write the system rules

For a rule that repeats, consider a clock. Each tick adds a second. At
23:59:59 it rolls over to midnight. Select `validTime` to check the hour,
minute, and second in the starting state and in each state the checker reaches.

**Example ID:** `clock-model`

```swift
import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Clock")
public struct ClockModel {
    private(set) public var hour: Int = #anyOf(0...23)
    private(set) public var minute: Int = #anyOf(0...59)
    private(set) public var second: Int = #anyOf(0...59)

    public static var initial: State { .init(hour: 0, minute: 0, second: 0) }

    @Process("clock") private static func clock() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() {
        if second < 59 {
            second += 1
        } else {
            second = 0
            if minute < 59 {
                minute += 1
            } else {
                minute = 0
                hour = hour == 23 ? 0 : hour + 1
            }
        }
    }

    @Invariant var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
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

Two declarations describe the clock.

- **Where can it start?** The three `#anyOf` expressions admit every combination of the ranges. `ClockModel.initial` picks midnight for a call to `makeMachine()` with no arguments.
- **What must stay true?** `validTime` checks the reached state after each tick as well as the initial state. If the midnight branch writes hour 24, the invariant catches it.

## Run the generated machine

Each `ClockModel.Machine` instance has its own state and accepts the clock’s actions.

```swift
var clock = try ClockModel.Machine.makeMachine(
    .init(hour: 16, minute: 19, second: 59)
)
try clock.send(.tick)
print(clock.state)
// State(hour: 16, minute: 20, second: 0)
```

## Check the clock

Check every start of the clock in a Swift Testing test. The test target needs
the `SwiftTLATesting` product.

```swift
@Test func clockKeepsValidTime() async throws {
    let report = try await #check(ClockModel.self)
    #expect(report.outcome == .held)
}
```

To see a failure, replace `hour = hour == 23 ? 0 : hour + 1` with
`hour += 1`. One `.tick` from 23:59:59 now takes the clock to hour 24,
minute 0, second 0, and the check fails at `validTime` with the trace to that
state. Restore the reset and the check holds again.

## Use the machine in SwiftUI

The generated state is ordinary Swift value state. A view renders it and sends
typed actions. The machine keeps each transition atomic.

**Example ID:** `clock-swiftui`

```swift
import SwiftUI

struct ClockView: View {
    @State private var machine: ClockModel.Machine?
    @State private var diagnostic = ""

    var body: some View {
        VStack {
            if let state = machine?.state {
                Text("Time: \(state.hour):\(state.minute):\(state.second)")
                Button("Tick") {
                    do {
                        guard var machine else { return }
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

`machine` is the generated machine stored by the view. The button loads the current
machine when pressed and stores it after a successful send. A failed action throws,
leaves the machine state unchanged, and gives the view a diagnostic to display.
Use the generated actor for shared asynchronous state. It stores the same
generated machine behind actor isolation.
