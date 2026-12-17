# Typed collections in SwiftTLA models

The device model accepts a nonempty set of devices. Each device has its own phase.
The struct takes the population as a configuration input and stores each phase
in a dictionary. The initializer gives each configured device phase zero.

```swift
@TLADomain(NonEmptySubsets(of: Set<DeviceID>([.east, .west]).assuming(Set<DeviceID>.self)))
let devices: Set<DeviceID>
var phase: [DeviceID: Int]

init(devices: Set<DeviceID>) {
    self.devices = devices
    phase = Dictionary(uniqueKeysWithValues: devices.map { device in (device, 0) })
}
```

The process runs one turn at a time for each configured device.

```swift
@Process("advance")
static func advanceDevices(@In(\Self.devices) device: DeviceID) async throws {
    while true { try await advance(device) }
}

@TLAName("advance") mutating func advance(_ device: DeviceID) {
    phase[device] = phase[device]! + 1
}
```

The two devices start at zero. Sending one action to east increments only its phase.

```swift
let configuration = try DeviceContract.Configuration(devices: [.east, .west])
var machine = try DeviceContract.Machine.makeMachine(configuration: configuration)
try machine.send(.advance(process: .east))
let eastPhase = machine.state.phase[.east]  // 1
let westPhase = machine.state.phase[.west]  // 0
```

The same configuration selects the population for a validation. The external client
also checks that an empty population is rejected and that the formal action carries
the same device as the Swift call. [Compiling device example](../Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/ConfiguredPopulationConsumer.swift)

The native checker keeps these devices distinct. Formal symmetry requires an
explicit declaration or an eligible equality-only key domain. See the
[configuration and symmetry contracts](ModelAuthoring.md#fairness-and-symmetry).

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
