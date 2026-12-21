# Parallel linked preparation on Apple M2 Max

Measured on 21 December 2026 at `8134e54d6a867b212c4a4a979c991dd451493dc3`. The [280 raw observations](SwiftTLA-linked-preparation-8134e54d.jsonl) include their run number. Each process used one worker order for all seven workloads. All observations passed their equivalence checks. All warm runs performed zero new discoveries and zero new partitions.

## Median wall time

Each column gives milliseconds at that worker limit. The first three workloads measure preparation. The remaining four include preparation and the root search. Each speedup divides the serial median by the eight-worker median. The final column counts runs where eight workers beat one on the same workload in the same process.

| Workload | Cache | 1 | 2 | 4 | 8 | Speedup | Paired wins |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| compatible_scopes | cold | 28.192 | 24.437 | 21.020 | 16.624 | 1.70× | 5/5 |
| compatible_scopes | warm | 23.610 | 18.801 | 13.190 | 11.782 | 2.00× | 5/5 |
| independent_families | cold | 26.268 | 35.937 | 21.943 | 15.813 | 1.66× | 4/5 |
| independent_families | warm | 15.266 | 17.969 | 11.642 | 10.046 | 1.52× | 5/5 |
| combined_width | cold | 52.273 | 56.943 | 30.784 | 24.273 | 2.15× | 5/5 |
| combined_width | warm | 44.554 | 58.769 | 21.952 | 17.427 | 2.56× | 5/5 |
| combined_root | cold | 55.260 | 57.999 | 50.172 | 71.009 | 0.78× | 1/5 |
| combined_root | warm | 59.024 | 55.881 | 63.005 | 67.083 | 0.88× | 3/5 |
| three_levels | cold | 18.327 | 21.005 | 18.046 | 16.557 | 1.11× | 3/5 |
| three_levels | warm | 18.880 | 12.490 | 17.929 | 13.018 | 1.45× | 5/5 |
| inventory_shared | cold | 62.831 | 66.258 | 61.531 | 64.035 | 0.98× | 2/5 |
| inventory_shared | warm | 53.051 | 52.107 | 66.172 | 67.389 | 0.79× | 2/5 |
| inventory_triple | cold | 2561.081 | 2338.206 | 2587.494 | 2398.855 | 1.07× | 2/5 |
| inventory_triple | warm | 2406.678 | 2409.177 | 2391.517 | 2317.367 | 1.04× | 2/5 |

## Interpreting the results

Eight workers beat one in 29 of 30 paired preparation measurements and 20 of 40 paired whole-check measurements. These counts give each workload and cache state equal weight.

With eight workers, independent discovery and reduction of eight families took 15.8 ms cold versus 26.3 ms serially. Eight scopes over a single shared graph took 16.6 ms versus 28.2 ms. With four families and sixteen scopes, eight workers won all five pairs both cold and warm. Two workers sometimes incurred more cost than the work saved.

Results varied when the root search dominated. In the combined root workload, cold preparation fell from 6.10 to 5.38 ms at eight workers, but median root traversal rose from 46.12 to 65.63 ms. Total time rose by 28.5%. For this root, the fastest cold median was at four workers and the fastest warm median at two. In triple Inventory, preparing two tiny partitions took 4.54 ms at eight workers versus 2.62 ms at one. The root took more than two seconds. The paired results give little evidence for a reliable end-to-end gain on that example.

The shared Inventory reference has 57 states and 96 edges. It projects to 31 states and 44 edges at every worker count. Triple Inventory has three positions, one discovery and two distinct partitions. Its 512 states and 1,344 edges project to 320 states and 816 edges.

The local limit of 64 keys and 1,024 candidates plus outcomes was a resource safeguard. All measured open graphs fit within it. These samples cannot justify that cutoff, predict larger workloads or establish a performance comparison with TLC.

## Conditions and reproduction

Mac14,6 with an Apple M2 Max, 12 logical CPUs, 96 GiB RAM, macOS 27.3 (26C60) and Apple Swift 6.4.2 (arm64). The Mac was shared with other builds and tests. The default preparation cap on this host is eight. Independent jobs determine actual parallelism. One shared Inventory has a single preparation job. Root traversal is serial in every run. Timing variation on the serial controls limits causal conclusions about the worker count. Five samples per cell give a local comparison and cannot establish sustained throughput on other hosts.

Each log comes from a fresh guarded release test process. SwiftPM used four build jobs. Compilation, process startup, benchmark-only validation and replay were outside the timed intervals. The checker’s scheduling, joins, validation and storage I/O were inside. Each cold test used an empty reduction directory. The warm test immediately reused it. OS caches were left intact. The checkout for these diagnostic timings excluded only `Tests/SwiftTLATests` through sparse checkout. The separate integrated tests used the full checkout.

Run from a new detached checkout at the revision above. The sparse checkout step reproduces the benchmark checkout and should only be used in that new worktree.

```sh
set -e
git sparse-checkout set --no-cone '/*' '!/Tests/SwiftTLATests/'
logs=$(mktemp -d)
git rev-parse HEAD > "$logs/revision"
swift --version > "$logs/toolchain"
run=0
for order in 1,2,4,8 2,4,8,1 4,8,1,2 8,1,2,4 1,2,4,8
do
  run=$((run+1))
  env SWIFTTLA_LINKED_BENCH=1 SWIFTTLA_LINKED_BENCH_REPETITIONS=1 \
    SWIFTTLA_LINKED_BENCH_WORKERS="$order" \
    scripts/local-validation.sh swiftpm-test LinkedPreparationBenchmarkTests 4 --release > "$logs/$run.log" 2>&1
done
python3 scripts/summarize-linked-preparation.py "$logs"/{1,2,3,4,5}.log > "$logs/summary.md"
```

## Integrated verification

The full checkout at `0968582b88aee39ab32a1429459f4f1ed9bfce05` differs from the measured revision only in the two cancellation test files. All 499 selected test functions passed across 97 suites. The 66 warnings report absent current SwiftTLAGate records. Five seeded counterexamples and one deliberately capped search produced six expected issues. The native comparisons include Store, multiple scopes, replay, projected edges, cancellation and repeated cache use. The pinned TLC comparisons include the managed claim review, the scheduling model, call routing and the concrete and reduced inventory graphs. TLC checks model behavior. The native overlap tests exercise the worker implementation.

The guarded full-checkout run used the existing pinned comparison tools. The same three concurrency tests then passed twice in isolation. The archived observations are in the [raw sample set](SwiftTLA-linked-preparation-8134e54d.jsonl).

```sh
tests='DirectedScheduleTests|DirectedCallsTests|DirectedCallExportTests|InjectedLinksTests|MixedServiceTests|RetiredCallerTests|LinkedAliasTests|StoreNativeGraphTests|DirectedStoreGraphTests|LinkedOwnershipTests|LinkedOwnershipEvidenceTests|LinkedBoundaryTests|EngineSourceLayoutTests|ReducedInventoryTests|directedStore|unfairNegativeControl|ImplicitTurnTests|ImplicitTurnTLCTests|ModelWordPlacementTests|SystemSchedulingModelTests|LinkedPartitionTests|GraphEngineTLCTests.systemScheduling|GraphEngineTLCTests.linkedPartition|DirectedReplayTests|CheckedOutputTLCTests|DirectedStorageNamingTests|ImplicitProcessGateTests|PlusCalTranslatorRuleTests|StructRangeMappingTests|RefinementGateTests|ExportedTypeOKTests|ForwardedRetirementTests|LinkedStorageExpansionTests|LinkedDeliveryDomainTests|RenamedLinkedOperationTests|PendingDeliveryCountTests|ManagedCheckerTests|ClaimReviewExportTests|FiniteActionDomainTests|PrecedenceTests/anEmptyRecordHasOnePossibleValue|SystemFollowsSchedulingModelTests|LinkedProcessWitnessTests|LinkedProcessWitnessExpansionTests|CrossFileMachineConformanceTests|LinkedReductionTests|LinkedMemberTests|SystemRefinementTests|ComposedCounterexampleTests|LinkedMemberExportTests|LinkedCopiesExportTests|ComposedGraphComparisonTests|ProcessContinuationTests|LinkedRelationTests|ProcessGateTests|RetiredCallerTLCTests|CallRoutingTests|InjectedOneWayTests|MacroTableAgreementTests|AdmissionAndReplayTLCTests/admissionPolicy|AdmissionPolicyModelTests|InjectedSendGateTests|InventoryComparisonTests|ProcessPositionDomainTests|DeclarationGateTests|WiredSystemTests|ReducedInventoryExportTests|DistinctInventoryAnalysisTests|LinkedSiteClaimTests|BlockedWarehouseTests|BlockedWarehouseTLCTests|CallRoutingExportTests|LevelCompletionTests|EnabledStateViewTests|EnabledActionTests|EnabledActionPayloadTests|EnabledActionPayloadGateTests|CheckedEventTests|ProcessTurnContractTests|LinkedBehaviorTests|InventoryCacheTests|ReductionStorageTests|UnionAnalysisTests|ReductionStateTests|GeneratedSwiftDigestTests|LinkedKeywordTests|LinkedActionLabelsTests|OwnedCallLabelTests|LinkedOperationScopeTests|NestedCacheTests|TripleScopeTests|LinkedOperationAvailabilityTests|StandaloneReductionTests|LinkedScopedGraphTests|LinkedEventScopeTests|LinkedRestorationContractTests|GeneratedValidationReplyContractTests|LinkedSharedTypeGeneratedDigestTests|LinkedLibraryGeneratedDigestTests|GeneratedSwiftIdentityExpansionTests|SequentialRunToCompletionTests|LinkedSendOperationSyntaxTests|FramedLinkedProcedureTests|FramedLinkedProcedureTLCTests|OutputGeneratedDigestTests|NestedChangedBehaviorTests|NestedProcedureArgumentsTests|AuthoringRestrictionTests|LinkedPreparationTests'
env FINITE_GRAPH_TOOL_ROOT="$PWD/../copy-gate-integration/.build/finite-graph-tools" \
  scripts/local-validation.sh swiftpm-test "$tests" 4
scripts/local-validation.sh swiftpm-test 'LinkedPreparationTests.cancelledPreparation|ReductionStorageTests.cancelledLockWait|LinkedPreparationTests.defaultWorkersOverlap' 4
```

## Workloads

| Scenario | Actual workload |
|---|---|
| `compatible_scopes` | One generated leaf configuration, eight distinct local observation/input scopes. The one-shot `reserve` and `remove` actions can choose any of forty private debug values, giving 41 possible local states including the initial state. Selected `completed`, `highDebug` and `oddDebug` claims and the operation subset distinguish scopes. Exercises parallel local partitions over one compatible discovery. |
| `independent_families` | Eight configurations of the same generated 41-state leaf (different debug offsets), one local scope per configuration. Exercises independent discovery and partition jobs. |
| `combined_width` | Four configurations of that leaf, four distinct scopes each (16 occurrences). Exercises both discovery and partition width. |
| `combined_root` | Four linked leaves use two configurations (reply values 1 and 2), each with reserve-only and remove-only sites. Every local leaf has seven concrete states and two classes. Each root execution selects one request, bounding the root product. All four corresponding reachability claims are checked. Expected cold work is two discoveries totaling 14 states and four separate partitions. |
| `three_levels` | Actual nested `ThreeLevels` → `CountRelay` → `FiniteChime` composition, including the relay’s private debug choice and asynchronous queue delivery. Exercises dependent child preparation and live witness replay. |
| `inventory_shared` | Actual `ReducedInventoryStore`, one shared inventory with checkout and warehouse clients, one available unit, debug choice and typed request/reply transport. Checks the three safety claims and both winner reachability claims. Temporal completion is outside this benchmark. |
| `inventory_triple` | Actual `TripleScopeStore`, three independent services with identical configurations, two reserve-only clients and one remove-only client. Checks all three clients can win, while reserve and remove scopes have different equivalences. |

The first three workloads use genuine generated leaf machines and `LinkedSearch(nodes, limit: 64, storage: ..., workers: ...)` with explicitly constructed typed local scopes. They isolate preparation and have no root-search measurement. Their results are checked against independently derived state counts and equivalence classes for all concrete formal records. The four composed workloads use `CheckRequest.linkedSearch` and `CheckRequest.checkReport` on real generated root machines, with a 1,000,000-state limit and one separate full concrete reference graph per scenario. They compare projected initial states, states and distinct action-labelled edges, selected claim verdicts, canonical behavior identities across worker counts, and replay their reachability witnesses on the original generated machine.

## Per-sample fields

| JSON column | Measurement |
|---|---|
| `run` | Each record in the combined JSONL file identifies its release process from 1 to 5. Each process ran a single repetition, numbered 0. |
| `scenario`, `phase`, `workers`, `repetition` | Workload, empty/populated reduction store, requested preparation worker cap, and zero-based repetition. |
| `preparation_ms` | Elapsed monotonic wall-clock time, `DispatchTime.now().uptimeNanoseconds`, around the entire `LinkedSearch` or `request.linkedSearch` call. Includes grouping, scheduling, discovery, partitions, validation inside preparation, projection binding, cache lookup/restoration, and publication as applicable. Does not include constructing the test scopes/root starts, creating the storage object, or the subsequent root check. |
| `root_ms` | Elapsed wall-clock time for the prepared root’s `request.checkReport(initial:maximumStates:plan:)`, including the check’s own traversal/report creation. Present for composed workloads only. Does not include building preparation, the separate concrete reference graph, or later evidence comparison and witness replay. |
| `validation_ms` | Additional benchmark-only evidence checking after the measured preparation/root calls. Local cases inspect all class assignments. Composed cases compare graphs/verdicts, construct a testing report and replay witnesses. Excluded from the preparation/root measurements. |
| `analyses`, `discovery_states` | Actual new union discoveries and discovered local states charged by the checker, independent of how many declaration sites reuse them. Warm accepted scopes should discover no new states. |
| `partitions` | Number of role receipts that report an actual new partition. Site reuse is attributed to the producing analysis. |
| `cache_hits` | Number of role receipts marked `loaded`. Includes site occurrences sharing a loaded entry. It is not necessarily the number of unique disk reads. |
| `cache_bytes` | Sum of published or loaded entry sizes, counting each distinct receipt handle once, including storage header. Not total disk traffic or retained process memory. |
| `roles`, `classes`, `edges` | Number of reported role occurrences and sum of their local resulting class counts and immediate input graph edge counts. These are per-site summaries. Shared analyses can appear at multiple sites. `edges` is not a unique-discovery workload count. |
| `root_states`, `root_edges` | States retained by the prepared composed root and distinct projected `(source, action, target)` triples. These fields are absent for isolated preparation. |
| `reference_states`, `reference_edges` | States and recorded transitions of the separate full concrete root reference graph. Fields absent for isolated preparation. |
| `equivalent` | Benchmark evidence checks completed and matched the independent expectation/reference, including required cache-work counts and stable behavior identities. A false result records a test failure. Thrown errors can prevent a sample from being emitted. |
| `logical_cpus`, `physical_memory_bytes`, `os` | Host active logical processor count, installed physical memory in bytes, and reported operating-system version. |
| `process_peak_rss_bytes` | Darwin `getrusage(RUSAGE_SELF).ru_maxrss`, in bytes, sampled at emission after validation. The high-water mark covers the entire benchmark process. Individual phases and worker counts cannot be isolated. Includes previous samples and reference/evidence work. Does not measure child process or whole-host RSS. Omitted on unsupported platforms or sampling failure. |

The isolated comparisons check all expected local classes for these fixtures. The composed comparisons also explore the root and replay concrete witnesses. The recorded root check and preparation cover the ordinary native checking entry points but not a fresh Swift Testing subprocess for each row. Neither the repeated sample durations nor RSS measurement includes SwiftPM build time. Start-up, reference construction, benchmark-only validation and output are also outside the two main timed intervals. A worker-count speedup should be interpreted alongside work counts and root cost rather than inferred from a smaller graph alone.

## Work, memory and raw timings

Version 27.3 (Build 26C60), 12 logical CPUs, 103079215104 bytes of physical memory.
All 280 expected samples reported equivalence. Logs × repetitions × scenarios × phases × worker counts = 5 × 1 × 7 × 2 × 4.
Process peak RSS by log (bytes) 66551808, 66207744, 65912832, 66600960, 66011136.
Median process peak RSS was 66207744 bytes (range 65912832–66600960).
Work counts agree across workers. Classes and edges are sums over roles. Cache bytes count distinct handles.

| Scenario | Cache | Analyses | Discovery states | Partitions | Hits | Roles | Classes | Edges | Root states | Root edges | Reference states | Reference edges | Cache bytes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| compatible_scopes | cold | 1 | 41 | 8 | 0 | 8 | 26 | 400 | — | — | — | — | 177833 |
| compatible_scopes | warm | 0 | 0 | 0 | 8 | 8 | 26 | 400 | — | — | — | — | 177833 |
| independent_families | cold | 8 | 328 | 8 | 0 | 8 | 16 | 320 | — | — | — | — | 158116 |
| independent_families | warm | 0 | 0 | 0 | 8 | 8 | 16 | 320 | — | — | — | — | 158116 |
| combined_width | cold | 4 | 164 | 16 | 0 | 16 | 40 | 800 | — | — | — | — | 355644 |
| combined_width | warm | 0 | 0 | 0 | 16 | 16 | 40 | 800 | — | — | — | — | 355644 |
| combined_root | cold | 2 | 14 | 4 | 0 | 4 | 8 | 24 | 13 | 12 | 53 | 52 | 17392 |
| combined_root | warm | 0 | 0 | 0 | 4 | 4 | 8 | 24 | 13 | 12 | 53 | 52 | 17392 |
| three_levels | cold | 2 | 12 | 2 | 0 | 2 | 7 | 12 | 6 | 5 | 16 | 15 | 12774 |
| three_levels | warm | 0 | 0 | 0 | 2 | 2 | 7 | 12 | 6 | 5 | 16 | 15 | 12774 |
| inventory_shared | cold | 1 | 3 | 1 | 0 | 1 | 2 | 12 | 31 | 44 | 57 | 96 | 3996 |
| inventory_shared | warm | 0 | 0 | 0 | 1 | 1 | 2 | 12 | 31 | 44 | 57 | 96 | 3996 |
| inventory_triple | cold | 1 | 3 | 2 | 0 | 3 | 6 | 18 | 320 | 816 | 512 | 1344 | 5406 |
| inventory_triple | warm | 0 | 0 | 0 | 3 | 3 | 6 | 18 | 320 | 816 | 512 | 1344 | 5406 |

Wall times are in milliseconds, in log and repetition order. Speedups compare medians to one worker.
Total adds preparation and root per sample. Isolated cases time preparation alone. Validation is separate.

| Scenario | Cache | Workers | Prep samples | Prep median | Prep speedup | Root samples | Root median | Total median | Total range | Total speedup | Validation samples | Validation median |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| compatible_scopes | cold | 1 | 41.356708, 25.162625, 25.640625, 42.041542, 28.191625 | 28.1916 | 1.000× | — | — | 28.1916 | 25.1626–42.0415 | 1.000× | 0.715292, 0.419875, 0.427625, 0.705875, 0.622416 | 0.622416 |
| compatible_scopes | cold | 2 | 23.210958, 26.84525, 27.857625, 24.436542, 23.931875 | 24.4365 | 1.154× | — | — | 24.4365 | 23.211–27.8576 | 1.154× | 0.422333, 0.61325, 0.414083, 0.867958, 0.453584 | 0.453584 |
| compatible_scopes | cold | 4 | 27.161833, 17.504167, 25.575209, 21.01975, 15.805416 | 21.0197 | 1.341× | — | — | 21.0197 | 15.8054–27.1618 | 1.341× | 0.430708, 0.415459, 0.630834, 0.435667, 0.426542 | 0.430708 |
| compatible_scopes | cold | 8 | 14.323, 16.623667, 14.414833, 36.338041, 17.032292 | 16.6237 | 1.696× | — | — | 16.6237 | 14.323–36.338 | 1.696× | 0.521, 0.420958, 0.414958, 1.288625, 0.432917 | 0.432917 |
| compatible_scopes | warm | 1 | 23.61025, 20.076084, 44.5765, 25.104, 20.798 | 23.6103 | 1.000× | — | — | 23.6103 | 20.0761–44.5765 | 1.000× | 0.891208, 0.424792, 0.399541, 0.429584, 0.976666 | 0.429584 |
| compatible_scopes | warm | 2 | 22.587958, 17.39275, 17.091458, 18.900375, 18.800792 | 18.8008 | 1.256× | — | — | 18.8008 | 17.0915–22.588 | 1.256× | 0.428459, 0.414708, 0.394542, 0.601625, 0.418833 | 0.418833 |
| compatible_scopes | warm | 4 | 22.600916, 10.461208, 13.189791, 13.990125, 8.878125 | 13.1898 | 1.790× | — | — | 13.1898 | 8.87813–22.6009 | 1.790× | 0.887, 0.408583, 0.932792, 0.6415, 0.440041 | 0.6415 |
| compatible_scopes | warm | 8 | 12.173959, 11.782417, 10.88575, 13.430166, 7.790916 | 11.7824 | 2.004× | — | — | 11.7824 | 7.79092–13.4302 | 2.004× | 0.878292, 0.426375, 0.858416, 0.433042, 0.425333 | 0.433042 |
| independent_families | cold | 1 | 26.268416, 21.943041, 46.514917, 29.372125, 20.272875 | 26.2684 | 1.000× | — | — | 26.2684 | 20.2729–46.5149 | 1.000× | 0.390583, 0.382875, 0.37775, 0.870916, 0.402917 | 0.390583 |
| independent_families | cold | 2 | 35.936666, 28.638708, 85.737375, 37.462916, 29.617917 | 35.9367 | 0.731× (slower) | — | — | 35.9367 | 28.6387–85.7374 | 0.731× (slower) | 0.408042, 0.396458, 0.385458, 0.4025, 0.4065 | 0.4025 |
| independent_families | cold | 4 | 23.051291, 21.942542, 29.273875, 19.667125, 20.216583 | 21.9425 | 1.197× | — | — | 21.9425 | 19.6671–29.2739 | 1.197× | 0.39925, 0.38875, 0.5515, 0.406875, 0.40575 | 0.40575 |
| independent_families | cold | 8 | 15.66675, 15.812792, 79.045167, 16.743584, 15.698 | 15.8128 | 1.661× | — | — | 15.8128 | 15.6668–79.0452 | 1.661× | 0.400417, 0.423208, 0.390916, 0.411125, 0.407417 | 0.407417 |
| independent_families | warm | 1 | 15.266375, 14.518125, 86.250917, 28.043959, 14.52375 | 15.2664 | 1.000× | — | — | 15.2664 | 14.5181–86.2509 | 1.000× | 0.388458, 0.380875, 24.2925, 0.819375, 0.396375 | 0.396375 |
| independent_families | warm | 2 | 18.947417, 17.898084, 53.722125, 17.512166, 17.969292 | 17.9693 | 0.850× (slower) | — | — | 17.9693 | 17.5122–53.7221 | 0.850× (slower) | 0.400583, 1.256291, 0.947, 0.403208, 0.404542 | 0.404542 |
| independent_families | warm | 4 | 11.641583, 10.449208, 12.638583, 13.2375, 11.180125 | 11.6416 | 1.311× | — | — | 11.6416 | 10.4492–13.2375 | 1.311× | 0.404083, 0.546166, 0.377333, 0.408583, 0.39925 | 0.404083 |
| independent_families | warm | 8 | 11.962375, 7.622083, 10.3735, 10.046167, 9.909458 | 10.0462 | 1.520× | — | — | 10.0462 | 7.62208–11.9624 | 1.520× | 0.397667, 0.377292, 0.815792, 0.437084, 0.831375 | 0.437084 |
| combined_width | cold | 1 | 66.740542, 64.237291, 43.99925, 52.272875, 45.794167 | 52.2729 | 1.000× | — | — | 52.2729 | 43.9993–66.7405 | 1.000× | 0.816958, 0.85675, 0.777541, 0.888833, 0.831792 | 0.831792 |
| combined_width | cold | 2 | 59.921458, 55.8485, 56.943458, 40.504334, 61.464375 | 56.9435 | 0.918× (slower) | — | — | 56.9435 | 40.5043–61.4644 | 0.918× (slower) | 0.810875, 0.793916, 0.782084, 1.184333, 0.833375 | 0.810875 |
| combined_width | cold | 4 | 28.676458, 30.7835, 32.060792, 45.282958, 26.421542 | 30.7835 | 1.698× | — | — | 30.7835 | 26.4215–45.283 | 1.698× | 0.829958, 0.786584, 0.8265, 0.826083, 0.836042 | 0.8265 |
| combined_width | cold | 8 | 28.985208, 24.240667, 23.467042, 24.273125, 28.669041 | 24.2731 | 2.154× | — | — | 24.2731 | 23.467–28.9852 | 2.154× | 0.812375, 0.786, 0.786459, 0.840417, 0.832125 | 0.812375 |
| combined_width | warm | 1 | 40.367792, 52.499125, 130.352292, 42.655375, 44.553917 | 44.5539 | 1.000× | — | — | 44.5539 | 40.3678–130.352 | 1.000× | 0.905083, 3.884083, 0.765667, 0.82175, 0.827208 | 0.827208 |
| combined_width | warm | 2 | 58.769167, 30.615791, 84.581708, 63.790208, 36.739125 | 58.7692 | 0.758× (slower) | — | — | 58.7692 | 30.6158–84.5817 | 0.758× (slower) | 1.290625, 1.835542, 0.775875, 2.302, 1.71125 | 1.71125 |
| combined_width | warm | 4 | 20.348875, 18.813875, 51.743375, 21.952, 35.162417 | 21.952 | 2.030× | — | — | 21.952 | 18.8139–51.7434 | 2.030× | 2.1745, 0.771208, 1.5845, 0.84, 2.706209 | 1.5845 |
| combined_width | warm | 8 | 17.427375, 27.679375, 53.993875, 14.625041, 17.31875 | 17.4274 | 2.557× | — | — | 17.4274 | 14.625–53.9939 | 2.557× | 1.702958, 1.864458, 35.518584, 1.73975, 1.064542 | 1.73975 |
| combined_root | cold | 1 | 9.137458, 4.96175, 5.251041, 10.78225, 6.097584 | 6.09758 | 1.000× | 46.122959, 40.589708, 79.785292, 40.770417, 54.268 | 46.123 | 55.2604 | 45.5515–85.0363 | 1.000× | 22.868084, 13.340042, 65.656292, 11.548292, 21.374459 | 21.3745 |
| combined_root | cold | 2 | 6.077042, 9.614542, 12.797625, 4.482625, 6.887041 | 6.88704 | 0.885× (slower) | 44.628625, 48.384584, 131.432375, 40.455666, 53.584375 | 48.3846 | 57.9991 | 44.9383–144.23 | 0.953× (slower) | 15.015333, 12.767084, 53.330667, 13.754417, 18.266375 | 15.0153 |
| combined_root | cold | 4 | 6.260791, 6.14075, 6.279833, 5.436125, 7.981667 | 6.26079 | 0.974× (slower) | 34.820791, 42.577084, 105.306583, 44.736333, 55.33525 | 44.7363 | 50.1725 | 41.0816–111.586 | 1.101× | 20.30775, 15.84775, 45.360125, 27.80925, 15.823292 | 20.3077 |
| combined_root | cold | 8 | 4.235709, 6.851, 4.298584, 13.930458, 5.375916 | 5.37592 | 1.134× | 45.4065, 51.952, 94.526083, 88.401208, 65.633542 | 65.6335 | 71.0095 | 49.6422–102.332 | 0.778× (slower) | 15.525541, 48.436625, 58.743541, 13.300083, 29.618208 | 29.6182 |
| combined_root | warm | 1 | 2.68875, 2.488708, 30.176792, 7.197375, 2.599792 | 2.68875 | 1.000× | 47.1895, 37.564583, 63.636084, 91.541209, 56.423916 | 56.4239 | 59.0237 | 40.0533–98.7386 | 1.000× | 16.941125, 11.514417, 11.315084, 13.37725, 28.842834 | 13.3773 |
| combined_root | warm | 2 | 2.848958, 3.0225, 17.466125, 2.696583, 4.621834 | 3.0225 | 0.890× (slower) | 38.730333, 38.167084, 77.827375, 53.184542, 56.848667 | 53.1845 | 55.8811 | 41.1896–95.2935 | 1.056× | 19.116542, 17.655209, 11.187083, 14.511834, 24.472167 | 17.6552 |
| combined_root | warm | 4 | 3.059417, 6.329959, 20.20075, 3.593792, 3.488666 | 3.59379 | 0.748× (slower) | 63.781959, 54.740875, 95.581291, 44.063875, 59.516584 | 59.5166 | 63.0053 | 47.6577–115.782 | 0.937× (slower) | 15.900625, 19.766375, 67.42625, 11.328334, 14.682792 | 15.9006 |
| combined_root | warm | 8 | 2.31975, 2.355792, 4.761708, 3.049042, 10.504667 | 3.04904 | 0.882× (slower) | 30.523458, 64.727584, 88.384875, 58.4135, 65.335125 | 64.7276 | 67.0834 | 32.8432–93.1466 | 0.880× (slower) | 11.558083, 12.938959, 52.788125, 27.284083, 11.468375 | 12.939 |
| three_levels | cold | 1 | 8.603458, 4.125125, 23.676416, 8.244167, 10.869292 | 8.60346 | 1.000× | 8.067042, 8.977875, 9.619875, 17.256333, 7.457625 | 8.97787 | 18.3269 | 13.103–33.2963 | 1.000× | 5.0365, 4.002208, 6.717584, 5.064583, 25.005334 | 5.06458 |
| three_levels | cold | 2 | 5.077833, 9.253333, 3.699708, 9.319834, 3.479917 | 5.07783 | 1.694× | 15.927167, 11.786375, 11.188125, 14.336417, 11.059959 | 11.7864 | 21.005 | 14.5399–23.6563 | 0.873× (slower) | 3.803792, 3.743166, 73.308334, 2.959084, 7.556209 | 3.80379 |
| three_levels | cold | 4 | 4.363125, 4.038917, 5.069042, 15.470417, 3.763625 | 4.36313 | 1.972× | 13.683292, 7.917334, 14.518375, 11.420709, 7.554417 | 11.4207 | 18.0464 | 11.318–26.8911 | 1.016× | 4.56275, 2.914209, 21.01625, 3.024292, 3.05475 | 3.05475 |
| three_levels | cold | 8 | 4.104291, 4.083042, 11.052708, 6.796875, 3.775791 | 4.10429 | 2.096× | 7.708875, 12.474, 23.169958, 12.451041, 7.540875 | 12.451 | 16.557 | 11.3167–34.2227 | 1.107× | 2.994875, 3.13, 50.706334, 10.603375, 2.957958 | 3.13 |
| three_levels | warm | 1 | 4.450167, 6.388167, 2.385125, 10.722666, 6.587666 | 6.38817 | 1.000× | 14.429542, 8.282625, 62.813292, 17.050333, 10.778083 | 14.4295 | 18.8797 | 14.6708–65.1984 | 1.000× | 5.417458, 2.955625, 4.328208, 3.157542, 13.645584 | 4.32821 |
| three_levels | warm | 2 | 3.429667, 2.530125, 2.655292, 2.396291, 2.401708 | 2.53012 | 2.525× | 8.745792, 9.960167, 9.892416, 14.085042, 7.502333 | 9.89242 | 12.4903 | 9.90404–16.4813 | 1.512× | 4.155125, 3.067041, 2.885625, 6.427917, 3.054042 | 3.06704 |
| three_levels | warm | 4 | 3.956792, 2.279, 2.481625, 5.161333, 6.672834 | 3.95679 | 1.614× | 13.972459, 7.234417, 92.113, 9.616541, 15.366334 | 13.9725 | 17.9293 | 9.51342–94.5946 | 1.053× | 4.016125, 2.879833, 6.105041, 6.416084, 2.976208 | 4.01612 |
| three_levels | warm | 8 | 2.466833, 2.404625, 10.841542, 7.75325, 2.65575 | 2.65575 | 2.405× | 7.245042, 10.613041, 7.285959, 12.879917, 7.648292 | 7.64829 | 13.0177 | 9.71187–20.6332 | 1.450× | 2.924208, 6.51025, 2.9615, 4.921209, 8.830375 | 4.92121 |
| inventory_shared | cold | 1 | 2.873083, 1.805625, 1.815833, 3.696834, 1.940708 | 1.94071 | 1.000× | 56.696167, 50.476458, 227.377458, 59.134458, 61.118541 | 59.1345 | 62.8313 | 52.2821–229.193 | 1.000× | 9.902833, 8.062625, 8.299875, 8.035208, 17.162792 | 8.29988 |
| inventory_shared | cold | 2 | 1.508666, 2.259084, 2.020041, 1.83375, 1.52125 | 1.83375 | 1.058× | 44.884333, 45.931959, 204.061833, 64.424208, 109.50125 | 64.4242 | 66.258 | 46.393–206.082 | 0.948× (slower) | 8.091875, 8.636875, 48.716, 8.602541, 8.276083 | 8.60254 |
| inventory_shared | cold | 4 | 1.892875, 1.737541, 2.474334, 1.753917, 1.963375 | 1.89288 | 1.025× | 59.637958, 54.929666, 197.352917, 47.5885, 92.445208 | 59.638 | 61.5308 | 49.3424–199.827 | 1.021× | 11.838542, 11.57125, 32.840541, 15.168, 13.025667 | 13.0257 |
| inventory_shared | cold | 8 | 2.131417, 1.739042, 2.057459, 3.010916, 1.79275 | 2.05746 | 0.943× (slower) | 63.2855, 51.536708, 161.655417, 61.024541, 51.120958 | 61.0245 | 64.0355 | 52.9137–163.713 | 0.981× (slower) | 11.0455, 9.099, 8.305625, 9.448125, 8.193375 | 9.099 |
| inventory_shared | warm | 1 | 0.876, 1.153875, 49.223416, 0.860667, 0.9835 | 0.9835 | 1.000× | 52.221, 49.369542, 222.246041, 44.527333, 52.067708 | 52.0677 | 53.0512 | 45.388–271.469 | 1.000× | 8.63725, 8.947084, 8.209209, 18.539625, 11.924209 | 8.94708 |
| inventory_shared | warm | 2 | 0.91575, 0.865834, 4.530375, 0.866167, 0.854084 | 0.866167 | 1.135× | 44.405166, 51.241625, 60.257208, 60.394667, 40.778708 | 51.2416 | 52.1075 | 41.6328–64.7876 | 1.018× | 8.089833, 10.537125, 40.204125, 8.078458, 13.8285 | 10.5371 |
| inventory_shared | warm | 4 | 3.902333, 2.582458, 8.003958, 0.830833, 1.873208 | 2.58246 | 0.381× (slower) | 62.269458, 56.221417, 174.889417, 45.568375, 67.933167 | 62.2695 | 66.1718 | 46.3992–182.893 | 0.802× (slower) | 8.224625, 13.476791, 72.17975, 8.071916, 15.55825 | 13.4768 |
| inventory_shared | warm | 8 | 2.000042, 1.055875, 0.91575, 1.46275, 0.882333 | 1.05587 | 0.931× (slower) | 70.214583, 49.342458, 192.809417, 63.712541, 66.506791 | 66.5068 | 67.3891 | 50.3983–193.725 | 0.787× (slower) | 12.160417, 8.192833, 8.282459, 8.960084, 10.898667 | 8.96008 |
| inventory_triple | cold | 1 | 2.622292, 2.255209, 4.052541, 2.259291, 4.044708 | 2.62229 | 1.000× | 2558.4585, 2334.942083, 3014.593916, 2363.962958, 2781.82825 | 2558.46 | 2561.08 | 2337.2–3018.65 | 1.000× | 35.406916, 29.48025, 37.302041, 36.906209, 41.763208 | 36.9062 |
| inventory_triple | cold | 2 | 4.176709, 2.668166, 2.399417, 5.006083, 4.452334 | 4.17671 | 0.628× (slower) | 2600.787291, 2198.340416, 2335.806542, 2226.079167, 3028.173458 | 2335.81 | 2338.21 | 2201.01–3032.63 | 1.095× | 36.184834, 49.46075, 49.403042, 49.929333, 43.156916 | 49.403 |
| inventory_triple | cold | 4 | 8.281208, 6.705417, 3.510333, 5.3585, 8.309 | 6.70542 | 0.391× (slower) | 2345.083708, 2255.677084, 4483.966834, 2582.135375, 2736.815375 | 2582.14 | 2587.49 | 2262.38–4487.48 | 0.990× (slower) | 48.55, 33.795542, 77.399792, 39.399209, 35.293291 | 39.3992 |
| inventory_triple | cold | 8 | 2.826667, 20.331292, 10.162917, 3.883792, 4.536083 | 4.53608 | 0.578× (slower) | 2658.326959, 2378.523625, 3768.20525, 2118.289291, 2299.402625 | 2378.52 | 2398.85 | 2122.17–3778.37 | 1.068× | 34.999375, 45.955417, 64.988542, 35.031042, 43.491291 | 43.4913 |
| inventory_triple | warm | 1 | 1.472041, 1.16975, 3.256958, 2.330875, 1.47725 | 1.47725 | 1.000× | 2405.205833, 2219.34975, 2560.580083, 2130.476542, 2724.219834 | 2405.21 | 2406.68 | 2132.81–2725.7 | 1.000× | 33.223542, 44.822959, 30.033792, 35.773084, 38.285208 | 35.7731 |
| inventory_triple | warm | 2 | 3.101625, 3.189834, 2.311875, 1.500041, 2.379459 | 2.37946 | 0.621× (slower) | 2349.692958, 2405.987125, 2559.468875, 2360.314334, 2699.639917 | 2405.99 | 2409.18 | 2352.79–2702.02 | 0.999× (slower) | 46.714875, 41.880375, 44.203833, 43.49225, 55.913 | 44.2038 |
| inventory_triple | warm | 4 | 2.72675, 1.400542, 2.415208, 5.427958, 1.745584 | 2.41521 | 0.612× (slower) | 2388.789958, 2387.764708, 4097.658375, 2407.383875, 2308.204041 | 2388.79 | 2391.52 | 2309.95–4100.07 | 1.006× | 47.989291, 49.918417, 54.266458, 40.51, 41.128208 | 47.9893 |
| inventory_triple | warm | 8 | 2.213958, 1.236917, 1.473208, 1.5905, 5.336583 | 1.5905 | 0.929× (slower) | 2091.8645, 2448.281542, 2777.921458, 2184.463209, 2312.030375 | 2312.03 | 2317.37 | 2094.08–2779.39 | 1.039× | 35.865292, 48.57475, 61.643416, 40.8885, 44.199917 | 44.1999 |
