# D2: the emitter's type layer, from `CompiledValueType` to the checked `ModelType` and the author's spelling

Base c016fe14c. Nothing here was built (the brief forbids builds); each port was checked by reading both producers and the
library calls it emits. The lead's build and a diff of the generated `SwiftTLABindings.swift` are the evidence still owed.

## Design: `EmitterType` (Sources/Compiler/Backends/Swift/EmitterType.swift)

- `EmitterType(model: ModelType, swift: String)`: structure from the gate, spelling from the author's syntax. With no
  authored spelling, `EmitterType.spelling(of:)` writes Swift's and SwiftTLA's own types (`Set`, `[K: V]`, `String`,
  `SwiftTLA.Pair<…>`, `SwiftTLA.MemberID<M>`, records and enums by name).
- **No qualification is needed.** Every declaration the emitter writes is a member of the model (the plugin's bindings
  file is `extension Model { … }` blocks), so the author's spelling means there what it means in the struct. The IR
  qualified nested records (`Model.Point`) only because it declared file-shaped helper types (`Record_…`, `Tuple0`,
  `NativeUnion0`) that referenced them. Those types exist only for lowered expressions (below). Cross-model reads
  (a holder naming a member's types) are slice 5's.
- **The formal writer needs no spelling at all.** `formalWrite(ModelType)` returns a closure literal
  `{ value, out in … }` that walks the author's value into a `_NativeProjectionSink`: `boolean`, `integer`, `members`
  (set, range), `sequence` (array), `integerFunction` (`[Int: V]`, `ZeroBasedSequence`, `FormalDictionary<Int, V>`),
  `tuple` (Pair…Quintuple), `record` (authored struct, fields by name, layout shared as today). Everything else writes
  the formal value its own type gives, `out.projected(value.tlaValue)`: enums (the `EnumValueMacro` conformance, as the
  IR path already did for enums with payloads and as `ModelExpansion` does for held fields), optionals (as the IR did),
  strings (`String.tlaValue` is `canonicalSource`, the same NFC as `_nativeSwiftString`; `FormalString` keeps its exact
  spelling), functions on other keys, `TotalMap` (not a `Sequence`), keys and member ids. Swift infers every nested
  closure parameter from the collection walked, so `Set` vs `FormalSet`, `Dictionary` vs `TotalMap` storage, and
  `String` vs `FormalString` need no spelling there. The only sink is `_NativeProjectionCollector`, which builds the
  same `TLAValue` either way.
- **Author spellings in the surface.** `GeneratedSurface.AuthoredStruct.Method.parameterTypes` (each `@Action`
  parameter's written type, set in `StructModelSyntax.generatedMachineFacts`). Still to add when their reads move:
  state and setting annotations (`Gate.StoredProperty.binding.typeAnnotation`, already read by the system emitter's
  `boundConfiguration`), kept locals (`ProcessReader` `Kept.typeSyntax`, `SwiftProcessType`) for D5.

## Ported (this branch)

| Read (before) | Now | Generated code change |
|---|---|---|
| State projection walk, authored stored properties: `formalVisit(program.variableTypes[id])` after `nativeStateValue` (a checked conversion to the IR's Swift type when the author's type differed) | `formalWrite(checkedStateField(named:).type)` on `snapshot.<property>` / `model.<property>` | `try sink.field(token, snapshot.count, Self._nativeFormalVisit0)` becomes `try sink.field(token, snapshot.count, { value, out in try out.integer(value) })`. No `_nativeCheckedProjection` before writing a `FormalString`, `TotalMap` or Swift-`Set`-of-nominal field. |
| `_projectConfiguration`: `formalValue(nativeConfigurationValue(input.x), bindingTypes[binder])` over `program.layout.parameters` | `formalWrite(setting.type)` over `checked.settings` into a collector | `try SwiftTLA._nativeFormalProjection([.init(token: …, value: SwiftTLA._nativeFormalInt(input.limit))])` becomes `var sink = _NativeProjectionCollector(); try sink.field(token, input.limit, { value, out in try out.integer(value) }); return try sink.projection()` (same `TLAStateProjection(validating:)`). |
| `hasSameConfiguration`: formal-parameter comparison when `projectsConfiguration` (author type ≠ IR type) | always `configuration == other.configuration` | The author's `Configuration` is `Hashable` with Swift equality = formal equality (`MacroCompilation` refuses custom equality; aliased enum cases compare formally through `IdentityMembers.record`). `projectsConfiguration` deleted. |
| The non-authored `Configuration` branch of `configurationDeclarations` (struct, fields typed by `swiftType(bindingTypes)`, its own init, `addStructuralIdentity`) | deleted; refusal if reached | Unreachable for a struct model: `authoredHeader.configuration` is set exactly when the struct has settings, and holders do not reach `machineBody`. Only the supplied-role gap (NOTES-emitter-machine.md gap 2) could reach it, and it then emitted an empty `Configuration`. |
| `publicInputs()` and `linkedRequestMembers()` payload types: `swiftType(bindingType(binder))` | `authoredParameterTypes(method, count:)`: the author's written parameter types | `_LinkedRequest_ask(_ _a0: SwiftTLA.TLAValue.IntegerLiteralType)` becomes `_LinkedRequest_ask(_ _a0: Int)` (as written); a nested record parameter loses the `Model.` qualifier, which the member scope does not need. |

## Not ported, with the reason

Remaining `CompiledValueType` reads, grouped by why they stay.

1. **Only for lowered expressions (slices 1-3 leftovers; they go with `IRExpr` emission, not ported).**
   `SwiftEmitter.swift`: `literal`, `aggregateLiteral`, `projected`, `nominalSetElements`, `ordering`,
   `enumRankCases`, `crossOrdering`, `fieldRead/fieldArgument/authoredFieldStorage` (IR type → author storage
   conversions), `storageProjection/needsStateProjection/nativeStateValue/authoredStateValue` (the IR computed with
   `_NativeString`/`_NativeSet`), `computedSwiftType`, `nativeSetIdentity/nativeDictionaryIdentities`,
   `dictionaryConstructor`, `cachedBinding`, `bindingType`, `nativeBinderTypes`; all of `SwiftEmitter+Union.swift`
   (`checkedView`, `unionProjection`, `unionOrdering`, `crossOrderingBody`, `formalKindRank`); in
   `SwiftEmitter+Projection.swift` `formalValueExpression`, `formalVisit(CompiledValueType)`, `formalKeys`,
   `formalLiteral`; `NativeTypeDeclarations` (generated `Record_*`, `Tuple<n>`, `NativeUnion<n>`, `NativeValue<n>`,
   `_ModelValue`, `_SetIdentity<n>`) and `valueTypeDeclarations`/`structuralIdentityBodies` in `+Machine`. In the
   last bindings build the generated `NativeUnion0`, `Record_reachability`, `Record_failed_reached`… are declared and
   never referenced; only `Tuple0`/`Record_lit` inside one record and the procedure-frame record (below) are used.
   Their callers: `_validateConfiguration` (a setting's `@In` lowered; the macro declares no domain method for
   settings, unlike action parameters: it should, then call it), `actionDomain` with a lowered domain,
   `initialStateSource`/`initialChoice`/`initialOffer` (lowered starts: `#anyOf`, random subsets),
   `enabledDeclarations`, fairness `_moves`, `successorFunction` and the dispatch literals/orderings over
   `program.behavior.actions` bindings.
2. **Process slots (D5, another agent).** Hidden layout variables: `pc` (`_ControlLocation`), procedure stack
   (`[Record_parameter0_pc_procedure]`), kept locals. `machineStateDeclarations` `controls`, `structuralIdentityMembers`
   of hidden fields, `formalVisit` of `.controlLocation`, `procedureSlot/procedureVariables/procedureStack`,
   `authoredProcessDeclarations` `_authoredPosition`/`_storedPositions` (`swiftType(.controlLocation)`, maps keyed by
   the family type), `+Held` `heldControl` slot types, `+CheckedProcess:450` family decode. Once D5 stores the
   author's `Position` and typed kept locals, their projection is `formalWrite(field.type)` for the checked
   `.position/.carried` fields and their spelling is `Kept.typeSyntax`; `_ControlLocation` and the frame record go.
3. **Formal names (D4).** `fieldIdentities`/`_configurationFields` formal names and the projection tokens still read
   `layout.variables[].formalName` and `binderNames`; they come from TLAExport's naming.
4. **Selected initial state from JSON** (`formalJSONValue`, `selectedInitialDeclarations`): decodes a formal state
   into the IR's types. Port: decode by `ModelType` into the author's type, i.e. `T(formalValue:)` of the author's
   conformance through `TLAJSONValue → TLAValue`, or a typed decoder per `ModelType` with the author's spelling for
   the result. Not done: the IR's decoder refuses most types today; a port needs the corpus' JSON fixtures to check.
5. **Finite action domains** (`finiteDomain`, `finiteDomainDeclarations`): a Bool or plain-enum parameter without
   `@In`. From `ModelType`: `.bool` → `[false, true]`, an untagged `.enumeration` → its cases by name, spelled with
   `authoredParameterTypes`. Keyed today by IR `CompiledActionBinding.literalMembers` and `program.behavior.actions`;
   moves with the dispatch (slice 2) because the binding↔parameter pairing is IR-ordered.
6. **System emitter** (`SwiftBackend+SystemQueries.swift:113` `swiftType(own.program.variableTypes)`): slice 5;
   spell from the field's annotation.
7. **`program.enums`** (`cases/variants/domains/finiteMembers/hasAliasedCases`): only read by the lowered-expression
   code in 1 and by `MacroCompilation.authored*IdentityFields`. `hasAliasedCases` has no checked counterpart: the gate
   drops an aliased raw case from `Enumeration.cases` (`EnumReader`, `hasAliases`); record a flag there when the
   identity fields move.
8. **`program.typeParameters`** (static `let` vs `var`): same fact as `checked.keyParameters` / generic struct;
   trivial, left for whoever touches `sharedConstant` next.

## Gaps found

- Supplied roles (NOTES-emitter-machine.md gap 2) now meet `_projectConfiguration`, which projects
  `checked.settings` through `input.<name>`: a setting supplied to a role but absent from the author's
  `Configuration` would not compile there. Not reachable today for the same reason as the deleted branch.
- `authoredParameterTypes` refuses when the public bindings and the method's parameters differ in count (it was an
  implicit assumption of `linkedRequestMembers`, which indexed `method.labels` by the same position).
- `TLAValueType`, which `formalWrite` relies on for enums, strings and optionals, lives in
  `Sources/SwiftTLA/DSL/Var.swift`. Deleting the DSL must move it (and `TLAValueConvertible`) to `Values`, not delete it:
  every library collection conforms through it.

## Where I stopped

Ported: the state projection of authored stored properties, the configuration projection and comparison, the action
payload spellings of `publicInputs`/`linkedRequestMembers`; deleted the non-authored `Configuration` branch and
`projectsConfiguration`. Everything else that reads `CompiledValueType` is in the list above; groups 1 (lowered
expressions) and 2 (D5 slots) are most of it and go when their emitters go, not by porting. Next, in order: D5 slots
through `formalWrite`; finite action domains from `ModelType`; JSON selected starts; then delete
`NativeTypeDeclarations`, `+Union`, the `CompiledValueType` half of `+Projection` with the last `IRExpr` emission.
