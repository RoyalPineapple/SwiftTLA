# SwiftTLA compiler invariants

These passes support native generation. The [checked model](../CheckedModel) supplies resolved semantics to the [formal exporter](../TLAExport) and to native generation as each decision moves to the shared reader. The [pipeline overview](../../Documentation/Compiler.md) describes the passes. This document identifies the facts each pass must preserve, the failures that motivate specific checks and the conditions for removing those checks.

## Validation policy

**When two pieces of information must always agree, store their relationship in one place.** Give the relationship one owner. Derive lookup tables and output views from it. Keep independent evidence independent.

**Never discard a semantic decision a later pass will need to make again.** Preserve the selected declaration, operation, conversion or failure payload in the resolved program. A consumer chooses how to emit it. When an independent check recomputes an expected result, keep its inputs independent of the decision under test.

For every proposed check, ask whether a different representation could make the invalid combination impossible. Prefer required fields, scoped references and restricted constructors when all producers can use them. Validate external input where it enters the compiler. Check properties that depend on the complete program after specialization and properties that depend on live state at execution.

When changing a representation, migrate every consumer and remove redundant decisions in the same change. Preserve diagnostics for malformed source. Keep an independent check when it can detect a mistake shared by the producers. Record the valid case and the smallest change that must be rejected. The tests linked below are starting points for that review. The examples describe required behavior, including cases where coverage varies by model form.

## Ordered writes

An atomic step evaluates writes in source order. The final state records the last value for each field.

```swift
x = 1
x = 1
y = x
x = y + delta
```

With x and y initially zero, the read on line 3 must select line 2. With delta equal to 1, the result is x = 2 and y = 1. With delta equal to Int.max, the addition overflows: Swift traps, and the check reports the step and the state it started from.

A dictionary keyed by destination loses the first write. To detect a stale read separately, change only line 1 to assign 8. Derive the expected result directly from the source order.

[Ordered write tests](../../Tests/SwiftTLATests/Semantics/OrderedWriteOutcomeTests.swift)

## Program publication

Type checking can finish before the concrete instances of a generic function are known. The [pipeline](Driver/Pipeline.swift) separates checked input, specialized storage and the sealed program accepted by emitters. Final validation covers references, declarations, binder scopes, initialization and domains.

An in-range slot establishes that a declaration exists. Establishing ownership also requires its originating scope or a validated import mapping. Exercise the same ordinal in two scopes, a missing declaration, a foreign control destination and a valid polymorphic call. A lookup can be removed once every construction and rewrite path preserves the stronger reference.

[Program boundary tests](../../Tests/SwiftTLATests/Specialize/SpecializedProgramBoundaryTests.swift)

## Ordered selection

Keep each CASE condition paired with its result, require a first arm and store OTHER separately. A structural traversal visits every operand. Execution evaluates tests in order and selects only the first matching result. A single TLA+ CASE with overlapping guards can allow a different result, so preserve priority in formal emission.

With two true guards returning 7 and 19 followed by division by zero, the result must be 7. Swapping the values must change the result. Preserve the no-match outcome when all guards are false and OTHER is absent. Test deep rewrites before removing iterative traversal.

[Structured selection tests](../../Tests/SwiftTLATests/Semantics/StructuredCaseSemanticsTests.swift)

## State dependencies

A function can read state through a helper or domain guard. It can also ignore an argument that refers to state. Propagate state reads and parameter demand through recursive groups until the result is stable. Preserve both cases when replacing an analysis. Constant versus state dependency alone does not determine whether an action or temporal expression is valid in a given context.

For authored invariant and reachability getters resolved by Gate, use the checked model's claim dependencies, including their transitive enabled input dependencies. An unresolved getter still has a native expression for dependency analysis. An assertion in an `@Action` requires an executable lowered expression. One in a process turn calls the generated asserting copy of the author's step.

[Operator dependency tests](../../Tests/SwiftTLATests/Backends/TLA/OperatorStateDependencyExportTests.swift)

## Initial state coverage

A preferred start can be one of several legal starts. Hidden control and queues can distinguish snapshots with identical public fields. Verify the complete population requested by the caller. Exchange two same-typed reads and omit a hidden slot in separate controls. For non-enumerable domains, distinguish membership from bulk enumeration.

[Initializer identity tests](../../Tests/SwiftTLATests/TypeCheck/InitializerFieldIdentityTests.swift)

## Branch outcomes

Two successful branches that yield the same complete snapshot retain two occurrences and permit one public commit. A difference in hidden control can produce distinct targets. Keep each successful binding in exploration order, including repeated transitions. Intern each state once. Compare the raw row with the distinct application successors and check that each raw occurrence replays at its own position. Check that publication leaves untouched fields unchanged.

Strict send compares both the complete snapshot and the reply. Continue after the second distinct success because a later binding can still fail. The first evaluation fault stops the producer before any further choice, and no provisional success can commit. A refusal skips only its own binding.

[Alternative traversal tests](../../Tests/SwiftTLATests/Checker/AlternativeTraversalTests.swift)
