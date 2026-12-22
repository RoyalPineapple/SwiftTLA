# Upstream ports

Each model under `Sources/UpstreamPorts` keeps the published action labels. The model declares its inputs, behavior and claims. KVsnap ports the upstream `ClientCentric` and `Util` operators as helper functions in its own file. The pinned upstream TLA and CFG inputs live in `Verification/FiniteGraph/fixtures`. A few fixtures are local harnesses or edited copies (for example `kvsnap/MCKVsnap.cfg`); each says so in a README or comment beside it. Seven cases (the Dining Philosophers, Readers–Writers, Bosco, and EWD840 animation ports) store a variable in a different shape from upstream, and the upstream comparison rewrites upstream states to match.

## Where to start

| When your machine needs… | Read | Follow one transition |
|---|---|---|
| Several legal starting states | [Hour Clock](Sources/UpstreamPorts/SpecifyingSystems/HourClock/HourClock.swift) | `var hr: Int = #anyOf(1...12)` gives the checker twelve starts. A tick at 12 wraps to 1. |
| An ordered queue and distinct participants | [Readers–Writers](Sources/UpstreamPorts/ReadersWriters/ReadersWriters.swift) | `.enqueueReadRequest(actor: 2)` appends a request. `grantNextRequest` examines the head. |
| A read–modify–write operation | [Split counter](Sources/UpstreamPorts/SpecificationRefinement/SplitCounter.swift) and [locked counter](Sources/UpstreamPorts/SpecificationRefinement/LockedCounter.swift) | Let both threads read zero. Each writes one. The lock makes the second reader wait for the first write. |
| A decision based on old data | [Stale views](Sources/UpstreamPorts/StaleViewShrink/StaleShrink.swift) | Each node chooses how old a snapshot it consults. Compare the wait in ticks with the maximum lag. |
| Fairness across several actions | [Fork ordering](Sources/UpstreamPorts/DiningPhilosophers/ForkOrdering.swift) | A seat can take its left fork, take its right fork or put both back. One fairness condition groups all three actions for that seat. |
| A dictionary of per-seat resources | [Dining Philosophers](Sources/UpstreamPorts/DiningPhilosophers/DiningPhilosophers.swift) | Follow the philosopher’s turn from its local hunger flag to the two neighbouring forks. |
| A set of positional values | [Paxos Voting](Sources/UpstreamPorts/Paxos/TuringVoting.swift) | Each acceptor records votes as ballot–choice pairs. A second copy of the same pair adds no vote. |
| A configurable graph | [AP Spanning Tree](Sources/UpstreamPorts/SpanningTree/APSpanTree.swift) | Supply nodes, edges and a root. Follow a relaxation that changes a node’s parent and distance. |
| A typed callback and external work | [Camera workflow](../Demo/ApplePlatformDemo/Sources/AVPipeline/CameraWorkflow.swift) | Follow `.cancelRecording` to the writer request, then `.writerFinished(attempt:)` to the decision to discard. |

This directory is a Swift package. It depends on SwiftTLA’s library, macros, and checker products. In this repository the dependency resolves to the parent directory. To use the ports in a separate checkout, set `SWIFTTLA_PACKAGE_PATH` to a checkout of the matching SwiftTLA revision.

## Writing a port

Start with the [model authoring guide](../Documentation/ModelAuthoring.md) and the [port conventions](Sources/UpstreamPorts/AGENTS.md). In a `@TLAModel` struct, use `private(set) var` properties for state and `let` properties without a value for configuration inputs. Check each configuration with `let report = try await #check(Model.self, configuration: …)` in a test.

- Use `@TLAName("Label")` on an independent `@Action` or on a process turn to preserve the reference label. In Readers–Writers, `.enqueueReadRequest(actor: 2)` appears as `TryRead` in TLA+.
- Use `@Fair(.each) @TLAName("TryRead") @Action` to require weak fairness for each actor's `TryRead` action. The action's `@In` parameter declares that domain.
- Let `@TLAModel` derive a finite enum’s cases and first-case default. Declare a different default explicitly when the model needs one.
- Express a single update at its target. For example, [Paxos Voting](Sources/UpstreamPorts/Paxos/TuringVoting.swift) inserts a vote with `votes[a]!.insert(Pair(first: b, second: v))`.
- Name the steps you write. SwiftTLA supplies the terminal stuttering step when the algorithm can finish. Keep an explicit name when the reference assigns it a different label.

## Matching a reference

This section and the next belong to the TLC comparison tool, whose home the owner has not decided yet.

Use the [pinned inventory](Verification/UpstreamExamples/inventory.json) to find the original module and CFG. The [case manifest](Verification/FiniteGraph/cases.json) ties each comparison to its files, imports and its check in the [registry](Sources/PortRegistry/Checks). A port model file holds only the model; the registry lists its checks. The [coverage ledger](Verification/UpstreamExamples/coverage.json) also includes configurations without a port. A registered check alone establishes no graph match.

At [`e49bb98b`](https://github.com/tlaplus/Examples/tree/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications), the two PlusCal Dining Philosophers cases use `DiningPhilosophersPCal` and `APDiningPhilosophersPCal`. The direct TLA+ version uses strong fairness per seat. Its animation selects the same transitions without the named properties. The animation alias affects upstream display only. Upstream retired the EWD840 JSON export. Case `ewd840-json-0` keeps the [earlier module](https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd840/EWD840_json.tla), CFG and both imports at that revision as a historical regression.

## What the build checks

Both this package and the repository’s optional examples build apply `SwiftTLAGate` to `UpstreamPorts`. The plugin checks the whole target, including models that use `@PortModel` and the German protocol’s shared value types. It writes the TLA+ modules and a record of the accepted Swift declarations to the build folder. This step does not run TLC.

When you copy a model into a client, add the plugin once to the target that declares the model. A separate test target can call `#check` without applying the plugin again. If the record is missing or out of date, the test reports a warning and still checks the model. See [setting up the model target](../Documentation/GettingStarted.md#try-it-in-swift).

## Inspecting a configuration

From the repository root, build once and run the executable from this package. Exporting writes the generated module, selected CFG and imports without running TLC.

```sh
cli=$(scripts/local-validation.sh port-build 4 debug)
(cd Examples && "$cli" upstream list)
(cd Examples && "$cli" oracle export --case kvsnap --output /tmp/kvsnap-export)
```

For an exhaustive case with retained native and generated TLC captures, the guarded driver can run both comparisons together:

```sh
tlc-validate upstream run --case "$caseID" --output "$results" \
  --exact-oracle "$oracle/$caseID" --native "$native/$caseID"
```

The native comparison writes `native-comparison/<caseID>/comparison.json` under the results directory. The published TLC comparison writes `<caseID>/comparison.json`. Both can read the same decoded generated graph. Use `--exact-oracle` to require matching inputs and exploration limit, or `--oracle` to allow a fresh capture when the configuration differs.
