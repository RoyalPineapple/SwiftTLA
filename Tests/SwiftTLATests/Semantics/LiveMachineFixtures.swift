import SwiftTLA
import SwiftTLAMacros

// Models an application runs with `send` and `connect`: one with a linked member, and one without members whose
// process changes its state after an output.

/// Clicks, then asks the chime to ring.
@TLAModel
struct DoorButton {
    @Outputs enum Output: Hashable, Sendable {
        case clicked
        case pressed
    }

    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 3)
        presses += 1
        outputs.clicked()
        outputs.pressed()
    }
}

/// Rings and says how often it has rung. A muted chime refuses to ring.
@TLAModel
struct Chime {
    @Outputs enum Output: Hashable, Sendable { case rang(count: Int) }

    fileprivate(set) var rings = 0
    fileprivate(set) var muted = false

    @Action mutating func ring() throws {
        try #when(!muted)
        rings += 1
        outputs.rang(count: rings)
    }

    @Action mutating func mute() {
        muted = true
    }
}

/// A button and a linked chime, whose door holds one message. Both the click and the ring leave the model.
@TLAModel
struct Doorbell {
    @Outputs enum Output: Hashable, Sendable {
        case clicked
        case rang(count: Int)
    }

    @Owned private(set) var button = DoorButton()
    @Linked var chime = Chime()

    @Action mutating func press() throws {
        try button.press()
    }

    @Action mutating func mute() throws {
        try $chime.send(.mute)
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: DoorButton.Output) throws {
        switch output {
        case .clicked: outputs.clicked()
        case .pressed: try $chime.send(.ring)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: Chime.Output) {
        switch output {
        case .rang(let count): outputs.rang(count: count)
        }
    }
}

/// Says it started as soon as it is switched on; its process boils the water in a later turn.
@TLAModel
struct Kettle {
    @Outputs enum Output: Hashable, Sendable {
        case started
        case boiled
    }

    fileprivate(set) var on = false
    fileprivate(set) var boiling = false

    @Action mutating func switchOn() throws {
        try #when(!on)
        on = true
        outputs.started()
    }

    @Process private static func run() async throws {
        try await boil()
    }

    @Step private mutating func boil() throws {
        try #when(on)
        boiling = true
        outputs.boiled()
    }
}

/// A process that never stops: it is never idle.
@TLAModel
struct Spinner {
    fileprivate(set) var turn = 0

    @Process private static func run() async throws {
        while true { try await spin() }
    }

    @Step private mutating func spin() {
        turn = turn == 2 ? 0 : turn + 1
    }
}

/// A deli whose `#when`s say why they refuse: an application sees the reason when a step is refused.
@TLAModel
struct ReasonDeli {
    fileprivate(set) var lastTicket = 0
    fileprivate(set) var made: Set<Int> = []
    fileprivate(set) var collected: Set<Int> = []

    @Action mutating func order() throws {
        try #when(lastTicket < 2)
        lastTicket += 1
    }

    @Action mutating func make(@In(1...2) number: Int) throws {
        try #when(number <= lastTicket, "That ticket has not been bought")
        try #when(!made.contains(number), "Sandwich is already made")
        made.insert(number)
    }

    @Action mutating func collect(@In(1...2) number: Int) throws {
        try #when(made.contains(number) && !collected.contains(number), "Sandwich isn’t ready")
        collected.insert(number)
    }

    @Invariant var collectedWereMade: Bool { collected.isSubset(of: made) }
}

/// A process that stops between its two steps until a second input opens the way: the one runtime keeps its place there.
@TLAModel
struct TwoGates {
    @Outputs enum Output: Hashable, Sendable {
        case first
        case second
    }

    fileprivate(set) var opened = 0
    fileprivate(set) var passed = 0

    @Action mutating func open() throws {
        try #when(opened < 2)
        opened += 1
    }

    @Process private static func run() async throws {
        try await passFirst()
        try await passSecond()
    }

    @Step private mutating func passFirst() throws {
        try #when(opened >= 1)
        passed = 1
        outputs.first()
    }

    @Step private mutating func passSecond() throws {
        try #when(opened >= 2)
        passed = 2
        outputs.second()
    }
}

/// A process that waits for the door by returning `.pending`, as the guide's handoff does: waiting changes nothing.
@TLAModel
struct Doorman {
    fileprivate(set) var knocks = 0
    fileprivate(set) var open = false
    fileprivate(set) var entered = false

    @Action mutating func knock() throws {
        try #when(knocks < 3)
        knocks += 1
    }

    @Action mutating func openDoor() throws {
        try #when(!open)
        open = true
    }

    @Process private static func run() async throws {
        try await enter()
    }

    @Step private mutating func enter() -> Progress<Void> {
        guard open else { return .pending }
        entered = true
        return .completed()
    }
}

/// A process that waits with `.pending` until the app's input arrives, as the authoring guide writes "wait until".
@TLAModel
struct PendingHandoff {
    fileprivate(set) var ready = false
    fileprivate(set) var taken = false

    @Action mutating func offer() throws {
        try #when(!ready)
        ready = true
    }

    @Process private static func consumer() async throws {
        try await take()
    }

    @Step private mutating func take() -> Progress<Void> {
        guard ready else { return .pending }
        taken = true
        return .completed()
    }
}

/// A counter the app starts, whose process then counts round for ever.
@TLAModel
struct RunawayCounter {
    fileprivate(set) var started = false
    fileprivate(set) var turn = 0

    @Action mutating func start() throws {
        try #when(!started)
        started = true
    }

    @Process private static func run() async throws {
        while true { try await count() }
    }

    @Step private mutating func count() throws {
        try #when(started)
        turn = turn == 2 ? 0 : turn + 1
    }
}

/// A process that waits with a step returning `true` while it must wait: such a turn changes nothing, so it is no step.
@TLAModel
struct BusyWaiter {
    private(set) var ready = false
    private(set) var served = 0

    @Action mutating func arm() throws {
        try #when(!ready)
        ready = true
    }

    @Process private static func run() async throws {
        while true {
            while try await waiting() {}
            try await serve()
        }
    }

    @Step private mutating func waiting() -> Bool {
        !ready
    }

    @Step private mutating func serve() {
        ready = false
        served = served == 0 ? 1 : 0
    }
}

/// The waiter held as an `@Owned` member: its waiting keeps no one busy, so the holder takes its input.
@TLAModel
struct WaiterHost {
    @Owned private(set) var waiter = BusyWaiter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        pokes = 1
    }
}

/// A member with two processes: one ticks until the other stops it, so the round robin stops after two turns.
@TLAModel
struct CopyTicker {
    private(set) var stopped = false
    private(set) var tocks = 0

    @Process private static func ticking() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() throws {
        try #when(!stopped)
        tocks = tocks == 0 ? 1 : 0
    }

    @Process private static func stopper() async throws {
        while true { try await stop() }
    }

    @Step private mutating func stop() throws {
        try #when(!stopped)
        stopped = true
    }
}

/// Copies of the ticker, added by the app's input: each input starts a new run with its own number of turns.
@TLAModel
struct TickerRoom {
    @Owned private(set) var tickers: [MemberID<CopyTicker>: CopyTicker] = [:]

    @Action mutating func add(_ id: MemberID<CopyTicker>) throws {
        try #when(tickers[id] == nil)
        tickers[id] = CopyTicker()
    }
}

/// A pump whose input changes nothing: it still declares an input, so its actor's start is judged.
@TLAModel
struct PingPump {
    private(set) var strokes = 0

    @Action mutating func ping() throws {}

    @Process private static func run() async throws {
        while true { try await stroke() }
    }

    @Step private mutating func stroke() {
        strokes = strokes == 2 ? 0 : strokes + 1
    }
}

/// A process whose steps leave the constraint: the check cannot see where its run goes.
@TLAModel
struct ConstraintStop {
    private(set) var count = 0
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        pokes = 1
    }

    @Process private static func run() async throws {
        while true { try await increment() }
    }

    @Step private mutating func increment() throws {
        try #when(count < 3)
        count += 1
    }

    @Constraint var small: Bool { count < 3 }
}

/// A process that waits with a step whose random pick may change nothing.
@TLAModel
struct MixedOnce {
    private(set) var level = 0

    @Process private static func run() async throws {
        while try await maybe() {}
    }

    @Step private mutating func maybe() throws -> Bool {
        let flip = try #oneOf([false, true])
        if flip { level = 1 }
        return !flip
    }
}

/// Its holder takes `poke` only once the member is done: in the check, `early` is never set.
@TLAModel
struct MixedOnceGate {
    @Owned private(set) var loop = MixedOnce()
    private(set) var pokes = 0
    private(set) var early = false

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        pokes = 1
        early = loop.level == 0
    }

    @Invariant var neverEarly: Bool { !early }
}

/// A waiter armed by an input, then waiting with a turn that changes nothing.
@TLAModel
struct GatedWaiter {
    private(set) var armed = false
    private(set) var ready = false

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while true {
            while try await waiting() {}
            try await serve()
        }
    }

    @Step private mutating func waiting() throws -> Bool {
        try #when(armed)
        return !ready
    }

    @Step private mutating func serve() {
        armed = false
        ready = false
    }
}

/// Its holder arms it: the holder's own run takes the member's waiting turn in place.
@TLAModel
struct GatedHost {
    @Owned private(set) var waiter = GatedWaiter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        pokes = 1
        try waiter.arm()
    }
}

/// A waiter that, once armed, counts without a word past a third of the step guard, then waits with a turn that
/// changes nothing: its runs end, and the long quiet stretch must not stop a send.
@TLAModel
struct SlowWaiter {
    private(set) var armed = false
    private(set) var ready = false
    private(set) var count = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
        while try await waiting() {}
    }

    @Step private mutating func counting() throws -> Bool {
        try #when(armed)
        if count < 33_000 {
            count += 1
            return true
        }
        return false
    }

    @Step private mutating func waiting() -> Bool {
        !ready
    }
}

/// Its holder arms it, so the long count and the wait are taken in place by the holder's own run.
@TLAModel
struct SlowHost {
    @Owned private(set) var waiter = SlowWaiter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        pokes = 1
        try waiter.arm()
    }
}

/// A member that counts past a third of the step guard, then keeps writing the same value back: from there each turn
/// is a stutter, no step, so its runs end.
@TLAModel
struct CappedCounter {
    private(set) var armed = false
    private(set) var count = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
    }

    @Step private mutating func counting() throws -> Bool {
        try #when(armed)
        if count < 33_000 {
            count += 1
        } else {
            count = 33_000
        }
        return true
    }
}

/// Its holder arms it: the holder's run takes the member's turns in place and compares the value written.
@TLAModel
struct CappedHost {
    @Owned private(set) var counter = CappedCounter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        try counter.arm()
        pokes = 1
    }
}

/// The same with a collection: keeping its old value would copy it, so its turn runs on a copy that the run compares.
@TLAModel
struct CappedCollector {
    private(set) var armed = false
    private(set) var seen: Set<Int> = []

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await collecting() {}
    }

    @Step private mutating func collecting() throws -> Bool {
        try #when(armed)
        if seen.count < 3 {
            seen.insert(seen.count)
        } else {
            seen.insert(0)
        }
        return true
    }
}

@TLAModel
struct CollectorHost {
    @Owned private(set) var collector = CappedCollector()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        try collector.arm()
        pokes = 1
    }
}

/// A member that counts to 3, then keeps writing 3 back: from there its turn is a stutter, no step, so it keeps its
/// holder from no input.
@TLAModel
struct RepeatCapCounter {
    private(set) var armed = false
    private(set) var count = 0

    @Action mutating func arm() {
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
    }

    @Step private mutating func counting() throws -> Bool {
        try #when(armed)
        if count < 3 {
            count += 1
        } else {
            count = 3
        }
        return true
    }
}

/// Its holder may be poked again once the member has settled, which breaks `pokedOnce`.
@TLAModel
struct RePokeHost {
    @Owned private(set) var counter = RepeatCapCounter()
    private(set) var pokes = 0

    @Invariant var pokedOnce: Bool { pokes < 2 }

    @Action mutating func poke() throws {
        try #when(pokes < 2)
        counter.arm()
        pokes += 1
    }
}

/// Counts its one cell up to 2, then keeps writing 2 back: a turn that comes back to its own place and writes an array,
/// so it runs in place without comparing, and from 2 on it changes nothing.
@TLAModel
struct ArrayStutter {
    private(set) var cells = [0]

    @Process private static func run() async throws {
        while try await touch() {}
    }

    @Step private mutating func touch() -> Bool {
        if cells[0] < 2 {
            cells[0] += 1
        } else {
            cells[0] = 2
        }
        return true
    }
}

/// Takes two pokes. In the check its member settles at 2, so both are taken.
@TLAModel
struct ArrayStutterHost {
    @Owned private(set) var member = ArrayStutter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
    }
}
