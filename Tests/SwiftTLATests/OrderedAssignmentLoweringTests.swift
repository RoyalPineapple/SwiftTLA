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
    @Test("An empty sequential action keeps its frame and the following assignment retains ordered definitions")
    func emptyActionPreservesSiblingOrderedDefinitions() throws {
        let model = try CompiledModel(source: """
            @TLAModel
            enum EmptyThenWrite {
                struct State {
                    var x: Int = 0
                }

                enum Action: String, CaseIterable, Sendable {
                    case idle, advance, Terminating
                }

                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, named: "EmptyThenWrite") { state in
                        Algorithm("EmptyThenWrite") {
                            Do(Action.idle) {}
                            Do(Action.advance) {
                                Assign(state.x, to: state.x + 1)
                                Assign(state.x, to: state.x + 1)
                            }
                        }
                    }
                }
            }
            """, declarationNamed: "EmptyThenWrite")
        let empty = try #require(model.program.layout.actions.first { $0.declaration.name == "idle" })
        let write = try #require(model.program.layout.actions.first { $0.declaration.name == "advance" })
        #expect(model.sequentialAssignmentTargets[empty.id] == nil)
        #expect(model.program.verifiedDefinitions[empty.id] == nil)
        let definitions = try #require(model.program.verifiedDefinitions[write.id])
        #expect(definitions.count == 2)
        let rendered = try model.render().tlaBundle.root.tla
        let idle = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("idle ==") })
        #expect(idle.contains("pc' = \"advance\""))
        #expect(idle.contains("UNCHANGED x"))
    }

    @Test("An Int certificate preserves distinct occurrences and ordered children of repeated subtrees")
    func repeatedIntSubtreesRetainTheirOccurrences() throws {
        let child = StateExpr.add(.variable("first"), .value(.int(1)))
        let expression = StateExpr.add(child, child)
        let certificate = try #require(StraightLineAssignmentCheck.orderedIntCertificate(expression, reads: ["first"]))
        #expect(certificate.nodes == [.read("first"), .literal(1), .add(1, 2),
                                      .read("first"), .literal(1), .add(4, 5), .add(3, 6)])
        #expect(certificate.origins == [4, 5, 2, 6, 7, 3, 1])
        #expect(certificate.indices == [7, 3, 6, 1, 2, 4, 5])
        #expect(StraightLineAssignmentCheck.orderedIntPlan(expression, reads: ["first"],
            renaming: ["first": "slot"]) == [.read("slot"), .literal(1), .add(1, 2),
                                             .read("slot"), .literal(1), .add(4, 5), .add(3, 6)])
        #expect(StraightLineAssignmentCheck.orderedIntCertificate(expression, reads: []) == nil)
    }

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
        #expect(program.requiresSourceDefaultDeadlockOutput)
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
        #expect(StraightLineRenderedActionCheck.initialIntPredicate(
            .value(secondExpression), named: "second", layout: compiled.layout) != nil)
        _ = try compiled.render()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        var changedCapture = false
        let uncheckable = action.map { expression in
            guard !changedCapture, expression.resultType == .int else { return expression }
            changedCapture = true
            return CompiledExpression(operation: .value(.string("wrong")),
                resultType: .string, children: [])
        }
        #expect(changedCapture)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "OrderedAssignment", program: program))
        do {
            _ = try emitter.actionImplementation(uncheckable, configurationParameters: "")
            Issue.record("A standalone #spec action bypassed its strict Swift output check")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("native.action.binding."))
        }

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
                try emitter.verifyIntInitialOutput(initial)
                let marker = "SwiftTLA._nativeIntMinimum()"
                try #require(initial.description.components(separatedBy: marker).count == 2)
                let wrong = initial.description.replacingOccurrences(of: marker,
                    with: "SwiftTLA.TLAValue.IntegerLiteralType.min")
                try #require(!wrong.utf8.elementsEqual(initial.description.utf8))
                let changed = try #require(Parser.parse(source: wrong).statements.first?.item.as(DeclSyntax.self))
                do {
                    try emitter.verifyIntInitialOutput(changed)
                    Issue.record("A caller-bound minimum member was accepted as initialization output")
                } catch let diagnostic as CompilationDiagnostic {
                    #expect(diagnostic.path == "native._initialStates.completeIntOutput")
                }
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
                    let variables = try parsedControl.loweredSourceModel().variables
                    let frameSource = ActionExpr.guard_(.equal(.programCounter, .value(.string("copy"))))
                    try StraightLineAssignmentCheck.verifyNormalization(frameSource,
                        normalized: ActionNormalization.complete(frameSource, variables: variables),
                        variables: variables, at: "actions.controlFrame.normalization")
                    let namedFrames = variables.reduce(frameSource) {
                        .and($0, .unchanged(.named($1.name)))
                    }
                    try StraightLineAssignmentCheck.verifyNormalization(frameSource,
                        normalized: namedFrames, variables: variables, at: "actions.controlFrame.normalization")
                    let missingControl = variables.filter { $0.origin != .programCounter }.reduce(frameSource) {
                        .and($0, .unchanged(.named($1.name)))
                    }
                    #expect(throws: CompilationDiagnostic.self) {
                        try StraightLineAssignmentCheck.verifyNormalization(frameSource,
                            normalized: missingControl, variables: variables, at: "actions.controlFrame.normalization")
                    }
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
                try emitter.verifyIntInitialOutput(initial)
                let initialLocation = try #require(failingProgram.layout.controlLocations.first { $0.sourceName == label })
                let alternateLocation = try #require(failingProgram.layout.controlLocations.first { $0.sourceName == "finish" })
                let initialCase = "_ControlLocation.location\(initialLocation.id.ordinal)"
                let alternateCase = "_ControlLocation.location\(alternateLocation.id.ordinal)"
                try #require(initial.description.contains(initialCase))
                let wrong = initial.description.replacingOccurrences(of: initialCase, with: alternateCase)
                #expect(!wrong.utf8.elementsEqual(initial.description.utf8))
                let changed = try #require(Parser.parse(source: wrong).statements.first?.item.as(DeclSyntax.self))
                #expect(throws: CompilationDiagnostic.self) {
                    try emitter.verifyIntInitialOutput(changed)
                }
                #expect(try CompiledRuntime(program: program).initialOutcomes().states.count == 1)
                let projectionEmitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
                let projection = try projectionEmitter.formalProjectionDeclarations()
                let fields = try program.layout.variables.map { variable in
                    let route = try projectionEmitter.stateValue(variable.id, prefix: "snapshot.")
                    let type = program.variableTypes[variable.id]!
                    return (formalName: variable.formalName, route: route, type: type,
                        value: try projectionEmitter.formalValue(route, type: type))
                }
                try verifyGeneratedFormalProjectionOutput(projection, fields: fields)
                let marker = "SwiftTLA._nativeFormalString(\"K\")"
                try #require(projection[1].description.components(separatedBy: marker).count == 2)
                let wrongProjection = projection[1].description.replacingOccurrences(of: marker, with: "SwiftTLA._nativeFormalString(\"K\")")
                #expect(!wrongProjection.utf8.elementsEqual(projection[1].description.utf8))
                let changedProjection = try #require(Parser.parse(source: wrongProjection).statements.first?.item.as(DeclSyntax.self))
                #expect(throws: CompilationDiagnostic.self) {
                    try verifyGeneratedFormalProjectionOutput([projection[0], changedProjection], fields: fields)
                }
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
            try StraightLineRenderedActionCheck.verify(compiled.body, rendered: String(declaration),
                layout: program.layout, binders: program.binderNames)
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
        let action = try #require(program.behavior.actions.first)
        let module = try program.renderModule().renderedModuleSource
        let header = "advance == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let declaration = try #require(declarations.count == 1 ? declarations[0].dropFirst(header.count) : nil)
        try StraightLineRenderedActionCheck.verify(action.body, rendered: String(declaration),
            layout: program.layout, binders: program.binderNames)
        #expect(try renderedResult(String(declaration), roots: roots)
            == sourceResult(statements, roots: roots))
        let wrong = String(declaration).replacingOccurrences(of: "== TRUE", with: "== FALSE")
        #expect(wrong != declaration)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrong,
                layout: program.layout, binders: program.binderNames)
        }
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

    @Test("Standalone lowering retains an overflowing write superseded by a literal")
    func standaloneRetainsSupersededOverflow() throws {
        let step = AtomicStep(model: .init(label: .init(name: "update"), statements: [
            .set(target: .root("x"), value: .int(Int.max)),
            .set(target: .root("x"), value: .add(.variable("x"), .int(1))),
            .set(target: .root("x"), value: .int(0)),
        ]))
        let roots: Set<String> = ["x", "unused"]
        let original = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: roots).action
        guard case .define(let first, let initial, .define(_, .add(.variable(let read), .value(.int(1))), let tail)) = original,
              read == first else { throw InvalidShape.lowered }
        try StraightLineAssignmentCheck.verify(step, lowered: original, stateRoots: roots)
        let dropped = ActionExpr.define(first, initial, tail)
        do {
            try StraightLineAssignmentCheck.verify(step, lowered: dropped, stateRoots: roots)
            Issue.record("A standalone block dropped its superseded overflowing RHS")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.update.orderedAssignments")
        }
    }

    @Test("A stale pre-step read is rejected by the independent symbolic rule")
    func staleReadMutationChangesTheResult() throws {
        let roots = ["first", "second"]
        let specification = try syntaxSource(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")
        let step = try #require(specification.sourceAtomicSteps.first)
        let source = step.model.statements
        let action = ActionNormalization.complete(
            try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(roots)).action, variables: specification.variables)
        guard case .define(let first, let read, .define(let second, _, let writes)) = action else {
            throw InvalidShape.lowered
        }
        let stale = ActionExpr.define(first, read, .define(second, .variable("first"), writes))
        let expected = try sourceResult(source, roots: roots)
        try StraightLineAssignmentCheck.verify(step, lowered: action, stateRoots: Set(roots))
        try StraightLineAssignmentCheck.verify(step,
            lowered: .and(action, .unchanged(.named("untouched"))),
            stateRoots: Set(roots + ["untouched"]))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verify(step, lowered: stale, stateRoots: Set(roots))
        }
        #expect(try loweredResult(action, roots: roots) == expected)
        #expect(try loweredResult(stale, roots: roots) != expected)

        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let compiled = try CompiledProgram(inputs: inputs)
        let compiledAction = try #require(compiled.behavior.actions.first)
        let untypedAction = try #require(inputs.semantics.behavior.actions.first)
        let loweredAction = try #require(specification.loweredSourceModel().actions.first)
        #expect(try compiledResult(compiledAction.body, program: compiled) == expected)
        try StraightLineAssignmentCheck.verifyCompiled(loweredAction, bindings: compiledAction.bindings,
            body: compiledAction.body, layout: compiled.layout)
        try StraightLineAssignmentCheck.verifyResolved(untypedAction,
            resolved: compiledAction, variableTypes: inputs.variableTypes,
            resolvedVariableTypes: compiled.variableTypes, resolvedBindingTypes: compiled.bindingTypes)
        guard case .define(let firstID, let firstRead, .define(let secondID, let secondRead, let compiledWrites))
                = compiledAction.body,
              let firstVariable = compiled.layout.variables.first(where: { $0.declaration.name == "first" })
        else { throw InvalidShape.lowered }
        #expect(compiled.layout.programCounterID() == nil)
        #expect(!compiled.requiresOrderedIntOutput(compiledAction.id))
        let definitions = try #require(compiled.verifiedDefinitions[compiledAction.id])
        try #require(definitions.count == 2)
        #expect(definitions[0].binder == firstID)
        #expect(definitions[0].value.hasSameOccurrence(as: firstRead))
        #expect(definitions[1].binder == secondID)
        #expect(definitions[1].value.hasSameOccurrence(as: secondRead))
        #expect(definitions[1].value.operation == .boundValue(firstID))
        let oldStateRead = CompiledExpression(operation: .stateVariable(firstVariable.id),
            resultType: secondRead.resultType, children: [])
        let staleCompiled = CompiledActionExpr.define(firstID, firstRead,
            .define(secondID, oldStateRead, compiledWrites))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(loweredAction, bindings: compiledAction.bindings,
                body: staleCompiled, layout: compiled.layout)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolved(untypedAction,
                resolved: CompiledAction(id: compiledAction.id, bindings: compiledAction.bindings,
                    body: staleCompiled), variableTypes: inputs.variableTypes,
                resolvedVariableTypes: compiled.variableTypes, resolvedBindingTypes: compiled.bindingTypes)
        }
        #expect(try compiledResult(staleCompiled, program: compiled) != expected)
    }

    @Test("Each source assignment target has one final lowered write")
    func duplicateFinalWriteIsRejected() throws {
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: [
            .set(target: .root("value"), value: .value(.int(1))),
        ]))
        let lowered = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: ["value"]).action
        try StraightLineAssignmentCheck.verify(step, lowered: lowered, stateRoots: ["value"])
        let duplicate = ActionExpr.and(lowered, .assign(.named("value"), .value(.int(1))))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verify(step, lowered: duplicate, stateRoots: ["value"])
        }
    }

    @Test("Nested addition retains its compiled operands and guarded TLA+ action")
    func nestedAdditionPreservesCompiledExpression() throws {
        let expression = StateExpr.add(.variable("value"),
            .add(.variable("offset"), .value(.int(1))))
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: [
            .set(target: .root("value"), value: expression),
        ]))
        var specification = TLASpec(name: "OrderedAddition", variables: [
            NamedVar(name: "value", initial: .int(0)),
            NamedVar(name: "offset", initial: .int(2)),
        ], actions: [], invariants: [])
        specification.sourceAtomicSteps = [step]
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let source = try #require(specification.loweredSourceModel().actions.first)
        let untyped = try #require(inputs.semantics.behavior.actions.first)
        let action = try #require(program.behavior.actions.first)
        try StraightLineAssignmentCheck.verifyCompiled(source, bindings: action.bindings,
            body: action.body, layout: program.layout)
        try StraightLineAssignmentCheck.verifyResolved(untyped, resolved: action,
            variableTypes: inputs.variableTypes, resolvedVariableTypes: program.variableTypes,
            resolvedBindingTypes: program.bindingTypes)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "OrderedAddition", program: program))
        _ = try emitter.machineMembers()

        guard case .define(let binder, let sum, let body) = action.body,
              sum.operation == .add, sum.children.count == 2 else { throw InvalidShape.lowered }
        let wrongOperation = CompiledExpression(operation: .subtract,
            resultType: sum.resultType, children: sum.children)
        let changed = CompiledActionExpr.define(binder, wrongOperation, body)
        do {
            try StraightLineAssignmentCheck.verifyCompiled(source, bindings: action.bindings,
                body: changed, layout: program.layout)
            Issue.record("A changed addition operation passed source-to-compiled verification")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.advance.compiledAssignments")
        }
        let reversed = CompiledActionExpr.define(binder,
            .init(operation: .add, resultType: sum.resultType,
                children: Array(sum.children.reversed())), body)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(source, bindings: action.bindings,
                body: reversed, layout: program.layout)
        }

        let wrongType = CompiledExpression(operation: sum.operation,
            resultType: .bool, children: sum.children)
        do {
            try StraightLineAssignmentCheck.verifyResolved(untyped,
                resolved: .init(id: action.id, bindings: action.bindings,
                    body: .define(binder, wrongType, body)), variableTypes: inputs.variableTypes,
                resolvedVariableTypes: program.variableTypes,
                resolvedBindingTypes: program.bindingTypes)
            Issue.record("A changed addition result type passed typed-resolution verification")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions[\(action.id.ordinal)].resolvedAssignments")
        }

        let output = try program.renderModule()
        let checked = try ConfiguredInt64.checkingModuleComponents(output.renderedModuleSource)
        let module = checked.view
        let failureDeclarations = try output.evaluationFailureDeclarations.map {
            try checked.wire?.checkingView($0) ?? $0
        }
        let header = "advance == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let rendered = String(try #require(declarations.count == 1
            ? declarations[0].dropFirst(header.count) : nil))
        try StraightLineRenderedActionCheck.verify(action.body, rendered: rendered,
            layout: program.layout, binders: program.binderNames)
        try StraightLineRenderedActionCheck.verifyDeclaration(action, named: "advance",
            body: rendered, module: module, layout: program.layout, binders: program.binderNames,
            failureDeclarations: failureDeclarations)
        for prefix in ["__SwiftTLAOverflowFailure0_1 == ",
                       "__SwiftTLAOverflowOperands0_1 == ",
                       "__SwiftTLAOverflowOperation0_1 == ",
                       "__SwiftTLAAnyEvaluationFailure0 == "] {
            let line = try #require(module.split(separator: "\n").first { $0.hasPrefix(prefix) })
            let replacement = "\(prefix)FALSE"
            let corrupted = module.replacingOccurrences(of: String(line), with: replacement)
            let wrongDeclarations = failureDeclarations.map {
                $0 == String(line) ? replacement : $0
            }
            #expect(corrupted != module)
            #expect(wrongDeclarations != failureDeclarations)
            #expect(throws: CompilationDiagnostic.self) {
                try StraightLineRenderedActionCheck.verifyDeclaration(action, named: "advance",
                    body: rendered, module: corrupted, layout: program.layout,
                    binders: program.binderNames,
                    failureDeclarations: wrongDeclarations)
            }
        }
        let wrongValue = rendered.replacingOccurrences(of: "(offset + 1)", with: "(offset - 1)")
        #expect(wrongValue != rendered)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongValue,
                layout: program.layout, binders: program.binderNames)
        }
        let wrongGuard = rendered.replacingOccurrences(
            of: "offset <= 1000000000", with: "offset <= 999999999")
        #expect(wrongGuard != rendered)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongGuard,
                layout: program.layout, binders: program.binderNames)
        }
    }

    @Test("One fallible assignment retains its complete expression and captured write")
    func fallibleSingleAssignmentRetainsOneCapture() throws {
        let expression = StateExpr.divide(
            .add(.variable("value"), .value(.int(1))), .variable("divisor"))
        let step = AtomicStep(model: .init(label: .init(name: "advance"), statements: [
            .set(target: .root("value"), value: expression),
        ]))
        let action = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: ["value", "divisor"]).action
        try StraightLineAssignmentCheck.verify(step, lowered: action,
            stateRoots: ["value", "divisor"])
        guard case .define(let binder, _, let body) = action else {
            throw InvalidShape.lowered
        }
        let changedExpression = StateExpr.divide(
            .add(.variable("divisor"), .value(.int(1))), .variable("divisor"))
        do {
            try StraightLineAssignmentCheck.verify(step,
                lowered: .define(binder, changedExpression, body),
                stateRoots: ["value", "divisor"])
            Issue.record("A changed source expression passed the assignment capture check")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.advance.singleAssignmentCapture")
        }
        let owner = ControlOwner.sequential(algorithm: "OrderedAssignment")
        let entry = ControlLocationReference(owner: owner, sourceName: "advance")
        let next = ControlLocationReference(owner: owner, sourceName: "done")
        let guardControl = ActionExpr.guard_(.equal(.programCounter, .controlLocation(entry)))
        let writeControl = ActionExpr.assign(.programCounter, .controlLocation(next))
        try StraightLineAssignmentCheck.verify(step,
            lowered: .and(guardControl, .and(action, writeControl)),
            stateRoots: ["value", "divisor"], control: (entry, next))
        do {
            try StraightLineAssignmentCheck.verify(step,
                lowered: .and(action, .and(guardControl, writeControl)),
                stateRoots: ["value", "divisor"], control: (entry, next))
            Issue.record("A disabled action could evaluate a fallible capture before its control guard")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.advance.singleAssignmentCapture")
        }
        let outOfScope = ActionExpr.and(
            .assign(.named("value"), .variable(binder)),
            .define(binder, expression, .guard_(.bool(true))))
        do {
            try StraightLineAssignmentCheck.verify(step, lowered: outOfScope,
                stateRoots: ["value", "divisor"])
            Issue.record("A captured value used outside its binding passed the assignment check")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.advance.singleAssignmentCapture")
        }
        do {
            try StraightLineAssignmentCheck.verify(step,
                lowered: .define(binder, expression, .define("extra", expression, body)),
                stateRoots: ["value", "divisor"])
            Issue.record("A duplicated fallible evaluation passed the assignment capture check")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.advance.singleAssignmentCapture")
        }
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
        try StraightLineRenderedActionCheck.verify(action.body, rendered: String(declaration),
            layout: program.layout, binders: program.binderNames)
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

        let lowered = try #require(specification.loweredSourceModel().actions.first)
        let duplicate = ActionExpr.and(lowered.body, .assign(.named("first"), .variable("second")))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verify(AtomicStep(model: sourceStep),
                lowered: duplicate, stateRoots: Set(roots))
        }
    }

    private func verifyAuthoredSequential(
        _ algorithm: AlgorithmModel, in specification: TLASpec, lowered: TLASpec,
        scheduledTargets: [String: [String: String]]? = nil
    ) throws -> Set<String> {
        // The sequential checker receives the algorithm's variables before the builder appends them to State.
        try #require(lowered.variables.starts(with: specification.variables))
        var local = lowered
        local.variables.removeFirst(specification.variables.count)
        return try StraightLineAssignmentCheck.verifySequential(
            algorithm, scheduledCopies: [:], lowered: local,
            enclosingStateNames: Set(specification.variables.map(\.name)),
            enclosingIntRoots: specification.enclosingIntRoots,
            enumerateInitialControl: false, scheduledTargets: scheduledTargets).actionNames
    }

    @Test("A sequential Do step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let specification = try syntaxSource(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        let provedActions = try verifyAuthoredSequential(source, in: specification, lowered: lowered)
        #expect(provedActions == Set(["copy", "finish",
            CompilerControlSymbol.terminatingAction.rawValue]))
        #expect(lowered.orderedIntProofActionNames == provedActions)
        let capturedCompilation = try specification.compile(retainingScalarCopyRoutes: true)
        let copy = try #require(capturedCompilation.scalarCopyRoutes["copy"])
        #expect(copy.reads == [.state("second"), .capture(1)])
        #expect(copy.writes == ["first": .capture(1), "second": .capture(2)])
        #expect(capturedCompilation.scalarCopyRoutes["finish"] == nil)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: capturedCompilation))
        let action = try #require(program.behavior.actions.first)
        let module = try program.renderModule().renderedModuleSource
        let header = "copy == "
        let declarations = module.split(separator: "\n").filter { $0.hasPrefix(header) }
        let body = try #require(declarations.count == 1 ? String(declarations[0].dropFirst(header.count)) : nil)
        try StraightLineRenderedActionCheck.verify(action.body, rendered: body,
            layout: program.layout, binders: program.binderNames, required: true)
        let wrongGuard = body.replacingOccurrences(of: "pc = \"copy\"", with: "pc = \"finish\"")
        #expect(wrongGuard != body)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongGuard,
                layout: program.layout, binders: program.binderNames)
        }
        let wrongTarget = body.replacingOccurrences(of: "pc' = \"finish\"", with: "pc' = \"copy\"")
        #expect(wrongTarget != body)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongTarget,
                layout: program.layout, binders: program.binderNames)
        }

        let terminalAction = try #require(program.behavior.actions.last)
        let terminalName = try #require(program.layout.actions.first {
            $0.id == terminalAction.id
        }?.renderedName)
        let terminalHeader = "\(terminalName) == "
        let terminalDeclarations = module.split(separator: "\n").filter {
            $0.hasPrefix(terminalHeader)
        }
        let terminalBody = try #require(terminalDeclarations.count == 1
            ? String(terminalDeclarations[0].dropFirst(terminalHeader.count)) : nil)
        try StraightLineRenderedActionCheck.verify(terminalAction.body, rendered: terminalBody,
            layout: program.layout, binders: program.binderNames, required: true)
        let wrongTerminalBody = terminalBody.replacingOccurrences(of: "pc = \"Done\"",
            with: "pc = \"copy\"")
        #expect(wrongTerminalBody != terminalBody)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(terminalAction.body, rendered: wrongTerminalBody,
                layout: program.layout, binders: program.binderNames)
        }

        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SequentialCopyProofModel", program: program))
        let members = try emitter.machineMembers()
        let native = try nativeScalarActionEvidence(members.map(\.description).joined(separator: "\n"), program: program)
        let nativeRows = String(decoding: native, as: UTF8.self)
        #expect(nativeRows.contains(#"<<"copy", [captures |-> <<<<"state", "second">>, <<"capture", 1>>>>"#))
        #expect(nativeRows.contains(#"<<"finish", [captures |-> <<<<"literal", 1>>, <<"literal", 2>>>>"#))
        let visitor = try #require(members.first { $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0" })
        let parts = try emitter.actionFunctions(action)
        try verifyGeneratedActionWriteOutput(visitor, action: action.body, emitter: emitter, parts: parts.writes)
        #expect(program.requiresOrderedIntOutput(action.id))
        var changedCapture = false
        let uncheckable = action.map { expression in
            guard !changedCapture, expression.resultType == .int else { return expression }
            changedCapture = true
            return CompiledExpression(operation: .value(.string("wrong")),
                resultType: .string, children: [])
        }
        #expect(changedCapture)
        do {
            _ = try emitter.actionImplementation(uncheckable, configurationParameters: "")
            Issue.record("An uncheckable ordered Int capture passed native output verification")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("native.action.binding."))
        }
        let wrongSwiftGuard = visitor.description.replacingOccurrences(
            of: " == _ControlLocation.", with: " != _ControlLocation.")
        #expect(wrongSwiftGuard != visitor.description)
        let wrongGuardVisitor = try #require(Parser.parse(source: wrongSwiftGuard)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongGuardVisitor, action: action.body, emitter: emitter, parts: parts.writes)
        }
        let controlWrite = try #require(parts.writes.first {
            $0.value.hasPrefix("_ControlLocation.location")
        })
        let wrongLocation = "_ControlLocation.location999"
        let wrongSwiftWrite = visitor.description.replacingOccurrences(
            of: "\(controlWrite.slot): \(controlWrite.value)",
            with: "\(controlWrite.slot): \(wrongLocation)")
        #expect(wrongSwiftWrite != visitor.description)
        let wrongWriteVisitor = try #require(Parser.parse(source: wrongSwiftWrite)
            .statements.first?.item.as(DeclSyntax.self))
        let wrongParts = parts.writes.map { part in
            (id: part.id, slot: part.slot,
             value: part.id == controlWrite.id ? wrongLocation : part.value)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongWriteVisitor, action: action.body, emitter: emitter, parts: wrongParts)
        }

        let terminalVisitor = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text
                == "_visitUpdates\(terminalAction.id.ordinal)"
        })
        let terminalParts = try emitter.actionFunctions(terminalAction)
        try verifyGeneratedActionWriteOutput(terminalVisitor, action: terminalAction.body, emitter: emitter, parts: terminalParts.writes)
        let wrongTerminalVisitor = terminalVisitor.description.replacingOccurrences(
            of: " == _ControlLocation.", with: " != _ControlLocation.")
        #expect(wrongTerminalVisitor != terminalVisitor.description)
        let wrongTerminalDeclaration = try #require(Parser.parse(source: wrongTerminalVisitor)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongTerminalDeclaration,
                action: terminalAction.body, emitter: emitter, parts: terminalParts.writes)
        }

        let machine = try SequentialCopyProofModel.Machine.makeMachine()
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: pc) == .string("copy"))
        let successors = try machine.successors(for: .copy)
        let successor = try #require(successors.count == 1 ? successors.first : nil)
        #expect(successor.state.first == 2 && successor.state.second == 2)
        #expect(try successor.formalProjection(of: successor.snapshot).value(for: pc)
            == .string("finish"))

        var changed = 0
        func wrongNext(_ action: ActionExpr) -> ActionExpr {
            switch action {
            case .assign(.programCounter, .controlLocation):
                changed += 1
                return .assign(.programCounter, .controlLocation(.init(
                    owner: .sequential(algorithm: source.name), sourceName: "copy")))
            case .and(let left, let right): return .and(wrongNext(left), wrongNext(right))
            case .define(let name, let value, let body): return .define(name, value, wrongNext(body))
            default: return action
            }
        }
        var mutated = lowered
        mutated.actions[0] = NamedAction(name: "copy", body: wrongNext(lowered.actions[0].body))
        #expect(changed == 1)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: mutated)
        }

        var wrongInitial = lowered
        let pcIndex = try #require(wrongInitial.variables.firstIndex { $0.origin == .programCounter })
        wrongInitial.variables[pcIndex] = NamedVar(name: "pc", initialization: .expression(
            .controlLocation(.init(owner: .sequential(algorithm: source.name), sourceName: "finish"))),
            origin: .programCounter)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: wrongInitial)
        }
        var wrongSharedInitial = specification
        let first = try #require(wrongSharedInitial.variables.firstIndex { $0.name == "first" })
        wrongSharedInitial.variables[first] = NamedVar(name: "first", initial: .int(9))
        let checked = wrongSharedInitial._checkingOrderedIntInitializers(
            [.variable(root: "first", initialization: .expression(.value(.int(1))))], fieldTypes: [Int.self])
        #expect(throws: SourceParseDiagnostic.self) { try checked.compile() }

        var wrongLabel = lowered
        wrongLabel.actions[0] = NamedAction(name: "other", body: lowered.actions[0].body)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: wrongLabel)
        }

        let terminalIndex = lowered.actions.count - 1
        let terminal = lowered.actions[terminalIndex]
        func replacingTerminal(_ action: ActionExpr, guardLocation: Bool) -> ActionExpr {
            switch action {
            case .guard_(.equal(.programCounter, .controlLocation)) where guardLocation:
                return .guard_(.equal(.programCounter, .controlLocation(.init(
                    owner: .sequential(algorithm: source.name), sourceName: "copy"))))
            case .unchanged(.named("first")) where !guardLocation:
                return .assign(.named("first"), .value(.int(9)))
            case .and(let left, let right):
                return .and(replacingTerminal(left, guardLocation: guardLocation),
                    replacingTerminal(right, guardLocation: guardLocation))
            default: return action
            }
        }
        for guardLocation in [true, false] {
            let wrongBody = replacingTerminal(terminal.body, guardLocation: guardLocation)
            #expect(wrongBody != terminal.body)
            var wrongTerminal = lowered
            wrongTerminal.actions[terminalIndex] = NamedAction(name: terminal.name,
                body: wrongBody, isTermination: true)
            #expect(throws: CompilationDiagnostic.self) {
                try verifyAuthoredSequential(source, in: specification, lowered: wrongTerminal)
            }
        }
    }

    @Test("An ordered Int #spec retains default deadlock checking in both outputs")
    func orderedIntSourceRetainsDefaultDeadlockChecking() throws {
        let specification = try syntaxSource(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")
        let compiled = try specification.compile()
        let cfg = try compiled.render().tlaBundle.cfg
        #expect(cfg.contains("CHECK_DEADLOCK TRUE\n"))

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SequentialCopyProofModel", program: program))
        let declarations = try emitter.propertyDeclarations(configurationParameters: "")
        let deadlock = try #require(declarations.first {
            $0.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                .as(IdentifierPatternSyntax.self)?.identifier.text == "checksDeadlock"
        })
        try verifyGeneratedSourceDefaultDeadlock(deadlock, required: true)
        let flippedSwift = deadlock.description.replacingOccurrences(of: "true", with: "false")
        #expect(flippedSwift != deadlock.description)
        let flippedDeclaration = try #require(Parser.parse(source: flippedSwift)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedSourceDefaultDeadlock(flippedDeclaration, required: true)
        }
        let export = try program.render(validation: nil)
        let expected = try program.renderModule().configuration
        try export.verifyCheckingSelection(export.checkNames, checkDeadlock: true, requiringSourceDefaultDeadlock: true)
        let configured = export.tlaBundle.cfg
        try #require(configured.components(separatedBy: "CHECK_DEADLOCK TRUE\n").count == 2)
        for replacement in ["CHECK_DEADLOCK FALSE\n", "CHECK_DEADLOCK FALSE\n\\* CHECK_DEADLOCK TRUE\n", ""] {
            let changed = configured.replacingOccurrences(of: "CHECK_DEADLOCK TRUE\n", with: replacement)
            #expect(throws: CompilationDiagnostic.self) {
                try StraightLineRenderedActionCheck.verifyCheckingConfiguration(expected, rendered: changed,
                    requiringSourceDefaultDeadlock: true)
            }
        }
    }

    @Test("Authored data and control initializers retain their identities through compilation")
    func authoredInitializersRetainCompiledValues() throws {
        let sourceModel = try syntaxSource(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift").loweredSourceModel()
        let source = try #require(sourceModel.variables.first {
            $0.name == "first"
        })
        let inputs = try SourceTypeResolver().resolve(in: syntaxSpecification(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift"))
        let variable = try #require(inputs.layout.variables.first { $0.declaration.name == "first" })
        let lowered = try #require(inputs.semantics.behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        var sourceChecker = try CompiledTypeChecker(inputs: inputs)
        let checkedProgram = try sourceChecker.checkProgram()
        let checked = try #require(checkedProgram.behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        let program = try CompiledProgram(inputs: inputs)
        let resolved = try #require(program.behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        let path = "variables.first.initialization"
        try StraightLineAssignmentCheck.verifyInitialIntExpression(source.initialization,
            lowered: lowered, layout: inputs.layout, at: path)
        try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
            resolved: resolved, at: path)

        let wrongValue = CompiledVariableInitialization.value(.value(.integer(9)))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyInitialIntExpression(source.initialization,
                lowered: wrongValue, layout: inputs.layout, at: path)
        }
        let wrongResolvedValue = CompiledVariableInitialization.value(.init(
            operation: .value(.integer(9)), resultType: .int, children: []))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                resolved: wrongResolvedValue, at: path)
        }
        let wrongType = CompiledVariableInitialization.value(.init(
            operation: .value(.integer(1)), resultType: .bool, children: []))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                resolved: wrongType, at: path)
        }

        let control = try #require(sourceModel.variables.first { $0.origin == .programCounter })
        let controlVariable = try #require(inputs.layout.variables.first {
            $0.declaration.origin == .programCounter
        })
        let loweredControl = try #require(inputs.semantics.behavior.initializations.first {
            $0.variable == controlVariable.id
        }?.initialization)
        let resolvedControl = try #require(program.behavior.initializations.first {
            $0.variable == controlVariable.id
        }?.initialization)
        let controlPath = "variables.\(control.name).initialization"
        try StraightLineAssignmentCheck.verifyInitialControlLocation(control.initialization,
            lowered: loweredControl, layout: inputs.layout, at: controlPath)
        try StraightLineAssignmentCheck.verifyResolvedInitialControlLocation(loweredControl,
            resolved: resolvedControl, at: controlPath)
        let wrongLocation = try #require(inputs.layout.controlLocations.first {
            $0.sourceName == "finish"
        })
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyInitialControlLocation(control.initialization,
                lowered: .value(.controlLocation(wrongLocation.id)),
                layout: inputs.layout, at: controlPath)
        }
        let wrongResolvedControl = CompiledVariableInitialization.value(.init(
            operation: .controlLocation(wrongLocation.id), resultType: .controlLocation, children: []))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolvedInitialControlLocation(loweredControl,
                resolved: wrongResolvedControl, at: controlPath)
        }

        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SequentialCopyProofModel", program: program))
        let nativeInitial = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        let slot = emitter.variable(controlVariable.id)
        let bindings = program.behavior.initializations.map { "let \(emitter.variable($0.variable))" }
        guard case .value(let initialControlExpression) = resolvedControl,
              case .controlLocation(let initialControlID) = initialControlExpression.operation else {
            throw InvalidShape.lowered
        }
        let expectedControl = [slot: initialControlID.ordinal]
        try verifyGeneratedInitialBindings(nativeInitial, expected: bindings,
            expectedLoops: [:], expectedCandidateSources: [:],
            expectedControlLocations: expectedControl)
        let originalBinding = "let \(slot): _ControlLocation = _ControlLocation.location\(initialControlID.ordinal)"
        let wrongBinding = "let \(slot): _ControlLocation = _ControlLocation.location\(wrongLocation.id.ordinal)"
        let wrongNative = nativeInitial.description.replacingOccurrences(of: originalBinding,
            with: wrongBinding)
        #expect(wrongNative != nativeInitial.description)
        let wrongNativeDeclaration = try #require(Parser.parse(source: wrongNative)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedInitialBindings(wrongNativeDeclaration, expected: bindings,
                expectedLoops: [:], expectedCandidateSources: [:],
                expectedControlLocations: expectedControl)
        }

        let module = try program.renderModule().renderedModuleSource
        let initialLines = module.components(separatedBy: "\n")
        let start = try #require(initialLines.firstIndex(of: "Init =="))
        let end = initialLines[(start + 1)...].firstIndex(of: "") ?? initialLines.count
        let predicates = initialLines[(start + 1)..<end].map {
            String($0.dropFirst("  /\\ ".count))
        }
        let expectedFormalControl = try #require(inputs.layout.controlLocations.first {
            $0.id == initialControlID
        }?.formalName)
        try verifyRenderedInitialConjunction(module, predicates: predicates,
            expectedControlLocations: [control.name: expectedFormalControl])
        let initialClause = "\(control.name) = \(TLAValue.string(expectedFormalControl).description)"
        let wrongClause = "\(control.name) = \(TLAValue.string(wrongLocation.formalName).description)"
        let wrongModule = module.replacingOccurrences(of: initialClause, with: wrongClause)
        #expect(wrongModule != module)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyRenderedInitialConjunction(wrongModule, predicates: predicates.map {
                $0.replacingOccurrences(of: initialClause, with: wrongClause)
            }, expectedControlLocations: [control.name: expectedFormalControl])
        }

        let literals = ["first": 1, "second": 2]
        try verifyRenderedInitialConjunction(module, predicates: predicates,
            expectedIntLiterals: literals,
            expectedControlLocations: [control.name: expectedFormalControl],
            expectedIntStateNames: ["first", "second"], expectedPredicateCount: 5,
            requireCompleteSimpleInitials: true)
        let originalInit = (["Init =="] + predicates.map { "  /\\ \($0)" }).joined(separator: "\n")
        let extraInit = originalInit + "\n  /\\ FALSE"
        let extraModule = module.replacingOccurrences(of: originalInit, with: extraInit)
        #expect(extraModule != module)
        let extraPredicates = predicates + ["FALSE"]
        try verifyRenderedInitialConjunction(extraModule, predicates: extraPredicates,
            expectedIntLiterals: literals,
            expectedControlLocations: [control.name: expectedFormalControl])
        do {
            try verifyRenderedInitialConjunction(extraModule, predicates: extraPredicates,
                expectedIntLiterals: literals,
                expectedControlLocations: [control.name: expectedFormalControl],
                expectedIntStateNames: ["first", "second"], expectedPredicateCount: 5,
                requireCompleteSimpleInitials: true)
            Issue.record("An extra Init conjunct discarded the compiled initial state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "tla.Init")
        }

        func verifyDomainInitializers(_ domainSpec: TLASpec, names: [String]) throws {
            let domainSource = try domainSpec.loweredSourceModel()
            let domainInputs = try SourceTypeResolver().resolve(in: domainSpec.compile())
            var domainSourceChecker = try CompiledTypeChecker(inputs: domainInputs)
            let checkedDomainProgram = try domainSourceChecker.checkProgram()
            let domainProgram = try CompiledProgram(inputs: domainInputs)
            _ = try domainProgram.renderModule()
            var domainEmitter = NativeSwiftEmitter(model: try MacroCompilation(
                typeName: "DependentInitializationOutputProofModel", program: domainProgram))
            _ = try domainEmitter.machineMembers()
            func changed(_ node: CompiledExpression, operation: CompiledOperation? = nil,
                         children: [CompiledExpression]) -> CompiledExpression {
                .init(operation: operation ?? node.operation, resultType: node.resultType,
                    children: children)
            }
            func integer(_ value: Int, like node: CompiledExpression) -> CompiledExpression {
                .init(operation: .value(.integer(value)), resultType: node.resultType, children: [])
            }
            func domainMutants(_ expression: CompiledExpression, name: String) throws
                -> [(String, CompiledExpression)] {
                if expression.operation == .integerSet {
                    guard expression.children.isEmpty else { throw InvalidShape.lowered }
                    return [
                        ("integerSetConstructor", changed(expression, operation: .setLiteral, children: [])),
                        ("integerSetArity", changed(expression, children: [
                            .init(operation: .value(.integer(0)), resultType: .int, children: [])])),
                    ]
                }
                if name == "seed" {
                    guard expression.operation == .integerRange, expression.children.count == 2 else {
                        throw InvalidShape.lowered
                    }
                    return [
                        ("rangeUpper", changed(expression, children: [expression.children[0],
                            integer(2, like: expression.children[1])])),
                        ("rangeOrder", changed(expression, children: Array(expression.children.reversed()))),
                    ]
                }
                guard expression.operation == .ifThenElse, expression.children.count == 3 else {
                    throw InvalidShape.lowered
                }
                let condition = expression.children[0]
                let yes = expression.children[1]
                let no = expression.children[2]
                guard condition.operation == .equal, condition.children.count == 2,
                      case .stateVariable = condition.children[0].operation,
                      yes.operation == .setLiteral, yes.children.count == 1,
                      no.operation == .setLiteral, no.children.count == 2 else {
                    throw InvalidShape.lowered
                }
                let wrongCondition = changed(condition, operation: .notEqual, children: condition.children)
                let missingRead = changed(condition, children: [integer(0, like: condition.children[0]),
                    condition.children[1]])
                let wrongMember = changed(no, children: [no.children[0], integer(2, like: no.children[1])])
                let missingMember = changed(no, children: [no.children[0]])
                return [
                    ("conditionOperation", changed(expression, children: [wrongCondition, yes, no])),
                    ("conditionRead", changed(expression, children: [missingRead, yes, no])),
                    ("armOrder", changed(expression, children: [condition, no, yes])),
                    ("setMember", changed(expression, children: [condition, yes, wrongMember])),
                    ("omittedMember", changed(expression, children: [condition, yes, missingMember])),
                    ("domainConstructor", changed(expression, operation: .setLiteral, children: yes.children)),
                ]
            }
            for name in names {
                let source = try #require(domainSource.variables.first { $0.name == name })
                let id = try #require(domainInputs.layout.variables.first {
                    $0.declaration.name == name
                }).id
                let lowered = try #require(domainInputs.semantics.behavior.initializations.first {
                    $0.variable == id
                }).initialization
                let checked = try #require(checkedDomainProgram.behavior.initializations.first {
                    $0.variable == id
                }).initialization
                let resolved = try #require(domainProgram.behavior.initializations.first {
                    $0.variable == id
                }).initialization
                guard case .memberOf = source.initialization,
                      case .memberOf(let loweredDomain) = lowered,
                      case .memberOf(let resolvedDomain) = resolved else { throw InvalidShape.lowered }
                let path = "variables.\(name).initialization"
                try StraightLineAssignmentCheck.verifyInitialIntExpression(source.initialization,
                    lowered: lowered, layout: domainInputs.layout, at: path)
                try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                    resolved: resolved, at: path)
                for (label, expression) in try domainMutants(loweredDomain, name: name) {
                    do {
                        try StraightLineAssignmentCheck.verifyInitialIntExpression(source.initialization,
                            lowered: .memberOf(expression), layout: domainInputs.layout, at: path)
                        Issue.record("Initial domain source corruption accepted: \(name).\(label)")
                    } catch let diagnostic as CompilationDiagnostic {
                        #expect(diagnostic.path == path)
                    }
                }
                var resolvedMutations = try domainMutants(resolvedDomain, name: name)
                if resolvedDomain.operation == .integerSet {
                    resolvedMutations.append(("integerSetType", .init(
                        operation: .integerSet, resultType: .set(.bool), children: [])))
                }
                for (label, expression) in resolvedMutations {
                    do {
                        try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                            resolved: .memberOf(expression), at: path)
                        Issue.record("Initial domain resolved corruption accepted: \(name).\(label)")
                    } catch let diagnostic as CompilationDiagnostic {
                        #expect(diagnostic.path == path)
                    }
                }
            }
        }
        try verifyDomainInitializers(try syntaxSource(DependentInitializationOutputProofModel.self, in: "DependentInitializationOutputProofFixtures.swift"), names: ["seed", "choice"])
        try verifyDomainInitializers(try syntaxSource(MathematicalIntegerDomainModel.self, in: "MathematicalIntegerDomainFixtures.swift"), names: ["value"])
    }

    @Test("Dependent Int initialization retains complete sequential control checking")
    func dependentIntInitializerRetainsTerminalControl() throws {
        let specification = try syntaxSource(SequentialDependentIntInitialProofModel.self, in: "OrderedStepFixtures.swift")
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        #expect(!(try verifyAuthoredSequential(source, in: specification, lowered: lowered)).isEmpty)
        let terminal = try #require(lowered.actions.last)
        var changed = 0
        func wrongGuard(_ action: ActionExpr) -> ActionExpr {
            switch action {
            case .guard_(.equal(.programCounter, .controlLocation)):
                changed += 1
                return .guard_(.value(.bool(true)))
            case .and(let left, let right): return .and(wrongGuard(left), wrongGuard(right))
            default: return action
            }
        }
        var mutated = lowered
        mutated.actions[mutated.actions.count - 1] = NamedAction(
            name: terminal.name, body: wrongGuard(terminal.body),
            bindings: terminal.bindings, isTermination: true)
        #expect(changed == 1)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: mutated)
        }
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {
        let sourceFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("OrderedStepFixtures.swift")
        let authored = try Data(contentsOf: sourceFile)
        let proof = try ArithmeticAssignmentEvidence.translation(authoredSource: authored,
            modelName: String(describing: SequentialDependentIntInitialProofModel.self),
            spec: try syntaxSource(SequentialDependentIntInitialProofModel.self, in: "OrderedStepFixtures.swift"))

        let initial = try SequentialDependentIntInitialProofModel.Machine.makeMachine()
        let successors = try initial.successors()
        try #require(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(try initial.formalCall(for: successor.action).name == proof.sourceAction)
        #expect(successor.machine.state.first == 5)
        #expect(successor.machine.state.second == 4)
    }

    @Test("Dependent Int initialization retains its ordered source expression through compilation")
    func dependentIntInitializerRetainsExpression() throws {
        let source = StateExpr.add(.add(.variable("first"), .value(.int(2))), .value(.int(1)))
        let specification = try syntaxSource(SequentialDependentIntInitialProofModel.self, in: "OrderedStepFixtures.swift")
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let variable = try #require(inputs.layout.variables.first { $0.declaration.name == "second" })
        let lowered = try #require(inputs.semantics.behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        let resolved = try #require(program.behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        var sourceChecker = try CompiledTypeChecker(inputs: inputs)
        let checked = try #require(try sourceChecker.checkProgram().behavior.initializations.first {
            $0.variable == variable.id
        }?.initialization)
        let path = "variables.second.initialization"
        try StraightLineAssignmentCheck.verifyInitialIntExpression(.expression(source),
            lowered: lowered, layout: inputs.layout, at: path)
        try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
            resolved: resolved, at: path)

        guard case .value(let loweredExpression) = lowered,
              case .value(let resolvedExpression) = resolved else { throw InvalidShape.lowered }
        let reversed = CompiledVariableInitialization.value(.init(operation: .add,
            resultType: loweredExpression.resultType,
            children: Array(loweredExpression.children.reversed())))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyInitialIntExpression(.expression(source),
                lowered: reversed, layout: inputs.layout, at: path)
        }
        let wrongResolved = CompiledVariableInitialization.value(.init(operation: .add,
            resultType: resolvedExpression.resultType,
            children: [.init(operation: .value(.integer(3)), resultType: .int, children: []),
                resolvedExpression.children[1]]))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                resolved: wrongResolved, at: path)
        }
        let mistypedChild = CompiledExpression(
            operation: resolvedExpression.children[0].operation, resultType: .bool,
            children: resolvedExpression.children[0].children)
        let mistypedResolved = CompiledVariableInitialization.value(.init(operation: .add,
            resultType: .int, children: [mistypedChild, resolvedExpression.children[1]]))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(lowered, checked: checked,
                resolved: mistypedResolved, at: path)
        }

        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SequentialDependentIntInitialProofModel", program: program))
        let declaration = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        let slots = Dictionary(uniqueKeysWithValues: program.layout.variables.map {
            ($0.id, emitter.variable($0.id))
        })
        let name = emitter.variable(variable.id)
        let bindings = program.behavior.initializations.map { "let \(emitter.variable($0.variable))" }
        func verify(_ declaration: DeclSyntax) throws {
            try verifyGeneratedInitialBindings(declaration, expected: bindings,
                expectedLoops: [:], expectedCandidateSources: [:],
                expectedIntExpressions: [name: resolvedExpression], stateSlots: slots)
            try emitter.verifyIntInitialOutput(declaration)
        }
        try verify(declaration)
        let decoded = try verifyOrderedIntInitialExpression(declaration,
            named: name, expression: resolvedExpression, slots: slots)
        let firstRead = try #require(program.layout.variables.first { $0.declaration.name == "first" })
        #expect(decoded == [.slot(emitter.variable(firstRead.id)), .integer(2), .add(0, 1),
                            .integer(1), .add(2, 3)])
        let boundAddition = "SwiftTLA._nativeIntAdd(_arithmetic0, _arithmetic1)"
        try #require(declaration.description.components(separatedBy: boundAddition).count == 2)
        let rebound = declaration.description.replacingOccurrences(of: boundAddition,
            with: "SwiftTLA._NativeMachineOperations.add(_arithmetic0, _arithmetic1)")
        try #require(rebound != declaration.description)
        let reboundDeclaration = try #require(Parser.parse(source: rebound)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyOrderedIntInitialExpression(reboundDeclaration,
                named: name, expression: resolvedExpression, slots: slots)
        }
        let missingFailure = declaration.description.replacingOccurrences(
            of: "failure: failure, projectingBefore: evaluatingInitialBindings", with: "failure: .divisionByZero, projectingBefore: evaluatingInitialBindings")
        #expect(missingFailure != declaration.description)
        let missingFailureDeclaration = try #require(Parser.parse(source: missingFailure)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verify(missingFailureDeclaration)
        }
        let wrongSwift = declaration.description.replacingOccurrences(
            of: "_nativeIntAdd", with: "_NativeMachineOperations.subtract")
        #expect(wrongSwift != declaration.description)
        let wrongDeclaration = try #require(Parser.parse(source: wrongSwift)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verify(wrongDeclaration)
            Issue.record("A changed generated initializer operation was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native._initialStates.value.\(name)")
        }
        let wrongOrder = declaration.description.replacingOccurrences(
            of: "_nativeIntAdd(_arithmetic0, _arithmetic1)",
            with: "_nativeIntAdd(_arithmetic1, _arithmetic0)")
        #expect(wrongOrder != declaration.description)
        let wrongOrderDeclaration = try #require(Parser.parse(source: wrongOrder)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyOrderedIntInitialExpression(wrongOrderDeclaration,
                named: name, expression: resolvedExpression, slots: slots)
        }

        let module = try program.renderModule().renderedModuleSource
        let lines = module.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex(of: "Init =="))
        let end = lines[(start + 1)...].firstIndex(of: "") ?? lines.count
        let predicates = lines[(start + 1)..<end].map {
            String($0.dropFirst("  /\\ ".count))
        }
        let expectedPredicate = try #require(StraightLineRenderedActionCheck.initialIntPredicate(
            .value(resolvedExpression), named: "second", layout: program.layout))
        let controls = program.behavior.initializations.compactMap {
            initialization -> (String, String)? in
            guard case .value(let expression) = initialization.initialization,
                  case .controlLocation(let location) = expression.operation,
                  let variable = program.layout.variables.first(where: { $0.id == initialization.variable }),
                  let formal = program.layout.controlLocation(location)?.formalName else { return nil }
            return (variable.declaration.name, formal)
        }
        let control = try #require(controls.first)
        try verifyRenderedInitialConjunction(module, predicates: predicates,
            expectedIntLiterals: ["first": 1],
            expectedControlLocations: [control.0: control.1],
            expectedIntPredicates: ["second": expectedPredicate],
            expectedIntStateNames: ["first", "second"], expectedPredicateCount: 5,
            requireCompleteSimpleInitials: true)
        let completeInit = (["Init =="] + predicates.map { "  /\\ \($0)" }).joined(separator: "\n")
        let extraModule = module.replacingOccurrences(of: completeInit,
            with: completeInit + "\n  /\\ FALSE")
        #expect(extraModule != module)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyRenderedInitialConjunction(extraModule, predicates: predicates + ["FALSE"],
                expectedIntLiterals: ["first": 1],
                expectedControlLocations: [control.0: control.1],
                expectedIntPredicates: ["second": expectedPredicate],
                expectedIntStateNames: ["first", "second"], expectedPredicateCount: 5,
                requireCompleteSimpleInitials: true)
        }
        let wrongPredicate = expectedPredicate.replacingOccurrences(
            of: "second = ((first + 2) + 1)", with: "second = ((first + 3) + 1)")
        #expect(wrongPredicate != expectedPredicate)
        let wrongModule = module.replacingOccurrences(
            of: "  /\\ \(expectedPredicate)", with: "  /\\ \(wrongPredicate)")
        #expect(wrongModule != module)
        do {
            try verifyRenderedInitialConjunction(wrongModule,
                predicates: predicates.map { $0 == expectedPredicate ? wrongPredicate : $0 },
                expectedIntPredicates: ["second": expectedPredicate])
            Issue.record("A changed generated Init expression was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "tla.Init")
        }

        let initialIndex = try #require(program.behavior.initializations.firstIndex {
            $0.variable == variable.id
        })
        let prefix = program.behavior.initializations[..<initialIndex]
        let declarations = lines.filter { $0.hasPrefix("__SwiftTLAInitialOverflowFailure\(variable.id.ordinal)") }
        let firstDeclaration = try #require(declarations.first)
        let binders = firstDeclaration.components(separatedBy: "LET ").dropFirst().map {
            String($0.prefix(while: { $0 != " " }))
        }
        let names = Dictionary(uniqueKeysWithValues: zip(prefix.map(\.variable), binders))
        #expect(binders.count == prefix.count)
        let renderer = CompiledTLARenderer(moduleName: program.moduleName,
            reservedNames: [], layout: program.layout,
            bindings: .init(binders: program.binderNames), operators: .init(),
            actions: program.behavior.actions, functions: program.functions,
            enums: program.enums, parameterDomains: program.behavior.parameterDomains)
        let failures = try renderer.expressionEvaluationFailures(resolvedExpression, stateNames: names)
        let failureAggregate = try #require(lines.first {
            $0.hasPrefix("__SwiftTLAAnyInitialEvaluationFailure == ")
        })
        let selections = String(failureAggregate.dropFirst(
            "__SwiftTLAAnyInitialEvaluationFailure == ".count))
            .components(separatedBy: " \\/ ").map { String($0.dropFirst().dropLast()) }
        let operationDeclarations = lines.filter {
            $0.hasPrefix("__SwiftTLAInitialOverflowOperation\(variable.id.ordinal)")
        }
        #expect(failures.count == 2)
        #expect(declarations.count == 2)
        #expect(selections.count == 2)
        #expect(operationDeclarations.count == 2)
        let emitted = try zip(zip(zip(failures, declarations), selections),
            operationDeclarations).map { pair, operationDeclaration ->
            (failure: RenderedEvaluationFailure, relation: String,
             operandsName: String?, selection: String,
             operationDeclaration: String?, record: String?) in
            let ((failure, declaration), selection) = pair
            let separator = try #require(declaration.range(of: " == "))
            let header = String(declaration[..<separator.lowerBound])
            let open = try #require(header.firstIndex(of: "("))
            let close = try #require(header.lastIndex(of: ")"))
            return (failure, String(declaration[separator.upperBound...]),
                String(header[header.index(after: open)..<close]), selection, operationDeclaration, nil)
        }
        try StraightLineRenderedActionCheck.verifyInitialAdditionFailures(resolvedExpression,
            after: prefix, names: names, emitted: emitted, siteOrdinal: nil, eventSets: nil, layout: program.layout)
        var reversedRelations = emitted
        reversedRelations[0].relation = emitted[1].relation
        reversedRelations[1].relation = emitted[0].relation
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyInitialAdditionFailures(resolvedExpression,
                after: prefix, names: names, emitted: reversedRelations,
                siteOrdinal: nil, eventSets: nil, layout: program.layout)
        }
    }

    @Test("Generated deterministic Int initialization rejects an early exit before its complete state")
    func deterministicIntInitializationRejectsEarlyExit() throws {
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(SequentialCopyProofModel.self, in: "OrderedStepFixtures.swift")))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SequentialCopyProofModel", program: program))
        let original = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        try emitter.verifyIntInitialOutput(original)

        let marker = "var failures: [SwiftTLA.InitialEvaluationFailure] = []"
        try #require(original.description.components(separatedBy: marker).count == 2)
        let wrong = original.description.replacingOccurrences(of: marker, with: """
        \(marker)
        if true { return SwiftTLA._nativeInitialOutcomes(states: [], failures: []) }
        """)
        #expect(wrong != original.description)
        let declaration = try #require(Parser.parse(source: wrong)
            .statements.first?.item.as(DeclSyntax.self))
        try verifyGeneratedInitialBindings(declaration,
            expected: program.behavior.initializations.map { "let \(emitter.variable($0.variable))" },
            expectedLoops: [:], expectedCandidateSources: [:],
            expectedIntLiterals: Dictionary(uniqueKeysWithValues:
                program.behavior.initializations.compactMap { initialization -> (String, Int)? in
                    guard case .value(let expression) = initialization.initialization,
                          case .value(.integer(let value)) = expression.operation else { return nil }
                    return (emitter.variable(initialization.variable), value)
                }),
            expectedControlLocations: Dictionary(uniqueKeysWithValues:
                program.behavior.initializations.compactMap { initialization -> (String, Int)? in
                    guard case .value(let expression) = initialization.initialization,
                          case .controlLocation(let location) = expression.operation else { return nil }
                    return (emitter.variable(initialization.variable), location.ordinal)
                }))
        try emitter.verifyInitialSelection(declaration, expectedMembershipSources: [:])
        try emitter.verifyInitialStateAssembly(declaration)
        do {
            try emitter.verifyIntInitialOutput(declaration)
            Issue.record("An early return discarded the compiled initial state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native._initialStates.completeIntOutput")
        }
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
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        try #require(program.requiresSourceDefaultDeadlockOutput)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "OrderedIntValidationOutput", program: program))
        let declarations = try emitter.machineMembers()
        let actual = try #require(declarations.first {
            $0.as(StructDeclSyntax.self)?.name.text == "ValidationScenario"
        })
        try verifyOrderedIntValidationOutput(declarations, model: emitter.model, arguments: "")

        func replacingScenario(with changed: DeclSyntax) -> [DeclSyntax] {
            declarations.map {
                $0.as(StructDeclSyntax.self)?.name.text == "ValidationScenario" ? changed : $0
            }
        }

        let lostInitialFailure = actual.description.replacingOccurrences(
            of: "return try OrderedIntValidationOutput.initialOutcomes()",
            with: "return try .init(states: OrderedIntValidationOutput.initialMachines(), failures: [])")
        #expect(lostInitialFailure != actual.description)
        let wrongInitial = try #require(Parser.parse(source: lostInitialFailure)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyOrderedIntValidationOutput(replacingScenario(with: wrongInitial),
                model: emitter.model, arguments: "")
        }

        let lostCheckingFailure = actual.description.replacingOccurrences(
            of: "initialOutcomes: initialOutcomes, maximumStates:",
            with: "initialMachines: initialOutcomes.states, maximumStates:")
        #expect(lostCheckingFailure != actual.description)
        let wrongChecking = try #require(Parser.parse(source: lostCheckingFailure)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyOrderedIntValidationOutput(replacingScenario(with: wrongChecking),
                model: emitter.model, arguments: "")
        }

        let scenarios = try #require(declarations.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "validationScenarios"
        })
        let selection = "checking: ModelChecks(properties: [.selected], checkDeadlock: false)"
        try #require(scenarios.description.components(separatedBy: selection).count == 2)
        for (label, replacement) in [
            ("removed selected property", "checking: ModelChecks(properties: [], checkDeadlock: false)"),
            ("added omitted property", "checking: ModelChecks(properties: [.selected, .omitted], checkDeadlock: false)"),
            ("changed selected property", "checking: ModelChecks(properties: [.omitted], checkDeadlock: false)"),
            ("flipped scenario deadlock", "checking: ModelChecks(properties: [.selected], checkDeadlock: true)"),
        ] {
            let changed = scenarios.description.replacingOccurrences(of: selection, with: replacement)
            #expect(changed != scenarios.description)
            let emitted = declarations.map {
                $0.as(FunctionDeclSyntax.self)?.name.text == "validationScenarios" ? changed : $0.description
            }.joined(separator: "\n")
            let altered = Parser.parse(source: emitted).statements.compactMap { $0.item.as(DeclSyntax.self) }
            do {
                try verifyOrderedIntValidationOutput(altered, model: emitter.model, arguments: "")
                Issue.record("Accepted checking corruption: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "native.validation.checkingSelection")
            }
        }
        let scenario = try #require(program.behavior.validationScenarios.first)
        let returned = try program.render(validation: scenario.name)
        let expectedNames = Set(program.layout.properties.filter { scenario.checks.contains($0.id) }.map(\.formalName))
        try returned.verifyCheckingSelection(expectedNames, checkDeadlock: scenario.checkDeadlock)
        for selection in [ModelChecks<String>(properties: [], checkDeadlock: scenario.checkDeadlock),
                          ModelChecks(properties: expectedNames, checkDeadlock: !scenario.checkDeadlock)] {
            let changed = try returned.selectingChecks(selection, formalPropertyNames: Dictionary(uniqueKeysWithValues:
                expectedNames.map { ($0, $0) }))
            #expect(throws: CompilationDiagnostic.self) {
                try changed.verifyCheckingSelection(expectedNames, checkDeadlock: scenario.checkDeadlock)
            }
        }

        let rendered = try specification.compile().render()
        let configuration = try program.renderModule().configuration
        let cfg = rendered.tlaBundle.cfg
        try StraightLineRenderedActionCheck.verifyCheckingConfiguration(configuration,
            rendered: cfg, requiringSourceDefaultDeadlock: true)
        for (label, original, replacement) in [
            ("removed source property", "INVARIANT selected\n", ""),
            ("substituted source property", "INVARIANT selected\n", "INVARIANT omitted\n"),
            ("changed property category", "INVARIANT selected\n", "PROPERTY selected\n"),
            ("removed intrinsic evaluation check", "INVARIANT __SwiftTLAEvaluationOK\n", ""),
        ] {
            try #require(cfg.components(separatedBy: original).count == 2)
            let changed = cfg.replacingOccurrences(of: original, with: replacement)
            #expect(changed != cfg)
            do {
                try StraightLineRenderedActionCheck.verifyCheckingConfiguration(configuration,
                    rendered: changed, requiringSourceDefaultDeadlock: true)
                Issue.record("Accepted CFG checking corruption: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "tla.checking.selection")
            }
        }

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
        let expectedSelection = TLCConfiguration(declarations: [], checkDeadlock: false,
            intrinsicInvariants: ["__SwiftTLAEvaluationOK"], invariants: ["selected"], properties: [], symmetry: [])
        for (label, original, replacement) in [
            ("extra scenario property", "INVARIANT selected\n", "INVARIANT selected\nINVARIANT omitted\n"),
            ("flipped scenario CFG deadlock", "CHECK_DEADLOCK FALSE\n", "CHECK_DEADLOCK TRUE\n"),
        ] {
            try #require(selectedCFG.components(separatedBy: original).count == 2)
            let changed = selectedCFG.replacingOccurrences(of: original, with: replacement)
            #expect(changed != selectedCFG)
            do {
                try StraightLineRenderedActionCheck.verifyCheckingConfiguration(expectedSelection,
                    rendered: changed, requiringSourceDefaultDeadlock: false)
                Issue.record("Accepted scenario CFG checking corruption: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "tla.checking.selection")
            }
        }
    }

    @Test("Sequential Do captures every ordered Int read and checked addition")
    func sequentialOrderedIntCapturesRejectStaleReads() throws {
        let specification = try syntaxSource(OrderedCopyModel.self, in: "OrderedStepFixtures.swift")
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        _ = try verifyAuthoredSequential(source, in: specification, lowered: lowered)

        let proofLowered = try specification.loweredSourceModel(retainingSequentialAssignmentTargets: true)
        var scheduled = proofLowered.sequentialAssignmentTargets
        let repeated = try #require(scheduled["repeatWrites"])
        #expect(repeated.count == 2 && repeated.values.allSatisfy { $0 == "x" })
        let overwritten = try #require(repeated.keys.min())
        scheduled["repeatWrites"]?[overwritten] = "y"
        do {
            _ = try verifyAuthoredSequential(source, in: specification, lowered: proofLowered, scheduledTargets: scheduled)
            Issue.record("Accepted a different destination for an overwritten capture with the same RHS")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.repeatWrites.orderedAssignments")
        }

        // Preserve the visitation order and names while moving a read outside its declaration.
        func endingScopeEarly(_ action: ActionExpr, at capture: Int) -> ActionExpr {
            switch action {
            case .define(let name, let value, let body):
                if capture == 1 { return .and(.define(name, value, .guard_(.bool(true))), body) }
                return .define(name, value, endingScopeEarly(body, at: capture - 1))
            case .and(let left, let right):
                return .and(endingScopeEarly(left, at: capture), endingScopeEarly(right, at: capture))
            default: return action
            }
        }
        let copy = lowered.actions[0]
        for position in 1...2 {
            var escaped = lowered
            let body = endingScopeEarly(copy.body, at: position)
            try #require(body != copy.body)
            escaped.actions[0] = NamedAction(name: copy.name, body: body)
            do {
                _ = try verifyAuthoredSequential(source, in: specification, lowered: escaped)
                Issue.record("Accepted a use outside capture scope at position \(position)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "actions.\(copy.name).orderedAssignments")
            }
        }

        func replacingSecondCapture(in action: ActionExpr, with replacement: StateExpr) -> ActionExpr {
            var captures = 0
            func replace(_ action: ActionExpr) -> ActionExpr {
                switch action {
                case .define(let name, let value, let body):
                    captures += 1
                    return .define(name, captures == 2 ? replacement : value, replace(body))
                case .and(let left, let right): return .and(replace(left), replace(right))
                default: return action
                }
            }
            return replace(action)
        }
        var wrongRead = lowered
        wrongRead.actions[0] = NamedAction(name: lowered.actions[0].name,
            body: replacingSecondCapture(in: lowered.actions[0].body, with: .variable("x")))
        #expect(wrongRead.actions[0].body != lowered.actions[0].body)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: wrongRead)
        }

        var wrongAddition = lowered
        wrongAddition.actions[1] = NamedAction(name: lowered.actions[1].name,
            body: replacingSecondCapture(in: lowered.actions[1].body,
                with: .add(.variable("x"), .value(.int(1)))))
        #expect(wrongAddition.actions[1].body != lowered.actions[1].body)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyAuthoredSequential(source, in: specification, lowered: wrongAddition)
        }
    }

    @Test("Bound action values retain ordered reads through source lowering")
    func boundValueFeedsLaterAssignment() throws {
        let variables = [NamedVar(name: "value", initial: .int(0)),
                         NamedVar(name: "copied", initial: .int(0))]
        let step = AtomicStep(model: .init(label: .init(name: "select"), statements: [
            .set(target: .root("value"), value: .variable("member")),
            .set(target: .root("copied"), value: .variable("value")),
        ]), bindings: [ActionBinding(name: "member", values: [.int(1), .int(2)])])
        let lowered = ActionNormalization.complete(
            try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(variables.map(\.name))).action, variables: variables)
        try StraightLineAssignmentCheck.verify(step, lowered: lowered,
            stateRoots: ["value", "copied"])
        let stale = ActionExpr.and(
            .assign(.named("value"), .variable("member")),
            .assign(.named("copied"), .variable("copied")))
        do {
            try StraightLineAssignmentCheck.verify(step, lowered: stale,
                stateRoots: ["value", "copied"])
            Issue.record("A bound value was replaced by a stale pre-step read")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.select.orderedAssignments")
        }
        var specification = TLASpec(name: "BoundOrderedAssignments", variables: variables,
            actions: [], invariants: [])
        specification.sourceAtomicSteps = [step]
        let inputs = try SourceTypeResolver().resolve(in: specification.compile())
        let program = try CompiledProgram(inputs: inputs)
        let sourceAction = try #require(specification.loweredSourceModel().actions.first)
        let untypedAction = try #require(inputs.semantics.behavior.actions.first)
        let compiledAction = try #require(program.behavior.actions.first)
        #expect(untypedAction.id == compiledAction.id)
        let untypedBinding = try #require(untypedAction.bindings.first)
        #expect(untypedBinding.literalMembers?.count == 2,
            "Original binding domain: \(untypedBinding.domain.diagnosticName)")
        try StraightLineAssignmentCheck.verifyCompiled(sourceAction,
            bindings: compiledAction.bindings, body: compiledAction.body, layout: program.layout)
        try StraightLineAssignmentCheck.verifyResolved(untypedAction,
            resolved: compiledAction, variableTypes: inputs.variableTypes,
            resolvedVariableTypes: program.variableTypes, resolvedBindingTypes: program.bindingTypes)
        let memberID = try #require(compiledAction.bindings.first?.binder)
        let valueID = try #require(program.layout.variables.first {
            $0.declaration.name == "value"
        }?.id)
        var replaced = 0
        let staleCompiled = compiledAction.body.map { expression in
            guard expression.operation == .boundValue(memberID) else { return expression }
            replaced += 1
            return CompiledExpression(operation: .stateVariable(valueID),
                resultType: expression.resultType, children: [])
        }
        #expect(replaced > 0)
        do {
            try StraightLineAssignmentCheck.verifyCompiled(sourceAction,
                bindings: compiledAction.bindings, body: staleCompiled, layout: program.layout)
            Issue.record("The compiled action read the old state instead of its bound argument")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "actions.select.compiledAssignments")
        }
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolved(untypedAction,
                resolved: .init(id: compiledAction.id, bindings: compiledAction.bindings,
                    body: staleCompiled), variableTypes: inputs.variableTypes,
                resolvedVariableTypes: program.variableTypes, resolvedBindingTypes: program.bindingTypes)
        }
        let binding = try #require(compiledAction.bindings.first)
        #expect(binding.domain.children.count == 2)
        let wrongMembers = binding.domain.children.enumerated().map { index, child in
            index == 1 ? CompiledExpression(operation: .value(.integer(3)),
                resultType: child.resultType, children: []) : child
        }
        let wrongBinding = CompiledActionBinding(binder: binding.binder,
            sourceName: binding.sourceName,
            domain: .init(operation: binding.domain.operation,
                resultType: binding.domain.resultType, children: wrongMembers),
            generatedSwiftType: binding.generatedSwiftType)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(sourceAction,
                bindings: [wrongBinding], body: compiledAction.body, layout: program.layout)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyResolved(untypedAction,
                resolved: .init(id: compiledAction.id, bindings: [wrongBinding],
                    body: compiledAction.body), variableTypes: inputs.variableTypes,
                resolvedVariableTypes: program.variableTypes, resolvedBindingTypes: program.bindingTypes)
        }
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

        let stale = String(declaration).replacingOccurrences(
            of: "__atomic_1 == __atomic_0", with: "__atomic_1 == first")
        #expect(stale != declaration)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: syntaxSpecification(GeneratedAtomicCopyProofModel.self, in: "GeneratedAtomicUpdateProofFixtures.swift")))
        let action = try #require(program.behavior.actions.first)
        try StraightLineRenderedActionCheck.verify(action.body, rendered: String(declaration),
            layout: program.layout, binders: program.binderNames)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: stale,
                layout: program.layout, binders: program.binderNames)
        }
        #expect(try renderedResult(stale, roots: roots) != expected)
    }

    @Test("A set-valued assignment cannot change its emitted target")
    func setAssignmentOutputKeepsTarget() throws {
        let specification = TLASpec(name: "SetAssignmentTarget", variables: [
            .init(name: "items", initialization: .value(.set([.int(0)])),
                generatedSwiftType: "Set<Int>", origin: .source)
        ], actions: [
            NamedAction(name: "replace", body: .assign(.named("items"), .value(.set([.int(1)]))))
        ], invariants: [])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        let module = try program.renderModule().renderedModuleSource
        let header = "replace == "
        let declaration = try #require(module.split(separator: "\n")
            .first(where: { $0.hasPrefix(header) })?.dropFirst(header.count))
        try StraightLineRenderedActionCheck.verify(action.body, rendered: String(declaration),
            layout: program.layout, binders: program.binderNames)
        let wrongTarget = String(declaration).replacingOccurrences(of: "items' =", with: "other' =")
        #expect(wrongTarget != declaration)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verify(action.body, rendered: wrongTarget,
                layout: program.layout, binders: program.binderNames)
        }
    }

    @Test("A set-valued Swift assignment cannot change its compiled literal")
    func setAssignmentSwiftOutputKeepsValue() throws {
        let specification = TLASpec(name: "SetAssignmentValue", variables: [
            .init(name: "items", initialization: .value(.set([.int(0)])),
                generatedSwiftType: "Set<Int>", origin: .source)
        ], actions: [
            NamedAction(name: "replace", body: .assign(.named("items"), .value(.set([.int(1)]))))
        ], invariants: [])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)
        let sourceAction = try #require(specification.actions.first)
        try StraightLineAssignmentCheck.verifyCompiled(sourceAction, bindings: action.bindings,
            body: action.body, layout: program.layout)
        var changedCompiledLiteral = false
        let wrongCompiled = action.body.map { expression in
            guard case .value(.set) = expression.operation else { return expression }
            changedCompiledLiteral = true
            return CompiledExpression(operation: .value(.set([.integer(2)])),
                resultType: expression.resultType, children: expression.children)
        }
        #expect(changedCompiledLiteral)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(sourceAction, bindings: action.bindings,
                body: wrongCompiled, layout: program.layout)
        }
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "SetAssignmentValue", program: program))
        let visitor = try #require(emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0"
        })
        let writes = try emitter.actionFunctions(action).writes
        try verifyGeneratedActionWriteOutput(visitor, action: action.body, emitter: emitter, parts: writes)

        let write = try #require(writes.first)
        let replacement = write.value.replacingOccurrences(of: "[1]", with: "[2]")
        #expect(replacement != write.value)
        let wrongSource = visitor.description.replacingOccurrences(
            of: "updates.\(write.slot) = \(write.value)",
            with: "updates.\(write.slot) = \(replacement)")
        #expect(wrongSource != visitor.description)
        let wrongVisitor = try #require(Parser.parse(source: wrongSource)
            .statements.first?.item.as(DeclSyntax.self))
        let selfConsistentWrites = writes.map {
            (id: $0.id, slot: $0.slot, value: $0.id == write.id ? replacement : $0.value)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongVisitor, action: action.body, emitter: emitter, parts: selfConsistentWrites)
        }
    }
}
