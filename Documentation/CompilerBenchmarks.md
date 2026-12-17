# Compiler growth and buffer measurements

Run one sample at a time through the macOS guard. Keep the output and the first failing size. Record the revision, Swift and SDK versions, hardware, and job count for comparisons. The existing Nano Medium performance gate still applies.

The timed clients take a process input, `SWIFTTLA_MEASUREMENT_SEED`, which defaults to 37 and accepts integers from 0 to 255. The growth client varies legal starting values, and the collection and feature clients prepare their state with untimed sends. Each timed driver is compiled as a separate Swift file. It uses public sends and returns values that the client checks after timing. Use the same seed across paired measurements, and retain the reported seed and result. Earlier timings from clients with fixed starts and no separate driver are a different workload.

## Compiler growth

Run each axis in ascending size order. Stop that axis at the first failed or interrupted sample.

| Axis | Sizes | Change |
|---|---|---|
| `actions` | 1, 4, 16, 64 | Number of sequential actions, one write per action |
| `writes` | 1, 4, 16, 64, 256 | Repeated writes to the same variable in one independent step |
| `forks` | 1 through 12 | Consecutive binary forks in one independent step, one root write per arm and a final write |
| `depth` | 1, 4, 16, 64, 128 | Left-associative additions in one RHS of an independent step |

```sh
SWIFTTLA_COMPILER_GROWTH_AXIS=writes SWIFTTLA_COMPILER_GROWTH_SIZE=16 \
  scripts/local-validation.sh swiftpm-test CompilerGrowthBenchmarkTests/sample 4
```

The default `SWIFTTLA_COMPILER_GROWTH_STAGE=client` measures all phases. Use `lowered` to stop after source compilation or `expansion` to stop after macro expansion when isolating a resource limit. Record the last completed phase. Use the same stage and flags for comparisons.

The source compilation measurement counts occurrences in the lowered action tree, including conditionals, definitions, and RHS nodes. Each fork contributes two continuations, so more definitions can be measured even when there are few authored branch statements. Transient copies of source suffixes never appear in the lowered tree. Attribute their time or memory separately with a scheduler profile. `compileModelWall` includes parsing and resolution. `expansionWall` measures the engine expansion host from source, including its compiler work. The optimized external client build measures compile and link together. Peak resident memory is reported in bytes from Darwin or GNU `time` when available. It measures the reported command's peak RSS. The client checks action labels and complete successor snapshots, independently expected arithmetic, first overflow and rollback, and a disabled guard that suppresses overflow before measuring public send.

## Two collection writes

```sh
SWIFTTLA_BUFFER_BENCHMARK_MODE=aliased SWIFTTLA_BUFFER_BENCHMARK_WIDTH=128 \
SWIFTTLA_BUFFER_BENCHMARK_ARTIFACTS=/absolute/existing/empty-output-directory \
  scripts/local-validation.sh swiftpm-test CompilerBufferBenchmarkTests/sample 4
```

Run both `unique` and `aliased` at widths 16, 128, and 512. The client commits two element writes to separate arrays. The harness checks that the generated in-place step contains both element stores. It warms the buffers with one send and, in aliased mode, retains the complete prior Swift state through each send. Failure, disabled guard and subsequent success are checked before the timed loop. The counters record buffer address changes. They cannot count transient allocations.

The optional directory retains the optimized executable and a separate optimized SIL emission of the same consumer source. The build timing excludes SIL emission and execution. Inspect SIL for the two replacement stores and buffer uniqueness checks, then profile the retained executable with Instruments Allocations to count allocations in the measured send loop. Use distinct output directories for different revisions. The harness refuses to replace an existing named output.

## Initialization and sequence writes

```sh
SWIFTTLA_RUNTIME_HISTORY_BENCHMARK=1 \
  swift test -c release -Xswiftc -enable-testing --filter RuntimeHistoryBenchmarkTests
```

The suite prints every timed sample in order. The initialization models have 1, 4 and 16 fields and two starts each. The `literal` models cannot fail. In the `dependent` models every field after the first is a checked addition to the field before it. The sequence samples call the runtime operations that generated steps call, on buffers of 16, 256, 4,096 and 65,536 elements. A `unique` buffer has one owner. A `shared` buffer is still owned by the original at each write, so its time includes the copy.

## Application feature cost

```sh
SWIFTTLA_FEATURE_COST_SHAPE=machine SWIFTTLA_FEATURE_COST_HOST=preexpanded \
SWIFTTLA_FEATURE_COST_EDIT=baseline SWIFTTLA_FEATURE_COST_CONFIGURATION=release \
SWIFTTLA_FEATURE_COST_ARTIFACTS=/absolute/existing/empty-output-directory \
  scripts/local-validation.sh swiftpm-test ExternalFeatureCostTests/sample 4
```

Compare `empty`, `reducer` and `machine` with the same compiler, SDK and optimization. The empty client and reducer link only Swift's own runtime. The reducer and machine accept the same bounded sequence and refuse the same later sends. The guard edit changes only the bound in the feature file. The unrelated edit changes only the version in the presentation file. Repeat each sample separately and alternate their order.

The default `plugin` sample exercises the consumer compiler's actual macro plugin. The `preexpanded` machine sample measures source expansion separately and compiles the result without loading the plugins. Both machine samples link against the same SwiftTLA products. The retained executable and link map attribute application code size separately from host tooling. Use Instruments Allocations on the retained executable for allocation counts. Set `SWIFTTLA_FEATURE_COST_EDIT=guardEdit` when profiling a guard-edited executable so its independent expected transition count matches the sample.

Set `SWIFTTLA_FEATURE_COST_CHECK=1` for a separate machine sample. A fixed start and a guard-bounded counter give one complete snapshot per reachable value, including the terminal value. The retained path from that last state has one row per snapshot, which measures a different operation from admitting and expanding states. A lower cap rejects the search as incomplete. This sample reports exploration and trace cost separately from public send.

These are complete external client compiler invocations against prebuilt package products. Incremental invalidation and host dependency compilation require the standalone [remote client rehearsal](RemoteClientRehearsal.md). On a disposable runner resolve once and retain the lockfile. Record clean Debug and Release build times and peak memory in separate scratch directories, then use each same directory for the warm, guard edit and unrelated edit phases. Record which targets and macro tools recompile, record a link map and use the exact same resolved revision on any platforms being compared. Record the selected Xcode, SDK and deployment target for the separate iOS build.

On a disposable Ubuntu runner, create an isolated directory and set `SWIFTTLA_VALIDATION_SCRATCH_PATH` to it. Run the same Swift Testing filter through `scripts/run-with-swift-resource-monitor.sh` with the CI compiler flags, dependency pin, and a job timeout. The external client links the SwiftPM objects from the active test build, including the Linux Crypto shims for the machine shape. macOS also supports the configured Xcode product layout. Use the same test-build configuration when comparing client flags.
