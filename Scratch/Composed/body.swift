import Foundation
@testable import SwiftTLA
@testable import ParityModels
import SwiftTLAMacros
#if canImport(PortRegistry)
import PortRegistry
import UpstreamParity
#endif

/// A process counts to 3; the action constraint follows only steps that end at 1 or below. (Today's
/// ActionConstrainedCounter.)
@TLAModel
struct ComposedActionConstrained {
    private(set) var count: Int = 0

    @Process
    private static func run() async throws {
        while true {
            try await advance()
        }
    }

    @Step private mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }

    @ActionConstraint func allowed(next: Self) -> Bool { next.count <= 1 }
    @Invariant var belowTwo: Bool { count < 2 }
}

/// Counts up to six and resets; the state constraint keeps only states at four or below.
@TLAModel
struct ComposedStateConstrained {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 6)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Constraint var small: Bool { count <= 4 }
    @Invariant var belowSix: Bool { count < 6 }
}

/// Starts anywhere from 0 to 2 and steps by two up to 6; 5 breaks its invariant.
@TLAModel
struct ComposedManyStarts {
    private(set) var count = #anyOf([0, 1, 2])

    @Action mutating func up() throws {
        try #when(count < 5)
        count += 2
    }

    @Invariant var notFive: Bool { count != 5 }
}

/// Counts up to five and can reset; three breaks its invariant.
@TLAModel
struct ComposedCountToThree {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 5)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var belowThree: Bool { count < 3 }
}

/// Counts up to four and can reset; every claim holds.
@TLAModel
struct ComposedSmallCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 4)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var withinFour: Bool { count <= 4 }
}

/// Counts up to two and then can do nothing: a deadlock.
@TLAModel
struct ComposedStuckCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 2)
        count += 1
    }

    @Invariant var withinTwo: Bool { count <= 2 }
}

/// Two counters that each climb to 149 in either order: 22,500 states and 44,700 edges, for a first speed number.
@TLAModel
struct ComposedGrid {
    private(set) var x: Int = 0
    private(set) var y: Int = 0

    @Action mutating func right() throws {
        try #when(x < 149)
        x += 1
    }

    @Action mutating func up() throws {
        try #when(y < 149)
        y += 1
    }

    @Invariant var inside: Bool { x + y <= 298 }
}

/// The side-by-side runs call the library's composed Checker edge.
typealias ComposedRun = ComposedCheck

/// What a check found, in words both checkers can fill in. Counts are compared only when the search finished.
struct Finding: Equatable {
    var kind: String
    var states = 0
    var edges = 0
    var violated: [String] = []
    var trace: [String] = []
    var seconds = 0.0

    static func == (a: Self, b: Self) -> Bool {
        a.kind == b.kind && a.violated == b.violated && a.trace == b.trace
            && (a.kind != "holds" || (a.states == b.states && a.edges == b.edges))
    }

    var sends = 0

    var line: String {
        kind + (kind == "holds" ? ", \(states) states, \(edges) edges" : "")
            + (violated.isEmpty ? "" : " \(violated)") + (trace.isEmpty ? "" : ", trace of \(trace.count)")
    }
}

func todaysCheck<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>,
                                                budget: Int) throws -> Finding {
    let start = Date()
    let report = try CheckReport(initial: machines, checking: checking, maximumStates: budget, behavior: .specification,
        fairness: nil, search: (identity: .fullSnapshot, viewOperator: nil,
                                run: ReachabilityGraph.search(machines, maximumStates: budget)))
    var found: Finding
    switch report.outcome {
    case .exhausted(let graph): found = Finding(kind: "holds", states: graph.stateCount, edges: graph.edgeCount)
    case .counterexample(let example):
        let deadlock = example.violations.contains(.deadlock)
        found = Finding(kind: deadlock ? "deadlock" : "broken")
        found.violated = example.violations.compactMap {
            if case .invariant(let property) = $0 { return "\(property)" } else { return nil }
        }.sorted()
        found.trace = example.trace.map { "\($0.state)" }
    case .incomplete: found = Finding(kind: "undecided")
    }
    found.seconds = Date().timeIntervalSince(start)
    return found
}

private func composedCheck<Machine: StateMachine>(_ machines: [Machine], checking: ModelChecks<Machine.Property>,
                                                  budget: Int) throws -> Finding {
    let start = Date()
    let run = try ComposedRun(machines, properties: checking.properties, budget: budget,
                              checkDeadlock: checking.checkDeadlock, freeze: checking.globalFreeze)
    var found = Finding(kind: "no verdict", states: run.stored.count, edges: run.edges)
    if let verdict = run.verdict { found.kind = verdict }
    found.sends = run.sends
    found.violated = run.violated.map { "\($0)" }.sorted()
    found.trace = run.trace.map { "\($0.snapshot)" }
    found.seconds = Date().timeIntervalSince(start)
    return found
}

/// Every model with only safety claims, checked by both; prints the differences and how many match.
enum ComposedFirstRun {
    static let budget = Int(ProcessInfo.processInfo.environment["BUDGET"] ?? "") ?? 50_000

    /// With `strict`, each model goes through the strict claim-by-claim comparison instead.
    static func run(strict tally: inout StrictTally?) throws {
        var strict = tally
        defer { tally = strict }
        var matched = 0, differ = 0, skipped: [String] = []
        var todayTime = 0.0, composedTime = 0.0
        func compare<Machine: StateMachine>(_ name: String, _ machines: [Machine],
                                            _ checking: ModelChecks<Machine.Property>,
                                            identify: ((Machine, Int) throws -> AnyHashable)? = nil,
                                            report: (() throws -> CheckReport<Machine>)? = nil,
                                            fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]? = nil) throws {
            if StructSide.on { return StructSide.compare(name, machines, budget: budget) }
            if Reports.on { return Reports.tally.compare(name, machines, checking: checking.properties, budget: budget) }
            if strict != nil {
                return try strict!.compare(name, machines, checking: checking, budget: budget, identify: identify,
                                           report: report, fairness: fairness)
            }
            let today = try todaysCheck(machines, checking: checking, budget: budget)
            let composed = try composedCheck(machines, checking: checking, budget: budget)
            if ProcessInfo.processInfo.environment["SENDS"] != nil {
                print("\(name): \(composed.sends) sends for \(composed.states) states")
            }
            todayTime += today.seconds
            composedTime += composed.seconds
            if today == composed {
                matched += 1
            } else {
                differ += 1
                print("DIFFERS \(name)\n  today:    \(today.line)\n  composed: \(composed.line)")
            }
        }
        func own<Machine: StateMachine>(_ machines: [Machine]) throws {
            try compare(Machine._modelDeclarationName, machines,
                        .init(properties: Set(Machine.Property.allCases), checkDeadlock: true))
        }
        try own([try ComposedCountToThree.Machine.makeMachine()])
        try own([try ComposedSmallCounter.Machine.makeMachine()])
        try own([try ComposedStuckCounter.Machine.makeMachine()])
        try own(try ComposedActionConstrained.Machine.initialMachines())
        try own(try ComposedStateConstrained.Machine.initialMachines())
        try own(try ComposedManyStarts.Machine.initialMachines())
        func scenario<Scenario: ModelValidationScenario>(_ scenario: Scenario, port: String) throws {
            let name = "\(port)/\(scenario.name)"
            let machines = try scenario.initialMachines()
            guard let first = machines.first else { return skipped.append("\(name) (no starts)") }
            var reasons: [String] = []
            // A decisive check searches every state as an exhaustive one does; only random runs are left out.
            if case .simulation = scenario.checkingMode { reasons.append("random runs") }
            // The strict comparison takes views, fairness and temporal claims too: today's report decides them.
            if scenario.usesView && strict == nil { reasons.append("view") }
            if scenario.selectedFairnessProfileName != nil && strict == nil { reasons.append("fairness") }
            if scenario.usesSampledInitialStates { reasons.append("sampled starts") }
            if strict == nil, !(try first.temporalProperties(checking: scenario.checking.properties)).isEmpty {
                reasons.append("temporal")
            }
            guard reasons.isEmpty else { return skipped.append("\(name) (\(reasons.joined(separator: ", ")))") }
            let identify: ((Scenario.Machine, Int) throws -> AnyHashable)? = scenario.usesView ? { machine, level in
                AnyHashable(try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: level))
            } : nil
            try compare(name, machines, scenario.checking, identify: identify,
                        report: { try scenario.checkReport(initial: machines, maximumStates: budget) },
                        // Initial and next alone promises no fairness: a behavior may stop anywhere.
                        fairness: scenario.behavior == .specification ? try scenario.fairnessConditions(on: first) : [])
        }
        let only = ProcessInfo.processInfo.environment["ONLY"]
        // The validation models the parity corpus registers (ModelValidationCorpus.swift), in its order.
        let corpus: [(String, () throws -> Void)] = [
            ("OrderedCallChecks", { for each in [OrderedCallChecks.complete] { try scenario(each, port: "OrderedCallChecks") } }),
            ("ConfiguredCounter", { for one in try ConfiguredCounter.scenarios() { try scenario(one, port: "ConfiguredCounter") } }),
            ("ConfiguredProcessMachine", { for one in try ConfiguredProcessMachine.scenarios() { try scenario(one, port: "ConfiguredProcessMachine") } }),
            ("WeaklyFairConfiguredProcessMachine", { for one in try WeaklyFairConfiguredProcessMachine.scenarios() { try scenario(one, port: "WeaklyFairConfiguredProcessMachine") } }),
            ("StronglyFairConfiguredProcessMachine", { for one in try StronglyFairConfiguredProcessMachine.scenarios() { try scenario(one, port: "StronglyFairConfiguredProcessMachine") } }),
            ("ConstantStateClaims", { for one in try ConstantStateClaims.scenarios() { try scenario(one, port: "ConstantStateClaims") } }),
            ("LabelledPropertyClaims", { for one in try LabelledPropertyClaims.scenarios() { try scenario(one, port: "LabelledPropertyClaims") } }),
            ("ParameterizedAtomicSteps", { for one in try ParameterizedAtomicSteps.scenarios() { try scenario(one, port: "ParameterizedAtomicSteps") } }),
            ("ScopedReachabilityClaims", { for one in try ScopedReachabilityClaims.scenarios() { try scenario(one, port: "ScopedReachabilityClaims") } }),
            ("IndependentAtomicSteps", { for one in try IndependentAtomicSteps.scenarios() { try scenario(one, port: "IndependentAtomicSteps") } }),
            ("ConfiguredDictionaryValues", { for one in try ConfiguredDictionaryValues.scenarios() { try scenario(one, port: "ConfiguredDictionaryValues") } }),
            ("NonEmptySubsetSelectionModel", { for one in try NonEmptySubsetSelectionModel.scenarios() { try scenario(one, port: "NonEmptySubsetSelectionModel") } }),
            ("RecordUnionOrderingModel", { for one in try RecordUnionOrderingModel.scenarios() { try scenario(one, port: "RecordUnionOrderingModel") } }),
            ("RecordUnionFieldDomainModel", { for one in try RecordUnionFieldDomainModel.scenarios() { try scenario(one, port: "RecordUnionFieldDomainModel") } }),
            ("RecordUnionSentinelModel", { for one in try RecordUnionSentinelModel.scenarios() { try scenario(one, port: "RecordUnionSentinelModel") } }),
            ("ScopedTemporalClaims", { for one in try ScopedTemporalClaims.scenarios() { try scenario(one, port: "ScopedTemporalClaims") } }),
            ("MixedStepComposition", { for one in try MixedStepComposition.scenarios() { try scenario(one, port: "MixedStepComposition") } }),
            ("RecursiveStep", { for one in try RecursiveStep.scenarios() { try scenario(one, port: "RecursiveStep") } }),
            ("RefinementScenarioCounter", { for one in try RefinementScenarioCounter.scenarios() { try scenario(one, port: "RefinementScenarioCounter") } }),
            ("ParameterizedRefinementCounter", { for one in try ParameterizedRefinementCounter.scenarios() { try scenario(one, port: "ParameterizedRefinementCounter") } }),
            ("RecurringPopulation", { for one in try RecurringPopulation.scenarios() { try scenario(one, port: "RecurringPopulation") } }),
            ("ConditionalTemporalClaims", { for one in try ConditionalTemporalClaims.scenarios() { try scenario(one, port: "ConditionalTemporalClaims") } }),
            ("TransitionPropertyClaims", { for one in try TransitionPropertyClaims.scenarios() { try scenario(one, port: "TransitionPropertyClaims") } }),
            ("SelectedChecksModel", { for one in try SelectedChecksModel.scenarios() { try scenario(one, port: "SelectedChecksModel") } }),
            ("UnselectedPredicateModel", { for one in try UnselectedPredicateModel.scenarios() { try scenario(one, port: "UnselectedPredicateModel") } })
        ]
        for (name, run) in corpus where only == nil || name == only {
            do {
                try run()
            } catch {
                differ += 1
                print("FAILED \(name): \(error)")
            }
        }
        if only == nil || only == "ReportCommandHistory" {
            try scenario(CheckRequest<ReportCommandHistory.Machine>("byPhase", checking: [.historyBelowTwo], deadlock: nil,
                                                                    view: "phaseKey"), port: "ReportCommandHistory")
        }
        if only == nil || only == "ComposedGrid" { try own([try ComposedGrid.Machine.makeMachine()]) }
        // PORTS=all (or PORTS=id,id) adds the upstream ports (built with SWIFTTLA_UPSTREAM_EXAMPLES=1).
        #if canImport(PortRegistry)
        if let ports = ProcessInfo.processInfo.environment["PORTS"] {
            let picked = Set(ports.split(separator: ",").map(String.init))
            let after = ProcessInfo.processInfo.environment["AFTER"]
            var started = after == nil
            for port in publishedPorts().models where picked.contains(port.id) || picked.contains("all") {
                // AFTER=id resumes a run after that port.
                if !started { started = port.id == after; continue }
                print("port \(port.id)")
                do {
                    for each in try port.scenarios() { try scenario(each, port: port.id) }
                } catch {
                    differ += 1
                    print("FAILED \(port.id): \(error)")
                }
            }
        }
        #endif
        print("\(matched) match, \(differ) differ, \(skipped.count) skipped (liveness, fairness, views and the like)")
        print(String(format: "time: today %.2f s, composed %.2f s", todayTime, composedTime))
        if ProcessInfo.processInfo.environment["SKIPPED"] != nil { print(skipped.joined(separator: "\n")) }
    }
}

/// The engine's own models checked by today's checker, each alone: their claims must hold, and nothing may trap.
/// SELF=1 runs this instead of the side-by-side run.
enum SelfCheck {
    static func run() throws {
        for usesView in [false, true] {
            for stopOnViolation in [false, true] {
                for stopOnReachability in [false, true] {
                    typealias Machine = SwiftTLA.ArrivalReview.Machine
                    let machine = try Machine.makeMachine(configuration: .init(usesView: usesView,
                        stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability))
                    let found = try todaysCheck([machine], checking: .init(properties: Set(Machine.Property.allCases),
                        checkDeadlock: false), budget: 1_000_000)
                    print("ArrivalReview view \(usesView) stopOnViolation \(stopOnViolation) "
                        + "stopOnReachability \(stopOnReachability): \(found.line)")
                }
            }
        }
        for budget in [1, 2] {
            for temporalClaims in [false, true] {
                // Without a freeze or shorter stops, and with both.
                for frozenFields in [0, 1] {
                    typealias Machine = SwiftTLA.Checker.Machine
                    let machines = try Machine.initialMachines(configuration: .init(budget: budget, goals: 1,
                        invariants: 1, usesView: false, frozenFields: frozenFields, shorterStops: frozenFields == 1,
                        temporalClaims: temporalClaims ? 1 : 0))
                    let found = try todaysCheck(machines, checking: .init(properties: Set(Machine.Property.allCases),
                        checkDeadlock: false), budget: 2_000_000)
                    print("Checker budget \(budget) temporalClaims \(temporalClaims) frozenFields \(frozenFields) "
                        + "shorterStops \(frozenFields == 1): \(found.line)")
                }
            }
        }
    }
}

