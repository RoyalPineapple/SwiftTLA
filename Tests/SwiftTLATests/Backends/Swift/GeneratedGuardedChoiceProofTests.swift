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
        // A struct model's step runs the author's method, so its successor visitor calls `_authoredStep`.
        var emitter = SwiftEmitter(model: compiled)
        _ = try #require(try emitter.machineMembers().first {
            ($0.as(FunctionDeclSyntax.self)?.name.text.hasPrefix("_visitSuccessors") ?? false) && $0.description.contains("_authoredStep(")
        })
    }

    @Test("The checked guarded-choice TLA module is actual output, with two native successors")
    func generatedMachineChoice() throws {
        _ = try CheckedTurn(machine: GeneratedGuardedChoiceProofModel.self, in: "GeneratedGuardedChoiceProofFixtures.swift").bundle.tla

        let machine = try GeneratedGuardedChoiceProofModel(configuredWith: .init())
        #expect(try machine.formalCall(for: .choose).name == "choose")
        #expect(machine.selected == 0)
        let successors = try machine.successors(for: .choose)
        #expect(Set(successors.map(\.selected)) == [1, 2])
        for successor in successors {
            #expect(try !successor.isEnabled(.choose))
        }
    }
}
