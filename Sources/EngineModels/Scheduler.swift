import SwiftTLA
import SwiftTLAMacros

/// Picks which of an actor's ready turns runs next, so that every `@Fair` and `@Fair(.strong)` mark the check assumes
/// holds in the running app.
///
/// ## The rule
///
/// `order` lists the turns, the one that ran longest ago first. The next turn is the first entry of `order` that is
/// ready, and it moves to the back. A ready turn that `order` doesn't hold yet joins at the back before the pick. That
/// one rule, oldest first, gives both kinds of fairness: a turn has at most `order.count - 1` turns ahead of it, and
/// every pick that passes it over moves one of those behind it.
///
/// The order is kept by turn, never by position, and a turn that is gone keeps its place. Owned copies come and go
/// while a model runs, so the number of a turn in reading order changes, and an order kept by number can pass over a
/// strongly fair turn forever. A copy removed and paired again under the same id is the same turn to the check, so an
/// order that forgot it would put it at the back each time it came back, and could pass it over forever too.
/// `SchedulerTests` replays that run (a TLC counterexample from the review of the runtime design): today's
/// `SystemScheduling` order starves the turn, this one runs it.
///
/// ## What the check covers
///
/// A turn is a number from `turns`; the app's turns are the author's model's `_Turn` values. The environment's
/// actions let turns join and leave, and be offered and withdrawn between any two picks, so the check covers every
/// sequence of ready sets over a set of turns that changes. Nothing of the scheduler is in the author's checked
/// state: the author's check tries every ready turn, and this model is checked once, here.
@TLAModel
struct Scheduler {
    /// The number of turns that can exist, numbered from 1. A check binds a few; the app's turns are its models'.
    let count: Int
    var turns: ClosedRange<Int> { 1...count }

    /// The turns, the one that ran longest ago first.
    private(set) var order: [Int] = []

    /// The turns that exist now. Environment.
    private(set) var present: Set<Int> = []
    /// The turns that can run now. Environment.
    private(set) var ready: Set<Int> = []
    /// A single outstanding drain owns all arrivals up to its final quiet check.
    private(set) var reserved = false
    /// The turn the last pick ran, or zero before the first.
    private(set) var ran = 0
    /// For each turn, the picks since it last ran at which it was ready and another turn ran, across its leaving and
    /// joining again.
    private(set) var overtaken: [Int]

    init(count: Int) {
        self.count = count
        overtaken = Array(repeating: 0, count: count)
    }

    // MARK: The rule the app runs

    /// `order` with each turn of `ready` it doesn't hold yet added at the back, in the order given.
    static func joined(_ ready: [Int], to order: [Int]) -> [Int] {
        order + ready.filter { turn in !order.contains(turn) }
    }

    /// The first turn of `order` that is ready, or zero when none is.
    static func next(of ready: [Int], in order: [Int]) -> Int {
        let candidates = order.filter { turn in ready.contains(turn) }
        return candidates.isEmpty ? 0 : candidates[0]
    }

    /// `order` after `turn` ran: it moves to the back, and the others keep their places.
    static func afterRunning(_ turn: Int, in order: [Int]) -> [Int] {
        order.filter { other in other != turn } + [turn]
    }

    enum Wake: String, CaseIterable, Sendable {
        case launch, keep, park
    }

    /// The actor supplies the reservation from its task handle. A fresh arrival
    /// joins the existing drain until that drain has observed quiet.
    static func wake(reserved: Bool, work: Bool) -> Wake {
        work ? (reserved ? Wake.keep : Wake.launch) : Wake.park
    }

    // MARK: The environment

    @Action mutating func join(@In(\Self.turns) turn: Int) throws {
        try #when(!present.contains(turn))
        present.insert(turn)
    }

    @Action mutating func leave(@In(\Self.turns) turn: Int) throws {
        try #when(present.contains(turn))
        present.remove(turn)
        ready.remove(turn)
    }

    @Action mutating func offer(@In(\Self.turns) turn: Int) throws {
        try #when(present.contains(turn) && !ready.contains(turn))
        let request = Self.wake(reserved: reserved, work: true)
        ready.insert(turn)
        if request == Wake.launch { reserved = true }
    }

    @Action mutating func withdraw(@In(\Self.turns) turn: Int) throws {
        try #when(ready.contains(turn))
        ready.remove(turn)
    }

    @Action mutating func park() throws {
        try #when(reserved && Self.wake(reserved: reserved, work: !ready.isEmpty) == Wake.park)
        reserved = false
    }

    // MARK: The pick

    /// The ready turns in the order the model reads them, as the actor offers them.
    var readyInReadingOrder: [Int] { (1..<count + 1).map { turn in turn }.filter { turn in ready.contains(turn) } }

    @Fair @Action mutating func pick() throws {
        try #when(!ready.isEmpty)
        let offered = readyInReadingOrder
        let joinedOrder = Self.joined(offered, to: order)
        let chosen = Self.next(of: offered, in: joinedOrder)
        overtaken = (1..<count + 1).map { turn in
            turn == chosen ? 0 : (ready.contains(turn) ? overtaken[turn - 1] + 1 : overtaken[turn - 1])
        }
        order = Self.afterRunning(chosen, in: joinedOrder)
        ran = chosen
    }

    // MARK: Claims

    @Invariant var readyWorkHasADrain: Bool { ready.isEmpty || reserved }
    @Invariant var anotherArrivalSharesTheDrain: Bool {
        !reserved || Self.wake(reserved: reserved, work: true) == Wake.keep
    }

    /// A turn that leaves keeps its place, so `order` holds every turn that was ever offered, each once.
    @Invariant var orderHoldsEachTurnOnce: Bool { Set(order).count == order.count }

    @Invariant var lastToRunEndsTheOrder: Bool {
        ran == 0 || order[order.count - 1] == ran
    }

    /// Each time another turn runs while this one is ready, a turn ahead of it moves behind it, and nothing joins
    /// ahead of it, also while it is gone. So it is passed over fewer times than there are turns, over its whole life,
    /// whatever the environment does between picks: strong fairness, and weak fairness with it. (A temporal claim
    /// can't say it: strong fairness is an implication between two temporal formulas, which `TemporalProperty` has
    /// no word for, and readiness that no pick sees is no claim on the scheduler.)
    @Invariant var overtakingUsesEarlierPlaces: Bool {
        (0..<order.count).allSatisfy { place in overtaken[order[place] - 1] + place < count }
    }
}
