# Proposal: one graph type for the engine models

Status: proposed. Step 1 of the engine-model plan. Nothing in the compiler changes for this note.
The trial in section 6 converts one model and measures it.

## 1. The problem

Eight engine models are graph algorithms. All eight take the same input: nodes numbered from one,
a `count`, and `offsets`/`targets`, where the edges of node `n` are positions `offsets[n] + 1`
through `offsets[n + 1]` of `targets`. `VisibleSymbols` takes three such graphs.

Nothing names this shape. So:

- Ten `Assume` blocks state the same well-formedness rule by hand, in eight models.
- Each Swift caller builds the arrays itself. About 14 call sites shift between zero-based and
  one-based numbers.
- The outputs have no names either. A post-order, a partition, a search tree and a reach set are
  all `[Int]`. No edge between two models can state what it hands over, so composition cannot be
  checked.

## 2. The type

`NumberedGraph` is a `@TLAShared` struct with three fields: `count: Int`, `offsets: [Int]`,
`targets: [Int]`. Numbers start at one, as in TLA+.

A `@TLALibrary` next to it gives the operators every model now writes out:

| Operator | Meaning |
|---|---|
| `isGraph(g)` | the well-formedness rule that the ten `Assume` blocks state today |
| `firstEdge(g, n)`, `lastEdge(g, n)` | the positions of node `n`'s edges |
| `target(g, e)` | the node edge `e` leads to |

A model takes `let graph: NumberedGraph` in its `Configuration` and writes
`Assume(EngineGraphs.isGraph(config.graph))`.

On the Swift side, one zero-based builder makes a graph from `[[Int]]` successors. The +1 and -1
move into it. A `Numbering<Key>` maps names to node numbers and back for callers that number
declarations or modules.

## 3. The output vocabulary

| Type | Meaning | Produced by |
|---|---|---|
| `NodeOrder` | a sequence of distinct nodes | DependencyOrder, PostOrderClosure |
| `Partition` | a component number for each node | StronglyConnectedComponents |
| `NodeSet` | a level above zero for each node | ShortestTraceSearch with goal 0 |
| `Forest` | a parent and a parent edge for each node | ShortestTraceSearch, PostOrderClosure |
| `Path`, `Cycle` | a walk along edges | ShortestTraceSearch, PostOrderClosure, DependencyOrder |

These start as library predicates over plain arrays (`isOrder(g, o)`, `isPartition(g, p)`), not new
state types. A model's state stays plain arrays, so the generated machine does not change shape.

## 4. Edge transforms

The glue between models today is hand-written Swift. Each becomes a library operator with one
definition, used by the Swift caller and the models alike:

| Transform | Used between |
|---|---|
| `renumbered(g, order)` | PostOrderClosure and VisibleSymbols |
| `induced(g, set)` | ShortestTraceSearch and PostOrderClosure in the export |
| `condensed(g, partition)` | StronglyConnectedComponents and the liveness steps after it |
| `reversed(g)` | callers that search backwards |

## 5. How composition is checked: contracts, not a second run

A library holds helper functions and shared types. It does not hold machines, so one model cannot
run another model's algorithm. Writing the algorithm again as a helper would be a second copy,
which "One Way" forbids.

So an edge is checked by contract. Each model states, as library predicates:

- its **assumption**: what it needs of its input (today's `Assume`);
- its **guarantee**: what its finished run promises of its output (today's `finishedRun...`
  invariant).

An edge from A to B, through transform T, is correct when A's guarantee implies B's assumption of
T's result. This is checked as one more invariant of A's finished run, for example in
PostOrderClosure:

```swift
Invariant("finishedOrderFeedsVisibleSymbols") {
    !finished || !state.cycle.isEmpty
        || EngineGraphs.isOrderedDAG(EngineGraphs.renumbered(config.graph, state.order))
}
```

With layer 1 (TLC checks each model over every small input), every edge contract then holds for
every small input, and a chain is correct when every edge is. This is ordinary assume-guarantee
reasoning. It needs no new construct, keeps one copy of each algorithm, and Pair stays the
construct for machines that interleave.

What a contract cannot show: a property of the whole chain that no single edge states, such as
"the reported lasso is fair". That comes from composing the guarantees by hand in the proof note
for that chain.

## 6. The trial: StronglyConnectedComponents alone

Convert one model before the other seven. It is on the liveness checker's hot path, so it shows
the cost.

1. Add `NumberedGraph` and `EngineGraphs` with `isGraph`, `firstEdge`, `lastEdge`, `target`.
2. Give `StronglyConnectedComponents.Configuration` one `graph` field and use the operators.
3. Move its two callers (`LivenessChecker`, `CallCycles`) to the Swift builder.
4. Regenerate the machines and check the fixed point (`scripts/generate-engine-machines.sh --check`).

Pass when all of these hold:

- the model tests, the witness tests against the hand-written search, and the per-input TLC tests
  pass unchanged;
- `EmitterGapBenchmarkTests` (`SWIFTTLA_EMITTER_GAP_BENCHMARK=1`) at 1,000, 10,000 and 100,000
  states is within 5% of `main` for both `makeMachine` and the run;
- the exported TLA+ uses the library operators, and TLC accepts it.

If the trial fails on speed, the fallback is the Swift builder alone, with the models unchanged.

## 7. Where the types live

Engine machines are generated into the `SwiftTLA` runtime and cannot import another module. The
types therefore live in `SwiftTLA` itself and are linked by the plugin that expands the engine
models. The trial confirms that a `@TLAShared` struct with array fields works as a configuration
field there. If it does not, that is the first finding to report.

## Questions this trial answers

1. Does a `@TLAShared` struct with array fields work as a configuration field?
2. Does reading through it cost speed on the hot path?
3. Can the engine plugin link a library declared inside `SwiftTLA`?
