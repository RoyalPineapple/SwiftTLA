# Proposal: check two machines together

Status: the pair implementation is in use. The example below uses the current struct authoring surface. “As built” records the first version's behavior.
The trace in section 6 was an estimate. The real trace is in "As built".

## The problem

A *machine* is the state machine that SwiftTLA generates from one `@TLAModel`.
An *effect* is a request that a step sends out. An *action* is an event that a machine takes in.
Today each machine is checked alone. The link between the central and a device is hand-written Swift that no check sees.
Example: `Bluetooth.centralManagerDidUpdateState` calls `device.didDisconnect()`.

## 1. What the author writes

A third model names the two machines and the wires. A *wire* says "this effect of A arrives as this action of B".
Declare the wires and checks in the pair's typed `@PairBuilder` method.

```swift
@TLAModel
public struct BluetoothLink {
    @TLAModel(effects: CentralEffect.self) public struct Central { /* actions and state */ }
    @TLAModel(effects: DeviceEffects.self) public struct Device { /* actions and state */ }

    @PairBuilder
    static func pair(central: MachineInPair<Central>, device: MachineInPair<Device>, link: PairLink) -> [any PairComponent] {
        Deliver(device.effects.requestLink, to: central, as: .linkRequested)
        Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)

        Always("LiveDeviceNeedsRadio") {
            !link.isQuiet || device.state.phase == .disconnected
                || central.state.phase == .poweredOn || central.state.phase == .scanning
        }
    }
}
```

See the [complete Bluetooth model](../../Examples/ApplePlatformExamples/Sources/Bluetooth/BluetoothLink.swift) and the [connection and reset example](CheckingMachinesTogether.BluetoothSketch.md).
An effect with no wire still goes to the app's receiver. An action with no wire still comes from the outside world.
The two models must sit inside the pair's declaration, because a Swift macro reads only the declaration it is attached to (`ModelExpansion.swift`).

## 2. What the pair means

The state of the pair is: the state of A, the state of B, and one *queue* for each direction (A to B, B to A).
A queue is a waiting line of messages. The first message in is the first out.
One *step* of the pair is exactly one of these:

- A takes one of its own steps. Its wired effects join the back of the A-to-B queue, in the order the step issued them.
- B does the same.
- *Delivery*: the front message leaves a queue, and the receiver takes the mapped action. This is one step, all or nothing.

The checker tries every order of these steps. This is called *interleaving*.

| Question | Default | The author can change it |
|---|---|---|
| Order | Kept, per direction | No |
| Lost or duplicated | Never | Not in the first version |
| Delayed | Yes, for any length of time | No |
| Queue size | 2 messages. When a queue is full, a step that adds to it waits for a delivery | `static let queueCapacity = n` in the enclosing pair struct, where `n` is a positive integer literal |
| Receiver cannot accept the front message | Reported as a failure | `unaccepted: .discard` on that wire |
| Wired action also sent by the outside world | Allowed | Not in the first version |

The defaults follow today's run time. `TransitionEffectSession.send` commits the step, then delivers in order. A message that the receiver cannot accept throws (`EffectDeliveryOrderTests`).
"Any delay" is wider than the app: the outside world may act while a message waits. So a rule that holds in the check also holds in the app.
One built-in failure keeps that true: a single step that issues more messages than an empty queue holds.

## 3. How it is checked

**Recommended: build one combined model inside the compiler.**
A new pure pass takes the two parsed models and the wires, and returns one ordinary model: both sets of variables, every step, two queue variables, and one delivery step per wire.
Then the existing lowering, Swift emitter and TLA+ renderer run unchanged. The native search and the TLA+ export come for free, and TLC stays the independent witness.

- Precedent: `TLASpec+Building.swift` already adds the hidden variable `$swiftTLA.effects` and resets it at the start of each step. The queues are the same idea, without the reset.
- `AlgorithmLowering.swift` already turns several processes into interleaved steps of one model. Paired effects use independent `@Action` methods.
- `PairedSpecificationSyntax.swift` reads the typed pair method and `PairedModelSource.swift` resolves the nested models, rules and wires.

**Rejected: search the product of two generated machines at run time.**
It needs no nesting: one generic type over the protocol in `ReachabilityGraph.swift`.
But it gives no TLA+ for the pair. To get it, the queue rules must be written a second time on the export path (`render(validation:linking:)` in `ModelSourceCompiler.swift`), and two copies can disagree.
Rules over both states would also need another representation for formal export.

## 4. What the author can state

- *Invariant* (a rule that holds in every reachable state) over both states: `Always`, as above. `link.isQuiet` means both queues are empty.
- "Every request is eventually answered": `LeadsTo("RefusalArrives", refused, device.state.phase == .disconnected)`. This needs *fairness*: the promise that a waiting delivery does happen.
- Two built-in checks, with no text from the author: no message arrives that the receiver cannot accept, and no single step overfills a queue.

## 5. How the checked wiring runs in the app

The pair is a normal generated machine, so the app runs *that* machine, not two machines and glue.
`BluetoothLink.Machine.connect { … }` returns one `TransitionEffectSession`. The app sends `.central(.poweredOff)` or `.device(.connect)`.
After each commit, the session runs the waiting delivery steps until both queues are empty. Then it calls the app's receivers for the unwired effects.
Delivery steps are not in the public `Action`, so the app cannot send or skip one.
Limit: one actor. The session stays on the actor that connects it, and both models of the pair run there. The generated `Actor` (`SwiftEmitter+Actor.swift`) has no effects today, and stays as it is.

## 6. The seeded bug

Rule: when no message waits, a device that is not disconnected needs a powered radio.
Seed: delete `effects.connectionsLost()` from the central's `resetting` step. Four other steps still have it.
The central alone passes: its only rule is "can scan". The device alone passes: `disconnect` is always possible.
The pair should fail with this trace (my estimate of the text):

```
COUNTEREXAMPLE
LiveDeviceNeedsRadio  VIOLATED
From central.phase = unknown, device.phase = disconnected, link quiet
.central(.poweredOn) → central.phase = poweredOn
.device(.connect) → device.phase = connecting · queued requestLink
deliver requestLink as .central(.linkRequested) → link quiet · requested openConnection
.device(.connected) → device.phase = connected
.central(.resetting) → central.phase = resetting, device.phase = connected, link quiet
```

## 7. What this does not notice

- Real radio timing. Delay has no length here, so timeouts and retries are not checked.
- A third party. CoreBluetooth stays outside, and the delegate code that maps its callbacks to actions stays hand-written.
- Payloads other than `Int`, `String` and `Bool` (`TransitionEffectObservation.Argument`).
- More than one device. The app has many devices for one central; this design has one.
- Bugs that need more waiting messages than the queue size.
- A receiver that answers later from a `Task`, or a session released early.

The [connection and reset example](CheckingMachinesTogether.BluetoothSketch.md#what-the-original-sketch-identified) records the two issues that motivated the wired design.

## Questions for the owner

1. May the two models move inside the pair's declaration? **Yes.**
2. Is a message that the receiver cannot accept a failure by default? **Yes**, with `.discard` written per wire.
3. Are deliveries fair by default? **Yes.** The generated session always drains. This is an exception to "no fairness unless declared".
4. May the outside world still send a wired action? **Yes.** The radio also reports `disconnect`.
5. May outside events happen between a send and its delivery, with a queue of 2? **Yes.** It finds the delay races. The other choice is "deliver everything first": exactly today's main-actor order, but blind to those races.
6. Is one central with one device enough to start? **Yes**, to prove the check. The app needs many devices before it can use the generated wiring.
7. May the example change so that the device asks the central to connect? **Yes.** Without it the rule in section 6 fails for a real reason.
8. Loss and duplication options? **Not now.** In-process delivery does neither.
9. Main actor only? **Yes**, for the first version.

## As built (first version)

One pair, main actor only, payloads `Int`, `String` and `Bool`. A state field of a model in a pair is `Int`, `Bool`, `String` or an enum of that model.

- **Generated names.** `Pair.Interleaving` is the checked machine: an ordinary generated machine whose actions are `central_poweredOn`, `device_connect`, `deliver_device_requestLink`, `discard_central_connectionsLost` and so on. `Pair.Machine` is what the application runs. Its `Action` is `.central(…)` or `.device(…)` only, its `State` holds each model's own typed `State`, and one `send` takes the step and then runs the waiting deliveries until both queues are empty. `Pair.Machine.checkReport` and `Pair.Machine.ValidationScenario` check `Interleaving`.
- **Receivers.** `connect` takes a tuple with one receiver for each role: `(central: { effect in … }, device: driver)`. A model without effects has `()`. Only unwired effects reach a receiver.
- **A wire with arguments** uses a generated delivery reference such as `as: Log.Action.Delivery.record`. The reference identifies the receiver's authored action and checks the payload types in their declared order. Use `as: .name` for a receiving action with no arguments.
- **`Always("Name") { … }`** in a pair is an invariant, like `Invariant`. A failure gives the short trace.
- **A wired action checks its condition before any update.** Put `require` checks at the beginning of a struct action. A conditional update can use `if`.
- **One method for each action.** The central's `linkRequested` action uses a Swift `if` to choose between opening the connection and delivering a loss notice.
- **The outside world may send any action of either model at any time**, also a wired one (owner question 4). A rule of the form "the receiver's state implies the sender's state" therefore fails unless the receiver's step is harmless when sent alone.
- **A step from an empty queue never waits**, so that `NoQueueOverfill` can report a step that issues more than the queue holds.
- **The seeded bug's real trace** (Bluetooth models, native check): `.central_poweredOn`, `.device_connect`, `.deliver_device_requestLink`, `.central_resetting`. The device does not need to reach `connected`: a connecting device already breaks the rule.
- **Not built:** many devices for one central. The Bluetooth app still passes the two wired messages by hand, once for each device.

## As built (systems)

A system is a `@TLAModel` struct that holds one or more member models, one `@Wiring` property and its own claims.

- **Members are ordinary models, declared anywhere** (`private(set) var device = Device()`, with `Device` at file scope, in another file, or nested). The macro reads only the system's own syntax: the roles, the member types as written, the wires and the claims. Everything a member declares reaches the system through the member's types: `Device.Action`, `Device.Machine.SystemEffects` and `Device.Machine`.
- **The system runs its members' own generated machines.** `@TLAModel` gives every parameterless, process-free model of `@Action` steps a `SystemMemberMachine` conformance. The system's generated `Interleaving` is `SwiftTLA.SystemMachine<_SwiftTLASystem>`: a member's step is a step of the member's generated machine, the same body the member runs alone. No pass combines a system into one formal model, so the TLA+ export of a system reports "not supported yet".
- **A wire** is `Wire(\.phone, .pairRequest, to: \.device, .pairRequested)`. The effect is a generated `PhoneOutRequests.Effect` member. The receiving action is a case of the receiver's `Action`, or `Log.Action.Delivery.record` for a wire with a payload. Swift cannot name an unapplied mutating method, so `Device.pairRequested` is not a spelling.
- **Swift checks each wire.** The key paths name members; the effect is one of the sender's effects; the action is one of the receiver's actions; both members are `SystemMemberMachine`s. A wire with a payload passes the effect's generated `_Payload` function beside the receiver's `DeliveryAction`, so Swift checks that both take the same values. The macro still checks the rules that are about the system's own syntax: at most one wire for each effect, no state or actions of its own, no members in a collection, no lossy wire, no claim named after a built-in check, and a nested member that is a system or has a `@Process`.
- **One queue per wire**, FIFO, at most two messages, delivered in its own weakly fair step. A refused message waits; `unaccepted: .discard` drops it instead.
- **Every decision of the system is the engine model `SystemScheduling`** (`Sources/SwiftTLAEngineModels/SystemScheduling.swift`), checked alone with boxes and wires as numbers: which delivery is enabled, what it does to the queues, which steps the capacity admits, and, when the system runs, which enabled delivery runs next (round robin). `SystemMachine` keeps only the members' states and the queues, and carries out the model's answers. `run(_:)` takes an outside input and then the deliveries the model picks until it answers that the system is quiet; every such run is one of the checked orders.
- **A wired receiving action is not a system input.** Only the wire takes it. An unwired effect is a system output, and an unwired action is a system input.
- **Member claims** are checked in the system and reported as `device.neverBoundTwice`. A system's own claims are the author's properties, read from the system struct built from the members' structs.
- **Not built:** the TLA+ export of a system, members in a collection, a system as a member, lossy wires, members with a `@Process` or a Configuration, and running a system in an app beyond `Interleaving.run(_:)` (`System.Machine` only names the checked machine's `Action`, `Property` and `ValidationScenario`).
