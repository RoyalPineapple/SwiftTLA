# Slice "entry" (round 3): what the macro and the plugin still take from the old parse

Entry points:

- `@TLAModel` (Sources/ModelExpansion/ModelExpansion.swift, `compiledMembers`) calls
  `ModelSourceCompiler.parseForExpansion` (Sources/Compiler/Driver/ModelSourceCompiler.swift).
- `swifttla-export` (the SwiftTLAGate plugin's tool) reaches the same function through
  `MacroExpansionHost.importedMembers` -> `ModelMacro.Expansion.emitMembers(targetBinding: true)` -> `compiledMembers`,
  for each model the attached macro cannot read alone (`Gate.DeclarationResult.needsTargetNames`).
  Its other outputs (`.tla`, `.cfg`, `names.json`, reductions, `SwiftBackend.machineBindings`) already read only
  `Gate.Result`.
- `CompiledModel` (same file) calls `verifiedModel` directly.

`parseForExpansion` returns three things:

| Output | Source today | Old parse needed? |
|---|---|---|
| `authored: StructModelSyntax` | `StructModelSyntax.read(_, checked:, holder:)` | No: author's syntax + gate |
| `declarations: [DeclSyntax]` | `StructModelSyntax.generatedDeclarations(targetBinding:)` (Configuration, Action, Services, outputs, process positions, continuation turns) | No |
| `model: MacroCompilation` | `ModelParser.parse` -> `TLASpec` -> `Pipeline.lower` -> `Pipeline.typedIR` -> `IRProgram`, plus `GeneratedSurface` | Yes, `program` only |

So the old parse reaches the macro only through `MacroCompilation.program` (and what `MacroCompilation.init`
derives from it). `ParsedModel.parsed` / `specification` feed nothing else but `CompiledModel.parsedSpecification`
and `CompiledModel.specification` (tests) and `DeclarationLocations.offset(for:)` (placing an IR diagnostic).

Legend: **exprs** = goes with the emitter's IR expressions (dsl3-exprs); **types** = goes with the IR type layer
(dsl3-types); **gate** = can come from the gate now; **done** = routed in this slice.

## `GeneratedSurface` (Sources/Compiler/Driver/MacroCompilation.swift)

Computed once in `ModelSourceCompiler.surface(of:)`, from `StructModelSyntax`, `Gate.DeclarationResult` and the
Frontend's source type resolver. No field reads `IRProgram` or `TLASpec`.

| Field | From | Status |
|---|---|---|
| `typeName`, `namespace`, `actionCases`, `actionLocations`, `invariantLocations`, `refinementGetters`, `effectsType`, `authoredHeader` (`SpecTypeHeader` from `StructModelSyntax.header`), `authoredStruct` (`generatedMachineFacts`), `constrainedConfigurationFields` | `StructModelSyntax` | already off the parse |
| `checked`, `implementationDependencies` (`libraryBodies` + shared decls), `branchLocations`, `assertionLocations`, `actionAssertions`, `emitsValueStep`, `isParameterlessRefinementTarget`, `inPlaceSteps`/`pickingSteps`/`choosingInputs`/`stillSteps`/`writtenFields`/`sentByHolder` | `Gate.DeclarationResult` | already off the parse |
| `isOwnPart`, `ownedMembers`, `memberSteps`, `memberActions`, `targetBinding` | `WiredSystemSyntax.System.Own` / caller | already off the parse |
| `authoredRecords`, `customEqualityTypes`, `authoredConfigurationTypes`, `sourceSetIdentities`, `shadowedSwiftCollections`, `sharedTypeNames` | `SourceDeclarationTypes.metadata` + `SourceTypeResolver` + `CustomEqualityFinder` (Frontend), keyed by `CompiledValueType` / `AuthoredSwiftType` | **types**: only `MacroCompilation`'s matching against `program.variableTypes`/`bindingTypes` and the emitter's type spellings read them; per D2 they become the author's type syntax + checked `ModelType` |

## `MacroCompilation` (same file)

| Member | Built from | Consumers | Status |
|---|---|---|---|
| `program: IRProgram` | the parse | emitter everywhere (`SwiftEmitter*.swift`), `CompiledModel.program`/`validatedIdentity` | **exprs** + **types** |
| `api: GeneratedMachineAPI` | `program.layout`, `program.behavior.actions`, `surface.actionCases` | emitter: State fields, Action cases, `answerMembers`, `authoredState*` | **types** (layout and binding types). Gate form: `checked.fields` (storage `.state`) + `checked.actions` + `FormalNames` |
| `methods`, `inputActions`, `processTurnActions`, `insideTurnActions`, `terminalActionName` | IR actions (`.authoredTurn`, `isTermination`) matched to `surface.authoredStruct.processes` (gate plans) | emitter dispatch; `singleLinkedMembers` (`insideTurnActions[i].swiftIdentifier`); `generatedAttribute` (`terminalActionName`) | **types** (they key by `ActionID`). Gate form: process turns = `checked.processes[i].plan.turns` in order; inputs = `checked.actions` not in any process's `steps`; the terminal action is the machine's own (`_swiftTLATerminating`) whenever the model has a process |
| `swiftCollections`, `formalCollections`, `zeroBasedCollections`, `rejectCustomEquality`, `rejectFormalCollisions`, `containsSourceNominal` | `program.variableTypes`/`bindingTypes`/`enums` + surface type maps | emitter type spellings | **types** |
| `requireAuthoredSteps` | `program.layout.variables` vs `authoredStruct` | validation only | **types**; the gate already refuses what it guards (a field not stored on the struct) |
| `nativeEnabledActionIDs` | `program.behavior` lowered queries, temporal predicates, refinements, fairness | emitter `_enabled` tables | **exprs** (lowered `enabledActions`). Gate form: `Gate.EnabledReads` / `authoredStruct.reads` + `constraintInputs`/`transitionInputs` |
| `requiresOldestFirst` | `program.behavior.fairness.isStrong` | system scheduling (`_requiresOldestFirst`) | **done**: an action, process, `@Fairness` group or the model's own fairness is `.strong`/`.strongEach` in `checked` |
| `carriedFields`, `carriesStorage`, `projectsState` | `program.layout.variables` (non-`.source` origin) | `authoringMembers` (`modelInitializers`), emitter refinement storage | **types** (D5). Not equivalent to the gate today: the lowering stores no `pc` for a control-free loop (`AlgorithmLowering.needsProgramCounter`), the gate always has a `position` field. Changes with D5's author `Position` storage |
| `hasMachine` | `program.layout.variables`, `program.behavior.actions`, `effectsType` | `emitMembers`, `authoringMembers`, `singleLinkedMembers` | **done**: `checked.fields`/`checked.actions` (`Gate.NativeStorage.hasMachine`'s rule); effects keep an `.effects` field |
| `isSystemMember` | `program.layout.variables` vs `api` | `singleLinkedMembers`, emitter | **done**: `namespace`. The old test (every lowered variable is a State field, the outputs or a process slot) holds for every checked field kind; a first gate form that refused member storage broke the own part of `ArrivalReview` |
| `authoredStateIdentityFields`, `authoredConfigurationIdentityFields`, `authoredActionIdentityPayloads` | `program.enums.hasAliasedCases` over IR types | `generatedAttribute` (`@_TLAActionPayloads`, `@_TLAConfiguration`), State macro | **types**. Gate form: a `ModelType.enumeration` whose cases alias |
| `formalName(of:)` (`MacroCompilation+FormalNames.swift`) | `program.layout` matched to `checked` + `FormalNames` | emitter | **types** |
| `checked`, `formalNames` | gate, `FormalNames(checked)` | emitter | already gate |
| `identity` (new; was `program.identity`, the digest of the canonical `TLASpec` encoding) | SHA-256 of the checked `Model`'s sorted-key JSON, the encoding the plugin's comparison artifact already digests | `_compilationIdentity`, `_configurationIdentity`, `CompiledModel.validatedIdentity` | **done**. Every consumer compares it with the generated value of the same build, so the value itself may change |

## Inside `verifiedModel`

- `ModelMacroError.emptyState`, typed throws, wired-system refusal, `bodyErrors`, `unreadModel`: syntax + gate.
- `Pipeline.lower` / `Pipeline.typedIR` `CompilationDiagnostic`s, placed with `DeclarationLocations.offset(for:)`: the
  only checks the old parse still makes. D3 moved the DSL-only rules into the gate; anything else these refuse that the
  gate accepts is a gate gap to find when the IR goes (the old-DSL tests in TESTS-old-dsl.md list them).

## The plugin's continuation turns (this slice)

Before: `compiledMembers(targetBinding: true)` re-ran the gate on the declaration alone (`attachedCheck`) and, when that
read had no process plan, kept the continuation turns (the gate's implicit steps between a process's awaits) in the
plugin's extension, where the author's private state is out of reach.

Measured with the gate on each EngineModels file read alone: every process was planned except `LassoSearch` and
`TemporalJudge`. Both stopped in `ModelReader` at `checkMutations` (`return nil`): a mutating helper reads a field whose
type (`Fairness`, `TemporalGraph`, `StateSet`, ...) another file declares, so the read ended before the processes. The
whole-module read gives no imported EngineModels model any implicit step, so no generated code changes.

Now:
- `ModelReader`: read alone (`declarationOnly`), a mutating helper that stops at another file's names is a refusal like
  any other (the model stays unread, `needsTargetNames` stays true) but the read goes on to plan the processes.
  Both models now plan (`planned=1`).
- `compiledMembers`: `attachedCheck` and the `lexical` test are deleted. The plugin's extension always drops the gate's
  implicit steps; the model's own file declares them through `StructModelSyntax.continuationMethods`.
- A model whose process the gate still cannot plan alone, with continuation turns, now fails to compile at the call in
  the plugin's extension (missing method) instead of getting a copy there. No EngineModels model hits this (built here);
  the remaining early returns in `ModelReader` before `readProcess` are the places to open if one does.

## Still from the old parse after this slice

Only `MacroCompilation.program` and what is derived from it above (all **exprs** or **types**), and
nothing else: `CompiledModel.parsedSpecification` and `specification` had no users and are deleted. Once those slices land, `parseForExpansion`
can drop `parsed`, `ModelParser.ParseInput`, `effectBinding`, `armLocation` and the `Pipeline` calls.

## What still needs the old parse after round 3, and which slice removes it

- **types**: `api` (`GeneratedMachineAPI` from `program.layout`), `methods`/`inputActions`/`processTurnActions`/
  `terminalActionName` (keyed by IR `ActionID`), `formalName(of:)`, the collection spellings and the equality checks,
  the aliased-identity fields, `carriesStorage`/`projectsState` (with D5's `Position` storage), the surface's
  `authoredRecords`/`customEqualityTypes`/`authoredConfigurationTypes`/`sourceSetIdentities` (Frontend type resolver).
- **exprs**: `nativeEnabledActionIDs`, `program.behavior.fairnessProfiles`/`fairness`, invariants, temporal
  properties, refinements, views, starts.
- **Then the entry** (one commit once both merge): `MacroCompilation(program:surface:)` loses `program`;
  `verifiedModel` stops calling `ModelParser.parse`, `Pipeline.lower`, `Pipeline.typedIR`; `ParsedModel.parsed`,
  `ParseInput`, `effectBinding`, `armLocation`, `DeclarationLocations.offset(for:)` and `CompiledModel.program` go.
  Lowering's `CompilationDiagnostic`s go with them: any model they refuse that the gate accepts is a gate gap.
