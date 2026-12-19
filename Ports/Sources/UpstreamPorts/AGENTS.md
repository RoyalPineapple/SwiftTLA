# Upstream example porting rules

Each file here ports one published TLA+ model to a Swift `@TLAModel` struct.
A port keeps the published model's state space and labeled transitions for its
declared finite configuration. Follow the [language design rules](../../../Documentation/ModelAuthoring.md#language-design-rules)
and the [root authoring rules](../../../AGENTS.md#one-way).

## Author a struct model

Read the pinned upstream `.tla` and `.cfg` first. Introduce the port with a brief
description of the published model.

Write the model as a plain Swift `@TLAModel` struct. A `let` without a value is
a configuration input, always given. A `static let` is a model constant. A
`private(set) var` is state. Use `#anyOf(values)` for a field with several
possible starts. A struct containing only constants, inputs and `@Assumption`
properties is an assumption module and has no machine.

[Token Ring](ewd426/TokenRing.swift) shows configuration-dependent initial
dictionaries, typed action domains and a fairness group.
[Sums Even](sums_even/SumsEven.swift) shows a stateless assumption module.

```swift
@TLAModel
struct Counter {
    @TLAName("Limit") let limit: Int
    @TLAName("n") private(set) var value = 0

    @Assumption var validLimit: Bool { limit >= 0 }

    @Fair @TLAName("Advance") @Action
    mutating func advance() throws {
        try #when(value < limit)
        value += 1
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { (0...limit).contains(value) }
    @TLAName("ReachesLimit") @Temporal var reachesLimit: TemporalProperty { .eventually(value == limit) }
}
```

Check each configuration in a test:

```swift
@Test func bounded() async throws {
    let report = try await #check(Counter.self, configuration: .init(limit: 3))
    #expect(report.outcome == .held)
}
```

## Typed authoring rules

- Use ordinary Swift structs, enums, arrays, sets and dictionaries for model
  values.
- Use a dictionary for indexed state. Express a total finite function domain
  for starting values with `#anyOf(Dictionary.all(from: keys, to: values))`.
- The checker runs the port's Swift as written, so a claim tests the state it
  has, not a domain built for each state: write `f \in [S -> T]` as
  `Set(f.keys) == s && s.allSatisfy { T.contains(f[$0]!) }`, never
  `Dictionary.all(from:to:).contains(f)` or `Set.all(subsetsOf:).contains(x)`.
- A closed set of string tags or control states is a `String` raw-value enum
  whose raw values are the published strings, so the exported values stay the
  same.
- Do not test what the Swift type already proves: drop `X.allCases.contains(x)`
  and `[false, true].contains(b)` from `TypeOK`-style claims, and keep the key
  tests.
- Write updates as Swift mutations: `d[k]! += 1`, `s.insert(e)`,
  `s.remove(e)`, `d[k]!.formUnion(t)`, `a.append(e)`, not TLA+ `EXCEPT` copies.
- Keep all model logic in the model declaration. A generated actor, test or
  demo view can send actions and render state. Do not reimplement guards or
  updates in these consumers.
- Do not expose string-keyed state or add new raw-map access.

## Translate actions and processes

Compare the Swift declarations with the published variables, `Init`, the action
boundaries in `Next`, and the checks the configuration selects.

- An independent step is an `@Action`.
- Ordered steps are one `@Process` (a `private static async throws` function,
  with no name string) that awaits `private` `@Step` methods. The compiler
  derives the control location. A value one step hands to a later step is a
  `let` in the process function or a step's return value; a repeated step is a
  plain Swift loop.
- A process family declares `@In(\Self.processes) id: Int` on the process and
  passes the ID as each step's first argument.
- A published guard is `try #when(condition)`. A published choice of a value is
  `let x = try #oneOf(values)`. `CHOOSE` is `#choose(from: values) { test }`.
- Fairness: `@Fair` or `@Fair(.strong)` on an action or a process family,
  `@Fair(.each)` for each choice of an action's arguments, `@Unfair @Step` for
  a step where a member may stop forever, a `@Fairness` group for a disjunction
  of actions.
- `ASSUME` is `@Assumption`; a TLC `CONSTRAINT` is `@Constraint`.
- Keep branch choices and failures inside their original atomic step.

## Names

- Prefer lower camel case for Swift bindings. Use `@TLAName` for upstream
  field names, configuration names, step labels, action names and claim names,
  as in `@TLAName("Next") @Action` and `@TLAName("TypeOK") @Invariant`. An action
  or claim without it is named by its method or property. Use
  `@TLAName(label: ...)` for display text.
- File names are PascalCase. Fixture names retain the upstream model name.

## Comparison with TLC

Comparison tool (the owner decides its home). The comparison of a port's
native graph with TLC on the published model lives in `Verification/`,
`Ports/Tools` and the `scripts/` it names. Running TLC needs the owner's
explicit authorization; see the [host safety rules](../../../AGENTS.md#host-safety).
Missing, unsupported, timed-out or truncated results do not establish
equivalence, and state counts alone do not either.
