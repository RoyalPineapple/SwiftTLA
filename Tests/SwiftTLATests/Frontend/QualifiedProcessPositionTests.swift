import SwiftTLA
import Testing

struct QualifiedProcessPositionTests {
    private static let fixture = "QualifiedProcessPositionFixtures.swift"

    @Test("Qualified position reads distinguish local bindings, authored step labels and termination")
    func qualifiedSingleProcess() throws {
        typealias Machine = QualifiedProcessPosition.Machine
        var machine = try Machine.makeMachine()
        let turns: [Machine.Action] = [.advance, .finish]
        for (index, turn) in turns.enumerated() {
            #expect(machine.state.progress == index)
            #expect(try machine.violatedInvariants(atLevel: index + 1).isEmpty)
            #expect(try machine.matchedReachabilityProperties().isEmpty)
            #expect(try machine.enabledActions() == [turn])
            try machine.step(turn)
        }
        #expect(machine.state.progress == 2)
        #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
        #expect(try machine.matchedReachabilityProperties() == [.complete])
        #expect(try machine.enabledActions() == [.Terminating])

        let checked = try CheckedTurn(machine: Machine.self, in: Self.fixture)
        let advance = try checked.definition("advance")
        #expect(advance.contains(#"position = "advance""#))
        let finish = try checked.definition("finished")
        #expect(finish.contains(#""finished_" /= position"#))
        let claim = try checked.definition("phaseMatchesProgress")
        #expect(claim.contains(#"position = "advance""#))
        #expect(claim.contains(#""finished" = position"#))
        #expect(claim.contains(#"position = "finished_""#))
        #expect(try checked.definition("complete").contains(#""finished_" = position"#))
    }

    @Test("A qualified family position reads the addressed member in either execution order")
    func qualifiedPopulation() throws {
        typealias Machine = QualifiedFamilyPosition.Machine
        for first in 0...1 {
            var machine = try Machine.makeMachine()
            let second = 1 - first
            #expect(try Set(machine.enabledActions()) == [.mark(process: first), .mark(process: second)])
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            try machine.step(.mark(process: first))
            #expect(machine.state.completed == [first])
            #expect(try machine.enabledActions() == [.mark(process: second)])
            #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
            try machine.step(.mark(process: second))
            #expect(machine.state.completed == [0, 1])
            #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
            #expect(try machine.enabledActions() == [.Terminating])
        }
        let checked = try CheckedTurn(machine: Machine.self, in: Self.fixture)
        let mark = try checked.definition("mark")
        #expect(mark.contains(#""finished" /="#))
        #expect(mark.contains("DOMAIN position"))
        #expect(mark.contains("position["))
        let claim = try checked.definition("completedMembersAreFinished")
        #expect(claim.contains(#""finished" ="#))
        #expect(claim.contains("DOMAIN position"))
        #expect(claim.contains("position["))
    }
}
