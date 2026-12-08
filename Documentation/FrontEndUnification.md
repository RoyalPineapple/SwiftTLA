# Front-end unification

Status: design note, December 2026. Step 2 is built; the rest is not. Line numbers refer to commit `ea9548e`.

Owner decision: the syntax parser holds the meaning of a model. The runtime
result builders become a type-checking shell if that is feasible. This note says
it is feasible, lists what stands in the way, and gives the order of work.

## 1. Current state

The text inside `#spec { ... }` is read twice.

**Path A: syntax parser (macro time).** `@TLAModel` runs
`TLASpecVerifier.parseAndVerify` (`SwiftTLAModelExpansion/ModelExpansion.swift:222`).
That calls `verifiedModel` (`SwiftTLANativeCompiler/ModelSourceCompiler.swift:59`):

1. `SourceDeclarationTypes.metadata` reads the nested `State`, `Action`, enums
   and records (`:74`).
2. `ParserSession.parseSpecClosure` turns the closure syntax into a `TLASpec`
   (`:117`).
3. `TLASpec.compile()` lowers, links and hashes it into a `CompiledSpecification`
   (`:123`; `SwiftTLA/SpecCompilation.swift:1475`).
4. `CompiledProgram(inputs:)` type-checks and resolves it (`:131`).
5. `MacroCompilation` wraps the program with source facts (`:170`;
   `MacroCompilation.swift:5`).
6. `SwiftNativeCompiler.members` emits the machine (`MacroCompilation.swift:112`).

`CompiledModel(source:declarationNamed:)` (`ModelSourceCompiler.swift:244`) runs
the same six stages from a source string. Its `render(...)` methods are the typed
TLA+ export that TLC checks in Ports, Examples and most tests.

**Path B: runtime result builders (app run time).** `#spec` expands
(`SwiftTLAPlugin/SpecExpressionMacro.swift`) to a call that builds a `TLASpec`
value when `Model.spec` is read. The shapes are:

| Authored form | Expansion | Lines |
| --- | --- | --- |
| no trailing closure | `.init("InvalidSpec", {})` plus a diagnostic | 15-27 |
| header with `Configuration` but no `State` | `.init(name, scoped: { let c = Config._parameters.register(in: $0); ... })` | 102-105 |
| header, `State.initially(in:)` form | `SwiftTLA.TLASpec(name, scoped: ...)`, with parameter registration when a `Configuration` is named | 109-117 |
| header, `{ state in ... }` form | inserts `let state = State._fields(in: $0, initially: ...)` | 118-128 |
| header with `effects:` | `SwiftTLA.TLASpec(name, effects: XRequests.self, scoped: ...)` | 129-133 |
| no header, `effects:` argument | `.init(name, effects: E, scoped: ...)` | 136-138 |
| no header (`#spec { }`, `#spec("Name") { }`) | `.init(name, closure)` or `.init(name, scoped: closure)` | 139-175 |

Every header form is passed through `OrderedIntSourceSyntaxCheck.checkingBuilderOutput`
(`SwiftTLANativeCompiler/OrderedIntSourceSyntaxCheck.swift:261`). It appends
`._checkingOrderedIntInitializers(...)` and `._checkingOrderedIntSource(...)`.
Both return early unless every field involved is `Int`
(`SwiftTLA/TLASpec+Building.swift:25`, `:48`). That is the only automatic
agreement check between A and B.

Before expansion, `DSLRewriter` (`SpecExpressionMacro.swift:179-535`) edits the
closure so that B produces what A produces: it adds `_name:` from `let`
bindings, `file:line:column:` to helpers, `_fieldName:`, `_sourceOffset:`, and
rewrites step `let` bindings into `Let(...)`. It also emits several binding
diagnostics.

### Who reads the runtime value

- Generated code: only `Model.spec._publicActions(...)` for `Expect` scenarios
  (`NativeSwiftEmitter+Validation.swift:141`, `:417`;
  `SwiftTLA/PublicActionExpectation.swift:133`). The parser keeps only the name
  of each `Expect` (`ParsedPublicAction`, `PublicActionExpectation.swift:32`);
  the start state, action and expected outcome are Swift values that exist only
  in the runtime value.
- Public API: `TLASpec.compile()` and the public members of
  `CompiledSpecification`: `description`, `identity`, `render()`,
  `renderConfigured()` (`SpecCompilation.swift:420-493`). `render()` takes the
  legacy route for anything that is not all scalar `Int`/`Bool`, so its text
  differs from the typed export. Documented in
  `Sources/SwiftTLAMacros/SwiftTLAMacros.docc/SwiftTLAMacros.md:56`.
- `Sources/UpstreamParity`: five files read `Model.spec`
  (`ConditionalActionEvidence.swift:19`, `ArithmeticAssignmentEvidence.swift:779`,
  `CompilerStackSeedEvidence+Native.swift:143`, `CheckingSelectionEvidence.swift:34`,
  `InitialFailureEvidence.swift:109`). `InitialFailureEvidence.swift:144` reads
  `orderedIntSourceComponents`, which only `_checkingOrderedIntSource` sets.
- Generated machine runtime, Ports, Examples: no reads.
- Tests: 238 references in 81 files; 170 are `Model.spec.compile()`.

### What a user can observe from each path

From path A (parsed): the whole generated machine, every compile-time
diagnostic, the typed TLA+ export through `CompiledModel`, and the
compilation identity embedded in generated scenarios and configurations
(`NativeSwiftEmitter+Validation.swift:234`) and checked at export
(`ModelSourceCompiler.swift:288-319`).

From path B (runtime): `Model.spec.compile()` and everything derived from it
(description, identity, legacy `render()`, the interpreter in tests); the
operands of `Expect` checks; runtime builder diagnostics, which surface only
when `compile()` is called (`SpecCompilation.swift:1398`).

Mixed: an `Expect` scenario takes its identity and selection from A and its
operands from B, joined by name. A name mismatch throws
`configurationMismatch`.

### What is already compared

Single models only: `NativeCodeGenerationTests:316-329`,
`NativeTypeDiagnosticTests:494-517`, `CompilerBoundaryDiagnosticTests:962-998`.
New here: `FrontEndAgreementTests` (five non-`Int` fixtures) and the two filled
tests in `AlgorithmBuilderTests`.

The compilation identity is a SHA-256 of a canonical encoding of the lowered
source model (`SpecCompilation.swift:2247`, encoder at `:2293`). It covers
variables with their Swift type spelling, actions, properties, scenarios and
fairness. `CompiledProgram.identity` is copied from it
(`CompiledTypeInputs.swift:123`). So equal identities mean the two paths built
the same model.

### Measured disagreement

`FrontEndAgreementTests` fails for all five fixtures. A CI run that printed both
canonical encodings (branch `takeover/diag-front-end`, run 48092382325) showed
three structural differences. None is an artifact of the hash.

| Difference | Runtime builders | Syntax parser | Seen in |
| --- | --- | --- | --- |
| Literal set of `Bool` | one constant: `value(set[false, true])` | a set of element expressions: `set[value(true), value(false)]` | `BooleanSelection` |
| Literal set of enum cases | a set of element expressions, in source order | one constant, sorted | `EnumSelection` |
| Non-`Int` initial value | a constant: `value(set[])`, `value(record[...])` | an expression: `expression(set[])`, `expression(record<...>[...])` | `SetStepMachine`, `ProjectedProgress`, `CheckedViewInvariantMachine` |
| Record construction | untyped `record[...]` | tagged with the nominal Swift type, `record<nominalRecord[Model.Type ...]>[...]` | `ProjectedProgress`, `CheckedViewInvariantMachine` |

The pairs look equivalent in meaning, but nothing checks that. So every test
that calls `Model.spec.compile()` on a model with a set, enum, or record tests a
specification with a different shape from the one the generated machine was
compiled from. The nominal record tag exists only on the syntax path, because
only the parser sees the Swift declarations.

Consequence for the plan: step 1 below cannot be turned on as written. The guard
would throw for nearly every non-`Int` model. The agreement tests keep their
expectation and record it as a known issue, and the work goes straight to
removing the runtime value's readers (steps 2 to 5).

## 2. Spike: can the runtime value be derived instead of rebuilt?

**Deriving it from `CompiledProgram`: no.** The program is lowered, ID-based
and typed. There is no inverse to a source `TLASpec`, and building one would be
a third front end.

**Embedding the parsed `TLASpec` in generated code: possible, not worth it.**
`TLASpec` has no serialized form. `@TLAModel` would need a Swift-literal emitter
for `StateExpr` (83 cases), `ActionExpr`, `AlgorithmModel` and the rest, or a
decoder for the canonical encoding, which today is write-only. Thousands of
lines to rebuild a value whose only real consumer is `Expect`.

**Removing the consumers of the runtime value: yes.** For a model under
`@TLAModel`, the parser must already understand every construct, or the macro
fails. So no `@TLAModel` model depends on run-time evaluation for its meaning.
The runtime value is needed only by the consumers listed above, and each has a
replacement:

| Consumer | Replacement |
| --- | --- |
| `Expect` operands | emitter copies the `sending:`, `from:`, `toProduce:` argument syntax into generated members |
| `Model.spec.compile()` in tests and evidence | `CompiledModel` (syntax path), which also keeps its `CompiledSpecification` |
| public `compile()` / `render()` on a model | `CompiledModel.render(...)`, already the documented export |

After that, `#spec` inside a model can expand to a call that takes the rewritten
closure as a non-escaping argument and never calls it. Swift still type-checks
the closure against the builder types, which is the "type-checking shell".

### What legitimately keeps the runtime builders

- Formal-core modules built with `TLASpec("Name") { ... }`: `Folds`, `Functions`,
  `ZSequences` (`Sources/SwiftTLA`), and the Ports modules `ClientCentric` and
  `KeyValueStoreUtil`. The parser itself reads `Folds.module` and
  `ZSequences.module` at macro time (`SpecParser.swift:157-159`), and the Ports
  plugin passes its modules into the macro (`UpstreamModelPlugin.swift:7`).
- About 280 direct `TLASpec("...") { ... }` constructions in tests and parity
  fixtures that test the formal core and the interpreter.
- Standalone `#spec("Name") { ... }` outside any `@TLAModel`, for example
  `AlgorithmPlusCalRendererTests.swift:376`. No syntax path runs for these.

So the builder types stay. What goes is their role as a second meaning for
generated models.

### Blockers and how each is handled

1. `Expect` values are run-time Swift values (`PublicActionExpectation`). An
   operand may refer to a `let` declared inside the closure or to a
   `Configuration` value. Hoisting must either copy those bindings too or reject
   such operands with a diagnostic.
2. Swift-evaluated inputs. Authored `State` defaults are Swift expressions that
   run in the client (`AuthoredStateMacro.swift:22-31`). Records may define custom
   `==` and `hash` (for example `GeneratedSwiftRecord.Packet`), which changes
   how a Swift `Set` deduplicates at run time but not how the parser reads the
   literal. The parser's reading becomes the only meaning. Step 1 shows where
   that changes a result today.
3. Configuration parameters (`Config._parameters.register(in:)`) and effects
   (`TLASpec(name, effects:, scoped:)`) are run-time registrations, but only
   `compile()` reads them. They become type-check only. No blocker.
4. Checking registers carry a `UUID` identity created at run time
   (`CheckingRegister.swift:5`). Only `compile()` reads it. No blocker.
5. Evidence code in `UpstreamParity` reads runtime-only fields. It must move to
   the syntax path. This overlaps audit finding 8.

## 3. Target state

- `@TLAModel` is the only meaning of a model. `CompiledModel` is the only way
  to obtain its compiled specification, program and TLA+ export.
- `#spec` inside a model expands to a type-checked closure that never runs, and
  to the model name. Reading `Model.spec` costs nothing at run time.
- `Expect` operands are emitted by the macro from their source syntax.
- Builder types remain as the type surface and for the formal core.
- No agreement check is needed, because there is nothing left to agree.

## 4. Ordered steps (each can land on its own)

1. **General agreement guard.** *Not to be done as written: see "Measured
   disagreement". Aligning the builders on constant folding and nominal record
   tags would be work that step 5 deletes. Skip to step 2; delete
   `_checkingOrderedInt*` as part of step 5.* Original text: `@TLAModel` emits the syntax identity as a
   member. `#spec` inside a model attaches it to the runtime value, and
   `compile()` throws `compilationIdentityMismatch` when they differ. Every
   existing `Model.spec.compile()` call in CI then checks agreement for every
   shape. Fix each mismatch on the builder side, since the parser holds the
   meaning. Then delete `_checkingOrderedInt*` and their emission.
   Files: `SpecExpressionMacro.swift`, one `NativeSwiftEmitter+*.swift`,
   `TLASpec.swift`, `SpecCompilation.swift`, `TLASpec+Building.swift`,
   `OrderedIntSourceSyntaxCheck.swift`, the Ports `UpstreamModelPlugin`.
   Size: about 150 lines, plus an unknown number of fixes.
2. **Keep the syntax-path compiled specification.** Store the
   `CompiledSpecification` (and the parsed `TLASpec` for evidence) in
   `MacroCompilation`; expose them as `package` on `CompiledModel`.
   Files: `ModelSourceCompiler.swift`, `MacroCompilation.swift`. About 30 lines.
3. **Move readers off `Model.spec`.** Tests (238 references, 81 files) switch to
   `compiledFixture(...)`; the five `UpstreamParity` files switch to
   `CompiledModel`; update `SwiftTLAMacros.md`. Mechanical, large; can be split
   by directory because step 1 keeps both paths equal meanwhile.
4. **Emit `Expect` operands.** The parser records the operand syntax; the
   emitter writes it into generated scenario members; `_publicActions` is no
   longer called. Files: `SpecParser+SpecBuilder.swift`,
   `NativeSwiftEmitter+Validation.swift`, `PublicActionExpectation.swift`.
   About 150 lines.
5. **Make `#spec` a shell inside models.** Expand to a non-calling wrapper.
   Keep the `DSLRewriter` diagnostics; drop the rewrites that exist only to align
   the runtime value (`_name`, `_sourceOffset`, location arguments, `_fieldName`,
   saved `Let` bindings) once nothing evaluates the closure.
   Files: `SpecExpressionMacro.swift`, `TLASpec+Building.swift`,
   `AuthoredStateMacro.swift`. Net deletion of a few hundred lines.
6. **Decide standalone `#spec`.** Either reject it outside a model (callers use
   `TLASpec("Name") { ... }`) or keep it as a formal-core convenience with no
   generated code. List and migrate its call sites.
7. **Optional: split the library.** Once apps do not evaluate the closure, the
   compiler middle end can move out of the runtime target (audit 04, section 4).

Rough total: two to three weeks, mostly steps 1 and 3. Only step 1 has an
unknown size. The Ports plugin must move with the main plugin at every step.

## 5. Risks

- Step 1 may find many mismatches. Each one means a test that calls
  `Model.spec.compile()` has been testing a model that differs from the
  generated machine.
- Some tests assert runtime builder diagnostics through `Model.spec`. They lose
  their subject and must move to parser diagnostics or be deleted.
- `Expect` hoisting changes when operand expressions run (macro-emitted member
  instead of closure evaluation). Side effects in operands would move.
- Removing public `compile()`/`render()` on generated models is a breaking API
  change. The owner has said breaking changes are acceptable.

## 6. What to delete at the end

- `TLASpec._checkingOrderedIntSource`, `TLASpec._checkingOrderedIntInitializers`,
  `orderedIntSourceComponents`, and `OrderedIntSourceSyntaxCheck.checkingBuilderOutput`
  and `verifyRewrite`.
- `TLASpec._publicActions` and the generated calls to it.
- The `DSLRewriter` rewrites listed in step 5.
- The run-time bodies of `State._fields(in:initially:)` and `State.initially(in:)`
  beyond what type-checking needs.
- The step 1 guard, `FrontEndAgreementTests` and the two construction-path
  tests in `AlgorithmBuilderTests`, once there is only one path to compare.
