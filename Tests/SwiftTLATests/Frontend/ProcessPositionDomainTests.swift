import SwiftTLA
import Testing

struct ProcessPositionDomainTests {
    @Test("The position domain is the generated function's complete key set, including finished members")
    func checksGeneratedPositionDomain() throws {
        var machine = try ProcessPositionDomainFixture.Machine.makeMachine()
        let expected = Set([ProcessPositionDomainFixture.Machine.Property.SmallerDomain, .OtherKey])
        #expect(try Set(machine.violatedInvariants(atLevel: 1)) == expected)
        for id in 0..<2 {
            try machine.step(.mark(process: id))
            #expect(try Set(machine.violatedInvariants(atLevel: id + 2)) == expected)
        }
        #expect(machine.state.observed == [0, 1])

        let checked = try CheckedTurn(machine: ProcessPositionDomainFixture.Machine.self, in: "ProcessPositionDomainFixtures.swift")
        for name in ["ExactDomain", "SmallerDomain", "OtherKey"] {
            let definition = try checked.definition(name)
            #expect(definition.firstMatch(of: #/DOMAIN\s+\(?position\b/#) != nil)
        }
    }
}

extension ProcessPositionDomainTests {
    @Test("Position claims distinguish identical formal labels in separate procedure owners")
    func scopedPositionLabels() throws {
        typealias Machine = ScopedProcessPositionFixture.Machine
        var machine = try Machine.makeMachine()
        let position = try #require(TLAStateProjection.Token(validating: "pc"))
        let stack = try #require(TLAStateProjection.Token(validating: "stack"))
        let slot = try #require(TLAStateProjection.Token(validating: "parameter0"))
        let rows: [(action: Machine.Action, location: String, value: Int, goals: [Machine.Property])] = [
            (.prepare, "__pcal_location_0", 0, [.AtStart]),
            (.procedure_Work_Shared, "__pcal_location_2", 2, [.InProcedure]),
            (.finish, "finish", 5, []),
            (.Terminating, "Done", 10, [.Complete])
        ]
        for (index, row) in rows.enumerated() {
            #expect(try machine.enabledActions() == [row.action])
            #expect(machine.state.value == row.value)
            #expect(try machine.violatedInvariants(atLevel: index + 1).isEmpty)
            #expect(try machine.matchedReachabilityProperties() == row.goals)
            let projection = try machine.formalProjection(of: machine.snapshot)
            #expect(projection.value(for: position) == .string(row.location))
            #expect(projection.value(for: slot) == .int(index == 1 ? 3 : 0))
            if index == 1 {
                // Preserve both the caller's continuation and the parameter slot it restores.
                let frame = TLAValue.record(["procedure": .string("Work"), "pc": .string("finish"), "parameter0": .int(0)])
                #expect(projection.value(for: stack) == .tuple([frame]))
            } else {
                #expect(projection.value(for: stack) == .tuple([]))
            }
            try machine.step(row.action)
        }
        #expect(machine.state.value == 10)

        let checked = try CheckedTurn(machine: Machine.self, in: "ProcessPositionDomainFixtures.swift")
        let process = try #require(checked.checked.processes.first)
        let plan = try #require(process.plan)
        #expect(process.positions.cases.map(\.name) == ["prepare", "update", "finish", "finished"])
        #expect(process.positions.cases.map(\.text) == ["__pcal_location_0", "__pcal_location_2", "finish", "finished"])
        #expect(plan.turns.map(\.action) == ["Shared", "procedure.Work.Shared", "finish"])
        #expect(plan.turns[1].frame?.procedure == "Work")
        #expect(try checked.action("prepare") == "__pcal_location_0")
        #expect(try checked.action("update") == "__pcal_location_2")
        let starts = try checked.definition("AtStart")
        let inside = try checked.definition("InProcedure")
        #expect(starts.contains(#""__pcal_location_0""#) && !starts.contains(#""__pcal_location_2""#))
        #expect(inside.contains(#""__pcal_location_2""#) && !inside.contains(#""__pcal_location_0""#))
        let invariant = try checked.definition("positionMatchesValue")
        #expect(invariant.contains(#""__pcal_location_0""#) && invariant.contains(#""__pcal_location_2""#))
    }
}
