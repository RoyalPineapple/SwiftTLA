import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CheckedAdditionPrefixInitialModel {
    package struct State {
        package var first: Int = 1
        package var second: Int
        package var last: Int
    }

    package enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                second: .value(State.initial(\.first) + 2),
                last: .value(State.initial(\.second) + 9223372036854775807))
            let algorithm = Algorithm(label: "CheckedAdditionPrefixInitial") {
                Do(Action.stay) {
                    Assign(state.first, to: state.last)
                    Assign(state.second, to: state.last)
                    Assign(state.last, to: state.first)
                }
            }
            algorithm
            let validation = Validation(label: "Initial overflow") {}
            validation
        }
    }
}
