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

    @Test("a repeated default-start argument highlights the second argument")
    func duplicateDefaultFieldLocation() throws {
        let source = """
        @TLAModel
        struct Counter {
            private(set) var count: Int = 0
            static var initial: State { .init(count: 1, count: 2) }
            @Action mutating func stay() throws { try #when(true) }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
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
        @TLAModel
        struct InvalidModel {
            private(set) var value: TLAValue = 0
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
        @TLAModel
        struct PayloadModel {
            enum Message\(declaresHashable ? ": Hashable" : "") { case payload(Int) }
            private(set) var message: Message = Message.payload(1)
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
        @TLAModel
        struct InvalidModel {
            struct Node: Hashable { var value: Int; var children: [Node] }
            private(set) var root: Node = Node(value: 0, children: [])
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
        @TLAModel
        struct InvalidModel {
            private(set) var items = []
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
            @TLAModel
            struct InvalidModel {
                \(members)
                private(set) var count = 0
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
        let source = Parser.parse(source: """
        @TLAModel
        struct InvalidModel {
            private(set) var count: Int = true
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

    @Test("Overlapping symmetry domains point to the second registration")
    func overlappingSymmetryDomainsPointToSecondRegistration() throws {
        let source = Parser.parse(source: """
        @TLAModel
        struct InvalidModel {
            enum Member: String, CaseIterable { case a, b }
            private(set) var value = 0
            @Symmetry var first: Set<Member> { Set(Member.allCases) }
            @Symmetry var second: Set<Member> { Set(Member.allCases) }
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
}
