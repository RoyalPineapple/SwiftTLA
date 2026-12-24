@testable import SwiftTLA
import SwiftTLAMacros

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

/// The outer edge of the composed `Checker`: it runs the author's model, keeps the states and the seen table, and
/// answers the Checker's questions. It decides nothing.
private struct ComposedRun<Machine: StateMachine> {
    typealias Output = SwiftTLA.Checker.Machine.Output
    var stored: [Machine] = []
    var ids: [Machine.Snapshot: Int] = [:]
    var levels: [Int] = []
    var edges = 0
    var sends = 0
    var verdict: Output?
    var trace: [Machine.Snapshot] = []
    var violated: [Machine.Property] = []

    init(_ initial: [Machine], budget: Int, checkDeadlock: Bool) throws {
        let properties = Set(Machine.Property.allCases)
        var checker = try SwiftTLA.Checker.Machine.makeMachine(configuration: .init(budget: budget))
        var pending: [Output] = []
        var arrivals: [Machine] = []
        var current: Machine?
        var level = 1
        var expanding = 0
        var lastViolation: [Machine.Property] = []
        func send(_ action: SwiftTLA.Checker.Machine.Action) throws {
            sends += 1
            pending += try checker.send(action)
        }
        func nextArrival() throws {
            if arrivals.isEmpty {
                current = nil
                if expanding == 0 {
                    try send(.initialsDone)
                } else {
                    let source = stored[expanding - 1]
                    try send(.expanded(stopped: checkDeadlock && (try source.successors().isEmpty)
                        && (try source._isStopped(hasSuccessor: false))))
                }
            } else {
                current = arrivals.removeFirst()
                var permitted = true
                if expanding > 0 {
                    var context = CheckingContext(registers: try stored[expanding - 1].initialCheckingRegisters())
                    permitted = try stored[expanding - 1].satisfiesActionConstraint(to: current!, checking: &context)
                }
                try send(.arrive(frozen: false, permitted: permitted))
            }
        }
        try send(.start)
        while !pending.isEmpty {
            let output = pending.removeFirst()
            switch output {
            case .initialStates:
                arrivals = initial
                try nextArrival()
            case .expand(let id):
                let state = id.number
                expanding = state
                level = levels[state - 1] + 1
                arrivals = try stored[state - 1].successors().map(\.machine)
                try nextArrival()
            case .checkConstraint: try send(.constraint(holds: try current!.satisfiesStateConstraint()))
            case .lookUpIdentity: try send(.identity(seen: ids[current!.snapshot] ?? 0, moved: false))
            case .probeTemporal, .temporal: try send(.probed)
            case .reachability:
                try send(.observedGoal(found: !(try current!.matchedReachabilityProperties(checking: properties)).isEmpty))
            case .invariants:
                lastViolation = try current!.violatedInvariants(checking: properties, atLevel: level)
                try send(.safety(violation: !lastViolation.isEmpty))
            case .admitted(let id):
                let state = id.number
                stored.append(current!)
                ids[current!.snapshot] = state
                levels.append(level)
                if expanding > 0 { edges += 1 }
                try nextArrival()
            case .retained:
                if expanding > 0 { edges += 1 }
                try nextArrival()
            case .skipped: try nextArrival()
            case .confirm(let from, let to):
                let target = stored[to.number - 1].snapshot
                try send(.stepped(taken: try stored[from.number - 1].successors().contains {
                    $0.machine.snapshot == target
                }))
            case .broken(let found), .goal(let found):
                verdict = output
                trace = found.path.map { stored[$0 - 1].snapshot } + [current!.snapshot]
                violated = lastViolation
            case .deadlock(let found):
                verdict = output
                trace = found.path.map { stored[$0 - 1].snapshot }
            case .holds, .undecided, .noInitialStates, .checkerBug:
                verdict = output
            }
        }
    }
}

/// Today's checker on the same model, in the same words.
private func todaysCheck<Machine: StateMachine>(_ machines: [Machine], checkDeadlock: Bool) throws -> String {
    let report = try CheckReport(initial: machines, checking: .init(properties: Set(Machine.Property.allCases),
        checkDeadlock: checkDeadlock, stateComparison: nil), maximumStates: 1_000, behavior: .specification,
        fairness: nil, search: (identity: .fullSnapshot, viewOperator: nil,
                                run: ReachabilityGraph.search(machines, maximumStates: 1_000)))
    switch report.outcome {
    case .exhausted(let graph): return "holds, \(graph.stateCount) states, \(graph.edgeCount) edges"
    case .counterexample(let found):
        return "\(found.violations), trace \(found.trace.map { "\($0.state)" }.joined(separator: " -> "))"
    case .incomplete: return "incomplete"
    }
}

private func composedCheck<Machine: StateMachine>(_ machines: [Machine], checkDeadlock: Bool) throws -> String {
    let run = try ComposedRun(machines, budget: 1_000, checkDeadlock: checkDeadlock)
    let verdict = run.verdict.map { "\($0)" } ?? "no verdict"
    return "\(verdict), \(run.stored.count) states, \(run.edges) edges, \(run.sends) sends, violated \(run.violated), "
        + "trace \(run.trace.map { "\($0)" }.joined(separator: " -> "))"
}

enum ComposedFirstRun {

    static func run() throws {
        func pair<Machine: StateMachine>(_ machines: [Machine]) throws -> (String, String) {
            (try todaysCheck(machines, checkDeadlock: true), try composedCheck(machines, checkDeadlock: true))
        }
        let models: [(String, () throws -> (String, String))] = [
            ("ComposedCountToThree", { try pair([try ComposedCountToThree.Machine.makeMachine()]) }),
            ("ComposedSmallCounter", { try pair([try ComposedSmallCounter.Machine.makeMachine()]) }),
            ("ComposedStuckCounter", { try pair([try ComposedStuckCounter.Machine.makeMachine()]) }),
            ("ComposedActionConstrained", { try pair(try ComposedActionConstrained.Machine.initialMachines()) }),
            ("ComposedStateConstrained", { try pair(try ComposedStateConstrained.Machine.initialMachines()) }),
            ("ComposedManyStarts", { try pair(try ComposedManyStarts.Machine.initialMachines()) })
        ]
        for (name, run) in models {
            let (today, composed) = try run()
            print("\(name)\n  today:    \(today)\n  composed: \(composed)")
        }
    }
}
