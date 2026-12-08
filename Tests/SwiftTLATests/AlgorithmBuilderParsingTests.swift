import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct AlgorithmBuilderParsingTests {
    private var controlLabels: SourceEnum {
        parserTestEnum(
            "TestControlLabel",
            cases: .init(TestControlLabel.allCases.map { .init($0.rawValue, .string($0.rawValue)) })
        )
    }

    private var procedureNames: SourceEnum {
        parserTestEnum("ProcedureName", cases: ["work": .string("work")])
    }

    private func sourceClosure(_ source: String) throws -> ClosureExprSyntax {
        let statements = Parser.parse(source: source).statements
        if let expansion = statements.last?.item.as(MacroExpansionExprSyntax.self) {
            return try #require(expansion.trailingClosure)
        }
        return try #require(statements.first?.item.as(ClosureExprSyntax.self))
    }

    private func parseAlgorithm(
        named name: String = "Parsed",
        _ closure: ClosureExprSyntax,
        enums: [SourceEnum] = [],
        sourceTypes: SourceTypeMetadata = .init()
    ) -> TLASpec {
        let parser = ParserSession(sourceTypes: .init(
            aliases: sourceTypes.aliases, structs: sourceTypes.structs,
            enums: [controlLabels] + enums + sourceTypes.enums
        ))
        do {
            if let expansion = closure.parent?.as(MacroExpansionExprSyntax.self),
               let file = closure.root.as(SourceFileSyntax.self),
               let state = file.statements.first?.item.as(StructDeclSyntax.self),
               let header = try SpecTypeHeader.read(expansion.arguments) {
                try parser.bindAuthoredState(header, state: state, closure: closure)
            }
            return parser.parseSpecClosure(named: name, closure)
        } catch {
            var spec = TLASpec(name: name, variables: [], actions: [], invariants: [])
            spec.diagnostics.append(.init(message: String(describing: error), source: closure))
            return spec
        }
    }

    private func compile(
        _ parsed: TLASpec,
        named name: String
    ) throws -> CompiledSpecification {
        var specification = parsed
        specification.name = name
        return try specification.compile()
    }

    private func loweredSource(
        _ parsed: TLASpec,
        named name: String
    ) throws -> TLASpec {
        var specification = parsed
        specification.name = name
        return try specification.loweredSourceModel()
    }

    @Test("copy blocks bind both members to declared state fields of their own receiver")
    func copyBlocksRequireDeclaredFields() throws {
        func parseCopy(_ body: String) throws -> TLASpec {
            parseAlgorithm(try sourceClosure("""
            struct State {
                var x: Int
                var second: Int
                var enabled: Bool
            }
            #spec(State.self, actions: TestControlLabel.self) { scope in
                let state = State.initially(in: scope,
                    x: .value(2),
                    second: .value(3),
                    enabled: .value(true))
                let counter = Algorithm {
                    let alias = state.x
                    Do(TestControlLabel.advance, in: State.self) { work in \(body) }
                }
                counter
            }
            """))
        }
        #expect(try parseCopy("work.second = work.x").diagnostics.isEmpty)
        #expect(try parseCopy("work.second = -0x10").diagnostics.isEmpty)
        for (body, detail) in [
            ("work.enabled += 1", "target of += must be an Int"),
            ("work.x += work.enabled", "amount added by += must be an Int"),
            ("work.x += other.second", "whole fields of work"),
            ("work.enabled = 0", "requires an Int state field"),
            ("work.alias = 0", "Declare the state field 'alias'"),
            ("work.x = x", "whole fields of work"),
            ("work.named = work.x", "Declare the state field 'named'"),
            ("work.x = work.alias", "Declare the state field 'alias'"),
            ("work.second = other.x", "whole fields of work"),
            ("work.x = work.second + 1", "whole fields of work"),
        ] {
            let parsed = try parseCopy(body)
            #expect(parsed.diagnostics.contains { $0.message.contains(detail) })
        }
    }

    @Test("process steps reject separate fairness declarations inside Each")
    func processStepFairnessRequiresEachPolicy() throws {
        let parsed = parseAlgorithm(try sourceClosure("""
        {
            let algorithm = Algorithm {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(TestControlLabel.advance) { Goto(TestControlLabel.advance) }
                    WeakFairness(TestControlLabel.advance)
                }
            }
            algorithm
        }
        """))
        #expect(parsed.diagnostics.isEmpty)
        do {
            _ = try compile(parsed, named: "InvalidProcessStepFairness")
            Issue.record("A process step must not acquire a separate fairness declaration.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAlgorithmFairnessPlacement)
            #expect(diagnostic.path == "algorithm.components[0].components[1]")
        }
    }

    @Test("process and procedure state declarations require named bindings")
    func rejectsAnonymousLocalStateDeclaration() throws {
        for body in [
            "Each(ParserNode.all, scoped: { _, scope in scope.localVar(initial: false) })",
            "Procedure(ProcedureName.work, scoped: { scope in scope.localVar(initial: false) })"
        ] {
            let parsed = parseAlgorithm(
                try sourceClosure("{ let Counter = Algorithm { \(body) } }"),
                enums: [parserTestEnum("ParserNode", finiteValues: [.string("left"), .string("right")]), procedureNames]
            )
            let diagnostic = try #require(parsed.diagnostics.first)
            #expect(diagnostic.message.contains("A state handle must be an immutable named let binding."))
            #expect(diagnostic.sourceSpan.location != .unavailable)
        }
    }

    @Test("conditional parsing rejects an undecodable supplied else branch", arguments: [
        "If(count == 0) { Skip() } else: { unsupportedStatement() }",
        "If(count == 0, else: externalBranch) { Skip() }"
    ])
    func rejectsUndecodableElseBranch(_ statement: String) throws {
        let parsed = parseAlgorithm(try sourceClosure("""
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let Conditional = Algorithm {
                Do(TestControlLabel.increment) {
                    \(statement)
                }
            }
        }
        """))
        #expect(!parsed.diagnostics.isEmpty)
        #expect(throws: SourceParseDiagnostic.self) { try parsed.compile() }
    }

    @Test("Step guards reject undecodable expressions and invalid arguments", arguments: [
        "when: unknownGuard()", "unless: count == 0", "when: count == 0, when: count == 1"
    ])
    func rejectsInvalidStepGuard(_ argument: String) throws {
        let parsed = parseAlgorithm(try sourceClosure("""
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let InvalidGuard = Algorithm {
                Do(TestControlLabel.increment, \(argument)) {
                    Assign(state.count, to: state.count + 1)
                }
            }
        }
        """))
        #expect(!parsed.diagnostics.isEmpty)
        #expect(throws: SourceParseDiagnostic.self) { try parsed.compile() }
    }

    @Test("Algorithm Each Do syntax lowers through the ordinary parser AST")
    func parsesBoundedAlgorithm() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let Counter = Algorithm {
                Each(Node.all) { node in
                    Do(TestControlLabel.increment, when: state.count < 2) {
                        Assign(state.count, to: state.count + 1)
                    }
                }
            }
            Counter
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum("Node", finiteValues: [.string("left"), .string("right")])]
        )

        #expect(parsed.diagnostics.isEmpty)
        let compilation = try compile(parsed, named: "Counter")
        let specification = try loweredSource(parsed, named: "Counter")
        #expect(specification.variables.map(\.name) == ["count", "pc"])
        #expect(specification.actions.map(\.name) == ["increment", "Terminating"])
        #expect(specification.actions.first?.bindings.map(\.name) == ["process"])
        #expect(specification.actions.first?.bindings.map(\.literalMembers) == [[.string("left"), .string("right")]])
        let increment = try #require(GeneratedMachineAPI(layout: compilation.layout, actions: compilation.semantics.behavior.actions).actions.first {
            $0.swiftIdentifier == "increment"
        })
        #expect(compilation.semantics.behavior.actions.first { $0.id == increment.compiledAction }?.bindings.map(\.generatedSwiftType) == ["Node"])
    }

    @Test("parser retains unsupported procedure declarations for compiler diagnostics")
    func retainsUnsupportedProcedureDeclarationForCompilerDiagnostic() throws {
        let parsed = parseAlgorithm(try sourceClosure("""
        {
            let ProcedureCapability = Algorithm {
                Procedure(ProcedureName.work) {
                    Do(TestControlLabel.advance) { Return() }
                    WeakFairnessNext()
                }
            }
            ProcedureCapability
        }
        """), enums: [procedureNames])

        #expect(parsed.diagnostics.isEmpty)
        do {
            _ = try compile(parsed, named: "ProcedureCapability")
            Issue.record("Expected unsupported procedure fairness to stop compilation.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAlgorithmFairnessPlacement)
            #expect(diagnostic.stage == .validation)
            #expect(diagnostic.path == "algorithm.components[0].procedure.components[1]")
        } catch {
            Issue.record("Expected CompilationDiagnostic, received \(error).")
        }
    }

    @Test("Function mapping declarations retain their generated Swift type")
    func preservesFunctionMappingTypeForGeneratedSurface() throws {
        let source = """
        struct State {
            var values: Function<Node, SetExpr<Int>>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                values: .value(Function<Node, SetExpr<Int>>.mapping { _ in SetExpr<Int>() }))
            let Counter = Algorithm {
                Do(TestControlLabel.increment) {
                    Assign(state.values, to: state.values)
                    Stop()
                }
            }
            Counter
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("only")])]
        )

        #expect(parsed.diagnostics.isEmpty)
        let compilation = try compile(parsed, named: "Counter")
        #expect(compilation.layout.variables.filter { $0.declaration.origin == .source }.map(\.generatedSwiftType) == ["Function<Node, SetExpr<Int>>"])
    }

    @Test("Algorithm parser carries prior shared bindings into mapping initializers")
    func parsesScopedSharedBindingInMappingInitializer() throws {
        let source = """
        struct State {
            var enabled: Bool
            var values: Function<Node, Int>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                enabled: .value(true),
                values: .value(Function<Node, Int>.mapping { _ in
                If(State.initial(\\.enabled) == true, then: 1, else: 0)
            }))
            let MappingScope = Algorithm {
                Do(TestControlLabel.done) { Stop() }
            }
            MappingScope
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("only")])]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        #expect(try loweredSource(parsed, named: "MappingScope").variables.map(\.name) == ["enabled", "values", "pc"])
    }

    @Test("Algorithm parser carries shared bindings into Each bodies")
    func parsesScopedSharedBindingInEachBody() throws {
        let source = """
        struct State {
            var enabled: Bool
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                enabled: .value(true))
            let EachScope = Algorithm {
                Each(Node.all) { _ in
                    Do(TestControlLabel.advance, when: state.enabled == true) {
                        Stop()
                    }
                }
            }
            EachScope
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("only")])]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        #expect(try loweredSource(parsed, named: "EachScope").actions.map(\.name) == ["advance", "Terminating"])
    }

    @Test("Algorithm parser carries shared bindings into macro declarations")
    func parsesScopedSharedBindingInMacroDeclaration() throws {
        let source = """
        struct State {
            var enabled: Bool
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                enabled: .value(true))
            let MacroScope = Algorithm {
                let waitUntilEnabled = Macro { (value: MacroParameter<Bool>) in
                    Guard(state.enabled == value.expr)
                }
                Do(TestControlLabel.advance) { waitUntilEnabled(state.enabled) }
            }
            MacroScope
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        #expect(try loweredSource(parsed, named: "MacroScope").actions.map(\.name) == ["advance", "Terminating"])
    }

    @Test("Algorithm parser resolves enum cases through lexical and declared type scope", arguments: ["current", "selectedNode"])
    func parsesScopedEnumCases(localName: String) throws {
        let source = """
        struct State {
            var phases: Function<Node, Phase>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                phases: .value(Function<Node, Phase>.mapping { node in
                If(node == Node.one, then: .ready, else: .done)
            }))
            let EnumScope = Algorithm {
                Each(Worker.all, scoped: { _, scope in
                    let current: LocalVariable<Node> = scope.localVar(_name: "\(localName)", initial: .one)
                    Do(TestControlLabel.advance, when: state.phases[current] == .ready) {
                        Stop()
                    }
                })
            }
            EnumScope
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [
                parserTestEnum(
                    "Node",
                    cases: ["one": .string("n1"), "two": .string("n2")],
                    finiteValues: [.string("n1"), .string("n2")]
                ),
                parserTestEnum(
                    "Worker",
                    cases: ["one": .string("w1")],
                    finiteValues: [.string("w1")]
                ),
                parserTestEnum(
                    "Phase",
                    cases: ["ready": .string("ready"), "done": .string("done")]
                ),
                parserTestEnum(
                    "OtherPhase",
                    cases: ["ready": .string("otherReady")]
                )
            ]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        _ = try compile(parsed, named: "EnumScope")
    }

    @Test("Algorithm parser lowers tuple append inside a lexical binding")
    func parsesTupleAppendInLet() throws {
        let source = """
        struct State {
            var values: TupleExpr<Int>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                values: .value(TupleExpr<Int>()))
            let TupleAppend = Algorithm {
                Do(TestControlLabel.advance) {
                    Let(state.values.expr.appending(1)) { extended in
                        Assert(extended.expr.count == 1)
                    }
                    Stop()
                }
            }
            TupleAppend
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        _ = try compile(parsed, named: "TupleAppend")
    }

    @Test("Algorithm parser lowers tuple count from its bound value type")
    func parsesTupleCount() throws {
        let source = """
        struct State {
            var values: TupleExpr<Int>
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            Extends(.sequences)
            let state = State.initially(in: scope,
                values: .value(TupleExpr<Int>.literal(1, 2)),
                count: .value(0))
            let TupleCount = Algorithm {
                Do(TestControlLabel.advance) {
                    Assign(state.count, to: state.values.count)
                    Stop()
                }
            }
            TupleCount
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let module = try compile(parsed, named: "TupleCount").render().tlaBundle.tla
        #expect(module.contains("Len(values)"))
    }

    @Test("Algorithm parser lowers zero-based sequence count through its domain")
    func parsesZeroBasedSequenceCount() throws {
        let source = """
        struct State {
            var input: ZeroBasedSequence<Int>
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                input: .oneOf(ZeroBasedSequences(
                of: SetExpr<Int>.literal(1, 2),
                lengths: 1...2
            )),
                count: .value(0))
            let ZeroBasedCount = Algorithm {
                Do(TestControlLabel.advance) {
                    Assign(state.count, to: state.input.count)
                    Stop()
                }
            }
            ZeroBasedCount
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let module = try compile(parsed, named: "ZeroBasedCount").render().tlaBundle.tla
        #expect(module.contains("Cardinality(DOMAIN input)"))
        #expect(!module.contains("Len(input)"))
    }

    @Test("Algorithm parser preserves tuple type through With and quantifier bindings", arguments: ["tuple", "Len", "Cardinality", "PrintT", "TLCGet"])
    func parsesBoundTupleCounts(binder: String) throws {
        let source = """
        struct State {
            var pending: SetExpr<TupleExpr<Int>>
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            \(binder == "TLCGet" ? "Extends(.tlc)" : "")
            let state = State.initially(in: scope,
                pending: .value(SetExpr<TupleExpr<Int>>.literal(TupleExpr<Int>.literal(1))),
                count: .value(0))
            let BoundTupleCount = Algorithm {
                Do(TestControlLabel.advance) {
                    With(state.pending) { \(binder) in
                        Assign(state.count, to: \(binder).expr.count)
                    }
                    Stop()
                }
                Invariant("TupleLengths") {
                    ForAll(in: state.pending.expr) { \(binder) in
                        \(binder).expr.count == 1
                    }
                }
            }
            BoundTupleCount
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let compilation = try compile(parsed, named: "BoundTupleCount")
        let runtime = CompiledRuntime(compilation: compilation)
        let initial = try #require(try runtime.initialStates().first)
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        #expect(try runtime.invariantHolds(invariant, in: initial))
        let module = try compilation.render().tlaBundle.tla
        let predicate = try #require(module.split(separator: "\n").first { $0.hasPrefix("TupleLengths ==") })
        let quantifier = try #require(predicate.range(of: "\\A "))
        let formalBinder = try #require(predicate[quantifier.upperBound...].split(separator: " ").first)
        #expect(!["Len", "Cardinality", "TLCGet"].contains(String(formalBinder)))
        #expect(predicate.contains("Len(\(formalBinder))"))
        if binder == "PrintT" { #expect(formalBinder == "PrintT") }
        #expect(module.components(separatedBy: "Len(").count == 3)
    }

    @Test("Algorithm parser preserves tuple-valued finite shared domains")
    func parsesTupleValuedSharedDomain() throws {
        let source = """
        struct State {
            var frontier: TupleExpr<Node>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            Extends(.sequences)
            let state = State.initially(in: scope,
                frontier: .oneOf(SetExpr<TupleExpr<Node>>.literal(
                    TupleExpr<Node>.literal(Node.one, Node.two),
                    TupleExpr<Node>.literal(Node.two, Node.one)
                )))
            let TupleDomain = Algorithm {
                let domain = SetExpr<TupleExpr<Node>>.literal(
                    TupleExpr<Node>.literal(Node.one, Node.two),
                    TupleExpr<Node>.literal(Node.two, Node.one)
                )
                Do(TestControlLabel.advance) {
                    Assert(state.frontier.count == 2)
                    Stop()
                }
            }
            TupleDomain
        }
        """
        let nodes = parserTestEnum(
            "Node",
            cases: .init([.init("one", .int(1)), .init("two", .int(2))])
        )
        let parsed = parseAlgorithm(try sourceClosure(source), enums: [nodes])

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let module = try compile(parsed, named: "TupleDomain").render().tlaBundle.tla
        #expect(module.contains("frontier \\in {<<1, 2>>, <<2, 1>>}"))
    }

    @Test("Specification parser preserves a bound algorithm identity when PlusCal reserves its spelling")
    func bindsTypedLocalAlgorithmComponent() throws {
        let source = """
        struct State {
            var _algorithm: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                _algorithm: .value(0))
            let algorithm: Algorithm = Algorithm {
                Do(TestControlLabel.increment) {
                    Assign(state._algorithm, to: state._algorithm + 1)
                    Stop()
                }
            }
            algorithm
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.sourceAlgorithms.count == 1)
        #expect(parsed.sourceAlgorithms.map(\.model.name) == ["algorithm"])
        let compilation = try compile(parsed, named: "Counter")
        #expect(compilation.description.algorithms.map(\.name) == ["algorithm"])
        #expect(compilation.description.variables.map(\.name) == ["_algorithm", "pc"])
        #expect(compilation.description.actions.map(\.name) == ["increment", "Terminating"])
        #expect(try compilation.render().plusCalBundle().root.tla.contains("(*--algorithm _algorithm_1 {"))
    }

    @Test("Variable reports an unsupported initializer")
    func reportsUnsupportedVariableInitializer() throws {
        let parsed = parseAlgorithm(named: "Parsed", try sourceClosure("{ let value = Var<Int>(\"value\"); Variable(value, UnsupportedValue()) }")
        )

        #expect(parsed.diagnostics.map(\.message) == [
            "Variable 'value' requires a supported initial formal value."
        ])
    }

    @Test("Algorithm parser rejects a local declaration scope")
    func rejectsLocalDeclarationScopeAtAlgorithmLevel() throws {
        let source = """
        {
            let Counter = Algorithm(scoped: { scope in
                let count = scope.localVar(_name: "count", initial: 0)
                Do(TestControlLabel.increment) { Stop() }
            })
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.count == 1)
        #expect(parsed.diagnostics[0].message.contains("Unsupported Algorithm declaration"))
    }

    @Test("Algorithm parser keeps process locals inside their process")
    func rejectsProcessLocalInSiblingProcess() throws {
        let source = """
        {
            let SiblingScopes = Algorithm {
                Each(Node.all, scoped: { node, scope in
                    let local = scope.localVar(_name: "local", initial: 0)
                    Do(TestControlLabel.increment, when: local == 0) {
                        Stop()
                    }
                })
                Each(Node.all) { node in
                    Do(TestControlLabel.done, when: local == 0) {
                        Stop()
                    }
                }
            }
        }
        """

        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("only")])]
        )

        #expect(parsed.sourceAlgorithms.isEmpty)
        #expect(parsed.diagnostics.count == 1)
    }

    @Test("Algorithm properties cannot read an unbound process-local name")
    func rejectsProcessLocalOutsideProcess() throws {
        let source = """
        {
            let LocalProperty = Algorithm {
                Each(Node.all, scoped: { node, scope in
                    let local = scope.localVar(_name: "local", initial: 0)
                    Do(TestControlLabel.done) { Stop() }
                })
                Invariant("LeakedLocal") { local == 0 }
            }
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("only")])])
        #expect(parsed.sourceAlgorithms.isEmpty)
        #expect(parsed.diagnostics.count == 1)
    }

    @Test("Algorithms inherit renamed state from the enclosing specification")
    func inheritsEnclosingStateBindings() throws {
        let source = """
        struct State {
            @TLAName("storedCount") var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let Counter = Algorithm {
                Do(TestControlLabel.increment) {
                    Assign(state.count, to: state.count + 1)
                    Stop()
                }
            }
            Counter
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.sourceAlgorithms.count == 1)
        _ = try parsed.compile()
    }

    @Test("Specification parser binds authored state fields")
    func parsesRootAuthoredStateDeclaration() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            Invariant("Nonnegative") { state.count >= 0 }
        }
        """

        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.variables.map(\.name) == ["count"])
        #expect(parsed.invariants.map(\.name) == ["Nonnegative"])
    }

    @Test("Unknown Algorithm identifiers are rejected as unregistered")
    func unknownAlgorithmIdentifierIsRejectedAsUnregistered() throws {
        let source = """
        {
            let Unsupported = Algorithm {
                UnsupportedAlgorithmConstruct()
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.variables.isEmpty)
        #expect(parsed.actions.isEmpty)
        #expect(parsed.sourceAlgorithms.isEmpty)
        let diagnostic = try #require(parsed.diagnostics.first)
        #expect(diagnostic.code == .unsupportedLanguageConstruct)
        #expect(diagnostic.sourcePath == ["Algorithm", "UnsupportedAlgorithmConstruct"])
        #expect(diagnostic.expected == "a supported Algorithm declaration")
        #expect(diagnostic.actual == "unknown Algorithm declaration 'UnsupportedAlgorithmConstruct'")
        #expect(diagnostic.nextSafeAction == "Use a declaration supported by Algorithm.")
    }

    @Test("Unknown Algorithm statement calls retain source diagnostics at every nesting depth")
    func unknownAlgorithmStatementCallsAreRejectedAsUnregisteredInNestedBodies() throws {
        let cases = [
            (
                name: "UnknownInDo",
                body: """
                Do(TestControlLabel.advance) {
                    UnknownInDo()
                }
                """
            ),
            (
                name: "UnknownInIf",
                body: """
                Do(TestControlLabel.advance) {
                    If(true) {
                        UnknownInIf()
                    }
                }
                """
            ),
            (
                name: "UnknownInWith",
                body: """
                Do(TestControlLabel.advance) {
                    With(SetExpr<Int>.literal(1)) { value in
                        UnknownInWith()
                    }
                }
                """
            )
        ]

        for testCase in cases {
            let source = """
            {
                let Nested = Algorithm {
                    \(testCase.body)
                }
            }
            """
            let parsed = parseAlgorithm(try sourceClosure(source))

            #expect(parsed.sourceAlgorithms.isEmpty)
            let diagnostic = try #require(parsed.diagnostics.first)
            #expect(diagnostic.code == .unsupportedLanguageConstruct)
            #expect(diagnostic.sourcePath == ["Algorithm", testCase.name])
            #expect(diagnostic.sourceSpan.location != .unavailable)
            #expect(diagnostic.expected == "a supported Algorithm declaration")
            #expect(diagnostic.actual == "unknown Algorithm declaration '\(testCase.name)'")
            #expect(diagnostic.nextSafeAction == "Use a declaration supported by Algorithm.")
            #expect(!parsed.diagnostics.contains { $0.message.contains("Unsupported Algorithm declaration") })
        }
    }

    @Test("Formal expression closures stay outside Algorithm declaration parsing")
    func formalExpressionClosuresDoNotBecomeAlgorithmDeclarations() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let FormalClosureBoundary = Algorithm {
                Do(TestControlLabel.advance) {
                    let imported: Expr<Int> = ModuleCall("Instance", "Value", state.count)
                    Assign(state.count, to: imported)
                }
                StateConstraint(ForAll(in: SetExpr<Int>.literal(0, 1)) { value in value >= 0 })
                Invariant("Bounded") {
                    ForAll(in: SetExpr<Int>.literal(0, 1)) { value in value >= state.count }
                }
                FormalDefinition("SafeAt", taking: Int.self, Int.self) { ballot, limit in
                    LetRec("SA", over: IntRange(0, through: limit), taking: Int.self, { recursion, current in
                        If(current == 0, then: true, else: recursion(current.expr - 1))
                    }, in: { recursion in recursion(ballot.expr) })
                }
            }
            FormalClosureBoundary
        }
        """

        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        #expect(parsed.sourceAlgorithms.map(\.model.name) == ["FormalClosureBoundary"])
    }

    @Test("Unsupported action source does not create a placeholder action", arguments: [false, true])
    func rejectsUnsupportedActionWithoutSemanticPlaceholder(_ parameterized: Bool) throws {
        let parameters = parameterized ? #", parameters: [ActionParameter("member", values: [1, 2])]"# : ""
        let source = """
        {
            Action("unsupported"\(parameters)) {
                let value = 1
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.actions.isEmpty)
        #expect(parsed.diagnostics.map(\.message) == [
            "\(parameterized ? "Parameterized action" : "Action") 'unsupported' contains an unsupported action expression."
        ])
    }

    @Test("Unsupported top-level source is diagnosed")
    func rejectsUnsupportedTopLevelSource() throws {
        let source = """
        {
            UnsupportedDeclaration()
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.diagnostics.map(\.message) == [
            "Specification body contains an unsupported declaration 'UnsupportedDeclaration'."
        ])
    }

    @Test("Specification aliases accept typed member expressions")
    func parsesDerivedMemberAlias() throws {
        let source = """
        struct State {
            var x: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let start = 1
            let state = State.initially(in: scope,
                x: .value(0))
            let count = IntRange(start, through: state.x).filtering { value in
                value.expr > 0
            }.cardinality
            Invariant("nonnegative") { count >= 0 }
        }
        """
        let parsed = parseAlgorithm(named: "DerivedAlias", try sourceClosure(source))
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.invariants.count == 1)
        #expect(try parsed.compile().render().tlaBundle.tla.contains("Cardinality"))
    }

    @Test("Unsupported local source is diagnosed")
    func rejectsUnsupportedLocalSource() throws {
        let source = """
        {
            let value = arbitrarySwiftFunction()
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)
        let declaration = try #require(closure.statements.first?.item.as(VariableDeclSyntax.self))
        let call = try #require(declaration.bindings.first?.initializer?.value.as(FunctionCallExprSyntax.self))
        let diagnostic = try #require(parsed.diagnostics.first)

        #expect(parsed.variables.isEmpty)
        #expect(parsed.diagnostics.count == 1)
        #expect(diagnostic.message == "Model source cannot call unsupported function 'arbitrarySwiftFunction'.")
        #expect(diagnostic.source == "arbitrarySwiftFunction()")
        #expect(diagnostic.sourceSpan.location == .utf8Offset(call.positionAfterSkippingLeadingTrivia.utf8Offset))
        #expect(diagnostic.nextSafeAction == "Replace this call with a supported model expression; Swift function bodies are not imported into generated machines or TLA+.")
    }

    @Test("Nonliteral for-loop ranges are diagnosed")
    func rejectsNonliteralForLoopRange() throws {
        let source = """
        {
            for index in 1...limit {
                Action("step") { flag.becomes(true) }
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.actions.isEmpty)
        #expect(parsed.diagnostics.map(\.message) == [
            "Specification for-loop requires a literal closed integer range."
        ])
    }

    @Test("Bounded loops preserve scalar filters and diagnose unsupported bodies")
    func preservesScalarLoopFiltersAndRejectsUnsupportedBodies() throws {
        let cases: [(condition: String, selected: [Int], matches: (Int) -> Bool)] = [
            ("", [0, 1, 2, 3], { _ in true }),
            ("true", [0, 1, 2, 3], { _ in true }),
            ("false", [], { _ in false }),
            ("(false)", [], { _ in false }),
            ("include", [], { _ in false }),
            ("(include)", [], { _ in false }),
            ("flag", [0, 1, 2, 3], { _ in true }),
            ("!flag", [], { _ in !true }),
            ("flag == include", [], { _ in true == false }),
            ("flag != include", [0, 1, 2, 3], { _ in true != false }),
            ("index == 2", [2], { $0 == 2 }),
            ("index >= 1 && index <= 2", [1, 2], { $0 >= 1 && $0 <= 2 }),
            ("index == 0 || 6 / index > 2", [0, 1, 2], { $0 == 0 || 6 / $0 > 2 }),
            ("index != 0 && 6 / index > 1", [1, 2, 3], { $0 != 0 && 6 / $0 > 1 }),
            ("((index - 3) / 2) == 0", [2, 3], { (($0 - 3) / 2) == 0 }),
            ("((index - 3) % 2) == (-1)", [0, 2], { (($0 - 3) % 2) == -1 }),
            ("index % (-2) == 1", [1, 3], { $0 % (-2) == 1 }),
            ("flag && index >= cutoff", [2, 3], { true && $0 >= 2 }),
            ("!(index == 2)", [0, 1, 3], { !($0 == 2) }),
            ("(index + 1) * 2 == 4", [1], { ($0 + 1) * 2 == 4 }),
            ("`index` == 0", [0], { $0 == 0 })
        ]
        for (condition, selected, matches) in cases {
            var evaluatedIndices: [Int] = []
            func includes(_ index: Int) -> Bool {
                evaluatedIndices.append(index)
                return matches(index)
            }
            let built = #spec("FilteredBuilder") {
                Constant("index", 99)
                let count = Var<Int>("count")
                Variable(count, 0)
                for index in 0...3 where includes(index) {
                    SwiftTLA.Action("step\(index)") { count.becomes(1) }
                }
                SwiftTLA.Action("tail") { count.becomes(2) }
            }
            let expected = selected.map { "step\($0)" } + ["tail"]
            let expectedValues = selected.map { _ in 1 } + [2]
            #expect(built.actions.map(\.name) == expected)
            #expect(evaluatedIndices == [0, 1, 2, 3])
            let builtCompilation = try built.compile()
            let rendered = try builtCompilation.render()
            #expect(rendered.actions.map(\.sourceName) == expected)
            let builtRuntime = CompiledRuntime(compilation: builtCompilation)
            let builtInitial = try #require(try builtRuntime.initialStates().first)
            let builtCount = try #require(builtCompilation.layout.testVariableID(named: "count"))
            #expect(try builtRuntime.successors(from: builtInitial).map {
                try $0.state.value(for: builtCount)
            } == expectedValues.map(CompiledValue.integer))
            #expect(evaluatedIndices == [0, 1, 2, 3])

            if condition == "include" || condition == "flag" {
                let inputs = try CompiledTypeInputs(compilation: builtCompilation,
                    types: CompiledTypeContext(enums: .init(), formalNames: [:])) { name in
                    guard name == "Int" || name == "Swift.Int" else {
                        throw CompiledValueType.diagnostic("FilteredBuilder", "expected the evaluated scalar type")
                    }
                    return .int
                }
                let program = try CompiledProgram(inputs: inputs)
                let artifacts = try SwiftNativeCompiler.artifacts(
                    for: MacroCompilation(typeName: "FilteredBuilder", program: program))
                #expect(artifacts.ir.identity == builtCompilation.identity)
                #expect(artifacts.ir.layout.actions.filter { !$0.isTermination }.map(\.declaration.name) == expected)
                let expectedActionNames = Set(expected)
                let possibleActions = Set((0...3).map { "step\($0)" } + ["tail"])
                let formalDeclarations = artifacts.tla.renderedModuleSource.split(separator: "\n").compactMap { line in
                    line.range(of: " == ").map { String(line[..<$0.lowerBound]) }
                }.filter { possibleActions.contains($0) }
                #expect(formalDeclarations.count == expected.count)
                #expect(Set(formalDeclarations) == expectedActionNames)
                #expect(artifacts.tla.renderedActions.map(\.sourceName) == expected)
                let actionEnums = artifacts.swiftMembers.compactMap { $0.as(EnumDeclSyntax.self) }
                    .filter { $0.name.text == "Action" }
                try #require(actionEnums.count == 1)
                let actionEnum = try #require(actionEnums.first)
                let nativeCases = actionEnum.memberBlock.members
                    .compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
                    .map { $0.name.text }
                #expect(nativeCases == expected)
                #expect(evaluatedIndices == [0, 1, 2, 3])
            }

            let filter = condition.isEmpty ? "" : " where \(condition)"
            let syntax = Parser.parse(source: """
            struct FilteredBuilder {
                static var spec: TLASpec {
                    #spec("FilteredBuilder") {
                        Constant("index", 99)
                        let count = Var<Int>("count")
                        Variable(count, 0)
                        let include = false
                        let flag = true
                        let cutoff = 2
                        for index in 0...3\(filter) {
                            SwiftTLA.Action("step\\(index)") { count.becomes(1) }
                        }
                        SwiftTLA.Action("tail") { count.becomes(2) }
                    }
                }
            }
            """)
            let declaration = try #require(syntax.statements.first?.item.as(StructDeclSyntax.self))
            let verified = try TLASpecVerifier.parseAndVerify(declaration)
            #expect(verified.program.layout.actions.map { $0.declaration.name } == expected)
            #expect(verified.api.actions.map(\.swiftIdentifier) == expected)
            let runtime = CompiledRuntime(program: verified.program)
            let initial = try #require(try runtime.initialStates().first)
            let count = try #require(verified.program.layout.testVariableID(named: "count"))
            #expect(try runtime.successors(from: initial).map {
                try $0.state.value(for: count)
            } == expectedValues.map(CompiledValue.integer))
        }
        let source = """
        {
            for index in 1...1 {
                let value = index
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.actions.isEmpty)
        #expect(parsed.diagnostics.map(\.message) == [
            "Specification for-loop body contains an unsupported item."
        ])
    }

    @Test("Supplied fairness must decode instead of defaulting to none", arguments: [
        "externalFairness", "chooseFairness()", "true", ".unsupported"
    ])
    func rejectsUndecodableFairness(_ fairness: String) throws {
        for declaration in [
            "let InvalidFairness = Algorithm(fairness: \(fairness)) {}",
            "let InvalidFairness = Algorithm { Each(Node.all, fairness: \(fairness)) { node in } }"
        ] {
            let parsed = parseAlgorithm(
                try sourceClosure("{ \(declaration) }"),
                enums: [parserTestEnum("Node", finiteValues: [.string("one")])]
            )
            #expect(parsed.diagnostics.contains { $0.message.contains("fairness must be") })
            #expect(throws: SourceParseDiagnostic.self) { try parsed.compile() }
        }
    }

    @Test("parser lowers the mechanical PlusCal statements through the shared IR")
    func parsesMechanicalPlusCalStatements() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let Counter = Algorithm {
                Each(Node.all, fairness: .strong) { node in
                    While(TestControlLabel.increment, state.count < 2) {
                        Guard(state.count >= 0)
                        With(Node.all) { choice in
                            Assert(choice == node)
                            Assign(state.count, to: state.count + 1)
                        }
                    }
                }
            }
            Counter
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum("Node", finiteValues: [.string("left"), .string("right")])]
        )

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "Counter")
        #expect(specification.invariants.map(\.name) == ["__pcal_assert_0", "__pcal_assert_1"])
        #expect(specification.fairness == [.strongFairnessEachActionGroup(["increment"])])
    }

    @Test("Algorithm parser decodes each temporal declaration")
    func parsesAlgorithmTemporalDeclarations() throws {
        let source = """
        struct State {
            var value: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                value: .value(0))
            let Temporal = Algorithm {
                Do(TestControlLabel.advance) {
                    Assign(state.value, to: state.value + 1)
                }
                LeadsTo("progress", state.value == 0, state.value > 0)
                Eventually("eventual", state.value > 0)
                Always("safe", state.value >= 0)
                AlwaysEventually("recurs", state.value > 0)
                EventuallyAlways("settles", state.value >= 0)
            }
            Temporal
        }
        """
        let parsed = parseAlgorithm(try sourceClosure(source))

        #expect(parsed.diagnostics.isEmpty)
        #expect(try loweredSource(parsed, named: "Temporal").temporalProperties.map(\.name) == [
            "progress", "eventual", "safe", "recurs", "settles"
        ])
    }

    @Test("Algorithm parser preserves process-bound formal lambda meaning in both bundles")
    func preservesProcessScopedFormalLambdaMeaning() throws {
        let source = """
        struct State {
            var counters: Function<Worker, Int>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                counters: .value(Function<Worker, Int>.literal(
                (.left, 0),
                (.right, 0)
            )))
            let ScopedFormalLambda = Algorithm {
                Each(Worker.all) { worker in
                    Do(TestControlLabel.advance) {
                        Assign(state.counters, to: state.counters.updating(worker, to: Expr<Int>(
                            StateExpr.operatorApplication(
                                .lambda(FormalLambda(
                                    parameters: ["value"],
                                    body: StateExpr.variable("value") + 1
                                )),
                                [.value(state.counters[worker].raw)]
                            )
                        )))
                    }
                }
            }
            ScopedFormalLambda
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum(
                "Worker",
                cases: ["left": .string("left"), "right": .string("right")],
                finiteValues: [.string("left"), .string("right")]
            )]
        )

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "ScopedFormalLambda")
        #expect(specification.actions.map(\.name) == ["advance", "Terminating"])
        let compilation = try specification.compile()
        let direct = try compilation.render().tlaBundle.root.tla
        let authored = try compilation.render().plusCalBundle().root.tla
        #expect(direct.contains("LET value == counters[_process] IN (value + 1)"))
        #expect(direct.contains("LAMBDA") == false)
        #expect(authored.contains("counters[self] + 1"))
        #expect(authored.contains("LAMBDA") == false)
    }

    @Test("formal operator parsing failure retains all six diagnostic fields")
    func malformedFormalLambdaRetainsSixFieldDiagnostic() throws {
        let source = """
        struct State {
            var counter: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                counter: .value(0))
            let MalformedFormalLambda = Algorithm {
                Do(TestControlLabel.advance) {
                    Assign(state.counter, to: Expr<Int>(StateExpr.operatorApplication(
                        .lambda(FormalLambda(parameters: [], body: .int(1))),
                        [.value(state.counter.expr.raw)]
                    )))
                }
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)
        guard let diagnostic = parsed.diagnostics.first else {
            Issue.record("Expected a malformed formal-lambda diagnostic")
            return
        }

        #expect(diagnostic.description.contains("What failed:") == true)
        #expect(diagnostic.description.contains("Where:") == true)
        #expect(diagnostic.description.contains("Expected:") == true)
        #expect(diagnostic.description.contains("Actual:") == true)
        #expect(diagnostic.description.contains("Next safe action:") == true)
    }

    @Test("parser lowers ordered multi-source With bindings")
    func parsesThreeIndependentWithBindings() throws {
        let source = """
        struct State {
            var selected: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                selected: .value(0))
            let ThreeWith = Algorithm {
                Do(TestControlLabel.choose) {
                    With(
                        SetExpr<Int>.literal(1, 2),
                        SetExpr<Int>.literal(10),
                        SetExpr<Int>.literal(100, 200)
                    ) { first, second, third in
                        Assign(state.selected, to: first.expr + second.expr + third.expr)
                    }
                }
            }
            ThreeWith
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "ThreeWith")
        let rendered = try specification.compile().render().tlaBundle.tla
        let choose = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("choose ==") })
        #expect(choose.components(separatedBy: "\\E ").count == 4)
    }

    @Test("parser preserves a bounded statement macro through compilation")
    func parsesStatementMacro() throws {
        let source = """
        struct State {
            var lock: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                lock: .value(1))
            let MacroLock = Algorithm {
                let acquire = Macro { (value: MacroParameter<Int>) in
                    Guard(value == 1)
                    Assign(value, to: 0)
                }
                Each(Node.all) { _ in
                    Do(TestControlLabel.acquire) { acquire(state.lock) }
                }
            }
            MacroLock
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum("Node", finiteValues: [.string("left"), .string("right")])]
        )

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "MacroLock")
        #expect(specification.actions.map(\.name) == ["acquire", "Terminating"])
        #expect(try specification.compile().render().tlaBundle.tla.contains("lock"))
    }

    @Test("process-local statement macros capture typed process state")
    func parsesProcessLocalStatementMacro() throws {
        let source = """
        {
            let MacroProcess = Algorithm { _ in
                Each(Node.all, scoped: { _, process in
                    let count = process.localVar(_name: "count", initial: 0)
                    let advance = Macro {
                        Guard(count == 0)
                        Assign(count, to: count + 1)
                    }
                    Do(TestControlLabel.acquire) { advance() }
                })
            }
            MacroProcess
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("left"), .string("right")])]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "MacroProcess")
        #expect(specification.actions.map(\.name) == ["acquire", "Terminating"])
        #expect(try specification.compile().render().tlaBundle.tla.contains("count"))
    }

    @Test("only explicitly exposed process locals enter the typed state surface")
    func exposesSelectedProcessLocalState() throws {
        let source = """
        {
            let Scoped = Algorithm { _ in
                Each(Node.all, scoped: { _, process in
                    let visible = process.localVar(_name: "visible", initial: 0, exposed: true)
                    let hidden = process.localVar(_name: "hidden", initial: 0)
                    Do(TestControlLabel.acquire) {
                        Assign(visible, to: visible + 1)
                        Assign(hidden, to: hidden + 1)
                    }
                })
            }
            Scoped
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum("Node", finiteValues: [.string("left"), .string("right")])]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let compilation = try compile(parsed, named: "Scoped")
        let generated = try GeneratedMachineAPI(
            layout: compilation.layout, actions: compilation.semantics.behavior.actions)
        #expect(generated.variables.map(\.swiftIdentifier) == ["visible"])
    }

    @Test("parser expands every statement macro parameter in caller scope")
    func parsesTwoParameterStatementMacro() throws {
        let source = """
        struct State {
            var destination: Int
            var source: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                destination: .value(0),
                source: .value(7))
            let CopyValue = Algorithm {
                let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                    Assign(target, to: value.expr)
                }
                Do(TestControlLabel.copy) { copy(state.destination, state.source) }
            }
            CopyValue
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "CopyValue")
        let compilation = try specification.compile()
        let initial = try firstCompiledState(in: compilation)
        let next = try #require(try compiledSuccessors(
            named: "copy", arguments: [], in: compilation, from: initial).first)
        #expect(try renderedValue(named: "destination", in: next, compilation: compilation) == .int(7))
        #expect(try compilation.render().tlaBundle.tla.contains("__pcal_macro_parameter") == false)
    }

    @Test("parser retains formal expression macro arguments")
    func parsesExpressionStatementMacroArguments() throws {
        let source = """
        struct State {
            var destination: Int
            var source: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                destination: .value(0),
                source: .value(7))
            let OffsetValue = Algorithm {
                let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                    Assign(target, to: value.expr)
                }
                Do(TestControlLabel.copy) { copy(state.destination, state.source.expr + 1) }
            }
            OffsetValue
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "OffsetValue")
        let compilation = try specification.compile()
        let initial = try firstCompiledState(in: compilation)
        let next = try #require(try compiledSuccessors(
            named: "copy", arguments: [], in: compilation, from: initial).first)
        #expect(try renderedValue(named: "destination", in: next, compilation: compilation) == .int(8))
    }

    @Test("parser retains typed pair projections and formal calls in a statement macro")
    func parsesTypedPairStatementMacro() throws {
        let source = """
        {
            let PairVote = Algorithm {
                FormalDefinition("SafeAt", taking: Int.self, Int.self) { ballot, value in
                    ballot >= 0 && value >= 0
                }
                let vote = Macro { (pair: MacroParameter<Pair<Int, Int>>) in
                    Guard(
                        pair.expr.first() >= 0
                            && FormalCall(as: Bool.self, "SafeAt", pair.expr.first(), pair.expr.second())
                    )
                }
                Do(TestControlLabel.vote) { vote(Pair.literal(1, 2)) }
            }
            PairVote
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "PairVote")
        #expect(try specification.compile().render().tlaBundle.tla.contains(
            "SafeAt(<<1, 2>>[1], <<1, 2>>[2])"
        ))
    }

    @Test("parser rejects an expression used for a macro assignment target")
    func diagnosesExpressionMacroAssignmentTarget() throws {
        let source = """
        struct State {
            var destination: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                destination: .value(0))
            let InvalidMacroTarget = Algorithm {
                let write = Macro { (target: MacroParameter<Int>) in
                    Assign(target, to: 1)
                }
                Do(TestControlLabel.write) { write(state.destination.expr + 1) }
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.actions.isEmpty)
        let diagnostic = parsed.diagnostics.first?.message ?? ""
        #expect(diagnostic.contains("What failed: statement macro 'write' assigns through parameter"))
        #expect(diagnostic.contains("Expected a formal variable assignment target"))
        #expect(diagnostic.contains("Next safe action"))
    }

    @Test("source model compiles procedure bindings to deterministic formal slots", arguments: ["offset", "adjustment"])
    func parsesTypedProcedureBindings(localName: String) throws {
        let source = """
        struct State {
            var output: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                output: .value(0))
            let ProcedureSource = Algorithm {
                Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, scope in
                    let offset = scope.localVar(_name: "\(localName)", initial: 1)
                    Do(TestControlLabel.enter, when: value.expr >= 0) {
                        Assign(state.output, to: value.expr + offset.expr)
                        Return()
                    }
                })
                Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
                Do(TestControlLabel.finished) { Stop() }
            }
            ProcedureSource
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure, enums: [procedureNames])

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "ProcedureSource")
        #expect(specification.variables.contains { $0.name == "parameter0" })
        #expect(specification.actions.contains { $0.name == "procedure.work.enter" })
    }

    @Test("statement macro arity diagnostics identify the declaration and safe repair")
    func diagnosesStatementMacroArity() throws {
        let source = """
        struct State {
            var destination: Int
            var source: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                destination: .value(0),
                source: .value(7))
            let BadMacroCall = Algorithm {
                let copy = Macro { (target: MacroParameter<Int>, value: MacroParameter<Int>) in
                    Assign(target, to: value.expr)
                }
                Do(TestControlLabel.copy) { copy(state.destination) }
            }
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.actions.isEmpty)
        #expect(parsed.diagnostics.first?.message.contains("Statement macro 'copy' expects 2 arguments but received 1.") == true)
    }

    @Test("parser expands a parameterless statement macro")
    func parsesParameterlessStatementMacro() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let ParameterlessMacro = Algorithm {
                let increment = Macro {
                    Assign(state.count, to: state.count + 1)
                }
                Do(TestControlLabel.increment) { increment() }
            }
            ParameterlessMacro
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "ParameterlessMacro")
        let compilation = try specification.compile()
        let initial = try firstCompiledState(in: compilation)
        let next = try #require(try compiledSuccessors(
            named: "increment", arguments: [], in: compilation, from: initial).first)
        #expect(try renderedValue(named: "count", in: next, compilation: compilation) == .int(1))
    }

    @Test("parser retains a filtered formal function initial domain")
    func parsesFilteredFunctionInitialDomain() throws {
        let source = """
        struct State {
            var successors: Function<Node, SetExpr<Node>>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                successors: .oneOf(Where(
                Functions(from: Node.all, to: Subsets(of: SetExpr<Node>.literal(.first, .second)))
            ) { successor in
                Node.all.allSatisfy { node in
                    successor[node].count == 1
                }
            }))
            let FunctionDomain = Algorithm {
                Do(TestControlLabel.done) { Stop() }
            }
            FunctionDomain
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum(
                "Node",
                cases: ["first": .string("first"), "second": .string("second")]
            )]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let compilation = try compile(parsed, named: "FunctionDomain")
        let successors = try #require(try loweredSource(parsed, named: "FunctionDomain").variables.first { $0.name == "successors" })
        let variable = try #require(compilation.layout.variables.first { $0.declaration.name == successors.name })
        #expect(variable.generatedSwiftType == "Function<Node, SetExpr<Node>>")
        guard case .memberOf = successors.initialization else {
            Issue.record("Expected successors to retain its initial domain")
            return
        }
        #expect(try compilation.render().tlaBundle.tla.contains("Cardinality"))
    }

    @Test("Algorithm parser decodes scoped function-set invariants")
    func parsesScopedFunctionSetInvariant() throws {
        let source = """
        struct State {
            var values: Function<Node, Int>
            var grouped: Function<Node, SetExpr<Node>>
            var members: SetExpr<Node>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                values: .value(Function<Node, Int>.mapping { _ in 0 }),
                grouped: .value(Function<Node, SetExpr<Node>>.mapping { _ in SetExpr<Node>() }),
                members: .value(SetExpr<Node>()))
            let FunctionSetInvariant = Algorithm {
                Do(TestControlLabel.done) { Stop() }
                Invariant("TypeOK") {
                    Functions(from: Node.all, to: SetExpr<Int>.literal(0, 1)).contains(state.values.expr)
                        && state.members.isSubset(of: SetExpr<Node>.literal(.only))
                        && Functions(
                            from: Node.all,
                            to: Subsets(of: SetExpr<Node>.literal(.only))
                        ).contains(state.grouped.expr)
                }
            }
            FunctionSetInvariant
        }
        """
        let parsed = parseAlgorithm(
            try sourceClosure(source),
            enums: [parserTestEnum(
                "Node",
                cases: ["only": .string("only")],
                finiteValues: [.string("only")]
            )]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        #expect(try loweredSource(parsed, named: "FunctionSetInvariant").invariants.map(\.name) == ["TypeOK"])
    }

    @Test("parser retains a typed record-valued function comprehension")
    func parsesRecordFunctionComprehension() throws {
        let source = """
        struct State {
            var cars: Function<Car, CarState>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                cars: .value(Function<Car, CarState>.mapping { _ in
                CarState(floor: 4, door: Door.closed)
            }))
            let RecordFunction = Algorithm {
                Do(TestControlLabel.hold) { Assign(state.cars, to: state.cars.expr) }
            }
            RecordFunction
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [
                parserTestEnum("Door", cases: ["closed": .string("closed")]),
                parserTestEnum("Car", finiteValues: [.string("north"), .string("south")])
            ],
            sourceTypes: try swiftRecordMetadata("struct CarState { let floor: Int; let door: Door }")
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "RecordFunction")
        let carsDeclaration = try #require(specification.variables.first { $0.name == "cars" })
        guard case .expression(let initializer) = carsDeclaration.initialization,
              case .function(let cars) = try evaluateClosed(initializer) else {
            Issue.record("Expected cars to retain a formal finite function")
            return
        }
        #expect(cars.count == 2)
        #expect(cars.values.allSatisfy { value in
            guard case .record(let fields) = value else { return false }
            return fields.value(named: "floor") == .int(4)
                && fields.value(named: "door") == .string("closed")
        })
    }

    @Test("parser retains an empty typed set in a function comprehension")
    func parsesEmptySetFunctionComprehension() throws {
        let source = """
        struct State {
            var votes: Function<Acceptor, SetExpr<Int>>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                votes: .value(Function<Acceptor, SetExpr<Int>>.mapping { _ in SetExpr() }))
            let Votes = Algorithm {
                Do(TestControlLabel.hold) { Assign(state.votes, to: state.votes.expr) }
            }
            Votes
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum("Acceptor", finiteValues: [.string("a1"), .string("a2")])]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "Votes")
        let votesDeclaration = try #require(specification.variables.first { $0.name == "votes" })
        guard case .expression(let initializer) = votesDeclaration.initialization,
              case .function(let votes) = try evaluateClosed(initializer) else {
            Issue.record("Expected votes to retain a formal finite function")
            return
        }
        #expect(votes == [.string("a1"): .set([]), .string("a2"): .set([])])
    }

    @Test("parser retains a typed finite function literal with its bound key")
    func parsesTypedFunctionLiteral() throws {
        let source = """
        {
            let FiniteFunction = Algorithm {
                Each(Node.all) { node in
                    Do(TestControlLabel.hold) {
                        let successor = Function<Node, Node>.literal(
                            (Node.one, Node.two),
                            (Node.two, Node.one)
                        )
                        Guard(successor[node] == Node.two)
                    }
                }
            }
            FiniteFunction
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum(
                "Node",
                cases: ["one": .int(1), "two": .int(2)]
            )]
        )

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "FiniteFunction")
        #expect(try specification.compile().render().tlaBundle.tla.contains("CASE"))
    }

    @Test("source model retains a formal selection until evaluation")
    func parsesStaticFormalSelection() throws {
        let source = """
        struct State {
            var current: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let selected = Select(
                from: SetExpr<Int>.literal(1, 2, 3),
                matching: { value in value.expr % 2 == 0 }
            )
            let state = State.initially(in: scope,
                current: .value(selected))
            let StaticChoice = Algorithm {
                Do(TestControlLabel.done) { Stop() }
            }
            StaticChoice
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(closure)

        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
        let specification = try loweredSource(parsed, named: "StaticChoice")
        let current = try #require(specification.variables.first { $0.name == "current" })
        guard case .expression(.choose) = current.initialization else {
            Issue.record("Expected the formal selection expression")
            return
        }
        let compilation = try specification.compile()
        #expect(try compilation.render().tlaBundle.tla.contains("CHOOSE"))
        let state = try #require(CompiledRuntime(compilation: compilation).initialStates().first)
        let token = try #require(TLAStateProjection.Token(validating: "current"))
        #expect(try state.projection(using: compilation.layout).value(for: token) == .int(2))
    }

    @Test("parser expands a statement macro with the current process identifier")
    func parsesStatementMacroWithProcessIdentifier() throws {
        let source = """
        struct State {
            var marked: Function<Node, Bool>
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                marked: .value(Function<Node, Bool>.literal((Node.left, false), (Node.right, false))))
            let MacroProcess = Algorithm {
                let mark = Macro { (node: MacroParameter<Node>) in
                    Assign(state.marked, to: state.marked.updating(node, to: true))
                }
                Each(Node.all) { node in
                    Do(TestControlLabel.mark) { mark(node) }
                }
            }
            MacroProcess
        }
        """
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(
            closure,
            enums: [parserTestEnum(
                "Node",
                cases: ["left": .string("left"), "right": .string("right")]
            )]
        )

        #expect(parsed.diagnostics.isEmpty)
        let specification = try loweredSource(parsed, named: "MacroProcess")
        let action = try #require(try specification.compile().semantics.behavior.actions.first)
        #expect(action.bindings.map(\.sourceName).contains("process"))
    }

    @Test("Do, While, and Goto use their declared label raw values")
    func parsesDeclaredAlgorithmLabels() throws {
        let source = """
        {
            let RawLabel = Algorithm {
                Do(Step.start) { Goto(Step.finish) }
                While(Step.loop, true) { Goto(Step.finish) }
                Do(Step.finish) { Stop() }
            }
            RawLabel
        }
        """
        enum Step: String, CaseIterable {
            case start = "Begin"
            case loop = "Repeat"
            case finish = "\u{46}inish"
        }
        let declaration = try #require(Parser.parse(source: #"""
        struct RawControlLabels {
            enum Step: String, CaseIterable {
                case start = "Begin"
                case loop = "Repeat"
                case finish = "\u{46}inish"
            }
        }
        """#).statements.first?.item.as(StructDeclSyntax.self))
        let enums = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
        let closure = try sourceClosure(source)
        let parsed = parseAlgorithm(named: "Parsed", closure, sourceTypes: .init(enums: enums))

        #expect(enums.first?.value(named: "finish") == .string("Finish"))
        #expect(parsed.diagnostics.isEmpty)
        let algorithm = try #require(parsed.sourceAlgorithms.first?.model)
        #expect(algorithm.sequentialSteps.map(\.label.name).map { Array($0.utf8) }
            == Step.allCases.map { Array($0.rawValue.utf8) })
        #expect(algorithm.sequentialSteps[0].statements == [.goto(.init(name: Step.finish.rawValue))])
        #expect(algorithm.sequentialSteps[1].statements == [.goto(.init(name: Step.finish.rawValue))])
        let (compilation, evidence) = try parsed.compileRetainingSequentialControl()
        let control = try #require(evidence)
        let scheduled = try #require(control.scheduled.canonicalTraces(sourceWrites: false))
        let lowered = try #require(control.lowered.canonicalTraces(sourceWrites: false))
        #expect(scheduled == lowered)
        let rendered = try compilation.render()
        #expect(rendered.actions.map(\.sourceName) == control.authored.actions.map(\.label))
        let built = try TLASpec("Parsed") {
            Algorithm("RawLabel") {
                Do(Step.start) { Goto(Step.finish) }
                While(Step.loop, true) { Goto(Step.finish) }
                Do(Step.finish) { Stop() }
            }
        }.compile().render()
        #expect(rendered.tlaBundle.root.tla.utf8.elementsEqual(built.tlaBundle.root.tla.utf8))
    }

    @Test("Do, While, and Goto reject labels outside a registered enum")
    func rejectsUnboundAlgorithmLabels() throws {
        let invalidLabels = [
            #""label""#,
            ".advance",
            "Unknown.advance",
            "TestControlLabel.missing"
        ]
        for construct in ["Do", "While", "Goto"] {
            for label in invalidLabels {
                let statement: String
                switch construct {
                case "Do": statement = "Do(\(label)) { Stop() }"
                case "While": statement = "While(\(label), true) { Stop() }"
                default: statement = "Do(TestControlLabel.advance) { Goto(\(label)) }"
                }
                let parsed = parseAlgorithm(try sourceClosure("""
                {
                    let InvalidLabel = Algorithm {
                        \(statement)
                    }
                }
                """))

                #expect(parsed.sourceAlgorithms.isEmpty, "\(construct) accepted \(label)")
                let diagnostic = try #require(parsed.diagnostics.first)
                #expect(diagnostic.message.contains(
                    "Algorithm control label '\(label)' must be a qualified case of a registered String-backed enum."
                ))
            }
        }
    }

    @Test("Procedure and Call reject names outside a registered enum")
    func rejectsUnboundProcedureNames() throws {
        let invalidNames = [
            (#""work""#, "procedure name '\"work\"' must be a qualified enum case."),
            (".work", "procedure name '.work' must be a qualified enum case."),
            ("Unknown.work", "procedure-name enum 'Unknown' is not registered."),
            ("ProcedureName.missing", "procedure name 'missing' is not declared in registered enum 'ProcedureName'."),
            ("NumberedProcedure.work", "procedure name 'NumberedProcedure.work' must have a String raw value")
        ]
        for construct in ["Procedure", "Call"] {
            for (name, expected) in invalidNames {
                let body: String
                if construct == "Procedure" {
                    body = "Procedure(\(name)) { Do(TestControlLabel.advance) { Return() } }"
                } else {
                    body = """
                    Procedure(ProcedureName.work) { Do(TestControlLabel.advance) { Return() } }
                    Do(TestControlLabel.start) { Call(\(name)) }
                    """
                }
                let parsed = parseAlgorithm(
                    try sourceClosure("""
                    {
                        let InvalidProcedureName = Algorithm {
                            \(body)
                        }
                    }
                    """),
                    enums: [
                        procedureNames,
                        parserTestEnum("NumberedProcedure", cases: ["work": .int(1)])
                    ]
                )

                #expect(parsed.sourceAlgorithms.isEmpty, "\(construct) accepted \(name)")
                let diagnostic = try #require(parsed.diagnostics.first)
                #expect(diagnostic.message.contains("\(construct) \(expected)"))
            }
        }
    }

    @Test("parsed algorithms compile their declared process owner")
    func parsedAlgorithmCompilesDeclaredProcessOwner() throws {
        let source = """
        struct State {
            var count: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                count: .value(0))
            let Counter = Algorithm {
                Each(ParserNode.all) { _ in
                    Do(TestControlLabel.increment, when: state.count < 2) {
                        Assign(state.count, to: state.count + 1)
                    }
                }
            }
            Counter
        }
        """
        for root in ["count", "pc"] {
            let closure = try sourceClosure(source.replacingOccurrences(of: "count", with: root))
            let parsed = parseAlgorithm(
                closure,
                enums: [parserTestEnum(
                    "ParserNode",
                    cases: ["left": .string("left"), "right": .string("right")],
                    finiteValues: [.string("left"), .string("right")]
                )]
            )
            let parserSpecification = try loweredSource(parsed, named: "Counter")
            let parserCompilation = try parserSpecification.compile()
            #expect(parserCompilation.description.variables.map(\.name) == [root, root == "pc" ? "pc_1" : "pc"])
            #expect(parserCompilation.description.actions.map(\.name) == ["increment", "Terminating"])
            #expect(parserCompilation.description.controlLocations.first?.owner == .process(
                algorithm: "Counter",
                declarationOrder: 0,
                typeName: "ParserNode"
            ))
        }
    }

    @Test("parsed initializers retain checked arithmetic in implicit and explicit expressions")
    func parsedInitializersRetainCheckedArithmetic() throws {
        let count = Var<Int>("count")
        let raw = TLASpec("SharedInitializer") { Variable(count, 1 + 2) }
        let formal = TLASpec("SharedInitializer") { Variable(count, Expr<Int>(1) + 2) }
        let cases: [(String, VariableInitialization, TLASpec)] = [
            ("1 + 2", .value(.int(3)), raw),
            ("Expr<Int>(1) + 2", .expression(.add(.value(.int(1)), .value(.int(2)))), formal),
        ]
        for (source, expected, built) in cases {
            let closure = try sourceClosure("""
            struct State {
                var count: Int
            }
            #spec(State.self, actions: TestControlLabel.self) { scope in
                let state = State.initially(in: scope,
                    count: .value(\(source)))
            }
            """)
            let parsed = parseAlgorithm(named: "SharedInitializer", closure)
            try #require(parsed.diagnostics.isEmpty)
            let parsedVariable = try #require(try loweredSource(parsed, named: "SharedInitializer").variables.first)
            #expect(parsedVariable.initialization == expected)
            let compilation = try parsed.compile()
            let builtCompilation = try built.compile()
            #expect(compilation.identity == builtCompilation.identity)
            let state = try #require(try CompiledRuntime(compilation: compilation).initialStates().first)
            let count = try #require(TLAStateProjection.Token(validating: "count"))
            #expect(try state.projection(using: compilation.layout).value(for: count) == .int(3))
        }

        let dependentCases: [(Int, String, Int?, [Int]?)] = [
            (0, "count + 1", 1, nil),
            (.max, "count + 1", nil, [.max, 1]),
            (.max, "1 + count", nil, [1, .max]),
            (.min, "count + (-1)", nil, [.min, -1]),
            (.max - 1, "(count + 1) + (count + 2)", nil, [.max - 1, 2]),
            (.max, "(count + 1) + (count + 2)", nil, [.max, 1]),
            (-2, "(count + 1) + (count + 2)", -1, nil),
            (0, "(count + 1) + (count + 2)", 3, nil)
        ]
        for (initial, expression, expected, operands) in dependentCases {
            for inAlgorithm in [false, true] {
                let copiedExpression = expression.replacingOccurrences(of: "count", with: "State.initial(\\.count)")
                let body = """
                struct State {
                    var count: Int
                    var copied: Int
                }
                #spec(State.self, actions: TestControlLabel.self) { scope in
                    let state = State.initially(in: scope,
                        count: .value(\(initial)), copied: .value(\(copiedExpression)))
                    \(inAlgorithm ? "Algorithm(\"Empty\") {}" : "")
                }
                """
                let parsed = try parseAlgorithm(named: "SharedInitializer", sourceClosure(body)).compile()
                let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: parsed))
                let outcomes = try CompiledRuntime(program: program).initialOutcomes()
                let count = try #require(TLAStateProjection.Token(validating: "count"))
                let copied = try #require(TLAStateProjection.Token(validating: "copied"))
                if let expected {
                    #expect(outcomes.failures.isEmpty)
                    try #require(outcomes.states.count == 1)
                    let projection = try outcomes.states[0].projection(using: program.layout)
                    #expect(projection.value(for: count) == .int(initial))
                    #expect(projection.value(for: copied) == .int(expected))
                } else {
                    let operands = try #require(operands)
                    #expect(outcomes.states.isEmpty)
                    try #require(outcomes.failures.count == 1)
                    let failure = outcomes.failures[0]
                    #expect(failure.failure == .integerOverflow(.addition, operands: operands))
                    #expect(failure.site == .initializer(1))
                    #expect(try failure.formalBindingsBeforeFailure() == TLAStateProjection(validating: [
                        .init(token: count, value: .int(initial))
                    ]))
                }
            }
        }
    }

    @Test("parsed and built literal initializers and state reads preserve their values and compilation identity")
    func parsedAndBuiltLiteralInitializersShareIdentity() throws {
        func built<Value: TLAValueType>(_ value: Value) -> TLASpec {
            TLASpec("LiteralInitializer") { Variable(Var<Value>("count"), value.expr) }
        }
        let integerCases: [(String, Int)] = [
            ("0", 0), ("-0", 0), ("00012", 12),
            ("1_000_000_001", 1_000_000_001), ("-1_000_000_001", -1_000_000_001),
            ("0b1010_0101", 165), ("-0b1010_0101", -165),
            ("0o17", 15), ("-0o17", -15),
            ("0xCA_FE", 51_966), ("-0xca_fe", -51_966),
            ("9223372036854775807", .max), ("-9223372036854775808", .min),
            ("0x7fff_ffff_ffff_ffff", .max), ("-0x8000_0000_0000_0000", .min)
        ]
        var cases: [(String, TLASpec, TLAValue)] = integerCases.map { ($0.0, built($0.1), .int($0.1)) }
        cases += [
            ("true", built(true), .bool(true)),
            ("\"one\"", built("one"), .string("one")),
            ("[1]", built([1]), .tuple([.int(1)]))
        ]
        for (source, specification, expected) in cases {
            let built = try specification.compile()
            for inAlgorithm in [false, true] {
                let type = try #require(built.layout.variables.first?.generatedSwiftType)
                let body = """
                struct State {
                    var count: \(type)
                    var copied: \(type)
                }
                #spec(State.self, actions: TestControlLabel.self) { scope in
                    let state = State.initially(in: scope,
                        count: .value(\(source)), copied: .value(State.initial(\\.count)))
                    \(inAlgorithm ? "Algorithm(\"Empty\") {}" : "")
                }
                """
                let closure = try sourceClosure(body)
                let parsed = try parseAlgorithm(named: "LiteralInitializer", closure).compile()
                if !inAlgorithm {
                    let literalBody = """
                    struct State { var count: \(type) }
                    #spec(State.self, actions: TestControlLabel.self) { scope in
                        let state = State.initially(in: scope, count: .value(\(source)))
                    }
                    """
                    let literal = try parseAlgorithm(named: "LiteralInitializer", sourceClosure(literalBody)).compile()
                    #expect(literal.identity == built.identity, "literal initializer \(source)")
                }
                #expect(parsed.layout.variables.count == 2)
                #expect(parsed.semantics.behavior.actions.isEmpty)
                let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: parsed))
                let outcomes = try CompiledRuntime(program: program).initialOutcomes()
                #expect(outcomes.failures.isEmpty)
                try #require(outcomes.states.count == 1)
                let count = try #require(TLAStateProjection.Token(validating: "count"))
                let copied = try #require(TLAStateProjection.Token(validating: "copied"))
                let projection = try outcomes.states[0].projection(using: parsed.layout)
                #expect(projection.value(for: count) == expected,
                    "\(inAlgorithm ? "Algorithm" : "spec") initializer \(source)")
                #expect(projection.value(for: copied) == expected,
                    "\(inAlgorithm ? "Algorithm" : "spec") state read of \(source)")
            }
        }
    }

    @Test("parsed initial domains retain state dependencies")
    func parsedInitialDomainsRetainStateDependencies() throws {
        let closure = try sourceClosure("""
        struct State {
            var limit: Int
            var choice: Int
        }
        #spec(State.self, actions: TestControlLabel.self) { scope in
            let state = State.initially(in: scope,
                limit: .oneOf(IntRange(1, through: 2)),
                choice: .oneOf(Where(SetExpr<Int>.literal(1, 2, 3)) { value in
            value <= State.initial(\\.limit)
        }))
        }
        """)
        let parsed = parseAlgorithm(named: "DependentInitialDomain", closure)
        let compilation = try parsed.compile()
        let limit = try #require(TLAStateProjection.Token(validating: "limit"))
        let choice = try #require(TLAStateProjection.Token(validating: "choice"))
        let outcomes = try CompiledRuntime(compilation: compilation).initialOutcomes()
        #expect(outcomes.failures.isEmpty)
        #expect(outcomes.states.count == 3)
        let pairs = try outcomes.states.map { state -> TLAValue in
            let projection = try state.projection(using: compilation.layout)
            return .tuple([try #require(projection.value(for: limit)),
                           try #require(projection.value(for: choice))])
        }
        #expect(Set(pairs) == [.tuple([.int(1), .int(1)]),
                              .tuple([.int(2), .int(1)]),
                              .tuple([.int(2), .int(2)])])
    }

    @Test("unsupported variable initializers fail during parsing")
    func rejectsUnsupportedVariableInitializer() throws {
        let closure = try sourceClosure("""
        {
            let count = Var("count", UnsupportedInitialValue())
        }
        """)
        let parsed = parseAlgorithm(named: "Parsed", closure)

        #expect(parsed.variables.isEmpty)
        #expect(parsed.diagnostics.map(\.message) == ["Var requires a supported initial formal value."])
    }
}
