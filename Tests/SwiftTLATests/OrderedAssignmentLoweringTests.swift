import Foundation
import UpstreamParity
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

private enum OrderedAssignmentStep: String, CaseIterable, Sendable {
    case `switch`
}

@_TLAState
private struct OrderedTestFields {
    var first: Int
    var second: Int
}

@Suite("Ordered assignment lowering")
struct OrderedAssignmentLoweringTests {
    @Test("An unrelated initializer preserves an ordered action output check")
    func otherIntInitializerRetainsActionCheck() throws {
        typealias State = SequentialDependentIntInitialProofModel.State
        let spec = #spec(State.self, actions: OrderedAssignmentStep.self, named: "OtherIntInitializer") { (scope: SpecificationScope) in
            let state = State.initially(in: scope, second: .value(State.initial(\.first) * 2))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second)
                }
            }
            algorithm
        }
        let compiled = try spec.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        #expect(program.requiresOrderedIntOutput(action.id))
        let rendered = try compiled.render()
        #expect(!rendered.tlaBundle.cfg.contains("CHECK_DEADLOCK FALSE"))
    }

    @Test("A standalone #spec checks its actual ordered Int builder output")
    func orderedIntSpecChecksRuntimeModel() throws {
        func TLASpec(_ name: String, @SpecBuilder _ body: () -> [SpecComponent]) -> SwiftTLA.TLASpec {
            var specification = SwiftTLA.TLASpec(name, body)
            specification.variables.append(.init(name: "unexpected", initial: .int(99)))
            return specification
        }
        func TLASpec(_ name: String, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> SwiftTLA.TLASpec {
            var specification = SwiftTLA.TLASpec(name, scoped: body)
            specification.variables.append(.init(name: "unexpected", initial: .int(99)))
            return specification
        }
        let spec = {
            return #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
                let state = OrderedTestFields.initially(in: scope, first: .value(1),
                    second: .value(OrderedTestFields.initial(\.first) + 2))
                let algorithm = Algorithm {
                    Do(OrderedAssignmentStep.`switch`) {
                        Assign(state.first, to: state.second + 1)
                        Assign(state.second, to: state.first)
                    }
                }
                algorithm
            }
        }()
        let compiled = try spec.compile()
        #expect(Set(compiled.layout.variables.filter { $0.declaration.origin == .source }
            .map { $0.declaration.name }) == ["first", "second"])
        let secondID = try #require(compiled.layout.variables.first { $0.declaration.name == "second" }).id
        let secondInitial = try #require(compiled.semantics.behavior.initializations.first {
            $0.variable == secondID
        })
        guard case .value(let secondExpression) = secondInitial.initialization else {
            Issue.record("Expected the dependent Int initializer")
            return
        }
        #expect(InitialIntFailureObservation.initialIntPredicate(
            .value(secondExpression), named: "second", layout: compiled.layout) != nil)
        _ = try compiled.render()

        let actualStep: _OrderedIntSourceComponent = .step(label: "switch", assignments: [
            (root: "first", value: .add(.variable("second"), .value(.int(1)))),
            (root: "second", value: .variable("first")),
        ])
        _ = try spec._checkingOrderedIntSource(algorithm: "algorithm", components: [actualStep]).compile()
        for assignments: [(root: String, value: StateExpr)] in [
            [("first", .variable("first")), ("second", .variable("first"))],
            [("second", .add(.variable("second"), .value(.int(1)))), ("second", .variable("first"))],
            [("second", .variable("first")), ("first", .add(.variable("second"), .value(.int(1))))],
        ] {
            #expect(throws: SourceParseDiagnostic.self) {
                _ = try spec._checkingOrderedIntSource(algorithm: "algorithm",
                    components: [.step(label: "switch", assignments: assignments)]).compile()
            }
        }

        let domainSpec = {
            return #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
                let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 1)),
                    second: .oneOf(If(OrderedTestFields.initial(\.first) == 0,
                        then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1))))
                let algorithm = Algorithm {
                    Do(OrderedAssignmentStep.`switch`) {
                        Assign(state.first, to: state.second + 1)
                        Assign(state.second, to: state.first)
                    }
                }
                algorithm
            }
        }()
        let domainCompilation = try domainSpec.compile()
        #expect(Set(domainCompilation.layout.variables.filter { $0.declaration.origin == .source }
            .map { $0.declaration.name }) == ["first", "second"])
        let fallibleDomainSpec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 1)),
                second: .oneOf(If(OrderedTestFields.initial(\.first) == 0,
                    then: SetExpr<Int>.literal(0),
                    else: SetExpr<Int>.literal(OrderedTestFields.initial(\.first) + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + OrderedTestFields.initial(\.first)))))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        let constantDomainSpec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 3)),
                second: .oneOf(If(OrderedTestFields.initial(\.first) == 0,
                    then: SetExpr<Int>.literal(0, 1 + 2, 10 - 3 - 2, 2 + 3 * 4),
                    else: If(OrderedTestFields.initial(\.first) == 1, then: SetExpr<Int>.literal((-3) / 2),
                        else: If(OrderedTestFields.initial(\.first) == 2, then: SetExpr<Int>.literal((-3) % 2),
                            else: SetExpr<Int>.literal(3 % (-2)))))))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        let formalArithmeticDomainSpec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
            let formalConstant: Expr<Int> = (-3) / 2
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 3)),
                second: .oneOf(If(OrderedTestFields.initial(\.first) == 0,
                    then: SetExpr<Int>.literal((OrderedTestFields.initial(\.first) + (-3)) / 2, (OrderedTestFields.initial(\.first) + (-3)) % 2,
                        (OrderedTestFields.initial(\.first) + (-3)) / ((-3) / 2)),
                    else: If(OrderedTestFields.initial(\.first) == 1, then: SetExpr<Int>.literal(formalConstant, Expr<Int>(-3) / 2),
                        else: If(OrderedTestFields.initial(\.first) == 2, then: SetExpr<Int>.literal(Expr<Int>(-3) % 2),
                            else: SetExpr<Int>.literal(Expr<Int>(3) % (-2)))))))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        let constantInitialSpec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 3)),
                second: .value(+(-(-(1 + 2)))))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        let boundaryInitialSpec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "OrderedAssignment") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 3)),
                second: .value(Int.min))
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        let domains: [(TLASpec, [[Int]], NativeMachineEvaluationError?, (prefix: String, initializer: String)?)] = [
            (boundaryInitialSpec, [[0, Int.min], [1, Int.min], [2, Int.min], [3, Int.min]], nil,
                ("", "initial: Int.min")),
            (domainSpec, [[0, 0], [1, 0], [1, 1]], nil, nil),
            (fallibleDomainSpec, [[0, 0]], .integerOverflow(.addition, operands: [1, Int.max]), nil),
            (constantDomainSpec, [[0, 0], [0, 3], [0, 5], [0, 14], [1, -1], [2, -1], [3, 1]], nil,
                ("", "initiallyIn: If(first == 0, then: SetExpr<Int>.literal(0, 1 + 2, 10 - 3 - 2, 2 + 3 * 4), "
                    + "else: If(first == 1, then: SetExpr<Int>.literal((-3) / 2), "
                    + "else: If(first == 2, then: SetExpr<Int>.literal((-3) % 2), else: SetExpr<Int>.literal(3 % (-2)))))")),
            (formalArithmeticDomainSpec, [[0, -2], [0, 1], [0, 3], [1, -2], [2, 1]], .negativeModuloDivisor(-2),
                ("let formalConstant: Expr<Int> = (-3) / 2",
                    "initiallyIn: If(first == 0, then: SetExpr<Int>.literal((first + (-3)) / 2, (first + (-3)) % 2, (first + (-3)) / ((-3) / 2)), "
                    + "else: If(first == 1, then: SetExpr<Int>.literal(formalConstant, Expr<Int>(-3) / 2), "
                    + "else: If(first == 2, then: SetExpr<Int>.literal(Expr<Int>(-3) % 2), else: SetExpr<Int>.literal(Expr<Int>(3) % (-2)))))")),
            (constantInitialSpec, [[0, 3], [1, 3], [2, 3], [3, 3]], nil, ("", "initial: +(-(-(1 + 2)))")),
        ]
        for (specification, expectedStates, expectedFailure, sourceDomain) in domains {
            let program: CompiledProgram
            do {
                program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            } catch {
                Issue.record("Accepted Int builder failed compilation for \(sourceDomain?.initializer ?? "existing domain"): \(error)")
                continue
            }
            let first = try #require(program.layout.variables.first { $0.declaration.name == "first" }).id
            let second = try #require(program.layout.variables.first { $0.declaration.name == "second" }).id
            let outcomes = try CompiledRuntime(program: program).initialOutcomes()
            let runtimeStates = Set(try outcomes.states.map {
                [try $0.value(for: first), try $0.value(for: second)]
            })
            #expect(runtimeStates == Set(expectedStates.map { $0.map(CompiledValue.integer) }))
            #expect(outcomes.firstFailure == expectedFailure)
            if expectedFailure != nil {
                #expect(outcomes.firstFailureInitializerOrdinal == second.ordinal)
            }
            if let sourceDomain {
                let initializer = sourceDomain.initializer
                let choice = initializer.hasPrefix("initiallyIn: ")
                let value = String(initializer.dropFirst(choice ? "initiallyIn: ".count : "initial: ".count))
                    .replacingOccurrences(of: "first", with: #"State.initial(\.first)"#)
                let source = """
                { (scope: SpecificationScope) in
                    \(sourceDomain.prefix)
                    let state = State.initially(in: scope, first: .oneOf(IntRange(0, through: 3)),
                        second: .\(choice ? "oneOf" : "value")(\(value)))
                    let algorithm = Algorithm {
                        Do(Action.copy) {
                            Assign(state.first, to: state.second + 1)
                            Assign(state.second, to: state.first)
                        }
                    }
                    algorithm
                }
                """
                let parsed = try orderedSource(source).parsed
                try #require(parsed.diagnostics.isEmpty)
                let parsedProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: parsed.compile()))
                let parsedFirst = try #require(parsedProgram.layout.variables.first { $0.declaration.name == "first" }).id
                let parsedSecond = try #require(parsedProgram.layout.variables.first { $0.declaration.name == "second" }).id
                let parsedOutcomes = try CompiledRuntime(program: parsedProgram).initialOutcomes()
                let parsedStates = Set(try parsedOutcomes.states.map {
                    [try $0.value(for: parsedFirst), try $0.value(for: parsedSecond)]
                })
                #expect(parsedStates == runtimeStates,
                    "Source/builder arithmetic states differ: \(sourceDomain.initializer)")
                #expect(parsedOutcomes.firstFailure == outcomes.firstFailure,
                    "Source/builder arithmetic failure differs: \(sourceDomain.initializer)")
                // Keep failed source agreement from hiding later source cases in output generation.
                guard parsedStates == runtimeStates,
                      parsedOutcomes.firstFailure == outcomes.firstFailure else { continue }
                _ = try parsedProgram.renderModule()
                var parsedEmitter = NativeSwiftEmitter(model: try MacroCompilation(
                    typeName: "OrderedAssignment", program: parsedProgram))
                _ = try parsedEmitter.machineMembers()
            }
            _ = try program.renderModule()
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(
                typeName: "OrderedAssignment", program: program))
            let members = try emitter.machineMembers()
            if sourceDomain?.initializer == "initial: Int.min" {
                let initial = try #require(members.first {
                    $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
                })
                try #require(initial.description.components(separatedBy: "SwiftTLA._nativeIntMinimum()").count == 2)
            }
        }
    }

    private func orderedSource(_ body: String, fields: [String] = ["first", "second"],
                               actionCases: String = "case copy, finish") throws
      -> (closure: ClosureExprSyntax, state: StructDeclSyntax, header: SpecTypeHeader, enums: [SourceEnum], parsed: TLASpec) {
        let source = """
        enum OrderedInt {
            struct State {
                \(fields.map { "var \($0): Int" }.joined(separator: "\n"))
            }
            enum Action: String, CaseIterable, Sendable { \(actionCases) }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) \(body)
            }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        let members = declaration.memberBlock.members
        let spec = try #require(try ModelSpecificationSyntax.find(in: members, defaultName: "OrderedInt"))
        let header = try #require(spec.header)
        let metadata = try SourceDeclarationTypes.metadata(in: members, actionNamespace: header.actions)
        let state = try #require(metadata.structs["State"])
        return (spec.closure, state, header, metadata.enums, try parsedAuthoredStateSpec(declaration))
    }

    @Test("An authored initializer rejects a builder with a different value")
    func orderedIntSpecRejectsChangedBuilderOutput() throws {
        let spec = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "ChangedBuilder") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .value(1),
                second: .value(OrderedTestFields.initial(\.first) + 2))
            Do(OrderedAssignmentStep.`switch`) { Assign(state.first, to: state.second) }
        }
        _ = try spec.compile()
        func IntRange(_ lower: Int, through upper: Int) -> Expr<Set<Int>> {
            SwiftTLA.IntRange(lower, through: upper + 1)
        }
        let changed = #spec(OrderedTestFields.self, actions: OrderedAssignmentStep.self, named: "ChangedDomain") { (scope: SpecificationScope) in
            let state = OrderedTestFields.initially(in: scope, first: .oneOf(IntRange(0, through: 1)),
                second: .value(OrderedTestFields.initial(\.first) + 2))
            Do(OrderedAssignmentStep.`switch`) { Assign(state.first, to: state.second) }
        }
        try #require(changed.diagnostics.contains { $0.actual == "the runtime builder returned different field initialization" })
        #expect(throws: SourceParseDiagnostic.self) { _ = try changed.compile() }
    }

    @Test("The #spec rewrite preserves every ordered Int initializer and step")
    func orderedIntSpecRewriteRejectsDrift() throws {
        let source = sequentialSource
        let expanded = source.replacingOccurrences(of: "Algorithm {", with: "Algorithm(_name: \"algorithm\") {")
        let mutations = [
            expanded.replacingOccurrences(of: "_name: \"algorithm\"", with: "_name: \"other\""),
            expanded.replacingOccurrences(of: "first: .value(1)", with: "first: .value(0)"),
            expanded.replacingOccurrences(of: "state.second + 1", with: "state.first + 1"),
            expanded.replacingOccurrences(of: "Assign(state.second, to: state.first)",
                with: "Assign(state.first, to: state.second)"),
            expanded.replacingOccurrences(of: "\n    algorithm\n", with: "\n    other\n"),
        ]
        for escaped in ["", "Algorithm", "Do", "Assign"] {
            func spelling(_ text: String) -> String {
                guard !escaped.isEmpty else { return text }
                return text.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
                    .replacingOccurrences(of: "\(escaped) {", with: "`\(escaped)` {")
            }
            let authored = try orderedSource(spelling(source))
            let output = try parseSpecTestClosure(spelling(expanded))
            try OrderedIntSourceSyntaxCheck.verifyRewrite(authored.closure, rewritten: output, header: authored.header)
            for (index, changed) in mutations.enumerated() {
                let candidate = try parseSpecTestClosure(spelling(changed))
                try #require(!candidate.description.utf8.elementsEqual(output.description.utf8))
                #expect(throws: CompilationDiagnostic.self,
                    "mutation \(index + 1), escaped identifier: \(escaped)") {
                    try OrderedIntSourceSyntaxCheck.verifyRewrite(authored.closure,
                        rewritten: candidate, header: authored.header)
                }
            }
        }

        let header = try orderedSource(source).header
        let distinct = source.replacingOccurrences(of: "first", with: "K")
            .replacingOccurrences(of: "second", with: "K")
        let distinctOutput = distinct.replacingOccurrences(of: "Algorithm {", with: "Algorithm(_name: \"algorithm\") {")
        let distinctOriginal = try parseSpecTestClosure(distinct)
        let distinctRewrite = try parseSpecTestClosure(distinctOutput)
        try #require(!distinctOriginal.hasError && !distinctRewrite.hasError)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(distinctOriginal, rewritten: distinctRewrite, header: header)
        let swapped = distinctOutput.replacingOccurrences(of: "to: state.K + 1", with: "to: state.K + 1")
        try #require(!swapped.utf8.elementsEqual(distinctOutput.utf8))
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verifyRewrite(distinctOriginal,
                rewritten: try parseSpecTestClosure(swapped), header: header)
        }

        let namedSource = source.replacingOccurrences(of: "algorithm", with: "K")
        let namedOutput = expanded.replacingOccurrences(of: "algorithm", with: "K")
        let named = try orderedSource(namedSource)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(named.closure,
            rewritten: try parseSpecTestClosure(namedOutput), header: named.header)
        for (from, to) in [("_name: \"K\"", "_name: \"K\""), ("let K =", "let K =")] {
            let changed = namedOutput.replacingOccurrences(of: from, with: to)
            try #require(!changed.utf8.elementsEqual(namedOutput.utf8))
            #expect(throws: CompilationDiagnostic.self) {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(named.closure,
                    rewritten: try parseSpecTestClosure(changed), header: named.header)
            }
        }

        let signedSource = source.replacingOccurrences(of: ".value(1)", with: ".value(-1)")
        let signedOutput = expanded.replacingOccurrences(of: ".value(1)", with: ".value(-1)")
        let signed = try orderedSource(signedSource)
        let valid = try parseSpecTestClosure(signedOutput)
        let recovered = try parseSpecTestClosure(signedOutput.replacingOccurrences(of: ".value(-1)", with: ".value(- 1)"))
        try #require(!valid.hasError && recovered.hasError)
        let accurate = valid.tokens(viewMode: .sourceAccurate)
        let recoveredTokens = recovered.tokens(viewMode: .sourceAccurate)
        #expect(accurate.map(\.text) == recoveredTokens.map(\.text))
        #expect(accurate.map(\.tokenKind) != recoveredTokens.map(\.tokenKind))
        try OrderedIntSourceSyntaxCheck.verifyRewrite(signed.closure, rewritten: valid, header: signed.header)
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verifyRewrite(signed.closure, rewritten: recovered, header: signed.header)
        }

        let domainSource = source
            .replacingOccurrences(of: "first: .value(1)", with: "first: .oneOf(IntRange(0, through: 1))")
            .replacingOccurrences(of: "second: .value(State.initial(\\.first) + 2)",
                with: "second: .oneOf(If(State.initial(\\.first) == 0, then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1)))")
        let domain = try orderedSource(domainSource)
        let domainOutput = domainSource.replacingOccurrences(of: "Algorithm {", with: "Algorithm(_name: \"algorithm\") {")
        try OrderedIntSourceSyntaxCheck.verifyRewrite(domain.closure,
            rewritten: try parseSpecTestClosure(domainOutput), header: domain.header)
        for (from, to) in [
            ("through: 1", "through: 2"),
            ("== 0", "!= 0"),
            ("If(State.initial(\\.first) == 0", "If(0 == 0"),
            ("literal(0, 1)", "literal(0, 2)"),
        ] {
            let changed = domainOutput.replacingOccurrences(of: from, with: to)
            try #require(changed != domainOutput)
            #expect(throws: CompilationDiagnostic.self) {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(domain.closure,
                    rewritten: try parseSpecTestClosure(changed), header: domain.header)
            }
        }

        let first = "State.initial(\\.first) + 9_223_372_036_854_775_807"
        let second = "9_223_372_036_854_775_807 + State.initial(\\.first)"
        let fallibleSource = domainSource.replacingOccurrences(of: "literal(0, 1)", with: "literal(\(first), \(second))")
        let fallible = try orderedSource(fallibleSource)
        let fallibleOutput = fallibleSource.replacingOccurrences(of: "Algorithm {", with: "Algorithm(_name: \"algorithm\") {")
        try OrderedIntSourceSyntaxCheck.verifyRewrite(fallible.closure,
            rewritten: try parseSpecTestClosure(fallibleOutput), header: fallible.header)
        for changed in [
            fallibleOutput.replacingOccurrences(of: first, with: "State.initial(\\.first) + 0"),
            fallibleOutput.replacingOccurrences(of: "literal(\(first), \(second))", with: "literal(\(second), \(first))"),
        ] {
            try #require(changed != fallibleOutput)
            #expect(throws: CompilationDiagnostic.self) {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(fallible.closure,
                    rewritten: try parseSpecTestClosure(changed), header: fallible.header)
            }
        }
    }

    private var sequentialSource: String {
        """
        { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                first: .value(1), second: .value(State.initial(\\.first) + 2))
            let algorithm = Algorithm {
                Do(Action.copy) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
                Do(Action.finish) {
                    Assign(state.first, to: 0)
                }
            }
            algorithm
        }
        """
    }

    @Test("Authored sequential Int syntax agrees with its parsed initial values and ordered steps")
    func authoredSequentialIntSyntaxRejectsDrift() throws {
        let source = sequentialSource
        let original = try orderedSource(source)
        try #require(original.parsed.diagnostics.isEmpty)
        try OrderedIntSourceSyntaxCheck.verify(original.closure, parsed: original.parsed, enums: original.enums,
            authoredState: original.state, header: original.header)
        _ = try original.parsed.compile()
        for secondName in ["second", "pc_1"] {
            let controlCollisionSource = source
                .replacingOccurrences(of: "first", with: "pc")
                .replacingOccurrences(of: "second", with: secondName)
            for overflow in [false, true] {
                let authored = overflow ? controlCollisionSource.replacingOccurrences(
                    of: " + 2", with: " + \(Int.max)") : controlCollisionSource
                let collision = try orderedSource(authored, fields: ["pc", secondName])
                let parsedControl = collision.parsed
                try #require(parsedControl.diagnostics.isEmpty)
                try OrderedIntSourceSyntaxCheck.verify(collision.closure, parsed: parsedControl, enums: collision.enums,
                    authoredState: collision.state, header: collision.header)
                let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: parsedControl.compile()))
                let userPC = try #require(program.layout.variables.first {
                    $0.declaration.origin == .source && $0.declaration.name == "pc"
                })
                let hiddenPC = try #require(program.layout.programCounterID())
                let hidden = try #require(program.layout.variables.first { $0.id == hiddenPC })
                #expect(hiddenPC != userPC.id)
                #expect(hidden.declaration.name == (secondName == "pc_1" ? "pc_2" : "pc_1"))
                let outcomes = try CompiledRuntime(program: program).initialOutcomes()
                if overflow {
                    #expect(outcomes.states.isEmpty)
                    try #require(outcomes.failures.count == 1)
                    let failure = try #require(outcomes.failures.first)
                    #expect(failure.site == .initializer(1))
                    #expect(failure.failure == .integerOverflow(.addition, operands: [1, Int.max]))
                    #expect(try failure.formalBindingsBeforeFailure() == TLAStateProjection(validating: [
                        .init(token: try #require(TLAStateProjection.Token(validating: userPC.formalName)), value: .int(1))
                    ]))
                } else {
                    #expect(outcomes.failures.isEmpty)
                    try #require(outcomes.states.count == 1)
                    #expect(try outcomes.states[0].value(for: userPC.id) == .integer(1))
                    let second = try #require(program.layout.variables.first {
                        $0.declaration.origin == .source && $0.declaration.name == secondName
                    })
                    #expect(try outcomes.states[0].value(for: second.id) == .integer(3))
                    #expect(try outcomes.states[0].value(for: hiddenPC).rendered(using: program.layout) == .string("copy"))
                }
                _ = try program.renderModule()
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
                _ = try emitter.machineMembers()
            }
        }
        for (label, literal) in [
            ("K", "\"K\""),
            ("__SwiftTLA_UTF8_V1__C3A9", #""__SwiftTLA_UTF8_V1__5F5F5377696674544C415F555446385F56315F5F43334139""#),
        ] {
            try #require(isPlusCalDeclarationName(label))
            let cases = "case copy = \"\(label)\"; case finish"
            let labeled = try orderedSource(source, actionCases: cases)
            try #require(labeled.parsed.diagnostics.isEmpty)
            try OrderedIntSourceSyntaxCheck.verify(labeled.closure, parsed: labeled.parsed, enums: labeled.enums,
                authoredState: labeled.state, header: labeled.header)
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: labeled.parsed.compile()))
            let output = try program.renderModule().renderedModuleSource
            #expect(output.contains("pc = \(literal)"))
            if label == "K" {
                let failingSource = source.replacingOccurrences(of: " + 2", with: " + \(Int.max)")
                let failing = try orderedSource(failingSource, actionCases: cases)
                try #require(failing.parsed.diagnostics.isEmpty)
                let failingProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: failing.parsed.compile()))
                let outcome = try CompiledRuntime(program: failingProgram).initialOutcomes()
                #expect(outcome.states.isEmpty)
                #expect(outcome.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: failingProgram))
                let initial = try #require(try emitter.machineMembers().first {
                    $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
                })
                let initialLocation = try #require(failingProgram.layout.controlLocations.first { $0.sourceName == label })
                try #require(initial.description.contains("_ControlLocation.location\(initialLocation.id.ordinal)"))
                #expect(try CompiledRuntime(program: program).initialOutcomes().states.count == 1)
            }
        }
        let addStep = source.replacingOccurrences(of: "Do(Action.finish) {", with: """
            Do(Action.copy) { Assign(state.first, to: 5) }
            Do(Action.finish) {
            """)
        let reversed = source
            .replacingOccurrences(of: "Assign(state.first, to: state.second + 1)", with: "__FIRST__")
            .replacingOccurrences(of: "Assign(state.second, to: state.first)",
                with: "Assign(state.first, to: state.second + 1)")
            .replacingOccurrences(of: "__FIRST__", with: "Assign(state.second, to: state.first)")
        let changedSteps = [
            source.replacingOccurrences(of: ".value(1)", with: ".value(3)"),
            source.replacingOccurrences(of: " + 2", with: " + 3"),
            source.replacingOccurrences(of: "Do(Action.copy)", with: "Do(Action.finish)"),
            source.replacingOccurrences(of: "state.second + 1", with: "state.first + 1"),
            source.replacingOccurrences(of: "Assign(state.second, to: state.first)",
                with: "Assign(state.first, to: state.second)"),
            reversed,
            addStep,
        ]
        for escaped in ["", "Algorithm", "Do", "Assign"] {
            func spelling(_ text: String) -> String {
                guard !escaped.isEmpty else { return text }
                return text.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
                    .replacingOccurrences(of: "\(escaped) {", with: "`\(escaped)` {")
            }
            let authored = try orderedSource(spelling(source))
            try #require(authored.parsed.diagnostics.isEmpty)
            _ = try authored.parsed.compile()
            try OrderedIntSourceSyntaxCheck.verify(authored.closure, parsed: authored.parsed, enums: authored.enums,
                authoredState: authored.state, header: authored.header)
            for (index, changed) in changedSteps.enumerated() {
                let candidate = try parseSpecTestClosure(spelling(changed))
                try #require(!candidate.description.utf8.elementsEqual(authored.closure.description.utf8))
                #expect(throws: CompilationDiagnostic.self,
                    "mutation \(index + 1), escaped identifier: \(escaped)") {
                    try OrderedIntSourceSyntaxCheck.verify(candidate, parsed: authored.parsed, enums: authored.enums,
                        authoredState: authored.state, header: authored.header)
                }
            }
        }
    }

    private func initializerSource(_ first: String, _ second: String, third: String? = nil) -> String {
        """
        { (scope: SpecificationScope) in
            let state = State.initially(in: scope, first: \(first), second: \(second)\(third.map { ", third: " + $0 } ?? ""))
            let algorithm = Algorithm {
                Do(Action.copy) {
                    Assign(state.first, to: state.second + 1)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
        """
    }

    private func verifyInitializerSource(_ body: String, fields: [String] = ["first", "second"],
                                         against altered: String? = nil) throws -> CompiledProgram {
        let input = try orderedSource(body, fields: fields)
        let parsed = try altered.map { try orderedSource($0, fields: fields).parsed } ?? input.parsed
        try #require(parsed.diagnostics.isEmpty)
        try OrderedIntSourceSyntaxCheck.verify(input.closure, parsed: parsed, enums: input.enums,
                                               authoredState: input.state, header: input.header)
        return try CompiledProgram(inputs: SourceTypeResolver().resolve(in: parsed.compile()))
    }

    @Test("Authored Int domains preserve their choices and failures")
    func authoredIntDomainOutcomes() throws {
        let read = #"State.initial(\.first)"#
        let choice = "If(\(read) == 0, then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1))"
        let source = initializerSource(".oneOf(IntRange(0, through: 1))", ".oneOf(\(choice))")
        let program = try verifyInitializerSource(source)
        #expect(try CompiledRuntime(program: program).initialOutcomes().states.count == 3)
        _ = try program.renderModule()
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
        _ = try emitter.machineMembers()
        for (old, new) in [
            ("through: 1", "through: 2"), (" == 0", " != 0"), (read + " == 0", "0 == 0"),
            ("then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1)",
             "then: SetExpr<Int>.literal(0, 1), else: SetExpr<Int>.literal(0)"),
            ("literal(0, 1)", "literal(0, 2)"), ("literal(0, 1)", "literal(0)"),
            (choice, "SetExpr<Int>.literal(0, 1)"),
        ] {
            let mutant = source.replacingOccurrences(of: old, with: new)
            try #require(mutant != source)
            #expect(throws: CompilationDiagnostic.self) { try verifyInitializerSource(source, against: mutant) }
        }
        let left = "\(read) + Int.max"
        let right = "Int.max + \(read)"
        let fallible = source.replacingOccurrences(of: "literal(0, 1)", with: "literal(\(left), \(right))")
        let runtime = CompiledRuntime(program: try verifyInitializerSource(fallible))
        let outcomes = try runtime.initialOutcomes()
        #expect(outcomes.states.count == 1)
        #expect(outcomes.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
        for mutation in ["\(read) + 0, \(right)", "\(right), \(left)"] {
            let changed = fallible.replacingOccurrences(of: "\(left), \(right)", with: mutation)
            let altered = CompiledRuntime(program: try verifyInitializerSource(changed))
            #expect(try altered.initialOutcomes().firstFailure == .integerOverflow(.addition, operands: [Int.max, 1]))
            #expect(throws: CompilationDiagnostic.self) { try verifyInitializerSource(fallible, against: changed) }
        }
    }

    @Test("Authored Int literals preserve their values across radices")
    func authoredRadixInitializers() throws {
        for value in [-2_000_000_000, -2_000_000_001, 1_000_000_000_000_000_000, 1_000_000_000_000_000_001,
                      1_000_000_000_999_999_999, 1_000_000_001_000_000_000,
                      -1_000_000_000_000_000_000, -1_000_000_000_000_000_001] {
            let program = try verifyInitializerSource(initializerSource(".value(1)", ".value(State.initial(\\.first) + \(value))"))
            _ = try program.renderModule()
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
            _ = try emitter.machineMembers()
        }
        for spelling in ["0x1", "0b1", "0o1", "1_000", "-0x8000000000000000"] {
            let second = #".value(State.initial(\.first) + 2)"#
            let source = initializerSource(".value(\(spelling))", second)
            _ = try verifyInitializerSource(source)
            #expect(throws: CompilationDiagnostic.self) {
                try verifyInitializerSource(source, against: initializerSource(".value(3)", second))
            }
        }
    }

    @Test("Root Int initializers preserve prior bindings on failure")
    func rootIntInitializerObservations() throws {
        let fields = ["first", "second", "third"]
        let cases: [(String, Int, Int?)] = [
            ("7", 7, nil), ("3 + 4", 7, nil), ("+(-(-(3 + 4)))", 7, nil),
            ("Int.max", Int.max, 2), ("Int.max + -1", Int.max - 1, nil), ("+Int.max", Int.max, 2),
            ("Expr(7)", 7, nil), ("Expr(3 + 4)", 7, nil), ("Expr(Int.max + -1)", Int.max - 1, nil),
            ("Expr(1) + (Expr(2) + 4)", 7, nil), ("Expr(Int.max) + 1", 0, 0),
            ("Expr(Int.max) + 1 + (Expr(Int.min) + -1)", 0, 0),
        ]
        for (first, initial, failureSite) in cases {
            let second = #".value(State.initial(\.first))"#
            let third = #".value(State.initial(\.second) + 1)"#
            let source = initializerSource(".value(\(first))", second, third: third)
            let program = try verifyInitializerSource(source, fields: fields)
            let outcomes = try CompiledRuntime(program: program).initialOutcomes()
            if let failureSite {
                #expect(outcomes.states.isEmpty)
                try #require(outcomes.failures.count == 1)
                let failure = try #require(outcomes.failures.first)
                #expect(failure.site == .initializer(failureSite))
                #expect(failure.failure == .integerOverflow(.addition, operands: [Int.max, 1]))
                let prefix = failureSite == 2 ? Array(fields.prefix(2)) : []
                let preceding = try TLAStateProjection(validating: prefix.map {
                    .init(token: try #require(TLAStateProjection.Token(validating: $0)), value: .int(Int.max))
                })
                #expect(try failure.formalBindingsBeforeFailure() == preceding)
            } else {
                try #require(outcomes.states.count == 1)
                let values = try program.layout.variables.filter { $0.declaration.origin == .source }.map {
                    try outcomes.states[0].value(for: $0.id)
                }
                #expect(values == [.integer(initial), .integer(initial), .integer(initial + 1)])
            }
            _ = try program.renderModule()
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
            _ = try emitter.machineMembers()
            for mutant in [
                initializerSource(".value(8)", second, third: third),
                initializerSource(".value(\(first))", #".value(State.initial(\.first) + 1)"#, third: third),
                initializerSource(".value(\(first))", second, third: #".value(1 + State.initial(\.second))"#),
            ] {
                #expect(throws: CompilationDiagnostic.self) { try verifyInitializerSource(source, fields: fields, against: mutant) }
            }
        }
    }

    private enum Symbol: Equatable {
        case initial(String)
        case literal(TLAValue)
    }

    private enum InvalidShape: Error {
        case source
        case lowered
        case rendered
    }

    private func value(
        _ expression: StateExpr, state: [String: Symbol], bindings: [String: Symbol] = [:]
    ) throws -> Symbol {
        switch expression {
        case .variable(let name):
            if let bound = bindings[name] { return bound }
            guard let current = state[name] else { throw InvalidShape.source }
            return current
        case .value(let literal): return .literal(literal)
        default: throw InvalidShape.source
        }
    }

    private func initial(_ roots: [String]) -> [String: Symbol] {
        Dictionary(uniqueKeysWithValues: roots.map { ($0, .initial($0)) })
    }

    private func sourceResult(
        _ statements: [AlgorithmStatementModel], roots: [String]
    ) throws -> [String: Symbol] {
        var state = initial(roots)
        for statement in statements {
            guard case .set(let target, let expression) = statement,
                  case .root(let root) = target, state[root] != nil else { throw InvalidShape.source }
            state[root] = try value(expression, state: state)
        }
        return state
    }

    private func loweredResult(_ action: ActionExpr, roots: [String]) throws -> [String: Symbol] {
        let original = initial(roots)
        var writes: [String: Symbol] = [:]
        func visit(_ action: ActionExpr, bindings: [String: Symbol]) throws {
            switch action {
            case .define(let name, let expression, let body):
                guard bindings[name] == nil, original[name] == nil else { throw InvalidShape.lowered }
                var nested = bindings
                nested[name] = try value(expression, state: original, bindings: bindings)
                try visit(body, bindings: nested)
            case .and(let left, let right):
                try visit(left, bindings: bindings)
                try visit(right, bindings: bindings)
            case .guard_(.value(.bool(true))): break
            case .assign(.named(let root), let expression):
                guard original[root] != nil, writes[root] == nil else { throw InvalidShape.lowered }
                writes[root] = try value(expression, state: original, bindings: bindings)
            case .unchanged(.named(let root)):
                guard let previous = original[root], writes[root] == nil else { throw InvalidShape.lowered }
                writes[root] = previous
            default: throw InvalidShape.lowered
            }
        }
        try visit(action, bindings: [:])
        guard writes.count == original.count else { throw InvalidShape.lowered }
        return writes
    }

    private func lower(_ statements: [AlgorithmStatementModel], roots: [String]) throws -> ActionExpr {
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: statements))
        let action = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(roots)).action
        return ActionNormalization.complete(action, variables: roots.map { NamedVar(name: $0, initial: .int(0)) })
    }

    private func compiledResult(
        _ action: CompiledActionExpr, program: CompiledProgram
    ) throws -> [String: Symbol] {
        let names = Dictionary(uniqueKeysWithValues: program.layout.variables.map { ($0.id, $0.declaration.name) })
        let original = initial(program.layout.variables.map(\.declaration.name))
        var writes: [String: Symbol] = [:]
        func value(_ expression: CompiledExpression, bindings: [BinderID: Symbol]) throws -> Symbol {
            guard expression.children.isEmpty else { throw InvalidShape.lowered }
            switch expression.operation {
            case .stateVariable(let id):
                guard let name = names[id], let current = original[name] else { throw InvalidShape.lowered }
                return current
            case .boundValue(let id):
                guard let bound = bindings[id] else { throw InvalidShape.lowered }
                return bound
            case .value(.integer(let number)): return .literal(.int(number))
            case .value(.boolean(let boolean)): return .literal(.bool(boolean))
            default: throw InvalidShape.lowered
            }
        }
        func visit(_ action: CompiledActionExpr, bindings: [BinderID: Symbol]) throws {
            switch action {
            case .define(let id, let expression, let body):
                guard bindings[id] == nil else { throw InvalidShape.lowered }
                var nested = bindings
                nested[id] = try value(expression, bindings: bindings)
                try visit(body, bindings: nested)
            case .and(let left, let right):
                try visit(left, bindings: bindings)
                try visit(right, bindings: bindings)
            case .guard_(let predicate):
                guard try value(predicate, bindings: bindings) == .literal(.bool(true)) else {
                    throw InvalidShape.lowered
                }
            case .assign(let id, let expression):
                guard let name = names[id], writes[name] == nil else { throw InvalidShape.lowered }
                writes[name] = try value(expression, bindings: bindings)
            case .unchanged(let id):
                guard let name = names[id], let previous = original[name], writes[name] == nil else {
                    throw InvalidShape.lowered
                }
                writes[name] = previous
            default: throw InvalidShape.lowered
            }
        }
        try visit(action, bindings: [:])
        guard writes.count == original.count else { throw InvalidShape.lowered }
        return writes
    }

    private func renderedResult(_ declaration: String, roots: [String]) throws -> [String: Symbol] {
        let pattern = try NSRegularExpression(pattern: #"\s+|==|/\\|[()]|=|[A-Za-z_][A-Za-z0-9_]*'?|-?[0-9]+"#)
        let text = declaration as NSString
        var tokens: [String] = []
        var offset = 0
        while offset < text.length {
            guard let match = pattern.firstMatch(in: declaration, range: NSRange(location: offset, length: text.length - offset)),
                  match.range.location == offset else { throw InvalidShape.rendered }
            let token = text.substring(with: match.range)
            if !token.first!.isWhitespace { tokens.append(token) }
            offset = match.range.upperBound
        }

        let original = initial(roots)
        var position = 0
        func take(_ expected: String) throws {
            guard tokens.indices.contains(position), tokens[position] == expected else { throw InvalidShape.rendered }
            position += 1
        }
        func atom(_ bindings: [String: Symbol]) throws -> Symbol {
            guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
            let token = tokens[position]
            position += 1
            if let number = Int(token) { return .literal(.int(number)) }
            if token == "TRUE" { return .literal(.bool(true)) }
            if token == "FALSE" { return .literal(.bool(false)) }
            if let bound = bindings[token] { return bound }
            guard let value = original[token] else { throw InvalidShape.rendered }
            return value
        }
        func action(_ bindings: [String: Symbol]) throws -> [String: Symbol] {
            if tokens.indices.contains(position), tokens[position] == "(" {
                try take("(")
                if tokens.indices.contains(position), tokens[position] == "LET" {
                    try take("LET")
                    guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
                    let name = tokens[position]
                    position += 1
                    guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                          original[name] == nil, bindings[name] == nil else { throw InvalidShape.rendered }
                    try take("==")
                    let value = try atom(bindings)
                    try take("IN")
                    var nested = bindings
                    nested[name] = value
                    let writes = try action(nested)
                    try take(")")
                    return writes
                }
                let left = try action(bindings)
                try take("/\\")
                let right = try action(bindings)
                try take(")")
                return try left.merging(right) { _, _ in throw InvalidShape.rendered }
            }
            guard tokens.indices.contains(position) else { throw InvalidShape.rendered }
            if tokens[position] == "TRUE" {
                position += 1
                return [:]
            }
            if tokens[position] == "UNCHANGED" {
                position += 1
                guard tokens.indices.contains(position), let previous = original[tokens[position]] else {
                    throw InvalidShape.rendered
                }
                let root = tokens[position]
                position += 1
                return [root: previous]
            }
            let target = tokens[position]
            position += 1
            guard target.hasSuffix("'"), original[String(target.dropLast())] != nil else {
                throw InvalidShape.rendered
            }
            try take("=")
            return [String(target.dropLast()): try atom(bindings)]
        }
        let writes = try action([:])
        guard position == tokens.count, writes.count == original.count else { throw InvalidShape.rendered }
        return writes
    }

    @Test("Straight-line copy and literal assignments read the preceding complete state")
    func straightLineAssignmentsPreserveOrderedState() throws {
        let roots = ["x", "y", "z"]
        let statements: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .variable("y")),
            .set(target: .root("y"), value: .variable("x")),
            .set(target: .root("x"), value: .value(.int(3))),
            .set(target: .root("z"), value: .variable("x")),
        ]
        for prefix in 0...statements.count {
            let source = Array(statements.prefix(prefix))
            let expected = try sourceResult(source, roots: roots)
            #expect(try loweredResult(lower(source, roots: roots), roots: roots) == expected)

            var specification = TLASpec(name: "OrderedAssignmentPrefix", variables: roots.map {
                NamedVar(name: $0, initial: .int(0))
            }, actions: [], invariants: [])
            specification.sourceAtomicSteps = [AtomicStep(model: .init(
                label: .init(name: "advance"), statements: source))]
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            let compiled = try #require(program.behavior.actions.first)
            #expect(try compiledResult(compiled.body, program: program) == expected)
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(
                typeName: "OrderedAssignmentPrefix", program: program))
            _ = try emitter.machineMembers()

            let module = try program.renderModule().renderedModuleSource
            let header = "advance == "
            let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
            let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
            #expect(try renderedResult(String(declaration), roots: roots) == expected)
        }
    }

    @Test("Boolean literals and copies keep their complete TLA+ assignment meaning")
    func booleanAssignmentsPreserveOrderedState() throws {
        let roots = ["flag", "copy"]
        let statements: [AlgorithmStatementModel] = [
            .set(target: .root("flag"), value: .value(.bool(true))),
            .set(target: .root("copy"), value: .variable("flag")),
        ]
        var specification = TLASpec(name: "OrderedBooleanAssignments", variables: roots.map {
            NamedVar(name: $0, initial: .bool(false))
        }, actions: [], invariants: [])
        specification.sourceAtomicSteps = [AtomicStep(model: .init(
            label: .init(name: "advance"), statements: statements))]
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let module = try program.renderModule().renderedModuleSource
        let header = "advance == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(try renderedResult(String(declaration), roots: roots)
            == sourceResult(statements, roots: roots))
    }

    @Test("A standalone write keeps untouched roots and unused action parameters out of its capture names")
    func independentCapturesAvoidEntryDeclarations() throws {
        var specification = try syntaxSource(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        specification.variables.append(NamedVar(name: "__atomic_0", initial: .int(7)))
        let step = try #require(specification.sourceAtomicSteps.first)
        specification.sourceAtomicSteps[0] = AtomicStep(model: step.model,
            bindings: [ActionBinding(name: "__atomic_1", values: [.int(3)])])
        let lowered = try #require(specification.loweredSourceModel().actions.first)
        guard case .define(let first, _, .define(let second, .variable(let read), _)) = lowered.body else {
            throw InvalidShape.lowered
        }
        let captures: Set = [first, second]
        #expect(captures.count == 2 && captures.isDisjoint(with: ["__atomic_0", "__atomic_1"]))
        #expect(read == first)
        _ = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
    }

    @Test("A control-free #spec loop preserves ordered source writes through both emitters")
    func authoredLoopPreservesOrderedWrites() throws {
        let specification = try syntaxSource(OrderedAlgorithmCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let sourceStep = try #require(specification.sourceAlgorithms.first?.model.sequentialSteps.first)
        let roots = ["first", "second"]
        let expected = try sourceResult(sourceStep.statements, roots: roots)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        #expect(try compiledResult(action.body, program: program) == expected)

        let module = try program.renderModule().renderedModuleSource
        let header = "copy == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(try renderedResult(String(declaration), roots: roots) == expected)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "OrderedAlgorithmCopyProofModel", program: program))
        _ = try emitter.machineMembers()

        let machine = try OrderedAlgorithmCopyProofModel.Machine.makeMachine()
        #expect(machine.state.first == 1 && machine.state.second == 2)
        let successors = try machine.successors(for: .copy)
        #expect(successors.count == 1)
        #expect(successors.first?.state.first == 2)
        #expect(successors.first?.state.second == 2)
    }

    @Test("A sequential Do step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let specification = try syntaxSource(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let lowered = try specification.loweredSourceModel()
        #expect(lowered.orderedIntActionNames == Set(["copy", "finish",
            CompilerControlSymbol.terminatingAction.rawValue]))
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        #expect(program.requiresOrderedIntOutput(action.id))

        let machine = try SequentialCopyProofModel.Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .string("copy"))
        let successors = try machine.successors(for: .copy)
        let successor = try #require(successors.count == 1 ? successors.first : nil)
        #expect(successor.state.first == 2 && successor.state.second == 2)
        #expect(try successor.formalProjection(of: successor.snapshot).value(for: pc)
            == .string("finish"))

        var wrongSharedInitial = specification
        let first = try #require(wrongSharedInitial.variables.firstIndex { $0.name == "first" })
        wrongSharedInitial.variables[first] = NamedVar(name: "first", initial: .int(9))
        let checked = wrongSharedInitial._checkingOrderedIntInitializers(
            [.variable(root: "first", initialization: .expression(.value(.int(1))))], fieldTypes: [Int.self])
        #expect(throws: SourceParseDiagnostic.self) { try checked.compile() }
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {

        let initial = try SequentialDependentIntInitialProofModel.Machine.makeMachine()
        let successors = try initial.successors()
        try #require(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.machine.state.first == 5)
        #expect(successor.machine.state.second == 4)
    }

    @Test("Generated ordered Int validation retains initial failures and selected checks")
    func orderedIntValidationKeepsInitialOutcomes() throws {
        typealias State = OrderedBlockedModel.State
        let specification = #spec(State.self, actions: OrderedAssignmentStep.self, named: "OrderedIntValidationOutput") { state in
            let algorithm = Algorithm {
                Do(OrderedAssignmentStep.`switch`) { Assign(state.value, to: state.value + 1) }
            }
            algorithm
            let selected = Invariant { true }
            let omitted = Invariant { false }
            let validation = Validation(label: "Check") {}
                .checking(only: [selected]).checkingDeadlock(false)
            validation
            let all = Validation(label: "All") {}.expect(omitted, .violated)
            all
            let none = Validation(label: "None") {}.checking(only: []).checkingDeadlock(false)
            none
        }
        let rendered = try specification.compile().render()
        let cfg = rendered.tlaBundle.cfg
        #expect(cfg.contains("INVARIANT selected\n"))
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))

        let selectedOutput = try rendered.selectingChecks(
            ModelChecks<String>(properties: ["selected"], checkDeadlock: false),
            formalPropertyNames: ["selected": "selected"])
        #expect(selectedOutput.invariantNames == ["selected"])
        #expect(selectedOutput.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        #expect(!selectedOutput.checksDeadlock)
        let emptyOutput = try rendered.selectingChecks(
            ModelChecks<String>(properties: [], checkDeadlock: false), formalPropertyNames: [:])
        #expect(emptyOutput.invariantNames.isEmpty)
        #expect(emptyOutput.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        #expect(!emptyOutput.checksDeadlock)
        let selectedCFG = selectedOutput.tlaBundle.cfg
        #expect(selectedCFG.contains("INVARIANT selected\n"))
        #expect(selectedCFG.contains("CHECK_DEADLOCK FALSE\n"))
    }

    @Test("Bound action values retain ordered reads through source lowering")
    func boundValueFeedsLaterAssignment() throws {
        let variables = [NamedVar(name: "value", initial: .int(0)),
                         NamedVar(name: "copied", initial: .int(0))]
        let step = AtomicStep(model: .init(label: .init(name: "select"), statements: [
            .set(target: .root("value"), value: .variable("member")),
            .set(target: .root("copied"), value: .variable("value")),
        ]), bindings: [ActionBinding(name: "member", values: [.int(1), .int(2)])])
        var specification = TLASpec(name: "BoundOrderedAssignments", variables: variables,
            actions: [], invariants: [])
        specification.sourceAtomicSteps = [step]
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let untypedAction = try #require(inputs.semantics.behavior.actions.first)
        let compiledAction = try #require(program.behavior.actions.first)
        #expect(untypedAction.id == compiledAction.id)
        let untypedBinding = try #require(untypedAction.bindings.first)
        #expect(untypedBinding.literalMembers?.count == 2,
            "Original binding domain: \(untypedBinding.domain.diagnosticName)")
        #expect(compiledAction.bindings.first?.domain.children.count == 2)
        for members in [[2, 10], [-2, -1], [Int.min, 0], [Int.max, 0],
                        [-2_000_000_000, 0], [1_000_000_000_000_000_000, 0]] {
            var varied = specification
            varied.sourceAtomicSteps = [AtomicStep(model: step.model,
                bindings: [ActionBinding(name: "member", values: members.map(TLAValue.int))])]
            let variedProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: varied.compile()))
            try #require(variedProgram.behavior.actions.first?.bindings.first?.literalMembers?.count == 2)
            let runtime = CompiledRuntime(program: variedProgram)
            let initial = try #require(try runtime.initialStates().first)
            let successors = try runtime.successors(from: initial)
            #expect(Set(successors.map(\.arguments)) == Set(members.map { [CompiledValue.integer($0)] }))
            for successor in successors {
                let member = try #require(successor.arguments.first)
                for variable in variedProgram.layout.variables {
                    #expect(try successor.state.value(for: variable.id) == member)
                }
            }
            do {
                _ = try variedProgram.renderModule()
            } catch {
                Issue.record("Valid expanded Int members \(members) failed their output check: \(error)")
            }
        }
    }

    @Test("The emitted TLA assignment action has the source's complete symbolic result")
    func renderedCopyKeepsOrderedReadsAndTargets() throws {
        let roots = ["first", "second"]
        let step = try #require(try syntaxSource(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").sourceAtomicSteps.first)
        let expected = try sourceResult(step.model.statements, roots: roots)
        let module = try compiledFixture(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift").render().tlaBundle.root.tla
        let name = step.model.label.name
        let header = "\(name) == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        #expect(module.contains("\nNext == \(name)\n"))
        #expect(try renderedResult(String(declaration), roots: roots) == expected)
        #expect(throws: InvalidShape.self) { try renderedResult("TRUE", roots: roots) }
    }
}
