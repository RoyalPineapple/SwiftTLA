# SwiftTLA compiler invariants

The compiler resolves a Swift model into one program for native execution and formal export. The [pipeline overview](../../Documentation/Compiler.md) describes the passes. This document identifies the facts each pass must preserve, the failures that motivate specific checks and the conditions for removing those checks.

## Validation policy

**When two pieces of information must always agree, store their relationship in one place.** Give the relationship one owner. Derive lookup tables and output views from it. Keep independent evidence independent.

**Never discard a semantic decision a later pass will need to make again.** Preserve the selected declaration, operation, conversion or failure payload in the resolved program. A consumer chooses how to emit it. When an independent check recomputes an expected result, keep its inputs independent of the decision under test.

For every proposed check, ask whether a different representation could make the invalid combination impossible. Prefer required fields, scoped references and restricted constructors when all producers can use them. Validate external input where it enters the compiler. Check properties that depend on the complete program after specialization and properties that depend on live state at execution.

When changing a representation, migrate every consumer and remove redundant decisions in the same change. Preserve diagnostics for malformed source. Keep an independent check when it can detect a mistake shared by the producers. Record the valid case and the smallest change that must be rejected. The tests linked below are starting points for that review. The examples describe required behavior, including cases where coverage varies by model form.

## Ordered writes

An atomic turn evaluates writes in source order. The final state records the last value for each field. A failure records the ordered writes that preceded it.

```swift
x = 1
x = 1
y = x
x = y + delta
```

With x and y initially zero, the read on line 3 must select line 2. With delta equal to 1, the result is x = 2 and y = 1. With delta equal to Int.max, the addition fails with operands 1 and Int.max. The preceding writes are x = 1, x = 1, y = 1. The failed branch produces no successor.

A dictionary keyed by destination loses the first write. To detect a stale read separately, change only line 1 to assign 8. Both backends could share the same binding error, so derive the expected result directly from the source order. Retire supplementary write metadata only when the scheduled definitions retain this information through both outputs.

[Ordered write tests](../../Tests/SwiftTLATests/Semantics/OrderedWriteOutcomeTests.swift)

## Program publication

Type checking can finish before the concrete instances of a generic function are known. The [pipeline](Driver/Pipeline.swift) separates checked input, specialized storage and the sealed program accepted by emitters. Final validation covers references, declarations, binder scopes, initialization, domains and postconditions.

An in-range slot establishes that a declaration exists. Establishing ownership also requires its originating scope or a validated import mapping. Exercise the same ordinal in two scopes, a missing declaration, a foreign control destination and a valid polymorphic call. A lookup can be removed once every construction and rewrite path preserves the stronger reference.

[Program boundary tests](../../Tests/SwiftTLATests/Specialize/SpecializedProgramBoundaryTests.swift)

## Ordered selection

Keep each CASE condition paired with its result, require a first arm and store OTHER separately. A structural traversal visits every operand. Execution evaluates tests in order and selects only the first matching result. A single TLA+ CASE with overlapping guards can allow a different result, so preserve priority in formal emission.

With two true guards returning 7 and 19 followed by division by zero, the result must be 7. Swapping the values must change the result. Preserve the no-match outcome when all guards are false and OTHER is absent. Test deep rewrites before removing iterative traversal.

[Structured selection tests](../../Tests/SwiftTLATests/Semantics/StructuredCaseSemanticsTests.swift)

## State dependencies

A function can read state through a helper or domain guard. It can also ignore an argument that refers to state. Propagate state reads and parameter demand through recursive groups until the result is stable. Preserve both cases when replacing an analysis. Constant versus state dependency alone does not determine whether an action or temporal expression is valid in a given context.

[Operator dependency tests](../../Tests/SwiftTLATests/Backends/TLA/OperatorStateDependencyExportTests.swift)

## Generated Swift assumptions

Swift type-checks generated witness bodies in the author’s scope without executing them. A mismatched field type must fail compilation. Two Int fields can still be exchanged without a type error. Check the actual emitted projection against the authored declaration and use distinct values in the behavioral control. Retire a witness when its replacement rejects the same mismatch.

[Field identity tests](../../Tests/SwiftTLATests/TypeCheck/ExecutableFieldIdentityTests.swift)

## Initial state coverage

A preferred start can be one of several legal starts. Hidden control, procedure frames and semantic queues can distinguish snapshots with identical public fields. Verify the complete population requested by the caller, including initializer failures. Exchange two same-typed reads and omit a hidden slot in separate controls. For non-enumerable domains, distinguish membership from bulk enumeration.

[Initializer identity tests](../../Tests/SwiftTLATests/TypeCheck/InitializerFieldIdentityTests.swift)

## Branch outcomes

Two successful branches that yield the same complete snapshot retain two occurrences and permit one public commit. A difference in hidden control can produce distinct targets. A later evaluation failure can change public dispatch after a successful yield. Preserve branch observations through outcome selection and apply graph deduplication only at the graph boundary. Check that publication leaves untouched fields unchanged.

[Choice and failure tests](../../Tests/SwiftTLATests/Semantics/ChoiceEvaluationFailureTests.swift)

## Transition freshness

A prepared transition can have a valid source and destination even after its originating machine has advanced. Returning to an equal snapshot does not restore the validity of the earlier preparation. Check live identity, entry and location at publication. Exercise repeated helper calls with different continuations when changing the control representation.

[Process transition tests](../../Tests/SwiftTLATests/Semantics/TypedProcessTransitionTests.swift)

## Atomic publication

Prepare synchronized participants and validate delivery before publishing either update. If the second participant refuses, both snapshots must remain unchanged and no callback may fire. A receiver that reads the system during the first callback must see both updates. Single-use delivery prevents reuse but cannot establish receiver isolation or successful delivery.

[Paired machine tests](../../Tests/SwiftTLATests/Checker/PairedMachineCheckingTests.swift) · [Effect delivery tests](../../Tests/SwiftTLATests/Semantics/EffectCommitCapabilityTests.swift)

## Search coverage

Exact full-state completion depends on equality, all required starts, the retained population, traversal completion and the requested observations. In a chain 0 → 1 → 2 with constant hashes and distinct identities, exact search must reach 2. A projected search can exhaust its representatives while omitting a violating snapshot. Preserve the observed verdict separately from whether the expectation was met.

[Checking evidence](../../Documentation/CheckingEvidence.md) · [Report tests](../../Tests/SwiftTLATests/Checker/CheckReportTests.swift)

## Concrete replay

A₀ → B₁ → terminal A₂ projects to A → B → A. The final concrete state cannot repeat the first transition. Before reporting a repeatable public execution, validate the prefix, actions, full snapshots, closing edge and selected fairness conditions. Retain projected findings with their original scope when concrete replay is unavailable.

[Projected witness tests](../../Tests/SwiftTLATests/Checker/ViewWitnessReplayTests.swift)

## Cache identity

Two increments from Int.max − 1 overflow. The same action bytes applied twice from zero succeed. Bind reuse to the model, configuration, selected checks, starting population, comparison policy, dependencies, toolchain and schema. Change the initializer while keeping action text identical. Reject mismatched or damaged evidence and compare the fresh and reused outcomes on matching inputs.
