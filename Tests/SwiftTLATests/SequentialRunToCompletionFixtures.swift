import SwiftTLA
import SwiftTLAMacros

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
