# Bluetooth connection and reset model

The [BluetoothLink example](../../Examples/ApplePlatformExamples/Sources/Bluetooth/BluetoothLink.swift)
implements [the paired-machine proposal](CheckingMachinesTogether.md). The central and device
are nested `@TLAModel` structs. Each owns its phase and effect family. The pair's `@PairBuilder`
method connects the effects to their receiving actions.

The device starts a connection by requesting a link.

```swift
@Action("connect") mutating func connect() throws {
    try require(phase == .disconnected)
    phase = .connecting
    effects.requestLink()
}
```

The central handles the request and reports when its radio resets.

```swift
@Action("linkRequested") mutating func linkRequested() {
    if phase == .poweredOn || phase == .scanning {
        effects.openConnection()
    } else {
        effects.connectionsLost()
    }
}

@Action("resetting") mutating func resetting() throws {
    try require(phase != .resetting)
    phase = .resetting
    effects.connectionsLost()
}
```

The pair declares two wires. A device that is already disconnected discards a loss notice.

```swift
Deliver(device.effects.requestLink, to: central, as: .linkRequested)
Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)
```

Delete `effects.connectionsLost()` from `resetting` to reproduce the seeded failure of
`LiveDeviceNeedsRadio`. The [Bluetooth example guide](../../Examples/ApplePlatformExamples/README.md#the-central-and-a-device-checked-together)
shows the checked rule and the command-line exercise.

## The app side

```swift
var machine = try BluetoothLink.Machine.makeMachine()
try machine.send(.central(.poweredOn))
try machine.send(.device(.connect))
```

A send through the paired machine drains its wired deliveries. To perform the unwired work,
connect an effect session with a receiver for each model.

## What the original sketch identified

These two issues came from reading the separate central and device models.

1. **Connect with the radio off.** In the original `PeripheralModel`, `connect` needs only `phase == .disconnected`.
   Nothing ties it to the central. A device can go to `connecting` while the central is `poweredOff`, and stay there.
   The app hides this: `Bluetooth` removes its devices when the radio goes off. A caller that keeps a `Device` can still do it.
   In the paired design, the device asks and the central answers.
2. **A disconnect that the device cannot accept.** `disconnect` needs `phase != .disconnected`.
   When the radio goes off, the central tells every device, also one that is already disconnected.
   The original `Device.didDisconnect` hid this with `if isEnabled(.disconnect)`. In the pair, the author must write `unaccepted: .discard`, or the check reports it.

## Why the rule holds in the modeled pair

The argument follows the queued messages. The device leaves `disconnected` only through `connect`, which queues `requestLink`.
While that message waits, the link is not quiet. When it arrives and the radio is off, the central queues `connectionsLost`.
Each step that turns the radio off also queues `connectionsLost`. The link is quiet again only after the device took `disconnect` or was already disconnected.
One race stays legal and is worth a look: an old `connectionsLost` can end a new connection attempt after the radio is on again.
The rule above does not forbid that. A second rule could.
