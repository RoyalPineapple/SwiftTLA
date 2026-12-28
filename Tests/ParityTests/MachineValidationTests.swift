import PortTestScope
import PortRegistry
import UpstreamPorts
import ModelRunSupport
import Testing
import SwiftTLA
@testable import UpstreamParity
import Foundation

@Suite(PublishedPortsScope())
struct MachineValidationTests {
    @Test("a typed view identifies explored states while evidence retains complete representatives")
    func exploresByViewWithoutProjectingStateEvents() throws {
        var states: [Int: Int] = [:]
        var edges: Set<String> = []
        let result = try CheckerRun.run(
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
        let configuration = ConstraintBoundaryCounter.Configuration(safetyLimit: 2)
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
        let result = try CheckerRun.run(initialMachines: starts, maximumStates: 3, checking: checking,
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
        let configuration = ConstraintBoundaryCounter.Configuration(safetyLimit: 2)
        let view = try #require(TLAStateProjection.Token(validating: "View"))
        var evaluated: [Int] = []
        var discovered: [Int] = []
        var failures: [Int] = []
        let (result, _) = try CheckerRun.validate(
            initialMachines: ConstraintBoundaryCounter.Machine.initialMachines(configuration: configuration),
            maximumStates: 3, checking: .init(properties: [.Bounded], checkDeadlock: false),
            stopOnViolation: false, stopOnReachability: false, fairness: [], retaining: false,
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
        let result = try CheckerRun.run(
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
        _ = try CheckerRun.run(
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
        let result = try CheckerRun.run(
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
        let graph = try ReachabilityGraph(
            initialMachines: ReachabilityExportModel.Machine.initialMachines(), maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: false))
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
        let result = try CheckerRun.run(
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
        let result = try CheckerRun.run(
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
        let scenario = try DieHardestChecks.mcDieHardest.request
        #expect(scenario.checkingMode == .decisiveCounterexample)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "die-hardest-0", maximumStates: 100_000, stateComparison: .exact, to: directory)
        #expect(!report.graphComplete)
        #expect(report.search?.identity == .fullSnapshot)
        #expect(report.search?.comparison == .exact)
        #expect(report.properties["NotSolved"] == .violated)
        #expect(report.deadlock?.rawValue == "unavailable")
    }

    @Test("native evidence records a complete generated machine without TLC")
    func writesIndependentEvidence() throws {
        let scenario = RenderlessScenario(base: try ConfiguredCounter.scenarios()[0])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("native.bin")
        let (summary, graph) = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: scenario.initialMachines(),
            caseID: "counter-0", maximumStates: 100,
            stopOnViolation: false, to: output)
        #expect(graph == nil)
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

    #if os(macOS) || os(Linux)
    @Test("Unchecked Swift arithmetic stops the isolated startup before any sibling graph")
    func trappingSibling() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try atTrap { try TrappingSiblingModel.Machine.initialMachines() }
        })
    }
    #endif

    @Test("A checked startup failure discards sibling starts and leaves every check unavailable")
    func stopsOnInitialFault() throws {
        let scenario = try #require(InitialFailureWithSiblingModel.scenarios().first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let rendered = try checkedFixture(scenario, in: "ScenarioValidationFixtures.swift")
        let report = try NativeValidationRunner.run(
            scenario: scenario, caseID: "initial-sibling", rendered: rendered, maximumStates: 2, to: root)
        #expect(!report.graphComplete)
        #expect(report.initialStates == 0 && report.states == 0 && report.edges == 0)
        #expect(report.initialEvaluationFailure == .violated)
        #expect(report.deadlock == .unavailable)
        #expect(report.properties == ["definedQuotient": .unavailable])
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("machine.bin.gz").path))
        let fault = try #require(report.initialFault)
        #expect(fault.site == 1 && fault.kind == "divisionByZero" && fault.operands == [0])
        #expect(fault.before.count == 1)
        #expect(fault.before.first?.name == "divisor" && fault.before.first?.value == .int(0))
        let selected = try InitialFailureWithSiblingModel.Machine.makeMachine(.init(divisor: 1, quotient: 1))
        #expect(selected.state.quotient == 1)
    }

    @Test("Startup parity uses the source-bound TLC event without any graph")
    func comparesInitialEvidence() throws {
        let scenario = try #require(InitialFailureWithSiblingModel.scenarios().first)
        let caseID = "initial-sibling"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let native = root.appendingPathComponent("native")
        let rendered = try checkedFixture(scenario, in: "ScenarioValidationFixtures.swift")
        _ = try NativeValidationRunner.run(scenario: scenario, caseID: caseID, rendered: rendered,
            maximumStates: 2, to: native)
        let bundle = try #require(try rendered.initialEvaluationFailureBundle(capturingRecord: true))
        #expect(bundle.root.tla.contains("PrintT(__SwiftTLAInitialFailureEvents)"))
        let pin = try testReferencePin()
        let flags = ["-workers", "1", "-fp", "1"]
        let identity = try GeneratedTLCOracle.inputIdentity(bundle: bundle, pin: pin, arguments: flags,
            invocation: .propertyCheck, captureEvaluations: true)
        let oracle = root.appendingPathComponent("oracle")
        let failure = oracle.appendingPathComponent("tlc-initial-failure")
        let logs = failure.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let process = failure.appendingPathComponent("tlc-process.json")
        let transcript = failure.appendingPathComponent("tlc-evaluation.bin")
        let module = bundle.root.name
        let arguments = ["-Dswifttla.tlc.evaluation.path=/work/evaluations.bin",
                         "org.swifttla.conformance.TLCEvaluationOutput", "-dumpTrace", "json", "/work/counterexample.json"]
            + flags + ["-config", module + ".cfg", module + ".tla"]
        let receipt: [String: Any] = [
            "caseID": caseID, "configuration": bundle.cfg, "inputs": bundleInputJSON(bundle),
            "toolPin": pinJSON(pin), "invocation": ["exitStatus": 10, "arguments": arguments]
        ]
        let stdout = logs.appendingPathComponent("tlc.stdout.log")
        try Data("Error: Assumption line 3 of module \(module) is false.\n".utf8).write(to: stdout)
        func compare(_ label: String) throws -> ValidationEvidenceComparisonReport {
            try ScenarioEvidenceComparison.compare(scenario: scenario, caseID: caseID,
                native: native, oracle: oracle, rendered: rendered, to: root.appendingPathComponent(label))
        }
        func writeOracle() throws {
            let reference = GeneratedTLCOracleReport(
                startupCapture: try .init(in: failure),
                schema: "swifttla.generated-tlc-oracle", caseID: caseID,
                scenario: scenario.name, maximumStates: 2, graphComplete: false,
                graphInputSHA256: identity, initialEvaluationFailure: .violated,
                properties: ["definedQuotient": .unavailable], deadlock: .unavailable, deadlockSelected: true)
            try JSONEncoder().encode(reference).write(to: oracle.appendingPathComponent("oracle.json"))
        }
        // Fixture for the existing framed TLC print reader. This unit exercises the receipt
        // validator; only a pinned TLC execution can establish what the emitted probe prints.
        func payload(_ text: String) -> Data {
            var bytes = Data("STLAOUT1".utf8) + Data([1, 1])
            var length = UInt32(text.utf8.count).bigEndian
            withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
            bytes.append(contentsOf: text.utf8)
            bytes.append(contentsOf: [2, 0, 0, 0, 0, 0, 0, 0, 1])
            return bytes
        }
        let event = #"{[site |-> 1, kind |-> "divisionByZero", operands |-> <<0>>, before |-> <<[name |-> "divisor", value |-> 0]>>]}"#
        try payload(event).write(to: transcript)
        try JSONSerialization.data(withJSONObject: receipt).write(to: process)
        try writeOracle()
        let matched = try compare("matched")
        #expect(matched.result == .exact)
        #expect(!matched.graphCompared)
        #expect(matched.initialEvaluationFailure == .violated)
        #expect(matched.deadlock == .unavailable)
        #expect(matched.properties == ["definedQuotient": .unavailable])
        #expect(!FileManager.default.fileExists(atPath: oracle.appendingPathComponent("tlc-graph").path))

        let nativeURL = native.appendingPathComponent("report.json")
        let bytes = try Data(contentsOf: nativeURL)
        var staleNative = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        staleNative["startupInput"] = "unrelated-model"
        try JSONSerialization.data(withJSONObject: staleNative).write(to: nativeURL)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("unbound initial evaluation evidence")) {
            try compare("other-configuration")
        }
        try bytes.write(to: nativeURL)
        for (index, change) in [("site |-> 1", "site |-> 0"), ("divisionByZero", "emptySequence"),
                                ("<<0>>", "<<1>>"), ("value |-> 0", "value |-> 1")].enumerated() {
            try payload(event.replacingOccurrences(of: change.0, with: change.1)).write(to: transcript)
            try writeOracle()
            #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("initial failure record does not match TLC")) {
                try compare("wrong-\(index)")
            }
        }
        try payload(event).write(to: transcript)
        try writeOracle()
        try payload(event + " ").write(to: transcript)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("stale initial failure capture")) {
            try compare("stale-log")
        }
        var stale = receipt
        stale["inputs"] = [["file": "stale.tla", "sha256": "stale"]]
        try JSONSerialization.data(withJSONObject: stale).write(to: process)
        try writeOracle()
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("initial failure TLC input or outcome")) {
            try compare("stale")
        }
        try JSONSerialization.data(withJSONObject: receipt).write(to: process)
        try Data("Error: Assumption line 3 of module Base is false.\n".utf8).write(to: stdout)
        try writeOracle()
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("initial failure TLC input or outcome")) {
            try compare("unrelated")
        }
        try FileManager.default.removeItem(at: process)
        #expect(throws: ValidationEvidenceComparisonError.invalidEvidence("missing initial failure TLC check")) {
            try compare("missing")
        }
    }

    @Test("generated assertions and reachability retain all selected scenario outcomes")
    func validatesConfiguredCounter() throws {
        let scenario = try ConfiguredCounter.scenarios()[0]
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
        let scenario = try #require(TraceReplayCounter.scenarios().first)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try NativeValidationRunner.run(scenario: scenario, caseID: "limited-counter",
            rendered: checkedFixture(scenario, in: "DecisiveScenarioFixtures.swift"),
                maximumStates: 1, to: directory)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("report.json").path))
    }

    @Test("an invariant violation retains the complete graph and every selected verdict")
    func retainsCompleteEvidenceAfterInvariantViolation() throws {
        let scenario = ConstantStateClaims.scenarios()[0]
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

        let changed = CheckRequest<ConstantStateClaims.Machine>(
            scenario.name, label: scenario.displayName, configuration: scenario.configuration,
            checking: scenario.checking.properties, expectingViolations: [.absentWitness],
            deadlock: scenario.deadlockExpectation, checkingMode: scenario.checkingMode, behavior: scenario.behavior)
        let changedReport = try NativeValidationRunner.run(
            scenario: changed, caseID: "constant-state-claims-0", maximumStates: 10,
            to: changedDirectory)
        #expect(changedReport.properties == report.properties)
        #expect(changedReport.graphComplete == report.graphComplete)
        #expect(FileManager.default.fileExists(atPath: changedDirectory.appendingPathComponent("report.json").path))
    }

    @Test("retaining temporal results delivers each state and edge to the evidence observer once")
    func observesRetainedRows() throws {
        let scenario = SelectedChecksModel.scenarios()[0]
        let initial = try scenario.initialMachines()
        let first = try #require(initial.first)
        var states: [Int] = []
        var edges: [String] = []
        let fairness = try scenario.fairnessConditions(on: first)
        let (summary, graph) = try scenario.runValidation(
            initialMachines: initial, maximumStates: 2, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false, fairness: fairness,
            fairnessFailure: nil, retaining: true
        ) { observation in
            switch observation.event {
            case .state(let id, _, let initial, _, _):
                #expect(initial)
                #expect(observation.checkingLevel == 1)
                states.append(id)
            case .edge(let source, _, let target):
                edges.append("\(source)->\(target)")
            default: break
            }
        }
        #expect(states == [0, 1])
        #expect(edges == ["0->1"])
        #expect(summary.states == states.count)
        #expect(summary.edges == edges.count)
        #expect(summary.reachedProperties == [.Reached])
        #expect(summary.violatedInvariants == [.InitiallyZero])
        let retained = try #require(graph).project(machine: first, starts: initial, checking: scenario.checking,
            behavior: scenario.behavior, fairness: fairness, summary: summary)
        #expect(retained.temporalResults[.StaysZero]?.status == .violated)
    }

    @Test("selected temporal and refinement checks use the generated-machine graph")
    func checksGraphProperties() throws {
        let temporal = SelectedChecksModel.scenarios()[0]
        let refinement = try RefinementScenarioCounter.scenarios()[1]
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
        let measured = try NativeValidationRunner.check(scenario: temporal, maximumStates: 10)
        #expect(temporalReport.states == 2)
        #expect(temporalReport.edges == 1)
        #expect(measured.report.states == temporalReport.states)
        #expect(measured.report.edges == temporalReport.edges)
        #expect(measured.report.properties == temporalReport.properties)
        #expect(temporalReport.properties["StaysZero"] == .violated)
        let measuredRefinement = try NativeValidationRunner.check(scenario: refinement, maximumStates: 10)
        #expect(measuredRefinement.report.properties == refinementReport.properties)
        #expect(refinementReport.properties["UnitSteps"] == .violated)
    }

    @Test("unsupported selected checks fail instead of receiving an unchecked pass")
    func rejectsUnsupportedChecks() throws {
        let scenario = SelectedChecksModel.scenarios()[0]
        #expect(throws: ExplorationError.unsupportedValidationProperty("StaysZero")) {
            try CheckerRun.run(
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

struct IncompleteCounterScenario: ModelValidationScenario {
    typealias Machine = ConfiguredCounter.Machine
    typealias Property = ConfiguredCounter.Machine.Property
    let original: CheckRequest<ConfiguredCounter.Machine>
    static var modelDeclarationName: String { CheckRequest<ConfiguredCounter.Machine>.modelDeclarationName }
    var compilationIdentity: String { original.compilationIdentity }
    var name: String { original.name }
    var displayName: String { original.displayName }
    var checking: ModelChecks<Property> { original.checking }
    var behavior: ModelBehavior { original.behavior }
    var expectations: [Property: ValidationExpectation] { [:] }
    var deadlockExpectation: ValidationExpectation? { original.deadlockExpectation }
    func initialMachines() throws -> [Machine] { try original.initialMachines() }
    func externalRunParameters() throws -> TLAStateProjection? { try original.externalRunParameters() }
    var formalPropertyNames: [Property: String] { original.formalPropertyNames }
}
