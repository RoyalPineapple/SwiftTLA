import SwiftTLA
import SwiftTLAMacros

/// The decision of the runtime's fair process scheduler: which process member takes the next step.
///
/// The runtime takes every process step itself (`FairProcessScheduler`). Processes are numbered
/// `1...count`. The model holds the order in which they last ran and lets the environment enable and
/// disable each process in any way, at any time, as the steps of the user's model and the actions an app
/// sends do. One step, `pick`, chooses the process to run, under one of two rules:
///
/// - Round robin (`oldestFirst == false`), for weak fairness: the first enabled process after the one
///   that ran last, in cyclic order of number.
/// - Oldest first (`oldestFirst == true`), for strong fairness: the enabled process that ran longest ago.
///
/// Both rules are one function, `nextToRun(order:enabled:oldestFirst:)`. `pick` calls it, and the runtime calls
/// the same function in the generated copy of this model, so the choice the checker checks is the choice
/// the runtime makes. The choice depends only on the order and the enabled set: it is deterministic, and a
/// replay that starts from the same order and sees the same enabled sets makes the same picks.
///
/// What each rule gives, with weak fairness of `pick` (the runtime's loop never stops while a process is
/// enabled, so it discharges that assumption):
///
/// - Both rules: a process that stays enabled runs (`enabledProcessRuns`). Each pick that passes it over
///   chooses a process between the last one to run and it, cyclically for round robin and in the order for
///   oldest first, so it runs within `count` picks. That is TLA+ weak fairness of each process.
/// - Oldest first: a process that is enabled at a pick and passed over moves one place nearer the front of
///   the order, and no pick moves it back until it runs. So it is passed over at most `count - 1` times
///   between two of its runs (`boundedOvertaking`). That is a safety property about picks, and it is what
///   this rule gives exactly: a process enabled at infinitely many picks runs infinitely often.
///   It is TLA+ strong fairness of each process (enabled infinitely often, in states, implies run
///   infinitely often) only under an assumption about the environment: every state in which a process is
///   enabled is followed by a pick, not by an environment step. The runtime meets it when it runs the
///   process steps until none is enabled before it takes the next action an app sends, because then only
///   process steps change enabledness while a process is enabled, and each of those steps is a pick. If an
///   action could arrive while a process is enabled, it could disable that process before every pick, and no
///   scheduler could run it.
/// - Round robin does not bound overtaking from three processes on: the environment can disable a process
///   exactly at the picks that would reach it. So round robin gives weak fairness, not strong.
///
/// The temporal claims cannot state "enabled at infinitely many picks implies runs infinitely often"
/// directly: a `TemporalProperty` has no implication between temporal formulas. The bounded overtaking
/// invariant is the stronger safety form of that claim, and needs no fairness at all.
///
/// `ran` and `overtaken` exist for the claims; the runtime keeps only the order. No other engine model decides
/// which of several enabled steps runs: the exploration and simulation models leave that choice to their driver.
@TLAModel
struct FairScheduling {
    /// The number of processes. A check instance binds a small value; the runtime binds its own.
    let count: Int
    /// The rule: oldest first (strong fairness) when true, round robin (weak fairness) when false.
    let oldestFirst: Bool

    var processes: ClosedRange<Int> { 1...count }

    /// Every process once: the one that ran longest ago first, the one that ran last at the end.
    /// It starts in order of number, so round robin starts at process 1.
    private(set) var order: [Int]
    /// The processes whose step is enabled.
    private(set) var enabled: Set<Int> = []
    /// The process the last pick chose, or zero before the first pick.
    private(set) var ran: Int = 0
    /// For each process, the picks since it last ran at which it was enabled and another process ran,
    /// counted up to `count`.
    private(set) var overtaken: [Int]

    init(count: Int, oldestFirst: Bool) {
        self.count = count
        self.oldestFirst = oldestFirst
        order = (1..<count + 1).map { process in process }
        overtaken = Array(repeating: 0, count: count)
    }

    /// The process that runs next. `order` holds each process once; `enabled` holds at least one of them.
    ///
    /// Oldest first takes the first enabled process of `order`. Round robin takes the first enabled process
    /// of the numbers after the last one to run, `order[order.count - 1]`, taken cyclically.
    static func nextToRun(order: [Int], enabled: Set<Int>, oldestFirst: Bool) -> Int {
        let last = order[order.count - 1]
        let queue = oldestFirst ? order : (1..<order.count + 1).map { offset in (last + offset - 1) % order.count + 1 }
        let ready = queue.filter { process in enabled.contains(process) }
        return ready[0]
    }

    /// `order` after `process` ran: it moves to the end, and the others keep their order.
    static func afterRunning(_ process: Int, in order: [Int]) -> [Int] {
        order.filter { other in other != process } + [process]
    }

    @Assumption var someProcess: Bool { count > 0 }

    @Action("enable") mutating func enable(@In(\Self.processes) process: Int) throws {
        try require(!enabled.contains(process))
        enabled.insert(process)
    }

    @Action("disable") mutating func disable(@In(\Self.processes) process: Int) throws {
        try require(enabled.contains(process))
        enabled.remove(process)
    }

    @Fair @Action("pick") mutating func pick() throws {
        try require(!enabled.isEmpty)
        let chosen = Self.nextToRun(order: order, enabled: enabled, oldestFirst: oldestFirst)
        overtaken = (1..<count + 1).map { process in
            process == chosen ? 0
                : (enabled.contains(process) && overtaken[process - 1] < count
                    ? overtaken[process - 1] + 1 : overtaken[process - 1])
        }
        order = Self.afterRunning(chosen, in: order)
        ran = chosen
    }

    @Invariant("orderIsPermutation") var orderIsPermutation: Bool {
        order.count == count && processes.allSatisfy { process in order.contains(process) }
    }

    // `pick` runs the process this function names in the same state, so it holds of every pick.
    @Invariant("onlyAnEnabledProcessIsPicked") var onlyAnEnabledProcessIsPicked: Bool {
        enabled.isEmpty || enabled.contains(Self.nextToRun(order: order, enabled: enabled, oldestFirst: oldestFirst))
    }

    @Invariant("lastToRunEndsTheOrder") var lastToRunEndsTheOrder: Bool {
        ran == 0 || order[count - 1] == ran
    }

    @Invariant("boundedOvertaking") var boundedOvertaking: Bool {
        !oldestFirst || overtaken.allSatisfy { times in times < count }
    }

    // Weak fairness of each process: one that stays enabled runs. Needs weak fairness of `pick`.
    @Temporal("enabledProcessRuns") func enabledProcessRuns(@In(\Self.processes) process: Int) -> TemporalProperty {
        .leadsTo(enabled.contains(process), ran == process || !enabled.contains(process))
    }
}
