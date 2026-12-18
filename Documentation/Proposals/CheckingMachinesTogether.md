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

```swift
@TLAModel
struct Pairing {
    private(set) var phone = Phone()
    private(set) var device = Device()
    private(set) var server = Server()

    @Wiring var wires: Wires<Self> {
        Wire(\.phone, .pairRequest, to: \.device, .pairRequested)
        Wire(\.device, .check, to: \.server, .check)
        Wire(\.server, .allowed, to: \.device, .allowed)
        Wire(\.server, .denied, to: \.device, .denied)
        Wire(\.device, .accepted, to: \.phone, .paired)
        Wire(\.device, .refused, to: \.phone, .rejected)
        Passthrough(\.phone, .tapPair)
        Passthrough(\.server, .block)
    }
}
```

### Three words

A wiring has three words, and one rule of cost: **the wait is owned by the receiving action; a passthrough never waits.**

| Word | Meaning | Queue |
|---|---|---|
| `Wire(\.a, .effect, to: \.b, .action)` | An effect of `a` arrives as an action of `b`. | Yes. One FIFO queue per wire; delivery is a step of its own. |
| `Passthrough(\.member, .x)` | The member's action `x` is an action of the system, or its effect `x` is an effect of the system, with the same name and values. | No. The same step. |
| `Passthrough(\.member, .x, as: "name")` | The same, under the public name `name`. | No. |
| `Ignored(\.member, .a, .b, ...)` | These effects of the member are dropped on purpose. | No. |

- **Outputs are exhaustive.** Every effect of every member appears in exactly one `Wire` (as its source), `Passthrough` or `Ignored`. Swift reports an effect that the wiring leaves out, and names it, also when the member is declared in another file or package. There is no "ignore all".
- **Inputs are not exhaustive.** A member's action that no line names is never called. A member's action is an outside input only through a `Passthrough`. The system's `Action` has one member for each passed-through action, under its public name (`.tapPair`, or the `as:` name), and the deliveries and discards of the wires (`.deliver_phone_pairRequest`, `.discard_bell_ring`). `Pairing.Interleaving.send(.paired)` does not compile.
- **Outputs leave under their public name.** A passed-through effect leaves the system in the step that made it, with its values: `run(_:)` returns it, and a checked step carries it. An ignored effect leaves no trace.
- **Members stay readable, never drivable**: `private(set) var phone = Phone()`. Claims read them.
- **The macro checks the lines' syntax**: the key paths name members; an `as:` name is a string literal and a valid Swift identifier; a public name is used once in a system; a member's effect is named in one line only (two words, or one word twice, is an error).

### How Swift checks what the macro cannot see

The macro reads the system's own syntax only, so it cannot tell whether `.x` in a `Passthrough` is an action or an effect.
Swift decides:

- Every member's machine declares `SystemActions`: one instance member for each of its actions. An action without arguments is a `SystemAction` (its value); an action with arguments is a call type that the member's own macro writes, with the action's labels and types (`callAsFunction(value: Int)`); any other name falls through `@dynamicMemberLookup` to `SystemNoAction`. A wired model's `SystemActions` lift the entry of each of its `Passthrough` lines into its own `Action` (`_lifted`), so a name means the same at every depth.
- The system's `Action` has a case `_input_x(Member.Machine.Action)` for each passthrough `x`, and declares `public static let x = SystemActions().x._value`: the action itself, a call that takes the member's arguments (`.record(value: 2)`, with the member's own labels), or `SystemEffectName`, which is no `Action`. So only a passed-through action can be sent.
- The tables use the same entries: `SystemPassthrough(member:_:_:written:name:action:memberAction:)` is an outside input for an action, an outside input at each of the member's own candidates of the kind for an action with arguments, and an output for an effect.
- A `Passthrough` line names a member's action with arguments through the static members of `SystemActions`, one for each such action: `.record` is not a value of the member's `Action`, where it is a case constructor.
- `@Effects` declares a protocol `_EveryEffect` in its `Requests` type with one associated type for each effect. The system declares, for each member, a private type of that protocol with `typealias name = SwiftTLA.SystemNamed` for each name its wiring gives the member. A forgotten effect is a missing associated type: Swift's error names it. A passed-through action is one more alias, which the protocol does not ask for. A switch over the effects would reject the action names, which the macro cannot leave out.
- A wired model's `_EveryEffect` has an associated type for each passthrough, with a default: `SystemNamed` for an action, which the holder need not name, and `SystemUnnamedEffect`, which is not a `SystemNameMark`, for an effect. A probe type per line (`static let value = Effect.x`) lets Swift infer which: `_systemOutput` gives `Effect.x` the family's `Effect` type only when the member has no action `x`. A forgotten passed-through effect is reported as "default type ... for associated type 'x' ... does not conform to 'SystemNameMark'".

A member whose action and effect have the same name cannot pass either through: `.x` names both, and Swift reports it as ambiguous. Rename one.

### The rest, as before

- **Members are models, declared anywhere** (`private(set) var device = Device()`, with `Device` at file scope, in another file, or nested): a model of `@Action` steps or a wired model (see "Nesting"). Everything a member declares reaches the system through the member's types: `Device.Machine.Action`, `Device.Machine.SystemEffects` and `Device.Machine`.
- **The system runs its members' own generated machines.** `@TLAModel` gives every parameterless, process-free model of `@Action` steps, and every wired model, a `SystemMemberModel` conformance, whose `Machine` is a `SystemMemberMachine`. The system's generated `Interleaving` is `SwiftTLA.SystemMachine<_SwiftTLASystem>`: a member's step is a step of the member's generated machine, the same body the member runs alone. No pass combines a system into one formal model, so the TLA+ export of a system reports "not supported yet".
- **A wire with a payload** passes the effect's generated `_Payload()` function beside the receiver's `DeliveryAction` (`Log.Action.Delivery.record`), so Swift checks that both take the same values. `_Payload` gives `SystemNoPayload` for any other name, so that a wired model can write a payload line for each `Passthrough` without knowing whether it names an effect.
- **One queue per wire**, FIFO, at most two messages, delivered in its own weakly fair step. A refused message waits; `unaccepted: .discard` drops it instead.
- **Every decision of the system is the engine model `SystemScheduling`** (`Sources/SwiftTLAEngineModels/SystemScheduling.swift`), checked alone with boxes and wires as numbers. `SystemMachine` keeps only the members' states and the queues, and carries out the model's answers. `run(_:)` takes an outside input and then the deliveries the model picks until it answers that the system is quiet.
- **Member claims** are checked in the system and reported as `device.neverBoundTwice`, and a claim two walls in as `home.device.neverBoundTwice`. A system's own claims are the author's properties, read from the system struct built from the members' structs.
- **Not built:** a payload `Wire` into a wired model (it has no `Action.Delivery`), the TLA+ export of a system, members in a collection, lossy wires, members with a `@Process` or a Configuration, an own action that reads or calls a member (see "Own state and actions"), and running a system in an app beyond `Interleaving.run(_:)`.

### Nesting

There is one kind of thing, a model. A wired model is a member of another model like any other, to any depth: a city holds homes, a home holds a phone.

```swift
@TLAModel
struct Remote {
    private(set) var button = Button()
    @Wiring var wires: Wires<Self> {
        Passthrough(\.button, .tap)
        Passthrough(\.button, .pressed)
    }
}

@TLAModel
struct House {
    private(set) var remote = Remote()
    private(set) var room = Room()          // passes its bulb's `switchOn` through
    @Wiring var wires: Wires<Self> {
        Wire(\.remote, .pressed, to: \.room, .switchOn)
        Passthrough(\.remote, .tap)
    }
}
```

A member is three things: its **inputs** (its actions), its **effects** (its requests), and its **inside steps**, the steps it takes with no outside input. A model of `@Action` steps has no inside step. A wired model's inputs are its passed-through actions, its effects its passed-through effects, and its inside steps the deliveries and discards on its wires, then the inside steps of its own members. A member's `@Process` turns will be inside steps too (`SystemMemberMachine._systemInsideSteps`).

- **One wait.** A message crosses any number of walls in the step that made it, waits exactly once on the one `Wire`, then crosses any number of walls in the step that delivers it. In `House`, `tap` takes the button's step and queues `pressed` on the house's wire; the delivery takes the room's `switchOn`, which is the bulb's. Wiring the button to the bulb directly (`FlatHouse`) gives the same states and steps (`NestedWiredModelTests`).
- **Inside steps are numbered** for `SystemScheduling`: first the system's own wires, `1...wires`, then each member's inside steps, member by member. A member's inside steps are, to the model, process steps (`wires + 1 ... wires + processes`): `processes` is the number of the members' inside steps. A running system therefore schedules each wire at every depth round robin, as one step of the top model.
- **Generated names.** The system's `Machine` is its `Interleaving`. The system's `Action` has a case `_inside_role(Member.Machine.Action)` for the inside steps of each member, named in a formal call `role_deliver_...`, and a case `_input_x(Member.Machine.Action)` for each passthrough. A trace shows a passed-through action by its public name and the member's arguments: `.keep(value: 2)`. Its `SystemEffects` declare an `Effect` member for each passed-through effect: `_systemOutput` has one overload for a name that is no action and others for an action, so only an effect is an `Effect` that a model holding it can name.
- **Fairness.** Every delivery is weakly fair at every depth: an inner wire's condition is `role.deliver_sender_effect`.
- **Reports.** A state is shown as `remote.button: ... · room.bulb: ... · remote.pressed waits: pressed()`; a field of a member of a member is projected as `remoteButtonPresses`, an inner queue as `home_queue_phone_pairRequest`.

- **Every passed-through effect of a wired member is named.** A wired model's macro sees `Passthrough(\.device, .lowBattery)` and cannot tell an effect from an action. Its `_EveryEffect` has an associated type for every passthrough, whose default Swift infers from the line's probe: an action has a default that satisfies the protocol, an effect has none (see "How Swift checks what the macro cannot see"). A model holding it that forgets the effect does not compile, and the error names it (`NestedWiredModelTests`).
- **A passed-through action keeps its arguments.** `Passthrough(\.meter, .record)` with `record(@In(0...2) value: Int)` gives the outer model the action `.record(value:)`, sent as `try home.send(.record(value: 2))`, as the member's own action is, at any depth and under an `as:` name. The checker explores it at each of the member's own candidates of `record`: the member machine's `actionCandidates()` gives them.

**Needed in `SystemScheduling`.** The model's process steps do not send: `pick` adds a reply only for a delivery. An inner inside step can send on an outer wire (an inner delivery whose receiver's effect is passed out to an outer `Wire`). The model needs, for each process step, the wire its turn sends on (zero: none), set by the environment like `replies` (with `answer` extended to process steps whose box is the wire's sender), and `enabledSteps` and `pick` to apply `admits` and append that reply for a process step as for a delivery. `SystemMachine` already applies `admits` to every inside step's requests.

### Own state and actions next to the members

There is no separate system kind. A model's wiring is how it composes its members, and the same struct may have state, `@Action` methods and an `@Effects` family of its own:

```swift
@TLAModel(effects: AlarmOut.self)
struct AlarmHome {
    private(set) var level = 0                 // own state
    private(set) var sensor = HomeSensor()     // members: the wiring names them
    private(set) var siren = HomeSiren()

    @Action mutating func batteryWarning() throws {
        try require(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try require(level == 1)
        level = 2
    }

    @Invariant var ringsOnlyAfterWarning: Bool { !siren.ringing || level >= 1 }

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: .batteryWarning)   // a member's effect to an own action: one wait
        Wire(.alarm, to: \.siren, .ring)                   // an own effect to a member's action: one wait
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}
```

- **The own part is one more box**, the first, with the role `self`. `@TLAModel` compiles the struct twice from the same syntax: the own part through the pipeline of a model of `@Action` steps, from the struct with its members, its wiring and its claims blanked out (every offset stays the author's, so a diagnostic points at the authored code), and the wiring as before, with the own part's machine, `AlarmHome.OwnMachine`, as the box `self`. `SystemMachine` needs nothing new: the own box is a member whose role is `self`. A model with own state and no wiring is the plain model it always was.
- **A member is a stored property that a wiring line names.** Every other stored property is own state. A stored model that no line names is an error: the own part's reader asks to name it in the `@Wiring`. A model with members and own state needs `@Action` methods of its own.
- **Own actions are inputs** of the model, under their own names, with no `Passthrough` line: they are its own face. **Own effects that no `Wire` carries leave the model** under their own names. Both are, inside, passthroughs of the box `self`, so the model's `Action`, `SystemEffects`, `SystemActions` and `_EveryEffect` list them next to the passed-through ones, and a model holding it wires, passes through or ignores them like any other (`AlarmEstate` holds `AlarmKeeper`). An own action or effect and a passthrough cannot share a public name, and an own action and an own effect cannot share one either.
- **Every effect of the own family is wired or requested.** The macro finds the own outputs in the own part's `effects.name(...)` requests. Swift checks that the wires and the requests together name every effect of the family: an effect that the model declares and neither requests nor wires is reported as a missing associated type of `_EveryEffect`.
- **`Wire` with an own end** is queued like every wire. `Wire(\.sensor, .lowBattery, to: .batteryWarning)` and `Wire(.alarm, to: \.siren, .ring)` find the own `Action` and the own effect family through the model's `Machine` (`OwnAction`, `OwnEffect` of its specification). A payload wire to an own action names `Model.Action.Delivery.name`, as to a member.
- **The authored step of an own action runs the author's method on the real struct.** The loading initializer sets the own state and leaves the members at their declared starts, which an own action does not read. A claim reads the whole struct: `load` starts from the own part's struct and sets each member, so a claim reads the own state and the members' state by one route.
- **State and reports.** The state is the own state, then each member's, then the queues: `self: level: 1 · sensor: ... · siren: ... · self.alarm waits: alarm()`. A field of the own part is projected as `selfLevel`, its wire's queue as `_queue_self_alarm`, its delivery as `deliver_self_alarm`. Held by another model, the own part is `keeper.self`.
- **Phase A: an own action uses its own state only.** An own action or helper that names a member (`phone`, `self.phone`, `\.phone`) is a macro error: "an action of this model cannot use its member 'phone' yet; wire to it or pass its action through".

**Phase B (not built): an own action that reads or calls a member.** `try right.mute()` inside an own action makes one step of two boxes: the own box and the member, both changed at once, and the member's requests routed like the step's own. It needs: the loading initializer to load the members the action reads (from their machines' states, not their defaults); a step of the own box whose successor carries the members it changed, so the system step writes several boxes (`SystemMemberStep` holds one); a rule for what a member's action does when it is not enabled inside an own action (the step is not enabled, as with `require`); and a rule for a member's requests made inside an own action (routed as if the member made them, in the same step). The engine model `SystemScheduling` is unaffected: such a step is still one outside input or one delivery.

