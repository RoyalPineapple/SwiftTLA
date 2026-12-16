# SwiftTLA apps for macOS

Open this folder’s `Package.swift` in Xcode and run one of the macOS apps. The examples use the local SwiftTLA package. macOS will ask for camera or Bluetooth access when the corresponding app uses the device.

## Run the examples as apps

Each windowed example is its own small [Tuist](https://tuist.dev) project under `Apps/`, in one workspace:
Accessory Reset, Ticket Office, Sort Visualizer, Sorted Merge, Bluetooth Browser and Camera. A project compiles this package's own SwiftUI
sources and links this package's library, so there is one copy of the code. The generated Xcode projects
are not committed. The Tuist version is pinned in `Apps/mise.toml`; with [mise](https://mise.jdx.dev),
`mise install` in that folder gets it.

```sh
cd Apps
tuist generate
```

That opens the workspace in Xcode. Choose an app's scheme and run it. The first time, Xcode asks you to
trust the SwiftTLA macros: choose "Trust & Enable". To build from a terminal:

```sh
tuist generate --no-open
tuist xcodebuild build -workspace SwiftTLAExamples.xcworkspace -scheme SortVisualizer \
  -derivedDataPath Derived/Build -skipMacroValidation
open Derived/Build/Build/Products/Debug/SortVisualizer.app
```

`swift run sort-visualizer` and the other executable products still work. They open from Terminal as bare
executables, not as app bundles.

## Ticket Office

Run the **TicketOffice** scheme or the **ticket-office-example** package executable.
Alice and Bob want seat A1. No payment service or hardware is involved.

[Try the same model in a standalone Swift package](../../Documentation/TicketOfficeWalkthrough.md) to check, replay and export it from the terminal.
Use the [TicketOfficeBuildCheck scheme](../../Documentation/TicketOfficeWalkthrough.md#make-the-check-part-of-a-build) to opt into checking `oneSeat` during an Xcode build.

1. Select **No reservation**. Choose **Start purchase** for Alice and then for Bob before approving either payment.
2. **Approve** both payments. A1 shows **Double booked** and both names.
3. Switch to **Reserve before payment**. Start Alice’s purchase again. Bob’s **Start purchase** button is now disabled.
4. **Decline** Alice’s payment to let Bob start, or **Approve** it to sell the seat to Alice.

To follow the checker’s own path, choose **No reservation** and **Start over**. Press **Replay counterexample**,
then **Next step** for each subsequent action. The arrow marks the last state matched by the live actor.
Try a different action at any point. **Restart replay** returns you to the start of the trace.

The switch starts a new [purchase session](Sources/TicketBooking/TicketPurchaseSession.swift). The
[demo](Sources/TicketBooking/TicketOfficeDemo.swift) reruns the bounded check synchronously from the empty
office with the same configuration. **Start over** keeps the selected policy. The actor supplies the seat
display and enabled actions for the buttons.

The policy changes one guard in `begin`:

```swift
require(!reserveFirst || pending.isEmpty)
```

With **No reservation**, this guard always passes. With **Reserve before payment**, nobody else can start
while a payment is pending. Both policies still require an unsold seat and prevent a buyer from starting twice.

The Swift model splits a purchase at the payment suspension point. The session keeps each authorization
bound to its own hold, and both the app buttons and asynchronous purchases use the same generated machine.
The tests replay the counterexample, start Bob’s purchase during Alice’s authorization, and reject stale
replies after a hold is replaced. [Model](Sources/TicketBooking/TicketOffice.swift) · [Replay and purchase tests](Tests/ApplePlatformExamplesTests/TicketOfficeTests.swift) · [Authorization tests](Tests/ApplePlatformExamplesTests/TicketOfficeAuthorizationTests.swift)
The check covers two buyers, one seat and approval or decline. It asks whether two buyers can both be booked.
A sale is an expected terminal state, so this check leaves deadlock detection off.

## Accessory Reset

Run the `AccessoryResetDemo` scheme in the workspace or `accessory-reset-example` in the package.
The [model](Sources/AccessoryReset/AccessoryResetPair.swift) pairs a hub and an accessory in a typed `@PairBuilder` method.
No Bluetooth hardware is involved.

A hub reset can leave the accessory reporting a connection after the hub loses power.
Once both message queues are empty, the check applies the [shared policy](Sources/AccessoryPolicy/ResetPolicy.swift).
A connected accessory requires a powered hub. Both invariants call that policy through the same linked library.
Replay the failure, install reset notifications, then check the same rule again.
Installation also sends a disconnect so it can repair a connection left over from an earlier reset.

The hub can power on independently. Connecting the accessory sends a request to the hub.
The checker can explore message delivery as a separate step. In the app a single send includes delivery.
If the unpowered hub refuses the request, both machines and their queues retain their previous state.

## Browse a peripheral

Run **bluetooth-example**. Scan, pick a nearby peripheral, connect, and discover its services. Each row has its own lifecycle. You can stop scanning and keep browsing a connected device. If discovery fails, the row offers Discover Services again. If the device disconnects, the row clears the service list and offers Connect.

Start in [BluetoothLink.swift](Sources/Bluetooth/BluetoothLink.swift), at the model `Device`. One declaration describes when service discovery can start and what changes when it does:

```swift
@Action("beginDiscovery") mutating func beginDiscovery() {
    require(phase == .connected)
    phase = .discovering
    effects.discoverServices()
}
```

The button in [Device.swift](Sources/Bluetooth/Device.swift) sends one action. Its connected effects implementation calls CoreBluetooth after the machine enters discovery:

```swift
try session.send(.beginDiscovery)
```

The [device row](Sources/BluetoothExample/BluetoothExampleApp.swift) asks the same machine whether to enable the button. The CoreBluetooth delegate sends the outcome back. The peripheral and service UUIDs stay in the adapter.

The adapter retires old device rows when the radio drops. It accepts a callback for the current manager, peripheral object and delegate owner when the link state agrees with the event. An ordinary cancel waits for the disconnect callback before the model allows another connect. CoreBluetooth's callbacks carry no request ID, so a callback with the same manager, peripheral and link state cannot be attributed to an earlier attempt from those fields alone. [Disconnect callback](https://developer.apple.com/documentation/corebluetooth/cbcentralmanagerdelegate/centralmanager(_:diddisconnectperipheral:error:)) · [Service discovery callback](https://developer.apple.com/documentation/corebluetooth/cbperipheraldelegate/peripheral(_:diddiscoverservices:))

The model `Central` in the same file owns the radio lifecycle. The scanner window and [command-line scanner](Sources/BluetoothCLI/BluetoothCLIApp.swift) share the same [central manager](Sources/Bluetooth/Bluetooth.swift). From this package directory:

```sh
swift run bluetooth-cli --seconds 10
swift run bluetooth-cli --exercise
```

The first command prints nearby peripherals. The second walks through the same generated machines without opening the radio. Each line shows the action, the resulting phase, and any requested work. For example, `startScan → scanning · requested startScanning` starts the scan. The unsolicited `disconnect → disconnected` event updates the peripheral without requesting another disconnect.

### The central and a device, checked together

`BluetoothLink` holds both struct models and declares two wires in its `@PairBuilder` method. A device does not open its own connection: it issues `requestLink`, which arrives at the central as `linkRequested`. The central opens the connection, or answers `connectionsLost`, which arrives at the device as `disconnect`. Each step that takes the radio away also issues `connectionsLost`.

```swift
Deliver(device.effects.requestLink, to: central, as: .linkRequested)
Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)
```

The check tries every order of the two machines' steps and of the deliveries. It holds one rule over both: when no message waits, a device that is not disconnected needs a powered radio. Delete `effects.connectionsLost()` from the central's `resetting` step and each model still passes alone, but the pair fails: the radio turns on, the device connects, the request is delivered, the radio resets, and the device keeps its connection.

The last four lines of `--exercise` run the pair as one machine: `central poweredOff → central poweredOff · device disconnected` shows the message that crossed. The app itself has one central and many devices, and the checked pair has one device. So [Bluetooth.swift](Sources/Bluetooth/Bluetooth.swift) still passes these two messages by hand, once for each device.

## Capture a clip

Run **av-pipeline-example**. Take a photo, record a clip, then select the clip in the filmstrip to play it. Stop and Save keeps the clip in `~/Pictures/SwiftTLA/camera`, alongside your photos. Discard Recording releases the camera without adding a clip. Reopen the app to see your saved roll.

[CameraWorkflow.swift](Sources/AVPipeline/CameraWorkflow.swift) contains the recording and playback controls. The [SwiftUI app](Sources/AVPipelineExample/AVPipelineExampleApp.swift) queries the machine for the available controls and sends actions for startup, photos, recording, preview, and deletion. The selected transition requests work from the [camera driver](Sources/AVPipelineExample/CameraDriver.swift). Each writer callback carries its original attempt ID. A playback-end callback checks its player and dispatches the close in the same main actor turn. The [camera adapter](Sources/AVPipelineExample/Camera.swift) keeps file URLs, the capture session, and the player at the platform boundary. The machine uses stable roll item IDs. Deleting the item being previewed requests dismissal before file removal. The delete control is available in Live and Preview.

The [`cameraStart` validation](Sources/AVPipeline/CameraChecks.swift) checks the decisions behind those controls. For example, a pending photo blocks Record and Preview, and a writer finishing after Cancel requests a discard, even if it produced a usable file. The same completion after Stop requests a save. The file callback sends a typed result, for example `saveCompleted(result: .init(.succeeded, attempt: 7))`. Only a successful save for the current attempt updates the saved attempt. It also checks that the capture, stop, discard and preview paths can actually be reached. The claim about returning to Live applies when the phase changes; callback delivery still belongs to AVFoundation.

## Merge two sorted lists

Run **sorted-merge-example**. Type two lists of integers in ascending order. **Run** builds a machine from the lists and calls `runToCompletion(maximumSteps:)` off the main actor. The window shows the merged list and the number of steps. **Cancel** stops a long run; the window then shows the reason and the state the machine kept. **Step** takes one step with `send` and lists each step with the control location and state after it. Both buttons drive the same generated machine. **Random Lists** fills in inputs of up to 200,000 values each.

[SortedMerge.swift](Sources/MergeAlgorithm/SortedMerge.swift) is the model. Its configuration supplies both inputs
as `[Int]`. `left[leftTaken]` reads the next element before the cursor advances. The process has three turns.

- `pick` takes the smaller next element of the two inputs as the candidate. It returns `.completed(true)` to append a new value, `.pending` to pick again after a duplicate, and `.completed(false)` when both inputs are exhausted.
- `append` adds the candidate to the merged list. The process then loops back to `pick`.
- `finish` ends the process after the loop exits.

```swift
@Process("SortedMerge") mutating func merge() async {
    while await pick() {
        await append()
    }
    await finish()
}
```

[MergeSession.swift](Sources/MergeAlgorithm/MergeSession.swift) owns the machine for the [window](Sources/SortedMergeExample/SortedMergeExampleApp.swift). It refuses to run when `assumptionsHold()` is false.

### What the model states

- **Assumption.** Each input is in ascending order. An input can repeat a value.
- **`mergedIsStrictlyIncreasing`.** In every reachable state, each merged value is less than the next one. The output is sorted and has no duplicates.
- **`mergedHoldsOnlyInputValues`.** In every reachable state, each merged value is in one of the inputs.
- **`finishedMergeHoldsEveryInputValue`.** When the algorithm has ended, every input value is in the merged list.
- **`cursorsStayInRange`.** The two counts of consumed elements stay inside their inputs.
- **`terminates`.** Every execution reaches the end. The deadlock check is on, so every reachable state before the end has a step.

### What was checked

[SortedMergeChecks.swift](Sources/MergeAlgorithm/SortedMergeChecks.swift) builds one validation run for one pair of inputs. [The tests](Tests/ApplePlatformExamplesTests/SortedMergeCorrectnessTests.swift) do the following:

- They check every pair of ascending lists over the values 0, 1 and 2 with at most three elements each: 400 pairs. Each run must explore all its states with no violation.
- They check five named runs and export each one as TLA+ with the same selected checks.
- They compare the result of `runToCompletion` with `Set(left).union(right).sorted()` on fixed inputs and on 300 inputs from a fixed seed.
- They send one step at a time and compare the final snapshot with the snapshot of the run.
- They check a copy of the model with one defect, a loop that stops when either input is used up. The check must report the lost values.

### What the check does not cover

- A larger input is run, not checked. The tests compare it with plain Swift; nothing explores its states.
- The checked inputs use three distinct values. The properties compare values only, so they do not depend on which integers appear, but no proof of that is given here.
- These tests do not run TLC. The TLA+ export exists so that TLC can check the same runs; that comparison is run separately.
- No test measures speed. One test gives the merge of two lists of 200,000 values a time limit that only a step whose cost grows with the lists can miss.
- An unsorted input breaks the assumption. The session reports it and does not run; the properties say nothing about such an input.

## Watch four sorts run

Run **sort-visualizer**. The window draws an array as bars and sorts it with bubble sort, insertion sort, selection sort or merge sort. **Step** makes one move. **Play** makes moves on a timer. **Run to End** calls `runToCompletion(maximumSteps:)`. **Shuffle** makes a new input of 8 to 96 values.

Every move is a step of a generated machine. [SortModels.swift](Sources/SortAlgorithms/SortModels.swift) holds one SwiftTLA model for each algorithm. A [run](Sources/SortAlgorithms/SortRuns.swift) owns the machine generated from one model and changes the array only with `send`. It holds no array of its own. After a move it builds a [frame](Sources/SortAlgorithms/SortFrame.swift) from the machine's state and the actions it sent: the array, the positions compared and written, the settled positions, and for merge sort the two runs and the row of merged values. The [window](Sources/SortVisualizer/SortVisualizerApp.swift) draws the frame.

A model writes the array only in a step with no condition, so the generated machine writes in place. A step that compares only moves cursors and selects the next step. One move in the window is therefore one to three machine steps:

- **Bubble sort.** `compare` and the `swap` it selects are one move.
- **Insertion sort.** `compare` and the `slide` it selects are one move.
- **Selection sort.** Each `scan` that compares a pair is one move. The `scan` that ends a pass and the `place` it selects are one move.
- **Merge sort.** `startMerge` is one move. `compare` and the `takeLeft` or `takeRight` it selects are one move. `copyBack` and the `copyOne` it selects are one move for each value copied; the first one also takes the `compare` that found both runs empty.
- **All four.** The step that finds the loop over and the `finish` it selects are part of the last move.

The counter shows machine steps, not moves.

### What was checked

Each model states that its cursors stay in range, that the array stays a rearrangement of the input, that the part it has finished stays sorted, that the array is sorted at the end, and that the run ends. The merge model states the rearrangement differently: while a merged run is copied back, the array holds some merged values twice. Its invariant `itemsArePermutationOfInputOutsideTheCopyBack` excludes the states where `copied > low && copied < high`. The line under the caption names the properties of the selected algorithm.

The tests are in the main package, which builds the same directory as its target `SortAlgorithmsExampleModel`:

- [ArraySortingAlgorithmTests](../../Tests/SwiftTLATests/Semantics/ArraySortingAlgorithmTests.swift) check every array of at most four values taken from 0, 1 and 2 against every property of each model: 121 inputs for each algorithm. They compare `runToCompletion` with `sorted()` on fixed inputs and on 200 inputs of up to 33 values from a fixed seed. Where the pinned TLC is installed, TLC checks the exported TLA+ of one input for each algorithm and must find the same number of states.
- [SortMoveFrameTests](../../Tests/SwiftTLATests/Semantics/SortMoveFrameTests.swift) step each run to its end on fixed inputs and on inputs from a fixed seed, including one of 96 values. The last frame must be finished and hold `input.sorted()`. Every frame must hold a rearrangement of the input, except a merge frame in a state the invariant above excludes. Every compared, written and settled position must be inside the array. The machine steps must equal the steps `runToCompletion` reports for a new machine. Four tests compare the frames of one short input with frames written by hand.

### What the check does not cover

- An input longer than four values is run, not checked. The tests compare its result with plain Swift; nothing explores its states. The window's inputs have 8 to 96 values.
- The checked inputs use three distinct values.
- The window has no automated test. Hosted CI builds it. The colours, the timer and the controls were checked by eye.
- No test measures speed.

## Run the hardware-independent checks

From this directory, run `../../scripts/local-validation.sh xcode-test ApplePlatformExamplesTests`. The package exercises generated actions, rejected sends, discovery retries, cancellation, callback identity and the sorted merge. The physical-device walkthroughs above require a camera or a connectable Bluetooth peripheral.

Each app's machine is also tested with the configuration the app uses. The checks make small machines, for example a camera with two recording attempts. The camera app counts attempts up to `Int.max`, and the merge window offers lists of 200,000 values. Each library makes the app's machine in one place: `CameraWorkflow.Machine.live()`, the `live()` machines of `BluetoothLink.Central` and `BluetoothLink.Device`, and `MergeSession.load`. [LiveConfigurationSessionTests](Tests/ApplePlatformExamplesTests/LiveConfigurationSessionTests.swift) runs a whole session of each app on that machine, with every action the app sends, inside a time limit.
