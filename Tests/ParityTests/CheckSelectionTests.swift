import PortTestScope
import Foundation
import ModelRunSupport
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
            try NativeModelRun($0.explore(maximumStates: 2), rendered: renderCorpusValidation($0)).graph
        }
        #expect(graphs.allSatisfy { $0 == graphs[0] })
        #expect(graphs[0].graph.states.count == 2)
        #expect(runs[0].native.graph == graphs[0])
        let checks = runs[0].native.checks
        guard case .violated(let witness) = checks.properties["StaysZero"] else {
            Issue.record("The full run must find the initial temporal violation")
            return
        }
        #expect(witness.steps.count == 1)
        let start = try #require(witness.steps.first)
        #expect(graphs[0].graph.states[start.state]?.bindings["value"] == .integer(1))
        #expect(checks.properties["InitiallyZero"] == .violated(witness))
        #expect(checks.deadlock == .violated(witness))

        let all = scenarios[0]
        let decisive = CheckRequest<SelectedChecksModel>(all.name, checking: all.checking.properties,
            expectingViolations: [.InitiallyZero, .StaysZero], deadlock: all.deadlockExpectation,
            checkingMode: .decisiveCounterexample, behavior: all.behavior)
        let stopped = try NativeScenarioRun(decisive, rendered: runs[0].native.rendered, maximumStates: 2)
        try stopped.validateExpectations()
        guard case .violated(let first) = stopped.native.checks.properties["InitiallyZero"] else {
            Issue.record("The decisive check must stop at the violated invariant")
            return
        }
        #expect(first.steps == witness.steps)
        #expect(stopped.native.graph == nil)
        #expect(stopped.native.checks.properties["StaysZero"] == .unavailable)
        #expect(stopped.native.checks.deadlock == .unavailable)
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

    @Test("native and TLA+ exports share the selected check configuration")
    func exportsSelection() throws {
        let scenario = try #require(SelectedChecksModel.scenarios().dropFirst().first)
        let rendered = try renderCorpusValidation(scenario)
        let starts = try scenario.initialMachines()
        #expect(starts.count == 2)
        // The endless one-turn process always starts at advance and needs no stored control.
        for (initial, nextValues) in [(0, [1]), (1, [])] {
            let start = try #require(starts.first { $0.value == initial })
            let fields = try start.formalProjection(of: start.snapshot).entries
            #expect(fields.map(\.token.description) == ["value"])
            #expect(fields.map(\.value) == [.int(initial)])
            #expect(try start.successors(for: .advance).map(\.value) == nextValues)
        }
        let variables = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.hasPrefix("VARIABLES ") }
        #expect(variables == ["VARIABLES value, position"])
        let position = try #require(rendered.positionProjection?.processes.first)
        #expect(position.exported == "position")
        #expect(position.native == nil)
        #expect(try position.position("advance") == "advance")
        #expect(rendered.actions.map(\.sourceName) == ["advance"])
        let cfg = try #require(rendered.tlaBundle.root.cfg)
        #expect(cfg.contains("CHECK_DEADLOCK FALSE"))
        #expect(cfg.contains("INVARIANT Safe"))
        #expect(cfg.contains("INVARIANT Reached_unreached\n"))
        #expect(!cfg.contains("INVARIANT InitiallyZero"))
        #expect(!cfg.contains("PROPERTY StaysZero"))
        let graphOnly = try #require(SelectedChecksModel.scenarios().last)
        #expect(rendered.tlaBundle.tla == (try renderCorpusValidation(graphOnly)).tlaBundle.tla)
        #expect(scenario.checking.properties == [.Safe, .Reached])
        #expect(scenario.expectations == [.Safe: .satisfied, .Reached: .satisfied])
        #expect(rendered.publicActionChecks.map(\.name) == ["advancesFromZero", "rejectsAfterAdvance"])
        for (index, check) in rendered.publicActionChecks.enumerated() {
            try check.bundle.validateDeclaredClosure()
            #expect(check.bundle.imports.map(\.tla) == [rendered.tlaBundle.root.tla])
            #expect(check.bundle.root.tla.contains("position = \"advance\""))
            #expect(check.bundle.root.tla.contains("value = \(index)"))
            #expect(check.bundle.root.tla.contains("TLCGet(\"stats\").distinct = \(2 - index)"))
            #expect(check.bundle.cfg.contains("INVARIANT \(check.invariant)\n"))
            #expect(check.bundle.cfg.contains("POSTCONDITION \(check.postcondition)\n"))
            #expect(!check.bundle.cfg.contains("INVARIANT Safe"))
        }
        let results = try scenario.checkPublicActions()
        #expect(results.map(\.verdict) == [.passed, .passed])
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try SelectedChecksModel(validating: .init(value: 2))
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
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let starts = try UnselectedPredicateModel.initialMachines()
            guard starts.count == 1, starts.first?.divisor == 0 else { return }
            try atTrap {
                try ReachabilityGraph(initialMachines: starts, maximumStates: 1,
                    checking: ModelChecks<UnselectedPredicateModel.Property>(
                        properties: [.UndefinedTemporal], checkDeadlock: false))
            }
        })
    }

    // A selected invariant or goal runs the author's property, whose division by zero stops the process.
    @Test("a selected invariant that divides by zero stops the process")
    func selectedUndefinedInvariant() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let starts = try UnselectedPredicateModel.initialMachines()
            guard starts.count == 1, starts.first?.divisor == 0 else { return }
            try atTrap {
                try ReachabilityGraph(initialMachines: starts, maximumStates: 1,
                    checking: ModelChecks<UnselectedPredicateModel.Property>(
                        properties: [.UndefinedInvariant], checkDeadlock: false))
            }
        })
    }

    @Test("a selected goal that divides by zero stops the process")
    func selectedUndefinedGoal() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let starts = try UnselectedPredicateModel.initialMachines()
            guard starts.count == 1, starts.first?.divisor == 0 else { return }
            try atTrap {
                try ReachabilityGraph(initialMachines: starts, maximumStates: 1,
                    checking: ModelChecks<UnselectedPredicateModel.Property>(
                        properties: [.UndefinedGoal], checkDeadlock: false))
            }
        })
    }
    #endif
}
