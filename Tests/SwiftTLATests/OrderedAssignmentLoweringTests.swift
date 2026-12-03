import Foundation
import UpstreamParity
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAPlugin
@testable import SwiftTLANativeCompiler

private enum OrderedAssignmentStep: String, CaseIterable, Sendable {
    case `switch`
}

@Suite("Ordered assignment lowering")
struct OrderedAssignmentLoweringTests {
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
        let spec = #spec("OtherIntInitializer") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initial: 1)
                let second = scope.sharedVar(initial: first * 2)
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second)
                }
            })
            algorithm
        }
        let compiled = try spec.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        #expect(program.requiresOrderedIntOutput(action.id))
        #expect(!program.requiresSourceDefaultDeadlockOutput)
        _ = try compiled.render()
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
            enum SwiftTLA {}
            return #spec("OrderedAssignment") { _ in
                let algorithm = Algorithm(scoped: { scope in
                    let first = scope.sharedVar(initial: 1)
                    let second: SharedVariable<Int> = scope.sharedVar(initial: first + 2)
                    Do(OrderedAssignmentStep.`switch`) {
                        Assign(first, to: second + 1)
                        Assign(second, to: first)
                    }
                })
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
            _ = try emitter.updateFunction(uncheckable, configurationParameters: "")
            Issue.record("A standalone #spec action bypassed its strict Swift output check")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("native.action.binding."))
        }

        let expected: [_OrderedIntSourceComponent] = [
            .variable(root: "first", initialization: .value(.int(1))),
            .variable(root: "second", initialization: .expression(.add(.variable("first"), .value(.int(2))))),
            .step(label: "switch", assignments: [
                (root: "first", value: .add(.variable("second"), .value(.int(1)))),
                (root: "second", value: .variable("first")),
            ]),
        ]
        for changed in [
            [expected[0], .variable(root: "second", initialization: .value(.int(3))), expected[2]],
            [expected[0], expected[1], .step(label: "other", assignments: [
                (root: "first", value: .add(.variable("second"), .value(.int(1)))),
                (root: "second", value: .variable("first")),
            ])],
            [expected[0], expected[1], .step(label: "switch", assignments: [
                (root: "second", value: .add(.variable("second"), .value(.int(1)))),
                (root: "second", value: .variable("first")),
            ])],
            [expected[0], expected[1], .step(label: "switch", assignments: [
                (root: "first", value: .add(.variable("first"), .value(.int(1)))),
                (root: "second", value: .variable("first")),
            ])],
            [expected[0], expected[1], .step(label: "switch", assignments: [
                (root: "second", value: .variable("first")),
                (root: "first", value: .add(.variable("second"), .value(.int(1)))),
            ])],
        ] {
            #expect(throws: SourceParseDiagnostic.self) {
                _ = try spec._checkingOrderedIntSource(algorithm: "algorithm", components: changed).compile()
            }
        }

        let domainSpec = {
            enum SwiftTLA {}
            return #spec("OrderedAssignment") {
                let algorithm = Algorithm(scoped: { scope in
                    let first = scope.sharedVar(initiallyIn: 0...1)
                    let second = scope.sharedVar(initiallyIn: If(first == 0,
                        then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1)))
                    Do(OrderedAssignmentStep.`switch`) {
                        Assign(first, to: second + 1)
                        Assign(second, to: first)
                    }
                })
                algorithm
            }
        }()
        let domainCompilation = try domainSpec.compile()
        #expect(Set(domainCompilation.layout.variables.filter { $0.declaration.origin == .source }
            .map { $0.declaration.name }) == ["first", "second"])
        let fallibleDomainSpec = #spec("OrderedAssignment") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...1)
                let second = scope.sharedVar(initiallyIn: If(first == 0,
                    then: SetExpr<Int>.literal(0),
                    else: SetExpr<Int>.literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)))
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
            algorithm
        }
        let constantDomainSpec = #spec("OrderedAssignment") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...3)
                let second = scope.sharedVar(initiallyIn: If(first == 0,
                    then: SetExpr<Int>.literal(0, 1 + 2, 10 - 3 - 2, 2 + 3 * 4),
                    else: If(first == 1, then: SetExpr<Int>.literal((-3) / 2),
                        else: If(first == 2, then: SetExpr<Int>.literal((-3) % 2),
                            else: SetExpr<Int>.literal(3 % (-2))))))
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
            algorithm
        }
        let formalArithmeticDomainSpec = #spec("OrderedAssignment") {
            let formalConstant: Expr<Int> = (-3) / 2
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...3)
                let second = scope.sharedVar(initiallyIn: If(first == 0,
                    then: SetExpr<Int>.literal((first + (-3)) / 2, (first + (-3)) % 2,
                        (first + (-3)) / ((-3) / 2)),
                    else: If(first == 1, then: SetExpr<Int>.literal(formalConstant, Expr<Int>(-3) / 2),
                        else: If(first == 2, then: SetExpr<Int>.literal(Expr<Int>(-3) % 2),
                            else: SetExpr<Int>.literal(Expr<Int>(3) % (-2))))))
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
            algorithm
        }
        let constantInitialSpec = #spec("OrderedAssignment") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...3)
                let second = scope.sharedVar(initial: +(-(-(1 + 2))))
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
            algorithm
        }
        let boundaryInitialSpec = #spec("OrderedAssignment") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...3)
                let second = scope.sharedVar(initial: Int.min)
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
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
                let source = """
                {
                    \(sourceDomain.prefix)
                    let algorithm = Algorithm(scoped: { scope in
                        let first = scope.sharedVar(initiallyIn: 0...3)
                        let second = scope.sharedVar(\(sourceDomain.initializer))
                        Do(OrderedAssignmentStep.`switch`) {
                            Assign(first, to: second + 1)
                            Assign(second, to: first)
                        }
                    })
                    algorithm
                }
                """
                let parsed = SpecParser.parseSpecClosure(named: "OrderedAssignment",
                    try parseSpecTestClosure(source), sourceTypes: .init(enums: [
                        parserTestEnum("OrderedAssignmentStep", cases: ["switch": .string("switch")]),
                    ]))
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

    @Test("The actual #spec witness rejects a builder that changes an initial value")
    func orderedIntSpecRejectsChangedBuilderOutput() throws {
        func Algorithm(
            _name name: String = "algorithm",
            @AlgorithmBuilder scoped body: (AlgorithmScope) -> [AlgorithmElement]
        ) -> SwiftTLA.Algorithm {
            SwiftTLA.Algorithm(_name: name, scoped: { scope in
                let value = scope.sharedVar(_name: "value", initial: 2)
                Do(OrderedAssignmentStep.`switch`) {
                    Assign(value, to: value + 1)
                }
            })
        }

        let spec = #spec("ChangedBuilder") {
            let algorithm = `Algorithm`(scoped: { scope in
                let value = scope.`sharedVar`(initial: 1)
                `Do`(OrderedAssignmentStep.`switch`) {
                    `Assign`(value, to: value + 1)
                }
            })
            algorithm
        }
        try #require(spec.diagnostics.contains {
            $0.source == "algorithm"
                && $0.actual == "the runtime Algorithm builder produced a different source model"
        })
        #expect(throws: SourceParseDiagnostic.self) { _ = try spec.compile() }

        let domainSpec = #spec("ChangedBuilder") {
            let algorithm = Algorithm(scoped: { scope in
                let value = scope.sharedVar(initiallyIn: 0...1)
                Do(OrderedAssignmentStep.`switch`) { Assign(value, to: value + 1) }
            })
            algorithm
        }
        let radixSpec = #spec("ChangedBuilder") {
            let algorithm = Algorithm(scoped: { scope in
                let value = scope.sharedVar(initial: +(-(-0x1)))
                Do(OrderedAssignmentStep.`switch`) { Assign(value, to: value + 1) }
            })
            algorithm
        }
        let fallibleDomainSpec = #spec("ChangedBuilder") {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initiallyIn: 0...1)
                let second = scope.sharedVar(initiallyIn: If(first == 0,
                    then: SetExpr<Int>.literal(0),
                    else: SetExpr<Int>.literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)))
                Do(OrderedAssignmentStep.`switch`) { Assign(first, to: second + 1) }
            })
            algorithm
        }
        for (label, changed) in [("domain", domainSpec), ("radix", radixSpec),
                                 ("fallibleDomain", fallibleDomainSpec)] {
            do {
                _ = try changed.compile()
                Issue.record("Ordered Int builder corruption accepted: \(label)")
            } catch is SourceParseDiagnostic {}
        }

    }

    @Test("The #spec rewrite preserves every ordered Int initializer and step")
    func orderedIntSpecRewriteRejectsDrift() throws {
        let source = """
        {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initial: 1)
                let second = scope.sharedVar(_name: "second", initial: first + 2)
                Do(Step.copy) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
            })
            algorithm
        }
        """
        let expanded = source
            .replacingOccurrences(of: "Algorithm(scoped:",
                with: "Algorithm(_name: \"algorithm\", scoped:")
            .replacingOccurrences(of: "scope.sharedVar(initial: 1)",
                with: "scope.sharedVar(_name: \"first\", initial: 1)")
        let original = try parseSpecTestClosure(source)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(original,
            rewritten: try parseSpecTestClosure(expanded))
        let changedRewrites = [
            expanded.replacingOccurrences(of: "_name: \"algorithm\"", with: "_name: \"other\""),
            expanded.replacingOccurrences(of: "_name: \"first\"", with: "_name: \"other\""),
            expanded.replacingOccurrences(of: "second + 1", with: "first + 1"),
            expanded.replacingOccurrences(of: "Assign(second, to: first)",
                with: "Assign(first, to: second)"),
            expanded.replacingOccurrences(of: "\n    algorithm\n", with: "\n    other\n"),
        ]
        for escaped in ["", "Algorithm", "sharedVar", "Do", "Assign"] {
            let authored = escaped.isEmpty ? source
                : source.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
            let output = escaped.isEmpty ? expanded
                : expanded.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
            try #require(escaped.isEmpty || !authored.utf8.elementsEqual(source.utf8))
            let authoredSyntax = try parseSpecTestClosure(authored)
            try OrderedIntSourceSyntaxCheck.verifyRewrite(authoredSyntax,
                rewritten: try parseSpecTestClosure(output))
            for changed in changedRewrites {
                let candidate = escaped.isEmpty ? changed
                    : changed.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
                try #require(!candidate.utf8.elementsEqual(output.utf8))
                #expect(throws: CompilationDiagnostic.self) {
                    try OrderedIntSourceSyntaxCheck.verifyRewrite(authoredSyntax,
                        rewritten: try parseSpecTestClosure(candidate))
                }
            }
        }

        let distinctBindings = source.replacingOccurrences(of: "first", with: "K")
            .replacingOccurrences(of: "second", with: "K")
            .replacingOccurrences(of: "scope.sharedVar(initial: 1)",
                with: "scope.sharedVar(_name: \"first\", initial: 1)")
            .replacingOccurrences(of: "_name: \"K\"", with: "_name: \"second\"")
        let distinctExpanded = distinctBindings.replacingOccurrences(of: "Algorithm(scoped:",
            with: "Algorithm(_name: \"algorithm\", scoped:")
        let distinctOriginal = try parseSpecTestClosure(distinctBindings)
        let distinctRewrite = try parseSpecTestClosure(distinctExpanded)
        try #require(!distinctOriginal.hasError && !distinctRewrite.hasError)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(distinctOriginal, rewritten: distinctRewrite)
        let read = "to: K + 1"
        try #require(distinctExpanded.components(separatedBy: read).count == 2)
        let changedRead = distinctExpanded.replacingOccurrences(of: read, with: "to: K + 1")
        try #require(!changedRead.utf8.elementsEqual(distinctExpanded.utf8))
        let changedSyntax = try parseSpecTestClosure(changedRead)
        try #require(!changedSyntax.hasError)
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verifyRewrite(distinctOriginal, rewritten: changedSyntax)
        }

        let namedAlgorithmSource = source.replacingOccurrences(of: "algorithm", with: "K")
        let namedAlgorithmOutput = expanded.replacingOccurrences(of: "algorithm", with: "K")
        let namedStateSource = source.replacingOccurrences(of: "first", with: "K")
        let namedStateOutput = expanded.replacingOccurrences(of: "first", with: "K")
        for (label, authored, output, from, to) in [
            ("algorithm identity", namedAlgorithmSource, namedAlgorithmOutput, "_name: \"K\"", "_name: \"K\""),
            ("state identity", namedStateSource, namedStateOutput, "_name: \"K\"", "_name: \"K\""),
            ("algorithm binding", namedAlgorithmSource, namedAlgorithmOutput, "let K =", "let K ="),
        ] {
            let original = try parseSpecTestClosure(authored)
            let correct = try parseSpecTestClosure(output)
            try #require(!original.hasError && !correct.hasError)
            try OrderedIntSourceSyntaxCheck.verifyRewrite(original, rewritten: correct)
            try #require(output.components(separatedBy: from).count == 2)
            let changed = output.replacingOccurrences(of: from, with: to)
            try #require(!changed.utf8.elementsEqual(output.utf8))
            let candidate = try parseSpecTestClosure(changed)
            try #require(!candidate.hasError)
            do {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(original, rewritten: candidate)
                Issue.record("Raw source \(label) corruption accepted")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.hasSuffix(".macroRewrite"))
            }
        }

        let signedSource = source.replacingOccurrences(of: "initial: 1", with: "initial: -1")
        let signedExpanded = expanded.replacingOccurrences(of: "initial: 1", with: "initial: -1")
        let signedOriginal = try parseSpecTestClosure(signedSource)
        let signedRewrite = try parseSpecTestClosure(signedExpanded)
        try #require(!signedOriginal.hasError && !signedRewrite.hasError)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(signedOriginal, rewritten: signedRewrite)
        try #require(signedExpanded.components(separatedBy: "initial: -1").count == 2)
        let recoveredSource = signedExpanded.replacingOccurrences(of: "initial: -1", with: "initial: - 1")
        try #require(recoveredSource != signedExpanded)
        let recovered = try parseSpecTestClosure(recoveredSource)
        try #require(recovered.hasError)
        let correctTokens = Array(signedRewrite.tokens(viewMode: .sourceAccurate))
        let recoveredTokens = Array(recovered.tokens(viewMode: .sourceAccurate))
        try #require(correctTokens.map(\.text) == recoveredTokens.map(\.text))
        try #require(correctTokens.map(\.tokenKind) != recoveredTokens.map(\.tokenKind))
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verifyRewrite(signedOriginal, rewritten: recovered)
        }

        let domainSource = source
            .replacingOccurrences(of: "initial: 1", with: "initiallyIn: 0...1")
            .replacingOccurrences(of: "initial: first + 2",
                with: "initiallyIn: If(first == 0, then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1))")
        let domainOriginal = try parseSpecTestClosure(domainSource)
        let domainExpanded = domainSource
            .replacingOccurrences(of: "Algorithm(scoped:", with: "Algorithm(_name: \"algorithm\", scoped:")
            .replacingOccurrences(of: "scope.sharedVar(initiallyIn: 0...1)",
                with: "scope.sharedVar(_name: \"first\", initiallyIn: 0...1)")
        try OrderedIntSourceSyntaxCheck.verifyRewrite(domainOriginal,
            rewritten: try parseSpecTestClosure(domainExpanded))
        let mutations = [
            ("algorithmIdentity", domainExpanded.replacingOccurrences(of: "_name: \"algorithm\"", with: "_name: \"other\"")),
            ("stateIdentity", domainExpanded.replacingOccurrences(of: "_name: \"first\"", with: "_name: \"other\"")),
            ("rangeUpper", domainExpanded.replacingOccurrences(of: "initiallyIn: 0...1", with: "initiallyIn: 0...2")),
            ("conditionOperation", domainExpanded.replacingOccurrences(of: "If(first == 0", with: "If(first != 0")),
            ("conditionRead", domainExpanded.replacingOccurrences(of: "If(first == 0", with: "If(0 == 0")),
            ("setMember", domainExpanded.replacingOccurrences(of: "else: SetExpr<Int>.literal(0, 1)",
                with: "else: SetExpr<Int>.literal(0, 2)")),
        ]
        for (label, changed) in mutations {
            #expect(changed != domainExpanded)
            do {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(domainOriginal,
                    rewritten: try parseSpecTestClosure(changed))
                Issue.record("Ordered Int domain rewrite corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "algorithms.algorithm.macroRewrite")
            }
        }

        let fallibleSource = domainSource.replacingOccurrences(of: "SetExpr<Int>.literal(0, 1)",
            with: "SetExpr<Int>.literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)")
        let fallibleExpanded = domainExpanded.replacingOccurrences(of: "SetExpr<Int>.literal(0, 1)",
            with: "SetExpr<Int>.literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)")
        let fallibleOriginal = try parseSpecTestClosure(fallibleSource)
        try OrderedIntSourceSyntaxCheck.verifyRewrite(fallibleOriginal,
            rewritten: try parseSpecTestClosure(fallibleExpanded))
        for (label, changed) in [
            ("additionOperand", fallibleExpanded.replacingOccurrences(
                of: "first + 9_223_372_036_854_775_807", with: "first + 0")),
            ("childOrder", fallibleExpanded.replacingOccurrences(
                of: "literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)",
                with: "literal(9_223_372_036_854_775_807 + first, first + 9_223_372_036_854_775_807)")),
        ] {
            try #require(changed != fallibleExpanded)
            do {
                try OrderedIntSourceSyntaxCheck.verifyRewrite(fallibleOriginal,
                    rewritten: try parseSpecTestClosure(changed))
                Issue.record("Fallible domain source rewrite corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "algorithms.algorithm.macroRewrite")
            }
        }

    }

    private var sequentialSource: String {
        """
        {
            let algorithm = Algorithm(scoped: { scope in
                let first = scope.sharedVar(initial: 1)
                let second = scope.sharedVar(initial: first + 2)
                Do(Step.copy) {
                    Assign(first, to: second + 1)
                    Assign(second, to: first)
                }
                Do(Step.finish) {
                    Assign(first, to: 0)
                }
            })
            algorithm
        }
        """
    }

    private var sequentialEnums: [SourceEnum] {
        [parserTestEnum("Step", cases: ["copy": .string("copy"),
            "finish": .string("finish")])]
    }

    @Test("Authored sequential Int syntax agrees with its parsed initial values and ordered steps")
    func authoredSequentialIntSyntaxRejectsDrift() throws {
        let source = sequentialSource
        let enums = sequentialEnums
        let original = try parseSpecTestClosure(source)
        let parsed = SpecParser.parseSpecClosure(named: "OrderedInt", original,
            sourceTypes: .init(enums: enums))
        #expect(parsed.diagnostics.isEmpty)
        try OrderedIntSourceSyntaxCheck.verify(original, parsed: parsed, enums: enums)
        _ = try parsed.compile()
        let fixtureFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("GeneratedStateMachineFixtures.swift")
        let fixtureSyntax = Parser.parse(source: try String(contentsOf: fixtureFile, encoding: .utf8))
        let fixture = try #require(fixtureSyntax.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "GeneratedAlgorithmMachine" })
        let fixtureSource = try #require(try TLASpecVerifier.findSpec(in: fixture.memberBlock.members,
            defaultName: "GeneratedAlgorithmMachine"))
        let fixtureEnums = try SourceDeclarationTypes.collectEnumVariables(from: fixture.memberBlock.members)
        for escaped in ["", "Algorithm", "Do", "Invariant", "sharedVar", "Assign"] {
            let fixtureText = escaped.isEmpty ? fixtureSource.closure.description
                : fixtureSource.closure.description.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
            try #require(escaped.isEmpty || !fixtureText.utf8.elementsEqual(fixtureSource.closure.description.utf8))
            let authoredFixture = try parseSpecTestClosure(fixtureText)
            let fixtureParsed = SpecParser.parseSpecClosure(named: fixtureSource.name, authoredFixture,
                sourceTypes: .init(enums: fixtureEnums))
            try #require(fixtureParsed.diagnostics.isEmpty)
            _ = try fixtureParsed.compile()
            try OrderedIntSourceSyntaxCheck.verify(authoredFixture, parsed: fixtureParsed, enums: fixtureEnums)
            try #require(fixtureText.components(separatedBy: "initial: 1").count == 2)
            let changedFixture = fixtureText.replacingOccurrences(of: "initial: 1", with: "initial: 3")
            try #require(!changedFixture.utf8.elementsEqual(fixtureText.utf8))
            let alteredFixture = SpecParser.parseSpecClosure(named: fixtureSource.name,
                try parseSpecTestClosure(changedFixture), sourceTypes: .init(enums: fixtureEnums))
            try #require(alteredFixture.diagnostics.isEmpty)
            _ = try alteredFixture.compile()
            #expect(throws: CompilationDiagnostic.self, "Escaped constructor: \(escaped)") {
                try OrderedIntSourceSyntaxCheck.verify(authoredFixture, parsed: alteredFixture, enums: fixtureEnums)
            }
        }
        for secondName in ["second", "pc_1"] {
            let controlCollisionSource = source
                .replacingOccurrences(of: "scope.sharedVar(initial: 1)",
                    with: "scope.sharedVar(_name: \"pc\", initial: 1)")
                .replacingOccurrences(of: "scope.sharedVar(initial: first + 2)",
                    with: "scope.sharedVar(_name: \"\(secondName)\", initial: first + 2)")
            try #require(!controlCollisionSource.utf8.elementsEqual(source.utf8))
            for overflow in [false, true] {
                let authored = overflow ? controlCollisionSource.replacingOccurrences(
                    of: "initial: first + 2", with: "initial: first + \(Int.max)") : controlCollisionSource
                let syntax = try parseSpecTestClosure(authored)
                let parsedControl = SpecParser.parseSpecClosure(named: "OrderedInt", syntax,
                    sourceTypes: .init(enums: enums))
                try #require(parsedControl.diagnostics.isEmpty)
                try OrderedIntSourceSyntaxCheck.verify(syntax, parsed: parsedControl, enums: enums)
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
                    #expect(failure.site == .initializer(2))
                    #expect(failure.failure == .integerOverflow(.addition, operands: [1, Int.max]))
                    #expect(try failure.formalBindingsBeforeFailure() == TLAStateProjection(validating: [
                        .init(token: try #require(TLAStateProjection.Token(validating: userPC.formalName)), value: .int(1)),
                        .init(token: try #require(TLAStateProjection.Token(validating: hidden.formalName)), value: .string("copy")),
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
            let labels = [parserTestEnum("Step", cases: ["copy": .string(label),
                "finish": .string("finish")])]
            let labeled = SpecParser.parseSpecClosure(named: "OrderedInt", original,
                sourceTypes: .init(enums: labels))
            try #require(labeled.diagnostics.isEmpty)
            try OrderedIntSourceSyntaxCheck.verify(original, parsed: labeled, enums: labels)
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: labeled.compile()))
            let output = try program.renderModule().renderedModuleSource
            #expect(output.contains("pc = \(literal)"))
            if label == "K" {
                let failingSource = source.replacingOccurrences(of: "initial: first + 2",
                    with: "initial: first + \(Int.max)")
                let failing = SpecParser.parseSpecClosure(named: "OrderedInt",
                    try parseSpecTestClosure(failingSource), sourceTypes: .init(enums: labels))
                try #require(failing.diagnostics.isEmpty)
                let failingProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: failing.compile()))
                let outcome = try CompiledRuntime(program: failingProgram).initialOutcomes()
                #expect(outcome.states.isEmpty)
                #expect(outcome.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: failingProgram))
                let initial = try #require(try emitter.machineMembers().first {
                    $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
                })
                try emitter.verifyIntInitialOutput(initial)
                let marker = "SwiftTLA._nativeFormalString(\"K\")"
                try #require(initial.description.components(separatedBy: marker).count == 3)
                let wrong = initial.description.replacingOccurrences(of: marker, with: "SwiftTLA._nativeFormalString(\"K\")")
                #expect(!wrong.utf8.elementsEqual(initial.description.utf8))
                let changed = try #require(Parser.parse(source: wrong).statements.first?.item.as(DeclSyntax.self))
                #expect(throws: CompilationDiagnostic.self) {
                    try emitter.verifyIntInitialOutput(changed)
                }
                #expect(try CompiledRuntime(program: program).initialOutcomes().states.count == 1)
                let projectionEmitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
                let projection = try projectionEmitter.formalProjectionDeclarations()
                let fields = try program.layout.variables.map { variable in
                    let route = projectionEmitter.stateValue(variable.id, prefix: "snapshot.")
                    let type = program.variableTypes[variable.id]!
                    return (formalName: variable.formalName, route: route, type: type,
                        value: try projectionEmitter.formalValue(route, type: type))
                }
                try verifyGeneratedFormalProjectionOutput(projection, fields: fields)
                try #require(projection[1].description.components(separatedBy: marker).count == 2)
                let wrongProjection = projection[1].description.replacingOccurrences(of: marker, with: "SwiftTLA._nativeFormalString(\"K\")")
                #expect(!wrongProjection.utf8.elementsEqual(projection[1].description.utf8))
                let changedProjection = try #require(Parser.parse(source: wrongProjection).statements.first?.item.as(DeclSyntax.self))
                #expect(throws: CompilationDiagnostic.self) {
                    try verifyGeneratedFormalProjectionOutput([projection[0], changedProjection], fields: fields)
                }
            }
        }
        let extraAlgorithm = source.replacingOccurrences(of: "algorithm\n",
            with: "let ignored = Algorithm(scoped: { scope in\n"
                + "    let value = scope.sharedVar(initial: 4)\n"
                + "    Do(Step.copy) { Assign(value, to: 5) }\n"
                + "})\nalgorithm\n")
        #expect(extraAlgorithm != source)
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verify(try parseSpecTestClosure(extraAlgorithm), parsed: parsed, enums: enums)
        }
        let reversed = source
            .replacingOccurrences(of: "Assign(first, to: second + 1)", with: "__FIRST__")
            .replacingOccurrences(of: "Assign(second, to: first)",
                with: "Assign(first, to: second + 1)")
            .replacingOccurrences(of: "__FIRST__", with: "Assign(second, to: first)")

        let changedSteps = [
            source.replacingOccurrences(of: "initial: 1", with: "initial: 3"),
            source.replacingOccurrences(of: "initial: first + 2", with: "initial: first + 3"),
            source.replacingOccurrences(of: "Do(Step.copy)", with: "Do(Step.finish)"),
            source.replacingOccurrences(of: "Assign(first, to: second + 1)",
                with: "Assign(first, to: first + 1)"),
            source.replacingOccurrences(of: "Assign(second, to: first)",
                with: "Assign(first, to: second)"),
            reversed,
        ]
        for escaped in ["", "Algorithm", "Do", "sharedVar", "Assign"] {
            let authoredText = escaped.isEmpty ? source
                : source.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
            try #require(escaped.isEmpty || !authoredText.utf8.elementsEqual(source.utf8))
            let authored = try parseSpecTestClosure(authoredText)
            let escapedParsed = SpecParser.parseSpecClosure(named: "OrderedInt", authored,
                sourceTypes: .init(enums: enums))
            try #require(escapedParsed.diagnostics.isEmpty)
            _ = try escapedParsed.compile()
            try OrderedIntSourceSyntaxCheck.verify(authored, parsed: escapedParsed, enums: enums)
            for changed in changedSteps {
                let changedText = escaped.isEmpty ? changed
                    : changed.replacingOccurrences(of: "\(escaped)(", with: "`\(escaped)`(")
                try #require(!changedText.utf8.elementsEqual(authoredText.utf8))
                #expect(throws: CompilationDiagnostic.self) {
                    try OrderedIntSourceSyntaxCheck.verify(
                        try parseSpecTestClosure(changedText), parsed: escapedParsed, enums: enums)
                }
            }
        }

        let labeled = source.replacingOccurrences(of: "scope.sharedVar(initial: 1)",
            with: "scope.sharedVar(label: \"First\", initial: 1)")
        let labeledSyntax = try parseSpecTestClosure(labeled)
        let labeledModel = SpecParser.parseSpecClosure(named: "OrderedInt", labeledSyntax,
            sourceTypes: .init(enums: enums))
        #expect(labeledModel.diagnostics.isEmpty)
        try OrderedIntSourceSyntaxCheck.verify(labeledSyntax, parsed: labeledModel, enums: enums)
        let wrongLabeledInitial = labeled.replacingOccurrences(of: "initial: 1", with: "initial: 3")
        #expect(throws: CompilationDiagnostic.self) {
            try OrderedIntSourceSyntaxCheck.verify(try parseSpecTestClosure(wrongLabeledInitial),
                parsed: labeledModel, enums: enums)
        }

    }

    @Test("Authored Int domains preserve their choices and failures")
    func authoredIntDomainOutcomes() throws {
        let source = sequentialSource
        let enums = sequentialEnums
        let domainExpression = "If(first == 0, then: SetExpr<Int>.literal(0), else: SetExpr<Int>.literal(0, 1))"
        let domainSource = source
            .replacingOccurrences(of: "initial: 1", with: "initiallyIn: 0...1")
            .replacingOccurrences(of: "initial: first + 2", with: "initiallyIn: \(domainExpression)")
        let domainSyntax = try parseSpecTestClosure(domainSource)
        let domainParsed = SpecParser.parseSpecClosure(named: "OrderedInt", domainSyntax,
            sourceTypes: .init(enums: enums))
        try #require(domainParsed.diagnostics.isEmpty)
        let domainProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: domainParsed.compile()))
        #expect(try CompiledRuntime(program: domainProgram).initialOutcomes().states.count == 3)
        _ = try domainProgram.renderModule()
        var domainEmitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: domainProgram))
        _ = try domainEmitter.machineMembers()
        try OrderedIntSourceSyntaxCheck.verify(domainSyntax, parsed: domainParsed, enums: enums)
        let swappedArms = domainSource
            .replacingOccurrences(of: "then: SetExpr<Int>.literal(0),", with: "then: SetExpr<Int>.literal(0, 1),")
            .replacingOccurrences(of: "else: SetExpr<Int>.literal(0, 1)", with: "else: SetExpr<Int>.literal(0)")
        let mutations = [
            ("rangeUpper", domainSource.replacingOccurrences(of: "initiallyIn: 0...1", with: "initiallyIn: 0...2")),
            ("conditionOperation", domainSource.replacingOccurrences(of: "If(first == 0", with: "If(first != 0")),
            ("conditionRead", domainSource.replacingOccurrences(of: "If(first == 0", with: "If(0 == 0")),
            ("armOrder", swappedArms),
            ("setMember", domainSource.replacingOccurrences(of: "else: SetExpr<Int>.literal(0, 1)",
                with: "else: SetExpr<Int>.literal(0, 2)")),
            ("omittedMember", domainSource.replacingOccurrences(of: "else: SetExpr<Int>.literal(0, 1)",
                with: "else: SetExpr<Int>.literal(0)")),
            ("domainConstructor", domainSource.replacingOccurrences(of: domainExpression,
                with: "SetExpr<Int>.literal(0, 1)")),
        ]
        for (label, changed) in mutations {
            #expect(changed != domainSource)
            let altered = SpecParser.parseSpecClosure(named: "OrderedInt", try parseSpecTestClosure(changed),
                sourceTypes: .init(enums: enums))
            try #require(altered.diagnostics.isEmpty)
            _ = try altered.compile()
            do {
                try OrderedIntSourceSyntaxCheck.verify(domainSyntax, parsed: altered, enums: enums)
                Issue.record("Ordered Int domain extraction corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "algorithms.algorithm.authoredSyntax")
            }
        }
        let fallibleSource = domainSource.replacingOccurrences(of: "SetExpr<Int>.literal(0, 1)",
            with: "SetExpr<Int>.literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)")
        let fallibleSyntax = try parseSpecTestClosure(fallibleSource)
        let fallibleParsed = SpecParser.parseSpecClosure(named: "OrderedInt", fallibleSyntax,
            sourceTypes: .init(enums: enums))
        try #require(fallibleParsed.diagnostics.isEmpty)
        let fallibleProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: fallibleParsed.compile()))
        let fallibleOutcomes = try CompiledRuntime(program: fallibleProgram).initialOutcomes()
        #expect(fallibleOutcomes.states.count == 1)
        #expect(fallibleOutcomes.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
        _ = try fallibleProgram.renderModule()
        var fallibleEmitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: fallibleProgram))
        _ = try fallibleEmitter.machineMembers()
        try OrderedIntSourceSyntaxCheck.verify(fallibleSyntax, parsed: fallibleParsed, enums: enums)
        for (label, changed) in [
            ("additionOperand", fallibleSource.replacingOccurrences(
                of: "first + 9_223_372_036_854_775_807", with: "first + 0")),
            ("childOrder", fallibleSource.replacingOccurrences(
                of: "literal(first + 9_223_372_036_854_775_807, 9_223_372_036_854_775_807 + first)",
                with: "literal(9_223_372_036_854_775_807 + first, first + 9_223_372_036_854_775_807)")),
        ] {
            try #require(changed != fallibleSource)
            let altered = SpecParser.parseSpecClosure(named: "OrderedInt", try parseSpecTestClosure(changed),
                sourceTypes: .init(enums: enums))
            try #require(altered.diagnostics.isEmpty)
            let changedProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: altered.compile()))
            let changedOutcomes = try CompiledRuntime(program: changedProgram).initialOutcomes()
            #expect(changedOutcomes.firstFailure == .integerOverflow(.addition, operands: [Int.max, 1]))
            do {
                try OrderedIntSourceSyntaxCheck.verify(fallibleSyntax, parsed: altered, enums: enums)
                Issue.record("Fallible domain source extraction corruption accepted: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "algorithms.algorithm.authoredSyntax")
            }
        }

    }

    @Test("Authored Int literals preserve their values across radices")
    func authoredRadixInitializers() throws {
        let source = sequentialSource
        let enums = sequentialEnums
        let radixAltered = SpecParser.parseSpecClosure(named: "OrderedInt",
            try parseSpecTestClosure(source.replacingOccurrences(of: "initial: 1", with: "initial: 3")),
            sourceTypes: .init(enums: enums))
        try #require(radixAltered.diagnostics.isEmpty)
        try #require(source.components(separatedBy: "initial: first + 2").count == 2)
        for value in [-2_000_000_000, -2_000_000_001,
                      1_000_000_000_000_000_000, 1_000_000_000_000_000_001,
                      1_000_000_000_999_999_999, 1_000_000_001_000_000_000,
                      -1_000_000_000_000_000_000, -1_000_000_000_000_000_001] {
            let literalSource = source.replacingOccurrences(
                of: "initial: first + 2", with: "initial: first + \(value)")
            try #require(literalSource != source)
            let literalSyntax = try parseSpecTestClosure(literalSource)
            let literalParsed = SpecParser.parseSpecClosure(named: "OrderedInt", literalSyntax,
                sourceTypes: .init(enums: enums))
            try #require(literalParsed.diagnostics.isEmpty)
            try OrderedIntSourceSyntaxCheck.verify(literalSyntax, parsed: literalParsed, enums: enums)
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: literalParsed.compile()))
            let second = try #require(program.layout.variables.first { $0.declaration.name == "second" })
            let initialization = try #require(program.behavior.initializations.first {
                $0.variable == second.id
            }?.initialization)
            _ = try #require(StraightLineRenderedActionCheck.initialIntPredicate(
                initialization, named: "second", layout: program.layout))
            do {
                _ = try program.renderModule()
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
                _ = try emitter.machineMembers()
            } catch {
                Issue.record("A valid Int addend \(value) failed its emitted-output check: \(error)")
            }
        }
        for spelling in ["0x1", "0b1", "0o1", "1_000", "-0x8000000000000000"] {
            let radixSyntax = try parseSpecTestClosure(source.replacingOccurrences(of: "initial: 1",
                with: "initial: \(spelling)"))
            let radixParsed = SpecParser.parseSpecClosure(named: "OrderedInt", radixSyntax,
                sourceTypes: .init(enums: enums))
            try #require(radixParsed.diagnostics.isEmpty)
            _ = try radixParsed.compile()
            do {
                try OrderedIntSourceSyntaxCheck.verify(radixSyntax, parsed: radixParsed, enums: enums)
            } catch let diagnostic as CompilationDiagnostic {
                let initializers = radixParsed.sourceAlgorithms.flatMap { $0.model.components }.compactMap {
                    component -> String? in
                    guard case .shared(let state) = component else { return nil }
                    return "\(state.root): swiftType=\(String(reflecting: state.swiftTypeName)), resolvedType=\(String(reflecting: state.resolvedValueType)), \(String(reflecting: state.initialization))"
                }
                Issue.record("Source witness rejected accepted Int spelling \(spelling): \(initializers); \(diagnostic)")
                continue
            }
            do {
                try OrderedIntSourceSyntaxCheck.verify(radixSyntax, parsed: radixAltered, enums: enums)
                Issue.record("Ordered Int radix extraction corruption accepted: \(spelling)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "algorithms.algorithm.authoredSyntax")
            }
        }

    }

    @Test("Root Int initializers preserve prior bindings on failure")
    func rootIntInitializerObservations() throws {
        let rootCases: [(String, Int, Int?)] = [
            ("7", 7, nil), ("3 + 4", 7, nil),
            ("+(-(-(3 + 4)))", 7, nil),
            ("Int.max", Int.max, 2), ("Int.max + -1", Int.max - 1, nil),
            ("+Int.max", Int.max, 2),
            ("Expr(7)", 7, nil), ("Expr(3 + 4)", 7, nil),
            ("Expr(Int.max + -1)", Int.max - 1, nil),
            ("Expr(1) + (Expr(2) + 4)", 7, nil),
            ("Expr(Int.max) + 1", 0, 0),
            ("Expr(Int.max) + 1 + (Expr(Int.min) + -1)", 0, 0)
        ]
        for (first, initialValue, failureSite) in rootCases {
            let rootSource = """
            { scope in
                let first = scope.sharedVar(initial: \(first))
                let second = scope.sharedVar(initial: first)
                let third = scope.sharedVar(initial: second + 1)
            }
            """
            let rootSyntax = try parseSpecTestClosure(rootSource)
            if first == "7" {
                let K = 7
                let K = 9
                try #require(K == 7 && K == 9)
                let boundSource = rootSource
                    .replacingOccurrences(of: "let first = scope.sharedVar(initial: 7)",
                        with: "let K = scope.sharedVar(_name: \"first\", initial: 7)")
                    .replacingOccurrences(of: "let second = scope.sharedVar(initial: first)",
                        with: "let K = scope.sharedVar(_name: \"second\", initial: K + 2)")
                    .replacingOccurrences(of: "initial: second + 1", with: "initial: K + 1")
                try #require(!boundSource.utf8.elementsEqual(rootSource.utf8))
                let boundSyntax = try parseSpecTestClosure(boundSource)
                let boundParsed = SpecParser.parseSpecClosure(named: "OrderedInt", boundSyntax)
                try #require(boundParsed.diagnostics.isEmpty)
                let boundProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: boundParsed.compile()))
                let boundStates = try CompiledRuntime(program: boundProgram).initialStates()
                let boundState = try #require(boundStates.first)
                let boundValues = try boundProgram.layout.variables.map { try boundState.value(for: $0.id) }
                #expect(boundValues == [.integer(7), .integer(9), .integer(8)])
                try OrderedIntSourceSyntaxCheck.verify(boundSyntax, parsed: boundParsed, enums: [])
                let readMarker = "initial: K + 1"
                try #require(boundSource.components(separatedBy: readMarker).count == 2)
                let wrongRead = boundSource.replacingOccurrences(of: readMarker, with: "initial: K + 1")
                try #require(!wrongRead.utf8.elementsEqual(boundSource.utf8))
                let wrongParsed = SpecParser.parseSpecClosure(named: "OrderedInt", try parseSpecTestClosure(wrongRead))
                try #require(wrongParsed.diagnostics.isEmpty)
                _ = try wrongParsed.compile()
                #expect(throws: CompilationDiagnostic.self) {
                    try OrderedIntSourceSyntaxCheck.verify(boundSyntax, parsed: wrongParsed, enums: [])
                }
                let overflowSource = boundSource.replacingOccurrences(of: readMarker,
                    with: "initial: K + Int.max")
                try #require(!overflowSource.utf8.elementsEqual(boundSource.utf8))
                let overflowSyntax = try parseSpecTestClosure(overflowSource)
                let overflowParsed = SpecParser.parseSpecClosure(named: "OrderedInt", overflowSyntax)
                try #require(overflowParsed.diagnostics.isEmpty)
                try OrderedIntSourceSyntaxCheck.verify(overflowSyntax, parsed: overflowParsed, enums: [])
                let overflowProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: overflowParsed.compile()))
                let outcomes = try CompiledRuntime(program: overflowProgram).initialOutcomes()
                #expect(outcomes.states.isEmpty)
                try #require(outcomes.failures.count == 1)
                let failure = try #require(outcomes.failures.first)
                #expect(failure.site == .initializer(2))
                #expect(failure.failure == .integerOverflow(.addition, operands: [7, Int.max]))
                #expect(try failure.formalBindingsBeforeFailure() == TLAStateProjection(validating: [
                    .init(token: try #require(TLAStateProjection.Token(validating: "first")), value: .int(7)),
                    .init(token: try #require(TLAStateProjection.Token(validating: "second")), value: .int(9)),
                ]))
                for program in [boundProgram, overflowProgram] {
                    _ = try program.renderModule()
                    var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: program))
                    _ = try emitter.machineMembers()
                }
            }
            let rootParsed = SpecParser.parseSpecClosure(named: "OrderedInt", rootSyntax)
            try #require(rootParsed.diagnostics.isEmpty)
            let rootProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: rootParsed.compile()))
            let rootOutcomes = try CompiledRuntime(program: rootProgram).initialOutcomes()
            if let failureSite {
                #expect(rootOutcomes.states.isEmpty)
                #expect(rootOutcomes.failures.count == 1)
                #expect(rootOutcomes.firstFailure == .integerOverflow(.addition, operands: [Int.max, 1]))
                let failure = try #require(rootOutcomes.failures.first)
                #expect(failure.site == .initializer(failureSite))
                let before = try failure.formalBindingsBeforeFailure()
                if failureSite == 2 {
                    #expect(before == (try TLAStateProjection(validating: [
                        .init(token: try #require(TLAStateProjection.Token(validating: "first")), value: .int(Int.max)),
                        .init(token: try #require(TLAStateProjection.Token(validating: "second")), value: .int(Int.max))
                    ])))
                } else {
                    #expect(before == (try TLAStateProjection(validating: [])))
                }
            } else {
                try #require(rootOutcomes.states.count == 1)
                #expect(try rootProgram.layout.variables.map {
                    try rootOutcomes.states[0].value(for: $0.id)
                } == [.integer(initialValue), .integer(initialValue), .integer(initialValue + 1)])
            }
            do {
                try OrderedIntSourceSyntaxCheck.verify(rootSyntax, parsed: rootParsed, enums: [])
                _ = try rootProgram.renderModule()
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "OrderedInt", program: rootProgram))
                _ = try emitter.machineMembers()
            } catch {
                Issue.record("Valid root initializer \(first) failed its compiler boundary: \(error)")
                continue
            }
            for (from, to) in [
                ("initial: \(first)", "initial: 8"),
                ("initial: first)", "initial: first + 1)"),
                ("initial: second + 1)", "initial: 1 + second)")
            ] {
                try #require(rootSource.components(separatedBy: from).count == 2)
                let alteredSource = rootSource.replacingOccurrences(of: from, with: to)
                try #require(alteredSource != rootSource)
                let altered = SpecParser.parseSpecClosure(named: "OrderedInt", try parseSpecTestClosure(alteredSource))
                try #require(altered.diagnostics.isEmpty)
                #expect(throws: CompilationDiagnostic.self) {
                    try OrderedIntSourceSyntaxCheck.verify(rootSyntax, parsed: altered, enums: [])
                }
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
        var specification = GeneratedAtomicCopyProofModel.spec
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
        let specification = GeneratedAtomicCopyProofModel.spec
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
        let specification = OrderedAlgorithmCopyProofModel.spec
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

        let machine = try OrderedAlgorithmCopyProofModel.makeMachine()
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

    @Test("A sequential Do step preserves its complete control location in both outputs")
    func sequentialStepPreservesControlLocation() throws {
        let specification = SequentialCopyProofModel.spec
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        let provedActions = try StraightLineAssignmentCheck.verifySequential(source, lowered: lowered,
            enumerateInitialControl: false)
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
        try verifyGeneratedActionWriteOutput(visitor, action: action.body, program: program,
            stateFields: emitter.stateMemberNames, parts: parts.writes)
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
            _ = try emitter.updateFunction(uncheckable, configurationParameters: "")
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
            try verifyGeneratedActionWriteOutput(wrongGuardVisitor, action: action.body,
                program: program, stateFields: emitter.stateMemberNames, parts: parts.writes)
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
            try verifyGeneratedActionWriteOutput(wrongWriteVisitor, action: action.body,
                program: program, stateFields: emitter.stateMemberNames, parts: wrongParts)
        }

        let terminalVisitor = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text
                == "_visitUpdates\(terminalAction.id.ordinal)"
        })
        let terminalParts = try emitter.actionFunctions(terminalAction)
        try verifyGeneratedActionWriteOutput(terminalVisitor, action: terminalAction.body,
            program: program, stateFields: emitter.stateMemberNames, parts: terminalParts.writes)
        let wrongTerminalVisitor = terminalVisitor.description.replacingOccurrences(
            of: " == _ControlLocation.", with: " != _ControlLocation.")
        #expect(wrongTerminalVisitor != terminalVisitor.description)
        let wrongTerminalDeclaration = try #require(Parser.parse(source: wrongTerminalVisitor)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongTerminalDeclaration,
                action: terminalAction.body, program: program,
                stateFields: emitter.stateMemberNames, parts: terminalParts.writes)
        }

        let machine = try SequentialCopyProofModel.makeMachine()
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
            try StraightLineAssignmentCheck.verifySequential(source, lowered: mutated,
                enumerateInitialControl: false)
        }

        var wrongInitial = lowered
        wrongInitial.variables[0] = NamedVar(name: "pc", initialization: .expression(
            .controlLocation(.init(owner: .sequential(algorithm: source.name), sourceName: "finish"))),
            origin: .programCounter)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongInitial,
                enumerateInitialControl: false)
        }
        var wrongSharedInitial = lowered
        let first = try #require(wrongSharedInitial.variables.firstIndex { $0.name == "first" })
        wrongSharedInitial.variables[first] = NamedVar(name: "first", initial: .int(9))
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongSharedInitial,
                enumerateInitialControl: false)
        }
        var wrongLabel = lowered
        wrongLabel.actions[0] = NamedAction(name: "other", body: lowered.actions[0].body)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongLabel,
                enumerateInitialControl: false)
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
                try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongTerminal,
                    enumerateInitialControl: false)
            }
        }
    }

    @Test("An ordered Int #spec retains default deadlock checking in both outputs")
    func orderedIntSourceRetainsDefaultDeadlockChecking() throws {
        let specification = SequentialCopyProofModel.spec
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
        let export = try #require(try emitter.exportDeclarations().members.first)
        try verifyGeneratedExportDefaultDeadlock(export, required: true)
        let flippedExport = export.description.replacingOccurrences(
            of: "checkDeadlock: true", with: "checkDeadlock: false")
        #expect(flippedExport != export.description)
        let flippedExportDeclaration = try #require(Parser.parse(source: flippedExport)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedExportDefaultDeadlock(flippedExportDeclaration, required: true)
        }
        let decoyExport = flippedExport.replacingOccurrences(of: "return _rendered",
            with: "_ = decoy(checkDeadlock: true)\nreturn _rendered")
        let decoyDeclaration = try #require(Parser.parse(source: decoyExport)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedExportDefaultDeadlock(decoyDeclaration, required: true)
        }
        let changedReturn = export.description.replacingOccurrences(of: "return _rendered",
            with: "return try _rendered.selectingChecks(ModelChecks<String>(properties: [], checkDeadlock: false), formalPropertyNames: [:])")
        #expect(changedReturn != export.description)
        let changedReturnDeclaration = try #require(Parser.parse(source: changedReturn)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedExportDefaultDeadlock(changedReturnDeclaration, required: true)
        }
        #expect(try SequentialCopyProofModel.render().tlaBundle.cfg.contains("CHECK_DEADLOCK TRUE\n"))

        var flippedSource = specification
        flippedSource.checkDeadlock = false
        #expect(throws: CompilationDiagnostic.self) {
            try flippedSource.compile().render()
        }
        let configuration = try program.renderModule().configuration
        let flippedCFG = cfg.replacingOccurrences(
            of: "CHECK_DEADLOCK TRUE", with: "CHECK_DEADLOCK FALSE")
        #expect(flippedCFG != cfg)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyCheckingConfiguration(configuration,
                rendered: flippedCFG, requiringSourceDefaultDeadlock: true)
        }
    }

    @Test("Authored data and control initializers retain their identities through compilation")
    func authoredInitializersRetainCompiledValues() throws {
        let sourceModel = try SequentialCopyProofModel.spec.loweredSourceModel()
        let source = try #require(sourceModel.variables.first {
            $0.name == "first"
        })
        let inputs = try SourceTypeResolver().resolve(in: SequentialCopyProofModel.spec.compile())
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
        try verifyDomainInitializers(DependentInitializationOutputProofModel.spec, names: ["seed", "choice"])
        try verifyDomainInitializers(MathematicalIntegerDomainModel.spec, names: ["value"])
    }

    @Test("Dependent Int initialization retains complete sequential control checking")
    func dependentIntInitializerRetainsTerminalControl() throws {
        let specification = SequentialDependentIntInitialProofModel.spec
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        #expect(!(try StraightLineAssignmentCheck.verifySequential(source, lowered: lowered,
            enumerateInitialControl: false)).isEmpty)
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
            try StraightLineAssignmentCheck.verifySequential(source, lowered: mutated,
                enumerateInitialControl: false)
        }
    }

    @Test("Successful ordered Int action supplies authored and physical assignment proof")
    func successfulIntActionSuppliesAssignmentProof() throws {
        let sourceFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("OrderedStepFixtures.swift")
        let authored = try Data(contentsOf: sourceFile)
        let proof = try ArithmeticAssignmentEvidence.translation(authoredSource: authored,
            modelName: String(describing: SequentialDependentIntInitialProofModel.self),
            spec: SequentialDependentIntInitialProofModel.spec,
            rendered: SequentialDependentIntInitialProofModel.render())

        let initial = try SequentialDependentIntInitialProofModel.makeMachine()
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
        let specification = SequentialDependentIntInitialProofModel.spec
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
            in: SequentialCopyProofModel.spec.compile()))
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
        let specification = #spec("OrderedIntValidationOutput") {
            let algorithm = Algorithm(scoped: { scope in
                let value = scope.sharedVar(initial: 1)
                Do(OrderedAssignmentStep.`switch`) { Assign(value, to: value + 1) }
            })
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
        for (label, checking) in [
            ("discarded formal property selection", "ModelChecks<Property>(properties: [], checkDeadlock: checking.checkDeadlock)"),
            ("flipped formal deadlock", "ModelChecks<Property>(properties: checking.properties, checkDeadlock: !checking.checkDeadlock)"),
        ] {
            try #require(actual.description.components(separatedBy: ".selectingChecks(checking,").count == 2)
            let changed = actual.description.replacingOccurrences(of: ".selectingChecks(checking,",
                with: ".selectingChecks(\(checking),")
            #expect(changed != actual.description)
            let altered = try #require(Parser.parse(source: changed).statements.first?.item.as(DeclSyntax.self))
            do {
                try verifyOrderedIntValidationOutput(replacingScenario(with: altered),
                    model: emitter.model, arguments: "")
                Issue.record("Accepted checking corruption: \(label)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "native.validation.checkingSelection")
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
        let specification = OrderedCopyModel.spec
        let source = try #require(specification.sourceAlgorithms.first?.model)
        let lowered = try specification.loweredSourceModel()
        _ = try StraightLineAssignmentCheck.verifySequential(source, lowered: lowered,
            enumerateInitialControl: false)

        let proofLowered = try specification.loweredSourceModel(retainingSequentialAssignmentTargets: true)
        var scheduled = proofLowered.sequentialAssignmentTargets
        let repeated = try #require(scheduled["repeatWrites"])
        #expect(repeated.count == 2 && repeated.values.allSatisfy { $0 == "x" })
        let overwritten = try #require(repeated.keys.min())
        scheduled["repeatWrites"]?[overwritten] = "y"
        do {
            _ = try StraightLineAssignmentCheck.verifySequential(source, scheduledCopies: [:],
                lowered: proofLowered, enumerateInitialControl: false, scheduledTargets: scheduled)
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
                _ = try StraightLineAssignmentCheck.verifySequential(source, lowered: escaped,
                    enumerateInitialControl: false)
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
            try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongRead,
                enumerateInitialControl: false)
        }

        var wrongAddition = lowered
        wrongAddition.actions[1] = NamedAction(name: lowered.actions[1].name,
            body: replacingSecondCapture(in: lowered.actions[1].body,
                with: .add(.variable("x"), .value(.int(1)))))
        #expect(wrongAddition.actions[1].body != lowered.actions[1].body)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifySequential(source, lowered: wrongAddition,
                enumerateInitialControl: false)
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
        let step = try #require(GeneratedAtomicCopyProofModel.spec.sourceAtomicSteps.first)
        let expected = try sourceResult(step.model.statements, roots: roots)
        let module = try GeneratedAtomicCopyProofModel.render().tlaBundle.root.tla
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
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: GeneratedAtomicCopyProofModel.spec.compile()))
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
        try verifyGeneratedActionWriteOutput(visitor, action: action.body, program: program,
            stateFields: emitter.stateMemberNames, parts: writes)

        let write = try #require(writes.first)
        let replacement = write.value.replacingOccurrences(of: "[1]", with: "[2]")
        #expect(replacement != write.value)
        let wrongSource = visitor.description.replacingOccurrences(
            of: "_Updates(\(write.slot): \(write.value))",
            with: "_Updates(\(write.slot): \(replacement))")
        #expect(wrongSource != visitor.description)
        let wrongVisitor = try #require(Parser.parse(source: wrongSource)
            .statements.first?.item.as(DeclSyntax.self))
        let selfConsistentWrites = writes.map {
            (id: $0.id, slot: $0.slot, value: $0.id == write.id ? replacement : $0.value)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionWriteOutput(wrongVisitor, action: action.body, program: program,
                stateFields: emitter.stateMemberNames, parts: selfConsistentWrites)
        }
    }
}
