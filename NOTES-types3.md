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

(filled as each group lands)
