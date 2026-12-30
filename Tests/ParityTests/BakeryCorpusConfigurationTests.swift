import PortTestScope
import SwiftTLA
import PortRegistry
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct BakeryCorpusConfigurationTests {
    @Test("MCBakery is available to independent native validation")
    func nativePipelineSelectsPublishedConfiguration() throws {
        #expect(try modelValidationScenarios().contains {
            $0.id == "bakery" && $0.scenario.name == "MCBakery"
        })
    }

    @Test("MCBakery starts from Init with weak fairness for each baker outside ncs")
    func publishedInitialPopulation() throws {
        let scenario = BakeryChecks.mcBakery.request
        let starts = try scenario.initialMachines()
        #expect(starts.count == 1)

        let start = try #require(starts.first)
        #expect(start.numbers == TotalMap([1: 0, 2: 0]))
        #expect(start.choosing == TotalMap([1: false, 2: false]))
        let conditions = try start.fairnessConditions()
        #expect(conditions.count == 2)
        for id in 1...2 {
            let matching = conditions.filter { $0.matches(.beginChoosing(process: id)) }
            let condition = try #require(matching.first)
            #expect(matching.count == 1)
            #expect(!condition.isStrong)
            #expect(condition.matches(.releaseTicket(process: id)))
            #expect(!condition.matches(.releaseTicket(process: 3 - id)))
            #expect(!condition.matches(.outside(process: id)))
        }
    }

    @Test("MCBakery records same-value ticket writes as turns of the issuing baker")
    func preservesRepeatedTicketWrites() throws {
        let graph = try BakeryChecks.mcBakery.request.explore(maximumStates: 2_303, stateComparison: .exact)
        var repeats: [BakeryModel.Action: Int] = [:]
        let rows = graph.transitions
        for (source, edges) in rows {
            for edge in edges where edge.target == source {
                repeats[edge.action, default: 0] += 1
            }
        }
        // The pinned MCBakerySpec relation includes a retry with k == num[self] at every e3 and exit.
        #expect(rows.count == 2_303)
        #expect(graph.edgeCount == 10_658)
        #expect(repeats == [
            .chooseTicket(process: 1): 603, .chooseTicket(process: 2): 516,
            .releaseTicket(process: 1): 258, .releaseTicket(process: 2): 333
        ])
    }

    @Test("MCBakery binds the published constants and checks")
    func publishedConfiguration() throws {
        let scenario = BakeryChecks.mcBakery.request
        #expect(scenario.name == "MCBakery")
        #expect(scenario.configuration.processCount == 2)
        #expect(scenario.configuration.maximumNatural == 2)

        let rendered = try renderCorpusValidation(scenario)
        #expect(Set(rendered.checkNames) == ["MutualExclusion", "TypeOK", "Inv"])
        #expect(!rendered.checksDeadlock)
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("CHECK_DEADLOCK FALSE"))
        #expect(!configuration.contains("PROPERTY"))
    }
}
