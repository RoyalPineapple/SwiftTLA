@testable import SwiftTLA
import SwiftTLAExport
@testable import UpstreamParity
import Testing

struct SymmetryExportTests {
    @Test("Ordinary specifications do not declare symmetry")
    func ordinarySpecificationsDoNotExportSymmetry() throws {
        let bundle = try checkedModel(source: """
        @TLAModel
        struct Ordinary {
            private(set) var counter: Int = 0
        }
        """, declaration: "Ordinary").exported()
        #expect(!bundle.tla.contains("Permutations("))
        #expect(!bundle.configuration.contains("SYMMETRY"))
    }

    @Test("Primitive symmetry stays in the source but cannot select a TLC reduction")
    func rejectsPrimitiveSymmetryReduction() throws {
        let bundle = try checkedModel(source: """
        @TLAModel
        struct ExplicitSymmetry {
            private(set) var counter: Int = 0

            enum Member: Int, CaseIterable { case one = 1, two = 2 }

            @TLAName("Members") @Symmetry var members: Set<Member> { Set(Member.allCases) }
        }
        """, declaration: "ExplicitSymmetry").exported()
        #expect(bundle.tla.contains("Members == Permutations({1, 2})"))
        #expect(!bundle.configuration.contains("SYMMETRY"))
        #expect(throws: ExportedConfiguration.SelectionError.primitiveSymmetry(TLAName("Members")!)) {
            try bundle.checks.selecting([], checkDeadlock: false, symmetry: TLAName("Members"))
        }
    }

    @Test("A validation scenario does not select declared symmetry by default")
    func scenarioDefaultsToUnreducedChecking() throws {
        let scenarios = try SymmetryScenarioModel.scenarios()
        let ordinary = try #require(scenarios.first(where: { $0.name == "ordinary" }))
        let reduced = try #require(scenarios.first(where: { $0.name == "reduced" }))
        let model = try checkedScenario(ordinary, in: "SymmetryExportModels.swift")
        #expect(!model.tlaBundle.cfg.contains("SYMMETRY"))
        #expect(try model.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
            .cfg.contains("SYMMETRY members"))
        #expect(try checkedScenario(reduced, in: "SymmetryExportModels.swift").tlaBundle.cfg.contains("SYMMETRY members"))
        let full = try ordinary.explore(maximumStates: 3)
        let selected = try reduced.explore(maximumStates: 3)
        #expect(Set(full.initialStates.map { $0.state.value }) == [.a, .b])
        #expect(full.initialStates == selected.initialStates)
        #expect(Set(full.transitions.keys) == Set(selected.transitions.keys))
        #expect(full.transitions.count == 2)
        for (source, edges) in full.transitions {
            let selectedEdges = try #require(selected.transitions[source])
            #expect(edges.count == 2)
            #expect(selectedEdges.count == edges.count)
            for edge in edges {
                #expect(selectedEdges.contains { $0.action == edge.action && $0.target == edge.target })
            }
        }
    }

    @Test("A scenario rejects symmetry with selected temporal checks when it is rendered")
    func scenarioSymmetryRequiresSafetyOnlyChecks() throws {
        let scenarios = TemporalSymmetryModel.scenarios()
        let temporal = try #require(scenarios.first { $0.name == "temporal" })
        let safety = try #require(scenarios.first { $0.name == "safety" })
        #expect(throws: ExportedConfiguration.SelectionError.symmetryWithLiveness) {
            try checkedScenario(temporal, in: "SymmetryExportModels.swift")
        }
        #expect(try checkedScenario(safety, in: "SymmetryExportModels.swift").tlaBundle.cfg.contains("SYMMETRY members"))
    }
}

extension SymmetryScenarioModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("ordinary", checking: []), .init("reduced", checking: [], symmetry: "members")]
    }
}

extension TemporalSymmetryModel {
    static func scenarios() -> [CheckRequest<Machine>] {
        [
            .init("temporal", checking: [.progress], deadlock: nil, symmetry: "members"),
            .init("safety", checking: [.stable], deadlock: nil, symmetry: "members")
        ]
    }
}
