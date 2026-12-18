# Upstream example porting rules

This directory is a parity corpus. Each port must preserve the published model's
state space and labeled transition relation for its declared finite configuration.
Follow the [language design rules](../../../Documentation/ModelAuthoring.md#language-design-rules)
when deciding how to express the same behavior in Swift.

## Author a struct model

Read the pinned upstream `.tla` and `.cfg` first. Introduce the port with a brief
description of the published model and a link to its inventory revision.

Write new and migrated models as plain Swift `@TLAModel` structs. A stored
instance `let` declares a configuration input. A `static let` declares a model
constant. A stored `var` declares state, and a computed property can derive a
value from the current inputs and state. Set each starting value on its field
or in an initializer that stores its configuration inputs. Use `oneOf(values)`
for a field with several possible starts.

The compiler derives `State`, `Configuration`, `Action`, and `Machine` from the
model. Callers use the generated machine. Keep named run values in a peer
checks namespace and pass the same scenario to native checking and export.
A struct containing only constants, inputs and `@Assumption` properties is
an assumption module and has no machine.

Every published model and assumption module uses the struct frontend.
`PublishedPortCompilerTests.portAuthoringSurface` checks this against the
registered declarations. When a published construct needs compiler
support, identify the exact unsupported source and keep the case open until
the implementation and comparisons establish the published behavior.

[Token Ring](ewd426/TokenRing.swift) shows configuration-dependent initial
dictionaries, typed action domains and a fairness group.
[Sums Even](sums_even/SumsEven.swift) shows a stateless assumption module.
[SumSequence](LoopInvariance/SumSequence.swift) shows a process with one awaited turn.
[Bakery](Bakery/Bakery.swift) shows a process family with invariant-selected starts.
[Barriers](barriers/Barriers.swift) keeps its published program counter in a dictionary of finite Swift enum values.

```swift
@TLAModel
struct Counter {
    @TLAName("Limit") let limit: Int
    @TLAName("n") var value = 0

    @Assumption var validLimit: Bool { limit >= 0 }

    @Fair @TLAName("Advance") @Action
    mutating func advance() throws {
        try require(value < limit)
        value += 1
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { (0...limit).contains(value) }
    @TLAName("ReachesLimit") @Temporal var reachesLimit: TemporalProperty { .eventually(value == limit) }
}

let bounded = Counter.Machine.ValidationScenario.run(
    "Bounded", configuration: .init(limit: 3), checking: [.TypeOK, .ReachesLimit], deadlock: nil)
```

## Typed authoring rules

- Use model-owned finite domains and typed scenario bindings.
- Use ordinary Swift structs, enums, arrays, and sets for model values.
- Generate formal projections from the resolved types instead of declaring parallel record schemas.
- Use a dictionary for indexed state. Express a total finite function domain
  with `Dictionary.all(from: keys, to: values)`.
- Use typed field and indexed assignments for supported writable locations.
- Use the finite enum defaults when the domain is all cases in declaration order and the first case is the default. Keep a custom value or order explicit.
- Keep scenario construction in the peer checks namespace. Give the registry ready-to-run scenarios and keep local factories private.
- Preserve resolved types, declaration identities, and source locations until backend emission.
- Keep formal string names behind validated variables, fields, and domains.
  Do not expose string-keyed state or add new raw-map access.
- Keep all model logic in the model declaration.
  A generated actor, observable, test, or demo view can dispatch actions and render state.
  Do not reimplement transition guards or updates in these consumers.

## Translate actions and control

Compare the Swift declarations with the published variables, `Init`, action
boundaries in `Next`, and the checks selected by the configuration. For a
PlusCal source, start from its published translation. Preserve the process
identities, atomic labels, control locations, termination steps and fairness.

Use `@Action` for independent steps. A single repeated step with no program
counter maps directly to one action. Use an async `@Process` for supported
control flow between labeled turns. Each `await` names a `@Step` method and
the compiler derives the control location and the continuation. Apply
`@TLAName` to the step method to preserve its formal action label. For a
process family, declare `@In(\Self.processes) id: Int` on the process and pass the ID
as the turn's first argument.

A turn returning `Progress<Void>` commits its updates on `.pending` and
`.completed()`. A pending turn stays at its current label. A completed turn
advances the process. A turn that supplies a value can use `Progress<Value>`.
Check that the value survives intervening turns by other process members.
[Bakery's turn methods](Bakery/Bakery.swift#L53-L133) use process-indexed
`@Control` fields to retain the selected maximum and peer. Represent control
that the process syntax cannot yet express with explicit `@Control` state and
`@Action` methods when that preserves the published steps. Keep any outstanding
process migration and its parity checks visible.

| Published form | Struct authoring |
|---|---|
| Shared or process-local state | Stored properties, with per-process values indexed by process ID and internal storage marked `@Control` |
| Process or action argument | `@In(\Self.processes)` on the process or independent action parameter |
| Labeled step | `@TLAName("Label")` on an awaited turn or on an independent `@Action` step |
| PlusCal `await P` | `require(P)` inside a turn or action |
| `x := e` | `x = e` or the appropriate Swift collection mutation |
| `if` | Swift `if` or `switch` |
| `either` | Choose a branch with `oneOf` and execute its guarded body |
| `with x \in S` | `let x = oneOf(values)` inside the action |
| `SUBSET S` | `Set.all(subsetsOf: values)` |
| Finite `Seq(S)` | `Array.all(of: values, counts: 0...limit)` when the published domain is bounded |
| Sequence index and length | Swift's zero-based subscript and `sequence.count` |
| Control location queries | `position[id] == .turnName` for a process family, `position == .finished` for one process, or compare the explicit `@Control` location |
| Inductive starts | `@SwiftTLAMacros.Initial` on the selected `@Invariant`, with domains for every initial field |
| Fairness per action argument | `@Fair(.each) @Action` or `@Fair(.strong, .each) @Action` |
| Fairness for a disjunction of actions | `@Fairness` with `.weak(anyOf: [.take, .release])` or `.strong(anyOf: ...)` |
| Weak fairness per process | `@Fair @Process("Bakery")` for a process family; `@Unfair @Step` on a step where a member may stop forever |
| TLA+ `ASSUME` / TLC `CONSTRAINT` | `@Assumption` / `@Constraint` Boolean properties |
| Safety or liveness claim | `@Invariant` or `@Temporal`, named by the property; `@TLAName("Name")` for another formal name |

Keep branch choices and failures inside their original atomic action or turn.
Match skip, loop and termination edges to the published translation. The
generated machine commits successful updates together.

## Compilation and validation

The resolved typed model supplies generated native Swift and formal exports.
Application execution and native checking share the generated transitions.
`makeMachine()` evaluates generated initial state code without runtime compilation or an interpreter fallback.

For each port:

1. Read the pinned family inventory in `Verification/UpstreamExamples/inventory.json`.
2. Preserve every applicable upstream module, variant, configuration, property, and expected outcome.
3. Declare typed validation scenarios in the model’s peer checks namespace.
4. Derive implementation registration from those scenarios, not from duplicate scenario bindings.
5. Run focused local diagnostics only through `scripts/local-validation.sh`, as specified by the repository safety rules.
6. Compare complete native initial states and labeled graphs against independently pinned upstream inputs through hosted TLC.
7. Compare all declared property outcomes, including deadlocks, termination, fairness, and temporal properties.
8. Retain actionable counterexample traces and all differences.
9. Remove replaced application APIs, manual schemas, and stale generated evidence.

Expected failures change the validation verdict, not model behavior or check selection.
Missing, unsupported, timed-out, malformed, or truncated results do not establish equivalence.
State counts alone do not establish equivalence.
Hosted checks remain the admission authority for the exact pushed SHA.
Use the repository's guarded routes for local diagnostic builds, tests, and
generated-TLC comparisons. See the [host safety rules](../../../AGENTS.md#host-safety).

## Names and source mapping

- Prefer lower camel case for Swift bindings. Use `@TLAName` for upstream field
  names, configuration names, turn labels, action names and claim names, as in
  `@TLAName("Next") @Action` and `@TLAName("TypeOK") @Invariant`. An action or claim
  without it is named by its method or property. Use `@TLAName(label: ...)` for
  display text.
- Use `@TLAModel(named: "PublishedModule")` when the formal module name differs
  from the Swift type name.
- Keep upstream variable names, module names, action labels, and invariant
  names unless the lowerer necessarily creates internal labels.
- File names are PascalCase. Fixture names retain the upstream model name.
- Record the upstream module and configuration in `Verification/FiniteGraph/cases.json`.
- A failure must report the next useful fact: the declaration, action,
  invariant, bound expression, or graph edge that differs.
