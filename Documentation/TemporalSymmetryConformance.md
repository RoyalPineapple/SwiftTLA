# Temporal and symmetry comparison

This hosted check compares complete behavior for selected finite SwiftTLA
configurations with pinned TLC. The manifest declares the configurations and
exploration settings. The toolchain lock identifies the common TLC tools.

## Temporal cases

The manifest supplies finite exploration bounds and fairness configurations.
Each configuration selects a typed Swift model. Native checking explores its
generated Swift transitions once, then validation checks every declared temporal
property. The native property results must cover exactly the compiler's declared
properties. There is no separate property registry or per-case stuttering flag.

TLC receives the TLA+ exported from that same model. Each comparison requires:

- matching property verdicts;
- complete graphs with identical initial states, states, and labeled edges;
- native and TLC counterexamples that start at initial states and follow their
  graph's transitions or implicit stuttering, as allowed by the generated
  specification's `[Next]_vars` semantics.

Safety counterexamples remain finite. Liveness counterexamples retain their
closed cycles. Counterexamples need not be identical between engines.


The native checker reports vacuity when the selected fairness conditions admit
no reachable infinite behavior. TLC may return success for the corresponding
universal temporal formula. These observations are distinct in comparison, and
vacuity cannot meet a positive native expectation. State invariants and
top-level action invariants can still have finite counterexamples when the fair
behavior population is empty.

A native temporal safety report can retain a concrete terminal arrival excluded
from the graph. The streaming parity runner carries that verdict alongside the
admitted graph. The graph-only comparison requires every witness endpoint and
edge to occur in its independently captured graph, so it leaves an excluded
terminal witness unqualified. The boundary probes test the actual arrivals
against pinned TLC separately.

A configured `VIEW` selects the visited-state identity in both backends. If the
native checker observes omitted snapshots, the retained graph can support
concrete counterexamples while temporal and refinement satisfaction remain
unavailable. The raw TLC exit result is an observation of that configured check.
Comparison cannot qualify it as a stronger positive result by agreeing on the
same projected graph.

Each finite configuration captures its complete TLC graph once in a property-free
pass. All property comparisons reuse that graph, bound to its original module,
exploration bounds, arguments, environment, and tool pin. A failed shared capture
makes every property comparison unavailable; it is not retried per property.

Each TLC property invocation captures graph events and any counterexample
together. A completed property graph must agree with the shared graph. Timeouts,
malformed data, and incomplete comparisons cannot succeed.

The validation applies to the finite configurations in this manifest.

Artifacts are grouped by finite model configuration. Each model directory owns
one `source-input`, one `swift-graph.jsonl`, and the independently captured
`complete-graph/tlc-graph.jsonl`. Property reports live below
`properties/<property-name>/`; their comparison JSON contains both verdicts and
any native or TLC counterexamples. Graphs are not copied into property folders.
Native graph artifacts remain available even if the TLC toolchain is unavailable.

### Native leads-to traversal

The native checker finds the states reachable from the triggers without crossing
the response. For each witness it finds a prefix from a checked start to a trigger,
then searches the response-free graph from that trigger to the cycle. Both searches
use `ShortestTraceSearch`. The cycle through each candidate state comes from
`FairCycleSearch`: the shortest fair closed walk, then the first in state order
and action order. Prefix reconstruction uses the original labeled edge
position, including after filtering edges. Edges compare by action and then target,
with input order breaking ties between parallel edges. Among candidate witnesses,
the checker compares prefix length, cycle length, state sequence, and action sequence.

For one response scope, a retained predecessor tree answers multiple destinations
from the same source. The cache keeps predecessor storage linear in the graph.
Sources beyond that capacity can require a new search for a different destination.

`LivenessTraversalTests/manyTriggerWitness` checks 64 triggers and two tied fair
cycles. Its earlier action leads through the response, its surviving parallel
edges distinguish original labels, and its second query changes the response on the
same checker. Repeated destinations exercise prefix reuse, and the shortest witness
comes from a source encountered after the bounded prefix cache fills. The test
checks verdicts, fair components and exact witness
edges. The separate `LivenessTraversalBenchmarkTests/largeTransitionWitness`
measures the existing 500,000-state workload. The many-trigger case has no timing
assertion or search-count instrumentation.

## Symmetry cases

Each symmetry case uses one generated Swift machine. SwiftTLA renders raw and
reduced TLC configurations from the same resolved model.

The case retains three complete graphs: the unreduced generated Swift graph,
the raw TLC graph, and the symmetry-reduced TLC graph. It compares the two raw
graphs exactly, then validates the reduced TLC graph's representatives and
quotient transitions under the declared permutations. Native checking does
not construct a reduced graph or discard distinct states.

The upstream corpus comparison does not check symmetry-reduced TLC runs; these
four cases do. The corpus comparison runs every case with symmetry reduction disabled,
including the cases whose upstream configuration selects `SYMMETRY`; see
[what a match does not mean](FiniteGraphComparison.md#what-a-match-does-not-mean).

## Run the hosted comparison

The comparison is the `Temporal and symmetry parity` job of
`validation-pipeline.yml`. Dispatch the full matrix for a candidate commit,
leaving both case selectors and all replay inputs empty.

```sh
gh workflow run validation-pipeline.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref main \
  -f swift_tla_sha="$swift_tla_sha" \
  -f admission_mode=candidate
```

For release admission use `admission_mode=admission` under the [release
procedure](ProductionReadiness.md#qualify-a-release-commit). Focused and
family dispatches skip this job.

The job verifies checkout of the requested SHA, downloads the prepared
validator from the same run and verifies its binary digest and toolchain
identity. It uses the manifest and toolchain lock from that checkout. Download
`temporal-symmetry-<SHA>-<run ID>-<attempt>` before it expires under the
repository's Actions retention setting. Check `source-sha.txt`,
`validator-origin.json` and each `case-outcome.json` before crediting a result.
The job attempts to upload available output even after a failure.

The manifest's native state limits bound native exploration. TLC invocations
have a separate process timeout, and the hosted job has a 45-minute limit.
A job that hits its time limit can leave only partial results. The validator
process uses the following exit codes.

| Exit | Result |
| ---: | --- |
| `0` | Every declared case matches. |
| `1` | At least one complete comparison differs. |
| `2` | At least one case cannot produce a complete comparison. |
