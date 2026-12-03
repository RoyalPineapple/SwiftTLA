import Foundation
import Testing
@testable import UpstreamParity

struct CanonicalCorpusEntryTests {
    @Test("corpus exports retain every compiled check in both backends")
    func configurationIncludesAllDeclaredChecks() throws {
        let sources = [BakeryModel.spec, BoulangerModel.spec, KVsnapModel.spec]
        #expect(CanonicalCorpus.entries.map(\.id) == [
            "bakery-upstream-port", "boulanger-upstream-port", "kvsnap-upstream-port"
        ])
        let sourceDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/UpstreamParity/CanonicalCorpus")
        for entry in CanonicalCorpus.entries {
            let rendered = try entry.rendered(from: sourceDirectory)
            let source = try #require(sources.first { $0.name == rendered.tlaBundle.root.name })
            let compiled = try source.compile()
            let configuration = rendered.tlaBundle.cfg
            try rendered.tlaBundle.validateDeclaredClosure()
            try rendered.plusCalBundle().validateDeclaredClosure()
            let directives = Set(configuration.split(separator: "\n").map(String.init))
            for name in compiled.description.invariants {
                #expect(directives.contains("INVARIANT \(name)"))
            }
            for name in compiled.description.temporalProperties + compiled.description.refinements {
                #expect(directives.contains("PROPERTY \(name)"))
            }
            if let constraint = compiled.description.stateConstraint {
                #expect(directives.contains("CONSTRAINT \(constraint)"))
            }
            if !compiled.description.temporalProperties.isEmpty || !compiled.description.refinements.isEmpty {
                #expect(!directives.contains { $0.hasPrefix("SYMMETRY ") })
            }
            #expect(try rendered.plusCalBundle().cfg == configuration)
        }
    }
}
