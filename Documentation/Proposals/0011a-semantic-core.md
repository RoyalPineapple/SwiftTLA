# 0011a · Semantic core

[Delivery plan and scoreboard](0011-delivery.md)

**Implementing · Working draft** · [Parent proposal](0011-language-and-checking-integrity.md)

The working idea is to give each semantic decision one owner. Before adding a validation pass, ask whether the producer could make the invalid combination impossible to construct. Before dropping information, check whether a later pass would have to infer it again. Try the existing representation first.

## What changes for a model author?

Keep writing ordinary assignments. A failed action should identify the operation and the earlier writes on its actual path, even if a later assignment would overwrite them. An inconsistent generated binding should fail compilation before the application runs. PR 504 covers selected field operations and direct initializer copies. Computed initializers and general process families still need work.

- **Occurrence** means one appearance in the authored program. Two identical assignments at different positions are distinct. A rewrite may copy one occurrence into several paths.
- **Binder** names a locally computed value. Two writes to the same field can have different binders. Renaming a compiler temporary preserves its meaning.
- **Arm** identifies one alternative of a particular fork. A failure before a choice belongs to the shared prefix. It has no chosen arm.
- **Seal** is the checked construction boundary where a specialized program becomes eligible for emission. It establishes the invariants checked there. It cannot certify what an emitter subsequently writes.

## A write is different from a commit

Consider an action with an integer parameter named `delta`.

```swift
x = 1
x = 1
y = x
x = y + delta
```

With a delta of 1 the final values are 2 and 1. The read on line three must use the second write even though the first produced the same number. With `Int.max` the last addition overflows. The preceding writes are x, x, y. The failed branch publishes no successor.

Carry the distinction between a local binding and a write on the existing scheduled definition. The write identifies its target and the selected arm for failure reporting. A tuple temporary remains a local. Preserve authored provenance across cloned branches. A generated binder identifies a binding within its scope. It cannot authorize a destination or stand in for the authored occurrence.

Test both scheduling routes. Substitute the stale first binder and require rejection. Change the first target to z and overwrite z later. Equal final values can hide different histories. Rename generated binders alone and require the same canonical identity. Finally, corrupt just the terminal destination while retaining the correct history. The independent commit check should still catch it.

## Four models to keep the design honest

| Model | Question |
|---|---|
| HourClock | Can we represent twelve starts and the wrap without an artificial terminal action? |
| Dining Philosophers | At one seat, does a pending turn commit the offer before advancing on the next turn? |
| Bakery | At e3 with one process and maximum ticket 1, start with an empty unchecked set, choosing true, number 0 and next 1. Maximum seen 0 permits ticket 1. Maximum seen 1 must leave ticket 0 pending. Can the current position carry this distinction on entry? |
| Accessory Reset | Can a replay preserve the selected delivery order and complete snapshots? An intervening power-on changes the experiment. Refusing an atomic send must leave both participants and queues unchanged. |

## Stage boundaries

[PR 504's pipeline](../../Sources/SwiftTLACompiler/Driver/Pipeline.swift) already uses distinct stage types. Keep `IRProgram` as the sealed result. Adding `IRProgram<Sealed>` as well would give the same boundary two spellings. The proposal is to check the following contracts where values cross each boundary.

| Producer → output | Check before the next consumer |
|---|---|
| Parse and desugar → source model | Supported syntax, declaration ownership and legal placements. Preserve source ranges through expansion. |
| Link and lower → `LoweredModule` | Owner and scope of each reference, fresh binders, capture order, write roles and legal targets. |
| Type check → `CheckedIR` | Result and operand types, arity, conversion routes and shape of each selected operation. |
| Specialize → `IRProgram.Storage` | Substitutions preserve binding identity and capture roles. Each concrete call resolves to the intended signature. |
| Seal → `IRProgram` | Validate catalogs, references, initialization dependencies, domains and postconditions together. Only this stage goes to emitters. |

These checks always run, in Debug and Release. A failed check stops compilation, normally with a compiler error. None of them is an assertion that an optimized build can remove.

Stage types prevent calling a consumer too early. The producer still has to check whether a particular ID belongs to this program. Use a negative fixture at each boundary. For example, replace one argument with an in-range ID owned by a sibling scope. Report the first failing boundary.

## Is the structural walk worth keeping?

**Keep iterative depth handling. Stop expanding the handwritten framework pending a comparison.** At the reviewed PR revision, three structural traversal files added 283 lines relative to main at `57a39257`. The [driver](../../Sources/SwiftTLACompiler/IR/IRStructuralTraversal.swift) serves two node families, actions and authored PlusCal statements. The [deep action test](../../Tests/SwiftTLATests/Specialize/ProgramStructuralOccurrenceTests.swift) checks 1,025 visits and 1,024 surviving binders. Those numbers justify a stack-safe path. They do not establish that the generic implementation saves code or time.

In read mode the driver skips reconstruction but still receives child arrays and reconstruction closures. Measure whether those allocations survive optimization. The PR supplies no matched timing here for structural read versus rewrite. Graph exploration benchmarks measure a different operation.

The [Linux crash](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/49953410655/job/153970670833) occurred on a tiny invalid comparison. The error edge of the throwing walk failed to propagate the diagnostic. [The repair](https://github.com/RoyalPineapple/SwiftTLA/commit/f772f027c5cb87959d57fc3cd3c146288699170c) moved node handling into a rethrowing method. The [next Linux run](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50004579705/job/154138847299) passed that test and failed two other tests. A local reduction exists. Publishing a standalone reproducer with compiler versions, invocation and expected diagnostic, then linking an upstream Swift issue, remains open. The crash exposes error-path risk. It supplies no speed measurement.

**Experiment.** Describe child roles, order and scope changes once per node. Generate direct read iteration and typed reconstruction from that description. Keep implementation-specific semantics such as short-circuit evaluation out of structural iteration. Compare against the current driver on shallow, wide, 1,024-deep and throwing cases in Debug and Release. Measure wall time, allocations and how many handwritten sites change for a binary operation. Require unchanged visitation, scope and errors. Adopt a generator only if its schema replaces existing descriptions and reduces maintenance. Otherwise keep a direct implementation with one shape owner.

## Diagnostics and test boundary

Generate small deterministic IR dumps in tests before and after each relevant pass. Use stable local names while preserving repeated references, declaring scope, field identity, arm, operand order and commit destinations. Compare those dumps with hand-reviewed expectations. For the example above the third write must refer to the second binder. Prefer this check over a substring of a rendered LET. Keep exact output tests for promised spelling and independent Swift and TLC execution for emitter errors. [974a1b11](https://github.com/RoyalPineapple/SwiftTLA/commit/974a1b11e8b38cf1bf142bf735104b9ccd4b1218) illustrates the distinction between a diagnostic assertion and a configured arithmetic export.

For errors a user can fix, diagnose the authored expression and suggest a correction. Reserve generated field witnesses for checking generator assumptions. Compare clean and incremental builds with and without those witnesses for 1, 4 and 16 actions and increasing write counts. Record type-checking time, peak memory and the first diagnostic location. An expansion-only error in `_NativeFieldScope` fails the authoring test. Keep independent wrong-field controls before removing any marker.

## Retirement register

Snapshot of [PR 504](https://github.com/RoyalPineapple/SwiftTLA/pull/504) at `974a1b11`. Implemented means code exists for the described slice. Partial means an identified path remains. Open means the required evidence or design is missing. **0 of 14 closed** under the [acceptance gates](0011-gates.md).

| ID and owner | Status | What changed or remains |
|---|---|---|
| [R01 · IR](../../Sources/SwiftTLACompiler/IR/IRExpr+Operators.swift) | Implemented | Scheduled writes carry target and failure arm. Confirm both emitters consume them without duplicate classification. |
| [R02 · Driver](../../Sources/SwiftTLACompiler/Driver/Pipeline.swift) | Implemented | Checked inputs and specialized storage pass through one seal. Qualify rejected malformed inputs. |
| [R03 · CASE](../../Sources/SwiftTLACompiler/IR/IRExpr.swift) | Implemented | Arms keep conditions and values together. Confirm first-match and missing OTHER behavior on both outputs. |
| [R04 · Expression demand](../../Sources/SwiftTLACompiler/IR/StateLevelDependencies.swift) | Partial | Shared demand analysis exists. Qualify nested calls and distinguish structural visits from reached operands. |
| [R05 · Scheduling](../../Sources/SwiftTLACompiler/Lower/Lowerer.swift) | Partial | Lowering assigns fork identity. Check cloned paths, direct copies and identity under renaming. |
| [R06 · Entry](../../Sources/SwiftTLACompiler/Driver/NativeInitializerReads.swift) | Partial | Direct copies have controls. General computed operands and complete start selection remain. |
| [R07 · Source identity](../../Sources/SwiftTLACompiler/Frontend/FieldIdentitySource.swift) | Partial | Check origin across linking, shadowing and specialization, including same-typed foreign owners. |
| [R08 · Native output](../../Sources/SwiftTLACompiler/Driver/NativeFieldIdentityPlan.swift) | Partial | Selected field checks exist. Qualify conversions and remove redundant markers only with equivalent controls. |
| [R09 · Process](../../Sources/SwiftTLACompiler/Driver/NativeProcessTransitionPlan.swift) | Partial | The synchronous single-process pilot leaves pending turns, repeated calls and families open. [The process emitter](../../Sources/SwiftTLACompiler/Backends/Swift/SwiftEmitter+ProcessTransition.swift) still recognizes the entry guard by child count and position. The transition plan should carry that identity. |
| [R10 · Composition](../../Sources/SwiftTLACompiler/Driver/PairedModelSurface.swift) | Partial | Check participant identity, queue roles and publication on refusal across every route. |
| [R11 · Formal output](../../Sources/SwiftTLACompiler/Backends/TLA/TLAEmitter.swift) | Partial | Shared prefixes supply formal failures. Check scoped operands and independently mutated output. |
| [R12 · Checking](../../Sources/SwiftTLA/Checker/CheckReport.swift) | Partial | Typed completion exists. Verify every consumer distinguishes scope, comparison and expectations. |
| [R13 · Build](0011-language-and-checking-integrity.md#build-experiment) | Open | Establish complete inputs, cache invalidation and fresh-run agreement on the candidate. |
| [R14 · Integration](0011-gates.md) | Open | Remove transition paths and attach integrated evidence for every row. |
