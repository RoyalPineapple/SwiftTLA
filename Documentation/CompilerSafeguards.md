# Before you simplify the compiler

> No good deeds are commemorated here.\
> We left this message because the code you are about to delete looks unnecessary.\
> The last time it did its job, nothing happened.\
> A program failed to compile. A callback never fired. A report declined to say “safe.”\
> The danger is a compiler that accepts the program, runs it, checks it, and confidently agrees with itself about the wrong thing.

This is our version of Chesterton’s fence. **Find the smallest program that needs the fence. Break the implementation on purpose. See what stops it.** If the representation now makes the mistake impossible, take the fence down and keep the example.

Start with [the compiler map](Compiler.md) for the pipeline and [checking evidence](CheckingEvidence.md) for the claims a result supports. The examples below are maintenance requirements. The linked tests show where to start investigating. Some protections cover only particular generated forms. A design requirement alone cannot establish that a path is covered.

## The four lines that explain most of this

Consider one atomic turn, starting with x and y both zero.

```swift
x = 1
x = 1
y = x
x = y + delta
```

Which line can you delete?

With delta equal to 1, removing the first write looks harmless. You still get x equal to 2 and y equal to 1. You can even wire the read on line 3 to the **wrong** write and get precisely those answers in both Swift and TLC.

Now set delta to Int.max. The fourth expression fails. The failure must identify the addition, its ordered operands 1 and Int.max, and the preceding writes **x = 1, x = 1, y = 1**, in order. The failed branch publishes no successor. The live machine still has x and y equal to zero.

Remove the first write and the failure history is wrong. Use a dictionary keyed by destination and the history is wrong again. Change only the first literal to 7 and a stale read now changes successful execution too. A single green graph comparison on the original input missed all of this.

Keep [the ordered-write example](../Tests/SwiftTLATests/Semantics/OrderedWriteOutcomeTests.swift). Challenge the shared producer as well as each emitter. If both emitters select the same wrong binder, an expected answer generated from that binder will agree with both.

A second example is the process in [OrderedOverflowModel](../Sources/UpstreamParity/ValidationModels/OrderedOverflowModel.swift). A PlusCal identifier can differ from the authored algorithm name. Preserve the authored owner when validating step labels and jumps. Comparing an owner to a rendered name rejects valid steps. Accepting any label with the same ordinal can admit a jump into a different process.

## Before removing a check

**Every time we add a validation check, ask whether we can change the representation to eliminate it.**

| Where the fact becomes knowable | What to do there | When a downstream check can go |
|---|---|---|
| A local shape, such as a condition paired with one result | Require the parts at construction | Every creation and rewrite path preserves the shape |
| A reference in a particular program | Resolve it in its original scope and validate the join before sealing | All consumers accept only the checked form and no alternate constructor bypasses it |
| A property of the live world | Check it at the moment of use | The operation that could invalidate it has become impossible |
| Whether the implementation matches the source | Challenge the actual output with an independent expectation | A replacement catches the same deliberate corruption without trusting the decision being tested |

A source diagnostic and an internal invariant do different jobs. A malformed input still deserves a useful message. Moving a force unwrap into a helper, converting a diagnostic to a trap, or skipping a hard case makes the protection weaker.

## Things a reasonable maintainer might try

### “The type checker already checked this program.”

It can check a generic operator before knowing all the concrete functions its callers need. That intermediate result used to share the same type as a finished program. A caller could pass it straight to an emitter with an empty function table.

Keep the distinction between `CheckedIR`, working storage and the sealed `IRProgram`. The [pipeline](../Sources/SwiftTLACompiler/Driver/Pipeline.swift) specializes before publication. Test the actual [seal](../Tests/SwiftTLATests/Specialize/SpecializedProgramBoundaryTests.swift) with an unknown operand type, a dangling declaration and an exit into someone else’s procedure. Also keep the legal polymorphic example. Rejecting every difficult program would pass only the negative tests.

An ordinal can be in range and still belong to another model. Give two scopes field zero with the same spelling and type. Move one reference across scopes without an import. Locating slot zero in the receiving table proves nothing about its origin. Preserve the original owner until an explicit, checked mapping lets you discard it. Test a valid linked reference too.

### “All expressions are just lists of children.”

Try two true guards returning 7 and 19, followed by a division by zero. The first result wins. A structural walk may inspect every child. Evaluation must never reach the division. A flat alternating list loses the roles that tell a rewriter what it is replacing. A bare multi-match TLA+ CASE also loses the required priority.

Keep a required arm, its condition and result together, and OTHER separate. Preserve those roles through iterative rewrites. A deep input must not consume the Swift call stack. Remove parity checks and last-element unwraps as the corresponding impossible shapes disappear. Preserve the no-match outcome for a legal selection without OTHER. Swap 7 and 19 and require the independent expectation to fail. See [structured CASE controls](../Tests/SwiftTLATests/Semantics/StructuredCaseSemanticsTests.swift).

### “This helper looks constant.”

A call can read a field through another function or a domain guard. A caller can also pass a field to a function that ignores its argument. Looking at names or collecting all argument reads gets one of those cases wrong. Recursive groups require propagation until demand stops changing.

Keep [state-dependency controls](../Tests/SwiftTLATests/Backends/TLA/OperatorStateDependencyExportTests.swift) when changing specialization or export. Constant versus state dependency answers one question. It does not by itself establish that a next-state read is legal in an initializer or a temporal formula is legal as a state invariant. Preserve legal uses of state predicates inside temporal formulas and the special rules for enabledness.

### “These generated functions have no callers.”

Some generated functions exist so Swift will type-check an assumption in the author’s compilation context. Calling one at runtime would defeat its purpose. Before removing one, deliberately make the assumed type wrong and build the real client. Identify the diagnostic that still rejects the mismatch.

Then swap two Int fields, or reverse source and destination on a transfer. Swift can accept both. Keep the [independent declaration checks](../Tests/SwiftTLATests/TypeCheck/ExecutableFieldIdentityTests.swift) and use unequal values to expose crossed invocation arguments. Deriving expected and actual projections from the same field lookup makes the test circular.

### “There is only one initial state in the app.”

A preferred start can be one of several legal starts. A checker that explores only that one can miss a failure visible immediately in another. Hidden process positions, procedure frames and semantic queues can distinguish two snapshots with identical public fields.

Keep complete construction separate from partial initialization. Change one initializer to read a same-typed sibling, omit a hidden slot and fail after an earlier successful initialization. Check the [actual initializer inputs](../Tests/SwiftTLATests/TypeCheck/InitializerFieldIdentityTests.swift), all legal starts and failure observations. A domain can support membership without admitting finite enumeration.

### “The next snapshot contains everything we need.”

It cannot tell you how many branches produced it, whether another branch failed or which write failed before publication. Two successful arms yielding the same complete snapshot produce two occurrences and one public commit. Change hidden control in one arm and the two distinct targets can make public dispatch ambiguous. A later failure can affect public dispatch even after a successful yield.

Keep the [choice and failure controls](../Tests/SwiftTLATests/Semantics/ChoiceEvaluationFailureTests.swift). Deduplicate at the graph boundary where appropriate. Preserve reached evaluations and branch-local prefixes. Give a turn authority to change only its permitted destinations, then independently corrupt the commit helper to see whether it changes an untouched field.

### “The transition is typed. The freshness check is redundant.”

A transition prepared for the right process and location can belong to yesterday’s machine. Prepare a turn, advance the machine and return to an equal-looking snapshot. Try to publish the old turn. An edge type describes a permitted route. It cannot establish that this particular preparation is still current.

Keep [the customer turn controls](../Tests/SwiftTLATests/Semantics/TypedProcessTransitionTests.swift). A continuation requiring a ticket must carry one. When the same helper is called twice, preserve which call receives the result. Retire duplicated control recovery only when generated dispatch and formal control equations consume the same resolved route.

### “We can publish the first participant while we prepare the second.”

Have the second participant refuse. If the first has already committed, the system is in a state the synchronized action could never produce. If a callback ran, restoring fields cannot undo what the receiver saw.

Prepare both sides and validate delivery before publication. On refusal neither side changes and no callback fires. On success a callback that immediately reads the system must see both updates. Consumption prevents reuse of a capability. It does not guarantee delivery or validate isolation. Keep [paired checks](../Tests/SwiftTLATests/Checker/PairedMachineCheckingTests.swift) and [effect delivery controls](../Tests/SwiftTLATests/Semantics/EffectCommitCapabilityTests.swift).

### “The search finished, so we can say it passed.”

Take 0 → 1 → 2 with a violation only at 2. Give every state the same hash but distinct equality. Exact search must still find 2. A fingerprint estimate cannot rescue a deliberately constant hash. A reduced search can also exhaust every retained representative while omitting the violating snapshot.

Require [the report’s actual coverage](../Tests/SwiftTLATests/Checker/CheckReportTests.swift). Keep termination, identity, starts, exclusions, observed property outcome and expected outcome separate. A correctly anticipated violation is still a violation. An interrupted search can reveal a real defect without establishing safety elsewhere.

### “The graph contains a cycle. Tell the user to repeat it forever.”

Consider A₀ → B₁ → A₂, where A₂ is terminal. Forget the subscript and the graph says A → B → A. Try to take the first edge again from A₂. There is no such step.

Keep the [terminal-arrival example](../Tests/SwiftTLATests/Checker/ViewWitnessReplayTests.swift). Validate the complete snapshots, the closing edge and the selected fairness conditions. A public replay also has to survive actual dispatch. Retain projected findings with their scope when concrete replay is unavailable.

### “The generated action bytes haven’t changed. Reuse the result.”

Start a counter at Int.max − 1 and increment twice. Start it at zero and run the same code. Only one execution overflows. A machine type or action digest alone cannot distinguish the runs.

Bind persistent evidence to the model, configuration, selected checks, population, comparison policy, dependencies, toolchain and schema that produced it. Test a changed initializer with identical action text, a changed selection, damaged evidence and an interrupted run. Refuse mismatched evidence or recompute. Compare the resulting claim with a fresh check.

## How to take a fence down

Leave the next maintainer a short record in the change that removes it.

1. **The mistake.** Give the smallest input and the first wrong observation.
2. **The new owner.** Name the constructor, type or live operation that now prevents it. Identify every caller that previously had to remember the rule.
3. **The deletion.** Remove the old producer, duplicate decisions and bypasses in the same landing. Keep any independent check that answers a different question.
4. **The evidence.** Show the valid case still working. Introduce the mistake deliberately and identify the first rejection. If the invalid program can no longer be constructed, show the compiler rejecting it. Record the revision and the tested scope.
5. **The remainder.** If a check stays, explain which fact is unavailable earlier and link the example here or beside the code.

Leave the smallest counterexample behind even when the code that inspired it is gone. That’s how the next person will know why the simpler version is safe.
