import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLACompiler

@Suite struct ParameterizedWriteIdentityTests {
    private let fixture = "ParameterizedWriteIdentityFixtures.swift"

    @Test("Send and the successors agree on repeated writes")
    func repeatedWritesAndFailureOrder() throws {
        typealias Model = ParameterizedWrites
        let entry = try Model(configuredWith: .init())
        let before = entry.snapshot
        #expect(entry == .init(x: 0, y: 0, z: 0))

        let expected: [(Model.Action, Model)] = [
            (.advance(delta: 1), .init(x: 2, y: 1, z: 0)),
            (.distinct(delta: 1), .init(x: 2, y: 1, z: 0)),
            (.branch(delta: 1), .init(x: 3, y: 2, z: 0)),
            (.branch(delta: 2), .init(x: 5, y: 3, z: 0))
        ]
        for (action, state) in expected {
            let successors = try entry.successors(for: action)
            var trial = entry
            try trial.step(action)
            #expect(trial == state)
            #expect(successors.map(\.snapshot) == [trial.snapshot])
        }
        #expect(entry.snapshot == before)
    }

    @Test("Parameterized write rows keep each write and the copy reads the second equal write")
    func staleEqualWriter() throws {
        let file = testSourceFile(fixture)
        let source = try String(contentsOf: file, encoding: .utf8)
        let syntax = try declaration("ParameterizedWrites", in: source)
        let checked = try checkedModel(source: syntax.description, declaration: "ParameterizedWrites", file: file.path)
        let x = try #require(checked.fields.firstIndex { $0.name.swift == "x" })
        let y = try #require(checked.fields.firstIndex { $0.name.swift == "y" })
        let expectedStarts = ["advance": 1, "distinct": 0, "overflow": 1]
        for name in ["advance", "distinct", "overflow"] {
            let selected = try #require(checked.actions.first { $0.name.swift == name })
            try #require(selected.parameters.count == 1, "missing parameter for \(name)")
            let writes = selected.body.compactMap { statement -> (target: Int, value: SwiftTLACheckedModel.Expr)? in
                guard case .assign(let field, let value, _) = statement else { return nil }
                return (field.index, value)
            }
            try #require(writes.count == 4)
            #expect(writes.map(\.target) == [x, x, y, x])
            let first = try #require(expectedStarts[name])
            #expect(writes.prefix(2).map(\.value.kind) == [.int(first), .int(1)])
            // Each read sees the field as the writes before it left it: `y = x` reads the second write.
            #expect(writes[2].value.kind == .field(.init(x)))
            guard case .apply(.intAdd, let operands) = writes[3].value.kind else {
                Issue.record("Expected \(name) to add the parameter to y")
                continue
            }
            #expect(operands.map(\.kind) == [.field(.init(y)), .parameter(.init(0))])
        }
    }

    @Test("The direct scalar copy schedule preserves the assignment chain")
    func directCopyTwin() throws {
        let file = testSourceFile(fixture)
        let source = try String(contentsOf: file, encoding: .utf8)
        let syntax = try declaration("DirectCopyWrites", in: source)
        let checked = try checkedModel(source: syntax.description, declaration: "DirectCopyWrites", file: file.path)
        let x = try #require(checked.fields.firstIndex { $0.name.swift == "x" })
        let y = try #require(checked.fields.firstIndex { $0.name.swift == "y" })
        let first = try #require(checked.fields.firstIndex { $0.name.swift == "first" })
        let second = try #require(checked.fields.firstIndex { $0.name.swift == "second" })
        let process = try #require(checked.processes.first)
        try #require(process.steps.count == 1)
        let copyIndex = try #require(process.steps.first)
        let copy = checked.actions[copyIndex]
        #expect(copy.name.swift == "copy")
        try #require(copy.body.count == 5)
        guard case .when(let condition, _) = copy.body[0],
              case .apply(.equal, let positionCheck) = condition.kind,
              case .assign(let position, let finished, _) = copy.body[4] else {
            Issue.record("Expected the process guard and terminal update around the copy schedule")
            return
        }
        #expect(positionCheck.map(\.kind) == [.field(process.position), .enumCase(0, [])])
        #expect(position == process.position && finished.kind == .enumCase(1, []))
        for (statement, (target, read)) in zip(copy.body.dropFirst().dropLast(), [(x, second), (y, x), (first, y)]) {
            guard case .assign(let field, let rhs, _) = statement else {
                Issue.record("Expected the next scalar copy in the checked action")
                return
            }
            #expect(field.index == target)
            #expect(rhs.kind == .field(.init(read)))
        }

        let entry = try DirectCopyWrites(configuredWith: .init())
        let visited = try entry.successors(for: .copy).map(\.snapshot)
        var trial = entry
        try trial.step(.copy)
        #expect(trial.first == 1 && trial.second == 1 && trial.x == 1 && trial.y == 1)
        #expect(visited == [trial.snapshot])
    }

    private func declaration(_ name: String, in source: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name })
    }
}
