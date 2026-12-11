import PortTestScope
import UpstreamPorts
import Testing
import SwiftTLA
@testable import UpstreamParity
import Foundation

@Suite(PublishedPortsScope())
struct MachineValidationTests {
    @Test("a model-owned postcondition reports the result after complete native exploration")
    func reportsPostconditionOutcome() throws {
        for (name, expected) in [("levelView", ValidationVerdict.satisfied),
                                 ("rejectedView", .violated)] {
            let scenario = try #require(ReachabilityExportModel.Machine.validationScenarios().first { $0.name == name })
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let rendered = try compiledFixture(ReachabilityExportModel.self, in: "NativeGraphExportFixtures.swift").render(validation: scenario)
            let report = try NativeValidationRunner.run(scenario: scenario, caseID: name, rendered: rendered,
                maximumStates: 4, to: directory)
            #expect(report.graphComplete)
            #expect(report.postcondition == expected)
            #expect(report.postcondition?.satisfies(try #require(scenario.postconditionExpectation)) == true)
        }
    }

    @Test("a typed view identifies explored states while evidence retains complete representatives")
    func exploresByViewWithoutProjectingStateEvents() throws {
        // The state type's conformances come from a macro. Swift 6.4 does not expand it when the first
        // request for them comes from inside the generic call below and the model is in another file:
        // the machine then fails to conform. Asking for a conformance here first avoids that.
        let stateConformance: any Hashable.Type = ReachabilityExportModel.State.self
        _ = stateConformance
        var states: [Int: Int] = [:]
        var edges: Set<String> = []
        let result = try MachineValidator.run(
            initialMachines: ReachabilityExportModel.Machine.initialMachines(), maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            identity: { $0.state.value % 2 }
        ) { event in
            switch event {
            case .state(let id, let snapshot, _, _, _): states[id] = snapshot.state.value
            case .edge(let source, _, let target): edges.insert("\(source)->\(target)")
            default: break
            }
        }
        if case .exhausted = result.completion {} else { Issue.record("Expected completed view exploration") }
        #expect(result.states == 2)
        #expect(result.edges == 2)
        #expect(states == [0: 0, 1: 1])
        #expect(edges == ["0->1", "1->0"])
    }

    @Test("a view collision cannot admit a constrained-out successor or hide its invariant failure")
    func checksExcludedSuccessorsBeforeViewLookup() throws {
        let configuration = try ConstraintBoundaryCounter.Configuration(safetyLimit: 2)
        var edges: Set<String> = []
        var failures: [Int] = []
        let starts = try ConstraintBoundaryCounter.Machine.initialMachines(configuration: configuration)
        let checking = ModelChecks<ConstraintBoundaryCounter.Machine.Property>(
            properties: [.Bounded], checkDeadlock: false)
        func identity(_ machine: ConstraintBoundaryCounter.Machine) -> Int { machine.state.count % 2 }
        func emit(_ event: MachineValidationEvent<ConstraintBoundaryCounter.Machine>) {
            switch event {
            case .edge(let source, _, let target): edges.insert("\(source)->\(target)")
            case .invariantFailure(_, let snapshot, _, _): failures.append(snapshot.state.count)
            default: break
            }
        }
        let result = try MachineValidator.run(initialMachines: starts, maximumStates: 3, checking: checking,
            stopOnViolation: false, identity: identity, emit: emit)
        if case .exhausted = result.completion {} else { Issue.record("Expected completed view exploration") }
        #expect(result.states == 2)
        #expect(result.edges == 1)
        #expect(edges == ["0->1"])
        #expect(result.violatedInvariants == Set([ConstraintBoundaryCounter.Machine.Property.Bounded]))
        #expect(failures == [2])
    }

    @Test("capture carries the discovered identity and the concrete level of an excluded failure")
    func capturesIdentityAndFailureAtTheirActualLevels() throws {
        let configuration = try ConstraintBoundaryCounter.Configuration(safetyLimit: 2)
        let view = try #require(TLAStateProjection.Token(validating: "View"))
        var evaluated: [Int] = []
        var discovered: [Int] = []
        var failures: [Int] = []
        let result = try MachineValidator.capture(
            initialMachines: ConstraintBoundaryCounter.Machine.initialMachines(configuration: configuration),
            maximumStates: 3, checking: .init(properties: [.Bounded], checkDeadlock: false),
            stopOnViolation: false, stopOnReachability: false, fairness: [],
            identity: { machine, _ in
                evaluated.append(machine.state.count)
                return machine.state.count % 2
            }, project: { value in .evaluated(EvaluatedIntegerView(value: value)) }
        ) { observation in
            switch observation.event {
            case .state(_, let snapshot, _, _, _):
                guard case .evaluated(let key) = observation.identity else {
                    Issue.record("A discovery must carry its evaluated VIEW")
                    return
                }
                var projected = _NativeProjectionCollector()
                try projected.field(view, key) { key, sink in try key._visitFormalValue(into: &sink) }
                #expect(try projected.projection().value(for: view) == .int(snapshot.state.count % 2))
                discovered.append(try #require(observation.checkingLevel))
            case .invariantFailure(_, let snapshot, let predecessor, let action):
                #expect(observation.identity == nil)
                #expect(predecessor == 1 && action == .advance)
                #expect(observation.checkingLevel == 3)
                failures.append(snapshot.state.count)
            default: break
            }
        }
        #expect(evaluated == [0, 1])
        #expect(discovered == [1, 2])
        #expect(failures == [2])
        #expect(result.states == 2 && result.edges == 1)
    }

    @Test("a view merges admitted initial states but still checks an excluded initial state")
    func checksInitialConstraintBeforeViewLookup() throws {
        var initialValues: [Int] = []
        var failures: [Int] = []
        let result = try MachineValidator.run(
            initialMachines: ConstraintInitialCounter.Machine.initialMachines(), maximumStates: 3,
            checking: .init(properties: [.Bounded], checkDeadlock: false),
            stopOnViolation: false, identity: { _ in 0 }
        ) { event in
            switch event {
            case .state(_, let snapshot, let initial, _, _) where initial:
                initialValues.append(snapshot.state.count)
            case .invariantFailure(_, let snapshot, _, _):
                failures.append(snapshot.state.count)
            default: break
            }
        }
        if case .exhausted = result.completion {} else { Issue.record("Expected completed view exploration") }
        #expect(result.initialStates == 1)
        #expect(result.states == 1)
        #expect(initialValues == [0])
        #expect(result.violatedInvariants == [.Bounded])
        #expect(failures == [2])
    }

    @Test("distinct generated states remain distinct when their snapshot hashes collide")
    func retainsFullStateIdentityAcrossHashCollisions() throws {
        let initial = try ReachabilityExportModel.Machine.initialMachines().map(CollidingReachabilityMachine.init(base:))
        var values: Set<Int> = []
        _ = try MachineValidator.run(
            initialMachines: initial, maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false
        ) { event in
            if case .state(_, let snapshot, _, _, _) = event {
                values.insert(snapshot.base.state.value)
            }
        }
        #expect(values == [0, 1, 2])
    }

    @Test("generated machine validation emits each reachable state and transition")
    func emitsCompleteFiniteBehavior() throws {
        var states: [Int: Int] = [:]
        var initials: Set<Int> = []
        var edges: Set<String> = []
        let initial = try ReachabilityExportModel.Machine.initialMachines()
        let result = try MachineValidator.run(
            initialMachines: initial + initial, maximumStates: 3,
            checking: .init(properties: [.Positive, .BeyondLimit], checkDeadlock: false),
            stopOnViolation: false
        ) { event in
            switch event {
            case .state(let id, let snapshot, let initial, _, _):
                states[id] = snapshot.state.value
                if initial { initials.insert(id) }
            case .edge(let source, _, let target):
                edges.insert("\(source)->\(target)")
            default: break
            }
        }
        if case .exhausted = result.completion {} else { Issue.record("Validation stopped early") }
        #expect(result.initialStates == 1)
        #expect(result.states == 3)
        #expect(result.edges == 2)
        #expect(initials.count == 1)
        #expect(states.values.sorted() == [0, 1, 2])
        #expect(edges == ["0->1", "1->2"])
        #expect(result.reachedProperties == [.Positive])
    }

    @Test("a generated-machine graph retains labeled edges and terminal states")
    func exposesCompleteLabeledGraph() throws {
        let graph = try MachineValidationGraph(
            initialMachines: ReachabilityExportModel.Machine.initialMachines(), maximumStates: 3)
        let transitions = graph.transitions
        #expect(Set(graph.initialStates.map(\.state.value)) == [0])
        #expect(Set(transitions.keys.map(\.state.value)) == [0, 1, 2])
        for value in 0..<2 {
            let edges = try #require(transitions.first { $0.key.state.value == value }?.value)
            #expect(edges.count == 1)
            #expect(edges[0].action == .advance)
            #expect(edges[0].target.state.value == value + 1)
        }
        #expect(transitions.first { $0.key.state.value == 2 }?.value.isEmpty == true)
    }

    @Test("a decisive invariant failure retains the generated successor outside the completed graph")
    func stopsAtGeneratedViolation() throws {
        var failure: (value: Int, predecessor: Int?)?
        let result = try MachineValidator.run(
            initialMachines: FailingExportModel.Machine.initialMachines(), maximumStates: 3,
            checking: .init(properties: [.BelowTwo, .BelowThree], checkDeadlock: false),
            stopOnViolation: true
        ) { event in
            if case .invariantFailure(let property, let snapshot, let predecessor, _) = event,
               property == .BelowTwo {
                failure = (snapshot.state.value, predecessor)
            }
        }
        if case .decisiveViolation = result.completion {} else { Issue.record("Expected an early violation") }
        #expect(result.violatedInvariants == [.BelowTwo])
        #expect(failure?.value == 2)
        #expect(failure?.predecessor != nil)
        #expect(result.states == 2)
        #expect(result.edges == 0)
    }

    @Test("a selected reachability witness stops without claiming a complete graph")
    func stopsAtReachabilityWitness() throws {
        var witnessed: Int?
        let result = try MachineValidator.run(
            initialMachines: ReachabilityExportModel.Machine.initialMachines(), maximumStates: 3,
            checking: .init(properties: [.Positive], checkDeadlock: false),
            stopOnViolation: true, stopOnReachability: true
        ) { event in
            if case .reachability(_, let snapshot, _, _) = event {
                witnessed = snapshot.state.value
            }
        }
        if case .decisiveReachability = result.completion {} else {
            Issue.record("A reachability witness is not exhaustive completion")
        }
        #expect(witnessed == 1)
        #expect(result.reachedProperties == [.Positive])
        #expect(result.states < 3)
    }

    @Test("a decisive generated scenario reports its witness without exhausting an unbounded graph")
    func retainsDecisiveDieHardestResult() throws {
        let scenario = try DieHardestChecks.mcDieHardest
        #expect(scenario.checkingMode == .decisiveCounterexample)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "die-hardest-0", maximumStates: 100_000, to: directory)
        #expect(!report.graphComplete)
        #expect(report.properties["NotSolved"] == .violated)
        #expect(report.deadlock?.rawValue == "unavailable")
    }

    @Test("native evidence records a complete generated machine without TLC")
    func writesIndependentEvidence() throws {
        let scenario = RenderlessScenario(base: try ConfiguredCounter.Machine.validationScenarios()[0])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("native.bin")
        let summary = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(),
            caseID: "counter-0", maximumStates: 100,
            stopOnViolation: false, to: output)
        let evidence = try Data(contentsOf: output)
        let profileURL = output.deletingPathExtension().appendingPathExtension("profile.json")
        let profile = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: profileURL)) as? [String: Any])
        if case .exhausted = summary.completion {} else { Issue.record("Expected complete traversal") }
        #expect(summary.states >= 3)
        #expect(summary.edges >= 2)
        #expect(evidence.starts(with: Data("STLAGRF2".utf8)))
        #expect(evidence.count > 100)
        #expect(profile["schema"] as? String == "swifttla.native-validation-profile.v3")
        #expect(profile["seenHashSeconds"] as? Double != nil)
        #expect(profile["seenProbeSeconds"] as? Double != nil)
        #expect(profile["estimatedTypedProjectionSeconds"] as? Double != nil)
        #expect(profile["estimatedCanonicalEncodingSeconds"] as? Double != nil)
        #expect(profile["stateEvents"] as? Int == summary.states)
        #expect(profile["edgeEvents"] as? Int == summary.edges)
    }

    @Test("generated arithmetic failure retains its exact action and operands in closed native evidence")
    func retainsGeneratedEvaluationFailure() throws {
        let scenario = try #require(RecordedOverflowModel.Machine.validationScenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("native.bin")
        let summary = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(),
            caseID: "recorded-overflow", maximumStates: 2,
            stopOnViolation: false, to: output)
        if case .evaluationFailure(let reason) = summary.completion {
            #expect(reason == .integerOverflow(.addition, operands: [Int.max, 1]))
        } else {
            Issue.record("Expected a typed evaluation failure")
        }
        #expect(summary.states == 1 && summary.edges == 0)

        var reader = try BinaryGraphEvidenceReader(output, checksumFooterLength: 98)
        defer { reader.close() }
        #expect(try reader.bytes(8) == Data("STLAGRF2".utf8))
        #expect(try reader.byte() == 2)
        #expect(try reader.string() == "recorded-overflow")
        #expect(try reader.string().isEmpty)
        var recordedFailure = false
        records: while true {
            let footerOffset = reader.offset
            switch try reader.byte() {
            case 1:
                #expect(try reader.uint32() == 0)
                #expect(try reader.string() == "advance")
                #expect(try reader.string().isEmpty)
            case 2:
                #expect(try reader.uint64() == 0)
                #expect(try reader.byte() == 1)
                #expect(try !reader.bytes(Int(reader.uint32())).isEmpty)
            case 11:
                #expect(try reader.uint64() == 0)
                #expect(try reader.uint32() == 0)
                #expect(try reader.byte() == 9)
                #expect(try reader.string() == "addition")
                #expect(try reader.uint32() == 2)
                #expect(try [Int64(bitPattern: reader.uint64()), Int64(bitPattern: reader.uint64())]
                    == [Int64(Int.max), 1])
                recordedFailure = true
            case 255:
                #expect(try (0..<8).map { _ in try reader.uint64() } == [1, 1, 0, 0, 0, 0, 0, 0])
                #expect(try reader.byte() == 3)
                let checksum = try reader.bytes(32)
                #expect(try reader.isAtEnd())
                #expect(checksum == (try reader.sha256Prefix(endingAt: footerOffset)))
                break records
            default:
                Issue.record("Unexpected binary evidence event")
                break records
            }
        }
        #expect(recordedFailure)
    }

    @Test("native failure evidence cannot be admitted as complete parity")
    func rejectsUnmatchedEvaluationFailure() throws {
        let scenario = try #require(RecordedOverflowModel.Machine.validationScenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: NativeValidationRunnerError.evaluationFailure(
            .integerOverflow(.addition, operands: [Int.max, 1]))) {
            try NativeValidationRunner.run(scenario: scenario, caseID: "recorded-overflow", rendered: compiledFixture(RecordedOverflowModel.self, in: "ScenarioValidationFixtures.swift").render(validation: scenario),
                maximumStates: 2, to: directory)
        }
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("machine.bin.gz").path))
    }

    @Test("native validation retains a valid initial state alongside its evaluation failure")
    func retainsInitialFailureAndValidSibling() throws {
        let scenario = try #require(InitialFailureWithSiblingModel.Machine.validationScenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "initial-sibling", rendered: compiledFixture(InitialFailureWithSiblingModel.self, in: "ScenarioValidationFixtures.swift").render(validation: scenario), maximumStates: 2, to: directory)
        #expect(report.graphComplete)
        #expect(report.initialStates == 1)
        #expect(report.initialEvaluationFailure == .violated)
        #expect(report.deadlock == .satisfied)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("machine.bin.gz").path))
    }

    @Test("initial failure parity rejects an absent or stale TLC check")
    func rejectsUnprovenInitialFailureVerdict() throws {
        let scenario = try #require(InitialFailureWithSiblingModel.Machine.validationScenarios().first)
        let caseID = "initial-sibling"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let native = root.appendingPathComponent("native")
        let rendered = try compiledFixture(InitialFailureWithSiblingModel.self, in: "ScenarioValidationFixtures.swift").render(validation: scenario)
        _ = try NativeValidationRunner.run(
            scenario: scenario, caseID: caseID, rendered: rendered, maximumStates: 2, to: native)
        let oracle = root.appendingPathComponent("oracle")
        let graph = oracle.appendingPathComponent("tlc-graph")
        try FileManager.default.createDirectory(at: graph, withIntermediateDirectories: true)
        let graphBundle = try rendered.tlaBundle(checking: [], checkDeadlock: true)
        let report = GeneratedTLCOracleReport(
            schema: "swifttla.generated-tlc-oracle", caseID: caseID,
            scenario: scenario.name, maximumStates: 2, graphComplete: true,
            graphInputSHA256: "unused-before-receipt-check",
            initialEvaluationFailure: .violated,
            properties: [:], deadlock: .satisfied, deadlockSelected: true,
            postconditionName: nil, postcondition: nil)
        try JSONEncoder().encode(report).write(to: oracle.appendingPathComponent("oracle.json"))
        let graphReceipt: [String: Any] = [
            "caseID": caseID, "configuration": graphBundle.cfg,
            "inputs": bundleInputJSON(graphBundle), "toolPin": ["tag": "test"]
        ]
        try JSONSerialization.data(withJSONObject: graphReceipt)
            .write(to: graph.appendingPathComponent("tlc-process.json"))
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("missing initial failure TLC check")) {
            try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: caseID,
                native: native, oracle: oracle, rendered: rendered,
                to: root.appendingPathComponent("missing"))
        }

        let failure = oracle.appendingPathComponent("tlc-initial-failure")
        try FileManager.default.createDirectory(at: failure, withIntermediateDirectories: false)
        let failureBundle = try #require(try rendered.initialEvaluationFailureBundle())
        let staleReceipt: [String: Any] = [
            "caseID": caseID, "configuration": failureBundle.cfg,
            "inputs": [["file": "stale.tla", "sha256": "stale"]],
            "toolPin": ["tag": "test"],
            "invocation": ["exitStatus": 10, "arguments": ["-workers", "1", "-fp", "1"]]
        ]
        try JSONSerialization.data(withJSONObject: staleReceipt)
            .write(to: failure.appendingPathComponent("tlc-process.json"))
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "initial failure TLC input or outcome")) {
            try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: caseID,
                native: native, oracle: oracle, rendered: rendered,
                to: root.appendingPathComponent("stale"))
        }

        let unrelatedReceipt: [String: Any] = [
            "caseID": caseID, "configuration": failureBundle.cfg,
            "inputs": bundleInputJSON(failureBundle),
            "toolPin": ["tag": "test"],
            "invocation": ["exitStatus": 10, "arguments": ["-workers", "1", "-fp", "1"]]
        ]
        try JSONSerialization.data(withJSONObject: unrelatedReceipt)
            .write(to: failure.appendingPathComponent("tlc-process.json"))
        let logs = failure.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: false)
        try Data("Error: Assumption line 3 of module Base is false.\n".utf8)
            .write(to: logs.appendingPathComponent("tlc.stdout.log"))
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence(
            "initial failure TLC input or outcome")) {
            try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: caseID,
                native: native, oracle: oracle, rendered: rendered,
                to: root.appendingPathComponent("unrelated"))
        }
    }

    @Test("binary view evidence uses the same checking level as native state identity")
    func recordsCheckerLevelInViewEvidence() throws {
        let scenario = try #require(ReachabilityExportModel.Machine.validationScenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("native.bin")
        var snapshots: [ReachabilityExportModel.Machine.Snapshot] = []
        let summary = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(),
            caseID: "level-view", maximumStates: 4, stopOnViolation: false, to: output
        ) { event in
            if case .state(_, let snapshot, _, _, _) = event { snapshots.append(snapshot) }
        }
        #expect(summary.states == 3)
        #expect(summary.edges == 2)
        #expect(summary.maximumLevel == 3)
        #expect(try scenario.postconditionSatisfied(after: summary) == true)
        let rendered = try compiledFixture(ReachabilityExportModel.self, in: "NativeGraphExportFixtures.swift").render(validation: scenario).tlaBundle
        #expect(rendered.cfg.contains("POSTCONDITION TraceAccepted"))
        #expect(rendered.tla.contains("TraceAccepted =="))
        #expect(rendered.tla.contains("TLCGet(\"stats\").diameter"))

        var reader = try BinaryGraphEvidenceReader(output)
        defer { reader.close() }
        #expect(try reader.bytes(8) == Data("STLAGRF2".utf8))
        #expect(try reader.byte() == 2)
        #expect(try reader.string() == "level-view")
        #expect(try reader.string().isEmpty)
        var keys: [Data] = []
        while keys.count < summary.states {
            switch try reader.byte() {
            case 1:
                _ = try reader.uint32()
                _ = try reader.string()
                _ = try reader.string()
            case 2:
                #expect(try reader.uint64() == UInt64(keys.count))
                _ = try reader.byte()
                keys.append(try reader.bytes(Int(reader.uint32())))
            case 3:
                _ = try reader.uint64()
                _ = try reader.uint32()
                _ = try reader.uint64()
            case 9:
                _ = try reader.uint64()
                _ = try reader.bytes(Int(reader.uint32()))
            default:
                Issue.record("Unexpected record before the complete view state set")
                return
            }
        }
        let machine = try #require(scenario.initialMachines().first)
        guard snapshots.count == keys.count else {
            Issue.record("Every retained view state needs one generated-machine snapshot")
            return
        }
        for (offset, snapshot) in snapshots.enumerated() {
            let projection = try scenario.formalIdentityProjection(of: snapshot, using: machine,
                atLevel: offset + 1)
            #expect(try keys[offset] == CanonicalBinaryState.encode(projection, viewed: true))
        }
    }

    @Test("generated assertions and reachability retain all selected scenario outcomes")
    func validatesConfiguredCounter() throws {
        let scenario = try ConfiguredCounter.Machine.validationScenarios()[0]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: "counter-0",
            maximumStates: 100, to: directory)
        var evidence = try BinaryGraphEvidenceReader(directory.appendingPathComponent("machine.bin.gz"))
        #expect(try evidence.bytes(8) == Data("STLAGRF2".utf8))
        #expect(try evidence.byte() == 2)
        #expect(try evidence.string() == "counter-0")
        evidence.close()
        #expect(report.properties["__pcal_assert_0"] == .satisfied)
        #expect(report.properties["AtLimit"] == .reached)
        #expect(report.deadlock == .satisfied)
        #expect(report.graphComplete)
    }

    @Test("a state limit cannot satisfy an expected invariant violation")
    func rejectsLimitedExpectedFailure() throws {
        let scenario = try #require(TraceReplayCounter.Machine.validationScenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try NativeValidationRunner.run(scenario: scenario, caseID: "limited-counter", rendered: compiledFixture(TraceReplayCounter.self, in: "DecisiveScenarioFixtures.swift").render(validation: scenario),
                maximumStates: 1, to: directory)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("report.json").path))
    }

    @Test("an invariant violation retains the complete graph and every selected verdict")
    func retainsCompleteEvidenceAfterInvariantViolation() throws {
        let scenario = try ConstantStateClaims.Machine.validationScenarios()[0]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let changedDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: changedDirectory)
        }
        let report = try NativeValidationRunner.run(scenario: scenario, caseID: "constant-state-claims-0",
            maximumStates: 10, to: directory)
        #expect(report.graphComplete)
        #expect(report.initialStates == 1)
        #expect(report.states == 1)
        #expect(report.edges == 1)
        #expect(report.properties["falseInvariant"] == .violated)
        #expect(report.properties["trueInvariant"] == .satisfied)
        #expect(report.properties["initialWitness"] == .reached)
        #expect(report.properties["absentWitness"] == .unreachable)
        #expect(report.deadlockSelected)
        #expect(report.deadlock == .satisfied)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("report.json").path))

        var expectations = scenario.expectations
        expectations[.falseInvariant] = .satisfied
        let changed = ConstantStateClaims.Machine.ValidationScenario(
            name: scenario.name, displayName: scenario.displayName, configuration: scenario.configuration,
            interactions: scenario.interactions, checking: scenario.checking, checkingMode: scenario.checkingMode, behavior: scenario.behavior,
            selectedSymmetry: scenario.selectedSymmetry,
            selectedFairnessProfile: scenario.selectedFairnessProfile,
            selectedFairnessProfileName: scenario.selectedFairnessProfileName,
            selectedView: scenario.selectedView,
            selectedPostcondition: scenario.selectedPostcondition,
            postconditionName: scenario.postconditionName,
            postconditionExpectation: scenario.postconditionExpectation,
            expectations: expectations, deadlockExpectation: scenario.deadlockExpectation)
        let changedReport = try NativeValidationRunner.run(
            scenario: changed, caseID: "constant-state-claims-0", maximumStates: 10,
            to: changedDirectory)
        #expect(changedReport.properties == report.properties)
        #expect(changedReport.graphComplete == report.graphComplete)
        #expect(FileManager.default.fileExists(atPath: changedDirectory.appendingPathComponent("report.json").path))
    }

    @Test("selected temporal and refinement checks use the generated-machine graph")
    func checksGraphProperties() throws {
        let temporal = try SelectedChecksModel.Machine.validationScenarios()[0]
        let refinement = try RefinementScenarioCounter.Machine.validationScenarios()[1]
        let temporalDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let refinementDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: temporalDirectory)
            try? FileManager.default.removeItem(at: refinementDirectory)
        }
        let temporalReport = try NativeValidationRunner.run(
            scenario: temporal, caseID: "selected-checks-0", maximumStates: 10, to: temporalDirectory)
        let refinementReport = try NativeValidationRunner.run(
            scenario: refinement, caseID: "refinement-counter-1", maximumStates: 10,
            to: refinementDirectory)
        #expect(temporalReport.properties["StaysZero"] == .violated)
        #expect(refinementReport.properties["UnitSteps"] == .violated)
    }

    @Test("unsupported selected checks fail instead of receiving an unchecked pass")
    func rejectsUnsupportedChecks() throws {
        let scenario = try SelectedChecksModel.Machine.validationScenarios()[0]
        #expect(throws: ExplorationError.unsupportedValidationProperty("StaysZero")) {
            try MachineValidator.run(
                initialMachines: scenario.initialMachines(), maximumStates: 10,
                checking: scenario.checking, stopOnViolation: true
            ) { _ in }
        }
    }
}

private struct RenderlessScenario<Base: ModelValidationScenario>: ModelValidationScenario {
    typealias Machine = Base.Machine
    typealias Property = Base.Property
    let base: Base
    var compilationIdentity: String { base.compilationIdentity }
    var name: String { base.name }
    var displayName: String { base.displayName }
    var checking: ModelChecks<Property> { base.checking }
    var behavior: ModelBehavior { base.behavior }
    var expectations: [Property: ValidationExpectation] { base.expectations }
    var deadlockExpectation: ValidationExpectation? { base.deadlockExpectation }
    var formalPropertyNames: [Property: String] { base.formalPropertyNames }
    func initialMachines() throws -> [Machine] { try base.initialMachines() }
}
