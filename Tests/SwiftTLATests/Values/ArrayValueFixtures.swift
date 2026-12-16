import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ArrayValueMachine {
    enum Choice: CaseIterable {
        case one, two
    }

    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<[Int]>([[Int](), [Int]([2, 1, 2])])) package let input: [Int]
    }

    @_FixtureState struct State {
        var row: [Int] = [Int]()
        var choices: [Choice]
    }

    enum Action: String, CaseIterable, Sendable {
        case adopt
        case remove
        case select
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ArrayValueMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                choices: .value(Array<Choice>([.one, .two, .one])))

            Do(Action.adopt) { Assign(state.row, to: config.input.appending(3)) }
            Do(Action.remove) {
                Guard(state.row.count > 0)
                Assign(state.row, to: state.row.removing(at: 1.expr))
            }
            Do(Action.select) { Assign(state.row, to: state.row.selecting { element in element != 2 }) }
            Invariant("Shape") { state.row.count <= 4 && state.choices.count == 3 && state.choices[1.expr] == Choice.one }
            Validation("empty", label: "Empty") { Bind(config.input, to: Array<Int>([])) }
            Validation("repeated", label: "Repeated") { Bind(config.input, to: Array<Int>([2, 1, 2])) }
        }
    }
}

@TLAModel(.fixture)
enum ArrayAppendReadMachine {
    @_FixtureState struct State {
        var sequence: [Int] = [Int]()
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case push
        case pop
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ArrayAppendReadMachine") { state in
            Do(Action.push) {
                Guard(state.sequence.count == 0)
                Assign(state.sequence, to: state.sequence.appending(42))
            }
            Do(Action.pop) {
                Guard(state.sequence.count > 0)
                Assign(state.result, to: state.sequence[1.expr])
            }
        }
    }
}

@TLAModel(.fixture)
enum ArrayReadOutsideDomainMachine {
    @_FixtureState struct State {
        var sequence: [Int] = [Int]()
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case read
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ArrayReadOutsideDomainMachine") { state in
            Do(Action.read) { Assign(state.result, to: state.sequence[1.expr]) }
        }
    }
}

@TLAModel(.fixture)
enum SequenceEditBoundsMachine {
    @_FixtureState struct State {
        var row: [Int]
        var position: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case remove
        case prefix
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequenceEditBoundsMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                row: .value(Array<Int>([4, 5])),
                position: .oneOf(IntRange(2, through: 3)))

            Do(Action.remove) { Assign(state.row, to: state.row.removing(at: state.position)) }
            Do(Action.prefix) { Assign(state.row, to: state.row.prefix(length: state.position)) }
        }
    }
}

@TLAModel(.fixture)
enum EmptySequenceReadMachine {
    @_FixtureState struct State {
        var sequence: [Int] = [Int]()
        var head: Int = 0
        var tail: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case readHead
        case readTail
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EmptySequenceReadMachine") { state in
            Do(Action.readHead) { Assign(state.head, to: state.sequence.head()) }
            Do(Action.readTail) { Assign(state.tail, to: state.sequence.tail()) }
        }
    }
}

@TLAModel(.fixture)
enum ArrayPredicateSearchMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]
    }

    @_FixtureState struct State {
        var values: [Int]
        var found: Bool = false
        var kept: [Int] = [Int]()
        var matches: [Bool]
    }

    enum Action: String, CaseIterable, Sendable {
        case filter
        case map
        case search
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ArrayPredicateSearchMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                values: .value(config.input),
                matches: .value([Bool]()))

            Do(Action.filter) {
                state.kept.set(state.values.filter { divisor in 1.modulo(divisor) == 0 })
            }
            Do(Action.map) {
                state.matches.set(state.values.filter { $0 != 2 }.map { 1.modulo($0) == 0 })
            }
            Do(Action.search) {
                state.found.set(state.values.contains(where: { 1.modulo($0) == 0 }))
            }
        }
    }
}

@TLAModel(.fixture)
enum SequenceDirectionMachine {
    @_FixtureState struct State {
        var values: [Int] = [1, 2, 3]
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case subtractLeft, subtractRight, prepareOverflow, prepareReversedOverflow, sumLeft, sumRight
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.subtractLeft) { state.result.set(state.values.reduce(10) { $0 - $1 }) }
            Do(Action.subtractRight) { state.result.set(state.values.foldRight(10) { $0 - $1 }) }
            Do(Action.prepareOverflow) { state.values.set([Int.max, 1, -1]) }
            Do(Action.prepareReversedOverflow) { state.values.set([-1, 1, Int.max]) }
            Do(Action.sumLeft) { state.result.set(state.values.reduce(0) { sum, item in sum + item }) }
            Do(Action.sumRight) { state.result.set(state.values.foldRight(0) { item, sum in item + sum }) }
        }
    }
}

@TLAModel(.fixture)
enum SequenceModuloDirectionMachine {
    @_FixtureState struct State {
        var values: [Int] = [1, 2, 3]
        var result: Int = -1
    }

    enum Action: String, CaseIterable, Sendable {
        case prepareForward, prepareBackward, foldLeft, foldRight
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.prepareForward) { state.values.set([2, 3, 4]) }
            Do(Action.prepareBackward) { state.values.set([4, 3, 2]) }
            Do(Action.foldLeft) { state.result.set(state.values.reduce(3) { accumulated, item in item.modulo(accumulated) }) }
            Do(Action.foldRight) { state.result.set(state.values.foldRight(3) { item, accumulated in item.modulo(accumulated) }) }
        }
    }
}

@TLAModel(.fixture)
enum FlagFoldMachine {
    @_FixtureState struct State {
        var flags: [Bool] = [true, false]
        var forward: Bool = false
        var backward: Bool = false
        var finished: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case scan }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.scan, when: !state.finished) {
                state.forward.set(state.flags.reduce(false) { seen, flag in !seen && flag })
                state.backward.set(state.flags.foldRight(false) { flag, seen in !seen && flag })
                state.finished.set(true)
            }
            Invariant("Directions") { !state.finished || (!state.forward && state.backward) }
        }
    }
}

@TLAModel(.fixture)
enum CheckedSequenceFoldMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Sequences(of: IntRange(8, through: 11))) let input: [Int]
    }

    @_FixtureState struct State {
        var values: [Int]
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case direct, captured }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope, values: .value(config.input))
            Do(Action.direct, when: state.result == 0) {
                state.result.set(state.values.foldRight(3) { item, accumulated in item.modulo(accumulated) })
            }
            Do(Action.captured, when: state.result == 0) {
                let folded: Expr<Int> = state.values.foldRight(3) { item, accumulated in item.modulo(accumulated) }
                state.result.set(folded)
            }
            Invariant("CorrectFold") { state.result == 0 || state.result == 1 }
        }
    }
}
