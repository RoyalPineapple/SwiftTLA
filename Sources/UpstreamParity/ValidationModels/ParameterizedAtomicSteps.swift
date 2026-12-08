import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ParameterizedAtomicSteps: Sendable {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0]), Set<Int>([0, 1])])) package let members: Set<Int>
    }

    package struct State {
        package var value: Int = 0
        package var copied: Int = 0
    }

    package enum Action: Hashable, Sendable {
        case select(member: Int)
        case transfer(source: Int, destination: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.select, over: config.members) { member in
                Assign(state.value, to: member)
                Assign(state.copied, to: state.value)
                Assert(state.copied == member)
            }
            Do(Action.Label.transfer, over: config.members, config.members) { source, destination in
                Guard(source != destination && state.value == source)
                Assign(state.value, to: destination)
                Assign(state.copied, to: state.value)
                Assert(state.copied == destination)
            }
            Invariant("ordered") { state.value == state.copied && state.value >= 0 && state.value <= 1 }
            let Empty = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([])) }.expectDeadlock(.violated)
            Empty
            let One = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([0])) }
            One
            let Two = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([0, 1])) }
            Two
        }
    }
}
