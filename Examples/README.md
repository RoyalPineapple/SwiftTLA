# SwiftTLA examples

[Camera and Bluetooth](ApplePlatformExamples/README.md) show how an app sends typed actions, delivers effects to Apple frameworks, and brings their callbacks back to the generated machine. Camera owns the recording state. The Bluetooth scanner owns radio state and each peripheral owns its connection state. File URLs and framework objects stay in the adapters.

[Sorted merge](ApplePlatformExamples/README.md#merge-two-sorted-lists) runs a generated algorithm to completion on two lists a user types. The same machine is checked on every small input and can be stepped one action at a time.

[Sort visualizer](ApplePlatformExamples/README.md#watch-four-sorts-run) draws bubble, insertion, selection and merge sort as moving bars. Each move is one to three steps of a machine generated from a SwiftTLA model. The models are checked on every input of up to four values; the window's larger inputs are run, not checked, and the window has no automated test.

To run a windowed example as a macOS app, use one command from `Examples/ApplePlatformExamples`, for example `scripts/run-example-app.sh sort-visualizer`. The script builds the product, wraps it in an app bundle inside `.build`, signs it ad hoc and opens it. A bare `swift run sort-visualizer` still works, but the window opens from Terminal. [Run an example as an app](ApplePlatformExamples/README.md#run-an-example-as-an-app) lists the products and the steps.

The [upstream port corpus](../Ports/) serves a different purpose. Each port preserves the published model and its action labels for comparison with pinned TLC. The [case registry](../Verification/FiniteGraph/cases.json) identifies the configurations used for comparison.

## Read a port alongside its trace

The Swift ports are grouped by their directory in the pinned upstream repository. Each file links to its published source. Start with one action and follow the state it leaves for the next one.

| Port | What to follow |
| --- | --- |
| [Readers–Writers](../Ports/Sources/UpstreamPorts/ReadersWriters/ReadersWriters.swift) | Follow an actor from `TryRead` into the queue. `ReadOrWrite` grants access when its request reaches the head. |
| [Bounded FIFO](../Ports/Sources/UpstreamPorts/SpecifyingSystems/FIFO/BoundedFIFO.swift) | Send the same value twice. The ready and acknowledgement bits distinguish the two transfers. |
| [Chang–Roberts](../Ports/Sources/UpstreamPorts/chang_roberts/ChangRoberts.swift) | Follow the smallest initiator ID around the ring until its owner recognizes it. |
| [Misra parallel reachability](../Ports/Sources/UpstreamPorts/MisraReachability/ParallelReachable.swift) | Two workers can pick the same node. Watch which worker marks it and where its successors wait to be published. |
| [Chameneos](../Ports/Sources/UpstreamPorts/Chameneos/Chameneos.swift) | One creature waits and another completes the meeting. Their two personal counters explain the final tally. |
| [Tower of Hanoi](../Ports/Sources/UpstreamPorts/tower_of_hanoi/TowerOfHanoi.swift) | Follow the counterexample to `NotSolved`. Each transition in that witness moves one disk, and its final state has every disk on the last peg. |
| [VoteProof](../Ports/Sources/UpstreamPorts/byzpaxos/PublishedVoteProof.swift) | Watch individual votes accumulate. The abstract consensus state changes when a value first earns a quorum in a single ballot. |
