import SwiftTLA
import SwiftTLAMacros

/// Picks which of an actor's ready turns runs next, so that every `@Fair` and `@Fair(.strong)` mark the check assumes
/// holds in the running app.
///
/// ## The rule
///
/// `order` lists the turns, the one that ran longest ago first. The next turn is the first entry of `order` that is
/// ready, and it moves to the back. A present turn keeps its age while it is disabled. A departed lifetime loses
/// its place, even if a new copy later reuses the same application key. A turn can be passed over at most
/// `count - 1` times while ready because every turn that passes it moves behind it.
///
/// Positions in a holder's reading order may change as siblings come and go. The caller supplies the same
/// identity for a continuing turn even when its physical position changes.
///
/// ## What the check covers
///
/// A turn is a number from `turns`; the app's turns are the author's model's `_Turn` values. The environment's
/// actions let turns join and leave, and be offered and withdrawn between any two picks, so the check covers every
/// sequence of ready sets over a set of turns that changes. Nothing of the scheduler is in the author's checked
/// state: the author's check tries every ready turn, and this model is checked once, here.
@TLAModel
struct SchedulerSelfCheck {
    /// The number of turns that can exist, numbered from 1. A check binds a few; the app's turns are its models'.
    let count: Int
    var turns: ClosedRange<Int> { 1...count }

    @Owned private(set) var scheduler = Scheduler()

    /// The turns that exist now. Environment.
    private(set) var present: Set<Int> = []
    /// The turns that can run now. Environment.
    private(set) var ready: Set<Int> = []
    /// A single outstanding drain owns all arrivals up to its final quiet check.
    private(set) var reserved = false
    /// The turn the last pick ran, or zero before the first.
    private(set) var ran = 0
    /// For each turn, the picks since it last ran at which it was ready and another turn ran, during its current lifetime.
    private(set) var overtaken: [Int] = []

    init(count: Int) { self.count = count }

    // MARK: The environment

    @Action mutating func join(@In(\Self.turns) turn: Int) throws {
        try #when(!present.contains(turn))
        let previous = scheduler.order
        scheduler.reconcile(presentInReadingOrder + [turn], in: previous)
        if present.isEmpty { overtaken = (1..<count + 1).map { _ in 0 } }
        present.insert(turn)
        ran = 0
    }

    @Action mutating func leave(@In(\Self.turns) turn: Int) throws {
        try #when(present.contains(turn))
        let previous = scheduler.order
        scheduler.reconcile(presentInReadingOrder.filter { other in other != turn }, in: previous)
        overtaken[turn - 1] = 0
        if ran == turn { ran = 0 }
        present.remove(turn)
        if present.isEmpty { overtaken = [] }
        ready.remove(turn)
    }

    @Action mutating func offer(@In(\Self.turns) turn: Int) throws {
        try #when(present.contains(turn) && !ready.contains(turn))
        let request = AdmissionRules.wake(reserved: reserved, linked: true, completed: false)
        ready.insert(turn)
        if request == DrainWake.launch { reserved = true }
    }

    @Action mutating func withdraw(@In(\Self.turns) turn: Int) throws {
        try #when(ready.contains(turn))
        ready.remove(turn)
    }

    @Action mutating func park() throws {
        try #when(reserved && AdmissionRules.wake(reserved: reserved, linked: !present.isEmpty, completed: ready.isEmpty) == DrainWake.park)
        reserved = false
    }

    // MARK: The pick

    var presentInReadingOrder: [Int] { (1..<count + 1).map { turn in turn }.filter { turn in present.contains(turn) } }

    /// The ready turns in the order the model reads them, as the actor offers them.
    var readyInReadingOrder: [Int] { (1..<count + 1).map { turn in turn }.filter { turn in ready.contains(turn) } }

    @Fair @Action mutating func pick() throws {
        try #when(!ready.isEmpty)
        let offered = readyInReadingOrder
        let chosen = AdmissionRules.firstReady(offered, in: scheduler.order)
        overtaken = (1..<count + 1).map { turn in
            turn == chosen ? 0 : (ready.contains(turn) ? overtaken[turn - 1] + 1 : overtaken[turn - 1])
        }
        scheduler.record(chosen)
        ran = chosen
    }

    // MARK: Claims

    @Invariant var readyWorkHasADrain: Bool { ready.isEmpty || reserved }
    @Invariant var anotherArrivalSharesTheDrain: Bool {
        !reserved || AdmissionRules.wake(reserved: reserved, linked: !present.isEmpty, completed: false) == DrainWake.keep
    }
    @Invariant var onlyLinkedWorkStartsADrain: Bool {
        let request = AdmissionRules.wake(reserved: reserved, linked: !present.isEmpty, completed: false)
        return (request == DrainWake.launch) == (!reserved && !present.isEmpty)
    }

    /// Vary the linked subset independently of the position order. A value
    /// run or a drain must still be able to visit every present turn.
    @Invariant var onlyLinkedTurnsWaitForTheDrain: Bool {
        present.allSatisfy { turn in
            AdmissionRules.eligible(turn, actorAdmission: true, runners: [ready]) == !ready.contains(turn)
                && AdmissionRules.eligible(turn, actorAdmission: false, runners: [ready])
        }
    }

    /// Temporary withdrawal keeps a place. Departure removes it.
    @Invariant var orderHoldsEachTurnOnce: Bool { Set(scheduler.order).count == scheduler.order.count && Set(scheduler.order) == present }

    @Invariant var lastToRunEndsTheOrder: Bool {
        ran == 0 || scheduler.order[scheduler.order.count - 1] == ran
    }

    /// Each time another turn runs while this one is ready, a turn ahead of it moves behind it, and nothing joins
    /// ahead of it, even while it is disabled. So it is passed over fewer times than there are turns, over its current lifetime,
    /// whatever the environment does between picks: strong fairness, and weak fairness with it. (A temporal claim
    /// can't say it: strong fairness is an implication between two temporal formulas, which `TemporalProperty` has
    /// no word for, and readiness that no pick sees is no claim on the scheduler.)
    @Invariant var overtakingUsesEarlierPlaces: Bool {
        (0..<scheduler.order.count).allSatisfy { place in overtaken[scheduler.order[place] - 1] + place < count }
    }
}
