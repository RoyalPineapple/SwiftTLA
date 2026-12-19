import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("A temporal method checks the whole condition for each configured member")
struct StructQuantifiedTemporalTests {
    @Test("The first member recurs, but adding a second member refutes universal recurrence")
    func configuredPopulation() throws {
        let model = try compiledFixture(TemporalMembers.self, in: "StructQuantifiedTemporalFixtures.swift")
        let populations: [Set<Int>] = [[], [1], [1, 2]]
        for members in populations {
            let scenario = TemporalMembers.Machine.ValidationScenario.run("Members",
                configuration: .init(members: members), checking: [.EveryMember], deadlock: nil)
            let graph = try scenario.explore(maximumStates: 2)
            let result = try #require(graph.temporalResults[.EveryMember])
            #expect(result.status == (members.contains(2) ? .violated : .satisfied))
            let bundle = try model.render(validation: scenario).tlaBundle
            #expect(bundle.tla.contains("EveryMember == (\\A "))
            #expect(bundle.tla.contains("\\in members : []<>"))
            #expect(bundle.cfg.contains("EveryMember"))
        }
    }

    @Test("An Int temporal parameter needs an explicit finite domain")
    func unboundedParameter() throws {
        let source = """
        @TLAModel struct Bad {
            var value = 0
            @TLAName("Stay") @Action mutating func stay() { value = 0 }
            @TLAName("EveryMember") @Temporal func everyMember(member: Int) -> TemporalProperty {
                .alwaysEventually(value == member)
            }
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
        }
    }
}
