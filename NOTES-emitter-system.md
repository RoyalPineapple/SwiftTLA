# Slice 5: composed-model emitter off the old parse

Files: `Sources/Compiler/Backends/Swift/SwiftBackend+System.swift`, `+SystemQueries`, `+Bound*`,
`Sources/Compiler/Frontend/WiredSystemSyntax.swift`. Base 04703f574.

## Where the old parse reached this slice

The bound files (`SwiftBackend+Bound*.swift`, `+AuthorAnswers`) read only `Gate.Result.Binding`, the checked
`Model` and syntax. They had no IR or TLASpec read. The rest reached the old parse through one value:
`own: MacroCompilation?` (IRProgram + GeneratedSurface) in `SwiftBackend.systemMembers`, and through four
old-parser or DSL names in `WiredSystemSyntax`.

## Moved (commit 0d53c362c)

| Read before | Read now |
|---|---|
| `compiled.surface.authoredStruct.processes` (turn names, `_linkedName`) | `Own.processes`: `checked.processes` in `checked.header.processes` order, as `StructModelSyntax.processMethods` orders them |
| `MacroCompilation.calledOperations` (deleted) | `Own.calledOperations`, from the same checked turns |
| `compiled.insideTurnActions.count` (`_ownerTurnCount`) | turn count of `Own.processes`; `SwiftEmitter.checkedMemberTurns` already throws unless the two agree |
| `compiled.program.behavior.checkDeadlock` (`_ownerChecksDeadlock`) | `Own.checksDeadlock`: an `@Action` in the own layout or a process turn. Same rule as `ModelParser+StructModel` line 209 |
| `compiled.api.variables` (`_ownerFields`) | `Own.stateNames`: `Gate.StoredProperty` in the own layout, not a setting, not a member. Same set as the IR's `.source` variables |
| `compiled.effectsType` (`Output`, `output(_:)`) | `checked.header.output.name + "Requests"` |
| `ModelBehavior` via `Gate.RefinementDeclaration.modelBehavior` (old-parser extension) | `Model.Refinement.Behavior` (same raw values) |
| `ParserSession.singleExpression` | private helper in `WiredSystemSyntax` |
| `ModelSourceCompiler.modelAttribute` | `Gate.modelAttribute` (the former only forwarded) |

Generated text changes only in `_ownerFields`: `_model.first` becomes ``_model.`first` ``.

## WiredSystemSyntax: keep it in Compiler

It is already a binder of syntax onto `Gate.ModelHeader` (roles, handlers, checks, refinements, member roles,
initialization). After this commit it uses no old-parser or IR type. It stays out of GateCore:
- it needs `TemporalSyntax`, `StructModelSyntax.attribute` (Compiler/Frontend), `Gate.EnabledReads`
  (Compiler/Frontend/EnabledReads.swift), `ModelMacroError` and `SourceParseDiagnostic`;
- what it adds is emitter-side: storage spellings, the own-part layout (`memberUsers`, `refuseHiddenSelf`), door
  send sites. The gate plugin and TLA export do not need these facts.
- the gate does not record the own layout, so the file cannot be replaced by gate records now.
When Frontend is deleted, keep this file, `StructModelSyntax.swift` (with `TemporalSyntax`) and `EnabledReads.swift`.
`StructModelSyntax.swift:915` still calls `ParserSession.singleExpression` (slice 6).

## Still on the old parse, and why

All of these must agree with declarations that `SwiftEmitter` (slice 4) or the surface (slice 6) writes for the own
part. Moving one side alone would make the generated code name something the other side does not write.

| Site in SwiftBackend+System.swift | Reads | Needs |
|---|---|---|
| `ownerEnabledness`, `directOwnerSource`, `systemSource` (928), `ownedActionSource` (1481) | `inputActions`, `insideTurnActions`, `api.actions[].swiftIdentifier` | own `Action` enum case names from the checked model, decided once with slice 4 |
| `directOwnerSource` `_ownerInputs` | `program[action].renderedName` (IR catalog's TLA spelling) | the export's action name from the checked model; must match `Model._formalCall` (slice 4) |
| `ownerFairnessSource`, `linkedModelSource` `_requiresOldestFirst` | `program.behavior.fairness` (non-empty, any strong) | one predicate shared with `SwiftEmitter+Machine` line 204, which writes `_ownerConditions` on the same IR test |
| `emitSystemMembers` `ownerQueries` | `nativeEnabledActionIDs` (IR constraints, temporals, fairness, refinements) | the checked `claimDependencies` / `EnabledActions` for every role, shared with `SwiftEmitter(ownerQueries:)` |
| `emitSystemMembers` | `own.isSystemMember` (IR layout) | an IR-shape guard; goes away with the IR |
| `directOwnerSource` | `surface.actionLocations`, `surface.authoredStruct.actions[].sentByHolder`, `surface.actionCases` | slice 6 (surface from StructModelSyntax + DeclarationResult) |
| `hasTurnBindings`, `usesActionAsStepInput`, `returnsValue`, `publicInputs`, `ownerDeclarations`, `ownedInitialDeclarations`, `ownerTurnDeclarations`, `embedded*Declaration` | `SwiftEmitter(model: own)` | slice 4 |
| `SystemQueries.projection` `OwnedState` | `api.variables`, `program.variableTypes` for an unannotated own field | see gap below |

## Gap that needs a decision

`OwnedState` spells each own field's Swift type. An unannotated field (`private(set) var count = 0`) gets its
type only from the IR today. The checked `Model` has the type, but the attached macro often has no checked model
for a holder: `Gate.check` returns `model == nil` when a sibling type (a member declared in another file) is
unresolved (`Gate+Declaration.swift` read, lines 271-282). The old parser types the own layout alone, so it does
not have this limit. Options: the gate records each stored field's type from its own initializer even when the
whole model is unresolved; or `OwnedState` stops spelling types; or holders must annotate own fields. Not decided
here. `GateCore/ProcessLocalCapture.swift` already spells a `ModelType` as Swift (`SwiftProcessType`, private).

## Runtime names in the DSL folder

`SystemFormalNames`, `NoWiredEffects`, `SystemNameMark` (Sources/SwiftTLA/DSL/WiredSystem.swift), `ModelBehavior`,
`TransitionEffectObservation`, `LinkedReturnAddress` and `MemberIDPools` are runtime library names that generated
code and the checker use. They must move out of Sources/SwiftTLA/DSL before it is deleted, not be deleted.

## Risks

- `_ownerChecksDeadlock`: same rule, new source. A process whose checked plan has no turns now gives false; the
  IR also had no action for it, so it gave false too.
- `Own.processes` drops a header process the gate did not resolve; `StructModelSyntax.processMethods` throws for
  it first, so expansion stops before this code runs.
- Not built or tested here (builds are serialized by the lead); each file passes `swiftc -parse` and SwiftLint.
