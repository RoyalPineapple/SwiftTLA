# Managed composition for the SwiftTLA checker

The first integration covers claim evaluation during exhaustive safety checking in [MachineValidation.swift](../Sources/SwiftTLA/Checker/MachineValidation.swift). Parallel exploration is a product goal. The observable result must include a repeatable shortest safety trace when a complete level establishes one.

## What belongs in the model

SwiftTLA decides what to do next. Swift supplies observations when requested and carries out the resulting effects. Each worker may have one active candidate. Many workers may expand different sources at the same depth.

[ClaimReview](../Sources/EngineModels/ClaimReview.swift) owns [ClaimInspection](../Sources/EngineModels/ClaimInspection.swift) and [ClaimResolution](../Sources/EngineModels/ClaimResolution.swift). An initial state or successor that needs checking starts a review. The inspector asks for one observation at a time. Its completion goes to the resolver in the same step through `@Outputs(of:)`. Only the resulting requests and decisions leave the parent. The driver evaluates the requested claim against the concrete candidate. This is a synchronous interaction within one worker.

The worker caches deterministic model steps by the sequence of replies since the start of the candidate. A cached step contains the next request and the corresponding machine. The cache holds only policy flags, boolean answers and protocol state. Each candidate starts at the root and evaluates every requested observation again, even if an earlier candidate has followed the same path. A refusal adds no entry.

[ExplorationControl](../Sources/EngineModels/ExplorationControl.swift) still tracks a single active source and the limits of a breadth-first layer. The Swift driver consults [AdmissionPolicy](../Sources/EngineModels/AdmissionPolicy.swift) for constraint and identity routing and decides when to retain an edge. The configured admission model still checks the claim sequence and stop priority independently. It shares the predicates in [AdmissionRules](../Sources/EngineModels/AdmissionRules.swift) with the live review. Moving the rest of the decisions under a parent depends on supporting configured members and their temporal claims.

[LevelCompletion](../Sources/EngineModels/LevelCompletion.swift) models two sources, two possible targets and one remaining slot. Each source reserves and completes independently. Publication waits for both. The smaller source rank wins equal-depth ties even if it arrives last. A shared target retains both edges. With distinct targets the lower-ranked source takes the slot and the search reports a limit. This finite model covers same-depth races. It does not schedule production threads or resolve unequal trace lengths.

## Component ownership

The approved components are `Compiler`, `CheckedModel`, `SwiftGeneration`, `TLAExport`, `EngineModels` and `Testing`. The compiler migration owns the target renames and retains the SwiftTLA prefix. The compiler resolves model semantics once in CheckedModel. SwiftGeneration and TLAExport consume those decisions. The macro and the plain Swift engine generator share the initializer and step expansion. The generator restores defaults lost when SwiftSyntax expands accessors outside the compiler.

On this branch the engine comparison helper still calls `CompiledModel.render(validation:)` for standalone configured checks. The gate exports the composed review. The compiler migration owns removal of the earlier renderer and its remaining callers. Engine model checks, graph comparisons, replay and mutation tests continue independently of compiler proofs, which are shelved indefinitely.

**Parallel extension.** Give each active worker a reusable admission state under a `MemberID`. Keep one logical exploration state for the search. Model work assignment, ownership, reservations, completion and publication. A worker can obtain a batch of sources and return a batch of results. An internal observation must not require a message to a shared actor. The independent worker transitions and their eventual publication have to refine the same parent protocol.

## Three ways to look at each decision

The TLC column describes the [pinned Java implementation](https://github.com/tlaplus/tlaplus/tree/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool), using the queue and fingerprint table reported by our local run.

| Decision | TLC implementation | Ordinary Swift implementation | Required property |
| --- | --- | --- | --- |
| Distribute work | [ModelChecker creates workers](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/ModelChecker.java#L95-L124). [Worker takes a source and generates successors](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L92-L136). | Long-lived workers take ranges from an immutable current level. Each owns its checking context and local results. | Every eligible source has exactly one completed expansion in an exhaustive run. A worker cannot publish twice. |
| Decide which checks to run | [Worker evaluates state and action constraints, checks unseen and excluded arrivals, and checks implied actions even on revisits](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L420-L476). | A typed request selects a single operation. Only that operation runs. | Preserve every required state and edge obligation, including those at an excluded boundary. Observe SwiftTLA's current evaluation order where it affects errors, VIEW or exclusion evidence. |
| Recognize a duplicate | [Worker records a fingerprint before queueing](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L522-L545). [The table checks again under a write lock](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/fp/HeapBasedDiskFPSet.java#L251-L293). | Partition the table by identity. Coordinate each reservation in a short critical section. Retain all incoming edge observations. | One identity can consume at most one state slot. A provisional reservation does not choose the final parent, erase another edge, or make the state available for expansion. |
| Detect completion | [StateQueue waits for both an empty queue and all workers waiting](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/queue/StateQueue.java#L191-L229). | Count outstanding assignments and uncommitted results per level. Merge once all work for that level is accounted for. | No unfinished source, unconsumed result or pending reservation can be lost when closing a level. No next level and no outstanding work means exhausted. |
| Choose a failure | [The normal first-error path records a winner under the checker lock](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/AbstractChecker.java#L167-L184). | Reduce local best candidates with a stable minimum, then reconstruct the selected trace. | A safety counterexample must replay. SwiftTLA additionally chooses a shortest one with the same tie-break at every worker count. |

## The search relation

For exact finite exploration, let `F₀` be the distinct admitted initial states. Let `V₀ = F₀`. Expand every source in `Fₙ` through the authored transition relation. Keep the labeled edges even when several reach the same target. Evaluate the required boundary claims on excluded arrivals. Let `Aₙ` be the admitted targets.

    Fₙ₊₁ = Aₙ ∖ Vₙ
    Vₙ₊₁ = Vₙ ∪ Fₙ₊₁

Every source in a level has a shortest path of that length. With unit-cost transitions this follows by induction. A shorter path to a fresh target would have placed it in an earlier visited set. The implementation counts initial states at level one. Trace length counts edges from zero.

This argument concerns a complete level, exact equality and state-based safety. A fingerprint match is probabilistic evidence of equality. A VIEW groups states according to an authored observation and can choose a representative with different future behavior. A depth-sensitive check, a reduced graph and a temporal lasso each need their own correctness argument. An incomplete search cannot certify absence of a violation.

## What one worker does

1. Accept a source, its stable place in the level, and the next action and choice in the generated order. Keep the concrete values in the worker. The parent records the outstanding operation. Reject a mismatched reply or a second candidate while one is active.
2. Ask for the next applicable observation. Preserve action-constraint batching, freeze checks and fairness observations. When a VIEW is active, ask for the state constraint before consulting the representative. With ordinary identity, a known exact state can reuse its target. An excluded action still needs boundary checks.
3. Use the existing admission rules. For an inspection, ask for reachability, invariants, then any required temporal safety probe. A redirected VIEW edge needs a probe on the concrete arrival. When both stop rules apply to the same candidate, a violation takes priority over reaching a goal. Evaluation errors keep their own evidence.
4. Emit one disposition for this candidate. Retain an edge to a known state, propose a new state and its edge, discard an excluded arrival while preserving its findings, or record a failure. Owned handlers finish within this step. Swift stores the result and acknowledges it before reusing the worker.
5. Account for all sources before advancing the level. Preserve the distinction between an actual deadlock, a fully terminated process, a state with excluded outgoing edges and a failure to evaluate a successor.

The reusable admission member must share the same decisions as today's standalone admission checks. Its progress property is per candidate, subject to the driver returning requested observations. A reusable member need not stay finished forever. An unbounded stream of duplicate candidates can prevent progress. The parent needs a finite enumeration or an explicit source-complete observation and the appropriate delivery fairness assumption.

## Resolve parallel arrivals

Use the order of the initial states and the canonical order of the preceding frontier. Within a source, preserve the declared action and choice order. Resolve a tie with the declared claim order after applying finding priority. Use this same order for equal-depth predecessors, representative selection and allocation of a limited number of state slots. Never use task completion order, table iteration order, hash order or a worker ID as a tie-break. An unordered domain needs a stable enumeration before it can provide a rank.

Suppose A and B have the same VIEW. B finishes first. Its reservation is provisional. The lower-ranked arrival A still becomes the representative. B has to receive the concrete safety probe appropriate to a redirected edge. Sorting final results cannot repair a probe that was skipped. The first parallel version can group equal identities at the level boundary before requesting representative-dependent observations. Move work earlier only if the model establishes the same effect for every interleaving.

For an unrestricted exact search, combine per-worker minima using [WitnessSelection](../Sources/EngineModels/WitnessSelection.swift). A minimum under a total order is associative, commutative and idempotent. Include the number of replayed edges first. A deadlock on the source can be shorter than a violation on an outgoing edge. Compare same-depth arrivals with the stable ranks above. Select a canonical predecessor for each new state, retaining every labeled edge. Reuse [ShortestTraceSearch](../Sources/EngineModels/ShortestTraceSearch.swift) where the retained graph supplies the trace.

When a level is interrupted, keep the proven findings and describe the limit. Do not claim a canonical winner across unfinished work. A partially evaluated parent must never expose an edge to an unpublished state. Decide how user-code traps are isolated before expanding the set of user operations that execute after the first observed failure.

## Actors and the runtime

The checker can run long-lived Swift tasks with synchronous owned decisions. An actor is useful when work has an independent lifetime or can wait on another participant. Reserve `@Linked` for real message boundaries with a defined capacity and backpressure policy. The model must account for pending messages when deciding completion.

The application runtime already uses [MachineActor and LinkedMemberActor](../Sources/SwiftTLA/Runtime/MachineActor.swift). One shared lock publishes each transition. The runtime keeps a runner by its member path and copy ID, asks other actors to drain after a commit, and counts outstanding drains. Model the protocol for registration, removal, stale wakes, shutdown and settling before changing it. Check two workers, removal followed by reuse of the same ID, an undeliverable message and a failure after a committed output. A refused message can leave a quiet system with a nonempty queue. A zero drain count alone does not establish an empty queue.

Keep the actor scheduler's own decision rules synchronous so deciding which actor runs does not itself need an actor scheduler. Swift owns locks, task creation and physical storage. SwiftTLA owns who may progress and what has to be true before publication. Test the mapping from each real critical section to its modeled operation.

## Remaining integration and validation

- Establish a reference trace of requested observations and effects from today's production driver. Include a duplicate, a redirected VIEW edge, a rejected action, a failing excluded state, a tied goal and violation, a full budget and a failure during evaluation. Include a case where calling a skipped observation would throw.
- Support configured owned members and their temporal claims in the gate and export path. Bind the real budget, carry member assumptions, qualify helper names and lift the relevant fairness conditions. A busy sibling must not satisfy the progress obligation of an ignored member. Never remove a claim to make export pass.
- Generate the parent through the repository's engine generator. Check the actual parent in Swift and pinned TLC. Start with one worker, then enumerate schedules with two workers, one remaining slot, two arrivals for one identity, and a competing failure. Check initial states and all labeled edges. Reverse completion order and require the same winning trace.
- Route production successor decisions through the parent. Delete the superseded routing conditions. Keep concrete identity storage and user callbacks in Swift. Ensure calling the generated machine during a check does not recursively launch a check.
- Benchmark the same release workloads and machine at one, two, four and eight workers within host capacity. Measure startup and search separately. Compare time to completion, generated transitions per second, distinct states per second, peak memory, waiting at each level, and time to the canonical trace. Include broad and narrow frontiers, high duplication, cheap and expensive successors, and a wide failing level. Keep model version, configuration, identity mode and graph capture costs visible. Compare like-for-like search results before claiming a speed advantage.

The current tests compare the two initialization paths and the first step, reject out-of-order replies, exercise all 64 flag combinations and compare the composed review to an independent graph with 72 states and 320 labeled edges. The two-worker model has 91 states and 132 edges. The copy-export tests exercise member semantics. None of these checks measure checker scaling.
