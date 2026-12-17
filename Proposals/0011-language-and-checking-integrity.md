# 0011 · Language and checking integrity

**Implementing · Working draft**

Can a developer tell which machine ran, what the checker explored and why the result was accepted? Train 11 joins two investigations. The [semantic core](0011a-semantic-core.md) carries a model's meaning into Swift and TLA+. The [generated runtime](0011b-generated-runtime.md) explores how much behavior can live in the library.

## A result that needs context

Consider a machine with one path through three complete snapshots.

| Step | Phase | History | History below 2 |
|---|---|---|---|
| Start | A | 0 | Yes |
| Advance | B | 1 | Yes |
| Advance | A | 2 | No |

A search using phase as its VIEW can return to the first representative and miss the violation. The projected graph also contains a cycle, even if the last concrete snapshot is terminal. A report should say which identity the search used. A claim that the cycle repeats needs a concrete closing edge and compatible continuation.

## Work under consideration

| Area | How we would test it |
|---|---|
| 11.1 · Checking evidence | Track legal starts, exclusions, comparison policy, completion, observed verdict and expectation separately through the checker, CLI and XCTest. Force a collision on a three-state path. Require equality for caller-defined identities. Measure exact and 64-bit fingerprint search on matching inputs. |
| 11.2 · Binding and primitives | Shadow a collection operation and exchange two same-typed fields. Reject a mismatch even when both hold the same value. |
| 11.3 · Language boundary | Identify the supported Swift vocabulary. Give an authored diagnostic when a construct has no supported interpretation. Try compile-only Swift checks where the type system can distinguish the error. |
| 11.4 · Atomic turns | Overflow before a later guard fails. Check the first failure, preceding writes and unchanged public state. Refuse a paired action and check both participants and queues. |
| 11.5 · Public execution | Preserve separate branch occurrences when two arms yield the same complete snapshot. Commit that snapshot once. Exercise distinct outcomes and failures separately. |
| 11.6 · Fairness and witnesses | Compare weak and strong fairness on small independent graphs. Replay the closing edge. Include the phase example above and a refinement step hidden by the projection. |
| 11.7 · Independent comparisons | Compare hand-counted starts, labeled edges, failures and selected outcomes with generated Swift and configured TLC. Change HourClock's wrap from 1 to 2 and require the comparison to detect it. |
| 11.8 · Process continuations | Measure separately. A legal initial process position may need a live input before any earlier return. Try the Bakery example in 0011a. |
| 11.9 · Public guarantees | Have a client distinguish an expected violation from a satisfied property and an incomplete search from exhaustion using typed results alone. |
| 11.10 · Build-time checks | Try an opt-in host executable for selected small checks after compilation. Surface missing checks and unmet expectations. Show scope and stopping reason when evidence is insufficient. Exercise strict mode. |
| 11.11 · Incremental reuse | Reuse completed successful checks only when the inputs and evidence still match. Test stale entries, partial writes and concurrent builds. |

## Build experiment

Start with an uncached run. Repeat unchanged, edit an unrelated file, then change a transitive helper and a selected property. Count checker launches per check and measure elapsed time. The key must cover the compiled machine and its dependencies, compiler and checker versions, target and flags, starts, configuration, selected requirements, limits, constraints, VIEW, fairness and comparison policy. Reapply the evidence requirements on a hit. Discard corrupt entries. Keep independent release validation fresh.

## Still open

Which comparison policy should applications default to? How small can the cache input manifest be while still detecting relevant changes? Can the existing transition checks distinguish a withdrawal of nine from a requested ten? Try these questions on real clients before adding API. SIL analysis and universal compiler verification are outside this proposal.
