# Compiler design

SwiftTLA compiles a [defined subset of Swift](ModelAuthoring.md#language-design-rules)
into an executable state machine and a TLA+ module. Resolve each operation once
in the typed program. When the source is ambiguous or unsupported, diagnose it
at the authored location.

```text
Authored Swift model
      ↓
Resolve and validate once
      ↓
Typed model
      ├── Generated Swift machine, which calls the author's own methods
      │       ├── Application execution
      │       └── #check
      └── TLA+ module, for a separate comparison tool
```

## One semantic pipeline

The struct model's fields, action methods and process steps supply the Swift
types. Use the [language design rules](ModelAuthoring.md#language-design-rules)
when choosing the authoring surface for an operation. Resolve lexical bindings,
types, control flow, and declarations once. Preserve that information in the
typed model consumed by both code generation and export. Backends must not
reconstruct types or independently reinterpret the source.

Application execution selects transitions. The checker explores all
successors and evaluates the claims. Both run the author's own compiled
method, with its guards, ordered assignments, choices and arithmetic. The checker runs in a child process, so a Swift trap in
the author's code is a finding. There is no expression interpreter beside it.

The runtime binds the live members and their delivery sites. Engine models
supply the scheduling, capacity and lifetime rules described below.

An exploration key includes the complete execution state, including control
locations. Two values with the same visible fields can have different
`snapshot` values if their processes are at different steps.

## Formal syntax ownership

SwiftTLA owns the meaning of the formal program. [TLAPlusSyntax](https://github.com/RoyalPineapple/TLAPlusSyntax)
owns its written representation. Keep the program structured until it crosses a
source-file or textual API boundary. Serialize once. SwiftTLA writes TLA+; it
never reads it.

## Engine models

The runtime's decisions and some algorithms inside the compiler are SwiftTLA
models. Each linked recipient holds a `Driver` with typed `Mailbox` values
for requests and publications. Clients sharing that recipient share its
queues. `ReplyEndpoint` keeps the caller's lease and continuation until
the corresponding reply is consumed.

A holder’s `Interleaving` is a `SystemSnapshot<Spec>`. The same value
binds live role and copy IDs to delivery sites and serves as the graph
identity. A collected turn can therefore be replayed from its stored
source without constructing a new holder.
`SystemScheduling` supplies the route precedence, turn order and idle rule.
`LiveExecution` coordinates input and settlement. Applications and checks
use the same authored operations. The compiler also runs Swift generated
from engine models. Each model is in `Sources/EngineModels` and
`scripts/generate-engine-machines.sh` expands it into `Sources/SwiftTLA/Engine`,
where the runtime and the compiler call it.

### Reading an engine model

The authored models live together in [Sources/EngineModels](../Sources/EngineModels).
Each introduction describes the problem, the inputs, the algorithm, and the
claims that the model checks. You can read them with ordinary Swift knowledge.
Start with `ChoiceEnumeration` for the order of finite choices, then read
`DependencyOrder` for an algorithm that takes several steps.

A model describes a decision with Swift values. The code that uses it can
supply observations about a larger object, such as a graph, a queue, or a
snapshot. The model decides what those observations permit. The driver keeps
the actual objects and carries out the answer.

A state describes what an algorithm knows at one point in its execution.
An `@Action` changes that state. `#when` specifies when the action is allowed.
An `@Assumption` specifies valid inputs. An `@Invariant` states a condition that
must hold in every reachable state. A `@Temporal` claim describes behavior over
a sequence of states. For example, `.eventually(finished)` requires that the
algorithm eventually finishes under its declared fairness conditions.

These are the main engine models and their jobs.

| Job | Models |
| --- | --- |
| Explore, sample, and replay states | `ExplorationControl`, `AdmissionPolicy`, `SimulationControl`, `GlobalFreezePolicy`, `ReplayControl` |
| Enumerate finite values and choose results | `ChoiceEnumeration`, `FiniteDomainOperations`, `OrderedSelection`, `NumericFold`, `CandidateIndex` |
| Search graphs and select witnesses | `StronglyConnectedComponents`, `ShortestTraceSearch`, `GroupJudge`, `FairLoopSearch`, `FairCycleSearch`, `LassoSearch`, `PathSearch`, `BipartiteMatching` |
| Check temporal and refinement claims | `TemporalJudge`, `TemporalObservations`, `RetainedClaims`, `ProjectionReview`, `CheckVerdict`, `ExactExplorationVerdict`, `PublicActionVerdict` |
| Run applications and wired models | `SystemScheduling`, `LiveExecution`, `OutcomeDispatch` |
| Order and analyze compiler declarations | `DependencyOrder`, `PostOrderClosure`, `InitializationCertificate`, `ValueNumbering`, `VisibleSymbols` |

### Judging a temporal claim

[TemporalJudge](../Sources/EngineModels/TemporalJudge.swift) takes one formula and a
finished graph. The Swift adapter numbers the states and edges, then evaluates
predicates when the judge asks. This lets the judge skip a conditional arm with
no initial states. A direct safety claim can fail on a finite prefix, even when
no fair behavior starts there. Inside a conditional the judge checks fair behaviors.

The judge owns the searches for paths, fair groups and counterexamples.
[LassoSearch](../Sources/EngineModels/LassoSearch.swift) compares the candidates
retained by the searches. Shortest path discovery keeps the first path to
each state. Among candidates, the length of the path to the loop comes first,
then loop length, then state ranks. Action ranks apply only to identical
state paths. Other ties keep the earlier candidate.

If the sole starting state belongs to a fair group and the search has no
path or loop restrictions, a fair walk through that state has an empty
prefix. Every other starting point for the loop needs a longer prefix.
The search still considers every edge in that group.

The Checker
checks each explicit edge against the original source row and target before
requesting replay. An implicit stutter has no action to replay and cannot satisfy
a fairness obligation.

### Engine models in the compiler

A pass numbers its inputs, runs the machine to completion with `Model.run(_:)`
(`TerminatingAlgorithm`), and maps the numbers back. The lowerer orders variable initializations with
`DependencyOrder` (first ready in declaration order).
It orders actions by their ENABLED reads with `DependencyOrder` and closes
those reads with `ShortestTraceSearch` run with no goal from each action's
reads. `InitializationCertificate` certifies the resolved initialization plan;
it shares nothing with `DependencyOrder`, whose order it checks.
`ExpressionOutlining` numbers shareable expression trees with `ValueNumbering`.
The module linker finds the module closure and checks a bundle's closure with
`PostOrderClosure` (depth-first post-order from roots, or the first cycle),
takes each entry's sub-closure with `ShortestTraceSearch`, and folds the
visible symbols with `VisibleSymbols`. Every "is this function recursive"
question is one run of `StronglyConnectedComponents` through `CallCycles`: a
node is recursive when its component has more than one node or it calls
itself. The lowerer asks it for LET operators, the resolver for definitions
with an operator parameter (TLA+ has no such `RECURSIVE` operator), the export
for locals that stay in a `LET`, and the macro's helper reader for recursive
helpers. One model answers one question: `PostOrderClosure` stops at the first
cycle and records the edges it reads, while `StronglyConnectedComponents`
covers every node, for these call graphs and for the liveness checker.

The compiler therefore compiles the models of its own algorithms. The
committed machines are right for a tree when they are a fixed point: a
`swifttla-generate` built with them generates them again, byte for byte. CI
proves that with `scripts/generate-engine-machines.sh --check`.

Each form of evidence answers a different question.

- The fixed-point check requires byte-for-byte reproduction of the generated Swift.
- The model checker checks safety and temporal claims over the reachable states
  of the selected configuration.
- Independent Swift tests check the results against known answers. Negative
  tests also change engine state to check that the claims detect errors.
- Pinned TLC runs the emitted TLA+ separately. Graph comparisons check that the
  two executions have the same starting states, states, and labeled transitions.

Together these checks exercise the language, compiler, generated runtime, and
checker on the algorithms that the product itself uses. The results describe
the configurations and assumptions of the checks that ran.

After a change to the emitter or the lowerer, run the script without
arguments. It regenerates, rebuilds with the new machines and regenerates
again, until nothing changes. If a regenerated machine does not compile, put
the committed ones back (`git checkout -- Sources/SwiftTLA/Engine`), fix the
change, and run it again: the committed machines always build the compiler as
long as the runtime API they call exists. Change that API in two steps: add the
new API and regenerate, then remove the old one.

## Linked delivery

The public actor drives the same system subject as the checker. A request
lands in the destination FIFO at commit. A later delivery consumes its head
and publishes the receiver's outputs and directed reply in order. The
reservation uses the room available before the operation. Removing a caller
retires its outstanding leases. An old answer drains without resuming a new
caller that reused the application key.

## Backstop

`Verification/Ledger/constructs.json` lists the language constructs and the
tests that guard them. The documentation job in `ci.yml` checks the schema, the
named test declarations and the generated `STATUS.md`.

Four rules apply to every check:

- No silent skips. A check that does not run reports that it did not run.
- Names match mechanisms. Use "proof" or "certificate" only where a prover ran.
- Use the exact run's job and artifact results to credit an executed check.
  The static construct ledger status and the hand-written upstream coverage
  ledger each describe coverage separately from those results.
- A pull request cannot weaken the checks that gate it (workflows, the case
  registry, tool pins) without separate review. `.github/CODEOWNERS` names the
  owner for those paths; it binds only once branch protection requires
  code-owner review, which it does not yet.
