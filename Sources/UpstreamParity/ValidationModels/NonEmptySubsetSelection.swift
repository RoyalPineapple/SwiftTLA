import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum NonEmptySubsetSelectionModel: Sendable {
    package struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([1, 2]), Set<Int>([1, 2, 3])])) package let members: Set<Int>
    }

    package struct State {
        package var selectedKeys: Set<Int>
    }

    package enum Action: String, CaseIterable, Sendable {
        case keep
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "NonEmptySubsetSelection") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                selectedKeys: .oneOf(NonEmptySubsets(of: config.members)))

            let selection = Algorithm {
                Do(Action.keep) { Assign(state.selectedKeys, to: state.selectedKeys.expr) }
            }
            selection
            let twoMembers = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([1, 2])) }
            twoMembers
            let threeMembers = SwiftTLA.Validation { Bind(config.members, to: Set<Int>([1, 2, 3])) }
            threeMembers
        }
    }
}
