import PortTestScope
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

    @Test("MCBakery enumerates the pinned ISpec initial-state population")
    func publishedInitialPopulation() throws {
        let scenario = BakeryChecks.mcBakery
        let starts = try scenario.initialMachines()
        #expect(starts.count == 655_200)

        let start = try #require(starts.first)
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

    @Test("one-baker inductive starts retain scanning, pending and completed control")
    func oneProcessInductiveStarts() throws {
        let starts = try BakeryChecks.oneProcess.initialMachines()
        #expect(starts.count == 84)

        let action = BakeryModel.Action.findMaximum(process: 1)
        let scans = try starts.filter { try $0.isEnabled(action) }
        #expect(scans.count == 8)
        let next = try scans.flatMap { try $0.successors() }
        #expect(next.count == scans.count)
        #expect(next.allSatisfy { $0.action == action })
        #expect(try next.filter { try $0.machine.isEnabled(action) }.count == 4)
        #expect(try next.filter { try $0.machine.isEnabled(.chooseTicket(process: 1)) }.count == 4)
        #expect(try next.first?.machine.formalCall(for: action).description == "e2(1)")
        #expect(try starts.allSatisfy { try !$0.isEnabled(.waitForTicket(process: 1)) })
    }

    @Test("MCBakery selects invariant-defined initial states and its published checks")
    func publishedConfiguration() throws {
        let scenario = BakeryChecks.mcBakery
        #expect(scenario.name == "MCBakery")
        #expect(scenario.configuration.processCount == 2)
        #expect(scenario.configuration.maximumNatural == 2)

        let rendered = try renderCorpusValidation(scenario)
        #expect(Set(rendered.checkNames) == ["MutualExclusion", "TypeOK", "Inv"])
        #expect(!rendered.checksDeadlock)
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE"))
        #expect(!configuration.contains("PROPERTY"))
        #expect(rendered.tlaBundle.root.tla.contains("/\\ Inv"))
    }
}
