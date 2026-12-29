# Model authoring in SwiftTLA

Read the [authoring guide](AuthoringGuide.md) first: it walks through every
SwiftTLA word with its rules and an example. This page is the reference behind
it, with the exact semantics, the diagnostics and the compiler boundaries.

[Authoring guide](AuthoringGuide.md) · [Getting started](GettingStarted.md) · [Generated machines](GeneratedMachines.md) · [Checking machines together](CheckingMachinesTogether.md) · [Compiler design](Design.md)

## 1. Purpose

SwiftTLA defines a subset of Swift for authoring executable, model-checkable
state machines. The checker explores the generated machine your app runs, and
that machine runs your own compiled methods. The compiler also writes a TLA+
module, which a separate comparison tool can check.

**Our language contract is that every accepted construct has defined semantics
and every unsupported construct receives a diagnostic.** If the compiler silently
ignores a statement or guesses what a call means, treat that as a compiler bug.

The authoring API must make three questions easy to answer:

1. What can this machine do?
2. What should be true of its states and executions?
3. Under which finite configurations should we validate those claims?

Use a Swift reader's prediction as the readability check for an example.
Can they identify the possible starting states, predict one enabled action,
and give an example of a state that violates a rule? In HourClock, any hour
from 1 through 12 is a valid start, a tick at 12 produces 1, and 0 violates
the clock invariant. Use Swift names in the expressions people read. Explain a modeling choice where
it matters, such as whether several assignments happen in one action.

Use familiar Swift vocabulary when it conveys the behavior. Use `count` for the
number of members, `filter` to keep matching members, and `contains` to ask
whether a match exists. When a concept needs a new name, explain it with a
consequence the reader can predict. An invariant is a rule that must hold in
every reachable state. A guard determines whether an action can run. A false
guard disables that action. A broken invariant reports a failure.

### Language design rules

Finish supporting the Swift we already accept before adding more. An extension
needs a concrete application or model that the existing language cannot express
adequately. Record that use case, the rule, a working example and a failing
or boundary example in the [construct ledger](../Verification/Ledger/README.md).
Link the tests that check it.

Ask three questions before accepting a language feature or a new spelling.

- **Does it feel like ordinary Swift?** Show the smallest useful example. Prefer the
  Swift spelling a reader already knows when it carries the same meaning.
- **Can we define its semantics precisely?** Specify evaluation order, state changes
  and failure behavior. Give an unsupported example and a diagnostic that points
  to the authored code and explains the supported alternative.
- **Can we check the same behavior the application executes?** Exercise the generated
  machine through the checker and public API. Compare the complete result with an
  independently derived expectation. Identify choices that only the checker can make.

For example, Swift's `guard ready else { return }` returns from a function.
SwiftTLA's `#when(ready)` disables a transition when `ready` is false. An
enabled action that leaves the state unchanged and a disabled action can look
identical in a snapshot. They differ when checking whether the system is stuck.

Apply these rules when designing a feature, authoring a port, or reviewing a generated API.

1. **Declare the machine once.** Write a `@TLAModel` struct. `private(set) var` properties hold state and `let` properties without a value take configuration inputs. Declare inputs with `@Action`. When the order of steps matters, write a [process](#processes). To check several models together, hold them as `@Owned` or `@Linked` members of one model with an [`@Outputs` method](CheckingMachinesTogether.md) for each. SwiftTLA derives `Action` and the operations that drive the model.
2. **Carry Swift types through.** The state read from a machine and the actions sent to it have the author's types. Generic checking code uses `CheckableModel` and the checked value’s `Identity` and `Action` types. Resolve the meaning of an operation once in typed IR. Use a distinct formal collection type where Swift equality would merge values that the model distinguishes.
3. **Choose defaults by the values they admit.** With no parameters there is exactly one configuration, `EmptyModelConfiguration()`. With no effects there are zero request values, represented by `Never`. Both declarations can be omitted. An assumption-only module needs no invented state or action.
4. **Show the control flow that changes the graph.** One synchronous step body is atomic. Later statements see earlier writes. A false `#when` disables the current path. Each enabled choice contributes a possible successor. Preserve action arguments, fairness scope and trace labels.
5. **Put external work on the transition that requests it.** Capture arguments at the authored line. Deliver ordered requests after a successful commit. Checking enabledness, exploring, replaying, or rejecting an action invokes no receiver. A framework callback re-enters as a typed action. See the [camera's cancellation step](../Demo/Models/Sources/AVPipeline/CameraWorkflow.swift).
6. **Check in a test.** A model declares its claims. A Swift Testing test checks them with `let report = try await #check(Model.self)` and asserts on the report. See [Checking](#6-checking).

### Authored Swift source

Disk export, macro expansion and the engine generator use the same Swift source
nesting limit of 256. The limit counts Swift parser nesting, including brackets
and braces around the model. The same policy applies to reached linked
declarations and authored type spellings. Compilation diagnoses malformed source
or a source that exceeds that limit before lowering it.

### Types first

Swift types establish value shapes, connect action payloads to their domains and
give checking properties typed identities. Model predicates describe the
remaining semantic requirements, such as a bound relating a counter to a
configuration input. An equality-only key type limits the operations a model
can perform on a key, which lets the compiler identify eligible symmetries.
Compilation diagnoses unsupported operations with their source locations.
Both emitters use the same resolved types and declarations.

## 2. Inputs, processes and helpers

### Processes

A process describes which atomic operation can run next. Write the loop once
and let the compiler track its position. [HourClock](../Examples/Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift)
has one possible position, so it needs no extra stored control.

```swift
@Process private static func clock() async throws {
    while true {
        try await tick()
    }
}

@TLAName("HCnxt") @Step private mutating func tick() {
    hr = hr == 12 ? 1 : hr + 1
}
```

A model has three kinds of method:

| Kind | Mark | Access | Who calls it |
| --- | --- | --- | --- |
| Input | `@Action` | not private | The application sends it. The checker tries it in every state. |
| Step | `@Step` | `private` | Only the `@Process` function and the `async` helpers it awaits, with `await`. Each await is one atomic turn. |
| Helper | none | `private` when it is `mutating` | Any method or claim. It runs inside the caller's step. |

A step is a synchronous instance method marked `@Step`. The compiler reports
an error when the process awaits a synchronous method without `@Step`, and
its Fix-It adds the mark. It also reports an error when anything else calls a
step: an `@Action`, another step, a helper or a claim. To share code between
them, move it into a plain `func`. A `@Step` that no process awaits, a `@Step`
on an `async` or `static` method or on an `@Action`, and a `@Step` in a model
without `@Process` are errors too.

A process may also await an `async` instance method that itself awaits
steps. It has no mark and is ordinary Swift control flow between turns.
A successful turn publishes its writes and next position together. Other
processes can run between turns. A process function is `private static async
throws` and is not `mutating`. Each step is a `private` instance method.
The compiler resolves the destination of every step result from the process
function. The machine runs the authored step and advances to that destination.
The Swift machine and TLA+ use the same resolved continuations. A process model
runs on macOS 15, iOS 18 or later, and on Linux.

Use the generated machine's actions to advance a process. A process function
called outside its machine stops the program. Calling a helper
directly runs its ordinary Swift body and does not advance the generated
machine. `#oneOf` called outside a machine or a check also stops the program.

* A step may return a value, such as a `Bool`. The process reads it like any
  Swift value: `while try await scan() { }` repeats a turn until it returns
  `false`.
* A process family runs one process for each member of a finite population.
  Declare the domain on the process parameter, for example
  `@Process private static func baker(@In(\Self.processes) id: Int) async throws`,
  and pass that ID as the first argument of each turn.
* A claim reads where a process stands with `position`: `position == .finished`
  for one process, `position[id] == .critical` for a member of a family.
* A false `#when` publishes no successor for that branch. Application
  execution and the checker call the same step.

Keep a protocol's externally meaningful states explicit. Remove a manual
program counter when it only identifies the next instruction. Check the
complete set of starts, labeled edges, failure behavior and fairness scope
against the existing model before accepting a migration.

#### Stepping through a process

The [customer model](../Tests/SwiftTLATests/Semantics/TypedProcessTransitionFixtures.swift)
issues a receipt, then records it. The two calls establish when each action
can run.

```swift
@Process private static func run() async throws {
    try await collect()
    try await finish()
}
```

For a manual execution trace, commit one process turn at a time.

```swift
var customer = try TypedCustomerTurn.makeMachine(.init(ticket: 7))
try customer.step(.collect)
// receipt == 8, trail == 19
try customer.step(.finish)
// receipt == 8, trail == 8
```

Stepping `.finish` before `.collect` throws. Starting with `Int.max` exercises
a different failure. The first turn assigns 19 to `trail` before adding 1
to the ticket. The addition overflows, and Swift stops the program, as it
would in the app. A [`#check`](GettingStarted.md#check-a-model-in-a-test) of
the model reports the action, the state and the trace to it.

Gate resolves the continuation from `run()`. After `.collect` commits,
the next scheduled turn is `.finish`. Public `send(_:)` accepts `@Action`
inputs. The generated machine schedules its internal turns.

### Sending a request to a service

Some things a model starts need a reply from something it does not control: a
a payment processor, a timer, a delivery service. The model sends a request to a service and
waits for the reply. It declares the service as a protocol of its own, holds it
in a `@Service` property, and a process awaits the call:

```swift
@TLAModel struct Checkout {
    protocol PaymentProcessor: Sendable { func charge(_ cents: Int) async -> Receipt }
    enum Receipt: Hashable, Sendable, CaseIterable { case approved, declined }

    @Service @Fair var payments: any PaymentProcessor

    @Process private mutating func settle() async throws {
        while true {
            try await started()
            let receipt = await payments.charge(500)
            try await finish(receipt)
        }
    }
}
```

Each request is a step of the process. A check tries every reply the return
type allows: `Bool`, or a `CaseIterable` enum the model declares. A request
that returns nothing is a step that waits for the call to return. In the TLA+
the step is `\E answer \in {approved, declined} : ...`, named for the call
(`payments_charge`).

A running actor sends the request to the app instead. The app passes one
gateway when it starts the actor, a value that conforms to `Model.Services`,
the protocols of every `@Service` property the model has:

```swift
struct Backend: Checkout.Services {
    func charge(_ cents: Int) async -> Checkout.Receipt { ... }
}
let checkout = try await Checkout.Actor(services: Backend()) { output, state, inbox in ... }
```

Swift refuses a gateway that leaves out a call. The step waits until the
gateway replies and then takes the reply. The check tries every case that the
reply's enum and the error's enum declare. It does not read `allCases`, so a
hand-written `allCases` cannot narrow what the check tries. The gate also
refuses a hand-written `allCases`. A reply outside the declared cases cannot
happen in Swift, but if one did, it would stop the actor.
Swift offers no actor initializer without `services:` for such a model, so it
cannot start without a gateway.

`@Service @Fair` promises that every request gets a reply: the request's step
is fair with the rest of the process. Without `@Fair` nothing promises it, and
a check of a claim that needs the reply fails.

A service can fail. It says so with a typed error, an enum the model declares
that is `CaseIterable` and `Error`, and the process catches it:

```swift
protocol PaymentProcessor: Sendable {
    func charge(_ cents: Int) async throws(PaymentError) -> Receipt
}
enum PaymentError: Error, Hashable, Sendable, CaseIterable { case declined, timedOut }

let receipt: Receipt
do {
    receipt = try await payments.charge(500)
} catch {
    try await failed(error)
    return
}
try await finish(receipt)
```

The request is still one step. A check tries every reply and every error.
With a reply, the process keeps it and goes on after the `do`. With an error,
the process goes into the `catch`. When the `catch` does not read the error,
every failure is one outcome. On an actor, the error the gateway threw goes
into the `catch`.

The `do` holds only the request, because Swift's `catch` covers the whole
`do`. A reply goes into a `let` declared before the `do`, as above. The `do`
has one `catch` (`catch` or `catch let name`). To act on each case, pass the
error to a step that switches on it. A request that can fail outside a `do` is
refused for now, because an error that leaves a process is not checked yet. A
method that throws an untyped error is refused, because a check cannot list
its failures.

Three crossings connect a model with the world, and whoever starts an exchange
decides which one it is:

- The model starts something and needs the reply: a request to a service, such
  as a charge, a restock or a timer.
- The model tells the world something and waits for nothing: an output.
- The world starts something, such as an order or a button press: an
  `@Action` the app sends.

What is not built yet is a compile error at the authored line, never a failure
later. These are refused: a request in a process family, a model that both
holds members and sends requests to services, a model with services held as a
member of another model, a `@Service` property read outside a request, and a
reply type other than `Bool`, nothing, or a `CaseIterable` enum the model
declares (`Optional` replies come later).

## 3. Behavior and atomic step semantics

### Independent atomic steps

Write state as stored properties and steps as synchronous mutating methods.
In the [Ticket Office](../Demo/Models/Sources/TicketBooking/TicketOffice.swift),
`@In(Self.buyers)` gives the argument its finite domain.

```swift
@Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
    try #when(booked.isEmpty, "The seat is already booked")
    try #when(!pending.contains(buyer), "This buyer is already waiting for approval")
    try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
    pending.insert(buyer)
}
```

`Action.begin(buyer: 1)` is a bound action value. The checker enumerates the
domain of the action family. Its arguments can depend on fixed configuration
and constants. The machine runs your `@In` expression as Swift: the checker takes
each value once, in the order of formal values, and `send` accepts an argument
when the collection's own `contains` holds. A domain whose expression traps, such
as a reversed range, is a finding. To choose against current state, use `let buyer = try #oneOf(waiting)`
inside the method. An empty choice contributes no successor. A set's choice
order is not a source-order guarantee.

Put `@Action` and `@Process` on their respective model methods. A marker on a stored property is a diagnostic at the marker. Keep
the property as state and move the marker to the method that defines its
behavior.

### Names

Swift names are the TLA+ names everywhere. The model's module is named by its
struct, the process by its `@Process` function, an action or a step by its
method, a claim by its property, and a field by its name. `@TLAName("Name")` is
the one way to give any of them a different TLA+ name:

```swift
@TLAName("Clock") @TLAModel
struct ClockModel {
    @TLAName("tick") @Process private static func run() async throws { ... }
    @TLAName("Advance") @Step private mutating func advance() { ... }
    @TLAName("TypeOK") @Invariant var typeOK: Bool { ... }
}
```

`@TLAName(label: "Text")` on a State or Configuration field is a display label
for reports. It does not change a TLA+ name.

### Atomicity and assignment semantics

Later statements see preceding updates in the same step. An ordinary local
`let` keeps the value captured at its declaration, which lets two assignments
swap state without an intermediate state becoming observable. A late
`#when` filters that path and discards all of its writes, because the method
writes to a copy of the state. An application's `send` takes a random value of
each `#oneOf` and skips a value whose path a `#when` refuses. A refused send
commits nothing.

A read of `table[key]!` requires `key` in the dictionary. For
`table == [1: 8]`, the read at 1 produces 8. At 2 the read stops the program,
as it does in ordinary Swift. A preceding false `#when(key == 1)` disables
that path without evaluating the read. For example, [the boundary model](../Tests/SwiftTLATests/Frontend/LanguageExecutionBoundaryFixtures.swift)
also distinguishes a choice from `1...limit` at 0 and 1. At 0 the modeled
range is empty and the action has no successor. At 1 it has one candidate.

A plain `func` called by an action or a step runs within that same step and
sees its writes. It may compute a value, mutate state when it is `private
mutating`, and use plain Swift recursion, local functions and closure
parameters.

Declare outputs as an `@Outputs` enum inside the model's struct: each case is one
output. A model has at most one, of any name (`Output` reads best), and a model
holding it names it `Camera.Output`. `@Outputs` on anything else, such as a
protocol or an enum outside a `@TLAModel` struct, is an error. The methods on `outputs` take the declared payload types and observe the values at the request
site. An `@Action` or a `@Step` of the `@Process` requests outputs. The
requests of a step belong to that step and are delivered after it. A request in the process function or in an `async`
helper, between steps, is an error: "Request an output inside a step. Code between steps is only order." A connected session delivers requests in issue order after a successful
commit, each to the one handler the application gave it, which receives the
enum value. The checker and formal export observe request values without
invoking a handler. To deliver one model's outputs to another model's actions,
hold both as members of one model and wire them.
[Camera model](../Demo/Models/Sources/AVPipeline/CameraWorkflow.swift) · [Checking machines together](CheckingMachinesTogether.md)

### The model words

Four words are macros, so they stand out from plain Swift. Each expands to one
call of a SwiftTLA function that the check and the machine run inside your
compiled method, and the compiler reads the word itself for the formal meaning.

| Word | Where it may stand | Meaning |
| --- | --- | --- |
| `try #when(condition)` | An `@Action`, a `@Step`, or a helper func they call | A false condition refuses the step, and none of its writes lands |
| `let x = try #oneOf(values)` | Where `#when` may stand | Any member of a finite collection; the check tries each one |
| `#anyOf(values)` | The value of a stored state `var`, or in the model's `init` | The values the property starts from; the check starts from each one |
| `#choose(from: members) { test }` | Any model code | The least member that passes the test, in the order of formal values, so the same in every run |

`try` stays at the call: `#when` and `#oneOf` expand to throwing calls. Each
word refuses a place where it has no meaning, at compile time: `#when` or
`#oneOf` in a claim, a computed property, an `init`, the `@Process` function or
an `async` helper it awaits, or outside a model struct; `#anyOf` anywhere but a stored
state property's value or the model's `init`. Write the test of `#choose` as a
trailing closure. A collection must be finite: Swift itself refuses an open
range such as `0...`, which is not a `Collection`. The one unbounded domain,
`#anyOf(Array.all(of: alphabet))`, starts only from a supplied initial state.

An `@Action` cannot call another `@Action` of the same model, directly or
through helper funcs: one step of the shipped machine would be two steps of the
checked one. An action of a member model, `member.act()`, may be called.

`#choose(from:) { }` is the one way to pick a fixed member. Two equal Swift
sets can list their members in different orders, so `.first`,
`.first(where:)` and `.first { … }` on a `Set` or `Dictionary` field (or its
`keys` or `values`) is an error in a model body. An `Array` or a range has a
defined order, so this error does not apply to it.

When more than one member passes, `#choose` takes the one that comes first in
the order of formal values, and the TLA+ export writes the same order for
`Int`, `Bool`, `String`, an enum without payloads, an array of `Int` or `Bool`,
and a `Dictionary` or `TotalMap` whose keys and values are `Int`, `Bool` or such
an enum. For any other member type the export has no such order yet, so TLC
reports the step undefined unless exactly one member passes.

The order of an enum's cases is the order of their formal values, not the
order of the declaration. Cases with `Int` raw values come by value, and
cases with `String` raw values by that text. Cases with no raw value are model
values and come by the spelling of their names: `enum Party { case zed, alpha }`
picks `.alpha` first. So renaming a case can change which member `#choose`
takes. For the same reason, the TLA+ export refuses a `@Symmetry` over an
enum's cases when a `#choose` picks by the order of those cases: a permuted
state can pick a different member, and TLC would miss what the native check
finds.

Comma-separated conditions run from left to right. In
`if ready, try #oneOf(choices) { … } else { … }`, a false `ready` takes the
`else` branch once, even when `choices` is empty. If `ready` is true and
the choice is empty, the action has no successor. This distinction also
applies to a choice in an `else if` arm that an earlier arm skipped.

### Getting stuck and finishing

A process that reaches completion may expose the generated `.Terminating`
action. That action stutters at completion. Swift switches over the action
type must account for the case when it exists. An unfinished state with no
enabled transition is a deadlock. A loop with enabled transitions can still
fail a temporal progress property.

`#check` reports such a state as the outcome `.stopped`, with the trace to it.
A stop is a finding only when some process has not finished and nothing can
run. A model with no process never stops this way, and a finished process is
never a stop.

A model with state and claims but no `@Action` and no `@Process` is valid. Its
states are its starting states, and the checker checks the claims on each of
them. Its `Action` has no cases, so nothing can be sent to it. It has no next
step, so a start is not a deadlock. The TLA+ export writes `Next == FALSE` and
`CHECK_DEADLOCK FALSE`.

### Integer arithmetic

The `/` and `%` operators have their Swift meaning. Division rounds toward
zero. The remainder keeps the sign of the dividend. An action runs ordinary
Swift arithmetic. A turn that evaluates `count += 1` at `Int.max - 1` can
commit `Int.max`. At `Int.max` the addition overflows and Swift stops the
program. Division by zero stops the program in the same way. A false earlier
guard suppresses that evaluation. A short-circuited right operand of `&&` or
`||` is also skipped. The TLA+ export writes the form of `/` and `%` that
gives the same result as Swift.

## 4. Claims and checking scope

| Declaration | What it asks |
| --- | --- |
| `@Invariant` | The predicate holds at each reached state. |
| `@Reachable` | Some execution reaches a state satisfying the predicate. |
| `@Temporal` | The selected temporal formula holds on behaviors admitted by the model and fairness. |
| `@Eventually`, `@AlwaysEventually`, `@EventuallyAlways` | The Bool is true at some point (`<>p`), again and again (`[]<>p`), or from some point on for good (`<>[]p`) on every behavior admitted by the model and fairness. |
| `@LeadsTo(from: \Self.p)` | Each state where `p` is true is followed, then or later, by one where the Bool is true (`p ~> q`). |
| `@Assumption` | The configuration and constants satisfy a precondition. |
| `@Constraint` | Only matching states are admitted to exploration. |
| `@ActionConstraint` | The checker follows only steps the method allows, from `self` to `next`. |
| `@StateView` | A check can use the computed projection for state identity. |

State and action constraints limit exploration (see [Constraints](#constraints)).
A reachability witness establishes existence.
Reporting an absent target requires completion within the claimed scope.

A `@StateView` can merge complete snapshots. A check over those
representatives establishes its result only for the representatives.

An `@Invariant` whose body reads `previous`, the model one move ago, is a claim
about moves, `[][P]_vars`: it is asked on each step that changes the state,
never on the start. Only a check reads `previous`; it reads stored properties
of a model without members. A time mark on a property of type
`TotalMap<Id, Bool>` is one claim for each id, `\A id : <>P(id)`. The ids come
from a type's cases, a setting or a constant, so that every state has the same
ones. `@Eventually` may instead read its ids from state and return
`[Id: Bool]`, with a `Bool` key or an enum without payloads: for each value,
`(<>present) => <>(present /\ P)`, so an id that shows up is later there with
its Bool true and an id that never shows up owes nothing. A failed claim names
its id in the report: `everyoneEats[ann]`.

A `@Temporal` property is one temporal formula: `.always`, `.eventually`,
`.alwaysEventually`, `.eventuallyAlways`, `.leadsTo`, `.alwaysStep(on:)`,
`.all` and `.conditional`. The compiler reads which words the formula uses, and
in which nesting, once from the source. The checker then calls your property in
each state it asks about and reads only the truth values of the formula's
parts. So the words cannot depend on the state: write
`.conditional(test, then: ..., else: ...)`, not `if`. All parts of the formula
run each time, so a part that traps, such as a division by zero, is a finding
even where another part decides the answer. A step part,
`.alwaysStep(on: v) { before, after in ... }`, runs its closure only for a
step that changes `v`. An `@Invariant` can read `lastOutputs`, what
the move into its state said, in order: `lastOutputs == [.sent]`. Only the
checker knows it, so nothing else can read it, and a temporal property cannot
read it or `wasOnlyRequest`: it is checked on whole behaviors. A model with members keeps no
outputs in its state, so it has no `lastOutputs`, and a model whose claim reads
`lastOutputs` cannot be held as a member yet: Swift refuses both, with the
reason.

### Constraints

A constraint bounds the search. It limits which states and steps the checker
explores, like a final `#when` that only the checker sees. The machine's
`send` never reads it. A state constraint is a `Bool` property that the checker
reads in each state before it expands it:

```swift
@Constraint var fewMessages: Bool { sent <= 3 }
```

An action constraint is a method that the checker calls on the state before a
step, with the state after it. Use it to follow only some steps, for example
only steps that send at most one message:

```swift
@ActionConstraint func allowed(next: Self) -> Bool { next.sent <= sent + 1 }
```

`self` and the bare property names read the state before the step, and
`next.name` reads a stored property of the state after it. The method takes
exactly one parameter, `next: Self`, and is not `mutating`, `async` or
`throws`. A model can have several constraints of each kind; the checker
follows a step only when every action constraint returns true. Each is named
by its property or method, and `@TLAName("Name")` gives it another name. The
checker runs your own compiled code, so a trap in a constraint is a finding
like a trap in a claim. The TLA+ export writes the action constraints as one
`ActionConstraint` operator, with `next.name` as the primed variable `name'`,
and the configuration line `ACTION_CONSTRAINT ActionConstraint`. Every
check report names the constraints that limited it.

When an action constraint returns false, the step is not followed: the
checker adds no edge and does not explore the state after it through that
step. The state still counts as having a successor, so it is not
a deadlock, and the checker still evaluates invariants and reachability goals
at that excluded boundary state, so it can report an invariant failure
there.

### Fairness and symmetry

A process is weakly fair by default because the runtime keeps running it.
An action has no fairness promise until you mark it. Weak fairness concerns
steps that stay enabled. Strong fairness concerns steps that are enabled
infinitely often.

Linked members take separate turns on the composition’s actor.
The checker assumes weak fairness for deliveries. A delivery that stays
enabled eventually runs. Strong fairness holds only for a step whose
chance to run depends on its own
model. The last rule below says which steps that excludes.

- The whole model: `@Fair` on the model struct, above `@TLAModel`, makes the
  whole next step weakly fair, like TLA+ `WF_vars(Next)`. `@Fair(.strong)`
  makes it strongly fair.
- One action: `@Fair @Action` or `@Fair(.strong) @Action` on its method.
  Add `on: \Self.value`, as in `@Fair(on: \Self.value)`, to count only steps
  that change that property. `@Fair(.each)` and `@Fair(.strong, .each)` make
  the action fair for each choice of its arguments. Use `.each` only on an
  action with parameters.
- Use `@Process` for weak fairness or `@Fair(.strong) @Process` for strong
  fairness. Each member of a family gets its own promise. Mark a step
  `@Unfair @Step` when the process may wait there forever. This also applies
  to steps awaited by a procedure. A plain `@Fair` on a process is an error.
- Anything else is a typed `@Fairness` property: a group of actions taken
  together (`.weak(anyOf: [...])`), the whole next step with `on:` or
  `preserving:`, a rule quantified over a method parameter, a projection
  that is not one model property, or a selectable profile
  (`.excluding([...])`).
- Strong fairness is refused for a step that can send to another model's
  mailbox (a `$member.send` or an awaited linked call), whether the mark is
  on the step's action, its process, the model or a `.strong` rule. Such a
  step also waits for room in that mailbox, and another sender can take the
  room each time it frees. So the step is only weakly fair. Use `@Fair`.
  Sending your own outputs to your holder is fine.

The compiler rejects a `fairness:` argument on `@Action` or `@Process`. It
also rejects a `@Fairness` property that only restates the fairness of the
whole model, one action or one process. Each message names the mark to write
instead. In
[Dijkstra's mutex](../Examples/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift),
`@Process` supplies per-process progress and
`.excluding([.nonCritical])` declares a selectable profile. A profile changes
temporal assumptions without removing executable transitions.

Declare interchangeable values with `@Symmetry` where the model admits the
permutation. A generic model constrained to equality-only `TLAKey` can derive
symmetry among model-value keys that the configuration does not distinguish.
The export declares the permutations and leaves them off by default. Choose
a symmetry only for safety checks. Run temporal claims and refinements that
include fairness on the full graph. Use the full graph for exact state counts too.

## 5. Configuration

Stored `let` properties without defaults are configuration inputs. A model's
initializer can set state from those inputs. Stored defaults supply one start.
`#anyOf` in a field initializer supplies a domain of legal starts. A preferred
start selects a default for execution while the checker still explores every
legal start.

The generated `Configuration` keeps the input types. A plain input, such as
`let capacities: [Jug: Int]`, has no domain: its value is given when the run is
made. The initializer takes any value, and the export declares a `CONSTANT`
and binds it in the `.cfg` with no `ASSUME`. State a rule about a plain input
as an `@Assumption`. Write `@In(values)` on an input to give it a finite
domain, as on a parameter: `@In(0...3) let limit: Int`, or an earlier input by
key path, `@In(\Self.nodes) let leader: Int`. Then the initializer refuses a
value outside the domain and the export writes `ASSUME limit \in 0..3`. A
model without configuration has one empty configuration. An assumption-only model can validate its inputs without a
generated state machine. `#check(Model.self, configuration: ...)` runs its `@Assumption` getters themselves, in
order, until one is false, so a Swift trap in one, such as `(n + 1)...n`, is a crash in that assumption, as it is in
the app.

## 6. Checking

Check a model in a Swift Testing test. Add the `SwiftTLATesting` product to the
test target.

```swift
@Test func cyclingCounterStaysBelowThree() async throws {
    let report = try await #check(CyclingCounter.self)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 3)
}
```

`CyclingCounter` counts to 2 and resets to 0
([fixture](../Tests/CheckFixtures/ChildProcessCheckFixtures.swift)).

`#check` starts from every legal start and checks every claim the model
declares. It runs in a child process, so a trap in your code is a finding: the
outcome `.crashed` names the action and its arguments, what Swift said and the
line it named, with the trace to the state the action started from. Every
finding records one issue at the `#check` with the report's text, so the test
fails without an assertion, and the report still comes back.

The arguments after the model come in this order, each optional:
`configuration:` for a model with configuration inputs (one `#check` for each
configuration), `claims:` and `maximumStates:`.

```swift
let report = try await #check(TicketOffice.self, claims: \.noDoubleSale, \.everySeatSells)
let report = try await #check(TicketOffice.self, maximumStates: 10_000)
```

`claims:` names the claims to check: a key path to a claim property
(`\.noDoubleSale`, `\.phone.paired` for a claim of the member `phone`), or
`TicketOffice.respondsToEveryone` for a `@Temporal func`. Swift rejects a name
the model does not have; a member that is not a claim fails the check with
"`x` is not a claim of TicketOffice". The claims left out are not evaluated at
all. A reached state where some process has not finished and no step can run
ends the check as `.stopped`; a model with no process never stops this way.
`maximumStates:` is one million by default; the report
names the limit it ran with. A model with members is checked as its system
of members.

The report is the full result: the outcome (`.held`, `.violated` with the
claim's name, `.stopped`, `.crashed`, `.stateLimitReached` or
`.undetermined`), each checked claim with its result, the claims left out,
the constraints that limited the search, the fairness it assumed, whether a
stop was allowed, the state limit, the counts of the search, and for every
finding the trace: the starting state, then each step's action with its
arguments and the state after it, as field names and printed values. A failing
`@Temporal` claim's trace ends in a cycle, and `cycleStart` marks where it
starts. A reached `@Reachable` claim has its trace in `witnesses`.
`print(report)` lays it out as text with only the fields each step changed;
`report.verboseDescription` shows every field.
[Getting started](GettingStarted.md#check-a-model-in-a-test)

## 7. Types and compiler boundaries

Lowering must preserve declaration identity, resolved types, parameter
references, bindings, and source locations until the backend boundary. It must
not replace configuration parameters with literals or replace typed references with
display names. Both backends consume the same resolved model.

Serialization and backend emission perform the final representation conversion.
An unsupported conversion must produce a source-located diagnostic. Silent
information loss and reconstruction from rendered text are not valid fallbacks.

Use familiar Swift value types for model state: integers, booleans, structs,
enums, arrays, and sets. Authors must not translate ordinary records and
collections into parallel schema and value types just to declare model state.
Generate the formal projection at the boundary.

Use ordinary record construction and enum cases in state and transition
expressions. Unknown, repeated or missing fields and incompatible operations
are compilation errors. A `OneOf<First, Second>` value retains the selected
shape without adding a tag to its formal value. When a branch needs fields
from one alternative, establish that case before reading its fields.

Arrays use Swift's zero-based subscripts. Use a typed dictionary for sparse
keys and `ZeroBasedSequence` for a sequence represented by a contiguous
function with zero-based offsets. A collection operation preserves its
formal identity even when computation uses a different backing representation.

### Authored collection types

The model retains its Swift fields, including collections written through
type aliases. Computation can use a
different representation where formal identity requires it.

The compiler diagnoses violations of these two rules at compile time.

**One spelling of each collection type** (`mixedCollectionSpelling`). A model
writes each collection type the same way everywhere in its stored fields,
`Configuration` and records. Models write Swift's `Set`, `Dictionary` and
`String`; SwiftTLA's formal collection types are internal to the package. Use
`ZeroBasedSequence` for contiguous offsets starting at zero and `Dictionary`
for sparse keys.

**No hand-written equality in model state** (`customEqualityInModelState`).
Model state compares every value by its formal identity: two values are equal
exactly when TLA+ says they are. A struct or enum that writes its own `==` or
`hash(into:)` says something else, so it cannot be stored in model state,
`Configuration`, an action payload or a record those hold. To fix the error,
remove the hand-written members and let Swift derive them, or model the
distinction the custom equality was hiding as a field. The static
`equal`/`hash(_:into:)` pair the macro generates for a finite enum is not
custom equality.

With custom equality ruled out, Swift equality agrees with formal identity for
every model value, so Swift sets and dictionaries hold model values directly.

An authored `[String: Int]` field keeps its type. Its Swift keys enter the model
in Unicode NFC. A transition that tries to store a decomposed formal string as
a Swift key fails even when the dictionary has no equivalent key. The generated
machine also rejects any conversion that would merge keys and preserves its
snapshot when a send fails.

### Refinement mappings

Declare a computed `@Refinement` property returning the target model.
Supply its configuration together with its fields, as in
`Target(value: count, limit: bound + 1)`. The Swift type checker validates every supplied
field. Use `formalProjection(value)` only where two corresponding fields
need a structural conversion. The compiler constructs the destination
record, enum or collection with its own Swift type.

### Type inference must never guess

Infer a type only when the declared types, supported operations, and explicit
inference rules determine one answer. Ordinary, unambiguous inference remains
supported; this does not require an annotation on every expression.

If a type cannot be determined, compilation must fail at the relevant source
location. The diagnostic must explain what is unclear and where to write an
explicit type. If an operation is unsupported, report that instead of suggesting
that an annotation alone will make it work.

Do not select the first plausible type, silently widen to an untyped value,
inspect sample values to choose a type, or defer the decision until execution.
The generator, exporter, and checker must all consume the same resolved type.

The language contract is:

1. Require explicit types at boundaries where the inference rules do not
   determine one answer.
2. Check operations against typed operands and declared result requirements.
3. Store the resolved type with each model expression.
4. Pass that resolved result to code generation and export.
5. Reject ambiguity, invalid conversions, and unsupported expressions at their
   source locations. Do not recover types from runtime values or exported text.

Swift generic constraints must enforce valid authoring combinations, but the
macro cannot simply request all of Swift's inferred types. Swift macros operate
on syntax; they do not provide a general semantic type-query interface. See the
[Swift macro design](https://github.com/swiftlang/swift-evolution/blob/main/visions/macros.md).

### Helper functions

Write a typed `func` or `static func` inside the model. A helper has no mark.
It runs inside the step or claim that calls it and never introduces an atomic
turn of its own.

A helper is plain Swift: it may recurse, declare local functions and take
closure parameters. For a sequence of atomic turns, use a process instead.

An enum with payloads can model a recursive value, as shown by
[the search tree fixture](../Tests/SwiftTLATests/Semantics/RecursiveDataFixtures.swift).
Recursive structs are outside the supported authoring forms.

### Folding sequences

A sequence `reduce` visits elements from first to last and takes the accumulator
first. `foldRight` visits them from last to first and takes the element first.
Both return the seed for an empty sequence.

```swift
values.reduce(10) { result, item in result - item }
values.foldRight(10) { item, result in item - result }
```

With `values == [1, 2, 3]` these produce 4 and −8. Order also determines the
first reached arithmetic failure. Addition from zero over `[Int.max, 1, -1]`
overflows at the second element in a left reduction. The right fold reaches
`Int.max`. Use a sequence when an order is part of the rule.

### A library in its own module

Put a helper shared by models in an ordinary SwiftPM library target that depends
on `SwiftTLA` and `SwiftTLADeclarations`. Declare a case-less enum with
`@TLALibrary` and make each function clients call a public `static func` with a
typed signature and a [helper body](#helper-functions).

```swift
import SwiftTLA
import SwiftTLADeclarations

@TLALibrary
public enum AdmissionPolicy {
    public static func permits(_ ready: Bool, _ locked: Bool) -> Bool {
        ready ? !locked : false
    }
}
```

A holder can use a policy from a direct library dependency in its claims.
The [accessory reset example](../Demo/Models/Sources/AccessoryReset/AccessoryResetPair.swift)
imports `AccessoryPolicy` and uses the ordinary `@TLAModel` macro.
The [target](../Demo/Models/Package.swift) applies `SwiftTLAGate` so the checker
and TLA+ exporter can use the declaration of `ResetPolicy.accepts`.

Add a `.macro` target that depends on the library, `SwiftTLA`,
`SwiftTLAModelExpansion`, and the `SwiftCompilerPlugin` and `SwiftSyntaxMacros`
products from `swift-syntax`. List the library's type in the plugin.

```swift
import PolicyLibrary
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(AdmissionPolicy.self)
struct PolicyModelPlugin {}
```

The model's target depends on the library and plugin as well as `SwiftTLA` and
`SwiftTLAMacros`. Import the library and declare the plugin's model macro once
in that target.

```swift
import PolicyLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
macro PolicyModel() = #externalMacro(module: "PolicyModelPlugin", type: "PolicyModelPlugin.ModelMacro")
```

The extension role names the same conformances as `@TLAModel`. A model with
members (`@Owned`, `@Linked`) gets its `SystemMemberModel` conformance from it.

Attach `@PolicyModel` to the model. Call the helper from an action or predicate using its Swift name, for example
`admitted = AdmissionPolicy.permits(ready, locked)`.
The same function is callable with ordinary Swift `Bool` arguments outside the
model. During compilation, the linked declaration supplies the signature and
body. The generated machine evaluates the reached helper, and a compatible
TLA+ call such as this one uses the library operator through a named `INSTANCE`.
The library target must build before the plugin. A missing link or two linked
libraries with the same short name at the call produce a source diagnostic.

The
[SharedLibraryClient fixture](../Tests/Fixtures/SharedLibraryClient/README.md)
runs a public action against this policy.
