# A camera and a Bluetooth browser

Open this folder’s `Package.swift` in Xcode and run either macOS app. The examples use the local SwiftTLA package. macOS will ask for camera or Bluetooth access when the corresponding app uses the device.

## Browse a peripheral

Run **bluetooth-example**. Scan, pick a nearby peripheral, connect, and discover its services. Each row has its own lifecycle. You can stop scanning and keep browsing a connected device. If discovery fails, the row offers Discover Services again. If the device disconnects, the row clears the service list and offers Connect.

Start in [PeripheralModel.swift](Sources/Bluetooth/PeripheralModel.swift). One declaration describes when service discovery can start and what changes when it does:

```swift
Do(Step.beginDiscovery, when: phase == .connected) {
    phase.set(Phase.discovering)
}
```

[Device.swift](Sources/Bluetooth/Device.swift) uses that declaration at the point where work begins:

```swift
try machine.send(.beginDiscovery)
peripheral.discoverServices(nil)
```

The [device row](Sources/BluetoothExample/BluetoothExampleApp.swift) asks the same machine whether to enable the button. The CoreBluetooth delegate sends the outcome back. The peripheral and service UUIDs stay in the adapter.

[BluetoothModel.swift](Sources/Bluetooth/BluetoothModel.swift) owns the radio lifecycle. The scanner window and [command-line scanner](Sources/BluetoothCLI/BluetoothCLIApp.swift) share the same [central manager](Sources/Bluetooth/Bluetooth.swift). From this package directory:

```sh
swift run bluetooth-cli --seconds 10
swift run bluetooth-cli --exercise
```

The first command prints nearby peripherals. The second runs the scan and service-discovery actions without opening the radio and prints the phase after each send.

## Capture a clip

Run **av-pipeline-example**. Take a photo, record a clip, then select the clip in the filmstrip to play it. Stop and Save keeps the clip in `~/Pictures/SwiftTLA/camera`, alongside your photos. Discard Recording releases the camera without adding a clip. Reopen the app to see your saved roll.

[CameraWorkflow.swift](Sources/AVPipeline/CameraWorkflow.swift) contains the recording and playback controls. The [SwiftUI app](Sources/AVPipelineExample/AVPipelineExampleApp.swift) queries the machine for the available controls and sends an action before performing its AVFoundation effect. Every recording gets its own delegate and UUID so a delayed callback from an earlier clip cannot finish the current one. The [camera adapter](Sources/AVPipelineExample/Camera.swift) owns the capture session, player and media files.

The `cameraStart` validation checks the decisions behind those controls. For example, a pending photo blocks Record and Preview, and a pending discard disables the writer’s success action even if the file was written. It also checks that the capture, stop, discard and preview paths can actually be reached. The claim about returning to Live applies when the phase changes; callback delivery still belongs to AVFoundation.

## Run the hardware-independent checks

From this directory, run `../../scripts/local-validation.sh xcode-test ApplePlatformExamplesTests`. The package exercises generated actions, rejected sends, discovery retries, cancellation and callback identity. The physical-device walkthroughs above require a camera or a connectable Bluetooth peripheral.
