import Foundation
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Generated Skip frame")
struct GeneratedSkipFrameTests {
    @Test("An action that writes nothing keeps the complete generated state and renders an unchanged frame")
    func skipPreservesCompleteStateInBothOutputs() throws {
        let fixture = testSourceFile("GeneratedSkipFrameFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "GeneratedSkipFrameModel" })
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let actions = model.program.behavior.actions
        let action = try #require(actions.first)
        #expect(actions.count == 1)
        #expect(action.bindings.isEmpty)
        let variable = try #require(model.program.layout.variables.first)
        #expect(model.program.layout.variables.count == 1)
        // `try #when(true)` adds its own guard to the step's empty write, so the conjuncts are flattened: every guard
        // is `true`, and the only other conjunct is the complete unchanged frame.
        var pending = [action.body]
        var guards: [IRExpr] = []
        var frames: [VariableID] = []
        var others = 0
        while let part = pending.popLast() {
            switch part {
            case .and(let left, let right): pending += [left, right]
            case .guard_(let predicate): guards.append(predicate)
            case .unchanged(let framed): frames.append(framed)
            default: others += 1
            }
        }
        #expect(!guards.isEmpty)
        #expect(guards.allSatisfy { if case .value(.boolean(true)) = $0.operation { true } else { false } })
        #expect(frames == [variable.id])
        #expect(others == 0)

        _ = try CheckedTurn(machine: GeneratedSkipFrameModel.Machine.self, in: "GeneratedSkipFrameFixtures.swift").bundle.tla

        let machine = try GeneratedSkipFrameModel.Machine.makeMachine()
        let successors = try machine.successors(for: .stay)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(machine.state.value == 0)
        #expect(successor.state.value == 0)
        #expect(try machine.formalCall(for: .stay).name == "stay")
    }
}
