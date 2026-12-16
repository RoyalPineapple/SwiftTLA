import PortTestScope
import UpstreamPorts
import SwiftTLA
import SwiftTLACompiler
import Foundation
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct PlusCalPortExportTests {
    @Test("Bakery's inductive start and its selected invariant survive PlusCal retranslation")
    func bakeryKeepsItsSelectedInitialization() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
        let port = try #require(manifest.cases.first { $0.id == "bakery" })
        let rendered = try port.renderModel(root: root)
        let direct = rendered.tlaBundle
        let plusCal = try rendered.plusCalBundle()
        let graph = try rendered.plusCalBundle(checking: [], checkDeadlock: false)
        #expect(direct.cfg.hasPrefix("INIT Init\nNEXT Next\n"))
        #expect(plusCal.cfg.contains("\nINVARIANT Inv\n"))
        #expect(graph.tla == plusCal.tla)

        let selected = try #require(plusCal.cfg.split(separator: "\n").first).dropFirst("INIT ".count)
        #expect(selected != "Init")
        #expect(plusCal.cfg.hasPrefix("INIT \(selected)\nNEXT Next\n"))
        #expect(graph.cfg.hasPrefix("INIT \(selected)\nNEXT Next\n"))
        let begin = try #require(plusCal.tla.range(of: "\\* BEGIN TRANSLATION\n"))
        let end = try #require(plusCal.tla.range(of: "\\* END TRANSLATION\n"))
        try #require(begin.upperBound < end.lowerBound)
        let translation = plusCal.tla[begin.upperBound..<end.lowerBound]
        let surviving = plusCal.tla[end.upperBound...]
        #expect(!translation.contains("\nInv =="))
        #expect(surviving.contains("\nInv =="))

        func definition(_ name: String, in module: some StringProtocol) -> String {
            guard let header = module.range(of: "\n\(name) ==\n") else {
                Issue.record("Missing definition for \(name)")
                return ""
            }
            return module[header.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
                .prefix(while: { $0.first?.isWhitespace == true }).joined(separator: "\n")
        }
        let ordinary = definition("Init", in: translation)
        let baseControl = try #require(ordinary.split(separator: "\n").first { $0.contains("pc =") })
        #expect(baseControl.contains("|-> \"ncs\""))
        #expect(!ordinary.contains("/\\ Inv"))
        let selectedInit = definition(String(selected), in: surviving)
        #expect(selectedInit == definition("Init", in: direct.tla))
        #expect(selectedInit.contains("pc \\in [1..N -> {\"cs\", \"e1\""))
        #expect(selectedInit.contains("/\\ Inv"))

        typealias Property = BakeryModel.Machine.Property
        let full = try rendered.selectingChecks(.init(properties: [Property.Inv], checkDeadlock: false),
            formalPropertyNames: BakeryModel.Machine.formalPropertyNames, behavior: .specification)
        let fullPlusCal = try full.plusCalBundle()
        #expect(fullPlusCal.tla == plusCal.tla)
        let specDirective = try #require(fullPlusCal.cfg.split(separator: "\n").first)
        #expect(specDirective.hasPrefix("SPECIFICATION "))
        let specName = specDirective.dropFirst("SPECIFICATION ".count)
        #expect(specName != "Spec")
        let selectedBehavior = definition(String(specName), in: surviving).split(separator: "\n")
        let directBehavior = definition("Spec", in: direct.tla).split(separator: "\n")
        #expect(selectedBehavior.first.map(String.init) == "  /\\ \(selected)")
        #expect(selectedBehavior.dropFirst() == directBehavior.dropFirst())
    }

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
          arguments: ["multipaxos-smr-multipaxos-mc-small", "slush-small", "slush-medium", "slush-large"])
    // Debug SwiftParser exhausts a macOS test worker's stack on the nested MultiPaxos source.
    @MainActor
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
            let plusCalConfiguration = try rendered.plusCalBundle().cfg
            if id == "bakery" {
                #expect(plusCalConfiguration.split(separator: "\n").dropFirst() == configuration.split(separator: "\n").dropFirst())
            } else {
                #expect(plusCalConfiguration == configuration)
            }
        }
    }
}
