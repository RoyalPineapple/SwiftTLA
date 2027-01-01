# Round 3, slice "types": the Swift emitter's uses of the IR's type layer

Base 332442dab. "Type layer" = `CompiledValueType`/`CompiledVariantType`/`CompiledValue` (SwiftTLA/Values, built by the
IR), `IRProgram.variableTypes`, `.bindingTypes`, `.enums`, `.typeParameters`, `CompiledVariableLayout.authoredSwiftType`,
`IRExpr.resultType`, and the emitter helpers that spell them (`swiftType(_:)`, `bindingType`, `nativeBinderTypes`,
`formalValue(_:type:)`, `formalVisit(_:)`, `formalJSONValue`, `literal`, `ordering`, `NativeTypeDeclarations`). Replacement
per D2: `EmitterType` / the author's written spelling, structure from the checked `Model`.

`Sources/ModelExpansion`: no use (it reaches the IR only through `ModelSourceCompiler.parseForExpansion`, the entry slice).

## A. Bound to lowered expressions (the exprs slice; left alone)

These spell or project the result of an `IRExpr`. They go when the expression goes, not by porting.

- `SwiftEmitter.swift`: nearly all (expression renderer): `projectionSwitch`, `formalValue`, `sharedFormalVisit`,
  `sharedComparator`/`crossOrdering`, `bindingType`, `swiftType`, `nativeSetIdentity`, `nativeDictionaryIdentities`,
  `dictionaryConstructor`, `needsStateProjection`/`storageProjection`/`computedSwiftType`/`authoredStateValue`/
  `nativeStateValue`/`stateValue`, `cachedBinding`, `fieldName`/`authoredFieldStorage`/`fieldRead`/`fieldArgument`/
  `fieldLiteralArgument`, `literal`/`aggregateLiteral`, `projected`, `containsSourceNominal`, `enumRankCases`,
  `ordering`, operator inputs, `nativeSequenceElement*`; `nativeBinderTypes`.
- `SwiftEmitter+Union.swift` (all), `NativeTypeDeclarations.swift` (all), `IRExpr+DictionaryKeyChange.swift`,
  `SwiftLowering.swift:133`, `SwiftEmitter+Boolean.swift:33`.
- `SwiftEmitter+Projection.swift`: `formalValueExpression`, `formalKeys`, `formalVisit(CompiledValueType)`,
  `formalLiteral` (callers: VIEW and lowered values); `formalJSONValue` (selected JSON start, group B5).
- `SwiftEmitter+Refinement.swift:28-118` `refinementConversion` (lowered refinement mappings).
- `SwiftEmitter+Validation.swift:106-171` (lowered `VIEW` expression's result type).
- `SwiftEmitter+Configuration.swift:23-72` `_validateConfiguration` (a setting's `@In` lowered; `nativeConfigurationValue`).
- `SwiftEmitter+Machine.swift`: `initialStateSource`/`initialChoice`/`initialOffer` (1090-1290, lowered starts),
  `initialFailureBindingsSource` (1010), `valueTypeDeclarations`/`structuralIdentityBodies`/`identityIsSourceType`/
  `hasDistinctRecordShapes` (590-960: declare `NativeUnion`/`Record_*`/`_SetIdentity` for expressions), dispatch
  literals and orderings over `program.behavior.actions` (2600-2700), procedure frames (1720-1830).

## B. Type layer outside expressions (this slice)

- B1 `program.typeParameters` (static `let` vs computed `var`): `SwiftEmitter.swift:178`, `+Projection.swift:29`,
  `+Machine.swift:1584,1592`. Same fact as `AuthoredStruct.isGeneric`.
- B2 Process family key spelling: `+ProcessFields.swift:92-95`, `+CheckedProcess.swift:36-37,435-441`,
  `+RefinementStorage.swift:22-87`, `+Held.swift:70-116`. Spelling: the process function's parameter as written.
- B3 Action parameter spellings: `+Machine.swift` `actionDeclarations` (963-969), finite domains (1470-1610),
  `+Machine.swift:1967,2032-2037`, `+ValueStep.swift:177`, `+AuthoredTemporal.swift:55-74,117`. Spelling:
  `AuthoredStruct.Method.parameterTypes`.
- B4 Stored field spellings: `+Machine.swift:1400-1456` (saved/selected starts), `SwiftBackend+SystemQueries.swift:114`,
  `+Validation.swift:227` (state projection for the view check). Spelling: the property's annotation.
- B5 `formalJSONValue`/`selectedInitialDeclarations` (decode a formal JSON start into IR types).
- B6 Hidden-field identity `+Machine.swift:96` (`structuralIdentityMembers` over `variableTypes` of process slots).
- B7 Driver: `MacroCompilation.swift` `authoredRecords`, `customEqualityTypes`, `swiftCollections`/`formalCollections`/
  `zeroBasedCollections` (`collectionSpellings`), `rejectFormalCollisions`, `rejectCustomEquality`,
  `swiftEqualityIsFormal`, `containsSourceNominal`, aliased identity fields (`program.enums.hasAliasedCases`),
  `authoredStorageRecords`; `ModelSourceCompiler.swift:365-387` (fills them); `Pipeline.swift` (runs TypeCheck/
  Specialize, the entry slice). Only the spelling of `swiftType(CompiledValueType)` (group A) reads the collections.

## Progress

- B1 done: `checked.keyParameters.isEmpty` (same fact as the header's key parameters).
- B2 done for spellings: `AuthoredStruct.processFamilyTypes` (the process function's parameter as written) spells every
  family-keyed slot (`processFieldType`, carried refinement positions, linked-family decode). The machine now keys its
  slots by the member type itself, so `processKey` is the bound member, the raw-value rekeying (`storedPositions`,
  `initialControl`) is gone and the three `_authoredPositions` runtime overloads are deleted. A kept local without a lower
  bound starts as `[]` (no IR type read). Procedure stacks/argument slots (`+Held` `keptFields` procedure part,
  `carriedStack`, `procedureSlot`/`procedureStack`) still read IR frame records: they go with the lowered procedures.
  Generated-code change: a family over an enum with a raw type no longer stores `[RawValue: Position]`; its slot is
  `[Member: Position]`, the struct's own map.
- B3 done except the formal argument of a recorded call (`formalValue(name, type:)` in the dispatch, group A) and the
  bound claim parameters in `+AuthoredTemporal` (lowered claim quantifiers, the exprs slice). Finite domains come from
  the checked `ModelType` (`.bool`, payloadless enumeration) spelled with the author's parameter type
  (`Method.parameterModelTypes`, new); `actionDeclarations` no longer declares an `Action` enum from IR types (only a
  model without its own steps reaches it, and it has no inputs).
- B4 done for `_recordedInitial` (restores each field as `stateFieldType(named:).swift` and builds the struct from the
  values as they are, no `authoredStateValue` conversion), the interaction projection (`formalWrite` of the checked
  field), and the owned projection's unannotated field in `SwiftBackend+SystemQueries`. New surface fact
  `AuthoredStruct.stateTypes`.
- Not done: B5 (JSON selected start, needs fixtures), B6 (hidden-field identity via `hasAliasedCases`), B7 (Driver
  checks on IR types; D3/gate), hidden process slots in the state projection (`formalVisit(field.type)` in
  `formalProjectionDeclarations`): their formal keys need a `ModelType` port of `formalKeys`.
