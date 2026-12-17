import Dispatch
import Foundation
import SwiftTLA
import SwiftTLACompiler

package enum ValidationVerdict: String, Codable, Sendable {
    case satisfied
    case violated
    case reached
    case unreachable
    case unavailable
    case vacuous

    /// The result an expectation is compared with. Nil when the check established none.
    package var observation: ValidationExpectation? {
        switch self {
        case .satisfied, .reached: .satisfied
        case .violated, .unreachable: .violated
        case .unavailable, .vacuous: nil
        }
    }

    package func satisfies(_ expected: ValidationExpectation) -> Bool { observation == expected }
}

/// The visited-state identity and comparison actually used by a recorded graph search.
package struct NativeValidationSearch: Codable, Equatable, Sendable {
    package let identity: NativeSearchIdentity
    package let comparison: NativeStateComparison

    package static func expected<Scenario: ModelValidationScenario>(
        for scenario: Scenario, stateComparison: NativeStateComparison?
    ) -> Self {
        .init(identity: scenario.usesView ? .view : .fullSnapshot,
            comparison: .effective(for: Scenario.Machine.self, usesView: scenario.usesView,
                requested: stateComparison ?? scenario.checking.stateComparison))
    }
}

/// What the search started from and left out, and what its checks were expected to show.
/// The names and wording follow `CheckReport.Coverage`.
package struct NativeValidationCoverage: Codable, Equatable, Sendable {
    /// Candidates supplied to the search, before constraints or identity deduplication.
    package let startingCandidates: Int
    package let startingSelection: NativeStartingSelection
    package let enumeratesAllInitialStates: Bool
    /// Nil when a custom search did not return its traversal evidence.
    package let exclusions: NativeConstraintExclusions?
    /// Steps refused by a full message queue. Nil for a machine without one, and for a simulation.
    package let queueCapacityRejections: Int?
    package let expectations: [String: ValidationExpectation]
    package let deadlockExpectation: ValidationExpectation?
    package let postconditionExpectation: ValidationExpectation?
    /// The `CheckReport` summary of the recorded verdicts against these expectations.
    package let selectedRequirements: String

    fileprivate init<Scenario: ModelValidationScenario>(
        of scenario: Scenario, startingCandidates: Int, exclusions: NativeConstraintExclusions?, queueCapacityRejections: Int? = nil,
        properties: [String: ValidationVerdict], deadlock: ValidationVerdict?, postcondition: ValidationVerdict? = nil,
        publicActions: [PublicActionResult]
    ) {
        let names = scenario.formalPropertyNames
        let expectations = Dictionary(uniqueKeysWithValues: scenario.expectations.map { (names[$0.key]!, $0.value) })
        var requirements = CheckReport<Scenario.Machine>.SelectionSummary.noRequirements
        for (name, expected) in expectations { requirements.record(properties[name]?.observation, expecting: expected) }
        if let expected = scenario.deadlockExpectation { requirements.record(deadlock?.observation, expecting: expected) }
        if let expected = scenario.postconditionExpectation { requirements.record(postcondition?.observation, expecting: expected) }
        for action in publicActions { requirements.record(action) }
        self.startingCandidates = startingCandidates
        startingSelection = scenario.startingSelection
        enumeratesAllInitialStates = scenario.suppliesAllInitialStates
        self.exclusions = exclusions
        self.queueCapacityRejections = queueCapacityRejections
        self.expectations = expectations
        deadlockExpectation = scenario.deadlockExpectation
        postconditionExpectation = scenario.postconditionExpectation
        selectedRequirements = requirements.label
    }
}

package struct NativeValidationReport: Codable, Sendable {
    package var publicActions: [PublicActionResult]?
    /// Nil only in a report written before this record existed.
    package var coverage: NativeValidationCoverage?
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
    package let postconditionName: String?
    package let postcondition: ValidationVerdict?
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

/// One generated-machine pass records either a complete graph or a decisive witness.
package enum NativeValidationRunner {
    /// Selected checks, initial states and fairness, shared by the evidence run and the plain check.
    private struct Preparation<Scenario: ModelValidationScenario> {
        let names: [Scenario.Property: String]
        let initialOutcomes: InitialEvaluationOutcomes<Scenario.Machine>
        let initialFailureChecked: Bool
        let first: Scenario.Machine
        let invariant: Set<Scenario.Property>
        let reachability: Set<Scenario.Property>
        let refinement: Set<Scenario.Property>
        let safety: Set<Scenario.Property>
        let decisive: Bool
        let needsGraph: Bool
        let checking: ModelChecks<Scenario.Property>
        let fairness: [MachineFairnessCondition<Scenario.Machine.Snapshot, Scenario.Machine.Action>]
        let fairnessFailure: (any Error)?
    }

    private static func validatedRendering<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, rendered supplied: RenderedSpecification?
    ) throws -> RenderedSpecification {
        let names = scenario.formalPropertyNames
        let rendered = try renderCorpusValidation(scenario, rendered: supplied)
        guard names == Scenario.Machine.formalPropertyNames,
              Set(names.keys) == Set(Scenario.Property.allCases),
              Set(names.values).count == names.count,
              names.values.allSatisfy({
                  $0.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
              }),
              scenario.checking.properties == Set(scenario.expectations.keys),
              scenario.postconditionName == rendered.postconditionName,
              (scenario.postconditionExpectation != nil) == (scenario.postconditionName != nil),
              (scenario.deadlockExpectation != nil) == scenario.checking.checkDeadlock else {
            throw NativeValidationRunnerError.invalidCoverage(scenario.name)
        }
        return rendered
    }

    private static func prepare<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, rendered: RenderedSpecification, stateComparison: NativeStateComparison?
    ) throws -> Preparation<Scenario> {
        let names = scenario.formalPropertyNames
        let initialOutcomes = try scenario.initialOutcomes()
        let initial = initialOutcomes.states
        let initialFailureCheck = try rendered.initialEvaluationFailureBundle()
        guard initialOutcomes.firstFailure == nil || initialFailureCheck != nil else {
            throw NativeValidationRunnerError.invalidCoverage("unrendered initial evaluation failure")
        }
        guard let first = initial.first else {
            if initialOutcomes.firstFailure != nil {
                // shortcut: graph evidence needs a valid seed; add failure-only evidence before admitting this case.
                throw NativeValidationRunnerError.unavailable("initial failure without a valid initial state")
            }
            throw ExplorationError.noInitialStates
        }
        let invariant = Set(Scenario.Machine.invariantProperties)
        let reachability = Set(Scenario.Machine.reachabilityProperties)
        let temporal = Set(try first.temporalProperties(checking: scenario.checking.properties).keys)
        let refinement = Set(Scenario.Machine.refinementProperties)
        let supported = invariant.union(reachability).union(temporal).union(refinement)
        if let property = scenario.checking.properties.subtracting(supported).first {
            throw ExplorationError.unsupportedValidationProperty(names[property]!)
        }
        let safety = scenario.checking.properties.intersection(invariant.union(reachability))
        let decisive = scenario.checkingMode == .decisiveCounterexample
        guard !decisive || scenario.postconditionName == nil else {
            throw NativeValidationRunnerError.unavailable("postcondition requires exhaustive exploration")
        }
        guard !decisive || (safety.count == 1 && scenario.checking.properties == safety) else {
            throw NativeValidationRunnerError.unavailable("decisive mode requires one selected safety check")
        }
        let needsGraph = !scenario.checking.properties.intersection(temporal.union(refinement)).isEmpty
        var checking = ModelChecks(properties: safety, checkDeadlock: scenario.checking.checkDeadlock,
            globalFreeze: scenario.checking.globalFreeze,
            stateComparison: stateComparison ?? scenario.checking.stateComparison)
        checking.capturesIdentityEvidence = needsGraph || (scenario.usesView && !safety.isDisjoint(with: reachability))
        checking.boundaryTemporalProperties = scenario.checking.properties.subtracting(safety).subtracting(refinement)
        var fairness: [MachineFairnessCondition<Scenario.Machine.Snapshot, Scenario.Machine.Action>] = []
        var fairnessFailure: (any Error)?
        if needsGraph && scenario.behavior == .specification {
            do { fairness = try scenario.fairnessConditions(on: first) }
            catch { fairnessFailure = error }
        }
        return .init(names: names, initialOutcomes: initialOutcomes,
            initialFailureChecked: initialFailureCheck != nil, first: first,
            invariant: invariant, reachability: reachability, refinement: refinement,
            safety: safety, decisive: decisive, needsGraph: needsGraph, checking: checking.retainingInvocationScope,
            fairness: fairness, fairnessFailure: fairnessFailure)
    }

    /// A search that records its scope reports the state limit with that scope. Callers here receive the public error.
    private static func searching<Result>(_ search: () throws -> Result) throws -> Result {
        do {
            return try search()
        } catch let limit as ObservedNativeStateLimit {
            throw ExplorationError.stateLimitExceeded(limit.maximumStates)
        }
    }

    /// Verdicts from a finished search; `capture` holds the graph when a selected check needs one.
    private static func report<Scenario: ModelValidationScenario>(
        scenario: Scenario, preparation: Preparation<Scenario>,
        batch: MachineValidationSummary<Scenario.Property>,
        capture: ReachabilityGraphCapture<Scenario.Machine>, maximumStates: Int
    ) throws -> NativeValidationReport {
        let names = preparation.names
        let decisive = preparation.decisive
        switch (scenario.checkingMode, batch.completion) {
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
        if !decisive && batch.stateComparison == .fingerprint64 && batch.identityEvidence?.omittedSnapshots == true {
            throw NativeValidationRunnerError.unavailable("distinct snapshots share a fingerprint")
        }
        let graph: ReachabilityGraph<Scenario.Machine>?
        if preparation.needsGraph {
            guard let enabledness = batch.fairnessEnabledness else {
                throw NativeValidationRunnerError.unavailable("fairness enabledness")
            }
            if batch.searchIdentity == .view || batch.stateComparison == .fingerprint64 {
                guard batch.identityEvidence != nil else {
                    throw NativeValidationRunnerError.unavailable("concrete graph edges")
                }
            }
            // The properties that need the whole graph: the selected ones that are neither invariants nor goals.
            graph = try ReachabilityGraph(machine: preparation.first, capture: capture,
                checking: .init(properties: scenario.checking.properties.subtracting(preparation.safety),
                    checkDeadlock: false, globalFreeze: scenario.checking.globalFreeze),
                behavior: scenario.behavior, fairness: preparation.fairness, enabledness: enabledness,
                fairnessFailure: preparation.fairnessFailure, identityEvidence: batch.identityEvidence,
                checkingContextAccess: batch.checkingContextAccess, stateComparison: batch.stateComparison,
                searchIdentity: batch.searchIdentity)
        } else {
            graph = nil
        }
        var properties: [String: ValidationVerdict] = [:]
        for property in scenario.checking.properties.sorted(by: { names[$0]! < names[$1]! }) {
            let name = names[property]!
            let verdict: ValidationVerdict
            if preparation.invariant.contains(property) {
                if batch.violatedInvariants.contains(property) {
                    verdict = .violated
                } else {
                    verdict = batch.checkingContextAccess?.mayDependOnTraversal == true ? .unavailable : .satisfied
                }
            } else if preparation.reachability.contains(property) {
                if batch.reachedProperties.contains(property) {
                    verdict = .reached
                } else if batch.completion != .exhausted || batch.checkingContextAccess?.mayDependOnTraversal == true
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
            let completeWithoutContextDependence = !decisive && batch.checkingContextAccess?.mayDependOnTraversal != true
            deadlock = batch.deadlockFound ? .violated : completeWithoutContextDependence ? .satisfied : .unavailable
        } else {
            deadlock = nil
        }
        let postcondition: ValidationVerdict?
        if scenario.postconditionName != nil {
            guard let satisfied = try scenario.postconditionSatisfied(after: batch) else {
                throw NativeValidationRunnerError.unavailable("postcondition requires complete exploration")
            }
            postcondition = satisfied ? .satisfied : .violated
        } else {
            postcondition = nil
        }
        let interactions = try scenario.checkPublicActions()
        return NativeValidationReport(
            publicActions: interactions.isEmpty ? nil : interactions,
            coverage: .init(of: scenario, startingCandidates: preparation.initialOutcomes.states.count,
                exclusions: batch.traversal?.exclusions, queueCapacityRejections: batch.traversal?.queueCapacityRejections,
                properties: properties, deadlock: deadlock, postcondition: postcondition, publicActions: interactions),
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates,
            graphComplete: !decisive,
            search: .init(identity: batch.searchIdentity, comparison: batch.stateComparison),
            initialStates: batch.initialStates,
            states: batch.states, edges: batch.edges,
            initialEvaluationFailure: !preparation.initialFailureChecked ? nil
                : (preparation.initialOutcomes.firstFailure == nil ? .satisfied : .violated),
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock,
            postconditionName: scenario.postconditionName, postcondition: postcondition)
    }

    package static func run<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, rendered supplied: RenderedSpecification? = nil, maximumStates: Int,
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
        let preparation = try prepare(scenario, rendered: rendered, stateComparison: stateComparison)
        var capture = ReachabilityGraphCapture<Scenario.Machine>()
        let observe: ((MachineValidationEvent<Scenario.Machine>) throws -> Void)? = preparation.needsGraph ? { event in
            try capture.observe(event)
        } : nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let batch = try searching {
            try MachineValidationEvidence.write(
                scenario: scenario, initialMachines: preparation.initialOutcomes.states, caseID: caseID,
                maximumStates: maximumStates, stopOnViolation: preparation.decisive,
                stopOnReachability: preparation.decisive,
                checking: preparation.checking,
                fairness: preparation.fairness,
                to: directory.appendingPathComponent("machine.bin.gz"), observe: observe)
        }
        let report = try report(scenario: scenario, preparation: preparation, batch: batch,
            capture: capture, maximumStates: maximumStates)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(report).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        return report
    }

    /// The exhaustive search `run` performs, through the scenario's public `runValidation`, with no
    /// evidence: no file, no canonical encoding, no identity projection. A graph is retained only when
    /// a selected temporal or refinement check needs one, as in `run`.
    package static func check<Scenario: ModelValidationScenario>(
        scenario: Scenario, rendered supplied: RenderedSpecification? = nil, maximumStates: Int,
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
        let preparation = try prepare(scenario, rendered: rendered, stateComparison: stateComparison)
        var capture = ReachabilityGraphCapture<Scenario.Machine>()
        let needsGraph = preparation.needsGraph
        // A selected postcondition receives the full summary through the scenario's callback.
        let checking = scenario.postconditionName == nil
            ? preparation.checking.omittingOrderedActionFailureHistory : preparation.checking
        let searchStartedAt = DispatchTime.now().uptimeNanoseconds
        let batch = try searching {
            try scenario.runValidation(
                initialMachines: preparation.initialOutcomes.states, maximumStates: maximumStates,
                checking: checking,
                stopOnViolation: false, stopOnReachability: false, fairness: preparation.fairness) { event in
                if needsGraph { try capture.observe(event) }
            }
        }
        let searchFinishedAt = DispatchTime.now().uptimeNanoseconds
        let report = try report(scenario: scenario, preparation: preparation, batch: batch,
            capture: capture, maximumStates: maximumStates)
        return .init(report: report,
            preparationNanoseconds: searchStartedAt - preparationStartedAt,
            searchNanoseconds: searchFinishedAt - searchStartedAt)
    }

    private struct SampledWitness: Codable, Equatable {
        let schema: String
        let caseID: String
        let kind: Kind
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

            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.action == rhs.action &&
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
        guard scenario.postconditionName == nil else {
            throw NativeValidationRunnerError.unavailable("postcondition requires exhaustive exploration")
        }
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
            let trace: [(action: Scenario.Machine.Action?, state: Scenario.Machine.Snapshot)]
            switch sampled {
            case .counterexample(let witness):
                kind = witness.violations.contains(.deadlock) ? .deadlock : .violation
                property = witness.violations.compactMap { violation -> String? in
                    if case .invariant(let selected) = violation { return names[selected] }
                    return nil
                }.sorted().first ?? (kind == .deadlock ? "deadlock" : "")
                trace = witness.trace
            case .temporalCounterexample(let selected, _, let sampledTrace):
                kind = .temporalViolation
                property = names[selected]!
                trace = sampledTrace
            case .inconclusive(let sampledTrace, _):
                kind = .inconclusive
                property = ""
                trace = sampledTrace
            }
            let steps = try trace.map { step -> SampledWitness.Step in
                let action = try step.action.map { selected -> SampledWitness.Action in
                    let call = try first.formalCall(for: selected)
                    return .init(name: call.name, arguments: call.arguments)
                }
                let projection = try first.formalProjection(of: step.state)
                return .init(action: action,
                    state: Dictionary(uniqueKeysWithValues: projection.entries.map {
                        ($0.token.description, $0.value)
                    }))
            }
            let witness = SampledWitness(schema: "swifttla.native-sampled-trace", caseID: caseID,
                kind: kind, property: property, seed: SampleGenerator.seed,
                traces: traces, maximumDepth: maximumDepth, steps: steps)
            try onTrace(witness)
            sampledTraceCount += 1
            sampledStateCount += steps.count
            sampledEdgeCount += max(0, steps.count - 1)
        }
        var exclusions: NativeConstraintExclusions?
        let sampled = try scenario.simulate(initialMachines: initial, using: &generator, onTrace: retain,
            onCompletion: { exclusions = $1 })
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
            coverage: .init(of: scenario, startingCandidates: initial.count, exclusions: exclusions,
                properties: properties, deadlock: deadlock, publicActions: interactions),
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates, graphComplete: false, search: nil,
            initialStates: sampledTraceCount, states: sampledStateCount, edges: sampledEdgeCount,
            initialEvaluationFailure: nil,
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock,
            postconditionName: nil, postcondition: nil)
    }

    package static func verifySampledWitness<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, report: NativeValidationReport,
        in directory: URL
    ) throws {
        guard case .simulation(let traces, let maximumDepth) = scenario.checkingMode,
              scenario.postconditionName == nil, !report.graphComplete, report.search == nil,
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
              retained.coverage == observed.coverage,
              retained.graphComplete == observed.graphComplete,
              retained.initialStates == observed.initialStates,
              retained.states == observed.states,
              retained.edges == observed.edges,
              retained.initialEvaluationFailure == observed.initialEvaluationFailure,
              retained.properties == observed.properties,
              retained.deadlock == observed.deadlock,
              retained.deadlockSelected == observed.deadlockSelected,
              retained.postconditionName == observed.postconditionName,
              retained.postcondition == observed.postcondition else { return false }
        if let retainedActions = retained.publicActions, let observedActions = observed.publicActions {
            return retainedActions.elementsEqual(observedActions) {
                $0.name == $1.name && $0.verdict == $1.verdict && $0.detail == $1.detail
            }
        }
        return retained.publicActions == nil && observed.publicActions == nil
    }
}
