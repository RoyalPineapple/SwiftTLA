@_spi(Checking) import SwiftTLA
import Testing
import UpstreamParity

struct NativeScenarioViewRoutingTests {
    @Test("A Swift view named like another view’s operator still selects its own identity")
    func resolvesViewBySwiftName() throws {
        let run = CheckRequest<SearchAgreementViewedInvariants.Machine>("history",
            checking: [.historyBelowTwo], deadlock: nil, view: "fullHistory")
        let rendered = try checkedScenario(run, in: "SearchAgreementFixtures.swift")
        #expect(run.selectedViewName == "fullHistory")
        #expect(run.selectedViewOperator == "NoMerge")
        #expect(rendered.tlaBundle.tla.contains("NoMerge == history\n"))
        #expect(rendered.tlaBundle.cfg.contains("VIEW NoMerge\n"))
        #expect(!rendered.tlaBundle.cfg.contains("VIEW fullHistory\n"))
        let report = try run.checkReport(maximumStates: 3)
        #expect(report.selectedViewOperator == "NoMerge")
        #expect(report.propertyResults[.historyBelowTwo]?.observed == .violated)
    }

    @Test("The corpus runner uses the chosen VIEW for its state count and invariant result")
    func respectsSelectedView() throws {
        typealias Machine = SearchAgreementViewedInvariants.Machine
        let scenarios = try SearchAgreementViewedInvariants.scenarios()
        let viewed = try #require(scenarios.first { $0.name == "merged" })
        let concrete = CheckRequest<Machine>("concrete", checking: viewed.checking.properties,
            deadlock: nil, behavior: viewed.behavior)
        let fixture = "SearchAgreementFixtures.swift"

        // The comparison runs start identically. Only the identity that admits new states changes.
        let concreteStarts = try concrete.initialMachines().map(\.snapshot)
        let viewedStarts = try viewed.initialMachines().map(\.snapshot)
        #expect(concreteStarts == viewedStarts)
        let complete = try NativeScenarioRun(concrete, rendered: checkedScenario(concrete, in: fixture), maximumStates: 3)
        guard case .violated(let witness)? = complete.native.checks.properties["historyBelowTwo"] else {
            Issue.record("Expected the complete-state run to find the hidden counterexample")
            return
        }
        #expect(witness.steps.count == 3)

        let rendered = try checkedScenario(viewed, in: fixture)
        #expect(viewed.selectedViewName == "byPhase")
        let selected = try #require(viewed.selectedViewOperator)
        #expect(selected == "fullHistory")
        #expect(rendered.tlaBundle.tla.contains("fullHistory == phase\n"))
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("VIEW \(selected)"))
        #expect(rendered.checkNames == ["historyBelowTwo"])
        let streamed = try viewed.runValidation(maximumStates: 3, checking: viewed.checking,
            stopOnViolation: true, stopOnReachability: false) { _ in }
        #expect(streamed.completion == .exhausted)
        #expect(streamed.states == 2 && streamed.edges == 2)

        let captured = try NativeScenarioRun(viewed, rendered: rendered, maximumStates: 3)
        try captured.validateExpectations()
        let graph = try #require(captured.native.graph)
        #expect(graph.isComplete && graph.usesView)
        #expect(graph.graph.states.count == 2)
        #expect(graph.graph.edges.count == 2)
        #expect(captured.native.checks.properties["historyBelowTwo"] == .satisfied)
        #expect(captured.coverage.selectedViewOperator == selected)
        #expect(!captured.coverage.coversCompleteScenario)

        let fullClaim = try GraphRun(isComplete: true, graph: graph.graph,
            observableActions: graph.observableActions, outcome: graph.outcome)
        #expect(compareFiniteGraphs(tlc: fullClaim, swift: graph).differences == [.viewProjection(tlc: false, swift: true)])
        #expect(throws: EvidenceFormatError.invalidField(record: viewed.name,
            field: "comparison requires a complete graph of full snapshots")) {
            try captured.validateComparison(.init(differences: []), checks: [])
        }
    }
}
