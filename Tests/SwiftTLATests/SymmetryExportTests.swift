@testable import SwiftTLA
import SwiftTLAMacros
import SwiftTLANativeCompiler
import Testing

struct SymmetryExportTests {
    @Test("Ordinary specifications do not declare symmetry")
    func ordinarySpecificationsDoNotExportSymmetry() throws {
        let bundle = try CompiledModel(source: """
        @TLAModel
        enum Ordinary {
            struct State { var counter: Int = 0 }

            static var spec: TLASpec {
                #spec(State.self) { state in }
            }
        }
        """, declarationNamed: "Ordinary").render().tlaBundle
        #expect(!bundle.tla.contains("Permutations("))
        #expect(!bundle.cfg.contains("SYMMETRY"))
    }

    @Test("Primitive symmetry stays in the source but cannot select a TLC reduction")
    func rejectsPrimitiveSymmetryReduction() throws {
        let rendered = try CompiledModel(source: """
        @TLAModel
        enum ExplicitSymmetry {
            enum Member: Int, CaseIterable { case one = 1, two = 2 }
            struct State { var counter: Int = 0 }

            static var spec: TLASpec {
                #spec(State.self) { state in
                    Symmetry("Members", Set(Member.all))
                }
            }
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
        let scenarios = try SymmetryScenarioModel.Machine.validationScenarios()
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

    @Test("Scenario symmetry selection rejects foreign and duplicate handles")
    func scenarioSymmetryRequiresOneOwnedHandle() {
        let registered = Symmetry("members", Set([1, 2]))
        let foreign = Symmetry("members", Set([1, 2]))
        let state = Var<Int>("state")
        let foreignSpec = TLASpec("ForeignSymmetry") {
            Variable(state, 0)
            registered
            Validation(_name: "check") {}.usingSymmetry(foreign)
        }
        let duplicateSpec = TLASpec("DuplicateSymmetry") {
            Variable(state, 0)
            registered
            Validation(_name: "check") {}
                .usingSymmetry(registered).usingSymmetry(registered)
        }
        for (spec, reason) in [(foreignSpec, "foreign or unregistered symmetry selection"),
                               (duplicateSpec, "duplicate check selection")] {
            do {
                _ = try spec.compile()
                Issue.record("Expected symmetry selection to reject \(reason)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "validation.check")
                #expect(diagnostic.actual == reason)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error)")
            }
        }
    }

    @Test("A scenario rejects symmetry with selected temporal checks during compilation")
    func scenarioSymmetryRequiresSafetyOnlyChecks() throws {
        let state = Var<Int>("state")
        let members = Symmetry("members", Set([1, 2]))
        let progress = Eventually("progress", state == 1)
        let spec = TLASpec("TemporalSymmetry") {
            Variable(state, 1)
            members
            progress
            Validation(_name: "check") {}.usingSymmetry(members)
        }
        do {
            _ = try spec.compile()
            Issue.record("Selected temporal checking must reject symmetry before export")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedSymmetryReduction)
            #expect(diagnostic.path == "validation.check.symmetry")
            #expect(diagnostic.actual == "progress")
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }

        let stable = Invariant("stable") { state >= 0 }
        let safetyOnly = TLASpec("SelectedSafetySymmetry") {
            Variable(state, 1)
            members
            stable
            progress
            Validation(_name: "check") {}.checking(only: [stable]).usingSymmetry(members)
        }
        _ = try safetyOnly.compile()
    }
}

@TLAModel
private enum SymmetryScenarioModel {

    enum Member: String, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
        var tlaValue: TLAValue { .constant(rawValue) }
        init?(formalValue: TLAValue) {
            guard case .constant(let name) = formalValue else { return nil }
            self.init(rawValue: name)
        }
    }

    struct State {
        var value: Member
    }

    enum Action: Hashable, Sendable {
        case choose(member: Member)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SymmetryScenario") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(Member.all))

            Constant("a", Member.a)
            Constant("b", Member.b)
            let members = Symmetry(Set(Member.all))
            members
            Do(Action.Label.choose, over: Member.all) { member in Assign(state.value, to: member) }
            let ordinary = Validation {}
            ordinary
            let reduced = Validation {}.usingSymmetry(members)
            reduced
        }
    }
}
