import PortTestScope
import UpstreamPorts
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PlusCalPortExportTests {
    @Test("PlusCal includes the record predicates used by its validation declarations",
          arguments: ["multipaxos-smr-multipaxos-mc-small", "slush-small", "slush-medium"])
    func checkedRecordsAreInScope(_ id: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        let port = try #require(manifest.cases.first { $0.id == id })
        let rendered = try port.renderModel(root: root)
        let plusCal = try rendered.plusCalBundle()
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("LOCAL Has") }
        try #require(!definitions.isEmpty)
        let algorithm = try #require(plusCal.root.tla.range(of: "algorithm "))
        for definition in definitions {
            #expect(plusCal.root.tla[..<algorithm.lowerBound].contains(definition))
        }
        #expect(plusCal.cfg == rendered.tlaBundle.cfg)
    }

    @Test("corpus exports retain every compiled check in both backends")
    func configurationIncludesAllDeclaredChecks() throws {
        let sources = [try syntaxSource(BakeryModel.self, in: "../../Ports/Sources/UpstreamPorts/Bakery/Bakery.swift"), try syntaxSource(BoulangerModel.self, in: "../../Ports/Sources/UpstreamPorts/Bakery/Boulanger.swift"), try syntaxSource(KVsnapModel.self, in: "../../Ports/Sources/UpstreamPorts/KeyValueStore/KVsnap.swift")]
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
