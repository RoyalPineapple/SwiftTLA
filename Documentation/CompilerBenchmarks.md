# Compiler growth and buffer measurements

Run one sample at a time through the macOS guard. Keep the output and the first failing size. Record the revision, Swift and SDK versions, hardware, and job count for comparisons. The existing Nano Medium performance gate still applies.

## Compiler growth

Run each axis in ascending size order. Stop that axis at the first failed or interrupted sample.

| Axis | Sizes | Change |
|---|---|---|
| `actions` | 1, 4, 16, 64 | Number of sequential actions, one write per action |
| `writes` | 1, 4, 16, 64, 256 | Repeated writes to the same variable in one action |
| `forks` | 1 through 12 | Consecutive binary forks, one root write per arm and a final write |
| `depth` | 1, 4, 16, 64, 128 | Left-associative additions in one RHS |

```sh
SWIFTTLA_COMPILER_GROWTH_AXIS=writes SWIFTTLA_COMPILER_GROWTH_SIZE=16 \
  scripts/local-validation.sh swiftpm-test CompilerGrowthBenchmarkTests/sample 4
```

The default `SWIFTTLA_COMPILER_GROWTH_STAGE=client` measures all phases. Use `lowered` to stop after source compilation or `expansion` to stop after macro expansion when isolating a resource limit. Record the last completed phase. Use the same stage and flags for comparisons.

The source compilation measurement counts occurrences in the lowered action tree, including conditionals, definitions, and RHS nodes. Each fork contributes two continuations, so more definitions can be measured even when there are few authored branch statements. The scheduler also copies the remaining input into an array each time it processes a statement. Those transient slices never appear in the lowered tree. Attribute their time or memory separately with a scheduler profile. `compileModelWall` includes parsing and resolution. `expansionWall` measures the engine expansion host from source, including its compiler work. The optimized external client build measures compile and link together, with peak compiler memory from Darwin `time -lp`. The client checks action labels and complete successor snapshots, independently expected arithmetic, first overflow and rollback, and a disabled guard that suppresses overflow before measuring public send.

## Two collection writes

```sh
SWIFTTLA_BUFFER_BENCHMARK_MODE=aliased SWIFTTLA_BUFFER_BENCHMARK_WIDTH=128 \
SWIFTTLA_BUFFER_BENCHMARK_ARTIFACTS=/absolute/existing/empty-output-directory \
  scripts/local-validation.sh swiftpm-test CompilerBufferBenchmarkTests/sample 4
```

Run both `unique` and `aliased` at widths 16, 128, and 512. The client commits two element writes to separate arrays. It warms the buffers with one send and, in aliased mode, retains the complete prior Swift state through each send. Failure, disabled guard and subsequent success are checked before the timed loop. The counters record buffer address changes. They cannot count transient allocations.

The optional directory retains the optimized executable and a separate optimized SIL emission of the same consumer source. The build timing excludes SIL emission and execution. Inspect SIL for the two replacement stores and buffer uniqueness checks, then profile the retained executable with Instruments Allocations to count allocations in the measured send loop. Use distinct output directories for different revisions. The harness refuses to replace an existing named output.
