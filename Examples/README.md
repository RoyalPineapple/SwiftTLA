# SwiftTLA examples

[Camera and Bluetooth](ApplePlatformExamples/README.md) show how an app sends typed actions, delivers effects to Apple frameworks, and brings their callbacks back to the generated machine. Camera owns the recording state. The Bluetooth scanner owns radio state and each peripheral owns its connection state. File URLs and framework objects stay in the adapters.

The [upstream port corpus](../Sources/UpstreamParity/Examples) serves a different purpose. Each port preserves the published model and its action labels for comparison with pinned TLC. The [case registry](../Verification/FiniteGraph/cases.json) identifies the configurations used for comparison.

## Read a port alongside its trace

The Swift ports are grouped by their directory in the pinned upstream repository. Each file links to its published source. Start with one action and follow the state it leaves for the next one.

| Port | What to follow |
| --- | --- |
| [Readers–Writers](../Sources/UpstreamParity/Examples/ReadersWriters/ReadersWriters.swift) | Follow an actor from `TryRead` into the queue. `ReadOrWrite` grants access when its request reaches the head. |
| [Bounded FIFO](../Sources/UpstreamParity/Examples/SpecifyingSystems/FIFO/BoundedFIFO.swift) | Send the same value twice. The ready and acknowledgement bits distinguish the two transfers. |
| [Chang–Roberts](../Sources/UpstreamParity/Examples/chang_roberts/ChangRoberts.swift) | Follow the smallest initiator ID around the ring until its owner recognizes it. |
| [Misra parallel reachability](../Sources/UpstreamParity/Examples/MisraReachability/ParallelReachable.swift) | Two workers can pick the same node. Watch which worker marks it and where its successors wait to be published. |
| [Chameneos](../Sources/UpstreamParity/Examples/Chameneos/Chameneos.swift) | One creature waits and another completes the meeting. Their two personal counters explain the final tally. |
| [Tower of Hanoi](../Sources/UpstreamParity/Examples/tower_of_hanoi/TowerOfHanoi.swift) | Follow the counterexample to `NotSolved`. Each transition in that witness moves one disk, and its final state has every disk on the last peg. |
| [VoteProof](../Sources/UpstreamParity/Examples/byzpaxos/PublishedVoteProof.swift) | Watch individual votes accumulate. The abstract consensus state changes when a value first earns a quorum in a single ballot. |
