import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SymbolicConfigurationModel {
    @_FixtureState struct State { var sequence: [Int] }
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) let members: Set<Int>
        @TLADomain(from: \Configuration.members, { members in Sequences(of: members) }) let input: [Int]
        @TLADomain(IntRange(0, through: 1_000_000_000)) let limit: Int
    }
    enum Action: String, CaseIterable, Sendable { case append, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SymbolicConfiguration") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, sequence: .value(config.input))
            Algorithm("symbolicConfiguration", label: "SymbolicConfiguration") {
                Invariant("Elements") { Sequences(of: config.members).contains(state.sequence) }
                Do(Action.append) {
                    Guard(state.sequence.count < config.limit && config.members.contains(1))
                    state.sequence.set(state.sequence.appending(1))
                }
            }
            Validation("example", label: "Example") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.input, to: Array<Int>([1, 2]))
                Bind(config.limit, to: 1_000_000_000)
            }
        }
    }
}
