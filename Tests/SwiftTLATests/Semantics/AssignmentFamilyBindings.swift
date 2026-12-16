import Foundation
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLACompiler

/// Decodes the four physical LET rows for the two straight-line copy actions.
/// Names come from each emitter independently. Read expectations use authored row positions.
struct AssignmentFamilyBindings {
    struct ReadEdit {
        let field: AssignmentFamilyExpectations.Field
        let actual: AssignmentFamilyExpectations.Writer
        let bytes: Range<Int>
        let firstBinder: String
    }

    let text: String
    let editByAction: [String: ReadEdit]

    func replacingReadWithFirstWrite() -> String {
        var bytes = Array(text.utf8)
        for edit in editByAction.values.sorted(by: { $0.bytes.lowerBound > $1.bytes.lowerBound }) {
            bytes.replaceSubrange(edit.bytes, with: edit.firstBinder.utf8)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static let actions = ["equalWrites", "differentWrites"]

    static func swift(_ text: String, actionOrdinal: (String) throws -> Int) throws -> Self {
        let parsed = try AuthoredSwiftSource.parse(text)
        let model = try #require(parsed.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let machine = try #require(model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let functions = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }

        var edits: [String: ReadEdit] = [:]
        for action in actions {
            let ordinal = try actionOrdinal(action)
            let step = try #require(functions.first { $0.name.text == "_step\(ordinal)" })
            let evaluate = try #require(step.body?.statements.compactMap { $0.item.as(FunctionDeclSyntax.self) }
                .first { $0.name.text == "evaluate" })
            let body = try #require(evaluate.body)
            let rows = body.statements.compactMap { statement -> (String, ExprSyntax)? in
                guard let binding = statement.item.as(VariableDeclSyntax.self)?.bindings.first,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                      name.hasPrefix("___atomic_"), let value = binding.initializer?.value else { return nil }
                return (name, value)
            }
            try #require(rows.count == 4)
            let names = rows.map(\.0)
            try #require(Set(names).count == 4)
            // Confirm which earlier capture is visible before interpreting the decisive operand.
            try #require(rows[1].1.trimmedDescription == names[0])
            let operand = rows[3].1
            let writer = try #require(names.prefix(3).firstIndex(of: operand.trimmedDescription))
            let bytes = operand.positionAfterSkippingLeadingTrivia.utf8Offset..<operand.endPositionBeforeTrailingTrivia.utf8Offset
            edits[action] = .init(field: .x, actual: .assignment(writer + 1), bytes: bytes, firstBinder: names[0])
        }
        return Self(text: text, editByAction: edits)
    }

    static func tla(_ text: String, actionName: (String) throws -> String) throws -> Self {
        let pattern = #/\bLET (__atomic_[A-Za-z0-9_]+) == ([^\r\n]+?) IN\b/#
        var edits: [String: ReadEdit] = [:]
        for action in actions {
            let header = "\n\(try actionName(action)) == "
            let definitionStart = try #require(text.range(of: header)).upperBound
            let definitionEnd = text[definitionStart...].firstIndex(of: "\n") ?? text.endIndex
            let rows = text[definitionStart..<definitionEnd].matches(of: pattern)
            try #require(rows.count == 4)
            let names = rows.map { $0.1 }
            try #require(Set(names).count == 4)
            try #require(rows[1].2 == names[0])
            let operand = rows[3].2
            let writer = try #require(names.prefix(3).firstIndex(of: operand))
            let from = text.utf8.distance(from: text.utf8.startIndex, to: operand.startIndex)
            let to = text.utf8.distance(from: text.utf8.startIndex, to: operand.endIndex)
            edits[action] = .init(field: .x, actual: .assignment(writer + 1), bytes: from..<to,
                firstBinder: String(names[0]))
        }
        return Self(text: text, editByAction: edits)
    }

    func read(in action: String) throws -> AssignmentFamilyExpectations.Read {
        let operand = try #require(editByAction[action])
        return .init(4, 1, operand.field, operand.actual)
    }
}
