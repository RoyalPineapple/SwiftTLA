# Shared-across-files probes

Throwaway probes for the design of libraries and shared types that live outside a model's file.
They are a separate Swift package that depends only on swift-syntax. They are not part of the product
build, and no product code depends on them. See `REPORT.md` for the design they support.

Build (Linux container, with CI's flags):

```sh
swift build --configuration debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors
.build/out/Products/Debug-linux-x86_64/App            # or .build/debug/App with the native build system
.build/out/Products/Debug-linux-x86_64/SignatureOnly
.build/out/Products/Debug-linux-x86_64/ScannedApp
```

Each negative probe must fail to compile. Build it on request only:

```sh
PROBE_NEGATIVE=1 swift build --target SignatureOnlyWrong      # wrong guessed signature
PROBE_NEGATIVE=1 swift build --target SignatureOnlyUnpinned   # use does not pin the type
PROBE_NEGATIVE=1 swift build --target LinkedTypeError         # model macro reports library/type errors
PROBE_NEGATIVE=1 swift build --target MacroDeclNegative       # a macro cannot write a macro declaration
PROBE_CYCLE=1    swift build --target CycleModels             # plugin cannot link its own models' module
PROBE_OVERLAP=1  swift build --target OverlapPlugin           # two targets cannot share a source folder
```

## Targets and what each proves

| Target | Stands in for | Proves |
|---|---|---|
| `ProbeMacros` | `SwiftTLAPlugin` (leaf macros) | `@TLALibrary` / `@TLAShared` can make a declaration carry its own syntax as a `static let _tlaSource: String`, built from the declaration alone. |
| `ProbeKit` | `SwiftTLA` + `SwiftTLAMacros` | Macro declarations and the `TLALibraryDeclaration` / `TLASharedType` protocols. `Map(_:from:)` has the same-type signature as `GeneratedModelComposition.swift`. |
| `SharedFormal` | an author's library module | A library `Tally` (plain `static func`s) and two shared types, `CacheState` and `Node`, declared once in their own Swift module. |
| `AppModelPlugin` | a model plugin that links libraries | **Design A works.** A macro plugin that depends on `SharedFormal` reads `Tally._tlaSource`, `CacheState._tlaSource` and `Node._tlaSource` while it expands a model. Swift's dependency rules build `SharedFormal` (for the host) before the plugin, and the plugin before the models. |
| `App` | models that use the library and the shared types | The model macro type-checks `Tally.total(state.items)` (a `[Int]` parameter and an `Int` result), `state.owner.id` (`Int`, a field of a record declared in another module) and `CacheState.shared` (a case with raw value `"S"`). It derives this from the linked declarations, not from guesses. It exports the model module with `EXTENDS Tally` and a separate `Tally` module that holds only the reached definitions (`unused` is left out). The checker table calls the authored Swift bodies, which call `Tally.total` directly: one body. `RefiningCache.refinement` maps `\.cache` and `\.line` with **`from:`**. Swift accepts this only because both models use the one shared `CacheState` and `Node`. |
| `SignatureOnly` | Option 1 without linking | A model macro that cannot see the library can guess `([Int]) -> Int` from the use (`<= state.limit`). It can then emit `static var _signature_Tally_total: ([Int]) -> Int { Tally.total }`, so that Swift checks the guess. |
| `SignatureOnlyWrong` (negative) | Option 1, wrong guess | `Tally.mean` returns `Double`. The blind guess `-> Int` is rejected by Swift: `cannot convert ... '([Int]) -> Double' to return type '([Int]) -> Int'`. Swift checks the guess, but the macro has no means to get it right. |
| `SignatureOnlyUnpinned` (negative) | Option 1, unconstrained use | `Tally.total(a) == Tally.total(b)` pins nothing. The macro must stop: `cannot infer the signature of Tally.total: the use does not pin its types`. |
| `LinkedTypeError` (negative) | Design A diagnostics | With the library linked, the model macro itself reports `Tally.total expects [Int] for 'items', got Int` and `Node has no field 'name'` at the author's source position, before Swift sees generated code. |
| `CycleModels` (negative) | a library in the model's own module | SwiftPM rejects `CycleModels -> CyclePlugin -> CycleModels`. A plugin cannot link the module whose models it expands, so in Design A a library or a shared type lives in a different module from the models that use it. |
| `ProbeExpansion` + `GeneratedPlugin` + `GeneratedPluginApp` | an author's plugin written by a macro | An author's plugin can be 2 lines: `@main @TLAModelPlugin(Tally.self, CacheState.self, Node.self) struct CacheModelsPlugin {}`. The attached macro adds the nested model macro type, `providingMacros` and the `CompilerPlugin` conformance. The model code in `ProbeExpansion` is shared, and the plugin only supplies the list. A first attempt with a freestanding macro failed: `macro expansion cannot introduce '@main' type`. So the author must write `@main struct` themselves. |
| `OneFileLibrary` + `OneFilePlugin` + `OneFileApp` | the library and its plugin in one authored file | It works. `Inventory.swift` holds the `@TLALibrary` enum and, under `#if TLA_MODEL_PLUGIN`, the `@main @TLAModelPlugin(Inventory.self)` struct. The library target compiles it for the app. The `.macro` target compiles the same file through a symbolic link, with `TLA_MODEL_PLUGIN` defined. Two targets in `Package.swift` are still needed. |
| `OverlapPlugin` (negative) | one file without the link | SwiftPM rejects two targets that name the same folder: `target 'OverlapPlugin' has overlapping sources`. |
| `MacroDeclNegative` (negative) | the model module's macro declaration | A macro cannot write `macro TLAModel() = #externalMacro(...)`: `macro expansion cannot introduce macro`. The model module keeps that one line, written by hand. |
| `SourceScanPlugin` + `SourceScanTool` + `ScannedApp` | Option 2 (build-tool plugin) | A build-tool plugin sees every Swift file of its target and of all recursive dependencies (here 250+ files, including swift-syntax, because macro dependencies count), and can add generated files. It cannot remove or rewrite the author's files, add attributes to their members, or add stored members. It reruns whenever any of those inputs changes. |

## Measured here (4-CPU Linux container, debug)

- Probe package, no-op rebuild: about 4 s. Model-only edit: about 2–3 s. Library edit: about 5 s.
  A library edit rebuilds the library, relinks every plugin that links it, re-expands every target that uses
  those plugins, and reruns the build-tool plugin.
- The real `SwiftTLAPlugin`: 125 s for a cold build and 4 s to relink after a one-file change. In Design A,
  each author plugin pays that relink whenever a library it links changes.
