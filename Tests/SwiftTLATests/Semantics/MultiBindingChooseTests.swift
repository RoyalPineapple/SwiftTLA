import Foundation
import Testing

@Suite("PlusCal multi-binding Choose")
struct MultiBindingChooseTests {
    @Test("two choices in one turn lower to nested existential choices")
    func nestsTwoChoices() throws {
        let turn = try CheckedTurn(machine: MultiBindingChooseModel.Machine.self, in: "MultiBindingChooseFixtures.swift")
        #expect(try turn.definition("choose").components(separatedBy: "\\E ").count == 3)
    }
}
