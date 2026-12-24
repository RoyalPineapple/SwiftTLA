# SwiftTLA apps for macOS

Six macOS apps, each driven by a model from [the demo models](../ApplePlatformDemo/README.md). This package holds only
what needs a Mac: the SwiftUI windows, the Bluetooth and camera adapters, and the tests that use Apple's frameworks.
The models and their checks build and run on Linux; their package has no Apple dependency.

macOS asks for camera or Bluetooth access when the corresponding app uses the device.

## Quick start

Generate the workspace with [Tuist](https://tuist.dev) and run a scheme from the table below. This is the route CI
builds. [Run the examples as apps](#run-the-examples-as-apps) has the details.

```sh
cd Apps
mise install    # gets the pinned Tuist version; skip it if Tuist is installed
tuist generate
```

Each app is also an executable product of `Package.swift`. Choose it as the scheme after opening `Package.swift` in
Xcode, or start it with `swift run <executable>` from this folder. Either way it runs as a bare executable, not as an app
bundle.

| App | Tuist scheme (`Apps/`) | SwiftPM executable (`Package.swift`) | Hardware | Section |
| --- | --- | --- | --- | --- |
| Ticket Office | `TicketOffice` | `ticket-office-demo` | None | [Ticket Office](../ApplePlatformDemo/README.md#ticket-office) |
| Accessory Reset | `AccessoryResetDemo` | `accessory-reset-demo` | None | [Accessory Reset](../ApplePlatformDemo/README.md#accessory-reset) |
| Bluetooth Browser | `BluetoothBrowser` | `bluetooth-demo` (window), `bluetooth-cli` (Terminal) | Bluetooth and a nearby peripheral | [Browse a peripheral](../ApplePlatformDemo/README.md#browse-a-peripheral) |
| Camera | `Camera` | `av-pipeline-demo` | Camera | [Capture a clip](../ApplePlatformDemo/README.md#capture-a-clip) |
| Sorted Merge | `SortedMerge` | `sorted-merge-demo` | None | [Merge two sorted lists](../ApplePlatformDemo/README.md#merge-two-sorted-lists) |
| Sort Visualizer | `SortVisualizer` | `sort-visualizer` | None | [Watch four sorts run](../ApplePlatformDemo/README.md#watch-four-sorts-run) |

## Run the examples as apps

Each windowed example is its own small [Tuist](https://tuist.dev) project under `Apps/`, in one workspace:
Accessory Reset, Ticket Office, Sort Visualizer, Sorted Merge, Bluetooth Browser and Camera. A project compiles this
package's SwiftUI sources and links the model library from the demo models package, so there is one copy of the code.
The generated Xcode projects are not committed. The Tuist version is pinned in `Apps/mise.toml`; with
[mise](https://mise.jdx.dev), `mise install` in that folder gets it.

```sh
cd Apps
tuist generate
```

That opens the workspace in Xcode. Choose an app's scheme and run it. The first time, Xcode asks you to
trust the SwiftTLA macros: choose "Trust & Enable". To build from a terminal:

```sh
tuist generate --no-open
tuist xcodebuild build -workspace SwiftTLADemo.xcworkspace -scheme SortVisualizer \
  -derivedDataPath Derived/Build -skipMacroValidation
open Derived/Build/Build/Products/Debug/SortVisualizer.app
```

`swift run sort-visualizer` and the other executable products still work. They open from Terminal as bare
executables, not as app bundles.

## What is tested here

`MacAppsTests` holds only the tests that need Apple's frameworks: CoreBluetooth state mapping and callback ownership,
the camera preview's ownership of its AVFoundation objects, and the sort window's playback. Every other demo test is in
the models package and runs on Linux.
