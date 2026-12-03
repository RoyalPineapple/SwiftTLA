# SwiftTLA examples

[Camera and Bluetooth](ApplePlatformExamples/README.md) show how an app sends typed actions, delivers effects to Apple frameworks, and brings their callbacks back to the generated machine. Camera owns the recording state. The Bluetooth scanner owns radio state and each peripheral owns its connection state. File URLs and framework objects stay in the adapters.

The [upstream port corpus](../Sources/UpstreamParity/Examples) serves a different purpose. Each port preserves the published model and its action labels for comparison with pinned TLC. The [case registry](../Verification/FiniteGraph/cases.json) identifies the configurations used for comparison.
