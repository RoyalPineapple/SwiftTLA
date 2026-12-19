# Typed collections in SwiftTLA models

The device model accepts a nonempty set of devices. Each device has its own phase.
The struct takes the population as a configuration input and stores each phase
in a dictionary. The initializer gives each configured device phase zero.

```swift
let devices: Set<DeviceID>
private(set) var phase: [DeviceID: Int]

init(devices: Set<DeviceID>) {
    self.devices = devices
    phase = Dictionary(uniqueKeysWithValues: devices.map { device in (device, 0) })
}
```

The process runs one turn at a time for each configured device.

```swift
@Process private static func advanceDevices(@In(\Self.devices) device: DeviceID) async throws {
    while true { try await advance(device) }
}

@TLAName("advance") @Step private mutating func advance(_ device: DeviceID) {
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

The same configuration selects the population for a check. The external client
also checks that an empty population is rejected and that the formal action carries
the same device as the Swift call. [Compiling device example](../Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/ConfiguredPopulationConsumer.swift)

The native checker keeps these devices distinct. Formal symmetry requires an
explicit declaration or an eligible equality-only key domain. See the
[configuration and symmetry contracts](ModelAuthoring.md#fairness-and-symmetry).

## Maps with fixed keys: `TotalMap`

The device population never changes after `init`, so every read of `phase` above
must find its key, and `phase[device]!` says so with a force unwrap. A model has
no force unwraps. Store a map whose keys are fixed in a `TotalMap` instead: every
key gets a value when the map is made, the key set never changes, and a read
returns the value itself.

```swift
private(set) var phase: TotalMap<DeviceID, Int>

init(devices: Set<DeviceID>) {
    self.devices = devices
    phase = TotalMap(keys: devices, repeating: 0)
}

@TLAName("advance") @Step private mutating func advance(_ device: DeviceID) {
    phase[device] += 1
}
```

A `TotalMap` is the dictionary with the same entries: the same formal value, the
same checking and the same exported TLA+. Each spelling below exports what its
dictionary spelling exports.

| `TotalMap` | Dictionary spelling | TLA+ |
|---|---|---|
| `TotalMap<K, V>` | `[K: V]` | a function |
| `TotalMap(keys: ks) { k in v }` | `Dictionary(uniqueKeysWithValues: ks.map { k in (k, v) })` | `[k \in ks \|-> v]` |
| `TotalMap(keys: ks, repeating: v)` | the same, with `v` for every key | `[k \in ks \|-> v]` |
| `TotalMap { k in v }`, `TotalMap(repeating: v)` | the same, over every case of a `CaseIterable` key enum | `[k \in {…} \|-> v]` |
| `#anyOf(TotalMap.all(from: ks, to: vs))` | `#anyOf(Dictionary.all(from: ks, to: vs))` | `m \in [ks -> vs]` |
| `m[k]` | `d[k]!` | `m[k]` |
| `m[k] = v`, `m[k].field = v`, `m[a][b] = v`, `m[k].insert(x)` | `d[k] = v`, `d[k]!.field = v`, `d[a]![b] = v`, `d[k]!.insert(x)` | `[m EXCEPT ![k] = …]` |
| `m.keys`, `m.values`, `m.count`, `m.mapValues { … }` | the same members of a dictionary | `DOMAIN m`, … |

Reading or writing a key outside the map stops the program, as a failed force
unwrap does. A `TotalMap` has no `removeValue`, `updateValue` or `[k] = nil`: a
map whose keys come and go is a dictionary.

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
`[kind |-> "read", actor |-> 2]`. The application and the generated TLA+ both
use the named fields.
