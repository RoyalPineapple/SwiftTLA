# Shared-library client

This SwiftPM package depends on the SwiftTLA products from its enclosing checkout.
`SharedPhaseLibrary` declares one `@TLAShared` enum. `SharedPhasePlugin` links it
through `@TLAModelPlugin`. The client compiles two models with that plugin and
checks each model's initial phase, typed `send`, enabledness and exported TLA+
write. The formal checks use handwritten raw strings from the fixture's
contract. The tests also check the unregistered-type diagnostic with the
shared entry omitted and the ambiguity diagnostic when two modules link
different declarations with the same Swift name.

The plugin also links `AdmissionPolicy`, an authored `@TLALibrary` in
`SharedPhaseLibrary`. `PolicyGate` invokes that helper from a public action.
The test checks the four Boolean inputs with native `send` and follows the
exported assignment through its named TLA+ instance to the library definition.

Run the five tests from an assembled checkout. On macOS, use the guarded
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

- **Missing link in the plugin.** In a scratch checkout, remove `SharedPhase.self`
  or `AdmissionPolicy.self` from `@TLAModelPlugin` while keeping the Swift import
  and the models. The expansion should diagnose the affected type or call. The
  unregistered-type test exercises the formal export entry point independently.
- **Conflicting short names.** `OtherPhaseLibrary` exports its own `SharedPhase`
  with raw strings `OtherReady` and `OtherEngaged`. The external source compiler
  test links both modules in each order and requires the same diagnostic naming
  both candidates at the `SharedPhase` type. To check the attached macro's
  diagnostic in a scratch checkout, add `OtherPhaseLibrary` as a dependency of
  `SharedPhasePlugin`, import it there and link both module-qualified metatypes
  in `@TLAModelPlugin`. Keep the models unchanged.
