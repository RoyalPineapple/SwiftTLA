# Slice 6 (surface): what still comes from the old parser

`ModelSourceCompiler.surface(of:)` now reads only `StructModelSyntax` (the author's syntax), the gate's
`Gate.DeclarationResult`, and the source type resolver. It no longer reads `ModelParser.ParsedSource` or `TLASpec`.

## Moved to the author's syntax or the gate

| Surface fact | Before (old parser) | Now |
|---|---|---|
| `implementationDependencies` | `ParsedSource.reachedLibrarySources`: `checked.libraryBodies` plus the whole source of every linked library reached through `TLASpec.moduleInstances`, or `nil` if a reached module had non-builtin imports or was a `TLAFormalLibrary` | `checked.libraryBodies` (the helpers the gate reached, transitively) plus the shared declarations, as before |
| `constrainedConfigurationFields`, `authoredConfigurationTypes` | `ParsedSource.configurationFields` (`AuthoredStateField.read` through `ParseInput`) | `StructModelSyntax.settings`: an `@In` attribute and the type annotation |
| `invariantLocations` | `ParserSession.invariantLocations`, filled in `registerProperty` for `.invariant` without `previous` | the same rule over `StructModelSyntax.properties` |
| `authoredStruct.sentByHolder` (per method and the list) | `DeclarationLocations.sentByHolder`, filled in `registerAction` | the gate's `Model.Parameter.domain == .sentByHolder`, already in `generatedMachineFacts` |
| `branchLocations` for `@Action` arms | `ParserSession.branchLocations`, filled by `locateArm` from `markingChoice` (`if` arms only) | `Gate.choiceArms(in:of:)`, the gate's `TurnSites` rule that already gives process turns' arms |
| empty-model check (`ModelMacroError.emptyState`) | `TLASpec.variables`, `sourceAlgorithms`, `assumptions` | `StructModelSyntax.state`, `processes`, `properties` with role `.assumption` |
| shared declarations' `fieldTypes` | `ModelParser.ParseInput.fieldTypes` | the fields' annotation or `AuthoredStateField.namedType` of the initial value |

Deleted as dead: `ParsedSource.configurationFields`, `configurationParameters`, `authoredStateFields`, `branchLocations`,
`invariantLocations`, `reachedLibrarySources`, `ParserSession.branchLocations`, `invariantLocations`, the
`invariantLocation` input, and `ModelParser.reachedLibrarySources(of:from:checked:)`.

## Facts only the old parser still knows

1. **Where a lowering diagnostic points.** `DeclarationLocations.offset(for:)` (Sources/Compiler/Frontend/ModelParser.swift) maps a
   `CompilationDiagnostic.path` from `Pipeline.lower` / `typedIR` (`variables.x`, `actions.x`, `processes[i].domain`,
   `invariants.x`, ...) to a source offset. It is filled during the parse (`registerAuthoredFields`, `registerAction`,
   the property registration, process domains, formal dependencies, symmetries). Only IR diagnostics use it, in
   `verifiedModel`'s `catch let diagnostic as CompilationDiagnostic`. It goes when the IR goes; no surface field needs it.
2. **The IR's arm keys.** `ParserSession.locateArm` still numbers `if` arms in `@Action` bodies for
   `AlgorithmStatementModel.when(_, armOffset:)` -> `ActionExpr.authoredGuard` -> `IRExpr.recordingGuard(.authoredArm(n))`.
   No emitter reads `authoredArmOffset`; generated code always yields `NativeBranchYield(arm: nil)`. Dead with the IR.
3. **The TLASpec itself.** `ParsedModel.parsed` / `specification` still feeds `Pipeline.lower`, and
   `CompiledModel.parsedSpecification` still exposes it. Both are the IR's input and stay until the IR consumers move.
4. **`ParseInput` / `effectBinding` / `armLocation`** are inputs to that parse only.

## Not ModelParser, but still the old compiler's type world

`SourceDeclarationTypes.metadata`, `SourceTypeResolver` and `CustomEqualityFinder` (Frontend) feed `authoredRecords`,
`customEqualityTypes`, `authoredConfigurationTypes`, `sourceSetIdentities` and `shadowedSwiftCollections`. They are syntax
readers, but they speak `CompiledValueType` / `AuthoredSwiftType`, because `MacroCompilation` matches them against
`program.variableTypes` / `bindingTypes` / `layout`. They move when slice 4 reads types from the checked model.

Every other `MacroCompilation` field (`api`, `methods`, `processTurnActions`, `turnLocations`, `finishedLocations`,
`inputActions`, `terminalActionName`, `calledOperations`, the collection spellings, the identity fields) is computed from
`IRProgram`, so it belongs to slice 4.

## Behaviour that can change

- The arm location table of a model whose `@Action` bodies branch on a `#oneOf` now also lists `guard`/`else` and
  `switch` `case`/`default` arms (the old parser listed only `if`/`else`). A model with only such arms now has a non-empty
  `authoredBranchLocations`, which turns on branch evidence in `CheckerRun` (`recordsBranches`).
- `implementationDependencies` no longer holds whole linked-library sources, and is never `nil` for a reached formal
  module, so `_swiftTLAGeneratedSwift`'s digest changes and is emitted in a case it was skipped before.
- `sentByHolder` follows the gate's rule (`@In` absent, not `Bool`, not an id, not a `CaseIterable` enum); the old parser
  used `isFiniteDomain` for enums. When the gate has no checked inputs, no parameter is listed as sent by the holder.
