# SwiftTLA design • Testing invariants on state, models and machines

**Shipping directive for the compiler owner** — Implement typed `satisfies` on the generated state and the other evaluation contexts below. Developers write their requirement once as a normal Swift computed property. They can test deliberately good and bad values before writing any actions. The checker and every generated entry point execute the same authored predicate. Deliver the compiler changes, generated clients, runtime integration, regression tests and authoring documentation together.

The API answers “does this value satisfy this invariant?” The existing `#check` answers “does the invariant hold throughout the requested exploration?” Keep that distinction visible in completion, diagnostics and examples. A value can violate a requirement even when the machine can never reach it.

Related decisions are in the [compiler handoff](SwiftTLA-one-gate-handoff.md) and [linked composition design](SwiftTLA-linked-abstraction-design-0.3.md). The latter supersedes earlier examples that exposed private linked fields. Compiler proofs remain shelved. Do not introduce a second executable semantics, separate expression interpreter, duplicate authored predicate or alternate authoring syntax.

## 1. Developer experience

Use an action-free model as the primary downstream client. This is the target product syntax.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Seat {
    public private(set) var pending: Set<Int> = []
    public private(set) var booked: Set<Int> = []

    @Invariant public var oneSeat: Bool {
        booked.count <= 1
    }

    @Invariant public var exclusiveReservation: Bool {
        pending.count + booked.count <= 1
    }
}
```

A client imports the model module and Swift Testing. Generated access must work without `@testable`, internal loader names or a machine constructor.

```swift
@Test func reservationsCompeteForTheSameSeat() {
    let empty = Seat.State()
    let sold = Seat.State(booked: [1])
    let held = Seat.State(pending: [1])
    let competing = Seat.State(pending: [1], booked: [2])
    let twoPending = Seat.State(pending: [1, 2])
    let soldTwice = Seat.State(booked: [1, 2])

    #expect(empty.satisfiesAll)
    #expect(sold.satisfiesAll)
    #expect(held.satisfiesAll)
    #expect(competing.satisfies(.oneSeat))
    #expect(!competing.satisfies(.exclusiveReservation))
    #expect(!competing.satisfiesAll)
    #expect(twoPending.satisfies(.oneSeat))
    #expect(!twoPending.satisfies(.exclusiveReservation))
    #expect(!soldTwice.satisfies(.oneSeat))
    #expect(!soldTwice.satisfiesAll)
}
```

The developer can see why a single booking invariant misses competing reservations. The same test remains valid after actions are added. On a running machine the same value query works with `machine.state.satisfies(.oneSeat)` and `transition.after.state.satisfies(.oneSeat)`. No implicit exploration, state search, admission check or selection of a legal start occurs.

For a real model that has settings, supply them once where the getter needs a complete owner.

```swift
let state = TicketOffice.State(booked: [1, 2])
let settings = TicketOffice.Configuration(reserveFirst: true)
#expect(!state.satisfies(.oneSeat, configuration: settings))
```

The key constraint in this example is that `TicketOffice.reserveFirst` is a stored Swift `let`. The current getter reads only `booked`, yet creating a legal Swift value still requires that setting. Section 4 specifies how to minimize the user inputs without faking a value.

## 2. Public API contract

Use one Swift name at every layer. The receiver supplies its actual context. The compiler generates the available, typed invariant identifiers for that receiver. Swift completion should show exactly what can be evaluated.

| Expression | Meaning |
| --- | --- |
| `state.satisfies(.oneSeat)` | Evaluate a selected state invariant with no extra inputs where the one callable implementation is available from State alone. |
| `state.satisfies(.withinCapacity, configuration: settings)` | Evaluate from the supplied state and actual typed settings. No hidden defaults. |
| `model.satisfies(.withinCapacity)` | Read the existing authored value directly, including its settings. Only claims valid on an ordinary model value are exposed. |
| `try snapshot.satisfies(.resultCorrect, configuration: settings)` | Evaluate a claim that needs stored process position or other execution state. Omit configuration when the snapshot already contains it or the model has none. |
| `try machine.satisfies(.canProgress)` | Use the current complete snapshot, real configuration and generated action-enabledness context. No step is committed. |
| `state.satisfiesAll` | All declared invariants for the receiver's model are present and evaluable from the state alone. Return their conjunction. |
| `state.satisfiesAll(configuration: settings)` | The same full set with required settings supplied. |
| `try machine.satisfiesAll` | All current-state invariant obligations for that machine, including composed member and built-in safety checks that are defined on that snapshot. |

**Selection.** Use the Swift property name for `.oneSeat`. A `@TLAName` alias changes formal spelling only. Reuse checked identities for evaluation, source location, existing report lookup and trace presentation. Disallow string names, dynamic key-path lookup and a generic public “evaluate any property” escape hatch. A typed selector from a different owner or a selector of the wrong kind must fail at compile time.

**Generation.** Use a nested model-specific invariant selector or typed tokens with member lookup. Share a selector type when the sets coincide. Use distinct receiver capabilities where they differ. Avoid one public type per property. Do not take the existing all-purpose `Machine.Property` indiscriminately. It can include goals, temporal claims and synthetic failures. Give contextual dot lookup a single unambiguous overload for a given call shape. Empty eligible sets generate no unusable enum or overload. Keep generated helpers outside the authored field reader and the nested State field macro's stored-field list.

**Access control.** Public guarantees may reference private fields. They must work through a public typed query without publishing those fields or private implementation helpers. Respect authored access and enclosing model visibility. Preserve current `#check` selection behavior. An aggregate cannot silently drop a private or ineligible invariant. If the full conjunction cannot be offered at the receiver's access level, omit it there. Diagnose actual generated-name collisions at the authored declaration, with an actionable message. Avoid leaking generated implementation names into public API.

**Aggregation.** Provide `satisfiesAll` only for a nonempty, complete set at the requested layer. Never offer an aggregate over an eligible subset under that name. A scalar query reads just the requested getter. An aggregate evaluates its full set in stable declaration and member order using the existing invariant selection machinery, preserving error behavior. Do not evaluate unselected claims, constraints or goals. There is no “all true” answer for missing context. Direct evaluation is independent of the last `#check` selection.

**Errors.** A defined predicate returns Bool. Emit a throwing entry point where the underlying load or evaluation can throw. Preserve the earliest actual error, including configuration mismatch and unavailable machine context. A user-authored Swift trap retains its Swift behavior in a direct getter. Never translate a trap into false or an unavailable claim into true. Keep crash isolation and diagnostics in `#check`. Test intentional traps using the existing child-process harness. Document why a hand-built invalid value may expose a partial predicate.

**Scope.** The first public API covers authored Boolean invariants. A reachability predicate being true at one supplied value says nothing about reachability. Keep `@Reachable`, `@Constraint`, `@Assumption`, action constraints, temporal requirements, refinement and step-local assertions distinct. The internal dependency analysis may serve those callers without changing their public meanings. Do not add a standalone checker or overload `#check` to enumerate arbitrary states.

## 3. Resolve dependencies once

The compiler resolves symbols. CheckedModel owns the structured result. SwiftGeneration consumes this information to choose the receiver and arguments. TLAExport continues to translate the same checked claim. No second parse of a getter, string scan, or inference from a particular run.

Maintain two separate facts for every authored claim.

1. **Semantic inputs** are the conservative set of values a predicate may read, including through other helpers. These drive admissibility, analysis and useful diagnostics.
2. **Evaluation requirements** are the values and runtime services needed to call the single Swift implementation. These include everything needed to construct a valid owner. A getter can have fewer semantic inputs than its current Swift receiver needs.

Use existing IDs and path components. Record the owner and claim identity, role, Swift and formal names, authored location, local field and setting IDs, owned role paths, any process position and carried data, action availability queries, observed effects and scheduler dependencies. Retain the origin of each requirement so diagnostics can show a short chain. Use exact source identities only for diagnostics, never for semantic order or equality. The shape can be a derived table alongside checked claims. Avoid repeating large sets in every generated declaration.

### Algorithm

* Walk checked expression nodes including arguments, local bindings, conditionals, switch arms, closures, projections and quantified bodies. Bind references by ID. Include both sides of branches even if one is cold in today's examples. A constant is context-free only if its initializer is context-free.
* Start with direct reads and helper calls. Reuse [readFields and calledHelpers](../../Sources/CheckedModel/Model+Agreement.swift), [helperReads](../../Sources/CheckedModel/InitialOrder.swift), and [helperQueries](../../Sources/CheckedModel/EnabledActions.swift). Extend the existing transitive calculation to the additional categories. Prefer one shared implementation that continues serving initialization and enabledness.
* Propagate helper summaries through calls to a fixed point. Map formal inputs back to their actual arguments. Respect lexical shadowing and nested owned paths. For recursion use monotone unions over finite declaration identities. Widen an unbounded path to the relevant complete owner. A cycle must terminate deterministically.
* Preserve provenance when lowering process positions, conditionals, observed effects, synthetic fields and moved members. A stored program counter in the checked representation is not necessarily a user field on State. An `isEnabled` read needs a live enabledness context even when its arguments are literals.
* Classify the claim against the receiver capabilities in section 2. Resolve declaration-only versus linked-module facts consistently in plugin and standalone generation. An unresolved valid dependency disables only the narrower accessor. Do not make a valid model fail just because the narrowest call cannot be generated. Forbidden private reads across a link are a separate authoring error.
* Emit in stable order. No runtime reflection, global cache of mutable declarations or hidden flags for tests.

| Predicate | Semantic inputs | Safe receiver |
| --- | --- | --- |
| `booked.count <= 1` on the action-free Seat | booked | State, model and complete machine |
| Same predicate on configured TicketOffice | booked | State with configuration for a full owner load, or State alone when a shared extracted body supports it |
| `remaining >= 0` via `remaining = capacity - booked.count` | booked and capacity | Configured state, model or machine |
| `position != .finished || validResult` | position plus inputs of validResult | Complete snapshot with settings or machine |
| `isEnabled(.retry)` | Action query and transitive action dependencies | Machine with existing enabledness resolver |
| `resolution.pending == (inspection.phase != .idle)` | Two owned member paths | Complete typed owned state when reconstructible, otherwise composed machine |
| `confirmed <= bell.presses` | Parent receipt history and owned bell | Parent state or machine, without reading the linked chime |

## 4. One executable predicate

### Use the existing getter now

The supported path today loads a Swift value once from stored data and invokes its compiled getter. See the [loading initializer](../../Sources/ModelExpansion/ModelInitializers.swift), [Swift emitter](../../Sources/Compiler/Backends/Swift/SwiftEmitter+Machine.swift), [runtime load and enabledness](../../Sources/SwiftTLA/Runtime/AuthoredStep.swift) and [generated CheckVerdict](../../Sources/SwiftTLA/Engine/CheckVerdict.swift).

Factor the existing invariant dispatch into a typed shared operation. If the caller already has an authored value, call its getter directly. Otherwise materialize the value using the existing loading initializer with the actual required state and settings. Batch evaluation reuses the loaded value or error. The generated accessor selects the same operation as `violatedInvariants(checking:atLevel:)`. Keep selecting by ID before evaluating a getter. Keep typed single-property calls simple and allow specialization.

```text
Seat.State.satisfies(.oneSeat) ── load the supplied value ─┐
model.satisfies(.oneSeat) ─────── use existing Swift value ├─► one authored getter
machine / #check ──────────────── reuse snapshot load ─────┘
```

Never call `makeMachine(initial:)`, enumerate legal starts, dispatch an action, enforce a constraint or repair the supplied value. The state intentionally containing two bookings must still be evaluated. Preserve the special loader that avoids rerunning an authored start initializer. Audit Swift stored-property defaults and `#anyOf` separately. Use the existing guarded construction context where required. If a standalone load would run an unsafe default or choose new data, provide the safe complete context and describe the limitation. No placeholder settings, unsafe memory, fabricated positions, empty queues or invented member values.

### Minimize inputs without duplicating code

Keep the existing Swift 6.2 client and pinned SwiftSyntax coverage. The current [Invariant macro](../../Sources/Macros/Macros.swift) is a peer marker. [SE-0415](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0415-function-body-macros.md) specifies body replacement, with later implementations for properties in [Swift](https://github.com/swiftlang/swift/pull/87869) and [SwiftSyntax](https://github.com/swiftlang/swift-syntax/pull/3298). Verify the actual supported client matrix, including the plain Swift engine expansion host. A merged upstream change does not establish support on the pinned version.

Exercise a focused downstream fixture with a configured model whose getter reads only one state field. If the supported compiler and macro hosts can replace the original body soundly, extract one canonical Swift implementation and have the authored property, State, model and machine all delegate to it. Preserve helper binding, evaluation order, short-circuiting, traps, isolation and source diagnostics. Do not eagerly evaluate branch-specific helpers as arguments. Do not copy the existing body into State while leaving an independently compiled equivalent body in the model.

If that transformation cannot work on supported hosts, ship the getter-backed API using actual configuration where necessary. Preserve the zero-extra-input spelling on unconfigured state models. Do not raise the toolchain floor, introduce parallel implementations by Swift version, or stall the feature for a new macro capability. Record the concrete compiler diagnostic and the resulting supported API in the implementation report.

## 5. Composition and the meaning of a complete value

The composition owner is implementing the strict I/O boundary in parallel. Agree on generated type names, roles and claim IDs before touching shared files. The compiler owner owns the query API and selector generation. The composition owner owns member storage, message routing, removal of cross-link reads, safety observation and concrete replay.

**Owned members.** Expose recursively typed state for the parent's own declared fields and owned children. A computed projection over existing member storage is sufficient. Keep the existing heterogeneous [SystemSnapshot and scheduling](../../Sources/SwiftTLA/Checker/SystemMachine.swift) and [typed recovery](../../Sources/SwiftTLA/Checker/SystemMembers.swift). Reuse generated loading for each role. A projection must be independently constructible when it contains every input the predicate needs. Do not equate public state with a full execution snapshot.

Use the actual [ClaimReview](../../Sources/EngineModels/ClaimReview.swift) as the example. Cross `inspection.phase` in {idle, reachability, invariant, temporal} with `resolution.pending` in {false, true}. Its `exactlyOneReview` must hold on exactly four of eight supplied combinations. Include a parent state in which each child satisfies its local rules but the parent relation fails. Verify that a parent action which updates one child and then the other is checked only after the entire owned step settles. Direct accessors never add observers, assertions on mutation or automatic enforcement between those calls.

**Linked members.** Generated public state may expose the parent's own record of real sends and replies. It must not expose a path to the linked member's private fields, private status or internal invariant selectors. Generate no `state.chime.heard`, `state.chime.satisfies(...)` or replacement for `look`. The child still exposes its own API when tested as a model in its own right. A parent query uses its real recorded values at that instant. An in-flight reply must not appear delivered. Keep queue eligibility, refusal and capacity checks in the existing system machinery. Preserve opaque whole-member transfer for refinement.

**Full composition.** A complete machine evaluation may aggregate the existing role-qualified member results and built-in safety checks internally. Keep the scope of any public aggregate explicit. If providing its result would create a new channel into linked private state, expose that composed result through the existing checker report only. Never infer all-member validity from parent state alone. A partial public projection with linked children receives no full-system `satisfiesAll`. A parent-only predicate remains available where it can be evaluated from real inputs.

**Snapshot and machine.** Use the actual process position, member values and configuration. Recover the canonical owner through the same route as [SystemMachine checking](../../Sources/SwiftTLA/Checker/SystemMachine+Checking.swift). Because the current `SystemSnapshot` type is shared across systems, use a typed owning wrapper or an owner-bound machine query for composed snapshots. Do not install untyped property cases on the shared erased value. If only a machine can provide a service, put the query only there. Support the typed standalone snapshot where it carries sufficient inputs. Distinguish an individual member's state from a dictionary of copies and retain actual IDs.

**Purity and cost.** No new stored state on the model, public State, snapshot or actor. No changes to hashing, equality, formal projection, Codable layout, snapshot identity, graph size or output ordering. No actor hop to read an existing immutable value. No global mutable evaluation context. Existing enabledness handling remains scoped, including error cleanup. Aggregating N checks on one value must reuse a single load, not reconstruct the system N times. Measure this on a model with multiple claims.

## 6. Integration map

Source map verified against `gate-native` at `d3c4315d` on `codex/one-gate-native`. The branch is being reorganized. Apply these responsibilities at the current integration head. Do not revive a retiring intermediate representation to implement the feature.

| Owner | Change |
| --- | --- |
| Compiler | Use [ModelReader](../../Sources/GateCore/ModelReader.swift) to preserve claim origin, type, role, access and helper bindings. Keep the loader's [storage facts](../../Sources/GateCore/Gate+Storage.swift) distinct from semantic input facts. |
| CheckedModel | Extend [Claim and Model](../../Sources/CheckedModel/Model.swift) and [checked expressions](../../Sources/CheckedModel/Expr.swift) with deterministic dependency summaries shared by consumers. Retain distinction between authored claims, step assertions and generated system requirements. |
| SwiftGeneration | Use [ModelExpansion](../../Sources/ModelExpansion/ModelExpansion.swift), [AuthoredStateMacro](../../Sources/ModelExpansion/AuthoredStateMacro.swift) and the existing [machine emitter](../../Sources/Compiler/Backends/Swift/SwiftEmitter+Machine.swift). Emit receiver-specific selectors as computed members or extensions after stored-field discovery. Route existing checker calls through the same shared getter operation. |
| Engine generation | Keep [MacroExpansionHost](../../Sources/ModelExpansion/MacroExpansionHost.swift) in agreement with the plugin. Regenerate through the repository script. Do not hand edit the generated engine or add a new engine model for a getter. |
| Composition | Reuse existing [system generation](../../Sources/Compiler/Backends/Swift/SwiftBackend+System.swift) and checker-owned snapshot loading. Coordinate ownership with `engine-composition` before editing the same files. Share the authored invariant IDs and dependency path vocabulary with the linked observation plan. |
| TLAExport | Preserve names and the original checked predicate through the existing exporter. A query is Swift API, never a new formal field, action or constraint. Do not substitute query results as constants in TLA+. |
| Testing and documentation | Preserve [#check](../../Sources/Testing/ModelCheck.swift) behavior, trace names, source locations and crash semantics. Add a public package-client test, negative type-check cases, hand-written semantic witnesses and a requirements-first section in the [authoring guide](../../Documentation/AuthoringGuide.md). |

## 7. Required independent tests

Test the requirements against hand-chosen facts before adding actions. One booking and one pending reservation compete even though each collection separately contains only one element. Replacing the sum with two separate bounds must break that test. Derive expected answers from the requirement independently of the getter, the selector and the exporter.

After adding actions, require a witness for an actual reservation and a sale. Exercise a refused second sale and inspect the unchanged state and outputs. In a separate faulty fixture allow a second sale and require the specific invariant failure on its committed state. Select the claim under test so a competing failure cannot mask it. Demonstrate how filtering out the second sale suppresses this witness while the supplied double sale still fails its query. Apply the [compiler handoff](SwiftTLA-one-gate-handoff.md) to edge and progress checks. One snapshot cannot establish either.

1. **Action-free positive and negative values.** Use the Seat client above. Test an empty state, one sold, two pending, one sold plus one pending, and two sold. Expected pairs for `(oneSeat, exclusiveReservation)` are `(true,true)`, `(true,true)`, `(true,false)`, `(true,false)`, `(false,false)`. No actions are needed. Then add actions and repeat those exact tests. Preserve the existing [multiple-start model](../../Tests/TestingTests/ChildProcessCheckFixtures.swift) and its [two-start zero-transition expectation](../../Tests/TestingTests/ChildProcessCheckTests.swift).
2. **Independence of reachability.** A model starting empty with no actions can hold under `#check` while a separately constructed double sale fails its query. Check an invalid supplied value excluded by the initial states or a state constraint without filtering the value out. Test a rejected configuration assumption separately.
3. **Sensitivity to the actual getter.** In a test-only source fixture change `<= 1` to `< 1` in the one authored property. A one-sale hand case must change result in the direct getter, State, model, machine and checker on a reachable one-sale state. Require the exact failed claim and witness. Check generated structure for one predicate body and shared selection. Behavioral agreement alone cannot establish one implementation.
4. **Inputs and shadowing.** Check two settings on the same state. At booked count two, capacity one fails and capacity two succeeds. Cover nested helpers, a recursive helper accepted by the language, shadowed locals, implicit self, an enum payload, optional lookup, collection predicates and a helper that reads a setting on only one arm. A cold division by zero remains cold.
5. **Unavailable receivers.** Compile negative fixtures for a temporal claim, another model's selector, an unsupplied setting, a process position on State, enabledness outside its context, an ineligible aggregate and a parent trying to inspect linked state. Require public client compilation of every advertised spelling. Exercise private implementation details and a formal alias whose Swift name differs.
6. **Initialization, traps and reuse.** Verify that a supplied value bypasses start enumeration and authored initialization. Check stored defaults and a throwing or ambiguous start separately. Evaluating a safe selected claim must not execute a second trapping claim. Exercise selected trapping claims out of process through existing machinery. Compare initial, transition and replayed snapshots and count owner loads on batches.
7. **Composition.** Exercise the eight owned combinations above, an atomic update, an input waiting for delivery, a received reply, a child failure reported with its role and a keyed child. A parent cannot observe a newer child value before receiving a reply. Check the same rules in both standalone and composed generation.
8. **No semantic drift.** On existing ticket, process and linked models compare hand-expected starts, labeled transitions, witness outcomes and report names. Include two distinct actions reaching the same state. Check equality, hashing and state projection before and after repeated calls. Ensure the registered formal predicate and the client query refer to the same claim ID.
9. **Compatibility.** Build a consumer that depends only on the public product, plus the standalone generated engine fixture. Exercise the supported minimum client and current client. Cover equivalent selector names on different model types, generated symbols that could collide and deterministic expansion under repeated builds.

### Evidence to return with working code

Use the repository's guarded focused commands in the implementation worktree. Add named suites for the new dependency, generated-client and semantic cases. Existing focused filters include `ClaimGateTests`, `ChildProcessCheckTests`, `NativeEnablednessTests`, `FullModelInitializerTests`, `InitialBranchFailureTests`, `EngineSourceLayoutTests` and `SystemRefinementTests`. For example, run `scripts/local-validation.sh swiftpm-test ClaimGateTests`. Run the repository's engine regeneration and drift check when generated expansion changes. Verify both registered macro hosts, lint, documentation examples and a downstream import. Preserve the existing host controls and ongoing validation. Direct TLC requires the existing separate owner authorization. Report local evidence separately from hosted CI.

Ship the complete supported API through the actual Swift client and generated engine paths. Include the revision, code and documentation paths, exact passing and failing commands, supported receiver matrix, toolchain findings and any real exclusions. Coordinate integration with the existing compiler migration. Do not pause after dependency work, a macro experiment or an example. No unrelated merges, external publication or compiler proof work are part of this assignment.
