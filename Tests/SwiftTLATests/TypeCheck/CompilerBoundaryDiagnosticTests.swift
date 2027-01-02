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
}
