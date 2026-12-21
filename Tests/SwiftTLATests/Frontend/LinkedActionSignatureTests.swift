import Foundation
import SwiftParser
import SwiftSyntax
import Testing
import enum SwiftTLAGateCore.Gate
@testable import SwiftTLACompiler

struct LinkedActionSignatureTests {
    private static func declaration(alias: String, result: String, returned: String) throws -> StructDeclSyntax {
        let source = """
            @TLAModel struct Receiver {
                \(alias)
                private(set) var count = 0

                @TLAName("Deliver") @Action mutating func deliver(@In(1...2) _ amount: Int, @In(3...4) by change: Int)\(result) {
                    count = amount + change
                    \(returned)
                }
            }
            """
        return try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
    }

    @Test(arguments: [
        ("", ""),
        ("", " -> Void"),
        ("", " -> Swift.Void"),
        ("", " -> ()"),
        ("typealias Completion = Void", " -> Completion"),
        ("typealias Completion = Swift.Void; typealias Ack = Completion", " -> Ack")
    ])
    func unitActionsDoNotPublishLinkedOperations(_ alias: String, _ result: String) throws {
        let declaration = try Self.declaration(alias: alias, result: result, returned: "")
        let checked = Gate.check(declaration: declaration)
        try #require(checked.diagnostics.isEmpty && checked.unresolved.isEmpty, "\(checked.diagnostics) \(checked.unresolved)")
        let model = try #require(checked.model)
        #expect(model.actions.count == 1)
        let action = try #require(model.actions.first)
        #expect(action.name.tla == "Deliver")
        #expect(action.result == nil)
        #expect(action.parameters.map(\.type) == [.int, .int])

        let expansion = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        #expect(expansion.authored.linkedOperations.isEmpty)
        let surface = expansion.model.surface
        let method = try #require(surface.authoredStruct?.actions["deliver"])
        #expect(method.resultType == nil)
        #expect(method.presentType == nil)
        #expect(method.labels == [nil, "by"])
        #expect(surface.actionCases == ["Deliver": .init(identifier: "deliver", labels: ["amount", "by"])])
        #expect(surface.actionCases["Deliver"]?.name == "deliver")
    }

    @Test(arguments: [
        "private(set) var completion: Completion = ()",
        "@Action mutating func update(@In([()]) ignored: Completion) { count += 1 }"
    ])
    func unitAliasesAreNotStateOrInputTypes(_ member: String) throws {
        let source = """
            @TLAModel struct Receiver {
                typealias Completion = Void
                private(set) var count = 0
                @Action mutating func deliver() -> Completion { count += 1 }
                \(member)
            }
            """
        let checked = Gate.check(source: source, file: "Receiver.swift")
        #expect(checked.models.isEmpty)
        let diagnostic = try #require(checked.diagnostics.first { $0.message == "The type `Completion` is not in the subset." },
            "\(checked.diagnostics)")
        let reference = try #require(source.range(of: ": Completion", options: .backwards))
        let start = source.utf8.distance(from: source.utf8.startIndex, to: reference.lowerBound) + 2
        #expect(diagnostic.span.utf8 == start..<(start + "Completion".utf8.count))
    }

    @Test(arguments: [
        ("", "Bool", "return true", false),
        ("", "Bool?", "return nil", true),
        ("typealias MaybeReply = Bool?", "MaybeReply", "return nil", true)
    ])
    func typedPayloadsPublishExactlyTheirAuthoredOperation(_ alias: String, _ type: String, _ returned: String, _ optional: Bool) throws {
        let declaration = try Self.declaration(alias: alias, result: " -> \(type)", returned: returned)
        let checked = Gate.check(declaration: declaration)
        try #require(checked.diagnostics.isEmpty && checked.unresolved.isEmpty, "\(checked.diagnostics) \(checked.unresolved)")
        let model = try #require(checked.model)
        #expect(model.actions.count == 1)
        let action = try #require(model.actions.first)
        #expect(action.name.tla == "Deliver")
        #expect(action.parameters.map(\.type) == [.int, .int])
        let result = try #require(action.result)
        #expect(result.type == (optional ? .optional(.bool) : .bool))
        #expect(result.kind == (optional ? .none : .bool(true)))

        let expansion = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked)
        #expect(expansion.authored.linkedOperations.map(\.name.text) == ["deliver"])
        let operation = try #require(expansion.authored.linkedOperations.first)
        #expect(operation.signature.returnClause?.type.trimmedDescription == type)
        let parameters = operation.signature.parameterClause.parameters
        #expect(parameters.map(\.firstName.text) == ["_", "by"])
        #expect(parameters.map { $0.secondName?.text } == ["amount", "change"])
        #expect(parameters.map(\.type.trimmedDescription) == ["Int", "Int"])
        let surface = expansion.model.surface
        let method = try #require(surface.authoredStruct?.actions["deliver"])
        #expect(method.resultType == type)
        #expect(method.presentType == (optional ? "Bool" : nil))
        #expect(method.labels == [nil, "by"])
        #expect(surface.actionCases == ["Deliver": .init(identifier: "deliver", labels: ["amount", "by"])])
        #expect(surface.actionCases["Deliver"]?.name == "deliver")
    }
}
