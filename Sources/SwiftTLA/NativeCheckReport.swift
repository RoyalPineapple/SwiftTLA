extension StateMachine {
    public var configurationForReport: String? { nil }
    public func describeForReport(_ snapshot: Snapshot) throws -> String { String(describing: snapshot) }

    public func checkReport(properties: Set<Property>, checkDeadlock: Bool, maximumStates: Int) throws -> NativeCheckReport<Self> {
        try NativeCheckReport(initial: [self], checking: .init(properties: properties, checkDeadlock: checkDeadlock),
                              maximumStates: maximumStates, behavior: .specification, fairness: nil, scenario: nil,
                              search: ReachabilityGraph.search([self], maximumStates: maximumStates))
    }
}

extension GeneratedModelFields {
    @_documentation(visibility: internal)
    public var _nativeReportFields: String {
        Self.fieldIdentities.sorted { $0.value.swiftName < $1.value.swiftName }.map { key, field in
            "\(field.sourceName): \(self[keyPath: key])"
        }.joined(separator: ", ")
    }
}

/// Findings from one concrete native check. Witnesses retain complete execution snapshots.
public struct NativeCheckReport<Machine: StateMachine>: Sendable, CustomStringConvertible {
    public enum Outcome: Sendable {
        case counterexample(SafetyCounterexample<Machine>)
        case exhausted(ReachabilityGraph<Machine>)
        case incomplete
    }

    public enum Goal: Sendable {
        case reached(path: [(action: Machine.Action?, state: Machine.Snapshot)], atConstraintBoundary: Bool)
        case unreachable
        case undetermined
    }

    public struct FairnessScope: Sendable {
        public let name: String
        public let isStrong: Bool
        public let usesProjection: Bool
    }

    public let outcome: Outcome
    public let startingSnapshots: [Machine.Snapshot]
    public let maximumStates: Int
    public let checking: ModelChecks<Machine.Property>
    public let goals: [Machine.Property: Goal]
    /// Nil when the check stopped before temporal analysis or could not resolve fairness.
    public let effectiveFairness: [FairnessScope]?
    public let publicActions: [PublicActionResult]
    public let description: String

    init(initial: [Machine], checking: ModelChecks<Machine.Property>, maximumStates: Int,
         behavior: ModelBehavior, fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]?, scenario: String?, profile: String? = nil,
         publicActions: [PublicActionResult] = [], search: ReachabilityGraph<Machine>.Search) throws {
        self.publicActions = publicActions
        guard let machine = initial.first else { throw ExplorationError.noInitialStates }
        self.checking = checking
        self.maximumStates = maximumStates
        startingSnapshots = initial.map(\.snapshot)
        do {
            switch try ReachabilityGraph.check(initialMachines: initial, maximumStates: maximumStates,
                checking: checking, behavior: behavior, fairness: fairness, search: search) {
            case .counterexample(let witness): outcome = .counterexample(witness)
            case .exhausted(let graph): outcome = .exhausted(graph)
            }
        } catch ExplorationError.stateLimitExceeded(maximumStates) {
            outcome = .incomplete
        }

        func name(_ property: Machine.Property) -> String {
            Machine.propertyDisplayNames[property] ?? String(describing: property)
        }
        func step(_ action: Machine.Action?, _ state: Machine.Snapshot) throws -> String {
            let label = action.map { ".\($0)" } ?? "unchanged (implicit stutter)"
            let requests = action == nil ? [] : try machine.describeEffects(arrivingAt: state)
            let effects = requests.isEmpty ? "" : " · requested " + requests.joined(separator: ", ")
            return try "\(label) → \(machine.describeForReport(state))\(effects)"
        }
        var lines: [String] = []
        var goals: [Machine.Property: Goal] = [:]
        let selected = checking.properties.sorted { name($0) < name($1) }
        let selectedGoals = Set(Machine.reachabilityProperties).intersection(checking.properties)
        for property in selectedGoals { goals[property] = .undetermined }
        switch outcome {
        case .counterexample(let witness):
            lines.append("COUNTEREXAMPLE")
            effectiveFairness = nil
            for property in selected {
                let verdict = witness.violations.contains(.invariant(property)) ? "VIOLATED" : "UNDETERMINED · safety check stopped"
                lines.append("\(name(property))  \(verdict)")
            }
            if witness.violations.contains(.deadlock) { lines.append("DEADLOCK") }
            if let first = witness.trace.first { lines.append(try "From \(machine.describeForReport(first.state))") }
            for index in witness.trace.indices.dropFirst() {
                let edge = witness.trace[index]
                lines.append(try step(edge.action, edge.state))
                if let location = witness.branch(at: index) { lines.append("  Authored branch (at build): \(location)") }
            }
        case .incomplete:
            effectiveFairness = nil
            lines.append("INCOMPLETE · another distinct state exceeded the \(maximumStates)-state limit")
            lines += selected.map { "\(name($0))  UNDETERMINED · state limit" }
        case .exhausted(let graph):
            lines.append("Search exhausted")
            effectiveFairness = graph.fairnessFailure == nil ? graph.selectedFairness.map {
                FairnessScope(name: $0.name, isStrong: $0.isStrong, usesProjection: $0.changes != nil)
            } : nil
            if !graph.temporalResults.isEmpty {
                let source = behavior == .initialAndNext ? "initial and next" : fairness == nil ? "machine default" : (profile ?? "scenario selection")
                if let effectiveFairness {
                    lines.append("Fairness (\(source)): " + (effectiveFairness.isEmpty ? "none" : effectiveFairness.map {
                        "\($0.isStrong ? "strong" : "weak") \($0.name)" + ($0.usesProjection ? " (projected progress)" : "")
                    }.joined(separator: ", ")))
                } else { lines.append("Fairness unavailable") }
            }
            for property in selected {
                let label = name(property)
                if selectedGoals.contains(property) {
                    switch graph.reachabilityResults[property] {
                    case .reached(let state):
                        let path = try graph.trace(to: state)
                        let boundary = !graph.contains(state)
                        goals[property] = .reached(path: path, atConstraintBoundary: boundary)
                        lines.append(label + "  REACHED" + (path.count == 1 ? " at start" : "") + (boundary ? " · matched at constraint boundary" : ""))
                        if let first = path.first { lines.append(try "From \(machine.describeForReport(first.state))") }
                        for edge in path.dropFirst() { lines.append(try step(edge.action, edge.state)) }
                    case .unreachable:
                        goals[property] = .unreachable
                        lines.append(label + "  UNREACHABLE")
                    case nil: lines.append(label + "  UNDETERMINED · missing result")
                    }
                } else if let result = graph.temporalResults[property] {
                    lines.append("\(label)  \(String(describing: result.status).uppercased()) · \(result.reason.rawValue)")
                    if let witness = result.witness {
                        if let first = witness.prefix.first { lines.append(try "Prefix from \(machine.describeForReport(first))") }
                        for (action, state) in zip(witness.prefixActions, witness.prefix.dropFirst()) { lines.append(try step(action, state)) }
                        if let first = witness.cycle.first { lines.append(try "Repeat forever from \(machine.describeForReport(first))") }
                        for (action, state) in zip(witness.cycleActions, witness.cycle.dropFirst()) { lines.append(try step(action, state)) }
                    }
                } else if Machine.invariantProperties.contains(property) {
                    lines.append(label + "  HELD in every checked state")
                } else if Machine.refinementProperties.contains(property) {
                    lines.append(label + (graph.refinementFailures[property] == nil ? "  HELD" : "  VIOLATED"))
                } else {
                    lines.append(label + "  UNDETERMINED · missing result")
                }
            }
        }
        if let scenario { lines.insert("Scenario \(scenario)", at: 0) }
        lines.append(try "Start: " + startingSnapshots.map { try machine.describeForReport($0) }.joined(separator: " | "))
        if let configuration = machine.configurationForReport { lines.append("Configuration: " + configuration) }
        lines.append("Scope: \(maximumStates)-state limit · deadlock checking \(checking.checkDeadlock ? "on" : "off")")
        for action in publicActions {
            lines.append("\(action.name)  \(action.verdict) · \(action.detail)")
        }
        self.goals = goals
        description = lines.joined(separator: "\n")
    }
}
