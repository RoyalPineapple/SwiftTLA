import Dispatch
import Foundation
import SwiftTLA

package enum ValidationVerdict: String, Codable, Sendable {
    case satisfied
    case violated
    case reached
    case unreachable
    case unavailable

    package func satisfies(_ expected: ValidationExpectation) -> Bool {
        switch (expected, self) {
        case (.satisfied, .satisfied), (.satisfied, .reached),
             (.violated, .violated), (.violated, .unreachable): true
        default: false
        }
    }
}

package struct NativeValidationReport: Codable, Sendable {
    package var publicActions: [PublicActionResult]?
    package let schema: String
    package let scenario: String
    package let maximumStates: Int
    package let graphComplete: Bool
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
        _ scenario: Scenario, rendered: RenderedSpecification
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
        var fairness: [MachineFairnessCondition<Scenario.Machine.Snapshot, Scenario.Machine.Action>] = []
        var fairnessFailure: (any Error)?
        if needsGraph && scenario.behavior == .specification {
            do { fairness = try scenario.fairnessConditions(on: first) }
            catch { fairnessFailure = error }
        }
        return .init(names: names, initialOutcomes: initialOutcomes,
            initialFailureChecked: initialFailureCheck != nil, first: first,
            invariant: invariant, reachability: reachability, refinement: refinement,
            safety: safety, decisive: decisive, needsGraph: needsGraph,
            fairness: fairness, fairnessFailure: fairnessFailure)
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
        let graph: ReachabilityGraph<Scenario.Machine>?
        if preparation.needsGraph {
            if let fairnessFailure = preparation.fairnessFailure { throw fairnessFailure }
            guard let enabledness = batch.fairnessEnabledness else {
                throw NativeValidationRunnerError.unavailable("fairness enabledness")
            }
            guard !scenario.usesView || batch.viewEvidence != nil else {
                throw NativeValidationRunnerError.unavailable("concrete VIEW edges")
            }
            // The properties that need the whole graph: the selected ones that are neither invariants nor goals.
            graph = try ReachabilityGraph(machine: preparation.first, capture: capture,
                checking: .init(properties: scenario.checking.properties.subtracting(preparation.safety),
                    checkDeadlock: false),
                behavior: scenario.behavior, fairness: preparation.fairness, enabledness: enabledness,
                viewEvidence: batch.viewEvidence)
        } else {
            graph = nil
        }
        var properties: [String: ValidationVerdict] = [:]
        for property in scenario.checking.properties.sorted(by: { names[$0]! < names[$1]! }) {
            let name = names[property]!
            let verdict: ValidationVerdict
            if preparation.invariant.contains(property) {
                verdict = batch.violatedInvariants.contains(property) ? .violated : .satisfied
            } else if preparation.reachability.contains(property) {
                verdict = batch.reachedProperties.contains(property) ? .reached : .unreachable
            } else if let analysis = graph?.temporalResults[property] {
                switch analysis.status {
                case .satisfied: verdict = .satisfied
                case .violated: verdict = .violated
                case .unavailable: throw NativeValidationRunnerError.unavailable(name)
                }
            } else if preparation.refinement.contains(property), let graph {
                switch graph.refinementVerdict(for: property) {
                case .satisfied: verdict = .satisfied
                case .violated: verdict = .violated
                case .unavailable: throw NativeValidationRunnerError.unavailable(name)
                }
            } else {
                throw ExplorationError.unsupportedValidationProperty(name)
            }
            properties[name] = verdict
        }
        let deadlock: ValidationVerdict?
        if scenario.checking.checkDeadlock {
            deadlock = batch.deadlockFound ? .violated : decisive ? .unavailable : .satisfied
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
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates,
            graphComplete: !decisive, initialStates: batch.initialStates,
            states: batch.states, edges: batch.edges,
            initialEvaluationFailure: !preparation.initialFailureChecked ? nil
                : (preparation.initialOutcomes.firstFailure == nil ? .satisfied : .violated),
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock,
            postconditionName: scenario.postconditionName, postcondition: postcondition)
    }

    package static func run<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, rendered supplied: RenderedSpecification? = nil, maximumStates: Int, to directory: URL
    ) throws -> NativeValidationReport {
        let rendered = try validatedRendering(scenario, rendered: supplied)
        if case .simulation(let traces, let maximumDepth) = scenario.checkingMode {
            return try runSimulation(scenario: scenario, caseID: caseID,
                maximumStates: maximumStates, traces: traces, maximumDepth: maximumDepth,
                to: directory)
        }
        let preparation = try prepare(scenario, rendered: rendered)
        var capture = ReachabilityGraphCapture<Scenario.Machine>()
        let observe: ((MachineValidationEvent<Scenario.Machine>) throws -> Void)? = preparation.needsGraph ? { event in
            try capture.observe(event)
        } : nil
        var checking = ModelChecks(properties: preparation.safety, checkDeadlock: scenario.checking.checkDeadlock)
        checking.capturesViewEvidence = preparation.needsGraph
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let batch = try MachineValidationEvidence.write(
            scenario: scenario, initialMachines: preparation.initialOutcomes.states, caseID: caseID,
            maximumStates: maximumStates, stopOnViolation: preparation.decisive,
            stopOnReachability: preparation.decisive,
            checking: checking,
            fairness: preparation.fairness,
            to: directory.appendingPathComponent("machine.bin.gz"), observe: observe)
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
        scenario: Scenario, rendered supplied: RenderedSpecification? = nil, maximumStates: Int
    ) throws -> NativeCheckMeasurement {
        let preparationStartedAt = DispatchTime.now().uptimeNanoseconds
        let rendered = try validatedRendering(scenario, rendered: supplied)
        switch scenario.checkingMode {
        case .exhaustive: break
        case .decisiveCounterexample, .simulation:
            throw NativeValidationRunnerError.unavailable(
                "native check runs exhaustive scenarios only; \(scenario.checkingMode.rawValue) needs native run")
        }
        let preparation = try prepare(scenario, rendered: rendered)
        var capture = ReachabilityGraphCapture<Scenario.Machine>()
        let needsGraph = preparation.needsGraph
        var checking = ModelChecks(properties: preparation.safety, checkDeadlock: scenario.checking.checkDeadlock)
        checking.capturesViewEvidence = needsGraph
        let searchStartedAt = DispatchTime.now().uptimeNanoseconds
        let batch = try scenario.runValidation(
            initialMachines: preparation.initialOutcomes.states, maximumStates: maximumStates,
            checking: checking,
            stopOnViolation: false, stopOnReachability: false, fairness: preparation.fairness) { event in
            if needsGraph { try capture.observe(event) }
        }
        let searchFinishedAt = DispatchTime.now().uptimeNanoseconds
        let report = try report(scenario: scenario, preparation: preparation, batch: batch,
            capture: capture, maximumStates: maximumStates)
        return .init(report: report, preparationNanoseconds: searchStartedAt - preparationStartedAt,
            searchNanoseconds: searchFinishedAt - searchStartedAt)
    }

    private struct SampledWitness: Codable {
        let schema: String
        let caseID: String
        let kind: String
        let property: String
        let seed: UInt64
        let traces: Int
        let maximumDepth: Int
        let steps: [Step]

        struct Step: Codable {
            let action: Action?
            let state: [String: TLAValue]
        }

        struct Action: Codable {
            let name: String
            let arguments: [TLAValue]
        }
    }

    private struct SampleGenerator: RandomNumberGenerator {
        var state: UInt64 = 1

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
        var generator = SampleGenerator()
        let initial = try scenario.initialMachines()
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        let names = scenario.formalPropertyNames
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let tracesURL = directory.appendingPathComponent("sampled-traces.jsonl")
        try Data().write(to: tracesURL, options: .atomic)
        let tracesFile = try FileHandle(forWritingTo: tracesURL)
        defer { try? tracesFile.close() }
        var sampledTraceCount = 0
        var sampledStateCount = 0
        var sampledEdgeCount = 0
        func retain(_ sampled: NativeSimulationResult<Scenario.Machine>) throws {
            let kind: String
            let property: String
            let trace: [(action: Scenario.Machine.Action?, state: Scenario.Machine.Snapshot)]
            switch sampled {
            case .counterexample(let witness):
                kind = witness.violations.contains(.deadlock) ? "deadlock" : "violation"
                property = witness.violations.compactMap { violation -> String? in
                    if case .invariant(let selected) = violation { return names[selected] }
                    return nil
                }.sorted().first ?? (kind == "deadlock" ? "deadlock" : "")
                trace = witness.trace
            case .temporalCounterexample(let selected, _, let sampledTrace):
                kind = "temporal-violation"
                property = names[selected]!
                trace = sampledTrace
            case .inconclusive(let sampledTrace, _):
                kind = "inconclusive"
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
                kind: kind, property: property, seed: 1,
                traces: traces, maximumDepth: maximumDepth, steps: steps)
            try tracesFile.write(contentsOf: encoder.encode(witness))
            try tracesFile.write(contentsOf: Data([0x0A]))
            sampledTraceCount += 1
            sampledStateCount += steps.count
            sampledEdgeCount += max(0, steps.count - 1)
        }
        let sampled = try scenario.simulate(initialMachines: initial, using: &generator, onTrace: retain)
        try tracesFile.synchronize()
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
        let report = NativeValidationReport(
            publicActions: interactions.isEmpty ? nil : interactions,
            schema: "swifttla.native-validation-report", scenario: scenario.name,
            maximumStates: maximumStates, graphComplete: false,
            initialStates: sampledTraceCount, states: sampledStateCount, edges: sampledEdgeCount,
            initialEvaluationFailure: nil,
            properties: properties, deadlock: deadlock,
            deadlockSelected: scenario.checking.checkDeadlock,
            postconditionName: nil, postcondition: nil)
        try encoder.encode(report).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        return report
    }

    package static func verifySampledWitness<Scenario: ModelValidationScenario>(
        scenario: Scenario, caseID: String, report: NativeValidationReport,
        in directory: URL
    ) throws {
        guard case .simulation(let traces, let maximumDepth) = scenario.checkingMode,
              !report.graphComplete, report.scenario == scenario.name,
              report.properties.values.contains(.violated) else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native report")
        }
        let evidence = try Data(contentsOf: directory.appendingPathComponent("sampled-traces.jsonl"))
        guard evidence.last == 0x0A else {
            throw NativeValidationRunnerError.invalidCoverage("incomplete sampled trace stream")
        }
        let witnesses = try evidence.split(separator: 0x0A).map {
            try JSONDecoder().decode(SampledWitness.self, from: Data($0))
        }
        guard let witness = witnesses.last, witnesses.count <= traces,
              witnesses.dropLast().allSatisfy({ $0.kind == "inconclusive" && $0.property.isEmpty }),
              witnesses.allSatisfy({ candidate in
                  candidate.schema == "swifttla.native-sampled-trace"
                      && candidate.caseID == caseID && candidate.seed == 1
                      && candidate.traces == traces && candidate.maximumDepth == maximumDepth
                      && !candidate.steps.isEmpty
                      && candidate.steps.count - 1 <= maximumDepth
                      && candidate.steps.first?.action?.name == nil
              }),
              report.initialStates == witnesses.count,
              report.states == witnesses.reduce(0, { $0 + $1.steps.count }),
              report.edges == witnesses.reduce(0, { $0 + $1.steps.count - 1 }) else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native trace stream")
        }
        // This stream verifies a selected invariant failure, not a deadlock or temporal lasso.
        let names = scenario.formalPropertyNames
        let checks = scenario.checking.properties
        guard witness.kind == "violation", report.properties[witness.property] == .violated,
              checks.contains(where: { names[$0] == witness.property }) else {
            throw NativeValidationRunnerError.invalidCoverage("sampled native trace")
        }
        typealias Machine = Scenario.Machine
        let initial = try scenario.initialMachines()
        guard let first = initial.first else { throw ExplorationError.noInitialStates }
        func projected(_ machine: Machine) throws -> [String: TLAValue] {
            let projection = try first.formalProjection(of: machine.snapshot)
            return Dictionary(uniqueKeysWithValues: projection.entries.map {
                ($0.token.description, $0.value)
            })
        }
        func matchesReportedFailure(_ failures: [Scenario.Property]) -> Bool {
            failures.compactMap { names[$0] }.min() == witness.property
        }

        var initialContext = CheckingContext(registers: try first.initialCheckingRegisters())
        try initialContext.advanceLevel()
        var admitted: [Machine] = []
        for machine in initial {
            guard machine.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
            guard try machine.assumptionsHold() else { throw ExplorationError.assumptionViolated }
            let failures = try machine.violatedInvariants(checking: checks, atLevel: initialContext.level)
            if !failures.isEmpty {
                guard witnesses.count == 1, witness.steps.count == 1,
                      matchesReportedFailure(failures), try projected(machine) == witness.steps[0].state else {
                    throw NativeValidationRunnerError.invalidCoverage("sampled initial invariant witness")
                }
                return
            }
            if try machine.satisfiesStateConstraint() { admitted.append(machine) }
        }

        func inspectAction(
            _ action: Machine.Action, from machine: Machine,
            checking context: inout CheckingContext<Machine.CheckingRegisters>
        ) throws -> (hasRawSuccessor: Bool, eligible: [Machine], failure: (Machine, [Scenario.Property])?) {
            let (nextLevel, overflow) = context.level.addingReportingOverflow(1)
            guard !overflow else { throw ExplorationError.levelOverflow }
            var eligible: [Machine] = []
            var failure: (Machine, [Scenario.Property])?
            func inspect(_ successor: Machine, permitted: Bool) throws -> Bool {
                guard successor.hasSameConfiguration(as: first) else { throw ExplorationError.configurationMismatch }
                let failures = try successor.violatedInvariants(checking: checks, atLevel: nextLevel)
                if !failures.isEmpty {
                    failure = (successor, failures)
                    return false
                }
                if permitted, try successor.satisfiesStateConstraint() { eligible.append(successor) }
                return true
            }
            let hasRawSuccessor: Bool
            if Machine.hasActionConstraint {
                let candidates = try machine.successors(for: action, checking: &context)
                hasRawSuccessor = !candidates.isEmpty
                for successor in candidates {
                    let permitted = try machine.satisfiesActionConstraint(to: successor, checking: &context)
                    if try !inspect(successor, permitted: permitted) { break }
                }
            } else {
                hasRawSuccessor = try machine.visitSuccessors(for: action, checking: &context) { successor in
                    try inspect(successor, permitted: true)
                }
            }
            return (hasRawSuccessor, eligible, failure)
        }

        func replay(_ sampled: SampledWitness) throws {
            var context = CheckingContext(registers: try first.initialCheckingRegisters())
            try context.advanceLevel()
            let starting = try admitted.filter { try projected($0) == sampled.steps[0].state }
            guard starting.count == 1, let start = starting.first else {
                throw NativeValidationRunnerError.invalidCoverage("sampled initial state")
            }
            var machine = start
            for index in sampled.steps.indices.dropFirst() {
                let step = sampled.steps[index]
                guard let action = step.action else {
                    throw NativeValidationRunnerError.invalidCoverage("sampled action")
                }
                let actions = try machine.actionCandidates().filter { candidate in
                    let call = try first.formalCall(for: candidate)
                    return call.name == action.name && call.arguments == action.arguments
                }
                guard actions.count == 1, let selected = actions.first else {
                    throw NativeValidationRunnerError.invalidCoverage("sampled action")
                }
                let observed = try inspectAction(selected, from: machine, checking: &context)
                if sampled.kind == "violation", index == sampled.steps.count - 1 {
                    guard let (boundary, failures) = observed.failure,
                          matchesReportedFailure(failures), try projected(boundary) == step.state else {
                        throw NativeValidationRunnerError.invalidCoverage("sampled invariant witness")
                    }
                    return
                }
                let matches = try observed.eligible.filter { try projected($0) == step.state }
                let distinct = Dictionary(grouping: matches, by: \.snapshot)
                guard observed.failure == nil, distinct.count == 1, let next = distinct.values.first?.first else {
                    throw NativeValidationRunnerError.invalidCoverage("sampled transition")
                }
                machine = next
                try context.advanceLevel()
            }
            guard sampled.kind == "inconclusive" else {
                throw NativeValidationRunnerError.invalidCoverage("sampled invariant witness")
            }
            guard sampled.steps.count - 1 < maximumDepth else { return }
            var hasRawSuccessor = false
            for action in try machine.actionCandidates() {
                let observed = try inspectAction(action, from: machine, checking: &context)
                guard observed.failure == nil, observed.eligible.isEmpty else {
                    throw NativeValidationRunnerError.invalidCoverage("premature sampled trace")
                }
                hasRawSuccessor = hasRawSuccessor || observed.hasRawSuccessor
            }
            if !hasRawSuccessor, scenario.checking.checkDeadlock {
                throw NativeValidationRunnerError.invalidCoverage("sampled deadlock labeled inconclusive")
            }
        }
        for sampled in witnesses { try replay(sampled) }
    }

}
