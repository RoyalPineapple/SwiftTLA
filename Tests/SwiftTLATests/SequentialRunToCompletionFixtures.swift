import SwiftTLA
import SwiftTLAMacros

/// Evaluates an append before the branch, but publishes it only if the other arm did not replace it.
@TLAModel
enum ConditionalCapturedCollection {
    struct Configuration {
        @TLADomain(Sequences(of: IntRange(0, through: 9))) package let input: [Int]
    }

    struct State {
        var input: [Int]
        var items: [Int] = [1]
        var observed: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ConditionalCapturedCollection") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, input: .value(config.input))
            Algorithm("ConditionalCapturedCollection") {
                Do(Action.advance) {
                    state.items.append(4)
                    If(state.input.count == 2) {
                        Assign(state.items, to: state.input)
                    }
                    Assign(state.observed, to: state.input[state.input.count - 1])
                    Stop()
                }
            }
        }
    }
}

/// Sums the configured input one element at a step, then appends the total to a log.
@TLAModel
enum SequentialInputSum {
    struct Configuration {
        @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]
    }

    struct State {
        var pending: [Int]
        var total: Int = 0
        var log: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case add
        case record
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SequentialInputSum") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                pending: .value(config.input))

            let sum = Algorithm(label: "SequentialInputSum") {
                While(Action.add, state.pending.count > 0) {
                    Assign(state.total, to: state.total + state.pending.head())
                    Assign(state.pending, to: state.pending.tail())
                }
                Do(Action.record) {
                    Assign(state.log, to: state.log.appending(state.total))
                }
            }
            sum
        }
    }
}

/// Doubles `value` three times. The larger start overflows on the second doubling.
@TLAModel
enum SequentialDoubling {
    struct State {
        var value: Int
        var rounds: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case grow
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialDoubling") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(SetExpr<Int>.literal(1, 2305843009213693952)))

            let doubling = Algorithm(label: "SequentialDoubling") {
                While(Action.grow, state.rounds < 3) {
                    Assign(state.value, to: state.value + state.value)
                    Assign(state.rounds, to: state.rounds + 1)
                }
            }
            doubling
        }
    }
}

/// The second step has two arms, and both can run.
@TLAModel
enum SequentialTwoArmStep {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case fork
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialTwoArmStep") { state in
            let algorithm = Algorithm(label: "SequentialTwoArmStep") {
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
            algorithm
        }
    }
}

/// The second step chooses one of two members.
@TLAModel
enum SequentialTwoMemberChoice {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case pick
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialTwoMemberChoice") { state in
            let algorithm = Algorithm(label: "SequentialTwoMemberChoice") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.pick) {
                    With(IntRange(2, through: 3)) { selected in Assign(state.value, to: selected) }
                }
            }
            algorithm
        }
    }
}

/// The second step waits for a value the first step never writes.
@TLAModel
enum SequentialBlockedStep {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
        case wait
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialBlockedStep") { state in
            let algorithm = Algorithm(label: "SequentialBlockedStep") {
                Do(Action.prepare) {
                    Assign(state.value, to: 1)
                }
                Do(Action.wait) {
                    Guard(state.value > 1)
                    Assign(state.value, to: 0)
                }
            }
            algorithm
        }
    }
}

/// Each step reads one script entry and changes a collection in one arm of a condition. An entry past the
/// end of `items` fails in its arm, and a large entry overflows `total` after the arms.
@TLAModel
enum ConditionalCollectionWrites {
    struct Configuration: Sendable {
        let script: [Int]
    }

    struct State {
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
@TLAModel
enum SequentialSendBetweenInlineSteps {
    struct State {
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
