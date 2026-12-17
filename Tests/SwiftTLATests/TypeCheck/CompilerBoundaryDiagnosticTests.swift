import CompilerFixtures
import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@testable import SwiftTLA

@Suite("Compiler boundary diagnostics")
struct CompilerBoundaryDiagnosticTests {
    @Test(arguments: [
        (CompiledOperation.add, 1, 2),
        (.convert, 0, 1),
        (.negate, 2, 1),
        (.recordLiteral(["value"]), 0, 1)
    ])
    func malformedOperandsAreRejectedBeforeCheckingChildren(_ operation: CompiledOperation, count: Int, expectedCount: Int) throws {
        let specification = TLASpec(name: "MalformedOperands", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let malformed = IRExpr(operation: operation,
            children: Array(repeating: .value(.integer(1)), count: count))
        do {
            _ = try checker.resolutionScope(malformed, expected: .int)
            Issue.record("An expression with the wrong operand count was checked")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.path.contains("expression.\(operation.diagnosticName)"))
            #expect(diagnostic.actual == "expected \(expectedCount) operands, found \(count)")
        }
    }

    @Test func aBinderRequiresADeclarationInItsCheckingScope() throws {
        let specification = TLASpec(name: "BinderOwnership", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let local = BinderID(ordinal: 0)
        let foreign = BinderID(ordinal: 1)
        let literal = IRExpr.value(.integer(1))
        let checked = try checker.resolutionScope(.letValue(local, literal, .boundValue(local)), expected: .int)
        #expect(checked.resultType == .int)
        do {
            _ = try checker.resolutionScope(.letValue(local, literal, .boundValue(foreign)), expected: .int)
            Issue.record("An expected type manufactured an undeclared binding")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("binding[1]"))
            #expect(diagnostic.actual == "no declaration for the binder in this scope")
        }
    }

    @Test("A local value cannot leak from one operand to its sibling")
    func aSiblingCannotReadAnExpiredBinding() throws {
        let specification = TLASpec(name: "ExpiredBinding", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let outer = BinderID(ordinal: 0)
        let shadow = BinderID(ordinal: 1)
        let first = IRExpr.letValue(shadow, .value(.integer(2)), .boundValue(shadow))
        func expression(read: BinderID) -> IRExpr {
            .letValue(outer, .value(.integer(1)), .tupleLiteral([first, .boundValue(read)]))
        }
        let pair = CompiledValueType.tuple([.int, .int])
        let checked = try checker.resolutionScope(expression(read: outer), expected: pair)
        #expect(checked.resultType == pair)
        #expect(checked.children[1].children.map(\.operation) == [.letValue(shadow), .boundValue(outer)])

        do {
            _ = try checker.resolutionScope(expression(read: shadow), expected: pair)
            Issue.record("The second operand read the first operand's expired declaration")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("binding[1]"))
            #expect(diagnostic.actual == "no declaration for the binder in this scope")
        }
    }

    @Test func aRequiredCollectionElementTypeRemainsUnresolvedWithoutContext() throws {
        let specification = TLASpec(name: "UnresolvedOperands", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let empty = IRExpr.setLiteral([])
        do {
            _ = try checker.resolutionScope(empty, expected: nil)
            Issue.record("An untyped set reached the resolved operand boundary")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path == "nativeMachine.resolution")
        }
        #expect(try checker.resolutionScope(empty, expected: .set(.int)).resultType == .set(.int))
    }

    @Test("The resolved conversion checks both endpoint types of an actual projected enum read")
    func wrongConversionEndpointsAreRejected() throws {
        let model = try compiledFixture(EvaluatedNumericEnumProjectionFixture.self, in: "EvaluatedNumericEnumProjectionFixture.swift")
        var pending: [IRExpr] = []
        for action in model.program.behavior.actions {
            _ = action.traverse(mode: .read, observe: { _, _ in }) { expression, _, _ in
                pending.append(expression)
                return expression
            }
        }
        var projection: IRExpr?
        while let operand = pending.popLast() {
            if case .convert = operand.operation, operand.resultType == .int,
               case .named = operand.computationType {
                projection = operand
                break
            }
            pending.append(contentsOf: operand.children)
        }
        let conversion = try #require(projection)
        let source = try #require(conversion.children.first)
        let types = try CompiledTypeContext(enums: model.program.enums, formalNames: [:])
        var checks: [ResolvedProjectionPair: ResolvedReadProjection] = [:]
        try conversion.validateResolvedConversion(from: source, in: types, checks: &checks)

        let wrongSource = IRExpr(operation: source.operation, resultType: .bool, children: source.children)
        let wrongDestination = IRExpr(operation: .convert, resultType: .string, children: [source])
        for (result, child) in [(conversion, wrongSource), (wrongDestination, source)] {
            do {
                try result.validateResolvedConversion(from: child, in: types, checks: &checks)
                Issue.record("An unsupported conversion escaped the resolver guard")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "nativeMachine.conversion")
                #expect(diagnostic.actual == "cannot convert checked \(child.resultType.swiftType) to \(result.resultType.swiftType)")
            }
        }
    }

    @Test("The model compiler refuses an incompatible arithmetic read or assignment target", arguments: [false, true])
    func modelCompilationRejectsWrongConversionContext(changeSource: Bool) throws {
        let file = testSourceFile("EvaluatedNumericEnumProjectionFixture.swift")
        let original = try String(contentsOf: file, encoding: .utf8)
        let mutant = if changeSource {
            original.replacingOccurrences(of: "enum Number: Int", with: "enum Number: String")
                .replacingOccurrences(of: "case one = 1", with: #"case one = "one""#)
                .replacingOccurrences(of: "case seven = 7", with: #"case seven = "seven""#)
        } else {
            original.replacingOccurrences(of: "var sum: Int = 0", with: #"var sum: String = "unset""#)
        }
        try #require(mutant != original)
        do {
            _ = try CompiledModel(fixtureSource: mutant, declarationNamed: "EvaluatedNumericEnumProjectionFixture")
            Issue.record("An arithmetic action with an incompatible source or target type compiled")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.path.contains("actions.advance"), "\(diagnostic)")
        }
    }

    @Test("a repeated default-start argument highlights the second argument")
    func duplicateDefaultFieldLocation() throws {
        let source = """
        enum Counter {
            struct State {
                var count: Int
                static var initial: Self { .init(count: 1, count: 2) }
            }
            enum Action: String, CaseIterable, Sendable { case stay }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.stay) { state.count.set(state.count) }
                }
            }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        let duplicate = try #require(source.range(of: "count: 2"))
        let offset = source[..<duplicate.lowerBound].utf8.count
        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A repeated State.initial argument compiled")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message == "Name each initial State field once.")
            #expect(diagnostic.sourceSpan.location == .utf8Offset(offset))
            #expect(parserDiagnostic(diagnostic, in: declaration).node.positionAfterSkippingLeadingTrivia.utf8Offset == offset)
        }
    }

    @Test("Raw formal values cannot become generated Swift state")
    func rawFormalStateTypePointsToDeclaration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            struct State { var value: TLAValue = 0 }
            static var spec: TLASpec { #spec(State.self) { _ in } }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let rawType = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == "TLAValue" })
        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("A raw formal value must not become generated Swift state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.sourceOffset == rawType.positionAfterSkippingLeadingTrivia.utf8Offset)
            #expect(diagnostic.actual.contains("raw TLAValue"))
        }
    }

    /// An enum with payloads is model state when it declares Hashable, so Swift derives its structural equality.
    @Test("Payload enum state requires Hashable and diagnoses its absence at the state type", arguments: [false, true])
    func payloadEnumStateRequiresHashable(declaresHashable: Bool) throws {
        let source = Parser.parse(source: """
        struct PayloadModel {
            enum Message\(declaresHashable ? ": Hashable" : "") { case payload(Int) }
            struct State { var message: Message = Message.payload(1) }
            static var spec: TLASpec { #spec(State.self) { _ in } }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        if declaresHashable {
            let program = try ModelSourceCompiler.parseAndVerify(model).program
            let field = try #require(program.layout.variables.first { $0.declaration.name == "message" })
            #expect(program.variableTypes[field.id] == .named("Message"))
            return
        }
        let fieldType = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .filter { $0.text == "Message" }.dropFirst().first)

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("An enum with payloads and no Hashable must not become generated state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.sourceOffset == fieldType.positionAfterSkippingLeadingTrivia.utf8Offset)
            #expect(diagnostic.actual.contains("Message"))
            #expect(diagnostic.actual.contains("declares Hashable"))
        }
    }

    /// A struct that holds itself is not supported yet: its fields are expanded in place.
    @Test("Recursive struct state points to its type")
    func recursiveStructStatePointsToType() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            struct Node: Hashable { var value: Int; var children: [Node] }
            struct State { var root: Node = Node(value: 0, children: []) }
            static var spec: TLASpec { #spec(State.self) { _ in } }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("A recursive struct must not become generated state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.actual.contains("recursive Swift record"))
            #expect(diagnostic.path.contains("Node"))
        }
    }

    @Test("Unresolved collection state points to its empty initializer")
    func unresolvedCollectionStatePointsToInitializer() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            struct State { var items = [] }
            static var spec: TLASpec { #spec(State.self) { _ in } }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let field = try #require(source.tokens(viewMode: .sourceAccurate)
            .first { $0.text == "items" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("An empty collection without element type must not become generated state")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.sourceSpan.location == .utf8Offset(
                field.positionAfterSkippingLeadingTrivia.utf8Offset))
            #expect(diagnostic.message.contains("Give the field a type"))
        }
    }

    @Test("Explicit unsupported enum raw values are rejected")
    func explicitUnsupportedEnumRawValueIsRejected() throws {
        let source = Parser.parse(source: """
        struct Model {
            enum Phase: Int, FiniteTLAValueDomain {
                case waiting = true
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))

        do {
            _ = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
            Issue.record("Expected an explicit unsupported enum raw value to fail.")
        } catch let error as ModelMacroError {
            #expect(error == .invalidEnumRawValue(typeName: "Phase", caseName: "waiting"))
        }
    }

    @Test("Unsupported enum declarations diagnose the offending source")
    func unsupportedEnumDeclarationsPointToSource() throws {
        for (members, tokenName, occurrence) in [
            ("enum Phase: String, CaseIterable, FiniteTLAValueDomain { case first; static let finiteValues = makeDomain() }", "finiteValues", 0),
            ("enum Phase: String, TLAValueType { case first; var tlaValue: TLAValue { encode(rawValue) } }", "tlaValue", 0),
            ("enum Phase: String, TLAValueType { case first = \"same\", second = \"same\" }", "second", 0),
            ("enum Phase: String, TLAValueType { case first; case first }", "first", 1),
            ("enum Other: Int, TLAValueType { case first = 1 }; enum Phase: Int, TLAValueType { case first = true }", "first", 1),
            ("enum Phase: String, TLAValueType { case first }; enum Phase: String, TLAValueType { case second }", "Phase", 1)
        ] {
            let source = Parser.parse(source: """
            struct InvalidModel {
                \(members)
                static var spec: TLASpec { #spec {} }
            }
            """)
            let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let token = try #require(Array(model.tokens(viewMode: .sourceAccurate))
                .filter { $0.text == tokenName }.dropFirst(occurrence).first)

            do {
                _ = try ModelSourceCompiler.parseAndVerify(model)
                Issue.record("Unsupported enum declaration must fail")
            } catch let error as ModelMacroError {
                let diagnostic = modelMacroDiagnostic(error, in: model)
                #expect(diagnostic.node.positionAfterSkippingLeadingTrivia == token.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("Source diagnostics preserve structured parser facts")
    func sourceDiagnosticPreservesParserFacts() {
        let diagnostic = SourceParseDiagnostic(
            code: .unsupportedLanguageConstruct,
            message: "Algorithm declaration 'UnsupportedAlgorithm' is not supported.",
            source: "UnsupportedAlgorithm()",
            sourcePath: ["TLAModel", "spec", "UnsupportedAlgorithm"],
            sourceSpan: .init(location: .utf8Offset(24), utf8Length: 19),
            expected: "a supported Algorithm declaration",
            actual: "unknown Algorithm declaration 'UnsupportedAlgorithm'",
            nextSafeAction: "Use a declaration supported by Algorithm."
        )

        let rendered = diagnostic.renderedMessage
        #expect(rendered.contains("Code: unsupported-language-construct"))
        #expect(rendered.contains("TLAModel.spec.UnsupportedAlgorithm"))
        #expect(rendered.contains("UTF-8 offset 24"))
        #expect(rendered.contains("a supported Algorithm declaration"))
        #expect(rendered.contains("unknown Algorithm declaration 'UnsupportedAlgorithm'"))
        #expect(rendered.contains("Use a declaration supported by Algorithm."))
    }

    @Test("Macro diagnostics preserve structured parser facts")
    func macroDiagnosticEmitsParserFacts() {
        let diagnostic = SourceParseDiagnostic(
            code: .unsupportedLanguageConstruct,
            message: "Algorithm declaration 'UnsupportedAlgorithm' is not supported.",
            source: "UnsupportedAlgorithm()",
            sourcePath: ["TLAModel", "spec", "UnsupportedAlgorithm"],
            sourceSpan: .init(location: .utf8Offset(24), utf8Length: 19),
            expected: "a supported Algorithm declaration",
            actual: "unknown Algorithm declaration 'UnsupportedAlgorithm'",
            nextSafeAction: "Use a declaration supported by Algorithm."
        )
        let source = Parser.parse(source: "struct Example {}")
        guard let declaration = source.statements.first?.item.as(StructDeclSyntax.self) else {
            Issue.record("Expected a struct declaration for macro diagnostic anchoring.")
            return
        }

        let emitted = parserDiagnostic(diagnostic, in: declaration).message
        let requiredFacts = [
            "Code: unsupported-language-construct",
            "Where: TLAModel.spec.UnsupportedAlgorithm, UTF-8 offset 24, length 19.",
            "Expected: a supported Algorithm declaration.",
            "Actual: unknown Algorithm declaration 'UnsupportedAlgorithm'.",
            "Next safe action: Use a declaration supported by Algorithm."
        ]

        #expect(requiredFacts.allSatisfy(emitted.contains))
    }

    @Test("A generated value type error points to the offending state declaration")
    func generatedTypeErrorPointsToStateDeclaration() throws {
        for (fields, body) in [
            ("struct State { var count: Int = true }", "#spec(State.self) { _ in }"),
            ("", """
            #spec {
                let counter = Algorithm(scoped: { scope in
                    Each(Control.all, scoped: { _, process in
                        let count: LocalVariable<Int> = process.localVar(initial: true)
                        Do(Control.advance) { Stop() }
                    })
                })
            }
            """)
        ] {
            let source = Parser.parse(source: """
            struct InvalidModel {
                enum Control: String, CaseIterable, FiniteTLAValueDomain {
                    case advance
                }
                \(fields)
                static var spec: TLASpec {
                    \(body)
                }
            }
            """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let count = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == "count" })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("A Boolean initializer must not satisfy an integer state declaration")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.contains("variables.count"))
                #expect(diagnostic.sourceOffset == count.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == count.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("A mutable process population points to its domain")
    func mutableProcessPopulationPointsToDomain() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case idle, advance }
            static var spec: TLASpec {
                #spec {
                    let members = Var<Set<Int>>("members")
                    Variable(members, Set<Int>([0]))
                    let algorithm = Algorithm(scoped: { scope in
                        Each(Set<Int>([1])) { _ in
                            Do(Step.idle) { Skip() }
                        }
                        Each(members) { _ in
                            Do(Step.advance) { Skip() }
                        }
                    })
                }
            }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let domain = try #require(source.tokens(viewMode: .sourceAccurate)
            .filter { $0.text == "members" }.last)

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("A process population cannot depend on mutable state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("processes[1].domain"))
            #expect(diagnostic.expected == "an immutable process population")
            #expect(diagnostic.actual == "a domain that reads state or action enabledness")
            #expect(diagnostic.sourceOffset == domain.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("Generated action type errors point to their labeled step")
    func generatedActionTypeErrorPointsToStep() throws {
        for (body, action) in [
            ("Do(Step.advance) { Assign(count, to: true) }", "actions.advance"),
            ("""
            Procedure(ProcedureName.helper) {
                Do(Step.advance) { Assign(count, to: true); Return() }
            }
            Do(Step.start) { Call(ProcedureName.helper) }
            Do(Step.finished) { Stop() }
            """, "actions.procedure.helper.advance")
        ] {
            let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case start, advance, finished }
            enum ProcedureName: String, CaseIterable, FiniteTLAValueDomain { case helper }
            static var spec: TLASpec {
                #spec {
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let algorithm = Algorithm(scoped: { scope in
                        \(body)
                    })
                }
            }
        }
        """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let step = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == "Do" })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("A Boolean action value must not update an integer state")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.contains(action))
                #expect(diagnostic.sourceOffset == step.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == step.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("A duplicate procedure diagnostic points to the second declaration")
    func duplicateProcedurePointsToSecondDeclaration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Routine: String, CaseIterable, FiniteTLAValueDomain { case scan }
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case start, first, second, finished }
            static var spec: TLASpec {
                #spec {
                    let algorithm = Algorithm {
                        Procedure(Routine.scan) { Do(Step.first) { Return() } }
                        Procedure(Routine.scan) { Do(Step.second) { Return() } }
                        Do(Step.start) { Call(Routine.scan) }
                        Do(Step.finished) { Stop() }
                    }
                }
            }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let duplicate = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .filter { $0.text == "Procedure" }.last)

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("A duplicate procedure must fail at its second declaration")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("Procedure 'scan' is declared more than once"))
            #expect(diagnostic.sourceSpan.location == .utf8Offset(
                duplicate.positionAfterSkippingLeadingTrivia.utf8Offset))
            let emitted = parserDiagnostic(diagnostic, in: model)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == duplicate.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("Generated property type errors point to their predicate registration")
    func generatedPropertyTypeErrorPointsToRegistration() throws {
        for (handle, insideAlgorithm, path) in [
            ("Invariant", false, "invariants.Claim"),
            ("Reachable", false, "reachabilityProperties.Claim"),
            ("Invariant", true, "invariants.Claim"),
            ("Eventually", false, "temporalProperties.Claim"),
            ("Eventually", true, "temporalProperties.Claim")
        ] {
            let propertySource = "let Claim = " + handle + (handle == "Eventually" ? "(1)" : " { 1 }")
            let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case advance }
            static var spec: TLASpec {
                #spec {
                    \(insideAlgorithm ? "" : propertySource)
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let algorithm = Algorithm(scoped: { scope in
                        Do(Step.advance) { Stop() }
                        \(insideAlgorithm ? propertySource : "")
                    })
                }
            }
        }
        """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let registration = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == handle })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("An integer predicate must not satisfy a Boolean property")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.contains(path))
                #expect(diagnostic.sourceOffset == registration.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == registration.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("Generated refinement errors point to the mapping or declaration")
    func generatedRefinementErrorsPointToSource() throws {
        for (mappings, token, path) in [
            ("[.init(Var<Int>(\"value\"), from: true)]", "true", "refinements.Refines.mappings.value"),
            ("[]", "Refinement", "refinements.Refines.mappings")
        ] {
            let source = Parser.parse(source: """
        struct InvalidModel {
            static var spec: TLASpec {
                #spec { scope in
                    let abstract = TLASpec("Abstract") {
                        let value = Var<Int>("value")
                        Variable(value, 0)
                        SwiftTLA.Action("stay") { value.stays }
                    }
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let target = Instance("Target", of: abstract)
                    target
                    let Refines = Refinement(instance: target,
                        mappings: \(mappings))
                    Refines
                }
            }
        }
        """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let location = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == token })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("An incompatible or missing refinement mapping must fail compilation")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.contains(path))
                #expect(diagnostic.sourceOffset == location.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == location.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("Generated refinement parameter errors point to their binding value")
    func generatedRefinementParameterErrorPointsToBinding() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case stay }
            static var spec: TLASpec {
                #spec { scope in
                    let N = scope.parameter(as: Int.self, in: Int.all)
                    let tpos = Var<Int>("tpos")
                    Variable(tpos, 0)
                    Do(Step.stay) { Assign(tpos, to: tpos) }
                    let TD = Instance(of: AbstractModel.self) {
                        Bind(\\.N, to: tpos)
                    }
                    Refinement("TDSpec", instance: TD) {
                        Map(\\.value, from: tpos)
                    }
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let value = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .filter { $0.text == "tpos" }.dropLast().last)

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A generated abstract parameter cannot read concrete state")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .stateDependentRefinementParameter)
            #expect(diagnostic.path == "generatedModelInstances.TD.bindings.N")
            #expect(diagnostic.sourceOffset == value.positionAfterSkippingLeadingTrivia.utf8Offset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == value.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("Generated instance identity conflicts point to its declaration")
    func generatedInstanceIdentityConflictPointsToDeclaration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case TD }
            static var spec: TLASpec {
                #spec { scope in
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let advance = Do(Step.TD) { Assign(count, to: count + 1) }
                    let TD = Instance(of: AbstractModel.self) {
                        Bind(\\.N, to: 1)
                    }
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let instanceBinding = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .filter { $0.text == "TD" }.dropFirst(2).first)

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A generated instance must not reuse an action identity")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateRefinement)
            #expect(diagnostic.path == "generatedModelInstances.TD")
            #expect(diagnostic.sourceOffset == instanceBinding.positionAfterSkippingLeadingTrivia.utf8Offset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == instanceBinding.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("Invalid Instance arguments point to the supplied expression")
    func invalidInstanceArgumentPointsToExpression() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            static var spec: TLASpec {
                #spec { scope in
                    let abstract = TLASpec("Abstract") {
                        let value = Var<Int>("Value")
                        Variable(value, 0)
                    }
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let target = Instance("Target", of: abstract, with: [
                        ModuleArgument("Value", value: Unsupported())
                    ])
                    target
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let invalidValue = try #require(source.tokens(viewMode: .sourceAccurate)
            .first { $0.text == "Unsupported" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("An unsupported Instance argument must fail compilation")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.sourceSpan.location == .utf8Offset(
                invalidValue.positionAfterSkippingLeadingTrivia.utf8Offset))
            let emitted = parserDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == invalidValue.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("An unknown formal dependency points to its name")
    func unknownFormalDependencyPointsToName() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            static var spec: TLASpec {
                #spec { scope in
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    FormalDefinition("Refines", parameters: [], body: true, dependsOn: ["Missing"])
                }
            }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let missing = try #require(source.description.range(of: "\"Missing\""))
        let missingOffset = source.description[..<missing.lowerBound].utf8.count

        do {
            _ = try ModelSourceCompiler.parseAndVerify(model)
            Issue.record("An undeclared formal dependency must fail compilation")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedDirectModuleDependency)
            #expect(diagnostic.path == "definitions.Refines.dependencies.Missing")
            #expect(diagnostic.sourceOffset == missingOffset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: model)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia.utf8Offset == missingOffset)
        }
    }

    @Test("Parameter and checking-register type errors point to their declarations")
    func typedInputErrorsPointToDeclarations() throws {
        for (input, name, path) in [
            ("let enabled = scope.parameter(as: Bool.self, in: Set<Int>([1]))", "enabled", "parameters.enabled"),
            ("let freeze = scope.checkingRegister(as: Int.self, initial: false)", "freeze", "checkingRegisters.freeze")
        ] {
            let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case advance }
            static var spec: TLASpec {
                #spec { scope in
                    \(input)
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let counter = Algorithm(scoped: { scope in
                        Do(Step.advance) { Stop() }
                    })
                }
            }
        }
        """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let inputName = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == name })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(declaration)
                Issue.record("An incompatible input value must fail at its declaration")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.contains(path))
                #expect(diagnostic.sourceOffset == inputName.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == inputName.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("Constraint and assumption type errors point to their predicates")
    func booleanModelPredicatesPointToSource() throws {
        for (declaration, algorithmPredicate, token, path, clause) in [
            ("Constraint(1)", "", "Constraint", "constraint", 0),
            ("Constraint(true)\nConstraint(1)", "", "Constraint", "constraint", 1),
            ("Assume(1)", "", "Assume", "assume", 0),
            ("Assume(true)\nAssume(1)", "", "Assume", "assume", 1),
            ("", "StateConstraint(1)", "StateConstraint", "constraint", 0),
            ("", "StateConstraint(true)\nStateConstraint(1)", "StateConstraint", "constraint", 1)
        ] {
            let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case advance }
            static var spec: TLASpec {
                #spec {
                    \(declaration)
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let algorithm = Algorithm(scoped: { scope in
                        \(algorithmPredicate)
                        Do(Step.advance) { Stop() }
                    })
                }
            }
        }
        """)
            let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let predicate = try #require(Array(source.tokens(viewMode: .sourceAccurate)).last { $0.text == token })

            do {
                _ = try ModelSourceCompiler.parseAndVerify(model)
                Issue.record("An integer predicate must not satisfy a Boolean model condition")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.hasPrefix("nativeMachine.\(path)[\(clause)] → "))
                #expect(diagnostic.sourceOffset == predicate.positionAfterSkippingLeadingTrivia.utf8Offset)
                let emitted = modelCompilationDiagnostic(diagnostic, in: model)
                #expect(emitted.node.positionAfterSkippingLeadingTrivia == predicate.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    @Test("An incompatible scenario binding points to its supplied value")
    func incompatibleScenarioBindingPointsToValue() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable, FiniteTLAValueDomain { case advance }
            static var spec: TLASpec {
                #spec { scope in
                    let limit = scope.parameter(as: Int.self, in: 0...3)
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let counter = Algorithm(scoped: { scope in
                        Do(Step.advance) { Stop() }
                    })
                    Validation("Invalid") { Bind(limit, to: true) }
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let suppliedValue = try #require(source.tokens(viewMode: .sourceAccurate).first { $0.text == "true" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A Boolean value must not satisfy an integer scenario parameter")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("validation.Invalid"))
            #expect(diagnostic.sourceOffset == suppliedValue.positionAfterSkippingLeadingTrivia.utf8Offset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == suppliedValue.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("A missing scenario binding points to its Validation declaration")
    func missingScenarioBindingPointsToDeclaration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            static var spec: TLASpec {
                #spec { scope in
                    let limit = scope.parameter(as: Int.self, in: 0...3)
                    let count = Var<Int>("count")
                    Variable(count, 0)
                    let incomplete = Validation {}
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let binding = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .first { $0.text == "incomplete" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A required parameter binding must not be omitted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "validation.incomplete")
            #expect(diagnostic.sourceOffset == binding.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("Unsupported scenario symmetry points to the selected handle")
    func temporalScenarioSymmetryPointsToSelection() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Member: String, CaseIterable, FiniteTLAValueDomain { case a, b }
            static var spec: TLASpec {
                #spec { scope in
                    let value = Var<Int>("value")
                    Variable(value, 0)
                    let members = Symmetry(Set(Member.all))
                    Eventually("progress", value == 1)
                    let check = Validation {}.usingSymmetry(members)
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let selected = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .last { $0.text == "members" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("Temporal checking with selected symmetry must fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedSymmetryReduction)
            #expect(diagnostic.path == "validation.check.symmetry")
            #expect(diagnostic.sourceOffset == selected.positionAfterSkippingLeadingTrivia.utf8Offset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == selected.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("Overlapping symmetry domains point to the second registration")
    func overlappingSymmetryDomainsPointToSecondRegistration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Member: String, CaseIterable, FiniteTLAValueDomain { case a, b }
            static var spec: TLASpec {
                #spec { scope in
                    let value = Var<Int>("value")
                    Variable(value, 0)
                    let first = Symmetry(Set(Member.all))
                    let second = Symmetry(Set(Member.all))
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let registration = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .last { $0.text == "second" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("Overlapping symmetry domains must fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidSymmetryDeclaration)
            #expect(diagnostic.path == "symmetrySets[1].values")
            #expect(diagnostic.sourceOffset == registration.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("A fairness profile with initial-and-next checking points to its selection")
    func fairnessProfileBehaviorPointsToSelection() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable { case ncs }
            static var spec: TLASpec {
                #spec { scope in
                    let algorithm = Algorithm(scoped: { scope in
                        Each(Set<Int>([0]), fairness: .weak) { _ in
                            Do(Step.ncs) { Goto(Step.ncs) }
                        }
                    })
                    let profile = FairnessProfile(excluding: [Step.ncs])
                    let check = Validation {}.usingFairness(profile).behavior(.initialAndNext)
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let selected = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .last { $0.text == "profile" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("A fairness profile requires specification behavior")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "validation.check.fairness")
            #expect(diagnostic.sourceOffset == selected.positionAfterSkippingLeadingTrivia.utf8Offset)
            let emitted = modelCompilationDiagnostic(diagnostic, in: declaration)
            #expect(emitted.node.positionAfterSkippingLeadingTrivia == selected.positionAfterSkippingLeadingTrivia)
        }
    }

    @Test("An invalid fairness profile points to its declaration")
    func invalidFairnessProfilePointsToDeclaration() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Step: String, CaseIterable { case ncs, other }
            static var spec: TLASpec {
                #spec {
                    let algorithm = Algorithm(scoped: { scope in
                        Each(Set<Int>([0]), fairness: .weak) { _ in
                            Do(Step.ncs) { Goto(Step.ncs) }
                        }
                    })
                    let profile = FairnessProfile(excluding: [Step.other])
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let profile = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .first { $0.text == "profile" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("An exclusion outside the process fairness group must fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedFairnessProfile)
            #expect(diagnostic.path == "fairnessProfiles.profile")
            #expect(diagnostic.actual == "other")
            #expect(diagnostic.sourceOffset == profile.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("A refinement selected with symmetry points to the scenario selection")
    func refinementScenarioSymmetryPointsToSelection() throws {
        let source = Parser.parse(source: """
        struct InvalidModel {
            enum Member: String, CaseIterable, FiniteTLAValueDomain { case a, b }
            enum Step: String, CaseIterable { case stay }
            static var spec: TLASpec {
                #spec { scope in
                    let abstract = TLASpec("Abstract") {
                        let value = Var<Int>("value")
                        Variable(value, 0)
                        SwiftTLA.Action("stay") { value.stays }
                    }
                    let value = Var<Int>("value")
                    Variable(value, 0)
                    Do(Step.stay) { Assign(value, to: value) }
                    let target = Instance("Abstract", of: abstract)
                    target
                    let Refines = Refinement(instance: target,
                        mappings: [.init(Var<Int>("value"), from: value)])
                    Refines
                    let members = Symmetry(Set(Member.all))
                    members
                    let check = Validation {}.usingSymmetry(members)
                    check
                }
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let selected = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .last { $0.text == "members" })

        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
            Issue.record("Refinement checking with selected symmetry must fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedSymmetryReduction)
            #expect(diagnostic.path == "validation.check.symmetry")
            #expect(diagnostic.actual == "Refines")
            #expect(diagnostic.sourceOffset == selected.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    @Test("Parser diagnostics prevent partial compilation")
    func parserDiagnosticPreventsPartialCompilation() throws {
        let closure = try #require(
            Parser.parse(source: """
            {
                let rejected = Algorithm(label: "Rejected") {
                    UnsupportedAlgorithmConstruct()
                }
            }
            """).statements.first?.item.as(ClosureExprSyntax.self)
        )
        let parsed = ModelParser.parseSpecClosure(named: "Rejected", closure)

        #expect(parsed.sourceAlgorithms.isEmpty)
        #expect(parsed.diagnostics.count == 1)
        let expectedDiagnostic = try #require(parsed.diagnostics.first)
        #expect(expectedDiagnostic.code == .unsupportedLanguageConstruct)
        #expect(expectedDiagnostic.source == "UnsupportedAlgorithmConstruct()")
        #expect(expectedDiagnostic.sourcePath == ["Algorithm", "UnsupportedAlgorithmConstruct"])
        #expect(expectedDiagnostic.sourceSpan.location != .unavailable)
        #expect(expectedDiagnostic.sourceSpan.utf8Length == expectedDiagnostic.source.utf8.count)
        #expect(expectedDiagnostic.expected == "a supported Algorithm declaration")
        #expect(expectedDiagnostic.actual == "unknown Algorithm declaration 'UnsupportedAlgorithmConstruct'")
        #expect(expectedDiagnostic.nextSafeAction == "Use a declaration supported by Algorithm.")

        let imported = TLASpec("ImportingRejected") { Import(parsed) }
        for specification in [
            parsed,
            imported,
            TLASpec("TransitiveImport") { Import(imported) },
            TLASpec("InstantiatingRejected") { Instance("RejectedInstance", of: parsed) }
        ] {
            do {
                _ = try specification.compile()
                Issue.record("A parser diagnostic must prevent compilation publication.")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic == expectedDiagnostic)
            } catch {
                Issue.record("Expected SourceParseDiagnostic, received \(error).")
            }
        }
    }

    @Test("Parser and result builder normalize repeated standard-module declarations")
    func standardModuleDeclarationsShareNormalization() throws {
        let closure = try #require(Parser.parse(source:
            "{ Extends(.sequences, .integers, .sequences) }"
        ).statements.first?.item.as(ClosureExprSyntax.self))
        let parsed = ModelParser.parseSpecClosure(named: "StandardModules", closure)
        let built = TLASpec("StandardModules") {
            Extends(.sequences, .integers, .sequences)
        }
        #expect(parsed.extendsModules == built.extendsModules)
        #expect(try parsed.compile().identity == built.compile().identity)
    }

    @Test("Parser and result builder produce the same compilation identity")
    func parserAndResultBuilderShareCompilationIdentity() throws {
        let source = """
        {
            let count = Var<Int>("count")
            Variable(count, 0)
            let IdentityAlgorithm = Algorithm(scoped: { scope in
                Do(TestControlLabel.increment) {
                    Assign(count, to: count + 1)
                    Stop()
                }
            })
            IdentityAlgorithm
        }
        """
        let closure = try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
        let parsed = ModelParser.parseSpecClosure(named: "IdentityAlgorithm",
            closure,
            sourceTypes: .init(enums: [SourceEnum(
                typeName: "TestControlLabel",
                cases: [("increment", .string("increment"))]
            )])
        )
        let parsedCompilation = try parsed.compile()
        let resultBuilderCompilation = try TLASpec("IdentityAlgorithm") {
            let count = Var<Int>("count")
            Variable(count, 0)
            Algorithm("IdentityAlgorithm", scoped: { scope in
                Do(TestControlLabel.increment) {
                    Assign(count, to: count + 1)
                    Stop()
                }
            })
        }.compile()

        #expect(parsed.diagnostics.isEmpty)
        #expect(parsedCompilation.identity == resultBuilderCompilation.identity)
    }

    @Test("Bound algorithm and validation use their Swift binding identities")
    func boundBuildersUseSwiftBindingIdentities() throws {
        let source = """
        {
            let count = Var<Int>("count")
            Variable(count, 0)
            let counter = Algorithm(scoped: { scope in
                Do(TestControlLabel.increment) {
                    Assign(count, to: count + 1)
                    Stop()
                }
            })
            counter
            let complete = Validation {}
            complete
        }
        """
        let labelledSource = source
            .replacingOccurrences(of: "Algorithm(scoped:", with: "Algorithm(label: \"Counter\", scoped:")
            .replacingOccurrences(of: "Validation {}", with: "Validation(label: \"Complete\") {}")
        let metadata = SourceTypeMetadata(enums: [SourceEnum(typeName: "TestControlLabel",
            cases: [("increment", .string("increment"))])])
        let closure = try #require(Parser.parse(source: source)
            .statements.first?.item.as(ClosureExprSyntax.self))
        let labelledClosure = try #require(Parser.parse(source: labelledSource)
            .statements.first?.item.as(ClosureExprSyntax.self))
        let parsed = ModelParser.parseSpecClosure(named: "BoundBuilders", closure, sourceTypes: metadata)
        let labelled = ModelParser.parseSpecClosure(named: "BoundBuilders", labelledClosure, sourceTypes: metadata)

        #expect(parsed.diagnostics.isEmpty)
        #expect(labelled.diagnostics.isEmpty)
        #expect(parsed.sourceAlgorithms.map(\.model.name) == ["counter"])
        #expect(parsed.validationScenarios.map(\.name) == ["complete"])
        #expect(try parsed.compile().identity == labelled.compile().identity)

        let inlineSource = source.replacingOccurrences(of: "let complete = Validation {}\n    complete",
            with: #"SwiftTLA.Validation("complete", label: "Complete") {}"#)
        let inlineClosure = try #require(Parser.parse(source: inlineSource)
            .statements.first?.item.as(ClosureExprSyntax.self))
        let inline = ModelParser.parseSpecClosure(named: "BoundBuilders", inlineClosure, sourceTypes: metadata)
        #expect(inline.diagnostics.isEmpty)
        #expect(inline.validationScenarios.map(\.displayLabel) == ["Complete"])
        #expect(try inline.compile().identity == parsed.compile().identity)
    }

    @Test("Implicit builder identities require immutable bindings and inline validation names are literal")
    func buildersRequireImmutableIdentityBindings() throws {
        for body in [
            "Algorithm {}",
            "Validation {}",
            "Algorithm(\"\") {}",
            "Algorithm(name) {}",
            "Validation(\"\") {}",
            "Validation(name) {}",
            "Validation(\"bad \\(name)\") {}",
            "let algorithm = Algorithm(\"Named\") {}",
            "let validation = Validation(\"Named\") {}",
            "let algorithm = Algorithm(_name: \"Faked\") {}",
            "let validation = Validation(_name: \"Faked\") {}",
            "var algorithm = Algorithm {}",
            "var validation = Validation {}"
        ] {
            let closure = try #require(Parser.parse(source: "{ \(body) }")
                .statements.first?.item.as(ClosureExprSyntax.self))
            let parsed = ModelParser.parseSpecClosure(named: "InvalidBinding", closure)

            #expect(parsed.diagnostics.count == 1)
            #expect(parsed.diagnostics[0].message.contains("immutable let binding"))
            #expect(parsed.diagnostics[0].sourceSpan.location != .unavailable)
            #expect(parsed.sourceAlgorithms.isEmpty)
            #expect(parsed.validationScenarios.isEmpty)
        }
    }

    @Test("External Swift rejects the removed specification macro and step builders")
    func macroRejectsInlineBuilders() throws {
        let build = try buildExternalConsumer("InvalidInlineSpecBuilder")

        #expect(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        #expect(errors.contains { $0.contains("main.swift:6:") && $0.contains("no macro named 'spec'") },
            "\(build.output)")
        for (line, name) in [(7, "Algorithm"), (8, "Algorithm"), (9, "Do"), (10, "Do")] {
            #expect(errors.contains { error in
                error.contains("main.swift:\(line):") && (
                    error.contains("cannot find '\(name)' in scope")
                    || error.contains("has no member named '\(name)'")
                    || (error.contains("'\(name)'") && error.contains("is inaccessible"))
                )
            }, "\(build.output)")
        }
        let retiredTypes = [
            "SpecBuilder", "SpecComponent", "VarDecl", "ActionDecl", "StateView",
            "FairnessCondition", "SymmetrySetDecl", "RefinementDecl", "ImportDecl", "FormalModuleParameter"
        ]
        for (index, name) in retiredTypes.enumerated() {
            #expect(errors.contains { error in
                error.contains("main.swift:\(index + 11):") && error.contains("'\(name)'")
                    && (error.contains("no type named") || error.contains("is inaccessible"))
            }, "\(build.output)")
        }
    }

    @Test("Builder display labels require nonempty literals")
    func builderDisplayLabelsRequireLiterals() throws {
        for body in [
            "let algorithm = Algorithm(label: \"\") {}",
            "let validation = Validation(label: \"\") {}",
            "let algorithm = Algorithm(label: \"bad \\(value)\") {}",
            "let validation = Validation(label: \"bad \\(value)\") {}"
        ] {
            let closure = try #require(Parser.parse(source: "{ \(body) }")
                .statements.first?.item.as(ClosureExprSyntax.self))
            let parsed = ModelParser.parseSpecClosure(named: "InvalidLabel", closure)

            #expect(parsed.diagnostics.count == 1)
            #expect(parsed.sourceAlgorithms.isEmpty)
            #expect(parsed.validationScenarios.isEmpty)
        }
    }

    @Test("An algorithm whose procedures are never called compiles and exports without them")
    func uncalledProceduresAreAcceptedAndNotExported() throws {
        let source = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct UncalledProcedureMachine {
            enum Step: String, CaseIterable { case start, enter, finish }
            enum Routine: String, CaseIterable { case unused }

            static var spec: TLASpec {
                #spec("UncalledProcedureMachine") {
                    let algorithm = Algorithm(label: "UncalledProcedureMachine", scoped: { scope in
                        Procedure(Routine.unused) {
                            Do(Step.enter) { Return() }
                        }
                        Do(Step.start) { Skip() }
                        Do(Step.finish) { Stop() }
                    })
                }
            }
        }
        """#
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UncalledProcedure-\(UUID().uuidString).swift")
        try source.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        // Like a definition nothing uses, a procedure no step calls is accepted and neither compiled nor exported.
        let model = try CompiledModel(fixtureContentsOf: url, declarationNamed: "UncalledProcedureMachine")
        #expect(model.specification.description.procedures.isEmpty)
        let module = try model.render().tlaBundle.root.tla
        #expect(!module.contains("enter") && !module.contains("stack"))
        #expect(module.contains("start =="))
    }
}
