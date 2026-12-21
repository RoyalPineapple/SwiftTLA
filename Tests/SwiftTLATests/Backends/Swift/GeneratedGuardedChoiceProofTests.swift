import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@Suite("Generated guarded choice proof input")
struct GeneratedGuardedChoiceProofTests {
    @Test("The emitted Swift visitor has the checked guarded-choice traversal")
    func emittedSwiftChoice() throws {
        let fixture = testSourceFile("GeneratedGuardedChoiceProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "GeneratedGuardedChoiceProofModel" })
        let compiled = try ModelSourceCompiler.parseForExpansion(declaration).model
        let action = try #require(compiled.program.behavior.actions.first)
        guard compiled.program.behavior.actions.count == 1,
              case .and(.guard_, .existsAction(let candidate, let domain, let body)) = action.body,
              case .integerRange = domain.operation,
              domain.children.count == 2,
              case .value(.integer(1)) = domain.children[0].operation,
              case .value(.integer(2)) = domain.children[1].operation,
              case .define(.write(let captured, let evaluatedTarget, _), let selected, let writes) = body,
              case .boundValue(let selectedBinder) = selected.operation,
              selectedBinder == candidate,
              case .and(_, .assign(let target, let assigned)) = writes,
              case .boundValue(let assignedBinder) = assigned.operation,
              assignedBinder == captured, target == evaluatedTarget,
              target == compiled.program.layout.variables.first?.id else {
            Issue.record("The source choice no longer lowers to the proved guarded candidate assignment")
            return
        }
        // A struct model's step runs the author's method, so its successor visitor calls `_authoredStep`.
        var emitter = SwiftEmitter(model: compiled)
        _ = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitSuccessors0" && $0.description.contains("_authoredStep(")
        })
    }

    @Test("The checked guarded-choice TLA module is actual output, with two native successors")
    func generatedMachineChoice() throws {
        _ = try CheckedTurn(machine: GeneratedGuardedChoiceProofModel.Machine.self, in: "GeneratedGuardedChoiceProofFixtures.swift").bundle.tla

        let machine = try GeneratedGuardedChoiceProofModel.Machine.makeMachine()
        #expect(try machine.formalCall(for: .choose).name == "choose")
        #expect(machine.state.selected == 0)
        let successors = try machine.successors(for: .choose)
        #expect(Set(successors.map(\.state.selected)) == [1, 2])
        for successor in successors {
            #expect(try !successor.isEnabled(.choose))
        }
    }
}
