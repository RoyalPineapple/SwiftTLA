# SwiftTLA DSL implementation specification

**Author new models as Swift structs.** Use [the language design rules](#language-design-rules)
and [processes](#processes) below. Examples using `#spec`, `Do`, or explicit
`Algorithm` declarations document the legacy frontend for callers still being
migrated. Keep their behavioral requirements when replacing their syntax.

This document defines the target authoring API, semantic contracts, compiler
boundaries, and acceptance criteria. It is not a description of what happens to
exist today. Implementation must follow the completed specification rather than
preserve incidental behavior or introduce alternative APIs.

**Must** states a requirement; **must not** states a prohibition. Section 11
records the approved bounded syntax and semantics. Additional forms needed by
later upstream configurations require their own named contract and acceptance
cases; they are not implied by these decisions.

[Compiler design](Design.md) supplies the architecture and pinned corpus target.
[Generated machines](GeneratedMachines.md) describes the existing API and must be
updated as callers migrate. Code examples here must become compile-tested
fixtures once their API is settled.

## 1. Purpose

SwiftTLA is a Swift-native DSL for describing state machines, generating native
Swift implementations, and model checking those same implementations. Equivalent
TLA+ output lets TLC validate the implementation independently.

We are not building a Swift spelling of arbitrary raw TLA+. We do require enough
expressiveness for the full pinned, TLC-marked Validated Examples corpus described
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

Apply these rules when designing a feature, authoring a port, or reviewing a generated API.

1. **Declare the machine once.** Write a `@TLAModel` struct. Stored variables hold state and uninitialized stored constants take configuration inputs. Declare independent transitions with `@Action`. When the order of steps matters, write a [process](#processes). SwiftTLA derives the `State`, `Action` and `Machine` types. The complete snapshot includes hidden control.
2. **Carry Swift types through.** The state read from a machine and the actions sent to it have the author's types. Generic APIs should obtain `State`, `Action`, `Configuration`, and `Effects` from the model. Resolve the meaning of an operation once in typed IR. Use a distinct formal collection type where Swift equality would merge values that the model distinguishes.
3. **Choose defaults by the values they admit.** With no parameters there is exactly one configuration, `EmptyModelConfiguration()`. With no effects there are zero request values, represented by `Never`. Both declarations can be omitted. An assumption-only module needs no invented state or action.
4. **Show the control flow that changes the graph.** One synchronous step body is atomic. Later statements see earlier writes. A false `require` disables the current path. Each enabled choice contributes a possible successor. Preserve action arguments, fairness scope and trace labels.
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

SwiftTLA exists to use Swift's type system to make TLA+ better. Every feature
answers one question: what can a Swift type prove, so that TLC has less to check
or checks more soundly? Types already replace TLA+'s `TypeOK`, prove that a
`switch` over an enum covers every case, give actions and properties typed
handles, and, through a generic model's equality-only `Key: TLAKey`, prove that
the model cannot tell one key from another. The line is the one aphyr's
[Typing the technical interview](https://aphyr.com/posts/342-typing-the-technical-interview)
draws by crossing it: types carry structure and proofs about structure; the
search stays in the generated machine and in TLC. The type checker does no
arithmetic, no search and nothing undecidable, and a broken rule is reported as
a readable model diagnostic, not as a page of unsolved constraints. A fact
proved by a type is used once, by the compiler, for both the generated machine
and the TLA+ export.

## 2. Architecture

```mermaid
flowchart TD
    A[Typed DSL and selected peer validation] --> B[Resolve bindings, types and semantics once]
    B --> C[Typed model]
    C --> D[Generated Swift transitions and predicates]
    D --> E[Application execution]
    D --> F[Swift exploration and property checking]
    C --> G[TLA+ and scenario configuration]
    G --> H[Separate TLC validation]
    F --> I[Compare graphs and property outcomes]
    H --> I
```

Prefer Swift spellings that lower to existing typed operations. For example,
`marked.insert(node)` lowers to one assignment of the union of `marked` and
the singleton set containing `node`. The statement reads the current value
of `marked` at that point in the step. To reuse a preservation proof, establish
that the builder and parser produce that assignment with the same target and
operand bindings.

Applications select transitions. Model checking explores transitions. Both use
the same generated Swift implementations. Do not add an expression interpreter
to provide a second execution path for Swift model checking.

TLC runs separately. Application execution, Swift exploration, and ordinary
Swift tests do not invoke it.

### Processes

A process describes which atomic operation can run next. Write the loop once
and let the compiler track its position. [HourClock](../Ports/Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift)
has one possible position, so it needs no extra stored control.

```swift
@Process("Clock")
mutating func clock() async {
    while true {
        await tick()
    }
}

@TLAName("HCnxt") mutating func tick() {
    hr = hr == 12 ? 1 : hr + 1
}
```

An awaited method has a synchronous body. A successful turn publishes its
writes and next position together. Other processes can run between turns.
The generated machine runs these operations. The async method supplies
control flow to the compiler and never starts a Swift task.

* A Boolean predicate is itself a step. Both results commit and select a
  continuation. A false guard inside the step instead discards the candidate.
* Return `Progress<Void>` to repeat a turn. A `.pending` result commits the
  current writes and leaves the process at this step. A `.completed()` result
  commits and advances. Use `Progress<Bool>` when completion chooses
  between two continuations, as in Boulanger's wait for a peer.
* [Bakery](../Ports/Sources/UpstreamPorts/Bakery/Bakery.swift) runs a process
  for each member of a finite population. Declare the domain on the process
  parameter, for example `mutating func baker(@In(\Self.processes) id: Int) async`.
  Pass that ID as the first argument of each turn. The next step can consume a result
  saved in the process's own `@Control` slot. The saved maximum and peer are
  part of the snapshot, including when a check starts midway through a scan.
  Read live ticket numbers in the comparison step.
* [Simple](../Ports/Sources/UpstreamPorts/TeachingConcurrency/TeachingConcurrency_Simple.swift)
  checks that `positionDomain == Set(processes)`. The domain includes finished
  members. Use `position(of: process) == .raiseFlag` to test a specific turn
  and `isFinished(of: process)` to test completion. The generated machine owns
  this map, so a model cannot advance another process by assigning its position.
* A reached failure publishes no successor for that branch. Application
  execution and native checking consume the same generated transitions.
  The formal renderer consumes the same resolved program.

Keep a protocol's externally meaningful states explicit. Remove a manual
program counter when it only identifies the next instruction. Check the
complete set of starts, labeled edges, failure behavior and fairness scope
against the existing model before accepting a migration.

The remaining builder examples in this specification describe behavior that
existing callers still require during migration. Use the struct surface for
new models and record a missing operation when a port cannot express it.

## 3. Required authoring contract

| Concern | Requirement |
| --- | --- |
| Authoring style | Use a `@TLAModel` struct with independent `@Action` methods or an ordered `@Process` |
| Whole-step guard | Place `require(condition)` first in the method |
| Nested guard | Use `require(condition)` where its inputs are in scope |
| Removed spelling | `Await` must not exist as an API or compatibility alias |
| Properties | Express safety, positive reachability, and temporal claims without changing transition behavior |
| Validation | Associate named finite scenarios and expected outcomes with the DSL model |
| References | Use typed, model-owned handles between declarations |
| Names | Use Swift declaration names by default; allow an optional display-label override |
| Collections | Make typed collections primary; treat members as interchangeable only after an explicit author declaration |
| Step execution | Later statements see earlier assignments; the entire turn remains atomic |
| Scenario scope | Vary settings and collection members without changing generated state/action types |
| Stuck states | Report getting stuck before completion as a failure by default; scenarios may explicitly expect it |
| Types | Use familiar Swift value types; infer only an unambiguous type, otherwise require an explicit annotation; never guess or recover types at runtime |
| Integer overflow | Keep Swift `Int`; if an evaluated arithmetic operation exceeds the target `Int` range, both generated paths report the same operation and operands as an explicit evaluation failure, with no successor or partial state update. Do not reject the model merely because overflow is reachable |
| Expression selection | `Select(from:matching:)` over a finite set evaluates members in the generated value order and returns the first satisfying member; no match is an evaluation failure, not a nondeterministic step. This differs from an algorithm-level `Choose` statement |
| Fairness | Assume no promise that a ready process gets a turn unless the author explicitly declares it |
| Default checks | Check every declared property in each scenario; require explicit expected-failure overrides |
| Results | Represent counterexamples and reachability witnesses as checking results |

### Integer arithmetic

Swift `Int` operators use Swift semantics in constants, typed expressions,
helpers and state updates. Division `/` truncates toward zero. Remainder
`%` has the dividend's sign and accepts either sign of nonzero divisor.
For example, `5 / -2 == -2`, `-7 % 3 == -1`, and `7 % -2 == 1`.
Arithmetic evaluates the left operand, then the right operand, then the
operation. Division and remainder by zero and the `Int.min` / `-1` overflow
pair report a model evaluation failure; the step commits no state.

Use `value.integerDivided(by: divisor)` when porting TLA+ `\div` and
`value.modulo(divisor)` when porting TLA+ `%`. Formal division rounds
toward negative infinity. Formal modulo requires a positive divisor and
returns a nonnegative remainder. The explicit formal operations retain
their right-before-left evaluation order and existing failure identities.

The formal export uses mathematical integer expressions and guards. TLC's
ordinary integer representation is signed 32-bit. Both values and the
intermediate arithmetic evaluated by TLC must fit that representation.

| Operation | Ordinary TLC integers | Configured Int64 |
| --- | --- | --- |
| Addition, subtraction, multiplication | Within executable intermediate bounds | Full signed scalar word with a guarded overflow outcome |
| Equality and integer order | Within executable bounds | Across signed scalar words |
| Swift division and remainder, formal division and modulo | Within executable intermediate bounds | Unsupported |
| Negation | Within executable intermediate bounds | Unsupported |
| Integer expressions inside collections, procedures or external operators | Within executable intermediate bounds | Unsupported |

The compiler selects the word representation only for eligible scalar
modules. It supports literal initial values and eligible action bodies,
using existing scalar binding conversions. It does not extend eligibility
to collection-shaped values, formal imports, temporal properties or fairness.
An arithmetic limit or interrupted TLC run is incomplete comparison
evidence. The generated Swift machine retains Swift `Int` behavior.

The expression-selection row records the generated Swift behavior. Exact-output
fixtures cover integer, Boolean, finite-enum, closed String and sequence, and
state-held integer-sequence choices; selected no-match cases have matching TLA+
failure checks. A general output proof, dynamic String ordering, other
compound values, and nested fallible choices remain open.

“SwiftUI-like” means readable composition, scoped builders, and focused modifiers.
It does not require an environment system, property-wrapper storage, or a generic
modifier type for every piece of metadata. Prefer storing metadata on the existing
declaration when that is sufficient.

## 4. Behavior: declarations and guarded steps

Retain typed, scoped variable handles. References between declarations must use
handles rather than another string lookup.

### Collections of modeled enum cases

Write model collections with Swift's own types: `Set<Choice>` for a set of enum cases and `[Manager: Phase]` for a finite mapping. The compiler gives each element type its formal identity, so a finite enum needs no extra conformance. The generated machine exposes the same field types. In Transaction Commit the spec updates `state.resourceManagerStates[manager]`, and the running machine exposes that same typed dictionary.

### Names and display labels

Use a declaration's Swift name as its default name in reports and diagnostics.
Authors must not repeat that name as a required string. For example, a property
bound as `mutualExclusion` must not also require `"MutualExclusion"`.

An unnamed `#spec` uses its enclosing model’s Swift name for the TLA+ module. Use
`named: "TCommit"` when an upstream module has its own published name. Give a
field or action case an `@TLAName` only when its published name differs.

```swift
struct Configuration {
    @TLAName("RM") let resourceManagers: Set<Manager>
}

struct State {
    @TLAName("rmState") var resourceManagerStates: [Manager: Phase]
}

enum Action: Hashable, Sendable {
    @TLAName("Prepare") case prepare(manager: Manager)
    @TLAName("Decide") case commitOrAbort(manager: Manager)
}
```

In Transaction Commit, Swift reads `state.resourceManagerStates[manager]` and
the application sends `.prepare(manager: .r1)`. The CFG binds `RM`, the trace
shows `Prepare(r1)`, and the snapshot has the field `rmState`.
[Transaction Commit source](../Ports/Sources/UpstreamPorts/transaction_commit/TransactionCommit.swift)

Keep concrete inputs and check selections together on a peer of the model.
Both backends can take the same run.

```swift
enum TransactionCommitChecks {
    typealias Run = TransactionCommitModel.Machine.ValidationScenario

    static let oneManager = Run.run("OneManager",
        configuration: .init(resourceManagers: [.r1]),
        checking: [.TCTypeOK, .TCConsistent], deadlock: nil)
}
```

A run’s name identifies it. Its optional display label changes how the report
presents it. Multiple runs may share a display label. Bind a declaration to
`let` when another declaration needs to reference it. Inline `Each`, `Do`,
`If` and `With` at their place in the algorithm. Use `Loop` for unconditional
repetition and `While` when a false condition advances to the following step.

A per-process local belongs inside `Each`. Each process gets its own value,
including when several processes are at the same control location.

```swift
let visited = process.localVar(initial: false)
let publicCount = process.localVar(initial: 0, exposed: true)
```

Use `exposed: true` when a client or refinement needs the local’s typed value.
Exposure changes its Swift visibility. Each transition still reads and writes
the same process-local storage. Local display labels may repeat and must be
nonempty string literals.

Swift backticks escape keywords but are not part of declaration identity.
For example, a state binding spelled `` `repeat` `` has the formal name `repeat`.
References, parameter bindings, and property selections use the same unescaped identity.

The whole-step guard syntax is:

```swift
Do(Step.increment, when: count < limit) {
    count += 1
    Goto(Step.increment)
}
```

The guard controls the entire transition. When false, the step has no successor;
none of its assignments or control transfers takes effect. It neither suspends a
Swift task nor starts polling. An omitted guard imposes no additional entry
condition, although conditions inside the body may still disable a branch.

Keep a nested guard where it needs a value bound inside the body:

```swift
Do(Step.select) {
    Choose(1...3) { candidate in
        Guard(candidate != selected)
        selected.set(candidate)
    }
}
```

Each accepted candidate contributes a possible successor. A choice must not
silently select the first member. Application dispatch must report ambiguity
unless the caller has supplied enough information to select a transition.
An evaluation path that fails contributes no successor. Checking retains
successors from other successful paths, including other `Choose` candidates
and `Either` branches, and reports the failure. A failed path never commits a
partial state update.

### Independent atomic steps

Direct-TLA models can declare `Do` directly inside scoped `#spec`.
`Do` returns an `AtomicStep`, which both specification and algorithm builders accept.
At specification scope, each step declares an independent action over the fields of the model’s state.
No program counter, source-order scheduling, or termination action is added.

```swift
struct State { var count: Int = 0 }
enum Action: String, CaseIterable, Sendable { case increment, reset }

static var spec: TLASpec {
    #spec(State.self, actions: Action.self, named: "IndependentCounter") { state in
        Do(Action.increment, when: state.count < 2) {
            state.count += 1
        }
        Do(Action.reset, when: state.count == 2) {
            state.count.set(0)
        }
    }
}
```

Independent steps retain the same ordered assignments, guards, choices, saved values, assertions, and rollback behavior as algorithm steps.
An unchanged state variable retains its value.
No enabled step means deadlock, not implicit completion.
`Goto`, `Call`, `Return`, and `Stop` require an enclosing `Algorithm`, including inside nested branches.
Duplicate step labels and non-Boolean guards fail compilation.
Independent steps may coexist with one `Algorithm` declaration. They interleave
over shared state; an independent step leaves the algorithm's control location
and process-local state unchanged. Algorithm steps retain their own scheduling
and control-transfer semantics. Other composition forms require a named upstream
case and an explicit typed contract.

Acceptance requires generated execution, complete native graphs, TLA+ export without synthetic control state, and independent hosted TLC evidence.
The direct model must not acquire an authored PlusCal algorithm.

An immutable binding can retain an independent `Do` step for later references.
The declaration registers the step once. Later expressions can refer to the same step by name.

```swift
let finish = Do(Step.finish, when: count == 0) { Skip() }
Eventually("Finished", finish.enabled)
WeakFairness(finish)
```

`step.enabled` tests whether the step has a successor, including its guards and local choices.
On a parameterized step, `step.enabled` tests whether any configured argument enables it. For a step with one parameter, `enterElevator.isEnabled(for: car)` checks just that car. A value outside the configured domain returns `false`.
`WeakFairness(step)` and `StrongFairness(step)` refer to that same registered action.
For a parameterized independent step, these forms apply to the action as a whole.
`WeakFairness(each: step)` and `StrongFairness(each: step)` instead apply separately
to every tuple in the step's immutable argument domains. The exported meaning is
`\A member \in domain: WF_vars(step(member))` or the corresponding `SF_vars`.
An empty domain makes the per-instance obligation vacuous. The declaration does
not change the generated scheduler or transitions. A mutable domain is rejected.

```swift
let visit = Do(Step.visit, over: members) { member in
    seen[member].set(true)
}
WeakFairness(each: visit)
```

`WeakFairness(each: missing)` is invalid because `missing` is not a registered
independent step. `WeakFairness(each: visit, on: value)` is not a supported
form: per-instance fairness currently uses the complete execution state.
Missing registration and duplicate registration fail compilation.

#### Parameterized independent steps

`Do(label, over: domain) { member in ... }` declares one action argument.
`Do(label, over: firstDomain, secondDomain) { first, second in ... }` declares two action arguments.
`Do(label, over: firstDomain, secondDomain, thirdDomain) { first, second, third in ... }` declares three action arguments.
Each domain is a typed finite set of immutable values or model parameters.
The closure must name each argument. These names supply the generated action argument labels.
The compiler retains each argument type and binding identity through native generation and formal export.

```swift
Do(Step.pour, over: jugs, jugs) { source, destination in
    Guard(source != destination)
    let amount = contents[source]
    contents[source].set(0)
    contents[destination] += amount
}
```

The domains define a Cartesian product. Guards select enabled argument combinations.
An empty domain produces no action instances. It does not remove properties or disable the default deadlock check.
Assertions quantify over all argument combinations and preserve the guards and ordered assignment semantics.
These declarations belong directly in `#spec`. They do not create processes or control state.
Inside `Algorithm`, `Each` declares process arguments and `With` declares local choices.

`Do(Step.pick, over: mutableState) { item in ... }` is invalid because its domain depends on mutable state.
Missing, duplicate, or anonymous closure arguments are invalid.
An unresolved element type is a compile-time error, including for empty sets without a declared element type.
Acceptance requires argument-sensitive graph comparison, configured empty domains, and diagnostics for each rejection rule.

#### Shared statement macros

An immutable `Macro` binding at specification scope defines reusable statements for `Do` blocks.
Each call expands inside its enclosing atomic step. It does not add an action, process, or program counter.

```swift
let advance = Macro { count += 1 }
Do(Step.once) { advance() }
Do(Step.twice) { advance(); advance() }
```

Later calls observe assignments from earlier calls in the same step.
Parameterized independent steps and nested algorithms can use these macros.
An algorithm can declare a local macro with the same name.
An `Each` body can also declare a bound macro after its local state and use it
inside its `Do`, `Loop`, or `While` steps. Such a macro can capture that process's typed
state; expansion remains inside the caller's atomic step.
Specification macros require unique immutable bindings.
A macro body contains no control transfer (`Goto`, `Call`, `Return` or `Stop`), as a PlusCal macro contains none.

### Search-wide freeze

The two actions in `DieHardestParallelModel` move both jug pairs in one atomic step.
`NextParallelFreeze` holds a solved pair fixed based on the current state.
The global variant uses the ordinary `NextParallel` action and adds a policy to one check.

```swift
let ordinary = try DieHardestParallelChecks.nextParallel
let search = try DieHardestParallelModel.Machine.ValidationScenario.run(
    "NextParallelGlobalFreeze",
    configuration: ordinary.configuration,
    checking: [],
    expectingViolations: [.NotSolved],
    checkingMode: .decisiveCounterexample,
    freezing: .init([\.c1, \.c2], whenContaining: ordinary.configuration.goal)
)
```

Each field tracks the first breadth-first layer where any branch reaches the goal.
All moves into that layer remain eligible. From that layer onward, the search keeps
only ordinary moves that leave that field unchanged, even on unsolved branches.
In this puzzle every reachable pair has an empty or full jug, so an ordinary move
can always leave it unchanged. The policy never invents such a move.

The generated machine has no search history. Each check starts fresh, and replay
reconstructs discoveries on sibling branches. The selected TLC export uses
`TLCGet` and `TLCSet` for the same single-worker breadth-first search.
This restriction is specific to the selected search. An exhausted restricted
graph cannot establish safety for all unrestricted moves.

### Atomicity and assignment semantics

A `Do` block executes statements in order, like normal Swift. Later statements
see values assigned by earlier statements. The whole block remains one atomic
transition: other processes cannot observe or act on intermediate values.

```swift
// With x initially 1, the resulting state has x == 2 and y == 2.
Do(Step.copy) {
    x += 1
    y.set(x)
}
```

`x += amount` inside a step adds to a writable integer location. It has the
same ordered reads and overflow behavior as `Assign(x, to: x + amount)`.
Use `second.set(0)` to replace a value or `y.set(x)` to copy the current value
of another field. Keep the variable handle declared with `let`.

For a writable sequence, `waiting.append(request)` puts the request at the back of the queue. It lowers to `waiting.set(waiting.appending(request))` at the same point in the step.

For a writable array, `items[index].set(value)` replaces the element at `index`, and `items.swapAt(first, second)` exchanges two elements in one step.
Indices start at one, like every sequence index in the DSL.
An index outside `1...items.count` is an evaluation failure, `indexOutOfBounds`, the same failure a read of that index gives. A write never leaves the array unchanged in silence.
A swap checks its first index before its second. The operands are evaluated first, in source order, so a failing operand is reported before a failing index.
The exported TLA+ is `[items EXCEPT ![index] = value]` and `[items EXCEPT ![first] = items[second], ![second] = items[first]]`.
TLC leaves a function unchanged when an `EXCEPT` index is outside its domain, so the export also carries the same failure condition as an indexed read: `index \in DOMAIN items`.
In a step that has no condition, the generated machine writes the one or two elements in the array's own buffer.

```swift
Do(Action.swap) {
    state.items.swapAt(state.cursor, state.cursor + 1)
    state.cursor += 1
    Goto(Action.compare)
}
Do(Action.copyOne) {
    state.items[state.copied].set(state.output[state.copied - state.low + 1])
    state.copied += 1
    Goto(Action.copyBack)
}
```

For writable sets, use `marked.insert(node)` to add a member,
`frontier.remove(node)` to remove one, and `frontier.formUnion(successors)`
to add a set of members in one assignment.

For a writable dictionary, `seen.updateValue(depth, forKey: node)` maps the key
to the value. It adds the key if it is absent and replaces the value if it is
present. `seen.removeValue(forKey: node)` removes the key; if the key is absent,
the dictionary does not change. `seen[node].set(depth)` is different: it
replaces the value of a key that is present and never adds one. Test presence
with `seen.keys.contains(node)`. The names are those of Swift's `Dictionary`.
A subscript assignment `seen[node] = depth` cannot be a step in the builder.

Each statement assigns an expression that also stands alone:
`seen.updatingValue(depth, forKey: node)` and `seen.removingValue(forKey: node)`.
Both lower to a function literal, so the export needs no extra module:

```tla
[entry \in (DOMAIN seen \cup {node}) |-> IF entry = node THEN depth ELSE seen[entry]]
[entry \in (DOMAIN seen \ {node}) |-> seen[entry]]
```

The exported bound name is longer than `entry`. When a step changes one key of
a state dictionary that uses Swift's `Dictionary`, the generated machine's
`send` changes that dictionary in place.

A `CaseIterable` enum's backing type picks its TLA+ values. An enum with no raw
type exports each case as a TLC model value named by the case; `@TLAName("D1")`
on a case renames that value. A `String` enum exports its raw values as strings,
and an `Int` enum exports its raw values as integers. The model declares no
`tlaValue`; the compiler rejects one on an enum with no raw type. A string-backed
enum expression exposes its Swift `rawValue`. Comparing the enum cases directly
keeps their formal identities. In a validation binding, the parameter type
determines the collection. `Bind(Prisoner, to: ["Alice", "Bob"])` supplies a set
when `Prisoner` has type `Set<String>`.

For an upstream model that encodes an empty slot as the formal string `"none"`,
conform the wrapped string enum to `NoneEncodedOptionalElement`. The elevator
declares `Car.rider: PersonID?`, assigns with `rider.set(person)`, and clears
with `rider.set(nil)`. The generated Swift state exposes the optional. The formal
state retains the upstream strings. The model declaration rejects a wrapped
case that would also encode as `"none"`.

Declare `count` and `previous` on the model’s `State`. A later write in a step
sees earlier writes in the same step.

```swift
Do(Action.reset) {
    state.previous.set(state.count)
    state.count.set(0)
}
```

Starting from `count == 7`, the result is `previous == 7` and `count == 0`.
Reverse the writes and both fields become zero. An addition such as
`state.count += state.batch` also reads the values at its position in the
step. On overflow the machine reports the operands and rolls back the writes.

Repeated assignments are allowed in an independent `Do` step and execute in order.
A step of an `Algorithm` is a PlusCal label, so it assigns each variable at most
once on a control path; see [PlusCal mapping](#pluscal-mapping). Conditions, nested
`Guard` statements, and choice domains read the values available at their position in
the block. The `when:` condition on `Do` reads the entry state.

Write ordered alternatives as `If(a) { … }.ElseIf(b) { … } else: { … }`. Append another
`.ElseIf` for each alternative. Only the first true arm executes. Without a fallback,
execution continues after the chain if every condition is false.

Inside `Either`, write each guarded alternative as a sibling `When` block.
For example, the clock uses `When(second == 59, minute < 59)` for a minute
rollover. The guards run from left to right. A false guard skips the remaining
guards and updates in that alternative. If two alternatives are enabled, both
can produce successors. If they produce different snapshots, `send` reports
an ambiguous action. Use `If` when the rule should choose one branch by priority.

A failed nested guard disables that candidate transition entirely. Earlier
assignments in that candidate must not leak into the machine state. Evaluation
errors must also leave the input state unchanged and be reported explicitly.
Neither a blocked candidate nor an error silently commits a partial update.

The compiler must resolve these ordered reads and writes once, then derive both
native Swift execution and equivalent TLA+ next-state expressions from that
result. Intermediate compiler values are not separately observable model states.

Swift `Int` arithmetic is checked against the target platform's `Int` bounds.
If an intermediate result overflows, evaluation fails explicitly, identifying
the operation and evaluated operands. The step has no successor and commits no
partial state. The generated Swift machine and generated TLA+/PlusCal must
report the same failure after the same operand evaluation order; TLC's own
integer overflow is not a substitute for this model failure. A program remains
accepted when overflow is reachable—it is not rejected for lacking a
range-safety proof. Initialization and selected checking claims follow the
same matched-failure rule.

**Migration requirement:** this changes the existing simultaneous-update
contract. Existing swaps and other pre-state-dependent assignments must capture
the original values explicitly before writing. Audit and migrate every affected
caller in the same implementation; do not retain an alternative legacy `Do` mode.
Inside a `#spec` step, ordinary `let` saves a value at that position. Later
assignments do not change it, and nested scopes may shadow the saved name.
Explicit type annotations are checked by Swift. `Let(value) { saved in ... }`
uses the same saved-value semantics.

```swift
Do(Step.swap) {
    let originalLeft = left
    left.set(right)
    right.set(originalLeft)
}
```

Preserve the distinction between a blocked step, deadlock, normal termination,
and stuttering. An algorithm that loops back to a guarded step can deadlock when
the guard becomes false; reaching a bound does not automatically mean termination.

### PlusCal mapping

Every construct of an `Algorithm` is a PlusCal construct and obeys PlusCal's restrictions.
The exported PlusCal is then valid by construction, and Lamport's translator is an independent witness of what the compiler means.
SwiftTLA may accept less than PlusCal. It never accepts a model whose exported PlusCal the translator rejects.
Section numbers refer to *A PlusCal User's Manual, C-Syntax, Version 1.8*.

| SwiftTLA construct (builder and `#spec` parser) | PlusCal / TLA+ | Rules |
|---|---|---|
| `Algorithm(name) { … }` with processes | `--algorithm name { … }` | one algorithm per model. A name starting with `__pcal_` is reserved. |
| `Algorithm` with `Do` steps and no process | uniprocess algorithm: the body `{ … }` | `fairness: .weak` is `--fair algorithm` and needs steps and no process. |
| State field read or written by the algorithm | `variables` declaration | `.oneOf(set)` is `x \in set`; any other initializer is `x = e`. |
| `Each(domain) { … }` | `process (name \in domain)` | fairness `.weak` is `fair process`, `.strong` is `fair+ process`. |
| `Process(id:) { … }` | `process (name = id)` | `id` is a literal or a model parameter. |
| `FairnessProfile(excluding:)`, exempt label | `label:-` | the label belongs to a fair process. |
| `scope.localVar(initial:)` / `(in:)` in a process | process `variables x = e` / `x \in S` | |
| `scope.localVar(initial:)` in a procedure | procedure `variables x = e` | `=` only; a procedure local cannot be chosen from a set (3.4). |
| `Do(label) { … }` | `label: …` | one label, one atomic step (3.7). |
| `Do(label, when: c) { … }` | `label: await c; …` | |
| `While(label, c) { … }` | `label: while (c) { … };` | the following step is labeled; a false test moves control to it (3.2.4). |
| `Loop(label) { … }` | `label: while (TRUE) { … };` | |
| `Guard(c)`, `require(c)` | `await c` (`when c`) | may appear anywhere in a step (3.2.5). |
| `Assert(c)` | `assert c` | needs `EXTENDS TLC`. |
| `Assign`, `x.set(e)`, `x = e`, `x += e`, `x[i].set(e)`, `x[i] = e`, `x.f = e`, `append`, `insert`, `remove`, `formUnion`, `updateValue`, `removeValue`, `swapAt` | `x := e`, `x[i] := e` | at most one assignment to each variable on a control path in a step (3.7). `swapAt` is one assignment. |
| `If(c) { … }.ElseIf(d) { … } else: { … }`, `if c { … } else if d { … } else { … }` | `if (c) { … } else if (d) { … } else { … }` | |
| `switch v { case .a, .b: … default: … }` in a step | `if (v = a \/ v = b) { … } else { … }` | `break` alone is an empty case. Over an enum whose cases carry payloads, each test and each named payload value is a `CASE` on the tag; a payload value is bound by `with (x \in {payload})`. |
| `Either { When(c) { … } … }` | `either { await c; … } or { … }` | |
| `With(set) { x in … }`, `let x = oneOf(set)` in a step, `Choose` | `with (x \in set) { … }` | the body contains no label (3.2.6). `let x = oneOf(set)` binds the rest of its block. |
| `Let(value) { x in … }`, `let x = e` in a step | `with (x = e) { … }` | |
| `Skip()` | `skip` | |
| `Goto(label)` | `goto label` | last statement of its sequence; the target is a label of the same process, procedure or body (3.2.11). |
| `Stop()` | `goto Done` | last statement of its sequence. |
| `Procedure(name, parameters:) { … }` | `procedure name(p1, …) { … }` | the body starts with a label. Recursion is allowed: every call pushes a frame on `stack`. |
| `Call(name, with: args)` | `call name(args)` | a statement, never an expression; last in its sequence, or followed by `Return` (3.4). The call sets the callee's parameters and locals, so the step does not also assign them (3.7). Unlike PlusCal, a call followed by `goto` is not accepted. |
| `Return()` | `return` | only in a procedure; last in its sequence. It sets the procedure's parameters and locals (3.7). |
| `Macro { … }` | `macro name(…) { … }` | expanded inline before export, as the translator expands it. The body has no label, `while`, `call`, `return`, `goto` or `Stop` (3.5). It may call an earlier macro. |
| `FormalDefinition`, definition before the algorithm | operator before the algorithm comment | reads no algorithm variable (3.6). |
| Definition that reads algorithm variables; helper function (lane `takeover/fold-export`) | operator in the `define` block | pure: no call, no label. It reads global variables at the start of the step, even after an assignment in that step (3.6). |
| `switch` with payload bindings over an enum whose cases carry payloads, in a helper function | `CASE v.tag = "c1" -> e1 [] v.tag = "c2" -> LET x == v.values[1] IN e2` in the operator's body | an expression: each case is one expression, every case is handled (Swift proves it, so the `CASE` needs no `OTHER`), `default` stands for each case not named. No label, no statement, no call inside (3.6). |
| `if case` / `guard case` pattern test over an enum with payloads in a helper's `compactMap`, `contains` or `filter` closure, or the `if case` expression | `v.tag = "c" /\ LET x == v.x IN cond`; a value read from the payload is `CASE v.tag = "c" -> LET x == v.x IN e` under that test, in a set map, `\E` or `IF` | an expression; the one-arm `CASE` is evaluated only where its tag test holds, so it needs no `OTHER`. No label, no statement, no call inside (3.6). |
| `Invariant`, `Reachable`, temporal properties, constraints | definitions after `\* END TRANSLATION` | they may name `pc` and `stack`. |

A compound statement (`If`, `Either`, `With`, `Choose`, `Let`) that contains a `Goto`, `Call`, `Return` or `Stop` is the last statement of its sequence.
PlusCal requires a label after it (3.7), and a step has none.

Each rule is enforced on the authored model, before the compiler reschedules a step's ordered reads and writes.
`Sources/SwiftTLA/DSL/AlgorithmBuilder.swift` (`AlgorithmValidator`) holds the checks; `PlusCalTranslatorRuleTests` has a rejected model for each rule.

### Getting stuck and finishing

An authored `Action` enum can omit the compiler-owned `Terminating` case.
When the compiled algorithm has a terminal step, SwiftTLA adds the case if it
is missing. After control reaches `Done`, that step leaves the entire snapshot
unchanged. An explicit terminal case still works, and an authored step named
`Terminating` keeps its own behavior.

The implicit case is part of the Swift enum. A switch that lists every case
must include it. For a string-backed `CaseIterable` action enum, it appears in
`allCases` and has the raw value `"Terminating"` just as an explicit case does.

Checking must report a reachable stuck state as a failure by default. A state is
stuck when the machine has not finished and no executable transition is enabled.
Authors must not need to add a declaration to enable this check.

Normal completion is not a stuck state. Completion must be determined from the
model's defined control/termination behavior, not inferred from the absence of
successors. A synthetic stuttering edge must not hide an unfinished stuck state.
Having enabled transitions does not prove eventual progress; temporal claims
remain responsible for detecting executions that run forever without progressing.

A validation scenario can explicitly expect getting stuck, for example to test
a deliberately broken protocol. This expectation changes only the scenario's
pass/fail decision. It must not change transitions, hide the deadlock result, or
turn a timeout or incomplete exploration into an expected failure.
The scenario modifier is `.expectDeadlock(.violated)`.

Both Swift checking and separate TLC validation must apply this default while
preserving normal termination semantics. Complete graph capture must still
finish independently of any property run that stops on the first stuck state.

## 5. Claims: safety, reachability, and progress

| Declaration | Meaning | Positive result requires |
| --- | --- | --- |
| `Invariant { … }` | Every reachable state satisfies the predicate | Complete exploration with no violation |
| `Reachable { … }` | Some reachable state satisfies the predicate | A valid execution reaching a matching state |
| `Eventually` | Every allowed execution eventually satisfies the predicate | Complete temporal analysis under the declared semantics |
| `LeadsTo` | Whenever a premise holds, its consequence eventually follows | Complete temporal analysis under the declared semantics |

An invariant checks each reached state. A `Reachable` claim asks for one state
satisfying its predicate. An `Assert` inside a step checks the point at which
that step executes the assertion.

### Name a property in Swift and in the model

Declare a claim where its state, action and process references are in scope.
Its name becomes a typed selection on the generated machine. Put named runs
in a peer checks namespace so callers can pass the same selection to native
checking and formal export.

| Spelling inside `#spec` | Effect |
| --- | --- |
| `Invariant("TypeOK") { count >= 0 }` | Registers the formal name `TypeOK`. |
| `let validTime = Invariant { … }` | Uses the Swift binding as its formal name. |
| `Reachable("Solution") { … }` | Makes `.Solution` available for selection. |
| `LeadsTo("Progress", waiting, served)` | Makes `.Progress` available for temporal checking. |

Inside `#spec`, a declaration registers itself where it appears. Write a `let`
only when Swift reads the handle again, for example in `.usingSymmetry(_:)` or
`.expect(_:_:)`. Write the name as a literal when nothing reads it:
`Algorithm("Bakery") { … }`, `Validation("Small") {}`,
`Symmetry("nodeSymmetry", nodes)`, `FairnessProfile("ISpec", excluding: […])`.
A bare name after a `let` that already registered the declaration fails
compilation.

### Declaring and selecting an invariant

In the [clock](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift),
the predicate reads the three clock fields inside `#spec`. Its peer selects the
property without repeating the predicate:

```swift
public enum ClockChecks {
    public static let clockSafety = ClockModel.Machine.ValidationScenario.run(
        "clockSafety", checking: [.validTime]
    )
}
```

[Dijkstra mutex](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutex.swift)
declares `MutualExclusion` over all processes inside `Algorithm`. It declares
`DeadlockFreedom` inside `Each`, where the predicate can refer to the current
process. Both are available to the [peer checks](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutexChecks.swift).
The four-process safety run selects mutual exclusion and checks for deadlock.
The three-process liveness run also selects the temporal property
`DeadlockFreedom` and applies `NonCriticalMayStutter`. The two runs bind their
own process populations.

The export also writes a `TypeOK` invariant from the resolved type of each state
variable and selects it in every scenario's `.cfg`. The author writes nothing,
and there is no flag. Swift's type checker proves that the generated machine
keeps those types; TLC then checks that the rendered `Init` and `Next` keep them
too, so a translation that writes a sequence as a set, drops a record field or
leaves an enumeration is caught in every TLC run. The invariant is a predicate
(`\A e \in s : ...`), never an enumeration of `SUBSET Int` or `Seq(Int)`. A type
whose rendered form depends on more than the type, such as a union, gives no
conjunct. When the author already names an invariant `TypeOK`, the export's is
`TypeOK_`.

### Property display labels

A property declaration accepts an optional display label.
For example, `let safe = Invariant(label: "Mutual exclusion") { holders.count <= 1 }` keeps `safe` as the declaration name.
This applies to `Invariant`, `Reachable`, `Always`, `Eventually`, `AlwaysEventually`, `EventuallyAlways`, `LeadsTo`, and `Temporal`.
Inside `#spec`, an explicit label must be a nonempty string literal without interpolation.
An omitted label uses the Swift declaration name for display.

Refinements use the same naming and label rules.
For example, `let refines = Refinement(instance: target, mappings: mappings, label: "Abstract behavior")` keeps `refines` as its formal name.
The `refines` declaration registers the refinement.
The macro supplies the internal `_name` argument from the Swift binding.
The former `Refinement(name: ...)` spelling is not supported.

The label is immutable presentation metadata on the existing property reference.
It does not select a property, replace its identity, or enter a formal identifier.
Generated models expose `propertyDisplayNames: [Property: String]` separately from `formalPropertyNames`.
Scenario evidence retains both mappings without using labels as result keys.

Two properties with the label `"Safety / progress"` must retain distinct generated cases, formal names, selections, and outcomes.
A numeric label, an interpolated label, or a duplicate label argument must fail compilation.
Inline control labels remain semantic names rather than property display labels.

### Reachability properties

`Reachable("Solved") { predicate }` declares a positive state claim. A validation can select a bound declaration with `.checking(only: [solved])` or set its expected outcome with `.expect(solved, .violated)`.

Inside `Each`, the claim requires one reachable state where every member satisfies the predicate.
The compiler universally quantifies the state predicate before the reachability check.
Separate executions or separate states cannot supply witnesses for different members.
An empty population gives a true predicate, but reachability still requires a reachable state.
Process-local state and typed member bindings retain their scope through both backends.

Acceptance includes two processes that take exclusive ownership.
Each process can own the resource, but the all-member ownership claim is unreachable.
A separate claim for either owner is reachable and retains a valid witness.
A claim that every process has visited succeeds only after both visits occur in one execution.
Missing definitions, duplicate registrations, foreign handles, bare handles, and non-Boolean predicates must fail compilation.
Complete native and hosted TLC evidence remains required for this contract.

### Temporal properties

| Declaration | Temporal meaning |
| --- | --- |
| `Always("Safe", predicate)` | `[]predicate` |
| `Eventually("Done", predicate)` | `<>predicate` |
| `AlwaysEventually("Recurs", predicate)` | `[]<>predicate` |
| `EventuallyAlways("Stable", predicate)` | `<>[]predicate` |
| `LeadsTo("Responds", premise, consequence)` | `premise ~> consequence` |

A process property retains the member binding and local state of the enclosing process. A validation in that scope can select the completed declaration. It configures one scenario for the entire model, including when the process population is empty.

An expected violation changes only the validation verdict. It does not alter fairness, transitions, or the selected checks.

For example, the existing `RecurringPopulation` declarations supply `members`, `value`, and `Step` in this excerpt:

```swift
Algorithm("toggle") {
    Each(members, fairness: .weak) { member in
        Loop(Step.toggle) {
            value.set(1 - value)
        }
        let eachRecurs = AlwaysEventually("EachRecurs", value == member)
        Validation("outsideCycle", label: "Outside cycle") { Bind(members, to: Set<Int>([2])) }
            .expect(eachRecurs, .violated)
    }
}
```

Acceptance requires the expected violation and actionable native and TLC lassos for member `2`.
The successful and empty populations must retain their existing outcomes.
A missing definition, duplicate registration, or foreign handle must fail compilation.
Wrong predicate types and wrong argument counts must fail Swift compilation.
For example, `LeadsTo` takes two predicates and `Eventually` takes one.
These forms do not limit the temporal composition required by the corpus.

`Temporal("Progress", condition)` declares a composed temporal claim. Its condition uses `TemporalCondition<Expr<Bool>>` with typed Boolean predicates.
Swift rejects integer predicates and raw `TemporalCondition<StateExpr>` values at this handle.
The supported compositions include `.all([...])` and `.conditional(predicate, then: condition, else: condition)`.
Both branches can contain further compositions or the temporal forms in the table.
The member form `premise.leadsTo(consequence)` returns the same typed condition and can appear inside either composition.

```swift
Temporal("hypothesis", .conditional(value == 0,
    then: .eventually(value == 1),
    else: .eventually(value == 2)))
```

The conditional predicate selects a branch at the initial state of each behavior.
That branch remains selected when the state changes or paths from different initial states merge.
The native checker evaluates branch predicates only in states reachable from the initial states that selected that branch.
A genuine temporal obligation needs a reachable behavior that meets the selected fairness conditions.
When complete exploration finds no such behavior, native checking reports vacuity and leaves the requirement undetermined.
TLA+ export retains the temporal `IF ... THEN ... ELSE ...` expression.
A counterexample retains the initial state that selected the violated branch.
Incomplete exploration cannot satisfy a conditional claim.

### Before and after values

`TemporalCondition<Expr<Bool>>.alwaysStep(on:_:)` defines a transition claim over a typed expression.
The closure receives two `Expr<Value>` arguments and returns a typed Boolean expression.
The arguments describe the selected value before and after one transition.
For example:

```swift
Temporal("decreases", .alwaysStep(on: can) { before, after in
    after.black + after.white < before.black + before.white
})
```

The claim means `[][predicate]_value`.
A transition that preserves the selected value satisfies the claim without evaluation of the closure predicate.
This includes implicit stuttering and transitions that change only other variables.
Other transitions must satisfy the predicate on their actual before and after values.
Declared fairness still determines the permitted infinite behaviors.
The claim can appear inside `.all` and either branch of `.conditional`.

The compiler retains a typed successor-state expression until native generation or TLA+ serialization.
It does not encode successor reads in variable names.
Native checking uses generated predicates over the same snapshots and transitions as application execution.
A top-level action invariant can fail with a finite prefix ending at the violating transition.
A genuine temporal violation, including a step predicate under a temporal conditional, requires a fair continuation.
A successor read in an initializer, invariant, state liveness predicate, or another successor read fails compilation.
The compile-time expression evaluator cannot evaluate transition predicates and reports an explicit failure.

Acceptance includes nominal record fields, scalar projections, composite values, stuttering, multiple initial states, and mixed temporal compositions.
A non-Boolean result or a closure without two distinct parameters fails compilation.
Independent hosted TLC validation must retain complete graphs and both satisfied and violated property outcomes.

Reachability and eventual progress are different claims. A puzzle can have a
solution even when some executions loop forever without finding it.

Write puzzle goals positively:

```swift
Reachable("Solved") {
    board.isSolved
}
```

Here `board.isSolved` is illustrative shorthand for a supported typed predicate,
not permission to execute an arbitrary Swift method during formal export.

The TLC reachability check must test the negated predicate as an invariant. A valid counterexample then witnesses reachability. Complete
exploration without that counterexample establishes unreachability for the
configuration. Translate the result back to the user's positive claim.

### Getting a turn: explicit fairness required

There is no default promise that an enabled process or action will eventually
run. Unless the author explicitly declares fairness, checking must consider
executions that ignore it forever. The compiler and checker must not infer this
promise from a process declaration, a progress property, or an application
scheduler.

An explicit promise for a continuously enabled process/action corresponds to
weak fairness. A stronger promise for one enabled repeatedly, but not continuously,
is distinct and must also be explicit. Bound independent steps and `Next` use
the declarations below. Process members use `Each(..., fairness:)`; their
inner `Do` steps are not independent action handles. Other scope references
are not inferred or silently reinterpreted as these handles. Declared fairness must be preserved in temporal checking
and TLA+ export; it is not a runtime scheduling mechanism.

For a disjunction of independent steps, bind each `Do` to a Swift `let` and
write `WeakFairness(anyOf: [initiate, pass])` (or `StrongFairness(anyOf: ...)`).
This declares **one** obligation over either step, including any configured
invocation of a parameterized step. It is not one obligation per step or per
member. An empty list, repeated step, or reference without a local `Do` binding
is invalid. The native checker and TLA+ export must retain this same scope;
EWD840's `WF_vars(System)` is the corpus example. No fairness is inferred from
the presence of the steps.

For a disjunction with one obligation per member, write
`WeakFairness(eachOf: [initiate, pass])` or `StrongFairness(eachOf: [initiate, pass])`.
Both steps must use the same immutable member domain. Each member gets one
obligation over the two steps for that member. This is not one global obligation
or two separate obligations per member. EWD998ChanID's
`\A n \in Node: WF_vars(System(n))` needs this form because `System(n)` is the
disjunction of `InitiateProbe(n)` and `PassToken(n)`.

Fairness belongs to behavior because it changes allowed executions.

### Explicit finite symmetry

Symmetry is never inferred from a process population or a value type. The one
exception is a model's key type parameter, below. In
`#spec`, a finite symmetry declaration registers itself. Bind it with `let`
when a scenario selects it, or give it a literal name when nothing does:

```swift
let memberSymmetry = Symmetry(Set(Member.all))
Validation("ordinary") {}
Validation("reduced") {}.usingSymmetry(memberSymmetry)
```

A typed set parameter can supply the members for different configurations:

```swift
let members = scope.parameter(as: Set<Member>.self,
    in: NonEmptySubsets(of: Set(Member.all)))
let memberSymmetry = Symmetry(members)
```

The current finite-domain implementation accepts enumerated nonempty member
sets and `NonEmptySubsets` of a literal finite set or a typed set parameter whose
domain recursively proves nonempty atomic members. Other finite parameter-domain
expressions are outside this finite declaration form; their rejection is not a
TLC or PlusCal restriction.
The compiler retains the parameter identity; TLA+ export defines the
permutation operator over the rendered parameter, not a sample or default set.
Every configured value therefore selects its own members without changing the
model's state or action types. Potential members of distinct symmetry
declarations must remain disjoint.

The Swift binding or the literal name supplies the declaration's stable name
and the generated TLA+ permutation operator name. An unnamed declaration,
mutable binding, empty set, overlapping domains, composite member, or duplicate registration fails
compilation. The native checker retains the complete unreduced graph. A plain
model export also keeps TLC unreduced; it retains the permutation operator so
an explicit reduction request or validation scenario can select it.
`usingSymmetry` selects one registered, model-owned declaration for that
scenario's TLC configuration. Each configured member must be a TLC model value.
A Swift enum with no raw type supplies one for each case. Selecting a group over ordinary numbers, strings, or Booleans fails
formal export. An absent selection keeps TLC unreduced, and a foreign or duplicate
selection fails compilation. A selected temporal property or fair refinement
also prevents symmetry reduction.
The selection changes neither transitions nor native checking. Native/TLC
orbit evidence remains an acceptance obligation, not a different scope rule.

Without a scenario-level selection, model-owned validation renders an
unreduced TLC configuration even when the model declares an available symmetry
set. Native checking also keeps the full graph.

`WeakFairness(step, on: value)` and `StrongFairness(step, on: value)` select a typed current-state projection.
`WeakFairnessNext(on: value)` and `StrongFairnessNext(on: value)` apply that projection to the complete transition relation.
An eligible transition must change the projection. Changes to other state do not count as fairness progress.
Without `on:`, the projection contains the complete execution state.
The compiler preserves the projection through native checking, refinement checking, and TLA+ export.
These declarations do not change the generated application transitions or scheduler.

Process fairness can exempt named steps. The forms are
`ProcessFairness.weak(excluding: [Step])` and `ProcessFairness.strong(excluding: [Step])`,
where `Step` is a `Sendable`, `CaseIterable`, string-backed enum.
For example, `Each(members, fairness: .weak(excluding: [Step.ncs]))` permits indefinite waiting at `ncs`.
Other steps retain the process fairness policy. Exemptions do not change guards, transitions, initialization, or selected properties.
For each process member, the fairness obligation applies to the disjunction of
its eligible atomic steps, not to a separate obligation for each step. An
exemption removes that step from the disjunction. This matches PlusCal process
fairness and the published Dijkstra `Spec` and `LSpec` formulas.

This is the process-scoped fairness form for `#spec`. With a typed `members`
parameter and a `Step` enum containing `ncs` and `pass`, the following gives
each member one weak-fairness obligation over its eligible steps other than
`ncs`:

```swift
Algorithm("algorithm") {
    Each(members, fairness: .weak(excluding: [Step.ncs])) { _ in
        Do(Step.ncs) { Goto(Step.pass) }
        Do(Step.pass) { Goto(Step.ncs) }
    }
}
```

Putting `WeakFairness(Step.pass)` inside that `Each` is invalid. An inner `Do`
is a process control step, not a bound independent action handle; neither
`WeakFairness(anyOf:)`, `WeakFairness(eachOf:)`, and `WeakFairness(each:)` do not change this process scope.
Finer obligations inside a process require a named corpus case and a separate
language decision. The DSL does not create individually targetable inner-step
handles now.

Each exemption must name a step in the same `Each` declaration. Duplicate and unknown exemptions produce compiler diagnostics.
For example, `.weak(excluding: [Step.ncs, Step.ncs])` is invalid.
An empty exemption list preserves the original policy. `.none` does not accept exemptions.
The compiler preserves resolved control-location identities through native checking and both export paths.
PlusCal export marks each exempt label with `:-`, including `While` labels.
This contract supplies the fairness exemption required by upstream Boulanger's `ncs:-` declaration.

Dijkstra declares the process fairness profile beside the algorithm. The
[peer checks](../Ports/Sources/UpstreamPorts/dijkstra-mutex/DijkstraMutexChecks.swift)
select that profile for both liveness scenarios. The three-process run is the
one covered by the published upstream liveness comparison.

```swift
// In the spec
FairnessProfile("NonCriticalMayStutter", excluding: [Action.Label.nonCritical])

// In DijkstraMutexChecks.threeProcessLiveness
Run.run("Liveness3Processors", configuration: .init(processes: [.one, .two, .three]),
            checking: [.MutualExclusion, .DeadlockFreedom], fairness: .NonCriticalMayStutter)
```

Without a selection, the algorithm's declared process fairness is unchanged.
The selected profile removes the named steps from their process fairness
disjunctions; it changes neither initial states, actions, transition labels,
property selection, nor deadlock policy. Duplicate or unknown step exclusions,
an unregistered or repeated profile selection, and selection with
`.behavior(.initialAndNext)` fail compilation. The compiler retains the resolved
step identities. Direct TLA+ selects a profile-specific specification operator;
authored PlusCal marks the same excluded steps with `:-` and selects its
translated `Spec`. Both exports come from the compiled algorithm, not a
post-render text rewrite. Dijkstra's three-process `LSpec` configuration uses
this form, while its four-process safety configuration keeps the default `Spec`.

A direct-action model can require a temporal condition separately for each member
of an immutable finite domain, without declaring a process. In ReadersWriters,
`Liveness(forEach: actors) { actor in .alwaysEventually(readers.contains(actor)) }`
requires every actor to read repeatedly. The observations for different actors
can occur at different times. An empty domain satisfies the universal condition.

### Temporal claims for each process member

A temporal declaration inside `Each` applies separately to every member of that
process population. Its predicate can reference the member and process-local state.
The population must depend only on constants or immutable model parameters.

```swift
Each(members, fairness: .weak) { member in
    Loop(Step.toggle) {
        value.set(1 - value)
    }
    AlwaysEventually("EachRecurs", value == member)
}
```

This claim means `\A member \in members: []<>(value = member)`.
It does not require all members to satisfy the predicate simultaneously.
An empty population satisfies the claim after complete exploration.
The declaration produces one property result, with a counterexample if any member fails.
Fairness remains explicit and independent of the claim.

The compiler retains typed member bindings through native generation and TLA+ export.
Generated predicates capture native member values. They do not invoke an expression interpreter.
Place a validation that selects a process-local property alongside its declaration.
Other fairness and symmetry references are not inferred from this temporal scope.
Source-aligned native/TLC evidence remains required.

### Configured authored PlusCal export

Generated TLA+ and authored PlusCal exports use the same resolved typed model and scenario configuration.
Model parameters remain symbolic constants in both exports.
The compiler retains typed process bindings, local initializers, procedure arguments, and statement expressions until rendering.

The renderer gives state-dependent helpers explicit state arguments, including transitive dependencies through recursive calls and domain guards.
This keeps helper declarations independent of the placement of translated PlusCal variables.
An unsupported export reports a diagnostic. It does not recompile the source or use an interpreter.
Hosted translation and complete graph comparison remain required evidence for export equivalence.

### Interchangeable members: explicit declaration required

The checker must treat collection members as distinct unless the author explicitly
declares them interchangeable. It must not discover or enable symmetry reduction
automatically. A typed collection does not imply interchangeability. The
exception is a key type parameter, whose keys the compiler proves
interchangeable; see [Derived symmetry over a key type
parameter](#derived-symmetry-over-a-key-type-parameter).

An explicit symmetry declaration permits a reduction; it does not require the
checker to use it. The checker must still enforce the restrictions of the chosen
checking mode. If a requested reduction cannot be justified or supported, report
that explicitly rather than claim successful reduced validation. Checking the
unreduced model remains valid.

Ordering, a distinguished member, or identity-dependent behavior can make members
non-interchangeable. An explicit declaration does not excuse an unsound reduction.
The bound finite-set syntax, scenario selection, and their validation rules are
specified above. Other reductions are not part of this DSL contract;
independent parity evidence is still required for an explicitly selected reduction.

### Derived symmetry over a key type parameter

A model generic over a key type, `enum M<Key: TLAKey>`, cannot tell two keys
apart unless its configuration does: the compiler rejects ordering, arithmetic,
`CHOOSE` and `RandomElement` over keys, and a generic body cannot write a key
literal. So a renaming of keys commutes with every step, every initial state and
every invariant. Interchangeability here is proved by the compiler, not guessed
from a collection's type, and the export derives the symmetry. The author writes
nothing.

- Keys `a` and `b` are interchangeable when swapping them leaves every configured
  value unchanged. The classes of that relation are found with n(n-1)/2
  comparisons of configured values. A key that the configuration names, such as
  `first: Key` or a key in an ordered `seeds: [Key]`, is in no class. A key the
  module itself writes (an algorithm procedure's `Key` parameter starts at
  `Key.defaultValue`) is in no class either.
- Every safety-only scenario's `.cfg` selects `SYMMETRY KeySymmetry`. The module
  defines `KeySymmetry` as `Permutations(Key)` when one class holds every key,
  and otherwise as the permutations that keep each class of a configured
  `KeySymmetryClasses` constant in place. When every key is told apart, the
  export writes no symmetry.
- Only keys that export as model values (enums with no raw type) are permuted:
  `String` and `Int` keys get no symmetry. The product sets no limit on a class's size; a bound on TLC's
  work (its canonical form costs work in proportion to the group) belongs to the
  validation tooling, per case.
- A scenario that selects a temporal property, and a model that declares an
  explicit symmetry or links a refinement, gets no derived symmetry.
- Native checking stays unreduced. Every comparison of a native graph with a TLC
  graph runs both sides unreduced unless it asks for the reduction.

Explicit `Symmetry(...)` over enum members stays opt-in.

## 6. Validation scenarios beside the model

### Configuration is part of the DSL

The model declares its parameters. A peer checks namespace chooses their values for a run. Native
validation and TLA+ export must consume the same resolved configuration.
Authors must not repeat its bindings or check selection in a handwritten
registry or generated `.cfg` file.

An imported module can use a model parameter for its finite domain.
For example, `Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: maximum))` supplies `0..maximum` to the imported `Nat` operator.
The bound accepts an integer literal or a typed integer expression.
The expression must not depend on machine state or enabled actions.
Scenario bindings supply the parameter value in both native execution and TLA+ export.
The former positional range argument is not supported.

The configuration must express the semantic choices of upstream TLC
configurations, including parameter bindings, state constraints, action
constraints, property selection, and deadlock selection. An unsupported choice
must produce an explicit diagnostic. A backend must not ignore a choice or
substitute its default.

Checking must preserve the effective upstream check selection and stopping behavior.
Deadlock checking is enabled unless the configuration disables it.
A decisive invariant violation can complete a check before exploration exhausts the graph.
The result must distinguish a completed check from a complete graph.
An explicit exhaustive graph comparison must retain every reachable state and labeled edge.
Resource limits remain runner controls, not model constraints.
Normal completion retains the semantics in section 4.

State constraints select the initial states and successors that exploration
retains. An action constraint selects successors using a typed before/after
value beside the algorithm it bounds:

```swift
Algorithm("counter") {
    Loop(Action.advance) { state.count += 1 }
    ActionConstraint(on: state.count) { before, after in after <= 2 }
}
```

Neither constraint changes the executable transition relation. Deadlock checks
use successors before constraint filtering. Invariant checks include all initial
states and generated successors, including excluded candidates. These rules
match the [pinned TLC checker](https://github.com/tlaplus/tlaplus/blob/867aefb69ffc2452031292587b389d1fc3eb43ff/tlatools/org.lamport.tlatools/src/tlc2/tool/ModelChecker.java#L406-L451).


Top-level `Always` and `alwaysStep` obligations also inspect excluded arrivals.
A violation there retains a finite prefix to the actual arrival. Genuine
liveness checks use the admitted graph and the raw enabledness of each fair
action. An excluded successor therefore can keep a fair action enabled while
providing no admitted progress. A check with no reachable fair behavior reports
vacuity.

The configured formal export checks `__SwiftTLAEvaluationOK` at states that
TLC probes, including excluded arrivals. Native checking uses the generated
visitor at those arrivals. If both an action evaluation and a selected invariant
fail at one arrival, the decisive native check reports the evaluation failure.
The arriving candidate supplies the checking level and the run's current register
values. Writes made during this native probe stay in its isolated context.
This preserves the traversal's real action and constraint effects.

Formal failure predicates cover fallible expressions whose reached guards and
bindings the renderer can represent without replaying checking effects. A
failure behind a nonrepeatable register write has no general generated-TLC
correspondence. Native action evaluation can still report that failure. A
native boundary error identifies the action and evaluation reason. Some errors,
such as checked integer overflow, include their operands. When the emitted
invocation's failure sequence matches its recorded assignment history, the
error also retains the failed site and ordered preceding writes internally.

A constrained graph can omit the final state of a valid invariant counterexample.
The result must retain that state and its incoming transition separately from
the constrained graph. A backend that cannot represent this witness must fail
explicitly. It must not discard the violation or add excluded states to graph
equivalence inputs.

An upstream comparison must preserve the effective upstream check selection,
including an explicit `CHECK_DEADLOCK FALSE`. Such a comparison establishes
agreement for that selection. It does not establish results for omitted model
properties or complete scenario validation under AC-16. Reports must identify
the selected checks and separate these claims.

An expected deadlock differs from a disabled deadlock check. The former requires
a deadlock result and a valid witness. The latter establishes no deadlock
verdict. Neither choice permits a truncated graph to pass equivalence validation.

The model is a case-less enum. Instantiate its nested `Machine` to run it.
Store each named run on a peer checks namespace. Dijkstra’s safety run configures four processes and selects mutual exclusion. Its three-process liveness run also selects deadlock freedom and applies the fairness profile shown above.

```swift
package static let fourProcessSafety: Run = .run(
    "Safety4Processors",
    configuration: .init(processes: [.one, .two, .three, .four]),
    checking: [.MutualExclusion]
)
```

The generated property cases belong to this machine. `checking: []` selects
zero properties. Deadlock checking defaults to an expected satisfied outcome.
Use `deadlock: nil` to disable it, or `deadlock: .violated` to require a witness.
Use `expectingViolations:` for a named property that should fail. Both native
validation and formal export take the same run value.

A named `StateView("ledgerAndMessages", Pair.literal(distributedLedger, received))`
declares a projection of model state. The peer selects `view: .ledgerAndMessages`
when that projected value should identify visited states during exploration.

Generated scenarios expose a typed `ModelChecks<Property>` value through `checking`.
Native exploration and export consume this same value. Selection does not change
application transitions, graph completeness, or resource limits. Evidence reports
selected and omitted checks separately from complete scenario validation.

`.behavior(.specification)` is the default behavior choice. It uses the model's
initial states, transition relation, and declared fairness. Export selects
`SPECIFICATION Spec`.

`.behavior(.initialAndNext)` selects `INIT Init` and `NEXT Next` instead.
Native checking uses the same initial states and transitions, without the fairness
conjuncts from `Spec`. Application transitions and complete graph capture do not change.
Temporal and refinement outcomes can change because the permitted infinite behaviors differ.

`InitialStates(satisfying: Inv)` is a model declaration, not a validation
modifier. It selects complete initial states from the declared finite variable
domains by the named invariant. Generated Swift initialization and TLA+ `Init`
use that same selection, including compiler-owned process control locations.
Without it, declared variable initializers define the initial states. A foreign
or duplicate selection fails compilation. The selected invariant remains a
normal property and is checked only when the scenario selects it.

Generated scenarios retain this choice as a typed `ModelBehavior` value.
Native checking and export consume the same choice. Duplicate behavior modifiers
produce a diagnostic. Expected outcomes do not select or alter behavior.
Evidence identifies the selected behavior separately from property and deadlock coverage.

`Validation.viewing(_:)` selects a typed state expression as TLC's `VIEW` and as
the native checker's visited-state identity. Without it, both checkers use the
complete state. A view can deliberately omit auxiliary state, but it does not
change the generated machine, its transitions, state constraints, or selected
checks. For example, EWD998ChanID excludes vector clocks while retaining the
active flags, colors, counters, clock-free inbox, and pass count:

```swift
Validation("published") { Bind(Node, to: fiveNodes) }
    .viewing(Quintuple.literal(active, color, counter, viewInbox, passes))
    .checking(only: [EWD998Safe, Max3TokenRounds, EWD998ChanSpec, EWD998Live])
    .checkingDeadlock(false)
```

View-based exploration records complete representative states for diagnostics,
but graph equality compares the complete, typed view values and labeled edges.
An omitted snapshot prevents a positive temporal or refinement verdict. A
concrete counterexample remains decisive. The direct `refinementFailure` method
throws `ExplorationError.refinementUnavailable` when the retained graph cannot
establish the result.
Representatives chosen by the two independent checkers need not be identical.
During native capture the checker supplies the event's snapshot and search level.
The generated scenario supplies the identity already evaluated for an admitted
state. For a VIEW made of direct field reads in a tuple, the writer can assemble
the key from the same encoded fields it writes in the full representative.
A failed check on an excluded successor retains that successor's snapshot and
level even when an admitted state has the same VIEW. Ordinary checking can run
without producing formal projections or graph bytes.

The view may include `scope.checkingLevel` when a trace must distinguish a
revisited model state at a later breadth-first depth. Initial states have level
1, and each successor is evaluated at its source level plus 1 in native checking
and evidence encoding; TLA+ export renders this term as `TLCGet("level")`.
The graph result must say that it is view-quotiented; it must not masquerade as
complete full-state parity. A full-state graph export API rejects a viewed
scenario, leaving the streaming validator as the supported check path.

`Validation.postcondition(_:, name:, expecting:)` selects a typed Boolean
condition to check after exhaustive exploration. Its optional name is the
TLA+ operator name; when omitted, the compiler generates a stable name from
the scenario. `scope.checkingDiameter` is the maximum one-based breadth-first
level seen by the checker, rendered as `TLCGet("stats").diameter` in TLA+.
For a configuration with a `VIEW`, both sides compute this value over the
view-identified search. For example:

Inside `#spec { scope in ... }`, a scenario can declare:

```swift
Validation("trace") {}.postcondition(scope.checkingDiameter == 3,
    name: "TraceAccepted")
```

The condition is a check of the completed run, not a state invariant. It must
not depend on an individual machine state or `scope.checkingLevel`. A run that
stops early cannot claim that the postcondition passed. Native checking and
TLC report its verdict separately from graph, property, and deadlock results.

### Declaration syntax

#### Configuration belongs to the model

A field normally accepts the domain of its Swift type. Use `@TLADomain` when only a subset is legal. For example, `@TLADomain(NonEmptySubsets(of: DeviceID.all.assuming(Set<DeviceID>.self)))` on `let devices: Set<DeviceID>` requires at least one device. The generated configuration initializer throws for an empty set.

Dining Philosophers declares one input. Swift callers use `tableSize`, and the
exported module uses the published constant `NP`.

```swift
package struct Configuration: Sendable {
    @TLAName("NP") package let tableSize: Int
}
```

The spec registers `configuration: Configuration.self` and uses
`Assume(config.tableSize > 0)` before defining the seats as
`IntRange(1, through: config.tableSize)`. The Swift initializer stores a
typed integer. The assumption expresses which integers describe a legal
table. A machine with no inputs can omit the configuration declaration.

The peer checks supply the size and select the question. These two runs use
five seats. The first selects `NobodyStarves` under the fair specification.
The second selects the two safety invariants under `Init` and `Next`.

```swift
let fair = DiningPhilosophersChecks.fiveSeats
let safety = DiningPhilosophersChecks.safety
let machine = try DiningPhilosophersModel.Machine.makeMachine(configuration: fair.configuration)
let compiled = try CompiledModel(contentsOf: sourceURL, declarationNamed: "DiningPhilosophersModel")
let safetyExport = try compiled.render(validation: safety)
```

Each configured run owns its constant bindings, behavior selection, deadlock
policy and selected checks. The same model also accepts a different table
size, including one seat where both fork references point to the same fork.
[Model and runs](../Ports/Sources/UpstreamPorts/DiningPhilosophers/DiningPhilosophers.swift) · [Native and CFG comparison](../Tests/SwiftTLAParityTests/DiningPhilosophersCorpusConfigurationTests.swift)

#### Set-valued parameters

A configured model declares its inputs in a nested Swift struct. For example,
the AP spanning-tree algorithm takes a node set, edges, a root and a distance
bound. Its configuration includes these fields:

```swift
@TLAName("Nodes") package let nodes: Set<String>
@TLAName("Root") package let root: String
@TLAName("MaxCardinality") package let maxCardinality: Int
@TLAName("Edges") package let edges: Set<Set<String>>
```

Inside the spec, `Assume(nodes.contains(config.root) && config.maxCardinality >= nodes.count)`
relates the inputs. Each edge must contain two distinct members of `nodes`.
A peer run supplies concrete values and selects the invariant:

```swift
package static let newRoot = Run.run("NewRoot",
    configuration: .init(nodes: ["east", "west"], root: "west", maxCardinality: 2,
                         edges: [["east", "west"]]),
    checking: [.TypeOK], deadlock: nil)
```

The published run and this two-node run use the same transition module.
Their CFGs bind different constants. The strings export as the published
TLA string values. [Model and configured runs](../Ports/Sources/UpstreamPorts/SpanningTree/APSpanTree.swift)

Set expressions support membership, cardinality, subset checks, union,
intersection, difference, insertion, and removal. These operations preserve the
declared element type. `Where` accepts an ordinary Swift set and preserves its
set type while filtering members. Compilation rejects distinct Swift members
that collapse to one formal value. A set declaration does not imply symmetry.
`NonEmptySubsets(of:)` accepts an ordinary Swift set, including a typed
parameter reference, and produces non-empty subsets with the same Swift
element and set types. Configuration changes the domain without changing
generated state types or the symbolic TLA+ module.

For typed model expressions, `Expr(low)..<Expr(high)` builds a finite set of
integers from `low` up to but excluding `high`. The model evaluates each bound
once and returns the empty set when `low >= high`. Plain Swift `0..<3` produces
a `Range<Int>`. [Range controls](../Tests/SwiftTLATests/DSL/StateExprRangeTests.swift)

The next section defines configurable `Each` populations. Fixed
`ModelCollection` declarations must be replaced by a typed set-valued
configuration parameter of stable member IDs. Application objects are not
model state; their IDs are. This decision does not make members symmetric.

#### Ordinary Swift arrays

Swift arrays serve directly as model state and configuration values.
The compiler preserves element order, repeated elements, and nominal element types.

```swift
struct Configuration {
    @TLADomain(Set<[Int]>([[], [2, 1, 2]])) let input: [Int]
}
struct State { var row: [Int] = [] }
```

Use `state.row.isEmpty` to check whether a sequence has zero elements and `state.row.count` for its length.
Array expressions support append, concatenation, indexed reads, indexed removal,
selection, head, and folds through the shared sequence operations.
A step can also replace one element with `row[index].set(value)` or exchange two with `row.swapAt(first, second)`; see [Atomicity and assignment semantics](#atomicity-and-assignment-semantics).
These operations retain the array type. They do not require a `TupleExpr` value.
When a TLA+ state value is a heterogeneous fixed-length tuple rather than a
sequence, `Pair<A, B>`, `Triple<A, B, C>`, and five-position `Quintuple` retain
each position's Swift type and serialize as `<<...>>`. The generated machine
keeps the same ordered values.
`Sequences` and `SortedSequences` produce domains of ordinary Swift arrays.
Set operations accept different set representations with the same element type and preserve the receiver type.
DSL sequence indices start at one, as in TLA+.
Generated application state uses ordinary Swift arrays, whose indices start at zero.
The formal boundary rejects invalid element values instead of discarding them.

`ZSequences.zeroBased(from:)` converts an ordinary array expression into a zero-based sequence expression.
`ZSequences.oneBased(from:)` converts a zero-based sequence expression into an ordinary array expression.
Both operations preserve element types, order, repeated values, and empty arrays.
Models import `ZSequences.module` before they use these conversions.
The `oneBased` name describes DSL sequence indices.
The generated Swift array still uses zero-based indices.

#### Configured sequence domains

The bounded sequence builders accept typed set expressions for their elements and lengths.
Both domains can depend on parameters:

```swift
let state = State.initially(in: scope,
    row: .oneOf(Sequences(of: members, lengths: IntRange(0, through: limit))),
    sorted: .oneOf(SortedSequences(of: members, lengths: lengths)),
    zeroBased: .oneOf(ZeroBasedSequences(of: members, lengths: lengths)))
```

`SortedSequences` requires integer elements and retains only nondecreasing sequences.
`ZeroBasedSequences` uses indices from zero. The other builders use TLA+ sequence indices from one.
An empty element set admits the empty sequence when the length domain includes zero.
It admits no positive-length sequences.
An empty length domain admits no sequences.

The compiler retains both domain expressions and their lexical bindings in formal comprehensions.
It does not enumerate their Cartesian products during source construction.
Generated initial states preserve element types, including nominal enums.
Different configurations retain the same generated types and TLA+ module.
Immutable `let` bindings inside `Algorithm` retain their formal expressions, including parameter references and references to earlier bindings.
The parser does not evaluate these expressions as closed constants.

Lengths must be nonnegative integers. The builders also accept compile-time ranges such as `0...2`.
Compilation rejects negative lengths in these ranges.
Evaluation fails if a configured length set contains a negative member, even if other members are valid.
The compiler does not discard invalid lengths or convert them to zero.

#### Parameter-dependent function domains

`Functions(from:to:)` accepts typed finite set expressions, including parameter-dependent ranges.
Each member is a total function over exactly the supplied domain.
Generated Swift stores these values as typed dictionaries.
Function-space membership rejects missing keys, extra keys, and values outside the supplied range.

```swift
let state = State.initially(in: scope, values: .oneOf(Functions(
    from: IntRange(0, through: config.size - 1), to: Set<Int>([0, 1]))))
```

An empty domain has one function: the empty function, even when the range is empty.
A nonempty domain with an empty range has no functions.
The compiler preserves parameter identities through native generation and TLA+ export.
Dictionary projections reject invalid keys, invalid values, and collisions between Swift and formal key identities.

Dictionary expressions expose `.keys` as a typed set. An empty dictionary has an empty key set.
Native generation and TLA+ export preserve the key type and domain expression.
`IntRange` produces `Expr<Set<Int>>`. A set's `.mapping` expression produces a Swift `Set` of its result type, which must be `Hashable`.
Both operations retain formal expressions until evaluation. They do not enumerate their members during source construction.
Use `members.allSatisfy { member in … }` to check every member of a typed set. Use `members.contains { member in … }` to check whether any member satisfies the predicate. On an empty set, these return true and false respectively. Both bind the element with its model type. Use `members.contains(member)` to check membership and `members.count` to count distinct members.
A query such as `members.filter { member in ready[member] }.count` counts the ready members. The filtered value is itself a set. Use it in another expression or pass it to `formUnion` in a step.
Their predicate closures can use immutable `let` bindings before one final `return` expression.
Each binding retains references to the quantified members, earlier bindings, and enclosing model values.
Nested quantifiers retain their own scope. Mutable bindings and statements after `return` are invalid.

```swift
members.allSatisfy { member in
    let expected = member + 10
    let matches = family[member] == expected
    return matches
}
```

`Assume` and `Constraint` resolve parameter and state handles in their declaration scope.

`Functions(from: 1, to: Set<Int>([0, 1]))` is invalid because its domain is not a set.
Finite enum domains retain the existing `Functions(from: Key.all, to: ...)` contract.

`Dictionary<Key, Value>.mapping(over:)` constructs one function over a typed finite domain.
The closure binds each key and can read parameters or earlier variables.
An empty domain produces an empty dictionary without evaluation of the closure body.

```swift
let state = State.initially(in: scope, f: .value(Dictionary<Int, Int>.mapping(
    over: IntRange(0, through: config.n * 2)) { _ in -1 }))
```

The compiler retains the domain, key binding, and body as one typed function expression.
Native generation and TLA+ export use that expression.

Ordinary dictionary literals can bind function-valued model parameters:

```swift
let capacity = scope.parameter(as: [String: Int].self,
    in: Functions(from: jugs, to: Set<Int>([3, 5])))
Validation("twoJugs", label: "Two jugs") {
    Bind(jugs, to: Set<String>(["small", "big"]))
    Bind(capacity, to: ["small": 3, "big": 5])
}
```

The parameter type supplies the key and value types, including for `[:]`.
`Dictionary<String, Int>()` also declares a typed empty dictionary.
The compiler rejects duplicate literal keys. Configuration validation rejects missing keys, extra keys, and values outside the function range.
The compiler retains dictionary entries as expressions until formal serialization. It does not turn them into a string-keyed model schema.

#### Configured process populations

`Each` accepts a typed set expression. Its element type supplies the process
identifier type. Both existing closure forms retain their meaning:

```swift
Each(nodes) { member in
    Do(Step.visit) {
        selected.insert(member)
    }
}

Each(nodes) { member, process in
    let visited = process.localVar(initial: false)
    Do(Step.visit) {
        visited.set(true)
    }
}
```

When the process action needs a stable formal name, pass a typed String-backed
case with `Each(nodes, named: ProcessName.node, fairness: .weak)`. The name is
the emitted process/action identity, not a display label. An unconditional
single-step loop over a range or nonempty literal population needs no `pc`;
other process control flows retain it.

The population expression can depend on immutable parameters and supported
helpers. It cannot depend on machine state or action enabledness. For example,
`Each(selected)` is invalid when `selected` is mutable model state.

Each configuration creates local-state and control entries for exactly its
population. An empty configured population creates no process instances.

Inside a process property, `local.family(for: Member.self)` views the complete local-state family as an `Expr<[Member: Value]>`.
The dictionary keys are the configured process members, including sparse integer populations.
This view does not require a fixed enum or change the population.
Properties can read another member with `local.family(for: Member.self)[other]`.
For `Hashable` value types, `Range` returns an ordinary typed set from this dictionary view.

Completion still follows the algorithm's control semantics. Different populations
retain the same generated state fields and action cases.

Process domains remain symbolic in TLA+ output. Action metadata contains the
configured members and complete arguments. Explicit fairness applies separately
to each process instance. A set does not declare fairness or symmetry.

The [configured device client](../Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/ConfiguredPopulationConsumer.swift) declares its device population in `Configuration` and its per-device counters in `State`. The algorithm uses the same device identity as the public action:

```swift
Each(config.devices) { device in
    Do(Action.Label.advance) {
        state.phase[device] += 1
        Goto(Action.Label.advance)
    }
}
```

The client chooses the population when it constructs the machine. Sending an action names its device directly:

```swift
let configuration = try DeviceContract.Configuration(devices: [.east, .west])
var machine = try DeviceContract.Machine.makeMachine(configuration: configuration)
try machine.send(.advance(on: .east))
```

Both devices start at zero. After this action, the east device is at one and the west device is still at zero. This model declares a nonempty population, so constructing its configuration with an empty set throws.

Generated scenarios support empty, singleton, and multi-member populations, including explicit weak and strong fairness.
Independent validation remains required for every upstream configuration.
Additional collection-composition forms need a named upstream case and their own typed contract.

The selected syntax inside a model scope containing typed declarations is:

```swift
let exclusion = Invariant(label: "Mutual exclusion") {
    criticalSection.count <= 1
}

Validation("correctProtocol", label: "Correct protocol") {
    Bind(processCount, to: 3)
    Bind(lockEnabled, to: true)
}

Validation("missingLock", label: "Missing lock") {
    Bind(processCount, to: 3)
    Bind(lockEnabled, to: false)
}
.expect(exclusion, .violated)
```

The declaration registers the predicate and gives the validation a reference to that property.

`Validation`, `Bind`, and `.expect` declare model-owned scenarios. Parameter handles have
types, are immutable for an execution, and are distinct from state variables.
Scalar and set-valued parameters use the contracts in this section. Bindings are closed typed
values, not opaque closures that backends evaluate differently. State, parameter,
and operator dependencies in scenario bindings currently produce explicit diagnostics.
Parameter-dependent process populations use the configured `Each` contract.
Fixed collections follow the member-ID parameter contract above. The
`ModelCollection` API they replaced has been deleted.

Registered refinements have model-owned property handles and participate in every scenario by default.
Declaring the refinement registers it. Bind it with `let` to refer to it in a validation scenario, or give it a literal name when nothing does.
`.expect(refinement, .violated)` changes the expected outcome without disabling the refinement or other checks.
A distinct handle with the same name does not resolve to the registered refinement.
Generated native checking and TLA+ export use the same resolved refinement identity and mappings.
An abstract formal parameter mapped directly from concrete model parameters, including
arithmetic over them, retains those typed inputs in the specialized abstract machine for native checking.

The current cross-model form requires the concrete configuration to determine
the abstract instance's configuration. Arbitrary model composition and
additional refinement targets are not implicit variants of `Instance`;
they need a named upstream case and a separate typed contract.

Cross-model refinement uses the other generated model as its abstract model, not a
second handwritten formal schema. The selected authoring shape is a bound instance
followed by a bound, registered refinement:

```swift
let TD = Instance(of: SyncTerminationDetectionModel.Machine.self) {
    Bind(\.N, to: N)
}
let TDSpec = Refinement(instance: TD) {
    Map(\.active, from: active)
    Map(\.terminationDetected, from: terminationDetected)
}
```

The key paths address generated `Configuration` and `State` members of the abstract
model. `Bind` requires a state-independent expression of the target parameter's
type; `Map` requires an expression of the target state member's type. A missing,
duplicate, or type-mismatched binding fails compilation. The `let` bindings,
not display labels or inline declarations, identify the instance and refinement.
When two generated models use distinct Swift value types with the same complete
formal value, `Map(\.field, from: expression, projecting: Target.self)` is an
explicit boundary conversion. The native checker decodes the entire formal value
as `Target` and rejects a failed or lossy projection. The TLA+ mapping uses the
source expression's unchanged formal value. This does not relax typing for
ordinary state, transitions, or exact `Map` bindings.
The abstract model's compiled generated transitions supply native refinement
checking; its compiled TLA+ module supplies export. The concrete model's one
resolved mapping supplies both paths. Neither path compiles the abstract model
again at runtime, copies its declarations, or evaluates it through an interpreter.
LockHS refines two machines with no parameters. Each target declares
`ParameterlessGeneratedModel` and the instance has an empty binding block.
For a process algorithm, the refinement also maps the program counter. For
example, `Map(\.pc, projecting: translatedPC)` maps each process to a label
in the target. The native checker constructs the target snapshot from these
labels and the mapped fields. The app still reads its ordinary typed `State`.

EWD840's selected `TDSpec` must include the abstract model's fairness obligation.
`Refinement(instance: TD, behavior: .initialAndNext)` instead checks the
abstract initial predicate and next-state relation without its fairness; this
is explicit and applies to both generated native checking and TLA+ export.
The default remains `.specification`, including abstract fairness. EWD998PCal's
published `EWD998Spec` requires the initial-and-next form.
An instance alone does not add a check; the registered refinement is selected
by default in each validation scenario unless an explicit selection omits it.
For example, omitting `Map(\.terminationDetected, from: ...)` or writing
`Bind(\.N, to: tpos)` is a compile-time error: the former leaves an abstract
state member unmapped, and the latter reads mutable concrete state to configure
an immutable abstract parameter.

`.expectDeadlock(.violated)` declares an expected deadlock without disabling its
check. Duplicate overrides and expectations for disabled checks are errors.
`Model.validationScenarios()` returns generated scenario values with immutable
`Configuration` values, typed property expectations, and a deadlock expectation.
Each scenario provides `initialMachines()`, `check(maximumStates:)` and `explore(maximumStates:)`. Pass it to the compiler’s `render(validation:)` method for its TLA and CFG.
These methods use the same generated machine and symbolic transition module.

Generated scenarios conform to `ModelValidationScenario`.
Validation scenarios default to `.checkingMode(.exhaustive)`, which retains a
complete graph even if a selected safety check fails. A configuration whose
upstream check stops at its first safety counterexample declares
`.checkingMode(.decisiveCounterexample)`. This changes the checking run, not
the generated machine or TLA+ model. A decisive result requires a selected
witness and never claims complete graph or unresolved deadlock parity.
For bounded sampling, a scenario declares
`.simulating(traces: 100, maximumDepth: 100)`; `maximumDepth` defaults to 100.
Both bounds must be positive. Sampling uses the generated machine and selected
invariants, temporal properties, or deadlock check; selected reachability or
refinement checks and satisfied expectations are invalid. Simulation checks
top-level state and action invariants at reached probes. For genuine temporal
obligations, it checks the sampled trace graph under specification behavior. Fairness enabledness
is evaluated from generated-machine transitions at each sampled state, not
inferred from sampled edges. Inconsistent enabledness for a revisited state is
inconclusive. A sampled counterexample is a
violation with a witness; finishing
the traces without one is inconclusive, not satisfaction or complete-graph
evidence. Simulation does not change the generated TLA+ model. The TLC adapter
requests the same bounds independently. Validation infrastructure checks the
configured inputs and each reported witness before it claims parity. A sampled
violation with checked witnesses can pass admission without graph parity. A
simulation that finds no violation remains inconclusive. It cannot pass as a
satisfied property or an equal complete graph.
The native validator runs against the generated machine and records its states,
transitions, and selected check outcomes without invoking TLC or rendering TLA+.
Separately, TLC checks the generated TLA+ bundle. The two reports must agree on
every established selected property and deadlock outcome. When both explorations finish,
the comparison also requires the complete state and labeled-edge sets to match.
An early counterexample supplies a decisive check result, not a claim of full
graph equivalence or a deadlock verdict that TLC did not establish. Other
selected properties run separately; the selected but unresolved deadlock check
remains explicit in both reports. A state-limit cutoff,
missing witness, or unsupported check cannot pass as a result.

`tlc-validate native list` discovers registered scenarios. The hosted
`dsl-native-parity` matrix runs each scenario through `native run`, `oracle run`,
and `compare run`. A separate `upstream-parity` matrix compares generated and
pinned upstream TLA+ through TLC. The final hosted gate requires both matrices.

TLC represents a reachability query as a negated invariant. Its violation
supplies a positive witness, not a safety failure.

### Same machine, different settings

Scenarios must keep the same generated `State` and `Action` types. They may vary
parameter values, finite collection members, node counts, limits, and permitted
initial values. They must not add or remove state fields or action types.

A different node count changes collection data and the available action
instances, not the Swift type of a node or the cases of the generated action
enum. A setting may enable or disable existing behavior without changing those
declarations. All bindings must respect the model's declared initialization and
domain rules; they cannot inject an otherwise invalid starting state.

Every scenario must check every declared property by default and expect it to
hold. Authors must not repeat a list of properties in each scenario. An explicit
expected-failure override changes the expected outcome of the referenced property;
it does not omit that check or disable any other checks. A diagnostic run that
selects fewer checks must not be reported as a completed scenario validation.

A scenario may override a named claim through its typed handle. A foreign-model handle,
duplicate binding, incompatible value, or unresolved required parameter is an
error. Duplicate declarations and conflicting expectations must not silently
overwrite one another.

An invariant keeps the same meaning in every scenario. Expecting its violation
does not negate it or alter transitions. A deliberately faulty configuration is
a valid regression case only when the required failure is established.

### Responsibilities

| Location | Owns |
| --- | --- |
| Model | State, initial states, transitions, claims, fairness, symmetry declarations |
| Attached scenario | Finite parameter bindings and expected claim outcomes |
| Runner | Timeouts, memory limits, scheduling, tool installation |
| Independent corpus inventory | Upstream revision, family membership, original modules/configurations, hashes |

A finite domain or semantic constraint defines the model being checked. A
resource limit merely stops work. Never turn the latter into an implicit state
constraint and report the truncated model as a successful check.

## 7. Results and independent validation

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

## 8. Types and compiler boundaries

Lowering must preserve declaration identity, resolved types, parameter
references, bindings, and source locations until the backend boundary. It must
not replace scenario parameters with literals or replace typed references with
display names. Both backends consume the same resolved model.

Serialization and backend emission perform the final representation conversion.
An unsupported conversion must produce a source-located diagnostic. Silent
information loss and reconstruction from rendered text are not valid fallbacks.

Use familiar Swift value types for model state: integers, booleans, structs,
enums, arrays, and sets. Authors must not translate ordinary records and
collections into parallel DSL schema/value types just to declare model state.
Generate the formal projection at the boundary.

For symbolic field values, generated `RecordType.expression(...)` returns `Expr<RecordType>`.
The constructor uses the fields and types from the ordinary Swift record declaration.
Every field is required. Unknown, repeated, missing, or wrongly typed fields fail compilation.
Nested records and model parameters remain typed expressions until native or formal emission.
Native execution constructs the original Swift record, not a parallel schema.
Literal `RecordType(...)` remains ordinary Swift construction.

`OneOf<First, Second>` preserves either record shape without an added tag.
If the alternatives have different fields, `recordFields` gives the fields of the current value.
A guard can inspect those fields before an `assuming(...)` view reads a field from one alternative.
Generated Swift and rendered TLA+ use the same complete record value.

Formal set expressions support `mapping`, `filtering`, and `flatMapping`.
The `flatMapping` closure returns a typed set expression for each member.
The result is the union of those sets, with no duplicate members.
Nested closures can use outer members and model parameters to construct dependent record domains.
These domains remain symbolic until execution or export.

The compiler must report extra modeling requirements as clear errors attached
to the relevant declaration or operation. A Swift type compiling in isolation
does not establish that every operation on it can be exported; supported member
and helper contracts must be explicit. Every exposed value must have
compiler-checked `Sendable` conformance.

Retain a specialized type only where its semantics require one: a total finite
function, for example, is not the same as a partial dictionary. Such exceptions
must not become a second general-purpose record or collection API.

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

**Refinement mappings between two models' types.** A refinement maps the
concrete model's state into the abstract model's. When the two models declare
different Swift types for one value, the mapping says so with `projecting:`:

```swift
Map(\.cache, projecting: state.cache)        // APGermanData.CacheState -> APGermanControl.CacheState
Bind(\.nodes, projecting: nodes)
```

The compiler writes that mapping as plain Swift and lets Swift check it. A
struct is rebuilt with the abstract type's memberwise initializer, field by
field (`.init(state: ..., data: ...)`); an enum by an exhaustive `switch` that
returns the abstract case of the same name; a `OneOf` by its two cases; an
array, set or dictionary member by member. The generated code never names the
abstract type, which is usually declared in another file: it takes the type
from the field it is passed to. A field the abstract struct does not have, a
field of the wrong type or a case the abstract enum does not have is a Swift
compile error at the mapping, marked with a comment that names the mapped
field. Nothing is converted through untyped formal values. When the two models
share one Swift type (in design), these mappings become `from:` with no
conversion at all.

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

The implementation must therefore define a bounded, explicit DSL type contract.
Three reuse forms have model semantics in both the generated machine and the
TLA+ export: an immutable, bound `Macro` for statements inside `#spec`;
immutable local `let` declarations that name supported typed model expressions;
and helper functions for values. Any other Swift function body is not imported
into either backend. An unsupported call fails at the call site, naming the call
and its missing model-expression contract.

### Recursive data

A model may hold an enum whose cases carry payloads, such as

```swift
indirect enum Tree: Hashable, Sendable {
    case leaf
    case node(Tree, Int, Tree)
}
```

in its `State`, build it with its own cases (`.node(.leaf, value, .leaf)`,
`Tree.leaf`) and read it with a `switch` that binds payload values (`case
.node(let left, _, let right):`) in a helper function's body. Helpers may
recurse over it as over any value (see below). Swift's type system proves the
structure: every tree is finite and well formed, and every `switch` handles
every case. TLC does the search. `SearchTreeProbe` in
`Tests/SwiftTLATests/Semantics/RecursiveDataFixtures.swift` is the named case;
`RecursiveDataContractTests` checks each rule below.

- **Storage.** The generated machine stores and computes with the authored
  enum itself: a case is `Tree.node(...)`, a `switch` is Swift's `switch`.
  The model macro gives the enum its formal conformance with
  `@_TLAVariantValue`.
- **Types.** The compiler names the enum `.named("Tree")` wherever it occurs,
  and the program's type table (`CompiledEnums.variants`) holds its cases and
  the type of each payload value. A payload that names the enum is again
  `.named("Tree")`, so a recursive type is a finite tree of types with a
  back-reference by name.
- **TLA+ value (decision 1).** A case with a payload is a record tagged with
  the case name: `[tag |-> "node", values |-> <<l, k, r>>]`, or
  `[tag |-> "node", left |-> l, key |-> k]` when the case labels every payload
  value. A case without a payload, in an enum that has payload cases, is the
  tag alone, `[tag |-> "leaf"]`, so that every value of the type is a record
  and TLC can compare any two. A case labels all its payload values or none,
  and no label is `tag`. An enum without payloads is unchanged: its cases are
  the strings or integers they are today.
- **`switch` (decision 5).** `CASE` on the tag, with a `LET` for each bound
  payload value: `CASE (t).tag = "leaf" -> 0 [] (t).tag = "node" -> (LET l ==
  (t).values[1] r == (t).values[3] IN ...)`. The arms are disjoint and Swift
  proves them exhaustive, so the `CASE` has no `OTHER`. A case may name
  several cases (`case .commit, .abort:`), one arm for each. See the PlusCal
  mapping.
- **Case patterns.** `if case P = v, c { return a }; return b`, `guard case P
  = v, c else { return b }; return a` and the expression `if case P = v, c { a
  } else { b }` read one case pattern, then Boolean conditions. A pattern
  binds (`let x`), ignores (`_`) or compares (`i`, `.prepared`: Swift's
  expression pattern, an equality test) each payload value. The test is a
  `switch` whose matching arm checks the comparisons and conditions and whose
  other arms are false; TLA+ writes it as the tag test, `(m).type = "phase2b"
  /\ (LET ins == (m).ins IN ins = i)`. A value read from the matched payload
  is a `switch` with the matching arm alone, evaluated only where the test
  holds. `Set(values.compactMap { m in if case ... { return a }; return nil })`
  is `{a : m \in {m \in values : test}}`; `values.contains { ... }` is `\E m
  \in values : test`. A `switch` case compares no payload value and has no
  `where`. `VariantPatternProbe` in
  `Tests/SwiftTLATests/Semantics/VariantPatternFixtures.swift` is the named
  case; `VariantPatternContractTests` checks it.
- **TypeOK (decision 2).** The set of all trees is infinite, so `TypeOK`
  checks a value of the enum with a predicate, never membership in a set:
  `RECURSIVE __SwiftTLATypeOKIsTree(_)`, one disjunct for each case, which
  checks the record's fields, then its tag, then each payload value.
- **Equality (decision 4).** Structural: Swift's synthesized `Hashable`,
  which the enum must declare. A hand-written `==` or `hash(into:)` is
  rejected as for any type in model state.
- **Finite bounds (decision 3).** A tree that steps build needs no bound: it
  is as large as the steps make it, and TLC explores what they reach. A
  starting value chosen from "any tree" has no finite domain; the compiler
  rejects it and asks for an explicit finite domain (a literal set or array of
  values). There is no size or depth bound feature.
- **No recursion through closures (decision 6),** as for helpers.
- **`String` payloads** are the author's Swift `String`; the machine converts
  at the case and at the `switch`, as it does for a record's `String` field.
- **Not yet supported:** a `switch` as a step's statement (write it in a
  helper), a case built from state values in a step (`.named(label:
  label(state.event))`: build it in a helper; a literal case is fine), a struct that contains itself through a collection
  (`struct Node { var children: [Node] }`) and a model parameter of an enum
  with payloads. A set of such an enum, or a dictionary keyed by one, holds the
  author's Swift values when its cases have distinct tags.

### Helper functions

A `static func` declared inside the `@TLAModel` declaration is a helper function
when `#spec` calls it, directly or through another helper:

```swift
@TLAModel
enum Warehouse {
    static func total<Element>(_ items: [Element], of value: (Element) -> Int) -> Int {
        items.reduce(0) { sum, item in sum + value(item) }
    }
    // ...
    Invariant("WithinCapacity") { total(state.shelves) { $0.count } <= 10 }
}
```

- **Body.** `let` declarations followed by one returned expression, or one
  expression. A helper does not mutate, loop or throw. Iteration uses the
  collection forms the language already has: `reduce`, `filter`, `map`,
  `contains(where:)` and `allSatisfy` on arrays, `filter` and the quantifiers on
  sets, or recursion (below). Swift's conditional `c ? a : b` is `IF c THEN a
  ELSE b`, and `Array(values.dropFirst())` and `Array(values.dropLast())` are
  the array without its first or last element (an empty array stays empty). A
  helper's arrays are Swift arrays: `values[0]` is the first element. A body
  outside these rules fails at the helper's declaration with a diagnostic that
  names the rule.
- **Recursion.** A helper may call itself, directly or through other helpers,
  as a TLA+ `RECURSIVE` operator may. As in TLA+, nothing proves that the
  recursion ends: the generated machine runs every call under the evaluation
  depth limit that all formal calls share (4,096), and a recursion that does
  not end stops with `recursionDepthExceeded`, as a reachable overflow is a
  checking failure and not a compile-time rejection. A recursive call that is
  the last thing the helper does runs as a loop, and the other calls keep their
  pending returns on the heap, so no recursion grows the Swift stack; each
  iteration counts toward the same limit. The result type is declared in the
  signature (`Helper function 'name' must declare its result type`). Recursion
  that is a sequence of steps stays a procedure, as in PlusCal.
- **No recursion through a closure.** A recursive helper takes no closure
  parameter, passes no helper of its cycle as a callback, and calls none inside
  a closure. The type checker specialises a helper for each callback, so such a
  recursion would ask for a new specialisation at every call, and a TLA+
  `RECURSIVE` operator takes no operator parameter. The diagnostic reads
  `Helper function 'name' recurses through a closure (name -> name): ...;
  native specialization exceeds the compiler limit when a helper calls itself
  through a callback, ...`.
- **Parameters.** A value parameter, or a closure that takes values and returns
  a value. A helper's parameter must not share a name with a state variable:
  TLA+ does not let a definition's parameter hide a variable.
- **Swift meaning.** The helper is an ordinary Swift function and keeps its Swift
  meaning. The type checker specialises it for each call's argument types and
  closures, and the generated machine runs one Swift function for each
  specialisation.
- **TLA+ meaning.** One definition. A value parameter is a parameter; a closure
  parameter is an operator parameter, as in `total(items, value(_)) == ...`.
  Each call passes a `LAMBDA` for a closure, or the name of a helper or of an
  operator parameter that it forwards. A helper with value parameters only is
  declared on the module's `RECURSIVE` line, as in `RECURSIVE total(_)`, so it
  may call itself. In an authored PlusCal file the definition belongs in the
  `define` block.
- **Type checking in Swift.** A call in `#spec` type-checks against an overload
  that the macro adds beside each called helper. The overload takes and returns
  typed model expressions. The model is compiled from the call's syntax, not by
  running that overload.
- **Scope.** A helper is visible inside its own `@TLAModel` declaration only: an
  attached macro sees only the declaration it is attached to.
- **Named cases.** kvsnap's `Util` module, whose `ReduceSet` is a definition
  with an operator parameter called with a `LAMBDA`, and the folds over arrays
  that the SwiftTLA engine models and libraries write out at each use.

### Folding sequences

Use `reduce` to combine elements from first to last. The closure takes the
accumulator first, as Swift's `Sequence.reduce` does. Use `foldRight` to
combine from last to first. Its closure takes the element first. For a
sequence field `state.values` containing `[1, 2, 3]`, these expressions in
`#spec` produce different results:

```swift
state.values.reduce(10) { result, item in result - item }    // 4
state.values.foldRight(10) { item, result in item - result } // -8
```

The left reduction computes `((10 - 1) - 2) - 3`. The right fold computes
`1 - (2 - (3 - 10))`. Either returns the starting value on empty input.
Plain Swift arrays in helpers use Swift's own left-to-right `reduce`.

The existing sequence call `Fold(values, startingWith: seed) { item, result in … }`
still folds from last to first. Use `values.foldRight(seed) { item, result in … }`
to keep its direction and closure argument order during migration. These
operations take sequences. Supply an explicit sequence when a calculation
depends on the order of values drawn from a set or dictionary.

For checked operations, the traversal order determines the first reached failure.
Checked addition from zero over `[Int.max, 1, -1]` fails at the second element
with operands `Int.max` and `1` under `reduce`. The same input under `foldRight`
first combines `-1` with zero, then `1` with that result, and returns `Int.max`.
A failing action leaves its pre-action snapshot intact.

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
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
macro PolicyModel() = #externalMacro(module: "PolicyModelPlugin", type: "PolicyModelPlugin.ModelMacro")
```

Attach `@PolicyModel` to the model. Inside `#spec`, call the helper by its Swift
name with typed expressions, for example
`state.admitted.set(AdmissionPolicy.permits(state.ready, state.locked))`.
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

## 9. Replacement and deletion map

Replacement work is incomplete until its obsolete callers and execution paths
are removed. The following conditions determine when removal is safe; file names
identify paths to replace, not permission to delete necessary semantics.

| Existing surface or path | Replacement | Removal condition |
| --- | --- | --- |
| `#spec` and explicit `Do` or `Algorithm` blocks | `@TLAModel` structs with `@Action` or `@Process` | Migrate the examples, validation models and tests. Preserve starts, complete snapshots, action labels, fairness, failures and exported behavior. Retire obsolete syntax tests along with the parser they exercise. |
| Parallel application authoring through `Variable` / raw `Action` declarations | Scoped typed authoring | Application callers migrated; formal boundary needs identified separately |
| Manual application record schemas, field tables, and formal conversions | Generated projections from supported Swift record declarations | Required record behavior and strict decoding covered |
| Repeated source-type resolution and type reconstruction | One resolved typed model | Both emitters consume the stored types |
| `IREvaluator` in Swift model checking | Exploration of generated transitions | Done for state and action enumeration: the in-process interpreter is removed. The evaluator remains only for compile-time closed expressions and formal export |
| Hand-maintained generated-model check lists and `.cfg` files | Derived scenario configuration | Generated declarations reproduce the checks and bindings |
| Repeated scenario bindings in implementation registries | Registration derived from DSL scenarios | All required scenarios discoverable without duplicate records |
| State counts used as a substitute for equivalence | Canonical graph and outcome comparison | Comparison and mismatch reporting operational; counts retained only as diagnostics |
| Routine formal import boilerplate in application authoring | Dependencies derived from supported operations | Renderer resolves the necessary standard modules |

Preserve the independently pinned upstream inventory and original source/config
files. Deriving corpus membership or oracle inputs from our implementation would
make missing support harder to detect.

Update [Vocabulary](Vocabulary.md), compiler documentation, and application
examples in the same migration. They must describe this architecture consistently
and must not retain a competing compiled-runtime checking contract.

## 10. Acceptance criteria

Every accepted surface example must have a compiling fixture. Every rejection
rule must have a focused diagnostic test. The implementation must satisfy these
observable contracts:

| ID | Required check |
| --- | --- |
| AC-01 | A false `Do` guard produces no successor, assignment, control transfer, or body-evaluation failure; a true guard preserves every enabled branch |
| AC-02 | Nested `Guard` reads values at its position, including earlier assignments, and filters only its candidate branch; blocked candidates commit no partial updates |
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
| AC-14 | Without an explicit symmetry declaration, members remain distinct; declarations never bypass checking-mode restrictions or permit an unsound reduction |
| AC-15 | No fairness is assumed by default; explicit fairness changes only the permitted behaviors for temporal analysis and is preserved in TLA+ export |
| AC-16 | Every scenario checks all declared properties without repeating a check list; an expected-failure override leaves other checks enabled |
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

## 11. Specification decisions

These decisions define the bounded authoring surface. Each extension still
needs exact signatures, semantics, and positive and negative acceptance cases;
implementers must not invent a second API or preserve accidental behavior.
Hosted equivalence is separate from settling the syntax and semantics.

| ID | Decision |
| --- | --- |
| B-01 | Settled: typed parameter-dependent domains and model-owned finite scenario bindings use the same resolved parameter identities and generated `Configuration`; `Each` and dictionary state use stable member IDs, not application objects. Runner limits stop validation and never constrain the model. The fixed `ModelCollection` authoring API is removed. Acceptance still requires source-aligned tests and hosted parity for applicable configurations |
| B-02 | Settled: name-bearing declarations use their specified immutable Swift binding or typed enum identity; `Algorithm("name")`, `Validation("name")`, `Symmetry("name", …)` and `FairnessProfile("name", excluding:)` register inline; a bare name after a registering `let` fails compilation. Declaring a named component also registers it. Inline control statements need no extra identity. Optional `label:` is presentation-only |
| B-03 | Settled: typed `.expect(property, .violated)` and `.expectDeadlock(.violated)` change scenario admission only; checking retains its default selections and typed result shapes |
| B-04 | Settled for this DSL surface: only the explicit bound-step, `Next`, process-member, and projected fairness forms above declare obligations; inner process steps have no independent handles. Explicit finite symmetry is opt-in for a registered, immutable binding; symmetry over a key type parameter is derived from the configuration. Only a safety-only TLC scenario may select either. Native checking remains unreduced. Unsupported scopes and reductions fail rather than silently changing meaning; independent parity evidence is still required |
| B-05 | Bounded current contract: ordinary supported Swift values and the typed operations above retain their types; immutable local expressions, bound `Macro` statements and helper functions (a `static func` of the model whose body is `let`s and one expression, recursive like a TLA+ `RECURSIVE` operator when its parameters are values; its Swift meaning runs in the generated machine and its TLA+ meaning is one definition with an operator parameter for each closure parameter and a `LAMBDA` at each call; named cases: kvsnap and the SwiftTLA libraries) are the supported reuse forms, not arbitrary Swift function bodies. Inference must resolve completely before emission; checked `Int` arithmetic and other specified evaluation failures must agree in generated Swift and TLA+, including failure identity and evaluation order. Reachable overflow is a checking failure, not a compile-time rejection. One-based DSL sequence indices apply. Additional value or helper forms require a named case and a new native/formal contract |
| B-06 | Settled for the present acceptance set: ordered assignments, procedures, recursion, typed configured populations, and bound generated-model `Instance` refinement share the one compiled model path. The concrete scenario determines the abstract instance configuration and typed mappings. Unspecified general composition is not inferred or routed through a second backend; add it only for a named upstream configuration |

The B-04 positive examples are bound `WeakFairness(anyOf: [initiate, pass])`
and safety-only `Validation {}.usingSymmetry(memberSymmetry)`; putting
`WeakFairness(Step.pass)` inside `Each` or selecting symmetry with a temporal
check fails. For B-05, a bound `Macro` call inside `Do` and a call of a helper
function are supported, while `let value = arbitrarySwiftFunction()` in `#spec`
fails at the call and a helper that loops, or recurses through a closure, fails at its declaration;
a helper that recurses through value parameters is supported, and a runaway recursion stops at the evaluation
depth limit. For B-06,
a bound generated `Instance(of: Model.self)` with a complete typed refinement
mapping is supported; omitting an abstract state member mapping fails generated
consumer compilation. These are acceptance examples, not automatic proof of
all upstream configurations.

For B-02, the authoring forms inside `#spec` are:

```swift
Algorithm.init(label: String? = nil, fairness: SequentialAlgorithmFairness = .none,
    @AlgorithmBuilder _ body: () -> [AlgorithmElement])
Algorithm.init(label: String? = nil, fairness: SequentialAlgorithmFairness = .none,
    @AlgorithmBuilder scoped body: (AlgorithmScope) -> [AlgorithmElement])
Validation(_ name: String, label: String? = nil,
    @ValidationBuilder _ bindings: () -> [ValidationBinding]) -> ValidationDeclaration
Validation(label: String? = nil,
    @ValidationBuilder _ bindings: () -> [ValidationBinding]) -> ValidationDeclaration
```

An inline call such as `Validation("exhaustive") {}` declares and registers
the scenario. For declarations that use an immutable `let` binding, the macro
supplies the name and registers the component. Prefer `Algorithm("algorithm") { Do(Step.start) { Stop() } }`
and `Validation("exhaustive") {}` when the component needs only a name.
`Algorithm { Do(Step.start) { Stop() } }` without a binding, and
`var exhaustive = Validation {}` with a mutable binding, fail at their source
locations. A named property takes its condition at declaration. `Each`, `Do`, `Loop`, and `While` remain inline statements;
`Procedure(ProcedureName.scan) { ... }` uses a typed enum case, not another
required Swift `let`. Existing formal-core constructors with explicit names
are not a parallel application-authoring style.

For B-03, the public modifiers `expect(_ property: some ModelProperty, _ expected: ValidationExpectation)`
and `expectDeadlock(_ expected: ValidationExpectation)` accept `.satisfied` or
`.violated`. All declared properties and deadlock are
selected by default. An expected unfinished stuck state is written as
`Validation("expectedStuck", label: "Expected stuck") {}.expectDeadlock(.violated)`;
the same check
remains enabled and must return a replayable deadlock witness. Normal completion
must satisfy the default deadlock check. An expectation for a disabled check,
such as `.checkingDeadlock(false).expectDeadlock(.violated)`, is invalid.

Safety violations carry finite traces; reachability success carries a finite
witness and exhaustive reachability failure is `unreachable` without a trace;
temporal violations may carry a lasso; deadlock violations carry a trace to an
unfinished stuck state. A decisive safety result leaves other selected checks
unevaluated, not satisfied. Incomplete exploration, unsupported checks, and
unavailable verdicts cannot satisfy an expectation. ScenarioExpectationTests
exercises the positive and negative deadlock cases and rejects missing,
incomplete, and unavailable evidence. This syntax decision does not credit
AC-09's separate native/TLC parity matrix.

An example outside the bounded decisions in section 11 remains candidate
syntax until its source and generated behavior have acceptance tests. The
architecture and explicit guard contract remain requirements throughout the
corpus migration.
