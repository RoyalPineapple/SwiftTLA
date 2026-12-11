# Build-tool-plugin driver probe

This probe tests Option 2 of `../REPORT.md` on real models. A SwiftPM build-tool plugin is the one driver,
in place of the `@TLAModel` macros. The probe applies it to the German protocol port. It is a separate Swift
package that depends on the SwiftTLA package at the repository root. Nothing in the product depends on it.

```sh
swift build --configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors
.build/out/Products/Debug-linux-x86_64/GermanRun
```

## Targets

| Target | What it is |
|---|---|
| `GenerateModels` | The driver tool. It expands every model file of a target with the public expansion protocols of `SwiftTLAModelExpansion`. These are the same expansion functions that the compiler plugin and `swifttla-generate` run. The macro table is a copy of `MacroExpansionHost.macros`, which has package access. With `--types`, it gives every model the shared declarations, then hoists their expanded form to module level once. It fails if two models expand a shared type differently. |
| `GenerateModelsPlugin` | The build-tool plugin. It runs one command per target over all `*.swifttla` (model) and `*.tlatypes` (shared type) files, and writes one `.swift` per model and `SharedTypes.swift`. |
| `MacroGerman` | The baseline: today's macro route, on the unchanged port files `GermanCMPWithMutex.swift` and `APGermanControl.swift` (symbolic links). |
| `ToolGerman` | The same unchanged files as `.swifttla`, expanded by the plugin. |
| `ToolGermanShared` | `Node`, `CacheState` and `Command` declared once, in `GermanTypes.tlatypes`. Both models are probe copies without their own copies of these types. Every `projecting:` in `APGermanControl` is written `to:` (in `Bind`) or `from:` (in `Map`). |
| `GermanRun` | Runs `APGermanControlChecks.mcGermanControl` and `.singleNode` (refinement of `GermanCMPWithMutex`) on the baseline and on the shared-type build. It then prints whether the cache field has one Swift type in both models. |

## Results (4-CPU Linux container, debug, CI's flags)

- **Plain driver:** `ToolGerman` compiles. Its generated Swift is identical to `swifttla-generate`'s output for
  the same files, except the `file:` strings of source locations. Those strings come from the file name that
  the host passes in.
- **Shared types work in one module.** `ToolGermanShared` compiles with one `Node`, `CacheState` and
  `Command`, and with no `projecting:`. The two models expand the shared types to identical code, and the tool
  checks this.
- **Same check results.** `GermanRun` prints the same results for the baseline and the shared-type build:
  - `MCGermanControl`: search exhausted, `TypeOK`, `Coherence` and `Refinement` HELD.
  - `SingleNode`: a deadlock counterexample with the same 4 actions.
  - `cache field type: _NativeDictionary<Node, CacheState> | identical in both models: true`.
- **One emitter change is needed.** The emitter writes `Model.Node` in the `_SetIdentity` typealiases, so a
  hoisted type is not found. The probe tool rewrites those three names per model. A real driver would tell
  the compiler that the type is top-level.
- **A plugin-driven target needs one ordinary `.swift` file.** Otherwise SwiftPM sees no sources and warns
  `Source files for target ... should be located under ...`. Here that file is `Target.swift`, with
  comments only.

| Build step | Time |
|---|---|
| No-op build | 4.0 s |
| Macro route: one model file touched | 66.9 s |
| Build-tool route: one model file touched (the plugin reruns both models of the target) | 66.2 s |
| Build-tool route: shared types file touched | 46.8 s |
| Build-tool route: an ordinary Swift file in the target touched (no rerun) | 5.2 s |
| The tool alone, debug, 2 models + shared types | 37.8 s |
| Clean cold build of this whole probe (SwiftTLA, swift-syntax, swift-crypto, tool, all targets) | see `../REPORT.md` |
