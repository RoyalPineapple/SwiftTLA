# Upstream ports

Each model under `Sources/UpstreamPorts` keeps the published action labels. The model declares its inputs and behavior. Its peer checks select the configuration and the properties for each run. KVsnap’s formal imports live beside it in `KeyValueStore/Modules`. The pinned upstream TLA and CFG inputs live in `Verification/FiniteGraph/fixtures`. A few fixtures are local harnesses or edited copies (for example `kvsnap/MCKVsnap.cfg`); each says so in a README or comment beside it. Seven cases (the Dining Philosophers, Readers–Writers, Bosco, and EWD840 animation ports) store a variable in a different shape from upstream, and the upstream comparison rewrites upstream states to match; see [what a match does not mean](../Documentation/FiniteGraphComparison.md#what-a-match-does-not-mean).

## Where to start

| When your machine needs… | Read | Follow one transition |
|---|---|---|
| An ordered queue and distinct participants | [Readers–Writers](Sources/UpstreamPorts/ReadersWriters/ReadersWriters.swift) | `.enqueueReadRequest(actor: 2)` appends a request. `grantNextRequest` examines the head. |
| A dictionary of per-seat resources | [Dining Philosophers](Sources/UpstreamPorts/DiningPhilosophers/DiningPhilosophers.swift) | Follow the philosopher’s turn from its local hunger flag to the two neighbouring forks. |
| A set of positional values | [Paxos Voting](Sources/UpstreamPorts/Paxos/TuringVoting.swift) | Each acceptor records votes as ballot–choice pairs. A second copy of the same pair adds no vote. |
| A configurable graph | [AP Spanning Tree](Sources/UpstreamPorts/SpanningTree/APSpanTree.swift) | Supply nodes, edges and a root. Follow a relaxation that changes a node’s parent and distance. |
| A typed callback and external work | [Camera workflow](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift) | Follow `.cancelRecording` to the writer request, then `.writerFinished(attempt:)` to the decision to discard. |

This directory is a Swift package. It depends on SwiftTLA’s library, macros, and checker products. In this repository the dependency resolves to the parent directory. To use the ports in a separate checkout, set `SWIFTTLA_PACKAGE_PATH` to a checkout of the matching SwiftTLA revision.

From the ports directory, `swift run tlc-validate upstream list` lists the registered comparison cases. `swift run tlc-validate oracle export --case kvsnap --output /tmp/kvsnap-export` writes the generated TLA and selected CFG. Native, generated-TLC, and published-TLC comparisons use the same executable. For local parity, build the checker from this directory with `../scripts/local-validation.sh port-build 4 release`. Run each checker command through `python3 ../scripts/guarded_parity.py --log <new-log-file> -- <checker-path> ...` on the volume holding the results. The guard requires 24 GiB available for writes and includes reclaimable space on macOS.

For an exhaustive case with retained native and generated TLC captures, the guarded driver can run both comparisons together:

```sh
tlc-validate upstream run --case "$caseID" --output "$results" \
  --exact-oracle "$oracle/$caseID" --native "$native/$caseID"
```

The native comparison writes `native-comparison/<caseID>/comparison.json` under the results directory. The published TLC comparison writes `<caseID>/comparison.json`. Both can read the same decoded generated graph. Use `--exact-oracle` to require matching inputs and exploration limit, or `--oracle` to allow a fresh capture when the configuration differs.
