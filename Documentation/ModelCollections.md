# Typed collections in `#spec`

Choose which devices take part in each check. In this example the east and west
devices each have a phase. Sending `.advance` to a device increments its phase.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum DeviceContract {
    enum DeviceID: String, CaseIterable { case east, west }
    enum Label: String, CaseIterable { case advance }

    static var spec: TLASpec {
        #spec("Devices") { scope in
            let devices = scope.parameter(as: Set<DeviceID>.self,
                in: Subsets(of: Set<DeviceID>([.east, .west])))
            let phase = scope.sharedVar(initial:
                Dictionary<DeviceID, Int>.mapping(over: devices) { _ in 0 })

            Algorithm("advance") { scope in
                Each(devices) { (device: ProcessIdentifier<DeviceID>, scope: ProcessScope) in
                    Do(Label.advance) {
                        phase[device] += 1
                        Goto(Label.advance)
                    }
                }
            }
            Invariant("NonnegativePhase") {
                devices.allSatisfy { device in phase[device] >= 0 }
            }

        }
    }
}

enum DeviceChecks {
    static var twoDevices: DeviceContract.Machine.ValidationScenario {
        get throws {
            try .run("twoDevices", configuration: .init(devices: [.east, .west]), checking: [.NonnegativePhase])
        }
    }
}
```

Both devices start at zero. After one `.advance(process: .east)`, east is at
one and west is still at zero. `NonnegativePhase` checks that every device's
phase stays at or above zero. A different set of device IDs uses the same Swift
`State` and `Action` types. The model stores IDs so it can describe a device
without storing an app object.


```swift
let configuration = try DeviceContract.Machine.Configuration(devices: [.east, .west])
var machine = try DeviceContract.Machine.makeMachine(configuration: configuration)
try machine.send(.advance(process: .east))
let firstPhase: Int? = machine.state.phase[.east]
```

The checker treats members as distinct unless the model explicitly declares
and justifies symmetry. A collection or process population alone never enables
symmetry reduction. See [DSLDesign.md](DSLDesign.md) for the configuration and
symmetry contracts.

## Records and ordered collections

Readers–Writers uses a queue because the order in which requests arrive matters.
It uses sets for the current readers and writers because membership matters there.
A request carries two named fields, so the machine exposes a Swift record.

```swift
try machine.send(.enqueueReadRequest(actor: 2))
let request = machine.state.requestQueue.first
// request?.kind == .read and request?.actor == 2
```

The generated TLA action is `TryRead(2)`. It appends the record
`[kind |-> "read", actor |-> 2]`. The upstream specification uses the pair
`<<"read", 2>>`. For this port the comparison uses position one as `kind`
and position two as `actor` on upstream graph input. Queue order and the
action label carry through to the comparison. The application and generated
TLA both use the named fields.
