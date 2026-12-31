# Slice 4 (emitter-machine): what the machine emitter reads, and from where

Base 04703f574. Files: `SwiftEmitter.swift`, `SwiftEmitter+Machine.swift`, `+Held`, `+Projection`, `+Union`, `+ValueStep`,
`+Configuration`, `NativeTypeDeclarations.swift`. Nothing here was built or run (the brief forbids builds); every port
below was checked by reading both producers. The lead's build and a diff of the generated `SwiftTLABindings.swift`
files are the evidence still owed.

## The bridge

- `GeneratedSurface.checked` is `Gate.DeclarationResult.model`, set in `ModelSourceCompiler.surface` (one line,
  outside this slice).
- `MacroCompilation.checked: SwiftTLACheckedModel.Model` is required. `MacroCompilation.init` throws
  `unsupportedAuthoredStep` when the gate read no model. For the own part of a model with members it is the whole
  model's checked model (`own.checked`).
- `SwiftEmitter+CheckedModel.swift` holds every read that has moved: `checked`, `checkedSettings`, `hasSettings`,
  `checkedStateField(named:)`, `checksDeadlock`. The next ports add to this file.

## Ported

| Emitter read (before) | Now | Why it is the same fact |
|---|---|---|
| `program.layout.parameters.isEmpty` (Machine: 6 sites incl. `_memberFairness`, own-part fairness; Configuration: 4 sites) | `hasSettings` = `!checked.settings.isEmpty` | IR parameters are `ParserSession.configurationFields` = `StructModelSyntax.settings` = members with `Gate.Storage == .setting`. The gate appends a `Model.Setting` for exactly those members (`ModelReader` `.setting` case). See the gap on supplied roles. |
| `program.behavior.checkDeadlock` (Machine `checksDeadlock`) | `!checked.actions.isEmpty` | The parser sets it false only when `StructModelSyntax.actions` is empty (`ModelParser+StructModel.swift:209`); that list is the `@Action` methods plus process turns, which are the checked model's actions for a model without members. `machineBody` is never emitted for an own part (`emitMembers` refuses `directOwner`). |
| State `displayNames`: `layout.variables[id].displayLabel ?? declaration.name` | `field.name.displayLabel ?? field.name.unescapedSwift` of the `.state` field with that Swift name | Both come from `@TLAName(label:)` on the stored property (`AuthoredStateField.read`, `Gate.spellings(acceptsLabel: true)`); `sourceIdentifierName` and `unescapedSwift` both drop backticks. |

## Not ported, with the reason

| Emitter read | Checked model | Gap / decision needed |
|---|---|---|
| `program.layout.variables` (order, hidden slots `pc`, procedure stack, process locals, `_swiftTLA_effects`) | `fields` with `Field.Storage` `.state/.position/.carried/.effects` | Generated names are `_value_<name>_<VariableID>` and `_storedControl<VariableID>`: the IR ordinal is in the generated text. Pairing a `FieldID` with a `VariableID` today is by name (`processSlots` in `+CheckedProcess` already does it). Moving the keys to `FieldID` renames every generated slot; that is a generated-output change to make in one step with a bindings diff, not read by read. |
| `layout.variables[...].formalName`, `binderNames[parameter]` (`fieldIdentities` formal names, Configuration formal names) | `Name.tla` is only the author's `@TLAName` | The IR renames formal names (`DeclTable.resolveVariableNames`, `Lowerer.bindings`: TLA keywords, `Init/Next/Spec`, collisions, `tlaDeclarationStem`). The checked model leaves "choosing the exported identifier" to the writer. These names must come from `TLAExport`'s naming (`Sources/TLAExport/Module/Names.swift`) so that the machine and the exported module agree. Decision: expose TLAExport's chosen names to the emitter. |
| `program.variableTypes`, `bindingTypes` (Swift spelling of each field/setting/binder via `swiftType(CompiledValueType)`) | `ModelType` on fields, settings, locals | The emitter's whole type layer is keyed by `CompiledValueType`: `NativeTypeDeclarations` names generated finite/union/record types from all IR types and literal values, chooses `_NativeSet<_SetIdentity n>`, `ZeroBasedSequence`, Swift vs formal collections, `Pair/Triple`, `_ModelValue`, `_ControlLocation`. `ModelType` lacks: the author's Swift spelling (`AuthoredSwiftType`: `Set` vs `FormalSet`, `ZeroBasedSequence`, `Dictionary` vs `TotalMap` storage), qualified nested record names, NoneEncodedOptionalElement as `named("X?")`, the MemberID parameter encoding. Smallest bridge: a `ModelType -> CompiledValueType` function in this directory (the Frontend's `CompiledValueType.checkedStorage` covers only scalars and plain collections), verified against `variableTypes` on every corpus model before any read switches. Without a build I could not verify it, so no type read moved. |
| `program.layout.parameters` binder lookups (`SwiftEmitter.swift` 934, 1525, 1555) and `parameterDomains` (Configuration `@In` membership, `NativeTypeDeclarations`) | `Setting.domain` | Expression emission: slices 1-3. The domain test should call the author's domain function (`StructModelSyntax.domainFunctions`), not lower `Setting.domain`. |
| Configuration field names/types/display labels (`reference.name`, `reference.displayLabel`, `bindingTypes[binder]`) | `Setting.name`, `.type`, `name.displayLabel` | Names and labels map one to one; the types need the type bridge above, and the struct is emitted per binder, so it moves with the types. |
| `program.layout.controlLocations`, `_ControlLocation` enum, `turnLocations`, `finishedLocations` | `Process.positions` (`ModelType.Enumeration`), `steps`, `finished` | The IR has one shared location enum (`location<n>`, one terminal for all processes); the checked model has one `Position` enum per process. Moving changes generated code (`_value_pc_23: _ControlLocation`) and is the process slice's design (slice 2): the machine should store the author's `Position`. |
| `program.enums.cases/variants/domains/hasAliasedCases/finiteMembers` (`+Projection`, `+Union`, `SwiftEmitter`, `NativeTypeDeclarations`) | `ModelType.Enumeration` (cases, payload fields, `encoding`, `isUnion`, `usesStringNil`), `RecordUnion` | Keyed by `CompiledValueType.named(name)` and `CompiledValue` members; follows the type bridge. `hasAliasedCases` (two Swift cases with one formal value) has no checked counterpart yet: derive it from `Case.text`/`rawValue` duplicates. |
| `program.typeParameters` (static `let` vs `var` for generic models) | `keyParameters` | Same fact; left because `program.typeParameters` also drives `.parameter` types in the type layer. Trivial to move with it. |
| `program.layout.properties` (`propertyCases`), `stateProperties` | `claims`, `temporals` | Claims are slice 3. |
| `program.behavior.*` (actions, fairness, invariants, initializations, enabledActionDependencies) | `actions`, `fairnessGroups`, `claims`, `fields[].start`, `EnabledActions` | Slices 2-3 (step and claim emission). |

## Gaps found

1. **Model may be nil in the macro path.** `Gate.check` (declaration-only) returns `model == nil` when the read has only
   `.unresolved` refusals (a type declared in a sibling file); `diagnostics` stays empty, so expansion goes on through
   the old parser. With this change such an expansion now throws at `MacroCompilation.init`. If the lead's build shows
   it, the decision is either to refuse there (the plugin binding supplies the checked model) or to make the gate
   resolve those names. This is the main behaviour risk of the bridge.
2. **Supplied roles.** For a holder generic over a member model (`header.modelParameters`), the gate adds that
   member's settings to the holder's `settings` (`role.setting`); the own part's IR parameters do not have them. The
   checked model has no typed mark for "setting supplied to a member"; it needs one (e.g. `Setting.member: FieldID?`)
   before an own part can read `settings` exactly. Today such a holder would get a `Configuration` its IR lacked.
3. **checkDeadlock for the own part** (`SwiftBackend+System.swift:751`, slice 5): `!checked.actions.isEmpty` is not
   the same there, because the holder's checked actions include its members' operations. Slice 5 needs the own part's
   own actions (`Gate.DeclarationResult.authoredInputs` + own `turnActions`).
4. **Tests that build `MacroCompilation(program:surface:)` from hand-made IR** now throw at init (no checked model):
   `CandidateTraversalTests`, `ParameterResolutionTests`, `TypedActionParameterTests`, `SwiftRecordTypeTests`,
   `OneStepBodyTests`, `LinkedProcessWitnessExpansionTests`, `NativeCodeGenerationTests`. Slice 7 deletes or rewrites
   them.

## Where I stopped

Bridge in place; settings emptiness, deadlock checking and state display labels read the checked model. Everything
keyed by `VariableID`, `BinderID` or `CompiledValueType` still reads the IR, for the reasons above. Next step, in
order: (a) the `ModelType -> CompiledValueType` bridge, verified by comparing with `variableTypes`/`bindingTypes` over
the corpus in one build; (b) Configuration and state field types through it; (c) formal names from TLAExport;
(d) `FieldID`-keyed slot names with one bindings diff.
