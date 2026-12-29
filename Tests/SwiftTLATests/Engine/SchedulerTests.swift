@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The scheduler keeps every fairness mark the check assumes, while turns join, leave, and are offered and withdrawn
/// between any two picks; and it serves a strongly fair turn that an order kept by position starves.
struct SchedulerTests {
    private typealias Rule = SwiftTLAEngineModels.Scheduler
    private typealias Machine = Rule

    @Test("An arrival before park keeps the drain and an arrival after park starts another")
    func arrivalAtPark() throws {
        var scheduler = Rule(count: 1)
        try scheduler.join(turn: 1)
        try scheduler.offer(turn: 1)
        try scheduler.withdraw(turn: 1)
        #expect(scheduler.reserved)
        try scheduler.offer(turn: 1)
        #expect(throws: Refusal.self) { try scheduler.park() }
        #expect(scheduler.reserved && scheduler.ready == [1])
        try scheduler.withdraw(turn: 1)
        try scheduler.park()
        #expect(!scheduler.reserved)
        try scheduler.offer(turn: 1)
        #expect(scheduler.reserved && scheduler.ready == [1])
    }

    private static func scenario(count: Int) -> CheckRequest<Machine> {
        .init("Scheduler", configuration: .init(count: count), checking: Set(Machine.Property.allCases), deadlock: nil)
    }

    @Test("Every reachable state keeps the claims, and turns are passed over fewer times than there are turns",
          arguments: [1, 2, 3])
    func keepsTheClaims(count: Int) throws {
        let report = try Self.scenario(count: count).checkReport(maximumStates: 200_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        let states = graph.transitions.keys.map(\.state)
        // Not vacuous: a turn is passed over as often as the claim allows, every turn has a place, and a turn that left
        // keeps its place, and what it was passed over.
        #expect(states.contains { state in state.overtaken.contains(count - 1) })
        #expect(states.contains { state in state.order.count == count })
        #expect(states.contains { state in
            state.order.contains { turn in !state.present.contains(turn) && state.overtaken[turn - 1] > 0 }
        } == (count > 1))
        print("Scheduler: \(count) turns, \(graph.transitions.count) states")
    }

    // MARK: The run that starves a turn when the order is kept by position

    /// A holder with processes `a` and `t` and owned copies `k1` and `k2`, read in the order a, k1, k2, t. An input
    /// pairs copies and makes turns ready; a's turn pairs the copies that are missing and withdraws t; each copy's one
    /// turn removes it. The inputs are TLC's counterexample from the review of the runtime design (configuration I2):
    /// two to start, then two that repeat forever. t is ready once in every repeat, so a strongly fair t must run.
    private enum Turn: Int, CaseIterable { case a = 1, k1, k2, t }
    private struct Input { let pair: Set<Turn>; let ready: Set<Turn> }
    private static let start = [Input(pair: [], ready: [.t]), Input(pair: [], ready: [.t, .a])]
    private static let repeating = [Input(pair: [.k2], ready: [.k2, .a]), Input(pair: [.k1], ready: [.t, .k1, .a])]

    /// Runs the start and then `rounds` repeats, each input until quiet, with `pick` choosing among the ready turns
    /// (both in reading order), and returns how often t ran in the repeats.
    private static func timesTRan(rounds: Int, pick: (_ ready: [Turn], _ present: [Turn]) -> Turn,
                                  leave: (Turn) -> Void) -> Int {
        var present: Set<Turn> = [.a, .t]
        var runs = 0
        for (index, input) in (start + (0..<rounds).flatMap { _ in repeating }).enumerated() {
            present.formUnion(input.pair)
            var ready = input.ready
            while !ready.isEmpty {
                let turn = pick(Turn.allCases.filter(ready.contains), Turn.allCases.filter(present.contains))
                ready.remove(turn)
                switch turn {
                case .a:
                    let paired = Set([Turn.k1, .k2]).subtracting(present)
                    present.formUnion(paired)
                    ready.formUnion(paired)
                    ready.remove(.t)
                case .k1, .k2:
                    present.remove(turn)
                    leave(turn)
                case .t:
                    runs += index >= start.count ? 1 : 0
                }
            }
        }
        return runs
    }

    @Test("Kept by position, today's order starves the strongly fair turn; kept by turn, it runs every repeat")
    func servesATurnThatPositionsStarve() {
        // Today's SystemScheduling, oldest first: each turn that exists now is numbered in reading order.
        var positions = SystemScheduling.firstOrder(count: Turn.allCases.count)
        let starved = Self.timesTRan(rounds: 20, pick: { ready, present in
            let number = { (turn: Turn) in present.firstIndex(of: turn)! + 1 }
            let chosen = SystemScheduling.nextToRun(order: positions, enabled: ready.map(number), oldestFirst: true)
            positions = SystemScheduling.afterRunning(chosen, in: positions)
            return present[chosen - 1]
        }, leave: { _ in })
        #expect(starved == 0)

        // This scheduler: the order is kept by the turn itself, and a turn that leaves keeps its place.
        var order: [Int] = []
        let served = Self.timesTRan(rounds: 20, pick: { ready, _ in
            let numbers = ready.map(\.rawValue)
            order = Rule.joined(numbers, to: order)
            let chosen = Rule.next(of: numbers, in: order)
            order = Rule.afterRunning(chosen, in: order)
            return Turn(rawValue: chosen)!
        }, leave: { _ in })
        #expect(served == 20)
    }

    // MARK: The run that starves a copy paired again when a turn that leaves is forgotten

    /// A holder with a process `a` (read first) and an owned copy `k`, `@Fair(.strong)`. a's turn removes k; an input,
    /// taken only when the holder is quiet, pairs k again under the same id, so k is the same turn to the check, and
    /// ready after every input. The run of the soundness review of this scheduler (its Holder.tla).
    private static func timesCopyRan(inputs: Int, forgetOnLeave: Bool) -> Int {
        let (a, k) = (1, 2)
        var order: [Int] = []
        var paired = true
        var runs = 0
        for _ in 0..<inputs {
            var ready = paired ? [a, k] : [a]
            while !ready.isEmpty {
                order = Rule.joined(ready, to: order)
                let chosen = Rule.next(of: ready, in: order)
                order = Rule.afterRunning(chosen, in: order)
                ready = ready.filter { $0 != chosen }
                if chosen == a {
                    paired = false
                    ready = ready.filter { $0 != k }
                    if forgetOnLeave { order = order.filter { $0 != k } }
                } else {
                    runs += 1
                }
            }
            paired = true
        }
        return runs
    }

    @Test("A copy removed and paired again keeps its place, so a strongly fair copy runs; forgotten, it never does")
    func servesACopyPairedAgain() {
        #expect(Self.timesCopyRan(inputs: 100, forgetOnLeave: true) == 0)
        // The first input runs a first: k has no place yet, and reading order puts a ahead.
        #expect(Self.timesCopyRan(inputs: 100, forgetOnLeave: false) == 99)
    }

    // MARK: The run that starves a turn when the order starts afresh on every input

    /// Two turns, each made ready by one `poke` input: `cancel` (read first) takes the poke back, and `serve` is
    /// `@Fair(.strong)`. The poke model of "Support copies that hold other models" (PokedServer): `#check` says every
    /// poke is served, and an app whose order starts afresh on every input runs `cancel` first every time.
    private static func timesServed(pokes: Int, pick: (_ ready: [Int]) -> Int, startOfInput: () -> Void) -> Int {
        let (cancel, serve) = (1, 2)
        var served = 0
        for _ in 0..<pokes {
            startOfInput()
            var ready = [cancel, serve]
            while !ready.isEmpty {
                let turn = pick(ready)
                ready = turn == cancel ? [] : ready.filter { $0 != turn }
                served += turn == serve ? 1 : 0
            }
        }
        return served
    }

    @Test("An order that starts afresh on every input never serves the strong turn; one that lasts serves it")
    func servesAStrongTurnAcrossInputs() {
        var order: [Int] = []
        let pick = { (ready: [Int]) -> Int in
            order = Rule.joined(ready, to: order)
            let chosen = Rule.next(of: ready, in: order)
            order = Rule.afterRunning(chosen, in: order)
            return chosen
        }
        #expect(Self.timesServed(pokes: 1000, pick: pick, startOfInput: { order = [] }) == 0)
        // The lasting order starts empty too: the first poke reads cancel first, and every later one is served.
        order = []
        #expect(Self.timesServed(pokes: 1000, pick: pick, startOfInput: {}) == 999)
    }
}
