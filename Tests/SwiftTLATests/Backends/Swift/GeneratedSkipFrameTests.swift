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
        _ = try ModelSourceCompiler.parseForExpansion(declaration).model
        let turn = try CheckedTurn(machine: GeneratedSkipFrameModel.self, in: "GeneratedSkipFrameFixtures.swift")
        try #require(turn.checked.fields.count == 1 && turn.checked.actions.count == 1)
        #expect(turn.checked.actions[0].parameters.isEmpty)
        // The step writes nothing: its exported action keeps the complete frame unchanged.
        let stay = try turn.definition(turn.action("stay"))
        #expect(stay.contains("UNCHANGED value"), "\(stay)")
        let machine = try GeneratedSkipFrameModel(configuredWith: .init())
        let successors = try machine.successors(for: .stay)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(machine.value == 0)
        #expect(successor.value == 0)
        #expect(try machine.formalCall(for: .stay).name == "stay")
    }
}
