import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SymbolicConfigurationModel {
    struct State { var sequence: [Int] }
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) let members: Set<Int>
        @TLADomain(from: \Configuration.members, { members in Sequences(of: members) }) let input: [Int]
        @TLADomain(IntRange(0, through: 1_000_000_000)) let limit: Int
    }
    enum Action: String, CaseIterable, Sendable { case append, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SymbolicConfiguration") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, sequence: .value(config.input))
            let symbolicConfiguration = Algorithm(label: "SymbolicConfiguration") {
                Invariant("Elements") { Sequences(of: config.members).contains(state.sequence) }
                Do(Action.append) {
                    Guard(state.sequence.count < config.limit && config.members.contains(1))
                    state.sequence.set(state.sequence.appending(1))
                }
            }
            symbolicConfiguration
            let example = SwiftTLA.Validation(label: "Example") {
                Bind(config.members, to: Set<Int>([1, 2]))
                Bind(config.input, to: Array<Int>([1, 2]))
                Bind(config.limit, to: 1_000_000_000)
            }
            example
        }
    }
}
