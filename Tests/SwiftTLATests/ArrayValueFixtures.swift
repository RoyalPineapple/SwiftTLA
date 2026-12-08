import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ArrayValueMachine {
    enum Choice: String, CaseIterable, FiniteTLAValueDomain {
        case one, two
        static let finiteValues = allCases
        static var defaultValue: Self { .one }
        var tlaValue: TLAValue { .constant(rawValue) }
    }

    struct Configuration {
        @TLADomain(Set<[Int]>([[Int](), [Int]([2, 1, 2])])) package let input: [Int]
    }

    struct State {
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
            let empty = SwiftTLA.Validation(label: "Empty") { Bind(config.input, to: Array<Int>([])) }
            empty
            let repeated = SwiftTLA.Validation(label: "Repeated") { Bind(config.input, to: Array<Int>([2, 1, 2])) }
            repeated
        }
    }
}

@TLAModel
enum ArrayAppendReadMachine {
    struct State {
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

@TLAModel
enum ArrayReadOutsideDomainMachine {
    struct State {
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

@TLAModel
enum SequenceEditBoundsMachine {
    struct State {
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

@TLAModel
enum EmptySequenceReadMachine {
    struct State {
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

@TLAModel
enum ArrayPredicateSearchMachine {
    struct Configuration {
        @TLADomain(Sequences(of: IntRange(-1, through: 3))) package let input: [Int]
    }

    struct State {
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
                state.kept.set(state.values.filter { divisor in 1 % divisor == 0 })
            }
            Do(Action.map) {
                state.matches.set(state.values.filter { $0 != 2 }.map { 1 % $0 == 0 })
            }
            Do(Action.search) {
                state.found.set(state.values.contains(where: { 1 % $0 == 0 }))
            }
        }
    }
}
