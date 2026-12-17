# Find and repair an out-of-order save

The editor can issue a save for revision 1, then accept an edit for revision 2
before the first write finishes. The defect displays a saved badge when any
accepted acknowledgment arrives. The property `truthfulBadge` requires the
saved revision to equal the newest edit whenever the badge says saved.

## Run the checked example

Follow the [SwiftPM setup](GettingStarted.md#try-it-in-swift) for the two library products.
This example uses public replay and `Coverage.oneLineSummary` from the revision below.

```swift
.package(
    url: "https://github.com/RoyalPineapple/SwiftTLA.git",
    revision: "91a3ab1937fdadd04266fa615ac06e87ce09f6f7"
)
```

Copy
[DraftSave.swift](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift)
and [DraftSaveWalkthrough.swift](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSaveWalkthrough.swift)
from that revision to the same Swift target. The current checkout uses
the struct model form. In the executable entry point or a throwing function,
run both modes.

```swift
print(try DraftSaveWalkthrough.run(repaired: false))
print(try DraftSaveWalkthrough.run(repaired: true))
```

To run the repository's existing external assertions on macOS, use the
package guard from the candidate checkout.

```bash
repo="$(pwd -P)"
cd "$repo/Tests/Fixtures/GeneratedMachineDocumentation"
"$repo/scripts/local-validation.sh" xcode-test GeneratedMachineDocumentationTests/DraftSaveTests
```

<details>
<summary>Show the compiled walkthrough</summary>

**Example ID:** `draft-save-walkthrough`

```swift
#if compiler(>=6.2)
@_spi(NativeCheckConcurrency) import SwiftTLA
#else
import SwiftTLA
#endif

public enum DraftSaveWalkthrough {
    private static let properties: Set<DraftSave.Machine.Property> = [.truthfulBadge]
    private static let maximumStates = 2_048

    public static func run(repaired: Bool) throws -> String {
        try Task.checkCancellation()
        let start = try makeStart(repaired: repaired)
        let report = try start.checkReport(properties: properties, checkDeadlock: false, maximumStates: maximumStates)
        return try render(report, from: start, repaired: repaired)
    }

    #if compiler(>=6.2)
    @concurrent public static func runAsync(repaired: Bool) async throws -> String {
        try Task.checkCancellation()
        let start = try makeStart(repaired: repaired)
        let report = try await start.checkReportAsync(properties: properties, checkDeadlock: false, maximumStates: maximumStates)
        let output = try render(report, from: start, repaired: repaired)
        try Task.checkCancellation()
        return output
    }
    #endif

    private static func makeStart(repaired: Bool) throws -> DraftSave.Machine {
        try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
    }

    private static func render(_ report: CheckReport<DraftSave.Machine>, from start: DraftSave.Machine,
                               repaired: Bool) throws -> String {
        try Task.checkCancellation()
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            guard let evidence = replay.publicSendEvidence else {
                return "\(scope)\nPublic replay evidence was unavailable."
            }
            let steps = describe(witness.transitions.compactMap(\.action))
            return "\(scope)\n\(steps)\nPublic replay reached revision \(evidence.machine.state.revision)"
                + " with saved revision \(evidence.machine.state.savedRevision)."
        }
        if repaired, case .exhausted = report.outcome,
           report.coverage.searchIdentity == .fullSnapshot,
           report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied {
            var editor = start
            let steps: [DraftSave.Action] = [.edit, .save, .edit, .acknowledged(request: 1)]
            for step in steps {
                try editor.send(step)
            }
            if !editor.state.looksSaved {
                return "\(scope)\n\(describe(steps))\nThe old acknowledgment leaves the newer edit unsaved."
            }
        }
        return "\(scope)\nThe expected outcome was unavailable."
    }

    private static func describe(_ actions: [DraftSave.Action]) -> String {
        actions.map { String(describing: $0) }.joined(separator: " → ")
    }
}
```

</details>

## Find the order

Open the [portable example package](../Tests/Fixtures/GeneratedMachineDocumentation/Package.swift)
and read [DraftSave.swift](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSave.swift).
The stored properties hold the revision, last saved revision, badge and
pending request slots. The `@Action` methods describe edits, saves,
acknowledgments and retired requests. Each action can proceed when its
requirements hold. The app sends the same typed actions the checker explores.

Use the [walkthrough](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSaveWalkthrough.swift)
with `repaired: false`. Give the checker the ordinary empty editor and the
invariant. It searches for the order itself. The expected witness edits to
revision 1, saves, edits to revision 2, then acknowledges request 1. Its final
snapshot has revision 2, saved revision 1 and a saved badge. The invariant
location identifies the failed rule. The arriving action and the changed badge
identify the write to inspect.

## Replay and repair

The walkthrough displays the observed actions from `witness.transitions`,
including both edits in order. The initial snapshot is available separately.

Keep the original machine configuration and complete starting snapshot.
`witness.replay(from: start)` calls generated public `send` at each step.
It throws at the first mismatch or refusal. The walkthrough reads the final
state from `publicSendEvidence` so it can distinguish a successful public
send sequence from a path reconstructed by a callback. The graph-only
`start.replay(witness)` can follow a recorded successor when a public
dispatch is ambiguous. A callback replay describes how the caller followed
the path. Read [the replay guide](GeneratedMachines.md) for all three cases.

Switch the walkthrough to `repaired: true`. The repaired acknowledgment
displays a saved badge only when `savedRevision == revision`. The compiled
[regression](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveTests.swift)
keeps the failing sequence and requires the corrected badge to stay dirty.
The [Swift Testing assertion](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/FullInvariantRunTests.swift)
requires the exact invariant selection, current start, full snapshot identity
and completed traversal. It attaches failure to the authored rule and names
the changed field when it can.

Both searches start from one empty editor, allow two edits and four numbered
requests, select `truthfulBadge`, disable deadlock checking, use complete
snapshot identity and have a 2,048-state limit. Rerun with a one-state limit to
exercise the incomplete result.

| Report | What to say |
|---|---|
| Reached a counterexample | The selected property was violated at this reached snapshot. |
| Expected violation observed | The test met its expectation and the property was violated. |
| Exhausted with full snapshots | The selected invariant held in the completed graph for the supplied starts and configuration. |
| Exhausted with a VIEW | The result covers the retained representatives and checked constraint boundaries. |
| Stopped at the state limit | The selected invariant is undetermined unless a violation was already observed. |

Use `report.coverage.oneLineSummary` to show the observation and stopping
reason together. Read the typed coverage fields when deciding whether a test
passed.

## Try the same model in the app

The [iOS rehearsal](../Examples/DraftSaveiOS/README.md) runs the same
walkthrough and a fake transport in a fresh Xcode project. Open a draft, edit,
save, edit again and acknowledge the first request. The repaired badge stays
dirty. Saving and acknowledging the newer revision clears the badge.

The [client](../Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/DraftSaveClient.swift)
owns one machine on the main actor. It captures the write request, persists the
next journal and publishes the committed snapshot before the transport starts.
Run exploration separately from the UI through a bounded check. Keep document
contents, task handles, services and credentials in the application. The
checker explores revisions and request lifetimes. Actual file or service
contents need their own assertions.

The actor handoff test passes each immutable `DraftSaveRequest` to a separate
service actor and returns a typed completion to the original editor actor.
Only the editor applies the completion and changes its observed state. The
test delivers the first reply after the newer edit and save and checks that
the older reply leaves the new edit dirty.

The client test sends document contents through a fake transport and completes
revision 2 before revision 1. In both runs the repaired badge stays saved at
revision 2. A store that applies every write ends with the first draft. A store
that only applies increasing revisions keeps the newer draft. Exercise the
same ordering in the actual service before relying on its revision policy.

Cancel and timeout both retire the original request in this model. A retry
allocates a new request number even when it uses the same slot. A late reply for
the retired number is disabled. When a completion is refused, the app compares
the reply number with the pending slots. If neither matches, report that no
pending write matched. If one matches despite the refusal, investigate the
callback wiring. The app displays whether a slot matched and omits the numbers.
It also omits underlying persistence error text. The check walkthrough prints
only the sample model's synthetic request numbers. For a real service, keep
opaque request identifiers, document data and credentials out of shared traces
and use separately approved receipt identifiers for support.

## Restart and reconcile

The sample journal stores accepted events with a schema version. Opening the
journal replays those events through plain generated `send`; external requests
are issued only after the caller reconciles pending IDs with its transport.
Confirmed writes can be acknowledged locally. Unconfirmed writes reuse the
original ID and revision. The app owns the protocol that makes such retries
idempotent. Local cancellation or rollback leaves any effects already accepted
by the service in place.

The [client tests](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveClientTests.swift)
exercise two pending requests, out-of-order completions and duplicates, retries,
reentry, version migration and corrupt persistence with controlled transport.
Keep the journal schema tied to compatible decision rules. A typed public state
is a valid initialization input where the model admits it. Exact resumption
also requires the hidden control, configuration and outbox to round-trip.

For the distinction between checker delivery steps and one settled application
transaction, use [Accessory Reset](../Examples/ApplePlatformExamples/README.md#accessory-reset).
