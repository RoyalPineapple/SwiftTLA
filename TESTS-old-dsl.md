# Tests that build the old DSL by hand

Audit of every test file under `Tests/` that builds `TLASpec`, `StateExpr`, `ActionExpr`, `AlgorithmModel`
or the typed `Var`/`Expr` facade, or that only exists to drive the old passes (parser, desugar, lowerer,
type checker, specializer). Verdicts:

- **A**: tests a behaviour that stays, already covered through an authored `@TLAModel` test (named). Deleted.
- **B**: tests a behaviour that stays and nothing authored covers it. Rewritten as an authored test, or,
  where it could not be rewritten soundly, **left in place** and listed below.
- **C**: tests the old passes or the DSL itself. Deleted.
- **kept / trimmed**: authored tests in the same file that stay as they are, or whose DSL half was cut.

Totals: 103 rows; 38 files deleted whole, 65 trimmed, 1 support file added
(`Tests/SwiftTLATests/Support/TLAStateProjectionSupport.swift`, the `projection`/`value(_:in:)` helpers moved out
of the deleted `IRExprTestSupport.swift`).

## B gaps left in place (block deleting the DSL until rewritten)

| Test | Why it stays |
| --- | --- |
| `Backends/TLA/SymbolicActionExportTests.rejectsMutableFairnessDomain` | Only the DSL path rejects a fairness domain that reads mutable state; no authored diagnostic found. |
| `Specialize/ParameterResolutionTests.rejectsMutableDomain` | Same rule for parameter domains; no authored diagnostic found. |
| `TypeCheck/SymmetryDomainAdmissionTests.independentDomainsCannotOverlap` | Overlap is validated only in `TLASpec+Symmetry.swift`; the authored `SymmetryReader` / `Model.Symmetry.accepts` do not check it. |
| `TypeCheck/SymmetryDomainAdmissionTests.configuredMembersMustBeNonemptyAndAtomic` | Same: emptiness/atomicity checked only on the DSL side. |

`Tests/SwiftTLATests/Support/CanonicalTestSpec.swift` is kept only for these. Each needs either an authored
diagnostic in Gate (then rewrite as a `Gate.check` test) or a decision that the rule goes away.

## Notes

- `TemporalCondition<closure>` (in `Sources/SwiftTLA/DSL/TemporalCondition.swift`) is used as a runtime checker
  type by about 25 non-DSL tests and fixtures. Move it out of `DSL/` rather than delete it.
- Two rewrites are unverified (no build allowed in this slice): the regex match of `Next` in
  `SymbolicActionExportTests` (`exportsConfiguredDomain`, `exportsDomainReadThroughHelpers`) and the `CONSTANT`
  line read in `ParameterResolutionTests.separatesParameterAndStateNames`.
- Several "A" covers are authored-source tests in `CompilerBoundaryDiagnosticTests` that still go through
  `parseForExpansion`; they must move to `Gate.check` when the old parser goes.
- About 40 more test files read `IRProgram` / `compiledFixture(...).program` or the old parser without building
  the DSL (e.g. `ActionDeclarationBindingTests.consumers`, `ExpressionOutliningSharingTests`,
  `GeneratedAtomicUpdateProofTests`, `IntegerRangeMembershipTests`). They are out of scope of this table.

## Table

| File | Lines | Verdict | Covering test / notes |
| --- | --- | --- | --- |
| Tests/ParityTests/BoundVariableTests.swift | 182 | C (9 tests) + kept (2) | Deleted 9 tests that built `StateExpr`/`Var`/`Expr` and ran the IR evaluator (`compiledValue`) or the typed facade's binder choice. Kept the 2 authored `CheckedGraphSpecification` tests (dictionary override export, function literal export). Authored dictionary update/read semantics: `DictionaryKeyInsertionAndRemovalTests`. |
| Tests/ParityTests/CompiledExpressionEvaluationTests.swift | 69 | C (3) + kept (1) | The 3 deleted tests evaluated `RecursiveFunc`/sequence-from-set through the IR evaluator. Kept `TLAValue.function Comparable ordering`. |
| Tests/ParityTests/CompiledExpressionTestSupport.swift | 60 | C | Support: `compiledValue` (TLASpec + IR evaluator). Deleted; no users remain. |
| Tests/ParityTests/StateExpressionCompilationTests.swift | 67 | C | Renders and evaluates every `StateExpr` case. Tests the old DSL and the IR evaluator only. |
| Tests/ParityTests/SymmetryDeclarationTests.swift | 111 | C (3) + kept (2) | Deleted the 3 `TLASpec.symmetrySets` validation tests: raw string names, raw `TLAValue` domains, and a collision with a `FormalOperatorDefinition`. An author cannot write these. Authored symmetry admission: `symmetryTLAOutput` (kept), `GateTests/SymmetryGateTests`. |
| Tests/ParityTests/TLAValueTests.swift | 30 | C (1) + kept (1) | `TLAValue function apply lookup` went through the IR evaluator. |
| Tests/ParityTests/VarSpecComponentTests.swift | 17 | C | The `TLASpec` result builder only. |
| Tests/ParityTests/VariableOperatorTests.swift | 123 | C (DSL halves) + kept | Removed the `Var`/`Expr` evaluation halves of `Arithmetic` and `Comparison matrix`, and `varVsVar`, plus the `Var.becomes` half of `assignmentAndWhen`. Their authored TLA+ rendering halves stay. Authored evaluation: `AuthoredIntegerArithmeticTests` (generated machine). |
| Tests/SwiftTLATests/Backends/Swift/CompilerBundleOwnershipTests.swift | 169 | C | Tests formal module imports, instances, replacements and link diagnostics on `TLASpec` closures. An authored model cannot import a TLA+ module, and SwiftTLA never reads TLA+. |
| Tests/SwiftTLATests/Backends/Swift/GeneratedAPIContractTests.swift | 69 | A (3) + C (1) + kept (1) | Raw `TLAValue` state refusal is covered by `CompilerBoundaryDiagnosticTests."Raw formal values cannot become generated Swift state"` (authored source). Note: that test still reads through `parseForExpansion`, so slice 6 must move it to `Gate.check`. Duplicate typed action parameters (C): Swift itself rejects a duplicate parameter name. Kept: `generatedCaseNames`. |
| Tests/SwiftTLATests/Backends/Swift/GeneratedBooleanOperatorTests.swift | 120 | C (1) + kept (2) | `emittedOperators` checked the emitter's `_predicate<n>` shape for hand-built `IRExpr` (an emitter internal that goes away). The behaviour (short-circuit order, and a trap in an evaluated operand) stays covered by the authored `invariantOperandFailures` and `invariantOperandFailureStops` in the same file. |
| Tests/SwiftTLATests/Backends/Swift/NativeCodeGenerationTests.swift | 733 | C (13) + trimmed (1) + kept (10) | Deleted 13 tests that build `TLASpec`/`IRExpr` to probe emitter internals: arithmetic emission, finite-union ordering, binder names, record updates, views, function planning, enabledness dependencies, enum order, model values, shared predicates, call types, and deep emission on small stacks. `recordFieldNames` lost its `TLASpec`/IR-evaluator half; its authored `CheckedTurn` half (record field names in TLA+) stays. Generated-machine execution stays covered by `standaloneMachine` and the authored fixtures. |
| Tests/SwiftTLATests/Backends/Swift/SwiftRecordOperationTests.swift | 180 | C (2) + kept (2) | Fingerprints of `StateExpr` record literals, and `TypeChecker` on `IRExpr` record updates. Authored record constructors stay covered by `preservesConstructorIdentity` and `rejectsInvalidConstructors`. |
| Tests/SwiftTLATests/Backends/Swift/SwiftRecordTypeTests.swift | 267 | C (3) + kept (10) | 3 emitter-literal tests on a `TLASpec`-built emitter. The other 10 tests probe `SourceTypeResolver`/`CompiledValueType` (TypeCheck internals). They are not DSL users and are left for whoever deletes TypeCheck. |
| Tests/SwiftTLATests/Backends/Swift/TypedFacadeContractTests.swift | 366 | C (12) + kept (2) | The typed facade (`Var`, `Expr`, `AssignmentTarget`, `ActionExpr`) is part of the old DSL. Kept `finiteDomainDefaultIsValidatedAndUsable` and the external authored-client diagnostics test `invalidTypedDSLReportsSourceLocalDiagnostics`. |
| Tests/SwiftTLATests/Backends/TLA/CompilerPipelineCanonicalizationTests.swift | 2424 | C (69) + kept (6) | 69 tests on compiler identity, binder naming, layout IDs, lowering, linking and initializer ordering of `TLASpec`/`Algorithm` programs. They test the old passes only. Kept the 6 tests that build no DSL: `nestedArrayPredicatesHaveDistinctRenderedBinders` is authored (`checkedModel`). The other 5 probe `IRExpr`/`compiledFixture` internals and go when IR goes. |
| Tests/SwiftTLATests/Backends/TLA/LocalOperatorNameExportTests.swift | 232 | trimmed (1) | `nullaryLocalInValuePosition` lost its `StateExpr.letIn` + IR-evaluator half. The authored checked-model half stays. |
| Tests/SwiftTLATests/Backends/TLA/OperatorStateDependencyExportTests.swift | 135 | C (1) + kept (1) | `preservesStateDependency` built `FormalOperatorDefinition`s, which an author cannot write. Authored helper state dependencies: `nestedEagerRecursion` (kept) and `ResolvedFunctionRenderingTests.rendersExplicitStateCaptures`. |
| Tests/SwiftTLATests/Backends/TLA/ResolvedFunctionRenderingTests.swift | 160 | C (2) + kept (3) | Typed module closures, and IR call/binder resolution on `TLASpec`. Authored helper rendering: `rendersExplicitStateCaptures`, `preservesRecursiveCallsAndGuards`. |
| Tests/SwiftTLATests/Backends/TLA/SequenceFoldExportTests.swift | 388 | C (1) + kept (14) | `requiresTwoFoldParameters` is a lowerer diagnostic for a hand-built fold. In Swift, `reduce`'s closure always has two parameters. |
| Tests/SwiftTLATests/Backends/TLA/SymbolicActionExportTests.swift | 209 | A (2) + trimmed (3) + **B (1, left in place)** | `rejectsStateDependentMetadata` (A): covered by the authored half of `exportsDomainReadThroughHelpers`, because a state-dependent `@In` domain has no fixed labels. `rejectsMismatchedFairnessPopulations` (A): `GateTests/GroupFairnessTests.separateSettingsAreNotTheSamePopulation`, which checks for "same population". Trimmed `exportsConfiguredDomain` and the renamed `exportsDomainReadThroughHelpers`: their binder names came from the IR program and are now matched by a regex over the export. Trimmed `dependentFairnessSuffixAfterExclusion` to its authored `CheckedTurn` half. **B: `rejectsMutableFairnessDomain`** is left untouched. No authored test shows what the gate does with `@Fair(.each)` on an action whose `@In` domain reads state. Someone must decide that behaviour and write the test. |
| Tests/SwiftTLATests/Backends/TLA/TLAEmitterTests.swift | 681 | C (3) + trimmed (4) | Deleted the module-name, invalid-closure and malformed-CASE diagnostics on `TLASpec`; an author cannot reach them. Trimmed the `TLASpec`/IR-evaluator halves of `rendersResolvedActionNames`, `rejectsModelValueDeclarationCollision`, `orderedCaseSpelling` and `checkedViewsPreserveOperandOwnership`. Their authored `CheckedTurn` halves stay. |
| Tests/SwiftTLATests/Backends/TLA/TLAModuleBundleTests.swift | 255 | C (3) + kept (5) | Imported and instanced formal modules (`TLASpec.imports`/`moduleInstances`). An author cannot write them. |
| Tests/SwiftTLATests/Backends/TLA/TypedSignedArithmeticRenderingTests.swift | 87 | C (2) + kept (3) | IR-evaluator `\div`/`%` semantics on hand-built `IRExpr`. The authored export of Swift `/` and `%` stays covered by `checkedSwiftDivision` and `reportedOperands`. TLC agreement: `AuthoredIntegerArithmeticTests` (pinned TLC). |
| Tests/SwiftTLATests/Checker/AlternativeTraversalTests.swift | 66 | C (2) + kept (1) | `ActionNormalization.branches` on `ActionExpr`, and the lowerer's branchwise-continuation check on `IRAction`. Kept `operationalErrorsAreNotModelFailures`. |
| Tests/SwiftTLATests/Checker/CandidateTraversalTests.swift | 55 | C (1) + kept (1) | An emitter `checkedView` helper on a `TLASpec`-built emitter. Kept the generated-choice ordering test. |
| Tests/SwiftTLATests/Checker/LivenessConformanceTests.swift | 80 | C (2) + kept (1) | Binding a `TLASpec` fairness condition to an action ID. In Swift, an unknown action in a fairness rule is a Swift compile error. Kept the `TemporalGraphAdapter` leads-to test. |
| Tests/SwiftTLATests/Checker/ModelPropertyDiagnosticTests.swift | 105 | trimmed (1 case) | Dropped the client case that assigned a `TemporalCondition<StateExpr>` to a `TemporalProperty`; the type itself goes away. The other cases stay. |
| Tests/SwiftTLATests/Checker/PositiveReachabilityTests.swift | — (indirect: `syntaxSource` returns `TLASpec`) | C (1) | `declarationIdentityAndNames` edited the parsed `TLASpec`'s reachability list. An author cannot write that edit. |
| Tests/SwiftTLATests/Checker/ProjectedFairnessTests.swift | 115 | trimmed (1) | `parserArguments` (renamed in its title) lost its `syntaxSource`/`LocalOperator` half and the refusal of a `.nextState` or unknown projection. An author cannot write those in Swift. The authored `CheckedTurn` half stays. |
| Tests/SwiftTLATests/Checker/TransitionPropertyTests.swift | 154 | C (3) + kept (4) | IR shape of `stutteringStep`/`nextState`/`letValue` temporal queries on `canonicalTestSpec`. Authored step predicates: `nativeClaims`, `rejectsMalformedSyntax`, `rejectsStateDependentShape`, `rejectsBehaviorlessWords` (kept). |
| Tests/SwiftTLATests/DSL/SpecBuilderTests.swift | 129 | C | The `TLASpec` result builder (`Var`, `Variable`, typed declarations). |
| Tests/SwiftTLATests/DSL/StateExpressionEvaluationTests.swift | 150 | C | Every test evaluates a `StateExpr` through the IR evaluator. Authored expression semantics run as the author's own Swift: `AuthoredIntegerArithmeticTests`, `TypedCollectionOperatorTests."typed collection operators execute in a generated machine"`, `ArrayValueTests` (authored tests). |
| Tests/SwiftTLATests/DSL/StateExprRangeTests.swift | 21 | C | (Not in the grep: it uses `Expr(...)..<Expr(...)` and `compiledValue`.) Typed-facade half-open ranges evaluated by the IR evaluator. Authored `0..<n` is plain Swift. |
| Tests/SwiftTLATests/Frontend/AuthoredIntegerArithmeticTests.swift | 173 | A (1) | `signedMachineIntegers` compared the IR evaluator's `swiftQuotient`/`swiftRemainder` with Swift. Covered by `nativeSignedMatrix` and `configuredSignedMatrix` (authored generated machine against plain Swift) and the pinned-TLC tests in the same file. |
| Tests/SwiftTLATests/Frontend/SourceOperandOrderTests.swift | 63 | C | Operand order of lowered `TLASpec` children. Authored operand order is Swift's own, and export order is covered by `TLAEmitterTests.structuredOperationSyntax`. |
| Tests/SwiftTLATests/Frontend/SpecVariableDeclarationParsingTests.swift | 173 | C | Compilation identity of `TLASpec` formal definitions, and `ModelParser.decodeTypedFacadeValue`. These are parser and identity internals. |
| Tests/SwiftTLATests/Frontend/SpecificationSourceAuthorityTests.swift | 478 | C (3) + kept (19) | 3 tests of `ParserSession.decodeTypedFacadeValue` returning `StateExpr`. The other 19 tests do not use the DSL. They are about the old parser's metadata and go with slice 6. |
| Tests/SwiftTLATests/Frontend/TypedFacadeSyntaxTests.swift | 61 | C | Typed-facade grammar in the old parser. |
| Tests/SwiftTLATests/Lower/BooleanBranchLoweringContractTests.swift | 44 | C | How the lowerer links `StateExpr` Boolean branches. |
| Tests/SwiftTLATests/Lower/BooleanPredicateContractTests.swift | 39 | C | Predicate typing and evaluation of `StateExpr` quantifiers through the IR evaluator. In authored Swift, a closure predicate must return `Bool` (Swift's own type check). |
| Tests/SwiftTLATests/Lower/ClosedInitialValueFoldingTests.swift | 50 | C | Folding a closed initializer of a `TLASpec` (lowerer). |
| Tests/SwiftTLATests/Lower/ExpressionScopeTests.swift | 36 | C | Free-name scope analysis of `StateExpr`/`ActionExpr`. |
| Tests/SwiftTLATests/Lower/ImportedModuleConfigurationTests.swift | 143 | C (2) + kept (4) | Contextual empty functions/tuples in typed-facade `TLASpec`s. |
| Tests/SwiftTLATests/Lower/InitializerDependencyOrderTests.swift | 131 | C | Dependency order of `TLASpec` initializers. Authored stored-property defaults cannot read each other. Authored `init` order is Swift's. |
| Tests/SwiftTLATests/Lower/LocalOperatorTests.swift | 269 | C (10) + kept (2) | Bounded/unbounded `LET` operators and their arity, shadowing and recursion depth, evaluated by the IR evaluator. Authored local functions and recursion: `generatedUnboundedLocalRecursion`, `emitsScopedOperator` (kept), and `LocalOperatorNameExportTests`. |
| Tests/SwiftTLATests/Lower/LowererTraversalTests.swift | 144 | C | Binder identities through deep lowering. |
| Tests/SwiftTLATests/Lower/MembershipLoweringContractTests.swift | 27 | C | Lowerer operand order for membership. |
| Tests/SwiftTLATests/Lower/OrderedAssignmentLoweringTests.swift | 694 | C (7) + kept (6) | The `OrderedIntSourceWitness` comparisons (source against the parsed `TLASpec`) and the `ActionExpr`/`IRAction` symbolic lowering checks. Kept the 6 tests on authored models: `CheckedTurn`, `checkedModel`, and the rendered-TLA+ symbolic reading `renderedResult`, which is an independent witness of the export. |
| Tests/SwiftTLATests/Lower/ProcedureLoweringTests.swift | 241 | C (5) + kept (1) | `AlgorithmModel`/`AlgorithmLowerer` (PlusCal-style procedures, frames, tail calls). Authored async procedures: `generatedProjectionPreservesScopedControlLocations` (kept), and `TestingTests/ChildProcessCheckTests` and related tests. |
| Tests/SwiftTLATests/Lower/ProcessCounterLoweringTests.swift | 45 | C | Pattern-matches the lowered `ActionExpr` for `AuthoredTurn`. Several-process positions stay covered by `TestingTests/SeveralProcessTests`. |
| Tests/SwiftTLATests/Lower/ScheduledActionIdentityTests.swift | 160 | C | All 6 tests use `ScheduledActionFixtures` (a hand-built `TLASpec`) to probe scheduled-write binder identities. |
| Tests/SwiftTLATests/Lower/ScopedSubstitutionTests.swift | 215 | C | Capture-avoiding substitution on `StateExpr`/`ActionExpr`. |
| Tests/SwiftTLATests/Lower/SequenceExpressionLoweringContractTests.swift | 84 | C | Lowerer operand order for sequence expressions. |
| Tests/SwiftTLATests/Support/OrderedIntSourceWitness.swift | 978 | C | Support: a witness comparing authored syntax with the old parser's `TLASpec`. Its last users were deleted above. |
| Tests/SwiftTLATests/Semantics/ActionDomainTests.swift | — (indirect: `canonicalTestSpec`) | C (4) + A (1) + kept (3) | `ordersDomainDependencies`, `rejectsDomainCycle` and `rejectsSelfReference` test enabledness and binder scope of hand-built `ActionBinding` domains (C). In authored Swift, parameter scope is Swift's own. `rejectsIncompatibleDomain` (A): `TypedFacadeContractTests.invalidTypedDSLReportsSourceLocalDiagnostics`, where an `@In` domain of the wrong type is a source-located error. `enumeratesConfiguredDomain` (A): `SymbolicActionExportTests.exportsConfiguredDomain` (authored `@In(1...limit)`). |
| Tests/SwiftTLATests/Semantics/ActionFrameConditionTests.swift | 127 | C | Frame completion and normalization of `ActionExpr` branches. |
| Tests/SwiftTLATests/Semantics/ChoiceScopeTests.swift | 85 | trimmed (1) + C (1) + kept (1) | `directConditionalChoiceFailureIsBranchScoped` lost its `canonicalTestSpec` half; its authored `CheckedTurn` half asserts the same branch scoping. `normalizationIsIdempotentForBoundChoices` checked `ActionExpr` normalization. |
| Tests/SwiftTLATests/Semantics/ClosedExpressionEvaluationFixture.swift | 22 | C | Support: `evaluateClosed` (one-invariant `TLASpec` + IR evaluator). Deleted once its users went. |
| Tests/SwiftTLATests/Semantics/CollectionCardinalityBoundaryTests.swift | 95 | C (6) + kept (2) | IR-evaluator cardinality limits on `StateExpr` powersets, ranges and function spaces. The native limits stay covered by `AlternativeTraversalTests.operationalErrorsAreNotModelFailures` and `InitialBranchFailureTests.rejectsUnmappedFailure` (native half). |
| Tests/SwiftTLATests/Semantics/DependentRecordSetTests.swift | 64 | C (1) + kept (2) | Set flattening in the IR evaluator. |
| Tests/SwiftTLATests/Semantics/DictionaryKeyInsertionAndRemovalTests.swift | 227 | C (1) + kept (7) | `parserAgreesWithTypedHandles`: the old parser's reading of key-change spellings into `StateExpr`. The authored steps and export stay covered by the other 7 tests. |
| Tests/SwiftTLATests/Semantics/EnabledActionDependencyOrderTests.swift | — (indirect: `canonicalTestSpec`) | C | `enabledActionIndices` ordering and cycle diagnostics of a hand-built `TLASpec`. |
| Tests/SwiftTLATests/Semantics/FormalOperatorRecursionTests.swift | 84 | C | Recursion-depth limits of `FormalOperatorDefinition` in the IR evaluator. |
| Tests/SwiftTLATests/Semantics/FormalOperatorTests.swift | 382 | C (7) + trimmed (3) | Formal lambdas, operator arguments and arity checks; an author cannot write them. Three tests lost their `TLASpec` halves and keep their authored halves: nullary helper export, closure-taking helper names (renamed), and linked-library helper names (renamed). |
| Tests/SwiftTLATests/Semantics/FunctionSpaceMembershipTests.swift | 110 | C (3) + kept (5) | IR-evaluator function-space membership. Authored coverage: `generatedMembershipAccepts`, `generatedMembershipPreservesFailure` (trap), `configuredDomains`, `configuredMappings`. |
| Tests/SwiftTLATests/Semantics/FunctionUpdateDomainTests.swift | 50 | C | `EXCEPT` in the IR evaluator. Authored dictionary/array/record updates: `DictionaryKeyInsertionAndRemovalTests`, `ArrayValueTests` (authored tests). |
| Tests/SwiftTLATests/Semantics/InitialBranchFailureTests.swift | 109 | trimmed (1) | `rejectsUnmappedFailure` lost its IR-evaluator column. The `_NativeMachineOperations` column (what generated code throws) stays. |
| Tests/SwiftTLATests/Semantics/ParameterizedAtomicStepTests.swift | — (indirect: `syntaxSource`) | trimmed (1) | `exploresThreeArgumentCartesianActions` lost the `sourceAtomicSteps`/`evaluateClosed` reading. The native graph comparison against a hand-written `CanonicalGraph` stays. |
| Tests/SwiftTLATests/Semantics/PlusCalTranslatorRuleTests.swift | 170 | C | PlusCal labeling rules on `Algorithm`. SwiftTLA does not author PlusCal, and in authored Swift a step may write a field twice. |
| Tests/SwiftTLATests/Semantics/RandomElementExpressionTests.swift | — (indirect: `evaluateClosed`) | C (1) + kept (3) | `.randomElement` in the IR evaluator. Authored: `authoredChoices`, `dependentChoices`. |
| Tests/SwiftTLATests/Semantics/SelectSeqContractsTests.swift | 70 | C | `SelectSeq` in the IR evaluator. Authored `filter` on arrays: `ArrayValueTests` (authored tests). |
| Tests/SwiftTLATests/Semantics/SetChoiceTests.swift | 47 | A (1) + kept (1) | Formal `CHOOSE` in the IR evaluator. Covered by `TypedSelectionTests` (authored `#choose`, including empty-domain traps). |
| Tests/SwiftTLATests/Semantics/SetConfigurationTests.swift | — (indirect: `parsedSpecification`) | trimmed (1 line) | `retainsResolvedTypes` no longer compares with the parsed `TLASpec`'s parameter reference. The rest of it reads IR (whoever deletes IR handles it). |
| Tests/SwiftTLATests/Semantics/SimultaneousUpdateSemanticsTests.swift | 26 | C | An undefined right-hand side in a `TLASpec`. In Swift this is a compile error. |
| Tests/SwiftTLATests/Semantics/StructuredCaseSemanticsTests.swift | 255 | C (3) + kept (7) | IR-evaluator `CASE` (unmatched, overlapping) and deep `firstMatch` specialization. Kept the authored switch tests and both pinned-TLC tests. The TLC CASE test reads a hand-written TLA+ module and never used the DSL. |
| Tests/SwiftTLATests/Semantics/SymbolicConfigurationTests.swift | 67 | C (2) + kept (1) | IR-evaluator membership. Authored: `validatesMembership`. |
| Tests/SwiftTLATests/Semantics/UnboundedSequenceTests.swift | 46 | C (1) + kept (1) | IR-evaluator sequence membership. Authored: `selectedInputAndExport`. |
| Tests/SwiftTLATests/Specialize/ParameterResolutionTests.swift | 184 | C (3) + A (1) + B-rewrite (1) + **B (1, left in place)** + kept (3) | C: `retainsIdentity`, `resolvesParameter`, `rejectsForeignParameter` (parameter binders in IR, and `ParameterReference` identity). A: `rejectsIncompatibleDomain` is covered by `TypedFacadeContractTests.invalidTypedDSLReportsSourceLocalDiagnostics` (wrong-typed `@In`). Rewritten: `separatesParameterAndStateNames` now reads the alias from the authored export's `CONSTANT` line, where it used to come from the IR program. The emitter `fieldIdentities` half was dropped (emitter internal). **B: `rejectsMutableDomain`** is left untouched. No authored test shows what happens to a setting `@In` domain that reads a field. |
| Tests/SwiftTLATests/Specialize/ResolvedConversionRouteTests.swift | 82 | C | Union conversion routes in `IRProgram` publication, on a `TLASpec`-built program. |
| Tests/SwiftTLATests/Specialize/SpecializedProgramBoundaryTests.swift | 152 | C | Specializer publication boundary. |
| Tests/SwiftTLATests/Support/CanonicalTestSpec.swift | 53 | C (kept for the B tests) | Removed `loweredSourceSpecification` and `Algorithm.withFormalDeclarations` (no users). `canonicalTestSpec` stays only for the B test `SymbolicActionExportTests.rejectsMutableFairnessDomain`. Delete it together with that test. |
| Tests/SwiftTLATests/Support/IRExprTestSupport.swift | 78 | C | `compiledValue`/`initialValues`/`renderedInitialValue`/`nativeWitnessSource` deleted. The two non-DSL helpers that other tests use (`projection`, `value(_:in:)`) moved to `Support/TLAStateProjectionSupport.swift`. |
| Tests/SwiftTLATests/Support/ScheduledActionFixtures.swift | 45 | C | Hand-built scheduled-write `TLASpec`s. Users deleted. |
| Tests/SwiftTLATests/Support/TestSupport.swift | 447 | C (2 helpers) | Removed `syntaxSource` (returned the parsed `TLASpec`) and the now-unused `syntaxSpecification`. |
| Tests/SwiftTLATests/TypeCheck/CompilerBoundaryDiagnosticTests.swift | 354 | C (6) + kept (9) | Type-checker scope and operand diagnostics on `TLASpec`, and parser facts of `Algorithm`. The 9 authored-source diagnostics stay. They still read through `parseForExpansion`, so slice 6 must move them to `Gate.check`. |
| Tests/SwiftTLATests/TypeCheck/LexicalScopeBoundaryTests.swift | 176 | C | Binder-scope sealing in the type checker and specializer, all on `TLASpec`/`ScheduledActionFixtures`. |
| Tests/SwiftTLATests/TypeCheck/MathematicalIntegerDomainTests.swift | 34 | C | IR-evaluator membership without enumeration. |
| Tests/SwiftTLATests/TypeCheck/NativeTypeDiagnosticTests.swift | 600 | C (19) + kept (11) | Type-checker inference and diagnostics on `TLASpec`, including deep-nesting worklists. Authored type errors are Swift's own: `ModelPropertyDiagnosticTests`. The 11 kept tests use `SourceTypeResolver` (TypeCheck internals), not the DSL. |
| Tests/SwiftTLATests/TypeCheck/SignedIntegerSemanticsTests.swift | 154 | C (4) + kept (1) | IR-evaluator `\div`/`%`/operand order. The authored export of Swift `/`, `%`: `TypedSignedArithmeticRenderingTests.checkedSwiftDivision`. TLC agreement: `AuthoredIntegerArithmeticTests` (pinned TLC). |
| Tests/SwiftTLATests/TypeCheck/SymmetryDomainAdmissionTests.swift | 157 | C (5) + **B (2, left in place)** | C: raw `TLAValue`/composite/`FormalSet` members and `Expr` views. An authored `@Symmetry` must be a model-value enum, so its members are atomic and distinct by construction. **B: `independentDomainsCannotOverlap` and `configuredMembersMustBeNonemptyAndAtomic`.** I found no check on the authored path (`SymmetryReader`, `Model.Symmetry.accepts`, export) that refuses two configured settings `(left, right)` that share a member, or an empty configured group. Only `TLASpec+Symmetry.swift` checks this today. This is a behaviour gap to decide, not a test to delete. |
| Tests/SwiftTLATests/TypeCheck/TypedCollectionOperatorTests.swift | 501 | C (7) + kept (10) | Raw-value diagnostics, and typed-facade (`Expr`) evaluation through the IR evaluator. Authored: `generatedMachineUsesTypedCollectionOperators`, `generatedMachineFoldsEveryPositionFromTheRight`, `contextualCollectionAccessExecutesNatively`, `divisionByZeroStops`, and `SetConfigurationTests` (set member collisions). |
| Tests/SwiftTLATests/TypeCheck/TypedFiniteConstantTests.swift | 60 | trimmed (1) | Renamed to `exportsAClosedFiniteSetSettingUnderALegalName`. It lost the `TLASpec.constants` and IR half. The authored export checks (legal alias, `CONSTANT`, `ASSUME`) stay. |
| Tests/SwiftTLATests/TypeCheck/TypedSelectionTests.swift | 387 | A (1) + kept (25) | `missingSelectionFailsDuringEvaluation` (IR-evaluator empty `CHOOSE`) is covered by `closedMissingSelectionStopsOnSend` and `closedMissingSelectionStopsDuringChecking` (authored traps). |
| Tests/SwiftTLATests/TypeCheck/VariantCaseLiteralTests.swift | 78 | C | Type checker and specializer on variant record literals. |
| Tests/SwiftTLATests/TypeCheck/WriteCanonicalizationTests.swift | 203 | C | Action-key identity of scheduled writes (`Algorithm`, `ActionExpr`). |
| Tests/SwiftTLATests/TypeCheck/TypedActionParameterTests.swift | — (indirect: `syntaxSource`) | trimmed (1) | `finiteBoundCallsRejectMissingOrChangedInvocation` lost the varied `AtomicStep`/IR/emitter half. The authored variants (wide `Int` members exported with `ConfiguredInt64`) stay. |
| Tests/SwiftTLATests/Values/ArrayValueTests.swift | 293 | A (7) + kept (9) | IR-evaluator and typed-facade array search, map/filter, composition, writes and fold order. Covered by the authored tests in the same file: `generatedArrays`, `appendedElementRead`, `sequenceEditBounds`, `sequenceReadOperation`, `firstOverflowInSequenceOrder`, `outsideArrayStops`, `zeroDivisorStops`, `foldOverflowStops`. Also `TypedCollectionOperatorTests.generatedMachineFoldsEveryPositionFromTheRight`. |
| Tests/SwiftTLATests/Values/FormalValueEqualityTests.swift | — (indirect: `compiledValue`) | C (2) + kept (1) | Extensional equality in the IR evaluator. |
| Tests/SwiftTLATests/Backends/Swift/HelperFunctionContractTests.swift | — (indirect: `syntaxSource`) | C (1) + kept (8) | `helpersBecomeDefinitions` read `FormalOperatorDefinition`s off the parsed `TLASpec`. Authored helpers: `machineAgreesWithTheSwiftHelpers`, `exportBindsEachClosure` and others (kept). |
| Tests/SwiftTLATests/Checker/TemporalConjunctionCompilationTests.swift | — (indirect: `canonicalTestSpec`) | trimmed (2) | Removed the `canonicalTestSpec`/IR halves. The authored export, macro declarations and generated `temporalProperties()` halves stay. |
| Tests/SwiftTLATests/Checker/TemporalPopulationTests.swift | — (indirect: `NamedTemporal`/`ActionBinding`) | C (2) + kept (3) | Temporal binder substitution, and a mutable population on a hand-built spec. Authored per-member temporal claims: `checksEachMember`, `retainsCounterexample`, `exportsAuthoredProperties`. |
| Tests/SwiftTLATests/Semantics/ActionDeclarationBindingTests.swift (definitionOrder) | 38 | C | Tests compiler-internal SourceActionDeclarations.resolve with a hand-built NamedAction; consumers() and configuredTransitionLabels kept (consumers still reads model.program IR: not DSL, left for IR slice) |

## Round 2: tests that read the IR or the old parser

Verdicts as in round 1: A covered elsewhere (deleted, cover named); B behaviour stays (rewritten through the
checked model, `Gate.check`, `CheckedTurn` export or generated code); C tests only the old passes (deleted).
"Trimmed" means the IR half of a test went and its checked, export, machine or generated half stays.
Identity checks now read the generated `_compilationIdentity` (`generatedIdentity(of:)` / `generatedIdentity(in:)`
in `Support/TestSupport.swift`) instead of `program.identity`.

| File | Verdict | Notes / cover |
|---|---|---|
| Backends/Swift/GeneratedProcessLocalInvariantTests | B | Checked claims, role `.invariant`. |
| Backends/Swift/GeneratedRestrictedProcessDomainTests | B | Checked process family domain `.members` of `.set(.int)` + machine run. |
| Backends/Swift/GeneratedAtomicUpdateProofTests | B + trimmed | Copy test rewritten on checked assigns; identities from generated code. |
| Backends/Swift/GeneratedGuardedChoiceProofTests | trimmed | IR structure gone; generated `_visitSuccessors*` must call `_authoredStep(`. |
| Backends/Swift/GeneratedSkipFrameTests | B | Checked fields/actions + exported `UNCHANGED value`. |
| Backends/Swift/NativeClaimBindingTests | B + C | Emitter runs on the real model; hand-mismatched surface cases C. |
| Backends/Swift/NativeCodeGenerationTests | trimmed + C (3) | C: `ordersMatchingPayloadEnums`, `modelValuesAreResolved`, `nestedTypeDeclarations` (emitter `CompiledValueType` internals). |
| Backends/Swift/SwiftRecordOperationTests | trimmed | Checked halves cover the dropped `variableTypes`. |
| Backends/Swift/SwiftRecordTypeTests | C (2) | `preservesDeclaredUnionFields` (gate refuses `OneOf<Int,Bool>`: GateTests `UnionGateTests.invalidUnionsAreRefused`), `preservesUnresolvedFields`. 8 `SourceTypeResolver` tests left (resolver still feeds the surface). |
| Backends/TLA/ParameterDeclarationNamesTests, StateDeclarationNamesTests, PropertyDeclarationNamesTests | B | Checked names, export CONSTANT lines, generated identity. |
| Backends/TLA/CompilerPipelineCanonicalizationTests | B + C (1) | C: IRExpr occurrence test. |
| Backends/TLA/ConfiguredProcessExportTests | B | Field type from checked model. |
| Checker/ScopedInvariantTests, ProcessFairnessExemptionTests | B | Checked model / export / fairness groups. |
| Frontend/AuthoredInvariantWitnessTests, StructModuleNameTests, ActionHeaderAgreementTests | trimmed | Export / surface halves cover. |
| Frontend/SourceLayoutIndependentOutputTests, LibraryDeclarationTests | B | Generated identity. |
| Frontend/PrimitiveTypeOwnershipTests | trimmed | Gate refuses the first two models; gate field type for the shadowed qualifier. |
| Frontend/SpecificationSourceAuthorityTests | B (3) | `Gate.check(declaration:)`. `SourceDeclarationTypes` tests left (one expects `CompiledValueType.diagnostic`). |
| Frontend/LinkedProcessWitnessExpansionTests | B + C (1) | C: `ownedTurnIdentity` (IR/surface cross-check). |
| Lower/ProcedureLoweringTests, LexicalBindingTests | trimmed | Dead IR helper / formal-name lookup gone. |
| Semantics/ActionDeclarationBindingTests | B | Checked fairness + exported `WF_vars(putSecond)`. |
| Semantics/AssignmentFamilyTests, DependentInitializationOutputProofTests, InitialBranchFailureTests | B | Failure sites are checked field indices. |
| Semantics/KeyTypeParameterTests | B + **gap** | Ordering/arithmetic over keys -> `gateRefusals` non-empty. **`chooseOverKeysRejected` left**: only the IR diagnostic refuses it (D3 gate rule). |
| Semantics/SequenceIndexConversionTests | A (1) | Cover: `authoredSequenceAliasSurvivesRotation`. |
| Semantics/SetConfigurationTests | trimmed + A (1) | `parsesQualifiedConstructor` covered by `TypedEmptySetTests.preservesExplicitElementType`. |
| Semantics/IntegerRangeMembershipTests | trimmed | Machine and export halves stay. |
| Semantics/OneStepBodyTests | B + C (1) | C: `rejectsDifferentBodyAtSameTurn`. Runner counts from checked actions. |
| Semantics/ParameterizedAtomicStepTests | B | Literal domain type via checked parameter. Duplicate-member count was IR `literalMembers` (C); Swift `Set` and TLA `{1,1}` dedupe natively. |
| Semantics/StructuredCaseSemanticsTests | C (5) | **Round 1 bug**: round 1 deleted `makeEvaluator` but left 5 callers. Deleted (IR evaluator); the pinned-TLC tests in the file cover the behaviour. |
| Specialize/ParameterResolutionTests | B (2) | Checked settings; mutable setting domain refusal through `gateRefusals` (was hand-built `TLASpec` + `IRProgram`). |
| Specialize/ProgramStructuralOccurrenceTests, TypeCheck/BinderScopeCheckTests | C | Pure IR. Deleted. |
| TypeCheck/TypedEmptySetTests | trimmed | Gate halves cover. |
| TypeCheck/ParameterizedWriteIdentityTests | B + A (1) | `clonedBranch` covered by `repeatedWritesAndFailureOrder`. |
| TypeCheck/SupersededFieldIdentityTests | B | Checked assigns. |
| TypeCheck/IntegerRangeDomainEqualityTests | trimmed | IR evaluator half C; formal side checked only via TLC comparisons. |
| TypeCheck/NativeTypeDiagnosticTests | C (2) | `CompiledTypeContext` and old `ParserSession`. 9 `SourceTypeResolver` tests left. |
| TypeCheck/CompilerBoundaryDiagnosticTests | B (1) | Hashable payload enum: checked field type `.enumeration("Message")`. Diagnostic halves still use `parseForExpansion`. |
| Values/EnumEncodingTests | C | Probed `CompiledTypeContext`; enum encodings on the gate side: `GateTests/EnumEncodingTests`. |
| Support/ActionDump.swift, TestSupport `DeclTable`/`CompiledActionCatalog` extensions | C | No callers. |
| Support/ConfiguredInt64CheckingView.swift | B | Builds its diagnostic directly, no `CompiledValueType`. |
| Benchmarks/CompilerGrowthBenchmarkTests | B | Stage `lowered` -> `checked`: times `Gate.check`, counts checked actions/statements. No script reads the old output. |

Still reading old-pipeline types, on purpose:
- `parseForExpansion` callers that test the emitter (`SwiftEmitter`, `MacroCompilation`, `generatedMemberSource`) or
  the macro-boundary diagnostics. At risk when `ModelParser` goes, because their message lives only in
  `Sources/Compiler/Frontend`: HelperFunctionContractTests body/parameter rules, OutputsOnlyParentTests
  ("Outputs require independent @Action"), "Declare a state property or an @Action", RecursiveDataContractTests
  ("has no finite domain of all its values"), VariantPatternContractTests, CompilerBoundaryDiagnosticTests.
- `executionReport` tests (SequentialRunToCompletionTests, ArraySortingAlgorithmTests, AuthoredRunToCompletionTests):
  `MachineExecutionReport` is computed from `MacroCompilation`.
- `SourceTypeResolver` tests (SwiftRecordTypeTests, NativeTypeDiagnosticTests, RecursiveDataContractTests,
  AuthoredSourceParsingTests deep nesting) and `Values/CompiledValueOrderingTests` (`CompiledValue`): they go with
  those types.
- SymmetryDomainAdmissionTests / CanonicalTestSpec: round 1 B gaps, unchanged (D3).
