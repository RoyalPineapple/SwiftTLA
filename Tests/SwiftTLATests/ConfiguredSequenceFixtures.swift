import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ConfiguredAlgorithmBindingMachine {
    struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let limit: Int
    }

    struct State {
        var row: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case adopt
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredAlgorithmBindingMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                row: .value(Array<Int>([])))

            let bindings = Algorithm(label: "Bindings") {
                let lengths = IntRange(1, through: config.limit)
                let domain = Sequences(of: Set<Int>([7]), lengths: lengths)
                let rows = domain

                Do(Action.adopt) {
                    With(rows) { selected in Assign(state.row, to: selected) }
                }
                Invariant("Bounded") { state.row.count <= config.limit }
            }
            bindings
            SwiftTLA.Validation("one", label: "One") {
                Bind(config.limit, to: 1)
            }
            SwiftTLA.Validation("two", label: "Two") {
                Bind(config.limit, to: 2)
            }
        }
    }
}

@TLAModel
enum ConfiguredSequenceDomainMachine {
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2])])) package let members: Set<Int>
        @TLADomain(Set<Set<Int>>([
                Set<Int>([]), Set<Int>([0]), Set<Int>([1, 2]), Set<Int>([0, 1, 2]), Set<Int>([-1, 0])
            ])) package let lengths: Set<Int>
    }

    struct State {
        var row: [Int]
        var sorted: [Int]
        var zeroBased: ZeroBasedSequence<Int>
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredSequenceDomainMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                row: .oneOf(Sequences(of: config.members, lengths: config.lengths)),
                sorted: .oneOf(SortedSequences(of: config.members, lengths: config.lengths)),
                zeroBased: .oneOf(ZeroBasedSequences(of: config.members, lengths: config.lengths)))

            Do(Action.stay) { Skip() }
            Invariant("Bounded") { state.row.count <= 2 && state.sorted.count <= 2 && state.zeroBased.count <= 2 }
            SwiftTLA.Validation("empty", label: "Empty") {
                Bind(config.members, to: Set<Int>([]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            SwiftTLA.Validation("one", label: "One") {
                Bind(config.members, to: Set<Int>([1]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            SwiftTLA.Validation("two", label: "Two") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            SwiftTLA.Validation("zeroLength", label: "Zero length") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([0]))
            }
            SwiftTLA.Validation("positiveLengths", label: "Positive lengths") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([1, 2]))
            }
        }
    }
}

@TLAModel
enum NominalSequenceMachine {
    enum Choice: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case one, two
        static let finiteValues = allCases
        static var defaultValue: Self { .one }
        var tlaValue: TLAValue { .constant(rawValue) }
    }

    struct Configuration {
        @TLADomain(SetExpr<FormalSet<Choice>>.literal(FormalSet<Choice>([Choice.one, Choice.two])))
        package let members: FormalSet<Choice>
        @TLADomain(IntRange(0, through: 2)) package let limit: Int
    }

    struct State {
        var row: [Choice]
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "NominalSequenceMachine") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                row: .oneOf(Sequences(of: config.members, lengths: IntRange(0, through: config.limit))))

            Do(Action.stay) { Skip() }
            Invariant("Bounded") { state.row.count <= config.limit }
            SwiftTLA.Validation("nominal", label: "Nominal") {
                Bind(config.members, to: FormalSet<Choice>([.one, .two]))
                Bind(config.limit, to: 2)
            }
        }
    }
}
