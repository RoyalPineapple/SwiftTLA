# SwiftTLA demos

Six macOS apps, each driven by a SwiftTLA model that is checked in its tests. The [models and their checks](ApplePlatformDemo/README.md) build and run on Linux too; the [apps](MacApps/README.md#run-the-examples-as-apps) need a Mac.

| App | What it shows |
| --- | --- |
| [Ticket Office](ApplePlatformDemo/README.md#ticket-office) | Two buyers race for one seat across an `await`. The check finds the double booking; one guard fixes it. |
| [Accessory Reset](ApplePlatformDemo/README.md#accessory-reset) | A hub and an accessory checked together. The check finds a reset that leaves the accessory connected to an unpowered hub; a reset notice fixes it. |
| [Bluetooth Browser](ApplePlatformDemo/README.md#browse-a-peripheral) | The scanner owns radio state and each peripheral owns its connection; callbacks come back as typed actions. |
| [Camera](ApplePlatformDemo/README.md#capture-a-clip) | The model owns the recording state and sends typed requests to AVFoundation. The check shows a cancelled recording only ever asks to discard its clip. |
| [Sorted Merge](ApplePlatformDemo/README.md#merge-two-sorted-lists) | Merges two sorted lists you type, to completion or one step at a time. The model is checked on small inputs and finds a version that drops the longer list's tail. |
| [Sort Visualizer](ApplePlatformDemo/README.md#watch-four-sorts-run) | Bubble, insertion, selection and merge sort as moving bars; each move is one to three steps of a machine. The models are checked on every input of up to four values; the window's larger inputs are run, not checked. |

File URLs and framework objects stay in the app's adapters; the models hold only the state the checks need.

The [upstream port corpus](../Examples/) has a different job: each port reproduces a published TLA+ model, and an on-demand comparison checks its state graph against TLC's.

## Read a port alongside its trace

The Swift ports are grouped by their directory in the pinned upstream repository. Each file links to its published source. Start with one action and follow the state it leaves for the next one.

| Port | What to follow |
| --- | --- |
| [Readers–Writers](../Examples/Sources/UpstreamPorts/ReadersWriters/ReadersWriters.swift) | Follow an actor from `TryRead` into the queue. `ReadOrWrite` grants access when its request reaches the head. |
| [Bounded FIFO](../Examples/Sources/UpstreamPorts/SpecifyingSystems/FIFO/BoundedFIFO.swift) | Send the same value twice. The ready and acknowledgement bits distinguish the two transfers. |
| [Chang–Roberts](../Examples/Sources/UpstreamPorts/chang_roberts/ChangRoberts.swift) | Follow the smallest initiator ID around the ring until its owner recognizes it. |
| [Misra parallel reachability](../Examples/Sources/UpstreamPorts/MisraReachability/ParallelReachable.swift) | Two workers can pick the same node. Watch which worker marks it and where its successors wait to be published. |
| [Chameneos](../Examples/Sources/UpstreamPorts/Chameneos/Chameneos.swift) | One creature waits and another completes the meeting. Their two personal counters explain the final tally. |
| [Tower of Hanoi](../Examples/Sources/UpstreamPorts/tower_of_hanoi/TowerOfHanoi.swift) | Follow the counterexample to `NotSolved`. Each transition in that witness moves one disk, and its final state has every disk on the last peg. |
| [VoteProof](../Examples/Sources/UpstreamPorts/byzpaxos/PublishedVoteProof.swift) | Watch individual votes accumulate. The abstract consensus state changes when a value first earns a quorum in a single ballot. |
