@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLACompiler
import Testing

struct SymmetryExportTests {
    @Test("Ordinary specifications do not declare symmetry")
    func ordinarySpecificationsDoNotExportSymmetry() throws {
        let bundle = try CompiledModel(source: """
        @TLAModel
        struct Ordinary {
            private(set) var counter: Int = 0
        }
        """, declarationNamed: "Ordinary").render().tlaBundle
        #expect(!bundle.tla.contains("Permutations("))
        #expect(!bundle.cfg.contains("SYMMETRY"))
    }

    @Test("Primitive symmetry stays in the source but cannot select a TLC reduction")
    func rejectsPrimitiveSymmetryReduction() throws {
        let rendered = try CompiledModel(source: """
        @TLAModel
        struct ExplicitSymmetry {
            private(set) var counter: Int = 0

            @TLAName("Members") @Symmetry var members: Set<Int> { [1, 2] }
        }
        """, declarationNamed: "ExplicitSymmetry").render()
        let bundle = rendered.tlaBundle
        #expect(bundle.tla.contains("SymmMembers == Permutations({1, 2})"))
        #expect(!bundle.cfg.contains("SYMMETRY"))
        #expect(throws: CompilationDiagnostic.self) {
            try rendered.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
        }
    }

    @Test("A validation scenario does not select declared symmetry by default")
    func scenarioDefaultsToUnreducedChecking() throws {
        let model = try compiledFixture(SymmetryScenarioModel.self, in: "SymmetryExportTests.swift").render()
        #expect(!model.tlaBundle.cfg.contains("SYMMETRY"))
        #expect(try model.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
            .cfg.contains("SYMMETRY Symmmembers"))
        let scenarios = try SymmetryScenarioModel.scenarios()
        let ordinary = try #require(scenarios.first(where: { $0.name == "ordinary" }))
        let reduced = try #require(scenarios.first(where: { $0.name == "reduced" }))
        #expect(try !compiledFixture(SymmetryScenarioModel.self, in: "SymmetryExportTests.swift").render(validation: ordinary).tlaBundle.cfg.contains("SYMMETRY"))
        #expect(try compiledFixture(SymmetryScenarioModel.self, in: "SymmetryExportTests.swift").render(validation: reduced).tlaBundle.cfg.contains("SYMMETRY Symmmembers"))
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
        let model = try compiledFixture(TemporalSymmetryModel.self, in: "SymmetryExportTests.swift")
        let scenarios = TemporalSymmetryModel.scenarios()
        let temporal = try #require(scenarios.first { $0.name == "temporal" })
        let safety = try #require(scenarios.first { $0.name == "safety" })
        do {
            _ = try model.render(validation: temporal)
            Issue.record("Selected temporal checking must reject symmetry before export")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedSymmetryReduction)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
        #expect(try model.render(validation: safety).tlaBundle.cfg.contains("SYMMETRY Symmmembers"))
    }
}

/// Either member may start, and `choose` moves to either member; `members` permutes them.
@TLAName("SymmetryScenario") @TLAModel
struct SymmetryScenarioModel {
    enum SymmetryExportMember: String, CaseIterable, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    private(set) var value: SymmetryExportMember = #anyOf(SymmetryExportMember.allCases)

    @Action mutating func choose(member: SymmetryExportMember) {
        value = member
    }

    @TLAName("members") @Symmetry var members: Set<SymmetryExportMember> { Set(SymmetryExportMember.allCases) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("ordinary", checking: []), .run("reduced", checking: [], symmetry: .members)]
    }
}

/// A temporal property and an invariant beside a model-value symmetry; only a safety-only scenario may select it.
@TLAName("TemporalSymmetry") @TLAModel
struct TemporalSymmetryModel {
    enum SymmetryExportMember: String, CaseIterable, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    private(set) var state: Int = 1

    @TLAName("members") @Symmetry var members: Set<SymmetryExportMember> { Set(SymmetryExportMember.allCases) }
    @TLAName("progress") @Temporal var progress: TemporalProperty { .eventually(state == 1) }
    @TLAName("stable") @Invariant var stable: Bool { state >= 0 }

    static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("temporal", checking: [.progress], deadlock: nil, symmetry: .members),
            .run("safety", checking: [.stable], deadlock: nil, symmetry: .members)
        ]
    }
}
