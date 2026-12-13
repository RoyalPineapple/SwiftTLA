# Getting started with SwiftTLA

[← SwiftTLA](../README.md) · [Install](#try-it-in-swift) · [Run the check](#2-let-the-checker-choose-the-events) · [Fix the rule](#3-fix-the-rule-and-run-the-same-test)

You tap **Save** and keep typing. A moment later the editor says **Saved**. Is it safe to close the document?

In this walkthrough you'll give SwiftTLA a small editor and one rule. If the editor says **Saved**, the revision on disk must match the one on screen. You'll let the checker find the bad timing, reproduce it through the public API, and keep the result as a Swift regression test.

## Try it in Swift

Use a macOS or Linux Swift package with a Swift Testing target. The native checker runs entirely in Swift. You can follow this guide without camera hardware or a TLA+ installation.

<details>
<summary><strong>Set up the two package products</strong></summary>

This walkthrough targets [SwiftTLA at dd045f31](https://github.com/RoyalPineapple/SwiftTLA/commit/dd045f31b72ec9e2e0dad6ff8d57d4138777d000). SwiftTLA is in development. The earlier SwiftTLA 0.1.0 release predates the reporting APIs used here.

In Xcode, add `https://github.com/RoyalPineapple/SwiftTLA.git` under Package Dependencies. Choose the commit below and add **SwiftTLA** and **SwiftTLAMacros** to your test target. Review the macro trust prompt when you build.

For Swift Package Manager, add this entry to your package's `dependencies` array.

```swift
.package(
    url: "https://github.com/RoyalPineapple/SwiftTLA.git",
    revision: "dd045f31b72ec9e2e0dad6ff8d57d4138777d000"
)
```

Add both products to the dependencies of the target containing the model.

```swift
.product(name: "SwiftTLA", package: "SwiftTLA"),
.product(name: "SwiftTLAMacros", package: "SwiftTLA"),
```

Use a Swift 6.2 or newer toolchain for current development revisions. The package declares macOS 14 and iOS 17 deployment targets. The project also exercises the portable package on Ubuntu 24.04. See the [installation rehearsal](RemoteClientRehearsal.md) for compiler and language mode details and [production readiness](ProductionReadiness.md) for release qualification.

</details>

## 1. Describe what can happen

Put this model in a new file in your test target. It deliberately contains the bug.

The editor allows two edits and one save in flight at a time. That's enough to let a keystroke race a callback. We only need revision numbers to investigate this question, so the document text and the file system stay outside the model.

```swift
import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
enum SaveBadge {
    struct State {
        var edited: Int = 0  // The revision on screen
        var sent: Int = 0    // The revision we asked to save
        var saved: Int = 0   // The last revision confirmed on disk
        var saving: Bool = false
        var clean: Bool = true
    }

    enum Action: String, CaseIterable, Sendable {
        case edit, save, finished
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.edit, when: state.edited < 2) {
                state.edited += 1
                state.clean.set(false)
            }

            Do(Action.save, when: !state.saving && !state.clean) {
                state.sent.set(state.edited)
                state.saving.set(true)
            }

            Do(Action.finished, when: state.saving) {
                state.saved.set(state.sent)
                state.saving.set(false)
                state.clean.set(true)  // Bug: which revision finished?
            }

            Invariant("honestBadge") {
                !state.clean || state.saved == state.edited
            }
        }
    }
}
```

Each `Do` describes one step. Its `when:` condition tells the machine when that step is available. While the first save is in flight, both `.edit` and `.finished` can be available. The checker gets to try both orders.

An **invariant** is a rule that should hold at the start and after every step. Read `honestBadge` as “If the editor says Saved, the revision on disk must match the one on screen.”

Declaring an invariant gives the checker a question to ask. It doesn't prevent your app from taking a step that breaks the rule.

## 2. Let the checker choose the events

Add this test below the model. Run it from Xcode's Test navigator or with `swift test` in your package.

```swift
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

A completion tells us which save succeeded. It says nothing about whether the user kept typing. In the `Do(Action.finished, …)` block, change one line.

```diff
- state.clean.set(true)
+ state.clean.set(state.sent == state.edited)
```

Run the test again. It should finish exploring the reachable states and report that `honestBadge` held. Now try lowering `maximumStates` to `1`. The test should fail again, this time because the search couldn't finish. Restore the limit to `64`.

In a real editor, you could go one step further and derive the badge from `saved == edited`. That removes a flag the rest of the app has to keep in sync.

## 4. Keep the regression

Here's the ordinary Swift test you can keep alongside the exploration test.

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

## Put the machine in your app

Add the two products to your feature target and move `SaveBadge` there. Keep `import Testing` and both tests in the test target. Use `@testable import` with your feature module’s name. Give the editor one owner for its machine. A SwiftUI view can read `editor.state.clean` to draw the badge.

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

- [Read the camera workflow](../Examples/ApplePlatformExamples/Sources/AVPipeline/CameraWorkflow.swift#L80-L111) to see how an app distinguishes successive recording attempts and their callbacks.
- [Explore generated machines](GeneratedMachines.md) for action arguments, SwiftUI, actors and effects.
- [Compare independent steps and algorithms](DSLDesign.md#independent-atomic-steps) to choose when order belongs in the model.
- [Export a TLA+ module](GeneratedMachines.md#export-formal-artifacts) to explore the same rules with TLC.
