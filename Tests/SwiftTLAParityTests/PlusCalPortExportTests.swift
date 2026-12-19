import PortTestScope
import UpstreamPorts
import SwiftTLA
import SwiftTLACompiler
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PlusCalPortExportTests {
    @Test("published sequential process termination belongs to the replaceable translation",
          arguments: ["binary-search", "quicksort", "n-queens-four", "sum-sequence"])
    func keepsProcessTerminationInsideTranslation(_ id: String) throws {
        let rendered: RenderedSpecification
        if id == "sum-sequence" {
            let model = try compiledFixture(SumSequenceModel.self,
                in: "../../Ports/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift")
            rendered = try model.render(configuration: SumSequenceModel.Configuration(values: [-2, 1]))
        } else {
            let root = projectURL("")
            let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
                from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
            let port = try #require(manifest.cases.first { $0.id == id })
            rendered = try port.renderModel(root: root)
        }

        let direct = rendered.tlaBundle
        let plusCal = try rendered.plusCalBundle()
        let lines = plusCal.tla.split(separator: "\n")
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        let definitions = lines.indices.filter { lines[$0].drop(while: \.isWhitespace).hasPrefix("Termination ==") }
        try #require(definitions.count == 1)
        let position = try #require(definitions.first)
        #expect(begin < position && position < end)
        let definition = lines[position]
        #expect(definition.hasPrefix("Termination == <>"))
        #expect(definition.contains(#"pc = "Done""#))
        #expect(direct.tla.split(separator: "\n").filter { $0.hasPrefix("Termination ==") } == [definition])
        for cfg in [direct.cfg, plusCal.cfg] {
            #expect(cfg.split(separator: "\n").filter { $0 == "PROPERTY Termination" }.count == 1)
        }
    }

    @Test("PlusCal includes the record predicates used by its validation declarations",
          arguments: ["multipaxos-smr-multipaxos-mc-small"])
    // Debug SwiftParser exhausts a macOS test worker's stack on the nested MultiPaxos source.
    @MainActor
    func checkedRecordsAreInScope(_ id: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        let port = try #require(manifest.cases.first { $0.id == id })
        let rendered = try port.renderModel(root: root)
        let plusCal = try rendered.plusCalBundle()
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("__SwiftTLATypeOKIs") || ($0.hasPrefix("RECURSIVE ") && $0.contains("__SwiftTLATypeOKIs")) }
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
