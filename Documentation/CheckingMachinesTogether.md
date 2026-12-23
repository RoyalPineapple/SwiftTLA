# Checking machines together

[Authoring guide](AuthoringGuide.md#composing-machines) · [Model authoring](ModelAuthoring.md) · [Generated machines](GeneratedMachines.md)

A phone asks a device to pair, the device asks a server, the server answers.
Each part is a model of its own. To check them together, write one more model
that holds them as members, and say in plain Swift what happens to each of
their outputs.

Tested copies of these models are in `Tests/SwiftTLATests/Semantics`
(`WiredSystemFixtures.swift`, `NestedWiredModelFixtures.swift`,
`OwnStateModelFixtures.swift`, `ProcessMemberModelFixtures.swift`,
`LinkedMemberFixtures.swift`, `PendingDeliveriesAndIdleFixtures.swift` and
`MemberCopiesFixtures.swift`) and `Tests/TestingTests/ChildProcessCheckFixtures.swift`,
each with a `…Tests.swift` file beside it.

## Owned and linked members

A member is a stored property whose value is another `@TLAModel`. Every member
carries one of two marks:

| Mark | Meaning |
| --- | --- |
| `@Owned` | The member is part of this model. Its own code may call the member's actions and read its state. What the member says is taken inside the same step. |
| `@Linked` | The member runs on its own. Send a one-way input with `$member.send(...)` or await a typed result in a process. What is sent to it, and what it says, is in flight: it arrives in a later step. |

A stored model without a mark is a compile error at its line.

```swift
@TLAModel
struct Pairing {
    @Owned private(set) var phone = Phone()
    @Owned private(set) var device = Device()
    @Owned private(set) var server = Server()

    @Action mutating func tapPair() throws {
        try phone.tapPair()
    }

    @Action mutating func block() {
        server.block()
    }

    @Outputs(of: \Self.phone)
    private mutating func phoneSaid(_ output: PhoneOut) throws {
        switch output {
        case .pairRequest: try device.pairRequested()
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: DeviceOut) throws {
        switch output {
        case .check: try server.check()
        case .accepted: try phone.paired()
        case .refused: try phone.rejected()
        }
    }

    @Outputs(of: \Self.server)
    private mutating func serverSaid(_ output: ServerOut) throws {
        switch output {
        case .allowed: try device.allowed()
        case .denied: try device.denied()
        }
    }

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }
}
```

`Phone`, `Device` and `Server` are ordinary models, each with its `@Outputs`
enum: they can be declared in another file, at file scope or inside `Pairing`.

## Inputs

The model's inputs are its own `@Action` methods. A member's action is never
called from outside: `Pairing`'s inputs are `.tapPair` and `.block`, and
sending the phone's `.paired` from outside does not compile. An action that
only forwards is one line: `@Action mutating func tapPair() throws { try phone.tapPair() }`.

An own action may call an owned member's actions in the same step. If the
member refuses, the whole step is refused. A choice inside the member's action
is a choice of the step. An own action may not call another own action.

The model takes an input only when it is quiet: when none of its own inside
steps can run. Its actor runs each input to quiet before it takes the next, so
the check does the same. Two kinds of inside step do not count: the steps a
linked member's actor takes, and the delivery of a linked member's output to
the `@Outputs` method, because a linked member can send one at any time.

## Outputs: one @Outputs method for each member

Each member with outputs has exactly one `@Outputs(of: \Self.member)` method.
It takes the member's `@Outputs` enum and switches over it, so Swift checks that
every output is handled. A case may:

- call another member's action, as `deviceSaid` does;
- change the model's own state;
- send an output of the model's own, `outputs.done()`;
- send through a linked member's door, `try $chime.send(.hear)`;
- drop the output on purpose: a case whose only statement is `break`.

For an **owned** member, the method runs right after the member's action
returns, before the caller's next line, in order, also for the outputs the
method makes in turn. The whole action is one step. If the method refuses (a
`#when` fails, or a called action refuses), the whole step is refused. A
dropped output waits nowhere and makes no step.

Owned members must not answer each other without end. If `left`'s output makes
the method call `right.hear()`, and `right`'s output makes it call
`left.hear()` again, no step would ever finish. The check refuses such a model
before it starts, and names each output in the loop and the line of the case
that takes it. It reads output by output, so a request and its answer, which
end, are fine. To keep a real back-and-forth, make one side `@Linked`: its
answer is then a step of its own. A target built with the `SwiftTLAGate` build
plugin gets the same refusal from the same rule at build time, as an error at
that line.

A step that says no changes nothing, so its checks come before its writes. When
an action calls owned members one after another, `try lamp.flip()` then
`try counter.add()`, the later call's checks (its action's first
`try #when` lines) run before the earlier calls' bodies. The gate allows this
only when it changes nothing: the checks read no property an earlier call
writes (a member is one property, and so is a linked member's queue), and no
earlier call can trap after its checks. Otherwise the gate refuses the later
call, at the call: call it first, or split the step. A debug build runs such an
action both ways on every state it checks, and names the call if the two
differ.

For a **linked** member, retained outputs wait in its outbox, and the method
runs later, as a step of its own. The inbox holds what `$chime.send` sends.
Each queue holds one message, or as many as
`@Linked(capacity: 2) var chime = Chime()` says. A case such as
`case .battery: break` that ignores the entire output drops it before
enqueue. Its arguments still evaluate in the sender, so a payload that
traps fails the check. A default arm or a payload-dependent match can still
require an outbox entry and a delivery step. Capacity applies to the inbox
messages and the retained outputs, so a full queue can delay a step.
An owned member's outputs never wait, so it has no capacity.

An output is the enum value at the moment of the call: `outputs.send(batch: batch)`
carries the whole batch, and a later write to `batch.items` leaves the sent message
unchanged. A refused step sends nothing. Two outputs are the same when they have the
same case, the same argument labels and equal arguments. Arrays keep their order and
duplicates; sets and dictionaries ignore insertion order.

## Linked members

```swift
@TLAModel(outputs: LinkedChimeOut.self)
struct LinkedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Linked var chime = LinkedChime()
    private(set) var deliveries = 0
    private(set) var confirmed = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBellOut) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: LinkedChimeOut) {
        switch output {
        case .chimed(let count):
            deliveries += 1
            confirmed = count
            outputs.chimed(count: count)
        }
    }

    @Invariant var confirmationsMatch: Bool { confirmed == deliveries && deliveries <= bell.rings }
}
```

- **`$chime.send(.hear)`** puts the message at the chime's door. The door holds
  one message; a step that would overfill it is no step. The chime takes the
  message later, as a step of its own. A message the chime refuses would wait
  for good and hold back every message behind it, so the built-in claim
  `NoUnacceptedMessage` fails there. Write the chime to take every message it
  can be sent, or the sender to send only what the chime takes.
- **Own code cannot read or call a linked member.** `chime.heard` in an action
  is a compile error at that line. Claims follow the same rule. Check private state inside the member and record replies in the parent.
- **Every delivery is weakly fair**, at every depth: a door's message and a
  linked member's output are taken in the end.

## Own state next to the members

A model with members may also have state, `@Action` methods and outputs of its
own. Every stored property without a mark is own state.

```swift
@TLAModel(outputs: AlarmOut.self)
struct AlarmHome {
    private(set) var level = 0
    @Owned private(set) var sensor = HomeSensor()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func drain() throws {
        try sensor.drain()
    }

    @Action mutating func batteryWarning() throws {
        try #when(level == 0, "The battery is not low")
        level = 1
        siren.ring()
    }

    @Outputs(of: \Self.sensor)
    private mutating func sensorSaid(_ output: HomeSensorOut) {
        switch output {
        case .lowBattery:
            if level == 0 {
                level = 1
                siren.ring()
            }
        }
    }

    @Outputs(of: \Self.siren)
    private mutating func sirenSaid(_ output: HomeSirenOut) {
        switch output {
        case .rang: break
        }
    }

    @Invariant var ringsOnlyAfterWarning: Bool { !siren.ringing || level >= 1 }
}
```

- **An own output leaves the model** in the step that made it. In an app,
  `try machine.send(.press)` returns the outputs as the model's own `@Outputs`
  enum.
- **A claim reads own state and owned members' state** from the same struct.
- Own stored state may not start from a member's value.

## A member with a process

A model with a `@Process` is a member like any other. The steps of its process
are inside steps: the outer model takes them, and the outer model cannot call
them. Its outputs go to its `@Outputs` method in the step that made them. The
member's fairness marks keep their meaning inside the outer model. While a step
of its process can run, the outer model takes no input: the process runs to a
wait or to its end first.

## What waits, and idle

A model with linked members reads two names in its own claims.

- **`pendingDeliveries`** lists the messages in flight: for each linked member,
  its outputs (`.chimeOutput`) and the messages at its door (`.sentTo_chime`),
  in the order the members are declared, the oldest first.
- **`isIdle`** is true when nothing is in flight at any depth inside the model
  and none of its inside steps can run.

```swift
@Invariant var idleExactlyWhenNothingWaits: Bool { isIdle == pendingDeliveries.isEmpty }
```

A model whose linked member refuses a waiting message stops without being
idle, and `NoUnacceptedMessage` fails there. Both names are for claims. An action that reads either is a compile
error.

## Nesting

A model with members is a member of another model like any other, to any depth.
An own action may call an owned member's action even when that member holds
members of its own: what happens inside it happens in the same step.

```swift
@TLAModel(outputs: RemoteOut.self)
struct Remote {
    @Owned private(set) var button = Button()

    @Action mutating func tap() throws {
        try button.tap()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: ButtonOut) {
        switch output {
        case .pressed: outputs.pressed()
        }
    }
}

@TLAModel
struct House {
    @Owned private(set) var remote = Remote()
    @Owned private(set) var room = Room()

    @Action mutating func tap() throws {
        try remote.tap()
    }

    @Outputs(of: \Self.remote)
    private mutating func remoteSaid(_ output: RemoteOut) throws {
        switch output {
        case .pressed: try room.switchOn()
        }
    }
}
```

From outside, a member's insides are invisible: a member has inputs (its own
actions), outputs (its own outputs) and inside steps. `House` reaches the same
states by the same steps as the same button and room held directly.

## Members with a configuration

A member with a configuration (`let` fields without a value) is built like any
Swift struct: with its memberwise init or its own init. Give each field a
literal, as in `@Owned private(set) var ticker = TickSource(limit: 2)`, or a
`let` field of the outer model, set in the outer model's init:

```swift
@TLAModel
struct LimitedDoorbell {
    let presses: Int
    @Owned private(set) var button: LimitedButton
    @Owned private(set) var lamp = CountingLamp()

    init(presses: Int) {
        self.presses = presses
        button = LimitedButton(limit: presses)
    }

    @Action mutating func press() throws {
        try button.press()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: DoorbellOut) throws {
        switch output {
        case .ring: try lamp.light()
        }
    }
}
```

The outer model's `let` fields without a value are then its configuration. Its
init may only set those fields from same-named parameters and build members
from them or from literals. Check it with one configuration:
`try await #check(LimitedDoorbell.self, configuration: .init(presses: 2))`.

## Many copies of a member

A model may hold any number of copies of one member in a dictionary keyed by
`MemberID`, such as lights that pair and unpair:

```swift
@TLAModel
struct Hub {
    @Owned private(set) var lights: [MemberID<HubLight>: HubLight] = [:]
    private(set) var lit = 0

    @Action mutating func pair(_ id: MemberID<HubLight>) throws {
        try #when(lights[id] == nil, "That light is already paired")
        lights[id] = HubLight()
    }

    @Action mutating func toggle(_ id: MemberID<HubLight>) throws {
        try #when(lights[id] != nil, "That light is not paired")
        lights[id]?.toggle()
    }

    @Outputs(of: \Self.lights)
    private mutating func lightSaid(_ output: HubLightOut, from id: MemberID<HubLight>) {
        switch output {
        case .switched(let on): lit += on ? 1 : -1
        }
    }
}
```

The application makes each id with `MemberID<HubLight>()` and sends it in an
action; a model cannot make one. Ids only compare equal or not. The `@Outputs`
method takes the id of the copy that spoke as `from id:`.

The check needs a bound for each dictionary:
`try await #check(Hub.self, copies: [\.lights: 2])`. Every `MemberID` an action
takes then ranges over two ids, so the check covers every run that holds at
most two lights at once, however many ids the application makes over time. The
report says so: `Hub held, bounded: 2 lights at once.` A trace shows each
copy's fields under its id, such as `lights[HubLight1].on`.

### Linked copies

Use the projected property to add a copy, send it an action or remove it.
A missing id has no door. Inserting an existing id leaves its copy alone.

```swift
@Linked var lights: [MemberID<HubLight>: HubLight] = [:]

@Action mutating func pair(_ id: MemberID<HubLight>) throws {
    try #when($lights[id] == nil, "That light is already paired")
    $lights.insert(HubLight(), forKey: id)
}

@Action mutating func toggle(_ id: MemberID<HubLight>) throws {
    try #when($lights[id] != nil, "That light is not paired")
    try $lights[id]?.send(.toggle)
}

@Action mutating func unpair(_ id: MemberID<HubLight>) {
    $lights.removeValue(forKey: id)
}
```

Name the door in both `@Outputs(of: \Self.$lights)` and
`#check(LinkedHub.self, copies: [\.$lights: 2])`. The handler takes
`from id: MemberID<HubLight>`, just as it does for owned copies.

Each copy has its own actor, inbox and outbox. The capacity applies to
each queue separately. Removing a copy discards its pending inputs and
outputs. A parent can track the replies it receives for each id. In
`pendingDeliveries`, `.sentTo_lights(id)` and `.lightsOutput(id)`
identify the copy whose queue holds the message.

### Copies with a process

Each live copy starts its own `@Process` when you add it. Each turn belongs
to that id. For an owned copy, the parent takes enabled turns before its
next input and handles outputs in the turn that produced them. For a linked
copy, the copy's actor takes its turns. The parent can take another input
before the reply arrives. Removing the copy ends its process.

## Checking the outer model

Check only the outermost model, with `#check` like any model:
`let report = try await #check(Pairing.self)`. Its check covers its own claims
and the claims of every member at every depth. A member's claim is reported,
and selected with `claims:`, under its path: `room.litAtMostTwice`
(`claims: \.room.litAtMostTwice`), or `counting.counter.belowTwo` two walls in.
A trace shows each member's fields under its role, such as `lamp.lit`.

## Replaying a violation

When a claim fails, the trace names the member and the Swift method that ran.
Each turn lists the messages delivered and queued, then the messages still in
flight. A receiver that refuses the message at the front of its queue fails
`NoUnacceptedMessage`, and the trace ends there.
The trace marks where a repeating behavior starts and includes the step back
to that state.

In [BrokenDoorbell](../Tests/TestingTests/ComposedCounterexampleFixtures.swift),
the chime counts a ring twice. The counterexample shows where the extra
count appeared. Each turn links to the Swift declarations that ran.

| Turn | What ran | In flight after the turn |
| --- | --- | --- |
| 0 | Start with zero presses and zero chimes. | Nothing |
| 1 | `press()` calls the owned bell. Its `ring` output runs `bellSaid(_:)` in this turn. | `hear` to the chime |
| 2 | The linked chime receives `hear` once. Its count goes from zero to two. | `heard(count: 2)` to the parent |
| 3 | The parent runs `chimeSaid(_:)` and confirms two chimes for one press. | Nothing |

`#check` records a Swift Testing issue and returns the report. For a test
that deliberately reproduces the bug, name the expected violation with
`failing:` and [run the same turns again](../Tests/TestingTests/ComposedCounterexampleTests.swift).

```swift
let report = try await #check(BrokenDoorbell.self, failing: \.oneChimePerRing)
let value = try report.replay(on: BrokenDoorbell.Machine.self)
let actorValue = try await report.replay(on: BrokenDoorbell.Machine.Actor.self)
#expect(value.snapshot == actorValue.snapshot)
```

Replay is a testing feature in `SwiftTLATesting`. It runs in the test
process on a fresh machine. Live machines and steps store no trace data.
Normal sends and deliveries use their existing effect log and skip the
checker’s observer. Replay never connects to a live actor.

To explain an owned call, the checker runs the authored method again from
the preceding state. It keeps the handler order for the first outcome that
reaches the recorded state and queues. A refused attempt contributes no
handlers. This work runs when building or replaying a counterexample.

For a configured model, pass the same `configuration:` to replay. Replay checks
the starting state, takes the recorded actions and deliveries, and checks each
arrival and the failing claim. A mismatch throws at the first differing step.
The actor starts without an automatic startup run or a background delivery task.
It takes the recorded turns in order and returns its final machine value.
The model's `@Outputs` methods run during replay. Application callbacks stay
disconnected.

For a temporal violation, replay checks the formula on the prefix and one
closed loop. The original check supplies the fairness finding. Replaying a
schedule does not establish how often a normally scheduled actor will take it.

## Exporting to TLA+

A model with members exports as one TLA+ module. Each owned member is
one record variable named like the property (`bell`, with fields such as
`bell.rings`). A call to a member's action is written out where it is made, and
the `@Outputs(of:)` method runs right after the call returns, in the same step.
The model keeps no outputs in its state: what it says leaves it.

A linked member is a record variable too, with two queues beside it:
`chime_inbox` for what the model sent through `$chime.send`, and
`chime_outbox` for the chime's retained outputs and replies. The chime takes
the next message in a step of its own (`chime_receive`), and the model's `@Outputs(of:)` method
takes the next answer in a later step of the model (`chimeSaid`). Both steps
are weakly fair. A step that adds to a queue that already holds messages may
not leave more than its room, and `NoQueueOverfill` reports a step that fills
an empty queue past it, as `#check` does. Each queue's take is also written
without the room check (`chime_inbox_takes`, `chime_outbox_takes`), and
`NoUnacceptedMessage` says each one is `ENABLED` whenever its queue holds a
message: a full queue waits, but a refused message is a finding.
Each message in a queue is a record with one field, named after the case, that
holds a record of its arguments: `chime_outbox = <<[chimed |-> [count |-> 1]]>>`
after the chime answers, and a case with no arguments is `[hear |-> <<>>]`
(`Tests/Fixtures/ComposedGraphs/LinkedDoorbell.graph`).
A member that holds linked members brings the steps that move their messages
into the model that holds it, named after the member (`door_chime_receive`).
A member's temporal claim is a property of the model that holds it, over the
model's own runs and named after the member: the kitchen's
`everyTicketIsCalled` is `kitchen_everyTicketIsCalled` in the till's module
(`Tests/TestingTests/MemberTemporalFixtures.swift`).

Copies of an owned member (`[MemberID<Light>: Light]`) are a function from the
ids the model holds to each copy's record. The ids come from a constant set of
model values, `LightIDs`; `swifttla-export --copies lights=2` writes
`LightIDs = {Light1, Light2}` into the configuration, as
`#check(Hub.self, copies: [\.lights: 2])` bounds the check. An action's id
parameter ranges over that set, `lights[id]?.toggle()` runs the copy's action
only when the model holds the id, and a member's claim holds of every copy.

For linked copies, `swifttla-export --copies lights=2` also writes an inbox
and an outbox for each live id. Each delivery takes a message from that
id's queue and is weakly fair for that id. Removing a light drops its
messages. Adding it again starts it with empty queues.

A copy with a `@Process` keeps its position in its record. For example,
`swifttla-export --copies workers=2` lets either worker take a turn, with
a separate fairness condition for each id on a fair step. An enabled turn
of an owned worker holds back the parent's next input. A linked worker can
take its turn between inputs. Removing a worker also removes its position.
If all the live workers have finished, the parent can still accept an input
or take a queued reply. TLC reports a deadlock when a worker is unfinished
and no step is possible.

Beside `<Name>.tla` and `<Name>.cfg`, `swifttla-export` writes
`<Name>.names.json`: the Swift name behind each TLA+ variable and action
(`chime_inbox` is `$chime.inbox`, `chime_receive` is `$chime.receive`,
`chimeSaid` is `$chime.outputs`). The tests read it to hold the Swift checker's
graph and TLC's graph of the export to the same file, state for state and edge
for edge (`Tests/Fixtures/ComposedGraphs`).

## What a model with members cannot do yet

- A linked member's capacity comes from a literal, not from a configuration
  field.
- Copies with temporal claims and copies that hold members of their own.
- TLA+ export of copies of a member with helpers.
- The TLA+ export of a member made with values, a member's temporal claim about
  steps (`.alwaysStep`), or a member that starts with `#anyOf`.

## Sharing a service

Declare the service once and supply a reference to each client. The
[Store example](../Tests/TestingTests/DirectedCallsFixtures.swift) contains
both clients and the service. Put [the check](../Tests/TestingTests/DirectedCallsTests.swift)
in a separate test file. Pass the file containing the models to
`swifttla-export`. The exporter checks imports and rejects `import Testing`
in model files.

```swift
@Linked(capacity: 2) var inventory = Inventory()
@Owned private(set) var checkout = Checkout(inventory: \Self.$inventory)
@Owned private(set) var warehouse = Warehouse(inventory: \Self.$inventory)
```

A client declares the requirement without an initializer. Inventory owns the
stock. Store holds one inbox and one outbox for its inventory. Passing the reference through another owner adds no
delivery and copies no stock. Constructing two inventories creates two stores
of stock.

```swift
@Linked var inventory: Inventory
private(set) var reserved = false
private(set) var answered = false

@Process private mutating func buy() async throws {
    reserved = try await inventory.reserve()
    answered = true
}
```

The request enters the inbox. The service takes it in a later turn and its
synchronous `@Action mutating func reserve() -> Bool` returns the result.
Delivery fills only the waiting caller's slot. The next turn writes both
`reserved` and `answered`. A returned `false` completes the call. A refused
request stays at the front and triggers the unaccepted-message check.
A full queue can delay a step. Ordinary outputs go to the owner's handler.
After removing a caller, a late reply cannot wake a replacement at the same ID.

A claim about stock belongs in Inventory. Store can check that at most one
client succeeds and that exactly one succeeds once both have answered.
Those checks alone could miss swapped results. The [schedule tests](../Tests/TestingTests/DirectedScheduleTests.swift)
also check the recipient and value of each delivery against request order.
