# Getting started with SwiftTLA

[← SwiftTLA](../README.md) · [Authoring guide](AuthoringGuide.md) · [Install](#try-it-in-swift) · [Run the check](#2-let-the-checker-choose-the-events) · [Fix the rule](#3-fix-the-rule-and-run-the-same-test)

You tap **Save** and keep typing. A moment later the editor says **Saved**. Is it safe to close the document?

If you haven't yet, read the [authoring guide](AuthoringGuide.md) first: it explains every word this walkthrough uses. In this walkthrough you'll give SwiftTLA a small editor and one rule. If the editor says **Saved**, the revision on disk must match the one on screen. You'll let the checker find the bad timing, reproduce it through the public API, and keep the result as a Swift regression test.

## Try it in Swift

Use a macOS or Linux Swift package with a Swift Testing target. The checker runs entirely in Swift. You can follow this guide without a TLA+ installation.

<details>
<summary><strong>Set up the test target and build plugin</strong></summary>

This walkthrough uses the struct-model authoring API in this checkout. Add the checkout as a local package dependency.

This example keeps the model and its test in one test target. In Xcode, review the macro and plugin trust prompts during the build.

For Swift Package Manager, add this entry to your package's `dependencies` array. Use the path from your package to the SwiftTLA checkout.

```swift
.package(name: "SwiftTLA", path: "../SwiftTLA")
```

Add these dependencies and the build plugin to your test target. Use your own target name.

```swift
.testTarget(
    name: "EditorTests",
    dependencies: [
        .product(name: "SwiftTLA", package: "SwiftTLA"),
        .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
        .product(name: "SwiftTLATesting", package: "SwiftTLA")
    ],
    swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
    plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
)
```

`MemberImportVisibility` makes a file see only the members of the modules it imports. The gate reads only the files of the target, so without it another module's `extension Array { var isEmpty }` could change what a model's `isEmpty` does. The build stops if the setting is missing.

If your model lives in a separate target, put `SwiftTLA`, `SwiftTLAMacros`, the setting and the plugin there. Keep `SwiftTLATesting` in the test target. Only targets that declare models need the plugin.

For a command-line executable that uses top-level statements, name its entry file `main.swift`. You can also use an `@main` type. The plugin adds a generated Swift file to the build, so the executable now has more than one source file.

At build time, `SwiftTLAGate` checks all Swift files in the target. It writes the TLA+ files to the build folder. If it finds an unsupported operation, the build stops at the source line.

After a successful build, the model carries a record of the check. If the record is missing or out of date, `#check` issues a warning and sets `report.gateNotice`. The test still runs. Check that the plugin is on the target that declares the model, then rebuild it.

Use a Swift 6.2 or newer toolchain for current development revisions. The package declares macOS 14 and iOS 17 deployment targets. A model with a `@Process` runs on macOS 15, iOS 18 or later. The project also exercises the portable package on Ubuntu 24.04.

</details>

## 1. Describe what can happen

Put this model in a new file in your test target. It deliberately contains the bug.

The editor allows two edits and one save in flight at a time. That's enough to let a keystroke race a callback. We only need revision numbers to investigate this question, so the document text and the file system stay outside the model.

**Example ID:** `save-badge-model`

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SaveBadge {
    private(set) var edited: Int = 0  // The revision on screen
    private(set) var sent: Int = 0    // The revision we asked to save
    private(set) var saved: Int = 0   // The last revision confirmed on disk
    private(set) var saving: Bool = false
    private(set) var clean: Bool = true

    @Action mutating func edit() throws {
        try #when(edited < 2, "Two edits is enough for the check")
        edited += 1
        clean = false
    }

    @Action mutating func save() throws {
        try #when(!saving && !clean, "Nothing new to save")
        sent = edited
        saving = true
    }

    @Action mutating func finished() throws {
        try #when(saving, "No save is running")
        saved = sent
        saving = false
        clean = true  // Bug: which revision finished?
    }

    @Invariant var honestBadge: Bool {
        !clean || saved == edited
    }
}
```

Each `@Action` method describes one step. Its `#when` condition tells the generated machine when that step is available. While the first save is in flight, both `.edit` and `.finished` can be available. The checker gets to try both orders.

An **invariant** is a rule that should hold at the start and after every step. Read `honestBadge` as “If the editor says Saved, the revision on disk must match the one on screen.”

Declaring an invariant gives the checker a question to ask. It doesn't prevent your app from taking a step that breaks the rule.

## 2. Let the checker choose the events

Add this test in a separate file in the same test target. Keep the `Testing` import in the test file. Run it from Xcode's Test navigator or with `swift test` in your package.

**Example ID:** `save-badge-exploration`

```swift
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func theSavedBadgeTellsTheTruth() async throws {
    let report = try await #check(SaveBadge.self, maximumStates: 64)

    print(report)
    #expect(report.outcome == .held)
}
```

`#check` tries every action in every order from every start, up to 64 states. After two edits and a finished save, no action is possible. The editor has no process, so that is no finding.

The first run should fail. The report's outcome is `.violated("honestBadge")`, and its trace is the starting state followed by the steps that break the rule. Here's the one to look for, with the revision numbers written out.

| Step | Action | On screen | Sent to disk | Confirmed | Badge |
|---|---|---:|---:|---:|---|
| 1 | Start | 0 | — | 0 | Saved |
| 2 | `edit` | 1 | — | 0 | Unsaved |
| 3 | `save` | 1 | 1 | 0 | Unsaved |
| 4 | `edit` | 2 | 1 | 0 | Unsaved |
| 5 | `finished` | **2** | 1 | **1** | **Saved** |

Look back at the test. We never told it to edit during a save. We gave it one model, one rule and a search limit.

The checker ran your own `finished()` method, the one your app will run. Each step of the trace is an action you can send through the same public `send` your app uses, which is what the regression test below does.

## 3. Fix the rule and run the same test

A completion tells us which save succeeded. It says nothing about whether the user kept typing. In the `finished()` method, change one line.

**Example ID:** `save-badge-repair`

```diff
-        clean = true  // Bug: which revision finished?
+        clean = sent == edited
```

Run the test again. It should finish exploring the reachable states, and the outcome is `.held`. Now try lowering `maximumStates` to `1`. The test should fail again, this time with `.stateLimitReached`, because the search couldn't finish. Restore the limit to `64`.

In a real editor, you could go one step further and derive the badge from `saved == edited`. That removes a flag the rest of the app has to keep in sync.

## 4. Keep the regression

Here's the ordinary Swift test you can keep alongside the exploration test.

**Example ID:** `save-badge-regression`

```swift
@Test func finishingAnOlderSaveLeavesNewEditsUnsaved() throws {
    var editor = try SaveBadge.Machine.makeMachine()

    try editor.send(.edit)
    try editor.send(.save)
    try editor.send(.edit)
    try editor.send(.finished)

    #expect(editor.state.saved == 1)
    #expect(editor.state.edited == 2)
    #expect(!editor.state.clean)
}
```

Run this test after fixing the completion handler. The regression protects the incident you know about. The exploration test keeps asking the same question when you change the rules.

## Check a model in a test

`#check` runs the whole check of a model from one line of a Swift Testing test and returns the full report. Its arguments (`configuration:`, `claims:`, `maximumStates:`) and the report are described in the [authoring guide](AuthoringGuide.md#checking), with every detail in the [reference](ModelAuthoring.md#6-checking).

```swift
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func holds() async throws {
    let report = try await #check(CyclingCounter.self)
    #expect(report.outcome == .held)
    #expect(report.distinctStates == 3)
}
```

## Put the machine in your app

Add the two products to your feature target and move `SaveBadge` there. Keep `import Testing` and both tests in the test target. Use `@testable import` with your feature module’s name and import SwiftTLA and SwiftTLATesting in the test file. Give the editor one owner for its machine. A SwiftUI view can read `editor.state.clean` to draw the badge.

When the user taps Save, call `try editor.send(.save)` and capture the revision and document contents before starting the write. When the write succeeds, send `.finished` back to that same owner. The generated machine runs your own `finished()` method, the one the checker explored. Your app handles the actual file write.

This example deliberately stops after two edits. Before using it in a real editor, decide how to handle failures, cancellation, retries and late replies. If two writes can overlap, carry a request ID in each completion. This model assumes one outstanding write and a single successful callback for it.

[Generated machines and SwiftUI](GeneratedMachines.md#swiftui) · [Effects and actor isolation](GeneratedMachines.md#effects-and-presentation-data)

## What did the check establish?

A check covers the starts, the configuration and the state limit it was given, and nothing else. Read the report's outcome before you read its counts.

| Outcome | What you can say |
|---|---|
| `.violated(claim)` | "These steps break the claim." The issue at the `#check` shows the trace. |
| `.stopped` | "A process has not finished and no step is possible." The trace leads to it. |
| `.crashed(crash)` | "The model's own code stopped the process here." The trace leads to the state it started from. |
| `.held` | "Every checked claim held in every state this search could reach, from these starts and with this configuration." |
| `.stateLimitReached` | "The search stopped with work left." Nothing is established. |
| `.undetermined(claim)` | "The search finished, but the checker could not decide this claim." |

A `@Reachable` claim is `.reached` when the search reached it, with its trace in `witnesses`; one the finished search did not reach is `.notReached` and does not change the outcome. Claims that `claims:` left out establish nothing. Constraints and fairness limit what was explored: the report lists both.

## Next steps

- [Read the camera workflow](../Demo/ApplePlatformDemo/Sources/AVPipeline/CameraWorkflow.swift#L93-L103) to see how an app distinguishes successive recording attempts and their callbacks.
- [Explore generated machines](GeneratedMachines.md) for action arguments, SwiftUI, actors and effects.
- [Compare independent steps and algorithms](ModelAuthoring.md#independent-atomic-steps) to choose when order belongs in the model.
- [Check several models together](CheckingMachinesTogether.md) when one model's outputs are another's inputs.
