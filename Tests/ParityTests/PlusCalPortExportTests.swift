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
                in: "../../Examples/Sources/UpstreamPorts/LoopInvariance/SumSequence.swift")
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

    @Test("PlusCal retains the variant predicates used by its validation declarations",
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
        let direct = rendered.tlaBundle.root.tla
        let definitions = direct.split(separator: "\n").filter { line in
            line.hasPrefix("__SwiftTLATypeOKIs") || (line.hasPrefix("RECURSIVE ") && line.contains("__SwiftTLATypeOKIs"))
        }
        try #require(!definitions.isEmpty)
        let translationEnd = try #require(plusCal.root.tla.range(of: "END TRANSLATION"))
        let typeInvariant = try #require(plusCal.root.tla.range(of: "\nTypeOK_ =="))
        try #require(translationEnd.upperBound < typeInvariant.lowerBound)
        let declarations = plusCal.root.tla[translationEnd.upperBound..<typeInvariant.lowerBound]
        for definition in definitions {
            #expect(declarations.contains(definition))
        }
        let predicateNames = definitions.filter { $0.hasPrefix("__SwiftTLATypeOKIs") }.compactMap { $0.split(separator: "(").first }
        try #require(!predicateNames.isEmpty)
        for name in predicateNames {
            #expect(plusCal.root.tla[typeInvariant.lowerBound...].contains(name)
                || declarations.components(separatedBy: String(name) + "(").count > 2)
        }
        #expect(plusCal.cfg == rendered.tlaBundle.cfg)
    }

    @Test("corpus exports retain every compiled check in both backends")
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
