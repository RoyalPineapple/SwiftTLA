# Slice "expressions": where the Swift emitter renders lowered IR

Entry points into the IR expression renderer (`SwiftEmitter.expression(_:state:substitutions:)`,
`nominalSetElements`, `booleanExpression`, and through them `resolvedCall`/`operatorDeclaration`, the
`_nativeOperatorBody<n>` helper copies and `SwiftLowering`), from outside `SwiftEmitter.swift`:

| # | Kind | Site | What it renders | Author's Swift to call instead |
|---|------|------|-----------------|--------------------------------|
| 1 | Refinement mapping | `SwiftEmitter+Refinement.swift` `generatedRefinementValue` (via `refinementDeclarations`) | each field of a refinement whose getter uses `formalProjection(...)` or passes `position:` | the author's `@Refinement` getter, through `_swiftTLAProjectAuthored` (a position variant for a family target); `formalProjection` converts by formal value at run time |
| 2 | Setting `@In` | `SwiftEmitter+Configuration.swift` `_validateConfiguration` | `setting ∈ domain` | a static domain method the macro writes from the author's `@In` text |
| 3 | Action/claim domains | `SwiftEmitter+Machine.swift` `actionDomain` (fairness `eachAction`, `eachActionGroup`), `SwiftEmitter+AuthoredTemporal.swift:37` (temporal parameter without `@In`) | a binding's lowered domain | `_swiftTLADomain_<method>_<i>()` / the finite domain of a Bool or enum parameter |
| 4 | Fairness projections | `SwiftEmitter+Machine.swift` `fairnessDeclarations` (`condition.projection`, `condition.preserved`) | `on:` / `preserving:` values before and after | a method the macro writes from the author's `on:`/`preserving:` text (or the `@Fair(on:)` key path) |
| 5 | Starts | `SwiftEmitter+Machine.swift` `initialStateSource`, `initialChoice`, `initialOffer` | value starts a choice reads, `#anyOf` domains, random subsets, membership tests, hidden (process) starts | the author's start / `_swiftTLAStart_<field>` and a domain method per `#anyOf`, family positions from `processFieldStart` |
| 6 | Helper copies | `SwiftEmitter.swift` `sharedHelperDeclarations`/`ownerWriterDeclarations`, `operatorDeclaration`, `SwiftLowering.swift` | `_nativeOperatorBody<n>` copies of helpers reached from 1-5 | none: they go when 1-5 stop rendering |
| 7 | Boolean trees | `SwiftEmitter+Boolean.swift` | `_predicate<n>` trees, only from the renderer | deleted with the renderer |

Process saved values / kept locals reach the renderer only through 5 (hidden starts without `processFieldStart`).
Claim quantifiers reach it only through 3 (temporal bindings without a domain method).

## Progress

1. **Refinement** (done). The emitter always calls the author's getter through `_swiftTLAProjectAuthored`. A family
   target built with `position:` gets its own `_swiftTLAProjectAuthored(_:from:_:)` (no storage argument) that takes the
   positions the getter wrote (`_swiftTLAPosition`) into `_machineForRefinement(_:position:)`. `SwiftTLA.formalProjection`
   is no longer a placeholder: it rebuilds the value in the receiving type by formal value (`TLAValueConvertible` ->
   `TLAValueType.init(formalValue:)`) and traps on a value the receiving type cannot hold (it threw before).
   Deleted: `generatedRefinementValue`, `refinementConversion`, the non-authored `_swiftTLAProject` (both forms) in
   `ModelInitializers`, and the runtime `_refinementMapping`, `_refinementString`, `_refinementInteger`,
   `_refinementCase` (3), `_refinementField` (2), `_nativeRefinementRawValue`, `refinementRawValue`.
2. **Setting `@In`** (done). The macro writes `static func _swiftTLASettingDomain_<name>(contains:)` from the setting's
   `@In` text (`StructModelSyntax.domainFunctions`); `_validateConfiguration` calls it.
3. **Domains** (done). Temporal parameters without a domain method use the finite domain of their type. Fairness for
   each value reads the author's domain method on `self` in `fairnessConditions()`; a member's or an owner's static
   fairness calls `<domain method>_fixed(<settings>)`, a static form the macro writes for `@Fair` actions and process
   families, with every setting as a parameter. `actionDomain` is deleted.
4. **Fairness projections** (done). The macro writes `var _swiftTLAFairness_on_<rule>` /
   `_swiftTLAFairness_preserving_<rule>: AnyHashable` from a `@Fairness` getter's `on:`/`preserving:` text; an action's
   `@Fair(on: \Self.x)` reads `x`. `GeneratedSurface.FairnessProjection` lists them in source order; each IR condition
   with a projection takes the first unused rule with the same action, strength and kinds of value.
5. **Starts.** Done: a process family's hidden start (positions, kept values, waiting flag) is
   `SwiftTLA._familyStart(<author's family domain on _model>, <entry>)`, no longer the lowered start map; a procedure's
   frame stack starts `[]` and a slot at its type's default (`procedureSlot` with no frame), per member for a family.
   Not done, and blocked on a decision (below): Needs a redesign, not a port: `#anyOf` in a start should take a choice cursor as `#oneOf`
   does (`_anyOf(values, choices:)`), and `_initialStates` should run the author's init under it, as steps run under
   `_AuthoredCursor`. That replaces `initialStateSource`'s IR ordering (`domainReads`, `needed`), random subsets, the
   membership test of a supplied start and the family start map. Until then the renderer, `SwiftLowering` and the
   helper copies stay, reached only from starts.

## Decided: a fault in a start traps (was the blocker)

Today `initialStateSource` evaluates every `#anyOf` domain, and every start value a domain reads, as lowered IR with
checked arithmetic, inside `_checkedInitialValue(at:projectingBefore:)`. A fault (overflow, division by zero, a
sequence index out of range) becomes a thrown `InitialEvaluationFailure(site: .initializer(n), failure:)` with the
formal bindings before it. Running the author's own `init` under a choice cursor (the design in item 5) makes the same
fault a Swift trap in the author's code, as a fault in a step already is. Tests that assert the thrown failure on a
model: `Tests/TestingTests/ConfigurationAdmissionTests.swift`, `Semantics/InitialBranchFailureTests.swift`,
`Semantics/CollectionDomainTests.swift`, `Semantics/AuthoredStateLoadingTests.swift` (`CheckedOfferStart`),
`Checker/InitialFailureBehindConstraintTests.swift`, `Checker/RecordedInitialStateTests.swift`. Either they become
exit tests (`#expect(processExitsWith:)`) that check the trap and its breadcrumb, or starts keep a second evaluator.
The rule "never regenerate author logic" says the first; it changes what an author sees for a start fault, so the
lead decides. `InitialEvaluationFailure`'s other users (UpstreamParity, TLAExport) keep working for the export path.

Plan once decided:
- runtime: `_anyOf(values, start: _InitialChoices?, selected: Value?) throws -> Value` (written order for an array,
  `_authoredDomain` order otherwise; `selected` must be a member; an empty domain throws a no-start error the loop
  turns into `continue`; `start == nil` and no selection keeps today's precondition failure);
- macro (`ModelInitializers.StartArguments.constructor`): the choice init takes `_swiftTLAStart` and throws; each
  `#anyOf` becomes `try SwiftTLA._anyOf(<values>, start: _swiftTLAStart, selected: _swiftTLAChoice_<field>)`, defaults
  included (no `_swiftTLAStart_<field>` for a choice); `_swiftTLAValue_<field>` inputs go; the public init forwards
  with `try!` and no start;
- emitter: `initialStateSource` becomes one `repeat { begin; do { _model = try Model(_swiftTLAStart: _choices, ...) }
  catch is NoStart { continue } ... } while advance`, with `_selectedInitial`/`_saved` passed as selections; delete
  `initialChoice`, `initialOffer`, `initialFailureBindingsSource`, `selectedInitialRead`, `hasRandomSubsetInitializer`
  (struct models cannot write a random subset);
- then delete `SwiftEmitter.expression` and everything only it reaches (most of `SwiftEmitter.swift`,
  `SwiftEmitter+Boolean.swift`, `SwiftLowering.swift`, `sharedHelperDeclarations`/`ownerWriterDeclarations`,
  `NativeExpressionFragments`, `IRExpr+DictionaryKeyChange.swift`).

Done (1 Jan): the lead chose the trap. The plan above is in; the six test files check the trap in a child process
(`#expect(processExitsWith: .failure)`), so a faulting start can never come out as a held check.
`InitialBranchFailureTests` calls the runtime's `_checkedInitialValue` directly and stays as it was.
`sharedHelperDeclarations`/`ownerWriterDeclarations` stay as two one-liners: they still emit the rank, conversion,
formal-value and comparator helpers the state walk and the union code ask for, none of them an author expression.
`NativeTypeDeclarations` still walks the IR's expressions to find the types to declare; that is the type slice's.
