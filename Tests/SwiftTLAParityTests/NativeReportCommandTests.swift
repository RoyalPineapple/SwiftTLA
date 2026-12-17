import Foundation
import SwiftTLAPortChecker
import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

struct NativeReportCommandTests {
    @Test("The detailed command distinguishes the requested comparison from the effective one")
    func reportComparison() throws {
        let id = "diagnostic-report-history-full"
        let exact = try report(id, limit: 3, allStarts: true, comparison: "exact")
        #expect(exact.contains("State comparison · exact equality\n"))
        #expect(exact.contains("historyBelowTwo  VIOLATED · expected to hold"))
        #expect(exact.contains("All starting candidates\n"))
        let hashed = try report(id, limit: 1, comparison: "fingerprint64")
        #expect(hashed.contains("State comparison · 64-bit fingerprints\n"))
        #expect(hashed.contains("historyBelowTwo  UNDETERMINED · state limit"))
        let view = try report("diagnostic-report-history-byphase", limit: 3, comparison: "fingerprint64")
        #expect(view.contains("Search identity · VIEW\n"))
        #expect(view.contains("State comparison · exact equality\n"))
    }

    @Test("Invalid comparison options cannot silently select the default search")
    func invalidComparison() {
        for options in [["--comparison"], ["--comparison", "unknown"], ["--comparison", "exact", "--comparison", "fingerprint64"]] {
            let arguments = ["report", "--case", "diagnostic-report-history-full", "--maximum-states", "3"] + options
            var diagnostics = ""
            let status = runNativeReport(arguments: arguments, output: { Issue.record("Unexpected search result \($0)") },
                                         diagnostic: { diagnostics += $0 })
            #expect(status == 2)
            #expect(diagnostics.contains("--comparison exact|fingerprint64"))
        }
    }

    @Test("The plain check describes the comparison actually used by the search")
    func reportsMeasuredComparison() throws {
        let compiled = try compiledFixture(ReportCommandHistory.self, in: "NativeReportCommandFixtures.swift")
        func measure(_ id: String, _ comparison: NativeStateComparison) throws -> NativeCheckMeasurement {
            try PortCatalog.$current.withValue(nativeReportCommandCatalog) {
                let selected = try modelValidationScenarios(caseID: id)
                let scenario = try #require(selected.first).scenario
                let rendered = try compiled.render(validation: scenario)
                return try NativeValidationRunner.check(scenario: scenario, rendered: rendered,
                    maximumStates: 3, stateComparison: comparison)
            }
        }
        let exact = try measure("diagnostic-report-history-full", .exact)
        let hashed = try measure("diagnostic-report-history-full", .fingerprint64)
        let projected = try measure("diagnostic-report-history-byphase", .fingerprint64)
        #expect(exact.report.states == 3)
        #expect(hashed.report.states == exact.report.states)
        #expect(hashed.report.properties == exact.report.properties)
        #expect(projected.report.states == 2)
        #expect(nativeComparisonDescription(exact.report) == "identity=full-snapshot comparison=exact")
        #expect(nativeComparisonDescription(projected.report) == "identity=view comparison=exact")
        let description = nativeComparisonDescription(hashed.report)
        #expect(description.contains("identity=full-snapshot comparison=fingerprint64"))
        #expect(description.contains("sample=3 retained identities, assuming uniform independent 64-bit hashes"))
    }

    @Test("The plain and retained searches honor the scenario policy and an explicit override")
    func scenarioComparisonPolicy() throws {
        let scenario = ExactReportCommandScenario(base: .run("exact", checking: [.historyBelowTwo], deadlock: nil))
        try expectReportedSearch(scenario, identity: .fullSnapshot, comparison: .exact)
        try expectReportedSearch(scenario, override: .fingerprint64, identity: .fullSnapshot, comparison: .fingerprint64)
    }

    @Test("The retained VIEW search reports exact equality after a fingerprint request")
    func viewComparisonPolicy() throws {
        let scenario = ReportCommandHistory.Machine.ValidationScenario.run(
            "view", checking: [.historyBelowTwo], deadlock: nil, view: .phaseKey)
        try expectReportedSearch(scenario, override: .fingerprint64, identity: .view, comparison: .exact)
    }

    private func expectReportedSearch(_ scenario: some ModelValidationScenario, override: NativeStateComparison? = nil,
                                      identity: NativeSearchIdentity, comparison: NativeStateComparison) throws {
        let compiled = try compiledFixture(ReportCommandHistory.self, in: "NativeReportCommandFixtures.swift")
        let rendered = try compiled.render(validation: scenario)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let measured = try NativeValidationRunner.check(scenario: scenario, rendered: rendered,
            maximumStates: 3, stateComparison: override)
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: scenario.name, rendered: rendered,
            maximumStates: 3, stateComparison: override, to: output)
        let retained = try JSONDecoder().decode(NativeValidationReport.self,
            from: Data(contentsOf: output.appendingPathComponent("report.json")))
        #expect(retained.search?.identity == identity)
        #expect(retained.search?.comparison == comparison)
        #expect(retained.search == report.search)
        #expect(retained.search == measured.report.search)
        #expect(retained.graphComplete)
        #expect(retained.states == measured.report.states)
    }

    @Test("The retained report states the starts, exclusions and expectations of its search")
    func retainsCoverage() throws {
        // Starts 0 and 1. The constraint admits only 0, whose two steps reach 2 (state constraint) and 3 (action constraint).
        let scenario = ReportCommandConstraint.Machine.ValidationScenario.run("excluded", checking: [.belowFour], deadlock: nil)
        let rendered = try compiledFixture(ReportCommandConstraint.self, in: "NativeReportCommandFixtures.swift")
            .render(validation: scenario)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        _ = try NativeValidationRunner.run(scenario: scenario, caseID: scenario.name, rendered: rendered,
            maximumStates: 3, to: output)
        let report = try #require(JSONSerialization.jsonObject(
            with: Data(contentsOf: output.appendingPathComponent("report.json"))) as? [String: Any])
        #expect(report["initialStates"] as? Int == 1)
        let coverage = try #require(report["coverage"] as? [String: Any])
        #expect(coverage["startingCandidates"] as? Int == 2)
        #expect(coverage["startingSelection"] as? String == "configuredCandidates")
        #expect(coverage["enumeratesAllInitialStates"] as? Bool == true)
        #expect(coverage["exclusions"] as? [String: Int] == [
            "initialStateCandidates": 1, "successorStateCandidates": 1, "actionCandidates": 1, "frozenCandidates": 0
        ])
        #expect(coverage["expectations"] as? [String: String] == ["belowFour": "satisfied"])
        #expect(coverage["selectedRequirements"] as? String == "MET WITHIN SCOPE")
    }

    private typealias History = ReportCommandHistory.Machine.ValidationScenario

    @Test("The plain check states the coverage and requirements of the detailed report")
    func checkStatesReportCoverage() throws {
        func expectCoverage(_ scenario: some ModelValidationScenario, of model: CompiledModel, limit: Int = 3,
                            _ expected: (Int) -> String) throws {
            let measured = try NativeValidationRunner.check(scenario: scenario, rendered: model.render(validation: scenario),
                maximumStates: limit, stateComparison: .exact)
            let detailed = try scenario.checkReport(maximumStates: limit, stateComparison: .exact).coverage
            let traversal = try #require(detailed.context.traversal)
            let coverage = try #require(measured.report.coverage)
            #expect(nativeCoverageDescription(measured.report) == expected(traversal.queueCapacityRejections ?? 0))
            #expect(coverage.startingCandidates == detailed.startingCandidates)
            #expect(coverage.startingSelection == detailed.context.startingSelection)
            #expect(coverage.enumeratesAllInitialStates == detailed.context.enumeratesAllInitialStates)
            #expect(coverage.exclusions == traversal.exclusions)
            #expect(coverage.queueCapacityRejections == traversal.queueCapacityRejections)
        }
        let fixtures = "NativeReportCommandFixtures.swift"
        let history = try compiledFixture(ReportCommandHistory.self, in: fixtures)
        let nothingExcluded = "excluded-candidates=(0 initial, 0 state, 0 action)"
        try expectCoverage(History.run("full", checking: [.historyBelowTwo], deadlock: nil), of: history) { _ in
            "starting-candidates=1 (all legal starts) \(nothingExcluded) requirements=(FAILED)"
        }
        try expectCoverage(History.run("expected", checking: [], expectingViolations: [.historyBelowTwo], deadlock: nil),
                           of: history) { _ in
            "starting-candidates=1 (all legal starts) \(nothingExcluded) "
                + "expected-violations=historyBelowTwo requirements=(MET WITHIN SCOPE)"
        }
        try expectCoverage(ExactReportCommandScenario(base: .run("sampled", checking: [.phaseIsBit], deadlock: nil),
                                                      claimsEveryStartWhileSampling: true), of: history) { _ in
            "starting-candidates=1 (sampled candidates) \(nothingExcluded) requirements=(MET WITHIN SCOPE)"
        }
        try expectCoverage(ReportCommandConstraint.Machine.ValidationScenario.run("excluded", checking: [.belowFour], deadlock: nil),
                           of: compiledFixture(ReportCommandConstraint.self, in: fixtures)) { _ in
            "starting-candidates=2 (all legal starts) excluded-candidates=(1 initial, 1 state, 1 action) "
                + "requirements=(MET WITHIN SCOPE)"
        }
        try expectCoverage(ReportCommandQueue.Machine.ValidationScenario.run("full", checking: [.NoTwoWaiting], deadlock: nil),
                           of: compiledFixture(ReportCommandQueue.self, in: fixtures), limit: 100) { rejected in
            "starting-candidates=1 (all legal starts) \(nothingExcluded) queue-capacity-rejections=\(rejected) "
                + "requirements=(MET WITHIN SCOPE)"
        }
    }

    @Test("The native report command discloses VIEW coverage and distinguishes an expected full-state violation")
    func hiddenHistory() throws {
        let reduced = try report("diagnostic-report-history-byphase", limit: 3, allStarts: true)
        #expect(reduced.hasPrefix("native report diagnostic-report-history-byphase\n"))
        let summary = try #require(reduced.split(separator: "\n").dropFirst().first)
        #expect(summary.contains("VIEW phaseKey"))
        #expect(summary.contains("VIEW omitted snapshots"))
        #expect(summary.contains("1 starting candidate (all legal starts)"))
        #expect(summary.contains("search exhausted within 3-state limit"))
        #expect(reduced.contains("Search identity · VIEW\n"))
        #expect(reduced.contains("VIEW name · phaseKey\n"))
        #expect(reduced.contains("Checks are scoped to retained representatives."))
        #expect(reduced.contains("Search exhausted\n"))
        #expect(reduced.contains("historyBelowTwo  HELD in every checked state within VIEW scope · expected to hold"))
        #expect(reduced.contains("Checks omitted · historyAtZero"))
        #expect(reduced.contains("Starting candidates · 1 · all legal starts\n"))
        #expect(reduced.contains("Scope: 3-state limit · deadlock checking off\n"))
        #expect(reduced.contains("Traversal counts · 1 initial identities · 2 distinct states · 2 retained transitions\n"))
        #expect(reduced.contains("Traversal fairness · none\n"))
        #expect(reduced.contains("Selected requirements · MET WITHIN SCOPE\n"))
        #expect(reduced.hasSuffix("All starting candidates\nhistory: 0, phase: 0"))

        let full = try report("diagnostic-report-history-full", limit: 3)
        let expected = try report("diagnostic-report-history-expected", limit: 3)
        for result in [full, expected] {
            #expect(result.contains("Search identity · full snapshot\n"))
            #expect(result.contains("COUNTEREXAMPLE\n"))
            #expect(result.contains(".advance → history: 1, phase: 1"))
            #expect(result.contains(".advance → history: 2, phase: 0"))
        }
        #expect(full.contains("historyBelowTwo  VIOLATED · expected to hold"))
        #expect(full.hasSuffix("Selected requirements · FAILED"))
        let observation = try #require(expected.split(separator: "\n").dropFirst().first)
        #expect(observation.hasPrefix("Property violated"))
        #expect(observation.hasSuffix("selected requirements MET WITHIN SCOPE"))
        #expect(expected.contains("historyBelowTwo  VIOLATED · expected violation"))
        #expect(expected.hasSuffix("Selected requirements · MET WITHIN SCOPE"))
    }

    @Test("Exact admission rejects VIEW, fingerprints, interruption, and omitted checks while still showing their reports")
    func strictReportScope() {
        let safe = "diagnostic-report-history-required"
        let exact = ["--comparison", "exact", "--require-exact"]
        let admitted = invokeReport(safe, limit: 3, options: exact + ["--require-property", "phaseIsBit"])
        #expect(admitted.status == 0)
        #expect(admitted.diagnostics.isEmpty)
        #expect(admitted.output.contains("phaseIsBit  HELD"))
        #expect(admitted.output.hasSuffix("Exact exploration requirement met."))

        for (id, budget, options, diagnostic, observation) in [
            ("diagnostic-report-history-byphase", 3, exact, "search used a VIEW", "HELD in every checked state within VIEW scope"),
            (safe, 3, ["--comparison", "fingerprint64", "--require-exact"], "search compared fingerprints", "phaseIsBit  HELD"),
            (safe, 1, exact, "search reached its state limit", "phaseIsBit  UNDETERMINED"),
            (safe, 3, exact + ["--require-property", "historyAtZero"], "required checks were omitted: historyAtZero", "phaseIsBit  HELD")
        ] {
            let rejected = invokeReport(id, limit: budget, options: options)
            #expect(rejected.status == 2, "\(id), \(options)")
            #expect(rejected.diagnostics.contains(diagnostic), "\(rejected.diagnostics)")
            #expect(rejected.output.contains(observation), "\(rejected.output)")
            #expect(!rejected.output.contains("Exact exploration requirement met."))
        }
    }

    @Test("A strict request uses equality unless the caller names another comparison")
    func strictRequestDefaultsToEquality() {
        let id = "diagnostic-report-history-required"
        let strict = invokeReport(id, limit: 3, options: ["--require-exact"])
        #expect(strict.status == 0, "\(strict.diagnostics)")
        #expect(strict.output.contains("State comparison · exact equality\n"))
        #expect(strict.output.hasSuffix("Exact exploration requirement met."))

        let ordinary = invokeReport(id, limit: 3, options: [])
        #expect(ordinary.status == 0)
        #expect(ordinary.output.contains("State comparison · 64-bit fingerprints\n"))
    }

    @Test("An exhausted strict search is refused for partial starts, sampled starts and excluded candidates", arguments: [
        ("diagnostic-report-starts-partial", "the search did not enumerate all legal starts",
         "1 starting candidate (configured candidates)", "phaseIsBit"),
        ("diagnostic-report-starts-sampled", "the search did not enumerate all legal starts",
         "1 starting candidate (sampled candidates)", "phaseIsBit"),
        ("diagnostic-report-constraint-excluded", "the search excluded candidates",
         "excluded candidates 1 initial, 1 state, 1 action", "belowFour")
    ])
    func strictReportNamesMissingScope(id: String, refusal: String, scope: String, property: String) throws {
        let result = invokeReport(id, limit: 3, options: ["--require-exact"])
        #expect(result.status == 2)
        #expect(result.diagnostics.hasSuffix("exact exploration requirement unmet. \(refusal).\n"), "\(result.diagnostics)")
        let summary = try #require(result.output.split(separator: "\n").dropFirst().first)
        #expect(summary.contains(scope), "\(summary)")
        #expect(summary.contains("exact equality"))
        #expect(summary.contains("search exhausted within 3-state limit"))
        #expect(summary.hasSuffix("selected requirements MET WITHIN SCOPE"))
        #expect(result.output.contains("\(property)  HELD in every checked state · expected to hold"))
        #expect(!result.output.contains("Exact exploration requirement met."))
    }

    @Test("An exhausted strict search is refused after a full message queue rejected steps")
    func strictReportRefusesCapacityRejections() throws {
        let result = invokeReport("diagnostic-report-queue-full", limit: 100, options: ["--require-exact"])
        #expect(result.status == 2)
        #expect(result.diagnostics.hasSuffix(
            "exact exploration requirement unmet. a full message queue rejected steps.\n"), "\(result.diagnostics)")
        #expect(!result.output.contains("Exact exploration requirement met."))
        // The observation and the bound that produced it stay in the report.
        #expect(result.output.contains("NoTwoWaiting  HELD in every checked state · expected to hold"))
        let summary = try #require(result.output.split(separator: "\n").dropFirst().first)
        #expect(summary.contains("queue capacity 1 per sender"))
        #expect(!summary.contains(" 0 capacity rejections"))
        #expect(summary.contains("search exhausted within 100-state limit"))
    }

    @Test("Strict admission preserves a decisive expected violation without treating it as exhaustive")
    func strictReportRetainsDecisiveFinding() {
        let result = invokeReport("diagnostic-report-history-expected", limit: 3,
                                  options: ["--comparison", "exact", "--require-exact"])
        #expect(result.status == 2)
        #expect(result.diagnostics.contains("search stopped on a counterexample"))
        #expect(result.output.contains("historyBelowTwo  VIOLATED · expected violation"))
        #expect(result.output.contains("Selected requirements · MET WITHIN SCOPE"))
        #expect(!result.output.contains("Exact exploration requirement met."))
    }

    @Test("Exact completion does not accept a mismatched public action expectation")
    func strictReportRejectsUnmetExpectation() {
        let result = invokeReport("diagnostic-report-clock-midnight", limit: 3,
                                  options: ["--comparison", "exact", "--require-exact"])
        #expect(result.status == 2)
        #expect(result.diagnostics.contains("exact exploration completed without meeting selected requirements"))
        #expect(result.output.contains("Search exhausted"))
        #expect(result.output.contains("midnightRollover  failed"))
        #expect(!result.output.contains("Exact exploration requirement met."))
    }

    @Test("The native report command separates a wrong midnight outcome from exhaustion and the state limit")
    func midnight() throws {
        let id = "diagnostic-report-clock-midnight"
        let exhausted = try report(id, limit: 3)
        #expect(exhausted.contains("Search exhausted\n"))
        #expect(exhausted.contains("validTime  HELD in every checked state · expected to hold"))
        #expect(exhausted.contains("Scope: 3-state limit · deadlock checking off\n"))
        #expect(exhausted.contains("Traversal counts · 1 initial identities · 2 distinct states · 1 retained transitions\n"))

        let limited = try report(id, limit: 1)
        #expect(limited.contains("INCOMPLETE · another distinct state exceeded the 1-state limit\n"))
        #expect(limited.contains("validTime  UNDETERMINED · state limit · expected to hold"))
        #expect(limited.contains("Scope: 1-state limit · deadlock checking off\n"))
        #expect(limited.contains("Traversal counts · 1 initial identities · 1 distinct states · 0 retained transitions\n"))

        for result in [exhausted, limited] {
            #expect(result.contains("Search identity · full snapshot\n"))
            #expect(result.contains("Start: hour: 23, minute: 59, second: 59\n"))
            let rollover = try #require(result.split(separator: "\n").first { $0.hasPrefix("midnightRollover  failed") })
            #expect(rollover.contains("expected"))
            #expect(rollover.contains("hour: 0, minute: 0, second: 0"))
            #expect(rollover.contains("observed"))
            #expect(rollover.contains("hour: 23, minute: 0, second: 0"))
            #expect(result.hasSuffix("Selected requirements · FAILED"))
            #expect(!result.contains("COUNTEREXAMPLE"))
        }
    }

    private func report(_ id: String, limit: Int, allStarts: Bool = false, comparison: String? = nil) throws -> String {
        var options: [String] = []
        if allStarts { options.append("--all-starts") }
        if let comparison { options += ["--comparison", comparison] }
        let result = invokeReport(id, limit: limit, options: options)
        try #require(result.status == 0, "\(result.diagnostics)")
        try #require(result.diagnostics.isEmpty)
        return result.output
    }

    private func invokeReport(_ id: String, limit: Int, options: [String]) -> (status: Int32, output: String, diagnostics: String) {
        var output: [String] = []
        var diagnostics: [String] = []
        let arguments = ["report", "--case", id, "--maximum-states", String(limit)] + options
        let status = PortCatalog.$current.withValue(nativeReportCommandCatalog) {
            runNativeReport(arguments: arguments, output: { output.append($0) }, diagnostic: { diagnostics.append($0) })
        }
        return (status, output.joined(separator: "\n"), diagnostics.joined())
    }
}
