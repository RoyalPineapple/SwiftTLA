# Typed collections in `#spec`

The device model accepts a nonempty set of devices. Each device has its own phase.
The model declares the population in `Configuration` and stores each phase in `State`.

```swift
struct Configuration {
    @TLADomain(NonEmptySubsets(of: DeviceID.all.assuming(FormalSet<DeviceID>.self)))
    let devices: FormalSet<DeviceID>
}
struct State { var phase: FormalDictionary<DeviceID, Int> }
enum Action: Hashable, Sendable {
    case advance(on: DeviceID)
    @TLAName("Terminating") case terminated
}
```

Inside the spec, the algorithm assigns a step to each configured device.

```swift
Algorithm("advance") {
    Each(config.devices) { device in
        Do(Action.Label.advance) {
            state.phase[device] += 1
            Goto(Action.Label.advance)
        }
    }
}
```

The two devices start at zero. Sending one action to east increments only its phase.

```swift
let configuration = try DeviceContract.Configuration(devices: [.east, .west])
var machine = try DeviceContract.Machine.makeMachine(configuration: configuration)
try machine.send(.advance(on: .east))
let eastPhase = machine.state.phase[.east]  // 1
let westPhase = machine.state.phase[.west]  // 0
```

The same configuration selects the population for a validation. The external client
also checks that an empty population is rejected and that the formal action carries
the same device as the Swift call. [Compiling device example](../Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/ConfiguredPopulationConsumer.swift)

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
