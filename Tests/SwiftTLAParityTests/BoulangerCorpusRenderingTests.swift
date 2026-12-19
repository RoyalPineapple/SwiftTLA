import PortTestScope
import PortRegistry
import UpstreamPorts
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct BoulangerCorpusRenderingTests {
    @Test("Boulanger exports its process labels, fairness, and published checks")
    func processFormalExport() throws {

        let scenario = BoulangerChecks.mcBoulanger.request
        #expect(scenario.name == "MCBoulanger")
        #expect(scenario.configuration.processCount == 3)
        #expect(scenario.configuration.maximumNatural == 3)
        let rendered = try renderCorpusValidation(scenario)
        #expect(Set(rendered.checkNames) == ["TypeOK", "Inv", "MutualExclusion"])
        #expect(rendered.checksDeadlock)
        let module = try rendered.plusCalBundle().root.tla
        #expect(module.contains("fair process"))
        #expect(module.contains("StateConstraint =="))
        #expect(module.contains("MutualExclusion =="))
        #expect(module.contains("w2"))
        #expect(module.contains("ncs:-"))
        #expect(module.contains("TypeOK =="))
        #expect(module.contains("Inv =="))
        #expect(!module.contains("LocalTypeOK"))
    }
}
