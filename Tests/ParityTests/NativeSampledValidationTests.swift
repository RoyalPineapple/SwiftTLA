import Foundation
import Testing
import SwiftTLA
@testable import UpstreamParity

struct NativeSampledValidationTests {
    private struct Trace: Decodable {
        let kind: String
        let property: String
        let steps: [Step]

        struct Step: Decodable {
            let state: [String: TLAValue]
        }
    }

    private func sampledScenario(_ name: String = "sampledFailure") throws -> CheckRequest<TraceReplayInitialFailure> {
        try #require(TraceReplayInitialFailure.scenarios().first { $0.name == name })
    }

    @Test("a simulation cannot be silently replaced by exhaustive graph search")
    func graphRunnerRejectsSimulation() throws {
        let scenario = try sampledScenario()
        #expect(throws: NativeValidationRunnerError.unavailable("simulation requires sampled validation")) {
            _ = try NativeScenarioRun(scenario, maximumStates: 1)
        }
    }

    @Test("sampled native checking retains a complete initial invariant witness")
    func initialInvariantWitness() throws {
        let scenario = try sampledScenario()
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "sampled-initial", rendered: rendered, maximumStates: 10, to: output)
        #expect(!report.graphComplete)
        #expect(report.properties == ["BelowThree": ValidationVerdict.violated])
        #expect(report.deadlock == nil)
        let data = try Data(contentsOf: output.appendingPathComponent("sampled-traces.jsonl"))
        let first = try #require(data.split(separator: 0x0A).first)
        let trace = try JSONDecoder().decode(Trace.self, from: Data(first))
        #expect(trace.kind == "violation")
        #expect(trace.property == "BelowThree")
        #expect(trace.steps.count == 1)
        #expect(trace.steps.first?.state == ["x": .int(3)])
    }

    @Test("Sampled evidence cannot claim a visited-state comparison")
    func rejectsSearchScopeOnSimulation() throws {
        let scenario = try sampledScenario()
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let caseID = "sampled-scope"
        #expect(throws: NativeValidationRunnerError.unavailable("simulation has no state comparison")) {
            try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered,
                maximumStates: 10, stateComparison: .exact, to: output)
        }
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered,
            maximumStates: 10, to: output)
        #expect(report.search == nil)
        try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: report, in: output)
        let path = output.appendingPathComponent("report.json")
        var forged = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        forged["search"] = ["identity": "fullSnapshot", "comparison": "exact"]
        let tampered = try JSONDecoder().decode(NativeValidationReport.self, from: JSONSerialization.data(withJSONObject: forged))
        #expect(throws: NativeValidationRunnerError.invalidCoverage("sampled native report")) {
            try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: tampered, in: output)
        }
    }

    @Test("sampled evidence retains every requested inconclusive behavior")
    func retainsEverySampledTrace() throws {
        let scenario = try sampledScenario("sampledUnchecked")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "sampled-complete",
            rendered: checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift"), maximumStates: 10, to: output)
        let lines = try Data(contentsOf: output.appendingPathComponent("sampled-traces.jsonl"))
            .split(separator: 0x0A)
        let traces = try lines.map { try JSONDecoder().decode(Trace.self, from: Data($0)) }
        #expect(traces.count == 2)
        #expect(traces.allSatisfy { $0.kind == "inconclusive" })
        #expect(traces.map { $0.steps.map(\.state["x"]) } ==
            Array(repeating: [.int(3), .int(4), .int(5), .int(6)], count: 2))
        #expect(report.initialStates == 2)
        #expect(report.states == 8)
        #expect(report.edges == 6)
    }

    @Test("sampled comparison rejects an illegal or already failing earlier behavior", arguments: [999, 3])
    func rejectsInvalidEarlierSample(initialValue: Int) throws {
        let scenario = try sampledScenario()
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "sampled-earlier", rendered: rendered, maximumStates: 10, to: output)
        try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: "sampled-earlier", report: report, in: output)
        let url = output.appendingPathComponent("sampled-traces.jsonl")
        let original = try Data(contentsOf: url)
        var earlier = try #require(JSONSerialization.jsonObject(with: Data(original.dropLast()))
            as? [String: Any])
        earlier["kind"] = "inconclusive"
        earlier["property"] = ""
        var steps = try #require(earlier["steps"] as? [[String: Any]])
        // The legal start at 3 already violates BelowThree. It cannot end an inconclusive sample.
        steps[0]["state"] = ["x": ["version": 1, "tag": "int", "value": initialValue]]
        earlier["steps"] = steps
        var forged = try JSONSerialization.data(withJSONObject: earlier, options: [.sortedKeys])
        forged.append(0x0A)
        forged.append(original)
        try forged.write(to: url, options: .atomic)
        let retained = NativeValidationReport(schema: report.schema, scenario: report.scenario,
            maximumStates: report.maximumStates, graphComplete: false, search: nil,
            initialStates: 2, states: 2, edges: 0,
            initialEvaluationFailure: nil, properties: report.properties,
            deadlock: report.deadlock, deadlockSelected: report.deadlockSelected)
        #expect(throws: NativeValidationRunnerError.self) {
            try NativeValidationRunner.verifySampledWitness(
                scenario: scenario, caseID: "sampled-earlier", report: retained, in: output)
        }
    }

    @Test("each earlier sampled verdict, label or total can invalidate an unchanged final violation")
    func rejectsIndependentMutationsBeforeTheFinalSample() throws {
        typealias Model = SampledEvidenceMutationModel
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let caseID = "sampled-stream-mutations"
        func scenario(_ rejectedValue: Int) throws -> CheckRequest<Model> {
            .init(caseID, configuration: .init(rejectedValue: rejectedValue), checking: [], expectingViolations: [.Allowed],
                deadlock: nil, checkingMode: .simulation(traces: 12, maximumDepth: 1))
        }
        let allowed = try scenario(3)
        let baseline = root.appendingPathComponent("baseline")
        _ = try NativeValidationRunner.run(scenario: allowed, caseID: caseID,
            rendered: checkedFixture(allowed, in: "SampledEvidenceMutationFixtures.swift"),
            maximumStates: 4, to: baseline)
        let baselineLines = try Data(contentsOf: baseline.appendingPathComponent("sampled-traces.jsonl")).split(separator: 0x0A)
        let baselineChoices = try baselineLines.map { line in
            let sample = try JSONDecoder().decode(Trace.self, from: Data(line))
            try #require(sample.kind == "inconclusive")
            let value = try #require(sample.steps.last?.state["value"])
            guard case .int(let choice) = value else { throw NativeValidationRunnerError.invalidCoverage("expected a grounded choice") }
            return choice
        }
        try #require(baselineChoices.count == 12)
        let first = try #require(baselineChoices.first)
        let later = try #require(baselineChoices.firstIndex { $0 != first })
        let checked = try scenario(baselineChoices[later])
        let evidence = root.appendingPathComponent("evidence")
        let report = try NativeValidationRunner.run(scenario: checked, caseID: caseID,
            rendered: checkedFixture(checked, in: "SampledEvidenceMutationFixtures.swift"),
            maximumStates: 4, to: evidence)
        let stream = evidence.appendingPathComponent("sampled-traces.jsonl")
        let original = try Data(contentsOf: stream)
        let lines = original.split(separator: 0x0A)
        try #require(lines.count == later + 1)
        let earlier = try #require(lines.first)
        let final = try JSONDecoder().decode(Trace.self, from: Data(try #require(lines.last)))
        try #require(final.kind == "violation" && final.property == "Allowed")
        #expect(final.steps.map(\.state["value"]) == [.int(-1), .int(baselineChoices[later])])
        try NativeValidationRunner.verifySampledWitness(scenario: checked, caseID: caseID, report: report, in: evidence)

        let originalEarlier = try #require(JSONSerialization.jsonObject(with: Data(earlier)) as? [String: Any])
        func rejectsEarlier(_ object: [String: Any]) throws {
            var changed = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            changed.append(original.dropFirst(earlier.count))
            #expect(changed.split(separator: 0x0A).last == lines.last)
            try changed.write(to: stream, options: .atomic)
            #expect(throws: NativeValidationRunnerError.invalidCoverage("sampled native trace stream")) {
                try NativeValidationRunner.verifySampledWitness(scenario: checked, caseID: caseID, report: report, in: evidence)
            }
        }
        var verdict = originalEarlier
        verdict["kind"] = "violation"
        try rejectsEarlier(verdict)

        var property = originalEarlier
        property["property"] = "Allowed"
        try rejectsEarlier(property)

        var wrongArgument = originalEarlier
        var steps = try #require(wrongArgument["steps"] as? [[String: Any]])
        try #require(steps.count == 2)
        var action = try #require(steps[1]["action"] as? [String: Any])
        action["arguments"] = [try JSONSerialization.jsonObject(with: JSONEncoder().encode(TLAValue.int((first + 1) % 3)))]
        steps[1]["action"] = action
        wrongArgument["steps"] = steps
        try rejectsEarlier(wrongArgument)

        try original.write(to: stream, options: .atomic)
        let reportData = try JSONEncoder().encode(report)
        guard var totals = try JSONSerialization.jsonObject(with: reportData) as? [String: Any] else {
            throw NativeValidationRunnerError.invalidCoverage("expected a sampled totals object")
        }
        totals["states"] = report.states + 1
        let mismatched = try JSONDecoder().decode(NativeValidationReport.self, from: JSONSerialization.data(withJSONObject: totals))
        #expect(throws: NativeValidationRunnerError.invalidCoverage("sampled native report")) {
            try NativeValidationRunner.verifySampledWitness(scenario: checked, caseID: caseID, report: mismatched, in: evidence)
        }
    }

    @Test("Sampled validation rejects a substituted binding or output order even with the original call and state")
    func physicalStepEvidence() throws {
        let caseID = "ordered-effects"
        let scenario = CheckRequest<SampledOrderedEffects>(caseID, checking: [], expectingViolations: [.BeforeTwo],
            deadlock: nil, checkingMode: .simulation(traces: 1, maximumDepth: 2))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: caseID,
            rendered: checkedFixture(scenario, in: "SampledEvidenceMutationFixtures.swift"),
            maximumStates: 4, to: directory)
        let stream = directory.appendingPathComponent("sampled-traces.jsonl")
        let bytes = try Data(contentsOf: stream)
        let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let steps = try #require(object["steps"] as? [[String: Any]])
        try #require(steps.count == 3)
        // The second action violates on the first successful arm, before the next random draw.
        let final = steps[2]
        #expect(final["slot"] as? Int == 1)
        #expect(final["ordinal"] as? Int == 1)
        let choice = try #require(final["choice"] as? [String: Any])
        let script = try JSONDecoder().decode(RecordedChoice.self, from: JSONSerialization.data(withJSONObject: choice))
        #expect(script == RecordedChoice(taken: [0], sizes: [2], values: [.int(0)]))
        let outputs = try #require(final["outputs"] as? [Any])
        let observed = try JSONDecoder().decode([TLAValue].self, from: JSONSerialization.data(withJSONObject: outputs))
        let expected = try [0, 1].map { digit in
            try TransitionEffectObservation(digit, named: "digit", fields: [.init("value", digit)]).formalValue
        }
        #expect(observed == expected)
        try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: report, in: directory)

        func reject(_ field: String, _ replacement: Any) throws {
            var changed = object
            var altered = steps
            altered[2][field] = replacement
            changed["steps"] = altered
            var data = try JSONSerialization.data(withJSONObject: changed)
            data.append(0x0A)
            try data.write(to: stream)
            #expect(throws: NativeValidationRunnerError.invalidCoverage("sampled native trace stream")) {
                try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: report, in: directory)
            }
        }
        try reject("slot", 2)
        try reject("ordinal", 2)
        let other = RecordedChoice(taken: [1], sizes: [2], values: [.int(1)])
        try reject("choice", JSONSerialization.jsonObject(with: JSONEncoder().encode(other)))
        try reject("outputs", Array(outputs.reversed()))
    }

    @Test("sampled replay allows a failing excluded endpoint and rejects excluded intermediate steps", arguments: [false, true])
    func respectsSampledConstraints(includeBoundary: Bool) throws {
        typealias Model = TraceReplaySampledConstraints
        let caseID = includeBoundary ? "sampled-disallowed-action" : "sampled-excluded-endpoint"
        let scenario = CheckRequest<Model>(caseID, configuration: .init(includeBoundary: includeBoundary),
            checking: [.BelowThree], expectingViolations: [.BelowThree], deadlock: nil,
            checkingMode: .simulation(traces: 2, maximumDepth: 4))
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered, maximumStates: 10, to: output)
        let url = output.appendingPathComponent("sampled-traces.jsonl")
        let evidence = try Data(contentsOf: url).split(separator: 0x0A)
        try #require(evidence.count == 1)
        let original = Data(evidence[0])
        let trace = try JSONDecoder().decode(Trace.self, from: original)
        try #require(trace.kind == "violation" && trace.property == "BelowThree")
        try #require(trace.steps.map(\.state["x"]) == [.int(0), .int(1), .int(2), .int(3)])
        #expect(throws: Never.self) {
            try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: report, in: output)
        }

        var forged = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var steps = try #require(forged["steps"] as? [[String: Any]])
        let start = try #require(try scenario.initialMachines().first)
        if includeBoundary {
            // Replace the first two legal advances with a raw jump to the same admitted state.
            let jump = try #require(try start.successors(for: .jump).first)
            try #require(jump.x == 2)
            try #require(try jump.satisfiesStateConstraint())
            try #require(try !start.satisfiesActionConstraint(to: jump))
            let call = try start.formalCall(for: .jump)
            try #require(call.arguments.isEmpty)
            steps[2]["action"] = ["name": call.name, "arguments": [String]()]
            steps.remove(at: 1)
        } else {
            // The raw next step exists, but the sample must stop at the failure on the excluded boundary.
            var boundary = start
            for _ in 0..<3 { try boundary.send(.advance) }
            try #require(boundary.x == 3)
            try #require(try !boundary.satisfiesStateConstraint())
            try boundary.send(.advance)
            try #require(boundary.x == 4)
            var continued = steps[3]
            continued["state"] = ["x": ["version": 1, "tag": "int", "value": 4]]
            steps.append(continued)
        }
        forged["steps"] = steps
        var bytes = try JSONSerialization.data(withJSONObject: forged, options: [.sortedKeys])
        bytes.append(0x0A)
        try bytes.write(to: url, options: .atomic)
        let retained = NativeValidationReport(schema: report.schema, scenario: report.scenario,
            maximumStates: report.maximumStates, graphComplete: false, search: nil, initialStates: 1, states: steps.count,
            edges: steps.count - 1, initialEvaluationFailure: nil, properties: report.properties,
            deadlock: report.deadlock, deadlockSelected: report.deadlockSelected)
        #expect(throws: NativeValidationRunnerError.self) {
            try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: retained, in: output)
        }
    }

    @Test("sampled verdict parity requires replayable independent TLC evidence")
    func comparesSampledWitnesses() throws {
        let scenario = try sampledScenario()
        let rendered = try checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift")
        let caseID = "sampled-initial"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let native = root.appendingPathComponent("native")
        _ = try NativeValidationRunner.run(
            scenario: scenario, caseID: caseID, rendered: rendered, maximumStates: 10, to: native)
        let oracle = root.appendingPathComponent("oracle")
        let retained = oracle.appendingPathComponent("tlc-graph")
        let logs = retained.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: false)
        let pin = try testReferencePin()
        let arguments = GeneratedTLCOracle.simulationArguments(traces: 2, maximumDepth: 3)
        let report = GeneratedTLCOracleReport(
            schema: "swifttla.generated-tlc-oracle", caseID: caseID,
            scenario: scenario.name, maximumStates: 10, graphComplete: false,
            graphInputSHA256: try GeneratedTLCOracle.inputIdentity(
                bundle: bundle, pin: pin, arguments: arguments, invocation: .propertyCheck),
            initialEvaluationFailure: nil,
            properties: ["BelowThree": .violated], deadlock: nil, deadlockSelected: false)
        try JSONEncoder().encode(report).write(to: oracle.appendingPathComponent("oracle.json"))
        let process: [String: Any] = [
            "caseID": caseID,
            "configuration": bundle.cfg,
            "inputs": bundleInputJSON(bundle),
            "toolPin": [
                "tag": pin.tag, "commit": pin.commit, "jarSHA256": pin.jarSHA256,
                "javaDistribution": pin.javaDistribution, "javaVersion": pin.javaVersion,
                "javaArchiveSHA256": pin.javaArchiveSHA256, "bridgeClass": pin.bridgeClass,
                "bridgeSourceHashes": pin.bridgeSourceHashes,
                "bridgeBinarySHA256": pin.bridgeBinarySHA256
            ],
            "invocation": ["arguments": arguments + ["-config", "configuration", "module"],
                           "exitStatus": 12]
        ]
        try JSONSerialization.data(withJSONObject: process)
            .write(to: retained.appendingPathComponent("tlc-process.json"))
        try Data("Error: Invariant BelowThree is violated by the initial state:\n".utf8)
            .write(to: logs.appendingPathComponent("tlc.stdout.log"))
        let trace = retained.appendingPathComponent("counterexample.json")
        try Data(#"{"vars":["x"],"counterexample":{"state":[[1,{"x":3}]],"action":[]}}"#.utf8)
            .write(to: trace)
        let comparison = try ScenarioEvidenceComparison.compare(
            scenario: scenario, caseID: caseID, native: native, oracle: oracle,
            rendered: rendered, to: root.appendingPathComponent("comparison"))
        #expect(comparison.result == .exact)
        #expect(!comparison.graphCompared)

        try Data(#"{"vars":["x"],"counterexample":{"state":[[1,{"x":4}]],"action":[]}}"#.utf8)
            .write(to: trace)
        #expect(throws: TLCTraceError.self) {
            try ScenarioEvidenceComparison.compare(
                scenario: scenario, caseID: caseID, native: native, oracle: oracle,
                rendered: rendered, to: root.appendingPathComponent("invalid-comparison"))
        }
    }
}
