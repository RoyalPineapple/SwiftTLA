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

    private func sampledScenario(_ name: String = "sampledFailure") throws -> TraceReplayInitialFailure.Machine.ValidationScenario {
        try #require(TraceReplayInitialFailure.Machine.validationScenarios().first { $0.name == name })
    }

    @Test("sampled native checking retains a complete initial invariant witness")
    func initialInvariantWitness() throws {
        let scenario = try sampledScenario()
        let rendered = try compiledFixture(TraceReplayInitialFailure.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario)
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

    @Test("sampled evidence retains every requested inconclusive behavior")
    func retainsEverySampledTrace() throws {
        let scenario = try sampledScenario("sampledUnchecked")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "sampled-complete", rendered: compiledFixture(TraceReplayInitialFailure.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario), maximumStates: 10, to: output)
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
        let rendered = try compiledFixture(TraceReplayInitialFailure.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario)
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
            maximumStates: report.maximumStates, graphComplete: false,
            initialStates: 2, states: 2, edges: 0,
            initialEvaluationFailure: nil, properties: report.properties,
            deadlock: report.deadlock, deadlockSelected: report.deadlockSelected,
            postconditionName: report.postconditionName, postcondition: report.postcondition)
        #expect(throws: NativeValidationRunnerError.self) {
            try NativeValidationRunner.verifySampledWitness(
                scenario: scenario, caseID: "sampled-earlier", report: retained, in: output)
        }
    }

    @Test("sampled replay allows a failing excluded endpoint and rejects excluded intermediate steps", arguments: [false, true])
    func respectsSampledConstraints(includeBoundary: Bool) throws {
        typealias Model = TraceReplaySampledConstraints
        let caseID = includeBoundary ? "sampled-disallowed-action" : "sampled-excluded-endpoint"
        let scenario = Model.Machine.ValidationScenario.run(caseID, configuration: .init(includeBoundary: includeBoundary),
            checking: [.BelowThree], expectingViolations: [.BelowThree], deadlock: nil,
            checkingMode: .simulation(traces: 2, maximumDepth: 4))
        let rendered = try compiledFixture(Model.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario)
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
            var context = CheckingContext(registers: try start.initialCheckingRegisters())
            try context.advanceLevel()
            let jump = try #require(try start.successors(for: .jump, checking: &context).first)
            try #require(jump.state.x == 2)
            try #require(try jump.satisfiesStateConstraint())
            try #require(try !start.satisfiesActionConstraint(to: jump, checking: &context))
            let call = try start.formalCall(for: .jump)
            try #require(call.arguments.isEmpty)
            steps[2]["action"] = ["name": call.name, "arguments": [String]()]
            steps.remove(at: 1)
        } else {
            // The raw next step exists, but the sample must stop at the failure on the excluded boundary.
            var boundary = start
            for _ in 0..<3 { try boundary.send(.advance) }
            try #require(boundary.state.x == 3)
            try #require(try !boundary.satisfiesStateConstraint())
            try boundary.send(.advance)
            try #require(boundary.state.x == 4)
            var continued = steps[3]
            continued["state"] = ["x": ["version": 1, "tag": "int", "value": 4]]
            steps.append(continued)
        }
        forged["steps"] = steps
        var bytes = try JSONSerialization.data(withJSONObject: forged, options: [.sortedKeys])
        bytes.append(0x0A)
        try bytes.write(to: url, options: .atomic)
        let retained = NativeValidationReport(schema: report.schema, scenario: report.scenario,
            maximumStates: report.maximumStates, graphComplete: false, initialStates: 1, states: steps.count,
            edges: steps.count - 1, initialEvaluationFailure: nil, properties: report.properties,
            deadlock: report.deadlock, deadlockSelected: report.deadlockSelected,
            postconditionName: report.postconditionName, postcondition: report.postcondition)
        #expect(throws: NativeValidationRunnerError.self) {
            try NativeValidationRunner.verifySampledWitness(scenario: scenario, caseID: caseID, report: retained, in: output)
        }
    }

    @Test("sampled verdict parity requires replayable independent TLC evidence")
    func comparesSampledWitnesses() throws {
        let scenario = try sampledScenario()
        let rendered = try compiledFixture(TraceReplayInitialFailure.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario)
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
            properties: ["BelowThree": .violated], deadlock: nil, deadlockSelected: false,
            postconditionName: nil, postcondition: nil)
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
        #expect(comparison.result == "exact")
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
