@testable import SwiftTLA
import Testing

// Hand-written conformances to `_LinkedModel`, written as the macro would write them, and a small independent
// explorer of linked systems that the actors' runs are compared with. The explorer is a witness, not the product's
// checker: it copies states, which only a checker may do, and counts room with plain arithmetic, not the library's
// rule.

extension LinkSlots {
    /// `count` messages on `link`, none elsewhere.
    static func on(_ link: Int, _ count: Int = 1) -> LinkSlots {
        LinkSlots((0...link).map { $0 == link ? count : 0 })
    }
}

/// Whether Ping returns the ball while it has had fewer than two acks: the step that takes an ack then has a
/// conditional send.
protocol RallyRule: Sendable, Hashable { static var rally: Bool { get } }
enum NoRally: RallyRule { static var rally: Bool { false } }
enum Rally: RallyRule { static var rally: Bool { true } }

// The shape, as the author would write it (the gate can't name a cycle of links yet, so the hand-written TLA+ of it
// was checked instead, with TLC):
//
//     @TLAModel struct Pong {
//         @Linked var ping: Ping
//         private(set) var balls = 0
//         @Action mutating func ball() throws { balls += 1; try $ping.send(.ack) }
//     }
//     @TLAModel struct Ping {
//         @Linked var pong: Pong
//         private(set) var served = 0
//         private(set) var acks = 0
//         @Process private static func run() async throws { try await serve(); try await serve2() }
//         @Step private mutating func serve() throws { try $pong.send(.ball); served += 1 }
//         @Step private mutating func serve2() throws { try $pong.send(.ball); served += 1 }
//         @Action mutating func ack() throws { acks += 1 }   // Rally: also `if acks < 2 { try $pong.send(.ball) }`
//     }

struct Pong: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case ball }
    enum Turn: Hashable, Sendable {}
    enum Send: Hashable, Sendable { case ack }
    typealias Said = Send
    var _said: [Send] = []
    private(set) var balls = 0

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { .on(0) }
    static func _port(_ send: Send) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        balls += 1
        _said.append(.ack)
        return true
    }
}

struct Ping<Rule: RallyRule>: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case ack }
    enum Turn: Hashable, Sendable { case serve, serve2 }
    enum Send: Hashable, Sendable { case ball }
    enum Position: Hashable, Sendable { case serve, serve2, done }
    typealias Said = Send
    var _said: [Send] = []
    private(set) var served = 0
    private(set) var acks = 0
    private(set) var position = Position.serve

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.serve)
        try visit(.serve2)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _sends(_ input: Input) -> LinkSlots { Rule.rally ? .on(0) : .none }
    static func _port(_ send: Send) -> Int { 0 }

    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .serve: guard position == .serve else { return false }
        case .serve2: guard position == .serve2 else { return false }
        }
        _said.append(.ball)
        served += 1
        position = turn == .serve ? .serve2 : .done
        return true
    }

    mutating func _apply(_ input: Input) -> Bool {
        acks += 1
        if Rule.rally && acks < 2 { _said.append(.ball) }
        return true
    }
}

/// The running court: two actors and two mailboxes, as the macro would write it from the holder's members and wiring.
struct RunningCourt<Rule: RallyRule>: Sendable {
    let system = LinkSystem()
    let pong: LinkedActor<Pong>
    let ping: LinkedActor<Ping<Rule>>
    let pongInbox: LinkChannel<Pong.Input>
    let pingInbox: LinkChannel<Ping<Rule>.Input>

    init(capacity: Int) async {
        pong = LinkedActor(Pong(), name: "pong", system: system)
        ping = LinkedActor(Ping(), name: "ping", system: system)
        pongInbox = LinkChannel(capacity: capacity, in: system)
        pingInbox = LinkChannel(capacity: capacity, in: system)
        await pong.connect(inboxes: [LinkInbox(pongInbox)], ports: [LinkPort(pingInbox) { _ in .ack }])
        await ping.connect(inboxes: [LinkInbox(pingInbox)], ports: [LinkPort(pongInbox) { _ in .ball }])
    }

    func start() {
        ping.start()
        pong.start()
    }
}

/// A receiver with no links that takes every message.
struct Sink: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case m }
    typealias Turn = Never
    typealias Said = Never
    var _said: [Never] = []
    var got = 0
    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { .none }
    static func _port(_ send: Never) -> Int {}
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool { got += 1; return true }
}

/// Turn `first` sends one message, then turn `big` sends two, both on link 0. With room for two and one queued,
/// `big` is refused. The pop must still wake the sender.
struct Burst: _LinkedModel, Hashable {
    enum Turn: Hashable, Sendable { case first, big }
    enum Send: Hashable, Sendable { case m }
    typealias Input = Never
    typealias Said = Send
    var _said: [Send] = []
    var first = false
    var big = false
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.first)
        try visit(.big)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { turn == .first ? .on(0, 1) : .on(0, 2) }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ send: Send) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .first:
            guard !first else { return false }
            first = true
            _said.append(.m)
        case .big:
            guard first && !big else { return false }
            big = true
            _said += [.m, .m]
        }
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
}

/// Takes on its own mailbox and sends two messages to the other's. Its one turn has room but is always refused, as
/// every process turn at the wrong position is: that must not wake anyone in a loop.
struct RefusingSpinner: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case m }
    enum Turn: Hashable, Sendable { case idle }
    enum Send: Hashable, Sendable { case own, other }
    typealias Said = Send
    var _said: [Send] = []
    var got = 0
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.idle)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .on(0, 1) }
    static func _sends(_ input: Input) -> LinkSlots { .on(1, 2) }
    static func _port(_ send: Send) -> Int { send == .own ? 0 : 1 }
    mutating func _take(_ turn: Turn) -> Bool { false }
    mutating func _apply(_ input: Input) -> Bool {
        got += 1
        _said += [.other, .other]
        return true
    }
}

/// Puts one message in each of two mailboxes, once.
struct Filler: _LinkedModel, Hashable {
    enum Turn: Hashable, Sendable { case fill }
    enum Send: Hashable, Sendable { case a, b }
    typealias Input = Never
    typealias Said = Send
    var _said: [Send] = []
    var filled = false
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.fill)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { LinkSlots([1, 1]) }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ send: Send) -> Int { send == .a ? 0 : 1 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard !filled else { return false }
        filled = true
        _said += [.a, .b]
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
}

/// A delivery that sends into its own mailbox: the message it takes leaves first, so it has room.
struct SelfLoop: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case m }
    enum Turn: Hashable, Sendable { case start }
    enum Send: Hashable, Sendable { case m }
    typealias Said = Send
    var _said: [Send] = []
    var started = false
    var got = 0
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.start)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _sends(_ input: Input) -> LinkSlots { .on(0) }
    static func _port(_ send: Send) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard !started else { return false }
        started = true
        _said.append(.m)
        return true
    }
    mutating func _apply(_ input: Input) -> Bool {
        got += 1
        if got < 3 { _said.append(.m) }
        return true
    }
}

/// Returns every ball on link 0, forever. With `tells`, its first delivery also sends once on link 1.
struct Bouncer: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case ball }
    enum Turn: Hashable, Sendable { case serve }
    enum Send: Hashable, Sendable { case back, tell }
    typealias Said = Send
    var _said: [Send] = []
    var serves: Bool
    var tells: Bool
    var served = false
    var told = false
    var hits = 0
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.serve)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _sends(_ input: Input) -> LinkSlots { LinkSlots([1, 1]) }
    static func _port(_ send: Send) -> Int { send == .back ? 0 : 1 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard serves && !served else { return false }
        served = true
        _said.append(.back)
        return true
    }
    mutating func _apply(_ input: Input) -> Bool {
        hits += 1
        _said.append(.back)
        if tells && !told {
            told = true
            _said.append(.tell)
        }
        return true
    }
}

/// Counts to `limit` by its own turns, then goes quiet.
struct QuietingCounter: _LinkedModel, Hashable {
    enum Turn: Hashable, Sendable { case tick }
    typealias Input = Never
    typealias Said = Never
    var _said: [Never] = []
    var n = 0
    var limit = 150_000
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.tick)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .none }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ send: Never) -> Int {}
    mutating func _take(_ turn: Turn) -> Bool {
        guard n < limit else { return false }
        n += 1
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
}

/// Serves twice, then passes on every ball it gets with one hop fewer, until a ball has no hops left.
struct Relay: _LinkedModel, Hashable {
    enum Input: Hashable, Sendable { case ball(Int) }
    enum Turn: Hashable, Sendable { case serve, serve2 }
    enum Send: Hashable, Sendable { case ball(Int) }
    enum Position: Hashable, Sendable { case serve, serve2, done }
    typealias Said = Send
    var _said: [Send] = []
    var position = Position.serve
    var got = 0
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.serve)
        try visit(.serve2)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _sends(_ input: Input) -> LinkSlots { .on(0) }
    static func _port(_ send: Send) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .serve:
            guard position == .serve else { return false }
            position = .serve2
        case .serve2:
            guard position == .serve2 else { return false }
            position = .done
        }
        _said.append(.ball(2))
        return true
    }
    mutating func _apply(_ input: Input) -> Bool {
        guard case .ball(let hops) = input else { return false }
        got += 1
        if hops > 0 { _said.append(.ball(hops - 1)) }
        return true
    }
}

// MARK: - The witness: every state of a linked system, explored breadth first

/// One model of a system, with its types erased, as the explorer drives it.
struct ExploredMember {
    typealias Sent = [(link: Int, message: AnyHashable)]
    let name: String
    /// The turns of a value of the model: the most each sends, and the turn, taken on a copy.
    let turns: (AnyHashable) -> [(most: LinkSlots, take: () -> (AnyHashable, Sent)?)]
    let takeInput: (AnyHashable, AnyHashable) -> (AnyHashable, Sent)?
    let mostInput: (AnyHashable) -> LinkSlots
    /// For each link, the mailbox it leads to.
    let links: [Int]
    let initial: AnyHashable

    init<Model: _LinkedModel & Hashable>(
        _ initial: Model, name: String, links: [(mailbox: Int, convert: (Model._Said) -> AnyHashable)]
    ) where Model._Input: Hashable {
        self.name = name
        self.initial = AnyHashable(initial)
        let convert = links.map(\.convert)
        func sent(_ model: inout Model) -> Sent {
            defer { model._said.removeAll() }
            return model._said.map { (Model._port($0), convert[Model._port($0)]($0)) }
        }
        turns = { value in
            guard let model = value.base as? Model else { return [] }
            return model._turnList.map { turn in
                (Model._sends(turn), {
                    var model = model
                    guard model._take(turn) else { return nil }
                    let said = sent(&model)
                    return (AnyHashable(model), said)
                })
            }
        }
        takeInput = { value, input in
            guard var model = value.base as? Model, let input = input.base as? Model._Input else { return nil }
            guard model._apply(input) else { return nil }
            let said = sent(&model)
            return (AnyHashable(model), said)
        }
        mostInput = { input in (input.base as? Model._Input).map(Model._sends) ?? .none }
        self.links = links.map(\.mailbox)
    }
}

struct ExploredState: Hashable {
    var values: [AnyHashable]
    var queues: [[AnyHashable]]
}

struct ExploredGraph {
    var states: Set<ExploredState> = []
    var edges = 0
    /// States with no step.
    var stuck: Set<ExploredState> = []
}

/// A system of linked models: a step runs only when every link it can use has room for the most it can send, counted
/// as a plain sum (an empty queue always takes a step's messages, which the check reports as an overfill).
struct ExploredSystem {
    let members: [ExploredMember]
    /// For each mailbox: its capacity and the member that takes from it.
    let mailboxes: [(capacity: Int, receiver: Int)]

    var initial: ExploredState {
        ExploredState(values: members.map(\.initial), queues: mailboxes.map { _ in [] })
    }

    func successors(of state: ExploredState) -> [ExploredState] {
        var result: [ExploredState] = []
        for (index, member) in members.enumerated() {
            for turn in member.turns(state.values[index]) {
                if let next = step(state, member: index, most: turn.most, popping: nil, turn.take) {
                    result.append(next)
                }
            }
            for (box, mailbox) in mailboxes.enumerated() where mailbox.receiver == index {
                guard let front = state.queues[box].first else { continue }
                if let next = step(state, member: index, most: member.mostInput(front), popping: box, {
                    member.takeInput(state.values[index], front)
                }) {
                    result.append(next)
                }
            }
        }
        return result
    }

    private func step(_ state: ExploredState, member: Int, most: LinkSlots, popping: Int?,
                      _ take: () -> (AnyHashable, ExploredMember.Sent)?) -> ExploredState? {
        let links = members[member].links
        for (link, box) in links.enumerated() where most[link] > 0 {
            let queued = state.queues[box].count - (box == popping ? 1 : 0)
            guard queued == 0 || queued + most[link] <= mailboxes[box].capacity else { return nil }
        }
        guard let (value, sent) = take() else { return nil }
        var next = state
        next.values[member] = value
        if let popping { next.queues[popping].removeFirst() }
        for (link, message) in sent { next.queues[links[link]].append(message) }
        return next
    }

    func explore() -> ExploredGraph {
        var graph = ExploredGraph()
        var queue = [initial]
        graph.states.insert(initial)
        var head = 0
        while head < queue.count {
            let state = queue[head]
            head += 1
            let next = successors(of: state)
            if next.isEmpty { graph.stuck.insert(state) }
            graph.edges += next.count
            for to in next where graph.states.insert(to).inserted { queue.append(to) }
        }
        return graph
    }
}

/// One line of a running system's state, for a test that has waited too long.
typealias Shown = @Sendable () async -> String

/// An actor's model and how many wake-ups it has not yet run.
func shown<Model>(_ name: String, _ actor: LinkedActor<Model>) -> Shown {
    { "\(name): model \(await actor.model), wake-ups pending \(actor.waker.pending.load())" }
}

/// A mailbox's messages and the senders waiting for room.
func shown<Message>(_ name: String, _ box: LinkChannel<Message>) -> Shown {
    {
        let blocked = box.state.withLock { $0.blocked.count }
        return "\(name): \(box.messages), senders waiting for room \(blocked)"
    }
}

/// What `settle()` answers: the system went quiet, or why it stopped. It waits for that condition, not for a short
/// fixed time, so a slow machine only makes it slower. If the system has not settled after `watchdog` seconds, which
/// no test here comes near, it records the state of every actor and mailbox in `showing` (what a stall waits on), stops
/// the system and fails.
func settled(_ system: LinkSystem, showing: [Shown] = [], watchdog: Double = 90) async -> Result<Void, LinkStop> {
    enum Ended: Sendable { case settled(Result<Void, LinkStop>), timedOut }
    let first = await withTaskGroup(of: Ended.self) { group -> Ended in
        group.addTask {
            do throws(LinkStop) {
                try await system.settle()
                return .settled(.success(()))
            } catch {
                return .settled(.failure(error))
            }
        }
        group.addTask {
            try? await Task.sleep(for: .seconds(watchdog))
            return .timedOut
        }
        let first = await group.next() ?? .timedOut
        if case .settled = first { group.cancelAll() }
        else {
            var lines: [String] = []
            for show in showing { lines.append(await show()) }
            Issue.record("the system did not settle in \(Int(watchdog)) s; what it waits on:\n\(lines.joined(separator: "\n"))")
            system.stop(.stillRunning(model: "watchdog"))
        }
        while let rest = await group.next() { if case .settled = rest, case .timedOut = first { return rest } }
        return first
    }
    switch first {
    case .settled(let answer): return answer
    case .timedOut: return .failure(.stillRunning(model: "watchdog"))
    }
}

// MARK: - A step's sends land together (Chain and Batch, from the soundness review)

/// The note every model in the Chain and Batch systems passes on.
enum Note: Hashable, Sendable { case x, y, z, e }

/// Sends once, from one turn: Chain's head puts `x` on link 0 (to the middle) then `y` on link 1 (to the tail);
/// Batch's puts `y` twice on link 1 (its link 0 is unused); a lone sender puts `e` once on link 0.
struct OneShot: _LinkedModel, Hashable {
    enum Kind: Hashable, Sendable { case chain, batch, lone }
    enum Turn: Hashable, Sendable { case go(Kind) }
    typealias Input = Note
    typealias Said = Note
    let kind: Kind
    var sent = false
    var _said: [Note] = []
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.go(.chain))
        try visit(.go(.batch))
        try visit(.go(.lone))
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots {
        switch turn {
        case .go(.chain): LinkSlots([1, 1])
        case .go(.batch): LinkSlots([0, 2])
        case .go(.lone): LinkSlots([1])
        }
    }
    static func _sends(_ input: Note) -> LinkSlots { .none }
    static func _port(_ send: Note) -> Int { send == .y ? 1 : 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard !sent, turn == .go(kind) else { return false }
        sent = true
        switch kind {
        case .chain: _said.append(contentsOf: [.x, .y])
        case .batch: _said.append(contentsOf: [.y, .y])
        case .lone: _said.append(.e)
        }
        return true
    }
    mutating func _apply(_ input: Note) -> Bool { false }
}

/// Passes each `x` on as `z`.
struct Middle: _LinkedModel, Hashable {
    typealias Input = Note
    typealias Turn = Never
    typealias Said = Note
    var _said: [Note] = []
    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Note) -> LinkSlots { .on(0) }
    static func _port(_ send: Note) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Note) -> Bool {
        guard input == .x else { return false }
        _said.append(.z)
        return true
    }
}

/// Takes `y` notes, and any other note only when every step that sent a `y` has landed whole: Chain's `z` needs the
/// `y` its head sent beside the `x` (`#when(ys >= 1)`), Batch's `e` must not come between two `y`s (`#when(ys != 1)`).
/// In the check every step lands whole, so the tail never refuses.
struct Tail: _LinkedModel, Hashable {
    typealias Input = Note
    typealias Turn = Never
    typealias Said = Note
    let chain: Bool
    var ys = 0
    var others = 0
    var _said: [Note] = []
    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Note) -> LinkSlots { .none }
    static func _port(_ send: Note) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Note) -> Bool {
        if input == .y { ys += 1; return true }
        guard chain ? ys >= 1 : ys != 1 else { return false }
        others += 1
        return true
    }
}

/// One turn, once: `x` on link 0 and `y` on link 1. Its only step, so nothing else it tries puts it back among a
/// mailbox's waiting senders.
struct LinkPair: _LinkedModel, Hashable {
    enum Turn: Hashable, Sendable { case go }
    typealias Input = Never
    typealias Said = Note
    var sent = false
    var _said: [Note] = []
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) { try visit(.go) }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { LinkSlots([1, 1]) }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ send: Note) -> Int { send == .y ? 1 : 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard !sent else { return false }
        sent = true
        _said.append(contentsOf: [.x, .y])
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
}

// MARK: - Turns that change with the value (a holder of copies)

/// Whether a `Roster` keeps its steps round robin or oldest first.
protocol RosterOrder: Sendable { static var strong: Bool { get } }
enum RoundRobin: RosterOrder { static var strong: Bool { false } }
enum OldestFirst: RosterOrder { static var strong: Bool { true } }

/// A holder of copies, with one turn per copy it holds: copies 1, 2 and 3 to start. Each copy's turn runs twice at
/// most; copy 2's first turn adds copy 0 before the others, and copy 3's second turn removes copy 3. `log` lists the
/// copies' turns in the order they ran.
struct Roster<Order: RosterOrder>: _LinkedModel, Hashable {
    enum Turn: Hashable, Sendable { case tick(Int) }
    typealias Input = Never
    typealias Said = Never
    var copies = [1, 2, 3]
    var runs: [Int: Int] = [:]
    var log: [Int] = []
    var _said: [Never] = []
    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        for copy in copies { try visit(.tick(copy)) }
    }
    static var _strong: Bool { Order.strong }
    static func _sends(_ turn: Turn) -> LinkSlots { .none }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ said: Never) -> Int {}
    mutating func _take(_ turn: Turn) -> Bool {
        guard case .tick(let copy) = turn, copies.contains(copy), runs[copy, default: 0] < 2 else { return false }
        runs[copy, default: 0] += 1
        log.append(copy)
        if copy == 2 && !copies.contains(0) { copies.insert(0, at: 0) }
        if copy == 3 && runs[3] == 2 { copies.removeAll { $0 == 3 } }
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
}
