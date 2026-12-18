import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ConfiguredAlgorithmBindingMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let limit: Int
    }

    @_FixtureState struct State {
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

            Algorithm("bindings", label: "Bindings") {
                let lengths = IntRange(1, through: config.limit)
                let domain = Sequences(of: Set<Int>([7]), lengths: lengths)
                let rows = domain

                Do(Action.adopt) {
                    With(rows) { selected in Assign(state.row, to: selected) }
                }
                Invariant("Bounded") { state.row.count <= config.limit }
            }
            Validation("one", label: "One") {
                Bind(config.limit, to: 1)
            }
            Validation("two", label: "Two") {
                Bind(config.limit, to: 2)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConfiguredSequenceDomainMachine {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1]), Set<Int>([1, 2])])) package let members: Set<Int>
        @TLADomain(Set<Set<Int>>([
                Set<Int>([]), Set<Int>([0]), Set<Int>([1, 2]), Set<Int>([0, 1, 2]), Set<Int>([-1, 0])
            ])) package let lengths: Set<Int>
    }

    @_FixtureState struct State {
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
            Validation("empty", label: "Empty") {
                Bind(config.members, to: Set<Int>([]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            Validation("one", label: "One") {
                Bind(config.members, to: Set<Int>([1]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            Validation("two", label: "Two") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([0, 1, 2]))
            }
            Validation("zeroLength", label: "Zero length") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([0]))
            }
            Validation("positiveLengths", label: "Positive lengths") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.lengths, to: Set<Int>([1, 2]))
            }
        }
    }
}

@TLAModel
struct NominalSequenceMachine {
    enum Choice: CaseIterable {
        case one, two
    }

    @TLADomain(SetExpr<FormalSet<Choice>>.literal(FormalSet<Choice>([Choice.one, Choice.two])))
    package let members: FormalSet<Choice>
    @TLADomain(IntRange(0, through: 2)) package let limit: Int

    private(set) var row: [Choice]

    init(members: FormalSet<Choice>, limit: Int) {
        self.members = members
        self.limit = limit
        row = anyOf(Array.all(of: members, counts: 0...limit))
    }

    @Action mutating func stay() throws { try require(true) }
    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= limit }
}
