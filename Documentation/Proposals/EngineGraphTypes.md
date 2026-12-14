# Proposal: one graph type for the engine models

Status: in trial. The type, its operators and the Swift surface for StronglyConnectedComponents are
built. The model itself still takes `count`, `offsets` and `targets`: section 9 says what the
compiler needs before it can take one `graph` field.

## 1. The problem

Eight engine models store edges in the same array layout: a `count`, and `offsets`/`targets`, where
the edges of item `n` are positions `offsets[n] + 1` through `offsets[n + 1]` of `targets`.

- **Five take exactly one graph** (edges between nodes of one set): StronglyConnectedComponents,
  DependencyOrder, PostOrderClosure, ShortestTraceSearch and ValueNumbering. Some add rules of their
  own; DependencyOrder also needs each node's edges in increasing order.
- **Three use the layout for something else.** BipartiteMatching's edges go from left vertices to a
  separate set of right vertices. InitializationCertificate's go from plan entries to variables.
  VisibleSymbols has three offset lists, and only its module edges join nodes of one set.
- The three control models (EffectDelivery, ExplorationControl, SimulationControl) have no graph.

Nothing names this layout. So:

- Ten `Assume` blocks state the same well-formedness rule by hand, in eight models.
- Each Swift caller builds the arrays itself. About 14 call sites shift between zero-based and
  one-based numbers.
- The outputs have no names either. A post-order, a partition, a search tree and a reach set are
  all `[Int]`. No edge between two models can state what it hands over, so composition cannot be
  checked.

## 2. The type

`NumberedGraph` is a `@TLAShared` struct with three fields: `count: Int`, `offsets: [Int]`,
`targets: [Int]`. Numbers start at one, as in TLA+.

None of the models has named operators for it today: each writes the expressions out by hand, for
example `config.offsets[state.current + 1]` for the last edge of a node. A `@TLALibrary` next to the
type names them once:

| Operator | Meaning |
|---|---|
| `isGraph(g)` | the well-formedness rule, with targets among the graph's own nodes |
| `isAdjacency(a, targetCount)` | the same layout with targets in a separate set of `targetCount` items, for the three models that are not one graph |
| `firstEdge(of: n, in: g)`, `lastEdge(of: n, in: g)` | the positions of node `n`'s edges |
| `target(of: e, in: g)` | the node edge `e` leads to |

A model takes `let graph: NumberedGraph` in its `Configuration` and writes
`Assume(EngineGraphs.isGraph(config.graph))`.

On the Swift side, one zero-based builder makes a graph from `[[Int]]` successors. The +1 and -1
move into it. A `Numbering<Key>` maps names to node numbers and back for callers that number
declarations or modules.

## 3. The Swift surface

The inside of a model stays close to PlusCal: one-based numbers, so the export maps line by line.
What callers see should read as Swift:

- zero-based numbers, a typed `NodeID` rather than `Int`, and `graph.successors(of:)`;
- `nil` where a model uses `0` for "none" (no parent, not discovered);
- an enum result rather than flags and codes, for example `.ordered(order)` or `.cycle(path)`
  from DependencyOrder, and a named reason from InitializationCertificate rather than 1 to 4.

- real result types for callers, such as a `Partition` with `component(of:)`, as `CallCycles`
  already wraps its result. Plain arrays stay in the model state, so the machines keep their shape.

Inside the models, the same applies as far as the language allows: an enum for an outcome code,
an optional for a `0` that means "none", and argument labels on the library operators
(`EngineGraphs.lastEdge(of: node, in: graph)`). The trial tries these on StronglyConnectedComponents.
Member syntax inside a model (`graph.edges(of: node)` returning a range) reads best but is a separate
language feature; it does not hold up this work.

## 4. The output vocabulary

| Type | Meaning | Produced by |
|---|---|---|
| `NodeOrder` | a sequence of distinct nodes | DependencyOrder, PostOrderClosure |
| `Partition` | a component number for each node | StronglyConnectedComponents |
| `NodeSet` | a level above zero for each node | ShortestTraceSearch with goal 0 |
| `Forest` | a parent and a parent edge for each node | ShortestTraceSearch, PostOrderClosure |
| `Path`, `Cycle` | a walk along edges | ShortestTraceSearch, PostOrderClosure, DependencyOrder |

These start as library predicates over plain arrays (`isOrder(g, o)`, `isPartition(g, p)`), not new
state types. A model's state stays plain arrays, so the generated machine does not change shape.

## 5. Edge transforms

The glue between models today is hand-written Swift. Each becomes a library operator with one
definition, used by the Swift caller and the models alike:

| Transform | Used between |
|---|---|
| `renumbered(g, order)` | PostOrderClosure and VisibleSymbols |
| `induced(g, set)` | ShortestTraceSearch and PostOrderClosure in the export |
| `condensed(g, partition)` | StronglyConnectedComponents and the liveness steps after it |
| `reversed(g)` | callers that search backwards |

## 6. How composition is checked: contracts, not a second run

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

## 7. The trial: StronglyConnectedComponents alone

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

## 8. Where the types live

Engine machines are generated into the `SwiftTLA` runtime and cannot import another module.

The first attempt declared the type and library inside `SwiftTLA`. SwiftPM refuses it:
`cyclic dependency declaration found: ... SwiftTLA -> SwiftTLADeclarations -> SwiftTLA`.
`@TLAShared` and `@TLALibrary` come from `SwiftTLADeclarations`, which depends on `SwiftTLA`.

So the types take the machines' route: their source sits beside the engine models, outside the
runtime, and `swifttla-generate` writes their plain Swift into `Sources/SwiftTLA/Generated`. The
generator accepts a file that holds only `@TLAShared` types and `@TLALibrary` enums, as well as a
model.

## 9. What the compiler refuses

Both were found by converting StronglyConnectedComponents and running `swifttla-generate` on it.

1. **A library cannot read the array fields of a shared type.** `EngineGraphs.isGraph` stops with
   "Helper function 'isGraph' uses an expression the model language does not support". The same
   function compiles when the model declares it. `composeLibrary` reads the types the library
   declares itself and does not add the linked `@TLAShared` types.
2. **A record has no configuration domain.** `let graph: NumberedGraph` stops with "Invalid
   Configuration input domain". `@TLADomain` can spell the set of all such records as a mapping over
   `Int.all` and `Sequences(of: Int.all)`. The machine is then generated, but the export stops with
   "The mathematical integer domain cannot be exhaustively enumerated". It needs the TLA+ record set
   `[count: Int, offsets: Seq(Int), targets: Seq(Int)]`, which the language does not have.

## Questions this trial answers

1. Does a `@TLAShared` struct with array fields work as a configuration field? Not yet (section 9).
2. Does reading through it cost speed on the hot path? Not measured.
3. Can the engine plugin link a library declared inside `SwiftTLA`? Yes, when it is generated there
   (section 8).
4. Do a typed `NodeID` and optionals work inside a model? Not tried. `NodeID` is on the Swift side only.
