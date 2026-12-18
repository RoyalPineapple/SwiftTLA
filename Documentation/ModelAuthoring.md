# Model authoring in SwiftTLA

Author a model as an ordinary Swift struct annotated with `@TLAModel`.
Independent transitions are `@Action` methods. Use `@Process` when the
order of atomic turns is part of the model.

[Getting started](GettingStarted.md) · [Generated machines](GeneratedMachines.md) · [Compiler design](Design.md)

## 1. Purpose

SwiftTLA defines a subset of Swift for authoring executable, model-checkable
state machines. The native checker explores the generated machine your app runs.
The compiler also exports a TLA+ model for independent checking with TLC.

**Our language contract is that every accepted construct has defined semantics
and every unsupported construct receives a diagnostic.** If the compiler silently
ignores a statement or guesses what a call means, treat that as a compiler bug.

The language must express the full pinned, TLC-marked Validated Examples corpus described
in [Compiler design](Design.md#corpus-membership), including applicable variants
and configurations. Unsupported required features remain implementation work.

The authoring API must make three questions easy to answer:

1. What can this machine do?
2. What should be true of its states and executions?
3. Under which finite configurations should we validate those claims?

Use a Swift reader's prediction as the readability check for a corpus example.
Can they identify the possible starting states, predict one enabled action,
and give an example of a state that violates a rule? In HourClock, any hour
from 1 through 12 is a valid start, a tick at 12 produces 1, and 0 violates
the clock invariant. Keep the upstream names available for traces and use
Swift names in the expressions people read. Explain a modeling choice where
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
Link the results from the generated machine and applicable independent checks.
A test declaration alone does not establish that the check passed.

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

1. **Declare the machine once.** Write a `@TLAModel` struct. Stored variables hold state and uninitialized stored constants take configuration inputs. Declare independent transitions with `@Action`. When the order of steps matters, write a [process](#processes). SwiftTLA derives the `State`, `Action` and `Machine` types. The complete snapshot includes hidden control.
2. **Carry Swift types through.** The state read from a machine and the actions sent to it have the author's types. Generic APIs should obtain `State`, `Action`, `Configuration`, and `Effects` from the model. Resolve the meaning of an operation once in typed IR. Use a distinct formal collection type where Swift equality would merge values that the model distinguishes.
3. **Choose defaults by the values they admit.** With no parameters there is exactly one configuration, `EmptyModelConfiguration()`. With no effects there are zero request values, represented by `Never`. Both declarations can be omitted. An assumption-only module needs no invented state or action.
4. **Show the control flow that changes the graph.** One synchronous step body is atomic. Later statements see earlier writes. A false `#when` disables the current path. Each enabled choice contributes a possible successor. Preserve action arguments, fairness scope and trace labels.
5. **Put external work on the transition that requests it.** Capture arguments at the authored line. Deliver ordered requests after a successful commit. Checking enabledness, exploring, replaying, or rejecting an action invokes no receiver. A framework callback re-enters as a typed action. See the [camera's cancellation step](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift).
6. **Let the run choose its question.** A model owns the configuration type and the meaning of its predicates. A peer checks declaration supplies concrete values, selected claims, and expectations. Pass that same run to native checking and TLA+ export. See [the camera's selected checks](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraChecks.swift).
7. **Preserve observable behavior across representations.** Compare complete initial states, labeled transitions, ordered requests, reached failures with their operands and preceding bindings, and selected checking outcomes. For an upstream port, keep the published configuration and document any representation mapping in the comparator. Report bounded runs with their limits. An exhaustive comparison establishes agreement for that configuration. Proving preservation for every accepted program also requires a checked connection to both compiler outputs.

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

### What a model build checks

The generated Swift includes private functions that Swift type-checks without
calling them. They compare the types of authored fields with the generated
state and configuration and check selected uses, such as inserting a member
into a set. They do not run the initializer or explore any transitions.

The generated machine takes a step by calling the author's own method on a
copy of the model. Swift compiles that method, so the step the checker
explores is the method the app runs. Some models still step through code that
the compiler generates from its reading of the method: a model with a
procedure, and a process whose turns hand values to later turns.
The checks below cover that generated step.

Types alone cannot distinguish two `Int` fields. For example, in
`first = 1`, `second = first + 1`, `first = 3`, the addition must read the
first write even if the last write would eventually replace it. For supported
straight-line actions, the compiler records the source of each read before
processing its assignment. It checks the resolved operands against that order
and carries field and write identities through the generated step. The compiler
also checks that each field marker reads the declared storage directly.
The compiler checks both routes to the step. Public `send` must forward the
action it received to the commit switch. Native exploration must route each
case to its own visitor. Redirecting a case to another visitor can change
which transition the checker explores even when both functions have the
same Swift signature.

This additional check targets straight-line actions on unconfigured models
with `Int` and `Bool` fields and Swift sets and arrays of those types.
It covers selected arithmetic, comparisons, short-circuit conditions, set
insertion and removal, and array append. An action can also take a single
`Int` argument from a closed range of nonnegative integer literals. For
example, with `@In(1...2)` and a guard requiring a value greater than one,
only 2 can run. The guard excludes 1 and the domain excludes 3.

Other operations, branches and processes do not yet have the same identity
checks. A source-only TLA+ export does not establish that Swift has compiled
the corresponding model. Use a matching Swift build and independent checks
of the exported behavior for that comparison.

## 2. Architecture

```mermaid
flowchart TD
    A["Authored Swift model<br/>@TLAModel · @Action · @Process"]
    A --> B["Resolve bindings, types<br/>and semantics"]
    A --> C["Capture authored identities<br/>and compiler assumptions"]
    B --> D["Resolved typed program"]
    D --> E["Generate specialized Swift"]
    D --> F["Generate TLA+ and configuration<br/>with TLAPlusSyntax"]

    subgraph Integrity["Compile-time integrity"]
        G["Typed field projections<br/>and versioned operands"]
        H["Declaration and write<br/>identity checks"]
        I["Swift type checking<br/>and ownership enforcement"]
        G --> H
        G --> I
        H -->|Accepted| I
    end

    E --> G
    C --> H
    D --> H
    H -->|Rejected| X["Compiler diagnostic"]
    I -->|Rejected| X
    I -->|Accepted| M["Optimized Swift machine<br/>Library primitives · Atomic commits"]

    M --> N["Application execution"]
    M --> O["Native model checking"]
    F --> P["Independent TLC checking"]
    O --> Q["Verification reports<br/>and counterexamples"]
    O --> R["Compare states, transitions<br/>and property outcomes"]
    P --> R

    style Integrity fill:transparent,stroke:#64748b,stroke-width:1px
    style D stroke:#a855f7,stroke-width:2px
    style M stroke:#22c55e,stroke-width:2px
    style X stroke:#ef4444,stroke-width:2px
    style R stroke:#3b82f6,stroke-width:2px
```

The diagram shows the field-identity path for the straight-line actions
described above. SwiftTLA checks which declaration and write supplied an
operand. Swift checks how the generated step uses its type and consumes its
write scope. Either compiler can reject the step before the machine runs.

Prefer Swift spellings that lower to existing typed operations. For example,
`marked.insert(node)` lowers to one assignment of the union of `marked` and
the singleton set containing `node`. The statement reads the current value
of `marked` at that point in the step. Moving the insertion across a write
to `node` can change which member the step inserts.

Applications select transitions. Model checking explores transitions. Both call
the same generated step, and the step calls the author's method. Do not add an
expression interpreter to provide a second execution path for Swift model checking.

TLC runs separately. Application execution, Swift exploration, and ordinary
Swift tests do not invoke it.

### Processes

A process describes which atomic operation can run next. Write the loop once
and let the compiler track its position. [HourClock](../Ports/Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift)
has one possible position, so it needs no extra stored control.

```swift
@Process("Clock")
static func clock() async throws {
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
| Step | `@Step` | `private` | Only the `@Process` function and its procedures, with `await`. Each await is one atomic turn. |
| Helper | none | `private` when it is `mutating` | Any method or claim. It runs inside the caller's step. |

A step is a synchronous instance method marked `@Step`. The compiler reports
an error when the process awaits a synchronous method without `@Step`, and
its Fix-It adds the mark. It also reports an error when anything else calls a
step: an `@Action`, another step, a helper or a claim. To share code between
them, move it into a plain `func`. A `@Step` that no process awaits, a `@Step`
on an `async` or `static` method or on an `@Action`, and a `@Step` in a model
without `@Process` are errors too.

A procedure is an `async` instance method that awaits steps, like a small
process function. It has no mark. The
`@Process` function is the entry procedure. A process or procedure awaits a
procedure right after a turn, and the call ends that turn. Each procedure is
awaited at one place. It takes the process ID, a parameter of its caller or a
literal. A successful turn publishes its writes and next position
together. Other processes can run between turns. A process function is
`static` and is not `mutating`. Each step is a `private` instance method.
The machine runs the process function itself to learn which turn follows a
turn. It hands each `await` the result the machine holds for it, until it
reaches the turn that has no result yet. A process model runs on macOS 15,
iOS 18 or later, and on Linux.

Use the generated machine's actions to advance a process. A process function
called outside its machine stops the program. Calling a helper
directly runs its ordinary Swift body and does not advance the generated
machine. `#oneOf` called outside a machine or a check also stops the program.

* A Boolean predicate is itself a step. Both results commit and select a
  continuation. A false guard inside the step instead discards the candidate.
* Return `Progress<Void>` to repeat a turn. A `.pending` result commits the
  current writes and leaves the process at this step. A `.completed()` result
  commits and advances. Use `Progress<Bool>` when completion chooses
  between two continuations, as in Boulanger's wait for a peer.
* [Bakery](../Ports/Sources/UpstreamPorts/Bakery/Bakery.swift) runs a process
  for each member of a finite population. Declare the domain on the process
  parameter, for example `static func baker(@In(\Self.processes) id: Int) async throws`.
  Pass that ID as the first argument of each turn. The next step can consume a result
  saved in the process's own `@Control` slot. The saved maximum and peer are
  part of the snapshot, including when a check starts midway through a scan.
  Read live ticket numbers in the comparison step.
  With `processCount == 0` and a nonnegative ticket bound, its modeled
  `1...processCount` is empty. The per-process dictionaries are empty, and
  there is no baker action or per-baker fairness obligation. This is
  intentionally different from constructing `1...0` as a Swift `ClosedRange`.
* [Simple](../Ports/Sources/UpstreamPorts/TeachingConcurrency/TeachingConcurrency_Simple.swift)
  checks that `positionDomain == Set(processes)`. The domain includes finished
  members. Use `position[process] == .raiseFlag` to test a specific turn
  and `position[process] == .finished` to test completion. The generated machine owns
  this map, so a model cannot advance another process by assigning its position.
* A false `#when` publishes no successor for that branch. Application
  execution and native checking call the same step.
  The formal renderer consumes the same resolved program.

Keep a protocol's externally meaningful states explicit. Remove a manual
program counter when it only identifies the next instruction. Check the
complete set of starts, labeled edges, failure behavior and fairness scope
against the existing model before accepting a migration.

#### Sending process actions

The [customer model](../Tests/SwiftTLATests/Semantics/TypedProcessTransitionFixtures.swift)
issues a receipt, then records it. The two calls establish when each action
can run.

```swift
@Process("Customer") public static func run() async throws {
    try await collect()
    try await finish()
}
```

In the application, send one action at a time.

```swift
var customer = try TypedCustomerTurn.Machine.makeMachine(.init(ticket: 7))
try customer.send(.collect)
// receipt == 8, trail == 19
try customer.send(.finish)
// receipt == 8, trail == 8
```

Sending `.finish` before `.collect` throws. Starting with `Int.max` exercises
a different failure. The first turn assigns 19 to `trail` before adding 1
to the ticket. The addition overflows, and Swift stops the program, as it
would in the app. A [`#check`](GettingStarted.md#check-a-model-in-a-test) of
the model reports the action, the state and the trace to it.

The machine learns the next location by running `run()`. After `.collect`
it hands the first `await` its result, and the function reaches `finish()`.

## 3. Behavior and atomic action semantics

### Independent atomic steps

Write state as stored properties and steps as synchronous mutating methods.
In the [Ticket Office](../Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift),
`@In(Self.buyers)` gives the argument its finite domain.

```swift
@Action mutating func begin(@In(Self.buyers) buyer: Int) throws {
    try #when(booked.isEmpty)
    try #when(!pending.contains(buyer))
    try #when(!reserveFirst || pending.isEmpty)
    pending.insert(buyer)
}
```

`Action.begin(buyer: 1)` is a bound action value. The checker enumerates the
domain of the action family. Its arguments can depend on fixed configuration
and constants. To choose against current state, use `let buyer = try #oneOf(waiting)`
inside the method. An empty choice contributes no successor. A set's choice
order is not a source-order guarantee.

Put `@Action` and `@Process` on their respective model methods. A marker on a stored property is a diagnostic at the marker. Keep
the property as state and move the marker to the method that defines its
behavior.

Swift names identify methods and fields. An `@Action` method or a claim is
named by its method or property. `@TLAName("a")` on an action, a process turn
or a claim gives another formal name. Use `@TLAModel(named:)`
when retaining the upstream module name. A display label customizes the
report without changing the action, property or field identity.

### Atomicity and assignment semantics

Later statements see preceding updates in the same step. An ordinary local
`let` keeps the value captured at its declaration, which lets two assignments
swap state without an intermediate state becoming observable. A late
`#when` filters that path and discards all of its writes, because the method
writes to a copy of the state. Application dispatch succeeds only when it
selects a unique acceptable successor. A refused or ambiguous send commits
nothing.

A read of `table[key]!` requires `key` in the dictionary. For
`table == [1: 8]`, the read at 1 produces 8. At 2 the read stops the program,
as it does in ordinary Swift. A preceding false `#when(key == 1)` disables
that path without evaluating the read. For example, [the boundary model](../Tests/SwiftTLATests/Frontend/LanguageExecutionBoundaryFixtures.swift)
also distinguishes a choice from `1...limit` at 0 and 1. At 0 the modeled
range is empty and the action has no successor. At 1 it has one candidate.

A synchronous mutating helper called by the turn runs within that same
transition and shares its staged writes. It has no return value and cannot
recurse. A value helper computes an expression without writing model state.

Declare effects as an `@Effects` enum: each case is one output. `@Effects` on
anything else, such as a protocol, is an error. Register effects with
`@TLAModel(effects: CameraEffects.self)`. The methods on `effects` take the declared payload types and observe the values at the request
site. An `@Action` or a `@Step` of the `@Process` requests outputs. The
requests of a step belong to that step and are delivered after it. A request in the process function or in an `async`
procedure, between steps, is an error: "Request an output inside a step. Code between steps is only order." A connected session delivers requests in issue order after a successful
commit, each to the one handler the application gave it, which receives the
enum value. The checker and formal export observe request values without
invoking a handler. A paired model uses a typed `@PairBuilder` method to bind a
sender's effect to the receiving model's action. For a payload wire use the
receiver's generated `Action.Delivery` member.
[Camera model](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift) · [Paired models](Proposals/CheckingMachinesTogether.md)

### The model words

Four words are macros, so they stand out from plain Swift. Each expands to one
call of a SwiftTLA function that the check and the machine run inside your
compiled method, and the compiler reads the word itself for the formal meaning.

| Word | Where it may stand | Meaning |
| --- | --- | --- |
| `try #when(condition)` | An `@Action`, a `@Step`, or a helper func they call | PlusCal's `when`: a false condition refuses the step, and none of its writes lands |
| `let x = try #oneOf(values)` | Where `#when` may stand | Any member of a finite collection; the check tries each one |
| `#anyOf(values)` | The value of a stored state `var`, or in the model's `init` | The values the property starts from; the check starts from each one |
| `#choose(from: members) { test }` | Any model code | One fixed member that passes the test, TLA+ `CHOOSE`, the same in every run |

`try` stays at the call: `#when` and `#oneOf` expand to throwing calls. Each
word refuses a place where it has no meaning, at compile time: `#when` or
`#oneOf` in a claim, a computed property, an `init`, the `@Process` function or
an async procedure, or outside a model struct; `#anyOf` anywhere but a stored
state property's value or the model's `init`. Write the test of `#choose` as a
trailing closure. A collection must be finite: Swift itself refuses an open
range such as `0...`, which is not a `Collection`. The one unbounded domain,
`#anyOf(Array.all(of: alphabet))`, starts only from a supplied initial state.

An `@Action` cannot call another `@Action` of the same model, directly or
through helper funcs: one step of the shipped machine would be two steps of the
checked one. An action of a member model, `member.act()`, may be called.

### PlusCal mapping

| Swift authoring | Formal role |
| --- | --- |
| `@Process` method | Sequential algorithm body, or a process family when its parameter has a domain |
| `@Fair @Process(...)` or `@Fair(.strong) @Process(...)` on a family | `fair process` or `fair+ process`; each step marked `@Unfair @Step` gets a `:-` label |
| Await of a `@Step` method | One labeled atomic step |
| `try #when(predicate)` | An enabling guard at the point where it appears |
| Assignment | Sequential write in the reached turn |
| `let value = try #oneOf(domain)` | Choice of a member for the rest of the block |
| `let value = #choose(from: domain) { test }` | One fixed member that passes the test, the same in every run: TLA+ `CHOOSE` |
| Swift conditionals | A predicate selects one continuation |
| An `async` method that awaits steps, and its steps | A formal procedure; awaiting it is a call and return with the procedure frame |
| `Progress.pending` and `.completed` | Stay at the current turn or advance along the authored continuation |
| `effects.name(...)` in a turn | Each request is bound where it is made; the turn assigns its whole list of requests once, on each path, before its control transfer |

`#choose(from:) { }` is the one way to pick a fixed member. Two equal Swift
sets can list their members in different orders, so `.first`,
`.first(where:)` and `.first { … }` on a `Set` or `Dictionary` field (or its
`keys` or `values`) is an error in a model body. An `Array` or a range has a
defined order, so this error does not apply to it.

Comma-separated conditions run from left to right. In
`if ready, try #oneOf(choices) { … } else { … }`, a false `ready` takes the
`else` branch once, even when `choices` is empty. If `ready` is true and
the choice is empty, the action has no successor. This distinction also
applies to a choice in an `else if` arm that an earlier arm skipped.

The compiler owns the program counter, terminal action and procedure frames.
The formal export includes the control relevant to the model. Independent
actions need no process control state. Call `plusCalBundle()` on a rendered
program when the authored algorithm route supports a PlusCal export. The
canonical formal bundle includes TLA+, configuration and linked imports.

### Getting stuck and finishing

A process that reaches completion may expose the generated `.Terminating`
action. That action stutters at completion. Swift switches over the action
type must account for the case when it exists. An unfinished state with no
enabled transition is a deadlock. A loop with enabled transitions can still
fail a temporal progress property.

A scenario can select or disable deadlock checking, or expect a detected
deadlock as a negative control. An expected failure changes only whether the
run meets its expectation. The deadlock still appears in the outcome.

### Integer arithmetic

The `/` and `%` operators have their Swift meaning. Division rounds toward
zero. The remainder keeps the sign of the dividend. An action runs ordinary
Swift arithmetic. A turn that evaluates `count += 1` at `Int.max - 1` can
commit `Int.max`. At `Int.max` the addition overflows and Swift stops the
program. Division by zero stops the program in the same way. A false earlier
guard suppresses that evaluation. A short-circuited right operand of `&&` or
`||` is also skipped. The TLA+ export writes the form of `/` and `%` that
gives the same result as Swift.

Ordinary TLC uses signed 32-bit integers. Values and evaluated intermediates
must fit that representation. Eligible modules can export a configured
signed 64-bit representation for checked addition, subtraction,
multiplication, equality and order. Sets and arrays of integers or Booleans
can carry those values through literals, set union, intersection, difference
and array append. The representation does not cover division, remainder,
negation, indexing, procedures, temporal properties or fairness.
An arithmetic limit or interrupted TLC run cannot supply complete agreement
evidence.

## 4. Claims and checking scope

| Declaration | What it asks |
| --- | --- |
| `@Invariant` | The predicate holds at each reached state. |
| `@Reachable` | Some execution reaches a state satisfying the predicate. |
| `@Temporal` | The selected temporal formula holds on behaviors admitted by the model and fairness. |
| `@Assumption` | The configuration and constants satisfy a precondition. |
| `@Constraint` | Only matching states are admitted to exploration. |
| `@ActionConstraint` | The checker follows only steps the method allows, from `self` to `next`. |
| `@StateView` | A check can use the computed projection for state identity. |

State and action constraints limit exploration (see [Constraints](#constraints)).
A reachability witness establishes existence.
Reporting an absent target requires completion within the claimed scope.

A selected VIEW can merge complete snapshots. Exhausting the representative
graph establishes its traversal result within that scope. A projected cycle
requires concrete replay evidence before it can be presented as a repeatable
execution. Where omissions prevent a temporal or refinement conclusion,
report the unavailable verdict.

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
and the TLC configuration line `ACTION_CONSTRAINT ActionConstraint`. Every
check report names the constraints that limited it.

When an action constraint returns false, the step is not followed: the
checker adds no edge and does not explore the state after it through that
step, as TLC does. The state still counts as having a successor, so it is not
a deadlock, and the checker still evaluates invariants and reachability goals
at that excluded boundary state, so it can report an invariant failure
there.

### Fairness and symmetry

Fairness is explicit, and it is written on the thing that is fair. With no
fairness mark, nothing is fair. Weak fairness concerns continuously enabled
actions. Strong fairness concerns actions enabled infinitely often.

- The whole model: `@Fair` on the model struct, above `@TLAModel`, makes the
  whole next step weakly fair, like TLA+ `WF_vars(Next)`. `@Fair(.strong)`
  makes it strongly fair.
- One action: `@Fair @Action` or `@Fair(.strong) @Action` on its method.
  Add `on: \Self.value`, as in `@Fair(on: \Self.value)`, to count only steps
  that change that property. `@Fair(.each)` and `@Fair(.strong, .each)` make
  the action fair for each choice of its arguments. Use `.each` only on an
  action with parameters.
- One process family: `@Fair @Process("Bakery")` or `@Fair(.strong) @Process("Bakery")`
  gives each member one obligation over its turns, like a PlusCal
  `fair process`. `@Unfair @Step` on a step leaves out a step where a member
  may stop forever, like PlusCal's `ncs:-` label. A single process that is not
  a family cannot be fair by itself. Put `@Fair` on the model struct instead.
- Anything else is a typed `@Fairness` property: a group of actions taken
  together (`.weak(anyOf: [...])`), the whole next step with `on:` or
  `preserving:`, a rule quantified over a method parameter, a projection
  that is not one model property, or a selectable profile
  (`.excluding([...])`).

The compiler rejects a `fairness:` argument on `@Action` or `@Process`. It
also rejects a `@Fairness` property that only restates the fairness of the
whole model, one action or one process. Each message names the mark to write
instead. In
[Dijkstra's mutex](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift),
`@Fair @Process("DijkstraMutex")` supplies per-process progress and
`.excluding([.nonCritical])` declares a selectable profile. A profile changes
temporal assumptions without removing executable transitions.

Declare interchangeable values with `@Symmetry` where the model admits the
permutation. A generic model constrained to equality-only `TLAKey` can derive
symmetry among model-value keys that the configuration does not distinguish.
The exporter retains the applicable checking-mode restrictions, including
the incompatibility between TLC symmetry reduction and selected liveness
checking. Compare unreduced graphs when the claim concerns complete snapshots.

## 5. Configuration and validation beside the model

Stored `let` properties without defaults are configuration inputs. A model's
initializer can set state from those inputs. Stored defaults supply one start.
`#anyOf` in a field initializer supplies a domain of legal starts, and an
invariant marked `@Initial` can constrain those starts. A preferred start
selects a default for execution while the checker can still explore every legal
start. The complete snapshot includes `@Control` fields and generated control.

The generated `Configuration` keeps the input types. A plain input, such as
`let capacities: [Jug: Int]`, has no domain: its value is given when the run is
made. The initializer takes any value, and the export declares a `CONSTANT`
and binds it in the `.cfg` with no `ASSUME`. State a rule about a plain input
as an `@Assumption`. Write `@In(values)` on an input to give it a finite
domain, as on a parameter: `@In(0...3) let limit: Int`, or an earlier input by
key path, `@In(\Self.nodes) let leader: Int`. Then the initializer refuses a
value outside the domain and the export writes `ASSUME limit \in 0..3`. A
model without configuration has one empty configuration. An assumption-only model can validate its inputs without a
generated state machine.

Choose the inputs, properties, deadlock expectation and optional view in a
peer Swift declaration. Pass that same typed run to native checking and
`CompiledModel.render(validation:)`. The export binds the inputs to the
compilation and supplies the selected TLA+ configuration. See
[CameraChecks](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraChecks.swift)
for a configured run with a typed public-action expectation. That expectation
exercises public dispatch and is reported separately from formal properties.

A finite simulation can find a counterexample without exhausting the graph.
Use the report's stopping reason, scope, observed verdict and expectation to
describe the result. A state or sequence domain can support checking an
explicit supplied value even when it cannot be enumerated in bulk.


## 6. Results and independent validation

Keep three facts separate:

1. **Checking outcome:** the established claim verdict and its supporting result,
   or an explicit incomplete/failed outcome. The result shape depends on the
   claim; a violated reachability claim does not have a counterexample trace.
2. **Scenario expectation:** whether the established outcome was intended.
3. **Backend agreement:** whether Swift and TLC agree under the same configuration,
   checking mode, and stopping behavior, with complete supporting results.

For a failed reachability claim, exhaustive absence of a target is the result;
there need not be a single counterexample trace. For a failed invariant there is
a finite violating trace. Temporal violations may require a finite prefix plus
a repeating cycle. Do not force all failures into one trace shape.

Application-facing traces must carry generated states, actions, and complete
execution snapshots where control state matters. Canonical formal conversion
belongs at the validation boundary and must validate every key and value.

A decisive violation or reachability witness can complete its check before graph exhaustion.
This result does not establish whole-graph equivalence.
An upstream comparison must retain the full verdict and witness, including all states, actions, and cycle information that the witness requires.
Each witness must satisfy the corresponding model semantics.
Checks that did not run must remain unevaluated, not satisfied.
When upstream requires shortest counterexamples, the comparison must also establish the required shortest-path result.

When exhaustive exploration completes, whole-graph comparison requires:

- Equal initial-state sets and complete labeled transition graphs.
- Corresponding invariant violations, deadlocks, and temporal outcomes.
- Preserved fairness, stuttering, and termination semantics.
- Automatically produced mismatch traces or a precise explanation of missing
  states, edges, outcomes, or undecodable data.

Different valid counterexamples need not be byte-for-byte identical.
Compare their established outcomes and required witness properties.
Compare complete graphs when exhaustive exploration completes.

For topology differences, `graph-mismatch-traces.json` retains up to one rooted,
labeled witness per side. Each witness reaches a differing initial state,
transition, or reachable state and is valid in its own complete graph.
The full graphs and difference reports remain available. Metadata-only
differences remain in the structured difference report.

Complete graph capture must not become an extra prerequisite for an upstream check that stops on a decisive violation.
The pinned `MCDieHardest` configuration uses single-worker breadth-first search to find a shortest `NotSolved` counterexample.
Its counters permit infinitely many reachable states, but its selected invariant check can finish with a finite counterexample.
Matching that check requires neither an invented counter bound nor a separate equivalence proof.
Symmetry reduction must preserve the selected checks and the result that the comparison establishes.

Timeouts, resource cutoffs, unsupported constructs, crashes, and decoding failures are incomplete or failed results.
They cannot substitute for a decisive verdict or a complete counterexample.
Stopping at a decisive violation under upstream semantics is not resource truncation.
Configuration comparisons do not establish a universal proof of compiler correctness.

## 7. Types and compiler boundaries

Lowering must preserve declaration identity, resolved types, parameter
references, bindings, and source locations until the backend boundary. It must
not replace scenario parameters with literals or replace typed references with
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

The generated machine accepts and returns the authored `State`, including
collection fields written through type aliases. Computation can use a
different representation where formal identity requires it.

The compiler diagnoses violations of these two rules at compile time.

**One spelling of each collection type** (`mixedCollectionSpelling`). A model
writes each collection type the same way everywhere in its `State`,
`Configuration` and records. Models write Swift's `Set`, `Dictionary` and
`String`; SwiftTLA's formal collection types are internal to the package. Use
`ZeroBasedSequence` for contiguous offsets starting at zero and `Dictionary`
for sparse keys.

**No hand-written equality in model state** (`customEqualityInModelState`).
Model state compares every value by its formal identity: two values are equal
exactly when TLA+ says they are. A struct or enum that writes its own `==` or
`hash(into:)` says something else, so it cannot be stored in `State`,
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

Declare a computed `@Refinement` property returning the target model's
`State`. For a configured target, return a tuple with the target's
`Configuration` and `State`. The Swift type checker validates every supplied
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

Write a typed `static func` inside the model. A helper uses local immutable
bindings and a returned expression, including supported `switch`, conditional
expressions and collection operations. It computes a value and cannot mutate
a model or introduce an atomic turn. A helper called by the model is compiled
from its source along with the model's calls to it.

Direct recursion and mutually recursive value helpers require declared
result types. The generated evaluator bounds recursion depth and reports
exhaustion separately from a model evaluation failure. Recursion through a
closure or operator-valued callback parameters are unsupported. For a sequence
of atomic turns, use a process or a procedure instead. See
[compiler entry points](CompilerEntryPoints.md) for callback specialization.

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
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, names: named(init))
macro PolicyModel() = #externalMacro(module: "PolicyModelPlugin", type: "PolicyModelPlugin.ModelMacro")
```

Attach `@PolicyModel` to the model. Call the helper from an action or predicate using its Swift name, for example
`admitted = AdmissionPolicy.permits(ready, locked)`.
The same function is callable with ordinary Swift `Bool` arguments outside the
model. During compilation, the linked declaration supplies the signature and
body. The generated machine evaluates the reached helper, and a compatible
TLA+ call such as this one uses the library operator through a named `INSTANCE`.
The library target must build before the plugin. A missing link or two linked
libraries with the same short name at the call produce a source diagnostic.

When exporting from source with `CompiledModel`, pass the same linked metatypes
to its `linked:` argument alongside `TLAStandardLibrary.linked`. Importing
`SwiftTLACompiler` makes this registry available. Tools that qualify the
registry can depend on and import `SwiftTLAStandardLibraries`, then use
`SwiftTLAStandardLibraries.TLAStandardLibrary.linked`. Update any old
`SwiftTLA.TLAStandardLibrary` qualification to that module. The built-in
plugin and plugins declared with `@TLAModelPlugin` already use this registry.

The
[SharedLibraryClient fixture](../Tests/Fixtures/SharedLibraryClient/README.md)
runs a public action against this policy and checks the exported operator and call.

## 8. Acceptance criteria

Every accepted surface example must have a compiling fixture. Every rejection
rule must have a focused diagnostic test. The implementation must satisfy these
observable contracts:

| ID | Required check |
| --- | --- |
| AC-01 | A false leading `#when` produces no successor, assignment, control transfer, or body-evaluation failure; a true guard preserves every enabled branch |
| AC-02 | Nested `#when` reads values at its position, including earlier assignments, and filters only its candidate branch; blocked candidates commit no partial updates |
| AC-03 | With x initially 1, incrementing x then assigning y from x produces x = 2 and y = 2; repeated writes execute in order; explicit saved values support swaps; intermediate states are not observable |
| AC-04 | Generated application dispatch and Swift exploration produce the same successors, disabled outcomes, ambiguity outcomes, and evaluation failures |
| AC-05 | A reachability witness establishes existence; absence is reported only after complete exploration; neither result is confused with universal eventual progress |
| AC-06 | Scenario bindings are typed and model-owned; missing, duplicate, foreign, or incompatible bindings fail explicitly; node counts and settings vary without changing generated State or Action types |
| AC-07 | Changing an expected outcome changes only validation success, not initialization, transitions, fairness, or the property's meaning |
| AC-08 | Complete graph comparison checks initial states and labeled edges, not just counts; property checks do not truncate graph capture |
| AC-09 | Invariant, deadlock, termination, stuttering, and temporal-cycle cases agree with separately executed TLC validation; an unfinished stuck state fails by default, normal completion does not, and an explicit expected-deadlock scenario changes only the validation verdict |
| AC-10 | Timeouts, resource limits, unsupported constructs, and malformed data cannot satisfy an expected failure or equivalence check |
| AC-11 | Generated state/action APIs are typed and compiler-checked `Sendable`; malformed formal data fails at the projection boundary |
| AC-12 | No migrated application or Swift checking path invokes an expression interpreter or TLC |
| AC-13 | Replaced spellings, duplicate configuration, and obsolete callers are removed; no compatibility aliases remain |
| AC-14 | Reduction requires an explicit symmetry or an eligible equality-only key domain; checking-mode restrictions still apply |
| AC-15 | No fairness is assumed by default; explicit fairness changes only the permitted behaviors for temporal analysis and is preserved in TLA+ export |
| AC-16 | The scenario retains its selected properties and expected outcomes; an expectation does not disable another selected check |
| AC-17 | Supported Swift structs, enums, arrays, and sets serve directly as model value types; unsupported uses receive source-located compiler errors instead of requiring duplicate schemas |
| AC-18 | Swift declaration names supply default report names without duplicate strings; optional labels do not affect references or semantics, and equal labels do not merge declarations |
| AC-19 | Unambiguous inference succeeds; unresolved or ambiguous types fail at compile time with an actionable diagnostic; no guessed type, untyped widening, or runtime inference fallback is emitted |

### Required end-to-end models

| Model | Required demonstration |
| --- | --- |
| Counter | Typed parameters, initialization, guarded updates, explicit termination/deadlock behavior |
| Mutual exclusion | Processes, local state, atomicity, successful and deliberately failing scenarios |
| Puzzle | Choices, positive reachability, generated solution witness |
| Distributed protocol | Typed messages, fairness, progress properties, repeating counterexamples |

For each model, acceptance requires generated application execution, Swift
exploration of those same transitions, separately run TLC validation, and removal
of its superseded caller path. Ordinary tests must not launch TLC.

These models are the first acceptance set, not the expressiveness ceiling or
completion of the project. The full pinned corpus remains required. Track missing
implementations, incomplete variants/configurations, and missing native/TLC
agreement separately. Do not redefine membership from the implementation registry.
