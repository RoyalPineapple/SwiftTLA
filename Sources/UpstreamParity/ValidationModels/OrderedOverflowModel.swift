import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OrderedOverflowModel {
    package struct State {
        package var count: Int = 9_223_372_036_854_775_806
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedOverflow") { state in
            let algorithm = Algorithm(label: "OrderedOverflow") {
                Do(Action.advance) {
                    Assign(state.count, to: state.count + 1)
                    Assign(state.count, to: state.count + 1)
                }
            }
            algorithm
        }
    }
}
