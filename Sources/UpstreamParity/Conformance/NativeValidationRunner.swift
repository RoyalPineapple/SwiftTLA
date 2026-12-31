import Dispatch
import Foundation
import SwiftTLA

package enum ValidationVerdict: String, Codable, Sendable {
    case satisfied
    case violated
    case reached
    case unreachable
    case unavailable
    case vacuous

    package func satisfies(_ expected: ValidationExpectation) -> Bool {
        switch (expected, self) {
        case (.satisfied, .satisfied), (.satisfied, .reached),
             (.violated, .violated), (.violated, .unreachable): true
        default: false
        }
    }
}

/// The visited-state identity and comparison actually used by a recorded graph search.
package struct NativeValidationSearch: Codable, Equatable, Sendable {
    package let identity: NativeSearchIdentity
    package let comparison: NativeStateComparison

    package static func expected<Scenario: ModelValidationScenario>(
        for scenario: Scenario, stateComparison: NativeStateComparison?
    ) -> Self {
        .init(identity: scenario.usesView ? .view : .fullSnapshot,
            // A scenario's VIEW is read by the generated machine's own code, like its full snapshot.
            comparison: .effective(generatedIdentity: Scenario.Machine.self is any GeneratedModelMachine.Type,
                requested: stateComparison ?? scenario.checking.stateComparison))
    }
}

/// Native evidence in the vocabulary of Translator.initialEvent. Operands and
/// binding names are part of the proof. A textual Swift description is insufficient.
package struct InitialFaultRecord: Codable, Sendable, Equatable {
    struct Binding: Codable, Sendable, Equatable {
        let name: String
        let value: TLAValue
    }

    let site: Int
    let kind: String
    let operands: [Int]
    let before: [Binding]

    init(_ event: InitialEvaluationFailure) throws {
        guard case .initializer(let ordinal) = event.site else {
            throw NativeValidationRunnerError.unavailable("initial failure site")
        }
        site = ordinal
        switch event.failure {
        case .integerOverflow(let operation, let values):
            kind = "integerOverflow." + operation.rawValue
            operands = values
        case .divisionByZero: kind = "divisionByZero"; operands = [0]
        case .noSatisfyingChoice: kind = "noSatisfyingChoice"; operands = []
        default: throw NativeValidationRunnerError.unavailable("unmapped initial operation: \(event.failure)")
        }
        before = try event.formalBindingsBeforeFailure().entries.map {
            Binding(name: $0.token.description, value: $0.value)
        }
    }

    func formalEvent() throws -> CanonicalValue {
        .record([
            "site": .integer(site), "kind": .string(kind),
            "operands": .tuple(operands.map(CanonicalValue.integer)),
            "before": .tuple(try before.map {
                .record(["name": .string($0.name), "value": try CanonicalValue($0.value)])
            })
        ])
    }
}

package struct NativeValidationReport: Codable, Sendable {
    package var publicActions: [PublicActionResult]?
    package let schema: String
    package let scenario: String
    package let maximumStates: Int
    /// The graph search exhausted the recorded identity and comparison scope.
    package let graphComplete: Bool
    /// Simulation records a trace stream and has no visited-state comparison.
    package let search: NativeValidationSearch?
    package let initialStates: Int
    package let states: Int
    package let edges: Int
    package let initialEvaluationFailure: ValidationVerdict?
    package let properties: [String: ValidationVerdict]
    package let deadlock: ValidationVerdict?
    package let deadlockSelected: Bool
    /// Fingerprints kept for states a `@Constraint` turned away. Nil when the search kept none.
    package var excludedFingerprints: Int?
    package var initialFault: InitialFaultRecord?
    /// A graphless fault is still specific to this run of this checked declaration and configuration.
    package var startupInput: String?
}

package enum NativeValidationRunnerError: Error, Equatable {
    case invalidCoverage(String)
    case unavailable(String)
    case evaluationFailure(NativeMachineEvaluationError)
}

/// One plain check: the report and the wall time of the search alone.
package struct NativeCheckMeasurement: Sendable {
    package let report: NativeValidationReport
    /// Rendering, initial states and fairness scopes, before the search starts.
    package let preparationNanoseconds: UInt64
    /// The search, measured around the call that explores the machine.
    package let searchNanoseconds: UInt64
}

/// One generated-machine pass records a terminal start fault, a complete graph or a decisive witness.
package enum NativeValidationRunner {
    /// Selected checks, initial states and fairness, shared by the evidence run and the plain check.
    private struct Preparation<Scenario: ModelValidationScenario> {
        let names: [Scenario.Property: String]
        let initialMachines: [Scenario.Machine]
        let initialFailureChecked: Bool
        let invariant: Set<Scenario.Property>
        let reachability: Set<Scenario.Property>
        let refinement: Set<Scenario.Property>
        let decisive: Bool
        let needsGraph: Bool
        let checking: ModelChecks<Scenario.Property>
        let fairness: [MachineFairnessCondition<Scenario.Machine.Identity, Scenario.Machine.Action>]
        let fairnessFailure: (any Error)?
    }

    private static func validatedRendering<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, rendered supplied: (any GraphSpecification)?
    ) throws -> any GraphSpecification {
        let names = scenario.formalPropertyNames
        let rendered = try renderCorpusValidation(scenario, rendered: supplied)
        guard names == Scenario.Machine.formalPropertyNames,
              Set(names.keys) == Set(Scenario.Property.allCases),
              Set(names.values).count == names.count,
              names.values.allSatisfy({
                  $0.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
              }),
              scenario.checking.properties == Set(scenario.expectations.keys),
              (scenario.deadlockExpectation != nil) == scenario.checking.checkDeadlock else {
            throw NativeValidationRunnerError.invalidCoverage(scenario.name)
        }
        return rendered
    }

    private static func prepare<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, rendered: any GraphSpecification, stateComparison: NativeStateComparison?
    ) throws -> Preparation<Scenario> {
        let names = scenario.formalPropertyNames
        if let failure = rendered.projectionStartFailure { throw failure }
        let initial = try scenario.initialMachines()
        let initialFailureCheck = try rendered.initialEvaluationFailureBundle()
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        let invariant = Set(Scenario.Machine.invariantProperties)
        let reachability = Set(Scenario.Machine.reachabilityProperties)
        let refinement = Set(Scenario.Machine.refinementProperties)
        let safety = scenario.checking.properties.intersection(invariant.union(reachability))
        let decisive = scenario.checkingMode == .decisiveCounterexample
        guard !decisive || (safety.count == 1 && scenario.checking.properties == safety) else {
            throw NativeValidationRunnerError.unavailable("decisive mode requires one selected safety check")
        }
        // Binding a quantified domain can run authored code. The collector binds
        // and validates the selected non-safety properties together.
        let needsGraph = safety != scenario.checking.properties
        var checking = ModelChecks(properties: scenario.checking.properties, checkDeadlock: scenario.checking.checkDeadlock,
            globalFreeze: scenario.checking.globalFreeze,
            stateComparison: stateComparison ?? scenario.checking.stateComparison)
        checking.capturesIdentityEvidence = needsGraph || (scenario.usesView && !safety.isDisjoint(with: reachability))
        var fairness: [MachineFairnessCondition<Scenario.Machine.Identity, Scenario.Machine.Action>] = []
        var fairnessFailure: (any Error)?
        if needsGraph && scenario.behavior == .specification {
            do { fairness = try scenario.fairnessConditions(on: first) }
            catch { fairnessFailure = error }
        }
        return .init(names: names, initialMachines: initial,
            initialFailureChecked: initialFailureCheck != nil,
            invariant: invariant, reachability: reachability, refinement: refinement,
            decisive: decisive, needsGraph: needsGraph, checking: checking,
            fairness: fairness, fairnessFailure: fairnessFailure)
    }

    private static func report<Scenario: ModelValidationScenario>(
        scenario: Scenario, preparation: Preparation<Scenario>,
        batch: MachineValidationSummary<Scenario.Property>,
        graph rows: CheckedGraph<Scenario.Machine>?, maximumStates: Int
    ) throws -> NativeValidationReport {
        let names = preparation.names
        let decisive = preparation.decisive
        let rejectedStarts = batch.initialStates == 0 && batch.completion == .decisiveViolation
        switch (scenario.checkingMode, batch.completion) {
        case (.exhaustive, .decisiveViolation) where rejectedStarts: break
        case (.exhaustive, .exhausted),
             (.decisiveCounterexample, .decisiveViolation),
             (.decisiveCounterexample, .decisiveReachability): break
        case (_, .evaluationFailure(let reason)):
            throw NativeValidationRunnerError.evaluationFailure(reason)
        default: throw NativeValidationRunnerError.unavailable("declared checking outcome")
        }
        if decisive, batch.violatedInvariants.isEmpty && batch.reachedProperties.isEmpty {
            throw NativeValidationRunnerError.unavailable("selected decisive safety witness")
        }
        // An observed collision invalidates a claim of graph completeness. A
        // decisive concrete counterexample still stands on its own.
        if !decisive && batch.stateComparison == .fingerprint64 && batch.identityEvidence?.fingerprintCollided == true {
            throw NativeValidationRunnerError.unavailable("distinct snapshots share a fingerprint")
        }
        if preparation.needsGraph && rows == nil {
            throw NativeValidationRunnerError.unavailable("retained validation result")
        }
        let graph: ReachabilityGraph<Scenario.Machine>?
        if rejectedStarts {
            graph = nil
        } else if let rows, let machine = preparation.initialMachines.first {
            graph = try rows.project(machine: machine, starts: preparation.initialMachines, checking: preparation.checking,
                behavior: scenario.behavior, fairness: preparation.fairness,
                fairnessFailure: preparation.fairnessFailure, summary: batch)
        } else {
            guard !preparation.needsGraph else { throw NativeValidationRunnerError.unavailable("initial machine") }
            graph = nil
        }
        var properties: [String: ValidationVerdict] = [:]
        for property in scenario.checking.properties.sorted(by: { names[$0]! < names[$1]! }) {
            let name = names[property]!
            let verdict: ValidationVerdict
            if rejectedStarts {
                if batch.violatedInvariants.contains(property) || rows?.confirmedStarts.contains(property) == true {
                    verdict = .violated
                } else {
                    verdict = batch.reachedProperties.contains(property) ? .reached : .unavailable
                }
            } else if preparation.invariant.contains(property) {
                if batch.violatedInvariants.contains(property) {
                    verdict = .violated
                } else {
                    verdict = batch.dependsOnLevel ? .unavailable : .satisfied
                }
            } else if preparation.reachability.contains(property) {
                if batch.reachedProperties.contains(property) {
                    verdict = .reached
                } else if batch.completion != .exhausted || batch.dependsOnLevel
                    || (scenario.usesView && batch.identityEvidence?.omittedSnapshots != false) {
                    verdict = .unavailable
                } else {
                    verdict = .unreachable
                }
            } else if let analysis = graph?.temporalResults[property] {
                switch analysis.status {
                case .satisfied: verdict = .satisfied
                case .violated: verdict = .violated
                case .vacuous: verdict = .vacuous
                case .unavailable where analysis.reason == .traversalContext || analysis.reason == .fairnessUnavailable:
                    verdict = .unavailable
                case .unavailable: throw NativeValidationRunnerError.unavailable(name)
                }
            } else if preparation.refinement.contains(property), let graph {
                switch graph.refinementVerdict(for: property) {
                case .satisfied: verdict = .satisfied
                case .violated: verdict = .violated
                case .unavailable(.noFairBehavior): verdict = .vacuous
                case .unavailable(.traversalContext), .unavailable(.fairnessUnavailable): verdict = .unavailable
                case .unavailable(.viewOmittedSnapshots), .unavailable(.fingerprintOmittedSnapshots):
                    throw NativeValidationRunnerError.unavailable(name)
                }
            } else {
                throw ExplorationError.unsupportedValidationProperty(name)
            }
            properties[name] = verdict
        }
        let deadlock: ValidationVerdict?
        if scenario.checking.checkDeadlock {
            let completeWithoutContextDependence = batch.completion == .exhausted && !batch.dependsOnLevel
            deadlock = batch.deadlockFound ? .violated : completeWithoutContextDependence ? .satisfied : .unavailable
        } else {
            deadlock = nil
        }
        let interactions = try scenario.checkPublicActions()
        return NativeValidationReport(
            publicActions: interactions.isEmpty ? nil : interactions,
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates,
            graphComplete: batch.completion == .exhausted,
            search: .init(identity: batch.searchIdentity, comparison: batch.stateComparison),
            initialStates: batch.initialStates,
            states: batch.states, edges: batch.edges,
            initialEvaluationFailure: !preparation.initialFailureChecked ? nil
                : .satisfied,
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock,
            excludedFingerprints: batch.rememberedExclusions.fingerprints == 0
                ? nil : batch.rememberedExclusions.fingerprints)
    }

    package static func run<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, rendered supplied: (any GraphSpecification)? = nil, maximumStates: Int,
        stateComparison: NativeStateComparison? = nil, to directory: URL
    ) throws -> NativeValidationReport {
        let rendered = try validatedRendering(scenario, rendered: supplied)
        if case .simulation(let traces, let maximumDepth) = scenario.checkingMode {
            guard stateComparison == nil else {
                throw NativeValidationRunnerError.unavailable("simulation has no state comparison")
            }
            return try runSimulation(scenario: scenario, caseID: caseID,
                maximumStates: maximumStates, traces: traces, maximumDepth: maximumDepth,
                to: directory)
        }
        let preparation: Preparation<Scenario>
        do {
            preparation = try prepare(scenario, rendered: rendered, stateComparison: stateComparison)
        } catch let failure as InitialEvaluationFailure {
            let report = try startupFailure(failure, scenario: scenario, rendered: rendered,
                                            maximumStates: maximumStates, stateComparison: stateComparison)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            return try publish(report, to: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let (batch, graph) = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: preparation.initialMachines, caseID: caseID,
            maximumStates: maximumStates, stopOnViolation: preparation.decisive,
            stopOnReachability: preparation.decisive,
            checking: preparation.checking,
            fairness: preparation.fairness, fairnessFailure: preparation.fairnessFailure,
            retaining: preparation.needsGraph, linked: (rendered as? CheckedGraphSpecification)?.linkedProjection,
            to: directory.appendingPathComponent("machine.bin.gz"))
        let report = try report(scenario: scenario, preparation: preparation, batch: batch,
            graph: graph, maximumStates: maximumStates)
        return try publish(report, to: directory)
    }

    private static func startupFailure<Scenario: ModelValidationScenario>(
        _ failure: InitialEvaluationFailure, scenario: Scenario, rendered: any GraphSpecification,
        maximumStates: Int, stateComparison: NativeStateComparison?
    ) throws -> NativeValidationReport {
        let properties = Dictionary(uniqueKeysWithValues:
            scenario.checking.properties.map { (scenario.formalPropertyNames[$0]!, ValidationVerdict.unavailable) })
        return NativeValidationReport(
            schema: "swifttla.native-validation-report", scenario: scenario.name, maximumStates: maximumStates,
            graphComplete: false, search: .expected(for: scenario, stateComparison: stateComparison),
            initialStates: 0, states: 0, edges: 0, initialEvaluationFailure: .violated,
            properties: properties, deadlock: scenario.checking.checkDeadlock ? .unavailable : nil,
            deadlockSelected: scenario.checking.checkDeadlock, initialFault: try InitialFaultRecord(failure),
            startupInput: try rendered.startupIdentity())
    }

    private static func publish(_ report: NativeValidationReport, to directory: URL) throws -> NativeValidationReport {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(report).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        return report
    }

    /// The exhaustive search `run` performs, through the scenario's public `runValidation`, with no
    /// evidence: no file, no canonical encoding, no identity projection. A graph is retained only when
    /// a selected temporal or refinement check needs one, as in `run`.
    package static func check<Scenario: ModelValidationScenario>(
        scenario: Scenario, rendered supplied: (any GraphSpecification)? = nil, maximumStates: Int,
        stateComparison: NativeStateComparison? = nil
    ) throws -> NativeCheckMeasurement {
        let preparationStartedAt = DispatchTime.now().uptimeNanoseconds
        let rendered = try validatedRendering(scenario, rendered: supplied)
        switch scenario.checkingMode {
        case .exhaustive: break
        case .decisiveCounterexample, .simulation:
            throw NativeValidationRunnerError.unavailable(
                "native check runs exhaustive scenarios only; \(scenario.checkingMode.rawValue) needs native run")
        }
        let preparation: Preparation<Scenario>
        do {
            preparation = try prepare(scenario, rendered: rendered, stateComparison: stateComparison)
        } catch let failure as InitialEvaluationFailure {
            let report = try startupFailure(failure, scenario: scenario, rendered: rendered,
                                            maximumStates: maximumStates, stateComparison: stateComparison)
            return .init(report: report, preparationNanoseconds: DispatchTime.now().uptimeNanoseconds - preparationStartedAt,
                         searchNanoseconds: 0)
        }
        let checking = preparation.checking
        let searchStartedAt = DispatchTime.now().uptimeNanoseconds
        let (batch, graph) = try scenario.runValidation(
            initialMachines: preparation.initialMachines, maximumStates: maximumStates,
            checking: checking,
            stopOnViolation: false, stopOnReachability: false, fairness: preparation.fairness,
            fairnessFailure: preparation.fairnessFailure, retaining: preparation.needsGraph, observe: { _ in })
        let searchFinishedAt = DispatchTime.now().uptimeNanoseconds
        let report = try report(scenario: scenario, preparation: preparation, batch: batch,
            graph: graph, maximumStates: maximumStates)
        return .init(report: report,
            preparationNanoseconds: searchStartedAt - preparationStartedAt,
            searchNanoseconds: searchFinishedAt - searchStartedAt)
    }

    private struct SampledWitness: Codable, Equatable {
        let schema: String
        let caseID: String
        let kind: Kind
        /// The invariant the trace violates, or the claim a temporal violation fails; empty for any other kind.
        let property: String
        let seed: UInt64
        let traces: Int
        let maximumDepth: Int
        let steps: [Step]

        enum Kind: String, Codable {
            case inconclusive, violation, deadlock
            case temporalViolation = "temporal-violation"
        }

        struct Step: Codable, Equatable {
            let action: Action?
            let state: [String: TLAValue]
            let slot: Int?
            let ordinal: Int
            let inside: Int?
            let choice: RecordedChoice?
            let outputs: [TLAValue]
            let reply: TLAValue?
            let events: RecordedTurn.Events?

            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.action == rhs.action && lhs.slot == rhs.slot && lhs.ordinal == rhs.ordinal &&
                    lhs.inside == rhs.inside && lhs.choice == rhs.choice && lhs.outputs == rhs.outputs &&
                    lhs.reply == rhs.reply && lhs.events == rhs.events &&
                    TLARecord(lhs.state.map { .init($0.key, $0.value) }) ==
                    TLARecord(rhs.state.map { .init($0.key, $0.value) })
            }
        }

        struct Action: Codable, Equatable {
            let name: String
            let arguments: [TLAValue]

            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.name.utf8.elementsEqual(rhs.name.utf8) && lhs.arguments == rhs.arguments
            }
        }
    }

    private struct SampleGenerator: RandomNumberGenerator {
        static let seed: UInt64 = 1
        var state = SampleGenerator.seed

        mutating func next() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var value = state
            value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
            value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
            return value ^ (value >> 31)
        }
    }

    private static func runSimulation<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, maximumStates: Int,
        traces: Int, maximumDepth: Int, to directory: URL
    ) throws -> NativeValidationReport {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let tracesURL = directory.appendingPathComponent("sampled-traces.jsonl")
        try Data().write(to: tracesURL, options: .atomic)
        let tracesFile = try FileHandle(forWritingTo: tracesURL)
        defer { try? tracesFile.close() }
        let report = try sample(scenario: scenario, caseID: caseID, maximumStates: maximumStates,
            traces: traces, maximumDepth: maximumDepth) { witness in
            try tracesFile.write(contentsOf: encoder.encode(witness))
            try tracesFile.write(contentsOf: Data([0x0A]))
        }
        try tracesFile.synchronize()
        try encoder.encode(report).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        return report
    }

    private static func sample<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, maximumStates: Int, traces: Int, maximumDepth: Int,
        onTrace: @escaping (SampledWitness) throws -> Void
    ) throws -> NativeValidationReport {
        var generator = SampleGenerator()
        let initial = try scenario.initialMachines()
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        let names = scenario.formalPropertyNames
        var sampledTraceCount = 0
        var sampledStateCount = 0
        var sampledEdgeCount = 0
        func retain(_ sampled: NativeSimulationResult<Scenario.Machine>) throws {
            let kind: SampledWitness.Kind
            let property: String
            let trace: [SampledStep<Scenario.Machine>]
            switch sampled {
            case .counterexample(let witness):
                kind = witness.violations.contains(.deadlock) ? .deadlock : .violation
                property = witness.violations.compactMap { violation -> String? in
                    if case .invariant(let selected) = violation { return names[selected] }
                    return nil
                }.sorted().first ?? ""
                guard let sampledTrace = witness.sampledTrace else {
                    throw NativeValidationRunnerError.invalidCoverage("missing sampled occurrences")
                }
                trace = sampledTrace
            case .temporalCounterexample(let selected, _, let sampledTrace):
                kind = .temporalViolation
                property = names[selected]!
                trace = sampledTrace
            case .inconclusive(let sampledTrace, _):
                kind = .inconclusive
                property = ""
                trace = sampledTrace
            }
            var previous: Scenario.Machine.Identity?
            let steps = try trace.map { step -> SampledWitness.Step in
                defer { previous = step.state }
                let turn = try first._recordedTurn(step.action, from: previous, to: step.state, receipt: step.receipt)
                let action = try step.action.map { selected -> SampledWitness.Action in
                    let call = try turn?.call ?? first.formalCall(for: selected)
                    return .init(name: call.name, arguments: call.arguments)
                }
                let fields = try turn?.state.map { ($0.name, $0.value) }
                    ?? first.formalProjection(of: step.state).entries.map { ($0.token.description, $0.value) }
                return .init(action: action, state: Dictionary(uniqueKeysWithValues: fields),
                    slot: step.slot, ordinal: step.ordinal, inside: step.inside, choice: step.receipt?.choice,
                    outputs: try step.outputs.map { try $0.formalValue }, reply: try step.reply?.formalValue,
                    events: turn?.events)
            }
            let witness = SampledWitness(schema: "swifttla.native-sampled-trace", caseID: caseID,
                kind: kind, property: property, seed: SampleGenerator.seed,
                traces: traces, maximumDepth: maximumDepth, steps: steps)
            try onTrace(witness)
            sampledTraceCount += 1
            sampledStateCount += steps.count
            sampledEdgeCount += max(0, steps.count - 1)
        }
        let sampled = try scenario.simulate(initialMachines: initial, using: &generator, onTrace: retain)
        var properties = Dictionary(uniqueKeysWithValues: scenario.checking.properties.map {
            (names[$0]!, ValidationVerdict.unavailable)
        })
        var deadlock: ValidationVerdict? = scenario.checking.checkDeadlock ? .unavailable : nil
        switch sampled {
        case .counterexample(let witness):
            for violation in witness.violations {
                switch violation {
                case .invariant(let selected): properties[names[selected]!] = .violated
                case .deadlock: deadlock = .violated
                }
            }
        case .temporalCounterexample(let selected, _, _):
            properties[names[selected]!] = .violated
        case .inconclusive: break
        }
        let interactions = try scenario.checkPublicActions()
        return NativeValidationReport(
            publicActions: interactions.isEmpty ? nil : interactions,
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates, graphComplete: false, search: nil,
            initialStates: sampledTraceCount, states: sampledStateCount, edges: sampledEdgeCount,
            initialEvaluationFailure: nil,
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock)
    }

    package static func verifySampledWitness<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, report: NativeValidationReport,
        in directory: URL
    ) throws {
        guard case .simulation(let traces, let maximumDepth) = scenario.checkingMode,
              !report.graphComplete, report.search == nil,
              report.scenario == scenario.name, report.properties.values.contains(.violated) else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native report")
        }
        // Sampled initial candidates use system randomness outside the seeded walk.
        guard !scenario.usesSampledInitialStates else {
            throw NativeValidationRunnerError.unavailable("sampled initial candidates are outside the replay seed")
        }
        let evidence = try Data(contentsOf: directory.appendingPathComponent("sampled-traces.jsonl"))
        guard evidence.last == 0x0A else {
            throw NativeValidationRunnerError.invalidCoverage("incomplete sampled trace stream")
        }
        var records = evidence.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast().makeIterator()
        let decoder = JSONDecoder()
        var failedInvariant: String?
        // The same walk runs rejected probes too. Any model randomness outside the walk must
        // still reproduce the retained result before the evidence can be accepted.
        let observed = try sample(scenario: scenario, caseID: caseID, maximumStates: report.maximumStates,
            traces: traces, maximumDepth: maximumDepth) { witness in
            switch witness.kind {
            case .inconclusive: break
            case .violation: failedInvariant = witness.property
            case .deadlock, .temporalViolation:
                throw NativeValidationRunnerError.unavailable("sampled evidence requires a selected invariant failure")
            }
            guard let record = records.next(),
                  try decoder.decode(SampledWitness.self, from: Data(record)) == witness else {
                throw NativeValidationRunnerError.invalidCoverage("sampled native trace stream")
            }
        }
        guard records.next() == nil else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native trace stream")
        }
        // `sample` records both authored invariants and finite temporal safety findings
        // as violations. Fair-lasso and deadlock evidence were rejected above.
        guard let failedInvariant, observed.properties[failedInvariant] == .violated,
              matchesSampledReport(report, observed) else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native report")
        }
    }

    private static func matchesSampledReport(_ retained: NativeValidationReport, _ observed: NativeValidationReport) -> Bool {
        // maximumStates is invocation metadata; the two sample limits are bound by every record.
        guard retained.schema == observed.schema,
              retained.scenario == observed.scenario,
              retained.graphComplete == observed.graphComplete,
              retained.initialStates == observed.initialStates,
              retained.states == observed.states,
              retained.edges == observed.edges,
              retained.initialEvaluationFailure == observed.initialEvaluationFailure,
              retained.properties == observed.properties,
              retained.deadlock == observed.deadlock,
              retained.deadlockSelected == observed.deadlockSelected else { return false }
        if let retainedActions = retained.publicActions, let observedActions = observed.publicActions {
            return retainedActions.elementsEqual(observedActions) {
                $0.name == $1.name && $0.verdict == $1.verdict && $0.detail == $1.detail
            }
        }
        return retained.publicActions == nil && observed.publicActions == nil
    }
}
