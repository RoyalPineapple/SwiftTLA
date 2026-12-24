@testable import SwiftTLA
import Testing

// Hand-written conformances to `_LinkedRunnable`, written as the macro would write them, and a small independent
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

struct Pong: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case ball }
    enum Turn: Hashable, Sendable {}
    enum Send: Hashable, Sendable { case ack }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    private(set) var balls = 0

    static var _linkTurns: [Turn] { [] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots {}
    static func _linkMost(_ input: Input) -> LinkSlots { .on(0) }
    static func _linkPort(_ send: Send) -> Int { 0 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {}
    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        balls += 1
        out.append(.ack)
        return true
    }
}

struct Ping<Rule: RallyRule>: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case ack }
    enum Turn: Hashable, Sendable { case serve, serve2 }
    enum Send: Hashable, Sendable { case ball }
    enum Position: Hashable, Sendable { case serve, serve2, done }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    private(set) var served = 0
    private(set) var acks = 0
    private(set) var position = Position.serve

    static var _linkTurns: [Turn] { [.serve, .serve2] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _linkMost(_ input: Input) -> LinkSlots { Rule.rally ? .on(0) : .none }
    static func _linkPort(_ send: Send) -> Int { 0 }

    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        switch turn {
        case .serve: guard position == .serve else { return false }
        case .serve2: guard position == .serve2 else { return false }
        }
        out.append(.ball)
        served += 1
        position = turn == .serve ? .serve2 : .done
        return true
    }

    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        acks += 1
        if Rule.rally && acks < 2 { out.append(.ball) }
        return true
    }
}

/// The running court: two actors and two mailboxes, as the macro would write it from the holder's members and wiring.
struct RunningCourt<Rule: RallyRule>: Sendable {
    let system = LinkSystem()
    let pong: LinkedActor<Pong>
    let ping: LinkedActor<Ping<Rule>>
    let pongInbox: Mailbox<Pong.Input>
    let pingInbox: Mailbox<Ping<Rule>.Input>

    init(capacity: Int) async {
        pong = LinkedActor(Pong(), name: "pong", system: system)
        ping = LinkedActor(Ping(), name: "ping", system: system)
        pongInbox = Mailbox(capacity: capacity)
        pingInbox = Mailbox(capacity: capacity)
        await pong.connect(inboxes: [pongInbox], ports: [LinkPort(pingInbox) { _ in .ack }])
        await ping.connect(inboxes: [pingInbox], ports: [LinkPort(pongInbox) { _ in .ball }])
    }

    func start() {
        ping.start()
        pong.start()
    }
}

/// A receiver with no links that takes every message.
struct Sink: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case m }
    typealias _LinkInput = Input
    typealias _LinkTurn = Never
    typealias _LinkSend = Never
    var got = 0
    static var _linkTurns: [Never] { [] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Never) -> LinkSlots {}
    static func _linkMost(_ input: Input) -> LinkSlots { .none }
    static func _linkPort(_ send: Never) -> Int {}
    mutating func _linkTake(_ turn: Never, into out: inout [Never]) -> Bool {}
    mutating func _linkTake(_ input: Input, into out: inout [Never]) -> Bool { got += 1; return true }
}

/// Turn `first` sends one message, then turn `big` sends two, both on link 0. With room for two and one queued,
/// `big` is refused; `first` then reserves and gives back a slot. The pop must still wake the sender.
struct Burst: _LinkedRunnable, Hashable {
    enum Turn: Hashable, Sendable { case first, big }
    enum Send: Hashable, Sendable { case m }
    typealias _LinkInput = Never
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var first = false
    var big = false
    static var _linkTurns: [Turn] { [.first, .big] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { turn == .first ? .on(0, 1) : .on(0, 2) }
    static func _linkMost(_ input: Never) -> LinkSlots {}
    static func _linkPort(_ send: Send) -> Int { 0 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        switch turn {
        case .first:
            guard !first else { return false }
            first = true
            out.append(.m)
        case .big:
            guard first && !big else { return false }
            big = true
            out += [.m, .m]
        }
        return true
    }
    mutating func _linkTake(_ input: Never, into out: inout [Send]) -> Bool {}
}

/// Takes on its own mailbox and sends two messages to the other's. Its one turn reserves a slot and is always refused,
/// as every process turn at the wrong position is: giving that slot back must not wake anyone in a loop.
struct RefusingSpinner: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case m }
    enum Turn: Hashable, Sendable { case idle }
    enum Send: Hashable, Sendable { case own, other }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var got = 0
    static var _linkTurns: [Turn] { [.idle] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .on(0, 1) }
    static func _linkMost(_ input: Input) -> LinkSlots { .on(1, 2) }
    static func _linkPort(_ send: Send) -> Int { send == .own ? 0 : 1 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool { false }
    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        got += 1
        out += [.other, .other]
        return true
    }
}

/// Puts one message in each of two mailboxes, once.
struct Filler: _LinkedRunnable, Hashable {
    enum Turn: Hashable, Sendable { case fill }
    enum Send: Hashable, Sendable { case a, b }
    typealias _LinkInput = Never
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var filled = false
    static var _linkTurns: [Turn] { [.fill] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { LinkSlots([1, 1]) }
    static func _linkMost(_ input: Never) -> LinkSlots {}
    static func _linkPort(_ send: Send) -> Int { send == .a ? 0 : 1 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        guard !filled else { return false }
        filled = true
        out += [.a, .b]
        return true
    }
    mutating func _linkTake(_ input: Never, into out: inout [Send]) -> Bool {}
}

/// A delivery that sends into its own mailbox: the message it takes leaves first, so it has room.
struct SelfLoop: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case m }
    enum Turn: Hashable, Sendable { case start }
    enum Send: Hashable, Sendable { case m }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var started = false
    var got = 0
    static var _linkTurns: [Turn] { [.start] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _linkMost(_ input: Input) -> LinkSlots { .on(0) }
    static func _linkPort(_ send: Send) -> Int { 0 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        guard !started else { return false }
        started = true
        out.append(.m)
        return true
    }
    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        got += 1
        if got < 3 { out.append(.m) }
        return true
    }
}

/// Returns every ball on link 0, forever. With `tells`, its first delivery also sends once on link 1.
struct Bouncer: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case ball }
    enum Turn: Hashable, Sendable { case serve }
    enum Send: Hashable, Sendable { case back, tell }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var serves: Bool
    var tells: Bool
    var served = false
    var told = false
    var hits = 0
    static var _linkTurns: [Turn] { [.serve] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _linkMost(_ input: Input) -> LinkSlots { LinkSlots([1, 1]) }
    static func _linkPort(_ send: Send) -> Int { send == .back ? 0 : 1 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        guard serves && !served else { return false }
        served = true
        out.append(.back)
        return true
    }
    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        hits += 1
        out.append(.back)
        if tells && !told {
            told = true
            out.append(.tell)
        }
        return true
    }
}

/// Counts to `limit` by its own turns, then goes quiet.
struct QuietingCounter: _LinkedRunnable, Hashable {
    enum Turn: Hashable, Sendable { case tick }
    typealias _LinkInput = Never
    typealias _LinkTurn = Turn
    typealias _LinkSend = Never
    var n = 0
    var limit = 150_000
    static var _linkTurns: [Turn] { [.tick] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .none }
    static func _linkMost(_ input: Never) -> LinkSlots {}
    static func _linkPort(_ send: Never) -> Int {}
    mutating func _linkTake(_ turn: Turn, into out: inout [Never]) -> Bool {
        guard n < limit else { return false }
        n += 1
        return true
    }
    mutating func _linkTake(_ input: Never, into out: inout [Never]) -> Bool {}
}

/// Serves twice, then passes on every ball it gets with one hop fewer, until a ball has no hops left.
struct Relay: _LinkedRunnable, Hashable {
    enum Input: Hashable, Sendable { case ball(Int) }
    enum Turn: Hashable, Sendable { case serve, serve2 }
    enum Send: Hashable, Sendable { case ball(Int) }
    enum Position: Hashable, Sendable { case serve, serve2, done }
    typealias _LinkInput = Input
    typealias _LinkTurn = Turn
    typealias _LinkSend = Send
    var position = Position.serve
    var got = 0
    static var _linkTurns: [Turn] { [.serve, .serve2] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots { .on(0) }
    static func _linkMost(_ input: Input) -> LinkSlots { .on(0) }
    static func _linkPort(_ send: Send) -> Int { 0 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Send]) -> Bool {
        switch turn {
        case .serve:
            guard position == .serve else { return false }
            position = .serve2
        case .serve2:
            guard position == .serve2 else { return false }
            position = .done
        }
        out.append(.ball(2))
        return true
    }
    mutating func _linkTake(_ input: Input, into out: inout [Send]) -> Bool {
        guard case .ball(let hops) = input else { return false }
        got += 1
        if hops > 0 { out.append(.ball(hops - 1)) }
        return true
    }
}

// MARK: - The witness: every state of a linked system, explored breadth first

/// One model of a system, with its types erased, as the explorer drives it.
struct ExploredMember {
    typealias Sent = [(link: Int, message: AnyHashable)]
    let name: String
    let turnCount: Int
    let takeTurn: (AnyHashable, Int) -> (AnyHashable, Sent)?
    let takeInput: (AnyHashable, AnyHashable) -> (AnyHashable, Sent)?
    let mostTurn: (Int) -> LinkSlots
    let mostInput: (AnyHashable) -> LinkSlots
    /// For each link, the mailbox it leads to.
    let links: [Int]
    let initial: AnyHashable

    init<Model: _LinkedRunnable & Hashable>(
        _ initial: Model, name: String, links: [(mailbox: Int, convert: (Model._LinkSend) -> AnyHashable)]
    ) where Model._LinkInput: Hashable {
        self.name = name
        self.initial = AnyHashable(initial)
        turnCount = Model._linkTurns.count
        let convert = links.map(\.convert)
        func sent(_ out: [Model._LinkSend]) -> Sent { out.map { (Model._linkPort($0), convert[Model._linkPort($0)]($0)) } }
        takeTurn = { value, turn in
            guard var model = value.base as? Model else { return nil }
            var out: [Model._LinkSend] = []
            guard model._linkTake(Model._linkTurns[turn], into: &out) else { return nil }
            return (AnyHashable(model), sent(out))
        }
        takeInput = { value, input in
            guard var model = value.base as? Model, let input = input.base as? Model._LinkInput else { return nil }
            var out: [Model._LinkSend] = []
            guard model._linkTake(input, into: &out) else { return nil }
            return (AnyHashable(model), sent(out))
        }
        mostTurn = { Model._linkMost(Model._linkTurns[$0]) }
        mostInput = { input in (input.base as? Model._LinkInput).map(Model._linkMost) ?? .none }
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
            for turn in 0..<member.turnCount {
                if let next = step(state, member: index, most: member.mostTurn(turn), popping: nil, {
                    member.takeTurn(state.values[index], turn)
                }) {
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

/// A mailbox's messages, the room reserved in it and the senders waiting for room.
func shown<Message>(_ name: String, _ box: Mailbox<Message>) -> Shown {
    {
        let (reserved, blocked) = box.state.withLock { ($0.reserved, $0.blocked.count) }
        return "\(name): \(box.messages), reserved \(reserved), senders waiting for room \(blocked)"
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
struct OneShot: _LinkedRunnable, Hashable {
    enum Kind: Hashable, Sendable { case chain, batch, lone }
    enum Turn: Hashable, Sendable { case go(Kind) }
    typealias _LinkInput = Note
    typealias _LinkTurn = Turn
    typealias _LinkSend = Note
    let kind: Kind
    var sent = false
    static var _linkTurns: [Turn] { [.go(.chain), .go(.batch), .go(.lone)] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Turn) -> LinkSlots {
        switch turn {
        case .go(.chain): LinkSlots([1, 1])
        case .go(.batch): LinkSlots([0, 2])
        case .go(.lone): LinkSlots([1])
        }
    }
    static func _linkMost(_ input: Note) -> LinkSlots { .none }
    static func _linkPort(_ send: Note) -> Int { send == .y ? 1 : 0 }
    mutating func _linkTake(_ turn: Turn, into out: inout [Note]) -> Bool {
        guard !sent, turn == .go(kind) else { return false }
        sent = true
        switch kind {
        case .chain: out.append(contentsOf: [.x, .y])
        case .batch: out.append(contentsOf: [.y, .y])
        case .lone: out.append(.e)
        }
        return true
    }
    mutating func _linkTake(_ input: Note, into out: inout [Note]) -> Bool { false }
}

/// Passes each `x` on as `z`.
struct Middle: _LinkedRunnable, Hashable {
    typealias _LinkInput = Note
    typealias _LinkTurn = Never
    typealias _LinkSend = Note
    static var _linkTurns: [Never] { [] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Never) -> LinkSlots {}
    static func _linkMost(_ input: Note) -> LinkSlots { .on(0) }
    static func _linkPort(_ send: Note) -> Int { 0 }
    mutating func _linkTake(_ turn: Never, into out: inout [Note]) -> Bool {}
    mutating func _linkTake(_ input: Note, into out: inout [Note]) -> Bool {
        guard input == .x else { return false }
        out.append(.z)
        return true
    }
}

/// Takes `y` notes, and any other note only when every step that sent a `y` has landed whole: Chain's `z` needs the
/// `y` its head sent beside the `x` (`#when(ys >= 1)`), Batch's `e` must not come between two `y`s (`#when(ys != 1)`).
/// In the check every step lands whole, so the tail never refuses.
struct Tail: _LinkedRunnable, Hashable {
    typealias _LinkInput = Note
    typealias _LinkTurn = Never
    typealias _LinkSend = Note
    let chain: Bool
    var ys = 0
    var others = 0
    static var _linkTurns: [Never] { [] }
    static var _linkStrong: Bool { false }
    static func _linkMost(_ turn: Never) -> LinkSlots {}
    static func _linkMost(_ input: Note) -> LinkSlots { .none }
    static func _linkPort(_ send: Note) -> Int { 0 }
    mutating func _linkTake(_ turn: Never, into out: inout [Note]) -> Bool {}
    mutating func _linkTake(_ input: Note, into out: inout [Note]) -> Bool {
        if input == .y { ys += 1; return true }
        guard chain ? ys >= 1 : ys != 1 else { return false }
        others += 1
        return true
    }
}
