import PortTestScope
import UpstreamPorts
import SwiftTLA
import SwiftTLACompiler
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CorpusExportCheckTests {
    @Test("corpus exports retain every compiled check")
    func configurationIncludesAllDeclaredChecks() throws {
        let sources = [try syntaxSource(BakeryModel.self, in: "../../Examples/Sources/UpstreamPorts/Bakery/Bakery.swift"), try syntaxSource(BoulangerModel.self, in: "../../Examples/Sources/UpstreamPorts/Bakery/Boulanger.swift"), try syntaxSource(KVsnapModel.self, in: "../../Examples/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift")]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        for id in ["bakery", "boulanger", "kvsnap"] {
            let port = try #require(manifest.cases.first { $0.id == id })
            let rendered = try port.renderModel(root: root)
            let source = try #require(sources.first { $0.name == rendered.tlaBundle.root.name })
            let compiled = try source.compile()
            let configuration = rendered.tlaBundle.cfg
            try rendered.tlaBundle.validateDeclaredClosure()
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
        }
    }
}
