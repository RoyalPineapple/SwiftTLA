# Shared-library client

This SwiftPM package depends on the SwiftTLA products from its enclosing checkout.
`SharedPhaseLibrary` declares one `@TLAShared` enum. `SharedPhasePlugin` links it
through `@TLAModelPlugin`. The client compiles two models with that plugin and
checks each model's initial phase, typed `send`, enabledness and exported TLA+
write. The formal checks use handwritten raw strings from the fixture's
contract. The tests also compile the same authored source without the shared
entry and require a failure.

Run the three tests from an assembled checkout. On macOS, use the guarded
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

- **Missing link in the plugin.** In a scratch checkout, change
  `@TLAModelPlugin(SharedPhase.self)` to `@TLAModelPlugin()` while keeping the
  Swift import and the models. The attached model expansion should diagnose the
  missing link. The existing missing-link test exercises the formal export entry
  point independently.
- **Conflicting short names.** In a scratch checkout, give a second library
  target an exported `@TLAShared` enum also named `SharedPhase`. Keep the case
  names and use different raw strings, such as `OtherReady` and `OtherEngaged`.
  Add both targets as plugin and test dependencies. Link both module-qualified
  metatypes in the plugin and in the `CompiledModel` calls. Qualify the models'
  state type and case references with `SharedPhaseLibrary`, then repeat with the
  links reversed. A supported qualified lookup must preserve `Ready` and
  `Engaged` in both orders. A rejected lookup needs a source diagnostic naming
  the ambiguity. The current short-name registry uses the first entry, so the
  collision remains a control for the library integration.

When adopting `@TLALibrary`, update the library declaration and both link sites
while keeping the model bodies and expected outcomes as the comparison.
