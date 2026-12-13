import ProjectDescription

// One project for each example app. Generate them all with `tuist generate` in this folder, or one with
// `tuist generate` in its own folder. The generated projects are not committed.
let workspace = Workspace(
    name: "SwiftTLAExamples",
    projects: ["AccessoryResetDemo", "SortVisualizer", "SortedMerge", "TicketOffice", "BluetoothBrowser", "Camera"]
)
