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
            let scenario = CheckRequest<TemporalMembers.Machine>("Members",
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

    @Test("Two temporal parameters cover the Cartesian product, including distinct pairs")
    func configuredPairs() throws {
        let model = try compiledFixture(TemporalMembers.self, in: "StructQuantifiedTemporalFixtures.swift")
        for members: Set<Int> in [[], [1], [1, 2]] {
            let scenario = CheckRequest<TemporalMembers.Machine>("Pairs",
                configuration: .init(members: members), checking: [.everyPair], deadlock: nil)
            let machine = try #require(try scenario.initialMachines().first)
            let pairs = try #require(try machine.temporalProperties(checking: [.everyPair])[.everyPair])
            #expect(pairs.predicates.count == members.count * members.count)
            let graph = try scenario.explore(maximumStates: 2)
            let result = try #require(graph.temporalResults[.everyPair])
            #expect(result.status == (members.count > 1 ? .violated : .satisfied))
            let tla = try model.render(validation: scenario).tlaBundle.tla
            let definition = try #require(tla.split(separator: "\n").first { $0.contains("everyPair ==") })
            #expect(definition.split(separator: "\\").filter { $0.hasPrefix("in members") }.count == 2)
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
