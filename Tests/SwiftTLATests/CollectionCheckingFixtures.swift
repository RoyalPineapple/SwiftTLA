import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SetStepMachine {
    struct State {
        var seen: Set<Int>
    }

    enum Action: String, CaseIterable, Sendable {
        case add
        case remove
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SetStepMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                seen: .value(Set<Int>()))

            Do(Action.add) { Assign(state.seen, to: state.seen.inserting(1)) }
            Do(Action.remove) {
                Guard(state.seen.contains(1))
                Assign(state.seen, to: state.seen.removing(1))
            }
            Invariant("bounded") { state.seen.isEmpty || state.seen.contains(1) }
        }
    }
}

@TLAModel
enum ArrayStepMachine {
    struct State {
        var values: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case append
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ArrayStepMachine") { state in
            Do(Action.append) {
                Guard(state.values.count < 2)
                Assign(state.values, to: state.values.appending(1))
            }
            Invariant("bounded") { state.values.count <= 2 }
        }
    }
}

@TLAModel
enum SequenceConcatenationMachine {
    struct State {
        var front: [Int]
        var back: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case combine
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequenceConcatenationMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                front: .value([Int]([1])),
                back: .value([Int]([2, 2])))

            Do(Action.combine) {
                Guard(state.front.count == 1)
                Assign(state.front, to: state.front.concatenating(state.back))
            }
            Invariant("bounded") { state.front.count <= 3 && state.back.count == 2 }
        }
    }
}

@TLAModel
enum FallibleSequenceConcatenationMachine {
    struct State {
        var front: [Int]
        var back: [Int]
        var frontLength: Int
        var backLength: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case combine
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceConcatenationMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                front: .value([Int]([1])),
                back: .value([Int]([2, 2])),
                frontLength: .oneOf(IntRange(1, through: 2)),
                backLength: .oneOf(IntRange(2, through: 3)))

            Do(Action.combine) {
                Assign(state.front, to: state.front.prefix(length: state.frontLength)
                    .concatenating(state.back.prefix(length: state.backLength)))
            }
        }
    }
}

@TLAModel
enum FallibleSequenceAppendMachine {
    struct State {
        var values: [Int]
        var length: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case append
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceAppendMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([Int]([1])),
                length: .oneOf(IntRange(1, through: 2)))

            Do(Action.append) {
                Assign(state.values, to: state.values.prefix(length: state.length).appending(3))
            }
        }
    }
}

@TLAModel
enum FallibleSequenceLengthMachine {
    struct State {
        var values: [Int]
        var length: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case measure
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceLengthMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([Int]([1])),
                length: .oneOf(IntRange(1, through: 2)))

            Do(Action.measure) {
                Assign(state.result, to: state.values.prefix(length: state.length).count)
            }
        }
    }
}

@TLAModel
enum FallibleSequenceHeadMachine {
    struct State {
        var values: [Int]
        var length: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case readHead
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceHeadMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([Int]([1])),
                length: .oneOf(IntRange(0, through: 2)))

            Do(Action.readHead) {
                Assign(state.result, to: state.values.prefix(length: state.length).head())
            }
        }
    }
}

@TLAModel
enum FiniteInitialStepMachine {
    struct State {
        var phase: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FiniteInitialStepMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                phase: .oneOf(Set<Int>([1, 2])))

            Do(Action.prepare) {
                Guard(state.phase == 1)
                Assign(state.phase, to: 2)
            }
            Invariant("knownPhase") { state.phase == 1 || state.phase == 2 }
        }
    }
}

@TLAModel
enum OrderedCollectionCommitFailure {
    struct Configuration {
        @TLADomain(IntRange(0, through: 1)) package let start: Int
    }

    struct State {
        var queue: [Int]
        var entries: [Int: Int]
        var divisor: Int
        var number: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case replace
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "OrderedCollectionCommitFailure") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                queue: .value([Int]([3, 5])),
                entries: .value([0: 11, 1: 13]),
                divisor: .value(config.start),
                number: .value(Int.max))

            Do(Action.advance) {
                state.queue.set(state.queue.appending(1))
                state.divisor.set(1 / state.divisor)
                state.number.set(state.number + 1)
            }
            Do(Action.replace) {
                state.entries[0].set(99)
                state.divisor.set(1 / state.divisor)
                state.number.set(state.number + 1)
            }
        }
    }
}
