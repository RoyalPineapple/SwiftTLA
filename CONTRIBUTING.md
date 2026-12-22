# Contributing to SwiftTLA

## Build and test

SwiftTLA needs Swift 6.2 or later. CI tests with debug assertions on and
warnings as errors; run the fast core suite the same way:

```sh
swift test -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors \
  --filter SwiftTLATests
```

CI's ordinary run adds `SwiftTLATestingTests`, `SwiftTLAGateTests`,
`SwiftTLAExportTests` and `SwiftTLACheckedModelTests`, plus the documentation
check (`python3 scripts/check-documentation.py`) and SwiftLint. The
[testing guide](Tests/TESTING.md) lists every target. On macOS,
`scripts/local-validation.sh` runs the same commands with memory limits and
build isolation.

## Reporting a bug

For a bug, start with the smallest authored model and the operation that
diverges. Include its starting state, configuration, selected checks or
action, compiler version, SwiftTLA revision and first unexpected result.

## Making a change

Follow the [repository rules](AGENTS.md) for guarded commands and the
[testing guide](Tests/TESTING.md) for selectors. Run the smallest check that
exercises the affected behavior, then report what the integrated check covers.

| Change | First check | Hosted evidence |
| --- | --- | --- |
| DSL, generated machine or checking behavior | Add a focused regression in `SwiftTLATests` or the existing public client fixture that owns the surface. Run `scripts/local-validation.sh swiftpm-test <filter>` for package tests. | Ordinary `ci.yml`. Start with the failed step and the corresponding `swift-test-diagnostics` artifact. |
| Lowering, emission or formal rendering | Add a small behavioral discriminator and run the affected tests. Run `scripts/local-tlc-compare.sh` with several affected case IDs before merge, as described in the repository rules. | Record the local generated/native match and relevant ordinary probes. If published behavior is affected, use the separate upstream route. |
| Apple app or public client | Reproduce in the matching example or fixture. Use the existing guarded Xcode invocation from [Tests/TESTING.md](Tests/TESTING.md). | Open the Apple client or platform example job and its test result. Inspect the first build failure or named test. |
| New or changed upstream port | Start with the pinned published TLA+, CFG, ordered imports and origin. Build the checker with `scripts/local-validation.sh port-build` and follow the [ports guide](Examples/README.md). | Dispatch upstream CI and a selected candidate comparison as described in [Production readiness](Documentation/ProductionReadiness.md#run-on-demand-checks). Start with that case's report, generated inputs and first graph or verdict difference. |

For a guard correction, choose a legal action and the closely related action
the guard must refuse. Check both outcomes and verify the refusal leaves the
machine unchanged. For example, Ticket Office admits the first hold and
refuses the second when reservations are enabled. Its
[actor tests](Demo/ApplePlatformDemo/Tests/ApplePlatformDemoTests/TicketOfficeTests.swift)
exercise that boundary.

For a new port, follow [KVsnap](Examples/README.md) to locate a published input,
its linked modules, configuration and registered comparison. Record the
comparison regime and effective limits for each new case. A bounded diagnostic
can find a defect while leaving an exhaustive comparison unfinished.

In the PR, link the exact revision and evidence for the affected behavior.
Identify the [owners](.github/CODEOWNERS) for changes to workflows, tool pins,
registries or package dependencies. Release checks and artifact ownership are
in [Production readiness](Documentation/ProductionReadiness.md#release-record).
