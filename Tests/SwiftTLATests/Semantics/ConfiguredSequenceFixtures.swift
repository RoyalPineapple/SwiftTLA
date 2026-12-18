import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// An action names its configured sequence domain through local aliases; the choice still reads the configured limit.
@TLAModel(named: "ConfiguredAlgorithmBindingMachine")
struct ConfiguredAlgorithmBindingMachine {
    let limit: Int

    private(set) var row: [Int] = []

    @Action mutating func adopt() throws {
        let lengths = 1...limit
        let domain = Array.all(of: Set([7]), counts: lengths)
        let rows = domain
        row = try #oneOf(rows)
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= limit }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("one", label: "One", configuration: .init(limit: 1), checking: [.Bounded]),
            .run("two", label: "Two", configuration: .init(limit: 2), checking: [.Bounded])
        ]
    }
}

@TLAModel(.fixture)
enum ConfiguredSequenceDomainMachine {
    @_FixtureConfiguration struct Configuration {
        package let members: Set<Int>
        package let lengths: Set<Int>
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

    package let members: FormalSet<Choice>
    package let limit: Int

    private(set) var row: [Choice]

    init(members: FormalSet<Choice>, limit: Int) {
        self.members = members
        self.limit = limit
        row = #anyOf(Array.all(of: members, counts: 0...limit))
    }

    @Action mutating func stay() throws { try #when(true) }
    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= limit }
}
