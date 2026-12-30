# Managed composition for the SwiftTLA checker

The root search is serial. [CheckerRun](../Sources/SwiftTLA/Checker/CheckerRun.swift) keeps one [Checker](../Sources/EngineModels/Checker.swift) value for the run. It sends a typed reply and settles the resulting owned turns before answering the next question. Independent linked members can prepare their reductions in parallel.

## What belongs in the model

[Explore](../Sources/EngineModels/Explore.swift) owns the search order, admission decisions and findings. Its [ExplorationControl](../Sources/EngineModels/ExplorationControl.swift) tracks the active source, breadth-first level and budget. Its [ArrivalReview](../Sources/EngineModels/ArrivalReview.swift) decides when to ask for a constraint, identity or claim observation and whether to skip, retain, admit or stop. Swift runs the authored code and maintains the concrete identities.

For a claim review, [ClaimInspection](../Sources/EngineModels/ClaimInspection.swift) requests reachability, invariants and, when needed, a temporal safety probe. Its parent [ClaimReview](../Sources/EngineModels/ClaimReview.swift) records the two stop policies at the start and resolves the final reply in the same turn. A stopping violation takes precedence over a stopping goal. [AdmissionPolicy](../Sources/EngineModels/AdmissionPolicy.swift) supplies fingerprint and evaluation helpers and a separate bounded policy check. [Sampling](../Sources/SwiftTLA/Checker/Sampling.swift) uses its sampled claim rules.

## Root search

The visitor yields one occurrence at a time. The driver checks the action constraint on the source and successor and reviews that arrival before requesting another. A repeat can require a move check even when its destination is known. Excluded and redirected arrivals can require checks on the concrete successor. A decisive stop prevents later attempts. A reached evaluation fault ends the search.

In a retained run, [CheckedEvidence](../Sources/SwiftTLA/Checker/ReachabilityGraph.swift) records the roots, rows and physical slots. Two equal moves can occupy separate slots. On a topology request, the writer seals the rows and supplies the graph and redirected slots to the checker. A partial graph can explain a finding. Fair temporal judgment requires a complete search.

The checker owns [PathSearch](../Sources/EngineModels/PathSearch.swift), [TemporalJudge](../Sources/EngineModels/TemporalJudge.swift) and [Replay](../Sources/EngineModels/Replay.swift). For a requested move, Swift checks the recorded slot and endpoints and executes the concrete operation from the recorded path. A named self-loop needs confirmation. An implicit stutter needs none. A VIEW redirect cannot stand in for a physical move.

For a linked provider with stop-on-violation and deadlock checking enabled and no global freeze, a sibling at the same depth can stop one step before an edge violation. The checker holds the violation while it looks for that shorter stop. [RootShortestStopTests](../Tests/TestingTests/RootShortestStopTests.swift) covers the winner, cancellation and agreement between concrete and reduced searches.

## Checking the implementation

- [ManagedCheckerTests](../Tests/SwiftTLATests/Engine/ManagedCheckerTests.swift) compares the macro and generated starts and first steps, checks refused replies and exercises 64 policy and observation combinations. [CheckedOutputTLCTests.managedClaimReview](../Tests/GateTests/ClaimReviewExportTests.swift) and [ComposedGraphComparisonTests.claimReview](../Tests/SwiftTLATests/Semantics/ComposedGraphComparisonTests.swift) compare the export and native graph respectively with the [ClaimReview fixture](../Tests/Fixtures/ComposedGraphs/ClaimReview.graph), which has 72 states and 328 labeled arcs.
- [OrderedValidationVisitorTests](../Tests/SwiftTLATests/Checker/OrderedValidationVisitorTests.swift) checks occurrence order and early stops. [FiniteArrivalTests](../Tests/SwiftTLATests/Engine/FiniteArrivalTests.swift) exercises interrupted rows and repeated moves. [StoredReplayCorruptionTests](../Tests/SwiftTLATests/Engine/StoredReplayCorruptionTests.swift) challenges the stored path and confirmation requests.
- [compareEngineWithTLC](../Tests/SwiftTLATests/Engine/EngineTLCComparison.swift) uses [checkedScenario](../Tests/SwiftTLATests/Support/CheckedScenario.swift) to read the authored sources and their dependencies through Gate and compare a configured native run with the exported model. The [engine generation check](../scripts/generate-engine-machines.sh) separately verifies that the current compiler reproduces the committed Swift engines.

## Directed calls and retirement

[SystemMachine](../Sources/SwiftTLA/Checker/SystemMachine.swift) checks the bound operation's demand against the current destination queues. [Driver](../Sources/EngineModels/Driver.swift) owns the receiver and its inbox and outbox. Before running the receiver it checks space for the retained publications, including any directed reply. [Mailbox](../Sources/EngineModels/Mailbox.swift) uses [AdmissionRules.hasRoom](../Sources/EngineModels/AdmissionRules.swift) to account for queued items, reserved slots and new writes. A later removal gives no credit.

[LinkedLeases](../Sources/SwiftTLA/Runtime/Links/LinkedLeases.swift) checks for an outstanding wait by the same caller and binds the return route to a ticket at the physical endpoint. Aliases share a [ReplyEndpoint](../Sources/EngineModels/ReplyEndpoint.swift), which owns a [LeasePool](../Sources/EngineModels/LeasePool.swift) and [Continuations](../Sources/EngineModels/Continuations.swift). [LinkedReturn](../Sources/SwiftTLA/Checker/LinkedReturn.swift) follows the saved path and handles copy removal. A retired caller's answer cannot resume a replacement with the same application key.

[BoundRouteAdmissionTests](../Tests/TestingTests/BoundRouteAdmissionTests.swift) exercises room checks before execution, including a full sibling inbox. [LinkedDeliveryDomainTests](../Tests/SwiftTLATests/Frontend/LinkedDeliveryDomainTests.swift) distinguishes external `@In` offers from an already posted argument. [DirectedCallsTests](../Tests/TestingTests/DirectedCallsTests.swift) and [ForwardedRetirementTests](../Tests/TestingTests/ForwardedRetirementTests.swift) exercise actual callers and removal before and after service. [LoweringTests](../Tests/SwiftTLATests/Semantics/LoweringTests.swift) compares shared and separate queues at capacities one and two. Its `ownedGraphsMatchTLC` and `linkedGraphsMatchTLC` comparisons require pinned TLC.

The bounded [CallRouting](../Sources/EngineModels/SelfChecks/CallRoutingFixtures.swift) fixture models two [call slots](../Sources/EngineModels/SelfChecks/CallSlotFixtures.swift), an inbox of capacity two, one reply and at most one replacement. [CallRoutingTests](../Tests/SwiftTLATests/Engine/CallRoutingTests.swift) checks slot behavior. [CheckedOutputTLCTests.callRoutingMatchesIndependentGraph](../Tests/GateTests/CallRoutingExportTests.swift) and [ComposedGraphComparisonTests.callRouting](../Tests/SwiftTLATests/Semantics/ComposedGraphComparisonTests.swift) use the [same graph](../Tests/Fixtures/ComposedGraphs/CallRouting.graph) of 52 states and 75 labeled arcs.

[SystemScheduling](../Sources/EngineModels/SystemScheduling.swift) models finite queues and enabled steps. It tracks fresh progress with a bit per process and a removal counter modulo capacity plus one per wire. [SystemSchedulingModelTests](../Tests/SwiftTLATests/Engine/SystemSchedulingModelTests.swift) checks wraparound, process offsets, a deliberately unfair schedule and the exported claims.

## Sharing linked discovery and validated reductions

### Resolve the owners first

[LinkedTopology](../Sources/SwiftTLA/Checker/LinkedTopology.swift) walks the composition from its root before exploring a leaf. It checks the physical wires against the declarations and records legal starts, producer paths, handlers, capacities and selected claims. Direct sends and forwarded bindings contribute their formal operation names at the actual owner. An unresolved producer widens the input set to all operations. Each retained operation still ranges over its finite typed arguments.

When Checkout and Warehouse bind Store's Inventory, the checker needs one scope containing both `reserve` and `remove`. The two callers compete for one unit through the same inbox. When Store constructs two inventories, each has its own current position and queues. [SystemMembers](../Sources/SwiftTLA/Checker/SystemMembers.swift) attaches the actual request address to each return. [LinkedReturn](../Sources/SwiftTLA/Checker/LinkedReturn.swift) follows that caller's binding path on delivery.

### Strategy A shares discovery and partitions each distinct scope

[LinkedDiscovery](../Sources/SwiftTLA/Checker/LinkedDiscovery.swift) groups closed leaves of the same concrete machine type with matching typed configuration, legal starts and copy mode under the check's ID bounds. Within each group, a scope identifies the permitted operations, selected local claims and output cases discarded before delivery. Owners with equal scopes can share one immutable reduction.

1. [LinkedAnalysis](../Sources/SwiftTLA/Checker/LinkedAnalysis.swift) looks up each exact scope. A broader partition alone cannot satisfy a narrower request.
2. For the missing scopes, explore the union of their operations and selected local observations once. Skip unused inputs such as `restock` before executing their bodies. Keep internal steps, refusals and each possible pairing of an ordered output batch with its successor. Two replies to the same input can lead to the same state and still be distinct edges.
3. For each missing scope, [ShortestTraceSearch](../Sources/EngineModels/ShortestTraceSearch.swift) visits the rows reachable from its starts using permitted requests and all internal steps. Restrict refusals and claims to that scope. An event discarded before enqueue or passthrough can disappear from the label. The step and its successor remain. A queued event retains its payload even when the eventual handler ignores it.
4. [LinkedPartition](../Sources/EngineModels/LinkedPartition.swift) groups states directly on each restricted graph. [LinkedRelation](../Sources/SwiftTLA/Checker/LinkedRelation.swift) checks start coverage, observations and labeled successors in both directions for every source row. The union gets a partition only when an owner requires that scope.
5. Install the mapping at each owning path. The parent still executes the generated machines and the scheduler. Only histories possible with the real queues, addresses and copy lifetimes can establish a parent claim or supply its witness.

These cold cases assume compatible settings and complete discovery. Counts describe the expected work for Inventory alone.

| Wiring | Discoveries | Partitions | Inventory positions |
| --- | ---: | ---: | ---: |
| Two separate inventories, both used only for `reserve` | 1 | 1 | 2 |
| Add a third inventory used only for `remove` | 1 | 2 | 3 |
| Two callers share one inventory and use both methods | 1 | 1 | 1 |

The distinction matters even when two partitions have the same size. In [ReducedInventory](../Tests/CheckFixtures/ReducedInventoryFixtures.swift) with `debugChangesReserve` enabled, `reserve` alone can group the initial state with the empty state whose bit is one. With `remove` alone, the two empty states agree. A shared inventory serving both operations must distinguish all three states.

### Reading a check report and a reduction receipt

The [check report](../Sources/Testing/CheckReport.swift) answers the current request. Read `outcome`, `claims`, `claimsLeftOut`, `trace` and `witnesses` for the verdict and evidence. A concrete search reports `distinctStates`. A search using linked classes reports `exploredKeys` for the root and records successful concrete witness replay in `replayedLinkedWitnesses`.

The optional **`report.reduction`** is a receipt for reusable local behavior of the model passed to `#check`. A standalone check covers its full public input interface and the selected local observations. [LinkedCapture](../Sources/SwiftTLA/Checker/LinkedCapture.swift) collects alternatives during the ordinary traversal. Capture, discovery and restoration use the check's state limit per graph. A non-default limit requests concrete counting. The number of candidates and labeled edges can exceed the number of admitted states. Publication requires an exhausted search, complete local evidence, a validated relation, successful replay where required and a stored entry. When a check has already visited the rows, it verifies the saved starts, observations and every labeled edge against those rows after matching their keys. A receipt can exist even when every state remains separate. The current search supplies the verdict and state counts. When publication is unavailable, `reductionUnavailable` can explain why. The ordinary verdict still stands.

**`report.linkedRoles`** describes the members used by that check. Each declaring path has its own producers, handler, capacity, sorted `operations` when known, dependencies, reachable states, edges, classes and fallback. A member's `reduction` refers to its own scope. An enclosing graph may already use child classes. For example, the receipt for a standalone relay belongs at `report.reduction` when checking the relay and at the matching role in `linkedRoles` when checking its parent. Reuse requires matching inputs, observations and dependencies. The parent still checks its own claims.

A receipt lists the permitted `operations` and the local counts for `states`, `edges` and `classes`. It carries a relative file `handle`, its size in `bytes` and a digest of validated `behavior` when available. For linked members, `built` attributes a shared discovery to one role, `partitioned` attributes each newly computed partition to one role, and `loaded` identifies reuse from storage. Internally, `analyses` counts discovery runs and `discoveryStates` counts the states visited in those runs. Summing role sizes can count the same discovery several times. A warm hit still requires validation and may require executing steps to rebuild typed representatives.

### Local storage and recovery

The [Swift Testing child](../Sources/Testing/ModelCheckChild.swift) uses [ReductionStorage](../Sources/Testing/ReductionStorage.swift) under `.build/swifttla/reductions` in its working directory. Per-key file locks coalesce concurrent misses. The writer publishes a complete file by atomic rename. The archive stays out of the report and the application.

[LinkedScope](../Sources/SwiftTLA/Checker/LinkedScope.swift) combines the [running code](../Sources/SwiftTLA/Checker/ReductionIdentity.swift), the generated implementation digest, configuration, starts, scope, copy mode, ID bounds and [canonical child behavior](../Sources/SwiftTLA/Checker/LinkedBehavior.swift). The running code is a hash of the operating system build and the linker identity (LC_UUID or ELF build ID) of every loaded image outside the system, so any rebuild refuses earlier entries. Within one build, the key includes a child's observable behavior and not its private implementation. The reader checks length, SHA-256 integrity, the exact key and the [archived relation](../Sources/SwiftTLA/Checker/LinkedArchive.swift). It restores typed leaf values and [rebinds composite states](../Sources/SwiftTLA/Checker/LinkedBinding.swift) from current starts and recorded transitions. It explores every restored row again on the running code, and the row's observation, refusals and edges must equal the stored ones. A missing, corrupt or incompatible entry triggers a build, and a check whose witness does not replay evicts the entries it used. Without a running-code identity the store is not used. Missing identity or unwritable storage still permits in-memory analysis.

The checker uses concrete states for temporal claims, a custom state limit, a selected view, symmetry or fairness group, a global freeze, and recovery. A role can stay concrete for process scheduling, unsupported constraints, incomplete discovery or no equivalent states. Valid child mappings can still help its parent. Projection or witness replay failure triggers concrete recovery within the remaining budget. Replay uses the original machines.

The [comparison bridge](../Sources/UpstreamParity/Conformance/LinkedComparison.swift) can pass validated class encodings to the TLA+ writer for supported state-only comparisons. It checks the owner and member declarations against Gate's records. Settings, pools, refinements, symmetries, checks other than the state checks, a model without a start and a model without a linked table keep the concrete export, and the bridge returns the reason with it. A linked table the encoding refuses stops the comparison. The source-only CLI writes the concrete model.

### Parallel preparation

[LinkedPreparation](../Sources/SwiftTLA/Checker/LinkedPreparation.swift) budgets workers once for a check. The default uses the active processor count minus one, bounded to one through eight. A single job runs on the calling thread. With multiple jobs, workers take the next free index and write their result at that index. The checker passes each worker the check's ID pools and installs results in declaration order.

A wave covers at most one independent family per worker. The checker acquires cache locks in sorted order, validates available entries in parallel, then discovers each missing family's open graph once. After discovery joins, workers restrict and partition distinct scopes over the immutable graphs. This keeps at most one open graph per worker and avoids waiting for nested work inside a worker. Cancellation at the join discards the wave before writing results. A slow family can hold up the rest of that wave. Enclosing models still run after their child plans settle. This changes neither the order of the root search nor which deliveries its scheduler permits.

[LinkedPreparationTests](../Tests/TestingTests/LinkedPreparationTests.swift) holds a job open until a sibling finishes and switches their order in another run. It compares starts, projected states, transitions, ordered message batches, claim results and replay for one, two, four and eight workers. The tests also exercise the default and cancellation during discovery or reduction. [The benchmark](../Tests/TestingTests/LinkedPreparationBenchmarkTests.swift) times preparation, the root search and independent validation separately. The [summarizer](../scripts/summarize-linked-preparation.py) includes the commands for five release runs with rotating worker order.

### Evidence and limits

[TripleScopeTests](../Tests/TestingTests/TripleScopeTests.swift) exercises one discovery, two partitions and three independent positions. [UnionAnalysisTests](../Tests/TestingTests/UnionAnalysisTests.swift) checks separate owners and a shared service. [LinkedEventScopeTests](../Tests/TestingTests/LinkedEventScopeTests.swift) distinguishes events discarded before enqueue from visible queued events. [LinkedSiteClaimTests](../Tests/TestingTests/LinkedSiteClaimTests.swift) checks two selections yielding 9 and 12 root keys from 16 concrete states.

[ReductionStorageTests](../Tests/TestingTests/ReductionStorageTests.swift), [InventoryCacheTests](../Tests/TestingTests/InventoryCacheTests.swift) and [NestedCacheTests](../Tests/TestingTests/NestedCacheTests.swift) cover integrity, cross-process reuse and recovery when only a child entry disappears. [NestedChangedBehaviorTests](../Tests/TestingTests/NestedChangedBehaviorTests.swift) installs different configurations of the generated child in the same relay. Widening its private domain preserves the relay entry. Changing its reply invalidates the entry even with equal class counts. This experiment runs in one binary.

[StandaloneReductionTests](../Tests/TestingTests/StandaloneReductionTests.swift) checks the receipt for a complete leaf, a capped check, same-target typed replies, an enclosing relay and the shared inventory root. The state-only inventory check records 31 keys and 44 distinct labeled edges. The full temporal check explores 57 concrete states and publishes no reduction.

## Three ways to look at each decision

The TLC column describes the [pinned Java implementation](https://github.com/tlaplus/tlaplus/tree/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool) and its queue and fingerprint-table design. The Swift column describes the target parallel design.

| Decision | TLC implementation | Proposed ordinary Swift implementation | Required property |
| --- | --- | --- | --- |
| Distribute work | [ModelChecker creates workers](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/ModelChecker.java#L95-L124). [Worker takes a source and generates successors](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L92-L136). | Long-lived workers take ranges from an immutable current level. Each holds its level and local results. | Every eligible source has exactly one completed expansion in an exhaustive run. A worker cannot publish twice. |
| Decide which checks to run | [Worker evaluates state and action constraints, checks unseen and excluded arrivals, and checks implied actions even on revisits](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L420-L476). | A typed request selects a single operation. Only that operation runs. | Preserve every required state and edge obligation, including those at an excluded boundary. Observe SwiftTLA's current evaluation order where it affects errors, VIEW or exclusion evidence. |
| Recognize a duplicate | [Worker records a fingerprint before queueing](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L522-L545). [The table checks again under a write lock](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/fp/HeapBasedDiskFPSet.java#L251-L293). | Partition the table by identity. Coordinate each reservation in a short critical section. Retain all incoming edge observations. | One identity can consume at most one state slot. A provisional reservation does not choose the final parent, erase another edge, or make the state available for expansion. |
| Detect completion | [StateQueue waits for both an empty queue and all workers waiting](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/queue/StateQueue.java#L191-L229). | Count outstanding assignments and uncommitted results per level. Merge once all work for that level is accounted for. | No unfinished source, unconsumed result or pending reservation can be lost when closing a level. No next level and no outstanding work means exhausted. |
| Choose a failure | [The normal first-error path records a winner under the checker lock](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/AbstractChecker.java#L167-L184). | Use serial exploration order. An evaluation fault closes the run at its first occurrence. | A safety counterexample must replay. SwiftTLA additionally chooses a shortest one with the same tie-break at every worker count. |

## The search relation

For exact finite exploration, let `F₀` be the distinct admitted initial states. Let `V₀ = F₀`. Expand every source in `Fₙ` through the authored transition relation. Keep the labeled edges even when several reach the same target. Evaluate the required boundary claims on excluded arrivals. Let `Aₙ` be the admitted targets.

    Fₙ₊₁ = Aₙ ∖ Vₙ
    Vₙ₊₁ = Vₙ ∪ Fₙ₊₁

Every source in a level has a shortest path of that length. With unit-cost transitions this follows by induction. A shorter path to a fresh target would have placed it in an earlier visited set. The implementation counts initial states at level one. Trace length counts edges from zero.

This argument concerns a complete level, exact equality and state-based safety. A fingerprint match is probabilistic evidence of equality. A VIEW groups states according to an authored observation and can choose a representative with different future behavior. A depth-sensitive check, a reduced graph and a temporal lasso each need their own correctness argument. An incomplete search cannot certify absence of a violation.

## Proposed worker protocol

1. Accept a source, its stable place in the level, and the next action and choice in the generated order. Keep the concrete values in the worker. The parent records the outstanding operation. Reject a mismatched reply or a second candidate while one is active.
2. Ask for the next applicable observation. Check the action constraint on each occurrence and preserve freeze checks and fairness observations. When a VIEW is active, ask for the state constraint before consulting the representative. With ordinary identity, a known exact state can reuse its target. An excluded action still needs boundary checks.
3. Use the existing admission rules. For an inspection, ask for reachability, invariants, then any required temporal safety probe. A redirected VIEW edge needs a probe on the concrete arrival. When both stop rules apply to the same candidate, a violation takes priority over reaching a goal. Evaluation errors keep their own evidence.
4. Emit one disposition for this candidate. Retain an edge to a known state, propose a new state and its edge, discard an excluded arrival while preserving its findings, or record a failure. Owned handlers finish within this step. Swift stores the result and acknowledges it before reusing the worker.
5. Account for all sources before advancing the level. Preserve the distinction between an actual deadlock, a fully terminated process, a state with excluded outgoing edges and a failure to evaluate a successor.

The proposed reusable admission member must share the same decisions as the existing admission checks. Its progress property is per candidate, subject to the driver returning requested observations. A reusable member need not stay finished forever. An unbounded stream of duplicate candidates can prevent progress. The parent needs a finite enumeration or an explicit source-complete observation and the appropriate delivery fairness assumption.

## Resolving parallel arrivals

Use the order of the initial states and the canonical order of the preceding frontier. Within a source, preserve the declared action and choice order. Resolve a tie with the declared claim order after applying finding priority. Use this same order for equal-depth predecessors, representative selection and allocation of a limited number of state slots. Never use task completion order, table iteration order, hash order or a worker ID as a tie-break. An unordered domain needs a stable enumeration before it can provide a rank.

Suppose A and B have the same VIEW. B finishes first. Its reservation is provisional. The lower-ranked arrival A still becomes the representative. B has to receive the concrete safety probe appropriate to a redirected edge. Sorting final results cannot repair a probe that was skipped. The first parallel version can group equal identities at the level boundary before requesting representative-dependent observations. Move work earlier only if the model establishes the same effect for every interleaving.

For an unrestricted exact search, combine per-worker report minima using [TemporalOrder.prefersReport](../Sources/EngineModels/TemporalClaims.swift) with a stable rank for ties. A minimum under a total order is associative, commutative and idempotent. Include the number of replayed edges first. A deadlock on the source can be shorter than a violation on an outgoing edge. Compare same-depth arrivals with the stable ranks above. Select a canonical predecessor for each new state, retaining every labeled edge. Reuse [ShortestTraceSearch](../Sources/EngineModels/ShortestTraceSearch.swift) where the retained graph supplies the trace.

When a level is interrupted, keep the proven findings and describe the limit. Do not claim a canonical winner across unfinished work. A partially evaluated parent must never expose an edge to an unpublished state. Stop at the first required evaluation fault. Preserve the committed prefix and the attempted site. A budget cutoff, an ordinary claim violation and an isolated Swift trap each retain their own result.

## Actors and the runtime

A future parallel checker could use long-lived Swift tasks with synchronous owned decisions. An actor is useful when work has an independent lifetime or can wait on another participant. Reserve `@Linked` for real message boundaries with a defined capacity and backpressure policy. The model must account for pending messages when deciding completion.

The application runs a composition on one [MachineActor](../Sources/SwiftTLA/Runtime/MachineActor.swift). Its input run commits owned work synchronously. A scheduled task on that same actor runs linked deliveries and the turns they enable. The actor keeps the task until the drain finishes. `settle()` awaits it, but a service request may still be in flight. A receiver can refuse its next message, so quiet does not imply empty queues.

[LiveExecution](../Sources/EngineModels/LiveExecution.swift) records the input commit separately from the internal turns that spend the step budget. [Scheduler](../Sources/EngineModels/Scheduler.swift) tracks turn order. An actor stops on a failure after commitment, a failed deferred drain or an invalid service reply. A session can resume from its last committed state. [LiveExecutionModelTests](../Tests/SwiftTLATests/Engine/LiveExecutionModelTests.swift) checks these decisions and [LiveExecutionTLCTests](../Tests/SwiftTLATests/Engine/LiveExecutionTLCTests.swift) compares the bounded model with TLC.

## Future parallel exploration

A parallel root search would need to preserve the serial order of observations, findings and replay evidence. Exercise two workers competing for the last slot, two arrivals for one identity and a failure before a sibling completes. Reverse completion order and require the same winning trace. Compare performance only on runs with equivalent search results, settings and capture costs.
