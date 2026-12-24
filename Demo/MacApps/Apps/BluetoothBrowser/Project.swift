import ProjectDescription
import ProjectDescriptionHelpers

let project = Project.demoApp(
    "BluetoothBrowser", displayName: "Bluetooth Browser", identifier: "bluetooth-browser",
    sources: "BluetoothDemo", libraries: ["Bluetooth", "BluetoothCentral"],
    permissions: ["NSBluetoothAlwaysUsageDescription": "Scan for nearby Bluetooth peripherals and browse their services."])
