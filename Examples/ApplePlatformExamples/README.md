# A camera and a Bluetooth browser

Open this folder’s `Package.swift` in Xcode and run either macOS app. The examples use the local SwiftTLA package. macOS will ask for camera or Bluetooth access when the corresponding app uses the device.

## Browse a peripheral

Run **bluetooth-example**. Scan, pick a nearby peripheral, connect, and discover its services. Each row has its own lifecycle. You can stop scanning and keep browsing a connected device. If discovery fails, the row offers Discover Services again. If the device disconnects, the row clears the service list and offers Connect.

Start in [BluetoothLink.swift](Sources/Bluetooth/BluetoothLink.swift), at the model `Device`. One declaration describes when service discovery can start and what changes when it does:

```swift
Do(Action.beginDiscovery, when: state.phase == .connected) {
    state.phase.set(Phase.discovering)
    effects.discoverServices()
}
```

The button in [Device.swift](Sources/Bluetooth/Device.swift) sends one action. Its connected effects implementation calls CoreBluetooth after the machine enters discovery:

```swift
try session.send(.beginDiscovery)
```

The [device row](Sources/BluetoothExample/BluetoothExampleApp.swift) asks the same machine whether to enable the button. The CoreBluetooth delegate sends the outcome back. The peripheral and service UUIDs stay in the adapter.

The model `Central` in the same file owns the radio lifecycle. The scanner window and [command-line scanner](Sources/BluetoothCLI/BluetoothCLIApp.swift) share the same [central manager](Sources/Bluetooth/Bluetooth.swift). From this package directory:

```sh
swift run bluetooth-cli --seconds 10
swift run bluetooth-cli --exercise
```

The first command prints nearby peripherals. The second walks through the same generated machines without opening the radio. Each line shows the action, the resulting phase, and any requested work. For example, `startScan → scanning · requested startScanning` starts the scan. The unsolicited `disconnect → disconnected` event updates the peripheral without requesting another disconnect.

### The central and a device, checked together

`BluetoothLink` holds both models and two wires. A device does not open its own connection: it issues `requestLink`, which arrives at the central as `linkRequested`. The central opens the connection, or answers `connectionsLost`, which arrives at the device as `disconnect`. Each step that takes the radio away also issues `connectionsLost`.

```swift
Deliver(device.effects.requestLink, to: central, as: .linkRequested)
Deliver(central.effects.connectionsLost, to: device, as: .disconnect, unaccepted: .discard)
```

The check tries every order of the two machines' steps and of the deliveries. It holds one rule over both: when no message waits, a device that is not disconnected needs a powered radio. Delete `effects.connectionsLost()` from the central's `resetting` step and each model still passes alone, but the pair fails: the radio turns on, the device connects, the request is delivered, the radio resets, and the device keeps its connection.

The last four lines of `--exercise` run the pair as one machine: `central poweredOff → central poweredOff · device disconnected` shows the message that crossed. The app itself has one central and many devices, and the checked pair has one device. So [Bluetooth.swift](Sources/Bluetooth/Bluetooth.swift) still passes these two messages by hand, once for each device.

## Capture a clip

Run **av-pipeline-example**. Take a photo, record a clip, then select the clip in the filmstrip to play it. Stop and Save keeps the clip in `~/Pictures/SwiftTLA/camera`, alongside your photos. Discard Recording releases the camera without adding a clip. Reopen the app to see your saved roll.

[CameraWorkflow.swift](Sources/AVPipeline/CameraWorkflow.swift) contains the recording and playback controls. The [SwiftUI app](Sources/AVPipelineExample/AVPipelineExampleApp.swift) queries the machine for the available controls and sends actions for startup, photos, recording, preview, and deletion. The selected transition requests work from the [camera driver](Sources/AVPipelineExample/CameraDriver.swift). Each writer callback carries its original attempt ID. The [camera adapter](Sources/AVPipelineExample/Camera.swift) keeps file URLs, the capture session, and the player at the platform boundary. The machine uses stable roll item IDs. Deleting the item being previewed requests dismissal before file removal. The delete control is available in Live and Preview.

The `cameraStart` validation checks the decisions behind those controls. For example, a pending photo blocks Record and Preview, and a writer finishing after Cancel requests a discard, even if it produced a usable file. The same completion after Stop requests a save. The file callback sends a typed result, for example `saveCompleted(result: .init(.succeeded, attempt: 7))`. Only a successful save for the current attempt updates the saved attempt. It also checks that the capture, stop, discard and preview paths can actually be reached. The claim about returning to Live applies when the phase changes; callback delivery still belongs to AVFoundation.

## Run the hardware-independent checks

From this directory, run `../../scripts/local-validation.sh xcode-test ApplePlatformExamplesTests`. The package exercises generated actions, rejected sends, discovery retries, cancellation and callback identity. The physical-device walkthroughs above require a camera or a connectable Bluetooth peripheral.
