import SwiftTLACheckedModel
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
    @Test("a repeated default-start argument highlights the second argument")
    func duplicateDefaultFieldLocation() throws {
        let source = """
        @TLAModel
        struct Counter {
            private(set) var count: Int = 0
            static var initial: Self { .init(count: 1, count: 2) }
            @Action mutating func stay() throws { try #when(true) }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let duplicate = try #require(source.range(of: "count: 2"))
        let offset = source[..<duplicate.lowerBound].utf8.count
        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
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
            _ = try ModelSourceCompiler.parseForExpansion(model).model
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
            let checked = try checkedModel(source: source.description, declaration: "PayloadModel")
            let field = try #require(checked.fields.first { $0.name.swift == "message" })
            guard case .enumeration(let message) = field.type else {
                Issue.record("message has type \(field.type)")
                return
            }
            #expect(message.name == "Message")
            return
        }
        let fieldType = try #require(Array(source.tokens(viewMode: .sourceAccurate))
            .filter { $0.text == "Message" }.dropFirst().first)

        do {
            _ = try ModelSourceCompiler.parseForExpansion(model).model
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
            _ = try ModelSourceCompiler.parseForExpansion(model).model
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
            _ = try ModelSourceCompiler.parseForExpansion(model).model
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
                _ = try ModelSourceCompiler.parseForExpansion(model).model
                Issue.record("Unsupported enum declaration must fail")
            } catch let error as ModelMacroError {
                let diagnostic = modelMacroDiagnostic(error, in: model)
                #expect(diagnostic.node.positionAfterSkippingLeadingTrivia == token.positionAfterSkippingLeadingTrivia)
            }
        }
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
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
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
        // The diagnostic points at the whole second registration, from its @Symmetry attribute.
        let registration = try #require(declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .last { $0.bindings.first?.pattern.trimmedDescription == "second" })

        do {
            _ = try ModelSourceCompiler.parseForExpansion(declaration).model
            Issue.record("Overlapping symmetry domains must fail")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidSymmetryDeclaration)
            #expect(diagnostic.path == "symmetrySets[1].values")
            #expect(diagnostic.sourceOffset == registration.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }
}
