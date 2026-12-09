import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
@testable import SwiftTLA
import SwiftTLAMacros

private enum CompilerPipelineNode: String, FiniteTLAValueDomain, CaseIterable {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues: [Self] = [.first, .second]

    var tlaValue: TLAValue { .string(rawValue) }
}

private enum CompilerPipelineProcedure: String, CaseIterable {
    case first
    case second
}

private enum FirstGeneratedSurfaceValue: String, FiniteTLAValueDomain {
    case value

    static let defaultValue = Self.value
    static let finiteValues = [Self.value]
}

private enum SecondGeneratedSurfaceValue: String, FiniteTLAValueDomain {
    case value

    static let defaultValue = Self.value
    static let finiteValues = [Self.value]
}

@TLAModel
private enum CompilerPipelineGeneratedModel {
    struct State {
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CompilerPipelineGeneratedModel") { state in
            let compilerPipelineGeneratedModel = Algorithm(label: "CompilerPipelineGeneratedModel") {
                Do(Action.increment) {
                    Assign(state.counter, to: state.counter + 1)
                }
            }
            compilerPipelineGeneratedModel
        }
    }
}

@TLAModel
private enum CompilerPipelineExplicitFormalNameModel {
    struct State {
        var counter: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CompilerPipelineExplicitFormalName") { state in
            let compilerPipelineExplicitFormalName = Algorithm(label: "CompilerPipelineExplicitFormalName") {
                Do(Action.increment) {
                    Assign(state.counter, to: state.counter + 1)
                }
            }
            compilerPipelineExplicitFormalName
        }
    }
}

@TLAModel
private enum CompilerPipelineAlgorithmModel {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CompilerPipelineAlgorithmModel") { state in
            let compilerPipelineAlgorithmModel = Algorithm(label: "CompilerPipelineAlgorithmModel") {
                Do(Action.increment) {
                    Assign(state.count, to: state.count + 1)
                }
            }
            compilerPipelineAlgorithmModel
        }
    }
}

@TLAModel
private enum CompilerPipelineInitializationModel {
    struct State {
        var seed: Int = 0
        var computed: Int
        var choice: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case done
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CompilerPipelineInitializationModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                computed: .value(State.initial(\.seed) + 1),
                choice: .oneOf(SetExpr<Int>.literal(1, 2)))
            let compilerPipelineInitializationModel = Algorithm(label: "CompilerPipelineInitializationModel") {
                Do(Action.done) {
                    Assign(state.computed, to: state.computed)
                    Assign(state.choice, to: state.choice)
                }
            }
            compilerPipelineInitializationModel
        }
    }
}

@Suite("Compiler pipeline canonicalization")
struct CompilerPipelineCanonicalizationTests {
    @Test("compiler-generated binders are formal identifiers")
    func generatedBindersUseFormalIdentifiers() {
        let name = generatedBinderName(file: "Module/SpecParser+Algorithm.swift", line: 12, column: 3)

        #expect(name == "__binder_SpecParser_Algorithm_12_3")
        #expect(isFormalIdentifier(name))
    }

    @Test("module assumptions are state-independent")
    func moduleAssumptionsAreStateIndependent() {
        let stateRead = TLASpec("StateDependentAssumption") {
            Var("value", 0)
            Assume(StateExpr.variable("value") >= 0)
        }
        let operatorRead = TLASpec(
            name: "OperatorAssumption",
            variables: [.init(name: "value", initial: .int(0))],
            actions: [],
            invariants: [],
            assumptions: [.init(.operatorApplication(.reference("Current", arity: 0), []))],
            formalOperatorDefinitions: [
                .init(name: "Current", parameters: [], body: .variable("value"))
            ]
        )
        let enabledness = TLASpec(
            name: "EnablednessAssumption",
            variables: [.init(name: "value", initial: .int(0))],
            actions: [.init(name: "stay", body: .unchanged(.named("value")))],
            invariants: [],
            assumptions: [.init(.enabledAction("stay"))]
        )
        let cases = [
            (stateRead, "an assumption that reads model state"),
            (operatorRead, "an assumption that reads model state"),
            (enabledness, "an assumption that evaluates action enabledness")
        ]

        for (specification, actual) in cases {
            do {
                _ = try specification.compile()
                Issue.record("Expected \(specification.name) to fail compilation.")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .stateDependentAssumption)
                #expect(diagnostic.stage == .lowering)
                #expect(diagnostic.path == "assume[0]")
                #expect(diagnostic.actual == actual)
            } catch {
                Issue.record("Expected a CompilationDiagnostic, got \(error).")
            }
        }
    }

    @Test("resolved state types survive lowering and contribute to compilation identity")
    func resolvedStateTypeIdentity() throws {
        func compilation(_ type: CompiledValueType) throws -> CompiledSpecification {
            try TLASpec(name: "ResolvedStateType", variables: [
                NamedVar(name: "items", initialization: .expression(.tupleLiteral([])),
                    resolvedValueType: type, origin: .source)
            ], actions: [], invariants: []).compile()
        }
        let integers = try compilation(.array(.int))
        let strings = try compilation(.array(.string))
        #expect(integers.layout.variables.first?.resolvedValueType == .array(.int))
        #expect(strings.layout.variables.first?.resolvedValueType == .array(.string))
        #expect(integers.identity != strings.identity)
        #expect(integers.identity == (try compilation(.array(.int))).identity)
    }

    @Test("generated Swift value types contribute to compilation identity")
    func generatedSwiftValueTypesContributeToCompilationIdentity() throws {
        let first = try TLASpec("GeneratedSurfaceIdentity") {
            Var("value", FirstGeneratedSurfaceValue.value)
        }.compile()
        let second = try TLASpec("GeneratedSurfaceIdentity") {
            Var("value", SecondGeneratedSurfaceValue.value)
        }.compile()

        #expect(try first.render().tlaBundle.tla == second.render().tlaBundle.tla)
        #expect(first.layout.variables.filter { $0.declaration.origin == .source }.map(\.generatedSwiftType) == ["FirstGeneratedSurfaceValue"])
        #expect((first.identity == second.identity) == false)

        let firstAction = try TLASpec("GeneratedActionSurfaceIdentity") {
            Var("value", 0)
            Action(
                "Choose",
                parameters: [ActionParameter("choice", values: FirstGeneratedSurfaceValue.finiteValues)]
            ) { StateExpr.value(.bool(true)) }
        }.compile()
        let secondAction = try TLASpec("GeneratedActionSurfaceIdentity") {
            Var("value", 0)
            Action(
                "Choose",
                parameters: [ActionParameter("choice", values: SecondGeneratedSurfaceValue.finiteValues)]
            ) { StateExpr.value(.bool(true)) }
        }.compile()

        #expect(try firstAction.render().tlaBundle.tla == secondAction.render().tlaBundle.tla)
        #expect((firstAction.identity == secondAction.identity) == false)

        let firstBinding = ActionParameter("choice", values: FirstGeneratedSurfaceValue.finiteValues).actionBinding
        let secondBinding = ActionParameter("choice", values: SecondGeneratedSurfaceValue.finiteValues).actionBinding
        #expect(firstBinding != secondBinding)
        #expect(Set([firstBinding, secondBinding]).count == 2)
        #expect(firstBinding != ActionBinding(name: firstBinding.name, domain: firstBinding.domain, generatedSwiftType: nil))
    }

    @Test("equivalent source models retain stable binder names")
    func equivalentSourceModelsRetainStableBinderNames() throws {
        func sourceModel() -> TLASpec {
            TLASpec("StableBinders") {
                Invariant("allPositive") {
                    ForAll(in: SetExpr<Int>.literal(1, 2)) { value in value >= 1 }
                }
            }
        }

        let first = try sourceModel().compile()
        _ = sourceModel()
        let second = try sourceModel().compile()
        let firstModule = try first.render().tlaBundle.root.tla
        let secondModule = try second.render().tlaBundle.root.tla

        #expect(first.identity == second.identity)
        #expect(firstModule == secondModule)
    }

    @Test("compiled binders have distinct rendered names")
    func compiledBindersHaveDistinctRenderedNames() throws {
        let spec = TLASpec("DistinctBinders") {
            Invariant("Safe") {
                .forAll(
                    .setLiteral([.value(.int(1))]),
                    "value",
                    .forAll(.setLiteral([.value(.int(1))]), "value", .value(.bool(true)))
                )
            }
        }

        let compilation = try spec.compile()
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        guard case .forAll(let first) = invariant.predicate.expression.operation,
              case .forAll(let second) = invariant.predicate.expression.children[1].operation else {
            Issue.record("Expected nested compiled quantifiers")
            return
        }
        let module = try compilation.render().tlaBundle.root.tla

        #expect(Set([first, second]).count == 2)
        #expect(module.contains("\\A value \\in"))
        #expect(module.contains("\\A value_1 \\in"))
    }

    @Test("compiled binder rendered names remain distinct from declarations")
    func compiledBinderRenderedNamesRemainDistinctFromDeclarations() throws {
        let spec = TLASpec("BinderCollision") {
            Var("value", 1)
            Invariant("Safe") {
                .forAll(
                    .variable("value"),
                    "value",
                    .equal(.variable("value"), .variable("value"))
                )
            }
        }

        let module = try spec.compile().render().tlaBundle.root.tla

        #expect(module.contains("VARIABLES value"))
        #expect(module.contains("\\A value_1 \\in value"))
        #expect(module.contains("(value_1 = value_1)"))
    }

    @Test("compiled binder rendered names remain distinct from temporal properties")
    func compiledBinderRenderedNamesRemainDistinctFromTemporalProperties() throws {
        let spec = TLASpec("BinderPropertyCollision") {
            Always("value", true)
            Invariant("Safe") {
                .forAll(
                    .setLiteral([.value(.int(1))]),
                    "value",
                    .equal(.variable("value"), .int(1))
                )
            }
        }

        let module = try spec.compile().render().tlaBundle.root.tla

        #expect(spec.temporalProperties.map(\.name) == ["value"])
        #expect(module.contains("\\A value_1 \\in"))
    }

    @Test("compiled binder rendered names resolve reserved-name collisions")
    func compiledBinderRenderedNamesResolveReservedNameCollisions() throws {
        let spec = TLASpec("ReservedBinderCollision") {
            Var("_process", 0)
            Action("stay", parameters: [ActionParameter("process", values: [0])]) {
                ActionExpr.unchanged(.named("_process"))
            }
        }

        let module = try spec.compile().render().tlaBundle.root.tla

        #expect(module.contains("stay(_process_1) =="))
    }

    @Test("nested same-spelling binders retain distinct compiler identities")
    func nestedSameSpellingBindersRetainDistinctCompilerIdentities() throws {
        let expression = StateExpr.letValue(
            "value",
            .int(1),
            .letValue("value", .variable("value"), .variable("value"))
        )
        let compilation = try TLASpec("NestedBinderIdentity") {
            FormalDefinition("Value", parameters: [], body: expression)
        }.compile()
        let definitionID = try #require(compilation.semantics.operators.formalDefinitionIDs.first)
    let definition = try #require(compilation.semantics.operators[definitionID])
        guard case .letValue(let outer) = definition.body.operation,
              case .letValue(let inner) = definition.body.children[1].operation,
              case .boundValue(let outerReference) = definition.body.children[1].children[0].operation,
              case .boundValue(let innerReference) = definition.body.children[1].children[1].operation else {
            Issue.record("Expected nested compiled value binders")
            return
        }
        let module = try compilation.render().tlaBundle.root.tla

        #expect(Set([outer, inner]).count == 2)
        #expect(outerReference == outer)
        #expect(innerReference == inner)
        #expect(module.contains("(LET value == 1 IN (LET value_1 == value IN value_1))"))
    }

    @Test("macro compilation uses the explicit formal module name")
    func macroUsesExplicitFormalModuleName() throws {
        let compilation = try syntaxSpecification(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineCanonicalizationTests.swift")
        let repeated = try syntaxSpecification(CompilerPipelineExplicitFormalNameModel.self, in: "CompilerPipelineCanonicalizationTests.swift")

        #expect(compilation.description.name == "CompilerPipelineExplicitFormalName")
        #expect(compilation.identity == repeated.identity)
    }

    @Test("compiled layout assigns private IDs in declaration order")
    func compiledLayoutAssignsDeclarationIDs() throws {
        let spec = TLASpec(
            name: "Layout",
            variables: [
                .init(name: "first", initial: .int(0)),
                .init(name: "second", initial: .int(1))
            ],
            actions: [
                .init(name: "advance", body: .unchanged(.named("first"))),
                .init(name: "hold", body: .unchanged(.named("second")))
            ],
            invariants: [.init(name: "Safe", body: .value(.bool(true)))]
        )

        let compilation = try spec.compile()

        #expect(compilation.layout.testVariableID(named: "first") == .init(ordinal: 0))
        #expect(compilation.layout.testVariableID(named: "second") == .init(ordinal: 1))
        #expect(compilation.layout.testActionID(named: "advance") == .init(ordinal: 0))
        #expect(compilation.layout.testActionID(named: "hold") == .init(ordinal: 1))
        #expect(compilation.layout.declarations.map(\.name) == ["first", "second", "advance", "hold", "Safe"])
    }

    @Test("lowering rejects a layout from different declaration counts")
    func loweringRejectsMismatchedLayoutCounts() throws {
        let layoutSource = TLASpec(
            name: "LayoutSource",
            variables: [.init(name: "value", initial: .int(0))],
            actions: [],
            invariants: []
        )
        let loweredSource = TLASpec(name: "LoweredSource", variables: [], actions: [], invariants: [])
        let closure = try FormalModuleClosure.resolve(root: layoutSource)
        var lowerer = CompiledLowerer(
            spec: layoutSource,
            closure: closure,
            layout: CompiledLayout(source: layoutSource)
        )

        do {
            _ = try lowerer.lower(spec: loweredSource)
            Issue.record("Expected a compilation identity mismatch")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "layout.declarations")
        }
    }

    @Test("compiled layout assigns scoped control-location identities")
    func compiledLayoutAssignsScopedControlLocationIDs() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("ControlLayout") {
            Each(CompilerPipelineNode.all) { _ in
                Do(TestControlLabel.start) {
                    Assign(value, to: value + 1)
                }
            }
            Procedure(CompilerPipelineProcedure.first) {
                Do(TestControlLabel.start) {
                    Return()
                }
            }
            Procedure(CompilerPipelineProcedure.second) {
                Do(TestControlLabel.start) {
                    Return()
                }
            }
        }.withFormalDeclarations([Variable(value, 0)])

        let source = try loweredSourceSpecification(algorithm)
        #expect(source.actions.map(\.isTermination) == [false, false, false, true])
        let compilation = try source.compile()
        let description = compilation.description

        #expect(description.procedures.map { "\($0.algorithm).\($0.name)" } == [
            "ControlLayout.first",
            "ControlLayout.second"
        ])
        #expect(description.controlLocations.map(\.sourceName) == ["start", "start", "start", "Done"])
        #expect(description.controlLocations.map(\.renderedName) == ["start", "procedure.first.start", "procedure.second.start", "Done"])
        #expect(description.controlLocations.map(\.owner) == [
            .process(algorithm: "ControlLayout", declarationOrder: 0, typeName: "CompilerPipelineNode"),
            .procedure(algorithm: "ControlLayout", name: "first"),
            .procedure(algorithm: "ControlLayout", name: "second"),
            .generated(algorithm: "ControlLayout", purpose: "Done")
        ])
        let scopedStarts = compilation.layout.controlLocations.filter { $0.sourceName == "start" }
        #expect(Set(scopedStarts.map(\.formalName)).count == scopedStarts.count)
        let outputs = try compilation.render()
        let tla = outputs.tlaBundle.root.tla
        let plusCal = try outputs.plusCalBundle().root.tla
        for location in scopedStarts {
            #expect(tla.contains("\"\(location.formalName)\""))
            #expect(plusCal.contains("\(location.formalName):"))
        }
        let processStart = try #require(compilation.layout.controlLocations.first {
            $0.owner == .process(algorithm: "ControlLayout", ordinal: 0, typeName: "CompilerPipelineNode")
                && $0.sourceName == "start"
        }?.id)
        let firstProcedureStart = try #require(compilation.layout.controlLocations.first {
            $0.owner == .procedure(algorithm: "ControlLayout", name: "first") && $0.sourceName == "start"
        }?.id)
        let secondProcedureStart = try #require(compilation.layout.controlLocations.first {
            $0.owner == .procedure(algorithm: "ControlLayout", name: "second") && $0.sourceName == "start"
        }?.id)
        #expect(Set([processStart, firstProcedureStart, secondProcedureStart]).count == 3)
        let changed = Algorithm("ControlLayout") {
            Each(CompilerPipelineNode.all) { _ in
                Do(TestControlLabel.changed) {
                    Assign(value, to: value + 1)
                }
            }
            Procedure(CompilerPipelineProcedure.first) {
                Do(TestControlLabel.start) {
                    Return()
                }
            }
            Procedure(CompilerPipelineProcedure.second) {
                Do(TestControlLabel.start) {
                    Return()
                }
            }
        }.withFormalDeclarations([Variable(value, 0)])
        let changedCompilation = try loweredSourceSpecification(changed).compile()
        #expect(compilation.identity != changedCompilation.identity)
    }

    @Test("program-counter layout detection uses declaration origin")
    func programCounterLayoutDetectionUsesOrigin() {
        let sourceNamedPC = CompiledLayout(source: TLASpec(
            name: "SourceNamedPC",
            variables: [.init(name: "pc", initialization: .value(.int(0)), origin: .source)],
            actions: [],
            invariants: []
        ))
        let compilerControl = CompiledLayout(source: TLASpec(
            name: "CompilerControl",
            variables: [.init(name: "control", initialization: .value(.int(0)), origin: .programCounter)],
            actions: [],
            invariants: []
        ))

        #expect(sourceNamedPC.controlLocations.isEmpty)
        #expect(compilerControl.controlLocations.map(\.sourceName) == ["Done"])
    }

    @Test("compiled algorithm control state uses control-location identities")
    func compiledAlgorithmUsesControlLocationIdentities() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("ControlRuntime") {
            Each(CompilerPipelineNode.all) { _ in
                Do(TestControlLabel.start) {
                    Assign(value, to: value + 1)
                    Goto(TestControlLabel.finish)
                }
                Do(TestControlLabel.finish) {
                    Stop()
                }
            }
        }.withFormalDeclarations([Variable(value, 0)])
        let compilation = try loweredSourceSpecification(algorithm).compile()
        let runtime = CompiledRuntime(compilation: compilation)
        let pc = try #require(compilation.layout.testVariableID(named: "pc"))
        let initial = try #require(runtime.initialStates().first)

        guard case .function(let initialControls) = try initial.value(for: pc) else {
            Issue.record("Expected a process-family control function")
            return
        }
        #expect(initialControls.values.allSatisfy {
            if case .controlLocation = $0 { return true }
            return false
        })

        let successors = try runtime.successors(from: initial)
        let advanced = try #require(successors.first)
        guard case .function(let nextControls) = try advanced.state.value(for: pc) else {
            Issue.record("Expected a process-family control function")
            return
        }
        #expect(nextControls.values.allSatisfy {
            if case .controlLocation = $0 { return true }
            return false
        })
    }

    @Test("compiled actions use declaration and binder identities")
    func compiledActionsUsePrivateIdentities() throws {
        let spec = TLASpec(
            name: "CompiledActions",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "step",
                    body: .existsAction(
                        "current",
                        .setLiteral([.int(1)]),
                        .assign(.named("counter"), .variable("current"))
                    )
                )
            ],
            invariants: []
        )

        let compilation = try spec.compile()

        guard case .existsAction(let binder, _, let expression3) = compilation.semantics.behavior.actions[0].body,
              case .assign(let variable, let expression4) = expression3,
              case .boundValue(let value) = expression4.operation else {
            Issue.record("Expected a compiled binder assignment")
            return
        }
        #expect(variable == .init(ordinal: 0))
        #expect(value == binder)
    }

    @Test("compiled temporal properties use bound variable identities")
    func compiledTemporalPropertiesUsePrivateIdentities() throws {
        let spec = TLASpec(
            name: "CompiledTemporal",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "stay", body: .unchanged(.named("counter")))],
            invariants: [],
            temporalProperties: [
                .init(name: "EventuallyZero", expr: .eventually(.equal(.variable("counter"), .value(.int(0)))))
            ]
        )

        let compilation = try spec.compile()

        guard case .eventually(let predicate) = compilation.semantics.behavior.temporalProperties[0].expression,
              case .equal = predicate.expression.operation,
              case .stateVariable(let variable) = predicate.expression.children[0].operation,
              case .value(.integer(0)) = predicate.expression.children[1].operation else {
            Issue.record("Expected a compiled temporal predicate")
            return
        }
        #expect(variable == .init(ordinal: 0))
    }

    @Test("compilation rejects an unbound temporal reference")
    func compilationRejectsUnboundTemporalReference() {
        let spec = TLASpec(
            name: "InvalidTemporal",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "stay", body: .unchanged(.named("counter")))],
            invariants: [],
            temporalProperties: [
                .init(name: "Missing", expr: .always(.variable("missing")))
            ]
        )

        #expect(throws: CompilationDiagnostic.self) {
            try spec.compile()
        }
    }

    @Test("compiled choice binders are visible to their action guards and updates")
    func compiledChoiceBindersDriveSelectedUpdates() throws {
        let spec = TLASpec(
            name: "CompiledChoice",
            variables: [
                .init(name: "counter", initial: .int(0)),
                .init(name: "candidate", initial: .int(0))
            ],
            actions: [
                .init(
                    name: "select",
                    body: .existsAction("selected", .setLiteral([.int(1), .int(2)]),
                        .guard_(.equal(.variable("selected"), .int(2)))
                        && .assign(.named("candidate"), .variable("selected"))
                        && .assign(.named("counter"), .variable("selected")))
                )
            ],
            invariants: []
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(0), .integer(0)], layout: compilation.layout, identity: compilation.identity)
        let action = try #require(compilation.semantics.behavior.actions.first)
        let nextStates = try CompiledRuntime(compilation: compilation)
            .successors(for: action.id, from: state)
            .map(\.state)
        let counter = try nextStates[0].value(for: .init(ordinal: 0))
        let candidate = try nextStates[0].value(for: .init(ordinal: 1))

        #expect(nextStates.count == 1)
        #expect(counter == .integer(2))
        #expect(candidate == .integer(2))
    }

    @Test("compiled action bindings enumerate their declared values")
    func compiledActionBindingsUseBinderSlots() throws {
        let spec = TLASpec(
            name: "CompiledActionBinding",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "advance",
                    body: .assign(.named("counter"), .variable("increment")),
                    bindings: [.init(name: "increment", values: [.int(1), .int(2)])]
                )
            ],
            invariants: []
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(0)], layout: compilation.layout, identity: compilation.identity)
        let action = try #require(compilation.semantics.behavior.actions.first)
        let next = try CompiledRuntime(compilation: compilation)
            .successors(for: action.id, from: state)
            .map(\.state)

        let values = try next.map { try $0.value(for: .init(ordinal: 0)) }
        #expect(Set(values) == [.integer(1), .integer(2)])
    }

    @Test("compiled formal calls use operator identities")
    func compiledFormalCallsUseOperatorIDs() throws {
        let double = FormalOperatorDefinition(
            name: "Double",
            parameters: [.value("value")],
            body: .multiply(.variable("value"), .int(2))
        )
        let spec = TLASpec(
            name: "CompiledFormalCall",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "advance",
                    body: .assign(
                        .named("counter"),
                        .operatorApplication(.reference("Double", arity: 1), [.value(.int(2))])
                    )
                )
            ],
            invariants: [],
            formalOperatorDefinitions: [double]
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(0)], layout: compilation.layout, identity: compilation.identity)
        let action = try #require(compilation.semantics.behavior.actions.first)
        let next = try CompiledRuntime(compilation: compilation)
            .successors(for: action.id, from: state)
            .map(\.state)

        guard case .assign(_, let expression5) = compilation.semantics.behavior.actions[0].body,
              case .operatorApplication(.reference(let id, _), _) = expression5.operation else {
            Issue.record("Expected an operator identity")
            return
        }
        let counter = try #require(next.first).value(for: .init(ordinal: 0))
        #expect(compilation.semantics.operators.formalDefinitionIDs.contains(id))
        #expect(counter == .integer(4))
    }

    @Test("compiled higher-order calls bind operator identities")
    func compiledHigherOrderCallsBindOperatorIDs() throws {
        let applyTwice = FormalOperatorDefinition(
            name: "ApplyTwice",
            parameters: [.operator("operation", arity: 1), .value("initial")],
            body: .operatorApplication(
                .reference("operation", arity: 1),
                [.value(.operatorApplication(
                    .reference("operation", arity: 1),
                    [.value(.variable("initial"))]
                ))]
            )
        )
        let increment = FormalOperator.lambda(.init(
            parameters: ["value"],
            body: .add(.variable("value"), .int(1))
        ))
        let spec = TLASpec(
            name: "CompiledHigherOrderCall",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "advance",
                    body: .assign(
                        .named("counter"),
                        .operatorApplication(
                            .reference("ApplyTwice", arity: 2),
                            [.operator(increment), .value(.int(4))]
                        )
                    )
                )
            ],
            invariants: [],
            formalOperatorDefinitions: [applyTwice]
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(0)], layout: compilation.layout, identity: compilation.identity)
        let action = try #require(compilation.semantics.behavior.actions.first)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let next = try CompiledRuntime(program: program)
            .successors(for: action.id, from: state)
            .map(\.state)
        let counter = try #require(next.first).value(for: .init(ordinal: 0))

        #expect(counter == .integer(6))
    }

    @Test("compiled runtime enumerates slot-backed initial and successor states")
    func compiledRuntimeUsesSlotsForExecution() throws {
        let spec = TLASpec(
            name: "CompiledRuntime",
            variables: [
                .init(name: "counter", initial: .int(0)),
                .init(
                    name: "choice",
                    initialization: .memberOf(.setLiteral([.value(.int(1)), .value(.int(2))])),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [
                .init(
                    name: "advance",
                    body: .guard_(.lessThan(.variable("counter"), .variable("choice")))
                        && .assign(.named("counter"), .add(.variable("counter"), .int(1)))
                )
            ],
            invariants: [.init(name: "Bounded", body: .lessOrEqual(.variable("counter"), .variable("choice")))]
        )
        let compilation = try spec.compile()
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try runtime.initialStates()

        #expect(initial.count == 2)
        let firstSuccessor = try runtime.successors(from: try #require(initial.first))
        let invariantHolds = try runtime.invariantHolds(compilation.semantics.behavior.invariants[0], in: firstSuccessor[0].state)
        #expect(firstSuccessor.count == 1)
        #expect(invariantHolds)
    }

    @Test("compiled higher-order calls retain lambda binder identities")
    func compiledHigherOrderCallsUsePrivateIdentities() throws {
        let call = StateExpr.operatorApplication(
            .lambda(.init(parameters: ["current"], body: .equal(.variable("current"), .int(1)))),
            [.value(.int(1))]
        )
        let spec = TLASpec(
            name: "CompiledLambda",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "step", body: .guard_(call) && .unchanged(.named("counter")))],
            invariants: []
        )

        let compilation = try spec.compile()

        guard case .and(let expression6, let expression8) = compilation.semantics.behavior.actions[0].body,
              case .guard_(let expression7) = expression6,
              case .operatorApplication(.lambda(let id, let arity), _) = expression7.operation,
              case .unchanged = expression8 else {
            Issue.record("Expected a compiled higher-order call")
            return
        }
        let lambda = try #require(compilation.semantics.operators[id])
        #expect(arity == lambda.parameters.count)
        guard case .equal = lambda.body.operation,
              case .boundValue(let value) = lambda.body.children[0].operation else {
            Issue.record("Expected a compiled lambda binder")
            return
        }
        #expect(lambda.parameters == [.value(value)])
    }

    @Test("compiled ranges retain their bound variable identities")
    func compiledRangesUseBoundPaths() throws {
        let spec = TLASpec(
            name: "CompiledRange",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "step", body: .guard_(.in(.int(1), .integerRange(.variable("counter"), .int(2)))))],
            invariants: []
        )

        let compilation = try spec.compile()

        guard case .and(let expression9, let expression11) = compilation.semantics.behavior.actions[0].body,
              case .guard_(let expression10) = expression9,
              case .in = expression10.operation,
              case .integerRange = expression10.children[1].operation,
              case .stateVariable(let value) = expression10.children[1].children[0].operation,
              case .unchanged = expression11 else {
            Issue.record("Expected a compiled integer range")
            return
        }
        #expect(value == compilation.layout.variables[0].id)
    }

    @Test("formal state stores values by compiled variable identity")
    func formalStateUsesVariableSlots() throws {
        let spec = TLASpec(
            name: "CompiledState",
            variables: [
                .init(name: "first", initial: .int(1)),
                .init(name: "second", initial: .int(2)),
            ],
            actions: [],
            invariants: []
        )
        let compilation = try spec.compile()
        let first = compilation.layout.variables[0].id
        let second = compilation.layout.variables[1].id
        let state = try CompiledState(values: [.integer(1), .integer(2)], layout: compilation.layout, identity: compilation.identity)
        let updated = try state.updating(second, to: .integer(3))
        let stateFirst = try state.value(for: first)
        let stateSecond = try state.value(for: second)
        let updatedFirst = try updated.value(for: first)
        let updatedSecond = try updated.value(for: second)

        #expect(stateFirst == .integer(1))
        #expect(stateSecond == .integer(2))
        #expect(updatedFirst == .integer(1))
        #expect(updatedSecond == .integer(3))
    }

    @Test("compiled runtimes reject states from another declaration layout")
    func compiledRuntimeRejectsForeignState() throws {
        let first = try TLASpec(
            name: "FirstLayout",
            variables: [.init(name: "count", initial: .int(0))],
            actions: [],
            invariants: []
        ).compile()
        let second = try TLASpec(
            name: "SecondLayout",
            variables: [.init(name: "count", initial: .int(0))],
            actions: [],
            invariants: []
        ).compile()

        let foreignState = try CompiledState(values: [.integer(0)], layout: first.layout, identity: first.identity)
        #expect(throws: CompiledEvaluationError.self) {
            try CompiledRuntime(compilation: second).successors(from: foreignState)
        }
    }

    @Test("compiled evaluator reads slots and binders without names")
    func compiledEvaluatorUsesPrivateIdentities() throws {
        let spec = TLASpec(
            name: "CompiledEvaluation",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "step",
                    body: .existsAction(
                        "current",
                        .setLiteral([.int(1)]),
                        .guard_(.equal(.add(.variable("counter"), .variable("current")), .int(2)))
                    )
                )
            ],
            invariants: []
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(1)], layout: compilation.layout, identity: compilation.identity)

        guard case .existsAction(let binder, _, let expression12) = compilation.semantics.behavior.actions[0].body,
              case .and(let expression13, let expression14) = expression12,
              case .guard_(let expression) = expression13,
              case .unchanged = expression14 else {
            Issue.record("Expected a compiled action binder")
            return
        }
        let value = try CompiledEvaluator(
            state: state,
            operators: compilation.semantics.operators,
            bindings: .init().binding(.integer(1), to: binder)
        ).evaluate(expression)

        #expect(value == .boolean(true))
    }

    @Test("compiled record expressions have canonical field order")
    func compiledRecordExpressionsHaveCanonicalFieldOrder() throws {
        let record = StateRecordExpression([
            .init(name: "z", value: .int(1)),
            .init(name: "a", value: .int(2))
        ])
        let compilation = try TLASpec(
            name: "RecordFields",
            variables: [],
            actions: [.init(name: "step", body: .guard_(.equal(.recordLiteral(record), .recordLiteral(record))))],
            invariants: []
        ).compile()

        guard case .guard_(let predicate) = compilation.semantics.behavior.actions[0].body,
              case .recordLiteral(let names) = predicate.children[0].operation else {
            Issue.record("Expected a compiled record constructor")
            return
        }
        #expect(names == ["a", "z"])
    }

    @Test("compiled record field names are separate from variable bindings")
    func compiledRecordFieldsRemainSeparateFromVariables() throws {
        let compilation = try TLASpec(
            name: "RecordFieldBinding",
            variables: [.init(name: "value", initial: .int(1))],
            actions: [
                .init(
                    name: "step",
                    body: .guard_(.equal(
                        .recordLiteral(.init([.init(name: "value", value: .variable("value"))])),
                        .recordLiteral(.init([.init(name: "value", value: .int(1))]))
                    ))
                )
            ],
            invariants: []
        ).compile()

        guard case .and(let expression15, let expression18) = compilation.semantics.behavior.actions[0].body,
              case .guard_(let expression16) = expression15,
              case .equal = expression16.operation,
              case .recordLiteral(let expression17) = expression16.children[0].operation,
              case let record = zip(expression17, expression16.children[0].children).map({ CompiledRecordEntry(name: $0, value: $1) }),
              case .unchanged = expression18,
              case .stateVariable(let variable) = record[0].value.operation else {
            Issue.record("Expected a compiled record with a bound variable value")
            return
        }

        #expect(record[0].name == "value")
        #expect(variable == compilation.layout.variables[0].id)
    }

    @Test("source record expressions have canonical field order")
    func sourceRecordExpressionsHaveCanonicalFieldOrder() {
        let record = StateRecordExpression([
            .init(name: "z", value: .int(1)),
            .init(name: "a", value: .int(2))
        ])

        #expect(record.fields.map(\.name) == ["a", "z"])
    }

    @Test("duplicate source record fields fail compilation")
    func duplicateSourceRecordFieldsFailCompilation() {
        let record = StateRecordExpression([
            .init(name: "value", value: .int(1)),
            .init(name: "value", value: .int(2))
        ])
        let spec = TLASpec(
            name: "DuplicateRecordField",
            variables: [],
            actions: [.init(name: "step", body: .guard_(.equal(.recordLiteral(record), .recordLiteral(record))))],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a duplicate record field diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateRecordField)
        } catch {
            Issue.record("Expected a duplicate record field diagnostic, received \(error)")
        }
    }

    @Test("compiled evaluator executes local operators through bound values")
    func compiledEvaluatorExecutesLocalOperators() throws {
        let expression = StateExpr.letIn(
            [LocalOperator("increment", parameters: ["value"], body: .add(.variable("value"), .int(1)))],
            .equal(.recursiveCall("increment", [.int(1)]), .int(2))
        )
        let spec = TLASpec(
            name: "CompiledOperatorDefinition",
            variables: [],
            actions: [.init(name: "step", body: .guard_(expression))],
            invariants: []
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [], layout: compilation.layout, identity: compilation.identity)

        guard case .guard_(let compiled) = compilation.semantics.behavior.actions[0].body else {
            Issue.record("Expected a compiled guard")
            return
        }
        let value = try CompiledEvaluator(
            state: state,
            operators: compilation.semantics.operators
        ).evaluate(compiled)
        #expect(value == .boolean(true))
    }

    @Test("compiled actions update formal state by variable identity")
    func compiledActionsUpdateFormalState() throws {
        let spec = TLASpec(
            name: "CompiledActionExecution",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "step", body: .assign(.named("counter"), .add(.variable("counter"), .int(1))))],
            invariants: []
        )
        let compilation = try spec.compile()
        let state = try CompiledState(values: [.integer(1)], layout: compilation.layout, identity: compilation.identity)

        let action = compilation.semantics.behavior.actions[0]
        let successors = try CompiledRuntime(compilation: compilation)
            .successors(for: action.id, from: state)
            .map(\.state)
        let counter = try successors[0].value(for: compilation.layout.variables[0].id)

        #expect(successors.count == 1)
        #expect(counter == .integer(2))
    }

    @Test("Record names are validated when expressions are lowered", arguments: ["", "bad name", "1field", "é"])
    func rejectsInvalidRecordNames(_ name: String) {
        let expressions: [StateExpr] = [
            .recordLiteral(.init([.init(name: name, value: .int(1))])),
            .recordAccess(.variable("record"), name)
        ]
        for expression in expressions {
            let specification = TLASpec(name: "InvalidRecordName", variables: [
                .init(name: "record", initial: .record(["valid": .int(1)]))
            ], actions: [], invariants: [.init(name: "Valid", body: .equal(expression, expression))])
            #expect(throws: CompilationDiagnostic.self) { try specification.compile() }
        }
    }

    @Test("compiled record access retains its field name")
    func compiledRecordAccessRetainsFieldName() throws {
        let recordInitial: TLARecord = ["count": .int(1)]
        let state = Var<TLARecord>("state", recordInitial)
        let spec = TLASpec("CompiledRecordAccess") {
            Variable(state)
            Action("step") {
                ActionExpr.guard_(.equal(.recordAccess(.variable("state"), "count"), .int(1)))
            }
        }
        let compilation = try spec.compile()

        guard case .and(let expression19, let expression21) = compilation.semantics.behavior.actions[0].body,
              case .guard_(let expression20) = expression19,
              case .equal = expression20.operation,
              case .recordAccess(let field) = expression20.children[0].operation,
              case .unchanged = expression21 else {
            Issue.record("Expected a compiled record access")
            return
        }
        #expect(field == "count")
        let initial = try firstCompiledState(in: compilation)
        let successors = try compiledSuccessors(named: "step", arguments: [], in: compilation, from: initial)
        #expect(successors.count == 1)
    }

    @Test("compiled record function access retains its formal key")
    func compiledRecordFunctionAccessRetainsFormalKey() throws {
        let recordInitial: TLARecord = ["count": .int(1)]
        let state = Var<TLARecord>("state", recordInitial)
        let key = Var<String>("key", "count")
        let spec = TLASpec("CompiledRecordFunctionAccess") {
            Variable(state)
            Variable(key)
            Action("step") {
                ActionExpr.and(
                    .guard_(.equal(.functionApply(.variable("state"), .variable("key")), .int(1))),
                    .assign(.named("state"), .except(.variable("state"), .variable("key"), .int(2)))
                )
            }
        }
        let compilation = try spec.compile()
        let initial = try firstCompiledState(in: compilation)
        let successor = try #require(
            try compiledSuccessors(named: "step", arguments: [], in: compilation, from: initial).first
        )
        let stateValue = try renderedValue(named: "state", in: successor, compilation: compilation)

        #expect(stateValue == TLAValue.record(["count": .int(2)]))
    }

    @Test("declaration order changes the compilation identity")
    func declarationOrderChangesCompilationIdentity() throws {
        let first = TLASpec(
            name: "LayoutIdentity",
            variables: [
                .init(name: "first", initial: .int(0)),
                .init(name: "second", initial: .int(1))
            ],
            actions: [],
            invariants: []
        )
        let second = TLASpec(
            name: "LayoutIdentity",
            variables: [
                .init(name: "second", initial: .int(1)),
                .init(name: "first", initial: .int(0))
            ],
            actions: [],
            invariants: []
        )

        let firstIdentity = try first.compile().identity
        let secondIdentity = try second.compile().identity
        #expect(firstIdentity != secondIdentity)
    }

    @Test("compiled descriptions preserve declaration order without exposing runtime slots")
    func compiledDescriptionPreservesDeclaredOrder() throws {
        let compilation = try TLASpec(
            name: "Description",
            variables: [
                .init(name: "count", initial: .int(0)),
                .init(name: "limit", initial: .int(10))
            ],
            actions: [.init(name: "advance", body: .unchanged(.named("count")))],
            invariants: []
        ).compile()

        #expect(compilation.description.identity == compilation.identity)
        #expect(compilation.description.variables.map(\.name) == ["count", "limit"])
        #expect(compilation.description.actions.map(\.name) == ["advance"])
        #expect(compilation.description.imports.isEmpty)
    }

    @Test("scoped Algorithm declarations reach generated execution through one identity")
    func scopedAlgorithmMatchesGeneratedExecution() throws {
        let compilation = try syntaxSpecification(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineCanonicalizationTests.swift")
        let repeated = try syntaxSpecification(CompilerPipelineAlgorithmModel.self, in: "CompilerPipelineCanonicalizationTests.swift")
        let rendered = try compilation.render().tlaBundle.tla
        let repeatedRendered = try repeated.render().tlaBundle.tla
        var machine = try CompilerPipelineAlgorithmModel.Machine.makeMachine()
        let transitionBefore = machine.state
        try machine.send(.increment)

        #expect(repeated.identity == compilation.identity)
        #expect(rendered == repeatedRendered)
        #expect(transitionBefore.count == 0)
        #expect(machine.state.count == 1)
    }

    @Test("duplicate declarations fail with an actionable typed diagnostic")
    func duplicateVariableBlocksCompilation() {
        let spec = TLASpec(
            name: "Invalid",
            variables: [NamedVar(name: "value", initial: .int(0)), NamedVar(name: "value", initial: .int(1))],
            actions: [],
            invariants: []
        )

        #expect(throws: CompilationDiagnostic.self) {
            try spec.compile()
        }
    }

    @Test("binding resolves variables and nested binders before execution")
    func bindingResolvesScopedNames() throws {
        let quantified = StateExpr.forAll(
            .setLiteral([.int(1)]),
            "current",
            .exists(
                .setLiteral([.int(2)]),
                "current",
                .equal(.variable("current"), .int(2))
            )
        )
        let spec = TLASpec(
            name: "Binding",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "step", body: .guard_(quantified) && .unchanged(.named("counter")))],
            invariants: []
        )

        let compilation = try spec.compile()

        #expect(compilation.layout.testVariableID(named: "counter") == .init(ordinal: 0))
        let action = try #require(compilation.semantics.behavior.actions.first)
        guard case .and(let expression22, let expression24) = action.body,
              case .guard_(let expression23) = expression22,
              case .forAll(let outer) = expression23.operation,
              case .exists(let inner) = expression23.children[1].operation,
              case .equal = expression23.children[1].children[1].operation,
              case .boundValue(let reference) = expression23.children[1].children[1].children[0].operation,
              case .unchanged(let variable) = expression24 else {
            Issue.record("Expected compiled quantified action")
            return
        }
        #expect(outer != inner)
        #expect(reference == inner)
        #expect(variable == .init(ordinal: 0))
    }

    @Test("compilation accepts deeply nested expressions on a test worker stack")
    func compilationTraversesDeepExpressionsWithoutRecursionFailure() throws {
        let sum = (1...64).reduce(StateExpr.int(0)) { expression, value in
            .add(expression, .int(value))
        }
        let spec = TLASpec(
            name: "DeepExpression",
            variables: [],
            actions: [],
            invariants: [.init(name: "PositiveSum", body: .greaterThan(sum, .int(0)))]
        )

        let expectedKey = (1...64).reduce("value(int[1:0])") { key, value in
            "add(\(key),value(int[\(String(value).utf8.count):\(value)]))"
        }
        let expectedSum = (1...64).reduce("0") { expression, value in
            "(\(expression) + \(value))"
        }
        let compilation = try spec.compile()

        #expect(alphaKey(sum) == expectedKey)
        #expect(try compilation.render().tlaBundle.tla.contains("PositiveSum == (\(expectedSum) > 0)"))
    }

    @Test("state identity traverses structured expressions and preserves lexical scope")
    func stateIdentityTraversesEveryStructuredChild() {
        let values: [(StateExpr, String)] = [
            (
                .setFilter(.setLiteral([.int(2), .int(1)]), "element", .equal(.variable("element"), .int(1))),
                "filter(set[value(int[1:1]),value(int[1:2])],@0,equal(var(@0),value(int[1:1])))"
            ),
            (
                .setMap(.add(.variable("element"), .int(1)), "element", .setLiteral([.int(1)])),
                "map(add(var(@0),value(int[1:1])),@0,set[value(int[1:1])])"
            ),
            (
                .functionLiteral(.setLiteral([.int(1)]), "input", .tupleLiteral([.variable("input"), .int(2)])),
                "function(set[value(int[1:1])],@0,tuple[var(@0),value(int[1:2])])"
            ),
            (
                .forAll(.setLiteral([.int(1)]), "item", .exists(.setLiteral([.int(2)]), "item", .equal(.variable("item"), .int(2)))),
                "forall(set[value(int[1:1])],@0,exists(set[value(int[1:2])],@1,equal(var(@1),value(int[1:2]))))"
            ),
            (
                .choose(.setLiteral([.int(1)]), "candidate", .equal(.variable("candidate"), .int(1))),
                "choose(set[value(int[1:1])],@0,equal(var(@0),value(int[1:1])))"
            ),
            (
                .recordLiteral(.init([
                    .init(name: "second", value: .caseExpr([.bool(true)], .bool(false))),
                    .init(name: "first", value: .except(.variable("table"), .int(1), .int(2)))
                ])),
                "record[first:except(var(table),value(int[1:1]),value(int[1:2])),second:case[value(bool[4:true])]/value(bool[5:false])]"
            ),
            (
                .foldFunction(
                    .init(parameters: ["sum", "item"], body: .add(.variable("sum"), .variable("item"))),
                    initial: .int(0),
                    sequence: .tupleLiteral([.int(1)])
                ),
                "fold([@0,@1],add(var(@0),var(@1)),value(int[1:0]),tuple[value(int[1:1])])"
            ),
            (
                .operatorApplication(
                    .lambda(.init(parameters: ["value"], body: .variable("value"))),
                    [
                        .value(.int(1)),
                        .operator(.lambda(.init(parameters: ["argument"], body: .variable("argument"))))
                    ]
                ),
                "apply(lambda([@0],var(@0)),[value(value(int[1:1])),operatorLambda([@1],var(@1))])"
            ),
            (
                .letValue("value", .int(1), .add(.variable("value"), .int(2))),
                "letValue(@0,value(int[1:1]),add(var(@0),value(int[1:2])))"
            ),
            (
                .letIn(
                    [
                        .init(
                            "Walk",
                            parameters: ["item"],
                            domain: .setLiteral([.int(1)]),
                            body: .recursiveCall("Walk", [.subtract(.variable("item"), .int(1))])
                        ),
                        .init(
                            "Identity",
                            parameters: ["value"],
                            body: .variable("value")
                        )
                    ],
                    .recursiveCall("Walk", [.int(2)])
                ),
                "letIn([local(Walk,[@0],set[value(int[1:1])],recursive(Walk,subtract(var(@0),value(int[1:1])))),local(Identity,[@1],unbounded,var(@1))],recursive(Walk,value(int[1:2])))"
            )
        ]

        for (expression, expected) in values {
            #expect(alphaKey(expression) == expected)
        }
    }

    @Test("free action references fail at the binding gate")
    func freeReferenceBlocksCompilation() {
        let bodies: [ActionExpr] = [
            .assign(.named("counter"), .variable("missing")),
            .guard_(.variable("missing")) && .assign(.named("counter"), .int(1))
        ]
        for body in bodies {
            let spec = TLASpec(
                name: "FreeReference",
                variables: [.init(name: "counter", initial: .int(0))],
                actions: [.init(name: "step", body: body)],
                invariants: []
            )
            do {
                _ = try spec.compile()
                Issue.record("Expected a binding diagnostic")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unknownReference)
                #expect(diagnostic.stage == .binding)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error)")
            }
        }
    }

    @Test("quantified binders use formal identifiers")
    func invalidQuantifiedBinderBlocksCompilation() {
        let spec = TLASpec(
            name: "InvalidQuantifiedBinder",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "step",
                    body: .guard_(.forAll(.setLiteral([.int(1)]), "1item", .bool(true)))
                        && .unchanged(.named("counter"))
                )
            ],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected invalid quantified binder compilation to fail.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.stage == .binding)
            #expect(diagnostic.path == "actions.step.body.left.guard.binder")
            #expect(diagnostic.actual.contains("1item"))
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("assignment to an action binder fails at the binding gate")
    func assignmentToBinderBlocksCompilation() {
        let spec = TLASpec(
            name: "BinderAssignment",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "step",
                    body: .existsAction("current", .setLiteral([.int(1)]), .assign(.named("current"), .int(1)))
                )
            ],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a binding diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .assignmentToBinder)
            #expect(diagnostic.stage == .binding)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("unlinked formal symbols fail at the binding gate")
    func unresolvedFormalSymbolBlocksCompilation() {
        let spec = TLASpec(
            name: "UnresolvedSymbol",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [
                .init(
                    name: "step",
                    body: .guard_(.operatorApplication(.reference("Missing", arity: 0), []))
                        && .unchanged(.named("counter"))
                )
            ],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a binding diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedImportedSymbol)
            #expect(diagnostic.stage == .binding)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("local recursive operators remain visible throughout their LET body")
    func localRecursiveOperatorRemainsInScope() throws {
        let recursive = StateExpr.letIn(
            [
                .init(
                    "countDown",
                    parameters: ["current"],
                    domain: .integerRange(.int(0), .int(2)),
                    body: .equal(.variable("current"), .int(0))
                )
            ],
            .functionApply(.variable("countDown"), .int(1))
        )
        let spec = TLASpec(
            name: "LocalRecursion",
            variables: [.init(name: "counter", initial: .int(0))],
            actions: [.init(name: "step", body: .guard_(recursive) && .unchanged(.named("counter")))],
            invariants: []
        )

        _ = try spec.compile()
    }

    @Test("macro-generated consumers and rendering retain the compiled identity")
    func macroGeneratedConsumersUseCompiledPayload() throws {
        let compilation = try syntaxSpecification(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineCanonicalizationTests.swift")
        let repeated = try syntaxSpecification(CompilerPipelineGeneratedModel.self, in: "CompilerPipelineCanonicalizationTests.swift")
        let rendered = try compilation.render().tlaBundle.tla
        let repeatedRendered = try repeated.render().tlaBundle.tla

        #expect(repeated.identity == compilation.identity)
        #expect(rendered == repeatedRendered)
    }

    @Test("#spec lowering preserves each typed variable initialization form")
    func specMacroRetainsInitializationForms() throws {
        let source = try syntaxSource(CompilerPipelineInitializationModel.self, in: "CompilerPipelineCanonicalizationTests.swift").loweredSourceModel()
        let compilation = try source.compile()
        let seed = try #require(source.variables.first { $0.name == "seed" })
        let computed = try #require(source.variables.first { $0.name == "computed" })
        let choice = try #require(source.variables.first { $0.name == "choice" })
        let repeated = try syntaxSpecification(CompilerPipelineInitializationModel.self, in: "CompilerPipelineCanonicalizationTests.swift")

        #expect(seed.initialization == .value(.int(0)))
        #expect(computed.initialization == .expression(.add(.variable("seed"), .int(1))))
        #expect(choice.initialization == .memberOf(.setLiteral([.value(.int(1)), .value(.int(2))])))
        #expect(repeated.identity == compilation.identity)
    }

    @Test("variable initialization follows dependencies instead of declaration order")
    func variableInitializationFollowsDependencies() throws {
        let specification = TLASpec(
            name: "InitializerDependencyOrder",
            variables: [
                .init(name: "firstIndependent", initial: .int(10)),
                .init(
                    name: "derived",
                    initialization: .expression(.add(.variable("choice"), .int(1))),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "secondIndependent", initial: .int(20)),
                .init(
                    name: "choice",
                    initialization: .memberOf(.integerRange(.int(1), .variable("limit"))),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "limit", initial: .int(3)),
                .init(name: "lastIndependent", initial: .int(99))
            ],
            actions: [],
            invariants: []
        )
        let compilation = try specification.compile()
        let states = try CompiledRuntime(compilation: compilation).initialStates()
        let initializationOrder = compilation.semantics.behavior.initializations.map { initialization in
            compilation.layout.variables.first { $0.id == initialization.variable }?.declaration.name
        }

        #expect(initializationOrder == ["firstIndependent", "secondIndependent", "limit", "choice", "derived", "lastIndependent"])
        #expect(Set(try states.map {
            try renderedValue(named: "derived", in: $0, compilation: compilation)
        }) == [.int(2), .int(3), .int(4)])

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        try program.validateInitializationDependencies()
        func reorderedProgram(_ program: CompiledProgram, positions: [Int]) throws -> CompiledProgram {
            try #require(program.behavior.initializations.count == positions.count)
            let source = program.behavior
            let reorderedInitials = positions.map { source.initializations[$0] }
            try #require(reorderedInitials.map(\.variable) != source.initializations.map(\.variable))
            let reordered = CompiledBehavior(checkDeadlock: source.checkDeadlock,
                parameterDomains: source.parameterDomains,
                checkingRegisterInitializations: source.checkingRegisterInitializations,
                validationScenarios: source.validationScenarios,
                initializations: reorderedInitials,
                initialInvariant: source.initialInvariant, actions: source.actions,
                enabledActionIndices: source.enabledActionIndices,
                enabledActionDependencies: source.enabledActionDependencies,
                invariants: source.invariants, reachabilityProperties: source.reachabilityProperties,
                temporalProperties: source.temporalProperties, fairness: source.fairness,
                fairnessProfiles: source.fairnessProfiles, constraint: source.constraint,
                actionConstraint: source.actionConstraint, assume: source.assume)
            return CompiledProgram(identity: program.identity, moduleMetadata: program.moduleMetadata,
                moduleImports: program.moduleImports,
                formalModuleReplacements: program.formalModuleReplacements,
                requiredStandardModules: program.requiredStandardModules, layout: program.layout,
                behavior: reordered, refinements: program.refinements,
                generatedRefinements: program.generatedRefinements, enums: program.enums,
                projections: program.projections, variableTypes: program.variableTypes,
                checkingRegisterTypes: program.checkingRegisterTypes, bindingTypes: program.bindingTypes,
                binderNames: program.binderNames, functions: program.functions,
                authoredAlgorithm: program.authoredAlgorithm)
        }
        for (label, positions, target) in [
            ("independentTie", [1, 0, 2, 3, 4, 5], "secondIndependent"),
            ("laterReadyLimit", [0, 2, 1, 3, 4, 5], "limit"),
            ("newlyReadyRead", [0, 1, 2, 3, 5, 4], "lastIndependent"),
        ] {
            let altered = try reorderedProgram(program, positions: positions)
            do {
                try altered.validateInitializationDependencies()
                Issue.record("Resolved initialization order corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unsupportedGeneratedValueShape)
                #expect(diagnostic.stage == .validation)
                #expect(diagnostic.path == "variables.\(target).initialization")
                #expect(diagnostic.expected == "the first ready variable in declaration order")
            }
        }

        for (label, domain) in [
            ("readyRange", StateExpr.integerRange(.int(1), .variable("limit"))),
            ("readyMathematical", StateExpr.integerSet),
            ("readyMembers", StateExpr.setLiteral([.int(1), .int(2), .variable("limit")])),
            ("readyConditional", StateExpr.ifThenElse(
                .equal(.variable("limit"), .int(3)),
                .setLiteral([.int(1), .int(2), .variable("limit")]),
                .integerRange(.int(1), .variable("limit")))),
        ] {
            var domainSpecification = specification
            let choice = domainSpecification.variables[3]
            domainSpecification.variables[3] = .init(name: choice.name,
                initialization: .memberOf(domain), generatedSwiftType: "Int", origin: choice.origin)
            let domainCompilation = try domainSpecification.compile()
            let domainProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: domainCompilation))
            if domain != .integerSet {
                let domainStates = try CompiledRuntime(program: domainProgram).initialStates()
                #expect(domainStates.count == 3)
                #expect(Set(try domainStates.map {
                    try renderedValue(named: "derived", in: $0, compilation: domainCompilation)
                }) == [.int(2), .int(3), .int(4)])
            }
            let altered = try reorderedProgram(domainProgram,
                positions: domain == .integerSet ? [0, 1, 4, 2, 3, 5] : [0, 1, 2, 5, 3, 4])
            do {
                try altered.validateInitializationDependencies()
                Issue.record("Resolved initialization order corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unsupportedGeneratedValueShape)
                #expect(diagnostic.stage == .validation)
                let target = domain == .integerSet ? "limit" : "lastIndependent"
                #expect(diagnostic.path == "variables.\(target).initialization")
                #expect(diagnostic.expected == "the first ready variable in declaration order")
            }
        }

        var fallible = specification
        for (index, expression) in [
            (0, StateExpr.add(.variable("limit"), .int(Int.max))),
            (2, StateExpr.add(.add(.variable("limit"), .int(1)), .int(Int.max))),
        ] {
            let variable = fallible.variables[index]
            fallible.variables[index] = .init(name: variable.name,
                initialization: .expression(expression), generatedSwiftType: "Int", origin: variable.origin)
        }
        let failureProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: fallible.compile()))
        let failureOrder = failureProgram.behavior.initializations.map { entry in
            failureProgram.layout.variables[entry.variable.ordinal].declaration.name
        }
        #expect(failureOrder == ["limit", "firstIndependent", "secondIndependent", "choice", "derived", "lastIndependent"])
        let firstFailure = try CompiledRuntime(program: failureProgram).initialOutcomes()
        #expect(firstFailure.states.isEmpty)
        #expect(firstFailure.firstFailure == .integerOverflow(.addition, operands: [3, Int.max]))
        let first = try #require(failureProgram.layout.variables.first { $0.declaration.name == "firstIndependent" })
        #expect(firstFailure.firstFailureInitializerOrdinal == first.id.ordinal)
        let changed = try reorderedProgram(failureProgram, positions: [0, 2, 1, 3, 4, 5])
        let changedFailure = try CompiledRuntime(program: changed).initialOutcomes()
        #expect(changedFailure.states.isEmpty)
        #expect(changedFailure.firstFailure == .integerOverflow(.addition, operands: [4, Int.max]))
        let second = try #require(failureProgram.layout.variables.first { $0.declaration.name == "secondIndependent" })
        #expect(changedFailure.firstFailureInitializerOrdinal == second.id.ordinal)
        do {
            try changed.validateInitializationDependencies()
            Issue.record("Resolved initialization order corruption accepted: firstFailurePayload")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.stage == .validation)
            #expect(diagnostic.path == "variables.secondIndependent.initialization")
            #expect(diagnostic.expected == "the first ready variable in declaration order")
        }
    }

    @Test("resolved initialization rejects a forward state read through a formal call")
    func resolvedInitializationRejectsForwardCallRead() throws {
        let compilation = try TLASpec(
            name: "ResolvedInitializerOrder",
            variables: [
                .init(name: "dependent", initialization: .expression(.operatorApplication(
                    .reference("ReadSeed", arity: 0), [])),
                    generatedSwiftType: "Int", origin: .source),
                .init(name: "seed", initial: .int(1))
            ], actions: [], invariants: [],
            formalOperatorDefinitions: [.init(name: "ReadSeed", parameters: [], body: .variable("seed"))]
        ).compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let source = program.behavior
        let reordered = CompiledBehavior(checkDeadlock: source.checkDeadlock,
            parameterDomains: source.parameterDomains,
            checkingRegisterInitializations: source.checkingRegisterInitializations,
            validationScenarios: source.validationScenarios,
            initializations: Array(source.initializations.reversed()),
            initialInvariant: source.initialInvariant, actions: source.actions,
            enabledActionIndices: source.enabledActionIndices,
            enabledActionDependencies: source.enabledActionDependencies,
            invariants: source.invariants, reachabilityProperties: source.reachabilityProperties,
            temporalProperties: source.temporalProperties, fairness: source.fairness,
            fairnessProfiles: source.fairnessProfiles, constraint: source.constraint,
            actionConstraint: source.actionConstraint, assume: source.assume)
        let altered = CompiledProgram(identity: program.identity, moduleMetadata: program.moduleMetadata,
            moduleImports: program.moduleImports,
            formalModuleReplacements: program.formalModuleReplacements,
            requiredStandardModules: program.requiredStandardModules, layout: program.layout,
            behavior: reordered, refinements: program.refinements,
            generatedRefinements: program.generatedRefinements, enums: program.enums,
            projections: program.projections, variableTypes: program.variableTypes,
            checkingRegisterTypes: program.checkingRegisterTypes, bindingTypes: program.bindingTypes,
            binderNames: program.binderNames, functions: program.functions,
            authoredAlgorithm: program.authoredAlgorithm)

        do {
            try altered.validateInitializationDependencies()
            Issue.record("The resolved initialization plan accepted a forward state read")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "variables.dependent.initialization")
            #expect(diagnostic.actual == "unavailable variables seed")
        }
    }

    @Test("variable initialization follows dependencies through formal definitions")
    func variableInitializationFollowsFormalDefinitionDependencies() throws {
        let compilation = try TLASpec(
            name: "FormalInitializerDependency",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(
                        .operatorApplication(.reference("Derived", arity: 0), [])
                    ),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "seed", initial: .int(4))
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Derived",
                    parameters: [],
                    body: .add(.variable("seed"), .int(1))
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(5))
    }

    @Test("a zero-arity formal definition is a variable initializer value")
    func zeroArityFormalDefinitionInitializesVariable() throws {
        let compilation = try TLASpec(
            name: "ZeroArityInitializer",
            variables: [
                .init(
                    name: "value",
                    initialization: .expression(.variable("InitialValue")),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(name: "InitialValue", parameters: [], body: .int(3))
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "value", in: state, compilation: compilation) == .int(3))
    }

    @Test("a formal definition with parameters is not a value")
    func parameterizedFormalDefinitionCannotInitializeVariableWithoutArguments() {
        let spec = TLASpec(
            name: "ParameterizedInitializer",
            variables: [
                .init(
                    name: "value",
                    initialization: .expression(.variable("InitialValue")),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(name: "InitialValue", parameters: [.value("argument")], body: .variable("argument"))
            ]
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a formal operator application diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalOperatorApplication)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("mutually dependent variable initializers fail compilation")
    func mutuallyDependentVariableInitializersFailCompilation() {
        let spec = TLASpec(
            name: "CyclicInitializers",
            variables: [
                .init(
                    name: "downstream",
                    initialization: .expression(.variable("first")),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(
                    name: "first",
                    initialization: .expression(.variable("second")),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(
                    name: "second",
                    initialization: .expression(.variable("first")),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a cyclic variable-initialization diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicVariableInitialization)
            #expect(diagnostic.actual == "dependency cycle first -> second -> first")
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("a self-dependent variable initializer fails compilation")
    func selfDependentVariableInitializerFailsCompilation() {
        let spec = TLASpec(
            name: "SelfDependentInitializer",
            variables: [
                .init(
                    name: "value",
                    initialization: .expression(.variable("value")),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected a cyclic variable-initialization diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .cyclicVariableInitialization)
            #expect(diagnostic.actual == "dependency cycle value -> value")
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("unused local operators do not create variable-initialization cycles")
    func unusedLocalOperatorsDoNotCreateInitializationCycles() throws {
        let compilation = try TLASpec(
            name: "UnusedLocalInitializerOperator",
            variables: [
                .init(
                    name: "owner",
                    initialization: .expression(.letIn([
                        .init("unused", body: .variable("owner"))
                    ], .int(1))),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: []
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "owner", in: state, compilation: compilation) == .int(1))
    }

    @Test("action enabledness cannot initialize a variable")
    func actionEnablednessCannotInitializeVariable() {
        let spec = TLASpec(
            name: "DirectEnabledInitializer",
            variables: [
                .init(
                    name: "ready",
                    initialization: .expression(.enabledAction("stay")),
                    generatedSwiftType: "Bool",
                    origin: .source
                )
            ],
            actions: [.init(name: "stay", body: .unchanged(.named("ready")))],
            invariants: []
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected action enabledness to be rejected in a variable initializer")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .actionEnablednessInInitializer)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "variables.ready.initialization")
            #expect(diagnostic.actual == "the initializer evaluates action enabledness")
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("formal definitions cannot hide action enabledness in variable initializers")
    func formalDefinitionCannotHideEnablednessInVariableInitialization() {
        let spec = TLASpec(
            name: "EnabledInitializer",
            variables: [
                .init(
                    name: "ready",
                    initialization: .expression(
                        .operatorApplication(.reference("IsReady", arity: 0), [])
                    ),
                    generatedSwiftType: "Bool",
                    origin: .source
                )
            ],
            actions: [.init(name: "stay", body: .unchanged(.named("ready")))],
            invariants: [],
            formalOperatorDefinitions: [
                .init(name: "IsReady", parameters: [], body: .enabledAction("stay"))
            ]
        )

        do {
            _ = try spec.compile()
            Issue.record("Expected action enabledness to be rejected through the formal definition")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .actionEnablednessInInitializer)
            #expect(diagnostic.path == "variables.ready.initialization")
            #expect(diagnostic.actual == "the initializer evaluates action enabledness")
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("unused operator arguments do not create variable-initialization dependencies")
    func unusedOperatorArgumentsDoNotCreateInitializationDependencies() throws {
        let compilation = try TLASpec(
            name: "UnusedInitializerOperatorArgument",
            variables: [
                .init(
                    name: "owner",
                    initialization: .expression(.operatorApplication(
                        .reference("Ignore", arity: 2),
                        [
                            .operator(.lambda(.init(
                                parameters: ["ignored"],
                                body: .variable("owner")
                            ))),
                            .value(.int(1))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Ignore",
                    parameters: [.operator("operation", arity: 1), .value("value")],
                    body: .variable("value")
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "owner", in: state, compilation: compilation) == .int(1))
    }

    @Test("invoked operator arguments retain variable-initialization dependencies")
    func invokedOperatorArgumentsRetainInitializationDependencies() throws {
        let compilation = try TLASpec(
            name: "InvokedInitializerOperatorArgument",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.operatorApplication(
                        .reference("Apply", arity: 2),
                        [
                            .operator(.lambda(.init(
                                parameters: ["ignored"],
                                body: .variable("source")
                            ))),
                            .value(.int(0))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(4))
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Apply",
                    parameters: [.operator("operation", arity: 1), .value("value")],
                    body: .operatorApplication(
                        .reference("operation", arity: 1),
                        [.value(.variable("value"))]
                    )
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(4))
    }

    @Test("bounded local calls retain variable-initialization dependencies from their arguments")
    func boundedLocalCallsRetainInitializationDependencies() throws {
        let compilation = try TLASpec(
            name: "BoundedLocalInitializerDependency",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.letIn([
                        .init(
                            "Bounded",
                            parameters: ["candidate"],
                            domain: .setLiteral([.int(0)]),
                            body: .int(1)
                        )
                    ], .recursiveCall("Bounded", [.variable("source")]))),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(0))
            ],
            actions: [],
            invariants: []
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(1))
    }

    @Test("recursive call arguments retain variable-initialization dependencies")
    func recursiveCallArgumentsRetainInitializationDependencies() throws {
        let compilation = try TLASpec(
            name: "RecursiveInitializerDependency",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.recursiveCall("Resolve", [.int(1)])),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(0))
            ],
            actions: [],
            invariants: [],
            recursiveFuncs: [
                .init(
                    name: "Resolve",
                    params: ["candidate"],
                    body: .ifThenElse(
                        .equal(.variable("candidate"), .int(0)),
                        .variable("candidate"),
                        .recursiveCall("Resolve", [.variable("source")])
                    )
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(0))
    }

    @Test("unused recursive operator arguments do not create variable-initialization cycles")
    func unusedRecursiveOperatorArgumentsDoNotCreateInitializationCycles() throws {
        let compilation = try TLASpec(
            name: "UnusedRecursiveInitializerOperator",
            variables: [
                .init(
                    name: "owner",
                    initialization: .expression(.operatorApplication(
                        .reference("Resolve", arity: 2),
                        [
                            .operator(.lambda(.init(parameters: ["unused"], body: .int(0)))),
                            .value(.bool(false))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(
                    name: "dependent",
                    initialization: .expression(.variable("owner")),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Resolve",
                    parameters: [.operator("ignored", arity: 1), .value("stop")],
                    body: .ifThenElse(
                        .variable("stop"),
                        .int(1),
                        .operatorApplication(
                            .reference("Resolve", arity: 2),
                            [
                                .operator(.lambda(.init(
                                    parameters: ["unused"],
                                    body: .variable("dependent")
                                ))),
                                .value(.bool(true))
                            ]
                        )
                    )
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "owner", in: state, compilation: compilation) == .int(1))
        #expect(try renderedValue(named: "dependent", in: state, compilation: compilation) == .int(1))
    }

    @Test("forwarded recursive operator arguments terminate variable-initialization analysis")
    func forwardedRecursiveOperatorArgumentsTerminateInitializationAnalysis() throws {
        let compilation = try TLASpec(
            name: "ForwardedRecursiveInitializerOperator",
            variables: [
                .init(
                    name: "value",
                    initialization: .expression(.operatorApplication(
                        .reference("Resolve", arity: 2),
                        [
                            .operator(.lambda(.init(parameters: ["ignored"], body: .int(1)))),
                            .value(.bool(true))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Resolve",
                    parameters: [.operator("operation", arity: 1), .value("stop")],
                    body: .ifThenElse(
                        .variable("stop"),
                        .operatorApplication(
                            .reference("operation", arity: 1),
                            [.value(.int(0))]
                        ),
                        .operatorApplication(
                            .reference("Resolve", arity: 2),
                            [
                                .operator(.reference("operation", arity: 1)),
                                .value(.bool(true))
                            ]
                        )
                    )
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "value", in: state, compilation: compilation) == .int(1))
    }

    @Test("recursive operator lambdas retain their call-site lexical scope")
    func recursiveOperatorLambdasRetainCallSiteScope() throws {
        let compilation = try TLASpec(
            name: "RecursiveInitializerOperatorScope",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.operatorApplication(
                        .reference("Resolve", arity: 2),
                        [
                            .operator(.lambda(.init(
                                parameters: ["ignored"],
                                body: .variable("source")
                            ))),
                            .value(.bool(false))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(4))
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Resolve",
                    parameters: [.operator("operation", arity: 1), .value("stop")],
                    body: .ifThenElse(
                        .variable("stop"),
                        .operatorApplication(
                            .reference("operation", arity: 1),
                            [.value(.int(0))]
                        ),
                        .operatorApplication(
                            .reference("Resolve", arity: 2),
                            [
                                .operator(.lambda(.init(
                                    parameters: ["value"],
                                    body: .operatorApplication(
                                        .reference("operation", arity: 1),
                                        [.value(.variable("value"))]
                                    )
                                ))),
                                .value(.bool(true))
                            ]
                        )
                    )
                )
            ]
        ).compile()
        let initializationOrder = compilation.semantics.behavior.initializations.map { initialization in
            compilation.layout.variables.first { $0.id == initialization.variable }?.declaration.name
        }
        let state = try firstCompiledState(in: compilation)

        #expect(initializationOrder == ["source", "derived"])
        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(4))
    }

    @Test("recursive operator demands reach every rotated parameter")
    func recursiveOperatorDemandsReachEveryRotatedParameter() throws {
        let constantZero = FormalOperator.lambda(.init(parameters: ["ignored"], body: .int(0)))
        let compilation = try TLASpec(
            name: "RotatedRecursiveInitializerOperators",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.operatorApplication(
                        .reference("Resolve", arity: 3),
                        [
                            .operator(constantZero),
                            .operator(constantZero),
                            .value(.int(2))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(4))
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Resolve",
                    parameters: [
                        .operator("first", arity: 1),
                        .operator("second", arity: 1),
                        .value("remaining")
                    ],
                    body: .ifThenElse(
                        .equal(.variable("remaining"), .int(0)),
                        .operatorApplication(
                            .reference("first", arity: 1),
                            [.value(.int(0))]
                        ),
                        .operatorApplication(
                            .reference("Resolve", arity: 3),
                            [
                                .operator(.reference("second", arity: 1)),
                                .operator(.lambda(.init(
                                    parameters: ["ignored"],
                                    body: .variable("source")
                                ))),
                                .value(.subtract(.variable("remaining"), .int(1)))
                            ]
                        )
                    )
                )
            ]
        ).compile()
        let initializationOrder = compilation.semantics.behavior.initializations.map { initialization in
            compilation.layout.variables.first { $0.id == initialization.variable }?.declaration.name
        }
        let state = try firstCompiledState(in: compilation)

        #expect(initializationOrder == ["source", "derived"])
        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(4))
    }

    @Test("recursive operator arguments retain transitive variable-initialization dependencies")
    func recursiveOperatorArgumentsRetainTransitiveInitializationDependencies() throws {
        let compilation = try TLASpec(
            name: "RecursiveInitializerOperatorDependency",
            variables: [
                .init(
                    name: "derived",
                    initialization: .expression(.operatorApplication(
                        .reference("Resolve", arity: 3),
                        [
                            .operator(.lambda(.init(parameters: ["ignored"], body: .int(0)))),
                            .value(.int(0)),
                            .value(.bool(false))
                        ]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(name: "source", initial: .int(4))
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(
                    name: "Resolve",
                    parameters: [
                        .operator("operation", arity: 1),
                        .value("candidate"),
                        .value("stop")
                    ],
                    body: .ifThenElse(
                        .variable("stop"),
                        .operatorApplication(
                            .reference("operation", arity: 1),
                            [.value(.variable("candidate"))]
                        ),
                        .operatorApplication(
                            .reference("Resolve", arity: 3),
                            [
                                .operator(.lambda(.init(
                                    parameters: ["value"],
                                    body: .variable("value")
                                ))),
                                .value(.variable("source")),
                                .value(.bool(true))
                            ]
                        )
                    )
                )
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "derived", in: state, compilation: compilation) == .int(4))
    }

    @Test("formal values remain substitutional during variable initialization")
    func formalValuesRemainSubstitutionalDuringInitialization() throws {
        let compilation = try TLASpec(
            name: "UnusedInitializerValue",
            variables: [
                .init(
                    name: "operatorValue",
                    initialization: .expression(.operatorApplication(
                        .reference("Ignore", arity: 1),
                        [.value(.variable("operatorValue"))]
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(
                    name: "letValue",
                    initialization: .expression(.letValue(
                        "ignored",
                        .variable("letValue"),
                        .int(2)
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                ),
                .init(
                    name: "nestedValue",
                    initialization: .expression(.letValue(
                        "outer",
                        .int(3),
                        .operatorApplication(
                            .reference("Identity", arity: 1),
                            [.value(.variable("outer"))]
                        )
                    )),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                .init(name: "Ignore", parameters: [.value("ignored")], body: .int(1)),
                .init(name: "Identity", parameters: [.value("value")], body: .variable("value"))
            ]
        ).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try renderedValue(named: "operatorValue", in: state, compilation: compilation) == .int(1))
        #expect(try renderedValue(named: "letValue", in: state, compilation: compilation) == .int(2))
        #expect(try renderedValue(named: "nestedValue", in: state, compilation: compilation) == .int(3))
    }

    @Test("semantic compilation fields change the identity")
    func semanticFieldsContributeToIdentity() throws {
        let base = TLASpec(
            name: "Fingerprint",
            variables: [NamedVar(name: "value", initial: .int(0))],
            actions: [NamedAction(name: "step", body: .assign(.named("value"), .int(1)))],
            invariants: []
        )
        let variants = [
            TLASpec(name: "Fingerprint", variables: base.variables, actions: base.actions, invariants: [], checkDeadlock: false),
            TLASpec(name: "Fingerprint", variables: base.variables, actions: base.actions, invariants: [], temporalProperties: [.init(name: "Safety", expr: .always(.value(.bool(true))))]),
            TLASpec(name: "Fingerprint", variables: base.variables, actions: base.actions, invariants: [], recursiveFuncs: [.init(name: "CountDown", params: ["n"], body: .variable("n"))]),
            {
                var configured = base
                configured.parameters = [.init(reference: .init(name: "members"),
                    swiftType: "Set<Int>", domain: .setLiteral([.value(.set([.int(1)]))]))]
                return configured
            }(),
            TLASpec(name: "Fingerprint", variables: base.variables, actions: base.actions, invariants: [], extendsModules: [.naturals])
        ]

        let identity = try base.compile().identity
        for variant in variants {
            let variantIdentity = try variant.compile().identity
            #expect(variantIdentity != identity)
        }
    }

    @Test("compiled layout owns direct action rendered names")
    func compiledLayoutOwnsDirectActionRenderedNames() throws {
        let compilation = try TLASpec(
            name: "DirectActionNames",
            variables: [NamedVar(name: "value", initial: .int(0))],
            actions: [
                .init(name: "procedure.work.enter", body: .assign(.named("value"), .int(1))),
                .init(name: "procedure_work_enter", body: .assign(.named("value"), .int(2)))
            ],
            invariants: []
        ).compile()

        #expect(compilation.description.actions.map(\.renderedName) == [
            "procedure_work_enter",
            "procedure_work_enter__2"
        ])
        let source = try compilation.render().tlaBundle.tla
        #expect(source.contains("procedure_work_enter =="))
        #expect(source.contains("procedure_work_enter__2 =="))
    }

    @Test("identity includes action domains, all initialisation forms, and imported semantics")
    func structuralFieldsContributeToIdentity() throws {
        let base = TLASpec(
            name: "StructuralFingerprint",
            variables: [NamedVar(name: "value", initial: .int(0))],
            actions: [NamedAction(name: "step", body: .assign(.named("value"), .int(1)), bindings: [
                .init(name: "choice", values: [.int(0), .int(1)])
            ])],
            invariants: []
        )
        let importedA = TLASpec(
            name: "Imported",
            variables: [NamedVar(name: "inner", initial: .int(0))],
            actions: [NamedAction(name: "stay", body: .unchanged(.named("inner")))],
            invariants: []
        )
        let importedB = TLASpec(
            name: "Imported",
            variables: [NamedVar(name: "inner", initial: .int(1))],
            actions: [NamedAction(name: "stay", body: .unchanged(.named("inner")))],
            invariants: []
        )
        let variants = [
            TLASpec(name: "StructuralFingerprint", variables: base.variables, actions: [
                .init(name: "step", body: .assign(.named("value"), .int(1)), bindings: [.init(name: "choice", values: [.int(0), .int(2)])])
            ], invariants: []),
            TLASpec(name: "StructuralFingerprint", variables: [
                .init(
                    name: "value",
                    initialization: .expression(.value(.int(1))),
                    generatedSwiftType: "Int",
                    origin: .source
                )
            ], actions: base.actions, invariants: []),
            TLASpec(name: "StructuralFingerprint", variables: base.variables, actions: base.actions, invariants: [], imports: [importedA]),
            TLASpec(name: "StructuralFingerprint", variables: base.variables, actions: base.actions, invariants: [], imports: [importedB])
        ]

        let identity = try base.compile().identity
        for variant in variants {
            let variantIdentity = try variant.compile().identity
            #expect(variantIdentity != identity)
        }
        let importedAIdentity = try variants[2].compile().identity
        let importedBIdentity = try variants[3].compile().identity
        #expect(importedAIdentity != importedBIdentity)
    }

    @Test("nested set values with separator-bearing strings have distinct identities")
    func separatorBearingSetValuesDoNotCollide() throws {
        let split = Var<SetExpr<String>>("value", SetExpr("a", "b"))
        let embedded = Var<SetExpr<String>>("value", SetExpr("a\u{1E}string|b"))
        let splitValues = TLASpec("SeparatorCollision") { Variable(split) }
        let embeddedSeparator = TLASpec("SeparatorCollision") { Variable(embedded) }

        let splitIdentity = try splitValues.compile().identity
        let embeddedIdentity = try embeddedSeparator.compile().identity
        #expect(splitIdentity != embeddedIdentity)
    }

    @Test("invalid action parameter declarations fail during compilation")
    func invalidActionParameterDeclarationsFailDuringCompilation() {
        let specification = TLASpec(
            name: "InvalidActionParameters",
            variables: [NamedVar(name: "value", initial: .int(0))],
            actions: [
                .init(
                    name: "advance",
                    body: .assign(.named("value"), .int(1)),
                    bindings: [.init(name: "", values: [.int(1)])]
                )
            ],
            invariants: []
        )

        do {
            _ = try specification.compile()
            Issue.record("Expected invalid action parameters to fail compilation")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidActionBinding)
            #expect(diagnostic.stage == .binding)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("invalid formal declarations fail during compilation")
    func invalidFormalDeclarationsFailDuringCompilation() {
        let specifications = [
            TLASpec(name: "InvalidVariable", variables: [.init(name: "IF", initial: .int(0))], actions: [], invariants: []),
            TLASpec(name: "InvalidInvariant", variables: [], actions: [], invariants: [.init(name: "Bad Name", body: .bool(true))]),
            TLASpec(name: "InvalidTemporal", variables: [], actions: [], invariants: [], temporalProperties: [.init(name: "TEMPORAL", expr: .always(.bool(true)))]),
            TLASpec(name: "InvalidConstant", variables: [], constants: [.init("CONSTANT", .int(1))], actions: [], invariants: []),
            TLASpec(name: "InvalidOperator", variables: [], actions: [], invariants: [], formalOperatorDefinitions: [.init(name: "", parameters: [], body: .bool(true))])
        ]

        for specification in specifications {
            do {
                _ = try specification.compile()
                Issue.record("Expected \(specification.name) to fail compilation")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .invalidFormalDeclaration)
                #expect(diagnostic.stage == .validation)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error)")
            }
        }
    }

    @Test("compiled layout owns legal rendered action names")
    func compiledLayoutOwnsRenderedActionNames() throws {
        let compilation = try TLASpec(
            name: "RenderedActionName",
            variables: [.init(name: "value", initial: .int(0))],
            actions: [.init(name: "IF", body: .unchanged(.named("value")))],
            invariants: []
        ).compile()

        #expect(compilation.description.actions[0].name == "IF")
        #expect(compilation.description.actions[0].renderedName == "_IF")
    }
}
