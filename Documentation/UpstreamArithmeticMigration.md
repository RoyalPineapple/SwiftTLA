# Upstream arithmetic migration

Swift's `/` and `%` now use truncating quotient and signed remainder. The 17 ports below name the original formal operators explicitly with `integerDivided(by:)` and `modulo(_:)`. Each migration is intended to preserve the existing formula, guards, arithmetic failure order, native transitions and configured verification scope. In Token Ring, the predecessor of zero remains `M - 1` under formal modulo. A Swift remainder there would be `-1` when `M > 1`.

| Swift port | Authored expression that retains formal semantics | Published case IDs | Other affected scenarios |
| --- | --- | --- | --- |
| AddTwo | `x % 2` in Even | No published configuration | `LearnProofsCorpusCheckingTests/preservesAddTwo` exercises the unconfigured port |
| Bosco | `(N + 3*T) / 2 + 1` and `(N - T) / 2 + 1` for decision and proposal thresholds | `bosco-bosco`, `bosco-apbosco` | `TwoCorrectProcesses` |
| Buffered Random Access File | `(offset / bufferSize) * bufferSize` in Seek | Published configuration remains missing | `diagnostic-buffered-random-access-file-bufferedfile` is partial and imports the unchanged RandomAccessFile refinement |
| Byzantine Broadcast | `(processCount - 1) / 3` in the threshold assumption | `bcastbyz-bcastbyz`, `bcastbyz-bcastbyznobcast` | `SmallBroadcast`, `SmallNoBroadcast` |
| Coffee Can | `white % 2` in the loop invariant and termination hypothesis | `coffee-can-100`, `coffee-can-1000`, `coffee-can-3000`, `coffee-can-ap` | `TwoBeans` |
| Disruptor MPMC | `sequence % bufferSize` for ring slots and `(sequence / bufferSize) % 2` in publication parity | `disruptor-mpmc`, `disruptor-mpmc-liveliness` | `SmallSafety`, `SmallLiveness` |
| Disruptor SPMC | `sequence % bufferSize` for ring slots | `disruptor-spmc` | `Small` |
| Folklore Broadcast | `(processCount - 1) / 2` in the threshold assumption | `bcastfolklore` | `Apalache`, `ThreeProcesses` |
| HourClock2 | `hr % 12 + 1` in the tick | `ap-hour-clock-2`, `published-hour-clock-2` | The published case imports this Swift model as the HC2 refinement target |
| Least Circular Substring | `cursor % length` and `(bestStart + matched + 1) % length` in the four circular comparisons | `least-circular-substring-small`, `least-circular-substring-medium` | |
| MultiPaxos SMR | `replicas.count / 2 + 1` in both majority guards | `multipaxos-smr-multipaxos-mc-small` | |
| Sailfish | `(round - 1) % schedule.count + 1` in leader selection and liveness | `sailfish-1` | `FourNodes` |
| Simplified Fast Paxos | `replicas.count / 2` in the quorum-majority assumption | `simplifiedfastpaxos-paxos` | `symmetricSafety` |
| Sums Even | `(x + x) % 2` in Even | `sums-even-0` | `Small` |
| Token Ring | `(c[N-1] + 1) % M` in CreateToken and `(c[0] - 1) % M` in Stab | `token-ring`, `ap-token-ring` | APTokenRing imports TokenRing |
| Tower of Hanoi | `sourceTower % (2 * diskBit)` and `destinationTower % diskBit` in the move guard | `hanoi-five` | `FourPegs` |
| TwoPhase | `(p + 1) % 2` and `(c + 1) % 2` in the producer and consumer steps | `two-phase-0` | MCTwoPhase imports this TwoPhase. The transaction-commit cases use different source models |

The 24 published case IDs use the [finite graph registry](../Ports/Verification/FiniteGraph/cases.json). The [coverage inventory](../Ports/Verification/UpstreamExamples/coverage.json) records the partial BRAF scenario and the unconfigured AddTwo example. Both HourClock2 roots need comparison of their complete module and ordered imports because the changed module is a root in one generated bundle and a refinement dependency in the other.

The retained Train 9S export directory `exports-75ec57cb` includes all 24 registered bundles. Compare each candidate root, configuration and ordered imports against that tree, and use the unchanged published TLA+ for the independent behavior comparison. This inventory records the intended behavior. Integrated byte and comparison results are pending.
