import SwiftTLA

package enum ScenarioExpectationError: Error, Equatable, Sendable {
    case unexpectedOutcome(check: ModelCheck, expected: ValidationExpectation, actual: PropertyResult)
    case graphDifference(GraphComparison)
    case checkDifference(PropertyComparison)
}

package enum NativeScenarioResult: Sendable {
    case exhausted(NativeModelRun)
    case counterexample(NativeCounterexampleRun)

    package var rendered: any GraphSpecification {
        switch self {
        case .exhausted(let run): run.rendered
        case .counterexample(let run): run.rendered
        }
    }

    package var checks: ModelCheckResults {
        switch self {
        case .exhausted(let run): run.checks
        case .counterexample(let run): run.checks
        }
    }

    package var graph: GraphRun? {
        if case .exhausted(let run) = self { return run.graph }
        return nil
    }
}

package struct NativeScenarioRun: Sendable {
    package let name: String
    package let native: NativeScenarioResult
    package let expectations: [String: ValidationExpectation]
    package let deadlockExpectation: ValidationExpectation?
    package let coverage: ScenarioCheckCoverage

    package init<Scenario: ModelValidationScenario>(_ scenario: Scenario, rendered supplied: (any GraphSpecification)? = nil, maximumStates: Int) throws {
        if case .simulation = scenario.checkingMode {
            throw NativeValidationRunnerError.unavailable("simulation requires sampled validation")
        }
        let rendered = try renderCorpusValidation(scenario, rendered: supplied)
        let checkCoverage = try ScenarioCheckCoverage(scenario)
        let names = scenario.formalPropertyNames
        let bindings = scenario.expectations.map { (names[$0.key]!, $0.value) }
        guard !scenario.name.isEmpty, Set(bindings.map(\.0)).count == bindings.count,
              Set(bindings.map(\.0)) == rendered.checkNames,
              (scenario.deadlockExpectation != nil) == rendered.checksDeadlock else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "scenario check coverage")
        }
        name = scenario.name
        expectations = Dictionary(uniqueKeysWithValues: bindings)
        deadlockExpectation = scenario.deadlockExpectation
        coverage = checkCoverage
        let initial = try scenario.initialMachines()
        let fairness = scenario.behavior == .specification
            ? try initial.first.map { try scenario.fairnessConditions(on: $0) } : nil
        let search = scenario.usesView
            ? scenario.search(initial, maximumStates: maximumStates)
            : ReachabilityGraph.search(initial, maximumStates: maximumStates)
        switch try ReachabilityGraph.check(initialMachines: initial, maximumStates: maximumStates,
            checking: scenario.checking, behavior: scenario.behavior, fairness: fairness, search: search) {
        case .exhausted(let graph):
            native = .exhausted(try NativeModelRun(graph, rendered: rendered, viewStarts: scenario.usesView ? initial : nil))
        case .counterexample(let result):
            if scenario.usesView {
                guard let start = initial.first(where: { $0.snapshot == result.trace.first?.state }) else {
                    throw ExplorationError.replayMismatch(step: 0)
                }
                // VIEW merges states, so each reported step must still be a real successor of the complete state.
                var current = start
                for step in result.transitions {
                    guard let action = step.action, let next = try current.successor(for: action, matching: step.after) else {
                        throw ExplorationError.replayMismatch(step: step.id)
                    }
                    current = next
                }
            }
            native = .counterexample(try NativeCounterexampleRun(result, initialMachines: initial,
                rendered: rendered, maximumStates: maximumStates))
        }
    }

    package func validateExpectations() throws {
        for (name, expected) in expectations.sorted(by: { $0.key < $1.key }) {
            guard let actual = native.checks.properties[name] else {
                throw EvidenceFormatError.invalidField(record: self.name, field: "missing scenario result: \(name)")
            }
            if case .counterexample = native, actual == .unavailable { continue }
            guard expected.accepts(actual) else {
                throw ScenarioExpectationError.unexpectedOutcome(check: .property(name), expected: expected, actual: actual)
            }
        }
        if let expected = deadlockExpectation {
            guard let actual = native.checks.deadlock else {
                throw EvidenceFormatError.invalidField(record: name, field: "missing scenario deadlock result")
            }
            if case .counterexample = native, actual == .unavailable { return }
            guard expected.accepts(actual) else {
                throw ScenarioExpectationError.unexpectedOutcome(check: .deadlock, expected: expected, actual: actual)
            }
        }
    }

    package func validateComparison(_ graph: GraphComparison, checks: [PropertyComparison]) throws {
        guard case .exhausted(let run) = native else {
            throw EvidenceFormatError.invalidField(record: name, field: "counterexample is not a complete graph")
        }
        guard !run.graph.usesView else {
            throw EvidenceFormatError.invalidField(record: name, field: "comparison requires a complete graph of full snapshots")
        }
        let expectedPaths = Set(expectations.keys.map { ModelCheck.property($0).artifactPath })
            .union(deadlockExpectation == nil ? [] : [ModelCheck.deadlock.artifactPath])
        guard checks.count == expectedPaths.count, Set(checks.map { $0.check.artifactPath }) == expectedPaths else {
            throw EvidenceFormatError.invalidField(record: name, field: "scenario comparison coverage")
        }
        guard graph.matches else { throw ScenarioExpectationError.graphDifference(graph) }
        try validateExpectations()
        for comparison in checks {
            let expected: ValidationExpectation?
            let actual: PropertyResult?
            switch comparison.check {
            case .property(let property):
                expected = expectations[property]
                actual = native.checks.properties[property]
            case .deadlock:
                expected = deadlockExpectation
                actual = native.checks.deadlock
            }
            guard comparison.status == .exact, comparison.swiftResult == actual,
                  expected?.accepts(comparison.tlcResult) == true else {
                throw ScenarioExpectationError.checkDifference(comparison)
            }
        }
    }

    package func validateCounterexample(_ comparison: PropertyComparison) throws {
        guard case .counterexample = native else {
            throw EvidenceFormatError.invalidField(record: name, field: "expected a decisive result")
        }
        try validateExpectations()
        let expected: ValidationExpectation?
        let actual: PropertyResult?
        switch comparison.check {
        case .property(let name):
            expected = expectations[name]
            actual = native.checks.properties[name]
        case .deadlock:
            expected = deadlockExpectation
            actual = native.checks.deadlock
        }
        guard comparison.status == .exact, comparison.swiftResult == actual,
              case .violated = comparison.tlcResult, expected == .violated else {
            throw ScenarioExpectationError.checkDifference(comparison)
        }
    }

    package func validateReachability(_ comparison: PropertyComparison) throws {
        guard case .counterexample = native,
              case .property(let name) = comparison.check,
              native.rendered.reachabilityNames.contains(name),
              comparison.status == .exact,
              case .reached = comparison.swiftResult,
              case .reached = comparison.tlcResult,
              expectations[name]?.accepts(comparison.swiftResult) == true else {
            throw ScenarioExpectationError.checkDifference(comparison)
        }
    }
}
