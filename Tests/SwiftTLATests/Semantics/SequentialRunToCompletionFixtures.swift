import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Independent Do permits a later write to supersede the append. A PlusCal label cannot write items twice.
@TLAModel(.fixture)
enum ConditionalCapturedCollection {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Sequences(of: IntRange(0, through: 9))) package let input: [Int]
    }

    @_FixtureState struct State {
        var input: [Int]
        var items: [Int] = [1]
        var observed: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ConditionalCapturedCollection") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, input: .value(config.input))
            Do(Action.advance) {
                state.items.append(4)
                If(state.input.count == 2) {
                    Assign(state.items, to: state.input)
                }
                Assign(state.observed, to: state.input[state.input.count - 1])
            }
        }
    }
}

/// Sums the configured input one element at a step, then appends the total to a log.
@TLAModel
struct SequentialInputSum {
    @TLADomain(Array.all(of: -1...3)) package let input: [Int]

    private(set) var pending: [Int]
    private(set) var total = 0
    private(set) var log: [Int] = []

    init(input: [Int]) {
        self.input = input
        pending = input
    }

    @Process("sum", label: "SequentialInputSum")
    private static func run() async throws {
        while try await add() {}
        try await record()
    }

    private mutating func add() -> Bool {
        if pending.isEmpty {
            return false
        } else {
            total += pending[0]
            pending = Array(pending.dropFirst())
            return true
        }
    }

    private mutating func record() { log.append(total) }
}

/// Doubles `value` three times. The larger start overflows on the second doubling.
@TLAModel
struct SequentialDoubling {
    private(set) var value: Int = anyOf(Set([1, 2_305_843_009_213_693_952]))
    private(set) var rounds = 0

    @Process("doubling", label: "SequentialDoubling")
    private static func run() async throws {
        while try await grow() {}
    }

    private mutating func grow() -> Bool {
        if rounds < 3 {
            value += value
            rounds += 1
            return true
        } else {
            return false
        }
    }
}

/// The second step has two arms, and both can run.
@TLAModel(.fixture)
enum SequentialTwoArmStep {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case fork
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialTwoArmStep") { state in
            Algorithm("algorithm", label: "SequentialTwoArmStep") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.fork) {
                    Either {
                        Assign(state.value, to: 2)
                    } or: {
                        Assign(state.value, to: 3)
                    }
                }
            }
        }
    }
}

/// The second step chooses one of two members.
@TLAModel
struct SequentialTwoMemberChoice {
    private(set) var value = 0

    @Process("algorithm", label: "SequentialTwoMemberChoice")
    private static func run() async throws {
        try await prepare()
        try await pick()
    }

    private mutating func prepare() { value = 1 }

    private mutating func pick() throws {
        let selected = try oneOf(2...3)
        value = selected
    }
}

/// The second step waits for a value the first step never writes.
@TLAModel
struct SequentialBlockedStep {
    private(set) var value = 0

    @Process("algorithm", label: "SequentialBlockedStep")
    private static func run() async throws {
        try await prepare()
        try await wait()
    }

    private mutating func prepare() { value = 1 }

    private mutating func wait() throws {
        try require(value > 1)
        value = 0
    }
}

/// Each step reads one script entry and changes a collection in one arm of a condition. An entry past the
/// end of `items` fails in its arm, and a large entry overflows `total` after the arms.
@TLAModel(.fixture)
enum ConditionalCollectionWrites {
    @_FixtureConfiguration struct Configuration: Sendable {
        let script: [Int]
    }

    @_FixtureState struct State {
        var items: [Int] = [5, 6, 7]
        var seen: Set<Int> = Set<Int>()
        var counts: [Int: Int] = [:]
        var cursor: Int = 0
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case apply
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ConditionalCollectionWrites") { state, config in
            Algorithm("ConditionalCollectionWrites", fairness: .weak) {
                While(Action.apply, state.cursor < config.script.count) {
                    state.cursor += 1
                    If(config.script[state.cursor] > 10) {
                        // A position past the end of `items` fails here.
                        state.items[config.script[state.cursor] - 10].set(state.total)
                        Assign(state.seen, to: state.seen.inserting(config.script[state.cursor]))
                    }.ElseIf(config.script[state.cursor] > 5) {
                        state.items.swapAt(config.script[state.cursor] - 5, state.items.count)
                        Assign(state.counts,
                               to: state.counts.updatingValue(state.items[1], forKey: config.script[state.cursor]))
                    }.ElseIf(config.script[state.cursor] > 0) {
                        state.items.append(state.total)
                        Assign(state.seen, to: state.seen.removing(config.script[state.cursor] + 10))
                    } else: {
                        // The whole value, in the arm beside the in-place writes of the same variable.
                        Assign(state.items, to: state.items.appending(state.total).appending(state.cursor))
                    }
                    state.total += config.script[state.cursor]
                }
            }
        }
    }
}

/// `pick` has two arms, of which one can run, so the run sends it. The steps around it append to and
/// write `items` in its own buffer, before and after the machine's state takes the run's locals.
@TLAModel(.fixture)
enum SequentialSendBetweenInlineSteps {
    @_FixtureState struct State {
        var items: [Int] = [Int]()
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case grow
        case finish
        case pick
        case mark
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialSendBetweenInlineSteps") { state in
            Algorithm("SequentialSendBetweenInlineSteps", fairness: .weak) {
                While(Action.grow, state.rounds < 4) {
                    state.items.append(state.rounds)
                    Goto(Action.pick)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.pick) {
                    Either {
                        Guard(state.rounds % 2 == 0)
                        state.items.append(10)
                    } or: {
                        Guard(state.rounds % 2 == 1)
                        Assign(state.items, to: state.items.appending(20))
                    }
                }
                Do(Action.mark) {
                    state.items[1].set(state.rounds)
                    state.rounds += 1
                    Goto(Action.grow)
                }
            }
        }
    }
}
