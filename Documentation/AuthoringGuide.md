# SwiftTLA authoring guide

**SwiftTLA brings the Temporal Logic of Actions to Swift.** Describe what your app can do and what must stay true, in ordinary Swift. We check our answers against TLA+, the industry standard.

A check covers every state within the sizes you choose. This guide walks through every SwiftTLA word: what it means, the rules, and a small example. Spoiler: it’s mostly just Swift.

## @TLAModel

`@TLAModel struct Foo { ... }` is where it all begins. This annotation tells the macro “everything inside this has SwiftTLA semantics”.

Rules

- It goes on a `struct`, and the struct is the whole machine. Stored properties are the state, methods are the steps, and computed properties are the claims (the things you expect to be true).
- The macro writes `Foo.Machine` for you. Your app sends actions to it, the checker explores it, and both run your own methods. The machine you check is the machine you run.
- If the macro can’t give something a precise meaning, you get a compile error right at your line. It never guesses.

Example

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Counter {
    private(set) var count = 0

    @Action mutating func increment() throws {
        try #when(count < 3)
        count += 1
    }

    @Invariant var neverTooBig: Bool { count <= 3 }
}

var counter = try Counter.Machine.makeMachine()
try counter.send(.increment)
counter.state.count // 1
```

## Test an invariant before writing actions

Start with the rule you want to enforce. For a single seat, checking bookings alone misses two people holding competing reservations.

**Example ID:** `seat-invariants`

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Seat {
    public private(set) var pending: Set<Int> = []
    public private(set) var booked: Set<Int> = []

    @Invariant public var oneSeat: Bool { booked.count <= 1 }
    @Invariant public var exclusiveReservation: Bool { pending.count + booked.count <= 1 }
}
```

Try a few values in a Swift Testing test. You can construct a state even if the machine can never reach it.

```swift
let sold = Seat.State(booked: [1])
#expect(sold.satisfiesAll)

let competing = Seat.State(pending: [1, 2])
#expect(competing.satisfies(.oneSeat))
#expect(!competing.satisfies(.exclusiveReservation))

let soldTwice = Seat.State(booked: [1, 2])
#expect(!soldTwice.satisfies(.oneSeat))
```

Here `try await #check(Seat.self)` checks the single empty start and finds no transitions. It passes. The double sale still fails the value test. After adding actions, you can keep these tests and use `#check` to explore what the actions can reach.

### Choose a value with enough information

| What you have | What to call |
| --- | --- |
| An authored model value | `model.satisfies(.oneSeat)` reads its existing Swift getter. |
| A state | `state.satisfies(.oneSeat)` uses the supplied fields, including values excluded by a constraint. |
| A state from a configured model | `state.satisfies(.withinCapacity, configuration: settings)` supplies the settings needed to load the Swift model, even if a particular getter reads only state. |
| A process snapshot | `try snapshot.satisfies(.consistent)` uses the saved position. Supply `configuration:` for a configured model. |
| A running machine | `try machine.satisfies(.canAdd)` can ask which actions are enabled without taking a step. |

Use the Swift property name even when `@TLAName` changes the name in the exported specification. Completion lists the invariants available on that receiver. Goals, constraints and temporal properties keep their own meaning in `#check`. A partial predicate can still trap on a hand-built value. A single query evaluates just the selected getter.

Use `satisfiesAll` for the whole set of invariants. It is available only when the set is nonempty and the receiver can evaluate every obligation. With settings, write `state.satisfiesAll(configuration: settings)`. On a machine, write `try machine.satisfiesAll`. A query is independent of the last selection passed to `#check`.

For owned members, `try machine.ownedState` projects the parent's state and its owned children. A linked child's private state stays with the child. Test what the parent has recorded from real messages. An in-flight reply has no effect on that record until delivery. Use the checker report for whole-system safety when the system has linked members.

## State

A state machine needs some state. We use the standard Swift var.

Rules

- Every stored `var` is state. It needs a private setter (`private(set)`), and it may or may not have a public getter. Only the model’s own steps change it, so nothing outside can sneak the machine into a state the checker never saw.
- A model held inside another model plays by the same rule: its state is `private(set)`, and the outer model changes it only by calling its actions.
- State is values: `Int`, `Bool`, enums, structs, and arrays, sets and dictionaries of those. No classes, actors or closures.
- A stored `let` with no default is a configuration input. The check (or your app) hands it over once when the machine starts, and it never changes.
- A default is the one starting value. `#anyOf(...)` in a default means “start from any of these”, and the checker tries every one.

Example

```swift
@TLAModel
struct Foo {
    let limit: Int                          // configuration input
    private(set) var count: Int = 0         // one start
    private(set) var lamp: Bool = #anyOf([true, false])  // two starts
    private(set) var queue: [Int] = []
}
```

### A value for every key

Use `TotalMap` when you know all the keys at the start and every key always has a value. For example, each of two players starts with zero points.

```swift
private(set) var scores: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)

@Action mutating func score(@In(1...2) player: Int) throws {
    try #when(scores[player] < 5, "This player has won")
    scores[player] = scores[player] + 1
}
```

Here `scores[player]` gives you an `Int`. Reading or writing `scores[3]` traps because the keys stay fixed. Use a Swift dictionary when keys can come and go.

To give each key its own starting value, write `TotalMap(keys: 1...2) { player in player * 10 }`. For a `CaseIterable` enum, `TotalMap<Player, Int>(repeating: 0)` covers every case.

### Sharing helpers between models

Put shared static functions in an enum marked `@TLALibrary`. A model can call them by name, as in `ResetPolicy.accepts(accessory.connected, hub.powered)`.

```swift
@TLALibrary
public enum ResetPolicy {
    public static func accepts(_ connected: Bool, _ powered: Bool) -> Bool {
        !connected || powered
    }
}
```

For a local library, add its target as a direct dependency of the model target. Import the library in the model file. The build plugin reads the library’s Swift sources too. Use only SwiftTLA imports, `@TLALibrary` enums for functions and `@TLAShared` enums for values in that target. The accessory reset demo uses the same policy in the macro and the export.

For a custom model macro, add the macro target as a direct dependency too. The gate follows `#externalMacro` to the type you marked with `@TLAModelPlugin`.

## Actions

So your model needs a way to take steps and change this state. In SwiftTLA we call them actions. All input to your model comes in through an action.

Rules

- An action is a `mutating` method that `throws`, marked `@Action`. It’s synchronous: one call is one atomic step, all or nothing (more in “Where sync and async go”).
- Actions are the only methods that are public and mutating. Everything else that mutates is private.
- `try #when(condition)` says when the action can run. A failed `#when` anywhere in the body aborts the action: it throws, changes no state and sends no effects, even if it comes after some writes, because actions only commit on completion. Think of `#when` as `guard condition else { throw }`, not `else { return }`: a `return` would keep the earlier writes and count as a step that happened.
- `try #when(condition, "reason")` gives the reason a person reads when the action is refused. Your app gets it in the error: `send` throws `GeneratedMachineError.noMatchingSuccessor(reason: "reason")`. The reason is optional and encouraged. Without one, the error gives the condition: `count < limit does not hold`. The reason is a plain string literal, and it isn’t part of the model: the check and the TLA+ are the same with or without it.
- Parameters need a finite domain so the checker can try them all: `@In(1...3)`, `@In(Self.buyers)` or `@In(\Self.attempts)`. An enum that lists its cases needs no `@In`.
- Actions don’t call other actions. Share code through a private helper.
- An action reads only its state, its parameters and its `#oneOf` choices, because those are the inputs the checker tries every value of. So no `Date()`, random numbers, UUIDs, globals, `static var`, files or network, and a process awaits only its own steps and procedures.
- Overflow, a missing dictionary key or a failed `precondition` crashes, in the app and in the check. A crash fails the check, reporting the action, the state and the trace that got there.

Example

```swift
@Action mutating func increment() throws {
    try #when(count < limit, "The counter is full")
    count += 1
}

@Action mutating func book(@In(Self.seats) seat: Int) throws {
    try #when(!taken.contains(seat), "That seat is taken")
    taken.insert(seat)
}
```

And in the app:

```swift
var foo = try Foo.Machine.makeMachine(.init(limit: 3))
try foo.send(.increment)
try foo.send(.book(seat: 2))   // throws if the action is not enabled
```

## Processes

An `@Action` is an input. An `@Process` describes work the machine schedules itself. Use a private mutating instance method to write state directly. The machine commits a synchronous region as one turn, including branches and calls to ordinary synchronous helpers.

```swift
@TLAModel
struct Reservation {
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = true
        answered = true
    }

    @Invariant var atomicAnswer: Bool { reserved == answered }
}
```

Both writes become visible together. A private synchronous `@Step` gives you a named boundary for reuse, position checks, `@TLAName` or `@Unfair`. Each awaited named step runs in its own turn. Other work can run between turns. Use `@Process private static func run() async throws` when the process only orders named steps.

A step you don’t name still shows up in reports, traces and the exported model, under a name that says where it is: `startRun` begins the process `run`, `afterServe` follows the step `serve`, and `reserveOfInventory` sends a request to `inventory`. A `guard` that only tests the value you just awaited and returns is not a step.

- Only the process and its async procedures can await a named step. A linked action that returns a value is a separate kind of await. Its request and the preceding synchronous work commit together. Delivery stores the answer. The next turn runs the statements that use it.
- Use `while`, `if`, or `guard` to choose the next step. Use `while let` to repeat a step that returns an optional value until it returns `nil`.
- A step can return `Progress<Void>`: `.pending` stays put, `.completed()` moves on. That’s how you write “wait until”. A pending turn that changes nothing is not a step: the process waits until the step can change something or complete. A pending turn that writes a field or makes an output is a step that stays put, as a loop does. Whether a turn is a step is decided path by path: an output on one branch makes that branch a step. For fairness, and for an owned member that keeps its holder busy, a step counts only if it changes a field or makes an output; a turn that only clears the outputs of the step before does not count.
- Want one copy per member? Give the process a parameter with a domain, `private static func baker(@In(\Self.processes) id: Int) async throws`, and pass `id` to each step. That’s a process family.
- A procedure is a private `async` instance method. Await it in one place.
- The generated `position` tells you where a process is. Its enum contains the steps in reading order, plus `.finished`. For a family it’s `position[id]`. Compare it to a Swift case such as `.start` or `Position.start`, even when `@TLAName` gives that step a different formal name. You can read it. The machine sets it.
- The machine tracks progress and schedules internal turns. Call the machine’s public inputs from your app.
- Use `if let` or `guard let` to unwrap an awaited step’s optional value.
- Use `for i in 0..<3` to run the same steps in order. The bounds can be integer literals or static integer constants. Each iteration must await a step.
- To pass a procedure’s last step result to the caller, write `return try await read()`. Each branch can return a different awaited step. The return takes no extra turn.

Example

```swift
@TLAModel
struct HourClock {
    private(set) var hr: Int = #anyOf(1...12)

    @Process
    private static func clock() async throws {
        while true {
            try await tick()
        }
    }

    @Step private mutating func tick() {
        hr = hr == 12 ? 1 : hr + 1
    }
}
```

A step that waits:

```swift
@Step private mutating func waitForTurn(_ id: Int) -> Progress<Void> {
    guard turn == id else { return .pending }
    return .completed()
}
```

### Several processes

A model can have more than one `@Process`. Each one runs on its own and keeps its own position.

```swift
@TLAModel
struct Handoff {
    private(set) var ready = false
    private(set) var taken = false

    @Process private static func producer() async throws {
        try await offer()
    }

    @Process private static func consumer() async throws {
        try await take()
    }

    @Step private mutating func offer() {
        ready = true
    }

    @Step private mutating func take() -> Progress<Void> {
        guard ready else { return .pending }
        taken = true
        return .completed()
    }

    @Invariant var takenAfterOffer: Bool { !taken || ready }
    @Temporal var eventuallyTaken: TemporalProperty { .eventually(position.consumer == .finished) }
}
```

- With one process, claims read `position`. Add a second and they read `position.producer` and `position.consumer`, or `position.worker[id]` for a family. Each process has its own enum, named after it: `ProducerPosition`, `ConsumerPosition`. Plain `position` no longer compiles, and the error says which names to use.
- A step or procedure belongs to the one process that awaits it. To share code between two processes, give each its own step and call a private helper from both.
- Each process is fair on its own. The model has finished when every process has finished. A stop is a finding while any process has not.
- A process in a model with several can’t await a linked member, and can’t call a procedure that returns from more than one place. Keep one process for those.

### Where sync and async go

An `await` can suspend a process. A synchronous helper runs in its caller’s turn.

| What | Sync or async | Why |
| --- | --- | --- |
| `@Action` | sync, `mutating throws` | One call from outside is one atomic step |
| Named process step | sync, `@Step private` | Each awaited step runs in one turn |
| `@Process` function | `private mutating` or `private static`, `async throws` | Schedules synchronous regions and explicit steps |
| Procedure | `async`, private | A small process inside a process. It awaits several steps, so other work can run between them. A process calls it with `try await` |
| Helper | sync, private | Not a step. Its code becomes part of the step that calls it, so nothing can run in the middle. A step calls it with no `await` |
| Claims | sync, computed properties | Read one state and change nothing |

Keep actions and named steps synchronous. Put waits in a process or one of its async procedures.

### Steps and processes, step by step

Actions and steps are both synchronous, atomic, mutating methods. The only difference is who decides when they run.

|  | Action | Step |
| --- | --- | --- |
| Declared as | `@Action mutating func`, public | `@Step private mutating func`, awaited by a process |
| Runs when | The outside world sends it: your app, or the checker at any moment | Its process is at its `await`, and its `#when` conditions pass |
| Fairness (the promise that it eventually runs) | The caller must keep it | The runtime keeps it |

A process can request a value from a linked member with `try await inventory.reserve()`. See [sharing a service](CheckingMachinesTogether.md#sharing-a-service). It cannot await an action of its own model. Use a helper for work that belongs to the current turn.

Example: a device that answers pairing requests.

```swift
@TLAModel
struct Device {
    @Outputs enum Output: Hashable, Sendable { case accepted }

    private(set) var requested = false
    private(set) var checking = false
    private(set) var bound = false

    // Input: the world asks to pair.
    @Action mutating func pairRequested() throws {
        try #when(!requested && !bound, "Already pairing or paired")
        requested = true
    }

    // The order the device works in.
    @Process private static func run() async throws {
        while true {
            try await takeRequest()
            try await bind()
        }
    }

    @Step private mutating func takeRequest() throws {
        try #when(requested)        // waits here until there is a request
        requested = false
        checking = true
    }

    @Step private mutating func bind() {
        checking = false
        bound = true
        outputs.accepted()
    }
}
```

One run, one row per atomic step:

| # | Who | What happens | Position after | requested | checking | bound |
| --- | --- | --- | --- | --- | --- | --- |
| 0 |  | Start | `.takeRequest` | false | false | false |
| 1 | App | `send(.pairRequested)` | `.takeRequest` | true | false | false |
| 2 | Machine | `takeRequest()` runs: its `#when` now passes | `.bind` | false | true | false |
| 3 | Machine | `bind()` runs, sends `accepted` | `.takeRequest` | false | false | true |

What to notice:

- At row 0 the process is parked at `takeRequest`. Its `#when(requested)` fails, so the step isn’t enabled and nothing runs. That’s not a deadlock: an action can still show up.
- After each step the machine replays `run()` to find the next `await`. That’s how `position` moves, and you never write it.
- Between rows 2 and 3 anything else can happen: another process’s step, a wire delivery, another outside action. The checker tries every order. In the app, the machine runs the enabled steps after each `send`, in a fair order.
- `outputs.accepted()` goes out when `bind()` commits, as part of that step.

Wait, how does `run()` await `takeRequest()` when `takeRequest()` is sync? `run()` is `static`, so in there `takeRequest()` can’t mean the instance method. The macro writes a `static async` twin for each step. Awaiting the twin tells the machine “the process waits here”, and when the step runs, the machine calls your own sync method on the state. You write the step once as plain sync code, and the process still reads like plain async code.

## Outputs

A machine sometimes needs to call things outside its scope or control: start a camera, write a file, send a packet. For this we use `@Outputs`: the model’s outputs, the same way actions are its inputs.

Rules

- Declare the outputs once as an `@Outputs` enum inside the model's struct, one case per output. A model has at most one, and any name works; `Output` reads best. `@Outputs` goes only on an enum nested directly in a `@TLAModel` struct.
- A model holding it names the type through the model: `Camera.Output`.
- Your app handles every output in one place: `connect { output, state in switch output { … } }`. You get each output as a value with its arguments, and the state right after the step that made it.
- Inside a step, call `outputs.startCapture()`. The arguments are captured right at that line.
- Requests go out only after the step commits, in the order the step made them. A step that fails its `#when` sends nothing.
- The checker writes down every request but never calls your receiver. Checking or refusing an action never touches the real world.
- The answer comes back as an ordinary action: the camera’s callback sends `.writerFinished(attempt:)`. Outputs go out, and everything comes back in through actions.
- Outputs carry only what the machine needs to decide. File URLs, buffers and handles stay in your app.

Example

```swift
@TLAModel
struct Camera {
    @Outputs
    enum Output: Hashable, Sendable {
        case startWriter(attempt: Int)
        case stopWriter(attempt: Int)
    }

    private(set) var attempt = 0
    private(set) var recording = false

    @Action mutating func record() throws {
        try #when(!recording && attempt < 2, "Already recording, or out of attempts")
        attempt += 1
        recording = true
        outputs.startWriter(attempt: attempt)
    }

    @Action mutating func writerFinished(@In(1...2) attempt: Int) throws {
        try #when(recording && attempt == self.attempt, "Not this recording")
        recording = false
    }
}
```

And in the app:

```swift
let camera = try Camera.Machine.makeMachine()
let session = camera.connect { output, state in
    switch output {
    case .startWriter(let attempt): writer.start(attempt: attempt)
    case .stopWriter(let attempt): writer.stop(attempt: attempt)
    }
}
try session.send(.record)
```

An output with no values is a case with no payload:

```swift
@Outputs enum Output: Hashable, Sendable { case tick }
```

## Composing machines

Every model is a black box: actions go in, effects come out. Hold models as members and say, in plain Swift, what happens to each output.

Each member carries one of two marks:

| Mark | What it means | Waits? |
| --- | --- | --- |
| `@Owned` | Part of this model. Its own code may call the member's actions and read its state. | Never: its outputs are taken inside the same step |
| `@Linked` | Runs on its own. Accepts one-way messages and typed requests from a process. | Yes: what is sent to it and what it says is in flight, taken in a later step |

Rules

- Every member is marked. A stored model without a mark is a compile error at its line. Members can be declared anywhere: another file, another module, or nested right inside.
- Each member with outputs has one handler, `@Outputs(of: \Self.member)` for an owned member or `@Outputs(of: \Self.$member)` for a linked one. Write a plain `switch` over the member's output enum, so the compiler tells you which output you forgot. A case calls another member's action, changes own state, sends an own effect, or sends through a linked member's door. An explicit named case whose only statement is `break` and that ignores the whole payload drops the output on purpose. The sender still evaluates its arguments, including any expression that can trap.
- The model's inputs are its own `@Action` methods. A forwarding action is one line: `@Action mutating func tapPair() throws { try phone.tapPair() }`.
- An owned member's outputs are handled inside the step that made them. If the handler refuses, the whole step is refused.
- A linked member's retained outputs and the messages at its door wait for later delivery steps. The checker tries every permitted order. Its inbox and outbox each hold one message, or as many as `@Linked(capacity: 2)` says. Explicitly dropped outputs never enter the outbox. A default arm or a payload-dependent match can still require space in the outbox. The runtime keeps deliveries fair.
- A linked member exposes typed messages and results. Its state stays private. Claims follow the same rule. Check private state inside the member and record replies in the parent.
- A model that holds other models can still have its own state, actions and effects.
- Every member's invariants are checked on every state of the whole system. One `#check` can be placed at any layer to cover an individual model or composition as a whole.
- Checked alone, a model gets every input in every order. Held in a model, it only gets what that model sends it, so it reaches only states it could reach alone. An invariant that holds alone still holds in the composition, and a violation found alone may be one the composition never lets happen. Liveness is different: a temporal claim that holds alone can fail in the composition, if the input it was waiting for never comes.

Example

```swift
@TLAModel
struct Pairing {
    @Owned private(set) var phone = Phone()
    @Owned private(set) var device = Device()
    @Owned private(set) var server = Server()

    @Action mutating func tapPair() throws {
        try phone.tapPair()
    }

    @Outputs(of: \Self.phone)
    private mutating func phoneSaid(_ output: Phone.Output) throws {
        switch output {
        case .pairRequest: try device.pairRequested()
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: Device.Output) throws {
        switch output {
        case .check: try server.check()
        case .accepted: try phone.paired()
        case .refused: try phone.rejected()
        }
    }

    @Outputs(of: \Self.server)
    private mutating func serverSaid(_ output: Server.Output) throws {
        switch output {
        case .allowed: try device.allowed()
        case .denied: try device.denied()
        }
    }

    @Invariant var pairedMeansBound: Bool {
        phone.state != .paired || device.state == .bound
    }
}
```

A linked member, an own effect and a dropped output:

```swift
@TLAModel
struct Doorbell {
    @Outputs enum Output: Hashable, Sendable { case chimed(count: Int) }

    @Owned private(set) var bell = Bell()
    @Linked var chime = Chime()
    private(set) var deliveries = 0
    private(set) var confirmed = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: Bell.Output) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        case .battery: break
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: Chime.Output) {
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

## Choices: #when, #oneOf, #anyOf, #choose, @In

A handful of small words say where the machine could go more than one way. Everything else is plain Swift.

| Word | Where | Means |
| --- | --- | --- |
| `try #when(x)` | in a step | The step can run only when `x` is true. `try #when(x, "reason")` also says why not, for the app |
| `let v = try #oneOf(s)` | in a step | Try each member, with one successor (next state) for each. If `s` is empty, there is no successor |
| `#anyOf(s)` | in a starting value of a  state`var` | The checker starts a run from each member. The app picks one when it makes the machine: `makeMachine(hr: 7)` |
| `#choose(from: s) { test }` | anywhere | The least member that passes the test, in the order of formal values, so the same in each run. Enum cases without raw values come by the spelling of their names, so renaming a case can change the pick |
| `@In(domain)` | on an action parameter | The values that the checker tries for that argument |

Rules

- `#oneOf` is never random. The checker runs the action once for each member. In the app, if exactly one member lets the action finish, that one runs. If more than one does, `send` throws instead of picking, and you pass the value yourself: `send(.serve, choosing: customer)`.
- `#choose(from:where:)` is the one way to pick a fixed member. `.first` or `.first(where:)` on a `Set` or `Dictionary` field is a compile error, because two equal sets can list their members in different orders. On an `Array` or a range, go for it.
- For the least or greatest Int in a nonempty collection, write `#choose(from: xs) { x in xs.allSatisfy { x <= $0 } }` for the least or use `>=` for the greatest. Guard against an empty collection when the model permits one.
- Set algebra takes array literals as Swift does: `members.subtracting([x])`, `members.intersection([a, b])`, `members.isSubset(of: [a, b])`. No `Set(...)` around the literal.
- No logic that depends on the order you walk a `Set` or `Dictionary`.
- Swift evaluates `if ready, try #oneOf(flags)` from left to right. If `ready` is false, the `else` branch runs once. If `ready` is true and `flags` is empty, the step has no successor.

Example

```swift
@Action mutating func serve() throws {
    try #when(!waiting.isEmpty, "Nobody is waiting")
    let customer = try #oneOf(waiting)   // the checker tries each
    waiting.remove(customer)
    served.insert(customer)
}

@Action mutating func elect() throws {
    leader = #choose(from: alive) { $0 > 0 }  // always the same one
}
```

## Claims

A claim describes what you expect the model to do. Most claims are computed properties.

| Mark | Asks |
| --- | --- |
| `@Invariant` | True in each state that the machine can reach |
| `@Reachable` | Some run gets to a state where this is true |
| `@Eventually` | Every run gets to a state where this is true |
| `@AlwaysEventually` | This keeps coming back, in every run |
| `@EventuallyAlways` | Every run gets to a point where this is true for good |
| `@LeadsTo(from: \Self.waiting)` | Each time `waiting` is true, this is true then or later |
| `@Assumption` | The configuration is correct before anything runs |
| `@Constraint` | The checker explores only the states where this is true. This limits a search. It does not limit the app |
| `@ActionConstraint` | The checker follows only steps for which this method returns true. The app can still take other steps |
| `@StateView` | Two states with the same view count as one state |
| `@Symmetry` | These values are interchangeable, so the checker can skip states that are mirror images |
| `@Refinement` | Every run of this model is also a run of a simpler model, seen through a mapping |

Rules

- In `@ActionConstraint func allowed(next: Self) -> Bool { next.count <= count + 1 }`, `count` is the old value. The new value is `next.count`.
- The checker tests reachability and invariants on a rejected successor, then stops there. For each `@Reachable` claim, Export writes a separate `.reach.<claim>.cfg` file. A violation of the negated claim gives a witness.
- A claim only asks. Writing an invariant doesn’t stop your app from breaking it. The check tells you that it can.
- Invariants, reachables, initials, assumptions, constraints and views run your own Swift property.
- `@Eventually`, `@AlwaysEventually`, `@EventuallyAlways` and `@LeadsTo` talk about a whole run instead of a single state. [The Infinite Deli](WhatsTrueOverTime.md) shows them on a deli.
- An `@Invariant` that reads `previous`, the model one move ago, is true on every move: `nowServing >= previous.nowServing`. Only a check reads `previous`.
- A time mark on `TotalMap<Id, Bool>` makes one promise for each id. The ids come from a type’s cases, a setting or a constant, so every state has the same ones. `@Eventually` may instead read its ids from state and return `[Id: Bool]`, with a `Bool` or `CaseIterable` key: an id that ever shows up is later there with its Bool true, and an id that never shows up owes nothing.
- An `@Eventually` claim almost always needs actions to be annotated with an associated fairness (next section). Without it, a run where the machine just stops and nothing ever happens again is a legal run, so the claim fails on it. Fairness tells the checker which steps can’t be put off forever.
- An `@Action` with no mark makes no promise. If a liveness claim fails because an action stays possible and is never taken, the report names that action and suggests marking it `@Fair`. An `@Action` that forwards to a member takes its own mark. Deliveries to and from linked members, and processes, are fair with no mark (see Fairness).
- A claim reads state. It never changes it.

Example

```swift
@Invariant var honestBadge: Bool { !clean || saved == edited }

@Reachable var canFinish: Bool { saved == 2 }

var isWaiting: Bool { phone.state == .waiting }

@LeadsTo(from: \Self.isWaiting) var requestIsAnswered: Bool { phone.state != .waiting }
```

Give different promises separate names. When the same promise applies to many values, return a `TotalMap` with one `Bool` for each. This claim checks every customer:

```swift
@Eventually var everyoneEats: TotalMap<Customer, Bool> {
    TotalMap { customer in fed.contains(customer) }
}
```

### Refinement

A refinement says that a detailed model does what a simpler one says, as seen through a mapping. Write a computed property that returns the simpler model itself, built from this model's state.

Rules

- `@Refinement var name: Abstract { Abstract(...) }`. `Abstract` is another `@TLAModel` in the same module.
- Build it with its full initializer: each `let` setting and each state property, by name, in the order declared. SwiftTLA gives every model this initializer, so the Swift compiler checks that the mapping names every part with the right type.
- The check asks that the mapped start is a start of `Abstract`, and that each step either is a step of `Abstract` or leaves the mapped state unchanged. It also asks that the mapped run keeps `Abstract`'s fairness, so a refinement is a liveness claim too.
- Use `@Refinement(behavior: .initialAndNext)` to check the start and steps alone. This leaves out the simpler model’s fairness promises.
- A setting can depend on another setting, as in `Counter(limit: limit + 1, value: count)`. It stays fixed for the entire run.
- Name one owned member directly, as in `House(bell: frontBell)`. This carries the same member’s state and process position through every step. Pass a linked member by its own door, as in `House(chime: $chime)`. Its state, inbox and outbox carry over unchanged. A mapping cannot swap two doors or clear a queue.
- Process positions, values kept between steps and pending outputs carry over unchanged. The two models must agree on their names and types.
- In a model with members, pass Swift values directly. Its refinement runs the getter and cannot use `formalProjection`.
- To map a process family with different step names in a model without members, mark the simpler model with `@TLAModel(refinementTarget: true)`. Pass `position: SwiftTLA.formalProjection(labels)` last in its initializer. Give each process ID the label of the step it should wait at. Use the label in `@TLAName` if the step has one.
- The mapping only reads state, like any claim.

Example

```swift
@TLAModel
struct Counter {
    let limit: Int
    private(set) var value = 0

    @Action mutating func increment() throws {
        try #when(value < limit)
        value += 1
    }
}

@TLAModel
struct TwoDigitCounter {
    private(set) var tens = 0
    private(set) var ones = 0

    @Action mutating func tick() throws {
        try #when(tens * 10 + ones < 99)
        if ones == 9 {
            ones = 0
            tens += 1
        } else {
            ones += 1
        }
    }

    @Refinement var asCounter: Counter { Counter(limit: 99, value: tens * 10 + ones) }
}
```

## Fairness

Fairness says what can’t be ignored forever. An action with no mark can be ignored forever: the caller decides whether it ever comes. A process is different: the runtime runs it, so it is fair unless you say otherwise.

| Mark | Means | TLA+ |
| --- | --- | --- |
| `@Fair` | If it stays enabled, it eventually occurs | `WF` (weak fairness) |
| `@Fair(.strong)` | If it becomes enabled again and again, it eventually occurs (not for a step that sends to another model; see below) | `SF` (strong fairness) |
| `@Unfair` | This step of a process can wait forever | Left out of the process’s promise |

Rules

- An action with no mark makes no promise. Put `@Fair` on the thing that’s fair: the model struct (the whole next step) or one `@Action`.
- A process is weakly fair with no mark: the runtime keeps running it, so a step that stays possible eventually runs. `@Fair(.strong)` on the process asks for strong fairness. Plain `@Fair` on a process says nothing new, so it is a compile error.
- With several processes, each process gets its own promise. One process that keeps running can’t stand in for another that never gets a turn.
- In a process family, each member gets its own promise: one for each member. `@Unfair` on a step leaves that step out, the classic case being a non-critical section where a process may wander off forever. `@Unfair` goes only on a step.
- On an action with parameters, plain `@Fair` is one promise for the whole action: if `deliver` stays possible, some `deliver` happens. That could be `deliver(to: 1)` every time while `deliver(to: 2)` waits forever. `@Fair(.each)` makes a separate promise foreach value in the parameter’s domain, so every recipient that can be delivered to eventually is. Use it when each argument stands for someone who must not be starved.
- A mark covers one action, step or process. To promise something about a group, like “one of `send` or `retry` keeps happening”, declare a `@Fairness` property on the model that lists them.
- Wires need no fairness annotation. Each linked model runs on its own actor, and its steps, deliveries included, are weakly fair: a step that stays possible runs. This rests on the executor giving every actor with work a turn. The runtime assumes that and does not check it.
- `@Fair(.strong)` holds only for a step whose chance to run depends on its own model. A step that sends to another model’s mailbox, with `$member.send` or an awaited linked call, also waits for room there, and another sender can take that room each time it frees. So that step is only weakly fair, and the compiler refuses `@Fair(.strong)` on it. Sending your own outputs to your holder is fine.
- When a liveness claim fails because an action stays possible and is never taken, the report names that action and suggests `@Fair`.

Example

```swift
@TLAModel
struct Bakery {
    let processes: Set<Int>
    // ...

    @Process
    private static func baker(@In(\Self.processes) id: Int) async throws {
        while true {
            try await nonCritical(id)
            try await takeTicket(id)
            try await enter(id)
        }
    }

    @Unfair @Step private mutating func nonCritical(_ id: Int) { }
    // ...
}

@Fair @Action mutating func deliver() throws { ... }
```

## Checking

One line in a test checks the whole model: every start, every action, every claim.

Rules

- Add `plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]` to the Swift package target that declares the models. The plugin checks the whole target and writes its TLA+ files at build time.
- Add `swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]` to the same target. Without it, a member that another module adds to a standard type reaches every file of the target, and the build stops.
- An extension of a type from another module may not declare a member named like a word a model reads (`filter`, `count`, `isEmpty`, or a name a model writes) or a name the code `@TLAModel` writes calls (such as `get`), and may not add a conformance. Its `init` or `subscript` needs a parameter with no default whose label no model writes, as in `init(host: String)`. The gate cannot tell whether `Array` or `Set` adopt that type. Give the member a name of your own, or move the extension to a target without the plugin.
- A record or enum a model holds is declared in a file that imports only SwiftTLA and the libraries the target depends on. Swift takes its `==` and `hash` from what that file imports. A file that imports another module may not add a conformance to a type declared in another file.
- Underscored attributes such as `@_implements` and `@_exported` are not in the subset, in backticks too. `@_spi` and `@_disfavoredOverload` are.
- With `MemberImportVisibility`, a test file that calls `#check` imports `SwiftTLA` as well as `SwiftTLATesting`.
- If the record is missing or out of date, `#check` fails the test and gives no report. Its message shows the line to add to that target in Package.swift. The macro reads one declaration, so without the gate's reading of the whole module a check could pass on code the gate refuses.
- `let report = try await #check(Model.self)` goes in a Swift Testing test (add the `SwiftTLATesting` product). It runs in a child process, so if an action crashes, the test fails with the action, its arguments, the state and the trace, and your test run keeps going.
- All claims are checked by default. `claims: \.a, \.b` narrows the check to the claims you name; the others are not evaluated, and the report lists them as left out.
- A stop is a finding only when some process has not finished and no step can run. A model with no process never stops this way, and a finished process is never stuck.
- Pass `configuration:` for a model with inputs, and `maximumStates:` to change the limit (one million by default).
- `failing: \.c` names a claim you expect to fail, such as a defect a test keeps on purpose. The claim is checked, and the test passes when it is violated (or, for `@Reachable`, not reached) and everything else holds. The report still shows the failure.
- `fairness: \.g` assumes a `@Fairness` group instead of the model's own fairness.
- `#check` returns the full report: the outcome (`.held`, `.violated(claim)`, `.stopped`, `.neverIdle`, `.runsPastGuard`, `.crashed`, `.stateLimitReached` or `.undetermined`), each claim’s result, the counts (`distinctStates`, `transitions`, `depth`), the trace to a finding as numbered steps (each step’s action, its arguments and the state after it), and the witnesses that reach each `@Reachable` claim. A test asserts on the report with `#expect`. A finding already fails the test; the report still comes back.
- `.neverIdle` means a model with an input can keep taking its own steps forever, after an input or from its start, so its `send` may never return (a step that picks at random may leave the loop by chance). The trace ends in the steps that repeat.
- `.runsPastGuard` means every run stops, but one takes more than 100,000 steps after an input, and a running model stops there.
- The outcome says what you actually know: **held** (every reachable state seen, every checked claim true), **state limit reached** (bounded, so not a proof), or a finding with its trace, which you can replay through the same `send` your app uses.
- An expected failure is still a failure in the report. Name it in `failing:`, or wrap the check in `withKnownIssue`; either way the test notes that you saw it coming.
- For a model composed of submodels, one `#check` on the outer model checks the submodels too.
- Belt and suspenders: `#check` runs your real Swift. TLC checks the exported TLA+. The two should agree state for state, and the comparison tool shows you that they do.

Example

```swift
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func holds() async throws {
    let report = try await #check(TicketOffice.self)
    #expect(report.outcome == .held)
}

@Test func smallOffice() async throws {
    let report = try await #check(TicketOffice.self,
                                  configuration: .init(buyers: [1, 2], seats: [1]),
                                  claims: \.noDoubleSale,
                                  maximumStates: 10_000)
    #expect(report.claims["noDoubleSale"] == .held)
}
```

## Naming

Every state field, action, step, process and claim appears in traces, reports and the exported TLA+ under its Swift name. Use `@TLAName("X")` to give it a different name in the model’s TLA+ representation, usually to match an existing TLA+ spec you’re porting. `@TLAName` is the one rename. The TLA+ module name works the same way: put `@TLAName("HourClock")` on the model struct. A process takes it too: `@TLAName("Clock") @Process`.

Example

```swift
@TLAName("HourClock") @TLAModel
struct Clock { ... }

@TLAName("Clock") @Process private static func run() async throws { ... }

@TLAName("hr") private(set) var hour: Int = #anyOf(1...12)

@TLAName("HCnxt") @Step private mutating func tick() { ... }

@TLAName("TypeOK") @Invariant var validHour: Bool { (1...12).contains(hour) }
```

## What you can’t write

SwiftTLA accepts a subset of Swift, so it can check exactly what your code does. The rules make sure that whatever your app can do, `#check` already tried. If your code breaks a rule, Xcode shows a compile error on that line, with a fix-it when possible.

1. **Only actions are public and mutating.** Steps, procedures and helpers are private. The initializer is exempt.
2. **State is `private(set) var`.** Read it from outside, change it only through actions.
3. **State holds values, not references.** No classes or actors.
4. **No hidden inputs.** No time, randomness, UUIDs, globals, `static var`, environment, files, network or console, and a process awaits only its own steps and procedures.
5. **No order-dependent walks over a `Set` or `Dictionary`.** Use `#choose(from:where:)`, or sort first.
6. **Actions don’t call actions, and only a process calls a step.** Steps and actoins may share code through a private synchronous helper func. The one exception: an outer model’s action may call a submodel’s action to forward it.
7. **Nothing unsafe.** No escaping `inout`, and nothing starting with `Unsafe` or `withUnsafe`.
8. **No overloads of standard collection methods in the model’s module.** The model’s steps are your Swift as the compiler resolves it. An extension of `Set`, `Array`, `Dictionary` or another standard type in the same module can add an `insert` or an `append` that Swift prefers, so the run changes and the exported TLA+ does not show it. The export tool rejects such an extension when it is in the model’s file.
