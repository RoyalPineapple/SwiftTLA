# Typed collections in SwiftTLA models

The device model accepts a nonempty set of devices. Each device has its own phase.
The struct takes the population as a configuration input and stores each phase
in a `TotalMap`. The initializer gives each configured device phase zero.

```swift
let devices: Set<DeviceID>
private(set) var phase: TotalMap<DeviceID, Int>

init(devices: Set<DeviceID>) {
    self.devices = devices
    phase = TotalMap(keys: devices, repeating: 0)
}
```

The process runs one turn at a time for each configured device.

```swift
@Process private static func advanceDevices(@In(\Self.devices) device: DeviceID) async throws {
    while true { try await advance(device) }
}

@TLAName("advance") @Step private mutating func advance(_ device: DeviceID) {
    phase[device] += 1
}
```

The two devices start at zero. Stepping the east process increments only its phase.

```swift
let configuration = try DeviceContract.Configuration(devices: [.east, .west])
var machine = try DeviceContract.Machine.makeMachine(configuration: configuration)
try machine.step(.advance(process: .east))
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

Use a `TotalMap` when the keys of a map never change. You give every key a
value when you make the map. `map[key]` returns the value, not an optional.
Models do not use force unwraps.

A `TotalMap` exports to TLA+ as a function.

| Swift | TLA+ |
|---|---|
| `TotalMap<K, V>` | a function |
| `TotalMap(keys: ks) { k in v }` | `[k \in ks \|-> v]` |
| `TotalMap(keys: ks, repeating: v)` | `[k \in ks \|-> v]` |
| `TotalMap { k in v }`, `TotalMap(repeating: v)` (the key is a `CaseIterable` enum) | `[k \in {…} \|-> v]` |
| `#anyOf(TotalMap.all(from: ks, to: vs))` | `m \in [ks -> vs]` |
| `m[k]` | `m[k]` |
| `m[k] = v`, `m[k].field = v`, `m[a][b] = v`, `m[k].insert(x)` | `[m EXCEPT ![k] = …]` |
| `m.keys`, `m.values`, `m.count`, `m.mapValues { … }` | `DOMAIN m`, … |

A read or a write with a key that is not in the map crashes. You cannot add or
remove a key. If keys come and go, use a dictionary.

Read a dictionary with `m[k, default: v]` when a key may be absent. The
formal expression selects `m[k]` when `k` belongs to `DOMAIN m`, and `v`
otherwise.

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

An action changes an array or a set in place, as any Swift method does.

| Swift | TLA+ |
|---|---|
| `a.append(x)`, `a.append(contentsOf: b)` | `Append(a, x)`, `a \o b` |
| `a.insert(x, at: i)` | `SubSeq(a, 1, i) \o <<x>> \o SubSeq(a, i + 1, Len(a))` |
| `a.removeFirst()` | `Tail(a)` |
| `a.removeLast()` | `SubSeq(a, 1, Len(a) - 1)` |
| `a.remove(at: i)` | `SubSeq(a, 1, i) \o SubSeq(a, i + 2, Len(a))` |
| `s.insert(x)`, `s.formUnion(t)` | `s \union {x}`, `s \union t` |
| `s.remove(x)`, `s.subtract(t)` | `s \ {x}`, `s \ t` |
| `s.formIntersection(t)` | `s \intersect t` |

A set change takes a set: write `s.formUnion(Set(a))` for an array `a`.

These calls are statements. To use the value that `removeFirst()`, `removeLast()`
or `remove(at:)` takes out, read it first, such as `let next = a[0]`. An index outside the
array, or a removal from an empty one, crashes as it does in Swift.
