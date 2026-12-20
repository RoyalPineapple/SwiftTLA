# Checking machines together

[Authoring guide](AuthoringGuide.md#composing-machines) · [Model authoring](ModelAuthoring.md) · [Generated machines](GeneratedMachines.md)

A phone asks a device to pair, the device asks a server, the server answers.
Each part is a model of its own. To check them together, write one more model
that holds them as members and says, in a `@Wiring` list, where each output goes.

Every example on this page is a fixture under `Tests/SwiftTLATests/Semantics`
(`WiredSystemFixtures.swift`, `NestedWiredModelFixtures.swift`,
`OwnStateModelFixtures.swift`, `ProcessMemberModelFixtures.swift` and
`PendingDeliveriesAndIdleFixtures.swift`).

## Members and wiring

A member is a stored property whose value is another `@TLAModel`. Claims read
a member; nothing outside drives it.

```swift
@TLAModel
struct Pairing {
    @Owned private(set) var phone = Phone()
    @Owned private(set) var device = Device()
    @Owned private(set) var server = Server()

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

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }

    @Temporal var requestIsAnswered: TemporalProperty { .leadsTo(phone.state == .waiting, phone.state != .waiting) }
}
```

`Phone`, `Device` and `Server` are ordinary models, each with its `@Effects`
enum: they can be declared in another file, at file scope or inside `Pairing`.

The wiring has three words.

| Word | Meaning | Waits? |
| --- | --- | --- |
| `Wire(\.a, .effect, to: \.b, .action)` | An output of `a` arrives later as an action of `b`. | Yes, on the wire's own queue. Delivery is a step of its own. |
| `Passthrough(\.member, .name)` | The member's action `name` is an action of this model, or its output `name` is an output of this model. Add `as: "other"` to give it another public name. | No. The same step. |
| `Ignored(\.member, .a, .b)` | These outputs of the member are dropped on purpose. | No. |

Two rules hold the list together.

- **Every output of every member is named exactly once**: as the source of one
  `Wire`, in one `Passthrough` or in one `Ignored`. An output that the list
  leaves out is a compile error that names it, also when the member is
  declared in another file. There is no "ignore all".
- **Only a passed-through action is an input.** A member's action that no line
  names is never called from outside. `Pairing`'s inputs are `.tapPair` and
  `.block`; sending the phone's `.paired` from outside does not compile.

The macro checks the rest of the syntax: a key path names a member, an `as:`
name is a Swift identifier used once in the model, and a member's output
appears in one line only. A member whose action and output share a name cannot
pass either through, because `.name` names both: rename one.

## Wires

A wire is a first-in, first-out queue. Its queue holds one message, or as many
as `capacity:` says, a whole-number literal of 1 or more:

```swift
@TLAModel
struct MeteredLog {
    @Owned private(set) var meter = ReadingMeter()
    @Owned private(set) var log = ReadingLog()

    @Wiring var wires: Wires<Self> {
        Wire(\.meter, .reading, to: \.log, ReadingLog.Action.Delivery.record, capacity: 2)
        Passthrough(\.meter, .tick)
    }
}
```

- **A message with values** goes to an action with the same values. Name the
  receiving action through its generated `Action.Delivery` member, as above:
  Swift then checks that the output's values and the action's parameters match.
- **A full queue is no step.** A step that would add a message to a queue that
  is already full is not taken, in a check and in a running model alike.
- **A refused message waits.** A delivery is enabled only when the receiving
  action accepts the message.
- **Every delivery is weakly fair**, at every depth.
- **`as:` names a wire's messages** when two wires carry outputs with the same
  name: `Wire(\.left, .muted, to: \.log, .note, as: "leftMuted")`.

## Passthrough

A passed-through action keeps its arguments and its domain. With
`record(@In(0...2) value: Int)` on the member, `Passthrough(\.recorder, .record)`
gives the outer model the action `.record(value:)`, and
`Passthrough(\.recorder, .record, as: "store")` gives it `.store(value:)`.

A passed-through output leaves the model in the step that made it, with its
values, under its public name. An ignored output leaves no trace.

```swift
@TLAModel
struct RenamedSplit {
    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.splitter, .left, to: \.left, .hear)
        Wire(\.splitter, .right, to: \.right, .hear)
        Wire(\.left, .back, to: \.splitter, .acknowledge, as: "leftBack")
        Wire(\.right, .back, to: \.splitter, .acknowledge, as: "rightBack")
        Passthrough(\.splitter, .split, as: "start")
        Passthrough(\.splitter, .bothBack, as: "done")
    }
}
```

In an app, `try machine.send(.start)` runs the input and the deliveries on the
wires until the model is idle, and returns `[.done(())]`: the generated `Output`
enum has one case for each passed-through output, whose value is a tuple of the
output's values. A full wire refuses the step
that writes to it, so a `send` whose input writes to a full wire throws
`GeneratedMachineError.noMatchingSuccessor`. See
[Use the machine in an app](GeneratedMachines.md#use-the-machine-in-an-app).

## Own state and actions next to the members

A model with members may also have state, `@Action` methods and outputs of its
own. A stored property that a wiring line names is a member. Every other stored
property is own state.

```swift
@TLAModel(effects: AlarmOut.self)
struct AlarmHome {
    private(set) var level = 0
    @Owned private(set) var sensor = HomeSensor()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func batteryWarning() throws {
        try #when(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
        level = 2
    }

    @Invariant var ringsOnlyAfterWarning: Bool { !siren.ringing || level >= 1 }

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: .batteryWarning)
        Wire(.alarm, to: \.siren, .ring)
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}
```

- **Own actions are inputs** under their own names, with no `Passthrough` line.
- **A wire may start or end at the model itself**: `to: .batteryWarning`
  delivers to an own action, `Wire(.alarm, to: ...)` carries an own output. Such
  a wire waits like any other.
- **An own output that no wire carries leaves the model** under its own name.
  Every case of the own `@Effects` enum is either requested by an own action or
  wired.
- **A claim reads own state and members' state** from the same struct.
- **An own action may call a member's action.** `try right.mute()` inside an
  own action runs the member's action in the same step. If the member refuses,
  the whole step is refused. A choice inside the member's action is a choice of
  the step. An output the member makes there is routed as if the member had
  taken the action alone.
- **An own action may not call another own action**, and own stored state may
  not start from a member's value.
- **A stored model that no wiring line names is an error**: name it in the
  `@Wiring`.
- An own action and a passthrough cannot share a public name.

## A member with a process

A model with a `@Process` is a member like any other. Its actions are inputs
that a wire can deliver to. The steps of its process are inside steps: the
outer model takes them, and no `Passthrough` can name one.

```swift
@Fair @TLAModel
struct Worker {
    fileprivate(set) var jobs = 0
    fileprivate(set) var done = 0

    @Action mutating func assign() {
        jobs += 1
    }

    @Process private static func run() async throws {
        try await start()
        try await finish()
    }

    @Step private mutating func start() throws {
        try #when(jobs > 0)
        jobs -= 1
    }

    @Step private mutating func finish() {
        done += 1
    }
}

@TLAModel
struct Office {
    @Owned private(set) var dispatcher = Dispatcher()
    @Owned private(set) var worker = Worker()

    @Wiring var wires: Wires<Self> {
        Wire(\.dispatcher, .job, to: \.worker, .assign, capacity: 2)
        Passthrough(\.dispatcher, .post)
    }
}
```

The office reaches the same states by the same steps as the office written by
hand as one model, with the queue as a counter. The member's fairness marks
keep their meaning inside the outer model.

## What waits, and idle

A model with wires reads two names in its own claims.

- **`pendingDeliveries`** lists the messages waiting on the model's own wires,
  wire by wire in the order written, the oldest first on each. Each message is
  a case of the generated `Delivery` enum, named after the wire's output or its
  `as:` name, with the output's values.
- **`isIdle`** is true when no message waits on any wire at any depth inside
  the model and none of its inside steps can run.

```swift
@Reachable var everyWireWaits: Bool {
    pendingDeliveries == [.leftMuted, .muted, .turned((level: 1, loud: false)), .turned((level: 2, loud: true))]
}

@Invariant var idleExactlyWhenNothingWaits: Bool { isIdle == pendingDeliveries.isEmpty }
```

Only the model's own wires appear in `pendingDeliveries`; a member's wires
are the member's. A model whose receiver refuses a waiting message can stop
without being idle:

```swift
@Reachable var waitsWhileLit: Bool { lamp.lit && !isIdle && pendingDeliveries == [.ring] }
```

Both names are for claims. An action that reads either is a compile error.

## Nesting

A model with members is a member of another model like any other, to any depth.

```swift
@TLAModel
struct Remote {
    @Owned private(set) var button = Button()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.button, .tap)
        Passthrough(\.button, .pressed)
    }
}

@TLAModel
struct House {
    @Owned private(set) var remote = Remote()
    @Owned private(set) var room = Room()

    @Wiring var wires: Wires<Self> {
        Wire(\.remote, .pressed, to: \.room, .switchOn)
        Passthrough(\.remote, .tap)
    }
}
```

From outside, a member's insides are invisible: a member has inputs (its
passed-through and own actions), outputs (its passed-through and own outputs)
and inside steps (its deliveries and its members' process steps). A message
crosses any number of walls in the step that made it, waits once on the one
`Wire`, and crosses any number of walls in the step that delivers it. `House`
reaches the same states by the same steps as the same button and bulb wired
directly. A model that holds `Remote` must name `Remote`'s passed-through output
`pressed` in its own wiring, like any member output.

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

    @Wiring var wires: Wires<Self> {
        Wire(\.button, .ring, to: \.lamp, .light)
        Passthrough(\.button, .press)
    }
}
```

The outer model's `let` fields without a value are then its configuration. Its
init may only set those fields from same-named parameters and build members
from them or from literals. Check it with one configuration:
`try await #check(LimitedDoorbell.self, configuration: .init(presses: 2))`.
A model with members and a configuration has no own actions yet.

## Checking the outer model

Check only the outermost model, with `#check` like any model:
`let report = try await #check(Pairing.self)`. Its check covers its own claims
and the claims of every member at every depth. A member's claim is reported,
and selected with `claims:`, under its path: `room.litAtMostTwice`
(`claims: \.room.litAtMostTwice`), or `counting.counter.belowTwo` two walls in.
A trace shows each member's fields under its role, such as `lamp.lit`, and the
messages waiting on each wire, such as `bell.ring waiting`.

## What a model with members cannot do yet

- A model with members and a configuration of its own has no own actions.
- A wire's capacity comes from a literal, not from a configuration field.
- A wire with values into a member that has members of its own.
- Members in a collection.
- The outer model's own part has no `@Process` of its own next to members.
- The TLA+ export of a model with members.
