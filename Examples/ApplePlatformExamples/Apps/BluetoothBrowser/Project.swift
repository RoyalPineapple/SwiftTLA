import ProjectDescription
import ProjectDescriptionHelpers

let project = Project.exampleApp(
    "BluetoothBrowser", displayName: "Bluetooth Browser", identifier: "bluetooth-browser",
    sources: "BluetoothExample", library: "Bluetooth",
    permissions: ["NSBluetoothAlwaysUsageDescription": "Scan for nearby Bluetooth peripherals and browse their services."])
