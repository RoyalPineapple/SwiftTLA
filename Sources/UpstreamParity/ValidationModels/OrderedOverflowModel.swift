import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OrderedOverflowModel {
    package struct State {
        package var count: Int = 9_223_372_036_854_775_806
        package var next: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedOverflow") { state in
            // A step is a PlusCal label and assigns each variable once, so the second addition reads
            // the first one's result through `next`.
            let algorithm = Algorithm(label: "OrderedOverflow") {
                Do(Action.advance) {
                    Assign(state.next, to: state.count + 1)
                    Assign(state.count, to: state.next + 1)
                }
            }
            algorithm
        }
    }
}
