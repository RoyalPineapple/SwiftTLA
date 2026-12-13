# Adopt and support a SwiftTLA feature

Start with one feature whose behavior changes with callback order, such as a
save that finishes after another edit. A plain Swift enum and a few tests are
often enough for one linear lifecycle. A reducer suits a feature whose team
can name and exercise the important action sequences. Use a bounded check
when the team wants the checker to find sequences it might miss, and when
revision, request and failure domains can be stated independently.

## Try a small pilot

These are exercise targets for planning. Record the time your team actually
needs.

| Time | Exercise |
|---|---|
| Five minutes | Read the save badge example, select the invariant and run the small check. |
| Fifteen minutes | Find the old acknowledgment in the witness, replay public actions, repair the rule and recheck from the same start. |
| One hour | Run the remote client, send edited revisions through the fake transport, and interrupt one search with a smaller bound. |
| One day | Run a shadow behind one app feature, compare decisions and effect requests, and try removing the adapter. |

[Draft Save walkthrough](DraftSaveWalkthrough.md) ·
[Remote SwiftPM rehearsal](RemoteClientRehearsal.md) ·
[Remote iOS rehearsal](../Examples/DraftSaveiOS/README.md)

In the shadow pilot, the existing reducer owns the effects. Pass the same
sanitized intents to the reducer and the candidate. Compare accepted events,
presentation state and typed effect requests. Count effects only on the
authoritative route. Seed a second fault in the adapter that changes a
request revision while leaving presentation state alone.

The [shadow test](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/DraftSaveShadowTests.swift)
shows both routes. Remove the candidate adapter and SwiftTLA imports from
the feature to return to the ordinary reducer. Its
[plain regression](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/PlainDraftReducerTests.swift)
imports Swift Testing alone and exercises the
[plain reducer](../Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/PlainDraftReducer.swift).
Use synthetic events unless you have permission to reuse incident data.

To rehearse the removal from the repository root, copy only that reducer and
its test into their own SwiftPM targets. This package has zero dependencies.

```bash
set -euo pipefail
fixture="Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests"
plain="$(mktemp -d "${TMPDIR:-/tmp}/plain-draft-reducer.XXXXXX")"
mkdir -p "$plain/Sources/PlainDraftReducer" "$plain/Tests/PlainDraftReducerTests"
cp "$fixture/PlainDraftReducer.swift" "$plain/Sources/PlainDraftReducer/"
{
    printf '%s\n' '@testable import PlainDraftReducer'
    cat "$fixture/PlainDraftReducerTests.swift"
} > "$plain/Tests/PlainDraftReducerTests/PlainDraftReducerTests.swift"
cat > "$plain/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlainDraftReducer",
    targets: [
        .target(name: "PlainDraftReducer"),
        .testTarget(name: "PlainDraftReducerTests", dependencies: ["PlainDraftReducer"])
    ]
)
SWIFT
```

Run the derived package's tests in a disposable Swift runner. The same
ordinary regression should still pass after the shadow has been removed.

| Pilot question | What to record |
|---|---|
| Did it find a missed order? | The failing sequence, the starting states and the exact search scope. |
| Can we diagnose the failure? | The authored rule, public replay outcome, first refusal if any and time to isolate the write. |
| Can we review changes? | Edit and reviewer time for the original repair and the seeded adapter fault. |
| Can we install and remove it? | Exact package revision, toolchain, platforms, products, build costs and the detached ordinary regression. |

Set promotion criteria before the pilot. Require matching effect arguments
and decisions across representative and adversarial inputs. Retain one
authoritative writer after rollout. Use separate security or integrity review
when incorrect effects would have consequential impacts. Measure savings
with your own data.

## Migrate and troubleshoot

Pin a published commit containing the API the client uses. The historical
`0.1.0` tag resolves to `610283d522ee7fc42a8bad3a7c8397cdfdebac87` and exports
`SwiftTLA` and `SwiftTLAMacros`. The published pre-9S baseline
`19f22fad7ad87a6f4c8cddc18ebd9f96f7e9f2e7` adds `checkReport` and the separate
`SwiftTLANativeCompiler` product. Direct public replay, portable authored IDs
and `Coverage.oneLineSummary` used in the Draft Save walkthrough require the
9S revision containing those changes.

The [clean clock migration rehearsal](RemoteClientRehearsal.md#rehearse-a-migration-from-swifttla-010)
runs the same midnight regression against the prior and current remote pins.

| From the historical example | In the current generated-machine guide |
|---|---|
| Declaring shared fields with `scope.sharedVar` | Put the fields on the typed `State`. Declare legal starts with `initially:` or the typed initializer builder. |
| `ClockModel.makeMachine` on a flat struct | The case-less enum example declares the model and creates an instance through `ClockModel.Machine.makeMachine`. |
| Reading `transition.after` from `send` | Send the typed action and read the committed machine's `state` or complete `snapshot`. |
| SwiftSyntax 600 in the older package manifest | The pre-9S baseline declares SwiftSyntax 602. Resolve from a clean client and check any separate SwiftSyntax dependency. |

`SwiftTLA` and `SwiftTLAMacros` belong in the feature. Put formal export in
a tooling target and provision TLC separately. Review and approve remote
macros in Xcode. For tested SDK and host evidence, use the matching client
receipt from your qualification.

Generate and use typed `State`, `Action` and `Property` from the same model.
Update exhaustive action switches for synthesized `Terminating` where an
algorithm uses it. Keep independent actions separate from ordered algorithm
control. Review repeated writes as ordered evaluations, including failures
before a later overwrite. Use the collection's declared indexing convention
and account for formal key identity when migrating. See the
[generated-machine guide](GeneratedMachines.md) for collection declarations
and the dispatch errors.

Handle disabled actions, ambiguity and evaluation errors separately. A late
reply whose request has been retired is disabled. A matching request that the
current phase refuses deserves investigation. A checking path can contain
choices or checking context unavailable to public dispatch. A replay result
states which route was used and where it stopped. A generated machine with
actions supports `witness.replay(from: start)` for public send. Use the
portable `fileID` in shared evidence and the explicit `file` mapping when
opening a source location locally.

Version domain data and the outbox independently of generated control storage.
At restart, reconcile pending request IDs with the service before retrying.
Review schema migrations and corrupted data with the old and new clients.
Restore a supported start from public state where appropriate. Exact resume
needs a versioned round trip of hidden control, configuration and outstanding
operations as well.

For a support report, retain the exact package SHA, model and data schema
versions, compiler and SDK, app symbols, sanitized action history and receipt
IDs. Identify the last local commit and the last confirmed external operation
separately. Include selected checks, bounds, stopping reason and the first
failed replay step. Keep source paths and original request contents restricted
to a private support channel when needed. For a reproducible installation or
compiler failure, file a minimal model and its build or check output in the
[SwiftTLA issue tracker](https://github.com/RoyalPineapple/SwiftTLA/issues).

## Read the terms in order

- **While writing the model** use `State` for decision inputs and `Action` for
  typed events. A guard decides whether an action can run. An invariant states
  what should hold at each checked snapshot.
- **While diagnosing a defect** inspect the counterexample, a start followed by
  actions and snapshots. Public replay sends those actions. A complete snapshot
  includes control and any queues as well as visible state.
- **While reading evidence** use the stopping reason and selection. A VIEW
  retains representatives of projected state. A capped search and a sample
  describe the explored scope. Formal export produces TLA+ and a TLC
  configuration for a separate checker.

Suggested repository description for release

> Define and run state machines in Swift, explore counterexamples and export
> a TLA+ model for independent checking.
