import PortRegistry
import PortTestScope
import SwiftTLA
import Testing
import UpstreamPorts
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct RetiredWordParityTests {
    @Test("The published names still check every member of each temporal family")
    func temporalFamilies() throws {
        let readers = try #require(try ReadersWritersChecks.publishedFair.request.initialMachines().first)
        let roles = try #require(try readers.temporalProperties(checking: [.Liveness])[.Liveness])
        // Three actors, each entering and leaving both roles.
        #expect(roles.predicates.count == 12)
        let values = try roles.predicates.map { try $0(readers.snapshot, readers.snapshot) }
        #expect(values.filter { $0 }.count == 6)

        let simple = try #require(try SimpleAllocatorChecks.published.request.initialMachines().first)
        let requests = try #require(try simple.temporalProperties(checking: [.ClientsWillObtain])[.ClientsWillObtain])
        let scheduled = try #require(try SchedulingAllocatorChecks.published.request.initialMachines().first)
        let grants = try #require(try scheduled.temporalProperties(checking: [.ClientsWillObtain])[.ClientsWillObtain])
        // Three clients and two resources, with two predicates per leads-to.
        #expect(requests.predicates.count == 12)
        #expect(grants.predicates.count == 12)

        let memory = try #require(try InternalMemoryChecks.live.request.initialMachines().first)
        let phases = try #require(try memory.temporalProperties(checking: [.Liveness])[.Liveness])
        // Two processes and two phases, with two predicates per leads-to.
        #expect(phases.predicates.count == 8)
    }

    @Test("The sampled configuration and the exhaustive configuration both verify reachability")
    func sampledReachability() throws {
        for check in [ReachabilityAssumptionsChecks.twoNodes, ReachabilityAssumptionsChecks.randomGraphs] {
            let scenario = check.request
            let evidence = try scenario.evaluateAssumptions()
            #expect(evidence.satisfied)
            let rendered = try renderCorpusAssumptions(model: "reachability-assumptions", validation: scenario.name, root: projectURL(""))
            #expect(!rendered.tlaBundle.tla.contains("RandomElement("))
            #expect(rendered.tlaBundle.tla.contains("RandomSuccSet"))
        }
    }

    @Test("Only assumption comparisons collect the complete values printed by TLC")
    func evaluatedValues() throws {
        let values = try PrintValuesChecks.published.request.evaluateAssumptions()
        #expect(values.satisfied)
        let player = TLAValue.record(["game": .string("baseball"), "player": .string("McGuire"), "homers": .int(70)])
        #expect(values.prints == [
            .returning(.tuple([.string("Three more cats: "), .int(4)]), .bool(true)),
            .returning(.tuple([.string("Here's a record: "), player]), .bool(true))
        ])
        #expect(values.evaluatedValues.count == 4)
        let arithmetic = try CarTalkPuzzleChecks.arithmetic.request.evaluateAssumptions()
        #expect(arithmetic.satisfied)
        #expect(arithmetic.evaluatedValues == [.tuple([
            .string("$!@$!@$!@$!@$!"), .tuple([.int(242), .int(121)])
        ])])
    }
}
