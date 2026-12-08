import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
@testable import SwiftTLA
import SwiftTLAMacros

@Suite("PlusCal algorithm builders")
struct AlgorithmBuilderTests {
    @Test("Algorithm control stays separate from enclosing state named pc and pc_1", arguments: [false, true])
    func controlAvoidsEnclosingState(perProcess: Bool) throws {
        let pc = Var<Int>("pc")
        let sibling = Var<Int>("pc_1")
        let algorithm = Algorithm("Counter") {
            if perProcess {
                Each(Set<Int>([1])) { _ in
                    Do(TestControlLabel.increment) { Assign(pc, to: pc + 1) }
                }
            } else {
                Do(TestControlLabel.increment) { Assign(pc, to: pc + 1) }
            }
        }
        let compiled = try TLASpec("EnclosingState") {
            Variable(pc, 4)
            Variable(sibling, 9)
            algorithm
        }.compile()
        let counter = try #require(compiled.layout.programCounterID())
        let source = try #require(compiled.layout.testVariableID(named: "pc"))
        let other = try #require(compiled.layout.testVariableID(named: "pc_1"))
        #expect(counter != source && counter != other)
        let runtime = CompiledRuntime(compilation: compiled)
        let initial = try #require(try runtime.initialStates().first)
        let next = try #require(try runtime.successors(from: initial).first)
        #expect(try next.state.value(for: source) == .integer(5))
        #expect(try next.state.value(for: other) == .integer(9))
        #expect(try next.state.value(for: counter) != initial.value(for: counter))
    }

    @Test("Generic integer expressions retain their type through execution")
    func genericIntegerExpressions() throws {
        func combined(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Int> {
            (lhs + rhs) * 2 - 1
        }
        let specification = TLASpec("GenericArithmetic") {
            let left = Var<Int>("left")
            Variable(left, 3)
            let right = Var<Int>("right")
            Variable(right, 2)
            Algorithm("GenericArithmetic") {
                Do(TestControlLabel.advance) { Assign(left, to: combined(left, right)) }
            }
        }
        let (compilation, initial) = try initialState(of: specification)
        let next = try successor(named: "advance", in: compilation, from: initial)
        #expect(try value(named: "left", in: next, compilation: compilation) == .int(9))
    }

    @Test("Comparisons and Boolean composition retain declaration types")
    func typedPredicates() throws {
        func greater(_ lhs: some TypedExpression<Int>, _ rhs: some TypedExpression<Int>) -> Expr<Bool> {
            (lhs > rhs) && !(lhs <= rhs) && (lhs != rhs)
        }
        let specification = TLASpec("TypedPredicates") {
            let left = Var<Int>("left")
            Variable(left, 3)
            let right = Var<Int>("right")
            Variable(right, 2)
            let ready = Var<Bool>("ready")
            Variable(ready, greater(left, right))
            Algorithm("TypedPredicates") {
                Do(TestControlLabel.advance) {
                    Assign(ready, to: (left < right) || (left == right))
                }
            }
        }
        let (compilation, initial) = try initialState(of: specification)
        #expect(try value(named: "ready", in: initial, compilation: compilation) == .bool(true))
        let next = try successor(named: "advance", in: compilation, from: initial)
        #expect(try value(named: "ready", in: next, compilation: compilation) == .bool(false))
    }

    @Test("A step guard protects every branch and retains reached failures", arguments: [false, true], [false, true])
    func wholeStepGuard(enabled: Bool, disabledAlternative: Bool) throws {
        let specification = TLASpec("GuardedBranches") {
            let ready = Var<Bool>("ready")
            Variable(ready, enabled)
            let valueField = Var<Int>("value")
            Variable(valueField, 0)
            let changed = Var<Bool>("changed")
            Variable(changed, false)
            let divisor = Var<Int>("divisor")
            Variable(divisor, 0)
            Algorithm("GuardedBranches") {
                Do(TestControlLabel.advance, when: ready) {
                    Assign(changed, to: true)
                    Either {
                        if disabledAlternative {
                            Guard(1.expr / divisor > 0)
                            Guard(false.expr)
                        }
                        Assign(valueField, to: 1)
                    } or: {
                        Assign(valueField, to: 2)
                    }
                }
            }
        }
        let (compilation, initial) = try initialState(of: specification)
        let from: CompiledState
        if enabled && disabledAlternative {
            #expect(throws: EvalError.divisionByZero) {
                try successors(named: "advance", in: compilation, from: initial)
            }
            #expect(try !compilation.render().intrinsicInvariantNames.isEmpty)
            let divisor = try #require(compilation.layout.testVariableID(named: "divisor"))
            from = try initial.updating(divisor, to: .integer(1))
        } else {
            from = initial
        }
        let next = try successors(named: "advance", in: compilation, from: from)
        #expect(next.count == (enabled ? (disabledAlternative ? 1 : 2) : 0))
        if enabled && disabledAlternative {
            let sibling = try #require(next.first)
            #expect(try value(named: "value", in: sibling, compilation: compilation) == .int(2))
        }
        for state in next {
            #expect(try value(named: "changed", in: state, compilation: compilation) == .bool(true))
        }
        #expect(try value(named: "changed", in: initial, compilation: compilation) == .bool(false))
    }

    @Test("compilation rejects multiple Algorithms")
    func rejectsMultipleAlgorithms() {
        let specification = TLASpec("MultipleAlgorithms") {
            Algorithm("First") {
                Do(TestControlLabel.done) { Stop() }
            }
            Algorithm("Second") {
                Do(TestControlLabel.done) { Stop() }
            }
        }

        do {
            _ = try specification.compile()
            Issue.record("Expected multiple Algorithm declarations to fail compilation.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateAlgorithm)
            #expect(diagnostic.path == "algorithms")
        } catch {
            Issue.record("Expected CompilationDiagnostic, received \(error).")
        }
    }

    @Test("model-level temporal properties appear once in both formal exports")
    func modelTemporalPropertyExports() throws {
        let source = TLASpec("ModelProgress") {
            let value = Var<Int>("value")
            Variable(value, 0)
            Algorithm("Advance") {
                Do(TestControlLabel.advance) { Assign(value, to: 1) }
            }
            Eventually("Progress", value == 1)
        }
        let rendered = try source.compile().render()
        for text in [rendered.tlaBundle.tla, try rendered.plusCalBundle().root.tla] {
            #expect(text.components(separatedBy: "Progress == <>(value = 1)").count == 2)
        }
    }

    @Test("specializing a lowered Algorithm preserves its authored PlusCal plan")
    func specializationPreservesAuthoredPlusCalPlan() throws {
        let source = TLASpec("SpecializedAlgorithm") {
            let value = Var<Int>("value")
            Variable(value, 0)
            Algorithm("SpecializedAlgorithm") {
                Do(TestControlLabel.advance) {
                    Assign(value, to: value + 1)
                }
            }
        }
        let lowered = try source.loweredSourceModel()
        let specialized = lowered.specializing(parameters: [:])

        #expect(specialized.algorithmPhase == .lowered)
        #expect(specialized.authoredPlusCalAlgorithmPlan?.name == "SpecializedAlgorithm")
        let rendered = try specialized.compile().render().plusCalBundle().root.tla
        #expect(rendered.components(separatedBy: "(*--algorithm SpecializedAlgorithm").count == 2)
    }

    private enum ProcedureName: String, CaseIterable {
        case work
    }

    private enum ProcessActionName: String, CaseIterable {
        case node
    }

    private enum GeneratedSurfaceKey: String, FiniteTLAValueDomain {
        case value

        static let defaultValue = Self.value
        static let finiteValues = [Self.value]
    }

    private func initialState(of spec: TLASpec) throws -> (CompiledSpecification, CompiledState) {
        let compilation = try spec.compile()
        let state = try #require(try CompiledRuntime(compilation: compilation).initialStates().first)
        return (compilation, state)
    }

    private func successor(
        named name: String,
        arguments: [TLAValue] = [],
        in compilation: CompiledSpecification,
        from state: CompiledState
    ) throws -> CompiledState {
        try #require(successors(named: name, arguments: arguments, in: compilation, from: state).first)
    }

    private func successors(
        named name: String,
        arguments: [TLAValue]? = nil,
        in compilation: CompiledSpecification,
        from state: CompiledState
    ) throws -> [CompiledState] {
        let action = try #require(compilation.layout.testActionID(named: name))
        return try CompiledRuntime(compilation: compilation)
            .successors(for: action, from: state)
            .filter {
                guard let arguments else { return true }
                return try $0.arguments.map { try $0.rendered(using: compilation.layout) } == arguments
            }
            .map(\.state)
    }

    private func value(
        named name: String,
        in state: CompiledState,
        compilation: CompiledSpecification
    ) throws -> TLAValue {
        let variable = try #require(compilation.layout.testVariableID(named: name))
        return try state.value(for: variable).rendered(using: compilation.layout)
    }

    @Test("compiler lowers an authored algorithm")
    func compilerLowersAuthoredAlgorithm() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("CompileAtGate") {
            Do(TestControlLabel.advance) { Assign(count, to: count + 1) }
        }
        let source = TLASpec("CompileAtGate") {
            Variable(count, 0)
            algorithm
        }

        #expect(source.variables.map(\.name) == ["count"])
        let compilation = try source.compile()
        #expect(compilation.description.variables.map(\.name) == ["count", "pc"])
        #expect(compilation.description.actions.map(\.name).contains("advance"))
    }

    @Test("top-level typed expression initialization retains its generated state type")
    func topLevelExpressionInitializationRetainsGeneratedStateType() throws {
        let source = TLASpec("TypedTopLevelFunction") {
            let values = Var<Function<GeneratedSurfaceKey, Bool>>("values")
            Variable(values, Function<GeneratedSurfaceKey, Bool>.mapping { _ in false })
            SwiftTLA.Action("Stay") { values.stays }
        }

        let compilation = try source.compile()
        let variable = try #require(
            compilation.layout.variables.first { $0.declaration.name == "values" }
        )

        #expect(variable.generatedSwiftType == "Function<GeneratedSurfaceKey, Bool>")
    }

    @Test("unsupported Algorithm fairness fails before lowering")
    func unsupportedAlgorithmFairnessFailsBeforeLowering() {
        let algorithm = Algorithm("UnsupportedFairness") {
            Do(TestControlLabel.advance) { Stop() }
            WeakFairnessNext()
        }

        do {
            _ = try TLASpec("UnsupportedFairness") { algorithm }.compile()
            Issue.record("Expected unsupported Algorithm fairness to prevent compilation.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAlgorithmFairnessPlacement)
            #expect(diagnostic.stage == .validation)
            #expect(diagnostic.path == "algorithm.components[1]")
            #expect(diagnostic.expected == "Algorithm(..., fairness:) for sequential fairness or Each(..., fairness:) for process fairness")
            #expect(diagnostic.actual == "generic fairness declaration inside Algorithm")
            #expect(diagnostic.nextSafeAction == "Move the fairness requirement to Algorithm or Each.")
        } catch {
            Issue.record("Expected CompilationDiagnostic, received \(error).")
        }
    }

    @Test("unsupported Algorithm fairness in a procedure fails before lowering")
    func unsupportedProcedureFairnessFailsBeforeLowering() {
        let algorithm = Algorithm("UnsupportedProcedureFairness") {
            Procedure(ProcedureName.work) {
                Do(TestControlLabel.advance) { Return() }
                WeakFairnessNext()
            }
        }

        do {
            _ = try TLASpec("UnsupportedProcedureFairness") { algorithm }.compile()
            Issue.record("Expected unsupported procedure fairness to prevent compilation.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAlgorithmFairnessPlacement)
            #expect(diagnostic.stage == .validation)
            #expect(diagnostic.path == "algorithm.components[0].procedure.components[1]")
            #expect(diagnostic.expected == "Algorithm(..., fairness:) for sequential fairness or Each(..., fairness:) for process fairness")
            #expect(diagnostic.actual == "generic fairness declaration inside Algorithm")
            #expect(diagnostic.nextSafeAction == "Move the fairness requirement to Algorithm or Each.")
        } catch {
            Issue.record("Expected CompilationDiagnostic, received \(error).")
        }
    }

    @Test("Algorithm assumptions fail before lowering")
    func algorithmAssumptionsFailBeforeLowering() {
        let algorithm = Algorithm("UnsupportedAssume") {
            Assume(false)
        }

        do {
            _ = try TLASpec("AssumeGate") { algorithm }.compile()
            Issue.record("Expected the Algorithm assumption to prevent compilation.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAlgorithmAssumptionPlacement)
            #expect(diagnostic.stage == .validation)
            #expect(diagnostic.path == "algorithm.components[0]")
            #expect(diagnostic.expected == "an assumption declared in the formal specification")
            #expect(diagnostic.nextSafeAction == "Move the assumption outside Algorithm.")
        } catch {
            Issue.record("Expected CompilationDiagnostic, received \(error).")
        }
    }

    @Test("unsupported temporal refinement targets fail before linking")
    func unsupportedTemporalRefinementTargetsFailBeforeLinking() {
        let abstract = TLASpec("AbstractTarget") {
            FormalDefinition("Spec", parameters: [], body: true)
        }
        let instance = Instance("Abstract", of: abstract)
        for operation in [RefinementDecl.Operator.liveSpec, .liveSpecEquals] {
            let concrete = TLASpec("UnsupportedTarget") {
                instance
                Refinement(_name: "Refines", instance: instance, operator: operation, mappings: [])
            }

            do {
                _ = try concrete.compile()
                Issue.record("Expected \(operation) to prevent compilation.")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unsupportedRefinementTarget)
                #expect(diagnostic.stage == .validation)
                #expect(diagnostic.path == "refinements.Refines.target")
                #expect(diagnostic.expected == "a locally checked refinement target")
                #expect(diagnostic.actual == "\(operation) requires temporal refinement checking")
            } catch {
                Issue.record("Expected CompilationDiagnostic, received \(error).")
            }
        }
    }

    @Test("action completion preserves assigned compiler control state")
    func actionCompletionPreservesAssignedCompilerControlState() {
        let programCounter = NamedVar(
            name: CompilerControlSymbol.programCounter.rawValue,
            initialization: .value(.string("start")),
            origin: .programCounter
        )
        let action = ActionNormalization.complete(
            .assign(.programCounter, .controlLocation(.done)),
            variables: [programCounter]
        )

        #expect(action == .assign(.programCounter, .controlLocation(.done)))
    }

    @Test("rendered action headers use compiled process bindings")
    func renderedActionHeadersUseCompiledProcessBindings() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("BoundProcessHeader") {
            Each(Node.all, fairness: .weak) { _ in
                Do(TestControlLabel.advance) { Assign(count, to: count + 1) }
            }
        }

        let module = try TLASpec("BoundProcessHeader") {
            Variable(count, 0)
            algorithm
        }
            .compile()
            .render().tlaBundle
            .tla
        #expect(module.contains("advance(_process) =="))
        #expect(module.contains("__swift_tla_binder_") == false)
    }

    @Test("algorithm builder preserves the order of many elements")
    func algorithmBuilderPreservesManyElementOrder() {
        let algorithm = Algorithm("OrderedElements") {
            Do(TestControlLabel.acquire) { Stop() }
            Do(TestControlLabel.advance) { Stop() }
            Do(TestControlLabel.check) { Stop() }
            Do(TestControlLabel.choose) { Stop() }
            Do(TestControlLabel.copy) { Stop() }
            Do(TestControlLabel.done) { Stop() }
            Do(TestControlLabel.enter) { Stop() }
            Do(TestControlLabel.finish) { Stop() }
            Do(TestControlLabel.hold) { Stop() }
            Do(TestControlLabel.increment) { Stop() }
            Do(TestControlLabel.mark) { Stop() }
            Do(TestControlLabel.open) { Stop() }
        }

        #expect(algorithm.model.sequentialSteps.map(\.label.name) == [
            "acquire", "advance", "check", "choose", "copy", "done",
            "enter", "finish", "hold", "increment", "mark", "open"
        ])
    }

    @Test("Each records its process identity structurally")
    func eachRecordsCurrentProcess() {
        let algorithm = Algorithm("CurrentProcess") {
            Each(Node.all) { node in
                Do(AlgorithmLabel.receive) { Assert(node.expr == node.expr) }
            }
        }

        guard case .process(let process) = algorithm.model.components.first,
              case .step(let step) = process.components.first,
              case .assert(let condition) = step.statements.first
        else {
            Issue.record("Expected one process assertion")
            return
        }
        #expect(condition == .equal(.currentProcess, .currentProcess))
    }

    @Test("current-process replacement preserves lexical bindings")
    func currentProcessReplacementPreservesLexicalBindings() {
        let expression = StateExpr.forAll(
            .setLiteral([.int(1)]),
            "self",
            .equal(.currentProcess, .variable("self"))
        )

        #expect(expression.replacingCurrentProcess(with: .variable("self")) == .forAll(
            .setLiteral([.int(1)]),
            "self_1",
            .equal(.variable("self"), .variable("self_1"))
        ))

        let statement = AlgorithmStatementModel.letBinding(
            variable: "self",
            value: .int(1),
            [.assert(.equal(.currentProcess, .variable("self")))]
        )
        #expect(statement.replacingCurrentProcess(with: .variable("self")) == .letBinding(
            variable: "self_1",
            value: .int(1),
            [.assert(.equal(.variable("self"), .variable("self_1")))]
        ))
    }

    @Test("Renaming a process binder keeps the free declaration used only in a choice domain")
    func preservesFreeChoiceDomainDuringProcessSubstitution() throws {
        let domain = StateExpr.setLiteral([.variable("self_1")])
        let statement = AlgorithmStatementModel.letBinding(variable: "self", value: .int(1), [
            .choose(variable: "member", domain: domain, [.assert(.equal(.currentProcess, .variable("self")))])
        ])
        guard case .letBinding(let binder, _, let body) = statement.replacingCurrentProcess(with: .variable("self")),
              case .choose(_, let returnedDomain, let branch) = try #require(body.first) else {
            Issue.record("The returned statement lost its choice")
            return
        }
        #expect(returnedDomain == domain)
        #expect(binder != "self_1", "The returned LET captured the entry declaration in the choice domain")
        #expect(branch == [.assert(.equal(.variable("self"), .variable(binder)))])
    }

    @Test("process-local family references preserve lexical bindings")
    func processLocalFamilyReplacementPreservesLexicalBindings() {
        let local = ProcessScope().localVar(_name: "count", initial: 0)
        #expect(local.family(for: Node.self).raw == .processLocalFamily("count"))

        let expression = StateExpr.forAll(
            .setLiteral([.int(1)]),
            "count",
            .equal(.processLocalFamily("count"), .variable("count"))
        )
        #expect(expression.replacingProcessLocalFamily(named: "count", with: .variable("count")) == .forAll(
            .setLiteral([.int(1)]),
            "count_1",
            .equal(.variable("count"), .variable("count_1"))
        ))

        let statement = AlgorithmStatementModel.letBinding(
            variable: "count",
            value: .int(1),
            [.assert(.equal(.processLocalFamily("count"), .variable("count")))]
        )
        #expect(statement.replacingProcessLocalFamily(named: "count", with: .variable("count")) == .letBinding(
            variable: "count_1",
            value: .int(1),
            [.assert(.equal(.variable("count"), .variable("count_1")))]
        ))
    }

    @Test("statement macros expand into their surrounding atomic block")
    func expandsTypedStatementMacro() throws {
        let lock = Var<Int>("lock")
        let algorithm = Algorithm("MacroLock") {
            let acquire = Macro { (value: MacroParameter<Int>) in
                Guard(value == 1)
                Assign(value, to: 0)
            }
            let release = Macro { (value: MacroParameter<Int>) in
                Assign(value, to: 1)
            }

            Each(Node.all) { _ in
                Do(TestControlLabel.acquire) { acquire(lock) }
                Do(TestControlLabel.release) { release(lock) }
            }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec("MacroLock") {
            Variable(lock, 1)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "acquire", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "lock", in: next, compilation: compilation) == .int(0))
    }

    @Test("two-parameter statement macros bind each argument in caller scope")
    func expandsTwoParameterStatementMacro() throws {
        let destination = Var<Int>("destination")
        let source = Var<Int>("source")
        let algorithm = Algorithm("CopyValue") {
            let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                Assign(target, to: value.expr)
            }

            Do(TestControlLabel.copy) { copy(destination, source) }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec("CopyValue") {
            Variable(destination, 0)
            Variable(source, 7)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "copy", in: compilation, from: initial)
        #expect(try value(named: "destination", in: next, compilation: compilation) == .int(7))
        #expect(try value(named: "source", in: next, compilation: compilation) == .int(7))
    }

    @Test("statement macros retain formal expression arguments in read positions")
    func expandsExpressionMacroArguments() throws {
        let destination = Var<Int>("destination")
        let source = Var<Int>("source")
        let algorithm = Algorithm("OffsetValue") {
            let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                Assign(target, to: value.expr)
            }

            Do(TestControlLabel.copy) { copy(destination, source.expr + 1) }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec("OffsetValue") {
            Variable(destination, 0)
            Variable(source, 7)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "copy", in: compilation, from: initial)
        #expect(try value(named: "destination", in: next, compilation: compilation) == .int(8))
    }

    @Test("statement macros report expression assignment targets during validation")
    func rejectsExpressionMacroAssignmentTarget() {
        let destination = Var<Int>("destination")
        let algorithm = Algorithm("RejectedMacroTarget") {
            let write = Macro { (target: MacroParameter<Int>) in
                Assign(target, to: 0)
            }

            Do(TestControlLabel.write) { write(destination.expr + 1) }
        }

        #expect(algorithm.validate().map(\.code).contains(.statementMacroAssignmentTarget))
        let spec = TLASpec("RejectedMacroTarget") {
            Variable(destination, 0)
            algorithm
        }
        #expect(throws: CompilationDiagnostic.self) {
            try spec.compile()
        }
    }

    @Test("algorithm substitution preserves lexical scope and writable targets")
    func substitutesAlgorithmStatementsStructurally() {
        let capture = AlgorithmStatementModel.letBinding(
            variable: "source",
            value: .value(.int(0)),
            [
                .set(target: .root("parameter"), value: .variable("parameter"))
            ]
        )
        let substituted = capture.substitutingVariable(
            "parameter",
            with: .variable("source"),
            assignmentTargets: .replaceWhenVariable
        )

        guard case .letBinding(variable: let binder, value: _, let body) = substituted,
              case .set(let target, let value) = body.first,
              case .root(let root) = target
        else {
            Issue.record("Expected a capture-safe bound assignment.")
            return
        }
        #expect(binder == "source_1")
        #expect(root == "source")
        #expect(value == .variable("source"))

        let shadowed = AlgorithmStatementModel.letBinding(
            variable: "parameter",
            value: .variable("parameter"),
            [
                .set(target: .root("parameter"), value: .variable("parameter"))
            ]
        ).substitutingVariable(
            "parameter",
            with: .variable("source"),
            assignmentTargets: .replaceWhenVariable
        )

        guard case .letBinding(variable: let shadowBinder, value: let definition, let shadowBody) = shadowed,
              case .set(let shadowTarget, let shadowValue) = shadowBody.first,
              case .root(let shadowRoot) = shadowTarget
        else {
            Issue.record("Expected a shadowed assignment.")
            return
        }
        #expect(shadowBinder == "parameter")
        #expect(definition == .variable("source"))
        #expect(shadowRoot == "parameter")
        #expect(shadowValue == .variable("parameter"))
    }

    @Test("typed procedure builders use deterministic formal parameter slots")
    func buildsTypedProcedure() throws {
        let output = Var<Int>("output")
        let algorithm = Algorithm("ProcedureBuilder") {
            Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, scope in
                let offset = scope.localVar(_name: "offset", initial: 1)
                Do(TestControlLabel.enter) {
                    Assign(output, to: value.expr + offset.expr)
                    Return()
                }
            })
            Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
            Do(TestControlLabel.finished) { Stop() }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec(algorithm.model.name) {
            Variable(output, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let afterCall = try successor(named: "start", in: compilation, from: initial)
        #expect(try value(named: "parameter0", in: afterCall, compilation: compilation) == .int(7))
        #expect(try value(named: "pc", in: afterCall, compilation: compilation) == .string("enter"))

        let rendered = try TLASpec("ProcedureBuilderExport") {
            FormalDefinition("Marker", parameters: [], body: .value(.string("procedure.work.enter")))
            Variable(output, 0)
            algorithm
        }.compile().render().tlaBundle.tla
        #expect(rendered.contains("Marker == \"procedure.work.enter\""))
        #expect(rendered.contains("pc' = \"enter\""))
        #expect(!rendered.contains("pc' = \"procedure.work.enter\""))
    }

    @Test("procedure source bindings normalize to builder formal slots")
    func generatedProcedureKeepsParserFidelity() throws {
        let output = Var<Int>("output")
        let algorithm = Algorithm("ProcedureBuilder") {
            Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, scope in
                let offset = scope.localVar(_name: "offset", initial: 1)
                Do(TestControlLabel.enter) {
                    Assign(output, to: value.expr + offset.expr)
                    Return()
                }
            })
            Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
            Do(TestControlLabel.finished) { Stop() }
        }
        let built = try TLASpec(algorithm.model.name) {
            Variable(output, 0)
            algorithm
        }.compile()
        let parsed = try syntaxFrontEndSpecification(named: "ProcedureBuilder", stringEnums: [
            "TestControlLabel": ["enter", "start", "finished"], "ProcedureName": ["work"]
        ], """
        {
            let output = Var<Int>("output")
            Variable(output, 0)
            let ProcedureBuilder = Algorithm {
                Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, scope in
                    let offset = scope.localVar(_name: "offset", initial: 1)
                    Do(TestControlLabel.enter) {
                        Assign(output, to: value.expr + offset.expr)
                        Return()
                    }
                })
                Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
                Do(TestControlLabel.finished) { Stop() }
            }
            ProcedureBuilder
        }
        """)
        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let compiled = try parsed.compile()
        #expect(built.description.variables.map(\.name).contains("parameter0"))
        #expect(compiled.description.variables.map(\.name).contains("parameter0"))
        #expect(compiled.identity == built.identity)
    }

    @Test("parameterless statement macros expand into their surrounding atomic block")
    func expandsParameterlessStatementMacro() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("ParameterlessMacro") {
            let increment = Macro {
                Assign(count, to: count + 1)
            }

            Do(TestControlLabel.increment) { increment() }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec(algorithm.model.name) {
            Variable(count, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "increment", in: compilation, from: initial)
        #expect(try value(named: "count", in: next, compilation: compilation) == .int(1))
    }

    @Test("formal function domains stay typed through the builder")
    func buildsFilteredFunctionInitialDomain() throws {
        let nodes = SetExpr<Node>.literal(.first, .second)
        let choices = Where(
            Functions(from: Node.all, to: Subsets(of: nodes))
        ) { successor in
            ForAll(Node.all) { node in
                successor[node].cardinality == 1
            }
        }
        let algorithm = Algorithm("ReachableGraph") {
            Do(TestControlLabel.done) { Stop() }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(Var<Function<Node, SetExpr<Node>>>("successors"), in: choices)
            algorithm
        }.loweredSourceModel()
        let compilation = try spec.compile()
        #expect(try CompiledRuntime(compilation: compilation).initialStates().count == 4)
    }

    @Test("static formal selection uses the matching finite value")
    func selectsStaticFormalValue() throws {
        let selected = Select(
            from: SetExpr<Int>.literal(1, 2, 3),
            matching: { value in value.expr % 2 == 0 }
        )

        #expect(try evaluateClosed(selected.stateExpr) == .int(2))
    }

    @Test("static formal selection can choose a filtered function")
    func selectsFilteredFormalFunction() throws {
        let nodes = SetExpr<Node>.literal(.first, .second)
        let selected = Select(
            from: Where(Functions(from: Node.all, to: Subsets(of: nodes))) { successor in
                ForAll(Node.all) { node in successor[node].cardinality == 1 }
            },
            matching: { successor in successor.expr == successor.expr }
        )

        guard case .function = try evaluateClosed(selected.stateExpr) else {
            Issue.record("A static filtered selection must produce a formal function value.")
            return
        }
    }

    @Test("#spec compilation retains typed filtered function domains")
    func compiledSpecRetainsFilteredFunctionDomain() throws {
        let compilation = try syntaxSpecification(FunctionDomainGeneratedModel.self, in: "AlgorithmBuilderTests.swift")
        #expect(try CompiledRuntime(compilation: compilation).initialStates().count == 4)
    }

    @Test("#spec compilation retains static formal selections")
    func compiledSpecRetainsStaticFormalSelection() throws {
        let (compilation, state) = try initialState(of: try syntaxSource(StaticFormalSelectionModel.self, in: "AlgorithmBuilderTests.swift"))
        #expect(try value(named: "current", in: state, compilation: compilation) == .int(2))
    }

    @Test("#spec compilation retains static filtered function selections")
    func compiledSpecRetainsStaticFilteredFunctionSelection() throws {
        let compilation = try syntaxSpecification(StaticFilteredFunctionSelectionModel.self, in: "AlgorithmBuilderTests.swift")
        #expect(try CompiledRuntime(compilation: compilation).initialStates().count == 1)
    }

    @Test("statement macros accept the current typed process identifier")
    func expandsMacroWithProcessIdentifier() throws {
        let marked = Var<Function<Node, Bool>>("marked")
        let algorithm = Algorithm("MacroProcess") {
            let mark = Macro { (node: MacroParameter<Node>) in
                Assign(marked, to: marked.updating(node, to: true))
            }

            Each(Node.all) { node in
                Do(TestControlLabel.mark) { mark(node) }
                Do(TestControlLabel.done) { Stop() }
            }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec(algorithm.model.name) {
            Variable(marked, Function<Node, Bool>.literal((.first, false), (.second, false)))
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "mark", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "marked", in: next, compilation: compilation)
            == .function([.string("first"): .bool(true), .string("second"): .bool(false)]))
    }

    @Test("macro process identifiers compile through both construction paths")
    func macroProcessIdentifiersCompileThroughBothConstructionPaths() throws {
        let marked = Var<Function<Node, Bool>>("marked")
        let algorithm = Algorithm("MacroProcess") {
            let mark = Macro { (node: MacroParameter<Node>) in
                Assign(marked, to: marked.updating(node, to: true))
            }

            Each(Node.all) { node in
                Do(TestControlLabel.mark) { mark(node) }
                Do(TestControlLabel.done) { Stop() }
            }
        }
        let built = try TLASpec(algorithm.model.name) {
            Variable(marked, Function<Node, Bool>.literal((.first, false), (.second, false)))
            algorithm
        }.compile()
        let parsed = try syntaxFrontEndSpecification(named: "MacroProcess", stringEnums: [
            "TestControlLabel": ["mark", "done"], "Node": ["first", "second"]
        ], """
        {
            let marked = Var<Function<Node, Bool>>("marked")
            Variable(marked, Function<Node, Bool>.literal((Node.first, false), (Node.second, false)))
            let MacroProcess = Algorithm {
                let mark = Macro { (node: MacroParameter<Node>) in
                    Assign(marked, to: marked.updating(node, to: true))
                }

                Each(Node.all) { node in
                    Do(TestControlLabel.mark) { mark(node) }
                    Do(TestControlLabel.done) { Stop() }
                }
            }
            MacroProcess
        }
        """)
        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let compiled = try parsed.compile()
        #expect(compiled.identity == built.identity)
    }

    @Test("process control initialization joins typed process domains")
    func initializesControlAcrossProcessDomains() throws {
        let algorithm = Algorithm("MixedProcesses") {
            Each(Node.all) { _ in
                Do(TestControlLabel.stringProcess) { Stop() }
            }
            Each(OtherNode.all) { _ in
                Do(TestControlLabel.otherProcess) { Stop() }
            }
        }

        let spec = try loweredSourceSpecification(algorithm)
        let (compilation, initial) = try initialState(of: spec)
        #expect(try value(named: "pc", in: initial, compilation: compilation) == .function([
            .string("first"): .string("stringProcess"),
            .string("second"): .string("stringProcess"),
            .string("other"): .string("otherProcess")
        ]))
        #expect(try spec.compile().render().tlaBundle.tla.contains("({\"first\", \"second\"} \\cup {\"other\"})"))
        #expect(try spec.compile().render().tlaBundle.tla.contains("__pcal_initial_process =") == false)
    }

    @Test("a begin-style algorithm keeps a scalar program counter")
    func lowersSequentialAlgorithmWithoutInventingAProcess() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("SequentialCounter") {
            Do(TestControlLabel.increment) {
                Let(valueField + 1) { nextValue in
                    Assign(valueField, to: nextValue.expr)
                }
            }
            Do(TestControlLabel.finish) {
                Stop()
            }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec("SequentialCounter") {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.variables.map(\.name) == ["value", "pc"])
        #expect(spec.actions.map(\.name) == ["increment", "finish", "Terminating"])
        #expect(spec.actions.allSatisfy { $0.bindings.isEmpty })

        let (compilation, initial) = try initialState(of: spec)
        guard let programCounter = compilation.layout.programCounterID() else {
            Issue.record("Expected the compiled layout to declare a program counter")
            return
        }
        let programCounterVariable = compilation.layout.variables.first { $0.id == programCounter }
        #expect(programCounterVariable?.declaration.origin == .programCounter)
        guard case .controlLocation(let initialLocation) = try initial.value(for: programCounter) else {
            Issue.record("Expected the compiled program counter to store a control location")
            return
        }
        #expect(compilation.layout.controlLocation(initialLocation)?.sourceName == "increment")
        #expect(try value(named: "pc", in: initial, compilation: compilation) == .string("increment"))
        let next = try successor(named: "increment", in: compilation, from: initial)
        #expect(try value(named: "value", in: next, compilation: compilation) == .int(1))
        #expect(try value(named: "pc", in: next, compilation: compilation) == .string("finish"))
    }

    @Test("sequential Algorithm fairness preserves scalar control and WF Next")
    func lowersSequentialAlgorithmFairness() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("FairSequential", fairness: .weak) {
            Do(TestControlLabel.increment) { Assign(value, to: value + 1) }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(value, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.variables.map(\.name) == ["value", "pc"])
        #expect(spec.actions.map(\.name) == ["increment", "Terminating"])
        #expect(spec.actions.allSatisfy { $0.bindings.isEmpty })
        #expect(spec.fairness == [.weakFairnessNext])
        #expect(try TLASpec(algorithm.model.name) {
            Variable(value, 0)
            algorithm
        }.compile().render().plusCalBundle().root.tla.contains("--fair algorithm FairSequential"))
        #expect(try spec.compile().render().tlaBundle.tla.contains("WF_<<value, pc>>(Next)"))
    }

    @Test("sequential Algorithm fairness rejects process and empty bodies")
    func rejectsSequentialFairnessWithoutSequentialSteps() {
        let algorithms = [
            Algorithm("FairProcess", fairness: .weak) {
                Each(Node.all) { _ in
                    Do(TestControlLabel.advance) { Stop() }
                }
            },
            Algorithm("FairEmpty", fairness: .weak) {}
        ]

        for algorithm in algorithms {
            let diagnostics = algorithm.validate()
            #expect(diagnostics.map(\.code) == [.invalidSequentialFairness])
            #expect(diagnostics.map(\.anchor) == [.algorithm])
            #expect(throws: CompilationDiagnostic.self) {
                try TLASpec(algorithm.model.name) { algorithm }.compile()
            }
        }
    }

    @Test("typed first-slice builders preserve ordered process steps")
    func buildsBoundedAlgorithm() throws {
        let selected = Var<Node>("selected")
        let algorithm = Algorithm("OrderedProcessSteps") {
            Each(Node.all, scoped: { node, scope in
                let inbox = scope.localVar(_name: "inbox", initial: 0)
                Do(AlgorithmLabel.receive, when: inbox > 0) {
                    Choose(Node.all) { candidate in
                        If(candidate != node) {
                            Assign(selected, to: candidate)
                            Goto(AlgorithmLabel.forward)
                        } else: {
                            Goto(AlgorithmLabel.receive)
                        }
                    }
                }
                Do(AlgorithmLabel.forward) {
                    Either {
                        Assign(selected, to: node)
                        Goto(AlgorithmLabel.receive)
                    } or: {
                        Goto(AlgorithmLabel.done)
                    }
                }
                Do(AlgorithmLabel.done) {
                    Stop()
                }
            })
        }

        #expect(algorithm.validate().isEmpty)
        #expect(algorithm.model.components.count == 1)
        #expect(algorithm.model.processes.count == 1)
        #expect(algorithm.model.processes[0].steps.map(\.label.name) == ["receive", "forward", "done"])
    }

    @Test("algorithm-level properties lower with the executable process")
    func lowersAlgorithmProperties() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("Properties") {
            Each(Node.all) { _ in
                Do(AlgorithmLabel.receive) {
                    Assign(value, to: value + 1)
                    Goto(AlgorithmLabel.receive)
                }
            }
            Invariant("NonNegative") { value >= 0 }
            LeadsTo("EventuallyPositive", value == 0, value > 0)
            StateConstraint(value < 3)
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec(algorithm.model.name) {
            Variable(value, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.invariants.map(\.name) == ["NonNegative"])
        #expect(spec.temporalProperties.map(\.name) == ["EventuallyPositive"])
        #expect(spec.fairness.isEmpty)
        #expect(spec.constraints.map(\.expression) == [.lessThan(.variable("value"), .value(.int(3)))])
    }

    @Test("a process-local invariant lowers over its process family")
    func lowersProcessLocalInvariant() throws {
        let algorithm = Algorithm("LocalProperty") {
            Each(Node.all) { selfID, scope in
                let count = scope.localVar(_name: "count", initial: 0)
                Do(AlgorithmLabel.receive) { Skip() }
                Invariant("LocalCount") { count == 0 }
                Invariant("ControlLocation") {
                    At(AlgorithmLabel.receive, selfID) || Finished(selfID)
                }
            }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try loweredSourceSpecification(algorithm)
        #expect(spec.invariants.map(\.name) == ["LocalCount", "ControlLocation"])
        guard case .forAll(_, let binding, let localCount) = spec.invariants[0].body else {
            Issue.record("A process-local invariant must lower to a bounded universal property.")
            return
        }
        #expect(binding == "process")
        #expect(localCount == .equal(
            .functionApply(.variable("count"), .variable("process")),
            .value(.int(0))
        ))
        guard case .forAll(_, _, let controlLocation) = spec.invariants[1].body else {
            Issue.record("A control-location property must lower to a bounded universal property.")
            return
        }
        #expect(controlLocation == .or(
            .equal(.functionApply(.programCounter, .variable("process")), .controlLocation(.init("receive"))),
            .equal(.functionApply(.programCounter, .variable("process")), .controlLocation(.done))
        ))
    }

    @Test("an authored control label must bind to an algorithm location")
    func rejectsUnknownControlLocation() {
        let algorithm = Algorithm("UnknownControlLocation") {
            Each(Node.all) { selfID in
                Do(AlgorithmLabel.receive) { Skip() }
                Invariant("AtMissing") { At(MissingAlgorithmLabel.missing, selfID) }
            }
        }

        do {
            _ = try TLASpec("UnknownControlLocation") { algorithm }.compile()
            Issue.record("Expected unknown control-location diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unknownControlLocation)
        } catch {
            Issue.record("Expected compilation diagnostic, got \(error)")
        }
    }

    @Test("duplicate authored invariants fail at compilation")
    func rejectsDuplicateAuthoredInvariants() {
        let value = Var<Int>("value")
        let algorithm = Algorithm("DuplicateInvariant") {
            Invariant("TypeOK") { value >= 0 }
            Invariant("TypeOK") { value <= 1 }
            Do(AlgorithmLabel.receive) { Stop() }
        }

        do {
            _ = try TLASpec("DuplicateInvariant") {
                Variable(value, 0)
                algorithm
            }.compile()
            Issue.record("Expected duplicate invariant diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateInvariant)
        } catch {
            Issue.record("Expected compilation diagnostic, got \(error)")
        }
    }

    @Test("validation fails closed for invalid bounded algorithms")
    func rejectsInvalidAlgorithms() {
        let value = Var<Int>("value")
        let invalid = Algorithm("__pcal_invalid") {
            Each(EmptyNode.all) { _ in
                Do(AlgorithmLabel.receive) {
                    Assign(value, to: 1)
                    Assign(value, to: 2)
                    Goto(AlgorithmLabel.forward)
                }
                Do(AlgorithmLabel.receive) {
                    Stop()
                }
            }
            Invariant("outside") { value >= 0 }
        }

        let codes = Set(invalid.validate().map(\.code))
        #expect(codes.contains(.reservedName))
        #expect(codes.contains(.emptyDomain))
        #expect(codes.contains(.duplicateLabel))
        #expect(codes.contains(.invalidTarget))
        #expect(throws: CompilationDiagnostic.self) {
            try invalid.requireValid()
        }
    }

    @Test("authored control labels begin with a formal identifier character")
    func leadingDigitControlLabelBlocksCompilation() {
        let algorithm = Algorithm(model: .init(
            name: "InvalidControlLabel",
            components: [
                .step(.init(label: .init(name: "1start"), statements: [.stop]))
            ]
        ))

        do {
            _ = try TLASpec("InvalidControlLabel") { algorithm }.compile()
            Issue.record("Expected invalid control label compilation to fail.")
        } catch let error as CompilationDiagnostic {
            #expect(error.code == .invalidAlgorithm)
            #expect(error.actual == AlgorithmDiagnosticCode.invalidName.rawValue)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }

    @Test("A later guard reads the updated value before committing the step", arguments: [true, false])
    func laterGuardReadsUpdatedValue(_ mayComplete: Bool) throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("ReadAfterWrite") {
            Do(TestControlLabel.advance) {
                Assign(value, to: value + 1)
                Guard(value > 0)
                if !mayComplete { Guard(false.expr) }
            }
        }

        let compilation = try TLASpec("ReadAfterWrite") {
            Variable(value, 0)
            algorithm
        }.compile()
        let initial = try firstCompiledState(in: compilation)
        let successors = try compiledSuccessors(named: "advance", arguments: [], in: compilation, from: initial)
        guard mayComplete else {
            #expect(successors.isEmpty)
            return
        }
        let rendered = try compilation
            .render().plusCalBundle()
            .root.tla
        let guardRange = try #require(rendered.range(of: "when (__atomic_0 > 0);"))
        let assignmentRange = try #require(rendered.range(of: "value := __atomic_0;"))
        #expect(guardRange.lowerBound < assignmentRange.lowerBound)

        let next = try #require(successors.first)
        #expect(try renderedValue(named: "value", in: next, compilation: compilation) == .int(1))
    }

    @Test("authored PlusCal emits one update group for separated assignments")
    func authoredPlusCalGroupsSeparatedAssignments() throws {
        let first = Var<Int>("first")
        let second = Var<Int>("second")
        let algorithm = Algorithm("SeparatedUpdates") {
            Do(TestControlLabel.advance) {
                Assign(first, to: first + 1)
                Skip()
                Assign(second, to: first + 1)
            }
        }

        let compilation = try TLASpec("SeparatedUpdates") {
            Variable(first, 1)
            Variable(second, 0)
            algorithm
        }.compile()
        let rendered = try compilation
            .render().plusCalBundle()
            .root.tla
        #expect(rendered.contains("first := __atomic_0 || second := __atomic_1;"))

        let initial = try firstCompiledState(in: compilation)
        let successor = try #require(try compiledSuccessors(
            named: "advance",
            arguments: [],
            in: compilation,
            from: initial
        ).first)
        #expect(try renderedValue(named: "first", in: successor, compilation: compilation) == .int(2))
        #expect(try renderedValue(named: "second", in: successor, compilation: compilation) == .int(3))
    }

    @Test("atomic paths reject competing transfers and accept exclusive transfers")
    func atomicPathsRequireOneControlTransfer() {
        let competing = Algorithm("CompetingTransfers") {
            Do(TestControlLabel.advance) {
                Goto(TestControlLabel.done)
                Stop()
            }
            Do(TestControlLabel.done) { Stop() }
        }
        let exclusive = Algorithm("ExclusiveTransfers") {
            Do(TestControlLabel.advance) {
                Either {
                    Goto(TestControlLabel.done)
                } or: {
                    Stop()
                }
            }
            Do(TestControlLabel.done) { Stop() }
        }

        #expect(competing.validate().map(\.code).contains(.invalidAtomicControlFlow))
        #expect(throws: CompilationDiagnostic.self) {
            try TLASpec("CompetingTransfers") { competing }.compile()
        }
        #expect(exclusive.validate().map(\.code).contains(.invalidAtomicControlFlow) == false)
    }

    @Test("mutually exclusive nested update paths remain representable")
    func acceptsMutuallyExclusiveNestedUpdatePaths() throws {
        let chooseFirst = Var<Bool>("chooseFirst")
        let common = Var<Int>("common")
        let first = Var<Int>("first")
        let second = Var<Int>("second")
        let algorithm = Algorithm("NestedUpdates") {
            Do(TestControlLabel.advance) {
                Assign(common, to: common + 1)
                If(chooseFirst) {
                    With(SetExpr<Int>.literal(1, 2)) { selected in
                        Assign(first, to: selected)
                    }
                } else: {
                    Let(second + 1) { selected in
                        Assign(second, to: selected)
                    }
                }
            }
        }

        #expect(algorithm.validate().isEmpty)
        let rendered = try TLASpec("NestedUpdates") {
            Variable(chooseFirst, true)
            Variable(common, 0)
            Variable(first, 0)
            Variable(second, 0)
            algorithm
        }
            .compile()
            .render().plusCalBundle()
            .root.tla
        #expect(rendered.components(separatedBy: "common := __atomic_0").count == 3)
        #expect(rendered.contains("common := __atomic_0 || first := __atomic_"))
        #expect(rendered.contains("common := __atomic_0 || second := __atomic_"))
    }

    @Test("moving a continuation under a binder preserves its outer names")
    func scheduledContinuationAvoidsBinderCapture() throws {
        let source = AlgorithmModel(
            name: "CaptureFreeSchedule",
            components: [
                .step(.init(label: .init(name: "advance"), statements: [
                    .with(
                        variable: "value",
                        source: .setLiteral([.int(1), .int(2)]),
                        [
                            .set(target: .root("selected"), value: .variable("value"))
                        ]
                    ),
                    .set(target: .root("copied"), value: .variable("value"))
                ]))
            ]
        )

        let projected = source.resolvingAtomicSteps()
        let step = try #require(projected.sequentialSteps.first)
        guard case .with(let binder, _, let body) = step.statements.first,
              body.count == 1,
              case .letBinding(let selectedSnapshot, .variable(let selectedValue), let next) = body[0],
              next.count == 1,
              case .letBinding(let copiedSnapshot, .variable(let copiedValue), let final) = next[0],
              final.count == 1,
              case .parallel(let assignments) = final[0],
              assignments.count == 2,
              assignments[0].value == .variable(selectedSnapshot),
              assignments[1].value == .variable(copiedSnapshot)
        else {
            Issue.record("Expected one capture-free scheduled scope.")
            return
        }
        #expect((binder == "value") == false)
        #expect(selectedValue == binder)
        #expect(copiedValue == "value")
    }

    @Test("Shared atomic scheduling preserves choices, final writes, and stopping control")
    func atomicSchedulingPreservesControl() throws {
        let source = AlgorithmModel(
            name: "ProjectedStatements",
            components: [
                .step(.init(label: .init(name: "advance"), statements: [
                    .choose(variable: "selected", domain: .setLiteral([.value(.int(1)), .value(.int(2))]), [
                        .set(target: .root("value"), value: .variable("selected"))
                    ]),
                    .stop
                ]))
            ]
        )

        let step = try #require(source.resolvingAtomicSteps().sequentialSteps.first)
        guard case .with(let binder, let source, let body) = step.statements.first,
              source == .setLiteral([.value(.int(1)), .value(.int(2))]),
              body.count == 1,
              case .letBinding(_, .variable(let captured), let final) = body[0],
              captured == binder,
              final.count == 2,
              case .parallel(let assignments) = final[0],
              assignments.count == 1,
              assignments[0].target.root == "value",
              case .stop = final[1]
        else {
            Issue.record("Expected one projected choice path.")
            return
        }
    }

    @Test("moving an independent update under a choice preserves the complete successor set")
    func scheduledChoicePreservesSuccessors() throws {
        let value = Var<Int>("value")
        let original = Algorithm("ScheduledChoice") {
            Do(TestControlLabel.advance) {
                With(SetExpr<Int>.literal(1, 2)) { _ in Skip() }
                Assign(value, to: value + 1)
            }
        }
        let moved = Algorithm("ScheduledChoice") {
            Do(TestControlLabel.advance) {
                With(SetExpr<Int>.literal(1, 2)) { _ in
                    Assign(value, to: value + 1)
                }
            }
        }

        let originalCompilation = try TLASpec("OriginalChoice") {
            Variable(value, 0)
            original
        }.compile()
        let originalInitial = try firstCompiledState(in: originalCompilation)
        let originalStates = try compiledSuccessors(
            named: "advance",
            arguments: [],
            in: originalCompilation,
            from: originalInitial
        )
        let movedCompilation = try TLASpec("MovedChoice") {
            Variable(value, 0)
            moved
        }.compile()
        let movedInitial = try firstCompiledState(in: movedCompilation)
        let movedStates = try compiledSuccessors(
            named: "advance",
            arguments: [],
            in: movedCompilation,
            from: movedInitial
        )
        #expect(originalStates.count == 1)
        #expect(movedStates.count == 1)
        #expect(try renderedValue(named: "value", in: #require(originalStates.first),
            compilation: originalCompilation) == .int(1))
        #expect(try Set(originalStates.map { try $0.projection(using: originalCompilation.layout) })
            == Set(movedStates.map { try $0.projection(using: movedCompilation.layout) }))
    }

    @Test("lowering initializes pc and binds every atomic action to a process")
    func lowersControlStateAndActionBindings() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("BoundedCounter") {
            Each(Node.all) { _ in
                Do(AlgorithmLabel.receive) {
                    Assign(valueField, to: valueField + 1)
                    Goto(AlgorithmLabel.done)
                }
                Do(AlgorithmLabel.done) {
                    Stop()
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()

        #expect(spec.variables.map(\.name) == ["value", "pc"])
        #expect(spec.actions.map(\.name) == ["receive", "done", "Terminating"])
        for action in spec.actions where action.name != "Terminating" {
            #expect(action.bindings == [ActionParameter("process", values: Node.finiteValues).actionBinding])
        }

        let (compilation, initial) = try initialState(of: spec)
        #expect(try value(named: "pc", in: initial, compilation: compilation) == .function([
            .string("first"): .string("receive"),
            .string("second"): .string("receive")
        ]))
    }

    @Test("an unconditional single-loop process does not invent a program counter")
    func elidesRedundantProgramCounter() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("SingleLoop") {
            Each(Node.all) { _ in
                While(TestControlLabel.advance, true) {
                    Assign(valueField, to: valueField + 1)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.variables.map(\.name) == ["value"])
        #expect(spec.actions.map(\.name) == ["pcalProcess1"])
        let rendered = try spec.compile().render().tlaBundle.tla
        #expect(rendered.contains("VARIABLES pc") == false)

        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "pcalProcess1", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "value", in: next, compilation: compilation) == .int(1))
    }

    @Test("a range-domain single-loop process does not invent a program counter")
    func elidesRedundantProgramCounterForRangeDomain() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("RangeLoop") {
            Each(IntRange(0, through: 2)) { _ in
                While(TestControlLabel.advance, true) {
                    Assign(valueField, to: valueField + 1)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.variables.map(\.name) == ["value"])
        #expect(spec.actions.map(\.name) == ["pcalProcess1"])

        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "pcalProcess1", arguments: [.int(1)], in: compilation, from: initial)
        #expect(try value(named: "value", in: next, compilation: compilation) == .int(1))
    }

    @Test("a named range process preserves its translated action identity")
    func preservesNamedProcessAction() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("NamedRangeLoop") {
            Each(IntRange(0, through: 2), named: ProcessActionName.node) { _ in
                While(TestControlLabel.advance, true) {
                    Assign(valueField, to: valueField + 1)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.variables.map(\.name) == ["value"])
        #expect(spec.actions.map(\.name) == ["node"])
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "node", arguments: [.int(1)], in: compilation, from: initial)
        #expect(try value(named: "value", in: next, compilation: compilation) == .int(1))
    }

    @Test("lowered atomic actions advance pc and stop before the explicit terminating self loop")
    func lowersAtomicSemantics() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("BoundedCounter") {
            Each(Node.all) { _ in
                Do(AlgorithmLabel.receive) {
                    Assign(valueField, to: valueField + 1)
                    Goto(AlgorithmLabel.done)
                }
                Do(AlgorithmLabel.done) {
                    Stop()
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let advanced = try successor(named: "receive", arguments: [.string("first")], in: compilation, from: initial)

        #expect(try value(named: "value", in: advanced, compilation: compilation) == .int(1))
        #expect(try value(named: "pc", in: advanced, compilation: compilation) == .function([
            .string("first"): .string("done"),
            .string("second"): .string("receive")
        ]))

        let stopped = try successor(named: "done", arguments: [.string("first")], in: compilation, from: advanced)
        #expect(try value(named: "pc", in: stopped, compilation: compilation) == .function([
            .string("first"): .string("Done"),
            .string("second"): .string("receive")
        ]))

        let secondAdvanced = try successor(named: "receive", arguments: [.string("second")], in: compilation, from: stopped)
        let allDone = try successor(named: "done", arguments: [.string("second")], in: compilation, from: secondAdvanced)
        let terminal = try successor(named: "Terminating", in: compilation, from: allDone)
        #expect(try terminal.projection(using: compilation.layout) == allDone.projection(using: compilation.layout))
    }

    @Test("lowering represents process-local state as a function of self")
    func lowersLocalState() throws {
        let algorithm = Algorithm("LocalCounter") {
            Each(Node.all, scoped: { _, scope in
                let inbox = scope.localVar(_name: "inbox", initial: 0)
                Do(AlgorithmLabel.receive, when: inbox == 0) {
                    Assign(inbox, to: inbox + 1)
                    Goto(AlgorithmLabel.done)
                }
                Do(AlgorithmLabel.done) {
                    Stop()
                }
            })
        }

        let spec = try loweredSourceSpecification(algorithm)
        let (compilation, initial) = try initialState(of: spec)
        #expect(try value(named: "inbox", in: initial, compilation: compilation) == .function([
            .string("first"): .int(0),
            .string("second"): .int(0)
        ]))

        let advanced = try successor(named: "receive", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "inbox", in: advanced, compilation: compilation) == .function([
            .string("first"): .int(1),
            .string("second"): .int(0)
        ]))
    }

    @Test("local state can be initialized from its process identifier")
    func lowersProcessDependentLocalState() throws {
        let algorithm = Algorithm("ProcessDependentInitialState") {
            Each(Node.all, scoped: { selfID, scope in
                let _ = scope.localVar(_name: "leader", initial: selfID == .first)
                Do(AlgorithmLabel.done) { Stop() }
            })
        }

        let spec = try loweredSourceSpecification(algorithm)
        let (compilation, initial) = try initialState(of: spec)
        #expect(try value(named: "leader", in: initial, compilation: compilation) == .function([
            .string("first"): .bool(true),
            .string("second"): .bool(false)
        ]))
    }

    @Test("closed labels compile into process control locations")
    func compilesClosedLabels() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("ClosedLabels") {
            Each(Node.all) { _ in
                Do(AlgorithmLabel.forward) {
                    Assign(value, to: value + 1)
                    Goto(AlgorithmLabel.done)
                }
                Do(AlgorithmLabel.done) { Stop() }
            }
        }

        #expect(algorithm.validate().isEmpty)
        #expect(try TLASpec(algorithm.model.name) {
            Variable(value, 0)
            algorithm
        }.loweredSourceModel().actions.map(\.name).contains("forward"))
    }

    @Test("the end of an Each machine reaches its builder-owned Done state")
    func eachMachineEndsInDone() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("ImplicitStop") {
            Each(Node.all) { _ in
                Do(TestControlLabel.finish) {
                    Assign(valueField, to: valueField + 1)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let terminal = try successor(named: "finish", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "pc", in: terminal, compilation: compilation) == .function([
            .string("first"): .string("Done"),
            .string("second"): .string("finish")
        ]))
    }

    @Test("an unlabeled transfer falls through to the next Do block")
    func intermediateDoFallsThrough() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("Fallthrough") {
            Each(Node.all) { _ in
                Do(TestControlLabel.prepare) {
                    Assign(valueField, to: valueField + 1)
                }
                Do(TestControlLabel.finish) {
                    Assign(valueField, to: valueField + 1)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let advanced = try successor(named: "prepare", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "pc", in: advanced, compilation: compilation) == .function([
            .string("first"): .string("finish"),
            .string("second"): .string("prepare")
        ]))
    }

    @Test("TLASpec accepts an algorithm component and lowers it before checking")
    func algorithmComposesIntoTLASpec() throws {
        let value = Var<Int>("value")
        let algorithm = Algorithm("Composed") {
            Each(Node.all) { _ in
                Do(TestControlLabel.finish) { Assign(value, to: value + 1) }
            }
            Invariant("nonNegative") { value >= 0 }
        }

        let spec = TLASpec("Composed") {
            Variable(value, 0)
            algorithm
        }
        let compiled = try spec.loweredSourceModel()
        #expect(compiled.variables.map(\.name) == ["value", "pc"])
        #expect(compiled.actions.map(\.name) == ["finish", "Terminating"])
        #expect(compiled.invariants.map(\.name) == ["nonNegative"])
    }

    @Test("algorithm formal definitions lower and export exactly once")
    func algorithmFormalDefinitionsRemainTopLevelFormalOperators() throws {
        let algorithm = Algorithm("FormalOperators") {
            FormalDefinition("same", taking: Int.self, Int.self) { left, right in
                left == right
            }
            Do(TestControlLabel.stop) { Stop() }
        }

        let lowered = try TLASpec(algorithm.model.name) {
            Variable(Var<Int>("value"), 0)
            algorithm
        }.loweredSourceModel()
        #expect(lowered.formalOperatorDefinitions == [
            FormalOperatorDefinition(
                name: "same",
                parameters: [.value("value0", typeName: "Int"), .value("value1", typeName: "Int")],
                body: .equal(.variable("value0"), .variable("value1"))
            )
        ])
        let renderedPlusCal = try TLASpec(algorithm.model.name) {
            Variable(Var<Int>("value"), 0)
            algorithm
        }.compile().render().plusCalBundle().root.tla
        #expect(renderedPlusCal.contains("same(") && renderedPlusCal.contains(" == ("))

        let spec = TLASpec("FormalOperators") {
            Variable(Var<Int>("value"), 0)
            algorithm
        }
        #expect(try spec.loweredSourceModel().formalOperatorDefinitions == lowered.formalOperatorDefinitions)
        let rendered = try spec.compile().render().tlaBundle.tla
        #expect(rendered.components(separatedBy: "same(").count == 2)
    }

    @Test("a fixed process keeps its identity in control state and executes a parameterless fair action")
    func fixedProcessControlsItsOwnStep() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("FixedWorker") {
            Process(id: 10, fairness: .weak) {
                Do(TestControlLabel.advance) { count += 1 }
            }
        }
        let spec = try TLASpec(algorithm.model.name) {
            Variable(count, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.fairness == [.weakFairnessActionGroup(["advance"])])
        let plusCal = try TLASpec(algorithm.model.name) {
            Variable(count, 0)
            algorithm
        }.compile().render().plusCalBundle().root.tla
        #expect(plusCal.components(separatedBy: "\n").contains {
            $0.contains("fair process (") && $0.hasSuffix(" = 10)")
        })
        let (compilation, initial) = try initialState(of: spec)
        let next = try successor(named: "advance", in: compilation, from: initial)
        #expect(try value(named: "count", in: next, compilation: compilation) == .int(1))
        #expect(try value(named: "pc", in: next, compilation: compilation) == .function([.int(10): .string("Done")]))
    }

    @Test("a process identity cannot follow mutable state")
    func rejectsMutableProcessID() {
        let count = Var<Int>("count")
        let algorithm = Algorithm("MovingWorker") {
            Process(id: count) {
                Do(TestControlLabel.advance) { count += 1 }
            }
        }
        #expect(algorithm.validate().contains { $0.code == .invalidFixedProcessID })
    }

    @Test("When, Assert, With, and process fairness lower as formal semantics")
    func lowersMechanicalPlusCalStatements() throws {
        let count = Var<Int>("count")
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("Mechanical") {
            Each(Node.all, fairness: .weak) { node in
                Do(TestControlLabel.choose, when: count == 0) {
                    With(SetExpr<Int>.literal(1, 2)) { choice in
                        Assert(choice > 0)
                        Assign(selected, to: choice)
                    }
                    Assign(count, to: count + 1)
                }
            }
        }

        #expect(algorithm.validate().isEmpty)
        let spec = try TLASpec(algorithm.model.name) {
            Variable(count, 0)
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel()
        #expect(spec.invariants.map(\.name) == ["__pcal_assert_0", "__pcal_assert_1"])
        #expect(spec.fairness == [.weakFairnessEachActionGroup(["choose"])])
        let rendered = try spec.compile().render().tlaBundle.tla
        #expect(rendered.contains("(\\A _process \\in {\"first\", \"second\"}: WF_<<count, selected, pc>>(choose(_process)))"))

        let (compilation, initial) = try initialState(of: spec)
        let states = try successors(named: "choose", arguments: [.string("first")], in: compilation, from: initial)
        #expect(states.count == 2)
        #expect(Set(try states.map { try value(named: "selected", in: $0, compilation: compilation) }) == Set([.int(1), .int(2)]))
    }

    @Test("a false While condition advances control and a true condition loops")
    func lowersWhileAsFormalControl() throws {
        let countField = Var<Int>("count")
        let algorithm = Algorithm("Loop") {
            Each(Node.all) { _ in
                While(TestControlLabel.`repeat`, countField < 2) {
                    Assign(countField, to: countField + 1)
                }
                Do(TestControlLabel.finish) { Stop() }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(countField, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let looped = try successor(named: "repeat", arguments: [.string("first")], in: compilation, from: initial)
        #expect(try value(named: "count", in: looped, compilation: compilation) == .int(1))
        #expect(try value(named: "pc", in: looped, compilation: compilation) == .function([
            .string("first"): .string("repeat"),
            .string("second"): .string("repeat")
        ]))

        let count = try #require(compilation.layout.testVariableID(named: "count"))
        let atLimit = try looped.updating(count, to: .integer(2))
        let exited = try successor(named: "repeat", arguments: [.string("first")], in: compilation, from: atLimit)
        #expect(try value(named: "pc", in: exited, compilation: compilation) == .function([
            .string("first"): .string("finish"),
            .string("second"): .string("repeat")
        ]))
    }

    @Test("a false outer guard does not evaluate a body-local LET")
    func shortCircuitsBoundedActionBindings() throws {
        let action = ActionExpr.and(
            .guard_(.value(.bool(false))),
            .define(
                "middle",
                .tupleDynamicAccess(.variable("sequence"), .value(.int(0))),
                .assign(.named("result"), .variable("middle"))
            )
        )

        let spec = TLASpec("ShortCircuitFixture") {
            Var("sequence", TupleExpr<Int>())
            Var("result", 0)
            SwiftTLA.Action("step") { action }
        }
        let (compilation, initial) = try initialState(of: spec)
        let successors = try successors(named: "step", in: compilation, from: initial)
        #expect(successors.isEmpty)
    }

    @Test("Assert is required only on the branch that reaches it")
    func scopesAssertToItsConditionalBranch() throws {
        let countField = Var<Int>("count")
        let algorithm = Algorithm("ConditionalAssert") {
            Each(Node.all) { _ in
                Do(TestControlLabel.check) {
                    If(countField == 0) {
                        Assert(countField == 0)
                    } else: {
                        Assert(countField == 1)
                    }
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(countField, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let count = try #require(compilation.layout.testVariableID(named: "count"))
        #expect(try compilation.semantics.behavior.invariants.allSatisfy {
            try CompiledRuntime(compilation: compilation).invariantHolds($0, in: initial)
        })
        let alternate = try initial.updating(count, to: .integer(1))
        #expect(try compilation.semantics.behavior.invariants.allSatisfy {
            try CompiledRuntime(compilation: compilation).invariantHolds($0, in: alternate)
        })
    }

    @Test("Closed ranges supply every declared initial state")
    func lowersNondeterministicSharedInitialization() throws {
        let valueField = Var<Int>("value")
        let algorithm = Algorithm("NondeterministicSharedInitialization") {
            Each(Node.all) { _ in
                Do(TestControlLabel.tick, when: valueField < 3) {
                    Assign(valueField, to: valueField + 1)
                    Stop()
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(valueField, in: IntRange(1, through: 3))
            algorithm
        }.loweredSourceModel()
        let compilation = try spec.compile()
        let value = try #require(compilation.layout.testVariableID(named: "value"))
        let states = try CompiledRuntime(compilation: compilation).initialStates()

        #expect(Set(try states.map { try $0.value(for: value).rendered(using: compilation.layout) }) == [.int(1), .int(2), .int(3)])
    }

    @Test("Initial domains can depend on earlier formal state")
    func lowersDependentNondeterministicSharedInitialization() throws {
        let maximum = Var<Int>("maximum")
        let algorithm = Algorithm("DependentInitialDomain") {
            Do(TestControlLabel.stop) { Stop() }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(maximum, 2)
            Variable(Var<Int>("candidate"), in: Expr<SetExpr<Int>>(.integerRange(.int(0), maximum.stateExpr)))
            algorithm
        }.loweredSourceModel()
        let compilation = try spec.compile()
        let candidate = try #require(compilation.layout.testVariableID(named: "candidate"))
        let states = try CompiledRuntime(compilation: compilation).initialStates()
        #expect(Set(try states.map { try $0.value(for: candidate).rendered(using: compilation.layout) }) == [
            .int(0), .int(1), .int(2)
        ])
    }

    @Test("nested With statements keep independent lexical bindings")
    func lowersNestedWithScopes() throws {
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("NestedWith") {
            Each(Node.all) { _ in
                Do(TestControlLabel.choose) {
                    With(Set<Int>([1, 2]), SetExpr<Int>.literal(10, 20)) { outer, inner in
                        Assign(selected, to: outer.expr + inner.expr)
                    }
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let successors = try successors(named: "choose", in: compilation, from: initial)

        #expect(Set(try successors.map { try value(named: "selected", in: $0, compilation: compilation) }) == [.int(11), .int(12), .int(21), .int(22)])
    }

    @Test("With preserves ordered three-source bindings")
    func lowersThreeIndependentWithScopes() throws {
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("ThreeWith") {
            Do(TestControlLabel.choose) {
                With(
                    Set<Int>([1, 2]),
                    SetExpr<Int>.literal(10),
                    Set<Int>([100, 200])
                ) { first, second, third in
                    Assign(selected, to: first.expr + second.expr + third.expr)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let successors = try successors(named: "choose", in: compilation, from: initial)

        #expect(Set(try successors.map { try value(named: "selected", in: $0, compilation: compilation) }) == [.int(111), .int(112), .int(211), .int(212)])
    }

    @Test("tuple patterns bind independently typed members")
    func lowersPairPatternBindings() throws {
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("PairPattern") {
            Do(TestControlLabel.choose) {
                With(Set<Pair<Int, Bool>>([
                    Pair(first: 1, second: true),
                    Pair(first: 2, second: false)
                ])) { number, flag in
                    Assert((number.expr == 1) || !flag.expr)
                    Assign(selected, to: number.expr)
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let successors = try successors(named: "choose", in: compilation, from: initial)

        #expect(Set(try successors.map { try value(named: "selected", in: $0, compilation: compilation) }) == [.int(1), .int(2)])
    }

    @Test("four Swift set choices preserve every combination and empty domains disable the step", arguments: [false, true])
    func lowersFourSetChoices(empty: Bool) throws {
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("FourChoices") {
            Do(TestControlLabel.choose) {
                With(Set<Int>([1, 2]), Set<Int>([10]), Set<Int>([100]),
                     empty ? Set<Int>([]) : Set<Int>([1000, 2000])) { a, b, c, d in
                    Assign(selected, to: a + b + c + d)
                }
            }
        }
        let (compilation, initial) = try initialState(of: TLASpec(algorithm.model.name) {
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel())
        let next = try successors(named: "choose", in: compilation, from: initial)
        let actual = Set(try next.map { try value(named: "selected", in: $0, compilation: compilation) })
        #expect(actual == (empty ? [] : [.int(1111), .int(1112), .int(2111), .int(2112)]))
    }

    @Test("Choose accepts a bounded Swift integer range")
    func lowersBoundedIntegerChoice() throws {
        let selected = Var<Int>("selected")
        let algorithm = Algorithm("BoundedChoice") {
            Each(Node.all) { _ in
                Do(TestControlLabel.choose) {
                    Choose(1...3) { choice in
                        Assign(selected, to: choice.expr)
                    }
                }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(selected, 0)
            algorithm
        }.loweredSourceModel()
        let (compilation, initial) = try initialState(of: spec)
        let successors = try successors(named: "choose", in: compilation, from: initial)
        #expect(Set(try successors.map { try value(named: "selected", in: $0, compilation: compilation) }) == [.int(1), .int(2), .int(3)])
        #expect(try compilation.render().tlaBundle.tla.contains("\\in 1..3"))
    }

    @Test("dependent typed function initialization is evaluated after earlier initial state choices")
    func lowersDependentFunctionInitialization() throws {
        let seedField = Var<Bool>("seed")
        let algorithm = Algorithm("DependentInitial") {
            Each(Node.all) { _ in
                Do(TestControlLabel.stop) { Stop() }
            }
        }

        let spec = try TLASpec(algorithm.model.name) {
            Variable(seedField, in: SetExpr<Bool>.literal(false, true))
            Variable(Var<Function<Node, Bool>>("mirrors"), Function<Node, Bool>.mapping { _ in seedField.expr })
            algorithm
        }.loweredSourceModel()
        let compilation = try spec.compile()
        let seed = try #require(compilation.layout.testVariableID(named: "seed"))
        let mirrors = try #require(compilation.layout.testVariableID(named: "mirrors"))
        let states = try CompiledRuntime(compilation: compilation).initialStates()

        #expect(Set(try states.map { try $0.value(for: seed).rendered(using: compilation.layout) }) == [.bool(false), .bool(true)])
        #expect(Set(try states.map { try $0.value(for: mirrors).rendered(using: compilation.layout) }) == [
            .function([.string("first"): .bool(false), .string("second"): .bool(false)]),
            .function([.string("first"): .bool(true), .string("second"): .bool(true)])
        ])
    }

    @Test("process-local initialization reads the same process's earlier local state")
    func lowersDependentProcessLocalInitialization() throws {
        let algorithm = Algorithm("DependentProcessLocal") {
            Each(Node.all) { _, scope in
                let first = scope.localVar(_name: "first", initial: 1)
                let _ = scope.localVar(_name: "second", initial: first + 1)
                Do(TestControlLabel.stop) { Stop() }
            }
        }

        let compilation = try loweredSourceSpecification(algorithm).compile()
        let state = try firstCompiledState(in: compilation)

        #expect(try value(named: "first", in: state, compilation: compilation) == .function([
            .string("first"): .int(1), .string("second"): .int(1)
        ]))
        #expect(try value(named: "second", in: state, compilation: compilation) == .function([
            .string("first"): .int(2), .string("second"): .int(2)
        ]))
    }

    @Test("lowered process actions retain their generated parameter type")
    func preservesGeneratedProcessParameterType() throws {
        let algorithm = Algorithm("TypedProcess") {
            Each(Node.all) { _ in
                Do(TestControlLabel.mark) { Stop() }
                Do(TestControlLabel.done) { Stop() }
            }
        }

        let compilation = try loweredSourceSpecification(algorithm).compile()
        let action = try #require(GeneratedMachineAPI(layout: compilation.layout, actions: compilation.semantics.behavior.actions).actions.first { $0.swiftIdentifier == "mark" })
        #expect(compilation.semantics.behavior.actions.first { $0.id == action.compiledAction }?.bindings.map(\.generatedSwiftType) == ["Node"])
    }
}

private enum Node: String, FiniteTLAValueDomain, CaseIterable {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues: [Node] = [.first, .second]

    var tlaValue: TLAValue { .string(rawValue) }
}

private enum EmptyNode: String, FiniteTLAValueDomain {
    case none

    static var defaultValue: Self { .none }
    static let finiteValues: [EmptyNode] = []

    var tlaValue: TLAValue { .string(rawValue) }
}

private enum OtherNode: String, FiniteTLAValueDomain {
    case one = "other"

    static var defaultValue: Self { .one }
    static let finiteValues: [OtherNode] = [.one]

    var tlaValue: TLAValue { .string(rawValue) }
}

private enum AlgorithmLabel: String, CaseIterable {
    case receive
    case forward
    case done
}

private enum MissingAlgorithmLabel: String, CaseIterable {
    case missing
}

@TLAModel
private enum FunctionDomainGeneratedModel {
    struct State { var successors: [Node: Set<Node>] }
    enum Action: String, CaseIterable, Sendable { case done, Terminating }

    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case first
        case second

        static var defaultValue: Self { .first }
        static let finiteValues = allCases

        var tlaValue: TLAValue { .string(rawValue) }
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FunctionDomainGenerated") { (scope: SpecificationScope) in
            let nodes = Set<Node>([.first, .second])
            let state = State.initially(in: scope, successors: .oneOf(Where(
                Functions(from: nodes, to: Subsets(of: nodes))
            ) { successor in
                ForAll(Node.all) { node in
                    successor[node].cardinality == 1
                }
            }))
            Algorithm("FunctionDomainGenerated") {
                Do(Action.done) { Stop() }
                Invariant("OneSuccessorPerNode") {
                    ForAll(Node.all) { node in
                        state.successors[node].cardinality == 1
                    }
                }
            }
        }
    }
}

@TLAModel
private enum StaticFormalSelectionModel {
    struct State {
        var current: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case done
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StaticFormalSelection") { (scope: SpecificationScope) in
            let selected = Select(
                from: SetExpr<Int>.literal(1, 2, 3),
                matching: { value in value.expr % 2 == 0 }
            )
            let state = State.initially(in: scope, current: .value(selected))
            Algorithm("StaticFormalSelection") {
                Do(Action.done) { Stop() }
                Invariant("SelectedEven") { state.current == 2 }
            }
        }
    }
}

@TLAModel
private enum StaticFilteredFunctionSelectionModel {
    struct State { var current: [Node: Set<Node>] }
    enum Action: String, CaseIterable, Sendable { case done, Terminating }

    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case first
        case second
        case third
        case fourth

        static var defaultValue: Self { .first }
        static let finiteValues = allCases

        var tlaValue: TLAValue { .string(rawValue) }
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StaticFilteredFunctionSelection") { (scope: SpecificationScope) in
            let nodes = Set<Node>([.first, .second, .third, .fourth])
            let successors = Select(
                from: Where(Functions(from: nodes, to: Subsets(of: nodes))) { successor in
                    ForAll(Node.all) { node in
                        successor[node].cardinality == 2
                    }
                },
                matching: { successor in successor.expr == successor.expr }
            )
            let state = State.initially(in: scope, current: .value(successors))
            Algorithm("StaticFilteredFunctionSelection") {
                Do(Action.done) { Stop() }
                Invariant("CurrentIsDefined") { state.current == state.current.expr }
            }
        }
    }
}
