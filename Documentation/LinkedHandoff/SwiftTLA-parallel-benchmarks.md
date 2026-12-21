# Parallel leaf exploration and reduction

SwiftTLA • Release build `8134e54d` • Apple Swift 6.4.2 • macOS 27.3 arm64 • 12 logical CPUs • 96 GiB RAM

The first three rows time preparation alone. The remaining four time preparation plus the root search. Each cell gives the median of five runs in milliseconds. Speedup divides the one-worker median by the eight-worker median. The last column counts runs where eight workers beat one in the same process.

## Empty cache

| Workload | 1 worker | 2 workers | 4 workers | 8 workers | 8 vs 1 | Wins |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 independent leaves | 26.27 | 35.94 | 21.94 | 15.81 | 1.66× | 4/5 |
| 1 leaf, 8 reductions | 28.19 | 24.44 | 21.02 | 16.62 | 1.70× | 5/5 |
| 4 leaves, 16 reductions | 52.27 | 56.94 | 30.78 | 24.27 | 2.15× | 5/5 |
| Combined root | 55.26 | 58.00 | 50.17 | 71.01 | 0.78× | 1/5 |
| Three levels | 18.33 | 21.01 | 18.05 | 16.56 | 1.11× | 3/5 |
| Shared Inventory | 62.83 | 66.26 | 61.53 | 64.04 | 0.98× | 2/5 |
| Three Inventories | 2,561.08 | 2,338.21 | 2,587.49 | 2,398.85 | 1.07× | 2/5 |

## Populated cache

| Workload | 1 worker | 2 workers | 4 workers | 8 workers | 8 vs 1 | Wins |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 independent leaves | 15.27 | 17.97 | 11.64 | 10.05 | 1.52× | 5/5 |
| 1 leaf, 8 reductions | 23.61 | 18.80 | 13.19 | 11.78 | 2.00× | 5/5 |
| 4 leaves, 16 reductions | 44.55 | 58.77 | 21.95 | 17.43 | 2.56× | 5/5 |
| Combined root | 59.02 | 55.88 | 63.01 | 67.08 | 0.88× | 3/5 |
| Three levels | 18.88 | 12.49 | 17.93 | 13.02 | 1.45× | 5/5 |
| Shared Inventory | 53.05 | 52.11 | 66.17 | 67.39 | 0.79× | 2/5 |
| Three Inventories | 2,406.68 | 2,409.18 | 2,391.52 | 2,317.37 | 1.04× | 2/5 |

## Where the time goes

A single worker spent the following share of each cold check preparing the leaves. The final column is the theoretical gain if preparation were free and the remaining work stayed fixed. That limit applies to this optimization alone.

| Workload | Full graph states | Reduced root states | Median preparation | Median share | Limit |
| --- | ---: | ---: | ---: | ---: | ---: |
| Combined root | 53 | 13 | 6.10 ms | 10.89% | 1.1222× |
| Three levels | 16 | 6 | 8.60 ms | 51.61% | 2.0665× |
| Shared Inventory | 57 | 31 | 1.94 ms | 3.45% | 1.0358× |
| Three Inventories | 512 | 320 | 2.62 ms | 0.10% | 1.0010× |

## What the comparison measures

One worker and eight workers use the same reduction algorithm. The worker budget controls independent graph explorations and independent partitions of those graphs. A single partition and the root search remain serial. Comparing graph sizes answers a different question from comparing worker counts.

Every cold sample starts in a fresh cache directory. Its paired warm sample restores and checks cached reductions without exploring leaves or partitioning again. Compilation, process startup, the full-graph reference search and the additional benchmark comparisons are excluded. The total is computed per sample before taking medians. Worker order rotated across processes. These are local timings, so small changes should be treated as noise.

All 280 samples passed the benchmark checks. The local cases compare expected scopes, work counts and behavior digests. The composed cases also compare projected initial states, reachable states, labeled transitions and selected claims against an unreduced reference, and replay the recorded witnesses. These checks cover the sampled systems.

[Raw CSV](SwiftTLA-parallel-benchmarks.csv) · [Full timing ranges and methodology](SwiftTLA-linked-preparation-8134e54d.md) · [Benchmark source](../../Tests/TestingTests/LinkedPreparationBenchmarkTests.swift#L329) · [Worker implementation](../../Sources/SwiftTLA/Checker/LinkedPreparation.swift) · [Research background](SwiftTLA-research-scaling.md)
