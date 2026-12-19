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
