import PortTestScope
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct CheckSelectionTests {
    @Test("selected checks preserve the complete graph and report omitted claims")
    func preservesGraph() throws {
        let scenarios = SelectedChecksModel.scenarios()
        let runs = try scenarios.map { try NativeScenarioRun($0, maximumStates: 2) }
        for run in runs { try run.validateExpectations() }
        let graphs = try scenarios.map {
            try NativeModelRun($0.explore(maximumStates: 2), rendered: compiledFixture(SelectedChecksModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckSelectionModels.swift").render(validation: $0)).graph
        }
        #expect(graphs.allSatisfy { $0 == graphs[0] })
        #expect(graphs[0].graph.states.count == 2)
        #expect(runs[0].native.graph == nil)
        #expect(runs[0].native.checks.properties["StaysZero"] == .unavailable)
        #expect(runs[0].native.checks.deadlock == .unavailable)
        #expect(runs[1].native.graph == graphs[1])
        #expect(runs[2].native.graph == graphs[2])
        #expect(runs[0].coverage.coversCompleteScenario)
        #expect(!runs[1].coverage.coversCompleteScenario)
        #expect(runs[1].coverage.selectedProperties == ["Reached", "Safe"])
        #expect(runs[1].coverage.omittedProperties == ["InitiallyZero", "StaysZero"])
        #expect(runs[1].native.checks.deadlock == nil)
        #expect(Set(runs[1].native.checks.properties.keys) == ["Reached", "Safe"])
        #expect(runs[2].native.checks.properties.isEmpty)
        #expect(runs[2].native.checks.deadlock == nil)
        for scenario in scenarios {
            let graph = try scenario.explore(maximumStates: 2)
            #expect(graph.deadlockedStates.count == 1)
            #expect(throws: ExplorationError.stateLimitExceeded(1)) { try scenario.explore(maximumStates: 1) }
        }
    }

    @Test("native and direct or PlusCal exports share the selected check configuration")
    func exportsSelection() throws {
        let scenario = try #require(SelectedChecksModel.scenarios().dropFirst().first)
        let rendered = try renderCorpusValidation(scenario)
        let starts = try scenario.initialMachines()
        #expect(starts.count == 2)
        // The endless one-turn process always starts at advance and needs no stored control.
        for (initial, nextValues) in [(0, [1]), (1, [])] {
            let start = try #require(starts.first { $0.state.value == initial })
            let fields = try start.formalProjection(of: start.snapshot).entries
            #expect(fields.map(\.token.description) == ["value"])
            #expect(fields.map(\.value) == [.int(initial)])
            #expect(try start.successors(for: .advance).map(\.state.value) == nextValues)
        }
        let plusCal = try rendered.plusCalBundle()
        for module in [rendered.tlaBundle.root.tla, plusCal.root.tla] {
            let variables = module.split(separator: "\n").filter { $0.hasPrefix("VARIABLES ") }
            #expect(variables == ["VARIABLES value"])
        }
        #expect(rendered.actions.map(\.sourceName) == ["advance"])
        #expect(plusCal.root.tla.contains("\n  advance: while (TRUE) {"))
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        #expect(cfg.contains("CHECK_DEADLOCK FALSE"))
        #expect(cfg.contains("INVARIANT Safe"))
        #expect(cfg.contains("INVARIANT Reached"))
        #expect(!cfg.contains("INVARIANT InitiallyZero"))
        #expect(!cfg.contains("PROPERTY StaysZero"))
        #expect(plusCal.root.cfg == cfg)
        #expect(rendered.tlaBundle.tla == (try compiledFixture(SelectedChecksModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckSelectionModels.swift").render()).tlaBundle.tla)
        #expect(scenario.checking.properties == [.Safe, .Reached])
        #expect(scenario.expectations == [.Safe: .satisfied, .Reached: .satisfied])
        #expect(rendered.publicActionChecks.map(\.name) == ["advancesFromZero", "rejectsAfterAdvance"])
        let results = try scenario.checkPublicActions()
        #expect(results.map(\.verdict) == [.passed, .passed])
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try SelectedChecksModel.Machine.makeMachine(.init(value: 2))
        }
    }

    @Test("unselected predicates are not evaluated")
    func skipsUndefinedPredicates() throws {
        #expect(UnselectedPredicateModel.Action.terminating.rawValue == "Terminating")
        let scenario = try #require(UnselectedPredicateModel.scenarios().first)
        let graph = try scenario.explore(maximumStates: 1)
        #expect(graph.transitions.count == 1)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.reachabilityResults.isEmpty)
        #expect(graph.temporalResults.isEmpty)
    }

    #if os(macOS) || os(Linux)
    // A selected temporal claim runs the author's property too, whose division by zero stops the process.
    @Test("a selected temporal claim that divides by zero stops the process")
    func selectedUndefinedTemporal() async {
        await #expect(processExitsWith: .failure) {
            _ = try? ReachabilityGraph(initialMachines: UnselectedPredicateModel.Machine.initialMachines(), maximumStates: 1,
                checking: ModelChecks<UnselectedPredicateModel.Machine.Property>(
                    properties: [.UndefinedTemporal], checkDeadlock: false))
        }
    }

    // A selected invariant or goal runs the author's property, whose division by zero stops the process.
    @Test("a selected invariant that divides by zero stops the process")
    func selectedUndefinedInvariant() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            _ = try? ReachabilityGraph(initialMachines: UnselectedPredicateModel.Machine.initialMachines(), maximumStates: 1,
                checking: ModelChecks<UnselectedPredicateModel.Machine.Property>(
                    properties: [.UndefinedInvariant], checkDeadlock: false))
        }
    }

    @Test("a selected goal that divides by zero stops the process")
    func selectedUndefinedGoal() async {
        await #expect(processExitsWith: .failure) {
            _ = try? ReachabilityGraph(initialMachines: UnselectedPredicateModel.Machine.initialMachines(), maximumStates: 1,
                checking: ModelChecks<UnselectedPredicateModel.Machine.Property>(
                    properties: [.UndefinedGoal], checkDeadlock: false))
        }
    }
    #endif

    @Test("invalid selection, mode, and expectations for disabled checks fail compilation", arguments: 0..<10)
    func rejectsInvalidSelection(variant: Int) throws {
        var spec = try selectedCheckCompileInput()
        var scenario = try #require(spec.validationScenarios.first)
        let selected = try #require(scenario.propertySelections.first)
        switch variant {
        case 0: scenario.propertySelections.append(selected)
        case 1: scenario.deadlockSelections.append(true)
        case 2: scenario.propertySelections = [selected + [selected[0]]]
        case 3: scenario.propertySelections = [[.init(name: "Safe")]]
        case 4: scenario.deadlockExpectations = [.violated]
        case 5: scenario.checkingModeSelections = [.exhaustive, .decisiveCounterexample]
        case 6: scenario.expectations = [(try #require(spec.invariants[1].reference), .violated)]
        case 7: scenario.checkingModeSelections = [.simulation(traces: 0, maximumDepth: 100)]
        case 8: scenario.checkingModeSelections = [.simulation(traces: 1, maximumDepth: 1)]
        default:
            scenario.propertySelections = [[try #require(spec.invariants[0].reference)]]
            scenario.checkingModeSelections = [.simulation(traces: 1, maximumDepth: 1)]
            scenario.expectations = [(try #require(spec.invariants[0].reference), .satisfied)]
        }
        spec.validationScenarios = [scenario]
        #expect(throws: CompilationDiagnostic.self) { try spec.compile() }
    }

    @Test("selection contributes to compilation identity")
    func fingerprintsSelection() throws {
        let original = try selectedCheckCompileInput()
        var changed = original
        changed.validationScenarios[0].propertySelections = [[]]
        #expect(try original.compile().identity != changed.compile().identity)
        changed = original
        changed.validationScenarios[0].deadlockSelections = [true]
        #expect(try original.compile().identity != changed.compile().identity)
        changed = original
        changed.validationScenarios[0].checkingModeSelections = [.decisiveCounterexample]
        #expect(try original.compile().identity != changed.compile().identity)
    }

    private func selectedCheckCompileInput() throws -> TLASpec {
        var spec = try syntaxSource(SelectedChecksModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckSelectionModels.swift")
        let safe = try #require(spec.invariants.first { $0.name == "Safe" }?.reference)
        let reached = try #require(spec.reachabilityProperties.first { $0.name == "Reached" }?.reference)
        var selected = ValidationDeclaration(name: "Selected", bindings: [])
        selected.propertySelections = [[safe, reached]]
        selected.deadlockSelections = [false]
        spec.validationScenarios = [selected]
        return spec
    }
}
