# Generated machine surface

`@TLAModel` compiles the inline specification at build time and generates a
typed Swift state machine. Its initialization, guards, and transitions execute
ordinary Swift without runtime specification compilation or interpretation.
Use a case-less enum with a static `TLASpec` declaration to generate a
nested `Machine`.

## Generated types

Each generated machine exposes these `Sendable` value types:

- `State`: the authored Swift value with its declared fields.
- `Snapshot`: the complete execution state, including compiler-owned control.
- `Action`: a typed action identity and typed parameters.
- `Property`: a model-owned identity for each invariant, reachability goal, temporal property, and refinement.

The generated state keeps the authored collection types, including Swift
`Set`, `Array` and `Dictionary` and the modeled `FormalSet`,
`FormalDictionary` and `ZeroBasedSequence`. `FormalSet` members and
`FormalDictionary` keys use formal identity. `ZeroBasedSequence` uses
contiguous offsets from zero. Pairs and records use generated immutable
structs, and finite unions use generated enums.
[Collection and indexing guide](../../../Documentation/DSLDesign.md)

In `#spec`, `Do(Action.advance)` names a payload-free action. For an action
with a payload, `Do(Action.Label.acknowledged, over: IntRange(1, through: 4))`
names the action family and binds its payload domain. In application code,
`send(.acknowledged(request: 1))` selects one concrete action with its payload.
[Draft Save model](../../../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)

## Direct generated-machine execution

`Machine.makeMachine()` selects the preferred start or requires a unique legal
start. Pass a typed `State` to `Machine.makeMachine(_:)` to select a legal start.

`send(_:)` applies one typed action. `isEnabled(_:)` reports whether one action
is permitted in the current state. Both methods can throw. `state` exposes the
current authored value. `snapshot` includes hidden control used during execution.

Algorithms with a terminal step can omit `Terminating` from the authored
`Action` enum. SwiftTLA adds the case if needed. Include it when listing every
case in a Swift switch. It also appears in `allCases` on a `CaseIterable` action
enum. When the machine finishes, sending the terminal action leaves its
snapshot unchanged.

SwiftUI stores the generated machine directly in `@State`. A successful
`send(_:)` replaces the complete value with its next state.

## Generated actor

`Actor` owns one generated machine. It
serializes `send(_:)` and exposes the same typed state and actions.

```swift
let actor = try BoundedCounter.Machine.Actor()
try await actor.send(.advance)
let seeded = try BoundedCounter.Machine.Actor(.init(value: 0))

let actorState = await actor.state
let seededState = await seeded.state
assert(actorState.value == 1)
assert(seededState.value == 0)
```

The typed initializer selects one unique state from the source model's declared
initial states. [Actor access client](../../../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/ActorAccess.swift)

`initialOutcomes()` retains successful initial states and reached model failures.
An attempt to enumerate mathematical `Int` or `Seq(S)` with a nonempty element set throws a capability error.
Powersets, integer ranges and function spaces also throw when their collection count exceeds native representation limits.
Call-depth exhaustion and missing checking contexts propagate too.
This does not mean that a model branch failed.
Logical out-of-domain function calls remain reached model failures.
An assumption-only model without parameters has one empty initial state.
An empty set of initial states represents a different outcome.
When domain membership does not require enumeration, you can supply a typed initial state to `makeMachine(_:)`.

## Ordered sequence expressions

In `#spec`, `state.values.reduce(seed) { result, item in … }` visits elements
from first to last. Use `state.values.foldRight(seed) { item, result in … }`
to visit from last to first. Both return the seed for an empty sequence.
Replace older sequence calls to `Fold(state.values, startingWith: seed)` with
`state.values.foldRight(seed)`, keeping the closure and its argument order.

## Property checks

`violatedInvariants(atLevel:)` reports the `Property` values of false invariants without changing
state. Pass the behavior length (1 for an initial state, plus one per transition) so
invariants using `scope.checkingLevel` agree with native checking. `assumptionsHold()` checks assumptions. State constraints select states
for exploration. They do not change application transitions or action enabledness.
Invariant checks include excluded initial states and successor candidates.

Native result dictionaries use `Model.Property` keys, not strings.
Scenario expectations use the same property type.
A property from another model cannot identify a result in this model.
`formalPropertyNames` maps property identities to names at the export or reporting boundary.

`checkReport` gives the graph search's ending in `outcome` and the selected
requirements' verdicts in `propertyResults`, `deadlockResult`, `postconditionResult`
and `publicActions`. A violated property can match an expected violation.
An exhausted search can still have a failed public action expectation.
Use `coverage.oneLineSummary` to present the observation and stopping reason.

A safety counterexample records the actions and complete snapshots that the
checker reached. Read its initial snapshot separately when you display
the recorded transitions.

```swift
let transitions = witness.transitions
if let initial = transitions.initialSnapshot {
    print("Start", initial)
}
for step in transitions {
    print(step.id, String(describing: step.action), step.before, step.after)
}
```

Indices are local to the witness, so equal action and snapshot pairs still
have distinct positions. Each transition can also carry its observed branch
location and recorded yields.

`String(reflecting: witness)` gives a short, human-readable summary whose
wording may change. Use `witness.admission` for the recorded arrival and
`witness.transitions` for typed actions and snapshots. The external client
checks both the summary and the typed action sequence for the same stale
acknowledgment. [Draft Save client test](../../../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)

```swift
let debugSummary = String(reflecting: witness)
#expect(debugSummary.hasPrefix("Safety counterexample (transitions=4, snapshots=5, violations=1, arrival="))
let transitions = witness.transitions
#expect(transitions.map(\.action) == [.edit, .save, .edit, .acknowledged(request: 1)])
```

Both replay operations start at the recorded configuration and complete snapshot.

| Call | What it exercises | If the recorded action has distinct successors |
| --- | --- | --- |
| `try start.replay(witness)` | Selects the recorded action and complete successor snapshot from the machine's transitions. | Can follow the recorded successor. |
| `try witness.replay(from: start)` | Calls public `send` at each step and compares complete snapshots. A successful replay reports `dispatch == .publicSend`. | Reports the first ambiguous step. |

In the checked example, the public fields are equal across the first step
while hidden control changes. At step 2, the graph replay reaches the
recorded `.choose` successor and public replay rejects the ambiguous send.
[Both replay outcomes in one test](../../../Tests/SwiftTLATests/CounterexampleTransitionsTests.swift)
Authored locations carry a portable `fileID` and UTF-8 coordinates. The
`file` property supplies the separate local mapping.

The [Draft Save walkthrough](../../../Documentation/DraftSaveWalkthrough.md)
finds a stale acknowledgment and repeats the check after the repair.
Its [typed interface guide](../../../Documentation/GeneratedMachines.md#browse-the-draft-save-surface)
connects the action payload, effect receiver, generated actor and checked rule
to the client and app.

Read `searchIdentity` before interpreting a result. A VIEW check covers its
retained representatives and applicable constraint boundaries. A scenario
can supply both an authored `selectedViewName` and the formal
`selectedViewOperator`. The report retains those names on state-limit and
safety stops when they are available.

`startingSnapshots` are the supplied candidates before exclusions and VIEW
deduplication. `context.startingSelection` identifies candidates sampled
from an initial domain. `context.traversal` records counts through the
stopping point, including constraint-rejected occurrences. Missing counts
and missing state-constraint declaration metadata appear as `nil`.
`context.traversalFairness` contains the scopes that reached the traversal.
`context.fairnessResolution` distinguishes successful resolution from
unavailable fairness and initial-and-next behavior.

`simulationReport(using:)` records its trace and depth budgets, the number
of walks completed, and exclusions observed during those walks and initial
admission. Configured VIEW names describe the scenario's graph setting.
Random walks use concrete snapshots. An inconclusive sample leaves unvisited
behaviors undetermined.

## Model-owned validation scenarios

A peer declaration gives a configuration and its selected properties a Swift name.
For example, the clock exposes its safety run as a static value:

```swift
enum ClockChecks {
    static let clockSafety = ClockModel.Machine.ValidationScenario.run(
        "clockSafety", checking: [.validTime])
}
```

Pass `ClockChecks.clockSafety` to native checking and to
`compiledClock.render(validation:)`. Each run provides `initialMachines()` and
`explore(maximumStates:)`. The generated machine owns its property cases.
Use `expectingViolations:` when a selected property should fail, `deadlock: nil`
to disable the deadlock check, and `deadlock: .violated` to require a deadlock.

The generated `checking` value has type `ModelChecks<Property>`.
Native exploration and formal export consume this same selection.
Unselected predicates do not run. Selection does not change application transitions
or truncate the reachable graph.

Scenarios default to `.behavior(.specification)`, which includes the declared fairness.
`.behavior(.initialAndNext)` selects the same initial states and transitions without
specification fairness. Export uses `INIT Init` and `NEXT Next` for this choice.
The generated `behavior` value has type `ModelBehavior`.
Native temporal checking and export consume this same value.
The graph remains complete, but liveness and refinement outcomes can differ.
Evidence records the behavior choice without claiming validation of omitted specification fairness.

Scalar scenario bindings retain parameter identities and checked value types.
Missing, duplicate, and foreign bindings fail explicitly. Collection bindings
and refinement expectations remain unfinished.

The native checker uses the generated machine and its selected checks. It does
not invoke TLC or the repository parity tools. Expected failures change the
expected verdict, not the model or selected checks. See the
[independent validation pipeline](../../../Documentation/FiniteGraphComparison.md)
for external agreement evidence.

## Positive reachability

`Reachable("AtLimit") { value == limit }` declares a positive goal beside the
algorithm. The predicate and its resolved bindings remain positive through
native generation. `matchedReachabilityProperties()` reports matching goals
in the current execution state.

`ReachabilityGraph.reachabilityResults` contains a result for every selected goal.
The default selection includes every declared goal.
`.reached(snapshot)` identifies a witness. `trace(to:)` returns its complete
execution trace. `.unreachable` requires complete exploration without a match.
A state limit throws instead of producing an unreachable result. A match does
not stop graph capture or suppress safety checks.

Reachability checks include excluded candidates, as TLC invariant checks do.
A witness can end outside the constrained graph. Its state and trace remain
available without adding that state to the graph.

TLA+ export negates the predicate only at the final rendering boundary and
retains metadata that identifies the positive claim. The adapter that interprets
TLC counterexamples belongs to validation infrastructure, not the generated
machine.
