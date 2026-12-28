@testable import SwiftTLA
import Testing

/// The composer's two room rules and its findings, on small systems whose graphs are worked out by hand.
@Suite("The composer waits for room first and reports refused, overfilled and stuck mailboxes")
struct LinkedCompositionFindingsTests {
    /// A top model that sends one message, then (or first) two, each once, to a sink of the given capacity.
    static func feeding(capacity: Int, accepts: Bool = true) -> LinkedComposition {
        var composition = LinkedComposition(Feeder(), inputs: [], ports: [.to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }])
        composition.link(Sink(accepts: accepts), role: "sink", heldBy: 0, capacity: capacity, outputsHandler: "sinkSaid",
                         ports: [])
        return composition
    }

    static func queued(_ composition: LinkedComposition, _ state: LinkedState) -> Int {
        state.queues[LinkedBox.inbox(of: 1).index].count
    }

    @Test func aStepWaitsUntilEveryMailboxItCanSendToHasRoomForTheMost() throws {
        let composition = Self.feeding(capacity: 2)
        let graph = try composition.explore()
        // `two` needs room for two: with one queued in a mailbox of two it waits; from empty it runs.
        let twos = graph.edges.filter { $0.step == "two" }
        #expect(!twos.isEmpty)
        #expect(twos.allSatisfy { Self.queued(composition, graph.states[$0.from]) == 0 })
        // `one` waits behind two queued, and runs with one queued.
        #expect(graph.edges.filter { $0.step == "one" }.allSatisfy { Self.queued(composition, graph.states[$0.from]) < 2 })
        #expect(graph.edges.contains { $0.step == "one" && Self.queued(composition, graph.states[$0.from]) == 1 })
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty && graph.stuck.isEmpty)
    }

    @Test func anUncountableStepLeavesTheRowIncompleteEvenWhenAnotherMoveIsAvailable() throws {
        var composition = LinkedComposition(Feeder(uncountable: true), inputs: [], ports: [
            .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
        ])
        composition.link(Sink(accepts: true), role: "sink", heldBy: 0, capacity: 2, outputsHandler: "sinkSaid", ports: [])
        let graph = try composition.explore()
        #expect(!graph.uncountable.isEmpty)
        #expect(graph.uncountable.allSatisfy { $0.step == "unknown" })
        #expect(graph.edges.contains { $0.step == "one" })
        // After one, the sink can still receive, but the checker cannot decide whether the second batch fits.
        let afterOne = try #require(graph.edges.first { $0.step == "one" }?.to)
        #expect(graph.uncountable.contains { $0.state == afterOne && $0.step == "unknown" })
        #expect(graph.edges.contains { $0.from == afterOne && $0.step == "sink_receive" })
        #expect(graph.edges.contains { $0.step == "unknown" && graph.starts.contains($0.from) })
        #expect(!graph.edges.contains { $0.from == afterOne && $0.step == "unknown" })
    }

    @Test func anEmptyMailboxTakesAStepThatOverfillsItAndTheOverfillIsAFinding() throws {
        let composition = Self.feeding(capacity: 1)
        let graph = try composition.explore()
        #expect(graph.edges.contains { $0.step == "two" })
        #expect(!graph.overfilled.isEmpty)
        #expect(graph.overfilled.allSatisfy { Self.queued(composition, graph.states[$0]) == 2 })
        let edge = try #require(graph.edges.first { $0.step == "two" && graph.starts.contains($0.from) })
        #expect(graph.overfilled.contains(edge.to))
        #expect(Self.queued(composition, graph.states[edge.to]) == 2)
        #expect(graph.unaccepted.isEmpty)
        #expect(graph.edges.contains { $0.from == edge.to && $0.step == "sink_receive" })
    }

    @Test func aRefusedFrontMessageIsAFindingAndLeavesTheSystemStuck() throws {
        let composition = Self.feeding(capacity: 2, accepts: false)
        let graph = try composition.explore()
        #expect(!graph.unaccepted.isEmpty)
        #expect(graph.unaccepted.allSatisfy { $0.box == LinkedBox.inbox(of: 1).index })
        // After either turn the other waits for room the refused message never frees: three states, two stuck.
        #expect(graph.states.count == 3)
        #expect(Set(graph.stuck.map { Self.queued(composition, graph.states[$0]) }) == [1, 2])
        #expect(!graph.edges.contains { $0.step == "sink_receive" })
        #expect(Set(graph.unaccepted.map(\.state)) == Set(graph.stuck))
        #expect(!graph.stuck.contains { graph.starts.contains($0) })
        for state in graph.stuck {
            #expect(graph.edges.contains { graph.starts.contains($0.from) && $0.to == state })
            #expect(!graph.edges.contains { $0.from == state })
        }
        #expect(graph.overfilled.isEmpty)
    }

    @Test func aRefusalIsReportedEvenWhenTheSenderCanStillRun() throws {
        let composition = Self.feeding(capacity: 3, accepts: false)
        let graph = try composition.explore(maximumStates: 100)
        let first = try #require(graph.edges.first { $0.step == "one" && graph.starts.contains($0.from) })
        #expect(graph.unaccepted.contains { $0.state == first.to && $0.box == LinkedBox.inbox(of: 1).index })
        #expect(!graph.stuck.contains(first.to))
        #expect(graph.edges.contains { $0.from == first.to && $0.step == "two" })
        #expect(!graph.edges.contains { $0.from == first.to && $0.step == "sink_receive" })
        #expect(graph.overfilled.isEmpty)
    }

    @Test func waitingForRoomIsNotARefusal() throws {
        let composition = Self.feeding(capacity: 2)
        let graph = try composition.explore(maximumStates: 100)
        let one = try #require(graph.edges.first { $0.step == "one" && graph.starts.contains($0.from) })
        let row = graph.edges.filter { $0.from == one.to }
        // After both sends the sink has already taken at least one of the three
        // messages. Otherwise its inbox of capacity two would have overflowed.
        let afterBoth = try graph.states.compactMap { state -> Int? in
            let feeder = try #require(state.values[0].base as? Feeder)
            guard feeder.one && feeder.two else { return nil }
            let sink = try #require(state.values[1].base as? Sink)
            #expect(sink.got + Self.queued(composition, state) == 3)
            return sink.got
        }
        #expect(afterBoth.sorted() == [1, 2, 3])
        #expect(graph.states.count == 1 + 2 + 3 + 3)
        #expect(row.map(\.step) == ["sink_receive"])
        #expect(graph.failedAsserts.isEmpty && graph.uncountable.isEmpty)
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty && graph.stuck.isEmpty)
    }

    @Test func aFalseAssertInAMemberIsAFindingAtItsLine() throws {
        var composition = LinkedComposition(Feeder(), inputs: [], ports: [.to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }])
        composition.link(Sink(accepts: true, most: 2), role: "sink", heldBy: 0, capacity: 3, outputsHandler: "sinkSaid",
                         ports: [])
        let graph = try composition.explore()
        // The third message the sink takes fails its assert: that delivery is a finding, and no state has it taken.
        let failure = try #require(graph.failedAsserts.first)
        #expect((graph.states[failure.state].values[1].base as? Sink)?.got == 2)
        #expect(Self.queued(composition, graph.states[failure.state]) == 1)
        #expect(!graph.edges.contains { $0.from == failure.state && $0.step == failure.step })
        #expect(graph.edges.contains { $0.to == failure.state && $0.step == "sink_receive" })
        #expect(!graph.stuck.contains(failure.state))
        var sink = try #require(graph.states[failure.state].values[1].base as? Sink)
        let box = LinkedBox.inbox(of: 1).index
        let actual = try #require(graph.states[failure.state].queues[box].first?.input.base as? Sink.Input)
        let (_, recorded) = _firstFailedAssert { sink._apply(actual) }
        #expect(recorded == failure.reason)
        #expect(!graph.unaccepted.contains { $0.state == failure.state })
        #expect(graph.failedAsserts.allSatisfy { $0.step == "sink_receive" })
        #expect(graph.failedAsserts.allSatisfy {
            "\($0.reason)".hasPrefix("assert failed at LinkedCompositionTests/LinkedCompositionFindingsTests.swift:")
        })
        #expect(!graph.states.contains { ($0.values[1].base as? Sink)?.got == 3 })
    }

    @Test func aDeliveryDoesNotCountTheMessageItTakes() throws {
        // The echo's inbox holds one; each delivery takes it and sends one back to the same inbox.
        var composition = LinkedComposition(Starter(), inputs: [], ports: [.to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }])
        composition.link(Echo(), role: "echo", heldBy: 0, outputsHandler: "echoSaid", ports: [
            .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
        ])
        let graph = try composition.explore()
        let echoes = graph.edges.filter { $0.step == "echo_receive" }
        #expect(echoes.allSatisfy { Self.queued(composition, graph.states[$0.from]) == 1 })
        #expect(graph.states.contains { ($0.values[1].base as? Echo)?.got == 3 })
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty)
    }

    @Test func aStateLimitNeverLooksLikeACompleteGraph() throws {
        let composition = LinkedComposition(Copies(), inputs: [], ports: [])
        #expect(throws: ExplorationError.invalidStateLimit(0)) { try composition.explore(maximumStates: 0) }
        #expect(throws: ExplorationError.stateLimitExceeded(2)) { try composition.explore(maximumStates: 2) }
        let graph = try composition.explore(maximumStates: 3)
        #expect(graph.starts == [0])
        #expect(graph.edges.map(\.from) == [0, 1])
        #expect(graph.edges.map(\.to) == [1, 2])
        #expect(graph.states.enumerated().allSatisfy { graph.index[$0.element] == $0.offset })
    }

    @Test func eachStateHasTheTurnsOfItsOwnValue() throws {
        // Copy 1's turn adds copy 2, so copy 2's turn is a step only after it.
        let composition = LinkedComposition(Copies(), inputs: [], ports: [])
        let graph = try composition.explore()
        #expect(graph.states.count == 3)
        #expect(graph.edges.map(\.step).sorted() == ["tick(1)", "tick(2)"])
        let second = graph.edges.filter { $0.step == "tick(2)" }
        #expect(second.allSatisfy { (graph.states[$0.from].values[0].base as? Copies)?.copies == [1, 2] })
    }
}

/// A holder of copies, with one turn per copy it holds, each taken once. Copy 1's turn adds copy 2.
struct Copies: _LinkedModel, Hashable, TLAValueConvertible {
    enum Turn: Hashable, Sendable, CustomStringConvertible {
        case tick(Int)
        var description: String {
            switch self {
            case .tick(let copy): "tick(\(copy))"
            }
        }
    }
    var copies = [1]
    var done: Set<Int> = []
    var _said: [Never] = []

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        for copy in copies { try visit(.tick(copy)) }
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { .none }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ said: Never) -> Int {}
    mutating func _take(_ turn: Turn) -> Bool {
        guard case .tick(let copy) = turn, !done.contains(copy) else { return false }
        done.insert(copy)
        if copy == 1 { copies.append(2) }
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
    var tlaValue: TLAValue { .record(["copies": .tuple(copies.map { .int($0) }), "done": .int(done.count)]) }
}

/// Two turns, each once: `one` sends one message, `two` sends two.
struct Feeder: _LinkedModel, Hashable, TLAValueConvertible {
    enum Turn: Hashable, Sendable { case one, two, unknown }
    var uncountable = false
    var one = false
    var two = false
    var _said: [Sink.Input] = []

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.one)
        try visit(uncountable ? .unknown : .two)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots {
        switch turn {
        case .one: LinkSlots([1])
        case .two: LinkSlots([2])
        case .unknown: LinkSlots([LinkSlots.uncountable])
        }
    }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ said: Sink.Input) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .one:
            guard !one else { return false }
            one = true
            _said.append(.m)
        case .two, .unknown:
            guard !two else { return false }
            two = true
            _said += [.m, .m]
        }
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
    var tlaValue: TLAValue { .record(["one": .bool(one), "two": .bool(two)]) }
}

/// One turn, once: sends `hops(2)` to the echo.
struct Starter: _LinkedModel, Hashable, TLAValueConvertible {
    enum Turn: Hashable, Sendable { case start }
    var started = false
    var _said: [Echo.Input] = []

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) { try visit(.start) }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { LinkSlots([1]) }
    static func _sends(_ input: Never) -> LinkSlots {}
    static func _port(_ said: Echo.Input) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        guard !started else { return false }
        started = true
        _said.append(.hops(2))
        return true
    }
    mutating func _apply(_ input: Never) -> Bool {}
    var tlaValue: TLAValue { .record(["started": .bool(started)]) }
}

/// Takes every message, or (`accepts` false) refuses every one.
struct Sink: _LinkedModel, Hashable, TLAValueConvertible {
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case m
        var tlaValue: TLAValue { message("m") }
    }
    let accepts: Bool
    /// The most messages it can take: it asserts that it took no more.
    var most = Int.max
    var got = 0
    var _said: [Never] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { .none }
    static func _port(_ said: Never) -> Int {}
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        guard accepts else { return false }
        got += 1
        if got > most { _authoredAssertionFailed("took too many", file: #fileID, line: #line, column: #column) }
        return true
    }
    var tlaValue: TLAValue { .record(["got": .int(got)]) }
}

/// Sends each message it takes back to its own inbox with one hop fewer, until none are left.
struct Echo: _LinkedModel, Hashable, TLAValueConvertible {
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case hops(Int)
        var tlaValue: TLAValue {
            switch self {
            case .hops(let hops): message("hops", .tuple([.int(hops)]))
            }
        }
    }
    var got = 0
    var _said: [Input] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { LinkSlots([1]) }
    static func _port(_ said: Input) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        guard case .hops(let hops) = input else { return false }
        got += 1
        if hops > 0 { _said.append(.hops(hops - 1)) }
        return true
    }
    var tlaValue: TLAValue { .record(["got": .int(got)]) }
}
