import Foundation
import PortTestScope
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CheckedAssumptionComparisonTests {
    @Test @MainActor func eachAssumptionRunGetsItsOwnCheckedConfiguration() throws {
        var batch = CorpusRenderBatch()
        let registrations = PortCatalog.current.assumptions
        try #require(!registrations.isEmpty)
        for registration in registrations {
            let scenarios = try registration.scenarios()
            try #require(!scenarios.isEmpty)
            for scenario in scenarios {
                let rendered = try batch.renderAssumptions(model: registration.id, validation: scenario.name)
                #expect(rendered is CheckedGraphSpecification)
                #expect(rendered.compiledValidation?.model.value == scenario.compilationIdentity)
                #expect(rendered.compiledValidation?.name == scenario.name)
                #expect(rendered.isAssumptionsOnly)
                #expect(rendered.tlaBundle.tla.contains("ASSUME "))
                #expect(!rendered.tlaBundle.cfg.contains("CHECK_DEADLOCK"))
                #expect(!rendered.tlaBundle.cfg.contains("SPECIFICATION"))
                #expect(!rendered.tlaBundle.cfg.contains("give a value"))
                #expect(rendered.actions.isEmpty && rendered.checkNames.isEmpty)
            }
        }
        let small = try batch.renderAssumptions(model: "sums-even", validation: "Small")
        #expect(small.tlaBundle.cfg == "CONSTANT MaxNat = 9\n")
        let same = try batch.renderAssumptions(model: "simple-math", validation: "RepeatedAtom")
        #expect(same.tlaBundle.cfg.contains("CONSTANT b = a\n"))
        let sampled = try batch.renderAssumptions(model: "reachability-assumptions", validation: "RandomGraphs")
        #expect(sampled.tlaBundle.cfg.contains("CONSTANT RandomSuccSet <- "))
    }
}
