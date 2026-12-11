# Libraries and shared types across files: design report

Lane: `takeover/shared-across-files-design` (from `takeover/train-4`). Probes: this directory (`README.md`).
No product code is changed. Only the probe package was built, plus one timing build of `SwiftTLAPlugin`.
No product tests, seeds or TLC were run.

## The problem

A `@TLAModel` expansion sees only the syntax of its own declaration. It must still type and lower calls into
helper definitions declared elsewhere (`Folds`, `FunctionsModule`, `ZSequences`, the KeyValueStore `Util` and
`ClientCentric`, and authors' own libraries). It must also know the fields and cases of value types that two
models should share, such as the German protocol's `Node` and `CacheState`. Today two routes exist for
libraries:

- `ParserSession.FormalModuleProvider` hard-codes three type names.
- `ModelExpansion.formalModules` is a dictionary that a plugin supplies. Only the ports' `UpstreamModelPlugin`
  supplies one.

Library calls are string-keyed and typed by the caller (`ModuleCall(as: Operation.self, "CC", "r", ...)`,
`FormalCall("InitialState")`). Shared types have no route at all, so each model re-declares them, and refinement
mappings convert with `projecting:`. We need one Swift-native way for both, with the same rules for our
libraries, the ports' libraries and authors' libraries.

## What the probes established

1. **A macro plugin can link a module and read declarations from it while it expands a model.** In the
   `AppModelPlugin` probe, a plugin that depends on module `SharedFormal` reads `Tally._tlaSource`,
   `Node._tlaSource` and `CacheState._tlaSource`, which the library's own macro emitted. It type-checks model
   expressions with that information: library parameter and result types, record fields, enum cases and raw
   values. It reports formal type errors on the author's source (`LinkedTypeError`). Swift's dependency rules
   order the build: library (built for the host), then plugin, then models. This is not new to the
   repository: `UpstreamModelPlugin` already links `UpstreamFormalModules`, and `SwiftTLAPlugin` already links
   `SwiftTLA`, which holds `Folds`, `FunctionsModule` and `ZSequences`.
2. **Without linking, the model macro can only guess.** It can make Swift check a guessed signature
   (`static var _signature_Tally_total: ([Int]) -> Int { Tally.total }`). A wrong guess is rejected by Swift
   (`SignatureOnlyWrong`). A use that pins no type cannot be compiled at all (`SignatureOnlyUnpinned`). So
   Option 1's open problem is answered **no**: Swift can verify a signature, but it cannot supply one to the
   macro.
3. **A plugin cannot link the module it expands** (`CycleModels`: SwiftPM reports a cyclic dependency). A
   library or shared type that a model uses from another file must be in another Swift module. Within one
   file, the model's own helper functions and nested types remain the route.
4. **A shared type removes the conversion.** With one `CacheState` and one `Node`, `Map(\.cache, from:
   state.cache)` type-checks (`RefiningCache.refinement`). `from:` requires the same Swift type, so it fails
   when the types are re-declared. That is why the port uses `projecting:` today.
5. **A build-tool plugin sees everything and can be the one driver.** It sees the target's and its recursive
   dependencies' sources (250+ files in the probe, because macro dependencies count), and it can only add
   files. On the real German models (`BuildToolDriver/`), a plugin that expands `.swifttla` model files
   produces the macro route's code. With `Node`, `CacheState` and `Command` declared once in the same module,
   the refinement check gives the same results as the port. The model files are no longer Swift files to the
   editor.
6. **A macro writes the author's plugin.** The whole plugin file is two lines:
   `@main @TLAModelPlugin(Coherence.self, CacheState.self, Node.self) struct CacheModelsPlugin {}`. The
   attached macro adds the nested model macro type, the linked list, `providingMacros` and the
   `CompilerPlugin` conformance (`GeneratedPlugin` probe). Swift rejects two shorter forms:
   - A freestanding macro cannot make the `@main` type (`macro expansion cannot introduce '@main' type`).
   - A macro cannot write the models module's `macro TLAModel() = #externalMacro(...)` line
     (`macro expansion cannot introduce macro`, `MacroDeclNegative` probe).
   So the author still writes the `.macro` target in `Package.swift`, the `@main struct` line and the
   `#externalMacro` line.

## Options

### Option 1: each library compiles itself, and the model links at run time

- **Works?** Partly. A library macro can emit Swift functions, and the TLA+ export can be assembled at run
  time. But the model's macro cannot type the call. Probe 2: guesses are checked, but they cannot be derived.
  The model's lowering needs the formal type (representation, domains, overloads) at expansion time, not after.
- **Author writes:** `@TLALibrary enum Folds { static func ... }`, and calls `Folds.f(...)`.
- **Export:** the library module, assembled at run time.
- **Pure/byte-identical:** yes.
- **Cost:** low.
- **Breaks:** every call whose type is not pinned by its use.
- **One route?** Only if paired with an annotation scheme (`Folds.f(x) as Int`). That is a second, weaker type
  system beside Swift's.
- **Verdict:** rejected as the typing mechanism. Its good half survives in Design A: the library is authored
  as plain Swift functions, and the generated machine calls those same bodies.

### Option 2: a SwiftPM build-tool plugin as the one driver

Probe: `BuildToolDriver/`. It runs on the real German protocol models and builds with CI's flags.

- **Works?** Yes, on real models, including shared types in the same module.
  - The plugin runs a driver tool over every model file of a target. The tool uses the same public expansion
    protocols as the compiler plugin and `swifttla-generate`.
  - Its output is identical to the macro expansion of the same files, except the `file:` strings in source
    locations, which come from the file name that the host passes in.
  - With `Node`, `CacheState` and `Command` declared once, both German models compile, and every
    `projecting:` becomes `to:`/`from:`.
  - The refinement check gives the same results as the unchanged port. `MCGermanControl`: exhausted,
    `TypeOK`/`Coherence`/`Refinement` HELD. `SingleNode`: the same 4-step deadlock.
- **How the author's file survives.** A plugin cannot stop the Swift compiler from compiling a `.swift` file.
  So model files are named `.swifttla`, which only the plugin reads. Their text stays exactly today's
  authoring syntax: `@TLAModel`, `#spec`, nested types and helpers. My first reading, that models would need a
  new authoring shape, was wrong. A target also needs one ordinary `.swift` file, or SwiftPM sees no sources.
- **What it costs the author.** The model files are not Swift files to the editor. There is no completion, no
  jump to definition, no indexing and no live errors in them. Errors arrive as build-log lines from the tool
  (the tool can print `file:line: error:`, which SwiftPM and Xcode link to the source).
- **Shared types.** The driver gives every model the shared declarations and hoists their expanded form once.
  It also checks that every model expands them to identical code. One compiler change is needed: the emitter
  writes `Model.Node` in its `_SetIdentity` typealiases, so the compiler must be told that a shared type is
  top-level. The probe rewrote those names.
- **Libraries.** Libraries in the same module or in dependency modules work without linking. The plugin
  reads the sources of the target and of all its dependencies (probe `ScannedApp`). No author plugin target,
  no `#externalMacro` line and no separate module are needed.
- **Xcode/Tuist:** the Tuist apps link SwiftPM library products, so a package plugin runs. It needs
  "Trust & Enable", like macros. Models in native Xcode targets need an `XcodeProjectPlugin` conformance.
- **Build cost:** debug, measured. `BuildToolDriver/README.md` has the table.
  - One model file touched: 66.2 s, against 66.9 s for the macro route on the same file. Both run the same
    expansion code, so this is a wash.
  - The plugin reruns every model of the target on any model or shared-type edit. Two models take 37.8 s in
    the tool alone, and a shared-types edit takes 46.8 s.
  - An edit to an ordinary Swift file does not rerun it (5.2 s).
  - A clean cold build of the whole probe (SwiftTLA, swift-syntax, swift-crypto, the tool and three model
    targets) takes COLD_BUILD_TIME.
- **Pure/byte-identical:** yes. It is the same passes, run once over the target.
- **What breaks:**
  - The macros go ("One Way"): `@TLAModel`, `#spec` and the leaf macros stop being Swift macros, and every
    model file in the repository and its users is renamed `.swifttla`.
  - The macro-expansion tests move to the tool.
  - The emitter needs the top-level type change above.
- **One route?** Yes, if it replaces the macros. It is forbidden beside them.
- **Verdict:** viable. It trades editor support in model files for same-module libraries and types, and no
  author plugin. The build time is the same. The owner must make this choice (see the last section).

### Option 3: shared types carry their own shape

- **Works?** Yes, but only with linking. The shape must reach the model's macro at expansion time (to lower
  `CacheState.shared` to `"S"`, type `node.id`, pick representations and enumerate domains). A protocol-typed
  static shape that only generated code reads is too late, for the same reason as Option 1.
- **Precedent:** `ZSequences.Rotation` is already a standalone `@_TLARecordValue` type outside a model.
- **Verdict:** adopted inside Design A. The shared type's macro (a) emits the formal conformance that the
  model macro's `memberAttribute` role adds to nested types today, and (b) carries its declaration syntax. The
  model plugin links the type's module and resolves it with the existing `SourceTypeResolver`.

### Option 4: macro arguments naming a type, `#externalMacro` patterns

- `@TLAModel(uses: Node.self)` gives the macro the token `Node.self` and nothing else (the same fact as
  probe 2).
- `#externalMacro(module:type:)` selects which plugin executable expands the model. That is exactly the lever
  Design A uses: the author's own `macro Model() = #externalMacro(module: "MyModelsPlugin", ...)`, as
  `KVsnap.swift` already does with `ImportedModel`.
- Generic models (train 3: `typeParameters`) can stand in for opaque identity types such as `Node`. They
  cannot stand in for types whose cases the model names (`CacheState.shared`).

### Design A: libraries and shared types enter through the plugin that links them (recommended)

This is Option 1's authoring, Option 3's shape and Option 4's `#externalMacro`, on the existing
`formalModules` mechanism.

- **Works?** Yes. All positive probes build with CI's flags, and the negative probes fail as intended.
- **Author writes:**

  ```swift
  // Module CacheProtocol (any target the models depend on)
  @TLAShared public enum CacheState: String, CaseIterable, Sendable { case invalid = "I", shared = "S", exclusive = "E" }
  @TLAShared public enum Node: String, CaseIterable, Sendable { case n1, n2 }
  @TLALibrary public enum Coherence { public static func exclusiveOwner(_ cache: [Node: CacheState]) -> Node? { ... } }

  // Module CacheModelsPlugin (.macro target that depends on CacheProtocol): the whole file
  @main @TLAModelPlugin(CacheState.self, Node.self, Coherence.self)
  struct CacheModelsPlugin {}

  // Module CacheModels
  @attached(...) macro TLAModel() = #externalMacro(module: "CacheModelsPlugin", type: "CacheModelsPlugin.Model")
  @TLAModel enum GermanControl { struct State { var cache: [Node: CacheState] ... } ... }
  // Refinement: Map(\.cache, from: state.cache)   (no projecting:)
  ```

  Authors with no libraries of their own keep using `SwiftTLAMacros.@TLAModel`, whose plugin links the
  standard libraries.
- **TLA+ export:** as today. The model plugin compiles the library into the model's compiled program as an
  imported module (`CompiledProgram+ImportedDefinitions`). The export writes `EXTENDS`/`INSTANCE`, the
  library's own `.tla` beside the model, and the reached definitions per the reachable-only rule. A shared
  enum exports as its constant set or model values. A shared record exports as a record, exactly as a nested
  type does today, because it is resolved by the same resolver.
- **TLC checks:** the same modules it checks today. Nothing new reaches TLC.
- **Pure/byte-identical:** the carried text is `trimmedDescription` of the declaration: no offsets or trivia.
  The plugin parses the linked declarations once per process in a `static let`, as a pure function of their
  text. The model pass stays `func compile(declaration, linked) -> output`.
- **Build cost:** measured here on a 4-CPU Linux container, debug, with CI's flags.
  - A cold build of today's `SwiftTLAPlugin` (compiler, swift-syntax, swift-crypto) takes 125 s.
  - Relinking it after a one-file change takes 4 s.
  - An author plugin reuses the compiler objects that the package graph already builds for the host. Its
    extra cost is roughly that 4 s relink whenever its linked library changes.
  - When the app is cross-compiled (iOS), the library module is compiled twice: once for the host, for the
    plugin, and once for the target.
  - A library edit relinks every plugin that links it and re-expands every model target behind those plugins.
  - A model-only edit costs the same as today. Probe: about 2–3 s for a model edit, about 5 s for a library edit.
- **What breaks:**
  - `FormalModuleProvider` is deleted.
  - `formalModules: [String: TLASpec]` becomes the typed linked list.
  - `Import(Folds.module)` and string calls (`ModuleCall`, `FormalCall` to library operators) become typed
    calls (`Folds.mapThenFoldSet(...)`).
  - Shared types must move to a module the models import. For the German protocol, that means a new target
    `GermanProtocolTypes` in the ports package.
  - A library's formal errors surface when a model that reaches it is expanded, because the library's own
    macro does not compile it (see the trade-offs).
- **One route?** Yes. A library or shared type enters a model's expansion only by being linked into that
  model's plugin and listed there. That holds for our libraries (`SwiftTLAPlugin`'s list), the ports'
  libraries (`UpstreamModelPlugin`'s list) and authors' libraries (their plugin's list).

## Recommendation: Design A

### Trade-offs the owner accepts with it

- **Different module, not just different file.** Same file means nested helpers and nested types. A
  different file in the same module is not supported with macros, and this is a Swift rule, not ours
  (probe 3). Option 2 lifts it, at the cost of editor support in model files.
- **Two plugin executables in this package.** Types and libraries carry their syntax through macros, so the
  module that holds `Folds`/`FunctionsModule`/`ZSequences` in `@TLALibrary` form is built by a leaf plugin.
  The plugin that provides `@TLAModel` then links that module. Today's `SwiftTLAPlugin` splits into
  `SwiftTLADeclarationPlugin` (`@TLALibrary`, `@TLAShared`, `_TLARecordValue`, `_TLAFiniteEnum`, ...) and
  `SwiftTLAModelPlugin` (`@TLAModel`, `#spec`). Until the standard libraries are migrated to `@TLALibrary`,
  they stay builder values in `SwiftTLA` and need no split.
- **Library errors are reported at the first model that reaches the definition.** A library that calls
  another library cannot be type-checked by its own leaf macro, which links neither. Mitigation: the
  diagnostic names the library definition. A library ships with a small checking model in a test target.
- **An author with a library writes a plugin target.** That is one `.macro` target entry in `Package.swift`,
  a two-line plugin file (`@main @TLAModelPlugin(...) struct ... {}`) and one `#externalMacro` line in the
  models module, plus Xcode's macro trust prompt. The `KVsnap` port already has a hand-written plugin of this
  kind.

### Build plan

Each step is one pull request in its area. Ponytail review and a cleanliness pass on each.

1. **One registry, no hard-coded provider.**
   - Replace `ParserSession.FormalModuleProvider` with entries in `SwiftTLAPlugin`'s
     `ModelExpansion.formalModules`.
   - Keep the `ZSequences` `configuring:` form, keyed by the same entry.
   - Migrate the callers and the tests that name `FormalModuleProvider`.
   - Output must stay byte-identical: run `scripts/local-tlc-compare.sh` on the ZSequences, Functions and
     KVsnap cases.
2. **Typed linked list.**
   - Change `formalModules: [String: TLASpec]` to `static var linked: [any TLALinked.Type]`. Each entry
     carries its Swift name, its source (for `@TLALibrary`/`@TLAShared`) or its `TLASpec` (formal-core
     modules).
   - `UpstreamModelPlugin` and `PortCatalog` read the same list (delete `UpstreamFormalModules.providers` as a
     second copy).
   - Add `@TLAModelPlugin(_ linked: Any.Type...)` in `SwiftTLAModelExpansion`. It is an attached member and
     extension macro on the plugin's `@main` struct, and it writes the nested `ModelExpansion` type,
     `providingMacros` and the `CompilerPlugin` conformance. Rewrite `UpstreamModelPlugin` as
     `@main @TLAModelPlugin(ClientCentric.self, KeyValueStoreUtil.self) struct UpstreamModelPlugin {}`.
     `SwiftTLAPlugin` keeps its hand-written entry point, because it also provides the leaf macros.
3. **`@TLAShared` for structs and enums.**
   - Public macro in `SwiftTLAMacros`. It emits `_tlaSource` plus the conformance code that `_TLARecordValue`
     / `_TLAFiniteEnum` emit today, through the same expansion functions (one route).
   - `SourceTypeMetadata` gains the linked declarations. `SourceTypeResolver` is unchanged.
   - Tests: a hand-written expectation of the exported record/enum. A second model in another module uses
     the same type.
4. **German protocol on shared types.**
   - Move `Node`, `CacheState` and `Command` to one `@TLAShared` module.
   - Turn `projecting:` mappings into `from:` where the types now match. `APGermanData`'s per-field
     projections stay `projecting:`, since `Line.state` is still a different type.
   - Run `scripts/local-tlc-compare.sh` on the three German cases.
5. **`@TLALibrary` for authored libraries.** Depends on the helper-functions lane being merged.
   - The model compiler compiles a linked library's functions with the same pass that compiles a model's
     helper functions, as an imported module.
   - Calls are typed by the library's Swift signature. Closure parameters cover operator parameters
     (`ReduceSeq(op(_, _), ...)`).
   - The generated machine calls the library's Swift bodies.
6. **Migrate libraries, reachable first.**
   - Non-recursive definitions first: most of `Functions` (`Restrict`, `Range`, `Inverse`, `IsInjective`,
     ...), most of `ZSequences` (`ZLen`, `ZIndices`, `ZSeqFromSeq`, ...), and the non-recursive `Util`
     operators (`max`, `min`, `Index`, `SeqToSet`, `Last`, ...).
   - Recursive ones wait for roadmap v2: `Folds.MapThenFoldSet`, `ZSequences.IsLexLeq` (and
     `LexicographicallyPrecedesOrEquals`, which reaches it), and `Util.ReduceSet`. So do definitions that
     reach them: `FoldFunction*`, `SumFunction*`, `Util.ReduceSeq`, and `ClientCentric.effects`.
   - `ClientCentric` also needs instance parameters (`Keys`, `Values` → `INSTANCE ... WITH`). Design this as a
     library value: `ClientCentric(keys:values:)` with instance methods. It exports as a named `INSTANCE`.
   - Delete each builder definition in the same change that migrates its callers. Check the seed table
     (`scripts/seeds.py`) loses no row.
7. **Split the plugin** when the first standard library moves to `@TLALibrary` (step 6). Add an author guide
   section, "A library in its own module", and a fixture package with an author library, plugin and model
   (the probe, made real).

## What the owner must decide

1. **Macros or a build-tool plugin as the one driver.** Both are proven on real models.
   - Design A (macros, recommended) keeps model files as Swift files, with completion, indexing and live
     errors. It requires libraries and shared types in another module, and a small plugin target for authors
     with their own libraries.
   - Option 2 (build-tool plugin) allows any file of the same module, with no author plugin. Model files
     become `.swifttla`, with no Swift editor support, and every model in the repository is renamed.
   - The build time is the same for one edited model.
   - I recommend Design A because authors read and write models in an editor every day. Option 2 is the
     right choice if same-module sharing matters more to the owner than editor support.
2. **Accept an author-written plugin target** for authors with their own libraries. With `@TLAModelPlugin`,
   it is a `Package.swift` entry, a two-line file and one `#externalMacro` line. The alternative is to
   restrict cross-module libraries to ones SwiftTLA ships.
3. **Builder-form (`TLASpec`) libraries.** Option (a): they remain a supported linked form permanently, for
   imported TLA+ modules in the formal core (AGENTS allows formal core for imported modules). Option (b): they
   are transitional until every standard and port library is `@TLALibrary`. This report recommends (a) for
   imported upstream modules only, and (b) for `Folds`/`Functions`/`ZSequences`.
4. **Where library formal errors are reported.** Option (a): at the first model that reaches the definition,
   as recommended. Option (b): an extra checking model per library, required by convention or by a lint.
5. **The plugin split** (`SwiftTLADeclarationPlugin` + `SwiftTLAModelPlugin`) when the standard libraries
   move to `@TLALibrary`.
