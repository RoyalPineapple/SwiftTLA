import Foundation
import PortTestScope
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CorpusExportCheckTests {
    @Test("corpus exports retain every selected check and constraint")
    func configurationIncludesAllDeclaredChecks() throws {
        let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
            from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
        let examples: [(module: String, invariants: Set<String>, temporal: Set<String>, constraints: Set<String>)] = [
            ("Bakery", ["MutualExclusion", "TypeOK", "Inv"], [], []),
            ("Boulanger", ["MutualExclusion", "TypeOK", "Inv"], [], ["withinTicketBound"]),
            ("KVsnap", ["SnapshotIsolation", "TypeOK"], ["Termination"], [])
        ]
        for example in examples {
            let port = try #require(manifest.cases.first { $0.id == example.module.lowercased() })
            let rendered = try port.renderModel(root: projectURL("."))
            try rendered.tlaBundle.validateDeclaredClosure()
            #expect(rendered.tlaBundle.root.name == example.module)
            #expect(rendered.invariantNames == example.invariants)
            #expect(rendered.temporalNames == example.temporal)
            #expect(rendered.checkNames == example.invariants.union(example.temporal))
            let directives = Set(rendered.tlaBundle.cfg.split(separator: "\n").map(String.init))
            for name in example.invariants { #expect(directives.contains("INVARIANT \(name)")) }
            for name in example.temporal { #expect(directives.contains("PROPERTY \(name)")) }
            let constraints = directives.filter { $0.hasPrefix("CONSTRAINT ") }
            #expect(constraints == Set(example.constraints.map { "CONSTRAINT " + $0 }))
            if !example.temporal.isEmpty {
                #expect(!directives.contains { $0.hasPrefix("SYMMETRY ") })
            }
        }
    }
}
