# Getting started with SwiftTLA

[← SwiftTLA](../README.md) · [Install](#try-it-in-swift) · [Run the check](#2-let-the-checker-choose-the-events) · [Fix the rule](#3-fix-the-rule-and-run-the-same-test)

You tap **Save** and keep typing. A moment later the editor says **Saved**. Is it safe to close the document?

In this walkthrough you'll give SwiftTLA a small editor and one rule. If the editor says **Saved**, the revision on disk must match the one on screen. You'll let the checker find the bad timing, reproduce it through the public API, and keep the result as a Swift regression test.

## Try it in Swift

Use a macOS or Linux Swift package with a Swift Testing target. The native checker runs entirely in Swift. You can follow this guide without camera hardware or a TLA+ installation.

<details>
<summary><strong>Set up the two package products</strong></summary>

This walkthrough uses the struct-model authoring API in this checkout. Add the checkout as a local package dependency.

In Xcode, select your local SwiftTLA checkout and add **SwiftTLA** and **SwiftTLAMacros** to your test target. Review the macro trust prompt when you build.

For Swift Package Manager, add this entry to your package's `dependencies` array. Use the path from your package to the SwiftTLA checkout.

```swift
.package(name: "SwiftTLA", path: "../SwiftTLA")
```

Add both products to the dependencies of the target containing the model.

```swift
.product(name: "SwiftTLA", package: "SwiftTLA"),
.product(name: "SwiftTLAMacros", package: "SwiftTLA"),
```

Use a Swift 6.2 or newer toolchain for current development revisions. The package declares macOS 14 and iOS 17 deployment targets. A model with a `@Process` runs on macOS 15, iOS 18 or later. The project also exercises the portable package on Ubuntu 24.04. See the [installation rehearsal](RemoteClientRehearsal.md) for compiler and language mode details and [production readiness](ProductionReadiness.md) for release qualification.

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
        try require(edited < 2)
        edited += 1
        clean = false
    }

    @Action mutating func save() throws {
        try require(!saving && !clean)
        sent = edited
        saving = true
    }

    @Action mutating func finished() throws {
        try require(saving)
        saved = sent
        saving = false
        clean = true  // Bug: which revision finished?
    }

    @Invariant var honestBadge: Bool {
        !clean || saved == edited
    }
}
```

Each `@Action` method describes one step. Its `require` condition tells the generated machine when that step is available. While the first save is in flight, both `.edit` and `.finished` can be available. The checker gets to try both orders.

An **invariant** is a rule that should hold at the start and after every step. Read `honestBadge` as “If the editor says Saved, the revision on disk must match the one on screen.”

Declaring an invariant gives the checker a question to ask. It doesn't prevent your app from taking a step that breaks the rule.

## 2. Let the checker choose the events

Add this test below the model. Run it from Xcode's Test navigator or with `swift test` in your package.

**Example ID:** `save-badge-exploration`

```swift
import Testing

@Test func theSavedBadgeTellsTheTruth() throws {
    let start = try SaveBadge.Machine.makeMachine()
    let report = try start.checkReport(
        properties: [.honestBadge],
        checkDeadlock: false,
        maximumStates: 64
    )

    print(report)

    if case .counterexample(let witness) = report.outcome {
        let replay = try witness.replay(from: start, sending: { try $0.send($1) })
        let state = replay.machine.state
        Issue.record("Badge says Saved at revision \(state.edited), but disk has \(state.saved)")
        return
    }

    guard case .exhausted = report.outcome else {
        Issue.record("The search stopped before it finished")
        return
    }
    #expect(report.propertyResults[.honestBadge]?.observed == .satisfied)
}
```

The first run should fail. A **counterexample** is a starting point and a sequence of steps that breaks the rule. Here's the one to look for, with the revision numbers written out.

| Event | On screen | Sent to disk | Confirmed | Badge |
|---|---:|---:|---:|---|
| Start | 0 | — | 0 | Saved |
| Edit | 1 | — | 0 | Unsaved |
| Save | 1 | 1 | 0 | Unsaved |
| Edit again | 2 | 1 | 0 | Unsaved |
| Save finishes | **2** | 1 | **1** | **Saved** |

Look back at the test. We never told it to edit during a save. We gave it one starting machine, one rule and a search limit.

The replay calls the same public `send` your app uses. It checks the configuration and complete machine snapshot after each event. You can put a breakpoint inside the replay closure and step through the failure.

## 3. Fix the rule and run the same test

A completion tells us which save succeeded. It says nothing about whether the user kept typing. In the `finished()` method, change one line.

**Example ID:** `save-badge-repair`

```diff
-        clean = true  // Bug: which revision finished?
+        clean = sent == edited
```

Run the test again. It should finish exploring the reachable states and report that `honestBadge` held. Now try lowering `maximumStates` to `1`. The test should fail again, this time because the search couldn't finish. Restore the limit to `64`.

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

`#check` runs the whole check of a model from one line of a Swift Testing test and returns a report. Add the `SwiftTLATesting` product to your test target.

```swift
import SwiftTLATesting
import Testing

@Test func holds() async throws {
    let report = try await #check(TicketOffice.self)
    #expect(report.distinctStates == 5)
}
```

The report holds the outcome (`.held`, `.violated` with the claim's name, `.deadlocked`, `.stateLimitReached` or `.undetermined`), the counts of the search (`distinctStates`, `transitions` and `depth`, the deepest level reached), the claims that held, the constraints that limited the search and the fairness it assumed. Assert on it with `#expect` like any other value. A count in a test catches a change that quietly adds or loses states. A test that only needs the check to pass can write `try await #check(TicketOffice.self)` and ignore the report.

The check starts from every initial state of the model. It checks every property the model declares and uses the model's own deadlock setting. Pass `configuration:` for a model with inputs and `maximumStates:` to change the limit of one million states. The configuration is copied into the check's code as written. It can use types and literals but not the test's local values.

The checker runs the model's own methods. An overflow, a missing dictionary key or a failed `precondition` in an action stops the process that runs it. For this reason `#check` runs the check in a child process. A broken property or a search that does not finish fails the test with the check's report, and `#check` still returns the report. A stop in an action fails the test with the action, its arguments, the state it started from and the trace to that state. That search did not finish, so there is no report: `#check` throws `CheckReportUnavailable` after it records the failure. `#check` runs on macOS and Linux test targets. On other platforms it records an issue, checks nothing and throws.

## Put the machine in your app

Add the two products to your feature target and move `SaveBadge` there. Keep `import Testing` and both tests in the test target. Use `@testable import` with your feature module’s name and import SwiftTLA in the test file. Give the editor one owner for its machine. A SwiftUI view can read `editor.state.clean` to draw the badge.

When the user taps Save, call `try editor.send(.save)` and capture the revision and document contents before starting the write. When the write succeeds, send `.finished` back to that same owner. The generated machine runs the transition code the checker explored. Your app handles the actual file write.

This example deliberately stops after two edits. Before using it in a real editor, decide how to handle failures, cancellation, retries and late replies. If two writes can overlap, carry a request ID in each completion. This model assumes one outstanding write and a single successful callback for it.

[Generated machines and SwiftUI](GeneratedMachines.md#swiftui) · [Effects and actor isolation](GeneratedMachines.md#effects-and-presentation-data)

## What did the check establish?

In the editor test, the checker starts from **one empty editor**. It checks **one invariant**. It considers every enabled step from each reachable snapshot until it finds a violation, finishes, or hits the limit. Deadlock checking is off because an idle editor with no remaining edits is allowed.

| Result | What you can say |
|---|---|
| Counterexample | “These steps break the rule.” Check whether public dispatch can reproduce them. |
| Exhausted, selected rule satisfied | “The rule held throughout this search, with these starts and assumptions.” |
| State limit reached | “The search stopped with work left.” |
| No failure in a simulation | “The sampled runs didn't expose a failure.” |
| Expected violation found | “The test passed because the property failed as expected.” |

For larger models, a `VIEW` can group different snapshots under one search key. A result over those representatives can miss a difference that matters to your rule. And if an action has several distinct possible outcomes, the checker can explore them while public `send` refuses to choose. The [checking and replay guide](GeneratedMachines.md#understand-a-failure) explains both cases.

## Next steps

- [Read the camera workflow](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L104-L114) to see how an app distinguishes successive recording attempts and their callbacks.
- [Explore generated machines](GeneratedMachines.md) for action arguments, SwiftUI, actors and effects.
- [Compare independent steps and algorithms](ModelAuthoring.md#independent-atomic-steps) to choose when order belongs in the model.
- [Export a TLA+ module](GeneratedMachines.md#export-formal-artifacts) to explore the same rules with TLC.
