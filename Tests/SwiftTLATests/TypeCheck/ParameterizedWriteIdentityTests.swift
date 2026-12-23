import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

@Suite struct ParameterizedWriteIdentityTests {
    private let fixture = "ParameterizedWriteIdentityFixtures.swift"

    @Test("Send and the successors agree on repeated writes and disabled publication")
    func repeatedWritesAndFailureOrder() throws {
        typealias Model = ParameterizedWrites
        let entry = try Model.Machine.makeMachine()
        let before = entry.snapshot
        #expect(entry.state == .init(x: 0, y: 0, z: 0))

        let expected: [(Model.Action, Model.State)] = [
            (.advance(delta: 1), .init(x: 2, y: 1, z: 0)),
            (.distinct(delta: 1), .init(x: 2, y: 1, z: 0)),
            (.branch(delta: 1), .init(x: 3, y: 2, z: 0)),
            (.branch(delta: 2), .init(x: 5, y: 3, z: 0))
        ]
        for (action, state) in expected {
            let successors = try entry.successors(for: action)
            var trial = entry
            try trial.step(action)
            #expect(trial.state == state)
            #expect(successors.map(\.snapshot) == [trial.snapshot])
        }
        var trial = entry
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "false does not hold")) { try trial.step(.disabled(delta: Int.max - 1)) }
        #expect(trial.snapshot == before && entry.snapshot == before)
    }

    @Test("Parameterized write rows bind each write and the copy reads the second equal write")
    func staleEqualWriter() throws {
        let name = "ParameterizedWrites"
        let file = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let source = try declaration(name, in: file)
        let compilation = try ModelSourceCompiler.parseForExpansion(source).model
        let x = try field("x", in: compilation.program)
        let y = try field("y", in: compilation.program)
        let expectedStarts = ["advance": 1, "distinct": 0, "overflow": 1, "disabled": 1]
        for name in ["advance", "distinct", "overflow", "disabled"] {
            let selected = try action(name, in: compilation.program)
            let parameter = try #require(selected.bindings.first?.binder, "missing parameter for \(name)")
            let actual = writes(in: selected.body)
            try #require(actual.count == 4)
            #expect(actual.map(\.definition.target) == [x, x, y, x])
            #expect(Set(actual.map(\.definition.binder)).count == 4)
            let first = try #require(expectedStarts[name])
            #expect(actual.prefix(2).map(\.rhs.operation) == [.value(.integer(first)), .value(.integer(1))])
            #expect(actual[2].rhs.operation == .boundValue(actual[1].definition.binder))
            try #require(actual[3].rhs.operation == .add)
            #expect(actual[3].rhs.children.map(\.operation) == [.boundValue(actual[2].definition.binder), .boundValue(parameter)])
        }
    }

    @Test("The cloned suffix binds one authored occurrence separately in each arm")
    func clonedBranch() throws {
        struct AuthoredWrite {
            let path: [Int]
            let target: String
            let operands: [String]
        }
        enum Mismatch: Error, Equatable {
            case operands([Int])
            case shape
        }

        let file = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let model = try declaration("ParameterizedWrites", in: file)
        let method = try #require(model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "branch" })
        let source = Array(try #require(method.body).statements)
        func expression(_ item: CodeBlockItemSyntax) throws -> ExprSyntax {
            guard let node = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression else {
                throw Mismatch.shape
            }
            return node
        }
        let firstStatement = try #require(source.first)
        let branch = try #require(try expression(firstStatement).as(IfExprSyntax.self))
        let otherwise = try #require(branch.elseBody?.as(CodeBlockSyntax.self))

        func authored(_ items: [CodeBlockItemSyntax]) throws -> [AuthoredWrite] {
            try items.map { item in
                let syntax = try expression(item)
                let tokens = syntax.tokens(viewMode: .sourceAccurate).map(\.text)
                guard tokens.count >= 3, ["=", "+="].contains(tokens[1]) else { throw Mismatch.shape }
                let prefix = tokens[1] == "+=" ? [tokens[0], "+"] : []
                return AuthoredWrite(path: structuralPath(of: syntax), target: tokens[0], operands: prefix + Array(tokens.dropFirst(2)))
            }
        }

        let compiled = try compiledFixture(ParameterizedWrites.self, in: fixture)
        let selected = try action("branch", in: compiled.program)
        let binding = try #require(selected.bindings.first)
        let parameter = try #require(method.signature.parameterClause.parameters.first).firstName.text
        try #require(binding.sourceName == parameter)
        guard case .ifElse(let condition, let yes, let no) = selected.body else {
            Issue.record("Expected the emitted branches to retain the authored selector")
            return
        }
        let arms = branch.conditions.tokens(viewMode: .sourceAccurate).map(\.text)
        try #require(arms.count == 3 && arms[0] == parameter && arms[1] == "==")
        let threshold = try #require(Int(arms[2]))
        try #require(condition.operation == .equal)
        try #require(condition.children.map(\.operation) == [.boundValue(binding.binder), .value(.integer(threshold))])

        let suffix = try authored(Array(source.dropFirst()))
        let thenWrites = try authored(Array(branch.body.statements)) + suffix
        let elseWrites = try authored(Array(otherwise.statements)) + suffix

        func check(_ expected: [AuthoredWrite], _ body: IRAction) throws -> [[Int]: BinderID] {
            let actual = writes(in: body)
            guard actual.count == expected.count else { throw Mismatch.shape }
            var latest: [String: BinderID] = [parameter: binding.binder]
            var origins: [[Int]: BinderID] = [:]
            for (write, result) in zip(expected, actual) {
                guard result.definition.target == (try field(write.target, in: compiled.program)) else { throw Mismatch.shape }
                func operand(_ token: String) throws -> CompiledOperation {
                    if let value = Int(token) { return .value(.integer(value)) }
                    guard let binder = latest[token] else { throw Mismatch.shape }
                    return .boundValue(binder)
                }
                let matches: Bool
                switch write.operands {
                case let tokens where tokens.count == 1:
                    matches = try result.rhs.operation == operand(tokens[0]) && result.rhs.children.isEmpty
                case let tokens where tokens.count == 3 && tokens[1] == "+":
                    matches = try result.rhs.operation == .add
                        && result.rhs.children.map(\.operation) == [operand(tokens[0]), operand(tokens[2])]
                default:
                    throw Mismatch.operands(write.path)
                }
                guard matches else { throw Mismatch.operands(write.path) }
                origins[write.path] = result.definition.binder
                latest[write.target] = result.definition.binder
            }
            return origins
        }

        let yesOrigins = try check(thenWrites, yes)
        let noOrigins = try check(elseWrites, no)
        #expect(Set(yesOrigins.keys).intersection(noOrigins.keys) == Set(suffix.map(\.path)))
        #expect(Set(yesOrigins.values).isDisjoint(with: noOrigins.values))

        guard case .define(let first, let initial, .define(let second, let increment, .define(let third, _, let rest))) = yes else {
            Issue.record("Expected the authored copy after the first two writes")
            return
        }
        let copy = suffix[1]
        let otherArm = try #require(noOrigins[suffix[0].path])
        for wrong in [otherArm, first.binder] {
            let stale = IRExpr(operation: .boundValue(wrong), resultType: .int, children: [])
            let mutant = IRAction.define(first, initial, .define(second, increment, .define(third, stale, rest)))
            #expect(throws: Mismatch.operands(copy.path)) { try check(thenWrites, mutant) }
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

        let entry = try DirectCopyWrites.Machine.makeMachine()
        let visited = try entry.successors(for: .copy).map(\.snapshot)
        var trial = entry
        try trial.step(.copy)
        #expect(trial.state == .init(first: 1, second: 1, x: 1, y: 1))
        #expect(visited == [trial.snapshot])
    }

    private func declaration(_ name: String, in source: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name })
    }

    private func action(_ name: String, in program: IRProgram) throws -> CompiledAction {
        try #require(program.behavior.actions.first { $0.declaration.name == name })
    }

    private func field(_ name: String, in program: IRProgram) throws -> VariableID {
        try #require(program.layout.variables.first { $0.declaration.name == name }).id
    }

    private func writes(in body: IRAction) -> [(definition: IRDefinition, rhs: IRExpr)] {
        var pending = [body]
        var writes: [(IRDefinition, IRExpr)] = []
        while let node = pending.popLast() {
            switch node {
            case .define(let definition, let value, let child):
                if definition.target != nil { writes.append((definition, value)) }
                pending.append(child)
            case .ifElse(_, let first, let second), .and(let first, let second), .or(let first, let second):
                pending.append(second)
                pending.append(first)
            case .existsAction(_, _, let child):
                pending.append(child)
            case .assign, .guard_, .unchanged, .authoredTurn:
                break
            }
        }
        return writes
    }
}
