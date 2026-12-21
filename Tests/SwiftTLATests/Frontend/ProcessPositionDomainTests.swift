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
