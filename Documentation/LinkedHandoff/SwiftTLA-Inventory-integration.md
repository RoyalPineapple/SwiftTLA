# Shared Inventory integration

The [client](SwiftTLA-SharedInventoryAsync.swift) and [design](SwiftTLA-linked-abstraction-design-0.3.md) define the behavior. The [compiler handoff](SwiftTLA-one-gate-handoff.md) defines the evidence. This note tracks the three owners' current work. It adds no approval step.

> This is the earlier integration record. Use the [current handoff](README.md) for branch ownership, merge order and outstanding checks.

## Who drives each result

* **Compiler** owns process boundaries, lexical bindings, checked turns, macro emission, TLA+ and the pinned TLC comparisons. Prepare compiler fixes in `gate-turn-contract`. Keep `gate-views` fixed during validation.
* **Composition** owns the shared service, generated wiring, transport, queue order, identity, replay and validated reduction. Prepare fixes in `store-fixes`. Integrate both leads' changes and announce the exact combined commit. Keep `linked-integration` fixed during validation.
* **Coordinator** maintains this record, reviews the two leads' evidence on the same revision, independently checks the example, both expected graphs and fault cases, and reports what actually ran. Send a blocking failure directly to the other owner with its revision, command, first diagnostic and relevant file. Share the fix commit directly when ready. Work on unrelated fixes outside running checkouts.

## Current evidence

The bounded question is whether Checkout and Warehouse can share one last unit, receive the right answers and finish in either order. The first request served takes the unit. A service turn enqueues the result. Delivery makes that result available to one caller. A later resume publishes that caller's fields. The losing caller can therefore finish first without receiving the winning answer.

The [schedule test](../../Tests/TestingTests/DirectedScheduleTests.swift) walks each complete history. The [TLC comparison](../../Tests/GateTests/DirectedStoreGraphTests.swift) compares the projected initial state and labeled edges with the expected graph, checking the terminal self-loop separately. Agreement on totals alone would miss a redirected answer. Completion needs its own fair run because an enabled caller need never resume under an unfair scheduler.

The [reduction test](../../Tests/TestingTests/ReducedInventoryTests.swift) changes one fact about the model. A private bit can be forgotten when no future outcome depends on it. If the bit lets Checkout accept after Warehouse already removed the item, it must stay visible to the checker. This is a separate variant from the 31-state base example.

| Scope | Last observation | What remains |
|---|---|---|
| Public example | The [model](SwiftTLA-SharedInventoryAsync.swift) and [test](SwiftTLA-SharedInventoryAsyncTests.swift) compile and run together. The model alone exports and passes the exporter's reproducibility check. | Keep the example aligned with the [compiled fixtures](../../Tests/TestingTests/DirectedCallsFixtures.swift). |
| Native Store | On `f67182a2` the implicit, mixed and identical-request variants passed native graph, schedule, claim and replay tests. The standalone client checked three safety claims, completion under the selected fairness and two distinct winner witnesses. | Keep the service, delivery and resume steps separately observable. |
| Independent ordering | Both expected graph files match the independent enumeration of 38 schedules. The losing caller finishes first in 10. The running Store matched the start, 31 states and 44 labeled non-stuttering edges. | Preserve independent expectations when changing wire layout or turn order. |
| Pinned TLC | On `f67182a2` all three exported graphs matched. Three separate cases checked both completed winners, and all six mutations were detected. Always accepting violates single allocation. Refusing the request violates message acceptance. | Keep these 12 cases separate from the Meter and Doorbell cases below. |
| Leaf-first reduction | The three-level test and both independent controls passed. Checking the leaf first cut relay discovery from 11 states to 7, and the full reduction cut root keys from 16 to 6. | Preserve both costs in the normal test suite. |
| Directed reduction | The private bit reduced Inventory from three states to two classes. All 57 concrete Store states projected to 31 keys and every projected row matched. Making the next answer read that bit retained all three classes and exposed a replayable double grant. | Keep the original Store's temporal check concrete. |
| Faults | Swapped destinations and results were rejected during replay. Missing producers, cloned stock, redirected replies, changed capacity and a stale child failed the corresponding checks. | Repeat these controls after changes to binding or message representation. |
| Compiler | `051af5d6` avoids full system reads for ordinary properties and methods. `afac9b14` passes the existing requirements to initializer generation. `a7c8fa3b` derives forwarding, producers, reply use and runtime bindings from [one layout](../../Sources/CheckedModel/LinkedWire.swift). | Native injected one-way and async procedure tests passed on `f67182a2`. Preserve the same checks in export. |
| Engine models | The generator reproduced the committed machines on `7a42d887`. The checker uses [ClaimReview](../../Sources/EngineModels/ClaimReview.swift) with owned inspection and resolution. [LevelCompletion](../../Sources/EngineModels/LevelCompletion.swift) models two-worker races. Production search remains serial. | Review requests and graph, plus the two-worker model comparison with TLC, passed on `f67182a2`. |
| Replacing a caller | An independent enumeration using distinct identities for old, replacement and other callers matched all 52 states and 75 labeled edges in the [expected graph](../../Tests/Fixtures/ComposedGraphs/CallRouting.graph). Four states have both a waiting replacement and a retired reply. | The generated [CallRouting](../../Sources/EngineModels/CallRouting.swift) and TLC graph comparisons passed on `f67182a2`, as did the wrong-recipient control. Nested live retirement is separate. |

**Combined run on `f67182a2`.** The broader run failed. The two-wire scheduler comparison timed out. Two forwarded retirement cases could not resolve the bound on `buyers`. TLC trace checks for mixed outboxes, direct and forwarded aliases, and a retired caller found unexpected edge counts. The native run also reported 47 warnings and five known issues. The earlier Chime and Doorbell cases passed. These results cover specific tests on this revision only.

**Which work can be shared?** The [two-copy test](../../Tests/TestingTests/LinkedOwnershipTests.swift#L66) used one role with two live IDs. Both could grant stock. The [independent declarations](../../Tests/TestingTests/DirectedCallsTests.swift#L123) also allowed two successes. The latter establishes independent state, without measuring how many times the local graph was built. [Sharing analysis across declarations](SwiftTLA-linked-abstraction-design-0.3.md#eager-preparation-of-independent-leaves) and concurrent preparation are design targets.

**Scope of the focused native result.** Fourteen tests passed in four suites in an isolated checkout of `0e44c791`. The checkout removed one unused local that blocked compilation under warnings-as-errors and moved test-only `#check` calls into typed helpers. It included a diagnostic traversal and the two public files. The test target issued 16 missing Gate record warnings. The isolated suite does not establish a clean full build, plugin coverage or hosted CI.

## What the first failure taught us

The original delivery decoder reconstructed an index from the count of handlers and sends. The directed return occupied a queue absent from that count. Serving the first request therefore left a valid machine whose parent could not be loaded to evaluate a claim. This happened before either client resumed. Checking final fields alone would have missed it.

Use the ordered [checked wire layout](../../Sources/CheckedModel/LinkedWire.swift) to emit the machine. Read actual endpoint, direction and copy identity when projecting its pending deliveries. [The regression](../../Tests/TestingTests/DirectedCallsTests.swift) loads the parent immediately after service and checks a mixed event and reply outbox. Check the same boundary in the formal writer. Keep the independent expected FIFO graph separate.

Keep the inspected revision and outcomes together. A skipped case, a compilation failure or a missing selected claim cannot count as a pass. Keep compiler proofs shelved.
