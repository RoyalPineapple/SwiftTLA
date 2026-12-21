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
            let violations = try machine.violatedInvariants(atLevel: index + 1)
            let reachable = try machine.matchedReachabilityProperties()
            let enabled = try machine.enabledActions()
            #expect(violations.isEmpty)
            #expect(reachable.isEmpty)
            #expect(enabled == [turn])
            try machine.step(turn)
        }
        #expect(machine.state.progress == 2)
        let violations = try machine.violatedInvariants(atLevel: 3)
        let reachable = try machine.matchedReachabilityProperties()
        let enabled = try machine.enabledActions()
        #expect(violations.isEmpty)
        #expect(reachable == [.complete])
        #expect(enabled == [.Terminating])

        let checked = try CheckedTurn(machine: Machine.self, in: Self.fixture)
        let advance = try checked.definition("advance")
        #expect(advance.contains(#"position = "advance""#))
        let finish = try checked.definition("finished")
        #expect(finish.contains(#""finished_" /= position"#))
        let claim = try checked.definition("phaseMatchesProgress")
        #expect(claim.contains(#"position = "advance""#))
        #expect(claim.contains(#""finished" = position"#))
        #expect(claim.contains(#"position = "finished_""#))
        let complete = try checked.definition("complete")
        #expect(complete.contains(#""finished_" = position"#))
    }

    @Test("A qualified family position reads the addressed member in either execution order")
    func qualifiedPopulation() throws {
        typealias Machine = QualifiedFamilyPosition.Machine
        func check(_ machine: Machine, _ level: Int) throws {
            let model = try machine._systemModel()
            #expect(model.position[2] == nil)
            #expect(model.outsideDomain)
            let violations = try machine.violatedInvariants(atLevel: level)
            #expect(violations.isEmpty)
        }
        for first in 0...1 {
            var machine = try Machine.makeMachine()
            let second = 1 - first
            let initial = try machine.enabledActions()
            #expect(Set(initial) == [.mark(process: first), .mark(process: second)])
            try check(machine, 1)
            try machine.step(.mark(process: first))
            #expect(machine.state.completed == [first])
            let remaining = try machine.enabledActions()
            #expect(remaining == [.mark(process: second)])
            try check(machine, 2)
            try machine.step(.mark(process: second))
            #expect(machine.state.completed == [0, 1])
            try check(machine, 3)
            let finished = try machine.enabledActions()
            #expect(finished == [.Terminating])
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
        let outside = try checked.definition("outsideDomain")
        #expect(outside.contains(#"2 \in DOMAIN position"#))
        #expect(outside.contains("position[2]"))
        #expect(outside.contains("ELSE None"))
        #expect(outside.contains(#"/= "finished""#))
    }
}
