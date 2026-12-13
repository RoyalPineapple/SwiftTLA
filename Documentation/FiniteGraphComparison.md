# Independent validation pipeline

## Product and validation boundary

The SwiftTLA product owns the DSL, compiler, generated Swift machine, TLA+ export,
and native checker. An application can generate and check a machine without TLC,
the upstream examples, this pipeline, or GitHub Actions.

The authored ports live in the `Ports` Swift package. The `tlc-validate` checker
uses their registered scenarios for native and TLC comparisons and for PlusCal
export. Validation infrastructure owns the TLC bridge, evidence caches, and hosted comparison.
It consumes generated machines, rendered TLA+ bundles, and native check events.
It does not define transitions, property predicates, or native check results.
SwiftTLA does not depend on these targets.

SwiftTLA exports the resolved check kinds and formal names as a
`RenderedCheckSelection`. The parity target alone combines those selections
with upstream reference declarations; no upstream reference bundle is
constructed by the product. The module bundle's public configuration-copy
operation preserves the original source, imports, and provenance.

Parity adapters read SwiftTLA's public rendered actions, check metadata, and
selected TLA+ bundles. The private configuration and compiler representation
remain inside SwiftTLA. The adapter may select and compare checks, but it may
not supply their model semantics.

The native checker and TLC use separate transition and property logic. Their
output adapters write the same evidence format for comparison. If the parity
jobs are removed, SwiftTLA can still generate and check machines. Only the
external agreement evidence is lost.

The generated Swift machine and generated TLA+ are checked independently.
The native checker reads only generated machine state and transitions. TLC reads
only the generated TLA+ bundle. Neither checker consumes the other's result.

The `dsl-native-parity` job compares their selected invariant, reachability,
temporal, refinement, and deadlock verdicts. When both finish exhaustive
exploration, it also compares the **complete** initial-state set, canonical
state set, and labeled edge set.

The comparator assigns one rank to each complete canonical state value. It
maps each edge to its source rank, action label, and destination rank. It
compares directed edge sets, so repeated identical edges count once. Edge
multiplicity is not part of graph equality. Equal counts or fingerprints alone
cannot establish parity.

A legitimate early counterexample can establish a selected check's verdict,
but does not claim complete graph parity or a verdict for a selected deadlock
check that TLC never reached. The reports retain that selection explicitly.
Missing, malformed, truncated, or unsupported evidence fails closed.

The `upstream-parity` job is separate. It runs TLC on the DSL-generated TLA+
and the pinned upstream TLA+ fixture using the declared configuration. It
compares the same verdicts and, for exhaustive runs, the complete graphs.
Only this job stages upstream examples. It never invokes the native checker.

Both jobs retain their TLC inputs, stdout/stderr, process record, graph-event
stream, counterexample when present, native event stream when applicable, and
machine-readable comparison report. The generated-TLA oracle report records a
content identity covering the TLA+ modules, configuration, pinned toolchain,
bridge, and TLC arguments. This identity can distinguish unchanged oracle
inputs from a changed SwiftTLA revision.

[`Verification/FiniteGraph/cases.json`](../Verification/FiniteGraph/cases.json)
declares the currently represented upstream configurations. The generated
machine scenarios are declared in the SwiftTLA corpus. Both lists are
enumerated by the validator, so a newly declared case enters the appropriate
hosted matrix without a manually maintained workflow list.

## What a match does not mean

Four limits apply to every result from this pipeline.

**Property agreement is verdict-level.** Both jobs compare the verdict of each
selected invariant, property, deadlock check, and postcondition by name. They
do not compare the predicates themselves or their value in each state. A port
invariant, or a miscompiled invariant, that is weaker than upstream's but still
holds on every reachable state produces the same "satisfied" verdict and
passes. Graph equality protects states and transitions, not property text.

**Seven upstream comparisons rewrite the upstream states first.** For these
cases the port stores a variable in a different shape from upstream. The
`upstream-parity` job rewrites each upstream TLC state into the port's shape
before comparing it with the generated-TLA graph. The rewrites are declared in
[`Ports/Sources/PortRegistry/PublishedPorts.swift`](../Ports/Sources/PortRegistry/PublishedPorts.swift)
and applied only to the upstream reference graph, in `readBinary` in
[`ValidationEvidenceComparison.swift`](../Sources/UpstreamParity/Conformance/ValidationEvidenceComparison.swift)
(`CanonicalBinaryState.mappingUpstreamTuples`, then
`CanonicalBinaryState.wrappingIndexedField`). The generated-TLA graph and the
`dsl-native-parity` job are not rewritten.

| Cases | Upstream variable | Rewrite |
| --- | --- | --- |
| `dining-philosophers`, `ap-dining-philosophers` | `hungry`, a per-process sequence of Booleans | Renamed to `philosopher`; element *i* becomes the one-field record `[hungry \|-> hungry[i]]`. |
| `readers-writers`, `ap-readers-writers` | `waiting`, a sequence of pairs | Each pair `<<k, a>>` becomes the record `[kind \|-> k, actor \|-> a]`. Sequence order is kept. |
| `bosco-bosco`, `bosco-apbosco` | `sent`, a set of pairs; `rcvd`, a per-process sequence of sets of pairs | Each pair `<<s, e>>` becomes `[sender \|-> s, echo \|-> e]`. Set elements are re-sorted into canonical order. |
| `ewd840-anim-0` | `history`, a triple | `<<s, r, a>>` becomes `[lastSender \|-> s, lastRecipient \|-> r, action \|-> a]`. |

Each rewrite maps every tuple slot to exactly one named field and drops no
participant, field, or value. A state that does not have the declared shape,
or a declared layout that is never used, fails the comparison.

**Symmetry reduction is off in every case.** Every case in `cases.json`
declares `"symmetryReduction": "disabled"`, and the manifest reader rejects any
other value. When the upstream configuration selects `SYMMETRY`, the reference
run drops that line and keeps the rest of the model declarations, so both
sides compare the complete unreduced graph, not upstream's reduced run as
published. These eleven cases are affected:

| Case | Upstream configuration | Symmetry |
| --- | --- | --- |
| `checkpoint-coordination` | `checkpoint-coordination/MCCheckpointCoordination.cfg` | `NodeSymmetry` |
| `checkpoint-coordination-failure` | `checkpoint-coordination/MCCheckpointCoordinationFailure.cfg` | `NodeSymmetry` |
| `flash-mutex` | `flash-protocol/MCFlashWithMutex.cfg` | `Symmetry` |
| `german-control` | `german-protocol/MCGermanControl.cfg` | `Symmetry` |
| `german-data` | `german-protocol/MCGermanData.cfg` | `Symmetry` |
| `german-mutex` | `german-protocol/MCGermanCMPWithMutex.cfg` | `Symmetry` |
| `keyvaluestore-mckvsnap` | `kvsnap-published/MCKVsnap.cfg` | `TxIdSymmetric` |
| `multipaxos-smr-multipaxos-mc-small` | `multipaxos-smr/MultiPaxos_MC_small.cfg` | `SymmetricPerms` |
| `paxos-mcpaxos` | `paxos-singleton/MCPaxos.cfg` | `MCSymmetry` |
| `paxos-mcvoting` | `paxos-voting/MCVoting.cfg` | `MCSymmetry` |
| `simplifiedfastpaxos-paxos` | `simplified-fast-paxos/Paxos.cfg` | `PaxosSymmetry` |

Paths are under `Verification/FiniteGraph/fixtures/`. The `kvsnap` case uses a
local copy of `MCKVsnap.cfg` with the `SYMMETRY` line already removed (see its
fixture README). Symmetry-reduced behavior is checked only by the separate
[temporal and symmetry conformance](TemporalSymmetryConformance.md) cases.

**Not every case has an upstream source.** Of the 186 cases in `cases.json`,
two (`string-literals` and `action-references`) are internal comparison
fixtures registered in
[`ModelValidationCorpus.swift`](../Sources/UpstreamParity/ValidationModels/ModelValidationCorpus.swift).
They have no `sourceInput` and no upstream module; their reference TLA+ is
written in this repository. The remaining 184 cases come from the pinned
upstream examples.

## Comparing the right behavior

Begin with the case ID in the [registry](../Ports/Verification/FiniteGraph/cases.json).
For that ID retain the root, configuration, imports in registry order, dependency
edges, selected checks and effective options. Check the original module and CFG
hashes before comparing either generated graph. The generated definitions can
have different names. Compare actions with their actual arguments and retain
the selection for each property pass.

| Registered ID | Reference inputs and behavior | What to check in the generated bundle |
|---|---|---|
| `dijkstra-mutex-0` | [Safety](../Ports/Verification/FiniteGraph/fixtures/dijkstra-mutex/MC.tla) uses four processes, `Spec` and mutual exclusion. | `Proc` contains p1 through p4. The per-process weak fairness group includes `ncs`. No deadlock-freedom temporal property is selected. |
| `dijkstra-mutex-1` | [Liveness](../Ports/Verification/FiniteGraph/fixtures/dijkstra-mutex-lspec/MC.tla) uses three processes, `LSpec`, mutual exclusion and `DeadlockFreedom`. | `Proc` excludes p4 even if p4 is declared. `SwiftTLAProfile0` excludes the noncritical step from the fair group. Compare `DeadlockFreedom` separately from the absence of a deadlocked state. |
| `chang-roberts-mc` | [MC](../Ports/Verification/FiniteGraph/fixtures/chang-roberts/MCChangRoberts.cfg) selects three nodes with the identity ordering, `Spec`, type, correctness and liveness. | The identifier sequence is 1, 2, 3. Check per-node weak fairness on the group of `n0` and `n1` and the selected liveness result. |
| `chang-roberts-ap` | [AP](../Ports/Verification/FiniteGraph/fixtures/chang-roberts/APChangRoberts.cfg) selects three nodes in order 3, 1, 2 and the type and correctness invariants. | `Init` and `Next` select the step relation directly. A `Spec` declaration in the file does not select fairness. |
| `byzpaxos-voteproof` | [VoteProof](../Ports/Verification/FiniteGraph/fixtures/byzpaxos-consensus/VoteProof.cfg) selects three acceptors, two values, ballots 0 through 2, all majorities, type, four vote invariants and `Refines`. | Compare `acceptor` by participant. The [reference Consensus](../Ports/Verification/FiniteGraph/fixtures/byzpaxos-consensus/Consensus.tla) specification uses initial states and stuttering steps. The generated refinement selects this safety behavior even when its imported module also defines fairness. |
| `ewd998-chan-0` | [Channel model](../Ports/Verification/FiniteGraph/fixtures/ewd998/EWD998Chan.cfg) selects three participants and `StateConstraint`. | Preserve the probe and pass-token weak fairness group, send, receive and deactivate labels, and the inbox mapping to abstract pending messages and token. Even a complete graph and a passing type invariant leave the separate `EWD998Spec` refinement to check. |
| `kvsnap` and `keyvaluestore-mckvsnap` | [Local CFG](../Ports/Verification/FiniteGraph/fixtures/kvsnap/MCKVsnap.cfg) and [published CFG](../Ports/Verification/FiniteGraph/fixtures/kvsnap-published/MCKVsnap.cfg) select two keys, three transactions, type, snapshot isolation and termination. Only the published CFG declares transaction symmetry. | For full graph comparison both registry entries disable symmetry. Preserve transaction identity for START, READ, UPDATE and COMMIT, their per-transaction weak fairness, and the terminal action. Keep symmetry checks separate. |

The camera effects comparison is an application control. It checks the
generated request against the expected result for each receiver declaration,
including a deliberately incorrect request with the same destination.
It has no upstream example counterpart and does not exercise camera hardware.
A passing graph comparison also leaves delivery order, refused sends, callback
multiplicity and the order of writes before an evaluation error to their
respective client and failure-history tests.

## Port an upstream example locally

Capture the original module with its published configuration before writing the
Swift model. Use the pinned tools prepared by `scripts/setup-finite-graph-tools.sh`
and the same `tlc-validate` executable as CI. For example, from the repo root,
with the original Peterson sources staged in `$original`:

```sh
export FINITE_GRAPH_TOOL_ROOT="$PWD/.build/finite-graph-tools"
export SWIFTTLA_UPSTREAM_REFERENCE_CACHE="$PWD/.build/upstream-reference-cache"
tlc-validate reference capture --case peterson-safety \
  --module "$original/Peterson.tla" --config "$original/Peterson.cfg" \
  --output "$run/original" "Peterson=$original/Lock.tla" \
  "Peterson=$original/TLAPS.tla" "Lock=$original/TLAPS.tla"
```

Once the Swift port has a native case, run it after each edit. Use a new output
directory for each run and keep the same reference cache.

```sh
tlc-validate native run --case peterson-safety --output "$run/native" --maximum-states 10000000
tlc-validate reference compare --case peterson-safety \
  --module "$original/Peterson.tla" --config "$original/Peterson.cfg" \
  --output "$run/compare" --native "$run/native" "Peterson=$original/Lock.tla" \
  "Peterson=$original/TLAPS.tla" "Lock=$original/TLAPS.tla"
```

The comparison requires a cached capture for those exact inputs. For complete
graphs it compares initial states, reachable states, and labeled transitions.
Counts help locate a mismatch. The existing native and upstream parity commands
check selected property verdicts separately. The upstream job also uses this
cache for original TLC executions. Changing the Swift port can reuse them.
Changing a reference module, configuration, tool pin, or TLC invocation requires
a new capture. Cached captures retain their original process records and logs.

To time the search itself, run `tlc-validate native check --case <id-or-all>
--maximum-states <n>`. It runs the same exhaustive search and the same selected
checks as `native run`, through the scenario's `runValidation`, but writes no
evidence. For each case it prints the verdicts, the state and edge counts, the
search's wall time, and the preparation time separately. It rejects decisive
and simulation scenarios; use `native run` for those.

## Hosted admission

Run the complete corpus on demand for a chosen commit. In GitHub Actions, select
`Independent Validation Pipeline`, choose **Run workflow**, enter the full SwiftTLA
commit SHA, and leave both case selectors empty.

The workflow builds the validator with the
Swift installed on `ubuntu-24.04`. All case workers use the executable from
that build. For a macOS comparison pass `-f validation_runner=macos-15` to
the same workflow. Each platform uses its own executable and tool caches.
The Apple SDK examples and Xcode documentation client run on macOS.

For a focused diagnostic on an immutable candidate SHA:

```sh
gh workflow run validation-pipeline.yml \
  --ref main \
  -f swift_tla_sha="$swift_tla_sha" \
  -f case_id="<case-id>"
```

For one family, use `case_ids` with comma-separated IDs instead of `case_id`,
for example `-f case_ids="prisoners-single-switch-0,prisoners-single-switch-1,prisoners-single-switch-2,prisoners-single-switch-3"`.
The workflow rejects repeated or unknown IDs and requires each ID in both
comparison matrices. It builds the validator once, then runs each configuration
as independent native and upstream jobs, retaining separate artifacts. Do not
launch a batch alongside a full run for the same candidate.

Omit both selectors to run the complete represented corpus. Only that
unfiltered matrix can pass the admission check; single-case and family-batch
runs are diagnostics. Host-side evidence, not local test results, is the
authority for a candidate.

`Comparison replay diagnostic` can run a changed comparator against retained
native/TLC evidence without rerunning either checker. It records both source
and evidence SHAs and reports only on the recorded evidence; it is never an
admission check for the new source revision.

The former all-in-one finite-graph runner is removed. It must not be used to
credit a configuration. The separate temporal/symmetry conformance suite
continues to check its specialized contract, but is not a substitute for
the two parity jobs.

## Reachability evidence

The TLC adapter maps a finite TLC counterexample to a positive reachability
witness. It checks the complete path and requires an endpoint that satisfies
the native predicate. Different valid witnesses can establish the same outcome.
The complete graph comparison remains independent of property outcomes.

Reference checks require an explicit property-kind match. The adapter rejects
a witness at a constraint boundary because it cannot export that witness yet.
Hosted TLC evidence remains necessary for an independent agreement claim.
