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

    @Test func aStepWaitsUntilEveryMailboxItCanSendToHasRoomForTheMost() {
        let composition = Self.feeding(capacity: 2)
        let graph = composition.explore()
        // `two` needs room for two: with one queued in a mailbox of two it waits; from empty it runs.
        let twos = graph.edges.filter { $0.step == "two" }
        #expect(!twos.isEmpty)
        #expect(twos.allSatisfy { Self.queued(composition, graph.states[$0.from]) == 0 })
        // `one` waits behind two queued, and runs with one queued.
        #expect(graph.edges.filter { $0.step == "one" }.allSatisfy { Self.queued(composition, graph.states[$0.from]) < 2 })
        #expect(graph.edges.contains { $0.step == "one" && Self.queued(composition, graph.states[$0.from]) == 1 })
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty && graph.stuck.isEmpty)
    }

    @Test func anUncountableStepRefusesTheCheckEvenWhenAnotherMoveIsAvailable() throws {
        var composition = LinkedComposition(Feeder(uncountable: true), inputs: [], ports: [
            .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
        ])
        composition.link(Sink(accepts: true), role: "sink", heldBy: 0, capacity: 2, outputsHandler: "sinkSaid", ports: [])
        // After one, the sink can still receive, but the checker cannot decide whether the second batch fits.
        let side = CompositionSide(composition, checkDeadlock: true)
        do {
            _ = try ComposedCheck(side, budget: 100)
            Issue.record("The checker judged an incomplete graph.")
        } catch let refusal as ComposedRefusal {
            #expect(refusal.action == "step unknown because its message count is unbounded")
        }
    }

    @Test func anEmptyMailboxTakesAStepThatOverfillsItAndTheOverfillIsAFinding() {
        let composition = Self.feeding(capacity: 1)
        let graph = composition.explore()
        #expect(graph.edges.contains { $0.step == "two" })
        #expect(!graph.overfilled.isEmpty)
        #expect(graph.overfilled.allSatisfy { Self.queued(composition, graph.states[$0]) == 2 })
    }

    @Test func aRefusedFrontMessageIsAFindingAndLeavesTheSystemStuck() {
        let composition = Self.feeding(capacity: 2, accepts: false)
        let graph = composition.explore()
        #expect(!graph.unaccepted.isEmpty)
        #expect(graph.unaccepted.allSatisfy { $0.box == LinkedBox.inbox(of: 1).index })
        // After either turn the other waits for room the refused message never frees: three states, two stuck.
        #expect(graph.states.count == 3)
        #expect(Set(graph.stuck.map { Self.queued(composition, graph.states[$0]) }) == [1, 2])
        #expect(!graph.edges.contains { $0.step == "sink_receive" })
    }

    @Test func aFalseAssertInAMemberIsAFindingAtItsLine() throws {
        var composition = LinkedComposition(Feeder(), inputs: [], ports: [.to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }])
        composition.link(Sink(accepts: true, most: 2), role: "sink", heldBy: 0, capacity: 3, outputsHandler: "sinkSaid",
                         ports: [])
        let graph = composition.explore()
        // The third message the sink takes fails its assert: that delivery is a finding, and no state has it taken.
        let failure = try #require(graph.failedAsserts.first)
        let side = CompositionSide(composition, checkDeadlock: true)
        #expect(throws: failure.reason) { _ = try ComposedCheck(side, budget: 100) }
        #expect(graph.failedAsserts.allSatisfy { $0.step == "sink_receive" })
        #expect(graph.failedAsserts.allSatisfy {
            "\($0.reason)".hasPrefix("assert failed at LinkedCompositionTests/LinkedCompositionFindingsTests.swift:")
        })
        #expect(!graph.states.contains { ($0.values[1].base as? Sink)?.got == 3 })
    }

    @Test func aDeliveryDoesNotCountTheMessageItTakes() {
        // The echo's inbox holds one; each delivery takes it and sends one back to the same inbox.
        var composition = LinkedComposition(Starter(), inputs: [], ports: [.to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }])
        composition.link(Echo(), role: "echo", heldBy: 0, outputsHandler: "echoSaid", ports: [
            .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
        ])
        let graph = composition.explore()
        let echoes = graph.edges.filter { $0.step == "echo_receive" }
        #expect(echoes.allSatisfy { Self.queued(composition, graph.states[$0.from]) == 1 })
        #expect(graph.states.contains { ($0.values[1].base as? Echo)?.got == 3 })
        #expect(graph.overfilled.isEmpty && graph.unaccepted.isEmpty)
    }

    @Test func eachStateHasTheTurnsOfItsOwnValue() {
        // Copy 1's turn adds copy 2, so copy 2's turn is a step only after it.
        let composition = LinkedComposition(Copies(), inputs: [], ports: [])
        let graph = composition.explore()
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
