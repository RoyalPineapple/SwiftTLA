# Shared-library client

The test target uses `@TLAModel` from `SwiftTLAMacros` and applies the
`SwiftTLAGate` build plugin. Its two direct library dependencies both declare
a `@TLAShared` enum named `SharedPhase`. Each model imports only
`SharedPhaseLibrary`. The client checks the initial phases, typed `send`,
enabledness and the raw strings assigned by the exported actions.

`PolicyGate` calls `AdmissionPolicy.permits` from the same library. The client
exercises all four Boolean inputs with native `send`. The export test follows
the assignment through its named TLA+ operator to the library definition.

Run the tests from an assembled checkout. On macOS, use the guarded
package test route from the fixture directory.

```sh
cd Tests/Fixtures/SharedLibraryClient
../../../scripts/local-validation.sh xcode-test SharedLibraryClientTests
```

In a disposable Linux container, run from the assembled repository root.

```sh
swift test --package-path Tests/Fixtures/SharedLibraryClient \
  --configuration debug --disable-automatic-resolution \
  -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors \
  --filter SharedLibraryClientTests
```

## Library and name-resolution controls

`SharedLibraryClientExportTests` checks the model files with both libraries
available. Omitting `SharedPhase` from the imported library must diagnose
both phase owners even though the other dependency defines that name.
Importing both libraries in either order must name both candidates in the
ambiguity diagnostic. `PolicyGate` must still compile in both cases.
Omitting `AdmissionPolicy` must diagnose its use in `PolicyGate` while both
phase owners compile. Changing the supplied policy expression must change
its exported definition.
