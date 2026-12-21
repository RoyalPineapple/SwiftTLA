# SwiftTLA design • Automatic reduction of linked models

**Decision for the composition owner** — Compose the full specification of an `@Owned` member inside its parent. At an `@Linked` boundary, express the relationship exclusively through typed inputs and outputs. Derive the child's possible interactions from its own SwiftTLA model and the wiring of every participant in the checked composition. Retire authored reads through `look`. Never manufacture outputs from private fields. Use a smaller representation only where a checked correspondence preserves the observations needed by this check.

**Shipping scope** — The normal `#check` path automatically derives, validates and uses a smaller equivalent representation for eligible linked members. Implement the whole path including diagnostics, replay, tests, documentation and export integration. No developer switch or separate approval step. The app always executes the original Swift machines.

**Checking order** — Discover the complete wiring from the root down. Check from the leaves up, using validated child behavior to explore each enclosing model. Keep a shared instance at the level where its callers actually meet. Sections 3.1–3.7 define the algorithm, authoring rules and process semantics and section 9 specifies the required examples.

## 1. What the developer gets

**Link once, bind where needed.** Construct an instance with `@Linked var inventory = Inventory()`. Require an existing instance with `@Linked var inventory: Inventory` when no initializer builds it. Supply `Checkout(inventory: \Self.$inventory)`. For a directed result, `return` a value from the receiving action and `await` it in the requesting process. Sections 3.4–3.6 specify this extension.

Keep the existing `@TLAModel`, `@Owned`, `@Linked`, `$member.send`, `@Outputs(of:)` and claim declarations. The compiler already sees the interaction boundary. Do not require another list of events, a parallel interface declaration, a hand-written abstract model or a second check entry point. Explicit `@Refinement` retains its existing meaning.

The application continues to run the concrete generated machine. The checker may reduce what it stores and explores. Concrete execution remains available for witnesses, independent comparisons and any unsupported case. Compiler proofs remain shelved indefinitely. The deliverable is finite graph validation and product evidence.

| Boundary | What the parent gets | What stays visible |
| --- | --- | --- |
| Owned | Complete member semantics inside the parent step | Direct reads, calls, refusals, effects, nested handlers and process turns |
| Linked instance | One independent machine with its declared queues | One-way sends, addressed calls and returns, ordinary outputs and selected obligations |
| Linked binding | Typed access to a resolved instance with no additional state or queues for the alias | Actual calling process and its own pending result. The host retains ordinary event handling. |
| Linked inside owned | Reduce only at the inner link | Atomic outer calls and the actual inner delivery schedule |

This supersedes the earlier suggestion to expose `look` as additional observations. A parent can remember its sends and the outputs it actually receives. Only the child can assert facts about its own private state. Transport checks remain the scheduler's responsibility. Every selected member claim remains an obligation in its composed context. An isolated member check can see inputs its parent never sends, so an isolated counterexample needs a reachable parent witness before it is attributed to the parent.

## 2. Baseline and integration boundary

Paths below point into the shared workspace. The composition baseline is `engine-composition` at `1bf7c686`. The compiler worktree `gate-native` was at `f663cfd0` during review. Rebase the file map on the integration revision. Follow the [shared compiler handoff](SwiftTLA-one-gate-handoff.md) and [managed checker plan](../../Documentation/ManagedEngineComposition.md).

| Existing owner | Integration point |
| --- | --- |
| Compiler and CheckedModel | [MemberReader](../../Sources/GateCore/MemberReader.swift) resolves a typed send. [ModelReader](../../Sources/GateCore/ModelReader.swift) associates members, queues, handlers and delivery actions. Retain these resolved identities before flattening. Extend [transitive helper reads](../../Sources/CheckedModel/InitialOrder.swift) for observations. |
| SwiftGeneration and composition | [SystemMembers](../../Sources/SwiftTLA/Checker/SystemMembers.swift) loads typed members and settles owned effects. [SystemMachine](../../Sources/SwiftTLA/Checker/SystemMachine.swift) routes ordered requests, aligns wires, applies capacity and returns a step with outputs. Keep the existing heterogeneous storage and live actor APIs. |
| Checker | [SystemMachine+Checking](../../Sources/SwiftTLA/Checker/SystemMachine+Checking.swift) currently deduplicates by action and destination snapshot and the visitor forwards those two values. An output-sensitive reduction must observe alternatives before that loss. [ReachabilityGraph](../../Sources/SwiftTLA/Checker/ReachabilityGraph.swift) checks mapped states and stuttering. That check alone cannot certify interaction equivalence. |
| EngineModels | [SystemScheduling](../../Sources/EngineModels/SystemScheduling.swift) continues to decide scheduling and capacity. [ClaimReview](../../Sources/EngineModels/ClaimReview.swift) coordinates candidate observations. Keep existing admission, shortest trace and level completion owners. |
| Testing and TLAExport | [SystemReplay](../../Sources/SwiftTLA/Checker/SystemReplay.swift) is the witness boundary. [LinkedMemberExportTests](../../Tests/GateTests/LinkedMemberExportTests.swift) supplies a hand-derived graph and concrete TLC comparison. Preserve that comparison independently. |

**Active implementation.** In the composition worktree, extend [LinkedDiscovery](../../Sources/SwiftTLA/Checker/LinkedDiscovery.swift), [LinkedRelation](../../Sources/SwiftTLA/Checker/LinkedRelation.swift) and the authored [LinkedPartition](../../Sources/EngineModels/LinkedPartition.swift). Direct member discovery and projection are the starting point. Replace blanket exclusions for nested scheduling with the scoped checks below. Keep concrete handling for any unsupported scheduler or lifetime semantics. Extend [the normal check fixtures](../../Tests/TestingTests/LinkedReductionTests.swift) to prove the recursive path is exercised.

## 3. What to derive

The compiler resolves **what can be observed**. Model exploration determines **what can happen next**. The language of interactions has memory. If approval and refusal are mutually exclusive for a request, a union of possible replies would invent an execution that produces both. A reduced state records the distinctions needed to preserve future behavior.

```text
one-way request with ordinary outputs from a parent action or handler
    └── enqueue request in the actual inbox
            └── delivery selected by SystemScheduling
                    └── child accepts, refuses or fails
                            └── ordered outputs routed into the actual outbox
                                    └── later delivery invokes the parent handler
```

Derive a structured observation plan for each member path and checking selection. These are data responsibilities, not proposed public API names.

* Resolve sends from parent actions, processes, forwarding methods and handlers, including inputs triggered by other members. Retain argument domains, payload values and copy IDs. For dynamic cases use a sound superset. Never infer impossibility from an observed run.
* Resolve each output case, payload, routing destination and its handler. Keep order, duplicate events, sender identity and atomic batch boundaries. Treat a named `break` according to the actual routing rules. A discarded output may still accompany a state change. Preserve every event until its drop point. Keep full payloads in the first version.
* Resolve a directed return separately from ordinary output routing. Preserve the request's actual caller, operation, waiting position and result payload. Only the matching return can advance that wait.
* Separate the authored I/O boundary from checker obligations. Parent and ancestor code may use their own observations of the protocol. Preserve child claim verdicts, scheduler eligibility, errors, constraints and the transport facts needed by the checker internally. Track per-role and per-copy identities. A forbidden cross-link read is a diagnostic even in concrete checking. An unknown dependency on a valid model disables reduction.
* Include the model revision, actual settings, initial selection, input domains, binding targets, return routes, process slots, capacity, copy bounds, fairness, search options and observation plan in scope. Avoid using snapshot equality alone across configurations. Keep owner-specific facts in the installation context. Only facts that change local behavior or observations distinguish two leaf analyses. Validate every installation separately. Cache completed local results across checks under the rules in section 3.3.
* Compute from resolved declarations once. A declaration-only macro that lacks linked module facts cannot guess. Preserve unresolved dependencies until linking or keep that occurrence concrete. Swift and TLA+ consumers use the same decisions.

### 3.1 Discover from the trunk, check from the leaves

Start with the model named in `#check`. The trunk is that root and its actual wiring. The leaves are the components whose private dependencies are already resolved. The first pass finds who can affect each instance. The second pass carries validated behavior back up to the root. Both passes belong to one check.

```text
Discover downward                    Check upward

Application                          Application checks the real routing
  Checkout                             ^ Checkout behavior
    Payments                           |   ^ Payments behavior
  Warehouse                            ^ Warehouse behavior
  Inventory                            ^ Inventory behavior (one instance)

Checkout  ---- reserve ---->  Inventory  ---- result ---->  Checkout
Warehouse ---- remove ----->  Inventory  ---- result ---->  Warehouse
```

**Pass 1. Resolve the whole checked composition.**

1. Resolve constructors and required links before constructing root starts. Walk containment from each legal root start. Record the declaring instance, member role, optional copy ID, configuration and compatible starts. Use the existing lifecycle rules for dynamic members. A type, a local role name or a copy ID alone cannot identify an instance across containers.
2. Follow the actual data flow through actions, processes, forwarding code, output handlers and queues. Record which producers can cause a send to each destination and where each reply can go. Keep paths through owned code inside their original atomic step. Resolve cyclic forwarding dependencies to a stable conservative set of possible messages. If precise inference stalls, use the complete finite typed domain where available.
3. For each instance, combine all producers' possible requests and all consumers' required observations. Include selected descendant claims, start correlations, routing, scheduling and transport dependencies. Record which messages cross each candidate boundary. Preserve the distinction between an independent input to the root and a message that must arrive on a wire.
4. Locate the smallest existing enclosing composition that contains the instance, its participating callers and the routing needed to connect them. Keep dependencies crossing a smaller boundary visible there. Never move a declaration, insert a router, or change atomicity to optimize a check. If a valid dependency cannot be resolved, keep the affected boundary concrete.

**Pass 2. Carry behavior up from the leaves.**

1. Group eligible leaves by checked type and compatible local semantics. Plan the distinct scopes first. Explore one graph covering the missing scopes in each group. From that graph derive one validated reduction per distinct scope using sections 4–6. Share a result across every occurrence that requests the same scope. Reuse eligible results across checks under section 3.3.
2. Pass up legal starts, the mapping to classes, labeled transitions, refusals, claim observations, scheduling facts and enough concrete evidence to replay each choice. A passing invariant alone says nothing about which replies the caller can receive. Preserve failures and goals as observations until the enclosing search establishes reachability.
3. Explore the next enclosing model with those child mappings installed in its search keys. Execute its real actions, owned calls, linked deliveries and handlers on concrete witnesses. A message crossing its boundary stays on the corresponding edge. Its private descendants can now contribute smaller state spaces to this exploration.
4. When this enclosing model is itself linked, capture its complete interaction graph and validate a reduction of that graph in turn. Keep any requests to a shared sibling and the corresponding incoming responses visible. Repeat up to the root. The root resolves the selected claims over reachable executions. It needs no further summary for an imaginary caller.

### 3.2 One instance can have several callers

Application constructs Inventory once and supplies `\Self.$inventory` to both Checkout and Warehouse. Each caller invokes the same service through its own `@Linked` requirement. A returned result goes directly to the waiting caller. The application handles any independent Inventory events. Section 3.4 names the application `Store` in Swift.

| Wiring | What the check stores |
| --- | --- |
| Checkout and Warehouse each construct their own Inventory | Two independently evolving states and queues. Compatible declarations share discovery. They share a reduction only when their inferred scopes match. |
| Application binds both callers to its one Inventory | One current Inventory class or concrete state, shared by every route to that instance. Keep each declared queue exactly once. |
| Both address the same live dictionary entry | One state for that owning path, role and active ID. Different entries evolve independently. Respect removal and recreation even when the ID is reused. |
| Check Checkout separately | Bind its Inventory in a small test composition. A standalone root with an unsatisfied link is invalid. The full-system claim still requires the root including Warehouse. |

Separate constructors never alias. Sharing follows explicit projected paths, including forwarded bindings. Equal types, names and configuration values imply no sharing. No global registry or synthetic environment is involved. Existing parent-mediated systems that explicitly send in an output handler retain their authored hops and handlers. Keep the [manual Store example](SwiftTLA-SharedInventory.swift) as a compatibility fixture. Its output-driven actions have a different schedule from the process example below.

**Worked example.** Start Inventory with one unit. Checkout can reserve one unit. Warehouse can remove one damaged unit. Inventory accepts both requests and replies with either success or an explicit unavailable result. The application allows both orders.

| First delivered to Inventory | Second delivered | Required result |
| --- | --- | --- |
| Warehouse removes the unit | Checkout reserves | Removal succeeds and Checkout receives unavailable |
| Checkout reserves the unit | Warehouse removes | Reservation succeeds and Warehouse receives unavailable |

The independent Checkout summary retains its request and its response handling. It never advances a private copy of that shared stock. Only the enclosing composition advances Inventory when the real scheduler delivers a request. One success changes both callers' future possibilities. Two successes are unreachable without a restock. For two separately declared, initially stocked inventories, both successes must remain possible.

Retain the actual inbox order, outbox order, capacity, blocked sends, refusal behavior and reply destinations. A common inbox receives messages in enqueue order. Distinct upstream queues still interleave under the scheduler. Do not concatenate them into an invented global order or grant each caller a fresh copy of the shared capacity.

### 3.3 Cycles, incomplete reductions and reuse

Distinguish a request and its reply from a recursive dependency in the checking plan. Opposite message directions are ordinary interaction labels. A client can be summarized before its peer if every interaction with that peer remains explicit. If candidate summaries still depend on one another, group the mutually dependent components at their enclosing composition. Explore the group together with the existing scheduler. Reduce only its external boundary where eligible. Never assume a peer's result to establish that same result.

Record the dependencies of each installed mapping. If a leaf stays concrete, its parent can still use other validated children. If a parent cannot shrink, keep its own state and any valid child reductions the requested evidence permits. If an installed mapping later fails validation or replay, invalidate every enclosing result derived from it. Resume with sound keys by rebuilding the affected search from compatible starts within the remaining budget. Unaffected tables can survive. An unsupported or interrupted check must retain its ordinary outcome.

Report each scope by full path, including the owning path of a shared instance, participating routes, immediate input graph size, resulting class count and any fallback. Count discovery once per graph, partition and validation once per distinct scope, and installations per instance. Distinguish an enclosing graph already using child classes from a fully concrete graph. Report actual root exploration separately. A smaller graph alone cannot establish that the check ran faster.

#### Eager preparation of independent leaves

**Design decision.** Resolve the composition from the root once. Prepare eligible leaves as soon as their inputs, observations and dependencies are known. Allow independent preparations to overlap within a shared resource budget. Run the existing parent search after its dependencies settle. Developer syntax stays unchanged.

The [checker](../../Sources/SwiftTLA/Checker/LinkedDiscovery.swift) groups compatible closed leaves before preparing their parents. [One worker budget](../../Sources/SwiftTLA/Checker/LinkedPreparation.swift) limits the number of open graphs per wave. [Preparation](../../Sources/SwiftTLA/Checker/LinkedAnalysis.swift) first explores independent misses concurrently. Once those discoveries finish, it distributes the distinct scope reductions across the same workers. That second phase can overlap reductions even when there is just one graph. Completed results return in declaration order. Parents bind the results to the instances that requested them.

**Graph size.** Discovery, [standalone capture](../../Sources/SwiftTLA/Checker/LinkedCapture.swift) and [restoration](../../Sources/SwiftTLA/Checker/LinkedScope.swift) use the ordinary check’s state budget. Count unique admitted keys after projecting child states, including keys admitted before an interrupted row finished. Fanout alone cannot reject an otherwise complete graph. The limit applies per graph. Multiple graphs can be live at once, and their memory depends on edges, payloads and retained evidence. Explicit nondefault concrete count requests still require concrete keys. A cancelled or incomplete graph supplies no reduction. [Budget tests](../../Tests/TestingTests/LinkedBudgetTests.swift) cover both sides of the former 64-state threshold, wide requests, cache recovery and the concrete control.

**Root search.** For eligible composed machines, [workers](../../Sources/SwiftTLA/Checker/RootExpansion.swift) evaluate independent sources from the current breadth-first layer. Each source records its ordered outcomes and effects separately. The [existing controller](../../Sources/SwiftTLA/Checker/MachineValidation.swift) consumes them in source order. It alone admits keys, records predecessors and advances the layer. The [isolated checker](../../Sources/Testing/ModelCheckChild.swift) retries a signal during speculative work with a serial concrete search. A speculative failure from a later source cannot supersede a shorter decisive trace. [Order and replay tests](../../Tests/TestingTests/RootSearchTests.swift) exercise parallel completion and compare against a serial traversal.

The [overlap tests](../../Tests/TestingTests/LinkedPreparationTests.swift) force opposite completion orders. The [benchmark](../../Tests/TestingTests/LinkedPreparationBenchmarkTests.swift) compares one, two, four and eight workers within the same implementation. Report time to prepare the leaves separately from time to prepare and search the root. On a warm hit the checker restores and validates evidence, so it can spend time even when discovery and partition counts are both zero.

**What travels upward.** A successful internal `LinkedSearch.Table` contains ordered keys, the [validated relation](../../Sources/SwiftTLA/Checker/LinkedRelation.swift) and a projection to concrete representatives. `LinkedCheckScope` reports counts, dependencies and route information. A printed report, one recorded turn or a successful verdict lacks the alternatives needed to assemble a parent.

1. Resolve aliases by owning path and live copy. Union every caller’s requirements at that owner. Group compatible independent owners for discovery. Deduplicate their normalized scopes before scheduling reductions. If Checkout and Warehouse both bind Store's Inventory and Store also links Payments, prepare Inventory and Payments concurrently. Store with only one shared Inventory has one discovery and one reduction.
2. Schedule each discovery once when its children are ready. Its independent reductions can run concurrently over the immutable graph. Release that graph after its last consumer finishes. Start ready parents without waiting for unrelated leaves. Use the same discovery, validation and fallback code for one worker or several. Give each task immutable inputs, the correct configuration and ID pools. Bound simultaneous work and retained graph memory for the whole check. A parent awaiting dependencies occupies no worker. Coalesce real dependency cycles at their enclosing scheduler. Request and reply edges alone do not form preparation dependencies.
3. Return the validated reduction from the checker to the enclosing check. Allow the checker to persist that same result. Publish only validated complete results. Return a concrete decision for unsupported or unprofitable reductions, preserve any valid descendants and propagate cancellation. Charge discovery, including discarded work, once. Never infer that an incomplete child has no transitions. Assemble reports in declaration order regardless of completion order.
4. Use tables to project keys while the generated machines and the scheduler continue to take the real steps. The parent owns reachable interleavings, capacity, caller identity, pending messages and shared claims. Instances with identical local semantics and equal scopes share the immutable reduction and keep separate state positions. Preserve one actual Inventory for all aliases. Keep temporal checks concrete under the current selection rule.
5. Before reusing a result in another check, bind it to the checked model and compiler semantics, starts, configuration, finite input domains, observed claims, routing, capacities, copy and lifetime policy, and the validated behavior each linked child exposes to this check. Stop propagation wherever that behavior stays equal. Rebind and validate against the current model. Live Swift representatives cannot simply be deserialized as a new run's state. Measure cold and warm checks separately, including validation and disk costs.

**What can be shared.** Use the checked concrete type as the first grouping key. Within one root check, compatible occurrences share a single discovery even when their callers use different subsets. Group by concrete type, behavior-affecting configuration, legal starts, ID domains, constraints and scheduling assumptions. For discovery only, union the required typed input values and local observations of missing scopes within each group. Preserve correlations between operation, payload and caller. Keep the distinctions needed by any consumer. Only combine claims that can be evaluated safely as local observations. Leave incompatible scopes separate. For a composite also include the local wiring and child analyses. Use exact equality. Never use snapshot equality across configurations. The [same Inventory type](../../Tests/TestingTests/ReducedInventoryFixtures.swift) produces two classes or three depending on `debugChangesReserve`. A type-only cache could hide a double grant.

**What a parent consumes.** For each local state and input or internal action retain the set of possible pairs of ordered output batch and successor class. Preserve the correlation between them, plus starts, observations, enabledness and refusals. The parent applies its own reachability restrictions. A full input domain may serve several owners if a parent still controls which inputs actually occur. Keep a complete identity mapping reusable when no states merge. Avoid materializing a second behavior graph just to report it.

**What stays local to the owner.** Bind relative interaction labels, predicate positions and witness paths at installation. The current [discovery code](../../Sources/SwiftTLA/Checker/LinkedDiscovery.swift) already uses local interaction labels and groups equivalent closed leaves within one check. Preserve that separation across runs. Leave actual queue contents, return addresses, copy lifetimes and current class with each occurrence. A service whose response depends on a caller must retain that input distinction. Reject incompatible substitutions. Charge shared work once even when reports contain several roles.

Run the same cases with serial and bounded parallel preparation, forcing opposite completion orders. Compare all projected initial states, labeled edges, verdicts and replay. Assert one discovery, one reduction and one state slot for two aliases. Require one discovery, one reduction and two state slots for two identical declarations with equal scopes. Require two discoveries for incompatible settings of the same type. Assert overlap for two distinct independent jobs. Change a binding and require a fresh route check. Exercise cancellation, a rejected child and a memory limit. Record peak memory, elapsed time, total child work and critical path separately from root keys. A chain provides no sibling parallelism. See the [research agenda](SwiftTLA-research.md) and [scaling evidence](SwiftTLA-research-scaling.md).

#### The checker returns a reusable reduction

**Decision.** Explore once per compatible group and minimize once per distinct inferred scope. Return the result directly to the parent. Allow later checks to load the same result from a disposable local cache. Keep one analysis operation for a standalone leaf, a leaf reached through composition and a composite eligible for reuse. The cache owns storage only. Ordinary Swift generation never runs exploration or embeds a transition table in the application.

**Return value.** Keep verdicts and witnesses in the existing report. Alongside them, return the optional validated reduction for the model that was checked, with scope and a reason if unavailable. An internal parent can consume the table immediately. Across the [Swift Testing child boundary](../../Sources/Testing/ModelCheckChild.swift), return a small reference and summary when a cache entry exists. Keep the large payload out of normal report serialization. Parent checks resolve this automatically. Developers need no new annotation, cache key or manual threading of reports.

The [native report](../../Sources/SwiftTLA/Checker/CheckReport.swift) can already carry an exhausted graph. Exhaustion alone does not establish that it captured every input, refusal, internal step, ordered output and selected local observation required by the parent. Collect that information in the existing traversal when preparing a reusable result. Do not rediscover a graph merely to populate a cache. Publish only after validating both directions of the relation and start coverage. An early stop, unknown input domain, invalid projection or failed replay cannot yield a reusable result for that scope. A complete identity partition can record that there was nothing to merge. The cache never supplies a parent's verdict.

**Two cache decisions.** The checker uses the generated Swift hash to decide whether to reanalyze a model. Its parent uses the validated behavior of that model to decide whether to reanalyze the composition. Compute both identities from the existing artifacts with the existing SHA-256 tooling and a versioned deterministic encoding.

1. Include the qualified type and generated Swift digest. Cover authored bodies and relevant build settings when expansion alone does not represent the executable logic. Take these facts from the existing generation path. Avoid regenerating code to compute a key.
2. Include the transitive implementation dependencies evaluated locally, plus runtime, reduction and format versions. For example, [CallSlot](../../Sources/SwiftTLA/Engine/CallSlot.swift) calls [AdmissionRules](../../Sources/SwiftTLA/Engine/AdmissionRules.swift). A change to that helper must invalidate CallSlot even if its own Swift is unchanged. For a composite include its local wiring, owned code and the behavior identities of linked children whose effects are fully captured at the boundary. Exclude transitive implementation hashes across those validated boundaries. Retain direct dependencies on any shared code the parent itself executes. Keep an unrelated parent's name out of a closed leaf's key.
3. Within that identity match the actual configuration, legal starts, input and ID domains, local observations and any relevant policy. Require exact agreement on behavior-affecting settings. Look up each exact normalized scope separately. A complete source graph covering a superset can supply the missing rows for a narrower scope. A broader partition alone does not count as a hit for a narrower scope. A difference in caller address alone is bound at installation. If inputs or predicates depend on the caller, preserve the difference. Compare coverage explicitly. A process-local type identifier or the [declaration token checksum](../../Sources/GateCore/GateRecord.swift) alone is insufficient.
4. If the required identity cannot be established, retain in-check grouping and skip disk reuse. If the boundary is incomplete or a requested check requires concrete state, keep the concrete dependency and recheck as needed.

**Stop at unchanged behavior.** Reanalyze a changed Inventory and validate its new relation against its own current graph. Compare the parent-visible starts, input domain, required observations, scheduling eligibility, refusals and complete labeled successor sets, including ordered outputs, internal steps and reply semantics. Preserve any binding of a parent start to a child class. Equal class counts alone are insufficient.

* Compare the reduced graphs independently of discovery order. [LinkedRelation](../../Sources/SwiftTLA/Checker/LinkedRelation.swift) assigns class numbers in encounter order. Use stable labels and deterministic class numbering for the boundary encoding or validate an exact correspondence between classes. Verify the matched content after lookup. Exclude private concrete rows, representative choices, source locations and witness paths from the behavior identity.
* If Inventory's boundary still matches, reuse Store's abstract analysis under the same local scope. Rebind the current projection, representatives and evidence. Regenerate concrete comparison rows and replay requested witnesses on current code. Never publish an old trace against changed implementation details. If binding or replay fails, follow concrete recovery. A newly failed child claim must still be reported in its applicable scope.
* Only a change to the validated behavior under Store’s inferred scope requires reconsidering Store when its own logic, wiring and check request are unchanged. Repeat at each enclosing boundary. A failed validation still invalidates dependent evidence under section 3.3.

#### Strategy A. Explore once and reduce directly for each distinct scope

**Decision.** Plan from the checked wiring before discovery. Compute the coarsest strong bisimulation for each distinct set of required observations and legal inputs. Compatible instances with the same requirements share the result. The union across independent owners determines what to explore. Only build a union reduction when an actual owner requests that scope. Keep standalone checks available for independent requirements. [Lang’s work on automatic interface generation](https://cadp.inria.fr/publications/Lang-06.html) gives background on deriving environmental constraints.

1. **Resolve owners.** For one real instance combine all possible producers, forwarded requests, external inputs, initial queued messages and consumers. Get operation and payload facts from checked calls and sends and the [route ledger](../../Sources/SwiftTLA/Checker/LinkedTopology.swift). Include a safe broader domain for unresolved inputs or keep the boundary concrete. A past trace cannot establish absence.
2. **Deduplicate requests.** Within each compatible group, normalize local input and payload domains, observable effects and their order, selected local predicates, refusal and scheduling observations, starts and any caller distinctions that influence behavior. Preserve correlations. Rebind incidental names and absolute paths locally. Equal scopes point at one job and one result. Route each cache hit to its owners. Plan only misses, including concurrent misses, for the remaining work.
3. **Explore once.** Use the union of missing scopes to restrict external candidates before executing child actions. Keep full outcomes, including internal alternatives, refusals, errors, ordered batches, claims and targets. Capture every legal start. Treat the completed graph as immutable. Never execute a child again merely to produce another partition. A history combining inputs of different owners establishes no parent verdict. Incomplete discovery, a trap or an exhausted budget requires safe recovery with the original checking semantics.
4. **Build a view per scope.** Starting at that scope’s legal starts, follow permitted requests and all autonomous moves. Restrict refusals to the same input domain. Retain every outcome of a retained step. Compute reachable rows under that restriction and remap their targets. Remove an output distinction only where the [router](../../Sources/SwiftTLA/Checker/SystemMembers.swift#L294) discards it before any observable effect. Keep the step and its successor even when nothing is delivered. Preserve admission, queue effects, ordered delivery, forwarding, directed replies, copy lifetimes and selected claims. Retain uncertain distinctions.
5. **Minimize independently.** Start each partition from its own required observations, never from another scope’s classes. Run the same partition model on every view. Validate starts, observations and both directions of every row against the applicable original outcomes. Retain the source index mapping for concrete replay. Publish one immutable result per validated scope. Failed validation or a missing key triggers concrete recovery for affected dependencies. An unprofitable identity partition is still useful evidence.
6. **Install by owner.** Bind the matching table to every compatible instance requesting it. Each independent instance keeps its own position, queues and reply addresses. All aliases of a shared instance advance one position through the real scheduler. Compare the old and new behavior for each scope separately. Reuse unchanged parent analyses after successful rebinding and replay. Recheck affected parents on changed or inconclusive results. Keep child failures visible and repeat upwards. Widening a scope requires coverage of the newly requested behavior.

**Implementation.** [Leaf grouping](../../Sources/SwiftTLA/Checker/LinkedDiscovery.swift) identifies equivalent closed leaves and their distinct operation and property selections. [Scoped analysis](../../Sources/SwiftTLA/Checker/LinkedAnalysis.swift) prepares cache misses and uses the generated [shortest trace search](../../Sources/EngineModels/ShortestTraceSearch.swift) without a goal to enumerate the reachable rows of each view. [LinkedPartition](../../Sources/EngineModels/LinkedPartition.swift) groups those rows. [LinkedRelation](../../Sources/SwiftTLA/Checker/LinkedRelation.swift) independently checks the result. Retaining full outputs and payload domains is conservative where finer observation facts are unavailable. The [three-instance test](../../Tests/TestingTests/TripleScopeTests.swift) checks reuse, class memberships and agreement of projected reachable states across concrete, cold and warm runs.

| Cold check with compatible configurations | Discoveries | Reductions | State positions |
| --- | --- | --- | --- |
| Foo and Bar each own a separate reserve-only Inventory | 1 | 1 | 2 |
| Add Baz with a separate remove-only Inventory | 1 | 2 | 3 |
| Checkout and Warehouse bind one Inventory and use both methods between them | 1 | 1 | 1 |
| Add that shared Inventory to Foo, Bar and Baz | 1 | 3 | 4 |

**Regression.** Use [ReducedInventory](../../Tests/TestingTests/ReducedInventoryFixtures.swift) with `debugChangesReserve` enabled. Name the initial state A, exhausted with bit zero B, and exhausted with bit one C. With just the specified requests and replies visible, reserve alone groups A with C. Remove alone groups B with C. Both together distinguish all three. Check the actual memberships and transitions, since class counts cannot distinguish the two narrow results. The shared instance must retain the witness where remove chooses bit one and reserve then grants again. Compare to concrete searches and replay. Ensure separate instances can evolve independently.

With the flag disabled the two exhausted states merge even under both methods. A remove-only cold check must execute no reserve candidates. Widen the wiring and reject stale narrow coverage. A change to reserve alone must leave remove-only parents reusable if their scoped behavior is unchanged. Check that a warm scope remains reusable when another is cold. Exercise a dropped event, an enqueued event whose handler ignores its payload, an autonomous move that changes the next reply and an out-of-scope refusal. Count graph explorations, partitions, validations, cache hits, installations and actual parent searches separately.

**Storage and recovery.** Use the existing in-check grouping before lookup. Coalesce concurrent misses per key. Write complete immutable entries atomically under checker-owned local build storage. Store stable local values, class mapping, starts, labeled successors, observations and replay information. Never serialize live Swift representatives. On load validate identity, payload integrity, structure and current binding compatibility. Rebuild on missing, stale, unsupported or corrupt data. Bypass invalid entries during concrete recovery. An unwritable cache must leave checking usable. Keep temporal and other unsupported requests on their concrete path. Never let a cached reduction silently drop a requested claim.

**Acceptance.** Exercise two equal declarations, aliases, another parent and a fresh checking process. Expect one cold discovery per compatible group, one partition per distinct scope and no new discovery or partition on validated exact warm hits. Changing only Checkout should reuse Inventory. Change private Inventory bookkeeping and permute discovery order. Require a fresh Inventory analysis, zero new Store or Application explorations for compatible reductions and replay on the new code. Change one reply while preserving the number of classes. Require a Store miss, then reuse Application if Store's own boundary remains equal. Change the Inventory helper, `debugChangesReserve`, the ID domain or an observed predicate and verify the affected miss. Check concurrent writers, interruption, truncated data, swapped payloads and cache deletion. Compare cold, warm and cache-disabled verdicts, labeled edges and concrete replays, including a deliberate double grant. Count analyses, loads and actual discovery work separately. Record elapsed time, memory and disk bytes. Verify unchanged generated application source and no reduction data in the shipping target.

### 3.4 Reuse `@Linked` for creation and injection

**Decision.** `@Linked` gives the same message-only access in both cases. The source of initialization determines instance identity. Construct a model to create an instance. Pass a projected key path to bind an existing one. Keep `@Owned` for full incorporation. Add no `@Binding`, `@ModelBinding` or public transport type to the authoring vocabulary. SwiftUI's `@Binding` remains usable in the same file.

The following is the target authoring surface. It requires compiler, macro, execution and export changes. The example uses two independent one-shot client processes. Only one unit is available. The recipient of a reply is the process that invoked the operation.

```swift
@TLAModel
struct Store {
    @Linked(capacity: 2) var inventory = Inventory()
    @Owned private(set) var checkout = Checkout(inventory: \Self.$inventory)
    @Owned private(set) var warehouse = Warehouse(inventory: \Self.$inventory)

    @Invariant var noDoubleAllocation: Bool {
        !(checkout.reserved && warehouse.removed)
    }

    @Invariant var successRequiresAnswer: Bool {
        (!checkout.reserved || checkout.answered) && (!warehouse.removed || warehouse.answered)
    }

    @Invariant var exactlyOneAfterBothAnswers: Bool {
        !checkout.answered || !warehouse.answered || checkout.reserved != warehouse.removed
    }

    // Both processes start once. Check with fair process turns and wire delivery.
    @Temporal var completed: TemporalProperty {
        .eventually(checkout.answered && warehouse.answered)
    }

    @Reachable var checkoutWins: Bool {
        checkout.answered && warehouse.answered && checkout.reserved && !warehouse.removed
    }

    @Reachable var warehouseWins: Bool {
        checkout.answered && warehouse.answered && warehouse.removed && !checkout.reserved
    }
}

@TLAModel
struct Inventory {
    private(set) var available = true

    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }

    @Action mutating func remove() -> Bool {
        let accepted = available
        available = false
        return accepted
    }
}
```

```swift
@Fair @TLAModel
struct Checkout {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var reserved = false

    @Process private mutating func buy() async throws {
        reserved = try await inventory.reserve()
        answered = true
    }
}

@Fair @TLAModel
struct Warehouse {
    @Linked var inventory: Inventory
    private(set) var answered = false
    private(set) var removed = false

    @Process private mutating func reportDamage() async throws {
        removed = try await inventory.remove()
        answered = true
    }
}
```

Keep the [four declarations](SwiftTLA-SharedInventoryAsync.swift) and [Swift Testing assertions](SwiftTLA-SharedInventoryAsyncTests.swift) in separate files in the same test target. Pass just the declarations to `swifttla-export`. Run `try await #check(Store.self)` and inspect the result of each named claim. The two reachability claims require two distinct completed outcomes. Only the trace tells us which request was served first. Match each accepted front to the result, delivery and resumption of that exact caller. The first served must get true even if the second caller resumes first. Swapping the two answers can satisfy **every property above**. Exercise that fault against the trace check.

The [one-shot example](SwiftTLA-SharedInventoryAsync.swift) has two autonomous processes, a service that always accepts and no removal. Require weak fairness for each continuously enabled process turn and wire delivery. Inspect the selected identities on both backends. Include a fair completion and a run with the relevant fairness removed where a pending answer can be starved by stuttering. For the [externally driven example](SwiftTLA-SharedInventory.swift), callers may never submit. Check each request leads to its answer and exhibit each trigger. A repeated client needs a fresh obligation per live call. An old `answered` bit cannot acknowledge a new request.

**Resolve the initializer once.** Extend the checked member record with a resolved source, either a constructed instance with settings and capacity or a required link with its expected model type. Resolve each requirement to a particular target at the use site. Keep the same child reusable in multiple compositions.

| Authored form | Resolution |
| --- | --- |
| `@Linked var inventory = Inventory()` | Construct an instance at this role. |
| `@Linked var inventory: Inventory` and an authored `init` that assigns `inventory = Inventory(stock: stock)` | Construct here using the existing configuration rules. |
| `@Linked var inventory: Inventory` with no construction in the declaration or authored initializer | Require the containing model to supply the link. Generate a required labeled initializer argument. Never default-construct Inventory. |
| `Checkout(inventory: \Self.$inventory)` | Bind Checkout's requirement to this enclosing instance's projected Inventory. |
| `Shop(inventory: \Self.$inventory)` followed by the same forwarding expression inside Shop | Follow the chain to the original instance. Add no machine, queue, turn or reply handler in Shop. |
| Two separate constructors with equal settings | Create two independent instances even if both use the same validated table. |

A member default cannot read `self`. Use `\Self.$inventory` as a typed reference to a declaration. Generate a generic initializer parameter accepting a key path from an enclosing root to the projected endpoint of precisely the requested model. Swift checks its value type. The checked reader must additionally verify the actual enclosing root, the declared linked role and the resolved chain. Accept a direct projected member path, including forwarding through a required link. Reject arbitrary computed key paths, private field access and runtime rebinding. Resolve paths to stable model identities before exploration. Never serialize Swift key paths, addresses or closures as state.

The generated initializer includes ordinary settings and required links. If a custom configuration initializer is present, preserve its settings and local constructors and synthesize the binding-aware construction path using the same resolved plan. Initialize all backing fields on every construction and loading path. Never expose a runnable initializer that skips a required link. Bindings are immutable wiring. Reloading a snapshot, generating a refinement mapping or reconstructing a witness must recover the same target without copying its model value into the caller.

Report the declaration and offending use for missing, duplicate, mismatched or cyclic bindings. A binding chain must terminate at exactly one constructor. A cycle of messages between constructed instances is legal. Reject capacity on a required link, construction plus injection, an unbound root and passing an owned model as a link. To check a client separately, give it a small enclosing model that supplies its dependency. Keep existing keyed instances and their actual lifetimes. A fixed link cannot silently change to another live dictionary entry. Dynamic selection still goes through the existing addressed operations.

### 3.5 Route a return to the process that called

**Decision.** An atomic `@Action` may return one supported typed value. A process requests that value with `try await inventory.reserve()`. A successful action returns exactly once on every accepted branch. Its result has one destination. No extra response enum, `reply` function, callback or forwarding handler is required.

| Source expression | Meaning |
| --- | --- |
| `try $inventory.send(.refresh)` | Existing one-way send to a Void action. No pending result. |
| `let ok = try await inventory.reserve()` | Enqueue a request, suspend this process, receive its typed result and resume at the next process position. |
| `return false` | Successful delivery with a negative application answer. Consume the request and enqueue that answer. |
| `outputs.stockChanged(...)` | Existing event addressed to the declaring parent's handler. It neither completes a call nor broadcasts to bindings. |
| `try #when(available)` fails | The queued action is refused. Retain the front and existing refusal finding. Never synthesize a negative answer. |

A request can produce ordinary outputs as well as a result. Enqueue the ordinary routed outputs in their existing order followed by the directed return at the action's return point. Apply normal drop rules only to ordinary events. Commit the successor and the entire admitted batch together. An event emitted later by an independent process has no implicit caller. Delayed workflows that need further work after an action completes use explicit protocol messages. Never retain a global last sender.

Keep ordinary actions and steps synchronous. Permit linked value calls at a checked process suspension point, including an equivalent supported procedure position. Diagnose an unawaited value call, a one-way send to a result action, awaiting a Void send, a missing result, a type mismatch or suspension inside an atomic action. A direct local or owned call returns synchronously in its existing atomic step. Preserve existing Void input behavior and avoid silently discarding an externally requested result.

**Swift implementation.** Support a private mutating instance process for implicit steps and preserve the private static process form for existing programs. Type-check a linked invocation against its action signature. Resolve it as a queued operation in checked process code, keeping ordinary synchronous linked access unavailable. Ensure the Swift type-checking surface accepts the instance spelling without making direct reads legal. Generate process positions, pending values and resume actions. Never keep global mutable inventory, a Swift continuation or a separate Swift task in the model. Exercise the macro-expanded program with mixed SwiftUI imports.

### 3.6 Transport, identity and replay

```text
Checkout.buy            -> reserve [caller Checkout.buy]           -> shared inbox
Warehouse.reportDamage  -> remove  [caller Warehouse.reportDamage] -> shared inbox

Inventory outbox, if Checkout's request arrives first
    1. result(true)  -> Checkout.buy
    2. result(false) -> Warehouse.reportDamage
```

1. **Send.** Resolve the service from the binding chain. Capture the actual caller at the invocation site. Record its root-relative instance path, live copy identity where applicable, process or family member, and call site. Use the existing process position and one finite pending slot per sequential process instance. Include the expected service and operation in the pending record. Distinguish the caller's address from the destination and from the owner of the enclosing step. An explicit forwarding action that issues its own call becomes the caller. Merely forwarding a binding never does.
2. **Suspend.** Admit the request to the existing shared inbox and enter the waiting position in one step. If the inbox is full the step waits with no pending slot allocated. A waiting process cannot repeat the call. Other eligible callers, actions and deliveries continue under the scheduler. No new scheduling privilege or fairness assumption follows from awaiting.
3. **Execute.** Deliver the front under the existing rules. Carry the return address from that exact message into the directed result. Evaluate the original generated action once for each candidate alternative. Preserve argument values, state writes, ordinary outputs and return as one outcome. A full outbox blocks according to the existing rules. A batch that cannot fit even when empty retains the overfill finding. A trap remains a finding with its original prefix.
4. **Deliver.** Use the declaring instance's real outbox and capacity. Match the destination, live identity, waiting slot, service, operation and result type before consuming a return. On delivery, store the result in that process's checked local state and advance its position. The next authored step performs its own writes on a later eligible turn. There is no parent callback for a return. Preserve FIFO within each existing queue. Different service queues may complete in either order. Never infer the recipient from FIFO order, action name or result type.
5. **Protect lifetimes.** Never reuse a pending slot while an earlier message can still address it. One outstanding call per sequential process permits slot reuse after its unique return is consumed. For keyed copies, invalidate old return routes on removal, including requests already in a surviving service queue. A reused ID cannot receive the former occupant's reply. Preserve an accepted service effect. For a surviving request whose caller is gone, retain delivery of the request and retire its addressed result at the normal outbox turn without invoking another caller. Model that retired address explicitly with finite state. Keep the existing queue removal rules when a service itself disappears. Surface an orphaned live wait as a finding. Duplicate, forged or mismatched live returns are routing failures. Never send them to the parent as events.

Routing metadata must participate in message equality, hashing, state projection, graph labels, validation, trace serialization, replay and TLA+ translation. Keep source role and destination, copy, family index and slot distinct even for equal payloads. Validate service summaries against every in-scope address, or validate an address-independent template that always substitutes the actual caller. An unchanged service state with the same result sent to a different process is a different edge. Never reduce away which process is waiting or what it will receive.

### 3.7 Implicit steps and optional `@Step`

**Decision.** `@Action` declares a callable input. `@Process` declares internally scheduled work. A synchronous region of a process forms an implicit atomic step. Keep `@Step` for a deliberate boundary, a stable position name, reuse, `@TLAName` or `@Unfair`. An inferred step and an explicit step are both internal. Neither can become a public input or a linked operation. A synchronous helper runs in the caller's turn.

The short Checkout in section 3.4 and the following named form must have the same request, wait, return delivery and final update, up to internal position names. Also preserve existing static processes and their named positions. The instance form permits direct state writes in synchronous regions.

```swift
@Process private static func buy() async throws {
    let accepted = try await inventory.reserve()
    try await finish(accepted: accepted)
}

@Step private mutating func finish(accepted: Bool) {
    reserved = accepted
    answered = true
}
```

**Derive turns from the resolved control flow.**

1. Start at process entry or the continuation of an awaited operation. A nonempty synchronous body with no suspension runs once as one turn. Execute synchronous statements in Swift order. A synchronous branch or helper call alone adds no scheduling boundary. End the last turn at termination. Never insert an empty initial, join, return or final turn.
2. For a linked await, execute the synchronous prefix, evaluate arguments exactly once per candidate and enqueue the request in the same atomic turn. If admission blocks, none of those writes, effects or position changes commit. Suspend only that process instance. Preserve the intervening service and result delivery turns from section 3.6. Store the return in the waiting process's slot. Delivery enables its continuation and never executes the caller's business statements.
3. For `reserved = try await inventory.reserve()`, the assignment belongs to the resumed turn, together with `answered = true`. The two fields cannot be observed half updated. For `let ok = try await ...`, make the returned value available to the continuation without an extra copying turn. A direct handoff to an awaited named step enables that step immediately after delivery. A second linked await can send from the resumed turn. A blocked second send leaves the first result available and must never reissue the first request.
4. An awaited named step always runs as its own atomic turn. Commit any preceding nonempty synchronous work as one turn before it. Its following nonempty synchronous work runs in the next turn. Consecutive named steps remain separate. Existing step decisions, procedure entry and return, `Progress.pending`, loop positions, family indexing and fairness retain their existing semantics. Resolve a procedure through its own control flow. Do not equate every lexical `await` with a single scheduler transition.
5. Apply normal guard, refusal, trap, nondeterminism, output batching, owned rollback and queue rules per turn. Check invariants at committed boundaries. A refused continuation retains the result and its position. Previously committed turns are unaffected. Preserve locals live across suspension, with independent storage per process family member. Read uncaptured model state on resumption. Never hold an inout access across suspension.
6. Require every unbounded loop path to encounter a modeled suspension. Diagnose unsupported await expressions, non-model async work, overlapping access, uncapturable locals and suspension in actions, named steps or synchronous helpers at the source. Never silently split ordinary expressions or use host task scheduling. Preserve all supported existing process forms.
7. Give every generated position a deterministic identity derived from the enclosing process and resolved control location. Retain the source span for trace display. Avoid collisions with explicit names. Preserve stable named positions for authored position checks, step-specific fairness and formal labels. Apply ordinary process fairness to inferred turns. Include enabledness, position, handed values and waiting slots in native and formal state wherever observable.

**One implementation.** Extend the existing process reader, checked representation and continuation layout. Resolve the awaited operation once as a named step, procedure or linked request. Generate one synchronous executable body per inferred turn from its resolved source region. Reuse it for live execution, checking and replay. Feed the same resolved turns and continuations to TLA+ export. Do not run the authored async function as a parallel implementation.

**Repository rules apply throughout.** Remove the prototype that recognizes a particular number of statements, arity, consumer method or list of primitive return types. No additional reader for linked processes, source-string rewriting and reparsing, guessed default values, duplicate scheduler or fixture-specific branch. Gate resolves typed calls and values into CheckedModel. SwiftEmitter and TLAExport consume those decisions. Extend SystemScheduling for new runtime decisions. Keep passes pure and deterministic. Source sites serve diagnostics only. Identity and emitted names must survive whitespace changes. Use independent expected traces, including counterexamples to wrong interleaving, and real compiled clients. Follow AGENTS.md and the authoring guide. Update the process language rules and examples with the implementation. Preserve the semantic role of named steps. Static process declarations describe control flow alone, while instance processes can operate directly on model state. Both feed the same reader and executable turns. Retire any superseded spelling and migrate its callers in the same change.

**Independent Store witness.** For the [Store test](SwiftTLA-SharedInventoryAsyncTests.swift), each caller has four ordered events, send, service, return delivery and resume. With capacity two either caller can enqueue first. The shared FIFO inbox and outbox require both service order and return order to follow enqueue order. The two resumes can happen in either order after their respective deliveries. A completed witness has eight transitions and nine snapshots before any terminal stuttering.

For example, enqueue Checkout, enqueue Warehouse, serve Checkout, serve Warehouse, deliver true to Checkout, deliver false to Warehouse, resume Warehouse, resume Checkout. Between delivery and resumption the answer is stored internally and the caller's business fields are unchanged. After the first resume Warehouse has answered and Checkout has not. Reversing the two destinations is invalid even if the terminal state still satisfies the one-winner invariant. Cover the mirror image with Warehouse first. Distinguish an intended scheduling restriction from a missing interleaving by examining the actual enabled turns.

**Integration responsibility.** The compiler owner drives process syntax, control flow, checked turns, macro expansion, synchronous Swift emission, the shared interface to formal export and final integration. The composition owner drives binding and result transport, shared queue scheduling, wait and resume delivery, caller identity, nested composition, replay and the end-to-end Store fixture. Agree on the checked call-site and continuation data once. Integrate both on a common revision. Keep active work and existing compatibility coverage. Record the use case, behavioral rule, working and rejected examples and test references in the repository's construct ledger. Separate worktrees and focused tests allow parallel implementation without concurrent edits to the same files.

## 4. Capture complete behavior before reducing it

Capture the child's existing generated outcomes at its boundary. Use raw member outcomes before the outer router consumes requests. At the system boundary retain the final passed-through outputs as well. These are two observations of the same step. No second action interpreter, extra dispatch, replay to guess outputs, or scheduling implementation.

Represent an outcome with its source, typed input or inside step, member path, addressed copy, return address where present, ordered typed events and directed results, destination and original witness information. For equal source, action and target with distinct batches, keep both alternatives. Eliminate only genuinely identical alternatives for set-based comparison. A batch containing two identical messages still contains two messages. Store observation data on edges. Keep state equality independent of the last event.

Record availability for every in-scope input and the scheduler's inside-step eligibility. Preserve the difference between these cases.

| Observation | Required treatment |
| --- | --- |
| Accepted with no state change | Keep a real transition, including any outputs |
| Receiver refuses the queued front | Message remains. Preserve `NoUnacceptedMessage`. |
| Receiver accepts but routing would exceed capacity | Let the existing scheduler determine admission. Capacity blocking is distinct from receiver refusal. Preserve existing overfill diagnostics. |
| Trap or evaluation error | Keep the outcome, source location and triggering prefix. Never turn it into refusal or a missing edge. |
| Internal step without output | Retain its identity, availability and destination in the first version. |
| No matching outcome after an interrupted search | Unknown. Disallow reduction. |

For a child explored in isolation, record possible responses before applying the outer queue policy. A failure from an input outside composed reachability must neither fail the parent by itself nor disappear when that input is reachable. If a standalone trap prevents building the full table, abandon the optimization and run the original check.

## 5. Derive a finite reduced machine

**A model can be minimized before it has a parent.** For a closed finite leaf, use all legal starts and public input values for the chosen configuration. Include autonomous steps, output batches, refusals and the local observations a consumer may rely on. For a composite, apply the same procedure after binding its children. The model supplies behavior through the existing generated machine. The checker uses [LinkedPartition](../../Sources/EngineModels/LinkedPartition.swift) to compute classes and [validates the result](../../Sources/SwiftTLA/Checker/LinkedRelation.swift#L98) against the original rows. Use the same machinery if a standalone check prepares a reusable result. Current automatic discovery is scoped to linked members.

Use the full interface for a standalone request. In a known composition, derive the narrower scope first. A particular parent may rule out an input that distinguished two states. A smaller result obtained under that restriction is specific to the restricted context. An extra predicate observing private state can also require a finer partition. Never let a model assert its own equivalence or count a smaller graph as evidence that its requirements held. The first explicit exploration still pays for discovering the graph. The benefits accrue on reuse, repeated checks and construction of enclosing products.

Two states can share a class when their required observations agree and every step from either state has a matching step from the other, with the same label and destinations that again share a class. This two-way rule is **strong bisimulation**. Two stock levels can both approve the first reservation and still need different classes if only one can approve a second reservation.

Start with strong bisimulation on a complete, explicitly finite graph. Keep internal steps. This can merge irrelevant bookkeeping while preserving branching and the number of steps. Do not hide chains of internal steps. Divergence-preserving branching bisimulation, general contract substitution and a new fairness algorithm are outside this project.

1. Enumerate legal starts for the instance in the scope from section 3. Explore the union of input values from every modeled producer, nondeterministic alternatives and internal steps through the generated machine. Discovery may examine more inputs than the composition can deliver. At composition time only a legal root input or an actual modeled send and delivery can introduce that input. Never turn a discovery candidate into a spontaneous action.
2. Restrict the graph to the reachable view for the requested scope under section 3.3. Partition by equal required state observations, including claim results and eligibility. Use exact equality. A hash can index candidates but cannot establish equality.
3. For each state, compute the set of pairs consisting of a complete step label and the current destination class. Include refusals and errors in the observation or as distinguished outcomes.
4. Split each existing class by equal signatures. Repeat until no class splits. Canonically order states, labels and classes using stable model identities and formal value order. Keep deterministic witness ties independent of worker completion order.
5. The reduced initial set is the image of the concrete initial set. Each class keeps its state observations and distinct labeled successors. Retain a map from every concrete state to its class and an index for finding concrete witnesses from each source.

```text
classes = groupBy(requiredObservations)
repeat
    successors[s] = set((label(e), classes[target(e)]) for e leaving s)
    next = groupBy((classes[s], successors[s]))
    if samePartition(next, classes) then stop
    classes = next
```

A strict round splits at least one class, so there are at most N−1 strict rounds for N nonempty states. In [LinkedPartition](../../Sources/EngineModels/LinkedPartition.swift) compute each state’s signature once per round and index the first state with that exact signature. Keep the previous block in the key. Treat successors as a set so duplicates and order of enumeration cannot split a class. Order inside one output batch still matters. Reset the index at the round boundary. Preserve the final stability invariant and termination check. Measure total work and peak storage, including machine snapshot costs, before adopting a splitter worklist.

A graph can grow without bound even when the parent is finite. The current [LinkedChime](../../Tests/SwiftTLATests/Semantics/LinkedMemberFixtures.swift) increments an unrestricted counter. Its parent can ring only twice. Restricting the alphabet to `hear` does not bound the number of calls. Start with an explicitly finite fixture. For the original example retain concrete checking unless a validated parent context supplies the two-ring bound. Never infer such a bound from a sampled trace or silently saturate the real child.

## 6. Validate the candidate independently

The reducer proposes a relation. A separate validator checks that relation directly against the original outcomes, without calling the partitioner's signature builder or trusting one representative. A valid finer partition is safe. Test maximality separately against independent finite equivalence enumeration. A successful safety validation alone cannot establish that the reducer found all possible merges.

For each eligible configuration let q map the states of the current source graph to classes. Require all of the following.

1. Every source state has one valid class, every class has a source member and the initial sets match exactly under q. Preserve start correlations with the parent, including parameter and copy assignments.
2. Every member of a class agrees on every required observation, input acceptance, available internal steps, relevant error and refusal information.
3. For each source edge `s --a--> t`, require a reduced edge `q(s) --a--> q(t)` with the full label.
4. For every reduced edge `B --a--> C` and **each** source state s in B, require a matching source edge from s into C. This prevents a representative from inventing a choice available only in another history.
5. Validate the composition boundary. Equal observations and batches must lead to identical parent decisions for a fixed parent state, copy identity and queues. Use the same scheduling, delivery, claim and handler semantics. If a valid parent or checker operation can distinguish two class members through an unrepresented dependency, keep that member concrete.

**Validate each level.** For a leaf the source graph is concrete. For a linked parent the source graph may already use validated keys for private descendants. In rules 1–5, compare against every row of that immediate source graph before the new merge. Retain the child relations justifying those rows. Form each enclosing key by projecting a compatible concrete start or successor through the child mappings and then the enclosing mapping. Only combine starts that can occur together. The full witness must still run from one legal root start through the original machines.

**Check the wiring independently.** Compare the planned routes and queue owners with the resolved declarations and the concrete router before installing a shared reduction. Every modeled route must reach the same instance and queue in both executions. Reject a duplicated position, a missing producer, an extra delivery or a redirected reply. The relation validator cannot find a route that discovery omitted from both graphs. Validate the concrete request, result and waiting-process transitions even when reduction is disabled. A wiring or language error is a diagnostic. Only a failed optimization of an otherwise valid composition may fall back to concrete execution.

Why this works for the first safety scope — begin at matching starts. A parent-only step leaves related children related. A child step has a label-matching successor in both directions. The unchanged router sees the same batch and queue contents, so it admits or blocks both in the same way. The resulting states agree on the selected observations. Repeating this argument preserves finite bad prefixes within the supported scope. It depends on complete enumeration and the boundary conditions above.

Use independent hand-written outcomes and real composed runs to challenge capture itself. Corrupt candidate tables on purpose. If validation fails, discard the whole affected candidate, surface the reason to diagnostics and run the ordinary checker. An unreplayable result requires concrete rechecking. If that cannot complete, report the existing inconclusive outcome. Never issue a green verdict from an unverified reduction.


## 7. Migrate to a strict message boundary

Today [the authoring guide](../../Documentation/AuthoringGuide.md) allows a claim to inspect linked state. This design changes that rule for all authored code, including invariants, temporal predicates, helpers, views, constraints and refinement expressions. No compatibility mode, opt-out or inferred field-as-output. The internal representation may still carry typed or erased concrete state for execution, nested scheduling, refinement transport and trace reconstruction.

**Example** — The current doorbell asserts `look($chime.heard) <= bell.rings`. Keep the actual `chimed(count:)` output. The parent records the received count and checks its own state. The following illustrates the changed part of the parent.

```swift
private(set) var confirmed = 0

@Outputs(of: \Self.$chime)
private mutating func chimeSaid(_ reply: LinkedChimeOut) {
    switch reply {
    case .chimed(let count):
        confirmed = count
        outputs.chimed(count: count)
    }
}

@Invariant var confirmedNoMoreThanRung: Bool {
    confirmed <= bell.rings
}
```

This checks a delivered value. The original property could fail earlier, during the child's step. Preserve that intent separately by checking the child's counting rule locally against accepted requests and testing request and reply accounting across the channel. The parent may need a distinct progress obligation for missing replies. For duplicate identical replies, a last-value check alone is inadequate. Count deliveries or track outstanding request IDs. Keep this data finite in fixtures. Re-derive expected states and trace lengths when a fixture changes.

Use [BrokenDoorbell](../../Tests/TestingTests/ComposedCounterexampleFixtures.swift) as a positive example of parent-owned evidence. Review each old assertion for its actual intent.

| Existing use | Migration |
| --- | --- |
| Local property of the linked machine | Move to that model and retain its role-qualified finding in composed checks. |
| Cross-member relation such as two peers holding a lease | Check the actual grants and releases the parent observes. If these events do not exist, document the missing guarantee. Design real protocol messages or move the obligation to a component with authority over both resources. Never silently replace simultaneous private ownership with receipt of two grants. |
| Parent waits for progress | Record the actual request and terminal reply. Preserve correlation, legal refusals and selected fairness. Check local child progress separately if required. |
| An internal test for state loading, replay or queue alignment | Exercise the typed child, checker snapshots or an internal test fixture at the correct layer. Keep public behavior tests on messages. |
| Refinement carries an entire linked door | Preserve role, configuration, copy IDs, hidden position and queues through the existing internal transport. Do not expose a child field to authored mapping code. |

**Transport scope.** The checker still needs inbox and outbox contents, capacities, pending deliveries, refusal and idleness. Existing transport-specific tests and system diagnostics must continue to work. A parent's business rule about a linked member must use actual sends and received outputs. Do not infer private state from a quiet system. Keep transport observations distinct from authored cross-member state access. Flag any existing `isIdle` or `pendingDeliveries` use that relies on private progress for explicit review before changing its semantics.

**Files to coordinate.** In the composition baseline, inspect [LinkedDoor](../../Sources/SwiftTLA/Checker/LinkedDoor.swift), [LinkedMacro](../../Sources/ModelExpansion/LinkedMacro.swift), [ExprReader](../../Sources/GateCore/ExprReader.swift), [WiredSystemSyntax](../../Sources/Compiler/Frontend/WiredSystemSyntax.swift) and [ModelInitializers](../../Sources/ModelExpansion/ModelInitializers.swift). The generated full initializer currently calls `SwiftTLA.look` through a dynamic member key path to transfer an entire linked value. Replace that dependency with a scoped whole-member transfer before removing the public read surface. Retain the single existing refinement transport. Cover nested, optional and keyed copies, helper indirection and key paths. Diagnose at the source use, for example “The chime runs independently. Check its state inside Chime, or handle its output here.”

Inventory with `rg -n 'look[(]|dynamicMember|LinkedDoor|pendingDeliveries|isIdle' Sources Tests Documentation Demo Examples`. Classify symbols, including unrelated actions called `look`. Review the linked fixtures, outputs handlers, wire capacity, checked payloads, initializer, live machine, replay, composed counterexamples, checker fixtures, macro comments and both authoring guides. Replace each positive cross-link read and retain negative compiler fixtures for rejected uses. Coordinate this breaking authoring change with the compiler owner in one coherent migration. No silent loss of tests.

## 8. Production integration and ownership

The composition owner drives the full change. Work through the following responsibilities in dependency order, integrating and testing continuously. Coordinate shared files with the compiler owner. Preserve the active migration and the existing rules for heavy checks, publication and merges.

| Component | Implementation responsibility |
| --- | --- |
| Compiler and SwiftGeneration | Resolve instance paths, producer and consumer routes, input domains, handlers, queue owners and configuration identities once. Migrate authored linked reads and internal initializers together. Pass these facts through the existing generation boundary. |
| Composition | Build the root plan in section 3.1. Bind every route to its declaring instance, group mutually dependent checks, and capture the full label before deduplication. Use the same step outcomes for parent routing, checking and replay. |
| EngineModels and checker | Build and validate relations from the leaves up. Project nested keys, track dependencies and invalidate affected results on mismatch. Share scheduling, admission, claim review and deterministic trace selection. Keep the validator independent from the splitter. |
| Testing | Carry counts, role, fallback reason and replay evidence through the existing report transport. Verify an ordinary client using `#check` actually explores fewer keys on a reducible fixture. |
| TLAExport and comparison | Consume the checked plan and validated class relation through the existing writer. Retain concrete export as an independent comparison anchor. Exercise equivalence and deliberate defects. |

### Explore in Swift, then formalize

**Inventory first.** Run the ordinary client from section 3.4 with both implicit processes. Compare the equivalent named-step version, actual report, directed replay and exported transitions. Fix discrepancies on the shared product path. Once it works, apply that composition pattern to the engine models and regenerate their machines.

Machine generation already bootstraps the compiler and runtime. Use [the existing generator](../../scripts/generate-engine-machines.sh). Build on its committed fixed point. There is no new bootstrap project.

1. **Explore in Swift.** Get the full authoring, generated calls, routing, scheduling, checking and replay path working for Store. Use ordinary Swift to explore a decision whose model is still taking shape. Keep that implementation local to its eventual owner. Stay on the single product path and capture independent expected traces, refusals, ownership, queue contents, shortest failures and counterexamples. Do not fork the compiler reader or add fixture-specific semantics.
2. **Formalize the behavior.** Use those examples to identify the inputs, state, transitions, outputs and invariants of each decision. Extend existing engine models first. Compose related decisions with the very member mechanism used by Store. Exercise the components independently and together on small systems. Supply facts from Swift at the edges. Include conflicting replies, repeated waits, removal, guard rollback and incomplete exploration.
3. **Run the generated composition.** Generate the machines, replace each temporary policy branch at its actual production call site and remove its superseded implementation. Retain independently derived expected results as tests. Verify the generated decisions drive both live execution and exploration where applicable. Regenerate to a fixed point and run the applicable independent checks. No approval handoff between these steps.

There are two compositions. The developer declares the application topology in Store. The engine authors declare the execution and checking topology in `Sources/EngineModels`. Both go through the ordinary compiler. The model being checked supplies the actual enabled transitions and receives the selected inputs. The checker controls the search over those transitions. Never insert an instance of the checker into every state it checks.

For engine internals, use `@Owned` for policies that must settle inside one decision. Only use `@Linked` where queuing and independently scheduled work are part of the behavior being modeled. [ClaimReview](../../Sources/EngineModels/ClaimReview.swift) composes inspection and resolution this way on the composition branch. Reuse its ownership pattern. Keep one authority for scheduling and return eligibility, and compose it with the relevant exploration, admission, claim, reduction and witness decisions. Keep delivery policy out of search and search policy out of execution. Worker scheduling for exploration must never add a transition to Store.

Swift retains pure compiler passes, typed value access and the mechanics of carrying out a decision, including invoking generated bodies, storing snapshots, moving bytes and running tasks. A test must fail if a production path bypasses the relevant model. A helper declared inside an engine model alone provides no evidence that the checked transitions exercise it.

### Where composition occurs

| Composition | Who declares it | Decisions it owns | Independently checked unit |
| --- | --- | --- | --- |
| Application | The developer, in Store | Service identity, bindings, business steps and guarantees | Store with both clients and one Inventory |
| Execution | Engine authors, in `Sources/EngineModels` | Which turns are legal, which messages can be accepted, which waiter receives a result and how removal affects it | A bounded scheduler with callers, competing requests and real queues |
| Checking | Engine authors, in `Sources/EngineModels` | Which candidates to explore, admit, evaluate or replay, when a level finishes and which finding to publish | A bounded search with duplicate arrivals, a redirected edge, a violated invariant and two competing witnesses |

The compiler resolves declarations and emits the same application transitions for both consumers. The live runner takes a legal transition at a time. The exhaustive checker requests all enabled alternatives from the same execution semantics. It must not hardwire the live runner's tie-break into exploration. Worker completion order cannot become application behavior. The execution model does not depend on a live copy of the checker. A check of the checker uses a finite model of exploration with supplied observations, like any other top-level specification.

### Use established search algorithms

Start with the pinned TLC implementation when it already answers the same question. Reuse an existing SwiftTLA engine model before adding one. Keep the distinctions that matter for SwiftTLA's contract, including exact identity within an exact search, stable shortest safety witnesses and explicit typed messages. Record any deliberate difference with a test.

| Question | Reference | What the composed checker must preserve |
| --- | --- | --- |
| Which sources still need work? | [TLC ModelChecker](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/ModelChecker.java#L87-L124) and [Worker](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L92-L136) | Explore the admitted frontier. Complete each eligible source once. |
| Is a repeated target an excuse to skip the edge? | [TLC Worker](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/Worker.java#L431-L454) | Apply edge obligations on revisits. A second payload reaching the same state can still expose a bug. |
| Has exploration finished? | [TLC StateQueue](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/queue/StateQueue.java#L188-L215) | An empty queue alone is insufficient. Account for all workers, unpublished results and outstanding reservations. |
| Where can an infinite behavior recur? | [TLC LiveWorker](https://github.com/tlaplus/tlaplus/blob/5e4bb0c6d36f18541dce9c5b22bc077b8445d5ff/tlatools/org.lamport.tlatools/src/tlc2/tool/liveness/LiveWorker.java#L119-L145) and [SwiftTLA StronglyConnectedComponents](../../Sources/EngineModels/StronglyConnectedComponents.swift) | Use Tarjan's algorithm to locate candidate components. Evaluate the selected temporal conditions and fairness separately. |

TLC explores the transition relation it is given. The compiler and engine must still supply the rules for Swift suspension, shared instance identity, return routing and atomic commit. Validate those rules explicitly. Keep the [existing decision comparison](../../Documentation/ManagedEngineComposition.md) as the starting point for distributing work and selecting a witness.

### Checks for each composition

Use the [compiler handoff](SwiftTLA-one-gate-handoff.md) for the distinction between state safety, individual transitions, witnesses and progress. Run the following tests through the same product paths the decisions govern.

* **Store.** With two one-shot callers, capacity two and FIFO service and returns, enumerate the two four-event chains of send, service, delivery and resume. Both chains have the same ordering relative to each other at send, service and delivery. Resumption may reverse it. Compare the exact labeled graph and every completion with that independent ordering. Expect 31 states, 44 edges and 38 complete non-stuttering schedules, including 10 where the loser resumes first. These are fixture expectations. Observe both false and true results, unchanged business fields on delivery and both writes on resume. Include a negative test that exchanges recipients while preserving totals.
* **Execution.** Exercise actual caller, site, service, type, queue and lifetime values. A truth table over supplied match flags tests only the final decision. Require one live waiter per outstanding sequential call, no orphaned return except an explicitly retired route, and no completion by a replacement. Match the exact batch against the front removed and free capacity at that transition. Check no partial commit on block, distinct refusal evidence and preserved service effects on retirement. Mutate the route, duplicate a result and overfill a batch.
* **Scheduler.** Compare enabled choices to the raw guards and queues. A past pick can leave the last-run field true forever. Use actual occurrences or a finite test witness that toggles on each pick of that step. From either phase, continuous enablement requires a change of phase or disablement. Check both phases, including after a successful pick followed by starvation. Separate fairness of picking something from fairness of a particular caller. Never assume the conclusion in the fairness configuration.
* **Checker.** Exercise two arrivals at one destination, with a failing observation on the second edge. Require both edges to be reviewed even if the state is expanded once. Reach an empty work queue with an active worker and require the check to stay open. Inject a late failure and a competing longer witness. Verify the actual claim, deterministic shortest safety trace and replay. A capped run cannot establish absence of failures.
* **Reduction.** Check completed blocks against the raw labeled graph in both directions. A singleton partition can be safe while saving nothing. Require a known merge and a required split on tiny cyclic and branching examples. Compare equivalence classes with independently enumerated valid partitions on those fixtures. Check progress through classification and round completion, with at most one naming round, N−1 strict splits and a stable round. Mutate a premature finish, a bad merge and a splitter that never merges. Only the bad merge necessarily violates soundness.

### Validate the migrated models with SwiftTLA and pinned TLC

Apply the following to the application example, the decisions moved into engine models and their meaningful compositions. The comparison must exercise the rule that changed. The [existing FIFO comparison](../../Tests/SwiftTLATests/Engine/GraphEngineTLCTests.swift) uses one box and one self-wire. Extend coverage to two callers, two aliases of one service, a repeated call, removal followed by reuse, a full queue, refusal and an incorrect recipient. Use [the existing conformance tests](../../Tests/SwiftTLATests/Engine/SystemFollowsSchedulingModelTests.swift) to verify consumption in production.

1. Establish finite inputs, starts, queue limits, fairness, selected properties, expected transitions and at least one failing mutation independently of the compiler. Record observations from the Swift exploration. Resolve differences against the intended rules before replacing the decision.
2. Check the authored model and its composition natively. Run the generated product machine through the actual execution, checking and replay paths. Verify the same typed facts lead to the same decision at each step. A test must catch bypassing the generated policy.
3. Use the existing guarded pinned TLC route on the same revision and configuration. Export the concrete TLA+ through the ordinary writer. Compare legal starts, reachable states and labeled transitions under a stated mapping, including enabledness, caller, queue order, return payload, waiting position and committed updates. Check invariant and reachability outcomes. For liveness also compare fairness and progress expectations. Replay a concrete bad prefix or cycle where applicable. Equal counts alone are insufficient.
4. Compare a reduction to the concrete graph projected through the validated relation separately. Do not feed one reduced table to both tools as the only oracle. Test a rejected merge, a swapped result and a split atomic suffix. The shared frontend can make identical mistakes in both backends. Retain the hand-derived expectations.
5. Report revision, cases, commands, finite bounds, completed or interrupted exploration, differences and evidence for each route. An older pass, compiler build, fixed-point regeneration, skipped TLC case or purely local syntax probe cannot stand in for a checked composition.

### Binding and return implementation

* Extend [WiredSystemSyntax](../../Sources/Compiler/Frontend/WiredSystemSyntax.swift) and [ModelInitializers](../../Sources/ModelExpansion/ModelInitializers.swift) to resolve construction and binding separately from configuration values. Generate the required initializer and process projection alongside [LinkedMacro](../../Sources/ModelExpansion/LinkedMacro.swift). A required link must never take the whole-member copying path used for refinement.
* Extend [ModelReader](../../Sources/GateCore/ModelReader.swift), the checked action representation and the existing process reader together. Carry result types, return expressions, routing identities and waiting positions through Swift generation and export. Preserve the return expression evaluated at the authored point. Require exhaustive returns for accepted alternatives and keep effects committed atomically. Coordinate the shared action and process work with the compiler owner.
* [LinkedDoor](../../Sources/SwiftTLA/Checker/LinkedDoor.swift) and [SystemRequestMarks](../../Sources/SwiftTLA/Checker/SystemMembers.swift) currently identify a sender within a step. Resolve that sender to a stable endpoint at enqueue time. Extend [TransitionEffects](../../Sources/SwiftTLA/DSL/TransitionEffects.swift) or its typed transport envelope so renaming, copying, equality and decoding preserve the entire address. Carry it across [SystemMachine](../../Sources/SwiftTLA/Checker/SystemMachine.swift) delivery, the live actor path, [LinkedRelation](../../Sources/SwiftTLA/Checker/LinkedRelation.swift) and replay. Dispatch ordinary events through the original handler and results through the matching wait. Reuse scheduling and capacity decisions for both.
* Preserve the authored call as one logical request with separate send, service and result delivery transitions. Expose all three in trace diagnostics with role, operation and destination. Replay must reject a different consuming process even if the final business value happens to agree.

### Default selection in a real check

1. Form the exhaustive check request and resolve the complete root plan in section 3.1 before specializing a child to any caller. Visit each declaration once per compatible scope, keeping the routes from all producers. Owned members never enter the candidate list at their own boundary. Follow links inside them.
2. In dependency order build each eligible graph using generated execution with all allowed starts, selected input values and every internal alternative. Seed each enclosing exploration with its validated child mappings. Retain real wiring across the boundary until the enclosing composition connects it. Abort speculative discovery on cancellation, an unavailable finite domain or excess work. Bound temporary storage and charge work against the existing resource policy. Do not equate interrupted discovery with an exhausted check.
3. Derive and independently validate one relation per distinct missing scope from the shared graph in sections 5–6. Install it whenever it is valid, strictly smaller and supported for the requested evidence. Drop scratch storage after construction. Any unsupported combination follows normal concrete exploration for that role. A failed relation never participates in a verdict. Report the reason.
4. Compose the parent search key from full parent and owned state, ordered role and copy identity, one reduced class or concrete position per linked instance and the real wire queues. When an enclosing class subsumes a private child, omit that child's separate key only within the validated mapping. Keep shared siblings at their owner. Keep a concrete witness at first admission of each key. A reduction plan lives only for that check. Never change the equality or serialization of a live snapshot.
5. For a reached key, use its actual witness to enumerate steps through the one generated machine. Compute the target key after routing. Validate observations, run arrival checks at their existing boundaries and retain every relevant labeled edge, including edges to previously seen classes. Enqueue only a newly admitted key. Do not use VIEW omission semantics or suppress a boundary finding. Equivalent members enable identical continuation classes by section 6. This strategy saves parent expansions without requiring an interpreter for a replacement child.
6. Close the search through normal claim resolution. Reconstruct the concrete shortest trace using per-step alternatives and real predecessors. A projection mismatch invalidates the plan for this run. Recheck concretely within the remaining budget. Report incomplete evidence if recovery cannot finish.

### Eligibility by evidence

**Inventory exercises both outcomes.** Keep the original Store and its temporal claim together. Run the full check concretely and verify why. With only safety and reachability selected, available and exhausted Inventory must still be distinct. A future reserve returns different values. In a separate fixture have either operation also choose a private debug bit that no result, claim or guard reads. Then there are three reachable Inventory states and two observable classes. Require a single shared table, fewer root keys, agreement on both winners, the same projected transitions and concrete directed replay. Change the next answer to depend on the bit and require the distinguishing states to survive.

**Measure each level.** In [the three-level fixture](../../Tests/TestingTests/LinkedOwnershipTests.swift) check the chime before its relay. The expected chime reduction is five states to three classes. The relay then explores seven states instead of eleven and retains four classes. The root visits six keys instead of sixteen. [The independent controls](../../Tests/TestingTests/LinkedOwnershipEvidenceTests.swift) disable each reduction separately and compare every projected edge. Report discovery costs as well as root counts. Reducing the relay alone can give the same root count while doing more work inside it.

* **Safety and reachability** use validated strong matching over complete finite graphs. Include status, violations and goal observations in every class. A valid reduction must work on normal fixed-copy linked models with no extra author declaration. Preserve disabled inputs, process eligibility, queue refusals and delivery order.
* **Nested roles and dictionaries** carry stable role paths, address pools, actual active IDs, configuration, lifecycle and the exact per-copy queues. A removed copy loses its pending deliveries under the ordinary rule. Share a class table only for identical member scopes. Never merge identities of different copies.
* **Temporal and fairness checks** require agreement on every relevant predicate, enabledness, selected fairness identity and occurrence on transitions. Preserve every internal step, including self-loops. Keep these searches concrete where this agreement is unavailable. No internal-step hiding or new fairness algorithm.
* **Other evidence** including mapped refinements, constrained searches, symmetry, traversal-sensitive claims, fingerprint comparisons and views must retain its exact existing semantics. Do not stack reductions without validating the combined observation relation. Keep concrete exploration when a consumer requires all original states or exact full-graph evidence.

### TLA+ representation

Supply the existing comparison/export driver with the validated relation for the same scope as the comparison. The compiler stays pure. The comparison driver obtains the finite relation from generated execution and passes structured data to the existing writer. Resolve roles and labels with the same checked identities. Export one class variable per retained reduced instance at its actual owner, initialize to the mapped legal starts, guard a transition by source class and typed input or internal action, set the successor class and route its exact batch with the existing queue rules. Emit state predicates from the validated class observations. Preserve individual action labels needed for fairness and every unchanged variable. Connect all callers to that variable through the existing wires. Keep separate variables for distinct instances even if the table is shared. Omit a private descendant variable only when the enclosing relation covers it. Leave concrete roles intact. Reject a mismatched table and emit the concrete specification when no usable relation is available. Compare the reduced result with a separately generated concrete graph projected through the relation, including all visible labels and findings. Keep unmodified concrete comparison available for compiler validation.

In both exports, resolve aliases to the same service variables. Encode finite return addresses in request and result records, including process family and lifetime where applicable. Represent waiting positions, stored result values and retired addresses in state. Guard delivery by the front message and actual receiver. Preserve ordinary event order, disabled calls, backpressure, fairness labels and unrelated variables. A bound field introduces no extra service variable or forwarding action. Compare the projected graphs with caller identities intact.

### Execution, replay and reporting

* Keep one logical parent exploration. The child class is an internal checking key. The parent retains its own full state, owned members, wire identities and actual queues. Compose the reduced relation with the existing router and scheduler. Keep the existing concrete generated machine as the execution authority. No representative may leak into the app.
* For each reported witness, construct a reachable parent witness by following actual concrete transitions from a compatible start in order. Match each full label and target class. Never splice unrelated representatives. Recheck the finding at its real boundary and retain the authored locations. Strong matching keeps step count. Preserve the deterministic shortest safety trace policy and canonical ordering among ties.
* Enforce the caller's resource limits. Account for discovery, validation, replay and fallback, including elapsed work and peak live storage. Never restart limited work with a fresh budget and report it as the original run. If a concrete-state bound or a requested count cannot be interpreted faithfully, keep the check concrete. Keep runtime counters separate from logical reachability. Never report class counts as concrete counts.
* A reduced graph cannot satisfy an API promising every original snapshot solely on the strength of the reduction. Keep full graph requests, simulation and unsupported exact-evidence APIs concrete. Report the model and role, selection, scope, number of local states and classes, explored parent keys, validation result, fallback reason and witness replay status when applicable. Avoid a new top-level success category.
* If the child is unbounded, its enumeration is incomplete, validation fails, the reduction saves nothing or the plan costs more than direct exploration, favor concrete checking within budget. Limit reached or inconclusive must remain visible. Cancellation propagates.
* Keep the concrete native and TLA+ paths as comparison anchors. The compiler stays pure. It must not run a checker to generate a model. Preserve typed events, actual queues, delivery steps, `NoQueueOverfill` and `NoUnacceptedMessage`. No second TLA+ writer. Do not count agreement between two consumers of one reduced table as independent validation.

## 9. Acceptance matrix

| Fixture or deliberate fault | Required result |
| --- | --- |
| Implicit Store and explicit named-step equivalent | Compare legal starts, labeled requests and deliveries, scheduler turns, committed states, claims and shortest replay after mapping internal position names. Both clients must answer. Check for zero empty transitions and an unreachable half-updated state. |
| Local synchronous body, helper and named step | One local body commits together. An explicit debit and credit allow an intermediate observation. Named steps retain position and fairness. Neither kind of step is externally invocable. |
| Two linked awaits, live locals and blocked second send | Preserve the first answer and its original argument. Retry only the eligible continuation. Exercise a non-Bool result, a parameterized operation, branches, loops, independent family members and an intervening action. |
| Guard refusal, rollback, trap and unsupported native async work | No partial commit. Retain trace locations and diagnose unsupported awaits and unsuspended cycles. Run existing static process, procedure and position fixtures unchanged. |
| Inline constructor, configuration initializer, required link and forwarded link | Check each legal form. Construct exactly once per real instance. Forwarding through Shop adds no scheduler turn or queue. Test two distinct links of the same type. |
| SwiftUI and SwiftTLA in one client file | Compile a SwiftUI view with ordinary `@Binding` beside the actual `@Linked` macro and typed key paths. No qualification workaround. |
| Missing link, double initialization, wrong root or service type, cycle of aliases, capacity on a binding | Diagnose the declaration and offending expression. No fallback to a new service. |
| Store in section 3.4 | Run both process orders. Both winners must be reachable and no state may grant both requests. Record the served request and match every individual result to its requester. |
| Two Checkout instances call the same reserve action with identical arguments | Enqueue both before delivery. Send true to the first served caller and false to the other. Reverse caller order. Swapping the destinations must fail even when the winner counts agree. |
| Two process family members await independent services that answer in reverse order | Resume the exact slot for each. A repeated call at the same site cannot consume an earlier answer. |
| Action emits an event and returns a value | Only the declaring handler gets the event. Only the waiter gets the result. Check batch ordering, full inbox, full outbox and intrinsic overfill. Also test a spontaneous event and a Void send. |
| Negative result, refusal and trap | Distinguish a delivered false, an unaccepted queue front and a trapped action. Reject incomplete returns, wrong types and awaits inside atomic steps. |
| Caller copy removed and recreated with the same ID | Exercise removal before service and before result delivery. Preserve the committed service effect. The replacement cannot receive or wait on the old answer. |
| Same payload and target state, different return address | Preserve both labeled alternatives in concrete, reduced and exported graphs. Tamper with the trace destination and verify replay rejects it. |
| Three levels with a reducible leaf and a reducible linked parent | Run ordinary `#check`. Show the parent explored keys using the leaf mapping and the root used the parent mapping. Compare projected starts, labeled edges, claims and shortest concrete replay with an unreduced run. Disable each mapping independently to demonstrate that both were used. |
| Inventory shared by Checkout and Warehouse through Application | Exercise both delivery orders in section 3.2. Reach both unavailable responses in their respective runs. Never grant the same last unit twice. Verify one position, the real queue counts, correct recipients and concrete replay through the common owner. |
| Same model and configuration, two separately declared inventories | Both requests can succeed. Force a table reuse where compatible and assert that neither the positions nor the queues alias. Repeat with distinct dictionary entries. |
| Missing Warehouse route, cloned Inventory state, swapped recipient or duplicate queue capacity | Detect each defect by comparison with the authored topology and independently enumerated concrete schedules. A broken shared plan cannot produce a verdict. |
| Caller input explored in isolation but impossible at the root | No unsolicited delivery, failure or reached goal. Add the real producer and verify the corresponding trace becomes reachable. |
| Mutually dependent components with an independent reducible leaf | Check the group together, preserve the leaf reduction and compare with concrete execution. No circular assumption of success. |
| Corrupt a leaf relation after an enclosing table has been built | Discard dependent mappings and search keys. Recover concretely within budget or report incomplete evidence. Never reuse the tainted parent result. |
| Two choices have identical action and destination but replies 1 and 2 | Both edges survive. A parent that rejects 2 yields a concrete trace. |
| Finite chime with nondeterministic unused debug bit | Merge the bit where future behavior agrees. The original hand-listed press, receive and answer schedule remains possible. |
| Two initial modes reply identically once, then one refuses the next request | Split their successors first and then their starts. A deliberately merged relation fails validation. Preserve the refusal trace. |
| Reply duplicated, reordered, wrong ID, wrong count, or silently absent | Preserve the exact batch and sequence. A corresponding parent accounting check fails where appropriate. Absence alone requires a progress check or explicit terminal obligation. |
| Receiver refuses versus accepted delivery blocked by a full queue | Only the former reports an unaccepted front. Compare both capacities, order and overfill separately. |
| Silent infinite retry, fair progress, or trigger reachable only on an unfair path | Concrete checking. Retain cycle evidence and vacuity classification. No shortcut that converts a loop into progress. |
| Owned nested handler, refusal after an earlier update, or intermediate false invariant | Atomic parent step and rollback semantics remain intact. Evaluate the parent's claim at the committed boundary. |
| Configuration mismatch, copy removal and recreation, nested role rename, private field access | Retain concrete configuration, identity and queues. Reject authored reads through any link. Preserve legitimate whole-member refinement. |
| Missing initial class, invented or missing edge, changed payload, erased finding, omitted observation | Independent validator rejects each corruption. Verify fallback and the exhausted-budget path. |
| Incomplete graph, state cap, view, unsupported dependency or no savings | Accurate scope or concrete fallback. Never upgrade uncertainty to success. |

**Evidence already available.** [The hand-derived export fixture](../../Tests/GateTests/LinkedMemberExportTests.swift) expects 8 states at capacity one and 10 at capacity two on the original doorbell. The [linked tests](../../Tests/SwiftTLATests/Semantics/LinkedMemberTests.swift) exercise actual interleavings. [System refinement tests](../../Tests/SwiftTLATests/Semantics/SystemRefinementTests.swift) exercise hidden positions and queued messages. Preserve these as baselines, with new expectations for any changed fixture. A small independent design simulation of a finite variant reduced 14 parent states to 8 when a hidden bit was irrelevant. When the bit caused a refusal or duplicate response it retained the distinguishing states. These are exploratory observations, not SwiftTLA test runs or target speedups.

**Validation route.** Use the target worktree's AGENTS.md. Start with `scripts/local-validation.sh swiftpm-test LinkedMemberTests` and focused filters for the new boundary and relation suites. Exercise `SystemRefinementTests`, `ComposedCounterexampleTests`, `SystemFollowsSchedulingModelTests` and `ManagedCheckerTests` as touched. Use the existing engine regeneration checks when engine models change. Run the linked export comparisons with pinned TLC only under the owner's separate authorization. Report exact commands, revision, scope, skipped lanes and outcomes. Hosted CI remains the admission authority.

**Completion** requires working code on the normal product path. Report the affected files, migrated guarantees, measured discovery and exploration cost, replayable counterexample and fallback example. Show both a strict reduction and a case that must stay distinct. Include a downstream client test exercising the default and an independent negative control that fails if the reducer is disconnected. Record the implemented scope and any real outstanding validation limits. Demonstrate the three-level case and the shared versus separate Inventory cases on the normal product path. Include per-level work, root keys, concrete comparison and the independent wiring fault results. Include a mixed SwiftUI client, actual macro and process compilation, both caller orders, identical-request routing and live replay. A standalone Swift syntax probe alone cannot establish any of these product behaviors.

## 10. Algorithm background

The [CADP toolbox paper, sections 6–7](https://convecs.inria.fr/doc/publications/Garavel-Lang-Mateescu-Serwe-12.pdf#page=11) describes partition refinement and compositional minimization, including why isolated exploration can cost more than whole-system checking. The [discussion of divergence and internal loops](https://trustworthy.systems/publications/full_text/vanGlabbeek_LS_20.pdf#page=1) explains why this scope keeps internal steps explicit. Neither reference establishes correctness for SwiftTLA's scheduler. The boundary checks and independent fixtures above are required for that decision.
