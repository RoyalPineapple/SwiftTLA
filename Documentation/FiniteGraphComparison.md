# Independent validation pipeline

## Product and validation boundary

The SwiftTLA product owns the authoring language, compiler, generated Swift machine, TLA+ export,
and native checker. An application can generate and check a machine without TLC,
the upstream examples, this pipeline, or GitHub Actions.

The authored ports live in `Examples/Sources/UpstreamPorts`. The `tlc-validate` tool uses registered scenarios to compare native execution with TLC.

At build time, the plugin stores each checked model with a digest of its compiler inputs. It binds the artifact’s path and SHA-256 digest to the native model. Rebuild when a refinement target or imported library changes.

Before rendering, the tool verifies the artifact digest, decodes the checked model and checks the declaration and file identity. `CheckedGraphSpecification` applies the scenario settings and asks Export for a comparison bundle. Export supplies the formal identifiers and the operators for claims, assertions and failures. The tool uses these names to select checks and relate counterexamples to native events. It reads each upstream reference configuration separately.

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

Agreement with the original spec is a separate check, and TLC is its only judge.
[`scripts/check-against-original.sh`](../scripts/check-against-original.sh) exports
the port's TLA+ and runs TLC twice on two short wrapper modules in
[`Examples/Verification/AgainstOriginal/<case>`](../Examples/Verification/AgainstOriginal).
`PortRefinesOriginal` checks every behavior of the port against the original's
spec; `OriginalRefinesPort` checks every behavior of the original, under the
original's own configuration, against the port's. See
[Checking a port against its original](#checking-a-port-against-its-original).
No Swift code reads the original's states or graph.

The comparison job retains its TLC inputs, stdout/stderr, process record, graph-event
stream, counterexample when present, native event stream when applicable, and
machine-readable comparison report. The generated-TLA oracle report records a
content identity covering the TLA+ modules, configuration, pinned toolchain,
bridge, and TLC arguments. This identity can distinguish unchanged oracle
inputs from a changed SwiftTLA revision.

[`Examples/Verification/FiniteGraph/cases.json`](../Examples/Verification/FiniteGraph/cases.json)
declares the currently represented upstream configurations. Each port's checks
are listed in the comparison tool's registry,
[`Examples/Sources/PortRegistry/Checks`](../Examples/Sources/PortRegistry/Checks), not
in the port's model file. Both lists are
enumerated by the validator, so a newly declared case enters the appropriate
hosted matrix without a manually maintained workflow list.

## What a match does not mean

Four limits apply to every result from this pipeline.

**Property agreement is verdict-level.** Both jobs compare the verdict of each
selected invariant, property, and deadlock check by name. They
do not compare the predicates themselves or their value in each state. A port
invariant, or a miscompiled invariant, that is weaker than upstream's but still
holds on every reachable state produces the same "satisfied" verdict and
passes. Graph equality protects states and transitions, not property text.

**A port and its original may store state in different shapes.** Where they
do, a TLA+ map next to the wrapper modules says how, and TLC checks it in both
directions. See [Checking a port against its original](#checking-a-port-against-its-original).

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
| `simplifiedfastpaxos-fastpaxos` | `simplified-fast-paxos/FastPaxos.cfg` | `PaxosSymmetry` |

Paths are under `Verification/FiniteGraph/fixtures/`. The `kvsnap` case uses a
local copy of `MCKVsnap.cfg` with the `SYMMETRY` line already removed (see its
fixture README). Symmetry-reduced behavior is checked only by the separate
[temporal and symmetry conformance](TemporalSymmetryConformance.md) cases.

**Not every case has an upstream source.** Of the 186 cases in `cases.json`,
two (`string-literals` and `action-references`) are internal comparison
fixtures registered in
[`ModelValidationCorpus.swift`](../Sources/UpstreamParity/Conformance/ModelValidationCorpus.swift).
They have no `sourceInput` and no upstream module; their reference TLA+ is
written in this repository. The remaining 184 cases come from the pinned
upstream examples.

## Comparing the right behavior

Begin with the case ID in the [registry](../Examples/Verification/FiniteGraph/cases.json).
Keep the reference and generated inputs in separate records. The reference
record identifies the pinned upstream revision, root and original CFG hashes,
imports in registry order, and declared dependency edges. The generated record
identifies the compiler revision, root and its own ordered import closure, and
the correspondence from reference action invocations to generated labels,
including their arguments. Retain the effective CFG for each graph and
property process on both sides. Those CFGs record the actual starts, constant
bindings, constraints, VIEW, symmetry, behavior and selected checks. A source
export can contain several behavior operators even when a run selects one.

| Registered ID | Reference inputs and behavior | What to check in the generated bundle |
|---|---|---|
| `dijkstra-mutex-0` | The [safety wrapper](../Examples/Verification/FiniteGraph/fixtures/dijkstra-mutex/MC.tla) imports `DijkstraMutex` and resolves the CFG's aliases to `{p1, p2, p3, p4}`, `Spec` and `MutualExclusion`. | `Safety4Processors` binds the same four-member `Proc`. Match each process argument on `Li0` through `ncs`. The per-process weak fairness group includes `ncs`. The selected model invariant is `MutualExclusion`, with the separate TLC deadlock check enabled. |
| `dijkstra-mutex-1` | The [liveness wrapper](../Examples/Verification/FiniteGraph/fixtures/dijkstra-mutex-lspec/MC.tla) imports the same `DijkstraMutex` and resolves its aliases to `{p1, p2, p3}`, `LSpec`, `MutualExclusion` and `DeadlockFreedom`. | `Liveness3Processors` binds the three-member `Proc`. `SwiftTLAProfile0` leaves `ncs` in `Next` and excludes it from the per-process weak fairness group. Keep the temporal `DeadlockFreedom` verdict separate from the TLC deadlock check. |
| `chang-roberts-mc` | The [MC CFG](../Examples/Verification/FiniteGraph/fixtures/chang-roberts/MCChangRoberts.cfg) and [wrapper](../Examples/Verification/FiniteGraph/fixtures/chang-roberts/MCChangRoberts.tla) use the imported `ChangRoberts`, three nodes, identity ordering, `Spec`, `TypeOK`, `Correctness` and `Liveness`. | The identifier sequence is `<<1, 2, 3>>`. Match `n0` and `n1` by node and retain `Terminating`. `Spec` selects weak fairness of the `n0` or `n1` group per node. |
| `chang-roberts-ap` | The [AP CFG](../Examples/Verification/FiniteGraph/fixtures/chang-roberts/APChangRoberts.cfg) resolves `NVal` and `IdVal` in the [wrapper](../Examples/Verification/FiniteGraph/fixtures/chang-roberts/APChangRoberts.tla) to three nodes and `<<3, 1, 2>>`. It selects `Init`, `Next`, `TypeOK` and `Correctness`. | Match the AP node order and the same labeled steps. The effective `INIT` and `NEXT` directives select step behavior. The generated `Spec` and `Liveness` definitions remain available for other selections. |
| `byzpaxos-voteproof` | [VoteProof](../Examples/Verification/FiniteGraph/fixtures/byzpaxos-consensus/VoteProof.cfg) selects `Acceptor = {a1, a2, a3}`, `Value = {v1, v2}`, ballots 0 through 2 and the four majority subsets. It checks `TypeOK`, `VInv1` through `VInv4` and `Refines`, whose reference target is `C!Spec` in the instance of [Consensus](../Examples/Verification/FiniteGraph/fixtures/byzpaxos-consensus/Consensus.tla). | Match every `acceptor(self)` label by participant. The generated import supplies `Consensus`; its selected refinement is `Init` and stuttering `Next` over the mapped `chosen` value. The reference `Consensus.Spec` also selects only initial states and stuttering steps. Its separate `LiveSpec` adds weak fairness. |
| `ewd998-chan-0` | The [channel CFG](../Examples/Verification/FiniteGraph/fixtures/ewd998/EWD998Chan.cfg) selects `N = 3`, `Spec`, `StateConstraint`, `TypeOK` and `EWD998Spec`. The [reference channel](../Examples/Verification/FiniteGraph/fixtures/ewd998/EWD998Chan.tla) imports `EWD998` and `Utils`. Its constraint counts payload messages below three per inbox and bounds each send counter at three. | Match `InitiateProbe`, `PassToken(i)`, `SendMsg(i)`, `RecvMsg(i)` and `Deactivate(i)`. Weak fairness covers probe initiation or token passing. The generated `EWD998` instance maps inboxes to abstract payload counts and the token to its position, `q` and color. The separate `EWD998Spec` phase checks abstract `Spec` after the graph phase. |
| `kvsnap` and `keyvaluestore-mckvsnap` | The [local CFG](../Examples/Verification/FiniteGraph/fixtures/kvsnap/MCKVsnap.cfg) and [published CFG](../Examples/Verification/FiniteGraph/fixtures/kvsnap-published/MCKVsnap.cfg) share the `MCKVsnap` root and import closure. Their selections are `Key = {k1, k2}`, `TxId = {t1, t2, t3}`, `NoVal`, `TypeOK`, `SnapshotIsolation` and `Termination`. The published CFG also declares `TxIdSymmetric`. | Check the domains where the generated root uses them as well as the CFG. Match `START`, `READ`, `UPDATE` and `COMMIT` by transaction, and retain `Terminating`. Compare per-transaction weak fairness and the separate `Termination` result. Both registry entries use unreduced graph comparison. |

The [camera effects comparison](../Tests/SwiftTLATests/Semantics/TransitionEffectDeliveryTests.swift)
is an application-only control. It checks `discardClip` against the authored
invariant for the camera's enum of effects. It also checks the legitimate
`keepClip` request substituted at the same destination and requires the
resulting violation. This comparison uses generated execution and pinned TLC.
Its scope ends at the modeled request. The application and failure-history
tests cover delivery order, refused sends, callback occurrences and ordered
preceding writes separately.

A match relies on the selected behavior, both checkers, and the pinned TLC
and bridge interpreting and recording that behavior correctly. The graph
comparison checks initial membership, complete state values and labeled edge
sets. The property comparison checks selected verdicts. A VIEW can limit the
comparison to retained representatives. Claims about all concrete behaviors,
the validity of a replay, or the meaning of an authored property need their
own evidence.

## Checking a port against its original

Each folder under [`Examples/Verification/AgainstOriginal`](../Examples/Verification/AgainstOriginal)
is named for a case in `cases.json` and holds two wrapper modules, their
configuration additions and, when the shapes differ, a map module. Run, with the
pinned TLC jar and a built `tlc-validate`:

```sh
VALIDATOR=.build/debug/tlc-validate TLA2TOOLS_JAR=/path/to/tla2tools.jar \
  scripts/check-against-original.sh die-hard spanning disruptor-spmc
```

For each case the script exports the port with `tlc-validate oracle export`,
renames its root module to `Port`, and runs TLC on both wrappers. A case holds
only when both runs print "No error has been found" and both print the same
values for the original's constants. Evidence goes to
`.build/against-original/<case>/`.

- `PortRefinesOriginal` extends the port's export and instantiates the
  original's model module as `O`, with each original variable given by the
  map. It checks the original's spec, fairness included, as a property of the
  port's behaviors. It runs with the port's configuration.
- `OriginalRefinesPort` extends the original's model module, so the original's
  published configuration applies unchanged, and instantiates `Port` as `P`. It
  checks the port's spec, fairness included, as a property of the original's
  behaviors.
- The two runs use two configurations, so each prints, by name, every
  constant the original's configuration sets, as it sees them
  (`SameConstants`). The script fails the case unless the two prints agree and
  name each of those constants: a port checked at a smaller size, or with
  another member of a set, doesn't match. A constant replaced by an operator
  with parameters (majority's `Seq <- BoundedSeq`) can't be printed, so the
  port's run must carry the same replacement. The two runs must also find the
  same number of states.
- Both check each claim the two specs share (`Inv <=> O!Inv`) in every state,
  each named step (`[][A(p) <=> O!A(p)]_vars`), and, with a map, that the map
  and its inverse round-trip on every reachable state, so a map that merges two
  values fails.
- With no map, fairness is part of the spec each run checks, and `SameEnabled`
  compares `ENABLED` directly. TLC cannot evaluate `ENABLED` through a
  non-identity map. So with a map, each weak fairness condition `WF_v(A)` of the
  other side is written as `<>[](ENABLED (Next /\ <<A>>_v)) => []<><<A>>_v`,
  where `Next` is the running side's own step. On a reachable state, "some
  step of the running side is an `A` step" is the same as "`A` is enabled",
  because the other run shows that every step of one side is a step of the
  other. This needs `A` to be part of the running side's `Next`. A wrapper that restates the port's fairness this way also copies the
  export's `Spec` line into a `PortSpec:` comment, and the script fails the case
  if the export's `Spec` changes.
- Symmetry and `VIEW` are off in these runs. A `CONSTRAINT` is kept.

`scripts/write-against-original.py <case> <export-directory>` writes the wrappers for a case
whose port and original have the same variables. A map is written by hand:
`XToOriginal` and `XToPort` operators for each variable that differs, in a
`<Name>Map.tla` module beside the wrappers. See
[`spanning`](../Examples/Verification/AgainstOriginal/spanning) and
[`disruptor-spmc`](../Examples/Verification/AgainstOriginal/disruptor-spmc).

`scripts/test-against-original.sh` plants mistakes that must not match: a
spanning port with its fairness deleted, the same port with its `Spec` changed
behind the wrapper's back, a coffee-can port checked at a tenth of the
original's size, a prisoners port with another prisoner as the counter, and a
majority run without the original's bounded `Seq`. The validation workflow runs it with the `spanning` case.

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
The workflow rejects repeated or unknown IDs and requires each ID to have a
native scenario; an ID with a folder under `AgainstOriginal` is also checked
against its original. It builds the validator once, then runs each configuration
as independent native and against-original jobs, retaining separate artifacts. Do not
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
