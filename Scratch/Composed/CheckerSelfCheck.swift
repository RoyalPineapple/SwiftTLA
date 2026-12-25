import Foundation
import SwiftTLA
@testable import SwiftTLAEngineModels
import SwiftTLAMacros

/// The composed Checker checked whole: every part wired, on every small graph, against a brute-force answer.
///
/// Out loud: pick a graph of `size` states (which edges, which states are initial, which break the safety claim,
/// which meet the goal, whether a state with no move is a deadlock) and a budget. Play the outer edge for that graph:
/// answer each question the Checker asks, and hand it each state's arrivals in every order, since an author's model
/// may list its moves in any order. When the Checker gives its verdict, compare it with an answer that tries every
/// path.
///
/// What the graphs leave out: two moves between the same states (they reach the same target, so the Checker sees
/// one arrival twice, which `identity` already answers as seen), action names (the edge keeps them; the Checker's
/// trace is states only), views, freezes, constraints and temporal claims (their answers are fixed here: no view,
/// nothing frozen, every state and move allowed, no temporal claims).
@TLAModel
struct CheckerSelfCheck {
    let size: Int
    /// Bit `(s - 1) * size + (t - 1)` is set when state `s` has a move to state `t`.
    let edges: Int
    /// Bit `s - 1` is set when state `s` is initial, breaks the safety claim, or meets the goal.
    let initial: Int
    let bad: Int
    let goal: Int
    /// A state with no move is a deadlock.
    let deadlock: Bool
    let budget: Int

    @Owned private(set) var checker: SwiftTLAEngineModels.Checker
    private(set) var started = false
    /// The Checker's questions, oldest first.
    private(set) var questions: [Question] = []
    /// The arrivals of the state being expanded (of the initial states, when `expanding` is 0) not yet handed over.
    private(set) var arrivals: [Int] = []
    /// The edge owes the Checker its next arrival, or word that there are no more.
    private(set) var choosing = false
    private(set) var expanding = 0
    private(set) var current = 0
    /// The author's state behind each of the Checker's state numbers.
    private(set) var stored: [Int] = []
    /// The author's state of each finding's arrival, and what the Checker said it found.
    private(set) var findingStates: [Int] = []
    /// What the Checker said it found: how many findings, the lead finding's number and the lead stop's state.
    private(set) var findingCount = 0
    private(set) var lead = 0
    private(set) var leadStop = 0
    /// The verdict: 0 before it, then 1 holds, 2 broken, 3 undecided; a broken claim's trace as the author's states.
    private(set) var verdict = 0
    private(set) var trace: [Int] = []
    private(set) var reached = false
    private(set) var searchedAll = false
    private(set) var noInitialStates = false
    private(set) var bug = false

    init(size: Int, edges: Int, initial: Int, bad: Int, goal: Int, deadlock: Bool, budget: Int) {
        self.size = size
        self.edges = edges
        self.initial = initial
        self.bad = bad
        self.goal = goal
        self.deadlock = deadlock
        self.budget = budget
        checker = SwiftTLAEngineModels.Checker(budget: budget, goals: 1, invariants: 1, usesView: false, frozenFields: 0,
                                               shorterStops: false, temporalClaims: 0)
    }

    @Fair @Action mutating func begin() throws {
        try #when(!started)
        try checker.start()
        started = true
    }

    /// Hand over any arrival still owed, in any order.
    @Fair @Action mutating func arrive(@In(1...3) state: Int) throws {
        try #when(choosing && arrivals.contains(state))
        try checker.arrive(changed: FieldSet(members: []), containsGoal: FieldSet(members: []), permitted: true)
        choosing = false
        current = state
        arrivals = arrivals.filter { $0 != state }
    }

    @Fair @Action mutating func noMoreArrivals() throws {
        try #when(choosing && arrivals.isEmpty)
        if expanding == 0 {
            try checker.initialsDone()
        } else {
            try checker.expanded(stoppedWithMoves: false, stoppedWithout: deadlock)
        }
        choosing = false
    }

    /// The Checker's questions the edge answers, as the edge keeps them.
    enum Question: Hashable, Sendable {
        case initialStates, expand(state: Int), checkConstraint, lookUpIdentity, probe, reachability, invariants
        case admitted, nextArrival, confirm(from: Int, to: Int)
    }

    /// Answer the oldest question.
    @Fair @Action mutating func answer() throws {
        try #when(!questions.isEmpty)
        // The answer's own questions join the end of the queue, so the oldest is still first when it is dropped.
        switch questions[0] {
        case .initialStates:
            expanding = 0
            arrivals = (1...size).filter { isInitial($0) }
            choosing = true
        case .expand(let state):
            expanding = stored[state - 1]
            arrivals = (1...size).filter { hasEdge(stored[state - 1], $0) }
            choosing = true
        case .checkConstraint: try checker.constraint(holds: true)
        case .lookUpIdentity: try checker.identity(seen: seenNumber, moved: false)
        case .probe: try checker.probed()
        case .reachability: try checker.observedGoals(found: GoalSet(members: [isGoal(current)]))
        case .invariants: try checker.safety(broken: InvariantSet(members: [isBad(current)]))
        case .admitted:
            stored.append(current)
            choosing = true
        case .nextArrival: choosing = true
        case .confirm(let from, let to): try checker.stepped(taken: hasEdge(stored[from - 1], stored[to - 1]))
        }
        questions.removeFirst()
    }

    /// Questions join the queue; what the Checker reports is kept as the edge reads it.
    @Outputs(of: \Self.checker)
    private mutating func asked(_ output: SwiftTLAEngineModels.Checker.Output) {
        switch output {
        case .initialStates: questions.append(.initialStates)
        case .expand(let state): questions.append(.expand(state: state.number))
        case .checkConstraint: questions.append(.checkConstraint)
        case .lookUpIdentity: questions.append(.lookUpIdentity)
        case .probeTemporal, .temporal: questions.append(.probe)
        case .reachability: questions.append(.reachability)
        case .invariants: questions.append(.invariants)
        case .admitted: questions.append(.admitted)
        case .retained, .skipped: questions.append(.nextArrival)
        case .confirm(let from, let to): questions.append(.confirm(from: from.number, to: to.number))
        case .found: findingStates.append(current)
        case .findings(let found):
            findingCount = found.sources.count
            lead = found.lead
            leadStop = found.leadStop
        // Each finding's trace is confirmed by Replay; the claims read the verdict's lead.
        case .finding, .stopped: break
        case .verdict(let said, let goals):
            reached = goals.reached.members[0]
            searchedAll = goals.searchedAll
            switch said {
            case .holds: verdict = 1
            case .broken(let found):
                verdict = 2
                trace = found.path.map { stored[$0 - 1] }
            case .undecided: verdict = 3
            }
        case .noInitialStates: noInitialStates = true
        case .checkerBug: bug = true
        // The graphs have no temporal claims, so the Checker has nothing to ask about them.
        case .fairness, .temporalClaim, .temporalVerdict: bug = true
        }
    }

    // MARK: The brute-force answer, which reads only the graph and tries every path

    func bit(_ mask: Int, _ index: Int) -> Bool {
        (mask / [1, 2, 4, 8, 16, 32, 64, 128, 256][index]) % 2 == 1
    }

    /// The Checker's number for the current state, or 0 when it is new. The last candidate, one past the stored states,
    /// is always there and stands for "not stored".
    var seenNumber: Int {
        (1...stored.count + 1).filter { $0 > stored.count || stored[$0 - 1] == current }.min()! % (stored.count + 1)
    }

    func isInitial(_ state: Int) -> Bool { bit(initial, state - 1) }
    func isBad(_ state: Int) -> Bool { bit(bad, state - 1) }
    func isGoal(_ state: Int) -> Bool { bit(goal, state - 1) }
    func hasEdge(_ source: Int, _ target: Int) -> Bool { bit(edges, (source - 1) * size + target - 1) }
    func movesFrom(_ state: Int) -> Bool { (1...size).contains { hasEdge(state, $0) } }

    /// A path of exactly `steps` moves, at most two, leads from `source` to `target`. Written out for each length.
    func walks(_ source: Int, _ target: Int, _ steps: Int) -> Bool {
        steps == 0 ? source == target
            : steps == 1 ? hasEdge(source, target)
            : (1...size).contains { middle in hasEdge(source, middle) && hasEdge(middle, target) }
    }

    /// The fewest moves from an initial state to `state`, or -1 when none leads there.
    func distance(_ state: Int) -> Int {
        let from = (1...size).filter { isInitial($0) }
        return from.contains { walks($0, state, 0) } ? 0
            : from.contains { walks($0, state, 1) } ? 1
            : from.contains { walks($0, state, 2) } ? 2 : -1
    }

    func reachable(_ state: Int) -> Bool { distance(state) >= 0 }
    var reachableCount: Int { (1...size).filter { reachable($0) }.count }
    /// A reachable state breaks the claim, or stops with deadlock checked.
    func fails(_ state: Int) -> Bool { reachable(state) && (isBad(state) || deadlock && !movesFrom(state)) }

    // MARK: Claims

    /// The Checker never contradicts itself on a graph the edge plays faithfully.
    @Invariant var neverABug: Bool { !bug }

    /// It says there are no initial states exactly when there are none.
    @Invariant var noInitialStatesRight: Bool { !noInitialStates || initial == 0 }

    /// "Holds" only after storing every reachable state, within the budget, when no reachable state fails.
    @Invariant var holdsRight: Bool {
        verdict != 1 || !(1...size).contains { fails($0) } && stored.count == reachableCount && reachableCount <= budget
    }

    /// "Undecided" only when the reachable states don't fit the budget.
    @Invariant var undecidedRight: Bool { verdict != 3 || reachableCount > budget }

    /// "Broken" only with a trace that is a real path from an initial state. For a finding, the path ends next to the
    /// bad arrival and is a shortest one to it, and without deadlock checking no bad state is nearer. For a stop, it
    /// ends at the stopped state, with deadlock checked.
    @Invariant var brokenRight: Bool {
        verdict != 2 || realPath && (lead > 0 ? leadFindingRight : leadStopRight)
    }

    var realPath: Bool {
        trace.isEmpty || isInitial(trace[0]) && (0..<trace.count - 1).allSatisfy { hasEdge(trace[$0], trace[$0 + 1]) }
    }

    var leadFindingRight: Bool {
        isBad(findingStates[lead - 1])
            && (trace.isEmpty ? isInitial(findingStates[lead - 1])
                : hasEdge(trace[trace.count - 1], findingStates[lead - 1]))
            && distance(findingStates[lead - 1]) == trace.count
            && (deadlock || (1...size).allSatisfy { !(isBad($0) && reachable($0)) || distance($0) >= trace.count })
    }

    var leadStopRight: Bool {
        deadlock && leadStop > 0 && !trace.isEmpty && trace[trace.count - 1] == stored[leadStop - 1]
            && !movesFrom(trace[trace.count - 1])
    }

    /// Every finding is an arrival that breaks the claim, and the Checker counts them as the edge saw them.
    @Invariant var findingsRight: Bool {
        findingStates.allSatisfy { isBad($0) } && (verdict == 0 || findingCount == findingStates.count)
    }

    /// The goal counts as reached only when a reachable state meets it, and as unreached after a full search only
    /// when none does.
    @Invariant var goalsRight: Bool {
        verdict == 0 || (!reached || (1...size).contains { isGoal($0) && reachable($0) })
            && (!searchedAll || reached == (1...size).contains { isGoal($0) && reachable($0) })
    }

    /// Every check ends with an answer.
    @Temporal var answers: TemporalProperty {
        .eventually(verdict > 0 || noInitialStates || bug)
    }
}

/// SELFCHECK=1 checks `CheckerSelfCheck` on every graph of SIZE states (1 by default) with today's checker, and
/// prints the states, the time, and any graph whose claims break.
enum CheckerSelfCheckRun {
    static func run() throws {
        typealias Machine = CheckerSelfCheck.Machine
        let size = Int(ProcessInfo.processInfo.environment["SIZE"] ?? "1") ?? 1
        let masks = 1 << size
        let properties = Set(Machine.Property.allCases).subtracting(
            try Machine.makeMachine(configuration: .init(size: size, edges: 0, initial: 0, bad: 0, goal: 0,
                deadlock: false, budget: 1)).temporalProperties(checking: Set(Machine.Property.allCases)).keys)
        var graphs = 0
        var states = 0
        var largest = 0
        var failed: [String] = []
        let start = Date()
        for edges in 0..<(1 << (size * size)) {
            for initial in 0..<masks {
                for bad in 0..<masks {
                    for goal in 0..<masks {
                        for deadlock in [false, true] {
                            for budget in 1...size {
                                let machine = try Machine.makeMachine(configuration: .init(size: size, edges: edges,
                                    initial: initial, bad: bad, goal: goal, deadlock: deadlock, budget: budget))
                                let found = try todaysCheck([machine], checking: .init(properties: properties,
                                    checkDeadlock: false), budget: 10_000_000)
                                graphs += 1
                                states += found.states
                                largest = max(largest, found.states)
                                if found.kind != "holds" {
                                    failed.append("edges \(edges) initial \(initial) bad \(bad) goal \(goal) "
                                        + "deadlock \(deadlock) budget \(budget): \(found.line) \(found.trace.suffix(3))")
                                }
                            }
                        }
                    }
                }
            }
        }
        print("size \(size): \(graphs) inputs, \(states) states in all, largest \(largest), "
            + String(format: "%.1f s", Date().timeIntervalSince(start)))
        var byClaim: [String: Int] = [:]
        for line in failed { byClaim[String(line.split(separator: "[").dropFirst().first ?? "?"), default: 0] += 1 }
        print("\(failed.count) failed \(byClaim)" + failed.prefix(5).map { "\n  " + $0.prefix(300) }.joined())
    }
}
