# Reference semantics and differential tests

Fixtures and the upstream corpus test the programs someone wrote. A wrong
output for a program nobody wrote is caught by nothing. This layer generates
small random `#spec` programs and compares what each generated Swift machine
does with what a separate, deliberately simple interpreter says the program
means.

- `Tools/ReferenceSemantics/` (Python 3, standard library only) holds the
  program representation, the generator, the reference interpreter and the
  Swift renderer. The interpreter reads only the generator's own program
  representation. It does not import, call or copy the Swift compiler.
- `Tests/Fixtures/ReferenceSemantics/corpus.json` holds, for every model, the
  program, its Swift source, and the reference result.
- `Tests/Fixtures/ReferenceSemantics/GeneratedModels.swift` is the same Swift
  source in one file, for reading. No target compiles it.
- `Tests/SwiftTLATests/ReferenceSemanticsDifferentialTests.swift` compiles the
  models as an external client of the public API (the existing
  `runExternalGeneratedConsumer` path), explores each machine, and compares.

## Commands

```sh
python3 -B Tools/ReferenceSemantics/refsem.py generate --seed 2026 --count 25  # rewrite the corpus
python3 -B Tools/ReferenceSemantics/refsem.py check     # committed files == generator output
python3 -B Tools/ReferenceSemantics/refsem.py selftest  # reference unit tests and generator checks
python3 -B Tools/ReferenceSemantics/refsem.py show RefSem2026M04
```

The Swift suite runs `check` and `selftest`, so a hand edit of the corpus or a
broken reference fails CI. The generator seeds Python's `random.Random` with a
string per (seed, model, attempt), so the output does not depend on the
machine. A Python release that changed the `random` algorithms would make
`check` fail loudly; regenerate and review the diff in that case.

## The core subset

- `State` has one to three `Int` fields, an optional `Bool` field and an
  optional field of one authored enum `Mode` (two or three cases). Each field
  has a Swift default, or an `initially:` domain: an `Int` range of one to four
  non-negative values, or `.oneOf(Bool.all)` / `.oneOf(Mode.all)`.
- One sequential `Algorithm("program")`: zero to three `Do` steps, optionally
  with `when:`, then optionally one `Loop` as the last step.
- Statements: `state.x.set(e)`, `state.x += e`, `Guard(c)`, at most one
  `Either { When(g1[, g2]) { … } … }` with two or three arms per step body (no
  nesting), and `Stop()` only as the last statement of a step body.
- `Int` expressions: fields, literals from 0 to `Int.max`, and parenthesized
  `+`, `-`, `*`. Every operator has a field operand, so the Swift compiler
  never folds a literal-only expression.
- Conditions: `<`, `<=`, `>`, `>=`, `==`, `!=`, `&&`, `||`, `!`. The generator
  does not write `e <= Int.max` or `e > Int.max`: the compiler emits those as a
  guard that Swift rejects when warnings are errors. That is a product defect,
  kept visible by the known-issue test `boundaryComparisonCompilesWithoutWarnings`. Arithmetic
  appears in a condition only as the left operand of a single comparison, never
  inside `&&`, `||` or `!`. This keeps the Swift type checker fast and makes
  short-circuit evaluation (rule R10) unobservable in generated programs.
- One or two `Invariant`s. Each line compares a field with a literal or a
  field. Invariants contain no arithmetic, so they cannot fail to evaluate.
- Programs whose graph has more than 120 complete states or fewer than three
  edges are resampled.

`program.py` checks this subset; every generated program passes the check.

## Semantic rules of the reference

Each rule cites the document it comes from. `reference.py` has the same list.

| Rule | Reading | Source |
| --- | --- | --- |
| R1 | The algorithm's control location starts at the first step. A step is enabled only at its location. | DSLDesign §4, "Independent atomic steps" (algorithm steps keep their own scheduling) |
| R2 | A `Do` moves to the next step, or to `Done` after the last step. A `Loop` returns to itself. | GeneratedMachines "Run once"; DSLDesign "Use `Loop` for unconditional repetition" |
| R3 | `Stop()` moves to `Done`. | README first counter; GeneratedMachines bounded counter |
| R4 | At `Done` the only action is `Terminating`, a self-loop. `Done` is never a deadlock. | README ("leaves the complete state unchanged"); DSLDesign "Getting stuck and finishing" |
| R5 | Statements run in order; later reads see earlier writes. `x += e` is `x.set(x + e)`. | DSLDesign "Atomicity and assignment semantics" |
| R6 | `when:` is evaluated first, on the entry state. | DSLDesign "The `when:` condition on `Do` reads the entry state" |
| R7 | A false `Guard` disables the path, with no successor and no failure. | DSLDesign "A failed nested guard disables that candidate transition entirely" |
| R8 | Every intermediate `Int` result is checked against the 64-bit range. Overflow fails the path: no successor, no partial update. | DSLDesign §3 "Integer overflow", "If an intermediate result overflows, evaluation fails explicitly" |
| R9 | Each `Either` arm is an alternative. Its `When` guards run left to right; the first false guard disables the arm and skips the rest. Statements after the `Either` run once per surviving arm. | DSLDesign "Inside `Either` …", `When` doc comment |
| R10 | `&&` and `||` evaluate left to right and stop early. | GeneratedMachines on `ENABLED` evaluation (by analogy); not exercised, see above |
| R11 | A failing path contributes no successor; the other paths of the same action keep theirs. | DSLDesign "An evaluation path that fails contributes no successor. Checking retains successors from other successful paths" |
| R12 | A state is stuck when it is not `Done` and no action has a successor. | DSLDesign "Getting stuck and finishing" |

## Where the documents leave a choice

A CI mismatch in one of these places may be a reference bug or a document gap
rather than a compiler bug. Each entry gives the reading chosen and why.

1. **Overwritten assignment.** `x.set(x + Int.max); x.set(0)` fails. The
   documents say every intermediate result is checked and a failed path commits
   nothing; they do not mention overwrites. The first operation is evaluated
   before it is overwritten, so it fails.
2. **Stuck state that also fails.** If every path from a state fails, the
   reference calls the state stuck (rule R12), because a failed path is not a
   transition. The documents do not say whether checking reports such a state
   as a deadlock. The harness therefore compares deadlocks only for stuck
   states without a failure, and records the others in `stuckWithFailure`.
   `MachineValidator` reports a failure there and no deadlock.
3. **Failure identity and order.** The documents require both backends to
   report the same failing operation and operands. This tier compares only
   whether an action instance has at least one failing path, not which
   operation failed or in what order. Evaluation order is still visible
   through results such as `x + (4 - x)` (no overflow) versus `(x + 4) - x`.
4. **Successful paths beside a failure.** By rule R11 the graph keeps
   successors from the paths that did not fail. `ReachabilityGraph` stops at
   the first failure by design, so the harness expects it to throw exactly when
   the reference reports a failure, and compares its graph only otherwise.
5. **Hidden control state.** States are compared by the application `State`
   only (`field=value,…` in declaration order). Control state enters through
   one number: the count of complete snapshots must equal the reference's count
   of (location, `State`) pairs, with one location per step label plus `Done`.
   A compiler that drops a constant program counter (a lone `Loop`) does not
   change that count. A compiler that adds intermediate locations would.
6. **The `Terminating` case.** Whether the authored `Action` enum must declare
   `Terminating` is an interface fact, not a reference rule. The renderer
   declares it unless the algorithm is a single `Loop` with no `Stop()`
   (copied from the compiler so the source compiles). A wrong guess shows up as
   a compile error for that model, not as a semantic mismatch.
7. **Short-circuit evaluation (R10).** Supported and unit-tested in the
   reference, but the generator never makes it observable.
8. **`Int` width.** The reference uses the 64-bit range. The CI runners are
   64-bit.

## What the Swift suite compares

For each model it runs, in one external client:

- `MachineValidator.run(initialMachines:maximumStates:checking:stopOnViolation:false)`
  with every invariant and deadlock selected. Compared with the reference:
  complete snapshot count, initial `State`s, reachable `State`s, edges
  (`State | action | State`, action by raw value), action instances with an
  evaluation failure, deadlocks, the states violating each invariant, and
  whether the run completed without failure.
- `ReachabilityGraph(initialMachines:maximumStates:)`. If the reference has no
  failure, the same comparison must hold. Otherwise it must throw.

If the combined client does not compile or run, each model is compiled alone,
so one rejected model names itself and the others still get a verdict.

## Later tiers (not built)

- **Nightly random budget.** A scheduled workflow generates a large corpus
  from a fresh seed (`generate --seed $RUN_ID --count 500` into a scratch
  path) and runs the same suite against it. That needs the suite to accept a
  corpus path from the environment and the workflow to record the seed, so a
  failure can be reproduced with `refsem.py generate --seed`. Shrinking a
  failing program (drop statements and arms while the mismatch remains) would
  make reports readable.
- **Three-way comparison with TLC.** Render each generated model with
  `CompiledModel(contentsOf:declarationNamed:).render()` and run the existing
  finite-graph pipeline on it, so the reference, the Swift machine and TLC on
  the TLA+ export are compared. Programs with `Int.max` literals or ranges
  need the 64-bit integer encoding, or must be excluded from that tier,
  because the pinned TLC uses 32-bit integers. The TLA+ export does not yet
  render the overflow failure relation (see DSLDesign §3), so overflow cases
  will differ there until it does.
- **Wider subset.** Next candidates: `If`/`ElseIf`, `let` saved values,
  independent `Do` steps beside the algorithm, `/` and `%` (floor division
  and the non-positive modulus failure), and `Each` processes.
